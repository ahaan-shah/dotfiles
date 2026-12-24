#!/usr/bin/env bash
# term-ui.sh: the look of the terminal windows the settings menu opens (install,
# remove, update). Sourced by those scripts; run directly only by fzf, for the details
# beside a list (the end of this file).
#
# The drawing is webapp-install.sh's rail of steps: ◆ the live one, ◇ an answered one,
# ▲ a problem. The seven scripts here each had their own copy of a cyan banner, a
# 26-line fzf colour block and pacman's raw output; now they have this (Ahaan,
# 2026-12-24: "would it make it nicer? even the install/remove and all others").
#
# ── not gum ───────────────────────────────────────────────────────────────
# He asked for gum and it was tried first. gum 2.0.2's checklist ignores Space (tab and
# x work, a real Space does nothing: measured in tmux), and none of its lists can show a
# package's details beside it. What is left, a spinner and a yes/no, was already here.
#
# Colours are palette slots, so a new palette reaches an open window. Slot 2 is the
# accent; slot 1 is NOT red under pywal, so a problem is marked by its glyph.

shopt -s extglob
UI_HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
BOLD=$'\e[1m'; RESET=$'\e[0m'; DIM=$'\e[2m'; ACC=$'\e[32m'; INV=$'\e[7m'
RAIL="  $DIM│$RESET"
FRAMES=(⠋ ⠙ ⠹ ⠸ ⠼ ⠴ ⠦ ⠧ ⠇ ⠏)
UI_LOG=""; UI_PID=""; UI_KEEP=""; UI_TTY=""; UI_PTY=""; UI_ICON=""; UI_TITLE=""
# Survives the window, unlike UI_LOG: what a failed run said, for reading afterwards.
UI_KEPT="${XDG_CACHE_HOME:-$HOME/.cache}/term-ui.log"

_ui_cleanup() {
    trap '' INT TERM HUP
    # The window was closed with pacman going. It is under sudo and script and hears
    # nothing of that: it went on unseen, with the database locked (measured in a sandbox,
    # 2026-12-24). So it gets the same Ctrl+C, and time to put the lock away.
    if [ -n "$UI_PTY" ] && [ -n "$UI_PID" ]; then
        ( printf '\x03' >&7 ) 2>/dev/null
        for _ in {1..60}; do _ui_alive || break; sleep 0.05; done
    fi
    [ -z "$UI_KEEP" ] || kill "$UI_KEEP" 2>/dev/null
    [ -z "$UI_PID" ]  || kill "$UI_PID" 2>/dev/null
    [ -z "$UI_LOG" ]  || rm -f "$UI_LOG"
    [ -z "$UI_TTY" ]  || stty "$UI_TTY" 2>/dev/null
    printf '\e[?25h'
}

# ui_start icon title: once, first. 130 is "nothing happened": the settings menu closes
# the window on it without a word.
ui_start() {
    [ -t 0 ] && [ -t 1 ] || { echo "$(basename "$0") needs a terminal" >&2; exit 1; }
    UI_ICON="$1"; UI_TITLE="$2"; UI_LOG="$(mktemp)"; UI_TTY="$(stty -g)"
    trap _ui_cleanup EXIT
    trap 'exit 130' INT TERM HUP
    ui_title
}
ui_title() { printf '\e[2J\e[H\n  %s%s%s  %s%s\n\n' "$BOLD" "$ACC" "$UI_ICON" "$UI_TITLE" "$RESET"; }

