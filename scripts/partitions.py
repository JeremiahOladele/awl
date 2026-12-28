#!/usr/bin/env python3
"""Drive Manager's partitions: every disk, the computer's own too, as its parts and the free space
between them, and what can be done with each. udisks does the work (asking for your password on the
computer's own disk); adding space to CachyOS's own filesystem (btrfs) is done as root with pkexec,
by this same file ("root-join", "root-grow"), which checks again what it's given.

    partitions.py layout                    {"disks": [...]}: each disk with a map of parts and free space
    partitions.py delete DEVICE             removes a part (never one in use, nor CachyOS, /home or what starts the computer)
    partitions.py new DISK START SIZE FS NAME
                                            a new part in free space (START, SIZE in bytes), formatted FS: ext4, btrfs, exfat, vfat, ntfs
    partitions.py format DEVICE FS NAME     formats a part again (everything on it goes)
    partitions.py resize DEVICE SIZE        grows a part into the free space after it, or shrinks it (its filesystem too)
    partitions.py join DISK START SIZE      a new part in free space, added to CachyOS's own filesystem: its space grows by that much

Each prints {"phase": ...} lines while it works, then {"ok": true, ...} or {"ok": false, "error"}.
Nothing is done that the layout doesn't allow ("can" of each part and free space), and the checks
are made again here, at the time, not taken from what the window last saw.

AWL_PARTS_FAKE: a JSON file standing in for the computer ({"blockdevices": lsblk's flat list,
"efi": efibootmgr's output, "swaps": [devices]}); nothing real is done, what would be is written to
that file + ".log".
"""
import json
import os
import re
import subprocess
import sys

FAKE = os.environ.get("AWL_PARTS_FAKE", "")
SECTOR = 512                 # lsblk's START is always in 512-byte sectors
MIB = 1 << 20
ALIGN = MIB                  # parts start on a whole MiB
SMALLEST_FREE = 64 * MIB     # less free space than this isn't shown
JOIN_NAME = "CachyOS (more space)"   # the GPT name a part made to add to CachyOS gets: root-join takes only those
LINUX_DATA = "0fc63daf-8483-4772-8e79-3d69d8477de4"
MS_DATA = "ebd0a0a2-b9e5-4433-87c0-68b6b72699c7"
FS = {  # name, GPT type, MBR type, what it's good for
    "ext4": ("ext4", LINUX_DATA, "0x83", "For Linux. Windows and Macs can't read it."),
    "btrfs": ("btrfs", LINUX_DATA, "0x83", "For Linux, like CachyOS's own: snapshots and compression."),
    "exfat": ("exFAT", MS_DATA, "0x07", "Works on Windows, Mac and Linux. Big files are fine."),
    "vfat": ("FAT32", MS_DATA, "0x0c", "Works on almost anything. Files can't be over 4 GB."),
    "ntfs": ("NTFS", MS_DATA, "0x07", "For Windows. Needs ntfs-3g installed."),
}
# what udisks can resize, and when (Manager.CanResize): mounted or not
GROW = {"btrfs": "mounted", "ext4": "any", "vfat": "unmounted"}
SHRINK = {"btrfs": "mounted", "ext4": "unmounted", "vfat": "unmounted"}


def say(m):
    print(json.dumps(m, ensure_ascii=False), flush=True)


def fail(why):
    say({"ok": False, "error": why})
    sys.exit(1)


def log(what):
    with open(FAKE + ".log", "a") as f:
        f.write(what + "\n")


def run(*cmd, timeout=120):
    try:
        r = subprocess.run(cmd, capture_output=True, text=True, timeout=timeout)
        return r.returncode, r.stdout.strip(), r.stderr.strip()
    except (OSError, subprocess.SubprocessError) as e:
        return 1, "", str(e)


def fake_data():
    with open(FAKE) as f:
        return json.load(f)


def size_words(n):
    n = float(n)
    for unit in ("bytes", "KB", "MB", "GB", "TB"):
        if n < 1000 or unit == "TB":
            return (f"{n:.0f} {unit}" if unit in ("bytes", "KB", "MB") or n >= 100 else f"{n:.1f} {unit}")
        n /= 1000
    return ""


# ---------------------------------------------------------------------------- what's on each disk

