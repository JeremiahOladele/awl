#!/usr/bin/env python3
"""Which apps are playing sound right now, for Duck.qml (sounds lowered when they overlap).

Follows PipeWire (pw-dump --monitor) and prints a JSON line each time the set of playing streams
changes: {"streams": [{id, app, binary, pid, chain, role, since}]}. A stream counts as playing while
its node is "running" (a paused player's stream goes idle or away). chain: the stream's process and
the processes it was started from, so a browser's sound (made by a helper process) is matched to its
window. Notification and event sounds are left out: they're too short to lower anything for.

    audiowatch.py           follow, printing a line per change
    audiowatch.py once      print the playing streams now and stop
"""
import json
import os
import subprocess
import sys
import time

SKIP_ROLES = {"notification", "event", "alarm", "phone-ring"}


def chain_of(pid):
    out, seen = [], set()
    while pid and pid > 1 and pid not in seen and len(out) < 12:
        seen.add(pid)
        out.append(pid)
        try:
            with open(f"/proc/{pid}/stat") as f:
                pid = int(f.read().rsplit(")", 1)[1].split()[1])
        except (OSError, ValueError, IndexError):
            break
    return out


class Watch:
    def __init__(self):
        self.nodes = {}   # id -> info
        self.since = {}   # id -> when it started running
        self.clients = {} # client id -> its process id
        self.said = None

    def take(self, objs):
        for o in objs:
            oid = o.get("id")
            if o.get("info") is None:
                self.nodes.pop(oid, None)
                self.since.pop(oid, None)
                continue
            if o.get("type") == "PipeWire:Interface:Client":
                cp = (o["info"].get("props") or {})
                # a stream of Qt's own PipeWire sound (awl's apps) has no process id itself: its client has
                self.clients[oid] = cp.get("application.process.id") or cp.get("pipewire.sec.pid") or 0
                continue
            if o.get("type") != "PipeWire:Interface:Node":
                continue
            info = o["info"]
            props = info.get("props") or {}
            if props.get("media.class") != "Stream/Output/Audio":
                continue
            old = self.nodes.get(oid, {})
            merged = dict(old)
            merged.update({k: v for k, v in info.items() if v is not None})
            if props:
                merged["props"] = dict(old.get("props") or {}, **props)
            self.nodes[oid] = merged

    def playing(self):
        out = []
        now = time.time()
        for oid, info in self.nodes.items():
            props = info.get("props") or {}
            if info.get("state") != "running":
                self.since.pop(oid, None)
                continue
            if str(props.get("media.role", "")).lower() in SKIP_ROLES:
                continue
            if props.get("node.name") == "awl_call_out":  # a call after voice/call-echo.py: its app is here already
                continue
            self.since.setdefault(oid, now)
            try:
                pid = int(props.get("application.process.id") or self.clients.get(int(props.get("client.id") or 0)) or 0)
            except (TypeError, ValueError):
                pid = 0
            out.append({"id": oid, "app": props.get("application.name") or props.get("node.name") or "",
                        "binary": props.get("application.process.binary") or "", "node": props.get("node.name") or "",
                        "pid": pid, "chain": chain_of(pid), "role": props.get("media.role") or "",
                        "since": round(self.since[oid], 2)})
        return sorted(out, key=lambda s: s["id"])

    def tell(self, force=False):
        now = self.playing()
        key = [(s["id"], s["app"]) for s in now]
        if force or key != self.said:
            self.said = key
            print(json.dumps({"streams": now}), flush=True)


def objects(stream):
    """The JSON arrays pw-dump prints, one after another."""
    dec = json.JSONDecoder()
    buf = ""
    for chunk in iter(lambda: stream.read1(65536) if hasattr(stream, "read1") else stream.read(65536), b""):
        buf += chunk.decode("utf-8", "replace")
        while True:
            buf = buf.lstrip()
            if not buf:
                break
            try:
                val, end = dec.raw_decode(buf)
            except ValueError:
                break
            buf = buf[end:]
            yield val if isinstance(val, list) else [val]


def main():
    once = sys.argv[1:2] == ["once"]
    w = Watch()
    if once:
        r = subprocess.run(["pw-dump", "--no-colors"], capture_output=True, text=True, timeout=10)
        w.take(json.loads(r.stdout or "[]"))
        return w.tell(force=True)
    while True:
        p = subprocess.Popen(["pw-dump", "--monitor", "--no-colors"], stdout=subprocess.PIPE, stderr=subprocess.DEVNULL)
        w.tell(force=True)
        try:
            for objs in objects(p.stdout):
                w.take(objs)
                w.tell()
        except BrokenPipeError:
            p.kill()
            return
        p.wait()
        w.nodes.clear()
        w.tell()
        time.sleep(3)  # PipeWire restarted: follow it again


if __name__ == "__main__":
    try:
        main()
    except KeyboardInterrupt:
        pass
