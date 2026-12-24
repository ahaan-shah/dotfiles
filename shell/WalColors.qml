pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io

// Reads ~/.cache/wal/colors.json and re-reads it live whenever wal regenerates
// it (set_wallpaper.sh runs `wal -i ...` on every wallpaper change). This is
// what bakes theming into finder — no separate "rebuild finder's theme" step
// is needed the way walker needed update-walker-theme.sh to rewrite its CSS
// and restart; these properties just update in place and every binding that
// reads them repaints.
// Usage: WalColors.background, WalColors.foreground, WalColors.color0 … color15
QtObject {
    id: root

    property string background: "#050810"
    property string foreground: "#a8aeba"
    property string color0:  "#050810"
    property string color1:  "#364A67"
    property string color2:  "#3a3a3a"
    property string color3:  "#4a4a4a"
    property string color4:  "#5a5a5a"
    property string color5:  "#6a6a6a"
    property string color6:  "#7a7a7a"
    property string color7:  "#a8aeba"
    property string color8:  "#757982"
    property string color9:  "#aaaaaa"
    property string color10: "#bbbbbb"
    property string color11: "#cccccc"
    property string color12: "#dddddd"
    property string color13: "#eeeeee"
    property string color14: "#f0f0f0"
    property string color15: "#ffffff"

    // ── Read the file ─────────────────────────────────────────────
    property string _buf: ""

    property var _readProc: Process {
        id: readProc
        command: ["bash", "-c", "cat ~/.cache/wal/colors.json"]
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
            if (root._buf.trim() !== "") {
                root._parse(root._buf)
            }
            root._buf = ""
        }
    }

    // ── Watch for changes via inotifywait ─────────────────────────
    property var _watchProc: Process {
        id: watchProc
        command: ["bash", "-c",
            "inotifywait -e close_write,moved_to --quiet ~/.cache/wal/colors.json 2>/dev/null"]
        running: false
    }

    property var _watchConn: Connections {
        target: watchProc
        function onRunningChanged() {
            if (watchProc.running) return
            root._buf = ""
            readProc.running = true
            root._recolourCursor()
            watchRestartTimer.restart()
        }
    }

    property var _watchRestartTimer: Timer {
        id: watchRestartTimer
        interval: 300
        repeat: false
        onTriggered: watchProc.running = true
    }

    // The mouse cursor wears the palette too, and it is picture files the
    // compositor has to load, so it is started here, on the same event as our
    // own colours, rather than by palette.sh after wal exits (2026-12-24: that
    // was visibly late). Free when the colours have not changed.
    function _recolourCursor() {
        Quickshell.execDetached(["setsid", "bash", "-c",
            "exec ~/.config/scripts/palette.sh cursor </dev/null >/dev/null 2>&1"])
    }

    function _parse(raw) {
        try {
            const j = JSON.parse(raw)
            const c = j.colors || {}
            const s = j.special || {}

            root.background = s.background || c.color0  || root.background
            root.foreground = s.foreground || c.color15 || root.foreground

            if (c.color0)  root.color0  = c.color0
            if (c.color1)  root.color1  = c.color1
            if (c.color2)  root.color2  = c.color2
            if (c.color3)  root.color3  = c.color3
            if (c.color4)  root.color4  = c.color4
            if (c.color5)  root.color5  = c.color5
            if (c.color6)  root.color6  = c.color6
            if (c.color7)  root.color7  = c.color7
            if (c.color8)  root.color8  = c.color8
            if (c.color9)  root.color9  = c.color9
            if (c.color10) root.color10 = c.color10
            if (c.color11) root.color11 = c.color11
            if (c.color12) root.color12 = c.color12
            if (c.color13) root.color13 = c.color13
            if (c.color14) root.color14 = c.color14
            if (c.color15) root.color15 = c.color15
        } catch (e) {
            console.warn("WalColors: failed to parse colors.json:", e)
        }
    }

    Component.onCompleted: {
        root._buf = ""
        readProc.running = true
        watchProc.running = true
        _recolourCursor()   // a palette changed while the shell was off
    }
}
