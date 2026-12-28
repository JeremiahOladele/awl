#!/usr/bin/env python3
"""awl's mic and camera watch: says, one JSON line each time it changes, what is using the
microphone and the camera right now. The shell shows it (PrivacyDots.qml), always: there is no
setting to turn it off.

How it knows, without polling:
  - The kernel tells it (inotify) each time a camera (/dev/video*) or mic (/dev/snd/pcm*c) device
    is opened or closed, by any program, whoever runs it.
  - PipeWire tells it (pactl subscribe) each time a recording stream starts or stops.
Then it looks who: PipeWire names the apps recording through it (and the camera through it);
/proc shows the programs that opened a device directly. A device held by a program it can't look
into (one run by another user, root) shows as "Something not yours".

For each app using them it also says where that app is connected on the internet, as ss sees it:
the address, the site's name when a reverse lookup gives one, and the port. Looked at again every
3 s while anything is in use. An app's helper processes count as the app (a browser's network
process). A voice call sent over UDP without a fixed other end (WebRTC often is) has no address to
show.

Output: {"mic": [{"name": "Firefox", "pid": 1234, "how": "pipewire",
                  "to": [{"ip": "203.0.113.5", "port": 443, "proto": "tcp", "host": "example.com"}]}],
         "camera": [...]}
For tests: AWL_PRIVACY_DEV (where the devices are, default /dev), AWL_PRIVACY_PROC (default /proc),
AWL_PRIVACY_PWDUMP (a command standing for pw-dump), AWL_PRIVACY_ONCE=1 (print once and quit).
"""
import ctypes
import ctypes.util
import ipaddress
import re
import socket
import glob
import json
import os
import select
import struct
import subprocess
import sys
import threading
import time

DEV = os.environ.get("AWL_PRIVACY_DEV", "/dev")
PROC = os.environ.get("AWL_PRIVACY_PROC", "/proc")
PWDUMP = (os.environ.get("AWL_PRIVACY_PWDUMP") or "pw-dump").split()
SS = (os.environ.get("AWL_PRIVACY_SS") or "ss -Htunp state established").split()
NO_DNS = os.environ.get("AWL_PRIVACY_NO_DNS") == "1"
ONCE = os.environ.get("AWL_PRIVACY_ONCE") == "1"
ME = os.getuid()

IN_OPEN, IN_CLOSE_WRITE, IN_CLOSE_NOWRITE, IN_CREATE, IN_DELETE = 0x20, 0x08, 0x10, 0x100, 0x200

# programs that hold devices for others: what they hold is put down to the apps using them
BROKERS = {"pipewire", "wireplumber", "pipewire-pulse", "pulseaudio"}


def devices():
    cams = sorted(glob.glob(os.path.join(DEV, "video*")))
    mics = sorted(glob.glob(os.path.join(DEV, "snd", "pcmC*D*c")))
    return cams, mics


def comm(pid):
    try:
        with open(os.path.join(PROC, str(pid), "comm")) as f:
            return f.read().strip()
    except OSError:
        return ""


def is_replay(pid):
    """Clipper's replay buffer: the recorder writing into awl-clipper-replay with -r."""
    try:
        with open(os.path.join(PROC, str(pid), "cmdline"), "rb") as f:
            args = f.read().split(b"\0")
    except OSError:
        return False
    return b"-r" in args and any(a.endswith(b"awl-clipper-replay") for a in args)


def nice_name(pid, fallback=""):
    """A name a person knows: the app's own (a flatpak's id, an Electron app's folder), else the
    program's."""
    name = comm(pid) or fallback or "?"
    try:
        with open(os.path.join(PROC, str(pid), "cmdline"), "rb") as f:
            argv = [a.decode(errors="replace") for a in f.read().split(b"\0") if a]
    except OSError:
        argv = []
    if argv:
        exe = os.path.basename(argv[0])
        if exe in ("python3", "python", "node", "electron", "java", "bwrap", "sh", "bash") and len(argv) > 1:
            for a in argv[1:]:
                if not a.startswith("-"):
                    exe = os.path.basename(a.rstrip("/"))
                    break
        if exe and len(exe) > len(name) and exe.lower().startswith(name.lower()[:6]):
            name = exe  # comm is cut at 15 letters
    return name


