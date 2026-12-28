#!/usr/bin/env python3
"""Lex: awl's voice commands. Runs while the shell wants it (Voice.qml), one JSON object a line
each way.

Listening starts two ways:
  - a key held (Super+Space): the shell sends {"listen": true} on press and {"stop": true} on release
  - the wake word (Config › Voice, "Lex" unless renamed): said anywhere in the room. Only that word
    is listened for, by Vosk with a grammar of one word: cheap enough to run all the time. Heard,
    a chime plays and what's said next is taken down until a pause.
What was said is turned into words by whisper.cpp (Notes' speech model), then matched against what Lex can do (`understand`): a fixed list,
never a free command. Lex does it, and says what it did (espeak-ng) when replies are on.

From the shell:
  {"config": {"wake": bool, "name": "lex", "mic": "" | source name, "replies": bool, "mine": bool}}
     mine: only your voice, while the key is held (voiceprint.py: other people's words are cut out
     before whisper hears them; needs your voice taught in Config › Voice)
  {"listen": true} / {"stop": true} / {"cancel": true}
  {"text": "open firefox"}            does what the words say, as if heard (typed, and for tests)
To the shell:
  {"state": "idle" | "listening" | "thinking"}, {"level": 0..1} while listening,
  {"heard": words}, {"did": what, "reply": words} or {"unknown": words, "reply": words},
  {"error": why}, {"ready": {"wake": bool, "whisper": bool, "vosk": bool}}

For tests: AWL_LEX_REC (a command whose output stands for the mic: 16 kHz mono s16le),
AWL_LEX_QUIET=1 (no chime or voice), AWL_LEX_DRY=1 (says what it would do, does nothing),
AWL_LEX_IPC (what stands for "qs -c awl").
"""
import difflib
import glob
import io
import json
import math
import os
import queue
import re
import shlex
import shutil
import subprocess
import sys
import threading
import time
import urllib.request
import wave

import numpy as np

HOME = os.path.expanduser("~")
DATA = os.path.join(os.environ.get("XDG_DATA_HOME") or os.path.join(HOME, ".local/share"), "awl")
RUNTIME = os.environ.get("XDG_RUNTIME_DIR") or "/tmp"
HERE = os.path.dirname(os.path.abspath(__file__))
AWL = os.path.dirname(HERE)
sys.path.insert(0, HERE)
import learned  # noqa: E402  what Lex has learned from you (learned.py)
VOSK_MODEL = os.path.join(DATA, "vosk", "model-small-en-us")
WHISPER_DIR = os.path.join(DATA, "whisper")
RATE = 16000
CHUNK = 1600 * 2  # 0.1 s of 16-bit samples
QUIET = os.environ.get("AWL_LEX_QUIET") == "1"
DRY = os.environ.get("AWL_LEX_DRY") == "1"
# One command, from when you stop talking to what it does: at most this long. Past it, Lex stops and
# says so (you'd sooner do it yourself than wait). Speech to words and the brain get what's left.
LIMIT = float(os.environ.get("AWL_LEX_LIMIT") or 15)
SLOW = "That was taking too long, so I stopped. Try again, or say it another way."
_clock = threading.local()


def start_clock():
    _clock.until = time.monotonic() + LIMIT


def time_left():
    return getattr(_clock, "until", time.monotonic() + LIMIT) - time.monotonic()
IPC = (os.environ.get("AWL_LEX_IPC") or "qs -c awl").split()

out_lock = threading.Lock()
config = {"wake": False, "name": "lex", "mic": "", "replies": True, "mine": False, "brain": False, "brainModel": "qwen2.5:3b", "brainOnline": "", "learn": True, "brainAuto": True}


def say(**m):
    with out_lock:
        sys.stdout.write(json.dumps(m) + "\n")
        sys.stdout.flush()


def run(cmd, wait=False, **kw):
    """Starts a program on its own (it outlives Lex); `wait`: its output, or None."""
    if DRY:
        say(dry=cmd)
        return "" if wait else None
    try:
        if wait:
            return subprocess.run(cmd, capture_output=True, text=True, timeout=kw.get("timeout", 10)).stdout
        subprocess.Popen(cmd, stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, start_new_session=True)
    except (OSError, subprocess.SubprocessError):
        return None


# ---------------------------------------------------------------- sound out: a chime and a voice
def chime_file():
    path = os.path.join(RUNTIME, "awl-lex-chime.wav")
    if os.path.exists(path):
        return path
    frames = bytearray()
    for i in range(int(0.16 * 22050)):
        t = i / 22050
        f = 880 if t < 0.07 else 1320  # two soft notes going up
        env = min(1, t / 0.005) * math.exp(-((t if t < 0.07 else t - 0.07) * 28))
        frames += int(9000 * env * math.sin(2 * math.pi * f * t)).to_bytes(2, "little", signed=True)
    with wave.open(path, "wb") as w:
        w.setnchannels(1)
        w.setsampwidth(2)
        w.setframerate(22050)
        w.writeframes(bytes(frames))
    return path


def chime():
    if QUIET:
        return
    player = shutil.which("pw-play") or shutil.which("paplay")
    if player:
        run([player, chime_file()])


speaking = threading.Event()
_told_no_voice = []


def speak(words):
    if QUIET or not config.get("replies") or not words:
        return
    engine = shutil.which("espeak-ng") or shutil.which("espeak")
    if not engine:
        if not _told_no_voice:
            _told_no_voice.append(True)  # once: the shell shows it, and Config › Voice offers to install it
            say(error="Spoken replies need espeak-ng: install it from Config › Voice › Spoken replies.")
        return
    speaking.set()  # what Lex says isn't taken for the wake word
    try:
        subprocess.run([engine, "-v", "en-us", "-s", "170", words], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=20)
    except (OSError, subprocess.SubprocessError):
        pass
    finally:
        time.sleep(0.3)
        speaking.clear()


# ---------------------------------------------------------------- the mic
class Mic:
    """Reads the mic, 0.1 s at a time, onto a queue, while running."""

    def __init__(self):
        self.proc = None
        self.chunks = queue.Queue(maxsize=600)

    def command(self):
        if os.environ.get("AWL_LEX_REC"):
            return shlex.split(os.environ["AWL_LEX_REC"])
        cmd = ["parec", f"--rate={RATE}", "--channels=1", "--format=s16le", "--latency-msec=50", "--client-name=awl-lex"]
        if config.get("mic"):
            cmd.append("--device=" + config["mic"])
        return cmd

    def start(self):
        if self.proc and self.proc.poll() is None:
            return True
        try:
            self.proc = subprocess.Popen(self.command(), stdout=subprocess.PIPE, stderr=subprocess.DEVNULL)
        except OSError as e:
            say(error=f"Can't open the mic: {e}")
            return False
        threading.Thread(target=self.pump, args=(self.proc,), daemon=True).start()
        return True

    def pump(self, proc):
        while True:
            b = proc.stdout.read(CHUNK)
            if not b:
                break
            try:
                self.chunks.put_nowait(b)
            except queue.Full:
                try:
                    self.chunks.get_nowait()
                except queue.Empty:
                    pass
        if proc is self.proc:
            self.chunks.put(None)  # the mic went away (not stopped by Lex)

    def drop_old(self):
        """All but the newest moment of what's waiting to be read (the mic going away is kept)."""
        while self.chunks.qsize() > 2:
            try:
                c = self.chunks.get_nowait()
            except queue.Empty:
                break
            if c is None:
                self.chunks.put(None)
                break

    def stop(self):
        proc, self.proc = self.proc, None  # first, so its end isn't taken for the mic going away
        if proc and proc.poll() is None:
            proc.terminate()
            try:
                proc.wait(2)
            except subprocess.TimeoutExpired:
                proc.kill()
        if proc and proc.stdout:
            proc.stdout.close()
        while not self.chunks.empty():
            try:
                self.chunks.get_nowait()
            except queue.Empty:
                break

    def read(self, timeout=1.0):
        try:
            return self.chunks.get(timeout=timeout)
        except queue.Empty:
            return b""


class Speakers:
    """What this computer itself is playing (the speakers' monitor), listened to for Lex's name
    while the wake word is on and something is playing: a song or video saying "Lex" isn't you.
    The clean mic already takes most of the computer's sound out of the mic (clean-mic.py); this
    catches what's left, and works without it. Nothing is kept: only when the name was last heard."""

    def __init__(self, lex):
        self.lex = lex
        self.proc = None
        self.heard_at = -1e9   # when the name was last heard in the computer's own sound
        self.rec = None
        self.for_name = None

    def command(self):
        if os.environ.get("AWL_LEX_MONITOR"):
            return shlex.split(os.environ["AWL_LEX_MONITOR"])
        return ["parec", f"--rate={RATE}", "--channels=1", "--format=s16le", "--latency-msec=50",
                "--client-name=awl-lex-speakers", "--device=@DEFAULT_MONITOR@"]

    def start(self):
        if self.proc and self.proc.poll() is None:
            return
        try:
            self.proc = subprocess.Popen(self.command(), stdout=subprocess.PIPE, stderr=subprocess.DEVNULL)
        except OSError:
            return
        threading.Thread(target=self.run, args=(self.proc,), daemon=True).start()

    def stop(self):
        proc, self.proc = self.proc, None
        if proc and proc.poll() is None:
            proc.terminate()
            try:
                proc.wait(2)
            except subprocess.TimeoutExpired:
                proc.kill()

    def recent(self, seconds=2.5):
        return time.monotonic() - self.heard_at < seconds

    def run(self, proc):
        quiet = 0
        while proc is self.proc:
            b = proc.stdout.read(CHUNK)
            if not b:
                break
            if level(b) < 60:  # nothing playing: no need to listen (and the recognizer starts afresh)
                quiet += 1
                if quiet == 20:
                    self.rec = None
                continue
            quiet = 0
            name = lex_name()
            if self.rec is None or self.for_name != name:
                model = self.lex.vosk()
                if not model:
                    continue
                import vosk
                self.rec = vosk.KaldiRecognizer(model, RATE, json.dumps([name, "hey " + name, "[unk]"]))
                self.for_name = name
            if self.rec.AcceptWaveform(b):
                heard = json.loads(self.rec.Result()).get("text", "")
            else:
                heard = json.loads(self.rec.PartialResult()).get("partial", "")
            if re.search(rf"\b{re.escape(name)}\b", heard):
                self.heard_at = time.monotonic()
                self.rec = None  # a new ear next time: after Reset() Vosk can give the name back again


def louder(pcm):
    """Quiet speech brought up to a good level for whisper (at most 8 times louder)."""
    x = np.frombuffer(pcm, np.int16).astype(np.float32)
    if not len(x):
        return pcm
    peak = float(np.percentile(np.abs(x), 99.9))
    gain = min(8.0, 16000.0 / peak) if peak > 0 else 1.0
    if gain <= 1.2:
        return pcm
    return np.clip(x * gain, -32767, 32767).astype(np.int16).tobytes()


def rms(pcm):
    """How loud 16-bit samples are (their root mean square)."""
    n = len(pcm) // 2
    if not n:
        return 0
    a = np.frombuffer(pcm[: n * 2], dtype="<i2").astype(np.float32)
    return float(np.sqrt(np.mean(a * a)))


def level(chunk):
    return rms(chunk) if chunk else 0


# ---------------------------------------------------------------- speech to words: whisper.cpp
def whisper_model():
    try:
        with open(os.path.join(WHISPER_DIR, "chosen")) as f:
            name = f.read().strip()
    except OSError:
        name = ""
    for n in ([name] if name else []) + ["small.en-q5_1", "base.en-q5_1", "base-q5_1"]:
        path = os.path.join(WHISPER_DIR, f"ggml-{n}.bin")
        if os.path.exists(path):
            return path
    found = sorted(glob.glob(os.path.join(WHISPER_DIR, "ggml-*.bin")))
    return found[0] if found else ""


class Whisper:
    """whisper.cpp, run once for each command. The model loads in a fraction of a second (it stays
    in memory between runs), and its listening window is cut to the command's length: whisper
    otherwise works through 30 seconds every time, 7 s here against about 1 s for a short command."""

    # A hint of the words to expect. Names only: given whole sentences ("Open Firefox."), whisper
    # sometimes wrote the sentence instead of what was said when the sound was unclear.
    def prompt(self):
        names = [a["name"] for a in desktop_entries() if a["id"].startswith("awl-")]
        name = lex_name().title()
        # A plain list: written "Lex: …", like a line of a script, it made whisper repeat what it
        # heard, or hear nothing, on short clips
        return ", ".join(dict.fromkeys(names + ["Discord", "open", "close", "minimize", "focus mode", "split screen", "volume", "brightness", "pause", "repeat", "search", "clip that", "screenshot", "workspace", "autosave", name])) + "."

    def ready(self):
        return bool(shutil.which("whisper-cli") and whisper_model())

    def start(self):
        return self.ready()

    def stop(self):
        pass

    def words(self, pcm, timeout=60):
        cli, model = shutil.which("whisper-cli"), whisper_model()
        if not cli or not model:
            raise RuntimeError("Lex needs Notes' speech model (whisper.cpp): get one in Notes.")
        seconds = len(pcm) / (RATE * 2)
        # 50 steps a second of sound, with some room, in whisper's blocks of 64; at most the whole 30 s.
        # Not under 384: at 256 a short clip ("rear left", 1.3 s) came back repeated over and over
        ctx = min(1500, max(384, int(math.ceil((seconds * 50 + 64) / 64) * 64)))
        path = os.path.join(RUNTIME, f"awl-lex-{os.getpid()}.wav")
        with wave.open(path, "wb") as w:
            w.setnchannels(1)
            w.setsampwidth(2)
            w.setframerate(RATE)
            w.writeframes(pcm)
        threads = str(max(1, min(4, os.cpu_count() or 2)))
        try:
            r = subprocess.run([cli, "-m", model, "-f", path, "-nt", "-np", "-l", "en", "-t", threads, "-ac", str(ctx), "--prompt", self.prompt()],
                               capture_output=True, text=True, timeout=max(1, timeout))
            return r.stdout.strip()
        finally:
            os.unlink(path)


def tidy(text):
    """Whisper's words, plain: no [noises], (music) or punctuation, lower case."""
    text = re.sub(r"\[[^\]]*\]|\([^)]*\)|\*[^*]*\*", " ", text)
    text = re.sub(r"[^\w\s'.:/-]", " ", text.lower())
    text = re.sub(r"(?<=\w)[.](?=\s|$)", " ", text)
    return re.sub(r"\s+", " ", text).strip()


# ---------------------------------------------------------------- what Lex knows: apps, projects
def desktop_entries():
    dirs = [os.path.join(os.environ.get("XDG_DATA_HOME") or os.path.join(HOME, ".local/share"), "applications")]
    dirs += [os.path.join(d, "applications") for d in (os.environ.get("XDG_DATA_DIRS") or "/usr/local/share:/usr/share").split(":")]
    dirs += ["/var/lib/flatpak/exports/share/applications", os.path.join(HOME, ".local/share/flatpak/exports/share/applications")]
    seen, apps = set(), []
    for d in dirs:
        for path in glob.glob(os.path.join(d, "*.desktop")):
            app_id = os.path.basename(path)[:-8]
            if app_id in seen:
                continue
            seen.add(app_id)
            e = {"id": app_id, "name": "", "exec": "", "hidden": False, "wmclass": ""}
            try:
                section = ""
                with open(path, encoding="utf-8", errors="replace") as f:
                    lines = f.read().splitlines()
                for line in lines:
                    line = line.strip()
                    if line.startswith("["):
                        section = line
                    elif section == "[Desktop Entry]" and "=" in line:
                        k, v = line.split("=", 1)
                        if k == "Name":
                            e["name"] = v
                        elif k == "Exec":
                            e["exec"] = v
                        elif k == "StartupWMClass":
                            e["wmclass"] = v
                        elif k in ("NoDisplay", "Hidden") and v.lower() == "true":
                            e["hidden"] = True
                        elif k == "Type" and v != "Application":
                            e["hidden"] = True
            except OSError:
                continue
            if e["name"] and not e["hidden"]:
                apps.append(e)
    return apps


