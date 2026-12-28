#!/usr/bin/env python3
"""awl's Vault: passwords, PINs and recovery codes behind one vault password (the top-right panel).

Runs while the shell runs (`keeper.py serve`), reading one JSON command a line on stdin and answering
on stdout. Locked, the vault is only files encrypted by GnuPG (OpenPGP, AES-256), which no one can read
without the vault password, root and the terminal included. Unlocked, it lives in this program's
memory only, and locks again on its own after a few minutes without use.

On disk (~/.local/share/awl/keeper, only you can read it):
  vault.gpg      the items, encrypted with a random key
  key.gpg        that key, encrypted with your vault password (slowed down on purpose against guessing)
  recovery.gpg   that key again, encrypted with the recovery code shown once when the vault was made
Should awl ever be gone, `gpg -d key.gpg` with your password gives the key, and `gpg -d vault.gpg`
with that key the items, as JSON.

Commands in: {"do": "status" | "create" | "unlock" | "lock" | "add" | "edit" | "remove" | "reveal" |
"copy" | "password" | "touch", ...}. Out: {"state": {...}}, {"items": [...]} (never the secrets),
{"revealed": {"id", "secret"}}, {"recovery": code}, {"note": text}, {"error": text}.

Test hooks: AWL_KEEPER_DIR (where the files are), AWL_KEEPER_COPY (a file copies go to, not the
clipboard), AWL_KEEPER_IDLE (seconds before it locks on its own), AWL_KEEPER_FAST=1 (quick
password slowing, for tests only).
"""
import base64
import json
import os
import queue
import secrets
import shutil
import subprocess
import sys
import tempfile
import threading
import time

DIR = os.environ.get("AWL_KEEPER_DIR") or os.path.join(
    os.environ.get("XDG_DATA_HOME") or os.path.expanduser("~/.local/share"), "awl", "keeper")
VAULT, KEY, RECOVERY = (os.path.join(DIR, n) for n in ("vault.gpg", "key.gpg", "recovery.gpg"))
IDLE = float(os.environ.get("AWL_KEEPER_IDLE") or 300)  # locks itself after 5 minutes without use
COPY_FOR = 30  # a copied secret is taken off the clipboard after this many seconds
ALPHABET = "ABCDEFGHJKLMNPQRSTUVWXYZ23456789"  # no 0/O or 1/I to mix up
# The password's key is slowed on purpose: about a second to try each guess (the most GnuPG allows)
SLOW = ["--s2k-mode", "3", "--s2k-digest-algo", "SHA512", "--s2k-count",
        "65536" if os.environ.get("AWL_KEEPER_FAST") == "1" else "65011712"]
QUICK = ["--s2k-mode", "3", "--s2k-digest-algo", "SHA512", "--s2k-count", "65536"]  # a random key needs no slowing

lock = threading.RLock()
vault = {"key": None, "items": [], "used": 0.0, "must_change": False, "code": ""}  # code: a new recovery code, until you've noted it
tries = {"wrong": 0, "until": 0.0}
out_lock = threading.Lock()


def say(**m):
    with out_lock:
        sys.stdout.write(json.dumps(m) + "\n")
        sys.stdout.flush()


# ---------------------------------------------------------------- GnuPG
_home = {}


def gpg_home():
    """A GnuPG folder of its own, in memory (not your ~/.gnupg): only for this, and gone at logout."""
    if not _home.get("dir"):
        base = os.environ.get("XDG_RUNTIME_DIR") or tempfile.gettempdir()
        _home["dir"] = tempfile.mkdtemp(prefix="awl-keeper-gpg-", dir=base)
    return _home["dir"]


def gpg(args, data, passphrase):
    """Runs gpg with the passphrase on a pipe of its own (never on the command line, where other
    programs could see it). Returns its output, or None when it failed (a wrong passphrase)."""
    if not shutil.which("gpg"):
        raise RuntimeError("The vault needs GnuPG: sudo pacman -S gnupg")
    r, w = os.pipe()
    try:
        os.write(w, passphrase.encode() if isinstance(passphrase, str) else bytes(passphrase))
    finally:
        os.close(w)
    try:
        p = subprocess.run(["gpg", "--homedir", gpg_home(), "--batch", "--yes", "--quiet", "--no-tty",
                            "--pinentry-mode", "loopback", "--no-symkey-cache", "--passphrase-fd", str(r)] + args,
                           input=data, pass_fds=(r,), capture_output=True, timeout=60)
    finally:
        os.close(r)
    return p.stdout if p.returncode == 0 else None


def seal(data, passphrase, slow=False):
    out = gpg(["--symmetric", "--cipher-algo", "AES256"] + (SLOW if slow else QUICK) + ["--output", "-"], data, passphrase)
    if out is None:
        raise RuntimeError("GnuPG couldn't encrypt the vault.")
    return out


