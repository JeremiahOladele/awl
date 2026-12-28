"""awl's voice chain: what the clean mic does to a voice, as one description that two things run.
voice/clean-mic.py turns it into a PipeWire filter-chain (the live clean mic every app hears);
scripts/audio-labs.py runs the same nodes over a recording (Audio Labs' before and after), with the
same plugins, so a preview sounds like the mic will.

The steps, in order:
  noise     RNNoise takes out the room (fans, typing); "natural" mixes a little of the voice as it
            was back in, which softens the gritty, watery edge strong noise removal can leave
  gate      below "gate" dB the mic goes quiet (swh gate)
  declip    rebuilds peaks that were clipped flat (a mic turned up too far crackles) (swh declipper)
  lowcut    rumble and desk knocks out
  parts     the voice split into six parts (body, tone, clarity, grit, S sounds, air), each with its
            own level and "even": a compressor on that part alone, so its loud moments come down to
            the rest (grit and S sounds: a fast one, which catches rasp and static). No look-ahead
            limiter in a part: its delay (5 ms) against the other parts makes a comb where they meet
  pitch     lower or higher, up to an octave (swh higher-quality pitch scaler, behind a mixer: off
            costs nothing, and turning it on doesn't restart anything)
  smooth    a compressor over everything: loud and quiet brought closer together
  limit     the loudest peaks kept under -1 dB; "soften" pushes the voice into it first (and takes
            that back after), so it also catches spikes and the boom when talking starts after a pause
            (the smoothing has let go by then, so the first word comes through turned up)
  volume    dB

Every step that's installed is always in the chain; "off" is a setting, so no knob ever restarts the
clean mic (a restart takes the mic away from every app listening to it).
"""
import json
import math
import os

SWH = "/usr/lib/ladspa"
RNNOISE = os.path.join(SWH, "librnnoise_ladspa.so")

# (key, name, from Hz, to Hz)
PARTS = [
    ("body", "Body", None, 250),
    ("tone", "Tone", 250, 1200),
    ("clarity", "Clarity", 1200, 3000),
    ("grit", "Grit", 3000, 6000),
    ("hiss", "S sounds", 6000, 10000),
    ("air", "Air", 10000, None),
]
FAST = {"grit", "hiss"}  # parts whose "even" acts on spikes, not phrases
# dB given back at full, measured with scripts/audio-labs.py check on speech: each part's "even"
# keeps that part near its loudness, "smooth" keeps the voice near it
EVEN_BACK = {"body": 11.5, "tone": 20.0, "clarity": 14.1, "grit": 16.9, "hiss": 10.3, "air": 0.2}
SMOOTH_BACK = 22.5
EVEN_CURVE = 1.7
SMOOTH_CURVE = 1.0

DEFAULTS = {
    "noise": 50,      # RNNoise: how sure it is that it's a voice, %
    "natural": 0,     # 0 to 0.5: the voice as it was, mixed back in under the noise removal
    "gate": -70,      # dB; -70 and below = off
    "lowCut": 80,     # Hz
    "pitch": 0,       # semitones, -12 to 12
    "smooth": 0.3,    # 0 to 1
    "soften": 0.5,    # 0 to 1: spikes and starts after a pause held down
    "softness": 0,    # 0 to 1: one slider for a softer voice, on top of the parts' own settings
    "volume": 0,      # dB
}
for _k, *_ in PARTS:
    DEFAULTS[_k + "Level"] = 0   # dB, -15 to 15
    DEFAULTS[_k + "Even"] = 0    # 0 to 1
OLD = {"warmth": "bodyLevel", "presence": "clarityLevel", "air": "airLevel"}  # knobs of the first Audio Labs


def choices(path):
    out = dict(DEFAULTS)
    try:
        with open(path) as f:
            got = json.load(f)
    except (OSError, ValueError):
        return out
    if not isinstance(got, dict):
        return out
    for old, new in OLD.items():
        if new not in got and isinstance(got.get(old), (int, float)):
            got[new] = got[old]
    for k in DEFAULTS:
        v = got.get(k)
        if isinstance(v, (int, float)) and not isinstance(v, bool) and math.isfinite(v):
            out[k] = float(v)
    return out


