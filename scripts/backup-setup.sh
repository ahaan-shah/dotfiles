#!/usr/bin/env bash
# backup-setup.sh [--login]: the first config backup on a machine, in a terminal.
#
# Settings -> System -> Backup -> Desktop configs opens this instead of its message
# page when config-backup.sh --check says something is missing: the dotfiles folder,
# a GitHub login, a commit identity, or a repo of your own to push to. It asks for
# those, then runs the first backup itself (Ahaan, 2026-12-22). After that
# the backup happens in the bar and this is never seen again, unless GitHub stops
# accepting the login (--login: sign in again, then deliver what is waiting).
#
# THIS PUBLISHES, like config-backup.sh: Ahaan's to run, not an agent's.
#
# ── where the login goes ──────────────────────────────────────────────────
# Never through here. `gh` signs in on github.com in the browser and keeps the token
# in the keyring, or in ~/.config/gh when there is none; git asks gh for it at each
# push. backup_configs.sh copies a fixed list of folders and neither is on it.
#
# ── stopping half way ─────────────────────────────────────────────────────
# Ctrl+C, closing the window or a reboot is fine at any point, and the next run starts
# again from the first question (Ahaan, 2026-12-23: "Id prefer if the process just
# restarted always anyway"; it carried on from where it was for an evening before that).
# So the questions change nothing: the repo, the folder and the first backup all come
# after the last answer, and the commit identity once that backup is up. From there
# until it is, hyprahaan.setup=unfinished in the repo's own config keeps
# config-backup.sh --check asking for this script. Only the sign-in outlives a stop,
# and it is asked about again.
set -uo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
DOTDIR="${DOTFILES_DIR:-$HOME/.config/dotfiles}"
SHOWN="${DOTDIR/#"$HOME"/\~}"
FORCE_LOGIN=""
[ "${1:-}" = "--login" ] && FORCE_LOGIN=1
# With either set, gh uses it and refuses to sign in.
unset GH_TOKEN GITHUB_TOKEN

[ -t 0 ] && [ -t 1 ] || { echo "backup-setup.sh needs a terminal" >&2; exit 1; }

# ── the form's drawing ────────────────────────────────────────────────────
# webapp-install.sh's rail of steps, and the reasons for how it draws are there. The
# live step is ◆; answered, it is redrawn as ◇ with the answer.
BOLD=$'\e[1m'; RESET=$'\e[0m'; DIM=$'\e[2m'; ACC=$'\e[32m'; INV=$'\e[7m'
# A name inside a hint: slanted and at full strength, or "Leave blank for dotfiles" reads
# as one odd sentence (Ahaan, 2026-12-23).
IT=$'\e[22;3m'; NOIT=$'\e[23;2m'
RAIL="  $DIM│$RESET"
FRAMES=(⠋ ⠙ ⠹ ⠸ ⠼ ⠴ ⠦ ⠧ ⠇ ⠏)
BG_PID=""; RUN_PID=""; TMP=""; MADE_DIR=""

cleanup() {
    # Closing the window ends the input and sends a hangup, in either order. The second
    # of the two landing in here cut the tidying short (1 stop in 18).
    trap '' INT TERM HUP
    # A background job of a script ignores Ctrl+C, so it is stopped by name here.
    [ -z "$BG_PID" ] || kill "$BG_PID" 2>/dev/null
    # The backup is a process group of its own, stopped whole and waited for. Stopping
    # only the script left its upload running, and its lock taken, after the window had
    # gone: the next try said another backup was running.
    if [ -n "$RUN_PID" ]; then
        kill -TERM -- "-$RUN_PID" 2>/dev/null
        for _ in {1..40}; do kill -0 -- "-$RUN_PID" 2>/dev/null || break; sleep 0.05; done
    fi
    [ -z "$TMP" ] || rm -f "$TMP"
    # Only ever an empty folder. Left behind, it makes bootstrap.sh refuse to clone.
    [ -z "$MADE_DIR" ] || rmdir "$DOTDIR" 2>/dev/null
    printf '\e[?25h'
}
trap cleanup EXIT
trap 'exit 130' INT TERM HUP

wait_key() {
    printf '\n  %spress any key to close%s\e[?25l' "$DIM" "$RESET"
    read -rsn1 _ || true
    printf '\e[?25h\n'
}
die() {
    printf '\n  %s▲%s %s\n' "$ACC" "$RESET" "$1"
    [ -z "${2:-}" ] || printf '    %s%s%s\n' "$DIM" "$2" "$RESET"
    wait_key; exit 1
}
AGAIN="Open Backup again to start over."

