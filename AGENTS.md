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

If they are unsure, ask: *"Is this a fresh Arch install you want to turn into
this desktop, or an existing setup you want to borrow pieces for?"* Path 1
overwrites `~/.config` directories (with backups); Path 2 should never do that
without asking.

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
| `scripts/` | The glue every keybind and panel button shells out to; `palettes/` holds the 23 colour schemes; `ui.conf`, `window.conf`, `keybinds.conf` are user preferences | `~/.config/scripts/` |
| `install/` | The installer: `bootstrap.sh` (the one line), `install.sh` (phases), `packages/*.txt` (manifests), `system/` (`/etc` files), `templates/` (pywal templates, small configs) | — |
| `kitty/ cava/ btop/ fastfetch/ nvim/ gtk-*/ starship/ …` | Ordinary app configs, independent of everything else | `~/.config/<name>/` |
| `shellrc/` | `.zshrc`, `.bashrc`, `.vimrc` | `~/` |
| `webapps/` | `chromium --app=` launchers and their icons | `~/.local/share/applications/`, `~/.local/share/icons/webapps/` |
| `wallpapers/` | Wallpapers, flat and per-palette subfolders | `~/Pictures/wallpapers/` |
| `state/` | The source machine's chosen wallpaper and dock pins, used as first-run defaults | read by the installer |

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
4. Roughly **37 GB free** and **about an hour**, most of it AUR builds.

### Run it

```sh
curl -fsSL https://raw.githubusercontent.com/ahaan-shah/dotfiles/main/install/bootstrap.sh | bash
```

`bootstrap.sh` checks Arch/non-root/sudo/network, installs `git` if missing,
clones this repo to `~/.config/dotfiles`, and execs `install/install.sh`. It
asks for the sudo password once, then shows three numbered lists (AUR packages,
web apps, extras) to exclude from, e.g. `2 5-7`, `a` for all, Enter for none.
After that it needs nobody. Reboot when it finishes and log in at the greeter.

Flags pass through with `bash -s -- <flags>`:

| Flag | Effect |
|---|---|
| `--interactive` | Ask at every decision instead of taking defaults |
| `--yes` | Ask nothing, not even the three lists |
| `--no-aur` / `--no-webapps` / `--no-extras` | Exclude a whole list in advance |
| `--with-aur` / `--with-webapps` / `--with-extras` | Exclude nothing from that list |

**If the person (or you) wants to read before running**, which is the better
habit:

```sh
git clone https://github.com/ahaan-shah/dotfiles.git ~/.config/dotfiles
~/.config/dotfiles/install/install.sh --dry-run    # prints every package, copy, sudo call and service; changes nothing
~/.config/dotfiles/install/install.sh --list       # the phases
~/.config/dotfiles/install/install.sh              # the real run
```

### The phases

`preflight packages configs hardware nvidia apps tools eve usersystemd system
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
| EVE / Claude Code | Run `claude` in a terminal and log in. Until then EVE's card says `Not logged in` |
| Fingerprints | `~/.config/dotfiles/install/install.sh --only fingerprint`, at the sensor |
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

Each script's own programs (`grim`, `slurp`, `gpu-screen-recorder`,
`tesseract`, `hyprsunset`, `firewalld`, `fprintd`, `voxtype`…) are listed in
`install/packages/*.txt`, with a comment naming which script uses each. A
script whose program is absent fails when its button is pressed and breaks
nothing else, so those can follow the person's interest. The scripts themselves
cannot be skipped.

**Then check before you call it done.** Save this as `check-pieces.sh` outside
the clone and run it with the clone's path. It looks at what is installed in
`~/.config`, finds every file of `scripts/` those pieces name, follows
script-to-script calls until nothing new turns up, and reports anything missing
or not executable. Exit status 0 means nothing is missing:

```bash
#!/usr/bin/env bash
# usage: check-pieces.sh <path-to-clone>
# For every piece installed in ~/.config (hypr, shell, lockscreen, jarvis,
# scripts), finds the files of the clone's scripts/ it names, follows
# script-to-script calls until nothing new turns up, and reports what is
# missing from ~/.config/scripts or not executable there.
set -u
SRC="${1:?usage: $0 <path-to-clone>}"; C="$HOME/.config"
mapfile -t names < <(ls "$SRC/scripts" | grep -vx palettes)
scan=(); for d in hypr shell lockscreen jarvis; do [ -d "$C/$d" ] && scan+=("$C/$d"); done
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
for n in "${need[@]}"; do
    f="$C/scripts/$n"
    if [ ! -e "$f" ]; then echo "MISSING   ~/.config/scripts/$n"; bad=$((bad+1))
    elif [ -x "$SRC/scripts/$n" ] && [ ! -x "$f" ]; then echo "NOT EXEC  ~/.config/scripts/$n"; bad=$((bad+1)); fi
done
[ -d "$C/shell" ] && [ ! -d "$C/scripts/palettes" ] && { echo "MISSING   ~/.config/scripts/palettes/"; bad=$((bad+1)); }
echo "${#need[@]} scripts needed, $bad problem(s)"
[ "$bad" = 0 ]
```

```sh
bash check-pieces.sh ~/src/hyprahaan
# 48 scripts needed, 0 problem(s)
```

It errs toward listing too much, because a comment that mentions a script counts as
a reference. That is the safe direction: an extra script costs a few KB.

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
jarvis/ (EVE) ──needs──▶ shell/ (its UI lives in shell/Jarvis*.qml) + the `claude` CLI
scripts/palette.sh + palettes/ ──writes──▶ ~/.cache/wal/  (everything above follows)
```

Everything that reads `~/.cache/wal` or a preference file has hard-coded
fallbacks, so a missing file gives default colours or default settings, not a
crash. Missing *scripts* are different: a panel button that shells out to an
absent script silently does nothing.

### Recipe A: the shell (bar, dock, launcher, panels) on your own Hyprland config

The most common ask. Needs Hyprland 0.57+ and Quickshell 0.3.

1. **Packages** (the subset of `install/packages/10-core.txt` the shell uses):

   ```sh
   sudo pacman -S --needed quickshell qt6-wayland qt5-wayland qt6-imageformats \
     socat jq python inotify-tools wl-clipboard fd fzf libqalculate poppler \
     libnotify glib2 papirus-icon-theme pipewire wireplumber libpulse \
     networkmanager bluez bluez-utils upower brightnessctl playerctl \
     grim slurp hyprsunset
   yay -S python-pywal        # AUR, not in the repos
   ```

   Fonts are in `install/packages/30-fonts.txt`; without them text falls back
   to whatever fontconfig picks. Each line in the manifests has a comment
   naming what uses it, so read them to trim further.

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
   cp -a ~/src/hyprahaan/wallpapers ~/Pictures/wallpapers      # or use their own
   mkdir -p ~/.local/state/hyprahaan
   echo "$HOME/Pictures/wallpapers/<image>" > ~/.local/state/hyprahaan/wallpaper
   wal -i "$(cat ~/.local/state/hyprahaan/wallpaper)" -n -q
   ~/.config/scripts/palette.sh apply tokyo-night   # optional; `palette.sh list` shows them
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

```sh
sudo pacman -S --needed quickshell kbd hypridle     # kbd ships /etc/pam.d/vlock, which the password box authenticates against
sudo pacman -S --needed fprintd                     # optional: fingerprint unlock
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

Install `scripts/` with it (see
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
curl -fsSL https://claude.ai/install.sh | bash      # Claude Code CLI, or their preferred install method; then run `claude` once to log in
```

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
