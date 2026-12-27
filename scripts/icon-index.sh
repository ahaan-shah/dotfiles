#!/usr/bin/env bash
# icon-index.sh — one application-icon file path per line, in preference order.
#
# finder's AppIndex.qml and macshell's DesktopEntryCache.qml build their
# name -> path map from this, FIRST MATCH WINNING, so order is the whole
# contract: the chosen theme first, then what it inherits, then Papirus as the
# backstop, then the flatpak exports.
#
#   icon-index.sh [theme]     theme defaults to ICON_THEME from ui.conf
#
# ── Why this is a script and not a find inside the QML ────────────────────
# It started as an inline `find /usr/share/icons/$THEME/$sz/apps` over a
# hardcoded size list, and that was wrong twice over:
#
#   * Papirus's size directories are SYMLINKS (64x64 -> ../64x64 and friends),
#     and find does not follow symlinks without -L.
#   * Adwaita has no <size>/apps directories at all. Its layout is 16x16/,
#     scalable/ and symbolic/, and its index.theme lists 16x16/apps among its
#     Directories even though that directory does not exist on disk.
#
# So a hardcoded layout found NOTHING for Adwaita, every lookup fell through to
# the Papirus backstop, and picking a theme looked like it did nothing to the
# shells while GTK apps visibly changed. Measured 2026-09-05.
#
# Locating the `apps` directories instead of assuming where they are makes the
# index work for any theme layout, and having it here means it can be run and
# counted from a terminal — which is how the "does this theme even ship
# application icons?" question below gets answered.

set -uo pipefail

THEME="${1:-}"
if [ -z "$THEME" ]; then
    CONF="${XDG_CONFIG_HOME:-$HOME/.config}/scripts/ui.conf"
    THEME="$(sed -n 's/^ICON_THEME="\(.*\)"$/\1/p' "$CONF" 2>/dev/null | head -1)"
fi
THEME="${THEME:-Papirus-Dark}"

ROOTS=("/usr/share/icons" "$HOME/.local/share/icons" "$HOME/.icons")
# And wherever else the desktop looks: /usr/local/share, flatpak's exports.
IFS=: read -ra _xdg <<< "${XDG_DATA_DIRS:-/usr/local/share:/usr/share}"
for _d in "${_xdg[@]}"; do
    _d="${_d%/}/icons"
    case " ${ROOTS[*]} " in *" $_d "*) ;; *) [ -d "$_d" ] && ROOTS+=("$_d") ;; esac
done

# index.theme's Inherits= — a theme is allowed to say what it falls back to, and
# honouring it is why e.g. a Papirus variant still resolves icons that only the
# base Papirus ships.
inherits_of() {
    local t="$1" r
    for r in "${ROOTS[@]}"; do
        [ -f "$r/$t/index.theme" ] || continue
        sed -n 's/^Inherits=//p' "$r/$t/index.theme" | head -1 | tr -d '\r' | tr ',' '\n' \
            | sed 's/^[[:space:]]*//; s/[[:space:]]*$//' | grep -v '^$'
        return
    done
}

