#!/usr/bin/env python3
"""awl's "Block PC", the other half: what this computer plays isn't sent to people by a screen share.

The clean mic takes this computer's sound out of your microphone (voice/clean-mic.py). But Discord, a
browser and the like can also record that sound straight from the speakers, next to the microphone, and
send it along with a shared screen. While Block PC is on, this silences those recordings, and only
those: the same app's microphone isn't touched. What you hear doesn't change.

It follows PipeWire. A recording counts when what it listens to is an output's own sound, an app's
sound, or a virtual microphone fed with either (not a microphone that only passes through one). It is silenced with PipeWire's "softMute", which the
session manager doesn't remember: nothing stays muted for the app's next recording, or its microphone.
Programs that record or listen on this computer itself (Clipper, OBS, volume meters, ...) are left alone.

  share-sound.py          follow, until stopped (then the sound goes through again);
                          prints {"blocked": ["Discord"]} as it changes
"""
import importlib.util
import json
import os
import queue
import signal
import subprocess
import sys
import threading
import time

HERE = os.path.dirname(os.path.abspath(__file__))
spec = importlib.util.spec_from_file_location("call_echo", os.path.join(HERE, "call-echo.py"))
ce = importlib.util.module_from_spec(spec)
spec.loader.exec_module(ce)

# They keep what they record here (or only show or change it), so it goes to nobody
LOCAL = ("awl", "quickshell", "echo-cancel", "gsr-", "gpu-screen-recorder", "obs", "kooha", "simplescreenrecorder",
         "audacity", "ffmpeg", "pw-record", "pw-cat", "parec", "pavucontrol", "plasma", "cava", "easyeffects", "jamesdsp",
         "wireplumber", "helvum", "qpwgraph", "carla")


def local(info):
    said = [ce.prop(info, k).lower() for k in ("application.name", "application.process.binary", "application.id", "node.name")]
    return any(s.startswith(w) or s.rsplit(".", 1)[-1].startswith(w) for s in said if s for w in LOCAL)


def plays_pc(ns, feeds, node, seen=frozenset()):
    """Does what comes out of this node have this computer's sound in it? A microphone sent on through a
    virtual output (as some noise removers do) is still only a microphone."""
    if node in seen:
        return False
    seen = seen | {node}
    info = ns.get(node, {})
    kind, into = ce.prop(info, "media.class"), feeds.get(node, ())
    if kind.startswith("Audio/Sink"):
        if ce.prop(info, "device.id") or not into:  # the speakers, or nothing plays there yet
            return True
        return any(plays_pc(ns, feeds, f, seen) for f in into)
    if kind.startswith("Stream/Output/Audio"):
        # the far end of a loopback or a filter: what goes in at its other end is what counts
        group = ce.prop(info, "node.link-group")
        ends = [i for i, n in ns.items() if group and i != node and ce.prop(n, "node.link-group") == group]
        if not ends:
            return True  # an app playing something
        return any(plays_pc(ns, feeds, e, seen) if ce.prop(ns[e], "media.class").startswith("Audio/Sink")
                   else any(plays_pc(ns, feeds, f, seen) for f in feeds.get(e, ())) for e in ends)
    return any(plays_pc(ns, feeds, f, seen) for f in into)  # a microphone: a virtual one can be played into


def recordings(objs):
    """{node: app's name} of the recordings of this computer's sound that an app could be sending on"""
    ns, feeds = ce.nodes(objs), {}
    for _, l in ce.links(objs):
        feeds.setdefault(l.get("input-node-id"), set()).add(l.get("output-node-id"))
    out = {}
    for i, n in ns.items():
        if ce.prop(n, "media.class") != "Stream/Input/Audio" or local(n):
            continue
        # one that asks for an output's sound is known before it's linked: nothing slips through
        from_ = feeds.get(i)
        if any(plays_pc(ns, feeds, f) for f in from_) if from_ else ce.prop(n, "stream.capture.sink").lower() == "true":
            out[i] = nice(ce.prop(n, "application.name") or ce.prop(n, "node.name"))
    return out


def nice(name):
    return "Discord" if name.lower().startswith("discord") else name or "An app"


def silence(node, channels, flip):
    """Said while a stream is still starting, this is noted but not done, and the same again is ignored as no
    change: so the volume differs by a hair (-140 dB) each time, and it's said again as the stream starts."""
    vols = " ".join(["0.0000001" if flip else "0.0"] * channels)
    ce.run_quiet("pw-cli", "set-param", str(node), "Props", "{ softMute: true softVolumes: [ %s ] }" % vols)


def let_through(node, channels):
    ce.run_quiet("pw-cli", "set-param", str(node), "Props", "{ softMute: false softVolumes: [ %s ] }" % " ".join(["1.0"] * channels))


