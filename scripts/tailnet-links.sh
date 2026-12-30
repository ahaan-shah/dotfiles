#!/bin/bash
# tailnet-links.sh — watches for devices coming and going on what this machine
# shares, for the bar's Tailscale panel (shell/TailscaleState.qml), which runs it
# only while open. Prints a line at the start and at each change:
#   "3773 5900~ | 4242"
# the local ports tailscaled is holding a connection to (~: silent for 12 s),
# then tailscaled's child processes, which are its SSH sessions.
#
# A device's own connection is nowhere to be seen: tailscaled answers it inside
# itself. What shows is the second half, tailscaled -> 127.0.0.1:<app>, told
# from local clients by its cgroup. (Until 2026-12-30 the panel looked for the
# first half. It had been tested from this machine, whose connections to itself
# do go through the kernel, so it worked there and never for a phone.)
#
# Why the 12 s: after an https request tailscaled keeps its connection for
# reuse, still open 60 s later with nobody there. The T3 Code app's live one was
# never silent for more than 10 s, and went the moment the app closed.
ts=$(pgrep -xo tailscaled)
last=none
while [ -d "/proc/$PPID" ]; do      # never outlive the shell
    now=$(ss -tneiHO state established '( dst 127.0.0.1 or dst [::1] )' 2>/dev/null | awk '
        /cgroup:[^ ]*tailscaled/ && $4 ~ /^(127\.0\.0\.1|\[::1\]):/ {
            n = split($4, a, ":"); q = 1
            if (match($0, /lastsnd:[0-9]+/) && substr($0, RSTART + 8, RLENGTH - 8) + 0 < 12000) q = 0
            if (match($0, /lastrcv:[0-9]+/) && substr($0, RSTART + 8, RLENGTH - 8) + 0 < 12000) q = 0
            # a fresh one has neither field yet
            if ($0 !~ /lastsnd:|lastrcv:/) q = 0
            if (!(a[n] in p) || !q) p[a[n]] = q
        }
        END { for (k in p) print k (p[k] ? "~" : "") }' | sort | tr '\n' ' ')
    now="$now| $(cat /proc/"$ts"/task/*/children 2>/dev/null | tr -d '\n')"
    [ "$now" = "$last" ] || { printf '%s\n' "$now"; last=$now; }
    sleep 0.2
done
