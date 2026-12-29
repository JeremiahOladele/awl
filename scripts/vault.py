#!/usr/bin/env python3
"""Vaults: encrypted folders (gocryptfs). Locked, a vault is only scrambled files; open, it's an
ordinary folder at ~/Vaults/NAME. Each opens one way:

    key     with a key drive plugged in (Drive Manager): the vault's password is a long random secret
            kept on the drive, so without the drive it can't be opened, even by someone with the disk.
    finger  with your fingerprint: the password is a long random secret kept in your keyring (which
            your login opens), handed over only after the fingerprint reader says it's you.
    code    with a code of 4 or more digits. Low security: it keeps out someone using your computer,
            but someone who copies the vault could try every code. Not for really important files.

Every vault also gets a recovery code, shown once when it's made, that opens it if the key drive is
lost or the fingerprint reader breaks.

    vault.py list                      the vaults: {"vaults": [...]}
    vault.py make NAME HOW [KEYID]     stdin: the code (for "code"). Prints {"ok", "id", "recovery"}
    vault.py open ID [recover]         stdin: the code, or the recovery code with "recover"
    vault.py lock ID [force]           force: even with files in it still open (they stay readable
                                       to the apps that have them open until closed)
    vault.py lock-all [force] / lock-gone (the key vaults whose key drive was pulled out)
    vault.py add ID PATH...            moves files into the vault (open)
    vault.py take ID [PATH...]         moves files out of the vault (open) back to the folder each came
                                       from (or the home folder); no PATH: everything in it
    vault.py delete ID                 the vault and everything in it, for good (it must be locked)

AWL_VAULTS: a folder used in place of ~/Vaults; AWL_VAULT_DATA in place of ~/.local/share/awl/vaults
(for tests). Passwords never go on a command line: they're handed over on stdin.
"""
import json
import os
import re
import secrets
import shutil
import subprocess
import sys
import time

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import drivetool as dt  # noqa: E402
import drives as dv  # noqa: E402

HOME = os.path.expanduser("~")
TOP = os.environ.get("AWL_VAULTS") or os.path.join(HOME, "Vaults")
DATA = os.environ.get("AWL_VAULT_DATA") or os.path.join(os.environ.get("XDG_DATA_HOME") or os.path.join(HOME, ".local/share"), "awl", "vaults")
LIST = os.path.join(os.environ.get("XDG_CONFIG_HOME") or os.path.join(HOME, ".config"), "awl", "vaults.json")
KEY_DIR = ".awl-vaults"  # on a key drive: one file per vault it opens
HOWS = ("key", "finger", "code")


def say(m):
    print(json.dumps(m, ensure_ascii=False), flush=True)


def fail(why, **more):
    say(dict({"ok": False, "error": why}, **more))
    sys.exit(1)


def vaults():
    try:
        with open(LIST) as f:
            return json.load(f).get("vaults", [])
    except (OSError, ValueError):
        return []


def save(items):
    os.makedirs(os.path.dirname(LIST), exist_ok=True)
    tmp = LIST + ".new"
    with open(os.open(tmp, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600), "w") as f:
        json.dump({"vaults": items}, f, indent=1)
    os.replace(tmp, LIST)


def find(vid):
    v = next((v for v in vaults() if v["id"] == vid), None)
    if not v:
        fail("There's no such vault.")
    return v


def mount_of(v):
    return os.path.join(TOP, v["folder"])


def is_open(v):
    return os.path.ismount(mount_of(v))


def run(cmd, stdin="", timeout=60):
    try:
        r = subprocess.run(cmd, input=stdin, capture_output=True, text=True, timeout=timeout)
        return r.returncode, r.stdout.strip(), r.stderr.strip()
    except (OSError, subprocess.SubprocessError) as e:
        return 1, "", str(e)


# ---------------------------------------------------------------------------- where each password is

def key_drive_mount(keyid):
    """Where the key drive with this key is, if it's plugged in (and checked to be the real one).
    Plugged in but not opened (drives aren't opened by themselves when that's turned off): opened."""
    k = next((k for k in dt.keys() if k["id"] == keyid), None)
    if k and keyid not in dt.present():
        for d in dv.drives():
            if not d["mount"] and d.get("uuid") == k.get("uuid"):
                with open(os.devnull, "w") as quiet:
                    out, sys.stdout = sys.stdout, quiet
                    try:
                        dv.mount(d["device"])
                    except SystemExit:
                        pass
                    finally:
                        sys.stdout = out
    if keyid not in dt.present():
        return ""
    for d in dv.drives():
        if k and d["mount"] and d.get("uuid") == k["uuid"]:
            return d["mount"]
    return ""


