#!/usr/bin/env python3
"""Who is behind a media player on the session bus (MPRIS), for awl's island.

    media.py who org.mpris.MediaPlayer2.NAME

prints one JSON line: {"pid": 1234, "pids": [1234, its parent, ...], "name": "firefox",
"wallpaper": false}. "wallpaper" is true when the player is, or was started by, a wallpaper
program (Wallpaper Engine and the like): their sound and video aren't media you're playing.
"""
import json
import os
import re
import subprocess
import sys

WALLPAPER = re.compile(r"wallpaper|mpvpaper|hidamari|komorebi|gslapper|glpaper|xwinwrap|swww|wpaperd", re.I)


def pid_of(name):
    try:
        out = subprocess.run(
            ["busctl", "--user", "call", "org.freedesktop.DBus", "/org/freedesktop/DBus",
             "org.freedesktop.DBus", "GetConnectionUnixProcessID", "s", name],
            capture_output=True, text=True, timeout=3).stdout.split()
        return int(out[1]) if len(out) == 2 and out[0] == "u" else 0
    except (OSError, ValueError, subprocess.TimeoutExpired):
        return 0


def read(path):
    try:
        with open(path, "rb") as f:
            return f.read().decode(errors="replace")
    except OSError:
        return ""


def parent(pid):
    stat = read(f"/proc/{pid}/stat")
    # the name is in brackets and may hold spaces; the parent comes two fields after it
    after = stat[stat.rfind(")") + 2:].split()
    return int(after[1]) if len(after) > 1 else 0


def who(name):
    pid = pid_of(name)
    pids, wallpaper, comm = [], False, ""
    at = pid
    # the player and the processes that started it, up to (not including) the session's own
    while at > 1 and len(pids) < 4:
        pids.append(at)
        own_comm = read(f"/proc/{at}/comm").strip()
        if at == pid:
            comm = own_comm
        if own_comm in ("systemd", "kwin_wayland", "Hyprland", "hyprland", "sddm", "login"):
            break
        line = read(f"/proc/{at}/cmdline").replace("\0", " ")
        # the program itself, not the files it was given
        program = os.path.basename(line.split(" ", 1)[0]) if line else own_comm
        if WALLPAPER.search(program) or WALLPAPER.search(own_comm):
            wallpaper = True
        at = parent(at)
    print(json.dumps({"pid": pid, "pids": pids, "name": comm, "wallpaper": wallpaper}), flush=True)


if __name__ == "__main__":
    if len(sys.argv) == 3 and sys.argv[1] == "who":
        who(sys.argv[2])
    else:
        print(__doc__.strip(), file=sys.stderr)
        sys.exit(2)
