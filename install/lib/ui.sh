# shellcheck shell=bash
# ui.sh: the installer's screens. Sourced by install.sh, which calls ui_main when it was
# started on a terminal without flags; never returns from there.
#
# What is on them was settled on a mock-up, page by page, on 2026-12-24 (installer-demo/
# in the source repo's history). Ahaan's rules for it: "some things are needed anyway so
# there is no need to ask", "all the auto setup stuff that would be useful to have i just
# wanna have", "just the minimum custom that is like apps". So:
#   - one page of choices, two lists: Apps (packages/apps.txt and the web apps: "who cares
#     whether its pacman or webapp, i just want the app") and Features.
#   - everything is checked to begin with, but the page opens on its top row, not on
#     Install: from there a stray Enter opens a list instead of starting.
#   - no "Ready?" page: the page with the choices on it is the review.
#
# ── How it runs ──────────────────────────────────────────────────────────
# The installer is not in here. It is `install.sh --engine`, started behind the screens in
# a terminal of its own (script(1)), because pacman only says how far it is to a terminal.
# Its output is a file, which is the log, and this reads that file as it grows. Lines that
# start with \036 are meant for the screens (ev() in common.sh); the rest is pacman and
# friends, which is where the percentage comes from.
#
# The password is asked for once, on the first page, and typed into the engine's terminal
# when sudo asks there. It is in one shell variable: never on a command line, in the
# environment or in the log.
#
# ── Drawn for a bare console, not for kitty ──────────────────────────────
# A minimal Arch install starts on the Linux console: sixteen colours, a font of a few
# hundred glyphs, at worst 80x25. Seen on one, in a virtual machine (2026-12-24), it was
# wrong in ways no terminal shows: 90-97 turn bright on and 30-37 do not turn it off
# again (hence the 22), and a filled circle comes out as an asterisk. So:
#   - every symbol is in the kernel's own font. No tick, no circle, no rounded corner, no
#     thin arrow. Marks are squares, and their colour is what says done, running, waiting.
#   - the sixteen colours are ours. The console lets a program redefine them (ESC ] P). A
#     terminal emulator is sent the same values as truecolor, so both look alike.
#   - no bold: the console draws it as a different colour of the sixteen.
#   - pure bash, so it runs from a fresh clone before anything is installed.

# ═══ colours ═════════════════════════════════════════════════════════════
# Slots 0-7 can be a background on the console, 8-15 only text, so what gets
# filled (accent, surface, line) is kept low.
ERR=1 OK=2 WARN=3 ACC=4 SURF=5 LINE=6 FG=7 DIM=8 HI=15     # 0 is the ground, 9-14 the gradient
#      ground err    ok     warn   accent surf   line   text   dim    from   to     bright
THEME="11171e e57f84 9ccfa4 e5c07b 8ec7e6 1d2731 2b3742 bbcfd9 667886 5b93d6 a3e4dc f2f8fb"
CONSOLE=0; [ "${TERM:-}" = linux ] && CONSOLE=1
F=() G=()

set_theme() {
    local -a t h; local i a b k v
    read -ra t <<<"$THEME"
    h=("${t[@]:0:9}")
    for i in 0 1 2 3 4 5; do          # six steps from one end of the gradient to the other
        v=
        for k in 0 2 4; do
            a=$((16#${t[9]:k:2})) b=$((16#${t[10]:k:2}))
            printf -v v '%s%02x' "$v" $((a + (b - a) * i / 5))
        done
        h+=("$v")
    done
    h+=("${t[11]}")
    for i in "${!h[@]}"; do
        v=${h[i]}
        if [ "$CONSOLE" = 1 ]; then
            printf '\e]P%X%s' "$i" "$v"
            [ "$i" -lt 8 ] && F[i]=$'\e['"22;3${i}m" || F[i]=$'\e['"9$((i - 8))m"
            G[i]=$'\e['"4$((i % 8))m"
        else
            printf -v F[i] '\e[38;2;%d;%d;%dm' $((16#${v:0:2})) $((16#${v:2:2})) $((16#${v:4:2}))
            printf -v G[i] '\e[48;2;%d;%d;%dm' $((16#${v:0:2})) $((16#${v:2:2})) $((16#${v:4:2}))
        fi
    done
}

# ═══ keys ════════════════════════════════════════════════════════════════
# key <seconds>: the next key in K, or status 1 if none came.
K=
key() {
    local c r rc
    K=
    IFS= read -rsN1 -t "$1" c; rc=$?
    if [ "$rc" -ne 0 ]; then
        [ "$rc" -gt 128 ] || exit 1       # not a timeout: the terminal is gone
        return 1
    fi
    case "$c" in
        $'\e')
            r=
            while IFS= read -rsN1 -t 0.02 c; do
                r+=$c
                [ "${#r}" -ge 2 ] && [[ $c == [A-Za-z~] ]] && break
            done
            case "$r" in
                '') K=esc ;;
                '[A'|OA) K=up ;; '[B'|OB) K=down ;;
                '[C'|OC) K=right ;; '[D'|OD) K=left ;;
                '[Z') K=backtab ;;
                *) K=other ;;
            esac ;;
        $'\n'|$'\r') K=enter ;;
        ' ') K=space ;;
        $'\t') K=tab ;;
        $'\x7f'|$'\b') K=bs ;;
        $'\x03') K=ctrlc ;;
        $'\x15') K=ctrlu ;;
        *) K=$c ;;
    esac
    return 0
}
# Forget what was typed ahead. Someone holding space through the install must not land on
# "Reboot" with it still held (it did, the first time this was driven), so the last
# screens also take Enter only.
flush() { local x; while IFS= read -rsN1 -t 0.15 x; do :; done; }

