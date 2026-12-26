#!/usr/bin/env python3
# sys-stats.py [seconds between samples, default 2]
#
# What the bar's System panel (shell/SystemPanel.qml) shows: one JSON object
# per line until killed. The panel runs it only while it is open, so a closed
# panel costs nothing. The first line comes after 0.3 s, because every CPU
# figure is a difference between two readings.
#
# /proc and /sys only, and a key whose source is missing is left out (the
# panel hides that row). NOTHING HERE TOUCHES THE dGPU beyond reading its
# runtime_status, which does not wake it: nvidia-smi every 2 s would, and
# would then hold it awake for as long as the panel was up.
#
# A process's CPU is a share of the whole CPU, so the list adds up to the
# panel's own CPU bar. It was btop's per-core figure, as btop is set here, at
# first: 766% under a bar reading 40% made no sense (Ahaan, 2026-12-27).
# Processes are added up by program, or three browser tabs would be the list.
#
# Memory is PSS, where shared pages are split between their users: a browser's
# RSS added up over its processes counts the same pages once each. Reading PSS
# for everything took 0.18 s (151 processes), so RSS picks the candidates and
# only those are read, every third sample.
import glob
import json
import os
import re
import sys
import time

TICK = os.sysconf("SC_CLK_TCK")
PAGE = os.sysconf("SC_PAGE_SIZE")
INTERP = re.compile(r"^(python[\d.]*|node|bun|deno|ruby|perl|bash|sh|zsh|lua[\d.]*)$")


def read(path):
    try:
        with open(path, errors="replace") as f:
            return f.read().strip()
    except OSError:                     # gone, or a sensor that will not answer
        return ""


def number(path):
    try:
        return int(read(path))
    except ValueError:
        return None


def cpu_list(text):                     # "0-3,8" -> {0,1,2,3,8}
    out = set()
    for part in text.split(","):
        a, _, b = part.partition("-")
        if a.isdigit():
            out.update(range(int(a), int(b or a) + 1))
    return out


def find_sensors():
    """(cpu temperature, ssd temperature, fan) as paths, None where absent."""
    cpu = ssd = fan = None
    chips = {}
    for d in sorted(glob.glob("/sys/class/hwmon/hwmon*")):
        chips.setdefault(read(d + "/name"), d)
        for f in sorted(glob.glob(d + "/fan*_input")):
            # acpi_fan here has the file and answers EIO.
            if fan is None and number(f) is not None:
                fan = f
    for name, label in (("coretemp", "Package id 0"), ("k10temp", "Tctl"), ("zenpower", "Tdie")):
        for f in glob.glob(chips.get(name, "/nonexistent") + "/temp*_label"):
            if cpu is None and read(f) == label:
                cpu = f[:-6] + "_input"
    if cpu is None and "acpitz" in chips:
        cpu = chips["acpitz"] + "/temp1_input"
    if "nvme" in chips:
        ssd = chips["nvme"] + "/temp1_input"
    return cpu, ssd, fan


def find_dgpu():
    for line in read(os.path.dirname(os.path.realpath(__file__)) + "/hardware.env").splitlines() \
            or read(os.path.expanduser("~/.config/scripts/hardware.env")).splitlines():
        m = re.match(r'DGPU_PCI="?([0-9a-fA-F:.]+)', line)
        if m:
            return "/sys/bus/pci/devices/" + m.group(1) + "/power/runtime_status"
    return None


def cpu_times():
    """{cpu number, or -1 for all of them: (busy, total)}"""
    out = {}
    for line in read("/proc/stat").splitlines():
        if not line.startswith("cpu"):
            break
        f = line.split()
        t = [int(x) for x in f[1:9]]    # guest time is already inside user
        out[int(f[0][3:] or -1)] = (sum(t) - t[3] - t[4], sum(t))
    return out


def share(new, old):
    total = new[1] - old[1]
    return max(0.0, min(1.0, (new[0] - old[0]) / total)) if total > 0 else 0.0


def procs():
    """{(pid, start time): (cpu ticks, rss bytes, comm)}, no kernel threads."""
    out = {}
    for pid in os.listdir("/proc"):
        if not pid.isdigit():
            continue
        s = read("/proc/" + pid + "/stat")
        # The name is in brackets and may hold spaces and brackets itself.
        a, b = s.find("("), s.rfind(")")
        f = s[b + 2:].split()
        if a < 0 or len(f) < 22 or int(f[6]) & 0x200000:
            continue
        out[(pid, f[19])] = (int(f[11]) + int(f[12]), int(f[21]) * PAGE, s[a + 1:b])
    return out


names = {}


