"""tools_files.py — EVE and his files (2026-12-22; from broker.py).

One door for contents, admit(). What he asked for by name, or attached, he
gets: "it can see whatever i asked cuz i literally asked it to". No card, and
nothing hidden in it but passwords, keys and his own list. What the model
picked by itself (a hit in a search, a file next to the one he meant) is held
to more: personal details come as tags, and something that looks private asks
first. Secret files are refused either way. docs.py makes any size of file
into parts.
"""
import difflib
import json
import os
import re
import shutil
import shlex
import subprocess
import time
from collections import Counter
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

import act
import broker as b
import docs
import pictures
import policy
import privacy
from broker import B, I, Image, Refused, S, Seen, ask, gate, short, tool

# Characters in one part. Claude's limit is set to 40k tokens a result
# (sandbox.ENV); codex cuts a result in the middle well before that
# ("truncated in tool output" at 78k characters, measured 2026-12-22).
PART = {"claude": 60_000, "agy": 60_000, "opencode": 60_000, "codex": 30_000}
STUDY = 120_000                 # a helper reads one of these at a time
STUDY_MOST = 160                # of them in one go: about 4,000 pages
SHOW_MOST = 8                   # pages as pictures per call


def part_size():
    return PART.get(b.C.provider, 30_000)


def find(path):
    """A path as the model wrote it -> (verdict, why, Path). Refuses here if
    no yes could open it."""
    v, why, p = policy.verdict(path, b.C.vault.words())
    if p is None:
        raise Refused(why)
    return v, why, p


def peek(p):
    """What the card shows of the file, so he can see what he is agreeing to.
    It goes to the bar only."""
    try:
        if policy.is_image(p):
            return {"peek_image": str(p)}
        d = docs.open_doc(p, part_size())
        if d.kind == "pages":
            out = b.C.asks / f"page-{time.time_ns()}.png"
            out.write_bytes(d.picture(1))
            return {"peek_image": str(out)}
        return {"peek_text": "\n".join(d.part(1)[0][:4000].splitlines()[:40])}
    except (docs.Unreadable, OSError):
        return {}


# Words that are in half of all file names say nothing about which was meant.
COMMON = set("the and for file files doc docs document documents pdf txt image images img picture photo scan scanned new old copy final "
             "draft version page pages part download downloads desktop screenshot untitled with from".split())


def _words(t):
    return {w.lower() for w in re.findall(r"[A-Z]+(?![a-z])|[A-Z]?[a-z]+|\d{3,}", t) if len(w) > 2} - COMMON


def named(p, private=False):
    """Did HE point at this file, in his own words, in this conversation? The
    broker decides this and not the model, because a page or a file can tell a
    model what to read next. For a private-looking one the word that makes it
    private has to be his ("my passport", "the bank statement"): "november"
    is not asking for a bank statement called november."""
    if policy.in_eve(p) or b.C.allowed(p):
        return True
    said = b.C.out.typed.lower()
    if p.name.lower() in said or (len(p.stem) > 3 and p.stem.lower() in said):
        return True
    mine = _words(b.C.out.typed)
    hit = lambda w: w in mine or any(len(w) > 4 and len(m) > 4 and (w.startswith(m) or m.startswith(w)) for m in mine)
    if private:
        m = policy.PRIVATE_NAME.search(p.name)
        ws = _words(m.group()) if m else _words(p.stem)
        return bool(ws) and all(map(hit, ws))
    return any(map(hit, _words(p.stem) | _words(p.parent.name if p.parent != policy.HOME else "")))


def admit(path, attached=False):
    """-> (Path, Doc or None for a picture, light). Raises Refused."""
    v, why, p = find(path)
    known = b.C.allowed(p)
    pic = policy.is_image(p)
    if not known and docs.has_key(p):
        raise Refused("it holds a private key, and EVE never reads those")
    d = None
    if not pic:
        try:
            d = docs.open_doc(p, part_size())
            if v == "ok" and not known and not policy.in_eve(p):
                head = d.part(1)[0]
                why = privacy.private_content(head, Counter(k for _, _, k in privacy.find(head, words=b.C.vault.words())))
        except docs.Unreadable as e:
            raise Refused(str(e))
    if why and not known:
        if not attached and not named(p, private=True) and \
                not ask("read", f"This looks private: {why}. Let EVE read it?", short(p), "Yes, read it", **peek(p)):
            raise Refused("the user said no")
        b.C.allow(p)
        b.C.seal(short(p))
    elif attached and not known:
        b.C.allow(p)
    b.C.reads.add(str(p))
    return p, d, attached or named(p)


