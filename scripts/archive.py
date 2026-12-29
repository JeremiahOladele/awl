#!/usr/bin/env python3
"""Zips and other archives for Files Plus: what is in one, unpacking one, and making a zip.

Unpacking goes through bsdtar (part of libarchive, which pacman itself needs, so it's always there):
zip, 7z, rar, tar and its kinds, iso, cab. Archives come from strangers, so:
  - it is unpacked in a folder of its own first (".awl-extract-…" beside where it goes) and moved into
    place only when all of it is out: nothing is ever written over, and nothing is left when it fails
  - names that climb out of the folder ("../") and links that lead out of it aren't unpacked
  - it stops before the disk is full, whatever size the archive says it is
"""
import bz2
import ctypes
import gzip
import lzma
import os
import re
import select
import shutil
import signal
import stat
import subprocess
import tempfile
import time
import zipfile

ENDS = (".tar.gz", ".tar.bz2", ".tar.xz", ".tar.zst", ".tar.lz4", ".tar.lzma", ".tgz", ".tbz2", ".tbz", ".txz", ".tzst",
        ".zip", ".7z", ".rar", ".tar", ".jar", ".cbz", ".cbr", ".cab", ".iso", ".gz", ".bz2", ".xz", ".zst", ".lzma")
ONE_FILE = {".gz": gzip.open, ".bz2": bz2.open, ".xz": lzma.open, ".lzma": lzma.open}  # just one file, squeezed
try:
    from compression import zstd
    ONE_FILE[".zst"] = zstd.open
except ImportError:
    pass
SQUEEZED = {"zip", "7z", "rar", "gz", "bz2", "xz", "zst", "jpg", "jpeg", "png", "webp", "gif", "heic", "avif", "mp3", "m4a", "ogg",
            "opus", "flac", "mp4", "mkv", "webm", "mov", "avi", "docx", "xlsx", "pptx", "odt", "ods", "odp", "epub", "jar", "apk"}
SPARE = 512 << 20  # never fills the disk closer than this
WORK = ".awl-extract-"


class Problem(Exception):
    """Something to tell the user. locked: it needs a password (or another one)."""
    def __init__(self, text, locked=False):
        super().__init__(text)
        self.locked = locked


def end_of(name):
    low = name.lower()
    return next((e for e in ENDS if low.endswith(e) and len(low) > len(e)), "")


def room(folder):
    s = os.statvfs(folder)
    return s.f_bavail * s.f_frsize


def readable(name):
    """A name in an old zip isn't always UTF-8: read as Windows wrote it, so it can be shown and kept."""
    try:
        name.encode()
        return name
    except UnicodeEncodeError:
        return os.fsencode(name).decode("cp437")


def _start(args, cwd=None, password=""):
    def child():
        ctypes.CDLL(None).prctl(1, signal.SIGKILL)  # ends with Files Plus
        os.nice(5)
    # No terminal of its own (start_new_session), so it reads the password from us, never from its arguments
    p = subprocess.Popen(["bsdtar"] + args, cwd=cwd, stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.PIPE,
                         env=dict(os.environ, LC_ALL="C.UTF-8"), start_new_session=True, preexec_fn=child)
    try:
        if password:
            p.stdin.write(password.encode() + b"\n")
        p.stdin.close()
    except OSError:
        pass
    return p


def _follow(p, password, check=None, most=None):
    """Waits for bsdtar, giving what it wrote. It asks for a password again and again: the first time it
    asks without one, or the second time with one, is an answer."""
    out, err, asked, looked = b"", b"", 0, 0
    pipes = [p.stdout, p.stderr]
    try:
        while pipes:
            for pipe in select.select(pipes, [], [], 0.3)[0]:
                got = os.read(pipe.fileno(), 65536)
                if not got:
                    pipes.remove(pipe)
                elif pipe is p.stdout:
                    out += got
                else:
                    err += got
                    asked = err.count(b"Enter passphrase:")
                    if asked > (1 if password else 0):
                        raise Problem("That isn't its password." if password else "It's locked with a password.", True)
                    err = err[-65536:]
            if most and out.count(b"\n") > most:
                break
            if check and time.monotonic() - looked > 0.3:
                looked = time.monotonic()
                check()
        return out, err.replace(b"Enter passphrase:", b"").decode(errors="replace")
    finally:
        if pipes:
            p.kill()
        p.wait()
        p.stdout.close()
        p.stderr.close()


def _why(err, password=""):
    low = err.lower()
    if "encrypted" in low or "encryption" in low or "passphrase" in low:
        return Problem("It's locked in a way Files Plus can't open.")
    if "no space left" in low:
        return Problem("The disk is full.")
    if "permission denied" in low:
        return Problem("There's no permission to read it.")
    if password and ("crc" in low or "bad" in low):
        return Problem("That may not be its password, or it's damaged.", True)
    return Problem("It's damaged, or isn't really an archive.")


