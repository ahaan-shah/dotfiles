#!/usr/bin/env bash
# flatpak-remove.sh: check the Flatpak apps to remove. No password: see flatpak-install.sh.
set -uo pipefail
. "$(dirname -- "${BASH_SOURCE[0]}")/term-ui.sh"

ui_start 󰩺 "Remove Flatpak apps"
command -v flatpak >/dev/null || { ui_fail "flatpak is not installed"; exit 1; }

# The installation is carried because an app can be there both --user and --system, and
# `flatpak uninstall ID` then stops to ask which. Each is removed from the one its row is.
ids=(); insts=()
while IFS=$'\t' read -r name id inst size; do
    [ -n "$id" ] || continue
    UI_ITEM+=("$name"); UI_NOTE+=("$size"); ids+=("$id"); insts+=("$inst")
done < <(flatpak list --app --columns=name,application,installation,size | sort -f)
[ ${#ids[@]} -gt 0 ] || { ui_done "No Flatpak apps installed"; exit 0; }

ui_check "Choose what to remove" Remove 0
declare -A by_inst=(); names=()
for i in "${!ids[@]}"; do
    [ "${UI_ON[i]}" = 1 ] || continue
    names+=("${UI_ITEM[i]}"); by_inst[${insts[i]}]+="${ids[i]} "
done
ui_open; ui_close "Picked" "${names[@]}"
for inst in "${!by_inst[@]}"; do
    # shellcheck disable=SC2086  # word-splitting the id list is the point
    _own_pty flatpak uninstall -y "--$inst" ${by_inst[$inst]}
    ui_run "Removing" _read_flatpak pty "${UI_CMD[@]}" || { ui_why "That did not remove"; exit 1; }
    # The -Rns of it: runtimes nothing installed needs any more. They are usually most of
    # an app's size (JASP: 3.2 GB, mostly org.kde.Platform), and leaving them is what
    # makes flatpak feel like it never gives disk back.
    _own_pty flatpak uninstall -y --unused "--$inst"
    ui_run "Removing what only they needed" _read_flatpak pty "${UI_CMD[@]}" || { ui_why "The apps are gone, but not what they needed"; exit 1; }
done
ui_done "Removed"
