#!/usr/bin/env bash
# wifi-connect.sh — the Wi-Fi panel's Connect button (shell/Bar.qml, wifiConnect).
#
#   wifi-connect.sh SSID [UUID]
#   env WIFI_PSK      the password, when one was typed (env, not argv: argv is
#                     world-readable in /proc; nmcli still sees it, briefly)
#   env WIFI_KEYMGMT  wpa-psk (default) | sae, for a profile created here
#
# Exit 0 = NetworkManager reports the link activated. Otherwise one line on
# stderr, which the panel shows as is, prefixed with a tag it branches on:
#   auth:     probably the password — the panel reopens the prompt
#   absent:   not in a fresh scan
#   noanswer: the AP never answered (asleep hotspot, out of range)
#   other:    anything else
#
# Why a script and not the one-line nmcli it replaced (2026-12-11, Ahaan:
# "kept bugging out and not connecting ... impala where everything worked").
# The journal of that afternoon showed three separate faults:
#
#  1. A STALE SCAN. With wifi.backend=iwd, iwd connects to the BSS it last
#     saw. While the laptop sits on another network iwd does not rescan, and a
#     phone hotspot that dozed off is not there any more: `connect-info ...
#     signal: -91` for a phone on the desk, then `authentication-timeout` /
#     `connect-failed, status: 1` within 50 ms. impala works because you scan
#     in it first, and an active scan's probe requests are what wake an iPhone
#     hotspot. So: scan, wait for the scan to land, then connect.
#  2. EVERY FAILURE READ AS "WRONG PASSWORD". NM maps any iwd Network.Connect
#     error to reason 'no-secrets', so nmcli printed "Secrets were required"
#     for a hotspot that never answered. The panel turned that into "Incorrect
#     password", and retyping it — or forgetting the network and retyping —
#     could never help. iwd's own journal lines tell the cases apart; see
#     classify() below.
#  3. DUPLICATE PROFILES. `nmcli device wifi connect SSID password X` makes a
#     new profile named "SSID 1", "SSID 2"... whenever the existing one does not
#     match exactly; this machine had Airtel_para_1257 and four numbered
#     copies. A new network now gets exactly one profile from `connection add`,
#     a known one is modified in place, and a profile made here and never
#     brought up is deleted again.
#
# One retry, after another scan: a hotspot that was asleep for the first try
# is very often awake for the second. A scan on this card takes ~2.3 s
# (iwd's Station.Scanning, measured).

set -uo pipefail

ssid=${1:?usage: wifi-connect.sh SSID [UUID]}
uuid=${2:-}
psk=${WIFI_PSK:-}
keymgmt=${WIFI_KEYMGMT:-wpa-psk}
created=""

die() { printf '%s\n' "$1" >&2; exit "${2:-1}"; }

IF=$(nmcli -t -f DEVICE,TYPE device 2>/dev/null | awk -F: '$2=="wifi"{print $1; exit}')
[ -n "$IF" ] || die "other:No Wi-Fi device found"
# iwd's Station object for $IF, whose Scanning property is the one reliable
# "has the scan landed" signal. NM's LastScan is not: measured, it moved 40 ms
# after one rescan request (too soon to be a scan) and not at all within 8 s
# after the next. Scanning read true for ~2.3 s after a request, then false.
station=""
for o in $(busctl tree net.connman.iwd --list 2>/dev/null | grep -E '^/net/connman/iwd/[0-9]+/[0-9]+$'); do
    n=$(busctl get-property net.connman.iwd "$o" net.connman.iwd.Device Name 2>/dev/null | awk '{print $2}')
    [ "$n" = "\"$IF\"" ] && { station=$o; break; }
done
scanning() {
    busctl get-property net.connman.iwd "$station" net.connman.iwd.Station Scanning 2>/dev/null \
        | awk '{print $2}'
}

# Ask for a scan and wait for it to land: Scanning goes true, then false;
# 10 s cap. If it never goes true within ~1 s the request was refused or
# folded into one that just finished, which is as good. Off iwd (no
# Station object) it is a flat 3 s, about one scan.
fresh_scan() {
    nmcli device wifi rescan ifname "$IF" >/dev/null 2>&1
    [ -n "$station" ] || { sleep 3; return 0; }
    local seen=""
    for i in $(seq 40); do
        if [ "$(scanning)" = true ]; then seen=1
        elif [ -n "$seen" ] || [ "$i" -gt 4 ]; then return 0
        fi
        sleep 0.25
    done
}

