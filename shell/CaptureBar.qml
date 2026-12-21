// CaptureBar.qml — the floating capture bar (Settings → Tools → Capture).
//
// Ahaan, 2026-12-21, pointing at a screen recording of a floating record
// strip: "prepare a screen capture bar that floats like that but tuned to my
// UI and UX style". CaptureState.qml has the rest of the ask and what it
// replaced. What was taken from the reference and what was not:
//
//   Taken: one strip; the target is one choice and every source an
//   independent toggle; a letter on each control that is also its key; a
//   second, smaller strip above for the mic picker and webcam size, shown only
//   when those are armed; a live mic meter; a muted mic flagged before the
//   take; a 3-2-1 countdown that Shift+Enter skips.
//
//   Not taken: its look. This wears the settings card's tokens (Theme.qml):
//   pywal's background, the shared 2 px `line` edge, the 10% text wash as the
//   selection and nothing else — no outlined buttons, no accent fills on the
//   choices. The accent is spent only on an ARMED source's icon, and red only
//   on Record, the one control that does something you cannot take back. And
//   nothing moves: Theme.qml's measurement of omarchy's menu (absent in one
//   frame, complete in the next) is the rule here too.
//
//   Added: a Shot mode (Tab), because the menu this replaces had screenshots
//   under the same door. And no Portal target: gsr's portal backend fails
//   EGL DMA-BUF import on some setups (screenrecord.sh, select_window), and
//   Window already records a window's rectangle.
//
// Every launch goes out through scripts/capture-wait.sh, which waits for THIS
// surface (namespace "quickshell-capture") to be off the screen before the
// tool draws a picker or grabs a frame — the reason the menu needed it.

pragma ComponentBehavior: Bound

import QtQuick
import Quickshell
import Quickshell.Wayland
import Quickshell.Io