# what people say for an app, and what it's called here
SAID = {"false plus": "files plus", "falls plus": "files plus", "force plus": "files plus", "files place": "files plus",
        "file plus": "files plus", "files+": "files plus", "flus": "files plus", "fowls plus": "files plus", "flair": "flare",
        "browser": "flare", "the browser": "flare", "web browser": "flare", "files": "files plus", "file manager": "files plus",
        "my files": "files plus", "notes": "notes", "terminal": "terminal", "settings": "settings", "config": "config",
        "vs code": "visual studio code", "vscode": "visual studio code", "intellij": "intellij idea", "intelligent": "intellij idea",
        "intellij idea": "intellij idea", "whatsapp": "whatsapp", "what's app": "whatsapp", "discord": "discord"}


def squash(s):
    return re.sub(r"[^a-z0-9]", "", s.lower())


def best_app(said, apps):
    said = SAID.get(said.strip(), said.strip())
    target = squash(said)
    if not target:
        return None
    best, score = None, 0.0
    for a in apps:
        n = squash(a["name"])
        if n == target or squash(a["id"]) == target or squash(a["id"].split(".")[-1]) == target:
            s = 1.0
        elif n.startswith(target) or target.startswith(n):
            s = 0.9 if min(len(n), len(target)) >= 4 else 0.0
        elif target in n and len(target) >= 4:
            s = 0.8
        else:
            s = difflib.SequenceMatcher(None, target, n).ratio() * 0.85
        if a["id"].startswith("awl-"):
            s += 0.01  # awl's own app, when it's a tie
        if s > score:
            best, score = a, s
    return best if score >= 0.68 else None


PROJECT_HOMES = {"IdeaProjects": "intellij", "PycharmProjects": "pycharm", "WebstormProjects": "webstorm", "CLionProjects": "clion",
                 "AndroidStudioProjects": "android studio", "projects": "", "Projects": "", "code": "", "src": ""}


def projects():
    found = []
    for home, ide in PROJECT_HOMES.items():
        for path in glob.glob(os.path.join(HOME, home, "*")):
            if os.path.isdir(path) and not os.path.basename(path).startswith("."):
                found.append({"name": os.path.basename(path), "path": path, "ide": ide})
    return found


def best_project(said, found):
    target = squash(said)
    best, score = None, 0.0
    for p in found:
        n = squash(p["name"])
        s = 1.0 if n == target else 0.9 if (target in n or n in target) and min(len(n), len(target)) >= 3 else difflib.SequenceMatcher(None, target, n).ratio() * 0.85
        if s > score:
            best, score = p, s
    return best if score >= 0.7 else None


def exec_of(entry, *args):
    """A desktop entry's command line, with its %f/%u filled in by `args` (or left out)."""
    parts = shlex.split(entry["exec"])
    out, used = [], False
    for p in parts:
        if p in ("%f", "%F", "%u", "%U"):
            out += list(args)
            used = True
        elif not re.fullmatch(r"%[a-zA-Z]", p):
            out.append(p.replace("%%", "%"))
    return out if used else out + list(args)


FOLDERS = {"downloads": "Downloads", "download": "Downloads", "documents": "Documents", "pictures": "Pictures", "photos": "Pictures",
           "music": "Music", "videos": "Videos", "desktop": "Desktop", "home": "", "my home": ""}


# ---------------------------------------------------------------- understanding and doing
def ipc(*args):
    run(IPC + ["ipc", "call"] + list(args))


# ---------------------------------------------------------------- windows
def hypr_json(what):
    """hyprctl's clients or activewindow, as JSON (AWL_LEX_CLIENTS / AWL_LEX_ACTIVE: files standing
    in for them, for tests)."""
    stand_in = os.environ.get("AWL_LEX_CLIENTS" if what == "clients" else "AWL_LEX_ACTIVE")
    try:
        if stand_in:
            with open(stand_in) as f:
                return json.load(f)
        out = subprocess.run(["hyprctl", what, "-j"], capture_output=True, text=True, timeout=5).stdout
        return json.loads(out or "null")
    except (OSError, ValueError, subprocess.SubprocessError):
        return None


THIS = re.compile(r"^(?:this|it|that|this one|the window|this window|that window|the app|this app|current window|the current window|the current app|everything here)$")


def find_windows(what, apps):
    """The open windows that `what` means: "this" (the one in front), or an app by name."""
    if THIS.match(what):
        w = hypr_json("activewindow")
        return ([w] if w and w.get("address") else []), "this window"
    clients = [c for c in (hypr_json("clients") or []) if c.get("mapped", True) and c.get("address")]
    a = best_app(what, apps)
    names = set()
    if a:
        names |= {squash(a["wmclass"]), squash(a["id"]), squash(a["id"].split(".")[-1]), squash(a["name"])}
        ex = shlex.split(a["exec"])[0] if a["exec"].strip() else ""
        if ex:
            names.add(squash(os.path.basename(ex)))
    names.discard("")
    said = squash(what)
    found = []
    for c in clients:
        cls = {squash(c.get("class", "")), squash(c.get("initialClass", ""))}
        cls |= {x.replace("awl", "", 1) for x in cls if x.startswith("awl")}
        if names & cls or (len(said) >= 4 and any(said == x or (len(x) >= 4 and (said in x or x in said)) for x in cls)):
            found.append(c)
    if not found and len(said) >= 4:  # by its title ("close the youtube window")
        found = [c for c in clients if said in squash(c.get("title", ""))]
    return found, (a["name"] if a else what)


def lua_window(address):
    return f'"address:{address}"'


def window_do(kind, windows):
    for w in windows:
        at = lua_window(w["address"])
        if kind == "close":
            run(["hyprctl", "dispatch", f"hl.dsp.window.close({{ window = {at} }})"])
        elif kind == "minimize":
            run(["hyprctl", "eval", f'hl.dispatch(hl.dsp.window.move({{ workspace = "special:minimized-{w["address"]}", follow = false, window = {at} }}))'])
        elif kind in ("show", "focus", "fullscreen"):
            # back from minimized first (as Windows.qml does), then to the front
            lua = (f'local w = hl.get_window({at}) '
                   f'if w and w.workspace.name:find("special:minimized", 1, true) then '
                   f'hl.dispatch(hl.dsp.window.move({{ workspace = hl.get_active_workspace().id, follow = false, window = {at} }})) end '
                   f'hl.dispatch(hl.dsp.focus({{ window = {at} }}))')
            if kind == "focus":
                lua += " awl_free()"  # focus mode on or off, as Super+F (hyprland.lua)
            elif kind == "fullscreen":
                lua += f' hl.dispatch(hl.dsp.window.fullscreen({{ mode = "fullscreen", action = "toggle", window = {at} }}))'
            run(["hyprctl", "eval", lua])
            break  # one window to the front


# ---------------------------------------------------------------- sums and money
ONES = {"zero": 0, "oh": 0, "one": 1, "a": 1, "two": 2, "three": 3, "four": 4, "five": 5, "six": 6, "seven": 7, "eight": 8,
        "nine": 9, "ten": 10, "eleven": 11, "twelve": 12, "thirteen": 13, "fourteen": 14, "fifteen": 15, "sixteen": 16,
        "seventeen": 17, "eighteen": 18, "nineteen": 19}
TENS = {"twenty": 20, "thirty": 30, "forty": 40, "fifty": 50, "sixty": 60, "seventy": 70, "eighty": 80, "ninety": 90}
SCALES = {"hundred": 100, "thousand": 1000, "million": 10 ** 6, "billion": 10 ** 9, "k": 1000}


def words_to_numbers(t):
    """ "two hundred and fifty five point five" → "255.5"; digits stay as they are ("1,200" → "1200")."""
    t = re.sub(r"(?<=\d),(?=\d{3}\b)", "", t)
    out, cur, total, have, frac = [], 0, 0, False, None
    def flush():
        nonlocal cur, total, have, frac
        if have:
            v = total + cur
            out.append(str(v) + ("." + frac if frac else ""))
        cur = total = 0
        have, frac = False, None
    toks = t.split()
    i = 0
    while i < len(toks):
        w = toks[i]
        if w == "a" and not (i + 1 < len(toks) and toks[i + 1] in SCALES):
            flush(); out.append(w); i += 1; continue
        if frac is not None and w in ONES:
            frac += str(ONES[w]); i += 1; continue
        if w in ONES:
            cur += ONES[w]; have = True
        elif w in TENS:
            cur += TENS[w]; have = True
        elif w in SCALES and (have or w != "k"):
            if not have:
                cur = 1
            if SCALES[w] == 100:
                cur *= 100
            else:
                total += cur * SCALES[w]; cur = 0
            have = True
        elif w == "and" and have and i + 1 < len(toks) and (toks[i + 1] in ONES or toks[i + 1] in TENS):
            pass
        elif w == "point" and have:
            frac = ""
        elif re.fullmatch(r"\d+(?:\.\d+)?", w) and i + 1 < len(toks) and toks[i + 1] in SCALES and toks[i + 1] != "hundred" or (re.fullmatch(r"\d+(?:\.\d+)?", w) and i + 1 < len(toks) and toks[i + 1] == "hundred"):
            flush(); out.append(str(float(w) * SCALES[toks[i + 1]]).removesuffix(".0")); i += 2; continue
        else:
            flush(); out.append(w)
        i += 1
    flush()
    return " ".join(out)


OPS = [(r"\bmultiplied by\b|\btimes\b|\bx\b|×|\*", "*"), (r"\bdivided by\b|\bover\b|÷|/", "/"), (r"\bplus\b|\badd\b|\+", "+"),
       (r"\bminus\b|\btake away\b|\bsubtract\b|−", "-"), (r"\bto the power of\b|\bto the\b|\^", "**"),
       (r"\bsquared\b", "**2"), (r"\bcubed\b", "**3")]


def calc_value(expr):
    """A sum said in words, worked out; None when it isn't one. Only numbers and + - * / ** ( )."""
    import ast
    e = words_to_numbers(expr.lower())
    e = re.sub(r"\b(?:the )?square root of ([\d.]+)", r"(\1)^0.5", e)
    e = re.sub(r"([\d.]+) ?(?:percent|%) of\b", r"\1/100*", e)
    e = re.sub(r"([\d.]+) ?(?:percent|%)", r"(\1/100)", e)
    for pat, op in OPS:
        e = re.sub(pat, f" {op} ", e)
    e = re.sub(r"\b(?:is|equals|equal to|what's|what is|the|of|by|and|it|that)\b", " ", e)
    e = re.sub(r"\s+", " ", e).strip()
    if not e or not re.fullmatch(r"[\d.\s+\-*/()]+", e) or not re.search(r"\d", e):
        return None
    try:
        tree = ast.parse(e, mode="eval")
    except SyntaxError:
        return None
    def ok(n):
        if isinstance(n, ast.Expression):
            return ok(n.body)
        if isinstance(n, ast.BinOp) and isinstance(n.op, (ast.Add, ast.Sub, ast.Mult, ast.Div, ast.Pow)):
            if isinstance(n.op, ast.Pow) and not (isinstance(n.right, ast.Constant) and abs(n.right.value) <= 64):
                return False
            return ok(n.left) and ok(n.right)
        if isinstance(n, ast.UnaryOp) and isinstance(n.op, (ast.USub, ast.UAdd)):
            return ok(n.operand)
        return isinstance(n, ast.Constant) and isinstance(n.value, (int, float))
    if not ok(tree):
        return None
    try:
        return float(eval(compile(tree, "<sum>", "eval"), {"__builtins__": {}}))
    except (ZeroDivisionError, OverflowError, ValueError):
        return None


def nice(v):
    """A number as it should be said: 84, 2.5, 0.333, 1,250,000."""
    if v != v or abs(v) == float("inf"):
        return "too big to say"
    if abs(v - round(v)) < 1e-9:
        return f"{int(round(v)):,}"
    if abs(v) >= 100:
        return f"{v:,.2f}"
    return f"{v:.4g}" if abs(v) < 1 else f"{v:,.3f}".rstrip("0").rstrip(".")


CURRENCY = {
    "usd": "USD", "dollar": "USD", "dollars": "USD", "us dollar": "USD", "us dollars": "USD", "american dollars": "USD", "bucks": "USD",
    "eur": "EUR", "euro": "EUR", "euros": "EUR", "gbp": "GBP", "pound": "GBP", "pounds": "GBP", "british pounds": "GBP", "quid": "GBP",
    "pounds sterling": "GBP", "jpy": "JPY", "yen": "JPY", "japanese yen": "JPY", "zar": "ZAR", "rand": "ZAR", "rands": "ZAR",
    "south african rand": "ZAR", "ngn": "NGN", "naira": "NGN", "inr": "INR", "rupee": "INR", "rupees": "INR", "indian rupees": "INR",
    "cny": "CNY", "yuan": "CNY", "renminbi": "CNY", "krw": "KRW", "won": "KRW", "cad": "CAD", "canadian dollar": "CAD",
    "canadian dollars": "CAD", "aud": "AUD", "australian dollar": "AUD", "australian dollars": "AUD", "nzd": "NZD",
    "new zealand dollars": "NZD", "chf": "CHF", "swiss franc": "CHF", "swiss francs": "CHF", "francs": "CHF", "mxn": "MXN",
    "pesos": "MXN", "mexican pesos": "MXN", "brl": "BRL", "real": "BRL", "reais": "BRL", "rubles": "RUB", "roubles": "RUB",
    "rub": "RUB", "lira": "TRY", "turkish lira": "TRY", "kenyan shillings": "KES", "shillings": "KES", "ksh": "KES",
    "cedi": "GHS", "cedis": "GHS", "dirham": "AED", "dirhams": "AED", "riyal": "SAR", "riyals": "SAR", "sek": "SEK",
    "swedish krona": "SEK", "krona": "SEK", "kronor": "SEK", "nok": "NOK", "norwegian krone": "NOK", "dkk": "DKK",
    "danish krone": "DKK", "krone": "NOK", "zloty": "PLN", "hkd": "HKD", "hong kong dollars": "HKD", "sgd": "SGD",
    "singapore dollars": "SGD", "bitcoin": None,
}
SAY_CURRENCY = {"USD": "US dollars", "EUR": "euros", "GBP": "pounds", "JPY": "yen", "ZAR": "rand", "NGN": "naira", "INR": "rupees",
                "CNY": "yuan", "KRW": "won", "CAD": "Canadian dollars", "AUD": "Australian dollars", "CHF": "Swiss francs",
                "MXN": "pesos", "BRL": "reais", "KES": "shillings", "GHS": "cedis", "AED": "dirhams"}
RATES = os.path.join(os.environ.get("XDG_CACHE_HOME") or os.path.join(HOME, ".cache"), "awl", "rates.json")


def rates():
    """awl's currency rates (Convert's, kept by scripts/rates.py), fetched again when a day old."""
    try:
        with open(RATES) as f:
            d = json.load(f)
    except (OSError, ValueError):
        d = {}
    if time.time() - d.get("fetched", 0) > 24 * 3600 and not DRY:
        run(["python3", os.path.join(AWL, "scripts", "rates.py")])  # for next time
    return d.get("rates") or {}


def currency_of(words):
    w = words.strip().lower().removeprefix("the ").removeprefix("in ")
    if w in CURRENCY:
        return CURRENCY[w]
    if re.fullmatch(r"[a-z]{3}", w) and w.upper() in rates():
        return w.upper()
    return None


