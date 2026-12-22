pragma Singleton

import QtQuick
import Quickshell.Io

// The config backup (Settings -> System -> Backup -> Desktop configs), as the bar
// shows it: the centre island drops as it does for a reminder, a bar fills, and a
// check says it is done (Ahaan, 2026-12-22).
//
// scripts/config-backup.sh does the work and reports over IPC (Bar.qml, "backup").
// It runs detached, so SUPER+K in the middle neither stops it nor loses it: the next
// report brings the drop back, which is why step() sets `running` as well as start().
//
// start() is deliberately not on that IPC. It publishes to a public repo, and EVE
// and every agent here can make IPC calls.
QtObject {
    id: root

    property bool running: false
    property string label: ""
    // What the script said: "" | "ok" | "none" | "fail". `shownResult` is the same
    // word once the bar has reached the end, so the check never lands on a bar that
    // is still filling.
    property string result: ""
    property string shownResult: ""
    property string detail: ""
    property real pct: 0

    readonly property string text: shownResult === "ok" ? "Config backup successful"
                                 : shownResult === "none" ? "Already backed up"
                                 : shownResult === "fail" ? "Config backup stopped"
                                 : label

    // ── the first time ────────────────────────────────────────────────────
    // No repo, login or commit identity yet: the row opens scripts/backup-setup.sh in
    // a terminal instead of the message page, and that runs the first backup itself.
    // Asked each time Settings opens; nothing in it goes over the network.
    property bool needsSetup: false
    function check() {
        checkProc.command = [Settings.scriptDir + "/config-backup.sh", "--check"]
        checkProc.running = true
    }
    property var _checkProc: Process {
        id: checkProc
        running: false
        onExited: code => root.needsSetup = code === 4
    }

    // ── the message ───────────────────────────────────────────────────────
    // Stamped when the page opens, so what is greyed out in the box is what gets used.
    property string defaultMessage: ""
    function stamp() { defaultMessage = "config backup " + Qt.formatDateTime(new Date(), "yyyy-MM-dd HH:mm") }

    function start(message) {
        if (running) { tucked = false; return }
        if (defaultMessage === "") stamp()
        const msg = String(message || "").trim() || defaultMessage
        step(0, 4, "Starting the backup")
        startProc.command = ["bash", "-c",
            "[ -x \"$1\" ] || exit 3; setsid \"$1\" \"$2\" </dev/null >/dev/null 2>&1 &",
            "_", Settings.scriptDir + "/config-backup.sh", msg]
        startProc.running = true
    }
    property var _startProc: Process {
        id: startProc
        running: false
        onExited: code => { if (code !== 0) root.done("fail", "config-backup.sh is missing") }
    }

    // ── what the script reports ───────────────────────────────────────────
    // How long a copy or an upload takes is not knowable from here, so between two
    // reports the bar creeps towards the next one's mark, slower and slower, and
    // never claims a stage it has not been told about.
    function step(from, to, what) {
        if (!running) { pct = 0; tucked = false; NotifState.endAnnounce() }
        running = true
        result = ""; shownResult = ""; detail = ""
        label = what
        finishAnim.stop(); creep.stop()
        jump.to = Math.max(pct, from); crawl.to = Math.max(pct, to)
        creep.start()
        watchdog.restart()
    }
    function done(kind, why) {
        watchdog.stop(); creep.stop()
        // The setup has opened in a terminal and takes it from there.
        if (kind === "setup") { needsSetup = true; running = false; dismiss(); return }
        running = false; tucked = false
        detail = why
        result = kind === "ok" || kind === "none" ? kind : "fail"
        // A failure stops the bar where it was. Filling it would say the opposite.
        if (result === "fail") shownResult = result
        else finishAnim.start()
    }
    property var _creep: SequentialAnimation {
        id: creep
        NumberAnimation { id: jump; target: root; property: "pct"; duration: 350; easing.type: Easing.OutCubic }
        NumberAnimation { id: crawl; target: root; property: "pct"; duration: 14000; easing.type: Easing.OutQuart }
    }
    property var _finish: SequentialAnimation {
        id: finishAnim
        NumberAnimation { target: root; property: "pct"; to: 100; duration: 450; easing.type: Easing.InOutCubic }
        ScriptAction { script: root.shownResult = root.result }
    }
    // Longer than the script's own limit on the upload (15 min). Only a script that
    // was killed outright gets here; every other way out reports.
    property var _watchdog: Timer {
        id: watchdog
        interval: 17 * 60 * 1000
        onTriggered: root.done("fail", "The backup stopped answering")
    }

    // ── the drop ──────────────────────────────────────────────────────────
    // Bound to whether the island is free rather than ended by whoever takes it, as
    // the other two announcements are: this one lasts, and has to come back when the
    // todo list closes over it. `tucked` is a click on it while it works.
    property bool tucked: false
    readonly property bool active: running || result !== ""
    readonly property bool islandFree: !(JarvisState.expanded || RemindersState.announcing
        || TodoState.open || TodoState.amount > 0.01 || GitaState.open || GitaState.amount > 0.01
        || CalendarState.open || CalendarState.amount > 0.01 || RemindersState.open || RemindersState.amount > 0.01
        || MusicState.open || MusicState.amount > 0.01 || NotifState.open || NotifState.amount > 0.01
        || NotesState.open || NotesState.amount > 0.01)
    readonly property bool shown: active && !tucked && islandFree

    readonly property real announceH: 64
    readonly property int announceW: 380
    property real announceAmount: shown ? 1 : 0
    Behavior on announceAmount { NumberAnimation { duration: 300; easing.type: Easing.OutCubic } }

    // Counted only while the drop can be seen, so a result that lands under an open
    // panel is still read. A failure stays longer; its reason is in the notification
    // center too.
    property var _hold: Timer {
        interval: root.shownResult === "fail" ? 7000 : 3000
        running: root.shownResult !== "" && root.shown
        onTriggered: root.dismiss()
    }
    function dismiss() { tucked = true; if (!running) clear.restart() }
    // The words stay until the island is back up, or it would close on an empty drop.
    property var _clear: Timer {
        id: clear
        interval: 320
        onTriggered: if (!root.running) { root.result = ""; root.shownResult = ""; root.detail = ""; root.pct = 0 }
    }
}
