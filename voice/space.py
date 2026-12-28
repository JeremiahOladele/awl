#!/usr/bin/env python3
"""What awl has downloaded and installed for Lex, Notes and Files Plus: how much space each takes,
deleting it to free that space, and downloading it again.

  space.py list          {"items": [...], "packages": [...]} as one line of JSON
  space.py delete ID     deletes a downloaded model: {"deleted": ID} or {"error"}
  space.py get ID        downloads it again: {"progress": 0..1} lines, then {"done": ID} or {"error"}

An item is {"id", "name", "about", "bytes", "have", "kind": "file" | "brain"}. Files are kept in
~/.local/share/awl; the brain's models are Ollama's (deleted and fetched through Ollama). A package
is {"name", "about", "bytes", "have"}: those are removed with pacman, which asks for your password,
so this only says what to run.
"""
import json
import os
import shutil
import subprocess
import sys
import urllib.request
import zipfile

HERE = os.path.dirname(os.path.abspath(__file__))
AWL = os.path.dirname(HERE)
DATA = os.path.join(os.environ.get("XDG_DATA_HOME") or os.path.expanduser("~/.local/share"), "awl")

# Downloaded files: where each lives and where it comes from
FILES = {
    "whisper": {"name": "Speech to words (Whisper)", "about": "What Lex hears, and dictation and voice memo words in Notes",
                "path": os.path.join(DATA, "whisper"), "get": ["python3", os.path.join(AWL, "scripts", "notes.py"), "get-model", "small.en-q5_1"]},
    "vosk": {"name": "Wake word (Vosk)", "about": "Hearing “Hey Lex”, and a second opinion on what was said",
             "path": os.path.join(DATA, "vosk"), "url": "https://alphacephei.com/vosk/models/vosk-model-small-en-us-0.15.zip",
             "unzip": "model-small-en-us"},
    "voiceprint": {"name": "Voice filter", "about": "“Only my voice”: telling your voice from others",
                   "path": os.path.join(DATA, "voiceprint"),
                   "url": "https://github.com/k2-fsa/sherpa-onnx/releases/download/speaker-recongition-models/wespeaker_en_voxceleb_resnet34_LM.onnx",
                   "file": "wespeaker_en_voxceleb_resnet34_LM.onnx", "keep": ["me.npy", "me.json"]},
    "pictures": {"name": "Picture search (Files Plus)", "about": "Finding pictures by what's in them",
                 "path": os.path.join(DATA, "models", "clip-vit-b32"), "get": ["python3", os.path.join(AWL, "scripts", "see.py"), "get"]},
}
BRAINS = {"qwen2.5:3b": "Lex's brain, Better", "qwen2.5:1.5b": "Lex's brain, Faster"}
PACKAGES = [  # what awl's optional parts need, and what for
    ("ollama", "Runs Lex's brain"),
    ("whisper-cpp", "Speech to words"),
    ("vosk-api", "The wake word"),
    ("python-vosk", "The wake word"),
    ("python-onnxruntime", "The voice filter and picture search"),
    ("noise-suppression-for-voice", "Clean mic: background noise"),
    ("espeak-ng", "Spoken replies"),
    ("wtype", "Typing Discord messages"),
]


def say(**what):
    print(json.dumps(what), flush=True)


def size(path):
    if os.path.isfile(path):
        return os.path.getsize(path)
    total = 0
    for root, _, files in os.walk(path):
        for f in files:
            try:
                total += os.path.getsize(os.path.join(root, f))
            except OSError:
                pass
    return total


def model_bytes(path, keep=()):
    """The model's size: what a delete frees (your own voice sample is kept)."""
    if not os.path.isdir(path):
        return 0
    return sum(size(os.path.join(path, f)) for f in os.listdir(path) if f not in keep and not f.endswith(".part"))


def brain():
    sys.path.insert(0, HERE)
    import brain as b
    return b


def brain_models():
    """Downloaded brain models with their size, read from Ollama's own files (nothing is started)."""
    out = {}
    lib = os.path.expanduser("~/.ollama/models")
    for name in BRAINS:
        repo, tag = name.split(":")
        manifest = os.path.join(lib, "manifests", "registry.ollama.ai", "library", repo, tag)
        try:
            with open(manifest) as f:
                m = json.load(f)
            out[name] = sum(layer.get("size", 0) for layer in m.get("layers", []))
        except (OSError, ValueError):
            pass
    return out


def packages():
    """Each package's installed size; `real` is the package that provides it (python-onnxruntime may
    come as python-onnxruntime-cpu), the name pacman removes."""
    units = {"B": 1, "KiB": 1 << 10, "MiB": 1 << 20, "GiB": 1 << 30}
    out = []
    for p, about in PACKAGES:
        r = subprocess.run(["pacman", "-Qi", p], capture_output=True, text=True, env=dict(os.environ, LC_ALL="C"))
        info = dict(line.split(":", 1) for line in r.stdout.splitlines() if ":" in line and not line.startswith(" "))
        info = {k.strip(): v.strip() for k, v in info.items()}
        n = 0
        if "Installed Size" in info:
            num, unit = info["Installed Size"].split()
            n = int(float(num) * units.get(unit, 1))
        out.append({"name": p, "real": info.get("Name", p), "about": about, "bytes": n, "have": r.returncode == 0})
    return out


