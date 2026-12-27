#!/usr/bin/env bash
#
# install.sh — rebuild this Hyprland/Quickshell desktop on a fresh Arch install.
#
# The one line that fetches and runs this on a new machine is bootstrap.sh; see
# its header. Designed to be run on a MINIMAL Arch system (archinstall's minimal
# profile) from a TTY: it installs the compositor, every package the configs actually call, the configs themselves,
# the systemd units, the root-level rules, and the theme. It is idempotent —
# re-running it is a supported way to repair a half-finished install.
#
#   ./install.sh                 full install, with the screens (lib/ui.sh)
#   ./install.sh --preview       the same screens with nothing behind them
#   ./install.sh --plain         full install as plain text, asking as it goes
#   ./install.sh --yes           plain text, take every default, no prompts
#   ./install.sh --dry-run       print every action, change nothing
#   ./install.sh --only hardware run one phase
#   ./install.sh --skip virt     skip a phase
#   ./install.sh --list          list phases
#   ./install.sh --no-apps       leave out everything on the Apps list (--all-apps: nothing)
#
# What the desktop needs is always installed, and so is what is simply useful to have.
# Two lists can be edited, Apps and Features, on one page before the long part starts;
# the answers are kept, and every other way of running this uses the kept ones, or
# leaves nothing out on a first run. Leaving something out removes nothing that is
# already installed. A package that cannot be
# installed costs only itself: the run carries on, names it at the end and exits
# non-zero.
#
# NVIDIA is set up only where the machine actually has an NVIDIA discrete GPU,
# and only in one shape: the iGPU draws the desktop, the dGPU renders nothing
# until `prime-run` asks it to. Where the machine does not fit that shape the
# phase refuses rather than guesses — getting hybrid graphics wrong costs a
# black screen, not an error message. See install/README.md.

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
DOTDIR="$(dirname "$SCRIPT_DIR")"     # the repo root: configs live beside install/

DRY_RUN=0
ASSUME_YES=0
NO_ROOT=0
ONLY=""
SKIP=""
PLAIN=0
PREVIEW=0
ENGINE=0           # this is the run behind the screens: ev() in common.sh, lib/ui.sh
FLAG_APPS=""       # all|none left out, from --no-apps/--all-apps
EXCL=""            # what is left out, by name: packages, downloads, launchers
EXCL_FEATURES=""   # and phases: fingerprint hibernation snapshots
PKG_FAILED=()
MISSING_APPS=()
LOGFILE="/tmp/hyprahaan-install-$(date +%Y%m%d-%H%M%S).log"

ALL_PHASES="preflight packages configs hardware apps nvidia tools eve usersystemd system network virt theming hibernation snapshots fingerprint verify"

# shellcheck source=lib/common.sh
source "$SCRIPT_DIR/lib/common.sh"
# shellcheck source=lib/detect.sh
source "$SCRIPT_DIR/lib/detect.sh"

usage() {
    # print the header comment block, stopping at the first non-comment line
    awk 'NR<3{next} /^#/{sub(/^# ?/,""); print; next} {exit}' "$0"
    printf '\nPhases: %s\n' "$ALL_PHASES"
}

while [ $# -gt 0 ]; do
    case "$1" in
        --dry-run)      DRY_RUN=1 ;;
        --yes|-y)       ASSUME_YES=1 ;;
        --no-root)      NO_ROOT=1 ;;
        --plain|--interactive) PLAIN=1 ;;     # --interactive: what it was called until 2026-12-24
        --preview)      PREVIEW=1 ;;
        --engine)       ENGINE=1; ASSUME_YES=1 ;;       # lib/ui.sh only
        --no-apps)      FLAG_APPS=all ;;
        --all-apps)     FLAG_APPS=none ;;
        --only)         ONLY="${2:-}"; shift ;;
        --skip)         SKIP="${SKIP} ${2:-}"; shift ;;
        --list)         echo "$ALL_PHASES" | tr ' ' '\n'; exit 0 ;;
        -h|--help)      usage; exit 0 ;;
        *)              echo "unknown option: $1" >&2; usage >&2; exit 2 ;;
    esac
    shift
done

want_phase() {
    local p="$1"
    [ -n "$ONLY" ] && { [ "$ONLY" = "$p" ]; return; }
    case " $SKIP $EXCL_FEATURES " in *" $p "*) return 1 ;; esac
    return 0
}

# ═══════════════════════════════════════════════════════════════════════
# THE CHOICES
# ═══════════════════════════════════════════════════════════════════════
# Two lists, Apps and Features (Ahaan, 2026-12-24), picked on one page by lib/ui.sh.
# They replace three numbered lists by where a package came from (AUR, web apps,
# extras; 2026-11-06), 115 rows where nobody could tell what mattered. This file only
# knows what is LEFT OUT, by name.
#
# Answers are kept in a file, not only in variables, because `--only verify` is a separate
# run and has to know that a missing package was left out rather than lost. It lives
# in ~/.local/state so it stays out of ~/.config, and therefore out of the mirror.
STATE_DIR="$HOME/.local/state/hyprahaan"
CHOICES_FILE="$STATE_DIR/install-choices"

# The three older keys are read too: what they left out stays out, also the names that
# are on no list any more.
load_choices() {
    if [ -r "$CHOICES_FILE" ]; then
        EXCL="$(sed -n 's/^exclude\(_aur\|_webapps\|_extras\)\{0,1\}=//p' "$CHOICES_FILE" | tr '\n' ' ')"
        EXCL_FEATURES="$(sed -n 's/^exclude_features=//p' "$CHOICES_FILE")"
    fi
    case "$FLAG_APPS" in
        none) EXCL="" ;;
        all)  load_apps; EXCL="${APP_ITEMS[*]}" ;;
        *)    return 0 ;;
    esac
    [ "$DRY_RUN" = 1 ] || save_choices
}

save_choices() {
    mkdir -p "$STATE_DIR"
    { printf '# What was left out in install.sh, kept as the default for the next run.\n'
      printf 'exclude=%s\nexclude_features=%s\n' "$EXCL" "$EXCL_FEATURES"
    } >"$CHOICES_FILE"
}

is_excluded() { case " $EXCL " in *" $1 "*) return 0 ;; esac; return 1; }