def hidden_name():
    """Who a device held where we can't look might be: the login screen's user (greetd's "greeter"),
    if it still has programs running just after logging in; else we can't tell."""
    try:
        import pwd
        greeter = pwd.getpwnam("greeter").pw_uid
    except (KeyError, ImportError):
        return "Something not yours"
    for d in os.listdir(PROC):
        if d.isdigit():
            try:
                if os.stat(os.path.join(PROC, d)).st_uid == greeter:
                    return "Login screen"
            except OSError:
                pass
    return "Something not yours"


def camera_idle(path):
    """A camera whose USB device is asleep (runtime-suspended) is open nowhere: the uvc driver wakes
    it on every open. Read from sysfs, without opening the camera. False when it can't be told."""
    name = os.path.basename(os.path.realpath(path))
    if not name.startswith("video"):
        return False
    try:
        dev = os.path.realpath(f"/sys/class/video4linux/{name}/device")
        with open(os.path.join(os.path.dirname(dev), "power", "runtime_status")) as f:
            return f.read().strip() == "suspended"
    except OSError:
        return False


def holders(paths):
    """{device path: [pid, ...]} for the programs of this user holding them open."""
    want = {os.path.realpath(p) for p in paths}
    held = {p: [] for p in want}
    for d in os.listdir(PROC):
        if not d.isdigit():
            continue
        fd_dir = os.path.join(PROC, d, "fd")
        try:
            fds = os.listdir(fd_dir)
        except OSError:
            continue  # not ours, or gone
        for fd in fds:
            try:
                target = os.readlink(os.path.join(fd_dir, fd))
            except OSError:
                continue
            if target in held and int(d) not in held[target]:
                held[target].append(int(d))
    return held


CLEAN_MIC_NODES = ("capture.awl_no_echo", "capture.awl_clean_mic")


def clean_mic_itself(props, pid):
    """awl's clean mic (voice/clean-mic.py) reading the mic: its own capture nodes, in its own
    PipeWire process. Both are checked, so an app can't hide by taking the same name."""
    if props.get("node.name") not in CLEAN_MIC_NODES or not pid:
        return False
    try:
        with open(f"/proc/{pid}/cmdline", "rb") as f:
            cmd = f.read().split(b"\0")
    except OSError:
        return False
    return bool(cmd) and os.path.basename(cmd[0]) == b"pipewire" and any(c.endswith(b"/awl-clean-mic.conf") for c in cmd)


# awl's own parts that listen to the mic while they work: Lex (always, for its name), its voice
# print, Notes' voice memos. Not shown as someone using the mic. Known by the program that started
# the recorder (awl's own script, from awl's folder), not by the name a stream gives itself, which
# any app could copy.
AWL_DIR = os.path.dirname(os.path.dirname(os.path.realpath(__file__)))
OWN_LISTENERS = {os.path.join(AWL_DIR, "voice", "lex.py"), os.path.join(AWL_DIR, "voice", "voiceprint.py"),
                 os.path.join(AWL_DIR, "scripts", "notes.py")}


def argv_of(pid):
    try:
        with open(os.path.join(PROC, str(pid), "cmdline"), "rb") as f:
            return [a.decode(errors="replace") for a in f.read().split(b"\0") if a]
    except OSError:
        return []


def parent_of(pid):
    try:
        with open(os.path.join(PROC, str(pid), "stat")) as f:
            stat = f.read()
        return int(stat[stat.rfind(")") + 2:].split()[1])
    except (OSError, ValueError, IndexError):
        return 0


