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
        // And read once more: a change inside these 300 ms had no watch on it.
        onTriggered: {
            watchProc.running = true
            root._buf = ""
            readProc.running = true
        }
    }

    // The mouse cursor wears the palette too, and it is picture files the
    // compositor has to load, so it is started here, on the same event as our
    // own colours, rather than by palette.sh after wal exits (2026-12-24: that
    // was visibly late). Free when the colours have not changed.
    function _recolourCursor() {
        Quickshell.execDetached(["setsid", "bash", "-c",
            "exec ~/.config/scripts/palette.sh cursor </dev/null >/dev/null 2>&1"])
    }

    // ── The change itself: a glide, in step with the wallpaper ────────────
    // Until 2026-12-25 the new colours were assigned at once, a snap beside the
    // wallpaper's fade (Ahaan: "make both happen together smoothly").
    // Wallpaper.qml starts its fade on wallpaperChanged, in the same tick as this
    // starts, and takes its length and curve from here.
    readonly property int easeMs: 600

    // The picture the colours in force were made from. Set before the glide.
    property string wallpaper: ""

    // True while gliding. A `Behavior on color` must be off meanwhile: this sets
    // the colour ~30 times, and a Behavior restarts its own ease at each one, so
    // it hardly moves until the end and then trails behind everything else.
    readonly property bool easing: ease.running

    readonly property var _keys: ["background", "foreground"].concat(
        Array.from({ length: 16 }, (_, i) => "color" + i))
    property bool _loaded: false
    property var _from: ({})
    property var _to: ({})

    // Steps, not every frame: each one re-evaluates every colour in the shell,
    // and at 120 Hz half of that is invisible.
    property real _t: 0
    readonly property int _step: Math.round(_t * 32)
    on_StepChanged: if (ease.running) root._mix(root._step / 32)

    property var _ease: NumberAnimation {
        id: ease
        target: root; property: "_t"
        from: 0; to: 1
        duration: root.easeMs
        easing.type: Easing.InOutSine
        onFinished: root._mix(1)
    }

    function _mix(t) {
        for (const k of root._keys) {
            const a = root._from[k], b = root._to[k]
            if (a === b) continue
            if (t >= 1) { root[k] = b; continue }
            // Strings of "#rrggbb" on purpose: some readers slice them.
            let s = "#"
            for (let i = 1; i < 7; i += 2) {
                const x = parseInt(a.slice(i, i + 2), 16), y = parseInt(b.slice(i, i + 2), 16)
                s += Math.round(x + (y - x) * t).toString(16).padStart(2, "0")
            }
            root[k] = s
        }
    }

    function _parse(raw) {
        try {
            const j = JSON.parse(raw)
            const c = j.colors || {}
            const s = j.special || {}
            const from = {}, to = {}
            for (const k of root._keys) {
                from[k] = root[k]
                to[k] = c[k] || root[k]
            }
            to.background = s.background || c.color0  || root.background
            to.foreground = s.foreground || c.color15 || root.foreground

            // Already heading there: the file is read twice per change.
            if (!root._keys.every(k => to[k] === (ease.running ? root._to[k] : root[k]))) {
                ease.stop()
                root._from = from
                root._to = to
                // The first read is the shell starting: nothing to glide from.
                if (root._loaded) ease.start()
                else root._mix(1)
            }
            root._loaded = true
            root.wallpaper = j.wallpaper || ""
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