# Web apps are the launchers that are only a URL: `chromium --app=...`. Keyed on the
# Exec line rather than a list of names, because that directory also holds launchers
# that are not web apps at all (Viewfinder, claude-code-url-handler, Ahaan's builds)
# and webapp-install.sh adds new ones under whatever name they were given.
webapp_desktops() {
    local d
    for d in "$DOTDIR"/webapps/applications/*.desktop; do
        [ -f "$d" ] || continue
        [ "$(grep -c -- '^Exec=.*--app=' "$d")" -gt 0 ] && basename "$d"
    done
    return 0
}

# Manifest names with the "aur:" prefix and comments gone, one per line.
manifest_names() {
    local k p
    while read -r k p; do printf '%s\n' "$p"; done < <(read_manifest "$SCRIPT_DIR/packages/$1.txt")
}

# load_apps -> APP_NAMES, and beside it APP_ITEMS, what each is made of ("r gcc-fortran").
# packages/apps.txt, plus every web app it does not name, in alphabetical order.
APP_NAMES=() APP_ITEMS=()
load_apps() {
    local line name w have_webapps named=" " rows=""
    local -a items kept
    [ "${#APP_NAMES[@]}" -eq 0 ] || return 0
    have_webapps=" $(webapp_desktops | tr '\n' ' ')"
    while IFS= read -r line; do
        line="${line%%#*}"
        case "$line" in *=*) ;; *) continue ;; esac
        name="${line%%=*}"; name="${name%"${name##*[! ]}"}"
        read -ra items <<<"${line#*=}"
        kept=()
        for w in "${items[@]}"; do
            case "$w" in *.desktop) case "$have_webapps" in *" $w "*) ;; *) continue ;; esac ;; esac
            kept+=("$w")
        done
        [ "${#kept[@]}" -gt 0 ] || continue
        named+="${kept[*]} "
        rows+="$name"$'\t'"${kept[*]}"$'\n'
    done <"$SCRIPT_DIR/packages/apps.txt"
    for w in $have_webapps; do
        case "$named" in *" $w "*) continue ;; esac
        name="$(sed -n 's/^Name=//p' "$DOTDIR/webapps/applications/$w" | sed -n 1p)"
        rows+="${name:-${w%.desktop}}"$'\t'"$w"$'\n'
    done
    while IFS=$'\t' read -r name w; do
        [ -n "$name" ] || continue
        APP_NAMES+=("$name"); APP_ITEMS+=("$w")
    done < <(printf '%s' "$rows" | sort -f)
}

# Is this package a row's, so that "Your apps" installs it and not "Tools"?
is_app() { load_apps; case " ${APP_ITEMS[*]} " in *" $1 "*) return 0 ;; esac; return 1; }

# ═══════════════════════════════════════════════════════════════════════
# 1 · PREFLIGHT
# ═══════════════════════════════════════════════════════════════════════
phase_preflight() {
    phase "Preflight"

    [ -r /etc/arch-release ] || die "this installer is Arch-specific (/etc/arch-release not found)"
    [ "$(id -u)" -ne 0 ] || die "do not run this as root — it installs into \$HOME and calls sudo where it must"
    have sudo || die "sudo is required and not installed"
    have pacman || die "pacman not found"

    if [ ! -d "$DOTDIR/hypr" ]; then
        die "cannot find the configs. Expected them beside install/ at: $DOTDIR"
    fi
    ok "config source: $DOTDIR"

    if ! ping -c1 -W3 archlinux.org >/dev/null 2>&1 && ! curl -sfI https://archlinux.org >/dev/null 2>&1; then
        warn "no network reachable — package phases will fail"
        ask_yn "Continue anyway?" n || die "aborted at preflight"
    else
        ok "network reachable"
    fi

    detect_all
    printf '\n%sDetected hardware%s\n' "$C_B" "$C_RST"
    print_detection

    if [ "$HW_LIVE" = 0 ]; then
        printf '\n'
        info "No Hyprland session is running. The monitor is read from its EDID"
        info "and the refresh rate is left as 'highrr', so both are correct"
        info "without one. The touchpad name is the only fact that genuinely"
        info "needs a session — complete-hardware-profile.sh fills that in at"
        info "your first login, so this is still a single-run install."
    fi

    printf '\n'
    if [ "$DRY_RUN" = 1 ]; then
        info "DRY RUN — nothing will be changed."
    else
        ask_yn "Proceed with the install?" y || die "aborted by user"
        sudo_prime
    fi
    _log_raw "preflight complete"
}

# ═══════════════════════════════════════════════════════════════════════
# 2 · PACKAGES
# ═══════════════════════════════════════════════════════════════════════

# read_manifest <file> -> prints "repo <name>" or "aur <name>" per line
read_manifest() {
    local f="$1" line
    [ -r "$f" ] || return 0
    while IFS= read -r line; do
        line="${line%%#*}"
        line="$(printf '%s' "$line" | tr -d '[:space:]')"
        [ -z "$line" ] && continue
        case "$line" in
            aur:*) printf 'aur %s\n' "${line#aur:}" ;;
            *)     printf 'repo %s\n' "$line" ;;
        esac
    done <"$f"
}

pac_install() {
    [ $# -gt 0 ] || return 0
    run sudo pacman -S --needed --noconfirm "$@"
}

# One at a time, for the same reason install_manifest falls back to one at a
# time: yay given a list aborts the whole list when one package fails to build.
# The answer flags stop yay asking about diffs and cleans, which --noconfirm
# does not cover. sudo_refresh, because a build can outlast a ticket and makepkg
# would then ask from inside its own output (see common.sh).
pkg_failed() { PKG_FAILED+=("$1"); ev failed "$1"; }
aur_install() {
    local p rc=0 i=0 lo=$SPAN_LO hi=$SPAN_HI
    for p in "$@"; do
        span $((lo + (hi - lo) * i / $#)) $((lo + (hi - lo) * (i + 1) / $#)); now "$p"; i=$((i + 1))
        if pacman -Qq "$p" >/dev/null 2>&1; then skip "$p already installed"; continue; fi
        sudo_refresh
        # voxtype-bin 1.2.1 stopped shipping every variant: its PKGBUILD fetches
        # only the CPU build, baseline, vulkan and whatever /usr/bin/voxtype
        # points at, then records the set in /usr/lib/voxtype/package-variants.
        # Moonshine and Parakeet run only on voxtype-onnx-*, which nothing points
        # /usr/bin/voxtype at (zz-engine.conf picks it), so the 1.1.1 -> 1.2.1
        # upgrade on 2026-11-16 deleted the binary the daemon ran: 203/EXEC,
        # start-limit-hit, dictation dead. Asked for here, it lands in the
        # file's explicit= line, and later upgrades keep it. Same CPU test as
        # voice-typing.sh's onnx_bin, so the build fetched is the one it picks.
        local vv=
        if [ "$p" = voxtype-bin ]; then
            vv=onnx-avx2
            [ "$(grep -c -m1 avx512f /proc/cpuinfo 2>/dev/null)" = 1 ] && vv=onnx-avx512
        fi
        if ! VOXTYPE_VARIANTS="$vv" run yay -S --needed --noconfirm --answerclean None --answerdiff None \
                 --removemake --cleanafter "$p" </dev/null; then
            warn "AUR package failed: $p (carrying on; it is listed at the end)"
            pkg_failed "$p"
            rc=1
        fi
    done
    return "$rc"
}

bootstrap_yay() {
    have yay && { skip "yay already present"; return 0; }
    sudo_refresh
    info "bootstrapping yay from the AUR"
    now "yay"
    pac_install base-devel git
    local tmp="/tmp/yay-bootstrap-$$"
    run rm -rf "$tmp"
    run git clone --depth 1 https://aur.archlinux.org/yay-bin.git "$tmp"
    # Never `makepkg -si`. makepkg runs its install step as `sudo -k pacman -U`
    # (/usr/bin/makepkg, run_pacman), and -k throws the cached ticket away, so it
    # ALWAYS asks for the password however warm the ticket is. On an unattended
    # run nobody answers: "sudo: timed out reading password" five minutes later.
    # Measured 2026-11-05: the journal shows the keepalive's `sudo -n true`
    # succeeding every 50 s throughout that prompt. That also overturns what this
    # was blamed on on 2026-09-21, a ticket lapsing during a long download. So
    # build, then install with our own sudo. yay-bin has no build dependencies,
    # hence no -s. The glob skips the -debug package makepkg also produces.
    if [ "$DRY_RUN" = 1 ]; then
        printf '  %sDRY%s (cd %s && makepkg --noconfirm && sudo pacman -U yay-bin-*)\n' "$C_DIM" "$C_RST" "$tmp"
    else
        ( cd "$tmp" && makepkg --noconfirm </dev/null \
            && sudo pacman -U --noconfirm --needed ./yay-bin-[0-9]*.pkg.tar.* ) \
            || die "yay bootstrap failed"
    fi
    run rm -rf "$tmp"
    ok "yay installed"
}

# GPU userspace is vendor-dependent — installing Intel drivers on an AMD laptop
# is worse than installing nothing.
install_gpu_userspace() {
    local vendor="" dev
    for dev in /sys/bus/pci/devices/*; do
        [ -d "$dev/drm" ] || continue
        case "$(cat "$dev/vendor" 2>/dev/null)" in
            0x8086) vendor="intel"; break ;;
            0x1002) vendor="amd";   break ;;
        esac
    done
    # The lib32 half is here, BEFORE the manifests, because steam needs a
    # lib32-vulkan-driver and pacman --noconfirm resolves a virtual package to
    # the first provider it lists, not the one matching this GPU. Steam is the
    # only reason for it, so it goes when steam does.
    local l=1
    if is_excluded steam; then l=""; fi
    case "$vendor" in
        intel) info "Intel graphics detected"; pac_install mesa vulkan-intel intel-media-driver libva-utils ${l:+lib32-mesa lib32-vulkan-intel} ;;
        amd)   info "AMD graphics detected";   pac_install mesa vulkan-radeon libva-mesa-driver libva-utils ${l:+lib32-mesa lib32-vulkan-radeon} ;;
        *)     warn "no Intel/AMD integrated GPU detected — software Vulkan"; pac_install mesa vulkan-swrast ${l:+lib32-mesa lib32-vulkan-swrast} ;;
    esac
    # CPU microcode, matched to the actual CPU
    if grep -qi 'GenuineIntel' /proc/cpuinfo; then pac_install intel-ucode
    elif grep -qi 'AuthenticAMD' /proc/cpuinfo; then pac_install amd-ucode; fi
}

# install_manifest <file...> — install every package listed, repo and AUR
# alike, in two batches. yay is bootstrapped lazily, only if an AUR entry is
# actually reached, so a machine that needs no AUR package never builds it.
#
# WHICH says which half of a mixed manifest: `needed` is what is on no list, `apps` is
# what the Apps list has and nobody unchecked. Unset is all of it.
install_manifest() {
    local repo=() aur=() kind pkg f left=0 lo=$SPAN_LO hi=$SPAN_HI mid
    for f in "$@"; do
        [ -r "$f" ] || { skip "$(basename "$f"): no such manifest"; continue; }
        while read -r kind pkg; do
            case "${WHICH:-}" in
                needed) ! is_app "$pkg" || continue ;;
                apps)   is_app "$pkg" || continue ;;
            esac
            if is_excluded "$pkg"; then left=$((left + 1)); continue; fi
            if [ "$kind" = aur ]; then aur+=("$pkg"); else repo+=("$pkg"); fi
        done < <(read_manifest "$f")
    done
    [ "$left" -eq 0 ] || skip "$left left out at your request"
    [ $((${#repo[@]} + ${#aur[@]})) -gt 0 ] || return 0
    # For the progress bar: one AUR package is about as long as ten others.
    mid=$((lo + (hi - lo) * ${#repo[@]} / (${#repo[@]} + 10 * ${#aur[@]})))
    if [ "${#repo[@]}" -gt 0 ]; then
        span "$lo" "$mid"
        info "installing ${#repo[@]} repository packages"
        # One name pacman cannot find aborts the whole transaction before it
        # installs anything: measured 2026-09-21, a repo rename cost the whole
        # run at phase 2. So: all at once for the common case, and only on
        # failure one at a time, which isolates the bad name to itself.
        if ! pac_install "${repo[@]}"; then
            warn "that transaction failed — retrying one package at a time"
            for pkg in "${repo[@]}"; do
                pac_install "$pkg" || { warn "package failed: $pkg"; pkg_failed "$pkg"; }
            done
        fi
    fi
    if [ "${#aur[@]}" -gt 0 ]; then
        span "$mid" "$hi"
        bootstrap_yay
        info "installing ${#aur[@]} AUR packages (built from source — this is the slow part)"
        aur_install "${aur[@]}" || true
    fi
}

# Steam and its lib32 stack live in multilib, which pacman.conf ships commented
# out. Edited in place (a whole-file copy would mean .pacnew on every pacman
# update); only the two lines of that one section.
enable_multilib() {
    if [ "$(pacman-conf --repo-list 2>/dev/null | grep -cx multilib || true)" -gt 0 ]; then
        skip "multilib already enabled"
        return 0
    fi
    run sudo cp -a /etc/pacman.conf "/etc/pacman.conf.bak-$BACKUP_STAMP"
    run sudo sed -i '/^#\[multilib\]/,/^#Include/ s/^#//' /etc/pacman.conf
    ok "multilib enabled"
}

# ── the power-profile daemon, and only ONE of them ───────────────────────
# asusd and power-profiles-daemon both drive
# /sys/firmware/acpi/platform_profile, and installing both is how a machine
# ends up with a profile that changes on its own — the fault this repo chased
# on 2026-09-15 and the reason the verify phase now treats "both running" as a
# failure rather than a degradation.
#
# So the installer picks the same one scripts/power-profile.sh will:
# POWER_PROFILE_BACKEND from the hardware profile, which is asusd wherever
# asusctl can exist and ppd everywhere else. power-profiles-daemon is therefore
# NOT in 10-core.txt any more — a flat manifest cannot express "one or the
# other", and having it there is what would quietly reinstate the conflict on
# the next rebuild.
#
# asusctl is AUR, so this runs after yay is available; install_manifest's AUR
# batch has already bootstrapped it by the time phase_packages calls this.
install_power_backend() {
    if [ "${HW_POWER_BACKEND:-ppd}" = asusd ]; then
        info "power profiles: asusd (ASUS platform — it also owns the charge"
        info "  limit and the fan curves, and re-applies the profile on resume)"
        aur_install asusctl || warn "asusctl failed to build — falling back to ppd"
        if have asusctl; then
            # asusd ships as a static unit; enabling is a no-op where it is
            # already socket-activated, and the failure is not fatal either way
            # because power-profile.sh re-checks liveness at call time.
            run sudo systemctl enable --now asusd 2>/dev/null || true
            # The loser is MASKED, not merely left uninstalled: ppd is
            # D-Bus-activatable, so anything that asks for it can start it and
            # it will write the same knob. Masking is what makes "one owner"
            # true rather than merely intended.
            if pacman -Q power-profiles-daemon >/dev/null 2>&1; then
                warn "power-profiles-daemon is installed alongside asusd — masking it"
                run sudo systemctl mask --now power-profiles-daemon 2>/dev/null || true
            fi
            return 0
        fi
        warn "asusctl is not available after all — installing power-profiles-daemon"
    else
        info "power profiles: power-profiles-daemon"
    fi
    pac_install power-profiles-daemon
    run sudo systemctl enable --now power-profiles-daemon 2>/dev/null || true
}

phase_packages() {
    phase "Packages"

    step "Update the system"
    enable_multilib

    # -Syu, not -Sy: installing on top of a bare -Sy is a partial upgrade, and
    # on a machine installed from an ISO a few months old that is real. The
    # keyring goes first because packages signed since the ISO was built fail
    # with "signature is unknown trust" otherwise.
    info "upgrading the system first"
    run sudo pacman -Sy --needed --noconfirm archlinux-keyring
    run sudo pacman -Su --noconfirm

    # Core and fonts go on every machine.
    step "Desktop"
    span 0 6;   install_gpu_userspace
    span 6 100; install_manifest "$SCRIPT_DIR/packages/10-core.txt"
    step "Fonts"
    install_manifest "$SCRIPT_DIR/packages/30-fonts.txt"

    step "Tools"
    span 0 55; WHICH=needed install_manifest "$SCRIPT_DIR/packages/40-apps.txt"

    # Laptop-only: the battery panel and the fingerprint reader have nothing
    # to do on a desktop.
    if [ -n "${HW_BATTERY:-}" ]; then
        span 55 58; install_manifest "$SCRIPT_DIR/packages/20-laptop.txt"
    else
        skip "no battery detected — laptop packages skipped"
    fi

    # Virtualisation, only where the CPU can actually do it.
    if is_excluded virtual-machines; then
        skip "virtual machines left out at your request"
    elif [ "${HW_KVM:-0}" = 1 ]; then
        span 58 66; install_manifest "$SCRIPT_DIR/packages/60-virt.txt"
    else
        skip "no VT-x/AMD-V support — virtualisation packages skipped"
    fi

    span 66 68; install_power_backend

    # AUR last in each half: it is the slow, fallible part.
    # freesurfer-bin (18 GiB) was here behind --with-heavy until 2026-11-08. Ahaan:
    # it was a one-time install for one project and never belongs on a new machine,
    # so the manifest and the flag are gone rather than left defaulting to off.
    span 68 100; WHICH=needed install_manifest "$SCRIPT_DIR/packages/50-aur.txt"

    # Before the configs, which ask what is here: with no Zen they point the default
    # browser at chromium.
    step "Your apps"
    WHICH=apps install_manifest "$SCRIPT_DIR/packages/40-apps.txt" "$SCRIPT_DIR/packages/50-aur.txt"

    if [ "${#PKG_FAILED[@]}" -gt 0 ]; then
        warn "${#PKG_FAILED[@]} package(s) failed: ${PKG_FAILED[*]}"
    else
        ok "packages complete"
    fi
}

# ═══════════════════════════════════════════════════════════════════════
# 3 · CONFIGS
# ═══════════════════════════════════════════════════════════════════════
# Anything matching these never reaches ~/.config/scripts.
SCRIPT_EXCLUDES=(
    'wake-lag-*'            # diagnostics: bulky captures, hardcoded project path
    'diagnose-wake-lag.sh'
    'inject-scroll.c'       # test tooling, not runtime
    'wlr-*.xml'
    'backup_files.sh'       # names personal directories; not part of the desktop
)

deploy_scripts() {
    local src="$DOTDIR/scripts" dst="$HOME/.config/scripts" args=() e
    [ -d "$src" ] || { skip "scripts: not present in this checkout"; return 0; }
    for e in "${SCRIPT_EXCLUDES[@]}"; do args+=(--exclude "$e"); done
    backup_path "$dst"
    run mkdir -p "$dst"
    run rsync -a --exclude '.git' --exclude 'wake-lag-logs/' "${args[@]}" "$src"/ "$dst"/
    ok "scripts -> $dst (diagnostics and personal scripts excluded)"
}

phase_configs() {
    phase "Configs"

    local d
    # Quickshell apps + compositor. These exist in both the source repo and the
    # dotfiles mirror; anything absent is skipped rather than treated as an error.
    # hyprland.conf and hyprlock.conf are the dormant hyprlang originals, kept
    # in the repo as rollback references. Nothing reads them — the live config is
    # hyprland.lua and the lockscreen is the Quickshell app — so they are not
    # deployed. colors-hyprland.lua is likewise absent from the repo: it is
    # generated by pywal, and phase 7 links it into place.
    deploy_dir "$DOTDIR/hypr" "$HOME/.config/hypr" \
               --exclude 'hyprland.conf' --exclude 'hyprlock.conf' --exclude 'hyprpaper.conf' \
               --exclude '*.bak-*' || true

    # `shell` is the whole desktop in one Quickshell config since 2026-09-14;
    # it replaced taskbar/, macshell/ and finder/, which a machine installed
    # before that still has. They are stale rather than harmful — nothing
    # starts them any more — and removing another machine's directories is not
    # this installer's business, so they are left alone and simply not deployed.
    # nvim is the LazyVim config (2026-09-20). Only the config travels; the
    # plugins are restored from lazy-lock.json (which is why that file is
    # mirrored with it) by phase_apps, which also waits for Mason and the parsers.
    for d in shell lockscreen \
             kitty cava fastfetch neofetch btop mpv yazi gtk-3.0 gtk-4.0 nvim; do
        deploy_dir "$DOTDIR/$d" "$HOME/.config/$d" || true
    done

    # scripts/ is deployed with exclusions. ~/.config/scripts is mirrored into a
    # PUBLIC dotfiles repo by backup_configs.sh, so the wake-lag diagnostics
    # (bulky, machine-specific, and hardcoding a project path) and the personal
    # file-backup script stay in the source repo and never land there.
    deploy_scripts

    # Small files this desktop reads that no mirrored directory covers. They are
    # source in install/templates/config/, not synced from live, so a change to
    # the live copy needs copying there too. hyprland-portals.conf is the
    # load-bearing one: it is what names gnome-keyring as the Secret portal.
    # environment.d/libvirt.conf points virsh and virt-manager at the system
    # instance, where the virt phase built the networks and pools.
    deploy_dir "$SCRIPT_DIR/templates/config" "$HOME/.config" || true

    # Single files, which live in differently-shaped places in the mirror.
    deploy_file "$DOTDIR/starship/starship.toml" "$HOME/.config/starship.toml" || \
        deploy_file "$DOTDIR/starship.toml" "$HOME/.config/starship.toml" || true
    # mimeapps.list decides which app opens which file type. The dotfiles
    # mirror carries the live copy (backup_configs.sh keeps it fresh); the
    # template beside install/ is the guaranteed fallback, so a run from the
    # source repo — where the mirror-shaped files do not exist — still gets it.
    deploy_file "$DOTDIR/mimeapps.list" "$HOME/.config/mimeapps.list" || \
        deploy_file "$SCRIPT_DIR/templates/mimeapps.list" "$HOME/.config/mimeapps.list" || true
    # Zen is the default browser in those files and an AUR package, so with the AUR
    # declined (or Zen's build failed) every link would fall through to whatever
    # happens to be next. chromium is in 10-core.txt. Checks the program rather than
    # the answer, so a machine that already has Zen keeps it.
    if [ ! -f /usr/share/applications/zen.desktop ] && [ "$DRY_RUN" = 0 ]; then
        [ ! -f "$HOME/.config/mimeapps.list" ] || sed -i 's/\bzen\.desktop/chromium.desktop/g' "$HOME/.config/mimeapps.list"
        [ ! -f "$HOME/.config/scripts/ui.conf" ] || sed -i \
            -e 's/^DEFAULT_BROWSER="zen[^"]*"/DEFAULT_BROWSER="chromium"/' \
            -e 's/^DEFAULT_BROWSER_DESKTOP="zen[^"]*"/DEFAULT_BROWSER_DESKTOP="chromium.desktop"/' \
            "$HOME/.config/scripts/ui.conf"
    fi
    # The shell rc files carry ABSOLUTE /home/<user>/ paths in a few aliases —
    # they are hand-written files that live only in the mirror, so nothing has
    # ever expanded $HOME in them. Under a different username those aliases
    # point at a home that does not exist and fail with "no such file". This is
    # the same rewrite the webapp .desktop files get below, and for the same
    # reason; it is applied here rather than asked of the rc files themselves,
    # because for a mirror-only file the LIVE copy is the source of truth and
    # the installer does not get to edit it upstream.
    # .vimrc is in this loop rather than beside it because it lands in the same
    # place from the same directory. It carries no /home paths today, so the
    # rewrite below is a no-op for it — which is the point: a file that gains
    # one later is already covered.
    local rc
    for rc in .zshrc .bashrc .vimrc; do
        # shellrc/ since 2026-09-14: $DOTDIR/shell is the Quickshell config now
        # (it was taskbar + macshell + finder), and these two rc files used to
        # live in a directory of that name. The old path is still read so a
        # mirror cloned from before the rename still deploys a login shell.
        local rcsrc="$DOTDIR/shellrc/$rc"
        [ -f "$rcsrc" ] || rcsrc="$DOTDIR/shell/$rc"
        deploy_file "$rcsrc" "$HOME/$rc" || continue
        [ "$DRY_RUN" = 0 ] && sed -i "s#/home/[A-Za-z0-9_.-]\+/#$HOME/#g" "$HOME/$rc"
    done
    ok "shell rc files repointed at $HOME"

    # Webapp .desktop files and their icons — the dock's ChatGPT/Claude/
    # TradingView entries point at ~/.local/share/icons/webapps.
    # Webapp launchers. Their `Icon=` lines are ABSOLUTE paths into the original
    # machine's home (a .desktop file cannot expand $HOME), so every one of them
    # would show a blank icon under a different username. Rewrite them to this
    # user's home after copying.
    # Excluded web apps are left out of the copy here, and their dock pins in
    # deploy_dock_pins. The rest of that directory is not web apps and still goes.
    local webapp_excl=() webapp_kept=0 w
    for w in $(webapp_desktops); do
        if is_excluded "$w"; then
            webapp_excl+=(--exclude "$w")
        else
            webapp_kept=$((webapp_kept + 1))
        fi
    done
    if [ "${#webapp_excl[@]}" -gt 0 ]; then
        skip "$((${#webapp_excl[@]} / 2)) web app(s) left out at your request"
    fi
    if deploy_dir "$DOTDIR/webapps/applications" "$HOME/.local/share/applications" ${webapp_excl[@]+"${webapp_excl[@]}"}; then
        if [ "$DRY_RUN" = 0 ]; then
            # A generated cache must never be copied in from the repo — it is
            # rebuilt below and a stale one hides newly added entries.
            rm -f "$HOME/.local/share/applications/mimeinfo.cache"
            # Rewrite ANY reference to the original user's home, not just the
            # icon dir: claude-code-url-handler.desktop points its Exec= at
            # ~/.local/bin, and a .local/share-only pattern silently missed it.
            find "$HOME/.local/share/applications" -name '*.desktop' -exec \
                sed -i "s#/home/[A-Za-z0-9_.-]\+/#$HOME/#g" {} +
        fi
        # Three of them open in Brave, which is a row of its own: without it they
        # open in chromium, which is always here, rather than disappear.
        if [ "$DRY_RUN" = 0 ] && ! have brave; then
            for w in $(webapp_desktops); do
                [ -f "$HOME/.local/share/applications/$w" ] || continue
                sed -i -e 's/^Exec=brave /Exec=chromium /' -e 's/^StartupWMClass=brave-/StartupWMClass=chrome-/' \
                    "$HOME/.local/share/applications/$w"
            done
        fi
        ok "webapp launchers repointed at $HOME"
    fi
    # Nothing but a web app uses these (the other launchers name themed icons). All
    # or none: the files are not named after the launchers, and a spare icon costs
    # nothing.
    if [ "$webapp_kept" -gt 0 ]; then
        deploy_dir "$DOTDIR/webapps/icons" "$HOME/.local/share/icons/webapps" || true
    fi

    # neofetch's config points image_source at a wallpaper by absolute path.
    # Same class as the rc files and the .desktop entries above: it is a
    # mirror-only file, so nothing ever expanded $HOME in it, and under a
    # different username it names a directory that does not exist. neofetch
    # then falls back to ASCII with no complaint, which is why this was never
    # noticed. Rewritten here rather than excluded, because the rest of the
    # file is a real config worth keeping.
    if [ "$DRY_RUN" = 0 ] && [ -f "$HOME/.config/neofetch/config.conf" ]; then
        sed -i "s#/home/[A-Za-z0-9_.-]\+/#$HOME/#g" "$HOME/.config/neofetch/config.conf"
    fi
    # The mirror carries no wallpapers since 2026-12-25: people bring their own.
    # One empty folder per palette, because Settings -> Wallpapers -> By palette
    # shows exactly the folder named after the palette in force.
    local pal_json
    for pal_json in "$DOTDIR"/scripts/palettes/*.json; do
        [ -f "$pal_json" ] || continue
        run mkdir -p "$HOME/Pictures/wallpapers/$(basename "$pal_json" .json)"
    done

    # Remove artefacts the mirror carries that must never reach a live config:
    # a pre-NVIDIA backup of hyprland.lua (Hyprland would not read it, but it is
    # confusing), and voxtype's generated hyprlang submap file, which is dead
    # here — nothing sources conf.d, the live config is Lua, and its contents use
    # the pre-0.55 positional `hyprctl dispatch` form that silently no-ops.
    run rm -f "$HOME/.config/hypr/hyprland.lua.bak-preNvidia"
    run rm -f "$HOME/.config/hypr/conf.d/voxtype-submap.conf"

    # Scripts that were merged into another script. deploy_scripts uses rsync
    # WITHOUT --delete (an install must never eat files it does not own), so a
    # superseded script would otherwise sit in ~/.config/scripts forever, still
    # executable and still findable. hyprbars-minimize.sh and
    # toggle-hyprbars.sh merged into hyprbars.sh on 2026-09-02; hyprbars.sh
    # itself is gone as of 2026-09-11, with the plugin. The one part of it a
    # keybind still reaches — SUPER+D's zoom — is window-zoom.sh now, so an
    # existing machine has to lose the old file or SUPER+D keeps finding it.
    run rm -f "$HOME/.config/scripts/hyprbars-minimize.sh"
    run rm -f "$HOME/.config/scripts/toggle-hyprbars.sh"
    run rm -f "$HOME/.config/scripts/hyprbars.sh"

    # Every launcher and script must be executable — rsync preserves the bit,
    # but a git checkout on a fresh clone may not.
    #
    # The agent-usage-* clause is NOT redundant with *.sh. A collector carries
    # no extension by contract — the id is what follows agent-usage-, so
    # agent-usage-claude and agent-usage-codex are Python files with no suffix
    # at all — and for them the execute bit is the registration, not a
    # convenience: agent-usage-update.sh and the taskbar's own collector scan
    # both enumerate with `[ -x ]`. Measured on a clone with the bits stripped:
    # update.sh exits 0, writes no record, and the agents module never appears
    # in the bar. A silent zero, which is why it is fixed here rather than
    # left to git. cursor-theme.py is the same: palette.sh asks `[ -x ]` and
    # without the bit the cursor is quietly never made (2026-12-24).
    if [ "$DRY_RUN" = 0 ]; then
        find "$HOME/.config/scripts" "$HOME/.config"/{shell,lockscreen} \
             -maxdepth 1 \( -name '*.sh' -o -name 'agent-usage-*' -o -name 'cursor-theme.py' \) \
             -exec chmod +x {} + 2>/dev/null || true
    fi
    ok "launch scripts and agent collectors marked executable"

    run xdg-user-dirs-update

    # Without these, a freshly copied .desktop file is invisible to mime
    # handling and its icon does not resolve until something else happens to
    # trigger a refresh. (finder parses .desktop files itself so it is
    # unaffected, but `gio launch`, xdg-open and GTK all read these caches.)
    if have update-desktop-database; then
        run update-desktop-database "$HOME/.local/share/applications"
        ok "desktop database rebuilt"
    fi
    if have gtk-update-icon-cache && [ -d "$HOME/.local/share/icons/hicolor" ]; then
        run gtk-update-icon-cache -f -t "$HOME/.local/share/icons/hicolor"
    fi
    ok "configs deployed"
}

# ═══════════════════════════════════════════════════════════════════════
# 4 · HARDWARE
# ═══════════════════════════════════════════════════════════════════════
phase_hardware() {
    phase "Hardware profile"
    detect_all
    print_detection
    write_hardware_env

    if [ "$HW_LIVE" = 0 ]; then
        skip "written from a TTY: the monitor uses highrr, and complete-hardware-profile.sh fills the touchpad in at first login"
    fi
    if [ -z "${HW_BATTERY:-}" ]; then
        skip "no battery — the taskbar's battery panel will read as empty"
    fi
}

# ═══════════════════════════════════════════════════════════════════════
# 5 · NVIDIA — hybrid graphics: the iGPU draws, the dGPU offloads
# ═══════════════════════════════════════════════════════════════════════
# Runs AFTER configs and hardware, deliberately. hyprland.lua's iGPU pin has to
# be deployed, and hardware.env has to name the iGPU, BEFORE a driver exists
# that could take the display. That ordering is the entire safety argument: with
# the pin already in place, a broken NVIDIA install degrades to "offload does
# not work" and never to a black screen, because eDP stays on i915 either way.
#
# The model this implements, and the only one it implements:
#
#   the iGPU draws every pixel, always. The dGPU renders nothing until a
#   command asks for it by name (`prime-run <cmd>`), and drops back to D3cold
#   by itself a few seconds after that command exits.
#
# It writes no module parameters and enables no units. On an Ampere-or-later
# notebook with the open modules the defaults are already right, and three
# pieces of standard wiki advice are actively wrong here — packages/90-nvidia.txt
# records which three and why. What this phase does instead is: refuse where the
# machine does not match the model, install, then CHECK what the packages
# placed. Nothing here edits hyprland.lua, mkinitcpio.conf or the bootloader.

# nvidia_intree_ko — is there an nvidia kernel module in a path the mkinitcpio
# `kms` hook globs (kernel/drivers/gpu/drm/)? That hook is the only thing that
# would pull one into the initramfs, and we do not want early KMS for a card
# that is supposed to stay asleep. Prints the offending path, or nothing.
#
# This replaces the obvious test. `lsinitcpio -l <img> | grep -ci nvidia` reads
# 663 on this laptop and means nothing at all: those are nouveau's firmware
# blobs from linux-firmware-nvidia (214 MB of them — it is why the UKI here is
# 147 MB), not modules. Count modules, and count them where they live.
nvidia_intree_ko() {
    find /usr/lib/modules -path '*/kernel/drivers/gpu/drm/*' -name 'nvidia*.ko*' \
         2>/dev/null | head -1
}

phase_nvidia() {
    phase "NVIDIA"

    # ── is there anything here to do? ──────────────────────────────────
    if [ -z "${HW_DGPU_PCI:-}" ]; then
        skip "no discrete GPU on this machine — nothing to set up"
        return 0
    fi
    if [ "${HW_DGPU_VENDOR:-}" != nvidia ]; then
        skip "discrete GPU is ${HW_DGPU_VENDOR:-unknown} (${HW_DGPU_NAME:-?}), not NVIDIA"
        info "mesa already drives it and DRI_PRIME=1 is the offload switch there,"
        info "so there is nothing vendor-specific left for this installer to do."
        return 0
    fi

    info "discrete   : ${HW_DGPU_NAME:-?}  (${HW_DGPU_PCI}, device ${HW_DGPU_DEVID:-?})"
    info "integrated : ${HW_IGPU_PCI:-<none — see below>}"

    # ── refusals, in the order they matter ─────────────────────────────
    # A MUX in discrete mode wires the internal panel straight to the dGPU. The
    # iGPU then has no outputs, so pinning Hyprland to it is a guaranteed black
    # screen. Nothing here ever writes the MUX back: flipping it from a running
    # session is a reboot into the unknown, and it is a firmware setting.
    if [ -n "${HW_GPU_MUX:-}" ] && [ "${HW_GPU_MUX}" != 1 ]; then
        warn "the GPU MUX reads ${HW_GPU_MUX} (discrete / \"Ultimate\"), not 1 (hybrid)."
        warn "The panel is wired to the dGPU, so it draws the desktop and never"
        warn "sleeps — the opposite of what this setup is for. Set the MUX back to"
        warn "hybrid in the firmware and re-run this phase."
        skip "NVIDIA phase skipped (MUX not in hybrid mode)"
        return 0
    fi

    if [ -z "${HW_IGPU_PCI:-}" ]; then
        warn "no integrated GPU owns the internal panel, so there is nothing to pin"
        warn "Hyprland to and no fallback if the driver misbehaves."
        warn "This installer only knows the hybrid model. An NVIDIA-only machine"
        warn "needs a different configuration — session-wide GBM_BACKEND and"
        warn "__GLX_VENDOR_LIBRARY_NAME, nvidia_drm.modeset — which nothing in"
        warn "this repo has ever run, so it is not going to be guessed at here."
        skip "NVIDIA phase skipped (no integrated GPU)"
        return 0
    fi

    # The open kernel modules need GSP firmware: Turing (RTX 20 / GTX 16) or
    # newer. Older cards are not a smaller version of this setup, they are a
    # different one — see the comment in dgpu_supports_nvidia_open().
    if ! dgpu_supports_nvidia_open "${HW_DGPU_DEVID:-}"; then
        warn "device ID ${HW_DGPU_DEVID:-?} is pre-Turing, and the open kernel modules"
        warn "need GSP firmware (Turing / RTX 20 / GTX 16 and newer)."
        warn "The proprietary 'nvidia' driver would drive it, but there VRAM does"
        warn "not survive suspend unless nvidia-suspend/-resume/-hibernate are"
        warn "enabled — and those run nvidia-sleep.sh, which does 'chvt 63' before"
        warn "every suspend. Putting a VT switch in the middle of this desktop's"
        warn "ext_session_lock_v1 lock path is the one failure this repo will not"
        warn "design in, so it is not automated."
        info "By hand, if you want it anyway:"
        info "    sudo pacman -Syu nvidia nvidia-utils nvidia-prime"
        info "and then do not suspend with an offloaded application running."
        skip "NVIDIA phase skipped (pre-Turing dGPU)"
        return 0
    fi

    if [ "${HW_SECUREBOOT:-0}" = 1 ]; then
        warn "Secure Boot is enforcing. nvidia-open is an out-of-tree module and"
        warn "nothing here signs it, so the kernel will refuse to load it and the"
        warn "dGPU simply stays dark. The desktop is unaffected either way — it"
        warn "never leaves the iGPU — but offload will not work until it is signed"
        warn "or Secure Boot is turned off."
        ask_yn "Install anyway?" n || { skip "NVIDIA phase skipped (Secure Boot)"; return 0; }
    fi

    # ── the black-screen regression guard ──────────────────────────────
    # AQ_DRM_DEVICES is a COLON-SEPARATED list (aquamarine parses it with
    # CVarList(..., ':', ...)), and a PCI by-path name is full of colons:
    # "/dev/dri/by-path/pci-0000:00:02.0-card" is shredded into three fragments,
    # aquamarine finds no GPU, and Hyprland aborts at startup with
    #     drm: Found no gpus to use, cannot continue
    # which is a black screen and a TTY recovery. That is exactly what happened
    # the first time this was set up here. It is only fatal once a driver exists
    # for the dGPU, which is what the next command installs — so it is checked
    # here, before, and it stops the phase rather than warning.
    local hl="$HOME/.config/hypr/hyprland.lua"
    if [ ! -f "$hl" ]; then
        warn "$hl is not deployed yet — run the configs phase first, so the iGPU"
        warn "pin is in place before a driver exists that could take the display."
        skip "NVIDIA phase skipped (configs not deployed)"
        return 0
    fi
    if [ "$(grep -c 'AQ_DRM_DEVICES.*by-path' "$hl" || true)" -gt 0 ]; then
        die "$hl passes a by-path name to AQ_DRM_DEVICES. That variable is
  colon-separated and a by-path name contains colons, so Hyprland would find no
  GPU and abort at startup once the NVIDIA driver is loaded. Deploy the current
  hypr/hyprland.lua, which resolves the PCI address to a plain /dev/dri/cardN."
    fi
    ok "the deployed hyprland.lua pins by resolved cardN, not by by-path name"

    local node
    node=$(readlink -f "/dev/dri/by-path/pci-${HW_IGPU_PCI}-card" 2>/dev/null || true)
    if [ -n "$node" ]; then
        info "iGPU is $node right now. hyprland.lua re-resolves that at parse time,"
        info "which is what absorbs the renumbering this driver install causes —"
        info "cardN ordering is probe-order dependent and it WILL move."
    fi

    # Installing the driver rebuilds the initramfs. The image on this laptop is
    # 147 MB, so a small ESP is a real failure mode: the rebuild half-writes and
    # the machine does not boot.
    local bootfree
    bootfree=$(df -Pm /boot 2>/dev/null | awk 'NR==2{print $4}')
    if [ -n "${bootfree:-}" ] && [ "$bootfree" -lt 300 ]; then
        warn "/boot has ${bootfree} MB free and this install rebuilds the initramfs."
        warn "That image is 147 MB on this hardware. Free some space first."
        ask_yn "Continue anyway?" n || { skip "NVIDIA phase skipped (low /boot space)"; return 0; }
    fi

    # ── say what will happen, then do it ───────────────────────────────
    printf '\n'
    info "This phase will:"
    info "  · pacman -Syu the packages in packages/90-nvidia.txt (a FULL upgrade)"
    info "  · check the nouveau blacklist and the suspend-notifier options that"
    info "    nvidia-utils ships, and write a fallback drop-in only if absent"
    info "  · make sure nvidia-suspend/-resume/-hibernate and nvidia-powerd stay"
    info "    disabled — 90-nvidia.txt records why all four are hazards here"
    info "  · check that no nvidia module can reach the initramfs"
    info "It does not touch hyprland.lua, mkinitcpio.conf or the bootloader."
    printf '\n'
    ask_yn "Set up NVIDIA PRIME offload now?" y || { skip "NVIDIA phase skipped by user"; return 0; }

    local kind pkg pkgs=()
    while read -r kind pkg; do pkgs+=("$pkg"); done < <(read_manifest "$SCRIPT_DIR/packages/90-nvidia.txt")
    [ "${#pkgs[@]}" -gt 0 ] || die "packages/90-nvidia.txt lists no packages"

    # A full -Syu, not the -S every other phase uses. nvidia-open is a PREBUILT
    # module with a hard dependency on one exact kernel: installing it after a
    # bare -Sy can leave the kernel and the module out of step, and a kernel
    # with no NVIDIA module is a machine that boots to no offload at best. The
    # pair must always move together. This is the one real cost of choosing a
    # prebuilt module over -dkms, and it is cheap as long as nothing ever
    # partial-syncs.
    info "installing: ${pkgs[*]}"
    run sudo pacman -Syu --needed --noconfirm "${pkgs[@]}"

    # 32-bit userspace, but only where multilib is actually on. The thing that
    # breaks without it is Steam, silently, with a GL error at launch — and a
    # machine with no multilib has nothing that could load it.
    if [ "$(pacman-conf --repo-list 2>/dev/null | grep -cx multilib || true)" -gt 0 ]; then
        info "multilib is enabled — installing the matching 32-bit userspace"
        pac_install lib32-nvidia-utils
    else
        skip "multilib not enabled — lib32-nvidia-utils skipped (Steam would want it)"
    fi

    # ── what the packages placed ───────────────────────────────────────
    # nvidia-utils ships both of these. They are CHECKED, not written: a future
    # packaging change then shows up here as a warning instead of later as
    # mystery behaviour, and this installer does not own files pacman owns.
    if grep -rqs '^blacklist nouveau' /usr/lib/modprobe.d /etc/modprobe.d; then
        ok "nouveau is blacklisted (shipped in nvidia-utils.conf)"
    else
        warn "no nouveau blacklist anywhere in modprobe.d — nouveau may bind the"
        warn "card before nvidia can, and offload will silently use zink instead."
    fi

    if grep -rqs 'NVreg_UseKernelSuspendNotifiers=1' /usr/lib/modprobe.d /etc/modprobe.d; then
        ok "kernel suspend notifiers on — VRAM preservation is automatic"
    else
        warn "NVreg_UseKernelSuspendNotifiers is not set anywhere. With the open"
        warn "modules that is what makes VRAM survive suspend; writing a drop-in."
        run_sh "sudo tee /etc/modprobe.d/zz-hyprahaan-nvidia.conf >/dev/null <<'MODEOF'
# Written by install.sh because nvidia-utils did not ship nvidia-sleep.conf.
#
# With the OPEN kernel modules, video memory preservation across suspend is
# handled automatically as long as the kernel suspend notifiers are enabled;
# NVreg_PreserveVideoMemoryAllocations is for the proprietary module and is
# deliberately NOT set here. The save file must not land on tmpfs — that is
# the RAM being saved — so /var/tmp, never /tmp.
options nvidia NVreg_UseKernelSuspendNotifiers=1
options nvidia NVreg_TemporaryFilePath=/var/tmp
MODEOF"
        ok "/etc/modprobe.d/zz-hyprahaan-nvidia.conf written"
    fi

    # ── the four units that must stay off ──────────────────────────────
    # nvidia-suspend, -resume and -hibernate all run nvidia-sleep.sh, which does
    # `chvt 63` before every suspend and switches back on resume. With the open
    # modules they buy nothing, and they put a VT switch in the middle of the one
    # path on this machine that can strand you at a permanently locked screen.
    # nvidia-powerd is a second arbitrator on the package power budget: harmless
    # in itself, but it confounds any power investigation, so it stays off until
    # enabling it is a deliberate experiment.
    local u state
    for u in nvidia-suspend nvidia-resume nvidia-hibernate nvidia-powerd; do
        state=$(systemctl is-enabled "$u.service" 2>/dev/null || true)
        case "$state" in
            enabled|enabled-runtime)
                warn "$u.service is enabled — disabling it"
                run sudo systemctl disable "$u.service" ;;
            "") skip "$u.service: not present" ;;
            *)  ok "$u.service: $state" ;;
        esac
    done

    # ── the initramfs must stay clean ──────────────────────────────────
    # Measured here: the open modules install to extramodules/, which the kms
    # hook cannot see (it globs the kernel tree's drivers/gpu/drm/), so no
    # nvidia module lands in the image. nouveau.ko DOES land — autodetect finds
    # the card — but the modconf hook copies modprobe.d in alongside it, so the
    # blacklist applies at early boot too and nouveau never binds.
    case "$(grep -E '^MODULES=' /etc/mkinitcpio.conf 2>/dev/null | head -1)" in
        *nvidia*)
            warn "mkinitcpio MODULES= contains nvidia. That is early KMS for a card"
            warn "that should stay asleep, and it bloats an already large image."
            warn "Remove it and re-run mkinitcpio -P." ;;
        *)  ok "mkinitcpio MODULES= has no nvidia entry (no early KMS)" ;;
    esac
    local intree
    intree=$(nvidia_intree_ko)
    if [ -n "$intree" ]; then
        warn "an nvidia module sits in a path the kms hook globs:"
        warn "  $intree"
        warn "it will be pulled into the initramfs. Look at the image before"
        warn "changing anything — dropping 'kms' from HOOKS is the usual fix, but"
        warn "that is not a change to make on a guess."
    else
        ok "no nvidia module in a kms-hook path — the initramfs stays clean"
    fi

    # ── what to check after the reboot ─────────────────────────────────
    printf '\n'
    printf '  %sNothing above is live until you reboot.%s Then, in order:\n\n' "$C_B" "$C_RST"
    cat <<GATES
    lsmod | grep -E 'nvidia|nouveau'      # nvidia* present, nouveau ABSENT
    cat /sys/bus/pci/devices/$HW_DGPU_PCI/power/runtime_status   # suspended
    cat /sys/bus/pci/devices/$HW_DGPU_PCI/power_state            # D3cold
    prime-run glxinfo -B | grep 'OpenGL renderer'                # names the dGPU

  The middle two are the gate that decides whether this was worth doing. If the
  card does not go back to sleep on an idle desktop, roll the whole thing back
  rather than tuning it — fine-grained RTD3 is supposed to work by default on an
  Ampere-or-later notebook, and if it does not, something is wrong that module
  parameters will not fix. The reversal is one command, and the nouveau
  blacklist lives inside the package, so removing it restores exactly today:

    sudo pacman -R ${pkgs[*]} && sudo reboot

  Give it a minute first: udev runs nvidia-modprobe on device add, so the stack
  initialises at boot and the card sits awake briefly before settling. And note
  that nvidia-smi is not a free query — it WAKES the GPU. Run it once if you
  want, then re-check runtime_status and confirm it goes back down.

  Day to day: prime-run <command>. For a launcher entry, copy the .desktop into
  ~/.local/share/applications/ and prefix Exec= with prime-run. Anything spawned
  from a Quickshell Process still needs the detach form
  (setsid ... </dev/null >/dev/null 2>&1 &) — more so offloaded, because the
  NVIDIA stack writes more to stderr at startup than mesa does.
GATES
    _log_raw "nvidia phase complete"
}

# ═══════════════════════════════════════════════════════════════════════
# 6 · APPS  (per-application config that is not just a directory copy)
# ═══════════════════════════════════════════════════════════════════════
phase_apps() {
    phase "Application config"

    # ── voxtype ────────────────────────────────────────────────────────
    if have voxtype; then
        # Order matters: `voxtype setup --download` rewrites `model =` in the
        # config file as a side effect, so download FIRST and write the config
        # afterwards, or the config silently ends up on the wrong model.
        info "downloading the base.en whisper model (skipped if already present)"
        run_sh "voxtype setup --download --model base.en >/dev/null 2>&1 || true"

        local vt="$HOME/.config/voxtype/config.toml"
        backup_path "$vt"
        run mkdir -p "$(dirname "$vt")"
        if [ "$DRY_RUN" = 0 ]; then
            sed "s|@HOME@|$HOME|g" "$SCRIPT_DIR/templates/voxtype-config.toml" >"$vt"
        fi
        # The template is a whisper config, so the build Settings -> Tools ->
        # Voice typing may have selected no longer applies; vulkan.conf below
        # is left to decide. See scripts/voice-typing.sh.
        run rm -f "$HOME/.config/systemd/user/voxtype.service.d/zz-engine.conf"
        ok "voxtype config written"

        # Validate with voxtype's own resolver rather than trusting the write.
        if [ "$DRY_RUN" = 0 ] && ! voxtype -c "$vt" config >/dev/null 2>&1; then
            warn "voxtype rejected its own config — check $vt"
        fi

        # The Vulkan build keeps the model in GPU memory: 477 MB RSS -> 62 MB,
        # and ~8x faster. Only wire it up if that binary actually shipped.
        if [ -x /usr/lib/voxtype/voxtype-vulkan ]; then
            deploy_file "$SCRIPT_DIR/user-systemd/voxtype.service.d/vulkan.conf" \
                        "$HOME/.config/systemd/user/voxtype.service.d/vulkan.conf"
        else
            skip "voxtype-vulkan not present — staying on the CPU build"
        fi
        # Applies to every build, so outside that check. The file says why.
        deploy_file "$SCRIPT_DIR/user-systemd/voxtype.service.d/no-gpu-probe.conf" \
                    "$HOME/.config/systemd/user/voxtype.service.d/no-gpu-probe.conf"
        # Also every build: a cancelled on-demand load otherwise stays
        # resident (~700 MB on Parakeet). The file has the measurements.
        deploy_file "$SCRIPT_DIR/user-systemd/voxtype.service.d/malloc-trim.conf" \
                    "$HOME/.config/systemd/user/voxtype.service.d/malloc-trim.conf"
    else
        skip "voxtype not installed"
    fi

    # ── Spotify: native Wayland ────────────────────────────────────────
    # Without this Spotify runs on XWayland, which under a scaled monitor
    # renders a blurry cursor over its window only. It also changes Spotify's
    # class to lowercase "spotify", which is what the dock and window rule
    # already expect.
    deploy_file "$SCRIPT_DIR/templates/spotify-flags.conf" "$HOME/.config/spotify-flags.conf" || true

    # ── Neovim: do LazyVim's first launch now, and wait for it ─────────
    # The 2026-11-08 VM run's first `nvim` printed "Failed to install
    # `tree-sitter-cli` with `mason.nvim`": the first launch starts Mason's tools and
    # every treesitter parser downloading in the background, and quitting before they
    # land aborts them. A person closing nvim early on a new machine hits the same.
    # restore clones the plugins at lazy-lock.json's commits; nvim-firstrun.lua then
    # waits for Mason and the parsers and exits non-zero if any are missing. Measured
    # in an empty profile: ~70 s, 3 Mason tools, 24 parsers, then a clean launch.
    # Never fatal: nvim retries whatever is missing on its next launch. Capped,
    # because offline it waits on downloads that never come (124 after 300 s).
    if have nvim && [ -f "$HOME/.config/nvim/init.lua" ]; then
        info "Neovim: installing plugins, Mason tools and treesitter parsers (~1-2 min)"
        if run_sh "timeout 300 nvim --headless '+Lazy! restore' +qa >/dev/null 2>&1 && timeout 600 nvim --headless -c 'luafile $SCRIPT_DIR/lib/nvim-firstrun.lua' >/dev/null 2>&1"; then
            ok "Neovim ready: first launch has nothing left to download"
        else
            warn "Neovim's first-run downloads did not all finish; nvim retries them on its next launch"
        fi
    else
        skip "nvim or its config absent — first run left to nvim"
    fi

    # hyprshot's F11/Print binds write here; create it rather than let the first
    # screenshot of a fresh install fail.
    run mkdir -p "$HOME/Pictures/Screenshots"

    # ── default shell ──────────────────────────────────────────────────
    if have zsh && [ "$(getent passwd "$USER" | cut -d: -f7)" != "$(command -v zsh)" ]; then
        if ask_yn "Make zsh your login shell?" y; then
            run sudo chsh -s "$(command -v zsh)" "$USER"
            ok "login shell set to zsh"
        fi
    fi
}

# ═══════════════════════════════════════════════════════════════════════
# 6b · TOOLS  (installed outside pacman)
# ═══════════════════════════════════════════════════════════════════════
# try <label> <shell string> — one optional download. Their upstreams can be
# down on the day; none of them is worth abandoning the desktop for, so a
# failure is recorded with the package failures rather than raised.
try_tool() {
    local label="$1" cmd="$2"
    now "$label"
    if run_sh "set -o pipefail; $cmd"; then ok "$label"
    else warn "$label failed (carrying on)"; pkg_failed "$label"; fi
}

# The dock's pins, from the mirror's state/ (a path-scrubbed copy). Absolute
# icon and command paths are rewritten to this home, and a pin whose program is
# not on this machine is dropped, for the same reason as the launcher rows below:
# a dock button that does nothing. That was only Ahaan's own builds until the sets
# became optional; now it is also Zen, VSCodium and the rest of a declined set, so
# it asks PATH. A web app's program is chromium, which is always there, so an
# excluded one is matched by its launcher's Exec line. An existing pins file means a machine already set up, and it
# is left alone.
deploy_dock_pins() {
    local src="$DOTDIR/state/dock-pins.json" dst="$HOME/.local/state/hyprahaan/dock-pins.json"
    [ -f "$src" ] || return 0
    [ ! -e "$dst" ] || { skip "dock pins already set on this machine"; return 0; }
    mkdir -p "$(dirname "$dst")"
    python3 - "$src" "$dst" "$HOME" "$DOTDIR/webapps/applications" "$EXCL" <<'PY' || warn "dock pins not carried over"
import json, os, re, shlex, shutil, sys
src, dst, home, appdir, excluded = sys.argv[1:6]
gone = set()
for name in (n for n in excluded.split() if n.endswith(".desktop")):
    if not os.path.isfile(os.path.join(appdir, name)):
        continue
    for line in open(os.path.join(appdir, name)):
        if line.startswith("Exec="):
            gone.add(re.sub(r"\s+%[a-zA-Z]\s*$", "", line[5:].strip()))
            break
text = re.sub(r"/home/[A-Za-z0-9_.-]+/", home + "/", open(src).read())
d = json.loads(text)
def keep(p):
    if p["command"] in gone:
        return False
    # The same swap the launchers got when Brave was left out.
    if p["command"].startswith("brave --app=") and not shutil.which("brave"):
        p["command"] = "chromium" + p["command"][5:]
    return shutil.which(shlex.split(p["command"])[0]) is not None
d["pins"] = [p for p in d["pins"] if keep(p)]
json.dump(d, open(dst, "w"), indent=2)
PY
    ok "dock pins carried over"
}

phase_tools() {
    phase "Tools outside pacman"
    run mkdir -p "$HOME/.local/bin"

    # Claude Code: EVE's brain, and the CLI this desktop's agents panel reads.
    # Installed, never logged in: an account does not travel. eve phase below
    # says what is left to do.
    # A row of the Apps list since 2026-12-24: EVE runs on any of four, so none of them is
    # needed (Ahaan: "someone else may have agy for example").
    if is_excluded claude-code; then
        skip "claude left out at your request"
    elif [ -x "$HOME/.local/bin/claude" ] || have claude; then
        skip "claude already installed"
    else
        try_tool "claude-code" "curl -fsSL https://claude.ai/install.sh | bash"
    fi

    # flatpak and uv could be left out once, and an old answer still counts, so what
    # needs them has to say so rather than look like it worked.
    local fp
    if have flatpak; then
        run sudo flatpak remote-add --if-not-exists --system \
            flathub https://dl.flathub.org/repo/flathub.flatpakrepo || true
    fi
    while IFS= read -r fp; do
        if is_excluded "$fp"; then
            skip "$fp left out at your request"
        elif have flatpak; then
            try_tool "$fp" "sudo flatpak install -y --noninteractive --system flathub $fp"
        elif [ "$DRY_RUN" = 0 ]; then
            warn "$fp needs flatpak, which is not installed"
        fi
    done < <(manifest_names 70-flatpak)

    if is_excluded kaggle; then
        skip "kaggle left out at your request"
    elif have uv; then
        try_tool "kaggle" "uv tool install --quiet kaggle || uv tool list | grep -c '^kaggle' >/dev/null"
    elif [ "$DRY_RUN" = 0 ]; then
        warn "kaggle needs uv, which is not installed"
    fi

    # Used by rstudio's PDF output. Its installer links into ~/.local/bin.
    if is_excluded TinyTeX; then
        skip "TinyTeX left out at your request"
    elif [ -d "$HOME/.TinyTeX" ]; then
        skip "TinyTeX already installed"
    else
        try_tool "TinyTeX" "curl -fsSL https://yihui.org/tinytex/install-bin-unix.sh | sh >/dev/null"
    fi

    if is_excluded herdr; then
        skip "herdr left out at your request"
    elif [ -x "$HOME/.local/bin/herdr" ]; then
        skip "herdr already installed"
    else
        try_tool "herdr" "curl -fsSL https://herdr.dev/install.sh | sh"
    fi

    # Google's Antigravity CLI: what EVE runs when her agent is Gemini. In no Arch
    # package, and on no list until 2026-12-22. ChatGPT's (openai-codex)
    # and OpenCode (opencode) are in 40-apps.txt. Google's own
    # script, read that day: no sudo, sha512 checked, puts agy in ~/.local/bin.
    # Not signed in here: that is Settings, AI, Agent, Gemini.
    if is_excluded agy; then
        skip "agy left out at your request"
    elif [ -x "$HOME/.local/bin/agy" ] || have agy; then
        skip "agy already installed"
    else
        try_tool "agy" "curl -fsSL https://antigravity.google/cli/install.sh | bash"
    fi

    # Ahaan's own apps that publish releases (2026-12-25). Each repo's install.sh, read
    # that day: no sudo, checksum verified, puts the program in ~/.local/bin and writes
    # its launcher and icon. Before the sweep below, which would otherwise delete the
    # launchers the mirror carries for them. No --default: mimeapps.list already opens
    # PDF and HTML in docview and Markdown in allwrite, and with one left out the opener
    # falls through to the next app for that type. The libraries they need are in
    # 40-apps.txt.
    local own
    for own in docview easycalc allwrite; do
        if is_excluded "$own"; then
            skip "$own left out at your request"
        elif [ -x "$HOME/.local/bin/$own" ] || have "$own"; then
            skip "$own already installed"
        else
            try_tool "$own" "curl -fsSL https://raw.githubusercontent.com/ahaan-shah/$own/main/install.sh | sh"
        fi
    done

    # filefinder, his file manager (public since 2026-12-27). On no list to uncheck:
    # SUPER+E, folders in the launcher and every Open/Save dialog
    # (hyprland-portals.conf) are it, so without it they do nothing or fall back to
    # GTK. Unlike the three above it is a pacman package: its install.sh checks the
    # release's sha256 and runs `pacman -U`, which brings the dependencies.
    #
    # That script asks pacman's Y/n on /dev/tty when its stdin is the pipe, and the
    # engine runs inside a pty (lib/ui.sh), so it would wait there for an answer
    # nobody can see. setsid takes the terminal away and it uses --noconfirm. It is
    # root from outside because a sudo in there would have no terminal to find its
    # ticket by. Tried 2026-12-28 in a pty: -U --needed without setsid, --noconfirm
    # with. No --default or --picker: mimeapps.list and the portal file say both.
    if have filefinder; then
        skip "filefinder already installed"
    else
        sudo_refresh
        try_tool "filefinder" "curl -fsSL https://raw.githubusercontent.com/ahaan-shah/filefinder/main/install.sh | sudo setsid -w sh"
    fi

    # Launcher entries that travelled without their program. wwrite, magpie,
    # opentern, spotsie and herdr-app are built from Ahaan's own repos and are
    # in no package and no mirror, so here each would be a launcher row that
    # does nothing when clicked. Removed from THIS machine's list, never from
    # the mirror, and only when its target really is absent, so a re-run on a
    # machine that has them changes nothing. Named at the end of the run.
    #
    # Leaving a package out does the same thing to launchers that name a program on PATH:
    # Viewfinder needs steam and youtube needs brave. Those are removed only if the
    # mirror shipped them, because anything else in that directory is this machine's
    # own, and a launcher for a program uninstalled last year is not ours to delete.
    MISSING_APPS=()
    if [ "$DRY_RUN" = 0 ]; then
        local d x
        deploy_dock_pins
        for d in "$HOME"/.local/share/applications/*.desktop; do
            [ -f "$d" ] || continue
            x="$(sed -n 's/^Exec=//p' "$d" | head -1 | awk '{print $1}' | tr -d '"')"
            case "$x" in
                "$HOME"/*) [ -x "$x" ] && continue ;;
                *) { [ -f "$DOTDIR/webapps/applications/$(basename "$d")" ] && ! have "$x"; } || continue ;;
            esac
            MISSING_APPS+=("$(basename "$d" .desktop)")
            rm -f "$d"
        done
        [ "${#MISSING_APPS[@]}" -eq 0 ] || warn "not installable from here: ${MISSING_APPS[*]}"
        have update-desktop-database && update-desktop-database "$HOME/.local/share/applications" 2>/dev/null || true
    fi
}

# ═══════════════════════════════════════════════════════════════════════
# 6c · EVE  (the assistant: ~/.config/jarvis behind shell/Jarvis*)
# ═══════════════════════════════════════════════════════════════════════
# Everything except the login. chat.py runs the CLI of whichever AI she is on, and that
# reads whoever is logged in from its own files, so nothing here holds an account and
# signing in once is the only thing left afterwards.
eve_ais() {     # the ones that are here, in the order she would rather have them
    local a
    for a in claude codex agy opencode; do
        if [ -x "$HOME/.local/bin/$a" ] || have "$a"; then printf '%s\n' "$a"; fi
    done
}

phase_eve() {
    phase "EVE"
    deploy_dir "$DOTDIR/jarvis" "$HOME/.config/jarvis" \
               --exclude 'HANDOFF.md' --exclude '__pycache__/' || { warn "jarvis/ is not in this checkout — EVE's pill will have nothing behind it"; return 0; }
    run chmod +x "$HOME/.config/jarvis/chat.py"
    # Claude's cwd, and the one place EVE may read and write without asking.
    run mkdir -p "$HOME/EVE"
    if [ "$DRY_RUN" = 0 ] && ! ( cd "$HOME/.config/jarvis" && python3 policy.py selftest ) >/dev/null 2>&1; then
        warn "EVE's secret policy failed its selftest — run: python3 ~/.config/jarvis/policy.py selftest"
    fi
    if [ "$DRY_RUN" = 0 ] && ! ( cd "$HOME/.config/jarvis" && python3 privacy.py selftest ) >/dev/null 2>&1; then
        warn "EVE's privacy rules failed their selftest — run: python3 ~/.config/jarvis/privacy.py selftest"
    fi
    # Who answers is the shell's to settle: the one picked in Settings, or the first that is
    # here when that one is not (JarvisState.provider).
    if [ -z "$(eve_ais)" ]; then skip "no AI was picked, so EVE stays off until one is installed"
    else ok "EVE in place (claude: run it once and log in; the others sign in from Settings, AI, Agent)"; fi
}

# ═══════════════════════════════════════════════════════════════════════
# 7 · USER SYSTEMD
# ═══════════════════════════════════════════════════════════════════════
phase_usersystemd() {
    phase "User systemd units"
    local ud="$HOME/.config/systemd/user"
    run mkdir -p "$ud"

    deploy_file "$SCRIPT_DIR/user-systemd/hyprland-session.target" "$ud/hyprland-session.target"
    # Not enabled: hyprland.lua restarts it at each login (the unit says why).
    deploy_file "$SCRIPT_DIR/user-systemd/hyprahaan-polkit-agent.service" "$ud/hyprahaan-polkit-agent.service"

    if have voxtype; then
        run systemctl --user daemon-reload
        # Bound to graphical-session so it starts with Hyprland and stops with it.
        run systemctl --user enable voxtype.service
        ok "voxtype.service enabled"
    fi
    run systemctl --user daemon-reload
}

# ═══════════════════════════════════════════════════════════════════════
# 8 · SYSTEM  (root: /etc files, groups, system services)
# ═══════════════════════════════════════════════════════════════════════
enable_unit() {
    local u="$1"
    systemctl is-enabled "$u" >/dev/null 2>&1 && { skip "$u already enabled"; return 0; }
    run sudo systemctl enable "$u"
    ok "$u enabled"
}

phase_system() {
    phase "System configuration"
    if [ "$NO_ROOT" = 1 ]; then skip "--no-root given, whole phase skipped"; return 0; fi

    info "this phase writes files under /etc and enables system services"
    ask_yn "Continue with the root-level changes?" y || { warn "system phase skipped"; return 0; }

    sudo_prime

    # ── udev ───────────────────────────────────────────────────────────
    # The mic-mute LED is the kernel's again (stock polarity: lit = muted).
    # Until 2026-11-07 a 99-micmute-led.rules detached it from its
    # audio-micmute trigger so scripts/micmute-led.sh could light it for a live
    # mic instead. Deleting the rule does not undo that on a machine that had
    # it: the trigger stays "none" until something writes it back, which a
    # reboot or this does.
    if [ -e /etc/udev/rules.d/99-micmute-led.rules ]; then
        run sudo rm -f /etc/udev/rules.d/99-micmute-led.rules
        ok "retired 99-micmute-led.rules"
    fi
    if [ -n "${HW_MICMUTE_LED:-}" ] && [ -e "/sys/class/leds/$HW_MICMUTE_LED/trigger" ]; then
        run_sh "echo audio-micmute | sudo tee '/sys/class/leds/$HW_MICMUTE_LED/trigger' >/dev/null"
    fi
    run sudo udevadm control --reload-rules
    run sudo udevadm trigger --subsystem-match=power_supply --subsystem-match=leds

    # ── group membership ───────────────────────────────────────────────
    # video/input cover the backlight and libinput. `power` used to be here
    # too — it was what made the battery charge cap writable without sudo, and
    # it went when the cap did (2026-09-14); nothing else in this desktop needs
    # it. NOTE: group changes do NOT apply to an already-running session — this
    # needs a real logout, or a reboot.
    local g added=0
    for g in video input; do
        if getent group "$g" >/dev/null 2>&1 && ! id -nG "$USER" | tr ' ' '\n' | grep -qx "$g"; then
            run sudo usermod -aG "$g" "$USER"; added=1
            ok "added $USER to group $g"
        fi
    done
    [ "$added" = 1 ] && warn "group changes need a full logout (or reboot) to take effect"

    # ── keyd ───────────────────────────────────────────────────────────
    if have keyd; then
        sudo_file "$SCRIPT_DIR/system/keyd/default.conf" /etc/keyd/default.conf
        enable_unit keyd.service
    fi

    # ── zram + sysctl ──────────────────────────────────────────────────
    if pacman -Qq zram-generator >/dev/null 2>&1; then
        sudo_file "$SCRIPT_DIR/system/systemd/zram-generator.conf" /etc/systemd/zram-generator.conf
        sudo_file "$SCRIPT_DIR/system/sysctl.d/99-zram-swappiness.conf" /etc/sysctl.d/99-zram-swappiness.conf
    fi
    sudo_file "$SCRIPT_DIR/system/sysctl.d/20-quiet-printk.conf" /etc/sysctl.d/20-quiet-printk.conf
    run sudo sysctl --system >/dev/null

    # ── polkit ─────────────────────────────────────────────────────────
    # Lets the settings menu enrol and delete fingerprints without polkit
    # raising a password dialog of its own on top of finder's. Only where
    # there is actually a reader — on a machine with none the rule would be
    # loosening an action nothing can invoke. The file itself carries the
    # full reasoning and the trade it makes.
    if [ -n "${HW_FPRINT:-}" ]; then
        sudo_file "$SCRIPT_DIR/system/polkit-1/rules.d/49-fprintd-enroll.rules" \
                  /etc/polkit-1/rules.d/49-fprintd-enroll.rules
    else
        skip "no fingerprint reader — fprintd polkit rule not installed"
    fi

    # ── sudo takes a finger ────────────────────────────────────────────
    # One terminal prompt for either (2026-12-26). Only /etc/pam.d/sudo, never
    # system-auth, which every login goes through. The module lands before the
    # line that names it, and "-" makes PAM skip the line if it is ever gone.
    # Installed even when "Fingerprint login" was turned down: the module is
    # silent until a finger is enrolled, so sudo looks stock until they scan one
    # in Settings, which could not add this line itself without root.
    if [ -n "${HW_FPRINT:-}" ] && have cc; then
        local fsrc="$SCRIPT_DIR/system/pam/pam_finger_or_password.c" ftmp
        ftmp="$(mktemp -d)"
        if run cc -shared -fPIC -O2 -Wall -o "$ftmp/m.so" "$fsrc" -lpam \
           && run sudo install -D -m 755 "$ftmp/m.so" /usr/lib/security/pam_finger_or_password.so; then
            if [ "$(grep -c pam_finger_or_password /etc/pam.d/sudo)" = 0 ]; then
                run sudo cp -a /etc/pam.d/sudo "/etc/pam.d/sudo.bak-$BACKUP_STAMP"
                run sudo sed -i '0,/^auth/s//-auth\t\t[success=done abort=die default=ignore]\tpam_finger_or_password.so\nauth/' /etc/pam.d/sudo
            fi
            ok "sudo will take a fingerprint too, once one is scanned"
        else
            warn "could not build the sudo fingerprint module — sudo stays password only"
        fi
        rm -rf "$ftmp"
    fi

    # polkit 127+ reaches its helper through this socket. It is `static` and comes
    # up with the next boot, so on a machine where polkit was installed minutes
    # ago it is down: password prompts cannot be answered until the reboot, and
    # verify fails correctly but alarmingly. Seen on one of two clean runs.
    run sudo systemctl start polkit-agent-helper.socket 2>/dev/null || true

    # ── browser theme policy ───────────────────────────────────────────
    # palette.sh retints Chromium and Brave by having BrowserThemeColor written
    # into a managed policy under /etc. The file stays root's; the one thing a
    # user process may do is call this helper, without a password, with a
    # colour (omarchy's arrangement — the helper's header has the why). The
    # sudoers file is checked with visudo BEFORE it goes in: a broken file in
    # sudoers.d takes every sudo on the machine down with it. A policy dir is
    # created only for a browser that is installed, because the helper writes
    # only to dirs that exist and a dir is a managed-policy root for whatever
    # reads it. Edge is left out on purpose.
    local browsers_policy=() bdir
    have chromium && browsers_policy+=(/etc/chromium/policies/managed)
    have brave    && browsers_policy+=(/etc/brave/policies/managed)
    if [ ${#browsers_policy[@]} -eq 0 ]; then
        skip "no chromium or brave — browser theme policy not installed"
    elif ! visudo -cf "$SCRIPT_DIR/system/sudoers.d/hyprahaan-browser-policy" >/dev/null; then
        err "sudoers.d/hyprahaan-browser-policy does not parse — browser theme policy not installed"
    else
        sudo_file "$SCRIPT_DIR/system/bin/hyprahaan-browser-policy" \
                  /usr/local/bin/hyprahaan-browser-policy 755
        sudo_file "$SCRIPT_DIR/system/sudoers.d/hyprahaan-browser-policy" \
                  /etc/sudoers.d/hyprahaan-browser-policy 440
        for bdir in "${browsers_policy[@]}"; do
            [ -d "$bdir" ] && continue
            run sudo install -d -m 755 "$bdir"
            ok "$bdir (filled by palette.sh on the next palette apply)"
        done
    fi

    # No new USB while the screen is locked. The same visudo gate as above: a broken
    # file in sudoers.d takes every sudo on the machine down with it. Without this,
    # the lock screen still locks, and USB simply stays open.
    if ! visudo -cf "$SCRIPT_DIR/system/sudoers.d/hyprahaan-usb-lock" >/dev/null; then
        err "sudoers.d/hyprahaan-usb-lock does not parse — USB lock not installed"
    else
        sudo_file "$SCRIPT_DIR/system/bin/hyprahaan-usb-lock" \
                  /usr/local/bin/hyprahaan-usb-lock 755
        sudo_file "$SCRIPT_DIR/system/sudoers.d/hyprahaan-usb-lock" \
                  /etc/sudoers.d/hyprahaan-usb-lock 440
    fi

    # ── everyday services ──────────────────────────────────────────────
    # (wifi, bluetooth and the firewall are handled by the `network` phase.)
    have upower           && enable_unit upower.service
    have powerprofilesctl && enable_unit power-profiles-daemon.service
    enable_unit systemd-timesyncd.service
    enable_unit fstrim.timer
    pacman -Qq cups >/dev/null 2>&1 && enable_unit cups.service

    # ── flatpak ────────────────────────────────────────────────────────
    # Installing the package leaves it with NO remotes, so `flatpak install`
    # finds nothing at all. Add Flathub system-wide, matching this setup.
    # hyprland.lua already puts both flatpak export dirs on XDG_DATA_DIRS, so
    # installed apps show up in launchers once a remote exists.
    if have flatpak; then
        if flatpak remotes --system 2>/dev/null | grep -q '^flathub'; then
            skip "flathub remote already configured"
        else
            run sudo flatpak remote-add --if-not-exists --system \
                flathub https://dl.flathub.org/repo/flathub.flatpakrepo
            ok "flathub remote added"
        fi
    fi

    # ── fingerprint retry budget ───────────────────────────────────────
    # A fingerprint reader burns faillock attempts fast; the stock deny=3 locks
    # the account after three bad swipes. Edited key-by-key rather than by
    # replacing the file, which is package-owned.
    if [ -f /etc/security/faillock.conf ] && have fprintd; then
        if ask_yn "Loosen faillock for fingerprint retries (deny 20 / unlock 120s)?" y; then
            run sudo sed -i -E \
                -e 's|^#?\s*deny\s*=.*|deny = 20|' \
                -e 's|^#?\s*fail_interval\s*=.*|fail_interval = 600|' \
                -e 's|^#?\s*unlock_time\s*=.*|unlock_time = 120|' \
                /etc/security/faillock.conf
            ok "faillock.conf updated"
        fi
    fi

    # ── display manager ────────────────────────────────────────────────
    # Done last and gated: enabling a greeter before the session it launches
    # exists is how you end up staring at a login you cannot get past.
    if have hyprland && have tuigreet; then
        local other
        other="$(systemctl list-unit-files --state=enabled --no-legend 2>/dev/null \
                 | awk '{print $1}' | grep -E '^(gdm|sddm|lightdm|lxdm|ly)\.service$' || true)"
        if [ -n "$other" ]; then
            warn "another display manager is enabled: $other"
            warn "enable greetd only after disabling it, or you will get a conflict"
        elif ask_yn "Enable greetd (graphical login) on next boot?" y; then
            sudo_file "$SCRIPT_DIR/system/greetd/config.toml" /etc/greetd/config.toml
            # Unlocks gnome-keyring with the login password. Gated on the
            # module existing: a PAM line naming a missing .so is skipped as
            # `optional`, but logs an error on every login.
            if [ -f /usr/lib/security/pam_gnome_keyring.so ]; then
                sudo_file "$SCRIPT_DIR/system/greetd/pam" /etc/pam.d/greetd
            else
                skip "gnome-keyring missing — /etc/pam.d/greetd left stock"
            fi
            enable_unit greetd.service
            info "at the greeter, log in and start the session with: Hyprland"
        fi
    else
        skip "hyprland or tuigreet missing — greetd not enabled"
    fi
}

# ═══════════════════════════════════════════════════════════════════════
# 9 · NETWORK — wifi, bluetooth, firewall
# ═══════════════════════════════════════════════════════════════════════
# archinstall's network choices include "copy ISO config" and "iwd", either of
# which leaves another manager owning the link, and this desktop's wifi panel
# only talks to NetworkManager. Two managers on one interface fight, so the
# others are stopped. resolved's stub goes with them: NM will not touch an
# /etc/resolv.conf that is a symlink into systemd, so left in place it points
# name lookups at a stopped daemon and every later phase loses DNS. Known wifi
# networks are carried over first, or the machine would come back up offline.
network_take_over() {
    [ "$DRY_RUN" = 1 ] && { info "DRY would stop systemd-networkd/resolved/standalone iwd if enabled"; return 0; }
    import_iwd_networks
    local u
    for u in systemd-networkd.service systemd-networkd.socket systemd-resolved.service; do
        if [ "$(systemctl is-enabled "$u" 2>/dev/null || true)" = enabled ]; then
            warn "$u is enabled — NetworkManager owns the network on this desktop, disabling it"
            run sudo systemctl disable --now "$u" || true
        fi
    done
    if [ -L /etc/resolv.conf ]; then
        case "$(readlink -f /etc/resolv.conf)" in
            /run/systemd/resolve/*) run sudo rm -f /etc/resolv.conf ;;
        esac
    fi
    # iwd stays installed (NM drives it) but must not run as its own manager of
    # record. NM starts it over D-Bus on demand, which is how this machine runs.
    if [ "$(systemctl is-enabled iwd.service 2>/dev/null || true)" = enabled ]; then
        run sudo systemctl disable iwd.service || true
    fi
}

# Every /var/lib/iwd/*.psk becomes a NetworkManager profile. iwd names the file
# after the SSID, or "=<hex>" when the SSID has characters a filename cannot.
import_iwd_networks() {
    local list f base ssid psk
    list="$(sudo find /var/lib/iwd -maxdepth 1 -name '*.psk' 2>/dev/null || true)"
    [ -n "$list" ] || return 0
    while IFS= read -r f; do
        base="$(basename "$f" .psk)"
        case "$base" in
            =*) ssid="$(printf '%s' "${base#=}" | sed 's/../\\x&/g' | xargs -0 printf '%b')" ;;
            *)  ssid="$base" ;;
        esac
        psk="$(sudo sed -n 's/^PreSharedKey=//p; s/^Passphrase=//p' "$f" | tail -1)"
        [ -n "$psk" ] || continue
        [ ! -e "/etc/NetworkManager/system-connections/$base.nmconnection" ] || continue
        printf '[connection]\nid=%s\ntype=wifi\n\n[wifi]\nssid=%s\n\n[wifi-security]\nkey-mgmt=wpa-psk\npsk=%s\n\n[ipv4]\nmethod=auto\n\n[ipv6]\nmethod=auto\n' \
               "$ssid" "$ssid" "$psk" \
            | sudo install -D -m 600 /dev/stdin "/etc/NetworkManager/system-connections/$base.nmconnection"
        ok "wifi network carried over from iwd: $ssid"
    done <<<"$list"
}

# Later phases still fetch things, so give NM a moment to bring the link back.
network_wait() {
    [ "$DRY_RUN" = 1 ] && return 0
    have nm-online || return 0
    nm-online -q -t 30 || warn "NetworkManager has no connection yet — later downloads may fail"
}

phase_network() {
    phase "Wifi, Bluetooth and firewall"
    if [ "$NO_ROOT" = 1 ]; then skip "--no-root given"; return 0; fi
    sudo_prime

    # ── wifi ───────────────────────────────────────────────────────────
    # NetworkManager owns the saved profiles; iwd is only the driver underneath.
    # That pairing is what the taskbar's wifi panel assumes — it talks to nmcli,
    # so NM has to be the thing that stores credentials. Talking to iwd directly
    # would create connections NM cannot see.
    if have nmcli; then
        pacman -Qq iwd >/dev/null 2>&1 && \
            sudo_file "$SCRIPT_DIR/system/NetworkManager/wifi_backend.conf" \
                      /etc/NetworkManager/conf.d/wifi_backend.conf
        network_take_over
        enable_unit NetworkManager.service
        run sudo systemctl start NetworkManager.service
        network_wait
        # A fresh install can come up with the radio soft-blocked.
        if have rfkill; then
            run sudo rfkill unblock wifi
            run sudo rfkill unblock bluetooth
        fi
        ok "wifi ready — connect from the taskbar panel, or: nmcli device wifi list"
    else
        skip "NetworkManager not installed"
    fi

    # ── bluetooth ──────────────────────────────────────────────────────
    # No config file needed: BlueZ already defaults to AutoEnable=true (it is
    # present but commented in the shipped main.conf), so enabling the unit is
    # enough to have the adapter powered at boot. Editing a package-owned file
    # to restate its own default would only create .pacnew noise later.
    if have bluetoothctl; then
        enable_unit bluetooth.service
        run sudo systemctl start bluetooth.service
        ok "bluetooth ready"
    else
        skip "bluez-utils not installed"
    fi

    # ── firewall ───────────────────────────────────────────────────────
    if ! have firewall-cmd; then
        skip "firewalld not installed"
        return 0
    fi
    # The service definition has to exist before the zone can reference it.
    sudo_file "$SCRIPT_DIR/system/firewalld/services/localsend.xml" \
              /etc/firewalld/services/localsend.xml
    enable_unit firewalld.service
    run sudo systemctl start firewalld.service

    if [ "$DRY_RUN" = 1 ]; then
        printf '  %sDRY%s firewall-cmd --permanent --zone=public --add-service ssh/dhcpv6-client/localsend, then --reload\n' "$C_DIM" "$C_RST"
        return 0
    fi

    # Wait for the daemon to answer before configuring it — `systemctl start`
    # returns before firewalld has finished coming up, and firewall-cmd against a
    # not-yet-ready daemon fails in a way that looks like a real error.
    local i
    for i in $(seq 1 30); do
        sudo firewall-cmd --state >/dev/null 2>&1 && break
        command sleep 0.2
    done

    # Reload so the new service definition is visible, then add it to the zone.
    # Stock `public` already carries ssh and dhcpv6-client; localsend is the only
    # difference on this setup. --permanent writes the zone file, so the change
    # survives a reboot; the final --reload applies it to the running firewall.
    sudo firewall-cmd --reload >/dev/null 2>&1 || true
    local svc added=0
    for svc in ssh dhcpv6-client localsend; do
        if sudo firewall-cmd --permanent --zone=public --query-service="$svc" >/dev/null 2>&1; then
            skip "public zone already allows $svc"
        else
            run sudo firewall-cmd --permanent --zone=public --add-service="$svc"
            added=1
        fi
    done
    [ "$added" = 1 ] && run sudo firewall-cmd --reload

    info "public zone now allows: $(sudo firewall-cmd --zone=public --list-services 2>/dev/null)"
    ok "firewall configured (LocalSend: TCP+UDP 53317)"
}

# ═══════════════════════════════════════════════════════════════════════
# 10 · VIRTUALISATION — QEMU/KVM via libvirt
# ═══════════════════════════════════════════════════════════════════════
# Goal: after this phase, opening virt-manager and pointing it at a downloaded
# ISO just works — no group juggling, no "network 'default' is not active", no
# permission errors on the disk image.
#
# Four things are needed and none of them are defaults:
#   1. qemu.conf's user/group, or the qemu process cannot read files it owns
#   2. membership of the `libvirt` group, or every virsh call asks for a password
#   3. the modular virt*d sockets enabled (this is the modern split daemon;
#      the monolithic libvirtd is deliberately left alone)
#   4. the default NAT network marked autostart, or guests have no network
#      after the next reboot
phase_virt() {
    phase "Virtual machines"
    if [ "$NO_ROOT" = 1 ]; then skip "--no-root given"; return 0; fi

    if [ "${HW_KVM:-0}" != 1 ]; then
        skip "no hardware virtualisation on this CPU — nothing to configure"
        return 0
    fi
    if ! have virsh; then
        skip "libvirt not installed — run the packages phase first"
        return 0
    fi

    sudo_prime

    # ── 1 · qemu runs as the qemu user ─────────────────────────────────
    # qemu.conf is package-owned and ~45k of commented defaults, so it is
    # edited key-by-key rather than replaced: shipping a whole copy would
    # generate .pacnew noise on every libvirt update.
    local qc=/etc/libvirt/qemu.conf
    if [ -f "$qc" ]; then
        if [ "$(sudo -n grep -cE '^\s*(user|group)\s*=\s*"qemu"' "$qc" 2>/dev/null || true)" = 2 ]; then
            skip "qemu.conf user/group already set"
        else
            run sudo cp -a "$qc" "$qc.bak-$BACKUP_STAMP"
            # Remove any live key, then append one of each. Never rewrite the
            # commented lines: the stock file has several `#user = ...` examples,
            # and matching them left four live user lines. libvirt takes the
            # last, so it worked, but verify's count of 2 failed (2026-11-05).
            run sudo sed -i -E '/^\s*(user|group)\s*=/d' "$qc"
            run_sh "printf 'user = \"qemu\"\ngroup = \"qemu\"\n' | sudo tee -a $qc >/dev/null"
            ok "qemu.conf: user/group = qemu"
        fi
    fi

    # ── 2 · group membership ───────────────────────────────────────────
    # Same caveat as the `power` group in the system phase: this does NOT
    # reach an already-running session.
    # Only `libvirt`. NOT `kvm`: systemd's own 50-udev-default.rules gives
    # /dev/kvm mode 0666, so kvm membership buys nothing, and adding a group
    # the working reference machine does not have is a silent divergence.
    if getent group libvirt >/dev/null 2>&1 && ! id -nG "$USER" | tr ' ' '\n' | grep -qx libvirt; then
        run sudo usermod -aG libvirt "$USER"
        ok "added $USER to group libvirt"
        warn "log out and back in before virt-manager connects without a password prompt"
    else
        skip "$USER already in the libvirt group"
    fi

    # ── 3 · the modular libvirt daemons ────────────────────────────────
    # Sockets, not services: they are socket-activated, so nothing runs until
    # virt-manager actually connects.
    local u
    for u in virtqemud.socket virtnetworkd.socket virtstoraged.socket \
             virtnodedevd.socket virtsecretd.socket virtlogd.socket; do
        enable_unit "$u"
    done
    # All of them, not just the two the network step below uses. Enabling does
    # not start, and until the next boot `virsh pool-*` fails with "Failed to
    # connect socket to '/var/run/libvirt/virtstoraged-sock'". Measured
    # 2026-11-05, on the first run that ever got here without a reboot.
    run sudo systemctl start virtqemud.socket virtnetworkd.socket virtstoraged.socket \
        virtnodedevd.socket virtsecretd.socket virtlogd.socket

    # ── 4 · the default NAT network ────────────────────────────────────
    # Defined by the package but neither started nor autostarted, which is why
    # a fresh VM reports "Network not active". `virsh net-info` is the honest
    # check; both flags are set independently because either can be off.
    if [ "$DRY_RUN" = 1 ]; then
        info "DRY would mark libvirt's default network autostart and start it"
    elif sudo virsh net-info default >/dev/null 2>&1; then
        if [ "$(sudo virsh net-info default 2>/dev/null | awk '/^Autostart/{print $2}')" != "yes" ]; then
            run sudo virsh net-autostart default
            ok "default network set to autostart"
        else
            skip "default network already autostart"
        fi
        if [ "$(sudo virsh net-info default 2>/dev/null | awk '/^Active/{print $2}')" != "yes" ]; then
            run sudo virsh net-start default
            ok "default network started"
        else
            skip "default network already active"
        fi
    else
        warn "libvirt has no 'default' network defined — create one in virt-manager"
    fi

    # The default storage pool holds the disk images. Package-provided, but
    # start it so the New VM wizard has somewhere to put a qcow2.
    if [ "$DRY_RUN" != 1 ] && sudo virsh pool-info default >/dev/null 2>&1; then
        sudo virsh pool-autostart default >/dev/null 2>&1 || true
        sudo virsh pool-start default >/dev/null 2>&1 || true
        ok "default storage pool active ($(sudo virsh pool-dumpxml default 2>/dev/null | sed -n 's|.*<path>\(.*\)</path>.*|\1|p'))"
    fi

    # ── 5 · ISO library, and qemu's route to it ────────────────────────
    # A second pool so ISOs are not mixed in with the disk images, and so the
    # New VM wizard opens somewhere useful. $HOME, never a literal path: this
    # tree is mirrored to a public repo.
    local isodir="$HOME/iso files"
    run mkdir -p "$isodir"
    if [ "$DRY_RUN" = 1 ]; then
        info "DRY would define+autostart the iso_files pool at $isodir"
    elif have virsh; then
        if sudo virsh pool-info iso_files >/dev/null 2>&1; then
            skip "iso_files pool already defined"
        else
            run sudo virsh pool-define-as iso_files dir - - - - "$isodir"
            sudo virsh pool-build iso_files >/dev/null 2>&1 || true
            run sudo virsh pool-autostart iso_files
            sudo virsh pool-start iso_files >/dev/null 2>&1 || true
            ok "iso_files pool -> $isodir"
        fi
    fi

    # qemu.conf above makes guests run as the `qemu` user, and $HOME is 0710 on
    # this install — so qemu cannot traverse into it and every ISO kept in the
    # home tree fails to open with a bare permission error that names the file,
    # not the directory above it. One execute bit, no read: qemu can walk
    # through $HOME but still cannot list it.
    if getent passwd qemu >/dev/null 2>&1 && have setfacl; then
        # `getfacl | grep -q` under pipefail is the trap this repo has hit four
        # times; count into a variable instead.
        local qacl
        qacl=$(getfacl -p "$HOME" 2>/dev/null | grep -c '^user:qemu:' || true)
        if [ "$qacl" -gt 0 ]; then
            skip "qemu already has traverse on $HOME"
        else
            run setfacl -m u:qemu:--x "$HOME"
            ok "qemu granted traverse (--x, no read) on $HOME"
        fi
    fi

    # ── 6 · osinfo entries upstream does not carry ─────────────────────
    # virt-manager REFUSES to leave step 2 of the wizard when libosinfo cannot
    # name the media — "You must select an OS" — which reads like the VM failed
    # to build. It did not; the OS choice only seeds default device models.
    # Upstream detects Debian, NixOS, Ubuntu, Fedora, openSUSE and Windows
    # 10/11 unaided but has no entry at all for Mint or Omarchy. This is a
    # DIRECTORY, not a list in this script: adding a distro is adding a file.
    # libosinfo's user path is $XDG_CONFIG_HOME/osinfo, which pacman never
    # touches, so these survive an osinfo-db update.
    deploy_dir "$SCRIPT_DIR/osinfo" "$HOME/.config/osinfo" || true

    # ── 7 · the VM helper scripts on PATH ──────────────────────────────
    # They are deployed with everything else into ~/.config/scripts, which is
    # not on PATH; ~/.local/bin is (set by .zshrc). Symlinks, not copies, so a
    # later configs phase updates them without touching this one.
    local vs
    if [ "$DRY_RUN" = 1 ]; then
        info "DRY would link vm-create and vm-tune into $HOME/.local/bin"
    else
        mkdir -p "$HOME/.local/bin"
        for vs in vm-create vm-tune; do
            if [ -x "$HOME/.config/scripts/$vs.sh" ]; then
                ln -sfn "$HOME/.config/scripts/$vs.sh" "$HOME/.local/bin/$vs"
                ok "$vs on PATH"
            else
                warn "$vs.sh not deployed — run the configs phase first"
            fi
        done
    fi

    ok "VMs ready — 'vm-create <name> <iso>', or virt-manager for the wizard"
}

# ═══════════════════════════════════════════════════════════════════════
# 11 · THEMING
# ═══════════════════════════════════════════════════════════════════════
phase_theming() {
    phase "Theming"

    # pywal templates must exist before `wal` runs, or it emits nothing for them.
    run mkdir -p "$HOME/.config/wal/templates"
    local t
    for t in "$SCRIPT_DIR"/templates/wal/*; do
        deploy_file "$t" "$HOME/.config/wal/templates/$(basename "$t")"
    done

    # Pick a wallpaper if there is one: a fresh machine has none since 2026-12-25
    # (the else below). Otherwise whatever the source machine had recorded, for a
    # mirror taken before that, else the first image in the wallpapers directory. The mirror's hyprpaper.conf is
    # still read as the second source — it is dormant since 2026-09-14 but a
    # mirror taken before that is the only record an older clone carries.
    local wp="" wanted
    # state/ is what backup_configs.sh carries of the source machine's choices.
    wanted="$(head -1 "$DOTDIR/state/wallpaper" 2>/dev/null || true)"
    [ -n "$wanted" ] ||
        wanted="$(sed -n 's/^\s*path\s*=\s*//p' "$DOTDIR/hypr/hyprpaper.conf" 2>/dev/null | head -1)"
    # What is recorded is the SOURCE machine's absolute path, so only the part
    # below the wallpapers directory can be trusted here — a different username
    # makes the prefix wrong. That used to be `basename`, which was right for as
    # long as every wallpaper sat flat in one directory. Since 2026-09-19 the
    # themed tree lives in there too, one level down as <theme>/<file>, and a
    # basename lookup misses every one of those: it would find no
    # "1-fjord.webp" at the top level and fall through to the first image
    # alphabetically, quietly installing the wrong wallpaper on a machine that
    # had recorded a perfectly valid one. Everything after the last
    # "wallpapers/" keeps the theme component when there is one and still
    # resolves a flat name to itself.
    local rel=""
    case "$wanted" in
        */wallpapers/*) rel="${wanted##*/wallpapers/}" ;;
        ?*)             rel="$(basename "$wanted")" ;;
    esac
    if [ -n "$rel" ] && [ -f "$HOME/Pictures/wallpapers/$rel" ]; then
        wp="$HOME/Pictures/wallpapers/$rel"
    else
        # Flat images first: with nothing recorded, prefer one of Ahaan's own
        # over the themed ones below them. A machine with no history should
        # come up on a picture he chose, not on whichever theme sorts first.
        #
        # THEN the themed tree, which is the half this was missing. Two
        # changes on 2026-09-19 combined into a fresh-machine bug: the themed
        # images moved into ~/Pictures/wallpapers/<theme>/, and Ahaan deleted
        # his own flat ones. A fresh install has no recorded wallpaper — that
        # state file lives in ~/.local/state and is deliberately not mirrored
        # — so it lands here, and here only looked at the top level, which
        # now holds exactly one file and it is `.source`. The machine came up
        # with no wallpaper and pywal unprimed, i.e. the whole colour scheme
        # at defaults. Found by dry-running this installer out of a
        # mirror-shaped tree on 2026-09-21, not by a report.
        #
        # The extension list is EXT_RE from scripts/wallpapers.sh, which is
        # the picker's own list and includes webp — the format most of the
        # themed set is in. The old list here was jpg/jpeg/png, so even a flat
        # webp would have been invisible to it.
        local wpfind="-regextype posix-extended -iregex .*\\.(png|jpe?g|webp|bmp|gif|tiff?)$"
        wp="$(find "$HOME/Pictures/wallpapers" -maxdepth 1 -type f \
              $wpfind 2>/dev/null | sort | head -1)"
        [ -n "$wp" ] || wp="$(find "$HOME/Pictures/wallpapers" -mindepth 2 -maxdepth 2 -type f \
              $wpfind 2>/dev/null | sort | head -1)"
    fi

    if [ -n "$wp" ]; then
        info "priming pywal from $(basename "$wp")"
        run_sh "wal -i '$wp' -n -q"
        ok "colour scheme generated"

        # hyprland.lua does require('colors-hyprland'), resolved relative to
        # ~/.config/hypr. pywal writes into ~/.cache/wal, so the two are joined
        # by a symlink — created here with the CURRENT $HOME, because the copy
        # carried in the dotfiles mirror is an absolute link to the original
        # machine's home and is dangling anywhere else.
        run ln -sfn "$HOME/.cache/wal/colors-hyprland.lua" "$HOME/.config/hypr/colors-hyprland.lua"
        ok "colors-hyprland.lua linked to the wal cache"

        # Which wallpaper is up is STATE, not config: one line naming the
        # image, in ~/.local/state/hyprahaan, read by shell/Wallpaper.qml
        # (which draws it) and lockscreen/LockSurface.qml (which draws it
        # behind the lock). This replaced a generated hyprpaper.conf on
        # 2026-09-14, and the monitor name went with it — Variants over
        # Quickshell.screens gives every output a surface, so there is no
        # name here to be wrong.
        if [ "$DRY_RUN" = 0 ]; then
            mkdir -p "$HOME/.local/state/hyprahaan"
            printf '%s\n' "$wp" >"$HOME/.local/state/hyprahaan/wallpaper"
        fi
        ok "wallpaper recorded: $(basename "$wp")"

        # `wal -i` above made colours from the picture, which is the "pywal"
        # palette. ui.conf names the one this desktop actually uses, and only
        # palette.sh knows how to apply a named one (every consumer it fans out
        # to, see its header). Asked for after the wallpaper is recorded, because
        # it reads that file. Not fatal: a palette problem leaves pywal's colours.
        local pal=""
        [ -x "$HOME/.config/scripts/palette.sh" ] && \
            pal="$(sed -n 's/^PALETTE="\(.*\)"/\1/p' "$HOME/.config/scripts/ui.conf" 2>/dev/null | head -1)"
        if [ -n "$pal" ] && [ "$pal" != pywal ]; then
            if run "$HOME/.config/scripts/palette.sh" apply "$pal" >/dev/null 2>&1; then
                ok "palette: $pal"
            else
                warn "palette $pal did not apply; staying on pywal colours"
            fi
        fi
    else
        # The normal case on a fresh machine since 2026-12-25, when the mirror
        # stopped carrying wallpapers. The desktop is black until they add one,
        # but its colours cannot wait for that: every surface reads ~/.cache/wal.
        # So prime it from a named palette. "pywal", which is what ui.conf ships,
        # has no picture to read, so tokyo-night stands in. `apply` does not write
        # ui.conf, so the first wallpaper they pick still recolours everything.
        local pal=""
        pal="$(sed -n 's/^PALETTE="\(.*\)"/\1/p' "$HOME/.config/scripts/ui.conf" 2>/dev/null | head -1)"
        case "$pal" in ""|pywal) pal=tokyo-night ;; esac
        # Same link as above, and before apply, which reloads Hyprland.
        run ln -sfn "$HOME/.cache/wal/colors-hyprland.lua" "$HOME/.config/hypr/colors-hyprland.lua"
        if run "$HOME/.config/scripts/palette.sh" apply "$pal"; then
            ok "colours: $pal, until you pick a wallpaper"
        else
            warn "palette $pal did not apply; theming left at defaults"
        fi
        info "no wallpapers yet: put images in ~/Pictures/wallpapers, then Settings, Theme, Wallpapers"
    fi

    # GTK / cursor. Purely cosmetic, and only if the themes actually installed.
    if have gsettings; then
        local gs="gsettings set org.gnome.desktop.interface"
        # The palette's cursor if it can be made, else the theme it is made from.
        if [ -d /usr/share/icons/Bibata-Modern-Classic ]; then
            local cur="Bibata-Modern-Classic"
            [ -x "$HOME/.config/scripts/palette.sh" ] && \
                run "$HOME/.config/scripts/palette.sh" cursor || true
            [ -f "$HOME/.local/share/icons/Hyprahaan-Cursor/index.theme" ] && cur="Hyprahaan-Cursor"
            run_sh "$gs cursor-theme '$cur'"
        fi
        run_sh "$gs cursor-size 24"
        [ -d /usr/share/icons/Papirus-Dark ] && run_sh "$gs icon-theme 'Papirus-Dark'"
        # The Arch package installs lowercase, suffixed directory names
        # (catppuccin-mocha-blue-standard+default). Only switch to it if it is
        # actually present; otherwise stay on Adwaita-dark, which is what this
        # setup actually runs.
        if [ -d '/usr/share/themes/catppuccin-mocha-blue-standard+default' ] && \
           [ "${USE_CATPPUCCIN:-0}" = 1 ]; then
            run_sh "$gs gtk-theme 'catppuccin-mocha-blue-standard+default'"
        else
            run_sh "$gs gtk-theme 'Adwaita-dark'"
        fi
        # Light or dark follows the palette (palette.sh owns color-scheme since
        # 2026-10-29). pywal was primed above with `wal -i`, not through
        # palette.sh, so ask it directly; prefer-dark only if it is missing.
        if [ -x "$HOME/.config/scripts/palette.sh" ]; then
            run "$HOME/.config/scripts/palette.sh" color-scheme
        else
            run_sh "$gs color-scheme 'prefer-dark'"
        fi
        ok "GTK/cursor settings applied"
    fi
}

