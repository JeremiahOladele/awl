#!/usr/bin/env python3
"""Engine of Files Plus, awl's file manager.

Every file in the watched folders sits in one list. People find them by tags, search and
prominence (how often a file is used) instead of by folder.

  files.py watch   the background part: keeps the list up to date as files come and go, counts each
                   time a file is opened, reads what is inside files so search can find it, and
                   suggests tags and links. Only one runs; it is started by Hyprland and by the app.
  files.py app     talks JSON lines with FilesView.qml on stdin/stdout. Each request may carry an
                   "id", which its answer repeats.

Everything is kept in one SQLite database ($XDG_DATA_HOME/awl/files.db). Nothing leaves the computer.
"""
from stat import S_ISREG
import collections
from queue import Empty, Queue
import ctypes
import ctypes.util
import errno
import fcntl
import hashlib
import json
import os
import re
import secrets
import select
import shutil
import sqlite3
import struct
import subprocess
import sys
import tempfile
import threading
import time
import urllib.parse
import zipfile

HOME = os.path.expanduser("~")
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import archive  # noqa: E402  unpacking archives and making zips
import programs  # noqa: E402  running downloaded programs, and putting them in the Start menu
import phrase  # noqa: E402  plain phrases in a search ("pdf from last week")
SEE_LOCK = threading.Lock()  # migration mode reads several files at once; the picture model takes one at a time
import see  # noqa: E402  what is in pictures (needs numpy, onnxruntime and its model; works without them, seeing nothing)
DATA = os.path.join(os.environ.get("XDG_DATA_HOME") or os.path.join(HOME, ".local/share"), "awl")
DB = os.path.join(DATA, "files.db")
CONFIG = os.environ.get("XDG_CONFIG_HOME") or os.path.join(HOME, ".config")
CACHE = os.path.join(os.environ.get("XDG_CACHE_HOME") or os.path.join(HOME, ".cache"), "awl", "files")
THUMBS = os.path.join(CACHE, "thumbs")
RUNTIME = os.environ.get("XDG_RUNTIME_DIR") or CACHE
LOCK = os.path.join(RUNTIME, "awl-files.lock")
STATUS = os.path.join(RUNTIME, "awl-files-status.json")
BIN = os.path.join(DATA, "bin")  # the recycle bin: files/<id>/<name>

SKIP_DIRS = {"node_modules", "__pycache__", "venv", ".venv", "site-packages", "target", ".git"}
SKIP_ENDS = (".part", ".crdownload", ".tmp", ".swp", "~", ".partial", ".download")
REPEAT = 30 * 60     # opens of one file by apps closer together than this count once (in Files Plus: 2 minutes)
TEXT_MAX = 120_000   # most of a file's words kept for search

# The tags made on first start: top tags, their color, and the tags inside them with the endings
# that belong to each.
DEFAULT_TAGS = [
    ("Images", "#8ec5ff", [("PNG", "png"), ("JPEG", "jpg jpeg jfif"), ("GIF", "gif"), ("WebP", "webp"), ("SVG", "svg"),
                           ("HEIC", "heic heif avif"), ("RAW", "raw cr2 cr3 nef arw dng orf rw2"), ("BMP", "bmp tif tiff ico"), ("Screenshots", "")]),
    ("Code", "#b39ddb", [("Python", "py pyw ipynb"), ("JavaScript", "js mjs cjs jsx"), ("TypeScript", "ts tsx"), ("C", "c h"),
                         ("C++", "cpp cc cxx hpp hh hxx"), ("C#", "cs"), ("Rust", "rs"), ("Go", "go"), ("Java", "java"),
                         ("Kotlin", "kt kts"), ("Swift", "swift"), ("PHP", "php"), ("Ruby", "rb"), ("Lua", "lua"),
                         ("Shell", "sh bash zsh fish"), ("QML", "qml"), ("HTML", "html htm"), ("CSS", "css scss sass less"),
                         ("JSON", "json jsonc"), ("YAML and TOML", "yaml yml toml ini conf"), ("SQL", "sql")]),
    ("Documents", "#ffd58a", [("PDF", "pdf"), ("Word", "doc docx odt rtf"), ("Spreadsheets", "xls xlsx ods csv tsv"),
                              ("Slides", "ppt pptx odp key"), ("Plain text", "txt log"), ("Markdown", "md markdown"), ("eBooks", "epub mobi azw3")]),
    ("Audio", "#f6a5c0", [("MP3", "mp3"), ("FLAC", "flac"), ("WAV", "wav"), ("OGG", "ogg oga"), ("M4A", "m4a aac"), ("Opus", "opus")]),
    ("Video", "#ffb38a", [("MP4", "mp4 m4v"), ("MOV", "mov"), ("MKV", "mkv"), ("WebM", "webm"), ("AVI", "avi wmv flv")]),
    ("Applications", "#9fe0b8", [("AppImage", "appimage"), ("Flatpak", "flatpak flatpakref"), ("Packages", "deb rpm zst"),
                                 ("Windows apps", "exe msi")]),
    # Everything made of words, whatever else it is (its rule has all of TEXT_EXTS), and notes from Notes
    ("Text", "#a7d8de", [("Notes", "nt")]),
]
KIND_OF_TAG = {"Images": "image", "Code": "code", "Documents": "document", "Audio": "audio", "Video": "video", "Applications": "app",
               "Text": "document"}
CODE_EXTS = " ".join(e for _, es in DEFAULT_TAGS[1][2] for e in es.split())
TEXT_EXTS = CODE_EXTS + " txt log text md markdown rst org adoc csv tsv nt"
EXT_KIND = {}
for _top, _color, _subs in DEFAULT_TAGS:
    for _sub, _exts in _subs:
        for _e in _exts.split():
            EXT_KIND.setdefault(_e, KIND_OF_TAG[_top])
for _e in "zip tar gz xz 7z rar bz2 tgz txz tbz2 cab iso".split():
    EXT_KIND[_e] = "archive"
TEXTY = {e for e, k in EXT_KIND.items() if k == "code"} | {"txt", "log", "text", "md", "markdown", "rst", "org", "adoc", "csv", "tsv"}
OFFICE = {"docx", "odt", "xlsx", "ods", "pptx", "odp", "epub"}
COLORS = ["#8ec5ff", "#b39ddb", "#ffd58a", "#f6a5c0", "#ffb38a", "#9fe0b8", "#ff8a9a", "#a7d8de", "#c5e1a5", "#d7b8f3"]
LEVELS = [  # how much of the computer the engine may use: pause between files, reads pictures' words
    {"name": "Barely", "pause": 2.0, "ocr": False, "nice": 19, "cpu": "1 core, lowest priority", "memory": "up to 150 MB"},
    {"name": "Gentle", "pause": 0.6, "ocr": True, "nice": 19, "cpu": "1 core, low priority", "memory": "up to 300 MB"},
    {"name": "Balanced", "pause": 0.15, "ocr": True, "nice": 15, "cpu": "1 core", "memory": "up to 400 MB"},
    {"name": "Quick", "pause": 0.03, "ocr": True, "nice": 10, "cpu": "1 core, normal priority", "memory": "up to 500 MB"},
    {"name": "Flat out", "pause": 0.0, "ocr": True, "nice": 0, "cpu": "as much as it can", "memory": "up to 600 MB"},
]
# How hard it looks for words in pictures. More finds words in fancy lettering, small or turned
# text and light-on-dark text, but reads slower and lets in more wrong words. "near" also finds a
# search word in a picture's words when they are only nearly the same ("hell" for "hello").
SENSITIVITY = [
    {"name": "Strict", "look": 0.06, "passes": 0, "conf": 65, "near": 0, "about": "Only clear, plain text. Quickest."},
    {"name": "Normal", "look": 0.05, "passes": 1, "conf": 55, "near": 0, "about": "Also small and scattered text."},
    {"name": "Sensitive", "look": 0.04, "passes": 2, "conf": 45, "near": 0.86, "about": "Also light-on-dark and fancy lettering, and nearly-matching words."},
    {"name": "Very sensitive", "look": 0.034, "passes": 3, "conf": 38, "near": 0.8, "about": "Also turned and upside-down text. About 6 times slower than Normal."},
    {"name": "Everything", "look": 0.028, "passes": 3, "conf": 25, "near": 0.72, "about": "Whatever looks like a word. Finds the most, and the most wrong matches."},
]
DEFAULTS = {"reading": 2, "see": True, "level": 1, "plugged": True, "fullscreen": True, "paused": False, "text": True, "ocr": True, "suggest": True,
            "folderTags": True, "driveTags": True, "folders": None, "fadeDays": 60, "binDays": 30, "spaceSkip": [], "showDots": False,
            "smartNames": False, "migration": False}
MIGRATION_LEVEL = 3  # each reader in migration mode: no pause between files, below normal priority so the desktop stays smooth
LIVE_T = "f.binned is null and present(f.path) and f.hidden=0"  # not in the recycle bin, nor on a drive that's unplugged, nor hidden
SHOWN_HIDDEN_T = "f.binned is null and present(f.path) and f.hidden=1 and f.path not like '%/.%'"  # the Hidden view (files you hid)
# Dot files and folders (.minecraft, .config, .bashrc): shown only in folder views, with "Show dot files"
# on. Their files are kept hidden from every other view, and what's in them is never read (keys,
# passwords and app logins live there).
LIVE_DOTS_T = "f.binned is null and present(f.path) and (f.hidden=0 or f.path like '%/.%')"
# These are written as present(f.path), but used with that check in plain SQL (set_live, each time the
# drives that are away change): a Python call per row took 13 s over 1.5 million tagged files.
LIVE, SHOWN_HIDDEN, LIVE_DOTS = (t.replace("present(f.path) and ", "") for t in (LIVE_T, SHOWN_HIDDEN_T, LIVE_DOTS_T))


def dotted(path):
    return "/." in (path or "")


HIDDEN_TAG = ".hidden"  # given by itself to every file found in a dot folder (or named with a dot)


def hidden_tag(db, make=True):
    row = db.execute("select id from tags where name=? and parent is null and source='dots'", (HIDDEN_TAG,)).fetchone()
    if row or not make:
        return row[0] if row else None
    pos = db.execute("select coalesce(max(pos), 0) + 1 from tags where parent is null").fetchone()[0]
    return db.execute("insert into tags(name, color, parent, pos, source) values(?,?,?,?,?)", (HIDDEN_TAG, "#9a96a8", None, pos, "dots")).lastrowid


def tag_dotted(db, fids):
    if fids:
        tid = hidden_tag(db)
        db.executemany("insert or ignore into file_tags(file, tag, source) values(?,?, 'dots')", [(f, tid) for f in fids])

# Drives (USB sticks, SD cards) opened in Files Plus are read like the folders it watches. Unplugged,
# their files are kept, with their tags, but not shown until the drive is back.
AWAY = ()  # the opened drives that aren't plugged in now, as "/run/media/you/NAME/"


# For tests: AWL_FILES_DRIVES names a folder whose folders count as drives plugged in
FAKE_DRIVES = os.environ.get("AWL_FILES_DRIVES", "")


def drives_top():
    return FAKE_DRIVES or "/run/media/" + os.environ.get("USER", "")


# Vaults (scripts/vault.py): encrypted folders, open at ~/Vaults/NAME. Open, their files are listed like
# a drive's (tags kept inside the vault, so they're encrypted too), but never read: no words, pictures
# or previews of them are kept. Locked, everything about them is forgotten here, written over.
VAULTS = (os.environ.get("AWL_VAULTS") or os.path.join(os.path.expanduser("~"), "Vaults")).rstrip("/")


# Files deleted in a vault stay in it, scrambled when it's locked like everything else there: each in a
# folder of its own, VAULT/.awl-bin/KEY/NAME, with KEY.json beside it saying where it was, when it was
# deleted and the tags you gave it. The list of the recycle bin has them while the vault is open.
VAULT_BIN = ".awl-bin"


def in_vault(path):
    return (path or "").startswith(VAULTS + "/")


def open_vaults():
    try:
        return sorted(e.path for e in os.scandir(VAULTS) if e.is_dir() and os.path.ismount(e.path))
    except OSError:
        return []


def is_drive(path):
    if in_vault(path) and os.path.dirname(path.rstrip("/")) == VAULTS:
        return os.path.ismount(path)
    if FAKE_DRIVES:
        return os.path.dirname(path.rstrip("/")) == FAKE_DRIVES.rstrip("/") and os.path.isdir(path)
    return os.path.ismount(path)


def word_start(name, start):
    """A word in name begins with start (lower case): the search for words of one or two letters."""
    return any(w.startswith(start) for w in re.findall(r"[^\W_]+", (name or "").lower()))


def present(path):
    return 0 if AWAY and path and path.startswith(AWAY) else 1


def away_sql():
    """present(f.path) as plain SQL: true when the file isn't on a drive that's away."""
    if not AWAY:
        return "1"
    return "(" + " and ".join(f"substr(f.path, 1, {len(p)}) <> '{p.replace(chr(39), chr(39) * 2)}'" for p in AWAY) + ")"


def set_live():
    global LIVE, SHOWN_HIDDEN, LIVE_DOTS
    here = away_sql()
    LIVE, SHOWN_HIDDEN, LIVE_DOTS = (t.replace("present(f.path)", here) for t in (LIVE_T, SHOWN_HIDDEN_T, LIVE_DOTS_T))


def drive_of(path):
    """The drive a path is on, if it's on a plugged-in drive: its top folder, or ""."""
    path = os.path.abspath(path or "")
    for top in (drives_top(), "/media"):
        if path.startswith(top + "/"):
            parts = path[len(top) + 1:].split("/")
            mount = os.path.join(top, parts[0])
            if parts[0] and is_drive(mount):
                return mount
    return ""


def mounted_drives():
    """Drives plugged in and open now: the folders under /run/media/you (where they're opened)."""
    try:
        found = [e.path for e in os.scandir(drives_top()) if e.is_dir() and is_drive(e.path)]
    except OSError:
        found = []
    return sorted(found + open_vaults())


ENGINE = False  # this process is the engine (files.py watch), which does the slow catching up
PRESENT = set()  # the drives this process has seen plugged in, so their tags are read once each time


def drives(db):
    """Drives Files Plus reads: every one plugged in (from the first time, they're kept), and (sets AWAY)
    the ones that aren't plugged in now. A drive just plugged in gets back the tags kept on it."""
    global AWAY, PRESENT
    known = setting(db, "drives") or []
    here = mounted_drives()
    new = [d for d in here if d not in known]
    if new:
        known = known + new
        set_setting(db, "drives", known)
        PRESENT = PRESENT - set(new)  # a vault locked and opened again before this window looked: read it again
    locked = [d for d in known if in_vault(d) and not is_drive(d)]
    if locked:  # a vault was locked: nothing about what's in it stays here
        for d in locked:
            forget_for_good(db, d)
        known = [d for d in known if d not in locked]
        set_setting(db, "drives", known)
    now = {d for d in known if is_drive(d)}
    if any(in_vault(d) for d in PRESENT - now):
        UNDO.clear()  # what was done in it isn't remembered either
    if now - PRESENT:
        gone = same_drive_again(db, known, sorted(now - PRESENT))
        if gone:
            known = [d for d in known if d not in gone]
            set_setting(db, "drives", known)
    away = tuple(d.rstrip("/") + "/" for d in known if not is_drive(d))
    if away != AWAY:
        AWAY = away
        set_live()
    for d in sorted(now - PRESENT):
        try:
            read_drive_tags(db, d)
            if in_vault(d):
                read_vault_bin(db, d)
        except Exception as e:  # a tags file that can't be read never stops the rest
            print(f"files: the tags on {d} couldn't be read: {e}", file=sys.stderr)
        if ENGINE:
            try:
                tag_drive_files(db, d)
            except Exception as e:
                print(f"files: the files on {d} couldn't get its tag: {e}", file=sys.stderr)
    PRESENT = now
    return sorted(now)


# Tags kept on the drive itself, so a drive taken to another computer with awl (or plugged in again
# after its files were tidied away here) still has them. Only tags you gave are kept: the automatic
# ones (Pictures, Documents...) come back by themselves.
DRIVE_TAGS = ".awl-tags.json"


def disks_now():
    """{mount: {"disk", "uuid", "onDisk"}} for what's mounted: the filesystem's own id (uuid), the
    stick or card it's on (disk: its serial and size, "" when that can't tell one from another, as a
    card reader's serial is the reader's, not the card's) and every filesystem id on that disk now."""
    cmd = (os.environ.get("AWL_FILES_LSBLK") or "lsblk -J -b -o PATH,TYPE,PKNAME,UUID,SERIAL,SIZE,MODEL,VENDOR,MOUNTPOINTS").split()
    try:
        devs = json.loads(subprocess.run(cmd, capture_output=True, text=True, timeout=5).stdout or "{}").get("blockdevices") or []
    except (OSError, ValueError, subprocess.SubprocessError):
        return {}
    flat = []

    def add(d):
        flat.append(d)
        for c in d.get("children") or []:
            add(c)
    for d in devs:
        add(d)
    byname = {os.path.basename(d.get("path") or ""): d for d in flat}
    out = {}
    for d in flat:
        for m in d.get("mountpoints") or []:
            if not m:
                continue
            disk = byname.get(d.get("pkname") or "") or d
            serial = str(disk.get("serial") or "").strip()
            words = " ".join(str(disk.get(k) or "") for k in ("serial", "model", "vendor")).lower()
            name = os.path.basename(disk.get("path") or "")
            uuids = [x.get("uuid") for x in flat if x is disk or x.get("pkname") == name]
            out[m.rstrip("/")] = {"disk": f"{serial}|{disk.get('size')}" if serial and "generic" not in words and "reader" not in words else "",
                                  "uuid": d.get("uuid") or "", "onDisk": [u for u in uuids if u]}
    return out


def same_drive_again(db, known, plugged):
    """Drives just plugged in that were known before under another name. The same filesystem with a
    new name (renamed): its files and tags move over. The same stick whose old filesystem is gone
    (erased, formatted, a new image written): what was kept about its old files is forgotten. Says
    which of the old names are done with."""
    ids = disks_now()
    seen = setting(db, "driveSeen") or {}
    gone = []
    for d in plugged:
        me = ids.get(d.rstrip("/"))
        if not me or in_vault(d):
            continue
        for old in known:
            was = seen.get(old)
            if old == d or old in gone or not was or is_drive(old):
                continue
            if me["uuid"] and was.get("uuid") == me["uuid"]:
                move(db, old.rstrip("/"), d.rstrip("/"))
                gone.append(old)
            elif me["disk"] and was.get("disk") == me["disk"] and was.get("uuid") and was["uuid"] not in me["onDisk"]:
                forget(db, old.rstrip("/"))
                gone.append(old)
        seen[d] = {"disk": me["disk"], "uuid": me["uuid"]}
    for old in gone:
        seen.pop(old, None)
    set_setting(db, "driveSeen", seen)
    return gone


def reading_counts(db):
    """(read, all) for "N of M files read": files the engine never reads (in the bin, in a vault, or
    hidden behind a dot, like ~/.bashrc and shell histories) aren't counted as waiting to be read, nor
    those on a drive that isn't plugged in (read when it's back)."""
    never = db.execute("select count(*) from files f where state=0 and (binned is not null or path like ? or path like '%/.%' or not "
                       + away_sql() + ")", (VAULTS + "/%",)).fetchone()[0]
    read = db.execute("select count(*) from files where state<>0").fetchone()[0]
    return read, db.execute("select count(*) from files").fetchone()[0] - never


def forget_for_good(db, top):
    """Everything kept about the files under a folder, gone and written over (a vault just locked)."""
    like = top.rstrip("/").replace("\\", "\\\\").replace("%", "\\%").replace("_", "\\_") + "/%"
    rows = db.execute("select id from files where path like ? escape '\\'", (like,)).fetchall()
    db.execute("pragma secure_delete=on")
    for r in rows:
        db.execute("delete from words where rowid=?", (r["id"],))
        db.execute("delete from files where id=?", (r["id"],))
        drop_thumb(r["id"])
    folders = db.execute("delete from binned_folders where path like ? escape '\\'", (like,)).rowcount
    if rows or folders:
        db.execute("pragma wal_checkpoint(truncate)")  # and out of the write-ahead log too


def tag_path(db, tid):
    """A tag's full name, its parents first: "Games/Saves"."""
    names = []
    while tid:
        row = db.execute("select name, parent from tags where id=?", (tid,)).fetchone()
        if not row:
            break
        names.insert(0, row["name"].replace("/", " "))
        tid = row["parent"]
    return "/".join(names)


def drive_tags(db, mount):
    """What the tags file on a drive should say now, or None when nothing on it has tags you gave."""
    like = mount.rstrip("/").replace("\\", "\\\\").replace("%", "\\%").replace("_", "\\_") + "/%"
    files, tags = {}, {}
    for r in db.execute("""select f.path, f.size, f.mtime, ft.tag from file_tags ft join files f on f.id=ft.file
                           where (ft.source='you' or ft.source like 'app%') and f.binned is null and f.path like ? escape '\\' order by f.path""", (like,)):
        rel = r["path"][len(mount.rstrip("/")) + 1:]
        if r["tag"] not in tags:
            tags[r["tag"]] = tag_path(db, r["tag"])
        e = files.setdefault(rel, {"tags": [], "size": r["size"], "mtime": round(r["mtime"], 3)})
        e["tags"].append(tags[r["tag"]])
    for r in db.execute("""select f.path, b.tag from blocked b join files f on f.id=b.file
                           where f.binned is null and f.path like ? escape '\\'""", (like,)):
        rel = r["path"][len(mount.rstrip("/")) + 1:]
        if r["tag"] not in tags:
            tags[r["tag"]] = tag_path(db, r["tag"])
        e = files.setdefault(rel, {"tags": [], "size": 0, "mtime": 0})
        e.setdefault("notTags", []).append(tags[r["tag"]])
    if not files:
        return None
    colors = {}
    for tid, name in tags.items():
        row = db.execute("select color from tags where id=?", (tid,)).fetchone()
        colors[name] = row["color"] if row else ""
    return {"awl": 1, "about": "Tags given to files on this drive in awl's Files Plus. Safe to delete: the files stay.",
            "tagColors": colors, "files": files}


DRIVE_TAG_IDS = {}  # drive → the tag its files get


def removable(mount):
    """A drive that's plugged in from outside (a flash drive, a card, a USB disk), not a part of the
    computer's own disk opened as a drive (the Windows part)."""
    if FAKE_DRIVES:
        return True
    try:
        dev = os.stat(mount).st_dev
        sys_path = os.path.realpath(f"/sys/dev/block/{os.major(dev)}:{os.minor(dev)}")
    except OSError:
        return False
    if "/usb" in sys_path or "/mmc" in sys_path:
        return True
    for p in (sys_path, os.path.dirname(sys_path)):
        try:
            with open(os.path.join(p, "removable")) as f:
                if f.read().strip() == "1":
                    return True
        except OSError:
            pass
    return False


def drive_tag_for(db, mount):
    """The tag every file on a drive gets: the drive's name, inside Drives ("Drives/COS_202611"), so its
    files can be found among the rest. None for vaults, the computer's own disk, or when turned off."""
    if not setting(db, "driveTags") or in_vault(mount) or not removable(mount):
        return None
    tid = DRIVE_TAG_IDS.get(mount)
    if tid and db.execute("select 1 from tags where id=?", (tid,)).fetchone():
        return tid
    name = os.path.basename(mount.rstrip("/"))
    if not name:
        return None
    tid = DRIVE_TAG_IDS[mount] = tag_named(db, "Drives/" + name, source="drive")
    return tid


def tag_drive_files(db, mount):
    """Gives the drive's tag to every file known on it (not written onto the drive: it comes from where they are)."""
    tid = drive_tag_for(db, mount)
    if not tid:
        return 0
    like = mount.rstrip("/").replace("\\", "\\\\").replace("%", "\\%").replace("_", "\\_") + "/%"
    return db.execute("""insert or ignore into file_tags(file, tag, source) select id, ?, 'drive' from files
                         where binned is null and path like ? escape '\\' and id not in (select file from blocked where tag=?)""",
                      (tid, like, tid)).rowcount