def have(name):
    return os.path.exists(os.path.join(SWH, name))


def shape():
    """Which plugins are there (only installing or removing one changes the chain's shape)."""
    return {
        "rnnoise": os.path.exists(RNNOISE),
        "gate": have("gate_1410.so"),
        "declip": have("declip_1195.so"),
        "even": have("sc4m_1916.so"),
        "pitch": have("pitch_scale_1194.so"),
        "limit": have("fast_lookahead_limiter_1913.so"),
    }


def clamp(v, lo, hi):
    return max(lo, min(hi, v))


def db(v):
    return 10 ** (v / 20)


def part_even(key, a):
    """A part's compressor for "even" a (0 to 1), and what it is followed by: (pre-gain, sc4m
    controls, gain after). The part is turned up first (sc4m's threshold stops at -30 dB, and a part
    on its own is quieter than the voice), compressed, then put back near its loudness before."""
    a = clamp(a, 0, 1)
    reach = math.sqrt(a)  # how far down it reaches grows quickly, so half way already does something
    pre = 18 * reach
    threshold = -4 - 26 * reach
    ratio = 1 + 9 * a
    fast = key in FAST
    ctl = {"RMS/peak": 0.6 if fast else 0.3, "Attack time (ms)": 1.5 if fast else 8.0,
           "Release time (ms)": 50.0 if fast else 140.0, "Threshold level (dB)": threshold,
           "Ratio (1:n)": ratio, "Knee radius (dB)": 6.0, "Makeup gain (dB)": 0.0}
    back = -pre + EVEN_BACK[key] * a ** EVEN_CURVE  # measured (scripts/audio-labs.py check): keeps a part near its own loudness
    return pre, ctl, back


def soften_ctl(a):
    """(dB pushed into the limiter, dB given back after it, release s, the fast smoother's attack ms)
    for "soften" a. Measured on starts after pauses with smoothing at full: they came out 10 dB above
    the words after them; pushed 20 dB they come out level. What's given back after is the push less
    the loudness the limiting took (measured on two voices: about 0.5 dB half way, 5 to 7 dB at full)."""
    a = clamp(a, 0, 1)
    return 20 * a, 20 * a - 6.5 * a ** 4, 0.08 + 0.07 * a, 4.0 - 3.0 * a


def smooth_ctl(a):
    """Smoothing over everything, in two: "level", slow, brings quiet phrases up to loud ones; then
    "smooth", fast, evens out the words in them. Turned up 18·√a dB first, so quiet speech reaches
    them (sc4m's threshold stops at -30 dB)."""
    a = clamp(a, 0, 1)
    reach = math.sqrt(a)
    level = {"RMS/peak": 0.0, "Attack time (ms)": 60.0, "Release time (ms)": 600.0,
             "Threshold level (dB)": -4 - 26 * reach, "Ratio (1:n)": 1 + 5 * a, "Knee radius (dB)": 10.0, "Makeup gain (dB)": 0.0}
    fast = {"RMS/peak": 0.35, "Attack time (ms)": 4.0, "Release time (ms)": 120.0,
            "Threshold level (dB)": -6 - 18 * reach, "Ratio (1:n)": 1 + 11 * a, "Knee radius (dB)": 8.0,
            "Makeup gain (dB)": 0.0}
    return 18 * reach, level, fast, -18 * reach + SMOOTH_BACK * a ** SMOOTH_CURVE


# What "softness" at full adds to each part, on top of its own level (dB) and even: the harsh upper
# parts down and evened, the sharp edge of clarity and a little of the body (less deep) down
SOFTNESS = {"body": (-2.0, 0.0), "tone": (0.0, 0.0), "clarity": (-1.5, 0.0), "grit": (-9.0, 0.6),
            "hiss": (-9.0, 0.6), "air": (-5.0, 0.0)}


def part_knobs(c, k):
    """A part's level and even, with "softness" added."""
    a = clamp(c.get("softness", 0), 0, 1)
    dl, de = SOFTNESS[k]
    return clamp(c[k + "Level"] + dl * a, -15, 15), clamp(c[k + "Even"] + de * a, 0, 1)