# ═══════════════════════════════════════════════════════════════════════
# 12 · HYPRLAND PLUGINS
# ═══════════════════════════════════════════════════════════════════════
# 13 · HIBERNATION  (opt-in — this one edits the bootloader)
# ═══════════════════════════════════════════════════════════════════════
phase_hibernation() {
    phase "Hibernation"

    local sh="$HOME/.config/scripts/setup-hibernation.sh"
    [ -x "$sh" ] || { skip "setup-hibernation.sh not deployed"; return 0; }

    if [ "$NO_ROOT" = 1 ]; then skip "--no-root given"; return 0; fi
    if ! grep -qw disk /sys/power/state 2>/dev/null; then
        skip "this kernel cannot hibernate — nothing to do"
        return 0
    fi
    # NOTE: not `swapon | grep -q` — grep -q exits on first match, swapon dies of
    # SIGPIPE, and `set -o pipefail` turns that into a false negative. Capture
    # first, then test. (Same trap as the font check in the verify phase.)
    local nonzram
    nonzram=$(swapon --show=NAME --noheadings 2>/dev/null | grep -cv '^/dev/zram' || true)
    if [ "${nonzram:-0}" -gt 0 ] && grep -q 'resume=' /proc/cmdline 2>/dev/null; then
        ok "hibernation is already configured (real swap present, resume= on the running cmdline)"
        return 0
    fi

    info "Hibernation needs a real swap file (zram cannot hold the image — it"
    info "lives in the RAM being saved) and a resume= kernel parameter."
    info ""
    info "This is the ONLY part of the installer that edits your bootloader."
    info "Here is exactly what it would change on this machine:"
    printf '\n'
    if [ "$DRY_RUN" = 1 ]; then
        sudo -nE "$sh" --dry-run 2>/dev/null || run_sh "'$sh' --dry-run"
        return 0
    fi
    # With sudo: archinstall mounts /boot fmask=0077, so without root the script
    # cannot see any bootloader config and reports "no kernel command line to
    # edit", which then skips hibernation with no sign of why. Measured 2026-11-05.
    sudo -E "$sh" --dry-run || { warn "hibernation is not possible here — see the reason above"; return 0; }
    printf '\n'

    if ask_yn "Set up hibernation now? (edits fstab, mkinitcpio and the bootloader)" y; then
        if [ "$ASSUME_YES" = 1 ]; then
            run sudo -E "$sh" --yes
        else
            run sudo -E "$sh"
        fi
        ok "hibernation configured — it takes effect after a reboot"
    else
        skip "hibernation not configured. Run it later with:"
        skip "  sudo $sh"
    fi
}

