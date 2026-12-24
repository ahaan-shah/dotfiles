#!/usr/bin/env python3
"""cursor-theme.py: the rounded Bibata arrow, in the current palette.

Reads ~/.cache/wal/colors.json and writes ~/.local/share/icons/Hyprahaan-Cursor,
a recoloured copy of Bibata-Modern-Classic (black fill, white outline). Prints
"arrow" once every still cursor is written and "done" after the two animated
ones, which are most of the work, so palette.sh can show the first without
waiting for the second. Prints nothing if the colours were already in place.

Why recolour the shipped files rather than build a theme (2026-12-24): Bibata's
own build wants its SVGs plus clickgen, and neither is installed. The XCursor
files hold plain premultiplied ARGB, and this theme is only black and white
plus a few coloured badges, so the two colours can be swapped per pixel.
Hotspots and animation frames are Bibata's.

    fill    = color9, the accent the rest of the UI uses. Under pywal, color7,
              the bar's text colour
    outline = the palette's background

A named palette's color9 is an accent somebody chose; pywal's is its first pick
from the picture and usually the dullest. The most colourful of the six was
tried in between, and Ahaan wanted the text's colour (2026-12-24).

It was the other way around for its first hour, and Ahaan found it hard to see:
the fill is most of the arrow, so filled with the background it was a hole in
our own windows with a thin line around it.

A cursor has to show on any window, not just ours, and two tones do that only
if they differ from each other: whatever is underneath cannot match both. Some
accents are close to their own background (pywal on a dark photo gave #5D6072
on #11171e, 2.9:1), so the accent is lightened on a dark palette, darkened on a
light one, until it reaches MIN_CONTRAST. Toward white or black and not toward
the foreground, which took the hue with it: at 7:1 everforest's teal came out
beige and catppuccin-latte's blue grey.

Only SIZES are kept of Bibata's fourteen. The time this takes is time the cursor
spends in the old colours, and it was 1.1 s with all of them. At 24 px a monitor
at scale 1 asks for 24, at 2 for 48, and in between the nearest is used. A new
XCURSOR_SIZE needs its own size, and its double, in the list.
"""
import fcntl
import json
import os
import re
import struct
import sys
from pathlib import Path

NAME = "Hyprahaan-Cursor"
HOME = Path.home()
SOURCE = Path(os.environ.get("CURSOR_SOURCE", "/usr/share/icons/Bibata-Modern-Classic"))
DEST = HOME / ".local/share/icons" / NAME
COLORS = HOME / ".cache/wal/colors.json"
MIN_CONTRAST = 7
SIZES = (24, 32, 48, 64)
ANIMATED = ("left_ptr_watch", "wait")  # 54 frames each
IMAGE = 0xFFFD0002  # XCursor's chunk type for a picture


def rgb(text):
    if not re.fullmatch(r"#[0-9A-Fa-f]{6}", text or ""):
        sys.exit(f"cursor-theme: not a colour: {text!r}")
    return tuple(int(text[i:i + 2], 16) for i in (1, 3, 5))


def luminance(c):
    lin = [v / 12.92 if v <= 0.03928 else ((v + 0.055) / 1.055) ** 2.4
           for v in (x / 255 for x in c)]
    return 0.2126 * lin[0] + 0.7152 * lin[1] + 0.0722 * lin[2]


def contrast(a, b):
    hi, lo = sorted((luminance(a), luminance(b)), reverse=True)
    return (hi + 0.05) / (lo + 0.05)


def readable(accent, ground):
    """The accent, moved only as far as it takes to stand off the ground."""
    pole = 255 if luminance(ground) < 0.18 else 0
    for step in range(21):
        c = tuple(round(v + (pole - v) * step / 20) for v in accent)
        if contrast(c, ground) >= MIN_CONTRAST:
            break
    return c