step_open()  { printf '\n\n\n\n\n\n\n\n\e[8A\e7'; }
# step_draw label hint [problem]
step_draw() {
    printf '\e8\e[J  %s◆%s %s%s%s\n' "$ACC" "$RESET" "$BOLD" "$1" "$RESET"
    [ -z "${3:-}" ] || printf '%s %s▲%s %s\n' "$RAIL" "$ACC" "$RESET" "$3"
    [ -z "$2" ]     || printf '%s %s%s%s\n' "$RAIL" "$DIM" "$2" "$RESET"
}
step_close() {
    printf '\e8\e[J  %s◇ %s%s\n%s %s\n%s\n' "$DIM" "$1" "$RESET" "$RAIL" "$2" "$RAIL"
}
bind 'set bell-style none' 2>/dev/null || true
# End of input is the window going away: the same as Ctrl+C.
ask() {
    REPLY=""
    read -rep "  "$'\001'"$DIM"$'\002│\001'"$RESET$ACC"$'\002 › \001'"$RESET"$'\002' REPLY || exit 130
    REPLY="${REPLY#"${REPLY%%[![:space:]]*}"}"; REPLY="${REPLY%"${REPLY##*[![:space:]]}"}"
}
# pick label hint start option...: arrow keys, Enter takes it; the index is in PICKED.
pick() {
    local label="$1" hint="$2" key rest i line; PICKED="$3"; shift 3
    local -a opts=("$@")
    printf '\e[?25l'
    while :; do
        step_draw "$label" "$hint"
        line=""
        for i in "${!opts[@]}"; do
            if [ "$i" -eq "$PICKED" ]; then line+="$ACC$INV$BOLD ${opts[$i]} $RESET  "
            else                            line+="$DIM ${opts[$i]} $RESET  "; fi
        done
        printf '%s %s' "$RAIL" "$line"
        IFS= read -rsn1 key || exit 130
        if [ "$key" = $'\e' ]; then
            IFS= read -rsn2 -t 0.05 rest || rest=""
            key+="$rest"
        fi
        case "$key" in
            "") break ;;
            $'\e') exit 130 ;;
            $'\e[C'|$'\e[B'|$'\t'|l|j) PICKED=$(( (PICKED + 1) % ${#opts[@]} )) ;;
            $'\e[D'|$'\e[A'|h|k) PICKED=$(( (PICKED + ${#opts[@]} - 1) % ${#opts[@]} )) ;;
        esac
    done
    printf '\e[?25h'
}
# busy label text command...: a spinner while it runs. Its output is in $OUT after.
# fd 9 is this script's lock: anything that may outlive it must not inherit that, or
# the next run would find the setup "already open".
busy() {
    local label="$1" text="$2" i=0 rc=0; shift 2
    : > "$TMP"
    "$@" </dev/null >"$TMP" 2>&1 9>&- &
    BG_PID=$!
    step_draw "$label" ""
    printf '\e[?25l'
    while kill -0 "$BG_PID" 2>/dev/null; do
        printf '\r%s %s%s%s %s' "$RAIL" "$ACC" "${FRAMES[i++ % 10]}" "$RESET" "$text"
        sleep 0.08
    done
    printf '\e[?25h'
    wait "$BG_PID" || rc=$?
    BG_PID=""
    OUT="$(cat "$TMP")"
    return "$rc"
}

g() { git -C "$DOTDIR" "$@" 9>&-; }

exec 9>"${XDG_RUNTIME_DIR:-/tmp}/hyprahaan-backup-setup.lock"
flock -n 9 || die "The setup is already open in another window."
TMP="$(mktemp)"

printf '\e[2J\e[H\n  %s%s󰊤  Set up your backup%s\n' "$BOLD" "$ACC" "$RESET"
printf '  %sYour desktop configs, saved to your own GitHub. Ctrl+C stops it at any point.%s\n\n' "$DIM" "$RESET"

for c in git gh; do
    command -v "$c" >/dev/null || die "$c is not installed." \
        "Settings, Install, Package: $([ "$c" = gh ] && echo github-cli || echo git). Then open Backup again."
done
if [ ! -d "$DOTDIR" ]; then
    mkdir -p "$DOTDIR" || die "Could not make $SHOWN."
    MADE_DIR=1
fi

# owner/name of a github.com address; nothing for any other.
slug_of() { sed -nE 's#^(https://([^/@]*@)?|ssh://git@|git@)github\.com[:/]([^/]+)/([^/]+)$#\3/\4#p' <<<"$1" | sed 's/\.git$//'; }

HAVE_REPO=""; [ -e "$DOTDIR/.git" ] && HAVE_REPO=1
ORIGIN=""; [ -z "$HAVE_REPO" ] || ORIGIN="$(g remote get-url --push origin 2>/dev/null || true)"
SLUG="$(slug_of "$ORIGIN")"
# A repo that already goes somewhere other than GitHub is left alone; it can only be
# the commit identity that is missing.
ELSEWHERE=""; [ -n "$ORIGIN" ] && [ -z "$SLUG" ] && ELSEWHERE=1

# ── GitHub ────────────────────────────────────────────────────────────────
who() { gh api user --jq '[.id, .login] | @tsv'; }

# gh is run without a terminal on purpose: then it prints its one-time code and waits
# for the browser, instead of asking its own questions over this form.
sign_in() {
    local code i=0 key problem="" opened rc
    while :; do
        : > "$TMP"
        gh auth login --hostname github.com --git-protocol https --web --skip-ssh-key \
            </dev/null >"$TMP" 2>&1 9>&- &
        BG_PID=$!
        code=""; opened=""
        step_draw "Sign in to GitHub" "" "$problem"
        printf '\e[?25l'
        while kill -0 "$BG_PID" 2>/dev/null; do
            if [ -z "$code" ]; then
                code="$(grep -oE '\b[A-Z0-9]{4}-[A-Z0-9]{4}\b' "$TMP" | head -1)"
                if [ -n "$code" ]; then
                    step_draw "Sign in to GitHub" "Enter opens GitHub in your browser. Paste this code there; it is already copied." "$problem"
                    printf '%s\n%s   %s%s%s\n%s\n' "$RAIL" "$RAIL" "$BOLD" "$code" "$RESET" "$RAIL"
                fi
            fi
            printf '\r%s %s%s%s %s\e[K' "$RAIL" "$ACC" "${FRAMES[i++ % 10]}" "$RESET" \
                "$([ -z "$code" ] && echo "asking GitHub for a code" || { [ -n "$opened" ] && echo "waiting for you to finish in the browser" || echo "press Enter to open GitHub"; })"
            key=x
            if IFS= read -rsn1 -t 0.1 key; then
                if [ -z "$key" ] && [ -n "$code" ]; then
                    setsid xdg-open "https://github.com/login/device" </dev/null >/dev/null 2>&1 9>&- &
                    opened=1
                fi
            elif [ $? -le 128 ]; then
                exit 130
            fi
        done
        printf '\e[?25h'
        rc=0; wait "$BG_PID" || rc=$?
        BG_PID=""
        [ "$rc" = 0 ] && return 0
        if [ -z "$code" ]; then problem="GitHub did not answer. Check the internet connection."
        else                    problem="That did not go through, or the code ran out."; fi
        step_draw "Sign in to GitHub" "Enter tries again with a new code" "$problem"
        ask
    done
}

step_open
LOGIN=""; ID=""; NEW_LOGIN=""
if [ -z "$ELSEWHERE" ]; then
    if [ -n "$FORCE_LOGIN" ]; then
        sign_in
    elif ! busy "GitHub" "checking your login" who; then
        # gh's own words for "no login" and "GitHub refused it"; anything else is the
        # network, and signing in again would not help.
        case "$OUT" in
            *"gh auth login"*|*401*|*"Bad credentials"*) sign_in; NEW_LOGIN=1 ;;
            *) die "GitHub did not answer. Check the internet connection." "$AGAIN" ;;
        esac
    fi
    busy "GitHub" "checking your login" who || die "Signed in, but GitHub did not answer." "$AGAIN"
    IFS=$'\t' read -r ID LOGIN <<<"$OUT"
    if [ -z "$FORCE_LOGIN" ] && [ -z "$NEW_LOGIN" ]; then
        pick "GitHub" "" 0 "Continue as $LOGIN" "Use another account"
        if [ "$PICKED" = 1 ]; then
            sign_in
            busy "GitHub" "checking your login" who || die "Signed in, but GitHub did not answer." "$AGAIN"
            IFS=$'\t' read -r ID LOGIN <<<"$OUT"
        fi
    fi
    step_close "GitHub" "signed in as $LOGIN"
fi

# ── who the commits are from ──────────────────────────────────────────────
# Both go up with every commit, so the address offered is GitHub's own stand-in, which
# hides the real one. Kept in ~/.gitconfig, which is not backed up either.
NAME="$(git -C "$DOTDIR" config user.name)"; MAIL="$(git -C "$DOTDIR" config user.email)"
if [ -z "$FORCE_LOGIN" ]; then
    step_open; problem=""; offer="${NAME:-$LOGIN}"
    while :; do
        step_draw "Name on your backups" "${offer:+Leave blank for $IT$offer$NOIT}" "$problem"
        ask; NAME="${REPLY:-$offer}"
        [ -z "$NAME" ] || break
        problem="A name is needed"
    done
    step_close "Name on your backups" "$NAME"

    step_open; problem=""; offer="$MAIL"; hint="${MAIL:+Leave blank for $IT$MAIL$NOIT}"
    if [ -z "$offer" ] && [ -n "$ID" ]; then
        # The braces keep backup_configs.sh from taking this line for somebody's address
        # and redacting it, which would break the copy a new computer installs.
        offer="${ID}+${LOGIN}@users.noreply.github.com"
        hint="Leave blank to keep yours hidden, with an address GitHub gives you"
    fi
    while :; do
        step_draw "Email on your backups" "$hint" "$problem"
        ask; MAIL="${REPLY:-$offer}"
        [[ "$MAIL" =~ ^[^[:space:]@]+@[^[:space:]@]+\.[^[:space:]@]+$ ]] && break
        problem="That is not an email address"
    done
    step_close "Email on your backups" "$MAIL"
fi

# ── the repo ──────────────────────────────────────────────────────────────
# A name for a branch that is not taken yet.
free_branch() {
    local n="$1" i=2
    while g show-ref -q --verify "refs/heads/$n"; do n="$1-$((i++))"; done
    printf '%s' "$n"
}
# Does this folder's history come from the clone the installer made?
from_installer() {
    local r
    for r in $(g for-each-ref --format='%(refname)' refs/remotes/installer); do
        g merge-base --is-ancestor "$r" HEAD 2>/dev/null && return 0
    done
    return 1
}
# attach owner/name <its default branch, or nothing when it is empty>
#
# A new repo starts with a history of its own, not the installer's. That is not
# tidiness: bootstrap.sh clones with --depth 1, and GitHub refuses a cut-off history
# in an empty repo ("shallow update not allowed"). The old branch stays under another
# name and the old address as the remote "installer".
attach() {
    local url="https://github.com/$1.git" theirs="$2" b depth=()
    if [ -e "$DOTDIR/.git" ]; then :; else git init -q -b main "$DOTDIR" 9>&- || return 1; fi
    g config hyprahaan.setup unfinished || return 1
    if g remote get-url origin >/dev/null 2>&1; then
        if g remote get-url installer >/dev/null 2>&1; then g remote remove origin
        else g remote rename origin installer >/dev/null 2>&1; fi || return 1
    fi
    b="$(g symbolic-ref -q --short HEAD)" || return 1
    if [ -n "$theirs" ]; then
        g rev-parse -q --verify HEAD >/dev/null || depth=(--depth 1)
        g fetch -q "${depth[@]}" "$url" "$theirs" || return 1
        if ! g merge-base --is-ancestor FETCH_HEAD HEAD 2>/dev/null; then
            # Their history, with this folder's files as changes on top of it. Files
            # only they have are put back, or the first backup would delete them.
            if g rev-parse -q --verify HEAD >/dev/null; then
                g branch -m "$b" "$(free_branch "before-$b")" || return 1
            fi
            g update-ref "refs/heads/$theirs" FETCH_HEAD &&
                g symbolic-ref HEAD "refs/heads/$theirs" && g reset -q || return 1
            g ls-files -d -z | g checkout-index -q -z --stdin || return 1
        fi
    elif g rev-parse -q --verify HEAD >/dev/null && from_installer; then
        case "$b" in installer-*) ;; *) g branch -m "$b" "$(free_branch "installer-$b")" || return 1 ;; esac
        g symbolic-ref HEAD "refs/heads/$(free_branch main)" || return 1
    fi
    g remote add origin "$url"
}
may_push() { gh api "repos/$SLUG" --jq '.permissions.push'; }
look_up()  { gh api "repos/$LOGIN/$1" --jq '.name'; }
# git is not connected to gh's login until the questions are over, so it is told here.
heads_of() { GIT_TERMINAL_PROMPT=0 git -c credential.helper= -c 'credential.helper=!gh auth git-credential' ls-remote --symref "https://github.com/$LOGIN/$1.git" HEAD 'refs/heads/*'; }
create()   { gh repo create "$LOGIN/$1" "$2" --description "My desktop configs"; }

REPO=""
if [ -z "$ELSEWHERE" ]; then
    step_open; keep=""
    if [ -n "$HAVE_REPO" ] && ! g symbolic-ref -q HEAD >/dev/null; then
        die "$SHOWN is not on a branch." "Run  git -C $SHOWN switch main  and open Backup again."
    fi
    if [ -n "$SLUG" ]; then
        if busy "Repository" "looking at $SLUG" may_push; then
            [ "$OUT" = true ] && keep=1
        else
            case "$OUT" in *404*|*"Not Found"*) ;; *) die "GitHub did not answer." "$AGAIN" ;; esac
        fi
        if [ -n "$keep" ] && [ -z "$FORCE_LOGIN" ]; then
            pick "Repository" "The place on GitHub your backup goes" 0 "Keep $SLUG" "Make a new one"
            [ "$PICKED" = 0 ] || keep=""
        fi
    fi
    problem=""; note=""; make=""; theirs=""; REPO=""
    while [ -z "$keep" ] && [ -z "$REPO" ]; do
        step_draw "Repository name" "The place on GitHub your backup goes. Leave blank for ${IT}dotfiles$NOIT" "$problem"
        ask; want="${REPLY:-dotfiles}"; want="${want// /-}"
        problem=""
        if ! [[ "$want" =~ ^[A-Za-z0-9._-]{1,100}$ ]] || [[ "$want" =~ ^\.\.?$ || "$want" == *.git ]]; then
            problem="Letters, digits, dots and dashes only"; continue
        fi
        theirs=""
        if busy "Repository name" "looking for $LOGIN/$want" look_up "$want" && [ "${OUT,,}" = "${want,,}" ]; then
            busy "Repository name" "looking inside $LOGIN/$want" heads_of "$want" || { problem="GitHub did not answer. Try again."; continue; }
            # Empty is what a setup stopped right after creating it leaves behind.
            if [ -n "$OUT" ]; then
                theirs="$(sed -nE 's#^ref: refs/heads/([^[:space:]]+)[[:space:]]+HEAD$#\1#p' <<<"$OUT")"
                [ -n "$theirs" ] || theirs="$(sed -nE 's#.*refs/heads/##p' <<<"$OUT" | head -1)"
                pick "$LOGIN/$want already has files in it" "Using it keeps them and adds this computer's configs on top" 0 "Another name" "Use it"
                [ "$PICKED" = 1 ] || continue
            fi
            note="already yours"
        else
            case "$OUT" in
                *404*|*"Not Found"*) ;;
                *) [ "${OUT,,}" = "${want,,}" ] || [[ "$OUT" =~ ^[A-Za-z0-9._-]+$ ]] || { problem="GitHub did not answer. Try again."; continue; } ;;
            esac
            pick "Who can see $LOGIN/$want?" "Private: only you. Public: anyone, and a new computer can install from it with one line." 0 "Private" "Public"
            note="$([ "$PICKED" = 0 ] && echo private || echo public)"
            make="--$note"; note="new, $note"
        fi
        REPO="$want"; SLUG="$LOGIN/$want"
    done
    step_close "Repository" "$SLUG${note:+ $DIM· $note$RESET}"
