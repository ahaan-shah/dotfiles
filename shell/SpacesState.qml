pragma Singleton

// SpacesState.qml — spaces: one desktop per thing you are doing.
//
// Ahaan, 2026-12-22, after t4t5/omarchy-spaces: "build that but for my shell".
// A space has an emoji, a name and some apps. In it the bar shows its emoji and
// the names of the apps open there, and nothing of anywhere else: "its like im
// focused in". Spaces.qml draws the drawer and Settings › Setup › Spaces edits
// them.
//
// ── A space IS a workspace of Home's, looked at on its own ────────────────
// The space in slot N is workspace N: Work is 1, Study 2, Fun 3. Home is all
// of them, with the numbers, plus any other workspace in use (Ahaan: "home is
// a place for all of them and for me to bounce around"). Going into a space
// goes to its workspace and turns `focused` on, which hides the rest; leaving
// turns it off and moves nothing, so Home opens on what you were looking at.
//
// So there are two facts: the focused workspace, which is Hyprland's, and
// `focused`, which is kept here and copied to $XDG_RUNTIME_DIR/hyprahaan-space
// ("1" or "0") for hyprland.lua's binds, and so SUPER+K comes back to the same
// place. Going by any other road to a workspace that is no space's (a
// notification, say) turns it off.
//
// Third shape in a day. A hundred ids per space was more to keep track of, not
// less; one hidden workspace per space, 100+N, kept its apps off Home, and
// Home is where he wants to see them all.
//
// omarchy-spaces uses NAMED workspaces ("s1:1"). Hyprland gives those negative
// ids, which this shell already reads as "special, skip it": the dock's
// overlap check, the bar's row, SUPER+Tab and window-zoom.sh all test id > 0.
//
// Stored in $XDG_STATE_HOME/hyprahaan/spaces.json through FileView, the way
// TodoState does it and for its reasons.

import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Hyprland

