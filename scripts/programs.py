#!/usr/bin/env python3
"""Programs that come as a file of their own (downloaded, or out of a zip) rather than from the App
installer: Files Plus runs them, and puts them in the Start menu (files.py: program, run, program-add).

  programs.py remove ID     takes one out of the Start menu (the Start menu's own bin button); the
                            program's file stays

One in the Start menu is an ordinary shortcut, ~/.local/share/applications/awl-program-*.desktop, with
X-Awl-Program saying which file it starts. It follows the file when it's moved or renamed (moved), and
isn't shown while the file is gone: deleted, or on a drive that's out (check)."""
import glob
import hashlib
import os
import platform
import re
import secrets
import shlex
import shutil
import struct
import subprocess
import sys
import tempfile

DATA = os.environ.get("XDG_DATA_HOME") or os.path.join(os.path.expanduser("~"), ".local", "share")
APPS = os.path.join(DATA, "applications")
ICONS = os.path.join(DATA, "awl", "program-icons")
MACHINES = {"x86_64": {62, 3}, "aarch64": {183}, "i686": {3}}
CHIPS = {3: "32-bit Intel", 40: "32-bit ARM", 62: "Intel and AMD", 183: "ARM", 243: "RISC-V"}
SHELLS = {"sh": "sh", "bash": "bash", "fish": "fish", "zsh": "zsh"}
SCRIPTS = {**SHELLS, "py": "python3", "pyw": "python3"}  # run by their ending, without a first line saying how


def look(path):
    """What kind of program a file is: {"kind": "program", "appimage", "script", "windows" or "", "why":
    why it can't run here, or "", "sets": True for a shell file that only sets variables, which is for
    other scripts to read: running it does nothing}. What is in it counts more than its name."""
    out = {"kind": "", "why": "", "sets": False}
    name = os.path.basename(path).lower()
    try:
        with open(path, "rb") as f:
            head = f.read(64)
            if head[:4] == b"\x7fELF" and len(head) == 64:
                return elf(f, head, name, out)
    except OSError:
        return out
    if head[:2] == b"MZ" and name.endswith((".exe", ".msi", ".com")) or head[:4] == b"\xd0\xcf\x11\xe0" and name.endswith(".msi"):
        return {**out, "kind": "windows", "why": "This is a Windows program, so it doesn't run here by itself. See if there's a Linux version of it."}
    return script(path, head, name.rpartition(".")[2], out)


def script(path, head, ending, out):
    """A script to run, or one that is only read by others: a shell file with nothing but variables in it,
    or a part of a Python program."""
    says = head[:2] == b"#!"  # its first line says what runs it
    if b"\0" in head or not says and ending not in SCRIPTS:
        return out
    try:
        with open(path, "rb") as f:
            data = f.read(1 << 18)
    except OSError:
        return out
    if b"\0" in data:
        return out
    text = data.decode("utf-8", "replace")
    first = text.partition("\n")[0]
    if ending in SHELLS and only_sets(text):
        out["sets"] = True
        return out
    if ending in ("py", "pyw") and not says and not re.search(r"^if\s+__name__\s*==\s*['\"]__main__['\"]", text, re.M):
        return out
    out["kind"] = "script"
    if first.endswith("\r") and (says or ending in SHELLS):
        out["why"] = "It was saved the Windows way (its lines end differently), so it doesn't run here. Save it with Linux line endings (LF) in a code editor first."
    return out


def only_sets(text):
    """Whether a shell script does nothing but set variables (export JAVA_HOME=...). In doubt, no."""
    some = False
    for line in text.replace("\\\n", " ").splitlines():
        words = shlex.shlex(line, posix=True, punctuation_chars=True)
        words.whitespace_split = True
        try:
            words = list(words)
        except ValueError:  # a quote that goes on in the next line
            return False
        part = []
        for w in words + [";"]:
            if w != ";":
                part.append(w)
                continue
            if not part:
                continue
            if part[0] == "set" and len(part) > 1 and re.fullmatch(r"[-+][A-Za-z]+", part[1]):  # set -e, or fish's set -gx NAME ...
                some = some or bool(re.fullmatch(r"-[gxUl]+", part[1]) and len(part) > 2)
            elif part[0] in ("export", "declare", "typeset", "readonly", "unset", "local"):
                if not all(re.fullmatch(r"-\w+|[A-Za-z_]\w*(\+?=.*)?", p, re.S) for p in part[1:]):
                    return False
                some = some or part[0] != "unset"
            elif all(re.match(r"[A-Za-z_]\w*\+?=", p) for p in part):
                some = True
            else:
                return False
            part = []
    return some


