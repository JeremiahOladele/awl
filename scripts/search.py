#!/usr/bin/env python3
"""Quick search for the start menu: Google's AI overview and top pages, read out of a hidden web view, plus pictures.

  search.py serve            the hidden browser (started with the shell; one at a time, on a socket)
  search.py ask QUERY        prints JSON lines as answers come: results, overview (again as it grows),
                             images, then done. Starts the hidden browser if it is not running.
  search.py image URL save|copy [NAME]
                             downloads a picture into Downloads, or onto the clipboard

The hidden browser is an ordinary Chromium page (QtWebEngine, like Flare) with no window. It keeps
its own cookies in ~/.local/share/awl/search-web, says no to Google's cookie prompt, and never
answers Google's "are you a robot" check: then the pages come from DuckDuckGo instead.
"""
import json, os, re, socket, subprocess, sys, threading, time, html as htmlmod
import urllib.parse, urllib.request

RUN = os.environ.get("XDG_RUNTIME_DIR") or f"/tmp/awl-{os.getuid()}"
SOCK = os.path.join(RUN, "awl-search.sock")
HOME = os.path.expanduser("~")
DATA = os.path.join(os.environ.get("XDG_DATA_HOME") or os.path.join(HOME, ".local/share"), "awl/search-web")
CACHE = os.path.join(os.environ.get("XDG_CACHE_HOME") or os.path.join(HOME, ".cache"), "awl/search")
DEBUG = bool(os.environ.get("AWL_SEARCH_DEBUG"))
UA = "Mozilla/5.0 (X11; Linux x86_64; rv:140.0) Gecko/20100101 Firefox/140.0"


def say(**m):
	sys.stdout.write(json.dumps(m) + "\n")
	sys.stdout.flush()


def fetch(url, timeout=10, data=None):
	req = urllib.request.Request(url, data=data, headers={"User-Agent": UA, "Accept-Language": "en"})
	with urllib.request.urlopen(req, timeout=timeout) as r:
		return r.read(), r.headers.get("Content-Type", "")


