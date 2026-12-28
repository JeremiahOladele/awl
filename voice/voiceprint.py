#!/usr/bin/env python3
"""Only my voice: keeps the parts of a recording that sound like you, and drops the rest (other
people talking before, after or between your words), before Lex turns it into words.

How it knows your voice: Config › Voice › "Teach it my voice" records you reading for about 20
seconds once (`enroll`). A small speaker model (WeSpeaker ResNet34, trained on VoxCeleb; about
26 MB, in ~/.local/share/awl/voiceprint) turns a stretch of speech into 256 numbers that are
close together for the same voice and far apart for different ones. The average of yours is kept
in me.json, with how close your own short stretches came to it (the line other voices must cross).

What it can't do: pull your voice apart from someone talking at the very same moment. It cuts
whole stretches, a fifth of a second at a time.

Used by lex.py (`Filter`). From the command line (Config runs these):
  voiceprint.py enroll [--device SOURCE] [--seconds 20]   records you, saves me.json
      prints {"level": 0..1, "left": seconds} while recording, then {"done": {...}} or {"error"}
  voiceprint.py status                                    {"set": bool, "made": ..., "threshold": ...}
  voiceprint.py forget                                    removes me.json
  voiceprint.py check FILE.raw                            what would be kept (16 kHz mono s16le)
For tests: AWL_LEX_REC (a command whose output stands for the mic), AWL_VOICEPRINT_DIR.
"""
import json
import os
import shlex
import subprocess
import sys
import time

import numpy as np

HOME = os.path.expanduser("~")
DIR = os.environ.get("AWL_VOICEPRINT_DIR") or os.path.join(
    os.environ.get("XDG_DATA_HOME") or os.path.join(HOME, ".local/share"), "awl", "voiceprint")
MODEL = os.path.join(DIR, "wespeaker_en_voxceleb_resnet34_LM.onnx")
ME = os.path.join(DIR, "me.json")
RATE = 16000

# ---------------------------------------------------------------- Kaldi filter bank features
# The model was trained on these (torchaudio.compliance.kaldi.fbank: 80 bins, 25 ms frames every
# 10 ms, samples in 16-bit range), each stretch with its own average taken away.
FRAME, SHIFT, NFFT, BINS = 400, 160, 512, 80


