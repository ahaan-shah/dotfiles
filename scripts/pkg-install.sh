#!/usr/bin/env bash
# pkg-install.sh [--query NAME]: search the official Arch repos and install the picked
# packages. One password and no other question, except when something installed has to go
# (term-ui.sh, "install without questions").
#
# --query (2026-10-26): the list opens with NAME already typed. EVE's `system` tool uses
# it, so Ahaan still sees the list and picks with Enter himself: the name is a search,
# never an install on its own say-so.
set -uo pipefail
. "$(dirname -- "${BASH_SOURCE[0]}")/term-ui.sh"

ui_start 󰏖 "Install packages"
query=(); [ "${1:-}" = --query ] && [ -n "${2:-}" ] && query=(--query "$2")
picked="$(pacman -Slq | ui_search install Packages repo 1 "${query[@]}")"
[ -n "$picked" ] || exit 130
mapfile -t pkgs <<<"$picked"

# What was picked is named BEFORE sudo asks for anything: a bare password prompt says
# nothing about what it is for, on the one screen where that matters most.
ui_title; ui_open; ui_close "Picked" "${pkgs[@]}"
ui_sudo
ui_pacman "Installing" -S -- "${pkgs[@]}"
case $? in
    0) ui_done "Installed" ;;
    2) ui_fail "Nothing was installed or removed"; exit 1 ;;
    *) ui_why "That did not install"; exit 1 ;;
esac
