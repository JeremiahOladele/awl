#!/usr/bin/env python3
"""Notes (NotesApp.qml): its note files, voice memos, pictures and speech to words.

  notes.py open NOTE.nt DIR      a note unpacked into DIR: {"blocks": [...]} (files relative to DIR)
  notes.py save PATH             a note given on stdin as one line ({"blocks": [...], "dir": DIR}),
                                 written as PATH. A .nt keeps everything; any other kind turns voice
                                 memos into their words and puts the pictures beside it (see export).
                                 {"progress"} lines, then {"done": PATH, "extra": [folder]} or {"error"}
  notes.py export NOTE.nt OUT    the same from a saved note (the converter uses it)
  notes.py record OUT            a voice memo from the microphone: {"level"} lines while it records, and
                                 {"partial"} words when speech to words is set up; on stdin "drop" takes
                                 back the last word, "stop" ends it: {"done": file, "seconds", "peaks",
                                 "transcript"}, and "cancel" throws it away: {"cancelled": true}
  notes.py dictate               speech to words: {"level"} and {"partial"} lines while you talk; on stdin
                                 "drop" takes back the last word, "stop" ends it: {"text"}, and
                                 "cancel" throws it away: {"cancelled": true}
  notes.py transcribe AUDIO      the words said in a recording: {"text"} or {"error"}
  notes.py speech                whether speech to words is ready: {"engine", "model", "models"}
  notes.py get-model NAME        downloads a speech model: {"progress"} lines, then {"done"}
  notes.py add FILE DIR          copies a picture or a sound into a note's folder: {"type", "file", ...}
  notes.py launch [FILES...]     opens files in Notes, in its open window if there is one
  notes.py tidy DIR [IDS...]     removes the work folders in DIR/work that no open tab uses

A note (.nt) is a zip: "mimetype" (application/x-awl-note, first and not squeezed, so the kind of
file can be told from its start), note.json ({"format": "awl-note", "version": 1, "blocks": [...]})
and the files its voice memos and pictures use. A block is {"type": "text", "text"},
{"type": "voice", "file", "seconds", "peaks", "transcript"} or {"type": "picture", "file"}.

Speech to words runs on this computer, never online: whisper.cpp (the whisper-cpp package) with a
Whisper model kept in ~/.local/share/awl/whisper.
"""
import base64
import html
import json
import math
import os
import re
import shutil
import struct
import subprocess
import sys
import tempfile
import textwrap
import threading
import time
import urllib.request
import wave
import zipfile

MIME = "application/x-awl-note"
DATA = os.path.join(os.environ.get("XDG_DATA_HOME") or os.path.expanduser("~/.local/share"), "awl")
MODELS_DIR = os.path.join(DATA, "whisper")
CHOSEN = os.path.join(MODELS_DIR, "chosen")
SOURCE = "https://huggingface.co/ggerganov/whisper.cpp/resolve/main/"
MODELS = {  # whisper.cpp's own copies of OpenAI's Whisper models
    "base.en-q5_1": {"name": "English, quick", "mb": 57, "file": "ggml-base.en-q5_1.bin", "lang": "en"},
    "small.en-q5_1": {"name": "English, more exact", "mb": 181, "file": "ggml-small.en-q5_1.bin", "lang": "en"},
    "base-q5_1": {"name": "Any language, quick", "mb": 57, "file": "ggml-base-q5_1.bin", "lang": "auto"},
}
RATE = 16000  # what Whisper listens at; one channel, 16-bit
PICTURES = {"png", "jpg", "jpeg", "webp", "gif", "bmp", "svg", "avif"}
out_lock = threading.Lock()


def say(**m):
    with out_lock:
        try:
            print(json.dumps(m), flush=True)
        except BrokenPipeError:
            os._exit(0)


def ext_of(path):
    return os.path.splitext(path)[1].lower().lstrip(".")


def clock(seconds):
    s = int(round(seconds or 0))
    return f"{s // 60}:{s % 60:02d}"


# ---------------------------------------------------------------- note files

def safe_name(name):
    """A file inside a note: only plain names in its own folders, never anything outside."""
    parts = [p for p in name.replace("\\", "/").split("/") if p not in ("", ".", "..")]
    return "/".join(parts[-2:]) if parts else ""


