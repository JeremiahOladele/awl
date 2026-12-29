"""Clipper's sound mixer: what goes into a recording made from the Record tab, each app and your mic at
its own level, changed while it records.

    clipper-mix.py          runs while the Record tab is open (ClipperMixer.qml); stops with it

It runs a PipeWire of its own (`pipewire -c`, like voice/clean-mic.py) with one filter-chain: eight
stereo inputs, each through a level of its own, mixed into one input called "Clipper mix"
(awl_clipper_mix), which gpu-screen-recorder records from. Each app playing gets an input (up to
seven), linked to it besides where it already plays, so what you hear doesn't change; the eighth is
your mic: awl's clean mic when it is on (your Audio Labs voice), else your usual mic.

Levels come from ~/.config/awl/clipper.json, "mix": {key: {"v": 0..2, "off": bool}}, key being the
app's name or "mic"; the mic is in only with "mic" on there. Changes are made at once, without
stopping anything. It says on stdout, in lines of JSON:
    {"t": "ready", "source": "awl_clipper_mix"}
    {"t": "sources", "list": [{"key", "name", "icon", "slot", "nodes"}]}   when what is playing changes;
                                                                  nodes: its PipeWire node ids, for level meters
"""
import ctypes
import json
import os
import signal
import subprocess
import sys
import tempfile
import time

HOME = os.path.expanduser("~")
SETTINGS = os.path.join(HOME, ".config/awl/clipper.json")
RUNTIME = os.environ.get("XDG_RUNTIME_DIR") or tempfile.gettempdir()
SLOTS = 8           # stereo inputs; the last is the mic
MIC = SLOTS
IN = "awl_clipper_mix_in"
OUT = "awl_clipper_mix"
LEFT = {"FL", "RL", "SL", "FLC", "TFL", "TRL"}
RIGHT = {"FR", "RR", "SR", "FRC", "TFR", "TRR"}
SKIP = ("Clipper", "gpu-screen-recorder", "gsr", "awl_call")  # never mixed in: our own, the recorder, a call a second time (voice/call-echo.py)


def conf():
    nodes, links = [], []
    for k in range(1, SLOTS + 1):
        for side in "lr":
            nodes.append(f'{{ type = builtin name = {side}{k} label = linear control = {{ "Mult" = 1 "Add" = 0 }} }}')
            links.append(f'{{ output = "{side}{k}:Out" input = "mix{side}:In {k}" }}')
    for side in "lr":
        gains = " ".join(f'"Gain {k}" = 1' for k in range(1, SLOTS + 1))
        nodes.append(f'{{ type = builtin name = mix{side} label = mixer control = {{ {gains} }} }}')
    inputs = " ".join(f'"{side}{k}:In"' for k in range(1, SLOTS + 1) for side in "lr")
    aux = " ".join(f"AUX{i}" for i in range(SLOTS * 2))
    pad = "\n                    "
    return f"""# Written by awl's scripts/clipper-mix.py while Clipper's Record tab is open; see there.
context.properties = {{ log.level = 0 }}
context.spa-libs = {{
    audio.convert.* = audioconvert/libspa-audioconvert
    support.*       = support/libspa-support
}}
context.modules = [
    {{ name = libpipewire-module-rt args = {{ }} flags = [ ifexists nofail ] }}
    {{ name = libpipewire-module-protocol-native }}
    {{ name = libpipewire-module-client-node }}
    {{ name = libpipewire-module-adapter }}
    {{ name = libpipewire-module-filter-chain
        args = {{
            node.description = "Clipper mix"
            media.name       = "Clipper mix"
            filter.graph = {{
                nodes = [{pad}{pad.join(nodes)}
                ]
                links = [{pad}{pad.join(links)}
                ]
                inputs  = [ {inputs} ]
                outputs = [ "mixl:Out" "mixr:Out" ]
            }}
            capture.props = {{
                node.name = "{IN}"
                node.description = "Clipper mix (in)"
                node.autoconnect = false
                node.passive = true
                node.dont-fallback = true
                audio.rate = 48000
                audio.channels = {SLOTS * 2}
                audio.position = [ {aux} ]
            }}
            playback.props = {{
                node.name = "{OUT}"
                node.description = "Clipper mix"
                media.class = Audio/Source
                node.virtual = true
                priority.session = 0
                priority.driver = 0
                audio.rate = 48000
                audio.channels = 2
                audio.position = [ FL FR ]
            }}
        }}
    }}
]
"""


