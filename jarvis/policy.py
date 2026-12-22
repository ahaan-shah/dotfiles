"""policy.py — which files and commands EVE may touch, as code (2026-10-26,
rules redrawn 2026-12-22).

Every rule broker.py enforces about WHERE lives here, with no I/O beyond stat
and a file's first bytes, so the whole set can be exercised offline
(`python3 policy.py selftest`). What the words in a file look like when they
reach a model is privacy.py's half. The model's prompt describes these rules;
this file is what makes them true.

A read has three answers now (verdict()), and Ahaan is asked for only one:

  secret    keys, vaults, .env, password stores, browser profiles, anything
            encrypted. Never, no card, no yes that could be the wrong one.
  private   it is named, filed or worded like somebody's papers (a passport,
            a bank statement, a payslip): a card, starting on No.
  ok        everything else. No card: "If i tell her to read a pdf or do
            something, no need to permission ask unless she is unsure of the
            file". Personal details in it are swapped for tags either way.

Before this every file outside ~/EVE had a card, and a card for a lecture PDF
is how a yes stops being read.

Writes: ~/EVE is free. Anywhere else, any file that is not secret, shown as a
diff on a card that starts on No. That includes ~/.config and the usual shell
dotfiles ("make it that it can edit files i allow it to"); until this date
hidden files and scripts were refused outright. Two things stay refused even
with a yes: EVE's own rules, and his list of things to hide.
"""
import os
import re
import stat
import subprocess
import sys
from pathlib import Path

import privacy

HOME = Path.home()
PROJECTS = HOME / "projects"
# EVE's own folder: Claude's working directory, and where reads and writes
# need no yes. Relative paths are taken from here.
EVE_HOME = HOME / "EVE"

# ── never read, whatever the answer ─────────────────────────────────────
# Places whose contents are credentials or keys. Matched on the RESOLVED
# path and on the path as given, so a symlink in ~/projects pointing at
# ~/.ssh is still ~/.ssh.
SECRET_DIRS = [
    ".ssh", ".gnupg", ".password-store", ".local/share/keyrings", ".pki",
    ".aws", ".azure", ".kube", ".docker", ".config/gcloud", ".config/gh",
    ".config/rclone", ".config/op", ".config/Bitwarden", ".local/share/Cryptomator",
    ".mozilla", ".zen", ".librewolf", ".config/chromium", ".config/google-chrome",
    ".config/BraveSoftware", ".config/vivaldi", ".config/Signal", ".config/discord",
    ".claude", ".claude-avi", ".codex", ".var/app", ".kaggle", ".local/share/zapfast", ".local/share/evolution", ".local/share/fprint", ".cert",
    # 2026-11-03: more app state that holds sessions or keys.
    ".config/keepassxc", ".config/1Password", ".config/Proton", ".config/protonvpn",
    ".config/Slack", ".config/Element", ".config/teams-for-linux", ".config/spotify",
    ".config/obsidian", ".config/Code/User/globalStorage", ".config/VSCodium/User/globalStorage",
    ".config/github-copilot", ".config/hub", ".config/netlify", ".config/vercel", ".config/heroku",
    ".config/doctl", ".config/stripe", ".config/syncthing", ".config/wireguard", ".config/NetworkManager",
    ".config/evolution", ".config/goa-1.0", ".config/kdewallet", ".thunderbird", ".local/share/TelegramDesktop",
    ".local/share/password-store", ".local/share/kwalletd", ".terraform.d", ".vault-token", ".cargo/credentials",
    ".cargo/credentials.toml", ".config/hypr/secrets", ".config/scripts/secrets",
    # 2026-12-22: the other providers' logins, EVE's own state and data (the
    # tags' real values are in there), and his list of things to hide.
    ".gemini", ".antigravity", ".config/opencode", ".local/share/opencode", ".config/eve",
    ".local/state/hyprahaan/eve", ".local/share/hyprahaan/eve",
]
SECRET_FILES = {
    ".netrc", ".git-credentials", ".pgpass", ".my.cnf", ".npmrc", ".pypirc",
    ".claude.json", ".Xauthority", ".ICEauthority", ".bash_history", ".zsh_history",
    ".python_history", ".lesshst", ".viminfo",
    ".vault-token", ".s3cfg", ".boto", ".dockercfg", ".htpasswd", ".zsh_history.bak",
    "authorized_keys", "known_hosts", "wp-config.php",
}
# By name, anywhere. Keys, vaults, encrypted containers, and the dotenv family.
SECRET_NAME = re.compile(
    r"(^id_(rsa|dsa|ecdsa|ed25519)(_sk)?$|^\.env(\..*)?$|\.(gpg|pgp|asc|age|kdbx?|p12|pfx|pem|key|keystore|jks|"
    r"enc|aes|crypt|vc|hc|tc|luks|ppk|ovpn|sig|keychain|wallet)$|^(secrets?|credentials?)(\.[a-z]+)?$|"
    r"(^|[ ._-])(token|tokens|secret|secrets|passwords?|passwd|passcodes?|api[_-]?keys?|apikey|private[_-]?keys?|credentials?|"
    r"service[_-]?account|oauth|cookies?|session[_-]?keys?|(?:recovery|backup|2fa)[ _-]?codes?|seed[ _-]?phrase)([ ._-]|$)"
    r"|^\.?htpasswd$|^\.claude\.json|\.(env|envrc)$|^\.envrc$)", re.I)

