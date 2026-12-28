#!/usr/bin/env python3
"""The compressor: makes a file (or a folder) smaller, at one of seven strengths.

  compress.py probe PATH            what it is, and what each strength does to it (JSON)
  compress.py estimate PATH         about how big it comes out at each strength: {"estimates": [7 sizes],
                                    "final": bool} lines, the first guess quickly, then better ones
  compress.py run PATH LEVEL        compress it: {"progress": 0..1} lines, then {"done", "bytes"}

Videos are made H.264 (plays everywhere: chats, phones, browsers), smaller pictures and fewer frames
at the strong end. Pictures become JPEG (WebP when they have see-through parts), sound becomes AAC,
and anything else (and folders) a zip, or a .tar.xz at the three strongest settings.
The result goes in ~/.cache/awl/compressed until it is saved somewhere; stopping a run removes it.
"""
import json
import lzma
import os
import re
import shutil
import signal
import subprocess
import sys
import tarfile
import tempfile
import time
import zipfile
import zlib

LEVELS = 7
CACHE = os.path.join(os.environ.get("XDG_CACHE_HOME") or os.path.expanduser("~/.cache"), "awl", "compressed")
VIDEO = {"mp4", "mkv", "webm", "mov", "avi", "m4v", "flv", "wmv", "ts", "mts", "3gp", "mpg", "mpeg", "ogv"}
AUDIO = {"mp3", "wav", "flac", "ogg", "opus", "m4a", "aac", "wma", "aiff", "aif", "alac"}
PICTURE = {"png", "jpg", "jpeg", "webp", "bmp", "tif", "tiff", "heic", "avif"}

# Per strength: x264 quality (higher is smaller), the most the short side of the picture keeps,
# a frame rate cap, and the sound's bit rate in kbit/s.
VIDEO_LEVELS = [(21, None, None, 192), (23, None, None, 160), (25, None, None, 128), (27, 1080, None, 128),
                (29, 1080, None, 96), (31, 720, None, 96), (34, 480, 30, 64)]
PICTURE_LEVELS = [(92, None), (86, None), (80, None), (74, 3840), (66, 2560), (58, 1920), (48, 1280)]  # JPEG quality, longest side
AUDIO_LEVELS = [256, 192, 160, 128, 96, 80, 64]
ARCHIVE_LEVELS = [("zip", 1), ("zip", 4), ("zip", 6), ("zip", 9), ("xz", 3), ("xz", 6), ("xz", 9)]

child = None  # the ffmpeg at work, stopped with us


def with_us():
    """An ffmpeg this starts stops when this stops, however it stops."""
    import ctypes
    try:
        ctypes.CDLL("libc.so.6").prctl(1, signal.SIGKILL)  # PR_SET_PDEATHSIG
    except Exception:
        pass


def say(**what):
    print(json.dumps(what), flush=True)


def stop(*_):
    if child and child.poll() is None:
        child.kill()
    raise SystemExit(1)


def ext_of(path):
    return os.path.splitext(path)[1][1:].lower()


def ffprobe(path):
    try:
        out = subprocess.run(["ffprobe", "-v", "error", "-print_format", "json", "-show_format", "-show_streams", path],
                             capture_output=True, text=True, timeout=20).stdout
        return json.loads(out or "{}")
    except (OSError, subprocess.TimeoutExpired, ValueError):
        return {}


def folder_size(path):
    total, count = 0, 0
    for root, _, names in os.walk(path):
        for n in names:
            try:
                total += os.lstat(os.path.join(root, n)).st_size
                count += 1
            except OSError:
                pass
    return total, count


