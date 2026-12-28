#!/usr/bin/env python3
"""Drive Manager's work: erasing a drive, writing a boot image (an .iso) onto one, and key drives.
Only drives plugged in (drives.py lists them) are ever touched, never the computer's own disks.
Erasing goes through udisks as you (no password for a drive you plugged in); writing an image asks
for your password once, in awl's password window.

    drivetool.py info DISK                  the disk and its parts
    drivetool.py erase DISK FS NAME [thorough]
                                            FS: exfat, vfat, ext4, ntfs. Prints {"phase", ...} lines, then {"ok"}
    drivetool.py write DISK IMAGE [nocheck] an .iso or .img onto the whole disk, then read back to check it
    drivetool.py key-make DEVICE NAME       turns a drive (its part, mounted) into a key drive
    drivetool.py key-list                   the key drives made: {"keys": [...]} (with which are plugged in)
    drivetool.py key-forget ID              that drive is no longer a key (its key file is removed if it's in)
    drivetool.py key-check                  the key drives plugged in now: {"present": [ids]}

A key drive is an ordinary drive with a secret in a hidden file (.awl-key); this computer keeps only
a fingerprint of the secret (in ~/.config/awl/keys.json), with the drive's ID. Anyone who copies every
file from the drive, the hidden one too, can copy the key, so it's a convenience, not a lock as strong
as a password or a hardware security key.

AWL_DRIVES_FAKE (a JSON file read as lsblk's answer): nothing real is done; what would be is written
to that file + ".log", an image to that file + ".<disk>.img".
"""
import hashlib
import json
import os
import secrets
import subprocess
import sys
import time

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import drives as dv  # noqa: E402

FAKE = os.environ.get("AWL_DRIVES_FAKE", "")
KEYS = os.path.join(os.environ.get("XDG_CONFIG_HOME") or os.path.expanduser("~/.config"), "awl", "keys.json")
KEY_FILE = ".awl-key"
FS = {  # what each format is called, its MBR partition type, and what it's good for
    "exfat": ("exFAT", "0x07", "Works on Windows, Mac, Linux, phones and TVs. Big files are fine."),
    "vfat": ("FAT32", "0x0c", "Works on almost anything, older devices too. Files can't be over 4 GB."),
    "ntfs": ("NTFS", "0x07", "For Windows. Macs can only read it."),
    "ext4": ("ext4", "0x83", "For Linux only. Windows and Macs can't read it."),
}


def say(m):
    print(json.dumps(m, ensure_ascii=False), flush=True)


def fail(why):
    say({"ok": False, "error": why})
    sys.exit(1)


def log(what):
    with open(FAKE + ".log", "a") as f:
        f.write(what + "\n")


# ---------------------------------------------------------------------------- which disks may be touched

def system_disks():
    """The disks the computer runs from: what /, /boot, /home and the like are on."""
    out = set()
    for where in ("/", "/boot", "/boot/efi", "/efi", "/home", "/var", "/usr"):
        code, src, _ = dv.run("findmnt", "-n", "-o", "SOURCE", "--target", where)
        if code or not src.startswith("/dev/"):
            continue
        src = src.split("[")[0]  # btrfs: /dev/nvme0n1p6[/@]
        code, parent, _ = dv.run("lsblk", "-n", "-o", "PKNAME", src)
        out.add("/dev/" + (parent.strip().splitlines()[0] if parent.strip() else os.path.basename(src)))
    return out


def plugged_disk(disk):
    """The parts of a disk you plugged in, or stops: never one of the computer's own."""
    parts = [d for d in dv.drives() if d["disk"] == disk]
    if not parts:
        fail("That drive isn't plugged in.")
    if not FAKE and disk in system_disks():
        fail("That's a disk the computer runs from. Drive Manager won't touch it.")
    return parts


