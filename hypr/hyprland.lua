--##############################################################
--############## THIS IS MY HYPRLAND CONFIG FILE! ##############
--##############################################################
--
-- Migrated from hyprland.conf (hyprlang) to the Lua config format
-- introduced in Hyprland v0.55. The goal of this file is a faithful,
-- behavior-preserving translation of the original .conf.
--
-- A handful of lines could not be translated 1:1 because they depend on
-- external files or third-party plugins whose Lua API is plugin-defined.
-- Those are marked with `-- TODO:` and explained in the chat message.

------------------------------------------------------------------
-- Import pywal colors
------------------------------------------------------------------
-- The old config did:  source = ~/.cache/wal/colors-hyprland.conf
-- In Lua, files are pulled in with require() (no extension, '/' or '.'
-- as separators, relative to ~/.config/hypr/).
--
-- IMPORTANT: pywal currently writes a *.conf* file, not a *.lua* file.
-- For this to work you must change your pywal template so it outputs a
-- Lua module that returns a table of colors, e.g. ~/.config/hypr/colors-hyprland.lua:
--
--     return { color0 = "rgb(1d1f21)", color7 = "rgb(c5c8c6)", ... }
--
-- Until you do that, the require below will error. As a stop-gap the
-- `colors` table is given safe fallbacks via pcall so the rest of the
-- file still loads even if the module is missing.
local ok, wal = pcall(require, "colors-hyprland")
local colors = ok and wal or {}

-- The original config referenced $color7 (active border) and $color2
-- (a comment only). Mirror those as locals so the rest of the file is
-- a direct translation. Fallback keeps Hyprland happy if wal is absent.
local color7 = colors.color7 or "rgb(ffffff)" -- TODO: real value comes from pywal
local color2 = colors.color2 or "rgb(6a6b69)" -- only used in a comment originally


------------------------------------------------------------------
-- HARDWARE PROFILE
------------------------------------------------------------------
-- install.sh detects this machine's monitor, battery, LEDs, touchpad and
-- integrated GPU and writes them to ~/.config/scripts/hardware.env as plain
-- KEY="value" lines. The shell scripts source that file; this parses it.
--
-- Why a generated file rather than values edited into this config: the same
-- config then runs unmodified on any machine, and re-detecting is a one-command
-- operation (`install.sh --only hardware`) instead of a hand-edit.
--
-- Every lookup below falls back to a value that WORKS ON UNKNOWN HARDWARE
-- rather than to this laptop's specifics — a missing env file must degrade to a
-- usable desktop, never to a black screen.
local function read_env_file(name)
    local t = {}
    local home = os.getenv("HOME")
    if not home then return t end
    local f = io.open(home .. "/.config/scripts/" .. name, "r")
    if not f then return t end
    for line in f:lines() do
        local k, v = line:match('^%s*([A-Z_][A-Z0-9_]*)%s*=%s*"(.-)"%s*$')
        if k and v ~= "" then t[k] = v end
    end
    f:close()
    return t
end

local hw = read_env_file("hardware.env")

-- ui.conf holds the preferences the user CHOSE; hardware.env holds what this
-- machine IS. Same KEY="value" shape, same parser, deliberately separate files:
-- `install.sh --only hardware` rewrites hardware.env wholesale and would erase
-- a font choice stored in it.
--
-- Written by scripts/ui-prefs.sh, which is what finder's settings menu drives
-- (SUPER+Return). Every lookup below falls back to the value this config
-- hardcoded before the settings menu existed, because a machine that has never
-- opened it has no ui.conf at all — and note these are read at CONFIG-PARSE
-- time, so ui-prefs.sh runs `hyprctl reload` after changing one.
local ui = read_env_file("ui.conf")

-- window.conf holds the LOOK: borders, gaps, rounding, opacity, blur, shadow
-- and animation speed, written by scripts/window-rules.sh from the settings
-- menu's Window rules page. A third file rather than more keys in ui.conf,
-- for the same reason ui.conf is not hardware.env: different writer, different
-- lifetime. All four Quickshell shells hold an inotify watch on ui.conf, and
-- every write to it wakes four processes to re-read a font they do not care
-- about — these keys are read here and nowhere else.
--
-- The settings menu applies a change to the RUNNING compositor itself, with
-- `hyprctl eval 'hl.config{...}'`. This file is what makes it survive the next
-- reload, which is a thing that happens for unrelated reasons several times a
-- session — a wallpaper change, a monitor being plugged in, a font being
-- picked. Without the file a rule would hold until one of those and then
-- silently revert.
local win = read_env_file("window.conf")

-- Every fallback below is the value this config hardcoded before the page
-- existed, so a machine with no window.conf comes up looking exactly like this
-- repo's committed defaults. tonumber() on a missing or malformed key yields
-- nil, which is what makes `or fallback` the whole validation this side needs —
-- window-rules.sh refuses anything out of range before it ever reaches the file.
local function wnum(key, fallback)
    return tonumber(win[key]) or fallback
end
local function wbool(key, fallback)
    if win[key] == nil then return fallback end
    return win[key] == "true"
end

-- The window mode: "floating", "tiling" or "scrolling", from the Window mode
-- row of the same page and from SUPER+SHIFT+L. It was a bool, WIN_TILING_MODE,
-- until scrolling became a third mode on 2026-10-29, and a window.conf written
-- before then still says only that — read here so a tiled desktop stays tiled
-- across the change. window-rules.sh drops the old key on its first write.
-- Anything unrecognised is floating, this file's default before either existed.
local winMode = win.WIN_WINDOW_MODE
              or (win.WIN_TILING_MODE == "true" and "tiling")
              or "floating"
if winMode ~= "tiling" and winMode ~= "scrolling" then winMode = "floating" end


------------------------------------------------------------------
-- KEYBIND OVERRIDES
------------------------------------------------------------------
-- keybinds.conf remaps a bind without editing this file, and the settings
-- menu's Keybindings page is what writes it. One line per reassigned bind,
-- keyed by the combo THIS FILE declares:
--
--     KB_SUPER_Q="SUPER + T"
--
-- ── Why a remap and not a rewrite ────────────────────────────────────────
-- The obvious implementation is to edit the hl.bind line in place. This file
-- is the one thing on the machine that cannot afford a bad edit: a config that
-- fails to parse drops every bind after the failure and Hyprland falls back to
-- three emergency ones, which is a session you cannot use to fix it. A
-- key=value file read at parse time cannot do that — the worst a malformed line
-- can do is fail to match and leave the original bind in place.
--
-- It also keeps this file the list of what the desktop DOES. A reassignment is
-- a preference, and preferences live beside ui.conf and window.conf.
local kbmap = read_env_file("keybinds.conf")

-- The key a combo is stored under. Upper-cased, and every run of anything that
-- is not a letter or a digit becomes one underscore — so "SUPER + SHIFT + 1"
-- is KB_SUPER_SHIFT_1 and "SUPER + mouse:272" is KB_SUPER_MOUSE_272. Both
-- scripts/keybinds.sh and scripts/list-keybinds.sh derive it the same way, and
-- that agreement is the whole interface between them and this.
local function kb_key(combo)
    local s = string.upper(combo):gsub("[^A-Z0-9]+", "_")
    s = s:gsub("^_+", ""):gsub("_+$", "")
    return "KB_" .. s
end

-- hl.bind is WRAPPED rather than every call site being changed. There are 69 of
-- them, some built inside a loop, and a wrapper is one place to be wrong
-- instead of 69 — it also leaves the file's own `hl.bind(` lines intact, which
-- is what list-keybinds.sh reads to build the page this feature is for.
--
-- Verified assignable against the running compositor before relying on it:
-- `hl.bind = hl.bind` through hyprctl eval returns ok rather than raising, so
-- hl is an ordinary table.
local _hl_bind = hl.bind
hl.bind = function(combo, ...)
    local override = kbmap[kb_key(combo)]

    -- UNBOUND. Written when a reassignment takes this bind's combo for
    -- something else: the key now belongs to the other action, and this one has
    -- nothing until it is given a new one from the settings menu.
    --
    -- The sentinel is deliberately not a possible combo — keybinds.sh will only
    -- accept [A-Za-z0-9_:+ ] from the capture box, so "@unbound" cannot be
    -- typed, and a bind cannot be silently lost by someone pressing something
    -- odd. Registering nothing is the point: there is no combo that means "no
    -- key" to Hyprland, so the bind simply never happens.
    if override == "@unbound" then return end

    -- An override that is empty or identical is not one. Falling through rather
    -- than binding "" matters: hl.bind with an empty combo is a parse error,
    -- and a parse error here is the emergency-mode session described above.
    if override ~= nil and override ~= "" and override ~= combo then
        return _hl_bind(override, ...)
    end
    return _hl_bind(combo, ...)
end

-- Hyprland wants a number for a numeric scale but the string "auto" for the
-- automatic mode, so pass through only what is genuinely numeric.
local function num_or_string(v, fallback)
    if v == nil then return fallback end
    return tonumber(v) or v
end


------------------------------------------------------------------
-- GPU SELECTION  (must stay at the top of this file)
------------------------------------------------------------------
-- This box is an Optimus hybrid: Intel Iris Xe (0000:00:02.0, i915) drives
-- eDP-1, and an RTX 3050 6GB (0000:01:00.0) sits idle in D3cold until
-- something explicitly asks for it. The whole desktop is meant to stay on
-- the iGPU; the dGPU is for PRIME render offload only (`prime-run <cmd>`).
--
-- Without this line Hyprland enumerates BOTH cards -- verified live via
-- /proc/<pid>/fd, which listed card1 + renderD128 (the NVIDIA nodes)
-- alongside the Intel ones. It happens to render on Intel today only
-- because eDP-1 lives there, i.e. by luck of which card owns the panel,
-- not by configuration. Once the nvidia driver is loaded, nvidia_drm
-- modeset makes that card a KMS device the same enumeration will pick up.
--
-- aquamarine reads AQ_DRM_DEVICES at backend init (confirmed present in
-- libaquamarine.so.0.14.0), so it has to be set before the backend comes
-- up -- hence this block sitting above MONITORS rather than down in the
-- ENVIRONMENT section with the other hl.env calls. Verified: setting it
-- from here DOES reach the backend (an earlier wrong value crash-looped
-- the session, which proves the value is read this early).
--
-- ############ DO NOT PUT A by-path PATH IN HERE ############
-- AQ_DRM_DEVICES is a COLON-SEPARATED LIST -- aquamarine parses it with
-- CVarList(explicitGpus, 0, ':', true). PCI by-path names contain colons,
-- so "/dev/dri/by-path/pci-0000:00:02.0-card" is shredded into three
-- fragments and every one of them fails to resolve:
--     drm: Failed to canonicalize path /dev/dri/by-path/pci-0000
--     drm: Failed to canonicalize path 00
--     drm: Failed to canonicalize path 02.0-card
--     drm: Found no gpus to use, cannot continue
-- -> CBackend::create() failed -> Hyprland aborts at startup -> black
-- screen and a greetd crash-loop (7 sessions in 21s). Cost one TTY
-- recovery to find. The value handed to aquamarine must be a plain
-- /dev/dri/cardN with no colons in it.
--
-- But a hardcoded cardN is ALSO wrong: numbering is probe-order dependent
-- and is already counterintuitive here (nouveau took card1 despite the
-- HIGHER PCI address, i915 got card2), and installing the nvidia driver
-- can reshuffle it. So resolve the PCI address -> cardN at config-parse
-- time instead, which is stable by construction.
--
-- FAIL-SAFE: if resolution fails or returns anything that isn't an
-- existing /dev/dri/cardN, AQ_DRM_DEVICES is left UNSET. Unset means
-- Hyprland enumerates every GPU -- which is merely the old, working,
-- unpinned behaviour. It must never be possible for this block to hand
-- aquamarine a bad value and take the session down again.
--
-- NOTE: HDMI-A-1 is wired to the dGPU (card1-HDMI-A-1), so external HDMI
-- output is deliberately given up by this pin. USB-C/DP-alt runs off the
-- iGPU and is unaffected. Revisit only if HDMI out is actually needed.
-- Supplied by hardware.env. When absent, resolve_igpu_node() below returns nil
-- and AQ_DRM_DEVICES is simply never set, which is the old unpinned behaviour.
local IGPU_PCI = hw.IGPU_PCI

