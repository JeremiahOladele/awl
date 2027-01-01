"""Runs inside the mini OS: opens the link in a browser and reports what happens, as it happens.

open.py URL PORT. What goes out is a row of parts: one letter, the length (4 bytes), the content.
  J  a json object: {"e": "ready" | "hop" | "file" | "ask" | "app" | "cert" | "say" | "done", ...}
  P  the page as it looks: width and height (2 bytes each), then plain RGB pixels. Not a picture
     file: a made-up picture file could be meant to harm the program that opens it outside.
"""
import hashlib
import json
import os
import struct
import subprocess
import sys
import time
import zipfile

os.environ.update(QT_QPA_PLATFORM="offscreen", XDG_RUNTIME_DIR="/tmp/home",
                  QTWEBENGINE_CHROMIUM_FLAGS="--disable-gpu --disable-dev-shm-usage")
from PyQt6.QtCore import QTimer, QUrl
from PyQt6.QtGui import QImage
from PyQt6.QtNetwork import QNetworkProxy
from PyQt6.QtWebEngineCore import QWebEngineDownloadRequest, QWebEnginePage, QWebEngineProfile, QWebEngineScript, QWebEngineSettings
from PyQt6.QtWebEngineWidgets import QWebEngineView
from PyQt6.QtWidgets import QApplication

URL, PORT = sys.argv[1:3]
LONGEST = 40       # seconds a page may take
LONGEST_FILE = 90  # and with a file still coming
BIGGEST = 300 << 20
out = open(PORT, "wb", buffering=0)


def send(kind, data):
    data = kind + struct.pack(">I", len(data)) + data
    while data:
        data = data[out.write(data):]


def tell(e, **more):
    send(b"J", json.dumps({"e": e, **more}).encode())


def about(path, name):
    """What a file really is, by what is in it."""
    digest = hashlib.sha256()
    with open(path, "rb") as f:
        while part := f.read(1 << 20):
            digest.update(part)
    try:
        mime, words = (subprocess.run(["file", "-b", *more, path], capture_output=True, text=True, timeout=20).stdout.strip()
                       for more in (["--mime-type"], []))
    except (OSError, subprocess.TimeoutExpired):
        mime = words = ""
    try:  # many kinds of file are a zip inside
        with zipfile.ZipFile(path) as z:
            names = set(z.namelist()[:20000])
        if "AndroidManifest.xml" in names:
            mime = "application/vnd.android.package-archive"
        elif "META-INF/MANIFEST.MF" in names and mime == "application/zip":
            mime = "application/java-archive"
    except (OSError, ValueError, zipfile.BadZipFile, NotImplementedError):
        pass
    tell("file", name=name, size=os.path.getsize(path), mime=mime, words=words[:300], sha256=digest.hexdigest())


class Page(QWebEnginePage):
    def javaScriptAlert(self, where, text): tell("say", text=text[:500])
    def javaScriptConfirm(self, where, text): tell("say", text=text[:500]); return False
    def javaScriptPrompt(self, where, text, start): tell("say", text=text[:500]); return False, ""
    def chooseFiles(self, mode, old, kinds): return []
    def javaScriptConsoleMessage(self, *a): pass


# what the page asks for, looked up away from the page's own scripts
ASKS = """(() => {
    const all = [...document.querySelectorAll('input')], has = re => all.some(i =>
        re.test([i.name, i.id, i.autocomplete, i.placeholder].join(' ')));
    return JSON.stringify({ password: all.some(i => i.type === 'password'),
        card: has(/cc-?(number|csc|exp)|card.?(number|no\\b)|\\bcvv|\\bcvc/i),
        seed: /(seed|recovery|secret) phrase/i.test((document.body ? document.body.innerText : '').slice(0, 200000)) && all.length > 0,
        forms: [...document.forms].slice(0, 50).map(f => f.action).filter(a => typeof a === 'string') }); })()"""