# ── steps ─────────────────────────────────────────────────────────────────
# Room first, then the saved position, or a step near the bottom scrolls and the
# restore lands lines too low.
ui_open()  { printf '\n\n\n\n\n\n\n\n\e[8A\e7'; }
# ui_draw label [hint] [problem]
ui_draw() {
    printf '\e8\e[J  %s◆%s %s%s%s\n' "$ACC" "$RESET" "$BOLD" "$1" "$RESET"
    [ -z "${3:-}" ] || printf '%s %s▲%s %s\n' "$RAIL" "$ACC" "$RESET" "$3"
    [ -z "${2:-}" ] || printf '%s %s%s%s\n' "$RAIL" "$DIM" "$2" "$RESET"
}
# ui_close label [answer...]: the answers flow over as many lines as they need.
ui_close() {
    printf '\e8\e[J  %s◇ %s%s\n' "$DIM" "$1" "$RESET"; shift
    ui_flow "$@"; printf '%s\n' "$RAIL"
}
ui_erase() { printf '\e8\e[J'; }
ui_flow() {
    local w line="" cols; cols=$(tput cols); cols=$((cols - 8))
    for w in "$@"; do
        if [ -n "$line" ] && [ $((${#line} + ${#w} + 2)) -gt "$cols" ]; then
            printf '%s %s\n' "$RAIL" "$line"; line=""
        fi
        line+="${line:+  }$w"
    done
    [ -z "$line" ] || printf '%s %s\n' "$RAIL" "$line"
}
# The last thing on screen. Whoever opened the window waits for the key: the exit code
# has to be out before that, because EVE reads it (jarvis/tools_desktop.py).
ui_done() { printf '  %s◆%s %s%s%s\n' "$ACC" "$RESET" "$BOLD" "$1" "$RESET"; shift; ui_flow "$@"; }
ui_fail() {
    printf '  %s▲%s %s%s%s\n' "$ACC" "$RESET" "$BOLD" "$1" "$RESET"
    [ -z "${2:-}" ] || printf '    %s%s%s\n' "$DIM" "$2" "$RESET"
}

# ui_pick label hint start option...: arrow keys, Enter takes it; the index is in PICKED.
ui_pick() {
    local label="$1" hint="$2" key rest i line; PICKED="$3"; shift 3
    local -a opts=("$@")
    _ui_flush; printf '\e[?25l'
    while :; do
        ui_draw "$label" "$hint"
        line=""
        for i in "${!opts[@]}"; do
            if [ "$i" -eq "$PICKED" ]; then line+="$ACC$INV$BOLD ${opts[$i]} $RESET  "
            else                            line+="$DIM ${opts[$i]} $RESET  "; fi
        done
        printf '%s %s' "$RAIL" "$line"
        _ui_key || exit 130
        case "$KEY" in
            enter) break ;;
            esc) exit 130 ;;
            right|down|tab|l|j) PICKED=$(( (PICKED + 1) % ${#opts[@]} )) ;;
            left|up|h|k)        PICKED=$(( (PICKED + ${#opts[@]} - 1) % ${#opts[@]} )) ;;
        esac
    done
    printf '\e[?25h'
}
# Keys pressed while something was still running are not answers to what came up after it.
_ui_flush() { local _; while IFS= read -rsn1 -t 0.01 _; do :; done; }
_ui_key() {
    local rest=""
    IFS= read -rsn1 KEY || return 1
    if [ "$KEY" = $'\e' ]; then IFS= read -rsn2 -t 0.05 rest || true; KEY+="$rest"; fi
    case "$KEY" in
        '') KEY=enter ;; ' ') KEY=space ;; $'\t') KEY=tab ;; $'\e') KEY=esc ;;
        $'\e[A') KEY=up ;; $'\e[B') KEY=down ;; $'\e[C') KEY=right ;; $'\e[D') KEY=left ;;
        $'\e[5') KEY=pgup; IFS= read -rsn1 -t 0.05 rest || true ;;
        $'\e[6') KEY=pgdn; IFS= read -rsn1 -t 0.05 rest || true ;;
    esac
}