def controls(c, s):
    """Each node's knobs, as {node: {control: value}}."""
    out = {}
    if s["rnnoise"]:
        out["rnnoise"] = {"VAD Threshold (%)": clamp(c["noise"], 0, 99), "VAD Grace Period (ms)": 200.0,
                          "Retroactive VAD Grace (ms)": 0.0, "Dry Mix": clamp(c["natural"], 0, 0.6)}
    if s["gate"]:  # -70 and below: open all the time
        out["gate"] = {"LF key filter (Hz)": 80.0, "HF key filter (Hz)": 8000.0, "Threshold (dB)": clamp(c["gate"], -70, 0),
                       "Attack (ms)": 3.0, "Hold (ms)": 180.0, "Decay (ms)": 150.0,
                       "Range (dB)": 0.0 if c["gate"] <= -70 else -60.0,
                       "Output select (-1 = key listen, 0 = gate, 1 = bypass)": 0.0}
    out["lowcut"] = {"Freq": clamp(c["lowCut"], 20, 400), "Q": 0.707}
    gains = {}
    for i, (k, _, lo, hi) in enumerate(PARTS, 1):
        level, even = part_knobs(c, k)
        if s["even"]:
            pre, ctl, back = part_even(k, even)
            out[f"pre_{k}"] = {"Mult": db(pre), "Add": 0.0}
            out[f"even_{k}"] = ctl
            gains[f"Gain {i}"] = db(level + back)
        else:
            gains[f"Gain {i}"] = db(level)
    out["parts"] = gains
    cuts = [f for _, _, _, f in PARTS[:-1]]
    for x, f in enumerate(cuts):
        for half in ("lo", "hi"):
            for n in ("a", "b"):
                out[f"x{x}{half}{n}"] = {"Freq": float(f), "Q": 0.707}
    for i in range(len(cuts)):
        for j in range(i + 1, len(cuts)):
            out[f"ap{i}_{j}"] = {"Freq": float(cuts[j]), "Q": 0.707}
    if s["pitch"]:
        shifted = 1.0 if abs(c["pitch"]) >= 0.05 else 0.0
        out["pitch"] = {"Pitch co-efficient": 2 ** (clamp(c["pitch"], -12, 12) / 12)}
        out["pitchmix"] = {"Gain 1": 1.0 - shifted, "Gain 2": shifted * 4.4}  # the pitch scaler leaves speech ~13 dB quieter
    if s["even"]:
        a = clamp(c["smooth"], 0, 1)
        pre, level, fast, back = smooth_ctl(a)
        out["presmooth"] = {"Mult": db(pre), "Add": 0.0}
        out["level"] = level
        out["smooth"] = dict(fast, **{"Attack time (ms)": soften_ctl(c["soften"])[3]})
        out["postsmooth"] = {"Mult": db(back), "Add": 0.0}  # the turning up taken back, before the limiter
    after = 0.0
    if s["limit"]:
        push, after, release, _ = soften_ctl(c["soften"])
        out["limit"] = {"Input gain (dB)": push, "Limit (dB)": -1.0, "Release time (s)": release}
    out["volume"] = {"Mult": db(clamp(c["volume"], -24, 24) - after), "Add": 0.0}
    return out


# node: (type, plugin, label, input port, output port)
KINDS = {
    "bq_highpass": ("builtin", None, "bq_highpass", "In", "Out"),
    "bq_lowpass": ("builtin", None, "bq_lowpass", "In", "Out"),
    "bq_allpass": ("builtin", None, "bq_allpass", "In", "Out"),
    "linear": ("builtin", None, "linear", "In", "Out"),
    "mixer": ("builtin", None, "mixer", "In 1", "Out"),
    "rnnoise": ("ladspa", RNNOISE, "noise_suppressor_mono", "Input", "Output"),
    "gate": ("ladspa", os.path.join(SWH, "gate_1410.so"), "gate", "Input", "Output"),
    "declip": ("ladspa", os.path.join(SWH, "declip_1195.so"), "declip", "Input", "Output"),
    "crackle": ("ladspa", os.path.join(SWH, "transient_1206.so"), "transient", "Input", "Output"),
    "sc4m": ("ladspa", os.path.join(SWH, "sc4m_1916.so"), "sc4m", "Input", "Output"),
    "pitch": ("ladspa", os.path.join(SWH, "pitch_scale_1194.so"), "pitchScaleHQ", "Input", "Output"),
    "limit": ("ladspa", os.path.join(SWH, "fast_lookahead_limiter_1913.so"), "fastLookaheadLimiter", "Input 1", "Output 1"),
}