# ═══════════════════════════════════════════════════════════════════════
# 13b · SNAPSHOTS — pre-update system snapshots, on btrfs only
# ═══════════════════════════════════════════════════════════════════════
# Sits beside hibernation because it is the other phase whose subject is the
# disk and the bootloader, and it follows the same shape: a standalone script
# owns every decision and every side effect, this phase only decides whether to
# offer it. scripts/setup-snapshots.sh --dry-run answers that — exit 0 means
# this machine can, exit 1 means it cannot and has printed why.
#
# IT WILL SKIP ON MOST MACHINES, and that is correct rather than a failure. The
# machine this repo was written on has an ext4 root, where filesystem snapshots
# do not exist at any price: snapper needs btrfs subvolumes, and a limine entry
# for a snapshot works by pointing at a subvolume. There is nothing to point at
# on ext4, so the phase says so and moves on.
#
# The btrfs half has been exercised only through install/tests/
# setup-snapshots-cases.sh, which fakes the layout and drives all nine branches
# of the decision tree. Nothing here has been watched producing a bootable
# snapshot, because that needs a btrfs root to watch it on — see the header of
# setup-snapshots.sh, which says the same thing where somebody editing it will
# see it.
phase_snapshots() {
    phase "System snapshots"

    local sh="$HOME/.config/scripts/setup-snapshots.sh"
    [ -x "$sh" ] || { skip "setup-snapshots.sh not deployed"; return 0; }

    if [ "$NO_ROOT" = 1 ]; then skip "--no-root given"; return 0; fi

    # The dry run is the gate. It prints the reason itself on refusal, so
    # nothing here has to guess at one or repeat it.
    # Captured, and only shown when it says yes: its refusal is written for
    # someone who asked for snapshots, and on the ext4 root archinstall gives by
    # default that was two red crosses in a run where nothing had gone wrong.
    local plan
    if ! plan="$("$sh" --dry-run 2>&1)"; then
        skip "snapshots need a btrfs root; not available here"
        return 0
    fi
    printf '%s\n' "$plan"

    if [ "$DRY_RUN" = 1 ]; then
        info "(--dry-run: the plan above is what a real run would do)"
        return 0
    fi

    if ! ask_yn "Set up pre-update snapshots? (installs snapper + snap-pac)" y; then
        skip "snapshots not configured. Run it later with:"
        skip "  sudo $sh"
        return 0
    fi

    # The AUR half is done HERE and not in the script, and the split is not
    # arbitrary: makepkg refuses to run as root, and that script runs as root.
    # This phase is already the unprivileged side with yay in scope, so the one
    # package that must be built as a user is built by the one caller that can.
    if ! pacman -Q limine-snapper-sync >/dev/null 2>&1; then
        if have yay || { bootstrap_yay && have yay; }; then
            aur_install limine-snapper-sync \
                || warn "limine-snapper-sync failed to build — snapshots will still"
        else
            warn "no yay, so limine-snapper-sync was not installed"
        fi
    fi

    if [ "$ASSUME_YES" = 1 ]; then
        run sudo -E "$sh" --yes
    else
        run sudo -E "$sh"
    fi

    # Deliberately not reported as "done". The one thing that matters about a
    # snapshot is whether you can boot into it, and that cannot be known until
    # the machine has been rebooted and the entry chosen. Saying "configured"
    # here would be the same false confidence this whole feature exists to
    # avoid.
    warn "not proven until you reboot and boot a snapshot from the limine menu."
    warn "Do that once, deliberately, before relying on it."
}