def rows():
    if FAKE:
        return fake_data().get("blockdevices", [])
    code, out, _ = run("lsblk", "-J", "-b", "-l", "-o",
                       "PATH,PKNAME,TYPE,START,SIZE,FSTYPE,FSUSED,LABEL,PARTLABEL,PARTTYPE,PARTTYPENAME,PARTUUID,UUID,"
                       "MOUNTPOINTS,MODEL,VENDOR,TRAN,RM,HOTPLUG,PTTYPE,RO,PARTN")
    try:
        return json.loads(out).get("blockdevices", []) if code == 0 else []
    except ValueError:
        return []


def boot_entries():
    """{partuuid: [names of the firmware's boot entries on it]}, active ones only (efibootmgr)."""
    text = fake_data().get("efi", "") if FAKE else run("efibootmgr")[1]
    out = {}
    for line in text.splitlines():
        m = re.match(r"Boot[0-9A-Fa-f]{4}(\*?)\s+(.*?)\s+HD\(\d+,GPT,([0-9a-fA-F-]{36})", line)
        if m and m.group(1) == "*":
            out.setdefault(m.group(3).lower(), []).append(m.group(2).strip())
    return out


def swaps():
    if FAKE:
        return set(fake_data().get("swaps", []))
    try:
        with open("/proc/swaps") as f:
            return {l.split()[0] for l in f.read().splitlines()[1:] if l.split()}
    except OSError:
        return set()


def mounts_of(r):
    return [m for m in r.get("mountpoints") or [] if m]


def role_of(r, root_uuid, boots, swapped, system_disk):
    """What a part is for, in a word the window turns into a sentence."""
    mounts = mounts_of(r)
    ptype = (r.get("parttypename") or "").lower()
    entries = boots.get((r.get("partuuid") or "").lower(), [])
    if "/" in mounts or (root_uuid and r.get("uuid") == root_uuid):
        return "system"
    if r.get("path") in swapped:
        return "swap"
    if any(m in ("/boot", "/boot/efi", "/efi") for m in mounts) or any("windows" not in e.lower() for e in entries):
        return "boot"
    if any(m in ("/home", "/var", "/usr") for m in mounts):
        return "system"
    if entries:  # only Windows Boot Manager starts from it
        return "windows-boot"
    if "microsoft reserved" in ptype:
        return "windows-reserved"
    if "windows recovery" in ptype:
        return "windows-recovery"
    if system_disk and r.get("fstype") == "ntfs" and "microsoft basic data" in ptype:
        return "windows"
    return "data"


def layout():
    all_rows = rows()
    boots, swapped = boot_entries(), swaps()
    root = next((r for r in all_rows if "/" in mounts_of(r)), None)
    root_uuid = root.get("uuid") if root else ""
    root_fs = root.get("fstype") if root else ""
    out = []
    for d in all_rows:
        if d.get("type") != "disk" or not int(d.get("size") or 0):
            continue
        name = d["path"].rsplit("/", 1)[-1]
        if name.startswith(("zram", "loop", "sr", "ram")) and not FAKE:
            continue
        parts = sorted((r for r in all_rows if r.get("pkname") == name and r.get("type") == "part"), key=lambda r: int(r.get("start") or 0))
        size = int(d["size"])
        system_disk = any(mounts_of(p) and any(m in ("/", "/boot", "/home") for m in mounts_of(p)) for p in parts)
        table = (d.get("pttype") or "").lower()
        removable = bool(d.get("rm") or d.get("hotplug") or (d.get("tran") or "").lower() in ("usb", "mmc"))
        first = 2048 * SECTOR
        last = size - (34 * SECTOR if table == "gpt" else 0)  # GPT keeps a copy of its table at the end
        entries, at = [], first
        for p in parts:
            start = int(p.get("start") or 0) * SECTOR
            psize = int(p.get("size") or 0)
            if start - at >= SMALLEST_FREE:
                entries.append(free_entry(at, start - at))
            role = role_of(p, root_uuid, boots, swapped, system_disk)
            mounts = mounts_of(p)
            fs = p.get("fstype") or ""
            e = {"kind": "part", "device": p["path"], "number": int(p.get("partn") or 0), "start": start, "size": psize,
                 "fs": fs, "label": (p.get("label") or "").strip(), "name": (p.get("partlabel") or "").strip(),
                 "type": p.get("parttypename") or "", "mounts": mounts, "used": int(p.get("fsused") or 0), "role": role,
                 "boots": boots.get((p.get("partuuid") or "").lower(), [])}
            entries.append(e)
            at = max(at, start + psize)
        if table and last - at >= SMALLEST_FREE:
            entries.append(free_entry(at, last - at))
        if not table and not parts:
            entries.append(free_entry(first, last - first))
        # what can be done with each: decided here, checked again when it's asked for
        for i, e in enumerate(entries):
            after = entries[i + 1] if i + 1 < len(entries) else None
            if e["kind"] == "free":
                e["can"] = {"new": bool(table), "join": bool(table) and system_disk and root_fs == "btrfs"}
                continue
            busy = bool(e["mounts"]) or e["role"] in ("system", "boot", "swap")
            grow_room = after["size"] if after and after["kind"] == "free" else 0
            mounted = bool(e["mounts"])
            how = GROW.get(e["fs"])
            can_grow = grow_room > 0 and how is not None and (how == "any" or (how == "mounted") == mounted) and e["role"] != "boot"
            how = SHRINK.get(e["fs"])  # only parts holding files (not CachyOS, not what starts the computer, not Windows')
            can_shrink = how is not None and (how == "mounted") == mounted and e["role"] == "data"
            e["can"] = {"delete": not busy, "format": not busy, "grow": can_grow, "shrink": bool(can_shrink)}
            e["growTo"] = e["size"] + grow_room
            # the smallest it can go: what's in it, a tenth more, and a little room
            e["shrinkTo"] = min(e["size"], max(256 * MIB, int(e["used"] * 1.1) + 256 * MIB)) if e["used"] else min(e["size"], 256 * MIB)
            e["why"] = ("CachyOS runs from it" if e["role"] == "system" else "the computer starts from it" if e["role"] == "boot"
                        else "it's in use as swap" if e["role"] == "swap" else "it's open: close it first" if mounted else "")
        model = " ".join(x for x in ((d.get("vendor") or "").strip(), (d.get("model") or "").strip()) if x)
        out.append({"disk": d["path"], "model": model, "size": size, "table": table, "system": system_disk,
                    "removable": removable, "map": entries})
    return out


