"""sandbox.py — the room a model's CLI runs in (2026-12-22).

EVE can be Claude, ChatGPT (codex), Gemini (agy) or OpenCode. Each CLI comes
with hands of its own: a shell, a file reader, plugins. Claude's can be turned
off by flag, most of codex's too, agy's cannot (`agy acp` read /etc/hostname
without asking when it was tried), and OpenCode's free models answer only with
its tools on (providers.Opencode). Trusting four vendors' switches to protect
Ahaan's files, and to still mean the same after the next update, is not a
design. So the CLI is started where the files do not exist:

    /usr, certificates, DNS          read-only
    /home/eve                        an empty home, made fresh
    its own login                    the one thing of Ahaan's it can see
    /run/eve/broker.sock             the only way out: EVE's tools (broker.py),
                                     which run OUTSIDE and apply every rule

No real home, no D-Bus (so no keyring and no systemd), no Wayland, no
environment. The network is shared, because the model is on the other end of it.

Without bubblewrap nothing starts. There is no unboxed fallback, on purpose.
"""
import os
import re
import shutil
from pathlib import Path

HOME = Path.home()
HERE = Path(__file__).resolve().parent
DATA = Path(os.environ.get("XDG_DATA_HOME") or HOME / ".local/share") / "hyprahaan/eve"
IN = "/home/eve"                    # home, inside
ROOM = IN + "/EVE"                  # the working directory: always empty
SOCK = "/run/eve/broker.sock"
RELAY = "/run/eve/relay.py"
RULES = "/run/eve/rules.md"         # who she is, for a CLI that takes that as a file


# IN where it is a path: not the middle of a longer one, nor /home/evelyn.
_IN = re.compile(r"(?<![\w.~-])" + re.escape(IN) + r"(?![\w-]|\.\w)")


def outside(text):
    """What a model wrote, with the room's home as the real one. `~` is IN in
    there, so a model that spells a path out writes one that exists nowhere
    out here: a screenshot came back as ![Screenshot](/home/eve/Pictures/…),
    which could not be drawn, or opened with a click (2026-12-24). Never
    inside a web address: that would put his user name in it."""
    parts = re.split(r"(https?://\S+)", str(text or ""))
    return "".join(p if i % 2 else _IN.sub(lambda _: str(HOME), p) for i, p in enumerate(parts))


class NoBox(Exception):
    pass


def cli(name):
    # The native installers use ~/.local/bin, which is on a terminal's PATH
    # but not Hyprland's (2026-10-21: FileNotFoundError on every turn).
    p = shutil.which(name) or str(HOME / ".local/bin" / name)
    return os.path.realpath(p) if os.path.exists(p) else None


def _own(*parts, file=None):
    """A folder (or file) of EVE's own under DATA, private to Ahaan."""
    p = DATA.joinpath(*parts)
    (p.parent if file is not None else p).mkdir(mode=0o700, parents=True, exist_ok=True)
    if file is not None and not p.exists():
        p.write_text(file)
        p.chmod(0o600)
    return str(p)


def _rules(role, text):
    """The instructions of one role as a file of EVE's own. The same for every
    chat, so it is written only when they change."""
    p = Path(_own("rules", role + ".md", file=""))
    if p.read_text() != text:
        tmp = p.with_suffix(f".{os.getpid()}")
        tmp.write_text(text)
        tmp.chmod(0o600)
        tmp.replace(p)
    return str(p)


def _cover(real, inside, show, own):
    """Bind a CLI's config folder with everything in it covered over except
    `show` (its login). The FOLDER is bound, not the login file alone: a CLI
    that renews its login by writing a new file over the old one could not do
    that to a single mounted file, and would sign Ahaan out everywhere."""
    if not real.is_dir():
        return []
    a = ["--bind", str(real), inside]
    blank = _own("blank", file="")
    for f in sorted(real.iterdir()):
        if f.name in own:
            continue
        if f.name in show:
            continue
        a += ["--tmpfs", f"{inside}/{f.name}"] if f.is_dir() else ["--ro-bind", blank, f"{inside}/{f.name}"]
    for name, src in own.items():
        a += ["--bind", src, f"{inside}/{name}"]
    return a


def _login(provider):
    if provider == "claude":
        # The transcripts of EVE's own chats, where Claude looks for them from
        # ROOM. Every other project's stay covered.
        slug = HOME / ".claude/projects" / re.sub(r"[^A-Za-z0-9]", "-", str(HOME / "EVE"))
        slug.mkdir(mode=0o700, parents=True, exist_ok=True)
        a = _cover(HOME / ".claude", IN + "/.claude", {".credentials.json"}, {})
        a += ["--bind", str(slug), f"{IN}/.claude/projects/" + re.sub(r"[^A-Za-z0-9]", "-", ROOM)]
        return a + ["--bind", _own("claude.json", file='{"hasCompletedOnboarding":true}'), IN + "/.claude.json"]
    if provider == "codex":
        a = _cover(HOME / ".codex", IN + "/.codex",
                   {"auth.json", "auth.json.lock", "auth.lock", "installation_id", "version.json", "models_cache.json",
                    "cloud-config-bundle-cache.json"}, {"sessions": _own("codex", "sessions")})
        return a + ["--bind", _own("codex", "sqlite"), IN + "/.sqlite"]
    if provider == "agy":
        # agy keeps its login in the system keyring, and a box that can reach
        # the keyring can read every password in it. So EVE has a sign-in of
        # her own (Settings -> AI -> Provider -> Gemini), kept in this folder.
        return ["--bind", _own("agy"), IN + "/.gemini"]
    if provider == "opencode":
        # A folder of EVE's own as well: his is one database with every
        # session he has had in it. The free models need no login; one made
        # from Settings would be kept here.
        return ["--bind", _own("opencode"), IN + "/.local/share/opencode"]
    raise NoBox(f"unknown provider {provider}")


