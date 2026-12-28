#!/usr/bin/env python3
"""What the Settings app shows and changes. One command per run, one JSON line out.

  wifi                      networks, saved ones, the connection and its details
  wifi-scan                 looks again, then as wifi
  wifi-power on|off
  wifi-connect SSID         the password, if one is needed, comes on stdin
  wifi-forget NAME
  wifi-off NAME             disconnect, keep it saved
  hotspot                   its state and settings
  hotspot-start NAME BAND   the password comes on stdin; BAND is bg (2.4 GHz) or a (5 GHz)
  hotspot-stop
  displays                  screens and their modes
  display-set JSON          [{output, mode, position, scale, mirror, disabled, transform}], applied now and kept
  storage                   disks, then (slower) what takes up the space, as more lines
  apps                      installed apps and their size
  about                     the computer
  rename NAME               the computer's name (asks for permission)
  time                      the time zone, whether the clock is set from the internet, and every zone
  time-zone ZONE            sets the time zone (asks for permission)
  time-auto on|off          sets the clock from the internet, or not (asks for permission)
  layouts                   keyboard layouts there are: [{id, name}]
  vpn                       VPN connections, and which kinds can be added
  vpn-up UUID / vpn-down UUID
  vpn-import FILE           a WireGuard .conf or OpenVPN .ovpn file becomes a VPN connection
  vpn-remove UUID
  printers                  printers, the default, what's printing, printers found on the network
  printer-default NAME      your default printer (yours only, no permission needed)
  printer-test NAME         prints a test page
  printer-cancel JOB        stops a print job
  firmware                  the firmware of each part (fwupd), and updates for it that were found
  firmware-refresh          fetches the list of firmware updates again (from the LVFS)
Every answer has ok: true, or ok: false and error, a sentence for people.
"""
import glob
import json
import os
import re
import shutil
import subprocess
import sys
import urllib.parse

HOME = os.path.expanduser("~")
STATE = os.path.join(os.environ.get("XDG_STATE_HOME", os.path.join(HOME, ".local/state")), "awl")
HOTSPOT = "Hotspot"  # name of its NetworkManager connection
AP = "awlap0"        # the extra interface a hotspot uses beside a Wi-Fi connection


def say(message):
    print(json.dumps(message, ensure_ascii=False), flush=True)


def run(*command, stdin=None, timeout=30):
    try:
        done = subprocess.run(command, input=stdin, capture_output=True, text=True, timeout=timeout)
        return done.returncode, done.stdout, done.stderr.strip()
    except (OSError, subprocess.TimeoutExpired) as problem:
        return 1, "", str(problem)


def fields(line):
    """One line of nmcli -t: fields split at unescaped colons."""
    out, now, i = [], "", 0
    while i < len(line):
        if line[i] == "\\" and i + 1 < len(line):
            now += line[i + 1]
            i += 2
            continue
        if line[i] == ":":
            out.append(now)
            now = ""
        else:
            now += line[i]
        i += 1
    return out + [now]


def plain_error(text, fallback):
    text = re.sub(r"^Error:\s*", "", text.strip().splitlines()[-1] if text.strip() else "")
    if "Secrets were required" in text or "802-1X" in text or "psk" in text.lower():
        return "The password is not right."
    if "No network with SSID" in text:
        return "That network is out of reach now."
    if "Not authorized" in text or "not authorized" in text:
        return "Permission was not given."
    return (text[:1].upper() + text[1:]) if text else fallback


# ---- Wi-Fi ----

def wifi_device():
    code, out, _ = run("nmcli", "-t", "-f", "DEVICE,TYPE,STATE", "device")
    for line in out.splitlines():
        device, kind, state = (fields(line) + ["", "", ""])[:3]
        if kind == "wifi" and device != AP:
            return device, state
    return None, None