def seen(p, text, light):
    """Record what is about to be given out -> it, as the model gets it."""
    t, c = b.C.vault.mask(text, light=light)
    b.C.saw_local(short(p), t)
    if not light:
        b.C.masked.add(str(p))
    return Seen(t)


def picture(src, name, light, edge=pictures.EDGE, black=()):
    """-> [Image, a line about what was covered]."""
    try:
        jpg, c, text = pictures.safe(src, b.C.vault, black=black, edge=edge, light=light)
    except pictures.NoPicture as e:
        raise Refused(str(e))
    b.C.saw_local(name, text)
    return [Image(jpg)] + ([f"[painted over in {name}: {privacy.note(c)}]"] if c else [])


def pages_of(s, last):
    """"3", "2-5", "1,4,9-11" -> [numbers]."""
    out = []
    for x in str(s or "1").replace(" ", "").split(","):
        m = re.fullmatch(r"(\d+)(?:[-–](\d+))?", x)
        if not m:
            raise Refused("pages looks like 3, 2-5 or 1,4,9-11")
        out += range(int(m[1]), min(int(m[2] or m[1]), last) + 1)
    out = [n for n in dict.fromkeys(out) if 1 <= n <= last]
    if not out:
        raise Refused(f"it has {last} page(s)")
    return out


def head_line(p, d, n, where):
    nxt = f"; read with part={n + 1} for the next" if n < d.parts else "; this is the last part"
    return f"[{short(p)}, part {n} of {d.parts}: {where}{nxt if d.parts > 1 else ''}]\n\n"


# ── reading ─────────────────────────────────────────────────────────────
@tool("find", "Find files, or text in them. `name`: words from a file's name, searched under home (`folder` narrows, by name or path; "
      "`kind`; `latest` = newest first; the best 10, or `all`). `text`: a phrase inside files, any case; `folder` is where (default ~/EVE) and can be one "
      "file of any size.",
      {"name": S, "text": S, "folder": S, "kind": {"type": "string", "enum": ["pdf", "image", "video", "audio", "doc"]}, "latest": B, "all": B},
      main=True)
def find_(a):
    if not (a.get("text") or "").strip():
        # Cut at 10 without saying so until 2026-12-24: "move the PDFs in
        # Downloads" would have moved ten of them.
        most = 400 if a.get("all") else 10
        found, root, err, fuzzy = act.find_files(a.get("name") or None, a.get("folder") or None, a.get("kind") or None,
                                                 bool(a.get("latest")), limit=most + 1)
        return err or (("(no exact match)\n" if fuzzy and found else "") + "\n".join(short(p) for p in found[:most])
                       + ((f"\n[more than {most}" + ("; narrow it]" if a.get("all") else "; all=true lists them]")) if len(found) > most else "")) \
            or "No files matched. It may be under another name: text= looks inside files."
    q = " ".join(a["text"].split())
    if len(q) < 2:
        raise Refused("search for at least 2 characters")
    root = policy.expand(a.get("folder") or "~/EVE")
    root = root if root.is_absolute() else policy.EVE_HOME / root
    if root.is_file():
        p, d, light = admit(str(root))
        if d is None:
            raise Refused("that is a picture; read shows it")
        return seen(p, "\n".join(f"{w}: {l}" for w, l in d.grep(q)), light) or f"Not in {short(p)}."
    if not root.is_dir():
        # "Downloads" the way he says it
        root = act.find_folder(str(a["folder"])) or root
    if not Path(root).is_dir():
        raise Refused("no such folder")
    return search(q, Path(root))


@tool("read", "Read any file of any size: text, code, PDF (scans too), Word, Excel, slides, EPUB, pictures; for video and archives, what "
      "is in them. A long file comes in parts: `part` = 2, 3… or `pages` = \"12-20\". look=true gives those pages as pictures (figures, "
      f"equations, handwriting; {SHOW_MOST} at most).", {"path": S, "part": I, "pages": S, "look": B}, ["path"], main=True)