# grep -c, not -q: see CLAUDE.md, pipefail and an early-exiting grep.
in_scan() {
    [ "$(nmcli -t -f SSID device wifi list ifname "$IF" --rescan no 2>/dev/null \
         | sed 's/\\:/:/g' | grep -cxF -- "$ssid")" -gt 0 ]
}

# What iwd itself said since $1 (a journalctl --since value). Readable without
# root here (wheel); when it is not, everything falls through to "other".
classify() {
    local log; log=$(journalctl -u iwd --since "$1" --no-pager -o cat 2>/dev/null)
    # Reason 15 is "4-way handshake timeout", 2 "previous auth no longer
    # valid": what a WPA2 AP sends for a wrong key. 23 is 802.1X failure.
    if printf '%s\n' "$log" | grep -cE 'connect-failed, reason: (2|15|23)$|handshake' >/dev/null; then
        echo auth
    elif printf '%s\n' "$log" | grep -cE 'authentication-timeout|association-timeout|connect-timeout' >/dev/null; then
        echo noanswer
    else
        echo other
    fi
}

# ── 1. a scan that is actually fresh, and the network in it ──────────────
fresh_scan
in_scan || { fresh_scan; in_scan; } \
    || die "absent:$ssid isn't in range — if it's a hotspot, make sure it's on" 3

# ── 2. the profile to bring up ───────────────────────────────────────────
if [ -n "$uuid" ] && [ -n "$psk" ]; then
    # A key typed for a saved network goes INTO its profile, so it holds for
    # every later connect. Only set key-mgmt when the profile has none: iwd
    # picks PSK or SAE on its own from a wpa-psk profile, and an existing
    # value (sae, say) is better than our guess.
    km=$(nmcli -g 802-11-wireless-security.key-mgmt connection show uuid "$uuid" 2>/dev/null)
    if [ -n "$km" ]; then
        nmcli connection modify uuid "$uuid" wifi-sec.psk "$psk" 2>/dev/null
    else
        nmcli connection modify uuid "$uuid" wifi-sec.key-mgmt "$keymgmt" wifi-sec.psk "$psk" 2>/dev/null
    fi || die "other:Couldn't save the password"
elif [ -z "$uuid" ]; then
    sec=()
    [ -n "$psk" ] && sec=(wifi-sec.key-mgmt "$keymgmt" wifi-sec.psk "$psk")
    out=$(nmcli connection add type wifi ifname "$IF" con-name "$ssid" ssid "$ssid" "${sec[@]}" 2>&1) \
        || die "other:${out#Error: }"
    uuid=$(printf '%s\n' "$out" | sed -n 's/.*(\([0-9a-f-]\{36\}\)).*/\1/p')
    [ -n "$uuid" ] || die "other:Couldn't create a profile for $ssid"
    created=$uuid
fi

# ── 3. bring it up, once more after a rescan if the first try fails ──────
up() { nmcli -w 30 connection up uuid "$uuid" ifname "$IF" 2>&1 >/dev/null; }

since=$(date '+%Y-%m-%d %H:%M:%S')
if err=$(up); then exit 0; fi
fresh_scan
since=$(date '+%Y-%m-%d %H:%M:%S')
if err=$(up); then exit 0; fi

kind=$(classify "$since")
# A profile made by this attempt and never up is noise: drop it, so the
# network is new again next time and asks for its password.
[ -n "$created" ] && nmcli connection delete uuid "$created" >/dev/null 2>&1

case $kind in
    auth)     die "auth:Wrong password for $ssid" 4 ;;
    noanswer) die "noanswer:$ssid didn't answer — if it's a hotspot, open its settings to wake it" 5 ;;
esac
# NM's own text for an iwd failure is always "Secrets were required", which
# is not a finding; say what is known instead.
if printf '%s' "$err" | grep -ciE 'secrets were required|no secrets' >/dev/null; then
    [ -n "$psk$created" ] || [ -n "$(nmcli -g 802-11-wireless-security.key-mgmt connection show uuid "$uuid" 2>/dev/null)" ] \
        && die "auth:Couldn't connect to $ssid — check the password" 4
fi
die "other:${err#Error: }" 1
