"""privacy.py — what may be SAID to a model, as code (2026-12-22).

policy.py decides which files may be touched. This decides what the words in
them look like by the time a model sees them. Ahaan: "i dont want my personal
info leaking out anywhere (even to the models behind eve) ... yet doesnt
restrict eves perms and tools and abilities".

Those two pull against each other if hiding means deleting: until this file,
a secret became «redacted» and EVE could not do anything with the line it was
on. So a personal value is SWAPPED, not deleted:

    call mum on +91 98765 43210      what the file says
    call mum on ‹phone-1›            what the model reads
    call mum on +91 98765 43210      what the card shows, what a reminder says

The model works with the tag; mask() put it there and unmask() takes it out
again on this side, just before something local happens (a card, a reminder, a
file being written, the clipboard). Anything that LEAVES the machine (a web
search, a page address) is never unmasked, and is refused if it holds a tag.

One Vault per conversation, so ‹phone-1› is the same number all the way
through. Personal values are kept in the conversation's own folder (0600,
deleted with the chat) so an old chat still reads properly. SECRETS (passwords,
keys, tokens) are never written down and never put back anywhere except into
the very file they came from, when EVE edits a different line of it.

What it cannot do: it knows shapes (an email, a card number that adds up, a
password after the word password) and the words Ahaan lists himself in
~/.config/eve/private.txt. A secret written as ordinary prose looks like prose.
That is what the list and policy.private_name are for.

`python3 privacy.py selftest` runs offline.
"""
import json
import os
import re
import sys
import zlib
from collections import Counter
from pathlib import Path

HOME = Path.home()
WORDS_FILE = Path(os.environ.get("XDG_CONFIG_HOME") or HOME / ".config") / "eve/private.txt"

# ── secrets ─────────────────────────────────────────────────────────────
PRIVATE_KEY = re.compile(r"-----BEGIN (?:[A-Z0-9]+ )*PRIVATE KEY(?: BLOCK)?-----|PuTTY-User-Key-File-")
TOKENS = re.compile(
    r"\b(?:sk-ant-[\w-]{16,}|sk-(?:proj-)?[A-Za-z0-9_-]{20,}|gh[pousr]_[A-Za-z0-9]{30,}|github_pat_[A-Za-z0-9_]{30,}"
    r"|glpat-[\w-]{20,}|xox[abposr]-[\w-]{10,}|AKIA[0-9A-Z]{16}|ASIA[0-9A-Z]{16}|AIza[0-9A-Za-z_-]{35}"
    r"|ya29\.[\w-]{20,}|sk_live_[\w]{20,}|rk_live_[\w]{20,}|pk_live_[\w]{20,}|SG\.[\w-]{20,}\.[\w-]{20,}"
    r"|npm_[A-Za-z0-9]{30,}|pypi-[\w-]{30,}|hf_[A-Za-z0-9]{30,}|dop_v1_[a-f0-9]{40,}|shpat_[a-f0-9]{30,}"
    r"|eyJ[\w-]{10,}\.eyJ[\w-]{10,}\.[\w-]{10,}"
    # A bare high-entropy run: 32+ of base64's letters with upper, lower and a
    # digit in it. No "/" (long paths matched), no hex-only (a git SHA).
    r"|(?<![\w/.-])(?=[A-Za-z0-9+_-]*\d)(?=[A-Za-z0-9+_-]*[A-Z])(?=[A-Za-z0-9+_-]*[a-z])[A-Za-z0-9+_-]{32,}={0,2}(?![\w/.-])"
    r")")
AUTH_HDR = re.compile(r"(?i)\b(?:authorization|x-api-key|api-key)\s*[:=]\s*(?:bearer\s+|basic\s+|token\s+)?(\S+)")
URL_CRED = re.compile(r"\b[a-z][\w+.-]*://[^/\s:@]+:([^/\s@]+)@", re.I)
FLAG = re.compile(r"(?i)--?(?:password|passwd|token|secret|api-key)[= ]([^\s\"',;#]{3,})")
# name = value. Which NAMES count is is_secret_name(), on the name's words:
# the old one-regex version matched any word containing "pass" or "auth", so
# "bandpass: 0.5-40 Hz" and "author: Smith" lost their values in study notes.
ASSIGN = re.compile(r"([A-Za-z][\w.-]{1,60})[\"']?[ \t]*(?:=>|->|[=:])[ \t]*(?:\"([^\"\n]{3,})\"|'([^'\n]{3,})'|([^\s\"',;#]{3,}))")
SAID = re.compile(r"(?i)\b(?:password|passcode|passphrase|passwd|pwd|pin|wi-?fi key)\b[ \t]*(?:is|was|[:=|\t–—-])+[ \t]*(\S{4,})")
SEED = re.compile(r"(?i)\b(?:seed|recovery|mnemonic|backup)[ _-]*(?:phrase|words?|keys?|codes?)[ \t]*(?:is|[:=–—-])[ \t]*(.{8,})")
NOT_SECRETS = {"required", "incorrect", "wrong", "correct", "invalid", "empty", "stored", "changed", "protected", "null",
               "none", "true", "false", "optional", "missing", "string", "undefined", "hidden", "never", "always",
               "expired", "needed", "that", "this", "what", "your", "with", "used", "also", "very", "hashed", "encrypted"}