def free_entry(start, size):
    start2 = (start + ALIGN - 1) // ALIGN * ALIGN
    return {"kind": "free", "start": start2, "size": size - (start2 - start)}


def find(device=None, disk=None):
    for d in layout():
        if disk and d["disk"] == disk:
            return d, None
        for e in d["map"]:
            if device and e.get("device") == device:
                return d, e
    fail("That part isn't there any more. Look again.")


def free_at(d, start, size):
    """The free space a new part from START, SIZE bytes would go in, or stops."""
    for e in d["map"]:
        if e["kind"] == "free" and e["start"] <= start and start + size <= e["start"] + e["size"] + ALIGN:
            return e
    fail("That space isn't free.")


# ---------------------------------------------------------------------------- udisks, over D-Bus

def bus():
    from gi.repository import Gio
    return Gio.bus_get_sync(Gio.BusType.SYSTEM, None)


def obj(device):
    return "/org/freedesktop/UDisks2/block_devices/" + os.path.basename(device)


def call(path, iface, method, sig, args, timeout=3600):
    """A udisks call, allowed to ask for the password (the computer's own disk always does)."""
    from gi.repository import Gio, GLib
    try:
        return bus().call_sync("org.freedesktop.UDisks2", path, iface, method, GLib.Variant(sig, args), None,
                               Gio.DBusCallFlags.ALLOW_INTERACTIVE_AUTHORIZATION, timeout * 1000, None).unpack()
    except GLib.Error as e:
        msg = e.message
        if "NotAuthorized" in msg or "not authorized" in msg.lower():
            fail("Permission wasn't given.")
        if "Cancelled" in msg or "dismissed" in msg.lower():
            fail("Stopped: the password window was closed.")
        if "busy" in msg.lower():
            fail("Something is still using it. Close what's using it, then try again.")
        fail(msg.split(": ", 1)[-1][:240])


def opts(**kw):
    from gi.repository import GLib
    return {k.replace("_", "-"): GLib.Variant("b", v) if isinstance(v, bool) else GLib.Variant("s", str(v)) for k, v in kw.items()}


def device_of(path):
    """A udisks object path's /dev name."""
    from gi.repository import GLib
    v = bus().call_sync("org.freedesktop.UDisks2", path, "org.freedesktop.DBus.Properties", "Get",
                        GLib.Variant("(ss)", ("org.freedesktop.UDisks2.Block", "Device")), None, 0, 10000, None).unpack()[0]
    return bytes(v).rstrip(b"\0").decode()


def settle():
    if not FAKE:
        run("udevadm", "settle", timeout=30)


# ---------------------------------------------------------------------------- the work

