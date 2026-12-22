#!/usr/bin/env bash
# config-backup.sh "<commit message>": Settings -> System -> Backup -> Desktop configs.
#
# What Ahaan did by hand until 2026-12-22: bkpdots (backup_configs.sh), then git add,
# commit and push in the dotfiles repo. The message is asked for in Settings and an
# empty one means "config backup <time>", so pressing Enter all the way through works.
#
# THIS PUBLISHES, to a public GitHub repo. It is Ahaan's button, like bkpdots itself:
# no agent runs it, and the shell offers no IPC call that starts it.
#
# backup_configs.sh's two scans are the gate. If it exits non-zero nothing here is
# committed or pushed, and the reason names the file but never the line: the line is
# the secret, and a notification stays in the notification center.
#
# The bar is told how far this has got over IPC ("backup" in Bar.qml) rather than by a
# pipe, because Settings starts it detached: SUPER+K half way through must not kill it.
set -uo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# All three overridable, so this can be exercised against a scratch repo, a stand-in
# backup and a test shell.
SHELL_DIR="${HYPRAHAAN_SHELL:-$HERE/../shell}"
DOTDIR="${DOTFILES_DIR:-$HOME/.config/dotfiles}"
BACKUP_SCRIPT="${BACKUP_SCRIPT:-$HERE/backup_configs.sh}"
MSG="${1:-}"
[ -n "$MSG" ] || MSG="config backup $(date '+%Y-%m-%d %H:%M')"

# fd 9 is the lock and git must not inherit it: a commit can leave `git gc` running
# in the background, which would hold the lock long after this has finished.
exec 9>"${XDG_RUNTIME_DIR:-/tmp}/hyprahaan-config-backup.lock"
flock -n 9 || exit 0

say() { timeout 5 qs -p "$SHELL_DIR" ipc call backup "$@" >/dev/null 2>&1 9>&- || true; }
g()   { git -C "$DOTDIR" "$@" 9>&-; }

LOG="$(mktemp)"
ended=0
# finish ok|none|fail <detail>. A failure is also a notification, because the drop goes
# away by itself and the reason has to be somewhere afterwards.
finish() {
    ended=1
    say done "$1" "$2"
    [ "$1" = fail ] && notify-send -a "Config backup" "Config backup stopped" "$2" 9>&-
    rm -f "$LOG"
    [ "$1" = fail ] && exit 1
    exit 0
}
trap '[ "$ended" = 1 ] || finish fail "It was interrupted. Nothing more was uploaded."' EXIT
trap 'exit 1' TERM INT HUP

# ── can this repo be pushed at all? asked before copying anything ─────────
GITDIR="$(g rev-parse --absolute-git-dir 2>/dev/null)" \
    || finish fail "$DOTDIR is not a git repo."
g rev-parse --abbrev-ref '@{u}' >/dev/null 2>&1 \
    || finish fail "The dotfiles repo is not on a branch that goes to GitHub."
if [ -d "$GITDIR/rebase-merge" ] || [ -d "$GITDIR/rebase-apply" ] || [ -f "$GITDIR/MERGE_HEAD" ]; then
    finish fail "The dotfiles repo is in the middle of a merge. Finish that first."
fi

# ── copy and scan ─────────────────────────────────────────────────────────
# say step <from> <to> <label>: the bar jumps to <from> and creeps towards <to> until
# the next one. The stages are backup_configs.sh's own lines, read as they come.
say step 4 50 "Copying your configs"
rc=1 scanning=0
while IFS= read -r line; do
    case "$line" in
        "@@rc "*) rc="${line#@@rc }"; continue ;;
        *neutralise*|*redacted*)
            [ "$scanning" = 1 ] || { scanning=1; say step 52 63 "Checking for private info"; } ;;
    esac
    printf '%s\n' "$line" >> "$LOG"
done < <("$BACKUP_SCRIPT" 2>&1 9>&-; echo "@@rc $?")

# The files a scan named, relative to the repo, three at most. Paths only (see top).
named() {
    sed -n "s#^\($DOTDIR/[^:]*\).*#\1#p" "$LOG" | sed "s#^$DOTDIR/##" | sort -u | head -3 | paste -sd ' '
}
if [ "$rc" != 0 ]; then
    if grep -c 'POSSIBLE SECRET FOUND' "$LOG" >/dev/null; then
        finish fail "Possible password or key in: $(named). Nothing was uploaded. Run bkpdots in a terminal to see it."
    elif grep -c 'PERSONAL DATA' "$LOG" >/dev/null; then
        finish fail "Personal info in: $(named). Nothing was uploaded. Run bkpdots in a terminal to see it."
    fi
    finish fail "The copy failed. Nothing was uploaded. Run bkpdots in a terminal to see why."
fi

# ── commit ────────────────────────────────────────────────────────────────
# add -A, which this project forbids for itself: the mirror has one writer, and the
# scans above read every file in it, not only the ones the backup wrote.
say step 66 72 "Saving the commit"
g add -A 2>/dev/null || finish fail "git could not add the files. Nothing was uploaded."
if ! g diff --cached --quiet; then
    g commit -q -m "$MSG" >/dev/null 2>&1 || finish fail "git could not make the commit. Nothing was uploaded."
fi

# Not "did this run commit?": a push that failed last time left its commit here, and
# this is the run that delivers it.
[ "$(g rev-list --count '@{u}..HEAD' 2>/dev/null)" = 0 ] && finish none "Nothing changed since the last one"

# ── push ──────────────────────────────────────────────────────────────────
# There is no terminal to ask in, so a missing login has to fail rather than wait.
say step 74 97 "Uploading to GitHub"
err="$(GIT_TERMINAL_PROMPT=0 GIT_ASKPASS=true SSH_ASKPASS=true LC_ALL=C timeout 900 git -C "$DOTDIR" push 2>&1 9>&-)"
rc=$?
[ "$rc" = 0 ] && finish ok "$MSG"

kept="It is saved on this computer and will upload with the next backup."
case "$err" in
    *GH013*|*"push declined"*)
        finish fail "GitHub refused it: it thinks there is a secret inside. $kept" ;;
    *"Could not resolve host"*|*"Failed to connect"*|*"Connection timed out"*|*"Connection refused"*)
        finish fail "No connection to GitHub. $kept" ;;
    *"Authentication failed"*|*"could not read Username"*|*"could not read Password"*|*"error: 403"*)
        finish fail "GitHub did not accept the saved login. $kept" ;;
    *"file size limit"*)
        finish fail "A file is over GitHub's 100 MB limit." ;;
    *"[rejected]"*|*"fetch first"*|*non-fast-forward*)
        finish fail "GitHub has changes this computer does not. Pull in the dotfiles folder first. $kept" ;;
esac
[ "$rc" = 124 ] && finish fail "The upload took over 15 minutes. $kept"
finish fail "The upload failed. Run git push in the dotfiles folder to see why. $kept"
