#!/usr/bin/env bash
# webapp-remove.sh: the other half of webapp-install.sh. Check the web apps to remove;
# their .desktop entries go, and the icons that were downloaded for them.
#
# Only entries under ~/.local/share/applications whose Exec line carries --app= are
# offered. That is what makes something a web app rather than an installed program, and
# why this cannot remove chromium itself: chromium's own entry has no --app=.
set -uo pipefail
. "$(dirname -- "${BASH_SOURCE[0]}")/term-ui.sh"

APPDIR="$HOME/.local/share/applications"
ICONDIR="$HOME/.local/share/icons/webapps"
# This window has nobody waiting for a key after it (Settings._term's hold is false).
wait_key() { printf '\n  %spress any key to close%s\e[?25l' "$DIM" "$RESET"; read -rsn1 _ || true; }

ui_start 󰖟 "Remove web apps"
paths=()
while IFS=$'\t' read -r name site f; do
    UI_ITEM+=("$name"); UI_NOTE+=("$site"); paths+=("$f")
done < <(
    for f in "$APPDIR"/*.desktop; do
        [ -f "$f" ] || continue
        site="$(sed -nE 's#^Exec=.*--app="?(https?://)?(www\.)?([^/" ]+).*#\3#p' "$f" | head -1)"
        [ -n "$site" ] || continue
        name="$(sed -n 's/^Name=//p' "$f" | head -1)"
        printf '%s\t%s\t%s\n' "${name:-$(basename "$f" .desktop)}" "$site" "$f"
    done | sort -f)
[ ${#paths[@]} -gt 0 ] || { ui_done "No web apps installed"; wait_key; exit 0; }

ui_check "Choose what to remove" Remove 0
names=()
for i in "${!paths[@]}"; do
    [ "${UI_ON[i]}" = 1 ] || continue
    names+=("${UI_ITEM[i]}")
    icon="$(sed -n 's/^Icon=//p' "${paths[i]}" | head -1)"
    rm -f "${paths[i]}"
    # Only an icon webapp-install.sh downloaded. A theme's icon ("web-browser"), or one
    # elsewhere on disk, belongs to other things too.
    case "$icon" in "$ICONDIR"/*) rm -f "$icon" ;; esac
done
command -v update-desktop-database >/dev/null && update-desktop-database "$APPDIR" 2>/dev/null
ui_done "Removed" "${names[@]}"
wait_key
