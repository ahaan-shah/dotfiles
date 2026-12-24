pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls
import QtQuick.Shapes
import Quickshell
import "."

Item {
    id: root

    // ── Sizing knobs ──────────────────────────────────────────────
    readonly property int baseIconSize: 34
    readonly property int maxIconSize:  40
    readonly property int magnRadius:   45
    readonly property int dockPadH:     5   // left/right padding inside pill
    readonly property int dockPadV:     0   // top/bottom padding inside pill
    readonly property int iconSpacing:  0
    readonly property real floatMargin: 4 * (1 - root.flushT)   // gap between pill bottom and screen edge

    // ── The bar's style, worn by the dock ─────────────────────────
    // Ahaan, 2026-12-24: "make my dock match the bar automatically". Islands is
    // the two pills this had; full is one, with a line between the apps and the
    // Downloads drawer; compact is that one standing on the screen's edge, its
    // sides curving out into it ("make the edges smooth, not abrupt cuts").
    readonly property bool joined: UiConfig.barStyle === "full" || UiConfig.barStyle === "compact"
    // MacShell.qml says when the dock is standing on the edge: not while it flies
    // to another one, and not beside a side bar, where the edge is the bar's.
    property bool grounded: true
    property real flushT: UiConfig.barStyle === "compact" && root.grounded ? 1 : 0
    Behavior on flushT { NumberAnimation { duration: 140; easing.type: Easing.OutCubic } }

    // ── Which way the dock faces ──────────────────────────────────
    // Not an edge name but an angle, because the dock TURNS between edges
    // rather than being redrawn at the new one. Ahaan, 2026-09-26: switching
    // edge "abruptly cuts from 0 to 90 degrees and then moves smoothly to the
    // new location" — make the angle gradual, and have it finish at the same
    // moment the dock arrives. So MacShell.qml drives `angle` and `side` from
    // the same progress value as the position, and everything here is laid
    // out from them continuously.
    //
    //   angle  0 = row runs left-to-right (bottom), 90 = top-to-bottom (sides)
    //   side  +1 = the edge is on the row's clockwise side (bottom, left)
    //         -1 = the other side (right)
    //
    // Two vectors follow: d, the row's direction, and n, pointing from the row
    // towards the screen edge. n is side times the row turned a quarter, so
    // flying left <-> right swings `side` through 0 and the icons pass over
    // the row's centre line to the far side instead of the whole row spinning
    // round and reversing its order. The pill is symmetric, so turning it by
    // `angle` is right for either side.
    //
    // Everything measured along the row — `hoverX`, `cellX`, `rowWidth`, the
    // drag — keeps the bottom dock's names and means distance along d.
    property real angle: 0
    property real side: 1
    readonly property real _c: Math.cos(root.angle * Math.PI / 180)
    readonly property real _s: Math.sin(root.angle * Math.PI / 180)
    readonly property real dx: root._c
    readonly property real dy: root._s
    readonly property real nx: -root.side * root._s
    readonly property real ny:  root.side * root._c
    readonly property bool vertical: root.angle > 45

    // ── Mouse X in row coordinates (–1 = outside) ─────────────────
    property real hoverX: -1

    // Whether the pointer is anywhere over the dock's own footprint.
    // Read by shell.qml — must be set from dockMouseArea below, not a second
    // overlapping MouseArea, since QtQuick only delivers hover (entered/
    // exited) to the topmost hoverEnabled MouseArea at a given point; an
    // externally-added MouseArea sitting behind this one in z-order never
    // sees these events at all.
    property bool hovered: false

    // ── Multi-instance hover preview ────────────────────────────────
    // Detection is driven centrally off dockMouseArea/hoverX below (NOT off
    // DockIcon's own nested MouseArea — per the note on `hovered` above, a
    // topmost MouseArea like dockMouseArea is the only one that reliably
    // receives hover in this layout; DockIcon's own MouseArea only gets
    // clicks, via NoButton + propagateComposedEvents fallthrough, which
    // doesn't extend to raw hover/entered/exited).
    //
    // Actual show/hide state lives in the DockPreview singleton, not here —
    // shell.qml's preview popup is a separate per-screen PanelWindow in its
    // own Variants block, and ids declared in this Dock instance aren't
    // visible there. See DockPreview.qml for why.
    property var screen: null   // set by shell.qml to this Dock's ShellScreen

    // Which icon (by windowClass) is the current hover-intent candidate —
    // "" means none. Used purely to detect "did the hovered icon change".
    property string _hoverCandidateClass: ""

    function _updateHoverCandidate() {
        if (root.hoverX < 0) {
            _setHoverCandidate("", null)
            return
        }
        // By slot, not childAt(): the cells are placed along a direction, so
        // "which cell is at this distance along the row" is a lookup in the
        // layout the cells themselves are placed from.
        let item = null
        const apps = root.dynamicApps
        for (let i = 0; i < apps.length; i++) {
            const x0 = root.cellX[i] ?? 0
            if (root.hoverX >= x0 && root.hoverX < x0 + root._cellW(apps[i])) {
                item = iconRepeater.itemAt(i)
                break
            }
        }
        if (!item || item.separator || !item.windowClass || item.windowClass === "") {
            _setHoverCandidate("", null)
            return
        }
        _setHoverCandidate(item.windowClass, item)
    }

    function _setHoverCandidate(cls, item) {
        if (cls === root._hoverCandidateClass) return
        root._hoverCandidateClass = cls
        _previewIntentTimer.stop()

        const isActiveScreen = DockPreview.activeScreen === root.screen
        if (cls === "") {
            if (DockPreview.visible && isActiveScreen) DockPreview.scheduleClose()
            return
        }

        // Any running app, not only one with two or more windows (Ahaan,
        // 2026-09-30: "even 1 window ... so i can see what it is anyway").
        // A click on a one-window icon still focuses it directly; only the
        // hover shows the preview for it.
        if (WindowTracker.windowsFor(cls, "").length >= 1) {
            _previewIntentTimer.item = item
            _previewIntentTimer.restart()
        } else if (DockPreview.visible && isActiveScreen) {
            DockPreview.scheduleClose()
        }
    }

    // Put the popup up over `item` (a DockIcon delegate) right now. Shared by
    // the sustained-hover gate below and by a left-click on a multi-instance
    // icon (DockIcon's previewRequested) — the click wants exactly what the
    // hover produces, minus the 500ms wait. It lives here rather than in the
    // delegate because DockPreview.show() needs this Dock's height and its
    // ShellScreen, and a delegate knows neither.
    //
    // The window count is re-read here rather than trusted from the caller:
    // the hover path can have had 500ms to go stale, and the click path can
    // fire on an icon whose last window closed between the hover and the
    // press. No window left means there is nothing to show. One is enough
    // since 2026-09-30 — the preview is also for seeing what an app has open,
    // not only for choosing between windows.
    function showPreviewFor(item) {
        if (!item || item.separator || !item.windowClass) return
        _previewIntentTimer.stop()
        const wins = WindowTracker.windowsFor(item.windowClass, "")
        if (wins.length < 1) return
        // The anchor is the icon's edge FACING AWAY from the screen edge, at
        // the middle of the icon — the top-centre on a bottom dock, where this
        // always pointed. `local` is the same point in the dock window's own
        // coordinates, which is what a side dock's popup is placed by: both
        // windows span the same full-height strip, so a window-local y means
        // the same thing in each, where a global y would have to know where
        // the compositor put the strip under the bar.
        const p = item.mapToGlobal(item.width / 2, 0)
        const local = item.mapToItem(null, item.width / 2, item.height / 2)
        DockPreview.show(wins, item.iconPath, p.x, p.y,
                         root.vertical ? root.width : root.height, root.screen, local.y)
    }

    // The Downloads stack's popup, anchored to its icon. Everything in
    // GLOBAL coordinates: the popup's window is full-screen while open (it is
    // its own click-outside catcher — see MacShell.qml), so unlike the window
    // preview it has no strip of its own to place a window-local y in.
    function toggleStackFor(item) {
        if (!item) return
        const p = item.mapToGlobal(item.width / 2, 0)
        const c = item.mapToGlobal(item.width / 2, item.height / 2)
        DownloadsStack.toggle(p.x, p.y, root.vertical ? root.width : root.height,
                              root.screen, c.y)
    }

    // Sustained-hover gate — only shows the popup after 500ms of continuous
    // hover over the same multi-instance icon.
    property var _previewIntentTimer: Timer {
        property var item: null
        interval: 500
        repeat:   false
        onTriggered: root.showPreviewFor(item)
    }

    // ── Home-relative paths ──────────────────────────────
    // A pin's icon living under the user's home is stored with a leading "~/"
    // and expanded here — DockModel.qml's ListElements cannot evaluate JS, so
    // the seed could never spell out a real path, and the store inherits the
    // same convention so a hand-edit reads the same in both files. Only a
    // leading "~/" is treated specially; absolute paths pass through untouched.
    readonly property string homeDir: Quickshell.env("HOME") || ""
    // A pin's `icon` is a name, a ~/-relative file, an absolute file, or an
    // already-resolved URL — see the header of DockPins.qml. A NAME goes
    // through the shared theme index, so pinned icons follow Settings -> Icons
    // instead of being frozen to whatever theme was current when they were
    // pinned.
    function _resolveDockIcon(v) {
        if (typeof v !== "string" || v === "") return v
        if (v.substring(0, 2) === "~/") return root.homeDir + v.substring(1)
        if (v.charAt(0) === "/")        return v
        // Already a URL — "file://…" or "image://icon/…". A pin created by
        // right-clicking a window whose class has no .desktop entry carries one
        // of these, and feeding it back through resolveIconPath() below would
        // produce "image://icon/image://icon/foo" and a blank tile.
        if (v.indexOf("://") > 0)       return v
        // resolveIconPath falls back to image://icon/<name> when the theme has
        // no such icon, which is a working last resort rather than a blank tile.
        return DesktopEntryCache.resolveIconPath(v)
    }

    // ── Stable state ──────────────────────────────────────────────
    // ONE ordered list of dock slots, pinned and unpinned together, keyed by
    // window class. This was two lists — the pinned block from DockModel, then
    // whatever was open — which was fine while the pinned block could not
    // change, and is exactly wrong now that it can: promoting a running app out
    // of the second list would land it at the END of the first, hopping the
    // icon left over every unpinned one before it, at the moment the user is
    // pointing at it. With one list a right-click only flips `isPinned` on a
    // slot that is already in place, so an app pins where the pointer is.
    // Order survives a restart because the store is written back in this same
    // order — see DockPins.setPins().
    property var _slotOrder: []
    property var dynamicApps:    []  // written atomically by _rebuild(), never a binding

    // ── Rebuild the model ─────────────────────────────────────────
    // Called by Connections whenever the window list, the pin store or the
    // icon index changes.
    // Keeping all mutation here (never inside a binding expression)
    // prevents QML's binding engine from cascading re-evaluations that
    // corrupt the Repeater model and terminate open apps.
    function _rebuild() {
        // Nothing until the pin store has actually been read. Both sources here
        // are async, and whichever lands first sets the slot order: with the
        // window list arriving first, every open app took a slot BEFORE the
        // pins existed and the pinned block came up shuffled into compositor
        // order — measured, on a dock that should have opened kitty-first and
        // opened Files-first instead. An empty dock for the few ms a `cat`
        // takes is the correct thing to draw.
        if (!DockPins.ready) return

        // A rebuild reassigns dynamicApps, which regenerates every Repeater
        // delegate — under a drag that destroys the item the pointer is
        // holding. The window list is polled every 350ms, so this is not a
        // rare collision; it is one app opening away at any moment. Deferred
        // and replayed by endDrag().
        if (root._dragKey !== "") {
            root._rebuildPending = true
            return
        }

        const byKey = ({})

        // 1. The pinned slots, in the store's order.
        const pinEntries = []
        const pins = DockPins.pins
        for (let i = 0; i < pins.length; i++) {
            const p   = pins[i]
            const key = DockPins.keyFor(p, i)
            if (byKey[key]) continue      // a duplicated class in a hand-edited
                                          // file would otherwise claim two slots
            const e = {
                key:         key,
                name:        p.name,
                icon:        root._resolveDockIcon(p.icon),
                // What goes back to the store when the list is rewritten. The
                // resolved path must not: writing that back would freeze this
                // pin to today's icon theme.
                rawIcon:     p.icon,
                rawCommand:  p.command,
                command:     p.command,
                windowClass: p.windowClass,
                separator:   p.separator === true,
                isPinned:    true
            }
            byKey[key] = e
            pinEntries.push(e)
        }

        const coveredClasses = new Set()
        pinEntries.forEach(p => {
            if (p.windowClass && p.windowClass !== "")
                coveredClasses.add(p.windowClass.toLowerCase())
        })

        // 2. Open windows no pin already accounts for.
        const openEntries = []
        WindowTracker.windowList.forEach(w => {
            if (!w.class || w.class === "") return
            if (byKey[w.class]) return
            let covered = false
            coveredClasses.forEach(c => {
                // Same fuzz and the same limit as WindowTracker.windowsFor():
                // a window whose class another .desktop file claims gets its
                // own slot (Opentern Dev beside a pinned Opentern).
                if ((w.class.includes(c) || c.includes(w.class))
                        && !DesktopEntryCache.distinctApps(c, w.class)) covered = true
            })
            if (covered) return
            // The APP's name, not the window's title. A title is whatever the
            // window happens to say at this instant — an unpinned Nautilus
            // caught mid-load reported "Loading…" — and that string is what
            // the letter-tile fallback takes its initial from and what the pin
            // toast names when this slot is right-clicked.
            const wde = DesktopEntryCache.entryForClass(w.class)
            const e = {
                key:         w.class,
                name:        (wde && wde.name) ? wde.name
                                               : (w.initialTitle || w.title || w.class),
                icon:        root.resolveIcon(w),
                rawIcon:     "",
                rawCommand:  "",
                command:     "",
                windowClass: w.class,
                separator:   false,
                isPinned:    false
            }
            byKey[w.class] = e
            openEntries.push(e)
        })

        // 3. Order: keep every slot exactly where it already was, drop the ones
        //    that are gone, append what is new — pins first (they carry their
        //    own stored order into an empty list at startup), then windows in
        //    the order the compositor reports them.
        const seen  = new Set()
        const order = []
        const take  = k => {
            if (!byKey[k] || seen.has(k)) return
            seen.add(k)
            order.push(k)
        }
        root._slotOrder.forEach(take)
        pinEntries.forEach(e  => take(e.key))
        openEntries.forEach(e => take(e.key))

        const apps = order.map(k => byKey[k])
        root._slotOrder = order
        // Positions first, model second. Assigning dynamicApps regenerates the
        // Repeater synchronously, and a delegate created while cellX still
        // describes the OLD list is born at the wrong x — then slides there
        // from it, because by then its Behavior is live.
        root._relayout(apps)
        root.dynamicApps = apps
    }

    // ── Layout ────────────────────────────────────────────────────
    // x per slot, indexed by MODEL index but computed in VISUAL order, which
    // are the same thing except while a drag is shuffling icons around. The Row
    // this replaced could not do that: a Row positions by child order, and the
    // child order comes from a JS-array model that is wholesale-replaced on
    // every rebuild, so a reorder was a pop rather than a slide. Positioning
    // each cell by an animated x is what makes the neighbours slide out of the
    // way — see the Behavior in DockIcon.qml.
    property var  cellX:    []
    property real rowWidth: root.dockPadH * 2

    function _cellW(e) { return (e && e.separator) ? 18 : root.baseIconSize + 8 }

    function _relayout(apps) {
        const n     = apps.length
        const order = []
        for (let i = 0; i < n; i++) order.push(i)

        // The dragged icon is lifted out of the flow and re-inserted at the
        // slot the pointer is over; everything between closes up behind it.
        const from = root._dragIndex
        const to   = root._dragTo
        if (from >= 0 && to >= 0 && from !== to && from < n && to < n) {
            order.splice(from, 1)
            order.splice(to, 0, from)
        }

        const xs = new Array(n)
        let content = 0
        for (let v = 0; v < n; v++) {
            const mi = order[v]
            xs[mi] = root.dockPadH + content
            content += root._cellW(apps[mi])
            if (v < n - 1) content += root.iconSpacing
        }
        root.cellX    = xs
        root.rowWidth = root.dockPadH * 2 + content
    }

    // ── Reorder by drag ───────────────────────────────────────────
    // Press and hold an icon to pick it up, then drag it. The arming step is
    // what keeps a dock icon a button: a plain press-and-move would make every
    // slightly sloppy click a potential reorder, on a control whose whole job
    // is to be clicked. It is a hold and not a double-click because a
    // double-click's FIRST click cannot be suppressed without delaying every
    // ordinary click by the double-click interval — see DockIcon.qml.
    property string _armedKey: ""       // double-clicked, ready to be moved
    property string _dragKey:  ""       // actually being dragged right now
    property int    _dragIndex: -1      // its index in dynamicApps
    property int    _dragTo:    -1      // the index it would land on
    property real   _dragX:     0       // pointer x, in iconRow coordinates
    property bool   _rebuildPending: false

    // Read by shell.qml: the dock must not auto-hide out from under a drag.
    readonly property bool dragActive: root._dragKey !== ""

    // A backstop only: arming normally ends with the release that ends the
    // hold. This covers the case where that release never arrives because the
    // grab was taken away.
    property var _disarmTimer: Timer {
        id: disarmTimer
        interval: 3000
        repeat:   false
        onTriggered: root._armedKey = ""
    }

    function armSlot(key) {
        root._armedKey = key
        disarmTimer.restart()
        if (DockPreview.visible) DockPreview.hideNow()
    }

    function beginDrag(key, index) {
        if (index < 0 || index >= root.dynamicApps.length) return
        root._dragKey   = key
        root._dragIndex = index
        root._dragTo    = index
        disarmTimer.stop()
        // Magnification and the multi-instance preview both key off the
        // pointer, and both are noise while an icon is being carried.
        root.hoverX = -1
        root._setHoverCandidate("", null)
    }

    function updateDrag(rowX) {
        if (root._dragKey === "") return
        root._dragX = rowX
        const to = root._dropIndexAt(rowX)
        if (to !== root._dragTo) {
            root._dragTo = to
            root._relayout(root.dynamicApps)
        }
    }

    // Which slot the pointer is over, measured against the layout the list had
    // BEFORE the drag started. Hit-testing the shuffled layout instead would
    // feed the shuffle back into itself and make the icons oscillate around
    // every boundary.
    function _dropIndexAt(px) {
        const apps = root.dynamicApps
        const n    = apps.length
        if (n === 0) return -1
        let x = root.dockPadH
        for (let i = 0; i < n; i++) {
            const w = root._cellW(apps[i])
            if (px < x + w) return i
            x += w + root.iconSpacing
        }
        return n - 1
    }

    function endDrag(commit) {
        const from = root._dragIndex
        const to   = root._dragTo

        root._dragKey   = ""
        root._dragIndex = -1
        root._dragTo    = -1
        root._armedKey  = ""        // one move per double-click

        if (commit && from >= 0 && to >= 0 && from !== to) {
            const apps  = root.dynamicApps.slice()
            const moved = apps.splice(from, 1)[0]
            apps.splice(to, 0, moved)
            root._slotOrder = apps.map(e => e.key)
            root._relayout(apps)
            root.dynamicApps = apps
            root._persistOrder(apps)
        } else {
            root._relayout(root.dynamicApps)
        }

        if (root._rebuildPending) {
            root._rebuildPending = false
            root._rebuild()
        }
    }

    // The store holds the pinned slots in dock order, so a drag that moved one
    // of them has to rewrite it — and a drag that only moved a running,
    // unpinned icon has nothing to say to it. Comparing before writing keeps a
    // session-only rearrangement off the disk entirely.
    function _persistOrder(apps) {
        const next = []
        apps.forEach(e => { if (e.isPinned) next.push(root._pinRecord(e)) })

        const now = DockPins.pins
        let same = (now.length === next.length)
        for (let i = 0; same && i < next.length; i++) {
            if (DockPins.keyFor(now[i], i) !== String(next[i].windowClass).toLowerCase())
                same = false
        }
        if (!same) DockPins.setPins(next)
    }

    // ── Pinning ───────────────────────────────────────────────────
    // Right-click toggles. The whole pin list is rewritten from the CURRENT
    // dock order rather than patched, because that order is the only record of
    // where the pins sit relative to each other — see _slotOrder above.
    function togglePin(key) {
        const slots = root.dynamicApps
        let target = null
        for (let i = 0; i < slots.length; i++)
            if (slots[i].key === key) target = slots[i]
        if (!target || target.separator) return

        const next = []
        let added = null
        slots.forEach(e => {
            if (e.key === key) {
                if (!target.isPinned) {
                    added = root._pinRecord(e)
                    next.push(added)
                }
                return                       // pinned + right-clicked = unpin,
                                             // so it is simply not carried over
            }
            if (e.isPinned) next.push(root._pinRecord(e))
        })
        DockPins.setPins(next)

        // The name the DOCK will show from now on, which for a newly pinned app
        // is the .desktop entry's ("Spotify") and not the window title it was
        // carrying a moment ago ("Spotify Premium").
        root._toast(added ? "Pinned " + added.name + " to the dock"
                          : "Removed " + target.name + " from the dock")
    }

    // A slot as it is stored. Pinned slots round-trip what they came in with;
    // an unpinned one has to be turned into something that can still be
    // launched after the app is quit, which is what the .desktop entry is for.
    function _pinRecord(e) {
        if (e.isPinned) {
            return {
                name:        e.name,
                icon:        e.rawIcon,
                command:     e.rawCommand,
                windowClass: e.windowClass,
                separator:   e.separator
            }
        }
        const de    = DesktopEntryCache.entryForClass(e.windowClass)
        // This desktop's own preference outranks the .desktop file's Icon=, or
        // pinning Files by right-click would swap Dolphin's icon for Nautilus's.
        const alias = IconResolver.aliasFor(e.windowClass)
        return {
            name:        (de && de.name) ? de.name : e.name,
            // A NAME, so this pin follows Settings -> Icons like every other
            // one. Only when there is no alias and no entry at all does the
            // already-resolved URL get stored — _resolveDockIcon() passes those
            // through untouched.
            icon:        alias !== ""      ? alias
                       : (de && de.icon)   ? de.icon
                       : e.icon,
            command:     (de && de.exec) ? de.exec : root._guessCommand(e.windowClass),
            windowClass: e.windowClass,
            separator:   false
        }
    }

    // Last resort for a window with no .desktop file behind it. The reverse-DNS
    // class of a well-behaved app is its binary ("org.gnome.nautilus" ->
    // "nautilus"), and a plain class usually IS the binary ("kitty"). It is a
    // guess, and a wrong one costs a dock icon that does nothing when clicked
    // while the app is closed — not a crash.
    function _guessCommand(cls) {
        if (!cls || cls === "") return ""
        const segs = cls.split(".")
        return segs.length > 1 ? segs[segs.length - 1].toLowerCase() : cls
    }

    // ── Pin confirmation ──────────────────────────────────────────
    // A right-click changes something with no visible effect at the moment it
    // happens: whether the icon is still there tomorrow. Hence a word about it.
    // It lives HERE and not in DockIcon because pinning rewrites dynamicApps,
    // and the Repeater destroys and recreates every delegate when that array's
    // contents change — an animation started inside an icon dies instantly.
    property string _toastText: ""
    function _toast(msg) {
        root._toastText = msg
        pinToast.opacity = 1
        toastTimer.restart()
    }

    // Trigger rebuild whenever the window list changes
    property var _trackerConn: Connections {
        target: WindowTracker
        function onWindowListChanged() { root._rebuild() }
    }

    // The pin store is read asynchronously and can be written by a hand-edit or
    // by a second macshell instance, so the dock follows it rather than
    // sampling it once at startup.
    property var _pinsConn: Connections {
        target: DockPins
        function onPinsChanged() { root._rebuild() }
        // Not the same signal: a store holding an empty pin list assigns the
        // same [] it started with, which emits nothing at all, and the dock
        // would then never draw its running apps either.
        function onReadyChanged() { root._rebuild() }
    }

    // Re-resolve icons once DesktopEntryCache's async index actually lands —
    // a window already open when macdock starts can race the singleton's
    // own first-load Process, see DesktopEntryCache.qml's `ready` comment.
    property var _cacheConn: Connections {
        target: DesktopEntryCache
        function onReadyChanged() { root._rebuild() }
        // …and again whenever the index is rebuilt, which is how a pinned icon
        // picks up a new icon theme without restarting the shell.
        function onRevisionChanged() { root._rebuild() }
    }

    // ── Icon resolution for dynamic (unpinned) windows ───────────
    function resolveIcon(w) {
        const cls  = w.class        ?? ""
        const icls = w.initialClass ?? cls

        // 0. A class this desktop has an opinion about — Dolphin's icon for
        // Nautilus, and Papirus's zen-browser for zen. The table lives in
        // IconResolver; the switcher has always read it and the dock never did,
        // which is why an unpinned window could draw a different icon from the
        // pinned entry for the same app.
        const alias = IconResolver.aliasFor(cls)
        if (alias !== "") return DesktopEntryCache.resolveIconPath(alias)

        // 1. Look up the .desktop file by StartupWMClass — most reliable for webapps
        const desktopIcon = DesktopEntryCache.iconForClass(cls)
        if (desktopIcon !== "") return desktopIcon

        // Also try initialClass in case it differs
        if (icls !== cls) {
            const desktopIcon2 = DesktopEntryCache.iconForClass(icls)
            if (desktopIcon2 !== "") return desktopIcon2
        }

        // 2. Try system icon theme with stripped class name
        const prefixes = ["brave-", "chrome-", "chromium-", "msedge-", "firefox-"]
        for (let i = 0; i < prefixes.length; i++) {
            const p = prefixes[i]
            if (cls.startsWith(p)) {
                let s = cls.slice(p.length)
                s = s.replace(/[_-]+default$/i, "").replace(/__.*$/, "")
                const domainRoot = s.split(".")[0]
                if (domainRoot) return "image://icon/" + domainRoot
            }
        }

        // 3. Last dot-segment (e.g. "org.gnome.Nautilus" → "nautilus")
        const segments = cls.split(".")
        if (segments.length > 1) return "image://icon/" + segments[segments.length - 1].toLowerCase()

        // 4. Raw class — DockIcon's letter-tile fallback handles total failure
        return "image://icon/" + cls
    }

    // ── Pill dimensions ───────────────────────────────────────────
    // Named for the bottom dock, where they were written: pillWidth is the
    // pill's length ALONG the row and pillHeight its thickness away from the
    // edge, whichever way round the dock is.
    readonly property real pillWidth:  root.rowWidth + dockPadH * 2
    readonly property real pillHeight: maxIconSize + dockPadV * 2 + 14
    readonly property real thickness:  pillHeight + floatMargin + 10   // extra 10 for shadow room

    // The pill's length, animated — what the width Behavior used to be, back
    // when the length was always the width.
    property real len: root.pillWidth
    Behavior on len { NumberAnimation { duration: 140; easing.type: Easing.OutCubic } }

    // ── The mini-dock ─────────────────────────────────────────────
    // A second, smaller pill after the main one along the row — to its right
    // on a bottom dock, below it on a side dock — for widgets rather than apps.
    // Ahaan, 2026-10-29: the Downloads stack began as a slot at the end of the
    // main row behind a hairline separator, and "the separator also looks bad
    // ... split the dock into a new minidock beside it with these widgets".
    //
    // Same item, not a second window: the dock window's input mask is this
    // Item, so anything drawn inside it is clickable for free, the pair hides
    // and flies between edges as one, and the hover tracking below already
    // covers it. The two pills are centred as a GROUP, so the main pill sits
    // _shift back from the centre.
    readonly property var  miniWidgets: ["downloads"]
    // Joined, the two rows' end paddings overlap, for 22 px from the last app to
    // the drawer with the line in the middle: icons are 8 apart, and without the
    // overlap it was 28 ("too much of a gap").
    readonly property real miniGap:     root.joined ? -6 : 1.5 // three physical px at this panel's 2x (tried 8, 3, 1, 0.5, 1 on 2026-10-29); the two read as two pills
    readonly property real miniRowW:    root.dockPadH * 2 + root.miniWidgets.length * (root.baseIconSize + 8)
    readonly property real miniLen:     root.miniRowW + root.dockPadH * 2
    readonly property real _shift:      (root.miniGap + root.miniLen) / 2
    readonly property real groupLen:    root.len + root.miniGap + root.miniLen
    // Where each row starts, measured along the row from the item's centre.
    readonly property real _mainOrigin: -root.rowWidth / 2 - root._shift
    readonly property real _miniC:      (root.len + root.miniGap) / 2
    readonly property real _miniOrigin: root._miniC - root.miniRowW / 2

    // Total size this item occupies (pills + float gap): the bounding box of a
    // groupLen x thickness rectangle turned to `angle`. Exactly that rectangle
    // at either rest angle.
    width:  Math.abs(root._c) * root.groupLen + Math.abs(root._s) * root.thickness
    height: Math.abs(root._s) * root.groupLen + Math.abs(root._c) * root.thickness

    // Points inside this item, from its centre. `v` is a distance along n —
    // towards the screen edge — so "sits `gap` off the edge" is
    // v = thickness/2 - gap - (its own thickness)/2, at any angle.
    function _at(along, v) {
        return Qt.point(root.width  / 2 + root.dx * along + root.nx * v,
                        root.height / 2 + root.dy * along + root.ny * v)
    }
    readonly property point _pillC: root._at(-root._shift, root.thickness / 2 - root.floatMargin - root.pillHeight / 2)

    // ── Frosted glass background ──────────────────────────────────
    // Compact: the pill as one outline, whose lower corners turn from round to
    // flared as it comes down (flushT). The flare ends level with the edge and
    // one stroke below it, so the line thins away to nothing there; ended on the
    // edge it was a 2 px stub. The flares are outside this item, so they take no
    // clicks.
    Item {
        id: standing
        readonly property point c: root._at(0, root.thickness / 2 - root.floatMargin - root.pillHeight / 2)
        visible: root.flushT > 0
        width:  root.groupLen
        height: root.pillHeight
        x: c.x - width  / 2
        y: c.y - height / 2
        // The screen's edge is under it; on the right that is half a turn round.
        rotation: root.angle + (root.side < 0 ? 180 : 0)

        readonly property string outline: {
            const w = width, h = height, t = root.flushT
            const b = Theme.cardBorder / 2, k = Theme.cardRadius - b
            const f = Math.max(0, 2 * t - 1) * Theme.cardRadius   // flare
            const c = Math.max(0, 1 - 2 * t) * k                  // still round
            const y = h - b + 2 * b * Math.min(1, 2 * t)
            const e = f > 0 ? -f : c, q = Math.max(f, c), turn = f > 0 ? 0 : 1
            const arc = (rad, sweep, px, py) => rad > 0 ? `A${rad} ${rad} 0 0 ${sweep} ${px} ${py}` : ""
            return `M${b + e} ${y}` + arc(q, turn, b, y - q)
                 + `L${b} ${b + k}` + arc(k, 1, b + k, b)
                 + `L${w - b - k} ${b}` + arc(k, 1, w - b, b + k)
                 + `L${w - b} ${y - q}` + arc(q, turn, w - b - e, y)
        }
        Shape {
            anchors.fill: parent
            preferredRendererType: Shape.CurveRenderer
            ShapePath {
                strokeWidth: -1
                fillColor: pill.color
                PathSvg { path: standing.outline + "Z" }
            }
            ShapePath {
                fillColor: "transparent"
                strokeColor: pill.border.color
                strokeWidth: Theme.cardBorder
                capStyle: ShapePath.FlatCap
                joinStyle: ShapePath.RoundJoin
                PathSvg { path: standing.outline }
            }
        }
    }

    Rectangle {
        id: pill
        readonly property point c: root.joined ? standing.c : root._pillC
        visible: root.flushT === 0
        // Always a horizontal pill, turned by `angle` about its centre.
        width:  root.joined ? root.groupLen : root.len
        height: root.pillHeight
        // Theme.cardRadius, not a stadium: the dock was the one surface on this
        // desktop drawn as a full pill (pillHeight / 2 = 27 on the 54px body).
        // 20 matches the launcher, settings card and EVE card. Tried beside the
        // bar's rowRadius (12) on 2026-10-29 and Ahaan kept 20: the dock is 54px
        // tall to the islands' ~34, so 20 is the same proportion (Bar.qml's
        // Island note). One token, so a retune moves them together.
        radius: Theme.cardRadius
        rotation: root.angle
        x: c.x - width  / 2
        y: c.y - height / 2

        // The settings card's surface, token for token — Theme.bg, the 2px
        // Theme.line edge, Theme.cardRadius — so the dock reads as the same
        // system as the launcher and the settings menu (Ahaan, 2026-09-26:
        // the dock "does not look like the ui matches the rest of my system").
        // It was color0 at 0.82 with a color1 border at 0.55 and a drop
        // shadow, none of which anything else on this desktop wears; the
        // shadow was also a MultiEffect layer re-rendered every frame the
        // dock moved. The card has no shadow, so neither does this.
        //
        // The edge is Theme.barLine since 2026-09-30, not Theme.line: Ahaan
        // asked for the bar's quieter edge here too. Same reasoning — the
        // dock is always-on chrome, and Theme.line is the focused window's
        // colour. The pin toast below keeps Theme.line; it is transient.
        // And the ground is the bar's, not the card's, since 2026-12-24.
        color:        Theme.alpha(Theme.bg, Theme.barGround)
        border.color: Theme.barLine
        border.width: Theme.cardBorder

        Behavior on color        { ColorAnimation { duration: 600; easing.type: Easing.InOutCubic } }
        Behavior on border.color { ColorAnimation { duration: 600; easing.type: Easing.InOutCubic } }
    }

    // Between the apps and the Downloads drawer, in the dock's own edge: same
    // colour, same 2 px.
    Rectangle {
        readonly property point c: root._at((root._mainOrigin + root.rowWidth + root._miniOrigin) / 2,
                                            root.thickness / 2 - root.floatMargin - root.pillHeight / 2)
        visible: root.joined
        width:  Theme.cardBorder
        height: root.baseIconSize * 0.75
        radius: width / 2
        x: c.x - width  / 2
        y: c.y - height / 2
        rotation: root.angle
        color: pill.border.color
    }

    // ── Icon row ──────────────────────────────────────────────────
    // A plain Item, not a Row: cells are placed by an animated distance along
    // the row so a reorder can slide, and now at any angle. It covers this
    // whole item, so its coordinates are the Dock's; the row itself starts at
    // `origin`, half a rowWidth back along d from the centre, and sits
    // floatMargin off the edge like the pill.
    Item {
        id: iconRow
        anchors.fill: parent
        readonly property real thick: root.maxIconSize + 24
        readonly property point origin:
            root._at(root._mainOrigin, root.thickness / 2 - root.floatMargin - iconRow.thick / 2)

        Repeater {
            id: iconRepeater
            model: root.dynamicApps

            DockIcon {
                id: dockIcon
                required property var  modelData
                required property int  index

                appName:     modelData.name
                iconPath:    modelData.icon
                command:     modelData.command
                separator:   modelData.separator
                windowClass: modelData.windowClass
                isPinned:    modelData.isPinned

                dx:         root.dx
                dy:         root.dy
                nx:         root.nx
                ny:         root.ny
                ox:         iconRow.origin.x
                oy:         iconRow.origin.y
                angle:      root.angle
                baseSize:   root.baseIconSize
                maxSize:    root.maxIconSize
                magnRadius: root.magnRadius
                // Frozen while carrying an icon — a cell that grows under the
                // pointer mid-drag fights the drag for the same pixels.
                dockHoverX:  root.dragActive ? -1 : root.hoverX

                targetX:  root.cellX[index] ?? 0
                armed:    root._armedKey === modelData.key
                dragging: root._dragKey  === modelData.key
                dragX:    root._dragX

                onPinToggleRequested: root.togglePin(modelData.key)
                // Passes the delegate itself — showPreviewFor() anchors the
                // popup off its mapToGlobal, the same item childAt() hands the
                // hover path.
                onPreviewRequested:   root.showPreviewFor(dockIcon)
                onArmRequested:       root.armSlot(modelData.key)
                onArmCancelled:       root._armedKey = ""
                onDragStartRequested: root.beginDrag(modelData.key, index)
                onDragMoved:          rowX => root.updateDrag(rowX)
                onDragFinished:       committed => root.endDrag(committed)
            }
        }
    }

    // ── Mini-dock pill and its widgets ────────────────────────────
    // The main pill's surface exactly (see `pill` above for every token). Only
    // with the bar in islands; otherwise the widgets are on the main one.
    Rectangle {
        id: miniPill
        visible: !root.joined
        readonly property point c: root._at(root._miniC, root.thickness / 2 - root.floatMargin - root.pillHeight / 2)
        width:  root.miniLen
        height: root.pillHeight
        radius: Theme.cardRadius
        rotation: root.angle
        x: c.x - width  / 2
        y: c.y - height / 2
        color:        Theme.alpha(Theme.bg, Theme.barGround)
        border.color: Theme.barLine
        border.width: Theme.cardBorder
        Behavior on color        { ColorAnimation { duration: 600; easing.type: Easing.InOutCubic } }
        Behavior on border.color { ColorAnimation { duration: 600; easing.type: Easing.InOutCubic } }
    }

    Item {
        id: miniRow
        anchors.fill: parent
        readonly property point origin:
            root._at(root._miniOrigin, root.thickness / 2 - root.floatMargin - iconRow.thick / 2)

        // One delegate per widget. Only "downloads" exists; the next widget is
        // a new name in miniWidgets and a branch here.
        Repeater {
            model: root.miniWidgets

            DockIcon {
                id: widgetIcon
                required property string modelData
                required property int    index

                appName: "Downloads"
                stack:   true
                // No `badge` (defaults to 0, so DockIcon hides it): Ahaan had
                // the unseen-downloads count removed on 2026-10-31.
                // DownloadsStack.unseen still exists, now with no reader.

                dx: root.dx; dy: root.dy; nx: root.nx; ny: root.ny
                ox: miniRow.origin.x
                oy: miniRow.origin.y
                angle:      root.angle
                baseSize:   root.baseIconSize
                maxSize:    root.maxIconSize
                magnRadius: root.magnRadius
                // hoverX is measured along the MAIN row; shift it into this
                // row's coordinates so magnification works the same here.
                dockHoverX: (root.dragActive || root.hoverX < 0) ? -1
                            : root.hoverX + root._mainOrigin - root._miniOrigin
                targetX: root.dockPadH + index * (root.baseIconSize + 8)

                onStackRequested: root.toggleStackFor(widgetIcon)
            }
        }
    }

    // Sits above the pill, inside the panel window's 130px height (the pill
    // itself only occupies the bottom ~68 of that) and outside the input mask,
    // so it is never in the way of a click. On a side dock it sits beside the
    // pill, on the screen side away from the edge — MacShell.qml makes that
    // window wide enough to hold it.
    Rectangle {
        id: pinToast
        // Beside the pill on the side away from the edge: back along n from
        // the pill's centre by half the pill, the gap, and half of itself
        // measured the same way.
        readonly property real _back: root.pillHeight / 2 + 8
                                      + Math.abs(root.nx) * width / 2 + Math.abs(root.ny) * height / 2
        x: root._pillC.x - root.nx * _back - width  / 2
        y: root._pillC.y - root.ny * _back - height / 2

        // A small card of the same kind as the pill: Theme.bg, the 2px
        // Theme.line edge, the settings card's row radius and row type.
        width:  toastLabel.implicitWidth  + 28
        height: toastLabel.implicitHeight + 14
        radius: Theme.rowRadius

        color:        Theme.bg
        border.color: Theme.line
        border.width: Theme.cardBorder

        opacity: 0
        visible: opacity > 0
        Behavior on opacity { NumberAnimation { duration: 180; easing.type: Easing.OutCubic } }

        Text {
            id: toastLabel
            anchors.centerIn: parent
            text:            root._toastText
            color:           Theme.text
            font.family:     Theme.font
            font.pixelSize:  Theme.fsRow
        }

        Timer {
            id: toastTimer
            interval: 1600
            repeat:   false
            onTriggered: pinToast.opacity = 0
        }
    }

    Component.onCompleted: root._rebuild()

    // ── Mouse tracking ────────────────────────────────────────────
    MouseArea {
        id: dockMouseArea
        anchors.fill: parent
        hoverEnabled: true
        propagateComposedEvents: true
        acceptedButtons: Qt.NoButton

        // Distance along the row from where it starts. See `angle` above.
        function _along(mx, my) {
            return (mx - iconRow.origin.x) * root.dx + (my - iconRow.origin.y) * root.dy
        }

        onPositionChanged: mouse => {
            root.hoverX = _along(mouse.x, mouse.y)
            root._updateHoverCandidate()
        }
        onExited: {
            root.hoverX = -1
            root.hovered = false
            root._updateHoverCandidate()
        }
        onEntered: {
            root.hoverX = _along(mouseX, mouseY)
            root.hovered = true
            root._updateHoverCandidate()
        }
    }
}
