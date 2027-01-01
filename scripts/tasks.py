#!/usr/bin/env python3
"""Task Manager's engine: every program running, grouped into the apps people know, with how much
of the processor and memory each uses; ending them when asked.

  tasks.py serve     one line of JSON every 1.5 s (fewer when asked to rest); reads commands on stdin
  tasks.py once      one sample, then exits (for checking); tasks.py report: with the report

Commands, one JSON object a line:
  {"k": "end", "pids": [..], "force": false}   asks them to close (SIGTERM; force: SIGKILL), each
                                                with everything it started; only your own programs
  {"k": "rest"} / {"k": "watch"}               every 5 s while out of sight / back to 1.5 s
  {"k": "report", "on": true}                  each sample also has "report": what every part of awl
                                                costs (Parts, for the Performance tab)

A sample: {"t": "tasks", "cpu", "memory": {"used", "total"}, "cores", "groups": [...]}. A group:
{"id", "name", "icon", "kind": "app" | "awl" | "background" | "system", "cpu" (percent of the whole
processor), "memory" (bytes it has to itself), "window" (an address to switch to, or ""),
"ending": [can it be ended], "procs": [{"pid", "name", "cpu", "memory"}]}.

Memory is each program's own (resident minus shared pages), so programs that share libraries
aren't counted twice and the groups add up to about what the system says is used.
"""
import glob
import json
import os
import re
import select
import signal
import subprocess
import sys
import time

PROC = "/proc"
TICK = os.sysconf("SC_CLK_TCK")
PAGE = os.sysconf("SC_PAGE_SIZE")
CORES = os.cpu_count() or 1
ME = os.getuid()
SELF = os.getpid()
AWL = os.environ.get("AWL_TASKS_DIR") or os.path.dirname(os.path.dirname(os.path.abspath(__file__)))  # (tests: another copy)

# Where an app's family tree stops: what starts apps rather than being one
STARTERS = {"systemd", "init", "Hyprland", "kwin_wayland", "kwin_x11", "plasmashell", "startplasma-way", "sddm-helper",
            "uwsm", "dbus-daemon", "dbus-broker", "keep-shell.sh", "kdeinit5", "ksmserver", "login", "sshd", "gnome-shell",
            "konsole", "alacritty", "kitty", "foot", "wezterm-gui", "fish", "bash", "zsh", "sh", "tmux: server", "flatpak-portal"}
# Never offered to end: the desktop itself would stop working
CRITICAL = {"systemd", "Hyprland", "kwin_wayland", "dbus-daemon", "dbus-broker", "pipewire", "wireplumber", "pipewire-pulse",
            "xdg-desktop-portal", "xdg-desktop-portal-hyprland", "xdg-desktop-portal-gtk", "xdg-desktop-portal-kde",
            "Xwayland", "plasmashell", "ksmserver", "kded6", "polkit-kde-authentication-agent-1", "gnome-keyring-daemon",
            "kwalletd6", "ksecretd", "at-spi-bus-launcher", "at-spi2-registryd", "sddm", "startplasma-wayland", "keep-shell.sh"}
# awl's own apps and helpers, by what they run
AWL_APPS = {"Terminal.qml": ("Terminal", "awl-terminal"), "SettingsApp.qml": ("Settings", "awl-settings"),
            "Config.qml": ("Config", "awl-config"), "Store.qml": ("Installer", "awl-store"), "NotesApp.qml": ("Notes", "awl-notes"),
            "FilesApp.qml": ("Files Plus", "awl-files"), "ClipperReview.qml": ("Clipper", "awl-clipper"), "ClipperApp.qml": ("Clipper", "awl-clipper"), "AudioLabs.qml": ("Audio Labs", "awl-audiolabs"), "Airlock.qml": ("Airlock", "awl-airlock"),
            "TaskManager.qml": ("Task Manager", "awl-tasks"), "DriveManager.qml": ("Drive Manager", "awl-drives"), "FilePicker.qml": ("File picker", "awl-files")}