def read(a):
    p, d, light = admit(a["path"])
    if d is None:
        return picture(p, short(p), light)
    try:
        if a.get("look"):
            d.picture(1) if d.kind != "pages" else None         # slides: makes their PDF
            ns = pages_of(a.get("pages"), len(d.pages) if d.kind == "pages" else 12 if getattr(d, "seconds", 0) else 9999)
            out = [x for n in ns[:SHOW_MOST] for x in [f"[page {n}]"] + picture(d.picture(n), f"{short(p)} page {n}", light, 1500)]
            return out + ([f"[next: page {ns[SHOW_MOST]}]"] if len(ns) > SHOW_MOST else [])
        if a.get("pages") and d.kind == "pages":
            t = "\n\n".join(d.page_range(n, n) for n in pages_of(a["pages"], len(d.pages)))
            most = int(part_size() * 1.3)
            return seen(p, t[:most] + ("\n\n[cut here: ask for fewer pages]" if len(t) > most else ""), light)
        n = max(1, int(a.get("part") or 1))
        t, where = d.part(n)
    except docs.Unreadable as e:
        raise Refused(str(e))
    head = f"[part {n} of {d.parts}, {where}]\n" if d.parts > 1 else ""
    if n == 1 and d.outline():
        head += "[how its pages begin]\n" + d.outline() + "\n\n"
    return seen(p, head + t, light)


@tool("study", "For a file too long to read here (over about 6 parts): cheap helpers read all of it side by side for one `question` and "
      "you get their notes with page numbers.", {"path": S, "question": S, "from_part": I, "to_part": I}, ["path", "question"], main=True)
def study(a):
    import providers
    p, d, light = admit(a["path"])
    if d is None:
        raise Refused("that is a picture; read shows it")
    try:
        d = docs.open_doc(p, STUDY)
    except docs.Unreadable as e:
        raise Refused(str(e))
    lo, hi = max(1, int(a.get("from_part") or 1)), min(d.parts, int(a.get("to_part") or d.parts))
    if hi - lo + 1 > STUDY_MOST:
        raise Refused(f"it is {d.parts} parts of {STUDY:,} characters and {STUDY_MOST} can be studied at once: narrow it with "
                      "from_part and to_part, or use find with its path as the folder")
    model, effort = providers.helper(b.C.provider, b.C.model, b.C.models)
    q, done = b.C.vault.mask(a["question"])[0], Counter()
    total = hi - lo + 1

    def one(role_text):
        for go in (1, 2):
            if b.C.stopped:
                return "(stopped)"
            try:
                return providers.oneshot(b.C.provider, model, effort, "reader", role_text)
            except providers.Dead as e:
                why = str(e)
        return f"(this part could not be read: {why})"

    def read(n):
        try:
            t, where = d.part(n)
        except docs.Unreadable as e:
            return f"## part {n}\n(could not be read: {e})"
        r = one(f"They want: {q}\n\nPart {n} of {d.parts} of “{b.C.vault.mask(p.name)[0]}” ({where}):\n\n{seen(p, t, light)}")
        done["n"] += 1
        b.C.emit(ev="step", tool="study", label=f"Read {done['n']} of {total} parts")
        return f"## {where}\n{r}"
    # Four: each is a CLI of its own, about 250 MB while it runs.
    with ThreadPoolExecutor(4) as ex:
        notes = list(ex.map(read, range(lo, hi + 1)))
        while sum(map(len, notes)) > part_size() * 1.5 and len(notes) > 1:
            groups, cur = [], []
            for x in notes:
                if cur and sum(map(len, cur)) + len(x) > STUDY:
                    groups.append(cur)
                    cur = []
                cur.append(x[:STUDY])
            groups.append(cur)
            if len(groups) == len(notes):
                break
            b.C.emit(ev="step", tool="study", label="Putting the notes together")
            notes = list(ex.map(lambda g: one(f"They want: {q}\n\nThese are notes on parts of one document. Merge them into one "
                                              "set, half the length or less, keeping page numbers:\n\n" + "\n\n".join(g)), groups))
    return Seen(f"[parts {lo}-{hi} of {d.parts}]\n\n" + "\n\n".join(notes))


