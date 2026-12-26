/*
 * pam_finger_or_password.so: one sudo prompt that takes either a finger or the
 * typed password, whichever comes first (2026-12-26). First line of
 * /etc/pam.d/sudo; install.sh (system phase) builds it.
 *
 *   -auth [success=done abort=die default=ignore] pam_finger_or_password.so
 *
 * A match ends the auth stack. A typed password is only stored as PAM_AUTHTOK:
 * pam_unix (try_first_pass, in system-auth) checks it, so faillock still counts
 * wrong ones. An empty Enter, and every error, falls through to the stock
 * "Password:" prompt. Nothing here can refuse a login, bar Ctrl+C; the leading
 * "-" covers the .so being gone.
 *
 * It says nothing until this user has a finger enrolled, asked of fprintd every
 * time. So the installer can put it on any machine with a reader: whoever turned
 * fingerprint login down sees the stock prompt until they scan one in Settings.
 *
 * Why not what exists: pam_fprintd blocks the keyboard until it times out, and
 * pam-fprint-grosshack (AUR 0.3.0) puts echo back through stdin, so a finger on
 * `foo | sudo tee` leaves the terminal mute, and it hands PAM an uninitialised
 * pointer when there is no terminal. This has no threads and no signals: it
 * polls the terminal and a child `fprintd-verify`, as the lock screen does.
 */
#define _GNU_SOURCE
#include <errno.h>
#include <fcntl.h>
#include <poll.h>
#include <signal.h>
#include <stdbool.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/wait.h>
#include <termios.h>
#include <time.h>
#include <unistd.h>
#include <security/pam_modules.h>
#include <security/pam_ext.h>

#ifndef VERIFY               /* the test swaps in a fake reader */
#define VERIFY "/usr/bin/fprintd-verify"
#endif
#ifndef LIST
#define LIST "/usr/bin/fprintd-list"
#endif
#define TRIES  10            /* bad reads before the reader is left alone */
#define SCAN_S 60            /* then the prompt goes on, for the password only */

static void say(int tty, const char *s) { (void)!write(tty, s, strlen(s)); }

/* sudo -S and -A name another source for the password (install/lib/ui.sh,
 * change-password.sh): the terminal is not where the answer will come from. */
static bool password_comes_from_elsewhere(void)
{
    char b[4096];
    int fd = open("/proc/self/cmdline", O_RDONLY | O_CLOEXEC);
    ssize_t n = fd < 0 ? -1 : read(fd, b, sizeof b - 1);
    if (fd >= 0) close(fd);
    if (n <= 0) return false;
    b[n] = 0;
    for (char *a = b + strlen(b) + 1; a < b + n; a += strlen(a) + 1) {
        if (!strcmp(a, "--stdin") || !strcmp(a, "--askpass")) return true;
        if (a[0] != '-' || !strcmp(a, "--")) return false;
        if (a[1] == '-') continue;
        for (char *c = a + 1; *c; c++) {
            if (*c == 'S' || *c == 'A') return true;
            if (strchr("CDghpRrTtUu", *c)) {       /* takes a value */
                if (!c[1]) a += strlen(a) + 1;     /* ... the next word */
                break;
            }
        }
        if (a >= b + n) break;
    }
    return false;
}

static pid_t spawn(char *const argv[], int *out)
{
    int p[2];
    if (pipe2(p, O_CLOEXEC)) return -1;
    pid_t pid = fork();
    if (pid == 0) {
        /* sudo's real uid is still the caller's; fprintd wants to see root. The
         * environment is the caller's too, so none of it is passed on. */
        char *env[] = { "PATH=/usr/bin", "LC_ALL=C", NULL };
        sigset_t none;
        sigemptyset(&none);
        sigprocmask(SIG_SETMASK, &none, NULL);
        signal(SIGTERM, SIG_DFL);
        if (geteuid() == 0 && (setgid(0) || setuid(0))) _exit(127);
        int null = open("/dev/null", O_RDWR);
        dup2(null, 0); dup2(p[1], 1); dup2(null, 2);
        execve(argv[0], argv, env);
        _exit(127);
    }
    close(p[1]);
    if (pid < 0) { close(p[0]); return -1; }
    *out = p[0];
    return pid;
}

static int reap(pid_t pid, int fd)
{
    int st = -1;
    pid_t w;
    close(fd);
    while ((w = waitpid(pid, &st, 0)) < 0 && errno == EINTR) ;
    return w == pid && WIFEXITED(st) ? WEXITSTATUS(st) : -1;
}

static pid_t scan(const char *user, int *out)
{
    char *argv[] = { VERIFY, "-f", "any", (char *)user, NULL };
    return spawn(argv, out);
}