AWL_HELPERS = {"lex.py": "Lex", "brain.py": "Lex's brain", "clean-mic.py": "Clean mic", "watch.py": "Mic and camera watch",
               "files.py": "Files Plus (keeping its list)", "search.py": "Quick search", "clipper.py": "Clipper",
               "stats.py": "Performance numbers", "tasks.py": "Task Manager", "workspaces.py": "Workspaces",
               "see.py": "Picture search", "notes.py": "Notes", "store.py": "Installer", "airlock.py": "Airlock", "keep-shell.sh": "awl"}


def critical(p):
    """Part of the desktop itself (comm is cut at 15 letters, so the program's own name counts too)."""
    names = {p["comm"], os.path.basename(p["argv"][0]) if p["argv"] else ""}
    return bool(names & CRITICAL) or any(n.startswith(("xdg-desktop-portal", "polkit-", "kwin_wayland", "org_kde_powerdevil")) for n in names)


def read(path, binary=False):
    try:
        with open(path, "rb" if binary else "r") as f:
            return f.read()
    except OSError:
        return b"" if binary else ""


def processes():
    """{pid: {ppid, uid, comm, argv, ticks, memory}}"""
    out = {}
    for d in os.listdir(PROC):
        if not d.isdigit():
            continue
        pid = int(d)
        stat = read(f"{PROC}/{d}/stat")
        if not stat:
            continue
        try:
            close = stat.rindex(")")
            comm = stat[stat.index("(") + 1:close]
            fields = stat[close + 2:].split()
            ppid, ticks = int(fields[1]), int(fields[11]) + int(fields[12])
            if fields[0] == "Z":
                continue
            statm = read(f"{PROC}/{d}/statm").split()
            memory = (int(statm[1]) - int(statm[2])) * PAGE if len(statm) > 2 else 0
            uid = os.stat(f"{PROC}/{d}").st_uid
        except (ValueError, IndexError, OSError):
            continue
        if ppid == 2 or pid == 2:
            continue  # the kernel's own threads
        argv = [a.decode(errors="replace") for a in read(f"{PROC}/{d}/cmdline", True).split(b"\0") if a]
        out[pid] = {"ppid": ppid, "uid": uid, "comm": comm, "argv": argv, "ticks": ticks, "memory": max(0, memory)}
    return out


def windows():
    """{pid: (address, class, title)} of the windows open in Hyprland (none outside it)."""
    try:
        r = subprocess.run(["hyprctl", "clients", "-j"], capture_output=True, text=True, timeout=3)
        return {c["pid"]: (c["address"], c.get("class", ""), c.get("title", "")) for c in json.loads(r.stdout or "[]") if c.get("pid", 0) > 0}
    except (OSError, ValueError, subprocess.SubprocessError):
        return {}


_entries = None


def desktop_entries():
    """{lowercase id or WM class or program: (Name, Icon)}, read once."""
    global _entries
    if _entries is not None:
        return _entries
    _entries = {}
    dirs = [os.environ.get("XDG_DATA_HOME") or os.path.expanduser("~/.local/share")]
    dirs += (os.environ.get("XDG_DATA_DIRS") or "/usr/local/share:/usr/share").split(":")
    dirs += [os.path.expanduser("~/.local/share/flatpak/exports/share"), "/var/lib/flatpak/exports/share"]
    for d in reversed(dirs):  # the user's own win
        for path in glob.glob(os.path.join(d, "applications", "*.desktop")):
            keys, inside = {}, False
            for line in read(path).splitlines():
                if line.startswith("["):
                    inside = line.strip() == "[Desktop Entry]"
                elif inside and "=" in line:
                    k, v = line.split("=", 1)
                    keys.setdefault(k.strip(), v.strip())
            if not keys.get("Name") or keys.get("NoDisplay") == "true":
                continue
            value = (keys["Name"], keys.get("Icon", ""))
            ident = os.path.basename(path)[:-8].lower()
            _entries[ident] = value
            _entries.setdefault(ident.rsplit(".", 1)[-1], value)
            if keys.get("StartupWMClass"):
                _entries[keys["StartupWMClass"].lower()] = value
            try:
                exe = os.path.basename(keys.get("Exec", "").split()[0]).lower()
                if exe and exe not in ("env", "flatpak", "python3", "sh", "bash", "qs"):
                    _entries.setdefault(exe, value)
            except IndexError:
                pass
    return _entries


