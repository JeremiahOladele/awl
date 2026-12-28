#!/usr/bin/env python3
"""Why an app that was just opened may have no window yet. Prints one JSON line:
  {"setup": true, "done": bytes, "total": bytes}  Steam is still downloading itself
  {"stale": true}    it runs, but since before this session, so it cannot show up here
  {}                 nothing special
app-state.py APP_ID [stop]   "stop" ends the app, so it can be started afresh."""
import glob
import json
import os
import re
import subprocess
import sys
import time

APP = sys.argv[1]
HOME = os.path.expanduser("~")


def read(path):
    try:
        with open(path, "rb") as f:
            return f.read()
    except OSError:
        return b""


def started(pid):
    fields = read("/proc/%s/stat" % pid).rpartition(b")")[2].split()
    return int(fields[19]) if len(fields) > 19 else 0


def mine():
    for path in glob.glob("/proc/[0-9]*"):
        try:
            if os.stat(path).st_uid == os.getuid():
                yield path[6:], read(path + "/comm").decode(errors="replace").strip()
        except OSError:
            pass


def running():
    out = subprocess.run(["flatpak", "ps", "--columns=application,pid"], capture_output=True, text=True).stdout
    # Flatpak can still list an app whose process has ended (one that failed to start): only those
    # that are there count, or a gone one reads as started before this session ("stuck")
    return [line.split()[1] for line in out.splitlines() if line.split()[:1] == [APP] and started(line.split()[1]) > 0]


def steam():
    """Steam's first start downloads about 1 GB in two rounds, sometimes without any window."""
    for home in (HOME + "/.var/app/com.valvesoftware.Steam/.local/share/Steam", HOME + "/.local/share/Steam"):
        log = home + "/logs/bootstrap_log.txt"
        try:
            if time.time() - os.stat(log).st_mtime > 20:
                continue
            with open(log, "rb") as f:
                f.seek(max(0, os.stat(log).st_size - 4000))
                found = re.findall(rb"Downloading update \(([\d,]+) of ([\d,]+) KB\)", f.read())
        except OSError:
            continue
        if found:
            done, total = (int(n.replace(b",", b"")) * 1000 for n in found[-1])
            return {"setup": True, "done": done, "total": total}
    return None


def stale(pids):
    screens = {pid: started(pid) for pid, name in mine() if name in ("Hyprland", "kwin_wayland")}
    current = os.environ.get("HYPRLAND_INSTANCE_SIGNATURE", "")
    here = next((started(p) for p in screens if current and read("/run/user/%d/hypr/%s/hyprland.lock" % (os.getuid(), current)).split()[:1] == [p.encode()]), 0)
    # Older than this session, and the session it belonged to is gone
    return bool(here and pids) and all(started(p) < here for p in pids) and not any(s < here for s in screens.values())


if sys.argv[2:] == ["stop"]:
    subprocess.run(["flatpak", "kill", APP])
    for _ in range(50):
        if not running():
            break
        time.sleep(0.1)
else:
    answer = {}
    pids = running()
    if stale(pids):
        answer = {"stale": True}
    elif APP == "com.valvesoftware.Steam" or APP == "steam":
        answer = steam() or {}
    print(json.dumps(answer))
