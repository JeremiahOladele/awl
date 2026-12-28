#!/usr/bin/env python3
"""Audio Labs (AudioLabs.qml): opening it, and its work.

  audio-labs.py                 opens Audio Labs, or brings the open one forward: one at a time
  audio-labs.py source          which input a take is recorded from: the mic before the clean mic's
                                own steps (with this computer's sound already taken out, when that's on)
  audio-labs.py record OUT SECS records a take from it to OUT (a wav): prints the level every 40 ms
                                ("lvl 0.31"), for the moving wave; ends early on SIGTERM/SIGINT
  audio-labs.py render TAKE KNOBS OUTDIR
                                the take through the voice chain with the knobs in KNOBS (a json
                                file): OUTDIR/after.wav, parts/*.wav, view.json (voice/labrender.py)
  audio-labs.py serve           the same, kept running for Audio Labs' window: each line on stdin
                                "TAKE<TAB>KNOBS<TAB>OUTDIR" is worked out, then "ok" or "error ..."
                                (loading numpy and scipy takes longer than the work itself)
"""
import json
import os
import signal
import subprocess
import sys
import wave

HERE = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
QML = os.path.join(HERE, "AudioLabs.qml")
sys.path.insert(0, os.path.join(HERE, "voice"))


def open_app():
    told = subprocess.run(["qs", "-p", QML, "ipc", "call", "audiolabs", "show"], capture_output=True, timeout=10)
    if told.returncode == 0:
        try:
            for c in json.loads(subprocess.run(["hyprctl", "clients", "-j"], capture_output=True, text=True, timeout=5).stdout):
                if c.get("class") == "awl-audiolabs":
                    subprocess.run(["hyprctl", "dispatch", f'hl.dsp.focus({{ window = "address:{c["address"]}" }})'], capture_output=True, timeout=5)
        except Exception:
            pass
    else:
        env = dict(os.environ, PIPEWIRE_PROPS='{ application.name = "Audio Labs" node.name = "awl-audiolabs" application.icon-name = "awl-audiolabs" }')
        subprocess.Popen(["qs", "-p", QML], env=env, stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL,
                         stderr=subprocess.DEVNULL, start_new_session=True)


def source():
    """The voice as it comes in, before noise removal and the rest (they're what Audio Labs shows)."""
    try:
        have = [l.split("\t")[1] for l in subprocess.run(["pactl", "list", "short", "sources"], capture_output=True,
                                                        text=True, timeout=5).stdout.splitlines() if "\t" in l]
    except (OSError, subprocess.TimeoutExpired):
        have = []
    if "awl_no_echo" in have:
        return "awl_no_echo"
    try:  # the mic the clean mic listens to (its setup's second line)
        with open(os.path.join(os.environ.get("XDG_RUNTIME_DIR") or "/tmp", "awl-clean-mic.conf")) as f:
            f.readline()
            mic = f.readline().split("mic: ", 1)[1].split(",", 1)[0].strip()
        if mic in have:
            return mic
    except (OSError, IndexError):
        pass
    try:
        now = subprocess.run(["pactl", "get-default-source"], capture_output=True, text=True, timeout=5).stdout.strip()
    except (OSError, subprocess.TimeoutExpired):
        now = ""
    if now and not now.startswith("awl_"):
        return now
    return next((s for s in have if not s.startswith("awl_") and not s.endswith(".monitor")), "")


def record(out, seconds):
    src = source()
    cmd = ["parec", "--raw", "--format=s16le", "--rate=48000", "--channels=1", "--latency-msec=40",
           "--client-name=Audio Labs", "--stream-name=Audio Labs take"] + (["-d", src] if src else [])
    p = subprocess.Popen(cmd, stdout=subprocess.PIPE)
    stop = False

    def done(*_):
        nonlocal stop
        stop = True
    signal.signal(signal.SIGTERM, done)
    signal.signal(signal.SIGINT, done)
    os.makedirs(os.path.dirname(out) or ".", exist_ok=True)
    tmp = out + ".part"
    w = wave.open(tmp, "wb")
    w.setnchannels(1)
    w.setsampwidth(2)
    w.setframerate(48000)
    chunk, got, want = 1920 * 2, 0, int(seconds * 48000)  # 40 ms
    import array
    print(f"from {src or 'the default'}", flush=True)
    while not stop and got < want:
        b = p.stdout.read(chunk)
        if not b:
            break
        w.writeframes(b)
        got += len(b) // 2
        a = array.array("h", b)
        print(f"lvl {max(map(abs, a)) / 32768:.3f}" if a else "lvl 0", flush=True)
    p.terminate()
    w.close()
    os.replace(tmp, out)
    print(f"done {got / 48000:.2f}", flush=True)


if __name__ == "__main__":
    a = sys.argv[1:]
    if not a:
        open_app()
    elif a[0] == "source":
        print(source())
    elif a[0] == "record" and len(a) == 3:
        record(a[1], float(a[2]))
    elif a[0] == "serve":
        import labrender
        print("ready", flush=True)
        for line in sys.stdin:
            parts = line.rstrip("\n").split("\t")
            if len(parts) != 3:
                continue
            try:
                labrender.render(*parts)
                print("ok", flush=True)
            except Exception as e:
                print(f"error {e}", flush=True)
    elif a[0] == "render" and len(a) == 4:
        import labrender
        try:
            labrender.render(a[1], a[2], a[3])
            print("ok", flush=True)
        except Exception as e:
            print(f"error {e}", flush=True)
            sys.exit(1)
    else:
        print(__doc__)
        sys.exit(2)
