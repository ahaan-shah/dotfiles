pragma Singleton

import QtQuick
import Quickshell.Io

// The single source of Hyprland window state for both the dock and the
// switcher. Previously these were two separate singletons in two separate
// processes (macdock's WindowTracker and macswitcher's WindowList), each
// running its own `hyprctl clients -j` / `activewindow -j` poll loop against
// the same compositor. This is that work done once.
//
// Exposes:
//   WindowTracker.runningClasses  – Set<string> (all window classes open)
//   WindowTracker.activeClass     – string      (class of the focused window)
//   WindowTracker.activeAddress   – string
//   WindowTracker.windowList      – raw order, as hyprctl returns it (the dock
//                                   relies on this order for class cycling)
//   WindowTracker.windowsMru      – same set, most-recently-focused first
//                                   (what the switcher's Alt+Tab order needs)
//   WindowTracker.windowsFor(cls) – windows matching a class
QtObject {
    id: root

    // ── public API ────────────────────────────────────────────────
    property var runningClasses: ({})   // object used as Set: { "firefox": true, … }
    property string activeClass: ""
    property string activeAddress: ""
    property var windowList: []         // raw array of {class, address, title}
    // general:layout as Hyprland reports it ("scrolling", "dwindle", …). The
    // bar's apps module orders by strip position only in "scrolling".
    property string layout: ""

    function windowsFor(cls, titleHint) {
        if ((!cls || cls === "") && (!titleHint || titleHint === "")) return []
        const lc  = cls ? cls.toLowerCase() : ""
        const th  = titleHint ? titleHint.toLowerCase() : ""
        return root.windowList.filter(w => {
            // 1. Exact class match
            if (lc && w.class === lc) return true
            // Everything below is fuzzy. It stops where the window's class and
            // the pattern belong to two different .desktop files — otherwise
            // "opentern-dev" passes rule 2 for the "opentern" pin and the
            // other way round under rule 3. See DesktopEntryCache.distinctApps.
            if (lc && DesktopEntryCache.distinctApps(lc, w.class)) return false
            // 2. Class contains the pattern (handles chromium webapp classes)
            if (lc && lc !== "" && w.class.includes(lc)) return true
            // 3. Pattern contains the class
            if (lc && lc !== "" && lc.includes(w.class) && w.class !== "") return true
            // 4. Same checks against initialClass
            if (lc && w.initialClass && w.initialClass.includes(lc)) return true
            if (lc && w.initialClass && lc.includes(w.initialClass) && w.initialClass !== "") return true
            // 5. Title fallback — window title contains the app name hint
            if (th && th !== "" && w.title.toLowerCase().includes(th)) return true
            return false
        })
    }

    function isRunning(cls, titleHint) {
        return windowsFor(cls, titleHint).length > 0
    }

    // Most-recently-focused first. Kept as a separate view rather than sorting
    // windowList in place: the dock cycles through a class's windows in the
    // order hyprctl reports them, and re-ordering that by focus history would
    // silently change which window a repeated dock click lands on.
    readonly property var windowsMru: {
        const copy = root.windowList.slice()
        copy.sort((a, b) => a.focusHistoryID - b.focusHistoryID)
        return copy
    }

    // ── the order windows were opened in, for the bar ──────────
    // Ahaan: "Dont rearrange the appicons, let them be in order of opened".
    // hyprctl's client list is NOT that order: raising a window moves it in
    // the list, so the row reshuffled on every click. Hyprland reports no
    // open time, so the bar keeps its own: each address gets the next number
    // the first time it is seen, and the list is sorted by it. Windows that
    // were already open when the shell started are numbered by pid, which is
    // launch order for separate apps. A plain object mutated in place, so
    // numbering a new window does not re-run the bindings that read it.
    //
    // Scrolling layout (Ahaan, 2026-11-13: "ordered based on the order i have
    // them in the workspace"): there the strip IS the order, so tiled windows
    // sort by position, left column to right and top to bottom within a
    // column; floating windows follow, in open order. Scrolling the strip
    // shifts every x equally, so the order does not move with it. Tiling and
    // floating keep open order, which Ahaan likes there.
    readonly property var _openSeq: ({ n: 0, of: {} })
    function openOrder(list) {
        const seq = root._openSeq
        const fresh = list.filter(w => seq.of[(w.address || "").toLowerCase()] === undefined)
                          .sort((a, b) => (a.pid || 0) - (b.pid || 0))
        for (let i = 0; i < fresh.length; i++)
            seq.of[(fresh[i].address || "").toLowerCase()] = ++seq.n
        const opened = (a, b) => seq.of[(a.address || "").toLowerCase()]
                               - seq.of[(b.address || "").toLowerCase()]
        if (root.layout !== "scrolling") return list.slice().sort(opened)
        return list.slice().sort((a, b) => {
            if (!!a.floating !== !!b.floating) return a.floating ? 1 : -1
            if (a.floating) return opened(a, b)
            return (a.x - b.x) || (a.y - b.y) || opened(a, b)
        })
    }

    // Force an immediate poll instead of waiting up to a full interval. The
    // switcher calls this as it opens so its list is current at that moment.
    function refresh() {
        root._clientsBuf = ""
        clientsProc.running = true
    }
    function refreshActive() {
        root._activeBuf = ""
        activeProc.running = true
    }

    // ── internal ──────────────────────────────────────────────────
    property var _clientsProcess: Process {
        id: clientsProc
        command: ["bash", "-c", "hyprctl clients -j"]
        running: false
        stdout: SplitParser {
            splitMarker: ""
            onRead: data => root._clientsBuf += data
        }
    }

    property var _activeProcess: Process {
        id: activeProc
        command: ["bash", "-c", "hyprctl activewindow -j"]
        running: false
        stdout: SplitParser {
            splitMarker: ""
            onRead: data => root._activeBuf += data
        }
    }

    // Layout poll: 1 s is plenty, SUPER+SHIFT+L is a human keypress, and it
    // is one tiny hyprctl call (same shape as the two polls above).
    property string _layoutBuf: ""
    property var _layoutProcess: Process {
        id: layoutProc
        command: ["bash", "-c", "hyprctl getoption general:layout -j"]
        running: false
        stdout: SplitParser {
            splitMarker: ""
            onRead: data => root._layoutBuf += data
        }
    }
    property var _layoutTimer: Timer {
        interval: 1000
        running: true
        repeat: true
        triggeredOnStart: true
        onTriggered: { root._layoutBuf = ""; layoutProc.running = true }
    }
    property var _layoutConn: Connections {
        target: layoutProc
        function onRunningChanged() {
            if (layoutProc.running) return
            try { root.layout = JSON.parse(root._layoutBuf).str ?? "" } catch (e) {}
        }
    }

    property string _clientsBuf: ""
    property string _activeBuf: ""

    property var _pollTimer: Timer {
        interval: 350
        running: true
        repeat: true
        onTriggered: {
            root._clientsBuf = ""
            clientsProc.running = true
        }
    }

    // Fast timer just for active window — drives dot highlight responsiveness
    property var _activePollTimer: Timer {
        interval: 150
        running: true
        repeat: true
        onTriggered: {
            root._activeBuf = ""
            activeProc.running = true
        }
    }

    // Parse clients JSON when process exits
    property var _clientsConn: Connections {
        target: clientsProc
        function onRunningChanged() {
            if (clientsProc.running) return
            try {
                const arr = JSON.parse(root._clientsBuf)

                // Skip dialog/portal windows — they should never appear in the dock
                const skipClasses = new Set([
                    "", "xdg-desktop-portal", "xdg-desktop-portal-gnome",
                    "xdg-desktop-portal-gtk", "xdg-desktop-portal-kde",
                    "gcr-prompter", "polkit-gnome-authentication-agent-1"
                ])
                const filtered = arr.filter(w => !skipClasses.has((w.class ?? "").toLowerCase()))

                root.windowList = filtered.map(w => ({
                    class:         (w.class        ?? "").toLowerCase(),
                    initialClass:  (w.initialClass ?? w.class ?? "").toLowerCase(),
                    address:       w.address       ?? "",
                    title:         w.title         ?? "",
                    initialTitle:  w.initialTitle  ?? w.title ?? "",
                    pid:           w.pid           ?? 0,
                    workspaceId:   w.workspace?.id   ?? 0,
                    workspaceName: (w.workspace?.name ?? "").toLowerCase(),
                    x:             w.at?.[0]   ?? 0,
                    y:             w.at?.[1]   ?? 0,
                    ww:            w.size?.[0] ?? 0,
                    wh:            w.size?.[1] ?? 0,
                    // switcher-only fields
                    floating:       w.floating ?? false,
                    focusHistoryID: w.focusHistoryID ?? 9999
                }))
                const cls = {}
                filtered.forEach(w => { if (w.class) cls[w.class.toLowerCase()] = true })
                root.runningClasses = cls
            } catch (e) {}
        }
    }

    // Parse activewindow JSON when process exits
    property var _activeConn: Connections {
        target: activeProc
        function onRunningChanged() {
            if (activeProc.running) return
            try {
                const obj = JSON.parse(root._activeBuf)
                root.activeClass   = (obj.class   ?? "").toLowerCase()
                root.activeAddress = (obj.address ?? "").toLowerCase()
            } catch (e) {
                root.activeClass = ""
            }
        }
    }

    Component.onCompleted: {
        root._clientsBuf = ""
        root._activeBuf  = ""
        clientsProc.running = true
        activeProc.running  = true
    }
}
