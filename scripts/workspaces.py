#!/usr/bin/env python3
"""Workspaces: every open window saved under a name, and opened again later.

A workspace keeps each window's app, workspace, mode (full screen, free, focus, minimized), a free
window's place and size, and which windows share a split screen. awl's own apps keep more: the
pages Flare had open and the notes Notes had open. Opening one starts the apps that aren't running
and puts every window back where it was.

Autosave keeps a snapshot every few minutes while it is on, so you can go back to one if
something goes wrong. The first one after it is turned on is kept as the starting point.

  workspaces.py save NAME        save what is open now as NAME
  workspaces.py open NAME|FILE   open a saved workspace (or an autosave, by its file)
  workspaces.py delete NAME      forget a saved workspace
  workspaces.py list             {"saved": [...], "auto": [...], "autosave": {...}}
  workspaces.py autosave         one snapshot now, if autosave is on
  workspaces.py autosave on|off  switch it

Each prints JSON lines; "error" says what went wrong.
Files: ~/.local/state/awl/workspaces/ (saved/*.json, auto/*.json, autosave.json).
"""
import glob
import json
import os
import re
import shlex
import subprocess
import sys
import time

HOME = os.path.expanduser("~")
STATE = os.path.join(os.environ.get("XDG_STATE_HOME") or HOME + "/.local/state", "awl", "workspaces")
SAVED = os.path.join(STATE, "saved")
AUTO = os.path.join(STATE, "auto")
AUTOSAVE = os.path.join(STATE, "autosave.json")
KEEP_AUTO = 12  # snapshots kept besides the starting point (an hour, at one every 5 minutes)
RUN = os.environ.get("XDG_RUNTIME_DIR") or "/tmp"
AWL = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
FLARE_SESSION = os.path.join(os.environ.get("XDG_DATA_HOME") or HOME + "/.local/share", "flare", "session.json")
NOTES_SESSION = os.path.join(os.environ.get("XDG_STATE_HOME") or HOME + "/.local/state", "awl", "notes", "session.json")
# never saved: not apps you work in
SKIP = {"", "awl-lock", "xdg-desktop-portal-gtk", "org.kde.polkit-kde-authentication-agent-1", "awl-polkit"}


def say(**what):
    print(json.dumps(what), flush=True)


def slug(name):
    s = re.sub(r"[^a-z0-9]+", "-", name.lower()).strip("-")
    return s[:60] or "workspace"


def hypr(*args, text=True):
    r = subprocess.run(["hyprctl", *args], capture_output=True, text=text, timeout=10)
    return r.stdout if r.returncode == 0 else None


def lua(code):
    return hypr("eval", code)


def lua_str(s):
    return '"' + str(s).replace("\\", "\\\\").replace('"', '\\"').replace("\n", " ") + '"'


def clients():
    out = hypr("clients", "-j")
    try:
        return [c for c in json.loads(out or "[]") if c.get("mapped", True) and c.get("class") not in SKIP
                and not c.get("class", "").startswith("hyprland-")]  # Hyprland's own notices
    except ValueError:
        return []


def read_json(path, default):
    try:
        with open(path) as f:
            return json.load(f)
    except (OSError, ValueError):
        return default


def write_json(path, data):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    tmp = path + ".part"
    with open(tmp, "w") as f:
        json.dump(data, f, indent=1)
    os.replace(tmp, path)


# ---------------------------------------------------------------- how to start an app again
def desktop_files():
    dirs = [os.environ.get("XDG_DATA_HOME") or HOME + "/.local/share"]
    dirs += (os.environ.get("XDG_DATA_DIRS") or "/usr/local/share:/usr/share").split(":")
    dirs += [HOME + "/.local/share/flatpak/exports/share", "/var/lib/flatpak/exports/share"]
    found = {}
    for d in dirs:
        for path in glob.glob(os.path.join(d, "applications", "**", "*.desktop"), recursive=True):
            found.setdefault(os.path.basename(path), path)
    return found


def entry_of(path):
    keys, inside = {}, False
    try:
        with open(path, encoding="utf-8", errors="replace") as f:
            for line in f:
                line = line.strip()
                if line.startswith("["):
                    inside = line == "[Desktop Entry]"
                elif inside and "=" in line:
                    k, v = line.split("=", 1)
                    keys.setdefault(k.strip(), v.strip())
    except OSError:
        pass
    return keys


