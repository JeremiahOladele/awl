#!/usr/bin/env python3
"""Engine of awl's installer. Talks JSON lines with StoreView.qml on stdin/stdout.

Apps come from Flathub, and from this computer's own package manager (pacman) for what Flathub
does not have or what is already installed that way. Both describe their apps in catalogs that are
already on disk.

Installing happens in a separate process ("store.py work ..."), which keeps going when the window
closes and notes how far it is in a small file. That way closing can never cut an update in half.
"""
import fcntl
import glob
import gzip
import json
import os
import pty
import re
import select
import signal
import struct
import subprocess
import sys
import termios
import threading
import time
import urllib.request
import xml.etree.ElementTree as ET

CACHE = os.path.join(os.environ.get("XDG_CACHE_HOME") or os.path.expanduser("~/.cache"), "awl", "store")
JOB = os.path.join(CACHE, "job.json")
FLATHUB = "/var/lib/flatpak/appstream/flathub/x86_64/active/"
NATIVE = "/usr/share/swcatalog/"
POPULAR = "https://flathub.org/api/v2/collection/popular?page=1&per_page=1000"
# shown first on the home page (no search, no group), in this order: apps most people want straight away
FEATURED = ["org.videolan.vlc"]
VERSION = 4  # of the saved catalog

# Tests point these somewhere harmless.
FLATPAK_ROOT = os.environ.get("AWL_STORE_FLATPAK", "")
ALONE = bool(os.environ.get("AWL_STORE_ALONE"))
ROOT_COMMAND = (os.environ.get("AWL_STORE_ROOT") or "pkexec").split()

# What the filter offers, by the category names apps file themselves under
GROUPS = {
    "chat": {"InstantMessaging", "Chat", "IRCClient", "VideoConference", "Telephony", "Email"},
    "music": {"Audio", "Music", "Midi", "Mixer", "Sequencer"},
    "video": {"Video", "AudioVideoEditing", "TV", "Recorder"},
    "games": {"Game"},
    "web": {"WebBrowser", "FileTransfer", "P2P", "News"},
    "art": {"Graphics", "Photography", "2DGraphics", "3DGraphics"},
    "office": {"Office", "Finance", "Calendar", "ProjectManagement"},
    "code": {"Development", "IDE"},
    "learn": {"Education", "Science"},
    "tools": {"Utility", "System", "Settings"},
}
# Apps that work better with a small system package Flathub cannot bring along
NEEDS = {
    "com.valvesoftware.Steam": ("steam-devices", "Lets game controllers work in Steam."),
}
LANG = "{http://www.w3.org/XML/1998/namespace}lang"

out_lock = threading.Lock()


def say(message):
    with out_lock:
        sys.stdout.write(json.dumps(message, ensure_ascii=False) + "\n")
        sys.stdout.flush()


# ---- Catalog ----

def words(element):
    return " ".join("".join(element.itertext()).split())


def describe(element):
    """The description's paragraphs and lists as plain text."""
    parts = []
    for part in element if element is not None else []:
        if part.get(LANG):
            continue
        if part.tag == "p":
            parts.append(words(part))
        elif part.tag in ("ul", "ol"):
            items = [words(i) for i in part if i.tag == "li" and not i.get(LANG)]
            parts.append("\n".join("•  " + i for i in items if i))
    return "\n\n".join(p for p in parts if p)


