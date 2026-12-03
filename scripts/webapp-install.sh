#!/usr/bin/env bash
# webapp-install.sh — turn a URL into a first-class desktop app: its own
# launcher entry, its own icon, its own window (no tabs, no browser chrome),
# and its own entry in finder and the dock.
#
# Modelled on Omarchy's omarchy-webapp-install, but writing the exact
# .desktop shape the eighteen webapps already in ~/.local/share/applications
# use, so a new one is indistinguishable from the hand-written ones.
#
# Run from a terminal (finder's settings menu opens one for it) — it is a form,
# not a picker, and needs a tty to read the answers.
#
# ── StartupWMClass is the load-bearing line ───────────────────────────────
# Without it the window belongs to "chromium" as far as the compositor is
# concerned: the dock groups every webapp under the browser icon, Alt-Tab
# labels them all "Chromium", and hyprland.lua's browsers-float rule resizes
# them like a browser window. Chromium derives the class from the URL in a
# fixed way, reproduced here and verified against the existing entries:
#
#     https://web.whatsapp.com   ->  chrome-web.whatsapp.com__-Default
#     https://claude.ai/new      ->  chrome-claude.ai__new-Default
#
# i.e.  chrome- <host> __ <path with / as _> -Default.
#
# Brave builds it the same way under its own prefix — youtube.desktop, the one
# Brave web app, carries brave-www.youtube.com__-Default — so the prefix follows
# whichever browser the switch below lands on.

set -euo pipefail

APPDIR="$HOME/.local/share/applications"
ICONDIR="$HOME/.local/share/icons/webapps"

# ── the form's drawing ────────────────────────────────────────────────────
# A vertical rail of steps (2026-11-25, Ahaan: "so visually bad"). The live
# step is ◆ with its hint under it; once answered it is redrawn in place as ◇
# plus the answer, so what is left on screen is the answers and not the
# instructions, the curl errors and the retries that led to them.
#
# Colours are palette slots, so kitty's pywal theme decides them; slot 2 is the
# accent the fzf pickers use. Slot 1 is NOT red under pywal, so a problem is
# marked by its glyph rather than by a colour.
#
# With stdin or stdout not a tty (a harness piping answers in) nothing moves
# the cursor, and the prompts take the same answers in the same order.
TTY=""
[ -t 0 ] && [ -t 1 ] && TTY=1
if [ -n "$TTY" ]; then
    BOLD=$'\e[1m'; RESET=$'\e[0m'; DIM=$'\e[2m'; ACC=$'\e[32m'; INV=$'\e[7m'
else
    BOLD=""; RESET=""; DIM=""; ACC=""; INV=""
fi
RAIL="  $DIM│$RESET"
CURL_PID=""; TMP_ICON=""

cleanup() {
    [ -z "$CURL_PID" ] || kill "$CURL_PID" 2>/dev/null || true
    [ -z "$TMP_ICON" ] || rm -f "$TMP_ICON"
    [ -z "$TTY" ] || printf '\e[?25h'
}
trap cleanup EXIT
trap 'exit 130' INT TERM HUP

wait_key() {
    [ -n "$TTY" ] || return 0
    printf '\n  %spress any key to close%s\e[?25l' "$DIM" "$RESET"
    read -rsn1 _ || true
    printf '\e[?25h\n'
}

# The window closes with the script, so a message that does not wait for a key
# is never seen.
die() { printf '\n  %s▲%s %s\n' "$ACC" "$RESET" "$*" >&2; wait_key; exit 1; }

# step_open starts a step: room first, then the saved position (DECSC). Without
# the room, a step near the bottom scrolls, and the restore lands lines too low.
step_open() {
    [ -n "$TTY" ] || return 0
    printf '\n\n\n\n\n\n\n\e[7A\e7'
}
# step_draw label hint [problem] — (re)draws the live step from that position.
step_draw() {
    if [ -n "$TTY" ]; then printf '\e8\e[J'; fi
    printf '  %s◆%s %s%s%s\n' "$ACC" "$RESET" "$BOLD" "$1" "$RESET"
    [ -z "${3:-}" ] || printf '%s %s▲%s %s\n' "$RAIL" "$ACC" "$RESET" "$3"
    [ -z "$2" ]     || printf '%s %s%s%s\n' "$RAIL" "$DIM" "$2" "$RESET"
}
# step_close label answer
step_close() {
    if [ -n "$TTY" ]; then printf '\e8\e[J'; fi
    printf '  %s◇ %s%s\n%s %s\n%s\n' "$DIM" "$1" "$RESET" "$RAIL" "$2" "$RAIL"
}