# ═══ drawing ═════════════════════════════════════════════════════════════
# A screen is a list of lines plus how wide each looks, because colour codes have length
# but no width. BG is the ground a line is drawn on.
LN=() CUR='' CN=0 LAST='' HINT='' TICK=0 BG=0 RESIZED=1 ROWS=25 COLS=80 TOP=0 BH=16
p()  { CUR+="${F[$1]}$2"; CN=$((CN + ${#2})); }                      # text
pb() { CUR+="${G[$1]}${F[$2]}$3${G[$BG]}"; CN=$((CN + ${#3})); }     # text on a ground of its own
sp() { local s; [ "$1" -gt 0 ] || return 0; printf -v s '%*s' "$1" ''; CUR+=$s; CN=$((CN + $1)); }
pr() { sp $((BW - CN - ${#2})); p "$1" "$2"; }                       # text at the right edge
e()  { LN+=("$CUR"); CUR=; CN=0; }
# mark <colour> <text>: a square and what it says.
mark() { sp 1; p "$1" "■"; p "$FG" "  ${2:0:BW-4}"; e; }

LOGO=(
    "██                                ██                         "
    "█████▄ ██  ██ █████▄ ██▄█▀ ▀▀▀▀█▄ █████▄ ▀▀▀▀█▄ ▀▀▀▀█▄ █████▄"
    "██  ██ ██  ██ ██  ██ ██▀   ▄█▀▀██ ██  ██ ▄█▀▀██ ▄█▀▀██ ██  ██"
    "██  ██ ▀█████ █████▀ ██    ▀█████ ██  ██ ▀█████ ▀█████ ██  ██"
    "       ▄▄▄▄█▀ ██                                             "
)
# Everything is as wide as the name on top, so both edges line up with it.
BW=61 LOGO_SHOWN=0

# logo_line <row>: one row of it into CUR, in six bands of the gradient.
logo_line() {
    local i s="${LOGO[$1]:0:LOGO_SHOWN}"
    printf -v s '%-*s' "$BW" "$s"
    for i in 0 1 2 3 4 5; do p $((9 + i)) "${s:i*11:11}"; done
}
# head <title> [right]: a section starts with its name and a line to the edge.
head_line() {
    local s right="${2:-}" n
    n=$((BW - ${#1} - 1 - ${#right})); [ -z "$right" ] || n=$((n - 1))
    printf -v s '%*s' "$n" ''
    p "$HI" "$1 "; p "$LINE" "${s// /─}"
    [ -z "$right" ] || p "$HI" " $right"
    e
}
# bar <width> <0-1000>
bar() {
    local w=$1 full i n seg s
    full=$((w * $2 / 1000))
    for i in 0 1 2 3 4 5; do
        n=$((w * (i + 1) / 6 - w * i / 6))
        seg=$((full - w * i / 6))
        [ "$seg" -gt "$n" ] && seg=$n
        [ "$seg" -gt 0 ] || break
        printf -v s '%*s' "$seg" ''; p $((9 + i)) "${s// /▄}"
    done
    [ "$full" -lt "$w" ] || return 0
    printf -v s '%*s' $((w - full)) ''; p "$LINE" "${s// /▄}"
}
pulse() { local f=("$LINE" "$ACC" "$HI" "$ACC"); p "${f[$((TICK / 3 % 4))]}" "■"; }
# button <label> <focused?>
button() {
    if [ "$2" = 1 ]; then pb "$ACC" 0 "   $1   "; else pb "$SURF" "$FG" "   $1   "; fi
    sp 2
}
# row <focused?>, then its text, then row_end: the focused one is a filled strip.
row()     { BG=0; [ "$1" = 1 ] && { BG=$SURF; CUR+=${G[$SURF]}; }; sp 1; }
row_end() { sp $((BW - CN)); CUR+=${G[0]}; BG=0; e; }

measure() {
    [ "$RESIZED" = 1 ] || return 0
    RESIZED=0 LAST=
    read -r ROWS COLS < <(stty size)
    [ "${ROWS:-0}" -gt 0 ] || { ROWS=25 COLS=80; }
    printf '%s\e[2J' "${G[0]}"
}
# The name never moves: same rows on every screen, a little lower on a tall one.
draw() {
    local i pad out row SCR=()
    measure
    if [ "$ROWS" -lt 24 ] || [ "$COLS" -lt 64 ]; then
        printf '%s%s\e[H\e[2J\n  Make this window a bit bigger (64 x 24).' "${G[0]}" "${F[$FG]}"
        LAST=; return
    fi
    TOP=$(((ROWS - 34) / 3)); [ "$TOP" -lt 0 ] && TOP=0
    BH=$((ROWS - TOP - 8))                       # what is left for the body
    printf -v pad '%*s' $(((COLS - BW) / 2)) ''
    for ((i = 0; i < TOP; i++)); do SCR+=(''); done
    LN=() CUR= CN=0 HINT=
    for i in 0 1 2 3 4; do logo_line "$i"; e; done; e
    "body_$1"
    for i in "${LN[@]}"; do SCR+=("$pad$i"); done
    while [ "${#SCR[@]}" -lt $((ROWS - 2)) ]; do SCR+=(''); done
    printf -v pad '%*s' $(((COLS - ${#HINT}) / 2)) ''
    SCR[ROWS-2]="$pad${F[$DIM]}$HINT"
    CUR= CN=0
    [ "$PREVIEW" = 0 ] || { sp 2; p "$WARN" "preview"; p "$DIM" "  nothing is installed"; }

    out=$'\e[H'
    for ((row = 0; row < ROWS - 1; row++)); do
        out+="${G[0]}${SCR[$row]}"$'\e[K\r\n'
    done
    out+="${G[0]}$CUR"$'\e[K'
    # Nothing moved, nothing sent: a console redraws slowly enough to see. Except now and
    # then: the kernel prints its own messages over a console, and those have to go again.
    TICK=$((TICK + 1)); [ $((TICK % 150)) != 0 ] || LAST=
    [ "$out" = "$LAST" ] && return
    LAST=$out
    printf '%s' "$out"
}

# ═══ starting and leaving ════════════════════════════════════════════════
UI_DIR="" UI_TTY="" LOOK_PID="" FP_PID="" ENG_PID="" LOG=""
leave() {
    trap '' INT TERM HUP
    engine_kill
    [ -z "$LOOK_PID" ] || kill "$LOOK_PID" 2>/dev/null
    [ -z "$FP_PID" ] || kill "$FP_PID" 2>/dev/null
    [ -z "$UI_DIR" ] || rm -rf "$UI_DIR"
    [ -n "$UI_TTY" ] || return 0
    [ "$CONSOLE" = 1 ] && printf '\e]R'
    printf '\e[0m\e[2J\e[H\e[?25h\e[?1049l'
    stty "$UI_TTY" 2>/dev/null
    UI_TTY=
}

# ═══ page 1: this computer, and the password ═════════════════════════════
# The checks run while the password is typed: nobody has to watch them.
#
# look: what the page shows, one line per answer as it is known. "row colour text" fills
# a row, "set NAME VALUE" is for the pages after this one.
gpus() {
    local d v out=""
    for d in /sys/bus/pci/devices/*; do
        case "$(cat "$d/class" 2>/dev/null)" in 0x03*) ;; *) continue ;; esac
        case "$(cat "$d/vendor")" in
            0x8086) v=Intel ;; 0x1002) v=AMD ;; 0x10de) v=NVIDIA; echo "set NVIDIA 1" ;; *) v=Virtual ;;
        esac
        case "$out" in *"$v"*) ;; *) out+="${out:+ and }$v" ;; esac
    done
    echo "row 3 $OK ${out:-Basic} graphics"
}
# By maker and shape: fprintd, which knows for certain, is not installed yet. ELAN and
# Goodix make touchscreens too, and those are HID (class 03) where a reader is not.
reader() {
    local d v i c
    for d in /sys/bus/usb/devices/*; do
        v="$(cat "$d/idVendor" 2>/dev/null)" || continue
        case "$v" in 27c6|06cb|138a|04f3|1c7a|08ff|147e|10a5|2808|298d) ;; *) continue ;; esac
        c=" $(cat "$d"/*:*/bInterfaceClass 2>/dev/null | tr '\n' ' ')"
        case "$c" in *" 03 "*) ;; *" ff "*) return 0 ;; esac
    done
    return 1
}
online() { ping -c1 -W3 archlinux.org || curl -sfI --max-time 8 https://archlinux.org; } >/dev/null 2>&1
look() {
    local gb
    echo "row 0 $OK Arch Linux"
    ( until online; do echo "row 1 $ERR Not online yet"; sleep 2; done; echo "row 1 $OK Online" ) &
    gb="$(df -BG --output=avail "$HOME" / | sed 1d | tr -dc '0-9\n' | sort -n | sed -n 1p)"
    # With everything checked it took 29 GB, pacman's kept downloads included (2026-12-24).
    # Not a stop: with less checked, or the second time, it needs far less.
    if [ "${gb:-0}" -lt 35 ] && ! have quickshell; then echo "row 2 $WARN Only ${gb:-0} GB free, 35 is safer"
    else echo "row 2 $OK $gb GB free"; fi
    gpus
    if reader; then echo "row 4 $OK Fingerprint reader"; echo "set READER 1"; fi
    # -k with a command: as if no password had been given yet.
    if sudo -kn true 2>/dev/null; then echo "set NOPASS 1"; fi
    wait
    echo "set LOOKED 1"
}
CT=("Arch Linux" "Online" "Free space" "Graphics") CC=("" "" "" "")
NVIDIA=0 READER=0 NOPASS=0 LOOKED=0
look_read() {
    local a b c rest
    while read -r a b c rest <&5; do
        case "$a" in
            row) CC[b]=$c CT[b]=$rest ;;
            set) printf -v "$b" '%s' "$c" ;;
        esac
    done
}

PW='' CARET=0 CHECKING=0 PWSAID=''
body_start() {
    local i s
    HINT="enter continue"
    [ "${CC[1]}" != "$ERR" ] || HINT="ctrl c to quit, then connect with iwctl or nmtui"
    head_line "This $([ -n "$(compgen -G '/sys/class/power_supply/BAT*')" ] && echo laptop || echo computer)"
    for i in "${!CT[@]}"; do
        sp 1
        case "${CC[i]}" in
            '')     pulse; p "$DIM" "  ${CT[i]}" ;;
            "$ERR") pulse; p "$ERR" "  ${CT[i]}" ;;
            *)      p "${CC[i]}" "■"; p "$FG" "  ${CT[i]}" ;;
        esac
        e
    done
    e
    if [ "$NOPASS" = 1 ]; then button "Continue" 1; e; return; fi
    head_line "Password"
    i=${#PW}; [ "$i" -gt $((BW - 3)) ] && i=$((BW - 3))
    # Padded by hand: printf's width counts bytes, and a dot is three.
    printf -v s '%*s' "$i" ''; row 1; p "$FG" "${s// /•}"
    [ "$CARET" = 1 ] && p "$ACC" "▌"
    row_end
    if [ "$CHECKING" = 1 ]; then sp 1; pulse; p "$DIM" "  Checking"; e
    elif [ -n "$PWSAID" ]; then mark "$ERR" "$PWSAID"; fi
}
screen_start() {
    local now since=0
    [ -n "$LOOK_PID" ] || { : >"$UI_DIR/look"; look >>"$UI_DIR/look" 2>/dev/null & LOOK_PID=$!; exec 5<"$UI_DIR/look"; }
    CARET=0
    while :; do
        look_read
        # The caret shows up when the checks are done: that is what says "your turn". By
        # the clock, not TICK, which runs faster while keys come in; and a key starts it
        # over, so it stays lit while someone types.
        if [ "$LOOKED" = 1 ]; then
            now=${EPOCHREALTIME/[.,]/}
            { [ "$since" = 0 ] || [ -n "$K" ]; } && since=$now
            CARET=$((1 - (now - since) / 530000 % 2))
        fi
        [ "$LOGO_SHOWN" -lt "$BW" ] && LOGO_SHOWN=$((LOGO_SHOWN + 4))
        draw start; key 0.03
        case "$K" in
            enter)
                [ "$LOOKED" = 1 ] || continue
                [ "$NOPASS" = 1 ] || { [ -n "$PW" ] && pw_right; } || continue
                LOGO_SHOWN=$BW; return 0 ;;
            bs) PW=${PW%?} ;;
            ctrlu) PW= ;;
            ctrlc) exit 130 ;;
            space) PW+=' ' PWSAID= ;;
            ''|up|down|left|right|tab|backtab|esc|other) ;;
            *) PW+=$K PWSAID= ;;
        esac
    done
}
# Is that the password? Asked of sudo itself, over a pipe, so a typo costs a second here
# instead of a dead install later.
#
# A wrong one does not end that sudo: it waits, and the next try goes to the same one.
# Hanging up on it counts as another wrong password (measured in a virtual machine,
# 2026-12-24: two marks for one typo), and Arch locks an account for ten minutes at three.
SUDO_PID="" ASKS=0
pw_right() {
    local out="$UI_DIR/sudo" said marks
    [ "$PREVIEW" = 0 ] || return 0
    CHECKING=1 CARET=0 PWSAID=
    if [ -z "$SUDO_PID" ] || [ ! -d "/proc/$SUDO_PID" ]; then
        sudo -k
        : >"$out"; ASKS=1
        exec 8> >(LC_ALL=C exec sudo -S -v -p '?' 2>"$out" >/dev/null)
        SUDO_PID=$!
    fi
    ( printf '%s\n' "$PW" >&8 ) 2>/dev/null
    while :; do
        # Whether it is over is looked at first, so that what it said last is not missed.
        [ -d "/proc/$SUDO_PID" ] || marks=over
        said="$(<"$out")"
        [ "${marks:-}" != over ] || break
        marks="${said//[^?]/}"; [ "${#marks}" -le "$ASKS" ] || { ASKS=${#marks}; break; }
        draw start; key 0.05
    done
    CHECKING=0
    if [ "$marks" = over ]; then
        exec 8>&-
        marks=$SUDO_PID SUDO_PID=
        wait "$marks" 2>/dev/null && return 0
    fi
    PW=
    case "$said" in
        *sudoers*|*"not allowed"*|*"may not run"*) PWSAID="This user may not use sudo. Add it to the wheel group." ;;
        *locked*) PWSAID="Locked after too many tries. Wait ten minutes." ;;
        *) PWSAID="That is not it. Try again." ;;
    esac
    flush
    return 1
}

# ═══ page 2: what to install ═════════════════════════════════════════════
CATS=() CSTART=() CLEN=() NAME=() ON=() ITEMS=()
load_lists() {
    local i on first
    load_apps
    CATS=("Apps"); CSTART=(0) CLEN=("${#APP_NAMES[@]}")
    for i in "${!APP_NAMES[@]}"; do
        first=${APP_ITEMS[i]%% *} on=1
        ! is_excluded "$first" || on=0
        NAME+=("${APP_NAMES[i]}"); ITEMS+=("${APP_ITEMS[i]}"); ON+=("$on")
    done
    # Only what this machine can do.
    [ "$READER" = 0 ] || feature "Fingerprint login" fingerprint
    if grep -qw disk /sys/power/state 2>/dev/null || [ "$PREVIEW" = 1 ]; then feature "Hibernation" hibernation; fi
    if [ "$(stat -f -c %T /)" = btrfs ]; then feature "Snapshots" snapshots; fi
    CLEN[1]=$((${#NAME[@]} - CLEN[0]))
    [ "${CLEN[1]}" = 0 ] || { CATS+=("Features"); CSTART[1]=${CLEN[0]}; }
}
feature() {
    NAME+=("$1"); ITEMS+=("$2")
    case " $EXCL_FEATURES " in *" $2 "*) ON+=(0) ;; *) ON+=(1) ;; esac
}
cat_count() { local i; COUNT=0; for ((i = CSTART[$1]; i < CSTART[$1] + CLEN[$1]; i++)); do COUNT=$((COUNT + ON[i])); done; }
cat_toggle() {      # all of it, or none if it was all
    local i v; cat_count "$1"; [ "$COUNT" = "${CLEN[$1]}" ] && v=0 || v=1
    for ((i = CSTART[$1]; i < CSTART[$1] + CLEN[$1]; i++)); do ON[i]=$v; done
}
chosen() {          # chosen <item>: on a list, and checked
    local i; for i in "${!ITEMS[@]}"; do [ "${ITEMS[i]%% *}" = "$1" ] && return $((1 - ON[i])); done
    return 1
}
# What is unchecked, plus names an older installer left out that are on no list now.
keep_choices() {
    local i w listed="" out="" feats=""
    listed=" ${APP_ITEMS[*]} "
    for w in $EXCL; do case "$listed$out " in *" $w "*) ;; *) out+=" $w" ;; esac; done
    for i in "${!NAME[@]}"; do
        [ "${ON[i]}" = 0 ] || continue
        if [ "$i" -lt "${CLEN[0]}" ]; then out+=" ${ITEMS[i]}"; else feats+=" ${ITEMS[i]}"; fi
    done
    EXCL="${out# }" EXCL_FEATURES="${feats# }"
    [ "$PREVIEW" = 1 ] || save_choices
}

SFOCUS=0
body_setup() {
    local i v foc last=${#CATS[@]}
    if [ "$SFOCUS" = "$last" ]; then HINT="enter install   ↑↓ move   esc back"
    else HINT="enter choose   space all or none   ↑↓ move   tab install"; fi
    head_line "What to install"
    for i in "${!CATS[@]}"; do
        [ "$i" = 0 ] || e
        cat_count "$i"; foc=$((SFOCUS == i)); row "$foc"
        if [ "$COUNT" = "${CLEN[$i]}" ]; then p "$ACC" "[■]"; v="all $COUNT"
        elif [ "$COUNT" = 0 ]; then p "$DIM" "[ ]"; v="none"
        else p "$ACC" "[-]"; v="$COUNT of ${CLEN[$i]}"; fi
        [ "$foc" = 1 ] && p "$HI" "  ${CATS[$i]}" || p "$FG" "  ${CATS[$i]}"
        sp $((BW - 13 - CN - ${#v})); [ "$foc" = 1 ] && p "$ACC" "$v" || p "$DIM" "$v"
        # A button, not only a hint at the bottom: "nothing here tells me i can go
        # into each thing". Lit on the focused row, because Enter presses it.
        sp 2; [ "$foc" = 1 ] && pb "$ACC" 0 " Choose > " || pb "$SURF" "$FG" " Choose > "
        row_end
    done
    e; e
    button "Install" $((SFOCUS == last))
    p "$DIM" "about $MINUTES minutes"; e
}
screen_setup() {
    local last=${#CATS[@]}
    build_steps
    while :; do
        draw setup; key 0.5
        case "$K" in
            up)   [ "$SFOCUS" -gt 0 ] && SFOCUS=$((SFOCUS - 1)) ;;
            down) [ "$SFOCUS" -lt "$last" ] && SFOCUS=$((SFOCUS + 1)) ;;
            tab)  [ "$SFOCUS" = "$last" ] && SFOCUS=0 || SFOCUS=$last ;;
            esc)  return 1 ;;
            ctrlc) exit 130 ;;
            space) [ "$SFOCUS" = "$last" ] || { cat_toggle "$SFOCUS"; build_steps; } ;;
            enter|right)
                if [ "$SFOCUS" != "$last" ]; then screen_pick "$SFOCUS"; build_steps
                elif [ "$K" = enter ]; then return 0; fi ;;
        esac
    done
}

# One of the two, as a checklist. FOCUS is a position in the list, or -1/-2 for the buttons.
CAT=0 FOCUS=0 SCROLL=0 PROWS=1 PCOLS=1
body_pick() {
    local i c r row n=${CLEN[$CAT]} s=${CSTART[$CAT]} w=0 room label
    HINT="arrows move   space check   a all   enter done"
    cat_count "$CAT"
    head_line "${CATS[$CAT]}" "$COUNT of $n"
    for ((i = s; i < s + n; i++)); do [ "${#NAME[i]}" -gt "$w" ] && w=${#NAME[i]}; done
    w=$((w + 6))                                  # " [■] " and a gap
    PCOLS=$((BW / w)); [ "$PCOLS" -gt 3 ] && PCOLS=3; [ "$PCOLS" -ge 1 ] || PCOLS=1
    [ "$n" -gt 8 ] || PCOLS=1                     # a few of them read best as a list
    w=$((BW / PCOLS))
    PROWS=$(((n + PCOLS - 1) / PCOLS))
    room=$((BH - 3)); [ "$room" -gt "$PROWS" ] && room=$PROWS
    if [ "$FOCUS" -ge 0 ]; then
        r=$((FOCUS % PROWS))
        [ "$r" -lt "$SCROLL" ] && SCROLL=$r
        [ "$r" -ge $((SCROLL + room)) ] && SCROLL=$((r - room + 1))
    fi
    for ((row = SCROLL; row < SCROLL + room; row++)); do
        for ((c = 0; c < PCOLS; c++)); do
            i=$((c * PROWS + row)); [ "$i" -lt "$n" ] || continue
            label=" ${NAME[$((s + i))]:0:w-5}"
            printf -v r '%*s' $((w - 4 - ${#label})) ''; label+=$r
            if [ "$i" = "$FOCUS" ]; then
                if [ "${ON[$((s + i))]}" = 1 ]; then pb "$SURF" "$ACC" " [■]"; else pb "$SURF" "$FG" " [ ]"; fi
                pb "$SURF" "$HI" "$label"
            elif [ "${ON[$((s + i))]}" = 1 ]; then p "$ACC" " [■]"; p "$FG" "$label"
            else p "$DIM" " [ ]"; p "$DIM" "$label"; fi
        done
        e
    done
    e
    [ "$COUNT" = "$n" ] && label="Uncheck all" || label="Check all"
    button "Done" $((FOCUS == -2)); button "$label" $((FOCUS == -1)); e
}
screen_pick() {
    local n=${CLEN[$1]} i
    CAT=$1 FOCUS=0 SCROLL=0
    while :; do
        draw pick; key 0.5
        case "$K" in
            up)   if [ "$FOCUS" -lt 0 ]; then FOCUS=$((PROWS - 1))
                  elif [ $((FOCUS % PROWS)) -gt 0 ]; then FOCUS=$((FOCUS - 1)); fi ;;
            down) if [ "$FOCUS" -ge 0 ]; then
                      if [ $((FOCUS % PROWS)) = $((PROWS - 1)) ] || [ $((FOCUS + 1)) -ge "$n" ]; then FOCUS=-2
                      else FOCUS=$((FOCUS + 1)); fi
                  fi ;;
            left) if [ "$FOCUS" = -1 ]; then FOCUS=-2
                  elif [ "$FOCUS" -ge "$PROWS" ]; then FOCUS=$((FOCUS - PROWS)); fi ;;
            right) if [ "$FOCUS" = -2 ]; then FOCUS=-1
                  elif [ "$FOCUS" -ge 0 ] && [ $((FOCUS + PROWS)) -lt "$n" ]; then FOCUS=$((FOCUS + PROWS)); fi ;;
            tab)  if [ "$FOCUS" -ge 0 ]; then FOCUS=-2; elif [ "$FOCUS" = -2 ]; then FOCUS=-1; else FOCUS=0; fi ;;
            a)    cat_toggle "$CAT" ;;
            esc)  return 0 ;;
            ctrlc) exit 130 ;;
            space|enter)
                if [ "$FOCUS" = -1 ]; then cat_toggle "$CAT"
                elif [ "$K" = enter ] || [ "$FOCUS" = -2 ]; then return 0
                else i=$((CSTART[CAT] + FOCUS)); ON[i]=$((1 - ON[i])); fi ;;
        esac
    done
}

