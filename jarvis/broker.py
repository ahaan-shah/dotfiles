"""broker.py — the one door between EVE's model and this computer.

2026-10-26 as a separate MCP program; 2026-12-22 rebuilt as part of chat.py's
own process. The model's CLI runs in a room with nothing in it (sandbox.py);
a socket is the only way out, and this is the other end. Two kinds of caller,
named on the first line (relay.py):

    mcp    the tools, JSON-RPC 2.0, one message a line, written out by hand
           because there is no `mcp` package here
    gate   Claude's own web tools asking before each use (hook())

What happens to every call, whichever tool and whichever provider:

    arguments   the tags the model works with become the real values again,
                on this side, for tools that only act here. Tools that send
                something out (`leaves`) get the words as the model wrote them.
    the tool    tools_files.py, tools_desktop.py. Their rules: policy.py for
                which files, outbound() for what may go to the web, gate() for
                acting after a web page was opened.
    result      personal details become tags (privacy.py), then it goes back.
                Not in what he asked her to look at (Seen): there, only
                passwords and his own list.

The model is offered eight tools, named like the ones it knows from any
session, and everything on the desktop is ONE of them, `desktop`, taking an
action. As 48 separate tools the list alone was 5,500 tokens on every request
of every chat (2026-12-22, Ahaan: "lean and efficient. I dont want my usage to
be burned"). An action called wrongly answers with its own usage, so the long
descriptions cost something only when they are needed.

Tiers, decided here and not by the model:

    quiet    looking things up, reading an ordinary file, the bar, music
    action   the few that a web page could turn against him (the clipboard,
             settings, opening a strange address), and only after one was
             opened this turn: a page can carry instructions
    always   a private-looking file, a write outside ~/EVE, deleting, power,
             anything as root (which also needs his password, typed into the
             shell's own box)
"""
import json
import os
import socket
import subprocess
import threading
from pathlib import Path


HERE = Path(__file__).resolve().parent
HOME = Path.home()
QS = os.environ.get("EVE_QS") or str(HOME / ".config/shell")
# act.py reads these at import: its IPC calls go to the shell that started EVE
# (a repo instance while testing), its scripts come from the same tree.
os.environ.setdefault("JARVIS_QS", QS)
import act  # noqa: E402  (after JARVIS_QS is set)

SCRIPTS = act.SCRIPTS
C = None                # the conversation (convo.Convo), set by serve()


class Refused(Exception):
    """The answer is no; str() is why, and the model is told."""


class Image:
    """A tool result that is a picture. Only pictures.py makes these."""
    def __init__(self, data, mime="image/jpeg"):
        self.data, self.mime = data, mime


# ── for the tools ───────────────────────────────────────────────────────
TOOLS = {}
S, I, B = {"type": "string"}, {"type": "integer"}, {"type": "boolean"}


class Seen(str):
    """Text already masked at the level it should be: it goes as it is."""


def tool(name, desc, props=None, required=(), leaves=False, raw=False, only=None, main=False):
    """leaves: its arguments are not turned back into real values. raw: its
    result is public text (a manual, the Gita, the web), left as it is.
    only: the providers that get it. main: a tool of its own; the rest are
    actions of `desktop`."""
    def wrap(fn):
        TOOLS[name] = {"fn": fn, "leaves": leaves, "raw": raw, "only": only, "main": main, "schema": {
            "name": name, "description": desc,
            "inputSchema": {"type": "object", "properties": props or {}, "required": list(required)}}}
        return fn
    return wrap


def ask(kind, title, body, yes="Yes", **kw):
    return C.ask(kind, title, body, yes, **kw) != "no"


# Adding a reminder or moving a window is undone by saying so, and "look it up
# and remind me" should not need a yes.
WARY = {"clipboard", "settings", "open_url", "record", "wifi"}


def gate(tool_, args, title, body, yes="Yes, do it"):
    """The action tier: free unless a web page was opened this turn."""
    return not C.fetched or tool_ not in WARY or ask("action", title + "  (asked after reading a web page)", body, yes)


def qs(*args, timeout=5):
    try:
        r = subprocess.run(["qs", "-p", QS, "ipc", "call", *map(str, args)],
                           capture_output=True, text=True, timeout=timeout)
        return r.stdout.strip() or r.stderr.strip()
    except (OSError, subprocess.TimeoutExpired) as e:
        return f"error: {e}"


def short(p):
    p = str(p)
    return "~" + p[len(str(HOME)):] if p == str(HOME) or p.startswith(str(HOME) + "/") else p