# ------------------------------------------------------------------ what is read out of Google's page
# Runs in the page. Google's class names change often, so this goes by structure and roles instead.
READ = r"""
(() => {
	const out = { url: location.href, sorry: location.pathname.startsWith('/sorry'), consent: false, results: [], ai: false, overview: '', sources: [], more: false };
	const buttons = [...document.querySelectorAll('button, [role=button], input[type=submit]')];
	out.consent = /consent\./.test(location.host) || buttons.some(b => b.offsetParent !== null && /^(Reject all|Accept all)$/i.test((b.innerText || b.value || '').trim()));

	const google = h => /(^|\.)google\.[a-z.]+$/.test(h) || /(^|\.)gstatic\.com$/.test(h);
	const seen = new Set();
	for (const a of document.querySelectorAll('#search a[href]')) {
		const h3 = a.querySelector('h3');
		if (!h3 || !/^https?:/.test(a.href)) continue;
		// Google hands out its own /goto links, which lead on to the page once opened
		let url = a.href, google_ = false;
		try {
			const u = new URL(url);
			if (google(u.hostname)) {
				const real = u.searchParams.get('url') || u.searchParams.get('q') || '';
				if (/^https?:/.test(real)) url = real;
				else if (/^\/(goto|url)$/.test(u.pathname)) google_ = true;
				else continue;
			}
		} catch (e) { continue; }
		if (seen.has(url)) continue;
		seen.add(url);
		const title = h3.innerText.trim();
		const lines = a.innerText.split('\n').map(s => s.trim()).filter(s => s && s !== title);
		const cite = (a.querySelector('cite')?.innerText || '').trim();
		const site = lines.find(s => s !== cite && !/^https?:|›/.test(s)) || '';
		let host = '';
		try { host = new URL(google_ ? cite.split(' ')[0] : url).hostname.replace(/^www\./, ''); } catch (e) {}
		let snippet = '', box = a;
		for (let i = 0; i < 8 && box.parentElement; i++) {
			box = box.parentElement;
			if (box.querySelectorAll('h3').length > 1) break;
			const long = (box.innerText || '').split('\n').map(s => s.trim()).filter(s => s.length > 50 && s !== title && !lines.includes(s));
			if (long.length) { snippet = long.sort((x, y) => y.length - x.length)[0]; break; }
		}
		out.results.push({ title, url, site: site.split('\u00b7')[0].trim(), host, where: cite.replace(/^https?:\/\//, ''), snippet });
		if (out.results.length >= 10) break;
	}

	const head = [...document.querySelectorAll('[role=heading], h1, h2')].find(e => (e.innerText || '').trim() === 'AI Overview');
	if (head) {
		out.ai = true;
		let box = head;
		for (let i = 0; i < 12 && box.parentElement && !box.querySelector('[data-subtree=aimc]'); i++) box = box.parentElement;
		const root = box.querySelector('[data-subtree=aimc]') || box;
		const skip = e => ['SCRIPT', 'STYLE', 'svg', 'BUTTON', 'H3', 'IMG', 'TEMPLATE', 'G-IMG', 'INPUT', 'TEXTAREA'].includes(e.tagName)
			|| e.getAttribute('aria-hidden') === 'true' || e.hasAttribute('data-skip-highlighting') || e.hasAttribute('data-ignore-copy')
			|| (e.getAttribute('role') === 'button' && e.tagName !== 'SPAN') || e === head;
		const walk = n => {
			if (n.nodeType === 3) return n.nodeValue.replace(/\s+/g, ' ');
			if (n.nodeType !== 1 || skip(n)) return '';
			const cs = getComputedStyle(n);
			if (cs.display === 'none' || cs.visibility === 'hidden') return '';
			let inner = '';
			for (const c of n.childNodes) inner += walk(c);
			const block = /^(block|flex|grid|list-item|table)/.test(cs.display);
			const heading = n.getAttribute('role') === 'heading' || /^H[1-6]$/.test(n.tagName);
			if (heading && inner.trim()) return '\n\n### ' + inner.replace(/\*\*/g, '').trim() + '\n\n';
			if (n.tagName === 'LI') return '\n\n' + (n.parentElement?.tagName === 'OL' ? '1. ' : '- ') + inner.trim().replace(/\n{2,}/g, ' ') + '\n\n';
			if (['STRONG', 'B', 'MARK'].includes(n.tagName) && inner.trim() && !inner.includes('**'))
				return inner.match(/^\s*/)[0] + '**' + inner.trim() + '**' + inner.match(/\s*$/)[0];
			if (n.tagName === 'A') {
				try {
					const u = new URL(n.href), name = (n.getAttribute('aria-label') || n.innerText || '').trim();
					if (/^https?:/.test(n.href) && (!google(u.hostname) || /^\/(goto|url)$/.test(u.pathname)))
						out.sources.push({ title: name || u.hostname, url: n.href });
				} catch (e) {}
			}
			return block ? '\n\n' + inner + '\n\n' : inner;
		};
		out.overview = walk(root)
			.split('\n').map(s => s.replace(/[\u2060\u200b]/g, '').trim())
			.filter(s => !/^(AI responses may include mistakes|Learn more|Show more|Show all|Dive deeper|Thank you|Your feedback|Generating|AI Mode reply)/i.test(s))
			.join('\n').replace(/\n{3,}/g, '\n\n').replace(/\*\*\s*\*\*/g, '').trim();
		out.more = [...root.querySelectorAll('[role=button], button')].some(b => /^Show more$/i.test((b.innerText || b.getAttribute('aria-label') || '').trim()));
	}
	return JSON.stringify(out);
})()
"""
CLICK = r"""
(() => {
	const want = %s;
	const b = [...document.querySelectorAll('button, [role=button], input[type=submit]')].find(b => b.offsetParent !== null && want.test((b.innerText || b.value || b.getAttribute('aria-label') || '').trim()));
	if (b) { b.click(); return true; }
	return false;
})()
"""