def write_drive_tags(db, mount):
    """Keeps the tags file on a drive up to date. Says whether it changed it."""
    if not is_drive(mount):
        return False
    path = os.path.join(mount, DRIVE_TAGS)
    want = drive_tags(db, mount)
    try:
        with open(path) as f:
            had = json.load(f)
    except (OSError, ValueError):
        had = None
    if want is None and had is None:
        return False
    if had is not None and want is not None:
        want["id"] = had.get("id") or want.get("id")
        if {k: v for k, v in had.items() if k != "saved"} == {k: v for k, v in want.items() if k != "saved"}:
            return False
    if want is None:  # every tag on it was taken off
        want = {"awl": 1, "about": had.get("about", ""), "id": had.get("id"), "tagColors": {}, "files": {}}
    want.setdefault("id", None)
    want["id"] = want["id"] or os.urandom(8).hex()
    want["saved"] = time.time()
    if not os.access(mount, os.W_OK):
        return False  # a drive that can't be written to (a disc, a locked card)
    tmp = path + ".new"
    try:
        with open(tmp, "w") as f:
            json.dump(want, f, indent=1)
            f.flush()
            os.fsync(f.fileno())
        os.replace(tmp, path)
    except OSError:
        try:
            os.remove(tmp)
        except OSError:
            pass
        return False
    ids = setting(db, "driveIds") or {}
    if ids.get(want["id"]) != mount:
        ids[want["id"]] = mount
        set_setting(db, "driveIds", ids)
    return True


def write_all_drive_tags(db):
    for d in drives(db):
        write_drive_tags(db, d)


def read_drive_tags(db, mount):
    """The tags kept on a drive, given to its files here. A drive known before under another name (two
    drives with the same name plugged in once) has what was kept for it moved over to where it is now."""
    path = os.path.join(mount, DRIVE_TAGS)
    try:
        with open(path) as f:
            kept = json.load(f)
    except (OSError, ValueError):
        return 0
    if not isinstance(kept, dict) or not isinstance(kept.get("files"), dict):
        return 0
    ids = setting(db, "driveIds") or {}
    was = ids.get(kept.get("id") or "")
    if was and was != mount and not is_drive(was):
        move(db, was.rstrip("/"), mount.rstrip("/"))
        known = [d for d in (setting(db, "drives") or []) if d != was]
        set_setting(db, "drives", known + ([mount] if mount not in known else []))
    if kept.get("id"):
        ids[kept["id"]] = mount
        set_setting(db, "driveIds", ids)
    colors = kept.get("tagColors") or {}
    made, given = {}, 0

    def tag(name):
        if name not in made:
            made[name] = tag_named(db, name, color=colors.get(name) or None)
        return made[name]

    db.execute("begin immediate")
    try:
        for rel, e in kept["files"].items():
            if not isinstance(e, dict) or rel.startswith("/") or ".." in rel.split("/"):
                continue
            full = os.path.join(mount, rel)
            if not wanted(os.path.basename(full)):
                continue
            fid, _ = upsert(db, full)
            if not fid:
                continue  # that file isn't on the drive now
            for name in e.get("tags") or []:
                if isinstance(name, str) and name.strip():
                    given += db.execute("insert or ignore into file_tags(file, tag, source) values(?,?, 'you')", (fid, tag(name))).rowcount
            for name in e.get("notTags") or []:
                if isinstance(name, str) and name.strip():
                    t = tag(name)
                    db.execute("insert or ignore into blocked(file, tag) values(?,?)", (fid, t))
                    db.execute("delete from file_tags where file=? and tag=? and source<>'you'", (fid, t))
        db.execute("commit")
    except Exception:
        db.execute("rollback")
        raise
    if given:
        apply_rules(db)  # the automatic tags, for the files just added
    return given


def level_of(db, folder, dots=False):
    """One folder as it is now: its files brought in line with the disk (so a drive's folder shows at
    once, before the whole drive is read), and the folders inside it, each with how many files.
    Dot files and folders too with dots. A folder in the home folder that isn't one Files Plus reads
    has its files added as it's looked at (kept "browsed", so the next reading doesn't drop them)."""
    folder = folder.rstrip("/") or "/"
    read = any(folder == r or folder.startswith(r.rstrip("/") + "/") for r in folders(db))
    if dotted(folder) and not dots:
        return []
    inside = read or folder == HOME or folder.startswith(HOME + "/")
    subs, names = [], set()
    try:
        entries = list(os.scandir(folder))
    except OSError:
        return []
    for e in entries:
        try:
            if e.is_dir(follow_symlinks=False):
                if (dots or not e.name.startswith(".")) and e.name not in SKIP_DIRS and e.name not in ("System Volume Information", "$RECYCLE.BIN", "lost+found", VAULT_BIN):
                    subs.append(e)
            elif inside and e.is_file(follow_symlinks=False) and (wanted(e.name) or dots and not e.name.endswith(SKIP_ENDS)):
                names.add(e.path)
        except OSError:
            continue
    if inside:
        like = folder.replace("\\", "\\\\").replace("%", "\\%").replace("_", "\\_") + "/%"
        known = {r["path"] for r in db.execute("select path from files where binned is null and path like ? escape '\\' and path not like ? escape '\\'",
                                               (like, like + "/%"))}
        added = []
        for path in names - known:
            fid, _ = upsert(db, path, browsed=not read or dotted(path))
            if fid:
                added.append(fid)
        for path in known - names:
            if not os.path.exists(path):
                forget(db, path)
        if added:
            apply_rules(db, added)
    out = []
    for e in sorted(subs, key=lambda e: e.name.lower())[:300]:
        like = e.path.replace("\\", "\\\\").replace("%", "\\%").replace("_", "\\_") + "/%"
        n = db.execute(f"select count(*) from files f where {LIVE_DOTS if dots else LIVE} and f.path like ? escape '\\'", (like,)).fetchone()[0]
        out.append({"name": e.name, "path": e.path, "count": n, "dot": e.name.startswith(".")})
    return out


# ---------------------------------------------------------------------------------------- storage

def connect():
    """The list of files, made or brought up to date first. One at a time: on a new computer the engine
    and a window start together, and both would add the same parts to it."""
    os.makedirs(DATA, exist_ok=True)
    with open(DB + ".lock", "w") as f:
        fcntl.flock(f, fcntl.LOCK_EX)
        return connect_now()


def connect_now():
    db = sqlite3.connect(DB, timeout=10, isolation_level=None, check_same_thread=False)
    # Changes made together start with "begin immediate", which waits for another window or the engine
    # to finish. A plain "begin" that reads first and writes later fails at once ("database is locked").
    db.row_factory = sqlite3.Row
    db.create_function("present", 1, present, deterministic=False)
    db.create_function("word_start", 2, word_start, deterministic=True)
    db.execute("pragma journal_mode=wal")
    db.execute("pragma synchronous=normal")
    db.execute("pragma foreign_keys=on")
    db.execute("pragma secure_delete=on")  # what goes is written over: names of files in a vault, once it's locked
    db.executescript("""
    create table if not exists files(id integer primary key, path text unique, name text, ext text, size integer,
        mtime real, kind text, added real, score integer default 0, last real, state integer default 0,
        seen text, meta text, thumb text);
    create index if not exists files_score on files(score desc, mtime desc);
    create virtual table if not exists words using fts5(name, body, tokenize='unicode61 remove_diacritics 2');
    create virtual table if not exists words_known using fts5vocab(words, 'row');  -- every word, for typos
    create table if not exists tags(id integer primary key, name text, color text, parent integer references tags(id) on delete cascade,
        exts text default '', smart integer default 0, pos integer default 0);
    create table if not exists file_tags(file integer references files(id) on delete cascade,
        tag integer references tags(id) on delete cascade, source text, primary key(file, tag));
    create index if not exists file_tags_tag on file_tags(tag);
    create table if not exists blocked(file integer references files(id) on delete cascade,
        tag integer references tags(id) on delete cascade, primary key(file, tag));
    create table if not exists rules(id integer primary key, name text, tag integer references tags(id) on delete cascade,
        exts text default '', words text default '', folder text default '', kinds integer default 1, enabled integer default 1,
        made real, pos integer default 0);
    create table if not exists events(file integer references files(id) on delete cascade, kind text, at real);
    create index if not exists events_file on events(file, at);
    create table if not exists links(a integer references files(id) on delete cascade, b integer references files(id) on delete cascade,
        note text default '', source text, state text, primary key(a, b));
    create table if not exists groups(id integer primary key, name text, made real, source text);
    create table if not exists group_files(grp integer references groups(id) on delete cascade,
        file integer references files(id) on delete cascade, primary key(grp, file));
    create table if not exists suggestions(id integer primary key, kind text, key text unique, title text, body text,
        data text, state text default 'open', made real);
    create table if not exists settings(key text primary key, value text);
    create table if not exists looks(file integer primary key references files(id) on delete cascade, vec blob); -- what a picture shows, as numbers (see.py)
    create table if not exists binned_folders(id integer primary key, origin text, path text, at real, files integer, emptied integer default 0); -- whole folders in the recycle bin
    create table if not exists seen_words(word text primary key); -- words read in pictures, for near matches
    create table if not exists expected(path text primary key, tags text, at real); -- tags for a file an app is about to save
    create table if not exists smart_names(file integer primary key references files(id) on delete cascade, at real); -- saved under a stand-in name: gets a real one once its picture is looked at
    """)
    if "smart" not in [c[1] for c in db.execute("pragma table_info(expected)")]:
        db.execute("alter table expected add column smart integer default 0")  # saved under a stand-in name (smart names)
    if "every" not in [c[1] for c in db.execute("pragma table_info(rules)")]:
        db.execute("alter table rules add column every integer default 0")
    cols = [c[1] for c in db.execute("pragma table_info(files)")]
    if "binned" not in cols:
        # A file in the recycle bin sits in BIN (so no app opens it by mistake); origin is where it was.
        db.execute("alter table files add column binned real")
        db.execute("alter table files add column origin text")
    if "source" not in [c[1] for c in db.execute("pragma table_info(tags)")]:
        db.execute("alter table tags add column source text default ''")  # '', 'smart', 'folder' or 'app:<name>'
    if "hash" not in [c[1] for c in db.execute("pragma table_info(files)")]:
        db.execute("alter table files add column hash text")  # what is in it, for finding copies: "mtime:size:sha1"
    if "seen" not in [c[1] for c in db.execute("pragma table_info(tags)")]:
        db.execute("alter table tags add column seen text default ''")  # a thing pictures show ("cat") that gives this tag
    if "hidden" not in [c[1] for c in db.execute("pragma table_info(files)")]:
        db.execute("alter table files add column hidden integer default 0")  # hidden in Files Plus (the Hidden view shows them)
    if "browsed" not in [c[1] for c in db.execute("pragma table_info(files)")]:
        db.execute("alter table files add column browsed integer default 0")  # added by looking in a folder Files Plus doesn't read
    late = [r[0] for r in db.execute("select id from files where binned is null and path like '%/.%' and id not in "
                                     "(select file from file_tags ft join tags t on t.id=ft.tag where t.source='dots')")]
    tag_dotted(db, late)  # dot files found before the .hidden tag existed
    if not db.execute("select 1 from words_config where k='secure-delete' and v=1").fetchone():
        # Otherwise a deleted file's name stays in the search index, only marked as gone, until it's tidied
        db.execute("insert into words(words, rank) values('secure-delete', 1)")
    if not setting(db, "dotsPut"):  # once: files in the recycle bin had got that tag, as the bin itself is in a dot folder
        db.execute("""delete from file_tags where source='dots' and file in (select f.id from file_tags ft join files f on f.id=ft.file
                      where ft.source='dots' and case when f.binned is null then f.path else f.origin end not like '%/.%')""")
        set_setting(db, "dotsPut", True)
    if "made_by" not in [c[1] for c in db.execute("pragma table_info(links)")]:
        db.execute("alter table links add column made_by text default ''")
    if not db.execute("select 1 from tags limit 1").fetchone():
        seed(db)
    elif not setting(db, "textTag"):
        add_text_tag(db)
    if not setting(db, "downloadsTag"):
        add_downloads_tag(db)
    return db


def seed(db):
    """The default tags and one rule for each top tag."""
    now = time.time()
    for pos, (top, color, subs) in enumerate(DEFAULT_TAGS):
        exts = TEXT_EXTS if top == "Text" else " ".join(e for _, es in subs for e in es.split())
        tid = db.execute("insert into tags(name, color, exts, pos) values(?,?,?,?)", (top, color, "", pos)).lastrowid
        for spos, (sub, sexts) in enumerate(subs):
            db.execute("insert into tags(name, color, parent, exts, pos) values(?,?,?,?,?)", (sub, color, tid, sexts, spos))
        name = {"Images": "Pictures get “Images”", "Code": "Code by language", "Documents": "Documents",
                "Audio": "Audio", "Video": "Video", "Applications": "Applications", "Text": "Anything made of words gets “Text”"}[top]
        db.execute("insert into rules(name, tag, exts, kinds, made, pos) values(?,?,?,?,?,?)", (name, tid, exts, 1, now, pos))
    shots = db.execute("select id from tags where name='Screenshots'").fetchone()[0]
    db.execute("insert into rules(name, tag, exts, words, kinds, every, made, pos) values(?,?,?,?,?,?,?,?)",
               ("Screenshots", shots, "png jpg jpeg webp", "screenshot", 0, 1, now, 9))
    set_setting(db, "textTag", True)


def add_downloads_tag(db):
    """A "Downloads" tag for everything in the Downloads folder, now and later (a rule for that
    folder), so what was just downloaded is one click away. Done once, for new indexes and old ones;
    a top tag of that name made by hand is used as it is. The files there now get it straight away
    (inserted directly: apply_rules given only this rule would take every other rule's tags away)."""
    folder = os.path.abspath(xdg_dir("DOWNLOAD") or os.path.join(HOME, "Downloads")).rstrip("/")
    db.execute("begin immediate")
    try:
        if folder != HOME and not db.execute("select 1 from rules where folder=?", (folder,)).fetchone():
            row = db.execute("select id from tags where name='Downloads' and parent is null").fetchone()
            if row:
                tid = row[0]
            else:
                pos = db.execute("select coalesce(max(pos), 0) + 1 from tags where parent is null").fetchone()[0]
                tid = db.execute("insert into tags(name, color, exts, pos, source) values(?,?,?,?,?)",
                                 ("Downloads", "#8ec5ff", "", pos, "folder")).lastrowid
            rpos = db.execute("select coalesce(max(pos), 0) + 1 from rules").fetchone()[0]
            db.execute("insert into rules(name, tag, folder, kinds, made, pos) values(?,?,?,0,?,?)",
                       ("Files in " + tilde(folder), tid, folder, time.time(), rpos))
            db.execute("insert or ignore into file_tags(file, tag, source) select id, ?, 'rule' from files "
                       "where binned is null and substr(path, 1, ?) = ?", (tid, len(folder) + 1, folder + "/"))
        set_setting(db, "downloadsTag", True)
        db.execute("commit")
    except Exception:
        db.execute("rollback")
        raise


def add_text_tag(db):
    """The "Text" tag for indexes made before it was one of the default tags: the tag, the tags in it,
    its rule, and the files that have it now. Done once; a top tag of that name made by hand is
    left as it is."""
    if db.execute("select 1 from tags where name='Text' and parent is null").fetchone():
        set_setting(db, "textTag", True)
        return
    top, color, subs = DEFAULT_TAGS[-1]
    exts = TEXT_EXTS
    now = time.time()
    db.execute("begin immediate")
    try:
        pos = db.execute("select coalesce(max(pos), 0) + 1 from tags where parent is null").fetchone()[0]
        tid = db.execute("insert into tags(name, color, exts, pos) values(?,?,?,?)", (top, color, "", pos)).lastrowid
        kids = []
        for spos, (sub, sexts) in enumerate(subs):
            kids.append((db.execute("insert into tags(name, color, parent, exts, pos) values(?,?,?,?,?)", (sub, color, tid, sexts, spos)).lastrowid,
                         sexts.split()))
        rpos = db.execute("select coalesce(max(pos), 0) + 1 from rules").fetchone()[0]
        db.execute("insert into rules(name, tag, exts, kinds, made, pos) values(?,?,?,?,?,?)", ("Anything made of words gets “Text”", tid, exts, 1, now, rpos))
        for tag, es in [(tid, exts.split())] + kids:
            if es:
                marks = ",".join("?" * len(es))
                db.execute(f"insert or ignore into file_tags(file, tag, source) select id, ?, 'rule' from files where binned is null and ext in ({marks})",
                           [tag] + es)
        # the old name of Documents › Plain text, if it was never changed
        db.execute("""update tags set name='Plain text' where name='Text' and exts='txt log'
                      and parent=(select id from tags where name='Documents' and parent is null)""")
        db.execute("update files set kind='document' where ext='nt' and kind='other'")
        db.execute("update files set state=0 where kind='other' or ext='nt'")  # read again: their words, and whether they are text
        set_setting(db, "textTag", True)
        db.execute("commit")
    except Exception:
        db.execute("rollback")
        raise


def setting(db, key):
    row = db.execute("select value from settings where key=?", (key,)).fetchone()
    return json.loads(row[0]) if row else DEFAULTS.get(key)


def set_setting(db, key, value):
    db.execute("insert into settings(key, value) values(?,?) on conflict(key) do update set value=excluded.value", (key, json.dumps(value)))


def folders(db):
    found = folders_chosen(db)
    return found + [d for d in drives(db) if d not in found]


def folders_chosen(db):
    apps = [f for f in setting(db, "appFolders") or [] if os.path.isdir(f)]  # app folders in the home folder (find_app_folders)
    chosen = setting(db, "folders")
    if chosen is not None:
        return [f for f in chosen if os.path.isdir(f)] + [f for f in apps if f not in chosen]
    found = []
    for name in ["DESKTOP", "DOCUMENTS", "DOWNLOAD", "MUSIC", "PICTURES", "VIDEOS", "PUBLICSHARE", "TEMPLATES"]:
        path = xdg_dir(name)
        if path and path != HOME and os.path.isdir(path) and path not in found:
            found.append(path)
    for extra in ["Projects", "projects", "Code", "code", "src"]:
        path = os.path.join(HOME, extra)
        if os.path.isdir(path) and path not in found:
            found.append(path)
    return found + [f for f in apps if f not in found]


def xdg_dir(name):
    try:
        out = subprocess.run(["xdg-user-dir", name], capture_output=True, text=True, timeout=2).stdout.strip()
        return out or None
    except Exception:
        defaults = {"DESKTOP": "Desktop", "DOCUMENTS": "Documents", "DOWNLOAD": "Downloads", "MUSIC": "Music",
                    "PICTURES": "Pictures", "VIDEOS": "Videos", "PUBLICSHARE": "Public", "TEMPLATES": "Templates"}
        return os.path.join(HOME, defaults[name])


def ext_of(name):
    lower = name.lower()
    if lower.endswith(".tar.gz") or lower.endswith(".tar.xz"):
        return lower.rsplit(".", 1)[1]
    return lower.rsplit(".", 1)[1] if "." in lower.lstrip(".") else ""


def wanted(name):
    return not name.startswith(".") and not name.endswith(SKIP_ENDS)


# ------------------------------------------------------------------------------------------ rules

def load_rules(db):
    rules = []
    kids = {}
    for t in db.execute("select id, parent, exts from tags where parent is not null"):
        kids.setdefault(t["parent"], []).append((t["id"], set(t["exts"].split())))
    for r in db.execute("select * from rules where enabled=1"):
        rules.append({"id": r["id"], "tag": r["tag"], "exts": set(r["exts"].split()),
                      "words": [w.lower() for w in r["words"].split() if w],
                      "folder": os.path.expanduser(r["folder"]) if r["folder"] else "", "kinds": r["kinds"], "every": r["every"],
                      "kids": kids.get(r["tag"], [])})
    return rules


def rule_matches(rule, path, name, ext):
    checks = []
    if rule["exts"]:
        checks.append(ext in rule["exts"])
    if rule["words"]:
        checks.append(any(w in name.lower() for w in rule["words"]))
    hit = (all(checks) if rule.get("every") else any(checks)) if checks else True
    if rule["folder"] and not path.startswith(rule["folder"].rstrip("/") + "/"):
        return False
    return hit


def tags_from_rules(rules, path, name, ext):
    tags = set()
    for rule in rules:
        if rule_matches(rule, path, name, ext):
            tags.add(rule["tag"])
            if rule["kinds"]:
                tags.update(kid for kid, exts in rule["kids"] if ext and ext in exts)
    return tags


def apply_rules(db, file_ids=None, rules=None):
    """Gives files the tags their rules call for, and takes away rule tags no rule calls for now."""
    rules = rules if rules is not None else load_rules(db)
    query = "select id, path, name, ext from files where binned is null"
    rows = db.execute(query).fetchall() if file_ids is None else \
        [r for i in file_ids for r in db.execute(query + " and id=?", (i,)).fetchall()]
    blocked = {(b[0], b[1]) for b in db.execute("select file, tag from blocked")}
    on_drives = [(m.rstrip("/") + "/", t) for m in sorted(PRESENT) if (t := drive_tag_for(db, m))]
    db.execute("begin immediate")
    try:
        for row in rows:
            for top, t in on_drives:
                if row["path"].startswith(top) and (row["id"], t) not in blocked:
                    db.execute("insert or ignore into file_tags(file, tag, source) values(?,?, 'drive')", (row["id"], t))
            want = tags_from_rules(rules, row["path"], row["name"], row["ext"])
            have = {t[0]: t[1] for t in db.execute("select tag, source from file_tags where file=?", (row["id"],))}
            for tag in want:
                if tag not in have and (row["id"], tag) not in blocked:
                    db.execute("insert or ignore into file_tags(file, tag, source) values(?,?, 'rule')", (row["id"], tag))
            for tag, source in have.items():
                if source == "rule" and tag not in want:
                    db.execute("delete from file_tags where file=? and tag=?", (row["id"], tag))
        db.execute("commit")
    except Exception:
        db.execute("rollback")
        raise


# ------------------------------------------------------------------------------------ the indexer

def upsert(db, path, st=None, browsed=False):
    """Adds or refreshes one file. Returns its id, and whether its content needs reading again."""
    try:
        st = st or os.stat(path)
    except OSError:
        return None, False
    name = os.path.basename(path)
    row = db.execute("select id, size, mtime from files where path=?", (path,)).fetchone()
    if row:
        if row["size"] == st.st_size and abs(row["mtime"] - st.st_mtime) < 0.001:
            return row["id"], False
        db.execute("update files set size=?, mtime=?, state=0 where id=?", (st.st_size, st.st_mtime, row["id"]))
        take_expected(db, path, row["id"])
        return row["id"], True
    ext = ext_of(name)
    fid = db.execute("insert into files(path, name, ext, size, mtime, kind, added, last, hidden, browsed) values(?,?,?,?,?,?,?,?,?,?)",
                     (path, name, ext, st.st_size, st.st_mtime, EXT_KIND.get(ext, "other"), time.time(), None,
                      1 if dotted(path) else 0, 1 if browsed else 0)).lastrowid
    if dotted(path):
        tag_dotted(db, [fid])
    db.execute("insert into words(rowid, name, body) values(?,?,?)", (fid, spaced(name), ""))
    take_expected(db, path, fid)
    return fid, True


def take_expected(db, path, fid):
    """Tags picked in the save box of Files Plus, given once the app has written the file."""
    row = db.execute("select tags, smart from expected where path=? and at>?", (path, time.time() - 86400)).fetchone()
    if not row:
        return
    for tag in json.loads(row[0]):
        db.execute("insert or ignore into file_tags(file, tag, source) values(?,?, 'you')", (fid, tag))
    if row[1]:
        db.execute("insert or replace into smart_names(file, at) values(?,?)", (fid, time.time()))
    db.execute("delete from expected where path=?", (path,))


def stand_in(name):
    """A name kept apart from the one taken: "image.png" → "image-k3f9.png" (smart names)."""
    stem, ext = os.path.splitext(name)
    return f"{stem}-{secrets.token_hex(2)}{ext}"


def smart_target(path, looks):
    """Where a picture named after what it shows goes: the same folder, "cat sofa.png" (or "cat sofa 2.png")."""
    words = []
    for w in looks:
        for part in w.split():
            if part not in words:
                words.append(part)
    base = " ".join(words[:3]).strip()
    if not base:
        return ""
    folder, ext = os.path.dirname(path), os.path.splitext(path)[1].lower()
    new, n = os.path.join(folder, base + ext), 2
    while os.path.lexists(new):
        new, n = os.path.join(folder, f"{base} {n}{ext}"), n + 1
    return new


def spaced(name):
    """A name with its parts apart, so 'road-trip_2026.png' is found by 'trip'."""
    return name + " " + re.sub(r"[-_.@()\[\]]+|(?<=[a-z])(?=[A-Z])", " ", name)


def at_or_in(db, path, binned=False):
    """The file at path, or every file in it when it's a folder. (A range on the path's index, not "like",
    where the _ of "my_mods" also means any letter: "my-mods" isn't in it.)"""
    inside = path.rstrip("/") + "/"
    return db.execute(f"select id, path from files where binned is {'not ' if binned else ''}null and (path=? or path >= ? and path < ?)",
                      (path, inside, inside[:-1] + "0")).fetchall()


