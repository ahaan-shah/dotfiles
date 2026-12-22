"""docs.py — any file, any size, a part at a time (2026-12-22).

Ahaan: "i wanna be able to feed any file regardless of size. earlier id give a
100+ page pdf and the whole thing wouldnt go through." There were four limits
stacked up: 60 pages of a PDF, 100k characters of an attachment, 5 MB of a text
file, 20 MB of a PDF, each cutting quietly.

Nothing is cut now. A file is a Doc with numbered parts, each small enough to
come back in one tool result, made when asked for:

    a PDF              its pages; one with no text in it is read by tesseract
    text, code, logs   by position in the file, so 5 GB costs what 5 KB does
    Word, slides, sheets, OpenDocument, EPUB, HTML, notebooks    their text
    old Office files   through LibreOffice, to PDF
    video, sound, archives, anything else    what it is and what is in it

No rules here: whether a file may be read is policy.py's, what its words look
like when they go is privacy.py's. broker.py does both around every call.
"""
import html
import json
import os
import re
import shutil
import subprocess
import tempfile
import zipfile
from concurrent.futures import ThreadPoolExecutor
from html.parser import HTMLParser
from pathlib import Path

PART = 60_000                   # characters; broker.py sets it per provider
UNPACK = 300_000_000            # bytes read out of one zip-shaped file
TMP = Path(os.environ.get("XDG_RUNTIME_DIR") or tempfile.gettempdir()) / "eve/docs"
OLD_OFFICE = {".doc", ".xls", ".ppt", ".rtf", ".pps", ".wpd"}
ZIPPED = {".docx", ".pptx", ".xlsx", ".odt", ".ods", ".odp", ".epub", ".docm", ".xlsm", ".pptm"}
MEDIA = {".mp4", ".mkv", ".webm", ".mov", ".avi", ".m4v", ".mp3", ".flac", ".ogg", ".opus", ".wav", ".m4a", ".aac"}
ARCHIVE = {".zip", ".tar", ".gz", ".tgz", ".xz", ".zst", ".bz2", ".7z", ".rar", ".jar", ".iso", ".apk"}


class Unreadable(Exception):
    pass


def _sh(argv, timeout=60, binary=False):
    try:
        r = subprocess.run(argv, capture_output=True, timeout=timeout, stdin=subprocess.DEVNULL)
    except FileNotFoundError:
        raise Unreadable(f"{argv[0]} is not installed")
    except subprocess.TimeoutExpired:
        raise Unreadable(f"{argv[0]} took too long on it")
    return r.stdout if binary else r.stdout.decode("utf-8", "replace")


def tidy(t):
    """-layout keeps columns with runs of spaces, which were most of a PDF's
    size (416k characters for 116 pages). Three still read as a column."""
    t = re.sub(r"[ \t]{4,}", "   ", t.replace("\r", ""))
    return re.sub(r"\n[ \t]*(?:\n[ \t]*){2,}", "\n\n", t)


class _Text(HTMLParser):
    BLOCK = {"p", "div", "br", "li", "tr", "h1", "h2", "h3", "h4", "h5", "h6", "section", "article", "pre", "table"}

    def __init__(self):
        super().__init__(convert_charrefs=True)
        self.out, self.skip = [], 0

    def handle_starttag(self, tag, attrs):
        if tag in ("script", "style", "noscript"):
            self.skip += 1
        elif tag in self.BLOCK:
            self.out.append("\n")

    def handle_endtag(self, tag):
        if tag in ("script", "style", "noscript"):
            self.skip = max(0, self.skip - 1)
        elif tag in self.BLOCK:
            self.out.append("\n")

    def handle_data(self, d):
        if not self.skip:
            self.out.append(d)


def from_html(s):
    p = _Text()
    p.feed(s)
    return tidy("".join(p.out))