# ── the checklist ─────────────────────────────────────────────────────────
# ui_check label button 1|0: rows from UI_ITEM, a dim second column from UI_NOTE and a
# heading wherever UI_GROUP changes; 1 starts with everything checked. UI_ON[i] is 1
# for a checked row after it. Always the first step in a window: it takes the whole
# height below the title.
UI_ITEM=(); UI_NOTE=(); UI_GROUP=(); UI_ON=()
ui_check() {
    local label="$1" button="$2" n=${#UI_ITEM[@]} i cur=0 top=0 on=0 focus=list problem="" w=0
    local rows cols view r line note mark all go last="" out W dash
    local -a flat=() at=()
    for ((i = 0; i < n; i++)); do
        UI_ON[i]=$3
        [ ${#UI_ITEM[i]} -le "$w" ] || w=${#UI_ITEM[i]}
        if [ "${UI_GROUP[i]:-}" != "$last" ]; then
            [ ${#flat[@]} -eq 0 ] || flat+=("gap")
            last="${UI_GROUP[i]}"; flat+=("=$last")
        fi
        at[i]=${#flat[@]}; flat+=("$i")
    done
    [ "$w" -le 44 ] || w=44
    _ui_flush; printf '\e7\e[?25l'
    while :; do
        read -r rows cols < <(stty size)
        view=$((rows - 9)); [ "$view" -ge 3 ] || view=3
        [ "$view" -le ${#flat[@]} ] || view=${#flat[@]}
        W=$((cols - 6)); [ "$W" -le 100 ] || W=100
        # The heading above the first row stays in sight with it.
        r=${at[cur]}; [ "$cur" -gt 0 ] || r=0
        [ "$r" -ge "$top" ] || top=$r
        [ "${at[cur]}" -lt $((top + view)) ] || top=$((at[cur] - view + 1))
        on=0; for ((i = 0; i < n; i++)); do on=$((on + UI_ON[i])); done
        printf -v dash '%*s' $((W - ${#label} - ${#on} - ${#n} - 11)) ''
        printf -v out '\e8  %s╭─ %s%s %s%s %s%s of %s %s─╮%s\e[K\n' "$DIM" "$RESET$ACC" "$label" "$RESET$DIM" "${dash// /─}" \
            "$RESET" "$on" "$n" "$DIM" "$RESET"
        for ((r = top; r < top + view && r < ${#flat[@]}; r++)); do
            i=${flat[r]}
            case "$i" in
                gap) printf -v line '%*s' "$W" '' ;;
                =*)  printf -v line '   %s%-*s%s' "$DIM" $((W - 3)) "${i#=}" "$RESET" ;;
                *)   mark="$DIM󰄱$RESET"; [ "${UI_ON[i]}" = 0 ] || mark="${ACC}󰄲$RESET"
                     printf -v line '%-*s' "$w" "${UI_ITEM[i]:0:w}"
                     if [ "$focus" = list ] && [ "$i" = "$cur" ]; then line=" $ACC▌$RESET $mark $BOLD$line$RESET"
                     elif [ "${UI_ON[i]}" = 0 ]; then line="   $mark $DIM$line$RESET"
                     else line="   $mark $line"; fi
                     # Padded by hand: printf counts the bytes of a note with an accent in it.
                     note="${UI_NOTE[i]:0:$((W > w + 8 ? W - w - 8 : 0))}"
                     printf -v dash '%*s' $((W - w - 7 - ${#note})) ''
                     line+="  $DIM$note$RESET$dash" ;;
            esac
            out+="  $DIM│$RESET$line$DIM│$RESET"$'\e[K\n'
        done
        all=" Check all "; [ "$on" -lt "$n" ] || all=" Uncheck all "
        go=" $button $on "
        case "$focus" in
            all) line="$ACC$INV$BOLD$all$RESET  $DIM$go$RESET" ;;
            *)   line="$DIM$all$RESET  $ACC$INV$BOLD$go$RESET" ;;     # Enter presses it from the list too
        esac
        printf -v dash '%*s' "$W" ''
        printf '%s  %s╰%s╯%s\e[K\n   %s%s\e[K\n\e[K\n  %sspace check   a all   enter %s   esc close%s\e[J' \
            "$out" "$DIM" "${dash// /─}" "$RESET" "$line" "${problem:+   $ACC▲$RESET $problem}" "$DIM" "${button,,}" "$RESET"
        _ui_key || exit 130
        problem=""
        case "$KEY" in
            up|k)   if [ "$focus" != list ]; then focus=list; elif [ "$cur" -gt 0 ]; then cur=$((cur - 1)); fi ;;
            down|j) if [ "$focus" = list ]; then
                        if [ "$cur" -lt $((n - 1)) ]; then cur=$((cur + 1)); else focus=go; fi
                    fi ;;
            pgup)   focus=list; cur=$((cur > view ? cur - view : 0)) ;;
            pgdn)   focus=list; cur=$((cur + view < n ? cur + view : n - 1)) ;;
            left)   [ "$focus" = list ] || focus=all ;;
            right)  [ "$focus" = list ] || focus=go ;;
            tab)    case "$focus" in list) focus=all ;; all) focus=go ;; *) focus=list ;; esac ;;
            esc)    exit 130 ;;
            space|enter|a)
                if [ "$KEY" = a ] || [ "$focus" = all ]; then
                    r=1; [ "$on" -lt "$n" ] || r=0
                    for ((i = 0; i < n; i++)); do UI_ON[i]=$r; done
                elif [ "$KEY" = space ] && [ "$focus" = list ]; then UI_ON[cur]=$((1 - UI_ON[cur]))
                elif [ "$on" -gt 0 ]; then break
                else problem="Nothing is checked"; fi ;;
        esac
    done
    printf '\e[?25h'; ui_erase
}