def forget(db, path):
    """A file or a whole folder went away. A tag the smart engine made that's left with no files
    goes too (with its rule): what it was about isn't here any more."""
    rows = at_or_in(db, path)
    had = set()
    for r in rows:
        had.update(t[0] for t in db.execute("select tag from file_tags where file=?", (r["id"],)))
        db.execute("delete from words where rowid=?", (r["id"],))
        db.execute("delete from files where id=?", (r["id"],))
        drop_thumb(r["id"])
    for tid in had:
        if db.execute("""select 1 from tags t where t.id=? and t.smart=1 and not exists(select 1 from file_tags where tag=t.id)
                         and not exists(select 1 from tags k where k.parent=t.id)""", (tid,)).fetchone():
            db.execute("delete from rules where tag=?", (tid,))
            db.execute("delete from tags where id=?", (tid,))


def drop_thumb(fid):
    try:
        os.remove(os.path.join(THUMBS, f"{fid}.jpg"))
    except OSError:
        pass


def move(db, old, new):
    """A file or folder was renamed or moved inside the watched folders: keeps its tags and links."""
    rows = at_or_in(db, old)
    for r in rows:
        path = new + r["path"][len(old):]
        name = os.path.basename(path)
        db.execute("delete from files where path=? and id<>?", (path, r["id"]))
        db.execute("update files set path=?, name=?, ext=?, kind=? where id=?",
                   (path, name, ext_of(name), EXT_KIND.get(ext_of(name), "other"), r["id"]))
        db.execute("update words set name=? where rowid=?", (spaced(name), r["id"]))
    programs.moved(old, new)
    return [r["id"] for r in rows]


def walk(roots, progress=None):
    """Every file under the folders, with its details. One look per file: what it is (a plain file, not a
    link) comes with its details, which matters with hundreds of thousands of them on a slow drive.
    progress(found) is called every two seconds, so the app can show it's getting somewhere."""
    found, told = 0, time.monotonic()
    for root in roots:
        for top, dirs, names in os.walk(root):
            dirs[:] = [d for d in dirs if not d.startswith(".") and d not in SKIP_DIRS]
            for name in names:
                if wanted(name):
                    path = os.path.join(top, name)
                    try:
                        st = os.lstat(path)
                    except OSError:
                        continue
                    if S_ISREG(st.st_mode):
                        found += 1
                        yield path, st
            if progress and time.monotonic() - told > 2:
                told = time.monotonic()
                progress(found)


def scan(db, roots, progress=None):
    """Brings the list in line with what is on disk. A file that vanished while another with the same
    name and size appeared is taken to have moved, and keeps its tags and links."""
    on_disk = dict(walk(roots, progress))
    known = {r["path"]: r for r in db.execute("select id, path, name, size, mtime, browsed from files where binned is null")}
    inside = tuple(r.rstrip("/") + "/" for r in roots)
    missing = {p: r for p, r in known.items() if (p not in on_disk or not p.startswith(inside)) and not (AWAY and p.startswith(AWAY))
               and not (r["browsed"] and p not in on_disk and os.path.exists(p))}
    moved_from = {(r["name"], r["size"]): p for p, r in missing.items()}
    changed = []
    db.execute("begin immediate")
    try:
        for path, st in on_disk.items():
            if path in known:
                row = known[path]
                if row["size"] != st.st_size or abs(row["mtime"] - st.st_mtime) > 0.001:
                    db.execute("update files set size=?, mtime=?, state=0 where id=?", (st.st_size, st.st_mtime, row["id"]))
                continue
            old = moved_from.pop((os.path.basename(path), st.st_size), None)
            if old:
                missing.pop(old, None)
                changed += move(db, old, path)
            else:
                fid, _ = upsert(db, path, st)
                if fid:
                    changed.append(fid)
        for path in missing:
            forget(db, path)
        db.execute("commit")
    except Exception:
        db.execute("rollback")
        raise
    if changed:
        apply_rules(db, changed)
    return len(on_disk)


# --------------------------------------------------------------------------------------- inotify

IN_OPEN, IN_CLOSE_WRITE, IN_MOVED_FROM, IN_MOVED_TO = 0x20, 0x08, 0x40, 0x80
IN_CREATE, IN_DELETE, IN_DELETE_SELF, IN_Q_OVERFLOW, IN_IGNORED, IN_ISDIR = 0x100, 0x200, 0x400, 0x4000, 0x8000, 0x40000000
MASK = IN_OPEN | IN_CLOSE_WRITE | IN_MOVED_FROM | IN_MOVED_TO | IN_CREATE | IN_DELETE | IN_DELETE_SELF


class Inotify:
    def __init__(self):
        self.libc = ctypes.CDLL(ctypes.util.find_library("c"), use_errno=True)
        self.fd = self.libc.inotify_init1(os.O_NONBLOCK | os.O_CLOEXEC)
        if self.fd < 0:
            raise OSError(ctypes.get_errno(), "inotify_init1")
        self.dirs = {}   # watch -> folder
        self.watches = {}

    def add(self, folder):
        wd = self.libc.inotify_add_watch(self.fd, folder.encode(), MASK)
        if wd >= 0:
            self.dirs[wd] = folder
            self.watches[folder] = wd

    def add_tree(self, root):
        self.add(root)
        for top, dirs, _ in os.walk(root):
            dirs[:] = [d for d in dirs if not d.startswith(".") and d not in SKIP_DIRS]
            for d in dirs:
                self.add(os.path.join(top, d))

    def drop(self, folder):
        for path in [p for p in self.watches if p == folder or p.startswith(folder.rstrip("/") + "/")]:
            wd = self.watches.pop(path)
            self.dirs.pop(wd, None)
            self.libc.inotify_rm_watch(self.fd, wd)

    def read(self):
        try:
            data = os.read(self.fd, 256 * 1024)
        except BlockingIOError:
            return
        i = 0
        while i + 16 <= len(data):
            wd, mask, cookie, size = struct.unpack_from("iIII", data, i)
            name = data[i + 16:i + 16 + size].split(b"\0", 1)[0].decode(errors="surrogateescape")
            i += 16 + size
            folder = self.dirs.get(wd)
            if mask & IN_IGNORED:
                self.dirs.pop(wd, None)
                continue
            yield mask, cookie, (os.path.join(folder, name) if folder and name else folder)


# ----------------------------------------------------------------------------- reading the inside

class Engine:
    """Reads what is inside files, a little at a time, and makes the small pictures for the list."""

    def __init__(self, db, mine):
        self.db = db
        self.mine = mine  # paths this process itself opened lately, so they don't count as uses

    def touch(self, path):
        self.mine[path] = time.time()

    def run(self, cmd, timeout=60, level=None):
        lvl = LEVELS[level if level is not None else 1]
        try:
            return subprocess.run(["nice", "-n", str(lvl["nice"])] + cmd, capture_output=True, timeout=timeout)
        except Exception:
            return None

    def read(self, row, level):
        path, ext, kind = row["path"], row["ext"], row["kind"]
        if not os.path.exists(path):
            # Its drive was just unplugged (before the engine saw it go): left to read when it's back.
            # Anything else that's gone: the scan takes it away; what was kept about it stays meanwhile
            # (reading it would have kept nothing: before 2026-12-28, 84,000 files on a flash drive
            # lost their words that way, read while it was out)
            drive = next((d for d in setting(self.db, "drives") or [] if path.startswith(d.rstrip("/") + "/")), None)
            if not drive or is_drive(drive):
                self.db.execute("update files set state=1 where id=?", (row["id"],))
            return
        self.touch(path)
        text, seen, meta, thumb = "", None, {}, None
        doing = setting(self.db, "text")
        try:
            if doing and (ext in TEXTY) and row["size"] < 4_000_000:
                with open(path, "rb") as f:
                    raw = f.read(TEXT_MAX)
                if b"\0" not in raw[:2000]:
                    text = raw.decode("utf-8", errors="replace")
                    meta["lines"] = text.count("\n") + 1 if row["size"] < TEXT_MAX else None
            elif doing and ext == "pdf":
                out = self.run(["pdftotext", "-l", "40", "-enc", "UTF-8", path, "-"], level=level)
                text = out.stdout.decode(errors="replace")[:TEXT_MAX] if out else ""
                info = self.run(["pdfinfo", path], timeout=10, level=level)
                m = re.search(rb"Pages:\s+(\d+)", info.stdout if info else b"")
                if m:
                    meta["pages"] = int(m.group(1))
                thumb = self.thumb_pdf(row, level)
            elif doing and ext in OFFICE:
                text = office_text(path)[:TEXT_MAX]
            elif doing and ext == "nt":
                text = note_text(path)[:TEXT_MAX]
            elif kind == "other" and row["size"] < 2_000_000:
                # words without a known ending (README, .nfo, ...): whether Files Plus can show it, kept
                # now so looking later doesn't open the file again and count as an app using it
                meta["plain"] = looks_like_text(path)
                if meta["plain"] and doing:
                    with open(path, "rb") as f:
                        text = f.read(TEXT_MAX).decode("utf-8", errors="replace")
            elif kind == "image":
                meta.update(self.probe(path, level))
                meta.pop("tags", None)
                thumb = self.thumb(row, level)
                tiny = meta.get("w") and max(meta["w"], meta.get("h") or 0) < 100  # icons and game textures: too small for words
                if not tiny and LEVELS[level]["ocr"] and setting(self.db, "ocr") and ocr_ready() and row["size"] < 25_000_000 and ext not in ("svg", "gif", "ico"):
                    words = self.read_picture(path, level)
                    if words:
                        text = " ".join(words)
                        seen = "Words in it: " + shorten(text, 140)
                        self.db.executemany("insert or ignore into seen_words(word) values(?)", [(w.lower(),) for w in words if len(w) >= 3])
                looks = self.look(row, path, level)
                if looks:
                    meta["looks"] = looks
                    text = (text + "\n" if text else "") + "looks like " + " ".join(looks)
                    seen = "Looks like " + ", ".join(looks[:3]) + (" · " + seen if seen else "")
            elif kind in ("video", "audio"):
                meta.update(self.probe(path, level))
                if kind == "video":
                    thumb = self.thumb(row, level, at=min(5, (meta.get("duration") or 10) / 3))
                tags = meta.pop("tags", {})
                text = " ".join(str(v) for v in tags.values())
                if tags.get("title") or tags.get("artist"):
                    seen = " · ".join(str(tags[k]) for k in ("title", "artist", "album") if tags.get(k))
        except Exception as e:
            meta["error"] = str(e)[:200]
        self.db.execute("begin immediate")
        try:
            self.db.execute("update files set state=1, seen=?, meta=?, thumb=? where id=?",
                            (seen, json.dumps(meta), thumb, row["id"]))
            self.db.execute("update words set body=? where rowid=?", (text, row["id"]))
            self.db.execute("commit")
        except Exception:
            self.db.execute("rollback")
        if kind == "image":
            self.smart_name(row["id"], path, meta.get("looks") or [])

    def smart_name(self, fid, path, looks):
        """A picture saved under a stand-in name (smart names: "image-k3f9.png", because image.png was
        taken) is named after what it shows: "cat sofa.png", "anime drawing 2.png"."""
        if not self.db.execute("select 1 from smart_names where file=?", (fid,)).fetchone():
            return
        if not looks:  # not sure enough for search words: for a name, its best guesses beat "image-k3f9"
            got = self.db.execute("select vec from looks where file=?", (fid,)).fetchone()
            if got and see.ready():
                import numpy as np
                looks = see.words_for(np.frombuffer(got[0], dtype=np.float32), most=2, floor=0.05)
        if not looks and self.db.execute("select 1 from looks where file=?", (fid,)).fetchone() is None and setting(self.db, "see") and see.ready():
            return  # not looked at yet: wait for it
        self.db.execute("delete from smart_names where file=?", (fid,))
        new = smart_target(path, looks)
        if not new or not os.path.exists(path):
            return
        try:
            os.rename(path, new)
        except OSError:
            return
        self.db.execute("begin immediate")
        try:
            move(self.db, path, new)
            self.db.execute("commit")
        except Exception:
            self.db.execute("rollback")
            return
        apply_rules(self.db, [fid])

    def look(self, row, path, level):
        """What the picture shows: kept as numbers for search, and as a few words. Pictures with a tag
        that goes with one of those things (made from a suggestion) get it."""
        if not setting(self.db, "see") or row["size"] > 60_000_000 or row["ext"] in ("svg", "ico") or not see.ready():
            return []
        try:
            with SEE_LOCK:  # loaded once, by one reader; after that several can use it at once
                see._vision()
            vec = see.look(path, LEVELS[level]["nice"])
        except Exception:
            return []
        if vec is None:
            return []
        self.db.execute("insert or replace into looks(file, vec) values(?,?)", (row["id"], vec.tobytes()))
        words = see.words_for(vec)
        for t in self.db.execute("select id, seen from tags where seen<>''").fetchall():
            if t["seen"] in words:
                self.db.execute("insert or ignore into file_tags(file, tag, source) values(?,?, 'smart')", (row["id"], t["id"]))
        return words

    def read_picture(self, path, level):
        """The words in a picture. The more sensitive the setting, the more ways it tries: bigger and
        grey, sparse text, light-on-dark, high contrast, turned. Keeps words read with enough confidence."""
        how = SENSITIVITY[max(0, min(4, int(setting(self.db, "reading") or 0)))]
        big = "scale='if(lt(iw,ih),max(1400,iw),-2)':'if(lt(iw,ih),-2,max(1400,ih))':flags=lanczos,format=gray"
        tries = [("plain", None)]
        if how["passes"] >= 1:
            tries.append(("big", big))
        if how["passes"] >= 2:
            tries += [("dark", big + ",negate"), ("hard", big + ",eq=contrast=2.2:brightness=0.05")]
        if how["passes"] >= 3:
            tries += [("right", "transpose=1," + big), ("left", "transpose=2," + big), ("upside", "hflip,vflip," + big)]
        found = {}
        with tempfile.TemporaryDirectory(prefix="awl-read-") as tmp:
            for name, look in tries:
                src = path
                if look:
                    src = os.path.join(tmp, name + ".png")
                    made = self.run(["ffmpeg", "-v", "error", "-y", "-i", path, "-frames:v", "1", "-vf", look, src], timeout=30, level=level)
                    if not made or not os.path.exists(src):
                        continue
                for psm in (["3", "11"] if how["passes"] >= 1 else ["3"]):
                    out = self.run(["tesseract", src, "-", "-l", "eng", "--psm", psm, "tsv"], timeout=60, level=level)
                    for line in (out.stdout.decode(errors="replace").splitlines()[1:] if out else []):
                        cells = line.split("\t")
                        if len(cells) < 12:
                            continue
                        word, conf = cells[11].strip().strip(".,:;!?\"'()[]"), float(cells[10] or -1)
                        if conf >= how["conf"] and re.fullmatch(r"[^\W\d_]+(['’-][^\W\d_]+)*", word) and (len(word) >= 3 or (len(word) == 2 and conf >= 80)):
                            key = word.lower()
                            if key not in found or conf > found[key][1]:
                                found[key] = (word, conf)
        return [w for w, _ in found.values()]

    def probe(self, path, level):
        out = self.run(["ffprobe", "-v", "quiet", "-print_format", "json", "-show_format", "-show_streams", path], timeout=20, level=level)
        try:
            info = json.loads(out.stdout)
        except Exception:
            return {}
        meta = {}
        for s in info.get("streams", []):
            if s.get("codec_type") == "video" and s.get("width") and "w" not in meta:
                meta["w"], meta["h"] = s["width"], s["height"]
        d = info.get("format", {}).get("duration")
        if d and float(d) > 0.2:
            meta["duration"] = float(d)
        tags = {k.lower(): v for k, v in (info.get("format", {}).get("tags") or {}).items()}
        meta["tags"] = {k: tags[k] for k in ("title", "artist", "album") if k in tags}
        return meta

    def thumb(self, row, level, at=None):
        os.makedirs(THUMBS, exist_ok=True)
        out = os.path.join(THUMBS, f"{row['id']}.jpg")
        cmd = ["ffmpeg", "-v", "quiet", "-y"] + (["-ss", str(at)] if at else []) + \
              ["-i", row["path"], "-frames:v", "1", "-vf", "scale='min(480,iw)':-2", "-q:v", "4", out]
        self.run(cmd, timeout=40, level=level)
        return out if os.path.exists(out) else None

    def thumb_pdf(self, row, level):
        os.makedirs(THUMBS, exist_ok=True)
        base = os.path.join(THUMBS, f"{row['id']}")
        self.run(["pdftoppm", "-jpeg", "-r", "40", "-f", "1", "-l", "1", "-singlefile", row["path"], base], timeout=30, level=level)
        return base + ".jpg" if os.path.exists(base + ".jpg") else None


def note_text(path):
    """The words in a note from Notes (.nt): its text, and what its voice memos say."""
    try:
        with zipfile.ZipFile(path) as z:
            note = json.loads(z.read("note.json").decode("utf-8", errors="replace"))
    except Exception:
        return ""
    out = []
    for b in note.get("blocks", []):
        if b.get("type") == "text":
            out.append(b.get("text", ""))
        elif b.get("type") == "voice" and b.get("transcript"):
            out.append(b["transcript"])
    return "\n".join(out)


def office_text(path):
    """The words of a Word, OpenDocument, spreadsheet, slides or ePub file, from the XML inside it."""
    parts = []
    with zipfile.ZipFile(path) as z:
        names = z.namelist()
        pick = [n for n in names if n in ("word/document.xml", "content.xml", "xl/sharedStrings.xml")
                or re.match(r"ppt/slides/slide\d+\.xml$", n) or (n.endswith((".xhtml", ".html")) and "META" not in n)]
        pick.sort(key=lambda n: [int(x) if x.isdigit() else x for x in re.split(r"(\d+)", n)])
        for n in pick[:200]:
            xml = z.read(n).decode("utf-8", errors="replace")
            xml = re.sub(r"</(w:p|text:p|text:h|a:p|p|h\d|li|si)>", "\n", xml)
            xml = re.sub(r"<(w:tab|text:tab)/>", "\t", xml)
            parts.append(re.sub(r"<[^>]+>", "", xml))
            if sum(map(len, parts)) > TEXT_MAX:
                break
    text = "\n".join(parts)
    for a, b in (("&amp;", "&"), ("&lt;", "<"), ("&gt;", ">"), ("&quot;", '"'), ("&apos;", "'")):
        text = text.replace(a, b)
    return re.sub(r"\n{3,}", "\n\n", text).strip()


def ocr_ready():
    """Reading words in pictures needs tesseract and its English data (the tesseract-data-eng package)."""
    prefix = os.environ.get("TESSDATA_PREFIX") or "/usr/share/tessdata"
    return bool(subprocess.run(["which", "tesseract"], capture_output=True).returncode == 0
                and os.path.exists(os.path.join(prefix, "eng.traineddata")))


def clean_ocr(text):
    """Keeps lines that look like words, not the noise tesseract reads into photos."""
    keep = []
    for line in text.splitlines():
        words = re.findall(r"[A-Za-zÀ-ÿ]{3,}", line)
        if len(words) >= 1 and sum(map(len, words)) >= 0.5 * len(line.strip() or "x"):
            keep.append(line.strip())
    return "\n".join(keep)


def shorten(text, n):
    text = " ".join(text.split())
    return text if len(text) <= n else text[:n - 1].rsplit(" ", 1)[0] + "…"


# ------------------------------------------------------------------------------------ suggestions

# Things pictures show (see.py's THINGS) that belong together, so tags for them are suggested as one
# tag group ("Landscapes" with Oceans and Deserts inside) instead of one top tag each.
FAMILIES = {
    "Animals": "cat kitten dog puppy bird fish horse cow sheep rabbit hamster turtle snake lizard insect butterfly spider",
    "People": "person|man|woman|child|baby|group of people|crowd|selfie|portrait|face|family",
    "Events": "wedding party concert christmas birthday holiday",
    "Vehicles": "car truck bus motorcycle bicycle train airplane boat ship",
    "Towns and cities": "road|street|traffic|parking lot|city|town|village|airport|hotel",
    "Buildings": "house building skyscraper bridge church castle temple",
    "Rooms": "room|bedroom|kitchen|bathroom|living room|office|classroom",
    "Landscapes": "beach sea ocean lake river waterfall mountain hill forest field desert snow park",
    "Plants": "tree flower garden",
    "Sky": "sky|sunset|sunrise|night sky|stars|moon|clouds|rain",
    "Space": "planet earth space",
    "Food and drink": "food pizza burger cake bread fruit vegetables salad rice pasta coffee tea drink meal restaurant",
    "Devices": "phone laptop computer keyboard screen television camera headphones watch",
    "Reading": "book newspaper magazine",
    "Paperwork": "document text page receipt invoice form letter handwriting signature",
    "Charts and maps": "table chart graph diagram map",
    "On screen": "screenshot|website|app|code|terminal|video game",
    "Art": "meme cartoon anime comic drawing painting sketch illustration logo icon poster sign",
    "Clothes": "shoes clothes dress shirt bag jewelry glasses hat",
    "Sports": "football soccer basketball tennis gym running swimming",
    "Toys": "robot toy doll",
    "Furniture": "furniture chair bed sofa lamp window door",
    "Fire and water": "fire smoke water ice",
}
FAMILY_OF = {w.strip(): fam for fam, words in FAMILIES.items() for w in (words.split("|") if "|" in words else words.split())}
# Folders too ordinary to name a tag group after ("Downloads" says nothing about what slabs and stairs are)
PLAIN_FOLDERS = {"downloads", "desktop", "documents", "pictures", "videos", "music", "home", "files", "images", "src", "assets",
                 "tmp", "temp", "new folder", "untitled folder", "misc", "stuff", "other", "old", "data"}


def joined(names):
    names = [f"“{n}”" for n in names]
    return names[0] if len(names) == 1 else ", ".join(names[:-1]) + " and " + names[-1]


def top_tag(db, name):
    """The top tag with this name, if there is one."""
    row = db.execute("select id from tags where parent is null and name=? collate nocase", (name,)).fetchone()
    return row[0] if row else None


def suggest_group(db, key, group, members, why, now, itself=None):
    """One suggestion for a tag group: members are tags there already ({"tag", "name"}) and tags only
    suggested so far ({"suggestion", "name", ...their data}). Those suggestions are folded into it, so
    the sidebar gets one tag with the rest inside, not a row each. itself: the suggestion for the thing
    the group is named after ("sky" for Sky), which the group tag then gives. Nothing if turned down before."""
    names = [m["name"] for m in members]
    parent = top_tag(db, group)
    if parent:  # into a group there already: asked once for these tags, so later ones can still come up
        key += ":" + ",".join(sorted(n.lower() for n in names))
    old = db.execute("select state from suggestions where key=?", (key,)).fetchone()
    if old and old[0] != "open":
        return
    body = (f"Put {joined(names)} inside “{group}”?" if parent else
            f"Make a “{group}” tag group with {joined(names)} inside, so they take one row in the sidebar?")
    data = json.dumps({"group": group, "members": members} | ({"itself": itself} if itself else {}))
    if old:
        db.execute("update suggestions set title=?, body=?, data=? where key=?", (why, body, data, key))
    else:
        db.execute("insert into suggestions(kind, key, title, body, data, made) values('tag',?,?,?,?,?)", (key, why, body, data, now))
    for m in members + ([itself] if itself else []):
        if m.get("suggestion"):
            db.execute("update suggestions set state='merged' where id=? and state='open'", (m["suggestion"],))


