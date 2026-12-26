#!/usr/bin/env python3
"""Drives pam_finger_or_password.so in a pseudo-terminal with a fake reader. Needs no
root and touches neither /etc/pam.d nor the real reader. The stack is the module, then
a stand-in for system-auth that accepts only the stored password "right"."""
import os, pty, select, subprocess, sys, tempfile, termios, time
SRC = os.path.join(os.path.dirname(os.path.abspath(__file__)), "../system/pam/pam_finger_or_password.c")
T = tempfile.mkdtemp()
HARNESS = r'''
#include <security/pam_appl.h>
#include <stdio.h>
#include <stdlib.h>
static int conv(int n, const struct pam_message **m, struct pam_response **r, void *d)
{ (void)n; (void)m; (void)r; (void)d; puts("STOCK-PROMPT"); return PAM_CONV_ERR; }
int main(void) { struct pam_conv c = { conv, 0 }; pam_handle_t *h;
  if (pam_start_confdir("t", getenv("USER"), &c, getenv("CONFDIR"), &h)) return 9;
  int r = pam_authenticate(h, 0); printf("RESULT %d\n", r); pam_end(h, r); return 0; }
'''
CHECK = r'''
#include <security/pam_modules.h>
#include <security/pam_ext.h>
#include <string.h>
int pam_sm_authenticate(pam_handle_t *h, int f, int c, const char **v)
{ const char *p; (void)f; (void)c; (void)v;
  if (pam_get_authtok(h, PAM_AUTHTOK, &p, 0)) return PAM_AUTH_ERR;
  return strcmp(p, "right") ? PAM_AUTH_ERR : PAM_SUCCESS; }
int pam_sm_setcred(pam_handle_t *h, int f, int c, const char **v)
{ (void)h; (void)f; (void)c; (void)v; return PAM_SUCCESS; }
'''
def put(n, s):
    with open(f"{T}/{n}", "w") as f: f.write(s)
    return f"{T}/{n}"
cc = lambda *a: subprocess.run(["cc", "-Wall", "-Wextra", "-Werror", "-O2", *a], check=True)
cc("-shared", "-fPIC", f'-DVERIFY="{T}/reader"', f'-DLIST="{T}/list"', "-o", f"{T}/m.so", SRC, "-lpam")
cc("-shared", "-fPIC", "-o", f"{T}/check.so", put("check.c", CHECK), "-lpam")
cc("-o", f"{T}/h", put("h.c", HARNESS), "-lpam")
put("t", f"-auth [success=done abort=die default=ignore] {T}/m.so\nauth required {T}/check.so\n")
ENV = {k: v for k, v in os.environ.items() if k != "SSH_CONNECTION"} | {"CONFDIR": T}
MATCH, MISS = "echo 'Verify result: verify-match (done)'", "echo 'Verify result: verify-no-match (done)'; exit 1"
fails = 0

def case(name, reader, keys, want, unwanted=None, args=(), env={}, stdin=None, listed="echo ' - #0: right-thumb'"):
    """keys: (delay, bytes) after the prompt is up."""
    global fails
    put("reader", f"#!/bin/sh\necho $$ >>{T}/pids\n{reader}\n"); os.chmod(f"{T}/reader", 0o755)
    put("list", f"#!/bin/sh\necho $$ >>{T}/lpids\n{listed}\n"); os.chmod(f"{T}/list", 0o755)
    open(f"{T}/pids", "w").close(); open(f"{T}/lpids", "w").close()
    pid, fd = pty.fork()
    if pid == 0:
        if stdin: os.dup2(os.open(stdin, os.O_RDONLY), 0)
        os.execve(f"{T}/h", ["sudo", *args], ENV | env)
    out, keys, end = b"", list(keys), time.time() + 12
    due = None
    while time.time() < end:
        if due is None and b"fingerprint: " in out: due = time.time()
        if keys and due and time.time() >= due + keys[0][0]:
            os.write(fd, keys.pop(0)[1]); due = time.time()
        if select.select([fd], [], [], 0.05)[0]:
            try: d = os.read(fd, 4096)
            except OSError: break
            if not d: break
            out += d
            if b"RESULT" in out: break
    echo = bool(termios.tcgetattr(fd)[3] & termios.ECHO)
    os.close(fd); os.waitpid(pid, 0)
    left = [p for p in (open(f"{T}/pids").read() + open(f"{T}/lpids").read()).split() if os.path.exists(f"/proc/{p}")]
    good = want in out and not (unwanted and unwanted in out) and echo and not left and b"right" not in out
    fails += not good
    print("ok  " if good else "FAIL", name, "" if good else f"{out!r} echo={echo} left={left}")

