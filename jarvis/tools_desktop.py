"""tools_desktop.py — EVE and the desktop (2026-12-22; from broker.py).

Everything the bar, the dock, the launcher and the settings menu can do, by
the same scripts and IPC calls their own buttons use, so the desktop's own
indicators follow and there is one way each thing happens. Ahaan: "it should
be able to do everything in my hyprland and quicksheel thing".

gate() is free unless a web page was opened this turn. ask() is for what
cannot be taken back.
"""
import json
import os
import re
import shlex
import shutil
import socket
import subprocess
import time
from pathlib import Path

import act
import broker as b
import pictures
import policy
from broker import B, I, Refused, S, SCRIPTS, ask, gate, qs, short, tool

HOME = Path.home()


def said():
    return b.C.said


def finder(cmd):
    """The launcher's socket, as the keybinds talk to it (hyprland.lua)."""
    try:
        with socket.socket(socket.AF_UNIX, socket.SOCK_STREAM) as s:
            s.settimeout(3)
            s.connect("/tmp/finder.sock")
            s.sendall(cmd.encode() + b"\n")
    except OSError:
        raise Refused("the shell is not running")


# ── looking things up ───────────────────────────────────────────────────

@tool("docs", "Look something up in the local documentation instead of the web: man pages and, if "
      "installed, the offline Arch Wiki. `topic` is a command (e.g. 'journalctl') or words ('bluetooth "
      "headset'). Prefer it for how-to questions about this system.", {"topic": S}, ["topic"], raw=True)
def docs(a):
    t = (a.get("topic") or "").strip()
    if not re.fullmatch(r"[\w .+:-]{1,80}", t):
        raise Refused("give a command name or a few plain words")
    out = []
    env = dict(os.environ, MANWIDTH="90", MANPAGER="cat", PAGER="cat")
    if " " not in t and shutil.which("man"):
        r = subprocess.run(["man", "--", t], capture_output=True, text=True, timeout=10, env=env)
        if r.returncode == 0 and r.stdout.strip():
            out.append(f"man {t}:\n" + re.sub(r".\x08", "", r.stdout)[:9000])
    wiki = Path("/usr/share/doc/arch-wiki/html")
    if wiki.is_dir():
        words = [w.lower() for w in t.split()]
        pages = sorted(f for f in wiki.rglob("*.html") if all(w in f.stem.lower() for w in words))[:5]
        if pages:
            txt = re.sub(r"<[^>]+>", " ", pages[0].read_text(errors="replace"))
            txt = re.sub(r"[ \t]+", " ", re.sub(r"\n\s*\n+", "\n\n", txt))
            out.append(f"Arch Wiki — {pages[0].stem}:\n{txt[:9000]}"
                       + ("\nOther pages: " + ", ".join(p.stem for p in pages[1:]) if pages[1:] else ""))
    if not out and shutil.which("apropos"):
        r = subprocess.run(["apropos", "--", t], capture_output=True, text=True, timeout=10, env=env)
        if r.stdout.strip():
            out.append("Related man pages:\n" + r.stdout[:3000])
    if not out:
        return ("Nothing in the local docs for that." + ("" if shutil.which("man") else
                " (man-db is not installed)") + ("" if wiki.is_dir() else " (arch-wiki-docs is not installed)"))
    return "\n\n".join(out)



# ── the bar ─────────────────────────────────────────────────────────────

def pick(query, rows, what, verb="delete"):
    """The one row Ahaan's words mean. rows: [(id, text, label)]. An exact id,
    then exact text, then a substring, all case-folded. Zero or several is a
    Refused naming the candidates, so Claude asks instead of guessing: a
    delete has no undo, and "the gym one" with two gym tasks is a question."""
    q = (query or "").strip()
    if not q:
        raise Refused(f"{verb} which {what}?")
    f = q.casefold()
    for test in (lambda r: r[0] == q, lambda r: r[1].casefold() == f, lambda r: f in r[1].casefold()):
        hit = [r for r in rows if test(r)]
        if len(hit) == 1:
            return hit[0]
        if hit:
            raise Refused(f"several {what}s match {q!r}: " + "; ".join(r[2] for r in hit)
                          + ". Ask which one (or pass its exact text).")
    raise Refused(f"no {what} matches {q!r}. They are: " + ("; ".join(r[2] for r in rows) or "(none)"))


def clock(s):
    """'18:30', '6pm', '6:30 am', '9' -> minutes past midnight. act.reminder's
    reading, so add and edit take the same words."""
    m = re.fullmatch(r"(\d{1,2})(?::(\d{2}))?\s*(am|pm)?", (s or "").strip().lower())
    if not m or int(m[1]) > 23 or int(m[2] or 0) > 59 or (m[3] and not 1 <= int(m[1]) <= 12):
        raise Refused(f"I didn't understand the time {s!r}")
    h = int(m[1]) % 12 + (12 if m[3] == "pm" else 0) if m[3] else int(m[1])
    return h * 60 + int(m[2] or 0)


def day(s):
    """'today' | 'tomorrow' | weekday name (the next one, today excluded) |
    YYYY-MM-DD -> that day's local midnight, epoch seconds."""
    s = (s or "").strip().lower()
    t = time.localtime()
    midnight = time.mktime((t.tm_year, t.tm_mon, t.tm_mday, 0, 0, 0, 0, 0, -1))
    days = ["monday", "tuesday", "wednesday", "thursday", "friday", "saturday", "sunday"]
    if s == "today":
        return midnight
    if s == "tomorrow":
        n = 1
    elif s in days:
        n = (days.index(s) - t.tm_wday) % 7 or 7
    elif re.fullmatch(r"\d{4}-\d{2}-\d{2}", s):
        try:
            return time.mktime(time.strptime(s, "%Y-%m-%d"))
        except ValueError:
            raise Refused(f"no such date {s!r}")
    else:
        raise Refused(f"date must be today, tomorrow, a weekday or YYYY-MM-DD, not {s!r}")
    # Through a struct, not +86400: a DST change makes some days 23 or 25 h.
    return time.mktime((t.tm_year, t.tm_mon, t.tm_mday + n, 0, 0, 0, 0, 0, -1))


def stamp(ms):
    return time.strftime("%a %d %b %H:%M", time.localtime(ms / 1000))


@tool("todo", "Ahaan's todo list on the bar. action: list | add (with text; optionally due = today | "
      "tomorrow | a weekday | YYYY-MM-DD, at = a time that day, urgent / important — a timed task still "
      "ahead gets a reminder too) | edit | done | not_done (tick it off, or back on) | remove | show (open it on screen). All but add find the task by text = its words or a unique part. edit changes any of: "
      "new_text; urgent / important (true/false); due = today | tomorrow | a weekday | YYYY-MM-DD | none; "
      "at = a time on that day ('18:30', '6pm'; with no due, the task's current day or today) — a timed "
      "task still ahead gets its reminder moved with it. remove: he confirms on a card.",
      {"action": {"type": "string", "enum": ["list", "add", "edit", "done", "not_done", "remove", "show"]}, "text": S,
       "new_text": S, "urgent": {"type": "boolean"}, "important": {"type": "boolean"}, "due": S, "at": S},
      ["action"])
