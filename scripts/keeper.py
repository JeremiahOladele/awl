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
  inbox.pub      a public key: anyone can seal something with it, only the unlocked vault can open it
  incoming/      new passwords sealed that way, by Flare (`keeper.py drop`), waiting for the vault to be
                 unlocked: so a new password is kept at once, locked or not
Should awl ever be gone, `gpg -d key.gpg` with your password gives the key, and `gpg -d vault.gpg`
with that key the items, as JSON.

`keeper.py drop` takes one login as JSON on stdin (never on the command line, where other programs could
see it): {"site", "user", "secret", "name", "ref": its own mark, the same if it's sent again corrected,
"only": "update" to change one that's kept but not add one}. Answers {"kept": true}, {"none": true} (no
vault) or {"later": true} (a vault not unlocked since it has an inbox). A password it replaces is kept
beside the new one ("before"), should the site never have taken the new one.

Commands in: {"do": "status" | "create" | "unlock" | "lock" | "add" | "edit" | "remove" | "reveal" |
"copy" | "password" | "suggest" | "touch", ...}. Out: {"state": {...}}, {"items": [...]} (never the secrets),
{"revealed": {"id", "secret"}}, {"recovery": code}, {"note": text}, {"error": text}.

Test hooks: AWL_KEEPER_DIR (where the files are), AWL_KEEPER_COPY (a file copies go to, not the
clipboard), AWL_KEEPER_IDLE (seconds before it locks on its own), AWL_KEEPER_FAST=1 (quick
password slowing, for tests only).
"""
import base64
import contextlib
import glob
import json
import os
import queue
import re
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
INBOX, INCOMING = (os.path.join(DIR, n) for n in ("inbox.pub", "incoming"))
IDLE = float(os.environ.get("AWL_KEEPER_IDLE") or 300)  # locks itself after 5 minutes without use
COPY_FOR = 30  # a copied secret is taken off the clipboard after this many seconds
ALPHABET = "ABCDEFGHJKLMNPQRSTUVWXYZ23456789"  # no 0/O or 1/I to mix up
# The password's key is slowed on purpose: about a second to try each guess (the most GnuPG allows)
SLOW = ["--s2k-mode", "3", "--s2k-digest-algo", "SHA512", "--s2k-count",
        "65536" if os.environ.get("AWL_KEEPER_FAST") == "1" else "65011712"]
QUICK = ["--s2k-mode", "3", "--s2k-digest-algo", "SHA512", "--s2k-count", "65536"]  # a random key needs no slowing

lock = threading.RLock()
vault = {"key": None, "items": [], "used": 0.0, "must_change": False, "code": "", "inbox": None}  # code: a new recovery code, until you've noted it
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
                "hasSecret": bool(i.get("secret")), "before": len(i.get("before", [])), "updated": i.get("updated", 0)}
               for i in sorted(vault["items"], key=lambda i: i.get("name", "").lower())])


def recovery_code():
    raw = "".join(secrets.choice(ALPHABET) for _ in range(20))
    return "-".join(raw[i:i + 5] for i in range(0, 20, 5))


def plain_code(code):
    return "".join(c for c in code.upper() if c.isalnum())


def save():
    data = json.dumps({"items": vault["items"], "inbox": vault["inbox"]}).encode()
    write(VAULT, seal(data, key_text()))


def key_text():
    return base64.b64encode(bytes(vault["key"])).decode()


def forget():
    """Locked: the key and the items out of this program's memory."""
    k = vault["key"]
    if isinstance(k, bytearray):
        for i in range(len(k)):
            k[i] = 0
    vault.update(key=None, items=[], must_change=False, code="", inbox=None)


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
    ready_inbox()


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
    held = json.loads(data)
    vault.update(key=key, items=held.get("items", []), inbox=held.get("inbox"), used=time.monotonic())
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
    ready_inbox()
    collect()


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
            keep_before(i, new["secret"])
            i.update(new, updated=int(time.time()))
            save()
            return items()
    say(error="That item is gone.")


def remove(iid):
    vault["items"] = [i for i in vault["items"] if i["id"] != iid]
    save()
    items()
    state()


# ---------------------------------------------------------------- new passwords, from Flare
@contextlib.contextmanager
def own_gpg():
    """gpg in a folder made for this one job, in memory, and gone after it."""
    home = tempfile.mkdtemp(prefix="awl-keeper-in-", dir=os.environ.get("XDG_RUNTIME_DIR") or tempfile.gettempdir())

    def run(args, data=b""):
        p = subprocess.run(["gpg", "--homedir", home, "--batch", "--yes", "--quiet", "--no-tty", "--pinentry-mode", "loopback",
                            "--passphrase", "", "--trust-model", "always"] + args, input=data, capture_output=True, timeout=60)
        return p.stdout if p.returncode == 0 else None
    try:
        yield run
    finally:
        subprocess.run(["gpgconf", "--homedir", home, "--kill", "all"], capture_output=True, timeout=10)
        shutil.rmtree(home, ignore_errors=True)