Scope {
    id: root

    readonly property string scriptDir: {
        var dir = String(Quickshell.shellDir || "").replace(/^file:\/\//, "")
        var cut = dir.lastIndexOf("/")
        return cut > 0 ? dir.substring(0, cut) + "/scripts"
                       : (Quickshell.env("HOME") || "") + "/.config/scripts"
    }
    function g(cp) { return String.fromCodePoint(cp) }
    function q(s) { return "'" + String(s).replace(/'/g, "'\\''") + "'" }

    readonly property bool rec: CaptureState.mode === "rec"

    // ── the machine, read on open ─────────────────────────────────────────
    property var mics: []            // [{name, label, mute}]
    property string defaultMic: ""
    property bool hasCamera: true    // assumed until the probe says otherwise
    property real level: 0           // the meter, 0..1

    // The mic actually in use: the per-take choice, else the system default.
    readonly property string micName: CaptureState.micSource !== "" ? CaptureState.micSource : root.defaultMic
    readonly property var micInfo: {
        for (let i = 0; i < root.mics.length; i++)
            if (root.mics[i].name === root.micName) return root.mics[i]
        return null
    }
    readonly property bool micMuted: !!root.micInfo && root.micInfo.mute

    // `qs -p <shell> ipc call capture <fn>`: lets a keybind or a repo
    // instance drive it with no menu.
    IpcHandler {
        target: "capture"
        function open(): void { root.show() }
        function close(): void { CaptureState.close() }
        function toggle(): void { if (CaptureState.shown) CaptureState.close(); else root.show() }
        // SUPER+Print: the bar, in Video mode. Mid-take it opens on its
        // Stop button (Ahaan: "the super+print bind brings it back basically
        // mid recording and i can click stop then"); the bar's red dot is
        // still the one-click stop.
        // The bar's two mid-take buttons, for a keybind (or a test that
        // must not move the user's pointer).
        function pause(): void { if (CaptureState.recording) root.pause() }
        function stop(): void { if (CaptureState.recording) root.stop() }
        function record(): void {
            if (!CaptureState.recording) CaptureState.mode = "rec"
            root.show()
        }
    }

    // ── the hold: the bar is never filmed ────────────────────────────────
    // Mid-take the take is held (gsr paused) BEFORE the bar maps, and let
    // go only once it has left the screen — capture-wait.sh waits on this
    // layer's namespace, then the fade. So the video is the recorded parts
    // joined, with no bar in it and nothing to cut out afterwards.
    // screenrecord.sh's PAUSE block has the whole account.
    function show() {
        if (!CaptureState.recording) { CaptureState.open(); return }
        holdProc.command = [root.scriptDir + "/screenrecord.sh", "hold", "on"]
        holdProc.running = true
    }
    // Opens once the pause is in: the bar must not map a frame early.
    Process { id: holdProc; onExited: CaptureState.open() }
    property bool stopping: false
    function release() {
        root.sh(root.q(root.scriptDir + "/capture-wait.sh") + " "
                + root.q(root.scriptDir + "/screenrecord.sh") + " hold off")
    }
    // A shell relaunched with the bar up mid-take would leave the take
    // held for good: let it go on startup.
    Component.onCompleted: if (CaptureState.held) root.release()

    Connections {
        target: CaptureState
        function onShownChanged() {
            if (!CaptureState.shown) {
                if (CaptureState.recording && !root.stopping) root.release()
                return
            }
            root.stopping = false
            root.probe()
            focusTimer.tries = 0
            focusTimer.start()
        }
    }

    function probe() {
        if (!micsProc.running) micsProc.running = true
        if (!camProc.running) camProc.running = true
    }

    Process {
        id: micsProc
        command: [root.scriptDir + "/capture-probe.sh", "mics"]
        stdout: StdioCollector { id: micsOut }
        onExited: {
            let j = null
            try { j = JSON.parse(micsOut.text) } catch (e) {}
            if (!j) return
            root.mics = j.mics || []
            root.defaultMic = j.default || ""
            // A per-take pick that has since been unplugged falls back to
            // the default rather than handing gsr a source that is not there.
            if (CaptureState.micSource !== "" && !root.mics.some(m => m.name === CaptureState.micSource))
                CaptureState.micSource = ""
        }
    }
    Process {
        id: camProc
        command: [root.scriptDir + "/capture-probe.sh", "camera"]
        stdout: StdioCollector { id: camOut }
        onExited: root.hasCamera = camOut.text.trim() !== ""
    }

    // The live meter. Runs only while the chooser is up with the mic armed:
    // parec holds the mic open, and gsr is about to want it. Stopping this
    // Process kills mic-meter.py, and parec dies with it (PR_SET_PDEATHSIG,
    // see that file).
    Process {
        id: meterProc
        running: CaptureState.shown && CaptureState.counting === 0 && root.rec
                 && CaptureState.mic && !CaptureState.recording && root.micName !== ""
        command: [root.scriptDir + "/capture-probe.sh", "meter", root.micName]
        stdout: SplitParser { onRead: data => root.level = parseFloat(data) || 0 }
        onRunningChanged: if (!running) root.level = 0
    }

    Process { id: unmuteProc; onExited: root.probe() }
    function unmute() {
        if (!root.micName) return
        unmuteProc.command = [root.scriptDir + "/capture-probe.sh", "unmute", root.micName]
        unmuteProc.running = true
    }

    // Every spawn detached, with no pipe to inherit (the SIGPIPE rule) —
    // through Quickshell.execDetached rather than one reused Process, as
    // Settings._sh does. Pause and the release fire in the same moment, and
    // assigning running = true to a Process that is still running is a
    // silent no-op: the second would simply never happen. execDetached has
    // no running state to lose a launch to.
    function sh(cmd) {
        Quickshell.execDetached(["setsid", "bash", "-c", cmd + " </dev/null >/dev/null 2>&1"])
    }
    function capture(script, args) {
        let cmd = root.q(root.scriptDir + "/capture-wait.sh") + " " + root.q(root.scriptDir + "/" + script)
        for (let i = 0; i < args.length; i++) cmd += " " + root.q(args[i])
        root.sh(cmd)
    }

    // ── going ─────────────────────────────────────────────────────────────
    // Enter. A full-screen RECORDING counts down first: region and window
    // already have their moment of readiness (the drag, the click), and the
    // whole screen has none — the take would open on this bar's own
    // disappearance. Screenshots never count: Print has no countdown either.
    function go(now) {
        if (CaptureState.recording) { root.stop(); return }
        // Pressed again mid-countdown: start now.
        if (CaptureState.counting > 0) { root.launch(); return }
        if (root.rec && CaptureState.target === "screen" && !now) {
            CaptureState.counting = 3
            countdown.restart()
            return
        }
        root.launch()
    }
    function launch() {
        countdown.stop()
        const t = CaptureState.target
        CaptureState.close()
        if (!root.rec) {
            root.capture("screenshot.sh", [t === "screen" ? "output" : t])
            return
        }
        const d = CaptureState.desktop, m = CaptureState.mic
        const args = ["start", "--target=" + (t === "screen" ? "full" : t),
                      "--audio=" + (d && m ? "both" : d ? "desktop" : m ? "mic" : "none")]
        if (m && CaptureState.micSource !== "") args.push("--mic=" + CaptureState.micSource)
        if (CaptureState.camera) args.push("--camera=" + CaptureState.camSize)
        root.capture("screenrecord.sh", args)
    }
    // No wait wrapper: stopping draws nothing over the screen, and the take
    // is held while the bar is up, so the bar is not in it either.
    // screenrecord.sh un-pauses before it stops (a paused gsr stopped
    // leaves an unplayable file).
    function stop() {
        root.stopping = true
        CaptureState.close()
        root.sh(root.q(root.scriptDir + "/screenrecord.sh") + " stop")
    }
    // Pause / resume. Pause keeps the bar up (it is where you resume from)
    // and the take stays paused after it closes. Resume closes it: the
    // take carries on once the bar has left the screen.
    function pause() {
        const resuming = CaptureState.paused
        root.sh(root.q(root.scriptDir + "/screenrecord.sh") + " pause")
        if (resuming) CaptureState.close()
    }
    Timer {
        id: countdown
        interval: 1000; repeat: true
        onTriggered: {
            if (CaptureState.counting <= 1) root.launch()
            else CaptureState.counting--
        }
    }

    function cycleMic(step) {
        if (root.mics.length === 0) return
        let i = root.mics.findIndex(m => m.name === root.micName)
        i = (i + step + root.mics.length) % root.mics.length
        const name = root.mics[i].name
        CaptureState.micSource = name === root.defaultMic ? "" : name
    }
    function stepCam(step) {
        const sizes = ["s", "m", "l"]
        const i = Math.max(0, Math.min(2, sizes.indexOf(CaptureState.camSize) + step))
        CaptureState.camSize = sizes[i]
    }

    // ── keys ──────────────────────────────────────────────────────────────
    // The letter drawn on each control is its key. Shift+M walks the mics,
    // [ and ] step the webcam, Tab flips Shot / Record.
    function key(e) {
        const k = e.key, shift = (e.modifiers & Qt.ShiftModifier)
        if (k === Qt.Key_Escape) {
            if (CaptureState.counting > 0) { countdown.stop(); CaptureState.counting = 0 }
            else CaptureState.close()
            return true
        }
        if (k === Qt.Key_Return || k === Qt.Key_Enter) {
            if (CaptureState.counting > 0) root.launch()
            else root.go(shift)
            return true
        }
        if (CaptureState.recording) {
            if (k === Qt.Key_Space || k === Qt.Key_P) { root.pause(); return true }
            return false
        }
        // Collapsed, only Esc and Enter: letter keys would change choices
        // that are folded out of sight.
        if (CaptureState.counting > 0 || CaptureState.collapsed) return false
        switch (k) {
        case Qt.Key_Tab: case Qt.Key_Backtab:
            CaptureState.mode = root.rec ? "shot" : "rec"; return true
        case Qt.Key_R: CaptureState.target = "region"; return true
        case Qt.Key_W: CaptureState.target = "window"; return true
        case Qt.Key_S: CaptureState.target = "screen"; return true
        }
        if (!root.rec) return false
        switch (k) {
        case Qt.Key_D: CaptureState.desktop = !CaptureState.desktop; return true
        case Qt.Key_M:
            if (shift) { CaptureState.mic = true; root.cycleMic(1) }
            else CaptureState.mic = !CaptureState.mic
            return true
        case Qt.Key_C: if (root.hasCamera) CaptureState.camera = !CaptureState.camera; return true
        case Qt.Key_BracketLeft:  if (CaptureState.camera) root.stepCam(-1); return true
        case Qt.Key_BracketRight: if (CaptureState.camera) root.stepCam(1); return true
        }
        return false
    }

    Timer {
        id: focusTimer
        property int tries: 0
        interval: 40; repeat: true
        onTriggered: {
            keys.forceActiveFocus()
            if (keys.activeFocus || ++tries > 12) stop()
        }
    }

    // The take's clock, from the epoch the script wrote (Bar.qml's srec has
    // why it is not a counter).
    property int elapsed: 0
    Timer {
        interval: 1000; repeat: true; triggeredOnStart: true
        running: CaptureState.shown && CaptureState.recording
        // A pause changes the reading at once rather than on the next tick.
        property bool p: CaptureState.paused
        onPChanged: triggered()
        onTriggered: {
            const end = CaptureState.paused ? CaptureState.pausedAt : Math.floor(Date.now() / 1000)
            root.elapsed = CaptureState.startedAt > 0 ? Math.max(0, end - CaptureState.startedAt) : 0
        }
    }
    function clock(s) { return Math.floor(s / 60) + ":" + String(s % 60).padStart(2, "0") }

    PanelWindow {
        id: win
        visible: CaptureState.shown
        color: "transparent"
        anchors { top: true; left: true; right: true; bottom: true }
        // Normal, not Ignore: the surface stops at other layers' exclusive
        // zones, so the strip cannot be dragged over the top bar (Ahaan) —
        // the clamp below keeps it inside this surface, and the surface no
        // longer includes the bar. Follows the bar wherever it is docked,
        // and covers it again when the bar autohides and reserves nothing.
        exclusionMode: ExclusionMode.Normal
        // Overlay, over the bar and every window: it is opened from the
        // settings menu, which is on Overlay too, and over a fullscreen
        // window is exactly where a capture gets started.
        WlrLayershell.layer: WlrLayer.Overlay
        WlrLayershell.namespace: "quickshell-capture"
        // OnDemand, never Exclusive (Todo.qml: Exclusive takes every click).
        // None while collapsed: the strip is out of the way, and that includes
        // the keyboard — typing must go to the window being worked in.
        // Collapsed too (Ahaan: Esc should close it collapsed). OnDemand
        // only ever takes the keyboard on a click, so the strip keeps it
        // from the collapse click and gets it back when clicked again;
        // clicking into a window hands it over, and Esc then belongs to
        // that window — grabbing Esc desktop-wide would take it from apps.
        WlrLayershell.keyboardFocus: CaptureState.shown ? WlrKeyboardFocus.OnDemand : WlrKeyboardFocus.None
        // Expanded, the whole screen is the catcher (a click off the bar
        // closes it, as every card here does). Collapsed, only the strip
        // takes input and every other click goes through to what is under
        // it. A countdown started from the collapsed strip takes the screen
        // back, so Esc and a click away can still cancel it.
        readonly property bool tucked: CaptureState.collapsed && CaptureState.counting === 0
        mask: Region { item: win.tucked ? maskBox : everywhere }
        Item { id: everywhere; anchors.fill: parent }
        // The collapsed strip's input area, as its own item in window
        // coordinates. NOT `main` itself: a Region follows its item's own
        // geometry, and `main` sits at 0,0 inside the dragged Column, so
        // after a drag the mask stayed where the strip had been and the
        // expand button took no clicks (caught in the dev instance).
        Item {
            id: maskBox
            x: stack.x; y: stack.y
            width: main.width; height: main.height
        }

        MouseArea {
            anchors.fill: parent
            enabled: !win.tucked
            onClicked: {
                if (CaptureState.counting > 0) { countdown.stop(); CaptureState.counting = 0 }
                else CaptureState.close()
            }
        }

        Item {
            id: keys
            focus: true
            Keys.onPressed: e => { e.accepted = root.key(e) }
        }

        // ── where it sits ─────────────────────────────────────────────────
        // Top centre until dragged (Ahaan: "by default opens up top on the
        // screen"), just under the bar — this surface starts below it. Dragged, it stays where it was put
        // for the rest of the session (CaptureState.posX/posY), clamped so a
        // smaller monitor cannot strand it off screen. Bound, never assigned
        // by a drag handler, so the default keeps centring as the strip
        // grows and shrinks.
        readonly property Item body: stack
        function clampX(x) { return Math.max(8, Math.min(win.width - win.body.width - 8, x)) }
        function clampY(y) { return Math.max(8, Math.min(win.height - win.body.height - 8, y)) }
        readonly property real atX: CaptureState.posX >= 0 ? clampX(CaptureState.posX)
                                                           : Math.round((win.width - win.body.width) / 2)
        readonly property real atY: CaptureState.posY >= 0 ? clampY(CaptureState.posY) : 10

        // ── the strip ─────────────────────────────────────────────────────
        Column {
            id: stack
            x: win.atX
            y: win.atY
            // The MAIN strip's width, not the widest row. Left to itself a
            // Column is as wide as the mic/webcam strip under it, so while
            // collapsing the main strip shrank inside a box that stayed
            // wide, and when the strip under it vanished at the end the box
            // snapped narrow and the centred position jumped — the
            // "overshoot" in the last moments (Ahaan, 2026-12-21). The strip
            // under it simply hangs out to the right.
            width: main.width
            spacing: 8

            Card {
                id: main
                implicitWidth: mainRow.implicitWidth + 16
                implicitHeight: mainRow.implicitHeight + 16

                Row {
                    id: mainRow
                    x: 8; y: 8
                    spacing: 2

                    // The handle, so it is plain that the strip moves. The
                    // card's own body drags too; this is where a hand looks.
                    Glyph {
                        text: root.g(0xf01dd)
                        color: Theme.dimmer
                        height: 36
                        width: 20
                        // The grab hand, as the card body has (Ahaan: it
                        // "looks nicer than the pointer arrows").
                        DragArea { anchors.fill: parent }
                    }

                    // While a take runs the only useful thing here is the
                    // brake, and the pause: the chooser is offering choices
                    // that cannot be taken (Settings' Stop row has the same
                    // reasoning). Short already, so no collapse button here.
                    Reveal {
                        open: CaptureState.recording
                        Item {
                            implicitWidth: recLabel.implicitWidth + 28
                            implicitHeight: 36
                            Rectangle {
                                id: recDot
                                width: 10; height: 10; radius: 5
                                anchors.verticalCenter: parent.verticalCenter
                                x: 10
                                color: Theme.danger
                                // Solid and dim while paused, as the bar's dot.
                                opacity: CaptureState.paused ? 0.45 : 1
                                SequentialAnimation on opacity {
                                    running: win.visible && CaptureState.recording && !CaptureState.paused
                                    loops: Animation.Infinite
                                    NumberAnimation { to: 0.25; duration: 700 }
                                    NumberAnimation { to: 1; duration: 700 }
                                }
                            }
                            Text {
                                id: recLabel
                                anchors.verticalCenter: parent.verticalCenter
                                x: 28
                                text: (CaptureState.paused ? "Paused  " : "Recording  ") + root.clock(root.elapsed)
                                color: CaptureState.paused ? Theme.dim : Theme.text
                                font.family: Theme.font
                                font.pixelSize: Theme.fsRow
                            }
                        }
                        Divider {}
                        // Pause / resume: the icon alone, beside Stop.
                        Chip {
                            icon: CaptureState.paused ? root.g(0xf040a) : root.g(0xf03e4)
                            on: CaptureState.paused
                            onClicked: root.pause()
                        }
                        Chip {
                            icon: root.g(0xf0764)
                            label: "Stop"
                            hint: "⏎"
                            fill: Theme.danger
                            onClicked: root.stop()
                        }
                    }

                    // The chooser. Collapsing closes this group and nothing
                    // else, so the strip keeps its height and only gets
                    // shorter, easing like every other change here (Ahaan:
                    // "it should only change in length, not size").
                    // Folded during the countdown as well: the countdown is
                    // drawn IN the strip (the go button counts), not on a
                    // card of its own (Ahaan: the card was "too big" and
                    // its key hint "annoying").
                    Reveal {
                        open: !CaptureState.recording && !CaptureState.collapsed && CaptureState.counting === 0
                        Chip {
                            icon: root.g(0xf0100); label: "Shot"
                            on: !root.rec
                            onClicked: CaptureState.mode = "shot"
                        }
                        Chip {
                            // "Video", not "Record": the button at the end is
                            // Record, and two controls with one name read as one.
                            icon: root.g(0xf0567); label: "Video"
                            on: root.rec
                            onClicked: CaptureState.mode = "rec"
                        }
                        Divider {}

                        // Target: one of three.
                        Chip {
                            icon: root.g(0xf0a6d); label: "Region"; hint: "R"
                            on: CaptureState.target === "region"
                            onClicked: CaptureState.target = "region"
                        }
                        Chip {
                            icon: root.g(0xf05af); label: "Window"; hint: "W"
                            on: CaptureState.target === "window"
                            onClicked: CaptureState.target = "window"
                        }
                        Chip {
                            icon: root.g(0xf0379); label: "Screen"; hint: "S"
                            on: CaptureState.target === "screen"
                            onClicked: CaptureState.target = "screen"
                        }

                        // Sources: any of three, video only. Slides open and
                        // shut with the mode rather than cutting (Ahaan: "the
                        // bar resizing should be smooth and fluid").
                        Reveal {
                            open: root.rec
                            Divider {}
                            Chip {
                                icon: CaptureState.desktop ? root.g(0xf057e) : root.g(0xf0581)
                                label: "Desktop"; hint: "D"
                                on: CaptureState.desktop; armed: CaptureState.desktop
                                onClicked: CaptureState.desktop = !CaptureState.desktop
                            }
                            Chip {
                                icon: CaptureState.mic ? root.g(0xf036c) : root.g(0xf036d)
                                label: "Mic"; hint: "M"
                                on: CaptureState.mic; armed: CaptureState.mic
                                tint: CaptureState.mic && root.micMuted ? Theme.warn : "transparent"
                                meter: CaptureState.mic && !root.micMuted
                                onClicked: CaptureState.mic = !CaptureState.mic
                            }
                            Chip {
                                icon: root.g(0xf05a0)
                                label: "Camera"; hint: "C"
                                on: CaptureState.camera; armed: CaptureState.camera
                                dimmed: !root.hasCamera
                                onClicked: if (root.hasCamera) CaptureState.camera = !CaptureState.camera
                            }
                        }
                        Divider {}
                    }

                    // The go button, outside the chooser so the collapsed
                    // strip is still one click from a take with whatever
                    // was chosen last (Ahaan: collapsed "should show Record
                    // button direct with the settings that were saved").
                    // Red for a recording, which runs until stopped; the
                    // accent for a shot, over the moment it is taken. Its
                    // width eases between "Capture" and "Record".
                    Reveal {
                        open: !CaptureState.recording
                        Chip {
                            icon: root.rec ? root.g(0xf044a) : root.g(0xf0100)
                            label: CaptureState.counting > 0 ? "Recording in " + CaptureState.counting
                                 : root.rec ? "Record" : "Capture"
                            hint: CaptureState.counting > 0 ? "" : "⏎"
                            fill: root.rec ? Theme.danger : Theme.accent
                            easeWidth: true
                            onClicked: root.go(false)
                        }
                        // Collapse < / expand >, behind its own separator
                        // in both states.
                        Divider {}
                        // Mid-countdown it is the cancel.
                        Chip {
                            icon: CaptureState.counting > 0 ? root.g(0xf0156)
                                : CaptureState.collapsed ? root.g(0xf0142) : root.g(0xf0141)
                            onClicked: {
                                if (CaptureState.counting > 0) { countdown.stop(); CaptureState.counting = 0 }
                                else CaptureState.collapsed = !CaptureState.collapsed
                            }
                        }
                    }
                }
            }

            // ── the aux strip: which mic, what size webcam ───────────────
            // BELOW the main strip: the bar opens at the top of the screen,
            // and above it there is nothing but the bar.
            Item {
                id: auxWrap
                readonly property bool want: root.rec && !CaptureState.recording && !CaptureState.collapsed
                                             && CaptureState.counting === 0
                                             && (CaptureState.mic || CaptureState.camera)
                property real amt: want ? 1 : 0
                Behavior on amt { NumberAnimation { duration: 220; easing.type: Easing.OutCubic } }
                implicitWidth: aux.implicitWidth
                implicitHeight: aux.implicitHeight * amt
                opacity: amt
                visible: amt > 0
                Card {
                    id: aux
                    y: -(1 - auxWrap.amt) * 10
                    radius: 14
                    implicitWidth: auxRow.implicitWidth + 12
                    implicitHeight: auxRow.implicitHeight + 12
                    Row {
                        id: auxRow
                        x: 6; y: 6
                        spacing: 2

                        Glyph { visible: CaptureState.mic; text: root.g(0xf036c); color: Theme.dim }
                        Repeater {
                            model: CaptureState.mic ? root.mics : []
                            delegate: Chip {
                                required property var modelData
                                small: true
                                label: modelData.label
                                on: modelData.name === root.micName
                                onClicked: CaptureState.micSource = modelData.name === root.defaultMic ? "" : modelData.name
                            }
                        }
                        // The muted flag: Theme.warn, not danger — nothing has
                        // failed yet, and one click fixes it.
                        Chip {
                            visible: CaptureState.mic && root.micMuted
                            small: true
                            label: "muted"
                            tint: Theme.warn
                            onClicked: root.unmute()
                        }

                        Divider { visible: CaptureState.mic && CaptureState.camera; small: true }

                        Glyph { visible: CaptureState.camera; text: root.g(0xf05a0); color: Theme.dim }
                        Repeater {
                            model: CaptureState.camera ? ["s", "m", "l"] : []
                            delegate: Chip {
                                required property string modelData
                                small: true
                                label: modelData.toUpperCase()
                                on: CaptureState.camSize === modelData
                                onClicked: CaptureState.camSize = modelData
                            }
                        }
                    }
                }
            }
        }
    }

    // ── parts ─────────────────────────────────────────────────────────────

    // The settings card's surface: pywal's bg, the shared edge. Its body is
    // a drag handle, which also swallows clicks so the catcher behind it
    // does not close the bar.
    component Card: Rectangle {
        color: Theme.bg
        radius: 18
        border.width: Theme.cardBorder
        border.color: Theme.line
        DragArea { anchors.fill: parent }
    }

    // Moves the strip. Written into CaptureState.posX/posY,
    // never into x/y directly: an assignment would break the binding that
    // keeps the default position centred. Positions are taken in the
    // window's coordinates, because the item being dragged is the item this
    // area sits in and its own coordinates move under the pointer.
    // A press that travels under 5 px is a tap, not a drag.
    component DragArea: MouseArea {
        id: da
        signal tapped()
        property point grab
        property point origin
        property bool moved: false
        cursorShape: pressed && moved ? Qt.ClosedHandCursor : Qt.OpenHandCursor
        onPressed: m => {
            const p = da.mapToItem(null, m.x, m.y)
            da.grab = Qt.point(p.x, p.y)
            da.origin = Qt.point(win.body.x, win.body.y)
            da.moved = false
        }
        onPositionChanged: m => {
            const p = da.mapToItem(null, m.x, m.y)
            const dx = p.x - da.grab.x, dy = p.y - da.grab.y
            if (!da.moved && Math.abs(dx) + Math.abs(dy) < 5) return
            da.moved = true
            CaptureState.posX = win.clampX(da.origin.x + dx)
            CaptureState.posY = win.clampY(da.origin.y + dy)
        }
        onReleased: if (!da.moved) da.tapped()
    }

    // A group that eases open and shut sideways instead of appearing. The
    // width runs on a plain real (a Behavior cannot attach to a layout's
    // attached property, and the card's own size simply follows the row —
    // no second Behavior chasing this one, which the traps map says
    // stutters). Clipped only while partly open: clip + opacity every frame
    // is an offscreen pass, so it is paid during the 220 ms and not after.
    component Reveal: Item {
        id: rv
        property bool open: true
        default property alias content: rvRow.data
        property real amt: open ? 1 : 0
        Behavior on amt { NumberAnimation { duration: 220; easing.type: Easing.OutCubic } }
        implicitWidth: Math.round(rvRow.implicitWidth * amt)
        implicitHeight: rvRow.implicitHeight
        clip: amt < 1
        opacity: amt
        visible: amt > 0
        Row { id: rvRow; spacing: 2 }
    }

    component Divider: Item {
        property bool small: false
        implicitWidth: 13
        implicitHeight: small ? 28 : 36
        Rectangle {
            anchors.centerIn: parent
            width: 1
            height: parent.implicitHeight - 12
            color: Theme.hairline
        }
    }

    component Glyph: Text {
        width: 26; height: 28
        horizontalAlignment: Text.AlignHCenter
        verticalAlignment: Text.AlignVCenter
        font.family: Theme.font
        font.pixelSize: 15
    }

    // One control. `on` is the selection wash (Theme.rowSel), the same mark a
    // selected settings row wears. `armed` adds the accent to the icon, for a
    // source that will be recorded. `fill` is for Record / Capture / Stop
    // only. `tint` overrides the text colour, for a warning.
    component Chip: Rectangle {
        id: chip
        property string icon: ""
        property string label: ""
        property string hint: ""
        property bool on: false
        property bool armed: false
        property bool dimmed: false
        property bool small: false
        property bool meter: false
        property color fill: "transparent"
        property color tint: "transparent"
        // Ease the width when the label changes (Capture ↔ Record).
        property bool easeWidth: false
        signal clicked()

        readonly property bool filled: chip.fill.a > 0
        readonly property color ink: chip.filled ? Theme.contrast(chip.fill)
                                   : chip.tint.a > 0 ? chip.tint
                                   : chip.on ? Theme.text : Theme.dim

        implicitHeight: small ? 28 : 36
        implicitWidth: row.implicitWidth + (small ? 16 : 22)
        width: implicitWidth
        Behavior on width {
            enabled: chip.easeWidth
            NumberAnimation { duration: 220; easing.type: Easing.OutCubic }
        }
        clip: chip.easeWidth
        radius: small ? 9 : 11
        color: chip.filled ? chip.fill : chip.on ? Theme.rowSel : "transparent"
        opacity: chip.dimmed ? 0.4 : 1

        Row {
            id: row
            anchors.centerIn: parent
            spacing: 7
            Text {
                visible: chip.icon !== ""
                anchors.verticalCenter: parent.verticalCenter
                text: chip.icon
                color: chip.armed && !chip.filled && chip.tint.a === 0 ? Theme.accent : chip.ink
                font.family: Theme.font
                font.pixelSize: chip.small ? 13 : 15
            }
            Text {
                visible: chip.label !== ""
                anchors.verticalCenter: parent.verticalCenter
                text: chip.label
                color: chip.ink
                font.family: Theme.font
                font.pixelSize: chip.small ? Theme.fsHint + 1 : Theme.fsRow - 1
                font.weight: chip.filled ? Font.DemiBold : Font.Normal
            }
            // Five bars, PipeWire's peak through mic-meter.py. Lit from the
            // left; a quiet room lights one, ordinary speech three or four.
            Row {
                visible: chip.meter
                anchors.verticalCenter: parent.verticalCenter
                spacing: 2
                Repeater {
                    model: 5
                    delegate: Rectangle {
                        required property int index
                        width: 3
                        height: 5 + index * 2
                        radius: 1
                        anchors.verticalCenter: parent.verticalCenter
                        color: root.level * 5 > index + 0.25 ? Theme.good : Theme.alpha(Theme.text, 0.18)
                    }
                }
            }
            Text {
                visible: chip.hint !== ""
                anchors.verticalCenter: parent.verticalCenter
                text: chip.hint
                color: chip.filled ? Theme.alpha(chip.ink, 0.65) : Theme.dimmer
                font.family: Theme.font
                font.pixelSize: Theme.fsHint
            }
        }

        MouseArea {
            anchors.fill: parent
            cursorShape: chip.dimmed ? Qt.ArrowCursor : Qt.PointingHandCursor
            onClicked: chip.clicked()
        }
    }
}
