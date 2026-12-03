#!/bin/bash
# Fuzzy-search installed Flatpak apps and remove the picked ones.
# The Flatpak member of the Remove page; layout, keybinds and colours are
# pkg-remove.sh's, so the "remove something" flows look the same.

set -euo pipefail

wal="$HOME/.cache/wal/colors.sh"
if [ -f "$wal" ]; then
  set +u
  source "$wal"
  set -u
fi

foreground="${foreground:-#eae1e3}"
background="${background:-#000000}"
color1="${color1:-#A84234}"
color2="${color2:-#DC4223}"
color4="${color4:-#946E6B}"
color8="${color8:-#a39d9e}"

fzf_colors="fg:$foreground,bg:$background,hl:$color1"
fzf_colors+=",info:$color4,prompt:$color2,pointer:$color2,marker:$color2,spinner:$color1,gutter:$color8"
fzf_colors+=",border:$color8,list-border:$color8,input-border:$color8,preview-border:$color8"
fzf_colors+=",label:$color4,list-label:$color4,preview-label:$color4,input-label:$color4"
fzf_colors+=",scrollbar:$color8,preview-scrollbar:$color8,separator:$color8"

if [[ -t 1 ]]; then
    BOLD=$(tput bold); RESET=$(tput sgr0)
    CYAN=$(tput setaf 6); YELLOW=$(tput setaf 3)
else
    BOLD=""; RESET=""; CYAN=""; YELLOW=""
fi

command -v flatpak >/dev/null || {
    printf '\n%s  flatpak is not installed, so there is nothing to remove.%s\n' "$YELLOW" "$RESET"
    exit 1
}

# name<TAB>id<TAB>installation. The installation column is carried because an
# app can be installed both --user and --system, and `flatpak uninstall ID`
# then stops to ask which — a question in a flow that is meant to have none.
# Each pick is uninstalled from the installation its row names.
# Name first, padded to one width so the id column lines up: a bare tab
# lands on the next 8-column stop, which put ids at three different x
# positions in one screenful (Ahaan, on the install picker, 2026-11-29). Capped at 40 so
# one long name cannot push every id off a narrow window. The padding stays
# inside field 1, which nothing reads back.
align() {
    awk -F'\t' '{ r[NR] = $0; n[NR] = $1; if (length($1) > w) w = length($1) }
        END { if (w > 40) w = 40
              for (i = 1; i <= NR; i++) print sprintf("%-" w "s", n[i]) substr(r[i], length(n[i]) + 1) }'
}

listing=$(flatpak list --app --columns=name,application,installation | align)
[ -n "$listing" ] || {
    printf '\n  No Flatpak apps installed.\n'
    exit 0
}

fzf_args=(
  --multi
  --delimiter='\t'
  --preview 'flatpak info --{3} {2}'
  --preview-label='alt-p: toggle description, alt-↑/↓: scroll, tab: multi-select'
  --preview-label-pos='bottom'
  --preview-window 'down:65%:wrap'
  --bind 'alt-p:toggle-preview'
  --bind 'alt-d:preview-half-page-down,alt-u:preview-half-page-up'
  --bind 'alt-up:preview-up,alt-down:preview-down'
  --color "$fzf_colors"
)

if [[ ${1:-} == --query && -n ${2:-} ]]; then fzf_args+=(--query "$2"); fi

selected=$(printf '%s\n' "$listing" | fzf "${fzf_args[@]}") || true
[ -z "$selected" ] && exit 0

printf '\n%s%s  %s%s\n' "$BOLD" "$CYAN" "Removing these Flatpak apps:" "$RESET"
printf '%s  ─────────────────────────────────────────────%s\n\n' "$CYAN" "$RESET"
while IFS=$'\t' read -r _ id inst; do printf '    %s %s(%s)%s\n' "$id" "$YELLOW" "$inst" "$RESET"; done <<<"$selected"
printf '\n'

# No sudo: the polkit rule flatpak ships lets wheel uninstall without a
# password (the reasoning is in flatpak-install.sh).
declare -A by_inst=()
while IFS=$'\t' read -r _ id inst; do by_inst[$inst]+="$id "; done <<<"$selected"
for inst in "${!by_inst[@]}"; do
    # shellcheck disable=SC2086  # word-splitting the id list is the point
    flatpak uninstall -y "--$inst" ${by_inst[$inst]}
    # The -Rns of it: runtimes and extensions nothing installed needs any
    # more. A removed app's runtime is usually most of its size (JASP: 3.2 GB
    # installed, mostly org.kde.Platform), and leaving it is what makes
    # flatpak feel like it never gives disk back.
    flatpak uninstall -y --unused "--$inst"
done
