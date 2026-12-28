"""Clipper: awl's screenshots and screen recordings.

    clipper.py serve        the shell talks to it in lines of JSON (Clipper.qml)
    clipper.py mute FILE    takes the sound out of a recording (keeps the picture as it is)
    clipper.py fit FILE MB  makes a recording small enough to send (the Discord preset does this)
    clipper.py app          opens Clipper's app window (ClipperApp.qml), or brings it forward

Pictures go to ~/Pictures/Clipper and recordings to ~/Videos/Clipper, each tagged in Files Plus
(Clipper › Screenshots, Clipper › Recordings). Recording is done by gpu-screen-recorder on the
graphics chip; it also keeps the last 30 seconds ready when that is on (the "replay").
Settings live in ~/.config/awl/clipper.json, written by the shell and Config.
"""
import ctypes
import glob
import json
import os
import shutil
import signal
import subprocess
import sys
import tempfile
import threading
import time

HOME = os.path.expanduser("~")
SETTINGS = os.path.join(HOME, ".config/awl/clipper.json")
RUNTIME = os.environ.get("XDG_RUNTIME_DIR") or tempfile.gettempdir()
HERE = os.path.dirname(os.path.abspath(__file__))
DEFAULTS = {
    "fps": 60,
    "kbps": 0,             # 0: the recorder picks (very high quality); else this many kilobits a second
    "cursor": True,
    "format": "png",       # pictures: png or jpg
    "replay": True,        # keep the last seconds ready
    "replaySeconds": 30,
    "replayFps": 30,       # the replay records all the time: 60 costs about twice the graphics chip
    "discordMB": 20,
    "mic": False,
    "sound": True,         # what the computer plays
    "quality": "native",   # native, a height like "720", "discord", or "preset:<id>"
    "presets": [],         # { id, name, height (0 = screen), fps, kbps }
    "pictures": "~/Pictures/Clipper",
    "videos": "~/Videos/Clipper",
}
HEIGHTS = [144, 240, 360, 480, 720, 1080, 1440, 2160, 2880, 4320]


def settings():
    out = dict(DEFAULTS)
    try:
        with open(SETTINGS) as f:
            out.update(json.load(f))
    except Exception:
        pass
    return out


def folder(kind):
    path = os.path.expanduser(settings()["pictures" if kind == "picture" else "videos"])
    os.makedirs(path, exist_ok=True)
    return path


def new_name(kind, ext):
    stamp = time.strftime("%Y-%m-%d %H-%M-%S")
    base = ("Screenshot " if kind == "picture" else "Recording ") + stamp
    path = os.path.join(folder(kind), f"{base}.{ext}")
    n = 2
    while os.path.exists(path):
        path = os.path.join(folder(kind), f"{base} ({n}).{ext}")
        n += 1
    return path


def tag(path, kind):
    """Clipper › Screenshots or Clipper › Recordings in Files Plus (it adds the file if it must)."""
    sub = "Screenshots" if kind == "picture" else "Recordings"
    try:
        subprocess.Popen([os.path.join(HERE, "files-plus"), "tag", path, "-t", f"Clipper/{sub}", "--app", "Clipper"],
                         stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, start_new_session=True)
    except OSError:
        pass


def die_with_parent():
    """A recorder this starts stops when this stops (so none is left recording)."""
    try:
        ctypes.CDLL("libc.so.6").prctl(1, signal.SIGTERM)  # PR_SET_PDEATHSIG
    except Exception:
        pass


def probe(path):
    """Length in seconds, width, height, and whether it has sound."""
    try:
        out = json.loads(subprocess.run(["ffprobe", "-v", "error", "-show_entries", "format=duration:stream=codec_type,width,height",
                                         "-of", "json", path], capture_output=True, text=True, timeout=20).stdout)
    except Exception:
        return {"seconds": 0, "w": 0, "h": 0, "sound": False}
    streams = out.get("streams", [])
    video = next((s for s in streams if s.get("codec_type") == "video"), {})
    return {"seconds": float(out.get("format", {}).get("duration") or 0), "w": video.get("width", 0), "h": video.get("height", 0),
            "sound": any(s.get("codec_type") == "audio" for s in streams)}


