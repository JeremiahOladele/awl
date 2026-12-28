#!/usr/bin/env python3
"""Your own icon for an app, for apps whose icon awl can't find (Minecraft, some Flatpaks) or that you'd
rather see another way. Shown in the dock, the Start menu, the app switcher and everywhere else awl
draws that app (Apps.qml, iconOf).

  app-icon.py set KEY PICTURE   a copy kept in ~/.local/share/awl/app-icons, so the picture can move or go:
                                PNG, JPEG, WebP, ICO and the like fit into a 256 px square (nothing cut
                                off, see-through around it); an SVG is kept as it is
  app-icon.py clear KEY         the app's own icon again (or its first letter)
  app-icon.py pick KEY NAME     asks for a picture with awl's file picker, then as set, and says how it
                                went in a notification. Started on its own: the dock's card and the Start
                                menu close when the mouse goes to the picker, and would close it with them

KEY is the app as Apps.keyOf gives it: its shortcut's id, or the name of its window (Minecraft's
"Minecraft* 1.21.1" is "Minecraft", so it stays across versions). index.json in that folder says which
file is whose; Apps.qml watches it. Prints one line of JSON: {"ok": true, ...} or {"error": "..."}.
AWL_ICON_PICKER is a command run in place of the file picker (tests).
"""
import json
import os
import re
import subprocess
import sys
import tempfile
import time
from urllib.parse import unquote

HOME = os.path.expanduser("~")
FOLDER = os.path.join(os.environ.get("XDG_DATA_HOME") or os.path.join(HOME, ".local", "share"), "awl", "app-icons")
INDEX = os.path.join(FOLDER, "index.json")
SIZE = 256
PICKER = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "FilePicker.qml")


def load():
    try:
        with open(INDEX) as f:
            got = json.load(f)
        return got if isinstance(got, dict) else {}
    except (OSError, ValueError):
        return {}


def save(index):
    os.makedirs(FOLDER, exist_ok=True)
    fd, tmp = tempfile.mkstemp(prefix=".index-", dir=FOLDER)
    with os.fdopen(fd, "w") as f:
        json.dump(index, f, indent=1, sort_keys=True)
    os.replace(tmp, INDEX)


def file_name(key, ext):
    # A new name each time, so everything showing the old picture loads the new one
    safe = re.sub(r"[^A-Za-z0-9._-]+", "_", key).strip("._")[:80] or "app"
    return f"{safe}-{int(time.time() * 1000)}.{ext}"


def make(key, src):
    os.makedirs(FOLDER, exist_ok=True)
    if src.lower().endswith(".svg"):
        with open(src, "rb") as f:
            data = f.read(4 << 20)
        if b"<svg" not in data[:4096].lower():
            raise ValueError("not an svg")
        name = file_name(key, "svg")
        fd, tmp = tempfile.mkstemp(prefix=".icon-", dir=FOLDER)
        with os.fdopen(fd, "wb") as f:
            f.write(data)
    else:
        from PIL import Image, ImageOps
        with Image.open(src) as pic:
            pic.seek(0)  # a moving picture: its first frame (an .ico: Pillow opens its biggest size)
            pic = ImageOps.exif_transpose(pic).convert("RGBA")
            pic = ImageOps.contain(pic, (SIZE, SIZE), Image.LANCZOS)
            square = Image.new("RGBA", (SIZE, SIZE), (0, 0, 0, 0))
            square.paste(pic, ((SIZE - pic.width) // 2, (SIZE - pic.height) // 2))
            name = file_name(key, "png")
            fd, tmp = tempfile.mkstemp(prefix=".icon-", dir=FOLDER)
            os.close(fd)
            square.save(tmp, "PNG")
    os.chmod(tmp, 0o644)
    os.replace(tmp, os.path.join(FOLDER, name))
    index = load()
    old = index.get(key)
    index[key] = name
    save(index)
    forget(old)
    return os.path.join(FOLDER, name)


def forget(name):
    # Only a file of ours, by its plain name
    if isinstance(name, str) and name and "/" not in name and not name.startswith("."):
        try:
            os.unlink(os.path.join(FOLDER, name))
        except OSError:
            pass


def pick(key, app):
    out = os.path.join(os.environ.get("XDG_RUNTIME_DIR") or tempfile.gettempdir(), f"awl-icon-pick-{os.getpid()}.json")
    pictures = os.path.join(HOME, "Pictures")
    req = {"mode": "open", "title": f"Pick an icon for {app}", "app": app, "folder": pictures if os.path.isdir(pictures) else HOME,
           "out": out, "multiple": False,
           "filters": [{"name": "Pictures", "exts": ["png", "svg", "jpg", "jpeg", "webp", "ico", "gif", "bmp", "tif", "tiff"]}]}
    command = os.environ.get("AWL_ICON_PICKER")
    command = ["sh", "-c", command] if command else ["qs", "-p", PICKER]
    subprocess.run(command, env=dict(os.environ, AWL_PICK=json.dumps(req)),
                   stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    try:
        with open(out) as f:
            answer = json.load(f)
        os.unlink(out)
    except (OSError, ValueError):
        answer = {}
    if answer.get("response") != 0 or not answer.get("paths"):
        return {"ok": True, "picked": False}
    path = answer["paths"][0]
    if path.startswith("file://"):
        path = unquote(path[7:])
    result = main(["app-icon.py", "set", key, path])
    if result.get("error"):
        tell(f"{app}'s icon wasn't changed", result["error"], "dialog-error")
    else:
        tell(f"{app} has its new icon", "To go back to its own, use the picture button again.", result["icon"])
    return result


def tell(title, body, icon):
    try:
        subprocess.run(["notify-send", "-a", "awl", "-i", icon, title, body],
                       stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=10)
    except (OSError, subprocess.SubprocessError):
        pass


def main(argv):
    what = argv[1] if len(argv) > 1 else ""
    key = argv[2] if len(argv) > 2 else ""
    if what == "set" and len(argv) == 4 and key:
        try:
            return {"ok": True, "key": key, "icon": make(key, argv[3])}
        except Exception:
            return {"error": "That file isn't a picture awl can open."}
    if what == "clear" and len(argv) == 3 and key:
        index = load()
        old = index.pop(key, None)
        save(index)
        forget(old)
        return {"ok": True, "key": key, "icon": ""}
    if what == "pick" and len(argv) == 4 and key:
        return pick(key, argv[3] or key)
    return {"error": "Use: app-icon.py set KEY PICTURE, app-icon.py clear KEY, or app-icon.py pick KEY NAME"}


if __name__ == "__main__":
    print(json.dumps(main(sys.argv)), flush=True)
