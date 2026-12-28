#!/usr/bin/env python3
"""Keeps apps out of awl's app list (and Files Plus's "open with", Lex, the task view) without
uninstalling them: a copy of each one's shortcut in ~/.local/share/applications marked NoDisplay=true,
which comes before the system's own. They can still open the files they're set to open.

  hide-apps.py              hides the apps listed in HIDDEN below
  hide-apps.py --show       puts every one this script hid back
  hide-apps.py --list       says which are hidden

Each copy is marked X-Awl-Hidden=true; only marked copies are ever removed. The apps that came with
the system (KDE's, CachyOS's and the tools around them): awl replaces them (Files Plus, Settings,
Tasks, Clipper, Store, Terminal), and the apps you installed yourself stay.
"""
import os
import sys

HIDDEN = [
    # KDE
    "kdesystemsettings.desktop", "systemsettings.desktop", "org.kde.discover.desktop", "org.kde.dolphin.desktop",
    "org.kde.drkonqi.coredump.gui.desktop", "org.kde.kinfocenter.desktop", "org.kde.kmenuedit.desktop",
    "org.kde.plasma.emojier.desktop", "org.kde.plasma-systemmonitor.desktop", "org.kde.plasma-welcome.desktop",
    "org.kde.spectacle.desktop",
    # CachyOS
    "cachyos-hello.desktop", "cachyos-pi.desktop", "org.cachyos.KernelManager.desktop", "org.cachyos.scx-manager.desktop",
    # Other tools that came with the system (still there for whatever uses them; the snapshots stay in the
    # boot menu without Btrfs Assistant)
    "Alacritty.desktop", "btop.desktop", "btrfs-assistant.desktop", "limine-snapper-restore.desktop", "cmake-gui.desktop",
    "cups.desktop", "micro.desktop", "vim.desktop", "mpv.desktop", "org.gnome.Meld.desktop", "org.pulseaudio.pavucontrol.desktop",
    "lstopo.desktop", "assistant.desktop", "designer.desktop", "linguist.desktop", "qdbusviewer.desktop",
    "qv4l2.desktop", "qvidcap.desktop", "vkcube.desktop", "vkcubepp.desktop",
]
SYSTEM = [d for d in (os.environ.get("XDG_DATA_DIRS") or "/usr/local/share:/usr/share").split(":") if d]
MINE = os.path.join(os.environ.get("XDG_DATA_HOME") or os.path.expanduser("~/.local/share"), "applications")
MARK = "X-Awl-Hidden=true"


def original(app):
    for d in SYSTEM:
        path = os.path.join(d, "applications", app)
        if os.path.isfile(path):
            return path
    return None


def marked(path):
    try:
        with open(path, encoding="utf-8", errors="replace") as f:
            return MARK in f.read().splitlines()
    except OSError:
        return False


def hidden_copy(text):
    """The shortcut with NoDisplay=true in its main section (any NoDisplay line it had replaced)."""
    out, main = [], False
    for line in text.splitlines():
        if line.startswith("["):
            if main:  # leaving the main section: add the marks at its end
                out += ["NoDisplay=true", MARK]
            main = line.strip() == "[Desktop Entry]"
        elif main and line.split("=", 1)[0].strip() == "NoDisplay":
            continue
        out.append(line)
    if main:
        while out and not out[-1].strip():
            out.pop()
        out += ["NoDisplay=true", MARK]
    return "\n".join(out) + "\n"


def hide():
    os.makedirs(MINE, exist_ok=True)
    for app in HIDDEN:
        mine = os.path.join(MINE, app)
        if os.path.exists(mine) and not marked(mine):
            print(f"kept {app}: you have your own copy of it")
            continue
        src = original(app)
        if not src:
            print(f"skipped {app}: not installed")
            continue
        with open(src, encoding="utf-8", errors="replace") as f:
            text = hidden_copy(f.read())
        tmp = mine + ".new"
        with open(tmp, "w", encoding="utf-8") as f:
            f.write(text)
        os.replace(tmp, mine)
        print(f"hid {app}")


def show():
    for name in sorted(os.listdir(MINE)) if os.path.isdir(MINE) else []:
        path = os.path.join(MINE, name)
        if name.endswith(".desktop") and marked(path):
            os.remove(path)
            print(f"showing {name} again")


def listing():
    for name in sorted(os.listdir(MINE)) if os.path.isdir(MINE) else []:
        if name.endswith(".desktop") and marked(os.path.join(MINE, name)):
            print(name)


if __name__ == "__main__":
    {"--show": show, "--list": listing}.get(sys.argv[1] if len(sys.argv) > 1 else "", hide)()