def note(line):
    """A line in the recorder's log, after what it says itself: how a recording ended, to find out why."""
    try:
        with open(os.path.join(RUNTIME, "awl-clipper-rec.log"), "a") as f:
            f.write(line + "\n")
    except OSError:
        pass


class Spawner:
    """Starts the recorders from one thread that lasts as long as Clipper: the kernel stops a
    recorder when the thread that started it ends (die_with_parent), so a short-lived thread won't do."""
    def __init__(self):
        import queue
        self.jobs = queue.Queue()
        threading.Thread(target=self.loop, daemon=True).start()

    def loop(self):
        while True:
            cmd, log, box, done = self.jobs.get()
            try:
                box.append(subprocess.Popen(cmd, stdin=subprocess.DEVNULL, stdout=log, stderr=log, preexec_fn=die_with_parent))
            except Exception as e:
                box.append(e)
            done.set()

    def start(self, cmd, log):
        box, done = [], threading.Event()
        self.jobs.put((cmd, log, box, done))
        done.wait()
        if isinstance(box[0], Exception):
            raise box[0]
        return box[0]


# ------------------------------------------------------------------------------- after recording

def mute(path):
    """The same recording without sound, in place."""
    tmp = path + ".mute.mp4"
    r = subprocess.run(["ffmpeg", "-v", "error", "-y", "-i", path, "-map", "0:v", "-c", "copy", "-an", tmp], capture_output=True)
    if r.returncode == 0:
        os.replace(tmp, path)
        return True
    try:
        os.remove(tmp)
    except OSError:
        pass
    return False


def scale_to(path, height, tell=None):
    """Makes a recording this many lines high (the recorder records the whole screen)."""
    info = probe(path)
    if not info["h"] or info["h"] <= height:
        return path
    tmp = path + ".small.mp4"
    width = round(info["w"] * height / info["h"] / 2) * 2
    if not encode(path, tmp, width, height, None, info, tell, "Making it smaller"):
        return path
    os.replace(tmp, path)
    return path


def fit(path, mb, tell=None):
    """Smaller than mb megabytes (with a little room), as sharp as that allows: the lower the
    bitrate it can have, the fewer lines it gets."""
    limit = mb * 1000 * 1000
    if os.path.getsize(path) <= limit:
        return path
    info = probe(path)
    if info["seconds"] <= 0:
        return path
    sound = 96 if info["sound"] else 0
    for room in (0.92, 0.8, 0.68):
        total = limit * 8 * room / info["seconds"] / 1000  # kilobits a second for all of it
        video = max(60, total - sound)
        height = 1080 if video >= 5000 else 720 if video >= 1800 else 480 if video >= 800 else 360 if video >= 450 else 240 if video >= 220 else 144
        height = min(height, info["h"] or height)
        width = round((info["w"] or 1920) * height / (info["h"] or 1080) / 2) * 2
        tmp = path + ".fit.mp4"
        if not encode(path, tmp, width, height, int(video), info, tell, "Making it fit Discord"):
            return path
        if os.path.getsize(tmp) <= limit:
            os.replace(tmp, path)
            return path
    os.replace(tmp, path)  # as small as it got
    return path


def video_chips():
    """The graphics chips' render nodes and their drivers: [("/dev/dri/renderD128", "i915"), ...]."""
    found = []
    for node in sorted(glob.glob("/sys/class/drm/renderD*")):
        try:
            found.append(("/dev/dri/" + os.path.basename(node), os.path.basename(os.readlink(node + "/device/driver"))))
        except OSError:
            continue
    return found