def graph(c, s):
    """The chain: (nodes, links, input, output). nodes: [{name, type, plugin, label, control}] in an
    order where every node comes after what feeds it; links: [(from "node:port", to "node:port")]."""
    k = controls(c, s)
    nodes, links = [], []

    def add(name, kind):
        t, plugin, label, i, o = KINDS[kind]
        nodes.append({"name": name, "type": t, "plugin": plugin, "label": label, "control": k.get(name, {}),
                      "in": i, "out": o, "kind": kind})
        return f"{name}:{i}", f"{name}:{o}"

    first = last = None

    def then(name, kind):
        nonlocal first, last
        i, o = add(name, kind)
        if last:
            links.append((last, i))
        first = first or i
        last = o
        return i, o

    if s["rnnoise"]:
        then("rnnoise", "rnnoise")
    if s["gate"]:
        then("gate", "gate")
    if s["declip"]:
        then("declip", "declip")
    then("lowcut", "bq_highpass")
    # the parts: split again and again, low half off, high half on to the next split (Linkwitz-Riley,
    # two Butterworth halves each)
    add("parts", "mixer")
    rest = last
    for i, (key, _, _, hi) in enumerate(PARTS):
        if hi is not None:
            x = i
            _, a = add(f"x{x}loa", "bq_lowpass"); links.append((rest, f"x{x}loa:In"))
            _, band = add(f"x{x}lob", "bq_lowpass"); links.append((a, f"x{x}lob:In"))
            # the splits after this one turn the phase of everything above them; this part gets the
            # same turn (an all-pass at each later split), or the parts don't add back up flat (a
            # dip of 4 dB across 1-10 kHz without it: a hollow, filtery voice)
            for j in range(i + 1, len(PARTS) - 1):
                _, band2 = add(f"ap{i}_{j}", "bq_allpass"); links.append((band, f"ap{i}_{j}:In")); band = band2
            _, h = add(f"x{x}hia", "bq_highpass"); links.append((rest, f"x{x}hia:In"))
            _, rest_next = add(f"x{x}hib", "bq_highpass"); links.append((h, f"x{x}hib:In"))
        else:
            band, rest_next = rest, None
        if s["even"]:
            _, p = add(f"pre_{key}", "linear"); links.append((band, f"pre_{key}:In"))
            _, band = add(f"even_{key}", "sc4m"); links.append((p, f"even_{key}:Input"))
        links.append((band, f"parts:In {i + 1}"))
        rest = rest_next
    # parts must come after the nodes feeding it
    nodes.append(nodes.pop(next(n for n, x in enumerate(nodes) if x["name"] == "parts")))
    last = "parts:Out"
    if s["pitch"]:
        before = last
        then("pitch", "pitch")
        add("pitchmix", "mixer")
        links += [(last, "pitchmix:In 2"), (before, "pitchmix:In 1")]
        last = "pitchmix:Out"
    if s["even"]:
        then("presmooth", "linear")
        then("level", "sc4m")
        then("smooth", "sc4m")
        then("postsmooth", "linear")
    if s["limit"]:
        then("limit", "limit")
    then("volume", "linear")
    for n in nodes:
        n["control"] = k.get(n["name"], {})
    return nodes, links, first, last


def flat(c, s):
    """Every knob of the chain as {"node:Control": value}, for changing them live."""
    return {f"{n}:{name}": float(v) for n, knobs in controls(c, s).items() for name, v in knobs.items()}
