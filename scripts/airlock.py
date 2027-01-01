#!/usr/bin/env python3
"""Airlock (Airlock.qml): opens a link in a mini OS that is thrown away afterwards, and says what came of it.

  airlock.py              opens Airlock, or brings the open one forward: one at a time
  airlock.py open LINK    the same, with the link filled in (it isn't opened until you say so)
  airlock.py check        what this computer needs for it, as json: {"missing": [packages], "problem": ""}
  airlock.py link LINK    what can be told from the link alone, as json
  airlock.py look LINK    opens it in the mini OS: a line of json for everything that happens, the last
                          one {"e": "result", ...} or {"e": "error", "text": ...}. Ended, all of it ends
  airlock.py forget       removes the picture of the last page

The mini OS is a virtual machine (QEMU, KVM) started from this computer's own kernel and /usr, both
read-only, with memory for everything else (airlock/guest): no image to download, nothing left after.
  - No files of yours: virtiofsd hands it /usr and a made-up /etc, and runs where nothing else exists.
  - No network: its one way out is a gatekeeper in here (Gate), which opens web connections to public
    addresses and nothing else, so it can't reach this computer or your home network. It also sees every
    server the page talks to. Sites see your own internet address: there is no tunnel yet.
  - QEMU itself runs where there are no files and no network either (bubblewrap).
What comes out of it is not to be trusted: sizes are capped, text is cleaned, and the picture comes as
plain pixels, which are made into a picture out here.
"""
import asyncio
import base64
import ipaddress
import json
import os
import re
import shutil
import signal
import socket
import struct
import subprocess
import sys
import tempfile
import time
import unicodedata
import zlib
from urllib.parse import unquote, urlsplit

HERE = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
QML = os.path.join(HERE, "Airlock.qml")
RUN = os.path.join(os.environ.get("XDG_RUNTIME_DIR") or "/tmp", "awl-airlock")
GUEST = os.environ.get("AWL_AIRLOCK_GUEST") or os.path.join(HERE, "airlock", "guest")  # the other one: for tests
NEEDS = {"qemu-system-x86_64": "qemu-system-x86", "virtiofsd": "virtiofsd", "bwrap": "bubblewrap", "socat": "socat", "file": "file"}
MEMORY = 1536       # MB, at most; it takes what it uses
LONGEST = 120       # seconds, all in all
MOST = 96 << 20     # bytes that may come out of it
TRAFFIC = 800 << 20  # bytes it may fetch


# ------------------------------------------------------------------ what a link says by itself

# Sites that are imitated most, and the addresses that are really theirs
REAL = {
    "google": "google.com gmail.com youtube.com goo.gl withgoogle.com google.dev", "youtube": "youtube.com youtu.be", "gmail": "gmail.com google.com",
    "microsoft": "microsoft.com microsoftonline.com live.com office.com windows.com", "outlook": "outlook.com live.com office.com",
    "office365": "office.com microsoft.com", "apple": "apple.com icloud.com apple.news apple.co", "icloud": "icloud.com apple.com",
    "amazon": "amazon.com amazonaws.com amazon.dev", "paypal": "paypal.com paypal.me", "facebook": "facebook.com fb.com", "instagram": "instagram.com",
    "whatsapp": "whatsapp.com whatsapp.net", "netflix": "netflix.com", "steampowered": "steampowered.com", "steamcommunity": "steamcommunity.com",
    "steam": "steampowered.com steamcommunity.com", "discord": "discord.com discord.gg discordapp.com discord.dev", "github": "github.com github.io githubusercontent.com github.dev",
    "spotify": "spotify.com", "twitter": "twitter.com x.com", "linkedin": "linkedin.com", "telegram": "telegram.org telegram.me", "dropbox": "dropbox.com",
    "adobe": "adobe.com", "ebay": "ebay.com", "roblox": "roblox.com", "epicgames": "epicgames.com", "minecraft": "minecraft.net", "mojang": "mojang.com",
    "modrinth": "modrinth.com", "curseforge": "curseforge.com", "binance": "binance.com", "coinbase": "coinbase.com", "metamask": "metamask.io",
    "dhl": "dhl.com dhl.de", "fedex": "fedex.com", "usps": "usps.com", "tiktok": "tiktok.com", "snapchat": "snapchat.com", "reddit": "reddit.com redd.it",
    "revolut": "revolut.com", "wellsfargo": "wellsfargo.com", "bankofamerica": "bankofamerica.com", "chase": "chase.com", "twitch": "twitch.tv", "claude": "claude.ai claude.com",
}
SHORT = set("bit.ly tinyurl.com t.co goo.gl is.gd v.gd ow.ly buff.ly cutt.ly rb.gy shorturl.at rebrand.ly t.ly tiny.cc s.id qr.ae".split())
ONCE = re.compile(r"(reset|verif|confirm|activat|magic|one.?time|otp|invit|unsubscrib|sign.?in|log.?in).*[=/][\w.~%+-]{16,}|[?&](token|code|otp|key|ticket)=[\w.~%+-]{12,}", re.I)
SAME = str.maketrans({"0": "o", "1": "l", "3": "e", "5": "s", "а": "a", "е": "e", "о": "o", "р": "p", "с": "c", "у": "y", "х": "x", "і": "i", "ѕ": "s", "ԁ": "d", "ɡ": "g", "ı": "i", "ӏ": "l"})