def search(q, root):
    rr = root.resolve()
    if policy._rel(rr) is None or policy.encrypted(rr) or policy.hidden_off(rr):
        raise Refused("that folder is off limits")
    why = "" if policy.in_eve(rr) else policy.private_name(rr / "x")
    light = named(rr / "x") or rr.name.lower() in b.C.out.typed.lower()
    if why:
        if not light and not ask("read", f"This looks private: {why}. Let EVE search in it?", f"“{q}” in {short(rr)}", "Yes, search it"):
            raise Refused("the user said no")
        b.C.seal(f"search in {short(rr)}")
    # rg when it is there (seconds over ~/projects), grep otherwise; then the
    # rules on every file that had a hit.
    argv = ["rg", "-n", "-i", "-F", "-m", "20", "--max-filesize", "20M", "--no-messages", "-g", "!node_modules", "-e", q, str(rr)] \
        if shutil.which("rg") else ["grep", "-rnIiF", "-m", "20", "-s", "--exclude-dir=.*", "--exclude-dir=node_modules", "-e", q, str(rr)]
    try:
        lines = subprocess.run(argv, capture_output=True, text=True, errors="replace", timeout=40).stdout.splitlines()
    except subprocess.TimeoutExpired:
        raise Refused("that folder is too big to search in one go; pick a smaller one")
    out, ok, skipped = [], {}, set()
    for l in lines:
        m = re.match(r"(.+?):(\d+):(.*)", l)
        if not m or len(out) >= 60:
            continue
        f = m[1]
        if f not in ok:
            v, _, fp = policy.verdict(f, b.C.vault.words())
            ok[f] = fp is not None and (v == "ok" or bool(why)) and not docs.has_key(f)
        if not ok[f]:
            skipped.add(f)
            continue
        out.append(f"{short(f)}:{m[2]}: {m[3].strip()[:240]}")
    tail = f"\n[{len(skipped)} private-looking or secret file(s) skipped]" if skipped else ""
    return Seen((seen(rr, "\n".join(out), light) if out else f"No matches in {short(rr)}.") + tail)


def on_disk(path):
    """What he wants on HIS screen -> Path. Nothing of it goes to the model, so
    his own hidden files and settings open too (until 2026-12-24 "open my
    hyprland config" was refused); only keys and vaults do not. A path that is
    not there is taken as words of a name."""
    p = policy.expand(path)
    if not p.is_absolute():
        p = next((q for q in (policy.EVE_HOME / p, policy.HOME / p) if q.exists()), p)
    if policy.SECRET_NAME.search(p.name):
        raise Refused("that is a key, a vault or something encrypted")
    if not p.exists():
        real_path = "/" in str(path)        # a wrong one: only the same name elsewhere will do
        found, _, err, fuzzy = act.find_files(p.name if real_path else str(path), None, None, False, limit=8)
        if err or not found or (fuzzy and real_path):
            raise Refused(err or "no such file")
        if fuzzy or len(found) > 1:
            raise Refused("which one? Call this again with its path:\n" + "\n".join(short(x) for x in found))
        p = found[0]
    if policy.encrypted(p):
        raise Refused("that is a key, a vault or something encrypted")
    return p


@tool("open_file", "Open a file or folder on screen, in its default app or in `app` when he names one. path: its path, or words from its "
      "name. It finds the app and waits for the window, so there is nothing to look up first or check after. Programs are shown in the "
      "file manager, never run.", {"path": S, "app": S}, ["path"])
def open_file(a):
    import chat
    p, app = on_disk(a["path"]), (a.get("app") or "").strip()
    how = chat.opener(p)
    if not how:
        chat.open_path(str(p), reveal=True)
        return f"{short(p)} is a program, so it is shown in its folder and not run."
    if app:
        w = act.open_with(p, app)
        if not w:
            raise Refused(f"there is no app called “{app}”; without `app` it opens in the default one")
        if not w[2] and not ask("action", f"Open this with {w[1]}?  (it does not say it opens this kind of file)", short(p), "Yes, open it"):
            raise Refused("the user said no")
        how = w
    return f"Opened {short(p)}" + (f" in {how[1]}" if how[1] else "") + ": " + act.open_and_see(how[0], p.stem) + "."


@tool("show_in_files", "Show a file in the file manager with it selected.", {"path": S}, ["path"])
def show_in_files(a):
    p = on_disk(a["path"])
    import chat
    chat.open_path(str(p), reveal=True)
    return f"Showing {short(p)}"