def open_note(path, folder):
    os.makedirs(folder, exist_ok=True)
    with zipfile.ZipFile(path) as z:
        names = z.namelist()
        if "note.json" not in names:
            raise ValueError("This isn't a note made by Notes.")
        note = json.loads(z.read("note.json").decode("utf-8"))
        blocks = []
        for b in note.get("blocks", []):
            t = b.get("type")
            if t == "text":
                blocks.append({"type": "text", "text": str(b.get("text", ""))})
            elif t in ("voice", "picture"):
                name = safe_name(str(b.get("file", "")))
                if not name or name not in names:
                    continue
                target = os.path.join(folder, name)
                os.makedirs(os.path.dirname(target), exist_ok=True)
                with z.open(name) as src, open(target, "wb") as dst:
                    shutil.copyfileobj(src, dst)
                kept = {"type": t, "file": name}
                if t == "voice":
                    kept.update(seconds=float(b.get("seconds") or 0), peaks=b.get("peaks") or [], transcript=str(b.get("transcript") or ""))
                blocks.append(kept)
    return tidy_blocks(blocks)


def tidy_blocks(blocks):
    """Text before and after every voice memo and picture, and never two texts in a row."""
    out = []
    for b in blocks:
        if b["type"] == "text" and out and out[-1]["type"] == "text":
            out[-1]["text"] += ("\n" if out[-1]["text"] and b["text"] else "") + b["text"]
        else:
            if b["type"] != "text" and (not out or out[-1]["type"] != "text"):
                out.append({"type": "text", "text": ""})
            out.append(dict(b))
    if not out or out[-1]["type"] != "text":
        out.append({"type": "text", "text": ""})
    return out


def write_nt(blocks, folder, path):
    keep = []
    files = []
    for b in blocks:
        b = dict(b)
        if b.get("type") in ("voice", "picture"):
            name = safe_name(b.get("file", ""))
            if not name or not os.path.isfile(os.path.join(folder, name)):
                continue
            b["file"] = name
            files.append(name)
        keep.append(b)
    part = path + ".part"
    with zipfile.ZipFile(part, "w") as z:
        z.writestr(zipfile.ZipInfo("mimetype"), MIME, compress_type=zipfile.ZIP_STORED)
        note = {"format": "awl-note", "version": 1, "blocks": keep}
        z.writestr("note.json", json.dumps(note, ensure_ascii=False, indent=1), compress_type=zipfile.ZIP_DEFLATED)
        for name in dict.fromkeys(files):  # sound and pictures are squeezed already
            z.write(os.path.join(folder, name), name, compress_type=zipfile.ZIP_STORED)
    os.replace(part, path)


# ---------------------------------------------------------------- as text, Markdown or a web page

def boxed(title, words, width=64):
    inner = width - 4
    top = "╭─ " + title + " " + "─" * max(0, width - len(title) - 5) + "╮"
    lines = [top]
    for para in words.split("\n") or [""]:
        for line in textwrap.wrap(para, inner) or [""]:
            lines.append("│ " + line.ljust(inner) + " │")
    lines.append("╰" + "─" * (width - 2) + "╯")
    return "\n".join(lines)


# A note's own marks: **bold**, *italic*, __underline__, ~~struck~~, `code`; at a line's start "# ",
# "## ", "### " (headings), "> " (a quote), "- ", "* ", "• ", "1. " (points) and "- [ ] " (a box).
INLINE = [
    (re.compile(r"`([^`]+)`"), r"<code>\1</code>"),
    (re.compile(r"\*\*\*(?=\S)(.+?)(?<=\S)\*\*\*"), r"<strong><em>\1</em></strong>"),
    (re.compile(r"\*\*(?=\S)(.+?)(?<=\S)\*\*"), r"<strong>\1</strong>"),
    (re.compile(r"(?<![\w*])\*(?=[^\s*])([^*]+?)(?<=\S)\*(?![\w*])"), r"<em>\1</em>"),
    (re.compile(r"__(?=\S)(.+?)(?<=\S)__"), r"<u>\1</u>"),
    (re.compile(r"~~(?=\S)(.+?)(?<=\S)~~"), r"<s>\1</s>"),
]
POINT = re.compile(r"^\s*(?:([-*•])|(\d+)[.)]) (?:\[([ xX])\] )?(.*)$")


def inline_html(line):
    out, pos = [], 0
    for m in re.finditer(r"`[^`]+`", line):  # code keeps its words as they are
        out.append(marks_html(line[pos:m.start()]))
        out.append("<code>" + html.escape(m.group(0)[1:-1]) + "</code>")
        pos = m.end()
    out.append(marks_html(line[pos:]))
    return "".join(out)


def marks_html(text):
    text = html.escape(text, quote=False)
    for pat, rep in INLINE[1:]:
        text = pat.sub(rep, text)
    return text


