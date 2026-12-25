#!/usr/bin/env python3
"""term-run.py pty|plain LOG command...: run an install, a removal or an update and
show it: a bar for every package, what the tool itself says, and one total bar at the
bottom with the time left. term-ui.sh's ui_run calls it.

It replaces a spinner over one line of text (Ahaan, 2026-12-25: "The loading thing is so
vague. I wanna know whats happening", then "progress bars that show for each package and
a total progress bar below it with a countdown"). That one was bash, about 35 ms for each
of the 4,400 progress records of a 132-package update, and drew nothing while it was
behind: the window sat on one word for minutes after pacman had finished. This reads the
same recording in well under a second, and draws at most 20 times a second.

Finished lines are ordinary output and scroll, so all of it can be read afterwards. Only
the bars still moving are redrawn. LOG gets every byte as it came: the conflict question
and the reason for a failure are read out of it.

pty:   the command brings its own pty (`script`, see _root_pty), because pacman and
       flatpak only draw progress on a terminal. Ctrl+C is typed on into it.
plain: for yay, whose sudo must stay on this terminal. Ctrl+C is the ordinary signal.
"""
import os, re, select, shutil, signal, subprocess, sys, termios, time

R, B, D, A = "\x1b[0m", "\x1b[1m", "\x1b[2m", "\x1b[32m"
RAIL = " "       # flat, after Omarchy's windows (Ahaan, 2026-12-25: "just as a guide")
SPIN = "⠋⠙⠹⠸⠼⠴⠦⠧⠇⠏"
ESC = re.compile(r"\x1b\][^\x07\x1b]*(?:\x07|\x1b\\)|\x1b\[[0-9;?]*[ -/]*[@-~]|\x1b[()].|\x1b[=>78]")
MOVE = re.compile(r"\x1b\[\d*[EF]")         # pacman going to another package's line
END = re.compile(r"[\r\n]+")

SIZE = r"[\d.]+\s+[KMGT]?i?B"
# pacman: " linux-7.3.10-1-x86_64  142.1 MiB  21.7 MiB/s 00:03 [###---]  54%"
GET = re.compile(rf"^\s*(\S+|Total \(\s*\d+/\d+\))\s+({SIZE})\s+({SIZE}/s)\s+(\S+)\s+\[.*\]\s*(\d+)%$")
# pacman: "( 12/132) upgrading linux   [###---]  54%", and hooks without the bar
STEP = re.compile(r"^\(\s*(\d+)/(\d+)\)\s+(.*?)\s*(?:\[[^\]]*\]\s*(\d+)%)?$")
CHANGE = re.compile(r"^(installing|upgrading|reinstalling|downgrading|removing) (\S+?)(?:\.\.\.)?$")
# curl's table under makepkg: percent, total, percent, received, percent, sent, speeds, times
CURL = re.compile(r"^\s*(\d+)\s+([\d.]+[kMGT]?)\s+\d+\s+([\d.]+[kMGT]?)\s+\d+\s+[\d.]+[kMGT]?\s+([\d.]+[kMGT]?)\s+[\d.]+[kMGT]?\s*(.*)$")
FLAT = re.compile(r"^(Installing|Updating|Uninstalling)(?:\s+(\d+)/(\d+))?….*?(\d+)%\s*(.*)$")
FLATROW = re.compile(r"^\s*(\d+)\.\s+(?:\[.\]\s+)?(\S+)\s+(\S+)\s+([iur])\b\s*(.*)$")
# What yay asks and answers itself, and the head of curl's table. All of it is in LOG.
NOISE = re.compile(r"^==>\s*$|^==> \[N\]one|^==> None$|^==> (Packages to (exclude|cleanBuild)|Diffs to show|PKGBUILDs to edit)"
                   r"|^\s*\d+ \S+\s+\((Installed|Build Files)|^\s*% Total\s|^\s*Dload\s|^:: Proceed with|^\s*ID\s+Branch\s")


def clock(s):
    s = int(s)
    return f"{s // 3600}:{s // 60 % 60:02d}:{s % 60:02d}" if s >= 3600 else f"{s // 60}:{s % 60:02d}"


def fit(s, w):
    return s if len(s) <= w else s[:max(0, w - 1)] + "…"


def tidy(t):        # 00:03 -> 0:03, and pacman's --:-- for "cannot say"
    return "" if "-" in t else re.sub(r"^0(\d)", r"\1", t)