_scripts = {}  # path: ((size, changed), whether it's a script to run)


def is_script(path, size, changed):
    """For the mark on scripts in a list: remembered until the file changes."""
    if path.rpartition(".")[2].lower() not in SCRIPTS:
        return False
    old = _scripts.get(path)
    if not old or old[0] != (size, changed):
        what = look(path)
        if len(_scripts) > 20000:
            _scripts.clear()
        old = _scripts[path] = ((size, changed), what["kind"] == "script" and not what["why"])
    return old[1]


def elf(f, head, name, out):
    wide, order = head[4] == 2, "<" if head[5] == 1 else ">"
    kind, machine = struct.unpack(order + "HH", head[16:20])
    if kind not in (2, 3) or re.search(r"\.so(\.|$)", name) or name.endswith((".o", ".ko")):
        return out  # a part of a program, not one to start
    at, = struct.unpack(order + ("Q" if wide else "I"), head[32:40] if wide else head[28:32])
    size, count = struct.unpack(order + "HH", head[54:58] if wide else head[42:46])
    loader = ""
    if size and count < 200:
        f.seek(at)
        parts = f.read(size * count)
        for i in range(count):
            p = parts[i * size:(i + 1) * size]
            if len(p) == size and struct.unpack(order + "I", p[:4])[0] == 3:  # the program that loads it
                off, = struct.unpack(order + ("Q" if wide else "I"), p[8:16] if wide else p[4:8])
                f.seek(off)
                loader = f.read(200).split(b"\0")[0].decode("utf-8", "replace")
    out["kind"] = "appimage" if head[8:10] == b"AI" else "program"
    if machine not in MACHINES.get(platform.machine(), {machine}):
        out["why"] = f"This one is made for {CHIPS.get(machine, 'other')} processors, and this computer has another kind. Look for the {platform.machine()} version."
    elif loader and not os.path.exists(loader):
        out["why"] = "It needs parts this computer doesn't have" + (" (it's a 32-bit program)." if machine == 3 else f" ({loader}).")
    return out


def nice_name(path):
    """Godot_v4.8-stable_linux.x86_64 → Godot 4.8"""
    name = os.path.basename(path)
    name = re.sub(r"(?i)\.(appimage|x86_64|x86|run|bin|sh|bash|fish|zsh|py|elf|amd64)$", "", name)
    words = []
    for w in re.split(r"[\s_-]+", name):
        w = re.sub(r"(?i)\.?(x86_64|amd64|x64|linux\d*)$", "", w)
        if re.fullmatch(r"(?i)|x86|64|64bit|32bit|linux\d*|gnu|glibc|musl|stable|release|portable|setup|x86_64|x64|amd64|v", w):
            continue
        number = re.fullmatch(r"[vV]?(\d+(\.\d+)*)", w)
        if number and words:
            words.append(number.group(1))
            break  # what comes after the version is about the download
        words.append(w)
    name = " ".join(words).strip(" .") or os.path.basename(path)
    return name if re.search(r"[A-Z]", name) else name[:1].upper() + name[1:]


def tilde(path):
    home = os.path.expanduser("~")
    return "~" + path[len(home):] if path.startswith(home + "/") else path


def allow(path):
    """Lets it be started (a zip often loses that). Raises ValueError where nothing can be started."""
    if not os.access(path, os.X_OK):
        try:
            os.chmod(path, os.stat(path).st_mode | 0o100 | (0o011 & os.stat(path).st_mode >> 2))
        except OSError:
            pass
    if not os.access(path, os.X_OK):
        raise ValueError("Programs can't be started from where it is (some drives don't allow it). Copy it to a folder on this computer first.")


def command_of(path, kind):
    """What starts it: (command, extra environment)"""
    if kind == "script":
        with open(path, "rb") as f:
            if f.read(2) != b"#!":  # (one that starts with it says itself what runs it)
                return [SCRIPTS.get(path.rpartition(".")[2].lower(), "sh"), path], {}
    if kind == "appimage" and wants_fuse(path):
        return [path], {"APPIMAGE_EXTRACT_AND_RUN": "1"}
    return [path], {}


def wants_fuse(path):
    """An older AppImage needs libfuse 2 to open itself. Where that isn't there, it can unpack itself instead."""
    if any(os.path.exists(os.path.join(d, "libfuse.so.2")) for d in ("/usr/lib", "/usr/lib64", "/lib/x86_64-linux-gnu")):
        return False
    with open(path, "rb") as f:
        return b"libfuse.so.2" in f.read(1 << 20)