# ── what may go out ─────────────────────────────────────────────────────
def outbound(kind, value):
    """The check on a search ("search") or an address ("page"), by whatever
    road it goes. Raises Refused, or returns and it may go."""
    value = str(value or "")
    why = C.out.bad(value)
    if why:
        raise Refused(why + ". Ask for the same thing without it.")
    if C.local or C.sealed:
        # Something private was read: every one is shown to him. It used to
        # switch the web off for the rest of the chat, which protected no
        # better than his own eyes and stopped her in the middle of a job.
        why = "something private was read in this chat" if C.sealed else C.out.search(value) if kind == "search" else C.out.page(value)
        # He sees the exact words, and the keyboard starts on No.
        if why and not ask("action", ("Search the web for this?" if kind == "search" else "Open this address?") + f"  ({why})",
                           value, "Yes, send it", no_first=True):
            raise Refused("the user said no to sending that. Put it in a few plain words of your own, or go on without it")


def hook(q):
    """Claude Code's hook on each of its tool calls -> what it prints."""
    name, inp = q.get("tool_name", ""), q.get("tool_input") or {}
    if q.get("hook_event_name") == "PostToolUse":
        if name in ("WebSearch", "WebFetch"):
            C.saw_web(json.dumps(q.get("tool_response"), ensure_ascii=False) + " " + str(inp.get("url", "")))
        return {}
    ok, why = True, "EVE's own tool; broker.py applies the rules."
    if name in ("WebSearch", "WebFetch"):
        try:
            outbound("search" if name == "WebSearch" else "page", inp.get("query") or inp.get("url"))
            why = "web"
            C.fetched = C.fetched or name == "WebFetch"
        except Refused as e:
            ok, why = False, str(e)
        C.audit(name, inp, "allowed" if ok else "refused", why)
    elif not name.startswith("mcp__eve__"):
        ok, why = False, f"{name} is not available to EVE."
    return {"hookSpecificOutput": {"hookEventName": "PreToolUse", "permissionDecision": "allow" if ok else "deny",
                                   "permissionDecisionReason": why}}


@tool("web", "Search the web: one self-contained question in plain words, answered with facts and source links. Never put personal "
      "details, ‹tags› or text copied from the user's files in it.", {"question": S}, ["question"],
      leaves=True, raw=True, only=("codex",), main=True)
def web(a):
    # codex's own search cannot be made to wait for outbound(), so EVE's codex
    # has none, and this asks another one that knows nothing but the question.
    import providers
    outbound("search", a["question"])
    m, e = providers.helper(C.provider, C.model, C.models)
    try:
        out = providers.oneshot(C.provider, m, e, "web", a["question"])
    except providers.Dead as x:
        raise Refused(f"the search did not work ({x})")
    C.saw_web(out)
    C.fetched = True            # it may have opened pages, and their words are in this
    return out


# ── the calls ───────────────────────────────────────────────────────────
def real(v):
    if isinstance(v, str):
        return C.vault.unmask(v)
    if isinstance(v, list):
        return [real(x) for x in v]
    if isinstance(v, dict):
        return {k: real(x) for k, x in v.items()}
    return v


def offered():
    return [t for t in TOOLS.values() if t["main"] and (not t["only"] or C.provider in t["only"])]


def usage(name):
    t = TOOLS[name]["schema"]
    kind = lambda p: "|".join(p["enum"]) if "enum" in p else p.get("type", "")
    return f"{name}: {t['description']}\nargs: " + ", ".join(
        f"{k}{'' if k in t['inputSchema']['required'] else '?'} ({kind(p)})" for k, p in t["inputSchema"]["properties"].items())


def _fits(name, args):
    """The one mistake a one-line summary invites: a wrong argument name."""
    s = TOOLS[name]["schema"]["inputSchema"]
    return all(k in s["properties"] and (v is None or v in s["properties"][k].get("enum", [v])) for k, v in args.items()) \
        and all(k in args for k in s["required"])


@tool("desktop", """Everything on the user's desktop. action, and args as an object ("?" optional):
open_url{url | query, site?} open_app{app} open_file{path} show_in_files{path} close_app{app} window{action: focus|move|fullscreen|float|workspace, app?, workspace?}
todo{action: list|add|edit|remove|show, text?, new_text?, due?, at?, urgent?, important?} reminder{action: list|add|edit|remove|show, text?, new_text?, in_minutes?, at?, date?} agenda{date?} calendar{date?} notes{action: read|append|replace|show, text?}
music{action: play_pause|next|previous|shuffle|repeat|state|open} play_spotify{link} queue_music{action: add|list|clear, link?, title?} volume{level?, change?, mute?} (empty: tells it) brightness{level?, change?} audio{action: outputs|output|apps|app_output|app_volume, device?, app?, level?}
wifi{action: status|list|connect|disconnect|on|off, name?} bluetooth{action: status|on|off|connect|disconnect, device?} power{action: profile|night_light, value?} session{action: lock|sleep|hibernate|logout|reboot|shutdown|status|cancel, in_minutes?}
panel{name, close?} spaces{action: list|go|next|previous|home|show, to?} settings{action: get|set|options, name, value?} wallpaper{query?, random?, list?} notifications{action: list|clear|dnd|show, value?} keybinds{query?}
screenshot{target: full|window|region, dest?: file|clipboard|both} (a picture for the user) record{action: start|stop, target?, seconds?, audio?} clipboard{text} downloads{count?} gita{action: read|search|open, ref?, query?} (use it over memory for verses) docs{topic} (man pages, Arch Wiki)
files{action: new_folder|copy|move|rename|trash, path, to?} undo_edit{path?} system{action: update|install|remove|firewall_on|firewall_off, package?} (needs root; the user types the password)
ipc{target?, function?, args?}: any call the Quickshell shell offers; with no target, lists them
help{about}: full usage of one action""",
      {"action": S, "args": {"type": "object"}}, ["action"], leaves=True, main=True)