app = QApplication(["airlock"])
QNetworkProxy.setApplicationProxy(QNetworkProxy(QNetworkProxy.ProxyType.Socks5Proxy, "10.0.2.100", 1080))
profile = QWebEngineProfile()
agent = profile.httpUserAgent()
profile.setHttpUserAgent(" ".join(w for w in agent.split(" ") if not w.startswith("QtWebEngine/")))  # an ordinary browser
page = Page(profile)
# links that open apps come to hop() too, which notes them and goes no further
page.settings().setUnknownUrlSchemePolicy(QWebEngineSettings.UnknownUrlSchemePolicy.AllowAllUnknownUrlSchemes)
view = QWebEngineView()
view.setPage(page)
view.resize(1280, 800)
view.show()
began = time.time()
state = {"loaded": None, "at": 0, "ending": False, "coming": 0}


def picture():
    i = view.grab().toImage().convertToFormat(QImage.Format.Format_RGB888)
    w, h, line = i.width(), i.height(), i.bytesPerLine()
    bits = i.constBits().asstring(line * h)
    send(b"P", struct.pack(">HH", w, h) + b"".join(bits[y * line:y * line + w * 3] for y in range(h)))


def hop(n):
    url = n.url()
    if url.scheme() not in ("http", "https", "about", "data", "blob"):
        tell("app", url=url.toString()[:500])
        n.reject()
    elif n.isMainFrame():
        tell("hop", url=url.toString()[:4000], kind=n.navigationType().name)


def coming(d):
    name = d.downloadFileName() or d.suggestedFileName()
    if state["coming"] >= 20:
        return d.cancel()
    state["coming"] += 1
    path = "/tmp/home/file-%d" % state["coming"]
    left = {"open": True}

    def ended(note=""):
        if not left.pop("open", False):
            return
        if note:
            tell("file", name=name, size=max(d.totalBytes(), d.receivedBytes()), mime=d.mimeType(), note=note)
        else:
            about(path, name)
        state["files"] = state.get("files", 0) + 1

    def moved():
        if d.receivedBytes() > BIGGEST or d.totalBytes() > BIGGEST:
            ended("big")
            d.cancel()
        else:
            tell("coming", name=name, got=d.receivedBytes(), of=d.totalBytes())

    def changed(s):
        if s == QWebEngineDownloadRequest.DownloadState.DownloadCompleted:
            ended()
        elif s in (QWebEngineDownloadRequest.DownloadState.DownloadCancelled, QWebEngineDownloadRequest.DownloadState.DownloadInterrupted):
            ended("broken")
    d.stateChanged.connect(changed)
    d.receivedBytesChanged.connect(moved)
    d.setDownloadDirectory("/tmp/home")
    d.setDownloadFileName(os.path.basename(path))
    d.accept()
    moved()


def loaded(ok):
    state.update(loaded=ok or bool(state["loaded"]), at=time.time())  # one that came stays come


def certificate(e):
    tell("cert", text=e.description()[:300], url=e.url().toString()[:500])
    e.acceptCertificate()  # nothing is at stake in here, and you get to see the page


def asked(p):
    tell("ask", what=p.permissionType().name)
    p.deny()


def finish(asks):
    picture()
    try:
        asks = json.loads(asks or "{}")
    except ValueError:
        asks = {}
    tell("done", ok=bool(state["loaded"]), late=state["loaded"] is None, url=page.url().toString()[:4000], title=page.title()[:300], asks=asks)
    out.close()
    os._exit(0)


def look():
    """Done once the page and its files have come, and a moment for what it does by itself."""
    if state["ending"]:
        return
    now, busy = time.time(), state["coming"] > state.get("files", 0)
    if now - began > (LONGEST_FILE if busy else LONGEST) or (state["loaded"] is not None and not busy and now - state["at"] > 2.5):
        state["ending"] = True
        QTimer.singleShot(4000, lambda: finish(""))  # a page whose scripts never answer
        page.runJavaScript(ASKS, QWebEngineScript.ScriptWorldId.ApplicationWorld.value, finish)
    elif now - state.get("shot", 0) > 2:
        state["shot"] = now
        picture()


profile.downloadRequested.connect(coming)
page.navigationRequested.connect(hop)
page.loadFinished.connect(loaded)
page.certificateError.connect(certificate)
page.permissionRequested.connect(asked)
page.newWindowRequested.connect(lambda r: tell("window", url=r.requestedUrl().toString()[:500]))
timer = QTimer()
timer.timeout.connect(look)
timer.start(250)
tell("ready")
page.load(QUrl(URL))
app.exec()