def clean(text, longest=300):
    """Text from a page, safe to show: one line, no invisible signs or ones that turn the writing around."""
    text = "".join(" " if c.isspace() else c for c in str(text) if c.isspace() or unicodedata.category(c)[0] != "C")
    text = " ".join(text.split())
    return text if len(text) <= longest else text[:longest - 1] + "…"


def own(host):
    """The part of an address someone had to register: login.bank.co.uk → bank.co.uk"""
    parts = host.split(".")
    two = len(parts) > 2 and len(parts[-1]) == 2 and parts[-2] in ("co", "com", "org", "net", "gov", "ac", "edu", "gob", "or", "ne")
    return ".".join(parts[-3:] if two else parts[-2:])


def readable(host):
    try:
        return ".".join(p.encode().decode("idna") if p.startswith("xn--") else p for p in host.split("."))
    except UnicodeError:
        return host


def one_apart(a, b):
    """One letter changed, missing, added, or two swapped."""
    if a == b or abs(len(a) - len(b)) > 1:
        return False
    i = 0
    while i < min(len(a), len(b)) and a[i] == b[i]:
        i += 1
    return a[i + 1:] == b[i + 1:] or a[i + 1:] == b[i:] or a[i:] == b[i + 1:] or (a[i:i + 2] == b[i:i + 2][::-1] and a[i + 2:] == b[i + 2:])


def poses(host):
    """Which well-known site the address could be taken for, if it isn't that site: (name, how) or None."""
    shown, mine = readable(host).lower(), own(readable(host).lower())
    owned = mine.split(".")[0]
    for brand, real in REAL.items():
        # its own addresses, and its name in another country (amazon.co.uk)
        if own(host) in real.split() or (owned == brand and re.fullmatch(r"(com?|org)?\.?[a-z]{2}", mine[len(brand) + 1:])):
            return None
    for brand in REAL:
        like = owned.translate(SAME).replace("rn", "m").replace("vv", "w")
        if like == brand and owned != brand:
            return brand, "looks the same but isn't"
    for brand in REAL:
        if brand in re.split(r"[.-]", shown.translate(SAME)):
            return brand, "has its name in it"
        if len(brand) > 5 and one_apart(owned, brand):
            return brand, "is one letter away from it"
    return None


def tidy(link):
    """The link as it will be opened, or (None, why not)."""
    link = "".join(c for c in link.strip() if unicodedata.category(c)[0] != "C")
    if not link:
        return None, "Paste a link first."
    if not re.match(r"[a-zA-Z][a-zA-Z0-9+.-]*:", link) or re.match(r"[\w.-]+:\d+(/|$)", link):
        link = "https://" + link
    try:
        u = urlsplit(link)
        host, _ = u.hostname, u.port
    except ValueError:
        return None, "That isn't a link Airlock can read."
    if u.scheme.lower() not in ("http", "https"):
        return None, f"Airlock opens web links. This one starts with “{clean(u.scheme, 20)}:”, which opens an app instead."
    if not host or " " in link or ("." not in host and ":" not in host):
        return None, "That isn't a whole web address."
    if len(link) > 1400:
        return None, "That link is too long for Airlock."
    return link, ""


def called(brand):
    return {"paypal": "PayPal", "youtube": "YouTube", "github": "GitHub", "icloud": "iCloud", "whatsapp": "WhatsApp", "linkedin": "LinkedIn", "tiktok": "TikTok", "ebay": "eBay",
            "dhl": "DHL", "usps": "USPS", "fedex": "FedEx", "metamask": "MetaMask", "office365": "Office", "epicgames": "Epic Games", "wellsfargo": "Wells Fargo", "curseforge": "CurseForge",
            "bankofamerica": "Bank of America", "steampowered": "Steam", "steamcommunity": "Steam"}.get(brand, brand.capitalize())


def small(kind):
    """A kind of file inside a sentence: "a script", "an Android app", "a PDF"."""
    words = kind if kind.split()[0] in ("PDF", "Android", "Windows", "Linux", "Mac", "Java", "Office") else kind.lower()
    return ("an " if words[0] in "aAO" else "a ") + words


def note(level, title, text=""):
    return {"level": level, "title": title, "text": text}


