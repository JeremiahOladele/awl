#!/usr/bin/env python3
"""Accounts: the services you sign in to once (Microsoft, GitHub, Google, from accounts-providers.json)
so that when an app asks you to sign in with one, a finger on the reader is all it takes.

How it works: you sign in to the service once in Flare, awl's browser, which stays signed in. When an
app wants you to sign in, it sends the browser to the service's sign-in page. Flare sees that the page
is a sign-in for an account here and holds it, and awl's shell asks you, in its own card that no app
can draw, whether that app may sign you in (Accounts.qml, AccountsAsk.qml). Your finger, or your
password, lets the page carry on, signed in already. Nothing here keeps a password: the sign-in
itself stays in Flare's profile, and this file only lists which accounts you have.

    accounts.py list                       {"accounts": [...], "providers": {...}}
    accounts.py add PROVIDER WHO           adds an account (WHO: its email or username); {"ok", "id"}
    accounts.py remove ID                  {"ok"}
    accounts.py match URL                  is URL a sign-in for an account here?
                                           {"provider", "account", "who", "kind": "signin"|"device"} or {}
    accounts.py set-codes ID               stdin: a Google app password. Checks it with Gmail, then keeps it
                                           in your keyring so codes can be read: {"ok"} or {"ok": false, "error"}
    accounts.py stop-codes ID              forgets it: {"ok"}
    accounts.py wait-code PROVIDER SINCE   during a sign-in you allowed: looks in Gmail, every few seconds
                                           for two minutes, for a sign-in code PROVIDER sent after SINCE
                                           (a Unix time). {"code", "provider", "from"} or {"code": ""}

Sign-in codes: the Gmail account's app password (Google › Security › App passwords, which needs
2-Step Verification on) is kept in the system keyring (the Secret Service), never in a file. Gmail
is read only while a sign-in you allowed is going on, only mail that came after it started, only
from the domains the service sends codes from (codeFrom), and only mail Gmail itself found to be
really from there (DMARC). Nothing is marked read, moved or deleted.

For tests only: AWL_ACCOUNTS_DATA, a folder used in place of ~/.local/share/awl; AWL_ACCOUNTS_KEYRING,
a file used in place of the keyring (plain text: never for a real password); AWL_ACCOUNTS_IMAP,
HOST:PORT of a plain (unencrypted) mail server used in place of Gmail.
"""
import email
import email.policy
import email.utils
import imaplib
import json
import os
import re
import secrets
import subprocess
import sys
import time
from html import unescape
from urllib.parse import urlsplit

HERE = os.path.dirname(os.path.abspath(__file__))
DATA = os.environ.get("AWL_ACCOUNTS_DATA") or os.path.join(
    os.environ.get("XDG_DATA_HOME") or os.path.expanduser("~/.local/share"), "awl")
FILE = os.path.join(DATA, "accounts.json")


def providers():
    with open(os.path.join(HERE, "accounts-providers.json")) as f:
        return {k: v for k, v in json.load(f).items() if not k.startswith("_")}


def load():
    try:
        with open(FILE) as f:
            return json.load(f).get("accounts", [])
    except (OSError, ValueError):
        return []


def save(accounts):
    os.makedirs(DATA, exist_ok=True)
    tmp = FILE + ".new"
    fd = os.open(tmp, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)  # only you can read which accounts you have
    with os.fdopen(fd, "w") as f:
        json.dump({"accounts": accounts}, f, indent=1)
    os.replace(tmp, FILE)


def match(url, accounts=None, provs=None):
    """The account a sign-in page is for: the first one of that service (one each, for now)."""
    accounts = load() if accounts is None else accounts
    provs = providers() if provs is None else provs
    try:
        u = urlsplit(url.strip())
    except ValueError:
        return {}
    if u.scheme not in ("http", "https"):
        return {}
    host, path = (u.hostname or "").lower(), u.path or "/"
    plain = f"{u.scheme}://{u.netloc.lower()}{u.path}".rstrip("/")
    for key, p in provs.items():
        kind = ""
        if any(plain == d.rstrip("/") or plain.startswith(d.rstrip("/") + "/") for d in p.get("device", [])):
            kind = "device"
        elif host in p.get("signinHosts", []) and any(a[1:] in path if a.startswith("*") else path.startswith(a) for a in p.get("authorize", [])):
            kind = "signin"
        if not kind:
            continue
        acc = next((a for a in accounts if a["provider"] == key), None)
        if acc:
            return {"provider": key, "name": p["name"], "account": acc["id"], "who": acc["who"], "kind": kind, "host": host}
    return {}