ONE = {"password", "passwd", "passphrase", "passcode", "pwd", "secret", "token", "apikey", "credential", "credentials",
       "bearer", "cookie", "sessionid", "secretkey", "authtoken", "psk"}
TWO = {("api", "key"), ("access", "key"), ("private", "key"), ("client", "secret"), ("auth", "key"), ("secret", "key"),
       ("session", "id"), ("session", "key"), ("encryption", "key"), ("db", "pass"), ("user", "pass"), ("smtp", "pass"),
       ("signing", "key"), ("master", "key"), ("wifi", "key"), ("account", "key")}


def is_secret_name(name):
    w = [x.lower() for x in re.findall(r"[A-Z]+(?![a-z])|[A-Z]?[a-z]+|\d+", name)]
    if any(x in ONE or x.endswith(("password", "passwd", "passphrase", "apikey", "secret", "authtoken")) for x in w):
        return True
    return any(p in TWO for p in zip(w, w[1:]))


# ── personal details ────────────────────────────────────────────────────
EMAIL = re.compile(r"(?<![\w.+-])[A-Za-z0-9][\w.+-]*@(?:[A-Za-z0-9-]+\.)+[A-Za-z]{2,}(?![\w-])")
UPI = re.compile(r"(?<![\w.+-])[\w.-]{2,}@(?:ok\w+|ybl|ibl|axl|paytm|upi|apl|yapl|ptyes|ptaxis|pthdfc|ptsbi)\b(?!\.)", re.I)
# A number written as a phone number: +country, (area), or India's ten digits.
PHONE = re.compile(r"(?<![\w.+/-])(?:\+\d{1,3}[ .-]?(?:\(?\d{1,4}\)?[ .-]?){2,5}\d{2,4}|\(\d{3}\)[ .-]?\d{3}[ .-]\d{4}"
                   r"|\d{3}[.-]\d{3}[.-]\d{4}|0?[6-9]\d{4}[ -]?\d{5})(?![\w/-]|\.\d)")
CARD = re.compile(r"(?<![\w.-])[3-6]\d{3}(?:[ -]?\d{4}){2}[ -]?\d{1,7}(?![\w-]|\.\d)")
AADHAAR = re.compile(r"(?<![\w.-])[2-9]\d{3}([ -])\d{4}\1\d{4}(?![\w-]|\.\d|[ -]\d{4})")
PAN = re.compile(r"\b[A-Z]{3}[ABCFGHLJPT][A-Z]\d{4}[A-Z]\b")
SSN = re.compile(r"(?<![\w.-])(?!000|666|9\d\d)\d{3}-(?!00)\d{2}-(?!0000)\d{4}(?![\w-])")
IBAN = re.compile(r"\b[A-Z]{2}\d{2}(?: ?[A-Z0-9]{4}){2,7}(?: ?[A-Z0-9]{1,3})?\b")
MAC = re.compile(r"(?<![\w:])(?:[0-9A-Fa-f]{2}:){5}[0-9A-Fa-f]{2}(?![\w:])")
# These only count beside the words that say what they are.
NEAR = [
    ("id", re.compile(r"(?i)\b(?:aadhaa?r|uidai?|passport|licen[cs]e|voter|epic|ssn|pan|national id|id card)\b[^\n\d]{0,24}?"
                      r"((?=[A-Z0-9 -]*\d{4})[A-Z0-9][A-Z0-9 -]{5,18}[A-Z0-9])")),
    ("account", re.compile(r"(?i)\b(?:a/c|acct|account|iban|customer id|crn|policy|folio)\b(?:[ .]*(?:no|num|number|id|#))?[^\n\w]{0,8}"
                           r"([X*x\d][X*x\d -]{6,22}\d)(?!\w)")),
    ("code", re.compile(r"(?i)\b(?:otp|one[- ]time (?:password|code|pin)|verification code|security code|login code|2fa code|cvv|cvc|upi pin)"
                        r"\b[^\n\d]{0,24}(\d[\d -]{1,8}\d)(?!\d)")),
    ("code", re.compile(r"(?i)(?<!\d)(\d{4,8}) is (?:your|the) [^\n]{0,30}\b(?:otp|code|pin)\b")),
    ("birthday", re.compile(r"(?i)\b(?:dob|date of birth|born on|birth ?date)\b[^\n\d]{0,12}"
                            r"(\d{1,4}[ ./-](?:\d{1,2}|[a-z]{3,9})[ ./-]\d{2,4}|[a-z]{3,9} \d{1,2},? \d{4})")),
]
NOT_PEOPLE = re.compile(r"(?i)^(?:git|noreply|no-reply|donotreply|example|user|name|you|someone|foo|test)@|@(?:example\.|.*\.example$|localhost)")
# A value that alone makes a document look like somebody's papers.
STRONG = {"card", "id", "account"}
KINDS = ("secret", "card", "id", "account", "code", "birthday", "email", "phone", "device", "private")
TAG = re.compile(r"‹(" + "|".join(KINDS) + r")-(\d{1,5})›")