def serve():
	os.environ.setdefault("QT_QPA_PLATFORM", "offscreen")
	os.environ.setdefault("QTWEBENGINE_CHROMIUM_FLAGS", "--disable-gpu --renderer-process-limit=1")
	from PyQt6.QtCore import QUrl, QTimer
	from PyQt6.QtWidgets import QApplication
	from PyQt6.QtNetwork import QLocalServer
	from PyQt6.QtWebEngineCore import QWebEngineProfile, QWebEnginePage, QWebEngineSettings

	# Only one
	try:
		s = socket.socket(socket.AF_UNIX); s.connect(SOCK); s.close(); return
	except OSError:
		pass
	app = QApplication(sys.argv[:1])
	os.makedirs(DATA, exist_ok=True)
	profile = QWebEngineProfile("awl-search", app)
	profile.setPersistentStoragePath(DATA)
	profile.setCachePath(os.path.join(CACHE, "web"))
	profile.setPersistentCookiesPolicy(QWebEngineProfile.PersistentCookiesPolicy.ForcePersistentCookies)
	settings = profile.settings()
	settings.setAttribute(QWebEngineSettings.WebAttribute.AutoLoadImages, False)  # only text is read out
	settings.setAttribute(QWebEngineSettings.WebAttribute.PluginsEnabled, False)
	page = QWebEnginePage(profile, app)
	page.setAudioMuted(True)

	server = QLocalServer(app)
	QLocalServer.removeServer(SOCK)
	if not server.listen(SOCK):
		print("search: cannot listen on", SOCK, file=sys.stderr)
		return
	# The session ended (its runtime folder went, and the socket with it), or another copy took the
	# socket over: nothing can reach this one any more, so it goes. Straight out: closing the server
	# would delete whatever socket is at that path now, the other copy's.
	sock_id = (os.stat(SOCK).st_dev, os.stat(SOCK).st_ino)
	def still_mine():
		try:
			if (os.stat(SOCK).st_dev, os.stat(SOCK).st_ino) == sock_id:
				return
		except OSError:
			pass
		os._exit(0)
	keep = QTimer(app); keep.setInterval(5000); keep.timeout.connect(still_mine); keep.start()

	job = {"n": 0, "conn": None}
	poll = QTimer(app); poll.setInterval(350)
	idle = QTimer(app); idle.setSingleShot(True); idle.setInterval(10 * 60 * 1000)
	idle.timeout.connect(lambda: page.load(QUrl("about:blank")))  # gives the page's memory back

	def send(conn, **m):
		if conn is not None and conn.isValid():
			conn.write((json.dumps(m) + "\n").encode()); conn.flush()

	def finish(**m):
		poll.stop()
		conn, job["conn"] = job["conn"], None
		if conn is not None:
			send(conn, stage="done", **m)
			conn.disconnectFromServer()
		page.triggerAction(QWebEnginePage.WebAction.Stop)
		idle.start()

	def look():
		n = job["n"]
		if job["conn"] is None or not job["conn"].isValid():
			finish(); return
		page.runJavaScript(READ, lambda r: seen(n, r))

	def seen(n, raw):
		if n != job["n"] or job["conn"] is None:
			return
		try:
			got = json.loads(raw or "{}")
		except ValueError:
			return
		now = time.monotonic()
		conn = job["conn"]
		if DEBUG:
			print(f"{now - job['start']:.1f}s", got.get("url", "")[:70], "consent" if got.get("consent") else "", len(got.get("results") or []), "ai" if got.get("ai") else "", len(got.get("overview") or ""), file=sys.stderr)
		if got.get("sorry"):
			finish(blocked=True); return
		# Until the new page is in, the last search's page is still there
		if not got.get("consent") and urllib.parse.parse_qs(urllib.parse.urlparse(got.get("url", "")).query).get("q", [""])[0].strip() != job["q"]:
			if now - job["start"] > 12:
				finish()
			return
		if got.get("consent"):
			if job["consentTries"] < 3:
				job["consentTries"] += 1
				page.runJavaScript(CLICK % "/^Reject all$/i")  # the private choice; Google then reloads the results
			elif now - job["start"] > 8:
				finish(blocked=True)
			return
		res = got.get("results") or []
		if len(res) > job["count"]:  # again as more come in
			job["results"] = job["results"] or now
			job["count"] = len(res)
			send(conn, stage="results", results=res)
		over = got.get("overview") or ""
		if got.get("ai"):
			if got.get("more") and not job["more"]:
				job["more"] = True
				page.runJavaScript("(() => { const h = [...document.querySelectorAll('[role=heading]')].find(e => e.innerText.trim() === 'AI Overview');"
					" let b = h; for (let i = 0; i < 12 && b.parentElement && !b.querySelector('[data-subtree=aimc]'); i++) b = b.parentElement;"
					" const m = [...b.querySelectorAll('[role=button], button')].find(x => /^Show more$/i.test((x.innerText || x.getAttribute('aria-label') || '').trim()));"
					" if (m) m.click(); })()")
			# Google redraws the box when it opens it up further: a half-drawn one is not sent
			if len(over) < 0.6 * len(job["overview"]):
				over = job["overview"]
			if over != job["overview"]:
				job["overview"] = over; job["changed"] = now
				src, seenUrls = [], set()
				for s in got.get("sources") or []:
					if s["url"] not in seenUrls and s.get("title"):
						seenUrls.add(s["url"]); src.append(s)
				send(conn, stage="overview", text=over, sources=src[:8])
		# Done once the overview has stopped growing, or when there is none
		if now - job["start"] > 16:
			finish(); return
		if job["results"] or over:
			settled = len(over) > 40 and now - job["changed"] > (1.8 if job["more"] else 1.2)
			none = not got.get("ai") and job["results"] and now - job["results"] > 2.2
			if settled or none:
				finish()

	def start(conn, q):
		if job["conn"] is not None and job["conn"] is not conn:
			old = job["conn"]; send(old, stage="done", stopped=True); old.disconnectFromServer()
		idle.stop()
		job.update(n=job["n"] + 1, q=q, conn=conn, start=time.monotonic(), results=0, count=0, overview="", changed=0, more=False, consentTries=0)
		page.load(QUrl("https://www.google.com/search?hl=en&q=" + urllib.parse.quote_plus(q)))
		poll.start()

	poll.timeout.connect(look)

	def incoming():
		conn = server.nextPendingConnection()
		buf = bytearray()
		def readable():
			buf.extend(bytes(conn.readAll()))
			if b"\n" in buf:
				line = bytes(buf).split(b"\n", 1)[0]
				try:
					q = json.loads(line).get("q", "").strip()
				except ValueError:
					q = ""
				if q:
					start(conn, q)
				else:
					send(conn, stage="done"); conn.disconnectFromServer()
		def gone():
			if job["conn"] is conn:
				job["conn"] = None; poll.stop(); page.triggerAction(QWebEnginePage.WebAction.Stop); idle.start()
		conn.readyRead.connect(readable)
		conn.disconnected.connect(gone)
	server.newConnection.connect(incoming)
	page.load(QUrl("about:blank"))
	app.exec()


