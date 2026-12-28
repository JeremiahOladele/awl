"""Runs awl's voice chain (voicechain.py) over a recording, the way PipeWire's filter-chain runs it
live: the same LADSPA plugins (loaded here with ctypes), PipeWire's own biquads, linear and mixer
done the same way, in blocks of 1024 samples at 48 kHz. Audio Labs' before and after come from here.

  render(take, knobs, outdir) writes outdir/after.wav, outdir/parts/<part>.wav (a part alone, as
  it comes out) and outdir/view.json (the waveforms to draw, and what changed, in numbers).
"""
import ctypes as C
import json
import math
import os
import wave

import numpy as np
from scipy import signal

import voicechain as vc

RATE = 48000
BLOCK = 1024
COLUMNS = 900  # waveform columns in view.json


# ---- LADSPA, by hand
class _Hint(C.Structure):
    _fields_ = [("hints", C.c_int), ("lower", C.c_float), ("upper", C.c_float)]


class _Desc(C.Structure):
    _fields_ = [("UniqueID", C.c_ulong), ("Label", C.c_char_p), ("Properties", C.c_int), ("Name", C.c_char_p),
                ("Maker", C.c_char_p), ("Copyright", C.c_char_p), ("PortCount", C.c_ulong),
                ("PortDescriptors", C.POINTER(C.c_int)), ("PortNames", C.POINTER(C.c_char_p)),
                ("PortRangeHints", C.POINTER(_Hint)), ("ImplementationData", C.c_void_p),
                ("instantiate", C.CFUNCTYPE(C.c_void_p, C.c_void_p, C.c_ulong)),
                ("connect_port", C.CFUNCTYPE(None, C.c_void_p, C.c_ulong, C.POINTER(C.c_float))),
                ("activate", C.CFUNCTYPE(None, C.c_void_p)),
                ("run", C.CFUNCTYPE(None, C.c_void_p, C.c_ulong)),
                ("run_adding", C.c_void_p), ("set_run_adding_gain", C.c_void_p),
                ("deactivate", C.CFUNCTYPE(None, C.c_void_p)), ("cleanup", C.CFUNCTYPE(None, C.c_void_p))]


_LIBS = {}


def _descriptor(path, label):
    if path not in _LIBS:
        lib = C.CDLL(path)
        lib.ladspa_descriptor.restype = C.POINTER(_Desc)
        _LIBS[path] = lib
    lib, i = _LIBS[path], 0
    while True:
        p = lib.ladspa_descriptor(i)
        if not p:
            raise ValueError(f"{label} isn't in {path}")
        if p.contents.Label.decode() == label:
            return p.contents
        i += 1


def _default(h):
    """A control's default from its hints, as LADSPA (and PipeWire) work it out."""
    lo, hi, bits = h.lower, h.upper, h.hints
    log = bits & 0x20 and lo > 0 and hi > 0
    mid = lambda a: math.exp(math.log(lo) * (1 - a) + math.log(hi) * a) if log else lo * (1 - a) + hi * a
    return {0x40: lo, 0x80: mid(0.25), 0xC0: mid(0.5), 0x100: mid(0.75), 0x140: hi,
            0x200: 0.0, 0x240: 1.0, 0x280: 100.0, 0x2C0: 440.0}.get(bits & 0x3C0, 0.0)


def ladspa(path, label, control, x, inport, outport):
    """x through one plugin; (output, its reported latency in samples)."""
    d = _descriptor(path, label)
    h = d.instantiate(C.byref(d), RATE)
    keep, ins, outs, latency = [], {}, {}, None
    for k in range(d.PortCount):
        name, kind = d.PortNames[k].decode(), d.PortDescriptors[k]
        if kind & 4:  # control
            v = C.c_float(float(control.get(name, _default(d.PortRangeHints[k]))) if kind & 1 else 0.0)
            keep.append(v)
            d.connect_port(h, k, C.pointer(v))
            if not kind & 1 and name == "latency":
                latency = v
        else:
            b = (C.c_float * BLOCK)()
            keep.append(b)
            d.connect_port(h, k, C.cast(b, C.POINTER(C.c_float)))
            (ins if kind & 1 else outs)[name] = b
    if d.activate:
        d.activate(h)
    src = np.zeros(len(x) + (-len(x)) % BLOCK, dtype=np.float32)
    src[:len(x)] = x
    out = np.empty_like(src)
    inb, outb = ins[inport], outs[outport]
    view = np.frombuffer(outb, dtype=np.float32)
    for s in range(0, len(src), BLOCK):
        C.memmove(inb, src[s:s + BLOCK].ctypes.data, BLOCK * 4)
        for name, b in ins.items():  # any other inputs (a stereo plugin's other side): silence
            if name != inport:
                C.memset(b, 0, BLOCK * 4)
        d.run(h, BLOCK)
        out[s:s + BLOCK] = view
    lat = int(latency.value) if latency is not None else 0
    if d.deactivate:
        d.deactivate(h)
    d.cleanup(h)
    return out[:len(x)].astype(np.float64), lat