# ═══════════════════════════════════════════════════════════════════════
# 14 · FINGERPRINT — enrolment, if there is a reader
# ═══════════════════════════════════════════════════════════════════════
# Runs late on purpose: it is the one phase that needs the user to physically
# touch the sensor, several times per finger, so everything that can be done
# without them is already done.
#
# Note this enrols fingerprints only — it does NOT wire fprintd into PAM (sudo's
# own line is the system phase's, and touches /etc/pam.d/sudo alone).
# The lockscreen shells out to `fprintd-verify` directly (see
# lockscreen/LockContext.qml), so enrolment is all it needs, and editing
# /etc/pam.d/system-auth to add pam_fprintd is a well-known way to lock
# yourself out of your own machine.
FINGERS=(
    left-thumb  left-index-finger  left-middle-finger  left-ring-finger  left-little-finger
    right-thumb right-index-finger right-middle-finger right-ring-finger right-little-finger
)

phase_fingerprint() {
    phase "Fingerprint enrolment"

    if [ -z "${HW_FPRINT:-}" ]; then
        if have fprintd-enroll; then
            skip "fprintd is installed but no reader was detected — nothing to enrol"
        else
            skip "no fingerprint reader detected"
        fi
        return 0
    fi
    ok "reader: $HW_FPRINT"

    if [ "$DRY_RUN" = 1 ]; then
        info "DRY would offer to enrol fingerprints (interactive — needs the sensor)"
        return 0
    fi
    # A finger swipe cannot be automated, so an unattended run must not hang
    # here waiting for one.
    if [ "$ASSUME_YES" = 1 ]; then
        skip "--yes given: enrolment needs you at the sensor. Run later with:"
        info "    $SCRIPT_DIR/install.sh --only fingerprint"
        return 0
    fi

    # What is already enrolled, so the menu can say so rather than letting the
    # user silently overwrite a finger.
    local enrolled=""
    enrolled="$(fprintd-list "$USER" 2>/dev/null | sed -n 's/^ *- #[0-9]*: *//p' || true)"
    if [ -n "$enrolled" ]; then
        info "already enrolled: $(printf '%s' "$enrolled" | tr '\n' ' ')"
    fi

    ask_yn "Set up fingerprint login now?" y || { skip "fingerprint enrolment declined"; return 0; }

    while true; do
        # Rebuild the labels each pass so a finger just enrolled is marked.
        enrolled="$(fprintd-list "$USER" 2>/dev/null | sed -n 's/^ *- #[0-9]*: *//p' || true)"
        # Match against a delimited string rather than piping into `grep -q`:
        # grep exits on its first match, the producer dies of SIGPIPE, and
        # `set -o pipefail` then reports a false failure. This file has been
        # bitten by that four times.
        local elist=$'\n'"$enrolled"$'\n'
        local labels=() f mark
        for f in "${FINGERS[@]}"; do
            mark=""
            case "$elist" in
                *$'\n'"$f"$'\n'*) mark="   ${C_DIM}(enrolled — re-scanning replaces it)${C_RST}" ;;
            esac
            labels+=("${f//-/ }$mark")
        done

        local pick finger
        pick="$(ask_choice "Which finger?" 7 "${labels[@]}")"
        finger="${FINGERS[$((pick-1))]}"

        printf '\n  %sScanning %s.%s Lift and re-place the finger when prompted,\n' \
               "$C_B" "${finger//-/ }" "$C_RST"
        printf '  usually five to eight times, until it reports enroll-completed.\n\n'

        # fprintd-enroll drives the sensor and prints its own progress; it must
        # keep the terminal. A failed scan is not fatal — offer a retry.
        if fprintd-enroll -f "$finger" </dev/tty; then
            ok "$finger enrolled"
        else
            err "enrolment of $finger did not complete"
            ask_yn "Try that finger again?" y && continue
        fi

        ask_yn "Enrol another finger?" n || break
    done

    enrolled="$(fprintd-list "$USER" 2>/dev/null | sed -n 's/^ *- #[0-9]*: *//p' || true)"
    if [ -n "$enrolled" ]; then
        ok "enrolled fingers: $(printf '%s' "$enrolled" | tr '\n' ' ')"
        info "the lockscreen picks these up automatically — no PAM changes needed"
    fi
}