def address_notes(link):
    """Warnings from an address: 2 is bad, 1 is to be careful with, 0 is good to know."""
    u, notes = urlsplit(link), []
    host = (u.hostname or "").rstrip(".")
    try:
        host = host if ":" in host else host.encode("idna").decode()
    except UnicodeError:
        pass
    shown = clean(readable(host), 100)
    if u.username is not None:
        notes.append(note(2, "The address is written to fool you", f"Everything before the @ is for show. It really goes to {shown}."))
    try:
        ipaddress.ip_address(host)
        notes.append(note(1, "It's a bare number, not a name", "Real sites have a name. Addresses like this are common in scams."))
    except ValueError:
        like = poses(host)
        if like:
            notes.append(note(2 if like[1] == "looks the same but isn't" else 1, f"It could pass for {called(like[0])}", f"{shown} {like[1]}. It isn't one of {called(like[0])}'s own addresses."))
        if shown != host:
            notes.append(note(1, "The name uses letters from other alphabets", f"Written plainly, it's {clean(host, 100)}."))
        if own(host) in SHORT:
            notes.append(note(0, "It's a shortened link", "It hides where it goes until it's opened."))
    if u.scheme == "http":
        notes.append(note(0, "The connection isn't encrypted", "Anyone on the way can read or change what's sent."))
    return notes


def link_says(link):
    link, why = tidy(link)
    if not link:
        return {"problem": why}
    u = urlsplit(link)
    once = bool(ONCE.search(unquote(u.path + ("?" + u.query if u.query else ""))))
    return {"url": link, "host": clean(readable(u.hostname), 100), "once": once, "notes": address_notes(link)}


# ------------------------------------------------------------------ what a file is

KINDS = [  # mime, what it's called, whether it runs, its usual endings
    (r"application/vnd\.android\.package-archive", "Android app", True, "apk xapk apkm"),
    (r"application/(x-dosexec|vnd\.microsoft\.portable-executable|x-msdownload)", "Windows program", True, "exe dll scr com"),
    (r"application/(x-msi|x-ms-installer)", "Windows installer", True, "msi"),
    (r"application/x-(executable|pie-executable|sharedlib|elf)", "Linux program", True, "appimage run bin so elf"),
    (r"application/x-mach-binary", "Mac program", True, "dylib"),
    (r"application/(x-debian-package|vnd\.debian\.binary-package|x-rpm)", "Linux package", True, "deb rpm"),
    (r"application/(java-archive|x-java-archive)", "Java program", True, "jar"),
    (r"application/x-ms-shortcut", "Windows shortcut", True, "lnk"),
    (r"(text/x-(shellscript|python|perl|ruby|msdos-batch|script\.python)|application/(javascript|x-javascript)|text/javascript)", "Script", True, "sh py pl rb bat cmd js mjs ps1 vbs command"),
    (r"application/(x-iso9660-image|x-apple-diskimage)", "Disk image", True, "iso dmg img"),
    (r"application/(zip|x-7z-compressed|x-rar|vnd\.rar|gzip|x-tar|x-xz|x-bzip2|zstd|x-zstd)", "Archive", False, "zip 7z rar gz tgz tar xz bz2 zst mrpack"),
    (r"application/pdf", "PDF", False, "pdf"),
    (r"application/(msword|vnd\.ms-|vnd\.openxmlformats|vnd\.oasis|x-ole-storage|CDFV2)", "Office document", False, "doc docx docm xls xlsx xlsm ppt pptx pptm odt ods odp msg"),
    (r"image/", "Picture", False, "png jpg jpeg gif webp bmp svg avif heic ico tif tiff"),
    (r"video/", "Video", False, "mp4 mkv webm mov avi m4v"),
    (r"audio/", "Sound", False, "mp3 ogg opus flac wav m4a"),
    (r"text/", "Text", False, ""),
]
RUNS = {e for _, _, runs, ends in KINDS if runs for e in ends.split()} | {"desktop", "hta", "msix", "appx", "pkg", "reg", "jse", "wsf", "cpl", "flatpakref"}


