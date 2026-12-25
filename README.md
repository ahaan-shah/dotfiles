# hyprahaan

A whole desktop for Arch and Hyprland: bar, dock, launcher, panels, lock screen and an AI assistant, all matching, all one line away.

I spent way too many late nights getting this exactly right, so you don't have to. Install the whole thing, or just steal the parts you like. I won't tell anyone.

## Preview

<a href="docs/preview/desktop.webp"><img src="docs/preview/desktop.webp" alt="The whole desktop on an empty workspace: the bar, and EVE answering from the island" width="100%"></a>

Everything below is one workspace, one wallpaper, one shell. Click any of them for the full-size shot.

**The panels**, from the top right of the bar:

<table>
  <tr>
    <td align="center" valign="top"><a href="docs/preview/agents.webp"><img src="docs/preview/agents.webp" alt="Agents panel: usage limits per account and tokens by model" width="170"></a><br><sub>Agents</sub></td>
    <td align="center" valign="top"><a href="docs/preview/battery.webp"><img src="docs/preview/battery.webp" alt="Battery panel: charge history, health and power profiles" width="170"></a><br><sub>Battery</sub></td>
    <td align="center" valign="top"><a href="docs/preview/wifi.webp"><img src="docs/preview/wifi.webp" alt="Wi-Fi panel: latency, throughput and a radar of networks" width="170"></a><br><sub>Wi-Fi</sub></td>
    <td align="center" valign="top"><a href="docs/preview/bluetooth.webp"><img src="docs/preview/bluetooth.webp" alt="Bluetooth panel: saved and nearby devices" width="170"></a><br><sub>Bluetooth</sub></td>
    <td align="center" valign="top"><a href="docs/preview/tailscale.webp"><img src="docs/preview/tailscale.webp" alt="Tailscale panel: your devices and who is online" width="170"></a><br><sub>Tailscale</sub></td>
  </tr>
</table>

**The island**, which is what the clock turns into:

<table>
  <tr>
    <td align="center" valign="top"><a href="docs/preview/tasks.webp"><img src="docs/preview/tasks.webp" alt="Tasks dropping out of the clock, with due dates and priority dots" width="300"></a><br><sub>Tasks · <code>SUPER+SHIFT+T</code></sub></td>
    <td align="center" valign="top"><a href="docs/preview/reminders.webp"><img src="docs/preview/reminders.webp" alt="Reminders, each with its time and how long until it fires" width="300"></a><br><sub>Reminders · <code>SUPER+SHIFT+R</code></sub></td>
  </tr>
  <tr>
    <td align="center" valign="top"><a href="docs/preview/calendar.webp"><img src="docs/preview/calendar.webp" alt="Calendar month view with a year progress bar" width="200"></a><br><sub>Calendar · <code>SUPER+SHIFT+C</code></sub></td>
    <td align="center" valign="top"><a href="docs/preview/gita.webp"><img src="docs/preview/gita.webp" alt="Bhagavad Gita reader showing a verse, its transliteration and translation" width="300"></a><br><sub>Bhagavad Gita · <code>SUPER+SHIFT+G</code></sub></td>
  </tr>
</table>

**EVE**, `SUPER+SPACE`, and **the dock** along the bottom:

<p align="center">
  <a href="docs/preview/eve.webp"><img src="docs/preview/eve.webp" alt="EVE's prompt: What should I do?" width="320"></a>
  <br>
  <a href="docs/preview/dock.webp"><img src="docs/preview/dock.webp" alt="The dock with pinned apps and the Downloads drawer" width="520"></a>
</p>

**Made for:** Arch Linux (a minimal `archinstall`), Hyprland 0.57 and Quickshell 0.3. It's built and lived in daily on a laptop with Intel graphics plus an NVIDIA GPU, at 2880×1620 and 2× scale, but the installer detects your hardware rather than assuming mine, so a single-GPU machine or a desktop is fine too.

```sh
curl -fsSL https://raw.githubusercontent.com/ahaan-shah/dotfiles/main/install/bootstrap.sh | bash
```