# ═══════════════════════════════════════════════════════════════════════
# 15 · VERIFY
# ═══════════════════════════════════════════════════════════════════════
V_PASS=0; V_FAIL=0
chk()  { V_PASS=$((V_PASS+1)); ok "$1"; ev checks "$V_PASS" "$V_FAIL"; }
bad()  { V_FAIL=$((V_FAIL+1)); err "$1"; ev checks "$V_PASS" "$V_FAIL"; ev bad "$1"; }
check() { if eval "$2" >/dev/null 2>&1; then chk "$1"; else bad "$1"; fi; }

phase_verify() {
    phase "Verify"
    if [ "$DRY_RUN" = 1 ]; then skip "nothing was installed (dry run)"; return 0; fi

    local a
    # ── the four Quickshell apps ───────────────────────────────────────
    for a in shell lockscreen; do
        check "$a/shell.qml deployed" "[ -f '$HOME/.config/$a/shell.qml' ]"
    done

    # ── the editors ────────────────────────────────────────────────────
    # Both are config-only: the packages are in the manifest, and what can go
    # wrong is the config not travelling. nvim's is a hard check because the
    # whole of LazyVim is that directory; ~/.vimrc is a warning because vim
    # runs fine without it — it simply cannot copy or paste, since Arch's vim
    # is built -clipboard and that file is the provider that fixes it.
    check "neovim config deployed" "[ -f '$HOME/.config/nvim/init.lua' ]"
    check "lazy-lock.json travelled with it" "[ -f '$HOME/.config/nvim/lazy-lock.json' ]"
    if [ -f "$HOME/.vimrc" ]; then
        chk "~/.vimrc deployed (vim clipboard provider)"
    else
        warn "no ~/.vimrc — plain vim will have no clipboard on Wayland"
    fi
    # The merged shell is only whole if its three former roots travelled with
    # it: shell.qml is four lines that instantiate these, so a partial deploy
    # would load cleanly and draw nothing.
    local part
    for part in Bar MacShell Launcher; do
        check "shell/$part.qml deployed" "[ -f '$HOME/.config/shell/$part.qml' ]"
    done

    # ── the compositor config actually parses ──────────────────────────
    # A config that crashes partway through silently loses every bind after the
    # crash point, so this is checked rather than assumed.
    if have lua5.4; then
        if lua5.4 "$SCRIPT_DIR/lib/luastub.lua" "$HOME/.config/hypr/hyprland.lua" >/dev/null 2>&1; then
            chk "hyprland.lua parses cleanly ($(lua5.4 "$SCRIPT_DIR/lib/luastub.lua" \
                 "$HOME/.config/hypr/hyprland.lua" 2>/dev/null | grep -o '[0-9]*$') binds)"
            # Again with hl.plugin as it is when nothing is loaded. The run
            # above answers any index, so it passed an ungated hyprbars call
            # that took the live session from 67 binds to 3.
            if lua5.4 "$SCRIPT_DIR/lib/luastub.lua" --no-plugins "$HOME/.config/hypr/hyprland.lua" >/dev/null 2>&1; then
                chk "hyprland.lua also parses with no plugins loaded"
            else
                bad "hyprland.lua uses a plugin without checking it is loaded — every bind below that line is lost when it is not (gate it: local p = hl.plugin and hl.plugin.<name>)"
            fi
        else
            bad "hyprland.lua FAILED to parse — binds would be silently lost"
        fi
    else
        skip "lua5.4 absent, config parse not checked"
    fi

    # ── no path from another machine survived ──────────────────────────
    # The rc files are in this sweep deliberately: they are deployed by the
    # configs phase, they are the one deployed surface that carries absolute
    # home paths in normal use, and leaving them out is how a broken alias
    # ships while this check reports clean.
    local foreign
    # --exclude backup_configs.sh, for the same reason its OWN greps exclude it:
    # a scanner cannot scan itself. That script performs the /home/USER
    # redaction, so the placeholder is necessarily written out in its source,
    # and this check matched it and reported the machine as carrying another
    # machine's home. Measured 2026-09-11: the single hit across every deployed
    # config was backup_configs.sh naming its own replacement string. The map
    # already records this trap for the script's internal greps; this check is
    # the same trap one layer out, and had never been given the same exclusion.
    #
    # Safe to exclude here in a way excluding an ordinary config would not be,
    # because the file is source in this repo and the one file whose whole
    # purpose is to be read before it is trusted.
    # jarvis/ runs through a filter of its own: chat.py's comments carry an
    # example path scrubbed to /home/USER, and policy.py and privacy.py are
    # excluded for the same reason as above, their selftest fixtures being
    # path-shaped on purpose. /home/eve is the home INSIDE her sandbox.
    foreign="$( { grep -rhoI --exclude='*.bak*' --exclude='backup_configs.sh' \
                 -E '/home/[A-Za-z0-9_.-]+' \
                 "$HOME/.config"/{hypr,shell,lockscreen,scripts,nvim} \
                 "$HOME/.zshrc" "$HOME/.bashrc" "$HOME/.vimrc" 2>/dev/null
                 grep -rhI --include='*.py' --exclude='policy.py' --exclude='privacy.py' '/home/' "$HOME/.config/jarvis" 2>/dev/null \
                 | sed 's/#.*//' | grep -oE '/home/[A-Za-z0-9_.-]+'; } \
               | sort -u | grep -vxE "/home/($USER|eve)" || true)"
    if [ -n "$foreign" ]; then
        bad "deployed configs reference another machine's home: $(echo "$foreign" | tr '\n' ' ')"
    else
        chk "no foreign home paths in the deployed configs"
    fi

    # ── every script a keybind calls exists and is executable ──────────
    local missing=0 s
    while read -r s; do
        s="${s/#\~/$HOME}"
        [ -x "$s" ] || { bad "keybind target not executable: $s"; missing=1; }
    done < <(sed 's/--.*//' "$HOME/.config/hypr/hyprland.lua" \
             | grep -oE '~/\.config/[A-Za-z0-9_./-]+\.sh' | sort -u)
    [ "$missing" = 0 ] && chk "every keybind script exists and is executable"

    # ── the settings menu's back end ───────────────────────────────────
    # These are reached from QML, never from a keybind, so the sweep above
    # cannot see them: finder's settings pages shell out to them by absolute
    # path. A missing or non-executable one fails the same silent way the agent
    # collectors do — the page opens, the action does nothing, and there is no
    # error anywhere. Named individually rather than globbed, because the point
    # is to catch one that never got deployed, and a glob over what IS there
    # can only ever pass.
    local sm miss_sm=""
    # keybinds.sh and window-rules.sh joined this list on 2026-09-11 with the
    # pages they serve. Both are reached only from QML — Settings.qml calls
    # `window-rules.sh list` to draw the Window rules page at all, and
    # keybinds.sh is what writes a reassignment back — so both fail in exactly
    # the silent way this check exists for: the page opens, empty or inert, and
    # nothing is logged anywhere.
    # palette.sh joined on 2026-09-14 with Settings -> Theme -> Palette, and it
    # fails in a way none of the others can: finder/apply-wallpaper.sh calls it
    # for EVERY wallpaper change now, so a missing one costs the colours on a
    # path nobody would think to connect to the settings menu. It falls back to
    # a plain `wal -i` there rather than leaving the desktop grey, which is a
    # degradation worth catching here rather than living with.
    # capture-wait.sh, screenrecord.sh and wallpapers.sh joined on 2026-09-21,
    # found by auditing this list against the menu rather than by a failure.
    # All three are the same shape as the rest: reached from QML by absolute
    # path, never from a keybind, so the bind sweep above cannot see them.
    # machine-mark.sh replaced about-system.sh on 2026-10-21 (the About sigil);
    # it reads machine-mark.jsonc and machine-mark-gpu.jsonc from beside itself.
    # term-ui.sh and the term-run.py it runs are behind the seven install, remove and
    # update windows, so without them all seven are a line of error (2026-12-24).
    # capture-wait.sh is the one worth naming explicitly — EVERY Tools row is
    # launched through it, so one missing file takes out the whole category
    # while each tool it wraps still works from its own keybind.
    for sm in ui-prefs.sh palette.sh cursor-theme.py list-keybinds.sh keybinds.sh window-rules.sh \
              icon-index.sh machine-mark.sh \
              privileged-run.sh change-password.sh firewall.sh fingerprint.sh \
              webapp-install.sh webapp-remove.sh term-ui.sh term-run.py nightlight.sh ocr-region.sh \
              capture-wait.sh screenrecord.sh wallpapers.sh; do
        [ -x "$HOME/.config/scripts/$sm" ] || miss_sm="$miss_sm $sm"
    done
    if [ -n "$miss_sm" ]; then
        bad "settings-menu back end missing or not executable:$miss_sm"
    else
        chk "settings-menu back end deployed and executable (20 scripts)"
    fi

    # The palettes themselves are DATA beside that script, and the Palette page
    # is only as good as what is in the directory — an empty one leaves a menu
    # offering nothing but pywal, with no error. Counted rather than named: a
    # palette is a file anyone can add, so the list is not fixed.
    local pal_n
    pal_n="$(find "$HOME/.config/scripts/palettes" -maxdepth 1 -name '*.json' 2>/dev/null | wc -l)"
    if [ "$pal_n" -gt 0 ]; then
        chk "colour palettes deployed ($pal_n)"
    else
        warn "no colour palettes in ~/.config/scripts/palettes — Theme -> Palette will offer only pywal"
    fi

    # ── the authentication surface ─────────────────────────────────────
    # Both the lock screen (lockscreen/LockContext.qml) and finder's password
    # box (finder/PasswordPrompt.qml) authenticate against the `vlock` PAM
    # service, chosen because it is plain pam_unix with no faillock — see the
    # note in PasswordPrompt.qml. It is a FILE from the kbd package, not
    # anything either app ships, and without it every password in this desktop
    # is rejected: the screen cannot be unlocked and no settings action can
    # authorise. systemd depends on kbd so this is expected to pass; it is
    # checked because the cost of it failing unnoticed is being locked out.
    if [ -r /etc/pam.d/vlock ]; then
        chk "/etc/pam.d/vlock present (the PAM service both password boxes use)"
    else
        bad "/etc/pam.d/vlock is MISSING — the lock screen and the settings password box will reject every password. Install it with: sudo pacman -S kbd"
    fi

    # ── polkit's password prompts ──────────────────────────────────────
    # Every prompt polkit raises on this desktop is drawn by finder's password
    # box, through scripts/polkit-agent.py. The failure mode if any piece of
    # this is missing is the worst kind: nothing appears and nothing errors —
    # the program that wanted a privilege simply waits, because polkit is
    # content to wait forever for an agent that never answers. Hence three
    # separate checks rather than one.
    if [ -x "$HOME/.config/scripts/polkit-agent.py" ]; then
        chk "polkit-agent.py deployed and executable"
    else
        bad "polkit-agent.py missing or not executable — NOTHING will answer a polkit prompt (no dialog, no error, the caller just waits)"
    fi
    # python-gobject and the two typelibs polkit ships. Imported rather than
    # asked of pacman: a typelib can be present and unloadable, and the agent's
    # very first statement is this import — it exits there, before it registers
    # anything, if it fails.
    if python3 -c "import gi; gi.require_version('Polkit','1.0'); gi.require_version('PolkitAgent','1.0'); from gi.repository import Polkit, PolkitAgent" >/dev/null 2>&1; then
        chk "python-gobject + the Polkit/PolkitAgent typelibs import"
    else
        bad "the polkit agent cannot import its bindings — install python-gobject (and polkit, which ships the typelibs)"
    fi
    # polkit-agent-helper-1 is the only thing on the machine allowed to answer
    # polkitd, and the agent drives it through PolkitAgent.Session.
    #
    # This used to assert the SETUID BIT, and that assertion is obsolete as of
    # polkit 127 — it failed on this very machine on 2026-09-11 while polkit was
    # working perfectly. Arch's polkit 127-3 ships the helper 0755 and starts it
    # through SOCKET ACTIVATION instead (polkit-agent-helper.socket and
    # polkit-agent-helper@.service, both in the package), so systemd launches it
    # as root and the setuid bit is no longer how it gains privilege.
    # `pacman -Qkk polkit` confirms the 0755 mode is the packaged one, and the
    # journal shows the helper running and doing PAM auth.
    #
    # So the check follows the mechanism: the executable must exist, and it must
    # be reachable EITHER way — setuid on older polkit, or via the socket on
    # 127+. Asserting only one of the two is what turned a working machine into
    # a red line, and a check that cries wolf is a check that gets switched off.
    if [ ! -x /usr/lib/polkit-1/polkit-agent-helper-1 ]; then
        bad "/usr/lib/polkit-1/polkit-agent-helper-1 is missing — no password can ever be accepted by polkit"
    elif [ -u /usr/lib/polkit-1/polkit-agent-helper-1 ]; then
        chk "polkit-agent-helper-1 present and setuid (pre-127 mechanism)"
    elif systemctl is-active --quiet polkit-agent-helper.socket; then
        chk "polkit-agent-helper-1 present, privileged by socket activation"
    else
        bad "polkit-agent-helper-1 is neither setuid nor socket-activated — no password can ever be accepted by polkit"
    fi
    # Running, finally — but only worth reporting inside a live session: on a
    # fresh rebuild from a TTY nothing has autostarted yet, and saying so would
    # be noise rather than a finding.
    check "hyprahaan-polkit-agent.service deployed" "[ -f '$HOME/.config/systemd/user/hyprahaan-polkit-agent.service' ]"
    if [ -n "${HYPRLAND_INSTANCE_SIGNATURE:-}" ]; then
        if systemctl --user is-active --quiet hyprahaan-polkit-agent.service; then
            chk "the polkit agent is running in this session, supervised"
        elif pgrep -f "scripts/polkit-agent.py" >/dev/null 2>&1; then
            warn "the polkit agent is running outside its unit, so nothing restarts it if it dies — this session predates the unit; the next login fixes it"
        else
            warn "the polkit agent is not running — start it with: systemctl --user restart hyprahaan-polkit-agent.service, and read journalctl --user -u hyprahaan-polkit-agent"
        fi
    fi

    # ── night light ────────────────────────────────────────────────────
    # The Display panel's night-light row is a hyprsunset front end, and it
    # reads "on" as "hyprsunset is running". With the binary absent the toggle
    # is not broken so much as permanently off, which looks identical.
    if have hyprsunset; then
        chk "hyprsunset present (the Display panel's night light)"
    else
        bad "hyprsunset not installed — the Display panel's night light can never turn on"
    fi

    # ── no new USB while locked ────────────────────────────────────────
    # Asked of sudo, the thing that decides, and with -n, because the lock screen
    # has nobody to answer a prompt. Absent, the lock still works and USB stays
    # open with no error anywhere, so this is the only place it would show.
    # Read from the rule list, NOT `sudo -n -l <cmd>`: that answers "permitted", and
    # wheel's password rule permits everything, so it passed for /usr/bin/true too
    # (measured 2026-11-06) and would have passed with this rule missing. Captured
    # first, then grepped: never producer | grep -q under pipefail.
    local usb_rules
    usb_rules=$(sudo -n -l 2>/dev/null) || usb_rules=""
    if grep -Eq 'NOPASSWD:.*/usr/local/bin/hyprahaan-usb-lock lock(,|$)' <<<"$usb_rules" && \
       grep -Eq 'NOPASSWD:.*/usr/local/bin/hyprahaan-usb-lock unlock(,|$)' <<<"$usb_rules"; then
        ok "the lock screen can block new USB"
    else
        bad "hyprahaan-usb-lock is not usable without a password — USB stays open while locked"
    fi

    # ── fingerprint enrolment authorisation ────────────────────────────
    # Enrolling and deleting check net.reactivated.fprint.device.enroll, which
    # upstream leaves at auth_self_keep — meaning the session's polkit agent
    # raises a password dialog of ITS own, on top of the one finder already
    # drew. The rule grants it to the local active user in wheel, matching the
    # `verify` action the lock screen already relies on. Without it the page
    # still works: fingerprint.sh reports ENROLL_READY="no" and the page says
    # so rather than hanging. So this is a warning, not a failure.
    #
    # Asked of polkit, NOT by looking for the file. /etc/polkit-1/rules.d is
    # 0750 root:polkitd, so `[ -r ... ]` is false for this user whether the
    # rule is there or not — measured: the first version of this check
    # reported the rule absent on a machine where pkcheck answered
    # "polkit.result=yes". Ask the thing that decides. pkcheck with no
    # --allow-user-interaction returns the verdict without raising a dialog,
    # which is the same call `fingerprint.sh status` makes for ENROLL_READY.
    if [ -n "${HW_FPRINT:-}" ] && have pkcheck; then
        if pkcheck --action-id net.reactivated.fprint.device.enroll --process $$ >/dev/null 2>&1; then
            chk "fingerprint enrolment is authorised without a second polkit dialog"
        else
            warn "enrolling a fingerprint is not authorised for this session, so Settings will report it as unavailable rather than hanging behind a dialog. Install the rule with: $SCRIPT_DIR/install.sh --only system"
        fi
    fi

    # ── hardware profile ───────────────────────────────────────────────
    check "hardware.env written" "[ -s '$HOME/.config/scripts/hardware.env' ]"

    # ── the power profile has exactly one owner ────────────────────────
    # asusd and power-profiles-daemon both drive
    # /sys/firmware/acpi/platform_profile. Running BOTH is not a degraded
    # state, it is the bug: measured 2026-09-15, asusd's AC/battery automation
    # moved the profile under a desktop that was faithfully displaying whatever
    # asusd had last set, and it read as the setting changing on its own. This
    # is the check that would have caught it.
    check "power-profile.sh deployed and executable" \
          "[ -x '$HOME/.config/scripts/power-profile.sh' ]"
    check "hardware.env names a power-profile backend" \
          "grep -q '^POWER_PROFILE_BACKEND=' '$HOME/.config/scripts/hardware.env'"
    if [ -x "$HOME/.config/scripts/power-profile.sh" ]; then
        local ppbackend; ppbackend="$("$HOME/.config/scripts/power-profile.sh" backend 2>/dev/null || true)"
        if [ "${ppbackend:-none}" = none ]; then
            bad "no power-profile daemon is answering — the picker will be hidden"
        else
            chk "power profiles answered by: $ppbackend"
        fi
    fi
    # Both active is the fault. Counted rather than tested with `is-active &&`,
    # so a machine with neither is reported as neither and not as an error.
    local ppd_on=0 asusd_on=0
    systemctl is-active --quiet power-profiles-daemon 2>/dev/null && ppd_on=1
    systemctl is-active --quiet asusd 2>/dev/null && asusd_on=1
    if [ "$ppd_on" = 1 ] && [ "$asusd_on" = 1 ]; then
        # One bad(), then plain lines. err() prefixes a ✗ of its own, which made
        # a single fault read as three in the summary.
        bad "BOTH asusd and power-profiles-daemon are running"
        info "  They fight over /sys/firmware/acpi/platform_profile, so the profile"
        info "  will appear to change on its own. Stop and mask the one"
        info "  hardware.env does not name. NOTE: removing the package is not"
        info "  enough — an already-running daemon survives its own uninstall,"
        info "  with the unit reported as not-found while the process keeps going."
    else
        chk "only one power-profile daemon is running"
    fi

    # ── theming ────────────────────────────────────────────────────────
    check "pywal colours generated" "[ -s '$HOME/.cache/wal/colors.json' ]"
    check "colors-hyprland.lua resolves" "[ -f '$HOME/.config/hypr/colors-hyprland.lua' ]"
    # NOTE: do not use `fc-list | grep -q` here — grep -q exits on first match,
    # fc-list dies of SIGPIPE, and `set -o pipefail` then reports a false
    # failure. grep -c reads all of its input, so no signal is raised.
    check "JetBrainsMono Nerd Font installed" \
          "[ \"\$(fc-list | grep -ci 'JetBrainsMono Nerd Font')\" -gt 0 ]"

    # ── runtime dependencies the code shells out to ────────────────────
    local b
    for b in hyprctl quickshell qs socat jq fd fzf wl-copy wl-paste grim notify-send \
             gio qalc pdftoppm brightnessctl wal inotifywait nmcli bluetoothctl \
             python3 \
             slurp tesseract magick hyprsunset pkcheck busctl chpasswd \
             gpu-screen-recorder ffmpeg ffprobe nvim; do
        have "$b" || bad "missing runtime dependency: $b"
    done
    chk "runtime dependency sweep finished"

    # ── network stack ──────────────────────────────────────────────────
    if have nmcli; then
        check "NetworkManager active" "systemctl is-active NetworkManager.service"
        # -n on a command substitution: no pipeline, so no pipefail/SIGPIPE
        # trap, and no dependency on bc (which is not installed by default).
        check "wifi backend is iwd" \
              "[ -n \"\$(grep -rhs 'wifi.backend=iwd' /etc/NetworkManager/conf.d/ 2>/dev/null)\" ]"
    fi
    # Active only means anything with an adapter: the unit carries
    # ConditionPathIsDirectory=/sys/class/bluetooth, so a machine without one
    # skips it correctly and "enabled" is all there is to check.
    if have bluetoothctl; then
        if [ -d /sys/class/bluetooth ]; then
            check "bluetooth active" "systemctl is-active bluetooth.service"
        else
            check "bluetooth enabled (no adapter here, so not started)" "systemctl is-enabled bluetooth.service"
        fi
    fi

    if have firewall-cmd; then
        check "firewalld active" "systemctl is-active firewalld.service"
        # Read from the zone XML, NOT from `firewall-cmd --permanent
        # --list-services`. That call is FirewallD1.config.info, which polkit
        # gates at auth_admin_keep — so it answers only while the session has a
        # cached authorisation from something else, and returns nothing once
        # that lapses. This check passed all session and then failed, with the
        # firewall unchanged and localsend still allowed; a check whose result
        # depends on an invisible cache is worse than no check.
        #
        # The zone files are 0644 and are what firewall.sh already reads for the
        # settings page, for this exact reason. /etc wins over /usr/lib, same
        # precedence firewalld itself applies.
        # NOTE: not `... | grep -q`; see the SIGPIPE note on the font check.
        check "LocalSend allowed through the firewall" \
              "[ \"\$(cat /etc/firewalld/zones/public.xml /usr/lib/firewalld/zones/public.xml 2>/dev/null | grep -c localsend)\" -gt 0 ]"
        check "LocalSend covers TCP and UDP 53317" \
              "[ \"\$(grep -c 'port=\"53317\"' /etc/firewalld/services/localsend.xml 2>/dev/null)\" = 2 ]"
    fi

    check "first-boot profile completer deployed" \
          "[ -x '$HOME/.config/scripts/complete-hardware-profile.sh' ]"

    # ── the agents panel ───────────────────────────────────────────────
    # The panel is an extension point, not a fixed feature: every executable
    # ~/.config/scripts/agent-usage-<id> is a collector, and a tab exists
    # because a collector wrote a record into the state dir. Nothing in
    # shell.qml names an agent, so there is no list to check against — the
    # only honest test is to run the writer and count what it left.
    #
    # Both halves of that contract fail SILENTLY. A collector without its
    # execute bit is simply not enumerated (by update.sh or by the taskbar's
    # own scan), and update.sh still exits 0 having written nothing; the
    # result is a module that never appears, with no error anywhere. That is
    # measured behaviour, not a worry, which is why this block exists.
    local usage_dir="${XDG_STATE_HOME:-$HOME/.local/state}/hyprahaan/agents/usage"
    local col cols=0 unexec=""
    for col in "$HOME/.config/scripts"/agent-usage-*; do
        [ -e "$col" ] || continue                       # nullglob is not set
        [ "${col##*/}" = agent-usage-update.sh ] && continue
        cols=$((cols + 1))
        [ -x "$col" ] || unexec="$unexec ${col##*/}"
    done
    if [ "$cols" = 0 ]; then
        warn "no agent-usage-* collectors installed — the agents panel will never appear"
    elif [ -n "$unexec" ]; then
        bad "agent collector(s) not executable, so nothing enumerates them:$unexec"
    elif [ ! -x "$HOME/.config/scripts/agent-usage-update.sh" ]; then
        bad "agent-usage-update.sh missing or not executable — no record ever gets written"
    else
        chk "$cols agent collector(s) installed and executable"
        # End to end, and cheap: the collectors run concurrently and a fresh
        # machine authenticates none of them, so they bail before any network
        # probe — 0.1 s measured for both. Safe with no agent installed, too:
        # a collector for an absent agent still writes a zeroed record, which
        # is how it reports "nothing yet" rather than failing, and the panel
        # gates its tabs on the counters rather than on the file existing.
        if "$HOME/.config/scripts/agent-usage-update.sh" >/dev/null 2>&1; then
            local recs
            # NOTE: `find | grep -c`, never `grep -q` — see the SIGPIPE note on
            # the font check. `|| echo 0` because grep -c exits 1 on no match.
            recs="$(find "$usage_dir" -maxdepth 1 -name '*.json' 2>/dev/null \
                    | grep -c . || echo 0)"
            if [ "${recs:-0}" -gt 0 ]; then
                chk "agent usage records written ($recs in ${usage_dir/#"$HOME"/\~})"
            else
                bad "the collectors ran but wrote no record to $usage_dir"
            fi
        else
            # Not fatal by design: a failed collector leaves the previous
            # record in place, so the panel shows stale numbers rather than none.
            warn "agent-usage-update.sh returned non-zero — a collector failed; the panel will show stale data"
        fi
    fi
    # The hero mark is resolved with Qt.resolvedUrl relative to shell.qml, so
    # assets/ has to travel WITH Bar.qml. Missing, the panel still works and falls
    # back to the bar glyph — a degradation nothing else would ever report.
    local marks
    marks="$(find "$HOME/.config/shell/assets" -maxdepth 1 -name '*.svg' 2>/dev/null \
             | grep -c . || echo 0)"
    if [ "${marks:-0}" -gt 0 ]; then
        chk "agent marks deployed ($marks svg)"
    else
        warn "~/.config/shell/assets holds no agent mark — the panel hero falls back to the bar glyph"
    fi

    # ── default applications ───────────────────────────────────────────
    # mimeapps.list is what makes "open this file" pick the right app. A
    # default pointing at a .desktop that is not installed is not fatal (the
    # lookup falls through to the next association) but it is worth naming,
    # because it silently changes which app opens your files.
    if [ -s "$HOME/.config/mimeapps.list" ]; then
        chk "mimeapps.list deployed ($(grep -c '=' "$HOME/.config/mimeapps.list") associations)"
        local d dangling=""
        while read -r d; do
            [ -f "/usr/share/applications/$d" ] || \
            [ -f "$HOME/.local/share/applications/$d" ] || dangling="$dangling $d"
        done < <(sed -n '/^\[Default Applications\]/,/^\[/p' "$HOME/.config/mimeapps.list" \
                 | grep -oE '[A-Za-z0-9_.+-]+\.desktop' | sort -u)
        if [ -n "$dangling" ]; then
            warn "default apps not installed (openers fall through):$dangling"
        else
            chk "every default application is installed"
        fi
    else
        bad "mimeapps.list missing — file associations will be unset"
    fi

    # ── snapshots ──────────────────────────────────────────────────────
    # Gated on the filesystem, not on the packages: on an ext4 root none of
    # this is expected to exist and reporting it missing would be reporting a
    # machine as broken for being what it is.
    if [ "$(findmnt -no FSTYPE / 2>/dev/null)" = btrfs ]; then
        check "setup-snapshots.sh is deployed and executable" \
              "[ -x \"$HOME/.config/scripts/setup-snapshots.sh\" ]"
        if have snapper; then
            check "snapper has a config for root" "[ -f /etc/snapper/configs/root ]"
            # NUMBER_LIMIT is what actually enforces "keep three restore
            # points"; a config with cleanup off grows without bound and the
            # first anyone hears of it is a full disk.
            check "snapshot cleanup is enabled" \
                  "grep -q '^NUMBER_CLEANUP=\"yes\"' /etc/snapper/configs/root"
            check "snapper-cleanup.timer is enabled" "systemctl is-enabled snapper-cleanup.timer"
            # snap-pac IS the "snapshot before every update" half. snapper
            # without it takes snapshots only when asked, which is not what
            # this was set up for, and nothing else would say so.
            check "snap-pac installed (the pre-update hook)" "pacman -Q snap-pac"
        else
            warn "root is btrfs but snapper is not installed — run: install.sh --only snapshots"
        fi
        if pacman -Q limine-snapper-sync >/dev/null 2>&1; then
            check "limine-snapper-sync.service is enabled" \
                  "systemctl is-enabled limine-snapper-sync.service"
        else
            warn "limine-snapper-sync absent: snapshots exist but will not appear at boot"
        fi
    else
        skip "snapshots: root is $(findmnt -no FSTYPE / 2>/dev/null || echo unknown), not btrfs — not applicable"
    fi

    # ── virtualisation ─────────────────────────────────────────────────
    if [ "${HW_KVM:-0}" = 1 ] && have virsh; then
        check "libvirt qemu daemon socket enabled" "systemctl is-enabled virtqemud.socket"
        # `id -nG` reads the CURRENT session, which will not show a group added
        # minutes ago; getent reads the on-disk database, which does.
        check "$USER is in the libvirt group" \
              "getent group libvirt | grep -q '[:,]$USER\(,\|\$\)'"
        # qemu.conf is world-readable (-rw-r--r--), so this needs no sudo —
        # and must not use it: a `sudo -n` that cannot authenticate would fail
        # the check on a file that is perfectly correct.
        check "qemu.conf sets user/group" \
              "[ \"\$(grep -cE '^(user|group) = \"qemu\"' /etc/libvirt/qemu.conf 2>/dev/null || echo 0)\" = 2 ]"
        # virsh against qemu:///system does need root. Rather than report a
        # false failure when sudo cannot authenticate non-interactively, say so.
        # virbr0 is the default NAT network's bridge, and `ip link` needs no
        # privileges at all — so this is the one signal about that network
        # that a verify run can always get. The sudo-gated pair below is
        # better (it distinguishes "active" from "autostarts"), but it is
        # SKIPPED whenever sudo cannot authenticate non-interactively, which
        # is every `--only verify` run made without priming. A check that
        # usually does not run is not coverage.
        #
        # NO-CARRIER on this bridge is normal and not a fault: it has no
        # carrier until a guest attaches to it.
        if ip link show virbr0 >/dev/null 2>&1; then
            chk "libvirt default network is up (virbr0 present)"
        else
            warn "virbr0 is absent — the default NAT network is not running,"
            warn "so a new VM would come up with no networking"
        fi

        if sudo -n true 2>/dev/null; then
            if sudo -n virsh net-info default >/dev/null 2>&1; then
                check "libvirt default network autostarts" \
                      "[ \"\$(sudo -n virsh net-info default 2>/dev/null | awk '/^Autostart/{print \$2}')\" = yes ]"
                check "libvirt default network is active" \
                      "[ \"\$(sudo -n virsh net-info default 2>/dev/null | awk '/^Active/{print \$2}')\" = yes ]"
            else
                warn "libvirt has no 'default' network — new VMs will have no NAT networking"
            fi
        else
            skip "libvirt network state needs root; re-run the virt phase to check it"
        fi

        # The wizard dead-ends on an unrecognised ISO, so the local osinfo
        # entries are load-bearing, not cosmetic. grep -c, not grep -q: this
        # file runs under pipefail and a -q that exits early SIGPIPEs the
        # producer, which is the failure this repo has hit four times.
        if have osinfo-query; then
            check "osinfo carries the local Omarchy entry" \
                  "[ \"\$(osinfo-query os 2>/dev/null | grep -c omarchy)\" -gt 0 ]"
            check "osinfo carries the local Linux Mint entry" \
                  "[ \"\$(osinfo-query os 2>/dev/null | grep -c linuxmint)\" -gt 0 ]"
        fi
        # Guests run as the qemu user; without traverse on $HOME every ISO in
        # the home tree fails to open.
        if getent passwd qemu >/dev/null 2>&1 && have getfacl; then
            check "qemu can traverse \$HOME (ISOs are readable)" \
                  "[ \"\$(getfacl -p '$HOME' 2>/dev/null | grep -c '^user:qemu:')\" -gt 0 ]"
        fi
        # Reached by name from an interactive shell, never from a keybind, so
        # the keybind sweep above cannot see them.
        local vs
        for vs in vm-create vm-tune; do
            check "$vs is on PATH" "[ -x '$HOME/.local/bin/$vs' ]"
        done
    fi

    # ── fingerprint ────────────────────────────────────────────────────
    if [ -n "${HW_FPRINT:-}" ]; then
        local fcount
        fcount="$(fprintd-list "$USER" 2>/dev/null | grep -c '^ *- #' || true)"
        if [ "${fcount:-0}" -gt 0 ]; then
            chk "fingerprint reader with $fcount finger(s) enrolled"
        else
            warn "fingerprint reader present but nothing enrolled — run: $SCRIPT_DIR/install.sh --only fingerprint"
        fi
    fi

    # ── NVIDIA offload ─────────────────────────────────────────────────
    # Only where the phase actually ran. Everything here reads state that only
    # exists after a reboot, so on the first pass — installer, then reboot — the
    # module checks are expected to fail and say so rather than look like faults.
    if [ "${HW_DGPU_VENDOR:-}" = nvidia ] && have prime-run; then
        # NOTE: `lsmod | grep -c`, never `grep -q`: grep -q exits on the first
        # match, lsmod dies of SIGPIPE and pipefail reports a false failure.
        if [ "$(lsmod | grep -c '^nvidia ')" -gt 0 ]; then
            chk "nvidia module loaded"
            check "nouveau is not loaded" "[ \"\$(lsmod | grep -c '^nouveau ')\" = 0 ]"
        else
            warn "the nvidia module is not loaded — expected until you reboot"
        fi

        check "prime-run available" "have prime-run"

        # ── the three traps that had no check in THIS phase ─────────────
        # All three are documented in the system map and guarded in
        # phase_nvidia — but phase_nvidia only runs when there is an NVIDIA
        # card to set up, and `--only verify` never ran any of them. A guard
        # that only fires in the phase that created the thing cannot catch the
        # thing drifting afterwards, which is what verify is for.

        # The black screen that actually happened: AQ_DRM_DEVICES is
        # COLON-separated and a by-path name is full of colons, so aquamarine
        # finds no GPU and Hyprland aborts at startup. greetd then crash-loops
        # — measured at 7 sessions in 21s — and the way back is a TTY.
        check "hyprland.lua pins the iGPU by cardN, not by a by-path name" \
              "[ \"\$(grep -c 'AQ_DRM_DEVICES.*by-path' \"$HOME/.config/hypr/hyprland.lua\" 2>/dev/null || true)\" = 0 ]"

        # The offload variables belong INSIDE prime-run, per application.
        # Session-wide they aim the whole desktop at the dGPU, which is the
        # takeover this entire arrangement exists to prevent — and it would
        # look like "everything is slow and the battery is gone", not like a
        # configuration error.
        check "offload vars are not set session-wide" \
              "[ \"\$(grep -lE '__NV_PRIME_RENDER_OFFLOAD|__GLX_VENDOR_LIBRARY_NAME|GBM_BACKEND' \"$HOME/.config/hypr/hyprland.lua\" /etc/environment 2>/dev/null | wc -l)\" = 0 ]"

        # MODULES=() carrying an nvidia entry is what would put the driver in
        # the initramfs and take the display before the pin can apply. Checked
        # at the cause rather than with `lsinitcpio -l | grep -c nvidia`, which
        # reads 663 on this laptop and is not a fault — those are nouveau's
        # firmware blobs, not kernel modules.
        check "no nvidia module is forced into the initramfs" \
              "[ \"\$(grep -cE '^MODULES=.*nvidia' /etc/mkinitcpio.conf 2>/dev/null || true)\" = 0 ]"
        local nu
        for nu in nvidia-suspend nvidia-resume nvidia-hibernate nvidia-powerd; do
            check "$nu.service is not enabled" \
                  "[ \"\$(systemctl is-enabled $nu.service 2>/dev/null || true)\" != enabled ]"
        done

        # The gate the whole thing turns on: an idle dGPU must be asleep.
        local rs="/sys/bus/pci/devices/${HW_DGPU_PCI}/power/runtime_status"
        local ps="/sys/bus/pci/devices/${HW_DGPU_PCI}/power_state"
        if [ -r "$rs" ]; then
            if [ "$(cat "$rs" 2>/dev/null)" = suspended ]; then
                chk "dGPU is runtime-suspended ($(cat "$ps" 2>/dev/null || echo '?'))"
            else
                warn "dGPU runtime_status is '$(cat "$rs" 2>/dev/null)', expected 'suspended'"
                warn "on an idle desktop. Anything that touched the card — nvidia-smi"
                warn "included — wakes it for ~20s, so re-check before calling it a fault."
            fi
        fi

        # And the compositor must hold none of the dGPU's KMS nodes. This is the
        # pin doing its job: AQ_DRM_DEVICES decides which cardN aquamarine opens
        # as a backend, so a dGPU cardN in Hyprland's fd table means the pin did
        # not take and the desktop can end up driven by the dGPU.
        #
        # KMS nodes only, deliberately. Measured here: Hyprland holds card1 and
        # renderD128 (both iGPU) and ONE fd on the dGPU's renderD129, with the
        # card sitting in D3cold at the same time. A render node fd is the
        # dma-buf/PRIME import path being enumerated, not the compositor
        # rendering — a card that is powered off is not drawing anything. Only
        # the cardN is load-bearing, so only the cardN fails this check.
        local hp n held="" rendered=""
        hp=$(pgrep -x Hyprland 2>/dev/null | head -1 || true)
        if [ -n "$hp" ] && [ -d "/sys/bus/pci/devices/${HW_DGPU_PCI}/drm" ]; then
            for n in $(ls "/sys/bus/pci/devices/${HW_DGPU_PCI}/drm" 2>/dev/null || true); do
                [ "$(ls -l "/proc/$hp/fd" 2>/dev/null | grep -c "/dev/dri/$n\$")" -gt 0 ] || continue
                case "$n" in
                    card[0-9]*)    held="$held $n" ;;
                    renderD[0-9]*) rendered="$rendered $n" ;;
                esac
            done
            if [ -z "$held" ]; then
                chk "Hyprland holds no KMS node of the dGPU — the iGPU pin is taking"
                [ -n "$rendered" ] && \
                    info "(it does hold$rendered, the dGPU render node: that is the PRIME"
                [ -n "$rendered" ] && \
                    info " import path, and is expected while the card stays suspended)"
            else
                bad "Hyprland has the dGPU's KMS node(s) open:$held — the iGPU pin is not taking"
            fi
        fi
    fi

    # ── systemd ────────────────────────────────────────────────────────
    have voxtype && check "voxtype.service enabled" "systemctl --user is-enabled voxtype.service"

    # ── EVE ────────────────────────────────────────────────────────────
    # The shell draws EVE's pill whether or not there is anything behind it, so
    # a missing back end shows up only as a pill that never answers.
    for a in chat.py convo.py providers.py sandbox.py relay.py broker.py tools_files.py tools_desktop.py policy.py privacy.py pictures.py docs.py act.py mqueue.py; do
        check "EVE: $a deployed" "[ -f '$HOME/.config/jarvis/$a' ]"
    done
    check "EVE: chat.py executable" "[ -x '$HOME/.config/jarvis/chat.py' ]"
    check "EVE: ~/EVE exists" "[ -d '$HOME/EVE' ]"
    check "EVE: secret policy selftest passes" "cd '$HOME/.config/jarvis' && python3 policy.py selftest"
    check "EVE: privacy selftest passes" "cd '$HOME/.config/jarvis' && python3 privacy.py selftest"
    check "EVE: her sandbox starts" "bwrap --unshare-user --unshare-net --ro-bind /usr /usr --symlink usr/lib /lib64 /usr/bin/true"
    if [ -n "$(eve_ais)" ]; then
        chk "EVE: has an AI to run on ($(eve_ais | tr '\n' ' ' | sed 's/ $//'))"
    elif is_excluded claude-code && is_excluded openai-codex && is_excluded agy && is_excluded opencode; then
        skip "EVE is off: no AI was picked"
    else
        bad "EVE: none of claude, codex, agy and opencode is installed"
    fi

    # In no manifest, so the sweep below cannot miss it.
    check "filefinder installed (SUPER+E, folders, Open/Save dialogs)" "pacman -Qq filefinder"

    # ── every package the manifests name ───────────────────────────────
    # pacman -Q rather than PKG_FAILED, so this also holds for `--only verify`
    # and for a package removed since. Virtual names are found by -Qq too.
    # What was left out on purpose is not missing.
    local pf pmiss="" pm k pleft=0
    for pf in 10-core 30-fonts 40-apps 50-aur; do
        while read -r k pm; do
            if is_excluded "$pm"; then pleft=$((pleft + 1)); continue; fi
            pacman -Qq "$pm" >/dev/null 2>&1 || pacman -Qqs "^$pm\$" >/dev/null 2>&1 || pmiss="$pmiss $pm"
        done < <(read_manifest "$SCRIPT_DIR/packages/$pf.txt")
    done
    if [ -n "$pmiss" ]; then
        bad "packages missing:$pmiss"
    else
        chk "every package in the manifests is installed ($pleft left out at your request)"
    fi

    printf '\n'
    if [ "$V_FAIL" -eq 0 ]; then
        printf '  %s%d checks passed, 0 failed.%s\n' "$C_GRN$C_B" "$V_PASS" "$C_RST"
    else
        printf '  %s%d passed, %d FAILED%s — see above.\n' "$C_RED$C_B" "$V_PASS" "$V_FAIL" "$C_RST"
    fi
}