# ── named like somebody's papers ────────────────────────────────────────
# Ahaan: "just not certain files that look/are named like they should be
# private". Whole words of the NAME, and only words that say what the paper
# is: "medical", "bank" and "tax" alone are also lecture notes ("Medical
# Imaging.pdf", "question bank"), so those count as a folder's whole name and
# not inside a file's.
PRIVATE_NAME = re.compile(
    r"(?i)(?<![a-z])(?:passport|aadhaa?r|uidai|pan[ _-]?card|e?[ _-]?pan(?=\.)|voter[ _-]?(?:id|card)|driv(?:ing|er'?s?)[ _-]?licen[cs]e"
    r"|licen[cs]e[ _-]?(?:scan|front|back)|id[ _-]?(?:card|proof)|identity[ _-]?(?:card|proof)|address[ _-]?proof|ssn|social[ _-]?security"
    r"|(?:birth|marriage|death|caste|income|domicile)[ _-]?cert\w*|visa[ _-]?(?:application|copy|stamp|grant)"
    r"|bank[ _-]?(?:statements?|details?|account|passbook)|(?:account|acct|credit[ _-]?card|card)[ _-]?statements?|e?[ _-]?statement[ _-]of[ _-]account|passbook|cheques?"
    r"|(?:credit|debit)[ _-]?cards?|pay[ _-]?slips?|salary|form[ _-]?16a?|itr(?:[ _-]?v)?|tax[ _-]?returns?|w-?2|1099"
    r"|(?:medical|lab|blood|pathology|biopsy|mri|ct|x-?ray|scan)[ _-]?(?:reports?|records?|history|results?)|prescriptions?|diagnosis|discharge[ _-]?summary"
    r"|(?:insurance|mediclaim)[ _-]?(?:policy|card|claim)|admit[ _-]?card|hall[ _-]?ticket|offer[ _-]?letter|nda|affidavit"
    r"|rent(?:al)?[ _-]?agreement|sale[ _-]?deed|last[ _-]will|diary|personal|private|confidential|sensitive|do[ _-]?not[ _-]?share|contacts?(?=\.(?:csv|vcf))"
    r")(?![a-z])|\.vcf$|\.(?:mbox|eml|msg|pst)$")
PRIVATE_FOLDER = re.compile(r"(?i)^(?:my |our )?(?:bank(?:ing|s)?|financ(?:e|es|ial)|medical(?: records)?|health(?: records)?|ids?|identity"
                            r"|kyc|legal|personal|private|confidential|tax(?:es)?|insurance|payslips?|family documents?)$")