fi

# ── the first backup ──────────────────────────────────────────────────────
MSG="config backup $(date '+%Y-%m-%d %H:%M')"
if [ -z "$FORCE_LOGIN" ]; then
    step_open
    step_draw "Commit message" "Leave blank for $IT$MSG$NOIT"
    ask; MSG="${REPLY:-$MSG}"
    step_close "Commit message" "$MSG"
fi

# The same script the bar runs, saying how far it is on a pipe instead. The bar creeps
# towards the next stage's mark as BackupState's does: how long a copy or an upload
# takes cannot be known from here.
step_open
# Left by a power cut; config-backup.sh has the reason.
[ ! -d "$DOTDIR/.git" ] || find "$DOTDIR/.git" -name '*.lock' ! -newermt "@$(awk '/^btime/ {print $2}' /proc/stat)" -delete 2>/dev/null
if [ -z "$ELSEWHERE" ]; then
    # From here git gets the login from gh. Its entry replaces, for github.com only,
    # whatever other helper is set.
    busy "Backing up" "connecting git to GitHub" gh auth setup-git --hostname github.com \
        || die "git could not be connected to your GitHub login." "$AGAIN"
    if [ -n "$REPO" ]; then
        if [ -n "$make" ]; then
            busy "Backing up" "making $SLUG" create "$REPO" "$make" \
                || die "GitHub would not make $SLUG: $(tail -1 <<<"$OUT")" "$AGAIN"
        fi
        busy "Backing up" "getting $SHOWN ready" attach "$SLUG" "$theirs" \
            || die "$SHOWN could not be connected to it: $(tail -1 <<<"$OUT")" "$AGAIN"
    fi