# ------------------------------------------------------------------ pictures (Bing) and the DuckDuckGo fallback
def images(q):
	url = "https://www.bing.com/images/async?" + urllib.parse.urlencode({"q": q, "first": 0, "count": 35, "mmasync": 1})
	body, _ = fetch(url)
	out, seen = [], set()
	for raw in re.findall(r'\bm="([^"]+)"', body.decode("utf-8", "replace")):
		try:
			m = json.loads(htmlmod.unescape(raw))
		except ValueError:
			continue
		full, thumb = m.get("murl"), m.get("turl")
		if not full or not thumb or full in seen:
			continue
		seen.add(full)
		out.append({"url": full, "thumb": thumb, "title": htmlmod.unescape(m.get("t") or ""), "page": m.get("purl") or ""})
		if len(out) >= 24:
			break
	return out


def duck(q):
	body, _ = fetch("https://html.duckduckgo.com/html/", data=urllib.parse.urlencode({"q": q}).encode())
	text = body.decode("utf-8", "replace")
	out = []
	for m in re.finditer(r'<a[^>]+class="result__a"[^>]+href="([^"]+)"[^>]*>(.*?)</a>(.*?)(?=<a[^>]+class="result__a"|$)', text, re.S):
		href = htmlmod.unescape(m.group(1))
		if href.startswith("//duckduckgo.com/l/"):
			href = urllib.parse.parse_qs(urllib.parse.urlparse(href).query).get("uddg", [href])[0]
		if "duckduckgo.com/y.js" in href or not href.startswith("http"):
			continue  # adverts
		clean = lambda s: htmlmod.unescape(re.sub(r"<[^>]+>", "", s)).strip()
		snip = re.search(r'class="result__snippet"[^>]*>(.*?)</a>', m.group(3), re.S)
		host = (urllib.parse.urlparse(href).hostname or "").removeprefix("www.")
		out.append({"title": clean(m.group(2)), "url": href, "site": "", "host": host, "where": host + urllib.parse.urlparse(href).path.rstrip("/").replace("/", " › "),
			"snippet": clean(snip.group(1)) if snip else ""})
		if len(out) >= 10:
			break
	return out