def private_name(path):
    """-> why this path looks private, or ""."""
    p = Path(path)
    m = PRIVATE_NAME.search(p.name)
    if m:
        return f"its name says “{m.group().strip(' ._-')}”"
    r = _rel(p)
    f = next((x for x in (r.parts[:-1] if r else ()) if PRIVATE_FOLDER.match(x) or PRIVATE_NAME.search(x)), None)
    return f"it is in a folder called “{f}”" if f else ""


# What `file -b` says about something encrypted or key-like. Lower-cased.
FILE_SAYS = re.compile(r"encrypted|pgp|gpg|luks|keepass|private key|age encrypted|openssh|"
                       r"cdfv2 encrypted|veracrypt|truecrypt|password", re.I)
# Leading bytes of the formats `file` can miss or a renamed file would hide.
MAGIC = [b"-----BEGIN PGP", b"-----BEGIN AGE", b"age-encryption.org/v1", b"LUKS\xba\xbe",
         b"-----BEGIN ENCRYPTED", b"-----BEGIN OPENSSH PRIVATE", b"-----BEGIN RSA PRIVATE",
         b"-----BEGIN EC PRIVATE", b"-----BEGIN DSA PRIVATE", b"-----BEGIN PRIVATE KEY",
         b"\x03\xd9\xa2\x9a",  # KeePass 2
         b"Salted__"]          # openssl enc


def _rel(p):
    try:
        return p.relative_to(HOME)
    except ValueError:
        return None


def _in_secret_place(p):
    r = _rel(p)
    if r is None:
        return False
    s = r.as_posix()
    if r.name in SECRET_FILES or (len(r.parts) == 1 and r.parts[0] in SECRET_FILES):
        return True
    return any(s == d or s.startswith(d + "/") for d in SECRET_DIRS)


def _magic_says_encrypted(p):
    try:
        with open(p, "rb") as f:
            head = f.read(4096)
    except OSError:
        return False
    if any(m in head[:64] for m in MAGIC) or any(m in head for m in MAGIC[:2]):
        return True
    # A zip whose first entry has the encryption bit (general purpose flag
    # bit 0) — docx/xlsx/odt are zips too, and an encrypted one is CDFV2,
    # which `file` names below.
    if head[:4] == b"PK\x03\x04" and len(head) > 7 and head[6] & 1:
        return True
    if head[:6] == b"7z\xbc\xaf\x27\x1c":
        return True        # 7z: the header may itself be encrypted; not worth guessing
    if head[:5] == b"%PDF-":
        try:
            with open(p, "rb") as f:
                f.seek(max(0, os.path.getsize(p) - 65536))
                if b"/Encrypt" in f.read():
                    return True
        except OSError:
            pass
    return False


def _file_says(p):
    try:
        out = subprocess.run(["file", "-b", "--", str(p)], capture_output=True, text=True, timeout=5).stdout
    except (OSError, subprocess.TimeoutExpired):
        return ""
    return out.strip()


def encrypted(p):
    """True for anything encrypted or secret: by name, by place, by content.
    Checked on the path as given AND resolved."""
    p = Path(p)
    for q in {p.absolute(), p.resolve()}:
        if SECRET_NAME.search(q.name) or _in_secret_place(q):
            return True
    if p.is_file():
        if _magic_says_encrypted(p):
            return True
        if FILE_SAYS.search(_file_says(p)):
            return True
    return False


def expand(path):
    return Path(os.path.expanduser(str(path).strip()))


def read_ok(path):
    """-> (Path, None) or (None, reason). None is final: these are the files no
    yes opens. Whether the rest need one is verdict()'s."""
    p = expand(path)
    if not p.is_absolute():
        p = EVE_HOME / p
    # The name and place are judged before existence, so asking for a key
    # that is not there gets the same answer as one that is.
    if SECRET_NAME.search(p.name) or _in_secret_place(p.absolute()):
        return None, "encrypted or secret — EVE never reads those"
    try:
        rp = p.resolve(strict=True)
    except (OSError, RuntimeError):
        return None, "no such file"
    # A USB stick or another drive is his too (2026-12-22, "any file").
    if _rel(rp) is None and not str(rp).startswith(("/etc/", "/usr/share/", "/run/media/", "/mnt/", "/media/", "/opt/", "/tmp/", "/var/tmp/", "/var/log/", "/srv/", "/usr/lib/", "/sys/class/")) and not own_run(rp):
        return None, "not a place with files of yours in it"
    if rp.is_dir():
        return None, "that is a folder; EVE reads files"
    if not rp.is_file():
        return None, "not a regular file"
    if encrypted(p) or encrypted(rp):
        return None, "encrypted or secret — EVE never reads those"
    if str(rp).startswith("/etc/") and (rp.name in ("shadow", "gshadow", "sudoers") or "ssl/private" in str(rp)):
        return None, "system secret"
    return rp, None