def todo(a):
    act_ = a["action"]
    if act_ == "list":
        return qs("todo", "list")
    if act_ == "show":
        qs("todo", "open")
        return "Todo list open."
    text = (a.get("text") or "").strip()
    if act_ in ("remove", "edit", "done", "not_done"):
        try:
            items = json.loads(qs("todo", "items"))
        except ValueError:
            raise Refused("could not read the todo list (is the shell running?)")
        if act_ in ("done", "not_done"):
            # Until 2026-12-24 she could not tick a task off at all. Only the
            # ones it would change are looked at first: last week's "gym",
            # already done, is not what "gym is done" means.
            on = act_ == "done"
            rows = lambda xs: [(x["id"], x["text"], x["text"]) for x in xs]
            left = [x for x in items if x["done"] != on]
            if not any(text.casefold() in x["text"].casefold() or x["id"] == text for x in left):
                tid, ttext, _ = pick(text, rows(items), "task", "tick")
                return f"It was {'already done' if on else 'not done yet'}: {ttext}"
            tid, ttext, _ = pick(text, rows(left), "task", "tick")
            out = qs("todo", "check", tid, "true" if on else "false")
            return (f"Done: {ttext}" if on else f"Back on the list: {ttext}") if out == "ok" else out
        tid, ttext, _ = pick(text, [(x["id"], x["text"], x["text"] + (" [done]" if x["done"] else ""))
                                    for x in items], "task", act_)
        old = next(x for x in items if x["id"] == tid)
    if act_ == "remove":
        # Always a card, web page or not: add is undone by a delete, a delete
        # is undone by nothing.
        if not ask("action", "Delete this task?", ttext, "Yes, delete it"):
            raise Refused("the user said no")
        out = qs("todo", "remove", tid)
        return f"Deleted: {ttext}" if out == "removed" else out
    if act_ == "edit":
        f, said_ = {}, []
        if (a.get("new_text") or "").strip():
            f["text"] = a["new_text"].strip()
            said_.append(f"text → {f['text']}")
        for k in ("urgent", "important"):
            if isinstance(a.get(k), bool):
                f[k] = a[k]
                said_.append(f"{k} → {'yes' if a[k] else 'no'}")
        due, at = (a.get("due") or "").strip().lower(), (a.get("at") or "").strip()
        if due == "none":
            if at:
                raise Refused("due none with a time? pick one")
            f["due"], f["timed"] = 0, False
            said_.append("no due date")
        elif due or at:
            if due:
                base = day(due)
            elif old.get("due"):
                o = time.localtime(old["due"] / 1000)
                base = time.mktime((o.tm_year, o.tm_mon, o.tm_mday, 0, 0, 0, 0, 0, -1))
            else:
                base = day("today")
            if at:
                b = time.localtime(base)
                mins = clock(at)
                f["due"] = int(time.mktime((b.tm_year, b.tm_mon, b.tm_mday, mins // 60, mins % 60, 0, 0, 0, -1))
                               * 1000)
                f["timed"] = True
                said_.append(f"due {stamp(f['due'])}")
            else:
                # A new day keeps the time it had, as moving it in the day view would.
                if old.get("timed") and old.get("due"):
                    o = time.localtime(old["due"] / 1000)
                    b = time.localtime(base)
                    f["due"] = int(time.mktime((b.tm_year, b.tm_mon, b.tm_mday, o.tm_hour, o.tm_min, 0, 0, 0, -1))
                                   * 1000)
                    f["timed"] = True
                    said_.append(f"due {stamp(f['due'])}")
                else:
                    f["due"], f["timed"] = int(base * 1000), False
                    said_.append("due " + time.strftime("%a %d %b", time.localtime(base)))
        if not f:
            raise Refused("edit it how? (new_text, urgent, important, due, at)")
        if not gate("todo", a, "Change this task?", f"{ttext}\n" + "\n".join(said_)):
            raise Refused("the user said no")
        out = qs("todo", "edit", tid, json.dumps(f))
        return f"Edited {ttext!r}: " + "; ".join(said_) if out == "edited" else out
    if not text:
        raise Refused("add what?")
    # A date, a time or a flag: the day view's rules through addWith (2026-11-11).
    # Before, add took text only and a dated task needed a second call to edit.
    due, at = (a.get("due") or "").strip().lower(), (a.get("at") or "").strip()
    flags = {k: a[k] for k in ("urgent", "important") if isinstance(a.get(k), bool)}
    if due or at or flags:
        f, when = dict(flags), ""
        if due == "none":
            due = ""
        if due or at:
            b = time.localtime(day(due) if due else day("today"))
            if at:
                mins = clock(at)
                f["due"] = int(time.mktime((b.tm_year, b.tm_mon, b.tm_mday, mins // 60, mins % 60, 0, 0, 0, -1)) * 1000)
                f["timed"] = True
            else:
                f["due"] = int(time.mktime((b.tm_year, b.tm_mon, b.tm_mday, 0, 0, 0, 0, 0, -1)) * 1000)
                f["timed"] = False
            when = stamp(f["due"]) if f["timed"] else time.strftime("%a %d %b", b)
        said_ = text + (f"  (due {when})" if when else "")
        if not gate("todo", a, "Add this task?", said_):
            raise Refused("the user said no")
        out = qs("todo", "addWith", "--", text, json.dumps(f))
        if out != "ok":
            return out
        late = f.get("timed") and f["due"] <= time.time() * 1000
        return f"Added: {said_}" + (" (that time has passed, so no reminder)" if late else
                                     " — with a reminder" if f.get("timed") else "")
    if not gate("todo", a, "Add this task?", text):
        raise Refused("the user said no")
    qs("todo", "add", "--", text)
    return f"Added: {text}"


def moment(a):
    """in_minutes, or at with an optional date -> epoch ms, 0 when none is
    given. add and edit both use it: add used to drop the date without a word,
    so "Sunday at 11" was an add and then an edit (her log, 2026-12-15)."""
    if a.get("in_minutes"):
        if a["in_minutes"] <= 0:
            raise Refused("in_minutes must be more than 0")
        return int((time.time() + a["in_minutes"] * 60) * 1000)
    if not a.get("at"):
        if a.get("date"):
            raise Refused("a date needs a time too (at)")
        return 0
    mins = clock(a["at"])
    on = lambda t, more=0: time.mktime((t.tm_year, t.tm_mon, t.tm_mday + more, mins // 60, mins % 60, 0, 0, 0, -1))
    if a.get("date"):
        s = on(time.localtime(day(a["date"])))
        if s <= time.time():
            raise Refused("that time has passed")
    else:
        s = on(time.localtime())
        s = s if s > time.time() else on(time.localtime(), 1)
    return int(s * 1000)


@tool("reminder", "Reminders on the bar. action: list | add (text + a time) | edit | remove | show. The time: in_minutes from now, or at "
      "('18:30', '6pm') with an optional date = today | tomorrow | a weekday | YYYY-MM-DD (without one, the next such time). edit and "
      "remove find the reminder by text = its words, a unique part, or its id from list; edit changes new_text and/or the time. "
      "remove: he confirms on a card.",
      {"action": {"type": "string", "enum": ["list", "add", "edit", "remove", "show"]}, "text": S,
       "new_text": S, "in_minutes": I, "at": S, "date": S},
      ["action"])
def reminder(a):
    act_ = a["action"]
    if act_ == "list":
        return f"Now: {time.strftime('%Y-%m-%d %H:%M')}\n" + qs("reminder", "list")
    if act_ == "show":
        qs("reminder", "open")
        return "Reminders open."
    if act_ in ("remove", "edit"):
        # list() lines: "yyyy-MM-dd hh:mm:ss  [pending] text   (id)" (Bar.qml).
        rows = []
        for line in qs("reminder", "list").splitlines():
            m = re.fullmatch(r"(\S+ \d\d:\d\d):\d\d\s+\[(\w+)\]\s+(.*?)\s+\((\S+)\)", line.strip())
            if m:
                rows.append((m[4], m[3], f"{m[3]} ({m[1]}, {m[2]})"))
        rid, rtext, label = pick(a.get("text"), rows, "reminder", act_)
    if act_ == "remove":
        if not ask("action", "Delete this reminder?", label, "Yes, delete it"):
            raise Refused("the user said no")
        # dismiss = RemindersState.remove, pending or fired alike.
        qs("reminder", "dismiss", rid)
        return f"Deleted reminder: {rtext}"
    if act_ == "edit":
        # A timed task's reminder is the task's: moving it here would leave the
        # task saying one time and the chip firing at another.
        try:
            owner = next((x for x in json.loads(qs("todo", "items")) if x.get("rid") == rid), None)
        except ValueError:
            owner = None
        if owner:
            raise Refused(f"that reminder belongs to the task {owner['text']!r}: edit the task (todo edit, "
                          "due/at) and its reminder moves with it")
        new_text = (a.get("new_text") or "").strip()
        at_ms = moment(a)
        if not new_text and not at_ms:
            raise Refused("edit it how? (new_text, in_minutes, at/date)")
        said_ = ([f"text → {new_text}"] if new_text else []) + ([f"at {stamp(at_ms)}"] if at_ms else [])
        if not gate("reminder", a, "Change this reminder?", f"{label}\n" + "\n".join(said_)):
            raise Refused("the user said no")
        out = qs("reminder", "edit", rid, new_text, str(at_ms or ""))
        return f"Edited reminder {rtext!r}: " + "; ".join(said_) if out == "edited" else out
    text = (a.get("text") or "").strip()
    if not text:
        raise Refused("remind about what?")
    at_ms = moment(a)
    if not at_ms:
        raise Refused("remind when? in_minutes, or at with an optional date")
    if not gate("reminder", a, "Set this reminder?", f"{text}  ({stamp(at_ms)})"):
        raise Refused("the user said no")
    out = qs("reminder", "add", "--", f"{at_ms / 60000 - time.time() / 60:.4f}", text)
    if out != "ok":
        raise Refused(out or "the shell did not take it")
    return f"I'll remind you {stamp(at_ms)}: {text}"


@tool("notes", "Ahaan's quick notes pad on the bar (SUPER+SHIFT+W): one page of plain text he jots "
      "in. action: read | append (text = line(s) added at the end) | replace (text = the whole new page; "
      "he confirms on a card) | show (open it on screen). It is private: reading it turns the web off for this conversation. "
      "To change one line, read, then replace with the page as it should be.",
      {"action": {"type": "string", "enum": ["read", "append", "replace", "show"]}, "text": S},
      ["action"])
def notes(a):
    # 2026-11-11, with the pad (shell/Notes.qml). Everything goes through the
    # shell's IPC, never the file: the pad saves what it holds, so a write
    # beside it would be overwritten by the next keystroke's save.
    #
    # read SEALS, unlike the todo list. A task is a line Ahaan wrote for the
    # bar; this pad is where text gets pasted — an address, a code, a token
    # copied to keep for a minute — so it is treated as a file: redacted,
    # and the web is off for the rest of the conversation.
    act_ = a["action"]
    if act_ == "show":
        qs("notes", "open")
        return "Notes open."
    if act_ == "read":
        b.C.seal("the notes pad")
        body = qs("notes", "read")
        if body.startswith("error:"):
            raise Refused("could not read the notes (is the shell running?)")
        return body or "(the notes pad is empty)"
    text = (a.get("text") or "").rstrip()
    if act_ == "append":
        if not text.strip():
            raise Refused("append what?")
        if not gate("notes", a, "Add this to your notes?", text):
            raise Refused("the user said no")
        # "--": a note starting with "-" (a list item) is a flag to qs.
        out = qs("notes", "append", "--", text)
        return "Added to notes." if out == "appended" else out
    # replace: everything that was there goes, so always a card, web or not,
    # as todo's remove is — with the new page on it, which is what he is
    # agreeing to.
    if not ask("action", "Replace your notes with this?", text or "(an empty page)", "Yes, replace them"):
        raise Refused("the user said no")
    out = qs("notes", "set", "--", text)
    return "Notes replaced." if out == "saved" else out


@tool("agenda", "One day at a glance: the time, that day's tasks (due that day, or written that day "
      "when undated; today's also lists unfinished tasks carried from earlier days) and the reminders "
      "that fire that day. date = today (default) | tomorrow | a weekday "
      "| YYYY-MM-DD; days = how many from there (a week: 7). show=true also opens the calendar on screen, on that day's view.",
      {"date": S, "days": I, "show": {"type": "boolean"}})
def agenda(a):
    # One day, by the calendar day view's rule (CalendarState.taskDay), so
    # EVE and the calendar never disagree about what is on a day. Ahaan,
    # 2026-11-15: "only show it for that specific date … you're showing me
    # the previous stuff also which is from a couple days ago … Just today."
    # The old version printed the whole todo list and every reminder, so
    # last week's ticked-off tasks led today's agenda.
    #   a task with a due date   that day
    #   one with none            the day it was written (`at`)
    #   an unfinished one from   also today, marked "carried from <day>"
    #   an earlier day           (2026-11-16, Ahaan: "incomplete tasks from
    #                            the previous day should carry forward to my
    #                            agenda for the current day"); one ticked
    #                            today stays on today, as in the calendar
    #                            (CalendarState.carriedOnto). Only onto
    #                            today: a past day reads as it was.
    #   a reminder               the day it fires; a task's own reminder is
    #                            left out, the task already says the time
    first, n = day(a.get("date") or "today"), max(1, min(int(a.get("days") or 1), 31))
    if a.get("show"):
        qs("calendar", "date", time.strftime("%Y-%m-%d", time.localtime(first)))
    try:
        items = json.loads(qs("todo", "items"))
    except ValueError:
        raise Refused("could not read the todo list (is the shell running?)")
    reminders, f = qs("reminder", "list").splitlines(), time.localtime(first)
    out = [_day(time.mktime((f.tm_year, f.tm_mon, f.tm_mday + i, 0, 0, 0, 0, 0, -1)), items, reminders, n > 1) for i in range(n)]
    return f"Now: {time.strftime('%A %d %B %Y, %H:%M')}\n" + ("\n\n".join(x for x in out if x) or f"Nothing on these {n} days.")


def _day(start, items, reminders, brief):
    """One day of it. brief: "" for a day with nothing on it."""
    s = time.localtime(start)
    end = time.mktime((s.tm_year, s.tm_mon, s.tm_mday + 1, 0, 0, 0, 0, 0, -1))
    on = lambda ms: start <= ms / 1000 < end
    today = day("today")
    tasks, carried, owned = [], [], {x["rid"] for x in items if x.get("rid")}
    for x in items:
        # A shell from before `at` was in items() can't place an undated
        # task; keep the open ones rather than drop them silently.
        when = x.get("due") or x.get("at")
        mark = ("  [urgent]" if x.get("urgent") else "") + ("  [important]" if x.get("important") else "")
        box = "[x] " if x.get("done") else "[ ] "
        if (on(when) if when else not x.get("done")):
            tasks.append(box + x["text"]
                         + (f"  (at {time.strftime('%H:%M', time.localtime(x['due'] / 1000))})"
                            if x.get("due") and x.get("timed") else "") + mark)
        elif (when and start == today and when / 1000 < today
              and (not x.get("done") or (x.get("doneAt") or 0) / 1000 >= today)):
            carried.append((when, box + x["text"] + "  (carried from "
                            + time.strftime("%a %d %b", time.localtime(when / 1000)) + ")" + mark))
    tasks = [t for _, t in sorted(carried)] + tasks
    rems = []
    for line in reminders:
        m = re.match(r"(\d{4}-\d{2}-\d{2} \d{2}:\d{2}):\d{2}\s+\[(\w+)\]\s+(.*?)\s+\((\S+)\)$", line)
        if not m or m[4] in owned:
            continue
        ms = time.mktime(time.strptime(m[1], "%Y-%m-%d %H:%M")) * 1000
        if on(ms):
            rems.append(f"{m[1][11:]}  {m[3]}" + ("  [fired]" if m[2] == "fired" else ""))
    if brief and not tasks and not rems:
        return ""
    return (f"Agenda for: {time.strftime('%A %d %B %Y', s)}\n\n"
            f"Todo:\n" + ("\n".join(tasks) or "(nothing on this day)")
            + "\n\nReminders:\n" + ("\n".join(rems) or "(none on this day)"))


@tool("calendar", "Open the calendar on screen. date (today, tomorrow, a weekday, YYYY-MM-DD) opens that day's view (its tasks and "
      "reminders); without a date it opens this month.", {"date": S})
def calendar(a):
    d = (a.get("date") or "").strip()
    if d:
        d = time.strftime("%Y-%m-%d", time.localtime(day(d)))
        qs("calendar", "date", d)
    else:
        qs("calendar", "open")
    return f"Calendar open on {d}." if d else "Calendar open on this month."


# The Gita reader on the bar (Ahaan, 2026-11-05). The panel goes through the
# shell like the calendar does. Text comes straight from the book's files, so
# reading a verse neither moves the reading place nor needs the panel open, and the
# purports (1.3 MB the shell only loads on S or P) don't get loaded into it.
#
# No gate and no seal: this is a published book in a file the broker reads by
# fixed path, not one of Ahaan's documents, so "what does 2.47 say" must not close
# off the web for the rest of the conversation the way read does.
GITA_DIR = Path(os.environ.get("XDG_DATA_HOME") or HOME / ".local/share") / "hyprahaan"
GITA_REF = re.compile(r"(\d+)\D+(\d+)")     # GitaState.find's: "2.13", "2 13", "bg 2.13"
_gita_book = {}


def gita_file(name):
    if name not in _gita_book:
        try:
            _gita_book[name] = json.loads((GITA_DIR / name).read_text(encoding="utf-8"))
        except (OSError, ValueError):
            raise Refused("the Gita text is not built on this machine "
                          "(python3 ~/.config/scripts/gita-from-pdf.py <book.pdf>)")
    return _gita_book[name]


def gita_verse(ref):
    """(chapter, verse) for a reference. As GitaState.find does, any verse of a
    merged page finds it: 1.17 is the page 1.16-18."""
    m = GITA_REF.search(str(ref or ""))
    if m:
        for c in gita_file("gita.json").get("chapters", []):
            if c.get("n") == int(m.group(1)):
                for v in c.get("verses", []):
                    p = [int(x) for x in str(v.get("n")).split("-")]
                    if p[0] <= int(m.group(2)) <= p[-1]:
                        return c, v
    raise Refused(f"no such verse: {ref} (give chapter.verse, e.g. 2.47)")


def gita_tr(v):
    return "\n".join((f"{x['who']}: " if x.get("who") else "") + x.get("t", "") for x in v.get("tr", []))


def gita_place():
    """The reading place, from the running shell: '4.11 (read)' -> '4.11'."""
    out = qs("gita", "where")
    m = re.match(r"(\d+\.[\d-]+) ", out)
    if not m:
        raise Refused("could not reach the Gita reader (is the shell running?)")
    return m.group(1)


@tool("gita", "The Bhagavad-gita As It Is, in the reader on the bar. action: read (a verse's text for you, "
      "ref = chapter.verse, default the current reading place; purport=true adds word meanings and the purport; "
      "does not open the panel or move the place) | search (query: words, \"a phrase\", -excluded; the "
      "first 5 hits with translations) | where (the current reading place) | open (the panel; with ref, at that "
      "verse) | close | next | previous | random (these move the place and open the panel).",
      {"action": {"type": "string", "enum": ["read", "search", "where", "open", "close", "next", "previous", "random"]},
       "ref": S, "query": S, "purport": {"type": "boolean"}}, ["action"], raw=True)
def gita(a):
    act_ = (a.get("action") or "").strip()
    gita_file("gita.json")          # no book: say so before anything opens
    if act_ == "read":
        c, v = gita_verse(a.get("ref") or gita_place())
        out = [f"Bg. {v['id']} (chapter {c['n']}, {c.get('title', '')})"]
        out += [x.get("t", "") for x in v.get("roman", [])]
        out += ["Translation:", gita_tr(v)]
        if a.get("purport"):
            x = gita_file("gita-extras.json").get(v["id"]) or {}
            if x.get("syn"):
                out += ["Word meanings:", x["syn"]]
            out += ["Purport:", "\n\n".join(x.get("pp") or []) or "(this verse has none)"]
        return "\n".join(out)
    if act_ == "search":
        q = (a.get("query") or "").strip()
        if not q:
            raise Refused("search for what?")
        # "--": the reader's syntax has -word, and qs takes that for a flag
        # (measured: "-war duty" exits 109 without it).
        # No hits reads "0 |": qs() strips the space a partition(" | ") needs.
        m = re.fullmatch(r"(\d+) \|\s*(.*)", qs("gita", "search", "--", q))
        if not m:
            raise Refused("could not reach the Gita reader (is the shell running?)")
        if m.group(1) == "0":
            return f"No verse matches {q!r}."
        hits = [f"{r}: {gita_tr(gita_verse(r)[1])}" for r in m.group(2).split()]
        return f"Matches: {m.group(1)}. Showing {len(hits)}:\n" + "\n".join(hits)
    if act_ == "where":
        return "Current place: " + gita_place()
    if act_ == "close":
        qs("gita", "close")
        return "Gita closed."
    if act_ == "open":
        ref = a.get("ref")
        target = gita_verse(ref)[1]["id"] if ref else None    # a bad ref opens nothing
        qs("gita", "open")
        if target:
            qs("gita", "go", target)
        return f"Gita open at {gita_place()}."
    if act_ in ("next", "previous", "random"):
        qs("gita", "open")
        qs("gita", {"previous": "prev"}.get(act_, act_))
        return f"Gita open at {gita_place()}."
    raise Refused("action must be read, search, where, open, close, next, previous or random")


@tool("music", "Control music. action: open (the player panel) | play_pause | next | previous | shuffle | "
      "repeat | state.", {"action": {"type": "string", "enum": ["open", "play_pause", "next", "previous",
                                                               "shuffle", "repeat", "state"]}}, ["action"])
def music(a):
    fn = {"play_pause": "playpause", "previous": "prev"}.get(a["action"], a["action"])
    out = qs("music", fn)
    if fn == "state":
        return out
    time.sleep(0.4)
    now = act.sh(["playerctl", "metadata", "--format", "{{status}}: {{title}} — {{artist}}"]).strip()
    return f"Done. {now}" if now else "Done."


SPOTIFY = re.compile(r"(?:spotify:|https?://open\.spotify\.com/(?:intl-[a-z]+/)?)"
                     r"(track|album|playlist|artist|show|episode)[:/]([A-Za-z0-9]{22})")


@tool("play_spotify", "Play a Spotify track/album/playlist/artist in Spotsie (starting it if needed). "
      "`link` is a spotify: URI or an open.spotify.com link: find one on the web first "
      "(e.g. search 'about you the 1975 open.spotify.com').", {"link": S}, ["link"], leaves=True)
def play_spotify(a):
    m = SPOTIFY.search(a.get("link", ""))
    if not m:
        raise Refused("that is not a Spotify link")
    uri = f"spotify:{m.group(1)}:{m.group(2)}"
    if "spotsie" not in act.sh(["playerctl", "-l"]).split():
        act.exec_cmd("spotsie")
        for _ in range(60):
            time.sleep(0.25)
            if "spotsie" in act.sh(["playerctl", "-l"]).split():
                time.sleep(1.0)
                break
        else:
            return "Spotsie didn't start."
    playing = lambda: act.sh(["playerctl", "-p", "spotsie", "metadata", "xesam:url"]).strip()
    was = playing()
    act.sh(["spotsie", "play-uri", uri], timeout=15)
    # Until it has changed over. A fixed 1.5 s reported the song from before,
    # paused, as the one playing (her log, 26 Oct and 2 Nov).
    end = time.monotonic() + 6
    while time.monotonic() < end and not (playing() == uri if m[1] in ("track", "episode") else playing() not in ("", was)):
        time.sleep(0.2)
    else:
        time.sleep(0.3)
    now = act.sh(["spotsie", "now-playing"], timeout=5).strip()
    if m[1] in ("track", "episode") and playing() != uri:
        return f"Sent to Spotsie, which has not started it yet (it shows {now or 'nothing'})."
    return f"Playing {now}" if now else f"Sent {uri} to Spotsie."


@tool("queue_music", "Play something NEXT, after the current track ends, in whatever player is running "
      "(MPRIS — Spotsie, a browser, mpv ...). action add: `link` is a spotify: URI or open.spotify.com link "
      "(find one on the web, as for play_spotify) or another URI the player takes; `title` is "
      "'Song — Artist' for the list. Several adds play in order. action list | clear. Once the queue "
      "has played, the album/playlist that was on before does not resume.",
      {"action": {"type": "string", "enum": ["add", "list", "clear"]}, "link": S, "title": S}, ["action"], leaves=True)
def queue_music(a):
    # mqueue.py is the queue; this is only its door. Quiet tier, like music:
    # it changes what plays next, nothing more.
    import mqueue
    if a["action"] == "clear":
        mqueue.clear()
        return "Queue cleared."
    if a["action"] == "list":
        d = mqueue.load()
        if not d["items"]:
            return "The queue is empty."
        return f"Up next in {d['player']}:\n" + "\n".join(
            f"{i + 1}. {x.get('title') or x['uri']}" for i, x in enumerate(d["items"]))
    if not (a.get("link") or "").strip():
        raise Refused("give a link to queue")
    # Any other URI is fetched by the player, so it could carry what was read.
    if not SPOTIFY.search(a["link"]):
        b.outbound("page", a["link"])
    try:
        return mqueue.add(a["link"], a.get("title") or "")
    except ValueError as e:
        raise Refused(str(e))


@tool("volume", "Set volume: level 0-100, or change (+/- percent), or mute true/false.",
      {"level": I, "change": I, "mute": {"type": "boolean"}})
def volume(a):
    return act.volume({k: v for k, v in a.items() if v is not None}, False)["msg"]


@tool("brightness", "Set screen brightness: level 1-100, or change (+/- percent).", {"level": I, "change": I})
def brightness(a):
    return act.brightness({k: v for k, v in a.items() if v is not None}, False)["msg"]


@tool("bluetooth", "Bluetooth. action: status | on | off | connect | disconnect (device = part of a PAIRED "
      "device's name; pairing new devices is not possible from EVE).",
      {"action": {"type": "string", "enum": ["status", "on", "off", "connect", "disconnect"]}, "device": S},
      ["action"])
def bluetooth(a):
    act_ = a["action"]
    if act_ == "status":
        show = act.sh(["bluetoothctl", "show"])
        conn = act.sh(["bluetoothctl", "devices", "Connected"]).strip()
        paired = act.sh(["bluetoothctl", "devices", "Paired"]).strip()
        return ("Powered: " + ("yes" if "Powered: yes" in show else "no") +
                f"\nConnected:\n{conn or '(none)'}\nPaired:\n{paired or '(none)'}")
    if act_ in ("on", "off"):
        if not gate("bluetooth", a, f"Turn Bluetooth {act_}?", "bluetoothctl power " + act_):
            raise Refused("the user said no")
        act.sh(["bluetoothctl", "power", act_], timeout=10)
        return f"Bluetooth {act_}."
    want = (a.get("device") or "").lower().strip()
    devs = [l.split(" ", 2)[1:] for l in act.sh(["bluetoothctl", "devices", "Paired"]).splitlines()
            if l.startswith("Device ") and len(l.split(" ", 2)) == 3]
    hits = [(mac, name) for mac, name in devs if want and want in name.lower()]
    if not hits:
        raise Refused("no paired device matches; paired: " + ", ".join(n for _, n in devs))
    mac, name = hits[0]
    if not gate("bluetooth", a, f"{act_.capitalize()} {name}?", f"bluetoothctl {act_} {mac}"):
        raise Refused("the user said no")
    if act_ == "connect" and "Powered: yes" not in act.sh(["bluetoothctl", "show"]):
        act.sh(["bluetoothctl", "power", "on"], timeout=10)
    out = act.sh(["timeout", "20", "bluetoothctl", act_, mac], timeout=25)
    ok = "successful" in out.lower()
    return f"{'Done' if ok else 'Failed'}: {act_} {name}" + ("" if ok else f" ({out.strip().splitlines()[-1:]})")


# the desktop's own switches (2026-11-11)
#
# Ahaan asked for these from the list of things EVE could do safely that were
# not built: dated tasks (todo above), window control, the clipboard, audio
# outputs and app volumes, power profile / night light / do not disturb,
# notification history and downloads. Theme, settings pages, wifi and
# lock/suspend were left out on purpose. Every one below is reversible by
# saying the opposite, so they use gate() (free, asks only after a web page
# this turn), like volume and bluetooth.

def _place(c):
    n = (c.get("workspace") or {}).get("name", "?")
    return "the scratchpad" if n.startswith("special") else f"workspace {n}"


def _empty_workspace():
    """The first with nothing on it. One that is a space (workspace N is space
    N, SpacesState.qml) only when there is no other: a window sent there would
    turn up in "Work"."""
    used = {c["workspace"].get("id") for c in act.clients()} | {(act.hj("activeworkspace") or {}).get("id")}
    try:
        spaces_ = {int(n) for n in re.findall(r'"slot":\s*(\d+)', (HOME / ".local/state/hyprahaan/spaces.json").read_text())}
    except OSError:
        spaces_ = set()
    free = [n for n in range(1, 11) if n not in used]
    return next((n for n in free if n not in spaces_), free[0] if free else None)


@tool("window", "Arrange windows. action: list (every window and its workspace) | focus (go to it) | move (send it to `workspace`, "
      "without going along; with none given, an empty one) | fullscreen | float (toggle floating/tiled) | workspace (go to `workspace`; "
      "no app). app = the app's name, or 'active' for the focused window (the default). workspace = 1-10, 'empty' or 'scratchpad'.",
      {"action": {"type": "string", "enum": ["list", "focus", "move", "fullscreen", "float", "workspace"]},
       "app": S, "workspace": S}, ["action"])
def window(a):
    # act.window and act.workspace were written for the old planner and never
    # exposed after the move to Claude.
    #
    # list, "empty" and the answer's from-and-to since 2026-12-24: "move it to
    # another workspace" was help, two hyprctl lookups and a raw dispatch, and
    # that asked him for a yes. What it takes to do the job is in here now.
    act_, to = a["action"], (a.get("workspace") or "").strip().lower()
    if act_ == "list":
        here, rows = (act.hj("activeworkspace") or {}).get("name"), {}
        for c in sorted(act.clients(), key=lambda c: (c["workspace"].get("id", 0) < 0, c["workspace"].get("id", 0), c.get("focusHistoryID", 99))):
            where = _place(c) + (" (on screen)" if c["workspace"].get("name") == here else "")
            rows.setdefault(where, []).append(f"  {act.label(c)}: {(c.get('title') or '')[:80]}"
                                              + ("  [focused]" if c.get("focusHistoryID") == 0 else ""))
        return "\n".join(w + "\n" + "\n".join(r) for w, r in rows.items()) or "No windows are open."
    ws = None
    if act_ in ("move", "workspace"):
        if to in ("scratchpad", "scratch", "special", "special:magic", "magic"):
            ws = "special:magic"
        elif to in ("", "empty", "new", "another", "free") and (to or act_ == "move"):
            ws = _empty_workspace()
            if ws is None:
                raise Refused("all ten workspaces are in use; which one?")
        elif to.isdigit() and 1 <= int(to) <= 10:
            ws = int(to)
        else:
            raise Refused("which workspace? 1-10, empty or scratchpad")
    if act_ == "workspace":
        if ws == "special:magic":
            if not act._shown_specials():
                act.dispatch('hl.dsp.workspace.toggle_special("magic")')
            return "The scratchpad is open."
        return act.workspace({"n": ws}, False)["msg"]
    app = (a.get("app") or "active").strip()
    act._SAID[0] = said()
    # The one it will be, looked up the way act.window does.
    found = act.find_windows(act.refine_match(app, said()))
    r = act.window({"app": app, "action": act_, "workspace": ws}, False)
    if r["kind"] != "done":
        raise Refused(r["msg"] + ". Open: " + ", ".join(sorted({act.label(c) for c in act.clients()})))
    if act_ != "move" or not found:
        return r["msg"]
    was, end = found[0], time.monotonic() + 1
    while True:
        now = next((c for c in act.clients() if c["address"] == was["address"]), was)
        there = now["workspace"].get("name") == str(ws)
        if there or time.monotonic() > end:
            break
        time.sleep(0.05)
    who = f"{act.label(was)} ({(was.get('title') or '')[:50]})"
    if not there:
        return f"{who} is still on {_place(now)}: Hyprland did not move it."
    more = [c for c in found[1:] if c.get("class") == was.get("class")]
    return f"Moved {who} from {_place(was)} to {_place(now)}." + (
        f" {len(more)} more {act.label(was)} window(s) stayed: " + "; ".join(f"{(c.get('title') or '')[:40]} on {_place(c)}" for c in more[:5]) if more else "")


@tool("clipboard", "Put text on Ahaan's clipboard so he can paste it (a command, an address, a reply "
      "draft). Copy only: you cannot read the clipboard.", {"text": S}, ["text"])
def clipboard(a):
    # Write-only on purpose. Reading it would hand Claude whatever was last
    # copied anywhere — a password from the manager, a token — so that would
    # have to seal; nobody asked for it. Writing moves nothing off the machine.
    text = a.get("text") or ""
    if not text.strip():
        raise Refused("copy what?")
    if not gate("clipboard", a, "Copy this to the clipboard?", text[:400]):
        raise Refused("the user said no")
    # wl-copy forks a server that holds the selection; DEVNULL for its stdout
    # and stderr so it inherits no pipe (the SIGPIPE rule).
    try:
        subprocess.run(["wl-copy", "--", text], stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL,
                       stderr=subprocess.DEVNULL, timeout=5, start_new_session=True)
    except (OSError, subprocess.TimeoutExpired) as e:
        raise Refused(f"could not copy: {e}")
    return f"Copied ({len(text)} characters)."


def _sinks():
    """Output devices, as Ahaan would name them. The raw laptop "Speaker" is
    left out when "Speaker Pro" exists: that is the bass-routing filter in
    front of the broken right driver (system map, Audio), and playing to the
    raw sink would bypass it."""
    try:
        sinks = json.loads(act.sh(["pactl", "-f", "json", "list", "sinks"]) or "[]")
    except ValueError:
        sinks = []
    names = {x.get("description") for x in sinks}
    return [x for x in sinks if not (x.get("description") == "Speaker" and "Speaker Pro" in names)]


def _app_streams():
    """What apps are playing, without the plumbing. Measured 2026-11-11: the
    bass-route filter's own output (node.name effect_output.bassroute, which
    feeds the raw speaker) is a sink-input too, named "Speaker Pro". Listed
    as an app it reads as nonsense; MOVED to another output with the apps it
    would break the speaker chain. A filter or loopback carries
    node.link-group / node.virtual; an app's stream has neither."""
    try:
        streams = json.loads(act.sh(["pactl", "-f", "json", "list", "sink-inputs"]) or "[]")
    except ValueError:
        return []
    out = []
    for x in streams:
        pr = x.get("properties", {})
        if pr.get("node.link-group") or pr.get("node.virtual") == "true":
            continue
        out.append((x, pr.get("application.name") or pr.get("media.name") or "?"))
    return out


@tool("audio", "Where sound plays, and each app's volume — the same things the bar's volume panel and "
      "wiremix do. action: outputs (list them) | output (all sound to `device`, as outputs names it) | "
      "apps (what is playing, its volume and device) | app_output (one app to `device`) | app_volume "
      "(app + level 0-150, or mute true/false).",
      {"action": {"type": "string", "enum": ["outputs", "output", "apps", "app_output", "app_volume"]},
       "device": S, "app": S, "level": I, "mute": {"type": "boolean"}}, ["action"])
def audio(a):
    # Ahaan, 2026-11-11: "Let eve do whatever my manual audio settings does
    # already. No new stuff" — so each action is one thing he can already do
    # by hand, and nothing more:
    #   output      the volume panel's pick (Bar.qml audSetSink:
    #               Pipewire.preferredDefaultAudioSink), which is
    #               `pactl set-default-sink`: it sets the configured default,
    #               and WirePlumber moves every app that follows the default.
    #   app_output  wiremix moving one app: `pactl move-sink-input`.
    #   app_volume  wiremix's per-app slider and mute.
    # Whatever WirePlumber does afterwards with those choices (a configured
    # default outranks Bluetooth's priority; a moved app is remembered) is
    # what it already does for his own clicks.
    act_ = a["action"]
    sinks = _sinks()
    label = lambda x: x.get("description") or x["name"]

    def device():
        want = (a.get("device") or "").strip()
        best = max(sinks, key=lambda x: act.similar(want, label(x)), default=None)
        if not want or not best or act.similar(want, label(best)) < 0.6:
            raise Refused("no output matches; they are: " + ", ".join(label(x) for x in sinks))
        return best

    if act_ == "outputs":
        cur = act.sh(["pactl", "get-default-sink"]).strip()
        return "\n".join(f"{'▶ ' if x['name'] == cur else '  '}{label(x)}" for x in sinks)
    if act_ == "output":
        best = device()
        if not gate("audio", a, "Play through this?", label(best)):
            raise Refused("the user said no")
        act.sh(["pactl", "set-default-sink", best["name"]])
        return f"Sound now plays through {label(best)}."
    streams = [(x, n) for x, n in _app_streams() if n != "?"]
    if act_ == "apps":
        if not streams:
            return "Nothing is playing."
        where = {x["index"]: label(x) for x in sinks}
        def vol(x):
            v = next(iter((x.get("volume") or {}).values()), {})
            return v.get("value_percent", "?")
        return "\n".join(f"{n}: {vol(x)}{' (muted)' if x.get('mute') else ''} on {where.get(x.get('sink'), '?')}"
                         for x, n in streams)
    want = (a.get("app") or "").strip()
    hits = [(x, n) for x, n in streams if want and act.similar(want, n) >= 0.6]
    if not hits:
        raise Refused("no playing app matches; playing: " + (", ".join(n for _, n in streams) or "nothing"))
    names = ", ".join(sorted({n for _, n in hits}))
    if act_ == "app_output":
        best = device()
        if not gate("audio", a, f"Move {names} to this?", label(best)):
            raise Refused("the user said no")
        for x, _ in hits:
            act.sh(["pactl", "move-sink-input", str(x["index"]), best["name"]])
        return f"{names} now plays through {label(best)}."
    if "mute" not in a and a.get("level") is None:
        raise Refused("set it to what? level 0-150, or mute")
    if a.get("level") is not None and not 0 <= a["level"] <= 150:
        raise Refused("level must be 0-150")
    for x, _ in hits:
        if isinstance(a.get("mute"), bool):
            act.sh(["pactl", "set-sink-input-mute", str(x["index"]), "1" if a["mute"] else "0"])
        if a.get("level") is not None:
            act.sh(["pactl", "set-sink-input-volume", str(x["index"]), f"{a['level']}%"])
    what = ("muted" if a.get("mute") else "unmuted") if isinstance(a.get("mute"), bool) else f"at {a['level']}%"
    return f"{names} {what}."


@tool("power", "Power profile and night light. action: profile (get, or set `value` = power-saver | "
      "balanced | performance) | night_light (value = on | off | status, or a temperature in kelvin "
      "like 4000).", {"action": {"type": "string", "enum": ["profile", "night_light"]}, "value": S},
      ["action"])
def power(a):
    # The same two scripts the battery and display panels call, so the bar's
    # own indicators follow (power-profile.sh owns which daemon answers).
    v = (a.get("value") or "").strip().lower()
    if a["action"] == "profile":
        if not v or v == "get":
            return "Power profile: " + act.sh([str(SCRIPTS / "power-profile.sh"), "get"]).strip()
        if v not in ("power-saver", "balanced", "performance"):
            raise Refused("power-saver, balanced or performance")
        if not gate("power", a, "Switch power profile?", v):
            raise Refused("the user said no")
        act.sh([str(SCRIPTS / "power-profile.sh"), "set", v], timeout=10)
        return "Power profile: " + act.sh([str(SCRIPTS / "power-profile.sh"), "get"]).strip()
    nl = str(SCRIPTS / "nightlight.sh")

    def status():
        # nightlight.sh status prints "<on|off>|<kelvin>".
        st, _, k = act.sh([nl, "status"]).strip().partition("|")
        return f"Night light: {st or '?'}" + (f" ({k} K)" if k else "")
    if not v or v == "status":
        return status()
    if v in ("on", "off"):
        args = [v]
    elif re.fullmatch(r"\d{4}", v) and 1000 <= int(v) <= 6500:
        args = ["set", v]
    else:
        raise Refused("on, off, status, or a temperature 1000-6500")
    if not gate("power", a, "Night light?", " ".join(args)):
        raise Refused("the user said no")
    # nightlight.sh starts hyprsunset detached itself.
    act.sh([nl, *args], timeout=10)
    return status()


@tool("status", "The machine at a glance: battery (health and charge limit too), power profile, CPU, heat, memory, disk, network, "
      "uptime, and what is using the most.", {})
def status(a):
    # "How is my laptop doing" was seven commands on 29 Nov, and the battery
    # four on 23 Dec, two of them cards. Files under /sys and one run of top;
    # the NVIDIA chip is only asked whether it is asleep, because nvidia-smi
    # wakes it (system map, Hybrid graphics).
    def rd(p, d=""):
        try:
            return Path(p).read_text().strip()
        except OSError:
            return d
    num = lambda p: int(rd(p) or 0) if (rd(p) or "0").lstrip("-").isdigit() else 0
    out = [f"{rd('/sys/class/dmi/id/product_name', 'This computer')}, Linux {os.uname().release}, up {act.sh(['uptime', '-p']).strip()[3:] or '?'}"]
    for bat in sorted(Path("/sys/class/power_supply").glob("BAT*")):
        k = "charge" if (bat / "charge_full").exists() else "energy"
        now, full, new, rate = (num(bat / f) for f in (f"{k}_now", f"{k}_full", f"{k}_full_design", "current_now" if k == "charge" else "power_now"))
        st, left = rd(bat / "status"), ""
        if rate and st in ("Discharging", "Charging"):
            h = (now if st == "Discharging" else max(0, full - now)) / rate
            left = f", about {int(h)} h {int(h % 1 * 60)} min {'left' if st == 'Discharging' else 'to full'}"
        out.append(f"Battery: {rd(bat / 'capacity')}%, {st.lower()}{left}; charge limit {rd(bat / 'charge_control_end_threshold', 'not set')}%"
                   + (f"; holds {full * 100 // new}% of what it did when new" if new else "") + f"; {rd(bat / 'cycle_count', '?')} cycles")
    out.append("Power profile: " + act.sh([str(SCRIPTS / "power-profile.sh"), "get"]).strip())
    # The second of two looks: top's first, like ps, is an average since each
    # program started.
    top = act.sh(["top", "-b", "-n", "2", "-d", "0.6", "-o", "%CPU", "-w", "200"], timeout=8).split("\ntop - ")[-1].splitlines()
    idle = next((re.search(r"([\d.]+) id", l) for l in top if l.startswith("%Cpu")), None)
    heat = [f"{rd(h / 'name')} {num(h / 'temp1_input') // 1000} °C" for h in sorted(Path("/sys/class/hwmon").glob("hwmon*"))
            if rd(h / "name") in ("coretemp", "k10temp", "nvme") and num(h / "temp1_input")]
    out.append(f"CPU: {100 - float(idle[1]):.0f}% busy" if idle else "CPU: ?")
    out[-1] += f", load {' '.join(rd('/proc/loadavg').split()[:3])}; " + ", ".join(heat)
    at = next((i for i, l in enumerate(top) if l.split()[:1] == ["PID"]), len(top))
    rows = [l.split(None, 11) for l in top[at + 1:]]
    out.append("Using the most CPU (100% is one core): " + ", ".join(f"{r[11].strip()} {r[8]}%" for r in rows[:5] if len(r) == 12))
    mem = {k: int(v) // 1024 for k, v in re.findall(r"(\w+):\s+(\d+)", rd("/proc/meminfo"))}
    big = [l.split(None, 1) for l in act.sh(["ps", "-eo", "rss=,comm=", "--sort=-rss"]).splitlines()[:4]]
    out.append(f"Memory: {(mem.get('MemTotal', 0) - mem.get('MemAvailable', 0)) / 1024:.1f} of {mem.get('MemTotal', 0) / 1024:.1f} GB used; most: "
               + ", ".join(f"{n.strip()} {int(r) // 1024} MB" for r, n in big))
    d = shutil.disk_usage(HOME)
    out.append(f"Disk: {d.free / 1e9:.0f} GB free of {d.total / 1e9:.0f}")
    out += [f"NVIDIA chip: {'asleep' if rd(g) == 'suspended' else 'awake'}" for g in Path("/sys/bus/pci/drivers/nvidia").glob("0*/power/runtime_status")]
    out.append(wifi({"action": "status"}))
    return "\n".join(out)


@tool("notifications", "Ahaan's notification center on the bar. action: list (what came in) | clear | "
      "dnd (value on|off: do not disturb) | show. It is private: reading it turns the web off for this conversation.",
      {"action": {"type": "string", "enum": ["list", "clear", "dnd", "show"]}, "value": S}, ["action"])
def notifications(a):
    act_ = a["action"]
    if act_ == "show":
        qs("notifications", "open")
        return "Notification center open."
    if act_ == "list":
        # Other apps' words — a message preview, a 2FA code — so it is treated
        # like a file: sealed first, then redacted.
        b.C.seal("the notification history")
        return qs("notifications", "list") or "(no notifications)"
    if act_ == "clear":
        if not ask("action", "Clear all notifications?", "The notification center empties.", "Yes, clear them"):
            raise Refused("the user said no")
        qs("notifications", "clear")
        return "Notifications cleared."
    v = (a.get("value") or "").strip().lower()
    if v not in ("on", "off"):
        raise Refused("dnd on or off?")
    if not gate("notifications", a, f"Do not disturb {v}?", ""):
        raise Refused("the user said no")
    return "Do not disturb: " + (qs("notifications", "dnd", v) or v)


@tool("downloads", "The newest files in ~/Downloads, newest first, with size and age (names only, never "
      "contents). Open one with open_file.", {"count": I})
def downloads(a):
    d = HOME / "Downloads"
    n = max(1, min(int(a.get("count") or 10), 30))
    try:
        files = [p for p in d.iterdir() if not p.name.startswith(".") and act.safe(p)]
    except OSError:
        return "No Downloads folder."
    # A browser's half-finished download is not a file yet.
    files = [p for p in files if not p.name.endswith((".part", ".crdownload", ".tmp"))]
    files.sort(key=lambda p: p.stat().st_mtime, reverse=True)
    if not files:
        return "Downloads is empty."
    def size(p):
        if p.is_dir():
            return "folder"
        b = p.stat().st_size
        for u in ("B", "KB", "MB", "GB"):
            if b < 1024 or u == "GB":
                return f"{b:.0f} {u}" if u == "B" else f"{b:.1f} {u}"
            b /= 1024
    def age(p):
        m = (time.time() - p.stat().st_mtime) / 60
        return f"{m:.0f} min ago" if m < 60 else f"{m / 60:.0f} h ago" if m < 1440 else f"{m / 1440:.0f} d ago"
    return "\n".join(f"{short(p)}  ({size(p)}, {age(p)})" for p in files[:n])


# windows and apps

@tool("open_url", "Open a web page in a browser on Ahaan's screen. url = an address ('github.com', "
      "'https://…'); or query = words to search (site = 'youtube', 'amazon', 'github', 'reddit', "
      "'wikipedia', 'maps', or a domain, searches that site; images=true for an image search). Opens in "
      "his DEFAULT browser (Settings → Defaults); browser = a name only when he names one. Never use "
      "open_app for a website.",
      {"url": S, "query": S, "site": S, "images": {"type": "boolean"}, "browser": S, "workspace": I}, leaves=True)
def open_url(a):
    # Ahaan, 2026-11-10: "open <site>" went to open_app("zen") — there was no
    # tool that opens a page, and open_app's own description offered zen as
    # its example — then "use chromium" opened the ChatGPT web app (act.py,
    # exec_name). act.open_url has always opened in DEFAULT_BROWSER; it just
    # was not reachable from here.
    #
    # The address is the payload: a page opened with text from a file in its
    # query string has carried that text out, whoever's browser asks for it.
    # So it goes through the same check as EVE's own searches (outbound).
    # Until 2026-12-22 one local read refused every link for good, "open
    # youtube" included. In a sealed chat a site's front door still opens if
    # he named the site himself.
    args = {k: a[k] for k in ("url", "query", "site", "images", "browser", "workspace") if a.get(k)}
    if not any(k in args for k in ("url", "query", "site")):
        raise Refused("open what? give a url, or words to search")
    what = args.get("url") or " ".join(x for x in (args.get("site"), args.get("query")) if x)
    host = re.sub(r"^(?:https?://)?(?:www\.)?", "", args.get("url") or "").strip("/").lower()
    named = args.get("url") and re.fullmatch(r"[a-z0-9-]+(?:\.[a-z0-9-]+){1,2}", host) and host.split(".")[0] in b.C.said.lower()
    if not (b.C.sealed and named):
        b.outbound("page" if args.get("url") else "search", what)
    if not b.C.out.known(what) and args.get("url") and not gate("open_url", a, "Open this page?", what):
        raise Refused("the user said no")
    r = act.open_url(args, False)
    if r["kind"] != "done":
        raise Refused(r["msg"])
    return r["msg"]


@tool("open_app", "Open an app by name (e.g. 'spotsie', 'kitty', 'obsidian'); if it is already open it is "
      "brought forward. 'browser' / 'terminal' mean his default ones. For a website use open_url, not "
      "this. workspace optional.", {"app": S, "workspace": I}, ["app"])
def open_app(a):
    if not gate("open_app", a, "Open this app?", a["app"]):
        raise Refused("the user said no")
    return act.open_app({"app": a["app"], "workspace": a.get("workspace"), "_said": said()}, False)["msg"]


@tool("close_app", "Close an app's window. all=true closes every window of that app (asks first if more "
      "than one).", {"app": S, "all": {"type": "boolean"}}, ["app"])
def close_app(a):
    app = a["app"].strip()
    if app in ("", "*", "all", "everything"):
        raise Refused("name the app to close")
    found = act.find_windows(app)
    targets = found if a.get("all") else found[:1]
    if not targets:
        return f"No open window matches “{app}”."
    names = ", ".join(act.label(c) + " — " + (c.get("title") or "")[:40] for c in targets)
    if len(targets) > 1:
        if not ask("action", f"Close {len(targets)} windows?", names, "Yes, close them"):
            raise Refused("the user said no")
    elif not gate("close_app", a, "Close this window?", names, "Yes, close it"):
        raise Refused("the user said no")
    for c in targets:
        act.dispatch(f"hl.dsp.window.close({{ window = 'address:{c['address']}' }})")
    return f"Closed {names}"


# captures

@tool("screenshot", "Take a screenshot. target: region (Ahaan drags a box) | full | window (with `window` = "
      "app name, or the focused one). A window is captured wherever it is, on another workspace or under others: never focus, "
      "move or fullscreen one for it. dest: file | clipboard | both (default both). For HIM to keep; to see the screen yourself "
      "use look.",
      {"target": {"type": "string", "enum": ["region", "full", "window"]}, "window": S,
       "dest": {"type": "string", "enum": ["file", "clipboard", "both"]}, "delay": I}, ["target"])
def screenshot(a):
    if not gate("screenshot", a, "Take a screenshot?", a["target"] + (" " + a["window"] if a.get("window") else "")):
        raise Refused("the user said no")
    act._SAID[0] = said()
    r = act.screenshot({"target": a["target"], "match": a.get("window"), "dest": a.get("dest") or "both",
                        "delay": a.get("delay")}, False)
    # act's line says "saved to Pictures/…", relative to home; read
    # takes a relative path as under ~/EVE, so the full one is named.
    return r["msg"] + (f"\nFile: {short(r['path'])}" if r.get("path") else "")


@tool("record", "Screen recording. action: start (target full|region|window, audio none|desktop|both, "
      "optional seconds, optional window app name) | stop.",
      {"action": {"type": "string", "enum": ["start", "stop"]},
       "target": {"type": "string", "enum": ["full", "region", "window"]},
       "audio": {"type": "string", "enum": ["none", "desktop", "both"]}, "seconds": I, "window": S},
      ["action"])
def record(a):
    if a["action"] == "stop":
        # Where it went is part of the answer: "stop, and open it" needed a search.
        rec = lambda: "recording" in act.sh([str(SCRIPTS / "screenrecord.sh"), "status"])
        if not rec():
            return "Nothing is being recorded."
        began = time.time()
        act.record_stop({}, False)
        d, new = Path(os.environ.get("SCREENRECORD_DIR") or HOME / "Videos/Screencasts"), []
        while time.time() < began + 10 and (rec() or not new):
            time.sleep(0.3)
            new = [p for p in d.glob("*.mp4") if p.stat().st_mtime >= began - 2] if d.is_dir() else []
        return "Recording stopped." + (f"\nFile: {short(max(new, key=lambda p: p.stat().st_mtime))}" if new else f" It is being saved to {short(d)}.")
    if not gate("record", a, "Start recording?", f"{a.get('target', 'full')}, audio {a.get('audio', 'none')}"):
        raise Refused("the user said no")
    act._SAID[0] = said()
    r = act.record_start({"target": a.get("target") or "full", "audio": a.get("audio") or "none",
                          "seconds": a.get("seconds"), "match": a.get("window")}, False)
    return r["msg"]


# root: only the settings menu's own four, only with his password

PKG = re.compile(r"[a-z0-9@._+-]{1,80}")


def _terminal(title, script, args, wait_s=1800):
    """The settings menu's terminal flow (Settings._term), plus a file the
    exit code lands in so the result can be reported back."""
    rc = b.C.asks / f"rc-{time.time_ns()}"
    inner = shlex.join([str(SCRIPTS / script), *args])
    inner += (f"; rc=$?; echo $rc > {shlex.quote(str(rc))}; [ $rc -eq 130 ] && exit 0; "
              "if [ $rc -eq 0 ]; then printf '\\n✅ Done — press any key to close '; "
              "else printf '\\n⚠ Something went wrong — scroll up for the details. Press any key to close '; fi; "
              "read -rsn1 _")
    act.exec_cmd(shlex.join(["kitty", "--title", title, "-e", "bash", "-c", inner]))
    # A terminal closed with SUPER+C never writes rc: bash dies with it. The
    # first cut then waited out all 30 min with the turn stuck on "Pondering…
    # 1 queued" (Ahaan, 2026-10-26). The rc path is unique and sits in bash's
    # own command line, so pgrep on it says whether that terminal is still up;
    # 5 s of grace covers kitty starting.
    start = time.monotonic()
    while time.monotonic() < start + wait_s:
        if rc.exists():
            code = rc.read_text().strip()
            rc.unlink(missing_ok=True)
            return code
        if b.C.stopped:
            return None
        if time.monotonic() > start + 5 and not _alive(rc):
            time.sleep(0.5)                 # rc is written just before bash exits
            if rc.exists():
                continue
            return "closed"
        time.sleep(0.5)
    return None


def _alive(rc):
    r = subprocess.run(["pgrep", "-f", "-c", "--", str(rc)], capture_output=True, text=True)
    return r.stdout.strip() not in ("", "0")


@tool("system", "Things that need root, exactly as the settings menu does them. action: update (system update "
      "in a terminal) | install / remove (package = an official-repo package name; a terminal opens with it "
      "searched, Ahaan picks it and types his password) | firewall_on | firewall_off (Ahaan types his "
      "password into the shell's password box). You never see or handle the password; you only learn "
      "whether it went through. AUR installs are not available.",
      {"action": {"type": "string", "enum": ["update", "install", "remove", "firewall_on", "firewall_off"]},
       "package": S}, ["action"])
def system(a):
    act_ = a["action"]
    if act_ in ("firewall_on", "firewall_off"):
        state = act_.split("_")[1]
        ok = ask("privileged", f"EVE asks to turn the firewall {state}. Type your password in the box, or Esc.",
                 f"firewall.sh {state}", "", action=act_)
        return f"Firewall turned {state}." if ok else "Not done: the password box was cancelled or the command failed."
    if act_ == "update":
        code = _terminal("system-update", "system-update.sh", [])
    else:
        pkg = (a.get("package") or "").strip().lower()
        if not PKG.fullmatch(pkg):
            raise Refused("give one package name")
        code = _terminal("pkg-" + act_, f"pkg-{act_}.sh", ["--query", pkg])
    if code is None:
        return "The terminal is still open; no result yet."
    if code == "closed":
        return "The terminal was closed before it finished, so nothing is known to have changed."
    return {"0": "Done — it went through.", "130": "Cancelled in the picker; nothing changed."}.get(
        code, f"It did not go through (exit {code}); the terminal shows why.")


# ── the rest of the shell (2026-12-22) ──────────────────────────────────
PANELS = {"battery": ("battery", "open"), "display": ("display", "open"), "tailscale": ("tailscale", "open"),
          "agent usage": ("agents", "open"), "wifi": ("panel", "net"), "bluetooth": ("panel", "bt"), "sound": ("panel", "aud"),
          "about": ("about", "open"), "calendar": ("calendar", "open"), "todo": ("todo", "open"), "notes": ("notes", "open"),
          "music": ("music", "open"), "gita": ("gita", "open"), "notifications": ("notifications", "open"),
          "reminders": ("reminder", "open"), "new reminder": ("reminder", "prompt"), "screen capture": ("capture", "open"),
          "spaces": ("spaces", "open")}
MODES = {"apps": "default", "file search": "filesearch", "emoji": "emoji", "clipboard history": "clipboard", "power menu": "powermenu",
         "power profiles": "powerprofiles", "settings menu": "settings"}


@tool("panel", "Open or close any of the shell's own panels for the user. name: " + ", ".join([*PANELS, *MODES]) + ".",
      {"name": {"type": "string", "enum": [*PANELS, *MODES]}, "close": B}, ["name"])
def panel(a):
    n = a["name"]
    if n in MODES:
        finder("close" if a.get("close") else "open:" + MODES[n])
    else:
        target, how = PANELS[n]
        if a.get("close"):
            qs(target, "close")
        elif target == "panel":
            qs("panel", "close")            # toggle is all it has: shut first, so this opens
            qs("panel", "toggle", how)
        else:
            qs(target, how)
    return f"{n.capitalize()} {'closed' if a.get('close') else 'open'}."


@tool("spaces", "The user's spaces (named workspaces). action: list | go (to = a space's name or number) | next | previous | home | "
      "show (the drawer).", {"action": {"type": "string", "enum": ["list", "go", "next", "previous", "home", "show"]}, "to": S}, ["action"])
def spaces(a):
    act_ = a["action"]
    if act_ == "show":
        qs("spaces", "open")
        return "Spaces open."
    rows = qs("spaces", "list")
    if act_ == "list":
        return rows + "\n(* is where he is)"
    if act_ == "go":
        want = (a.get("to") or "").strip().lower()
        hit = [m[1] for m in (re.match(r"[* ] *(\d+)\s+(.*)", l) for l in rows.splitlines())
               if m and want and (want == m[1] or want in m[2].lower())]
        if not hit:
            raise Refused("no such space; they are:\n" + rows)
        qs("spaces", "go", hit[0])
    else:
        qs("spaces", {"next": "next", "previous": "prev"}[act_]) if act_ != "home" else qs("spaces", "go", "0")
    time.sleep(0.3)
    return qs("spaces", "list")


# What ui-prefs.sh keeps, by the names the settings menu shows. EVE's own
# switches (which model, how long chats are kept) are his to flip, not hers.
CHOICES = {"font": ("UI_FONT", "fonts"), "icon theme": ("ICON_THEME", "icons"), "app theme": ("GTK_THEME", "themes"),
           "palette": ("PALETTE", "palettes"), "default browser": ("DEFAULT_BROWSER", "browsers"),
           "default terminal": ("DEFAULT_TERMINAL", "terminals"), "default editor": ("DEFAULT_EDITOR", "editors"),
           "default pdf viewer": ("DEFAULT_PDF", "pdf")}
PREFS = {"dock shown": "DOCK_ENABLED", "dock autohide": "DOCK_AUTOHIDE", "dock position": "DOCK_POSITION", "bar position": "BAR_POSITION",
         "bar style": "BAR_STYLE", "bar autohide": "BAR_AUTOHIDE", "spaces": "SPACES_ENABLED",
         "alt-tab shows special workspace": "SWITCHER_SPECIAL", "notification sound": "NOTIF_SOUND",
         "notifications auto-dismiss": "NOTIF_AUTODISMISS", "notification duration": "NOTIF_DURATION"}
SWITCHES = {"wifi": "wifi", "bluetooth": "bluetooth", "night light": "nightlight", "always awake": "awake", "touchpad": "touchpad",
            "keyboard light": "kbd_backlight"}


def prefs(*args):
    r = subprocess.run([str(SCRIPTS / "ui-prefs.sh"), *args], capture_output=True, text=True, timeout=25)
    if r.returncode:
        raise Refused((r.stderr.strip() or "it did not work").replace("ui-prefs: ", ""))
    return r.stdout.strip()


@tool("settings", "The desktop's settings, as its settings menu has them. action: get | set | options (what `value` can be). name: "
      + ", ".join([*CHOICES, *PREFS, *SWITCHES]) + ". Switches take on/off/toggle.",
      {"action": {"type": "string", "enum": ["get", "set", "options"]}, "name": {"type": "string", "enum": [*CHOICES, *PREFS, *SWITCHES]},
       "value": S}, ["action", "name"])
def settings(a):
    act_, n, v = a["action"], a["name"], (a.get("value") or "").strip()

    def rows():
        # id<TAB>label<TAB>current?; the first column is what `set` takes.
        return [l.split("\t") for l in prefs("list", CHOICES[n][1]).splitlines() if l.strip()]
    if act_ == "options":
        return "\n".join(" · ".join(x for x in r if x) for r in rows()) if n in CHOICES else \
            "on, off, toggle" if n in SWITCHES else "now: " + prefs("get", PREFS[n]) + " (a wrong value is refused and says so)"
    if act_ == "get":
        if n in SWITCHES:
            return act.setting({"name": SWITCHES[n], "state": "toggle"}, True)["msg"].split("(")[-1].rstrip(")").split("→")[0].strip()
        return f"{n}: " + prefs("get", (CHOICES.get(n) or (PREFS.get(n),))[0])
    if not v:
        raise Refused("set it to what?")
    detail = []
    if n in SWITCHES:
        v = v.lower()
        if v not in ("on", "off", "toggle"):
            raise Refused("on, off or toggle")
    elif n in CHOICES:
        # Only something the menu lists: a "default browser" is a command that
        # will be run.
        rs = rows()
        best = max(rs, key=lambda r: max(act.similar(v, x) for x in r[:2]), default=None)
        if not best or max(act.similar(v, x) for x in best[:2]) < 0.6:
            raise Refused("no such option; they are: " + ", ".join(r[1] if len(r) > 1 and r[1] else r[0] for r in rs[:60]))
        v = best[0]
        # A default app is two things, the command and its .desktop file (the
        # third column), and xdg-open goes by the second. On the other lists
        # that column is only colours or a description.
        if CHOICES[n][0].startswith("DEFAULT_") and len(best) > 2 and best[2].endswith(".desktop"):
            detail = [best[2]]
    if not gate("settings", a, "Change this setting?", f"{n} → {v}"):
        raise Refused("the user said no")
    if n in SWITCHES:
        return act.setting({"name": SWITCHES[n], "state": v}, False)["msg"]
    prefs("set", (CHOICES.get(n) or (PREFS.get(n),))[0], v, *detail)
    return f"{n.capitalize()} is now {v}."


@tool("wallpaper", "Change the wallpaper: query = words from its name, or random=true. list=true names them all.",
      {"query": S, "random": B, "list": B})
def wallpaper(a):
    if a.get("list"):
        return act.sh([str(SCRIPTS / "wallpapers.sh"), "list", "all"], timeout=15)[:20_000] or "none found"
    if not a.get("query") and not a.get("random"):
        raise Refused("which one? words from its name, or random=true")
    if not gate("wallpaper", a, "Change the wallpaper?", a.get("query") or "a random one"):
        raise Refused("the user said no")
    act._SAID[0] = "wallpaper"          # act's own check that the sentence was about one
    r = act.wallpaper({"query": a.get("query"), "random": a.get("random")}, False)
    if r["kind"] != "done":
        raise Refused(r["msg"])
    return r["msg"]


@tool("wifi", "Wi-Fi. action: status | list (networks in range) | connect (name = a SAVED or open network) | disconnect | on | off. "
      "For a new network with a password, use panel(wifi): he types it there.",
      {"action": {"type": "string", "enum": ["status", "list", "connect", "disconnect", "on", "off"]}, "name": S}, ["action"])
def wifi(a):
    act_ = a["action"]
    now = lambda: next((l[4:] for l in act.sh(["nmcli", "-t", "-f", "ACTIVE,SSID", "device", "wifi"], timeout=10).splitlines()
                        if l.startswith("yes:")), "")
    if act_ == "status":
        return f"Wi-Fi is {act.sh(['nmcli', 'radio', 'wifi']).strip()}; " + (f"connected to {now()}" if now() else "not connected")
    if act_ == "list":
        seen, out = set(), []
        for l in act.sh(["nmcli", "-t", "-f", "IN-USE,SIGNAL,SECURITY,SSID", "device", "wifi", "list"], timeout=20).splitlines():
            f = l.split(":", 3)
            if len(f) == 4 and f[3] and f[3] not in seen:
                seen.add(f[3])
                out.append(f"{'* ' if f[0] == '*' else '  '}{f[3]}  {f[1]}%  {f[2] or 'open'}")
        return "\n".join(out) or "No networks in range."
    if not gate("wifi", a, f"Wi-Fi: {act_}?", a.get("name") or ""):
        raise Refused("the user said no")
    if act_ in ("on", "off"):
        return act.setting({"name": "wifi", "state": act_}, False)["msg"]
    if act_ == "disconnect":
        cur = now()
        if not cur:
            return "It was not connected."
        act.sh(["nmcli", "connection", "down", "id", cur], timeout=15)
        return f"Disconnected from {cur}."
    want = (a.get("name") or "").strip()
    saved = [l.rsplit(":", 1)[0] for l in act.sh(["nmcli", "-t", "-f", "NAME,TYPE", "connection", "show"]).splitlines() if "wireless" in l]
    best = max(saved, key=lambda n: act.similar(want, n), default="")
    name = best if want and act.similar(want, best) >= 0.7 else want
    if not name:
        raise Refused("connect to which?")
    r = subprocess.run([str(SCRIPTS / "wifi-connect.sh"), name], capture_output=True, text=True, timeout=75)
    if r.returncode:
        raise Refused((r.stderr.strip().splitlines() or ["it did not connect"])[-1].split(":", 1)[-1]
                      + ("; if it needs a password, open panel(wifi)" if name not in saved else ""))
    return f"Connected to {name}."


@tool("session", "Lock or power. action: lock | sleep | hibernate | logout | reboot | shutdown | status | cancel. in_minutes schedules it "
      "instead (one at a time; status shows it, cancel drops it). The user confirms all but lock, status and cancel.",
      {"action": {"type": "string", "enum": ["lock", "sleep", "hibernate", "logout", "reboot", "shutdown", "status", "cancel"]},
       "in_minutes": I}, ["action"])
def session(a):
    # What each one runs is PowerMenu.qml's list, reached over IPC, so EVE's
    # Sleep and the menu's cannot become two different things.
    act_, mins = a["action"], a.get("in_minutes")
    if act_ in ("status", "cancel"):
        return qs("power", act_) or "Nothing is scheduled."
    if mins is not None and not 1 <= mins <= 1440:
        raise Refused("in_minutes is 1 to 1440")
    if act_ != "lock" or mins:
        when = f" in {mins} minutes" if mins else " now"
        if not ask("action", f"{act_.capitalize()}{when}?", "Unsaved work in open apps would be lost."
                   if act_ in ("logout", "reboot", "shutdown") else "", f"Yes, {act_}"):
            raise Refused("the user said no")
    elif not gate("session", a, "Lock the screen?", ""):
        raise Refused("the user said no")
    out = qs("power", "schedule", act_, mins) if mins else qs("power", "run", act_)
    return out or f"{act_.capitalize()}{f' in {mins} minutes' if mins else ''}: done."


@tool("keybinds", "The keyboard shortcuts on this desktop, from its config. query = words to look for (\"screenshot\", \"SUPER + S\").",
      {"query": S})
def keybinds(a):
    q = (a.get("query") or "").lower().split()
    rows = [l.split("\t") for l in act.sh([str(SCRIPTS / "list-keybinds.sh")], timeout=10).splitlines()]
    out = [f"{r[1]}: {r[2]}" for r in rows if len(r) > 2 and all(w in f"{r[1]} {r[2]}".lower() for w in q)]
    return "\n".join(out[:80]) or "No shortcut matches; without a query this lists them all."


# ── seeing the screen ───────────────────────────────────────────────────
# "how about its allowed to screenshot my screen if i ask it to see something
# on it" (2026-12-22). His sentence is the permission when it is about the
# screen; when the model wants a look on its own there is a card. The picture
# is held in memory, password managers blacked out and passwords painted over
# before it goes, and nothing is saved.
ABOUT_SCREEN = re.compile(r"(?i)\b(?:screen|see|seeing|look(?:ing|s)?|show(?:ing|s|n)|window|visible|displayed|dialog|popup|on my|error)\b")
# A picture of it, asked for in any words, is the same request (2026-12-24).
SHOT = re.compile(r"(?i)\b(?:screen ?shots?|snapshot|screengrab)\b")
# "what's this?", "explain that" with nothing attached can only mean the screen.
SHORT_THIS = re.compile(r"(?i)\b(?:this|that|here|these)\b")


def asked_to_look(c=None):
    """c: the window it is about. Naming it ("summarise what's open in brave")
    is pointing at it."""
    s = b.C.said
    if c and {act.norm(x) for x in re.findall(r"[A-Za-z0-9]{3,}", s)} & {act.norm(x) for x in (c.get("class", ""), act.label(c), *re.split(r"[-. ]", c.get("class", ""))) if len(x) > 2}:
        return True
    return bool(ABOUT_SCREEN.search(s) or SHOT.search(s) or (SHORT_THIS.search(s) and len(s.split()) <= 10))


@tool("look", "See the user's screen now: the monitor in use, or one window (window=true for the focused one, or `app`, wherever it is: "
      "nothing moves). For any question about something on screen.", {"window": B, "app": S}, main=True)
def look(a):
    import tools_files
    clients = json.loads(act.sh(["hyprctl", "clients", "-j"]) or "[]")
    mons = json.loads(act.sh(["hyprctl", "monitors", "-j"]) or "[]")
    mon = next((m for m in mons if m.get("focused")), mons[0] if mons else None)
    if not mon:
        raise Refused("no screen to look at")
    it, app = next((c for c in clients if c.get("focusHistoryID") == 0), None), (a.get("app") or "").strip()
    if app:
        found = act.find_windows(app)
        if not found:
            raise Refused(f"no open window matches “{app}”")
        it = found[0]
    who = lambda c: f"{c.get('class', '')} {c.get('initialTitle', '')} {c.get('title', '')}"
    if it and (app or a.get("window")) and pictures.VAULTS.search(who(it)):
        raise Refused("that is a password manager, and EVE does not look at those")
    if not asked_to_look(it if app else None) or b.C.fetched:
        if not ask("read", "Let EVE look at your screen?", app or "the whole screen", "Yes, let her look"):
            raise Refused("the user said no")
    if (app or a.get("window")) and it:
        # The window itself, so nothing beside or over it can be in the
        # picture. It used to be raised first, which took him there.
        import winshot
        try:
            return tools_files.picture(act.window_png(it), act.label(it), True)
        except winshot.NoShot as e:
            raise Refused(f"the screenshot failed: {e}")
    turned = mon.get("transform", 0) % 2
    w, h = (mon["height"], mon["width"]) if turned else (mon["width"], mon["height"])
    area = (mon["x"], mon["y"], round(w / mon["scale"]), round(h / mon["scale"]))
    if it:
        clients = [dict(c, focusHistoryID=0 if c.get("address") == it.get("address") else 9) for c in clients]
    # The clients were listed before the picture, so a window that has just
    # moved could be where it was not: list again after, and cover both.
    png = subprocess.run(["grim", "-l", "1", "-g", f"{area[0]},{area[1]} {area[2]}x{area[3]}", "-"], capture_output=True, timeout=10).stdout
    if not png:
        raise Refused("the screenshot failed")
    after = json.loads(act.sh(["hyprctl", "clients", "-j"]) or "[]")
    if it:
        after = [dict(c, focusHistoryID=0 if c.get("address") == it.get("address") else 9) for c in after]
    scale = int.from_bytes(png[16:20], "big") / area[2]
    r1, n1 = pictures.private_windows(clients, mons, area, scale)
    r2, n2 = pictures.private_windows(after, mons, area, scale)
    out = tools_files.picture(png, "the screen", True, black=r1 + [r for r in r2 if r not in r1])
    names = sorted(set(n1 + n2))
    return out + ([f"[blacked out: {', '.join(names)}]"] if names else [])


# ── anything else the shell can be told ─────────────────────────────────
# Her own card must not be hers to answer, and these have an action above that
# asks first or marks what it reads.
NOT_IPC = {"jarvis": None, "todo": {"remove"}, "notes": {"set", "read"}, "notifications": {"clear", "list"},
           "reminder": {"clear", "dismiss"}, "power": {"run", "schedule"}}


@tool("ipc", "Any call the user's Quickshell shell offers (`qs ipc call target function args…`). No target: lists every target and its "
      "functions.", {"target": S, "function": S, "args": {"type": "array", "items": S}})
def ipc(a):
    target, fn = (a.get("target") or "").strip(), (a.get("function") or "").strip()
    if not target:
        out, cur = [], ""
        for l in act.sh(["qs", "-p", b.QS, "ipc", "show"], timeout=8).splitlines():
            if l.startswith("target "):
                cur = l[7:].strip()
                out += [cur + ":"] if cur != "jarvis" else []
            elif cur != "jarvis" and l.strip():
                out[-1] += " " + l.strip().replace("function ", "").replace(": void", "")
        return "\n".join(out) or "The shell is not running."
    bad = NOT_IPC.get(target, set())
    if bad is None or fn in bad:
        raise Refused("not through ipc" + (f"; use the {'session' if target == 'power' else target} action" if bad else ""))
    if not re.fullmatch(r"[A-Za-z][\w-]*", target) or not re.fullmatch(r"[A-Za-z]\w*", fn):
        raise Refused("give a target and a function; with neither, this lists them")
    args = [str(x) for x in a.get("args") or []]
    return qs(target, fn, *(["--"] if any(x.startswith("-") for x in args) else []), *args) or "Done."
