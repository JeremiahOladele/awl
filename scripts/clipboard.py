#!/usr/bin/env python3
"""The clipboard's history, for the start menu's Clipboard page (Super+V).

  clipboard.py watch     runs with the shell: keeps everything copied, in
                         ~/.local/share/awl/clipboard (history.json, and the pictures and long texts
                         beside it). Reads commands on stdin, one JSON line each:
                           {"do": "copy", "id": ID}             put an old one back on the clipboard
                           {"do": "text", "text": "…"}          put text there without keeping it (emoji, symbols);
                                                                with "restore": true, the newest kept one goes back after
                           {"do": "pin", "id": ID, "on": true}
                           {"do": "delete", "id": ID}
                           {"do": "clear"}                      everything but the pinned ones
                         and prints {"changed": true} when history.json has changed.

Kept: text (links too), pictures, and copied files (by their paths). Not kept: anything a password
manager marks as secret, and things over 20 MB.
"""
import ctypes, hashlib, json, os, select, signal, subprocess, sys, threading, time, urllib.parse

HOME = os.path.expanduser("~")
DATA = os.path.join(os.environ.get("XDG_DATA_HOME") or os.path.join(HOME, ".local/share"), "awl/clipboard")
INDEX = os.path.join(DATA, "history.json")
KEEP = 300          # newest ones kept, besides the pinned
SHORT = 4000        # longer texts go in their own file; the index keeps the start
BIGGEST = 20 << 20

PICTURES = ["image/png", "image/jpeg", "image/webp", "image/gif", "image/avif", "image/bmp", "image/tiff", "image/svg+xml"]
TEXTS = ["text/plain;charset=utf-8", "UTF8_STRING", "text/plain", "STRING", "TEXT"]
KINDS = {
	"image": {"png", "jpg", "jpeg", "webp", "gif", "avif", "bmp", "tif", "tiff", "svg", "heic", "ico"},
	"video": {"mp4", "mkv", "webm", "mov", "avi", "m4v", "wmv", "flv", "mpg", "mpeg", "ts", "3gp"},
	"audio": {"mp3", "flac", "wav", "ogg", "opus", "m4a", "aac", "wma", "aiff", "alac", "mid", "midi"},
}


def say(**m):
	sys.stdout.write(json.dumps(m) + "\n")
	sys.stdout.flush()


def load():
	try:
		with open(INDEX) as f:
			return json.load(f)
	except (OSError, ValueError):
		return []


def save(items):
	os.makedirs(DATA, exist_ok=True)
	tmp = INDEX + ".part"
	with open(tmp, "w") as f:
		json.dump(items, f, ensure_ascii=False)
	os.replace(tmp, INDEX)
	# Files no entry uses any more
	used = {i.get("blob") for i in items}
	for name in os.listdir(DATA):
		if name.startswith("b-") and name not in used:
			try:
				os.remove(os.path.join(DATA, name))
			except OSError:
				pass
	say(changed=True)


def paste_bytes(mime):
	try:
		r = subprocess.run(["wl-paste", "--no-newline", "-t", mime], capture_output=True, timeout=8)
		return r.stdout if r.returncode == 0 else None
	except (OSError, subprocess.TimeoutExpired):
		return None


def file_kind(path):
	if os.path.isdir(path):
		return "folder"
	ext = path.rsplit(".", 1)[-1].lower() if "." in os.path.basename(path) else ""
	return next((k for k, exts in KINDS.items() if ext in exts), "file")


def read_clipboard(state):
	"""What is on the clipboard now, as a new entry (without id), or None."""
	if state in ("sensitive", "nil", "clear"):
		return None
	try:
		types = subprocess.run(["wl-paste", "--list-types"], capture_output=True, text=True, timeout=4).stdout.split("\n")
	except (OSError, subprocess.TimeoutExpired):
		return None
	types = [t.strip() for t in types if t.strip()]
	if not types or any(t.startswith("x-kde-passwordManagerHint") for t in types):
		return None
	now = int(time.time() * 1000)

	# Files copied in a file manager
	if "text/uri-list" in types:
		raw = paste_bytes("text/uri-list") or b""
		uris = [u.strip() for u in raw.decode("utf-8", "replace").splitlines() if u.strip() and not u.startswith("#")]
		paths = [urllib.parse.unquote(u[7:]) for u in uris if u.startswith("file://")]
		if paths and len(paths) == len(uris):
			files = [{"path": p, "kind": file_kind(p)} for p in paths[:200]]
			kinds = {f["kind"] for f in files}
			tags = ["files"] + sorted(k for k in kinds if k in KINDS)
			return {"kind": "files", "tags": tags, "files": files, "time": now, "key": "files:" + "\n".join(paths)}

	pic = next((t for t in PICTURES if t in types), None) or next((t for t in types if t.startswith("image/")), None)
	if pic:
		data = paste_bytes(pic)
		if data and len(data) <= BIGGEST:
			digest = hashlib.sha1(data).hexdigest()
			ext = {"image/jpeg": "jpg", "image/svg+xml": "svg"}.get(pic, pic.split("/")[1].split(";")[0])
			entry = {"kind": "image", "tags": ["image"], "mime": pic, "bytes": len(data), "time": now, "key": "image:" + digest,
				"blob": f"b-{digest[:16]}.{ext}", "data": data}
			try:
				from PIL import Image
				import io
				with Image.open(io.BytesIO(data)) as im:
					entry["w"], entry["h"] = im.size
			except Exception:
				pass
			return entry

	txt = next((t for t in TEXTS if t in types), None) or next((t for t in types if t.startswith("text/plain")), None)
	if txt:
		data = paste_bytes(txt)
		if data is None or len(data) > BIGGEST:
			return None
		text = data.decode("utf-8", "replace")
		if not text.strip():
			return None
		one = text.strip()
		link = "\n" not in one and " " not in one and one.startswith(("http://", "https://", "ftp://", "mailto:"))
		color = len(one) <= 30 and (one.startswith("#") and len(one) in (4, 7, 9) and all(c in "0123456789abcdefABCDEF" for c in one[1:])
			or one.lower().startswith(("rgb(", "rgba(", "hsl(", "hsla(")))
		digest = hashlib.sha1(data).hexdigest()
		entry = {"kind": "text", "tags": ["text"] + (["link"] if link else []) + (["color"] if color else []),
			"text": text[:SHORT], "chars": len(text), "lines": text.count("\n") + 1, "time": now, "key": "text:" + digest}
		if len(text) > SHORT:
			entry["blob"] = f"b-{digest[:16]}.txt"
			entry["data"] = data
		return entry
	return None


