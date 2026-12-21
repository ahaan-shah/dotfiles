#!/usr/bin/env python3
# mic-meter.py <pulse source>
#
# The capture bar's live mic level: one number 0..1 per line, ~20 a second,
# until killed. Run by scripts/capture-probe.sh meter, read line by line by a
# Quickshell Process in shell/CaptureBar.qml, which stops it when the bar
# closes or the mic is disarmed.
#
# parec, not pw-record: it takes the same source NAMES `pactl list sources`
# gives (which is what the bar lists and gsr's -a takes), and --raw at 8 kHz
# mono is 800 bytes per 50 ms — nothing to decode and next to no CPU.
#
# The number is the PEAK of each 50 ms block, mapped from -60..0 dBFS onto
# 0..1. Peak rather than RMS because the question the meter answers is "is
# this mic hearing me", and speech is spiky: RMS sat in the bottom bar for
# ordinary talking in the reference design. Log rather than linear because
# linear puts normal speech (-30 dBFS ≈ 0.03) at nothing.
#
# The parec child dies with this process (PR_SET_PDEATHSIG). Quickshell
# stopping the Process signals only this one; without the death signal parec
# would sit holding the mic open until its next write failed.
import ctypes
import math
import signal
import subprocess
import sys

def die_with_parent():
    libc = ctypes.CDLL("libc.so.6", use_errno=True)
    libc.prctl(1, signal.SIGTERM)  # PR_SET_PDEATHSIG

def main():
    if len(sys.argv) != 2:
        print("usage: mic-meter.py <source>", file=sys.stderr)
        return 2
    rate, block = 8000, 400  # 400 samples = 50 ms
    p = subprocess.Popen(
        ["parec", "--raw", "--format=s16le", "--channels=1",
         "--rate=%d" % rate, "--latency-msec=50", "-d", sys.argv[1]],
        stdout=subprocess.PIPE, stderr=subprocess.DEVNULL,
        preexec_fn=die_with_parent)
    need = block * 2
    out = sys.stdout
    try:
        while True:
            buf = p.stdout.read(need)
            if not buf or len(buf) < need:
                break
            peak = max(abs(v) for v in memoryview(buf).cast("h")) / 32768.0
            db = 20 * math.log10(peak) if peak > 0 else -120
            out.write("%.3f\n" % max(0.0, min(1.0, (db + 60) / 60)))
            out.flush()
    except (BrokenPipeError, KeyboardInterrupt):
        pass
    finally:
        p.terminate()
    return 0

if __name__ == "__main__":
    sys.exit(main())