# ═══ page 3: installing ══════════════════════════════════════════════════
# The steps are what install.sh's phases do, named for whoever is watching; phase_step
# and phase_packages there say which is running. The number is how many seconds it took in
# a virtual machine that downloads 10 MB/s (2026-12-24: 26 minutes with everything
# checked). It sets the pace of the bar and the "about N minutes".
SNAME=() SWEIGHT=() TOTAL=1 MINUTES=0
add_step() { SNAME+=("$1"); SWEIGHT+=("$2"); TOTAL=$((TOTAL + $2)); }
build_steps() {
    local i w apps=0 gets=50 aur    # 20 of it is filefinder, which has no row
    SNAME=() SWEIGHT=() TOTAL=0
    aur=" $(manifest_names 50-aur | tr '\n' ' ') "
    for ((i = 0; i < CLEN[0]; i++)); do
        [ "${ON[i]}" = 1 ] || continue
        for w in ${ITEMS[i]}; do
            case "$w" in
                *.desktop) ;;
                org.*) gets=$((gets + 300)) ;;         # the first Flatpak brings its runtime
                claude-code|agy|kaggle|herdr|docview|easycalc|allwrite) gets=$((gets + 20)) ;;
                *) case "$aur" in *" $w "*) apps=$((apps + 55)) ;; *) apps=$((apps + 9)) ;; esac ;;
            esac
        done
    done
    add_step "Update the system" 40
    add_step "Desktop" 220
    add_step "Fonts" 20
    add_step "Tools" 400
    [ "$apps" = 0 ] || add_step "Your apps" "$apps"
    add_step "Settings" 60
    [ "$NVIDIA" = 0 ] || add_step "NVIDIA graphics" 90
    add_step "Downloads" "$gets"
    add_step "EVE" 5
    add_step "Services" 20
    add_step "Theme" 5
    chosen hibernation && add_step "Hibernation" 20
    chosen snapshots && add_step "Snapshots" 60
    add_step "Final check" 10
    MINUTES=$(((TOTAL + 299) / 300 * 5))
}

