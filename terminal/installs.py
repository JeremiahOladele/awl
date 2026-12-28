"""Follows an install run in the terminal and sums it up for the panel beside it.

Package managers print every package they fetch, check, unpack and set up, and their own progress
bars are per package. This reads what they print and turns it into one number for the whole run,
what is happening now, and the list of packages. Knows pacman (and yay/paru, makepkg), flatpak,
pip and uv, npm (and pnpm/yarn/bun), cargo and rustup, go and gem, and install scripts: one fetched
with curl or wget and run by a shell, or a local install.sh. Those last say little about how far
along they are, so the panel shows a moving bar and what they last printed.
"""
import re
import shlex
import time
from urllib.parse import urlsplit

ESCAPE = re.compile(r"\x1b(\[[0-?]*[ -/]*[@-~]|\][^\x07\x1b]*(\x07|\x1b\\)|[@-Z\\-_])")
UNITS = {"B": 1, "KiB": 1024, "MiB": 1024 ** 2, "GiB": 1024 ** 3, "kB": 1000, "KB": 1000, "MB": 1000 ** 2, "GB": 1000 ** 3}


def amount(number, unit):
    try:
        return float(number) * UNITS.get(unit, 1)
    except ValueError:
        return 0


# A script fetched and handed straight to a shell: curl … | bash, bash <(curl …), sh -c "$(wget …)"
FETCH = r"\b(curl|wget)\b[^|;&]*?(https?://[^\s'\")|]+)"
PIPED = re.compile(FETCH + r"[^|;&]*\|\s*(sudo\s+(-\S+\s+)*)?(env\s+)?(\w+=\S+\s+)*(ba|z|da|k|fi)?sh\b")
INLINE = re.compile(r"\b(ba|z|da|k)?sh\b[^|;&]*?(<\(|\$\()\s*" + FETCH)
LOCAL = re.compile(r"(install|setup|bootstrap|get)[\w.-]*\.sh$", re.I)
COMMON = {"www", "get", "sh", "install", "installer", "raw", "download", "downloads", "dl", "static", "cdn", "releases", "setup", "github", "githubusercontent", "gitlab", "codeberg"}


def named(url):
    """A short name for what a script at this address installs: claude.ai/install.sh → Claude."""
    parts = urlsplit(url)
    host, path = parts.hostname or "", [p for p in parts.path.split("/") if p]
    if host in ("raw.githubusercontent.com", "github.com", "gitlab.com", "codeberg.org") and len(path) >= 2:
        name = path[1]
    else:
        labels = [l for l in host.split(".")[:-1] if l not in COMMON]
        name = labels[-1] if labels else (path[0] if path else host)
    return name[:1].upper() + name[1:]