def read_catalog(stream, icons, source):
    for _, c in ET.iterparse(stream):
        if c.tag != "component":
            continue
        if c.get("type") not in ("desktop-application", "desktop"):
            c.clear()
            continue

        def first(tag):
            return next((words(e) for e in c.iterfind(tag) if not e.get(LANG)), "")

        bundle, package = c.findtext("bundle") or "", c.findtext("pkgname") or ""
        name = first("name")
        if not name or (source == "flathub" and not bundle.startswith("app/")) or (source != "flathub" and not package):
            c.clear()
            continue
        icon = next((os.path.join(icons, size, e.text) for size in ("128x128", "64x64") for e in c.iterfind("icon")
                     if e.get("type") == "cached" and "%sx%s" % (e.get("width"), e.get("height")) == size), "")
        shots = []
        for shot in c.iterfind("screenshots/screenshot"):
            images = [i for i in shot.iterfind("image") if i.text and not i.get(LANG)]
            # Big enough to look at, without loading the original
            fits = [i for i in images if i.get("type") == "thumbnail" and 500 <= int(i.get("width") or 0) <= 1300]
            best = max(fits, key=lambda i: int(i.get("width"))) if fits else next(iter(images), None)
            if best is not None and best.text.strip().startswith("https://"):
                shots.append(best.text.strip())
        release = c.find("releases/release")
        home = next((u.text for u in c.iterfind("url") if u.get("type") == "homepage" and u.text), "")
        identity = (c.findtext("id") or "").strip()
        yield {
            "id": identity, "name": name, "summary": first("summary"), "icon": icon, "source": source,
            "ref": bundle, "package": package, "maker": first("developer/name") or first("developer_name") or first("project_group"),
            "about": describe(next((d for d in c.iterfind("description") if not d.get(LANG)), None)),
            "categories": [x.text for x in c.iterfind("categories/category") if x.text],
            "words": [x.text for x in c.iterfind("keywords/keyword") if x.text and not x.get(LANG)][:12],
            "version": (release.get("version") or "") if release is not None else "", "license": first("project_license"),
            "home": home if home.startswith(("https://", "http://")) else "", "shots": shots[:4],
            "launch": next((x.text.strip() for x in c.iterfind("launchable") if x.get("type") == "desktop-id" and x.text), ""),
        }
        c.clear()


def plain(identity):
    return identity.lower().removesuffix(".desktop")


def load_catalog():
    files = [FLATHUB + "appstream.xml.gz"] + sorted(glob.glob(NATIVE + "xml/*.xml.gz"))
    files = [f for f in files if os.path.exists(f)]
    stamp = [VERSION] + [[f, os.stat(f).st_mtime_ns, os.stat(f).st_size] for f in files]
    saved = os.path.join(CACHE, "catalog.json")
    try:
        with open(saved) as f:
            old = json.load(f)
        if old["stamp"] == stamp:
            return old["apps"]
    except (OSError, ValueError, KeyError):
        pass
    apps, short = {}, {}
    for path in files:
        source = "flathub" if path.startswith(FLATHUB) else "system"
        icons = FLATHUB + "icons" if source == "flathub" else NATIVE + "icons/archlinux-arch-" + os.path.basename(path).split(".")[0]
        with gzip.open(path) as f:
            try:
                for app in read_catalog(f, icons, source):
                    key = plain(app["id"])
                    if source == "flathub":
                        apps[key] = app
                        short[key.split(".")[-1], app["name"].lower()] = key
                        continue
                    # The same app can have a short id here and a long one there: discord, com.discordapp.Discord
                    key = key if key in apps else short.get((key.split(".")[-1], app["name"].lower()), key)
                    if key in apps:  # on both: remember the package, in case that is the one installed
                        apps[key]["package"] = apps[key]["package"] or app["package"]
                        apps[key]["nativeLaunch"] = app["launch"] or app["id"]
                    else:
                        apps[key] = app
            except ET.ParseError:
                pass
    apps = list(apps.values())
    os.makedirs(CACHE, exist_ok=True)
    with open(saved + ".new", "w") as f:
        json.dump({"stamp": stamp, "apps": apps}, f)
    os.replace(saved + ".new", saved)
    return apps


def load_popular():
    """Downloads per app last month, from Flathub's public list; refreshed once a day."""
    saved = os.path.join(CACHE, "popular.json")
    try:
        if time.time() - os.stat(saved).st_mtime < 86400:
            with open(saved) as f:
                return json.load(f)
    except (OSError, ValueError):
        pass
    try:
        with urllib.request.urlopen(urllib.request.Request(POPULAR, headers={"User-Agent": "awl-store"}), timeout=15) as answer:
            counts = {h["app_id"].lower(): h.get("installs_last_month") or 0 for h in json.load(answer)["hits"]}
        os.makedirs(CACHE, exist_ok=True)
        with open(saved, "w") as f:
            json.dump(counts, f)
        return counts
    except (OSError, ValueError, KeyError):
        try:
            with open(saved) as f:
                return json.load(f)
        except (OSError, ValueError):
            return {}


# ---- What is on this computer ----

