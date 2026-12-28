#!/usr/bin/env python3
"""Helper for the wallpaper picker. Prints one JSON line per result.

  prepare PATH...   make the pictures the picker shows for these wallpapers
  pick              ask for a file, then prepare it
  engine LINK       find a Wallpaper Engine wallpaper on this computer, then prepare it
  frames PATH       how many frames a video or animated picture has
  frame PATH N      a screen-sized picture of its frame N (counted from 0), for behind the glass
"""
import ctypes
import glob
import hashlib
import json
import os
import re
import struct
import subprocess
import sys
import urllib.parse
import urllib.request

CACHE = os.path.join(os.environ.get("XDG_CACHE_HOME") or os.path.expanduser("~/.cache"), "awl", "wallpapers")
VIDEO = {".mp4", ".webm", ".mkv", ".mov", ".avi", ".m4v"}
IMAGE = {".png", ".jpg", ".jpeg", ".webp", ".bmp", ".avif", ".jxl", ".tif", ".tiff", ".svg"}
ENGINE = "431960"  # Wallpaper Engine's number on Steam


class Problem(Exception):
    pass


def say(result):
    print(json.dumps(result, ensure_ascii=False), flush=True)


def tidy(path):
    return re.sub(r"[_\-]+", " ", os.path.splitext(os.path.basename(path))[0]).strip() or "Wallpaper"


def inside(folder, name):
    """A file named by a downloaded wallpaper, as long as it really is part of it."""
    path = os.path.realpath(os.path.join(folder, name or ""))
    return path if name and path.startswith(os.path.realpath(folder) + os.sep) and os.path.isfile(path) else None


def pictures(source, stamp):
    """A small picture for the carousel and a screen-sized one for behind the glass."""
    os.makedirs(CACHE, exist_ok=True)
    key = hashlib.sha1(("%s %s" % (source, stamp)).encode()).hexdigest()[:16]
    thumb, still = (os.path.join(CACHE, key + end) for end in ("-thumb.jpg", "-still.jpg"))
    if not (os.path.exists(thumb) and os.path.exists(still)):
        fit = "scale='min(%d,iw)':-2:flags=area,format=yuvj420p"
        done = subprocess.run(
            ["ffmpeg", "-v", "error", "-y", "-i", "file:" + source, "-filter_complex",
             "[0:v]split[a][b];[a]%s[s];[b]%s[l]" % (fit % 560, fit % 1920),
             "-map", "[s]", "-frames:v", "1", "-q:v", "3", "-update", "1", thumb,
             "-map", "[l]", "-frames:v", "1", "-q:v", "3", "-update", "1", still],
            stdin=subprocess.DEVNULL, capture_output=True, timeout=60)
        if done.returncode or not os.path.exists(thumb):
            raise Problem("That file can't be opened as a picture or video.")
    return {"thumb": thumb, "still": still}


def prepare(path):
    if os.path.isdir(path):
        return project(path)
    if not os.path.isfile(path):
        raise Problem("The file is gone.")
    end = os.path.splitext(path)[1].lower()
    kind = "animated" if end == ".gif" else "video" if end in VIDEO else "image" if end in IMAGE else None
    if not kind:
        raise Problem("Choose a picture, GIF or video.")
    return {"name": tidy(path), "path": path, "kind": kind, **pictures(path, os.stat(path).st_mtime_ns)}


def project(folder):
    """A downloaded Wallpaper Engine wallpaper."""
    try:
        with open(os.path.join(folder, "project.json"), encoding="utf-8-sig") as f:
            about = json.load(f)
    except (OSError, ValueError):
        raise Problem("That wallpaper's download looks incomplete.")
    name, kind = about.get("title") or "Wallpaper", str(about.get("type", "")).lower()
    if kind == "video":
        path = inside(folder, about.get("file"))
        if not path:
            raise Problem("That wallpaper's download looks incomplete.")
        return {**prepare(path), "name": name}
    if kind not in ("scene", "web"):
        raise Problem("“%s” is a Windows program, which can't be a wallpaper here." % name)
    preview = inside(folder, about.get("preview"))
    if not preview:
        raise Problem("That wallpaper's download looks incomplete.")
    film = pixel_film(folder) if kind == "scene" else None
    if film:  # plays as an ordinary video
        return {"name": name, "path": folder, "kind": kind, "film": film, **pictures(film, os.stat(film).st_mtime_ns)}
    return {"name": name, "path": folder, "kind": kind, **pictures(preview, os.stat(preview).st_mtime_ns)}