Singleton {
    id: root

    readonly property bool enabled: UiConfig.spacesEnabled === "on"

    // [{ id, slot, name, emoji, autoOpen, apps: [{ name, path, icon, exec,
    //    terminal, flatpakId }] }], in the order the drawer lists them.
    property var spaces: []

    // ── where we are ──────────────────────────────────────────────────────
    readonly property int wsId: Hyprland.focusedWorkspace ? Hyprland.focusedWorkspace.id : 1
    property bool focused: false
    // Where a go() is headed, until Hyprland says it is there. Without it the
    // bar showed the space of the workspace being left for a frame or two.
    property int _want: 0
    readonly property var current: root.enabled && root.focused ? root.bySlot(root._want || root.wsId) : null
    readonly property int slot: root.current ? root.current.slot : 0

    function bySlot(n) { return root.spaces.find(s => s.slot === n) || null }
    function byId(id) { return root.spaces.find(s => s.id === id) || null }

    onWsIdChanged: { root._picked = ""; root._landed() }
    function _landed() {
        root._want = 0
        // Not known yet, just after a start: wsId's 1 is a stand-in.
        if (!Hyprland.focusedWorkspace) return
        if (root.focused && root._loaded && !root.bySlot(root.wsId)) root.focused = false
    }
    property var _wantTimer: Timer { id: wantTimer; interval: 1000; onTriggered: if (root._want) root._landed() }

    // The copy for hyprland.lua. Written from what the bar shows, not from
    // `focused`, so the keys can never be a space's while the bar is Home's.
    // The late one is for a file left at "1" with spaces since turned off.
    property bool _loaded: false
    readonly property bool _in: root.current !== null
    on_InChanged: root._flag()
    function _flag() { flag.setText(root._in ? "1" : "0") }
    property var _flagFile: FileView {
        id: flag
        path: (Quickshell.env("XDG_RUNTIME_DIR") || "/tmp") + "/hyprahaan-space"
        blockLoading: true
        printErrors: false
        atomicWrites: true
    }
    property var _flagLate: Timer { interval: 3000; running: true; onTriggered: root._flag() }
    Component.onCompleted: root.focused = String(flag.text() || "").trim() === "1"

    // ── the drawer ────────────────────────────────────────────────────────
    property bool open: false
    property real amount: open ? 1 : 0
    Behavior on amount { NumberAnimation { duration: 300; easing.type: Easing.OutCubic } }
    property bool cut: false
    readonly property bool live: root.open || (root.amount > 0.01 && !root.cut)
    // Chosen on opening, not bound: a mapped window must not change screens
    // because the pointer crossed to the other one.
    property var screen: Quickshell.screens[0]
    function show() {
        if (!root.enabled) return
        const m = Hyprland.focusedMonitor
        root.screen = Quickshell.screens.find(s => m && s.name === m.name) || Quickshell.screens[0]
        root.cut = false
        root.open = true
    }
    function close() { root.open = false }
    // Gone this frame, without the slide. For the menu (Finder.openMode): when
    // this layer unmaps, Hyprland can hand the keyboard to the window behind,
    // and a menu that loses the keyboard closes itself (Launcher.qml). Sliding
    // out over 300 ms put that after the menu had opened, and 7 opens in 10
    // shut again at once. Unmapped first, there is nothing left to take it.
    function drop() { root.cut = true; root.open = false }

    // ── windows ───────────────────────────────────────────────────────────
    function windowsIn(n) { return WindowTracker.windowList.filter(w => w.workspaceId === n) }

    // The apps open in the space in front, for the bar: [{ address, name }] in
    // the bar's own order, left to right along the strip. Through a string,
    // like the bar's `tasks`: WindowTracker hands out a new array every 350 ms
    // and a Repeater given one rebuilds every delegate, which eats a click
    // that lands mid-rebuild.
    readonly property string _sig: {
        void DesktopEntryCache.revision
        return !root.current ? "" : JSON.stringify(WindowTracker.openOrder(root.windowsIn(root.slot))
            .map(w => ({ address: w.address.toLowerCase(), name: root._nameOf(w) })))
    }
    readonly property var tabs: root._sig === "" ? [] : JSON.parse(root._sig)
    // An app that runs in a terminal is a kitty window under its own title
    // (launch, below), so it goes by that rather than "kitty".
    function _nameOf(w) {
        if (w.class === "kitty") {
            const tui = root.current.apps.find(a => a.terminal && root._command(a) === w.initialTitle)
            if (tui) return tui.name
        }
        const e = DesktopEntryCache.entryForClass(w.class)
        return (e && e.name) || w.class.replace(/^.*\./, "")
    }

    // ── only its own apps are heard in a space ────────────────────────────
    // Ahaan, 2026-12-23: "only the space apps can send notifs, all others are
    // on dnd". Do Not Disturb's meaning, so no drop and no sound, and it waits
    // in the notification center. The space's apps are the ones saved in it and
    // the ones open there. Asked by the daemon (Bar.qml) for each arrival.
    //
    // A sender that is no installed app is the desktop talking (notify-send:
    // low battery, a screenshot saved) and is let through. So is any script
    // that uses plain notify-send: nothing in it says who ran it.
    function hushes(n) {
        if (!root.current) return false
        const from = root._sendersOf(n)
        if (!from.length) return false
        const ours = root.current.apps.map(a => a.name)
        root.windowsIn(root.slot).forEach(w => {
            const e = DesktopEntryCache.entryForClass(w.class)
            if (e) ours.push(e.name)
        })
        return !from.some(name => ours.indexOf(name) >= 0)
    }
    // The names of the apps a notification can be from; none if it is no app's.
    // Every web app's come from the browser, under the browser's name, whether
    // it has a window of its own or is a tab. Only the site says which, and
    // Chromium and Brave put that on the body's first line, then a blank one
    // (measured on a private bus, 2026-12-23: "localhost:8931\n\nthe body").
    // So a site that has a web app installed is that app, and any other site
    // is the browser. Two web apps on one site cannot be told apart.
    function _sendersOf(n) {
        const e = DesktopEntryCache.entryNamed(n.desktopEntry) || DesktopEntryCache.entryNamed(n.appName)
        if (!e) return []
        if (/chrom|brave|edge|vivaldi/i.test(n.desktopEntry || n.appName)) {
            const site = /^(?:https?:\/\/)?([a-z0-9.-]+)(?::\d+)?\n\n/i.exec(n.body || "")
            const web = site ? DesktopEntryCache.webAppsAt(site[1]) : []
            if (web.length) return web.map(w => w.name)
        }
        return [e.name]
    }

    // SUPER+1..0, Tab and the wheel inside a space, sent by hyprland.lua over
    // finder.sock ("space:3", "space:next"). Here and not in Lua because the
    // order is the bar's, and the bar's is not one Hyprland knows.
    // "toggle" is the drawer and "home" leaves the space; those two work from
    // anywhere.
    signal toggleAsked()
    function key(what) {
        if (what === "toggle") { if (root.enabled) root.toggleAsked(); return }
        if (what === "home") { root.close(); root.go(0); return }
        const t = root.tabs
        if (!t.length) return
        const at = t.findIndex(x => x.address === root.activeTab)
        const i = what === "next" ? (at + 1) % t.length
                : what === "prev" ? (at <= 0 ? t.length : at) - 1
                : Number(what) - 1
        if (t[i]) root.goTab(t[i].address)
    }
    // Shown as focused from the click, not from the next activewindow poll,
    // which also makes a fast SUPER+Tab Tab go two along rather than one.
    property string _picked: ""
    readonly property string activeTab: root._picked !== "" ? root._picked : (WindowTracker.activeAddress || "").toLowerCase()
    property var _activeConn: Connections {
        target: WindowTracker
        function onActiveAddressChanged() { root._picked = "" }
    }
    function goTab(address) { root._picked = address; root.goWindow(root.slot, address) }

    // ── going places ──────────────────────────────────────────────────────
    // hyprctl with an argument vector and no shell, so a path with a quote in
    // it is only ever a string. Detached: execDetached holds no pipe.
    function _dispatch(lua) { Quickshell.execDetached(["hyprctl", "dispatch", lua]) }
    // The dock's three steps, for its reason: focusing alone leaves a floating
    // window under the others.
    function goWindow(id, address) {
        Quickshell.execDetached(["hyprctl", "--batch",
            "dispatch hl.dsp.focus({ workspace = " + id + " }) ; "
            + "dispatch hl.dsp.focus({ window = 'address:" + address + "' }) ; "
            + "dispatch hl.dsp.window.bring_to_top()"])
    }

    // ── a space's apps come to it ─────────────────────────────────────────
    // Ahaan, 2026-12-22: "say i have herdr open in home and i also have it
    // saved in the space work. If i go into that space, it should bring herdr
    // into that space for me from home." So going in, each saved app that is
    // not open there already is fetched, from a workspace that is no space's:
    // another space has its own reasons for having it. One window, the last
    // one used, so a space with kitty in it does not take every terminal.
    //
    // What is not there either is started, but only on the way into an
    // empty space: an app you closed in there stays closed.
    property var _openedAt: ({})
    function go(n) {
        if (!root.enabled) return
        const sp = root.bySlot(n)
        if (n !== 0 && !sp) return
        if (!sp) { root.focused = false; return }
        if (n !== root.wsId) { root._want = n; wantTimer.restart() }
        root.focused = true
        const there = root.windowsIn(n)
        const home = WindowTracker.windowsMru.filter(w => w.workspaceId > 0 && !root.bySlot(w.workspaceId))
        const fetch = [], missing = []
        sp.apps.forEach(a => {
            if (there.some(w => root._isApp(w, a, sp.apps))) return
            const w = home.find(w => fetch.indexOf(w) < 0 && root._isApp(w, a, sp.apps))
            if (w) fetch.push(w); else missing.push(a)
        })
        // One chunk, moved before the workspace is shown, so they are there
        // when it is rather than arriving after. fade_to_workspace is
        // hyprland.lua's: a fade, where any other workspace switch slides.
        Quickshell.execDetached(["hyprctl", "eval",
            fetch.map(w => "hl.dispatch(hl.dsp.window.move({ workspace = " + n
                           + ", follow = false, window = 'address:" + w.address + "' })) ").join("")
            + "fade_to_workspace(" + n + ")"])
        if (!sp.autoOpen || there.length > 0) return
        // Leaving and coming back while the apps are still starting must not
        // start them twice.
        if (Date.now() - (root._openedAt[n] || 0) < 15000) return
        root._openedAt[n] = Date.now()
        missing.forEach(a => root.launch(a, n))
    }
    // Is this window that saved app? A terminal app is a kitty window under
    // the app's own title (launch, below), so it is known by that, and kitty
    // itself is any kitty window that is not one of the space's of those.
    function _isApp(w, app, apps) {
        if (w.class === "kitty") {
            const tui = apps.find(a => a.terminal && root._command(a) === w.initialTitle)
            if (app.terminal || tui) return tui !== undefined && tui.path === app.path
        } else if (app.terminal) return false
        const e = DesktopEntryCache.entryForClass(w.class)
        return e !== null && e.name === app.name
    }
    // n: a place in the drawer's list, 0 being Home.
    function goIndex(i) { if (i === 0) root.go(0); else if (root.spaces[i - 1]) root.go(root.spaces[i - 1].slot) }
    function step(dir) {
        const len = root.spaces.length + 1
        const at = root.current ? root.spaces.indexOf(root.current) + 1 : 0
        root.goIndex((at + dir + len) % len)
    }

    // The three shapes AppIndex.launch() knows, as one command line. Hyprland
    // runs it, with the workspace on it, so a slow app still opens in its
    // space after you have moved on. An app that is already running answers
    // from its old process and opens wherever you are.
    function launch(app, ws) {
        const cmd = app.flatpakId ? "flatpak run " + Sys.quote(app.flatpakId)
            : app.terminal ? "kitty --title " + Sys.quote(root._command(app))
                             + " -e zsh -i -c " + Sys.quote(root._command(app))
            : "gio launch " + Sys.quote(app.path)
        root._dispatch("hl.dsp.exec_cmd([==[" + cmd + "]==], { workspace = '" + ws + " silent' })")
    }
    function _command(app) { return app.exec.split(/\s+/)[0] }

    // ── editing ───────────────────────────────────────────────────────────
    readonly property var _starters: ["💼", "🎨", "📚", "🎮", "🎧", "🧪", "🌱", "🚀"]
    function add() {
        let n = 1
        while (root.bySlot(n)) n++
        const sp = { id: Date.now().toString(36), slot: n, name: "Space " + n,
                     emoji: root._starters[(n - 1) % root._starters.length], autoOpen: true, apps: [] }
        root._clear(n)
        root._apply(root.spaces.concat([sp]))
        root._save()
        return sp
    }
    function update(id, fields) {
        root._apply(root.spaces.map(s => s.id === id ? Object.assign({}, s, fields) : s))
        root._save()
    }
    function toggleApp(id, app) {
        const sp = root.byId(id)
        if (!sp) return
        const has = sp.apps.some(a => a.path === app.path)
        root.update(id, { apps: has ? sp.apps.filter(a => a.path !== app.path) : sp.apps.concat([app]) })
    }
    // Its windows stay where they are, on what is now a plain workspace.
    function remove(id) {
        root._apply(root.spaces.filter(s => s.id !== id))
        root._save()
        root._landed()
    }
    // Workspace n is about to be a new space's. What is open there is not part
    // of it, so it moves, together, to the first workspace that is empty and
    // nobody's, and you go with it if you were looking at it. Past 10 no key
    // reaches: left alone. Not done when spaces are turned on: off and on
    // again emptied every space.
    function _clear(n) {
        const wins = root.windowsIn(n)
        if (!wins.length) return
        let to = 1
        while (to === n || root.bySlot(to) || root.windowsIn(to).length) to++
        if (to > 10) return
        Quickshell.execDetached(["hyprctl", "--batch",
            wins.map(w => "dispatch hl.dsp.window.move({ workspace = " + to
                          + ", follow = false, window = 'address:" + w.address + "' })")
                .concat(root.wsId === n ? ["dispatch hl.dsp.focus({ workspace = " + to + " })"] : []).join(" ; ")])
    }
    onEnabledChanged: if (!root.enabled) { root.close(); root.focused = false }

    // ── the store ─────────────────────────────────────────────────────────
    function _apply(list) {
        const out = [], seen = {}
        list.forEach(s => {
            const n = s && typeof s === "object" ? Math.floor(Number(s.slot)) : 0
            // Two spaces in one slot would be one set of windows under two names.
            if (!(n >= 1) || seen[n]) return
            seen[n] = true
            out.push({ id: String(s.id || "s" + n), slot: n,
                       name: String(s.name || "").trim() || "Space " + n,
                       emoji: String(s.emoji || "") || root._starters[0],
                       autoOpen: s.autoOpen !== false,
                       apps: (Array.isArray(s.apps) ? s.apps : []).filter(a => a && a.path).map(a => ({
                           name: String(a.name || ""), path: String(a.path), icon: String(a.icon || ""),
                           exec: String(a.exec || ""), terminal: a.terminal === true,
                           flatpakId: String(a.flatpakId || "") })) })
        })
        // By slot, so the drawer's order is Home's 1 2 3.
        root.spaces = out.sort((a, b) => a.slot - b.slot)
    }

    readonly property string path:
        (Quickshell.env("XDG_STATE_HOME") || Quickshell.env("HOME") + "/.local/state")
        + "/hyprahaan/spaces.json"
    property bool _retried: false
    function _save() { store.setText(JSON.stringify(root.spaces, null, 1)) }
    property var _store: FileView {
        id: store
        path: root.path
        watchChanges: true
        printErrors: false
        atomicWrites: true
        onFileChanged: reload()
        onLoadFailed: root._apply([])
        onLoaded: {
            try {
                const p = JSON.parse(store.text() || "[]")
                root._apply(Array.isArray(p) ? p : [])
                root._loaded = true
                root._landed()
            } catch (e) {
                console.warn("spaces: ignoring unparseable store", e)
            }
        }
        onSaved: root._retried = false
        onSaveFailed: {
            if (root._retried) { console.warn("spaces: could not write", root.path); return }
            root._retried = true
            mkdir.running = true
        }
    }
    property var _mkdir: Process {
        id: mkdir
        command: ["sh", "-c", 'mkdir -p "$(dirname "$1")"', "spaces-mkdir", root.path]
        onExited: root._save()
    }
}