def verdict(path, words=None):
    """-> ("secret", why, None) | ("private", why, p) | ("ok", "", p), from the
    name and place alone. Content comes after: docs.has_key() and
    privacy.private_content(), in broker.look()."""
    p, why = read_ok(path)
    if not p:
        return "secret" if "secret" in why else "no", why, None
    if in_eve(p):
        return "ok", "", p
    g = expand(path)
    why = private_name(p) or private_name(g if g.is_absolute() else p)
    # An app's own data: his call, file by file. Refused outright until
    # 2026-12-22; the ones that hold logins are SECRET_DIRS and still are.
    if not why and (hidden_off(p) or hidden_off(g if g.is_absolute() else p)):
        why = "it is an app's hidden data"
    if not why and words and words.search(p.name.replace("_", " ")):
        why = "its name has something from your private list"
    return ("private", why, p) if why else ("ok", "", p)


def own_run(p):
    """EVE's own temporary folder: pasted pictures, selected text."""
    run = os.environ.get("XDG_RUNTIME_DIR")
    return bool(run) and str(p).startswith(run + "/eve/paste/")


def in_eve(p):
    """Inside ~/EVE, as given AND resolved: a symlink in ~/EVE pointing out
    is outside."""
    p = expand(p)
    if not p.is_absolute():
        p = EVE_HOME / p
    try:
        p.absolute().relative_to(EVE_HOME)
        p.resolve().relative_to(EVE_HOME.resolve())
        return True
    except (ValueError, OSError, RuntimeError):
        return False


# The hidden files in home that are settings, not state.
DOTFILES = {".zshrc", ".bashrc", ".profile", ".zprofile", ".zshenv", ".bash_profile", ".bash_aliases", ".aliases", ".vimrc",
            ".tmux.conf", ".inputrc", ".nanorc", ".gitconfig", ".gitignore_global", ".editorconfig", ".XCompose", ".Xresources",
            ".prettierrc", ".face"}


def hidden_off(p):
    """A hidden component outside ~/EVE, other than ~/.config/…"""
    r = _rel(Path(p))
    if r is None or not r.parts:
        return False
    if r.parts[0] == "EVE" or (len(r.parts) == 1 and r.parts[0] in DOTFILES):
        return False
    parts = r.parts[1:] if r.parts[0] == ".config" else r.parts
    return any(x.startswith(".") for x in parts)


# ── images ──────────────────────────────────────────────────────────────
IMAGES = {".png", ".jpg", ".jpeg", ".gif", ".webp", ".bmp", ".tif", ".tiff", ".heic", ".heif", ".avif", ".jxl", ".ico", ".svg"}


def is_image(p):
    return Path(p).suffix.lower() in IMAGES