def marked_html(text):
    """Words with a note's marks, as a web page shows them."""
    out, para, points = [], [], None

    def flush():
        nonlocal para, points
        if para:
            out.append("<p>" + "<br>".join(para) + "</p>")
            para = []
        if points:
            tag = points[0]
            out.append(f"<{tag}>" + "".join(points[1:]) + f"</{tag}>")
            points = None

    for line in text.split("\n"):
        h = re.match(r"^(#{1,3}) (.*)$", line)
        p = POINT.match(line)
        if h:
            flush()
            n = len(h.group(1))
            out.append(f"<h{n}>{inline_html(h.group(2))}</h{n}>")
        elif line.startswith("> "):
            flush()
            out.append(f"<blockquote>{inline_html(line[2:])}</blockquote>")
        elif p:
            if para:
                flush()
            tag = "ol" if p.group(2) else "ul"
            if points and points[0] != tag:
                flush()
            if not points:
                points = [tag]
            box = "" if p.group(3) is None else ('<input type="checkbox" disabled' + (" checked" if p.group(3) in "xX" else "") + "> ")
            points.append(f"<li>{box}{inline_html(p.group(4))}</li>")
        elif line.strip() == "":
            flush()
        else:
            if points:
                flush()
            para.append(inline_html(line))
    flush()
    return "\n".join(out)


def marked_md(text):
    """Words with a note's marks, for Markdown, where __ means bold: underline is <u></u> there."""
    out = []
    for line in text.split("\n"):
        parts = re.split(r"(`[^`]+`)", line)
        out.append("".join(x if x.startswith("`") else INLINE[4][0].sub(r"<u>\1</u>", x) for x in parts))
    return "\n".join(out)


def export(blocks, folder, out, progress=None):
    """Writes the note as OUT in the kind its ending says. Voice memos become their words (worked out
    now if they weren't yet); pictures, and memos without words, are copied into "<name> files"
    beside it, except in a web page, which holds them itself. Returns the folders made."""
    kind = ext_of(out)
    page = kind in ("html", "htm")
    md = kind in ("md", "markdown")
    stem = os.path.splitext(os.path.basename(out))[0]
    side_name = stem + " files"
    side = os.path.join(os.path.dirname(out), side_name)
    used_side = False
    voices = [b for b in blocks if b.get("type") == "voice"]
    done = 0

    def put_aside(name):
        nonlocal used_side
        os.makedirs(side, exist_ok=True)
        used_side = True
        target = os.path.join(side, os.path.basename(name))
        shutil.copyfile(os.path.join(folder, name), target)
        return side_name + "/" + os.path.basename(name)

    parts = []
    for b in blocks:
        t = b.get("type")
        if t == "text":
            text = b.get("text", "")
            if page:
                parts.append(f'<div class="text">{marked_html(text)}</div>' if text.strip() else "")
            elif md:
                parts.append(marked_md(text))
            else:
                parts.append(text)
        elif t == "voice":
            words = (b.get("transcript") or "").strip()
            src = os.path.join(folder, safe_name(b.get("file", "")))
            why = ""
            if not words and os.path.isfile(src):
                got, why = transcribe_file(src)
                words = (got or "").strip()
                b["transcript"] = words
            missing = "Not turned into words: speech to words isn't set up in Notes." if why and ("whisper" in why or "model" in why) \
                else "No words were made out."
            done += 1
            if progress:
                progress(done / max(1, len(voices)))
            title = "Voice memo · " + clock(b.get("seconds"))
            if page:
                audio = ""
                if os.path.isfile(src):
                    data = base64.b64encode(open(src, "rb").read()).decode()
                    audio = f'<audio controls src="data:{"audio/ogg" if src.endswith(".ogg") else "audio/wav"};base64,{data}"></audio>'
                parts.append(f'<figure class="voice"><figcaption>{html.escape(title)}</figcaption>{audio}'
                             f'<blockquote>{html.escape(words) if words else "<i>" + html.escape(missing) + "</i>"}</blockquote></figure>')
            elif md:
                link = put_aside(safe_name(b["file"])) if os.path.isfile(src) else ""
                quote = "\n".join("> " + line if line else ">" for line in (words or f"*{missing}*").split("\n"))
                parts.append(f"> **{title}**" + (f" · [listen](<{link}>)" if link else "") + "\n>\n" + quote)
            else:
                body = words
                if not words:
                    body = "(" + missing
                    if os.path.isfile(src):
                        body += " The recording is in " + put_aside(safe_name(b["file"])) + "."
                    body += ")"
                parts.append(boxed(title, body))
        elif t == "picture":
            name = safe_name(b.get("file", ""))
            src = os.path.join(folder, name)
            if not os.path.isfile(src):
                continue
            if page:
                mime = "image/svg+xml" if name.endswith(".svg") else "image/" + ("jpeg" if ext_of(name) in ("jpg", "jpeg") else ext_of(name))
                data = base64.b64encode(open(src, "rb").read()).decode()
                parts.append(f'<img src="data:{mime};base64,{data}" alt="">')
            elif md:
                parts.append(f"![{os.path.basename(name)}](<{put_aside(name)}>)")
            else:
                parts.append(f"[Picture: {put_aside(name)}]")
    if page:
        body = "\n".join(p for p in parts if p)
        doc = f"""<!DOCTYPE html>
<html><head><meta charset="utf-8"><title>{html.escape(stem)}</title>
<style>
body {{ font: 16px/1.6 system-ui, sans-serif; max-width: 46rem; margin: 3rem auto; padding: 0 1.2rem; color: #1c1a28; background: #f6f4fa; }}
.text {{ margin: 0 0 1rem; }}
.text p {{ margin: 0 0 0.8rem; white-space: pre-wrap; }}
.text h1, .text h2, .text h3 {{ line-height: 1.25; margin: 1.4rem 0 0.6rem; }}
.text blockquote {{ margin: 0 0 0.8rem; padding-left: 0.9rem; border-left: 3px solid #c9c4dc; color: #4a4660; }}
.text code {{ font: 0.92em ui-monospace, monospace; background: #ebe8f2; padding: 0.1em 0.3em; border-radius: 5px; }}
img {{ max-width: 100%; border-radius: 12px; margin: 0.4rem 0 1rem; }}
.voice {{ margin: 0 0 1rem; padding: 0.8rem 1rem; border-radius: 14px; background: #ebe8f2; }}
.voice figcaption {{ font-weight: 600; margin-bottom: 0.4rem; }}
.voice audio {{ width: 100%; }}
.voice blockquote {{ margin: 0.6rem 0 0; white-space: pre-wrap; }}
</style></head><body>
{body}
</body></html>
"""
    else:
        # a blank line around every memo and picture; words keep their own line breaks
        doc = "\n\n".join(p.strip("\n") for p in parts if p.strip()) + "\n"
    part = out + ".part"
    with open(part, "w", encoding="utf-8") as f:
        f.write(doc)
    os.replace(part, out)
    return [side] if used_side else []


