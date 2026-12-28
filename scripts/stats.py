#!/usr/bin/env python3
"""Computer statistics for the dashboard, one JSON line per sample.

Reading "watch" on stdin means the dashboard is open: everything, every second. "rest" means only
network speed, every two seconds, so its graph has a past to show when the dashboard opens.
"""
import glob
import json
import os
import re
import select
import subprocess
import sys
import time


def read(path, default=""):
    try:
        with open(path) as f:
            return f.read().strip()
    except OSError:
        return default


def number(path):
    text = read(path)
    return int(text) if text.lstrip("-").isdigit() else None


def cpu_name():
    name = re.search(r"model name\s*: (.*)", read("/proc/cpuinfo"))
    name = re.sub(r"\((R|TM)\)| CPU| Processor|\s*@.*", "", name.group(1)) if name else "Processor"
    return " ".join(name.split())


def cpu_sensor():
    for chip in glob.glob("/sys/class/hwmon/hwmon*"):
        if read(chip + "/name") in ("coretemp", "k10temp", "zenpower"):
            return chip + "/temp1_input"
    return ""


def gpu_name():
    try:
        lines = subprocess.run(["lspci"], capture_output=True, text=True, timeout=3).stdout.splitlines()
    except (OSError, subprocess.TimeoutExpired):
        return "Graphics"
    for line in lines:
        if re.search("VGA|3D|Display", line):
            maker = next((m for m in ("Intel", "NVIDIA", "AMD") if m in line), "")
            model = re.findall(r"\[([^\[\]]+)\]", line)
            return (maker + " " + (model[-1] if model else "Graphics")).strip()
    return "Graphics"


class Stats:
    def __init__(self):
        self.cpu_name, self.sensor, self.gpu_name = cpu_name(), cpu_sensor(), gpu_name()
        self.gt = next(iter(glob.glob("/sys/class/drm/card*/gt/gt0")), "")
        self.cpu_before = self.net_before = self.gpu_before = None
        self.drm_files, self.drm_due = [], 0

    def cpu(self):
        times = [int(n) for n in read("/proc/stat").split("\n")[0].split()[1:9]]
        now = (sum(times), times[3] + times[4])  # all, idle
        before, self.cpu_before = self.cpu_before, now
        all_, idle = (now[0] - before[0], now[1] - before[1]) if before else now
        heat = number(self.sensor) if self.sensor else None
        return {"name": self.cpu_name, "usage": 1 - idle / all_ if all_ > 0 else 0,
                "temp": heat / 1000 if heat is not None else None}

    def gpu_busy(self):
        """Nanoseconds the graphics engines have been busy, all programs together, per engine.

        Linux counts this for every program that uses the GPU (/proc/PID/fdinfo of its /dev/dri
        files). Which files those are is looked up again every 10 seconds; reading them is quick.
        """
        if time.monotonic() >= self.drm_due:
            self.drm_due = time.monotonic() + 10
            self.drm_files = []
            for fd in glob.glob("/proc/[0-9]*/fd/*"):
                try:
                    if os.readlink(fd).startswith("/dev/dri/"):
                        self.drm_files.append(fd.replace("/fd/", "/fdinfo/"))
                except OSError:
                    pass
        engines, seen = {}, set()
        for info in self.drm_files:
            text = read(info)
            client = re.search(r"drm-client-id:\s*(\d+)", text)
            # one program can open the same client more than once
            if not client or client.group(1) in seen:
                continue
            seen.add(client.group(1))
            for engine, ns in re.findall(r"drm-engine-([\w-]+):\s*(\d+) ns", text):
                engines[engine] = engines.get(engine, 0) + int(ns)
        return engines

    def gpu(self):
        # How much of the time its busiest engine (drawing, video, copying) was at work. Not the time
        # it was merely awake: the GPU stays awake for every frame shown, which read as 90%+ while it
        # did almost nothing.
        now = (time.monotonic(), self.gpu_busy())
        before, self.gpu_before = self.gpu_before, now
        clock = {"clock": number(self.gt + "/rps_act_freq_mhz") if self.gt else None,
                 "maxClock": number(self.gt + "/rps_max_freq_mhz") if self.gt else None}
        if not now[1]:
            return {"name": self.gpu_name, "usage": None, **clock}
        spent = (now[0] - before[0]) * 1e9 if before else 0
        usage = max(((ns - before[1].get(e, ns)) / spent for e, ns in now[1].items()), default=0) if spent > 0 else 0
        return {"name": self.gpu_name, "usage": min(1, max(0, usage)), **clock}

    def memory(self):
        sizes = {k: int(v) * 1024 for k, v in re.findall(r"(\w+):\s+(\d+) kB", read("/proc/meminfo"))}
        return {"total": sizes["MemTotal"], "used": sizes["MemTotal"] - sizes["MemAvailable"]}

    def disks(self):
        found = {}
        for line in read("/proc/self/mounts").splitlines():
            source, place = line.split()[:2]
            place = re.sub(r"\\(\d{3})", lambda m: chr(int(m.group(1), 8)), place)
            if source.startswith("/dev/") and not source.startswith("/dev/loop"):
                if source not in found or len(place) < len(found[source]):
                    found[source] = place
        disks = []
        for source, place in sorted(found.items(), key=lambda d: len(d[1])):
            try:
                size = os.statvfs(place)
            except OSError:
                continue
            total = size.f_blocks * size.f_frsize
            if total:
                disks.append({"name": os.path.basename(source), "place": place, "total": total,
                              "used": total - size.f_bfree * size.f_frsize})
        return disks

    def network(self):
        # The connection in use is the one the default route goes through.
        route = next((l.split()[0] for l in read("/proc/net/route").splitlines()[1:] if l.split()[1] == "00000000"), "")
        base = "/sys/class/net/%s/statistics/" % route
        now = (route, time.monotonic(), number(base + "rx_bytes") or 0, number(base + "tx_bytes") or 0)
        before, self.net_before = self.net_before, now
        same = before and before[0] == route and now[1] > before[1]
        speed = [max(0, (now[i] - before[i]) / (now[1] - before[1])) if same else 0 for i in (2, 3)]
        return {"name": route, "down": speed[0], "up": speed[1], "totalDown": now[2], "totalUp": now[3]}

    def everything(self):
        return {"cpu": self.cpu(), "gpu": self.gpu(), "memory": self.memory(), "disks": self.disks(),
                "network": self.network()}


def main():
    stats, watching = Stats(), False
    stats.network()
    due = 0
    while True:
        ready = select.select([sys.stdin], [], [], max(0, due - time.monotonic()))[0]
        if ready:
            line = sys.stdin.readline()
            if not line:
                return
            if line.strip() == "watch" and not watching:
                stats.cpu(), stats.gpu()  # start of a short first measurement
                due = time.monotonic() + 0.15
            watching = line.strip() == "watch"
            continue
        print(json.dumps(stats.everything() if watching else {"network": stats.network()}), flush=True)
        due = time.monotonic() + (1 if watching else 2)


try:
    main()
except (KeyboardInterrupt, BrokenPipeError):
    pass