def awl_itself(pid):
    """The recorder is one of awl's own listeners, or started by one (a few steps up)."""
    for _ in range(4):
        if pid <= 1:
            return False
        argv = argv_of(pid)
        if argv and os.path.basename(argv[0]).startswith("python"):
            script = next((a for a in argv[1:] if not a.startswith("-")), "")
            if script:
                where = os.path.realpath(os.path.join(PROC, str(pid), "cwd", script)) if not os.path.isabs(script) else os.path.realpath(script)
                if where in OWN_LISTENERS:
                    return True
        pid = parent_of(pid)
    return False


def pipewire_users():
    """What records through PipeWire: (mic users, camera users, whether awl itself is reading the
    mic: its clean mic, Lex, a voice memo). A stream recording what's playing (a visualizer, a recorder of the computer's own
    sound) isn't the mic."""
    try:
        dump = json.loads(subprocess.run(PWDUMP, capture_output=True, text=True, timeout=5).stdout or "[]")
    except (OSError, ValueError, subprocess.SubprocessError):
        return [], [], False
    nodes, links, clients = {}, [], {}
    for o in dump:
        t = o.get("type", "")
        info = o.get("info") or {}
        if t == "PipeWire:Interface:Client":
            clients[o["id"]] = info.get("props") or {}
        elif t == "PipeWire:Interface:Node":
            nodes[o["id"]] = {"class": (info.get("props") or {}).get("media.class", ""), "props": info.get("props") or {}, "state": info.get("state", "")}
        elif t == "PipeWire:Interface:Link":
            links.append((info.get("output-node-id"), info.get("input-node-id"), info.get("state", "")))
    mic, cam = [], []
    clean_listening = False
    for nid, n in nodes.items():
        cls = n["class"]
        if cls not in ("Stream/Input/Audio", "Stream/Input/Video"):
            continue
        if n["state"] not in ("running", "idle") and not any(i == nid for _, i, _ in links):
            continue
        sources = [nodes.get(o, {}).get("class", "") for o, i, _ in links if i == nid]
        if cls == "Stream/Input/Audio":
            if n["props"].get("stream.capture.sink") in (True, "true") or (sources and all(s != "Audio/Source" for s in sources)):
                continue  # recording a speaker's sound, not a mic
            if not sources:
                continue  # not connected to anything yet
            if n["state"] != "running":
                continue
        else:
            if not sources or n["state"] != "running":
                continue
        p = n["props"]
        # a stream made inside a PipeWire process (awl's clean mic) carries no process of its own:
        # its connection (client) does, and PipeWire itself sets the connection's sec.pid
        client = clients.get(p.get("client.id"), {})
        pid = p.get("application.process.id") or p.get("pipewire.sec.pid") or client.get("pipewire.sec.pid") or client.get("application.process.id")
        try:
            pid = int(pid)
        except (TypeError, ValueError):
            pid = 0
        if cls == "Stream/Input/Audio" and (clean_mic_itself(p, pid) or awl_itself(pid)):
            clean_listening = True
            continue  # awl's clean mic reads the mic all the time to clean it, and Lex listens for its name
        name = p.get("application.name") or p.get("node.name") or (nice_name(pid) if pid else "?")
        if name.startswith("gsr-"):  # gpu-screen-recorder's streams: Clipper's replay buffer or a recording
            name = "Clipper (keeping the last seconds ready)" if is_replay(pid) else "Clipper (recording)"
        flatpak = p.get("pipewire.access.portal.app_id") or p.get("application.id")
        entry = {"name": name, "pid": pid, "how": "pipewire"}
        if flatpak:
            entry["app"] = flatpak
        (mic if cls == "Stream/Input/Audio" else cam).append(entry)
    return mic, cam, clean_listening