# ── the engine ──
ENDED=0 DIED='' STOPPING=0 REST='' LINES_=() LASTLINE='' LASTERR='' PWSENT=0 ENG_SID=''
CHECKS_OK=0 CHECKS_BAD=0 FAILED=() PHASES_BAD=() BAD=()
_engine_alive() { [ -n "$ENG_PID" ] && [ -d "/proc/$ENG_PID" ]; }
engine_start() {
    ENDED=0 DIED='' STOPPING=0 REST='' LINES_=() LASTLINE='' LASTERR='' PWSENT=0 ENG_SID=''
    CHECKS_OK=0 CHECKS_BAD=0 FAILED=() PHASES_BAD=() BAD=()
    : >"$LOG"
    if [ "$PREVIEW" = 1 ]; then exec 7> >(engine_fake >"$LOG" 2>&1)
    else
        # --default-signal: bash starts anything in the background deaf to Ctrl+C, and that
        # is inherited all the way down. The prompt is a line of its own for pump() to see.
        exec 7> >(exec env --default-signal=INT,QUIT LC_ALL=C.UTF-8 SHELL=/bin/sh SUDO_PROMPT=$'\036password\n' \
            script -qefc "stty cols 160; exec $(printf '%q ' "$SCRIPT_DIR/install.sh" --engine)" /dev/null >"$LOG" 2>&1)
    fi
    ENG_PID=$!
    exec 6<"$LOG"
}
# Ctrl+C, typed into its terminal: pacman then stops the way it does in one, cleanly, with
# its lock put away. That alone was not a stop: sudo runs pacman in yet another terminal, so
# the key reached pacman and never the installer, which called it a failed package and went
# on to the next (2026-12-24). So the installer is told first, by signal, and every subshell
# of it. Asked again, whatever is still there and is ours has to go.
engine_stop() {
    if [ -n "$ENG_SID" ]; then
        pkill -INT -s "$ENG_SID" -f -- 'install.sh --engine'
        [ "$STOPPING" = 0 ] || pkill -TERM -s "$ENG_SID"
    fi
    STOPPING=1
    ( printf '\x03' >&7 ) 2>/dev/null
}
engine_kill() {
    local n
    for n in 150 50; do
        _engine_alive || return 0
        engine_stop
        while [ "$n" -gt 0 ] && _engine_alive; do sleep 0.1; n=$((n - 1)); done
    done
    ! _engine_alive || kill "$ENG_PID" 2>/dev/null
}
engine_fake() {     # --preview. PREVIEW_FAIL=1 shows it with an app that does not install
    local s i list
    for s in "${SNAME[@]}"; do
        printf '\036step %s\r\n' "$s"
        case "$s" in
            Desktop) list="$(manifest_names 10-core)" ;; Fonts) list="$(manifest_names 30-fonts)" ;;
            Tools) list="$(manifest_names 40-apps)" ;; "Your apps") list="${APP_ITEMS[*]}" ;; *) list="1 2 3 4 5" ;;
        esac
        # shellcheck disable=SC2086
        set -- $list
        printf ':: Processing package changes...\r\n'
        i=0; for list in "$@"; do i=$((i + 1)); printf '(%d/%d) installing %s  [####] 100%%\r\n' $i $# "$list"; sleep 0.06; done
        [ "$s" != "Your apps" ] || [ -z "${PREVIEW_FAIL:-}" ] || printf '\036failed obs-studio\r\n'
    done
    if [ -n "${PREVIEW_FAIL:-}" ]; then printf '\036checks 141 1\r\n\036bad packages missing: obs-studio\r\n'
    else printf '\036checks 142 0\r\n'; fi
    printf '\036end\r\n'
}

