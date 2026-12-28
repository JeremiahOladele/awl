#!/usr/bin/env python3
"""Reset awl to default (Settings › About › Reset awl): its settings go back to how they were when awl
was installed. Your own things stay: files and Files Plus' tags, notes, accounts, vaults and their
keys, wallpapers, Audio Labs' voices, the clipboard, Lex's models, Flare. Nothing is deleted: the
settings move into a backup (~/.local/state/awl-backups/reset-TIME), and "undo" puts them back.

About asks for your password, your finger (if a finger is set up on a reader), and a code from an
authenticator app on your phone (Google Authenticator, Aegis, 2FAS, …): it works with no internet.
The app is set up once, from a QR code, and gives you a recovery code to write down. The recovery code
does what the app's code does, once, if the phone is lost: using it also forgets the app, so you set
it up again afterwards.

    reset.py status            {"auth": bool, "finger": bool, "backups": [{"name", "when"}], "settings": [...]}
    reset.py auth-new [CODE]   a new authenticator, waiting to be confirmed: {"ok", "key", "qr", "uri"}.
                               With one set up already, CODE (from it, or the recovery code) is needed.
    reset.py auth-confirm CODE the new one's first code: it's kept (in the keyring), and a recovery code
                               made: {"ok", "recovery"}
    reset.py reset CODE        checks CODE, then moves the settings into a backup: {"ok", "backup"}
    reset.py undo CODE         checks CODE, then puts the newest backup back (today's settings into a
                               backup first): {"ok"}
All answer {"ok": false, "error"} when they can't. reset and undo stop awl's shell first (so it can't
save the old settings again meanwhile), then start it again and reload Hyprland.

Five wrong codes in a row: no more tries for five minutes.

For tests only: AWL_RESET_NO_RESTART=1 leaves the shell and Hyprland alone; AWL_RESET_FINGER=0|1
says whether a finger is set up, without asking the reader; AWL_RESET_KEYRING, a file used in place of
the keyring (plain text: never for a real secret); AWL_RESET_TIME, the time (Unix) codes are made for.
"""
import base64
import fcntl
import hashlib
import hmac
import json
import os
import secrets
import shutil
import socket
import struct
import subprocess
import sys
import time
import urllib.parse

HERE = os.path.dirname(os.path.abspath(__file__))
HOME = os.path.expanduser("~")
CONFIG = os.environ.get("XDG_CONFIG_HOME") or os.path.join(HOME, ".config")
STATE = os.environ.get("XDG_STATE_HOME") or os.path.join(HOME, ".local/state")
DATA = os.environ.get("XDG_DATA_HOME") or os.path.join(HOME, ".local/share")
RUNTIME = os.environ.get("XDG_RUNTIME_DIR") or "/tmp"
BACKUPS = os.path.join(STATE, "awl-backups")
KEPT = os.path.join(DATA, "awl", "reset.json")         # the recovery code's hash, the last code used
PENDING = os.path.join(RUNTIME, "awl-reset-new.json")  # a new authenticator, until its first code
TRIES = os.path.join(RUNTIME, "awl-reset-tries.json")
QR = os.path.join(RUNTIME, "awl-reset-qr.png")
WRONG_MAX = 5
WAIT = 300

# What a reset takes away: settings only. (Not ~/.config/awl/keys.json: those are your vaults' keys.)
SETTINGS = [
    ("state", "awl/settings.json", "Look, island, sounds, power and the rest of Settings"),
    ("state", "awl/mode.json", "Game mode and keeping awake"),
    ("state", "awl/duck-apps.json", "Volumes ducking remembers"),
    ("state", "awl/compress.json", "Compress's level"),
    ("state", "awl/convert.json", "Convert's last choices"),
    ("config", "awl/keys.lua", "Hotkeys you changed"),
    ("config", "awl/input.lua", "Keyboard, mouse and touchpad"),
    ("config", "awl/clipper.json", "Clipper's settings"),
    ("config", "awl/audio-labs.json", "Audio Labs' settings (your voices stay)"),
    ("data", "awl/app-icons", "Pictures you gave apps"),
]
ROOTS = {"state": STATE, "config": CONFIG, "data": DATA}