/* No "--" before the name: fprintd-list takes it for a user (2026-12-26). Three
 * seconds at most, so a stuck fprintd costs the finger and not the prompt. */
static bool has_finger(const char *user)
{
    char *argv[] = { LIST, (char *)user, NULL }, b[4096];
    size_t n = 0;
    int out;
    pid_t pid = spawn(argv, &out);
    if (pid < 0) return false;
    time_t start = time(NULL);
    while (n < sizeof b - 1 && time(NULL) - start < 3) {
        struct pollfd p = { out, POLLIN, 0 };
        if (poll(&p, 1, 500) <= 0) continue;
        ssize_t r = read(out, b + n, sizeof b - 1 - n);
        if (r < 0 && errno == EINTR) continue;
        if (r <= 0) break;
        n += r;
    }
    b[n] = 0;
    kill(pid, SIGTERM);              /* a no-op once it has exited */
    reap(pid, out);
    return strstr(b, " - #") != NULL;
}

int pam_sm_authenticate(pam_handle_t *pamh, int flags, int argc, const char **argv)
{
    (void)flags; (void)argc; (void)argv;
    const char *user;
    struct termios old, t;
    int ret = PAM_IGNORE, out = -1, tries = 0;
    pid_t pid = -1;
    char said[2048];
    size_t len = 0;

    /* No terminal: a panel, a service, an agent. Over ssh the reader is not
     * where the person is. */
    if (getenv("SSH_CONNECTION") || password_comes_from_elsewhere()) return PAM_IGNORE;
    if (pam_get_user(pamh, &user, NULL) != PAM_SUCCESS || user[0] == '-') return PAM_IGNORE;
    int tty = open("/dev/tty", O_RDWR | O_NOCTTY | O_CLOEXEC);
    if (tty < 0) return PAM_IGNORE;
    if (tcgetattr(tty, &old) || !has_finger(user) || (pid = scan(user, &out)) < 0) { close(tty); return PAM_IGNORE; }

    /* The kernel does the line editing, so poll wakes on Enter and a finger still
     * works halfway through typing. ISIG is off, or Ctrl+C could kill sudo with
     * echo off; it ends the line instead (VEOL) and is handled below. */
    t = old;
    t.c_lflag &= ~(ECHO | ECHOE | ECHOK | ECHONL | ISIG);
    t.c_lflag |= ICANON;
    t.c_cc[VEOL] = 3;
    tcsetattr(tty, TCSAFLUSH, &t);
    say(tty, "Password or fingerprint: ");

    time_t start = time(NULL);
    for (;;) {
        struct pollfd p[2] = { { tty, POLLIN, 0 }, { out, POLLIN, 0 } };
        int r = poll(p, 2, 1000);        /* a negative fd is skipped */
        if (r < 0 && errno != EINTR) break;
        if (r > 0 && p[0].revents) {
            char pw[PAM_MAX_RESP_SIZE];
            ssize_t n = read(tty, pw, sizeof pw - 1);
            if (n > 0 && pw[n - 1] == 3) ret = PAM_ABORT;
            else if (n > 1 && pw[n - 1] == '\n') {
                pw[n - 1] = 0;
                pam_set_item(pamh, PAM_AUTHTOK, pw);
            }
            explicit_bzero(pw, sizeof pw);
            break;
        }
        if (r > 0 && p[1].revents) {
            ssize_t n = read(out, said + len, sizeof said - 1 - len);
            if (n > 0) { len += n; continue; }
            if (n < 0 && errno == EINTR) continue;
            /* It has exited. A match has to be both said and exited 0. */
            said[len] = 0;
            len = 0;
            bool match = reap(pid, out) == 0 && strstr(said, "verify-match");
            pid = out = -1;
            if (match) { ret = PAM_SUCCESS; break; }
            /* No line per miss: the typed password may be half in. The pause is
             * the lock screen's 250 ms, for fprintd to let go of the reader. */
            if (++tries < TRIES) {
                usleep(250000);
                pid = scan(user, &out);
            }
        }
        if (pid > 0 && time(NULL) - start > SCAN_S) {
            kill(pid, SIGTERM);          /* fprintd frees the reader when it goes */
            reap(pid, out);
            pid = out = -1;
        }
    }
    if (pid > 0) { kill(pid, SIGTERM); reap(pid, out); }
    say(tty, "\n");
    tcsetattr(tty, TCSAFLUSH, &old);
    close(tty);
    return ret;
}

int pam_sm_setcred(pam_handle_t *pamh, int flags, int argc, const char **argv)
{
    (void)pamh; (void)flags; (void)argc; (void)argv;
    return PAM_SUCCESS;
}