def money(t):
    """ "convert 50 dollars to euros", "how much is 3 times 20 pounds in rand", "how many yen is 10 euros"."""
    cur = r"(?P<{}>(?:[a-z]+ ){{0,2}}?[a-z]+)"
    t = re.sub(r"^(?:convert|change|exchange|how much is|how much are|what's|what is|what are)\s+", "", t)
    m = re.match(r"^(?P<amount>.+?) " + cur.format("a") + r" (?:to|in|into|as) " + cur.format("b") + r"$", t)
    swap = False
    if not m:
        m = re.match(r"^how (?:much|many) " + cur.format("b") + r" (?:is|are|is there in|for) (?P<amount>.+?) " + cur.format("a") + r"$", t)
        swap = bool(m)
    if not m:
        return None
    a, b = currency_of(m.group("a")), currency_of(m.group("b"))
    if not a or not b:
        return None
    amount = m.group("amount").strip()
    v = calc_value(amount) if not re.fullmatch(r"[\d.]+", amount) else float(amount)
    if v is None:
        v = calc_value(words_to_numbers(amount))
    if v is None:
        return None
    r = rates()
    if a not in r or b not in r:
        return "no rates"
    out = v / r[a] * r[b]
    shown = f"{out:,.2f}" if abs(out) >= 0.01 else f"{out:.4g}"
    return f"{nice(v)} {SAY_CURRENCY.get(a, a)} is {shown.removesuffix('.00')} {SAY_CURRENCY.get(b, b)}."


def mpris_target():
    """What's playing (or what played last), as its bus name."""
    names = re.findall(r"org\.mpris\.MediaPlayer2\.\S+", run(["busctl", "--user", "list", "--no-legend"], wait=True) or "")
    if not names:
        return None
    def status(n):
        r = run(["busctl", "--user", "get-property", n, "/org/mpris/MediaPlayer2", "org.mpris.MediaPlayer2.Player", "PlaybackStatus"], wait=True) or ""
        return "Playing" in r
    playing = [n for n in names if status(n)]
    return (playing or names)[0]


def mpris(method, *args):
    """Play/pause/next/previous (or Seek, with its signature and value) on what's playing."""
    target = mpris_target()
    if not target:
        return False
    run(["busctl", "--user", "call", target, "/org/mpris/MediaPlayer2", "org.mpris.MediaPlayer2.Player", method] + list(args))
    return True


def mpris_loop(mode):
    """Repeat: "Track" (this song over and over), "None" (off)."""
    target = mpris_target()
    if not target:
        return "Nothing is playing."
    run(["busctl", "--user", "set-property", target, "/org/mpris/MediaPlayer2", "org.mpris.MediaPlayer2.Player", "LoopStatus", "s", mode])


def now_playing():
    target = mpris_target()
    if not target:
        return None
    out = run(["busctl", "--user", "-j", "get-property", target, "/org/mpris/MediaPlayer2", "org.mpris.MediaPlayer2.Player", "Metadata"], wait=True) or ""
    try:
        meta = json.loads(out)["data"]
    except (ValueError, KeyError, TypeError):
        return None
    title = (meta.get("xesam:title") or {}).get("data") or ""
    artist = ", ".join((meta.get("xesam:artist") or {}).get("data") or [])
    return (title + (f" by {artist}" if artist else "")) or None


def previous(times=1):
    """Back `times` songs. A player asked for the previous song a few seconds into this one starts this
    one again instead, so then it's asked once more."""
    target = mpris_target()
    if not target:
        return "Nothing is playing."
    out = run(["busctl", "--user", "get-property", target, "/org/mpris/MediaPlayer2", "org.mpris.MediaPlayer2.Player", "Position"], wait=True) or ""
    m = re.search(r"x (\d+)", out)
    if m and int(m.group(1)) > 3_000_000:
        times += 1
    for i in range(times):
        if i:
            time.sleep(0.4)
        run(["busctl", "--user", "call", target, "/org/mpris/MediaPlayer2", "org.mpris.MediaPlayer2.Player", "Previous"], wait=True)


# ---------------------------------------------------------------- one app's volume (the mixer's sliders)
MUSIC = re.compile(r"^(?:the )?(?:music|song|songs|video|videos|media|player|what's playing|spotify music)$")


def streams():
    """The apps playing sound, as the mixer has them: {id, name, binary, pid, volume (0-1), muted}."""
    out = run(["pactl", "-f", "json", "list", "sink-inputs"], wait=True) or "[]"
    try:
        rows = json.loads(out)
    except ValueError:
        return []
    found = []
    for r in rows:
        p = r.get("properties", {})
        vols = [int(str(v.get("value_percent", "100%")).rstrip("%")) for v in (r.get("volume") or {}).values()] or [100]
        found.append({"id": r.get("index"), "name": p.get("application.name", ""), "binary": p.get("application.process.binary", ""),
                      "pid": str(p.get("application.process.id", "")), "volume": sum(vols) / len(vols) / 100, "muted": r.get("mute", False)})
    return found


def player_names():
    """What's playing, as names its sound may go by: the player's own name and its process."""
    target = mpris_target()
    if not target:
        return set(), ""
    names = {squash(target.rsplit(".", 1)[-1].split("_")[0])}
    out = run(["busctl", "--user", "get-property", target, "/org/mpris/MediaPlayer2", "org.mpris.MediaPlayer2", "Identity"], wait=True) or ""
    m = re.search(r'"(.+)"', out)
    if m:
        names.add(squash(m.group(1)))
    st = run(["busctl", "--user", "status", target], wait=True) or ""
    pid = re.search(r"^PID=(\d+)", st, re.M)
    return {n for n in names if n}, (pid.group(1) if pid else "")


def app_streams(what, apps):
    """The sound streams of the app `what` means ("music": whatever's playing)."""
    all_ = streams()
    if MUSIC.match(what):
        names, pid = player_names()
        if not names and not pid:
            return [], "the music"
        said = "the music"
    else:
        a = best_app(what, apps)
        names, pid = {squash(what)}, ""
        if a:
            names |= {squash(a["name"]), squash(a["id"].split(".")[-1]), squash(a["wmclass"])}
            ex = shlex.split(a["exec"])[0] if a["exec"].strip() else ""
            if ex:
                names.add(squash(os.path.basename(ex)))
        said = a["name"] if a else what
    names.discard("")
    found = []
    for st in all_:
        mine = {squash(st["name"]), squash(st["binary"])} - {""}
        if (pid and st["pid"] == pid) or any(n == m or (len(n) >= 4 and (n in m or m in n)) for n in names for m in mine):
            found.append(st)
    return found, said


def app_volume(what, apps, way=None, to=None, mute=None):
    found, said = app_streams(what, apps)
    if not found:
        return f"{said[:1].upper() + said[1:]} isn't playing any sound."
    LAST.update(kind="app:" + what, way=way)
    v = None
    for st in found:
        if mute is not None:
            run(["pactl", "set-sink-input-mute", str(st["id"]), "1" if mute else "0"])
            continue
        v = to if to is not None else step_value(st["volume"], way)
        v = max(0.0, min(1.0, v))
        run(["pactl", "set-sink-input-mute", str(st["id"]), "0"])
        run(["pactl", "set-sink-input-volume", str(st["id"]), f"{round(v * 100)}%"])
    if mute is not None:
        return f"{said[:1].upper() + said[1:]} {'muted' if mute else 'back on'}."
    return f"{said[:1].upper() + said[1:]} at {round(v * 100)}."


# ---------------------------------------------------------------- volume and brightness, in steps
LAST = {"kind": None, "way": None}  # the last step taken, for "again" and "lower it"


def volume_now():
    out = run(["wpctl", "get-volume", "@DEFAULT_AUDIO_SINK@"], wait=True) or ""
    m = re.search(r"([\d.]+)", out)
    return (float(m.group(1)) if m else 0.5), "MUTED" in out


def step_value(now, way, top=1.0):
    """A step that feels the same at any level: about a third less, or 40% more, never less than 5%."""
    if way == "down":
        return max(0.0, min(now - 0.05 * top, now * 0.7))
    return min(top, max(now + 0.05 * top, now * 1.4))


def volume_set(v):
    v = max(0.0, min(1.0, v))
    run(["wpctl", "set-mute", "@DEFAULT_AUDIO_SINK@", "0"])
    run(["wpctl", "set-volume", "@DEFAULT_AUDIO_SINK@", f"{v:.2f}"])


def volume_step(way):
    LAST.update(kind="volume", way=way)
    now, _ = volume_now()
    v = round(step_value(now, way), 2)
    volume_set(v)
    return f"Volume {round(v * 100)}."


def brightness_now():
    out = run([os.path.join(AWL, "scripts", "brightness.sh")], wait=True) or ""
    try:
        now, top = (int(x) for x in out.split()[:2])
        return now, top
    except ValueError:
        return None, None