def delete(device):
    d, e = find(device=device)
    if not e["can"]["delete"]:
        fail(f"It can't be removed: {e['why'] or 'it is in use'}.")
    say({"phase": "deleting"})
    if FAKE:
        log(f"delete {device}")
    else:
        call(obj(device), "org.freedesktop.UDisks2.Partition", "Delete", "(a{sv})", (opts(),))
        settle()
    say({"ok": True})


def fs_ok(fs):
    if fs not in FS:
        fail("Pick ext4, btrfs, exFAT, FAT32 or NTFS.")
    if fs == "ntfs" and not FAKE and not any(os.path.exists(p) for p in ("/usr/bin/mkfs.ntfs", "/usr/bin/mkntfs")):
        fail("NTFS needs ntfs-3g: sudo pacman -S ntfs-3g")


def format_opts(fs, name):
    o = {"label": name[:11].upper() if fs == "vfat" else name[:32]}
    if fs == "btrfs":
        o = {"label": name[:255]}
    return opts(**o, update_partition_type=True)


def new(disk, start, size, fs, name):
    fs_ok(fs)
    d, _ = find(disk=disk)
    start = (int(start) + ALIGN - 1) // ALIGN * ALIGN
    size = int(size) // ALIGN * ALIGN
    free = free_at(d, start, size)
    if not free["can"]["new"]:
        fail("A part can't be made here.")
    if size < 16 * MIB:
        fail("That's too small for a part.")
    size = min(size, free["start"] + free["size"] - start)
    ptype = FS[fs][1] if d["table"] == "gpt" else FS[fs][2]
    say({"phase": "making"})
    if FAKE:
        log(f"new {disk} start={start} size={size} type={ptype} fs={fs} name={name}")
        say({"ok": True, "device": disk + "-new"})
        return
    path = call(obj(disk), "org.freedesktop.UDisks2.PartitionTable", "CreatePartitionAndFormat", "(ttssa{sv}sa{sv})",
                (start, size, ptype, name if d["table"] == "gpt" else "", opts(), fs, format_opts(fs, name)))[0]
    settle()
    say({"ok": True, "device": device_of(path)})


def reformat(device, fs, name):
    fs_ok(fs)
    d, e = find(device=device)
    if not e["can"]["format"]:
        fail(f"It can't be formatted: {e['why'] or 'it is in use'}.")
    say({"phase": "formatting"})
    if FAKE:
        log(f"format {device} fs={fs} name={name}")
    else:
        call(obj(device), "org.freedesktop.UDisks2.Block", "Format", "(sa{sv})", (fs, format_opts(fs, name)))
        settle()
    say({"ok": True})


def resize(device, size):
    d, e = find(device=device)
    size = int(size) // ALIGN * ALIGN
    if size > e["size"]:
        if not e["can"]["grow"]:
            fail("It can't grow: there's no free space right after it, or its kind can't grow here.")
        size = min(size, e["growTo"])
        say({"phase": "growing"})
        if FAKE:
            log(f"grow {device} to {size}")
        else:
            call(obj(device), "org.freedesktop.UDisks2.Partition", "Resize", "(ta{sv})", (size, opts()))
            settle()
        if e["fs"] == "btrfs":  # its filesystem fills it: btrfs, which may span more parts, by this one's own number
            root_step("root-grow", device)
        elif e["fs"] and not FAKE:
            call(obj(device), "org.freedesktop.UDisks2.Filesystem", "Resize", "(ta{sv})", (0, opts()))
        elif e["fs"]:
            log(f"fs-grow {device}")
    elif size < e["size"]:
        if not e["can"]["shrink"]:
            fail("It can't be made smaller here" + (f": {e['why']}." if e["why"] else ": its kind can't shrink like this."))
        if size < e["shrinkTo"]:
            fail(f"It can't go below {size_words(e['shrinkTo'])}: what's in it needs the room.")
        say({"phase": "shrinking"})
        if FAKE:
            log(f"shrink {device} to {size}")
        else:  # the filesystem first, then the part around it
            call(obj(device), "org.freedesktop.UDisks2.Filesystem", "Resize", "(ta{sv})", (size, opts()))
            call(obj(device), "org.freedesktop.UDisks2.Partition", "Resize", "(ta{sv})", (size, opts()))
            settle()
    say({"ok": True})