def watch(command):
    """An Install for this command line, if it installs, updates or removes something; else None."""
    first = command.strip().split("\n")[0]
    m = PIPED.search(first)
    if m:
        return Install("script", "Installing", named(m.group(2)))
    m = INLINE.search(first)
    if m:
        return Install("script", "Installing", named(m.group(4)))
    try:
        words = shlex.split(first.split("&&")[0].split(";")[0].split("|")[0])
    except ValueError:
        return None
    while words and (re.fullmatch(r"\w+=.*", words[0]) or words[0] in ("sudo", "doas", "run0", "command", "time", "nice")):
        words.pop(0)
        while words and words[0].startswith("-") and words[0] != "--":  # sudo's own options
            words.pop(0)
    if not words:
        return None
    tool, rest = words[0].split("/")[-1], words[1:]
    names = [w for w in rest if not w.startswith("-")]
    flags = "".join(w[1:] for w in rest if w.startswith("-") and not w.startswith("--"))
    long = [w for w in rest if w.startswith("--")]
    if tool in ("pacman", "yay", "paru"):
        if tool != "pacman" and not rest:
            return Install(tool, "Updating", "the system")
        if "S" in flags or "--sync" in long:
            if re.search(r"S[a-zA-Z]*[silgcp]", "-" + flags) and "u" not in flags:
                return None  # searching, looking up or cleaning
            if "u" in flags and not names:
                return Install(tool, "Updating", "the system")
            return Install(tool, "Installing", ", ".join(names[:3]) + (" and more" if len(names) > 3 else ""))
        if "R" in flags or "--remove" in long:
            return Install(tool, "Removing", ", ".join(names[:3]))
        if "U" in flags:
            return Install(tool, "Installing", names[0].split("/")[-1] if names else "packages")
        return None
    if tool == "flatpak" and rest:
        verb = {"install": "Installing", "update": "Updating", "upgrade": "Updating", "uninstall": "Removing", "remove": "Removing"}.get(rest[0])
        if verb:
            what = [n for n in names[1:] if "." in n or n not in ("flathub",)]
            return Install("flatpak", verb, what[-1].split(".")[-1] if what else "apps")
    if tool in ("pip", "pip3", "pipx") and rest and rest[0] == "install":
        return Install("pip", "Installing", ", ".join(n for n in names[1:4]))
    if tool in ("python", "python3") and rest[:3] == ["-m", "pip", "install"]:
        return Install("pip", "Installing", ", ".join(names[3:6]))
    some = lambda found, none: ", ".join(found[:3]) + (" and more" if len(found) > 3 else "") if found else none
    project = "this project's packages"
    if tool == "makepkg":
        return Install("makepkg", "Installing" if "i" in flags or "--install" in long else "Building", "the package here")
    if tool in ("npm", "pnpm", "yarn", "bun") and rest:
        verb = {"install": "Installing", "i": "Installing", "add": "Installing", "ci": "Installing", "update": "Updating", "up": "Updating",
                "upgrade": "Updating", "uninstall": "Removing", "remove": "Removing", "rm": "Removing", "un": "Removing"}.get(rest[0])
        if verb:
            return Install("npm", verb, some(names[1:], project if verb != "Removing" else "packages"))
    if tool == "yarn" and not rest:
        return Install("npm", "Installing", project)
    if tool == "cargo" and rest and rest[0] in ("install", "uninstall", "binstall"):
        return Install("cargo", "Removing" if rest[0] == "uninstall" else "Installing", some([n for n in names[1:] if "/" not in n and n != "."], "this project" if "--path" in long else "crates"))
    if tool == "rustup" and rest:
        if rest[0] == "update" or rest[:2] in (["toolchain", "install"], ["self", "update"]):
            return Install("rustup", "Updating" if "update" in rest[:2] else "Installing", some(names[2:] if rest[0] != "update" else names[1:], "Rust"))
        if rest[:2] in (["component", "add"], ["target", "add"]):
            return Install("rustup", "Installing", some(names[2:], "Rust parts"))
    if tool == "go" and rest and rest[0] == "install":
        found = [n.split("@")[0].rstrip("/").split("/")[-1] for n in names[1:]]
        return Install("go", "Installing", some([f for f in found if f and f != "..."], "Go programs"))
    if tool == "gem" and rest and rest[0] in ("install", "update", "uninstall"):
        return Install("gem", {"install": "Installing", "update": "Updating", "uninstall": "Removing"}[rest[0]], some(names[1:], "gems"))
    if tool == "uv" and rest:
        if rest[:2] in (["pip", "install"], ["tool", "install"]):
            return Install("uv", "Installing", some(names[2:], "packages"))
        if rest[0] in ("add", "sync"):
            return Install("uv", "Installing", some(names[1:], project))
    if tool in ("bash", "sh", "zsh", "dash") and names and LOCAL.search(names[0]):
        tool, names = names[0], names[1:]
    if LOCAL.search(tool) and ("/" in words[0] or tool != words[0]):
        where = words[0] if "/" in words[0] else tool
        folder = where.rstrip("/").split("/")[-2] if where.count("/") >= 1 and where.rstrip("/").split("/")[-2] not in ("", ".", "~") else ""
        return Install("script", "Installing", folder or "this folder's " + tool.split("/")[-1])
    return None


