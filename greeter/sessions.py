#!/usr/bin/env python3
"""The Wayland sessions the login screen can start, as JSON: [{name, command, env}], from
/usr/share/wayland-sessions and /usr/local/share/wayland-sessions (AWL_GREETER_SESSIONS: other folders,
separated by ':'). A session in both is listed once (the /usr/local one wins, as for SDDM)."""
import configparser
import glob
import json
import os
import shlex

dirs = os.environ.get("AWL_GREETER_SESSIONS", "/usr/local/share/wayland-sessions:/usr/share/wayland-sessions").split(":")
seen, out = set(), []
for d in dirs:
    for path in sorted(glob.glob(os.path.join(d, "*.desktop"))):
        base = os.path.basename(path)
        if base in seen:
            continue
        seen.add(base)
        p = configparser.ConfigParser(interpolation=None, strict=False)
        try:
            p.read(path, encoding="utf-8")
            e = p["Desktop Entry"]
        except (configparser.Error, KeyError, UnicodeDecodeError):
            continue
        if e.get("Hidden", "").lower() == "true" or e.get("NoDisplay", "").lower() == "true" or not e.get("Exec"):
            continue
        try:  # the command as words, without the field codes (%f and the like) a desktop file may have
            cmd = [w for w in shlex.split(e["Exec"]) if not (len(w) == 2 and w[0] == "%")]
        except ValueError:
            continue
        names = e.get("DesktopNames", "").strip(";")
        env = ["XDG_SESSION_TYPE=wayland"]
        if names:
            env += ["XDG_CURRENT_DESKTOP=" + names.replace(";", ":"), "XDG_SESSION_DESKTOP=" + names.split(";")[0]]
        out.append({"name": e.get("Name", base[:-8]), "command": cmd, "env": env, "file": base})
# awl's own session first (from the awl package), then the plain Hyprland login, then the rest by name
out.sort(key=lambda s: (s["file"] != "awl.desktop", s["file"] != "hyprland.desktop", s["name"].lower()))
print(json.dumps(out))