local function sh(cmd)
    local p = io.popen(cmd .. " 2>/dev/null")
    if not p then return nil end
    local out = p:read("*l")
    p:close()
    return out
end

local function resolve_igpu_node()
    if not IGPU_PCI or IGPU_PCI == "" then return nil end
    -- primary: udev's by-path symlink, resolved to its real cardN target
    local node = sh("readlink -f /dev/dri/by-path/pci-" .. IGPU_PCI .. "-card")
    -- fallback: ask sysfs which cardN this PCI device owns
    if not (node and node:match("^/dev/dri/card%d+$")) then
        -- sh() appends 2>/dev/null to the END of the pipeline, which does not
        -- cover ls's own stderr; redirect it here or a machine without this PCI
        -- path prints an error into Hyprland's log on every config parse.
        local name = sh("ls /sys/bus/pci/devices/" .. IGPU_PCI .. "/drm/ 2>/dev/null | grep -m1 -E '^card[0-9]+$'")
        node = name and ("/dev/dri/" .. name) or nil
    end
    -- the pattern anchor is what guarantees no colon ever reaches aquamarine
    if node and node:match("^/dev/dri/card%d+$") and sh("test -e '" .. node .. "' && echo ok") == "ok" then
        return node
    end
    return nil
end

local igpuNode = resolve_igpu_node()
if igpuNode then
    hl.env("AQ_DRM_DEVICES", igpuNode)
end


------------------------------------------------------------------
-- MONITORS
------------------------------------------------------------------
-- Original: monitor = eDP-1, 2880x1620@120, 0x0, 2
-- Values come from hardware.env. The fallbacks are Hyprland's own catch-all
-- (output "" matches any monitor, preferred/auto let it pick) — confirmed
-- against upstream's example/hyprland.lua. That is deliberately NOT this
-- laptop's 2880x1620@120: a config that cannot find its profile must still
-- light up an unknown panel.
--
-- Settings > Setup > Monitors writes scripts/monitors.conf (scripts/monitors.py
-- is its only writer; its header has the format and the reasoning). One
-- MON_<n>_* block per monitor the menu has touched, matched by EDID
-- description ("desc:...") so an external screen keeps its settings on any
-- port. A record covering PRIMARY_MONITOR REPLACES hardware.env's rule rather
-- than stacking a second rule on the same screen, so which of two matching
-- rules Hyprland prefers never has to be known. Monitors with no record get
-- hardware.env's rule (the primary) or Hyprland's own default (everything
-- else) — exactly what this block did before the store existed.
--
-- Until 2026-11-18 the menu row launched nwg-displays, whose monitors.lua was
-- never required here, so nothing it set survived a reload.
local mons = read_env_file("monitors.conf")

-- The store holds decimals; Hyprland wants a scale that divides the mode into
-- whole logical pixels, and 4/3 written as 1.3333 is 0.05 px short on a
-- 2880-wide panel (a toast, then a snap). The 1/120 grid is the fractional-
-- scale protocol's unit and the one monitors.py and the display panel use.
local function snap_scale(v)
    local s = tonumber(v)
    if not s or s <= 0 then return "auto" end
    local n = math.floor(s * 120 + 0.5)
    if math.abs(s * 120 - n) < 0.05 then return n / 120 end
    return s
end

local primaryRecorded, primaryScale = false, nil
local monRules = {}
for i = 1, 32 do
    local p = "MON_" .. i .. "_"
    local match = mons[p .. "MATCH"]
    if not match then break end
    local spec
    if mons[p .. "DISABLED"] == "1" then
        spec = { output = match, disabled = true }
    else
        spec = {
            output    = match,
            mode      = mons[p .. "MODE"] or "preferred",
            position  = mons[p .. "POSITION"] or "auto",
            scale     = snap_scale(mons[p .. "SCALE"]),
            transform = tonumber(mons[p .. "TRANSFORM"] or "") or 0,
            vrr       = tonumber(mons[p .. "VRR"] or "") or 0,
        }
        if mons[p .. "MIRROR"] then spec.mirror = mons[p .. "MIRROR"] end
    end
    monRules[#monRules + 1] = spec
    if hw.PRIMARY_MONITOR and mons[p .. "NAME"] == hw.PRIMARY_MONITOR then
        primaryRecorded = true
        if mons[p .. "DISABLED"] ~= "1" then primaryScale = tonumber(mons[p .. "SCALE"] or "") end
    end
end

if not primaryRecorded then
    hl.monitor({
        output   = hw.PRIMARY_MONITOR  or "",
        mode     = hw.MONITOR_MODE     or "preferred",
        position = hw.MONITOR_POSITION or "auto",
        scale    = num_or_string(hw.MONITOR_SCALE, "auto"),
    })
end
-- pcall each: a store edited by hand into something hl.monitor rejects must
-- cost that one screen its settings, not abort the parse and every bind
-- after this line (the parse cliff).
for _, spec in ipairs(monRules) do pcall(hl.monitor, spec) end
-- Original (commented out):
-- hl.monitor({ output = "HDMI-A-1", mode = "1920x1080@60", position = "0x0", scale = 1 })

-- No automatic HDR switch on fullscreen. render:cm_auto_hdr defaults to 1
-- ("hdr"): when a fullscreen client tags its surface HDR through the
-- colour-management protocol -- Chromium does for YouTube -- Hyprland flips
-- eDP-1 into HDR/BT.2020. Seen 2026-11-14, after hyprland 0.56.2 -> 0.57.1
-- (2026-11-06), on every fullscreen:
--   * a full modeset ("drm: Modesetting eDP-1" in the log) = the screen
--     going black for about a second, both entering and leaving;
--   * the panel driven by PQ luminance instead of the backlight, so the
--     brightness set with the keys/OSD stops applying;
--   * the red "Monitor eDP-1: wide color gamut is enabled but the display is
--     not in 10-bit mode" banner, since the format stays XRGB8888 (no
--     bitdepth = 10 on the monitor rule).
-- The panel's EDID does advertise HDR (hyprctl monitors: hdr: yes), but this
-- desktop's brightness is the backlight and it runs 8-bit; a blackout and
-- lost brightness on every fullscreen is not worth HDR video. 0 = never switch. SDR colour
-- management (render:cm_enabled) is untouched.
hl.config({
    render = {
        cm_auto_hdr = 0,
    },
})


------------------------------------------------------------------
-- ENVIRONMENT VARIABLES
------------------------------------------------------------------
-- unscale XWayland
hl.config({
    xwayland = {
        force_zero_scaling = true,
    },
})