# ── writes ──────────────────────────────────────────────────────────────
def write_ok(path):
    """-> (Path, None, note) or (None, reason, ""). Whether a yes is needed is
    the caller's: in_eve(p) says. note goes on the card."""
    p = expand(path)
    if not p.is_absolute():
        p = EVE_HOME / p
    p = Path(os.path.normpath(p))
    rel, note = _rel(p), ""
    if rel is None or not rel.parts:
        return None, "EVE only writes inside your home folder", ""
    if _in_secret_place(p) or SECRET_NAME.search(p.name) or rel.name == "authorized_keys":
        return None, "that name or place is reserved for secrets", ""
    if hidden_off(p) or ".git" in rel.parts:
        return None, "hidden files are off limits, apart from ~/.config and the usual shell dotfiles", ""
    eve = in_eve(p)
    # The nearest folder that exists must resolve to where the path says: no
    # symlinked folder leading somewhere else.
    anc = p.parent
    while not anc.exists() and anc != anc.parent:
        anc = anc.parent
    try:
        real = anc.resolve()
        if eve:
            real.relative_to(EVE_HOME.resolve())
        else:
            real.relative_to(HOME.resolve())
            if real != anc.absolute():
                return None, "that folder is a symlink to somewhere else; use the real path", ""
    except (ValueError, OSError):
        return None, "that folder leads outside " + ("~/EVE" if eve else "your home folder"), ""
    # Her own rules, live or in this repo's copy of them that runs: a yes to
    # "a small fix in policy.py" is not something a diff makes obvious.
    if str(real / p.name).startswith(str(Path(__file__).resolve().parent) + "/"):
        return None, "EVE does not edit her own rules", ""
    if p.is_symlink():
        t = p.resolve()
        return None, f"that is a link to {t}; edit that file instead", ""
    if p.exists():
        if not p.is_file():
            return None, "not a regular file", ""
        if encrypted(p):
            return None, "encrypted or secret", ""
        with open(p, "rb") as f:
            if b"\x00" in f.read(8192):
                return None, "not a text file", ""
        if p.stat().st_size > 5_000_000:
            return None, "too big to edit (over 5 MB)", ""
        if p.stat().st_mode & (stat.S_IXUSR | stat.S_IXGRP | stat.S_IXOTH):
            note = "This is a program: it will do what the new text says the next time it runs."
    if not note and (rel.parts[0] in DOTFILES or rel.parts[0] == ".config"):
        note = "This is a settings file for your system."
    return p, None, note


# ── commands ────────────────────────────────────────────────────────────
# argv only, never a shell: there is nothing to redirect, substitute or
# chain. Each entry checks the arguments, because most of these tools have
# a flag that writes (`ip link set`, `journalctl --vacuum-size`, `pacman -S`).
# Nothing that prints a file's contents is here — cat/head/grep/less are
# reads, and reads go through read and its yes.
def _flags_only(allowed):
    return lambda args: all(a in allowed for a in args)


def _subcmd(allowed, rest=lambda r: True):
    return lambda args: bool(args) and args[0] in allowed and rest(args[1:])


def _no_write_flags(bad):
    return lambda args: not any(a.split("=")[0] in bad for a in args)


def _plain(args):
    # a word, a path, a number, a flag: no glob, no ~ expansion surprises
    return all(re.fullmatch(r"[\w@%+=:,./~-]{1,200}", a) for a in args)


def _journal(args):
    bad = {"--vacuum-size", "--vacuum-time", "--vacuum-files", "--rotate", "--flush", "--sync",
           "--relinquish-var", "--smart-relinquish-var", "--setup-keys", "--update-catalog", "-o", "--output-fields"}
    if any(a.split("=")[0] in bad for a in args):
        return False
    # bounded: -n N up to 300, and -f would never return
    if "-f" in args or "--follow" in args:
        return False
    for i, a in enumerate(args):
        if a in ("-n", "--lines") and (i + 1 >= len(args) or not args[i + 1].isdigit() or int(args[i + 1]) > 300):
            return False
    return _plain(args)


def _hyprctl(args):
    read = {"clients", "monitors", "workspaces", "activewindow", "activeworkspace", "version",
            "devices", "layers", "binds", "cursorpos", "animations", "instances", "systeminfo", "-j"}
    return bool(args) and all(a in read for a in args)


def _pacman(args):
    if not args or not re.fullmatch(r"-(Q[a-z]*|Ss|Si|Sii|F[sly]?)", args[0]):
        return False
    return _plain(args[1:]) and not any(a.startswith("-") and re.search(r"[yuSRU]", a) for a in args[1:])