# ---- PipeWire's builtins
def biquad(kind, freq, q, x):
    """The RBJ cookbook filters, which PipeWire's bq_lowpass / bq_highpass / bq_allpass are."""
    w = 2 * math.pi * min(freq, RATE / 2 * 0.999) / RATE
    cw, alpha = math.cos(w), math.sin(w) / (2 * q)
    if kind == "bq_lowpass":
        b = [(1 - cw) / 2, 1 - cw, (1 - cw) / 2]
    elif kind == "bq_allpass":
        b = [1 - alpha, -2 * cw, 1 + alpha]
    else:
        b = [(1 + cw) / 2, -(1 + cw), (1 + cw) / 2]
    a = [1 + alpha, -2 * cw, 1 - alpha]
    return signal.lfilter(np.array(b) / a[0], np.array(a) / a[0], x)


def run(nodes, links, first, last, x, keep=()):
    """x through the chain. Returns (output, {port: (signal, its delay in samples)} for the ports in
    keep, the output's delay in samples)."""
    feeds = {to: frm for frm, to in links}
    # only what reaches the output (or is kept): a mixer input turned to 0 (pitch while it's off)
    # needs nothing in front of it worked out
    gain0 = {f"{n['name']}:In {k.split()[-1]}" for n in nodes if n["kind"] == "mixer"
             for k, v in n["control"].items() if k.startswith("Gain ") and float(v) == 0}
    need, todo = set(), [last] + list(keep)
    while todo:
        port = todo.pop()
        name = port.split(":", 1)[0]
        if name in need:
            continue
        need.add(name)
        todo += [frm for to, frm in feeds.items() if to.split(":", 1)[0] == name and to not in gain0]
    nodes = [n for n in nodes if n["name"] in need]
    feeds = {to: frm for to, frm in feeds.items() if to not in gain0}
    sig = {first: x}
    delay = {first: 0}
    for n in nodes:
        name, kind, ctl = n["name"], n["kind"], n["control"]
        ins = {p.split(":", 1)[1]: frm for p, frm in feeds.items() if p.split(":", 1)[0] == name}
        if f"{name}:{n['in']}" == first:
            ins[n["in"]] = first
        if kind == "mixer":
            out, d = 0, 0
            for port, frm in ins.items():
                g = float(ctl.get("Gain " + port.split()[-1], 1.0))
                if g != 0:
                    out = out + g * sig[frm]
                    d = max(d, delay[frm])
            out = out if isinstance(out, np.ndarray) else np.zeros_like(x)
        else:
            src = sig[ins[n["in"]]]
            d = delay[ins[n["in"]]]
            if kind == "linear":
                out = src * float(ctl.get("Mult", 1.0)) + float(ctl.get("Add", 0.0))
            elif kind in ("bq_lowpass", "bq_highpass", "bq_allpass"):
                out = biquad(kind, float(ctl.get("Freq", 1000)), float(ctl.get("Q", 0.707)), src)
            else:
                out, lat = ladspa(n["plugin"], n["label"], ctl, src, n["in"], n["out"])
                d += lat
        port = f"{name}:{n['out']}"
        sig[port], delay[port] = out, d
    return sig[last], {k: (sig[k], delay[k]) for k in keep if k in sig}, delay[last]


# ---- files
def read_wav(path):
    w = wave.open(path)
    ch, width, rate = w.getnchannels(), w.getsampwidth(), w.getframerate()
    raw = w.readframes(w.getnframes())
    w.close()
    x = np.frombuffer(raw, dtype={2: "<i2", 4: "<i4"}[width]).astype(np.float64) / (2 ** (8 * width - 1))
    x = x.reshape(-1, ch).mean(1)
    if rate != RATE:
        x = signal.resample_poly(x, RATE, rate)
    return x


def write_wav(path, x):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    tmp = path + ".tmp"
    w = wave.open(tmp, "wb")
    w.setnchannels(1)
    w.setsampwidth(2)
    w.setframerate(RATE)
    w.writeframes((np.clip(x, -1, 1) * 32767).astype("<i2").tobytes())
    w.close()
    os.replace(tmp, path)


