#!/usr/bin/env bash
# flatpak-install.sh [--query NAME]: search Flathub and install the picked apps.
set -uo pipefail
. "$(dirname -- "${BASH_SOURCE[0]}")/term-ui.sh"

ui_start 󰏗 "Install Flatpak apps"
# The installer treats flatpak as an extra, so a machine built without it reaches this
# with nothing behind it.
command -v flatpak >/dev/null || { ui_fail "flatpak is not installed" "Settings, Install, Package: flatpak"; exit 1; }

# System-wide, the same remote install.sh's tools phase uses, so what this installs sits
# beside what the installer put there. A no-op on every run but the first.
#
# No sudo anywhere, unlike pacman: flatpak ships a polkit rule that lets an active local
# session in group wheel install, remove and change remotes. A sudo here would only add a
# password prompt that buys nothing.
#
# The listing is captured, not piped into the picker, so being offline is said instead of
# opening an empty list that looks like "Flathub has no apps". Name first, padded so the
# ids line up (Ahaan's screenshot, 2026-11-29), capped at 24 to keep the id in the half beside the details; the name is what is
# remembered, the id is what tells three Calculators apart, and both are searched.
listing() {
    flatpak remote-add --if-not-exists --system flathub https://dl.flathub.org/repo/flathub.flatpakrepo &&
        flatpak remote-ls --app --system --columns=name,application flathub 2>/dev/null
}
ui_open
ui_busy "Flathub" "getting the list" listing || { ui_erase; ui_fail "Flathub did not answer" "Check the internet connection."; exit 1; }
ui_erase
list="$(awk -F'\t' '{ n[NR] = $1; id[NR] = $2; if (length($1) > w) w = length($1) }
    END { if (w > 24) w = 24; for (i = 1; i <= NR; i++) printf "%-" w "s\t%s\n", n[i], id[i] }' <<<"$OUT")"

query=(); [ "${1:-}" = --query ] && [ -n "${2:-}" ] && query=(--query "$2")
picked="$(ui_search install Flathub flathub 2 --delimiter='\t' --no-hscroll "${query[@]}" <<<"$list")"
[ -n "$picked" ] || exit 130
mapfile -t ids < <(cut -f2 <<<"$picked")
mapfile -t names < <(cut -f1 <<<"$picked" | sed 's/ *$//')

ui_title; ui_open; ui_close "Picked" "${names[@]}"
# -y also takes the runtimes an app needs.
_own_pty flatpak install -y --system flathub "${ids[@]}"
ui_run "Installing" _read_flatpak pty "${UI_CMD[@]}" || { ui_why "That did not install"; exit 1; }
ui_done "Installed"