def out(obj):
    print(json.dumps(obj), flush=True)


def where(root, rel):
    return os.path.join(ROOTS[root], rel)


def now():
    return float(os.environ.get("AWL_RESET_TIME") or time.time())


def read_json(path, empty):
    try:
        with open(path) as f:
            return json.load(f)
    except (OSError, ValueError):
        return empty


def write_private(path, obj):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    fd = os.open(path + ".new", os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
    with os.fdopen(fd, "w") as f:
        json.dump(obj, f)
    os.replace(path + ".new", path)


# ---- the authenticator's secret: in the keyring (the Secret Service), never in a file
def ring_get():
    test = os.environ.get("AWL_RESET_KEYRING")
    if test:
        return read_json(test, {}).get("totp", "")
    try:
        r = subprocess.run(["secret-tool", "lookup", "awl-reset", "totp"], capture_output=True, text=True, timeout=60)
    except (OSError, subprocess.TimeoutExpired):
        return ""
    return r.stdout.strip() if r.returncode == 0 else ""


def ring_set(secret):
    test = os.environ.get("AWL_RESET_KEYRING")
    if test:
        write_private(test, {"totp": secret})
        return ""
    try:
        r = subprocess.run(["secret-tool", "store", "--label", "awl: the authenticator that allows resetting awl", "awl-reset", "totp"],
                           input=secret, capture_output=True, text=True, timeout=60)
    except (OSError, subprocess.TimeoutExpired):
        return "The keyring didn't answer. Is it open?"
    return "" if r.returncode == 0 else (r.stderr.strip() or "The keyring didn't take it. Is it open?")


def ring_clear():
    test = os.environ.get("AWL_RESET_KEYRING")
    if test:
        write_private(test, {})
        return
    subprocess.run(["secret-tool", "clear", "awl-reset", "totp"], capture_output=True, timeout=60)


# ---- codes: RFC 6238 (30 seconds, 6 digits, SHA-1: what every authenticator app does)
def totp(secret, counter):
    key = base64.b32decode(secret + "=" * (-len(secret) % 8))
    mac = hmac.new(key, struct.pack(">Q", counter), hashlib.sha1).digest()
    at = mac[-1] & 0x0F
    return f"{(struct.unpack('>I', mac[at:at + 4])[0] & 0x7FFFFFFF) % 1000000:06d}"


def totp_counter(secret, code, after):
    """The time step this code is for (now, or one either side, for a clock a little off), or None.
    One used already (after) isn't taken again."""
    t = int(now() // 30)
    for c in (t, t - 1, t + 1):
        if c > after and hmac.compare_digest(totp(secret, c), code):
            return c
    return None


def digest(text):
    return hashlib.sha256(text.encode()).hexdigest()


def tidy(code):
    return code.strip().replace(" ", "").replace("-", "").upper()


def check(code):
    """Your code, from the app or the recovery code: "" if it's right, else what's wrong."""
    tries = read_json(TRIES, {"wrong": 0, "until": 0})
    if now() < tries.get("until", 0):
        return f"Too many wrong codes. Try again in {-(int(now() - tries['until']) // 60)} min."
    secret = ring_get()
    if not secret:
        return "Set up an authenticator first."
    code = tidy(code or "")
    kept = read_json(KEPT, {})
    if len(code) == 6 and code.isdigit():
        c = totp_counter(secret, code, kept.get("last", 0))
        if c is not None:
            kept["last"] = c
            write_private(KEPT, kept)
            write_private(TRIES, {"wrong": 0, "until": 0})
            return ""
    elif len(code) == 16 and kept.get("recovery") and hmac.compare_digest(digest(code), kept["recovery"]):
        # the recovery code, once: the authenticator goes with it (a lost phone), to be set up again
        ring_clear()
        kept.pop("recovery", None)
        kept["last"] = 0
        write_private(KEPT, kept)
        write_private(TRIES, {"wrong": 0, "until": 0})
        return ""
    wrong = tries.get("wrong", 0) + 1
    if wrong >= WRONG_MAX:
        write_private(TRIES, {"wrong": 0, "until": now() + WAIT})
        return "That's five wrong codes. Wait five minutes, then try again."
    write_private(TRIES, {"wrong": wrong, "until": 0})
    return "That code isn't right. Codes change every 30 seconds: try the one showing now."


# ---- setting the app up
def auth_new(code):
    if ring_get():
        problem = check(code)
        if problem:
            return out({"ok": False, "error": problem})
    secret = base64.b32encode(secrets.token_bytes(20)).decode().rstrip("=")
    label = urllib.parse.quote(f"awl ({socket.gethostname()}):{os.environ.get('USER', '')}")
    uri = f"otpauth://totp/{label}?secret={secret}&issuer=awl&digits=6&period=30"
    write_private(PENDING, {"secret": secret, "until": now() + 900})
    qr = ""
    if shutil.which("qrencode"):
        if subprocess.run(["qrencode", "-o", QR, "-s", "6", "-m", "2", uri], capture_output=True, timeout=20).returncode == 0:
            os.chmod(QR, 0o600)
            qr = QR
    out({"ok": True, "key": " ".join(secret[i:i + 4] for i in range(0, len(secret), 4)), "qr": qr, "uri": uri})


def auth_confirm(code):
    pending = read_json(PENDING, {})
    if not pending.get("secret") or now() > pending.get("until", 0):
        return out({"ok": False, "error": "Start setting it up again: that one ran out."})
    c = totp_counter(pending["secret"], tidy(code or ""), 0)
    if c is None:
        return out({"ok": False, "error": "That isn't the code the app shows for awl. Try the one showing now."})
    problem = ring_set(pending["secret"])
    if problem:
        return out({"ok": False, "error": problem})
    recovery = "".join(secrets.choice("ABCDEFGHJKLMNPQRSTUVWXYZ23456789") for _ in range(16))
    write_private(KEPT, {"recovery": digest(recovery), "last": c, "made": int(now())})
    for f in (PENDING, QR):
        try:
            os.remove(f)
        except OSError:
            pass
    out({"ok": True, "recovery": "-".join(recovery[i:i + 4] for i in range(0, 16, 4))})


# ---- what's there
def finger_ready():
    """A fingerprint reader with a finger added for you (fprintd)."""
    test = os.environ.get("AWL_RESET_FINGER")
    if test in ("0", "1"):
        return test == "1"
    if not shutil.which("fprintd-list"):
        return False
    try:
        r = subprocess.run(["fprintd-list", os.environ.get("USER") or os.getlogin()], capture_output=True, text=True, timeout=10)
    except (OSError, subprocess.TimeoutExpired):
        return False
    text = (r.stdout + r.stderr).lower()
    return r.returncode == 0 and "no devices" not in text and "no fingers" not in text and "finger" in text


def backups():
    try:
        names = sorted((n for n in os.listdir(BACKUPS) if n.startswith("reset-")), reverse=True)
    except OSError:
        return []
    found = []
    for n in names:
        b = read_json(os.path.join(BACKUPS, n, "backup.json"), None)
        if b:
            found.append({"name": n, "when": b.get("when", 0)})
    return found


def status():
    out({"auth": bool(ring_get()), "finger": finger_ready(), "backups": backups()[:5],
         "settings": [{"what": what, "there": os.path.exists(where(root, rel))} for root, rel, what in SETTINGS]})


# ---- reset and undo
def move_into(folder, which):
    """Moves these settings (that exist) into folder; returns what moved."""
    moved = []
    for root, rel, _ in which:
        src = where(root, rel)
        if not os.path.lexists(src):
            continue
        dst = os.path.join(folder, root, rel)
        os.makedirs(os.path.dirname(dst), exist_ok=True)
        shutil.move(src, dst)
        moved.append([root, rel])
    return moved


def new_backup(kind):
    os.makedirs(BACKUPS, exist_ok=True)
    name = kind + "-" + time.strftime("%Y%m%d-%H%M%S")
    folder = os.path.join(BACKUPS, name)
    n = 1
    while os.path.exists(folder):
        n += 1
        folder = os.path.join(BACKUPS, f"{name}-{n}")
    os.makedirs(folder, mode=0o700)
    return folder


def reset(code):
    problem = check(code)
    if problem:
        return out({"ok": False, "error": problem})
    stop_shell()
    try:
        folder = new_backup("reset")
        moved = move_into(folder, SETTINGS)
        with open(os.path.join(folder, "backup.json"), "w") as f:
            json.dump({"when": int(time.time()), "moved": moved}, f)
    finally:
        start_shell()
    out({"ok": True, "backup": folder, "moved": len(moved), "auth": bool(ring_get())})


def undo(code):
    found = backups()
    if not found:
        return out({"ok": False, "error": "There's no reset to undo."})
    problem = check(code)
    if problem:
        return out({"ok": False, "error": problem})
    folder = os.path.join(BACKUPS, found[0]["name"])
    moved = read_json(os.path.join(folder, "backup.json"), {}).get("moved", [])
    stop_shell()
    try:
        # today's settings (the ones since the reset) go into a backup of their own first
        kept = move_into(new_backup("before-undo"), SETTINGS)
        for root, rel in moved:
            src = os.path.join(folder, root, rel)
            if os.path.lexists(src):
                dst = where(root, rel)
                os.makedirs(os.path.dirname(dst), exist_ok=True)
                shutil.move(src, dst)
        os.rename(folder, folder.replace("/reset-", "/undone-"))
    finally:
        start_shell()
    out({"ok": True, "back": len(moved), "kept": len(kept), "auth": bool(ring_get())})


def testing():
    return os.environ.get("AWL_RESET_NO_RESTART") == "1"


def stop_shell():
    """awl's shell stopped on purpose, so its keeper (keep-shell.sh) lets it be."""
    if testing():
        return
    subprocess.run(["qs", "kill", "-c", "awl"], capture_output=True, timeout=20)


def start_shell():
    """awl's shell started again, through a new keeper, and Hyprland reloaded (hotkeys, keyboard)."""
    if testing() or not os.environ.get("HYPRLAND_INSTANCE_SIGNATURE"):
        return
    lock = os.path.join(RUNTIME, f"awl-shell-{os.environ['HYPRLAND_INSTANCE_SIGNATURE']}.lock")
    end = time.time() + 15
    while time.time() < end:  # the old keeper lets go of its lock once the shell has stopped
        try:
            with open(lock, "a") as f:
                fcntl.flock(f, fcntl.LOCK_EX | fcntl.LOCK_NB)
                fcntl.flock(f, fcntl.LOCK_UN)
            break
        except BlockingIOError:
            time.sleep(0.2)
        except OSError:
            break
    subprocess.Popen([os.path.join(HERE, "keep-shell.sh")], stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL,
                     stderr=subprocess.DEVNULL, start_new_session=True)
    subprocess.run(["hyprctl", "reload"], capture_output=True, timeout=20)


def main(argv):
    cmd = argv[1] if len(argv) > 1 else "status"
    arg = argv[2] if len(argv) > 2 else ""
    if cmd == "status":
        status()
    elif cmd == "auth-new":
        auth_new(arg)
    elif cmd == "auth-confirm":
        auth_confirm(arg)
    elif cmd == "reset":
        reset(arg)
    elif cmd == "undo":
        undo(arg)
    else:
        out({"ok": False, "error": "unknown command " + cmd})


if __name__ == "__main__":
    main(sys.argv)
