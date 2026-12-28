#!/usr/bin/env python3
"""Claude Code projects in awl's app search: one entry per project, "Claude · Awl-Rust".

Picking one opens awl's terminal in that project's folder with Claude Code already running, carrying
on from the last conversation there (or starting one, for a project with none yet). Inside Claude
Code, /resume picks an older conversation.

  claude-projects.py            make the entries again (new projects in, gone ones out)
  claude-projects.py open DIR   what an entry runs: the terminal, in DIR, running claude

A project is a folder Claude Code has had a conversation in (~/.claude/projects), or a git
repository straight inside ~/Desktop, ~/Documents or ~/IdeaProjects. The entries are files of ours
in ~/.local/share/applications, marked X-Awl-Claude; only marked files are ever replaced or removed.
"""
import glob
import json
import os
import re
import shlex
import shutil
import subprocess
import sys

HOME = os.path.expanduser("~")
HERE = os.path.dirname(os.path.abspath(__file__))
APPS = os.path.join(os.environ.get("XDG_DATA_HOME", os.path.join(HOME, ".local/share")), "applications")
SKIP = (os.path.join(HOME, ".config/Claude"), "/tmp", os.path.join(HOME, ".cache"))


def conversations():
    """{folder: (conversation count, newest change)} from Claude Code's own records."""
    found = {}
    for folder in glob.glob(os.path.join(HOME, ".claude/projects/*/")):
        talks = glob.glob(os.path.join(folder, "*.jsonl"))
        if not talks:
            continue
        cwd = None
        for talk in sorted(talks, key=os.path.getmtime, reverse=True):
            try:
                with open(talk, errors="replace") as f:
                    for _, line in zip(range(200), f):
                        m = re.search(r'"cwd":\s*"((?:[^"\\]|\\.)*)"', line)
                        if m:
                            cwd = json.loads('"' + m.group(1) + '"')
                            break
            except OSError:
                continue
            if cwd:
                break
        if cwd and os.path.isdir(cwd) and not cwd.startswith(SKIP):
            count, newest = found.get(cwd, (0, 0))
            found[cwd] = (count + len(talks), max(newest, max(os.path.getmtime(t) for t in talks)))
    return found


def projects():
    found = conversations()
    for parent in ("Desktop", "Documents", "IdeaProjects"):
        for repo in glob.glob(os.path.join(HOME, parent, "*", ".git")):
            found.setdefault(os.path.dirname(repo), (0, os.path.getmtime(repo)))
    return found


def label(folder):
    if folder == os.path.dirname(HERE):  # awl's own folder
        return "awl"
    if folder == os.path.join(HOME, ".config/hypr"):
        return "awl's Hyprland setup"
    if "/ModrinthApp/profiles/" in folder:  # a Minecraft instance
        return "Minecraft " + os.path.basename(folder.rstrip("/"))
    return os.path.basename(folder.rstrip("/"))


def slug(folder):
    return re.sub(r"[^a-z0-9]+", "-", folder.removeprefix(HOME).lower()).strip("-") or "home"


def quote(arg):
    """One argument for a desktop entry's Exec line."""
    return '"' + re.sub(r'(["`$\\])', r"\\\1", arg).replace("%", "%%") + '"'


def refresh():
    os.makedirs(APPS, exist_ok=True)
    made = set()
    for folder, (count, _) in sorted(projects().items()):
        name = label(folder)
        path = os.path.join(APPS, f"awl-claude-{slug(folder)}.desktop")
        shown = folder.replace(HOME, "~", 1)
        text = "\n".join([
            "[Desktop Entry]", "Type=Application",
            f"Name=Claude · {name}",
            "GenericName=Claude Code project",
            f"Comment={'Carry on with Claude Code' if count else 'Start Claude Code'} in {shown}",
            f"Exec=python3 {quote(os.path.join(HERE, 'claude-projects.py'))} open {quote(folder)}",
            "Icon=awl-claude-code", "Terminal=false", "Categories=Development;",
            f"Keywords=claude;code;project;{name};", "X-Awl-Claude=true", ""])
        try:
            with open(path) as f:
                same = f.read() == text
        except OSError:
            same = False
        if not same:
            with open(path + ".tmp", "w") as f:
                f.write(text)
            os.replace(path + ".tmp", path)
        made.add(path)
    for path in glob.glob(os.path.join(APPS, "awl-claude-*.desktop")):  # projects that are gone
        if path not in made:
            try:
                with open(path) as f:
                    ours = "X-Awl-Claude=true" in f.read()
            except OSError:
                ours = False
            if ours:
                os.remove(path)
    return len(made)


def open_in(folder):
    claude = shutil.which("claude") or os.path.join(HOME, ".local/bin/claude")
    talks = conversations().get(folder, (0, 0))[0]
    run = f"cd {shlex.quote(folder)} && {shlex.quote(claude)}" + (" --continue" if talks else "")
    env = dict(os.environ, AWL_RUN=run)
    subprocess.Popen(["qs", "-p", os.path.normpath(os.path.join(HERE, "..", "Terminal.qml"))], env=env, start_new_session=True,
                     stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    refresh()  # while we're here: new projects in, gone ones out


if __name__ == "__main__":
    if len(sys.argv) >= 3 and sys.argv[1] == "open":
        open_in(os.path.abspath(os.path.expanduser(sys.argv[2])))
    else:
        print(f"{refresh()} Claude Code projects in the app search")
