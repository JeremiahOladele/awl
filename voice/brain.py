#!/usr/bin/env python3
"""Lex's brain: a small language model that runs on this computer (through Ollama), for when Lex's
own rules don't understand what was said.

It is told everything awl can do: Lex's commands, what every awl key does, the shell's menus, the
apps installed, the windows open and what's playing. It must answer with one of those things (the
reply is held to that shape while the model writes it), so it can't make up an action, and nothing
leaves this computer.

    python3 brain.py status            what's installed and running, as JSON
    python3 brain.py pull [MODEL]      downloads a model, printing how far along it is
    python3 brain.py ask WORDS...      what the brain would do with these words (does nothing)
    python3 brain.py unload [--keep M] frees the memory of its loaded models (all but M)
    python3 brain.py key set           saves a Claude API key read from stdin, for the online brain
    python3 brain.py key test          checks the saved key (prints ok, or what's wrong)
    python3 brain.py key forget        deletes the saved key
    python3 brain.py ask --online WORDS...  the same, asking the online brain

The online brain (an API key from console.anthropic.com): what you said, the apps installed, the
windows open and what's playing are sent to Anthropic to work out what you meant. The key is kept
in ~/.local/share/awl/brain-key, readable only by you. When the online brain can't be reached,
the brain on this computer is asked instead, if it's there.

AWL_BRAIN_HOST: where Ollama listens (127.0.0.1:11434). Nothing listening and ollama installed:
`ollama serve` is started, as you, and keeps running on its own.
"""
import json
import os
import re
import shutil
import subprocess
import sys
import time
import urllib.error
import urllib.request

HOST = "http://" + (os.environ.get("AWL_BRAIN_HOST") or "127.0.0.1:11434")
RUNTIME = os.environ.get("XDG_RUNTIME_DIR") or "/tmp"
STATE = os.path.join(os.environ.get("XDG_STATE_HOME") or os.path.expanduser("~/.local/state"), "awl")
MODELS = {  # what Config offers
    "qwen2.5:3b": "Better (1.9 GB, a few seconds)",
    "qwen2.5:1.5b": "Faster (1 GB, less sure)",
}
DEFAULT = "qwen2.5:3b"
KEEP = "2h"  # how long the model stays loaded after its last use (loading it again takes about a minute)
DATA = os.path.join(os.environ.get("XDG_DATA_HOME") or os.path.expanduser("~/.local/share"), "awl")
KEY_FILE = os.path.join(DATA, "brain-key")
CLOUD = (os.environ.get("AWL_BRAIN_CLOUD") or "https://api.anthropic.com").rstrip("/")
ONLINE_MODELS = {  # what Config offers
    "claude-haiku-5-5": "Fast (Claude Haiku 5.5)",
    "claude-sonnet-5-5": "Smarter (Claude Sonnet 5.5)",
}
ONLINE_DEFAULT = "claude-haiku-5-5"


# ---------------------------------------------------------------- talking to Ollama
def call(path, body=None, timeout=60):
    req = urllib.request.Request(HOST + path, data=json.dumps(body).encode() if body is not None else None,
                                 headers={"Content-Type": "application/json"})
    with urllib.request.urlopen(req, timeout=timeout) as r:
        return json.loads(r.read() or b"null")


def up():
    try:
        call("/api/version", timeout=2)
        return True
    except (OSError, ValueError):
        return False


def start():
    """Ollama listening, started here if it's installed and nothing is."""
    if up():
        return True
    exe = shutil.which("ollama")
    if not exe or os.environ.get("AWL_BRAIN_HOST"):
        return False
    os.makedirs(STATE, exist_ok=True)
    with open(os.path.join(STATE, "ollama.log"), "ab") as out:
        subprocess.Popen([exe, "serve"], stdin=subprocess.DEVNULL, stdout=out, stderr=out, start_new_session=True,
                         env=dict(os.environ, OLLAMA_HOST=HOST.removeprefix("http://")))
    for _ in range(50):
        time.sleep(0.2)
        if up():
            return True
    return False


def models():
    try:
        return [m["name"] for m in call("/api/tags", timeout=5).get("models", [])]
    except (OSError, ValueError, AttributeError):
        return []


def has(model):
    names = models()
    return model in names or (":" not in model and model + ":latest" in names)


def loaded(model):
    try:
        return any(m.get("name") == model for m in call("/api/ps", timeout=3).get("models", []))
    except (OSError, ValueError, AttributeError):
        return False