def _zip_text(p):
    z = zipfile.ZipFile(p)
    left = [UNPACK]

    def get(name):
        try:
            i = z.getinfo(name)
        except KeyError:
            return ""
        left[0] -= i.file_size
        if left[0] < 0:
            raise Unreadable("it unpacks to more than 300 MB")
        return z.read(name).decode("utf-8", "replace")

    def num(n):
        return int(re.search(r"(\d+)\.xml$", n)[1])
    names, ext = z.namelist(), p.suffix.lower()

    def runs(x, para, text):
        out = []
        for m in re.split(rf"</{para}>", x):
            m = re.sub(r"<(?:\w+:)?(?:tab|br|cr)\b[^>]*/>", "\t", m)
            out.append("".join(html.unescape(t) if t else "\t" for t in re.findall(rf"<{text}(?:\s[^>]*)?>([^<]*)</{text}>|\t", m)))
        return "\n".join(out)
    if ext.startswith(".doc"):
        extra = [n for n in names if re.fullmatch(r"word/(?:footnotes|endnotes|comments)\.xml", n)]
        return tidy("\n\n".join(runs(get(n), "w:p", "w:t") for n in ["word/document.xml"] + extra))
    if ext.startswith(".ppt"):
        out = []
        for n in sorted((n for n in names if re.fullmatch(r"ppt/slides/slide\d+\.xml", n)), key=num):
            notes = get(f"ppt/notesSlides/notesSlide{num(n)}.xml")
            out.append(f"[slide {num(n)}]\n" + runs(get(n), "a:p", "a:t") + ("\n(notes) " + runs(notes, "a:p", "a:t") if notes else ""))
        return tidy("\n\n".join(out))
    if ext.startswith(".xls"):
        shared = ["".join(html.unescape(t) for t in re.findall(r"<t(?:\s[^>]*)?>([^<]*)</t>", s))
                  for s in re.findall(r"<si>(.*?)</si>", get("xl/sharedStrings.xml"), re.S)]
        titles = [html.unescape(t) for t in re.findall(r'<sheet [^>]*?name="([^"]*)"', get("xl/workbook.xml"))]
        out = []
        for i, n in enumerate(sorted((n for n in names if re.fullmatch(r"xl/worksheets/sheet\d+\.xml", n)), key=num)):
            out.append(f"[sheet: {titles[i] if i < len(titles) else i + 1}]")
            for row in re.findall(r"<row\b[^>]*>(.*?)</row>", get(n), re.S):
                cells = []
                for attrs, body in re.findall(r"<c\b([^>]*?)(?:/>|>(.*?)</c>)", row, re.S):
                    v = re.search(r"<v>([^<]*)</v>", body or "")
                    if 't="s"' in attrs and v:
                        cells.append(shared[int(v[1])] if int(v[1]) < len(shared) else "")
                    elif 't="inlineStr"' in attrs:
                        cells.append("".join(html.unescape(t) for t in re.findall(r"<t(?:\s[^>]*)?>([^<]*)</t>", body)))
                    else:
                        cells.append(html.unescape(v[1]) if v else "")
                if any(cells):
                    out.append("\t".join(cells))
        return "\n".join(out)
    if ext.startswith(".od"):
        x = re.sub(r"</text:(?:p|h)>|</table:table-row>|<text:line-break/>", "\n", get("content.xml"))
        return tidy(html.unescape(re.sub(r"<[^>]+>", "", re.sub(r"</table:table-cell>|<text:tab/>", "\t", x))))
    # EPUB: the chapters, in the order the book's own list gives.
    opf = next((n for n in names if n.endswith(".opf")), None)
    order = []
    if opf:
        x, base = get(opf), opf.rsplit("/", 1)[0] + "/" if "/" in opf else ""
        items = {}
        for t in re.findall(r"<item\b[^>]*>", x):
            i, h = re.search(r'\bid="([^"]+)"', t), re.search(r'\bhref="([^"]+)"', t)
            if i and h:
                items[i[1]] = base + h[1]
        order = [items[i] for i in re.findall(r'<itemref\b[^>]*idref="([^"]+)"', x) if i in items]
    order = order or sorted(n for n in names if re.search(r"\.x?html?$", n))
    return "\n\n".join(from_html(get(n)) for n in order)


