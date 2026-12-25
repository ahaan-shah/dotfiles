# AGENTS.md

Instructions for an AI coding agent (Claude Code, Codex, Cursor, anything that
reads this file) helping someone set up **hyprahaan**: an Arch + Hyprland
desktop whose bar, dock, launcher, panels, notifications and lock screen are
Quickshell apps sharing one pywal palette.

There are two ways a person uses this repo. Work out which one before you touch
anything:

1. **The whole desktop**, on a fresh minimal Arch install. One command; see
   [Path 1](#path-1--the-whole-desktop).
2. **Parts and pieces** on a system they already have: just the bar, just the
   lock screen, just the palettes, the Hyprland config without the shell, and so
   on. See [Path 2](#path-2--taking-parts-and-pieces).

**For the whole desktop, read [`install/AGENTS.md`](install/AGENTS.md)
first.** It walks a full install end to end: what to save before wiping a
machine, the archinstall choices, running the installer (on a real terminal,
not through your CLI), reading its log, repairs, installing over an existing
desktop, and the checklist after the reboot. This file covers pieces in depth.

If they are unsure, ask: *"Is this a fresh Arch install you want to turn into
this desktop, or an existing setup you want to borrow pieces for?"* Path 1
overwrites `~/.config` directories (with backups); Path 2 should never do that
without asking.

> **You do not install packages. The user does.** Never run `pacman -S`,
> `yay`/`paru`, `flatpak install`, `pip install`, the Claude Code installer, or
> anything else that puts software on the machine, and never run
> `bootstrap.sh` or a real `install.sh` run, which install packages
> themselves. Your job is to work out which packages the pieces need, check
> which are missing (`pacman -T <pkgs>`, no root needed), and **tell the user
> exactly what to install and what each one is for**, as commands they can
> paste. Then carry on with the parts that don't need them, or wait.
> Read-only commands (`pacman -Q`, `pacman -T`, `pacman -Si`,
> `install.sh --dry-run`, `--list`) are fine.

Targets: **Arch Linux**, **Hyprland 0.57** (Lua config), **Quickshell 0.3**.
Other distros can take pieces (Path 2) but the installer refuses anything
without `/etc/arch-release`.

---

## Repo map

| Path | What it is | Deployed to |
|---|---|---|
| `hypr/hyprland.lua` | The live Hyprland config (Lua, not hyprlang). `hyprland.conf` is a dormant rollback reference; nothing reads it | `~/.config/hypr/` |
| `hypr/hypridle.conf` | Idle → lock → screen off; lock on suspend | `~/.config/hypr/` |
| `shell/` | **Everything you look at**, one Quickshell instance: `shell.qml` instantiates `Bar.qml` (bar, panels, island, notifications, OSD), `MacShell.qml` (dock, Alt-Tab, wallpaper) and `Launcher.qml` (apps, files, clipboard, emoji, calculator, settings menu) | `~/.config/shell/` |
| `lockscreen/` | `WlSessionLock` app, spawned per lock, not a daemon | `~/.config/lockscreen/` |
| `jarvis/` | EVE, the assistant: Claude Code in a popup (`chat.py`, `broker.py`, `policy.py`) | `~/.config/jarvis/` |
| `scripts/` | The glue every keybind and panel button shells out to; `palettes/` holds the 31 colour schemes; `ui.conf`, `window.conf`, `keybinds.conf` are user preferences | `~/.config/scripts/` |
| `install/` | The installer: `bootstrap.sh` (the one line), `install.sh` (phases), `packages/*.txt` (manifests), `system/` (`/etc` files), `templates/` (pywal templates, small configs), `AGENTS.md` (a full install, step by step, for an agent) | — |
| `kitty/ cava/ btop/ fastfetch/ nvim/ gtk-*/ starship/ …` | Ordinary app configs, independent of everything else | `~/.config/<name>/` |
| `shellrc/` | `.zshrc`, `.bashrc`, `.vimrc` | `~/` |
| `webapps/` | `chromium --app=` launchers and their icons | `~/.local/share/applications/`, `~/.local/share/icons/webapps/` |
| `state/` | The source machine's dock pins, used as first-run defaults | read by the installer |

No wallpapers are shipped. The installer makes `~/Pictures/wallpapers/` with one
empty folder per palette and starts on a named palette's colours; the user adds
their own images, at the top or in a palette's folder.

`install/README.md` documents every phase in depth. Read it before doing
anything non-obvious with the installer.

---

## Path 1 — the whole desktop

### Prerequisites

1. Arch installed with `archinstall`: profile **minimal**, a user with sudo,
   any network option. No desktop profile; the installer brings its own.
2. Rebooted, logged in **on the TTY as that user** (not root, not the ISO).
3. Network up. On wifi with nothing else: `nmcli device wifi connect <ssid> --ask`
   or `iwctl`.
4. Roughly **35 GB free** (it uses about 30) and **about half an hour** on a fast connection, for
   everything. Less with apps unchecked.

### Run it

**The user runs this, not you.** It installs a few hundred packages, asks for
their sudo password, and needs the TTY. Give them the line, explain what it
will do (a `--dry-run` from a clone shows every step, and you may run that),
and help with whatever it reports at the end.

```sh
curl -fsSL https://raw.githubusercontent.com/ahaan-shah/dotfiles/main/install/bootstrap.sh | bash
```

`bootstrap.sh` checks Arch/non-root/sudo/network, installs `git` if missing,
clones this repo to `~/.config/dotfiles`, and execs `install/install.sh`. It
opens on a password box, then one page with two lists, **Apps** (web apps
included) and **Features**, everything checked. They uncheck what they do not
want and press Install. After that it needs nobody, except a finger at the end
if there is a reader. The last page names anything that failed, with Try again
(it only does what is missing) and Reboot. Then they log in at the greeter.

Flags pass through with `bash -s -- <flags>`:

| Flag | Effect |
|---|---|
| `--preview` | Walk through the screens. Installs nothing |
| `--plain` | Plain text instead of the screens, asking at every decision |
| `--yes` | Plain text that asks nothing and takes every default |
| `--no-apps` / `--all-apps` | Leave out, or keep, the whole Apps list |

**If the person (or you) wants to read before running**, which is the better
habit:

```sh
git clone https://github.com/ahaan-shah/dotfiles.git ~/.config/dotfiles
~/.config/dotfiles/install/install.sh --dry-run    # prints every package, copy, sudo call and service; changes nothing
~/.config/dotfiles/install/install.sh --list       # the phases
~/.config/dotfiles/install/install.sh              # the real run
```

### The phases

`preflight packages configs hardware apps nvidia tools eve usersystemd system
network virt theming hibernation snapshots fingerprint verify`

Control them with `--only <phase>` and `--skip <phase>` (repeatable).
`--no-root` skips everything that writes outside `$HOME`. A phase that fails
after `configs` costs only itself: the run continues, names it at the end and
exits non-zero; repair it with `--only <phase>`. Everything overwritten is
backed up to `~/.config-backup-<timestamp>/`; `/etc` files get a
`.bak-<timestamp>` sibling. Full log: `/tmp/hyprahaan-install-<timestamp>.log`.

Things the installer deliberately **does not** do, so don't "fix" them unasked:

- It touches the bootloader only in `hibernation`, which shows the edit and asks.
- It installs NVIDIA drivers only for a hybrid laptop (iGPU drives the panel,
  NVIDIA dGPU for `prime-run`), and refuses other layouts with a reason.
- It does not wire `pam_fprintd` into `/etc/pam.d`; the lock screen calls
  `fprintd-verify` itself.
- It builds the `hyprbars` plugin but leaves it disabled.

### After the install: what only the person can do

| | |
|---|---|
| EVE | She runs on Claude Code, Codex, Gemini (`agy`) or OpenCode, whichever is installed. Claude Code: run `claude` in a terminal and log in. The others: Settings, AI, Agent. With none installed she stays off and says `No AI selected` |
| More fingerprints | The installer enrols one. Settings, Security, Fingerprints for the rest |
| Wifi, browser logins, git identity, SSH keys | Their accounts. Never in this repo |

### Customising after a full install

Point the person at the **settings menu** (`SUPER+Return`) first. It covers
theme/palette, wallpapers, GTK/icons/fonts, monitors, every keybind (remapped
in place), window look and rules, bar position, dock, notifications, EVE,
default apps, and package install/remove. Most customisation needs no file
edits at all.

When they do want files, edit the **live copies** in `~/.config/<component>/`
(plain copies, not symlinks to this clone), then reload:

| Changed | Reload with |
|---|---|
| `~/.config/shell/*` or `~/.config/scripts/ui.conf` | `~/.config/shell/shell-launch.sh` (or `SUPER+K` twice: it toggles) |
| `~/.config/hypr/hyprland.lua`, `window.conf`, `keybinds.conf` | `hyprctl reload` |
| `~/.config/lockscreen/*` | Nothing; it is spawned fresh on every lock |
| `hypridle.conf` | Kill `hypridle` and start it detached: `setsid hypridle </dev/null >/dev/null 2>&1 &` |

Preferences have their own files so they survive config updates:
`~/.config/scripts/ui.conf` (choices like bar position, default browser,
palette), `window.conf` (gaps, borders, rounding, blur, animations),
`keybinds.conf` (rebinds without editing `hyprland.lua`). Prefer writing there
over editing `hyprland.lua`.

---

## Path 2 — taking parts and pieces

Start by asking what they want, then look at what they already run
(`pacman -Q hyprland quickshell`, `ls ~/.config`). **Back up any directory
before replacing it** (`cp -a ~/.config/X ~/.config/X.bak-$(date +%s)`), and
show them the plan before copying.

Get the source without running anything:

```sh
git clone https://github.com/ahaan-shah/dotfiles.git ~/src/hyprahaan
```

You can also lean on the installer for single pieces: `install.sh --dry-run
--only <phase>` shows exactly what one phase would do, and `--only` runs just
that. `configs` deploys *every* config directory at once, though, so for a
single component copy by hand as described below.

### The scripts come with every piece. Do not skip this

**Whatever piece someone takes from `shell/`, `lockscreen/`, `hypr/` or
`jarvis/`, also install the whole `scripts/` directory to
`~/.config/scripts/`, executable.** That is the rule, and here is why it is not
"just the scripts the piece names":

- **The shell is a front end to the scripts.** Its panels and settings menu
  shell out to them: screenshots, recording, palettes, wallpapers, power
  profiles, firewall, fingerprints, package install/remove, keybind and
  window-rule editing, the agents panel's collectors. The QML builds most of
  those paths at runtime, so grepping it for `~/.config/scripts/x.sh` finds
  only a few of them.
- **The scripts call each other.** `ui-prefs.sh` (which most settings rows go
  through) calls `palette.sh`, `window-rules.sh`, `webapp-install.sh` and
  `window-zoom.sh`. `screenrecord.sh` calls `capture-wait.sh`, which calls
  `screenshot.sh` and `ocr-region.sh`. `firewall.sh` and the polkit agent call
  `privileged-run.sh`. Take one script and you usually need four.
- **Some scripts call back into the pieces.** `polkit-agent.py` relaunches
  `~/.config/shell/shell-launch.sh`; `kbd-backlight-idle.sh` checks whether
  `~/.config/lockscreen` is running.
- **Nothing reports a missing script.** A button or keybind that runs an absent
  or non-executable script does nothing, and nothing gets logged. The agents panel is the
  worst case: it finds collectors with `[ -x ]`, so `agent-usage-*` without the
  execute bit means the panel never appears, and nothing says why.

Measured on this repo: the shell alone reaches 44 of the files in `scripts/`
once script-to-script calls are followed; `hyprland.lua` reaches 29; the full
set is 48 of the 55. So copy all of it:

```sh
mkdir -p ~/.config/scripts
cp -a ~/src/hyprahaan/scripts/. ~/.config/scripts/
find ~/.config/scripts ~/.config/shell ~/.config/lockscreen -maxdepth 1 \
     \( -name '*.sh' -o -name '*.py' -o -name 'agent-usage-*' \) -exec chmod +x {} + 2>/dev/null
```

`palettes/` comes with it, and so do `ui.conf`, `window.conf` and `keybinds.conf`, the
preference files the shell and `hyprland.lua` read. If the person already has
a `~/.config/scripts/` of their own, copy without overwriting their files
(`cp -an`) and tell them which names collided.

The paths are fixed. Pieces refer to each other as `~/.config/shell`,
`~/.config/lockscreen`, `~/.config/scripts` and `~/.config/jarvis`. Install
them there, under those names, not elsewhere and symlinked in later.

The scripts' own programs (`grim`, `slurp`, `gpu-screen-recorder`,
`tesseract`, `hyprsunset`, `firewalld`, `fprintd`, `voxtype`…) are packages,
and the user installs them, not you. See
[Packages](#packages-work-them-out-tell-the-user-never-install-them) for which
are required and which only enable one feature. The scripts themselves cannot
be skipped.

**Then check before you call it done.** Save this as `check-pieces.sh` outside
the clone and run it with the clone's path. It changes nothing. It looks at
which pieces are installed in `~/.config` and reports two things:

1. files of `scripts/` those pieces need, following script-to-script calls,
   that are missing or not executable;
2. packages those pieces need that are not installed, required first, then
   optional ones with the feature each enables, and finally the `pacman` and
   AUR commands **to give the user**.

It exits 0 only when no script and no required package is missing.

```bash
#!/usr/bin/env bash
# usage: check-pieces.sh <path-to-clone>
# Looks at which pieces are installed in ~/.config (hypr, shell, lockscreen,
# jarvis) and reports two things, changing nothing:
#   1. files of the clone's scripts/ those pieces need (following
#      script-to-script calls) that are missing or not executable;
#   2. packages those pieces need that are not installed, required first, then
#      optional ones with what each one enables. Packages are REPORTED, never
#      installed: hand the commands at the end to the user.
# Exit 0 only when no script is missing and no required package is missing.
set -u
SRC="${1:?usage: $0 <path-to-clone>}"; C="$HOME/.config"
has() { [ -e "$C/$1" ]; }

# ── 1. scripts ────────────────────────────────────────────────────────────
mapfile -t names < <(ls "$SRC/scripts" | grep -vx palettes)
scan=(); for d in hypr shell lockscreen jarvis; do has "$d" && scan+=("$C/$d"); done
need=(); declare -A seen
while [ "${#scan[@]}" -gt 0 ]; do
    next=()
    for n in "${names[@]}"; do
        [ -n "${seen[$n]:-}" ] && continue
        if grep -rqwF -- "$n" "${scan[@]}" 2>/dev/null; then
            seen[$n]=1; need+=("$n"); next+=("$SRC/scripts/$n")
        fi
    done
    scan=(${next[@]+"${next[@]}"})
done
bad=0
for n in ${need[@]+"${need[@]}"}; do
    f="$C/scripts/$n"
    if [ ! -e "$f" ]; then echo "MISSING   ~/.config/scripts/$n"; bad=$((bad+1))
    elif [ -x "$SRC/scripts/$n" ] && [ ! -x "$f" ]; then echo "NOT EXEC  ~/.config/scripts/$n"; bad=$((bad+1)); fi
done
has shell && [ ! -d "$C/scripts/palettes" ] && { echo "MISSING   ~/.config/scripts/palettes/"; bad=$((bad+1)); }
echo "scripts: ${#need[@]} needed, $bad problem(s)"

# ── 2. packages ───────────────────────────────────────────────────────────
AUR=" python-pywal python-pywalfox voxtype-bin bibata-cursor-theme "
req=(); opt=()   # opt entries are "package|what it enables"
qs_base="quickshell qt6-wayland qt5-wayland qt6-imageformats inotify-tools socat jq python libnotify python-pywal ttf-jetbrains-mono-nerd"
if has shell; then
    req+=($qs_base hyprland wl-clipboard fd fzf libqalculate poppler glib2 xdg-utils
          xdg-user-dirs papirus-icon-theme pipewire pipewire-pulse wireplumber libpulse
          networkmanager bluez bluez-utils upower brightnessctl hyprsunset kitty
          desktop-file-utils polkit python-gobject)
    opt+=("wiremix|audio panel's mixer button" "bluetui|right-click on Bluetooth"
          "impala|right-click on Wi-Fi" "nwg-displays|Settings > displays row"
          "cava|music visualiser" "grim|screenshots, OCR" "slurp|region select for screenshots, recording, OCR"
          "hyprshot|screenshot keys and menu" "gpu-screen-recorder|screen recording" "ffmpeg|screen recording post-pass"
          "tesseract|OCR" "tesseract-data-eng|OCR language data" "imagemagick|OCR preprocessing"
          "hyprpicker|colour picker" "voxtype-bin|voice typing" "wtype|voice typing output"
          "firewalld|Security > Firewall" "fprintd|Security > Fingerprints"
          "flatpak|Install/Remove > Flatpak, system update" "nautilus|file manager the dock and file search open"
          "fastfetch|System > About" "bat|System > About" "chromium|web apps"
          "python-pywalfox|browser follows the palette" "ripgrep|agents panel's Codex collector")
fi
if has lockscreen; then
    req+=($qs_base kbd hypridle)
    opt+=("fprintd|fingerprint unlock")
fi
if has hypr/hyprland.lua; then
    req+=(hyprland hypridle xdg-desktop-portal-hyprland socat libpulse wireplumber
          brightnessctl kitty gnome-keyring polkit python-gobject lua54)
    opt+=("bibata-cursor-theme|the cursor it sets (else the default cursor)"
          "btop|F12" "nautilus|SUPER+E" "hyprpicker|colour picker bind")
fi
if has jarvis; then
    req+=(python playerctl poppler imagemagick wl-clipboard grim slurp)
    opt+=("man-db|EVE's docs tool")
fi

# power profiles are one-or-the-other, so they are never a plain "missing"
if has shell && ! pacman -Q power-profiles-daemon >/dev/null 2>&1 && ! pacman -Q asusctl >/dev/null 2>&1; then
    opt+=("power-profiles-daemon|power profiles (on an ASUS laptop use asusctl instead; never install both)")
fi

missreq=()
if [ "${#req[@]}" -gt 0 ]; then
    mapfile -t missreq < <(pacman -T $(printf '%s\n' "${req[@]}" | sort -u) 2>/dev/null)
fi
missopt=(); declare -A said
for e in ${opt[@]+"${opt[@]}"}; do
    p="${e%%|*}"; [ -n "${said[$p]:-}" ] && continue; said[$p]=1
    pacman -T "$p" >/dev/null 2>&1 || missopt+=("$e")
done
has jarvis && ! command -v claude >/dev/null 2>&1 && ! command -v codex >/dev/null 2>&1 && ! command -v agy >/dev/null 2>&1 && ! command -v opencode >/dev/null 2>&1 &&
    echo "MISSING   an AI for EVE, any one of claude, codex, agy, opencode. Claude Code: curl -fsSL https://claude.ai/install.sh | bash, then run claude to log in"

if [ "${#missreq[@]}" -gt 0 ]; then
    echo "REQUIRED packages not installed:"; printf '  %s\n' "${missreq[@]}"
fi
if [ "${#missopt[@]}" -gt 0 ]; then
    echo "OPTIONAL packages not installed (the feature named does nothing without it):"
    for e in "${missopt[@]}"; do printf '  %-22s %s\n' "${e%%|*}" "${e#*|}"; done
fi
repo=(); aur=()
for e in ${missreq[@]+"${missreq[@]}"}; do
    case "$AUR" in *" $e "*) aur+=("$e") ;; *) repo+=("$e") ;; esac
done
if [ "${#repo[@]}" -gt 0 ] || [ "${#aur[@]}" -gt 0 ]; then
    echo "Give the user these to run (required only; add any optional ones they want):"
    [ "${#repo[@]}" -gt 0 ] && echo "  sudo pacman -S --needed ${repo[*]}"
    [ "${#aur[@]}" -gt 0 ]  && echo "  yay -S --needed ${aur[*]}      # AUR, any AUR helper"
fi
echo "packages: ${#missreq[@]} required and ${#missopt[@]} optional missing"
[ "$bad" = 0 ] && [ "${#missreq[@]}" = 0 ]
```

```sh
bash check-pieces.sh ~/src/hyprahaan
# scripts: 48 needed, 0 problem(s)
# REQUIRED packages not installed:
#   kbd
#   python-pywal
# OPTIONAL packages not installed (the feature named does nothing without it):
#   fprintd                Security > Fingerprints
# Give the user these to run (required only; add any optional ones they want):
#   sudo pacman -S --needed kbd
#   yay -S --needed python-pywal      # AUR, any AUR helper
# packages: 2 required and 1 optional missing
```

Relay the package part to the user as described in
[Packages](#packages-work-them-out-tell-the-user-never-install-them); don't
run the commands yourself. The script part errs toward listing too much,
because a comment that mentions a script counts as a reference. That is the
safe direction: an extra script costs a few KB.

### Packages: work them out, tell the user, never install them

Every piece depends on packages, and so do the scripts it brings. A missing
package fails the same way a missing script does: the button, keybind or panel
does nothing and nobody is told. So for every piece you set up:

1. Look up its packages in the tables below.
2. Check which are missing: `pacman -T <the list>` prints only the ones not
   installed. `check-pieces.sh` does this for every installed piece.
3. **Tell the user**, before or alongside copying files, in this shape:

   > These pieces need packages you don't have yet. I don't install software,
   > so please run:
   >
   > `sudo pacman -S --needed socat kbd ...`
   > `yay -S --needed python-pywal` (AUR; use your AUR helper)
   >
   > Without them: *(one line per package on what won't work)*. These optional
   > ones add features if you want them: *(package: what it enables)*.

4. After they say it's done, run `check-pieces.sh` again and confirm it exits 0.

Required means the piece is broken or half-working without it. Optional means
one named feature does nothing without it and everything else works. Mark AUR
packages as AUR; they need an AUR helper, not `pacman`.

**Shell and lock screen share a base.** Any Quickshell piece needs:

| Package | Why |
|---|---|
| `quickshell`, `qt6-wayland`, `qt5-wayland`, `qt6-imageformats` | The runtime; `qt6-imageformats` decodes the webp wallpapers and icons |
| `inotify-tools` | Live reload of colours, preferences, dock pins (`inotifywait`) |
| `socat` | Every IPC socket: launcher, Alt-Tab, keybinds into the shell |
| `jq`, `python` | Parsing in the scripts; the agent collectors and polkit agent are Python |
| `libnotify` | `notify-send`, used by most scripts to report results |
| `python-pywal` (AUR) | Colours: palettes, wallpapers, every themed surface |
| `ttf-jetbrains-mono-nerd` | The UI font and its icon glyphs; the rest of `install/packages/30-fonts.txt` is optional |

**`shell/`, required on top of the base:**

| Package | Why |
|---|---|
| `hyprland` | The shell uses Hyprland's IPC for workspaces, windows and Alt-Tab |
| `wl-clipboard` | Clipboard history, emoji and EVE copy (`wl-copy`, `wl-paste`) |
| `fd`, `fzf` | File search and fuzzy ranking in the launcher |
| `libqalculate` | The launcher's calculator (`qalc`) |
| `poppler` | PDF previews in file search |
| `glib2`, `xdg-utils`, `xdg-user-dirs`, `desktop-file-utils` | Launching apps and files, the Downloads drawer, `.desktop` caches |
| `papirus-icon-theme` | Dock and launcher icons |
| `pipewire`, `pipewire-pulse`, `wireplumber`, `libpulse` | Audio panel, volume OSD (`pactl`, `wpctl`) |
| `networkmanager` | Wi-Fi panel (`nmcli`) |
| `bluez`, `bluez-utils` | Bluetooth panel (`bluetoothctl`) |
| `upower` | Battery panel |
| `brightnessctl` | Brightness OSD, keyboard backlight |
| `hyprsunset` | Night light in the display panel |
| `kitty` | The terminal the scripts and settings menu open |
| `polkit`, `python-gobject` | `scripts/polkit-agent.py`, which routes password prompts into the shell's own box |

**`shell/`, optional (feature → package):**

| Feature | Package |
|---|---|
| Power profiles (Saver/Balanced/Perf) | `power-profiles-daemon`, **or** `asusctl` on ASUS laptops. Never both: they fight over the same platform profile |
| Screenshots | `grim`, `slurp`, `hyprshot` |
| Screen recording | `gpu-screen-recorder`, `ffmpeg`, `slurp` |
| OCR | `tesseract`, `tesseract-data-eng`, `imagemagick`, `grim`, `slurp` |
| Colour picker | `hyprpicker` |
| Voice typing | `voxtype-bin` (AUR), `wtype` |
| Security › Firewall | `firewalld` |
| Security › Fingerprints | `fprintd` |
| Install/Remove pages, system update | an AUR helper (`yay`), `flatpak` for the Flatpak rows |
| Panel side-buttons | `wiremix` (audio mixer), `bluetui` (Bluetooth), `impala` (Wi-Fi), `nwg-displays` (Settings › displays) |
| Music visualiser | `cava` |
| System › About | `fastfetch`, `bat` |
| Web apps | `chromium` |
| Browser follows the palette | `python-pywalfox` (AUR) |
| Agents panel | The agent's own CLI (`claude`, `codex`); `ripgrep` for the Codex collector |
| Opening folders | `nautilus` |
| VM helpers (`vm-create.sh`, `vm-tune.sh`) | `libvirt`, `virt-install` |

**`lockscreen/`**, on top of the base: `kbd` (required: it ships
`/etc/pam.d/vlock`, the PAM service the password box authenticates against;
without it no password unlocks), `hypridle` (required for idle and suspend
locking). Optional: `fprintd` for fingerprint unlock.

**`hypr/hyprland.lua`**: `hyprland`, `hypridle`, `xdg-desktop-portal-hyprland`,
`socat`, `libpulse` + `wireplumber` (volume keys), `brightnessctl`
(brightness keys), `kitty` (`$TERMINAL`), `gnome-keyring` (the Secret
portal), `polkit` + `python-gobject` (the autostarted polkit agent), `lua54`
(the offline parse check). Optional: `bibata-cursor-theme` (AUR; the cursor
it sets), `btop` (F12), `nautilus` (SUPER+E), and the screenshot, recording
and OCR packages above for those binds.

**`jarvis/` (EVE)**: `python`, `playerctl` (music), `poppler`,
`imagemagick`, `wl-clipboard`, `grim`, `slurp`, plus **one AI to run on**:
Claude Code, Codex, Gemini (`agy`) or OpenCode. For Claude Code, which is not a
pacman package, give the user the official installer command
(`curl -fsSL https://claude.ai/install.sh | bash`) and tell them to run
`claude` once to log in. Optional: `man-db` for EVE's docs tool.

**Single app configs** (Recipe F) need only the app itself.

The manifests in `install/packages/*.txt` are the full source: one package per
line, each with a comment naming what uses it. When this file and a manifest
disagree, the manifest is newer.

### How the pieces depend on each other

```
hypr/hyprland.lua ──binds──▶ shell/ (via /tmp/finder.sock, /tmp/macswitcher.sock, `qs -p ~/.config/shell ipc call …`)
        │         ──binds──▶ lockscreen/lockscreen-launch.sh, scripts/*.sh
        ├──reads──▶ ~/.config/scripts/{hardware.env, ui.conf, window.conf, keybinds.conf}   (all optional)
        └──reads──▶ ~/.config/hypr/colors-hyprland.lua → ~/.cache/wal/  (optional, pcall'd)

shell/ ──reads──▶ ~/.cache/wal/colors.json (palette, live-reloaded), ~/.config/scripts/ui.conf,
       │          ~/.local/state/hyprahaan/{wallpaper, dock-pins.json}
       ├──runs──▶ ~/.config/scripts/*.sh (panels and settings menu are front ends to these)
       └──needs──▶ Hyprland (Quickshell.Hyprland IPC for workspaces, windows, Alt-Tab)

lockscreen/ ──reads──▶ ~/.cache/wal/colors.json, ~/.local/state/hyprahaan/wallpaper
            ──needs──▶ /etc/pam.d/vlock (from `kbd`), optionally fprintd

hypr/hypridle.conf ──runs──▶ lockscreen/lockscreen-launch.sh, scripts/kbd-backlight-idle.sh
jarvis/ (EVE) ──needs──▶ shell/ (its UI lives in shell/Jarvis*.qml) + one of `claude`, `codex`, `agy`, `opencode`
scripts/palette.sh + palettes/ ──writes──▶ ~/.cache/wal/  (everything above follows)
```

Everything that reads `~/.cache/wal` or a preference file has hard-coded
fallbacks, so a missing file gives default colours or default settings, not a
crash. Missing *scripts* are different: a panel button that shells out to an
absent script silently does nothing.

### Recipe A: the shell (bar, dock, launcher, panels) on your own Hyprland config

The most common ask. Needs Hyprland 0.57+ and Quickshell 0.3.

1. **Packages: give the user the list.** Check the base and `shell/` tables in
   [Packages](#packages-work-them-out-tell-the-user-never-install-them) with
   `pacman -T`, and hand the user the commands for what is missing. Ask which
   optional features they want and add those packages. Don't install
   anything yourself. Copying files (step 2) can go ahead while they do it,
   but don't start the shell until the required ones are in.

2. **Copy** the shell, and the whole `scripts/` directory with it (see
   [The scripts come with every piece](#the-scripts-come-with-every-piece-do-not-skip-this)):

   ```sh
   cp -a ~/src/hyprahaan/shell ~/.config/shell
   mkdir -p ~/.config/scripts && cp -a ~/src/hyprahaan/scripts/. ~/.config/scripts/
   find ~/.config/shell ~/.config/scripts -maxdepth 1 \( -name '*.sh' -o -name '*.py' -o -name 'agent-usage-*' \) -exec chmod +x {} +
   ```

   The `agent-usage-*` files have no extension and **must** be executable; the
   execute bit is how the agents panel discovers them. Run `check-pieces.sh`
   afterwards.

3. **Colours and wallpaper.** Pick a palette or derive one from an image:

   ```sh
   mkdir -p ~/.config/wal/templates && cp ~/src/hyprahaan/install/templates/wal/* ~/.config/wal/templates/
   ~/.config/scripts/palette.sh apply tokyo-night   # `palette.sh list` shows them all
   # Or, with an image of their own (this repo ships none), colours from it:
   mkdir -p ~/Pictures/wallpapers ~/.local/state/hyprahaan
   echo "$HOME/Pictures/wallpapers/<image>" > ~/.local/state/hyprahaan/wallpaper
   wal -i "$(cat ~/.local/state/hyprahaan/wallpaper)" -n -q
   ```

4. **Start it** from their Hyprland config (Lua syntax for 0.55+):

   ```lua
   hl.exec_cmd("~/.config/shell/shell-launch.sh")
   ```

   And **remove whatever bar/dock/launcher/notification daemon they ran
   before** (waybar, mako, dunst, swaync, wofi, rofi…). Two notification
   daemons fight over the D-Bus name.

5. **Keybinds.** The shell does nothing on its own keys; Hyprland drives it.
   Copy the binds they want from `hypr/hyprland.lua`. The two shapes are:

   ```lua
   hl.bind("ALT + S",   hl.dsp.exec_cmd("echo \"open:default\"   | socat - UNIX-CONNECT:/tmp/finder.sock"))     -- launcher
   hl.bind("SUPER + V", hl.dsp.exec_cmd("echo \"open:clipboard\" | socat - UNIX-CONNECT:/tmp/finder.sock"))
   hl.bind("ALT + Tab", hl.dsp.exec_cmd("echo \"next\" | socat - UNIX-CONNECT:/tmp/macswitcher.sock"))
   hl.bind("SUPER + SHIFT + C", hl.dsp.exec_cmd("qs -p ~/.config/shell ipc call calendar toggle"))
   ```

   `grep -n 'finder.sock\|macswitcher.sock\|ipc call' hypr/hyprland.lua` lists
   every one. `qs -p ~/.config/shell ipc show` lists every IPC target the
   running shell exposes.

6. **Not wanted?** Each of the three roots in `shell/shell.qml` is
   independent. Delete the `Bar {}`, `MacShell {}` or `Launcher {}` line to
   drop that part (e.g. keep the bar, use their own launcher).

Their existing `hyprland.conf` (hyprlang) is fine for running the shell; only
the bind syntax differs. Hyprland ≥ 0.55 dispatch is a Lua expression:
`hyprctl dispatch "hl.dsp.focus({ workspace = 3 })"`. The old positional form
silently does nothing.

### Recipe B: the lock screen only

Tell the user to install the base packages plus `kbd` and `hypridle`, and
`fprintd` if they want fingerprint unlock (see
[Packages](#packages-work-them-out-tell-the-user-never-install-them)). `kbd`
is not optional: it ships `/etc/pam.d/vlock`, which the password box
authenticates against, and without it **no password unlocks the screen**.
Don't let them bind the lock key until it is installed. Then:

```sh
cp -a ~/src/hyprahaan/lockscreen ~/.config/lockscreen && chmod +x ~/.config/lockscreen/*.sh
```

Plus `scripts/`, as for every piece. The lock screen reads
`~/.config/scripts/ui.conf`, and `hypridle.conf` runs
`kbd-backlight-idle.sh`, which calls `kbdbacklight_toggle.sh` and
`micmute-led.sh`. Run `check-pieces.sh` afterwards.

Bind `~/.config/lockscreen/lockscreen-launch.sh` to a key and use
`hypr/hypridle.conf` (or its `general {}` block) for idle and suspend locking.
It reads `~/.cache/wal/colors.json` and the wallpaper state file if present,
and has defaults if not. It also blocks newly plugged USB devices while locked;
that part needs the udev/sudoers files the `system` phase installs, and is
skipped without them.

**Never `pkill` the lock screen.** A session-lock client that dies without
unlocking leaves the compositor locked with nothing that can unlock it (TTY
recovery only). The launcher is launch-if-not-running for this reason.

### Recipe C: the Hyprland config only

```sh
cp ~/.config/hypr/hyprland.lua ~/.config/hypr/hyprland.lua.bak 2>/dev/null
cp ~/src/hyprahaan/hypr/hyprland.lua ~/src/hyprahaan/hypr/hypridle.conf ~/.config/hypr/
```

Do **not** copy the whole `hypr/` directory: `colors-hyprland.lua` in the repo
is a symlink to the original machine's home and `hyprpaper.conf` is dormant.
Recreate the colour link instead:
`ln -sfn ~/.cache/wal/colors-hyprland.lua ~/.config/hypr/colors-hyprland.lua`.

Give the user the `hypr/hyprland.lua` package list (see
[Packages](#packages-work-them-out-tell-the-user-never-install-them)) and
install `scripts/` with it (see
[The scripts come with every piece](#the-scripts-come-with-every-piece-do-not-skip-this)).
`hyprland.lua` reads `ui.conf`, `window.conf` and `keybinds.conf` from there,
autostarts `polkit-agent.py`, `battery_notify.sh`, `micmute-led.sh` and
`complete-hardware-profile.sh`, and binds about twenty more scripts.

Then decide about the binds that target the shell and the lock screen. Either
bring those pieces (Recipes A/B) or delete the binds. `hyprland.lua` also autostarts the shell, hypridle, the
polkit agent and a few scripts near the top (`grep -n exec_cmd`); remove
lines for pieces they didn't take.

Monitor, touchpad, battery and GPU facts come from
`~/.config/scripts/hardware.env`, never from the config itself. Without that
file everything falls back to Hyprland's own defaults (`preferred`, `auto`).
Generate it for their machine with:

```sh
~/src/hyprahaan/install/install.sh --only hardware
```

Validate before reloading. A Lua error partway through drops every bind defined
after it:

```sh
lua5.4 ~/src/hyprahaan/install/lib/luastub.lua ~/.config/hypr/hyprland.lua
```

### Recipe D: only the colours

`scripts/palettes/*.json` are ordinary pywal colourscheme files (derived from
omarchy's themes, MIT). Use one anywhere pywal works:

```sh
wal --theme ~/src/hyprahaan/scripts/palettes/rose-pine.json
```

`scripts/palette.sh` is the fan-out that pushes a palette to Hyprland borders,
kitty, cava, GTK light/dark, browsers and every Quickshell surface. Take it if
they want one command to recolour everything; read its header first, since it
names every consumer it touches.

### Recipe E: EVE, the assistant

EVE's interface is part of the shell (`shell/Jarvis*.qml`), so take Recipe A
first. Then:

```sh
cp -a ~/src/hyprahaan/jarvis ~/.config/jarvis && mkdir -p ~/EVE
```

Tell the user to install the `jarvis/` packages and one AI themselves: Claude
Code (`curl -fsSL https://claude.ai/install.sh | bash`, or their preferred
method, then run `claude` once to log in), Codex, Gemini (`agy`) or OpenCode.
EVE says `No AI selected` with none installed, and `Not logged in` until they
have logged in.

Binds: `SUPER+SPACE` → `qs -p ~/.config/shell ipc call jarvis fresh`; see
`hypr/hyprland.lua` for the rest (`open`, `voice`, `peek`, `selection`).
`install.sh --only eve` does the same deploy and runs the policy self-test.
EVE's tools run scripts too (`power-profile.sh`, `nightlight.sh`,
`screenrecord.sh`, `wallpapers.sh`, `system-update.sh`, …), so `scripts/` has
to be installed here as well. Recipe A already did that, so run
`check-pieces.sh` to confirm.

### Recipe F: a single app config

`kitty/`, `nvim/` (LazyVim; plugins restore from `lazy-lock.json` on first
launch), `btop/`, `cava/`, `fastfetch/`, `starship/`, `gtk-3.0/`, `gtk-4.0/`,
`shellrc/` are self-contained. Copy the one directory. Two catches:

- `kitty.conf` ends with `include ~/.cache/wal/colors-kitty.conf`; without
  pywal, remove that line or run `wal` once. `cava`'s colours are rewritten by
  `palette.sh`, so on its own it keeps whatever gradient it shipped with.
- A few mirrored files carry `/home/USER/` placeholder paths (e.g.
  `neofetch/config.conf`); rewrite them:
  `sed -i "s#/home/[A-Za-z0-9_.-]\+/#$HOME/#g" <file>`.

### Recipe G: a fork with their own changes

Fork the repo, change it, and point the installer at the fork:

```sh
curl -fsSL https://raw.githubusercontent.com/<them>/dotfiles/main/install/bootstrap.sh \
  | HYPRAHAAN_REPO=https://github.com/<them>/dotfiles.git bash
```

(`HYPRAHAAN_BRANCH` and `HYPRAHAAN_DEST` also exist.) To change what gets
installed, edit `install/packages/*.txt`: one package per line, `aur:` prefix
for AUR, comments allowed. Test with `--dry-run` before a real run;
`install/tests/vm/` runs the whole thing in a throwaway QEMU guest.

---

## Rules for agents working in this repo

These are the mistakes this codebase has already paid for. Each one is commented
at the line it protects.

- **Detach anything long-lived** launched from a Quickshell `Process` or
  hypridle: `setsid <cmd> </dev/null >/dev/null 2>&1 &`. Both the `setsid`
  and the redirects matter. The parent closes the pipe's read end when the
  command returns, and an attached child dies of SIGPIPE on its next write.
- **`hyprctl dispatch` takes a Lua expression** on Hyprland ≥ 0.55. The old
  positional form parses as nothing and no-ops without an error.
  `hyprctl keyword` is gone; use `hyprctl eval`.
- **Never `pkill` the lock screen** (see Recipe B).
- **Never `producer | grep -q` under `set -o pipefail`.** `grep -q` exits early,
  the producer gets SIGPIPE, and the pipeline reports failure on a match. Use
  `grep -c` or capture output first.
- **Nothing machine-specific in a config.** Monitor names, touchpad names, LED
  paths, PCI addresses belong in the generated `~/.config/scripts/hardware.env`,
  with a fallback that works when it is absent.
- **Don't test with injected system keys.** `Ctrl+Alt+F<n>` switches VTs; some
  key combos power the machine off. Test binds on ordinary combos.
- **`pkill -f` / `pgrep -f` match their own command line** when run inline
  from a shell. Match the process name or a recorded pid.
- **Never install packages.** Work out what is needed, check with `pacman -T`,
  and give the user the commands and the reason for each. This covers
  `pacman`, AUR helpers, `flatpak`, `pip`, language installers, the Claude Code
  installer, and running `bootstrap.sh`/`install.sh` for real.
- **Every piece brings `scripts/`.** Never install `shell/`, `lockscreen/`,
  `hypr/` or `jarvis/` without the whole `scripts/` directory, executable,
  and run `check-pieces.sh` before reporting the job done (see Path 2).
- **Don't run `scripts/backup_configs.sh`.** It is the author's tool for
  publishing their own machine to this repo, not part of the desktop, and it
  writes into `~/.config/dotfiles`.
- **Comments are the design record.** Most non-obvious lines carry the failure
  or measurement that produced them. Read them before changing the line, keep
  them when editing, and add the same kind when writing new code.
- **Edit the live copy or the source, and know which.** Installed files under
  `~/.config` are copies, not symlinks into this clone. Editing the clone does
  nothing until it is copied over and the component reloaded.

## Recovery

Hyprland won't start: `Ctrl+Alt+F2`, log in, then

```sh
cat ~/.cache/hyprland/hyprlandCrashReport*.txt
lua5.4 ~/.config/dotfiles/install/lib/luastub.lua ~/.config/hypr/hyprland.lua
hyprctl configerrors        # from inside a running session
```

If `SUPER+Q`/`R`/`M` are the only working keys, the config aborted partway and
Hyprland fell back to emergency binds; the parse check names the line. Restore
anything the installer replaced from `~/.config-backup-<timestamp>/`.