# ---- what to draw, and what changed
def columns(x, n=COLUMNS):
    """Peak per column, 0 to 1 (a waveform drawn mirrored around its middle)."""
    if not len(x):
        return [0.0] * n
    edges = np.linspace(0, len(x), n + 1).astype(int)
    return [round(float(np.abs(x[a:b]).max()) if b > a else 0.0, 4) for a, b in zip(edges, edges[1:])]


def frames_db(x, f=2400):
    """Loudness of each 50 ms, in dB."""
    n = len(x) // f
    if not n:
        return np.array([-120.0])
    return 20 * np.log10(np.sqrt((x[:n * f].reshape(n, f) ** 2).mean(1)) + 1e-9)


def spikes(x):
    """Sudden spikes: 3 to 10 kHz jumping far above its own level (static, crackle, clicks)."""
    hf = signal.sosfilt(signal.butter(4, [3000, 10000], "bandpass", fs=RATE, output="sos"), x)
    env = np.sqrt(signal.sosfiltfilt(signal.butter(2, 25, fs=RATE, output="sos"), hf ** 2).clip(1e-12))
    hot = np.abs(hf) > 5 * env
    return int(len(np.unique(np.nonzero(hot)[0] // 480)))  # 10 ms spots


def phrases(x, voiced):
    """Each 400 ms with the voice in it: how loud its words are (not the gaps between them)."""
    fr = frames_db(x)  # 50 ms each
    out = []
    for i in range(0, len(fr) - 7, 8):
        mine = fr[i:i + 8][voiced[i:i + 8]] if voiced is not None else fr[i:i + 8]
        if len(mine) >= 3:
            out.append(float(np.percentile(mine, 80)))
    return np.array(out) if out else np.array([float(fr.max())])


def numbers(x, voiced):
    """What a listener notices: how loud, how far apart loud and quiet phrases are, the peaks, spikes."""
    v = phrases(x, voiced)
    return {"loud": round(float(np.percentile(v, 90)), 1), "quiet": round(float(np.percentile(v, 10)), 1),
            "level": round(float(20 * np.log10(np.sqrt(np.mean(x ** 2)) + 1e-9)), 1),
            "peak": round(float(20 * np.log10(np.abs(x).max() + 1e-9)), 1)}


def render(take, knobs, outdir):
    x = read_wav(take)
    s = vc.shape()
    c = vc.choices(knobs) if isinstance(knobs, str) else dict(vc.DEFAULTS, **knobs)
    nodes, links, first, last = vc.graph(c, s)
    pad = int(0.4 * RATE)  # room for the delay of the steps at the end
    xp = np.concatenate([x, np.zeros(pad)])
    band_ports = {}
    for i, (key, *_r) in enumerate(vc.PARTS):
        band_ports[key] = next(frm for frm, to in links if to == f"parts:In {i + 1}")
    out, kept, d = run(nodes, links, first, last, xp, keep=list(band_ports.values()))
    after = out[d:d + len(x)]
    write_wav(os.path.join(outdir, "after.wav"), after)
    # the voice's own moments (not the gaps), from before, for loudness numbers
    fr = frames_db(x)
    voiced = fr > fr.max() - 30
    view = {"seconds": round(len(x) / RATE, 3), "before": columns(x), "after": columns(after),
            "numbers": {"before": numbers(x, voiced), "after": numbers(after, voiced)}, "parts": {}}
    # a part before: the same split, over the take as it was (only the low cut in front)
    pre = vc.graph(dict(vc.DEFAULTS, lowCut=c["lowCut"]), dict(s, rnnoise=False, gate=False, declip=False, crackle=False, even=False))
    _, before_bands, _ = run(*pre, x, keep=[next(frm for frm, to in pre[1] if to == f"parts:In {i + 1}") for i in range(len(vc.PARTS))])
    gains = vc.controls(c, s)["parts"]
    for i, (key, name, lo, hi) in enumerate(vc.PARTS):
        b_before = before_bands[next(frm for frm, to in pre[1] if to == f"parts:In {i + 1}")][0]
        band, lag = kept[band_ports[key]]
        b_after = band[lag:lag + len(x)] * gains[f"Gain {i + 1}"]
        write_wav(os.path.join(outdir, "parts", key + ".wav"), b_after)
        view["parts"][key] = {"name": name, "from": lo, "to": hi, "before": columns(b_before), "after": columns(b_after),
                              "numbers": {"before": numbers(b_before, voiced), "after": numbers(b_after, voiced)}}
    tmp = os.path.join(outdir, "view.json.tmp")
    with open(tmp, "w") as f:
        json.dump(view, f)
    os.replace(tmp, os.path.join(outdir, "view.json"))
    return view