OK, BAD, ABORT = b"RESULT 0", b"RESULT 7", b"RESULT 26"
WAIT = "exec sleep 30"
case("finger", f"sleep .3; {MATCH}", [], OK, b"STOCK")
case("finger on the third read", f"[ $(wc -l <{T}/pids) = 3 ] && {{ {MATCH}; exit 0; }}; {MISS}", [], OK, b"STOCK")
case("finger while half typed", f"sleep .6; {MATCH}", [(.1, b"rig")], OK, b"STOCK")
case("finger with stdin piped", f"sleep .3; {MATCH}", [], OK, b"STOCK", stdin="/dev/null")
case("password", WAIT, [(.2, b"right\n")], OK, b"STOCK")
case("password with a backspace", WAIT, [(.2, b"rigx\x7fht\n")], OK, b"STOCK")
case("password after every read missed", MISS, [(4, b"right\n")], OK, b"STOCK")
case("password with no reader", "exit 1", [(.2, b"ri"), (.6, b"ght\n")], OK, b"STOCK")
case("wrong password", WAIT, [(.2, b"wrong\n")], BAD, b"STOCK")
case("empty Enter gives the stock prompt", WAIT, [(.2, b"\n")], b"STOCK-PROMPT")
case("Ctrl+D gives the stock prompt", WAIT, [(.2, b"\x04")], b"STOCK-PROMPT")
case("Ctrl+C", WAIT, [(.2, b"rig\x03")], ABORT, b"STOCK")
case("match said but exit 1", f"{MATCH}; exit 1", [(4, b"\n")], b"STOCK-PROMPT", OK)
case("exit 0 but no match said", "exit 0", [(4, b"\n")], b"STOCK-PROMPT", OK)
for a in (["-S", "-v"], ["-A", "x"], ["-u", "root", "-S"], ["-nS"], ["--stdin"]):
    case(f"stays out of sudo {' '.join(a)}", MATCH, [], b"STOCK-PROMPT", b"fingerprint", args=a)
for a in (["-u", "root", "ls", "-S"], ["-p", "-S", "ls"], ["--", "ls", "-A"], ["ls", "-A"]):
    case(f"does run for sudo {' '.join(a)}", MATCH, [], OK, b"STOCK", args=a)
case("silent with no finger enrolled", MATCH, [], b"STOCK-PROMPT", b"fingerprint", listed="echo 'User x has no fingers enrolled'")
case("silent with no fprintd", MATCH, [], b"STOCK-PROMPT", b"fingerprint", listed="exit 127")
case("silent when fprintd hangs", MATCH, [], b"STOCK-PROMPT", b"fingerprint", listed="exec sleep 30")
case("stays out over ssh", MATCH, [], b"STOCK-PROMPT", b"fingerprint", env={"SSH_CONNECTION": "x"})
r = subprocess.run(["setsid", "-w", f"{T}/h"], env=ENV, stdin=subprocess.DEVNULL, capture_output=True, timeout=5)
good = b"STOCK-PROMPT" in r.stdout and b"fingerprint" not in r.stdout; fails += not good
print("ok  " if good else "FAIL", "stays out with no terminal", "" if good else r)
subprocess.run(["rm", "-rf", T]); sys.exit(bool(fails))