def find_entry(window_class, index):
    """The .desktop file of an app, by its window's class."""
    want = window_class.lower()
    for name, path in index.items():
        if name[:-8].lower() == want:
            return path
    for name, path in index.items():
        e = entry_of(path)
        if e.get("StartupWMClass", "").lower() == want:
            return path
    for name, path in index.items():  # org.example.App for a class "app"
        if name[:-8].lower().rsplit(".", 1)[-1] == want:
            return path
    return None


def command_of(entry_path):
    e = entry_of(entry_path)
    line = e.get("Exec", "")
    if not line or e.get("Terminal", "false").lower() == "true":
        return None
    try:
        parts = shlex.split(line)
    except ValueError:
        return None
    # field codes (%f %U ...) are dropped; %% is a percent sign
    return [p.replace("%%", "%") for p in parts if not re.fullmatch(r"%[a-zA-Z]", p)]


def cmdline(pid):
    try:
        with open(f"/proc/{pid}/cmdline", "rb") as f:
            return [a.decode(errors="replace") for a in f.read().split(b"\0") if a]
    except OSError:
        return []


# ---------------------------------------------------------------- what awl's apps had open
def flare_pages():
    s = read_json(FLARE_SESSION, {})
    pages = []
    for ws in s.get("workspaces", []):
        for t in ws.get("tabs", []):
            url = t.get("url") or ""
            if url.startswith(("http://", "https://")) and url not in pages:
                pages.append(url)
    return pages


def notes_files():
    s = read_json(NOTES_SESSION, {})
    return [t["path"] for t in s.get("tabs", []) if t.get("path")]


# ---------------------------------------------------------------- saving
def snapshot():
    lua("awl_tell_modes()")
    time.sleep(0.15)
    modes = read_json(os.path.join(RUN, "awl-modes.json"), {})
    splits = read_json(os.path.join(RUN, "awl-split.json"), [])
    active = read_json_text(hypr("activewindow", "-j"))
    active_ws = read_json_text(hypr("activeworkspace", "-j"))
    index = desktop_files()
    windows, addresses = [], []
    for c in sorted(clients(), key=lambda c: (c.get("workspace", {}).get("id", 0), c.get("focusHistoryID", 0))):
        ws = c.get("workspace") or {}
        name = ws.get("name") or ""
        if name.startswith("special:") and "minimized" not in name:
            continue  # the scratchpad and other hidden places
        minimized = "minimized" in name
        mode = modes.get(c["address"]) or ("full" if c.get("fullscreen") == 2 else "free" if c.get("floating") else "full")
        entry = find_entry(c["class"], index)
        w = {
            "class": c["class"],
            "title": c.get("title", ""),
            "workspace": 0 if minimized else ws.get("id", 1),
            "mode": mode,
            "at": c.get("at"),
            "size": c.get("size"),
            "entry": os.path.basename(entry) if entry else "",
        }
        if not entry:
            w["command"] = cmdline(c.get("pid", 0))
        windows.append(w)
        addresses.append(c["address"])
    groups = []
    for sp in splits:
        members = [addresses.index(a["address"]) for a in sp.get("apps", []) if a.get("address") in addresses]
        if len(members) >= 2:
            groups.append(members)
    snap = {
        "v": 1,
        "time": int(time.time()),
        "windows": windows,
        "splits": groups,
        "workspace": active_ws.get("id", 1) if active_ws else 1,
        "focused": addresses.index(active["address"]) if active and active.get("address") in addresses else -1,
    }
    classes = {w["class"] for w in windows}
    if "awl-flare" in classes:
        snap["flare"] = flare_pages()
    if "awl-notes" in classes:
        snap["notes"] = notes_files()
    return snap


def read_json_text(text):
    try:
        return json.loads(text) if text else None
    except ValueError:
        return None