def name(key, comm):
    """The program's name; a script's own rather than its interpreter's."""
    # comm is part of the cache key because it changes when a shell execs.
    if (key, comm) not in names:
        args = read("/proc/" + key[0] + "/cmdline").split("\0")
        # argv[0] can hold a whole command line when a program renames itself.
        first = args[0].split(" ")[0]
        exe = os.path.basename(first)
        out = comm
        if INTERP.match(exe) or INTERP.match(comm):
            script = next((a for a in args[1:3] if a and not a.startswith("-")), "")
            if "/" in script or re.search(r"\.\w{1,4}$", script):
                out = os.path.basename(script) or comm
        elif len(comm) == 15 and exe.startswith(comm):
            out = exe                   # the kernel cuts names at 15
        names[(key, comm)] = out
    return names[(key, comm)]


def pss(pid):
    m = re.search(r"^Pss:\s+(\d+)", read("/proc/" + pid + "/smaps_rollup"), re.M)
    return int(m.group(1)) * 1024 if m else None


def top_memory(ps):
    groups = {}
    for key, (_, rss, comm) in ps.items():
        groups.setdefault(name(key, comm), []).append((key[0], rss))
    big = sorted(groups.items(), key=lambda g: -sum(r for _, r in g[1]))[:8]
    out = []
    for n, members in big:
        total = 0
        for pid, rss in members:
            p = pss(pid)                # another user's cannot be read: RSS then
            total += rss if p is None else p
        out.append({"name": n, "count": len(members), "bytes": total})
    return sorted(out, key=lambda g: -g["bytes"])[:3]


def top_cpu(ps, old, seconds, threads):
    groups = {}
    for key, (ticks, _, comm) in ps.items():
        # One that started since the last sample used all its ticks in it.
        used = ticks - old[key][0] if key in old else ticks
        g = groups.setdefault(name(key, comm), [0, 0])
        g[0] += max(0, used)
        g[1] += 1
    top = sorted(groups.items(), key=lambda g: -g[1][0])[:3]
    return [{"name": n, "count": c, "percent": round(100 * t / TICK / seconds / threads, 1)}
            for n, (t, c) in top if t > 0]


def main():
    every = float(sys.argv[1]) if len(sys.argv) > 1 else 2.0
    cpu_temp, ssd_temp, fan = find_sensors()
    dgpu = find_dgpu()
    small = cpu_list(read("/sys/devices/cpu_atom/cpus"))    # Intel's E-cores
    m = re.search(r"^model name\s*:\s*(.+)$", read("/proc/cpuinfo"), re.M)
    # "13th Gen Intel(R) Core(TM) i9-13900H" -> "Core i9-13900H"
    model = re.sub(r"\((R|TM)\)|\b\d+th Gen\b|\b(Intel|AMD)\b|\bCPU\b|@.*|\d+-Core Processor.*|\bw/.*", "",
                   m.group(1) if m else "")
    model = " ".join(model.split())

    times, ps, at = cpu_times(), procs(), time.monotonic()
    memory, n = [], 0
    time.sleep(0.3)
    while True:
        t2, p2, now = cpu_times(), procs(), time.monotonic()
        out = {"model": model, "cpu": share(t2[-1], times.get(-1, (0, 0)))}
        out["cores"] = [{"load": round(share(t2[c], times[c]), 3), "small": c in small}
                        for c in sorted(t2) if c >= 0 and c in times]
        mhz = [v for c in t2 if c >= 0
               for v in [number(f"/sys/devices/system/cpu/cpu{c}/cpufreq/scaling_cur_freq")] if v]
        if mhz:
            out["ghz"] = round(max(mhz) / 1e6, 1)
        for key, path in (("temp", cpu_temp), ("ssd", ssd_temp)):
            v = number(path) if path else None
            if v is not None:
                out[key] = round(v / 1000)
        v = number(fan) if fan else None
        if v is not None:
            out["fan"] = v
        if dgpu:
            state = read(dgpu)
            if state:
                out["dgpu"] = state == "active"

        mem = {k: int(v) * 1024 for k, v in re.findall(r"^(\w+):\s+(\d+) kB", read("/proc/meminfo"), re.M)}
        out["ram"] = {"used": mem["MemTotal"] - mem["MemAvailable"], "total": mem["MemTotal"]}
        if mem.get("SwapTotal"):
            out["swap"] = {"used": mem["SwapTotal"] - mem["SwapFree"], "total": mem["SwapTotal"]}
        d = os.statvfs("/")
        # df's sum: the blocks kept for root are in neither figure.
        used = (d.f_blocks - d.f_bfree) * d.f_frsize
        out["disk"] = {"used": used, "total": used + d.f_bavail * d.f_frsize}

        out["topCpu"] = top_cpu(p2, ps, now - at, max(1, len(t2) - 1))
        if n % 3 == 0:
            memory = top_memory(p2)
        out["topMem"] = memory
        for k in [k for k in names if k[0] not in p2]:
            del names[k]
        try:
            print(json.dumps(out), flush=True)
        except BrokenPipeError:         # the shell went without stopping us
            os._exit(0)
        times, ps, at, n = t2, p2, now, n + 1
        time.sleep(every)


try:
    main()
except KeyboardInterrupt:
    pass
