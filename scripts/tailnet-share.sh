#!/bin/bash
# tailnet-share.sh on|off https|http|tcp PORT TARGET
# tailnet-share.sh on|off ssh
# One switch of "Shared from this PC" in the bar's Tailscale panel
# (shell/TailscaleState.qml): adds or removes one `tailscale serve` entry. The
# app itself keeps running either way. tailscaled remembers entries over a
# reboot. Prints a message and exits non-zero on failure; the panel shows it.
set -u
verb=${1:-} kind=${2:-} port=${3:-} target=${4:-}

# Tailscale's own SSH server: a setting of tailscaled, not a serve entry.
if [ "$kind" = ssh ]; then
    case $verb in on) v=true ;; off) v=false ;; *) echo "usage: $0 on|off ssh"; exit 2 ;; esac
    out=$(timeout 10 tailscale set --ssh=$v 2>&1) && exit 0
    echo "Could not switch SSH $verb — $out"; exit 1
fi
case $verb:$kind in on:https|on:http|on:tcp|off:https|off:http|off:tcp) ;; *) echo "usage: $0 on|off https|http|tcp PORT TARGET"; exit 2 ;; esac
[[ $port =~ ^[0-9]+$ ]] || { echo "Bad port: $port"; exit 2; }

if [ "$verb" = on ]; then
    # `serve` replaces whatever the port had without a word.
    cur=$(timeout 5 tailscale serve status --json) || { echo "Tailscale did not answer — try again"; exit 1; }
    if [ "$(jq -r --arg p "$port" '(.TCP // {}) | has($p)' <<<"$cur")" = true ]; then
        echo "Port $port is already shared — switch that off first"; exit 1
    fi
    # With HTTPS off for the tailnet this prints a link and waits for it.
    out=$(timeout 15 tailscale serve --bg "--$kind=$port" "$target" 2>&1) && exit 0
    echo "Could not share it — $out"; exit 1
fi

out=$(timeout 10 tailscale serve "--$kind=$port" off 2>&1) || { echo "Could not stop sharing — $out"; exit 1; }
# `off` only refuses NEW connections: one already open kept working both ways
# afterwards (measured 2026-12-30, tcp and a websocket over https). For the
# screen that is not off, so its viewers are dropped, after the door is shut so
# that none can come back. Nothing like it for T3 Code: the panel says who is
# still on.
tp=${target##*:}; tp=${tp%%/*}
if [[ $(ss -ltnpH "sport = :$tp" 2>/dev/null) == *'"wayvnc"'* ]]; then
    ids=$(timeout 5 wayvncctl -j client-list | jq -r '.[].id') || { echo "Sharing is off, but a viewer may still be connected — wayvnc did not answer"; exit 1; }
    for id in $ids; do
        timeout 5 wayvncctl client-disconnect "$id" >/dev/null 2>&1
    done
    sleep 0.3
    left=$(timeout 5 wayvncctl -j client-list | jq length)
    [ "$left" = 0 ] || { echo "Sharing is off, but a viewer is still connected — try again"; exit 1; }
fi
exit 0