def summary(snap, name="", path=""):
    apps = []
    for w in snap.get("windows", []):
        label = w.get("entry", "")[:-8] or w["class"]
        if label not in apps:
            apps.append(label)
    return {"name": name or snap.get("name", ""), "time": snap.get("time", 0), "windows": len(snap.get("windows", [])),
            "apps": apps, "file": path, "start": snap.get("start", False)}


def save(name):
    name = name.strip()
    if not name:
        say(error="Give the workspace a name.")
        return 1
    snap = snapshot()
    if not snap["windows"]:
        say(error="Nothing is open to save.")
        return 1
    snap["name"] = name
    path = os.path.join(SAVED, slug(name) + ".json")
    write_json(path, snap)
    say(saved=summary(snap, name, path))
    return 0


def autosave(switch=None):
    state = read_json(AUTOSAVE, {"on": False, "since": 0})
    if switch in ("on", "off"):
        state = {"on": switch == "on", "since": int(time.time()) if switch == "on" else 0}
        write_json(AUTOSAVE, state)
        if switch == "off":
            say(autosave=state)
            return 0
    if not state.get("on"):
        say(autosave=state)
        return 0
    snap = snapshot()
    if not snap["windows"]:
        say(autosave=state, skipped="nothing open")
        return 0
    os.makedirs(AUTO, exist_ok=True)
    snap["start"] = switch == "on"  # the starting point, kept until autosave is turned on again
    if snap["start"]:
        for old in glob.glob(os.path.join(AUTO, "*.json")):
            if read_json(old, {}).get("start"):
                os.remove(old)
    path = os.path.join(AUTO, time.strftime("%Y%m%d-%H%M%S") + ".json")
    n = 2
    while os.path.exists(path):  # two in one second
        path = os.path.join(AUTO, time.strftime("%Y%m%d-%H%M%S") + f"-{n}.json")
        n += 1
    write_json(path, snap)
    others = sorted(p for p in glob.glob(os.path.join(AUTO, "*.json")) if not read_json(p, {}).get("start"))
    for old in others[:-KEEP_AUTO]:
        os.remove(old)
    state["last"] = snap["time"]
    write_json(AUTOSAVE, state)
    say(autosave=state, snapshot=summary(snap, "", path))
    return 0


def listing():
    saved = []
    for p in glob.glob(os.path.join(SAVED, "*.json")):
        s = read_json(p, None)
        if s:
            saved.append(summary(s, s.get("name", ""), p))
    saved.sort(key=lambda s: -s["time"])
    auto = []
    for p in sorted(glob.glob(os.path.join(AUTO, "*.json")), reverse=True):
        s = read_json(p, None)
        if s:
            auto.append(summary(s, "", p))
    say(saved=saved, auto=auto, autosave=read_json(AUTOSAVE, {"on": False, "since": 0}))
    return 0


def find_saved(name):
    if os.path.isfile(name):
        return name
    path = os.path.join(SAVED, slug(name) + ".json")
    if os.path.isfile(path):
        return path
    want = name.strip().lower()
    for p in glob.glob(os.path.join(SAVED, "*.json")):  # close enough: "project" for "Big project"
        if want and want in read_json(p, {}).get("name", "").lower():
            return p
    return None


def delete(name):
    path = find_saved(name)
    if not path or not path.startswith(SAVED + "/"):
        say(error=f"There's no workspace called {name}.")
        return 1
    os.remove(path)
    say(deleted=name)
    return 0


# ---------------------------------------------------------------- opening
def start(window):
    """Starts the window's app; False if it can't be."""
    index = desktop_files()
    path = index.get(window.get("entry", "")) if window.get("entry") else None
    argv = command_of(path) if path else None
    if not argv:
        argv = window.get("command") or []
    if not argv or os.path.basename(argv[0]) in ("qs", "quickshell", "python3", "python") and not path:
        return False
    try:
        subprocess.Popen(argv, stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
                         start_new_session=True, cwd=HOME)
        return True
    except OSError:
        return False