STEP=-1 AT=0 BEFORE=0 STEP0=0 LO=0 HIGH=100 SPAN0=0 PAC=0 PHASE_='' NOW='' NAMED=0 DONE=0 TOOK=() SFAIL=()
to_step() {
    local i
    for i in "${!SNAME[@]}"; do [ "${SNAME[i]}" = "$1" ] && break; done
    [ "${SNAME[i]}" = "$1" ] && [ "$i" -gt "$STEP" ] || return 0     # two phases can share one
    if [ "$STEP" -ge 0 ]; then clock $((SECONDS - STEP0)); TOOK[STEP]=$CLOCK; fi
    STEP=$i AT=0 STEP0=$SECONDS BEFORE=0 NOW='' NAMED=0
    for ((i = 0; i < STEP; i++)); do BEFORE=$((BEFORE + SWEIGHT[i])); done
    to_span 0 100
}
to_span() { LO=$1 HIGH=$2 SPAN0=$SECONDS PAC=0 PHASE_='' NAMED=0; }
event() {
    local what="${1%% *}" rest="${1#* }"
    case "$what" in
        step) to_step "$rest" ;;
        # shellcheck disable=SC2086
        span) to_span $rest ;;
        now)  NOW=$rest NAMED=1 ;;
        password)
            # Checked on the first page, so once is enough; more often only if a ticket ran
            # out. Never without end: sudo would lock the account.
            [ "$PWSENT" -ge 5 ] || { PWSENT=$((PWSENT + 1)); ( printf '%s\n' "$PW" >&7 ) 2>/dev/null; } ;;
        checks) CHECKS_OK=${rest% *} CHECKS_BAD=${rest#* }; NOW="$((CHECKS_OK + CHECKS_BAD)) checked" ;;
        failed) FAILED+=("$rest"); SFAIL[STEP]=$((${SFAIL[STEP]:-0} + 1)) ;;
        phase-failed) PHASES_BAD+=("${SNAME[STEP]}"); SFAIL[STEP]=$((${SFAIL[STEP]:-0} + 1)) ;;
        bad)  BAD+=("$rest") ;;
        died) DIED=$rest ;;
        engine) ENG_SID=$rest ;;
        end)  ENDED=1 ;;
    esac
}
# One record of output. pacman, line by line as recorded 2026-12-24: downloading is the
# first 55%, its own checks up to 60, the packages up to 92 and the hooks the rest.
#
# No extglob and no pattern replacing in here: with those a line took 34 ms, pacman writes
# dozens a second while it downloads five things at once, and the screen stood still for
# good (2026-12-24, the first run in a virtual machine).
record() {
    local r="$1" a b what pct=100 at=-1
    case "$r" in *$'\036'*) event "${r#*$'\036'}"; return ;; esac
    # One file's own progress says nothing about the whole. Most lines are these.
    if [ "$PHASE_" = get ]; then case "$r" in *Total*) ;; *%) return ;; esac; fi
    while [[ $r == *$'\e['* ]]; do a=${r%%$'\e['*} b=${r#*$'\e['}; r=$a${b#*[A-Za-z]}; done
    IFS=$' \t\n' read -r r <<<"${r//$'\n'/ }"
    [ -n "$r" ] || return
    case "$r" in
        ::*Retrieving*)  PHASE_=get;   at=0; what=downloading ;;
        ::*Processing*)  PHASE_=do;    at=600 ;;
        ::*pre-trans*)   PHASE_=pre ;;
        ::*post-trans*)  PHASE_=after; at=920 ;;
        error:*|fatal:*|'✗'*) LASTERR="${r#✗ }" ;;
    esac
    if [[ $r == *% ]]; then
        [[ $r =~ ([0-9]+)%$ ]] && pct=${BASH_REMATCH[1]}
        if [ "$PHASE_" = get ]; then
            if [[ $r == Total* ]]; then at=$((55 * pct / 10)); fi
            [[ $r =~ ([0-9.]+\ [KMG]iB/s) ]] && what="downloading  ${BASH_REMATCH[1]}"
            r=''
        fi
    fi
    if [[ $r =~ ^\(\ *([0-9]+)/([0-9]+)\)\ (.*)$ ]]; then
        a=${BASH_REMATCH[1]} b=${BASH_REMATCH[2]} what="${BASH_REMATCH[3]%%  *}"
        what="${what%% \[*}"; what="${what%...}"; r="($a/$b) $what"
        [ "$b" -gt 0 ] || return
        case "$PHASE_:$what" in
            pre:*)   ;;
            after:*) at=$((920 + 80 * a / b)); what="${what,}" ;;
            *:checking*|*:loading*) at=$((550 + 50 * a / b)); what=checking ;;
            *)       PHASE_=do; [ "$a" -gt 0 ] || a=1
                     at=$((600 + 320 * ((a - 1) * 100 + pct) / (b * 100)))
                     what="${what#* }  $a/$b" ;;
        esac
    fi
    [ "$at" -le "$PAC" ] || PAC=$at
    # An AUR package has its own name up; what pacman does inside it is a detail.
    if [ -n "${what:-}" ] && [ "$NAMED" = 0 ]; then NOW=$what; fi
    if [ -n "$r" ] && [ "$r" != "$LASTLINE" ]; then
        LASTLINE=$r; LINES_+=("$r"); [ "${#LINES_[@]}" -lt 300 ] || LINES_=("${LINES_[@]: -100}")
    fi
}
pump() {
    local rec
    while IFS= read -r -d $'\r' rec <&6; do record "$REST$rec"; REST=''; done
    REST+=$rec
}
# How far along, of 1000. Inside a stretch of work pacman says so itself; for the rest it
# creeps by the clock, slower and slower, and never gets there on its own.
progress() {
    local t share n frac
    [ "$STEP" -ge 0 ] || return 0
    t=$((SECONDS - SPAN0)) share=$((SWEIGHT[STEP] * (HIGH - LO) / 100 + 1))
    frac=$((900 * t / (t + share))); [ "$PAC" -le "$frac" ] || frac=$PAC
    n=$((LO * 10 + (HIGH - LO) * frac / 100)); [ "$n" -le "$AT" ] || AT=$n
    n=$(((BEFORE * 1000 + SWEIGHT[STEP] * AT) / TOTAL)); [ "$n" -le "$DONE" ] || DONE=$n
    [ "$DONE" -le 995 ] || [ "$ENDED" = 1 ] || DONE=995
}

