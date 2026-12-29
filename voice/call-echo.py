#!/usr/bin/env python3
"""awl's "take my echo out of calls": on a call, the other person's speakers can play your voice into
their microphone, and you hear yourself a moment later. This takes your voice back out of what
arrives, on your side, whatever they use.

The filter is awl's own (voice/call-echo.cpp, a LADSPA plugin built by voice/build.sh): it compares
what arrives with what you say. It does nothing until it finds you in there, so other calls go through
as they came (21 ms later).

It follows PipeWire. When a call app (Discord, a browser, ...) both listens to a microphone and plays
sound, it runs `pipewire -c` on a setup of its own: an output for them ("awl call", which awl's lists leave
out), then the filter, heard on your usual output. The app's sound is sent there (target.object in PipeWire's default
metadata, which the session manager follows) and the microphone the app listens to is linked to the
filter too. When the call is over, everything goes back and nothing is left running. If this program
or its pipewire stops, the hidden output goes away and the apps play to the usual output by themselves.

An app whose sound you sent to an output yourself is left there.

  call-echo.py            follow, until stopped; prints {"on": true, "apps": ["Discord"]} as it changes
  call-echo.py check      is the filter built?
For tests: AWL_CALL_ECHO_DRY=1 prints the setup and stops; AWL_CALL_ECHO_PLUGIN=PATH, another filter.
"""
import ctypes
import json
import os
import queue
import shutil
import signal
import subprocess
import sys
import threading
import time

HERE = os.path.dirname(os.path.abspath(__file__))
PLUGIN = os.environ.get("AWL_CALL_ECHO_PLUGIN") or os.path.join(HERE, "call-echo.so")
sys.path.insert(0, os.path.join(os.path.dirname(HERE), "scripts"))
from audiowatch import objects  # noqa: E402  (pw-dump's output, array by array)

SINK, PASS, IN, OUT = "awl_call", "awl_call_pass", "awl_call_in", "awl_call_out"
# Apps people have calls in: only these are touched (a game or a recorder that listens to the
# microphone isn't delayed for it; an assistant such as Claude doesn't send you back to yourself)
CALLS = ("discord", "vesktop", "webcord", "legcord", "webrtc", "zoom", "teams", "skype", "telegram", "signal",
         "element", "slack", "whatsapp", "whatsie", "jitsi", "mumble", "teamspeak", "linphone", "jami",
         "flare", "qtwebengine", "firefox", "librewolf", "zen", "chrom", "brave", "vivaldi", "opera", "edge")
NOT = ("claude", "chatgpt", "awl_", "quickshell")
LINGER = 5  # seconds an app may stop listening (picking another microphone) before the call is over


def setup():
    return f"""# Written by awl's voice/call-echo.py for each call; see there.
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
    # where the apps play: plainly stereo, so nothing of theirs can land in the microphone's channel
    {{ name = libpipewire-module-loopback
        args = {{
            node.description = "awl call"
            audio.rate = 48000
            audio.position = [ FL FR ]
            capture.props = {{
                node.name = "{SINK}"
                media.class = Audio/Sink
                node.virtual = true
                priority.session = 0
                priority.driver = 0
                state.restore-props = false
            }}
            playback.props = {{
                node.name = "{PASS}"
                media.class = Stream/Output/Audio/Internal
                node.autoconnect = false
                state.restore-target = false
                state.restore-props = false
            }}
        }}
    }}
    {{ name = libpipewire-module-filter-chain
        args = {{
            node.description = "awl call"
            media.name       = "awl call"
            filter.graph = {{
                nodes = [ {{ type = ladspa name = echo plugin = "{PLUGIN}" label = awl_call_echo control = {{ "Strength" = 1.0 }} }} ]
                inputs  = [ "echo:In L" "echo:In R" "echo:Mic" ]
                outputs = [ "echo:Out L" "echo:Out R" ]
            }}
            # the call's left and right, and your microphone in the third (a channel PipeWire knows:
            # it silences AUX ones next to those). Linked by hand; "Internal" keeps it out of lists
            capture.props = {{
                node.name = "{IN}"
                media.class = Stream/Input/Audio/Internal
                node.autoconnect = false
                state.restore-target = false
                state.restore-props = false
                audio.rate = 48000
                audio.channels = 3
                audio.position = [ FL FR LFE ]
            }}
            playback.props = {{
                node.name = "{OUT}"
                state.restore-target = false
                state.restore-props = false
                audio.rate = 48000
                audio.channels = 2
                audio.position = [ FL FR ]
            }}
        }}
    }}
]
"""


# ---- what is there (pw-dump's objects by id)
def nodes(objs):
    return {i: (o.get("info") or {}) for i, o in objs.items() if o.get("type") == "PipeWire:Interface:Node"}