def unload(keep=""):
    """Frees the memory of every model of ours Ollama has loaded (about 2.5 GB for the Better one).
    Lex calls this when it, or its brain, is switched off: otherwise the model stays for KEEP."""
    try:
        running = [m.get("name") for m in call("/api/ps", timeout=3).get("models", [])]
    except (OSError, ValueError, AttributeError):
        return []
    freed = []
    for name in running:
        if name in MODELS and name != keep:
            try:
                call("/api/generate", {"model": name, "keep_alive": 0}, timeout=15)
                freed.append(name)
            except (OSError, ValueError):
                pass
    return freed


def on_disk():
    """Models downloaded by an Ollama run as you, read from disk (nothing needs to be running)."""
    root = os.path.join(os.environ.get("OLLAMA_MODELS") or os.path.expanduser("~/.ollama/models"), "manifests", "registry.ollama.ai", "library")
    found = []
    for name in (os.listdir(root) if os.path.isdir(root) else []):
        found += [f"{name}:{tag}" for tag in os.listdir(os.path.join(root, name))]
    return found


# ---------------------------------------------------------------- the online brain (an API key)
def key():
    k = os.environ.get("AWL_BRAIN_KEY", "").strip()
    if k:
        return k
    try:
        with open(KEY_FILE, encoding="utf-8") as f:
            return f.read().strip()
    except OSError:
        return ""