class Keeper:
	def __init__(self):
		self.items = load()
		self.lock = threading.Lock()
		self.skip = {}  # keys put there by us that are not to be kept: key -> until

	def add(self, entry):
		with self.lock:
			if self.skip.pop(entry["key"], 0) > time.time():
				return
			data = entry.pop("data", None)
			old = next((i for i in self.items if i.get("key") == entry["key"]), None)
			if old:  # copied again: to the top
				self.items.remove(old)
				old["time"] = entry["time"]
				self.items.insert(0, old)
			else:
				if data is not None:
					os.makedirs(DATA, exist_ok=True)
					path = os.path.join(DATA, entry["blob"])
					if not os.path.exists(path):
						with open(path + ".part", "wb") as f:
							f.write(data)
						os.replace(path + ".part", path)
				entry["id"] = f"{entry['time']:x}{os.urandom(2).hex()}"
				self.items.insert(0, entry)
				loose = [i for i in self.items if not i.get("pinned")]
				if len(loose) > KEEP:
					drop = {id(i) for i in loose[KEEP:]}
					self.items = [i for i in self.items if id(i) not in drop]
			save(self.items)

	def find(self, iid):
		return next((i for i in self.items if i.get("id") == iid), None)

	def command(self, m):
		do = m.get("do")
		with self.lock:
			if do == "copy":
				item = self.find(m.get("id"))
				if item:
					put(item)
			elif do == "text":
				text = m.get("text", "")
				if text:
					self.skip["text:" + hashlib.sha1(text.encode()).hexdigest()] = time.time() + 5
					wl_copy(text.encode(), "text/plain;charset=utf-8")
					if m.get("restore") and self.items:
						# Once the window has pasted it, what was on the clipboard goes back
						last = self.items[0]
						threading.Timer(0.8, lambda: put(last)).start()
			elif do == "pin":
				item = self.find(m.get("id"))
				if item:
					item["pinned"] = bool(m.get("on", True))
					save(self.items)
			elif do == "delete":
				self.items = [i for i in self.items if i.get("id") != m.get("id")]
				save(self.items)
			elif do == "clear":
				self.items = [i for i in self.items if i.get("pinned")]
				save(self.items)


def wl_copy(data, mime):
	p = subprocess.Popen(["wl-copy", "-t", mime], stdin=subprocess.PIPE, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
	p.communicate(data)


def put(item):
	if item["kind"] == "files":
		uris = "\r\n".join("file://" + urllib.parse.quote(f["path"]) for f in item["files"]) + "\r\n"
		wl_copy(uris.encode(), "text/uri-list")
	elif item["kind"] == "image":
		try:
			with open(os.path.join(DATA, item["blob"]), "rb") as f:
				wl_copy(f.read(), item.get("mime", "image/png"))
		except OSError:
			pass
	else:
		data = item.get("text", "").encode()
		if item.get("blob"):
			try:
				with open(os.path.join(DATA, item["blob"]), "rb") as f:
					data = f.read()
			except OSError:
				pass
		wl_copy(data, "text/plain;charset=utf-8")


def die_with_parent():
	try:
		ctypes.CDLL("libc.so.6").prctl(1, signal.SIGTERM)  # PR_SET_PDEATHSIG
	except Exception:
		pass


def watch():
	keeper = Keeper()
	say(changed=True)
	# wl-paste runs the little shell once per change; it says what kind of change it was
	watcher = subprocess.Popen(["wl-paste", "--watch", "sh", "-c", 'cat >/dev/null; echo "state:${CLIPBOARD_STATE:-data}"'],
		stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, text=True, preexec_fn=die_with_parent)
	signal.signal(signal.SIGTERM, lambda *a: (watcher.terminate(), sys.exit(0)))

	def changes():
		for line in watcher.stdout:
			if line.startswith("state:"):
				try:
					entry = read_clipboard(line[6:].strip())
				except Exception as e:
					print("clipboard:", e, file=sys.stderr)
					entry = None
				if entry:
					keeper.add(entry)
		os._exit(1)  # wl-paste stopped: the shell starts this again
	threading.Thread(target=changes, daemon=True).start()

	for line in sys.stdin:
		try:
			keeper.command(json.loads(line))
		except ValueError:
			pass
		except Exception as e:
			print("clipboard:", e, file=sys.stderr)
	watcher.terminate()


if __name__ == "__main__":
	if len(sys.argv) > 1 and sys.argv[1] == "watch":
		watch()
	else:
		print(__doc__)
		sys.exit(2)
