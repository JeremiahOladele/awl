#!/usr/bin/env python3
"""Drives you plug in: USB sticks, external disks, SD cards. Mounted with udisks (as you, no root),
under /run/media/you/NAME. The computer's own disks are left alone.

    drives.py list            the drives plugged in, as JSON: {"drives": [...]}
    drives.py watch           the same, again whenever a drive comes or goes
    drives.py mount DEVICE    mounts a drive's part (/dev/sdb1); prints {"ok", "mount"} or {"ok": false, "error"}
    drives.py unmount DEVICE
    drives.py eject DISK      unmounts every part of the disk (/dev/sdb), then powers it off: safe to pull out

Each drive: {"device", "disk", "name", "label", "size", "used", "fs", "mount", "kind" ("usb", "card"
or "disk"), "model"}. AWL_DRIVES_FAKE: a JSON file read as lsblk's answer, for tests.
"""
import json
import os
import select
import subprocess
import sys
import time

SKIP_FS = {"", "swap", "crypto_LUKS", "LVM2_member", "linux_raid_member", "iso9660_hidden"}


LOG = os.path.join(os.environ.get("XDG_STATE_HOME") or os.path.expanduser("~/.local/state"), "awl", "drives.log")


def note(what):
    """What went wrong, in the system's own words, for finding out why later."""
    try:
        os.makedirs(os.path.dirname(LOG), exist_ok=True)
        with open(LOG, "a") as f:
            f.write(time.strftime("%Y-%m-%d %H:%M:%S ") + what.strip().replace("\n", " | ") + "\n")
    except OSError:
        pass


def say(m):
    print(json.dumps(m, ensure_ascii=False), flush=True)


def run(*cmd, timeout=60):
    try:
        r = subprocess.run(cmd, capture_output=True, text=True, timeout=timeout)
        return r.returncode, r.stdout.strip(), r.stderr.strip()
    except (OSError, subprocess.SubprocessError) as e:
        return 1, "", str(e)


def lsblk():
    fake = os.environ.get("AWL_DRIVES_FAKE")
    if fake:
        with open(fake) as f:
            return json.load(f).get("blockdevices", [])
    # As a flat list, put back together by parent: lsblk's own nesting leaves out the partitions of a
    # disk that also looks formatted as a whole (a Linux install drive, made from an .iso)
    code, out, _ = run("lsblk", "-J", "-b", "-l", "-o", "PATH,PKNAME,LABEL,SIZE,FSTYPE,FSUSED,MOUNTPOINTS,RM,HOTPLUG,TRAN,TYPE,MODEL,VENDOR,RO,UUID,SERIAL,PTTYPE")
    try:
        rows = json.loads(out).get("blockdevices", []) if code == 0 else []
    except ValueError:
        return []
    disks = [r for r in rows if r.get("type") == "disk"]
    for d in disks:
        name = d["path"].rsplit("/", 1)[-1]
        d["children"] = [r for r in rows if r.get("pkname") == name and r.get("type") == "part"]
    return disks


def size_words(n):
    for unit, step in (("TB", 1e12), ("GB", 1e9), ("MB", 1e6)):
        if n >= step:
            v = n / step
            return f"{v:.0f} {unit}" if v >= 10 else f"{v:.1f} {unit}"
    return f"{n} bytes"


def drives():
    found = []
    for disk in lsblk():
        if disk.get("type") != "disk" or not int(disk.get("size") or 0):
            continue  # an empty card reader has no size
        tran = (disk.get("tran") or "").lower()
        card = disk["path"].startswith("/dev/mmcblk")  # a built-in card reader says it isn't removable
        if not (disk.get("rm") or disk.get("hotplug") or tran in ("usb", "mmc") or card):
            continue  # the computer's own disks
        kind = "card" if tran == "mmc" or disk["path"].startswith("/dev/mmcblk") else "usb" if tran == "usb" else "disk"
        model = " ".join(p for p in ((disk.get("vendor") or "").strip(), (disk.get("model") or "").strip()) if p)
        parts = [c for c in disk.get("children") or [] if c.get("type") in ("part", "disk")] or [disk]
        installer = disk.get("fstype") == "iso9660" and len(parts) > 1
        if installer:  # an install drive: its files are in the .iso part, the small boot part is no use here
            parts = [c for c in parts if c.get("fstype") == "iso9660"] or parts[:1]
        for part in parts:
            fs = part.get("fstype") or ""
            if fs in SKIP_FS:
                continue
            size = int(part.get("size") or 0)
            mounts = [m for m in part.get("mountpoints") or [] if m]
            label = (part.get("label") or "").strip()
            found.append({
                "device": part["path"], "disk": disk["path"], "label": label,
                "name": label or (f"{model} ({size_words(size)})" if model else size_words(size) + (" card" if kind == "card" else " drive")),
                "size": size, "used": int(part.get("fsused") or 0), "fs": fs, "mount": mounts[0] if mounts else "",
                "kind": kind, "model": model, "uuid": part.get("uuid") or "", "serial": (disk.get("serial") or "").strip(),
                "readOnly": bool(part.get("ro")) or fs in ("iso9660", "udf") or installer, "installer": installer,
            })
    return found


