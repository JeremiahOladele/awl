#!/usr/bin/env python3
"""How much of the computer one app uses, once a second, as JSON lines:
  {"cpu": 0..1, "gpu": 0..1 or null, "memory": bytes, "total": bytes, "count": processes}
app-usage.py window ADDRESS...     the app owning these Hyprland windows
app-usage.py tray ID N             the app owning the N-th tray item with that id"""
import glob
import json
import os
import re
import subprocess
import sys
import time

TICKS = os.sysconf("SC_CLK_TCK")
CORES = os.cpu_count()
# Where an app begins: whatever started it is not part of it.
OUTSIDE = {"systemd", "Hyprland", "qs", "quickshell", "kwin_wayland", "plasmashell", "dbus-daemon", "dbus-broker",
           "bash", "zsh", "fish", "sh", "dash", "login", "sddm-helper"}


def read(path):
    try:
        with open(path) as f:
            return f.read()
    except (OSError, UnicodeDecodeError):
        return ""


def owners():
    if sys.argv[1] == "window":
        try:
            clients = json.loads(subprocess.run(["hyprctl", "clients", "-j"], capture_output=True, text=True).stdout)
        except ValueError:
            return []
        return [c["pid"] for c in clients if c["address"].removeprefix("0x") in sys.argv[2:]]
    script = os.path.join(os.path.dirname(os.path.abspath(__file__)), "stop-tray-app.sh")
    out = subprocess.run([script, sys.argv[2], sys.argv[3], "who"], capture_output=True, text=True).stdout
    return [int(p) for p in out.split() if p.isdigit()]


def processes():
    """Every process: parent, name and processor time used so far"""
    found = {}
    for folder in os.listdir("/proc"):
        if folder.isdigit():
            head, _, tail = read("/proc/%s/stat" % folder).rpartition(")")
            fields = tail.split()
            if len(fields) > 13:
                found[int(folder)] = (int(fields[1]), head.partition("(")[2], int(fields[11]) + int(fields[12]))
    return found


def family(roots, everyone):
    """All processes of the app: those it was started with as one unit, or else its whole tree."""
    app = set()
    shell, above = os.getpid(), set()  # awl, and everything that started it
    while shell in everyone and shell > 1:
        shell = everyone[shell][0]
        above.add(shell)
    ours = read("/proc/self/cgroup").strip().rpartition("::")[2]
    for pid in roots:
        group = read("/proc/%d/cgroup" % pid).strip().rpartition("::")[2]
        # The unit has to be the app's own, not one it shares with the shell that started it.
        if group != ours and re.match(r"app-.*\.(scope|service)$", os.path.basename(group)):
            for path in glob.glob(glob.escape("/sys/fs/cgroup" + group) + "/**/cgroup.procs", recursive=True):
                app.update(int(p) for p in read(path).split())
            continue
        while pid in everyone:
            parent = everyone[pid][0]
            if parent <= 1 or parent in above or everyone.get(parent, (0, "systemd"))[1] in OUTSIDE:
                break
            pid = parent
        app.add(pid)
    children = {}
    for pid, (parent, _, _) in everyone.items():
        children.setdefault(parent, []).append(pid)
    left = list(app)
    while left:
        for child in children.get(left.pop(), []):
            if child not in app:
                app.add(child)
                left.append(child)
    return app & everyone.keys()


def memory(pid):
    # Shared parts are divided among the processes sharing them.
    found = re.search(r"^Pss:\s+(\d+)", read("/proc/%d/smaps_rollup" % pid), re.M)
    if found:
        return int(found.group(1)) * 1024
    found = re.search(r"^VmRSS:\s+(\d+)", read("/proc/%d/status" % pid), re.M)
    return int(found.group(1)) * 1024 if found else 0


def graphics(app):
    """Graphics time per engine in ns, counted once per connection. None if nothing reports it."""
    engines, seen, known = {}, set(), False
    for pid in app:
        for path in glob.glob("/proc/%d/fdinfo/*" % pid):
            text = read(path)
            if "drm-client-id" not in text:
                continue
            fields = dict(re.findall(r"^(drm-[\w-]+):\s*(\S+)", text, re.M))
            who = (fields.get("drm-pdev"), fields["drm-client-id"])
            if who in seen:
                continue
            seen.add(who)
            for name, value in fields.items():
                if name.startswith("drm-engine-") and "capacity" not in name:
                    known = True
                    engines[name] = engines.get(name, 0) + int(value)
    return engines if known else {}


total = int(re.search(r"MemTotal:\s+(\d+)", read("/proc/meminfo")).group(1)) * 1024
roots, before = owners(), None
pause = 0.3
while roots:
    now, everyone = time.monotonic(), processes()
    app = family([r for r in roots if r in everyone], everyone)
    if not app:
        break
    times, engines = {p: everyone[p][2] for p in app}, graphics(app)
    if before:
        spent = now - before[0]
        ticks = sum(max(0, t - before[1].get(p, t)) for p, t in times.items())
        busy = max([0] + [v - before[2].get(k, v) for k, v in engines.items()])
        try:
            print(json.dumps({"cpu": min(1, ticks / TICKS / spent / CORES), "gpu": min(1, busy / 1e9 / spent),
                              "memory": sum(memory(p) for p in app), "total": total, "count": len(app)}), flush=True)
        except BrokenPipeError:
            break
        pause = 1
    before = (now, times, engines)
    time.sleep(pause)
