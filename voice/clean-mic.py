#!/usr/bin/env python3
"""awl's clean mic: your microphone, cleaned up and tuned, as an input of its own called "awl clean
mic". Lex and Notes listen to it when it's on; other apps can pick it like any microphone, or it can
be made the default for every app (Audio Labs, or Config › Voice). Audio Labs (AudioLabs.qml) is
where it is tuned; its choices are in ~/.config/awl/audio-labs.json.

The steps: this computer's own sound taken out first (echo cancelling: PipeWire's echo-cancel with
WebRTC, part of pipewire-audio; whatever is playing is heard by the mic too, and the canceller takes
it back out), then awl's voice chain (voice/voicechain.py: noise removal, the gate, the six parts
of a voice with a level and evening each, pitch, smoothing, a limiter, volume).

Not a change to PipeWire's own setup: the shell runs this as a program of its own while the clean
mic is on (Voice.qml). It writes its setup to $XDG_RUNTIME_DIR and runs `pipewire -c` on it, so
turning it off takes it all away again. It watches audio-labs.json: a change to a knob is made at
once in the running chain, and nothing restarts it (that would take the mic from every app using it).

The computer's sound can also be let through (Settings' cleanMicEcho off, the status menu's "Block PC"
tile), say to let people on a call hear a song: the echo canceller keeps running, and the chain is
moved, live, to take the mic straight instead (target.object in PipeWire's default metadata, which
the session manager follows). "awl clean mic" itself stays, so apps recording from it keep it.

  clean-mic.py [--no-echo] [--mic SOURCE]
--no-echo: start with the computer's sound let through. After that, it follows cleanMicEcho in
awl's settings ($XDG_STATE_HOME/awl/settings.json; AWL_SETTINGS for tests).
The mic: --mic, or the default input unless that's the clean mic itself (made the default for every
app), then the first real microphone.
For tests: AWL_CLEAN_MIC_DRY=1 prints the setup instead of running it; AWL_AUDIO_LABS=PATH reads the
choices from PATH.
"""
import json
import math
import os
import signal
import subprocess
import sys
import time

import voicechain as vc

WEBRTC = "/usr/lib/spa-0.2/aec/libspa-aec-webrtc.so"
CHOICES = os.environ.get("AWL_AUDIO_LABS") or os.path.expanduser("~/.config/awl/audio-labs.json")
SETTINGS = os.environ.get("AWL_SETTINGS") or os.path.join(os.environ.get("XDG_STATE_HOME") or os.path.expanduser("~/.local/state"), "awl", "settings.json")


def choices():
    return vc.choices(CHOICES)



def sources():
    try:
        out = subprocess.run(["pactl", "list", "short", "sources"], capture_output=True, text=True, timeout=5).stdout
    except (OSError, subprocess.TimeoutExpired):
        return []
    return [line.split("\t")[1] for line in out.splitlines() if "\t" in line]


def real_mic(asked):
    """A microphone that isn't one of awl's own (which would be listening to itself)."""
    if asked and not asked.startswith("awl_"):
        return asked
    try:
        now = subprocess.run(["pactl", "get-default-source"], capture_output=True, text=True, timeout=5).stdout.strip()
    except (OSError, subprocess.TimeoutExpired):
        now = ""
    if now and not now.startswith("awl_") and not now.endswith(".monitor"):
        return now
    for s in sources():
        if not s.startswith("awl_") and not s.endswith(".monitor"):
            return s
    return ""


def props(d, indent):
    pad = " " * indent
    return "{\n" + "".join(f"{pad}    {k} = {v}\n" for k, v in d.items()) + pad + "}"


def graph(c, s):
    """voicechain's chain, as filter-chain's nodes and links."""
    nodes, links, first, last = vc.graph(c, s)
    out = []
    for n in nodes:
        knobs = " ".join(f'"{k}" = {v:.6g}' for k, v in n["control"].items())
        where = f"\n                        plugin = {n['plugin']}" if n["plugin"] else ""
        out.append(f"""                    {{
                        type   = {n["type"]}
                        name   = {n["name"]}{where}
                        label  = {n["label"]}
                        control = {{ {knobs} }}
                    }}""")
    joined = "\n".join(f'                    {{ output = "{a}" input = "{b}" }}' for a, b in links)
    return "\n".join(out), joined, first, last