def flatpak():
    import gi
    gi.require_version("Flatpak", "1.0")
    from gi.repository import Flatpak, Gio
    if FLATPAK_ROOT:
        return Flatpak, Flatpak.Installation.new_for_path(Gio.File.new_for_path(FLATPAK_ROOT), True, None)
    return Flatpak, Flatpak.Installation.new_system(None)


def run(*command, timeout=60):
    try:
        return subprocess.run(command, capture_output=True, text=True, timeout=timeout, stdin=subprocess.DEVNULL,
                              env=dict(os.environ, LC_ALL="C")).stdout
    except (OSError, subprocess.TimeoutExpired):
        return ""


PACMAN = (os.environ.get("AWL_STORE_PACMAN") or "pacman").split()


class Store:
    def __init__(self):
        self.lock = threading.Lock()
        self.apps, self.popular = [], {}
        self.flat, self.native = {}, {}            # installed: ref or package -> version
        self.flat_new, self.native_new = set(), {}  # with an update waiting
        self.query = None
        self.details = None

    def begin(self):
        self.apps = load_catalog()
        self.look()
        self.answer()
        say({"t": "ready", "count": len(self.apps)})
        self.popular = load_popular()
        self.answer()
        self.look_for_updates()

    def look(self):
        flat = {}
        try:
            Flatpak, place = flatpak()
            for ref in place.list_installed_refs_by_kind(Flatpak.RefKind.APP, None):
                flat[ref.format_ref()] = ref.get_appdata_version() or ""
        except Exception:
            pass
        native = dict(line.split(" ", 1) for line in run(*PACMAN, "-Q").splitlines() if " " in line)
        with self.lock:
            self.flat, self.native = flat, native

    def look_for_updates(self):
        new, waiting = set(), {}
        try:
            _, place = flatpak()
            new = {r.format_ref() for r in place.list_installed_refs_for_update(None)}
        except Exception:
            pass
        for line in run("checkupdates", timeout=120).splitlines():
            parts = line.split()
            if len(parts) == 4:
                waiting[parts[0]] = parts[3]
        with self.lock:
            self.flat_new, self.native_new = new, waiting
        self.answer()

    def state(self, app):
        """Which way the app is installed, if it is, and whether there is something newer."""
        if app["ref"] in self.flat:
            return {"via": "flathub", "installed": True, "have": self.flat[app["ref"]], "update": app["ref"] in self.flat_new}
        if app["package"] in self.native:
            return {"via": "system", "installed": True, "have": self.native[app["package"]], "update": app["package"] in self.native_new}
        return {"via": app["source"], "installed": False, "have": "", "update": False}

    def rank(self, app, want):
        if not want:
            return 0
        name = app["name"].lower()
        if name == want:
            return 0
        if name.startswith(want):
            return 1
        if any(w.startswith(want) for w in re.split(r"[\s\-_.]+", name)):
            return 2
        if want in name or want == app["package"]:
            return 3
        if any(w.lower().startswith(want) for w in app["words"]):
            return 4
        if want in app["summary"].lower():
            return 5
        return None

    def find(self, text, group, limit):
        want = " ".join(text.lower().split())
        found = []
        for app in self.apps:
            rank = self.rank(app, want)
            if rank is None:
                continue
            state = self.state(app)
            if group == "installed" and not state["installed"] or group == "updates" and not state["update"]:
                continue
            if group in GROUPS and not GROUPS[group] & set(app["categories"]):
                continue
            first = FEATURED.index(plain(app["id"])) if not want and not group and plain(app["id"]) in FEATURED else len(FEATURED)
            found.append((rank, first, -self.popular.get(plain(app["id"]), 0), not state["installed"], app["name"].lower(), app, state))
        found.sort(key=lambda f: f[:5])
        show = [{k: f[5][k] for k in ("id", "name", "summary", "icon")} | f[6] for f in found[:limit]]
        return {"t": "found", "total": len(found), "apps": show}

    def answer(self):
        with self.lock:
            if self.query and self.apps:
                say(self.find(*self.query) | {"n": self.number})
        if self.details:
            self.show(self.details)

    def ask(self, message):
        self.query = (message.get("text", ""), message.get("group", ""), message.get("limit", 120))
        self.number = message.get("n", 0)
        self.answer()

    def app(self, identity):
        return next((a for a in self.apps if a["id"] == identity), None)

    def show(self, identity):
        app = self.app(identity)
        if app:
            with self.lock:
                state = self.state(app)
                extra = {"waiting": len(self.native_new)} if state["via"] == "system" else {}
            launch = app["launch"] or app["id"]
            if state["via"] == "system":
                launch = app.get("nativeLaunch") or launch
            need = NEEDS.get(identity)
            if need and state["via"] == "flathub" and need[0] not in self.native:
                extra["need"] = {"package": need[0], "why": need[1]}
            hidden = ("words", "categories", "ref")
            say({"t": "details", "app": {k: v for k, v in app.items() if k not in hidden} | state | extra | {"launch": launch}})

    def size(self, identity):
        """Download size, which has to be asked for."""
        app = self.app(identity)
        if not app:
            return
        state, size = self.state(app), 0
        if state["via"] == "flathub":
            try:
                Flatpak, place = flatpak()
                _, size, _ = place.fetch_remote_size_sync("flathub", Flatpak.Ref.parse(app["ref"]), None)
            except Exception:
                size = 0
        else:
            found = re.search(r"Download Size\s*: ([\d.]+) (\w+)", run(*PACMAN, "-Si", app["package"]))
            size = amount(*found.groups()) if found else 0
        say({"t": "size", "id": identity, "size": size})

    def start(self, message):
        app = self.app(message["id"])
        if not app or job_running():
            return
        state, action = self.state(app), message["do"]
        what = app["ref"] if state["via"] == "flathub" else app["package"]
        if action == "extra":  # only the system package the app is missing
            state, what = state | {"via": "system"}, NEEDS[app["id"]][0]
        note({"id": app["id"], "name": app["name"], "action": action, "via": state["via"], "pid": 0, "phase": "start",
              "done": 0, "total": 0, "part": 0, "error": "", "ended": False, "time": time.time()})
        subprocess.Popen([sys.executable, os.path.abspath(__file__), "work", app["id"], app["name"], action, state["via"], what],
                         stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, start_new_session=True)

    def follow(self):
        """Passes on how far the worker is."""
        last, watched, since = None, False, time.time()
        while True:
            job = read_job()
            if job and job != last:
                fresh = not job["ended"] or watched or job["time"] > since  # not how an old one ended
                watched, last = not job["ended"], job
                if not job["ended"] and job["pid"] and not alive(job["pid"]):
                    job = job | {"ended": True, "error": "It stopped unexpectedly."}
                    note(job)
                if fresh:
                    if job["ended"]:
                        self.look()
                        with self.lock:
                            app = self.app(job["id"])
                            if not job["error"] and app:
                                self.flat_new.discard(app["ref"])
                                if job["via"] == "system" and job["action"] == "update":
                                    self.native_new = {}
                    say({"t": "job"} | job)
                    if job["ended"]:
                        self.answer()
            elif job and not job["ended"] and job["pid"] and not alive(job["pid"]):
                note(job | {"ended": True, "error": "It stopped unexpectedly."})
            time.sleep(0.12)


