#!/usr/bin/env python3
"""awl's Mail (the top-right panel): your Gmail inbox on the desktop.

Uses the Gmail app password you gave Settings › Accounts for sign-in codes (kept in the keyring), over
Gmail's own IMAP: nothing goes through anyone else. A mail opened here is marked read. Throwaway mails
(sign-in codes, security alerts: `throwaway`) go to Gmail's bin 5 minutes after they're read, where
Gmail keeps them 30 days; anything that looks like a receipt, order or booking never does.

  mail.py list [N]   the newest N mails (30): {"account", "unread", "mails": [{uid, from, address,
                     subject, time, unread, link}]}, or {"error", "setup": true} with no Gmail set up
  mail.py read UID   one mail, marked read: {"uid", "from", "address", "to", "subject", "time", "text",
                     "link", "throwaway", "binAt"}
  mail.py tidy [codes] [promotions] [social]
                     to the bin: read throwaway mails 5 minutes on (codes, and when nothing is named), and
                     what Gmail filed under Promotions or Social as it comes, unless it looks like a
                     receipt or an order: {"binned": [{uid, subject, why}], "waiting"}

Test hooks (accounts.py's): AWL_ACCOUNTS_IMAP (a test server, host:port), AWL_ACCOUNTS_KEYRING,
AWL_ACCOUNTS_DATA.
"""
import email
import email.policy
import email.utils
import imaplib
import json
import os
import re
import sys
import time
from html.parser import HTMLParser
from urllib.parse import quote

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import accounts  # noqa: E402  the Gmail sign-in, kept by Settings › Accounts

BIN_AFTER = float(os.environ.get("AWL_MAIL_BIN_AFTER") or 300)  # seconds after it was read
STATE = os.path.join(os.environ.get("XDG_STATE_HOME") or os.path.expanduser("~/.local/state"), "awl", "mail-bin.json")

# ---------------------------------------------------------------- throwaway mails
# Mails worth keeping, whatever else they say: never binned
KEEP = re.compile(r"(?i)\b(receipt|invoice|order|purchase|paid|payment|refund|booking|reservation|ticket|itinerary|"
                  r"statement|bill|shipp(?:ed|ing)|deliver(?:y|ed)|tracking|subscription|contract|offer|interview|"
                  r"tax|bank|transfer|warranty|licen[cs]e key|gift card)\b")
# Sent by a machine, not a person: no-reply@, security@, accounts@, …
AUTOMATED = re.compile(r"(?i)(no.?reply|do.?not.?reply|notif|alert|security|account|verif|auth|login|sign.?in|otp|"
                       r"mailer|bounce|info|support|team|hello|service|help|acct)")
CODE_WORDS = re.compile(r"(?i)\b(code|verification|verify|one.?time|otp|passcode|pin|sign.?in|log.?in|login|confirm your|"
                        r"2.?step|two.?factor|2fa|magic link|security code)\b")
ALERT_WORDS = re.compile(r"(?i)(security alert|new sign.?in|new log.?in|sign.?in attempt|log.?in attempt|new device|"
                         r"signed in|logged in|was granted access|granted access|suspicious|unusual (?:activity|sign)|"
                         r"password (?:was )?(?:changed|reset)|recovery (?:email|phone)|2.?step verification (?:is )?(?:on|off)|"
                         r"app password (?:created|was)|someone (?:knows|has) your password|access from (?:a )?new|new (?:web or mobile )?device)")


def kind_of(msg, text=None):
    """"code" or "alert" for a throwaway mail from a machine, else "". `text`: its words, if fetched
    (then a receipt or an order mentioned in them keeps it too)."""
    subject = str(msg.get("Subject", ""))
    sender = email.utils.parseaddr(str(msg.get("From", "")))[1]
    if not AUTOMATED.search(sender.split("@")[0]) and not AUTOMATED.search(sender.split("@")[-1].split(".")[0]):
        return ""
    if KEEP.search(subject) or (text and KEEP.search(text[:3000])):
        return ""
    if ALERT_WORDS.search(subject):
        return "alert"
    if CODE_WORDS.search(subject) and (text is None or accounts.code_in(msg) or re.search(r"(?i)verify|confirm", text[:3000])):
        return "code"
    return ""