def setup(mic, echo, rnnoise, c=None, block=True):
    c = c or choices()
    s = vc.shape()
    mono = {"audio.rate": 48000, "audio.channels": 1, "audio.position": "[ MONO ]"}
    target = {"target.object": f'"{mic}"'} if mic else {}
    clean = {"node.name": '"awl_clean_mic"', "node.description": '"awl clean mic"', "media.class": "Audio/Source", **mono}
    modules = []
    if echo:
        # a hidden in-between input; the filter chain after it makes "awl clean mic"
        between = {"node.name": '"awl_no_echo"', "node.description": '"awl clean mic (echo only)"',
                   "media.class": "Audio/Source", "node.virtual": "true", **mono}
        modules.append(f"""    {{ name = libpipewire-module-echo-cancel
        args = {{
            library.name = aec/libspa-aec-webrtc
            monitor.mode = true
            node.latency = 480/48000
            aec.args = {{
                webrtc.high_pass_filter = true
                webrtc.noise_suppression = {"false" if rnnoise else "true"}
                webrtc.gain_control = false
                webrtc.voice_detection = false
            }}
            capture.props = {props({"node.name": '"capture.awl_no_echo"', "node.passive": "true", "node.dont-fallback": "true", **target, **mono}, 12)}
            source.props = {props(between, 12)}
        }}
    }}""")
    src = {"target.object": '"awl_no_echo"'} if echo and block else target
    nodes, links, first, last = graph(c, s)
    modules.append(f"""    {{ name = libpipewire-module-filter-chain
        args = {{
            node.description = "awl clean mic"
            media.name       = "awl clean mic"
            filter.graph = {{
                nodes = [
{nodes}
                ]
                links = [
{links}
                ]
                inputs  = [ "{first}" ]
                outputs = [ "{last}" ]
            }}
            capture.props = {props({"node.name": '"capture.awl_clean_mic"', "node.passive": "true", "node.dont-fallback": "true",
                                    "state.restore-target": "false", **src, **mono}, 12)}
            playback.props = {props(clean, 12)}
        }}
    }}""")
    return f"""# Written by awl's voice/clean-mic.py each time the clean mic starts; see there.
# mic: {mic or "(the default)"}, this computer's sound taken out: {"yes" if echo and block else "no"}, plugins: {", ".join(k for k, v in s.items() if v) or "none"}
context.properties = {{
    log.level = 0
}}
context.spa-libs = {{
    audio.convert.* = audioconvert/libspa-audioconvert
    support.*       = support/libspa-support
}}
context.modules = [
    {{ name = libpipewire-module-rt args = {{ }} flags = [ ifexists nofail ] }}
    {{ name = libpipewire-module-protocol-native }}
    {{ name = libpipewire-module-client-node }}
    {{ name = libpipewire-module-adapter }}
{chr(10).join(modules)}
]
"""


# ---- the computer's sound: taken out, or let through
def blocking(default):
    """awl's setting: is the computer's sound taken out of the mic?"""
    try:
        with open(SETTINGS) as f:
            v = json.load(f).get("cleanMicEcho")
        return v if isinstance(v, bool) else default
    except (OSError, ValueError, AttributeError):
        return default


def node_id(name):
    try:
        for o in json.loads(subprocess.run(["pw-dump"], capture_output=True, text=True, timeout=5).stdout):
            if o.get("type") == "PipeWire:Interface:Node" and o.get("info", {}).get("props", {}).get("node.name") == name:
                return o["id"]
    except (OSError, ValueError, subprocess.TimeoutExpired):
        pass
    return None


def retarget(mic, block):
    """Moves the chain's input, live: to the echo-cancelled mic, or to the mic itself."""
    node = node_id("capture.awl_clean_mic")
    if node is None:
        return False
    to = "awl_no_echo" if block else mic
    try:
        if to:
            cmd = ["pw-metadata", "-n", "default", str(node), "target.object", to]
        else:  # the default input
            cmd = ["pw-metadata", "-n", "default", "-d", str(node), "target.object"]
        return subprocess.run(cmd, capture_output=True, timeout=5).returncode == 0
    except (OSError, subprocess.TimeoutExpired):
        return False


# ---- changing knobs in the running chain
def chain_node():
    """The id of the filter chain's input node, which takes the knobs."""
    try:
        for o in json.loads(subprocess.run(["pw-dump"], capture_output=True, text=True, timeout=5).stdout):
            if o.get("type") == "PipeWire:Interface:Node" and o.get("info", {}).get("props", {}).get("node.name") == "capture.awl_clean_mic":
                return o["id"]
    except (OSError, ValueError, subprocess.TimeoutExpired):
        pass
    return None


def turn(node, changed):
    """changed: {"step:Control": value}"""
    if node is None or not changed:
        return False
    params = " ".join(f'"{k}" {v:.6g}' for k, v in changed.items())
    try:
        return subprocess.run(["pw-cli", "set-param", str(node), "Props", f"{{ params = [ {params} ] }}"],
                              capture_output=True, timeout=5).returncode == 0
    except (OSError, subprocess.TimeoutExpired):
        return False


def die_with_me():
    """In the child, before pipewire starts: it ends when this program ends, however that happens
    (closed with SIGKILL, a crash), so no clean mic is left behind with nothing to stop it."""
    import ctypes
    ctypes.CDLL("libc.so.6", use_errno=True).prctl(1, signal.SIGTERM)  # PR_SET_PDEATHSIG