Run that from the TTY after a fresh minimal `archinstall`. The details are in [Installing it](#installing-it-its-one-line-i-swear) further down.

## Okay but what is it

Everything you look at is one [Quickshell](https://quickshell.org) app, `shell/`: bar, dock, launcher, panels, notifications, all of it. Same colours, same font, same brain. The lock screen is a second little app that only shows up when you need it. That's the whole trick. I promise it's less scary than the repo size makes it look.

### The island

The clock at the top of the screen is not just a clock. I know. It got ambitious. It grows downward and turns into whatever you asked for:

- **Calendar**, `SUPER+SHIFT+C`
- **Todo**, `SUPER+SHIFT+T`, with urgent and important flags and due dates
- **Reminders**, `SUPER+SHIFT+R`. You tell it when, it drops down and swings a tiny bell at you
- **Music**, `SUPER+SHIFT+M`
- **Notifications**, `SUPER+SHIFT+N`. They drop out of the island instead of ambushing you from a corner
- **The Bhagavad Gita**, `SUPER+SHIFT+G`. A full reader, with synonyms and purports.

### The panels

Click the top right of the bar, and everything's right there:

- **Wi-Fi**, **Bluetooth** and **audio**, with per-device switching
- **Power**: battery health, time left, and Saver / Balanced / Perf
- **Display**: brightness, night light, scale, monitors
- **Agents**: this one's my favourite. It shows up when Claude Code or Codex is running, with usage limits for each account and tokens per model. You get to watch your weekly limit disappear in real time, which is either really useful or really sad, depending on the week

### EVE

There's an assistant living in your desktop. Her name's EVE, she's Claude in a little popup, and she's genuinely very nice.

- `SUPER+SPACE` starts a new chat, `SUPER+ALT+SPACE` picks the last one back up
- `SUPER+A` lets you just talk to her
- `SUPER+ALT+E` sends her whatever text you've selected

### Your windows, three ways

`SUPER+SHIFT+L` steps the whole desktop through **tiling**, **scrolling** and **floating**, windows already on screen included. Pick a personality. Change it at lunch.

### The launcher

`ALT+S` for apps, `ALT+F` for files, `SUPER+V` for clipboard history, `SUPER+.` for emoji. There's a calculator in there too. It's small, it's fast, it doesn't make a big thing of it.

### The settings menu

`SUPER+Return`. This is the part where you never have to open a config file again, unless you like that. No judgment. I obviously like that.

- **Theme**: 31 palettes that recolour everything live, plus GTK, icons and fonts. Or pick Pywal and let your wallpaper choose the colours. Wallpapers are yours to bring: drop them in `~/Pictures/wallpapers`, or in a palette's own folder in there
- **Setup**: monitors, every keybind (remap them right there), window rules, bar, dock, notifications, EVE, default apps
- **Install / Remove**: packages, AUR and web apps, fuzzy-searched
- **Tools**: screenshots, screen recording, colour picker, OCR, voice typing
- **Security**: firewall, fingerprints, password
- **System**: power menu, power profiles, and About, which draws a spinning sigil out of your actual hardware stats. Does it need to? No. Is it staying? Yes

### And the little stuff

- **Voice typing**, `CTRL+.`, runs locally
- **Screen recording**, `SUPER+Print`
- **A dock** with pins, previews and a Downloads drawer
- **A lock screen** with fingerprint unlock, which also blocks new USB devices while you're away
- **An Alt+Tab switcher**, because of course
- **VMs that work** out of the box with QEMU/KVM and virt-manager

## Installing it (it's one line, I swear)

1. Install Arch with `archinstall`. Pick the **minimal** profile, give your user sudo, any network option is fine.
2. Reboot and log in on the TTY as that user.
3. Run this:

```sh
curl -fsSL https://raw.githubusercontent.com/ahaan-shah/dotfiles/main/install/bootstrap.sh | bash
```

It opens a little installer: your sudo password, then one page with two lists, **Apps** and **Features**. Everything starts checked, so uncheck what you don't want and press Install. Then it's on its own. Go get a sandwich: with everything checked it takes **about half an hour** on a fast connection and **about 30 GB of disk**, because AUR builds are gonna AUR build. Got a fingerprint reader? It wants a finger at the end. Then press Reboot, log in at the greeter, and hey, look at you.

One option, if you're the careful type. I respect that. I wish I was.

```sh
curl -fsSL https://raw.githubusercontent.com/ahaan-shah/dotfiles/main/install/bootstrap.sh | bash -s -- --plain    # plain text, asks at every decision
```

Don't trust a stranger's curl pipe? Good! Great instinct, honestly. Clone it and read what it would do first:

```sh
git clone https://github.com/ahaan-shah/dotfiles.git ~/.config/dotfiles
~/.config/dotfiles/install/install.sh --preview    # click through the installer, installs nothing
~/.config/dotfiles/install/install.sh --dry-run    # prints every package, copy and service, changes nothing
~/.config/dotfiles/install/install.sh --list       # the phases
~/.config/dotfiles/install/install.sh --only hardware    # re-run just one
```

### A few things only you can do

I can hand you a whole desktop, but some things have to be yours:

- **EVE**: she runs on Claude Code, Codex, Gemini or OpenCode, whichever you kept. For Claude, run `claude` in a terminal and log in. That's it, she'll take it from there. Kept none? She stays off and tells you why.
- **More fingers**: the installer adds one. The rest go in Settings, Security, Fingerprints.
- **Wi-Fi, browser logins, git identity, SSH keys**: yours, and never in this repo.

### Real talk

I ran this start to finish in VMs from a bare `archinstall`, on two different setups, and it came out clean both times. But a VM isn't your laptop. NVIDIA, fingerprint readers, real Wi-Fi and waking a real GPU from sleep haven't been through a fresh install yet. They work here on my machine, and the installer detects your hardware instead of assuming it's mine, but if something goes sideways, that's the first place I'd look. [install/README.md](install/README.md) has everything: every phase, what it won't touch, and what to do when things break.

If Hyprland ever refuses to start, don't panic. I did that part for you already. `Ctrl+Alt+F2`, then:

```sh
cat ~/.cache/hyprland/hyprlandCrashReport*.txt
lua5.4 ~/.config/dotfiles/install/lib/luastub.lua ~/.config/hypr/hyprland.lua
```

## Just here to steal one thing?

Please do, that's what it's for. `hypr/` is the Hyprland config, `shell/` is the whole Quickshell desktop, `lockscreen/` is the lock screen, `jarvis/` is EVE, and `scripts/` is all the glue holding it together. Theme palettes live in `scripts/palettes/`.

## Thank you, seriously

The palettes are derived from [omarchy](https://github.com/omacom/omarchy)'s theme set (MIT), and none of this exists without [Hyprland](https://hyprland.org), [Quickshell](https://quickshell.org) and [pywal](https://github.com/dylanaraps/pywal).

If you're more into the little-tools side of things, I also made [peach](https://github.com/ahaan-shah/peach), a TUI Splitwise, and [pear](https://github.com/ahaan-shah/pear), a TUI budget tracker. Go check 'em out. Or don't! But do.

Okay. That's it. Thanks for stopping by. Be good to your terminal.