def human(v):       # curl's 35.55M and 18304 -> pacman's way of writing it
    if v[-1] in "kMGT":
        return f"{float(v[:-1]):.1f} {v[-1].upper()}iB"
    n = float(v)
    return f"{n / 1024:.1f} KiB" if n >= 1024 else f"{n:.0f} B"


def big(v):         # 1473.69 MiB -> 1.4 GiB
    n, u = v.split()
    return f"{float(n) / 1024:.1f} GiB" if u == "MiB" and float(n) >= 1000 else f"{float(n):.1f} {u}"


def split(pkg):     # linux-7.3.10.arch1-1 -> name, version
    p = pkg.rsplit("-", 2)
    return (p[0], "-".join(p[1:])) if len(p) == 3 else (pkg, "")


class Screen:
    def __init__(self):
        self.up = self.high = self.frame = 0
        self.last, self.tall, self.out = 0.0, 0.0, []
        self.rows = {}              # what is moving: name -> (info, percent or None, started)
        self.note = ""              # the total's words
        self.pct = self.left = None
        self.since = time.monotonic()

    def width(self):
        c, self.lines = shutil.get_terminal_size()
        self.cols = c
        self.w = max(40, min(c - 6, 110))
        self.name = max(16, min(34, self.w * 3 // 8))
        self.info = max(12, min(30, self.w * 3 // 10))
        self.bar = max(6, self.w - self.name - self.info - 10)

    def line(self, s=""):
        self.out.append(f"{RAIL} {s}{R}")

    def text(self, s, style=D):     # as many lines as it needs: nothing is cut
        w = max(20, self.cols - 8)
        pad = " " * min(len(s) - len(s.lstrip()), 8)
        while len(s) > w:
            at = s.rfind(" ", len(pad) + 1, w)
            at = at if at > w // 2 else w
            self.line(style + s[:at]); s = pad + s[at:].lstrip()
        self.line(style + s)

    def head(self, s):
        self.out.append("")
        self.text(s, B)

    def row(self, mark, name, info, pct, live=True):
        if pct is None and not live:
            return f"{A}{mark}{R} {name}  {D}{info}{R}"
        n = f"{fit(name, self.name):<{self.name}}"
        i = f"{fit(info, self.info):>{self.info}}"
        bar = ""
        if pct is not None:
            f = pct * self.bar // 100
            bar = f"  {A}{'━' * f}{R}{D}{'─' * (self.bar - f)}{R} {pct:3d}%"
        return f"{A}{mark}{R} {n} {D}{i}{R}{bar}"

    def finish(self, name, info, pct=100):
        self.rows.pop(name, None)
        self.line(self.row("✓", name, info, pct, False))

    def stage(self):
        self.rows.clear()
        self.high, self.pct, self.left, self.note = 0, None, None, ""
        self.since = time.monotonic()

    def footer(self):
        self.frame += 1
        spin, now = SPIN[self.frame % 10], time.monotonic()
        rows = list(self.rows.items())[-max(1, min(8, self.lines - 8)):]
        out = []
        for name, (info, pct, t) in rows:
            if pct is None and now - t >= 1:
                info = clock(now - t)
            out.append(f"{RAIL} {self.row(spin, name, info, pct)}")
        # Kept as tall as it was a second ago, or the total hops about as small ones end.
        if len(out) >= self.high or now - self.tall > 1:
            self.high, self.tall = len(out), now
        out += [""] * (self.high - len(out))
        took = now - self.since
        when = clock(took)
        if self.left:
            when = f"{self.left} left"
        elif self.guess and self.pct and self.pct >= 5 and took > 2:
            when = f"about {clock(took * (100 - self.pct) / self.pct + 1)} left"
        w = self.w
        note = fit(self.note or "Working", w - len(when) - 4)
        out += ["", f"{RAIL} {A}{spin}{R} {B}{note}{R}{' ' * (w - len(note) - len(when) - 2)}{B}{when}{R}"]
        if self.pct is not None:
            f = self.pct * (w - 5) // 100
            out.append(f"{RAIL} {A}{'━' * f}{R}{D}{'─' * (w - 5 - f)}{R}{B}{self.pct:4d}%{R}")
        out.append(f"{RAIL} {D}ctrl+c stops it{R}")
        return out
    guess = False

    def draw(self, final=False):
        self.last = time.monotonic()
        self.width()
        foot = [] if final else self.footer()
        # ?2026 holds the frame back until it is whole; ?7l cuts a long line, not wraps it.
        s = "\x1b[?2026h\x1b[?7l" + (f"\x1b[{self.up}A" if self.up else "") + "\r\x1b[J"
        s += "".join(l + "\n" for l in self.out + foot) + "\x1b[?7h\x1b[?2026l"
        self.out, self.up = [], len(foot)
        try:
            sys.stdout.write(s); sys.stdout.flush()
        except OSError:
            pass                    # the window is gone; the command still has to end well


class Reader:
    """One reader for all three tools: yay's output has pacman's and curl's inside it."""

    def __init__(self, screen):
        self.s = screen
        self.old = {}
        try:
            q = subprocess.run(["pacman", "-Q"], capture_output=True, text=True, timeout=10).stdout
            self.old = dict(l.split(" ", 1) for l in q.splitlines() if " " in l)
        except (OSError, subprocess.SubprocessError):
            pass
        self.new, self.packages, self.need = {}, None, ""
        self.phase, self.got, self.said = "", set(), ""
        self.file, self.filerow = "", None
        self.aur, self.made, self.names = 0, [], []
        self.flat, self.flatdone = {}, set()

    def version(self, pkg, op):
        old, new = self.old.get(pkg, ""), self.new.get(pkg, "")
        if op == "removing":
            return f"removed {old}".strip()
        if not new:
            return old
        both = f"{old} → {new}"
        return both if old and old != new and len(both) <= self.s.info else new

    def feed(self, raw, done):
        """One line. done: it ended in a newline, so it will not be drawn over."""
        s, line = self.s, ESC.sub("", raw).replace("\xa0", " ").replace("\t", "    ").rstrip()
        if self.packages is not None:
            if line.strip():
                self.packages += line.split()
                return
            self.list_packages()
            return
        if not line:
            return
        if m := GET.match(line):
            return self.download(*m.groups())
        if self.phase == "get" and re.match(r"^\s*(\S+-\S+|\w+)$", line):
            return                  # a package's line before it has any progress
        if m := CURL.match(line):
            return self.curl(*m.groups())
        if self.filerow and done:
            self.file_done()
        if NOISE.match(line):
            return
        if m := FLAT.match(line):
            return self.flatpak(*m.groups())
        if m := FLATROW.match(line):
            i, ref, branch, _, rest = m.groups()
            if int(i) in self.flat:
                return              # flatpak prints its table again when it is done
            self.flat[int(i)] = ref
            size = re.search(r"[\d.]+ \w?B", rest)
            return s.line(f"{ref}  {D}{branch}{'  ' + size[0] if size else ''}")
        if m := STEP.match(line):
            return self.step(int(m[1]), int(m[2]), m[3], m[4], done)
        if not done:
            # A counter of some other tool (git, cargo): shown while it moves.
            self.said = line.strip()
            s.rows = {self.said: ("", None, time.monotonic())} if not self.phase else s.rows
            return
        if self.said:
            self.said = ""; s.rows.clear()
        self.sentence(line)

    def list_packages(self):
        s, items, self.packages = self.s, self.packages, None
        s.head(f"{len([i for i in items if not i.startswith('[')])} packages")
        row = ""; n = 0
        for i in items:
            if i.startswith("["):
                continue
            name, ver = split(i)
            self.new[name] = ver
            if n and n + len(i) + 3 > s.cols - 8:
                s.line(row); row, n = "", 0
            row += f"{name} {D}{ver}{R}  "; n += len(i) + 2
        if row:
            s.line(row)

    def sentence(self, line):
        s = self.s
        if m := re.match(r"^Packages \((\d+)\)\s*(.*)$", line):
            self.packages = m[2].split()
        elif m := re.match(r"^(Total|Net) (\w+) Size:\s+(.*)$", line):
            if m[2] == "Download":
                self.need = m[3]
            s.line(f"{D}{m[2] if m[1] == 'Total' else 'Net change':<12}{R}{m[3]}")
        elif line.startswith(":: "):
            self.head(line[3:].rstrip("."))
        elif re.match(r"^(==> )?(warning|WARNING|error|ERROR|fatal)\b", line):
            s.text("▲ " + line.removeprefix("==> "), B)
        elif m := re.match(r"^AUR [\w ]+\((\d+)\): (.*)$", line):
            self.aur += int(m[1])
            self.new.update(split(p.strip()) for p in m[2].split(","))
            s.text(line)
        elif m := re.match(r"^==> Making package: (\S+)", line):
            self.making(m[1], line[4:])
        elif line.startswith("==> "):
            if line.startswith("==> Starting build"):
                s.note = s.note.replace("Getting", "Building", 1)
            s.text(line[4:], "")
        elif m := re.match(r"^\s+-> Downloading (.+?)\.\.\.$", line):
            self.file = m[1]
        elif m := CHANGE.match(line):       # pacman under yay, which has no bars
            s.finish(m[2], self.version(m[2], m[1]), None)
        else:
            s.text(line)

    def head(self, title):
        s = self.s
        if m := re.match(r"^\(\d+/\d+\) Downloaded PKGBUILD", title):
            return s.text(title)
        low = title.lower()
        self.phase = ("get" if "retriev" in low or "synchroniz" in low else "hook" if "hooks" in low
                      else "do" if "processing package" in low else "")
        s.stage(); s.guess = self.phase == "do"
        s.note = title
        s.head(title)

    def making(self, name, line):
        # yay gets the sources of every package first and then builds them one by one, so
        # a name comes by twice.
        s, again = self.s, name in self.names
        if not again:
            self.names.append(name)
        if again and name not in self.made:
            self.made.append(name)
        self.phase = ""
        s.stage(); s.guess = False
        k, n = (len(self.made) if again else len(self.names)), max(self.aur, len(self.names))
        s.note = f"{'Building' if again else 'Getting'} {name} · {k} of {n}"
        s.pct = (k - 1) * 100 // n
        s.head(line)

    def download(self, name, size, speed, left, pct):
        s, pct = self.s, int(pct)
        left = tidy(left)
        if m := re.match(r"^Total \(\s*(\d+)/(\d+)\)", name):
            s.note = f"Total  {m[1]} of {m[2]} · {big(size)}{' of ' + big(self.need) if self.need else ''} · {speed}"
            s.pct, s.left = pct, left if pct < 100 else None
            return
        if name in self.got:
            return
        short = split(name.rsplit("-", 1)[0])[0] if name.count("-") > 2 else name
        if pct == 100:
            self.got.add(name)
            s.finish(short, size)
        else:
            s.rows[short] = (f"{size}  {speed}" if pct else "waiting", pct, 0)
        if not s.note.startswith("Total"):      # one download has no Total line
            s.note, s.pct, s.left = f"Downloading {short} · {speed}", pct, left if pct < 100 else None

    def step(self, a, b, what, pct, done):
        s = self.s
        if pct is None:                         # a hook: known when it starts, not when it ends
            if self.phase != "hook":
                return s.text(f"({a}/{b}) {what}")
            what = what.rstrip(".")
            self.hook_done()
            s.rows[what] = ("", None, time.monotonic())
            s.note, s.pct = f"Hooks  {a} of {b}", (a - 1) * 100 // b
            return
        pct = int(pct)
        if m := CHANGE.match(what):
            name, info = m[2], self.version(m[2], m[1])
            s.note, s.pct = f"Total  {a} of {b} · {what}", ((a - 1) * 100 + pct) // b
            if done and pct == 100:
                s.finish(name, info)
            else:
                s.rows = {name: (info, pct, 0)}
            return
        s.note, s.pct = f"Checking  {a} of {b}", pct
        if done:
            s.finish(what, "")
        else:
            s.rows = {what: ("", pct, 0)}

    def hook_done(self):
        s = self.s
        for name, (_, _, t) in list(s.rows.items()):
            took = time.monotonic() - t
            s.finish(name, clock(took) if took >= 1 else "", None)

    def curl(self, pct, total, got, speed, tail):
        s, t = self.s, tail.split()
        times = [x for x in t if ":" in x]
        left = tidy(times[2]) if len(times) > 2 else ""
        if t and ":" not in t[-1]:
            speed = t[-1]
        name, pct = self.file or "download", min(100, int(pct))
        self.filerow = (name, human(total if total != "0" else got), pct)
        s.rows = {name: (f"{self.filerow[1]}  {human(speed)}/s", pct, 0)}
        s.left = f"{name[:24]}: {left}" if left and pct < 100 else None

    def file_done(self):
        name, size, pct = self.filerow
        self.filerow, self.s.left = None, None
        if pct == 100:
            self.s.finish(name, size)
        else:                       # it broke off; curl's own line about that is next
            self.s.rows.pop(name, None)

    def flatpak(self, op, a, b, pct, speed):
        s, a, b, pct = self.s, int(a or 1), int(b or 1), int(pct)
        if self.phase != "flat":
            self.phase = "flat"; s.stage(); s.guess = True; s.head(op)
        for i in range(1, a):
            self.flat_done(i)
        s.rows = {self.flat.get(a, op): (speed, pct, 0)}
        s.note, s.pct = f"Total  {a} of {b}{' · ' + speed if speed else ''}", ((a - 1) * 100 + pct) // b

    def flat_done(self, i):
        if i in self.flat and i not in self.flatdone:
            self.flatdone.add(i)
            self.s.finish(self.flat[i], "")

    def end(self, ok):
        if self.packages is not None:
            self.list_packages()
        if self.filerow and ok:
            self.file_done()
        if ok and self.phase == "hook":
            self.hook_done()
        if ok:
            for i in self.flat:     # a removal is too quick for flatpak to draw a bar
                self.flat_done(i)


def main():
    how, log, cmd = sys.argv[1], open(sys.argv[2], "wb"), sys.argv[3:]
    pty, screen = how == "pty", Screen()
    screen.width()
    reader = Reader(screen)
    try:
        saved = termios.tcgetattr(0)
        t = termios.tcgetattr(0)
        t[3] &= ~(termios.ECHO | termios.ICANON | (termios.ISIG if pty else 0))
        termios.tcsetattr(0, termios.TCSANOW, t)
    except termios.error:
        saved = None
    stop = {"asked": False, "gone": 0.0}
    child = None

    def interrupt(*_):
        stop["asked"] = True
        if pty and child:
            try:
                os.write(child.stdin.fileno(), b"\x03")
            except OSError:
                pass

    # The window was closed. pacman is under sudo and script and hears nothing of that: it
    # went on unseen, with the database locked (measured in a sandbox, 2026-12-24). So it
    # gets the same Ctrl+C, and three seconds to put the lock away.
    def hangup(*_):
        if not stop["gone"]:
            stop["gone"] = time.monotonic() + 3
            interrupt()

    signal.signal(signal.SIGINT, interrupt)
    signal.signal(signal.SIGHUP, hangup)
    signal.signal(signal.SIGTERM, hangup)
    child = subprocess.Popen(cmd, stdin=subprocess.PIPE if pty else subprocess.DEVNULL,
                             stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
    fd, rest, keys = child.stdout.fileno(), "", saved is not None
    import codecs
    decode = codecs.getincrementaldecoder("utf-8")("replace").decode
    held = None         # ended in \r only: final if the \n is still to come
    sys.stdout.write("\x1b[?25l")
    try:
        while True:
            ready, _, _ = select.select([fd] + ([0] if keys else []), [], [], 0.08)
            if 0 in ready:
                try:
                    k = os.read(0, 64)
                except OSError:
                    k = b""
                if not k:
                    keys = False; hangup()
                elif b"\x03" in k:
                    interrupt()
            if fd in ready:
                data = os.read(fd, 65536)
                if not data:
                    break
                log.write(data); log.flush()
                rest = MOVE.sub("\r", rest + decode(data))
                at = 0
                for m in END.finditer(rest):
                    text, nl = rest[at:m.start()], m[0].count("\n")
                    at = m.end()
                    if held is not None and not text:
                        text = held if nl else ""
                    held = None
                    reader.feed(text, nl > 0)
                    if nl > 1:
                        reader.feed("", True)       # a blank line ends pacman's list
                    if not nl:
                        held = text
                rest = rest[at:]
            elif child.poll() is not None and fd not in ready:
                break           # something it left running still holds the pipe
            if stop["gone"] and time.monotonic() > stop["gone"]:
                child.terminate(); break
            if stop["asked"]:
                screen.note, screen.left = "Stopping", None
            if time.monotonic() - screen.last >= 0.05:
                screen.draw()
        if rest:
            reader.feed(rest, True)
        rc = child.wait()
        reader.end(rc == 0)
    finally:
        screen.draw(final=True)
        try:
            sys.stdout.write("\x1b[?25h"); sys.stdout.flush()
            if saved:
                termios.tcsetattr(0, termios.TCSAFLUSH, saved)
        except (OSError, termios.error):
            pass
    if (stop["asked"] and rc) or stop["gone"]:
        rc = 130
    sys.exit(128 - rc if rc < 0 else rc)


if __name__ == "__main__":
    main()