# ---- the keyring: one secret per account, filed by its id
def secret_store(acc, secret):
    test = os.environ.get("AWL_ACCOUNTS_KEYRING")
    if test:
        keep = _test_ring(test)
        keep[acc["id"]] = secret
        with open(test, "w") as f:
            json.dump(keep, f)
        return ""
    r = subprocess.run(["secret-tool", "store", "--label", f"awl Accounts: Gmail sign-in codes ({acc['who']})", "awl-account", acc["id"], "kind", "imap"],
                       input=secret, capture_output=True, text=True, timeout=60)
    return "" if r.returncode == 0 else (r.stderr.strip() or "The keyring didn't take it. Is it open?")


def secret_lookup(acc):
    test = os.environ.get("AWL_ACCOUNTS_KEYRING")
    if test:
        return _test_ring(test).get(acc["id"], "")
    r = subprocess.run(["secret-tool", "lookup", "awl-account", acc["id"], "kind", "imap"], capture_output=True, text=True, timeout=60)
    return r.stdout if r.returncode == 0 else ""


def secret_clear(acc):
    test = os.environ.get("AWL_ACCOUNTS_KEYRING")
    if test:
        keep = _test_ring(test)
        keep.pop(acc["id"], None)
        with open(test, "w") as f:
            json.dump(keep, f)
        return
    subprocess.run(["secret-tool", "clear", "awl-account", acc["id"], "kind", "imap"], capture_output=True, timeout=60)


def _test_ring(path):
    try:
        with open(path) as f:
            return json.load(f)
    except (OSError, ValueError):
        return {}


# ---- Gmail
def gmail(user, password):
    """A read-only look at the inbox. Gmail, or the test server in AWL_ACCOUNTS_IMAP."""
    test = os.environ.get("AWL_ACCOUNTS_IMAP")
    if test:
        host, port = test.rsplit(":", 1)
        m = imaplib.IMAP4(host, int(port), timeout=20)
    else:
        m = imaplib.IMAP4_SSL("imap.gmail.com", 993, timeout=20)  # checks Google's certificate
    m.login(user, password.strip().replace(" ", ""))  # app passwords are shown in groups of four
    m.select("INBOX", readonly=True)  # nothing gets marked read
    return m


def domain_ok(domain, allowed):
    domain = domain.lower().strip(".")
    return any(domain == a or domain.endswith("." + a) for a in allowed)


def really_from(msg, allowed):
    """Gmail's own finding (Authentication-Results) that the mail is from one of these domains:
    DMARC passed for the domain in From. A From line alone can be made up by anyone."""
    sender = email.utils.parseaddr(str(msg.get("From", "")))[1]
    domain = sender.rsplit("@", 1)[-1] if "@" in sender else ""
    if not domain or not domain_ok(domain, allowed):
        return ""
    # Only the topmost one, which Gmail adds as the mail arrives: one further down could be the sender's own
    res = str((msg.get_all("Authentication-Results") or [""])[0])
    if not re.match(r"\s*mx\.google\.com\s*;", res):
        return ""
    m = re.search(r"\bdmarc=pass\b[^;]*header\.from=([\w.-]+)", res)
    return sender if m and m.group(1).lower() == domain.lower() else ""


def code_in(msg):
    """The sign-in code in a mail: a number of 4 to 8 digits next to the word code, else one of
    6 to 8 digits on its own (Google writes them G-123456)."""
    subject = str(msg.get("Subject", ""))
    parts = []
    for part in msg.walk():
        kind = part.get_content_type()
        if kind in ("text/plain", "text/html"):
            try:
                text = part.get_content()
            except (LookupError, ValueError):
                continue
            if kind == "text/html":
                text = unescape(re.sub(r"(?s)<(style|script).*?</\1>|<[^>]+>", " ", text))
            parts.append(text)
    for text in [subject] + parts:
        text = re.sub(r"\s+", " ", text)
        m = re.search(r"(?i)\bcode\b[^0-9]{0,40}?\b(?:G-)?(\d{4,8})\b", text) or re.search(r"(?<![\d.,/:-])(?:G-)?(\d{6,8})(?![\d.,/:-])", text)
        if m:
            return m.group(1)
    return ""