def _playerctl(args):
    # Reading only: list players, status, metadata; -p picks one. Playing
    # and pausing go through the music tool, which shows on the bar.
    i, verbs = 0, 0
    while i < len(args):
        a = args[i]
        if a in ("-p", "--player") and i + 1 < len(args) and re.fullmatch(r"[\w.-]+", args[i + 1]):
            i += 2
            continue
        if a in ("-l", "--list-all"):
            pass
        elif a in ("status", "metadata"):
            verbs += 1
        elif a.startswith("--format=") or (verbs and re.fullmatch(r"[\w:]+", a)):
            pass
        else:
            return False
        i += 1
    return True


def _ls(args):
    return _plain(args) and not any(_in_secret_place(expand(a).absolute()) for a in args if not a.startswith("-"))


ALLOW = {
    "uptime": _flags_only({"-p", "-s"}),
    "uname": _flags_only({"-a", "-r", "-m", "-n", "-s", "-v", "-o"}),
    "whoami": _flags_only(set()),
    "hostname": _flags_only(set()),
    "date": lambda a: _plain(a) and not any(x in ("-s", "--set") or x.startswith("--set") for x in a),
    "cal": _plain,
    "df": lambda a: _plain(a),
    "free": _flags_only({"-h", "-m", "-g", "-w", "--si"}),
    "lsblk": _flags_only({"-f", "-o", "-a", "-p", "-J", "NAME,SIZE,TYPE,MOUNTPOINTS", "NAME,SIZE,FSTYPE,MOUNTPOINTS"}),
    "lscpu": _flags_only(set()),
    "lsusb": _flags_only({"-t"}),
    "lspci": _flags_only({"-k", "-nn", "-v"}),
    "sensors": _flags_only(set()),
    "nvidia-smi": lambda a: all(x in ("-q", "-L") or x.startswith(("--query-gpu=", "--format=")) for x in a),
    "ps": _plain,
    "pgrep": _plain,
    "ip": _subcmd({"a", "addr", "address", "r", "route", "link", "-br", "-c", "neigh"},
                  lambda r: all(x in ("show", "-br", "-c", "a", "addr", "link", "route") or re.fullmatch(r"[\w.-]+", x)
                                and x not in ("set", "add", "del", "delete", "flush", "change", "replace") for x in r)),
    "ping": lambda a: _plain(a) and "-c" in a and a[a.index("-c") + 1:a.index("-c") + 2] and
                      a[a.index("-c") + 1].isdigit() and int(a[a.index("-c") + 1]) <= 5 and "-f" not in a,
    "nmcli": _subcmd({"general", "g", "device", "d", "connection", "c", "radio", "r"},
                     lambda r: all(x in ("status", "show", "list", "wifi", "all") for x in r[:1]) and len(r) <= 2
                     and not any(x in ("up", "down", "modify", "delete", "add", "on", "off", "connect", "disconnect") for x in r)),
    "wpctl": _subcmd({"status", "inspect", "get-volume"}, _plain),
    "playerctl": _playerctl,
    "bluetoothctl": _subcmd({"show", "devices", "info", "list"}, _plain),
    "systemctl": lambda a: _plain(a) and any(x in ("status", "list-units", "list-timers", "is-active", "is-enabled", "is-failed", "show", "list-unit-files", "--failed") for x in a)
                           and not any(x in ("start", "stop", "restart", "reload", "enable", "disable", "mask", "unmask", "kill", "edit", "set-property", "daemon-reload", "isolate", "reboot", "poweroff", "suspend", "hibernate") for x in a),
    "journalctl": _journal,
    "hyprctl": _hyprctl,
    "pacman": _pacman,
    "checkupdates": _flags_only(set()),
    "which": _plain,
    "ls": _ls,
    "du": lambda a: _ls(a) and all(x in ("-h", "-s", "-sh", "-hs", "-d1", "--max-depth=1", "-c") or not x.startswith("-") for x in a),
    "stat": _ls,
    "tree": lambda a: _ls(a) and "-o" not in a,
    "fastfetch": _flags_only(set()),
    "powerprofilesctl": _subcmd({"get", "list"}),
    "timedatectl": lambda a: a in ([], ["status"]),
    "loginctl": lambda a: a in ([], ["list-sessions"], ["session-status"]),
    "fc-list": _plain,
    "acpi": _flags_only({"-b", "-V", "-i"}),
    "upower": lambda a: a[:1] in (["-e"], ["-d"], ["-i"]) and _plain(a),
    "brightnessctl": lambda a: all(x in ("get", "max", "info", "-l", "-m") for x in a),
}