fi
[ -n "$FORCE_LOGIN" ] || g config hyprahaan.setup unfinished
step_draw "Backing up" ""
printf '\e[?25l'
pct=0; to=400; label="Starting"; kind=""; detail=""; W=36; i=0
draw_bar() {
    local n=$(( pct * W / 10000 )) full rest
    printf -v full '%*s' "$n" ''; printf -v rest '%*s' "$((W - n))" ''
    printf '\e8\e[1B\r%s %s%s%s%s%s%s\e[K\n%s %s%s%s %s\e[K' "$RAIL" "$ACC" "${full// /━}" "$RESET" "$DIM" "${rest// /━}" "$RESET" \
        "$RAIL" "$ACC" "${FRAMES[i++ % 10]}" "$RESET" "$label"
}
[ -z "$NAME" ] || [ -z "$MAIL" ] || export GIT_AUTHOR_NAME="$NAME" GIT_AUTHOR_EMAIL="$MAIL" GIT_COMMITTER_NAME="$NAME" GIT_COMMITTER_EMAIL="$MAIL"
exec 8< <(BACKUP_REPORT=lines exec setsid "$HERE/config-backup.sh" "$MSG" 2>/dev/null 9>&-)
RUN_PID=$!
line=""
while :; do
    # A read that times out has already taken whatever part of the line was there, so
    # the parts are kept. Dropping them lost a "done" on a busy machine, and a backup
    # that had worked was called stopped.
    IFS= read -r -t 0.1 -u 8 part; rc=$?
    line+="$part"
    if [ "$rc" = 0 ]; then
        IFS=$'\t' read -r verb a b c <<<"$line"; line=""
        case "$verb" in
            step) [ "$pct" -ge $((a * 100)) ] || pct=$((a * 100)); to=$((b * 100)); label="$c" ;;
            done) kind="$a"; detail="$b"; break ;;
        esac
    elif [ "$rc" -le 128 ]; then
        break       # it ended without a word
    fi
    [ "$pct" -ge "$to" ] || pct=$(( pct + (to - pct) / 40 + 1 ))
    draw_bar
