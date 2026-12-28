#!/usr/bin/env python3
"""The ring of bars round the picture in the top panel's Media tab: how loud each pitch is.

spectrum.py BARS [WAVFILE]

Listens to what the speakers play (the default output's monitor, through parec) and prints a line
of BARS numbers from 0 to 1, low to high pitches, about 30 times a second. Nothing is kept or sent
anywhere. With WAVFILE (16-bit mono), it reads that instead, for tests. Stops when the shell stops
reading, and parec stops with it.
"""
import ctypes, os, signal, subprocess, sys, time, wave
import numpy as np

BARS = max(8, min(256, int(sys.argv[1]) if len(sys.argv) > 1 else 64))
RATE, SIZE = 44100, 2048     # samples a second; samples per look (two looks overlap)
STEP = SIZE // 2
LOW, HIGH = 45.0, 14000.0    # the pitches shown, Hz

# Where each bar's pitches start and end: spread evenly to the ear (logarithmically)
edges = np.geomspace(LOW, HIGH, BARS + 1)
bins = np.fft.rfftfreq(SIZE, 1 / RATE)
ranges = []
for a, b in zip(edges[:-1], edges[1:]):
    lo = int(np.searchsorted(bins, a))
    hi = max(lo + 1, int(np.searchsorted(bins, b)))
    ranges.append((lo, hi))
window = np.hanning(SIZE).astype(np.float32)
tilt = np.linspace(0.75, 1.6, BARS)  # high pitches are quieter: lift them a little


def source():
    if len(sys.argv) > 2:
        w = wave.open(sys.argv[2])
        data = w.readframes(w.getnframes())

        def chunks():
            i = 0
            while True:  # round and round, at playing speed
                part = data[i:i + STEP * 2]
                if len(part) < STEP * 2:
                    i = 0
                    continue
                i += STEP * 2
                time.sleep(STEP / RATE)
                yield part
        return chunks()
    libc = ctypes.CDLL("libc.so.6", use_errno=True)
    def die_with_me():
        libc.prctl(1, signal.SIGTERM)  # PR_SET_PDEATHSIG: parec goes when this does
    rec = subprocess.Popen(["parec", "-d", "@DEFAULT_MONITOR@", "--raw", "--format=s16le", f"--rate={RATE}",
                            "--channels=1", "--latency-msec=25", "--client-name=awl-spectrum"],
                           stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, preexec_fn=die_with_me)

    def stop(*_):
        rec.terminate()
        os._exit(0)
    signal.signal(signal.SIGTERM, stop)
    signal.signal(signal.SIGINT, stop)

    def chunks():
        while True:
            part = rec.stdout.read(STEP * 2)
            if not part or len(part) < STEP * 2:
                os._exit(0)
            yield part
    return chunks()


def main():
    shown = np.zeros(BARS, dtype=np.float32)
    loudest = 1e-3
    buf = np.zeros(SIZE, dtype=np.float32)
    last = 0.0
    for part in source():
        buf = np.roll(buf, -STEP)
        buf[-STEP:] = np.frombuffer(part, dtype="<i2").astype(np.float32) / 32768.0
        mags = np.abs(np.fft.rfft(buf * window))
        level = np.array([mags[lo:hi].mean() for lo, hi in ranges], dtype=np.float32) * tilt
        level = np.log1p(level * 4.0)
        # Follows how loud it is: quick to grow, slow to shrink, so quiet music still moves
        loudest = max(level.max(), loudest * 0.995, 0.05)
        now = np.clip(level / loudest, 0, 1) ** 1.3
        shown = np.maximum(now, shown * 0.82)  # rises at once, falls gently
        t = time.monotonic()
        if t - last < 1 / 32:
            continue
        last = t
        try:
            sys.stdout.write(" ".join(f"{v:.2f}" for v in shown) + "\n")
            sys.stdout.flush()
        except BrokenPipeError:
            os._exit(0)


main()
