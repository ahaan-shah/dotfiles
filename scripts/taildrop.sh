#!/usr/bin/env bash
# taildrop.sh — Taildrop for the bar's Tailscale panel (shell/Bar.qml).
#   send <ip> <name>   pick files in a dialog and send them to that device
#   receive            move waiting files to the Downloads folder
# Outcomes are notifications: the panel closes before the picker opens (its
# click catcher covers the screen), so there is no panel left to report in.
# No root: tailscaled's operator pref is this user. The shell runs it detached.
set -u
say() { notify-send -a Tailscale -- "$1" "${2:-}"; }

case "${1:-}" in
    send)
        ip="${2:?}"; name="${3:-$2}"
        # The portal's chooser, not zenity's GTK dialog (Ahaan: "why is send
        # file using some org.gnome.Zenity?"). 1 is a cancel.
        picked=$("$(dirname "$(readlink -f "$0")")/portal-pick.py" "Send to $name" 2>/dev/null)
        case $? in
            0) ;;
            1) exit 0 ;;
            *) say "Could not open the file chooser"; exit 1 ;;
        esac
        [ -n "$picked" ] || exit 0
        mapfile -t files <<<"$picked"
        # Absolute paths, so none can be read as a flag.
        if err=$(tailscale file cp --update-interval=0 "${files[@]}" "$ip:" 2>&1); then
            say "Sent to $name" "${#files[@]} file(s)"
        else
            say "Could not send to $name" "$err"; exit 1
        fi ;;
    receive)
        dir=$(xdg-user-dir DOWNLOAD 2>/dev/null); [ -d "$dir" ] || dir="$HOME"
        # rename: the default (skip) leaves a same-named file in the inbox.
        if out=$(tailscale file get --verbose --conflict=rename "$dir" 2>&1); then
            n=$(grep -c '^wrote ' <<<"$out")
            if [ "$n" -gt 0 ]; then say "Received $n file(s)" "Saved in $dir"
            else say "No files waiting"; fi
        else
            say "Could not receive files" "$out"; exit 1
        fi ;;
    *)  echo "usage: taildrop.sh send <ip> <name> | receive" >&2; exit 2 ;;
esac
