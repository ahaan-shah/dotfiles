#!/bin/bash
# Screen sharing, port 5900, on this machine only: no other device reaches it
# until "Screen sharing" is switched on in the bar's Tailscale panel, which puts
# `tailscale serve` in front (tailnet-share.sh). It has no password, and until
# 2026-12-30 it listened on the Tailscale address itself, so it was open to the
# tailnet at all times for something rarely used (Ahaan: "build the switch").
# Restarts wayvnc if it exits.
pgrep -x wayvnc >/dev/null && exit 0
while true; do
    wayvnc 127.0.0.1 5900
    sleep 10
done
