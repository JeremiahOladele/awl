#!/usr/bin/env python3
"""Your KDE Wallet (the keyring: saved passwords, Wi-Fi keys, app logins), opened by awl's own card.

Logging in with your password opens the wallet by itself: the login screen's pam_kwallet5 turns the
password into the wallet's key and starts the wallet (ksecretd) with it. A fingerprint gives no
password, so the wallet starts locked, and later asks with KDE's own box. awl's card (WalletAsk.qml)
asks first, in awl's look, checks the password with the system's login rules, and then this does what
pam_kwallet5 does: the same key (PBKDF2-SHA512 of the password with the wallet's salt, 50000 rounds,
56 bytes) handed to a new ksecretd through a pipe, and the session's environment through a socket.
The new one takes over from the locked one (ksecretd replaces the running wallet when started this
way). Nothing in the wallet's files is changed, and a wrong key only leaves it locked.

  wallet.py status   {"locked": true/false} for the wallet the apps use, or {"error": ...}
  wallet.py open     the password on stdin (never in arguments or the environment): opens it, then
                     {"ok": true} once it says it's open, or {"error": ...}

AWL_WALLET_PROGRAM is the wallet program to start (default /usr/bin/ksecretd), for tests.
"""
import hashlib
import json
import os
import socket
import subprocess
import sys
import tempfile
import time

HOME = os.path.expanduser("~")
DATA = os.environ.get("XDG_DATA_HOME") or os.path.join(HOME, ".local", "share")
SALT = os.path.join(DATA, "kwalletd", "kdewallet.salt")
PROGRAM = os.environ.get("AWL_WALLET_PROGRAM") or "/usr/bin/ksecretd"
COLLECTION = "/org/freedesktop/secrets/aliases/default"


def locked():
    """True, False, or None when the wallet can't be asked."""
    try:
        got = subprocess.run(["busctl", "--user", "--json=short", "get-property", "org.freedesktop.secrets", COLLECTION,
                              "org.freedesktop.Secret.Collection", "Locked"],
                             capture_output=True, text=True, timeout=20, stdin=subprocess.DEVNULL)
        if got.returncode != 0:
            return None
        return bool(json.loads(got.stdout)["data"])
    except (OSError, subprocess.SubprocessError, ValueError, KeyError):
        return None


def key(password):
    with open(SALT, "rb") as f:
        salt = f.read()
    return hashlib.pbkdf2_hmac("sha512", password, salt, 50000, 56)


def open_wallet(password):
    if not os.path.exists(SALT):
        return {"error": "No wallet was found to open."}
    if locked() is False:
        return {"ok": True, "already": True}
    hashed = key(password)
    run = os.environ.get("XDG_RUNTIME_DIR") or tempfile.gettempdir()
    path = os.path.join(run, f"awl-wallet-{os.getpid()}.socket")
    try:
        os.unlink(path)
    except FileNotFoundError:
        pass
    listener = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
    listener.bind(path)
    os.chmod(path, 0o600)
    listener.listen(1)
    read, write = os.pipe()
    try:
        subprocess.Popen([PROGRAM, "--pam-login", str(read), str(listener.fileno())],
                         pass_fds=(read, listener.fileno()), start_new_session=True,
                         env=dict(os.environ, PAM_KWALLET5_LOGIN=path),
                         stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    except OSError:
        return {"error": "The wallet couldn't be started."}
    finally:
        os.close(read)
        listener.close()
    try:
        os.write(write, hashed)
    finally:
        os.close(write)
    # The environment, as pam_kwallet_init sends it at login: the wallet waits for it before it starts
    try:
        with socket.socket(socket.AF_UNIX, socket.SOCK_STREAM) as s:
            s.settimeout(10)
            for _ in range(50):
                try:
                    s.connect(path)
                    break
                except OSError:
                    time.sleep(0.1)
            s.sendall("".join(f"{k}={v}\n" for k, v in os.environ.items() if "\n" not in v and k != "PAM_KWALLET5_LOGIN").encode())
    except OSError:
        pass
    finally:
        try:
            os.unlink(path)
        except FileNotFoundError:
            pass
    for _ in range(40):
        time.sleep(0.25)
        if locked() is False:
            return {"ok": True}
    return {"error": "The wallet didn't open. Its password may not be your login password."}


def main(argv):
    what = argv[1] if len(argv) > 1 else ""
    if what == "status":
        state = locked()
        return {"error": "The wallet can't be reached."} if state is None else {"locked": state}
    if what == "open":
        password = sys.stdin.buffer.readline().rstrip(b"\n")
        if not password:
            return {"error": "No password was given."}
        return open_wallet(password)
    return {"error": "Use: wallet.py status, or wallet.py open (the password on stdin)"}


if __name__ == "__main__":
    print(json.dumps(main(sys.argv)), flush=True)
