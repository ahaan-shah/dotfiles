#!/bin/bash
# tailnet-ssh-who.sh — who is in this machine over Tailscale SSH, one line per
# session: "<address> <herdr|->". For the bar's Tailscale panel
# (shell/TailscaleState.qml), every second while it is open.
#
# `ss` cannot say: tailscaled answers port 22 inside itself, with no socket.
# But each session is a child of tailscaled, `tailscaled be-child ssh …
# --remote-ip=…`, or for a terminal the `login` it turns into (-h <address>).
# Failing both, SSH_CLIENT from a process in the session. Only tailscaled's own
# descendants are looked at: the herdr server started in a session keeps that
# SSH_CLIENT for days after it ends.
root=${TAILSCALED_PID:-$(pgrep -xo tailscaled)}     # the variable is for tests
[ -n "$root" ] || exit 0
ps -eo pid=,ppid=,comm=,args= | awk -v root="$root" '
    { pid = $1; up[pid] = $2; name[pid] = $3; $1 = $2 = $3 = ""; args[pid] = $0 }
    END {
        for (p in up) {
            # the session is the ancestor directly under tailscaled
            s = p; n = 0
            while ((s in up) && up[s] != root && n++ < 64) s = up[s]
            if (!(s in up) || up[s] != root) continue
            if (args[s] !~ /be-child ssh/ && name[s] !~ /^(login|su)$/) continue
            kids[s] = kids[s] " " p
            if (name[p] == "herdr") herdr[s] = 1
        }
        for (s in kids) {
            ip = "-"
            if (match(args[s], /--remote-ip=[^ ]+/)) ip = substr(args[s], RSTART + 12, RLENGTH - 12)
            else if (match(args[s], / -h [^ ]+/)) ip = substr(args[s], RSTART + 4, RLENGTH - 4)
            print ip, (herdr[s] ? "herdr" : "-") kids[s]
        }
    }' |
while read -r ip what kids; do
    if [ "$ip" = - ]; then
        for k in $kids; do
            c=$(tr '\0' '\n' 2>/dev/null <"/proc/$k/environ" | sed -n 's/^SSH_CLIENT=\([^ ]*\).*/\1/p') 2>/dev/null
            [ -n "$c" ] && { ip=$c; break; }
        done
    fi
    echo "$ip $what"
done