# ── the searchable list ───────────────────────────────────────────────────
# ui_search button what details field fzf-args...: rows on stdin, picks on stdout. Four
# boxes: search, the list (called `what`), what is checked so far, and the details
# (`details` is a kind _ui_info knows). It was one bare column with a line down the middle
# until Ahaan saw it on the full package list: "these look bad, give em some structure"
# (2026-12-24). The checked box is also the only place a pick from an earlier search is
# still in sight.
# fzf, for lists of thousands. It is given the height below the title and not the whole
# screen, so the title never moves.
# change:first: tab steps down a row and fzf keeps that row through the next search, so
# the second thing searched for had its SECOND match checked.
ui_search() {
    local button="$1" what="$2" kind="$3" field="$4" rows; shift 4
    read -r rows _ < <(stty size </dev/tty)
    # The keys, under the boxes and in the same place as in the other windows. fzf starts
    # by clearing what is below it, so they are written once it is up (start:).
    fzf --height=$((rows - 5)) --multi --layout=reverse --margin=0,2 --cycle --ellipsis=… --no-separator --no-scrollbar \
        --prompt=' ' --pointer='▌' --marker='󰄲 ' --gutter=' ' --highlight-line \
        --info=inline-right --info-command='printf "%s " "$FZF_MATCH_COUNT"' \
        --input-border=rounded --input-label=' Search ' --input-label-pos=3 \
        --list-border=rounded --list-label=" $what " --list-label-pos=3 --wrap-sign='' \
        --footer-border=rounded --footer-label=' Checked ' --footer-label-pos=3 --footer='nothing yet' \
        --bind "multi:transform-footer:[ \"\$FZF_SELECT_COUNT\" -gt 0 ] || { echo 'nothing yet'; exit; }; for i in {+1}; do printf '%s  ' \"\${i%%  *}\"; done" \
        --bind "start,load,resize:execute-silent:sleep 0.05; printf '\\e7\\e[%d;1H  \\e[2mtab check   enter $button   esc close\\e[0m\\e8' $rows >/dev/tty" \
        --color='16,fg:-1,bg:-1,fg+:-1:bold,bg+:-1,hl:2,hl+:2,prompt:2,pointer:2,marker:2,spinner:2,info:8' \
        --color='footer:-1,border:8,label:2,gutter:-1,query:-1:regular,preview-fg:-1,preview-bg:-1' \
        --with-shell='bash -c' --preview "bash $(printf %q "$UI_HERE/term-ui.sh") info $kind {$field}" \
        --preview-window='right,50%,border-rounded,wrap' --preview-label=' Details ' --preview-label-pos=3 \
        --bind 'change:first,alt-p:toggle-preview,alt-up:preview-up,alt-down:preview-down' \
        --bind 'alt-d:preview-half-page-down,alt-u:preview-half-page-up' "$@"
}

# ── root ──────────────────────────────────────────────────────────────────
# One password, asked by sudo itself and never seen here. The step leaves no trace, and
# is skipped while an earlier password still counts. The refresher is for AUR builds:
# yay reaches its own sudo minutes or an hour in, exactly when nobody is at the keyboard.
ui_sudo() {
    if ! sudo -nv 2>/dev/null; then
        ui_open; ui_draw "Password"
        sudo -v -p "$RAIL$ACC › $RESET" || { ui_erase; ui_fail "That password did not work" "Nothing was changed."; exit 1; }
        ui_erase
    fi
    ( while kill -0 "$$" 2>/dev/null; do sudo -n true; sleep 60; done ) </dev/null >/dev/null 2>&1 &
    UI_KEEP=$!
}

# ── running things ────────────────────────────────────────────────────────
# Alive, by /proc and not kill -0: that is refused for sudo, which runs as root, and
# reads as "finished".
_ui_alive() { [ -d "/proc/$UI_PID" ]; }