def what(path):
    """kind (video, audio, picture, folder, file), with the facts its strengths depend on."""
    if os.path.isdir(path):
        size, count = folder_size(path)
        return {"kind": "folder", "bytes": size, "files": count}
    info = {"kind": "file", "bytes": os.path.getsize(path)}
    ext = ext_of(path)
    if ext in VIDEO or ext in AUDIO or ext in PICTURE:
        p = ffprobe(path)
        streams = p.get("streams", [])
        v = next((s for s in streams if s.get("codec_type") == "video" and not s.get("disposition", {}).get("attached_pic")), None)
        a = [s for s in streams if s.get("codec_type") == "audio"]
        seconds = float(p.get("format", {}).get("duration") or 0)
        if v and ext in VIDEO and seconds > 0:
            num, _, den = (v.get("avg_frame_rate") or v.get("r_frame_rate") or "0/1").partition("/")
            fps = float(num) / float(den or 1) if float(den or 1) else 0
            info.update(kind="video", seconds=seconds, w=v.get("width", 0), h=v.get("height", 0), fps=round(fps, 2),
                        sound=len(a))
        elif v and ext in PICTURE:
            alpha = any(k in (v.get("pix_fmt") or "") for k in ("rgba", "ya", "argb", "bgra", "yuva", "pal8"))
            info.update(kind="picture", w=v.get("width", 0), h=v.get("height", 0), alpha=alpha)
        elif a and seconds > 0:
            info.update(kind="audio", seconds=seconds)
    return info


def short_side_filter(w, h, most):
    if not most or min(w, h) <= most:
        return None
    return f"scale=-2:{most}" if w >= h else f"scale={most}:-2"


def levels_about(info):
    """What each strength does, in a few words, for this file."""
    kind = info["kind"]
    out = []
    for i in range(LEVELS):
        if kind == "video":
            _, most, fps, kbit = VIDEO_LEVELS[i]
            short = min(info["w"], info["h"])
            size = f"down to {most}p" if most and short > most else f"keeps {short}p"
            rate = f", {fps} fps" if fps and info["fps"] > fps + 1 else ""
            out.append(["Looks the same", "Barely softer", "A little softer", "Softer", "Clearly softer", "Much softer", "Smallest, rough"][i] + f": {size}{rate}")
        elif kind == "picture":
            q, most = PICTURE_LEVELS[i]
            longest = max(info["w"], info["h"])
            size = f", down to {most} px wide" if most and longest > most else ""
            out.append(f"{'WebP' if info.get('alpha') else 'JPEG'} at quality {q}{size}")
        elif kind == "audio":
            out.append(f"AAC at {AUDIO_LEVELS[i]} kbit/s")
        else:
            fmt, lvl = ARCHIVE_LEVELS[i]
            out.append(f"Zip, level {lvl}" if fmt == "zip" else f"tar.xz, level {lvl}" + (" (slow)" if lvl == 9 else ""))
    return out


def out_path(path, info):
    name = os.path.basename(path.rstrip("/"))
    stem = os.path.splitext(name)[0] if info["kind"] != "folder" else name
    return os.path.join(CACHE, f"{stem} (compressed)")


def result_ext(info, level):
    kind = info["kind"]
    if kind == "video":
        return ".mp4"
    if kind == "picture":
        return ".webp" if info.get("alpha") else ".jpg"
    if kind == "audio":
        return ".m4a"
    return ".zip" if ARCHIVE_LEVELS[level][0] == "zip" else ".tar.xz"


# ------------------------------------------------------------------ video and sound
def video_args(info, level):
    crf, most, fps, kbit = VIDEO_LEVELS[level]
    filters = [f for f in (short_side_filter(info["w"], info["h"], most),
                           f"fps={fps}" if fps and info["fps"] > fps + 1 else None) if f]
    args = ["-c:v", "libx264", "-preset", "medium", "-crf", str(crf), "-pix_fmt", "yuv420p"]
    return (["-vf", ",".join(filters)] if filters else []) + args, kbit