ENV = {
    "claude": {"DISABLE_TELEMETRY": "1", "DISABLE_ERROR_REPORTING": "1", "DISABLE_AUTOUPDATER": "1",
               # A tool may wait on a yes, or on an update in a terminal.
               "MCP_TOOL_TIMEOUT": str(35 * 60 * 1000), "MAX_MCP_OUTPUT_TOKENS": "40000"},
    "codex": {"CODEX_SQLITE_HOME": IN + "/.sqlite"},
    "agy": {},
    "opencode": {"OPENCODE_DISABLE_AUTOUPDATE": "1"},
}


def _base(bwrap):
    return [bwrap, "--unshare-user", "--unshare-pid", "--unshare-ipc", "--unshare-uts", "--unshare-cgroup-try",
            "--hostname", "eve", "--die-with-parent", "--cap-drop", "ALL",
            "--ro-bind", "/usr", "/usr", "--symlink", "usr/bin", "/bin", "--symlink", "usr/bin", "/sbin",
            "--symlink", "usr/lib", "/lib", "--symlink", "usr/lib", "/lib64",
            "--proc", "/proc", "--dev", "/dev", "--tmpfs", "/tmp", "--tmpfs", "/run", "--tmpfs", "/home"]


def shell(command, files=()):
    """argv for EVE's `bash`: a real shell where ~/EVE is real and writable,
    `files` (what she has read in this chat) can be read where they are, and
    there is no other home, no network and no desktop. So it needs no list of
    allowed commands and no yes: whatever she runs can only reach her folder."""
    bwrap = shutil.which("bwrap")
    if not bwrap:
        raise NoBox("bubblewrap is not installed")
    eve = HOME / "EVE"
    eve.mkdir(exist_ok=True)
    a = _base(bwrap) + ["--unshare-net", "--new-session", "--bind", str(eve), str(eve)]
    for f in files:
        # Not one inside ~/EVE: that is there already, and writable.
        if os.path.isfile(f) and not str(f).startswith(str(eve) + "/"):
            a += ["--ro-bind", str(f), str(f)]
    for f in ("/etc/fonts", "/etc/localtime"):
        if os.path.exists(f):
            a += ["--ro-bind", os.path.realpath(f), f]
    return a + ["--chdir", str(eve), "--clearenv", "--setenv", "HOME", str(HOME), "--setenv", "PATH", "/usr/bin",
                "--setenv", "LANG", "C.UTF-8", "--setenv", "TERM", "dumb", "/usr/bin/bash", "-c", command]


def box(provider, args, sock=None, tty=False, env=None, rules=None):
    """The full argv that runs `<provider's CLI> args…` in its room. rules:
    (role, text), instructions it reads from RULES."""
    bwrap, exe = shutil.which("bwrap"), cli(provider)
    if not bwrap:
        raise NoBox("bubblewrap is not installed, and EVE does not run without her sandbox (pacman -S bubblewrap)")
    if not exe:
        raise NoBox(f"the {provider} command is not installed")
    a = _base(bwrap) + [
         "--ro-bind", _own("passwd", file=f"eve:x:{os.getuid()}:{os.getgid()}::{IN}:/bin/sh\n"), "/etc/passwd"]
    if not tty:
        a.append("--new-session")       # no typing into the terminal that started us
    for f in ("/etc/ssl", "/etc/ca-certificates", "/etc/nsswitch.conf", "/etc/hosts", "/etc/resolv.conf", "/etc/localtime"):
        if os.path.exists(f):
            a += ["--ro-bind", os.path.realpath(f), f]
    a += _login(provider)
    a += ["--ro-bind", exe, f"{IN}/bin/{provider}"]
    # codex runs its tools through a second program it expects beside itself
    # (codex-code-mode-host); without it every tool call fails and the model
    # says "the search tool failed to start".
    for f in sorted(Path(exe).parent.glob(provider + "-*")):
        if f.is_file() and os.access(f, os.X_OK):
            a += ["--ro-bind", str(f), f"{IN}/bin/{f.name}"]
    a += ["--dir", ROOM, "--chdir", ROOM]
    if sock:
        a += ["--bind", str(sock), SOCK, "--ro-bind", str(HERE / "relay.py"), RELAY]
    if rules:
        a += ["--ro-bind", _rules(*rules), RULES]
    a.append("--clearenv")
    env = {"HOME": IN, "USER": "eve", "PATH": f"{IN}/bin:/usr/bin", "LANG": "C.UTF-8",
           "TERM": os.environ.get("TERM", "dumb") if tty else "dumb", **ENV.get(provider, {}), **(env or {})}
    for k, v in env.items():
        a += ["--setenv", k, v]
    return a + [f"{IN}/bin/{provider}", *args]