# "<size>\t<dir>" for each directory index.theme files under Applications. This
# is the theme's own statement of where its app icons are, so no folder layout
# has to be guessed: Papirus has 64x64/apps, WhiteSur apps/scalable, elementary
# apps@2x/48, Oxygen base/48x48/apps, Obsidian's recolours appscol/96.
# Each layout guessed before this missed the next one: WhiteSur, Breeze and
# Obsidian until 2026-12-27, then Oxygen. MATE-Faenza gives no Context at all,
# so a path with an `apps` part counts too.
# A Scalable directory reports 0 when it says so by name (sorted last, see
# below), and its MaxSize when its nominal Size is tiny.
declared_dirs_of() {
    local t="$1" r
    for r in "${ROOTS[@]}"; do
        [ "$(grep -c '^Directories' "$r/$t/index.theme" 2>/dev/null || true)" -gt 0 ] 2>/dev/null || continue
        tr -d '\r' < "$r/$t/index.theme" | awk '
            function flush() {
                if (dir != "" && dir !~ /symbolic/ && (ctx == "applications" || dir ~ /(^|\/)apps(@[^\/]*)?(\/|$)/)) {
                    if (dir ~ /scalable/) size = 0
                    else if (type == "scalable" && size < 32 && max > size) size = max
                    printf "%d\t%s\n", size, dir
                }
                dir = ""; ctx = ""; type = ""; size = 0; max = 0
            }
            /^\[/ { flush(); if ($0 != "[Icon Theme]") { dir = $0; gsub(/^\[|\][ \t]*$/, "", dir) } next }
            { k = v = $0; sub(/[ \t]*=.*/, "", k); sub(/^[^=]*=[ \t]*/, "", v); k = tolower(k) }
            k == "context" { ctx = tolower(v) }
            k == "type"    { type = tolower(v) }
            k == "size"    { size = v + 0 }
            k == "maxsize" { max = v + 0 }
            END { flush() }'
        return
    done
}

# Every app-icon directory a theme actually has, largest-first.
#
# The declared ones, then any found by name on disk, for a theme whose
# index.theme leaves some out. Declared directories that do not exist are
# dropped (Adwaita lists 16x16/apps and has none).
#
# -L because of the Papirus symlinks above. The sort key is the icon size,
# descending, so a 128x128 icon is preferred over a 24x24 one; `scalable` sorts
# as 0, last, deliberately, since an SVG that some themes ship alongside sized
# PNGs should not out-rank a correctly sized raster.
apps_dirs_of() {
    local t="$1" r size d declared
    declared="$(declared_dirs_of "$t")"
    for r in "${ROOTS[@]}"; do
        [ -d "$r/$t" ] || continue
        while IFS=$'\t' read -r size d; do
            [ -n "$d" ] && [ -d "$r/$t/$d" ] && printf '%s\t%s\n' "$size" "$r/$t/$d"
        done <<< "$declared"
        find -L "$r/$t" -mindepth 1 -maxdepth 2 -type d \
            \( -name apps -o -path "$r/$t/apps/*" \) ! -path '*symbolic*' 2>/dev/null |
        while read -r d; do
            size="$(basename "$d")"
            [ "$size" = apps ] && size="$(basename "$(dirname "$d")")"
            size="${size%%[x@]*}"
            case "$size" in ''|*[!0-9]*) size=0 ;; esac
            printf '%s\t%s\n' "$size" "$d"
        done
    done | awk -F'\t' '
        # Skip the tiny variants. The shells draw these at 32-64px, so a 16x16
        # copy of an icon that also exists at 128 is dead weight, and Papirus
        # ships every icon at seven sizes, which is what made an unfiltered
        # scan take 1.2s at every shell startup. `scalable` (size 0) is kept.
        !($2 in seen) { seen[$2]; if ($1 == 0 || $1 >= 32) print }' |
    sort -s -rn -k1,1 | cut -f2-
}

emit_theme() {
    local t="$1" d
    while read -r d; do
        [ -n "$d" ] || continue
        find -L "$d" -maxdepth 1 \( -name '*.svg' -o -name '*.png' \) 2>/dev/null
    done < <(apps_dirs_of "$t")
}

# ── the chain ─────────────────────────────────────────────────────────────
SEEN=" "
emit_chain() {
    local t="$1" p
    case "$SEEN" in *" $t "*) return ;; esac
    SEEN="$SEEN$t "
    emit_theme "$t"
    while read -r p; do
        [ -n "$p" ] && emit_chain "$p"
    done < <(inherits_of "$t")
}

# Deduplicated by icon NAME, keeping the first — which is what makes the
# preference order above mean anything, and keeps this from handing the shells
# a quarter of a million lines to parse. Measured before dedup: 234,521 paths
# for Papirus-Dark, because every size directory of an 8,000-icon theme is in
# the chain. After: one line per distinct icon name.
{
emit_chain "$THEME"

# Papirus as the backstop no matter what the chosen theme inherits. Adwaita
# ships no application icons at all, and a dock of blank tiles is worse than a
# dock whose icons did not change.
emit_chain "Papirus-Dark"
emit_chain "Papirus"

# Flatpak apps ship their own icons in the hicolor theme under the export dirs;
# no icon theme carries them.
for sz in 128x128 64x64 48x48 32x32 24x24 scalable; do
    find -L "/var/lib/flatpak/exports/share/icons/hicolor/$sz/apps" \
            "$HOME/.local/share/flatpak/exports/share/icons/hicolor/$sz/apps" \
            -maxdepth 1 \( -name '*.svg' -o -name '*.png' \) 2>/dev/null
done
# /usr/share/pixmaps is the oldest icon location there is — it predates the
# theme spec — and a handful of packages still ship their only icon there and
# into no theme at all. Found through chatgpt-bin: its .desktop says
# Icon=chatgpt, the single file on this system is /usr/share/pixmaps/chatgpt.png,
# nothing here looked in that directory, and the launcher drew a letter tile
# for an app that ships a perfectly good icon.
#
# LAST, after the theme chain and the flatpak exports, because an icon a theme
# ships under the same name is the theme's deliberate choice and should win
# over the app's own. maxdepth 1 and no recursion: this directory is flat by
# convention and has subdirectories that are not icon sets.
find -L /usr/share/pixmaps -maxdepth 1 \( -name '*.svg' -o -name '*.png' \) 2>/dev/null
} | awk '{ n = $0; sub(/.*\//, "", n); sub(/\.(svg|png)$/, "", n); if (!(n in seen)) { seen[n]; print } }'

exit 0