def die_with_me():
    ctypes.CDLL("libc.so.6", use_errno=True).prctl(1, signal.SIGTERM)  # PR_SET_PDEATHSIG


def say(obj):
    sys.stdout.write(json.dumps(obj) + "\n")
    sys.stdout.flush()


def levels():
    try:
        with open(SETTINGS) as f:
            s = json.load(f)
    except (OSError, ValueError):
        return {}, False
    mix = s.get("mix") if isinstance(s.get("mix"), dict) else {}
    return mix, bool(s.get("mic"))


def gain(mix, key):
    m = mix.get(key) or {}
    if m.get("off"):
        return 0.0
    try:
        return max(0.0, min(2.0, float(m.get("v", 1))))
    except (TypeError, ValueError):
        return 1.0


def dump():
    try:
        return json.loads(subprocess.run(["pw-dump"], capture_output=True, text=True, timeout=5).stdout)
    except (OSError, ValueError, subprocess.TimeoutExpired):
        return []


def node_of(port):
    info = port.get("info", {})
    n = info.get("node-id", info.get("props", {}).get("node.id"))
    try:
        return int(n)
    except (TypeError, ValueError):
        return None


def default_source():
    try:
        return subprocess.run(["pactl", "get-default-source"], capture_output=True, text=True, timeout=5).stdout.strip()
    except (OSError, subprocess.TimeoutExpired):
        return ""