def wifi(scan=False):
    if not shutil.which("nmcli"):
        return say({"ok": False, "error": "NetworkManager is not on this computer."})
    device, state = wifi_device()
    _, power, _ = run("nmcli", "radio", "wifi")
    enabled = power.strip() == "enabled"
    if not device:
        return say({"ok": True, "device": "", "enabled": enabled, "networks": [], "saved": [], "connected": None})
    if scan and enabled:
        run("nmcli", "device", "wifi", "rescan", "ifname", device, timeout=15)
    _, out, _ = run("nmcli", "-t", "-f", "IN-USE,SSID,SIGNAL,SECURITY,FREQ,BSSID", "device", "wifi", "list", "ifname", device, "--rescan", "no")
    _, known, _ = run("nmcli", "-t", "-f", "NAME,TYPE,TIMESTAMP", "connection", "show")
    saved = []
    for line in known.splitlines():
        name, kind, stamp = (fields(line) + ["", "", "0"])[:3]
        if kind == "802-11-wireless" and name != HOTSPOT:
            saved.append({"name": name, "last": int(stamp or 0)})
    # A saved connection's name is usually its network's name; look it up where it is not.
    ssid_of = {}
    for entry in saved:
        _, ssid, _ = run("nmcli", "-g", "802-11-wireless.ssid", "connection", "show", entry["name"])
        ssid_of[ssid.strip() or entry["name"]] = entry["name"]
    networks, seen = [], {}
    for line in out.splitlines():
        use, ssid, signal, security, freq, _ = (fields(line) + [""] * 6)[:6]
        if not ssid:
            continue
        item = {"ssid": ssid, "signal": int(signal or 0), "secure": security not in ("", "--"), "security": security,
                "band": "5 GHz" if freq.startswith("5") or freq.startswith("6") else "2.4 GHz",
                "active": use == "*", "saved": ssid in ssid_of, "connection": ssid_of.get(ssid, "")}
        if ssid in seen:  # the same network from several access points: keep the strongest
            other = networks[seen[ssid]]
            if item["active"] or (item["signal"] > other["signal"] and not other["active"]):
                networks[seen[ssid]] = item
            continue
        seen[ssid] = len(networks)
        networks.append(item)
    networks.sort(key=lambda n: (not n["active"], not n["saved"], -n["signal"]))
    connected = None
    active = next((n for n in networks if n["active"]), None)
    if active:
        _, show, _ = run("nmcli", "-t", "-f", "IP4.ADDRESS,IP4.GATEWAY,IP4.DNS,GENERAL.HWADDR", "device", "show", device)
        info = {}
        for line in show.splitlines():
            key, _, value = line.partition(":")
            info.setdefault(key.split("[")[0], value.replace("\\:", ":"))
        connected = active | {"ip": info.get("IP4.ADDRESS", "").split("/")[0], "gateway": info.get("IP4.GATEWAY", ""),
                               "dns": info.get("IP4.DNS", ""), "mac": info.get("GENERAL.HWADDR", "")}
    say({"ok": True, "device": device, "enabled": enabled, "state": state, "networks": networks,
         "saved": sorted(saved, key=lambda s: -s["last"]), "connected": connected})


def wifi_connect(ssid):
    device, _ = wifi_device()
    password = sys.stdin.read().strip()
    _, known, _ = run("nmcli", "-t", "-f", "NAME,TYPE", "connection", "show")
    names = [fields(l)[0] for l in known.splitlines() if fields(l)[1:2] == ["802-11-wireless"]]
    if ssid in names and not password:
        code, _, err = run("nmcli", "connection", "up", "id", ssid, timeout=60)
    else:
        if ssid in names:  # a new password for a saved network
            run("nmcli", "connection", "delete", "id", ssid)
        # --ask reads the password from stdin, so it never shows in the list of running programs
        command = ["nmcli", "--ask", "device", "wifi", "connect", ssid] + (["ifname", device] if device else [])
        code, _, err = run(*command, stdin=(password + "\n") if password else "", timeout=60)
        if code:
            run("nmcli", "connection", "delete", "id", ssid)  # don't keep a half-made one
    say({"ok": code == 0, "error": "" if code == 0 else plain_error(err, "Could not connect.")})


def simple(command, fallback):
    code, _, err = run(*command, timeout=30)
    say({"ok": code == 0, "error": "" if code == 0 else plain_error(err, fallback)})


# ---- Hotspot ----

def can_share_beside():
    """Whether the Wi-Fi card can run a hotspot while it stays connected (most can, on one channel)."""
    code, out, _ = run("iw", "list")
    return code == 0 and re.search(r"#\{ managed \} <= \d+, #\{[^}]*\bAP\b", out) is not None


