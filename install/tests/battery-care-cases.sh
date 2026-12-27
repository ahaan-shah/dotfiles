#!/usr/bin/env bash
# battery-care.sh against an emulated EC that misbehaves the way the real one
# was measured to: stopped stays stopped until 100 is written or the charger is
# replugged, and the threshold file only echoes the last write. It proves the
# script's decisions, not the hardware. Touches nothing outside its temp dir.
set -uo pipefail
S="$(cd "$(dirname "$0")/../../scripts" && pwd)/battery-care.sh"
T="$(mktemp -d)" || exit 1
trap 'rm -rf "${T:?}"' EXIT
mkdir -p "$T"/{bin,ps/BAT0,ps/ADP1,run,state,cfg}
export PATH="$T/bin:$PATH" T BATTERY_CARE_PS="$T/ps" XDG_RUNTIME_DIR="$T/run" \
       XDG_STATE_HOME="$T/state" XDG_CONFIG_HOME="$T/cfg" BATTERY_CARE_CLOCK="$T/clock" BATTERY_CARE_POLL=0
B="$T/ps/BAT0"
cat > "$T/bin/asusctl" <<'X'
#!/usr/bin/env bash
[ -e "$T/refuse$3" ] && exit 1
echo "$3" > "$T/ps/BAT0/charge_control_end_threshold"; echo "$3" >> "$T/writes"
if [ "$3" = 100 ]; then [ -e "$T/dead" ] || rm -f "${T:?}/stopped"
elif [ "$(cat "$T/ps/BAT0/capacity")" -ge "$3" ] || [ -e "$T/recap_parks" ]; then touch "$T/stopped"; fi
"$T/bin/ec"
X
cat > "$T/bin/ec" <<'X'
#!/usr/bin/env bash
b="$T/ps/BAT0"
if [ "$(cat "$T/ps/ADP1/online")" = 0 ]; then echo Discharging > "$b/status"; echo 900000 > "$b/current_now"
elif [ -e "$T/stopped" ]; then echo "Not charging" > "$b/status"; echo 0 > "$b/current_now"
else echo Charging > "$b/status"; echo 1900000 > "$b/current_now"; fi
X
printf '#!/bin/sh\necho "$*" >> "$T/told"\n' > "$T/bin/notify-send"
printf '#!/bin/sh\n[ ! -e "$T/noasusd" ]\n' > "$T/bin/systemctl"
chmod +x "$T"/bin/*; echo Battery > "$B/type"; echo Mains > "$T/ps/ADP1/type"

pass=0; fail=0
ok() { if [ "$2" = "$3" ]; then pass=$((pass+1)); else fail=$((fail+1)); echo "FAIL $1: want '$2' got '$3'"; fi; }
forget() { rm -rf "${T:?}/run/battery-care"; }
unpark() { rm -f "${T:?}/stopped"; ec; }
park() { touch "$T/stopped"; ec; }
fresh() { # capacity ac limit [stopped]
    forget
    local f; for f in writes told stopped dead recap_parks noasusd refuse80 refuse100; do rm -f "${T:?}/$f"; done
    touch "$T/writes" "$T/told"; echo 1000 > "$T/clock"
    echo "$1" > "$B/capacity"; echo "$2" > "$T/ps/ADP1/online"; echo "$3" > "$B/charge_control_end_threshold"
    [ -n "${4:-}" ] && touch "$T/stopped"; ec; }
ticks() { local i; for ((i=0;i<$1;i++)); do "$S" guard; echo $(( $(cat "$T/clock") + ${2:-30} )) > "$T/clock"; done; }
lim() { cat "$B/charge_control_end_threshold"; }
st() { cat "$B/status"; }
writes() { paste -sd' ' "$T/writes"; }
told() { grep -c . "$T/told"; }

# The switch
fresh 60 1 100; "$S" on;            ok "on writes 80" 80 "$(lim)"; ok "still charging" Charging "$(st)"; ok "get on" on "$("$S" get)"
fresh 80 1 80 s; "$S" off;          ok "off restarts a held pack" Charging "$(st)"; ok "get off" off "$("$S" get)"; ok "quiet" 0 "$(told)"
fresh 60 1 80 s; touch "$T/dead"; "$S" off; ok "off that does not restart says so" 1 "$(told)"
fresh 60 0 80; "$S" off;            ok "off on battery is quiet" 0 "$(told)"
fresh 60 1 100; touch "$T/refuse80"; "$S" on; ok "refused on stays 100" 100 "$(lim)"; ok "and says so" 1 "$(told)"
fresh 60 1 80; touch "$T/refuse100"; "$S" off; ok "refused off exits 1" 1 $?; ok "and says so" 1 "$(told)"

# The guard keeps its hands off
fresh 80 1 80 s; ticks 40;          ok "held at 80: no writes" "" "$(writes)"
fresh 95 1 80 s; ticks 40;          ok "above the limit: no writes" "" "$(writes)"
fresh 74 1 80 s; ticks 40;          ok "inside the margin: no writes" "" "$(writes)"
fresh 50 0 80; ticks 40;            ok "on battery: no writes" "" "$(writes)"
fresh 50 1 80; ticks 40;            ok "charging: no writes" "" "$(writes)"
fresh 50 1 100 s; ticks 40;         ok "switch off: never touched" "" "$(writes)"
fresh 60 1 80 s; ticks 5; unpark; ticks 1; park; ticks 5; ok "a charging reading resets the clock" "" "$(writes)"
fresh 60 1 80 s; ticks 6 600;       ok "ticks across sleep are not evidence" "" "$(writes)"

# The rescue
fresh 70 1 80 s; ticks 6;           ok "150 s is not a stall yet" "" "$(writes)"
ticks 1;                            ok "180 s is: 100" 100 "$(writes)"; ok "switch still on mid-rescue" on "$("$S" get)"
ticks 10;                           ok "then 80, once" "100 80" "$(writes)"; ok "charging" Charging "$(st)"
                                    ok "idle again" "idle 0" "$("$S" state | sed 's/.*phase=//')"; ok "silent" 0 "$(told)"
fresh 60 1 80; echo 0 > "$B/current_now"; ticks 7; ok "Charging at 0 A is a stall" 100 "$(writes)"
fresh 60 1 80 s; ticks 7; echo 81 > "$B/capacity"; ticks 10; ok "past 80 before the rescue ends: limit back" 80 "$(lim)"

# The rescue going wrong
fresh 60 1 80 s; touch "$T/dead"; ticks 20; ok "dead: stays at 100" 100 "$(lim)"; ok "dead: told once" 1 "$(told)"; ok "dead: reads off" off "$("$S" get)"
fresh 60 1 80 s; touch "$T/recap_parks"; ticks 20; ok "80 parks it again: ends at 100" "100 80 100" "$(writes)"; ok "and charging" Charging "$(st)"; ok "told" 1 "$(told)"
fresh 60 1 80 s; ticks 7; "$S" off; ticks 20; ok "off mid-rescue wins" 100 "$(lim)"
fresh 60 1 80 s; ticks 7; "$S" on; ticks 10; ok "on mid-rescue" 80 "$(lim)"
fresh 60 1 80 s; ticks 7; echo 0 > "$T/ps/ADP1/online"; ec; ticks 1; ok "unplugged mid-rescue: 80 back" 80 "$(lim)"
fresh 60 1 80 s; ticks 7; touch "$T/refuse80"; ticks 10; ok "80 refused after rescue: 100" 100 "$(lim)"; ok "told" 1 "$(told)"
fresh 60 1 80 s; ticks 7; forget; ticks 20; ok "crash mid-rescue leaves 100" 100 "$(lim)"
fresh 60 1 80 s; for _ in 1 2 3 4; do park; ticks 14; done; ok "fourth rescue in a day: off" 100 "$(lim)"; ok "told" 1 "$(told)"

# Missing pieces
fresh 60 1 80 s; touch "$T/noasusd"; ticks 20; ok "no asusd: hidden" "" "$("$S" get)"; ok "and untouched" "" "$(writes)"
fresh 60 1 80 s; echo junk > "$B/capacity"; ticks 20; ok "unreadable capacity: no writes" "" "$(writes)"
echo "$pass passed, $fail failed"; [ "$fail" -eq 0 ]
