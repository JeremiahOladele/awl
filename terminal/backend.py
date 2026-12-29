#!/usr/bin/env python3
"""Runs a shell for the terminal window. Talks JSON lines with Terminal.qml on stdin/stdout."""
import fcntl
import json
import os
import pty
import re
import select
import shutil
import signal
import struct
import subprocess
import sys
import termios
import threading
import time

sys.dont_write_bytecode = True
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from screen import PLAIN, Screen  # noqa: E402
import installs  # noqa: E402

HERE = os.path.dirname(os.path.abspath(__file__))
HISTORY = os.path.join(os.environ.get("XDG_STATE_HOME") or os.path.expanduser("~/.local/state"), "awl", "terminal-history")
FINGER = re.compile(r"(swipe|place|touch|scan|press).{0,40}(finger|reader)|fingerprint", re.I)
SECRET = re.compile(r"(password|passphrase|passcode|\bpin\b).*:\s*$", re.I)

out_lock = threading.Lock()


def send(message):
    with out_lock:
        sys.stdout.write(json.dumps(message, ensure_ascii=False) + "\n")
        sys.stdout.flush()


class Suggest:
    """Guesses the rest of the word being typed: your history first, then fish's completions."""

    def __init__(self):
        self.history = self.load()
        self.fish = shutil.which("fish")
        self.want = None
        self.wake = threading.Condition()
        threading.Thread(target=self.work, daemon=True).start()

    def load(self):
        lines = []
        try:  # commands you already use in fish
            with open(os.path.expanduser("~/.local/share/fish/fish_history"), errors="replace") as f:
                lines += [l[7:].rstrip("\n") for l in f if l.startswith("- cmd: ") and "\\n" not in l]
        except OSError:
            pass
        try:
            with open(HISTORY, errors="replace") as f:
                own = f.read().splitlines()
        except OSError:
            own = []
        self.own = own[-2000:]
        return lines[-5000:] + self.own

    def add(self, command):
        # A leading space keeps a command out of history, like in other shells.
        if not command.strip() or command.startswith(" ") or "\n" in command:
            return
        self.history.append(command)
        self.own.append(command)
        os.makedirs(os.path.dirname(HISTORY), mode=0o700, exist_ok=True)
        with open(os.open(HISTORY, os.O_WRONLY | os.O_APPEND | os.O_CREAT, 0o600), "a") as f:
            f.write(command + "\n")

    def ask(self, number, text, cwd):
        with self.wake:
            self.want = (number, text, cwd)
            self.wake.notify()

    def work(self):
        while True:
            with self.wake:
                while self.want is None:
                    self.wake.wait()
                number, text, cwd = self.want
                self.want = None
            try:
                rest = self.guess(text, cwd)
            except Exception:
                rest = ""
            send({"t": "suggest", "n": number, "v": rest})

    def guess(self, text, cwd):
        if not text.strip():
            return ""
        for line in reversed(self.history):
            if len(line) > len(text) and line.startswith(text):
                word = re.match(r"\s*\S+", line[len(text):])
                if word:
                    return word.group()
        word = re.search(r"(?:\\.|\S)*$", text).group()
        if not word or not self.fish or re.search(r"['\"`$]", word):
            return ""
        done = subprocess.run([self.fish, "--no-config", "-c", "complete -C $argv[1]", text], cwd=cwd,
                              capture_output=True, text=True, timeout=1.5, stdin=subprocess.DEVNULL)
        plain = word.replace("\\", "")
        found = [l.split("\t")[0] for l in done.stdout.splitlines()]
        found = [f for f in found if f.startswith(plain) and len(f) > len(plain)]
        if not found:
            return ""
        # Shortest command name, but the first match for arguments: fish lists the usual ones first.
        best = min(found, key=len) if word == text.lstrip() else found[0]
        return re.sub(r"([ ()&;'\"\\])", r"\\\1", best[len(plain):])