def drop_keys(parts):
    """A drive erased or written over is no longer a key: its key file went with everything else."""
    ids = {p.get("uuid") for p in parts if p.get("uuid")}
    items = keys()
    if any(k.get("uuid") in ids for k in items):
        save_keys([k for k in items if k.get("uuid") not in ids])


def unmount_all(parts):
    for d in parts:
        if d["mount"]:
            if FAKE:
                log(f"unmount {d['device']}")
                continue
            code, _, err = dv.run("udisksctl", "unmount", "-b", d["device"])
            if code and "NotMounted" not in err:
                fail(dv.friendly(err, "It couldn't be closed: is something using it?"))


# ---------------------------------------------------------------------------- udisks, over D-Bus

def bus():
    from gi.repository import Gio
    return Gio.bus_get_sync(Gio.BusType.SYSTEM, None)


def object_of(device):
    return "/org/freedesktop/UDisks2/block_devices/" + os.path.basename(device)


def call(path, iface, method, args, fds=False, timeout=6 * 3600):
    """A udisks call, allowed to ask for the password; long ones may take hours (a thorough erase)."""
    from gi.repository import Gio, GLib
    flags = Gio.DBusCallFlags.ALLOW_INTERACTIVE_AUTHORIZATION
    try:
        if fds:
            result, fdlist = bus().call_with_unix_fd_list_sync("org.freedesktop.UDisks2", path, iface, method, args,
                                                               None, flags, timeout * 1000, None, None)
            return result, fdlist
        return bus().call_sync("org.freedesktop.UDisks2", path, iface, method, args, None, flags, timeout * 1000, None), None
    except GLib.Error as e:
        msg = e.message
        if "NotAuthorized" in msg or "not authorized" in msg.lower():
            fail("Permission wasn't given.")
        if "Cancelled" in msg or "dismissed" in msg.lower():
            fail("Stopped: the password window was closed.")
        if "busy" in msg.lower():
            fail("Something is still using the drive. Close what's using it, then try again.")
        fail(msg.split(": ", 1)[-1][:200])


def variant_dict(**kw):
    from gi.repository import GLib
    out = {}
    for k, v in kw.items():
        k = k.replace("_", "-")
        out[k] = GLib.Variant("b", v) if isinstance(v, bool) else GLib.Variant("s", str(v))
    return out


# ---------------------------------------------------------------------------- info

def info(disk):
    parts = plugged_disk(disk)
    rows = dv.lsblk()
    d = next((r for r in rows if r.get("path") == disk), {})
    say({"ok": True, "disk": disk, "size": int(d.get("size") or 0), "model": parts[0]["model"], "serial": parts[0].get("serial", ""),
         "table": d.get("pttype") or "", "kind": parts[0]["kind"], "installer": any(p.get("installer") for p in parts),
         "parts": parts, "keys": [k["id"] for k in keys() if any(p.get("uuid") == k["uuid"] for p in parts)]})


# ---------------------------------------------------------------------------- erasing

def erase(disk, fs, name, thorough=False):
    if fs not in FS:
        fail("Pick exFAT, FAT32, NTFS or ext4.")
    if fs == "ntfs" and not FAKE and not dv.run("which", "mkfs.ntfs")[0] == 0:
        fail("NTFS needs ntfs-3g installed.")
    name = "".join(c for c in (name or "").strip() if c.isprintable())[: 11 if fs == "vfat" else 32] or "USB"
    if fs == "vfat":
        name = name.upper()
    parts = plugged_disk(disk)
    total = int(next((r for r in dv.lsblk() if r.get("path") == disk), {}).get("size") or 0)
    say({"phase": "closing"})
    unmount_all(parts)
    drop_keys(parts)
    say({"phase": "erasing" if thorough else "clearing", "thorough": thorough})
    if FAKE:
        log(f"format {disk} dos" + (" erase=zero" if thorough else ""))
        log(f"partition {disk} type={FS[fs][1]} fs={fs} label={name}")
        time.sleep(0.3)
        return say({"ok": True, "name": name, "fs": FS[fs][0], "size": total})
    from gi.repository import GLib
    opts = variant_dict(erase="zero") if thorough else {}
    call(object_of(disk), "org.freedesktop.UDisks2.Block", "Format", GLib.Variant("(sa{sv})", ("dos", opts)))
    say({"phase": "formatting"})
    fsopts = variant_dict(label=name)
    if fs == "ext4":
        fsopts.update(variant_dict(take_ownership=True))  # yours to write to, not root's
    call(object_of(disk), "org.freedesktop.UDisks2.PartitionTable", "CreatePartitionAndFormat",
         GLib.Variant("(ttssa{sv}sa{sv})", (0, 0, FS[fs][1], "", {}, fs, fsopts)))
    say({"ok": True, "name": name, "fs": FS[fs][0], "size": total})