def file_says(f):
    """A file the page gave: what it is, and what is wrong with it."""
    raw = str(f.get("name") or "file")
    name, mime = clean(raw, 120), clean(f.get("mime") or "", 80)
    notes, end = [], name.rsplit(".", 1)[-1].lower() if "." in name else ""
    kind, runs, ends = next(((k, r, e.split()) for m, k, r, e in KINDS if re.match(m, mime)), ("File", False, []))
    looked = not f.get("note")  # a file that was too big, or didn't come whole, is only what the site calls it
    if not looked and end in RUNS:
        kind, runs = next((k for _, k, r, e in KINDS if r and end in e.split()), "Program"), True
    runs = runs or end in RUNS
    claims = next((k for _, k, _, e in KINDS if end in e.split()), None)
    if any(unicodedata.bidirectional(c) in ("RLO", "LRO", "RLE", "RLI") for c in raw):
        notes.append(note(2, f"{name} hides its real name", "Signs in the name turn it around, so it looks like another kind of file."))
    if looked and claims and ends and claims != kind and not (claims == "Archive" and kind in ("Android app", "Java program")):
        notes.append(note(2 if runs else 1, f"{name} isn't what it says", f"Its name says it's {small(claims)}, but it's {small(kind)}."))
    elif runs and re.search(r"\.(pdf|docx?|xlsx?|jpe?g|png|mp4|txt|zip)\s*\.\w+$", name, re.I):
        notes.append(note(2, f"{name} is a program dressed up as a document", "The ending that counts is the last one."))
    elif runs:
        notes.append(note(1, f"It gives you something that runs: {name}", f"{kind}. Only open it if you trust who it's from."))
    if f.get("note") == "big":
        notes.append(note(0, f"{name} is too big to look into", "It was stopped, so only its name and size are known."))
    elif f.get("note"):
        notes.append(note(0, f"{name} didn't come whole", "The download stopped early."))
    try:
        size = max(0, int(f.get("size") or 0))
    except (TypeError, ValueError):
        size = 0
    sha = str(f.get("sha256") or "")
    return {"name": name, "kind": kind, "words": clean(f.get("words") or mime, 200), "size": size, "runs": runs,
            "sha256": sha if re.fullmatch(r"[0-9a-f]{64}", sha) else ""}, notes


def judge(link, got):
    """The report: everything that happened (`got`), turned into warnings and a verdict."""
    hops = [h for i, h in enumerate(got["hops"]) if i == 0 or h != got["hops"][i - 1]]
    hops = [h for h in hops if h.startswith(("http://", "https://"))]
    last = got["url"] if got["url"].startswith(("http://", "https://")) else (hops[-1] if hops else link)
    notes = address_notes(link)
    if got["files"] and not got["ok"]:
        last = hops[-1] if hops else link  # the link was the file itself
    first, end = own(urlsplit(link).hostname or ""), own(urlsplit(last).hostname or "")
    if end != first:
        notes = [n for n in notes if n["level"]]
        notes += [n for n in address_notes(last) if n not in notes]
        notes.append(note(0, f"It ends up at {clean(readable(urlsplit(last).hostname or ''), 100)}", "That's another site than the link names."))
    elif last.startswith("https://"):  # most sites answer http with https
        notes = [n for n in notes if n["title"] != "The connection isn't encrypted"]
    fakes = any(n["title"].startswith(("It could pass for", "The address is written")) for n in notes)
    asks = got["asks"]
    place = clean(readable(urlsplit(last).hostname or ""), 100)
    if asks.get("seed"):
        notes.append(note(2, "It asks for a recovery phrase", "Whoever has it has the whole wallet or account. No real site asks for it."))
    if asks.get("card"):
        notes.append(note(2 if fakes or last.startswith("http://") else 1, "It asks for card details", f"Only give them if you know and meant to pay {place}."))
    if asks.get("password"):
        bad = fakes or last.startswith("http://")
        notes.append(note(2 if bad else 1, "It asks for a password", f"Only sign in if {place} is the site you meant."))
    for where in asks.get("forms") or []:
        host = urlsplit(where).hostname if isinstance(where, str) and where.startswith("http") else None
        if host and own(host) != end and (asks.get("password") or asks.get("card")):
            notes.append(note(2, "What you type goes to another site", f"The page is {place}, but its form goes to {clean(readable(host), 100)}."))
            break
    files = []
    for f in got["files"]:
        one, more = file_says(f)
        files.append(one)
        notes += more
    if files and got["ok"]:
        notes.append(note(1, "It downloads by itself", "The file came without anyone pressing anything."))
    if got["cert"]:
        notes.append(note(2, "It can't prove it's the real site", "Its certificate isn't valid: " + clean(got["cert"], 160)))
    if got["home"]:
        notes.append(note(2, "It tried to reach into your home network", "It was stopped. Ordinary sites don't do that: " + ", ".join(got["home"][:4])))
    if got["apps"]:
        notes.append(note(1, "It tried to open an app", "With " + ", ".join(sorted({clean(a.split(":")[0], 20) + ":" for a in got["apps"]})[:5])))
    wants = {"Notifications": "send you notifications", "Geolocation": "know where you are", "MediaAudioCapture": "use your microphone",
             "MediaVideoCapture": "use your camera", "MediaAudioVideoCapture": "use your camera and microphone", "ClipboardReadWrite": "read your clipboard",
             "DesktopVideoCapture": "see your screen", "DesktopAudioVideoCapture": "see your screen"}
    for w in dict.fromkeys(got["wants"]):
        notes.append(note(1, "It wants to " + wants.get(w, "use something of yours (" + clean(w, 30) + ")"), "Asked right away, without you doing anything."))
    for s in got["says"][:2]:
        notes.append(note(1, "It pops up a message", "“" + clean(s, 200) + "”"))
    if got["windows"]:
        notes.append(note(1, "It tried to open more windows", ""))
    came = got["ok"] or bool(files)
    if got["late"] and not files:
        notes.append(note(1, "It never finished loading", "Airlock stopped waiting, so this is only how far it got. There may be more to it."))
    level = max([n["level"] for n in notes], default=0)
    notes.sort(key=lambda n: -n["level"])
    return {"e": "result", "came": came, "late": got["late"], "level": level, "notes": notes, "files": files, "title": clean(got["title"], 200),
            "url": clean(last, 2000), "hops": [clean(h, 600) for h in hops][:30], "hosts": got["hosts"][:200]}