def connect(wait):
	end = time.monotonic() + wait
	while True:
		try:
			s = socket.socket(socket.AF_UNIX); s.connect(SOCK); return s
		except OSError:
			s.close()
			if time.monotonic() > end:
				return None
			time.sleep(0.15)


def ask(q):
	lock = threading.Lock()
	def out(**m):
		with lock:
			say(**m)
	def pics():
		try:
			out(stage="images", images=images(q))
		except Exception as e:
			out(stage="images", images=[], error=str(e))
	t = threading.Thread(target=pics, daemon=True)
	t.start()

	s = connect(0)
	if s is None:  # start the hidden browser
		subprocess.Popen([sys.executable, os.path.abspath(__file__), "serve"], start_new_session=True,
			stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
		s = connect(8)
	got_results, ended = False, {}
	if s is not None:
		s.sendall((json.dumps({"q": q}) + "\n").encode())
		f = s.makefile("r", encoding="utf-8")
		for line in f:
			try:
				m = json.loads(line)
			except ValueError:
				continue
			if m.get("stage") == "done":
				ended = m
				break
			if m.get("stage") == "results":
				got_results = True
			out(**m)
		s.close()
	if ended.get("stopped"):
		return
	if not got_results:
		try:
			res = duck(q)
			out(stage="results", results=res, source="DuckDuckGo", blocked=bool(ended.get("blocked")))
		except Exception as e:
			out(stage="results", results=[], error=str(e))
	t.join(12)
	out(stage="done")


# ------------------------------------------------------------------ saving and copying a picture
KINDS = {b"\x89PNG": ("png", "image/png"), b"\xff\xd8\xff": ("jpg", "image/jpeg"), b"GIF8": ("gif", "image/gif"),
	b"RIFF": ("webp", "image/webp"), b"BM": ("bmp", "image/bmp")}


def image(url, how, name=""):
	try:
		body, ctype = fetch(url, timeout=20)
	except Exception as e:
		say(error="Could not download it: " + str(getattr(e, "reason", e))); return
	kind = next((v for k, v in KINDS.items() if body.startswith(k)), None)
	if kind is None:
		if b"ftypavif" in body[:32]:
			kind = ("avif", "image/avif")
		elif body.lstrip()[:5] in (b"<?xml", b"<svg ") or b"<svg" in body[:300]:
			kind = ("svg", "image/svg+xml")
		else:
			say(error="That link did not give a picture"); return
	ext, mime = kind
	if how == "copy":
		if mime not in ("image/png", "image/jpeg"):  # what every app can paste
			try:
				from PIL import Image
				import io
				buf = io.BytesIO(); Image.open(io.BytesIO(body)).save(buf, "PNG"); body, mime = buf.getvalue(), "image/png"
			except Exception:
				pass
		subprocess.Popen(["wl-copy", "-t", mime], stdin=subprocess.PIPE, start_new_session=True).communicate(body)
		say(done=True, how="copy", bytes=len(body)); return
	try:
		where = subprocess.run(["xdg-user-dir", "DOWNLOAD"], capture_output=True, text=True).stdout.strip()
	except OSError:
		where = ""
	if not where or where == HOME:
		where = os.path.join(HOME, "Downloads")
	os.makedirs(where, exist_ok=True)
	stem = re.sub(r"[^\w\- ]+", "", name).strip()[:60] or os.path.splitext(os.path.basename(urllib.parse.urlparse(url).path))[0][:60] or "picture"
	stem = re.sub(r"\s+", " ", stem)
	path, i = os.path.join(where, f"{stem}.{ext}"), 2
	while os.path.exists(path):
		path, i = os.path.join(where, f"{stem} ({i}).{ext}"), i + 1
	with open(path + ".part", "wb") as f:
		f.write(body)
	os.replace(path + ".part", path)
	say(done=True, how="save", path=path, bytes=len(body))


if __name__ == "__main__":
	cmd = sys.argv[1] if len(sys.argv) > 1 else ""
	if cmd == "serve":
		serve()
	elif cmd == "ask" and len(sys.argv) > 2:
		ask(" ".join(sys.argv[2:]))
	elif cmd == "image" and len(sys.argv) > 3:
		image(sys.argv[2], sys.argv[3], sys.argv[4] if len(sys.argv) > 4 else "")
	else:
		print(__doc__); sys.exit(2)