def script_of(argv):
    """The script a python, node, sh or qs process runs."""
    for a in argv[1:]:
        if a.endswith((".py", ".qml", ".sh", ".js")):
            return os.path.basename(a)
    return ""


def program(p):
    """A plain name for one process."""
    argv, comm = p["argv"], p["comm"]
    if argv:
        exe = os.path.basename(argv[0].split(" ")[0])  # Electron apps put their whole command in the first
        if comm in ("qs", "quickshell") or exe in ("qs", "quickshell"):
            s = script_of(argv)
            if s in AWL_APPS:
                return AWL_APPS[s][0]
            return "awl" if "-c" in argv or not s else s
        if exe.startswith("python") or exe in ("node", "sh", "bash") and script_of(argv):
            s = script_of(argv)
            return AWL_HELPERS.get(s, s) if s else exe
        kind = next((a.split("=", 1)[1] for a in " ".join(argv).split() if a.startswith("--type=")), "")
        part = {"renderer": "pages", "gpu-process": "graphics", "zygote": "helper", "utility": "helper"}.get(kind, kind)
        if len(exe) > len(comm) and exe.lower().startswith(comm.lower()[:6]):
            comm = exe  # comm is cut at 15 letters
        if part:
            return f"{comm} ({part})"  # a browser or Electron app's helper
    return comm


def is_awl(p):
    argv = p["argv"]
    text = " ".join(argv)
    return AWL in text or p["comm"] in ("qs", "quickshell") or script_of(argv) in AWL_HELPERS and AWL in text


class Graphics:
    """How busy each program keeps the graphics chip. Linux counts it for every /dev/dri file a program
    has open (/proc/PID/fdinfo); which files those are is looked up again every 6 seconds."""
    def __init__(self):
        self.files, self.due, self.before, self.at = [], 0, {}, 0
        self.gt = next(iter(glob.glob("/sys/class/drm/card*/gt/gt0")), "")

    def look(self):
        self.due = time.monotonic() + 6
        self.files = []
        for d in os.listdir(PROC):
            if not d.isdigit():
                continue
            try:
                for fd in os.scandir(f"{PROC}/{d}/fd"):
                    if os.readlink(fd.path).startswith("/dev/dri/"):
                        self.files.append((int(d), f"{PROC}/{d}/fdinfo/{fd.name}"))
            except OSError:
                pass

    def sample(self):
        """({pid: {engine: percent}}, {engine: percent of them all}), since the last time"""
        if time.monotonic() >= self.due:
            self.look()
        now, seen = {}, time.monotonic()
        for pid, path in self.files:
            text = read(path)
            client = re.search(r"drm-client-id:\s*(\d+)", text)
            if client and client.group(1) not in now:  # the same one can be open more than once
                now[client.group(1)] = (pid, {e: int(ns) for e, ns in re.findall(r"drm-engine-([\w-]+):\s*(\d+) ns", text)})
        span = (seen - self.at) * 1e9
        out, total = {}, {}
        for client, (pid, engines) in now.items():
            old = self.before.get(client)
            for e, ns in engines.items() if old and span > 0 else ():
                share = max(0.0, (ns - old[1].get(e, ns)) / span * 100)
                out.setdefault(pid, {})
                out[pid][e] = out[pid].get(e, 0) + share
                total[e] = total.get(e, 0) + share
        self.before, self.at = now, seen
        return out, total

    def clock(self):
        def number(name):
            text = read(f"{self.gt}/{name}").strip() if self.gt else ""
            return int(text) if text.isdigit() else None
        return number("rps_act_freq_mhz"), number("rps_max_freq_mhz")