# Gmail's Promotions and Social tabs: what still stays, as Gmail files real orders there too
CAT_KEEP = re.compile(r"(?i)\b(receipt|invoice|order (?:#|no\.?|number|confirm\w*|has shipped|is on its way|delivered)|"
                      r"your order|order confirmation|payment (?:received|confirm\w*|failed)|refund|booking|reservation|"
                      r"itinerary|e-?ticket|shipped|delivered|tracking|password|security|verif\w*|code)\b")
CAT_KEEP_TEXT = re.compile(r"(?i)\b(receipt|invoice|order (?:#|no\.?|number)\s*:?\s*[A-Z0-9-]{4,}|order total|amount paid|"
                           r"transaction id|booking reference|confirmation (?:number|code))\b")


def worth_keeping(msg, text):
    return bool(CAT_KEEP.search(str(msg.get("Subject", ""))) or CAT_KEEP_TEXT.search(text[:4000]))


def load_state():
    try:
        with open(STATE) as f:
            return json.load(f)
    except (OSError, ValueError):
        return {}


def save_state(st):
    os.makedirs(os.path.dirname(STATE), exist_ok=True)
    tmp = STATE + ".new"
    with open(tmp, "w") as f:
        json.dump(st, f)
    os.replace(tmp, STATE)


def to_bin(m, uid):
    """Into Gmail's bin (kept there 30 days): its \\Trash label, whatever the bin is called in your
    language; another server's bin folder otherwise."""
    if gmail_ext(m):
        typ, _ = m.uid("STORE", uid, "+X-GM-LABELS", "(\\Trash)")
        return typ == "OK"
    typ, boxes = m.list()
    trash = next((re.search(rb'"([^"]+)"\s*$|(\S+)\s*$', b) for b in (boxes or []) if b and b"\\Trash" in b), None)
    if not trash:
        return False
    name = (trash.group(1) or trash.group(2)).decode()
    typ, _ = m.uid("MOVE", uid, f'"{name}"')
    return typ == "OK"


def out(obj):
    sys.stdout.write(json.dumps(obj) + "\n")


def account():
    return next((a for a in accounts.load() if a.get("provider") == "google" and a.get("codes")), None)


def connect():
    acc = account()
    if not acc:
        return None, None, {"error": "Add your Gmail in Settings › Accounts, with an app password, to see your mail here.", "setup": True}
    password = accounts.secret_lookup(acc)
    if not password:
        return None, None, {"error": "The Gmail app password isn't in the keyring. Add it again in Settings › Accounts.", "setup": True}
    try:
        return acc, accounts.gmail(acc["who"], password), None
    except (imaplib.IMAP4.error, OSError) as e:
        if "AUTHENTICATIONFAILED" in str(e) or "Invalid credentials" in str(e):
            return None, None, {"error": "Gmail didn't take the app password. Add a new one in Settings › Accounts.", "setup": True}
        return None, None, {"error": "Can't reach Gmail. Are you online?"}


def link(acc, thread):
    if not thread:
        return ""
    return f"https://mail.google.com/mail/?authuser={quote(acc['who'])}#all/{int(thread):x}"


def who(msg):
    name, addr = email.utils.parseaddr(str(msg.get("From", "")))
    return (name or addr or "Unknown").strip('"'), addr


def meta(line):
    m = {}
    for key, pat in (("uid", r"UID (\d+)"), ("thread", r"X-GM-THRID (\d+)"), ("flags", r"FLAGS \(([^)]*)\)"),
                     ("date", r'INTERNALDATE "([^"]+)"')):
        found = re.search(pat, line)
        m[key] = found.group(1) if found else ""
    return m


def stamp(date):
    t = imaplib.Internaldate2tuple(f'INTERNALDATE "{date}"'.encode()) if date else None
    return int(time.mktime(t)) if t else 0


def gmail_ext(m):
    return any(c.upper() == "X-GM-EXT-1" for c in m.capabilities)