CLOCK="0s"
clock() { local s=$1; if [ "$s" -ge 60 ]; then printf -v CLOCK '%dm %02ds' $((s / 60)) $((s % 60)); else CLOCK="${s}s"; fi; }

SHOWLOG=0 ASKSTOP=0 AFOCUS=0 START0=0
body_install() {
    local i n=${#SNAME[@]} room first
    HINT="l log   ctrl c stop"; [ "$SHOWLOG" = 1 ] && HINT="l steps   ctrl c stop"
    clock $((SECONDS - START0))
    if [ "$ASKSTOP" = 1 ]; then
        HINT="←→ move   enter choose"
        head_line "Stop installing?" "$CLOCK"
        sp 1; p "$FG" "Starting it again later carries on from here."; e; e
        button "Keep going" $((AFOCUS == 0)); button "Stop" $((AFOCUS == 1)); e
        return
    fi
    if [ "$STOPPING" = 1 ]; then head_line "Stopping" "$CLOCK"; HINT="ctrl c again if it hangs"; else head_line "Installing" "$CLOCK"; fi
    room=$((BH - 3)); [ "$room" -gt "$n" ] && room=$n
    if [ "$SHOWLOG" = 1 ]; then
        first=$((${#LINES_[@]} - room)); [ "$first" -lt 0 ] && first=0
        for ((i = first; i < first + room; i++)); do sp 1; what="${LINES_[$i]:-}"; p "$DIM" "${what:0:BW-1}"; e; done
    else
        # Whatever is running stays in view on a short screen.
        first=$((STEP - room / 2)); [ "$first" -gt $((n - room)) ] && first=$((n - room)); [ "$first" -lt 0 ] && first=0
        for ((i = first; i < first + room; i++)); do
            sp 1
            if [ "$i" -lt "$STEP" ]; then
                if [ -n "${SFAIL[i]:-}" ]; then p "$WARN" "■"; p "$FG" "  ${SNAME[i]}"; pr "$WARN" "${SFAIL[i]} failed"
                else p "$OK" "■"; p "$FG" "  ${SNAME[i]}"; pr "$DIM" "${TOOK[i]:-}"; fi
            elif [ "$i" = "$STEP" ]; then pulse; p "$HI" "  ${SNAME[i]}"; pr "$ACC" "${NOW:0:BW-8-${#SNAME[i]}}"
            else p "$LINE" "■"; p "$DIM" "  ${SNAME[i]}"; fi
            e
        done
    fi
    e
    bar $((BW - 6)) "$DONE"; pr "$HI" "$((DONE / 10))%"; e
}
# -> 0 it ran to the end, 1 it stopped before that
screen_install() {
    local over=0
    STEP=-1 AT=0 BEFORE=0 DONE=0 NOW='' TOOK=() SFAIL=() SHOWLOG=0 ASKSTOP=0 START0=$SECONDS
    build_steps
    engine_start
    while :; do
        _engine_alive || over=1
        pump; progress
        [ "$over" = 0 ] || break
        draw install; key 0.1
        case "$K" in
            ctrlc) if [ "$STOPPING" = 1 ]; then engine_stop; else ASKSTOP=1 AFOCUS=0; fi ;;
            l) SHOWLOG=$((1 - SHOWLOG)) ;;
            left|right|tab|backtab) AFOCUS=$((1 - AFOCUS)) ;;
            esc) ASKSTOP=0 ;;
            enter) [ "$ASKSTOP" = 0 ] || { ASKSTOP=0; [ "$AFOCUS" = 0 ] || engine_stop; } ;;
        esac
    done
    exec 7>&- 6<&-
    wait "$ENG_PID" 2>/dev/null; ENG_PID=
    # For reading later: without the progress bars and colours it is a tenth of the size.
    if [ "$PREVIEW" = 0 ]; then
        sed 's/\r$//; s/.*\r//; s/\x1b\[[0-9;?]*[A-Za-z]//g; s/\x1e/== /' "$LOG" >"$UI_DIR/log" && cat "$UI_DIR/log" >"$LOG"
    fi
    clock $((SECONDS - START0))
    [ "$ENDED" = 1 ] && [ "$STOPPING" = 0 ]
}