def secret_store(vid, name, secret):
    code, _, err = run(["secret-tool", "store", "--label", f"awl vault: {name}", "awl-vault", vid], stdin=secret)
    if code:
        fail("The keyring couldn't keep the vault's secret: " + (err or "is it running?"))


def secret_lookup(vid):
    code, out, _ = run(["secret-tool", "lookup", "awl-vault", vid])
    return out if code == 0 else ""


def finger_check():
    """Whether the fingerprint reader says it's you (it waits for a finger)."""
    code, out, err = run(["fprintd-verify"], timeout=30)
    text = (out + err).lower()
    if "no devices" in text or "no such device" in text:
        fail("There's no fingerprint reader.")
    if "no fingers enrolled" in text or "enrolled" in text and "no" in text:
        fail("No fingerprint is set up yet. Set one up first, then try again.")
    if code != 0 or "verify-match" not in text:
        fail("That finger didn't match.", tryAgain=True)


def code_password(v, code):
    if not re.fullmatch(r"\d{4,12}", code or ""):
        fail("The code is 4 to 12 digits.")
    return "awl:" + v.get("pepper", "") + ":" + code


def password_for(v, typed):
    if v["how"] == "key":
        where = key_drive_mount(v["key"])
        if not where:
            fail("Plug in its key drive" + (f" ({v.get('keyName')})" if v.get("keyName") else "") + ".", needsKey=True)
        try:
            with open(os.path.join(where, KEY_DIR, v["id"])) as f:
                return f.read().strip()
        except OSError:
            fail("That key drive doesn't have this vault's key on it any more. Use the recovery code.")
    if v["how"] == "finger":
        finger_check()
        secret = secret_lookup(v["id"])
        if not secret:
            fail("The keyring doesn't have this vault's secret: use the recovery code.")
        return secret
    return code_password(v, typed)


# ---------------------------------------------------------------------------- making, opening, locking

def folder_name(name):
    base = re.sub(r"[/\x00]", " ", name).strip()[:60] or "Vault"
    taken = {v["folder"] for v in vaults()}
    folder, n = base, 2
    while folder in taken or os.path.exists(os.path.join(TOP, folder)) and os.listdir(os.path.join(TOP, folder)):
        folder, n = f"{base} {n}", n + 1
    return folder


def make(name, how, keyid, typed):
    if how not in HOWS:
        fail("Pick how it opens: key drive, fingerprint or code.")
    if not shutil.which("gocryptfs"):
        fail("Vaults need gocryptfs.")
    vid = secrets.token_hex(6)
    v = {"id": vid, "name": name.strip()[:60] or "Vault", "how": how, "folder": folder_name(name), "made": time.time(),
         "pepper": secrets.token_hex(16)}
    if how == "key":
        where = key_drive_mount(keyid)
        if not where:
            fail("Plug in the key drive first.", needsKey=True)
        k = next(k for k in dt.keys() if k["id"] == keyid)
        v.update(key=keyid, keyName=k["name"])
        password = secrets.token_hex(32)
        try:
            os.makedirs(os.path.join(where, KEY_DIR), exist_ok=True)
            path = os.path.join(where, KEY_DIR, vid)
            with open(path + ".new", "w") as f:
                f.write(password)
                f.flush()
                os.fsync(f.fileno())
            os.replace(path + ".new", path)
        except OSError as e:
            fail(f"The key couldn't be saved on the drive: {e.strerror}.")
    elif how == "finger":
        password = secrets.token_hex(32)
        secret_store(vid, v["name"], password)
    else:
        password = code_password(v, typed)
    cipher = os.path.join(DATA, vid)
    os.makedirs(cipher, mode=0o700)
    code, _, err = run(["gocryptfs", "-init", "-q", "-scryptn", "17" if how == "code" else "16", cipher], stdin=password + "\n")
    if code:
        shutil.rmtree(cipher, ignore_errors=True)
        fail("The vault couldn't be made: " + (err.splitlines()[-1] if err else "gocryptfs stopped."))
    code, master, err = run(["gocryptfs-xray", "-dumpmasterkey", os.path.join(cipher, "gocryptfs.conf")], stdin=password + "\n")
    recovery = "-".join(re.findall(".{1,8}", master.strip().splitlines()[-1])) if code == 0 and master else ""
    v["cipher"] = cipher
    save(vaults() + [v])
    say({"ok": True, "id": vid, "folder": mount_of(v), "recovery": recovery})