# ui_busy label text command...: a spinner; the output is in OUT after.
ui_busy() {
    local label="$1" text="$2" i=0 rc=0; shift 2
    "$@" </dev/null >"$UI_LOG" 2>&1 &
    UI_PID=$!
    ui_draw "$label"; printf '\e[?25l'; stty -echo
    while _ui_alive; do
        printf '\r%s %s%s%s %s' "$RAIL" "$ACC" "${FRAMES[i++ % 10]}" "$RESET" "$text"
        sleep 0.08
    done
    stty echo; printf '\e[?25h'
    wait "$UI_PID" || rc=$?
    UI_PID=""; OUT="$(cat "$UI_LOG")"
    return "$rc"
}

# ui_run label reader pty|plain command...: the command's output goes to UI_LOG and
# `reader` turns each line of it into UI_PCT (of 10000, or -1 for no bar) and UI_SAID.
#
# pty: the command runs under `script`, because pacman and flatpak only report how far
# they are to a terminal. script's own output is the log, not a file it opens: as root it
# may not open one of ours in /tmp (fs.protected_regular).
# plain: for yay, which calls sudo itself. sudo's ticket is per terminal, so in a pty of
# its own the password would be asked for again (2026-09-30).
#
# Ctrl+C arrives here as a key, and is typed on into the pty, so pacman stops the way it
# does in a terminal: cleanly, lock released. Without a pty it is sent as the signal.
# The keys are unset (intr undef) rather than signals turned off (-isig), because every
# `read -n1` turns those back on: Ctrl+C then hit sudo, script and this at once, and the
# window closed with pacman still going.
ui_run() {
    local label="$1" reader="$2" how="$3" rec rest="" rc=0 i=0 key end=$'\r' stopped="" W=44 n full empty
    local shown=0 start=$SECONDS t over=""; shift 3
    UI_PCT=-1; UI_SAID="getting ready"; UI_LAST=""; UI_PHASE=""; UI_ONE=1
    [ "$how" = pty ] || end=$'\n'
    : >"$UI_LOG"
    stty -echo intr undef quit undef susp undef
    exec 7> >(exec "$@" >"$UI_LOG" 2>&1)
    UI_PID=$!; [ "$how" != pty ] || UI_PTY=1
    exec 6<"$UI_LOG"
    ui_open; ui_draw "$label"; printf '\e[?25l'
    while :; do
        _ui_alive || over=1
        while IFS= read -r -d "$end" rec <&6; do "$reader" "$rest$rec"; rest=""; done
        rest+="$rec"
        [ -z "$over" ] || break
        [ -z "$stopped" ] || UI_SAID="stopping"
        if [ "$UI_PCT" -ge 0 ]; then
            # Eased, or fifty small packages make it jump.
            [ "$shown" -ge "$UI_PCT" ] || shown=$((shown + (UI_PCT - shown + 2) / 3))
            n=$((shown * W / 10000))
            printf -v full '%*s' "$n" ''; printf -v empty '%*s' "$((W - n))" ''
            printf '\e8\e[1B\r%s %s%s%s%s%s%s %3d%%\e[K\n%s %s%s%s %s\e[K' "$RAIL" "$ACC" "${full// /━}" "$RESET" \
                "$DIM" "${empty// /━}" "$RESET" "$((shown / 100))" "$RAIL" "$ACC" "${FRAMES[i++ % 10]}" "$RESET" "$UI_SAID"
        else
            t=$((SECONDS - start)); n=$(($(tput cols) - 8))
            printf '\e8\e[1B\r%s %s%s%s %s  %s%d:%02d%s\e[K\n%s %s%s%s\e[K' "$RAIL" "$ACC" "${FRAMES[i++ % 10]}" "$RESET" \
                "$UI_SAID" "$DIM" $((t / 60)) $((t % 60)) "$RESET" "$RAIL" "$DIM" "${UI_LAST:0:n}" "$RESET"
        fi
        if IFS= read -rsn1 -t 0.1 key; then
            if [ "$key" = $'\x03' ]; then
                stopped=1
                if [ "$how" = pty ]; then ( printf '\x03' >&7 ) 2>/dev/null
                else trap : INT; kill -INT 0; trap 'exit 130' INT; fi
            fi
        elif [ $? -le 128 ]; then
            exit 130        # the window is gone
        fi
    done
    exec 7>&- 6<&-
    wait "$UI_PID" || rc=$?
    UI_PID=""; UI_PTY=""
    stty "$UI_TTY"; printf '\e[?25h'; ui_erase
    [ -z "$stopped" ] || [ "$rc" = 0 ] || exit 130
    return "$rc"
}
_ui_plain() { REPLY="${1//$'\e['*([0-9;?])[A-Za-z]/}"; REPLY="${REPLY##*([[:space:]])}"; }
_ui_clean() { sed 's/\r$//; s/.*\r//; s/\x1b\[[0-9;?]*[A-Za-z]//g' "$UI_LOG"; }