# What each program of awl's is for: the parts of the Performance tab's report (PartsReport.qml has
# their words and switches). A program not named here belongs to the part that started it.
PART_SCRIPTS = {"clean-mic.py": "cleanmic", "call-echo.py": "callecho", "audiowatch.py": "duck", "lex.py": "lex",
                "voiceprint.py": "lex", "brain.py": "lex", "files.py": "files", "search.py": "search", "clipboard.py": "clipboard",
                "keep-shell.sh": "shell", "tasks.py": "app:Task Manager"}
TOOLS = {"sh", "bash", "sleep", "pactl", "pw-dump", "pw-metadata", "nmcli", "bluetoothctl", "wl-paste", "hyprctl", "cava", "udevadm", "busctl", "dbus-monitor"}


def part_of(p):
    """The part a program is by itself, or ""."""
    argv, comm = p["argv"], p["comm"]
    text = " ".join(argv)
    exe = os.path.basename(argv[0].split(" ")[0]) if argv else comm
    if exe == "linux-wallpaperengine":
        return "wallpaper"
    if exe in ("Hyprland", "start-hyprland"):
        return "hyprland"
    if exe == "gpu-screen-recorder":
        return "replay" if "-r" in argv else "recording"
    if exe == "ollama":
        return "lexbrain"
    if exe == "systemd-inhibit" and "--who=awl" in argv:
        return "awake" if "--why=Keep awake is on" in argv else "helpers"
    if text.startswith(AWL + "/flare/flare"):
        return "app:Flare"
    script = script_of(argv)
    if exe in ("qs", "quickshell") or comm in ("qs", "quickshell"):
        if script in AWL_APPS:
            return "app:" + AWL_APPS[script][0]
        return "shell" if script == "shell.qml" or not script else "helpers"
    if AWL in text and script:
        return "privacy" if text.endswith("/privacy/watch.py") else PART_SCRIPTS.get(script, "helpers")
    return ""


def part_for(pid, procs, wins):
    """The part a program belongs to: its own, or that of what started it; "others" or "system" if none."""
    first = procs[pid]
    cur, steps = pid, 0
    while cur in procs and steps < 32:
        p = procs[cur]
        mine = part_of(p)
        if mine in ("shell", "hyprland", "app:Terminal", "app:Files Plus") and cur != pid:
            # these start your apps: only the small tools they use themselves are theirs
            if first["comm"] in TOOLS and steps == 1 and mine != "app:Terminal":
                return mine
            break
        if mine:
            return mine
        if cur in wins:
            break  # a window of its own: an app
        cur, steps = p["ppid"], steps + 1
    return "system" if first["uid"] != ME or critical(first) else "others"