def encode(src, dest, width, height, kbps, info, tell, words):
    """Encodes on the graphics chip (quick): an Intel or AMD one (VA-API), else an NVIDIA one (NVENC);
    on the processor if neither works."""
    fps = ["-r", "30"] if kbps is not None else []
    audio = (["-c:a", "aac", "-b:a", "96k"] if info["sound"] else ["-an"])
    rate = ["-b:v", f"{kbps}k", "-maxrate", f"{kbps}k", "-bufsize", f"{kbps * 2}k"] if kbps else []
    chips = video_chips()
    tries = []
    vaapi = next((node for node, driver in chips if driver in ("i915", "xe", "amdgpu", "radeon")), None)
    if vaapi:
        tries.append(["ffmpeg", "-v", "error", "-y", "-vaapi_device", vaapi, "-i", src, "-vf", f"format=nv12,hwupload,scale_vaapi=w={width}:h={height}",
                      "-c:v", "h264_vaapi"] + (rate + ["-rc_mode", "CBR"] if kbps else ["-qp", "24"]) + fps + audio)
    if any(driver == "nvidia" for _, driver in chips):
        tries.append(["ffmpeg", "-v", "error", "-y", "-i", src, "-vf", f"scale={width}:{height}", "-c:v", "h264_nvenc", "-preset", "p4"]
                     + (rate + ["-rc", "cbr"] if kbps else ["-rc", "vbr", "-cq", "24"]) + fps + audio)
    tries.append(["ffmpeg", "-v", "error", "-y", "-i", src, "-vf", f"scale={width}:{height}", "-c:v", "libx264", "-preset", "veryfast"]
                 + (rate if kbps else ["-crf", "23"]) + fps + audio)
    for cmd in tries:
        cmd = cmd + ["-progress", "pipe:1", "-movflags", "+faststart", dest]
        p = subprocess.Popen(cmd, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, text=True)
        for line in p.stdout:
            if line.startswith("out_time_us=") and tell and info["seconds"]:
                try:
                    tell(words, min(0.99, int(line.split("=")[1]) / 1e6 / info["seconds"]))
                except ValueError:
                    pass
        if p.wait() == 0 and os.path.exists(dest) and os.path.getsize(dest) > 0:
            return True
    return False


# ------------------------------------------------------------------------------- the service

