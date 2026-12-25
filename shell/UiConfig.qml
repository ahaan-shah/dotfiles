pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io

// The user's chosen UI font, icon theme and default apps, read live out of
// ~/.config/scripts/ui.conf — the file scripts/ui-prefs.sh writes, which is
// what finder's settings menu drives.
//
// ── Why this file exists four times ───────────────────────────────────────
// taskbar, macshell, finder and lockscreen are four SEPARATE Quickshell
// configs with four separate QML import roots, so there is no shared directory
// a singleton could live in. WalColors.qml is duplicated for exactly the same
// reason and for exactly as long. The four copies must stay identical; the only
// thing that legitimately differs between them is nothing at all.
//
// ── Why a file rather than an IPC push ────────────────────────────────────
// The shells start and stop independently (SUPER+K restarts all three
// persistent ones; the lockscreen is spawned per lock). A push would only reach
// whoever happened to be running. A file plus a watch means a shell that starts
// ten minutes later still comes up with the right font.
//
// Every default below is exactly what this repo hardcoded before ui.conf
// existed, so a machine with no ui.conf renders identically to one that never
// had a settings menu — a missing preference must never produce a blank UI.
QtObject {
    id: root

    readonly property string dir: (Quickshell.env("HOME") || "") + "/.config/scripts"

    property string fontFamily: "JetBrainsMono Nerd Font Propo"
    property string iconTheme:  "Papirus-Dark"
    property string gtkTheme:   ""
    property string browser:    "zen-browser"
    property string terminal:   "kitty"
    property string editor:     "vim"

    // The dock's two preferences (Settings -> Setup -> Dock, 2026-09-26).
    // Only macshell's dock reads them; they live here rather than in a file of
    // their own because ui.conf is already the store every chosen preference
    // goes to, and this is already the thing watching it.
    //   dockHide      "overlap"  hide only while a window reaches the dock's
    //                            edge — what the dock always did before this
    //                 "always"   hidden until the pointer reaches that edge
    //   dockPosition  "bottom" | "left" | "right"
    // Settings.qml also assigns these directly on a press, so the switch moves
    // in the same frame instead of after the inotify round trip; the file read
    // that follows lands the same value.
    property string dockHide:     "overlap"
    // The dock's master switch (Settings -> Setup -> Dock -> Dock, 2026-11-23).
    // "off" does not hide the dock, it UNLOADS it: MacShell.qml's LazyLoader
    // destroys its three per-screen windows (dock, hover preview, Downloads
    // drawer) with their scene graphs, buffers and the 50 ms cursor poll.
    // Ahaan: "turn it off from the quick shell itself so that it saves RAM".
    // "on" builds them again. "on" by default, so no ui.conf means a dock.
    property string dockEnabled:  "on"
    property string dockPosition: "bottom"
    // The app switcher's one preference (Settings -> Setup -> App switcher,
    // 2026-09-28). "off": Alt+Tab leaves special-workspace windows out, as it
    // always had. "on": it lists them, and choosing one moves it to the
    // current workspace rather than following it into the special one.
    // "workspace" (2026-11-07): only the focused workspace's windows.
    property string switcherSpecial: "off"
    // The bar (Settings -> Shell -> Bar, 2026-10-31). Position is top, left
    // or right; barHidden is a comma list of module ids Bar.qml's modOn()
    // checks, "none" when every module shows — never "", which _parse below
    // ignores, so un-hiding the last one would never arrive.
    property string barPosition: "top"
    property string barHidden: "none"
    // "islands" (three pieces), "full" (one strip, floating 5 px in) or
    // "compact" (2026-12-15: that strip flush with the screen's edge), and
    // "on" to hide the bar until the pointer reaches its edge.
    property string barStyle: "islands"
    // Only Wallpaper.qml reads it: "pywal" means a new wallpaper brings colours.
    property string palette: "pywal"
    property string barAutohide: "off"
    // Spaces (Settings -> Setup -> Spaces, 2026-12-22): "on" gives the arch
    // button the spaces drawer. Off by default, and off is the desktop as it
    // was: one set of workspaces, the arch button opening the settings menu.
    property string spacesEnabled: "off"
    // The AI assistant's master switch (Settings -> AI, 2026-10-06). "on" is
    // the default so a machine with no ui.conf behaves as before; "off" makes
    // JarvisState refuse to open and close any open pill. Since 2026-10-20 it
    // is only that: EVE is Claude, so there is no local model to load.
    property string aiEnabled: "on"
    // Which Claude EVE talks to (Settings -> AI -> Model, 2026-10-20):
    // "sonnet", "haiku" or "opus" — the CLI's aliases for the newest of each.
    // Since 2026-12-22 only the fallback for aiPickClaude, for a ui.conf from
    // before the providers.
    property string aiModel: "sonnet"
    // Who answers (Settings -> AI -> Agent, 2026-12-22): "claude", "codex",
    // "agy" or "opencode", and for each its own "model:effort", so going back to one
    // finds it as it was left. "" is that provider's own default.
    property string aiProvider: "claude"
    property string aiPickClaude: ""
    property string aiPickCodex: ""
    property string aiPickAgy: ""
    property string aiPickOpencode: ""
    // What EVE may do (Settings -> AI -> EVE's capabilities, 2026-10-26):
    // "basic" is the chat it was, "advanced" adds jarvis/broker.py's tools.
    // Basic by default, so a machine with no ui.conf gets the narrower one.
    property string aiLevel: "basic"
    // How long EVE keeps a conversation nobody has touched (Settings -> AI ->
    // Keep chats for, 2026-11-13): whole days, "1" to "30", as a string like
    // the notification duration. jarvis/chat.py reads ui.conf itself when it
    // prunes, so this is only what the settings row shows.
    property string aiKeepDays: "7"
    // The font EVE's replies are set in (Settings -> AI -> Font, 2026-12-19):
    // a fontconfig family, or "system" for the shell's own (Theme.eveFont).
    property string aiFont: "system"
    // Notifications (Settings -> Setup -> Notifications, 2026-11-02).
    // Every default is what the daemon did before the page existed: DND off,
    // silent, the island drop ends by itself after 2.5 s. notifSound is the
    // on/off switch; notifSoundName is which of NotifState.sounds plays, kept
    // apart so turning sound off and on again keeps the one chosen.
    // notifDuration is seconds, as a string ("2.5"), parsed by NotifState.
    property string notifDnd: "off"
    property string notifSound: "off"
    property string notifSoundName: "chime"
    property string notifAutodismiss: "on"
    property string notifDuration: "2.5"

    // What the dock actually uses: anything but the three known edges reads as
    // the bottom, so a hand-edit typo cannot park the dock off every edge.
    // As dockEdge: anything but the two sides is the top, so a typo in
    // ui.conf parks the bar where it always was rather than nowhere.
    readonly property string barEdge:
        (barPosition === "left" || barPosition === "right") ? barPosition : "top"
    // The zone the bar reserves, per style. Here because Jarvis.qml centres
    // its pill by it too; Bar.qml's `zone` has the history of the 42. Both
    // leave 3 px under the strip: 5 + 34 + 3, and 0 + 31 + 3. window-zoom.sh
    // (BAR_ZONES) and ui-prefs.sh (BAR_STYLE) carry the same two numbers.
    readonly property int barZone: barStyle === "compact" ? 34 : 42
    readonly property var barHiddenList:
        barHidden === "none" ? [] : barHidden.split(",").filter(s => s !== "")

    readonly property string dockEdge:
        (dockPosition === "left" || dockPosition === "right") ? dockPosition : "bottom"

    // True once ui.conf has been read at least once. Until then every value
    // above is the built-in default, and a reader that animates changes (the
    // dock's flight between edges) must not mistake the first read for a move.
    property bool loaded: false

    property string _buf: ""

    property var _readProc: Process {
        id: readProc
        command: ["bash", "-c", "cat '" + root.dir + "/ui.conf' 2>/dev/null"]
        running: false
        stdout: SplitParser {
            splitMarker: ""
            onRead: data => root._buf += data
        }
    }

    property var _readConn: Connections {
        target: readProc
        function onRunningChanged() {
            if (readProc.running) return
            root._parse(root._buf)
            root._buf = ""
            root.loaded = true
        }
    }

    // The DIRECTORY, not the file. ui-prefs.sh writes to a temp file and mv's it
    // into place, because all four shells would otherwise read a half-written
    // ui.conf. That rename replaces the inode — and an inotify watch follows the
    // INODE, so a watch on ui.conf itself fires once and then never again.
    // Watching the containing directory survives the rename. (Same trap
    // WalColors avoids by watching a file pywal rewrites in place rather than
    // renames.)
    property var _watchProc: Process {
        id: watchProc
        command: ["bash", "-c",
            "inotifywait -e close_write,moved_to,create --quiet '" + root.dir + "' 2>/dev/null"]
        running: false
    }

    property var _watchConn: Connections {
        target: watchProc
        function onRunningChanged() {
            if (watchProc.running) return
            watchRestartTimer.restart()
        }
    }

    // The read waits for the timer rather than following the event at once.
    // The FIRST event a ui-prefs.sh write produces is the `create` of its
    // ui.conf.tmp.<pid>, before the `mv` — so an immediate read got the OLD
    // file, and the `moved_to` that followed landed in the 300ms this watch is
    // down and was never seen. Measured 2026-09-26: DOCK_POSITION written to
    // the file, the dock never moved. Reading at the end of the window instead
    // picks up whatever the burst left behind.
    property var _watchRestartTimer: Timer {
        id: watchRestartTimer
        interval: 300
        repeat: false
        onTriggered: {
            root._buf = ""
            readProc.running = true
            watchProc.running = true
        }
    }

    function _parse(raw) {
        // KEY="value", the same shape hardware.env uses and parsed the same way
        // hyprland.lua parses that: by pattern. The file is never sourced or
        // eval'd, so a stray line in it cannot execute anything.
        const want = {
            "UI_FONT":          "fontFamily",
            "ICON_THEME":       "iconTheme",
            "GTK_THEME":        "gtkTheme",
            "DEFAULT_BROWSER":  "browser",
            "DEFAULT_TERMINAL": "terminal",
            "DEFAULT_EDITOR":   "editor",
            "DOCK_AUTOHIDE":    "dockHide",
            "DOCK_POSITION":    "dockPosition",
            "DOCK_ENABLED":     "dockEnabled",
            "SWITCHER_SPECIAL": "switcherSpecial",
            "BAR_POSITION":     "barPosition",
            "BAR_HIDDEN":       "barHidden",
            "BAR_STYLE":        "barStyle",
            "PALETTE":          "palette",
            "BAR_AUTOHIDE":     "barAutohide",
            "SPACES_ENABLED":   "spacesEnabled",
            "AI_ENABLED":       "aiEnabled",
            "AI_MODEL":         "aiModel",
            "AI_PROVIDER":      "aiProvider",
            "AI_PICK_CLAUDE":   "aiPickClaude",
            "AI_PICK_CODEX":    "aiPickCodex",
            "AI_PICK_AGY":      "aiPickAgy",
            "AI_PICK_OPENCODE": "aiPickOpencode",
            "AI_LEVEL":         "aiLevel",
            "AI_KEEP_DAYS":     "aiKeepDays",
            "AI_FONT":          "aiFont",
            "NOTIF_DND":        "notifDnd",
            "NOTIF_SOUND":      "notifSound",
            "NOTIF_SOUND_NAME": "notifSoundName",
            "NOTIF_AUTODISMISS": "notifAutodismiss",
            "NOTIF_DURATION":   "notifDuration"
        }
        const lines = String(raw).split("\n")
        for (let i = 0; i < lines.length; i++) {
            const m = lines[i].match(/^\s*([A-Z_][A-Z0-9_]*)\s*=\s*"(.*)"\s*$/)
            if (!m) continue
            const prop = want[m[1]]
            // An empty value is treated as absent rather than as "no font",
            // which would render every label invisible.
            if (prop && m[2] !== "") root[prop] = m[2]
        }
    }

    Component.onCompleted: {
        root._buf = ""
        readProc.running = true
        watchProc.running = true
    }
}
