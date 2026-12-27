#!/usr/bin/env bash
# battery-care.sh  {get | on | off | toggle | state | guard | watch}
#
# Battery care: stop charging at 80%. Third attempt; the first two are in the
# system map (shelved.html#chargecap, hardware.html#chargelimit).
#
# ── What the EC does, measured 2026-12-27 ────────────────────────────────
#   · It obeys 60, 80 and 100 and silently IGNORES every other value tried
#     (65, 70, 75, 90, 95), keeping what it had. Stopped at 73% by a 60, each
#     of those left it stopped; 80 and 100 restarted it. Charging at 66%, a
#     "65" was ignored and it went on to 70%. TLP's docs say the same of some
#     ASUS laptops (40, 60, 80; 40 is untried here).
#   · charge_control_end_threshold is asus-wmi's memory of the last write, so
#     an ignored value reads back as if it had been taken.
#   · That is very likely September's "won't charge" (77%, limit 79 then 90,
#     18 min stopped), put down at the time to hysteresis. It is not that:
#     60 -> 80 at 65% restarts within 5 s.
#   · 100 restarted a pack held at 80 in 2-3 s, five times out of five.
#
# ── So, the rules here ───────────────────────────────────────────────────
#   1. Two values only, 80 and 100, both obeyed. Never add a slider: a value
#      the EC ignores looks set and is not.
#   2. One owner: asusd. It stores the limit and writes it at boot and on
#      resume. Nothing here keeps a second copy of the setting, and UPower's
#      own charge threshold stays unused.
#   3. Never dip or nudge the limit to "re-arm" it. Both parked the pack.
#   4. Every doubt ends at 100. Charging past 80 is an annoyance; not charging
#      is a dead laptop.
#
# ── The guard ────────────────────────────────────────────────────────────
# One short step per call (battery_notify.sh calls it every 30 s), so the lock
# is never held across a wait and `off` is never stuck behind a rescue.
#
#   idle ──on AC, 10+ below the limit, not charging for STALL_S──▶ rescue
#   rescue: limit 100. Charging for HOLD_S ──▶ limit 80, verify
#                      no charge within GIVEUP_S ──▶ give up
#   verify: still charging after HOLD_S ──▶ idle.  Stopped again ──▶ give up
#   give up: stay at 100, which is the switch reading off, and say so.
#
# The phase lives in XDG_RUNTIME_DIR, so dying mid-rescue leaves 100.
set -uo pipefail

CARE=80
MARGIN=10          # the EC's own resume point below 80 is still unmeasured
STALL_S=180        # status lags AC by seconds here, so one reading is nothing
HOLD_S=60
GIVEUP_S=60
GAP_S=100          # ticks further apart than this are not continuous evidence
MAX_RESCUES=3      # per 24 h; more means the limit does not work here

# Seams for install/tests/battery-care-cases.sh.
PS="${BATTERY_CARE_PS:-/sys/class/power_supply}"
RUN="${XDG_RUNTIME_DIR:-/tmp}/battery-care"
STATE="${XDG_STATE_HOME:-$HOME/.local/state}/hyprahaan"
LOG="$STATE/battery-care.log"
HW_ENV="${XDG_CONFIG_HOME:-$HOME/.config}/scripts/hardware.env"
mkdir -p "$RUN" "$STATE" || exit 1

# Boot clock, not wall clock: it counts sleep and never jumps.
now() {
    if [ -n "${BATTERY_CARE_CLOCK:-}" ]; then cat "$BATTERY_CARE_CLOCK"; return; fi
    local up _; read -r up _ < /proc/uptime; echo "${up%.*}"
}
rd() { cat "$1" 2>/dev/null || true; }
log() {
    echo "$(date '+%F %T') $*" >> "$LOG"
    # Bounded: the notifier's unbounded log reached 16.6 MB before anyone looked.
    if [ "$(wc -l < "$LOG")" -gt 4000 ]; then
        tail -n 3000 "$LOG" > "$LOG.new" && mv "$LOG.new" "$LOG"
    fi
}
tell() { notify-send -u "$1" "$2" "$3" -h string:x-canonical-private-synchronous:battery-care >/dev/null 2>&1 || true; }