def listing(path, show=300):
    """What is in an archive: {names, count, size (unpacked, if it says), more}."""
    end = end_of(path)
    if end in (".zip", ".jar", ".cbz"):
        try:
            with zipfile.ZipFile(path) as z:
                found = [i for i in z.infolist() if not i.is_dir() and not i.filename.startswith("__MACOSX/")]
                return {"names": [readable(i.filename) for i in found[:show]], "count": len(found), "size": sum(i.file_size for i in found),
                        "locked": any(i.flag_bits & 1 for i in found)}
        except (zipfile.BadZipFile, NotImplementedError, ValueError):
            pass  # bsdtar may still read it
    if end in ONE_FILE:
        return {"names": [os.path.basename(path)[:-len(end)]], "count": 1, "size": 0, "locked": False}
    most = 200000
    try:
        out, err = _follow(_start(["-tf", os.path.abspath(path)]), "", most=most)
    except Problem as e:
        if e.locked:
            return {"names": [], "count": 0, "size": 0, "locked": True}
        raise
    names = [readable(os.fsdecode(n)) for n in out.split(b"\n") if n and not n.endswith(b"/")]
    if not names and err.strip():
        raise _why(err)
    return {"names": names[:show], "count": len(names), "size": 0, "locked": False}


def _sweep(folder):
    """Folders half unpacked by a Files Plus that was closed meanwhile."""
    for e in os.scandir(folder):
        m = re.fullmatch(re.escape(WORK) + r"(\d+)-\w+", e.name)
        if m and e.is_dir(follow_symlinks=False) and not os.path.exists("/proc/" + m.group(1)):
            wipe(e.path)


def wipe(folder):
    """A folder and all in it, even where it was made read-only."""
    def again(func, path, _):
        for p in (os.path.dirname(path), path):
            try:
                if not os.path.islink(p):
                    os.chmod(p, 0o700)
            except OSError:
                pass
        try:
            func(path)
        except OSError:
            pass
    shutil.rmtree(folder, onexc=again)


def _tidy(work):
    """Makes what came out safe and usable: names that can be read, folders that can be opened, and
    nothing that leads out of the folder. How many things were left out."""
    left_out, seen = 0, {}
    for top, dirs, names in os.walk(work):
        os.chmod(top, (os.stat(top).st_mode & 0o777) | 0o700)
        for name in list(dirs) + names:
            path = os.path.join(top, name)
            good = readable(name)
            if good != name:
                new = os.path.join(top, good)
                if os.path.lexists(new):
                    new += "_"
                os.rename(path, new)
                if name in dirs:
                    dirs[dirs.index(name)] = os.path.basename(new)
                path = new
            st = os.lstat(path)
            if stat.S_ISLNK(st.st_mode):
                to = os.readlink(path)
                inside = os.path.normpath(os.path.join(top, to))
                if os.path.isabs(to) or not (inside + "/").startswith(work + "/"):
                    os.remove(path)
                    left_out += 1
            elif stat.S_ISREG(st.st_mode):
                os.chmod(path, (st.st_mode & 0o777) | 0o600)
                if st.st_nlink > 1:
                    n, _ = seen.get(st.st_ino, (0, 0))
                    seen[st.st_ino] = (n + 1, st.st_nlink)
            elif not stat.S_ISDIR(st.st_mode):  # a pipe or a device: nothing a file manager should make
                os.remove(path)
                left_out += 1
    if any(n != links for n, links in seen.values()):  # the same file as one outside the folder
        raise Problem("It has links that lead out of its folder, so it wasn't unpacked.")
    return left_out