# Readline for the typed answers, so the arrow keys edit and Tab completes a
# path. menu-complete cycles in place: the stock listing prints below the line
# and scrolls the saved position away. \001/\002 keep the colours out of
# readline's width sum.
if [ -n "$TTY" ]; then
    bind 'TAB:menu-complete' 2>/dev/null || true
    bind 'set bell-style none' 2>/dev/null || true
fi
ask() {
    REPLY=""
    if [ -n "$TTY" ]; then
        read -rep "  "$'\001'"$DIM"$'\002│\001'"$RESET$ACC"$'\002 › \001'"$RESET"$'\002' REPLY
    else
        read -r REPLY
    fi
}

# pick label start option… — a row driven by the arrow keys (←/→, ↑/↓, hjkl,
# Tab); Enter takes it. Leaves the index in PICKED. Needs a tty.
pick() {
    local label="$1" key rest i line; PICKED="$2"; shift 2
    local -a opts=("$@")
    printf '\e[?25l'
    while :; do
        step_draw "$label" ""
        line=""
        for i in "${!opts[@]}"; do
            if [ "$i" -eq "$PICKED" ]; then line+="$ACC$INV$BOLD ${opts[$i]} $RESET  "
            else                            line+="$DIM ${opts[$i]} $RESET  "; fi
        done
        printf '%s %s' "$RAIL" "$line"
        IFS= read -rsn1 key || exit 1
        if [ "$key" = $'\e' ]; then
            # The rest of an arrow's escape sequence is already buffered; a
            # bare Esc has nothing after it and the timeout just expires.
            IFS= read -rsn2 -t 0.05 rest || rest=""
            key+="$rest"
        fi
        case "$key" in
            "") break ;;                                    # Enter
            $'\e[C'|$'\e[B'|$'\t'|l|j) PICKED=$(( (PICKED + 1) % ${#opts[@]} )) ;;
            $'\e[D'|$'\e[A'|h|k) PICKED=$(( (PICKED + ${#opts[@]} - 1) % ${#opts[@]} )) ;;
        esac
    done
    printf '\e[?25h'
}

# The browser that gets --app=. Chromium-family only: --app is a Chromium flag,
# and Firefox-family browsers (zen, librewolf) have no equivalent — asking zen
# for --app just opens a normal tabbed window, which defeats the whole point.
# So the configured default browser is used when it can do the job, and
# chromium is the fallback when it cannot.
pick_browser() {
    local configured cmd
    configured="$("$(dirname -- "${BASH_SOURCE[0]}")/ui-prefs.sh" get DEFAULT_BROWSER 2>/dev/null || true)"
    # The stored value comes from a .desktop Exec line, so it may be a bare name
    # ("brave") or an absolute path ("/usr/bin/chromium"). Match on the basename.
    cmd="${configured%% *}"
    case "$(basename -- "${cmd:-none}")" in
        chromium|chrome|google-chrome|google-chrome-stable|brave|brave-browser|vivaldi|vivaldi-stable|microsoft-edge)
            printf '%s' "$cmd"; return ;;
    esac
    command -v chromium >/dev/null && { printf 'chromium'; return; }
    command -v google-chrome-stable >/dev/null && { printf 'google-chrome-stable'; return; }
    command -v brave >/dev/null && { printf 'brave'; return; }
    die "no Chromium-family browser found — a web app needs --app, which only Chromium provides"
}

# Only Chromium and Brave are offered — they are the two installed here, and
# each needs its own class prefix (see the header). The configured default
# browser decides where the switch starts, so Enter alone takes it.
#
# No prompt at all when there is nothing to choose: only one of the two
# installed, or no tty (a test harness piping answers in has no arrow keys, and
# the extra line would shift every answer after it). Sets BROWSER.
choose_browser() {
    local -a opts=() names=()
    command -v chromium >/dev/null && opts+=(chromium) && names+=(Chromium)
    command -v brave    >/dev/null && opts+=(brave)    && names+=(Brave)
    # Neither: pick_browser's own fallback chain and its die.
    [ "${#opts[@]}" -gt 0 ] || { BROWSER="$(pick_browser)"; return; }

    local sel=0 i def
    def="$(basename -- "$(pick_browser)")"
    for i in "${!opts[@]}"; do [ "${opts[$i]}" != "$def" ] || sel=$i; done

    if [ "${#opts[@]}" -gt 1 ] && [ -n "$TTY" ]; then
        pick "Browser" "$sel" "${names[@]}"
        sel=$PICKED
    fi
    BROWSER="${opts[$sel]}"
}

if [ -n "$TTY" ]; then printf '\e[2J\e[H'; fi
printf '\n  %s%s󰖟  Install a web app%s\n  %sA site in its own window, with its own icon%s\n\n' \
    "$BOLD" "$ACC" "$RESET" "$DIM" "$RESET"

# An empty answer asks again rather than ending the script. EOF still ends it.
step_open; problem=""
while :; do
    step_draw "Name" "" "$problem"
    ask || die "a name is required"
    NAME="$REPLY"
    # slug — the file name for both the .desktop and the icon. Lowercase and
    # alphanumeric-or-dash only, because it also ends up in a path.
    SLUG="$(printf '%s' "$NAME" | tr '[:upper:]' '[:lower:]' | sed 's/[^a-z0-9]\+/-/g; s/^-//; s/-$//')"
    [ -z "$SLUG" ] || break
    problem="A name with a letter or digit in it is needed"
done
step_close "Name" "$NAME"

DESKTOP="$APPDIR/$SLUG.desktop"
if [ -f "$DESKTOP" ]; then
    step_open
    if [ -n "$TTY" ]; then
        pick "$SLUG.desktop already exists" 0 "Cancel" "Overwrite"
        [ "$PICKED" -eq 1 ] || exit 0
    else
        read -r yn || yn=""
        case "$yn" in [Yy]*) ;; *) die "cancelled" ;; esac
    fi
    step_close "$SLUG.desktop already exists" "Overwrite"
fi

step_open; problem=""
while :; do
    step_draw "URL" "e.g. app.example.com" "$problem"
    ask || die "a URL is required"
    URL="${REPLY// }"
    [ -z "$URL" ] || break
    problem="A URL is needed"
done
# A bare "example.com" would end up as a relative path in the Exec line and the
# window would never open, with no error anywhere.
case "$URL" in
    http://*|https://*) ;;
    *) URL="https://$URL" ;;
esac
step_close "URL" "$URL"

step_open
choose_browser
case "$(basename -- "$BROWSER")" in
    chromium) BROWSER_NAME="Chromium" ;;
    brave)    BROWSER_NAME="Brave" ;;
    *)        BROWSER_NAME="$(basename -- "$BROWSER")" ;;