class Recolour(dict):
    """Pixel -> pixel, worked out once per distinct value.

    Split a premultiplied pixel into white (its smallest channel), black (alpha
    less its largest) and whatever colour is left, then swap white and black.
    It is linear, so antialiased edges stay smooth, and the green, red and
    rainbow parts of copy, no-drop and wait come through untouched.

    The two swaps are tables of whole pixels, added in one go. Rounding down
    keeps each channel within alpha, so no channel can carry into the next.
    """

    def __init__(self, fill, outline):
        super().__init__()
        self.black, self.white = (
            [v * r // 255 << 16 | v * g // 255 << 8 | v * b // 255 for v in range(256)]
            for r, g, b in (fill, outline))

    def __missing__(self, px):
        r, g, b = px >> 16 & 255, px >> 8 & 255, px & 255
        lo, hi = (r, g) if r < g else (g, r)
        if b < lo:
            lo = b
        elif b > hi:
            hi = b
        out = self[px] = (px - lo * 0x10101 + self.white[lo]
                          + self.black[(px >> 24) - hi])
        return out


def recolour_file(path, table):
    data = path.read_bytes()
    if data[:4] != b"Xcur":
        sys.exit(f"cursor-theme: not an XCursor file: {path}")
    header, version, count = struct.unpack_from("<III", data, 4)
    toc = [struct.unpack_from("<III", data, header + 12 * i) for i in range(count)]
    toc = [t for t in toc if t[0] == IMAGE and t[1] in SIZES]
    entries, chunks = bytearray(), bytearray()  # bytes += copies it all each time
    start = 16 + 12 * len(toc)
    for kind, nominal, pos in toc:
        size, _, _, _, w, h = struct.unpack_from("<6I", data, pos)
        fmt = f"<{w * h}I"
        pixels = struct.unpack_from(fmt, data, pos + size)
        entries += struct.pack("<III", kind, nominal, start + len(chunks))
        chunks += data[pos:pos + size] + struct.pack(fmt, *[table[p] for p in pixels])
    return b"Xcur" + struct.pack("<III", 16, version, len(toc)) + entries + chunks


def replace(path, write):
    """Through a temp name, so an app loading the theme never sees half a file."""
    tmp = path.with_name(f".{path.name}.tmp")
    tmp.unlink(missing_ok=True)
    write(tmp)
    os.replace(tmp, path)


def main():
    if not (SOURCE / "cursors").is_dir():
        sys.exit(f"cursor-theme: {SOURCE} is not installed")
    cursors = DEST / "cursors"
    cursors.mkdir(parents=True, exist_ok=True)

    # Two quick palette changes run two of these. The second waits, and reads
    # the colours only once it has the lock, so the newest palette wins.
    with open(DEST / ".lock", "w") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)
        wal = json.loads(COLORS.read_text())
        outline = rgb(wal["special"]["background"])
        # A palette file says "None" here; pywal puts the picture's path.
        named = wal.get("wallpaper", "None") == "None"
        fill = readable(rgb(wal["colors"]["color9" if named else "color7"]), outline)

        # No Directories= key: that is how ui-prefs.sh tells a cursor theme
        # from an icon theme, and this one must stay off the Icons page. The
        # comment is also the stamp that says which colours are in the files,
        # so it is written last.
        index = ("[Icon Theme]\n"
                 f"Name={NAME}\n"
                 "Comment=Bibata Modern in the palette's colours, "
                 "fill #%02x%02x%02x outline #%02x%02x%02x. "
                 "Generated by cursor-theme.py\n"
                 "Inherits=Bibata-Modern-Classic\n") % (*fill, *outline)
        stamp = DEST / "index.theme"
        if stamp.is_file() and stamp.read_text() == index:
            return

        table = Recolour(fill, outline)
        sources = list((SOURCE / "cursors").iterdir())
        for src in sources:
            if src.is_symlink():
                replace(cursors / src.name, lambda t: t.symlink_to(os.readlink(src)))
            elif src.name not in ANIMATED:
                data = recolour_file(src, table)
                replace(cursors / src.name, lambda t: t.write_bytes(data))
        print("arrow", flush=True)
        for name in ANIMATED:
            data = recolour_file(SOURCE / "cursors" / name, table)
            replace(cursors / name, lambda t: t.write_bytes(data))
        replace(stamp, lambda t: t.write_text(index))
    print("done")


if __name__ == "__main__":
    main()
