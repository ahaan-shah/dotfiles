"""winshot.py — a picture of one window, wherever it is (2026-12-24).

Ahaan asked for a screenshot of Brave and was taken to Brave, which was then
fullscreened and put back: "it should be able to take screenshots without
changing screens and all. Thats the point sorta". A rectangle of the screen
(grim -g) can only hold what is on the screen, so the window had to be brought
there. This asks Hyprland for the window itself, by address: hidden workspace,
scrolled off the side, under another one, all the same, and nothing moves.

It is hyprland-toplevel-export-v1, what the dock's and Alt-Tab's previews use,
spoken by hand over the socket because there is no Wayland package for Python
here. `grim -T` (1.5) was tried first: right for a window in view, but it waits
for the window to draw its next frame, and one out of view has none to draw: it
hung on Brave until killed. `ignore_damage` below is the difference.
"""
import mmap
import os
import select
import socket
import struct
import subprocess
import time


class NoShot(Exception):
    pass


MANAGER = "hyprland_toplevel_export_manager_v1"
# wl_shm's numbers for the formats Hyprland offers, as ImageMagick reads them.
FORMATS = {0: ("bgra", 8), 1: ("bgra", 8), 0x34324241: ("rgba", 8), 0x34324258: ("rgba", 8)}


class _Wire:
    """Just enough of Wayland: numbered objects, 32-bit words, one fd."""
    def __init__(self, end):
        name = os.environ.get("WAYLAND_DISPLAY") or "wayland-1"
        self.s = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
        self.s.connect(name if name.startswith("/") else os.path.join(os.environ.get("XDG_RUNTIME_DIR", ""), name))
        self.last, self.buf, self.end = 1, b"", end

    def new(self):
        self.last += 1
        return self.last

    def send(self, obj, op, fmt="", *args, fd=None):
        body = b""
        for f, a in zip(fmt, args):
            if f == "s":
                a = a.encode() + b"\0"
                body += struct.pack("=I", len(a)) + a + b"\0" * (-len(a) % 4)
            else:
                body += struct.pack("=" + f, a)
        m = struct.pack("=II", obj, (len(body) + 8) << 16 | op) + body
        if fd is None:
            self.s.sendall(m)
        else:
            socket.send_fds(self.s, [m], [fd])

    def next(self):
        """-> (object, event, its bytes)."""
        while True:
            if len(self.buf) >= 8:
                obj, w = struct.unpack_from("=II", self.buf)
                if len(self.buf) >= w >> 16:
                    body, self.buf = self.buf[8:w >> 16], self.buf[w >> 16:]
                    if obj == 1 and w & 0xffff == 0:        # wl_display.error
                        raise NoShot("Hyprland refused the capture: " + body[12:].split(b"\0")[0].decode("utf-8", "replace"))
                    return obj, w & 0xffff, body
            left = self.end - time.monotonic()
            if left <= 0 or not select.select([self.s], [], [], left)[0]:
                raise NoShot("Hyprland did not answer in time")
            d = self.s.recv(65536)
            if not d:
                raise NoShot("Hyprland closed the connection")
            self.buf += d


def window(address, timeout=3.0):
    """The window at this address ("0x55…", from hyprctl) -> PNG bytes."""
    return png(grab(address, timeout))


def png(raw):
    """0.3 s of the 0.4 a picture takes: apart, so a view can go back first."""
    kind, depth, wide, high, flip, data = raw
    try:
        r = subprocess.run(["magick", "-size", f"{wide}x{high}", "-depth", str(depth), kind + ":-", "-alpha", "off",
                            *(["-flip"] if flip else []), "png:-"], input=data, capture_output=True, timeout=30)
    except (OSError, subprocess.TimeoutExpired) as e:
        raise NoShot(str(e))
    if not r.stdout:
        raise NoShot("the picture could not be saved")
    return r.stdout


def grab(address, timeout=3.0):
    """-> (magick's name for the format, depth, width, height, upside down, pixels)."""
    try:
        w = _Wire(time.monotonic() + timeout)
    except OSError as e:
        raise NoShot(f"no connection to Hyprland ({e})")
    fd = None
    try:
        reg, done = w.new(), w.new()
        w.send(1, 1, "I", reg)                              # get_registry
        w.send(1, 0, "I", done)                             # sync: the list is over
        have = {}
        while True:
            obj, ev, b = w.next()
            if obj == done:
                break
            if obj == reg and ev == 0:
                n, size = struct.unpack_from("=II", b)
                have[b[8:8 + size - 1].decode()] = n
        if MANAGER not in have or "wl_shm" not in have:
            raise NoShot("this Hyprland cannot capture a single window")
        shm, man, frame = w.new(), w.new(), w.new()
        w.send(reg, 0, "IsII", have["wl_shm"], "wl_shm", 1, shm)
        w.send(reg, 0, "IsII", have[MANAGER], MANAGER, 1, man)
        # No cursor in it. The handle is the low half of the address.
        w.send(man, 0, "IiI", frame, 0, int(address, 16) & 0xffffffff)
        flip, mem = 0, None
        while True:
            obj, ev, b = w.next()
            if obj != frame:
                continue
            if ev == 0 and mem is None:                     # buffer: what it wants to be given
                fmt, wide, high, stride = struct.unpack("=IIII", b)
                if fmt not in FORMATS or stride != wide * 4:
                    raise NoShot(f"an unknown picture format ({fmt:#x})")
                fd = os.memfd_create("eve-winshot")
                os.ftruncate(fd, stride * high)
                mem = mmap.mmap(fd, stride * high)
                pool, buf = w.new(), w.new()
                w.send(shm, 0, "Ii", pool, stride * high, fd=fd)
                w.send(pool, 0, "IiiiiI", buf, 0, wide, high, stride, fmt)
                w.send(frame, 0, "Ii", buf, 1)              # copy, ignore_damage: now, not at its next frame
            elif ev == 2:
                flip = struct.unpack("=I", b)[0] & 1
            elif ev == 3:
                break
            elif ev == 4:
                raise NoShot("Hyprland could not capture that window")
        return (*FORMATS[fmt], wide, high, flip, mem[:])
    except (OSError, ValueError, struct.error) as e:
        raise NoShot(str(e))
    finally:
        w.s.close()
        if fd is not None:
            os.close(fd)