# ── writing ─────────────────────────────────────────────────────────────
def put_back(text, old):
    """The model's text for a file, tags turned back. A password only if it
    is this very file's own: EVE can change the line above it without having
    seen it, and cannot copy it anywhere else."""
    v = b.C.vault
    mine = {t[0] for t in privacy.TAG.finditer(text) if t[1] == "secret" and v.of.get(t[0]) and v.of[t[0]] in old}
    text = v.unmask(text, mine, urls=True)
    left = privacy.TAG.search(text)
    if left:
        raise Refused(f"{left[0]} stands for something that is not known here"
                      + (" or not in this file; read the file again first, and never move a password between files"
                         if left[1] == "secret" else ""))
    return text


def save(p, new, note=""):
    """Diff, card, backup, write. -> what happened."""
    old = p.read_text(encoding="utf-8", errors="surrogateescape") if p.exists() else ""
    if len(new.encode("utf-8", "surrogateescape")) > 5_000_000:
        raise Refused("over 5 MB")
    if p.exists() and old == new:
        return "No change: the file already says that."
    diff = list(difflib.unified_diff(old.splitlines(), new.splitlines(), lineterm="", n=1))[2:]
    shown = "\n".join(x[:300] for x in diff[:80]) + (f"\n… {len(diff) - 80} more lines" if len(diff) > 80 else "")
    verb = "Change" if p.exists() else "Create"
    if not policy.in_eve(p) and (b.C.fetched or str(p) not in b.C.edits):
        # After a web page was opened the standing yes does not count, and none
        # is offered.
        r = b.C.ask("write", f"{verb} {short(p)}?" + (f"  {note}" if note else ""), shown or "(empty file)", "Yes, write it",
                    always="" if b.C.fetched else "Yes, and later edits to it")
        if r == "no":
            raise Refused("the user said no")
        if r == "folder":
            b.C.edits.add(str(p))
    keep(p)
    p.parent.mkdir(parents=True, exist_ok=True)
    tmp = p.with_name(f".{p.name}.eve-{os.getpid()}")
    with open(tmp, "w", encoding="utf-8", errors="surrogateescape", newline="") as f:
        f.write(new)
    if p.exists():
        os.chmod(tmp, p.stat().st_mode & 0o777)
    tmp.replace(p)
    return f"{verb}d {short(p)}."


def keep(p, moved_to=None, batch=""):
    """A copy of a file as it is now, for undo_edit. Goes with the chat.
    batch: the same for files moved together, which go back together."""
    d = b.C.dir / "undo"
    d.mkdir(mode=0o700, exist_ok=True)
    n = f"{time.time_ns()}"
    if p.exists() and not moved_to:
        shutil.copy2(p, d / n)
    (d / (n + ".json")).write_text(json.dumps({"path": str(p), "existed": p.exists(), "moved": str(moved_to or ""), "batch": batch}))


@tool("write", "Create a text file or replace all of one. Outside ~/EVE the user approves it on a card.",
      {"path": S, "content": S}, ["path", "content"], leaves=True, main=True)
def write(a):
    p, why, note = policy.write_ok(b.C.vault.unmask(a["path"]))
    if not p:
        raise Refused(why)
    old = p.read_text(encoding="utf-8", errors="surrogateescape") if p.exists() else ""
    return save(p, put_back(a["content"], old), note)


@tool("edit", "Change parts of a text file; each `old` (exact, occurring once unless all=true) becomes `new`. Outside ~/EVE the user "
      "approves the diff on a card, so put changes to one file in one call.",
      {"path": S, "edits": {"type": "array", "items": {"type": "object", "properties": {"old": S, "new": S, "all": B},
                                                       "required": ["old", "new"]}}}, ["path", "edits"], leaves=True, main=True)
def edit(a):
    p, why, note = policy.write_ok(b.C.vault.unmask(a["path"]))
    if not p:
        raise Refused(why)
    if not p.exists():
        raise Refused("no such file; write creates one")
    was = new = p.read_text(encoding="utf-8", errors="surrogateescape")
    for e in a.get("edits") or []:
        old = put_back(e["old"], was)
        n = new.count(old) if old else 0
        if n == 0:
            raise Refused(f"this text is not in the file as written: {e['old'][:120]!r}. Read it again and copy it exactly")
        if n > 1 and not e.get("all"):
            raise Refused(f"this text is there {n} times: {e['old'][:120]!r}. Give more of what is around it, or all=true")
        new = new.replace(old, put_back(e["new"], was))
    return save(p, new, note)