class Clipper:
    def __init__(self):
        self.lock = threading.Lock()
        self.rec = None       # the recording: {proc, path, started, quality}
        self.replay = None    # the recorder keeping the last seconds: {proc, dir, key}
        self.spawner = Spawner()

    def send(self, obj):
        with self.lock:
            sys.stdout.write(json.dumps(obj) + "\n")
            sys.stdout.flush()

    def tell(self, words, part):
        self.send({"t": "busy", "words": words, "part": round(part, 3)})

    # ---- what to record with
    def audio(self, s):
        out = []
        if s.get("sound"):
            out.append("default_output")
        if s.get("mic"):
            out.append("default_input")
        return ["-a", "|".join(out)] if out else []

    def quality(self, s):
        """{height, fps, kbps, discord} from the quality picked."""
        q = str(s.get("quality") or "native")
        out = {"height": 0, "fps": int(s.get("fps") or 60), "kbps": int(s.get("kbps") or 0), "discord": False}
        if q == "discord":
            out.update(height=720, fps=30, kbps=3500, discord=True)
        elif q.startswith("preset:"):
            p = next((p for p in s.get("presets") or [] if str(p.get("id")) == q[7:]), None)
            if p:
                out.update(height=int(p.get("height") or 0), fps=int(p.get("fps") or out["fps"]), kbps=int(p.get("kbps") or 0))
        elif q.isdigit():
            out["height"] = int(q)
        return out

    def recorder(self, where, q, s, output):
        cmd = ["gpu-screen-recorder", "-w", where["w"]]
        if where.get("region"):
            cmd += ["-region", where["region"]]
        cmd += ["-f", str(q["fps"]), "-k", "h264", "-c", "mp4", "-cursor", "yes" if s.get("cursor", True) else "no"]
        if q.get("height"):  # made this many lines high as it records (the width follows the screen's shape)
            cmd += ["-s", f"{q['height'] * 4}x{q['height']}"]
        cmd += ["-bm", "cbr", "-q", str(q["kbps"])] if q["kbps"] else ["-q", "very_high"]
        cmd += (["-a", s["audio"]] if s.get("audio") else self.audio(s)) + ["-o", output]
        return cmd

    def where(self, req):
        """gpu-screen-recorder's -w: a screen by name, or a box of it in its own pixels."""
        if req.get("area") in ("box", "window") and req.get("w"):
            # in the layout's own coordinates, as slurp gives them (the recorder turns them into pixels)
            x, y = round(req.get("ox", 0) + req["x"]), round(req.get("oy", 0) + req["y"])
            w, h = round(req["w"]) // 2 * 2, round(req["h"]) // 2 * 2
            return {"w": "region", "region": f"{w}x{h}+{x}+{y}"}
        return {"w": req.get("output") or "screen"}

    # ---- pictures
    def freeze(self, req):
        """The screen as it is now, for picking a box over a still picture."""
        path = os.path.join(RUNTIME, f"awl-clipper-{req.get('output', 'screen')}.png")
        cmd = ["grim", "-l", "0"] + (["-o", req["output"]] if req.get("output") else []) + [path]
        r = subprocess.run(cmd, capture_output=True, text=True)
        return {"path": path} if r.returncode == 0 else {"error": (r.stderr or "grim isn't installed").strip()}

    def shot(self, req):
        s = settings()
        ext = "jpg" if s.get("format") == "jpg" else "png"
        path = new_name("picture", ext)
        if req.get("from"):  # out of the still picture taken when Print was pressed: a box of it, or all of it
            crop = []
            if req.get("w"):
                sc = float(req.get("scale") or 1)
                x, y, w, h = (round(req[k] * sc) for k in ("x", "y", "w", "h"))
                crop = ["-vf", f"crop={w}:{h}:{x}:{y}"]
            r = subprocess.run(["ffmpeg", "-v", "error", "-y", "-i", req["from"]] + crop
                               + (["-q:v", "2"] if ext == "jpg" else []) + [path], capture_output=True, text=True)
        elif req.get("w"):  # a box of the screen as it is now (in the layout's coordinates, as grim takes them)
            g = f"{round(req.get('ox', 0) + req['x'])},{round(req.get('oy', 0) + req['y'])} {round(req['w'])}x{round(req['h'])}"
            r = subprocess.run(["grim", "-g", g] + (["-t", "jpeg", "-q", "92"] if ext == "jpg" else []) + [path], capture_output=True, text=True)
        else:
            r = subprocess.run(["grim"] + (["-t", "jpeg", "-q", "92"] if ext == "jpg" else []) + (["-o", req["output"]] if req.get("output") else []) + [path],
                               capture_output=True, text=True)
        if r.returncode != 0:
            return {"error": (r.stderr or "The picture couldn't be taken.").strip()}
        tag(path, "picture")
        return {"path": path, "kind": "picture"}

    # ---- recordings
    def start(self, req):
        if self.rec:
            return {"error": "Already recording."}
        if not shutil.which("gpu-screen-recorder"):
            return {"error": "gpu-screen-recorder isn't installed."}
        s = settings()
        for k in ("mic", "sound", "audio"):  # audio: a PipeWire source instead (Clipper's sound mixer)
            if k in req:
                s[k] = req[k]
        q = self.quality(s)
        path = new_name("video", "mp4")
        cmd = self.recorder(self.where(req), q, s, path)
        log = open(os.path.join(RUNTIME, "awl-clipper-rec.log"), "w")
        proc = self.spawner.start(cmd, log)
        time.sleep(0.6)
        if proc.poll() is not None:
            return {"error": "The recorder stopped at once: " + open(log.name).read().strip()[-300:]}
        self.rec = {"proc": proc, "path": path, "started": time.time(), "q": q, "paused": None, "away": 0.0}
        threading.Thread(target=self.watch, daemon=True).start()
        return {"ok": True, "path": path, "name": os.path.basename(path), "discord": q["discord"], "limit": s["discordMB"]}

    def watch(self):
        """How long and how big, twice a second, while recording."""
        while self.rec:
            r = self.rec
            try:
                size = os.path.getsize(r["path"])
            except OSError:
                size = 0
            now = time.time()
            away = r["away"] + (now - r["paused"] if r["paused"] else 0)
            self.send({"t": "rec", "seconds": round(now - r["started"] - away, 1), "size": size, "paused": bool(r["paused"])})
            if r["proc"].poll() is not None:
                self.rec = None
                note(f"awl: the recorder ended by itself after {now - r['started']:.1f} s, code {r['proc'].returncode}")
                self.send({"t": "stopped"})
                self.after(r["path"], r["q"])
                return
            time.sleep(0.5)

    def pause(self, req):
        """Pauses the recording, or carries on with it (the recorder leaves the pause out)."""
        r = self.rec
        if not r:
            return {"ok": False}
        r["proc"].send_signal(signal.SIGUSR2)
        if r["paused"]:
            r["away"] += time.time() - r["paused"]
            r["paused"] = None
        else:
            r["paused"] = time.time()
        return {"ok": True, "paused": bool(r["paused"])}

    def stop(self, req):
        r = self.rec
        if not r:
            return {"ok": False}
        note(f"awl: stopped after {time.time() - r['started']:.1f} s, by {req.get('why') or 'something that gave no reason'}")
        self.rec = None
        if r["paused"]:
            r["proc"].send_signal(signal.SIGUSR2)  # carries on first, so it finishes the file properly
        r["proc"].send_signal(signal.SIGINT)  # it finishes the file
        try:
            r["proc"].wait(timeout=20)
        except subprocess.TimeoutExpired:
            r["proc"].kill()
        self.send({"t": "stopped"})
        threading.Thread(target=self.after, args=(r["path"], r["q"]), daemon=True).start()
        return {"ok": True}

    def after(self, path, q):
        """A finished recording: made the size its quality asks, tagged, and shown for review."""
        if not os.path.exists(path) or os.path.getsize(path) == 0 or not probe(path)["w"]:
            # it ended before its first picture: the file is empty or can't be played, so it goes
            why = ""
            try:
                lines = [l.strip() for l in open(os.path.join(RUNTIME, "awl-clipper-rec.log")) if l.strip()]
                why = next((l for l in reversed(lines) if l.startswith("awl: ") or "error" in l.lower()), "")
            except OSError:
                pass
            if os.path.exists(path) and os.path.getsize(path) < 64 * 1024:
                os.remove(path)
            self.send({"t": "done", "error": "The recording stopped before anything was recorded"
                       + (" (" + why.removeprefix("awl: ") + ")" if why else "") + "."})
            return
        try:
            if q.get("discord"):
                fit(path, float(settings()["discordMB"]), self.tell)
        except Exception as e:
            self.send({"t": "busy", "words": f"Couldn't finish: {e}", "part": 1})
        tag(path, "video")
        self.send({"t": "done", "path": path, "kind": "video", "discord": q.get("discord", False)})

    # ---- the last seconds
    def replay_key(self, s):
        return json.dumps([s.get("replaySeconds"), s.get("replayFps"), s.get("kbps"), s.get("mic"), s.get("sound"), s.get("cursor")])

    def replay_settings(self, s):
        """The replay records all the time, so the mic only with its own setting (replayMic), never
        just because recordings take it."""
        return dict(s, mic=bool(s.get("mic") and s.get("replayMic", False)))

    def replay_on(self, req):
        s = self.replay_settings(settings())
        if not s.get("replay") or not shutil.which("gpu-screen-recorder"):
            self.replay_off({})
            return {"on": False}
        key = self.replay_key(s) + str(req.get("output"))
        if self.replay and self.replay["key"] == key and self.replay["proc"].poll() is None:
            return {"on": True}
        self.replay_off({})
        d = os.path.join(RUNTIME, "awl-clipper-replay")
        os.makedirs(d, exist_ok=True)
        q = {"fps": int(s.get("replayFps") or 30), "kbps": int(s.get("kbps") or 0), "height": 0, "discord": False}
        cmd = self.recorder({"w": req.get("output") or "screen"}, q, s, d)
        cmd += ["-r", str(int(s.get("replaySeconds") or 30))]
        log = open(os.path.join(RUNTIME, "awl-clipper-replay.log"), "w")
        proc = self.spawner.start(cmd, log)
        self.replay = {"proc": proc, "dir": d, "key": key}
        return {"on": True}

    def replay_off(self, req):
        if self.replay:
            p = self.replay["proc"]
            self.replay = None
            if p.poll() is None:
                p.terminate()
                try:
                    p.wait(timeout=5)
                except subprocess.TimeoutExpired:
                    p.kill()
        return {"on": False}

    def clip(self, req):
        """Saves the last seconds and moves them to the recordings."""
        r = self.replay
        if not r or r["proc"].poll() is not None:
            return {"error": "The last seconds aren't being kept. Turn it on in Clipper's settings."}
        before = set(glob.glob(os.path.join(r["dir"], "*.mp4")))
        r["proc"].send_signal(signal.SIGUSR1)

        def wait():
            for _ in range(100):
                time.sleep(0.2)
                new = [f for f in glob.glob(os.path.join(r["dir"], "*.mp4")) if f not in before]
                if new:
                    f = new[0]
                    last = -1
                    while os.path.getsize(f) != last:  # still being written
                        last = os.path.getsize(f)
                        time.sleep(0.3)
                    path = new_name("video", "mp4").replace("Recording ", "Clip ")
                    shutil.move(f, path)
                    self.after(path, self.quality(settings()))
                    return
            self.send({"t": "done", "error": "The last seconds couldn't be saved."})
        threading.Thread(target=wait, daemon=True).start()
        return {"ok": True}

    def status(self, req):
        return {"tools": {t: bool(shutil.which(t)) for t in ("gpu-screen-recorder", "grim", "ffmpeg", "wl-copy")},
                "recording": bool(self.rec), "replay": bool(self.replay and self.replay["proc"].poll() is None),
                "heights": HEIGHTS}

    def serve(self):
        self.send({"t": "ready"})
        for line in sys.stdin:
            try:
                req = json.loads(line)
            except ValueError:
                continue
            cmd = req.get("cmd", "")
            fn = {"freeze": self.freeze, "shot": self.shot, "start": self.start, "stop": self.stop, "pause": self.pause, "clip": self.clip,
                  "replay-on": self.replay_on, "replay-off": self.replay_off, "status": self.status}.get(cmd)

            def run(fn=fn, req=req):
                try:
                    out = fn(req) if fn else {"error": f"Unknown: {cmd}"}
                except Exception as e:
                    out = {"error": str(e)}
                out["id"] = req.get("id")
                self.send(out)
            threading.Thread(target=run, daemon=True).start()
        self.replay_off({})
        if self.rec:
            self.stop({"why": "awl's shell closing or reloading"})


