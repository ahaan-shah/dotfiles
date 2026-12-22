"""pictures.py — a picture a model may look at (2026-12-22).

Text can be masked before it is sent; a screenshot is text too, only drawn.
So every picture goes through here first, whatever it is (a screenshot, a
photo, a page of a PDF): it is read by tesseract ON THIS MACHINE, the same
rules as privacy.py find what is personal in it, and those words are painted
over. What leaves is a new JPEG: no EXIF, so no GPS from a phone photo.

It is as good as the reading is. Large clean text is reliable (every email
and phone down to 12 px on a 2880x1800 test screen, dark and light); blurred, slanted or handwritten text
can be missed, and a face is just a picture. Without tesseract no picture is
sent at all.

--psm 6 on slices, measured 2026-12-22 on that screen: 12/12 per slice in
0.85 s, four at once. --psm 11 and 3 (the ones made for "sparse" pages) dropped
every email address, and the whole screen in one go took 12 s.
"""
import os
import re
import shutil
import subprocess
import tempfile
from collections import Counter
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

import privacy

TMP = Path(os.environ.get("XDG_RUNTIME_DIR") or tempfile.gettempdir()) / "eve/pictures"      # tmpfs
EDGE = 1920             # the providers shrink past about this themselves
ZOOM = 1.5              # small text is read enlarged: at 1 it missed half the emails under 19 px, at 1.5 none
SLICE = 480             # px of height per reading, plus OVER so no line is cut
OVER = 70


class NoPicture(Exception):
    pass


def _run(argv, data=None, timeout=30):
    env = dict(os.environ, OMP_THREAD_LIMIT="1")
    try:
        return subprocess.run(argv, input=data, capture_output=True, timeout=timeout, env=env)
    except FileNotFoundError:
        raise NoPicture(f"{argv[0]} is not installed, so EVE could not check the picture for private details")
    except subprocess.TimeoutExpired:
        raise NoPicture("checking the picture for private details took too long")


def _read_slice(base, w, h, y, zoom=1):
    # -depth 8: magick writes a 16-bit PGM by default, which tesseract reads
    # as noise ("Tire owlek brown" for "the quick brown"), so nothing personal
    # was found on a screen with 44 email addresses on it (2026-12-22).
    crop = ["magick", str(base), "-crop", f"{w}x{h}+0+{y}", "+repage", "-colorspace", "gray"]
    if zoom != 1:
        crop += ["-resize", f"{zoom * 100}%"]
    pgm = _run(crop + ["-depth", "8", "pgm:-"]).stdout
    head = pgm[:40].split(None, 4)
    body = pgm[-int(head[1]) * int(head[2]):] if len(head) > 3 else b""
    if body and sum(body[::997]) / len(body[::997]) < 115:       # a dark screen: it wants dark on light
        pgm = pgm[:len(pgm) - len(body)] + body.translate(bytes(range(255, -1, -1)))
    tsv = _run(["tesseract", "-", "-", "--psm", "6", "tsv"], pgm).stdout.decode("utf-8", "replace")
    out = []
    for line in tsv.splitlines()[1:]:
        f = line.split("\t")
        if len(f) == 12 and f[0] == "5" and f[11].strip():
            x, yy, ww, hh = (int(int(v) / zoom) for v in f[6:10])
            out.append((f"{f[2]}.{f[3]}.{f[4]}", f[11].strip(), x, yy + y, ww, hh))
    return out


def _spans(words, vault, counts, light=False):
    """The boxes to paint over in one slice, judged on its whole text, so a
    label on one line and an address over two are seen together."""
    text, at, last = "", [], None
    for line, t, *_ in words:
        text += "" if last is None else " " if line == last else "\n"
        at.append((len(text), len(text) + len(t)))
        text += t
        last = line
    hits = privacy.find(text, words=vault.words(), light=light)
    # A reading garbles an address often enough (l for 1, a lost dot) that
    # anything with an @ in the middle goes.
    if not light:
        hits += [(a, b, "email") for (a, b), w in zip(at, words) if re.search(r"\w@\w", w[1])]
    boxes = {}
    for s, e, k in hits:
        for i, (a, b) in enumerate(at):
            if a < e and b > s and i not in boxes:
                boxes[i] = k
        counts[k] += 1
    return [words[i][2:] for i in boxes], text