def estimate_video(path, info):
    """Every strength at once: pieces from across the video, each one x264 keyframe span long (so
    keyframes weigh what they will in the whole), made at all five strengths from one decoding.
    A first guess comes after one piece and gets better with each of up to seven."""
    global child
    seconds, span = info["seconds"], 250 / max(1, info["fps"] or 30)
    whole = seconds <= span * 4
    count = 1 if whole else min(7, int(seconds // span))
    spots = [0] if whole else [(seconds - span) * (i + 0.5) / count for i in (3, 1, 5, 0, 6, 2, 4) if i < count]
    length = seconds if whole else span
    made = [0] * LEVELS
    with tempfile.TemporaryDirectory(prefix="awl-compress-") as tmp:
        for n, at in enumerate(spots, 1):
            outs = []
            for level in range(LEVELS):
                outs += ["-map", "0:v:0"] + video_args(info, level)[0] + ["-f", "h264", os.path.join(tmp, f"{level}.h264")]
            child = subprocess.Popen(["ffmpeg", "-v", "error", "-y", "-ss", f"{at:.2f}", "-t", f"{length:.2f}", "-i", path]
                                     + outs, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, preexec_fn=with_us)
            child.wait()
            for level in range(LEVELS):
                f = os.path.join(tmp, f"{level}.h264")
                made[level] += os.path.getsize(f) if os.path.exists(f) else 0
            done = n * length
            yield [int((made[level] / done + info.get("sound", 0) * VIDEO_LEVELS[level][3] * 125) * seconds * 1.01)
                   for level in range(LEVELS)], n == len(spots)


def run_ffmpeg(args, seconds, out):
    """ffmpeg with -progress, telling how far it is; the result moved into place when it is done."""
    global child
    part = out + ".part" + os.path.splitext(out)[1]
    child = subprocess.Popen(["ffmpeg", "-v", "error", "-y", "-nostats", "-progress", "pipe:1"] + args + [part],
                             stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True, preexec_fn=with_us)
    try:
        last = 0
        for line in child.stdout:
            m = re.match(r"out_time_us=(\d+)", line)
            if m and seconds and time.monotonic() - last > 0.25:
                last = time.monotonic()
                say(progress=min(0.999, int(m.group(1)) / 1e6 / seconds))
        err = child.stderr.read()
        if child.wait() != 0:
            raise RuntimeError(err.strip().splitlines()[-1] if err.strip() else "ffmpeg stopped")
        os.replace(part, out)
    finally:
        if os.path.exists(part):
            os.remove(part)


def run_video(path, info, level, out):
    vargs, kbit = video_args(info, level)
    audio = ["-c:a", "aac", "-b:a", f"{kbit}k"] if info.get("sound") else []
    run_ffmpeg(["-i", path, "-map", "0:v:0", "-map", "0:a?", "-sn", "-dn"] + vargs + audio
               + ["-movflags", "+faststart"], info["seconds"], out)


def run_audio(path, info, level, out):
    run_ffmpeg(["-i", path, "-vn", "-c:a", "aac", "-b:a", f"{AUDIO_LEVELS[level]}k"], info["seconds"], out)


# ------------------------------------------------------------------ pictures
def picture(path, info, level):
    """The picture made smaller, as bytes."""
    from PIL import Image, ImageOps
    import io
    q, most = PICTURE_LEVELS[level]
    with Image.open(path) as im:
        im = ImageOps.exif_transpose(im)
        if most and max(im.size) > most:
            im.thumbnail((most, most), Image.LANCZOS)
        buf = io.BytesIO()
        if info.get("alpha"):
            im.convert("RGBA").save(buf, "WEBP", quality=q, method=5)
        else:
            im.convert("RGB").save(buf, "JPEG", quality=q, optimize=True, progressive=True)
        return buf.getvalue()


# ------------------------------------------------------------------ anything else, and folders
def members(path):
    """(full path, name in the archive) of every file, a folder's under its own name."""
    if not os.path.isdir(path):
        return [(path, os.path.basename(path))]
    top = os.path.dirname(path.rstrip("/"))
    found = []
    for root, dirs, names in os.walk(path):
        dirs.sort()
        for n in sorted(names):
            full = os.path.join(root, n)
            if os.path.isfile(full) and not os.path.islink(full):
                found.append((full, os.path.relpath(full, top)))
    return found


def estimate_archive(path, info):
    """Squeeze samples of the biggest files at every strength, and scale that up to the whole."""
    files = sorted(members(path), key=lambda m: -os.path.getsize(m[0]))[:16]
    samples = []
    for full, _ in files:
        size = os.path.getsize(full)
        with open(full, "rb") as f:
            for at in ([0] if size <= 2 << 20 else [0, size // 2]):
                f.seek(at)
                samples.append(f.read(1 << 20))
        if sum(map(len, samples)) >= 6 << 20:
            break
    read = sum(map(len, samples)) or 1
    sizes = []
    for fmt, lvl in ARCHIVE_LEVELS:
        squeezed = sum(len(zlib.compress(d, lvl) if fmt == "zip" else lzma.compress(d, preset=lvl)) for d in samples)
        sizes.append(int(info["bytes"] * squeezed / read + 120 * info.get("files", 1)))
    return sizes


def run_archive(path, info, level, out):
    fmt, lvl = ARCHIVE_LEVELS[level]
    files = members(path)
    total = sum(os.path.getsize(f) for f, _ in files) or 1
    done, last = 0, 0
    part = out + ".part"
    try:
        if fmt == "zip":
            with zipfile.ZipFile(part, "w", zipfile.ZIP_DEFLATED, compresslevel=lvl) as z:
                for full, name in files:
                    with open(full, "rb") as src, z.open(zipfile.ZipInfo.from_file(full, name), "w", force_zip64=True) as dst:
                        while chunk := src.read(1 << 20):
                            dst.write(chunk)
                            done += len(chunk)
                            if time.monotonic() - last > 0.25:
                                last = time.monotonic()
                                say(progress=min(0.999, done / total))
        else:
            with lzma.open(part, "w", preset=lvl) as xz, tarfile.open(fileobj=xz, mode="w") as tar:
                for full, name in files:
                    ti = tar.gettarinfo(full, name)

                    class Counted:  # tells how far it is as tar reads the file
                        def __init__(self, f): self.f = f

                        def read(self, n=-1):
                            nonlocal done, last
                            data = self.f.read(n)
                            done += len(data)
                            if time.monotonic() - last > 0.25:
                                last = time.monotonic()
                                say(progress=min(0.999, done / total))
                            return data
                    with open(full, "rb") as src:
                        tar.addfile(ti, Counted(src))
        os.replace(part, out)
    finally:
        if os.path.exists(part):
            os.remove(part)


# ------------------------------------------------------------------
def estimates(path, info):
    """(size at each strength, whether that is the last word), one or more times."""
    kind = info["kind"]
    if kind == "video":
        yield from estimate_video(path, info)
    elif kind == "audio":
        yield [int(kbit * 125 * info["seconds"] * 1.01) for kbit in AUDIO_LEVELS], True
    elif kind == "picture":
        yield [len(picture(path, info, level)) for level in range(LEVELS)], True
    else:
        yield estimate_archive(path, info), True


def tidy():
    """Results nobody saved are kept two days, for pasting."""
    os.makedirs(CACHE, exist_ok=True)
    for n in os.listdir(CACHE):
        p = os.path.join(CACHE, n)
        try:
            if time.time() - os.path.getmtime(p) > 2 * 86400 or ".part" in n:
                os.remove(p)
        except OSError:
            pass


def main():
    signal.signal(signal.SIGTERM, stop)
    signal.signal(signal.SIGINT, stop)
    if len(sys.argv) < 3:
        print(__doc__)
        return 2
    cmd, path = sys.argv[1], os.path.abspath(os.path.expanduser(sys.argv[2]))
    if not os.path.exists(path):
        say(error="That file isn't there any more.")
        return 1
    info = what(path)
    if cmd == "probe":
        say(**info, name=os.path.basename(path.rstrip("/")), levels=levels_about(info))
        return 0
    level = max(0, min(LEVELS - 1, int(sys.argv[3]) if len(sys.argv) > 3 else 3))
    try:
        if cmd == "estimate":
            for sizes, final in estimates(path, info):
                say(estimates=sizes, final=final)
            return 0
        if cmd == "run":
            tidy()
            out = out_path(path, info) + result_ext(info, level)
            started = time.monotonic()
            if info["kind"] == "video":
                run_video(path, info, level, out)
            elif info["kind"] == "audio":
                run_audio(path, info, level, out)
            elif info["kind"] == "picture":
                with open(out, "wb") as f:
                    f.write(picture(path, info, level))
            else:
                run_archive(path, info, level, out)
            say(done=out, bytes=os.path.getsize(out), seconds=round(time.monotonic() - started, 1))
            return 0
    except (OSError, RuntimeError, ValueError) as e:
        say(error=str(e) or "It couldn't be compressed.")
        return 1
    print(__doc__)
    return 2


if __name__ == "__main__":
    sys.exit(main())