# ═══════════════════════════════════════════════════════════════════════
# MAIN
# ═══════════════════════════════════════════════════════════════════════
# ── The reboot at the end ─────────────────────────────────────────────────
# Offered, not assumed, and only where it is the obvious next action: a full
# run, on a real terminal, that actually changed something. Enter takes it,
# because after a fresh install rebooting is what you were going to do anyway
# — step 1 of "Next steps" above is "log out completely", and a reboot is the
# version of that nobody gets half right.
#
# NOT under --yes, and this is the one prompt in the installer that ignores
# it deliberately. --yes means "do not ask me", and that is permission to
# pick defaults for CONFIGURATION, not permission to take the machine down.
# An unattended run is exactly the case where something else may be driving
# the session — a VM harness, a provisioning script, another terminal — and a
# reboot it did not ask for is the one action it cannot recover from. It
# prints the command instead.
#
# Skipped for --only <phase> as well: a single phase is a repair, not an
# install, and offering a reboot after `--only hardware` is noise.
maybe_reboot() {
    if [ "$DRY_RUN" = 1 ]; then
        info "DRY would offer to reboot now"
        return 0
    fi
    [ -z "$ONLY" ] || return 0
    if [ "$ASSUME_YES" = 1 ]; then
        printf '\n  Reboot when ready:  %ssudo systemctl reboot%s\n' "$C_B" "$C_RST"
        return 0
    fi
    # ask_yn reads from /dev/tty, so a run whose stdin is a pipe can still be
    # answered. A run with no controlling terminal at all — cron, a detached
    # harness, anything under setsid — must not be asked.
    #
    # The test OPENS /dev/tty rather than testing it. `[ -r /dev/tty ]` is
    # true in both cases, because it checks the device node's permission bits
    # and not whether open() would succeed; with no controlling terminal the
    # open fails with ENXIO. That distinction is not academic here: this
    # function was written with `[ -r ]` first and caught by its own test —
    # under setsid the guard passed, ask_yn's `read </dev/tty` then failed,
    # `ans` fell back to the default, and the answer was YES. A detached run
    # would have rebooted the machine.
    # The braces matter: a FAILED redirection is reported by the shell itself,
    # and `: < /dev/tty 2>/dev/null` does not suppress it — the message is
    # written while the redirection is being set up, before that 2>/dev/null
    # is in effect for the command. Grouping puts the whole attempt, error
    # included, behind the redirect.
    { : < /dev/tty; } 2>/dev/null || return 0
    printf '\n'
    if ask_yn "Reboot now?" y; then
        info "rebooting — the full log stays at $LOGFILE"
        run sudo systemctl reboot
    else
        printf '  Reboot when ready:  %ssudo systemctl reboot%s\n' "$C_B" "$C_RST"
    fi
}