done
exec 8<&-
RUN_PID=""
printf '\e[?25h\e8\e[J'

# It is up: this is who commits from now on. For the whole computer when nothing was
# set, for this folder alone when something else was.
if [ "$kind" = ok ] || [ "$kind" = none ]; then
    for k in name email; do
        v="$NAME"; [ "$k" = name ] || v="$MAIL"
        if [ -z "$(git config --global "user.$k")" ]; then git config --global "user.$k" "$v"
        elif [ "$(g config "user.$k")" != "$v" ]; then g config "user.$k" "$v"; fi
    done
    g config --unset hyprahaan.setup
fi
said="Config backup set up successfully"
if [ -n "$FORCE_LOGIN" ]; then
    said="Signed in again, and your backup is up to date"
fi
case "$kind" in
    ok|none) printf '  %s◆ %s%s%s\n\n' "$ACC" "$BOLD" "$said" "$RESET" ;;
    *)       die "${detail:-The backup stopped before it finished.}" "$AGAIN" ;;
esac
# OSC 8, the terminal's own links: a click opens it.
if [ -n "$SLUG" ]; then
    printf '    %sGitHub repo:%s  \e]8;;%s\e\\\e[4m%s\e[24m\e]8;;\e\\\n' "$DIM" "$RESET" \
        "https://github.com/$SLUG" "https://github.com/$SLUG"
fi
wait_key