-- includes flatpak's exported .desktop/icon dirs so flatpak apps (e.g. JASP)
-- show up in menus/launchers session-wide, not just in a shell where the
-- user manually exported it (a per-shell `export` never reaches Quickshell/
-- other GUI children, since they're spawned by Hyprland, not a login shell)
hl.env("XDG_DATA_DIRS", "/var/lib/flatpak/exports/share:" .. os.getenv("HOME") .. "/.local/share/flatpak/exports/share:/usr/local/share:/usr/share")
hl.env("TERMINAL", ui.DEFAULT_TERMINAL or "kitty")
hl.env("EDITOR", ui.DEFAULT_EDITOR or "vim")
-- BROWSER is deliberately NOT set (it was from 2026-11-07 to 2026-12-07).
-- With $BROWSER set, xdg-settings stops reading the mime database and instead
-- returns the first visible .desktop whose Exec runs that binary, searching
-- ~/.local/share/applications first. With BROWSER=chromium that is a webapp
-- (chatgpt.desktop, Exec=chromium --app=...), so `xdg-settings get
-- default-web-browser` said chatgpt.desktop and `check ... chromium.desktop`
-- said "no" — which is the check Chromium runs to decide whether it is the
-- default. Unset, both fall through to x-scheme-handler/http, which
-- Settings -> Defaults -> Browser (ui-prefs.sh apply_browser) already sets via
-- xdg-mime, so the menu remains the one source of truth. Terminal programs that
-- honour $BROWSER fall back to xdg-open / xdg-settings and land on the
-- same browser. Measured: `env -u BROWSER xdg-settings get default-web-browser`
-- → chromium.desktop, `check default-web-browser chromium.desktop` → yes.

-- toolkit-specific scale
-- GDK_SCALE only accepts an INTEGER. Setting it to 2 on a 1x display makes
-- every GTK app twice the size it should be, so it is set only when the
-- monitor scale is a whole number above 1. The primary's record in
-- monitors.conf wins over hardware.env, as it does for the monitor rule above:
-- setting 1.5 in the menu must not leave GTK apps drawn at 2.
local _gdkScale = primaryScale or tonumber(hw.MONITOR_SCALE or "")
if _gdkScale and _gdkScale > 1 and _gdkScale == math.floor(_gdkScale) then
    hl.env("GDK_SCALE", tostring(math.floor(_gdkScale)))
end
hl.env("GDK_BACKEND", "wayland")
hl.env("GTK_USE_PORTAL", "0")


------------------------------------------------------------------
-- CURSORS
------------------------------------------------------------------
-- Rounded Bibata in the palette's colours, generated by scripts/cursor-theme.py
-- on every palette change (2026-12-24; it was the sharp Bibata-Original-Ice).
-- Until that has run once, the black and white theme it is made from.
local cursorTheme = "Bibata-Modern-Classic"
local cursorIndex = io.open(os.getenv("HOME") .. "/.local/share/icons/Hyprahaan-Cursor/index.theme", "r")
if cursorIndex then
    cursorIndex:close()
    cursorTheme = "Hyprahaan-Cursor"
end
hl.env("XCURSOR_THEME", cursorTheme)
hl.env("XCURSOR_SIZE", "24")


------------------------------------------------------------------
-- MY DEFAULT PROGRAMS
------------------------------------------------------------------
-- Old hyprlang used $variables. In Lua these are just local variables.
local terminal    = ui.DEFAULT_TERMINAL or "kitty"
local fileManager = "filefinder"


------------------------------------------------------------------
-- AUTOSTART
------------------------------------------------------------------
-- exec-once becomes commands run inside the "hyprland.start" event.
-- One hl.on(...) block holds all of them; order is preserved.
hl.on("hyprland.start", function()
    -- D-Bus / systemd environment MUST come before the session target
    --
    -- The polkit agent is the last link of the same chain because it needs that
    -- environment: it relaunches the shell when a prompt arrives with the shell
    -- hidden. RESTART, not start, and not `enable`: this user has linger on, so
    -- the user manager and its units outlive a logout, and an agent left from
    -- the last login is registered for a session that is gone. `;` rather than
    -- `&&`: a target that failed must not also cost every password prompt.
    hl.exec_cmd("dbus-update-activation-environment --systemd --all && systemctl --user start hyprland-session.target; systemctl --user restart --no-block hyprahaan-polkit-agent.service")

    hl.exec_cmd("/usr/lib/gvfsd")
    hl.exec_cmd("/usr/lib/gvfsd-fuse $XDG_RUNTIME_DIR/gvfs -f")

    -- Fills TOUCHPAD_DEVICE into hardware.env on the first login after a fresh
    -- install: it is the one hardware fact that needs a running compositor, so
    -- install.sh cannot get it from a TTY. Returns in ~10ms on every later boot
    -- once the name is recorded. See scripts/complete-hardware-profile.sh.
    hl.exec_cmd("~/.config/scripts/complete-hardware-profile.sh")

    -- hyprpaper was started here until 2026-09-14. The wallpaper is a
    -- Quickshell surface now (macshell/Wallpaper.qml, one per output), so it
    -- comes up with the shells below rather than as a fourth process with its
    -- own config file, its own socket and its own three ways to fail. Nothing
    -- starts hyprpaper any more; finder/apply-wallpaper.sh kills a stray one.
    hl.exec_cmd("hypridle")
    -- elephant + walker replaced by finder/ (native Quickshell reimplementation,
    -- no elephant backend needed) — left here commented, not deleted, in case
    -- of rollback.
    -- hl.exec_cmd("elephant")
    hl.exec_cmd("hyprpm reload")
    -- hl.exec_cmd("walker --gapplication-service")
    -- The session's polkit agent. lxqt-policykit-agent used to be here and
    -- drew its own Qt5 dialog, which matched nothing else on this desktop;
    -- this one has no UI of its own and hands every request to finder's
    -- password box instead. See scripts/polkit-agent.py.
    --
    -- Started by the first line of this block since 2026-12-22, as the user
    -- unit hyprahaan-polkit-agent.service (install/user-systemd/). Run from
    -- here, nothing brought it back if it died, and a dead agent has no
    -- symptom but callers that wait for ever.
    hl.exec_cmd("~/.config/scripts/battery_notify.sh")
    -- always come up with the mic MUTED, whatever mute state
    -- wireplumber restores from the last session (see scripts/micmute-led.sh)
    hl.exec_cmd("~/.config/scripts/micmute-led.sh startup")
    -- One shell, since 2026-09-14. macshell (dock, Alt-Tab, wallpaper),
    -- taskbar (bar, dropdowns, notifications, OSD, reminders) and finder (the
    -- launcher and the settings menu) are one Quickshell instance now: three
    -- QML engines, three scene graphs and three GPU contexts became one, and
    -- 395 MB of PSS became 200. The dock came up first of the three and still
    -- does — it owns the wallpaper, which everything else draws on top of.
    hl.exec_cmd("~/.config/shell/shell-launch.sh")
    -- screen sharing: wayvnc on localhost:5900, reached only through the Tailscale
    -- panel's switch
    hl.exec_cmd("~/.config/scripts/wayvnc-tailscale.sh")

    -- hl.exec_cmd("localsearch daemon -s")
end)


------------------------------------------------------------------
-- LOOK AND FEEL
------------------------------------------------------------------
hl.config({
    general = {
        gaps_in          = wnum("WIN_GAPS_IN",     3),
        -- Top is 0 on purpose (2026-09-27). The bar's reserved zone already
        -- ends a few px below its islands (5px: Bar.qml's `zone`), and a
        -- window's border starts at the zone's edge plus this — so the gap
        -- under the bar is set by the bar's zone alone, and the WIN_GAPS_OUT
        -- px below apply to the other three edges. A uniform number put the
        -- top gap at zone slack + gaps_out. The Window rules page still offers
        -- one number; window-rules.sh applies it the same way.
        --
        -- "The top" means the bar's edge, which is a setting since 2026-10-31
        -- (ui.conf BAR_POSITION: top, left or right; Settings -> Shell ->
        -- Bar). Whichever edge the bar is on gets the 0; window-rules.sh's
        -- apply_gaps is the live half of the same rule.
        gaps_out         = (function()
            local g = wnum("WIN_GAPS_OUT", 5)
            local edge = ui.BAR_POSITION
            -- Always hide reserves no zone: no edge is the bar's.
            if ui.BAR_AUTOHIDE == "on" then edge = "none" end
            return { top    = (edge ~= "left" and edge ~= "right" and edge ~= "none") and 0 or g,
                     right  = edge == "right" and 0 or g,
                     bottom = g,
                     left   = edge == "left" and 0 or g }
        end)(),
        border_size      = wnum("WIN_BORDER_SIZE", 2),
        -- col.active_border in hyprlang becomes a nested col table here.
        col = {
            active_border = color7, -- was $color7
        },
        resize_on_border = true,
        allow_tearing    = false,
        -- Scrolling is Hyprland's built-in strip of columns. Floating keeps
        -- dwindle too: a window SUPER+W drops out of floating tiles there,
        -- as it always did. window-rules.sh applies the same mapping live.
        layout           = (winMode == "scrolling") and "scrolling" or "dwindle",
    },

    decoration = {
        rounding          = wnum("WIN_ROUNDING",         16),
        active_opacity    = wnum("WIN_ACTIVE_OPACITY",   0.95),
        inactive_opacity  = wnum("WIN_INACTIVE_OPACITY", 0.85),
        fullscreen_opacity = 1,
        dim_special       = 0.1,
        blur = {
            enabled          = wbool("WIN_BLUR_ENABLED", true),
            size             = wnum("WIN_BLUR_SIZE",     3),
            passes           = wnum("WIN_BLUR_PASSES",   5),
            new_optimizations = true,
            ignore_opacity   = true,
            xray             = false,
            popups           = true,
        },
        shadow = {
            enabled      = wbool("WIN_SHADOW_ENABLED", true),
            range        = wnum("WIN_SHADOW_RANGE",    5),
            render_power = 2,
        },
    },

    animations = {
        enabled = wbool("WIN_ANIM_ENABLED", true),
    },

    dwindle = {
        preserve_split = true,
    },

    -- Hover focus scrolls the strip to the window only when at least this
    -- fraction of it is already on screen (Hyprland's default is 0.4). With
    -- the default, the column peeking in on the left slid into view on hover
    -- and the one on the right took focus but stayed cut off until clicked
    -- (Ahaan's screencast, 2026-11-11). 0 makes every hover-focus follow.
    -- Ignored outside the scrolling layout.
    scrolling = {
        follow_min_visible = 0,
        -- SUPER+SHIFT+Left/Right (swapcol) stop at the ends. The default,
        -- true, swaps the last column with the FIRST on one more Right
        -- (std::swap of the two, ScrollingAlgorithm.cpp), so a window would
        -- jump across the whole strip.
        wrap_swapcol = false,
    },

    misc = {
        force_default_wallpaper = 1,
        disable_hyprland_logo   = true,
        focus_on_activate       = true,
    },
})

-- Permission rule (was misc.permission in hyprlang).
hl.permission("/usr/(bin|local/bin)/hyprpm", "plugin", "allow")

-- Animation curves (`bezier` in hyprlang) are now hl.curve(...).
-- Points are given as a list of {x, y} control-point pairs.
hl.curve("linear", { type = "bezier", points = { {0, 0}, {1, 1} } })
hl.curve("swirl",  { type = "bezier", points = { {0.02, 1}, {0.2, 1.2} } })
-- Ease-out with no overshoot: both control points stop at y = 1. For
-- windowsMove, below. Was (0.22, 1)/(0.36, 1) until 2026-12-14: that front
-- end is so steep the strip covered ~90% of the slide in the first quarter
-- of the time, so a column snapped in rather than slid (Ahaan: "it slides
-- in so fast"). (0.33, 1)/(0.68, 1) is easeOutCubic: same no-bounce finish,
-- the distance spread over the whole length.
hl.curve("glide",  { type = "bezier", points = { {0.33, 1}, {0.68, 1} } })

-- Going into a space fades, where the other workspace switches slide (Ahaan,
-- 2026-12-24: a slide did not feel like going into anything). A zoom drawn by the
-- shell was live for a few minutes first: "A simple fade wouldve worked bro. Keep
-- it lowkey minimal." It is in the log at 9d3b4d0; do not bring it back.
--
-- The style is read as the switch starts and the length as it runs, so putting
-- the slide back on the next line leaves this one a fade. What to put back is
-- whatever hl.animation was last given: wrapped rather than written out here,
-- because window-rules.sh re-applies the lengths through hyprctl eval, which is
-- this same Lua state. Global for the same reason: the shell calls it by name.
local _hl_animation = hl.animation
local ws_anim
hl.animation = function(t)
    if type(t) == "table" and t.leaf == "workspaces" then ws_anim = t end
    return _hl_animation(t)
end
function fade_to_workspace(n)
    if ws_anim then
        _hl_animation({ leaf = "workspaces", enabled = true, speed = ws_anim.speed, bezier = ws_anim.bezier, style = "fade" })
    end
    hl.dispatch(hl.dsp.focus({ workspace = n }))
    if ws_anim then _hl_animation(ws_anim) end
end

-- animation = NAME, ONOFF, SPEED, CURVE[, STYLE]  →  hl.animation({...})
-- A style like "popin 0%" goes in the `style` field.
--
-- Each leaf's length is its own setting since 2026-11-11 (Ahaan: "add it in
-- the settings menu too so i can adjust for all this"). They are in
-- Settings > Window rules > Animations, as WIN_ANIM_*_MS in window.conf, in
-- milliseconds. Hyprland's speed is tenths of a second, so ms / 100.
-- WIN_ANIM_SPEED still multiplies every one of them, so the balance between
-- them can be kept while the whole desktop gets faster or slower. The
-- defaults below must match window-rules.sh's table, which is also what
-- re-applies them live (apply_anim_all) without a reload.
--
-- Floored at a tenth: Hyprland treats a speed of 0 as a dead animation rather
-- than an instant one, so a multiplier small enough to round there would
-- freeze windows mid-open instead of making them snappy.
local aspd = wnum("WIN_ANIM_SPEED", 1)
local function spd(key, ms)
    local v = wnum(key, ms) / 100 * aspd
    if v < 0.1 then v = 0.1 end
    return v
end

hl.animation({ leaf = "windows",            enabled = true, speed = spd("WIN_ANIM_OPEN_MS", 300),  bezier = "swirl",  style = "popin 0%" })
hl.animation({ leaf = "windowsOut",         enabled = true, speed = spd("WIN_ANIM_CLOSE_MS", 300), bezier = "linear", style = "popin 0%" })
-- windowsMove covers every move of an already-mapped window. That includes
-- the scrolling strip sliding to a newly focused column, and tiled windows
-- re-laying out. With no leaf of its own it inherited `windows`. swirl
-- overshoots to y = 1.2, so the strip slid past the column and came back
-- (Ahaan, 2026-11-11 screencast: "comes in a bit and then moves out
-- again"). glide never passes 1. 500 ms was tried and Ahaan asked for 300
-- back the same day; the curve is what fixed the bounce. 2026-12-14: 350 ms
-- with the softer glide above, after Ahaan found focus slides too fast
-- (450 was tried first: "too slow").
hl.animation({ leaf = "windowsMove",        enabled = true, speed = spd("WIN_ANIM_MOVE_MS", 350),  bezier = "glide" })
hl.animation({ leaf = "fade",               enabled = true, speed = spd("WIN_ANIM_FADE_MS", 200),  bezier = "linear" })
hl.animation({ leaf = "workspaces",         enabled = true, speed = spd("WIN_ANIM_WORKSPACE_MS", 200), bezier = "linear" })
hl.animation({ leaf = "specialWorkspaceIn", enabled = true, speed = spd("WIN_ANIM_SPECIAL_IN_MS", 600),  bezier = "swirl",  style = "slidefadevert -50%" })
hl.animation({ leaf = "specialWorkspaceOut",enabled = true, speed = spd("WIN_ANIM_SPECIAL_OUT_MS", 600), bezier = "swirl",  style = "fade" })

-- The Alt-Tab switcher draws its own 160 ms fade, and since 2026-11-06 its surface
-- is mapped per open (MacShell.qml). A layer surface inherits `fade` on map, so
-- Hyprland's fade stacked on the Qt one. Measured with both slowed 10x and a frame
-- burst: the fade-in took about 230 ms instead of 160, which is visible. With this
-- rule the curve and the frames match the always-mapped switcher.
--
-- pcall because a bad call here would abort the parse and silently drop every bind
-- below. Exercised on 0.57.1; the running 0.56.2 binary contains both names, but
-- was not tried. If it is ever refused, the only symptom is that slower fade.
pcall(hl.layer_rule, { match = { namespace = "^macswitcher$" }, no_anim = true })
-- The spaces drawer slides itself in; a layer fade on top would be two motions.
pcall(hl.layer_rule, { match = { namespace = "^quickshell-spaces$" }, no_anim = true })


------------------------------------------------------------------
-- PLUGINS
------------------------------------------------------------------
-- Nothing here. hyprbars was the only plugin this config ever configured and
-- it is gone — removed 2026-09-11 because the title bars were not wanted, not
-- because anything about them failed. It is a hyprpm plugin, so getting it
-- back is `hyprpm enable hyprbars` plus the block this replaced, which is in
-- the history rather than commented out here.
--
-- What was worth keeping from it is the shape of the gate it needed, because
-- it applies to ANY plugin added later. Measured 2026-09-02 with the plugin
-- disabled: hl.plugin is always a table but hl.plugin.<name> is nil, and
-- indexing it — `hl.plugin.hyprbars.add_button(...)` — raises "attempt to
-- index a nil value", which aborts the parse where it stands. Nothing after
-- that point is registered, and Hyprland trips EMERGENCY MODE: `hyprctl binds`
-- went from 67 to 3, replaced by its own SUPER+Q / SUPER+R / SUPER+M. So a
-- plugin block must be gated on `local p = hl.plugin and hl.plugin.<name>`,
-- and the gate has to wrap the OPTIONS too, not just the calls — options do
-- not raise but they do record one `unknown config key` per key straight to
-- the error overlay.
--
-- hymission had an empty block in the original — no options to set, so there
-- is nothing to emit for it either. (Do NOT call hl.plugin.hymission; a plugin
-- namespace is a table, and calling it errors with "attempt to call a table
-- value".)


------------------------------------------------------------------
-- INPUT
------------------------------------------------------------------
hl.config({
    input = {
        kb_layout    = "us",
        -- Right Alt is push-to-talk (see PUSH-TO-TALK below), so it must stop
        -- being Alt: with this option it is ISO_Level3_Shift on Mod5 instead of
        -- Alt_R on Mod1, and every ALT combo -- Hyprland's and every app's --
        -- answers to Left Alt only. Checked with xkbcli compile-keymap: the only
        -- difference from plain "us" is the <RALT> key and Mod1 losing it; "us"
        -- has no third level on any letter, so Right Alt + a key types the key.
        -- Keycode 108 is unchanged, which is what the push-to-talk handler reads.
        kb_options   = "lv3:ralt_switch",
        follow_mouse = 1,
        sensitivity  = 0, -- -1.0 - 1.0, 0 means no modification.
        touchpad = {
            natural_scroll = true,
        },
    },
})

-- Gestures (was commented out in the original):
-- hl.gesture({ fingers = 3, direction = "horizontal", action = "workspace", scale = 1.5 })

-- toggle-touchpad.sh flips this device at runtime via `hyprctl eval`. The name
-- is machine-specific, so it comes from the profile; with no profile there is
-- simply no device block, which is harmless (enabled = true is the default).
if hw.TOUCHPAD_DEVICE then
    hl.device({
        name    = hw.TOUCHPAD_DEVICE,
        enabled = true,
    })
end


------------------------------------------------------------------
-- KEYBINDINGS
------------------------------------------------------------------
-- $mainMod = SUPER  →  a local. Key combos are single strings joined with " + ".
local mainMod = "SUPER"

-- desc: Opens the terminal
hl.bind(mainMod .. " + Q", hl.dsp.exec_cmd(terminal))
-- desc: Opens the file manager
hl.bind(mainMod .. " + E", hl.dsp.exec_cmd(fileManager))
-- finder/ replaces walker (native Quickshell reimplementation); toggled via
-- its persistent IPC socket, same convention as macshell's switcher socat bind below.
-- desc: Opens the app launcher
hl.bind("ALT + S", hl.dsp.exec_cmd("echo \"open:default\" | socat - UNIX-CONNECT:/tmp/finder.sock"))
-- File Search (finder/, filesearch mode — restricted to non-hidden files
-- under $HOME via fd's own defaults, see FileSearch.qml)
-- desc: Opens file search
hl.bind("ALT + F", hl.dsp.exec_cmd("echo \"open:filesearch\" | socat - UNIX-CONNECT:/tmp/finder.sock"))
-- EVE, Claude in the bar's centre island (since 2026-10-20; it was a local
-- planner before, and a floating pill until 2026-12-22). SUPER+SPACE opens
-- her panel on a new conversation; Down there lists the older ones to go
-- into. While she is busy it still opens, and what is sent waits its turn.
-- desc: Asks EVE (Claude), new conversation
hl.bind(mainMod .. " + SPACE", hl.dsp.exec_cmd("qs -p ~/.config/shell ipc call jarvis fresh"))
-- Talk to EVE: the same panel in a new conversation, with voxtype listening and
-- typing into it. Enter stops and sends; SUPER+A again stops, so the words can
-- be read and edited first; Esc drops the lot (2026-11-05, Ahaan: "directly
-- talk into claude"). The key was free; see the note on SUPER + A further down.
-- desc: Talks to EVE (voice), new conversation
hl.bind(mainMod .. " + A", hl.dsp.exec_cmd("qs -p ~/.config/shell ipc call jarvis voice"))
-- The current chat, open or shut (2026-12-22, Ahaan: "supershiftA opens the
-- current chat"): its last reply with the reply box, also when nothing is in
-- the bar or the shell was restarted. Until then `peek` was only the orb's
-- click, and did nothing without an orb.
-- desc: Opens or closes the current EVE chat
hl.bind(mainMod .. " + SHIFT + A", hl.dsp.exec_cmd("qs -p ~/.config/shell ipc call jarvis peek"))
-- The text selected anywhere (Wayland's primary selection; the clipboard if
-- nothing is selected) goes to a new EVE conversation as an attachment, so
-- "explain this" needs no copy and paste (2026-11-03). SUPER+E is the file
-- manager; ALT on it was free.
-- desc: Sends the selected text to EVE
hl.bind(mainMod .. " + ALT + E", hl.dsp.exec_cmd("qs -p ~/.config/shell ipc call jarvis selection"))
-- desc: Closes the focused window
hl.bind(mainMod .. " + C", hl.dsp.window.close())
-- desc: Toggles floating on the focused window
hl.bind(mainMod .. " + W", hl.dsp.window.float({ action = "toggle" }))
-- Still a script rather than a dispatch pair, and the reason changed with
-- hyprbars: it used to be that the geometry depended on whether title bars
-- were loaded, which this file cannot see. What remains is that the numbers
-- depend on the MONITOR — the dispatchers refuse the "(monitor_w*0.99)"
-- expressions the window rules accept (measured 2026-09-03: the call silently
-- no-ops and the window keeps the size its rule gave it), so a bind has to
-- arrive with pixels already computed, and computing them means asking
-- hyprctl which monitor has focus and how big it is.
-- desc: Fills the screen with the focused window (scrolling: toggles its column full/half width)
hl.bind(mainMod .. " + D", hl.dsp.exec_cmd("~/.config/scripts/window-zoom.sh"))
-- desc: Toggles fullscreen
hl.bind(mainMod .. " + F", hl.dsp.window.fullscreen())

-- Move focus with mainMod + arrow keys.
-- The original ran two dispatchers per key (movefocus + bringactivetotop).
-- A Lua function lets one bind fire several dispatchers in order.
-- desc: Moves focus left
hl.bind("SUPER + Left", function()
    hl.dispatch(hl.dsp.focus({ direction = "left" }))
    hl.dispatch(hl.dsp.window.bring_to_top())
end)
-- desc: Moves focus right
hl.bind("SUPER + Right", function()
    hl.dispatch(hl.dsp.focus({ direction = "right" }))
    hl.dispatch(hl.dsp.window.bring_to_top())
end)
-- desc: Moves focus up
hl.bind("SUPER + Up", function()
    hl.dispatch(hl.dsp.focus({ direction = "up" }))
    hl.dispatch(hl.dsp.window.bring_to_top())
end)
-- desc: Moves focus down
hl.bind("SUPER + Down", function()
    hl.dispatch(hl.dsp.focus({ direction = "down" }))
    hl.dispatch(hl.dsp.window.bring_to_top())
end)

-- Reorder windows in the scrolling layout from the keyboard (2026-11-15,
-- Ahaan: "as of now i have to pick them up with the mouse and move them").
--
-- Left/Right swap the focused COLUMN with its neighbour: the layout's
-- `swapcol`. Not hl.dsp.window.move({ direction }), which in scrolling
-- (ScrollingAlgorithm.cpp moveTargetTo) drops the window INTO the
-- neighbouring column as a stack — a merge, not a reorder. Up/Down do use
-- window.move: inside a stacked column it swaps the window with the one
-- above or below, and with one window it does nothing.
--
-- Scrolling only. The mode changes live (window-rules.sh), so it is read
-- at press time, not from winMode, which is read once at parse.
-- hl.get_config takes "general:layout" and returns the string (probed live
-- 2026-11-15). In dwindle or floating these keys do nothing.
local function in_scrolling()
    local ok, layout = pcall(hl.get_config, "general:layout")
    return ok and layout == "scrolling"
end
-- desc: Scrolling: swaps the window's column with the one on its left
hl.bind("SUPER + SHIFT + Left", function()
    if in_scrolling() then hl.dispatch(hl.dsp.layout("swapcol l")) end
end)
-- desc: Scrolling: swaps the window's column with the one on its right
hl.bind("SUPER + SHIFT + Right", function()
    if in_scrolling() then hl.dispatch(hl.dsp.layout("swapcol r")) end
end)
-- desc: Scrolling: moves the window up within its column
hl.bind("SUPER + SHIFT + Up", function()
    if in_scrolling() then hl.dispatch(hl.dsp.window.move({ direction = "up" })) end
end)
-- desc: Scrolling: moves the window down within its column
hl.bind("SUPER + SHIFT + Down", function()
    if in_scrolling() then hl.dispatch(hl.dsp.window.move({ direction = "down" })) end
end)

-- Switch / move-to workspaces with mainMod + [0-9].
-- A loop replaces the 20 repetitive bind lines. key 0 maps to workspace 10.
--
-- In a space (shell/SpacesState.qml, 2026-12-22) the other workspaces are out of
-- sight, so the number is an app instead: SUPER+3 is the third name on the bar.
-- The shell does that part, over the launcher's socket, because the order is
-- the bar's. SUPER+SHIFT+3 there puts the window out on workspace 3 and stays.
-- A space is a plain workspace seen on its own, so its id says nothing; the
-- shell leaves "1" in this file while you are in one. Read at press time, so it
-- survives a config reload.
local function in_space()
    local f = io.open((os.getenv("XDG_RUNTIME_DIR") or "/tmp") .. "/hyprahaan-space", "r")
    if not f then return false end
    local on = f:read(1) == "1"
    f:close()
    return on
end
local function space_key(what)
    hl.dispatch(hl.dsp.exec_cmd("echo space:" .. what .. " | socat - UNIX-CONNECT:/tmp/finder.sock"))
end
local function to_workspace(i)
    return function()
        if in_space() then space_key(i) else hl.dispatch(hl.dsp.focus({ workspace = i })) end
    end
end
local function window_to_workspace(i)
    return function() hl.dispatch(hl.dsp.window.move({ workspace = i, follow = not in_space() })) end
end
for i = 1, 10 do
    local key = i % 10 -- 10 -> "0"
    -- desc: Switches to workspace
    hl.bind(mainMod .. " + " .. key,         to_workspace(i))
    -- desc: Moves the window to workspace
    hl.bind(mainMod .. " + SHIFT + " .. key, window_to_workspace(i))
end

-- Ahaan's pick, 2026-12-22: an easy one for the drawer, a three-key one to
-- leave. Both do nothing with spaces off, and the second nothing on Home.
-- The drawer was SUPER+H for two days; G since 2026-12-24, his call. Leaving
-- stayed on H, because SUPER+SHIFT+G is the Gita.
-- desc: Opens or closes the spaces sidebar
hl.bind("SUPER + G",         hl.dsp.exec_cmd("echo \"space:toggle\" | socat - UNIX-CONNECT:/tmp/finder.sock"))
-- desc: Leaves the space, back to Home
hl.bind("SUPER + SHIFT + H", hl.dsp.exec_cmd("echo \"space:home\" | socat - UNIX-CONNECT:/tmp/finder.sock"))

-- Special workspace (scratchpad)
-- desc: Toggles the scratchpad workspace
hl.bind(mainMod .. " + S",         hl.dsp.workspace.toggle_special("magic"))
-- desc: Moves the window to the scratchpad
hl.bind(mainMod .. " + SHIFT + S", hl.dsp.window.move({ workspace = "special:magic" }))

-- movetoworkspacesilent -> window.move({ workspace, follow = false }) natively,
-- instead of shelling out to `hyprctl dispatch` with the old dispatcher name.
-- desc: Sends the window to the scratchpad without following it
hl.bind("SUPER + X", hl.dsp.window.move({ workspace = "special:magic", follow = false }))

-- Scroll through workspaces with mainMod + scroll: the ones in use, wrapping.
-- In a space, its apps. (It was "e+1" / "e-1", which is this without the wrap;
-- the function came with an earlier shape of spaces and the wrap was kept.)
local function stepOccupied(step)
    if in_space() then space_key(step > 0 and "next" or "prev") return end
    local seen, ids = {}, {}
    local okWs, ws = pcall(hl.get_active_workspace)
    local here = okWs and ws and tonumber(ws.id) or 0
    local okList, list = pcall(hl.get_workspaces)
    for _, w in ipairs(okList and type(list) == "table" and list or {}) do
        local wid = tonumber(w.id) or 0
        if wid > 0 and not seen[wid]
           and (wid == here or (tonumber(w.windows) or 0) > 0) then
            seen[wid] = true
            ids[#ids + 1] = wid
        end
    end
    table.sort(ids)
    for i, wid in ipairs(ids) do
        if wid == here then
            hl.dispatch(hl.dsp.focus({ workspace = ids[(i - 1 + step) % #ids + 1] }))
            return
        end
    end
end
-- desc: Next workspace in use
hl.bind(mainMod .. " + mouse_down", function()
    stepOccupied(1)
end)
-- desc: Previous workspace in use
hl.bind(mainMod .. " + mouse_up", function()
    stepOccupied(-1)
end)

-- SUPER+Tab walks 1..(highest occupied + 1), empty ones included, wrapping
-- at both ends: every workspace in use, the gaps between them, and one fresh
-- one past the end. History, all 2026-12-11: first "e+1"/"e-1" (occupied
-- only) — Ahaan: "not just active then cuz alt tab does almost the same
-- job"; then all of 1..10; then this ("1-highest active+1").
-- Plain "+1" never wraps (it walks on to 11, 12, ...), hence the function.
--
-- Probed live via hyprctl eval: hl.get_active_workspace() and each entry of
-- hl.get_workspaces() are userdata with .id and .windows (matching
-- `hyprctl workspaces -j`); pairs() on them errors. The top counts only
-- workspaces WITH windows: an empty workspace you are standing on still
-- exists, so counting it would push the top up one per press, forever.
-- Specials have negative ids and are skipped. Capped at 10, the last
-- workspace the number keys reach. Off-range (on a special, or on an id past
-- the top) restarts at 1 going forward, at the top going back.
-- In a space, its apps instead.
local function cycleWorkspace(step)
    if in_space() then space_key(step > 0 and "next" or "prev") return end
    local highest = 0
    local okList, list = pcall(hl.get_workspaces)
    if okList and type(list) == "table" then
        for _, w in ipairs(list) do
            local wid, n = tonumber(w.id) or 0, tonumber(w.windows) or 0
            if wid >= 1 and n > 0 and wid > highest then highest = wid end
        end
    end
    local top = math.min(highest + 1, 10)

    local ok, ws = pcall(hl.get_active_workspace)
    local id = ok and ws and tonumber(ws.id) or 0
    local nextId
    if id < 1 or id > top then
        nextId = step > 0 and 1 or top
    else
        nextId = (id - 1 + step) % top + 1
    end
    hl.dispatch(hl.dsp.focus({ workspace = nextId }))
end
-- Over three lines each because list-keybinds.sh reads the line after
-- "function()" as the action. On one line it read the next bind's desc instead,
-- and the Keybindings page showed SUPER+SHIFT+Tab as "-- Macswitcher".
-- desc: Next workspace (1 to highest occupied + 1, wraps)
hl.bind(mainMod .. " + Tab", function()
    cycleWorkspace(1)
end)
-- desc: Previous workspace (1 to highest occupied + 1, wraps)
hl.bind(mainMod .. " + SHIFT + Tab", function()
    cycleWorkspace(-1)
end)

-- Macswitcher
-- desc: Next window in the switcher
hl.bind("ALT + Tab",         hl.dsp.exec_cmd("echo \"next\"    | socat - UNIX-CONNECT:/tmp/macswitcher.sock"))
-- desc: Previous window in the switcher
hl.bind("ALT + SHIFT + Tab", hl.dsp.exec_cmd("echo \"prev\"    | socat - UNIX-CONNECT:/tmp/macswitcher.sock"))
-- bindrt = release + transparent (r + t)
-- desc: Confirms the switcher selection
hl.bind("ALT + Alt_L",       hl.dsp.exec_cmd("echo \"confirm\" | socat - UNIX-CONNECT:/tmp/macswitcher.sock"), { release = true, transparent = true })

-- Move/resize windows with mainMod + LMB/RMB and dragging
-- bindm = mouse bind ({ mouse = true })
-- desc: Drags the window with the mouse
hl.bind(mainMod .. " + mouse:272", hl.dsp.window.drag(),   { mouse = true })
-- desc: Resizes the window with the mouse
hl.bind(mainMod .. " + R",         hl.dsp.window.resize(), { mouse = true })
-- SUPER + A's old bind removed: it ran ~/.config/scripts/hymission-fix.sh, which
-- does not exist (never written), and the hymission plugin is not loaded either.
-- The key was doing nothing at all. No plugin is loaded now. It is EVE's voice
-- key since 2026-11-05.

-- Window mode: floating -> tiling -> scrolling -> floating, for every window.
-- SUPER + SHIFT + L since 2026-10-29, when scrolling made it a three-way
-- cycle; it was SUPER + T as a floating/tiling flip, and SUPER + T is free now.
-- (The old plugin:xtd:throwunfocused bind on SUPER + T in the .conf was long
-- dead.) Same script and same store as the settings menu's Window mode row.
-- desc: Cycles the window mode: floating, tiling, scrolling
hl.bind("SUPER + SHIFT + L", hl.dsp.exec_cmd("~/.config/scripts/toggle-layout.sh"))

------------------------------------------------------------------
-- Brightness and Volume controls
------------------------------------------------------------------

-- Volume
-- desc: Mutes and unmutes the volume
hl.bind("F1", hl.dsp.exec_cmd("pactl set-sink-mute @DEFAULT_SINK@ toggle && qs -p ~/.config/shell ipc call osd volume"))
-- desc: Lowers the volume
hl.bind("F2", hl.dsp.exec_cmd("pactl set-sink-volume @DEFAULT_SINK@ -5% && qs -p ~/.config/shell ipc call osd volume"), { repeating = true })
-- desc: Raises the volume
hl.bind("F3", hl.dsp.exec_cmd("wpctl set-volume -l 1.0 @DEFAULT_AUDIO_SINK@ 5%+ && qs -p ~/.config/shell ipc call osd volume"), { repeating = true })

-- Brightness
-- desc: Lowers the screen brightness
hl.bind("F4", hl.dsp.exec_cmd("brightnessctl set 10%- && qs -p ~/.config/shell ipc call osd brightness"), { repeating = true })
-- desc: Raises the screen brightness
hl.bind("F5", hl.dsp.exec_cmd("brightnessctl set +10% && qs -p ~/.config/shell ipc call osd brightness"), { repeating = true })

-- Keyboard backlight (unchanged)
-- desc: Toggles the keyboard backlight
hl.bind("F7", hl.dsp.exec_cmd("~/.config/scripts/kbdbacklight_toggle.sh"))

-- Mic mute (with OSD). Repeating, and NOT locked: this was the
-- one bind that worked on the lock screen, which let anyone at a locked machine
-- unmute the mic. Ahaan, 2026-11-05: nothing works until the password or fingerprint.
-- Routed through micmute-led.sh for the bar's OSD. The keyboard's mic LED is
-- the kernel's own (lit = muted) since 2026-11-07; see that script.
-- desc: Mutes and unmutes the microphone
hl.bind("F9", hl.dsp.exec_cmd("~/.config/scripts/micmute-led.sh toggle"), { repeating = true })

------------------------------------------------------------------
-- Random Tools
------------------------------------------------------------------
-- Emoji Picker (finder/, emoji mode)
-- desc: Opens the emoji picker
hl.bind("SUPER + period", hl.dsp.exec_cmd("echo \"open:emoji\" | socat - UNIX-CONNECT:/tmp/finder.sock"))

-- Reminders (shell/Reminders.qml). Grows the bar's centre island down with the
-- reminders and a box that asks how many minutes, then what -- the old prompt
-- pill's two steps, which this replaced on 2026-10-21. A toggle, like the todo
-- list's bind. Routed through the shell's IPC socket rather than a script,
-- because the panel is a layer surface the shell already owns.
-- desc: Toggles the reminders
hl.bind("SUPER + SHIFT + R", hl.dsp.exec_cmd("qs -p ~/.config/shell ipc call reminder toggle"))

-- The notification center (shell/Notifications.qml), a centre-island tenant
-- since 2026-10-26: everything that arrived, newest first, Enter to open one.
-- It was a dropdown under the bar's arch button, which opens the settings
-- menu now. A toggle, like the reminders' bind above.
-- desc: Toggles the notification center
hl.bind("SUPER + SHIFT + N", hl.dsp.exec_cmd("qs -p ~/.config/shell ipc call notifications toggle"))

-- Calendar (shell/Calendar.qml). The month in the centre island -- what a click
-- on the bar's clock opens, from the keyboard. Arrows move by month and year.
-- desc: Toggles the calendar
hl.bind("SUPER + SHIFT + C", hl.dsp.exec_cmd("qs -p ~/.config/shell ipc call calendar toggle"))

-- Todo list (shell/Todo.qml). Grows the bar's centre island down with the
-- tasks and a new-task box that already has the cursor. A toggle: the same
-- combo closes it, as does Esc or a click anywhere else.
-- desc: Toggles the todo list
hl.bind("SUPER + SHIFT + T", hl.dsp.exec_cmd("qs -p ~/.config/shell ipc call todo toggle"))

-- Quick notes (shell/Notes.qml, 2026-11-11). One page of plain text in the
-- same island, cursor at the end; same toggle semantics as the todo list.
-- desc: Toggles quick notes
hl.bind("SUPER + SHIFT + W", hl.dsp.exec_cmd("qs -p ~/.config/shell ipc call notes toggle"))

-- Gita reader (shell/Gita.qml). Same island, same toggle semantics as the
-- todo list above; until now the bar button was its only way in.
-- desc: Toggles the Gita reader
hl.bind("SUPER + SHIFT + G", hl.dsp.exec_cmd("qs -p ~/.config/shell ipc call gita toggle"))

-- Music player (shell/Music.qml). Same island, same toggle semantics. Inside:
-- Space play/pause, Ctrl+Left/Right previous/next, S shuffle, R repeat.
-- desc: Toggles the music player
hl.bind("SUPER + SHIFT + M", hl.dsp.exec_cmd("qs -p ~/.config/shell ipc call music toggle"))

-- Voice-to-text (voxtype). Press once to start recording, press again to stop
-- and transcribe at the cursor. This was push-to-talk (a press bind for
-- `record start` plus a release bind for `record stop`) until 2026-09-21;
-- Ahaan wanted a toggle, so one bind on `record toggle` replaces both. Keep it
-- to ONE bind -- the old pair was only legal because the two differed by the
-- `release` flag; two press binds on one key is not.
--
-- No `repeating` flag, so holding the key fires the toggle exactly once --
-- otherwise a held key would flip record/stop on every autorepeat tick.
--
-- Verified live before deploying (state file at $XDG_RUNTIME_DIR/voxtype/state,
-- which is also what the bar's indicator watches):
--     toggle -> "recording";  toggle -> "transcribing";  cancel -> "idle"
--
-- The daemon must be running (`systemctl --user enable --now voxtype`) or the
-- bind is a silent no-op: `record toggle` just signals an existing daemon.
-- desc: Toggles voice typing on/off
hl.bind("CTRL + period", hl.dsp.exec_cmd("voxtype record toggle"))

------------------------------------------------------------------
-- PUSH-TO-TALK (Right Alt): hold to record, release to transcribe
------------------------------------------------------------------
-- Alongside the toggle above, not instead of it (2026-11-07, Ahaan). Right Alt
-- rather than Left because Left Alt is in every app's shortcuts, and a held Alt
-- there would start dictation under Alt+Tab or Alt+Left; kb_options in INPUT
-- takes Right Alt out of Alt altogether.
--
-- Not an hl.bind, deliberately. A press/release pair on a modifier key depends
-- on what modmask Hyprland reports for the modifier's own press and release,
-- and binds cannot be exercised without a physical key: wtype-injected keys
-- reach the input.keyboard.key event but never fire binds (measured: an F24
-- bind with a Lua callback did not run, the event did). This handler can be
-- tested, and it sees the raw key: (xkb keycode, ?, 1 down / 0 up). Measured on
-- 0.57.1: one down and one up per hold, no autorepeat events (a 700 ms hold).
-- The cost: it cannot be moved from Settings › Keybindings. It is listed there
-- (2026-11-10) as a fixed row that list-keybinds.sh adds by hand.
--
-- 108 is xkb's <RALT> (evdev KEY_RIGHTALT 100 + 8), the same on every Linux
-- keyboard and unchanged by keyd, which only remaps capslock here.
--
-- Guards, each for a way this could type into the wrong place:
--   * only from "idle": a hold during SUPER+Z's toggle or EVE's SUPER+A
--     dictation must not stop it on release. No state file means the daemon
--     is off (Settings › Voice typing), and record start would be a no-op.
--   * not while locked: the event fires regardless of the session lock, and a
--     transcript would be typed into the password field. The lock screen
--     leaves its pid in lockscreen.pid; check that pid is still the lockscreen.
--   * a tap under TAP_MS cancels instead of transcribing. voxtype has no
--     minimum length, and Parakeet would be loaded to transcribe a quarter
--     second of silence. Lua has no millisecond clock, so a oneshot timer per
--     press marks the hold "long"; a generation counter makes a stale timer
--     from an earlier press harmless.
do
    local RALT    = 108
    local TAP_MS  = 250
    local runtime = os.getenv("XDG_RUNTIME_DIR") or "/tmp"

    local function read(path, fmt)
        local f = io.open(path, "r")
        if not f then return nil end
        local s = f:read(fmt or "l")
        f:close()
        return s
    end

    local function session_locked()
        local pid = read(runtime .. "/lockscreen.pid")
        if not pid or not pid:match("^%d+$") then return false end
        local cmd = read("/proc/" .. pid .. "/cmdline", "a")
        return cmd ~= nil and cmd:find("lockscreen", 1, true) ~= nil
    end

    local ptt = { rec = false, long = false, gen = 0 }

    -- A config reload re-runs this file. If the Lua state survives it, the old
    -- subscription would still be live and every press would start twice, so
    -- drop it first; if the state does not survive, there is nothing to drop.
    if _G.__hyprahaan_ptt then pcall(function() _G.__hyprahaan_ptt:remove() end) end

    _G.__hyprahaan_ptt = hl.on("input.keyboard.key", function(code, _, pressed)
        if code ~= RALT then return end
        if pressed == 1 then
            if ptt.rec then return end
            if read(runtime .. "/voxtype/state") ~= "idle" then return end
            if session_locked() then return end
            ptt.rec, ptt.long = true, false
            ptt.gen = ptt.gen + 1
            local mine = ptt.gen
            -- Kept in ptt so nothing can collect it mid-hold. One cold hold in
            -- testing cancelled when it should have stopped; it did not recur
            -- in 11 more (5 cold), and a forced collectgarbage() mid-hold did
            -- not reproduce it, so this is insurance, not a proven fix.
            ptt.timer = hl.timer(function()
                if ptt.gen == mine then ptt.long = true end
            end, { timeout = TAP_MS, type = "oneshot" })
            hl.exec_cmd("voxtype record start")
        else
            if not ptt.rec then return end
            ptt.rec = false
            ptt.gen = ptt.gen + 1
            hl.exec_cmd(ptt.long and "voxtype record stop" or "voxtype record cancel")
        end
    end)
end

-- Btop
-- desc: Opens btop
hl.bind("F12", hl.dsp.exec_cmd("kitty --title btop -e zsh -i -c btop"))

-- Screenshot Utilities
-- Routed through screenshot.sh rather than calling hyprshot directly, to
-- replace hyprshot's own notification (which names the full timestamped path)
-- with a short one. The script is also where the "did it actually save?" test
-- lives, because hyprshot's exit status cannot answer it -- see the comment at
-- the top of the script.
-- desc: Screenshots a region
hl.bind("F11",         hl.dsp.exec_cmd("~/.config/scripts/screenshot.sh region"))
-- desc: Screenshots the focused window
hl.bind("ALT + Print", hl.dsp.exec_cmd("~/.config/scripts/screenshot.sh window"))
-- desc: Screenshots the whole screen
hl.bind("Print",       hl.dsp.exec_cmd("~/.config/scripts/screenshot.sh output"))

-- Screen recording (scripts/screenrecord.sh, gpu-screen-recorder underneath).
-- A TOGGLE on one key: press to start, press again to stop. That is the whole
-- reason it is not three binds like the screenshots above -- a recording that
-- has started is a thing you need to be able to STOP, and hunting for a second
-- keybind while the take runs is exactly when you will not find it. The bar
-- grows a red dot while it records (Bar.qml, the `srec` block) which is
-- clickable for the same reason, and Settings -> Tools -> Capture turns its
-- Screenrecord row into "Stop recording". Three brakes, one accelerator.
--
-- Since 2026-12-21 (Ahaan: "make my super print key which starts a recording
-- open that bar now") the accelerator half opens the floating capture bar
-- (shell/CaptureBar.qml) instead of starting a take on the defaults, so the
-- target, soundtrack, mic and webcam are chosen every time. Mid-take the same
-- key brings the bar back on its Stop button (Ahaan's call), and the stop
-- trims the take back to the moment the bar appeared, so it is not filmed.
-- The bar's red dot stays the one-click stop.
-- desc: Opens the capture bar (mid-recording: its Stop button)
hl.bind("SUPER + Print", hl.dsp.exec_cmd("qs -p ~/.config/shell ipc call capture record"))

-- OCR (scripts/ocr-region.sh). Same region gesture as F11 above, but the text
-- inside the box lands on the clipboard instead of a PNG landing in Pictures —
-- which is why it sits on the same key with a modifier rather than somewhere
-- unrelated. Needs tesseract-data-eng; the script says so if it is missing.
-- desc: Extracts text from a selected region (OCR)
hl.bind("ALT + F11",   hl.dsp.exec_cmd("~/.config/scripts/ocr-region.sh"))

-- Colorpicker
-- desc: Picks a colour from the screen
hl.bind("ALT + C", hl.dsp.exec_cmd("hyprpicker -a"))

-- Clipboard (finder/, clipboard mode)
-- desc: Opens clipboard history
hl.bind("SUPER + V", hl.dsp.exec_cmd("echo \"open:clipboard\" | socat - UNIX-CONNECT:/tmp/finder.sock"))

-- Settings (finder/, settings mode). Install/remove/update, monitors,
-- keybindings, titlebar, default apps, font, icon theme and GTK theme —
-- see finder/Settings.qml for the tree and scripts/ui-prefs.sh for what
-- each choice actually does.
-- desc: Opens settings
hl.bind(mainMod .. " + Return", hl.dsp.exec_cmd("echo \"open:settings\" | socat - UNIX-CONNECT:/tmp/finder.sock"))

-- Power Menu (finder/, powermenu mode)
-- desc: Opens the power menu
hl.bind(mainMod .. " + Escape", hl.dsp.exec_cmd("echo \"open:powermenu\" | socat - UNIX-CONNECT:/tmp/finder.sock"))

-- Idle Inhibitor
-- desc: Toggles the idle inhibitor (Always Awake)
hl.bind(mainMod .. " + I", hl.dsp.exec_cmd("~/.config/scripts/idle-inhibitor.sh"))

-- Toggle all Quickshell shells (macshell/taskbar/finder): kills
-- them if any are alive, relaunches them if all are dead. Deliberately
-- excludes lockscreen/ — see toggle-shells.sh for why.
-- desc: Restarts the bar, dock and launcher
hl.bind(mainMod .. " + K", hl.dsp.exec_cmd("~/.config/scripts/toggle-shells.sh"))

-- Power Profiles (finder/, powerprofiles mode)
-- desc: Opens power profiles
hl.bind(mainMod .. " + B", hl.dsp.exec_cmd("echo \"open:powerprofiles\" | socat - UNIX-CONNECT:/tmp/finder.sock"))

-- Toggle Touchpad
-- desc: Toggles the touchpad
hl.bind("F6", hl.dsp.exec_cmd("~/.config/scripts/toggle-touchpad.sh"))

-- LockScreen — replaced by the Quickshell lockscreen/ app (1:1 visual port
-- of the old hyprlock.conf, see that project directory). Old bind:
-- hl.bind(mainMod .. " + L", hl.dsp.exec_cmd("hyprlock"))
-- Goes through lockscreen-launch.sh, not a bare `quickshell -c ...`, since
-- it must guard against double-launch without ever pkill-ing an existing
-- instance (killing a live WlSessionLock process leaves the compositor
-- permanently locked with nothing listening) — see that script's comment.
-- desc: Locks the screen
hl.bind(mainMod .. " + L", hl.dsp.exec_cmd("~/.config/lockscreen/lockscreen-launch.sh"))

-- There is no wallpaper-picker bind any more. ALT + W opened finder's wallpaper
-- mode; on 2026-09-15 the picker became a settings page (SUPER + Return, then
-- Theme -> Wallpapers, which splits it into "By palette" and "All") and Ahaan
-- asked for the bind to go with it. Written down rather than deleted silently
-- because ALT + W is now free, and because keybinds.sh keys its overrides on
-- the DECLARED combo — a bind that vanishes from this file takes any
-- reassignment of it with it.

------------------------------------------------------------------
-- WINDOW RULES
------------------------------------------------------------------
-- Each `windowrule { ... }` block becomes one hl.window_rule({...}).
-- `match:class` / `match:title` become a `match = { class=..., title=... }`
-- table; the action keys (float, size, move, center, ...) sit alongside it.

-- SIZES AND POSITIONS ARE RELATIVE TO THE MONITOR, never raw pixels: a rule
-- written in pixels is tuned to one panel at one scale, and the same rule opens
-- windows wider than the screen on a smaller one. `size` and `move` take
-- Hyprland's expression strings, "(monitor_w*<fraction>)" and
-- "(monitor_h*<fraction>)", where monitor_w/monitor_h are the LOGICAL size --
-- the same space `hyprctl clients` reports, so a scale change moves them.
--
-- Measured 2026-09-03 on 0.56.2, by adding rules to the live session with
-- `hyprctl eval` and reading geometry back from `hyprctl clients -j`:
--
--   * The expression is re-evaluated PER WINDOW, not baked in at parse time.
--     One rule of monitor_w*0.5 gave 720 at scale 2 (logical 1440) and 800 at
--     scale 1.8 (logical 1600) with no reload in between. That is the whole
--     point: changing scale in the taskbar's display panel re-lays-out every
--     window opened afterwards, with nothing else to keep in sync.
--   * The result is ROUNDED, not truncated: monitor_w*0.65972 is 949.9968 and
--     lands on 950. So the fractions below carry only as many decimals as it
--     takes to round-trip to the pixel value each rule was tuned at.
--   * Parentheses are optional and mixing forms is allowed ({"(monitor_w*0.5)",
--     300} works), but every rule here is written the same way on purpose.
--   * "50%", "50% 50%" and {0.5, 0.5} all FAIL, and fail silently -- 20x20 or
--     0x0, no parse error and no log line. The percentage syntax from the old
--     hyprlang config did not survive the move to Lua. Don't retry it.
--
-- The fractions were derived from the pixel values these rules were tuned at,
-- against a 1440x810 logical screen (this panel, 2880x1620 at scale 2), and
-- every one round-trips exactly there -- so the layout is unchanged on this
-- machine and proportional everywhere else.
--
-- The DISPATCHERS do not take these expressions -- hl.dsp.window.resize with a
-- "(monitor_w*0.5)" string silently no-ops. That is why SUPER+D's geometry is
-- computed in scripts/window-zoom.sh instead of written here.

-- Remember the size you manually resized for floating windows (per class + title)
hl.window_rule({
    name  = "remember-float-size",
    match = { class = ".*" },
    persistent_size = true,
})

-- Global: Float everything by default + sensible default size + center new windows
--
-- Deliberately a GLOBAL (no `local`), not a throwaway call: toggle-layout.sh
-- used to flip this rule's `float = on/off` by sed-editing hyprland.conf and
-- `hyprctl reload`-ing — dead now that hyprland.lua is the active config
-- (sed-editing the old .conf no longer does anything). Instead the script
-- flips this rule at runtime with:
--   hyprctl eval 'globalFloatRule:set_enabled(false)'  -- new windows tile
--   hyprctl eval 'globalFloatRule:set_enabled(true)'   -- new windows float
-- (relies on hyprctl eval/dispatch running in the same persistent Lua state
-- that loaded this config, so this global stays reachable — the same
-- mechanism the official example uses for e.g. `closeWindowBind:set_enabled(false)`.
-- Verify with `hyprctl repl 'globalFloatRule'` after a reload if it misbehaves.)
--
-- Why floating is a RULE and not an hl.layout.register() custom layout —
-- tried 2026-10-29 in a nested 0.56.2 and dropped. A Lua layout is a TILED
-- algorithm (CLuaTiledAlgorithm : ITiledAlgorithm) and Lua sees only
-- recalculate(ctx) and layout_msg; drag, resize and new-window events stay in
-- C++. Measured: target:set_box() does hold windows at free, overlapping
-- positions, but `window.resize` on one re-ran recalculate with target.box
-- unchanged (the delta never reaches Lua, so SUPER+R and border-resize are
-- lost), `window.move` did nothing at all, and `size`/`move` window rules —
-- every per-app placement below — are ignored for tiled windows. It cannot
-- feel the same, so the mode switch stays this rule plus general.layout.
globalFloatRule = hl.window_rule({
    name   = "global-float",
    match  = { class = ".*" },
    float  = true,
    -- Default size AND position, relative to the monitor. Retuned 2026-10-16
    -- to a window Ahaan had sized and placed by hand and kept: Magpie, measured
    -- live (`hyprctl clients -j`) at 1080 x 675 logical px, top-left at
    -- (17, 59), on this 1440 x 810 panel. All four round-trip exactly here:
    --   1440*0.75   = 1080         810*0.8333 = 674.97 -> 675
    --   1440*0.0118 = 16.99 -> 17  810*0.0728 = 58.97  -> 59
    -- y=59 sits just under the bar's 44 px reserved strip.
    --
    -- `move` replaces the old `center = true`: the reference window is pinned
    -- near the top-left, not centred, and the two keys would fight.
    --
    -- History: 0.66 x 0.679 (950 x 550) centred, then 2026-09-20 0.6514 x 0.7
    -- (938 x 567, the system-update kitty) centred.
    --
    -- This is the fallback for apps with NO rule of their own. Rules below
    -- that set their own `size`/`move`/`center` override it; a plain kitty
    -- inherits this size but kitty-float re-centres it.
    size   = {"(monitor_w*0.75)", "(monitor_h*0.8333)"},
    move   = {"(monitor_w*0.0118)", "(monitor_h*0.0728)"},
})

-- Window mode, carried across reloads.
--
-- WIN_WINDOW_MODE (winMode, near the top) is written by scripts/window-rules.sh,
-- from the Window mode row at the top of the settings menu's Window rules page
-- and from SUPER+SHIFT+L, which goes through the same script. Tiling and
-- scrolling both mean this rule OFF; they differ only in general.layout. Without this lookup the mode lasted only
-- until the next `hyprctl reload` — a wallpaper change, a monitor hotplug, a
-- font being picked — because a reload re-parses this file and the rule above
-- comes back enabled. That happens several times a session, and it put a tiled
-- desktop back to floating with nothing on screen saying so.
--
-- Deliberately NOT `enabled = false` inside the table above: the state belongs
-- to the store, not to the rule's declaration, and this keeps the rule itself
-- reading the same on every machine.
--
-- Wrapped in pcall because this file is the one thing on the machine that
-- cannot afford a parse error: a config that throws partway through silently
-- drops every keybind after that point, which is a session you cannot use to
-- fix it. Losing the restore is a desktop that floats when it should tile.
-- Losing the binds is a desktop you cannot type into.
if winMode ~= "floating" then
    pcall(function() globalFloatRule:set_enabled(false) end)
end

-- Kitty (terminal)
--
-- No `size` key on purpose. Since 2026-09-20 a plain kitty INHERITS
-- global-float's default (0.75 x 0.8333, 1080 x 675 logical on this panel) so the
-- terminal matches every other app that has no rule of its own. It previously
-- set 0.521 x 0.531 (750 x 430); that number is recorded here rather than
-- deleted because the about-float measurement further down was taken against
-- it, and the arithmetic there still depends on knowing what it was.
--
-- The title-matched kitty rules below (kitty-tools, settings-tools, about,
-- btop) keep their own sizes deliberately: those are sized to what runs inside
-- them, not to taste, so they do not follow this.
--
-- Note this rule does not win on its own anyway -- `remember-float-size` above
-- sets persistent_size for every class, so a kitty whose class+title you have
-- resized by hand comes back at the size you left it at, not at this default.
hl.window_rule({
    name   = "kitty-float",
    match  = { class = "^(kitty)$" },
    center = true,
})

-- Browsers
hl.window_rule({
    name  = "browsers-float",
    match = { class = "^(librewolf|brave-browser|chromium)$" },
    size  = {"(monitor_w*0.868)", "(monitor_h*0.815)"},
    move  = {"(monitor_w*0.066)", "(monitor_h*0.089)"},
})

-- Zen Browser
hl.window_rule({
    name   = "zen-float",
    match  = { class = "^(zen)$" },
    size   = {"(monitor_w*0.781)", "(monitor_h*0.79)"},
    move   = {"(monitor_w*0.029)", "(monitor_h*0.105)"},
})

-- Opentern (~/projects/opentern) opens at SUPER+D's geometry. Ahaan,
-- 2026-10-22: "set the default window size for opentern to whatever super D
-- sets to". window-zoom.sh computes that box at runtime from the reserved
-- insets, gaps_out and border_size; a rule can't run the script, so these are
-- its output on this panel (`WINDOW_ZOOM_DRY=1`: 1430 x 761 at (5, 44), with
-- reserved top 42, gap 3, border 2) as fractions, all four round-tripping:
--   1440*0.99306  = 1430.006 -> 1430   810*0.93951 = 761.00 -> 761
--   1440*0.003472 = 4.9997   -> 5      810*0.054321 = 44.000 -> 44
-- (Re-measured 2026-10-31 when the bar's zone went 44 -> 42: 1430 x 761 at
-- (5, 44); it was 1430 x 759 at (5, 46).)
-- Proportional elsewhere, so on another panel it lands NEAR the zoomed box,
-- not exactly on it — the bar's zone and the gaps don't scale with the screen.
--
-- The compact bar (ui.conf BAR_STYLE, 2026-12-15) reserves 34, not 42, so its
-- box is 1430 x 769 at (5, 36): 810*0.94939 = 769.006, 810*0.044445 = 36.0005.
-- ui-prefs.sh reloads the compositor on a style change so this is re-read.
local barCompact = ui.BAR_STYLE == "compact"
hl.window_rule({
    name   = "opentern-float",
    -- The dev build too (app id "opentern-dev", ~/.local/bin/opentern-dev;
    -- Ahaan, 2026-12-07: "add dev to the super d rule too").
    match  = { class = "^(opentern|opentern-dev)$" },
    size   = {"(monitor_w*0.99306)", barCompact and "(monitor_h*0.94939)" or "(monitor_h*0.93951)"},
    move   = {"(monitor_w*0.003472)", barCompact and "(monitor_h*0.044445)" or "(monitor_h*0.054321)"},
})

-- Kitty-based tools
hl.window_rule({
    name   = "kitty-tools-float",
    match  = { class = "^(kitty)$", title = "^(bluetui|impala|pulsemixer|wiremix|calcurse)$" },
    center = true,
    size   = {"(monitor_w*0.604)", "(monitor_h*0.617)"},
})

-- Settings-menu tools. Everything the settings menu cannot do inside finder —
-- an fzf picker with a preview pane, the web-app form, a sudo prompt — gets a
-- terminal, and a plain kitty is too small to split a preview pane inside --
-- 750 x 430 under the old kitty-float size, 938 x 567 under the global default
-- it inherits since 2026-09-20, against this rule's 1036 x 608 (MEASURED live,
-- three samples -- not the 1037 the fractions predict: 1440*0.72 = 1036.8 lands
-- on 1036 here, though btop-float's 969.984 rounds up to 970 as the note at the
-- top of this section says it should. Unexplained, 1 px, left alone). Matched on the
-- titles finder/Settings.qml spawns them with.
hl.window_rule({
    name   = "settings-tools-float",
    match  = { class = "^(kitty)$",
               title = "^(pkg-install|pkg-aur-install|pkg-remove|flatpak-install|flatpak-remove|system-update|webapp-install|webapp-remove|backup-setup)$" },
    center = true,
    size   = {"(monitor_w*0.72)", "(monitor_h*0.75)"},
})

-- About (fastfetch, via the settings menu).
--
-- Sized to the CONTENT, which is 26 rows by 112 columns (measured:
-- `fastfetch --pipe | wc -l` and `| wc -L`, ANSI stripped). Cell size measured
-- the only way that is honest — by asking a real kitty. Measured when
-- kitty-float still set its own 0.521 x 0.531: such a kitty came up 750 x 430
-- logical px and reported 81 x 20 from `stty size` (kitty-float has since
-- dropped its size and inherits the global default, so re-measuring today would
-- start from 938 x 567 — the CELL size below is unchanged either way, being a
-- property of the font, not of the window).
-- Its padding is 5 either side, so a cell is (750-10)/81 =
-- 9.14 px wide and (430-10)/20 = 21 px tall. 114 cols x 28 rows (content plus
-- the "press any key" line and a margin) is then 1052 x 598, which over this
-- panel's 1440 x 810 logical size is the two fractions below.
--
-- Fractions rather than pixels for the same reason all 41 rules above use them:
-- they are re-evaluated per window, so this stays right at another resolution
-- or scale. It does NOT follow a font change — the cell size is a property of
-- the font kitty is drawing with, so picking a much wider font under
-- Settings -> Fonts would want these numbers re-measured.
hl.window_rule({
    name   = "about-float",
    match  = { class = "^(kitty)$", title = "^(about)$" },
    center = true,
    size   = {"(monitor_w*0.7361)", "(monitor_h*0.7407)"},
})

-- The About sigil (shell/About.qml), a Quickshell FloatingWindow since
-- 2026-10-21 — about-float above is the kitty+fastfetch page it replaced, left
-- as the way back. Fixed pixels, not monitor fractions: 980x550 is what its
-- rings were tuned at, and it is only the OPENING size — the window resizes
-- and tiles like any other (min 720x420, set by the window itself). Without
-- the rule global-float placed it top-left, measured at (67,122).
hl.window_rule({
    name   = "about-sigil",
    match  = { class = "^(org\\.quickshell)$", title = "^(About)$" },
    center = true,
    size   = {"980", "550"},
})

-- Btop
hl.window_rule({
    name   = "btop-float",
    match  = { class = "^(kitty)$", title = "^(btop)$" },
    center = true,
    size   = {"(monitor_w*0.6736)", "(monitor_h*0.679)"},
})

-- MPV
hl.window_rule({
    name   = "mpv-float",
    match  = { class = "^(mpv)$" },
    size   = {"(monitor_w*0.5556)", "(monitor_h*0.556)"},
    center = true,
})

-- Zathura (PDF viewer)
hl.window_rule({
    name   = "zathura-float",
    match  = { class = "^(org.pwmt.zathura)$" },
    center = true,
    size   = {"(monitor_w*0.604)", "(monitor_h*0.802)"},
})

-- Calculator
hl.window_rule({
    name  = "calc-float",
    match = { class = "^(org.gnome.Calculator)$" },
    size  = {"(monitor_w*0.264)", "(monitor_h*0.759)"},
    move  = {"(monitor_w*0.685)", "(monitor_h*0.127)"},
})

-- Calendar
hl.window_rule({
    name  = "calendar-float",
    match = { class = "^(org.gnome.Calendar)$" },
    size  = {"(monitor_w*0.4306)", "(monitor_h*0.741)"},
    move  = {"(monitor_w*0.007)", "(monitor_h*0.093)"},
})

-- imv
hl.window_rule({
    name   = "imv-float",
    match  = { class = "^(imv)$" },
    size   = {"(monitor_w*0.486)", "(monitor_h*0.494)"},
    center = true,
})

-- Browser upload files
hl.window_rule({
    name   = "file-upload-float",
    match  = { class = "^(xdg-desktop-portal-gtk|Firefox)$", title = "^(Open Files|File Upload)$" },
    float  = true,
    center = true,
})

-- Nomacs
hl.window_rule({
    name        = "nomacs-float",
    match       = { class = "^(org.nomacs.ImageLounge)$" },
    workspace   = "special:magic",
    no_blur     = true,
    border_size = 1,
    no_shadow   = true,
})

-- Evince Docs
hl.window_rule({
    name  = "evince-float",
    match = { class = "^(org.gnome.Evince)$" },
    size  = {"(monitor_w*0.5556)", "(monitor_h*0.827)"},
    move  = {"(monitor_w*0.4375)", "(monitor_h*0.093)"},
})

-- Papers Docs
hl.window_rule({
    name  = "papers-float",
    match = { class = "^(org.gnome.Papers)$" },
    size  = {"(monitor_w*0.5556)", "(monitor_h*0.827)"},
    move  = {"(monitor_w*0.4375)", "(monitor_h*0.093)"},
})

-- Camera
hl.window_rule({
    name   = "camera-float",
    match  = { class = "^(org.gnome.Snapshot)$" },
    center = true,
    size   = {"(monitor_w*0.514)", "(monitor_h*0.519)"},
})

-- Spotify
-- class matches both "Spotify" (old XWayland WM_CLASS) and "spotify" (native
-- Wayland app-id, used since ~/.config/spotify-flags.conf added
-- --ozone-platform=wayland to fix a blurry cursor over the XWayland surface)
--
-- No `float = true` in these three (removed 2026-11-21). They carried it from
-- before the window modes existed, when everything floated anyway, so it was
-- redundant then; once tiling/scrolling switch global-float off it became the
-- one thing still floating these players -- Spotsie opened floating in the
-- scrolling layout. Floating now comes from global-float like every other app,
-- so these follow the window mode; size/move apply only while floating.
hl.window_rule({
    name  = "spotify-float",
    match = { class = "^([Ss]potify)$" },
    size  = {"(monitor_w*0.833)", "(monitor_h*0.827)"},
    move  = {"(monitor_w*0.007)", "(monitor_h*0.093)"},
})
hl.window_rule({
    name  = "spotifast-float",
    match = { class = "^(spotifast)$" },
    size  = {"(monitor_w*0.833)", "(monitor_h*0.827)"},
    move  = {"(monitor_w*0.007)", "(monitor_h*0.093)"},
})
hl.window_rule({
    name  = "spotsie-float",
    match = { class = "^(spotsie)$" },
    size  = {"(monitor_w*0.833)", "(monitor_h*0.827)"},
    move  = {"(monitor_w*0.007)", "(monitor_h*0.093)"},
})

-- Codium
hl.window_rule({
    name  = "codium-float",
    match = { class = "^(codium)$" },
    size  = {"(monitor_w*0.7986)", "(monitor_h*0.802)"},
    move  = {"(monitor_w*0.082)", "(monitor_h*0.109)"},
})

-- TRW
hl.window_rule({
    name  = "TRW-float",
    match = { class = "^(chrome-app.jointherealworld.com__checklist-Default)$" },
    size  = {"(monitor_w*0.9896)", "(monitor_h*0.895)"},
    move  = {"(monitor_w*0.005)", "(monitor_h*0.095)"},
})

-- Tradingview
hl.window_rule({
    name  = "tradingview-float",
    match = { class = "^(chrome-www.tradingview.com__chart_lCRrEItS_-Default)$" },
    size  = {"(monitor_w*0.9896)", "(monitor_h*0.895)"},
    move  = {"(monitor_w*0.005)", "(monitor_h*0.095)"},
})

-- Instagram
hl.window_rule({
    name   = "instagram-float",
    match  = { class = "^(chrome-www.instagram.com__-Default)$" },
    size   = {"(monitor_w*0.66)", "(monitor_h*0.679)"},
    center = true,
})

-- Whatsapp
hl.window_rule({
    name  = "whatsapp-float",
    match = { class = "^(chrome-web.whatsapp.com__-Default)$" },
    size  = {"(monitor_w*0.833)", "(monitor_h*0.827)"},
    move  = {"(monitor_w*0.004)", "(monitor_h*0.093)"},
    -- Keep frame callbacks coming while the window's workspace is hidden.
    -- Without them Chromium marks the page occluded/hidden and the outgoing
    -- camera feed of a video call freezes the moment you switch workspace.
    -- Capped by misc:render_unfocused_fps (15) while off-screen.
    render_unfocused = true,
})

-- Chatgpt
hl.window_rule({
    name   = "chatgpt-float",
    -- The class is the address the launcher opens. chat.openai.com only forwards
    -- to chatgpt.com now; matched as well, for a window opened by the old one.
    match  = { class = "^(chrome-(chatgpt|chat.openai).com__-Default)$" },
    size   = {"(monitor_w*0.632)", "(monitor_h*0.679)"},
    center = true,
})

-- Grok
hl.window_rule({
    name   = "grok-float",
    match  = { class = "^(chrome-grok.com__-Default)$" },
    size   = {"(monitor_w*0.632)", "(monitor_h*0.679)"},
    center = true,
})

-- Claude
hl.window_rule({
    name   = "claude-float",
    match  = { class = "^(chrome-claude.ai__new-Default)$" },
    size   = {"(monitor_w*0.632)", "(monitor_h*0.679)"},
    center = true,
})

-- Coursera
hl.window_rule({
    name  = "coursera-float",
    match = { class = "^(chrome-www.coursera.org__-Default)$" },
    size  = {"(monitor_w*0.9896)", "(monitor_h*0.895)"},
    move  = {"(monitor_w*0.005)", "(monitor_h*0.095)"},
})

-- Prime Video
hl.window_rule({
    name  = "primevideo-float",
    match = { class = "^(chrome-www.primevideo.com__region_eu_storefront-Default)$" },
    size  = {"(monitor_w*0.8264)", "(monitor_h*0.772)"},
    move  = {"(monitor_w*0.054)", "(monitor_h*0.117)"},
})

-- Youtube
hl.window_rule({
    name   = "youtube-float",
    match  = { class = "^(brave-www.youtube.com__-Default)$" },
    size   = {"(monitor_w*0.833)", "(monitor_h*0.802)"},
    center = true,
})

-- Ahaan's own apps: easycalc, docview, allwrite
--
-- Sizes he set by hand and kept, measured live 2026-12-27 at 1440 x 810
-- logical: 414 x 529, 1100 x 740 and 668 x 687. Position is global-float's.
--
-- The rule alone covers a window that OPENS floating. One that opened tiled
-- and is floated later ignores it: measured the same day on a throwaway kitty,
-- SUPER+W gave the client's own 640 x 400, not the rule's size. So the hook
-- below sets the size again whenever one of these goes from tiled to floating,
-- by SUPER+W or by a window mode switch. The dispatcher refuses the
-- "(monitor_w*...)" strings, hence the arithmetic; it lands centred.
local ownAppSizes = {
    ["easycalc"]        = { 0.2875, 0.6531 },
    ["dev.docview.app"] = { 0.7639, 0.9136 },
    ["allwrite"]        = { 0.4639, 0.8481 },
}
for class, f in pairs(ownAppSizes) do
    hl.window_rule({
        name  = class:gsub("%.", "-") .. "-float",
        match = { class = "^(" .. class:gsub("%.", "\\.") .. ")$" },
        size  = {"(monitor_w*" .. f[1] .. ")", "(monitor_h*" .. f[2] .. ")"},
    })
end
-- `changes.float` is set only when the float state itself changed. pcall so a
-- window or monitor vanishing mid-event costs a size, never the config.
pcall(function()
    hl.on("window.update_state", function(w, changes)
        pcall(function()
            local f = w and ownAppSizes[w.class]
            if not f or not w.floating or changes.float == nil then return end
            local m = w.monitor
            hl.dispatch(hl.dsp.window.resize({
                x = math.floor(m.width  / m.scale * f[1] + 0.5),
                y = math.floor(m.height / m.scale * f[2] + 0.5),
                window = "address:" .. w.address,
            }))
        end)
    end)
end)


------------------------------------------------------------------
-- THE CAPTURE SUBMAP
------------------------------------------------------------------
-- A submap holding one bind. While it is active every OTHER key falls through
-- to whatever has keyboard focus — which is what lets finder's reassign box see
-- a combo that is already bound instead of watching that bind fire. Hyprland
-- matches binds before forwarding a key to any client, and exclusive keyboard
-- focus does not change that: without this, rebinding fullscreen to SUPER+Q
-- opened a terminal behind the box.
--
-- LAST IN THE FILE on purpose. Everything above is already registered in the
-- default map by the time this runs, so even if define_submap misbehaves it
-- cannot take the real binds with it — and hl.submap-style helpers that leave
-- the parser "inside" a submap would otherwise swallow every bind after them.
--
-- The one bind is an EMERGENCY EXIT, not a feature. If whatever entered the
-- submap dies while holding it, every bind on the machine is gone and this is
-- the way back. SUPER+SHIFT+Escape rather than plain Escape, because plain
-- Escape has to REACH the box — a bind consumes its key, so binding Escape here
-- would mean the box never learns it was cancelled and would sit there with the
-- submap already reset under it.
--
-- Bound with the ORIGINAL hl.bind, below the wrapper, so no keybinds.conf line
-- can reassign the escape hatch out of existence.
--
-- Guarded, and the guard is the point: this file cannot afford to raise. A
-- Hyprland without define_submap must degrade to "already-bound combos are not
-- capturable", never to a session with three emergency binds.
if type(hl.define_submap) == "function" then
    pcall(function()
        hl.define_submap("capture", function()
            _hl_bind("SUPER + SHIFT + Escape", hl.dsp.submap("reset"))
        end)
    end)
end