def suggest_groups(db, now):
    """Tags that belong together, made or only suggested, put forward as tag groups: things pictures
    show by FAMILIES, and name words whose files mostly sit in one folder (slab, stairs, planks: all
    in textures/block)."""
    open_tags = [(s["id"], json.loads(s["data"])) for s in db.execute("select id, data from suggestions where kind='tag' and state in ('open', 'merged')")]
    # Things pictures show
    families = {}
    for t in db.execute("select id, name, seen, parent from tags where seen<>''"):
        fam = FAMILY_OF.get(t["seen"])
        if fam:
            families.setdefault(fam, {"tags": [], "kids": 0})
            if t["parent"] is None:
                families[fam]["tags"].append({"tag": t["id"], "name": t["name"]})
    for sid, d in open_tags:
        fam = FAMILY_OF.get(d.get("seen", ""))
        if fam and not d.get("group"):
            families.setdefault(fam, {"tags": [], "kids": 0})["tags"].append(dict(d, suggestion=sid))
    for fam, f in families.items():
        top = top_tag(db, fam)
        itself = next((m for m in f["tags"] if m.get("suggestion") and m.get("seen") == fam.lower() and not top), None)
        members = [m for m in f["tags"] if not (top and m.get("tag") == top) and m is not itself]
        if len(members) >= 2 or (members and (top or itself)):
            why = (f"{joined([m['name'] for m in members])} {'both' if len(members) == 2 else 'all'} fit under “{fam}”." if len(members) > 1 else
                   f"“{members[0]['name']}” fits under " + (f"your “{fam}” tag." if top else f"“{fam}”."))
            suggest_group(db, f"taggroup:seen:{fam}", fam, members, why, now, itself)
    # Name words, by the folder most of their files sit in
    words = [{"tag": r["tag"], "name": r["name"], "word": r["words"]} for r in db.execute(
        "select r.tag, t.name, r.words from rules r join tags t on t.id=r.tag where t.parent is null and t.smart=1 and r.words<>'' and r.words not like '% %'")]
    words += [dict(d, suggestion=sid) for sid, d in open_tags if d.get("word") and not d.get("group")]
    homes = {}
    for m in words:
        w = re.sub(r"[^a-z]", "", m["word"].lower())
        if len(w) < 3:
            continue
        folders = {}
        rows = db.execute("select path from files where binned is null and name like ? limit 3000", ("%" + w + "%",)).fetchall()
        for r in rows:
            folder = os.path.dirname(r["path"])
            folders[folder] = folders.get(folder, 0) + 1
        if not rows:
            continue
        folder, n = max(folders.items(), key=lambda x: x[1])
        if n >= 6 and n >= 0.6 * len(rows):
            homes.setdefault(folder, []).append(m)
    for folder, members in homes.items():
        base = os.path.basename(folder).replace("-", " ").replace("_", " ").strip()
        if len(members) < 2 or folder == HOME or len(base) < 3 or base.lower() in PLAIN_FOLDERS:
            continue
        group = base[0].upper() + base[1:]
        if any(m["name"].lower() == group.lower() for m in members):
            continue
        why = f"Files with {joined([m['word'] for m in members])} in their names mostly sit in one folder ({tilde(folder)})."
        suggest_group(db, f"taggroup:folder:{folder}", group, members, why, now)
    # A tag folded into a group that no longer has it (its files moved, say) comes up on its own again
    kept = {m.get("suggestion") for d in (json.loads(r[0]) for r in db.execute("select data from suggestions where kind='tag' and state='open'"))
            if d.get("group") for m in d["members"] + ([d["itself"]] if d.get("itself") else [])}
    for sid, d in open_tags:
        if sid not in kept and not d.get("group"):
            db.execute("update suggestions set state='open' where id=? and state='merged'", (sid,))


def suggest(db):
    """Finds files that look like they belong together and suggests links, groups and tags. Nothing
    is changed until the person says yes, except links between copies of one file, which are added
    as 'found' links that can be kept or removed."""
    if not setting(db, "suggest"):
        return
    now = time.time()
    # Copies and versions of one file: forest-bg.png, forest-bg.psd, forest-bg@2x.png
    stems = {}
    for r in db.execute("select id, name, path from files"):
        stem = re.sub(r"(@\dx|[-_ ](copy|final|v\d+|\d{1,2})|\s\(\d+\))$", "", r["name"].rsplit(".", 1)[0].lower())
        if len(stem) >= 4:
            stems.setdefault(stem, []).append(r)
    for stem, rows in stems.items():
        if 2 <= len(rows) <= 6:
            for i, a in enumerate(rows):
                for b in rows[i + 1:]:
                    x, y = sorted((a["id"], b["id"]))
                    why = "Same picture, other size" if "@" in a["name"] + b["name"] else \
                        "Same name, other kind" if ext_of(a["name"]) != ext_of(b["name"]) else "Looks like another version"
                    db.execute("insert or ignore into links(a, b, note, source, state) values(?,?,?, 'smart', 'pending')", (x, y, why))
    # Folders full of one kind of file, opened around the same time: a group
    for row in db.execute("""select substr(path, 1, length(path) - length(name) - 1) as folder, kind, count(*) as n
                             from files group by folder, kind having n >= 8"""):
        folder, kind, n = row["folder"], row["kind"], row["n"]
        if kind == "other" or folder in (HOME,) or os.path.basename(folder) in ("Downloads", "Desktop"):
            continue
        key = f"group:{folder}:{kind}"
        label = {"image": "pictures", "code": "code files", "document": "documents", "audio": "recordings",
                 "video": "videos", "app": "apps", "archive": "archives"}.get(kind, "files")
        name = os.path.basename(folder).replace("-", " ").replace("_", " ").strip().capitalize() or "Group"
        data = {"folder": folder, "kind": kind, "name": name}
        db.execute("insert or ignore into suggestions(kind, key, title, body, data, made) values('group',?,?,?,?,?)",
                   (key, f"{n} {label} sat in one folder", f"({tilde(folder)}). Link them as a group called “{name}”?", json.dumps(data), now))
    # Things many pictures show that no tag covers yet: a tag
    names = {t[0].lower() for t in db.execute("select name from tags")}
    shown = {}
    for r in db.execute("select id, meta from files where kind='image' and binned is null and meta like '%looks%'"):
        for w in (json.loads(r["meta"] or "{}").get("looks") or [])[:2]:
            shown[w] = shown.get(w, 0) + 1
    taken = {t[0] for t in db.execute("select seen from tags where seen<>''")}
    for w, n in sorted(shown.items(), key=lambda x: -x[1])[:10]:
        if n >= 5 and w not in taken and w not in names and w + "s" not in names and w not in ("text", "screenshot", "document"):
            tag = w.capitalize() if w.endswith("s") or " " in w or w in ("food", "text", "water", "ice", "fire", "smoke", "snow", "rain", "space", "furniture", "jewelry", "clothes") \
                else w.capitalize()[:-1] + "ies" if re.search(r"[^aeiou]y$", w) else w.capitalize() + ("es" if re.search(r"(ch|sh|x|s)$", w) else "s")
            what = w if w.endswith("s") or w in ("food", "water", "ice", "fire", "smoke", "snow", "rain", "space", "furniture", "jewelry", "clothes") \
                else ("an " if w[0] in "aeiou" else "a ") + w
            db.execute("insert or ignore into suggestions(kind, key, title, body, data, made) values('tag',?,?,?,?,?)",
                       (f"seen:{w}", f"{n} pictures look like {what}.", f"Make a “{tag}” tag for them, and for new ones?",
                        json.dumps({"seen": w, "name": tag}), now))
    # Words many file names share that no tag covers yet: a tag. Not in migration mode: with a whole
    # drive's worth arriving, every common word in them would come up, and counting them is slow.
    if setting(db, "migration"):
        suggest_groups(db, now)
        return
    counts = {}
    for r in db.execute("select name from files"):
        for w in set(re.findall(r"[a-z]{4,}", r["name"].lower().rsplit(".", 1)[0])):
            counts[w] = counts.get(w, 0) + 1
    common = {"copy", "final", "file", "untitled", "image", "screenshot", "with", "from", "this", "that", "test", "main", "index",
              "readme", "license", "init", "default", "config", "temp", "data", "save", "home"}
    for w, n in sorted(counts.items(), key=lambda x: -x[1])[:20]:
        if n >= 6 and w not in common and w not in names and w.rstrip("s") not in names and w + "s" not in names:
            key = f"tag:{w}"
            tag = w.capitalize()
            db.execute("insert or ignore into suggestions(kind, key, title, body, data, made) values('tag',?,?,?,?,?)",
                       (key, f"{n} files have “{w}” in their name.", f"Make a “{tag}” tag for them, and for new ones?",
                        json.dumps({"word": w, "name": tag}), now))
    suggest_groups(db, now)


def tilde(path):
    return "~" + path[len(HOME):] if path.startswith(HOME) else path


# ------------------------------------------------------------------------------- the watch daemon

def plugged():
    base = "/sys/class/power_supply"
    try:
        for name in os.listdir(base):
            with open(os.path.join(base, name, "type")) as f:
                if f.read().strip() == "Mains":
                    with open(os.path.join(base, name, "online")) as g:
                        return g.read().strip() == "1"
    except OSError:
        pass
    return True


def fullscreen():
    """Something full screen (a game, a video) that the engine waits for. Files Plus itself full
    screen isn't: known by its process running FilesApp.qml, not by its title, which any app could take."""
    try:
        out = subprocess.run(["hyprctl", "-j", "activewindow"], capture_output=True, text=True, timeout=2).stdout
        win = json.loads(out or "{}")
        if int(win.get("fullscreen") or 0) < 2:  # 1 is only maximized
            return False
        try:
            with open(f"/proc/{int(win.get('pid') or 0)}/cmdline", "rb") as f:
                argv = f.read().split(b"\0")
        except (OSError, ValueError):
            argv = []
        files_app = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "FilesApp.qml")
        return not any(a and os.path.realpath(a.decode(errors="replace")) == os.path.realpath(files_app) for a in argv[1:])
    except Exception:
        return False


WAL_MOST = 256 * 1024 * 1024


def fold_wal(db):
    """The write-ahead log folded back into the database once it's big. With readers busy all the
    time SQLite never gets to start it over by itself, and it had grown to 6 GB, slowing every read."""
    try:
        if os.path.getsize(DB + "-wal") > WAL_MOST:
            db.execute("pragma wal_checkpoint(truncate)")
    except (OSError, sqlite3.Error) as e:
        print(f"files: the write-ahead log couldn't be folded in: {e}", file=sys.stderr)


def watch():
    global ENGINE
    ENGINE = True
    os.makedirs(RUNTIME, exist_ok=True)
    kept = os.environ.pop("AWL_FILES_LOCK_FD", "")
    if kept.isdigit():  # started again on new code: the lock was kept held across, so no second engine slips in
        lock = os.fdopen(int(kept), "w")
        os.set_inheritable(lock.fileno(), False)
    else:
        lock = open(LOCK, "w")
        try:
            fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except OSError:
            return  # another one is already running
    held = os.fstat(lock.fileno())
    db = connect()
    mine = {}
    engine = Engine(db, mine)
    status = {"state": "starting", "now": "", "done": 0, "total": 0}

    def tell(**kw):
        status.update(kw)
        tmp = STATUS + ".tmp"
        with open(tmp, "w") as f:
            json.dump(status, f)
        os.replace(tmp, STATUS)

    find_app_folders(db)
    last_apps = time.time()
    roots = folders(db)
    tell(state="looking", found=0, roots=[tilde(r) for r in roots])
    total = scan(db, roots, lambda n: tell(found=n))
    ino = Inotify()
    for r in roots:
        ino.add_tree(r)
    pending_moves = {}
    last_suggest = 0
    last_roots_check = time.time()
    hold = (0, "")  # when the engine last checked if it may run, and why not
    tell(state="ready", total=total)
    if not setting(db, "awayMended"):  # files read while their drive was out (see Engine.read): again, once it's back
        for d in setting(db, "drives") or []:
            top = d.rstrip("/")
            db.execute("update files set state=0 where path > ? and path < ? and meta like '%No such file or directory%'", (top + "/", top + "0"))
        set_setting(db, "awayMended", True)
    if setting(db, "lookedAll") is None:  # already looked with the picture model before this was kept: no need again
        set_setting(db, "lookedAll", db.execute("select 1 from looks limit 1").fetchone() is not None)
    if setting(db, "readVersion") != 2:  # pictures read the old, simpler way: again, the new way
        db.execute("update files set state=0 where kind='image' and binned is null")
        set_setting(db, "readVersion", 2)
    saw = False  # set once pictures not yet looked at are queued (when the picture model is there)
    me = os.path.getmtime(os.path.abspath(__file__))
    # How far along, for the status: counted again every 20 s and kept up as files are read, not
    # counted afresh for every file (that went over every file twice, slower than reading most of them).
    counts = {"at": 0.0, "done": 0, "total": 0}

    def counted():
        if time.time() - counts["at"] > 20:
            done, total = reading_counts(db)
            counts.update(at=time.time(), done=done, total=total)
        return counts
    queue = collections.deque()  # the next files to read, looked up 200 at a time
    # Migration mode: several readers at once, each with its own database connection, fed from here.
    # A file handed to one is "in hand" until it's read, so it isn't handed out twice.
    migrating = bool(setting(db, "migration"))
    many = max(2, (os.cpu_count() or 4) - 1)
    work = Queue(maxsize=many * 2)
    in_hand = set()
    hand_lock = threading.Lock()
    workers = []
    last_read = {"path": ""}

    def worker():
        mydb = connect()
        reader = Engine(mydb, mine)
        while True:
            fid = work.get()
            try:
                row = mydb.execute("select * from files where id=? and state=0 and binned is null", (fid,)).fetchone()
                if row:
                    last_read["path"] = row["path"]
                    reader.read(row, MIGRATION_LEVEL)
                    counts["done"] += 1
            except Exception:
                pass
            finally:
                with hand_lock:
                    in_hand.discard(fid)

    def start_workers():
        while len(workers) < many:
            t = threading.Thread(target=worker, daemon=True)
            t.start()
            workers.append(t)

    folded = time.time()
    while True:
        timeout = 0.0
        # The engine reads one file per turn when it may; otherwise this just waits for events.
        may, why = True, ""
        now = time.time()
        if now - folded > 120:
            folded = now
            fold_wal(db)
        if now - hold[0] > 10:
            migrating = bool(setting(db, "migration"))
            if setting(db, "paused"):
                may, why = False, "paused"
            elif not migrating and setting(db, "plugged") and not plugged():
                may, why = False, "unplugged"
            elif not migrating and setting(db, "fullscreen") and fullscreen():
                may, why = False, "fullscreen"
            hold = (now, why)
        else:
            why = hold[1]
            may = not why
        todo = None
        if may and migrating:
            start_workers()
            while not work.full():
                if not queue:
                    with hand_lock:
                        busy = set(in_hand)
                    queue.extend(r["id"] for r in db.execute(
                        "select id from files f where state=0 and binned is null and path not like ? and path not like '%/.%' and " + away_sql() + " order by score desc, mtime desc limit 400",
                        (VAULTS + "/%",)) if r["id"] not in busy)
                    if not queue:
                        break
                fid = queue.popleft()
                with hand_lock:
                    if fid in in_hand:
                        continue
                    in_hand.add(fid)
                work.put(fid)
            with hand_lock:
                left_in_hand = len(in_hand)
            if not queue and not left_in_hand and work.empty():
                # all read: migration mode ends by itself, back to the usual pace
                set_setting(db, "migration", False)
                migrating, hold = False, (0, "")
                counts["at"] = 0
            c = counted()
            tell(state="reading", migration=True, readers=many, now=tilde(last_read["path"]), why="", done=c["done"], total=c["total"])
            ready, _, _ = select.select([ino.fd], [], [], 0.25)
            if ready:
                handle_events(db, ino, mine, pending_moves)
        elif may:
            if not queue:
                queue.extend(r["id"] for r in db.execute(
                    "select id from files f where state=0 and binned is null and path not like ? and path not like '%/.%' and " + away_sql() + " order by score desc, mtime desc limit 200",
                    (VAULTS + "/%",)))
            while queue and not todo:  # still to read? (it may have changed, moved or gone meanwhile)
                todo = db.execute("select * from files where id=? and state=0 and binned is null", (queue.popleft(),)).fetchone()
        else:
            queue.clear()
        level = max(0, min(4, int(setting(db, "level") or 0)))
        if migrating and may:
            pass  # the workers read; events were seen to above
        else:
            if not todo:
                timeout = 5.0
            ready, _, _ = select.select([ino.fd], [], [], timeout)
            if ready:
                handle_events(db, ino, mine, pending_moves)
        if migrating and may:
            pass
        elif todo:
            c = counted()
            tell(state="reading", migration=False, now=tilde(todo["path"]), why="", done=c["done"], total=c["total"])
            engine.read(todo, level)
            counts["done"] += 1
            time.sleep(LEVELS[level]["pause"])
        else:
            done, n = reading_counts(db)
            tell(state="waiting" if why else "ready", migration=migrating, why=why, now="", done=done, total=n)
            if time.time() - last_suggest > 300:
                last_suggest = time.time()
                suggest(db)
                tidy(db)
        # Folders added or removed in the app's settings
        if time.time() - last_roots_check > 4:
            last_roots_check = time.time()
            # The session that started this has ended: its runtime folder went, and the lock with it
            # (processes may outlive a logout). Stop, so the next session's watcher is the only one.
            try:
                now_lock = os.stat(LOCK)
                ended = (now_lock.st_dev, now_lock.st_ino) != (held.st_dev, held.st_ino)
            except OSError:
                ended = True
            if ended:
                db.close()
                os._exit(0)
            if not saw and see.ready():  # the picture model just arrived: look at the pictures (once: not on
                saw = True                # every start, which sent pictures it can't look at back each time)
                if not setting(db, "lookedAll"):
                    db.execute("update files set state=0 where kind='image' and binned is null and ext not in ('svg', 'ico') and id not in (select file from looks)")
                    set_setting(db, "lookedAll", True)
            try:  # Files Plus was updated: start again on the new code
                if os.path.getmtime(os.path.abspath(__file__)) != me:
                    os.set_inheritable(lock.fileno(), True)  # still held while the new code starts
                    os.environ["AWL_FILES_LOCK_FD"] = str(lock.fileno())
                    os.execv(sys.executable, [sys.executable, os.path.abspath(__file__), "watch"])
            except OSError:
                pass
            if time.time() - last_apps > 15:  # an app made a folder in the home folder (or one is new)
                last_apps = time.time()
                find_app_folders(db)
                try:
                    programs.check()
                except OSError:
                    pass
            fresh = folders(db)
            if fresh != roots:
                for r in set(roots) - set(fresh):
                    ino.drop(r)
                for r in set(fresh) - set(roots):
                    ino.add_tree(r)
                roots = fresh
                tell(state="looking", found=0, roots=[tilde(r) for r in roots])
                scan(db, roots, lambda n: tell(found=n))
        for path, at in list(mine.items()):
            if time.time() - at > 15:
                mine.pop(path, None)


def handle_events(db, ino, mine, moves):
    changed = set()
    for mask, cookie, path in ino.read():
        if not path:
            continue
        name = os.path.basename(path)
        if mask & IN_Q_OVERFLOW:
            scan(db, folders(db))
            continue
        if mask & IN_ISDIR:
            if mask & (IN_CREATE | IN_MOVED_TO):
                if not name.startswith(".") and name not in SKIP_DIRS:
                    ino.add_tree(path)
                    old = moves.pop(cookie, None)
                    if old:
                        changed.update(move(db, old, path))
                    else:
                        if mask & IN_CREATE and os.path.dirname(path) in folders(db) and setting(db, "folderTags"):
                            folder_tag(db, path, app_of_folder(path))
                            seen = setting(db, "appFoldersSeen") or []
                            if path not in seen:
                                set_setting(db, "appFoldersSeen", seen + [path])
                        for p, st in walk([path]):
                            fid, _ = upsert(db, p, st)
                            changed.add(fid)
            elif mask & IN_MOVED_FROM:
                moves[cookie] = path
                ino.drop(path)
            elif mask & (IN_DELETE | IN_DELETE_SELF):
                ino.drop(path)
                forget(db, path)
            continue
        if not wanted(name) and not (mask & IN_MOVED_FROM):
            continue
        if mask & IN_OPEN:
            if path in mine:
                continue
            note_use(db, path, "app")
        elif mask & IN_CLOSE_WRITE:
            fid, fresh = upsert(db, path)
            if fid:
                changed.add(fid)
        elif mask & IN_MOVED_FROM:
            moves[cookie] = path
        elif mask & IN_MOVED_TO:
            old = moves.pop(cookie, None)
            if old and db.execute("select 1 from files where path=?", (old,)).fetchone():
                changed.update(move(db, old, path))
            else:
                fid, _ = upsert(db, path)
                if fid:
                    changed.add(fid)
        elif mask & IN_DELETE:
            forget(db, path)
    # Moved out of the watched folders: gone
    for cookie, path in list(moves.items()):
        moves.pop(cookie)
        forget(db, path)
    changed.discard(None)
    if changed:
        apply_rules(db, sorted(changed))


def note_use(db, path, kind):
    """One use of a file: one more point of prominence, at most once in REPEAT seconds."""
    row = db.execute("select id, last from files where path=?", (path,)).fetchone()
    if not row:
        return None
    now = time.time()
    if row["last"] and now - row["last"] < (REPEAT if kind == "app" else 120):
        return row["id"]
    db.execute("insert into events(file, kind, at) values(?,?,?)", (row["id"], kind, now))
    db.execute("update files set score=score+1, last=? where id=?", (now, row["id"]))
    return row["id"]


# ------------------------------------------------------------------- folder tags and the recycle bin

def tag_named(db, name, parent=None, color=None, source=""):
    """The tag with this name (inside parent), made if there is none. "Games/Saves" names one inside another."""
    *ups, name = [p.strip() for p in name.split("/") if p.strip()] or [""]
    if not name:
        raise ValueError("A tag needs a name.")
    for up in ups:
        parent = tag_named(db, up, parent, color, source)
    row = db.execute("select id from tags where name=? collate nocase and parent is ?", (name, parent)).fetchone()
    if not row and parent is None:  # "Python" finds the Python inside Code too
        row = db.execute("select id from tags where name=? collate nocase order by parent is not null limit 1", (name,)).fetchone()
    if row:
        return row[0]
    pos = db.execute("select coalesce(max(pos), 0) + 1 from tags where parent is ?", (parent,)).fetchone()[0]
    if not color and parent:
        color = db.execute("select color from tags where id=?", (parent,)).fetchone()[0]
    return db.execute("insert into tags(name, color, parent, pos, source) values(?,?,?,?,?)",
                      (name, color or COLORS[pos % len(COLORS)], parent, pos, source)).lastrowid


# Folders apps make for their files, and the app each belongs to. Other folders are matched to the
# apps on the computer by name ("Telegram Desktop" is Telegram's).
KNOWN_APP_FOLDERS = {
    "ideaprojects": "IntelliJ IDEA", "pycharmprojects": "PyCharm", "webstormprojects": "WebStorm", "clionprojects": "CLion",
    "golandprojects": "GoLand", "riderprojects": "Rider", "phpstormprojects": "PhpStorm", "rubymineprojects": "RubyMine",
    "rustroverprojects": "RustRover", "datagripprojects": "DataGrip", "androidstudioprojects": "Android Studio",
    "netbeansprojects": "NetBeans", "eclipse-workspace": "Eclipse", "telegram desktop": "Telegram", "calibre library": "calibre",
    "zotero": "Zotero", "virtualbox vms": "VirtualBox", "arduino": "Arduino IDE", "zoom": "Zoom", "postman": "Postman",
    "unity hub": "Unity", "godot": "Godot", "obs": "OBS Studio", "lmms": "LMMS", "kdenlive": "Kdenlive",
}
# Names too ordinary to say which app made a folder ("Notes" is a folder anyone makes)
PLAIN_NAMES = set("""files notes music videos video photos pictures images documents docs terminal settings calculator calendar
    contacts maps weather clock camera screenshots downloads projects project desktop text editor texteditor books games mail web
    browser store software help archive archives backup backups recordings scans wallpapers fonts themes templates public code src
    work school personal stuff misc other old new temp tmp shared sync cloud""".split())
_apps_cache = [0.0, {}]


def squash(name):
    s = re.sub(r"[^a-z0-9]", "", name.lower())
    for end in ("desktop", "projects", "project", "workspace", "library", "files", "data"):
        if s.endswith(end) and len(s) > len(end) + 2:
            s = s[:-len(end)]
    return s


def app_names():
    """The apps on the computer by their squashed names: {"telegram": "Telegram", ...}"""
    if time.time() - _apps_cache[0] < 120:
        return _apps_cache[1]
    names = {}
    for d in app_dirs():
        try:
            entries = sorted(os.listdir(d))
        except OSError:
            continue
        for f in entries:
            if not f.endswith(".desktop") or f.startswith("awl-"):
                continue
            e = desktop_entry(os.path.join(d, f))
            if e.get("NoDisplay") == "true" or e.get("Hidden") == "true" or not e.get("Name"):
                continue
            key = squash(e["Name"])
            if len(key) >= 3 and key not in PLAIN_NAMES:
                names.setdefault(key, e["Name"])
    _apps_cache[:] = [time.time(), names]
    return names


def app_of_folder(path):
    """The app a folder belongs to, by its name, or None."""
    base = os.path.basename(path.rstrip("/"))
    if not base or base.startswith("."):
        return None
    if base.lower() in KNOWN_APP_FOLDERS:
        return KNOWN_APP_FOLDERS[base.lower()]
    key = squash(base)
    if len(key) < 3 or key in PLAIN_NAMES:
        return None
    return app_names().get(key)