# What went wrong, from the output nobody saw: the lines that say so, or the last few.
ui_why() {
    local why
    mkdir -p "$(dirname "$UI_KEPT")"; _ui_clean > "$UI_KEPT"
    # makepkg's own error only says that the build failed. The compiler's is above it.
    why="$(grep -aE -m1 -B5 '^==> ERROR' "$UI_KEPT")"
    [ -n "$why" ] || why="$(grep -aE '^(error|Error|fatal)|^:: .*(breaks dependency|are in conflict|required by)|not find all required| exists in filesystem' "$UI_KEPT" \
        | grep -avE 'failed to (prepare|commit) transaction|target not found:$' | awk '!seen[$0]++' | head -8)"
    # Offline, every mirror says so for every package: 24 lines for four small ones.
    if [ "$(grep -c 'failed retrieving file' <<<"$why")" -gt 2 ]; then
        why="The download failed. Check the internet connection."
    fi
    [ -n "$why" ] || why="$(grep -av '^[[:space:]]*$' "$UI_KEPT" | tail -6)"
    ui_fail "$1"
    printf '%s\n' "$why" | fold -s -w $(($(tput cols) - 8)) | sed "s/^/    $DIM/; s/\$/$RESET/"
    printf '\n    %sAll of it: %s%s\n' "$DIM" "${UI_KEPT/#"$HOME"/\~}" "$RESET"
}

# ── reading pacman, yay and flatpak ───────────────────────────────────────
# pacman, line by line as recorded 2026-12-24. Downloading is the first 55%, its own checks
# up to 60, the packages up to 92 and the hooks the rest: a kernel's are the slow part of
# an update, so they are named.
_read_pacman() {
    local a b what p=100 at=-1
    _ui_plain "$1"; REPLY="${REPLY%%*([[:space:]])}"
    case "$REPLY" in
        ::*Retrieving*)  UI_PHASE=get;   at=0;    UI_SAID="downloading" ;;
        ::*Processing*)  UI_PHASE=do;    at=6000 ;;
        ::*pre-trans*)   UI_PHASE=pre ;;
        ::*post-trans*)  UI_PHASE=after; at=9200 ;;
    esac
    [[ $REPLY =~ ([0-9]+)%$ ]] && p=${BASH_REMATCH[1]}
    if [[ $REPLY =~ ^\(\ *([0-9]+)/([0-9]+)\)\ (.*)$ ]]; then
        a=${BASH_REMATCH[1]}; b=${BASH_REMATCH[2]}; what="${BASH_REMATCH[3]%%  *}"; what="${what%% \[*}"; what="${what%...}"
        [ "$b" -gt 0 ] || return 0
        case "$UI_PHASE:$what" in
            pre:*)   UI_SAID="${what,}" ;;
            after:*) at=$((9200 + 800 * a / b)); UI_SAID="${what,}" ;;
            *:checking*|*:loading*) at=$((5500 + 500 * a / b)); UI_SAID="checking" ;;
            *)       UI_PHASE=do; [ "$a" -gt 0 ] || a=1
                     at=$((6000 + 3200 * ((a - 1) * 100 + p) / (b * 100))); UI_SAID="$what" ;;
        esac
    elif [ "$UI_PHASE" = get ] && [[ $REPLY == *% ]]; then
        a=""; [[ $REPLY =~ ([0-9.]+\ +[KMG]iB/s) ]] && a="  $DIM${BASH_REMATCH[1]}$RESET"
        # One package has no Total line, so its own counts.
        [[ $REPLY != Total* ]] || UI_ONE=0
        if [ "$UI_ONE" = 1 ] || [[ $REPLY == Total* ]]; then at=$((55 * p)); UI_SAID="downloading$a"; fi
    fi
    [ "$at" -le "$UI_PCT" ] || UI_PCT=$at
}
_read_yay() {
    _ui_plain "$1"
    [ -n "$REPLY" ] || return 0
    UI_LAST="${REPLY##*$'\r'}"
    case "$REPLY" in
        "==> Making package: "*) UI_PHASE="${REPLY#*: }"; UI_PHASE="${UI_PHASE%% *}"; UI_SAID="getting $UI_PHASE" ;;
        "==> Starting build"*)   UI_SAID="building $UI_PHASE" ;;
        "==> Creating package"*) UI_SAID="packing $UI_PHASE" ;;
        installing\ *...|upgrading\ *...|removing\ *...|reinstalling\ *...) UI_SAID="${REPLY%...}" ;;
    esac
}
# "Installing 2/3… ████ 45%  3.2 MB/s"; with one thing to do there is no 2/3.
_read_flatpak() {
    local a=1 b=1 at
    _ui_plain "$1"
    [[ $REPLY =~ ^(Installing|Updating|Uninstalling)\ ?(([0-9]+)/([0-9]+))? ]] || return 0
    [ -z "${BASH_REMATCH[2]}" ] || { a=${BASH_REMATCH[3]}; b=${BASH_REMATCH[4]}; }
    UI_SAID="${BASH_REMATCH[1],,}"; [ "$b" = 1 ] || UI_SAID+=" $a of $b"
    [[ $REPLY =~ ([0-9]+)% ]] || return 0
    at=$((10000 * ((a - 1) * 100 + BASH_REMATCH[1]) / (b * 100)))
    [ "$at" -le "$UI_PCT" ] || UI_PCT=$at
}