def listing():
    items = []
    for key, f in FILES.items():
        n = model_bytes(f["path"], f.get("keep", ()))
        items.append({"id": key, "name": f["name"], "about": f["about"], "bytes": n, "have": n > 0, "kind": "file"})
    have = brain_models()
    for name, label in BRAINS.items():
        items.append({"id": name, "name": label, "about": "A small AI model, " + name, "bytes": have.get(name, 0),
                      "have": name in have, "kind": "brain"})
    say(items=items, packages=packages())
    return 0


def delete(key):
    if key in FILES:
        f = FILES[key]
        path = f["path"]
        if not os.path.realpath(path).startswith(os.path.realpath(DATA) + os.sep):
            say(error="That isn't one of awl's downloads.")
            return 1
        if not os.path.isdir(path):
            say(deleted=key)
            return 0
        for name in os.listdir(path):
            if name in f.get("keep", ()):
                continue  # your voice sample for "Only my voice" stays: it's yours, not downloaded
            p = os.path.join(path, name)
            shutil.rmtree(p) if os.path.isdir(p) and not os.path.islink(p) else os.remove(p)
        if not os.listdir(path):
            os.rmdir(path)
        say(deleted=key)
        return 0
    if key in BRAINS:
        b = brain()
        if not b.start():
            say(error="Ollama isn't running and couldn't be started, so the brain can't be deleted through it.")
            return 1
        b.unload()
        try:
            req = urllib.request.Request(b.HOST + "/api/delete", data=json.dumps({"model": key}).encode(),
                                         headers={"Content-Type": "application/json"}, method="DELETE")
            urllib.request.urlopen(req, timeout=30).read()
        except OSError as e:
            if key in brain_models():
                say(error=f"Ollama couldn't delete it: {e}")
                return 1
        say(deleted=key)
        return 0
    say(error="There's no such download.")
    return 1


def fetch(url, dest):
    part = dest + ".part"
    req = urllib.request.Request(url, headers={"User-Agent": "awl"})
    with urllib.request.urlopen(req, timeout=60) as r, open(part, "wb") as out:
        total = int(r.headers.get("Content-Length") or 0)
        got = shown = 0
        while True:
            chunk = r.read(1 << 16)
            if not chunk:
                break
            out.write(chunk)
            got += len(chunk)
            if total and got - shown > total / 100:
                shown = got
                say(progress=round(got / total, 3))
    os.replace(part, dest)


def get(key):
    if key in BRAINS:
        p = subprocess.run(["python3", os.path.join(HERE, "brain.py"), "pull", key], stdout=subprocess.PIPE, text=True)
        last = (p.stdout.strip().splitlines() or [""])[-1]
        if last == "done":
            say(done=key)
            return 0
        say(error=last.removeprefix("error ") or "The brain couldn't be downloaded.")
        return 1
    f = FILES.get(key)
    if not f:
        say(error="There's no such download.")
        return 1
    try:
        if "get" in f:  # the app's own downloader
            p = subprocess.run(f["get"], stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
            if p.returncode != 0 or '"error"' in p.stdout:
                raise OSError(p.stdout.strip().splitlines()[-1] if p.stdout.strip() else "it failed")
        elif "unzip" in f:
            os.makedirs(f["path"], exist_ok=True)
            z = os.path.join(f["path"], "download.zip")
            fetch(f["url"], z)
            with zipfile.ZipFile(z) as archive:
                top = archive.namelist()[0].split("/")[0]
                for member in archive.namelist():  # only inside its own folder
                    if member.startswith("/") or ".." in member.split("/"):
                        raise OSError("the download looks wrong")
                archive.extractall(f["path"])
            os.remove(z)
            target = os.path.join(f["path"], f["unzip"])
            if os.path.isdir(target):
                shutil.rmtree(target)
            os.rename(os.path.join(f["path"], top), target)
        else:
            os.makedirs(f["path"], exist_ok=True)
            fetch(f["url"], os.path.join(f["path"], f["file"]))
    except (OSError, ValueError, zipfile.BadZipFile) as e:
        say(error=f"It couldn't be downloaded: {e}")
        return 1
    say(done=key)
    return 0


if __name__ == "__main__":
    a = sys.argv[1:]
    if a == ["list"]:
        sys.exit(listing())
    if len(a) == 2 and a[0] == "delete":
        sys.exit(delete(a[1]))
    if len(a) == 2 and a[0] == "get":
        sys.exit(get(a[1]))
    print(__doc__.strip())
    sys.exit(2)