def find_app_folders(db):
    """Folders of apps in the home folder and right inside the watched folders, made before or while
    Files Plus runs: each gets a tag named after its app (Folders › Telegram), and one in the home
    folder is watched from now on. Each is done once, so a tag taken away stays away."""
    if not setting(db, "folderTags"):
        return []
    done = set(setting(db, "appFoldersSeen") or [])
    home_ones = list(setting(db, "appFolders") or [])
    roots = folders(db)
    made = []
    for place in [HOME] + roots:
        try:
            entries = list(os.scandir(place))
        except OSError:
            continue
        for entry in entries:
            p = entry.path
            if p in done or p in roots or entry.name.startswith(".") or entry.name in SKIP_DIRS:
                continue
            try:
                if not entry.is_dir(follow_symlinks=False):
                    continue
            except OSError:
                continue
            app = app_of_folder(p)
            if not app:
                continue
            done.add(p)
            if place == HOME and p not in home_ones:
                home_ones.append(p)
            folder_tag(db, p, app)
            made.append((p, app))
    if made:
        set_setting(db, "appFoldersSeen", sorted(done))
        set_setting(db, "appFolders", home_ones)
    return made


def folder_tag(db, folder, name=None, source="folder"):
    """A tag for everything in a folder, now and later: Folders › <name>, with a rule that gives it."""
    folder = os.path.abspath(os.path.expanduser(folder)).rstrip("/")
    old = db.execute("select tag from rules where folder=?", (folder,)).fetchone()
    if old:
        return old[0]
    top = db.execute("select id from tags where name='Folders' and parent is null").fetchone()
    top = top[0] if top else tag_named(db, "Folders", None, "#a7d8de", "folder")
    tid = tag_named(db, name or os.path.basename(folder), top, None, source)
    pos = db.execute("select coalesce(max(pos), 0) + 1 from rules").fetchone()[0]
    db.execute("insert into rules(name, tag, folder, kinds, made, pos) values(?,?,?,0,?,?)",
               (f"Files in {tilde(folder)}", tid, folder, time.time(), pos))
    apply_rules(db)
    return tid


def bin_place(path, name):
    """The folder a deleted file or folder goes in: in the recycle bin, or in the vault's own."""
    vault, _, rest = path[len(VAULTS) + 1:].partition("/") if in_vault(path) else ("", "", "")
    if rest:
        return os.path.join(VAULTS, vault, VAULT_BIN, secrets.token_hex(8))
    return os.path.join(BIN, name)


def vault_bin_item(path):
    """The folder in a vault's recycle bin that a deleted file is in, or "" when it isn't in one."""
    if not in_vault(path):
        return ""
    vault, _, rest = path[len(VAULTS) + 1:].partition("/")
    top, _, rest = rest.partition("/")
    return os.path.join(VAULTS, vault, VAULT_BIN, rest.split("/")[0]) if top == VAULT_BIN and rest else ""


def vault_bin_note(db, place, path, ids):
    """Writes down, in the vault, where something deleted was and the tags you gave it (ids: {path: file id})."""
    vault = os.path.dirname(os.path.dirname(place))
    tags = {}
    for p, fid in ids.items():
        names = [tag_path(db, t[0]) for t in db.execute("select tag from file_tags where file=? and (source='you' or source like 'app%')", (fid,))]
        if names:
            tags[p[len(path):].lstrip("/")] = names
    with open(place + ".json", "w") as f:
        json.dump({"from": path[len(vault) + 1:], "at": time.time(), "tags": tags}, f)


def vault_bin_done(place):
    """Something left a vault's recycle bin: once all of it is gone, so is what was written about it."""
    if place and not os.path.isdir(place):
        try:
            os.remove(place + ".json")
        except OSError:
            pass


def read_vault_bin(db, mount):
    """A vault was opened: what was deleted in it is in the recycle bin's list again. Files deleted
    before vaults had a recycle bin of their own sit in the ordinary one: they move into the vault."""
    mount = mount.rstrip("/")
    for r in db.execute("select id, path, origin from files where binned is not null and origin >= ? and origin < ?", (mount + "/", mount + "0")).fetchall():
        if in_vault(r["path"]) or not os.path.isfile(r["path"]):
            continue
        place = bin_place(r["origin"], "")
        os.makedirs(place)
        vault_bin_note(db, place, r["origin"], {r["origin"]: r["id"]})
        new = os.path.join(place, os.path.basename(r["path"]))
        carry(r["path"], new)
        db.execute("update files set path=? where id=?", (new, r["id"]))
        try:
            os.rmdir(os.path.dirname(r["path"]))
        except OSError:
            pass
    top = os.path.join(mount, VAULT_BIN)
    try:
        notes = [n for n in sorted(os.listdir(top)) if n.endswith(".json")]
    except OSError:
        return
    for n in notes:
        place = os.path.join(top, n[:-5])
        try:
            with open(os.path.join(top, n)) as f:
                note = json.load(f)
            inside = os.listdir(place)
            was, at, tags = str(note["from"]), float(note["at"]), dict(note.get("tags") or {})
        except (OSError, ValueError, KeyError, TypeError):
            continue
        if len(inside) != 1 or not was or was.startswith("/") or ".." in was.split("/"):
            continue
        path, origin = os.path.join(place, inside[0]), os.path.join(mount, was)
        whole = os.path.isdir(path) and not os.path.islink(path)
        found = list(walk([path])) if whole else [(path, os.lstat(path))]
        db.execute("begin immediate")
        try:
            if whole and not db.execute("select 1 from binned_folders where path=?", (path,)).fetchone():
                db.execute("insert into binned_folders(origin, path, at, files) values(?,?,?,?)", (origin, path, at, len(found)))
            for p, st in found:
                if db.execute("select 1 from files where path=?", (p,)).fetchone():
                    continue  # another window was quicker
                rel = p[len(path):].lstrip("/")
                name = os.path.basename(p)
                fid = db.execute("insert into files(path, name, ext, size, mtime, kind, added, binned, origin) values(?,?,?,?,?,?,?,?,?)",
                                 (p, name, ext_of(name), st.st_size, st.st_mtime, EXT_KIND.get(ext_of(name), "other"), time.time(), at,
                                  origin + p[len(path):])).lastrowid
                db.execute("insert into words(rowid, name, body) values(?,?,'')", (fid, spaced(name)))
                for t in tags.get(rel) or []:
                    if isinstance(t, str) and t.strip():
                        db.execute("insert or ignore into file_tags(file, tag, source) values(?,?,'you')", (fid, tag_named(db, t)))
            db.execute("commit")
        except Exception:
            db.execute("rollback")
            raise


def to_bin(db, fid):
    """Where it is now, or "" when there was nothing to delete."""
    r = db.execute("select path from files where id=? and binned is null", (fid,)).fetchone()
    if not r:
        return ""
    place = bin_place(r["path"], str(fid))
    os.makedirs(place, exist_ok=True)
    if in_vault(place):
        vault_bin_note(db, place, r["path"], {r["path"]: fid})
    dest = os.path.join(place, os.path.basename(r["path"]))
    # Marked first, so the watcher sees the file leave and doesn't forget it.
    db.execute("update files set binned=?, origin=?, path=? where id=?", (time.time(), r["path"], dest, fid))
    try:
        os.rename(r["path"], dest)
    except OSError:
        try:
            shutil.move(r["path"], dest)
        except OSError:
            db.execute("update files set binned=null, origin=null, path=? where id=?", (r["path"], fid))
            try:
                os.rmdir(place)
            except OSError:
                pass
            vault_bin_done(vault_bin_item(dest))
            raise
    return dest


def from_bin(db, fid):
    r = db.execute("select path, origin from files where id=? and binned is not null", (fid,)).fetchone()
    if not r:
        return None
    dest = r["origin"]
    stem, dot, ext = os.path.basename(dest).rpartition(".")
    n = 1
    while os.path.exists(dest) or db.execute("select 1 from files where path=?", (dest,)).fetchone():
        base = f"{stem} ({n}).{ext}" if dot and stem else f"{os.path.basename(r['origin'])} ({n})"
        dest = os.path.join(os.path.dirname(r["origin"]), base)
        n += 1
    os.makedirs(os.path.dirname(dest), exist_ok=True)
    name = os.path.basename(dest)
    db.execute("update files set binned=null, origin=null, path=?, name=? where id=?", (dest, name, fid))
    db.execute("update words set name=? where rowid=?", (spaced(name), fid))
    os.rename(r["path"], dest)
    try:
        os.rmdir(os.path.dirname(r["path"]))
    except OSError:
        pass
    if in_vault(dest):
        vault_bin_done(vault_bin_item(r["path"]))
        apply_rules(db, [fid])  # its automatic tags went when the vault was locked
    return dest


def fade(db):
    """Prominence that fades: each use counts for less as it gets older, by half every fadeDays
    (two months unless set), so the files used most are the ones used most lately."""
    half = float(setting(db, "fadeDays") or 0) * 86400
    if half <= 0:  # set to never fade: every use counts the same, forever
        db.execute("update files set score=(select count(*) from events where file=files.id) where score <> (select count(*) from events where file=files.id)")
        return
    now = time.time()
    db.execute("""update files set score=coalesce((select cast(round(sum(pow(0.5, (? - at) / ?))) as integer) from events where file=files.id), 0)
                  where score > 0 or id in (select file from events)""", (now, half))
    db.execute("delete from events where at < ?", (now - 12 * half,))  # counts for nothing by now


def tidy(db):
    """Now and then: prominence fades, and what sat in the recycle bin longer than binDays goes."""
    if time.time() - float(setting(db, "tidied") or 0) < 6 * 3600:
        return
    set_setting(db, "tidied", time.time())
    fade(db)
    days = float(setting(db, "binDays") or 0)
    if days > 0:
        old = time.time() - days * 86400
        for r in db.execute("select id from files where binned is not null and binned < ?", (old,)).fetchall():
            delete_for_good(db, r["id"])
        for r in db.execute("select id from binned_folders where at < ?", (old,)).fetchall():
            folder_for_good(db, r["id"])


def delete_for_good(db, fid):
    r = db.execute("select path from files where id=? and binned is not null", (fid,)).fetchone()
    if not r:
        return
    try:
        os.remove(r["path"])
    except FileNotFoundError:
        pass
    try:
        os.rmdir(os.path.dirname(r["path"]))
    except OSError:
        pass
    vault_bin_done(vault_bin_item(r["path"]))
    db.execute("delete from words where rowid=?", (fid,))
    db.execute("delete from files where id=?", (fid,))
    drop_thumb(fid)


# A whole folder goes to the recycle bin as it is, with what Files Plus doesn't list (dot files, .git,
# empty folders). The files in it are in the bin like any others, and can be recovered one by one.

def keep_folder(path):
    """Why this folder can't be renamed, moved or deleted from Files Plus, or "" when it can."""
    path = path.rstrip("/") or "/"
    name = os.path.basename(path) or path

    def holds(other):
        return other == path or other.startswith(path.rstrip("/") + "/")
    if holds(HOME):
        return "That's your home folder." if path == HOME else "The computer needs that folder."
    if holds(DATA) or holds(CONFIG) or holds(os.path.dirname(os.path.realpath(__file__))):
        return f"{name} has the settings of your apps in it, so it stays."
    if path == VAULTS or os.path.dirname(path) == VAULTS:
        return "That's a vault. Look after it under Vaults."
    try:
        with open("/proc/self/mounts") as f:
            mounts = [re.sub(r"\\([0-7]{3})", lambda m: chr(int(m.group(1), 8)), line.split()[1]) for line in f]
    except OSError:
        mounts = []
    if any(holds(m) for m in mounts):
        return f"{name} is a drive, or has one open in it."
    if not os.access(os.path.dirname(path), os.W_OK | os.X_OK):  # (or it would be copied first, to another drive)
        return f"There's no permission to change {name}."
    return ""


def keep_watched(db, path):
    """The same, and for the folders Files Plus reads ("Documents", "Downloads")."""
    why = keep_folder(path)
    if not why:
        chosen = [f for f in setting(db, "folders") or [] if os.path.isdir(f)] or folders_chosen(db)
        for f in chosen:
            if f == path or f.startswith(path + "/"):
                return f"{os.path.basename(f)} is one of the folders Files Plus keeps up with, so it stays."
    return why


def carry(old, new):
    """A file or folder moved; to another drive, the old one goes only once all of it is there."""
    try:
        os.rename(old, new)
    except OSError as e:
        if e.errno != errno.EXDEV:
            raise
        copy_one(old, new)
        if os.path.isdir(old) and not os.path.islink(old):
            shutil.rmtree(old)
        else:
            os.remove(old)


def follow_folder(db, old, new):
    """What is set for a folder goes along when it's moved: its rules, being left alone in Free up space,
    and the Start menu's shortcuts to programs in it."""
    programs.moved(old, new)
    for r in db.execute("select id, folder from rules where folder<>''").fetchall():
        at = os.path.expanduser(r["folder"]).rstrip("/")
        if at == old or at.startswith(old + "/"):
            db.execute("update rules set folder=? where id=?", (new + at[len(old):], r["id"]))
    skip = setting(db, "spaceSkip") or []
    moved = [new + f[len(old):] if f == old or f.startswith(old + "/") else f for f in skip]
    if moved != skip:
        set_setting(db, "spaceSkip", moved)


def folder_to_bin(db, path):
    path = os.path.abspath(path)
    if os.path.islink(path) or not os.path.isdir(path):
        raise ValueError("That folder isn't there any more.")
    why = keep_watched(db, path)
    if why:
        raise ValueError(why)
    fid = db.execute("insert into binned_folders(origin, path, at) values(?,'',?)", (path, time.time())).lastrowid
    place = bin_place(path, f"folder-{fid}")
    dest = os.path.join(place, os.path.basename(path))
    rows = at_or_in(db, path)

    def mark(on):
        db.execute("begin immediate")
        for r in rows:
            if on:  # marked first, so the watcher sees them leave and doesn't forget them
                db.execute("update files set binned=?, origin=?, path=? where id=?", (time.time(), r["path"], dest + r["path"][len(path):], r["id"]))
            else:
                db.execute("update files set binned=null, origin=null, path=? where id=?", (r["path"], r["id"]))
        db.execute("commit")
    os.makedirs(place, exist_ok=True)
    if in_vault(place):
        vault_bin_note(db, place, path, {r["path"]: r["id"] for r in rows})
    mark(True)
    try:
        carry(path, dest)
    except (OSError, shutil.Error):
        if not os.path.isdir(dest):
            mark(False)
            os.rmdir(place)
            vault_bin_done(vault_bin_item(dest))
            db.execute("delete from binned_folders where id=?", (fid,))
            raise
        # all of it is in the bin; some of the old one couldn't be removed
    db.execute("update binned_folders set path=?, files=? where id=?", (dest, len(rows), fid))
    return dest


def folder_from_bin(db, fid):
    """Puts a whole folder back where it was. Where it is now, or None."""
    r = db.execute("select * from binned_folders where id=?", (fid,)).fetchone()
    if not r or not os.path.isdir(r["path"]):
        return None
    up = os.path.dirname(r["origin"])
    os.makedirs(up, exist_ok=True)
    dest = free_name(up, os.path.basename(r["origin"]), True)
    rows = at_or_in(db, r["path"], binned=True)
    carry(r["path"], dest)
    db.execute("begin immediate")
    for f in rows:
        new = dest + f["path"][len(r["path"]):]
        db.execute("delete from files where path=? and id<>?", (new, f["id"]))  # the watcher may have been quicker
        db.execute("update files set binned=null, origin=null, path=? where id=?", (new, f["id"]))
    db.execute("delete from binned_folders where id=?", (fid,))
    db.execute("commit")
    try:
        os.rmdir(os.path.dirname(r["path"]))
    except OSError:
        pass
    if in_vault(dest):
        vault_bin_done(vault_bin_item(r["path"]))
        if rows:
            apply_rules(db, [f["id"] for f in rows])
    return dest


def folder_for_good(db, fid):
    r = db.execute("select * from binned_folders where id=?", (fid,)).fetchone()
    if not r:
        return
    place = os.path.dirname(r["path"])
    for f in at_or_in(db, r["path"], binned=True):
        delete_for_good(db, f["id"])
    if (place == os.path.join(BIN, f"folder-{fid}") or place == vault_bin_item(r["path"])) and os.path.isdir(place):
        archive.wipe(place)
        vault_bin_done(vault_bin_item(r["path"]))
    db.execute("delete from binned_folders where id=?", (fid,))


def folders_emptied(db):
    """After files were taken out of the bin one by one: folders with nothing left in them are done with."""
    db.execute("update binned_folders set emptied=1 where files > 0 and not exists(select 1 from files where binned is not null and "
               "substr(files.path, 1, length(binned_folders.path) + 1) = binned_folders.path || '/')")


def binned_folders(db):
    """The folders in the recycle bin. One whose files were all taken out or deleted one by one is tidied away."""
    out = []
    for r in db.execute("select * from binned_folders where path<>'' order by at desc").fetchall():
        if in_vault(r["path"]) and not os.path.isdir(r["path"]):  # locked since: it's back when the vault is opened
            db.execute("delete from binned_folders where id=?", (r["id"],))
            continue
        if not any(names for _, _, names in os.walk(r["path"])) and r["emptied"]:
            folder_for_good(db, r["id"])
            continue
        out.append({"name": os.path.basename(r["origin"]), "path": r["path"], "origin": r["origin"], "binned": r["id"],
                    "count": len(at_or_in(db, r["path"], binned=True)), "dot": False})
    return out


# ------------------------------------------------------------------------------------------- undo

UNDO = []  # what Ctrl+Z takes back, the last done last: (what it was, how to take it back). Kept while the window is open.


def undoable(what, back):
    UNDO.append((what, back))
    del UNDO[:-50]


def put_back(pairs):
    """Takes back moving or renaming: (old, new) each."""
    def back(db):
        moved = []
        for old, new in reversed(pairs):
            if not os.path.lexists(new):
                raise ValueError(f"{os.path.basename(new)} isn't there any more.")
            if os.path.lexists(old):
                raise ValueError(f"There's another {os.path.basename(old)} where it was.")
            if not os.path.isdir(os.path.dirname(old)):
                raise ValueError(f"The folder {os.path.basename(old)} was in isn't there any more.")
            whole = os.path.isdir(new) and not os.path.islink(new)
            carry(new, old)
            moved += move(db, new, old)
            if whole:
                follow_folder(db, new, old)
        if moved:
            apply_rules(db, moved)
    return back


def bin_again(paths):
    """Takes back making files (a paste, a zip, what came out of one): they go to the recycle bin."""
    def back(db):
        for path in paths:
            if os.path.isdir(path) and not os.path.islink(path):
                folder_to_bin(db, path)
            elif os.path.isfile(path):
                fid, _ = upsert(db, path)
                to_bin(db, fid)
    return back


def undo(db):
    if not UNDO:
        return {"error": "There's nothing to undo."}
    what, back = UNDO.pop()
    try:
        back(db)
    except (OSError, ValueError, shutil.Error) as e:
        return {"error": f"Couldn't undo {what}: {why_not(e)}"}
    return {"ok": True, "what": what}


def count_of(n, one):
    return f"{n} {one}s" if n != 1 else f"a {one}"


def desktop_entry(path):
    out = {}
    try:
        with open(path, errors="replace") as f:
            section = ""
            for line in f:
                line = line.strip()
                if line.startswith("["):
                    section = line
                elif section == "[Desktop Entry]" and "=" in line:
                    k, v = line.split("=", 1)
                    out.setdefault(k.strip(), v.strip())
    except OSError:
        pass
    return out


def app_dirs():
    dirs = [os.path.join(os.environ.get("XDG_DATA_HOME") or os.path.join(HOME, ".local/share"), "applications")]
    dirs += [os.path.join(d, "applications") for d in (os.environ.get("XDG_DATA_DIRS") or "/usr/local/share:/usr/share").split(":")]
    return dirs + ["/var/lib/flatpak/exports/share/applications", os.path.join(HOME, ".local/share/flatpak/exports/share/applications")]


# Kinds of file made by awl's own apps: they open in them first, whatever the computer's lists say
OWN_APPS = {"nt": ("application/x-awl-note", "awl-notes.desktop")}


def file_type(path):
    """The kind of file (a MIME type) by its ending first, then by what is in it. gio does this the
    same everywhere; xdg-mime only does outside KDE by looking inside, so a note (.nt) would be a zip."""
    for cmd in (["gio", "info", "-a", "standard::content-type", path], ["xdg-mime", "query", "filetype", path]):
        try:
            out = subprocess.run(cmd, capture_output=True, text=True, timeout=5).stdout
        except Exception:
            continue
        m = re.search(r"standard::content-type:\s*(\S+)", out) if cmd[0] == "gio" else re.match(r"\s*(\S+/\S+)", out)
        if m:
            return m.group(1)
    return ""


def apps_for(path):
    """The apps that say they open this kind of file, the usual one first (awl's own app first, for
    its own kinds of file)."""
    own = OWN_APPS.get(ext_of(os.path.basename(path)))
    kind = own[0] if own else file_type(path)
    if not kind:
        return [], ""
    out = subprocess.run(["gio", "mime", kind], capture_output=True, text=True, timeout=5).stdout
    default = re.search(r"Default application for .*?: (\S+)", out)
    ids = ([own[1]] if own else []) + ([default.group(1)] if default else []) + re.findall(r"^\s+(\S+\.desktop)$", out, re.M)
    found, seen = [], set()
    for app_id in ids:
        if app_id in seen or app_id == "awl-files.desktop":
            continue
        seen.add(app_id)
        for d in app_dirs():
            p = os.path.join(d, app_id)
            if os.path.exists(p):
                e = desktop_entry(p)
                if e.get("NoDisplay") == "true" or e.get("Hidden") == "true":
                    break
                found.append({"id": app_id, "file": p, "name": e.get("Name", app_id[:-8]), "icon": e.get("Icon", ""),
                              "usual": (own is not None and app_id == own[1]) or (not own and bool(default) and app_id == default.group(1))})
                break
    return found, kind


def path_id(db, path, add=True):
    """The id of the file at path; one inside the watched folders the watcher hasn't seen yet is added now."""
    path = os.path.abspath(os.path.expanduser(path))
    r = db.execute("select id from files where path=? or (origin=? and binned is not null)", (path, path)).fetchone()
    if r:
        return r[0]
    if add and os.path.isfile(path) and any(path.startswith(f.rstrip("/") + "/") for f in folders(db)):
        fid, _ = upsert(db, path)
        apply_rules(db, [fid])
        return fid
    return None


# ------------------------------------------------------------------------------------- app answers

def tag_tree(db):
    # count only what opening the tag shows (LIVE); files on drives that aren't plugged in are told
    # apart (away, and which drives), so a tag isn't "12 files" and then empty
    # One pass over every tagged file (1.5 million links with a big drive away): what's shown, and
    # what's on each drive that's away, counted together by SQL
    tops = list(AWAY)
    each = "".join(f", sum(substr(f.path, 1, {len(t)}) = '{t.replace(chr(39), chr(39) * 2)}')" for t in tops)
    counts, away, where = {}, {}, {}
    for r in db.execute(f"select ft.tag, sum({away_sql()}){each} from file_tags ft join files f on f.id=ft.file where f.binned is null and f.hidden=0 group by ft.tag"):
        if r[1]:
            counts[r[0]] = r[1]
        for i, top in enumerate(tops):
            if r[2 + i]:
                away[r[0]] = away.get(r[0], 0) + r[2 + i]
                where.setdefault(r[0], set()).add(os.path.basename(top.rstrip("/")))
    rules = {}
    for r in db.execute("select id, name, tag, exts, words, every from rules"):
        rules.setdefault(r["tag"], []).append({"id": r["id"], "name": r["name"], "when": rule_words(r)})
    tags = []
    for t in db.execute("select * from tags order by parent is not null, pos, name"):
        tags.append({"id": t["id"], "name": t["name"], "color": t["color"], "parent": t["parent"] or 0,
                     "exts": t["exts"], "count": counts.get(t["id"], 0), "smart": t["smart"], "source": t["source"] or "",
                     "away": away.get(t["id"], 0), "awayOn": sorted(where.get(t["id"], ())),
                     "rules": rules.get(t["id"], [])})
    return tags


def rule_words(r):
    parts = []
    if r["exts"]:
        exts = r["exts"].split()
        parts.append("Name ends with " + " ".join("." + e for e in exts[:8]) + (" …" if len(exts) > 8 else ""))
    if r["words"]:
        parts.append("name has " + " or ".join(f"“{w}”" for w in r["words"].split()))
    return (", and " if r["every"] else ", or ").join(parts) or "Every file"


def file_row(db, r, tagmap):
    return {"id": r["id"], "name": r["name"], "ext": r["ext"], "kind": r["kind"], "size": r["size"], "mtime": r["mtime"],
            "score": r["score"], "last": r["last"] or 0, "thumb": r["thumb"] or "", "path": r["path"],
            "runs": not r["binned"] and programs.is_script(r["path"], r["size"], r["mtime"]),
            "tags": tagmap.get(r["id"], []), "binned": r["binned"] or 0, "origin": r["origin"] or ""}


