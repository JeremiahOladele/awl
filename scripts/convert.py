#!/usr/bin/env python3
"""The file converter: makes a copy of a file in another format.

  convert.py probe PATH          what it is, and what it can become (JSON: kind, bytes, targets...)
  convert.py run PATH TARGET     convert it: {"progress": 0..1} lines, then {"done", "bytes"} or {"error"}

Pictures go between PNG, JPEG, WebP, AVIF, GIF, BMP, TIFF, ICO and PDF, and become SVG by tracing
their shapes. SVG drawings become pictures. PDFs become pictures (a zip of them when there are
several pages) or SVG. Videos go between MP4, MKV, WebM and MOV (the streams are copied, not made
again, when the new container takes them), become animated GIFs, or give their sound. Sound goes
between MP3, M4A, OGG, Opus, WAV and FLAC. Notes (.nt, from the Notes app) become plain text,
Markdown or a web page: their voice memos are turned into words, and their pictures (and any memo
that couldn't be) go in a folder beside the text, "<name> files" (a web page holds them itself).
The result goes in ~/.cache/awl/converted until it is saved somewhere; stopping a run removes it.
"""
import io
import json
import math
import os
import re
import shutil
import signal
import subprocess
import sys
import tempfile
import time
import zipfile

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import compress  # noqa: E402  (shares the ffmpeg helpers)
from compress import say, ext_of, ffprobe  # noqa: E402

CACHE = os.path.join(os.environ.get("XDG_CACHE_HOME") or os.path.expanduser("~/.cache"), "awl", "converted")
VIDEO = compress.VIDEO | {"gif_video"}
AUDIO = compress.AUDIO
PICTURE = {"png", "jpg", "jpeg", "webp", "bmp", "tif", "tiff", "avif", "gif", "ico", "tga", "ppm", "jfif", "jp2", "pcx", "dds", "qoi"}

# What each format is, for the list it is picked from
ABOUT = {
    "png": "Sharp, keeps see-through parts",
    "jpg": "Photos, small, no see-through",
    "webp": "Small, for the web, keeps see-through",
    "avif": "Smallest, newer apps only",
    "gif": "Old, 256 colours, can move",
    "bmp": "Plain and big, old apps",
    "tiff": "Print and scanning",
    "ico": "Windows icon, up to 256 px",
    "pdf": "A page to print or send",
    "svg": "Shapes that stay sharp at any size",
    "mp4": "Plays everywhere",
    "mkv": "Keeps every track and subtitle",
    "webm": "For the web",
    "mov": "Apple apps and editors",
    "gif_anim": "A moving picture, no sound",
    "mp3": "Sound that plays everywhere",
    "m4a": "Sound, small, Apple and phones",
    "ogg": "Sound, open format",
    "opus": "Sound, smallest for the quality",
    "wav": "Sound, not squeezed, big",
    "flac": "Sound, not lost, smaller than WAV",
    "zip_png": "Every page, as PNG pictures",
    "zip_jpg": "Every page, as JPEG pictures",
    "txt": "Plain words: memos become words, pictures go beside it",
    "md": "Markdown: words, with the pictures beside it",
    "html": "One web page that holds everything",
}
SHORT = {"png": "sharp", "jpg": "photos", "webp": "web", "avif": "smallest", "gif": "256 colours", "bmp": "plain",
         "tiff": "print", "ico": "icon", "pdf": "a page", "svg": "traced", "mp4": "everywhere", "mkv": "every track",
         "webm": "web", "mov": "Apple", "gif_anim": "moving", "mp3": "everywhere", "m4a": "small", "ogg": "open",
         "opus": "smallest", "wav": "full size", "flac": "lossless", "zip_png": "every page", "zip_jpg": "every page",
         "txt": "plain", "md": "Markdown", "html": "one page"}
LABEL = {"jpg": "JPEG", "webp": "WebP", "webm": "WebM", "opus": "Opus", "flac": "FLAC", "gif_anim": "GIF", "zip_png": "PNG", "zip_jpg": "JPEG", "tiff": "TIFF"}
SAME = {"jpeg": "jpg", "jfif": "jpg", "tif": "tiff", "oga": "ogg"}



def target(key, group):
    return {"key": key, "label": LABEL.get(key, key.upper()), "short": SHORT.get(key, ""), "about": ABOUT.get(key, ""), "group": group}