def hotspot():
    _, out, _ = run("nmcli", "-s", "-g", "802-11-wireless.ssid,802-11-wireless-security.psk,802-11-wireless.band,GENERAL.STATE", "connection", "show", HOTSPOT)
    lines = out.splitlines()
    exists = len(lines) >= 2
    device, state = wifi_device()
    _, active, _ = run("nmcli", "-t", "-f", "NAME,DEVICE", "connection", "show", "--active")
    on = next((fields(l)[1] for l in active.splitlines() if fields(l)[0] == HOTSPOT), "")
    clients = []
    for leases in glob.glob("/var/lib/NetworkManager/dnsmasq-*.leases"):
        try:
            for line in open(leases):
                parts = line.split()
                if len(parts) >= 4:
                    clients.append({"ip": parts[2], "name": "" if parts[3] == "*" else parts[3], "mac": parts[1]})
        except OSError:
            pass
    say({"ok": True, "on": bool(on), "device": device or "", "name": lines[0] if exists else "", "password": lines[1] if exists else "",
         "band": (lines[2] if exists else "") or "bg", "beside": can_share_beside(), "online": state == "connected",
         "clients": clients if on else [], "made": exists})


def channel_of(device):
    _, out, _ = run("iw", "dev", device, "info")
    m = re.search(r"channel (\d+)", out)
    return m.group(1) if m else ""


def hotspot_start(name, band):
    password = sys.stdin.read().strip()
    if len(password) < 8:
        return say({"ok": False, "error": "The password needs at least 8 characters."})
    device, state = wifi_device()
    if not device:
        return say({"ok": False, "error": "This computer has no Wi-Fi card."})
    use, channel = device, ""
    if state == "connected" and can_share_beside():
        # Keep the Wi-Fi connection: a second interface on the same card, on the same channel.
        channel = channel_of(device)
        if not os.path.exists("/sys/class/net/" + AP):
            code, _, err = run("pkexec", "iw", "dev", device, "interface", "add", AP, "type", "__ap", timeout=120)
            if code:
                return say({"ok": False, "error": plain_error(err, "Permission was not given.") if code != 126 else "Permission was not given."})
            for _ in range(20):  # until NetworkManager sees it
                if run("nmcli", "-t", "-f", "DEVICE", "device")[1].split().count(AP):
                    break
                run("sleep", "0.2")
        use = AP
        band = "a" if channel and int(channel) > 14 else "bg"
    run("nmcli", "connection", "delete", "id", HOTSPOT)
    # NetworkManager keeps the password with the connection; nmcli only takes it as an argument here,
    # visible to this computer's own users for the moment it runs.
    code, _, err = run("nmcli", "connection", "add", "type", "wifi", "con-name", HOTSPOT, "ifname", use, "ssid", name,
                       "autoconnect", "no", "802-11-wireless.mode", "ap", "802-11-wireless.band", band,
                       *(["802-11-wireless.channel", channel] if channel else []),
                       "802-11-wireless.cloned-mac-address", "random" if use == AP else "preserve",
                       "ipv4.method", "shared", "ipv6.method", "ignore",
                       "wifi-sec.key-mgmt", "wpa-psk", "wifi-sec.proto", "rsn", "wifi-sec.pairwise", "ccmp",
                       "wifi-sec.group", "ccmp", "wifi-sec.psk", password)
    if code == 0:
        code, _, err = run("nmcli", "connection", "up", "id", HOTSPOT, timeout=60)
    if code and use == AP:
        run("pkexec", "iw", "dev", AP, "del", timeout=120)
    say({"ok": code == 0, "error": "" if code == 0 else plain_error(err, "The hotspot could not start.")})


def hotspot_stop():
    code, _, err = run("nmcli", "connection", "down", "id", HOTSPOT)
    if os.path.exists("/sys/class/net/" + AP):
        run("pkexec", "iw", "dev", AP, "del", timeout=120)
    say({"ok": True})


# ---- Radios: Wi-Fi, mobile data, airplane mode (the side panel) ----

def radios():
    code, out, _ = run("nmcli", "-t", "-f", "WIFI-HW,WIFI,WWAN-HW,WWAN", "radio")
    if code:
        return say({"ok": False, "error": "NetworkManager isn't answering."})
    wifi_hw, wifi_on, wwan_hw, wwan_on = (fields(out.strip()) + ["", "", "", ""])[:4]
    say({"ok": True, "wifi": wifi_on == "enabled", "wifiHw": wifi_hw == "enabled",
         "cellular": wwan_hw not in ("missing", ""), "cellularOn": wwan_on == "enabled" and wwan_hw == "enabled"})


# ---- Displays ----

