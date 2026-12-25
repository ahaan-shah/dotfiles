pragma ComponentBehavior: Bound

import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Wayland

// The desktop wallpaper, one surface per output.
//
// ── What this replaces, and why ───────────────────────────────────────────
// hyprpaper, and the ~80 lines of finder/apply-wallpaper.sh that existed to
// keep it alive. Three failure modes lived in that arrangement and all three
// came from the same fact — the wallpaper was a separate process:
//
//   * it inherited Quickshell's stdout pipe through `& disown` and died of
//     SIGPIPE on its next log line, mid-session, leaving a grey desktop;
//   * `pkill` returns when the signal is sent, so a new instance starting
//     inside the old one's socket-release window exited with "couldn't open
//     a socket (1)";
//   * it came up perfectly healthy and drew NOTHING when `monitor =` named an
//     output that did not exist, which is one stale hardware.env or one
//     docked display away at any time.
//
// None of the three is expressible here. There is no process to die, no socket
// to race, and no monitor name to get wrong: `Variants` over
// `Quickshell.screens` means every output that exists gets a surface, and one
// that appears later gets one then. The generated hyprpaper.conf is gone with
// them, so the wallpaper is no longer a file this repo has to keep in sync
// with itself.
//
// Ahaan's call on the one cost: SUPER+K restarts all three shells, so the
// wallpaper now blinks with them. "That bind is a universal shell reload."
PanelWindow {
    id: win

    required property ShellScreen modelData
    screen: modelData

    // The image to draw. Empty is a valid state — a machine with no wallpaper
    // recorded yet shows the ground colour below rather than a guess.
    property string path: ""

    readonly property string url: win.path === "" ? "" : "file://" + win.path

    // How long a change takes: the colours' own length, since the two run together.
    // hyprpaper could only cut; 420 ms read as a flicker over a whole screen, and
    // 800 as slow (Ahaan, 2026-12-25). Coming up from black at startup keeps 420.
    readonly property int fadeMs: WalColors.easeMs
    readonly property int firstFadeMs: 420

    anchors { top: true; left: true; right: true; bottom: true }

    WlrLayershell.layer:     WlrLayer.Background
    WlrLayershell.namespace: "wallpaper"
    // Nothing here is ever typed into, and a background that takes focus would
    // take it FROM whatever the user is using.
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.None

    // exclusionMode, NOT exclusiveZone: 0. The two are different questions and
    // the taskbar's reminder prompt already paid for the distinction — a
    // surface with exclusiveZone 0 reserves nothing and is still SHRUNK out of
    // everything else's reserved space, which for the bar's 44px zone would
    // leave a 44px strip of bare compositor across the top of the desktop.
    // ExclusionMode.Ignore maps to layer-shell's exclusive_zone -1, "give me
    // the whole output", which is the only correct answer for a wallpaper.
    exclusionMode: ExclusionMode.Ignore

    // The ground under the image: black, and visible only while there is no
    // wallpaper to draw or during the first decode. Not the palette's
    // background — a wallpaper that has not loaded yet is not a themed
    // surface, and matching the bar would make a missing image look deliberate.
    color: "black"

    // Click-through, permanently. A 0x0 item and not an empty `Region {}`:
    // Quickshell reads a Region with no item as the WHOLE window, which is the
    // opposite of what is wanted here and is why finder's own scrim is written
    // the same way round. Without this the desktop swallows every click that
    // is not on a window.
    mask: Region { item: nothing }
    Item { id: nothing; width: 0; height: 0 }

    // ── the two images ────────────────────────────────────────────────────
    // A double buffer, so a change never shows a half-decoded image. The incoming
    // one decodes unseen, then fades in ON TOP of the outgoing one, which stays
    // fully opaque underneath until it is covered, and is then freed.
    //
    // Only the top one moves, and that is the point. Until 2026-12-25 both faded,
    // one out and one in, and two half-transparent images over a black window let
    // a quarter of the black through at the midpoint: every change dipped dark
    // and came back (Ahaan: "right now its so trash").
    property bool _frontIsA: true

    Image {
        id: imgA
        anchors.fill: parent
        fillMode: Image.PreserveAspectCrop
        // Decode bounded to the output, in PHYSICAL pixels.
        //
        // ── The * devicePixelRatio is the whole of this, and it was missing ──
        // `screen.width` is LOGICAL — 1440 on this 2880x1620 panel at scale 2 —
        // and Qt honours sourceSize verbatim. So the wallpaper decoded at half
        // the panel's resolution and the surface then stretched it 2x, on every
        // image, since the move off hyprpaper on 2026-09-14. Reported as "all my
        // wallpapers appear blur now, even the ones that looked perfectly fine
        // before", and measured rather than reasoned about: a grim capture of a
        // window-free strip of the live desktop matched a 1440x810-then-upscaled
        // render at RMSE 0.0024 against 0.0131 for a true 2880x1620 render, with
        // edge energy 43 against 102. It was drawing half the pixels it had.
        //
        // The comment that used to sit here said "at 2880x1620 this is ~18 MB",
        // which is the arithmetic for the PHYSICAL size — so the intent was
        // always this and only the expression was wrong. Worth knowing: every
        // other Image in this repo that needs the same correction hardcodes
        // `* 2` (DockIcon, SettingsPanel, Bar's SVG glyphs). This asks the
        // screen instead, because a hardcoded 2 is exactly the machine-specific
        // constant the rest of the repo keeps out of configs.
        //
        // devicePixelRatio carries no change signal of its own, but width and
        // height notify through geometryChanged and the binding reads all
        // three — so a scale change re-evaluates this and picks up the new
        // ratio with it.
        //
        // Memory is unchanged from what that comment claimed: 2880x1620 RGBA is
        // ~18 MB, and two exist only across a fade. Decoding at native size
        // instead would be ~74 MB each for the 5760x3240 images here.
        //
        // The trade that remains, now with numbers: Qt fits the decode INSIDE
        // this box preserving aspect, so an image whose aspect is not the
        // screen's decodes short on one axis and is upscaled by the crop.
        // Measured over the 17 wallpapers here, 15 are exactly 16:9 and need no
        // upscale at all; lunar-tides (5120x4266) needs 1.48x and space-arc
        // (1893x4096, a portrait) needs 3.85x. Fixing that properly means
        // decoding to COVER rather than to fit, which needs the image's aspect
        // before the decode — deliberately not done here.
        sourceSize.width:  Math.round(win.screen.width  * win.screen.devicePixelRatio)
        sourceSize.height: Math.round(win.screen.height * win.screen.devicePixelRatio)
        // Async, both of them. This one was synchronous until 2026-12-25, to hold
        // the FIRST wallpaper, but the first one loads into imgB (the back). What
        // it held was every SECOND change, decoded on the GUI thread, so the whole
        // shell froze right before the fade.
        asynchronous: true
        // Neither image is cached: they are the two largest pixmaps this
        // process ever holds, and a cache would keep every wallpaper tried
        // during a session resident for the life of the shell.
        cache: false
        z: win._frontIsA ? 1 : 0
        onStatusChanged: win._arrived(imgA)
    }

    Image {
        id: imgB
        anchors.fill: parent
        fillMode: Image.PreserveAspectCrop
        // Physical pixels, for the reason spelled out on imgA above.
        sourceSize.width:  Math.round(win.screen.width  * win.screen.devicePixelRatio)
        sourceSize.height: Math.round(win.screen.height * win.screen.devicePixelRatio)
        asynchronous: true
        cache: false
        z: win._frontIsA ? 0 : 1
        onStatusChanged: win._arrived(imgB)
    }

    readonly property Image _back: win._frontIsA ? imgB : imgA

    onUrlChanged: win._load()

    function _load() {
        if (win.url === "") return
        // Mid-fade both images are on screen, so neither can take a new source.
        // _settle() calls back here for whatever was picked last.
        if (fade.running) return
        // Already showing it — a re-save of the state file with the same path
        // must not cost a decode and a fade. This is not hypothetical: every
        // palette change under "pywal" rewrites nothing here, but a wallpaper
        // re-applied from finder (choosing the one already up) writes the same
        // path back.
        const front = win._frontIsA ? imgA : imgB
        if (front.source == win.url) {
            // Picked something else and came back before it decoded.
            win._back.source = ""
            return
        }
        win._back.source = win.url
    }

    // Ready on the image that is currently BEHIND means the incoming wallpaper
    // is fully decoded, which is the only moment it is safe to show.
    //
    // Under the pywal palette it then waits for its colours, so the fade and the
    // shell's glide start in the same tick (2026-12-25). apply-wallpaper.sh has
    // worked them out meanwhile and holds them until this writes the path, so
    // neither side can go first and the wait is wal's 0.07 s on a cached scheme.
    // If they never come, the picture goes alone after 1.5 s.
    property string _announced: ""

    function _arrived(img) {
        if (img !== win._back || !win._decoded()) return
        if (win._announced !== win.path) {
            win._announced = win.path
            Quickshell.execDetached(["sh", "-c",
                'printf "%s\\n" "$1" > "${XDG_RUNTIME_DIR:-/tmp}/hyprahaan-wallpaper-loaded"',
                "sh", win.path])
        }
        const first = (win._frontIsA ? imgA : imgB).source == ""
        if (first || UiConfig.palette !== "pywal" || WalColors.wallpaper === win.path)
            win._start(first)
        else
            holdTimer.restart()
    }

    function _decoded() {
        return win._back.status === Image.Ready && win._back.source == win.url && !fade.running
    }

    // It goes to opacity 0 BEFORE the flip lifts it to the top, or it shows for a
    // frame.
    function _start(first) {
        const img = win._back
        holdTimer.stop()
        win._announced = ""
        img.opacity = 0
        win._frontIsA = !win._frontIsA
        fade.target = img
        fade.duration = first ? win.firstFadeMs : win.fadeMs
        fade.start()
        settleTimer.restart()
    }

    Connections {
        target: WalColors
        function onWallpaperChanged() {
            if (WalColors.wallpaper === win.path && win._decoded()) win._start(false)
        }
    }

    Timer {
        id: holdTimer
        interval: 1500
        onTriggered: if (win._decoded()) win._start(false)
    }

    // Freeing the outgoing image waits for the end: it is what shows through until
    // then. Clearing `source` with cache:false is what releases the pixmap.
    //
    // OpacityAnimator and not NumberAnimation: it runs on the render thread. Under
    // the pywal palette the colours glide during the fade, and the bar, dock and
    // launcher all repaint on the GUI thread; a NumberAnimation would stutter
    // with them.
    OpacityAnimator {
        id: fade
        from: 0
        to: 1
        easing.type: Easing.InOutSine
        onFinished: win._settle()
    }

    function _settle() {
        settleTimer.stop()
        win._back.source = ""
        win._load()
    }

    // A screen that is not being drawn (asleep, or its workspace hidden) gets no
    // frames, so a render-thread fade never ends there, and every later pick
    // would wait on it. Measured in a nested session, 2026-12-25. Nobody is
    // watching such a screen, so it cuts to the end.
    Timer {
        id: settleTimer
        interval: fade.duration + 300
        onTriggered: {
            if (!fade.running) return
            fade.stop()
            fade.target.opacity = 1
            win._settle()
        }
    }

    // ── where the path comes from ─────────────────────────────────────────
    // ~/.local/state/hyprahaan/wallpaper, one line, written by
    // finder/apply-wallpaper.sh. It sits beside the dock pins, the night-light
    // temperature and the reminders for the reasons those are there: it is
    // per-machine state rather than design, it must not reach the public
    // mirror, and a deploy copies files INTO ~/.config — a store kept there
    // would be clobbered by the very update that ships a wallpaper change.
    //
    // It also replaces hyprpaper.conf as the one place the desktop and the
    // LOCK SCREEN agree on what the wallpaper is; lockscreen/LockSurface.qml
    // reads this same file.
    readonly property string _home: Quickshell.env("HOME") || ""
    readonly property string statePath:
        (Quickshell.env("XDG_STATE_HOME") || win._home + "/.local/state")
        + "/hyprahaan/wallpaper"

    // blockLoading, for the same reason imgA is synchronous: the path has to be
    // known on the frame the surface is first drawn, not a tick later. The lock
    // screen measured that gap at ~108 ms and committed the WRONG image inside
    // it; here the equivalent is a black desktop that then pops.
    FileView {
        id: stateFile
        path: win.statePath
        blockLoading: true
        blockAllReads: true
        onLoaded:      win.path = String(stateFile.text()).trim()
        onLoadFailed:  win.path = ""
    }

    // watchChanges is NOT used, and that is deliberate. The writer replaces this
    // file with a temp-file `mv` so a reader can never see half a path, and a
    // file watch follows the INODE — it fires once and then never again, which
    // is the exact trap ui.conf and the dock's pin store both document. So the
    // watch is on the DIRECTORY, and it is StateDir's: the dock's pin store
    // watches the same directory, and one shell should not hold two identical
    // inotify watches on it.
    property var _watchConn: Connections {
        target: StateDir
        function onChanged() {
            stateFile.reload()
            win.path = String(stateFile.text()).trim()
        }
    }
}