# ---- The job file ----

def note(job):
    os.makedirs(CACHE, exist_ok=True)
    with open(JOB + ".new", "w") as f:
        json.dump(job, f)
    os.replace(JOB + ".new", JOB)


def read_job():
    try:
        with open(JOB) as f:
            job = json.load(f)
        return job if {"id", "ended", "pid", "time", "phase"} <= job.keys() else None
    except (OSError, ValueError):
        return None


def alive(pid):
    try:
        with open("/proc/%d/cmdline" % pid) as f:
            return "store.py" in f.read()
    except OSError:
        return False


def job_running():
    job = read_job()
    return bool(job and not job["ended"] and (alive(job["pid"]) if job["pid"] else time.time() - job["time"] < 5))


UNITS = {"B": 1, "KiB": 1024, "MiB": 1024 ** 2, "GiB": 1024 ** 3}


def amount(number, unit):
    return float(number) * UNITS.get(unit, 1)


# ---- Doing the work ----

def nudge():
    """Makes running shells look for new apps again. They only watch the folders that existed when
    they started, and Flathub's appears with the first app installed from it."""
    folder = os.path.join(os.environ.get("XDG_DATA_HOME") or os.path.expanduser("~/.local/share"), "applications")
    try:
        os.makedirs(folder, exist_ok=True)
        mark = os.path.join(folder, ".awl-new-app")
        open(mark, "w").close()
        os.remove(mark)
    except OSError:
        pass