def displays():
    code, out, err = run("hyprctl", "-j", "monitors", "all")
    if code:
        return say({"ok": False, "error": "Could not ask Hyprland about the screens."})
    screens = []
    for m in json.loads(out):
        modes = []
        for mode in m.get("availableModes", []):
            size, _, rate = mode.partition("@")
            w, _, h = size.partition("x")
            modes.append({"w": int(w), "h": int(h), "hz": round(float(rate.rstrip("Hz") or 0), 2), "text": mode})
        screens.append({"name": m["name"], "label": (m.get("make", "") + " " + m.get("model", "")).strip() or m.get("description", m["name"]),
                        "w": m["width"], "h": m["height"], "hz": round(m["refreshRate"], 2), "scale": m["scale"], "x": m["x"], "y": m["y"],
                        "transform": m.get("transform", 0), "disabled": m.get("disabled", False),
                        "mirror": m.get("mirrorOf", "none") if m.get("mirrorOf", "none") != "none" else "",
                        "internal": m["name"].startswith(("eDP", "LVDS", "DSI")), "modes": modes, "focused": m.get("focused", False)})
    screens.sort(key=lambda s: (not s["internal"], s["name"]))
    cast = shutil.which("gnome-network-displays") is not None or run("flatpak", "info", "org.gnome.NetworkDisplays")[0] == 0
    share = any(os.path.exists(p) for p in ("/usr/lib/xdg-desktop-portal-hyprland", "/usr/libexec/xdg-desktop-portal-hyprland"))
    say({"ok": True, "screens": screens, "cast": cast, "share": share})


def lua(value):
    return json.dumps(value) if isinstance(value, str) else ("true" if value is True else "false" if value is False else str(value))


def display_set(text):
    wanted = json.loads(text)
    lines = []
    for screen in wanted:
        parts = {"output": screen["output"]}
        if screen.get("disabled"):
            parts["disabled"] = True
        else:
            parts["mode"] = screen.get("mode", "preferred")
            parts["position"] = screen.get("position", "auto")
            parts["scale"] = screen.get("scale", "auto")
            if screen.get("mirror"):
                parts["mirror"] = screen["mirror"]
            if screen.get("transform"):
                parts["transform"] = int(screen["transform"])
        lines.append("hl.monitor({ " + ", ".join(f"{k} = {lua(v)}" for k, v in parts.items()) + " })")
    code, out, err = run("hyprctl", "eval", "\n".join(lines))
    if code or "error" in out.lower():
        return say({"ok": False, "error": plain_error(err or out, "Hyprland did not take that.")})
    os.makedirs(STATE, exist_ok=True)
    keep = os.path.join(STATE, "monitors.lua")
    with open(keep + ".part", "w") as f:
        f.write("-- Written by awl's Settings app (Display). Loaded at the end of hyprland.lua.\n" + "\n".join(lines) + "\n")
    os.replace(keep + ".part", keep)
    say({"ok": True})


# ---- Storage ----

def size_of(path):
    code, out, _ = run("du", "-sb", "--one-file-system", path, timeout=300)
    try:
        return int(out.split()[0])
    except (ValueError, IndexError):
        return 0