# ------------------------------------------------------------------ the mini OS

def public(ip):
    a = ipaddress.ip_address(ip.split("%")[0])
    a = getattr(a, "ipv4_mapped", None) or getattr(a, "sixtofour", None) or a
    if a.version == 6 and a in ipaddress.ip_network("64:ff9b::/96"):  # an older address carried in a new one
        a = ipaddress.ip_address(int(a) & 0xffffffff)
    return a.is_global and not a.is_multicast


class Gate:
    """The only way out of the mini OS: SOCKS5 on a unix socket. The names are looked up in here, and the
    address that was checked is the one that is used."""
    def __init__(self, tell):
        self.tell, self.seen, self.home, self.bytes, self.open, self.tasks = tell, {}, [], 0, 0, set()

    def saw(self, host, ok):
        host = clean(readable(host), 100)
        if host not in self.seen and len(self.seen) < 400:
            self.seen[host] = ok
            self.tell({"e": "host", "host": host, "ok": ok})

    async def pipe(self, r, w):
        try:
            while self.bytes < TRAFFIC and (d := await r.read(65536)):
                self.bytes += len(d)
                w.write(d)
                await w.drain()
        except OSError:
            pass
        finally:
            w.close()

    async def serve(self, r, w):
        async def no():
            w.write(b"\5\2\0\1" + bytes(6))
            await w.drain()
            w.close()
        self.open += 1
        self.tasks.add(asyncio.current_task())
        try:
            if self.open > 200:
                return w.close()
            await r.readexactly((await r.readexactly(2))[1])
            w.write(b"\5\0")
            _, command, _, kind = await r.readexactly(4)
            if kind == 3:
                host = (await r.readexactly((await r.readexactly(1))[0])).decode("ascii")
            elif kind in (1, 4):
                host = socket.inet_ntop(socket.AF_INET if kind == 1 else socket.AF_INET6, await r.readexactly(4 if kind == 1 else 16))
            else:
                return w.close()
            port = int.from_bytes(await r.readexactly(2), "big")
            if command != 1:
                return await no()
            try:
                ips = list(dict.fromkeys(f[4][0] for f in await asyncio.get_running_loop().getaddrinfo(host, port, type=socket.SOCK_STREAM)))
            except (OSError, UnicodeError):
                self.saw(host, False)
                return await no()
            if not ips or not all(public(i) for i in ips):
                name = clean(host, 100)
                if name not in self.home and len(self.home) < 20:
                    self.home.append(name)
                return await no()
            # ports of sites, and the ones above the system's own: not mail, sign-in or file sharing
            if port not in (80, 443) and port < 1024:
                self.saw(host, False)
                return await no()
            for ip in ips[:4]:
                try:
                    r2, w2 = await asyncio.wait_for(asyncio.open_connection(ip, port), 8)
                    break
                except (OSError, asyncio.TimeoutError):
                    continue
            else:
                self.saw(host, False)
                return await no()
            self.saw(host, True)
            w.write(b"\5\0\0\1" + bytes(6))
            await asyncio.gather(self.pipe(r, w2), self.pipe(r2, w))
        except (asyncio.IncompleteReadError, OSError, UnicodeError, ValueError):
            w.close()
        finally:
            self.open -= 1
            self.tasks.discard(asyncio.current_task())


def save_picture(data, path):
    """Plain pixels into a png of our own."""
    w, h = struct.unpack(">HH", data[:4])
    if not (0 < w <= 4000 and 0 < h <= 4000) or len(data) != 4 + w * h * 3:
        return False
    rows = b"".join(b"\0" + data[4 + y * w * 3:4 + (y + 1) * w * 3] for y in range(h))

    def part(kind, d):
        return struct.pack(">I", len(d)) + kind + d + struct.pack(">I", zlib.crc32(kind + d))
    with open(path + ".new", "wb") as f:
        f.write(b"\x89PNG\r\n\x1a\n" + part(b"IHDR", struct.pack(">IIBBBBB", w, h, 8, 2, 0, 0, 0)) + part(b"IDAT", zlib.compress(rows, 1)) + part(b"IEND", b""))
    os.replace(path + ".new", path)
    return True