def unpack(path, folder, free_name, password=""):
    """Unpacks an archive into folder. One thing in it comes out as itself, several in a folder named
    after the archive. Gives (the path that came out, how many things were left out)."""
    path = os.path.abspath(path)
    if not os.path.isfile(path):
        raise Problem("It isn't there any more.")
    end = end_of(path)
    if not end:
        raise Problem("It isn't an archive.")
    if not os.access(folder, os.W_OK | os.X_OK):
        raise Problem("Nothing can be written in that folder.")
    _sweep(folder)
    name = os.path.basename(path)[:-len(end)]
    if end in (".zip", ".jar", ".cbz"):
        try:
            with zipfile.ZipFile(path) as z:
                if sum(i.file_size for i in z.infolist()) > room(folder) - SPARE:
                    raise Problem("There isn't enough room on the disk to unpack it.")
        except (zipfile.BadZipFile, NotImplementedError, ValueError, OSError):
            pass

    def check():
        if room(folder) < SPARE:
            raise Problem("There isn't enough room on the disk to unpack it.")
    check()
    work = tempfile.mkdtemp(prefix=f"{WORK}{os.getpid()}-", dir=folder)
    try:
        if end in ONE_FILE:
            try:
                with ONE_FILE[end](path, "rb") as f, open(os.path.join(work, name), "wb") as to:
                    while chunk := f.read(4 << 20):
                        check()
                        to.write(chunk)
            except (OSError, EOFError, lzma.LZMAError, ValueError) as e:
                raise Problem("The disk is full." if getattr(e, "errno", 0) == 28 else "It's damaged, or isn't really an archive.")
            except Exception as e:  # zstd has an error of its own
                if isinstance(e, Problem):
                    raise
                raise Problem("It's damaged, or isn't really an archive.")
            shutil.copystat(path, os.path.join(work, name))
        else:
            # -o: owned by this user. Without -P it leaves out ".." and doesn't write through links.
            p = _start(["-xof", path], work, password)
            _, err = _follow(p, password, check)
            if p.returncode and not (climbed := _only_climbing(err)):
                raise _why(err, password)
        mac = os.path.join(work, "__MACOSX")
        if os.path.isdir(mac) and not os.path.islink(mac):
            wipe(mac)
        left_out = _tidy(work)
        if end not in ONE_FILE and p.returncode:
            left_out += climbed
        inside = os.listdir(work)
        if not inside:
            raise Problem("Everything in it led out of its folder, so nothing was unpacked." if left_out else "It's empty.")
        if len(inside) == 1:
            old = os.path.join(work, inside[0])
            new = free_name(folder, inside[0], os.path.isdir(old))
            os.rename(old, new)
        else:
            mask = os.umask(0)
            os.umask(mask)
            os.chmod(work, 0o777 & ~mask)
            new = free_name(folder, name, True)
            os.rename(work, new)
        return new, left_out
    finally:
        if os.path.isdir(work):
            wipe(work)


def _only_climbing(err):
    """How many names were left out for climbing out of the folder, when that is all that went wrong."""
    lines = [x for x in err.splitlines() if x.strip() and "Error exit delayed" not in x and "Removing leading" not in x]
    climbing = [x for x in lines if "Path contains '..'" in x or "through symlink" in x]
    return len(climbing) if climbing and len(climbing) == len(lines) else 0


def pack(paths, folder, name, free_name):
    """A zip of these files and folders, made in folder. Gives (its path, how many couldn't go in)."""
    todo, size, left_out, taken = [], 0, 0, set()
    for path in paths:
        path = os.path.abspath(path)
        if not os.path.lexists(path):
            raise Problem(f"{os.path.basename(path)} isn't there any more.")
        base, n = os.path.basename(path), 2
        stem, ext = (base, "") if os.path.isdir(path) else os.path.splitext(base)
        while base in taken:  # two of the same name, from different folders
            base, n = f"{stem} ({n}){ext}", n + 1
        taken.add(base)
        if os.path.isdir(path) and not os.path.islink(path):
            def refuse(e):
                raise Problem(f"{os.path.basename(e.filename)} can't be read.")
            for top, dirs, names in os.walk(path, onerror=refuse):
                at = os.path.normpath(os.path.join(base, os.path.relpath(top, path)))
                todo.append((top, at + "/", None))
                for d in dirs:
                    left_out += os.path.islink(os.path.join(top, d))
                todo += [(os.path.join(top, f), os.path.join(at, f), top) for f in names]
        else:
            todo.append((path, base, folder))
    files = []
    for path, at, inside in todo:
        st = os.lstat(path)
        if inside is None or stat.S_ISREG(st.st_mode):
            files.append((path, at))
            size += st.st_size if inside else 0
        else:  # links, pipes: a zip for other computers has no use for them
            left_out += 1
    if not any(not at.endswith("/") for _, at in files) and left_out:
        raise Problem("There's nothing in it that can go in a zip.")
    if not os.access(folder, os.W_OK | os.X_OK):
        raise Problem("Nothing can be written in that folder.")
    if size > room(folder) - SPARE:
        raise Problem("There may not be enough room on the disk for the zip.")
    fd, work = tempfile.mkstemp(prefix=".awl-zip-", suffix=".part", dir=folder)
    try:
        with os.fdopen(fd, "wb") as f, zipfile.ZipFile(f, "w", zipfile.ZIP_DEFLATED, strict_timestamps=False) as z:
            for path, at in files:
                try:
                    z.write(path, at, zipfile.ZIP_STORED if at.rpartition(".")[2].lower() in SQUEEZED else None)
                except OSError as e:
                    raise Problem("The disk is full." if e.errno == 28 else f"{os.path.basename(path)} can't be read.")
        mask = os.umask(0)
        os.umask(mask)
        os.chmod(work, 0o666 & ~mask)
        new = free_name(folder, name + ".zip")
        os.rename(work, new)
        return new, left_out
    finally:
        if os.path.exists(work):
            os.remove(work)