def run(path, secret=False, wait=2.5):
    """Starts a program by itself, so it stays when Files Plus is closed. What it says goes to the
    computer's log (not for one in a vault: secret). One that ends at once most likely couldn't start,
    or is one for the terminal: {"ended": exit code, "said": its last lines}."""
    what = look(path)
    if what["why"] or not what["kind"]:
        raise ValueError(what["why"] or "That isn't a program.")
    allow(path)
    command, more = command_of(path, what["kind"])
    tag = "awl-run-" + secrets.token_hex(6)
    logged = not secret and shutil.which("systemd-cat")
    if logged:
        command = ["systemd-cat", "--identifier=" + tag, "--"] + command
    p = subprocess.Popen(command, cwd=os.path.dirname(path), env={**os.environ, **more}, stdin=subprocess.DEVNULL,
                         stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, start_new_session=True)
    try:
        code = p.wait(wait)
    except subprocess.TimeoutExpired:
        return {"ok": True}
    said = ""
    if logged:
        subprocess.run(["journalctl", "--user", "--sync"], capture_output=True, timeout=5)
        said = subprocess.run(["journalctl", "--user", "-t", tag, "-o", "cat", "-n", "12", "--no-pager", "-q"],
                              capture_output=True, text=True, errors="replace", timeout=5).stdout
        said = re.sub(r"\x1b\[[0-9;?]*[A-Za-z]", "", said).strip()[-900:]
    if code == 0 and not said:
        return {"ok": True}  # it handed over to a copy already open, or is done
    missing = re.search(r"error while loading shared libraries: (\S+?):", said)
    if missing:
        said = f"It needs {missing.group(1)}, which isn't on this computer."
    return {"ok": True, "ended": code, "said": said}


def terminal_line(path):
    """What to type to run it in a terminal."""
    what = look(path)
    if what["why"] or not what["kind"]:
        raise ValueError(what["why"] or "That isn't a program.")
    allow(path)
    command, more = command_of(path, what["kind"])
    return shlex.join((["env"] + [f"{k}={v}" for k, v in more.items()] if more else []) + command)


# ---------------------------------------------------------------------------------- the Start menu
def shortcuts():
    """The programs in the Start menu: {shortcut: program}"""
    out = {}
    for p in glob.glob(os.path.join(glob.escape(APPS), "awl-program-*.desktop")):
        try:
            with open(p) as f:
                m = re.search(r"^X-Awl-Program=(.*)$", f.read(), re.M)
        except (OSError, ValueError):
            continue
        if m:
            out[p] = m.group(1)
    return out


def shortcut_of(path):
    return next((p for p, at in shortcuts().items() if at == path), "")


def quote(arg):
    """One word of an Exec line: quoted, and then every backslash doubled, as in any line of a shortcut."""
    return '"' + re.sub(r'(["`$\\])', r"\\\1", arg).replace("\\", "\\\\").replace("%", "%%") + '"'


def write(path, text):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    fd, tmp = tempfile.mkstemp(prefix=".awl-", dir=os.path.dirname(path))
    with os.fdopen(fd, "w") as f:
        f.write(text)
    os.chmod(tmp, 0o644)
    os.replace(tmp, path)


def exec_line(path, kind, extra=()):
    command, more = command_of(path, kind)
    return " ".join((["env"] + [f"{k}={v}" for k, v in more.items()] if more else []) + [quote(c) for c in command + list(extra)])


def inside(path):
    """What an AppImage says about itself: its shortcut and its icon, unpacked from it."""
    with tempfile.TemporaryDirectory(prefix="awl-appimage-") as tmp:
        for part in ("*.desktop", ".DirIcon", "*.png", "*.svg"):  # only those at its top
            try:
                subprocess.run([path, "--appimage-extract", part], cwd=tmp, stdin=subprocess.DEVNULL, capture_output=True, timeout=30)
            except (OSError, subprocess.TimeoutExpired):
                break
        top = os.path.join(tmp, "squashfs-root")
        entry = {}
        for p in glob.glob(os.path.join(top, "*.desktop"))[:1]:
            with open(p, errors="replace") as f:
                part = f.read().partition("[Desktop Entry]")[2].partition("\n[")[0]
            for line in part.splitlines():
                k, eq, v = line.partition("=")
                if eq:
                    entry.setdefault(k.strip(), v.strip())
        icon = b""
        for n in (entry.get("Icon", "") + ".svg", entry.get("Icon", "") + ".png", ".DirIcon"):
            p = os.path.join(top, n)
            if os.path.isfile(p) and os.path.realpath(p).startswith(os.path.realpath(top) + "/") and os.path.getsize(p) < 8 << 20:
                with open(p, "rb") as f:
                    icon = f.read()
                break
        return entry, icon


