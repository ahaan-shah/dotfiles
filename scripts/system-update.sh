#!/usr/bin/env bash
# system-update.sh: everything that can be updated (repos, AUR, Flatpak) in one
# checklist, everything checked, so Enter updates the lot. One password, and no question
# after the list unless something installed has to go (term-ui.sh).
set -uo pipefail
. "$(dirname -- "${BASH_SOURCE[0]}")/term-ui.sh"

ui_start 󰚰 "System update"
for c in pacman yay; do command -v "$c" >/dev/null || { ui_fail "$c is not installed"; exit 1; }; done
ui_sudo

_root_pty pacman -Sy
ui_run "Package lists" pty "${UI_CMD[@]}" || { ui_why "Could not look for updates"; exit 1; }
# yay and flatpak ask the internet, pacman reads what was just synced. repo -> name is
# what sorts pacman -Qu, which does not say where a package is from.
from_repos() {
    { for r in core extra multilib; do pacman -Sl "$r" 2>/dev/null; done; echo; pacman -Qu 2>/dev/null; } | awk '
        !NF { rest = 1; next }
        !rest { from[$2] = $1; next }
        / \[ignored\]$/ { next }
        { r = from[$1]; o = r == "core" ? 1 : r == "extra" ? 2 : r == "multilib" ? 3 : 4
          printf "%d\t%s\t%s\t%s → %s\n", o, o == 4 ? "other" : r, $1, $2, $4 }' | sort -t$'\t' -k1,1n -k3,3
}
from_aur() {
    yay -Qua --color=never 2>/dev/null | awk '!/ \[ignored\]$/ { printf "5\taur\t%s\t%s → %s\n", $1, $2, $4 }'
}
from_flathub() {
    # Runtimes too, by ref: Mesa is there once per branch under one id, and a runtime's
    # name is things like "default", so those go by id. This was
    # `flatpak list --updates` until 2026-12-24, which flatpak 1.18 refuses ("Unknown
    # option") into a 2>/dev/null: no Flatpak app was ever updated from here.
    ! command -v flatpak >/dev/null || flatpak remote-ls --updates --columns=ref,name 2>/dev/null |
        awk -F'\t' '$1 ~ /\// { split($1, p, "/"); r = p[1] == "runtime" || $2 == ""
            printf "6\tflatpak\t%s\t%s\t%s\n", r ? p[2] : $2, r ? p[4] : p[2], $1 }'
}
# Each place by name while it is asked: it was one "looking for updates" over all three.
ui_open; found=""
ui_busy "Looking for updates" "comparing with what is installed" from_repos;      found+="$OUT"$'\n'
ui_busy "Looking for updates" "asking the AUR about packages from there" from_aur; found+="$OUT"$'\n'
ui_busy "Looking for updates" "asking Flathub about Flatpak apps" from_flathub;    found+="$OUT"$'\n'
declare -A TITLES=([core]="Core" [extra]="Extra" [multilib]="Multilib" [other]="Other" [aur]="AUR" [flatpak]="Flatpak")
kinds=(); refs=()
while IFS=$'\t' read -r _ kind name note ref; do
    [ -n "$name" ] || continue
    kinds+=("$kind"); refs+=("${ref:-}"); UI_ITEM+=("$name"); UI_NOTE+=("$note"); UI_GROUP+=("${TITLES[$kind]}")
done <<<"$found"
total=${#kinds[@]}
[ "$total" -gt 0 ] || { ui_erase; ui_done "Everything is up to date"; exit 0; }

ui_title; ui_check "Choose what to update" Update 1
# What was unchecked is left out by name; Flatpak instead gets the names it may update.
repo=0; aur=0; repo_skip=""; aur_skip=""; flats=(); chosen=0
for i in "${!kinds[@]}"; do
    on=${UI_ON[i]}; chosen=$((chosen + on))
    case "${kinds[i]}" in
        aur)     if [ "$on" = 1 ]; then aur=$((aur + 1));   else aur_skip+=",${UI_ITEM[i]}"; fi ;;
        flatpak) [ "$on" = 0 ] || flats+=("${refs[i]}") ;;
        *)       if [ "$on" = 1 ]; then repo=$((repo + 1)); else repo_skip+=",${UI_ITEM[i]}"; fi ;;
    esac
done
ui_open; ui_close "Updating" "$chosen of $total"

# One part failing does not stop the next, but it is what the window ends on. It used to
# end on "Done" whatever had happened.
failed=0; news=""
part() {    # part rc finished-label count
    case "$1" in
        0) ui_open; ui_close "$2" "$3 updated"; news+="$(_ui_clean | grep -aoP '^warning: .* (installed|saved) as \K\S+\.pac(new|save)$')"$'\n' ;;
        2) ui_open; ui_close "$2" "left as it was"; failed=1 ;;
        *) ui_why "$2 did not update"; printf '\n'; failed=1 ;;
    esac
}
if [ "$repo" -gt 0 ]; then
    ui_pacman "Packages" -Su ${repo_skip:+--ignore="${repo_skip#,}"}; part $? "Packages" "$repo"
fi
if [ "$aur" -gt 0 ]; then
    ui_yay "AUR" -Sua ${aur_skip:+--ignore="${aur_skip#,}"}; part $? "AUR" "$aur"
fi
if [ ${#flats[@]} -gt 0 ]; then
    _own_pty flatpak update -y "${flats[@]}"
    ui_run "Flatpak" pty "${UI_CMD[@]}"; part $? "Flatpak" "${#flats[@]}"
fi

# pacman keeps your version of a config file it wanted to change and says so once, in
# output that is no longer on screen.
mapfile -t news < <(grep . <<<"$news")
if [ ${#news[@]} -gt 0 ]; then ui_open; ui_close "New versions of config files you changed" "${news[@]}"; fi
[ "$failed" = 0 ] || { ui_fail "Not everything updated"; exit 1; }
ui_done "Up to date"