# C.UTF-8 for output the readers above can match. Not plain C: pacman then cannot name
# files with accents in them. --default-signal: bash starts anything in the background
# deaf to Ctrl+C, and that is inherited all the way down.
_root_pty() { UI_CMD=(sudo -n env --default-signal=INT,QUIT SHELL=/bin/sh script -qefc "stty cols 160; LC_ALL=C.UTF-8 $(printf '%q ' "$@")" /dev/null); }
_own_pty()  { UI_CMD=(env --default-signal=INT,QUIT SHELL=/bin/sh script -qefc "stty cols 160; LC_ALL=C.UTF-8 $(printf '%q ' "$@")" /dev/null); }

# ── install without questions, except for a conflict ──────────────────────
# Ahaan, 2026-09-30: "I want just to input password and it does the install. Only ask
# y/n for conflicts removal." pacman cannot be told that: --noconfirm answers EVERY
# question with its default, and "A and B are in conflict. Remove B? [y/N]" defaults to
# No, so it aborts having changed nothing. So two passes. When the first stops there, what
# it refused to remove is read out of its output and asked about ONCE; yes runs it again
# with --ask 4, pacman's (undocumented) bitmask of questions whose default is turned
# round under --noconfirm. 4 is ALPM_QUESTION_CONFLICT_PKG and nothing else.
# Measured in a fake root (`unshare -r pacman --dbpath <copy> --root <scratch>`),
# zathura-pdf-poppler over zathura-pdf-mupdf: rc 1 with the question, then rc 0.
#
# yay hands the install to pacman, so its question is the same one, word for word, and it
# passes --ask on (yay 13.0.1). A second pass does not rebuild. The --answer* flags keep
# yay's own menus out.
#
# ui_pacman label args... / ui_yay label args...: 0 done, 1 failed (ui_why says why),
# 2 the conflict was answered with no.
ui_pacman() { local l="$1"; shift; _ui_two_pass "$l" pacman "$@"; }
ui_yay()    { local l="$1"; shift; _ui_two_pass "$l" yay --answerclean None --answerdiff None --answeredit None "$@"; }
_ui_two_pass() {
    local label="$1" tool="$2" ask; shift 2
    local -a doomed
    for ask in "" 4; do
        if [ "$tool" = pacman ]; then
            _root_pty pacman --noconfirm ${ask:+--ask 4} "$@"
            ui_run "$label" _read_pacman pty "${UI_CMD[@]}" && return 0
        else
            ui_run "$label" _read_yay plain env --default-signal=INT,QUIT LC_ALL=C.UTF-8 \
                yay --noconfirm ${ask:+--ask 4} "$@" && return 0
        fi
        [ -z "$ask" ] || return 1
        mapfile -t doomed < <(_ui_clean | grep -aoP 'Remove \K[^?]+(?=\? \[y/N\])' | sort -u)
        [ ${#doomed[@]} -gt 0 ] || return 1
        ui_open
        ui_pick "This cannot be installed next to ${doomed[*]}" "" 0 "Cancel" "Remove ${doomed[*]}"
        ui_erase
        [ "$PICKED" = 1 ] || return 2
    done
}

# ── the details beside a list ─────────────────────────────────────────────
# `term-ui.sh info <kind> <name>`, run by fzf for the row the cursor is on. The few
# fields that help choose, not pacman's twenty.
_ui_info() {
    local kind="$1" name="$2" keep
    case "$kind" in
        repo)      keep="Version|Repository=From|Download Size=Download|Installed Size=On disk|URL=Website|Depends On=Needs|Optional Deps=Optional"; set -- pacman -Si "$name" ;;
        aur)       keep="Version|Votes|Last Modified=Updated|Maintainer|Out-of-date=Out of date|URL=Website|AUR URL=AUR page|Depends On=Needs|Make Deps=To build"; set -- yay -Si "$name" ;;
        installed) keep="Version|Installed Size=On disk|Install Date=Installed|Required By=Needed by|Optional For=Optional for|URL=Website|Depends On=Needs"; set -- pacman -Qi "$name" ;;
        flathub)   keep="Version|License|Download Size=Download|Installed Size=On disk|Runtime|Date=Updated"; set -- flatpak remote-info flathub "$name" ;;
    esac
    LC_ALL=C.UTF-8 "$@" 2>/dev/null | awk -v keep="$keep" -v name="$name" -v w="${FZF_PREVIEW_COLUMNS:-60}" \
        -v b="$BOLD" -v d="$DIM" -v a="$ACC" -v r="$RESET" '
        BEGIN { fields = split(keep, order, /\|/)
                for (i = 1; i <= fields; i++) { n = split(order[i], part, /=/); order[i] = part[1]; label[part[1]] = part[n] } }
        function put(k, v,   n, i, part) {
            n = split(v, part, /\n/)
            for (i = 1; i <= n; i++) wrap(i == 1 ? k : "", part[i])
        }
        function wrap(k, v,   n, i, word, line, first) {
            n = split(v, word, /[ \t]+/); line = ""; first = 1
            for (i = 1; i <= n + 1; i++) {
                if (i > n || length(line) + length(word[i]) + 16 > w) {
                    if (line != "") { printf " %s%-13s%s%s\n", d, first ? k : "", r, line; first = 0 }
                    line = ""
                }
                if (i <= n) line = line (line == "" ? "" : " ") word[i]
            }
        }
        function flush() {
            if (key == "Description") about = val
            else if (val != "None" && val != "" && !(key == "Out-of-date" && val == "No")) field[key] = val
        }
        # flatpak starts with "Name - what it is", before any field.
        !key && NF && !/^ *[A-Z][A-Za-z -]*:/ && !/ : / { i = index($0, " - "); if (i) about = substr($0, i + 3); next }
        match($0, /^ *[A-Z][A-Za-z -]* *: /) && !/^ {20,}[a-z]/ {
            flush(); key = substr($0, 1, RLENGTH - 2); gsub(/^ +| +$/, "", key); val = substr($0, RLENGTH + 1); next }
        { sub(/^ +/, ""); if ($0 != "") val = val (key == "Optional Deps" ? "\n" : " ") $0 }
        END { flush(); printf " %s%s%s%s\n", b, a, name, r
              n = split(about, word, / /); line = ""
              for (i = 1; i <= n; i++) { if (length(line) + length(word[i]) + 3 > w) { print " " line; line = "" } line = line (line == "" ? "" : " ") word[i] }
              if (line != "") print " " line
              line = sprintf("%*s", w - 2, ""); gsub(/ /, "─", line); print " " d line r
              for (i = 1; i <= fields; i++) if (order[i] in field) put(label[order[i]], field[order[i]]) }'
}
if [ "${BASH_SOURCE[0]}" = "$0" ] && [ "${1:-}" = info ]; then _ui_info "$2" "$3"; fi