def safe(src, vault, black=(), edge=EDGE, light=False):
    """src: a path or bytes. black: rectangles (x, y, w, h) painted over
    unread (private windows). -> (jpeg bytes, Counter of what was covered,
    the text that was read). Raises NoPicture rather than send one unchecked."""
    if not shutil.which("tesseract"):
        raise NoPicture("tesseract is not installed, so EVE could not check the picture for private details")
    TMP.mkdir(mode=0o700, parents=True, exist_ok=True)
    d = Path(tempfile.mkdtemp(dir=TMP))
    try:
        if isinstance(src, bytes):
            (d / "src").write_bytes(src)
            src = d / "src"
        base = d / "base.png"
        _run(["magick", f"{src}[0]", "-auto-orient", "-strip", "-background", "white", "-alpha", "remove",
              "-resize", "3200x3200>", "-define", "png:compression-level=1", str(base)], timeout=40)
        dims = _run(["magick", "identify", "-format", "%w %h", str(base)]).stdout.split() if base.exists() else []
        if len(dims) != 2:
            raise NoPicture("could not read that picture")
        w, h = map(int, dims)
        if black:
            draw = [x for (a, b, c, e) in black for x in ("-draw", f"rectangle {a},{b} {a + c},{b + e}")]
            _run(["magick", str(base), "-fill", "black", *draw, str(base)])
        ys = list(range(0, max(1, h - OVER), SLICE))
        with ThreadPoolExecutor(4) as ex:
            slices = list(ex.map(lambda y: _read_slice(base, w, min(SLICE + OVER, h - y), y, ZOOM), ys))
        counts, boxes, texts = Counter(), [], []
        for words in slices:
            b, t = _spans(words, vault, counts, light)
            boxes += b
            texts.append(t)
        draw = [x for (a, b, c, e) in boxes for x in ("-draw", f"rectangle {a - 4},{b - 4} {a + c + 4},{b + e + 4}")]
        jpg = _run(["magick", str(base), "-fill", "#444", *draw, "-resize", f"{edge}x{edge}>", "-quality", "86", "jpg:-"]).stdout
        if not jpg:
            raise NoPicture("could not prepare that picture")
        return jpg, counts, "\n".join(texts)
    finally:
        shutil.rmtree(d, ignore_errors=True)


def read(src):
    """Only the words (a scanned page)."""
    class _None:
        def words(self):
            return None
    return safe(src, _None())[2]


# ── the screen ──────────────────────────────────────────────────────────
# He asked her to look, so she sees what he sees. Two exceptions, blacked out
# before the picture is even read: password managers always, and a private tab
# or a bank page that only happens to be open beside the window he is in.
VAULTS = re.compile(r"(?i)keepass|bitwarden|1password|proton ?pass|enpass|seahorse|kwallet|gnome-keyring|authenticator|veracrypt"
                    r"|polkit|pinentry|password manager")
BESIDE = re.compile(r"(?i)private browsing|incognito|inprivate|net ?banking|internet ?banking|online banking|\bbank\b.*(?:log ?in|account)")


def private_windows(clients, monitors, area, scale):
    """The rectangles to black out, in the capture's own pixels. area: the
    captured (x, y, w, h) in layout coordinates."""
    shown = {m.get("activeWorkspace", {}).get("id") for m in monitors} | \
            {m.get("specialWorkspace", {}).get("id") for m in monitors if m.get("specialWorkspace", {}).get("name")}
    out, names = [], []
    for c in clients:
        if not c.get("mapped", True) or c.get("hidden") or c.get("workspace", {}).get("id") not in shown:
            continue
        who = f"{c.get('class', '')} {c.get('initialTitle', '')} {c.get('title', '')}"
        focused = c.get("focusHistoryID") == 0
        if not (VAULTS.search(who) or (BESIDE.search(who) and not focused)):
            continue
        x, y = c["at"]
        w, h = c["size"]
        x0, y0 = max(x, area[0]), max(y, area[1])
        x1, y1 = min(x + w, area[0] + area[2]), min(y + h, area[1] + area[3])
        if x1 > x0 and y1 > y0:
            out.append(tuple(round(v * scale) for v in (x0 - area[0], y0 - area[1], x1 - x0, y1 - y0)))
            names.append(c.get("class") or "a window")
    return out, names