@tool("undo_edit", "Take back the last change EVE made to a file in this conversation (or to `path`).", {"path": S})
def undo_edit(a):
    d = b.C.dir / "undo"
    want = str(policy.expand(a["path"]).absolute()) if a.get("path") else ""
    for j in sorted(d.glob("*.json"), reverse=True) if d.is_dir() else []:
        r = json.loads(j.read_text())
        p, copy = Path(r["path"]), j.with_suffix("")
        if want and want not in (str(p), r["moved"]):
            continue
        if r.get("batch") and not want:
            both = [(k, json.loads(k.read_text())) for k in sorted(d.glob("*.json"))]
            both = [(k, x) for k, x in both if x.get("batch") == r["batch"]]
            if not ask("write", f"Move {'these ' + str(len(both)) + ' files' if len(both) > 1 else 'this'} back?",
                       "\n".join(short(x["path"]) for _, x in both), "Yes, undo it"):
                raise Refused("the user said no")
            stuck = []
            for k, x in both:
                if Path(x["path"]).exists() or not Path(x["moved"]).exists():
                    stuck.append(short(x["path"]))
                    continue
                shutil.move(x["moved"], x["path"])
                k.unlink()
            return f"{len(both) - len(stuck)} back where they were." + (" Something changed since for: " + ", ".join(stuck[:10]) if stuck else "")
        if not ask("write", "Undo EVE's last change to this file?", short(p), "Yes, undo it"):
            raise Refused("the user said no")
        if r["moved"]:
            if p.exists() or not Path(r["moved"]).exists():
                raise Refused("it cannot be moved back: something changed since")
            shutil.move(r["moved"], p)
        elif r["existed"]:
            shutil.copy2(copy, p)
            copy.unlink()
        elif p.exists():
            subprocess.run(["gio", "trash", "--", str(p)], capture_output=True, timeout=20)
        j.unlink()
        return f"{short(p)} is back as it was."
    return "Nothing to undo in this conversation."


@tool("files", "Make a folder, or copy, move, rename or trash a file or folder. Several at once (copy, move, trash): `paths` instead of "
      "`path`, and `to` an existing folder; the user approves them together on one card (none for ~/EVE). Never overwrites; trash goes to "
      "the desktop's trash.",
      {"action": {"type": "string", "enum": ["new_folder", "copy", "move", "rename", "trash"]}, "path": S,
       "paths": {"type": "array", "items": S}, "to": S}, ["action"])
def manage_files(a):
    def place(x):
        p = policy.expand(x)
        p = Path(os.path.normpath(p if p.is_absolute() else policy.EVE_HOME / p))
        r = policy._rel(p.resolve())
        if policy._rel(p) is None or r is None or len(r.parts) < 1:
            raise Refused("only things inside the home folder")
        if policy.hidden_off(p) or policy.hidden_off(p.resolve()) or policy.encrypted(p):
            raise Refused("that is hidden or secret")
        return p
    act_ = a["action"]
    if a.get("paths"):
        return several(act_, [place(x) for x in dict.fromkeys(a["paths"])], place(a["to"]) if a.get("to") else None)
    if not (a.get("path") or "").strip():
        raise Refused("which file? path, or paths")
    p = place(a["path"])
    if act_ == "new_folder":
        if not policy.in_eve(p) and not gate("files", a, "Make this folder?", short(p)):
            raise Refused("the user said no")
        p.mkdir(parents=True, exist_ok=True)
        return f"{short(p)} is there."
    if not p.exists():
        raise Refused("no such file")
    if act_ == "trash":
        if len(policy._rel(p).parts) < 2:
            raise Refused("not a whole top-level folder")
        if not ask("action", "Move this to the trash?", short(p) + ("/  (a folder)" if p.is_dir() else ""), "Yes, trash it"):
            raise Refused("the user said no")
        r = subprocess.run(["gio", "trash", "--", str(p)], capture_output=True, text=True, timeout=30)
        if r.returncode:
            raise Refused(r.stderr.strip() or "it could not be trashed")
        return f"{short(p)} is in the trash."
    if not a.get("to"):
        raise Refused("to where?")
    to = place(str(p.with_name(a["to"])) if act_ == "rename" and "/" not in a["to"] else a["to"])
    if to.is_dir() and act_ != "rename":
        to = to / p.name
    if to.exists() or to.is_symlink():
        raise Refused(f"{short(to)} already exists")
    if not to.parent.is_dir():
        raise Refused(f"there is no folder {short(to.parent)}")
    if not (policy.in_eve(p) and policy.in_eve(to)) and \
            not ask("action", {"copy": "Copy this?", "move": "Move this?", "rename": "Rename this?"}[act_], f"{short(p)}\n→ {short(to)}"):
        raise Refused("the user said no")
    if act_ == "copy":
        shutil.copytree(p, to, symlinks=True) if p.is_dir() else shutil.copy2(p, to)
    else:
        keep(p, moved_to=to)
        shutil.move(str(p), str(to))
    return f"{short(p)} → {short(to)}"