def _to_pdf(p):
    """Through LibreOffice, with a profile of its own: with his, an open
    LibreOffice takes the job over and nothing is written."""
    TMP.mkdir(mode=0o700, parents=True, exist_ok=True)
    d = Path(tempfile.mkdtemp(dir=TMP))
    _sh(["soffice", f"-env:UserInstallation=file://{TMP}/office", "--headless", "--norestore", "--convert-to", "pdf",
         "--outdir", str(d), str(p)], timeout=100)
    out = next(d.glob("*.pdf"), None)
    if not out:
        raise Unreadable("LibreOffice could not open it")
    return out


class Doc:
    """kind: "pages" (a PDF), "text" (pieces of a text), "bytes" (a text file
    read by position), "about" (only a description)."""

    def __init__(self, path, part=PART):
        self.path, self.size, self.about, self.unit = Path(path), os.path.getsize(path), "", "part"
        self.part_size, self.pdf, self._cache = part, None, {}
        ext = self.path.suffix.lower()
        with open(path, "rb") as f:
            head = f.read(8192)
        if head[:5] == b"%PDF-":
            self._pdf(self.path)
        elif ext in ZIPPED and head[:2] == b"PK":
            self._text(_zip_text(self.path))
        elif ext in OLD_OFFICE and (head[:4] == b"\xd0\xcf\x11\xe0" or head[:5] == b"{\\rtf"):
            self._pdf(_to_pdf(self.path))
        elif ext in MEDIA:
            self._describe(self._media())
        elif ext in ARCHIVE:
            self._describe("An archive. What is in it:\n" + _sh(["bsdtar", "-tf", str(path)])[:200_000])
        elif b"\x00" in head and not head.startswith((b"\xff\xfe", b"\xfe\xff")):
            self._describe("Not a text file: " + _sh(["file", "-b", "--", str(path)]).strip())
        elif head.startswith((b"\xff\xfe", b"\xfe\xff")):
            self._text(self.path.read_bytes().decode("utf-16", "replace"))
        elif ext in (".html", ".htm", ".xhtml") and self.size < 50_000_000:
            self._text(from_html(self.path.read_text(errors="replace")))
        elif ext == ".ipynb" and self.size < 100_000_000:
            self._text(self._notebook())
        else:
            self.kind, self.parts = "bytes", max(1, -(-self.size // self.part_size))

    # ── making parts ────────────────────────────────────────────────────
    def _pdf(self, pdf):
        self.kind, self.pdf = "pages", pdf
        m = re.search(r"^Pages:\s+(\d+)", _sh(["pdfinfo", str(pdf)]), re.M)
        if not m:
            raise Unreadable("it is not a PDF that can be opened (damaged, or needs a password)")
        n = int(m[1])
        # 116 pages took 0.6 s; a book, a few seconds.
        pages = _sh(["pdftotext", "-layout", str(pdf), "-"], timeout=240).split("\f")[:n]
        pages += [""] * (n - len(pages))
        self.pages = [tidy(p).strip("\n") for p in pages]
        self.scans = {i for i, p in enumerate(self.pages) if len(re.sub(r"\W", "", p)) < 12}
        # Greedy: whole pages until the next would pass the size. A page still
        # to be read off its picture counts as an ordinary full one.
        self.cuts, size = [0], 0
        for i, p in enumerate(self.pages):
            k = 2500 if i in self.scans else len(p) + 12
            if size and size + k > self.part_size:
                self.cuts.append(i)
                size = 0
            size += k
        self.parts = len(self.cuts)
        self.unit = "page"

    def _text(self, t):
        self.kind, self.text = "text", t
        self.cuts, at = [0], 0
        while len(t) - at > self.part_size:
            nl = t.rfind("\n", at + self.part_size // 2, at + self.part_size)
            at = nl + 1 if nl > 0 else at + self.part_size
            self.cuts.append(at)
        self.parts = len(self.cuts)

    def _describe(self, t):
        self.about = t
        self._text(t)

    def _notebook(self):
        try:
            nb = json.loads(self.path.read_text(errors="replace"))
            return "\n\n".join(f"[{c.get('cell_type')} cell]\n" + "".join(c.get("source") or []) + "".join(
                "\n(output) " + "".join(o.get("text") or (o.get("data") or {}).get("text/plain") or [])
                for o in c.get("outputs") or []) for c in nb["cells"])
        except (ValueError, KeyError, TypeError, AttributeError):
            return self.path.read_text(errors="replace")

    def _media(self):
        try:
            d = json.loads(_sh(["ffprobe", "-v", "error", "-show_format", "-show_streams", "-of", "json", str(self.path)]))
        except ValueError:
            return "A media file that ffprobe could not read."
        f = d.get("format", {})
        s = float(f.get("duration") or 0)
        self.seconds = s if any(x.get("codec_type") == "video" and not x.get("disposition", {}).get("attached_pic")
                                for x in d.get("streams", [])) else 0
        out = [f"Length {int(s // 3600)}:{int(s % 3600 // 60):02d}:{int(s % 60):02d}, {f.get('format_long_name', '?')}"]
        out += [f"{x.get('codec_type')}: {x.get('codec_name')}" + (f" {x['width']}x{x['height']}" if x.get("width") else "")
                for x in d.get("streams", [])]
        out += [f"{k}: {v}" for k, v in (f.get("tags") or {}).items() if k.lower() in ("title", "artist", "album", "date", "comment")]
        out.append("Its sound cannot be read." + (" read with look=true shows still frames: page N of 12 is that far through." if self.seconds else ""))
        return "\n".join(out)

    # ── reading them ────────────────────────────────────────────────────
    def page_text(self, i):
        if i in self.scans:
            import pictures
            try:
                self.pages[i] = pictures.read(self.picture(i + 1)).strip() or "(a page with no words on it; look=true shows it)"
            except (pictures.NoPicture, Unreadable) as e:
                return f"(this page is a picture and could not be read: {e})"
            self.scans.discard(i)
        return self.pages[i]

    def part(self, n):
        """Part n, from 1 -> (text, where it is)."""
        if not 1 <= n <= self.parts:
            raise Unreadable(f"there are only {self.parts} part(s)")
        if self.kind == "pages":
            lo, hi = self.cuts[n - 1], self.cuts[n] if n < self.parts else len(self.pages)
            return self.page_range(lo + 1, hi), f"pages {lo + 1}-{hi} of {len(self.pages)}"
        if self.kind == "text":
            lo, hi = self.cuts[n - 1], self.cuts[n] if n < self.parts else len(self.text)
            return self.text[lo:hi], f"{hi * 100 // max(1, len(self.text))}% through"
        with open(self.path, "rb") as f:
            a = self._line_at(f, (n - 1) * self.part_size)
            b = self._line_at(f, n * self.part_size) if n < self.parts else self.size
            f.seek(a)
            return f.read(b - a).decode("utf-8", "replace"), f"{b * 100 // max(1, self.size)}% through"

    def _line_at(self, f, at):
        """The first line start at or after `at`, looking 64 KB on: past that
        the "line" is a minified blob and is cut where it stands."""
        if at == 0:
            return 0
        f.seek(at - 1)
        nl = f.read(65536).find(b"\n")
        return min(self.size, at + nl if nl >= 0 else at)

    def page_range(self, lo, hi):
        lo, hi = max(1, lo), min(len(self.pages), hi)
        if any(i in self.scans for i in range(lo - 1, hi)):
            with ThreadPoolExecutor(2) as ex:               # each one reads four slices at once
                list(ex.map(self.page_text, range(lo - 1, hi)))
        return "\n\n".join(f"[page {i}]\n{self.page_text(i - 1)}" for i in range(lo, hi + 1))

    def picture(self, n):
        """Page n as PNG bytes; of a video, the frame n/12 of the way through."""
        if self.kind == "pages":
            if not 1 <= n <= len(self.pages):
                raise Unreadable(f"it has {len(self.pages)} pages")
            out = _sh(["pdftoppm", "-png", "-scale-to", "2000", "-f", str(n), "-l", str(n), "-singlefile", str(self.pdf)], binary=True)
        elif getattr(self, "seconds", 0):
            at = self.seconds * (min(max(n, 1), 12) - 0.5) / 12
            out = _sh(["ffmpeg", "-loglevel", "error", "-ss", f"{at:.2f}", "-i", str(self.path), "-frames:v", "1", "-f", "image2pipe",
                       "-c:v", "png", "-"], binary=True)
        elif self.path.suffix.lower() in ZIPPED and self.path.suffix.lower() != ".epub":
            # Slides and Word files have a look too: their PDF's pages.
            d = Doc(_to_pdf(self.path), self.part_size)
            self.pdf, self.picture = d.pdf, d.picture
            return d.picture(n)
        else:
            raise Unreadable("it has no pages to look at")
        if not out:
            raise Unreadable("that page could not be drawn")
        return out

    def outline(self, most=140):
        """A map of a long PDF, one line a page, so EVE can go to the right
        part of a book instead of reading up to it."""
        if self.kind != "pages" or self.parts < 2:
            return ""
        step = max(1, -(-len(self.pages) // most))
        rows = []
        for i in range(0, len(self.pages), step):
            first = next((l.strip() for l in self.pages[i].splitlines() if len(re.sub(r"[\W\d]", "", l)) > 3), "")
            rows.append(f"p{i + 1}: {' '.join(first.split())[:70]}")
        return "\n".join(rows)

    def grep(self, q, most=60):
        """Lines with these words in them -> [(where, line)]."""
        q, out = q.lower(), []
        if self.kind == "pages":
            for i in range(len(self.pages)):
                for l in (self.pages[i] if i in self.scans else self.page_text(i)).splitlines():
                    if q in " ".join(l.lower().split()):
                        out.append((f"page {i + 1}", " ".join(l.split())[:300]))
                        if len(out) >= most:
                            return out
            return out
        lines = self.text.splitlines() if self.kind == "text" else open(self.path, "rb")
        for i, l in enumerate(lines, 1):
            l = l if isinstance(l, str) else l[:100_000].decode("utf-8", "replace")
            if q in l.lower():
                at = max(0, l.lower().find(q) - 120)
                out.append((f"line {i}", l[at:at + 300].strip()))
                if len(out) >= most:
                    break
        return out


_open = {}


def open_doc(path, part=PART):
    """The same Doc while the file has not changed: a 600-page book is laid
    out once per conversation, not once per part."""
    s = os.stat(path)
    k = (str(path), part, s.st_mtime_ns, s.st_size)
    if k not in _open:
        while len(_open) >= 6:
            _open.pop(next(iter(_open)))
        try:
            _open[k] = Doc(path, part)
        except (OSError, zipfile.BadZipFile, KeyError, RuntimeError) as e:
            raise Unreadable(f"it could not be opened ({e})")
    return _open[k]


def has_key(path):
    """A private key anywhere in the file, however big, without loading it."""
    r = subprocess.run(["grep", "-a", "-c", "-m1", "-E", "--",
                        r"-----BEGIN ([A-Z0-9]+ )*PRIVATE KEY( BLOCK)?-----|PuTTY-User-Key-File-", str(path)],
                       capture_output=True, text=True, timeout=300)
    return r.stdout.strip() not in ("", "0")


def tidy_up():
    """Converted copies older than a day."""
    import time
    for d in TMP.glob("*") if TMP.is_dir() else []:
        try:
            if d.name != "office" and time.time() - d.stat().st_mtime > 86400:
                shutil.rmtree(d, ignore_errors=True)
        except OSError:
            pass