def storage():
    _, out, _ = run("df", "-B1", "--output=source,fstype,size,used,avail,target", "-x", "tmpfs", "-x", "devtmpfs", "-x", "efivarfs", "-x", "overlay", "-x", "squashfs")
    disks, seen = [], set()
    for line in out.splitlines()[1:]:
        source, fstype, size, used, avail, target = line.split(None, 5)
        if not source.startswith("/dev/") or source in seen or target.startswith(("/boot", "/efi")) and int(size) < 4 << 30:
            continue
        seen.add(source)
        disks.append({"device": source, "kind": fstype, "size": int(size), "used": int(used), "free": int(avail), "at": target})
    disks.sort(key=lambda d: (d["at"] != "/", d["at"]))
    say({"ok": True, "t": "disks", "disks": disks})
    # What takes the space on the main disk, biggest first, each as it is measured
    places = [("Documents", "list", "XDG_DOCUMENTS_DIR"), ("Downloads", "download2", "XDG_DOWNLOAD_DIR"),
              ("Pictures", "picture", "XDG_PICTURES_DIR"), ("Videos", "play", "XDG_VIDEOS_DIR"), ("Music", "wave2", "XDG_MUSIC_DIR"),
              ("Desktop", "screen", "XDG_DESKTOP_DIR")]
    user_dirs = {}
    try:
        for line in open(os.path.join(HOME, ".config/user-dirs.dirs")):
            key, _, value = line.strip().partition("=")
            user_dirs[key] = value.strip('"').replace("$HOME", HOME)
    except OSError:
        pass
    parts = []

    def measure(name, icon, path, note=""):
        if os.path.isdir(path):
            size = size_of(path)
            parts.append({"name": name, "icon": icon, "size": size, "path": path, "note": note})
            say({"ok": True, "t": "part", "part": parts[-1]})
            return size
        return 0

    counted = 0
    for name, icon, key in places:
        path = user_dirs.get(key, os.path.join(HOME, name))
        if path.rstrip("/") != HOME:
            counted += measure(name, icon, path)
    steam = [p for p in (os.path.join(HOME, ".var/app/com.valvesoftware.Steam/.local/share/Steam/steamapps"), os.path.join(HOME, ".local/share/Steam/steamapps")) if os.path.isdir(p)]
    games = 0
    for path in steam[:1]:
        games = measure("Games", "gauge", path, "Steam games")
    flat = [p for p in ("/var/lib/flatpak", os.path.join(HOME, ".local/share/flatpak")) if os.path.isdir(p)]
    apps = sum(size_of(p) for p in flat)
    _, packages, _ = run("pacman", "-Qi", timeout=60)
    native = 0
    for m in re.finditer(r"^Installed Size\s*:\s*([\d.]+)\s*(\w+)", packages, re.M):
        native += float(m.group(1)) * {"B": 1, "KiB": 1024, "MiB": 1024 ** 2, "GiB": 1024 ** 3}.get(m.group(2), 1)
    parts.append({"name": "Apps", "icon": "grid", "size": int(apps + native), "path": "", "note": "Installed apps and what they need"})
    say({"ok": True, "t": "part", "part": parts[-1]})
    counted += measure("Cache", "history", os.path.join(HOME, ".cache"), "Kept by apps to be quicker; safe to lose")
    data = os.path.join(HOME, ".var/app")
    if os.path.isdir(data):  # games inside it are counted above
        parts.append({"name": "App data", "icon": "memory", "size": max(0, size_of(data) - (games if steam and steam[0].startswith(data) else 0)),
                      "path": data, "note": "Settings and files of Flathub apps"})
        say({"ok": True, "t": "part", "part": parts[-1]})
    say({"ok": True, "t": "done"})


def apps():
    found = []
    code, out, _ = run("flatpak", "list", "--app", "--columns=application,name,size")
    for line in out.splitlines():
        parts = line.split("\t")
        if len(parts) >= 3:
            found.append({"id": parts[0], "name": parts[1], "size": parse_size(parts[2]), "via": "Flathub", "package": parts[0]})
    # System apps: the packages that put an app in the app list
    entries = glob.glob("/usr/share/applications/*.desktop")
    _, owners, _ = run("pacman", "-Qqo", *entries, timeout=60) if entries else (0, "", "")
    names = {}
    for entry in entries:
        try:
            text = open(entry, errors="replace").read()
        except OSError:
            continue
        if re.search(r"^NoDisplay=true", text, re.M):
            continue
        m = re.search(r"^Name=(.+)$", text, re.M)
        if m:
            names[entry] = m.group(1)
    packages = sorted(set(owners.split()))
    if packages:
        _, info, _ = run("pacman", "-Qi", *packages, timeout=60)
        sizes = {}
        for block in info.split("\n\n"):
            n = re.search(r"^Name\s*:\s*(\S+)", block, re.M)
            s = re.search(r"^Installed Size\s*:\s*([\d.]+)\s*(\w+)", block, re.M)
            if n and s:
                sizes[n.group(1)] = int(float(s.group(1)) * {"B": 1, "KiB": 1024, "MiB": 1024 ** 2, "GiB": 1024 ** 3}.get(s.group(2), 1))
        for entry, name in names.items():
            code, owner, _ = run("pacman", "-Qqo", entry)
            owner = owner.strip()
            if owner and not any(f["package"] == owner for f in found):
                found.append({"id": os.path.basename(entry)[:-8], "name": name, "size": sizes.get(owner, 0), "via": "System", "package": owner})
    found.sort(key=lambda a: -a["size"])
    say({"ok": True, "apps": found})


def parse_size(text):
    m = re.match(r"([\d.,]+)\s*(\w+)", text.strip().replace("\u00a0", " "))
    if not m:
        return 0
    unit = {"bytes": 1, "B": 1, "kB": 1000, "KB": 1000, "MB": 1000 ** 2, "GB": 1000 ** 3, "TB": 1000 ** 4}.get(m.group(2), 1)
    return int(float(m.group(1).replace(",", ".")) * unit)


# ---- About ----

def read(path, default=""):
    try:
        return open(path).read().strip()
    except OSError:
        return default