def mail_list(n=30):
    acc, m, err = connect()
    if err:
        return err
    try:
        typ, data = m.select("INBOX", readonly=True)
        total = int(data[0] or 0) if typ == "OK" else 0
        unread = 0
        typ, st = m.status("INBOX", "(UNSEEN)")
        if typ == "OK" and st and st[0]:
            found = re.search(rb"UNSEEN (\d+)", st[0])
            unread = int(found.group(1)) if found else 0
        mails = []
        if total:
            parts = "UID FLAGS INTERNALDATE " + ("X-GM-THRID " if gmail_ext(m) else "") + "BODY.PEEK[HEADER.FIELDS (FROM SUBJECT)]"
            typ, got = m.fetch(f"{max(1, total - n + 1)}:{total}", f"({parts})")
            for part in got if typ == "OK" else []:
                if not isinstance(part, tuple):
                    continue
                info = meta(part[0].decode(errors="replace"))
                msg = email.message_from_bytes(part[1], policy=email.policy.default)
                name, addr = who(msg)
                seen = load_state().get("read", {})
                mails.append({"uid": info["uid"], "from": name, "address": addr,
                              "subject": str(msg.get("Subject", "")).strip() or "(no subject)",
                              "time": stamp(info["date"]), "unread": "\\Seen" not in info["flags"],
                              "link": link(acc, info["thread"]), "throwaway": kind_of(msg),
                              "binAt": int(seen[info["uid"]] + BIN_AFTER) if info["uid"] in seen else 0})
        mails.sort(key=lambda x: x["time"], reverse=True)
        return {"account": acc["who"], "unread": unread, "mails": mails}
    except (imaplib.IMAP4.error, OSError) as e:
        return {"error": f"Gmail stopped answering: {e}"}
    finally:
        try:
            m.logout()
        except Exception:  # noqa: BLE001
            pass


class Text(HTMLParser):
    """A mail's HTML as plain text: paragraphs and lines kept, styles and scripts left out."""
    BREAKS = {"br", "p", "div", "tr", "h1", "h2", "h3", "h4", "table", "blockquote"}

    def __init__(self):
        super().__init__(convert_charrefs=True)
        self.parts, self.skip = [], 0

    def handle_starttag(self, tag, attrs):
        if tag in ("style", "script", "head", "title"):
            self.skip += 1
        elif tag == "li":
            self.parts.append("\n• ")
        elif tag in self.BREAKS:
            self.parts.append("\n")

    def handle_endtag(self, tag):
        if tag in ("style", "script", "head", "title"):
            self.skip = max(0, self.skip - 1)
        elif tag in self.BREAKS:
            self.parts.append("\n")

    def handle_data(self, data):
        if not self.skip:
            self.parts.append(re.sub(r"[ \t\r\n]+", " ", data))

    def text(self):
        t = "".join(self.parts)
        t = re.sub(r"[ \t]*\n[ \t]*", "\n", t)
        return re.sub(r"\n{3,}", "\n\n", t).strip()


def body(msg):
    plain = msg.get_body(preferencelist=("plain",))
    if plain is not None:
        try:
            t = plain.get_content()
            if t.strip():
                return re.sub(r"\n{3,}", "\n\n", t.replace("\r\n", "\n")).strip()
        except (LookupError, ValueError):
            pass
    html = msg.get_body(preferencelist=("html",))
    if html is not None:
        try:
            p = Text()
            p.feed(html.get_content())
            return p.text()
        except (LookupError, ValueError):
            pass
    return ""


def mail_read(uid):
    acc, m, err = connect()
    if err:
        return err
    try:
        m.select("INBOX", readonly=False)
        parts = "INTERNALDATE " + ("X-GM-THRID " if gmail_ext(m) else "") + "BODY.PEEK[]"
        typ, got = m.uid("FETCH", uid, f"({parts})")
        part = next((p for p in got if isinstance(p, tuple)), None) if typ == "OK" else None
        if not part:
            return {"error": "That mail is gone."}
        info = meta(part[0].decode(errors="replace"))
        msg = email.message_from_bytes(part[1], policy=email.policy.default)
        name, addr = who(msg)
        text = body(msg)
        m.uid("STORE", uid, "+FLAGS", "(\\Seen)")  # read here: read everywhere
        kind = kind_of(msg, text)
        bin_at = 0
        if kind:  # a throwaway one: binned 5 minutes from now
            st = load_state()
            st.setdefault("read", {}).setdefault(uid, time.time())
            save_state(st)
            bin_at = int(st["read"][uid] + BIN_AFTER)
        return {"uid": uid, "from": name, "address": addr, "to": str(msg.get("To", "")),
                "subject": str(msg.get("Subject", "")).strip() or "(no subject)", "time": stamp(info["date"]),
                "text": text[:60000] or "(This mail has no text to show. Open it in Gmail to see it.)",
                "link": link(acc, info["thread"]), "throwaway": kind, "binAt": bin_at}
    except (imaplib.IMAP4.error, OSError) as e:
        return {"error": f"Gmail stopped answering: {e}"}
    finally:
        try:
            m.logout()
        except Exception:  # noqa: BLE001
            pass