def wait_code(provider, since, seconds=120):
    provs = providers()
    p = provs.get(provider)
    acc = next((a for a in load() if a["provider"] == "google" and a.get("codes")), None)
    if not p or not acc or not p.get("codeFrom"):
        return {"code": ""}
    password = secret_lookup(acc)
    if not password:
        return {"code": "", "error": "The Gmail app password isn't in the keyring."}
    end = time.time() + seconds
    seen = set()
    m = None
    while time.time() < end:
        try:
            if m is None:
                m = gmail(acc["who"], password)
            else:
                m.noop()
            day = time.strftime("%d-%b-%Y", time.gmtime(since - 86400))
            for frm in p["codeFrom"]:
                typ, data = m.search(None, "SINCE", day, "FROM", f'"{frm}"')
                ids = (data[0] or b"").split()[-10:] if typ == "OK" else []
                for i in reversed(ids):
                    if i in seen:
                        continue
                    seen.add(i)
                    typ, got = m.fetch(i, "(INTERNALDATE BODY.PEEK[])")
                    if typ != "OK" or not got or not isinstance(got[0], tuple):
                        continue
                    when = imaplib.Internaldate2tuple(got[0][0])
                    if not when or time.mktime(when) < since - 30:
                        continue  # from before this sign-in
                    msg = email.message_from_bytes(got[0][1], policy=email.policy.default)
                    sender = really_from(msg, p["codeFrom"])
                    code = code_in(msg) if sender else ""
                    if code:
                        try:
                            m.logout()
                        except Exception:
                            pass
                        return {"code": code, "provider": provider, "from": sender}
        except (imaplib.IMAP4.error, OSError) as e:
            m = None
            if "AUTHENTICATIONFAILED" in str(e) or "Invalid credentials" in str(e):
                return {"code": "", "error": "Gmail didn't take the app password."}
        time.sleep(4)
    try:
        if m:
            m.logout()
    except Exception:
        pass
    return {"code": ""}


def out(obj):
    print(json.dumps(obj), flush=True)


def main(argv):
    cmd = argv[1] if len(argv) > 1 else "list"
    if cmd == "list":
        out({"accounts": load(), "providers": providers()})
    elif cmd == "add" and len(argv) == 4:
        provs = providers()
        key, who = argv[2], argv[3].strip()
        if key not in provs:
            out({"ok": False, "error": "That service isn't one awl knows."})
            return
        if not who or len(who) > 200:
            out({"ok": False, "error": "Write the account's email or username."})
            return
        for a in load():
            if a["provider"] == key and a.get("codes"):
                secret_clear(a)
        accounts = [a for a in load() if a["provider"] != key]  # one each, for now: a new one takes its place
        acc = {"id": secrets.token_hex(8), "provider": key, "who": who, "added": int(time.time())}
        save(accounts + [acc])
        out({"ok": True, "id": acc["id"]})
    elif cmd == "remove" and len(argv) == 3:
        for a in load():
            if a["id"] == argv[2] and a.get("codes"):
                secret_clear(a)  # its app password goes with it
        save([a for a in load() if a["id"] != argv[2]])
        out({"ok": True})
    elif cmd == "match" and len(argv) == 3:
        out(match(argv[2]))
    elif cmd == "set-codes" and len(argv) == 3:
        accounts = load()
        acc = next((a for a in accounts if a["id"] == argv[2] and a["provider"] == "google"), None)
        password = sys.stdin.readline().strip()  # one line: Settings writes it and keeps the pipe open
        if not acc:
            out({"ok": False, "error": "Codes are read from a Google (Gmail) account."})
            return
        if not password:
            out({"ok": False, "error": "Paste the app password Google gave you."})
            return
        try:
            gmail(acc["who"], password).logout()
        except (imaplib.IMAP4.error, OSError) as e:
            bad = "AUTHENTICATIONFAILED" in str(e) or "Invalid credentials" in str(e) or "LOGIN failed" in str(e)
            out({"ok": False, "error": "Gmail didn't take it: check it's an app password for " + acc["who"] + "." if bad
                 else "Gmail couldn't be reached: " + str(e)[:120]})
            return
        err = secret_store(acc, password)
        if err:
            out({"ok": False, "error": err})
            return
        acc["codes"] = True
        save(accounts)
        out({"ok": True})
    elif cmd == "stop-codes" and len(argv) == 3:
        accounts = load()
        for a in accounts:
            if a["id"] == argv[2]:
                secret_clear(a)
                a.pop("codes", None)
        save(accounts)
        out({"ok": True})
    elif cmd == "wait-code" and len(argv) == 4:
        out(wait_code(argv[2], float(argv[3])))
    else:
        out({"ok": False, "error": "Unknown: " + " ".join(argv[1:])})


if __name__ == "__main__":
    main(sys.argv)
