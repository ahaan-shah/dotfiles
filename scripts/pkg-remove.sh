#!/usr/bin/env bash
# pkg-remove.sh [--query NAME]: search the packages installed on purpose (repo and AUR)
# and remove the picked ones, with what only they needed (-Rns). --query as in
# pkg-install.sh.
set -uo pipefail
. "$(dirname -- "${BASH_SOURCE[0]}")/term-ui.sh"

ui_start 󰩺 "Remove packages"
query=(); [ "${1:-}" = --query ] && [ -n "${2:-}" ] && query=(--query "$2")
picked="$(pacman -Qqe | ui_search remove Installed installed 1 "${query[@]}")"
[ -n "$picked" ] || exit 130
mapfile -t pkgs <<<"$picked"

ui_title; ui_open; ui_close "Picked" "${pkgs[@]}"
ui_sudo
ui_pacman "Removing" -Rns -- "${pkgs[@]}" || { ui_why "Nothing was removed"; exit 1; }
ui_done "Removed"