class Install:
    def __init__(self, tool, action, what):
        self.tool, self.action, self.what = tool, action, what or "packages"
        self.started = time.time()
        self.text = ""
        self.part = 0.0          # 0..1 of the whole run, never goes back
        self.phase = "Getting ready"
        self.detail = ""
        self.item = ""
        self.items = []          # [name, "wait" | "now" | "done"]
        self.waiting = False     # asking a question, in the terminal
        self.ended = False
        self.ok = True
        self.error = ""
        self.sent = 0
        # pacman
        self.base, self.span = 0.0, 1.0  # where this transaction sits in the whole, for yay/paru running several
        self.count = 0
        self.total = 0
        self.downloads = {}
        self.builds, self.built = [], 0
        self.flat_rows = []
        self.pip_done, self.pip_now = 0, 0.0

    # ---- reading ----
    def feed(self, data):
        text = ESCAPE.sub("\n", data.decode("utf-8", "replace") if isinstance(data, bytes) else data)
        self.text += text.replace("\r", "\n")
        *lines, self.text = self.text.split("\n")
        for line in lines:
            line = line.rstrip()
            if line.strip():
                self.line(line)
        # A question has no line end until it is answered
        if re.search(r"[\[(][Yy]/[Nn][\])]:?\s*$|[\[(][Nn]/[Yy][\])]:?\s*$|Enter a (selection|number)|==> \S*\s*$|\[default=|[Pp]assword[^:\n]*:\s*$|^>\s*$", self.text):
            self.waiting = True

    def line(self, line):
        self.waiting = False
        low = line.strip()
        if re.match(r"(error(\[\w+\])?:|error |E: |npm (error|ERR!)|ERROR:|fatal:)", low):
            self.error = re.split(r":|npm error|ERR!", low, 1)[-1].strip()[:200]
        reader = {"yay": "pacman", "paru": "pacman", "makepkg": "pacman", "go": "script"}.get(self.tool, self.tool)
        getattr(self, "line_" + reader, self.line_script)(low)

    def set(self, part):
        self.part = max(self.part, min(0.999, part))

    def stage(self, phase):
        """A new step over all the packages (download, then install): each starts again as waiting."""
        if getattr(self, "step", None) != phase:
            self.step = phase
            for item in self.items:
                item[1] = "wait"

    def mark(self, name, state):
        for item in self.items:
            if item[0] == name:
                if not (item[1] == "done" and state == "now"):
                    item[1] = state
                break
        else:
            self.items.append([name, state])
        if state == "now":
            for item in self.items:
                if item[1] == "now" and item[0] != name:
                    item[1] = "done"
            self.item = name

    def line_pacman(self, line):
        at = lambda share: self.base + self.span * share
        m = re.match(r"Packages \((\d+)\)\s+(.*)", line)
        if m:
            if self.count and self.part > self.base:  # a second transaction (yay/paru): fit it in what is left
                self.base = self.part
                self.span = (1 - self.base) * (0.5 if self.built < len(self.builds) else 1)
            self.count = int(m.group(1))
            self.total, self.downloads = 0, {}
            for word in m.group(2).split():
                name = word.rsplit("-", 2)[0] if word.count("-") >= 2 else word
                self.mark(name, "wait")
            self.phase, self.detail = "Ready to start", f"{self.count} package{'s' if self.count != 1 else ''}"
            return
        m = re.match(r"Total Download Size:\s+([\d.]+)\s+(\S+)", line)
        if m:
            self.total = amount(*m.groups())
            return
        if line.startswith("resolving dependencies") or line.startswith("looking for conflicting"):
            self.phase, self.detail = "Working out what it needs", ""
            self.set(at(0.01))
            return
        if line.startswith(":: Retrieving packages") or line.startswith(":: Retrieving"):
            self.phase = "Downloading"
            self.set(at(0.03))
            return
        m = re.match(r"Total \(\s*(\d+)/(\d+)\)\s+([\d.]+)\s+(\S+).*?(\d+)%$", line)
        if m:
            got, of, pct = int(m.group(1)), int(m.group(2)), int(m.group(5))
            self.phase = "Downloading"
            self.detail = f"{got} of {of}" + (f" · {size(self.total * pct / 100)} of {size(self.total)}" if self.total else "")
            self.set(at(0.03 + 0.52 * pct / 100))
            return
        m = re.match(r"(\S+?)-[^-\s]+-[^-\s]+(-[\w]+)?\s+([\d.]+)\s+(B|KiB|MiB|GiB)\b.*?(\d+)%$", line)
        if m and self.phase == "Downloading":
            name, pct = m.group(1), int(m.group(5))
            self.stage("download")
            self.downloads[name] = (amount(m.group(3), m.group(4)), pct)
            self.mark(name, "done" if pct >= 100 else "now")
            if self.total:
                got = sum(s * p / 100 for s, p in self.downloads.values())
                self.detail = f"{size(min(got, self.total))} of {size(self.total)}"
                self.set(at(0.03 + 0.52 * min(1, got / self.total)))
            elif self.count:
                done = sum(p / 100 for _, p in self.downloads.values())
                self.set(at(0.03 + 0.52 * done / self.count))
            return
        m = re.match(r"\(\s*(\d+)/(\d+)\)\s+(checking keys in keyring|checking package integrity|loading package files|checking for file conflicts|checking available disk space)", line)
        if m:
            steps = ["checking keys in keyring", "checking package integrity", "loading package files", "checking for file conflicts", "checking available disk space"]
            self.phase, self.detail, self.item = "Checking", m.group(3).capitalize(), ""
            for item in self.items:
                if item[1] == "now":
                    item[1] = "done"
            share = (steps.index(m.group(3)) + int(m.group(1)) / int(m.group(2))) / len(steps)
            self.set(at(0.55 + 0.1 * share))
            return
        m = re.match(r"\(\s*(\d+)/(\d+)\)\s+(installing|upgrading|reinstalling|downgrading|removing)\s+(\S+?)(\s+\[.*?(\d+)%)?(\s|$)", line)
        if m:
            i, n, verb, name = int(m.group(1)), int(m.group(2)), m.group(3), m.group(4)
            pct = int(m.group(6)) / 100 if m.group(6) else 0
            self.stage("install")
            self.phase = {"removing": "Removing", "upgrading": "Updating"}.get(verb, "Installing")
            self.detail = f"{i} of {n}"
            self.mark(name, "done" if pct >= 1 else "now")
            if verb == "removing":
                self.set(at(0.9 * (i - 1 + pct) / n))
            else:
                self.set(at(0.65 + 0.27 * (i - 1 + pct) / n))
            return
        if line.startswith(":: Running post-transaction hooks"):
            self.phase, self.detail = "Finishing", ""
            for item in self.items:
                item[1] = "done"
            self.item = ""
            self.set(at(0.92))
            return
        if line.startswith(":: Running pre-transaction hooks"):
            self.phase, self.detail = "Getting ready", ""
            return
        m = re.match(r"\(\s*(\d+)/(\d+)\)\s+(.+)", line)
        if m and self.phase == "Finishing":
            self.detail = m.group(3)[:60]
            self.set(at(0.92 + 0.08 * int(m.group(1)) / int(m.group(2))))
            return
        # yay/paru building from the AUR
        m = re.match(r":: \(\d+/(\d+)\) Downloaded PKGBUILD.*?: (\S+)", line)
        if m:
            if m.group(2) not in self.builds:
                self.builds.append(m.group(2))
            self.mark(m.group(2), "wait")
            return
        m = re.match(r"==> Making package: (\S+)", line)
        if m:
            name = m.group(1)
            if name not in self.builds:
                self.builds.append(name)
            self.phase, self.detail = "Building", f"{name}, made here from its source. This can take a while."
            self.mark(name, "now")
            self.set(self.part)
            return
        m = re.match(r"==> Finished making: (\S+)", line)
        if m:
            self.built += 1
            self.mark(m.group(1), "done")
            if self.builds:
                self.set(self.base + (1 - self.base) * 0.8 * self.built / len(self.builds))
            return

    def line_flatpak(self, line):
        m = re.match(r"(\d+)\.\s+(\[.\]\s+)?(\S+)\s+(\S+)\s+([iur])\s+(\S+)", line)
        if m:
            name = m.group(3)
            if name not in self.flat_rows:
                self.flat_rows.append(name)
                self.mark(name, "wait")
            return
        m = re.match(r"(Installing|Updating|Uninstalling|Downloading)\s+(\d+)/(\d+)\W*.*?(\d+)%", line)
        if m:
            verb, i, n, pct = m.group(1), int(m.group(2)), int(m.group(3)), int(m.group(4))
            self.phase = {"Uninstalling": "Removing", "Updating": "Updating"}.get(verb, "Downloading and installing")
            self.detail = f"{i} of {n}"
            m2 = re.search(r"([\d.]+\s*[kMG]?B/s)", line)
            if m2:
                self.detail += " · " + m2.group(1)
            if i - 1 < len(self.flat_rows):
                for k, name in enumerate(self.flat_rows):
                    self.mark(name, "done" if k < i - 1 else "now" if k == i - 1 else "wait")
            self.set((i - 1 + pct / 100) / n)
            return
        if re.match(r"(Installation|Changes|Uninstall|Updates) complete", line):
            for item in self.items:
                item[1] = "done"
            self.set(0.999)

    def line_pip(self, line):
        m = re.match(r"Collecting (\S+)", line)
        if m:
            name = re.split(r"[<>=!~\[; ]", m.group(1))[0]
            self.phase, self.detail = "Finding what it needs", ""
            self.mark(name, "now")
            self.set(0.02)
            return
        m = re.match(r"Downloading (\S+)\s*(\(([\d.]+)\s*(\w+)\))?", line)
        if m:
            self.phase = "Downloading"
            self.pip_now = 0
            return
        m = re.search(r"([\d.]+)/([\d.]+)\s*(kB|MB|GB)", line)
        if m and self.phase == "Downloading":
            self.pip_now = float(m.group(1)) / max(0.001, float(m.group(2)))
            self.detail = f"{m.group(1)} of {m.group(2)} {m.group(3)}"
            known = max(1, len(self.items))
            self.set(0.05 + 0.6 * (sum(1 for i in self.items if i[1] == "done") + self.pip_now) / known)
            return
        m = re.match(r"Installing collected packages: (.+)", line)
        if m:
            self.phase, self.detail = "Installing", ""
            for name in m.group(1).split(","):
                self.mark(name.strip(), "now")
            self.set(0.7)
            return
        if line.startswith("Successfully installed") or line.startswith("installed package"):
            for item in self.items:
                item[1] = "done"
            self.set(0.999)

    # ---- tools that say little: install scripts, npm, cargo, gem, uv, rustup ----
    def line_script(self, line):
        """Any line: a progress bar gives the number (for that step only), anything else what it is doing now."""
        if self.phase == "Getting ready":
            self.phase = "Running the installer" if self.tool == "script" else "Working"
        m = re.search(r"(\d{1,3}(\.\d+)?)\s?%", line)
        if m and float(m.group(1)) <= 100:
            bar = re.search(r"(?i)download|fetch|[\d.]+\s*[KMG]i?B", line)
            self.part = min(0.999, float(m.group(1)) / 100)  # a step's own bar: it may start again for the next one
            self.barred = True
            if bar:
                self.phase = "Downloading"
                got = re.search(r"([\d.]+\s*[KMG]i?B)\s*/\s*([\d.]+\s*[KMG]i?B)", line)
                self.detail = f"{got.group(1)} of {got.group(2)}" if got else self.detail
            return
        if getattr(self, "barred", False) and self.part >= 0.99 and not self.ended:
            self.part, self.barred = 0.0, False  # that step is done; the next says nothing about how far along it is
            self.phase = "Running the installer" if self.tool == "script" else "Working"
        text = re.sub(r"^[^\w(\[\'\"]+", "", line).strip()  # drop ✔ • ==> and the like
        if text and not re.fullmatch(r"[\W_]+", text) and not re.search(r"[Pp]assword[^:]*:$", text):
            self.detail = text[:120]

    def line_npm(self, line):
        m = re.match(r"(added|removed|changed|updated) (\d+) packages?", line)
        if m:
            self.phase, self.detail = "Finishing", line[:120]
            return
        m = re.search(r"reify:([^:\s]+)", line)
        if m:
            self.phase = "Installing"
            self.mark(m.group(1), "now")
            return
        if re.search(r"idealTree|resolving", line):
            self.phase, self.detail = "Working out what it needs", ""
            return
        self.line_script(line)

    def line_cargo(self, line):
        m = re.match(r"Building \[.*?\]\s*(\d+)/(\d+)", line)
        if m:
            done, of = int(m.group(1)), int(m.group(2))
            self.phase, self.detail = "Building", f"{done} of {of} crates built"
            self.set(0.1 + 0.85 * done / max(1, of))
            return
        m = re.match(r"(Updating|Downloading|Downloaded|Compiling|Installing|Replacing|Installed|Replaced|Finished|Locking)\s+(\S+)(\s+v\S+)?", line)
        if not m:
            return self.line_script(line)
        verb, name = m.group(1), m.group(2)
        if verb == "Updating":
            self.phase, self.detail = "Getting the crate list", ""
            self.set(0.02)
        elif verb.startswith("Download"):
            self.phase, self.detail = "Downloading", ""
            if m.group(3):
                self.mark(name, "done" if verb == "Downloaded" else "now")
            self.set(0.05)
        elif verb == "Compiling":
            self.stage("build")
            self.phase, self.detail = "Building", "Made here from its source. This can take a while."
            self.mark(name, "now")
        elif verb in ("Installing", "Replacing"):
            self.phase, self.detail, self.item = "Installing", "", ""
            for item in self.items:
                item[1] = "done"
            self.set(0.97)
        elif verb in ("Installed", "Replaced"):
            self.set(0.999)

    def line_gem(self, line):
        m = re.match(r"Fetching (\S+?)(-[\d.]+)?\.gem", line)
        if m:
            self.phase = "Downloading"
            self.mark(m.group(1), "now")
            return
        m = re.match(r"Successfully (un)?installed (\S+?)(-[\d.]+\S*)?$", line)
        if m:
            self.mark(m.group(2), "done")
            self.item = "" if self.item == m.group(2) else self.item
            return
        if line.startswith("Building native extensions"):
            self.phase, self.detail = "Building", "Made here from its source. This can take a while."
            return
        self.line_script(line)

    def line_uv(self, line):
        m = re.match(r"([+-~])\s+(\S+?)==", line)
        if m:
            self.mark(m.group(2), "done")
            return
        m = re.match(r"(Resolved|Prepared|Installed|Uninstalled|Audited) (\d+) packages?", line)
        if m:
            self.phase = {"Resolved": "Working out what it needs", "Prepared": "Downloading", "Installed": "Finishing"}.get(m.group(1), self.phase)
            self.detail = line[:120]
            return
        m = re.match(r"Downloading (\S+)", line)
        if m:
            self.phase = "Downloading"
            self.mark(m.group(1), "now")
            return
        self.line_script(line)

    def line_rustup(self, line):
        m = re.match(r"info: (downloading|installing) component '([^']+)'", line)
        if m:
            self.phase = "Downloading" if m.group(1) == "downloading" else "Installing"
            self.mark(m.group(2), "now")
            return
        self.line_script(line)

    # ---- telling ----
    def finish(self, code):
        self.ended, self.ok = True, code == 0
        if self.ok:
            self.part, self.phase, self.item = 1.0, "Done", ""
            for item in self.items:
                item[1] = "done"
            noun = self.listed().lower()
            self.detail = f"{len(self.items)} {noun if len(self.items) != 1 else noun[:-1]} in {took(time.time() - self.started)}" if self.items else f"In {took(time.time() - self.started)}"
        else:
            self.phase = "Stopped" if code in (1, 130) and not self.error else "Didn't finish"
            self.detail = self.error or ("Stopped before the end." if code == 130 else "")
        self.waiting = False

    def listed(self):
        """What the items are called, for the panel's heading."""
        return {"cargo": "Crates", "gem": "Gems", "rustup": "Parts", "go": "Programs"}.get(self.tool, "Packages")

    def message(self, force=False):
        now = time.monotonic()
        if not force and now - self.sent < 0.15:
            return None
        self.sent = now
        if self.waiting and not self.ended:
            phase = "Waiting for you"
        else:
            phase = self.phase
        said = {"t": "install", "tool": self.tool, "action": self.action, "what": self.what, "phase": phase,
                "detail": self.detail, "item": self.item, "part": round(self.part, 4), "waiting": self.waiting and not self.ended,
                "items": [{"name": n, "state": s} for n, s in self.items][:300], "started": self.started,
                "ended": self.ended, "ok": self.ok,
                "list": self.listed()}
        if said == getattr(self, "last", None) and not force:
            return None
        self.last = said
        return said


def size(number):
    for unit in ("B", "KB", "MB", "GB"):
        if number < 1000 or unit == "GB":
            return f"{number:.0f} {unit}" if unit == "B" or number >= 100 else f"{number:.1f} {unit}"
        number /= 1000


def took(seconds):
    seconds = int(seconds)
    return f"{seconds // 60} min {seconds % 60} s" if seconds >= 60 else f"{seconds} s"