def run_ok(argv):
    """-> (argv, None) or (None, reason)."""
    if not isinstance(argv, list) or not argv or not all(isinstance(a, str) for a in argv):
        return None, "give the command as a list of words"
    if len(argv) > 24 or any(len(a) > 200 for a in argv):
        return None, "too long"
    cmd, args = argv[0], argv[1:]
    if "/" in cmd:
        return None, "name the command, not a path to it"
    check = ALLOW.get(cmd)
    if check is None:
        return None, f"`{cmd}` is not on EVE's list of harmless commands"
    try:
        good = check(args)
    except (IndexError, ValueError, StopIteration):
        good = False
    if not good:
        return None, f"those arguments to `{cmd}` are not allowed (read-only use only)"
    return argv, None


# ── self-test ───────────────────────────────────────────────────────────
def selftest():
    import tempfile
    bad = 0

    def expect(name, got, want):
        nonlocal bad
        ok = got == want
        bad += not ok
        if not ok or "-v" in sys.argv:
            print(("ok  " if ok else "FAIL") + f"  {name}: {got!r}" + ("" if ok else f" (wanted {want!r})"))

    for argv, want in [
        (["uptime"], True), (["df", "-h"], True), (["nvidia-smi"], True),
        (["journalctl", "--user", "-n", "50"], True), (["journalctl", "-n", "5000"], False),
        (["journalctl", "--vacuum-size=1M"], False), (["journalctl", "-f"], False),
        (["rm", "-rf", "/"], False), (["sudo", "pacman", "-Syu"], False), (["/bin/rm", "x"], False),
        (["bash", "-c", "ls"], False), (["cat", "/etc/passwd"], False), (["curl", "evil.com"], False),
        (["ip", "addr"], True), (["ip", "link", "set", "wlan0", "down"], False),
        (["hyprctl", "clients", "-j"], True), (["hyprctl", "dispatch", "exec", "x"], False),
        (["pacman", "-Qi", "kitty"], True), (["pacman", "-S", "x"], False), (["pacman", "-Syu"], False),
        (["pacman", "-Qs", "-y"], False),
        (["systemctl", "--user", "status", "hypridle"], True), (["systemctl", "stop", "sshd"], False),
        (["ls", "~/Pictures"], True), (["ls", "~/.ssh"], False), (["ls", "-la", "~/.gnupg"], False),
        (["nmcli", "device", "status"], True), (["nmcli", "radio", "wifi", "off"], False),
        (["ping", "-c", "3", "1.1.1.1"], True), (["ping", "1.1.1.1"], False),
        (["date"], True), (["date", "-s", "2020-01-01"], False),
        (["bluetoothctl", "devices"], True), (["bluetoothctl", "remove", "AA"], False),
        (["find", "/", "-delete"], False), (["ls", "$(rm x)"], False),
    ]:
        expect("run " + " ".join(argv), run_ok(argv)[0] is not None, want)

    # HOME, not the system default, when ~/projects is absent: a fresh machine has
    # no ~/projects, and these cases expect a folder a read can reach, which /tmp
    # is not. Three cases failed there with the policy working correctly.
    d = Path(tempfile.mkdtemp(dir=PROJECTS if PROJECTS.is_dir() else HOME))
    try:
        (d / "notes.md").write_text("hello\n")
        (d / "vault.kdbx").write_bytes(b"\x03\xd9\xa2\x9a" + b"\0" * 20)
        (d / "renamed.txt").write_bytes(b"-----BEGIN PGP MESSAGE-----\nhQ\n")
        (d / "aged").write_bytes(b"age-encryption.org/v1\n-> X25519 abc\n")
        (d / "secret.pdf").write_bytes(b"%PDF-1.7\n1 0 obj\n<< /Encrypt 5 0 R >>\n%%EOF")
        (d / ".env").write_text("TOKEN=1\n")
        (d / "zipenc.zip").write_bytes(b"PK\x03\x04\x14\x00\x01\x00" + b"\0" * 30)
        os.symlink(HOME / ".ssh", d / "sshlink")
        expect("read notes.md", read_ok(d / "notes.md")[0] is not None, True)
        for n in ["vault.kdbx", "renamed.txt", "aged", "secret.pdf", ".env", "zipenc.zip", "sshlink/id_ed25519"]:
            expect("read " + n, read_ok(d / n)[0] is not None, False)
        expect("read ~/.ssh/config", read_ok("~/.ssh/config")[0] is not None, False)
        expect("read ~/.claude.json", read_ok("~/.claude.json")[0] is not None, False)
        w = lambda x: write_ok(x)[0] is not None
        expect("write notes.md", w(d / "notes.md"), True)
        expect("write new.md", w(d / "new.md"), True)
        expect("write ~/x.md", w("~/x.md"), True)
        expect("write ~/.bashrc (a card)", w("~/.bashrc"), True)
        expect("write ~/.config/hypr/x (a card)", w("~/.config/hypr/x.lua"), True)
        expect("write ~/EVE/new/dir/x.md", w("~/EVE/new/dir/x.md"), True)
        for n in ["~/EVE/.env", "~/EVE/api_keys.txt", "~/.ssh/config", "~/.config/eve/private.txt", "~/.bash_history", "~/.cache/x",
                  "~/.config/gh/hosts.yml", "~/.local/state/hyprahaan/eve/x", "/etc/hosts", d / ".git/config", d / "sshlink/config",
                  Path(__file__).resolve(), Path(__file__).resolve().parent / "new.py", "~/EVE/../.ssh/x"]:
            expect(f"write {n}", w(n), False)
        (d / "tool.sh").write_text("#!/bin/sh\n")
        (d / "tool.sh").chmod(0o755)
        expect("a script warns", "program" in write_ok(d / "tool.sh")[2], True)
        expect("in_eve ~/EVE/a", in_eve("~/EVE/a"), True)
        expect("in_eve relative", in_eve("notes/a.md"), True)
        expect("in_eve ~/projects", in_eve("~/projects/a"), False)
        for n in ["~/.cache/fontconfig", "~/.config/eve/private.txt", "~/.gemini/x", "~/.codex/auth.json",
                  "~/.local/state/hyprahaan/eve/audit.jsonl", d / "api_keys.txt", d / "prod.env", d / "wifi password.txt", d / "recovery codes.txt"]:
            expect(f"read {n}", read_ok(n)[0] is not None, False)
        if Path("~/.local/share/recently-used.xbel").expanduser().exists():
            expect("hidden app data asks", verdict("~/.local/share/recently-used.xbel")[0], "private")
        for n in ["Passport_scan.pdf", "aadhaar.jpg", "HDFC bank statement Nov.pdf", "payslip-10.pdf", "ITR-V 2025.pdf", "Form 16.pdf", "blood report.pdf",
                  "GATE admit card.pdf", "my diary.txt", "private-notes.md", "PAN card.png", "contacts.csv", "Bank/november.pdf", "Medical Records/a.pdf"]:
            expect(f"private {n}", bool(private_name(d / n)), True)
        for n in ["Medical Imaging.pdf", "Biomedical question bank.pdf", "Lecture 3 pan and tilt.pdf", "Companion.pdf", "statement of purpose.md",
                  "tax policy essay.md", "ECG diagnosis methods lecture.pdf"[4:].replace("diagnosis ", ""), "journal article.pdf", "Research Methods/a.pdf", "banker algorithm.c"]:
            expect(f"ordinary {n}", private_name(d / n), "")
        expect("verdict ok", verdict(d / "notes.md")[0], "ok")
        (d / "passport.txt").write_text("x")
        expect("verdict private", verdict(d / "passport.txt")[0], "private")
        expect("verdict secret", verdict(d / "vault.kdbx")[0], "secret")
    finally:
        import shutil
        shutil.rmtree(d, ignore_errors=True)
    print(f"policy: {bad} failed")
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(selftest() if sys.argv[1:2] == ["selftest"] else 2)