esac
step_close "Browser" "$BROWSER_NAME"

# StartupWMClass, derived exactly as Chromium does — see the header. Brave
# swaps the "chrome" prefix for its own; everything else is identical.
case "$(basename -- "$BROWSER")" in
    brave|brave-browser) CLASS_PREFIX="brave" ;;
    *)                   CLASS_PREFIX="chrome" ;;
esac
STRIPPED="${URL#*://}"       # host[/path]
HOST="${STRIPPED%%/*}"
URLPATH="${STRIPPED#"$HOST"}"
URLPATH="${URLPATH#/}"       # leading slash off
URLPATH="${URLPATH%/}"       # and any trailing one
WMCLASS="${CLASS_PREFIX}-${HOST}__${URLPATH//\//_}-Default"

# ── icon ─────────────────────────────────────────────────────────────────
mkdir -p "$ICONDIR" "$APPDIR"
ICON_PATH=""

# A path typed at this prompt arrives in whatever form the terminal produced.
# Drag-and-drop wraps the whole thing in quotes, tab-completion backslash-escapes
# the spaces, and a hand-typed one may start at ~ or at the cwd. All of those
# used to fall through to the URL branch and be handed to curl, which answered
# "Bad hostname" and left the app with the generic globe — so they are unpicked
# here before anything decides what the answer is.
normalise_src() {
    local p="$1"
    case "$p" in
        "'"*"'"|'"'*'"') p="${p:1:${#p}-2}" ;;   # a quoted paste
    esac
    p="${p//\\ / }"                              # "\ " from tab-completion
    case "$p" in "~") p="$HOME" ;; "~/"*) p="$HOME/${p#\~/}" ;; esac
    printf '%s' "$p"
}

