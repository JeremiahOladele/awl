#!/usr/bin/env python3
"""Default apps, for Settings › Default apps (DefaultAppsPage.qml): which app opens web links, email,
folders, music, videos, pictures, text, PDFs and office documents.

  default-apps.py list            {"kinds": [{id, name, current: app or null, apps: [app, ...]}]}, where
                                  an app is {id: "org.kde.okular.desktop", name, icon}
  default-apps.py set KIND APP     that app opens everything of that kind that it can open. Prints the
                                  list again, or {"error": ...}

The choice goes where every app looks for it, ~/.config/mimeapps.list (through gio, the system's own
tool), so links and files opened from anywhere (Files Plus, Flare, Flatpak apps through the portal)
follow it. An app counts for a kind when its shortcut says it opens one of that kind's file types.
"""
import configparser
import json
import os
import re
import subprocess
import sys

KINDS = [
    ("web", "Web browser", ["x-scheme-handler/https", "x-scheme-handler/http", "text/html", "application/xhtml+xml"]),
    ("mail", "Email", ["x-scheme-handler/mailto", "message/rfc822"]),
    ("files", "Folders", ["inode/directory"]),
    ("music", "Music", ["audio/mpeg", "audio/flac", "audio/ogg", "audio/x-vorbis+ogg", "audio/x-opus+ogg", "audio/wav",
                        "audio/x-wav", "audio/mp4", "audio/aac", "audio/x-m4a"]),
    ("videos", "Videos", ["video/mp4", "video/x-matroska", "video/webm", "video/quicktime", "video/x-msvideo", "video/mpeg"]),
    ("pictures", "Pictures", ["image/png", "image/jpeg", "image/gif", "image/webp", "image/bmp", "image/svg+xml", "image/avif",
                              "image/heic", "image/tiff"]),
    ("text", "Text files", ["text/plain", "text/markdown"]),
    ("pdf", "PDFs", ["application/pdf"]),
    ("office", "Office documents", ["application/vnd.openxmlformats-officedocument.wordprocessingml.document",
                                    "application/vnd.oasis.opendocument.text",
                                    "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet",
                                    "application/vnd.oasis.opendocument.spreadsheet",
                                    "application/vnd.openxmlformats-officedocument.presentationml.presentation",
                                    "application/vnd.oasis.opendocument.presentation", "application/msword"]),
]


def app_dirs():
    home = os.path.expanduser("~")
    data_home = os.environ.get("XDG_DATA_HOME") or os.path.join(home, ".local", "share")
    data_dirs = (os.environ.get("XDG_DATA_DIRS") or "/usr/local/share:/usr/share").split(":")
    return [os.path.join(d, "applications") for d in [data_home] + data_dirs if d]


def shortcuts():
    """Every app shortcut by its id (the first found wins, as for the system), as {name, icon, types, shown}."""
    found = {}
    for top in app_dirs():
        if not os.path.isdir(top):
            continue
        for here, _, names in os.walk(top, followlinks=True):
            for n in names:
                if not n.endswith(".desktop"):
                    continue
                full = os.path.join(here, n)
                did = os.path.relpath(full, top).replace("/", "-")
                if did in found:
                    continue
                p = configparser.ConfigParser(interpolation=None, strict=False)
                p.optionxform = str
                try:
                    p.read(full, encoding="utf-8")
                    e = p["Desktop Entry"]
                except (configparser.Error, KeyError, UnicodeDecodeError, OSError):
                    found[did] = None
                    continue
                found[did] = {
                    "id": did, "name": e.get("Name", did[:-8]), "icon": e.get("Icon", ""),
                    "types": [t for t in e.get("MimeType", "").split(";") if t],
                    # Kept out of menus (NoDisplay, like mpv) still opens files; only Hidden means gone
                    "shown": e.get("Type", "Application") == "Application" and e.get("Hidden", "false") != "true"
                             and bool(e.get("Exec", "")),
                }
    return {k: v for k, v in found.items() if v}


def default_for(kind_type):
    try:
        got = subprocess.run(["gio", "mime", kind_type], capture_output=True, text=True, timeout=15, stdin=subprocess.DEVNULL)
    except (OSError, subprocess.SubprocessError):
        return None
    m = re.search(r"^Default application for .*?: (\S+\.desktop)\s*$", got.stdout, re.M)
    return m.group(1) if m else None


def public(app):
    return {"id": app["id"], "name": app["name"], "icon": app["icon"]}


def listing():
    apps = shortcuts()
    kinds = []
    for kid, name, types in KINDS:
        need = set(types[:2]) if kid == "web" else set(types)  # a browser opens web links, not only .html files
        can = sorted((a for a in apps.values() if a["shown"] and set(a["types"]) & need), key=lambda a: a["name"].lower())
        cur = default_for(types[0])
        current = apps.get(cur) if cur else None
        if current and current["id"] not in [a["id"] for a in can]:
            can.insert(0, current)
        kinds.append({"id": kid, "name": name, "current": public(current) if current else None,
                      "apps": [public(a) for a in can]})
    return {"kinds": kinds}


def choose(kid, did):
    kind = next((k for k in KINDS if k[0] == kid), None)
    if not kind:
        return {"error": "There's no such kind of file."}
    app = shortcuts().get(did)
    if not app:
        return {"error": "That app isn't installed."}
    types = [t for t in kind[2] if t in app["types"]]
    if not types:
        return {"error": f"{app['name']} doesn't say it can open these."}
    for t in types:
        try:
            done = subprocess.run(["gio", "mime", t, did], capture_output=True, text=True, timeout=15, stdin=subprocess.DEVNULL)
        except (OSError, subprocess.SubprocessError):
            return {"error": "The choice couldn't be saved."}
        if done.returncode != 0:
            return {"error": "The choice couldn't be saved."}
    return listing()


def main(argv):
    what = argv[1] if len(argv) > 1 else ""
    if what == "list":
        return listing()
    if what == "set" and len(argv) == 4:
        return choose(argv[2], argv[3])
    return {"error": "Use: default-apps.py list, or default-apps.py set KIND APP"}


if __name__ == "__main__":
    print(json.dumps(main(sys.argv)), flush=True)