# ---------------------------------------------------------------------------- boot images

def write(disk, image, check=True):
    image = os.path.abspath(os.path.expanduser(image))
    if not os.path.isfile(image):
        fail("That file isn't there.")
    if not image.lower().endswith((".iso", ".img", ".raw")):
        fail("Pick an .iso or .img file: the kind made for writing onto a drive.")
    size = os.path.getsize(image)
    parts = plugged_disk(disk)
    total = int(next((r for r in dv.lsblk() if r.get("path") == disk), {}).get("size") or 0)
    if total and size > total:
        fail(f"It doesn't fit: the image is {dv.size_words(size)}, the drive {dv.size_words(total)}.")
    say({"phase": "closing"})
    unmount_all(parts)
    drop_keys(parts)
    if FAKE:
        out = os.open(FAKE + "." + os.path.basename(disk) + ".img", os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
        log(f"open-for-restore {disk}")
    else:
        from gi.repository import GLib
        say({"phase": "asking"})  # the password window, once
        result, fdlist = call(object_of(disk), "org.freedesktop.UDisks2.Block", "OpenForRestore",
                              GLib.Variant("(a{sv})", ({},)), fds=True)
        out = fdlist.get(result.unpack()[0])
    step, done, last = 4 << 20, 0, 0.0
    sha = hashlib.sha256()
    with open(image, "rb") as src:
        while True:
            chunk = src.read(step)
            if not chunk:
                break
            os.write(out, chunk)
            sha.update(chunk)
            done += len(chunk)
            if time.monotonic() - last > 0.5:
                last = time.monotonic()
                say({"phase": "writing", "done": done, "total": size})
    say({"phase": "finishing", "done": size, "total": size})  # what the drive was still holding back
    os.fsync(out)
    os.close(out)
    if check:
        if FAKE:
            back = os.open(FAKE + "." + os.path.basename(disk) + ".img", os.O_RDONLY)
        else:
            from gi.repository import GLib
            result, fdlist = call(object_of(disk), "org.freedesktop.UDisks2.Block", "OpenForBackup",
                                  GLib.Variant("(a{sv})", ({},)), fds=True)
            back = fdlist.get(result.unpack()[0])
        again, done = hashlib.sha256(), 0
        while done < size:
            chunk = os.read(back, min(step, size - done))
            if not chunk:
                break
            again.update(chunk)
            done += len(chunk)
            if time.monotonic() - last > 0.5:
                last = time.monotonic()
                say({"phase": "checking", "done": done, "total": size})
        os.close(back)
        if again.hexdigest() != sha.hexdigest():
            fail("What was written doesn't match the image: the drive may be failing. Try another drive.")
    if not FAKE:
        dv.run("udevadm", "settle", timeout=20)
    say({"ok": True, "checked": check, "size": size})


# ---------------------------------------------------------------------------- key drives

def keys():
    try:
        with open(KEYS) as f:
            return json.load(f).get("keys", [])
    except (OSError, ValueError):
        return []


def save_keys(items):
    os.makedirs(os.path.dirname(KEYS), exist_ok=True)
    tmp = KEYS + ".new"
    with open(os.open(tmp, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600), "w") as f:
        json.dump({"keys": items}, f, indent=1)
    os.replace(tmp, KEYS)


def fingerprint(secret, uuid):
    return hashlib.sha256((uuid + ":" + secret).encode()).hexdigest()


def key_make(device, name):
    d = next((d for d in dv.drives() if d["device"] == device), None)
    if not d:
        fail("That drive isn't plugged in.")
    if not d["mount"]:
        fail("Open the drive first.")
    if d.get("readOnly"):
        fail("Nothing can be saved on that drive, so it can't be a key.")
    if not d.get("uuid"):
        fail("That drive has no ID to tell it apart. Erase it first, then try again.")
    secret = secrets.token_hex(32)
    kid = secrets.token_hex(6)
    path = os.path.join(d["mount"], KEY_FILE)
    try:
        with open(path + ".new", "w") as f:
            json.dump({"awl-key": 1, "id": kid, "secret": secret,
                       "about": "This makes the drive a key for awl. Deleting it, or copying it, changes that."}, f)
            f.flush()
            os.fsync(f.fileno())
        os.replace(path + ".new", path)
    except OSError as e:
        fail(f"The key couldn't be saved on the drive: {e.strerror}.")
    items = [k for k in keys() if k.get("uuid") != d["uuid"]]  # one key per drive
    items.append({"id": kid, "name": (name or d["name"]).strip()[:40], "uuid": d["uuid"], "serial": d.get("serial", ""),
                  "check": fingerprint(secret, d["uuid"]), "made": time.time()})
    save_keys(items)
    say({"ok": True, "id": kid})


def present():
    """The key drives plugged in (and open) now, each one checked against its fingerprint."""
    found = []
    known = keys()
    for d in dv.drives():
        if not d["mount"]:
            continue
        k = next((k for k in known if k.get("uuid") and k["uuid"] == d.get("uuid")), None)
        if not k:
            continue
        try:
            with open(os.path.join(d["mount"], KEY_FILE)) as f:
                kept = json.load(f)
        except (OSError, ValueError):
            continue
        if kept.get("id") == k["id"] and secrets.compare_digest(fingerprint(str(kept.get("secret", "")), d["uuid"]), k["check"]):
            if not k.get("serial") or not d.get("serial") or k["serial"] == d["serial"]:
                found.append(k["id"])
    return found


def key_list():
    here = set(present())
    say({"keys": [{"id": k["id"], "name": k["name"], "made": k["made"], "uuid": k["uuid"], "plugged": k["id"] in here} for k in keys()]})


def key_forget(kid):
    items = keys()
    k = next((k for k in items if k["id"] == kid), None)
    if not k:
        fail("There's no such key.")
    for d in dv.drives():  # the drive is in: take its key file off too
        if d["mount"] and d.get("uuid") == k["uuid"]:
            try:
                os.remove(os.path.join(d["mount"], KEY_FILE))
            except OSError:
                pass
    save_keys([x for x in items if x["id"] != kid])
    say({"ok": True})


if __name__ == "__main__":
    a = sys.argv[1:]
    try:
        if a[:1] == ["info"] and len(a) > 1:
            info(a[1])
        elif a[:1] == ["erase"] and len(a) > 3:
            erase(a[1], a[2], a[3], "thorough" in a[4:])
        elif a[:1] == ["write"] and len(a) > 2:
            write(a[1], a[2], "nocheck" not in a[3:])
        elif a[:1] == ["key-make"] and len(a) > 2:
            key_make(a[1], a[2])
        elif a[:1] == ["key-list"]:
            key_list()
        elif a[:1] == ["key-forget"] and len(a) > 1:
            key_forget(a[1])
        elif a[:1] == ["key-check"]:
            say({"present": present()})
        else:
            print(__doc__.strip())
            sys.exit(2)
    except BrokenPipeError:
        pass
    except OSError as e:
        fail(f"It stopped: {e.strerror or e}.")
