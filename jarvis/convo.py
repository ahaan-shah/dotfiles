"""convo.py — one conversation: what it knows, what it may do (2026-12-22).

There is one of these per `chat.py serve`, and everything about the
conversation is in it or in its folder, $STATE/chats/<id>/ (0700, deleted with
the chat). It used to be spread over the bar, chat.py, a broker process, a
hook process and three marker files they left for each other.

    log.jsonl    every turn, as the MODEL saw it (tags, not values), whoever
                 the provider was. What the list, the history and a change of
                 provider read.
    vault.json   what the tags stand for (privacy.Vault)
    links, seen  for the check on what goes to the web (privacy.Outbound)
    local        something on this machine was read: the web still works, and
                 what goes out is looked at first
    sealed       something PRIVATE was read (papers, the notes pad, the
                 notifications): every search and address is shown to him
                 before it goes (broker.outbound)
    ok           files he attached or said yes to: they ask once
    web          he said yes to the web for this whole chat, whatever was read
"""
import json
import os
import re
import tempfile
import threading
import time
from array import array
from pathlib import Path

import privacy

HOME = Path.home()
STATE = Path(os.environ.get("XDG_STATE_HOME") or HOME / ".local/state") / "hyprahaan/eve"
CHATS = STATE / "chats"
OLD_TAINT = STATE / "taint"          # before 2026-12-22; its `read` was a flat seal
RUN = Path(os.environ.get("XDG_RUNTIME_DIR") or tempfile.gettempdir()) / "eve"
ASK_WAIT = 600                       # an unanswered card is a no after 10 minutes
ID = re.compile(r"[0-9a-f-]{36}")


def folder(sid):
    if not ID.fullmatch(sid):
        raise ValueError("bad session id")
    return CHATS / sid


def is_sealed(sid):
    return (folder(sid) / "sealed").exists() or (OLD_TAINT / sid / "read").exists()


def read_log(sid):
    out = []
    try:
        for line in (folder(sid) / "log.jsonl").read_text(encoding="utf-8").splitlines():
            try:
                out.append(json.loads(line))
            except ValueError:
                pass
    except OSError:
        pass
    return out


class Convo:
    def __init__(self, sid, emit, provider="claude", model="", models=()):
        self.sid, self.emit, self.provider, self.model, self.models = sid, emit, provider, model, list(models)
        self.dir = folder(sid)
        self.dir.mkdir(mode=0o700, parents=True, exist_ok=True)
        os.chmod(self.dir, 0o700)
        RUN.mkdir(mode=0o700, parents=True, exist_ok=True)
        # Cards are answered through here (`chat.py answer`): tmpfs, private.
        self.asks = Path(tempfile.mkdtemp(prefix="ask-", dir=RUN))
        self.vault = privacy.Vault(self.dir / "vault.json")
        self.out = privacy.Outbound(self.vault)
        self.said, self.fetched, self.edits, self.lock = "", False, set(), threading.Lock()
        self.reads, self.masked = set(), set()      # files given out this run; those with tags in them
        self.stopped = False
        self._load()

    # ── kept between runs ───────────────────────────────────────────────
    def _load(self):
        try:
            self.out.links.update((self.dir / "links").read_text().splitlines())
        except OSError:
            pass
        try:
            a = array("I")
            a.frombytes((self.dir / "seen").read_bytes())
            self.out.shingles.update(a)
        except (OSError, ValueError):
            pass
        for t in read_log(self.sid):
            self.out.said(t.get("q", ""))
            for u in t.get("links") or []:
                self.out.links.add(u)

    def _add(self, name, data):
        """Append to a file of this conversation. Raises: a read that cannot
        be recorded must not happen."""
        fd = os.open(self.dir / name, os.O_WRONLY | os.O_CREAT | os.O_APPEND, 0o600)
        with os.fdopen(fd, "ab") as f:
            f.write(data if isinstance(data, bytes) else data.encode())

    @property
    def local(self):
        return (self.dir / "local").exists()

    @property
    def sealed(self):
        return is_sealed(self.sid)

    @property
    def web_free(self):
        return (self.dir / "web").exists()

    def free_web(self):
        self._add("web", "yes\n")

    def saw_local(self, what, text=""):
        self._add("local", " ".join(str(what).split())[:200] + "\n")
        before = set(self.out.shingles)
        self.out.saw_local(text)
        new = self.out.shingles - before
        if new:
            self._add("seen", array("I", new).tobytes())

    def seal(self, what):
        self._add("sealed", " ".join(str(what).split())[:200] + "\n")

    def saw_web(self, text):
        before = set(self.out.links)
        self.out.saw_web(text)
        new = self.out.links - before
        if new:
            self._add("links", "".join(u + "\n" for u in new))

    def allowed(self, p):
        try:
            return str(p) in (self.dir / "ok").read_text().splitlines()
        except OSError:
            return False

    def allow(self, p):
        self._add("ok", str(p) + "\n")

    def log(self, **turn):
        self._add("log.jsonl", json.dumps(turn, ensure_ascii=False) + "\n")

    def new_turn(self, text, masked):
        self.said, self.fetched = text, False
        self.out.said(masked)

    # ── the card ────────────────────────────────────────────────────────
    def ask(self, kind, title, body, yes="Yes", always="", action="", **peek):
        """Put a card on the bar and wait. -> "yes" | "folder" (the third
        button) | "no". The card shows real values: it is his screen. The
        keyboard starts on Yes on every one (Ahaan, 2026-12-24: "put the
        default for requests on the yes instead of the no"); the bar ignores
        Enter for the card's first moment, JarvisState.enter()."""
        aid = f"b{time.time_ns()}"
        un = self.vault.unmask
        self.emit(ev="approve", dir=str(self.asks), id=aid, kind=kind, command=un(body), description=un(title), yes=yes,
                  action=action, always=always,
                  peek_image=peek.get("peek_image", ""), peek_text=un(peek.get("peek_text", "")))
        ans, end = self.asks / (aid + ".ans"), time.monotonic() + ASK_WAIT
        while time.monotonic() < end and not self.stopped and self.asks.is_dir():
            if ans.exists():
                a = ans.read_text().strip()
                return a if a == "yes" or (a == "folder" and always) else "no"
            time.sleep(0.1)
        return "no"

    def audit(self, tool, args, decision, outcome=""):
        """audit.jsonl, as the model saw it: a log of tags leaks nothing."""
        def m(v):
            return self.vault.mask(str(v))[0][:300]
        try:
            STATE.mkdir(mode=0o700, parents=True, exist_ok=True)
            fd = os.open(STATE / "audit.jsonl", os.O_WRONLY | os.O_CREAT | os.O_APPEND, 0o600)
            with os.fdopen(fd, "a") as f:
                f.write(json.dumps({"t": time.strftime("%Y-%m-%dT%H:%M:%S"), "session": self.sid, "provider": self.provider,
                                    "tool": tool, "args": {k: m(v) for k, v in (args or {}).items()},
                                    "decision": decision, "outcome": m(outcome)}, ensure_ascii=False) + "\n")
        except OSError:
            pass

    def close(self):
        import shutil
        self.stopped = True
        shutil.rmtree(self.asks, ignore_errors=True)
