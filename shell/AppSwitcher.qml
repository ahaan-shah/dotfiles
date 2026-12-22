pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Effects
import Quickshell
import Quickshell.Io
import Quickshell.Hyprland

Item {
    id: root

    property int screenWidth:  1920
    property int screenHeight: 1080

    // Use a custom property — never override `visible` (it's FINAL on Item)
    property bool shown: false

    // Whether the surface should exist: open, or still fading out. See the
    // window in MacShell.qml for why it does not exist the rest of the time.
    // Off `panel.opacity` rather than `shown` because the panel fades over
    // 160 ms, and a window that unmapped on `shown` would cut that fade off.
    // Same shape as the island tenants' `open || amount > 0.01`.
    readonly property bool mapped: shown || panel.opacity > 0.001

    property int  selectedIndex: 0
    property var  appList: []
    property bool _firstOpen: true

    // Pywal colors come from the shared WalColors singleton rather than a
    // private reader. This file used to run its own `cat ~/.cache/wal/colors.json`
    // Process on every open, duplicating what WalColors already does once for
    // the whole shell - and unlike this, WalColors also watches the file with
    // inotify, so the switcher now follows a theme change live instead of only
    // picking it up the next time it is opened.
    //   _walBg     -> pill fill   (color0, the darkest bg tone)
    //   _walAccent -> pill border (color7)
    readonly property string _walBg:     WalColors.color0
    readonly property string _walAccent: WalColors.color7

    // ── and everything drawn ON the pill ──────────────────────────────────
    // The window label, the selection wash and the empty state were all
    // hardcoded white. The pill is color0 at 0.92, and on the flexoki-light
    // palette in use on 2026-09-18 that is #FFFCF0 — white on it measures
    // 1.03:1, which is why Ahaan's screenshot shows the two Zen Browser
    // titles as ghosts. foreground measures 18.62:1 on the same pair.
    //
    // Same reasoning as the dock's running dots (DockIcon.qml, `fg`):
    // foreground-against-background is the one pair pywal guarantees legible,
    // and the pill IS the background. On the dark palettes this file was
    // written against, foreground is already near-white, so those are
    // unchanged by this.
    //
    // Measured off the deployed switcher with grim rather than predicted: the
    // pill renders as (244,241,229) and an unselected label's stem as
    // (119,117,112), which is 4.07:1. That is the DIM half of the two-step —
    // the selected label is full foreground, ~18:1 — and it is left at 0.55
    // because 4.07:1 reads cleanly at 14px in the capture. If it ever needs to
    // be louder, this alpha is the whole fix.
    //
    // A `color`, not a `string` like the two above, because _fgA() needs
    // .r/.g/.b and WalColors exposes strings.
    readonly property color _walFg: WalColors.foreground
    function _fgA(a) { return Qt.rgba(root._walFg.r, root._walFg.g, root._walFg.b, a) }

    // ── Public API ────────────────────────────────────────────────
    // The length guard matters since "This workspace" (2026-11-07): an empty
    // workspace lists nothing, and Tab on it made selectedIndex x % 0 = NaN.
    function next() {
        if (!shown) _open()
        else if (appList.length > 0) selectedIndex = (selectedIndex + 1) % appList.length
    }

    function prev() {
        if (!shown) _open()
        else if (appList.length > 0) selectedIndex = (selectedIndex - 1 + appList.length) % appList.length
    }

    function confirm() {
        if (!shown || appList.length === 0) return
        const w = appList[selectedIndex]
        // A window on a normal workspace is focused where it already is —
        // focuswindow switches to the workspace the window lives on, so we
        // follow it there instead of pulling the window onto the current one.
        //
        // A "minimized" one (special workspace, only listed when
        // SWITCHER_SPECIAL is on) goes the other way: it is moved to the
        // current workspace ('e+0') first and focused there. Following it
        // instead would open the special workspace as an overlay, which is
        // not what picking a minimized app means. Same three dispatches the
        // dock sends for a minimized window (DockIcon.qml, focusAddr).
        //
        // hyprctl dispatch takes a Lua expression since 0.55 (shorthand for
        // eval 'hl.dispatch(...)'), not the old bare dispatcher-name form.
        focusProc.command = ["bash", "-c",
            (w.special
                ? "hyprctl dispatch \"hl.dsp.window.move({ workspace = 'e+0', window = 'address:" + w.address + "' })\" && "
                : "") +
            "hyprctl dispatch \"hl.dsp.focus({ window = 'address:" + w.address + "' })\"" +
            " && hyprctl dispatch \"hl.dsp.window.bring_to_top()\""]
        focusProc.running = true
        _close()
    }

    function dismiss() { _close() }

    function _open() {
        root._firstOpen = true
        root._listSig = ""
        WindowTracker.refresh()  // async - list is rebuilt on completion
        shown = true
    }

    function _close() {
        shown = false
        selectedIndex = 0
    }

    property string _listSig: ""

    function _buildList() {
        // windowsMru is sorted MRU: index 0 = current, index 1 = previous
        // Special-workspace windows are what this desktop calls minimized
        // (SUPER+X). Left out unless Settings -> App switcher says otherwise;
        // they keep their MRU place when listed, so a window minimized a
        // moment ago sits where it was rather than in a tail of its own.
        //
        // "workspace" (2026-11-07, Ahaan: "per workspace will actually become
        // a proper nice separate workspace"): only windows on the focused
        // workspace. Read from Hyprland.focusedWorkspace, which is event-driven
        // and current at the moment of opening, the way the bar's workspace
        // dots read it; WindowTracker has no notion of the active workspace,
        // and its activewindow poll says nothing on an empty one. Matching on
        // id excludes special: windows by itself (their ids are negative).
        // An empty workspace lists nothing, which is the honest answer.
        const mode = UiConfig.switcherSpecial
        const withSpecial = mode === "on"
        const wsId = Hyprland.focusedWorkspace ? Hyprland.focusedWorkspace.id : null
        //
        // A space lists only its own windows, in every mode (2026-12-22): it
        // is for seeing one thing at a time. Home lists everything.
        const sorted = WindowTracker.windowsMru
            .filter(w => !SpacesState.current || w.workspaceId < 1 || w.workspaceId === SpacesState.slot)
            .filter(w => mode === "workspace"
                ? (wsId === null || w.workspaceId === wsId)
                : (withSpecial || !w.workspaceName.startsWith("special:")))
        // The shared WindowTracker polls continuously (the dock needs that),
        // where the switcher's old private WindowList only polled on open.
        // Reassigning appList rebuilds every Repeater delegate, so doing it on
        // every poll would restart the card animations several times a second
        // while the switcher is on screen. Rebuild only when the set changes.
        const sig = mode + "|" + sorted.map(w => w.address + w.workspaceName).join(",")
        if (sig === root._listSig && root.appList.length > 0) return
        root._listSig = sig

        root.appList = sorted.map(w => ({
            class:   w.class,
            title:   w.title || w.initialTitle || w.class,
            address: w.address,
            special: w.workspaceName.startsWith("special:")
        }))

        // Filefinder windows: ask each one where it is (see _ffProc).
        const ff = sorted.filter(w => w.class === "filefinder" && w.pid > 0)
        if (ff.length > 0 && !_ffProc.running) {
            root._ffPaths = ({})
            _ffProc.command = ["bash", "-c",
                'for a in "$@"; do p=${a#*:}; ' +
                'd=$(timeout 1 filefinder ipc --pid "$p" call filefinder path 2>/dev/null) ' +
                '&& [ -n "$d" ] && printf "%s\\t%s\\n" "${a%%:*}" "$d"; done',
                "_"].concat(ff.map(w => w.address + ":" + w.pid))
            _ffProc.running = true
        }
    }

    // Directory each Filefinder window is showing, keyed by window address.
    // Filefinder's title is a constant "Filefinder" (measured 2026-11-09 with
    // hyprctl clients), so unlike Nautilus, whose title WAS the directory,
    // the title cannot tell two windows apart. Its IPC can: `filefinder ipc
    // --pid N call filefinder path` returns the current directory in ~3 ms.
    // Kept out of appList on purpose: reassigning that rebuilds every card
    // and restarts their animations (see the note in _buildList), and the
    // answers arrive after the cards exist.
    property var _ffPaths: ({})
    property var _ffProc: Process {
        id: _ffProc
        running: false
        stdout: SplitParser {
            splitMarker: "\n"
            onRead: line => {
                const i = line.indexOf("\t")
                if (i < 0) return
                const m = Object.assign({}, root._ffPaths)
                m[line.slice(0, i)] = line.slice(i + 1)
                root._ffPaths = m
            }
        }
    }

    // Rebuild when the shared WindowTracker reports new data
    property var _wlConn: Connections {
        target: WindowTracker
        function onWindowListChanged() {
            if (!root.shown) return
            root._buildList()
            if (root._firstOpen) {
                // Pre-select index 1 (previous app) so first Alt+Tab lands there
                root.selectedIndex = root.appList.length > 1 ? 1 : 0
                root._firstOpen = false
            } else if (root.selectedIndex >= root.appList.length) {
                root.selectedIndex = Math.max(0, root.appList.length - 1)
            }
        }
    }

    // ── IPC via socat ─────────────────────────────────────────────
    property var ipcProc: Process {
        id: ipcProc
        command: ["bash", "-c",
            "rm -f /tmp/macswitcher.sock && " +
            "socat UNIX-LISTEN:/tmp/macswitcher.sock,fork STDOUT"]
        running: true
        stdout: SplitParser {
            splitMarker: "\n"
            onRead: data => {
                const cmd = data.trim()
                if      (cmd === "next")    root.next()
                else if (cmd === "prev")    root.prev()
                else if (cmd === "confirm") root.confirm()
                else if (cmd === "hide")    root.dismiss()
            }
        }
    }

    property var focusProc: Process {
        id: focusProc
        running: false
    }

    // ── Keyboard ──────────────────────────────────────────────────
    // Keys.* only fire on an item with active focus. Without this the layer
    // surface took Exclusive keyboard focus but no item inside it held focus,
    // so every handler below was dead: Escape did nothing and the only way
    // out was releasing Alt, which always opened something. Tab never reaches
    // here anyway (the ALT+Tab bind consumes it); Escape does, because nothing
    // binds ALT+Escape. Alt release now also confirms from here as well as
    // from the compositor's release bind — the second call is a no-op, since
    // confirm() returns once shown is false. After Escape, shown is false, so
    // the Alt release that follows confirms nothing.
    focus: true
    onShownChanged: if (shown) forceActiveFocus()

    Keys.onPressed: event => {
        if (event.key === Qt.Key_Tab) {
            if (event.modifiers & Qt.ShiftModifier) prev()
            else next()
            event.accepted = true
        } else if (event.key === Qt.Key_Escape) {
            dismiss(); event.accepted = true
        } else if (event.key === Qt.Key_Return) {
            confirm(); event.accepted = true
        }
    }
    Keys.onReleased: event => {
        if ((event.key === Qt.Key_Alt || event.key === Qt.Key_AltGr) && shown) {
            confirm(); event.accepted = true
        }
    }

    // ── Scrim ─────────────────────────────────────────────────────
        MouseArea { anchors.fill: parent; onClicked: root.dismiss() }

    // ── Panel ─────────────────────────────────────────────────────
    Item {
        id: panel
        anchors.centerIn: parent

        readonly property int cardSize:   78
        readonly property int gap:        8
        readonly property int iconSize:   50
        readonly property int padH:       20
        readonly property int padV:       18
        readonly property int labelH:     20

        readonly property int count: root.appList.length
        readonly property int panelW: count * (cardSize + gap) - gap + padH * 2

        width:  Math.max(panelW, 160)
        height: cardSize + labelH + 10 + padV * 2

        opacity: root.shown ? 1 : 0
        scale:   root.shown ? 1 : 0.90
        Behavior on opacity { NumberAnimation { duration: 160; easing.type: Easing.OutCubic } }
        Behavior on scale   { NumberAnimation { duration: 160; easing.type: Easing.OutCubic } }

        // Pill background
        Rectangle {
            anchors.fill: parent
            radius: 20
            // ── Pill color — driven by pywal ─────────────────
            // To override with a fixed color instead:
            //   color: Qt.rgba(0.08, 0.08, 0.10, 0.92)
            color: {
                const c = root._walBg
                const r = parseInt(c.slice(1,3),16)/255
                const g = parseInt(c.slice(3,5),16)/255
                const b = parseInt(c.slice(5,7),16)/255
                return Qt.rgba(r, g, b, 0.92)  // ← change last value for transparency
            }
            border.color: {
                const c = root._walAccent
                const r = parseInt(c.slice(1,3),16)/255
                const g = parseInt(c.slice(3,5),16)/255
                const b = parseInt(c.slice(5,7),16)/255
                return Qt.rgba(r, g, b, 0.55)  // ← change last value for border opacity
            }
            border.width: 2
            Behavior on color        { ColorAnimation { duration: 400 } }
            Behavior on border.color { ColorAnimation { duration: 400 } }

            layer.enabled: true
            layer.effect: MultiEffect {
                shadowEnabled:          true
                shadowColor:            Qt.rgba(0, 0, 0, 0.6)
                shadowBlur:             0.85
                shadowVerticalOffset:   10
            }
        }

        // Cards
        Row {
            anchors.centerIn: parent
            spacing: panel.gap

            Repeater {
                model: root.appList

                Item {
                    id: card
                    required property var modelData
                    required property int index

                    readonly property bool sel: root.selectedIndex === index

                    width:  panel.cardSize
                    height: panel.cardSize + panel.labelH + 10

                    // Selection box
                    Rectangle {
                        width:  panel.cardSize
                        height: panel.cardSize
                        radius: 14
                        color:        card.sel ? root._fgA(0.15) : "transparent"
                        border.color: card.sel ? root._fgA(0.35) : "transparent"
                        border.width: 2
                        Behavior on color        { ColorAnimation { duration: 100 } }
                        Behavior on border.color { ColorAnimation { duration: 100 } }
                    }

                    // Icon
                    Item {
                        anchors.horizontalCenter: parent.horizontalCenter
                        y: (panel.cardSize - panel.iconSize) / 2
                        width:  panel.iconSize
                        height: panel.iconSize
                        scale:  card.sel ? 1.10 : 1.0
                        Behavior on scale { NumberAnimation { duration: 110; easing.type: Easing.OutCubic } }

                        Image {
                            id: img
                            anchors.fill: parent
                            // Resolved HERE, in a binding, not frozen into
                            // appList when the list is built. The icon index
                            // (DesktopEntryCache) is one ~3s scan at shell
                            // start, and until it lands every lookup falls to
                            // Quickshell's image://icon provider, which draws a
                            // magenta/black checkerboard for anything the Qt
                            // theme lacks (Ahaan, 2026-09-30: "happens on first
                            // launch of the switcher. Then it works"). Frozen,
                            // those stayed for that whole open. Reading
                            // `revision` re-runs this when the scan finishes.
                            // Measured: a first open 15s after a restart draws
                            // every icon; one at 4s drew three checkerboards.
                            source: {
                                void DesktopEntryCache.revision
                                return IconResolver.resolveForWindow({ class: card.modelData.class })
                            }
                            fillMode: Image.PreserveAspectFit
                            smooth:   true
                            // And until the index lands, the letter tile below
                            // stands in: the image://icon fallback would draw
                            // the checkerboard for those first ~3s instead.
                            visible:  status === Image.Ready && DesktopEntryCache.ready
                            // Without this Qt decodes each icon at its intrinsic
                            // resolution and keeps that pixmap regardless of the
                            // size actually drawn.
                            sourceSize.width:  panel.iconSize
                            sourceSize.height: panel.iconSize
                        }
                        Rectangle {
                            anchors.fill: parent
                            radius: 12
                            visible: !img.visible
                            // Its own fixed dark ground, so the white letter
                            // on it stays legible on any palette — left alone
                            // by the 2026-09-18 foreground sweep.
                            color:   Qt.rgba(0.25, 0.25, 0.30, 1)
                            Text {
                                anchors.centerIn: parent
                                text:  (card.modelData.class || "?").charAt(0).toUpperCase()
                                color: "white"
                                font.family:    UiConfig.fontFamily
                                font.pixelSize: 22
                                font.weight:    Font.Bold
                            }
                        }
                    }

                    // Subtext — shown only for specific apps, hidden for all others
                    Text {
                        anchors.horizontalCenter: parent.horizontalCenter
                        anchors.bottom: parent.bottom
                        width:  panel.cardSize
                        height: panel.labelH
                        horizontalAlignment: Text.AlignHCenter
                        // A path's tail is the part that tells windows apart.
                        elide: _cls === "filefinder" ? Text.ElideLeft : Text.ElideRight

                        readonly property string _cls:   card.modelData.class
                        readonly property string _title: card.modelData.title

                        text: {
                            // kitty        → running command (title = "nvim ~/foo")
                            // nautilus     → open directory  (title = "Documents")
                            // filefinder   → open directory, ~-abbreviated (via its IPC)
                            // evince       → file name       (title = "report.pdf - …")
                            // papers       → file name       (title = "report.pdf", no suffix)
                            // text editor  → file name       (title = "main.py - …")
                            // whatsapp     → "Call" on a call window only
                            // everyone else → nothing
                            //
                            // WhatsApp is a Chromium webapp, and a call opens a
                            // SECOND window with the same class
                            // (chrome-web.whatsapp.com__-Default) and the same
                            // icon, so two identical logos sat side by side.
                            // Measured 2026-09-30 with one of each open: the
                            // main window is titled "web.whatsapp.com", the call
                            // "WhatsApp call". Ahaan's ask: leave the main one
                            // bare, label only the call. Matched on the word so
                            // a "WhatsApp video call" title (not seen yet) is
                            // labelled too.
                            if (_cls.toLowerCase().includes("whatsapp"))
                                return /\bcall\b/i.test(_title) ? "Call" : ""
                            if (_cls.includes("kitty"))                return _title
                            if (_cls === "org.gnome.nautilus")         return _title
                            if (_cls === "filefinder") {
                                const d = root._ffPaths[card.modelData.address] || ""
                                const h = Quickshell.env("HOME")
                                return d === h ? "~"
                                     : d.startsWith(h + "/") ? "~" + d.slice(h.length)
                                     : d
                            }
                            if (_cls === "org.gnome.evince")           return _title.split(" - ")[0]
                            if (_cls === "org.gnome.papers")           return _title
                            if (_cls === "org.gnome.texteditor")       return _title.split(" - ")[0]
                            return ""
                        }

                        visible:         text !== ""
                        color:           card.sel ? root._walFg : root._fgA(0.55)
                        font.pixelSize:  14
                        font.family:     UiConfig.fontFamily
                        font.weight:     card.sel ? Font.Medium : Font.Normal
                        Behavior on color { ColorAnimation { duration: 100 } }
                    }

                    MouseArea {
                        anchors.fill: parent
                        onClicked: { root.selectedIndex = card.index; root.confirm() }
                    }
                }
            }
        }

        Text {
            anchors.centerIn: parent
            visible: root.appList.length === 0
            text:  "No windows open"
            color: root._fgA(0.80)
            font.family:    UiConfig.fontFamily
            font.pixelSize: 14
        }
    }
}