def open_vault(vid, typed, recover=False):
    v = find(vid)
    where = mount_of(v)
    if is_open(v):
        return say({"ok": True, "folder": where, "already": True})
    os.makedirs(where, exist_ok=True)
    if os.listdir(where):
        fail(f"{where} isn't empty, so the vault can't open there. Move what's in it, then try again.")
    if recover:
        key = re.sub(r"[^0-9a-fA-F]", "", typed or "")
        if len(key) != 64:
            fail("A recovery code is 64 letters and numbers, in 8 groups.")
        code, _, err = run(["gocryptfs", "-q", "-masterkey=stdin", v["cipher"], where], stdin=key + "\n")
    else:
        code, _, err = run(["gocryptfs", "-q", v["cipher"], where], stdin=password_for(v, typed) + "\n")
    if code:
        try:
            os.rmdir(where)
        except OSError:
            pass
        if code == 12 or "password incorrect" in err.lower():
            fail("That code isn't right." if v["how"] == "code" and not recover else "That doesn't open it.", tryAgain=True)
        fail("It couldn't be opened: " + (err.splitlines()[-1] if err else f"gocryptfs stopped ({code})."))
    say({"ok": True, "folder": where})


def lock(vid, force=False, quiet=False):
    v = find(vid)
    where = mount_of(v)
    if is_open(v):
        code, _, err = run(["fusermount3", "-u"] + (["-z"] if force else []) + [where])
        if code:
            if quiet:
                return False
            fail("Something still has a file in it open. Close it, then lock it again.", busy=True)
    try:
        os.rmdir(where)
    except OSError:
        pass
    if not quiet:
        say({"ok": True})
    return True


def lock_all(force=False, only_gone=False):
    here = set(dt.present()) if only_gone else set()
    done, left = [], []
    for v in vaults():
        if not is_open(v) or (only_gone and (v["how"] != "key" or v.get("key") in here)):
            continue
        (done if lock(v["id"], force, quiet=True) else left).append(v["name"])
    say({"ok": not left, "locked": done, "busy": left})


# Where each file came from, kept inside the vault itself (so scrambled with it when it's locked):
# {name in the vault: the folder it was moved in from}
FROM = ".awl-came-from.json"
BIN = ".awl-bin"  # what was deleted in it (files.py): it stays in the vault when everything else is taken out
TAGS = ".awl-tags.json"  # the tags of the files in it (files.py)
OURS = (FROM, FROM + ".new", BIN, TAGS, TAGS + ".new")


def came_from(where):
    try:
        with open(os.path.join(where, FROM)) as f:
            return json.load(f)
    except (OSError, ValueError):
        return {}


def keep_came_from(where, kept):
    try:
        with open(os.path.join(where, FROM + ".new"), "w") as f:
            json.dump(kept, f)
        os.replace(os.path.join(where, FROM + ".new"), os.path.join(where, FROM))
    except OSError:
        pass


def free_name(folder, name):
    target = os.path.join(folder, name)
    n = 2
    while os.path.lexists(target):
        stem, ext = os.path.splitext(name)
        target = os.path.join(folder, f"{stem} ({n}){ext}")
        n += 1
    return target


def add(vid, paths):
    v = find(vid)
    if not is_open(v):
        fail("Open the vault first.")
    where = mount_of(v)
    moved, problems, came = [], [], {}
    for p in paths:
        p = os.path.abspath(os.path.expanduser(p))
        if p.startswith(where + "/") or p == where:
            continue
        target = free_name(where, os.path.basename(p))
        try:
            shutil.move(p, target)  # across filesystems: copied in, then the plain copy removed
            moved.append(target)
            came[os.path.basename(target)] = os.path.dirname(p)
        except OSError as e:
            problems.append(f"{os.path.basename(p)}: {e.strerror}")
    if came:
        keep_came_from(where, {**came_from(where), **came})
    say({"ok": not problems, "moved": moved, "error": "; ".join(problems)})