# The name is not evidence of what a file is: the favicon service URL has no
# suffix at all, and a file saved as "logo" is still a PNG — the old code built
# "$SLUG.$src" out of a whole path in that case and cp died mid-script. So ask
# file(1) what the bytes are. This also catches the download that isn't an
# image: a 404 page comes back from curl as a perfectly non-empty file, passed
# the -s test, and rendered as a blank slot in the dock.
image_ext() {
    case "$(file -b --mime-type -- "$1" 2>/dev/null || true)" in
        image/png)                          printf 'png' ;;
        image/svg+xml)                      printf 'svg' ;;
        image/jpeg)                         printf 'jpg' ;;
        image/x-icon|image/vnd.microsoft.icon) printf 'ico' ;;
        image/webp)                         printf 'webp' ;;
        image/gif)                          printf 'gif' ;;
        *) return 1 ;;
    esac
}

# Kept for the step's next redraw rather than printed: a line printed now would
# be erased by it.
warn() { problem="$*"; }

# fetch url file — curl behind a spinner. curl's own error text is dropped; the
# caller says what failed in the form's words.
fetch() {
    curl -fsSL --max-time 20 -o "$2" "$1" </dev/null 2>/dev/null &
    CURL_PID=$!
    if [ -n "$TTY" ]; then
        local frames=(⠋ ⠙ ⠹ ⠸ ⠼ ⠴ ⠦ ⠧ ⠇ ⠏) i=0
        step_draw "Icon" ""
        printf '\e[?25l'
        while kill -0 "$CURL_PID" 2>/dev/null; do
            printf '\r%s %s%s%s fetching the icon' "$RAIL" "$ACC" "${frames[i++ % 10]}" "$RESET"
            sleep 0.08
        done
        printf '\e[?25h'
    fi
    local rc=0
    wait "$CURL_PID" || rc=$?
    CURL_PID=""
    return "$rc"
}

# Both installers clear "$SLUG".* first: re-installing an app whose icon was a
# .png with an .svg would otherwise leave the old file behind for good, since
# nothing afterwards ever looks at it again.
install_local_icon() {
    local src="$1" ext
    [ -f "$src" ] || { warn "not a readable file: $src"; return 1; }
    ext="$(image_ext "$src")" || { warn "not an image file: $src"; return 1; }
    rm -f "$ICONDIR/$SLUG".*
    cp -f "$src" "$ICONDIR/$SLUG.$ext"
    chmod 644 "$ICONDIR/$SLUG.$ext"
    ICON_PATH="$ICONDIR/$SLUG.$ext"
}

# Downloads land in the same place under the same name, so a web app's icon is
# always $ICONDIR/$SLUG.<ext> however it was supplied, which is what lets
# webapp-remove.sh delete it by the Icon= line and know it is ours.
download_icon() {
    local src="$1" tmp ext
    command -v curl >/dev/null || { warn "curl is needed to download an icon"; return 1; }
    tmp="$(mktemp "${TMPDIR:-/tmp}/webapp-icon.XXXXXX")"
    TMP_ICON="$tmp"
    if ! fetch "$src" "$tmp"; then
        rm -f "$tmp"; warn "could not download $src"; return 1
    fi
    ext="$(image_ext "$tmp")" || {
        rm -f "$tmp"; warn "what came back from $src is not an image"; return 1
    }
    rm -f "$ICONDIR/$SLUG".*
    mv -f "$tmp" "$ICONDIR/$SLUG.$ext"
    chmod 644 "$ICONDIR/$SLUG.$ext"
    ICON_PATH="$ICONDIR/$SLUG.$ext"
}