def desktop(a):
    name, args = str(a.get("action") or ""), a.get("args") or {}
    if isinstance(args, str):           # some models write the object as text
        args = json.loads(args or "{}")
    if name == "help":
        about = str(args.get("about") or "")
        if about in TOOLS and not TOOLS[about]["main"]:
            return usage(about)
        name = about
    t = TOOLS.get(name)
    if not t or t["main"]:
        raise Refused("no such action; they are: " + ", ".join(k for k, x in TOOLS.items() if not x["main"]))
    if not _fits(name, args):
        raise Refused("wrong arguments. " + usage(name))
    C.emit(ev="step", tool=name, label="")      # the card says which, not "desktop"
    return run(name, args)


def run(name, args):
    """One tool or action -> str, Image, or a list of them, masked."""
    t = TOOLS[name]
    out = t["fn"](args if t["leaves"] else real(args))
    if t["raw"]:
        return out if isinstance(out, (Seen, list)) else Seen(out)
    one = lambda x: x if isinstance(x, (Image, Seen)) else Seen(C.vault.mask(str(x))[0])
    return [one(x) for x in out] if isinstance(out, list) else one(out)


def call(name, args):
    """-> (MCP content blocks, is it an error)."""
    import base64
    t = TOOLS.get(name)
    args = args if isinstance(args, dict) else {}

    def text(s):
        return {"type": "text", "text": s if isinstance(s, Seen) else C.vault.mask(s)[0]}
    if not t or t not in offered():
        return [text(f"unknown tool {name}")], True
    try:
        out = run(name, args)
        blocks = [{"type": "image", "data": base64.b64encode(x.data).decode(), "mimeType": x.mime} if isinstance(x, Image)
                  else text(x) for x in (out if isinstance(out, list) else [out])]
        C.audit(name, args, "done", "" if name in ("read", "find", "study", "look", "bash") else out)
        return blocks, False
    except Refused as e:
        C.audit(name, args, "refused", e)
        return [text(f"Refused: {e}")], True
    except Exception as e:      # a bug here must not take the conversation down
        C.audit(name, args, "error", repr(e))
        return [text(f"Error: {type(e).__name__}: {e}")], True


def _mcp(f):
    def send(m):
        f.write((json.dumps({"jsonrpc": "2.0", **m}, ensure_ascii=False) + "\n").encode())
        f.flush()
    for line in f:
        try:
            m = json.loads(line)
        except ValueError:
            continue
        mid, meth = m.get("id"), m.get("method", "")
        if mid is None:
            continue                    # a notification: nothing to answer
        if meth == "initialize":
            send({"id": mid, "result": {"protocolVersion": (m.get("params") or {}).get("protocolVersion", "2025-06-18"),
                                        "capabilities": {"tools": {}}, "serverInfo": {"name": "eve", "version": "2"}}})
        elif meth == "tools/list":
            send({"id": mid, "result": {"tools": [t["schema"] for t in offered()]}})
        elif meth == "tools/call":
            p = m.get("params") or {}
            out, err = call(p.get("name", ""), p.get("arguments"))
            send({"id": mid, "result": {"content": out, "isError": err}})
        elif meth == "ping":
            send({"id": mid, "result": {}})
        else:
            send({"id": mid, "error": {"code": -32601, "message": "no such method"}})


def _client(s):
    with s, s.makefile("rwb") as f:
        try:
            mode = f.readline().strip()
            if mode == b"mcp":
                _mcp(f)
            elif mode == b"gate":
                f.write(json.dumps(hook(json.loads(f.read()))).encode())
        except (OSError, ValueError, KeyError):
            pass                        # no answer: relay.py turns that into a block


def serve(convo):
    """Open the socket for this conversation -> its path."""
    global C
    C = convo
    import tools_desktop  # noqa: F401  (they fill TOOLS)
    import tools_files  # noqa: F401
    path = C.asks / "broker.sock"
    s = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
    s.bind(str(path))
    os.chmod(path, 0o600)
    s.listen(16)

    def loop():
        while True:
            try:
                c, _ = s.accept()
            except OSError:
                return
            threading.Thread(target=_client, args=(c,), daemon=True).start()
    threading.Thread(target=loop, daemon=True).start()
    return path
