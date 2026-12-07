#!/bin/bash
# Screen sharing over Tailscale only: wayvnc on the Tailscale address, port 5900.
# Waits for Tailscale to come up after login, restarts wayvnc if it exits.
pgrep -x wayvnc >/dev/null && exit 0
while true; do
    ip=$(tailscale ip -4 2>/dev/null | head -1)
    if [ -n "$ip" ]; then
        wayvnc "$ip" 5900
    fi
    sleep 10
done