TABS = {"projects": 0, "record": 1, "camera": 2}


def thumbs(videos, out):
    """thumbs VIDEOS OUT: a picture from inside each recording in VIDEOS, as OUT/NAME.jpg (Clipper's
    Projects tab), made only where there is none yet or the recording is newer."""
    os.makedirs(out, exist_ok=True)
    try:
        names = sorted(os.listdir(videos))
    except OSError:
        return
    for n in names:
        if not n.lower().endswith((".mp4", ".mkv", ".webm", ".mov")):
            continue
        src, dest = os.path.join(videos, n), os.path.join(out, n + ".jpg")
        try:
            if os.path.exists(dest) and os.path.getmtime(dest) >= os.path.getmtime(src):
                continue
            subprocess.run(["ffmpegthumbnailer", "-i", src, "-o", dest + ".part.jpg", "-s", "360", "-q", "7"],
                           capture_output=True, timeout=30)
            if os.path.exists(dest + ".part.jpg"):
                os.replace(dest + ".part.jpg", dest)
        except (OSError, subprocess.TimeoutExpired):
            pass


def look(src, out, frames=12, peaks=600):
    """look VIDEO OUT: what Clipper's Record tab shows of a finished recording, as one line of JSON:
    {seconds, sound, w, h, bytes, frames: [OUT/NN.jpg pictures along it], peaks: [0..1 the sound's loudness along it]}."""
    import array
    os.makedirs(out, exist_ok=True)
    info = probe(src)
    secs = info["seconds"]
    from concurrent.futures import ThreadPoolExecutor

    def pic(i):
        dest = os.path.join(out, "%02d.jpg" % i)
        t = min(secs * (i + 0.5) / frames, max(0, secs - 0.25)) # not past the last frame
        try:
            subprocess.run(["ffmpeg", "-v", "error", "-y", "-ss", "%.3f" % t, "-i", src, "-frames:v", "1", "-vf", "scale=-2:96",
                            "-q:v", "6", dest], capture_output=True, timeout=20)
        except (OSError, subprocess.TimeoutExpired):
            return None
        return dest if os.path.exists(dest) else None

    def sound():
        if not info["sound"]:
            return b""
        try:
            return subprocess.run(["ffmpeg", "-v", "error", "-i", src, "-vn", "-ac", "1", "-ar", "4000", "-f", "s16le", "-"],
                                  capture_output=True, timeout=120).stdout
        except (OSError, subprocess.TimeoutExpired):
            return b""
    with ThreadPoolExecutor(max_workers=max(2, min(6, os.cpu_count() or 2))) as pool: # side by side: done sooner
        heard = pool.submit(sound)
        pics = [p for p in pool.map(pic, range(frames if secs > 0 else 0)) if p]
        raw = heard.result()
    loud = []
    if raw:
        a = array.array("h")
        a.frombytes(raw[:len(raw) // 2 * 2])
        if len(a):
            step = max(1, len(a) // peaks)
            loud = [max(abs(min(a[i:i + step])), abs(max(a[i:i + step]))) / 32768 for i in range(0, len(a), step)][:peaks]
            top = max(loud) or 1
            loud = [round(min(1, (v / top) ** 0.6), 3) for v in loud] # quiet parts still show
    try:
        size = os.path.getsize(src)
    except OSError:
        size = 0
    print(json.dumps({"seconds": secs, "sound": info["sound"], "w": info["w"], "h": info["h"], "bytes": size,
                      "frames": pics, "peaks": loud}), flush=True)


def app(tab=""):
    """Clipper's app window: one at a time, so a second start brings the open one forward. TAB:
    projects, record or camera (the app search's Camera opens it on camera)."""
    qml = os.path.join(os.path.dirname(HERE), "ClipperApp.qml")
    told = subprocess.run(["qs", "-p", qml, "ipc", "call", "clipperapp", "show"], capture_output=True, timeout=10)
    if told.returncode == 0:
        if tab in TABS:
            subprocess.run(["qs", "-p", qml, "ipc", "call", "clipperapp", "page", str(TABS[tab])], capture_output=True, timeout=10)
        try:
            for c in json.loads(subprocess.run(["hyprctl", "clients", "-j"], capture_output=True, text=True, timeout=5).stdout):
                if c.get("class") == "awl-clipper":
                    subprocess.run(["hyprctl", "dispatch", f'hl.dsp.focus({{ window = "address:{c['address']}" }})'], capture_output=True, timeout=5)
        except Exception:
            pass
        return
    env = dict(os.environ, PIPEWIRE_PROPS='{ application.name = "Clipper" node.name = "awl-clipper" application.icon-name = "awl-clipper" }')
    if tab in TABS:
        env["AWL_CLIPPER_TAB"] = str(TABS[tab])
    subprocess.Popen(["qs", "-p", qml], env=env, stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL,
                     stderr=subprocess.DEVNULL, start_new_session=True)


if __name__ == "__main__":
    a = sys.argv[1:]
    if a[:1] == ["app"]:
        app(a[1] if len(a) > 1 else "")
    elif a[:1] == ["look"] and len(a) == 3:
        look(a[1], a[2])
    elif a[:1] == ["thumbs"] and len(a) == 3:
        thumbs(a[1], a[2])
    elif a[:1] == ["serve"]:
        Clipper().serve()
    elif a[:1] == ["mute"] and len(a) == 2:
        sys.exit(0 if mute(a[1]) else 1)
    elif a[:1] == ["fit"] and len(a) == 3:
        fit(a[1], float(a[2]), lambda w, p: print(f"{w}: {p * 100:.0f}%", flush=True))
    elif a[:1] == ["probe"] and len(a) == 2:
        print(json.dumps(probe(a[1])))
    else:
        print(__doc__)