class Reader:
    """Little-endian numbers and texts from bytes, refusing to run past the end."""

    def __init__(self, data):
        self.data, self.at = data, 0

    def take(self, count):
        if count < 0 or self.at + count > len(self.data):
            raise ValueError("cut short")
        self.at += count
        return self.data[self.at - count:self.at]

    def ints(self, count):
        return struct.unpack("<%di" % count, self.take(4 * count))

    def mark(self):
        end = self.data.index(b"\0", self.at)
        return self.take(end - self.at + 1)[:-1]


def unpack(path, wanted):
    """The files inside a scene package whose name passes `wanted`."""
    with open(path, "rb") as f:
        pack = Reader(f.read())
    pack.take(pack.ints(1)[0])
    entries = []
    for _ in range(pack.ints(1)[0]):
        name = pack.take(pack.ints(1)[0]).decode(errors="replace")
        entries.append((name, *pack.ints(2)))
    base = pack.at
    return {n: pack.data[base + o:base + o + s] for n, o, s in entries if wanted(n)}


def pixel_film(folder):
    """Pixel art scenes are small animations whose makers ask for hard edges, but the player for
    scenes smooths them over the whole screen. Those that are nothing but one such animation become
    a video here, enlarged in whole steps so every pixel stays a sharp square."""
    package = os.path.join(folder, "gifscene.pkg")
    try:
        stat = os.stat(package)
        film = os.path.join(CACHE, hashlib.sha1(("%s %s film2" % (package, stat.st_mtime_ns)).encode()).hexdigest()[:16] + "-film.mp4")
        if os.path.exists(film):
            return film
        files = unpack(package, lambda n: n.endswith((".tex", "scene.json")))
        scene = json.loads(next(v for n, v in files.items() if n.endswith("scene.json")))
        textures = [v for n, v in files.items() if n.endswith(".tex")]
        if len(scene["objects"]) != 1 or scene["objects"][0].get("effects") or len(textures) != 1:
            return None
        tex = Reader(textures[0])
        tex.mark(), tex.mark()
        form, flags, _, _, wide, high, _ = tex.ints(7)
        if form != 0 or not flags & 1 or not 0 < wide < 1300 or not 0 < high < 1300:  # plain colors, hard edges, small
            return None
        version, sheets = tex.mark(), []
        count = tex.ints(1)[0]
        if version >= b"TEXB0003" and tex.ints(1)[0] != -1:  # stored as JPEG or the like
            return None
        if version >= b"TEXB0004":
            tex.ints(1)
        for _ in range(count):
            for level in range(tex.ints(1)[0]):
                across, down = tex.ints(2)
                packed, size = tex.ints(2) if version >= b"TEXB0002" else (0, 0)
                data = tex.take(tex.ints(1)[0])
                if level:
                    continue
                if packed:
                    if not 0 < size <= 1 << 28:
                        return None
                    room = ctypes.create_string_buffer(size)
                    if ctypes.CDLL("liblz4.so.1").LZ4_decompress_safe(data, room, len(data), size) != size:
                        return None
                    data = room.raw
                if len(data) != across * down * 4:
                    return None
                sheets.append((across, data))
        version, frames = tex.mark(), []
        total = tex.ints(1)[0]
        if version >= b"TEXS0003":
            tex.ints(2)
        for _ in range(total):
            sheet = tex.ints(1)[0]
            numbers = struct.unpack("<f6f" if version >= b"TEXS0002" else "<f6i", tex.take(28))
            frames.append((sheets[sheet], numbers[0], int(numbers[1]), int(numbers[2])))
        if not frames:
            return None
        step = max(0.02, min(f[1] for f in frames))
        times = max(2, -(-1920 // wide))
        os.makedirs(CACHE, exist_ok=True)
        work = film + ".part.mp4"
        make = subprocess.Popen(
            ["ffmpeg", "-v", "error", "-y", "-f", "rawvideo", "-pix_fmt", "rgba", "-s", "%dx%d" % (wide, high), "-r", "%.4f" % (1 / step), "-i", "-",
             "-vf", "scale=iw*%d:ih*%d:flags=neighbor:out_color_matrix=bt709:out_range=tv,crop=trunc(iw/2)*2:trunc(ih/2)*2,format=yuv420p" % (times, times),
             "-c:v", "libx264", "-preset", "fast", "-crf", "14", "-colorspace", "bt709", "-color_primaries", "bt709", "-color_trc", "bt709", "-color_range", "tv", "-movflags", "+faststart", work],
            stdin=subprocess.PIPE, stderr=subprocess.DEVNULL)
        played = 0
        while played < 15:  # long enough that starting over is rare
            for (across, data), shown, x, y in frames:
                rows = [data[((y + r) * across + x) * 4:((y + r) * across + x + wide) * 4] for r in range(high)]
                for _ in range(max(1, round(shown / step))):
                    make.stdin.write(b"".join(rows))
                    played += step
        make.stdin.close()
        if make.wait(120):
            return None
        os.replace(work, film)
        return film
    except (OSError, ValueError, KeyError, IndexError, StopIteration, struct.error, subprocess.SubprocessError):
        return None


def steam_folders():
    home = os.path.expanduser("~")
    roots = [home + "/.steam/steam", home + "/.local/share/Steam",
             home + "/.var/app/com.valvesoftware.Steam/.local/share/Steam"]
    for root in list(roots):  # games kept on other drives
        try:
            with open(root + "/steamapps/libraryfolders.vdf", errors="replace") as f:
                roots += re.findall(r'"path"\s+"([^"]+)"', f.read())
        except OSError:
            pass
    for drive in glob.glob("/run/media/*/*") + glob.glob("/mnt/*") + glob.glob("/media/*/*"):  # Windows
        roots += [drive + "/Program Files (x86)/Steam", drive + "/SteamLibrary", drive + "/Steam"]
    return list(dict.fromkeys(r for r in roots if os.path.isdir(r + "/steamapps")))


def title_on_steam(number):
    data = urllib.parse.urlencode({"itemcount": 1, "publishedfileids[0]": number}).encode()
    url = "https://api.steampowered.com/ISteamRemoteStorage/GetPublishedFileDetails/v1/"
    try:
        with urllib.request.urlopen(url, data, timeout=8) as answer:
            item = json.load(answer)["response"]["publishedfiledetails"][0]
    except (OSError, ValueError, KeyError, IndexError):
        return None
    if item.get("result") != 1:
        raise Problem("Steam doesn't know that wallpaper. Check the link.")
    if str(item.get("consumer_app_id")) != ENGINE:
        raise Problem("That link isn't a Wallpaper Engine wallpaper.")
    return item.get("title")


def engine(link):
    found = re.search(r"(?:[?&]id=|CommunityFilePage/|^)(\d{6,})", link.strip())
    if not found:
        raise Problem("Paste a link like steamcommunity.com/sharedfiles/filedetails/?id=…")
    number, folders = found.group(1), steam_folders()
    for folder in folders:
        place = "%s/steamapps/workshop/content/%s/%s" % (folder, ENGINE, number)
        if os.path.isdir(place):
            return project(place)
    title = title_on_steam(number)
    name = "“%s”" % title if title else "That wallpaper"
    if folders:
        raise Problem(name + " isn't downloaded yet. Subscribe to it in Steam, then add it again.")
    raise Problem(name + " has to be downloaded by Steam first, and Steam isn't installed here.")


def pick():
    """A file window. Returns None when it is cancelled."""
    import gi
    try:
        gi.require_version("Gtk", "3.0")
        from gi.repository import GdkPixbuf, GLib, Gtk
    except (ValueError, ImportError):
        raise Problem("The file window needs GTK 3, which isn't installed.")
    GLib.set_prgname("awl-files")
    if not Gtk.init_check(None)[0]:
        raise Problem("The file window could not be opened.")
    Gtk.Settings.get_default().set_property("gtk-application-prefer-dark-theme", True)
    window = Gtk.FileChooserDialog(title="Choose a wallpaper", action=Gtk.FileChooserAction.OPEN)
    window.add_buttons("Cancel", Gtk.ResponseType.CANCEL, "Choose", Gtk.ResponseType.ACCEPT)
    window.set_default_response(Gtk.ResponseType.ACCEPT)
    window.set_default_size(960, 620)
    for name, ends in (("Pictures and videos", sorted(IMAGE | VIDEO | {".gif"})), ("Everything", [""])):
        kind = Gtk.FileFilter()
        kind.set_name(name)
        for end in ends:
            kind.add_pattern("*" + end)
            kind.add_pattern("*" + end.upper())
        window.add_filter(kind)
    home = GLib.get_user_special_dir(GLib.UserDirectory.DIRECTORY_PICTURES)
    if home and os.path.isdir(home):
        window.set_current_folder(home)
    preview = Gtk.Image()
    window.set_preview_widget(preview)

    def show(_window):
        path = window.get_preview_filename()
        try:
            preview.set_from_pixbuf(GdkPixbuf.Pixbuf.new_from_file_at_size(path, 260, 260) if path else None)
            window.set_preview_widget_active(bool(path))
        except GLib.Error:  # a folder or a video
            window.set_preview_widget_active(False)

    window.connect("update-preview", show)
    path = window.get_filename() if window.run() == Gtk.ResponseType.ACCEPT else None
    window.destroy()
    while Gtk.events_pending():
        Gtk.main_iteration()
    return path


def frames(path):
    """Counts them for real: a frame rate times a length is only a guess for animated pictures."""
    done = subprocess.run(
        ["ffprobe", "-v", "error", "-select_streams", "v:0", "-count_packets", "-show_entries",
         "stream=nb_read_packets,avg_frame_rate", "-of", "json", "file:" + path],
        stdin=subprocess.DEVNULL, capture_output=True, timeout=60)
    stream = (json.loads(done.stdout or "{}").get("streams") or [{}])[0]
    count = int(stream.get("nb_read_packets") or 0)
    top, _, bottom = (stream.get("avg_frame_rate") or "0/1").partition("/")
    rate = float(top) / float(bottom or 1) if float(bottom or 1) else 0
    if count < 1:
        raise Problem("Its frames can't be counted.")
    return {"path": path, "frames": count, "rate": rate or 30}


def frame(path, number):
    """Exactly frame NUMBER: decoded from the start, so it is right for animated pictures too.
    Only the newest is kept."""
    os.makedirs(CACHE, exist_ok=True)
    key = hashlib.sha1(("%s %s" % (path, os.stat(path).st_mtime_ns)).encode()).hexdigest()[:16]
    out = os.path.join(CACHE, "%s-frame-%d.jpg" % (key, number))
    if not os.path.exists(out):
        about = frames(path)
        # Jump to about two seconds before it, half a frame early so the jump can't overshoot
        start = max(0, number - int(2 * about["rate"])) if os.path.splitext(path)[1].lower() in VIDEO else 0
        seek = max(0.0, (start - 0.5) / about["rate"]) if start else 0
        skip = number - start
        done = subprocess.run(
            ["ffmpeg", "-v", "error", "-y", "-ss", "%.3f" % seek, "-i", "file:" + path, "-vf",
             "select=gte(n\\,%d),scale='min(1920,iw)':-2:flags=area,format=yuvj420p" % max(0, skip),
             "-frames:v", "1", "-q:v", "3", "-update", "1", out + ".part.jpg"],
            stdin=subprocess.DEVNULL, capture_output=True, timeout=60)
        if done.returncode or not os.path.exists(out + ".part.jpg"):
            raise Problem("That frame can't be made.")
        os.replace(out + ".part.jpg", out)
    for old in glob.glob(os.path.join(CACHE, key + "-frame-*.jpg")):
        if old != out:
            os.remove(old)
    return {"path": path, "number": number, "frame": out}


def main():
    job, rest = sys.argv[1], sys.argv[2:]
    if job in ("frames", "frame"):
        try:
            say(frames(rest[0]) if job == "frames" else frame(rest[0], int(rest[1])))
        except (Problem, OSError, ValueError, subprocess.SubprocessError) as problem:
            say({"path": rest[0], "error": str(problem) or "That frame can't be made."})
        return
    if job == "prepare":
        for path in rest:
            try:
                say({**prepare(path), "path": path})
            except (Problem, OSError, subprocess.SubprocessError) as problem:
                say({"path": path, "error": str(problem)})
        return
    try:
        path = pick() if job == "pick" else None
        if job == "engine":
            say(engine(rest[0]))
        elif path:
            say(prepare(path))
    except Problem as problem:
        say({"error": str(problem)})
    except (OSError, subprocess.SubprocessError):
        say({"error": "Something went wrong while adding that."})


main()
