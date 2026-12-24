# install/AGENTS.md

How an AI coding agent (Claude Code, Codex, OpenCode, anything that reads
`AGENTS.md`) takes someone from a blank disk to this desktop, or takes pieces
of it onto a system they already have. Read this whole file before giving the
first instruction. It is written so that "set this machine up" is all the
person has to say.

The rest of the documentation, read on demand:

| File | When |
|---|---|
| `install/README.md` | Every phase in depth, the package lists, hardware detection, NVIDIA, hibernation, what the installer refuses to do. Read it before you explain or repair any phase |
| `../AGENTS.md` (repo root) | **Pieces only:** the per-piece recipes, the package tables and `check-pieces.sh`. Path B below hands over to it |
| `../README.md` | What the desktop is, for the person. Not needed to install it |
| `install.sh --dry-run` | The truth. It prints every package, copy, `sudo` call and service a real run would touch |

---

## First, find out where you are

Ask, or work it out, before anything else. The answers decide everything below.

1. **Whole desktop or pieces?** "Is this a fresh Arch install you want to turn
   into this desktop, or an existing setup you want to take parts of?"
   Whole desktop is [Path A](#path-a--the-whole-desktop). Pieces is
   [Path B](#path-b--pieces-on-an-existing-system).
2. **Where are you running?**
   - **On another device** (a phone, another computer) while the target is
     still a USB stick or a TTY: you guide, the person types. Most of Path A
     starts this way, because there is no agent on a machine that has no OS.
   - **On the target, on its TTY** (the person installed your CLI on a minimal
     Arch before anything else): you can read files, run dry runs and read logs,
     but the person runs anything that installs software or needs `sudo`.
   - **On the target, inside the finished desktop:** for repairs, re-running a
     phase, or Path B.
3. **What do they have?** `cat /etc/arch-release`, `uname -r`,
   `pacman -Q hyprland quickshell 2>/dev/null`, `ls ~/.config`, free disk space
   (`df -h /`). All read-only.

### Who runs what

**You never install software, and you never run anything as root.** That
covers `pacman -S`, AUR helpers, `flatpak install`, `pip install`, the Claude
Code installer, `bootstrap.sh`, and any real (not `--dry-run`) run of
`install.sh`, including `--only <phase>`. Those need the person's password and
a terminal, and they change the machine; they are the person's to run. Your job
is to say exactly what to run, why, and what it will do, then read what came
back.

**Where they run it.** Short, non-interactive commands can go through your
CLI (in Claude Code, `! <command>` at the prompt puts the output in the
conversation). **The installer cannot.** `bootstrap.sh` and `install.sh` are
full-screen and ask for the sudo password, and a command an agent CLI runs has no
terminal: measured in Claude Code, `/dev/tty` cannot be opened, so nothing starts. The person runs the
installer **in a real terminal**: on a bare machine, a second TTY
(`Ctrl+Alt+F3`, log in; you keep running on the first, `Ctrl+Alt+F1` to come
back), or by quitting your CLI, running it, and resuming the conversation
afterwards (`claude --continue`). Then you read the log it leaves.

Read-only commands are yours to run: `install.sh --dry-run`, `--list`,
`--help`, `pacman -Q`, `pacman -T`, `pacman -Si`, reading the install log,
`hyprctl` queries, the offline Lua parse check.

---

## Path A — the whole desktop

### A0. Before wiping a machine that has data on it

The installer rebuilds the desktop, **not the person's data**. If this is a
reinstall of a machine they used, have them copy these somewhere off the disk
first. None of it is in this repo, on purpose:

| What | Where |
|---|---|
| Tasks, reminders, Notes pad, Gita progress, dock pins, wallpaper choice | `~/.local/state/hyprahaan/` (`todos.json`, `reminders.json`, `notes.md`, `gita.json`, `dock-pins.json`, `wallpaper`) |
| EVE's conversations | `~/.claude/projects/` (the folders whose names end in `EVE`) and `~/EVE/` |
| Their own preferences, if they changed any since the last mirror | `~/.config/scripts/ui.conf`, `window.conf`, `keybinds.conf` |
| SSH and GPG keys, git identity | `~/.ssh/`, `~/.gnupg/`, `~/.gitconfig` |
| Browser profiles, if not synced to an account | the browser's own directory under `~/.config` or `~/.zen` |
| **Any git repo with no remote** | wherever they keep code. A local-only repo exists nowhere else. Ask them to list theirs |
| Documents, pictures, downloads | their home folders |

Also confirm the public repo is current: the one-line install clones whatever is
on GitHub, so changes made on the old machine since its last mirror are not in
it. If the old machine still boots, mirror it first (that is the owner's own
step; see the last rule at the bottom).

### A1. Install Arch

With `archinstall` from the Arch ISO:

| Choice | Pick |
|---|---|
| Profile | **minimal**. No desktop profile; the installer brings its own |
| User | a normal user, **with sudo** |
| Network | anything; NetworkManager is simplest, since the desktop uses it |
| Filesystem | ext4 (the default) works. Choose **btrfs** only if they want system snapshots: the `snapshots` phase needs a btrfs root and skips itself otherwise |
| Bootloader | any. The only phase that edits it (`hibernation`) handles UKI, Limine, systemd-boot and GRUB, and asks first |
| Disk | about 35 GB free for everything (it uses about 30), more for their own files |

Reboot, remove the USB, log in **on the TTY as that user** (not root).

### A2. Network on the TTY

`ping -c1 archlinux.org`. If there is no network on Wi-Fi:
`nmcli device wifi connect "<ssid>" --ask` (NetworkManager), or `iwctl` if
they picked iwd.

### A3. Optional: put an agent on the machine now

If they want you on the target during the install rather than on another
device, they can install an agent CLI on the TTY first (remember the installer
itself still runs on a second TTY, see [Who runs what](#who-runs-what)). For
Claude Code:

```sh
curl -fsSL https://claude.ai/install.sh | bash
```

then run `claude` and log in. It is also a row of the installer's Apps list, so nothing
is lost. Without a browser on the TTY, the login prints a link to open
on another device.

### A4. The one line (the person runs it)

```sh
curl -fsSL https://raw.githubusercontent.com/ahaan-shah/dotfiles/main/install/bootstrap.sh | bash
```

Before they run it, say what will happen:

1. `bootstrap.sh` checks Arch, not-root, sudo and network, installs `git` if
   needed, clones the repo to `~/.config/dotfiles`, and starts
   `install/install.sh`.
2. The first page checks the machine and asks for the **sudo password** (on a machine
   without `git`, `bootstrap.sh` has asked once already, to install it).
3. The second is **What to install**: Apps and Features, everything checked. Enter opens a
   list, space unchecks, Tab goes to Install. Help them choose: `install/README.md` →
   Packages says what leaving something out changes, and `install/packages/apps.txt` says
   what each row is made of.
4. Then it needs nobody for **about half an hour** on a fast connection. `l` shows the log, Ctrl+C asks whether to
   stop; starting it again carries on.
5. With a fingerprint reader it ends by enrolling a finger, which they can skip.
6. The last page says what did not install and which checks failed, and offers the
   reboot. **Read that page with them**, and the log if it names anything.

Flags go after `bash -s --`, e.g. `... | bash -s -- --plain`:

| Flag | Effect |
|---|---|
| `--plain` | plain text instead of the screens, asking at every decision |
| `--yes` | plain text, ask nothing and take every default |
| `--no-apps` / `--all-apps` | leave out the whole Apps list / nothing from it |

The careful version, which you can partly run yourself if you are on the target:

```sh
git clone https://github.com/ahaan-shah/dotfiles.git ~/.config/dotfiles
~/.config/dotfiles/install/install.sh --dry-run   # you may run this; it changes nothing
~/.config/dotfiles/install/install.sh             # the person runs this
```

A fork installs the same way with `HYPRAHAAN_REPO=<their clone URL>` in front
of `bash` (`HYPRAHAAN_BRANCH`, `HYPRAHAAN_DEST` also exist).

### A5. The phases, in order

`preflight packages configs hardware apps nvidia tools eve usersystemd system
network virt theming hibernation snapshots fingerprint verify`
(`install.sh --list` is authoritative). One line each is in
`install/README.md` → "What the phases do".

- Re-running is supported: the installer is idempotent, and a re-run is the
  normal way to finish a half-done install.
- `--only <phase>` runs one phase, `--skip <phase>` drops one (repeatable),
  `--no-root` skips everything that writes outside `$HOME`.
- A phase after `configs` that fails costs only itself: the run carries on,
  names it at the end and exits non-zero.

### A6. If something failed

1. Read the log: `~/.local/state/hyprahaan/install.log`, everything the last run
   printed. A `--plain` or `--yes` run leaves `/tmp/hyprahaan-install-<timestamp>.log`
   instead, which a reboot clears. The failing
   phase's section names the command.
2. Read that phase's section of `install/README.md`, then the phase itself in
   `install.sh` (`phase_<name>()`). Its comments say why each step exists.
3. Fix the cause (a package name that moved, a network blip, a full disk), or
   tell the person what to install, then have them run
   `install.sh --only <phase>`.
4. Overwritten files are in `~/.config-backup-<timestamp>/`; `/etc` files
   have a `.bak-<timestamp>` sibling.

**Refusals are not failures.** `nvidia` refuses machines that are not an
iGPU + NVIDIA hybrid in the shape it supports, `snapshots` skips a non-btrfs
root, `hibernation` refuses Secure Boot lockdown or an unknown bootloader. Each
prints its reason. Explain it; do not work around it. The NVIDIA refusals in
particular exist because the alternative was a black screen
(`install/README.md` → NVIDIA).

### A7. After the reboot

They log in at the greeter. Then, in this order:

| Step | How |
|---|---|
| Confirm the install | they run `~/.config/dotfiles/install/install.sh --only verify` and you read its output with them |
| EVE | Claude Code: run `claude` once and log in. Codex, Gemini, OpenCode: Settings, AI, Agent. With none installed she says so and stays off |
| Fingerprints | Settings, Security, Fingerprints, if skipped earlier or for more than one |
| Wi-Fi | the bar's Wi-Fi panel, or `nmcli`. Passwords never travel |
| Restore their data | copy back what A0 saved: `~/.local/state/hyprahaan/` files with the shell stopped (`SUPER+K`), EVE's folders, keys, repos |
| Git, SSH, browser logins | theirs to set up |
| Apps from their own repos | some launchers or dock pins name programs built from the owner's own repos, in no package; the run listed them as dropped. Rebuild them from those repos if wanted |
| Title bars | off on a fresh install by design: `~/.config/scripts/hyprbars.sh on --persist` turns them on |
| Neovim | first launch restores plugins from `lazy-lock.json`; let it finish |

Customising after that: the settings menu (`SUPER+Return`) covers palettes,
wallpapers, monitors, keybinds, window look, bar, dock, notifications, EVE and
default apps. Files, when needed, are the live copies in `~/.config/<piece>/`.
Reloading is in the root `AGENTS.md` → "Customising after a full install".

### A8. Over an existing desktop (KDE, GNOME, another Hyprland setup)

Path A also works on an Arch system that already has a desktop: the installer
checks only for Arch, not for an empty machine. Before they run it, tell them
what changes, and check each item with them:

- **It does a full system upgrade** (`pacman -Syu`) before installing, as any
  Arch install must. Old kernels and drivers get updated. Recommend a reboot
  first if the machine has not been updated in a while, so a failure is easy
  to place.
- **Configs are replaced, with backups.** Every `~/.config` directory it ships
  (`hypr`, `kitty`, `nvim`, `btop`, …) is copied to
  `~/.config-backup-<timestamp>/` first. An existing Hyprland setup in
  hyprlang (`hyprland.conf`) stops being read: this one is `hyprland.lua`.
  Ask whether anything in their current configs must be carried over, and note
  it before the run.
- **The login screen.** If SDDM, GDM, LightDM, LXDM or ly is enabled, the
  `system` phase does **not** enable greetd: it warns and leaves theirs. Their
  old login manager then lists Hyprland as a session, which is fine. To use this
  desktop's greeter instead, they disable theirs and re-run
  `install.sh --only system`.
- **Their old desktop stays installed.** It is not removed, and it remains a
  session at login. Inside Hyprland, two things from it can fight this one:
  a **notification daemon** (Plasma's, mako, dunst, swaync: two daemons fight
  over the D-Bus name; stop theirs from autostarting under Hyprland) and a
  **bar or dock** they autostarted in their old Hyprland config (it is gone
  with that config). Portals: KDE's and GNOME's portal backends can coexist
  with `xdg-desktop-portal-hyprland`; if screen sharing or file pickers
  misbehave, check `~/.config/xdg-desktop-portal/` for their old preferences.
- **Network:** the `network` phase sets NetworkManager to the `iwd` backend
  and enables firewalld. Saved Wi-Fi in NetworkManager carries over. If they
  ran a different firewall (ufw), two firewalls is a conflict: ask first, and
  skip with `--skip network` if they want to keep theirs.
- **Their documents are untouched.** The installer writes `~/.config`, a few
  places under `~/.local` (launchers, icons, its own state) and `/etc` files
  (each with a `.bak` sibling). `install.sh --dry-run` lists every one; read
  it with them if they are unsure.

Then it is the same run as on a fresh machine: A4 onwards. Afterwards, they log
in to the **Hyprland** session (pick it at their login manager if theirs is
still the one in charge).

---

## Path B — pieces on an existing system

Everything for this is in the **root `AGENTS.md`, Path 2**: what each piece
needs, recipes A to G (the shell, the lock screen, the Hyprland config, the
colours, EVE, a single app config, a fork), the package tables, and
`check-pieces.sh`, which reports missing scripts and packages and changes
nothing. Follow it. The points that matter most:

- **Every piece brings the whole `scripts/` directory**, executable. The shell,
  the lock screen, `hyprland.lua` and EVE all shell out to it, the scripts call
  each other, and nothing reports a missing one: the button just does nothing.
- **Back up before replacing** any directory, and show the plan before copying.
- **Packages: work them out and hand the commands over.** `pacman -T <list>`
  shows what is missing.
- **Install to the fixed paths**: `~/.config/shell`, `~/.config/lockscreen`,
  `~/.config/scripts`, `~/.config/jarvis`. The pieces refer to each other there.
- **Never copy the whole `hypr/` directory**: copy `hyprland.lua` and
  `hypridle.conf`, and recreate the colour link
  (`ln -sfn ~/.cache/wal/colors-hyprland.lua ~/.config/hypr/colors-hyprland.lua`).
- One phase of the installer can stand in for one piece:
  `install.sh --dry-run --only <phase>` shows what it would do. But `configs`
  deploys every config directory at once, so for a single piece copy by hand.
- Finish with `check-pieces.sh`, and call it done only when it exits 0.

---

## Rules

These are failures this desktop has already paid for. Each is commented at the
line it protects.

- **The person installs software and runs anything with `sudo`.** You prepare,
  explain and read the results.
- **Never `pkill` the lock screen.** A session lock that dies without unlocking
  leaves the compositor locked with nothing to unlock it; recovery is from a TTY.
- **`hyprctl dispatch` takes a Lua expression** on Hyprland 0.55 and later:
  `hyprctl dispatch "hl.dsp.focus({ workspace = 3 })"`. The old positional form
  silently does nothing. `hyprctl keyword` is gone; use `hyprctl eval`.
- **Validate `hyprland.lua` before reloading it:**
  `lua5.4 ~/.config/dotfiles/install/lib/luastub.lua ~/.config/hypr/hyprland.lua`.
  An error partway through drops every bind after it.
- **Nothing machine-specific in a config.** Monitors, touchpad, LEDs, GPU
  addresses belong in the generated `~/.config/scripts/hardware.env`
  (`install.sh --only hardware`).
- **Detach anything long-lived** started from the shell or hypridle:
  `setsid <cmd> </dev/null >/dev/null 2>&1 &`.
- **Don't test with system key combos.** `Ctrl+Alt+F<n>` switches virtual
  terminals, and an injected system key has powered a machine off.
- **`pkill -f` / `pgrep -f` match their own command line** when run from a
  shell. Match the process name or a pid.
- **Never run `scripts/backup_configs.sh`, and never write to
  `~/.config/dotfiles/` except by `git pull`.** That script publishes the
  owner's live machine to the public repo. It is the owner's decision, made by
  the owner.

## Recovery

Hyprland will not start: `Ctrl+Alt+F2`, log in, then

```sh
cat ~/.cache/hyprland/hyprlandCrashReport*.txt
lua5.4 ~/.config/dotfiles/install/lib/luastub.lua ~/.config/hypr/hyprland.lua
hyprctl configerrors        # from inside a running session
```

If `SUPER+Q`, `R` and `M` are the only working keys, the config aborted partway
and Hyprland fell back to emergency binds; the parse check names the line.
Anything the installer replaced is in `~/.config-backup-<timestamp>/`.