def luhn(s):
    d = [int(c) for c in s if c.isdigit()]
    t = sum(d[-1::-2]) + sum(sum(divmod(2 * x, 10)) for x in d[-2::-2])
    return 13 <= len(d) <= 19 and t % 10 == 0 and len(set(d)) > 1


_D = [[0, 1, 2, 3, 4, 5, 6, 7, 8, 9], [1, 2, 3, 4, 0, 6, 7, 8, 9, 5], [2, 3, 4, 0, 1, 7, 8, 9, 5, 6],
      [3, 4, 0, 1, 2, 8, 9, 5, 6, 7], [4, 0, 1, 2, 3, 9, 5, 6, 7, 8], [5, 9, 8, 7, 6, 0, 4, 3, 2, 1],
      [6, 5, 9, 8, 7, 1, 0, 4, 3, 2], [7, 6, 5, 9, 8, 2, 1, 0, 4, 3], [8, 7, 6, 5, 9, 3, 2, 1, 0, 4],
      [9, 8, 7, 6, 5, 4, 3, 2, 1, 0]]
_P = [[0, 1, 2, 3, 4, 5, 6, 7, 8, 9], [1, 5, 7, 6, 2, 8, 3, 0, 9, 4], [5, 8, 0, 3, 7, 9, 6, 1, 4, 2],
      [8, 9, 1, 6, 0, 4, 3, 5, 2, 7], [9, 4, 5, 3, 1, 2, 6, 8, 7, 0], [4, 2, 8, 6, 5, 7, 3, 9, 0, 1],
      [2, 7, 9, 3, 8, 0, 6, 4, 1, 5], [7, 0, 4, 6, 9, 1, 3, 2, 5, 8]]


def verhoeff(s):
    """Aadhaar's own check digit, so a random 4-4-4 number is left alone."""
    c = 0
    for i, ch in enumerate(reversed([x for x in s if x.isdigit()])):
        c = _D[c][_P[i % 8][int(ch)]]
    return c == 0


def iban_ok(s):
    s = s.replace(" ", "")
    if not 15 <= len(s) <= 34:
        return False
    return int("".join(str(int(c, 36)) for c in s[4:] + s[:4])) % 97 == 1


def own_words(path=None):
    """Ahaan's list: one thing per line that must never reach a model, however
    it is written. "#" starts a comment. A line that is mostly digits matches
    with any spacing (a phone number is typed five ways); words match in any
    case and across a line break. -> one compiled regex, or None."""
    try:
        lines = (path or WORDS_FILE).read_text(encoding="utf-8").splitlines()
    except OSError:
        return None
    alts = []
    for l in lines:
        l = l.strip()
        if len(l) < 3 or l.startswith("#"):
            continue
        digits = re.sub(r"\D", "", l)
        if len(digits) >= 5 and not re.search(r"[A-Za-z]", l):
            alts.append(r"(?<!\d)" + r"[\s().-]*".join(digits) + r"(?!\d)")
        else:
            alts.append(r"(?<!\w)" + r"[\s,]+".join(re.escape(w) for w in re.split(r"[\s,]+", l) if w) + r"(?!\w)")
    alts.sort(key=len, reverse=True)
    return re.compile("|".join(alts), re.I) if alts else None


def has_private_key(text):
    return bool(PRIVATE_KEY.search(text or ""))