def save(path, note):
    blocks, folder = note.get("blocks", []), note.get("dir", "")
    if ext_of(path) == "nt":
        write_nt(blocks, folder, path)
        return []
    return export(blocks, folder, path, lambda v: say(progress=round(v, 3)))


# ---------------------------------------------------------------- speech to words

def chosen_model():
    try:
        name = open(CHOSEN).read().strip()
    except OSError:
        name = ""
    order = [name] + list(MODELS) if name in MODELS else list(MODELS)
    for n in order:
        p = os.path.join(MODELS_DIR, MODELS[n]["file"])
        if os.path.isfile(p):
            return n, p
    return None, None


def speech():
    name, _ = chosen_model()
    have = {n: os.path.isfile(os.path.join(MODELS_DIR, m["file"])) for n, m in MODELS.items()}
    return {"engine": bool(shutil.which("whisper-cli")), "model": name or "",
            "models": [{"id": n, "name": m["name"], "mb": m["mb"], "have": have[n], "url": SOURCE + m["file"]} for n, m in MODELS.items()]}


def to_wav16(src):
    """Any recording as Whisper listens: 16 kHz, one channel."""
    fd, dst = tempfile.mkstemp(prefix="awl-notes-", suffix=".wav")
    os.close(fd)
    r = subprocess.run(["ffmpeg", "-nostdin", "-v", "error", "-y", "-i", src, "-ar", str(RATE), "-ac", "1", "-c:a", "pcm_s16le", dst],
                       capture_output=True, text=True)
    if r.returncode != 0:
        os.remove(dst)
        raise RuntimeError(r.stderr.strip() or "The recording couldn't be read.")
    return dst


NOISE = re.compile(r"\[[^\]]*\]|\((?:[^)]*\b(?:music|silence|blank|noise|applause|laugh\w*|inaudible|sigh\w*|breath\w*)\b[^)]*)\)|\*[^*]*\*", re.I)


def clean(text):
    text = NOISE.sub(" ", text)
    return re.sub(r"[ \t]+", " ", " ".join(line.strip() for line in text.splitlines())).strip()


def words_of(wav, quick=False, live=None):
    """What is said in a 16 kHz recording: (text, None) or (None, why not). QUICK is for words shown
    while someone is still talking: Whisper looks at only as much as was said, so it comes back sooner."""
    engine = shutil.which("whisper-cli")
    name, model = chosen_model()
    if not engine:
        return None, "Speech to words needs whisper.cpp: sudo pacman -S whisper-cpp"
    if not model:
        return None, "Speech to words needs a speech model: get one in Notes."
    threads = str(max(1, min(8, (os.cpu_count() or 2))))
    cmd = [engine, "-m", model, "-f", wav, "-nt", "-np", "-t", threads, "-l", MODELS[name]["lang"]]
    if quick:  # 1500 is all of Whisper's 30 seconds; a few seconds of talk needs a fifth of that
        seconds = max(0, os.path.getsize(wav) - 44) / 2 / RATE
        cmd += ["-ac", str(min(1500, int(seconds * 50) + 160)), "-nf"]
    p = subprocess.Popen(cmd, stdout=subprocess.PIPE, stderr=subprocess.PIPE, stdin=subprocess.DEVNULL, text=True)
    if live is not None:
        live.proc = p
    try:
        out, err = p.communicate(timeout=1800)
    except subprocess.TimeoutExpired:
        p.kill()
        return None, "whisper.cpp took too long."
    if p.returncode != 0:
        return None, (err.strip().splitlines() or ["whisper.cpp couldn't do it."])[-1]
    return clean(out), None