def run():
    path = os.path.join(RUNTIME, "awl-clipper-mix.conf")
    with open(path, "w") as f:
        f.write(conf())
    errors = open(os.path.join(RUNTIME, "awl-clipper-mix.log"), "w")
    child = subprocess.Popen(["pipewire", "-c", path], preexec_fn=die_with_me, stdout=errors, stderr=errors)
    began = time.time()
    stopping = False

    def stop(*_):
        nonlocal stopping
        stopping = True
    signal.signal(signal.SIGTERM, stop)
    signal.signal(signal.SIGINT, stop)

    slot_of = {}      # app key -> slot
    gone_since = {}   # app key -> when its last stream went
    said = None
    set_gains = {}
    told_ready = False
    linked = set()    # (out port id, in port id) we made
    while not stopping and child.poll() is None:
        objs = dump()
        nodes = {o["id"]: o for o in objs if o.get("type") == "PipeWire:Interface:Node"}
        ports = [o for o in objs if o.get("type") == "PipeWire:Interface:Port"]
        links = {(o["info"].get("output-port-id"), o["info"].get("input-port-id")) for o in objs if o.get("type") == "PipeWire:Interface:Link"}
        mine = next((i for i, n in nodes.items() if n["info"]["props"].get("node.name") == IN), None)
        filt = mine
        if mine is None:
            if not told_ready and time.time() - began > 15:
                say({"t": "failed", "why": "its mixer didn't appear in PipeWire"})
                break
            time.sleep(0.4)
            continue
        if not told_ready:
            say({"t": "ready", "source": OUT})
            told_ready = True
        inport = {p["info"]["props"].get("port.name"): p["id"] for p in ports
                  if node_of(p) == mine and p["info"].get("direction") == "input"}
        mix, mic_on = levels()

        # what is playing: apps' output streams, by app
        apps = {}
        for i, n in nodes.items():
            pr = n["info"]["props"]
            if pr.get("media.class") != "Stream/Output/Audio":
                continue
            name = pr.get("application.name") or pr.get("node.name") or ""
            if not name or any(name.startswith(s) for s in SKIP):
                continue
            apps.setdefault(name, {"icon": pr.get("application.icon-name") or pr.get("application.process.binary") or "", "nodes": []})["nodes"].append(i)
        now = time.time()
        for k in list(slot_of):
            if k in apps:
                gone_since.pop(k, None)
            elif now - gone_since.setdefault(k, now) > 3:
                del slot_of[k]
                gone_since.pop(k, None)
        for k in sorted(apps):
            if k not in slot_of:
                free = [s for s in range(1, SLOTS) if s not in slot_of.values()]
                if free:
                    slot_of[k] = free[0]

        # the mic: the clean mic if it's on, else the usual one
        mic_node = None
        if mic_on:
            want = "awl_clean_mic" if any(n["info"]["props"].get("node.name") == "awl_clean_mic" for n in nodes.values()) else default_source()
            mic_node = next((i for i, n in nodes.items() if n["info"]["props"].get("node.name") == want and want != OUT), None)

        # links wanted: each app's ports to its slot, the mic's to the last
        wanted = set()
        def link_node(node_id, slot):
            for p in ports:
                info = p["info"]
                if node_of(p) != node_id or info.get("direction") != "output":
                    continue
                if (info["props"].get("port.monitor") in (True, "true")):
                    continue
                ch = info["props"].get("audio.channel", "MONO")
                sides = ["l"] if ch in LEFT else ["r"] if ch in RIGHT else ["l", "r"]
                for side in sides:
                    to = inport.get(f"input_AUX{(slot - 1) * 2 + (0 if side == 'l' else 1)}")
                    if to is not None:
                        wanted.add((p["id"], to))
        for k, s in slot_of.items():
            for n in apps.get(k, {}).get("nodes", []):
                link_node(n, s)
        if mic_node is not None:
            link_node(mic_node, MIC)
        for a, b in wanted - links:
            subprocess.run(["pw-link", str(a), str(b)], capture_output=True, timeout=5)
        for a, b in (linked - wanted) & links:  # ours, no longer wanted (a slot given to another app)
            subprocess.run(["pw-link", "-d", str(a), str(b)], capture_output=True, timeout=5)
        linked = wanted

        # levels
        want_gains = {}
        for s in range(1, SLOTS + 1):
            key = "mic" if s == MIC else next((k for k, v in slot_of.items() if v == s), None)
            g = gain(mix, key) if key else 0.0
            if s == MIC and mic_node is None:
                g = 0.0
            want_gains[f"l{s}:Mult"] = g
            want_gains[f"r{s}:Mult"] = g
        changed = {k: v for k, v in want_gains.items() if set_gains.get(k) != v}
        if changed:
            params = " ".join(f'"{k}" {v:.4g}' for k, v in changed.items())
            r = subprocess.run(["pw-cli", "set-param", str(filt), "Props", f"{{ params = [ {params} ] }}"], capture_output=True, timeout=5)
            if r.returncode == 0:
                set_gains.update(changed)

        listing = [{"key": k, "name": k, "icon": apps.get(k, {}).get("icon", ""), "slot": s, "nodes": apps.get(k, {}).get("nodes", [])}
                   for k, s in sorted(slot_of.items(), key=lambda x: x[1])]
        if mic_on:
            listing.append({"key": "mic", "name": "Your mic", "icon": "mic", "slot": MIC, "nodes": [mic_node] if mic_node is not None else [], "clean": mic_node is not None and any(
                n["info"]["props"].get("node.name") == "awl_clean_mic" for i, n in nodes.items() if i == mic_node)})
        if listing != said:
            say({"t": "sources", "list": listing})
            said = listing
        time.sleep(0.5)
    if not told_ready and child.poll() is not None:
        say({"t": "failed", "why": "its PipeWire stopped (code " + str(child.returncode) + ")"})
    if child.poll() is None:
        child.terminate()
        try:
            child.wait(5)
        except subprocess.TimeoutExpired:
            child.kill()
    return 0


if __name__ == "__main__":
    if "-h" in sys.argv or "--help" in sys.argv:
        print(__doc__)
        sys.exit(0)
    sys.exit(run())