def key_set(k):
    k = k.strip()
    if not re.fullmatch(r"[A-Za-z0-9_\-]{20,300}", k):
        return "That doesn't look like an API key."
    os.makedirs(DATA, exist_ok=True)
    fd = os.open(KEY_FILE + ".new", os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
    with os.fdopen(fd, "w") as f:
        f.write(k + "\n")
    os.chmod(KEY_FILE + ".new", 0o600)
    os.replace(KEY_FILE + ".new", KEY_FILE)
    return ""


def key_forget():
    try:
        os.remove(KEY_FILE)
    except FileNotFoundError:
        pass


def cloud(path, body=None, timeout=30, k=None):
    req = urllib.request.Request(CLOUD + path, data=json.dumps(body).encode() if body is not None else None, headers={
        "Content-Type": "application/json", "Authorization": "Bearer " + (k or key()), "anthropic-version": "2026-10-21"})
    with urllib.request.urlopen(req, timeout=timeout) as r:
        return json.loads(r.read() or b"null")


def why(e):
    """What went wrong talking to the online brain, in words."""
    if isinstance(e, urllib.error.HTTPError):
        return {401: "The key wasn't accepted.", 403: "The key isn't allowed to do that.", 429: "Too many asks, or out of credit.",
                400: "The key's account can't use this model."}.get(e.code, f"The service answered {e.code}.")
    if isinstance(e, (urllib.error.URLError, TimeoutError, OSError)):
        return "It can't be reached: no internet?"
    return "Something went wrong."


def key_test():
    if not key():
        return "No key saved."
    try:
        cloud("/v1/models?limit=1", timeout=10)
        return "ok"
    except Exception as e:  # noqa: BLE001  any failure is told, not raised
        return why(e)


def think_online(system, user, key_list, model, timeout=30):
    """The answer from Claude, held to the same shape; None when it can't be asked."""
    if not key():
        return None
    body = {
        "model": model, "max_tokens": 200, "system": system,
        "messages": [{"role": "user", "content": user}],
        "output_config": {"format": {"type": "json_schema", "schema": {
            "type": "object",
            "properties": {"do": {"enum": ["lex", "key", "shell", "config", "none"]}, "what": {"type": "string"}},
            "required": ["do", "what"], "additionalProperties": False}}},
    }
    try:
        reply = cloud("/v1/messages", body, timeout=timeout)
        if reply.get("stop_reason") != "end_turn":
            return None
        text = next(c["text"] for c in reply["content"] if c.get("type") == "text")
        return json.loads(text)
    except Exception as e:  # noqa: BLE001
        sys.stderr.write(f"online brain: {why(e)}\n")
        return None


def status(model=DEFAULT):
    """Looks only: starts nothing."""
    running = up()
    names = models() if running else on_disk()
    return {"ollama": bool(shutil.which("ollama")) or running, "running": running, "models": names,
            "ready": model in names}


def pull(model):
    """Downloads `model`, printing "pull <percent>" lines, then "done" (or "error <why>")."""
    if not start():
        print("error Ollama isn't installed", flush=True)
        return 1
    req = urllib.request.Request(HOST + "/api/pull", data=json.dumps({"model": model, "stream": True}).encode(),
                                 headers={"Content-Type": "application/json"})
    try:
        with urllib.request.urlopen(req, timeout=600) as r:
            shown = -1
            for line in r:
                m = json.loads(line or b"{}")
                if m.get("error"):
                    print("error " + m["error"], flush=True)
                    return 1
                if m.get("total") and m.get("completed") is not None:
                    pct = int(100 * m["completed"] / m["total"])
                    if pct != shown:
                        print(f"pull {pct}", flush=True)
                        shown = pct
                if m.get("status") == "success":
                    print("done", flush=True)
                    return 0
    except (OSError, ValueError) as e:
        print(f"error {e}", flush=True)
        return 1
    print("error the download stopped", flush=True)
    return 1


# ---------------------------------------------------------------- what awl can do
# Lex's own commands, as Lex's rules understand them. The brain answers {"do": "lex", "what": a
# sentence like these}, and Lex's rules carry it out, so everything a rule checks is still checked.
LEX_COMMANDS = """\
open <app> | close <window> | minimize <window> | bring back <window> | focus mode <window> | full screen
split screen <window> (joins the newest split screen) | leave split screen | remove <window> from split screen
clip that (saves the last seconds) | take a screenshot | record the screen | stop recording
save this workspace as <name> | open the <name> workspace | turn on autosave | turn off autosave | go back to the last autosave
what have you learned | forget that | forget everything
eject the usb (makes plugged-in drives safe to pull out)
format my usb | make a bootable usb | make a key drive (opens Drive Manager)
night light on | night light off (the screen warmer)
check for firmware updates (opens the Firmware card in Settings)
lock my vaults | open my vaults (vaults are encrypted folders in Files Plus)
pause | play | next song | previous song | go back two songs | repeat the song | stop repeating | play it again
lower the volume | turn up the volume | volume <0-100> | max volume | mute | unmute   (the main volume)
lower the music | turn up the music | lower <app> volume | turn up <app> volume | <app> volume <0-100> | mute <app> | unmute <app>   (one app's own volume)
lower the brightness | turn up the brightness | brightness <0-100>
lock the screen | what time is it | what's the date | what wifi am I on | how much battery
what's my ip address | how much space is left | what's playing | what's the volume
what's my cpu | how busy is my cpu | how hot is my computer | how much memory | what graphics card | what operating system
how long has it been on | what's my screen resolution | what's this computer called | what laptop is this | what are my specs
search <words> (only when they ask to search) | open <site> dot com | take a note | open the <name> folder | open project <name>
<a sum, like: 12 times 7> | convert <amount> <currency> to <currency>
send a message on discord | message <person> on discord   (Lex asks for the rest, and never sends it)
<window> is an open window's app, or "this" for the one in front."""

# The shell's menus and tools (qs ipc calls), with what each is for.
SHELL = {
    "clipper.shot": ("clipper", "shot", "Take a screenshot of the whole screen"),
    "clipper.record": ("clipper", "record", "Start recording the screen"),
    "clipper.stop": ("clipper", "stop", "Stop recording the screen"),
    "clipper.clip": ("clipper", "clip", "Save the last 30 seconds of the screen (a clip)"),
    "clipper.open": ("clipper", "open", "Open Clipper, to pick a part of the screen to capture"),
    "clipboard.open": ("clipboard", "open", "Show what was copied (the clipboard history)"),
    "clipboard.emoji": ("clipboard", "tab", "emoji", "Show the emoji picker"),
    "clipboard.symbols": ("clipboard", "tab", "symbols", "Show special symbols to copy"),
    "clipboard.kaomoji": ("clipboard", "tab", "kaomoji", "Show kaomoji faces to copy"),
    "convert.units": ("convert", "page", "units", "Open the unit converter"),
    "convert.money": ("convert", "page", "money", "Open the currency converter"),
    "convert.files": ("convert", "page", "files", "Open the file converter"),
    "search.page": ("search", "page", "Open quick search (empty, to type in)"),
    "wallpaper.pick": ("wallpaper", "pick", "Choose a new wallpaper"),
    "mode.gaming": ("mode", "gaming", "Gaming mode on or off"),
    "mode.awake.on": ("mode", "awake", "true", "Keep the computer awake (no dimming or sleep)"),
    "mode.awake.off": ("mode", "awake", "false", "Let the computer sleep again"),
    "mode.status": ("mode", "status", "Show the status screen (battery, network, everything at once)"),
}

# awl keys the brain may not press: leaving the session, Lex's own key, mouse drags, the switcher,
# moving windows away, and what Lex's own commands already do (two names for one thing confuse it)
NOT_KEYS = re.compile(r"^(?:log-out|power-button|lex|drag|resize|switch-.*|desktop-button|close|move-to-.*|to-scratchpad|terminal|awl-terminal|files|"
                      r"launcher|lock|volume-.*|mute|mic-mute|brighter|dimmer|media-.*|fullscreen|free|float|split|gaming|clipper.*|clipboard)$")
CONFIG_PAGES = ["appearance", "motion", "hotkeys", "clipper", "island", "lyrics", "lock", "voice"]
HERE = os.path.dirname(os.path.abspath(__file__))


def read(name):
    try:
        with open(os.path.join(HERE, name), encoding="utf-8") as f:
            return f.read()
    except OSError:
        return ""


def examples():
    """brain-examples.txt: what was really heard, and the right answer."""
    rows = []
    for line in read("brain-examples.txt").splitlines():
        if "->" in line and not line.lstrip().startswith("#"):
            heard, answer = line.split("->", 1)
            rows.append(f'heard "{heard.strip()}" -> {answer.strip()}')
    return "\n".join(rows)


def keys():
    """awl's keys and what they do, from the list hyprland.lua writes (Config shows the same)."""
    try:
        with open(os.path.join(RUNTIME, "awl-keys.json")) as f:
            rows = json.load(f)
    except (OSError, ValueError):
        return {}
    return {k["id"]: k["label"] for k in rows if k.get("id") and k.get("label") and not NOT_KEYS.match(k["id"])}


CAREFUL = re.compile(r"^(?:close|quit|exit|kill|lock)\b|^send\b")  # asked before doing, when the brain chose it


def instructions(apps, key_list):
    shell = "\n".join(f"{k}: {v[-1]}" for k, v in SHELL.items())
    keyed = "\n".join(f"{k}: {v}" for k, v in key_list.items())
    return f"""{read("awl-guide.md")}

## How to answer
Answer with exactly one thing, as JSON {{"do": ..., "what": ...}}:

do "lex": what = one of Lex's commands, written out with real names from the lists below:
{LEX_COMMANDS}

do "shell": what = one of awl's tools, by its id:
{shell}

do "config": what = a Config page to open: {", ".join(CONFIG_PAGES)}

do "key": what = the id of an awl key, to do what it does:
{keyed}

do "none": what = a short question back, when it's unclear or nothing here does it.

Apps installed: {", ".join(apps)}

Only these. Never invent an app, a key, a tool or a page. A "lex" answer is a sentence like the
commands above, never a key's id. Prefer "lex" when a Lex command fits.

## Examples (things really heard)
{examples()}"""


def shape(key_list):
    """The JSON the model must write: each kind of answer with only its own choices."""
    return {"anyOf": [
        {"type": "object", "properties": {"do": {"const": "lex"}, "what": {"type": "string"}}, "required": ["do", "what"]},
        {"type": "object", "properties": {"do": {"const": "shell"}, "what": {"enum": sorted(SHELL)}}, "required": ["do", "what"]},
        {"type": "object", "properties": {"do": {"const": "config"}, "what": {"enum": CONFIG_PAGES}}, "required": ["do", "what"]},
        {"type": "object", "properties": {"do": {"const": "key"}, "what": {"enum": sorted(key_list) or ["none"]}}, "required": ["do", "what"]},
        {"type": "object", "properties": {"do": {"const": "none"}, "what": {"type": "string"}}, "required": ["do", "what"]},
    ]}


def now_text(windows, active, playing, heard, also, taught=()):
    lines = []
    if taught:  # here, not in the instructions, so Ollama keeps those read between asks
        lines.append("What this person taught Lex (their words, and what they mean):")
        lines += [f'heard "{said}" -> {json.dumps({"do": do, "what": what})}' for said, do, what in taught]
        lines.append("")
    if windows:
        lines.append("Open windows: " + "; ".join(windows))
    if active:
        lines.append(f"In front: {active}")
    if playing:
        lines.append(f"Playing: {playing}")
    lines.append(f'Heard: "{heard}"')
    if also and also.lower() != heard.lower():
        lines.append(f'A second listener, which only knows Lex\'s commands, heard: "{also}"')
    return "\n".join(lines)


SLOW = "That was taking too long, so I stopped. Try again, or say it another way."


def think(heard, model=DEFAULT, apps=(), windows=(), active="", playing="", also="", timeout=150, taught=(), online=""):
    """What the brain makes of `heard`: {"do": "lex"|"key"|"shell"|"config"|"none", "what": ...},
    checked against what awl really has; None when it can't be asked (not installed, no model).
    `online`: a Claude model to ask first, with the saved key; the brain here when that fails."""
    key_list = keys()
    system = instructions(list(apps), key_list)
    user = now_text(list(windows), active, playing, heard, also, list(taught))
    t0 = time.monotonic()
    out = think_online(system, user, key_list, online, timeout=min(30, timeout)) if online else None
    where = "online" if out is not None else "here"
    if out is None:
        if not start() or not has(model):
            return None
        body = {
            "model": model, "stream": False, "keep_alive": KEEP, "format": shape(key_list),
            "options": {"temperature": 0, "num_predict": 60, "num_ctx": 8192},
            "messages": [{"role": "system", "content": system}, {"role": "user", "content": user}],
        }
        left = timeout - (time.monotonic() - t0)
        if left < 1:
            return {"do": "none", "what": SLOW, "where": where, "slow": True}
        try:
            reply = call("/api/chat", body, timeout=left)
            out = json.loads(reply["message"]["content"])
        except TimeoutError:  # given up on (Lex's time for one command ran out): Ollama stops working on it
            return {"do": "none", "what": SLOW, "where": where, "slow": True}
        except urllib.error.URLError as e:
            if isinstance(e.reason, TimeoutError):
                return {"do": "none", "what": SLOW, "where": where, "slow": True}
            return None
        except (OSError, ValueError, KeyError, TypeError):
            return None
    if out.get("slow"):
        return out
    do, what = str(out.get("do", "")), str(out.get("what", "")).strip()
    if do == "lex" and what in key_list:  # a key's id written as a command: it's that key
        do = "key"
    if do == "key" and what not in key_list or do == "shell" and what not in SHELL or not what \
            or do == "config" and what not in CONFIG_PAGES or do not in ("lex", "key", "shell", "config", "none"):
        return {"do": "none", "what": "Sorry, I didn't get that.", "where": where}
    return {"do": do, "what": what, "where": where, "careful": bool(do == "lex" and CAREFUL.match(what.lower())),
            "label": key_list.get(what) if do == "key" else SHELL[what][-1] if do == "shell"
            else f"Config, {what.title()}" if do == "config" else what}


def warm(model=DEFAULT, apps=()):
    """Loads the model and reads the instructions ahead (Ollama keeps them read for the next ask),
    so the first real ask doesn't wait for that."""
    if not start() or not has(model) or loaded(model):
        return
    key_list = keys()
    try:
        call("/api/chat", {"model": model, "stream": False, "keep_alive": KEEP,
                           "options": {"temperature": 0, "num_predict": 1, "num_ctx": 8192},
                           "messages": [{"role": "system", "content": instructions(list(apps), key_list)},
                                        {"role": "user", "content": "Heard: \"\""}]}, timeout=180)
    except (OSError, ValueError):
        pass


def shell_args(what):
    return list(SHELL[what][:-1])


if __name__ == "__main__":
    args = sys.argv[1:]
    if args[:1] in (["-h"], ["--help"]) or not args:
        print(__doc__.strip())
    elif args[0] == "status":
        print(json.dumps(status(args[1] if len(args) > 1 else DEFAULT)))
    elif args[0] == "unload":
        print(json.dumps({"freed": unload(args[2] if args[1:2] == ["--keep"] and len(args) > 2 else "")}))
    elif args[0] == "pull":
        sys.exit(pull(args[1] if len(args) > 1 else DEFAULT))
    elif args[0] == "ask":
        t0 = time.monotonic()
        online = ONLINE_DEFAULT if args[1:2] == ["--online"] else ""
        words = args[2:] if online else args[1:]
        print(json.dumps(think(" ".join(words), apps=[], online=online), indent=1), f"({time.monotonic() - t0:.1f} s)")
    elif args[:2] == ["key", "set"]:
        problem = key_set(sys.stdin.readline())
        print(problem or "saved")
        sys.exit(1 if problem else 0)
    elif args[:2] == ["key", "test"]:
        print(key_test())
    elif args[:2] == ["key", "forget"]:
        key_forget()
        print("forgot")
    elif args[:2] == ["key", "has"]:
        print("yes" if key() else "no")
    else:
        print(__doc__.strip())
        sys.exit(2)