def _mel_banks():
    mel = lambda f: 1127.0 * np.log(1.0 + f / 700.0)
    lo, hi = mel(20.0), mel(RATE / 2)
    delta = (hi - lo) / (BINS + 1)
    freqs = mel(np.arange(NFFT // 2) * RATE / NFFT)
    banks = np.zeros((BINS, NFFT // 2 + 1), np.float32)
    for i in range(BINS):
        left, centre, right = lo + i * delta, lo + (i + 1) * delta, lo + (i + 2) * delta
        up = (freqs - left) / (centre - left)
        down = (right - freqs) / (right - centre)
        banks[i, :NFFT // 2] = np.maximum(0.0, np.minimum(up, down))
    return banks


BANKS = _mel_banks()
WINDOW = (0.5 - 0.5 * np.cos(2 * np.pi * np.arange(FRAME) / (FRAME - 1))) ** 0.85  # Povey's
EPS = np.finfo(np.float32).eps


def fbank(samples):
    """(frames, 80) log mel energies of 16 kHz samples (in 16-bit range)."""
    x = np.asarray(samples, np.float32)
    n = 1 + (len(x) - FRAME) // SHIFT if len(x) >= FRAME else 0
    if n <= 0:
        return np.zeros((0, BINS), np.float32)
    idx = np.arange(FRAME)[None, :] + SHIFT * np.arange(n)[:, None]
    f = x[idx]
    f = f - f.mean(axis=1, keepdims=True)
    f = np.concatenate([f[:, :1] - 0.97 * f[:, :1], f[:, 1:] - 0.97 * f[:, :-1]], axis=1)
    f = f * WINDOW
    power = np.abs(np.fft.rfft(f, NFFT)) ** 2
    return np.log(np.maximum(power @ BANKS.T, EPS)).astype(np.float32)


# ---------------------------------------------------------------- the model
class Voices:
    def __init__(self):
        import onnxruntime as ort
        o = ort.SessionOptions()
        o.intra_op_num_threads = min(4, os.cpu_count() or 1)
        o.log_severity_level = 3
        self.s = ort.InferenceSession(MODEL, o, providers=["CPUExecutionProvider"])

    def embed(self, feats):
        """Stretches of features, all the same length: (n, 256), each of length 1."""
        f = np.stack([x - x.mean(axis=0) for x in feats]).astype(np.float32)
        e = self.s.run(None, {"feats": f})[0]
        return e / np.maximum(np.linalg.norm(e, axis=1, keepdims=True), 1e-9)


def ready():
    return os.path.isfile(MODEL)


def load_me():
    try:
        with open(ME) as f:
            m = json.load(f)
        e = np.asarray(m["emb"], np.float32)
        return e / np.linalg.norm(e), float(m["threshold"]), m
    except (OSError, ValueError, KeyError):
        return None


# ---------------------------------------------------------------- finding speech
WIN = 120   # frames in one stretch looked at (1.2 s)
HOP = 20    # moved this far each time (0.2 s)


def loud_frames(samples, feats_len):
    """Which 10 ms frames have speech in them (louder than the room)."""
    x = np.asarray(samples, np.float32)
    idx = np.arange(FRAME)[None, :] + SHIFT * np.arange(feats_len)[:, None]
    r = np.sqrt((x[idx] ** 2).mean(axis=1))
    floor = np.percentile(r, 15) if len(r) else 0
    top = np.percentile(r, 95) if len(r) else 0
    return r > max(150.0, floor * 2.5, top * 0.08)


def stretches(n):
    """Where each looked-at stretch starts."""
    if n <= WIN:
        return [0]
    starts = list(range(0, n - WIN + 1, HOP))
    if starts[-1] != n - WIN:
        starts.append(n - WIN)
    return starts


def scores(voices, feats, me, speech, threshold):
    """How much each frame sounds like you, two ways:
    - overlapping 1.2 s stretches across the whole recording, each frame getting the average of
      the stretches it's in: works for any length of speech, but blurs where one voice gives way
      to another;
    - a piece at a time, a piece being what's said between pauses (people talking in turn nearly
      always leave one): sharp at the edges, but a short word alone is too little to go on.
    So a piece that is clearly you, or clearly not, is judged whole, and the rest by the
    stretches. Losing a word of yours is worse than keeping one of theirs, so it leans to keeping."""
    n = len(feats)
    w = min(WIN, n)
    starts = stretches(n)
    sim = np.concatenate([voices.embed([feats[x:x + w] for x in starts[i:i + 16]]) for i in range(0, len(starts), 16)]) @ me
    total, count = np.zeros(n), np.zeros(n)
    for x, v in zip(starts, sim):
        total[x:x + w] += v
        count[x:x + w] += 1
    out = total / np.maximum(count, 1)
    # Pieces of 0.3 s or more scored on tries: yours 0.53 and up, others' 0.18 at most.
    pieces = joined(runs(speech), 15)
    said = {}  # piece: True yours, False someone else's, None unclear
    for s, e in pieces:
        if e - s < 15:
            continue
        v = float(voices.embed([feats[s:e]])[0] @ me)
        if e - s >= 30:
            said[(s, e)] = True if v >= threshold + 0.1 else False if v < threshold - 0.1 else None
        else:  # a short word: by itself if it's at all like you, else by the clear piece nearest it
            near = [(abs((a + b) // 2 - (s + e) // 2), said[(a, b)]) for a, b in said
                    if said[(a, b)] is not None and (a - e <= 50 and s - b <= 50)]
            nearest = min(near)[1] if near else None
            said[(s, e)] = True if v >= threshold or nearest is True else False if nearest is False else None
    for (s, e), mine in said.items():
        if mine is True:
            out[s:e] = np.maximum(out[s:e], threshold)
        elif mine is False:
            out[s:e] = np.minimum(out[s:e], threshold - 0.01)
    return out


def joined(spans, gap):
    """Spans with gaps of up to `gap` frames between them closed."""
    out = []
    for s, e in spans:
        if out and s - out[-1][1] <= gap:
            out[-1] = (out[-1][0], e)
        else:
            out.append((s, e))
    return out


def runs(mask):
    """(start, end) of each run of True."""
    out, start = [], None
    for i, v in enumerate(mask):
        if v and start is None:
            start = i
        elif not v and start is not None:
            out.append((start, i))
            start = None
    if start is not None:
        out.append((start, len(mask)))
    return out


class Filter:
    """Keeps what sounds like you. Load once (the model takes a moment); `keep` per recording."""

    def __init__(self):
        self.voices = Voices()
        self.me = load_me()

    def reload(self):
        self.me = load_me()

    def keep(self, pcm):
        """(what to keep as pcm bytes, a note on what was cut). b"" when none of it was you."""
        if not self.me:
            return pcm, "no voice taught yet"
        me, threshold, _ = self.me
        samples = np.frombuffer(pcm, np.int16)
        feats = fbank(samples)
        if len(feats) < 30:
            return pcm, None
        speech = loud_frames(samples, len(feats))
        sc = scores(self.voices, feats, me, speech, threshold)
        mine = speech & (sc >= threshold)
        theirs = speech & ~mine
        # close small gaps inside your words (unless someone else spoke in them), drop crumbs, and
        # give each piece a little room, never reaching into someone else's words
        kept = []
        for s, e in runs(mine):
            if kept and s - kept[-1][1] <= 50 and not theirs[kept[-1][1]:s].any():
                kept[-1] = (kept[-1][0], e)
            else:
                kept.append((s, e))
        def room(s, e):
            a, b = s, e
            while a > max(0, s - 15) and not theirs[a - 1]:
                a -= 1
            while b < min(len(feats), e + 15) and not theirs[b]:
                b += 1
            return a, b
        kept = [room(s, e) for s, e in kept if e - s >= 15]
        said = runs(speech)
        spoken = sum(e - s for s, e in said)
        mine_n = sum(e - s for s, e in kept)
        note = f"kept {mine_n / 100:.1f} s of {len(feats) / 100:.1f} s (speech {spoken / 100:.1f} s, best {sc.max():.2f}, line {threshold:.2f})"
        if not kept:
            return b"", note
        gap = np.zeros(RATE // 10, np.int16)
        parts = []
        for s, e in kept:
            parts += [samples[s * SHIFT:e * SHIFT + FRAME], gap]
        return np.concatenate(parts[:-1]).tobytes(), note


# ---------------------------------------------------------------- teaching it your voice
MIN_SPEECH = 600  # frames: 6 s of speech at least


def enroll_from(samples, voices):
    """Your voice from a recording of you: (the saved record, or None and why)."""
    feats = fbank(samples)
    speech = loud_frames(samples, len(feats))
    if speech.sum() < MIN_SPEECH:
        return None, f"I only heard {speech.sum() / 100:.0f} seconds of speech. Read the words aloud, close to the mic, and try again."
    f = feats[speech]  # just the speech, joined up
    starts = stretches(len(f))
    embs = np.concatenate([voices.embed([f[s:s + WIN] for s in starts[i:i + 16]]) for i in range(0, len(starts), 16)])
    me = embs.mean(axis=0)
    me /= np.linalg.norm(me)
    # The line: how close your own short stretches come to an average made without them (each
    # half against the other half), less a margin. Other voices land well below it. (Tried on
    # clips with known voices: your stretches came to 0.45 and up, others 0.25 at most; a line at
    # 0.30 kept all of yours and none of theirs, unless they spoke right up against you.)
    half = len(embs) // 2
    a, b = embs[:half].mean(axis=0), embs[half:].mean(axis=0)
    a, b = a / np.linalg.norm(a), b / np.linalg.norm(b)
    own = np.concatenate([embs[half:] @ a, embs[:half] @ b])
    threshold = float(np.clip(np.percentile(own, 10) - 0.15, 0.25, 0.42))
    rec = {"emb": [round(float(v), 6) for v in me], "threshold": round(threshold, 3),
           "seconds": round(float(speech.sum()) / 100, 1), "own": round(float(own.mean()), 3),
           "made": time.strftime("%Y-%m-%d %H:%M")}
    return rec, None


def record(device, seconds):
    """Records the mic for this long, saying how loud it is as it goes."""
    rec = os.environ.get("AWL_LEX_REC")
    if rec:
        cmd = shlex.split(rec)
    else:
        cmd = ["parec", "--rate", str(RATE), "--channels", "1", "--format", "s16le", "--raw", "--latency-msec", "50"]
        if device:
            cmd += ["--device", device]
    p = subprocess.Popen(cmd, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL)
    want, got = int(seconds * RATE) * 2, bytearray()
    try:
        while len(got) < want:
            chunk = p.stdout.read(RATE // 10 * 2)
            if not chunk:
                break
            got += chunk
            lv = float(np.sqrt((np.frombuffer(chunk, np.int16).astype(np.float32) ** 2).mean())) if len(chunk) >= 2 else 0
            out(level=round(min(1.0, lv / 4000), 2), left=round(max(0, want - len(got)) / 2 / RATE, 1))
    finally:
        p.terminate()
        try:
            p.wait(2)
        except subprocess.TimeoutExpired:
            p.kill()
    return np.frombuffer(bytes(got[:want - want % 2]), np.int16)


def out(**m):
    print(json.dumps(m), flush=True)


def main(argv):
    what = argv[1] if len(argv) > 1 else "status"
    if what == "status":
        m = load_me()
        out(set=bool(m), ready=ready(), made=m[2].get("made") if m else None, threshold=m[1] if m else None)
    elif what == "forget":
        try:
            os.remove(ME)
        except FileNotFoundError:
            pass
        out(set=False)
    elif what == "enroll":
        if not ready():
            return out(error="The voice model isn't in ~/.local/share/awl/voiceprint.")
        device = argv[argv.index("--device") + 1] if "--device" in argv else ""
        seconds = float(argv[argv.index("--seconds") + 1]) if "--seconds" in argv else 20
        if "--from" in argv:
            samples = np.fromfile(argv[argv.index("--from") + 1], np.int16)
        else:
            samples = record(device, seconds)
        rec, why = enroll_from(samples, Voices())
        if not rec:
            return out(error=why)
        os.makedirs(DIR, exist_ok=True)
        tmp = ME + ".tmp"
        with open(tmp, "w") as f:
            json.dump(rec, f)
        os.chmod(tmp, 0o600)
        os.replace(tmp, ME)
        out(done={k: rec[k] for k in ("seconds", "threshold", "own", "made")})
    elif what == "check":
        pcm = open(argv[2], "rb").read()
        t = time.monotonic()
        kept, note = Filter().keep(pcm)
        out(kept=len(kept) / 2 / RATE, note=note, ms=round((time.monotonic() - t) * 1000))
    else:
        out(error="enroll, status, forget or check")


if __name__ == "__main__":
    main(sys.argv)
