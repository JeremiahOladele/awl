#!/usr/bin/env python3
"""awl's updates, for Settings › About this PC.

    update.py status   how awl is installed and which version: JSON
                       {"how": "package"|"copy"|"other", "version", "commit", "dir", "changed"}
    update.py check    asks GitHub what's newer than this version: JSON
                       {"behind": n, "changes": ["title", ...], "latest", "command"} or {"error"}
    update.py startup  the same by itself, once each time you log in (Updates.qml): a little after the
                       start, trying again for a while with no internet. {} when there's nothing to
                       say. What it found is kept until you log out, and "status" gives it as "news"

"package": installed with pacman (the awl package, /usr/share/awl): updating rebuilds the package
from GitHub (makepkg -si, in awl's terminal, where you give your password).
"copy": your own git checkout (~/.config/quickshell/awl): updating pulls the new commits into it; put
there as dotfiles by install.sh, that does it, and builds and adds what the new version needs too.
Only "check" (when asked) and "startup" (unless it's turned off in Settings) go online.

For tests: AWL_UPDATE_API (instead of https://api.github.com), AWL_UPDATE_DIR (instead of where this
file is), AWL_UPDATE_VERSION (instead of asking pacman), AWL_UPDATE_WAITS (seconds, like "0 1 1").
"""
import json
import os
import re
import shlex
import subprocess
import sys
import time
import urllib.error
import urllib.request

REPO = "JeremiahOladele/awl"
BRANCH = "main"
API = os.environ.get("AWL_UPDATE_API", "https://api.github.com").rstrip("/")
DIR = os.environ.get("AWL_UPDATE_DIR") or os.path.dirname(os.path.dirname(os.path.realpath(__file__)))


def run(*cmd):
    try:
        r = subprocess.run(cmd, capture_output=True, text=True, timeout=20)
        return r.stdout.strip() if r.returncode == 0 else ""
    except (OSError, subprocess.SubprocessError):
        return ""


def status():
    if os.path.isdir(os.path.join(DIR, ".git")):
        commit = run("git", "-C", DIR, "rev-parse", "HEAD")
        return {"how": "copy", "dir": DIR, "commit": commit, "version": commit[:7],
                "changed": bool(run("git", "-C", DIR, "status", "--porcelain", "--untracked-files=no"))}
    version = os.environ.get("AWL_UPDATE_VERSION") or run("pacman", "-Q", "awl").partition(" ")[2]
    if version and DIR.startswith("/usr/share/awl"):
        m = re.search(r"\.g([0-9a-f]{7,40})", version)
        return {"how": "package", "dir": DIR, "version": version, "commit": m.group(1) if m else "", "changed": False}
    return {"how": "other", "dir": DIR, "version": version, "commit": "", "changed": False}


def get(url):
    req = urllib.request.Request(url, headers={"Accept": "application/vnd.github+json", "User-Agent": "awl-updates"})
    with urllib.request.urlopen(req, timeout=15) as r:
        return json.load(r)


def dotfiles(folder):
    """Whether install.sh put this copy here (it keeps a list of what it did)."""
    data = os.environ.get("XDG_DATA_HOME") or os.path.expanduser("~/.local/share")
    return os.path.isfile(os.path.join(data, "awl-dotfiles", "kind")) and os.path.isfile(os.path.join(folder, "install.sh"))


def command(s):
    if s["how"] == "copy" and dotfiles(s["dir"]):
        return "bash " + shlex.quote(os.path.join(s["dir"], "install.sh")) + " update"
    if s["how"] == "copy":
        return f"git -C '{s['dir']}' pull --ff-only"
    raw = f"https://raw.githubusercontent.com/{REPO}/{BRANCH}/packaging/arch"
    return ('cd "$(mktemp -d)" && curl -fsSLO ' + raw + "/PKGBUILD -O " + raw + "/awl.install"
            + " && makepkg -si --needed")


def check():
    s = status()
    if s["how"] == "other" or not s["commit"]:
        return {"error": "This copy of awl wasn't installed in a way it can update itself."}
    try:
        d = get(f"{API}/repos/{REPO}/compare/{s['commit']}...{BRANCH}")
    except urllib.error.HTTPError as e:
        if e.code == 404:
            return {"error": "GitHub doesn't know this version of awl (it may be your own changes)."}
        if e.code == 403:
            return {"error": "GitHub asked to wait a while before checking again."}
        return {"error": f"GitHub answered with an error ({e.code})."}
    except (urllib.error.URLError, OSError, ValueError):
        return {"error": "Couldn't reach GitHub. Check the internet connection.", "offline": True}
    commits = d.get("commits") or []
    changes = [c["commit"]["message"].split("\n", 1)[0] for c in reversed(commits)]
    latest = commits[-1]["sha"][:7] if commits else s["commit"][:7]
    out = {"behind": int(d.get("ahead_by", len(commits))), "changes": changes[:12], "latest": latest,
           "command": command(s)}
    if d.get("behind_by"):
        out["note"] = "This copy also has changes GitHub doesn't have."
    return out


# ---- by itself, at login
def kept():
    """What the check at login found: in the folder that is emptied when you log out"""
    return os.path.join(os.environ.get("XDG_RUNTIME_DIR") or "/nonexistent", "awl-update.json")


def found():
    try:
        with open(kept()) as f:
            d = json.load(f)
        return d if isinstance(d, dict) else None
    except (OSError, ValueError):
        return None


def with_news(s):
    d = found()
    if d and d.get("behind") and d.get("for") == s["commit"]:  # not once it's updated
        s["news"] = d
    return s


def startup():
    # once per login (the shell starts again when it's updated or changed); not in the live system,
    # which goes away when it's turned off
    if found() is not None or os.path.isdir("/run/archiso"):
        return {}
    s = status()
    if s["how"] == "other" or not s["commit"]:
        return {}
    for wait in (os.environ.get("AWL_UPDATE_WAITS") or "20 60 180 600 1800").split():
        time.sleep(float(wait))
        got = check()
        if not got.get("offline"):
            break
    else:
        return {}
    got["for"] = s["commit"]
    try:
        with open(kept() + ".new", "w") as f:
            json.dump(got, f)
        os.replace(kept() + ".new", kept())
    except OSError:
        pass
    return got if got.get("behind") else {}


if __name__ == "__main__":
    what = sys.argv[1] if len(sys.argv) > 1 else "status"
    print(json.dumps(check() if what == "check" else startup() if what == "startup" else with_news(status())))
