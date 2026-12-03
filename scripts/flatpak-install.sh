#!/bin/bash
# Fuzzy-search Flathub's apps and install the picked ones.
# The Flatpak member of the Install page; layout, keybinds and colours are
# pkg-install.sh's, so the four "install something" flows look the same.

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

# The installer treats flatpak as an Extra (install/README.md: "No flatpak:
# what needs it warns and is skipped"), so a machine built without it reaches
# this row with nothing behind it. Say so rather than die on "command not
# found" in a window that closes on a keypress.
command -v flatpak >/dev/null || {
    printf '\n%s  flatpak is not installed.%s Install it from Install › Package first.\n' "$YELLOW" "$RESET"
    exit 1
}

# Flathub, system-wide: the same remote and installation install.sh's tools
# phase uses (`--system flathub`), so what this installs sits beside what the
# installer put there, and flatpak-remove.sh sees both alike.
# --if-not-exists makes this a no-op on every run but the first.
#
# No sudo anywhere, unlike the pacman flows. The flatpak package ships
# /usr/share/polkit-1/rules.d/org.freedesktop.Flatpak.rules, which answers YES
# to app/runtime install, uninstall and modify-repo for an active local session
# in group wheel — so the system helper does it without asking. A sudo here
# would only add a password prompt that buys nothing.
flatpak remote-add --if-not-exists --system \
    flathub https://dl.flathub.org/repo/flathub.flatpakrepo

# name<TAB>id. Both columns are shown and both are searched: names are what
# you remember ("Calculator"), ids are what disambiguate (three apps on
# Flathub are called "Calculator"). The description column is empty in
# `remote-ls` output (flatpak 1.18.4, checked), so the preview carries the
# detail instead. remote-info reads the cached summary — 0.24 s measured —
# so scrolling the list does not stall on it.
fzf_args=(
  --multi
  --delimiter='\t'
  --preview 'flatpak remote-info flathub {2}'
  --preview-label='alt-p: toggle description, alt-↑/↓: scroll, tab: multi-select'
  --preview-label-pos='bottom'
  --preview-window 'down:65%:wrap'
  --bind 'alt-p:toggle-preview'
  --bind 'alt-d:preview-half-page-down,alt-u:preview-half-page-up'
  --bind 'alt-up:preview-up,alt-down:preview-down'
  --color "$fzf_colors"
)

# --query NAME: same contract as pkg-install.sh's — the picker opens with NAME
# typed, and the pick is still made by hand.
if [[ ${1:-} == --query && -n ${2:-} ]]; then fzf_args+=(--query "$2"); fi

# Name first, padded to one width so the id column lines up: a bare tab
# lands on the next 8-column stop, which put ids at three different x
# positions in one screenful (Ahaan's screenshot, 2026-11-29). Capped at 40 so
# one long name cannot push every id off a narrow window. The padding stays
# inside field 1, which nothing reads back.
align() {
    awk -F'\t' '{ r[NR] = $0; n[NR] = $1; if (length($1) > w) w = length($1) }
        END { if (w > 40) w = 40
              for (i = 1; i <= NR; i++) print sprintf("%-" w "s", n[i]) substr(r[i], length(n[i]) + 1) }'
}

# Captured, not piped straight into fzf, so a failed listing (offline on a
# first run, before any summary is cached) is reported instead of opening an
# empty picker that looks like "Flathub has no apps".
listing=$(flatpak remote-ls --app --system --columns=name,application flathub | align) || {
    printf '\n%s  Could not list Flathub (offline?).%s\n' "$YELLOW" "$RESET"
    exit 1
}

selected=$(printf '%s\n' "$listing" | fzf "${fzf_args[@]}" | cut -f2) || true
[ -z "$selected" ] && exit 0

# Name what is about to happen before it happens — same banner as the
# pacman flows. No "input password" line: there is no password (see above).
printf '\n%s%s  %s%s\n' "$BOLD" "$CYAN" "Installing these Flatpak apps:" "$RESET"
printf '%s  ─────────────────────────────────────────────%s\n\n' "$CYAN" "$RESET"
for _p in $selected; do printf '    %s\n' "$_p"; done
printf '\n'

# -y answers flatpak's "Do you want to install these runtimes too?" with yes —
# the counterpart of pacman --noconfirm, and the same "no questions" ask
# (Ahaan, 2026-09-30). Flatpak has no conflict prompt to carve out.
flatpak install -y --system flathub $selected