def ready_inbox():
    """The vault's own pair of keys: the private one stays in the vault, the public one lies beside it.
    Put back if it isn't the vault's any more, or what's dropped would go to someone else."""
    try:
        if not vault["inbox"]:
            with own_gpg() as run:
                run(["--quick-gen-key", "awl vault", "future-default", "default", "never"])
                public, private = run(["--armor", "--export"]), run(["--armor", "--export-secret-keys"])
            if not public or not private:
                return
            vault["inbox"] = {"public": public.decode(), "private": private.decode()}
            save()
        public = vault["inbox"]["public"].encode()
        if not os.path.exists(INBOX) or read(INBOX) != public:
            write(INBOX, public)
    except (OSError, subprocess.SubprocessError, RuntimeError) as e:
        say(error=f"New passwords from Flare can't be taken in: {e}")


def drop():
    """One login sealed for the vault, by another program (see the top)."""
    if not exists():
        return say(none=True)
    if not os.path.exists(INBOX):
        return say(later=True)
    d = json.loads(sys.stdin.read(100000))
    if not str(d.get("secret", "")):
        return say(error="There's no password in it.")
    with own_gpg() as run:
        sealed = run(["--recipient-file", INBOX, "--encrypt", "--output", "-"], json.dumps(d).encode())
    if not sealed:
        return say(error="GnuPG couldn't seal it.")
    os.makedirs(INCOMING, mode=0o700, exist_ok=True)
    write(os.path.join(INCOMING, f"{time.time_ns()}-{secrets.token_hex(4)}.gpg"), sealed)
    say(kept=True)


def collect():
    """What was dropped, into the vault. A file goes only once the vault holding it is saved."""
    files = sorted(glob.glob(os.path.join(glob.escape(INCOMING), "*.gpg")))
    if not files or not vault["inbox"]:
        return
    done, new = [], set()
    with own_gpg() as run:
        run(["--import"], vault["inbox"]["private"].encode())
        for f in files:
            data = run(["--decrypt", "--output", "-"], read(f))
            try:
                d = json.loads(data)
                if take_in({k: str(d.get(k, ""))[:400] for k in ("site", "user", "secret", "name", "ref", "only")}):
                    new.add(str(d.get("ref") or f))  # one sent twice, corrected, is one
            except (TypeError, ValueError, AttributeError):
                os.replace(f, f + ".bad")  # not sealed for this vault: not looked at again
                continue
            done.append(f)
    save()
    for f in done:
        os.remove(f)
    items()
    state()
    if new:
        say(note="A new password from Flare is in here now." if len(new) == 1 else f"{len(new)} new passwords from Flare are in here now.")


def keep_before(i, secret, ref=""):
    """The password an item had, kept beside its new one (the last five)."""
    old = i.get("secret", "")
    if old and old != secret and "\n" not in old.strip():
        i["before"] = (i.get("before", []) + [{"secret": old, "when": i.get("updated", 0), "ref": ref}])[-5:]


def take_in(d):
    """One login: into the item for that site and user, or a new one. True if the vault changed."""
    now, ref = int(time.time()), d["ref"]

    def is_it(i):
        name, site = i.get("name", "").strip().lower(), d["site"].lower()
        plain = "\n" not in i.get("secret", "").strip()  # not a site's recovery codes
        here = i.get("site", "").lower() == site if i.get("site") else name in (site, site.split(".")[-2] if "." in site else site)
        return plain and here and i.get("user", "").strip().lower() == d["user"].strip().lower()
    item = next((i for i in vault["items"] if ref and i.get("ref") == ref), None)
    if item and item.get("user", "") != d["user"] and item.get("before") and item["before"][-1].get("ref") == ref:
        # it was first taken for another login of the site: that one has its own password back
        item["secret"] = item["before"].pop()["secret"]
        item.pop("ref", None)
        item = None
    item = item or next((i for i in vault["items"] if is_it(i)), None)
    if not item:
        if d["only"] == "update":
            return False
        item = {"id": secrets.token_hex(6), "name": d["name"].strip() or d["site"], "note": "", "user": "", "secret": ""}
        vault["items"].append(item)
    elif item.get("secret") == d["secret"] and item.get("user", "") == d["user"]:
        return False
    keep_before(item, d["secret"], ref)
    item.update(site=d["site"], user=d["user"], secret=d["secret"], updated=now)
    if ref:
        item["ref"] = ref
    return True


def suggestion():
    """A strong password that can still be read and typed: three groups of six, no lookalikes."""
    letters = "abcdefghijkmnpqrstuvwxyzABCDEFGHJKLMNPQRSTUVWXYZ23456789"
    while True:
        raw = "".join(secrets.choice(letters) for _ in range(18))
        if re.search("[a-z]", raw) and re.search("[A-Z]", raw) and re.search("[0-9]", raw):
            return "-".join(raw[i:i + 6] for i in range(0, 18, 6))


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
    if do == "suggest":
        return say(suggested=suggestion())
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
        if field == "before":
            old = i.get("before", [])
            return copy(old[-1]["secret"], "The password before") if old else say(error="There isn't one from before.")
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
            elif unlocked():  # something from Flare, meanwhile
                try:
                    collect()
                except Exception as e:  # noqa: BLE001
                    say(error=str(e))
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
    elif sys.argv[1:] == ["drop"]:
        try:
            drop()
        except Exception as e:  # noqa: BLE001
            say(error=str(e))
    else:
        print(__doc__.strip())