def pdf_pages(path):
    try:
        out = subprocess.run(["pdfinfo", path], capture_output=True, text=True, timeout=20).stdout
        m = re.search(r"^Pages:\s+(\d+)", out, re.M)
        return int(m.group(1)) if m else 0
    except (OSError, subprocess.TimeoutExpired):
        return 0


def what(path):
    if os.path.isdir(path):
        return {"error": "That's a folder: pick a file in it."}
    ext = SAME.get(ext_of(path), ext_of(path))
    info = {"kind": "file", "bytes": os.path.getsize(path), "ext": ext}
    if ext == "nt":
        try:
            with zipfile.ZipFile(path) as z:
                blocks = json.loads(z.read("note.json").decode("utf-8")).get("blocks", [])
            info.update(kind="note", memos=sum(b.get("type") == "voice" for b in blocks),
                        pictures=sum(b.get("type") == "picture" for b in blocks))
        except (zipfile.BadZipFile, KeyError, ValueError):
            info["error"] = "This isn't a note made by Notes."
    elif ext == "svg":
        info.update(kind="drawing")
    elif ext == "pdf":
        info.update(kind="document", pages=pdf_pages(path))
    elif ext in PICTURE:
        try:
            from PIL import Image
            with Image.open(path) as im:
                info.update(kind="picture", w=im.width, h=im.height,
                            frames=getattr(im, "n_frames", 1), alpha=im.mode in ("RGBA", "LA", "PA") or "transparency" in im.info)
        except Exception:
            pass
    if info["kind"] == "file" and (ext in compress.VIDEO or ext in AUDIO or ext in PICTURE):
        p = ffprobe(path)
        streams = p.get("streams", [])
        v = next((s for s in streams if s.get("codec_type") == "video" and not s.get("disposition", {}).get("attached_pic")), None)
        a = next((s for s in streams if s.get("codec_type") == "audio"), None)
        seconds = float(p.get("format", {}).get("duration") or 0)
        if v and seconds > 0 and ext not in AUDIO:
            info.update(kind="video", seconds=seconds, w=v.get("width", 0), h=v.get("height", 0),
                        vcodec=v.get("codec_name"), acodec=a.get("codec_name") if a else None)
        elif a and seconds > 0:
            info.update(kind="audio", seconds=seconds, acodec=a.get("codec_name"))
    info["targets"] = targets(info)
    if not info["targets"] and not info.get("error"):
        info["error"] = "This kind of file can't be converted here yet."
    return info


def targets(info):
    kind, ext = info["kind"], info["ext"]
    pics = ["png", "jpg", "webp", "avif", "gif", "bmp", "tiff", "ico", "pdf", "svg"]
    sounds = ["mp3", "m4a", "ogg", "opus", "wav", "flac"]
    out = []
    if kind == "picture":
        out = [target(k, "Pictures") for k in pics if k != ext]
        if info.get("frames", 1) > 1:
            out = [target(k, "Video") for k in ("mp4", "webm")] + out
    elif kind == "drawing":
        out = [target(k, "Pictures") for k in pics if k != "svg"]
    elif kind == "document":
        many = info.get("pages", 1) > 1
        out = [target("zip_png" if many else "png", "Pictures"), target("zip_jpg" if many else "jpg", "Pictures"),
               target("webp", "Pictures"), target("svg", "Drawing")]
        if many:
            out[2]["about"] = "The first page, as WebP"
            out[3]["about"] = "The first page, as shapes that stay sharp"
    elif kind == "video":
        out = [target(k, "Video") for k in ("mp4", "mkv", "webm", "mov") if k != ext] + [target("gif_anim", "Video")]
        out += [target(k, "Sound only") for k in sounds]
    elif kind == "audio":
        out = [target(k, "Sound") for k in sounds if k != ext]
    elif kind == "note":
        out = [target(k, "Words") for k in ("txt", "md", "html")]
    return out


def result_ext(key):
    return {"gif_anim": "gif", "zip_png": "zip", "zip_jpg": "zip"}.get(key, key)


def out_path(path, key):
    os.makedirs(CACHE, exist_ok=True)
    stem = os.path.splitext(os.path.basename(path))[0]
    return os.path.join(CACHE, f"{stem}.{result_ext(key)}")


# ---------------------------------------------------------------- pictures