def join(disk, start, size):
    d, _ = find(disk=disk)
    start = (int(start) + ALIGN - 1) // ALIGN * ALIGN
    size = int(size) // ALIGN * ALIGN
    free = free_at(d, start, size)
    if not free["can"]["join"]:
        fail("This space can't be added to CachyOS: it's only for free space on the disk CachyOS runs from.")
    size = min(size, free["start"] + free["size"] - start)
    say({"phase": "making"})
    if FAKE:
        log(f"new {disk} start={start} size={size} type={LINUX_DATA} name={JOIN_NAME} (no filesystem)")
        device = disk + "-new"
    else:
        path = call(obj(disk), "org.freedesktop.UDisks2.PartitionTable", "CreatePartition", "(ttssa{sv})",
                    (start, size, LINUX_DATA, JOIN_NAME, opts()))[0]
        settle()
        device = device_of(path)
    root_step("root-join", device)
    say({"ok": True, "device": device, "added": size})


def root_step(what, device):
    say({"phase": "asking"})
    if FAKE:
        log(f"pkexec {what} {device}")
        return
    code, out, err = run("pkexec", sys.executable, os.path.abspath(__file__), what, device, timeout=3600)
    if code == 126 or code == 127:
        fail("Permission wasn't given.")
    if code:
        try:
            fail(json.loads(out.splitlines()[-1]).get("error") or err)
        except (ValueError, IndexError):
            fail(err[-240:] or "It didn't work.")


# ---------------------------------------------------------------------------- as root (pkexec)

def root_join(device):
    """Adds a part made by `join` to the filesystem CachyOS runs from. Takes only a part named
    JOIN_NAME, with nothing on it, on the same disk as CachyOS, not in use."""
    d, e = find(device=device)
    rootdev = next((x for x in d["map"] if x.get("role") == "system" and "/" in x.get("mounts", [])), None)
    if not rootdev:
        fail("That part isn't on the disk CachyOS runs from.")
    if rootdev["fs"] != "btrfs":
        fail("CachyOS isn't on btrfs here.")
    if e["name"] != JOIN_NAME or e["mounts"] or e["role"] != "data":
        fail("That part wasn't made for this.")
    if FAKE:  # a stand-in computer: nothing real is touched
        log(f"btrfs device add -f {device} /")
        say({"ok": True})
        return
    code, sig, _ = run("blkid", "-p", "-o", "value", "-s", "TYPE", device)
    if sig and sig != "btrfs":  # an old filesystem's marks left where the new part is (Windows', say): cleared
        run("wipefs", "-a", device)
    code, out, err = run("btrfs", "device", "add", "-f", device, "/", timeout=600)
    if code:
        fail("btrfs couldn't add it: " + (err or out)[-200:])
    say({"ok": True})


def root_grow(device):
    """Its btrfs filesystem fills a part that just grew: by the part's own number in the filesystem."""
    _, e = find(device=device)
    if e["fs"] != "btrfs" or not e["mounts"]:
        fail("It isn't an open btrfs part.")
    if FAKE:
        log(f"btrfs filesystem resize max {e['mounts'][0]} ({device})")
        say({"ok": True})
        return
    code, out, _ = run("btrfs", "filesystem", "show", e["mounts"][0])
    devid = next((m.group(1) for m in re.finditer(r"devid\s+(\d+)\s.*?path\s+(\S+)", out) if m.group(2) == device), None)
    if not devid:
        fail("Its place in the filesystem couldn't be found.")
    code, out, err = run("btrfs", "filesystem", "resize", f"{devid}:max", e["mounts"][0], timeout=600)
    if code:
        fail("btrfs couldn't grow it: " + (err or out)[-200:])
    say({"ok": True})


if __name__ == "__main__":
    a = sys.argv[1:]
    try:
        if a[:1] == ["layout"]:
            say({"disks": layout(), "fs": {k: {"name": v[0], "about": v[3]} for k, v in FS.items()}})
        elif a[:1] == ["delete"] and len(a) > 1:
            delete(a[1])
        elif a[:1] == ["new"] and len(a) > 5:
            new(a[1], a[2], a[3], a[4], a[5])
        elif a[:1] == ["format"] and len(a) > 3:
            reformat(a[1], a[2], a[3])
        elif a[:1] == ["resize"] and len(a) > 2:
            resize(a[1], a[2])
        elif a[:1] == ["join"] and len(a) > 3:
            join(a[1], a[2], a[3])
        elif a[:1] == ["root-join"] and len(a) > 1 and (os.geteuid() == 0 or FAKE):
            root_join(a[1])
        elif a[:1] == ["root-grow"] and len(a) > 1 and (os.geteuid() == 0 or FAKE):
            root_grow(a[1])
        else:
            print(__doc__.strip())
            sys.exit(2)
    except BrokenPipeError:
        pass