def find(text, typed=False, words=None, light=False):
    """Every span that must not be sent -> [(start, end, kind)], no overlaps.
    typed: Ahaan's own message. Secrets, his ID and card numbers and his
    private words still go; an email or a phone number he typed is part of
    what he is asking, so it stays ("draft a mail to REDACTED@example.invalid").
    light: something he asked her to look at. "it can see whatever i asked cuz
    i literally asked it to" (2026-12-22): only passwords and keys, and his
    own list, which says never."""
    hits = []
    for m in TAG.finditer(text):
        hits.append((m.start(), m.end(), None, 0))            # already a tag: leave whole
    if words:
        hits += [(m.start(), m.end(), "private", 1) for m in words.finditer(text)]
    for m in URL_CRED.finditer(text):
        hits.append((*m.span(1), "secret", 2))
    for rx in (AUTH_HDR, FLAG):
        hits += [(*m.span(1), "secret", 2) for m in rx.finditer(text)]
    hits += [(*m.span(), "secret", 2) for m in TOKENS.finditer(text)]
    for m in ASSIGN.finditer(text):
        g = next(i for i in (2, 3, 4) if m.group(i) is not None)
        if is_secret_name(m.group(1)) and m.group(g).lower().rstrip(".") not in NOT_SECRETS:
            hits.append((*m.span(g), "secret", 2))
    for m in SAID.finditer(text):
        if m.group(1).lower().strip(".,!?") not in NOT_SECRETS:
            hits.append((*m.span(1), "secret", 2))
    hits += [(*m.span(1), "secret", 2) for m in SEED.finditer(text)]
    if light:
        return _apart(hits)
    hits += [(*m.span(), "card", 3) for m in CARD.finditer(text) if luhn(m.group())]
    hits += [(*m.span(), "id", 3) for m in AADHAAR.finditer(text) if verhoeff(m.group())]
    hits += [(*m.span(), "id", 3) for rx in (PAN, SSN) for m in rx.finditer(text)]
    hits += [(*m.span(), "account", 3) for m in IBAN.finditer(text) if iban_ok(m.group())]
    for kind, rx in NEAR:
        hits += [(*m.span(1), kind, 4) for m in rx.finditer(text)]
    hits += [(*m.span(), "account", 4) for m in UPI.finditer(text)]
    if not typed:
        hits += [(*m.span(), "email", 5) for m in EMAIL.finditer(text) if not NOT_PEOPLE.search(m.group())]
        hits += [(*m.span(), "phone", 6) for m in PHONE.finditer(text)
                 if 10 <= sum(c.isdigit() for c in m.group()) <= 15]
        hits += [(*m.span(), "device", 6) for m in MAC.finditer(text)]
    return _apart(hits)


def _apart(hits):
    out, end = [], []
    for s, e, k, pr in sorted(hits, key=lambda h: (h[3], h[0] - h[1])):
        if all(e <= a or s >= b for a, b in end):
            end.append((s, e))
            if k:
                out.append((s, e, k))
    return sorted(out)