class Sampler:
    def __init__(self):
        self.graphics = None # made when the report is asked for
        self.before = {}     # pid: ticks
        self.at = time.monotonic()
        self.cpu_before = self.cpu_ticks()

    @staticmethod
    def cpu_ticks():
        parts = read(f"{PROC}/stat").splitlines()[0].split()[1:]
        nums = [int(x) for x in parts]
        return sum(nums), nums[3] + (nums[4] if len(nums) > 4 else 0)

    def sample(self):
        now = time.monotonic()
        span = max(0.05, now - self.at)
        procs = processes()
        wins = windows()
        for pid, p in procs.items():
            gone = self.before.get(pid)
            p["cpu"] = 0.0 if gone is None else max(0.0, (p["ticks"] - gone) / TICK / span / CORES * 100)
        self.before = {pid: p["ticks"] for pid, p in procs.items()}
        self.at = now
        total, idle = self.cpu_ticks()
        dt, di = total - self.cpu_before[0], idle - self.cpu_before[1]
        self.cpu_before = (total, idle)
        busy = 0.0 if dt <= 0 else (1 - di / dt) * 100

        # each process's app: the highest ancestor, below whatever starts apps, that is the same user's
        def root_of(pid):
            seen = 0
            cur = pid
            while seen < 64:
                p = procs.get(cur)
                if not p:
                    return cur
                parent = procs.get(p["ppid"])
                if cur in wins:  # a window's process is an app of its own, even if a terminal started it
                    return cur
                if not parent or parent["comm"] in STARTERS or p["ppid"] <= 1 or parent["uid"] != p["uid"]:
                    return cur
                cur = p["ppid"]
                seen += 1
            return cur

        groups = {}
        for pid, p in procs.items():
            r = root_of(pid)
            groups.setdefault(r, []).append(pid)

        entries = desktop_entries()
        named = {}  # pid: the app it belongs to
        out = []
        for r, pids in groups.items():
            head = procs.get(r) or procs[pids[0]]
            win = next((wins[x] for x in [r] + pids if x in wins), None)
            name, icon, listed = "", "", False
            if win:
                found = entries.get(win[1].lower()) or next(((n, i) for n, i in AWL_APPS.values() if i == win[1]), None)
                name, icon = found if found else (win[1] or program(head), win[1].lower())
            elif head["comm"] in ("qs", "quickshell") or os.path.basename((head["argv"] or [""])[0]) in ("qs", "quickshell"):
                s = script_of(head["argv"])
                name, icon = AWL_APPS.get(s, ("awl", "awl-config")) if s else ("awl", "awl-config")
            else:
                prog = program(head)
                found = entries.get(prog.lower()) or entries.get(head["comm"].lower())
                name, icon = found if found else (prog, "")
                listed = bool(found)
            if any(is_awl(procs[x]) for x in pids) and not win:
                kind = "awl"
            elif head["uid"] != ME:
                kind = "system"
            elif win or (listed and not vital):  # an app from the launcher, even outside Hyprland
                kind = "app"
            else:
                kind = "background"
            vital = any(critical(procs[x]) for x in pids) or head["uid"] != ME or SELF in pids
            named.update({x: name for x in pids})
            items = sorted(({"pid": x, "name": program(procs[x]), "cpu": round(procs[x]["cpu"], 1), "memory": procs[x]["memory"]}
                            for x in pids), key=lambda i: -i["memory"])
            out.append({
                "id": r, "name": name, "icon": icon, "kind": kind,
                "cpu": round(sum(procs[x]["cpu"] for x in pids), 1),
                "memory": sum(procs[x]["memory"] for x in pids),
                "window": win[0] if win else "", "title": win[2] if win else "",
                "endable": not vital, "procs": items,
            })
        # one row per app: two windows of the same app (or an app and its helper) together
        merged = {}
        for g in out:
            key = (g["kind"], g["name"]) if g["kind"] in ("app", "awl") else (g["kind"], g["id"])
            if key in merged:
                m = merged[key]
                m["cpu"] = round(m["cpu"] + g["cpu"], 1)
                m["memory"] += g["memory"]
                m["procs"] = sorted(m["procs"] + g["procs"], key=lambda i: -i["memory"])
                m["endable"] = m["endable"] and g["endable"]
                m["window"] = m["window"] or g["window"]
                m["roots"].append(g["id"])
            else:
                merged[key] = dict(g, roots=[g["id"]])
        mem = {}
        for line in read(f"{PROC}/meminfo").splitlines():
            k, v = line.split(":", 1)
            mem[k] = int(v.split()[0]) * 1024
        used = mem.get("MemTotal", 0) - mem.get("MemAvailable", 0)
        sample = {"t": "tasks", "cpu": round(busy, 1), "cores": CORES, "memory": {"used": used, "total": mem.get("MemTotal", 1)},
                  "groups": sorted(merged.values(), key=lambda g: -g["memory"])}
        if self.graphics:
            sample["report"] = self.report(procs, wins, named)
        return sample

    def report(self, procs, wins, named):
        """What each part of awl costs: {"gpu" (percent, or null), "clock", "maxClock" (MHz), "parts":
        [{"id", "cpu", "gpu", "memory", "pids" (the ones to end), "top" (others: the busiest apps)}]}"""
        use, total = self.graphics.sample()
        clock, most = self.graphics.clock()
        parts, apps = {}, {}
        for pid, p in procs.items():
            part = part_for(pid, procs, wins)
            engines = use.get(pid, {})
            for where, key in ((parts, part),) + (((apps, named.get(pid, p["comm"])),) if part == "others" else ()):
                a = where.setdefault(key, {"cpu": 0.0, "memory": 0, "engines": {}, "pids": []})
                a["cpu"] += p["cpu"]
                a["memory"] += p["memory"]
                a["pids"].append(pid)
                for e, v in engines.items():
                    a["engines"][e] = a["engines"].get(e, 0) + v

        def plain(a):
            return {"cpu": round(a["cpu"], 2), "gpu": round(max(a["engines"].values(), default=0), 2), "memory": a["memory"]}
        out = []
        for key, a in parts.items():
            mine = set(a["pids"])
            row = dict(plain(a), id=key, pids=[x for x in a["pids"] if procs[x]["ppid"] not in mine])
            if key == "others":
                each = sorted((dict(plain(v), name=k) for k, v in apps.items()), key=lambda v: -(v["gpu"] + v["cpu"]))
                row["top"] = each[:4]
            out.append(row)
        return {"gpu": round(min(100, max(total.values(), default=0)), 1) if self.graphics.files else None,
                "clock": clock, "maxClock": most, "parts": out}


