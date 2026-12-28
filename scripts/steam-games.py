#!/usr/bin/env python3
"""The Steam games on this computer, for naming their windows (app id steam_app_NUMBER).

Prints one JSON object: { "NUMBER": { "name", "icon", "flatpak" } }. Looks in every Steam library of
the usual and the Flatpak Steam. icon is the path of its biggest icon, or "".
"""
import glob
import json
import os
import re

HOME = os.path.expanduser("~")
STEAMS = [  # (Steam folder, its own icon folders, is it the Flatpak one)
    (os.path.join(HOME, ".local/share/Steam"), [os.path.join(HOME, ".local/share/icons")], False),
    (os.path.join(HOME, ".steam/steam"), [os.path.join(HOME, ".local/share/icons")], False),
    (os.path.join(HOME, ".var/app/com.valvesoftware.Steam/.local/share/Steam"),
     [os.path.join(HOME, ".var/app/com.valvesoftware.Steam/.local/share/icons")], True),
]


def libraries(steam):
    found = [os.path.join(steam, "steamapps")]
    try:
        text = open(os.path.join(steam, "steamapps/libraryfolders.vdf"), errors="replace").read()
        found += [os.path.join(p.replace("\\\\", "\\"), "steamapps") for p in re.findall(r'"path"\s+"([^"]+)"', text)]
    except OSError:
        pass
    return found


def size(path):
    m = re.search(r"/(\d+)x\d+/", path)
    return int(m.group(1)) if m else 0


def icon(number, steam, folders):
    paths = []
    for folder in folders:
        paths += glob.glob(os.path.join(folder, "hicolor/*/apps/steam_icon_%s.png" % number))
    if paths:
        return max(paths, key=size)
    # Steam's own small square icon, named by its hash
    cache = os.path.join(steam, "appcache/librarycache", number)
    small = [p for p in glob.glob(os.path.join(cache, "*.jpg")) if re.fullmatch(r"[0-9a-f]{40}\.jpg", os.path.basename(p))]
    return small[0] if small else ""


def main():
    games, seen = {}, set()
    for steam, folders, flatpak in STEAMS:
        real = os.path.realpath(steam)
        if not os.path.isdir(steam) or real in seen:
            continue
        seen.add(real)
        for library in libraries(steam):
            for manifest in glob.glob(os.path.join(library, "appmanifest_*.acf")):
                try:
                    text = open(manifest, errors="replace").read()
                except OSError:
                    continue
                number = re.search(r'"appid"\s+"(\d+)"', text)
                name = re.search(r'"name"\s+"([^"]+)"', text)
                if number and name and number.group(1) not in games:
                    games[number.group(1)] = {"name": name.group(1), "icon": icon(number.group(1), steam, folders), "flatpak": flatpak}
    print(json.dumps(games, ensure_ascii=False))


main()