AGAIN = (0.05, 0.15, 0.4, 1.0, 2.0)  # seconds after a recording starts (or goes on after a pause)

ECHO = 0.3    # seconds in which a report is taken for the answer to what was just said
STEADY = 2.0  # and now and then while it goes on, whatever happened


class Shares(ce.Calls):
    def __init__(self):
        super().__init__()
        self.muted, self.said = {}, None  # node: {name, state, flip, last: said at, due: when to say it again}

    def take(self, batch):
        """Something else can set a recording's volume, even to what it was: PipeWire goes by that from then
        on and the silence is lost, though it still says softMute. Each time it's said here it differs by a
        hair, so a report that is the same as the last one, or has another volume, came from elsewhere."""
        before = {i: self.props(i) for i in self.muted}
        super().take(batch)
        for o in batch:
            i, params = o.get("id"), (o.get("info") or {}).get("params") or {}
            if i not in before or not params.get("Props"):
                continue
            a, b = before[i], self.props(i)
            echo = time.monotonic() - self.muted[i]["last"] < ECHO
            if (a == b and not echo) or any(a.get(k) != b.get(k) for k in ("volume", "mute", "channelVolumes")):
                self.soon(i)

    def soon(self, node):
        t, m = time.monotonic(), self.muted[node]
        m["due"] = sorted({max(t, m["last"] + 0.1), t + 0.5, *m["due"]})[:8]

    def props(self, node):
        for p in ((self.objs.get(node, {}).get("info") or {}).get("params") or {}).get("Props") or []:
            if "softMute" in p:
                return p
        return {}

    def channels(self, node):
        return len(self.props(node).get("channelVolumes") or ()) or 2

    def look(self):
        t, now = time.monotonic(), recordings(self.objs)
        for i in list(self.muted):
            if i not in now:  # gone, or moved to a microphone: that goes through
                if i in self.objs:
                    let_through(i, self.channels(i))
                del self.muted[i]
        for i, name in now.items():
            state = self.objs[i]["info"].get("state")
            m = self.muted.get(i)
            if not m or (state == "running" and m["state"] != "running"):
                m = self.muted[i] = {"name": name, "state": state, "flip": not (m and m["flip"]), "due": [t] + [t + s for s in AGAIN], "last": 0.0}
            m["state"] = state
            p = self.props(i)
            undone = p and (p["softMute"] is False or max(p.get("softVolumes") or [0]) > 0.001)
            if undone and (not m["due"] or m["due"][0] > t + 0.05):
                m["due"].insert(0, t + 0.05)
            if m["due"] and m["due"][0] <= t:
                m["due"] = [d for d in m["due"] if d > t]
                m["flip"], m["last"] = not m["flip"], t
                if not m["due"] and state == "running":
                    m["due"] = [t + STEADY]
                silence(i, self.channels(i), m["flip"])
        self.say()

    def wait(self):
        """Seconds until something is to be said again, or None"""
        due = [m["due"][0] for m in self.muted.values() if m["due"]]
        return max(0.0, min(due) - time.monotonic()) if due else None

    def say(self):
        names = sorted({m["name"] for m in self.muted.values()})
        if names != self.said:
            self.said = names
            print(json.dumps({"blocked": names}), flush=True)

    def let_go(self):
        for i in self.muted:
            let_through(i, self.channels(i))
        self.muted = {}
        self.say()


def follow():
    news, stopping, me, dump = queue.Queue(), threading.Event(), Shares(), None
    for s in (signal.SIGTERM, signal.SIGINT):
        signal.signal(s, lambda *_: (stopping.set(), news.put(None)))

    def read(p):
        for batch in ce.objects(p.stdout):
            news.put(batch)
        news.put(None)
    try:
        while not stopping.is_set():
            dump = subprocess.Popen(["pw-dump", "--monitor", "--no-colors"], stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, preexec_fn=ce.die_with_me)
            threading.Thread(target=read, args=(dump,), daemon=True).start()
            alive = True
            while alive and not stopping.is_set():
                try:
                    batch = news.get(timeout=me.wait())
                    while True:
                        if batch is None:
                            alive = False
                            break
                        me.take(batch)
                        batch = news.get_nowait()
                except queue.Empty:
                    pass
                if alive:
                    me.look()
            if not stopping.is_set():  # PipeWire restarted: follow it again
                dump.kill()
                me = Shares()
                stopping.wait(3)
    finally:
        me.let_go()
        if dump and dump.poll() is None:
            dump.terminate()
    return 0


if __name__ == "__main__":
    if "-h" in sys.argv or "--help" in sys.argv:
        print(__doc__)
    else:
        sys.exit(follow())
