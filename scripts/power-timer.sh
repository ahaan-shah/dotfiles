#!/usr/bin/env bash
# power-timer.sh — the wait behind the power menu's Schedule page. Replaces
# sleep-timer.sh (the `ninitimes` alias), which could only sleep and could not
# be cancelled or seen once started.
#
#   power-timer.sh run <key> <epoch> <label> <command> [args…]
#   power-timer.sh status      prints "<key> <epoch> <token>", or nothing
#   power-timer.sh cancel
#
# What each key RUNS stays in shell/PowerMenu.qml and arrives here as the
# command, so a scheduled Sleep and a pressed one cannot become two different
# things. The wait is out here, not a QML Timer, because SUPER+K restarts the
# shell and would take the timer with it.
#
# `run` stays in the foreground: the caller detaches it (setsid, </dev/null,
# >/dev/null 2>&1), or it dies of SIGPIPE like anything else a Quickshell
# Process starts.
#
# There is one schedule at a time and the state file IS it: a waiting timer
# whose line is no longer in there exits without doing anything. Cancelling is
# therefore deleting the file and scheduling again is overwriting it, with no
# pid to find or kill. It lives in the runtime dir, so a reboot forgets it.
set -u

state="${XDG_RUNTIME_DIR:-/run/user/$(id -u)}/hyprahaan-power"
note() { command -v notify-send >/dev/null 2>&1 && notify-send -a Power "$@"; }

case "${1:-}" in
status)
    cat "$state" 2>/dev/null
    exit 0 ;;
cancel)
    rm -f "$state"
    exit 0 ;;
run)
    [ $# -ge 5 ] || exit 2
    key=$2 at=$3 label=$4
    shift 4
    [[ $at =~ ^[0-9]+$ ]] || exit 2
    when=$(date -d "@$at" '+%I:%M %p')
    mine="$key $at $$-$EPOCHSECONDS"
    printf '%s\n' "$mine" > "$state" || exit 1
    note "$label at $when" "Cancel it from the power menu"

    # Short sleeps against the wall clock, not one long one: `sleep` stops
    # counting while the machine is suspended, so a single one would fire late
    # by however long the lid was shut.
    while left=$((at - EPOCHSECONDS)); ((left > 0)); do
        sleep $((left < 20 ? left : 20))
        [ "$(cat "$state" 2>/dev/null)" = "$mine" ] || exit 0
    done
    rm -f "$state"

    # Suspended straight through the time. Doing it now would shut the machine
    # down in the face of whoever just opened the lid.
    if ((left < -60)); then
        note "$label skipped" "The machine was asleep at $when"
        exit 0
    fi
    exec "$@" ;;
*)
    echo "usage: ${0##*/} run <key> <epoch> <label> <command>… | status | cancel" >&2
    exit 2 ;;
esac