# ---------------------------------------------------------------- where apps are connected
def parents():
    """{pid: parent pid} and {pid: program}, for this user's processes."""
    up, exe = {}, {}
    for d in os.listdir(PROC):
        if not d.isdigit():
            continue
        try:
            with open(os.path.join(PROC, d, "stat")) as f:
                stat = f.read()
        except OSError:
            continue
        # the name is in brackets and may hold spaces or brackets itself
        rest = stat[stat.rfind(")") + 2:].split()
        up[int(d)] = int(rest[1])
        exe[int(d)] = stat[stat.find("(") + 1:stat.rfind(")")]
    return up, exe


def app_pids(pid, up, exe):
    """The pid and the rest of its app: up to the first ancestor of the same program, and every
    process under that."""
    root = pid
    while up.get(root, 0) > 1 and exe.get(up[root]) == exe.get(pid):
        root = up[root]
    kids = {}
    for p, pp in up.items():
        kids.setdefault(pp, []).append(p)
    out, todo = set(), [root]
    while todo:
        p = todo.pop()
        if p in out:
            continue
        out.add(p)
        todo += kids.get(p, [])
    return out


def connections():
    """{pid: [(proto, ip, port)]} for connections to other computers."""
    try:
        out = subprocess.run(SS, capture_output=True, text=True, timeout=3).stdout
    except (OSError, subprocess.SubprocessError):
        return {}
    found = {}
    for line in out.splitlines():
        cols = line.split()
        if len(cols) < 6:
            continue
        proto, peer = cols[0], cols[4]
        host, _, port = peer.rpartition(":")
        host = host.strip("[]").split("%")[0]
        if host.startswith("::ffff:"):
            host = host[7:]
        try:
            ip = ipaddress.ip_address(host)
        except ValueError:
            continue
        if ip.is_loopback or ip.is_unspecified or ip.is_multicast or ip.is_link_local:
            continue
        for pid in re.findall(r"pid=(\d+)", line):
            found.setdefault(int(pid), []).append((proto, str(ip), int(port) if port.isdigit() else 0))
    return found


class Names:
    """Reverse lookups, in the background, remembered: the name of the site an address belongs to."""

    def __init__(self, on_found):
        self.known, self.asked = {}, set()
        self.on_found = on_found
        self.lock = threading.Lock()

    def get(self, ip):
        if NO_DNS:
            return ""
        with self.lock:
            if ip in self.known:
                return self.known[ip]
            if ip in self.asked or len(self.asked) - len(self.known) > 16:
                return ""
            self.asked.add(ip)
        threading.Thread(target=self.look, args=(ip,), daemon=True).start()
        return ""

    def look(self, ip):
        try:
            name = socket.gethostbyaddr(ip)[0]
        except (OSError, UnicodeError):
            name = ""
        with self.lock:
            self.known[ip] = name
        if name:
            self.on_found()


class Inotify:
    def __init__(self):
        libc = ctypes.CDLL(ctypes.util.find_library("c"), use_errno=True)
        self.libc = libc
        self.fd = libc.inotify_init1(os.O_NONBLOCK | os.O_CLOEXEC)
        if self.fd < 0:
            raise OSError(ctypes.get_errno(), "inotify_init1")
        self.watched = {}

    def watch(self, path, mask):
        if path in self.watched:
            return True
        wd = self.libc.inotify_add_watch(self.fd, path.encode(), mask)
        if wd < 0:
            return False
        self.watched[path] = wd
        return True

    def read(self):
        try:
            data = os.read(self.fd, 65536)
        except BlockingIOError:
            return []
        out, i = [], 0
        while i + 16 <= len(data):
            wd, mask, cookie, length = struct.unpack_from("iIII", data, i)
            name = data[i + 16:i + 16 + length].rstrip(b"\0").decode(errors="replace")
            out.append((wd, mask, name))
            i += 16 + length
        return out