def about():
    release = dict(re.findall(r'^(\w+)="?([^"\n]*)"?$', read("/etc/os-release"), re.M))
    cpu = re.search(r"^model name\s*:\s*(.+)$", read("/proc/cpuinfo"), re.M)
    memory = re.search(r"^MemTotal:\s*(\d+)", read("/proc/meminfo"), re.M)
    _, gpus, _ = run("lspci", "-mm")
    gpu = [re.findall(r'"([^"]*)"', l) for l in gpus.splitlines() if re.search(r'"(VGA|3D|Display)', l)]
    gpu = [g[2] + " " + re.sub(r"\s*\[.*?\]\s*", " ", g[3]).strip() if len(g) > 3 else "" for g in gpu]
    _, hypr, _ = run("hyprctl", "-j", "version")
    try:
        hypr = json.loads(hypr).get("tag", "")
    except ValueError:
        hypr = ""
    _, qs, _ = run("qs", "--version")
    uptime = float(read("/proc/uptime", "0").split()[0] or 0)
    vendor, product = read("/sys/class/dmi/id/sys_vendor"), read("/sys/class/dmi/id/product_name")
    version = read("/sys/class/dmi/id/product_version")
    model = " ".join(p for p in (vendor, product if product not in ("System Product Name", "To be filled by O.E.M.") else "", version if version.lower() not in ("", "none", "default string") and len(version) < 30 else "") if p)
    code, host, _ = run("hostnamectl", "--json=short")
    try:
        host = json.loads(host)
    except ValueError:
        host = {}
    say({"ok": True, "name": host.get("StaticHostname") or host.get("Hostname") or read("/etc/hostname"), "model": model,
         "chassis": host.get("Chassis", ""), "os": release.get("PRETTY_NAME", "Linux"), "logo": release.get("LOGO", ""),
         "kernel": os.uname().release, "cpu": re.sub(r"\s+", " ", cpu.group(1)) if cpu else "", "cores": os.cpu_count(),
         "memory": int(memory.group(1)) * 1024 if memory else 0, "gpus": [g for g in gpu if g], "hyprland": hypr,
         "quickshell": qs.strip().split("\n")[0], "uptime": int(uptime), "user": os.environ.get("USER", "")})


def rename(name):
    if not re.fullmatch(r"[A-Za-z0-9][A-Za-z0-9-]{0,62}", name):
        return say({"ok": False, "error": "Use letters, numbers and dashes only, starting with a letter or number."})
    simple(["hostnamectl", "set-hostname", name], "The name could not be changed.")


def time_info():
    _, out, _ = run("timedatectl", "show", "-p", "Timezone", "-p", "NTP", "-p", "NTPSynchronized", "-p", "CanNTP")
    got = dict(line.split("=", 1) for line in out.splitlines() if "=" in line)
    _, zones, _ = run("timedatectl", "list-timezones")
    say({"ok": True, "zone": got.get("Timezone", ""), "auto": got.get("NTP") == "yes", "synced": got.get("NTPSynchronized") == "yes",
         "canAuto": got.get("CanNTP", "yes") == "yes", "zones": [z for z in zones.split() if z]})


def time_zone(zone):
    _, zones, _ = run("timedatectl", "list-timezones")
    if zone not in zones.split():
        return say({"ok": False, "error": "There's no time zone called " + zone + "."})
    simple(["timedatectl", "set-timezone", zone], "The time zone could not be changed.")


def layouts():
    found, inside = [], False
    try:
        with open("/usr/share/X11/xkb/rules/evdev.lst", encoding="utf-8") as f:
            for line in f:
                if line.startswith("!"):
                    inside = line.strip() == "! layout"
                elif inside and line.strip():
                    code, _, name = line.strip().partition(" ")
                    found.append({"id": code, "name": name.strip()})
    except OSError:
        pass
    say({"ok": True, "layouts": found})


# ---- VPN (NetworkManager) ----

def vpn():
    code, out, err = run("nmcli", "-t", "-f", "NAME,UUID,TYPE,ACTIVE,STATE", "connection", "show")
    if code:
        return say({"ok": False, "error": "NetworkManager isn't answering."})
    found = []
    for line in out.splitlines():
        name, uuid, kind, active, state = (fields(line) + [""] * 5)[:5]
        if kind not in ("vpn", "wireguard"):
            continue
        flavour = "WireGuard" if kind == "wireguard" else ""
        if kind == "vpn":
            _, service, _ = run("nmcli", "-g", "vpn.service-type", "connection", "show", "uuid", uuid)
            flavour = {"openvpn": "OpenVPN", "openconnect": "OpenConnect", "vpnc": "Cisco", "l2tp": "L2TP",
                       "pptp": "PPTP", "strongswan": "IPsec"}.get(service.strip().rsplit(".", 1)[-1], "VPN")
        found.append({"name": name, "uuid": uuid, "kind": flavour, "active": active == "yes",
                      "connecting": state == "activating"})
    plugins = sorted(os.path.basename(f).removeprefix("nm-").removesuffix("-service.name")
                     for f in glob.glob("/usr/lib/NetworkManager/VPN/*.name"))
    say({"ok": True, "connections": found, "plugins": plugins})