# run_phase <name> — one phase, and whether its failure stops the install.
#
# preflight, packages and configs stop it: everything after them assumes them.
# Every other phase runs in a subshell, so a failure costs that phase and the run
# goes on to the next. Measured 2026-11-05: one libvirt pool that would not define
# took theming, hibernation and verify down with it, leaving a desktop with no
# colours over a problem in virt-manager. Re-running repairs what is named at the
# end, since every phase is idempotent.
#
# tools and verify stay in this shell because they set variables main() reports
# (PKG_FAILED, MISSING_APPS, V_FAIL), and neither can raise: tools records its own
# failures and verify's whole job is to count them. The cost of the subshell is
# that what a phase sets dies with it, which is why PHASE_N is advanced here and
# BACKUP_ROOT is re-derived at the end.
# The name a phase goes by on the screens, and its share of a name it has company in.
# packages has five of its own. A new phase needs a line here and, if the name is new,
# one in ui.sh's build_steps.
phase_step() {
    case "$1" in
        configs)     step "Settings"; span 0 15 ;;
        hardware)    step "Settings"; span 15 20 ;;
        apps)        step "Settings"; span 20 100; now "voice typing, Neovim" ;;
        nvidia)      step "NVIDIA graphics" ;;
        tools)       step "Downloads" ;;
        eve)         step "EVE" ;;
        usersystemd) step "Services"; span 0 5 ;;
        system)      step "Services"; span 5 45 ;;
        network)     step "Services"; span 45 75; now "wifi, bluetooth, firewall" ;;
        virt)        step "Services"; span 75 100; now "virtual machines" ;;
        theming)     step "Theme" ;;
        hibernation) step "Hibernation" ;;
        snapshots)   step "Snapshots" ;;
        verify)      step "Final check" ;;
    esac
}

FAILED_PHASES=()
run_phase() {
    local p="$1" rc
    want_phase "$p" || return 0
    phase_step "$p"
    case "$p" in
        preflight|packages|configs|tools|verify) "phase_$p"; return 0 ;;
    esac
    phase_close
    set +e
    # A subshell drops traps, so the one engine mode sets is set again.
    ( [ "$ENGINE" = 0 ] || trap 'exit 130' INT TERM HUP
      set -e; IN_SUBSHELL_PHASE=1; "phase_$p"; phase_close )
    rc=$?
    set -e
    [ "$rc" -ne 130 ] || [ "$ENGINE" = 0 ] || exit 130      # stopped, not failed
    PHASE_N=$((PHASE_N+1))
    if [ "$rc" -ne 0 ]; then
        err "the $p phase failed (exit $rc) — carrying on with the rest"
        FAILED_PHASES+=("$p"); ev phase-failed "$p"
    fi
}

main() {
    # The screens, unless asked otherwise or there is no terminal to draw on. They run
    # this script again behind them with --engine.
    if [ "$PREVIEW" = 1 ] || { [ "$ENGINE$PLAIN$ASSUME_YES$DRY_RUN$NO_ROOT" = 00000 ] && [ -z "$ONLY$SKIP" ]; }; then
        if [ -t 0 ] && [ -t 1 ]; then
            # shellcheck source=lib/ui.sh
            source "$SCRIPT_DIR/lib/ui.sh"
            ui_main
        fi
        [ "$PREVIEW" = 0 ] || { echo "--preview needs a terminal" >&2; exit 2; }
    fi
    load_choices
    # Stopped from the screens (engine_stop in lib/ui.sh): end after the command that is
    # running, which has been told too. $$ is the session, script(1) started it that way.
    [ "$ENGINE" = 0 ] || { trap 'exit 130' INT TERM HUP; ev engine "$$"; }

    printf '%s╭──────────────────────────────────────────────╮%s\n' "$C_B$C_BLU" "$C_RST"
    printf '%s│  hyprahaan — Hyprland + Quickshell installer │%s\n' "$C_B$C_BLU" "$C_RST"
    printf '%s╰──────────────────────────────────────────────╯%s\n' "$C_B$C_BLU" "$C_RST"
    printf '  log: %s\n' "$LOGFILE"

    if [ -n "$ONLY" ]; then
        case " $ALL_PHASES " in
            *" $ONLY "*) ;;
            *) die "unknown phase '$ONLY' (see --list)" ;;
        esac
        # Any single phase still needs the hardware facts in scope.
        [ "$ONLY" = preflight ] || detect_all
        # Every phase here shells out to sudo somewhere, and `--only <phase>`
        # skips the preflight prime that a full run would have done. Without
        # this, a sudo deep inside a phase finds no tty to prompt on and fails
        # silently — which is how `hyprpm enable` once reported a plugin as
        # simply not enabled, with no error anywhere. Measured 2026-09-02.
        #
        # That example is history: `plugins` used to be in this list and there
        # is no plugins phase any more. hyprbars was the only plugin this repo
        # ever configured and it is gone — out of hyprland.lua (whose PLUGINS
        # block is now empty, with the rollback recorded in place), out of
        # scripts/, out of the settings menu, and the configs phase actively
        # removes its three leftover scripts. The REASON is what is kept here,
        # because it applies to every phase named below and will apply to the
        # next one added.
        case "$ONLY" in system|network|virt|hibernation|snapshots|packages|nvidia|tools) sudo_prime ;; esac
    fi

    local p
    for p in $ALL_PHASES; do run_phase "$p"; done

    phase_close
    if [ "$ENGINE" = 1 ]; then
        # The last screen says it from here. The text below is for the plain run.
        [ "${#MISSING_APPS[@]}" -eq 0 ] || info "launchers removed, their program is not here: ${MISSING_APPS[*]}"
        ev end
        [ "${#PKG_FAILED[@]}" -eq 0 ] && [ "${#FAILED_PHASES[@]}" -eq 0 ] && [ "$V_FAIL" -eq 0 ]
        exit
    fi
    printf '\n%s══ Done in %s ══%s\n' "$C_B$C_GRN" "$(total_elapsed)" "$C_RST"
    cat <<NEXT
  Next steps:

    1. ${C_B}Log out completely${C_RST} (or reboot). Group changes — the ones that let
       the brightness slider and libinput work without sudo — do not reach an
       already-running session.
    2. At the greeter, log in. It starts ${C_B}Hyprland${C_RST} itself.
    3. Nothing else is required. The touchpad name is the one fact that needs
       a live session, and ${C_B}complete-hardware-profile.sh${C_RST} fills it in
       automatically at your first login.

    4. ${C_B}EVE${C_RST}: run ${C_B}claude${C_RST} once in a terminal and log in, or sign in to another AI
       in Settings, AI, Agent.
    5. Fingerprints, if this machine has a reader: ${C_B}$SCRIPT_DIR/install.sh --only fingerprint${C_RST}

  Backups of anything overwritten: $( [ -d "$HOME/.config-backup-$BACKUP_STAMP" ] && echo "$HOME/.config-backup-$BACKUP_STAMP" || echo "<nothing was overwritten>" )
  Full log: $LOGFILE
NEXT
    if [ "${#MISSING_APPS[@]}" -gt 0 ]; then
        printf '\n  %sNot on this machine%s (your own builds, or left out; launcher rows removed):\n    %s\n' \
               "$C_YLW" "$C_RST" "${MISSING_APPS[*]}"
    fi
    if [ "${#FAILED_PHASES[@]}" -gt 0 ]; then
        printf '\n  %sThese phases failed:%s %s\n  Repair one with: %s --only <phase>\n' \
               "$C_RED" "$C_RST" "${FAILED_PHASES[*]}" "$0"
    fi
    if [ "${#PKG_FAILED[@]}" -gt 0 ]; then
        printf '\n  %sThese failed to install:%s\n    %s\n  Re-running this installer retries them.\n' \
               "$C_RED" "$C_RST" "${PKG_FAILED[*]}"
    fi

    maybe_reboot
    # Non-zero when anything is short, so whatever launched this can tell.
    [ "${#PKG_FAILED[@]}" -eq 0 ] && [ "${#FAILED_PHASES[@]}" -eq 0 ] && [ "$V_FAIL" -eq 0 ]
}

main "$@"