class Watch:
    def __init__(self):
        self.opened = {}   # device: opens seen minus closes, since the watch started
        self.last = None
        self.unwatchable = []
        self.wake = threading.Event()
        self.names = Names(self.wake.set)
        self.flashed = {}  # device: when it last flashed
        self.in_use = False
        self.awl_listening = False  # awl's own clean mic or Lex has the mic: its opening isn't a flash

    def look(self):
        cams, mics = devices()
        held = holders(cams + mics)
        users = {"mic": [], "camera": []}
        brokered = {"mic": False, "camera": False}
        for kind, paths in (("camera", cams), ("mic", mics)):
            seen = set()
            for path in paths:
                pids = held.get(os.path.realpath(path), [])
                for pid in pids:
                    name = comm(pid)
                    if name in BROKERS:
                        brokered[kind] = True
                        continue
                    if pid not in seen:
                        seen.add(pid)
                        users[kind].append({"name": nice_name(pid), "pid": pid, "how": "device"})
                # a camera asleep is open nowhere: a count that went wrong (a close never seen) is put right
                if kind == "camera" and self.opened.get(path, 0) > len(pids) and camera_idle(path):
                    self.opened[path] = len(pids)
                # open somewhere we can't see into: another user's program
                if self.opened.get(path, 0) > len(pids):
                    users[kind].append({"name": hidden_name(), "pid": 0, "how": "hidden", "device": os.path.basename(path)})
        mic_pw, cam_pw, clean_listening = pipewire_users()
        self.awl_listening = clean_listening
        # through PipeWire: shown even if PipeWire hasn't opened the device yet (it's starting)
        for kind, found in (("mic", mic_pw), ("camera", cam_pw)):
            for e in found:
                if not any(u["pid"] == e["pid"] and e["pid"] for u in users[kind]):
                    users[kind].append(e)
            # PipeWire holding the mic open with no app recording: "Audio service", unless it's for
            # awl itself (its clean mic keeps it open all the time; Lex listens for its name)
            if brokered[kind] and not found and not (kind == "mic" and clean_listening):
                users[kind].append({"name": "Audio service" if kind == "mic" else "Camera service", "pid": 0, "how": "broker"})
        # an unnamed hidden user next to named ones is one of them, as far as can be told
        for kind in users:
            hidden = [u for u in users[kind] if u["how"] == "hidden"]
            if hidden:
                users[kind] = [u for u in users[kind] if u["how"] != "hidden"] + hidden[:1]
        # where each of them is connected
        if users["mic"] or users["camera"]:
            conns = connections()
            if conns:
                up, exe = parents()
                for kind in ("mic", "camera"):
                    for u in users[kind]:
                        if not u.get("pid"):
                            continue
                        seen, to = set(), []
                        for p in app_pids(u["pid"], up, exe):
                            for proto, ip, port in conns.get(p, []):
                                if (ip, port) in seen:
                                    continue
                                seen.add((ip, port))
                                e = {"ip": ip, "port": port, "proto": proto}
                                name = self.names.get(ip)
                                if name:
                                    e["host"] = name
                                to.append(e)
                        if to:
                            u["to"] = sorted(to, key=lambda e: (e["proto"], e["ip"], e["port"]))[:12]
        self.in_use = bool(users["mic"] or users["camera"])
        users["unwatched"] = self.unwatchable
        return users

    def tell(self, opened=()):
        """`opened`: the devices opened since the last look. Opened and closed again with nobody seen
        holding them: a short flash, unless it was a listing of the devices (several of one kind at
        once, as a system service checking which cameras there are does every few seconds here),
        and at most once in 2 minutes for each device, so something that keeps checking can't keep
        it lit."""
        now = self.look()
        by_kind = {}
        for path in opened:
            by_kind.setdefault("camera" if "video" in os.path.basename(path) else "mic", set()).add(path)
        for kind, paths in by_kind.items():
            if kind == "camera" and len(paths) >= 2:
                continue  # every camera node at once: a listing, not anyone watching
            fresh = [p for p in paths if time.monotonic() - self.flashed.get(p, -1e9) > 120]
            if not fresh:
                continue
            for p in fresh:
                self.flashed[p] = time.monotonic()
            if not now.get(kind) and not (kind == "mic" and self.awl_listening):
                # opened and closed again before anyone could be seen holding it (a single photo,
                # a quick listen): said once, as it's over
                sys.stdout.write(json.dumps({"brief": kind}) + "\n")
                sys.stdout.flush()
        line = json.dumps(now, sort_keys=True)
        if line != self.last:
            self.last = line
            sys.stdout.write(line + "\n")
            sys.stdout.flush()

    def pactl(self):
        """PipeWire's own news: a stream starting, stopping or moving."""
        while True:
            try:
                p = subprocess.Popen(["pactl", "subscribe"], stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, text=True)
                for line in p.stdout:
                    if "source-output" in line or "'source'" in line:
                        self.wake.set()
                p.wait()
            except OSError:
                pass
            time.sleep(2)

    def run(self):
        if ONCE:
            self.tell()
            return
        ino = Inotify()
        def watch_all():
            cams, mics = devices()
            self.unwatchable = []
            for path in cams + mics:
                if ino.watch(path, IN_OPEN | IN_CLOSE_WRITE | IN_CLOSE_NOWRITE):
                    self.opened.setdefault(path, len(holders([path]).get(os.path.realpath(path), [])))
                else:
                    self.unwatchable.append(os.path.basename(path))
            ino.watch(DEV, IN_CREATE | IN_DELETE)           # a camera plugged in
            ino.watch(os.path.join(DEV, "snd"), IN_CREATE | IN_DELETE)
        watch_all()
        paths = {wd: p for p, wd in ino.watched.items()}
        threading.Thread(target=self.pactl, daemon=True).start()
        r, w = os.pipe()
        def nudge():
            while True:
                self.wake.wait()
                self.wake.clear()
                os.write(w, b"x")
        threading.Thread(target=nudge, daemon=True).start()
        self.tell()
        while True:
            # in use: connections change on their own, so a look every 3 s
            ready, _, _ = select.select([ino.fd, r], [], [], 3 if self.in_use else 30)
            changed = False
            kinds = set()
            if r in ready:
                os.read(r, 64)
                changed = True
            if ino.fd in ready:
                for wd, mask, name in ino.read():
                    path = paths.get(wd)
                    if mask & (IN_CREATE | IN_DELETE):
                        watch_all()
                        paths = {wd: p for p, wd in ino.watched.items()}
                    elif path:
                        if mask & IN_OPEN:
                            self.opened[path] = self.opened.get(path, 0) + 1
                            kinds.add(path)
                        elif mask & (IN_CLOSE_WRITE | IN_CLOSE_NOWRITE):
                            self.opened[path] = max(0, self.opened.get(path, 0) - 1)
                    changed = True
            if not ready and self.in_use:
                self.tell()
                continue
            if not ready:
                # now and then, in case a count went wrong: what's seen open is the least it can be
                for path in list(self.opened):
                    seen = len(holders([path]).get(os.path.realpath(path), []))
                    if self.opened[path] < seen:
                        self.opened[path] = seen
                changed = True
            if changed:
                time.sleep(0.15)  # a burst of opens (a program probing every camera) settles first
                for wd, mask, name in ino.read():
                    path = paths.get(wd)
                    if path and mask & IN_OPEN:
                        self.opened[path] = self.opened.get(path, 0) + 1
                        kinds.add(path)
                    elif path and mask & (IN_CLOSE_WRITE | IN_CLOSE_NOWRITE):
                        self.opened[path] = max(0, self.opened.get(path, 0) - 1)
                self.tell(kinds)


if __name__ == "__main__":
    try:
        Watch().run()
    except KeyboardInterrupt:
        pass