# ═══ page 4: a finger ════════════════════════════════════════════════════
# scripts/fingerprint.sh does the enrolling, as it does for the settings menu; the counts
# are its (STAGES n, STAGE i). Shown only where the reader is one fprintd can drive and
# nobody has a finger in it yet.
FPN=8 FPI=0 FPSAID='' FPFAIL=0 FFOCUS=0
FP_SH="$HOME/.config/scripts/fingerprint.sh"
finger_wanted() {
    chosen fingerprint || return 1
    [ "$PREVIEW" = 0 ] || return 0
    local said; have fprintd-list && [ -x "$FP_SH" ] || return 1
    said="$(LC_ALL=C timeout 10 fprintd-list "$USER" 2>/dev/null)" || return 1
    case "$said" in *' - #'*) return 1 ;; *"No devices"*|'') return 1 ;; esac
}
body_finger() {
    head_line "Fingerprint"
    if [ "$FPFAIL" = 1 ]; then
        HINT="←→ move   enter choose"
        mark "$WARN" "That did not work"; e
        button "Try again" $((FFOCUS == 0)); button "Skip" $((FFOCUS == 1)); e
        return
    fi
    HINT="esc skip"
    sp 1; p "$FG" "Touch the reader with one finger, again and again"; e; e
    bar "$BW" $((FPI * 1000 / FPN)); e; e
    button "Skip" 1; sp 1; p "$DIM" "$FPSAID"; e
}
finger_start() {
    FPI=0 FPSAID='' FPFAIL=0 FFOCUS=0
    if [ "$PREVIEW" = 1 ]; then exec 4< <(echo STAGES 8; for i in 1 2 3 4 5 6 7 8; do sleep .4; echo "STAGE $i"; done; sleep .3; echo DONE)
    else exec 4< <(exec "$FP_SH" enroll "Fingerprint" 2>/dev/null); fi
    FP_PID=$!
}
finger_end() { kill "$FP_PID" 2>/dev/null; FP_PID=; exec 4<&-; }
screen_finger() {
    local a b rc
    flush; finger_start
    while :; do
        while :; do
            a=''; IFS=' ' read -r -t 0.01 a b <&4; rc=$?
            case "$a" in
                STAGES) [ "${b:-0}" -gt 0 ] 2>/dev/null && FPN=$b ;;
                STAGE)  FPI=$b FPSAID=''; [ "$FPI" -le "$FPN" ] || FPI=$FPN ;;
                RETRY)  case "$b" in short) FPSAID="Hold it a little longer" ;; centre) FPSAID="More in the middle" ;;
                                     lift) FPSAID="Lift it, then touch again" ;; *) FPSAID="Once more" ;; esac ;;
                FAIL)   FPFAIL=1 ;;
                DONE)   FPI=$FPN; draw finger; sleep 0.4; finger_end; return 0 ;;
            esac
            [ "$rc" = 0 ] || break
        done
        # Gone without a word: the reader went away.
        [ "$rc" -gt 128 ] || FPFAIL=1
        draw finger; key 0.1
        case "$K" in
            left|right|tab|backtab) FFOCUS=$((1 - FFOCUS)) ;;
            esc|ctrlc) finger_end; return 0 ;;
            enter) if [ "$FPFAIL" = 1 ] && [ "$FFOCUS" = 0 ]; then finger_end; finger_start
                   else finger_end; return 0; fi ;;
        esac
    done
}