def several(act_, ps, to):
    """Many files, one card with all of them on it (2026-12-24: it was a card
    each). Everything is checked before he is asked, so a yes is to what will
    happen, and nothing is half done over a name that was taken."""
    if act_ not in ("copy", "move", "trash"):
        raise Refused(f"{act_} takes one path")
    if len(ps) > 400:
        raise Refused("400 at most in one go")
    bad = [p for p in ps if not p.exists()] or [p for p in ps if len(policy._rel(p).parts) < 2]
    if bad:
        raise Refused("not there, or a whole top-level folder: " + ", ".join(map(short, bad[:10])))
    if act_ != "trash":
        if to is None or not to.is_dir():
            raise Refused("`to` has to be a folder that exists; new_folder makes one")
        names = Counter(p.name for p in ps)
        taken = [n for n, c in names.items() if c > 1 or (to / n).exists() or (to / n).is_symlink()]
        if taken:
            raise Refused(f"in {short(to)} these would be there already, or twice: " + ", ".join(taken[:10]))
        if any(to == p or p in to.parents for p in ps):
            raise Refused("a folder cannot go into itself")
    n = f"{len(ps)} file{'s' if len(ps) != 1 else ''}"
    if not all(map(policy.in_eve, ps + ([to] if to else []))) or act_ == "trash":
        title = f"Move {n} to the trash?" if act_ == "trash" else f"{act_.capitalize()} {n} to {short(to)}?"
        if not ask("action", title, "\n".join(short(p) + ("/  (a folder)" if p.is_dir() else "") for p in ps), "Yes, all of them"):
            raise Refused("the user said no")
    done, failed, batch = 0, [], str(time.time_ns())
    for p in ps:
        try:
            if act_ == "trash":
                subprocess.run(["gio", "trash", "--", str(p)], capture_output=True, text=True, timeout=30, check=True)
            elif act_ == "copy":
                shutil.copytree(p, to / p.name, symlinks=True) if p.is_dir() else shutil.copy2(p, to / p.name)
            else:
                keep(p, moved_to=to / p.name, batch=batch)
                shutil.move(str(p), str(to / p.name))
            done += 1
        except (OSError, shutil.Error, subprocess.SubprocessError) as e:
            failed.append(f"{short(p)} ({str(getattr(e, 'stderr', '') or e).strip()[:80]})")
    return {"trash": f"{done} in the trash", "copy": f"{done} copied to {to and short(to)}", "move": f"{done} moved to {to and short(to)}"}[act_] \
        + (f"; {len(failed)} did not work: " + "; ".join(failed[:10]) if failed else ".")


# ── a shell ─────────────────────────────────────────────────────────────
# She is meant to be like a session started in ~/EVE, and that has a shell.
# Hers is real, in a box with ~/EVE in it (sandbox.shell): scripts, sums,
# converting a file she has read. outside=true is the actual system: the
# read-only commands policy.free knows run at once, joined by | ; && too since
# 2026-12-24 (every one of the 8 she ran the day before had been a card), and
# anything else is shown to him first. Until 2026-12-22 those were refused, so as not to ask often;
# with the box they are rare.
@tool("bash", "Run a shell command in ~/EVE, sandboxed: python and the usual tools, no network, only ~/EVE and the files you have read. "
      "outside=true runs it on the real system instead: read-only status commands (journalctl, systemctl status, pacman -Q, hyprctl "
      "clients, df, ps…, piped into grep, head, jq… too) at once, anything else after the user approves it. Not for opening, finding or "
      "checking on files, apps and windows: find and desktop do that without asking.",
      {"command": S, "outside": B}, ["command"], main=True)