def unseal(data, passphrase):
    return gpg(["--decrypt", "--output", "-"], data, passphrase)


def write(path, data):
    os.makedirs(DIR, mode=0o700, exist_ok=True)
    os.chmod(DIR, 0o700)
    tmp = path + ".new"
    fd = os.open(tmp, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
    with os.fdopen(fd, "wb") as f:
        f.write(data)
        f.flush()
        os.fsync(f.fileno())
    if os.path.exists(path) and path == VAULT:
        os.replace(path, path + ".bak")  # the one before, in case this one is ever spoiled
    os.replace(tmp, path)


def read(path):
    with open(path, "rb") as f:
        return f.read()


# ---------------------------------------------------------------- the vault
def exists():
    return os.path.exists(KEY) and os.path.exists(VAULT)


def unlocked():
    return vault["key"] is not None


def state():
    say(state={"exists": exists(), "unlocked": unlocked(), "mustChange": vault["must_change"],
               "gpg": bool(shutil.which("gpg")), "count": len(vault["items"]) if unlocked() else 0})


def items():
    say(items=[{"id": i["id"], "name": i.get("name", ""), "user": i.get("user", ""), "note": i.get("note", ""),
                "lines": len([x for x in i.get("secret", "").splitlines() if x.strip()]),
                "hasSecret": bool(i.get("secret")), "updated": i.get("updated", 0)}
               for i in sorted(vault["items"], key=lambda i: i.get("name", "").lower())])


def recovery_code():
    raw = "".join(secrets.choice(ALPHABET) for _ in range(20))
    return "-".join(raw[i:i + 5] for i in range(0, 20, 5))


def plain_code(code):
    return "".join(c for c in code.upper() if c.isalnum())


def save():
    data = json.dumps({"items": vault["items"]}).encode()
    write(VAULT, seal(data, key_text()))


def key_text():
    return base64.b64encode(bytes(vault["key"])).decode()


def forget():
    """Locked: the key and the items out of this program's memory."""
    k = vault["key"]
    if isinstance(k, bytearray):
        for i in range(len(k)):
            k[i] = 0
    vault.update(key=None, items=[], must_change=False, code="")


def create(password):
    if exists():
        return say(error="There's already a vault.")
    if len(password) < 8:
        return say(error="Use at least 8 characters for the vault password.")
    key = bytearray(secrets.token_bytes(32))
    code = recovery_code()
    vault.update(key=key, items=[], used=time.monotonic(), must_change=False)
    text = key_text().encode()
    write(KEY, seal(text, password, slow=True))
    write(RECOVERY, seal(text, plain_code(code), slow=True))
    save()
    vault["code"] = code
    say(recovery=code)
    state()
    items()


def open_with(key_file, secret):
    try:
        text = unseal(read(key_file), secret)
    except OSError:
        return False
    if text is None:
        return False
    key = bytearray(base64.b64decode(text))
    data = unseal(read(VAULT), base64.b64encode(bytes(key)).decode())
    if data is None:
        raise RuntimeError("The vault file is spoiled; vault.gpg.bak holds the one before.")
    vault.update(key=key, items=json.loads(data).get("items", []), used=time.monotonic())
    return True


def unlock(password="", recovery=""):
    if not exists():
        return say(error="There's no vault yet.")
    wait = tries["until"] - time.monotonic()
    if wait > 0:
        return say(error=f"Too many wrong tries. Try again in {int(wait) + 1} seconds.")
    ok = open_with(RECOVERY, plain_code(recovery)) if recovery else open_with(KEY, password)
    if not ok:
        tries["wrong"] += 1
        if tries["wrong"] >= 5:
            tries.update(wrong=0, until=time.monotonic() + 60)
        return say(error="That isn't the recovery code." if recovery else "That isn't the vault password.")
    tries["wrong"] = 0
    vault["must_change"] = bool(recovery)  # opened with the recovery code: a new password is set at once
    state()
    items()


def change_password(old, new):
    if not unlocked():
        return say(error="Unlock the vault first.")
    if not vault["must_change"]:
        try:
            ok = unseal(read(KEY), old) is not None
        except OSError:
            ok = False
        if not ok:
            return say(error="That isn't the vault password.")
    if len(new) < 8:
        return say(error="Use at least 8 characters for the vault password.")
    text = key_text().encode()
    write(KEY, seal(text, new, slow=True))
    if vault["must_change"]:  # the recovery code was used: a new one replaces it
        code = recovery_code()
        write(RECOVERY, seal(text, plain_code(code), slow=True))
        vault["code"] = code
        say(recovery=code)
    vault["must_change"] = False
    say(note="Vault password changed.")
    state()


def clean(item):
    return {k: str(item.get(k, ""))[:20000 if k == "secret" else 400] for k in ("name", "user", "secret", "note")}


def add(item):
    item = clean(item)
    if not item["name"].strip():
        return say(error="Give it a name, like the site or app it's for.")
    vault["items"].append(dict(item, id=secrets.token_hex(6), updated=int(time.time())))
    save()
    items()
    state()


def edit(iid, item):
    for i in vault["items"]:
        if i["id"] == iid:
            new = clean(item)
            if not new["name"].strip():
                return say(error="Give it a name, like the site or app it's for.")
            i.update(new, updated=int(time.time()))
            save()
            return items()
    say(error="That item is gone.")


def remove(iid):
    vault["items"] = [i for i in vault["items"] if i["id"] != iid]
    save()
    items()
    state()


def find(iid):
    return next((i for i in vault["items"] if i["id"] == iid), None)


def copy(text, what):
    """Onto the clipboard marked as secret (awl's clipboard history leaves it out), and off it again
    after 30 s if it's still there."""
    test = os.environ.get("AWL_KEEPER_COPY")
    if test:
        with open(test, "w") as f:
            f.write(text)
    else:
        if not shutil.which("wl-copy"):
            return say(error="Copying needs wl-clipboard.")
        subprocess.run(["wl-copy", "--sensitive"], input=text.encode(), timeout=10)

    def later():
        time.sleep(COPY_FOR)
        if test:
            try:
                with open(test) as f:
                    if f.read() == text:
                        os.unlink(test)
            except OSError:
                pass
            return
        try:
            now = subprocess.run(["wl-paste", "--no-newline"], capture_output=True, timeout=5).stdout
        except (OSError, subprocess.SubprocessError):
            return
        if now == text.encode():
            subprocess.run(["wl-copy", "--clear"], timeout=5)
    threading.Thread(target=later, daemon=True).start()
    say(note=f"{what} copied. It's taken off the clipboard in {COPY_FOR} seconds.")


def handle(m):
    do = m.get("do")
    if do == "status":
        return state()
    if do == "create":
        return create(str(m.get("password", "")))
    if do == "unlock":
        return unlock(str(m.get("password", "")), str(m.get("recovery", "")))
    if do == "lock":
        forget()
        return state()
    if not unlocked():
        return say(error="The vault is locked.")
    vault["used"] = time.monotonic()
    if do == "touch":
        return
    if do == "recovery-copy":  # the new recovery code, while it's shown
        return copy(vault["code"], "Recovery code") if vault["code"] else say(error="That code was already put away.")
    if do == "recovery-noted":
        vault["code"] = ""
        return
    if do == "password":
        return change_password(str(m.get("old", "")), str(m.get("new", "")))
    if vault["must_change"]:
        return say(error="Choose a new vault password first.")
    if do == "list":
        return items()
    if do == "add":
        return add(m.get("item") or {})
    if do == "edit":
        return edit(str(m.get("id", "")), m.get("item") or {})
    if do == "remove":
        return remove(str(m.get("id", "")))
    i = find(str(m.get("id", "")))
    if not i:
        return say(error="That item is gone.")
    if do == "reveal":
        return say(revealed={"id": i["id"], "secret": i.get("secret", "")})
    if do == "copy":
        field = m.get("field", "secret")
        if field == "user":
            return copy(i.get("user", ""), "Username")
        if field == "line":  # one of several codes
            lines = [x.strip() for x in i.get("secret", "").splitlines() if x.strip()]
            n = int(m.get("line", 0))
            return copy(lines[n], "Code") if 0 <= n < len(lines) else say(error="That code is gone.")
        return copy(i.get("secret", ""), "Codes" if "\n" in i.get("secret", "").strip() else "Password")
    say(error=f"Unknown: {do}")


def serve():
    say(ready=True)
    state()
    # lines are read on their own (two commands sent at once both arrive), and the wait for the
    # next one is cut short to look at the time: not used for a while, the vault locks
    lines = queue.Queue()

    def reader():
        for got in sys.stdin:
            lines.put(got)
        lines.put(None)
    threading.Thread(target=reader, daemon=True).start()
    while True:
        try:
            line = lines.get(timeout=5)
        except queue.Empty:
            line = ""
        with lock:
            if unlocked() and time.monotonic() - vault["used"] > IDLE:  # not used for a while: locked
                forget()
                say(note="The vault locked itself.")
                state()
        if line is None:
            break
        if not line:
            continue
        try:
            m = json.loads(line)
        except ValueError:
            continue
        with lock:
            try:
                handle(m)
            except Exception as e:  # noqa: BLE001  one bad command doesn't end the vault
                say(error=str(e))
    forget()
    home = _home.get("dir")
    if home:
        subprocess.run(["gpgconf", "--homedir", home, "--kill", "all"], capture_output=True, timeout=10)
        shutil.rmtree(home, ignore_errors=True)


if __name__ == "__main__":
    if sys.argv[1:] == ["serve"]:
        serve()
    else:
        print(__doc__.strip())