def run(mic, echo, rnnoise, block=True):
    path = os.path.join(os.environ.get("XDG_RUNTIME_DIR") or "/tmp", "awl-clean-mic.conf")
    child = None
    stopping = False

    def stop(*_):
        nonlocal stopping
        stopping = True
        if child and child.poll() is None:
            child.terminate()
    signal.signal(signal.SIGTERM, stop)
    signal.signal(signal.SIGINT, stop)

    def seen():
        try:
            return os.stat(CHOICES).st_mtime
        except OSError:
            return 0

    def seen_settings():
        try:
            return os.stat(SETTINGS).st_mtime
        except OSError:
            return 0

    while not stopping:
        c = choices()
        s = vc.shape()
        now = vc.flat(c, s)
        with open(path, "w") as f:
            f.write(setup(mic, echo, rnnoise, c, block))
        child = subprocess.Popen(["pipewire", "-c", path], preexec_fn=die_with_me)
        stamp, node, waited = seen(), None, 0.0
        sstamp, moved, next_try = seen_settings(), block, 0.0
        while not stopping and child.poll() is None:
            time.sleep(0.25)
            waited += 0.25
            # the computer's sound taken out or let through: the chain's input moved, nothing restarted
            if echo and seen_settings() != sstamp:
                sstamp = seen_settings()
                block = blocking(block)
            if echo and moved != block and time.monotonic() >= next_try:
                if retarget(mic, block):
                    moved = block
                else:
                    next_try = time.monotonic() + 2  # its input not there yet: again in a moment
            if seen() == stamp:
                continue
            stamp = seen()
            c = choices()
            if vc.shape() != s:  # a plugin installed or removed: start again
                child.terminate()
                try:
                    child.wait(5)
                except subprocess.TimeoutExpired:
                    child.kill()
                break
            want = vc.flat(c, s)
            changed = {k: v for k, v in want.items() if abs(v - now.get(k, math.nan)) > 1e-9 or k not in now}
            node = node or chain_node()
            if turn(node, changed):
                now = want
        else:
            if not stopping and child.poll() is not None:  # pipewire stopped by itself: not a loop of restarts
                return child.returncode or 1
    return 0


def stop_others():
    """--stop-others: ends every clean mic of this login but this program (Voice.qml's "start it
    fresh"): earlier copies of this program and pipewires running its setup, left behind or not. Only
    those of this user whose XDG_RUNTIME_DIR is ours, so a test's private one, or another login's, is
    left alone. Says how many it ended."""
    me, mine = os.getpid(), os.path.abspath(__file__)
    runtime = os.environ.get("XDG_RUNTIME_DIR") or "/tmp"
    conf = os.path.join(runtime, "awl-clean-mic.conf")
    found = []
    for d in os.listdir("/proc"):
        if not d.isdigit() or int(d) == me:
            continue
        try:
            if os.stat(f"/proc/{d}").st_uid != os.getuid():
                continue
            with open(f"/proc/{d}/cmdline", "rb") as f:
                cmd = [a.decode(errors="replace") for a in f.read().split(b"\0") if a]
            with open(f"/proc/{d}/environ", "rb") as f:
                env = dict(a.decode(errors="replace").split("=", 1) for a in f.read().split(b"\0") if b"=" in a)
        except OSError:
            continue
        ours = len(cmd) >= 2 and os.path.basename(cmd[0]).startswith("python") and os.path.abspath(cmd[1]) == mine
        theirs = len(cmd) >= 3 and os.path.basename(cmd[0]) == "pipewire" and cmd[1] == "-c" and cmd[2] == conf
        if (ours or theirs) and (env.get("XDG_RUNTIME_DIR") or "/tmp") == runtime:
            found.append(int(d))
    for pid in found:
        try:
            os.kill(pid, signal.SIGTERM)
        except OSError:
            pass
    for _ in range(20):  # 2 s for them to go, then made to
        if not [p for p in found if os.path.exists(f"/proc/{p}")]:
            break
        time.sleep(0.1)
    for pid in found:
        try:
            os.kill(pid, signal.SIGKILL)
        except OSError:
            pass
    print(f"stopped {len(found)}")
    return 0


def main(argv):
    if "-h" in argv or "--help" in argv:
        print(__doc__)
        return 0
    if "--stop-others" in argv:
        return stop_others()
    echo = os.path.exists(WEBRTC)  # the canceller runs whenever it's there; --no-echo lets the sound through
    block = "--no-echo" not in argv
    rnnoise = os.path.exists(vc.RNNOISE)
    mic = real_mic(argv[argv.index("--mic") + 1] if "--mic" in argv and argv.index("--mic") + 1 < len(argv) else "")
    if os.environ.get("AWL_CLEAN_MIC_DRY"):
        print(setup(mic, echo, rnnoise, block=block))
        return 0
    return run(mic, echo, rnnoise, block)


if __name__ == "__main__":
    sys.exit(main(sys.argv))