def open_workspace(name):
    path = find_saved(name)
    snap = read_json(path, None) if path else None
    if not snap:
        say(error=f"There's no workspace called {name}.")
        return 1
    wanted = snap.get("windows", [])
    before = {c["address"] for c in clients()}
    # which windows each app needs, and how many more of them to start
    by_class = {}
    for i, w in enumerate(wanted):
        by_class.setdefault(w["class"], []).append(i)
    have = {}
    for c in clients():
        have[c["class"]] = have.get(c["class"], 0) + 1
    missing = []
    started = 0
    for cls, idx in by_class.items():
        need = len(idx) - have.get(cls, 0)
        for _ in range(max(0, need)):
            if start(wanted[idx[0]]):
                started += 1
                time.sleep(0.3)
            else:
                missing.append(wanted[idx[0]].get("entry", "")[:-8] or cls)
                break
    say(opening=summary(snap, snap.get("name", ""), path), started=started)
    # wait for the windows to come up (single-window apps come up once, however often started)
    deadline = time.time() + (25 if started else 2)
    while time.time() < deadline:
        now = clients()
        counts = {}
        for c in now:
            counts[c["class"]] = counts.get(c["class"], 0) + 1
        if all(counts.get(cls, 0) >= len(idx) for cls, idx in by_class.items()):
            break
        time.sleep(0.5)
    time.sleep(0.6)  # apps settle their first size
    now = clients()
    # pair each saved window with an open one of the same app: the same title first, new ones next
    taken, placed = set(), {}
    for cls, idx in by_class.items():
        pool = [c for c in now if c["class"] == cls]
        for i in idx:
            same = [c for c in pool if c["address"] not in taken and c.get("title") == wanted[i].get("title")]
            fresh = [c for c in pool if c["address"] not in taken and c["address"] not in before]
            rest = [c for c in pool if c["address"] not in taken]
            pick = (same or fresh or rest or [None])[0]
            if pick:
                taken.add(pick["address"])
                placed[i] = pick["address"]
    for i, address in placed.items():
        w = wanted[i]
        x, y = (w.get("at") or [None, None])[:2]
        sw, sh = (w.get("size") or [None, None])[:2]
        args = [lua_str(address), str(int(w.get("workspace", 1))), lua_str(w.get("mode", "full"))]
        if w.get("mode") == "free" and None not in (x, y, sw, sh):
            args += [str(int(x)), str(int(y)), str(int(sw)), str(int(sh))]
        lua(f"awl_place({', '.join(args)})")
    for group in snap.get("splits", []):
        members = [placed[i] for i in group if i in placed]
        if len(members) >= 2:
            # a split is laid out on the workspace in front
            lua(f"hl.dispatch(hl.dsp.focus({{ workspace = {int(wanted[group[0]].get('workspace', 1)) or 1} }}))")
            lua("awl_split_group(" + ", ".join(lua_str(a) for a in members) + ")")
            time.sleep(0.2)
    # what awl's own apps had open
    if snap.get("flare"):
        open_now = set(flare_pages())
        flare = os.path.join(AWL, "flare", "flare")
        for url in snap["flare"]:
            if url not in open_now:
                subprocess.run([flare, url], stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=10)
    if snap.get("notes"):
        open_now = set(notes_files())
        files = [p for p in snap["notes"] if p not in open_now and os.path.exists(p)]
        if files:
            subprocess.run(["python3", os.path.join(AWL, "scripts", "notes.py"), "launch", *files],
                           stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=15)
    ws = int(snap.get("workspace", 1) or 1)
    lua(f"hl.dispatch(hl.dsp.focus({{ workspace = {ws} }}))")
    focused = snap.get("focused", -1)
    if focused in placed:
        lua(f'hl.dispatch(hl.dsp.focus({{ window = {lua_str("address:" + placed[focused])} }}))')
    say(done=True, placed=len(placed), windows=len(wanted), missing=missing)
    return 0


def main(argv):
    if len(argv) < 2 or argv[1] in ("-h", "--help"):
        print(__doc__)
        return 0
    cmd, rest = argv[1], argv[2:]
    if cmd == "save" and rest:
        return save(" ".join(rest))
    if cmd == "open" and rest:
        return open_workspace(" ".join(rest))
    if cmd == "delete" and rest:
        return delete(" ".join(rest))
    if cmd == "list":
        return listing()
    if cmd == "autosave":
        return autosave(rest[0] if rest else None)
    print(__doc__)
    return 1


if __name__ == "__main__":
    sys.exit(main(sys.argv))