def prop(info, k):
    return str((info.get("props") or {}).get(k) or "")


def names(info):
    return " ".join(prop(info, k) for k in ("application.name", "application.process.binary", "application.id",
                                            "pipewire.access.portal.app_id", "node.name")).lower()


def is_call_app(info):
    n = names(info)
    return any(c in n for c in CALLS) and not any(c in n for c in NOT)


def same_app(a, b):
    """Two streams of one app: the same process, the same connection, or the same program by name"""
    return any(prop(a, k) and prop(a, k) == prop(b, k) for k in ("application.process.id", "client.id", "application.process.binary", "application.name"))


def ports(objs, node, way):
    """{channel: port id} of a node, without a sink's monitor ports unless there are only those"""
    out, mon = {}, {}
    for i, o in objs.items():
        if o.get("type") != "PipeWire:Interface:Port":
            continue
        info = o.get("info") or {}
        p = info.get("props") or {}
        if p.get("node.id") == node and info.get("direction") == way:
            (mon if p.get("port.monitor") else out)[p.get("audio.channel") or str(p.get("port.id"))] = i
    return out or mon


def links(objs):
    for i, o in objs.items():
        if o.get("type") == "PipeWire:Interface:Link":
            yield i, (o.get("info") or {})


def by_name(objs, name):
    return next((i for i, n in nodes(objs).items() if prop(n, "node.name") == name), None)


def calls(objs):
    """The calls going on: ({stream that plays: its app's name}, the microphone they listen to)"""
    ns = nodes(objs)
    feeds = {}
    for _, l in links(objs):
        feeds.setdefault(l.get("input-node-id"), []).append(l.get("output-node-id"))
    playing, mic = {}, None
    for i, n in ns.items():
        if prop(n, "media.class") != "Stream/Input/Audio" or not is_call_app(n):
            continue
        mics = [m for m in feeds.get(i, []) if prop(ns.get(m, {}), "media.class").startswith("Audio/Source")]
        if not mics:
            continue  # listening to nothing, or to the computer's sound (a shared screen's)
        outs = {j: prop(o, "application.name") or prop(o, "node.name") for j, o in ns.items()
                if prop(o, "media.class") == "Stream/Output/Audio" and is_call_app(o) and same_app(n, o)}
        if outs:
            playing.update(outs)
            mic = mics[0]
    return playing, mic


def run_quiet(*cmd):
    try:
        return subprocess.run(cmd, capture_output=True, text=True, timeout=4)
    except (OSError, subprocess.TimeoutExpired):
        return None


def sent_by_hand(stream):
    """Did you (or the session manager, from last time) send this stream to an output of its own?"""
    r = run_quiet("pw-metadata", "-n", "default", str(stream))
    for line in (r.stdout if r else "").splitlines():
        if "key:'target.object'" in line or "key:'target.node'" in line:
            v = line.split("value:'", 1)[-1].split("'")[0]
            if v not in ("", "-1", SINK):
                return True
    return False


def die_with_me():
    ctypes.CDLL("libc.so.6", use_errno=True).prctl(1, signal.SIGTERM)  # PR_SET_PDEATHSIG