def transcribe_file(path):
    try:
        wav = to_wav16(path)
    except (RuntimeError, OSError) as e:
        return None, str(e)
    try:
        return words_of(wav)
    finally:
        os.remove(wav)


def get_model(name):
    if name not in MODELS:
        say(error="There's no such model.")
        return 1
    os.makedirs(MODELS_DIR, exist_ok=True)
    m = MODELS[name]
    dst = os.path.join(MODELS_DIR, m["file"])
    part = dst + ".part"
    try:
        req = urllib.request.Request(SOURCE + m["file"], headers={"User-Agent": "awl-notes"})
        with urllib.request.urlopen(req, timeout=60) as r, open(part, "wb") as f:
            total = int(r.headers.get("Content-Length") or 0)
            got, last = 0, 0
            while True:
                chunk = r.read(1 << 16)
                if not chunk:
                    break
                f.write(chunk)
                got += len(chunk)
                if total and time.monotonic() - last > 0.25:
                    last = time.monotonic()
                    say(progress=round(got / total, 3))
        os.replace(part, dst)
        with open(CHOSEN, "w") as f:
            f.write(name)
    except (OSError, ValueError) as e:
        if os.path.exists(part):
            os.remove(part)
        say(error=f"The model couldn't be downloaded: {e}")
        return 1
    say(done=dst)
    return 0


# ---------------------------------------------------------------- the microphone

def clean_mic():
    """awl's clean mic (Config › Voice: RNNoise taking the noise out) when it's on, else ""."""
    try:
        out = subprocess.run(["pactl", "list", "short", "sources"], capture_output=True, text=True, timeout=3).stdout
    except (OSError, subprocess.SubprocessError):
        return ""
    return "awl_clean_mic" if any(line.split("\t")[1:2] == ["awl_clean_mic"] for line in out.splitlines()) else ""


def recorder():
    clean = clean_mic()
    if shutil.which("parec"):
        return ["parec", f"--rate={RATE}", "--channels=1", "--format=s16le", "--latency-msec=40"] + ([f"--device={clean}"] if clean else [])
    return ["pw-record", "--raw", "--rate", str(RATE), "--channels", "1", "--format", "s16"] + (["--target", clean] if clean else []) + ["-"]


class Listening:
    """The microphone, 16 kHz, into a WAV file, telling how loud it is as it goes."""

    def __init__(self, wav_path):
        self.wav = wave.open(wav_path, "wb")
        self.wav.setnchannels(1)
        self.wav.setsampwidth(2)
        self.wav.setframerate(RATE)
        self.frames = 0
        self.loudness = []  # one per 50 ms
        self.lock = threading.Lock()
        self.proc = subprocess.Popen(recorder(), stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, stdin=subprocess.DEVNULL)
        self.thread = threading.Thread(target=self.run, daemon=True)
        self.thread.start()

    def run(self):
        step = RATE // 20 * 2
        while True:
            chunk = self.proc.stdout.read(step)
            if not chunk:
                break
            n = len(chunk) // 2
            if n == 0:
                continue
            samples = struct.unpack(f"<{n}h", chunk[:n * 2])
            rms = math.sqrt(sum(s * s for s in samples) / n) / 32768
            level = min(1.0, math.sqrt(rms * 4))  # quiet speech still shows
            with self.lock:
                if self.wav is None:
                    break
                self.wav.writeframes(chunk[:n * 2])
                self.frames += n
                self.loudness.append(level)
            say(level=round(level, 3), seconds=round(self.frames / RATE, 2))

    def stop(self):
        if self.proc.poll() is None:
            self.proc.terminate()
            try:
                self.proc.wait(timeout=3)
            except subprocess.TimeoutExpired:
                self.proc.kill()
        self.thread.join(timeout=3)
        with self.lock:
            if self.wav is not None:
                self.wav.close()
                self.wav = None
        return self.frames / RATE


def peaks_of(loudness, bars=48):
    if not loudness:
        return []
    out = []
    for i in range(bars):
        a = int(i * len(loudness) / bars)
        b = max(a + 1, int((i + 1) * len(loudness) / bars))
        part = loudness[a:b] or [0]
        out.append(max(part))
    top = max(out) or 1
    return [round(v / top, 3) for v in out]


