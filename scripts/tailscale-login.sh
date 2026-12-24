#!/usr/bin/env bash
# tailscale-login.sh — "Set up Tailscale" and "Log in" in the bar's Tailscale
# panel (shell/TailscaleState.qml). Works from a bare install: installed, but
# never started, and with no account.
#
# Two things need root, once per machine, and are skipped when already done:
# the service (the installer does not enable it) and tailscaled's operator
# pref. Without the second every command here is refused. Measured 2026-12-24
# on an empty tailscaled in a namespace, as an ordinary user: `tailscale up`
# said "Access denied: checkprefs access denied", rc 1; after one
# `set --operator` it was accepted, and the pref was still there after `up`.
# Both go through one pkexec, so it is one password, in the desktop's own box.
#
# The login page is not opened here: tailscaled reports its URL in `status`,
# which the panel polls. Failures are printed "what — what to do" for PkAlert.
# Exit: 0 going ahead, 1 failed, 3 the password box was cancelled (pkexec's own
# 126 is also what `timeout` gives for a script it cannot run).
set -u
user=$(id -un)

command -v tailscale >/dev/null || { echo "Tailscale is not installed — install the tailscale package first"; exit 1; }

if ! systemctl is-active --quiet tailscaled.service \
   || [ "$(timeout 5 tailscale get operator 2>/dev/null)" != "$user" ]; then
    # tailscaled is Type=notify: `enable --now` returns once it is listening.
    err=$(pkexec sh -c 'systemctl --quiet enable --now tailscaled.service && exec tailscale set --operator="$1"' sh "$user" 2>&1)
    rc=$?
    [ "$rc" = 126 ] && exit 3
    [ "$rc" = 0 ] || { echo "Tailscale could not be set up — ${err:-exit $rc}"; exit 1; }
fi

# `up` stays until the login is done in the browser, so it is detached and
# writes to a file: a pipe would close under it (SIGPIPE rule). What it refuses,
# it refuses at once, so two seconds is long enough to hear about it.
out=$(mktemp "${XDG_RUNTIME_DIR:-/tmp}/tailscale-login.XXXXXX") || exit 1
trap 'rm -f "$out"' EXIT
setsid timeout 300 tailscale up </dev/null >"$out" 2>&1 &
up=$!
for _ in 1 2 3 4 5 6 7 8; do
    sleep 0.25
    kill -0 "$up" 2>/dev/null && continue
    wait "$up" && exit 0
    echo "Tailscale could not log in — $(cat "$out")"
    exit 1
done