class Calls:
    def __init__(self):
        self.objs, self.child, self.sent, self.left = {}, None, set(), set()
        self.quiet_since, self.told, self.retry = None, None, 0.0

    def take(self, batch):
        for o in batch:
            i = o.get("id")
            if o.get("info") is None and o.get("type") != "PipeWire:Interface:Metadata":
                self.objs.pop(i, None)
                self.sent.discard(i)  # its number can go to another stream
                self.left.discard(i)
                continue
            old = self.objs.get(i)
            if old and old.get("info") and o.get("info"):
                info = dict(old["info"])
                info.update({k: v for k, v in o["info"].items() if v is not None})
                if o["info"].get("props"):
                    info["props"] = dict(old["info"].get("props") or {}, **o["info"]["props"])
                o = {**old, **o, "info": info}
            self.objs[i] = o

    def tell(self, apps):
        now = {"on": bool(apps), "apps": sorted(set(apps))}
        if now != self.told:
            self.told = now
            print(json.dumps(now), flush=True)

    def start(self):
        path = os.path.join(os.environ.get("XDG_RUNTIME_DIR") or "/tmp", "awl-call-echo.conf")
        with open(path, "w") as f:
            f.write(setup())
        self.child = subprocess.Popen(["pipewire", "-c", path], preexec_fn=die_with_me, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)

    def link(self, a, b, passive=False):
        have = {(l.get("output-port-id"), l.get("input-port-id")) for _, l in links(self.objs)}
        if (a, b) not in have:
            run_quiet("pw-link", *(["-P"] if passive else []), str(a), str(b))

    def send(self, stream):
        if stream in self.sent or stream in self.left:
            return
        if sent_by_hand(stream):
            self.left.add(stream)
            return
        if (r := run_quiet("pw-metadata", "-n", "default", str(stream), "target.object", SINK)) and r.returncode == 0:
            self.sent.add(stream)

    def end(self):
        """Every app back to the usual output, then the filter away"""
        for s in list(self.sent):
            run_quiet("pw-metadata", "-n", "default", "-d", str(s), "target.object")
        self.sent.clear()
        self.left.clear()
        if self.child:
            time.sleep(0.3)  # they move first: no gap
            if self.child.poll() is None:
                self.child.terminate()
                try:
                    self.child.wait(3)
                except subprocess.TimeoutExpired:
                    self.child.kill()
            self.child = None
        self.tell([])

    def look(self):
        playing, mic = calls(self.objs)
        if not playing:
            if self.child and self.quiet_since is None:
                self.quiet_since = time.monotonic()
            if self.child and time.monotonic() - self.quiet_since >= LINGER:
                self.quiet_since = None
                self.end()
            return
        self.quiet_since = None
        if self.child and self.child.poll() is not None:  # stopped by itself: the apps are back already
            self.child = None
            self.sent.clear()
            self.retry = time.monotonic() + 20
            self.tell([])
        if not self.child:
            if time.monotonic() >= self.retry:
                self.start()
            return  # its parts show up in a moment
        sink, by, inn, out = (by_name(self.objs, n) for n in (SINK, PASS, IN, OUT))
        if None in (sink, by, inn, out):
            return
        heard, to, said = ports(self.objs, by, "output"), ports(self.objs, inn, "input"), ports(self.objs, mic, "output")
        if not {"FL", "FR"} <= set(heard) or not {"FL", "FR", "LFE"} <= set(to) or not said:
            return
        self.link(heard["FL"], to["FL"])
        self.link(heard["FR"], to["FR"])
        voice = said.get("MONO") or said.get("FL") or next(iter(said.values()))
        for i, l in links(self.objs):  # another microphone picked meanwhile: not both
            if l.get("input-port-id") == to["LFE"] and l.get("output-port-id") != voice:
                run_quiet("pw-link", "-d", str(i))
        self.link(voice, to["LFE"], passive=True)
        got = {l.get("output-node-id") for _, l in links(self.objs)}
        if out not in got:  # not heard anywhere yet: the apps stay where they are
            return
        for s in playing:
            self.send(s)
        self.tell([playing[s] for s in playing if s in self.sent])


def build():
    """From a git checkout: the filter is built the first time, and again when an update changed it"""
    try:
        if os.path.exists(PLUGIN) and os.path.getmtime(PLUGIN) >= os.path.getmtime(os.path.join(HERE, "call-echo.cpp")):
            return
    except OSError:
        return
    if os.access(HERE, os.W_OK) and shutil.which("g++") and "AWL_CALL_ECHO_PLUGIN" not in os.environ:
        subprocess.run(["sh", os.path.join(HERE, "build.sh")], stdout=subprocess.DEVNULL)


def follow():
    build()
    if not os.path.exists(PLUGIN):
        print(json.dumps({"error": "not built"}), flush=True)
        return 1
    me, news, stopping = Calls(), queue.Queue(), threading.Event()
    signal.signal(signal.SIGTERM, lambda *_: stopping.set())
    signal.signal(signal.SIGINT, lambda *_: stopping.set())
    dump = None

    def read(p):
        for batch in objects(p.stdout):
            news.put(batch)
        news.put(None)
    try:
        while not stopping.is_set():
            dump = subprocess.Popen(["pw-dump", "--monitor", "--no-colors"], stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, preexec_fn=die_with_me)
            threading.Thread(target=read, args=(dump,), daemon=True).start()
            alive = True
            while alive and not stopping.is_set():
                # what came in; with nothing new, only a call needs looking after
                fresh = False
                try:
                    batch = news.get(timeout=0.5)
                    time.sleep(0.05)  # changes come in bunches
                    while True:
                        if batch is None:
                            alive = False
                            break
                        me.take(batch)
                        fresh = True
                        batch = news.get_nowait()
                except queue.Empty:
                    pass
                if alive and (fresh or me.child):
                    me.look()
            if not stopping.is_set():  # PipeWire restarted: follow it again
                me.end()
                me = Calls()
                stopping.wait(3)
    finally:
        me.end()
        if dump and dump.poll() is None:
            dump.terminate()
    return 0


if __name__ == "__main__":
    if "-h" in sys.argv or "--help" in sys.argv:
        print(__doc__)
    elif "check" in sys.argv:
        print("yes" if os.path.exists(PLUGIN) else "no")
    elif os.environ.get("AWL_CALL_ECHO_DRY"):
        print(setup())
    else:
        sys.exit(follow())