battery() {
    local name="" b
    # By pattern, never sourced: the rule power-profile.sh reads it by.
    [ -r "$HW_ENV" ] && name="$(sed -n 's/^BATTERY="\(.*\)"$/\1/p' "$HW_ENV" | head -1)"
    if [ -n "$name" ] && [ -d "$PS/$name" ]; then echo "$PS/$name"; return; fi
    for b in "$PS"/BAT*; do [ -d "$b" ] && { echo "$b"; return; }; done
}
B="$(battery)"

on_ac() {
    local d
    for d in "$PS"/*; do
        case "$(rd "$d/type")" in Mains|USB) [ "$(rd "$d/online")" = 1 ] && return 0 ;; esac
    done
    return 1
}
# Both halves: "Charging" with no current is a stopped pack too.
charging() { [ "$(rd "$B/status")" = Charging ] && [ "$(rd "$B/current_now")" != 0 ]; }
capacity() { local c; c="$(rd "$B/capacity")"; [[ "$c" =~ ^[0-9]+$ ]] && echo "$c" || echo -1; }
limit()    { local l; l="$(rd "$B/charge_control_end_threshold")"; [[ "$l" =~ ^[0-9]+$ ]] && echo "$l"; }

available() {
    [ -n "$B" ] && [ -e "$B/charge_control_end_threshold" ] || return 1
    command -v asusctl >/dev/null 2>&1 && systemctl is-active --quiet asusd 2>/dev/null
}
# The read-back catches a refused write. It says nothing about the EC.
write_limit() {
    timeout 8 asusctl battery limit "$1" >/dev/null 2>&1
    if [ "$(limit)" = "$1" ]; then log "limit $1 ($2)"; return 0; fi
    log "FAILED to write limit $1 ($2), reads '$(limit)'"; return 1
}

phase()     { local p; p="$(rd "$RUN/phase")"; echo "${p:-idle 0}"; }
set_phase() { echo "$1 $2" > "$RUN/phase"; }
clear_run() { rm -f "$RUN/phase" "$RUN/stall"; }
lock()      { exec 9> "$RUN/lock"; flock "$@" 9; }

get() {
    available || return 0                 # empty hides the row in the panel
    local p l; p="$(phase)"; l="$(limit)"
    # Mid-rescue the limit is 100 for a minute; the setting is still on.
    if [ "${p%% *}" = rescue ] || { [ -n "$l" ] && [ "$l" -lt 100 ]; }; then echo on; else echo off; fi
}

turn_on() {
    available || { echo "battery-care: needs asusd and a battery with a limit" >&2; return 1; }
    lock -w 15 || return 1
    clear_run
    write_limit "$CARE" "switched on" && return 0
    write_limit 100 "on failed"
    tell critical "Battery care" "Could not set the limit. The battery charges to 100%."
    return 1
}

turn_off() {
    # Bounded wait, then write anyway: nothing may keep "off" from happening.
    lock -w 10 || log "off: lock busy, writing regardless"
    clear_run
    if ! write_limit 100 "switched off"; then
        tell critical "Battery care" "Could not remove the 80% limit. In a terminal: asusctl battery limit 100"
        return 1
    fi
    flock -u 9
    # Behaviour, not the read-back. Above 95 a full pack may rightly refuse.
    on_ac && [ "$(capacity)" -lt 95 ] || return 0
    local i
    for ((i = 0; i < 20; i++)); do
        charging && { log "charging ${i}s after off"; return 0; }
        [ "$(limit)" = 100 ] && on_ac || return 0       # switched back, or unplugged
        sleep "${BATTERY_CARE_POLL:-1}"
    done
    log "NOT charging 20s after off at $(capacity)%"
    tell critical "Battery is not charging" "Unplug the charger and plug it back in."
    return 1
}

give_up() {
    write_limit 100 "gave up: $1"
    clear_run
    tell critical "Battery care turned off" "The battery stopped charging at $(capacity)%. If it is still not charging, unplug the charger and plug it back in."
}

guard() {
    available || return 0
    lock -n || return 0
    local t p since cap l seen last first
    t="$(now)"; read -r p since <<< "$(phase)"; cap="$(capacity)"; l="$(limit)"

    # A line per change, only while the limit is in play: the evidence the
    # hardware tests are read from.
    if [ "$p" != idle ] || { [ -n "$l" ] && [ "$l" -lt 100 ]; }; then
        seen="ac=$(on_ac && echo 1 || echo 0) $(rd "$B/status") ${cap}% limit=$l $p"
        [ "$seen" = "$(rd "$RUN/seen")" ] || { echo "$seen" > "$RUN/seen"; log "$seen"; }
    fi
    [ "$cap" -ge 0 ] && [ -n "$l" ] || return 0

    case "$p" in
    rescue)
        # Unplugged: the replug re-arms the EC by itself, so just restore.
        if ! on_ac; then
            clear_run
            write_limit "$CARE" "rescue cut short by unplugging" || write_limit 100 "restore failed"
        elif charging; then
            [ -e "$RUN/stall" ] || echo "$t $t" > "$RUN/stall"     # charging since
            read -r first _ < "$RUN/stall"
            if [ $((t - first)) -ge "$HOLD_S" ]; then
                rm -f "$RUN/stall"
                if write_limit "$CARE" "rescue: charging again"; then set_phase verify "$t"
                else give_up "could not restore the limit"; fi
            fi
        else
            rm -f "$RUN/stall"
            [ $((t - since)) -lt "$GIVEUP_S" ] || give_up "100 did not restart charging"
        fi
        return 0 ;;
    verify)
        if ! on_ac || [ "$l" -ge 100 ]; then clear_run
        elif charging || [ "$cap" -ge $((l - 2)) ]; then
            [ $((t - since)) -lt "$HOLD_S" ] || { log "rescue held"; clear_run; }
        elif [ $((t - since)) -ge 20 ]; then give_up "stopped again after the rescue"; fi
        return 0 ;;
    esac

    if [ "$l" -ge 100 ] || ! on_ac || charging || [ "$cap" -gt $((l - MARGIN)) ]; then
        rm -f "$RUN/stall"; return 0
    fi
    first="$t"; last="$t"
    [ -r "$RUN/stall" ] && read -r first last < "$RUN/stall"
    [ $((t - last)) -le "$GAP_S" ] || first="$t"
    echo "$first $t" > "$RUN/stall"
    [ $((t - first)) -ge "$STALL_S" ] || return 0

    rm -f "$RUN/stall"
    log "STALL: on AC at ${cap}%, limit $l, $(rd "$B/status")"
    # In the runtime dir on purpose: a reboot starts the count again.
    echo "$t" >> "$RUN/rescues"
    if [ "$(awk -v t="$t" 't - $1 < 86400' "$RUN/rescues" | grep -c .)" -gt "$MAX_RESCUES" ]; then
        give_up "more than $MAX_RESCUES rescues in a day"
    elif write_limit 100 "rescue"; then set_phase rescue "$t"
    else tell critical "Battery is not charging" "Unplug the charger and plug it back in."; fi
}

case "${1:-}" in
    get)    get ;;
    on)     turn_on ;;
    off)    turn_off ;;
    toggle) if [ "$(get)" = on ]; then turn_off; else turn_on; fi ;;
    guard)  guard ;;
    # The guard without the notifier, for running it from the repo.
    watch)  while :; do "$0" guard; sleep 30; done ;;
    state)  echo "care=$(get) limit=$(limit) capacity=$(capacity) status=$(rd "$B/status") ac=$(on_ac && echo 1 || echo 0) phase=$(phase)" ;;
    *)      echo "usage: battery-care.sh {get|on|off|toggle|state|guard|watch}" >&2; exit 2 ;;
esac