def vpn_up(uuid):
    code, _, err = run("nmcli", "connection", "up", "uuid", uuid, timeout=60)
    if code == 0:
        return say({"ok": True})
    needs = "secrets" in err.lower() or "password" in err.lower() or "no agents" in err.lower()
    say({"ok": False, "needsPassword": needs,
         "error": "It needs your VPN password or code. Connect in the terminal to type it." if needs else plain_error(err, "It couldn't connect.")})


def vpn_import(path):
    path = os.path.expanduser(path)
    ext = os.path.splitext(path)[1].lower()
    kind = {".conf": "wireguard", ".ovpn": "openvpn"}.get(ext)
    if not kind:
        return say({"ok": False, "error": "Pick a WireGuard .conf or an OpenVPN .ovpn file."})
    if kind == "openvpn" and not glob.glob("/usr/lib/NetworkManager/VPN/nm-openvpn-service.name"):
        return say({"ok": False, "error": "OpenVPN isn't installed: networkmanager-openvpn."})
    simple(["nmcli", "connection", "import", "type", kind, "file", path], "That file couldn't be read as a VPN.")


# ---- Printers (CUPS) ----

def printers():
    if not shutil.which("lpstat"):
        return say({"ok": True, "installed": False})
    _, active, _ = run("systemctl", "is-active", "cups.socket", "cups.service")
    running = "active" in active.split()
    code, out, _ = run("lpstat", "-p")
    found = []
    for line in out.splitlines():
        m = re.match(r"printer (\S+) (?:is (\w+)|(disabled))", line)
        if m:
            found.append({"name": m.group(1), "state": "off" if m.group(3) else m.group(2) or "idle"})
    _, d, _ = run("lpstat", "-d")
    default = d.split(":", 1)[1].strip() if ":" in d and "no system default" not in d else ""
    _, uris, _ = run("lpstat", "-v")
    where = dict(re.findall(r"device for (\S+): (\S+)", uris))
    for p in found:
        p["uri"] = where.get(p["name"], "")
        p["default"] = p["name"] == default
    _, jobs, _ = run("lpstat", "-o")
    queue = []
    for line in jobs.splitlines():
        parts = line.split()
        if len(parts) >= 2:
            queue.append({"id": parts[0], "printer": parts[0].rsplit("-", 1)[0], "user": parts[1]})
    nearby = []
    if shutil.which("driverless"):  # printers on the network that need no driver (most made since 2013)
        _, uris, _ = run("driverless", timeout=15)
        for uri in uris.split():
            name = re.sub(r"[^A-Za-z0-9_-]+", "_", urllib.parse.unquote(uri.split("://", 1)[-1].split(".")[0].split("/")[0]))[:60] or "Printer"
            if uri not in where.values():
                nearby.append({"name": name, "uri": uri})
    say({"ok": True, "installed": True, "running": running, "printers": found, "jobs": queue, "nearby": nearby})


# ---- Firmware (fwupd and the LVFS) ----

def bios_version():
    try:
        with open("/sys/class/dmi/id/bios_version") as f:
            v = f.read().strip()
        with open("/sys/class/dmi/id/bios_date") as f:
            return v, f.read().strip()
    except OSError:
        return "", ""


def fw_json(*args, timeout=60):
    code, out, err = run("fwupdmgr", *args, "--json", timeout=timeout)
    try:
        return code, json.loads(out) if out.strip().startswith("{") else {}, err
    except ValueError:
        return code, {}, err


def plain_html(text):
    """A release's notes, which come as bits of HTML, as plain lines."""
    text = re.sub(r"<li>\s*", "• ", text or "")
    text = re.sub(r"</(p|li|ul|ol)>", "\n", text)
    text = re.sub(r"<[^>]+>", "", text)
    return "\n".join(l.strip() for l in text.splitlines() if l.strip())