# ═══ the last page ═══════════════════════════════════════════════════════
app_name() {        # what the list calls a package
    local i; for i in "${!APP_ITEMS[@]}"; do case " ${APP_ITEMS[i]} " in *" $1 "*) REPLY=${APP_NAMES[i]}; return ;; esac; done
    REPLY=$1
}
BTN=() DFOCUS=0 OUTCOME=done LOGSHOWN=''
body_done() {
    local i n=0 seen="|" bads=0
    HINT="←→ move   enter choose"
    case "$OUTCOME" in
        stopped)
            head_line "Stopped" "$CLOCK"
            sp 1; p "$FG" "Starting it again carries on from here."; e; e ;;
        broke)
            head_line "It could not go on" "$CLOCK"
            [ "$STEP" -lt 0 ] || mark "$ERR" "Stopped at: ${SNAME[STEP]}"
            i="${DIED:-$LASTERR}"
            while [ -n "$i" ] && [ "$n" -lt 4 ]; do sp 4; p "$FG" "${i:0:BW-4}"; e; i=${i:BW-4} n=$((n + 1)); done
            e; sp 1; p "$DIM" "All of it: $LOGSHOWN"; e; e ;;
        *)
            for i in "${BAD[@]}"; do case "$i" in "packages missing:"*) ;; *) bads=$((bads + 1)) ;; esac; done
            if [ $((${#FAILED[@]} + ${#PHASES_BAD[@]} + bads)) = 0 ]; then head_line "All set" "$CLOCK"
            elif [ $((${#FAILED[@]} + ${#PHASES_BAD[@]})) = 0 ]; then head_line "Installed" "$CLOCK"
            else head_line "Installed, but not all of it" "$CLOCK"; fi
            for i in "${FAILED[@]}"; do
                app_name "$i"; case "$seen" in *"|$REPLY|"*) continue ;; esac; seen+="$REPLY|"
                n=$((n + 1)); [ "$n" -gt 4 ] || mark "$WARN" "$REPLY did not install"
            done
            [ "$n" -le 4 ] || mark "$WARN" "and $((n - 4)) more"
            for i in "${PHASES_BAD[@]}"; do mark "$WARN" "$i did not finish"; done
            n=0; for i in "${BAD[@]}"; do
                case "$i" in "packages missing:"*) continue ;; esac
                n=$((n + 1)); [ "$n" -gt 2 ] || mark "$WARN" "$i"
            done
            if [ "$CHECKS_BAD" = 0 ]; then mark "$OK" "All $CHECKS_OK checks passed"
            else mark "$OK" "$CHECKS_OK of $((CHECKS_OK + CHECKS_BAD)) checks passed"; fi
            # EVE is on whichever of the four was picked; with none she says so herself.
            if chosen claude-code; then sp 1; p "$ACC" "■"; p "$FG" "  Run "; p "$ACC" "claude"; p "$FG" " once after this, to sign EVE in"; e
            elif chosen openai-codex || chosen agy || chosen opencode; then mark "$ACC" "Sign EVE in after this: Settings, AI, Agent"; fi
            [ "$CHECKS_BAD${#FAILED[@]}${#PHASES_BAD[@]}" = 000 ] || { sp 4; p "$DIM" "Log: $LOGSHOWN"; e; }
            e ;;
    esac
    for i in "${!BTN[@]}"; do button "${BTN[i]}" $((DFOCUS == i)); done
    e
}
# -> the pressed button, in REPLY
screen_done() {
    DFOCUS=0
    draw "done"; flush
    while :; do
        draw "done"; key 0.5
        case "$K" in
            left|backtab) [ "$DFOCUS" = 0 ] || DFOCUS=$((DFOCUS - 1)) ;;
            right) [ "$DFOCUS" = $((${#BTN[@]} - 1)) ] || DFOCUS=$((DFOCUS + 1)) ;;
            tab) DFOCUS=$(((DFOCUS + 1) % ${#BTN[@]})) ;;
            ctrlc) REPLY="Not now"; return ;;
            enter) REPLY=${BTN[DFOCUS]}; return ;;
        esac
    done
}

# ═══ the walk ════════════════════════════════════════════════════════════
ui_main() {
    local at=start rc=0
    set +e +o pipefail
    export LC_ALL=C.UTF-8      # ${#x} has to count characters, not bytes
    [ -r /etc/arch-release ] || die "this installer is Arch-specific (/etc/arch-release not found)"
    [ "$(id -u)" -ne 0 ] || die "do not run this as root: it installs into \$HOME and calls sudo where it must"
    have sudo || die "sudo is required and not installed"
    load_choices
    UI_DIR="$(mktemp -d)"
    LOG="$STATE_DIR/install.log"; [ "$PREVIEW" = 0 ] || LOG="$UI_DIR/preview.log"
    mkdir -p "$(dirname "$LOG")"; LOGSHOWN="${LOG/#"$HOME"/\~}"
    UI_TTY="$(stty -g)"
    trap leave EXIT
    trap 'exit 130' INT TERM HUP
    trap 'RESIZED=1' WINCH
    # Ctrl+C is a key here, or it would hit sudo, script and this at once. Unset rather than
    # signals off (-isig): every `read -n1` turns those back on.
    stty -echo -ixon intr undef quit undef susp undef
    printf '\e[?1049h\e[?25l'
    set_theme
    while :; do
        case "$at" in
            start)   screen_start; [ "${#NAME[@]}" -gt 0 ] || load_lists; at=setup SFOCUS=0; flush ;;
            setup)   if screen_setup; then keep_choices; at=install; else at=start; fi ;;
            install) if screen_install; then OUTCOME="done"; at=finger
                     elif [ "$STOPPING" = 1 ]; then OUTCOME=stopped at="done"
                     else OUTCOME=broke at="done"; fi ;;
            finger)  ! finger_wanted || screen_finger; at="done" ;;
            done)
                rc=0; [ "$OUTCOME" = "done" ] && [ "$CHECKS_BAD${#FAILED[@]}${#PHASES_BAD[@]}" = 000 ] || rc=1
                case "$OUTCOME$rc" in
                    done0) BTN=("Reboot" "Not now") ;;
                    done1) BTN=("Reboot" "Try again" "Not now") ;;
                    stopped*) BTN=("Continue" "Quit") ;;
                    *)     BTN=("Try again" "Quit") ;;
                esac
                screen_done
                case "$REPLY" in "Try again"|Continue) at=install; continue ;; esac
                break ;;
        esac
    done
    leave
    [ "$PREVIEW" = 0 ] || { echo "That was the preview. Nothing was installed."; exit 0; }
    if [ "$REPLY" = Reboot ]; then
        echo "Rebooting."
        if [ "$NOPASS" = 1 ]; then sudo -n systemctl reboot; else printf '%s\n' "$PW" | sudo -S -p '' systemctl reboot; fi
        exit "$rc"
    fi
    case "$OUTCOME" in
        done) printf 'Installed. The desktop starts after a reboot:  systemctl reboot\nLog: %s\n' "$LOGSHOWN" ;;
        *)    printf 'Not finished. Run it again and it carries on:  %s\nLog: %s\n' "${SCRIPT_DIR/#"$HOME"/\~}/install.sh" "$LOGSHOWN" ;;
    esac
    exit "$rc"
}