def tags_of(db, ids):
    out = {}
    if not ids:
        return out
    q = f"""select ft.file, t.id, t.name, t.color, t.parent, ft.source from file_tags ft join tags t on t.id=ft.tag
            where ft.file in ({",".join("?" * len(ids))}) order by t.parent is not null, t.pos"""
    for r in db.execute(q, ids):
        out.setdefault(r["file"], []).append({"id": r["id"], "name": r["name"], "color": r["color"], "source": r["source"], "sub": bool(r["parent"])})
    return out


def fts_query(text, near=None):
    """Each word typed, as the start of a word; near gives other words that count too."""
    words = re.findall(r"\w+", text, re.UNICODE)
    parts = []
    for w in words:
        alts = (near or {}).get(w.lower(), [])
        parts.append("(" + " OR ".join([f'"{w}"*'] + [f'"{a}"' for a in alts]) + ")" if alts else f'"{w}"*')
    return " AND ".join(parts)


_looks = {"n": -1, "vectors": {}}


def picture_fits(db, query):
    """Pictures that show what was typed: {id: fit}. Empty without the picture model."""
    if not setting(db, "see") or not see.ready():
        return {}
    vectors = look_vectors(db)
    floor = SENSITIVITY[max(0, min(4, int(setting(db, "reading") or 0)))]["look"]
    try:
        return see.search(query, vectors, floor)
    except Exception:
        return {}


def look_vectors(db):
    import numpy as np
    n = db.execute("select count(*), max(rowid) from looks").fetchone()
    if tuple(n) != _looks["n"]:
        _looks["vectors"] = {r[0]: np.frombuffer(r[1], dtype=np.float32) for r in db.execute(
            "select l.file, l.vec from looks l join files f on f.id=l.file where f.binned is null")}
        _looks["n"] = tuple(n)
    return _looks["vectors"]


def look_alike(db, fid, floor=0.76, most=120):
    """Pictures that look like this one: {id: how alike, 0 to 1}, this one first."""
    try:
        import numpy as np
    except ImportError:
        return {}
    vecs = look_vectors(db)
    if fid not in vecs:
        return {}
    ids = list(vecs)
    sims = np.stack([vecs[i] for i in ids]) @ vecs[fid]
    out = {fid: 1.0}
    for i in np.argsort(-sims)[:most]:
        if ids[i] != fid and sims[i] >= floor:
            out[ids[i]] = float(sims[i])
    return out


def typo_words(db, text):
    """Words typed that start no word Files Plus knows ("fnal"): the known words they were likely
    meant to be ("final"). Only words of 4 letters or more, and only close ones."""
    import difflib
    out = {}
    for w in re.findall(r"\w+", text.lower(), re.UNICODE):
        if len(w) < 4 or w.isdigit():
            continue
        if db.execute("select 1 from words_known where term >= ? and term < ? limit 1", (w, w + "\uffff")).fetchone():
            continue
        # likely words start with the same letter and are about as long
        pool = [r[0] for r in db.execute("select term from words_known where term >= ? and term < ? and length(term) between ? and ?",
                                         (w[0], w[0] + "\uffff", len(w) - 2, len(w) + 3))]
        found = difflib.get_close_matches(w, pool, n=3, cutoff=0.75)
        if found:
            out[w] = found
    return out


def near_words(db, text):
    """Words read in pictures that nearly match the words typed, as sensitive as the setting says."""
    cutoff = SENSITIVITY[max(0, min(4, int(setting(db, "reading") or 0)))]["near"]
    if not cutoff:
        return {}
    import difflib
    vocab = [r[0] for r in db.execute("select word from seen_words")]
    out = {}
    for w in re.findall(r"\w+", text.lower(), re.UNICODE):
        if len(w) >= 4:
            out[w] = [m for m in difflib.get_close_matches(w, vocab, n=6, cutoff=cutoff) if m != w and not m.startswith(w)]
    return out


def descendants(db, tag):
    ids, todo = {tag}, [tag]
    while todo:
        kids = [r[0] for r in db.execute("select id from tags where parent=?", (todo.pop(),))]
        ids.update(kids)
        todo += kids
    return ids


def tag_called(db, name):
    """The tag called this, any case, "image" for "Images" too: (sql, args, its name) for a search."""
    low = name.lower()
    names = [low, low + "s", low[:-1] if low.endswith("s") and len(low) > 3 else low]
    for n in dict.fromkeys(names):
        found = db.execute("select id, name from tags where lower(name)=? order by parent is not null, id", (n,)).fetchall()
        if found:
            ids = set().union(*(descendants(db, r["id"]) for r in found))
            return f"f.id in (select file from file_tags where tag in ({','.join('?' * len(ids))}))", list(ids), found[0]["name"]
    return None


def list_files(db, req):
    view0 = req.get("view") or ""
    drives(db)
    # A folder shows what is right in it, with the folders inside to go into; searching or picking tags
    # in it looks through everything inside.
    level = view0.startswith("folder:") and req.get("level", True) and not (req.get("query") or "").strip() and not req.get("tags")
    dots = bool(setting(db, "showDots"))
    subfolders = level_of(db, view0[7:], dots) if level else None
    where, args = [], []
    hid = hidden_tag(db, make=False)
    if hid and hid in [int(t) for t in req.get("tags") or []]:
        dots = True  # the .hidden tag shows its files wherever it's picked
    for tag in req.get("tags") or []:
        ids = descendants(db, int(tag))
        where.append(f"f.id in (select file from file_tags where tag in ({','.join('?' * len(ids))}))")
        args += list(ids)
    view = req.get("view") or "all"
    bin_too = bool(req.get("bin"))
    if view == "bin":
        where.append("f.binned is not null")
    elif view == "hidden":
        where.append(SHOWN_HIDDEN)
    elif not bin_too:
        where.append(LIVE_DOTS if dots and (view.startswith("folder:") or hid and hid in [int(t) for t in req.get("tags") or []]) else LIVE)
    if view == "untagged":
        where.append("f.id not in (select file from file_tags)")
    elif view == "recent":
        where.append("f.last is not null")
    elif view.startswith("folder:"):  # "show in folder": everything kept in it
        where.append("(f.path like ? escape '\\')")
        args.append(view[7:].rstrip("/").replace("\\", "\\\\").replace("%", "\\%").replace("_", "\\_") + "/%")
        if level:
            where.append("(f.path not like ? escape '\\')")
            args.append(args[-1] + "/%")
    elif view.startswith("group:"):
        where.append("f.id in (select file from group_files where grp=?)")
        args.append(int(view[6:]))
    alike = {}
    if view.startswith("like:"):  # pictures that look like this one, most alike first
        alike = look_alike(db, int(view[5:]))
        where.append(f"f.id in ({','.join(map(str, alike)) or '0'})")
    exts = [e.lower() for e in req.get("exts") or []]  # a file picker's filter: only these endings
    if exts and "*" not in exts:
        where.append(f"f.ext in ({','.join('?' * len(exts))})")
        args += exts
    query = (req.get("query") or "").strip()
    snippets = {}
    said = phrase.understand_all(query, lambda name: tag_called(db, name)) if query and req.get("phrases", True) else None
    if said and (said["chips"] or phrase.parts(query) is not None):  # "pdf from last week": the parts understood are filters
        for sql, a in said["where"]:
            where.append(sql)
            args += a
        query = said["rest"]
    # Words of one or two letters ("c", "my") count only when nothing longer was typed, and then as the
    # start of a word in names. As the start of any word inside the files read, "c" took 90 s with
    # 130,000 files, and found most of them; it's what is asked first while a longer word is typed.
    words = re.findall(r"\w+", query, re.UNICODE)
    short = [w.lower() for w in words if len(w) < 3]
    if short:
        query = " ".join(w for w in words if len(w) >= 3)
        if not query:
            for w in short:
                where.append("word_start(f.name, ?)")
                args.append(w)
    typos = typo_words(db, query) if query else {}
    near = near_words(db, query) if query else {}
    for w, alts in typos.items():
        near[w] = near.get(w, []) + [a for a in alts if a not in near.get(w, [])]
    fits = picture_fits(db, query) if query else {}
    if query:
        fq = fts_query(query, near)
        if not fq:
            return {"files": [], "total": 0}
        if fits:  # pictures that show what was typed count too
            where.append(f"(f.id in (select rowid from words where words match ?) or f.id in ({','.join(map(str, fits))}))")
        else:
            where.append("f.id in (select rowid from words where words match ?)")
        args.append(fq)
    how = req.get("sort")
    if said and said["sort"] and how in (None, "", "prominence"):
        how = said["sort"]
    sort = {"prominence": "f.score desc, f.last desc, f.mtime desc", "name": "f.name collate nocase",
            "opened": "f.last is null, f.last desc", "modified": "f.mtime desc", "oldest": "f.mtime",
            "size": "f.size desc"}.get(how, "f.score desc, f.last desc, f.mtime desc")
    if view == "bin":
        sort = "f.binned desc"
    elif bin_too:
        sort = "f.binned is not null, " + sort  # what is in the bin comes after everything else
    clause = (" where " + " and ".join(where)) if where else ""
    total = db.execute(f"select count(*) from files f{clause}", args).fetchone()[0]
    if alike and not req.get("sort"):
        sort = "case f.id " + " ".join(f"when {i} then {n}" for n, i in enumerate(alike)) + " end"
    rows = db.execute(f"select f.* from files f{clause} order by {sort} limit ? offset ?",
                      args + [int(req.get("limit") or 200), int(req.get("offset") or 0)]).fetchall()
    ids = [r["id"] for r in rows]
    tagmap = tags_of(db, ids)
    files = [file_row(db, r, tagmap) for r in rows]
    if short and not query:
        for f in files:
            f["found"] = "name"
    if query and ids:
        # How each was found: by its name, by words inside it, or by words in the picture
        fq = fts_query(query, near)
        named = {r[0] for r in db.execute(f"select rowid from words where words match ? and rowid in ({','.join('?' * len(ids))})",
                                          ["name : (" + fts_query(query, typos) + ")"] + ids)}
        for r in db.execute(f"select rowid, snippet(words, 1, '[[', ']]', '…', 14) from words where words match ? and rowid in ({','.join('?' * len(ids))})",
                            ["body : (" + fq + ")"] + ids):
            snippets[r[0]] = r[1]
        for f in files:
            f["found"] = "name" if f["id"] in named else ("picture" if f["kind"] == "image" else "words")
            if f["id"] in snippets:
                f["snippet"] = " ".join(snippets[f["id"]].split())
            elif f["id"] in fits:
                f["snippet"] = "It looks like what you searched for"
    for f in files:
        if f["id"] in alike:
            a = alike[f["id"]]
            f["alike"] = a
            f["snippet"] = "This picture" if f["id"] == int(view[5:]) else \
                "Looks the same" if a >= 0.96 else "Very alike" if a >= 0.88 else "Alike" if a >= 0.82 else "A bit alike"
    max_score = db.execute("select max(score) from files").fetchone()[0] or 1
    out = {"files": files, "total": total, "most": max_score, "sorted": how or "prominence", "dots": dots}
    if view == "bin" and not (req.get("query") or "").strip() and not req.get("tags"):
        out["subfolders"] = binned_folders(db)
    if subfolders is not None:
        out["subfolders"] = subfolders
        d = drive_of(view0[7:])
        if d:
            out["drive"] = {"mount": d, "name": os.path.basename(d)}
    if said and said["chips"]:
        out["chips"] = said["chips"]
    if typos:
        out["typos"] = {w: a[0] for w, a in typos.items()}
    if view != "bin" and not bin_too and (query or req.get("tags")):
        # How many more the same search finds in the recycle bin
        loose = [w for w in where if w != LIVE] + ["f.binned is not null"]
        out["inBin"] = db.execute("select count(*) from files f where " + " and ".join(loose), args).fetchone()[0]
    return out