step_open; problem=""; ICON_FROM=""
while [ -z "$ICON_PATH" ]; do
    step_draw "Icon" "A file or a URL (leave blank to use the site's favicon)" "$problem"
    ask || REPLY=""
    ICON_SRC="$REPLY"; problem=""
    ICON_SRC="$(normalise_src "$ICON_SRC")"

    case "$ICON_SRC" in
        "") # No icon given: the site's own favicon, upscaled. Google's service
            # is used rather than /favicon.ico directly because that is usually
            # a 16px .ico, which renders as a smear in a 128px dock slot. A
            # failure here is not worth re-prompting over — the generic icon
            # below is the answer.
            download_icon "https://www.google.com/s2/favicons?domain=${HOST}&sz=256" && ICON_FROM="site favicon" || true
            break ;;
        http://*|https://*)
            download_icon "$ICON_SRC" || true ;;
        *)  if [ -e "$ICON_SRC" ]; then
                install_local_icon "$ICON_SRC" || true
            # A host typed without a scheme, matching what the URL prompt above
            # does with one. Only when it isn't a file and can't be a path:
            # "example.com/i.png" yes, "icons/i.png" no.
            elif [[ "$ICON_SRC" != /* && "$ICON_SRC" != .* && "$ICON_SRC" == *.*/* ]]; then
                download_icon "https://$ICON_SRC" || true
            else
                warn "no such file: $ICON_SRC"
            fi ;;
    esac
done

if [ -z "$ICON_PATH" ]; then
    ICON_PATH="web-browser"
    step_close "Icon" "generic web icon $DIM· the site's favicon could not be fetched$RESET"
else
    step_close "Icon" "${ICON_FROM:-${ICON_SRC/#"$HOME"/\~}}"
fi

# ── the entry ─────────────────────────────────────────────────────────────
cat >"$DESKTOP" <<EOF
[Desktop Entry]
Name=$NAME
Exec=$BROWSER --app=$URL
StartupWMClass=$WMCLASS
Icon=$ICON_PATH
Type=Application
Categories=Network;
Keywords=$SLUG;webapp;
EOF

command -v update-desktop-database >/dev/null &&
    update-desktop-database "$APPDIR" 2>/dev/null || true

# ── the result ────────────────────────────────────────────────────────────
# The launcher and dock pick the entry up by themselves (system map, Installing
# or removing an app needs no relaunch), so there is no SUPER+K advice here.
printf '  %s◆ %sInstalled%s\n\n' "$ACC" "$BOLD" "$RESET"

# The icon itself, through kitty's graphics protocol, left of the three lines.
# The row is asked for (CPR) after making room, because the form's height
# varies. Anything missing — not kitty, an icon it cannot decode, no reply —
# leaves the text at the plain indent, never a hole where an image should be.
pad="    "
if [ -n "$TTY" ] && [ -n "${KITTY_WINDOW_ID:-}" ] && [ -f "$ICON_PATH" ] &&
   command -v kitten >/dev/null; then
    printf '\n\n\n\n\n\e[5A'
    pos=""
    IFS= read -rsd R -t 1 -p $'\e[6n' pos || pos=""
    row="${pos#*[}"; row="${row%%;*}"
    case "$row" in
        ''|*[!0-9]*) ;;
        *)  if kitten icat --stdin=no --silent --scale-up \
                   --place "6x3@4x$((row - 1))" "$ICON_PATH" </dev/tty 2>/dev/null; then
                pad="            "
            fi
            # icat may leave the cursor anywhere; the text needs it back here.
            printf '\e[%d;1H' "$row" ;;
    esac
fi
printf '%s%s%s%s\n' "$pad" "$BOLD" "$NAME" "$RESET"
printf '%s%s · %s\n' "$pad" "${URL#*://}" "$BROWSER_NAME"
printf '%s%s%s%s\n' "$pad" "$DIM" "${DESKTOP/#"$HOME"/\~}" "$RESET"
wait_key