def mount(device):
    if not any(d["device"] == device for d in drives()):
        return say({"ok": False, "error": "That isn't a drive that was plugged in."})
    d = next(d for d in drives() if d["device"] == device)
    code, out, err = run("udisksctl", "mount", "-b", device)
    if code != 0:
        if "AlreadyMounted" in err:
            d = next((d for d in drives() if d["device"] == device), None)
            return say({"ok": True, "mount": d["mount"] if d else ""})
        note(f"mount {device} ({d['fs'] or 'no format'}, {d['name']}): {err or out or 'exit ' + str(code)}")
        return say({"ok": False, "error": friendly(err, "It couldn't be opened.", d["fs"])})
    where = out.split(" at ", 1)[1].rstrip(".") if " at " in out else ""
    say({"ok": True, "mount": where})


def unmount(device):
    code, _, err = run("udisksctl", "unmount", "-b", device)
    if code != 0 and "NotMounted" not in err:
        return say({"ok": False, "error": friendly(err, "It couldn't be closed.")})
    say({"ok": True})


def eject(disk):
    mine = [d for d in drives() if d["disk"] == disk]
    if not mine:
        return say({"ok": False, "error": "That drive isn't plugged in."})
    if any(d["mount"] for d in mine):  # the tags given to its files, kept on it (Files Plus)
        run("python3", os.path.join(os.path.dirname(os.path.abspath(__file__)), "files.py"), "cli", "drive-save", timeout=20)
    for d in mine:
        if d["mount"]:
            code, _, err = run("udisksctl", "unmount", "-b", d["device"])
            if code != 0 and "NotMounted" not in err:
                note(f"unmount {d['device']}: {err}")
                return say({"ok": False, "error": friendly(err, "It couldn't be closed.")})
    run("sync")
    code, _, err = run("udisksctl", "power-off", "-b", disk)
    # some card readers can't be powered off: unmounted is still safe to pull out
    say({"ok": True, "off": code == 0})


def friendly(err, fallback, fs=""):
    if "target is busy" in err or "DeviceBusy" in err:
        return "Something is still using it. Close the files and apps using the drive, then try again."
    if "NotAuthorized" in err or "not authorized" in err.lower():
        return "Permission wasn't given."
    if fs.lower() == "bitlocker":
        return "It's locked with BitLocker, Windows' drive lock. Unlock it in Windows, or turn BitLocker off there."
    if fs == "ntfs" and ("dirty" in err.lower() or "wrong fs type" in err.lower()):
        return "Windows left it marked as in use. Plug it into Windows and eject it safely there, then try again."
    if "unknown filesystem" in err.lower() or "wrong fs type" in err.lower() or "not a mountable" in err.lower():
        return f"This computer can't read how that drive is formatted{' (' + fs + ')' if fs else ''}."
    return fallback


def watch():
    """lsblk again whenever udev says a block device changed (and every 30 s, in case)."""
    last = None
    mon = None if os.environ.get("AWL_DRIVES_FAKE") else subprocess.Popen(
        ["udevadm", "monitor", "--udev", "--subsystem-match=block"], stdout=subprocess.PIPE, stderr=subprocess.DEVNULL)
    next_look = 0.0
    me = os.path.getmtime(os.path.abspath(__file__))
    while True:
        try:  # this file was updated: carry on with the new code
            if os.path.getmtime(os.path.abspath(__file__)) != me:
                if mon:
                    mon.kill()
                os.execv(sys.executable, [sys.executable, os.path.abspath(__file__), "watch"])
        except OSError:
            pass
        now = time.monotonic()
        if now >= next_look:
            found = drives()
            if found != last:
                say({"drives": found})
                last = found
            next_look = now + (2 if os.environ.get("AWL_DRIVES_FAKE") else 30)
        if mon is None:
            time.sleep(0.5)
            continue
        ready, _, _ = select.select([mon.stdout], [], [], max(0.1, next_look - time.monotonic()))
        if ready:
            if not mon.stdout.readline():
                return
            time.sleep(0.6)  # a drive comes with several events: read once they've settled
            while select.select([mon.stdout], [], [], 0)[0]:
                mon.stdout.readline()
            next_look = 0


if __name__ == "__main__":
    a = sys.argv[1:]
    if a[:1] == ["list"] or not a:
        say({"drives": drives()})
    elif a[:1] == ["watch"]:
        try:
            watch()
        except (KeyboardInterrupt, BrokenPipeError):
            pass
    elif a[:1] == ["mount"] and len(a) > 1:
        mount(a[1])
    elif a[:1] == ["unmount"] and len(a) > 1:
        unmount(a[1])
    elif a[:1] == ["eject"] and len(a) > 1:
        eject(a[1])
    else:
        print(__doc__.strip())
        sys.exit(2)
