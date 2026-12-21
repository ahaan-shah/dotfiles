pragma Singleton

// CaptureState.qml — the floating capture bar's choices, and whether it is up.
//
// Ahaan, 2026-12-21, from a screen recording of a floating record strip:
// "prepare a screen capture bar that floats like that but tuned to my UI and
// UX style. So now inside settingsmenu instead of the nested capture tools it
// just opens this." It replaces Tools → Capture's three levels of pages
// (screenshot / screenrecord → target → soundtrack: nine leaves for the
// recorder alone) with one strip where target and sources are picked
// independently, which the menu had no widget for.
//
// A singleton for AboutState's reason: Settings (inside Launcher) opens a
// surface that lives beside it in shell.qml, with no signal threaded through
// Launcher → Finder → Settings. CaptureBar.qml draws it; this holds what was
// chosen, so the next opening comes up as the last one was left. In memory
// only: a shell relaunch goes back to the defaults below, which are the
// keybinds' own (SUPER+Print: the focused screen, no audio).

import QtQuick
import Quickshell
import Quickshell.Io

Singleton {
    id: root

    property bool shown: false
    // 3, 2, 1 while the countdown runs; 0 otherwise. The countdown card is
    // drawn instead of the strip, on the same surface.
    property int counting: 0

    property string mode: "rec"        // shot | rec
    property string target: "screen"   // region | window | screen
    property bool desktop: false
    property bool mic: false
    property bool camera: false
    property string camSize: "m"       // s | m | l
    // A pactl source name for this take only, "" for the system default.
    // Never written back as the default: picking a mic here must not move
    // where every other app listens.
    property string micSource: ""

    // Collapsed to its go button (the strip's last button), and where it was dragged
    // to; -1 is the default, top centre. Session-long, like the choices.
    property bool collapsed: false
    property real posX: -1
    property real posY: -1
    // Opening always opens it full: whoever asked for it wants the strip.
    // (Mid-take there is no collapse at all: the strip is already short.)
    function open() {
        counting = 0
        collapsed = false
        shown = true
    }
    function close()  { counting = 0; shown = false }
    function toggle() { if (shown) close(); else open() }

    // ── Is a recording running? ───────────────────────────────────────────
    // The same flat files in $XDG_RUNTIME_DIR the bar's dot and the Settings
    // row watch (scripts/screenrecord.sh, the state block: a FileView watches
    // the parent DIRECTORY, so these must never move into a subdirectory).
    // While one runs, the bar opens as a Stop button instead of the chooser.
    readonly property string _rt: Quickshell.env("XDG_RUNTIME_DIR") || "/run/user/1000"
    // Set from onLoaded / onLoadFailed, as Settings.qml's copy does: the file
    // is absent until the first recording of the boot, and FileView reports
    // that as a load failure rather than as empty text.
    readonly property bool recording: _recState === "recording"
    property string _recState: "idle"
    property int startedAt: 0
    // Epoch seconds gsr was actually paused at, 0 while it records
    // (screenrecord.sh's PAUSE_FILE) — the clocks freeze on it. That covers
    // the bar's own hold as well as a pause the user asked for; `paused` is
    // only the latter, and is what the bar says.
    property int pausedAt: 0
    readonly property bool paused: recording && _userPaused
    property bool _userPaused: false
    readonly property bool held: recording && _held
    property bool _held: false

    property var _state: FileView {
        path: root._rt + "/screenrecord.state"
        watchChanges: true
        printErrors: false
        onFileChanged: reload()
        onLoadFailed: root._recState = "idle"
        onLoaded: root._recState = (text() || "idle").trim()
    }
    property var _started: FileView {
        path: root._rt + "/screenrecord.started-at"
        watchChanges: true
        printErrors: false
        onFileChanged: reload()
        onLoadFailed: root.startedAt = 0
        onLoaded: root.startedAt = parseInt((text() || "").trim()) || 0
    }
    property var _user: FileView {
        path: root._rt + "/screenrecord.user-paused"
        watchChanges: true
        printErrors: false
        onFileChanged: reload()
        onLoadFailed: root._userPaused = false
        // The pause's stamp while paused (screenrecord.sh's expiry token).
        onLoaded: root._userPaused = (text() || "").trim() !== ""
    }
    property var _hold: FileView {
        path: root._rt + "/screenrecord.held"
        watchChanges: true
        printErrors: false
        onFileChanged: reload()
        onLoadFailed: root._held = false
        onLoaded: root._held = (text() || "").trim() === "1"
    }
    property var _paused: FileView {
        path: root._rt + "/screenrecord.paused-at"
        watchChanges: true
        printErrors: false
        onFileChanged: reload()
        onLoadFailed: root.pausedAt = 0
        onLoaded: root.pausedAt = parseInt((text() || "").trim()) || 0
    }
}