def end(pids, force):
    """Ends these, and what each started (the children first), if they're this user's."""
    procs = processes()
    kids = {}
    for pid, p in procs.items():
        kids.setdefault(p["ppid"], []).append(pid)
    order, seen = [], set()

    def walk(pid):
        if pid in seen:
            return
        seen.add(pid)
        for k in kids.get(pid, []):
            walk(k)
        order.append(pid)
    for pid in pids:
        walk(int(pid))
    ended, refused = [], []
    for pid in order:
        p = procs.get(pid)
        if not p or pid == SELF:
            continue
        if p["uid"] != ME or critical(p):
            refused.append(pid)
            continue
        try:
            os.kill(pid, signal.SIGKILL if force else signal.SIGTERM)
            ended.append(pid)
        except OSError:
            refused.append(pid)
    return {"t": "ended", "pids": ended, "refused": refused, "force": force}


def serve():
    s = Sampler()
    every = 1.5
    print(json.dumps(s.sample()), flush=True)
    while True:
        r, _, _ = select.select([sys.stdin], [], [], every)
        if r:
            line = sys.stdin.readline()
            if not line:
                return
            try:
                m = json.loads(line)
            except ValueError:
                continue
            if m.get("k") == "end":
                print(json.dumps(end(m.get("pids", []), bool(m.get("force")))), flush=True)
                time.sleep(0.3)
            elif m.get("k") == "rest":
                every = 5
                continue
            elif m.get("k") == "watch":
                every = 1.5
            elif m.get("k") == "report":
                s.graphics = Graphics() if m.get("on") else None
                if s.graphics:
                    s.graphics.sample()  # the start of a first, short measurement
                    time.sleep(0.4)
        print(json.dumps(s.sample()), flush=True)


if __name__ == "__main__":
    if sys.argv[1:] == ["serve"]:
        serve()
    elif sys.argv[1:] in (["once"], ["report"]):
        s = Sampler()
        if sys.argv[1] == "report":
            s.graphics = Graphics()
            s.graphics.sample()
        s.sample()  # what everything has used so far, to count from
        time.sleep(1)
        print(json.dumps(s.sample()))
    else:
        print(__doc__.strip())