class Live:
    """Words made out while someone is still talking, shown as they come ({"partial"} lines).

    What was said is cut into parts at pauses; words of finished parts stay as they are, and only the
    part still being said is heard again, so it keeps up however long the talking goes on. "drop"
    takes back the last word shown."""

    def __init__(self, ear, wav):
        self.ear, self.wav = ear, wav
        self.settled = []  # words of the finished parts
        self.head = []  # words of the part still being said
        self.start = 0  # the frame where that part starts
        self.heard_to = 0  # the frame the words shown were heard up to
        self.turn = 0  # goes up when the parts change, so words heard before that are thrown away
        self.shown = ""
        self.lock = threading.Lock()
        self.stopping = threading.Event()
        self.proc = None
        self.thread = threading.Thread(target=self.run, daemon=True)
        self.thread.start()

    def heard(self, a, b):
        snap = copy_wav(self.wav, a, b)
        try:
            text, why = words_of(snap, True, self)
        finally:
            os.remove(snap)
        return (text or "").split(), why

    def show(self):
        text = " ".join(self.settled + self.head)
        if text != self.shown:
            self.shown = text
            say(partial=text)

    def run(self):
        done_to = 0
        while not self.stopping.is_set():
            with self.ear.lock:
                if self.ear.wav is None:
                    return
                frames = self.ear.frames
                self.ear.wav._file.flush()
                loud = list(self.ear.loudness)
            with self.lock:
                start, turn = self.start, self.turn
            if frames - start < RATE * 0.7 or frames - max(done_to, start) < RATE * 0.4:
                self.stopping.wait(0.15)
                continue
            cut = pause_in(loud, start, frames)
            words, why = self.heard(start, cut or frames)
            if self.stopping.is_set():
                return
            if why:
                say(error=why)
                return
            with self.lock:
                if turn != self.turn:
                    continue
                if cut:  # a finished part
                    self.settled += words
                    self.head = []
                    self.start = self.heard_to = cut
                    self.turn += 1
                else:
                    self.head = words
                    self.heard_to = frames
                    done_to = frames
                self.show()

    def drop(self):
        with self.lock:
            words = self.settled + self.head
            if words:
                words.pop()
            self.settled, self.head = words, []
            self.start = max(self.start, self.heard_to)
            self.turn += 1
            self.show()

    def quit(self):
        self.stopping.set()
        p = self.proc
        if p and p.poll() is None:
            p.terminate()
        self.thread.join(timeout=10)

    def finish(self, frames, loud):
        """All the words, once the microphone is off: (text, why not). When nothing more was said
        after the words last shown, they are the words, at once; else the part still being said is
        heard once more."""
        with self.lock:
            start, words, head, heard_to = self.start, list(self.settled), list(self.head), self.heard_to
        per = RATE // 20
        part, tail = loud[start // per:frames // per], loud[max(start, heard_to) // per:frames // per]
        floor = sorted(part)[len(part) // 6] if part else 0
        line = floor + ((max(part) if part else 0) - floor) * 0.2
        if frames - max(start, heard_to) < RATE * 0.25 or (len(part) >= 20 and tail and max(tail) <= line):
            return " ".join(words + head), None
        more, why = self.heard(start, frames)
        if why:
            return None, why
        return " ".join(words + more), None


def pause_in(loud, start, frames):
    """Where a pause is in the part being said, once it is long enough to be worth cutting: a frame,
    or None. LOUD has one level per 50 ms."""
    per = RATE // 20
    a = start // per
    part = loud[a:frames // per]
    if len(part) < 120:  # under 6 seconds: let it grow
        return None
    floor = sorted(part)[len(part) // 6]
    line = floor + (max(part) - floor) * 0.2
    end = len(part) - 6  # not the last 0.3 s, which may be the start of a word
    for k in range(end - 8, 40, -1):  # the latest 0.4 s that is quiet, not in the first 2 s
        if max(part[k:k + 8]) <= line:
            return (a + k + 4) * per
    if len(part) >= 400:  # 20 seconds without a pause: the quietest moment of the last few
        k = min(range(len(part) - 80, end), key=lambda j: part[j])
        return (a + k) * per
    return None


def commands(live):
    """Reads what Notes says while listening: "drop" takes back a word; "stop" or "cancel" ends it."""
    for line in sys.stdin:
        c = line.strip()
        if c in ("stop", "cancel"):
            return c
        if c == "drop" and live:
            live.drop()
    return "gone"  # Notes went away


def speech_ready():
    return bool(shutil.which("whisper-cli")) and chosen_model()[0] is not None


# A laptop's microphone (and the clean mic) records speech quietly: memos came out 20 dB below
# normal and played back as if silent. This brings speech up to a normal level, by at most 40 times
# (32 dB), with a limiter so loud bits don't clip.
LOUDER = "speechnorm=e=40:r=0.0005:l=1,alimiter=limit=0.95"
# awl's apps run as quickshell, which awl's mixer takes for the shell's own sounds and hides;
# their sound goes to PipeWire under their own name instead.
def sound_named(name, node):
    return {"PIPEWIRE_PROPS": f'{{ application.name = "{name}" node.name = "{node}" application.icon-name = "{node}" }}'}


def record(out):
    os.makedirs(os.path.dirname(out) or ".", exist_ok=True)
    fd, wav = tempfile.mkstemp(prefix="awl-memo-", suffix=".wav")
    os.close(fd)
    try:
        ear = Listening(wav)
    except OSError as e:
        say(error=f"The microphone couldn't be used: {e}")
        return 1
    live = Live(ear, wav) if speech_ready() else None
    how = commands(live)
    if live:
        live.quit()
    seconds = ear.stop()
    if how == "cancel":
        os.remove(wav)
        say(cancelled=True)
        return 0
    if seconds < 0.3:
        os.remove(wav)
        say(error="Nothing was recorded. Is a microphone there, and not muted?")
        return 1
    extra = {}
    if live:
        text, why = live.finish(ear.frames, ear.loudness)
        if not why:
            extra["transcript"] = text
    peaks = peaks_of(ear.loudness)
    result = out
    if shutil.which("ffmpeg") and out.endswith(".ogg"):
        r = subprocess.run(["ffmpeg", "-nostdin", "-v", "error", "-y", "-i", wav, "-af", LOUDER, "-c:a", "libopus", "-b:a", "32k", "-ac", "1", out + ".part.ogg"],
                           capture_output=True)
        if r.returncode == 0:
            os.replace(out + ".part.ogg", out)
            os.remove(wav)
        else:
            result = os.path.splitext(out)[0] + ".wav"
            shutil.move(wav, result)
    else:
        result = os.path.splitext(out)[0] + ".wav"
        shutil.move(wav, result)
    say(done=result, seconds=round(seconds, 2), peaks=peaks, **extra)
    return 0


def dictate():
    if not speech_ready():
        say(error="setup")
        return 1
    fd, wav = tempfile.mkstemp(prefix="awl-dictate-", suffix=".wav")
    os.close(fd)
    try:
        ear = Listening(wav)
    except OSError as e:
        say(error=f"The microphone couldn't be used: {e}")
        return 1
    live = Live(ear, wav)
    how = commands(live)
    live.quit()
    ear.stop()
    try:
        if how != "stop":
            say(cancelled=True)
            return 0
        text, why = live.finish(ear.frames, ear.loudness)
        if why:
            say(error=why)
            return 1
        say(text=text or "")
    finally:
        os.remove(wav)
    return 0


def copy_wav(path, a, b):
    """Frames A to B of a WAV that may still be being written, as a WAV of its own: at least 1.2 s
    long, since Whisper hears nothing in less than a second."""
    fd, dst = tempfile.mkstemp(prefix="awl-heard-", suffix=".wav")
    os.close(fd)
    with open(path, "rb") as f:
        f.seek(44 + a * 2)
        data = f.read((b - a) * 2)
    data += b"\0" * max(0, int(RATE * 1.2) * 2 - len(data))
    with wave.open(dst, "wb") as w:
        w.setnchannels(1)
        w.setsampwidth(2)
        w.setframerate(RATE)
        w.writeframes(data)
    return dst


# ---------------------------------------------------------------- adding files

SOUNDS = {"ogg", "opus", "mp3", "m4a", "wav", "flac", "aac", "oga", "webm"}


def sound_shape(path, bars=48):
    """How long a recording is, and how loud it is along the way."""
    seconds = 0.0
    try:
        r = subprocess.run(["ffprobe", "-v", "error", "-show_entries", "format=duration", "-of", "csv=p=0", path],
                           capture_output=True, text=True, timeout=30)
        seconds = float(r.stdout.strip() or 0)
    except (OSError, ValueError, subprocess.TimeoutExpired):
        pass
    try:
        raw = subprocess.run(["ffmpeg", "-nostdin", "-v", "error", "-i", path, "-ac", "1", "-ar", "2000", "-f", "s16le", "-"],
                             capture_output=True, timeout=120).stdout
    except (OSError, subprocess.TimeoutExpired):
        raw = b""
    n = len(raw) // 2
    if not n:
        return seconds, []
    samples = struct.unpack(f"<{n}h", raw[:n * 2])
    step = max(1, n // 100)
    loud = [math.sqrt(sum(v * v for v in samples[i:i + step]) / len(samples[i:i + step])) / 32768 for i in range(0, n, step)]
    return seconds or n / 2000, peaks_of([min(1.0, math.sqrt(v * 4)) for v in loud], bars)


def add_file(src, folder):
    kind = "picture" if ext_of(src) in PICTURES else "voice" if ext_of(src) in SOUNDS else ""
    if not kind:
        raise ValueError("Only pictures and sound can go into a note.")
    sub = "pictures" if kind == "picture" else "voice"
    os.makedirs(os.path.join(folder, sub), exist_ok=True)
    base = re.sub(r"[^\w.\- ]+", "_", os.path.basename(src)).strip(" .") or "file"
    stem, ext = os.path.splitext(base)
    name, n = base, 2
    while os.path.exists(os.path.join(folder, sub, name)):
        name, n = f"{stem} {n}{ext}", n + 1
    shutil.copyfile(src, os.path.join(folder, sub, name))
    out = {"type": kind, "file": f"{sub}/{name}"}
    if kind == "voice":
        seconds, peaks = sound_shape(os.path.join(folder, sub, name))
        out.update(seconds=round(seconds, 2), peaks=peaks, transcript="")
    return out


# ---------------------------------------------------------------- the app

def launch(paths):
    import urllib.parse
    here = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
    qml = os.path.join(here, "NotesApp.qml")
    files = []
    for p in paths:
        if p.startswith("file://"):
            p = urllib.parse.unquote(urllib.parse.urlparse(p).path)
        if p:
            files.append(os.path.abspath(os.path.expanduser(p)))
    told = subprocess.run(["qs", "-p", qml, "ipc", "call", "notes", "open", "\n".join(files)], capture_output=True, timeout=10)
    if told.returncode == 0:
        try:  # bring its window forward
            for c in json.loads(subprocess.run(["hyprctl", "clients", "-j"], capture_output=True, text=True, timeout=5).stdout):
                if c.get("class") == "awl-notes":
                    subprocess.run(["hyprctl", "dispatch", f'hl.dsp.focus({{ window = "address:{c["address"]}" }})'], capture_output=True, timeout=5)
        except Exception:
            pass
        return 0
    subprocess.Popen(["qs", "-p", qml], env=dict(os.environ, AWL_NOTES_OPEN="\n".join(files), **sound_named("Notes", "awl-notes")), stdin=subprocess.DEVNULL,
                     stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, start_new_session=True)
    return 0


def tidy_work(state, keep):
    work = os.path.join(state, "work")
    if not os.path.isdir(work) or not os.path.basename(os.path.normpath(state)) == "notes":
        return
    for name in os.listdir(work):
        p = os.path.join(work, name)
        if name not in keep and os.path.isdir(p) and not os.path.islink(p):
            shutil.rmtree(p, ignore_errors=True)


# ---------------------------------------------------------------- the commands

def main():
    args = sys.argv[1:]
    if not args:
        print(__doc__)
        return 2
    cmd = args[0]
    try:
        if cmd == "open" and len(args) == 3:
            say(blocks=open_note(args[1], args[2]))
        elif cmd == "save" and len(args) == 2:
            note = json.loads(sys.stdin.readline() or "{}")
            extra = save(os.path.abspath(args[1]), note)
            say(done=os.path.abspath(args[1]), extra=extra)
        elif cmd == "export" and len(args) == 3:
            folder = tempfile.mkdtemp(prefix="awl-note-")
            try:
                blocks = open_note(args[1], folder)
                extra = export(blocks, folder, os.path.abspath(args[2]), lambda v: say(progress=round(v, 3)))
            finally:
                shutil.rmtree(folder, ignore_errors=True)
            say(done=os.path.abspath(args[2]), extra=extra)
        elif cmd == "record" and len(args) == 2:
            return record(os.path.abspath(args[1]))
        elif cmd == "dictate":
            return dictate()
        elif cmd == "transcribe" and len(args) == 2:
            text, why = transcribe_file(args[1])
            say(**({"error": why} if why else {"text": text}))
        elif cmd == "speech":
            say(**speech())
        elif cmd == "choose-model" and len(args) == 2 and args[1] in MODELS:
            os.makedirs(MODELS_DIR, exist_ok=True)
            with open(CHOSEN, "w") as f:
                f.write(args[1])
            say(**speech())
        elif cmd == "get-model" and len(args) == 2:
            return get_model(args[1])
        elif cmd == "add" and len(args) == 3:
            say(**add_file(args[1], args[2]))
        elif cmd == "launch":
            return launch(args[1:])
        elif cmd == "tidy" and len(args) >= 2:
            tidy_work(args[1], set(args[2:]))
        else:
            print(__doc__)
            return 2
    except (OSError, ValueError, zipfile.BadZipFile, json.JSONDecodeError, RuntimeError) as e:
        say(error=str(e) or "That didn't work.")
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