def content_hash(db, r):
    """What is in a file, as a short fingerprint, kept until the file changes. Big files: their
    start, middle and end, which is enough to tell copies apart in practice."""
    import hashlib
    key = f"{r['mtime']}:{r['size']}:"
    if r["hash"] and r["hash"].startswith(key):
        return r["hash"][len(key):]
    h = hashlib.sha1()
    try:
        with open(r["path"], "rb") as f:
            if r["size"] <= 64 * MB_:
                for chunk in iter(lambda: f.read(1 << 20), b""):
                    h.update(chunk)
            else:
                for at in (0, r["size"] // 2, r["size"] - (4 << 20)):
                    f.seek(at)
                    h.update(f.read(4 << 20))
    except OSError:
        return None
    d = h.hexdigest()
    db.execute("update files set hash=? where id=?", (key + d, r["id"]))
    return d


MB_ = 1 << 20


def space(db):
    """Where space can be won back: copies of one file, pictures that look the same, big files never
    opened, old downloads never opened, and the recycle bin."""
    disk = shutil.disk_usage(HOME)
    # Folders left alone (Minecraft instances that each need their own copy of a mod): nothing in them
    # is suggested, and a file in one is no copy of a file elsewhere
    alone = [f.rstrip("/") + "/" for f in setting(db, "spaceSkip") or []]
    # (plain SQL: a Python call for each of a million files takes long)
    LIVE = globals()["LIVE"] + "".join(" and substr(f.path, 1, %d) <> '%s'" % (len(a), a.replace("'", "''")) for a in alone)
    out = {"free": disk.free, "total": disk.total, "skip": [{"path": f.rstrip("/"), "short": tilde(f.rstrip("/"))} for f in alone]}
    tagmap = lambda ids: tags_of(db, ids)

    # Copies: same size, then same fingerprint. Keep the one used most (or the oldest), suggest the rest.
    copies = []
    sizes = [x[0] for x in db.execute(f"select size from files f where {LIVE} and kind<>'folder' and size >= 4096 group by size having count(*) > 1 order by size desc limit 400")]
    by_size = {}  # one look through the files for all those sizes (one each took ~20 s with 130,000 files)
    if sizes:
        for r in db.execute(f"select * from files f where {LIVE} and size in ({','.join('?' * len(sizes))})", sizes).fetchall():
            by_size.setdefault(r["size"], []).append(r)
    for size in sizes:
        same = {}
        for r in by_size.get(size, []):
            d = content_hash(db, r)
            if d:
                same.setdefault(d, []).append(r)
        for group in same.values():
            if len(group) > 1:
                group.sort(key=lambda r: (-r["score"], r["mtime"]))
                ids = [r["id"] for r in group]
                tm = tagmap(ids)
                copies.append({"size": size, "keep": ids[0], "files": [file_row(db, r, tm) for r in group], "wins": size * (len(group) - 1)})
    copies.sort(key=lambda c: -c["wins"])
    out["copies"] = copies[:60]

    # Pictures that look the same (another size or format of one picture)
    same_look = []
    try:
        import numpy as np
        vecs = look_vectors(db)
        ids = list(vecs)
        if alone:
            still = {r[0] for r in db.execute(f"select id from files f where {LIVE}")}
            ids = [i for i in ids if i in still]
        if 1 < len(ids) <= 20000:
            m = np.stack([vecs[i] for i in ids])
            seen = set()
            exact = {i for c in copies for i in (f["id"] for f in c["files"])}
            for a in range(len(ids)):
                if ids[a] in seen:
                    continue
                sims = m[a + 1:] @ m[a] if a + 1 < len(ids) else np.zeros(0)
                near = [ids[a + 1 + j] for j in np.nonzero(sims >= 0.965)[0] if ids[a + 1 + j] not in seen]
                if near:
                    group = [ids[a]] + near
                    if set(group) <= exact:
                        continue
                    seen.update(group)
                    rs = db.execute(f"select * from files where id in ({','.join(map(str, group))})").fetchall()
                    rs = sorted(rs, key=lambda r: (-r["score"], -r["size"]))
                    tm = tagmap([r["id"] for r in rs])
                    same_look.append({"keep": rs[0]["id"], "files": [file_row(db, r, tm) for r in rs], "wins": sum(r["size"] for r in rs[1:])})
    except ImportError:
        pass
    same_look.sort(key=lambda c: -c["wins"])
    out["alike"] = same_look[:40]

    month = time.time() - 30 * 86400
    big = db.execute(f"select * from files f where {LIVE} and last is null and size >= ? and mtime < ? order by size desc limit 40", (100 * MB_, month)).fetchall()
    tm = tagmap([r["id"] for r in big])
    out["big"] = [file_row(db, r, tm) for r in big]
    old = db.execute(f"select * from files f where {LIVE} and last is null and path like ? escape '\\' and mtime < ? order by size desc limit 60",
                     (phrase._like(os.path.join(HOME, "Downloads")), time.time() - 90 * 86400)).fetchall()
    tm = tagmap([r["id"] for r in old])
    out["downloads"] = [file_row(db, r, tm) for r in old]
    b = db.execute("select count(*), coalesce(sum(size), 0) from files where binned is not null").fetchone()
    out["bin"] = {"count": b[0], "size": b[1], "days": setting(db, "binDays")}
    return out


# What Files Plus shows itself (as FilesLook.viewer does): any other kind of file is opened in an
# app on the computer that says it opens it.
VIEW_TEXT = set("""py pyw js mjs cjs jsx ts tsx c h cpp cc cxx hpp hh cs rs go java kt kts swift php rb lua sh bash zsh fish
    qml html htm css scss sass less json jsonc yaml yml toml ini conf sql txt log csv tsv xml svg tscn gd cfg desktop service""".split())
RAW_PICTURES = {"heic", "heif", "raw", "cr2", "cr3", "nef", "arw", "dng", "orf", "rw2"}
VIEW_DOCS = {"docx", "odt", "xlsx", "ods", "pptx", "odp", "epub"}
RUNS = {"exe", "msi", "appimage", "run", "bin", "jar", "com", "bat", "cmd", "x86_64"}  # never started by a double click


STARTS = ("program", "appimage", "script")  # opened: Files Plus asks whether to run them


def looks_like_text(path):
    try:
        with open(path, "rb") as f:
            head = f.read(8192)
    except OSError:
        return False
    if b"\0" in head:
        return False
    if len(head) == 8192:  # it may stop part way through a letter
        cut = head.rfind(b"\n")
        head = head[:cut] if cut > 0 else head[:-4]
    try:
        head.decode("utf-8")
    except UnicodeDecodeError:
        return False
    return True


def program_of(db, path):
    """What Files Plus offers for a file that is a program: {"kind", "why", "name", "added", "known"}, or
    None for any other file. known: run or put in the Start menu before, so it isn't asked about again."""
    what = programs.look(path)
    if not what["kind"]:
        return None
    try:
        st = os.stat(path)
    except OSError:
        return None
    added = bool(programs.shortcut_of(path))
    return dict(what, name=programs.nice_name(path), file=os.path.basename(path), added=added,
                known=added or (setting(db, "ranPrograms") or {}).get(path) == [st.st_size, int(st.st_mtime)])


def view_of(path, ext, kind, size, meta=None):
    """How Files Plus shows a file: "image", "video", "audio", "pdf", "markdown", "document", "text",
    or "" when it can't. META is what the indexer found ("plain": words, for a file of no known kind)."""
    if kind == "image" and ext not in RAW_PICTURES:
        return "image"
    if kind in ("video", "audio"):
        return kind
    if ext == "pdf":
        return "pdf"
    if ext in ("md", "markdown"):
        return "markdown"
    if ext in VIEW_DOCS:
        return "document"
    if ext in VIEW_TEXT:
        return "text"
    if kind == "other" and (size or 0) < 2_000_000:
        plain = (meta or {}).get("plain")
        return "text" if (plain if plain is not None else looks_like_text(path)) else ""
    return ""


def file_details(db, fid):
    r = db.execute("select * from files where id=?", (fid,)).fetchone()
    if not r:
        return None
    out = file_row(db, r, tags_of(db, [fid]))
    out["view"] = view_of(r["path"], r["ext"], r["kind"], r["size"], json.loads(r["meta"] or "{}")) if not r["binned"] else ""
    out["meta"] = json.loads(r["meta"] or "{}")
    out["program"] = program_of(db, r["path"]) if not r["binned"] else None
    out["sets"] = not r["binned"] and not out["program"] and programs.look(r["path"])["sets"]
    out["seen"] = r["seen"] or ""
    out["read"] = r["state"]
    out["uses"] = {k: n for k, n in db.execute("select kind, count(*) from events where file=? group by kind", (fid,))}
    out["links"] = links_of(db, fid)
    out["groups"] = [{"id": g["id"], "name": g["name"], "count": g["n"]} for g in db.execute(
        "select g.id, g.name, (select count(*) from group_files where grp=g.id) as n from groups g join group_files gf on gf.grp=g.id where gf.file=?", (fid,))]
    out["most"] = db.execute("select max(score) from files").fetchone()[0] or 1
    out["looked"] = bool(db.execute("select 1 from looks where file=?", (fid,)).fetchone())
    return out


def links_of(db, fid):
    out = []
    for l in db.execute("""select l.*, f.id as fid, f.name, f.kind, f.ext, f.thumb from links l
                           join files f on f.id = (case when l.a=? then l.b else l.a end)
                           where (l.a=? or l.b=?) and l.state<>'removed' order by l.source='smart', f.score desc""", (fid, fid, fid)):
        out.append({"id": l["fid"], "name": l["name"], "kind": l["kind"], "ext": l["ext"], "thumb": l["thumb"] or "",
                    "note": l["note"], "source": l["source"], "state": l["state"]})
    return out


# ---------------------------------------------------------------------------------- copy and paste

CUT = os.path.join(RUNTIME, "awl-files-cut")  # the files cut (Ctrl+X): the clipboard only says which, not that they should move


def free_name(folder, name, whole=False):
    """Where a file goes in a folder: a name already there gets " (2)" (before its ending; `whole`:
    a folder's name, which has none)."""
    new, n = os.path.join(folder, name), 2
    stem, ext = (name, "") if whole else os.path.splitext(name)
    while os.path.lexists(new):
        new, n = os.path.join(folder, f"{stem} ({n}){ext}"), n + 1
    return new


def clip_set(paths, cut):
    """Puts files on the clipboard, for any app to paste. Cut: Files Plus moves them when it pastes."""
    uris = "\r\n".join("file://" + urllib.parse.quote(p) for p in paths) + "\r\n"
    # wl-copy stays running to hand them out: nothing of it may hold on to our pipes
    if subprocess.run(["wl-copy", "-t", "text/uri-list"], input=uris.encode(), stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=5).returncode:
        return {"error": "The clipboard isn't there."}
    os.makedirs(RUNTIME, exist_ok=True)
    if cut:
        with open(CUT, "w") as f:
            f.write(uris)
    elif os.path.exists(CUT):
        os.remove(CUT)
    return {"ok": True, "count": len(paths)}


def clip_get():
    """The files on the clipboard, from Files Plus or any other app, and whether they were cut."""
    def take(kind):
        return subprocess.run(["wl-paste", "-n", "-t", kind], capture_output=True, timeout=5).stdout.decode(errors="replace")
    kinds = subprocess.run(["wl-paste", "-l"], capture_output=True, text=True, timeout=5).stdout.split("\n")
    cut = False
    if "text/uri-list" in kinds:
        text = take("text/uri-list")
        try:
            with open(CUT, newline="") as f:
                cut = f.read().split() == text.split()
        except OSError:
            pass
        if "application/x-kde-cutselection" in kinds:  # Dolphin
            cut = cut or take("application/x-kde-cutselection").strip() == "1"
    else:
        text = ""
    if "x-special/gnome-copied-files" in kinds:  # Nautilus and others like it
        gnome = take("x-special/gnome-copied-files").split("\n")
        cut = cut or gnome[0].strip() == "cut"
        text = text or "\n".join(gnome[1:])
    paths = []
    for line in text.splitlines():
        url = urllib.parse.urlparse(line.strip())
        if url.scheme == "file" and url.netloc in ("", "localhost"):
            path = os.path.normpath(urllib.parse.unquote(url.path))
            if path not in paths:
                paths.append(path)
    return paths, cut


def copy_one(old, new):
    """A file or a whole folder copied; one that didn't get all the way isn't left behind."""
    try:
        if os.path.isdir(old) and not os.path.islink(old):
            shutil.copytree(old, new, symlinks=True)
        else:
            shutil.copy2(old, new, follow_symlinks=False)
    except (OSError, shutil.Error):
        if os.path.isdir(new) and not os.path.islink(new):
            shutil.rmtree(new, ignore_errors=True)
        elif os.path.lexists(new):
            os.remove(new)
        raise


def why_not(e):
    if isinstance(e, shutil.Error) and e.args and isinstance(e.args[0], list) and e.args[0]:
        return str(e.args[0][0][2])
    return getattr(e, "strerror", None) or str(e)


def paste(db, folder):
    """Ctrl+V: the clipboard's files copied into folder, or moved there when they were cut."""
    folder = os.path.abspath(os.path.expanduser(folder or ""))
    if not os.path.isdir(folder):
        return {"error": "That folder isn't there."}
    paths, cut = clip_get()
    if not paths:
        return {"error": "No files on the clipboard: copy some first."}
    done, moved, skipped, problems, pairs = [], [], 0, [], []
    for old in paths:
        name = os.path.basename(old)
        if not name or not os.path.lexists(old):
            problems.append(f"{name or old}: it isn't there any more")
            continue
        if os.path.isdir(old) and not os.path.islink(old) and (folder + "/").startswith(old + "/"):
            problems.append(f"{name}: a folder can't go inside itself")
            continue
        if cut and os.path.dirname(old) == folder:
            skipped += 1
            continue
        whole = os.path.isdir(old) and not os.path.islink(old)
        if cut and whole and (why := keep_watched(db, old)):
            problems.append(why)
            continue
        new = free_name(folder, name, whole)
        try:
            if not cut:
                copy_one(old, new)
            else:
                carry(old, new)
                moved += move(db, old, new)  # keeps tags, links and prominence
                if whole:
                    follow_folder(db, old, new)
                pairs.append((old, new))
        except (OSError, shutil.Error) as e:
            problems.append(f"{name}: {why_not(e)}")
            continue
        done.append(new)
    if moved:
        apply_rules(db, moved)
    if pairs:
        undoable("moving " + count_of(len(pairs), "file"), put_back(pairs))
    elif done:
        undoable("pasting " + count_of(len(done), "file"), bin_again(done))
    if cut and done and not problems:  # moved: pasting again would find nothing
        subprocess.run(["wl-copy", "--clear"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=5)
        if os.path.exists(CUT):
            os.remove(CUT)
    return {"ok": not problems, "count": len(done), "paths": done, "cut": cut, "skipped": skipped, "folder": tilde(folder),
            "error": "Couldn't paste " + ", ".join(problems) if problems else ""}


# ------------------------------------------------------------------- archives, new files and folders

def seen_now(db, paths):
    """Files just made, in the list at once with their tags (the watcher would find them a moment later)."""
    ids, read = [], [f.rstrip("/") + "/" for f in folders(db)]
    for path in paths:
        if not any(path.startswith(f) for f in read):
            continue  # a folder that isn't read: its files are added when it's looked at
        found = walk([path]) if os.path.isdir(path) else [(path, None)] if wanted(os.path.basename(path)) else []
        for p, st in found:
            try:
                ids.append(upsert(db, p, st)[0])
            except sqlite3.IntegrityError:
                pass  # the watcher added it at the same moment
    ids = [i for i in ids if i]
    if ids:
        apply_rules(db, ids)


def extract(db, req):
    """Unpacks archives, each beside itself or all into one folder."""
    out, locked, problems, left_out = [], [], [], 0
    folder = os.path.abspath(os.path.expanduser(req["folder"])) if req.get("folder") else ""
    if folder and not os.path.isdir(folder):
        return {"error": "That folder isn't there."}
    for path in req.get("paths") or []:
        try:
            new, n = archive.unpack(path, folder or os.path.dirname(path), free_name, req.get("password") or "")
        except archive.Problem as e:
            if e.locked:
                locked.append(path)
            problems.append((path, str(e)))
            continue
        except OSError as e:
            problems.append((path, why_not(e) + "."))
            continue
        out.append(new)
        left_out += n
    if out:
        seen_now(db, out)
        undoable("extracting " + count_of(len(out), "archive"), bin_again(out))
    return {"ok": not problems, "count": len(out), "paths": out, "folder": os.path.dirname(out[0]) if out else "",
            "isFolder": len(out) == 1 and os.path.isdir(out[0]), "locked": locked, "leftOut": left_out,
            "error": " ".join(f"{os.path.basename(p)}: {e}" for p, e in problems)}


def compress(db, req):
    """A zip of files and folders, beside them. Several: named after the folder they're in."""
    paths = [os.path.abspath(p) for p in req.get("paths") or []]
    if not paths:
        return {"error": "Choose something to zip first."}
    folder = os.path.dirname(paths[0])
    if len(paths) > 1:
        name = os.path.basename(folder) or "Files"
    else:
        name = os.path.basename(paths[0]) if os.path.isdir(paths[0]) else os.path.splitext(os.path.basename(paths[0]))[0]
    try:
        new, left_out = archive.pack(paths, folder, name.lstrip(".") or "Files", free_name)
    except archive.Problem as e:
        return {"error": str(e)}
    seen_now(db, [new])
    undoable("making a zip", bin_again([new]))
    return {"ok": True, "path": new, "folder": folder, "leftOut": left_out}


def good_name(name):
    name = (name or "").strip().replace("/", "-")
    if name in ("", ".", ".."):
        raise ValueError("It needs a name.")
    if len(os.fsencode(name)) > 255:
        raise ValueError("That name is too long.")
    return name


def new_item(db, req):
    """A new folder or an empty text file."""
    folder = os.path.abspath(os.path.expanduser(req.get("folder") or ""))
    if not os.path.isdir(folder):
        return {"error": "That folder isn't there."}
    try:
        name = good_name(req.get("name"))
        text = req.get("kind") == "text"
        if text and "." not in name.strip("."):
            name += ".txt"
        path = os.path.join(folder, name)
        if os.path.lexists(path):
            return {"error": f"There's already something called {name} here."}
        if text:
            with open(path, "x"):
                pass
            seen_now(db, [path])
        else:
            os.mkdir(path)
    except (OSError, ValueError) as e:
        return {"error": f"Couldn't make it: {why_not(e)}"}
    undoable("making " + name, bin_again([path]))
    return {"ok": True, "path": path}


def rename_folder(db, req):
    old = os.path.abspath(req.get("folder") or "")
    if not os.path.isdir(old):
        return {"error": "That folder isn't there any more."}
    why = keep_watched(db, old)
    if why:
        return {"error": why}
    try:
        new = os.path.join(os.path.dirname(old), good_name(req.get("name")))
        if new == old:
            return {"ok": True, "path": new}
        if os.path.lexists(new):
            return {"error": "Something there already has that name."}
        os.rename(old, new)
    except (OSError, ValueError) as e:
        return {"error": f"Couldn't rename it: {why_not(e)}"}
    ids = move(db, old, new)
    follow_folder(db, old, new)
    if ids:
        apply_rules(db, ids)
    undoable("renaming " + os.path.basename(old), put_back([(old, new)]))
    return {"ok": True, "path": new}


def about_folder(path):
    """How much is in a folder, everything counted. A huge one: what could be counted in 6 seconds."""
    path = os.path.abspath(path)
    size, files, subs, more, start = 0, 0, 0, False, time.monotonic()
    for top, dirs, names in os.walk(path):
        subs += len(dirs)
        for name in names:
            try:
                size += os.lstat(os.path.join(top, name)).st_size
                files += 1
            except OSError:
                pass
        if time.monotonic() - start > 6:
            more = True
            break
    try:
        changed = os.stat(path).st_mtime
    except OSError:
        return {"error": "That folder isn't there any more."}
    return {"path": path, "size": size, "files": files, "folders": subs, "more": more, "changed": changed}


# What changes the tags of files: after these, the tags kept on drives are written again
TAG_CHANGES = {"extract", "zip", "new", "folder-rename", "folder-bin", "undo", "tag-save", "tag-delete", "tag-file", "suggestion", "rename", "move", "paste", "bin", "recover", "forget-for-good"}


ENGINE_COUNTS = None  # (when, counts) for the engine page (answer_one, "engine")


def answer(db, req):
    out = answer_one(db, req)
    if req.get("cmd") in TAG_CHANGES or req.get("cmd") == "drive-save":
        try:
            write_all_drive_tags(db)
        except Exception as e:
            print(f"files: the tags on a drive couldn't be written: {e}", file=sys.stderr)
        try:
            programs.check()  # one that was deleted, or is back
        except OSError:
            pass
    return out


def answer_one(db, req):
    cmd = req.get("cmd")
    drives(db)  # which drives are unplugged: their files stay out of sight
    if cmd == "drive-save":  # before a drive is ejected (drives.py)
        return {"ok": True}
    if cmd == "list":
        return list_files(db, req)
    if cmd == "file":
        return {"file": file_details(db, int(req["file"]))}
    if cmd == "tags":
        untagged = db.execute("select count(*) from files where binned is null and hidden=0 and id not in (select file from file_tags)").fetchone()[0]
        groups = [{"id": g[0], "name": g[1], "count": g[2]} for g in db.execute(
            "select g.id, g.name, count(gf.file) from groups g left join group_files gf on gf.grp=g.id group by g.id order by g.name")]
        return {"tags": tag_tree(db), "all": db.execute("select count(*) from files where binned is null and hidden=0").fetchone()[0], "untagged": untagged,
                "recent": db.execute("select count(*) from files where last is not null and binned is null").fetchone()[0], "groups": groups,
                "bin": db.execute("select count(*) from files where binned is not null").fetchone()[0],
                "hidden": db.execute("select count(*) from files where binned is null and hidden=1 and path not like '%/.%'").fetchone()[0]}
    if cmd == "tag-save":
        tid = req.get("tag")
        parent = req.get("parent") or None
        if tid:
            if parent and int(parent) in descendants(db, int(tid)):
                return {"error": "A tag can't sit inside itself."}
            db.execute("update tags set name=?, color=?, parent=?, exts=? where id=?",
                       (req["name"].strip(), req["color"], parent, req.get("exts", ""), tid))
        else:
            pos = db.execute("select coalesce(max(pos), 0) + 1 from tags where parent is ?", (parent,)).fetchone()[0]
            tid = db.execute("insert into tags(name, color, parent, exts, pos) values(?,?,?,?,?)",
                             (req["name"].strip(), req.get("color") or COLORS[pos % len(COLORS)], parent, req.get("exts", ""), pos)).lastrowid
        apply_rules(db)
        return {"tag": tid}
    if cmd == "tag-delete":
        db.execute("delete from tags where id=?", (req["tag"],))
        return {"ok": True}
    if cmd == "tag-file":
        files = req.get("files") or [req["file"]]
        for f in files:
            if req.get("on"):
                db.execute("insert into file_tags(file, tag, source) values(?,?, 'you') on conflict do update set source='you'", (f, req["tag"]))
                db.execute("delete from blocked where file=? and tag=?", (f, req["tag"]))
            else:
                src = db.execute("select source from file_tags where file=? and tag=?", (f, req["tag"])).fetchone()
                db.execute("delete from file_tags where file=? and tag=?", (f, req["tag"]))
                if src and src[0] in ("rule", "drive"):
                    db.execute("insert or ignore into blocked(file, tag) values(?,?)", (f, req["tag"]))
        return {"ok": True}
    if cmd == "rules":
        out = []
        for r in db.execute("""select r.*, t.name as tagname, t.color from rules r join tags t on t.id=r.tag order by r.pos, r.id"""):
            n = db.execute("select count(*) from file_tags where tag=? and source='rule'", (r["tag"],)).fetchone()[0]
            out.append({"id": r["id"], "name": r["name"], "tag": r["tag"], "tagName": r["tagname"], "color": r["color"],
                        "exts": r["exts"], "words": r["words"], "folder": r["folder"], "kinds": bool(r["kinds"]),
                        "enabled": bool(r["enabled"]), "every": bool(r["every"]), "when": rule_words(r), "made": r["made"], "tagged": n})
        return {"rules": out, "suggestions": suggestions(db, "tag")}
    if cmd == "rule-preview":
        rule = {"tag": 0, "exts": set(norm_exts(req.get("exts", "")).split()), "words": [w.lower() for w in req.get("words", "").split()], "every": req.get("every"),
                "folder": os.path.expanduser(req.get("folder") or ""), "kinds": 0, "kids": []}
        n = missing = 0
        tag = req.get("tag")
        have = {r[0] for r in db.execute("select file from file_tags where tag=?", (tag,))} if tag else set()
        for r in db.execute("select id, path, name, ext from files"):
            if rule_matches(rule, r["path"], r["name"], r["ext"]):
                n += 1
                missing += r["id"] not in have
        return {"matches": n, "missing": missing}
    if cmd == "rule-save":
        fields = (req["name"].strip() or "New rule", req["tag"], norm_exts(req.get("exts", "")), req.get("words", "").strip(),
                  req.get("folder", "").strip(), 1 if req.get("kinds") else 0, 1 if req.get("enabled", True) else 0, 1 if req.get("every") else 0)
        if req.get("rule"):
            db.execute("update rules set name=?, tag=?, exts=?, words=?, folder=?, kinds=?, enabled=?, every=? where id=?", fields + (req["rule"],))
            rid = req["rule"]
        else:
            pos = db.execute("select coalesce(max(pos), 0) + 1 from rules").fetchone()[0]
            rid = db.execute("insert into rules(name, tag, exts, words, folder, kinds, enabled, every, made, pos) values(?,?,?,?,?,?,?,?,?,?)",
                             fields + (time.time(), pos)).lastrowid
        apply_rules(db)
        return {"rule": rid}
    if cmd == "rule-delete":
        db.execute("delete from rules where id=?", (req["rule"],))
        apply_rules(db)
        return {"ok": True}
    if cmd == "suggestion":
        return take_suggestion(db, req)
    if cmd == "link":
        a, b = sorted((int(req["a"]), int(req["b"])))
        if a == b:
            return {"error": "A file can't be linked to itself."}
        db.execute("""insert into links(a, b, note, source, state) values(?,?,?, 'you', 'kept')
                      on conflict(a, b) do update set note=excluded.note, state='kept'""", (a, b, req.get("note", "")))
        return {"ok": True}
    if cmd == "link-many":  # several files linked together: a group of them, and (for up to 12) each linked to each
        ids = sorted({int(f) for f in req.get("files") or []})
        if len(ids) < 2:
            return {"error": "Choose two files or more to link."}
        gid = req.get("group")
        if not gid:
            name = (req.get("name") or "").strip() or "Linked files"
            gid = db.execute("insert into groups(name, made, source) values(?,?, 'you')", (name, time.time())).lastrowid
        name = db.execute("select name from groups where id=?", (gid,)).fetchone()[0]
        for f in ids:
            db.execute("insert or ignore into group_files(grp, file) values(?,?)", (gid, f))
        if len(ids) <= 12:
            for i, a in enumerate(ids):
                for b in ids[i + 1:]:
                    db.execute("""insert into links(a, b, note, source, state) values(?,?,?, 'you', 'kept')
                                  on conflict(a, b) do update set state='kept'""", (a, b, name))
        return {"group": gid, "name": name}
    if cmd == "link-state":
        a, b = sorted((int(req["a"]), int(req["b"])))
        if req["state"] == "removed" and db.execute("select source from links where a=? and b=?", (a, b)).fetchone() == ("you",):
            db.execute("delete from links where a=? and b=?", (a, b))
        else:
            db.execute("update links set state=? where a=? and b=?", (req["state"], a, b))
        return {"ok": True}
    if cmd == "group-save":
        gid = req.get("group")
        if not gid:
            gid = db.execute("insert into groups(name, made, source) values(?,?, 'you')", (req["name"], time.time())).lastrowid
        elif req.get("name"):
            db.execute("update groups set name=? where id=?", (req["name"], gid))
        for f in req.get("add") or []:
            db.execute("insert or ignore into group_files(grp, file) values(?,?)", (gid, f))
        for f in req.get("remove") or []:
            db.execute("delete from group_files where grp=? and file=?", (gid, f))
        if db.execute("select count(*) from group_files where grp=?", (gid,)).fetchone()[0] == 0:
            db.execute("delete from groups where id=?", (gid,))
        return {"group": gid}
    if cmd == "links":
        fid = int(req["file"])
        return {"file": file_details(db, fid), "suggestions": group_suggestions_for(db, fid)}
    if cmd == "open":
        # Shown in Files Plus, or, when it can't show that kind of file, opened in the app the computer
        # has for it ("here": stepping through files in the viewer, which never starts an app)
        path = db.execute("select path, binned, ext, kind, size, meta from files where id=?", (req["file"],)).fetchone()
        if path and path["binned"]:
            return {"error": "It's in the recycle bin. Recover it to open it."}
        if not path:
            return {"ok": True}
        note_use(db, path[0], "here")
        program = None if req.get("here") else program_of(db, path["path"])
        if program and program["kind"] in STARTS and not (program["kind"] == "script" and program["why"]):
            return {"program": program}
        if req.get("here") or view_of(path["path"], path["ext"], path["kind"], path["size"], json.loads(path["meta"] or "{}")) or path["ext"] in RUNS or archive.end_of(path["path"]):
            return {"ok": True}
        apps, _ = apps_for(path["path"])
        if not apps:
            return {"ok": True, "noApp": True}
        subprocess.Popen(["gio", "launch", apps[0]["file"], path["path"]], stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL,
                         stderr=subprocess.DEVNULL, start_new_session=True)
        return {"outside": apps[0]["name"]}
    if cmd == "open-app":  # the Open button: in the app the computer has for it, never in Files Plus
        r = db.execute("select path, binned from files where id=?", (req["file"],)).fetchone()
        if not r:
            return {"error": "Files Plus doesn't know that file."}
        if r["binned"]:
            return {"error": "It's in the recycle bin. Recover it to open it."}
        program = program_of(db, r["path"])
        if program and program["kind"] in STARTS and not (program["kind"] == "script" and (program["why"] or req.get("read"))):
            return {"program": program}
        apps, _ = apps_for(r["path"])
        if not apps and program:
            return {"error": program["why"] or "Right-click it and choose Run in a terminal."}
        if not apps:
            return {"error": "No app on this computer says it opens this kind of file. Double-click it to look at it here."}
        note_use(db, r["path"], "here")
        subprocess.Popen(["gio", "launch", apps[0]["file"], r["path"]], stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL,
                         stderr=subprocess.DEVNULL, start_new_session=True)
        return {"app": apps[0]["name"]}
    if cmd == "program":  # for the right-click menu
        r = db.execute("select path from files where id=? and binned is null", (req["file"],)).fetchone()
        return {"program": program_of(db, r["path"]) if r else None}
    if cmd in ("run", "program-add", "program-remove"):
        r = db.execute("select path from files where id=? and binned is null", (req["file"],)).fetchone()
        if not r or not os.path.isfile(r["path"]):
            return {"error": "It isn't there any more."}
        path = r["path"]
        try:
            if cmd == "program-remove":
                programs.remove(programs.shortcut_of(path))
                return {"ok": True}
            if cmd == "program-add":
                if in_vault(path):
                    return {"error": "It's in a vault. Take it out of the vault first: the Start menu isn't locked."}
                programs.add(path, req.get("name"))
                return {"ok": True}
            if req.get("terminal"):
                out = {"ok": True, "folder": os.path.dirname(path), "line": programs.terminal_line(path)}
            else:
                out = programs.run(path, secret=in_vault(path))
        except (OSError, ValueError, subprocess.SubprocessError) as e:
            return {"error": why_not(e)}
        note_use(db, path, "here")
        if not in_vault(path):  # a vault's files aren't remembered outside it
            st = os.stat(path)
            ran = {p: v for p, v in (setting(db, "ranPrograms") or {}).items() if p != path}
            set_setting(db, "ranPrograms", dict(list(ran.items())[-199:] + [(path, [st.st_size, int(st.st_mtime)])]))
        return out
    if cmd == "apps":
        r = db.execute("select path, binned from files where id=?", (req["file"],)).fetchone()
        if not r or r["binned"]:
            return {"apps": []}
        apps, kind = apps_for(r["path"])
        return {"apps": apps, "type": kind}
    if cmd == "open-with":
        r = db.execute("select path, binned from files where id=?", (req["file"],)).fetchone()
        if not r or r["binned"]:
            return {"error": "It's in the recycle bin. Recover it to open it."}
        subprocess.Popen(["gio", "launch", req["app"], r["path"]], stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL,
                         stderr=subprocess.DEVNULL, start_new_session=True)
        return {"ok": True}
    if cmd == "places":
        return places(db, req)
    if cmd == "expect":  # the save box: tags for a file before the app writes it
        db.execute("insert or replace into expected(path, tags, at, smart) values(?,?,?,?)",
                   (req["path"], json.dumps(req.get("tags") or []), time.time(), 1 if req.get("smart") else 0))
        fid = db.execute("select id from files where path=?", (req["path"],)).fetchone()
        if fid:  # saving over a file it already has
            take_expected(db, req["path"], fid[0])
        return {"ok": True}
    if cmd == "exists":
        path = os.path.expanduser(req["path"])
        out = {"exists": os.path.exists(path), "folder": os.path.isdir(path), "smartNames": bool(setting(db, "smartNames"))}
        if out["exists"] and out["smartNames"]:  # a free stand-in name, for the save box
            name = stand_in(os.path.basename(path))
            while os.path.lexists(os.path.join(os.path.dirname(path), name)):
                name = stand_in(os.path.basename(path))
            out["standIn"] = name
        return out
    if cmd == "at":  # the file at a path, for "open this in Files Plus"
        fid = path_id(db, req["path"])
        return {"file": fid or 0}
    if cmd == "space":
        return space(db)
    if cmd == "hide":  # hidden from every view but Hidden; not locked: see vaults for that
        ids = [int(f) for f in req.get("files") or []]
        db.executemany("update files set hidden=? where id=?", [(1 if req.get("on", True) else 0, f) for f in ids])
        return {"ok": True, "count": len(ids)}
    if cmd == "bin":
        done = [p for f in req.get("files") or [] if (p := to_bin(db, int(f)))]

        def back(db):  # found by where they are: a file's number can be another's after a vault was locked
            for p in done:
                r = db.execute("select id from files where path=? and binned is not null", (p,)).fetchone()
                if r:
                    from_bin(db, r["id"])
        if done:
            undoable("deleting " + count_of(len(done), "file"), back)
        return {"ok": True, "count": len(done)}
    if cmd == "folder-bin":
        try:
            at = folder_to_bin(db, req.get("folder") or "")
        except (OSError, ValueError, shutil.Error) as e:
            return {"error": why_not(e)}
        undoable("deleting " + os.path.basename(req["folder"].rstrip("/")), lambda db: [
            folder_from_bin(db, r["id"]) for r in db.execute("select id from binned_folders where path=?", (at,)).fetchall()])
        return {"ok": True}
    if cmd == "recover":
        if req.get("folder"):
            back = folder_from_bin(db, int(req["folder"]))
            return {"ok": True, "path": back} if back else {"error": "It isn't in the recycle bin any more."}
        ids = {int(f) for f in req.get("files") or []}
        if req.get("all"):
            ids = {r[0] for r in db.execute("select id from files where binned is not null")}
        n = 0
        # All the files of a folder: the folder goes back whole, with what isn't listed in it
        for r in db.execute("select id, path from binned_folders where path<>''").fetchall():
            inside = {f["id"] for f in at_or_in(db, r["path"], binned=True)}
            if (inside and inside <= ids or not inside and req.get("all")) and folder_from_bin(db, r["id"]):
                n += len(inside)
                ids -= inside
        n += len([d for d in [from_bin(db, f) for f in ids] if d])
        folders_emptied(db)
        return {"ok": True, "count": n}
    if cmd == "forget-for-good":
        if req.get("folder"):
            folder_for_good(db, int(req["folder"]))
            return {"ok": True}
        ids = req.get("files")
        if req.get("all"):
            ids = [r[0] for r in db.execute("select id from files where binned is not null")]
        for f in ids or []:
            delete_for_good(db, int(f))
        if req.get("all"):
            for r in db.execute("select id from binned_folders").fetchall():
                folder_for_good(db, r["id"])
        else:
            folders_emptied(db)
        return {"ok": True, "count": len(ids or [])}
    if cmd == "text":
        r = db.execute("select path, ext, binned from files where id=?", (req["file"],)).fetchone()
        if not r or r["binned"]:
            return {"text": ""}
        try:
            text = office_text(r["path"]) if r["ext"] in OFFICE else db.execute("select body from words where rowid=?", (req["file"],)).fetchone()[0]
        except Exception as e:
            text = f"This file couldn't be read: {e}"
        return {"text": text[:400_000]}
    if cmd == "rename":
        r = db.execute("select path from files where id=?", (req["file"],)).fetchone()
        try:
            new = os.path.join(os.path.dirname(r["path"]), good_name(req["name"]))
            if new == r["path"]:
                return {"ok": True, "path": new}
            if os.path.lexists(new):
                return {"error": "Another file there already has that name."}
            os.rename(r["path"], new)
        except (OSError, ValueError) as e:
            return {"error": f"Couldn't rename it: {why_not(e)}"}
        undoable("renaming " + os.path.basename(r["path"]), put_back([(r["path"], new)]))
        move(db, r["path"], new)
        apply_rules(db, [req["file"]])
        return {"ok": True, "path": new}
    if cmd == "clip":  # Ctrl+C and Ctrl+X
        return clip_set(req.get("paths") or [], bool(req.get("cut")))
    if cmd == "paste":
        return paste(db, req.get("folder"))
    if cmd == "extract":
        return extract(db, req)
    if cmd == "zip":
        return compress(db, req)
    if cmd == "new":
        return new_item(db, req)
    if cmd == "folder-rename":
        return rename_folder(db, req)
    if cmd == "folder-about":
        return about_folder(req.get("folder") or "")
    if cmd == "undo":
        return undo(db)
    if cmd == "archive":  # what is in one
        try:
            return archive.listing(req["path"])
        except (archive.Problem, OSError) as e:
            return {"error": why_not(e)}
    if cmd == "move":
        # into another folder, keeping tags, links and prominence; a name already there gets " (2)"
        folder = os.path.abspath(os.path.expanduser(req.get("folder") or ""))
        if not os.path.isdir(folder):
            return {"error": "That folder isn't there."}
        moved, skipped, problems, pairs = [], 0, [], []
        for f in req.get("files") or []:
            r = db.execute("select path from files where id=? and binned is null", (int(f),)).fetchone()
            if not r or not os.path.exists(r["path"]):
                problems.append("a file that isn't there any more")
                continue
            old = r["path"]
            if os.path.dirname(old) == folder:
                skipped += 1
                continue
            name = os.path.basename(old)
            new = free_name(folder, name)
            try:
                shutil.move(old, new)  # another drive: copied, then the old one removed
            except OSError as e:
                problems.append(f"{name}: {e.strerror}")
                continue
            move(db, old, new)
            moved.append(int(f))
            pairs.append((old, new))
        if moved:
            undoable("moving " + count_of(len(moved), "file"), put_back(pairs))
            apply_rules(db, moved)  # a folder's automatic tags (Documents, Downloads…) follow the file
        return {"ok": not problems, "count": len(moved), "skipped": skipped, "folder": tilde(folder),
                "error": "Couldn't move " + ", ".join(problems) if problems else ""}
    if cmd == "engine":
        try:
            with open(STATUS) as f:
                st = json.load(f)
        except Exception:
            st = {"state": "off"}
        st["settings"] = {k: setting(db, k) for k in DEFAULTS if k != "folders"}
        st["folders"] = [{"path": p, "short": tilde(p)} for p in folders(db)]
        st["levels"] = LEVELS
        st["sensitivity"] = SENSITIVITY
        # The counts go over every file (800,000 and more with a big drive in), and the window asks
        # every few seconds: worked out again at most every 15 s, so other requests aren't kept waiting.
        global ENGINE_COUNTS
        if ENGINE_COUNTS is None or time.monotonic() - ENGINE_COUNTS[0] > 15:
            read, every = reading_counts(db)
            ENGINE_COUNTS = (time.monotonic(), {
                "read": read,
                "all": every,
                "seen": db.execute("select count(*) from looks").fetchone()[0],
                "pictures": db.execute("select count(*) from files where kind='image' and binned is null").fetchone()[0],
                "suggestions": db.execute("select count(*) from suggestions where state='open'").fetchone()[0]})
        st.update(ENGINE_COUNTS[1])
        st["ocrReady"] = ocr_ready()
        st["seeReady"] = see.ready()
        st["seeMissing"] = see.missing()
        return st
    if cmd == "engine-set":
        key, value = req["key"], req["value"]
        if key == "folders":
            value = [os.path.abspath(os.path.expanduser(p)) for p in value]
            bad = [p for p in value if not os.path.isdir(p)]
            if bad:
                return {"error": f"There is no folder {tilde(bad[0])}."}
        if key == "spaceSkip":  # typed, pasted or picked: "~/x", "file:///x" and quotes around it all do
            paths = []
            for p in value:
                p = p.strip().strip("'\"")
                p = urllib.parse.unquote(urllib.parse.urlparse(p).path) if p.startswith("file://") else p
                p = os.path.normpath(os.path.expanduser(p)) if p else ""
                if not os.path.isabs(p) or not os.path.isdir(p) and p not in (setting(db, key) or []):
                    return {"error": f"There is no folder {tilde(p) or 'like that'}."}
                if p not in paths:
                    paths.append(p)
            value = paths
        set_setting(db, key, value)
        if key == "reading":
            db.execute("update files set state=0 where kind='image' and binned is null")
        if key == "fadeDays":
            fade(db)
        if key in ("text", "ocr") and value:
            db.execute("update files set state=0 where kind in ('image', 'document', 'code')" if key == "ocr" else "update files set state=0")
        return {"ok": True}
    if cmd == "reveal":
        r = db.execute("select path from files where id=?", (req["file"],)).fetchone()
        return {"path": r[0] if r else ""}
    return {"error": f"Unknown request {cmd}"}


def places(db, req):
    """Where a file can be saved, or which folder to pick: the watched folders, then the folders whose
    files are used most, then the ones files are saved in most lately. Each with how many files it has."""
    out, seen = [], set()

    def add(path, why):
        path = path.rstrip("/") or "/"
        if path in seen or not os.path.isdir(path):
            return
        seen.add(path)
        # a range on the path's index: everything below it ("/" sorts just before "0")
        inside = path.rstrip("/") + "/"
        n = db.execute("select count(*) from files where path >= ? and path < ? and binned is null", (inside, inside[:-1] + "0")).fetchone()[0]
        out.append({"path": path, "short": tilde(path), "name": os.path.basename(path) or path, "why": why, "count": n})

    if req.get("current"):
        add(os.path.expanduser(req["current"]), "where the app asked")
    for f in folders(db):
        add(f, "watched")
    used = {}
    # the files used, and the newest ones (by id, the order they came in: not all of them, which a big
    # first reading makes nearly every file)
    rows = list(db.execute("select path, score from files where binned is null and score > 0"))
    rows += db.execute("select path, 0 from files where binned is null and added > ? order by id desc limit 3000", (time.time() - 30 * 86400,)).fetchall()
    for r in rows:
        d = os.path.dirname(r[0])
        used[d] = used.get(d, 0) + r[1] + 1
    for d, _ in sorted(used.items(), key=lambda x: -x[1])[:10]:
        add(d, "used a lot")
    return {"places": out, "home": HOME}


def norm_exts(text):
    return " ".join(e.lower().lstrip(".") for e in re.split(r"[\s,]+", text) if e.strip("."))


def suggestions(db, kind):
    out = []
    for s in db.execute("select * from suggestions where kind=? and state='open' order by made desc limit 5", (kind,)).fetchall():
        data = json.loads(s["data"])
        out.append({"id": s["id"], "title": s["title"], "body": s["body"], "data": data, "examples": examples(db, data)})
    return out


def examples(db, data, most=10):
    """A few of the files a tag suggestion is about, from different folders where it can, so it can be
    judged by what it would cover: "7,420 files have “window” in their name" means little without them."""
    if data.get("group"):
        out, each = [], max(2, most // max(1, len(data["members"])))
        for m in data["members"]:
            if m.get("tag"):
                rows = db.execute("""select f.name, f.path from files f join file_tags ft on ft.file=f.id where ft.tag=? and f.binned is null
                                     and f.hidden=0 limit ?""", (m["tag"], each)).fetchall()
                got = [{"name": r["name"], "folder": tilde(os.path.dirname(r["path"]))} for r in rows]
            else:
                got = examples(db, m, each)
            out += [dict(g, tag=m["name"]) for g in got]
        return out[:most + 2]
    if data.get("word"):
        rows = db.execute("select name, path from files where binned is null and hidden=0 and name like ? limit 400",
                          ("%" + re.sub(r"[^a-z]", "", data["word"]) + "%",)).fetchall()
    elif data.get("seen"):
        rows = [r for r in db.execute("select name, path, meta from files where kind='image' and binned is null and hidden=0 and meta like ? limit 400",
                                      ('%"' + data["seen"].replace('"', "") + '"%',)).fetchall()
                if data["seen"] in (json.loads(r["meta"] or "{}").get("looks") or [])[:2]]
    else:
        return []
    picked, folders, names = [], set(), set()
    for spread in (True, False):  # first one from each folder, then any
        for r in rows:
            folder = os.path.dirname(r["path"])
            if len(picked) >= most or r["name"] in names or (spread and folder in folders):
                continue
            picked.append({"name": r["name"], "folder": tilde(folder)})
            folders.add(folder)
            names.add(r["name"])
    return picked


def group_suggestions_for(db, fid):
    path = db.execute("select path, kind from files where id=?", (fid,)).fetchone()
    if not path:
        return []
    folder = os.path.dirname(path["path"])
    return [{"id": s["id"], "title": s["title"], "body": s["body"], "data": json.loads(s["data"])}
            for s in db.execute("select * from suggestions where kind='group' and state='open' and key=?", (f"group:{folder}:{path['kind']}",))]


def take_suggestion(db, req):
    s = db.execute("select * from suggestions where id=?", (req["suggestion"],)).fetchone()
    if not s:
        return {"ok": False}
    if req.get("yes"):
        data = json.loads(s["data"])
        if s["kind"] == "group":
            gid = db.execute("insert into groups(name, made, source) values(?,?, 'smart')", (data["name"], time.time())).lastrowid
            for f in db.execute("select id from files where path like ? and kind=?", (data["folder"].rstrip("/") + "/%", data["kind"])):
                if os.path.dirname(db.execute("select path from files where id=?", (f[0],)).fetchone()[0]) == data["folder"]:
                    db.execute("insert or ignore into group_files(grp, file) values(?,?)", (gid, f[0]))
        elif s["kind"] == "tag" and data.get("group"):
            parent = top_tag(db, data["group"])
            if not parent:
                pos = db.execute("select coalesce(max(pos), 0) + 1 from tags where parent is null").fetchone()[0]
                parent = db.execute("insert into tags(name, color, smart, pos, source) values(?,?,1,?, 'smart')",
                                    (data["group"], COLORS[(pos + 6) % len(COLORS)], pos)).lastrowid
            color = db.execute("select color from tags where id=?", (parent,)).fetchone()[0]
            if data.get("itself"):  # pictures of the sky go in Sky itself
                w = data["itself"]["seen"]
                db.execute("update tags set seen=? where id=?", (w, parent))
                for r in db.execute("select id, meta from files where kind='image' and meta like '%looks%'").fetchall():
                    if w in (json.loads(r["meta"] or "{}").get("looks") or []):
                        db.execute("insert or ignore into file_tags(file, tag, source) values(?,?, 'smart')", (r["id"], parent))
                db.execute("update suggestions set state='done' where id=?", (data["itself"]["suggestion"],))
            for m in data["members"]:
                if m.get("tag"):
                    if db.execute("select 1 from tags where id=?", (m["tag"],)).fetchone() and parent not in descendants(db, m["tag"]):
                        pos = db.execute("select coalesce(max(pos), 0) + 1 from tags where parent=?", (parent,)).fetchone()[0]
                        db.execute("update tags set parent=?, color=?, pos=? where id=?", (parent, color, pos, m["tag"]))
                else:
                    make_suggested_tag(db, m, parent)
                    if m.get("suggestion"):
                        db.execute("update suggestions set state='done' where id=?", (m["suggestion"],))
        elif s["kind"] == "tag":
            make_suggested_tag(db, data, None)
    elif s["kind"] == "tag" and json.loads(s["data"]).get("group"):
        # not as a group: its tags can still come up one by one
        d = json.loads(s["data"])
        for m in d["members"] + ([d["itself"]] if d.get("itself") else []):
            if m.get("suggestion"):
                db.execute("update suggestions set state='open' where id=? and state='merged'", (m["suggestion"],))
    db.execute("update suggestions set state=? where id=?", ("done" if req.get("yes") else "dismissed", req["suggestion"]))
    return {"ok": True}


def make_suggested_tag(db, data, parent):
    """The tag a suggestion is for: for a thing pictures show (seen) or a word in names, at the top or
    inside parent (a tag group)."""
    if parent and not db.execute("select 1 from tags where id=?", (parent,)).fetchone():
        parent = None
    pos = db.execute("select coalesce(max(pos), 0) + 1 from tags where parent is ?", (parent,)).fetchone()[0]
    color = db.execute("select color from tags where id=?", (parent,)).fetchone()[0] if parent else COLORS[(pos + 6) % len(COLORS)]
    if data.get("seen"):
        tid = db.execute("insert into tags(name, color, parent, smart, pos, seen, source) values(?,?,?,1,?,?, 'smart')",
                         (data["name"], color, parent, pos, data["seen"])).lastrowid
        for r in db.execute("select id, meta from files where kind='image' and meta like '%looks%'").fetchall():
            if data["seen"] in (json.loads(r["meta"] or "{}").get("looks") or []):
                db.execute("insert or ignore into file_tags(file, tag, source) values(?,?, 'smart')", (r["id"], tid))
    elif data.get("word"):
        tid = db.execute("insert into tags(name, color, parent, smart, pos) values(?,?,?,1,?)", (data["name"], color, parent, pos)).lastrowid
        db.execute("insert into rules(name, tag, words, kinds, made, pos) values(?,?,?,0,?,?)",
                   (f"Name has “{data['word']}”", tid, data["word"], time.time(), pos + 20))
        apply_rules(db)


def app():
    db = connect()
    out_lock = threading.Lock()

    def send(obj):
        with out_lock:
            sys.stdout.write(json.dumps(obj) + "\n")
            sys.stdout.flush()

    # Starts the background part if it isn't running yet (its own lock stops a second copy).
    subprocess.Popen([sys.executable, os.path.abspath(__file__), "watch"], stdin=subprocess.DEVNULL,
                     stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, start_new_session=True)

    def changes():
        # Tells the window when the list changed in the background, at most every two seconds.
        mine = sqlite3.connect(DB, timeout=10)
        seen = mine.execute("pragma data_version").fetchone()[0]
        while True:
            time.sleep(2)
            v = mine.execute("pragma data_version").fetchone()[0]
            if v != seen:
                seen = v
                send({"t": "changed"})

    threading.Thread(target=changes, daemon=True).start()

    # Lanes: the tag list and the engine page are asked for over and over (on every change in the
    # background, every few seconds), and with a big drive in they take seconds. Each has a lane of
    # its own, so it never keeps anything else waiting; asked again while waiting, one answer goes to
    # all of them. Everything else goes one at a time, in the order asked, on the main lane.
    # The tag list is also kept for up to 10 s, unless a tag was changed here since (tags_made).
    # "Free up space" compares files and pictures, which can take a while: a lane of its own.
    # What can take long with big files goes on the lane of "paste", where each one asked for is done.
    OWN_LANE = ("tags", "engine", "space", "paste", "archive", "program", "run")
    LIKE_RUN = {"program-add", "program-remove"}  # it waits a moment to see if a program starts
    LIKE_PASTE = {"extract", "zip", "folder-bin", "undo", "folder-about"}
    JUST_READS = {"list", "file", "links", "link-state", "space", "apps", "rule-preview", "rules", "at", "open", "open-with", "open-app", "archive", "folder-about"}
    # On the main lane, the same one of these asked again before the first was answered (the window
    # asks for its list and the picked file again on every change in the background, every 2 s while
    # the engine works) is worked out once and answered to all, so they can't pile up behind each other
    # and keep a click waiting. Never past a change asked in between: the later ones should see it.
    ONCE = {"list", "file", "links", "link-state", "apps", "rule-preview", "rules"}
    tags_made = [0]  # counts changes to tags made from the window
    kept = {}        # lane: (when, tags_made then, answer)

    def same(a, b):
        return {k: v for k, v in a.items() if k != "id"} == {k: v for k, v in b.items() if k != "id"}

    def lane(name, work):
        mine = db if name == "main" else connect()
        held = collections.deque()  # main lane: asked, not worked on yet
        while True:
            if name == "main":
                if not held:
                    held.append(work.get())
                while True:
                    try:
                        held.append(work.get_nowait())
                    except Empty:
                        break
                batch = [held.popleft()]
                # Asked with "latest" (the window's list and the file it shows): not worked out at all
                # when one with the same "latest" was asked after it (before any change), since the
                # window has moved on: another tab, another search, another file
                mark = batch[0].get("latest")
                if mark and batch[0].get("cmd") in JUST_READS:
                    later = False
                    for r in held:
                        if r.get("cmd") not in JUST_READS:
                            break
                        if r.get("latest") == mark:
                            later = True
                            break
                    if later:
                        gone = {"t": batch[0].get("cmd"), "stale": True}
                        if "id" in batch[0]:
                            gone["id"] = batch[0]["id"]
                        send(gone)
                        continue
                if batch[0].get("cmd") in ONCE:
                    rest = collections.deque()
                    while held:
                        r = held.popleft()
                        if r.get("cmd") not in JUST_READS:
                            rest.append(r)
                            rest.extend(held)
                            held.clear()
                        elif r.get("cmd") in ONCE and same(r, batch[0]):
                            batch.append(r)
                        else:
                            rest.append(r)
                    held = rest
            else:
                batch = [work.get()]
                while name not in ("paste", "program", "run"):
                    try:
                        batch.append(work.get_nowait())
                    except Empty:
                        break
            last = kept.get(name)
            if name == "tags" and last and time.monotonic() - last[0] < 10 and last[1] == tags_made[0]:
                out = last[2]
            else:
                made = tags_made[0]
                try:
                    out = answer(mine, batch[-1])
                except Exception as e:
                    out = {"error": str(e)}
                if name == "tags" and "error" not in out:
                    kept[name] = (time.monotonic(), made, out)
            if name in ("main", "paste") and batch[0].get("cmd") not in JUST_READS:  # it may have changed tags
                tags_made[0] += 1
            for req in batch:
                one = dict(out)
                one["t"] = req.get("cmd")
                if "id" in req:
                    one["id"] = req["id"]
                send(one)

    lanes = {}
    for name in ("main",) + OWN_LANE:
        lanes[name] = Queue()
        threading.Thread(target=lane, args=(name, lanes[name]), daemon=True).start()
    send({"t": "ready"})
    for line in sys.stdin:
        try:
            req = json.loads(line)
        except ValueError:
            continue
        cmd = req.get("cmd")
        lanes["paste" if cmd in LIKE_PASTE else "run" if cmd in LIKE_RUN else cmd if cmd in OWN_LANE else "main"].put(req)


CLI_HELP = """files-plus: lets any app use the tags, links and recycle bin of Files Plus.

  files-plus open [FILE]                   a new Files Plus window (with FILE in its viewer; a folder: its files)
  files-plus show FILE                     show FILE among the files of its folder ("show in folder")
  files-plus tag FILE... -t TAG [-t TAG]   give files tags; a tag that doesn't exist is made
                                           ("Games/Saves" is Saves inside Games)
  files-plus untag FILE... -t TAG          take tags off files
  files-plus new-tag TAG [--color #hex] [--endings "png jpg"]
  files-plus folder DIR [-t TAG]           tag everything in DIR, now and later (Folders › TAG)
  files-plus link FILE FILE [--note TEXT]  link two files
  files-plus find [WORDS] [-t TAG] [--limit N]
  files-plus tags [FILE]                   every tag, or the tags of FILE
  files-plus bin FILE...                   move files to the recycle bin
  files-plus recover FILE...               bring them back

Add --app NAME to say which app made a tag or link; Files Plus shows it. Answers are JSON.
FILE must be inside a folder Files Plus watches."""


def cli(argv):
    import argparse
    p = argparse.ArgumentParser(prog="files-plus", description=CLI_HELP, formatter_class=argparse.RawDescriptionHelpFormatter, add_help=True)
    p.add_argument("what", nargs="?", default="help")
    p.add_argument("items", nargs="*")
    p.add_argument("-t", "--tag", action="append", default=[])
    p.add_argument("--app", default="")
    p.add_argument("--note", default="")
    p.add_argument("--color", default="")
    p.add_argument("--endings", default="")
    p.add_argument("--limit", type=int, default=50)
    a = p.parse_args(argv)
    if a.what == "help":
        print(CLI_HELP)
        return 0
    if a.what in ("open", "show"):
        return open_in_app(a.items[0] if a.items else "", a.what)
    db = connect()
    if a.what == "drive-save":  # the tags kept on each drive plugged in, written now (before ejecting one)
        answer(db, {"cmd": "drive-save"})
        print(json.dumps({"ok": True}))
        return 0
    source = f"app:{a.app}" if a.app else "app"

    def ids(paths, add=True):
        out = []
        for path in paths:
            fid = path_id(db, path, add)
            if not fid:
                raise SystemExit(json.dumps({"error": f"Files Plus doesn't know {path}. Is it inside a folder it watches?"}))
            out.append(fid)
        return out

    def say(obj):
        print(json.dumps(obj, indent=1))
        return 0 if "error" not in obj else 1

    if a.what in ("tag", "untag"):
        if not a.tag:
            return say({"error": "Say which tag with -t."})
        files = ids(a.items)
        for name in a.tag:
            tid = tag_named(db, name, None, a.color or None, source) if a.what == "tag" else \
                (db.execute("select id from tags where name=? collate nocase", (name.split("/")[-1],)).fetchone() or [None])[0]
            if tid:
                answer(db, {"cmd": "tag-file", "files": files, "tag": tid, "on": a.what == "tag"})
                if a.what == "tag":
                    db.execute("update file_tags set source=? where tag=? and file in (%s)" % ",".join("?" * len(files)), [source, tid] + files)
        return say({"ok": True, "files": len(files)})
    if a.what == "new-tag":
        if not a.items:
            return say({"error": "Name the tag."})
        tid = tag_named(db, a.items[0], None, a.color or None, source)
        if a.endings:
            db.execute("update tags set exts=? where id=?", (norm_exts(a.endings), tid))
        return say({"tag": tid})
    if a.what == "folder":
        if not a.items or not os.path.isdir(os.path.expanduser(a.items[0])):
            return say({"error": "Name a folder that exists."})
        return say({"tag": folder_tag(db, a.items[0], a.tag[0] if a.tag else None, source)})
    if a.what == "link":
        if len(a.items) != 2:
            return say({"error": "Name two files."})
        x, y = ids(a.items)
        out = answer(db, {"cmd": "link", "a": x, "b": y, "note": a.note})
        db.execute("update links set made_by=? where a=? and b=?", (a.app, min(x, y), max(x, y)))
        return say(out)
    if a.what == "find":
        tags = []
        for name in a.tag:
            r = db.execute("select id from tags where name=? collate nocase", (name.split("/")[-1],)).fetchone()
            if not r:
                return say({"error": f"There is no tag {name}."})
            tags.append(r[0])
        out = list_files(db, {"query": " ".join(a.items), "tags": tags, "limit": a.limit})
        return say({"total": out["total"], "files": [{"path": f["path"], "name": f["name"], "score": f["score"],
                                                    "tags": [t["name"] for t in f["tags"]]} for f in out["files"]]})
    if a.what == "tags":
        if a.items:
            fid = ids(a.items[:1], False)[0]
            return say({"tags": [{"name": t["name"], "color": t["color"], "by": t["source"]} for t in tags_of(db, [fid]).get(fid, [])]})
        byid = {t["id"]: t for t in tag_tree(db)}
        full = lambda t: (full(byid[t["parent"]]) + "/" if t["parent"] in byid else "") + t["name"]
        return say({"tags": [{"name": full(t), "color": t["color"], "files": t["count"]} for t in byid.values()]})
    if a.what in ("bin", "recover"):
        return say(answer(db, {"cmd": a.what, "files": ids(a.items, False)}))
    return say({"error": f"Unknown: {a.what}. Try files-plus help."})


def open_in_app(path, how="open"):
    """Opens Files Plus in a window of its own: with the file at path in its viewer ("open"), or among
    the files of its folder ("show"); a folder shows its files."""
    qml = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "FilesApp.qml")
    if path.startswith("file://"):
        path = urllib.parse.unquote(urllib.parse.urlparse(path).path)
    path = os.path.abspath(os.path.expanduser(path)) if path else ""
    if path and os.path.isdir(path):
        how = "folder"
    subprocess.Popen(["qs", "-p", qml], env=dict(os.environ, AWL_FILES_OPEN=path, AWL_FILES_HOW=how,
                     # its sound under its own name: as quickshell, awl's mixer would hide it
                     PIPEWIRE_PROPS='{ application.name = "Files Plus" node.name = "awl-files" application.icon-name = "awl-files" }'), stdin=subprocess.DEVNULL,
                     stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, start_new_session=True)
    return 0


if __name__ == "__main__":
    mode = sys.argv[1] if len(sys.argv) > 1 else "app"
    if mode == "watch":
        watch()
    elif mode == "app":
        app()
    elif mode == "cli":
        sys.exit(cli(sys.argv[2:]))
    elif mode == "ask":  # for trying: files.py ask '{"cmd":"tags"}'
        print(json.dumps(answer(connect(), json.loads(sys.argv[2])), indent=1))