def bash(a):
    cmd = (a.get("command") or "").strip()
    if not cmd:
        raise Refused("run what?")
    env, light = None, True
    if not a.get("outside"):
        import sandbox
        argv, wait = sandbox.shell(cmd, b.C.reads), 120
        light = not b.C.masked
    else:
        light, wait = False, 120
        # A yes to a command is not a yes to a password file it names.
        for w in re.split(r"[\s'\"=:;|&<>()]+", cmd):
            if "/" in w or w.startswith((".", "~")):
                q = policy.expand(w)
                if policy.SECRET_NAME.search(q.name) or policy._in_secret_place(q.absolute()):
                    raise Refused(f"{w} is a secret file, and EVE does not touch those")
        free = policy.free(cmd)
        if free and free[0] == "ping" and (b.C.local or b.C.sealed) and free[-1] not in b.C.out.typed \
                and not re.fullmatch(r"[\d.]+|[0-9a-fA-F:]+", free[-1]):
            free = None                 # a name to ping is a DNS lookup, and a lookup can spell out anything
        if not free and b.C.ask("command", "Run this command?", cmd, "Yes, run it") == "no":
            raise Refused("the user said no")
        argv = free or ["bash", "-c", cmd]
        env = {k: v for k, v in os.environ.items() if k in ("PATH", "HOME", "LANG", "USER", "XDG_RUNTIME_DIR", "WAYLAND_DISPLAY",
               "HYPRLAND_INSTANCE_SIGNATURE", "DBUS_SESSION_BUS_ADDRESS", "XDG_CURRENT_DESKTOP")}
        env.update(SYSTEMD_PAGER="cat", PAGER="cat", TERM="dumb")
    try:
        r = subprocess.run(argv, capture_output=True, text=True, errors="replace", timeout=wait, env=env, stdin=subprocess.DEVNULL,
                           cwd=str(policy.HOME) if a.get("outside") else None)
    except subprocess.TimeoutExpired:
        return f"timed out after {wait} s"
    out = r.stdout + (("\n" if r.stdout else "") + r.stderr if r.stderr.strip() else "")
    if len(out) > 30_000:
        out = out[:15_000] + f"\n… {len(out) - 30_000:,} characters left out …\n" + out[-15_000:]
    out = b.C.vault.mask(out, light=light)[0]
    b.C.saw_local("ran a command", out)
    return Seen((out or "(no output)") + (f"\n[exit {r.returncode}]" if r.returncode else ""))


# ── what he hands her ───────────────────────────────────────────────────
INLINE = 60_000                 # characters of one attachment sent whole; more is read when needed, and only then paid for


def attached(files):
    """The blocks for files dropped, pasted or sent with a message. A secret
    file is not sent even so: a drag from the wrong folder is an easy
    mistake. The same rule holds for a long file as for any other, it is
    never cut: its start goes, and how to get the rest."""
    out = []
    for f in files:
        name = b.C.vault.mask(short(policy.expand(f)))[0]
        line = lambda s: out.append({"type": "text", "text": s})
        try:
            p, d, light = admit(f, attached=True)
            if d is None:
                line(f"Attached image: {name}")
                for x in picture(p, name, light):
                    if isinstance(x, Image):
                        import base64
                        out.append({"type": "image", "mime": x.mime, "data": base64.b64encode(x.data).decode()})
                    else:
                        line(x)
                continue
            word = "PDF" if d.kind == "pages" and p.suffix.lower() == ".pdf" else "file"
            size = f"{len(d.pages)} pages" if d.kind == "pages" else f"{p.stat().st_size:,} bytes"
            whole, n = [], 0
            while n < d.parts and (n == 0 or sum(map(len, whole)) + part_size() <= INLINE):
                n += 1
                whole.append(d.part(n)[0])
            text = seen(p, "".join(whole), light)
            head = f"Attached {word}: {name}\n[{size}"
            if n < d.parts:
                head += f"; this is part 1{f'-{n}' if n > 1 else ''} of {d.parts}, read has the rest]"
                if d.outline():
                    head += "\n[how its pages begin]\n" + b.C.vault.mask(d.outline(), light=True)[0]
            else:
                head += "]"
            line(f"{head}\n```\n{text}\n```")
        except (Refused, docs.Unreadable, OSError) as e:
            line(f"Attached file: {name} (not sent: {e})")
    return out