def brightness_set(raw, top):
    raw = max(top // 100, min(top, int(raw)))
    run([os.path.join(AWL, "scripts", "brightness.sh"), str(raw)])
    return f"Brightness {round(100 * raw / top)}."


def brightness_step(way):
    LAST.update(kind="brightness", way=way)
    now, top = brightness_now()
    if not top:
        return "I can't change this screen's brightness."
    return brightness_set(step_value(now, way, top), top)


def brightness_to(fraction):
    LAST.update(kind="brightness", way=None)
    now, top = brightness_now()
    if not top:
        return "I can't change this screen's brightness."
    return brightness_set(top * fraction, top)


# ---------------------------------------------------------------- about this computer
def wifi_now():
    out = run(["nmcli", "-t", "-f", "ACTIVE,SSID", "dev", "wifi"], wait=True) or ""
    on = [l.split(":", 1)[1] for l in out.splitlines() if l.startswith("yes:")]
    if on and on[0]:
        return f"You're connected to {on[0]}."
    dev = run(["nmcli", "-t", "-f", "TYPE,STATE,CONNECTION", "dev"], wait=True) or ""
    wired = [l.split(":")[2] for l in dev.splitlines() if l.startswith("ethernet:connected")]
    return f"You're on a cable, {wired[0]}." if wired else "You're not connected to Wi-Fi."


def battery_now():
    for d in sorted(glob.glob("/sys/class/power_supply/BAT*")):
        try:
            cap = open(os.path.join(d, "capacity")).read().strip()
            status = open(os.path.join(d, "status")).read().strip().lower()
        except OSError:
            continue
        how = {"charging": ", charging", "full": ", full", "not charging": ", plugged in"}.get(status, "")
        return f"Battery at {cap} percent{how}."
    return "There's no battery."


def ip_now():
    out = run(["ip", "-4", "route", "get", "1.1.1.1"], wait=True) or ""
    m = re.search(r"\bsrc (\S+)", out)
    return f"Your address on this network is {m.group(1)}." if m else "You're not on a network."


def space_now():
    try:
        st = os.statvfs(HOME)
    except OSError:
        return "I couldn't tell."
    free, total = st.f_bavail * st.f_frsize, st.f_blocks * st.f_frsize
    return f"{free / 1e9:.0f} gigabytes free, of {total / 1e9:.0f}."


def _read(path):
    try:
        with open(path, encoding="utf-8", errors="replace") as f:
            return f.read().strip()
    except OSError:
        return ""


def _gb(kb):
    return kb / 1024 / 1024


def a_or_an(name):
    """ "an Intel", "an HP" (said letter by letter), "a Dell"."""
    first = name.split()[0] if name.split() else ""
    initials = first.isupper() and len(first) <= 4
    return "an" if (first[:1] in "AEFHILMNORSX" if initials else first[:1].lower() in "aeiou") else "a"


def cpu_now():
    info = _read("/proc/cpuinfo")
    m = re.search(r"^model name\s*:\s*(.+)$", info, re.M)
    if not m:
        return "I couldn't tell."
    name = re.sub(r"\((?:R|TM)\)|\bCPU\b|@.*$|\s+Processor\b|\d+-Core\b", "", m.group(1)).strip()
    name = re.sub(r"\s+", " ", name)
    cores = re.search(r"^cpu cores\s*:\s*(\d+)", info, re.M)
    threads = len(re.findall(r"^processor\s*:", info, re.M))
    how = f", {cores.group(1)} cores, {threads} threads" if cores and threads and int(cores.group(1)) != threads else f", {threads} cores" if threads else ""
    return f"{a_or_an(name).title()} {name}{how}."


def cpu_busy():
    def sample():
        f = [int(x) for x in _read("/proc/stat").splitlines()[0].split()[1:]]
        return sum(f), f[3] + (f[4] if len(f) > 4 else 0)
    try:
        t1, i1 = sample()
        time.sleep(0.4)
        t2, i2 = sample()
        busy = round(100 * (1 - (i2 - i1) / max(1, t2 - t1)))
    except (ValueError, IndexError):
        return "I couldn't tell."
    return f"The processor is {busy} percent busy."


def memory_now():
    m = dict(re.findall(r"^(\w+):\s+(\d+)", _read("/proc/meminfo"), re.M))
    try:
        total, free = int(m["MemTotal"]), int(m["MemAvailable"])
    except (KeyError, ValueError):
        return "I couldn't tell."
    return f"{_gb(total):.0f} gigabytes of memory, {_gb(total - free):.1f} in use."


def gpu_now():
    out = run(["lspci"], wait=True) or ""
    cards = [l.split(": ", 1)[1] for l in out.splitlines() if re.search(r"VGA|3D controller|Display controller", l) and ": " in l]
    if not cards:
        return "I couldn't tell."
    names = []
    for c in cards:
        vendor = "Intel" if "Intel" in c else "NVIDIA" if "NVIDIA" in c else "AMD" if re.search(r"AMD|ATI", c) else c.split()[0]
        inner = re.findall(r"\[([^\]]+)\]", c)
        names.append(f"{vendor} {inner[-1]}" if inner else re.sub(r"\(rev [^)]*\)", "", c).strip())
    return "Graphics: " + " and ".join(names) + "."


def os_now():
    rel = dict(re.findall(r'^(\w+)="?([^"\n]*)"?', _read("/etc/os-release"), re.M))
    name = rel.get("PRETTY_NAME") or rel.get("NAME") or "Linux"
    kernel = os.uname().release
    return f"{name}, with the awl desktop, on Linux {kernel.split('-')[0]}."


def uptime_now():
    try:
        sec = int(float(_read("/proc/uptime").split()[0]))
    except (ValueError, IndexError):
        return "I couldn't tell."
    d, h, mins = sec // 86400, sec % 86400 // 3600, sec % 3600 // 60
    parts = [f"{d} day{'s' * (d != 1)}"] * bool(d) + [f"{h} hour{'s' * (h != 1)}"] * bool(h) + [f"{mins} minute{'s' * (mins != 1)}"] * bool(mins or not (d or h))
    return "On for " + " and ".join(parts[:2]) + "."


def temp_now():
    best = None
    for z in glob.glob("/sys/class/thermal/thermal_zone*"):
        if _read(z + "/type") == "x86_pkg_temp":
            best = _read(z + "/temp")
    if not best:
        for h in glob.glob("/sys/class/hwmon/hwmon*"):
            if _read(h + "/name") in ("coretemp", "k10temp", "zenpower"):
                best = _read(h + "/temp1_input")
    try:
        c = round(int(best) / 1000)
    except (TypeError, ValueError):
        return "I couldn't tell."
    feel = "hot" if c >= 85 else "warm" if c >= 70 else "fine"
    return f"The processor is at {c} degrees, {feel}."


def computer_now():
    vendor, product = _read("/sys/class/dmi/id/sys_vendor"), _read("/sys/class/dmi/id/product_name")
    product = re.sub(r"\s*(?:Notebook PC|Laptop PC|Desktop PC)$", "", product)
    name = (product if vendor and product.lower().startswith(vendor.lower()) else f"{vendor} {product}").strip()
    return f"This is {a_or_an(name)} {name}." if name and "filled" not in name.lower() else "I couldn't tell."


def hostname_now():
    return f"This computer is called {os.uname().nodename}."


def screen_now():
    try:
        mons = json.loads(subprocess.run(["hyprctl", "monitors", "-j"], capture_output=True, text=True, timeout=5).stdout or "[]")
    except (OSError, ValueError, subprocess.SubprocessError):
        mons = []
    if not mons:
        return "I couldn't tell."
    said = [f"{m['width']} by {m['height']} at {round(m.get('refreshRate', 60))} hertz" + (f", scaled {m['scale']:g} times" if m.get("scale", 1) != 1 else "") for m in mons]
    return ("Your screen is " if len(said) == 1 else "Your screens are ") + "; ".join(said) + "."


def specs_now():
    return " ".join([computer_now(), cpu_now(), memory_now(), gpu_now(), space_now()])


# What's asked about the computer, and how to answer: checked in order, first match answers
SYSTEM = [
    (r"\b(?:specs|specifications|system info(?:rmation)?|about (?:this|my) (?:computer|laptop|pc|system)|what(?:'s| is) in (?:this|my) (?:computer|laptop))\b", "System", specs_now),
    (r"\b(?:cpu|processor)\b.*\b(?:usage|busy|load|working|doing)\b|\bhow (?:busy|hard) is (?:the |my )?(?:cpu|processor|computer)\b", "CPU use", cpu_busy),
    (r"\b(?:temperature|how hot|too hot|overheating|how warm)\b", "Temperature", temp_now),
    (r"\b(?:cpu|processor|chip)\b", "CPU", cpu_now),
    (r"\b(?:ram|memory)\b", "Memory", memory_now),
    (r"\b(?:gpu|graphics(?: card)?|video card)\b", "Graphics", gpu_now),
    (r"\b(?:operating system|os|linux|kernel|distro|distribution)\b", "System", os_now),
    (r"\b(?:uptime|been on|been running|turned on|since (?:i )?(?:started|booted)|last (?:restart|reboot))\b", "Uptime", uptime_now),
    (r"\b(?:resolution|refresh rate|hertz|screen size)\b", "Screen", screen_now),
    (r"\b(?:hostname|computer(?:'s)? name|name of (?:this|my) computer|computer called)\b", "Name", hostname_now),
    (r"\b(?:what|which) (?:computer|laptop|pc|model)\b|\b(?:computer|laptop|pc) model\b|\bmodel (?:of|is) (?:this|my)\b|\bwhat (?:kind|type|make) of (?:computer|laptop|pc)\b", "Model", computer_now),
]
ASKING = re.compile(r"^(?:what|what's|whats|which|how|how's|is|are|am|do|does|tell me|show me|give me|say|check|whats|my)\b")


def system_answer(t):
    """A question about this computer, answered from what it says about itself (nothing changed)."""
    if not ASKING.match(t):
        return None
    for pattern, what, answer in SYSTEM:
        if re.search(pattern, t):
            return what, answer
    return None


# ---------------------------------------------------------------- split screen
def split_add(window):
    """The window joins the newest split screen (the last one made, if it has room), or starts one:
    awl_split in hyprland.lua. Already in one: says so."""
    try:
        with open(os.path.join(RUNTIME, "awl-split.json")) as f:
            splits = json.load(f)
    except (OSError, ValueError):
        splits = []
    hexa = lambda a: str(a).lower().removeprefix("0x").lstrip("0")
    mine = hexa(window["address"])
    for sp in splits:
        if any(hexa(a.get("address")) == mine for a in sp.get("apps", [])):
            return "It's already in a split screen."
    newest = max((sp["id"] for sp in splits if len(sp.get("apps", [])) < 4), default=0)
    run(["hyprctl", "eval", f'awl_split({newest}, "{window["address"]}")'])
    return None


def split_leave(window):
    run(["hyprctl", "eval", f'awl_split(-1, "{window["address"]}")'])


# ---------------------------------------------------------------- asking back
asking = {}  # {"then": a function of the answer, "at": when asked}: Lex asked a question


def ask(question, then):
    """Asks back: the next thing said (or typed) is the answer, handed to `then`, which returns
    what understand would (and may ask again)."""
    asking.clear()
    asking.update(then=then, at=time.monotonic())
    return "Asking", None, question


NEVER_MIND = re.compile(r"^(?:never ?mind|cancel|stop|forget it|no|nothing|nope|don't|dont|leave it)$")


# ---------------------------------------------------------------- Clipper
def replay_length():
    """(kept, seconds): whether Clipper keeps the last seconds, and how many (~/.config/awl/clipper.json)."""
    try:
        with open(os.path.expanduser("~/.config/awl/clipper.json")) as f:
            c = json.load(f)
    except (OSError, ValueError):
        c = {}
    return c.get("replay", True), int(c.get("replaySeconds", 30) or 30)


def clip_that():
    kept, seconds = replay_length()
    if not kept:
        return "Clip", None, "The last seconds aren't being kept. Turn it on in Clipper's settings."
    span = f"{seconds} seconds" if seconds < 60 or seconds % 60 else ("minute" if seconds == 60 else f"{seconds // 60} minutes")
    return f"Clip: last {seconds} s", lambda: ipc("clipper", "clip"), f"Saving the last {span}."


# ---------------------------------------------------------------- workspaces (scripts/workspaces.py)
WORKSPACES = os.path.join(os.environ.get("XDG_STATE_HOME") or os.path.expanduser("~/.local/state"), "awl", "workspaces", "saved")


def workspace_names():
    names = []
    for p in glob.glob(os.path.join(WORKSPACES, "*.json")):
        try:
            with open(p) as f:
                names.append(json.load(f).get("name", ""))
        except (OSError, ValueError):
            pass
    return [n for n in names if n]


def workspace_named(said):
    """The saved workspace that sounds most like what was said."""
    names = workspace_names()
    want = tidy(said)
    for n in names:
        if tidy(n) == want:
            return n
    for n in names:
        if want and (tidy(n).startswith(want) or want in tidy(n)):
            return n
    close = difflib.get_close_matches(want, [tidy(n) for n in names], n=1, cutoff=0.6)
    return next((n for n in names if tidy(n) == close[0]), None) if close else None


def workspace_save(name=None):
    def got(answer):
        if not tidy(answer) or NEVER_MIND.match(tidy(answer)):
            return "Cancelled", None, "Okay."
        return workspace_save(re.sub(r"^(?:call it |name it |it's |its )", "", answer.strip().rstrip(".!?, "), flags=re.I))
    if not name:
        return ask("What should I call this workspace?", got)
    return f"Save workspace: {name}", lambda: ipc("workspaces", "save", name), f"Saving this workspace as {name}."


def workspace_open(said):
    name = workspace_named(said)
    if not name:
        have = workspace_names()
        return f"Workspace: {said}", None, (f"I couldn't find a workspace called {said}. You have " + ", ".join(have[:4]) + "." if have
                                             else "You haven't saved any workspaces yet. Say: save this workspace as, and a name.")
    return f"Open workspace: {name}", lambda: ipc("workspaces", "open", name), f"Opening {name}."


def discord_ask(to=None):
    """ "Send a message on Discord": who it's to, then what it says, asked one at a time."""
    def got_to(answer):
        if not tidy(answer) or NEVER_MIND.match(tidy(answer)):
            return "Cancelled", None, "Okay."
        who = re.sub(r"^(?:to |it's to |it is to |send it to |for )", "", answer.strip().rstrip(".!?, "), flags=re.I).strip()
        return discord_ask(who)
    def got_msg(answer):
        if not tidy(answer) or NEVER_MIND.match(tidy(answer)):
            return "Cancelled", None, "Okay."
        msg = re.sub(r"^(?:say |saying |tell (?:him|her|them) |the message is |it says )", "", answer.strip(), flags=re.I).strip()
        return f"Discord: to {to}: {msg}", lambda: discord(to, msg), f"Typing your message to {to} in Discord. Press enter to send it."
    if not to:
        return ask("Who's it to?", got_to)
    return ask(f"What's the message for {to}?", got_msg)


def flare(*args):
    run([os.path.join(AWL, "flare", "flare")] + list(args))


def discord(to, text):
    """Opens Discord on the chat with `to` and types `text` in, unsent: Discord doesn't allow apps to
    send as you, so pressing Enter is yours to do."""
    apps = desktop_entries()
    entry = best_app("discord", apps)
    if not entry:
        return "Discord isn't installed."
    if not shutil.which("wtype"):
        return "To type into Discord I need wtype: sudo pacman -S wtype."
    run(["gtk-launch", entry["id"]]) if shutil.which("gtk-launch") else ipc("awl", "open", entry["id"])
    if DRY:
        say(dry=["type into discord", to, text])
        return None
    def later():
        for _ in range(40):  # up to 20 s for its window
            out = run(["hyprctl", "clients", "-j"], wait=True) or "[]"
            try:
                if any("discord" in (c.get("class") or "").lower() for c in json.loads(out)):
                    break
            except ValueError:
                pass
            time.sleep(0.5)
        run(["hyprctl", "dispatch", 'hl.dsp.focus({ window = "class:(?i).*discord.*" })'], wait=True)
        time.sleep(1.2)
        run(["wtype", "-M", "ctrl", "k", "-m", "ctrl"], wait=True)  # Discord's quick switcher
        time.sleep(0.5)
        run(["wtype", to], wait=True)
        time.sleep(1.0)
        run(["wtype", "-k", "Return"], wait=True)
        time.sleep(1.2)
        run(["wtype", text], wait=True)
    threading.Thread(target=later, daemon=True).start()
    return None


FILLER = re.compile(r"^(?:(?:hey|ok|okay|so|um+|uh+|please|can you|could you|would you|will you|i want to|i'd like to|i want you to|go ahead and|just|let me|let's|lets)\s+)+")


def is_name(word, name):
    """Whether whisper's word is the wake word as it may write it: "Lex", "Lexus", "Lax", "Lex's"."""
    w, n = squash(word), squash(name)
    if not w or not n:
        return False
    if w == n or (w.startswith(n) and len(w) <= len(n) + 2):
        return True
    if w[0] != n[0] or len(w) < 3:
        return False
    return edits(w, n) <= (1 if len(n) <= 4 else 2) or difflib.SequenceMatcher(None, w, n).ratio() >= 0.75


def edits(a, b):
    """How many letters to change, add or take away to make a into b."""
    row = list(range(len(b) + 1))
    for i, ca in enumerate(a, 1):
        prev, row[0] = row[0], i
        for j, cb in enumerate(b, 1):
            prev, row[j] = row[j], min(row[j] + 1, row[j - 1] + 1, prev + (ca != cb))
    return row[-1]


def lex_name():
    """Lex's name as one word to listen for: Config may hold "Hey Lex" (a greeting is allowed
    anyway), or a name of more than one word, of which the last is listened for."""
    words = re.sub(r"[^a-z' ]", " ", (config.get("name") or "lex").lower()).split()
    while len(words) > 1 and words[0] in ("hey", "hi", "ok", "okay", "hello", "yo"):
        words = words[1:]
    return words[-1] if words else "lex"


def after_name(text, name):
    """The words after the wake word, when it's among the first few: what was said before it (to
    someone else, just before "Lex") isn't part of the command. The text whole when it isn't there."""
    cuts = name_cuts(text, name)
    return " ".join(text.split()[cuts[0]:]) if cuts else text


def sounds_like_name(word, name):
    """Looser than is_name, for just after the wake word woke Lex, when the name is known to have
    been said: whisper writes "Lex" as "Relax", "Alex", "Felix", "Klex"… A word with the name, or
    something a letter away from it, inside it."""
    w, n = squash(word), squash(name)
    if is_name(word, name):
        return True
    if len(n) < 3 or not w or len(w) > len(n) + 4:
        return False
    # the piece starts and ends like the name ("lax", "lix" for "lex"; not "lea" in "leave")
    return any(edits(p, n) <= 1 and p[0] == n[0] and p[-1] == n[-1]
               for p in (w[i:i + len(n)] for i in range(0, max(1, len(w) - len(n) + 1))))


def name_cuts(text, name, loose=False):
    """How many words to drop to start after the name, best first: after the last name among the
    first eight words; with `loose`, also after each word among the first three that sounds like
    it, earliest first."""
    words = text.split()
    cuts = []
    strict = [i for i, w in enumerate(words[:8]) if i < len(words) - 1 and is_name(w, name)]
    if strict:
        cuts.append(strict[-1] + 1)
    if loose:
        cuts += [i + 1 for i, w in enumerate(words[:3]) if i < len(words) - 1 and sounds_like_name(w, name) and i + 1 not in cuts]
    return cuts


def understand(text, name, woke=False):
    """What the words ask for: (what to do, a function doing it, what to say). (None, None, reply)
    when it isn't something Lex knows. Tried from the wake word on first, then whole, in case a
    word only looked like the name ("let me open…"). `woke`: the wake word woke Lex, so the name
    was said: whatever whisper made of it ("Relax", "Alex") is dropped too."""
    first = None
    for cut in name_cuts(tidy(text), name, loose=woke) + [0]:
        r = understand_words(text, name, cut)
        if r[0]:
            return r
        first = first or r
    return first


def understand_words(text, name, cut=0):
    """`cut`: words to drop from the start (the name, and what came before it)."""
    t = " ".join(tidy(text).split()[cut:])
    t = FILLER.sub("", t)
    t = re.sub(r"\s+(?:please|for me|thanks|thank you)$", "", t).strip()
    w = t.split()  # "decrease music volume, decrease music volume, …": once
    for n in range(1, len(w) // 2 + 1):
        if len(w) % n == 0 and w == w[:n] * (len(w) // n):
            t = " ".join(w[:n])
            break
    # said again, put right: "open file, open files plus" is the last one
    restart = [m.start() for m in re.finditer(r"\b(?:open|launch|start) ", t)]
    if len(restart) > 1:
        t = t[restart[-1]:]
    if not t:
        return None, None, ""
    light0 = re.sub(r"\s+", " ", re.sub(r"\[[^\]]*\]|\([^)]*\)|\*[^*]*\*", " ", text)).strip()
    r = learning_rules(t, " ".join(light0.split()[cut:]).lstrip(" ,.!"))
    if r:
        return r
    apps = desktop_entries()
    # the same, with its capitals and punctuation, for words that are passed on (a message)
    light = re.sub(r"\[[^\]]*\]|\([^)]*\)|\*[^*]*\*", " ", text)
    light = re.sub(r"\s+", " ", light).strip()
    if cut:
        light = " ".join(light.split()[cut:]).lstrip(" ,.!")
    light = re.sub(FILLER.pattern, "", light, flags=re.I).strip()

    # firmware: "check for firmware updates", "update the bios": Settings › About this PC, its Firmware card
    if re.match(r"^(?:check(?: for)?|look for|any|are there(?: any)?|show(?: me)?|open|update|install)(?: the| my| new)? ?(?:firmware|bios|uefi)(?: updates?| update| version)?$", t):
        return "Firmware", lambda: run(["env", "AWL_PAGE=about", "qs", "-p", os.path.join(AWL, "SettingsApp.qml")]), "Here's the firmware, under About this PC: check for updates there."

    # vaults: "lock my vaults", "lock the vault"; opening one is in Files Plus (it needs the key, finger or code)
    if re.match(r"^(?:lock|close) (?:all )?(?:the |my )?(?:vaults?|locked files|encrypted folders?)(?: now)?$", t):
        return "Lock vaults", lambda: ipc("vaults", "lockAll"), "Locking your vaults."
    if re.match(r"^(?:open|unlock|show(?: me)?) (?:the |my )?(?:vaults?|locked files|encrypted folders?)$", t):
        return "Vaults", lambda: run([os.path.join(AWL, "scripts", "files-plus"), "open"]), "Here's Files Plus: your vaults are in the side list."

    # night light: "night light on", "turn off the night light", "toggle night mode"
    m = re.match(r"^(?:(?:turn|switch|put) (?P<a>on|off) (?:the |my )?(?:night ?light|night mode|blue light filter)|(?:the |my )?(?:night ?light|night mode|blue light filter) (?P<b>on|off)|(?P<c>toggle|turn on|turn off|switch on|switch off|enable|disable|start|stop) (?:the |my )?(?:night ?light|night mode|blue light filter))$", t)
    if m:
        how = m.group("a") or m.group("b") or {"turn on": "on", "switch on": "on", "enable": "on", "start": "on",
                                                "turn off": "off", "switch off": "off", "disable": "off", "stop": "off"}.get(m.group("c") or "", "toggle")
        return "Night light " + how, lambda: ipc("night", how), {"on": "Night light on.", "off": "Night light off."}.get(how, "Night light switched.")

    # "format my USB", "make a bootable drive": Drive Manager opens; erasing is never done by voice alone
    if re.match(r"^(?:(?:format|erase|wipe|clear|reformat)(?: the| my| this| a)? ?(?:usb|usb stick|usb drive|flash drive|thumb ?drive|pen ?drive|stick|drive|sd card|memory card|card|external (?:drive|disk|hard drive))|(?:make|create|burn|write)(?: a| an| the| my)? ?(?:boot|bootable|install|installer|live) ?(?:usb|drive|stick|flash drive|disk)|(?:make|create|set up)(?: a| my)? (?:key|security) ?(?:drive|usb|stick))$", t):
        return "Drive Manager", lambda: run(["qs", "-p", os.path.join(AWL, "DriveManager.qml")]), "Here's Drive Manager: pick the drive there."

    # drives: "eject the USB", "safely remove my SD card" (every drive plugged in: Drives.qml)
    if re.match(r"^(?:eject|unmount|safely remove|remove)(?: the| my| all| all the| every)? ?(?:usb|usb stick|usb drive|flash drive|thumb ?drive|pen ?drive|drives?|sd card|memory card|card|external (?:drive|disk|hard drive)|hard drive|disk)s?(?: safely)?$", t):
        try:
            plugged = json.loads(run(["python3", os.path.join(AWL, "scripts", "drives.py"), "list"], wait=True) or "{}").get("drives")
        except ValueError:
            plugged = None
        if plugged == []:
            return None, None, "No drive is plugged in."
        return "Eject drives", lambda: ipc("drives", "eject"), "Ejecting. A notice says when it's safe to pull out."

    # Clipper: "clip that" saves the last seconds kept (the length set in Clipper); a screenshot; recording
    if re.match(r"^(?:clip|clipped) (?:that|this|it)(?: for me)?$|^clip(?: it)?$|^(?:save|keep) (?:that|this) (?:clip|moment)$|^(?:make|take|save|grab) (?:a |the )?clip(?: of (?:that|this|it))?$"
                r"|^(?:save|clip) the (?:last|past) (?:\d+|thirty|sixty|few|couple of) (?:seconds?|minutes?)$|^save (?:the )?(?:last|past) (?:minute|bit)$|^save (?:the )?replay$", t):
        return clip_that()
    if re.match(r"^(?:take|grab|get|make|snap)(?: me)?(?: a| an)? (?:screenshot|screen shot|screen grab|screencap|picture of (?:the|my) screen)(?: of (?:this|that|it|the screen))?$|^screenshot(?: this| that| it| the screen)?$", t):
        return "Screenshot", lambda: ipc("clipper", "shot"), "Screenshot taken."
    if re.match(r"^stop (?:the |my )?(?:screen )?recording(?: the screen| my screen)?$|^stop record(?:ing)?$", t):
        return "Stop recording", lambda: ipc("clipper", "stop"), "Stopping the recording."
    if re.match(r"^(?:start |begin )?(?:screen )?record(?:ing)?(?: this| that| it| the screen| my screen)$|^(?:start|begin)(?: a)? (?:screen )?recording(?: (?:the|my) screen)?$|^screen record$|^record (?:the|my) screen$", t):
        return "Record the screen", lambda: ipc("clipper", "record"), "Recording the screen. Say stop recording when you're done."

    # Workspaces: "save this workspace as big project", "open the big project workspace", autosave
    m = re.match(r"^(?:save|keep|store)(?: this| the| my| everything as a| it as a| as a)?(?: whole)? (?:workspace|session|setup)(?:,? (?:as|called|named)(?: a)?)?:? (?P<n>.+)$", light, re.I)
    m = m or re.match(r"^save (?:this|everything|it|what's open|all this)(?: as)? (?:a |my )?(?:new )?(?:workspace|session) (?:called|named) (?P<n>.+)$", light, re.I)
    if m and tidy(m.group("n")) not in ("please", "now", "for me"):
        return workspace_save(m.group("n").strip(" .,!?"))
    if re.match(r"^(?:save|keep|store)(?: this| the| my)? (?:workspace|session|setup)$|^save (?:this|everything) as a workspace$", t):
        return workspace_save()
    m = re.match(r"^(?:open|load|restore|bring back|go back to|switch to|start)(?: up)?(?: the| my)? (?:workspace|session)(?: called| named)? (?P<n>.+)$", t) \
        or re.match(r"^(?:open|load|restore|bring back|switch to|start)(?: up)?(?: the| my)? (?P<n>.+?) (?:workspace|session)$", t)
    if m:
        return workspace_open(m.group("n"))
    m = re.match(r"^(?:turn|switch) (?P<w>on|off) auto ?save$|^(?:turn|switch) auto ?save (?P<w2>on|off)$|^auto ?save (?P<w3>on|off)$|^(?P<w4>start|stop) auto ?sav(?:e|ing)$", t)
    if m:
        on = (m.group("w") or m.group("w2") or m.group("w3") or m.group("w4")) in ("on", "start")
        return f"Autosave {'on' if on else 'off'}", lambda: ipc("workspaces", "autosave", "true" if on else "false"), \
            "Autosave is on: I'll save every 5 minutes." if on else "Autosave is off."
    if re.match(r"^(?:go back to|restore|load|open)(?: the| my)? (?:last|latest|newest) (?:auto ?save|snapshot|backup|save)$|^undo (?:everything|the crash)$", t):
        return "Last autosave", lambda: ipc("workspaces", "back"), "Going back to the last autosave."

    # Discord: "send (a message to) sam on discord saying hi", "message sam on discord hi", "tell sam on discord that hi"
    m = re.match(r"^(?:send|message|text|tell|dm|write)(?: a)?(?: message| dm)?(?: to)? (?P<to>.+?),? on discord,?(?: (?:saying|that|say|and say|with))?:? (?P<msg>.+)$", light, re.I) \
        or re.match(r"^on discord,? (?:send|message|tell)(?: a message)?(?: to)? (?P<to>.+?),? (?:saying|that):? (?P<msg>.+)$", light, re.I)
    if m:
        to, msg = m.group("to").strip(" ,"), m.group("msg").strip()
        return f"Discord: to {to}: {msg}", lambda: discord(to, msg), f"Typing your message to {to} in Discord. Press enter to send it."

    # Discord, asked one thing at a time: "send a message on Discord", "message Sam on Discord"
    if re.match(r"^(?:send|write|text|dm)(?: a| an| the)?(?: new)?(?: message| dm| text)?(?: to someone)? (?:on|in|through|over|to|via|with) discord$|^(?:send|write) (?:a |the )?message$|^discord message$|^message someone on discord$|^(?:send|write) a discord message$", t):
        return discord_ask()
    m = (re.match(r"^(?:send|message|text|tell|dm|write)(?: a| the)?(?: message| dm)?(?: to)? (?P<to>.+?),? (?:on|in|over|through|via) discord\W*$", light, re.I)
         or re.match(r"^(?:send|write)(?: a| the)? (?:message|dm|text) to (?P<to>[^,.!?]+?)\W*$", light, re.I))
    if m:
        return discord_ask(m.group("to").strip(" ,"))

    # music
    if re.match(r"^(?:pause|stop)(?: the)?(?: music| song| video| playing| it)?$", t):
        return "Pause", lambda: mpris("Pause") or "Nothing is playing.", "Paused."
    if re.match(r"^(?:play|resume|continue|unpause)(?: the)?(?: music| song| video| it)?$", t):
        return "Play", lambda: mpris("Play") or "Nothing to play.", "Playing."
    if re.match(r"^(?:next|skip)(?: the)?(?: song| track| video| one)?$|^(?:play the )?next (?:song|track)$", t):
        return "Next", lambda: mpris("Next") or "Nothing is playing.", "Next."
    if re.match(r"^(?:previous|go back|last|back)(?: song| track| one| video)?(?: please)?$|^play the (?:previous|last) (?:song|track)$|^go back (?:a|one) (?:song|track)$|^(?:go )?back to the (?:last|previous) (?:song|track)$", t):
        return "Previous", lambda: previous(1), "Going back."
    m = re.match(r"^(?:go back |previous |back )?(?P<n>two|three|four|five|2|3|4|5) (?:songs|tracks) back$|^(?:go back|previous|last) (?P<m>two|three|four|five|2|3|4|5) (?:songs|tracks)$|^previous (?:song|track) (?P<k>twice|two times|three times)$", t)
    if m:
        n = {"two": 2, "three": 3, "four": 4, "five": 5, "twice": 2, "two times": 2, "three times": 3}.get(m.group("n") or m.group("m") or m.group("k"), None) or int(m.group("n") or m.group("m"))
        return f"Previous x{n}", lambda: previous(n), f"Going back {n} songs."
    if re.match(r"^(?:repeat|loop)(?: the| this)?(?: song| track| one| it)?$|^put (?:it|this|the song|this song|the track) on (?:repeat|loop)$|^(?:turn on|switch on) (?:repeat|loop)$", t):
        return "Repeat on", lambda: mpris_loop("Track"), "Repeating this song."
    if re.match(r"^(?:stop|turn off|switch off|no more|don't|dont) (?:repeating|repeat|looping|loop)(?: the| this)?(?: song| track| it)?$|^(?:repeat|loop) off$", t):
        return "Repeat off", lambda: mpris_loop("None"), "Repeat off."
    if re.match(r"^(?:play (?:it|that|this|the song|this song) again|restart(?: the| this)? (?:song|track)|start (?:the|this) (?:song|track) (?:again|over)|replay(?: the| this)?(?: song| track| it)?|from the (?:start|beginning))$", t):
        return "Play again", lambda: mpris("Seek", "x", "-100000000000") or "Nothing is playing.", "From the start."

    # volume and brightness: steps that feel the same at any level, "again" to take another
    LOUD = r"(?:the |my )?(?:volume|sound|audio|main volume|system volume)"
    APP = r"(?:the |my )?(?P<app>(?!(?:the |my )?(?:volume|sound|audio|it|that|this|everything|brightness|screen|display|lights?)\b)[a-z0-9' .+-]+?)"
    first = lambda *ps: next((m for m in (re.match(p_, t) for p_ in ps) if m), None)
    m = first(rf"^(?:lower|decrease|reduce|drop|turn down|bring down|quieten) {APP}(?:'s)?(?: volume| sound| audio)?(?: down)?$",
              rf"^{APP}(?:'s)? (?:volume|sound|audio) (?:down|lower)$", rf"^make {APP} (?:quieter|softer)$",
              rf"^turn {APP}(?:'s)?(?: volume| sound)? down$", rf"^{APP} is (?:too|way too|really) loud$")
    if m and (re.search(r"volume|sound|audio|quieter|softer|loud", t) or MUSIC.match(m.group("app")) or best_app(m.group("app"), apps)):
        a = m.group("app").strip()
        return f"{a} volume down", lambda: app_volume(a, apps, way="down"), "Quieter."
    m = first(rf"^(?:raise|increase|turn up|bring up|boost|pump up) {APP}(?:'s)?(?: volume| sound| audio)?(?: up)?$",
              rf"^{APP}(?:'s)? (?:volume|sound|audio) (?:up|higher|louder)$", rf"^make {APP} louder$",
              rf"^turn {APP}(?:'s)?(?: volume| sound)? up$", rf"^{APP} is (?:too|way too|really) quiet$", rf"^i can't hear {APP}$")
    if m and (re.search(r"volume|sound|audio|louder|quiet|hear", t) or MUSIC.match(m.group("app")) or best_app(m.group("app"), apps)):
        a = m.group("app").strip()
        return f"{a} volume up", lambda: app_volume(a, apps, way="up"), "Louder."
    m = re.match(rf"^(?:set |put |make |change )?{APP}(?:'s)? (?:volume|sound) (?:to |at )?(?P<v>\d{{1,3}})(?: percent| %)?$", t)
    if m:
        a, v = m.group("app").strip(), max(0, min(100, int(m.group("v"))))
        return f"{a} volume {v}%", lambda: app_volume(a, apps, to=v / 100), f"{v}."
    m = first(rf"^(?P<un>un)?mute {APP}$", rf"^silence {APP}$")
    if m and m.group("app") and not re.match(r"^(?:everything|the computer|all)$", m.group("app")):
        a, off = m.group("app").strip(), not m.groupdict().get("un")
        return f"{'Mute' if off else 'Unmute'} {a}", lambda: app_volume(a, apps, mute=off), "Muted." if off else "Sound on."
    BRIGHT = r"(?:the |my )?(?:brightness|screen brightness|screen|display)"
    m = re.match(r"^(?:set |change |make |put )?(?:the )?volume (?:to |at |on )?(\d{1,3})(?: percent| %)?$|^(?:set |turn )?(?:the )?volume (?:to )?(\d{1,3})$", t)
    if m:
        v = max(0, min(100, int(m.group(1) or m.group(2))))
        LAST.update(kind="volume", way=None)
        return f"Volume {v}%", lambda: volume_set(v / 100), f"Volume {v}."
    if re.match(rf"^(?:max(?:imum)?|full|all the way up)(?: the)? volume$|^{LOUD} (?:to |all the way )?(?:max(?:imum)?|full|up all the way)$|^turn (?:it|{LOUD}) all the way up$|^max (?:it|{LOUD}) out$", t):
        LAST.update(kind="volume", way="up")
        return "Volume 100%", lambda: volume_set(1.0), "Volume all the way up."
    if re.match(rf"^(?:lower|decrease|reduce|drop|turn down|bring down|lower down|turn) {LOUD}(?: down)?$|^{LOUD} (?:down|lower)$|^(?:quieter|softer|too loud|it's too loud|less loud)$|^turn (?:it|that) down$", t) and "up" not in t.split():
        return "Volume down", lambda: volume_step("down"), "Quieter."
    if re.match(rf"^(?:raise|increase|turn up|bring up|pump up|boost|turn) {LOUD}(?: up)?$|^{LOUD} (?:up|higher|louder)$|^(?:louder|too quiet|it's too quiet|i can't hear it)$|^turn (?:it|that) up$", t):
        return "Volume up", lambda: volume_step("up"), "Louder."
    if re.match(rf"^mute(?: {LOUD}| it| everything)?$|^(?:silence|be quiet)$", t):
        return "Mute", lambda: run(["wpctl", "set-mute", "@DEFAULT_AUDIO_SINK@", "1"]), "Muted."
    if re.match(rf"^unmute(?: {LOUD}| it)?$|^(?:turn the sound back on|sound on)$", t):
        return "Unmute", lambda: run(["wpctl", "set-mute", "@DEFAULT_AUDIO_SINK@", "0"]), "Sound on."
    m = re.match(rf"^(?:set |change |make |put )?{BRIGHT} (?:to |at )?(\d{{1,3}})(?: percent| %)?$", t)
    if m:
        v = max(1, min(100, int(m.group(1))))
        return f"Brightness {v}%", lambda: brightness_to(v / 100), f"Brightness {v}."
    if re.match(rf"^(?:max(?:imum)?|full)(?: the)? (?:brightness|screen)$|^{BRIGHT} (?:to )?(?:max(?:imum)?|full)$", t):
        return "Brightness 100%", lambda: brightness_to(1.0), "Brightness all the way up."
    if re.match(rf"^(?:lower|decrease|reduce|drop|turn down|dim|bring down) {BRIGHT}(?: down)?$|^{BRIGHT} (?:down|lower|darker)$|^(?:darker|dimmer|dim it|too bright|it's too bright|make it darker)$", t):
        return "Brightness down", lambda: brightness_step("down"), "Darker."
    if re.match(rf"^(?:raise|increase|turn up|brighten|bring up) {BRIGHT}(?: up)?$|^{BRIGHT} (?:up|higher|brighter)$|^(?:brighter|too dark|it's too dark|make it brighter)$", t):
        return "Brightness up", lambda: brightness_step("up"), "Brighter."
    # "again", "lower it again", "a bit more", "even lower": the last step, again (or the way said)
    m = re.match(r"^(?:(?:do (?:it|that) )?again|(?:a (?:bit|little|lot) )?more|(?:a )?(?:bit|little) more|even more|once more|one more time|"
                 r"(?:lower|turn|bring|raise|increase|decrease|drop|reduce|dim|brighten|make) (?:it|that)(?: down| up)?(?: (?:a )?(?:bit|little))?(?: more| again)?|"
                 r"(?:even |a (?:bit|little) |bit |little )?(?:lower|louder|quieter|softer|higher|brighter|darker|dimmer|down|up)(?: again| still| more)?)$", t)
    if m and (LAST["kind"] or re.search(r"lower|louder|quieter|softer|higher|down|up", t)):
        kind = LAST["kind"] or "volume"
        if re.search(r"brighter|darker|dimmer|dim|brighten", t):
            kind = "brightness"
        way = "down" if re.search(r"lower|quieter|softer|down|decrease|drop|reduce|darker|dimmer|dim\b", t) else \
              "up" if re.search(r"louder|higher|up|raise|increase|brighter|brighten", t) else LAST["way"]
        if way and kind.startswith("app:"):
            a = kind[4:]
            return f"{a} volume {way}", lambda: app_volume(a, apps, way=way), "Quieter." if way == "down" else "Louder."
        if way:
            step = volume_step if kind == "volume" else brightness_step
            return f"{kind.title()} {way}", lambda: step(way), ("Quieter." if way == "down" else "Louder.") if kind == "volume" else ("Darker." if way == "down" else "Brighter.")

    # about this computer
    if re.match(r"^(?:what|which|am i|are we|tell me|is)\b.*\b(?:wi-?fi|wifi|wi fi|network|internet)\b", t) and not re.search(r"\b(?:turn|switch|connect to|forget|password)\b", t) or re.match(r"^(?:what|which)(?:'s| is)? (?:wi-?fi|wifi|wi fi|network|internet)(?: network)?(?: (?:am i|are we|is this|i'm|im) (?:connected to|on|using))?$|^(?:what(?:'s| is) )?my (?:wi-?fi|wifi|wi fi|network)(?: name)?$|^am i (?:connected|online|on (?:the )?(?:wi-?fi|wifi|internet))$|^(?:what|which) (?:wi-?fi|wifi|wi fi|network) am i (?:connected to|on)$", t):
        r = wifi_now()
        return "Wi-Fi", lambda: None, r
    if re.match(r"^(?:how|what|is|am i|tell me)\b.*\b(?:battery|charging|charge left)\b", t) or re.match(r"^(?:how much |what(?:'s| is) (?:the |my )?)?battery(?: (?:level|left|percentage|life|charge))?(?: (?:do i have|is left|left))?$|^how much (?:charge|battery)(?: do i have| is left)?(?: left)?$|^am i charging$|^is it charging$", t):
        r = battery_now()
        return "Battery", lambda: None, r
    if re.match(r"^what(?:'s| is) my (?:ip|ip address|local ip|address)$", t):
        r = ip_now()
        return "IP address", lambda: None, r
    if re.match(r"^how much (?:disk |storage |free )?(?:space|storage)(?: do i have| is left| have i got)?(?: left)?$|^(?:how full is my (?:disk|drive|computer)|disk space|free space)$", t):
        r = space_now()
        return "Disk space", lambda: None, r
    if re.match(r"^what(?:'s| is) (?:the )?(?:date|day)(?: today)?$|^what day is (?:it|today)$|^(?:today's date|what's today|what is today)$", t):
        r = "It's " + time.strftime("%A, %B ") + str(int(time.strftime("%d"))) + "."
        return "Date", lambda: None, r
    if re.match(r"^what(?:'s| is) (?:this|playing|this song|that song|the song)(?: called)?$|^what song is (?:this|playing|that)$|^who(?:'s| is) (?:singing|this)$|^what(?:'s| is) playing(?: now)?$", t):
        r = now_playing()
        return "Playing", lambda: None, (f"This is {r}." if r else "Nothing is playing.")
    if re.match(rf"^what(?:'s| is) (?:the )?volume(?: at)?$|^how loud is it$", t):
        v, muted = volume_now()
        return "Volume", lambda: None, ("Muted." if muted else f"Volume {round(v * 100)}.")

    sys_q = system_answer(t)
    if sys_q:
        r = sys_q[1]()
        return sys_q[0], lambda: None, r

    # split screen: the window joins the newest split (the last made), or starts one
    m = re.match(r"^(?:split ?screen|split(?: the)? screen|split(?: this| it)?|(?:add|put) (?P<a>.+?) (?:to|in|into)(?: the| a)? split(?: ?screen)?|split ?screen (?P<b>.+))$", t)
    if m:
        what = (m.group("a") or m.group("b") or "this").strip()
        wins, said = find_windows(what, apps)
        if not wins:
            return None, None, f"{said[:1].upper() + said[1:]} isn't open."
        return f"Split screen: {said}", lambda: split_add(wins[0]), "Split screen."
    m = re.match(r"^(?:leave|exit|end|stop|quit|close)(?: the)? split ?screen$|^(?:unsplit|(?:take|move|get) (?P<a>.+?) out of(?: the)? split(?: ?screen)?|remove (?P<b>.+?) from(?: the)? split(?: ?screen)?)$", t)
    if m:
        wins, said = find_windows((m.group("a") or m.group("b") or "this").strip(), apps)
        if not wins:
            return None, None, "There's no window to take out."
        return f"Leave split: {said}", lambda: split_leave(wins[0]), "Out of split screen."

    # windows: close, minimize, bring back, focus mode, full screen
    m = re.match(r"^(?:close|quit|exit|shut|kill|get rid of)(?: down| out of)?(?: the| my)? (?P<what>.+?)(?: app| application| window| program)?$", t)
    if m:
        wins, said = find_windows(m.group("what"), apps)
        if not wins:
            return None, None, f"{said[:1].upper() + said[1:]} isn't open." if said != "this window" else "There's no window to close."
        return f"Close {said}", lambda: window_do("close", wins), f"Closing {said}." if len(wins) == 1 else f"Closing {len(wins)} {said} windows."
    m = re.match(r"^(?:minimi[sz]e|hide)(?: the| my)? (?P<what>.+?)(?: app| window)?$", t)
    if m:
        wins, said = find_windows(m.group("what"), apps)
        if not wins:
            return None, None, f"{said[:1].upper() + said[1:]} isn't open."
        return f"Minimize {said}", lambda: window_do("minimize", wins), "Minimized."
    m = re.match(r"^(?:(?:put|turn|switch|make)(?: the| my)? (?P<a>.+?) (?:in|into|to)(?: a)? focus mode|focus mode(?: on| for)?(?: the| my)?(?: (?P<b>.+?))?|(?:turn )?(?:on|off) focus mode|focus(?: on)?(?: the| my)? (?P<c>.+?))$", t)
    if m:
        what = (m.group("a") or m.group("b") or m.group("c") or "this").strip()
        what = "this" if what in ("on", "off") else what
        wins, said = find_windows(what, apps)
        if not wins:
            return None, None, f"{said[:1].upper() + said[1:]} isn't open."
        return f"Focus mode: {said}", lambda: window_do("focus", wins), "Focus mode."
    m = re.match(r"^(?:make(?: the| my)? (?P<a>.+?) full ?screen|full ?screen(?: the| my)?(?: (?P<b>.+?))?)$", t)
    if m:
        wins, said = find_windows((m.group("a") or m.group("b") or "this").strip(), apps)
        if not wins:
            return None, None, f"{said[:1].upper() + said[1:]} isn't open."
        return f"Full screen: {said}", lambda: window_do("fullscreen", wins), "Full screen."
    m = re.match(r"^(?:bring back|restore|unminimi[sz]e|switch to|go to|show me|show)(?: the| my)? (?P<what>.+?)(?: app| window)?$", t)
    if m:
        wins, said = find_windows(m.group("what"), apps)
        if wins:
            return f"Show {said}", lambda: window_do("show", wins), f"Here's {said}."
        # not open: "switch to x" opens it, below

    # sums and money, worked out here with awl's own rates (Convert's)
    said_money = money(t)
    if said_money == "no rates":
        return None, None, "I don't have exchange rates yet. Open Convert's Money tab once while online."
    if said_money:
        return "Money: " + said_money, lambda: None, said_money
    m = re.match(r"^(?:what(?:'s| is)|calculate|work out|compute|how much is|what does|whats)?\s*(?P<e>.+?)(?: equal| make| come to)?$", t)
    if m and re.search(r"\d|\b(?:one|two|three|four|five|six|seven|eight|nine|ten|hundred|thousand)\b", t) and \
            re.search(r"plus|minus|times|multiplied|divided|over|percent|%|squared|cubed|square root|power|[+*/x×÷^-]", t):
        v = calc_value(m.group("e"))
        if v is not None:
            return f"Sum: {m.group('e')} = {nice(v)}", lambda: None, f"That's {nice(v)}."

    # lock, time
    if re.match(r"^lock(?: the)?(?: screen| computer| laptop| it| my (?:computer|laptop))?$", t):
        return "Lock", lambda: ipc("lock", "now"), "Locking."
    if re.match(r"^(?:what(?:'s| is) the time|what time is it|(?:tell me |say )?the time|time)(?: (?:right )?now| please| here)?$", t):
        now = time.strftime("%-I:%M %p").replace("AM", "a m").replace("PM", "p m")
        return "Time", lambda: None, f"It's {now}."

    # the web
    # quick search, only when asked for: "search X", "google X", "quick search X", "look up X"
    m = re.match(r"^(?:quick search|search(?: the web| online| google| for)?|google|look up|find online)(?: for)?[,:]? (?P<q>.+)$", t)
    if m:
        lm = re.match(r"^(?:quick search|search(?: the web| online| google| for)?|google|look up|find online)(?: for)?[,:]? (?P<q>.+)$", light, re.I)
        q = (lm.group("q") if lm else m.group("q")).rstrip(" .")
        return f"Quick search: {q}", lambda: ipc("search", "find", q), "Here's what I found."
    m = re.match(r"^(?:open|go to|visit|show me)(?: the)?(?: website)? (?P<site>[a-z0-9-]+(?:\s?dot\s?|\.)(?:com|org|net|io|dev|co|app|tv|gg|me|ai)(?:\.[a-z]{2})?)$", t)
    if m:
        site = re.sub(r"\s?dot\s?", ".", m.group("site"))
        return f"Website: {site}", lambda: flare("https://" + site), f"Opening {site}."

    # notes
    if re.match(r"^(?:take|make|start|new)(?: a)?(?: new)? (?:note|voice memo|memo)$|^(?:start )?dictat(?:e|ion)$", t):
        notes = next((a for a in apps if a["id"] == "awl-notes"), None)
        return "New note", lambda: ipc("awl", "open", "awl-notes") if notes else None, "Opening Notes."

    # opening things: a project, a folder, an app
    m = re.match(r"^(?:open|launch|start|run|bring up|show|switch to|go to)(?: up)?(?: the| my)? (?P<what>.+?)(?: app| application| program)?$", t)
    if m:
        what = m.group("what").strip()
        # "the X project (in intellij)", "project X"
        pm = re.match(r"^(?:project (?P<a>.+?)|(?P<b>.+?) project)(?: in (?P<ide>.+))?$", what)
        found = projects()
        if pm or found:
            pname = (pm.group("a") or pm.group("b")) if pm else what
            p = best_project(pname, found) if found else None
            if p:
                ide = best_app((pm.group("ide") if pm and pm.group("ide") else p["ide"]) or "intellij", apps)
                if ide:
                    return f"Project {p['name']} in {ide['name']}", lambda: run(exec_of(ide, p["path"])), f"Opening {p['name']} in {ide['name']}."
                return f"Folder {p['name']}", lambda: run([os.path.join(AWL, "scripts", "files-plus"), "open", p["path"]]), f"Opening the {p['name']} folder."
            if pm:
                return None, None, f"I couldn't find a project called {pname}."
        fm = re.match(r"^(?:(?:the )?(?P<a>.+?) folder|folder (?P<b>.+))$", what)
        key = (fm.group("a") or fm.group("b")) if fm else what
        if key in FOLDERS or fm:
            sub = FOLDERS.get(key)
            path = os.path.join(HOME, sub) if sub is not None else next((p for p in glob.glob(os.path.join(HOME, "*")) if squash(os.path.basename(p)) == squash(key)), "")
            if path and os.path.isdir(path):
                return f"Folder {os.path.basename(path) or 'Home'}", lambda: run([os.path.join(AWL, "scripts", "files-plus"), "open", path]), f"Opening {os.path.basename(path) or 'your home folder'}."
            if fm:
                return None, None, f"I couldn't find a folder called {key}."
        a = best_app(what, apps)
        if a:
            return f"Open {a['name']}", lambda: ipc("awl", "open", a["id"]), f"Opening {a['name']}."
        return None, None, f"I couldn't find {what}."

    return None, None, "Sorry, I didn't get that."


VERBS = {"open": "open", "launch": "open", "start": "open", "close": "close", "quit": "close", "minimize": "minimize", "focus": "focus"}
VERB = re.compile(r"^(?P<v>open|launch|start|run|bring up|show|switch to|close|quit|exit|minimi[sz]e|hide|focus(?: mode)?)(?: up)?(?: on)?(?: the| my)? ")
FIXED = ["pause", "pause the music", "pause the song", "play", "play the music", "next song", "next", "previous song",
         "volume up", "volume down", "mute", "lock the screen", "what time is it", "take a note", "close this window",
         "minimize this window", "focus mode", "full screen", "lower the volume", "turn up the volume", "max volume",
         "lower the brightness", "brighter", "split screen", "repeat the song", "send a message on discord", "again",
         "clip that", "take a screenshot", "record the screen", "stop recording", "save this workspace", "turn on autosave"]


def second_opinion(text, pcm, model, stuck=False):
    """Vosk listens to the same sound again, allowed only Lex's own commands with the names of the
    apps installed. Whisper hears any words, so it can turn an unclear "Files Plus" into "false
    plus" or "pause"; Vosk can only choose among real commands. For "open/close/minimize/focus
    <app>", when it's sure of a different app than whisper's, its choice wins; `stuck` (whisper's
    words meant nothing), a sure Vosk answer is taken whatever it is. Returns the words to act on."""
    if not model or not pcm:
        return text, None
    name = lex_name()
    t = FILLER.sub("", after_name(tidy(text), name))
    m = VERB.match(t)
    if not m and not stuck:
        return text, None
    try:
        import vosk
    except ImportError:
        return text, None
    apps = desktop_entries()
    spoken = {}
    for a in apps:
        words = re.sub(r"[^a-z ]", " ", a["name"].lower()).split()
        if words and len(words) <= 4:
            spoken.setdefault(" ".join(words), a)
    phrases = list(FIXED) + [f"{name} {f}" for f in FIXED]
    for n in spoken:
        for v in VERBS:
            phrases += [f"{v} {n}", f"{name} {v} {n}"]
        phrases += [f"open the {n}", f"close the {n}", f"put {n} in focus mode"]
    rec = vosk.KaldiRecognizer(model, RATE, json.dumps(phrases + ["[unk]"]))
    rec.SetWords(True)
    rec.AcceptWaveform(pcm)
    result = json.loads(rec.FinalResult())
    heard = result.get("text", "").replace("[unk]", "").strip()
    heard = re.sub(rf"^{re.escape(name)} ", "", heard)
    if not heard:
        return text, None
    confs = [w.get("conf", 0) for w in result.get("result", []) if w.get("word") not in ("the", "[unk]", name)]
    sure = sum(confs) / len(confs) if confs else 0
    note = f"vosk heard {heard!r} ({sure:.2f})"
    pick = next((a for n, a in sorted(spoken.items(), key=lambda kv: -len(kv[0])) if heard.endswith(n)), None)
    if stuck:
        return (heard, note + ", so that") if sure >= 0.85 else (text, note)
    if not pick:
        return text, note
    mine = best_app(t[m.end():].strip(), apps)
    if (mine is None and sure >= 0.8) or (mine is not None and mine["id"] != pick["id"] and sure >= 0.9):
        verb = heard.split()[0] if heard.split()[0] in VERBS else m.group("v").split()[0]
        return f"{verb} {pick['name']}", note + f", so {pick['name']}"
    return text, note


LOG = os.path.join(os.environ.get("XDG_STATE_HOME") or os.path.join(HOME, ".local/state"), "awl", "lex.log")


def log(*parts):
    """What Lex heard and did, the last 300 lines, to look back at when it gets something wrong."""
    try:
        os.makedirs(os.path.dirname(LOG), exist_ok=True)
        with open(LOG, "a") as f:
            f.write(time.strftime("%Y-%m-%d %H:%M:%S  ") + "  |  ".join(str(p) for p in parts if p) + "\n")
        if os.path.getsize(LOG) > 60000:
            with open(LOG) as f:
                keep = f.readlines()[-300:]
            with open(LOG, "w") as f:
                f.writelines(keep)
    except OSError:
        pass


ON_ASK = []  # what Lex does once it has asked something back: listen for the answer
ON_ANSWERED = []  # and once the answer came another way (typed): stop listening for it


# ---------------------------------------------------------------- the brain (brain.py), when the rules don't understand
YES = re.compile(r"^(?:yes|yeah|yep|yup|sure|do it|go ahead|ok|okay|please|yes please|correct|right|that's right|uh huh)\b")
LOST = re.compile(r"^Sorry, I didn't get that\.$|isn't open\.$|isn't installed\.$|^I couldn't find ")
_brain = {"mod": None, "warmed": 0.0, "warming": False, "slow": 0, "told": False}
FASTER = "qwen2.5:1.5b"  # the smaller brain, switched to when the bigger one is too slow here
SLOW_AT = 10.0  # a brain answer taking longer counts as slow; two in a row and it's too slow for this computer


def too_slow(b, took, gave_up):
    """Two slow answers in a row from the brain here: the shell is told (once while Lex runs), and
    switches to the faster brain if it's downloaded, or recommends it. Returns what to say instead of
    "too long", when the switch is made now."""
    model = config["brainModel"]
    _brain["slow"] = _brain["slow"] + 1 if gave_up or took > SLOW_AT else 0
    if _brain["slow"] < 2 or _brain["told"] or model == FASTER or not config.get("brainAuto"):
        return None
    _brain["told"], _brain["slow"] = True, 0
    have = bool(b.has(FASTER))
    log("brain", f"{model} too slow on this computer ({took:.1f} s)", "switching to " + FASTER if have else FASTER + " not downloaded")
    say(brainSlow={"model": model, "faster": FASTER, "have": have})
    return "That took too long, so I've switched to my faster brain. Try again in a minute." if have else None


def brain():
    """brain.py, once loaded; None when it's off or can't load."""
    if not config.get("brain"):
        return None
    return brain_module()


def brain_module():
    if _brain["mod"] is None:
        try:
            sys.path.insert(0, HERE)
            import brain as mod
            _brain["mod"] = mod
        except Exception:
            _brain["mod"] = False
    return _brain["mod"] or None


def app_names():
    return sorted({a["name"] for a in desktop_entries()}, key=str.lower)


def brain_warm(force=False):
    """The model loaded while you're still talking, so the brain answers sooner if it's needed."""
    b = brain()
    if not b or DRY or config.get("brainOnline") or _brain["warming"] or not force and time.monotonic() - _brain["warmed"] < 60:
        return
    _brain["warmed"] = time.monotonic()
    _brain["warming"] = True

    def warm():
        try:
            b.warm(config["brainModel"], app_names())
        finally:
            _brain["warming"] = False
    threading.Thread(target=warm, daemon=True).start()


def answer(do, what, label=""):
    """A brain's answer, or a learned one, as understand returns it."""
    label = label or what
    if do == "lex":
        return understand(what, lex_name(), False)
    if do == "key":
        return f"Key: {label}", lambda: run(["hyprctl", "eval", f'awl_key("{what}")']), label + "."
    if do == "shell":
        b = brain_module()
        if not b or what not in b.SHELL:
            return None, None, "Sorry, I didn't get that."
        return f"Shell: {label}", lambda: ipc(*b.shell_args(what)), label + "."
    if do == "config":
        return f"Config: {what}", lambda: run(["env", f"AWL_CONFIG_TAB={what}", "qs", "-p", os.path.join(AWL, "Config.qml")]), f"Opening {what} settings."
    return None, None, what


def brain_asks(text, also="", said=""):
    """What the brain makes of `text`, as understand would return it; None when there's no brain.
    What it works out is learned for next time as `said` (unless you say it was wrong)."""
    b = brain()
    if not b:
        return None
    left = time_left()
    if left < 2:
        log("brain", f"{text.strip()!r}: no time left to ask")
        return None, None, SLOW
    online = config.get("brainOnline") or ""
    # The brain here, not ready yet (its model loading, or reading its instructions: on a busy laptop
    # that takes minutes): it gets ready meanwhile, and you're told now instead of after the wait
    if not online and (_brain["warming"] or not b.loaded(config["brainModel"])):
        brain_warm(force=True)
        log("brain", f"{text.strip()!r}: still getting ready")
        return None, None, "My brain is still starting up. Try again in a minute."
    clients = [c for c in (hypr_json("clients") or []) if c.get("mapped", True) and c.get("class")]
    front = hypr_json("activewindow") or {}
    windows = [f'{c["class"]}: {c.get("title", "")[:60]}' for c in clients][:20]
    active = f'{front.get("class", "")}: {front.get("title", "")[:60]}' if front.get("class") else ""
    t0 = time.monotonic()
    out = b.think(text, config["brainModel"], app_names(), windows, active, now_playing() or "", also,
                  taught=learned.examples() if config.get("learn") else (), online=online, timeout=max(1, time_left() - 0.5))
    if out is None:
        return None
    took = time.monotonic() - t0
    switched = too_slow(b, took, bool(out.get("slow"))) if out.get("where", "here") == "here" else None
    if out.get("slow"):
        log("brain", f"{text.strip()!r}: ran out of time ({took:.1f} s)")
        return None, None, switched or SLOW
    log("brain", f"{text.strip()!r} -> {out['do']} {out['what']!r} ({out.get('where', 'here')}, {time.monotonic() - t0:.1f} s)")
    kind, what = out["do"], out["what"]
    if kind == "lex":
        w = understand(what, lex_name(), False)
        if (w[0] or "").startswith("Quick search") and not re.search(r"\b(?:search|google|look up|look it up|find online)\b", text, re.I):
            return None, None, "Do you want me to search that? Say search, and then the question."  # only when asked
        if not w[0]:
            return None, None, w[2] if w[2] and not w[0] else "Sorry, I didn't get that."
        if out["careful"]:  # it closes, locks or sends: asked first, in case the brain guessed wrong
            def got(reply):
                if YES.match(tidy(reply)):
                    remember(said, "lex", what, w[0], "brain")
                    return w
                return "Cancelled", None, "Okay, I won't."
            return ask(what[:1].upper() + what[1:] + "?", got)
        remember(said, "lex", what, w[0], "brain")
        return w
    if kind in ("key", "shell", "config"):
        remember(said, kind, what, out["label"], "brain")
    return answer(kind, what, out["label"])


# ---------------------------------------------------------------- learning as you go (learned.py)
LEARNING = ("Learned", "Forgot", "What I've learned")  # what learning commands are called: not "last heard"
LAST_HEARD = {}  # the last thing said that Lex acted on (or didn't get): what "no, I meant …" puts right


def spoken(text, woke=False):
    """The words of a command, as they're learned: after the name, without "hey", "please"…"""
    t = tidy(text)
    cuts = name_cuts(t, lex_name(), loose=woke)
    t = " ".join(t.split()[cuts[0] if cuts else 0:])
    t = FILLER.sub("", t)
    return learned.plain(re.sub(r"\s+(?:please|for me|thanks|thank you)$", "", t))


def remember(said, do, what, label, how):
    if how == "brain" and (len(said.split()) < 2 or YES.match(said) or NEVER_MIND.match(said)):
        return  # a guess about one word ("yes") isn't worth keeping
    if config.get("learn") and said and learned.plain(said) != learned.plain(what):
        learned.learn(said, do, what, how, label)
        log("learned", f"{said!r} -> {do} {what!r} ({how})")


def recent_heard(seconds=180):
    return LAST_HEARD if LAST_HEARD and time.monotonic() - LAST_HEARD.get("at", 0) < seconds else None


def lower_first(s):
    return s[:1].lower() + s[1:] if s[1:2].islower() or len(s) < 2 else s


def correct(meant):
    """"No, I meant open Files Plus": does it, and learns that the words before meant that."""
    if IS_LEARNING.match(tidy(meant)):
        return None, None, "Sorry, I didn't get that."
    w = understand(meant, lex_name(), False)
    if not w[0] or w[0] == "Asking" or (w[0] or "").startswith(LEARNING):
        return w
    before = recent_heard(60)
    named = before and before.get("source") == "rules" and before.get("what") and learned.plain(before["what"]) in before["said"]
    if before and config.get("learn") and before["said"] and before["said"] != learned.plain(meant) and not named:
        remember(before["said"], "lex", meant, w[0], "corrected")
        LAST_HEARD.update(what=w[0], source="learned:" + before["said"], at=time.monotonic())
        return f"Learned: {w[0]}", w[1], (w[2] + " " if w[2] else "") + "Got it for next time."
    return w


def teach(a, b):
    """"When I say movie time, open Netflix": learned, not done now."""
    a, b = a.strip(" ,.!?\"“”'"), b.strip(" ,.!?\"“”'")
    if not a or not b or IS_LEARNING.match(tidy(b)):
        return None
    w = understand(b, lex_name(), False)
    label = w[0]
    if w[0] == "Asking":  # it asks something when used ("save this workspace"): not now
        asking.clear()
        label = b[:1].upper() + b[1:]
    if not w[0] or w[0].startswith(LEARNING) or w[0].startswith("Quick search"):
        return None
    if not config.get("learn"):
        return "Learning is off", None, "Learning is off. You can turn it on in Config, Voice."
    remember(a, "lex", b, label, "taught")
    return f"Learned: {learned.plain(a)} → {label}", None, f"Got it. When you say {learned.plain(a)}, I'll {b}."


TEACH = re.compile(r"^(?:when|whenever|if|every time) i say (?P<rest>.+)$")
IS_LEARNING = re.compile(r"^(?:(?:no|nope|wrong|not that) ?)?(?:i meant|i mean|i said|i wanted|what i meant|i was saying)\b|^(?:when|whenever|if|every time) i say\b"
                         r"|^forget\b|^what (?:have you|did you|you've|do you know)\b|^what have i taught\b|wrong$|not (?:right|it|what i (?:said|meant|wanted|asked(?: for)?))$")


def learning_rules(t, light=""):
    """Teaching, putting right and forgetting what Lex learned. None when `t` isn't one of those."""
    # "no, I meant open Files Plus", "I said Discord", "what I meant was…"
    m = re.match(r"^(?:no|nope|wrong|not that)?,? ?(?:i meant|i mean|i said|i wanted(?: you)? to|what i meant was|i was saying)(?: to)? (?P<x>.+)$", t)
    if m and recent_heard(60) and not re.match(r"^(?:it|that|this|nothing)$", m.group("x")):
        return correct(m.group("x"))
    # "that's wrong", "that's not what I said": forgets what it took them to mean, and asks
    if re.match(r"^(?:no,? )?(?:that's|that is|that was|this is|you're|you are|you got (?:that|it)) ?(?:wrong|not (?:right|it|what i (?:said|meant|wanted|asked(?: for)?)))$|^(?:no,? )?wrong$|^no,? not that$|^that's not what i meant$", t):
        before = recent_heard()
        if not before:
            return None
        forgot = ""
        src = before.get("source") or ""
        if src == "brain" or src.startswith("learned:"):  # only the words themselves: nearly the same ones may still be right
            hit = learned.find(before["said"])
            if hit and (src == "brain" or src == "learned:" + hit["said"]):
                learned.forget(hit["said"])
                forgot = "Sorry, I've forgotten that. "
                log("forgot", f"{hit['said']!r} (said to be wrong)")

        def meant(reply):
            if NEVER_MIND.match(tidy(reply)):
                return "Cancelled", None, "Okay."
            return correct(reply)
        return ask(forgot + "What did you mean?", meant)
    # "when I say movie time, open Netflix", "if I say bedtime, that means lock the screen"
    m = re.match(r"^(?:when|whenever|if|every time) i say,? [\"“']?(?P<a>[^,\"”]+?)[\"”']?,\s*(?:then |i mean |that means |it means |you should |please |just |do )?(?P<b>.+)$", light, re.I)
    if m:
        r = teach(m.group("a"), m.group("b"))
        if r:
            return r
    m = TEACH.match(t)
    if m:
        rest = m.group("rest")
        sep = re.match(r"^(?P<a>.+?) (?:then|i mean|that means|it means|means|you should|it should|do) (?P<b>.+)$", rest)
        if sep:
            r = teach(sep.group("a"), sep.group("b"))
            if r:
                return r
        words = rest.split()
        for k in range(1, min(len(words), 7)):  # no word between: where the command starts
            r = teach(" ".join(words[:k]), " ".join(words[k:]))
            if r:
                return r
        return "Learned nothing", None, "Sorry, I didn't get what that should do. Say it like: when I say movie time, open Netflix."
    # forgetting
    if re.match(r"^forget (?:that|this|the last (?:one|thing)|what i just (?:taught|told) you|what you just learned)$", t):
        before = recent_heard()
        hit = learned.find(before["said"]) if before else None
        items = learned.load()
        hit = hit or (max(items, key=lambda i: i.get("added", 0)) if items else None)
        if not hit:
            return "Forgot nothing", None, "I haven't learned anything yet."
        learned.forget(hit["said"])
        return f"Forgot: {hit['said']}", None, f"Okay, I've forgotten what {hit['said']} means."
    m = re.match(r"^forget (?:what )?(?:i taught you about |you learned about |what i told you about |the words? |the phrase )?[\"“']?(?P<x>.+?)[\"”']? means$", t) \
        or re.match(r"^forget (?:what i taught you about|what you learned about|what i told you about|the words?|the phrase) [\"“']?(?P<x>.+?)[\"”']?$", t)
    if m:
        hit = learned.forget(m.group("x"))
        if not hit:
            return "Forgot nothing", None, f"I haven't learned anything for {m.group('x')}."
        return f"Forgot: {hit['said']}", None, f"Okay, I've forgotten what {hit['said']} means."
    if re.match(r"^forget (?:everything|all)(?: (?:that )?(?:you(?:'ve| have)? learned|i(?:'ve| have)? taught you|you know about me))?$", t):
        n = len(learned.load())
        if not n:
            return "Forgot nothing", None, "I haven't learned anything yet."

        def sure(reply):
            if YES.match(tidy(reply)):
                learned.clear()
                log("forgot", "everything")
                return "Forgot everything", None, "Done. I've forgotten everything I learned."
            return "Cancelled", None, "Okay, I'll keep it."
        return ask(f"Forget all {n} things I've learned? Say yes to forget them.", sure)
    if re.match(r"^what (?:have you|did you|you've) learned(?: so far| about me| from me)?$|^what do you know about me$|^what have i taught you$", t):
        items = learned.load()
        if not items:
            return "What I've learned", None, "Nothing yet. Tell me when I get something wrong, or teach me: when I say movie time, open Netflix."
        some = "; ".join(f"{i['said']} means {lower_first(i.get('label') or i['what'])}" for i in items[:3])
        n = len(items)
        return "What I've learned", None, f"I've learned {n} thing{'s' if n != 1 else ''}. The latest: {some}. Config, Voice, lists them all."
    return None


def act(text, pcm=None, model=None, how="typed"):
    if how == "typed":
        start_clock()
    say(heard=text)
    if asking and how == "wake word" and time.monotonic() - asking["at"] < 90 and not understand(text, lex_name(), True)[0]:
        how = "answer"  # "Lex, Avix": the answer, with the name in front
        cut = next(iter(name_cuts(tidy(text), lex_name(), True)), 0)
        text = " ".join(text.split()[cut:]).lstrip(" ,.!") or text
    if asking and how in ("answer", "typed", "key") and time.monotonic() - asking["at"] < 90:
        then = asking["then"]  # the answer to what Lex asked
        asking.clear()
        if how == "typed":
            for f in ON_ANSWERED:
                f()
        what, do, reply = then(text)
        log(how, f"answered {text.strip()!r}", f"did {what}")
        return carry_out(text, what, do, reply)
    asking.clear()  # anything else said instead: the question is dropped
    woke = how == "wake word"
    words, note = second_opinion(text, pcm, model)
    said = spoken(words, woke)
    source = "rules"
    what = None
    hit = learned.find(said) if config.get("learn") and not IS_LEARNING.match(said) else None
    if hit:  # words you taught (or put right): what they mean, before the rules
        what, do, reply = answer(hit["do"], hit["what"], hit.get("label", ""))
        if what:
            note = (note + ", " if note else "") + f"learned ({hit['how']}): {hit['what']!r}"
            source = "learned:" + hit["said"]
            learned.used(hit["said"])
    if not what:
        what, do, reply = understand(words, lex_name(), woke)
    if not what and pcm and reply == "Sorry, I didn't get that.":  # whisper's words meant nothing: ask Vosk
        words2, note2 = second_opinion(text, pcm, model, stuck=True)
        if words2 != text:
            w2 = understand(words2, lex_name(), False)
            if w2[0]:
                what, do, reply = w2
        note = note2 or note
    # nearly the words you taught ("brain of the computer" for "brain of this computer")
    if config.get("learn") and not what and reply and LOST.search(reply):
        hit = learned.find(said, loose=True)
        w = answer(hit["do"], hit["what"], hit.get("label", "")) if hit else (None, None, "")
        if w[0]:
            note = (note + ", " if note else "") + f"learned, nearly ({hit['said']!r}): {hit['what']!r}"
            what, do, reply = w
            source = "learned:" + hit["said"]
            learned.used(hit["said"])
    # still lost (or only a question for the web): the brain works out what was meant
    if config.get("brain") and not what and reply and LOST.search(reply):
        say(state="thinking")
        also = re.search(r"vosk heard '([^']*)'", note or "")
        b = brain_asks(words, also.group(1) if also else "", said)
        if b is not None and (b[0] or not what):
            note = (note + ", " if note else "") + "the brain chose"
            what, do, reply = b
            source = "brain"
    log(how, f"heard {text.strip()!r}", note, f"did {what}" if what else f"not understood: {reply}")
    if what and what != "Asking" and not what.startswith(LEARNING):
        LAST_HEARD.update(said=said, at=time.monotonic(), what=what, source=source)
    elif not what and reply and LOST.search(reply):  # not understood: "I meant …" puts it right
        LAST_HEARD.update(said=said, at=time.monotonic(), what=None, source=None)
    carry_out(text, what, do, reply)


def carry_out(text, what, do, reply):
    if not what:
        if reply:
            say(unknown=text, reply=reply)
            speak(reply)
        else:
            say(state="idle")
        return
    problem = None
    try:
        problem = do() if do else None
    except Exception as e:  # one bad command doesn't end Lex
        problem = str(e)
    if isinstance(problem, str):
        reply = problem
    say(did=what, reply=reply)
    speak(reply)
    if asking:  # asked something back: listen for the answer, without the key or the name
        for listen_again in ON_ASK:
            listen_again()


# ---------------------------------------------------------------- listening
class Lex:
    def __init__(self):
        self.mic = Mic()
        self.whisper = Whisper()
        self.vosk_model = None
        self.mode = "off"        # "wake": waiting for the wake word; "key": the key held; "off"
        self.taking = None       # bytes said since listening started, while listening
        self.lock = threading.Lock()
        self.busy = threading.Event()  # a command heard by its name is being worked out: the name isn't listened for
        self.wake_rec = None
        self.before_answer = "off"  # the mode to go back to once an answer is heard
        ON_ASK.append(self.answer_next)
        ON_ANSWERED.append(self.answer_done)
        self.mine = None         # voiceprint.Filter once loaded, False if it can't be
        self.mine_made = None    # when your voice was taught, to notice it taught again
        self.speakers = Speakers(self)
        threading.Thread(target=self.loop, daemon=True).start()

    def voice_filter(self):
        """Only your voice: the filter, loaded the first time (a moment), or None (not set up)."""
        try:
            import voiceprint
        except Exception as e:
            say(error=f"Only my voice couldn't start: {e}")
            return None
        if self.mine is None:
            try:
                self.mine = voiceprint.Filter() if voiceprint.ready() else False
            except Exception as e:
                say(error=f"Only my voice couldn't start: {e}")
                self.mine = False
        if not self.mine:
            return None
        try:
            made = os.path.getmtime(voiceprint.ME)
        except OSError:
            made = None
        if made != self.mine_made:  # taught again (or forgotten) since: read it afresh
            self.mine.reload()
            self.mine_made = made
        return self.mine if self.mine.me else None

    def vosk(self):
        if self.vosk_model is None:
            try:
                import vosk  # python-vosk
                vosk.SetLogLevel(-2)  # quiet, warnings too (words missing from its vocabulary)
                self.vosk_model = vosk.Model(VOSK_MODEL) if os.path.isdir(VOSK_MODEL) else False
            except Exception:
                self.vosk_model = False
        return self.vosk_model

    def wake_recognizer(self):
        import vosk
        name = lex_name()
        # The name, and every other word as [unk]: so other speech isn't forced onto the name
        rec = vosk.KaldiRecognizer(self.vosk(), RATE, json.dumps([name, "hey " + name, "[unk]"]))
        rec.SetWords(False)
        return rec

    def apply(self):
        """Settings changed: listen for the wake word, or not."""
        brain_warm()
        with self.lock:
            want_wake = bool(config.get("wake"))
            if want_wake and not self.vosk():
                say(error="The wake word needs Vosk: sudo pacman -S vosk-api python-vosk (its model is in ~/.local/share/awl/vosk).")
                want_wake = False
            if self.mode == "key":
                return
            if want_wake:
                self.wake_rec = self.wake_recognizer()
                self.mode = "wake"
                self.mic.stop()  # the mic may have changed
                self.mic.start()
                self.speakers.start()
            else:
                self.mode = "off"
                self.mic.stop()
                self.speakers.stop()
        say(ready={"wake": self.mode == "wake", "whisper": self.whisper.ready(), "vosk": bool(self.vosk())})

    def answer_next(self):
        """Lex asked something: what's said next, until a pause, is the answer."""
        with self.lock:
            if self.mode == "key":
                return
            if self.mode != "answer":
                self.before_answer = self.mode
            self.mode = "answer"
            while not self.mic.chunks.empty():  # heard while Lex was busy, or asking out loud: not the answer
                try:
                    self.mic.chunks.get_nowait()
                except queue.Empty:
                    break
            if not self.mic.start():
                self.mode = self.before_answer
                return
        chime()
        say(state="listening")

    def answer_done(self):
        with self.lock:
            if self.mode == "answer":
                self.mode = self.before_answer
                if self.mode == "off":
                    self.mic.stop()
        say(state="idle")

    # the key
    def listen(self):
        brain_warm()
        with self.lock:
            if self.mode == "answer":  # the key held for the answer: fine, back to before after it
                self.mode = self.before_answer
            self.before = self.mode
            self.mode = "key"
            self.taking = bytearray()
            if not self.mic.start():
                self.mode = self.before
                return
        chime()
        say(state="listening")

    def stop(self, cancel=False):
        with self.lock:
            if self.mode != "key":
                return
            pcm, self.taking = bytes(self.taking or b""), None
            self.mode = self.before if self.before == "wake" else "off"
            if self.mode == "off":
                self.mic.stop()
            elif self.wake_rec:
                self.wake_rec = self.wake_recognizer()  # a new ear (see listening)
        if cancel or len(pcm) < RATE * 2 * 0.3:
            say(state="idle")
            return
        threading.Thread(target=self.finish, args=(pcm, True), daemon=True).start()

    def work(self, pcm, how):
        try:
            self.finish(pcm, False, how)
        finally:
            self.busy.clear()

    def finish(self, pcm, key=False, how=None):
        start_clock()
        say(state="thinking")
        if rms(pcm) < 120:  # nothing but quiet: whisper makes words up for silence
            if how == "answer":
                asking.clear()  # no answer: the question is dropped
            say(unknown="", reply="")
            say(state="idle")
            return
        if key and config.get("mine"):  # only your voice, while the key is held
            f = self.voice_filter()
            if f:
                try:
                    pcm, note = f.keep(pcm)
                except Exception as e:
                    note = f"filter failed, kept it all: {e}"
                log("only my voice", note)
                if not pcm:
                    reply = "That didn't sound like you."
                    say(unknown="", reply=reply)
                    speak(reply)
                    say(state="idle")
                    return
        try:
            text = self.whisper.words(louder(pcm), timeout=min(60, time_left() - 1))
        except subprocess.TimeoutExpired:  # the computer's too busy to hear it in time
            log("too slow", "whisper ran out of time")
            say(unknown="", reply=SLOW)
            speak(SLOW)
            say(state="idle")
            return
        except Exception as e:
            say(error=str(e))
            say(state="idle")
            return
        if tidy(text):
            act(text, pcm, self.vosk(), how or ("wake word" if self.mode == "wake" and self.taking is None else "key"))
        elif how == "answer":
            asking.clear()
        say(state="idle")

    def loop(self):
        """Reads the mic, for as long as Lex runs: a mistake handling one moment of sound doesn't end it."""
        while True:
            try:
                self.listening()
            except Exception as e:
                say(error=f"Lex's ear tripped: {e}")
                time.sleep(0.5)

    def listening(self):
        """Reads the mic: into what's being said while listening, or into the wake word's ear."""
        recent = []          # the last second, so a command said in one breath with the name is kept
        after = None         # heard the name: what's said next, until a pause
        quiet_for = spoke_for = 0.0
        floor = 300.0        # the room's own level
        while True:
            if self.mode == "off":
                time.sleep(0.1)
                recent, after = [], None
                continue
            chunk = self.mic.read(0.5)
            if chunk is None:  # the mic went away: open it again in a moment
                time.sleep(1)
                if self.mode != "off":
                    self.mic.stop()
                    self.mic.start()
                continue
            if not chunk:
                continue
            mode = self.mode  # once: it can change while this chunk is handled
            lv = level(chunk)
            if mode == "key" or after is not None:
                say(level=round(min(1.0, lv / 4000), 2))
            if mode == "key":
                with self.lock:
                    if self.taking is not None:
                        self.taking += chunk
                continue
            if mode == "answer" and after is None:  # Lex asked something: take the answer down
                after = bytearray()
                quiet_for = spoke_for = 0.0
            if mode != "answer" and (mode != "wake" or self.wake_rec is None):
                after = None
                continue
            # waiting for the wake word
            if after is not None:
                after += chunk
                loud = lv > max(500, floor * 2.2)
                if loud:
                    spoke_for += 0.1
                    quiet_for = 0
                else:
                    quiet_for += 0.1
                seconds = len(after) / (RATE * 2)
                # done: a pause after speaking, or nothing said, or too long
                ans = mode == "answer"  # an answer may start late (reading the question) and pause inside (a message)
                if (spoke_for > 0.3 and quiet_for >= (1.4 if ans else 0.9)) or (spoke_for <= 0.3 and seconds > (10 if ans else 4)) or seconds > (20 if ans else 9):
                    pcm, after = bytes(after), None
                    how = None
                    if mode == "answer":
                        how = "answer"
                        with self.lock:
                            self.mode = self.before_answer
                            if self.mode == "off":
                                self.mic.stop()
                    if spoke_for > 0.3 or seconds > 1.5:
                        # worked out on its own, while the mic is still read: done here, the sound piled up
                        # unread, and the next look at it, seconds late, took voices in a call or a game for
                        # the name (the speakers' check looks at now, not then), again and again
                        self.busy.set()
                        threading.Thread(target=self.work, args=(pcm, how), daemon=True).start()
                    else:
                        if how == "answer":
                            asking.clear()
                        say(state="idle")
                    recent = []
                    # a new ear, not Reset(): after Reset Vosk could still give back the name it had
                    # heard before, and wake again on nothing
                    self.wake_rec = self.wake_recognizer()
                continue
            if speaking.is_set() or self.busy.is_set():
                recent = []
                continue
            if self.mic.chunks.qsize() > 20:  # over 2 s behind (a busy computer): that sound is old, so it's dropped
                self.mic.drop_old()
                self.wake_rec = self.wake_recognizer()
                recent = []
                continue
            floor = floor * 0.98 + min(lv, floor * 3) * 0.02
            recent = (recent + [chunk])[-10:]
            if self.wake_rec.AcceptWaveform(chunk):
                heard = json.loads(self.wake_rec.Result()).get("text", "")
            else:
                heard = json.loads(self.wake_rec.PartialResult()).get("partial", "")
            name = lex_name()
            if re.search(rf"\b{re.escape(name)}\b", heard):
                self.wake_rec.Reset()
                time.sleep(0.15)  # the speakers' listener hears the same moment a little later
                if self.speakers.recent():
                    log("wake word", f"heard {name!r} in this computer's own sound, not you: ignored")
                    recent = []
                    continue
                if os.environ.get("AWL_LEX_DEBUG"):
                    log("wake word", f"woke on {heard!r}")
                brain_warm()
                chime()
                say(state="listening")
                after = bytearray(b"".join(recent[-6:]))  # from just before the name
                quiet_for = spoke_for = 0.0


def main():
    lex = Lex()
    for line in sys.stdin:
        try:
            m = json.loads(line)
        except ValueError:
            continue
        if "config" in m:
            config.update({k: v for k, v in m["config"].items() if k in config})
            lex.apply()
        if m.get("listen"):
            lex.listen()
        if m.get("stop"):
            lex.stop()
        if m.get("cancel"):
            lex.stop(cancel=True)
        if "text" in m:
            threading.Thread(target=act, args=(str(m["text"]),), daemon=True).start()
    lex.mic.stop()
    lex.whisper.stop()


if __name__ == "__main__":
    try:
        main()
    except KeyboardInterrupt:
        pass