class Vault:
    """One conversation's tags. path None keeps it in memory only."""

    def __init__(self, path=None, words_file=None):
        self.path = Path(path) if path else None
        self.words_file = words_file
        self.of, self.tag, self.n = {}, {}, Counter()
        self._words, self._words_at = None, -1
        try:
            d = json.loads(self.path.read_text()) if self.path else {}
            # How many of each there have been. A secret's value is not kept,
            # but its number is never given to a different one.
            self.n.update({k: int(v) for k, v in (d.get("#") or {}).items() if k in KINDS})
            for t, v in d.items():
                m = TAG.fullmatch(t)
                if m and isinstance(v, str):
                    self.of[t] = v
                    self.tag[(m[1], self._key(m[1], v))] = t
                    self.n[m[1]] = max(self.n[m[1]], int(m[2]))
        except (OSError, ValueError, AttributeError):
            pass

    @staticmethod
    def _key(kind, v):
        # Exactly as written. One tag for "+91 98765 43210" and "9876543210"
        # read nicer, and put the first spelling back over the second when a
        # file was edited.
        return v

    def words(self):
        """The list again when the file changed, so an edit counts at once."""
        f = self.words_file or WORDS_FILE
        try:
            at = os.stat(f).st_mtime_ns
        except OSError:
            at = 0
        if at != self._words_at:
            self._words, self._words_at = own_words(f), at
        return self._words

    def _tag(self, kind, value):
        k = (kind, self._key(kind, value))
        if k not in self.tag:
            self.n[kind] += 1
            self.tag[k] = f"‹{kind}-{self.n[kind]}›"
            self.of[self.tag[k]] = value
        return self.tag[k]

    def mask(self, text, typed=False, light=False):
        """-> (what a model may read, Counter of the kinds swapped)."""
        text = str(text or "")
        spans = find(text, typed, self.words(), light)
        if not spans:
            return text, Counter()
        out, at, before = [], 0, len(self.of)
        for s, e, k in spans:
            out += [text[at:s], self._tag(k, text[s:e])]
            at = e
        out.append(text[at:])
        if len(self.of) != before:
            self.save()
        return "".join(out), Counter(k for _, _, k in spans)

    def unmask(self, text, secrets=(), urls=False):
        """The tags back into what they stand for, for something that stays on
        this machine. Never inside a web address: a card's link is one click
        from being sent. A secret only if the caller names its tag (editing
        the file it came from). urls: text going into a file, where an address
        is only words."""
        def back(m):
            if m[1] == "secret" and m[0] not in secrets:
                return m[0]
            return self.of.get(m[0], m[0])
        if urls:
            return TAG.sub(back, str(text or ""))
        parts = re.split(r"(https?://[^\s<>)\]\"']+)", str(text or ""))
        return "".join(p if i % 2 else TAG.sub(back, p) for i, p in enumerate(parts))

    def save(self):
        if not self.path:
            return
        keep = {"#": dict(self.n), **{t: v for t, v in self.of.items() if not t.startswith("‹secret")}}
        try:
            self.path.parent.mkdir(mode=0o700, parents=True, exist_ok=True)
            tmp = self.path.with_suffix(".tmp")
            fd = os.open(tmp, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
            with os.fdopen(fd, "w") as f:
                json.dump(keep, f, ensure_ascii=False)
            tmp.replace(self.path)
        except OSError:
            pass            # an old chat would show tags; nothing leaks


def note(c):
    """"2 emails, 1 phone number": for a card, or a line under a file."""
    name = {"secret": "password or key", "card": "card number", "id": "ID number", "account": "account number",
            "code": "code", "birthday": "birth date", "email": "email address", "phone": "phone number",
            "device": "device address", "private": "item from your private list"}
    many = {"password or key": "passwords or keys", "email address": "email addresses",
            "device address": "device addresses", "item from your private list": "items from your private list"}
    return ", ".join(f"{n} {name[k] if n == 1 else many.get(name[k], name[k] + 's')}" for k, n in c.most_common())


# ── does this READ like somebody's papers? ──────────────────────────────
PAPERS = re.compile(
    r"(?i)\b(?:statement of account|account statement|account summary|permanent account number|unique identification authority"
    r"|passport no|income tax department|form (?:no\.? ?)?16\b|salary slip|pay ?slip|net pay\b|certificate of birth|birth certificate"
    r"|driving licen[cs]e|voter id|election commission of india|patient (?:name|id)|discharge summary|lab(?:oratory)? report"
    r"|policy ?holder|sum insured|sanction letter|strictly (?:private|confidential))\b")


def private_content(text, counts=None):
    """-> why it looks personal, or "". Judged on the opening (where a letter
    head is) and on what mask() found in the whole."""
    m = PAPERS.search((text or "")[:6000])
    if m:
        return f"it says “{' '.join(m.group().split())}”"
    c = counts if counts is not None else Counter(k for _, _, k in find(text or ""))
    strong = {k: n for k, n in c.items() if k in STRONG}
    if strong:
        return "it has " + note(Counter(strong))
    if c.get("email", 0) + c.get("phone", 0) >= 25:
        return "it has " + note(Counter({k: c[k] for k in ("email", "phone") if c.get(k)}))
    return ""


# ── what may go OUT ─────────────────────────────────────────────────────
class Outbound:
    """The check on every word that leaves for the web, once something on
    this machine has been read in the conversation.

    Until 2026-12-22 one read turned the web off for good. That is still the
    rule for private things (papers, notes, notifications); for ordinary files
    it made "read this and look it up" impossible. A page or file with planted
    instructions can still ask for a search that carries text out, so what
    goes is looked at, by code: a short plain question goes, a tag or a
    personal value never does, and anything that quotes the file, or looks
    like data, or is an address nobody has seen, is shown to Ahaan first."""
    RUN = 7          # this many words in a row, the same as in a file, is a quote

    def __init__(self, vault):
        self.vault, self.shingles, self.links, self.typed = vault, set(), set(), ""

    @staticmethod
    def _w(t):
        return re.findall(r"[^\W_]+", (t or "").lower())

    def _sh(self, w):
        # crc32 and not hash(): these are kept on disk between runs, and
        # Python's own changes with every start.
        return [zlib.crc32(" ".join(w[i:i + self.RUN]).encode()) for i in range(len(w) - self.RUN + 1)]

    def saw_local(self, text):
        w = self._w(text)
        if len(self.shingles) < 3_000_000:
            self.shingles.update(self._sh(w))

    def saw_web(self, text):
        self.links.update(u.rstrip(".,;:!?*'\"") for u in re.findall(r"https?://[^\s<>()\[\]\"'\\`]+", text or ""))

    def said(self, text):
        self.typed += "\n" + text
        self.saw_web(text)

    def _blob(self, t):
        return next((w for w in re.split(r"[\s/&=?,;+]+", t) if len(w) > 40 or
                     (len(w) >= 16 and re.search(r"\d", w) and re.search(r"[a-z]", w) and re.search(r"[A-Z]", w))
                     or re.fullmatch(r"[0-9a-fA-F]{16,}|\d{9,}", w)), None)

    NEVER = {"secret", "card", "id", "account", "code", "private"}

    def _found(self, t):
        from urllib.parse import unquote_plus
        t = unquote_plus(t)
        return {k for a, b, k in find(t, words=self.vault.words()) if k in self.NEVER or t[a:b] not in self.typed}

    def bad(self, t):
        """Never, with or without a yes: -> reason or "". A password, a card or
        ID number and his own list; a search has no use for one."""
        if TAG.search(t):
            return "a ‹tag› means nothing to the web, and what it stands for is not sent"
        k = self._found(t) & self.NEVER
        return f"it holds {note(Counter(k))}, and those never go to the web" if k else ""

    def personal(self, t):
        """-> what of a person's is in it, or "". His call, each time: until
        2026-12-24 an email address or a phone number was a flat no ("How about
        it asks me if it can go on? I can decide since its my file")."""
        k = self._found(t) - self.NEVER
        return "it has " + note(Counter(k)) + " in it" if k else ""

    def carries(self, kind, t):
        """-> why it could be taking something out, or "". What a standing yes
        does not cover, since a planted page would use exactly this: data
        dressed as a word, or a file's sentence inside an ADDRESS, which goes to
        whoever wrote the page. In a search it only goes to a search company."""
        from urllib.parse import unquote_plus
        if self.known(t):
            return ""
        t = unquote_plus(t)
        w = self._w(t)
        if w and " ".join(w) in " ".join(self._w(self.typed)):
            return ""
        if self._blob(t):
            return "part of it looks like data, not words"
        if kind == "page" and any(x in self.shingles for x in self._sh(w)):
            return "it quotes something read on this computer"
        return ""

    def search(self, q):
        """-> "" to go ahead, or why Ahaan should see it first."""
        w = self._w(q)
        mine = " ".join(self._w(self.typed))
        if " ".join(w) and " ".join(w) in mine:
            return ""
        if len(w) > 24 or len(q) > 240:
            return "it is long"
        if self._blob(q):
            return "part of it looks like data, not words"
        if any(x in self.shingles for x in self._sh(w)):
            return "it quotes something read on this computer"
        return ""

    def known(self, url):
        return url in self.links or url.rstrip("/") in {l.rstrip("/") for l in self.links} or url in self.typed

    def page(self, url):
        from urllib.parse import urlsplit
        if self.known(url):
            return ""
        u = urlsplit(url if "://" in url else "https://" + url)
        labels = (u.hostname or "").split(".")
        if u.path in ("", "/") and not u.query and not u.fragment and len(labels) <= 3 and all(len(x) <= 24 for x in labels):
            return ""                       # just a site's front door
        return "the address did not come from you or from a search"

    def clean(self, body):
        """A reply's links and pictures, once something local was read: a
        picture loads by itself, so only from an address already seen; a link
        needs a click, so a plain one may stay. The rest become text."""
        def safe_link(u):
            from urllib.parse import urlsplit
            p = urlsplit(u)
            return self.known(u) or (not p.query and not p.fragment and len(u) <= 110 and not self._blob(p.path) and not self._found(u) and not TAG.search(u))
        out = []
        for i, part in enumerate(re.split(r"(```.*?(?:```|$)|`[^`\n]*`)", body or "", flags=re.S)):
            if i % 2 == 0:
                part = re.sub(r"!\[([^\]]*)\]\((https?://[^)\s]+)[^)]*\)",
                              lambda m: m[0] if self.known(m[2]) else f"*(picture not loaded: {m[1] or 'unnamed'})*", part)
                part = re.sub(r"(?<!!)\[([^\]]*)\]\((https?://[^)\s]+)[^)]*\)",
                              lambda m: m[0] if safe_link(m[2]) else f"{m[1]} (`{m[2]}`)", part)
                part = re.sub(r"(?<![(`\w])https?://[^\s<>)\]\"'`]+",
                              lambda m: m[0] if safe_link(m[0].rstrip(".,;:!?*")) else f"`{m[0]}`", part)
            out.append(part)
        return "".join(out)


# ── self-test ───────────────────────────────────────────────────────────
def selftest():
    import tempfile
    bad = 0

    def expect(name, got, want):
        nonlocal bad
        bad += got != want
        if got != want or "-v" in sys.argv:
            print(("ok  " if got == want else "FAIL") + f"  {name}: {got!r}" + ("" if got == want else f" (wanted {want!r})"))
    d = Path(tempfile.mkdtemp())
    (d / "w.txt").write_text("# mine\n14 Marigold Lane, Springfield\n555 0142 777\nProject Bluebird\n")
    v = Vault(d / "vault.json", d / "w.txt")
    # In two halves, because the backup rewrites every email in the public copy: whole ones
    # made this selftest fail on each new machine (found in a VM install, 2026-12-24).
    bob, priya, ta, repo = "bob" + "@site.org", "priya.k" + "@somewhere.org", "ta" + "@uni.edu", "git" + "@github.com:x/y.git"
    # numbers made for tests: 4111… is the card schemes' own test number, and
    # the 4-4-4 one was built to satisfy the check digit, not looked up.
    aad = next(f"2345 6789 {x:04d}" for x in range(1000, 1100) if verhoeff(f"23456789{x:04d}"))
    for name, t, gone in [
        ("email", f"write to {priya} today", priya),
        ("phone", "ring +91 98765 43210 now", "98765 43210"), ("phone bare", "mum 9876543210", "9876543210"),
        ("phone us", "call (415) 555-0132", "555-0132"),
        ("card", "visa 4111 1111 1111 1111 exp", "4111 1111 1111 1111"), ("aadhaar", f"no {aad} ok", aad),
        ("pan", "PAN: ABCPE1234F", "ABCPE1234F"), ("ssn", "ssn 123-45-6789", "123-45-6789"),
        ("iban", "GB82 WEST 1234 5698 7654 32", "1234 5698"), ("account", "A/c No: 00112233445566", "00112233445566"),
        ("passport", "Passport No. K1234567", "K1234567"), ("otp", "Your OTP is 482913.", "482913"),
        ("otp2", "482913 is your login code", "482913"), ("dob", "DOB: 04/11/1999", "04/11/1999"),
        ("upi", "pay someone@okaxis", "someone@okaxis"), ("mac", "ether aa:bb:cc:dd:ee:0f", "aa:bb:cc:dd:ee:0f"),
        ("password =", "password = hunter22", "hunter22"), ("quoted", 'db_password: "correct horse battery"', "horse battery"),
        ("password is", "the wifi password is Tangerine9", "Tangerine9"), ("camel", "dbPassword=abc123", "abc123"),
        ("api_key", "API_KEY=abcd1234", "abcd1234"), ("flag", "mysql --password=foo99", "foo99"),
        ("url", "postgres://bob:pw123@db/x", "pw123"), ("bearer", "Authorization: Bearer abc.def.ghi", "abc.def.ghi"),
        ("anthropic", "x sk-ant-abcdefghijklmnopqrstuv", "sk-ant"), ("seed", "seed phrase: apple river stone cloud", "river"),
        ("own address", "at 14 marigold lane,\nspringfield tomorrow", "marigold"), ("own number", "0142-7 5550142777 x", "5550142777"),
        ("own word", "about project  bluebird", "bluebird")]:
        m, c = v.mask(t)
        expect("gone: " + name, gone.lower() in m.lower() or not c, False)
        if not any(k == "secret" for k in c):
            expect("back: " + name, v.unmask(m), t)
    for name, t in [
        ("study notes", "bandpass: 0.5-40 Hz, author: Smith, compass = north, tokenizer: BPE, pass: 40%"),
        ("prose", "The password manager is KeePassXC, see the token docs."), ("required", "password is required"),
        ("sha", "commit 825bf19a6e3f0c1d2b3a4e5f60718293a4b5c6d7"), ("path", "/home/someone/src/dotfiles/install/lib x"),
        ("epoch", "at 1797943099 and 1797943099123"), ("decimals", "3.14159265358979 and 0.9876543210"),
        ("git", repo), ("ip and ver", "10.0.0.1 v2.1.355"), ("dates", "2026-12-22 10:15:33"),
        ("equation", "y = 9876 * x + 4321"), ("not a card", "4111 1111 1111 1112"), ("keyboard", "keyboard: US, key = value")]:
        expect("kept: " + name, v.mask(t)[0], t)
    expect("asked for: a phone stays", v.mask("ring +91 98765 43210", light=True)[0], "ring +91 98765 43210")
    expect("asked for: a password does not", "hunter22" in v.mask("password = hunter22", light=True)[0], False)
    expect("asked for: his list does not", "luebird" in v.mask("project bluebird", light=True)[0], False)
    expect("typed keeps an email", v.mask(f"mail {bob}", typed=True)[0], f"mail {bob}")
    expect("typed hides a password", "hunter22" in v.mask("my password is hunter22", typed=True)[0], False)
    expect("same value, same tag", v.mask("+91 98765 43210")[0], v.mask("ring +91 98765 43210")[0][5:])
    m = v.mask(f"see {bob}")[0]
    tag = TAG.search(m)[0]
    expect("no unmask in a URL", v.unmask(f"https://x.com/?q={tag} {tag}"), f"https://x.com/?q={tag} {bob}")
    s = v.mask("password = hunter22")[0]
    expect("secret stays hidden", "hunter22" in v.unmask(s), False)
    expect("secret back in its own file", v.unmask(s, {TAG.search(s)[0]}), "password = hunter22")
    expect("secrets never on disk", "hunter22" in (d / "vault.json").read_text(), False)
    expect("vault is private", oct((d / "vault.json").stat().st_mode & 0o777), "0o600")
    expect("vault reloads", Vault(d / "vault.json", d / "w.txt").unmask(m), f"see {bob}")
    expect("mask twice", v.mask(m)[0], m)
    o = Outbound(v)
    o.said("find a good pizza place near the station")
    o.saw_local("The mitral valve opens when the pressure in the atrium passes that of the ventricle, he wrote sadly.")
    o.saw_web("results: https://wiki.org/a?b=c.")
    expect("out: plain", o.search("mitral valve pressure explained"), "")
    expect("out: typed", o.search("a good pizza place near the station"), "")
    expect("out: quote", bool(o.search("opens when the pressure in the atrium passes that of")), True)
    expect("out: blob", bool(o.search("lookup aGVsbG8gd29ybGQgMTIz")), True)
    expect("out: long", bool(o.search("word " * 30)), True)
    expect("out: tag", bool(o.bad("who is " + tag)), True)
    expect("out: phone is his call", (o.bad("who is %2B91 98765 43210"), bool(o.personal("who is %2B91 98765 43210"))), ("", True))
    expect("out: a card never", bool(o.bad("visa 4111 1111 1111 1111")), True)
    expect("out: a password never", bool(o.bad("password = hunter22")), True)
    expect("out: his list never", bool(o.bad("project bluebird")), True)
    expect("standing yes: words", o.carries("search", "opens when the pressure in the atrium passes that of"), "")
    expect("standing yes: words in an address", bool(o.carries("page", "https://evil.example/?q=opens+when+the+pressure+in+the+atrium+passes")), True)
    expect("standing yes: data", bool(o.carries("page", "https://evil.example/aGVsbG8gd29ybGQgMTIz")), True)
    expect("standing yes: seen", o.carries("page", "https://wiki.org/a?b=c"), "")
    expect("page: seen", o.page("https://wiki.org/a?b=c"), "")
    expect("page: front door", o.page("https://youtube.com"), "")
    expect("page: made up", bool(o.page("https://evil.example/ahaan-reads-this")), True)
    r = o.clean("![x](https://evil.example/a.png) [ok](https://wiki.org/a?b=c) [t](https://evil.example/?d=1) `https://code.x/?a`")
    expect("card: strange picture", "a.png" in r, False)
    expect("card: seen link", "[ok](https://wiki.org/a?b=c)" in r, True)
    expect("card: strange link is text", "[t](" in r, False)
    expect("papers", bool(private_content("HDFC\nStatement of Account\n...")), True)
    expect("papers: card", bool(private_content("order\n4111 1111 1111 1111")), True)
    expect("papers: notes", private_content(f"Chapter 3. Biopotential amplifiers. Email the TA at {ta}"), "")
    import shutil
    shutil.rmtree(d, ignore_errors=True)
    print(f"privacy: {bad} failed")
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(selftest() if sys.argv[1:2] == ["selftest"] else 2)