class Worker:
    def __init__(self, identity, name, action, via, what):
        self.job = read_job() or {}
        self.job |= {"id": identity, "name": name, "action": action, "via": via, "pid": os.getpid()}
        self.what, self.saved, self.stop, self.as_root = what, 0, False, False
        for sig in (signal.SIGHUP, signal.SIGPIPE, signal.SIGINT):
            signal.signal(sig, signal.SIG_IGN)
        # The Cancel button. Waited for on the side: the main thread is busy inside libflatpak.
        signal.pthread_sigmask(signal.SIG_BLOCK, {signal.SIGTERM})
        threading.Thread(target=self.await_cancel, daemon=True).start()

    def update(self, now=False, **changes):
        self.job |= changes
        if now or time.monotonic() - self.saved > 0.1:
            self.saved = time.monotonic()
            note(self.job)

    def await_cancel(self):
        while True:
            signal.sigwait({signal.SIGTERM})
            self.stop = True
            self.halt()
            # libflatpak finishes the pieces it is fetching first, which can take long on a slow
            # line. Leaving in the middle of a download is safe: nothing is in place yet.
            time.sleep(1)
            if not self.as_root and self.job["phase"] == "download" and self.job["part"] < 0.97:
                self.update(now=True, ended=True, error="Cancelled.")
                os._exit(0)

    def halt(self):
        pass

    def work(self):
        self.update(now=True)
        error = ""
        try:
            if self.job["via"] == "flathub":
                error = self.flatpak() or ""
                need = NEEDS.get(self.job["id"])
                if not error and need and self.job["action"] == "install" and not run(*PACMAN, "-Q", need[0]):
                    self.pacman("install", need[0])  # the app is there either way, so no error
            else:
                error = self.pacman(self.job["action"], self.what) or ""
        except Exception as problem:
            error = str(problem) or "Something went wrong."
        if self.stop and error:
            error = "Cancelled."
        nudge()
        self.update(now=True, ended=True, error=error)

    def flatpak(self):
        from gi.repository import Gio, GLib
        Flatpak, place = flatpak()
        stopper = Gio.Cancellable()
        self.halt = stopper.cancel
        action = self.job["action"]
        deal = Flatpak.Transaction.new_for_installation(place, None)
        deal.set_no_interaction(False)
        deal.set_disable_dependencies(ALONE)
        if action == "install":
            deal.add_install("flathub", self.what, None)
        elif action == "update":
            deal.add_update(self.what, None, None)
        else:
            deal.add_uninstall(self.what)
            deal.set_include_unused_uninstall_ops(not ALONE)  # parts only this app needed
        sizes, finished, problems = {}, [0], []

        def ready(_deal):
            for step in deal.get_operations():
                sizes[step.get_ref()] = step.get_download_size()
            self.update(now=True, phase="remove" if action == "delete" else "download", total=sum(sizes.values()))
            return True

        def step_begins(_deal, step, progress):
            size = sizes.get(step.get_ref(), 0)
            progress.set_update_frequency(120)

            def moved(progress):
                part = min(100, progress.get_progress()) / 100
                done, total = finished[0] + size * part, self.job["total"]
                self.update(done=done, part=done / total if total else part)
            progress.connect("changed", moved)

        def step_done(_deal, step, _commit, _result):
            finished[0] += sizes.get(step.get_ref(), 0)

        def step_failed(_deal, step, problem, details):
            # Extras such as translations may fail without harm.
            if details & Flatpak.TransactionErrorDetails.NON_FATAL:
                return True
            problems.append(problem.message)
            return False

        deal.connect("ready", ready)
        deal.connect("new-operation", step_begins)
        deal.connect("operation-done", step_done)
        deal.connect("operation-error", step_failed)
        try:
            deal.run(stopper)
        except GLib.Error as problem:
            return problems[0] if problems else problem.message
        self.update(part=1, done=self.job["total"])

    def pacman(self, action, package):
        self.as_root = True
        # Arch only supports updating everything together, never one package by itself.
        command = {"install": ["-S", "--needed", package], "extra": ["-S", "--needed", package],
                   "update": ["-Syu"], "delete": ["-Rs", package]}[action]
        pid, terminal = pty.fork()
        if pid == 0:
            for sig in (signal.SIGHUP, signal.SIGPIPE, signal.SIGINT, signal.SIGTERM):
                signal.signal(sig, signal.SIG_DFL)
            signal.pthread_sigmask(signal.SIG_UNBLOCK, {signal.SIGTERM})
            os.environ.update(LC_ALL="C", TERM="xterm")
            os.execvp(ROOT_COMMAND[0], ROOT_COMMAND + ["/usr/bin/pacman", "--noconfirm", "--color", "never"] + command)
        fcntl.ioctl(terminal, termios.TIOCSWINSZ, struct.pack("HHHH", 50, 200, 0, 0))
        self.update(now=True, phase="allow", part=0, done=0, total=0)
        self.halt = lambda: self.job["phase"] in ("allow", "download") and os.write(terminal, b"\x03")
        text, files, problems, sure = "", {}, [], 0
        while True:
            if not select.select([terminal], [], [], 0.2)[0]:
                continue
            try:
                data = os.read(terminal, 65536)
            except InterruptedError:
                continue
            except OSError:
                break
            if not data:
                break
            text += data.decode("utf-8", "replace")
            *lines, text = re.split(r"[\r\n]|\x1b\[\d*[A-GJ]", text)
            for line in lines:
                line = re.sub(r"\x1b\[[0-9;?]*[a-zA-Z]", "", line).strip()
                if not line:
                    continue
                if found := re.search(r"Total Download Size:\s+([\d.]+) (\w+)", line):
                    sure = amount(*found.groups())
                    self.update(now=True, phase="download", total=sure)
                elif line.startswith("error:"):
                    problems.append(line[6:].strip())
                elif found := re.match(r"\((\d+)/(\d+)\) (installing|upgrading|reinstalling|removing|downgrading) .*?(\d+)%$", line):
                    at, of, _, percent = found.groups()
                    self.update(phase="remove" if action == "delete" else "install", done=sure,
                                part=(int(at) - 1 + int(percent) / 100) / int(of))
                elif found := re.match(r"(\S.*?)\s+([\d.]+) (B|KiB|MiB|GiB)\s.*?(\d+)%$", line):
                    name, size, unit, _ = found.groups()
                    if name.startswith("Total"):
                        continue
                    files[name] = amount(size, unit)
                    done = min(sum(files.values()), sure or float("inf"))
                    if self.job["phase"] in ("allow", "start"):
                        self.update(phase="refresh")  # package lists, before the total is known
                    if sure:
                        self.update(phase="download", done=done, part=done / sure)
        code = os.waitstatus_to_exitcode(os.waitpid(pid, 0)[1])
        if code in (126, 127) and self.job["phase"] == "allow":
            return "Permission was not given."
        if code and any("failed retrieving" in p or "404" in p for p in problems):
            return "This computer's package list is out of date. Update a system app first, then try again."
        if code:
            return problems[0][:1].upper() + problems[0][1:] if problems else "The package manager could not finish."
        self.update(part=1, done=sure)


def main():
    if sys.argv[1:2] == ["work"]:
        Worker(*sys.argv[2:7]).work()
        return
    store = Store()
    threading.Thread(target=store.follow, daemon=True).start()
    threading.Thread(target=store.begin, daemon=True).start()
    for line in sys.stdin:
        message = json.loads(line)
        kind = message["k"]
        if kind == "find":
            store.ask(message)
        elif kind == "show":
            store.details = message["id"]
            store.show(message["id"])
            threading.Thread(target=store.size, args=(message["id"],), daemon=True).start()
        elif kind == "pick":  # open on one app, named by its id, package or Flathub id (Settings > Storage)
            want = message["what"]
            found = next((a for a in store.apps if want in (a["id"], a["package"]) or (a["ref"] or "").split("/")[1:2] == [want]), None)
            if found:
                store.details = found["id"]
                store.show(found["id"])
                threading.Thread(target=store.size, args=(found["id"],), daemon=True).start()
        elif kind == "back":
            store.details = None
        elif kind == "do":
            store.start(message)
        elif kind == "cancel":
            job = read_job()
            if job and not job["ended"] and alive(job["pid"]):
                os.kill(job["pid"], signal.SIGTERM)


if __name__ == "__main__":
    main()