def firmware():
    bios, bios_date = bios_version()
    if not shutil.which("fwupdmgr"):
        return say({"ok": True, "installed": False, "bios": bios, "biosDate": bios_date})
    code, got, err = fw_json("get-devices", timeout=40)
    if code and not got:
        return say({"ok": True, "installed": True, "running": False, "bios": bios, "biosDate": bios_date,
                    "error": plain_error(err, "The firmware service isn't answering.")})
    devices = []
    for d in got.get("Devices", []):
        flags = d.get("Flags") or []
        if "updatable" not in flags and "updatable-hidden" not in flags and "internal" not in flags:
            continue
        devices.append({"id": d.get("DeviceId", ""), "name": d.get("Name", ""), "vendor": d.get("Vendor", ""),
                        "version": d.get("Version", ""), "updatable": "updatable" in flags,
                        "needsPower": "require-ac" in flags, "summary": d.get("Summary", "")})
    code, got, err = fw_json("get-updates", timeout=60)
    updates = []
    for d in got.get("Devices", []):
        rel = (d.get("Releases") or [{}])[0]
        if not rel:
            continue
        updates.append({"id": d.get("DeviceId", ""), "name": d.get("Name", ""), "from": d.get("Version", ""),
                        "to": rel.get("Version", ""), "summary": rel.get("Summary", ""), "notes": plain_html(rel.get("Description", ""))[:1500],
                        "size": int(rel.get("Size") or 0), "urgency": rel.get("Urgency", ""),
                        "reboot": "needs-reboot" in (d.get("Flags") or []) or "internal" in (d.get("Flags") or []),
                        "needsPower": "require-ac" in (d.get("Flags") or [])})
    stale = "metadata" in err.lower() and ("refresh" in err.lower() or "updated" in err.lower())
    say({"ok": True, "installed": True, "running": True, "bios": bios, "biosDate": bios_date, "devices": devices,
         "updates": updates, "needsRefresh": stale})


def firmware_refresh():
    code, out, err = run("fwupdmgr", "refresh", "--force", timeout=180)
    if code == 0 or "already" in (out + err).lower():
        return say({"ok": True})
    say({"ok": False, "error": "Couldn't fetch the list of updates: no internet?" if "resolve" in err.lower() or "connect" in err.lower()
         else plain_error(err, "Couldn't fetch the list of updates.")})


def main():
    command, args = (sys.argv[1:2] or ["about"])[0], sys.argv[2:]
    actions = {
        "wifi": lambda: wifi(), "wifi-scan": lambda: wifi(True),
        "wifi-power": lambda: simple(["nmcli", "radio", "wifi", args[0]], "Could not switch Wi-Fi."),
        "wifi-connect": lambda: wifi_connect(args[0]),
        "wifi-forget": lambda: simple(["nmcli", "connection", "delete", "id", args[0]], "Could not forget it."),
        "wifi-off": lambda: simple(["nmcli", "connection", "down", "id", args[0]], "Could not disconnect."),
        "hotspot": hotspot, "hotspot-start": lambda: hotspot_start(args[0], args[1] if len(args) > 1 else "bg"),
        "hotspot-stop": hotspot_stop,
        "radios": radios,
        "radio-set": lambda: simple(["nmcli", "radio", args[0], args[1]], "Could not switch it."),
        "displays": displays, "display-set": lambda: display_set(args[0]),
        "storage": storage, "apps": apps, "about": about, "rename": lambda: rename(args[0]),
        "time": time_info, "time-zone": lambda: time_zone(args[0]), "layouts": layouts,
        "vpn": vpn, "vpn-up": lambda: vpn_up(args[0]), "vpn-import": lambda: vpn_import(args[0]),
        "vpn-down": lambda: simple(["nmcli", "connection", "down", "uuid", args[0]], "It couldn't disconnect."),
        "vpn-remove": lambda: simple(["nmcli", "connection", "delete", "uuid", args[0]], "It couldn't be removed."),
        "printers": printers, "firmware": firmware, "firmware-refresh": firmware_refresh,
        "printer-default": lambda: simple(["lpoptions", "-d", args[0]], "It couldn't be made the default."),
        "printer-test": lambda: simple(["lp", "-d", args[0], "/usr/share/cups/data/testprint"], "The test page couldn't be sent."),
        "printer-cancel": lambda: simple(["cancel", args[0]], "It couldn't be stopped."),
        "time-auto": lambda: simple(["timedatectl", "set-ntp", "true" if args[0] == "on" else "false"], "Could not change it."),
    }
    if command not in actions:
        return say({"ok": False, "error": "Unknown command " + command})
    actions[command]()


main()
