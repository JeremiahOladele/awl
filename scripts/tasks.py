#!/usr/bin/env python3
"""Task Manager's engine: every program running, grouped into the apps people know, with how much
of the processor and memory each uses; ending them when asked.

  tasks.py serve     one line of JSON every 1.5 s (fewer when asked to rest); reads commands on stdin
  tasks.py once      one sample, then exits (for checking)

Commands, one JSON object a line:
  {"k": "end", "pids": [..], "force": false}   asks them to close (SIGTERM; force: SIGKILL), each
                                                with everything it started; only your own programs
  {"k": "rest"} / {"k": "watch"}               every 5 s while out of sight / back to 1.5 s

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
AWL = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))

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
            "FilesApp.qml": ("Files Plus", "awl-files"), "ClipperReview.qml": ("Clipper", "awl-clipper"), "ClipperApp.qml": ("Clipper", "awl-clipper"), "AudioLabs.qml": ("Audio Labs", "awl-audiolabs"),
            "TaskManager.qml": ("Task Manager", "awl-tasks"), "DriveManager.qml": ("Drive Manager", "awl-drives"), "FilePicker.qml": ("File picker", "awl-files")}
AWL_HELPERS = {"lex.py": "Lex", "brain.py": "Lex's brain", "clean-mic.py": "Clean mic", "watch.py": "Mic and camera watch",
               "files.py": "Files Plus (keeping its list)", "search.py": "Quick search", "clipper.py": "Clipper",
               "stats.py": "Performance numbers", "tasks.py": "Task Manager", "workspaces.py": "Workspaces",
               "see.py": "Picture search", "notes.py": "Notes", "store.py": "Installer", "keep-shell.sh": "awl"}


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


class Sampler:
    def __init__(self):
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
        return {"t": "tasks", "cpu": round(busy, 1), "cores": CORES, "memory": {"used": used, "total": mem.get("MemTotal", 1)},
                "groups": sorted(merged.values(), key=lambda g: -g["memory"])}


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
        print(json.dumps(s.sample()), flush=True)


if __name__ == "__main__":
    if sys.argv[1:] == ["serve"]:
        serve()
    elif sys.argv[1:] == ["once"]:
        s = Sampler()
        time.sleep(1)
        print(json.dumps(s.sample()))
    else:
        print(__doc__.strip())
