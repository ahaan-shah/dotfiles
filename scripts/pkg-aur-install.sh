#!/usr/bin/env bash
# pkg-aur-install.sh [--query NAME]: pkg-install.sh for the AUR, through yay. yay has
# bars for what it downloads; a build has none, so its own output is what shows.
set -uo pipefail
. "$(dirname -- "${BASH_SOURCE[0]}")/term-ui.sh"

ui_start 󰣇 "Install from the AUR"
query=(); [ "${1:-}" = --query ] && [ -n "${2:-}" ] && query=(--query "$2")
picked="$(yay -Slq aur | ui_search install AUR aur 1 "${query[@]}")"
[ -n "$picked" ] || exit 130
mapfile -t pkgs <<<"$picked"

ui_title; ui_open; ui_close "Picked" "${pkgs[@]}"
ui_sudo
ui_yay "Installing" -S -- "${pkgs[@]}"
case $? in
    0) ui_done "Installed" ;;
    2) ui_fail "Nothing was installed or removed"; exit 1 ;;
    *) ui_why "That did not install"; exit 1 ;;
esac
