#!/usr/bin/env python3
"""Your account picture: shown on the lock screen, the login screen and the Dashboard.

  face.py set PICTURE   a square from its middle, 256 px, saved as ~/.face. The system's account service
                        (AccountsService) keeps a copy for the login screen, which can't read your home
                        folder (it may ask for your password first)
  face.py clear         no picture: your first letter again
  face.py pick          asks for a picture with awl's file picker, then as set, and says how it went in a
                        notification. Started on its own by the Dashboard's account card: the panel closes
                        when the mouse goes to the picker, and would close the picker with it

Prints one line of JSON: {"ok": true, "face": PATH or "", "login": true when the login screen has it too},
or {"error": "..."}. AWL_FACE_NO_SYSTEM=1 leaves the account service alone, and AWL_FACE_PICKER is a
command run in place of the file picker (tests).
"""
import json
import os
import subprocess
import sys
import tempfile
from urllib.parse import unquote

HOME = os.path.expanduser("~")
FACE = os.path.join(HOME, ".face")
SIZE = 256


def account_service(path):
    """Gives the account service the picture (or none, with ""). True when it took it."""
    if os.environ.get("AWL_FACE_NO_SYSTEM"):
        return False
    try:
        found = subprocess.run(["busctl", "--json=short", "call", "org.freedesktop.Accounts", "/org/freedesktop/Accounts",
                                "org.freedesktop.Accounts", "FindUserById", "x", str(os.getuid())],
                               capture_output=True, text=True, timeout=10)
        me = json.loads(found.stdout)["data"][0]
        done = subprocess.run(["busctl", "call", "org.freedesktop.Accounts", me, "org.freedesktop.Accounts.User",
                               "SetIconFile", "s", path], capture_output=True, text=True, timeout=120)
        return done.returncode == 0
    except (OSError, ValueError, KeyError, IndexError, subprocess.SubprocessError):
        return False


def make(src):
    from PIL import Image, ImageOps
    with Image.open(src) as pic:
        pic.seek(0)  # a moving picture: its first frame
        pic = ImageOps.exif_transpose(pic)  # a phone's photo, the right way up
        pic = pic.convert("RGBA" if "A" in pic.getbands() or pic.mode == "P" else "RGB")
        side = min(pic.size)
        left, top = (pic.width - side) // 2, (pic.height - side) // 2
        pic = pic.crop((left, top, left + side, top + side)).resize((SIZE, SIZE), Image.LANCZOS)
        fd, tmp = tempfile.mkstemp(prefix=".face-", dir=HOME)
        os.close(fd)
        try:
            pic.save(tmp, "PNG")
            os.chmod(tmp, 0o644)
            os.replace(tmp, FACE)
        except BaseException:
            os.unlink(tmp)
            raise


PICKER = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "FilePicker.qml")


def pick():
    out = os.path.join(os.environ.get("XDG_RUNTIME_DIR") or tempfile.gettempdir(), f"awl-face-pick-{os.getpid()}.json")
    pictures = os.path.join(HOME, "Pictures")
    req = {"mode": "open", "title": "Pick your picture", "app": "Your picture", "folder": pictures if os.path.isdir(pictures) else HOME,
           "out": out, "multiple": False,
           "filters": [{"name": "Pictures", "exts": ["png", "jpg", "jpeg", "webp", "gif", "bmp", "tif", "tiff"]}]}
    command = os.environ.get("AWL_FACE_PICKER")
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
    result = main(["face.py", "set", path])
    if result.get("error"):
        tell("Your picture wasn't changed", result["error"])
    elif result.get("login"):
        tell("Your picture is set", "It shows on the lock screen and the login screen.")
    else:
        tell("Your picture is set", "It shows on the lock screen. The login screen didn't take it, so it still shows your first letter there.")
    return result


def tell(title, body):
    try:
        subprocess.run(["notify-send", "-a", "awl", "-i", FACE if os.path.exists(FACE) else "user-identity", title, body],
                       stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=10)
    except (OSError, subprocess.SubprocessError):
        pass


def main(argv):
    what = argv[1] if len(argv) > 1 else ""
    if what == "set" and len(argv) == 3:
        try:
            make(argv[2])
        except Exception:
            return {"error": "That file isn't a picture awl can open."}
        return {"ok": True, "face": FACE, "login": account_service(FACE)}
    if what == "pick":
        return pick()
    if what == "clear":
        try:
            os.unlink(FACE)
        except FileNotFoundError:
            pass
        return {"ok": True, "face": "", "login": account_service("")}
    return {"error": "Use: face.py set PICTURE, face.py pick, or face.py clear"}


if __name__ == "__main__":
    print(json.dumps(main(sys.argv)), flush=True)