def kernel():
    return os.path.join("/usr/lib/modules", os.uname().release, "vmlinuz")


def check():
    missing = [p for c, p in NEEDS.items() if not (shutil.which(c) or os.access(os.path.join("/usr/lib", c), os.X_OK))]
    if not any(os.path.exists(os.path.join(p, "PyQt6", "QtWebEngineWidgets.abi3.so")) for p in sys.path if p.startswith("/usr/lib")):
        missing.append("python-pyqt6-webengine")
    problem = ""
    if os.uname().machine != "x86_64":
        problem = "Airlock works on ordinary PCs (x86_64) only for now."
    elif not os.access("/dev/kvm", os.R_OK | os.W_OK):
        problem = ("This computer can't run virtual machines yet: turn on “virtualization” (VT-x or AMD-V) in its BIOS settings."
                   if not os.path.exists("/dev/kvm") else "Your account may not run virtual machines on this computer (/dev/kvm).")
    elif not os.access(kernel(), os.R_OK):
        problem = "Linux was updated since you started the computer. Restart it, then Airlock works again."
    else:
        try:  # built in: the mini OS starts from these files, before it could load anything from them
            with open(os.path.join("/usr/lib/modules", os.uname().release, "modules.builtin")) as f:
                have = f.read()
            if "/virtiofs.ko" not in have:
                problem = "Airlock doesn't work with this Linux kernel yet: it needs one with virtiofs built in, as CachyOS's own has."
        except OSError:
            problem = "Airlock couldn't read what this Linux kernel can do."
    return {"missing": missing, "problem": problem}


def program(name):
    return shutil.which(name) or os.path.join("/usr/lib", name)


SYSTEM = ["--ro-bind", "/usr", "/usr", "--symlink", "usr/lib", "/lib", "--symlink", "usr/lib", "/lib64", "--symlink", "usr/bin", "/bin",
          "--proc", "/proc", "--dev", "/dev", "--tmpfs", "/tmp"]


def files_command(work):
    """virtiofsd, with nothing in view but what it hands out: /usr and a made-up rest."""
    etc = []
    for f in ("fonts", "ssl", "ca-certificates", "ld.so.cache"):
        if os.path.exists("/etc/" + f):
            etc += ["--ro-bind", "/etc/" + f, "/r/etc/" + f]
    for f in os.listdir(os.path.join(GUEST, "etc")):
        etc += ["--ro-bind", os.path.join(GUEST, "etc", f), "/r/etc/" + f]
    dirs = [x for d in ("proc", "sys", "dev", "tmp", "run", "var", "etc") for x in ("--dir", "/r/" + d)]
    return ["bwrap", "--unshare-all", "--die-with-parent", "--new-session", "--clearenv", "--setenv", "PATH", "/usr/bin", *SYSTEM,
            "--dir", "/r", "--ro-bind", "/usr", "/r/usr", "--tmpfs", "/r/usr/local", "--symlink", "usr/bin", "/r/bin", "--symlink", "usr/bin", "/r/sbin",
            "--symlink", "usr/lib", "/r/lib", "--symlink", "usr/lib", "/r/lib64", *dirs, "--ro-bind", GUEST, "/r/airlock", *etc,
            "--bind", work, "/s", "--remount-ro", "/", program("virtiofsd"), "--shared-dir", "/r", "--socket-path", "/s/fs.sock", "--sandbox", "none", "--readonly",
            # the system's files belong to root in there too, though they're "nobody's" in this namespace
            "--translate-uid", "squash-host:0:0:4294967295", "--translate-gid", "squash-host:0:0:4294967295", "--cache", "always"]