def add(path, name):
    """Puts a program in the Start menu (again: its new name). Gives back the shortcut's path."""
    what = look(path)
    if what["why"] or not what["kind"]:
        raise ValueError(what["why"] or "That isn't a program.")
    name = " ".join(str(name or "").split())[:80] or nice_name(path)
    if re.search(r"[\x00-\x1f%]", path):
        raise ValueError("Rename it first: a name or folder with % in it doesn't work in the Start menu.")
    allow(path)
    entry, icon = inside(path) if what["kind"] == "appimage" else ({}, b"")
    key = "awl-program-" + (re.sub(r"[^a-z0-9]+", "-", name.lower()).strip("-")[:40] or "app") + "-" + hashlib.sha1(path.encode("utf-8", "surrogateescape")).hexdigest()[:6]
    picture = re.sub(r"[^a-z0-9.-]+", "-", name.lower()).split("-")[0]  # godot: its icon, when the computer has one of that name
    if icon:
        picture = os.path.join(ICONS, key + (".svg" if b"<svg" in icon[:4096].lower() else ".png"))
        os.makedirs(ICONS, exist_ok=True)
        with open(picture, "wb") as f:
            f.write(icon)
    old = shortcut_of(path)
    try:  # how its own shortcut starts it, like "--no-sandbox"
        extra = [a for a in shlex.split(entry.get("Exec", ""))[1:] if not a.startswith("%")]
    except ValueError:
        extra = []
    lines = ["[Desktop Entry]", "Type=Application", "Name=" + name.replace("\\", "\\\\"),
             "Comment=" + (entry.get("Comment") or tilde(path).replace("\\", "\\\\")),
             "Exec=" + exec_line(path, what["kind"], extra), "Path=" + os.path.dirname(path), "Icon=" + picture,
             "Terminal=" + ("true" if what["kind"] == "script" or entry.get("Terminal") == "true" else "false"),
             "Categories=" + entry.get("Categories", ""), "StartupWMClass=" + entry.get("StartupWMClass", ""), "X-Awl-Program=" + path]
    at = os.path.join(APPS, key + ".desktop")
    write(at, "\n".join(x for x in lines if not x.endswith("=")) + "\n")
    if old and old != at:
        remove(os.path.basename(old))
    return at


def remove(key):
    """Takes one out of the Start menu. Only ever one that was put there from Files Plus, or a site
    installed from Flare (flare/main.cpp), which is nothing but its shortcut and its picture."""
    name = os.path.basename(key).removesuffix(".desktop")
    path = os.path.join(APPS, name + ".desktop")
    if re.fullmatch(r"awl-web-[a-z0-9-]{1,60}", name):
        if os.path.isfile(path):
            os.remove(path)
        picture = os.path.join(DATA, "awl", "web-app-icons", name + ".png")
        if os.path.isfile(picture):
            os.remove(picture)
        return
    if path not in shortcuts():
        raise ValueError("It isn't in the Start menu.")
    os.remove(path)
    for p in glob.glob(os.path.join(glob.escape(ICONS), glob.escape(os.path.basename(path)[:-8]) + ".*")):
        os.remove(p)


def moved(old, new):
    """A file or folder was moved: the shortcuts of the programs in it start them where they are now."""
    for p, at in shortcuts().items():
        if at != old and not at.startswith(old + "/"):
            continue
        to = new + at[len(old):]
        with open(p) as f:
            text = f.read()
        text = text.replace(quote(at), quote(to))
        text = re.sub(r"^(X-Awl-Program=).*$", lambda m: m.group(1) + to, text, flags=re.M)
        text = re.sub(r"^(Path=).*$", lambda m: m.group(1) + os.path.dirname(to), text, flags=re.M)
        text = re.sub(r"^(Comment=).*$", lambda m: m.group(1) + tilde(to) if m.group(0)[8:] == tilde(at) else m.group(0), text, flags=re.M)
        write(p, text)


def check():
    """Not shown in the Start menu while the program isn't there."""
    for p, at in shortcuts().items():
        with open(p) as f:
            text = f.read()
        gone, hidden = not os.path.isfile(at), "\nNoDisplay=true\n" in text
        if gone and not hidden:
            write(p, text.rstrip("\n") + "\nNoDisplay=true\n")
        elif hidden and not gone:
            write(p, text.replace("\nNoDisplay=true\n", "\n"))


if __name__ == "__main__":
    if len(sys.argv) == 3 and sys.argv[1] == "remove":
        try:
            remove(sys.argv[2])
        except (OSError, ValueError) as e:
            sys.exit(str(e))
    else:
        sys.exit(__doc__)