def tidy(codes=True, cats=()):
    """Throwaway mails that have been read (here, or anywhere else: then from when this first saw them
    read) go to the bin 5 minutes later (`codes`); mail Gmail filed under one of `cats` (promotions,
    social) goes at once. Only the last two weeks' mail is looked at."""
    acc, m, err = connect()
    if err:
        return err
    st = load_state()
    read = st.setdefault("read", {})
    now = time.time()
    binned, waiting = [], []
    try:
        m.select("INBOX", readonly=False)
        for cat in cats if gmail_ext(m) else ():  # as they come, read or not
            typ, data = m.uid("SEARCH", None, "X-GM-RAW", f'"category:{cat} newer_than:14d"')
            for uid in (data[0] or b"").decode().split()[-100:] if typ == "OK" else []:
                typ, full = m.uid("FETCH", uid, "(BODY.PEEK[])")
                part = next((p for p in full if isinstance(p, tuple)), None) if typ == "OK" else None
                if not part:
                    continue
                msg = email.message_from_bytes(part[1], policy=email.policy.default)
                if not worth_keeping(msg, body(msg)) and to_bin(m, uid):
                    binned.append({"uid": uid, "subject": str(msg.get("Subject", "")).strip(), "why": cat})
        day = time.strftime("%d-%b-%Y", time.gmtime(now - 14 * 86400))
        typ, data = m.uid("SEARCH", None, "SEEN", "SINCE", day) if codes else ("OK", [b""])
        uids = (data[0] or b"").decode().split()[-200:] if typ == "OK" else []
        if uids:
            typ, got = m.uid("FETCH", ",".join(uids), "(BODY.PEEK[HEADER.FIELDS (FROM SUBJECT)])")
            heads = {}
            for part in got if typ == "OK" else []:
                if isinstance(part, tuple):
                    heads[meta(part[0].decode(errors="replace"))["uid"]] = email.message_from_bytes(part[1], policy=email.policy.default)
            for uid, head in heads.items():
                if not kind_of(head):
                    continue
                typ, full = m.uid("FETCH", uid, "(BODY.PEEK[])")  # the words too: a receipt inside keeps it
                part = next((p for p in full if isinstance(p, tuple)), None) if typ == "OK" else None
                if not part:
                    continue
                msg = email.message_from_bytes(part[1], policy=email.policy.default)
                if not kind_of(msg, body(msg)):
                    continue
                since = read.setdefault(uid, now)
                if now - since >= BIN_AFTER:
                    if to_bin(m, uid):
                        binned.append({"uid": uid, "subject": str(msg.get("Subject", "")).strip(), "why": "read"})
                        read.pop(uid, None)
                else:
                    waiting.append({"uid": uid, "binAt": int(since + BIN_AFTER)})
        for uid in [u for u in read if u not in uids]:  # gone some other way, or too old to look at
            read.pop(uid, None)
        save_state(st)
        return {"binned": binned, "waiting": waiting}
    except (imaplib.IMAP4.error, OSError) as e:
        save_state(st)
        return {"error": f"Gmail stopped answering: {e}"}
    finally:
        try:
            m.logout()
        except Exception:  # noqa: BLE001
            pass


if __name__ == "__main__":
    a = sys.argv[1:]
    if a[:1] == ["list"]:
        out(mail_list(int(a[1]) if len(a) > 1 and a[1].isdigit() else 30))
    elif a[:1] == ["read"] and len(a) == 2 and a[1].isdigit():
        out(mail_read(a[1]))
    elif a[:1] == ["tidy"] and set(a[1:]) <= {"codes", "promotions", "social"}:
        out(tidy(codes="codes" in a or len(a) == 1, cats=[c for c in ("promotions", "social") if c in a]))
    else:
        print(__doc__.strip())