def machine_command(work, link):
    words = ["rootfstype=virtiofs", "root=root", "ro", "init=/airlock/init", "quiet", "panic=-1", "airlock.url=" + base64.b64encode(link.encode()).decode()]
    talk = ["-serial", "none"]
    if os.environ.get("AWL_AIRLOCK_CONSOLE"):  # for tests: what it says while starting
        words.append("console=ttyS0")
        talk = ["-serial", "file:/s/console.txt"]
    return ["bwrap", "--unshare-all", "--die-with-parent", "--new-session", "--clearenv", "--setenv", "PATH", "/usr/bin", *SYSTEM, "--dev-bind", "/dev/kvm", "/dev/kvm",
            "--bind", work, "/s", "--remount-ro", "/", "qemu-system-x86_64", "-name", "awl-airlock", "-nodefaults", "-no-user-config",
            "-machine", "q35,accel=kvm,usb=off,memory-backend=mem", "-cpu", "host", "-smp", str(max(1, min(4, (os.cpu_count() or 2) // 2))), "-m", str(MEMORY),
            "-object", f"memory-backend-memfd,id=mem,size={MEMORY}M,share=on", "-display", "none", "-no-reboot", *talk,
            "-kernel", kernel(), "-append", " ".join(words),
            "-chardev", "socket,id=fs,path=/s/fs.sock", "-device", "vhost-user-fs-pci,chardev=fs,tag=root",
            "-netdev", "user,id=net,restrict=on,ipv6=off,guestfwd=tcp:10.0.2.100:1080-cmd:socat - UNIX-CONNECT:/s/gate.sock", "-device", "virtio-net-pci,netdev=net,romfile=",
            "-device", "virtio-rng-pci", "-device", "virtio-serial-pci", "-chardev", "socket,id=report,path=/s/report.sock", "-device", "virtserialport,chardev=report,name=report"]


def say(o):
    print(json.dumps(o), flush=True)


def forget():
    try:
        for f in os.listdir(RUN):
            if re.fullmatch(r"page-\d+\.png(\.new)?", f):
                os.unlink(os.path.join(RUN, f))
            elif (m := re.match(r"run-(\d+)-", f)) and not os.path.exists("/proc/" + m[1]):  # left by one that was killed
                shutil.rmtree(os.path.join(RUN, f), ignore_errors=True)
    except OSError:
        pass


async def look(link, tell=say):
    got = {"hops": [], "files": [], "apps": [], "wants": [], "says": [], "windows": 0, "cert": "", "asks": {}, "ok": False, "late": False, "title": "", "url": ""}
    gate, ended, shots = Gate(tell), asyncio.Event(), [0]
    os.makedirs(RUN, mode=0o700, exist_ok=True)
    forget()
    work = tempfile.mkdtemp(prefix=f"run-{os.getpid()}-", dir=RUN)

    def heard(m):
        """One message from inside. Anything could be in it."""
        e, text = m.get("e"), lambda k, n=4000: str(m.get(k) or "")[:n]
        if e == "ready":
            tell({"e": "stage", "stage": "open"})
        elif e == "hop" and len(got["hops"]) < 60:
            got["hops"].append(text("url"))
            if text("url").startswith("http"):
                tell({"e": "hop", "url": clean(text("url"), 600)})
        elif e == "coming":
            n = [x if isinstance(x, int) and 0 <= x < 1 << 50 else 0 for x in (m.get("got"), m.get("of"))]
            tell({"e": "coming", "name": clean(text("name"), 120), "got": n[0], "of": n[1]})
        elif e == "file" and len(got["files"]) < 20:
            got["files"].append({k: m.get(k) for k in ("name", "size", "mime", "words", "sha256", "note")})
        elif e == "app" and len(got["apps"]) < 20:
            got["apps"].append(text("url", 500))
        elif e == "ask" and len(got["wants"]) < 20:
            got["wants"].append(text("what", 40))
        elif e == "say" and len(got["says"]) < 20:
            got["says"].append(text("text", 500))
        elif e == "window":
            got["windows"] += 1
        elif e == "cert":
            got["cert"] = got["cert"] or text("text", 300)
        elif e == "done":
            asks = m.get("asks") if isinstance(m.get("asks"), dict) else {}
            forms = asks.get("forms") if isinstance(asks.get("forms"), list) else []
            got.update(ok=m.get("ok") is True, late=m.get("late") is True, url=text("url"), title=text("title", 300),
                       asks={"password": asks.get("password") is True, "card": asks.get("card") is True, "seed": asks.get("seed") is True,
                             "forms": [f[:2000] for f in forms[:50] if isinstance(f, str)]}, done=True)
            ended.set()

    async def report(r, w):
        total = 0
        gate.tasks.add(asyncio.current_task())
        try:
            while not ended.is_set():
                kind, size = struct.unpack(">cI", await r.readexactly(5))
                total += size + 5
                if kind not in b"JP" or size > (1 << 20 if kind == b"J" else (48 << 20) + 4) or total > MOST:
                    got["broken"] = True
                    return ended.set()
                data = await r.readexactly(size)
                if kind == b"P":
                    name = os.path.join(RUN, f"page-{shots[0] + 1}.png")
                    if save_picture(data, name):
                        shots[0] += 1
                        tell({"e": "shot", "path": name})
                        if shots[0] > 2 and os.path.exists(old := os.path.join(RUN, f"page-{shots[0] - 2}.png")):
                            os.unlink(old)
                else:
                    try:
                        m = json.loads(data)
                    except (ValueError, RecursionError):
                        continue
                    if isinstance(m, dict):
                        heard(m)
        except (asyncio.IncompleteReadError, OSError):
            pass
        finally:
            w.close()

    servers, running, began = [], [], time.time()
    quiet = {"stdin": subprocess.DEVNULL, "stdout": subprocess.DEVNULL, "stderr": asyncio.subprocess.PIPE if os.environ.get("AWL_AIRLOCK_CONSOLE") else subprocess.DEVNULL}
    try:
        tell({"e": "stage", "stage": "start"})
        servers.append(await asyncio.start_unix_server(gate.serve, os.path.join(work, "gate.sock")))
        servers.append(await asyncio.start_unix_server(report, os.path.join(work, "report.sock"), limit=1 << 20))
        running.append(await asyncio.create_subprocess_exec(*files_command(work), **quiet))
        for _ in range(250):
            if os.path.exists(os.path.join(work, "fs.sock")) or running[0].returncode is not None:
                break
            await asyncio.sleep(.02)
        running.append(await asyncio.create_subprocess_exec(*machine_command(work, link), **quiet))
        machine = asyncio.ensure_future(running[1].wait())
        done = asyncio.ensure_future(ended.wait())
        gate.tasks.add(done)
        await asyncio.wait([machine, done], timeout=LONGEST, return_when=asyncio.FIRST_COMPLETED)
        if machine.done() and not ended.is_set():
            await asyncio.sleep(.3)  # what it said last
        done.cancel()
        if got.get("done"):
            got.update(hosts=[{"host": h, "ok": ok} for h, ok in gate.seen.items()], home=gate.home)
            result = judge(link, got)
            result["seconds"] = round(time.time() - began, 1)
            tell(result)
        elif got.get("broken"):
            tell({"e": "error", "text": "Something inside sent back nonsense, so Airlock stopped it. Take that as a bad sign."})
        elif machine.done() and time.time() - began < 3:
            tell({"e": "error", "text": "The mini OS couldn't start. Close a few things if memory is short, and try again."})
        else:
            tell({"e": "error", "text": "The mini OS stopped before it was done. That can be a crash, or something the page did."})
        if os.environ.get("AWL_AIRLOCK_CONSOLE"):
            if os.path.exists(c := os.path.join(work, "console.txt")):
                sys.stderr.write(open(c, errors="replace").read())
    finally:
        for p in reversed(running):
            if p.returncode is None:
                p.kill()
        for p in running:
            if p.stderr:
                sys.stderr.write((await p.stderr.read()).decode(errors="replace"))
            await p.wait()
        for s in servers:
            s.close()
        for c in (left := list(gate.tasks)):
            c.cancel()
        await asyncio.gather(*left, return_exceptions=True)
        for f in os.listdir(work):
            os.unlink(os.path.join(work, f))
        os.rmdir(work)


def open_app(link=""):
    call = ["open", link] if link else ["show"]
    told = subprocess.run(["qs", "-p", QML, "ipc", "call", "airlock", *call], capture_output=True, timeout=10)
    if told.returncode == 0:
        try:
            for c in json.loads(subprocess.run(["hyprctl", "clients", "-j"], capture_output=True, text=True, timeout=5).stdout):
                if c.get("class") == "awl-airlock":
                    subprocess.run(["hyprctl", "dispatch", f'hl.dsp.focus({{ window = "address:{c["address"]}" }})'], capture_output=True, timeout=5)
        except (OSError, ValueError, subprocess.TimeoutExpired):
            pass
    else:
        subprocess.Popen(["qs", "-p", QML], env=dict(os.environ, AWL_AIRLOCK_LINK=link), stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL,
                         stderr=subprocess.DEVNULL, start_new_session=True)


def main():
    what, rest = (sys.argv[1] if len(sys.argv) > 1 else ""), sys.argv[2:]
    if what in ("", "open"):
        open_app(rest[0] if rest else "")
    elif what == "check":
        say(check())
    elif what == "link" and rest:
        say(link_says(rest[0]))
    elif what == "forget":
        forget()
    elif what == "look" and rest:
        link, why = tidy(rest[0])
        if not link:
            return say({"e": "error", "text": why})
        here = check()
        if here["problem"] or here["missing"]:
            return say({"e": "error", "text": here["problem"] or "Missing: " + " ".join(here["missing"])})
        loop = asyncio.new_event_loop()
        job = loop.create_task(look(link))
        window = os.getppid()

        async def alone():  # the window that asked is gone, closed or crashed: so is the reason to go on
            while os.getppid() == window:
                await asyncio.sleep(.3)
            job.cancel()
        watch = loop.create_task(alone())
        for s in (signal.SIGTERM, signal.SIGINT, signal.SIGHUP):
            loop.add_signal_handler(s, job.cancel)
        try:
            loop.run_until_complete(job)
        except asyncio.CancelledError:
            forget()
        watch.cancel()
        loop.run_until_complete(asyncio.gather(watch, return_exceptions=True))
    else:
        sys.exit(__doc__)


if __name__ == "__main__":
    main()