def flat(im, back=(255, 255, 255)):
    """No see-through parts: laid on white."""
    from PIL import Image
    if im.mode in ("RGBA", "LA", "PA", "P"):
        im = im.convert("RGBA")
        base = Image.new("RGB", im.size, back)
        base.paste(im, mask=im.getchannel("A"))
        return base
    return im.convert("RGB")


def save_picture(im, key, out, animated=False, lossless=False):
    from PIL import Image
    if key == "jpg":
        flat(im).save(out, "JPEG", quality=92, optimize=True, progressive=True)
    elif key == "png":
        (im if im.mode in ("RGB", "RGBA", "L", "LA", "P", "I;16") else im.convert("RGBA")).save(out, "PNG", compress_level=6)
    elif key == "webp":
        im = im if im.mode in ("RGB", "RGBA") else im.convert("RGBA")
        im.save(out, "WEBP", lossless=lossless, quality=90 if not lossless else 80, method=4)
    elif key == "avif":
        im = im if im.mode in ("RGB", "RGBA") else im.convert("RGBA")
        im.save(out, "AVIF", quality=80)
    elif key == "gif":
        im.convert("RGBA").save(out, "GIF") if im.mode != "P" else im.save(out, "GIF")
    elif key == "bmp":
        flat(im).save(out, "BMP")
    elif key == "tiff":
        (im if im.mode in ("RGB", "RGBA", "L") else im.convert("RGBA")).save(out, "TIFF", compression="tiff_lzw")
    elif key == "ico":
        im = im.convert("RGBA")
        side = max(im.size)
        square = Image.new("RGBA", (side, side), (0, 0, 0, 0))
        square.paste(im, ((side - im.width) // 2, (side - im.height) // 2))
        sizes = [(s, s) for s in (16, 24, 32, 48, 64, 128, 256) if s <= max(16, side)]
        square.resize((min(256, side),) * 2, Image.LANCZOS).save(out, "ICO", sizes=sizes)
    elif key == "pdf":
        flat(im).save(out, "PDF", resolution=150)
    else:
        raise ValueError(f"{key} isn't a picture format")


def frames_of(path):
    from PIL import Image, ImageSequence
    with Image.open(path) as im:
        for f in ImageSequence.Iterator(im):
            yield f.convert("RGBA"), f.info.get("duration", im.info.get("duration", 100)) or 100


def run_picture(path, info, key, out):
    from PIL import Image
    say(progress=0.1)
    lossless = info["ext"] in ("png", "bmp", "gif", "tiff", "ico", "qoi", "tga", "ppm", "pcx")
    if key == "svg":
        with Image.open(path) as im:
            im.load()
            trace(im, out)
        return
    if info.get("frames", 1) > 1 and key in ("gif", "webp"):
        frames = list(frames_of(path))
        first, rest = frames[0][0], [f for f, _ in frames[1:]]
        kwargs = dict(save_all=True, append_images=rest, duration=[d for _, d in frames], loop=0)
        if key == "gif":
            first.save(out, "GIF", disposal=2, **kwargs)
        else:
            first.save(out, "WEBP", lossless=lossless, quality=90, **kwargs)
        return
    if info.get("frames", 1) > 1 and key in ("mp4", "webm"):
        moving_to_video(path, info, key, out)
        return
    with Image.open(path) as im:
        im.load()
        save_picture(im, key, out, lossless=lossless)


def moving_to_video(path, info, key, out):
    """An animated GIF or WebP into a video: its frames handed to ffmpeg one by one."""
    frames = list(frames_of(path))
    w, h = frames[0][0].size
    w2, h2 = w - w % 2, h - h % 2
    fps = max(1, min(60, round(1000 / (sum(d for _, d in frames) / len(frames)))))
    part = out + ".part." + key
    codec = ["-c:v", "libx264", "-crf", "20", "-preset", "medium", "-pix_fmt", "yuv420p", "-movflags", "+faststart"] if key == "mp4" \
        else ["-c:v", "libvpx-vp9", "-crf", "32", "-b:v", "0", "-row-mt", "1", "-deadline", "good", "-cpu-used", "4"]
    child = compress.child = subprocess.Popen(["ffmpeg", "-v", "error", "-y", "-f", "rawvideo", "-pix_fmt", "rgb24", "-s", f"{w}x{h}",
                              "-r", str(fps), "-i", "-", "-vf", f"crop={w2}:{h2}:0:0"] + codec + [part],
                             stdin=subprocess.PIPE, stderr=subprocess.PIPE, preexec_fn=compress.with_us)
    try:
        for i, (f, _) in enumerate(frames):
            child.stdin.write(flat(f).tobytes())
            say(progress=min(0.99, (i + 1) / len(frames)))
        child.stdin.close()
        err = child.stderr.read().decode(errors="replace")
        if child.wait() != 0:
            raise RuntimeError(err.strip().splitlines()[-1] if err.strip() else "ffmpeg stopped")
        os.replace(part, out)
    finally:
        if os.path.exists(part):
            os.remove(part)


# ---------------------------------------------------------------- tracing a picture into shapes

def trace(im, out):
    """Pictures into SVG shapes: the colours are cut down to a few (logos keep theirs, photos get 16),
    each colour's areas are outlined, the outlines straightened where they run straight and rounded
    where they curve, and stacked biggest first."""
    import numpy as np
    from PIL import Image, ImageFilter
    W, H = im.size
    rgba = im.convert("RGBA")
    scale = min(1.0, 1200 / max(W, H))
    small = rgba.resize((max(1, round(W * scale)), max(1, round(H * scale))), Image.LANCZOS) if scale < 1 else rgba
    k = 1 / scale
    w, h = small.size
    alpha = np.asarray(small.getchannel("A"))
    seen = alpha >= 128
    # How many colours: those that cover a fair part of what can be seen, between 2 and 16
    # (worked out from the visible pixels alone: see-through ones would count as black)
    px = np.asarray(small.convert("RGB"))
    shown = px[seen] if seen.any() else px.reshape(-1, 3)
    strip = Image.fromarray(np.ascontiguousarray(shown.reshape(1, -1, 3)), "RGB")
    rough = strip.quantize(64, method=Image.Quantize.MEDIANCUT, dither=Image.Dither.NONE)
    counts = np.bincount(np.asarray(rough).ravel(), minlength=64)
    n = int(max(2, min(16, (counts > counts.sum() * 0.004).sum())))
    pal = strip.quantize(n, method=Image.Quantize.MEDIANCUT, dither=Image.Dither.NONE)
    palette = pal.getpalette()[: n * 3]
    labels = np.asarray(small.convert("RGB").quantize(palette=pal, dither=Image.Dither.NONE)).astype(np.uint8).copy()
    labels[~seen] = 255
    if max(w, h) >= 400:  # specks of a pixel or two go
        labels = np.asarray(Image.fromarray(labels, "L").filter(ImageFilter.ModeFilter(3)))
    say(progress=0.2)

    present = [int(v) for v in np.unique(labels) if v != 255]
    areas = {v: int((labels == v).sum()) for v in present}
    order = sorted(present, key=lambda v: -areas[v])
    see_through = (labels == 255).any()
    colour = {v: "#%02x%02x%02x" % tuple(palette[v * 3: v * 3 + 3]) for v in present}
    parts = [f'<svg xmlns="http://www.w3.org/2000/svg" width="{W}" height="{H}" viewBox="0 0 {W} {H}">']
    if order and not see_through:
        parts.append(f'<rect width="{W}" height="{H}" fill="{colour[order[0]]}"/>')
        order = order[1:]
    seam = round(k * 0.9, 2)
    for i, v in enumerate(order):
        d = outline(labels == v, k)
        if d:
            parts.append(f'<path fill="{colour[v]}" stroke="{colour[v]}" stroke-width="{seam}" stroke-linejoin="round" d="{d}"/>')
        say(progress=0.2 + 0.78 * (i + 1) / max(1, len(order)))
    parts.append("</svg>")
    with open(out, "w") as f:
        f.write("\n".join(parts))


def outline(mask, k):
    import numpy as np
    h, w = mask.shape
    m = np.zeros((h + 2, w + 2), bool)
    m[1:-1, 1:-1] = mask
    inner = m[1:-1, 1:-1]
    W1 = w + 1
    nxt = {}

    def add(ys, xs, dy0, dx0, dy1, dx1):
        a = (ys + dy0) * W1 + xs + dx0
        b = (ys + dy1) * W1 + xs + dx1
        for s, e in zip(a.tolist(), b.tolist()):
            nxt.setdefault(s, []).append(e)

    ys, xs = np.nonzero(inner & ~m[:-2, 1:-1]); add(ys, xs, 0, 0, 0, 1)      # top: going right
    ys, xs = np.nonzero(inner & ~m[1:-1, 2:]); add(ys, xs, 0, 1, 1, 1)       # right: going down
    ys, xs = np.nonzero(inner & ~m[2:, 1:-1]); add(ys, xs, 1, 1, 1, 0)       # bottom: going left
    ys, xs = np.nonzero(inner & ~m[1:-1, :-2]); add(ys, xs, 1, 0, 0, 0)      # left: going up
    paths = []
    for start in list(nxt):
        while nxt.get(start):
            loop = [start]
            at = nxt[start].pop()
            while at != start:
                loop.append(at)
                at = nxt[at].pop()
            pts = corners([(p % W1, p // W1) for p in loop])
            if len(pts) < 3 or abs(area(pts)) < 3:
                continue
            pts = simplify(pts, 0.75)
            if len(pts) >= 3:
                paths.append(smooth(pts, k))
    return " ".join(paths)


def corners(pts):
    out = []
    n = len(pts)
    for i in range(n):
        a, b, c = pts[i - 1], pts[i], pts[(i + 1) % n]
        if (b[0] - a[0]) * (c[1] - b[1]) != (b[1] - a[1]) * (c[0] - b[0]):
            out.append(b)
    return out


def area(pts):
    return sum(pts[i - 1][0] * pts[i][1] - pts[i][0] * pts[i - 1][1] for i in range(len(pts))) / 2


def simplify(pts, eps):
    """Douglas-Peucker on a closed outline (split at the point farthest from the first)."""
    def dp(seg):
        if len(seg) < 3:
            return seg
        (x0, y0), (x1, y1) = seg[0], seg[-1]
        dx, dy = x1 - x0, y1 - y0
        length = math.hypot(dx, dy) or 1e-9
        best, at = 0, 0
        for i in range(1, len(seg) - 1):
            d = abs(dy * seg[i][0] - dx * seg[i][1] + x1 * y0 - y1 * x0) / length
            if d > best:
                best, at = d, i
        if best <= eps:
            return [seg[0], seg[-1]]
        return dp(seg[: at + 1])[:-1] + dp(seg[at:])
    far = max(range(len(pts)), key=lambda i: (pts[i][0] - pts[0][0]) ** 2 + (pts[i][1] - pts[0][1]) ** 2)
    a = dp(pts[: far + 1])
    b = dp(pts[far:] + [pts[0]])
    return a[:-1] + b[:-1]


def smooth(pts, k):
    """Sharp turns stay corners; gentle ones become curves through the midpoints."""
    n = len(pts)
    f = lambda v: f"{v * k:.1f}".rstrip("0").rstrip(".")
    mid = lambda a, b: ((a[0] + b[0]) / 2, (a[1] + b[1]) / 2)
    start = mid(pts[-1], pts[0])
    d = [f"M{f(start[0])} {f(start[1])}"]
    for i in range(n):
        a, b, c = pts[i - 1], pts[i], pts[(i + 1) % n]
        u, v = (b[0] - a[0], b[1] - a[1]), (c[0] - b[0], c[1] - b[1])
        cos = (u[0] * v[0] + u[1] * v[1]) / ((math.hypot(*u) * math.hypot(*v)) or 1)
        m = mid(b, c)
        short = math.hypot(*u) < 4 and math.hypot(*v) < 4
        if cos < 0.45 and not short:
            d.append(f"L{f(b[0])} {f(b[1])}L{f(m[0])} {f(m[1])}")
        else:
            d.append(f"Q{f(b[0])} {f(b[1])} {f(m[0])} {f(m[1])}")
    d.append("Z")
    return "".join(d)


# ---------------------------------------------------------------- drawings and documents

def run_drawing(path, key, out):
    from PIL import Image
    say(progress=0.1)
    with tempfile.TemporaryDirectory() as tmp:
        png = os.path.join(tmp, "page.png")
        r = subprocess.run(["resvg", path, png], capture_output=True, text=True, timeout=120)
        if r.returncode != 0:
            raise RuntimeError((r.stderr.strip().splitlines() or ["The drawing couldn't be read."])[-1])
        with Image.open(png) as im:
            small = max(im.size) < 1024
        if small:  # icons are drawn bigger, so the picture is useful
            with Image.open(png) as im:
                zoom = max(1, math.ceil(1024 / max(im.size)))
            subprocess.run(["resvg", "-z", str(zoom), path, png], capture_output=True, timeout=120, check=True)
        say(progress=0.6)
        with Image.open(png) as im:
            im.load()
            save_picture(im, key, out, lossless=True)


def run_document(path, info, key, out):
    from PIL import Image
    pages = max(1, info.get("pages") or 1)
    if key == "svg":
        say(progress=0.2)
        r = subprocess.run(["pdftocairo", "-svg", "-f", "1", "-l", "1", path, out + ".part"], capture_output=True, text=True, timeout=300)
        if r.returncode != 0:
            raise RuntimeError((r.stderr.strip().splitlines() or ["The PDF couldn't be read."])[-1])
        os.replace(out + ".part", out)
        return
    many = key.startswith("zip_")
    fmt = key[4:] if many else key
    with tempfile.TemporaryDirectory() as tmp:
        last = pages if many else 1
        # A page each, several at once
        from concurrent.futures import ThreadPoolExecutor, as_completed

        def page(p):
            r = subprocess.run(["pdftoppm", "-r", "150", "-f", str(p), "-l", str(p), "-png", "-singlefile", path,
                                os.path.join(tmp, f"page-{p:03d}")], capture_output=True, text=True, timeout=300,
                               preexec_fn=compress.with_us)
            if r.returncode != 0:
                raise RuntimeError((r.stderr.strip().splitlines() or ["The PDF couldn't be read."])[-1])
        with ThreadPoolExecutor(max(1, min(8, (os.cpu_count() or 2) - 1))) as pool:
            for i, f in enumerate(as_completed([pool.submit(page, p) for p in range(1, last + 1)])):
                f.result()
                say(progress=min(0.95, (i + 1) / last * 0.9))
        if not many:
            with Image.open(os.path.join(tmp, "page-001.png")) as im:
                im.load()
                save_picture(im, fmt, out)
            return
        part = out + ".part"
        stem = os.path.splitext(os.path.basename(path))[0]
        with zipfile.ZipFile(part, "w", zipfile.ZIP_STORED) as z:
            for p in range(1, pages + 1):
                src = os.path.join(tmp, f"page-{p:03d}.png")
                name = f"{stem} - page {p:0{len(str(pages))}d}.{fmt}"
                if fmt == "png":
                    z.write(src, name)
                else:
                    buf = io.BytesIO()
                    with Image.open(src) as im:
                        save_picture(im, fmt, buf)
                    z.writestr(name, buf.getvalue())
        os.replace(part, out)


# ---------------------------------------------------------------- video and sound

# Which streams each container takes as they are
FITS = {
    "mp4": ({"h264", "hevc", "av1"}, {"aac", "mp3", "opus", "ac3", "eac3", "alac", "flac"}),
    "mov": ({"h264", "hevc", "prores", "mjpeg"}, {"aac", "mp3", "alac", "pcm_s16le", "pcm_s24le"}),
    "webm": ({"vp8", "vp9", "av1"}, {"opus", "vorbis"}),
    "mkv": (None, None),  # everything
}
SOUND = {
    "mp3": ("mp3", ["-c:a", "libmp3lame", "-q:a", "2"]),
    "m4a": ("aac", ["-c:a", "aac", "-b:a", "192k"]),
    "ogg": ("vorbis", ["-c:a", "libvorbis", "-q:a", "6"]),
    "opus": ("opus", ["-c:a", "libopus", "-b:a", "160k"]),
    "wav": ("pcm_s16le", ["-c:a", "pcm_s16le"]),
    "flac": ("flac", ["-c:a", "flac"]),
}


def run_video(path, info, key, out):
    seconds = info["seconds"]
    if key == "gif_anim":
        w = min(640, info.get("w") or 640)
        compress.run_ffmpeg(["-i", path, "-an", "-sn", "-vf",
                             f"fps=15,scale={w}:-1:flags=lanczos,split[a][b];[a]palettegen=stats_mode=diff[p];[b][p]paletteuse=dither=bayer:bayer_scale=4",
                             "-loop", "0"], seconds, out)
        return
    vfit, afit = FITS[key]
    vc, ac = info.get("vcodec"), info.get("acodec")
    if key == "mkv":
        compress.run_ffmpeg(["-i", path, "-map", "0", "-c", "copy", "-dn"], seconds, out)
        return
    if vfit and vc in vfit:
        v = ["-c:v", "copy"]
    elif key == "webm":
        v = ["-c:v", "libvpx-vp9", "-crf", "32", "-b:v", "0", "-row-mt", "1", "-deadline", "good", "-cpu-used", "4"]
    else:
        v = ["-c:v", "libx264", "-crf", "20", "-preset", "medium", "-pix_fmt", "yuv420p"]
    if not ac:
        a = []
    elif ac in afit:
        a = ["-c:a", "copy"]
    elif key == "webm":
        a = ["-c:a", "libopus", "-b:a", "128k"]
    else:
        a = ["-c:a", "aac", "-b:a", "192k"]
    tail = ["-movflags", "+faststart"] if key in ("mp4", "mov") else []
    compress.run_ffmpeg(["-i", path, "-map", "0:v:0", "-map", "0:a:0?", "-sn", "-dn"] + v + a + tail, seconds, out)


def run_sound(path, info, key, out):
    codec, enc = SOUND[key]
    a = ["-c:a", "copy"] if info.get("acodec") == codec and codec not in ("pcm_s16le",) else enc
    compress.run_ffmpeg(["-i", path, "-map", "0:a:0", "-vn", "-sn", "-dn"] + a, info["seconds"], out)


def tidy():
    os.makedirs(CACHE, exist_ok=True)
    for n in os.listdir(CACHE):
        p = os.path.join(CACHE, n)
        try:
            if time.time() - os.path.getmtime(p) > 2 * 86400 or ".part" in n:
                if os.path.isdir(p) and not os.path.islink(p):
                    shutil.rmtree(p)  # a note's pictures, from an earlier run
                else:
                    os.remove(p)
        except OSError:
            pass


# ---------------------------------------------------------------- notes

def run_note(path, key, out):
    """A note as words; returns the folders made beside it (pictures, memos without words)."""
    import notes
    side = os.path.join(os.path.dirname(out), os.path.splitext(os.path.basename(out))[0] + " files")
    if os.path.isdir(side):
        shutil.rmtree(side)
    folder = tempfile.mkdtemp(prefix="awl-note-")
    try:
        blocks = notes.open_note(path, folder)
        return notes.export(blocks, folder, out, lambda v: say(progress=round(v, 3)))
    finally:
        shutil.rmtree(folder, ignore_errors=True)


def main():
    signal.signal(signal.SIGTERM, compress.stop)
    signal.signal(signal.SIGINT, compress.stop)
    if len(sys.argv) < 3:
        print(__doc__)
        return 2
    cmd, path = sys.argv[1], os.path.abspath(os.path.expanduser(sys.argv[2]))
    if not os.path.exists(path):
        say(error="That file isn't there any more.")
        return 1
    info = what(path)
    if cmd == "probe":
        say(**info, name=os.path.basename(path.rstrip("/")))
        return 0
    if cmd == "run" and len(sys.argv) > 3:
        key = sys.argv[3]
        if info.get("error") or key not in [t["key"] for t in info["targets"]]:
            say(error=info.get("error") or "It can't become that.")
            return 1
        tidy()
        out = out_path(path, key)
        started = time.monotonic()
        extra = []
        try:
            if info["kind"] == "note":
                extra = run_note(path, key, out)
            elif info["kind"] == "picture":
                run_picture(path, info, key, out)
            elif info["kind"] == "drawing":
                run_drawing(path, key, out)
            elif info["kind"] == "document":
                run_document(path, info, key, out)
            elif info["kind"] == "video" and key in SOUND:
                run_sound(path, info, key, out)
            elif info["kind"] == "video":
                run_video(path, info, key, out)
            else:
                run_sound(path, info, key, out)
        except (OSError, RuntimeError, ValueError, subprocess.SubprocessError) as e:
            for leftover in (out, out + ".part"):
                if os.path.exists(leftover) and leftover.endswith(".part"):
                    os.remove(leftover)
            say(error=str(e) or "It couldn't be converted.")
            return 1
        except Exception as e:  # a picture library that can't write this one
            say(error=f"It couldn't be converted: {e}")
            return 1
        say(done=out, bytes=os.path.getsize(out), seconds=round(time.monotonic() - started, 1), extra=extra)
        return 0
    print(__doc__)
    return 2


if __name__ == "__main__":
    sys.exit(main())