class Terminal:
    def __init__(self):
        self.mode, self.cwd, self.code = "start", "/", 0
        self.last_state = None
        self.settle = (None, 0)
        self.queue = b""
        self.suggest = Suggest()
        self.install = None  # an install being followed, for the panel beside the output (installs.py)
        self.first = os.environ.pop("AWL_RUN", "")  # command to start with
        start = os.environ.pop("AWL_CWD", "")  # folder to start in
        self.pid, self.fd = pty.fork()
        if self.pid == 0:
            os.chdir(start if os.path.isdir(start) else "/")
            # Whoever started us may have switched these off, which would break Ctrl+C.
            for sig in (signal.SIGINT, signal.SIGQUIT, signal.SIGTSTP, signal.SIGPIPE, signal.SIGHUP, signal.SIGTERM):
                signal.signal(sig, signal.SIG_DFL)
            os.environ.update(TERM="xterm-256color", COLORTERM="truecolor", TERM_PROGRAM="awl", SHELL="/bin/bash")
            for name in ("QS_CONFIG_PATH", "QS_CONFIG_NAME", "LINES", "COLUMNS"):
                os.environ.pop(name, None)
            os.execvp("bash", ["bash", "--noediting", "--rcfile", os.path.join(HERE, "rc.bash"), "-i"])
        os.set_blocking(self.fd, False)
        self.screen = Screen(100, 30, self.marker, lambda s: self.type(s.encode()))

    def type(self, data):
        self.queue += data

    def marker(self, text):
        kind, _, rest = text.partition(";")
        screen = self.screen
        if kind == "ready":
            screen.mute = False
            if screen.c > 0:
                screen.c = 0
                screen.newline()
            code, _, self.cwd = rest.partition(";")
            self.code = int(code) if code.isdigit() else 0
            if self.install and not self.install.ended:
                self.install.finish(self.code)
                send(self.install.message(True))
            screen.style, screen.cursor_on = PLAIN, True
            self.mode = "prompt"
            if self.first:
                command, self.first = self.first, ""
                self.run(command)
        elif kind == "start":
            screen.mute = False
            self.mode = "running"
            self.settle = (None, 0)
        elif kind == "more":
            self.mode = "more"

    def run(self, command):
        screen = self.screen
        if self.mode == "prompt":
            screen.style = ("#7fe0a4", None, 1)
            screen.put("> ")
            screen.style = ("#b8b4c8", None, 0)
            screen.put(where(self.cwd) + " : ")
        screen.style = PLAIN
        for i, line in enumerate(command.split("\n")):
            if i or self.mode == "more":
                screen.put("  ")
            screen.put(line)
            screen.c = 0
            screen.newline()
        self.suggest.add(command)
        if self.mode == "prompt":
            found = installs.watch(command)
            if found:
                self.install = found
                send(found.message(True))
        self.mode = "sent"
        screen.mute = True  # the shell repeats what it was sent; we already drew it
        self.type(command.encode() + b"\n")

    def handle(self, message):
        kind, value = message["k"], message.get("v", "")
        if kind == "run":
            if self.mode in ("prompt", "more"):
                self.run(value)
        elif kind == "line":
            self.type(value.encode() + b"\n")
        elif kind == "keys":
            self.type(value.encode())
        elif kind == "paste":
            data = value.replace("\r\n", "\n").replace("\n", "\r")
            self.type(("\x1b[200~%s\x1b[201~" % data if self.screen.paste_marks else data).encode())
        elif kind == "size":
            cols, rows = max(20, message["c"]), max(5, message["r"])
            self.screen.resize(cols, rows)
            fcntl.ioctl(self.fd, termios.TIOCSWINSZ, struct.pack("HHHH", rows, cols, 0, 0))
        elif kind == "suggest":
            self.suggest.ask(message["n"], value, self.cwd)
        elif kind == "clear":
            if self.mode == "prompt":
                self.screen.history.clear()
                self.screen.clear_grid()
                self.screen.fresh = True
            else:
                self.type(b"\x0c")

    def program(self):
        try:
            with open("/proc/%d/comm" % os.tcgetpgrp(self.fd)) as f:
                return f.read().strip()
        except OSError:
            return ""

    def state(self):
        """What the window should show: a prompt, plain input, raw keys or a verification card."""
        mode, prompt, note = self.mode, "", ""
        screen = self.screen
        if mode == "running":
            try:
                flags = termios.tcgetattr(self.fd)[3]
            except termios.error:
                return
            base = screen.base()
            here = screen.text(base + screen.r).replace("^C", "").strip()
            above = screen.text(base + screen.r - 1).strip() if base + screen.r > 0 else ""
            if not flags & termios.ECHO and (flags & termios.ICANON or SECRET.search(here)):
                mode, prompt, note = "password", here, above
            elif not flags & termios.ICANON or screen.alt:
                mode = "keys"
            elif FINGER.search(here) or (not here and FINGER.search(above)):
                mode, prompt = "finger", here or above
            # Programs flip these quickly while starting; wait until it holds still.
            if mode != "running":
                if self.settle[0] != mode:
                    self.settle = (mode, time.monotonic())
                if time.monotonic() - self.settle[1] < 0.06:
                    return
            else:
                self.settle = (None, 0)
        state = {"t": "state", "mode": mode, "cwd": where(self.cwd), "code": self.code, "prompt": prompt, "note": note,
                 "program": self.program() if mode in ("keys", "password", "finger") else "",
                 "row": screen.base() + screen.r, "col": screen.c, "cursor": screen.cursor_on,
                 "appKeys": screen.app_keys}
        if state != self.last_state:
            self.last_state = state
            send(state)

    def loop(self):
        os.set_blocking(0, False)
        incoming, flushed = b"", 0
        while True:
            # A program that floods us still leaves time to draw.
            readable, writable, _ = select.select([0, self.fd], [self.fd] if self.queue else [], [], 0.04)
            if 0 in readable:
                data = os.read(0, 65536)
                if not data:
                    break
                *lines, incoming = (incoming + data).split(b"\n")
                for line in lines:
                    if line.strip():
                        self.handle(json.loads(line))
            if writable:
                self.queue = self.queue[os.write(self.fd, self.queue[:1024]):]
            if self.fd in readable:
                try:
                    data = os.read(self.fd, 65536)
                except OSError:
                    data = b""
                if not data:
                    send({"t": "exit"})
                    break
                self.screen.feed(data)
                if self.install and not self.install.ended:
                    self.install.feed(data)
            if time.monotonic() - flushed > 0.016 or self.fd not in readable:
                update = self.screen.changes()
                if update:
                    send(update)
                self.state()
                if self.install and not self.install.ended:
                    news = self.install.message()
                    if news:
                        send(news)
                flushed = time.monotonic()
        self.hang_up()

    def hang_up(self):
        """Closing the window ends the shell and whatever it is running, and nothing else."""
        groups = {self.pid}
        try:
            groups.add(os.tcgetpgrp(self.fd))
        except OSError:
            pass
        for group in groups:
            if group > 1 and group != os.getpgrp():
                try:
                    os.killpg(group, signal.SIGHUP)
                except OSError:
                    pass


def where(path):
    """/ is shown as root/, /home/me as root/home/me/"""
    return "root/" + (path.strip("/") + "/" if path.strip("/") else "")


if __name__ == "__main__":
    signal.signal(signal.SIGPIPE, signal.SIG_DFL)
    Terminal().loop()