def take(vid, paths):
    """Out of the vault, back to where each came from (that folder, if it's still there; else home)."""
    v = find(vid)
    if not is_open(v):
        fail("Open the vault first.")
    where = mount_of(v)
    if not paths:
        paths = [os.path.join(where, n) for n in sorted(os.listdir(where)) if n not in OURS]
    kept = came_from(where)
    moved, problems = [], []
    for p in paths:
        p = os.path.abspath(os.path.expanduser(p))
        if not p.startswith(where + "/") or os.path.relpath(p, where).split(os.sep)[0] in OURS:
            continue
        top = os.path.relpath(p, where).split(os.sep)[0]  # a file in a folder in the vault goes where that folder came from
        back = kept.get(top) if top == os.path.basename(p) else None
        folder = back if back and os.path.isdir(back) and not back.startswith(TOP + "/") else HOME
        target = free_name(folder, os.path.basename(p))
        try:
            shutil.move(p, target)  # out of the vault: the scrambled copy goes with it
            moved.append(target)
            if top == os.path.basename(p):
                kept.pop(top, None)
        except OSError as e:
            problems.append(f"{os.path.basename(p)}: {e.strerror}")
    keep_came_from(where, kept)
    say({"ok": not problems, "moved": moved, "error": "; ".join(problems)})


def delete(vid):
    v = find(vid)
    if is_open(v):
        fail("Lock it first.")
    shutil.rmtree(v["cipher"], ignore_errors=True)
    if v["how"] == "finger":
        run(["secret-tool", "clear", "awl-vault", vid])
    elif v["how"] == "key":
        where = key_drive_mount(v.get("key", ""))
        if where:
            try:
                os.remove(os.path.join(where, KEY_DIR, vid))
            except OSError:
                pass
    save([x for x in vaults() if x["id"] != vid])
    say({"ok": True})


def listing():
    here = set(dt.present())
    out = []
    for v in vaults():
        out.append({"id": v["id"], "name": v["name"], "how": v["how"], "open": is_open(v), "folder": mount_of(v),
                    "keyName": v.get("keyName", ""), "key": v.get("key", ""), "keyIn": v["how"] == "key" and v.get("key") in here, "made": v["made"]})
    say({"vaults": out, "top": TOP, "keys": [{"id": k["id"], "name": k["name"], "plugged": k["id"] in here} for k in dt.keys()],
         "ready": bool(shutil.which("gocryptfs"))})


if __name__ == "__main__":
    a = sys.argv[1:]
    # only a code vault being made or opened, or the recovery code, reads what was typed (on stdin): a
    # key or fingerprint vault has nothing typed, and waiting for it hung its opening for ever
    wants = (a[:1] == ["make"] and a[2:3] == ["code"]) or (a[:1] == ["open"] and len(a) > 1 and (
        "recover" in a[2:] or next((v["how"] for v in vaults() if v["id"] == a[1]), "code") == "code"))
    typed = sys.stdin.readline().strip() if wants and not sys.stdin.isatty() else ""
    try:
        if a[:1] == ["list"] or not a:
            listing()
        elif a[:1] == ["make"] and len(a) > 2:
            make(a[1], a[2], a[3] if len(a) > 3 else "", typed)
        elif a[:1] == ["open"] and len(a) > 1:
            open_vault(a[1], typed, "recover" in a[2:])
        elif a[:1] == ["lock"] and len(a) > 1:
            lock(a[1], "force" in a[2:])
        elif a[:1] == ["lock-all"]:
            lock_all("force" in a[1:])
        elif a[:1] == ["lock-gone"]:
            lock_all(True, only_gone=True)
        elif a[:1] == ["add"] and len(a) > 2:
            add(a[1], a[2:])
        elif a[:1] == ["take"] and len(a) > 1:
            take(a[1], a[2:])
        elif a[:1] == ["delete"] and len(a) > 1:
            delete(a[1])
        else:
            print(__doc__.strip())
            sys.exit(2)
    except BrokenPipeError:
        pass
