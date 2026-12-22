import QtQuick

// The Wi-Fi map: the laptop in the middle, nearer is stronger. The direction
// means nothing (a radio reports none); it only spreads the names out.
PkWell {
    id: r
    property var nets: []                // [{ ssid, signal, active, known }], strongest first
    property string selected: ""
    property bool scanning: false
    signal clicked(string ssid)

    readonly property int most: 8        // beyond this the list has them
    implicitHeight: 262
    readonly property real cx: width / 2
    readonly property real cy: 131
    readonly property real rim: 118

    readonly property var bySsid: { const m = {}; for (const n of nets) m[n.ssid] = n; return m }
    property var ids: []
    // Networks no earlier scan showed appear as the ring passes over them.
    property var shown: ({})
    function radiusOf(n) { return 56 + (1 - Math.max(0, Math.min(100, n.signal)) / 100) * 78 }

    // Where each network goes. Every name has an opaque patch under it, and each
    // used to be placed on its own: a long one, centred over its dot, wiped out
    // the connected network's dot and name (Ahaan, 2026-12-22). So they are laid
    // out together, the connected one first, and nothing may touch what is
    // already down: a dot, a name, the connection, the laptop, "+N in List".
    // One that fits nowhere is left to the list.
    property var spots: ({})             // ssid -> spotAt()
    readonly property var angles: [50, 310, 128, 232, 14, 270, 90, 180]
    FontMetrics { id: plain; font.family: Pk.font; font.pixelSize: Pk.fsSmall }
    FontMetrics { id: bold; font.family: Pk.font; font.pixelSize: Pk.fsSmall; font.weight: Font.Bold }

    // One network's dot at angle `a` with its name on `side`. x0..y1 bound the
    // two together, which is also what a click lands on.
    function spotAt(n, a, side) {
        const dist = Math.min(rim, radiusOf(n)), t = a * Math.PI / 180
        const px = cx + dist * Math.sin(t), py = cy - dist * Math.cos(t)
        const beside = side === "E" || side === "W"
        const w = Math.min(Math.ceil((n.active ? bold : plain).advanceWidth(n.ssid)) + 6,
                           n.active || beside ? width - 8 : 130)
        const h = Math.ceil(plain.height) + 2
        const x = side === "E" ? px + 11 : side === "W" ? px - 11 - w : Math.max(4, Math.min(width - w - 4, px - w / 2))
        const y = beside ? py - h / 2 : side === "N" ? py - h - 10 : py + 10
        const d = n.active ? 11 : 9      // half the dot at its largest, clicked
        return { a: a, side: side, dist: dist, dx: x - px, dy: y - py, w: w, h: h, x: x, y: y,
                 x0: Math.min(x, px - d), y0: Math.min(y, py - d), x1: Math.max(x + w, px + d), y1: Math.max(y + h, py + d) }
    }
    function fits(s, n, down, link, gap) {
        if (s.x < 4 || s.x + s.w > width - 4 || s.y < 2 || s.y + s.h > implicitHeight - 2) return false
        const lx = Math.max(s.x0, Math.min(s.x1, cx)) - cx, ly = Math.max(s.y0, Math.min(s.y1, cy)) - cy
        if (lx * lx + ly * ly < (19 + gap) * (19 + gap)) return false
        if (s.x0 < 10 + more.implicitWidth + gap && s.y1 > implicitHeight - 10 - more.implicitHeight - gap) return false
        for (const o of down) if (s.x0 < o.x1 + gap && s.x1 > o.x0 - gap && s.y0 < o.y1 + gap && s.y1 > o.y0 - gap) return false
        // The connection, walked in steps too short to cut a corner. Its own
        // network's dot sits on it, so there only the name counts.
        const l = n.active ? s : link
        if (!l) return true
        const t = l.a * Math.PI / 180, ux = Math.sin(t), uy = -Math.cos(t), m = gap + 1
        const x0 = n.active ? s.x : s.x0, y0 = n.active ? s.y : s.y0, x1 = n.active ? s.x + s.w : s.x1, y1 = n.active ? s.y + s.h : s.y1
        for (let q = 0; q <= l.dist; q += 3) {
            const x = cx + ux * q, y = cy + uy * q
            if (x > x0 - m && x < x1 + m && y > y0 - m && y < y1 + m) return false
        }
        return true
    }
    function place(n, down, link, taken) {
        // It keeps its place while the panel is up, however the list reorders,
        // until something touches it. A new place needs more room than an old
        // one, or a signal wavering by a point would move names back and forth.
        const old = spots[n.ssid]
        if (old) { const s = spotAt(n, old.a, old.side); if (fits(s, n, down, link, 1)) return s }
        // Beside the dot, or above or below it on the side away from the laptop.
        const sides = (a) => {
            const out = Math.cos(a * Math.PI / 180) > 0 ? "NS" : "SN"
            return Math.sin(a * Math.PI / 180) >= -0.01 ? "E" + out + "W" : out[0] + "W" + out[1] + "E"
        }
        for (const a of angles) if (!taken[a]) for (const side of sides(a).slice(0, 2)) {
            const s = spotAt(n, a, side)
            if (fits(s, n, down, link, 5)) return s
        }
        const from = old ? old.a : 50
        for (let k = 0; k < 36; k++) {
            const a = (from + (k % 2 ? 1 : -1) * Math.ceil(k / 2) * 10 + 360) % 360
            for (const side of sides(a)) {
                const s = spotAt(n, a, side)
                if (fits(s, n, down, link, 3)) return s
            }
        }
        return null
    }
    function keep() {
        if (width <= 0) return
        const pick = nets.slice(0, most), taken = {}, out = {}, down = []
        for (const n of pick) if (spots[n.ssid]) taken[spots[n.ssid].a] = true
        const rank = (n) => n.active ? 0 : spots[n.ssid] ? 1 : 2
        let link = null
        for (const k of [0, 1, 2]) for (const n of pick) {
            if (rank(n) !== k) continue
            const s = place(n, down, link, taken)
            if (!s) continue
            out[n.ssid] = s; down.push(s); taken[s.a] = true
            if (n.active) link = s
        }
        // In the order they came, not by strength: a new order rebuilds every
        // dot, and one that should glide to its new place would jump.
        const now = ids.filter(id => out[id]).concat(pick.map(n => n.ssid).filter(id => out[id] && !ids.includes(id)))
        spots = out
        if (JSON.stringify(now) !== JSON.stringify(ids)) ids = now
    }
    onNetsChanged: keep()
    onWidthChanged: keep()
    Component.onCompleted: keep()
    function forget() { shown = ({}) }   // the panel closed

    // One ring out at a time, the next only once it is gone.
    property real wave: 0
    SequentialAnimation {
        running: r.scanning && r.visible
        loops: Animation.Infinite
        onStopped: r.wave = 0
        NumberAnimation { target: r; property: "wave"; from: 0; to: 1; duration: 1700; easing.type: Easing.OutSine }
        PauseAnimation { duration: 250 }
    }
    onWaveChanged: {
        if (!scanning || wave <= 0) return
        const at = 20 + wave * (rim - 20)
        let add = null
        for (const id of ids) {
            const n = bySsid[id]
            if (n && !shown[id] && radiusOf(n) <= at) { add = add || Object.assign({}, shown); add[id] = true }
        }
        if (add) shown = add
    }

    Repeater {
        model: [[46, 0.40], [82, 0.28], [118, 0.18]]
        delegate: Rectangle {
            required property var modelData
            x: r.cx - modelData[0]; y: r.cy - modelData[0]
            width: modelData[0] * 2; height: width; radius: modelData[0]
            color: "transparent"
            border.width: 2.5
            border.color: Theme.alpha(Pk.text, modelData[1])
        }
    }
    Rectangle {
        readonly property real q: 20 + r.wave * (r.rim - 20)
        visible: r.wave > 0
        x: r.cx - q; y: r.cy - q; width: q * 2; height: q * 2; radius: q
        color: "transparent"
        border.width: 1.5
        border.color: Pk.text
        opacity: Math.min(1, (1 - r.wave) * 2.2) * Math.min(1, r.wave * 6)
    }

    Repeater {
        model: r.ids
        delegate: Item {
            id: nd
            required property string modelData
            readonly property var n: r.bySsid[modelData] || ({ ssid: modelData, signal: 0, active: false, known: false })
            readonly property var spot: r.spots[modelData] || ({ a: 0, dist: 56, dx: 11, dy: -8, w: 0, h: 16 })
            property real deg: spot.a
            property real dist: spot.dist
            property real dx: spot.dx
            property real dy: spot.dy
            Behavior on deg { enabled: r.visible; RotationAnimation { direction: RotationAnimation.Shortest; duration: 300; easing.type: Easing.OutCubic } }
            Behavior on dist { enabled: r.visible; NumberAnimation { duration: 300; easing.type: Easing.OutCubic } }
            Behavior on dx { enabled: r.visible; NumberAnimation { duration: 300; easing.type: Easing.OutCubic } }
            Behavior on dy { enabled: r.visible; NumberAnimation { duration: 300; easing.type: Easing.OutCubic } }
            readonly property real a: deg * Math.PI / 180
            // On top while two pass each other on the way to a new place.
            z: n.active ? 1 : 0
            readonly property real px: r.cx + dist * Math.sin(a)
            readonly property real py: r.cy - dist * Math.cos(a)
            readonly property bool sel: r.selected === modelData
            // Nothing sweeping, nothing to wait for (found while the list was up).
            readonly property bool seen: n.active || n.known || sel || !r.scanning || !!r.shown[modelData]
            opacity: seen ? 1 : 0
            visible: opacity > 0
            Behavior on opacity { NumberAnimation { duration: 200 } }

            // The connection, laptop to dot. It runs under both ends.
            Rectangle {
                opacity: nd.n.active ? 1 : 0
                visible: opacity > 0
                Behavior on opacity { NumberAnimation { duration: Pk.motionSize } }
                x: r.cx; y: r.cy - 1; width: nd.dist; height: 2
                transformOrigin: Item.Left
                rotation: nd.a * 180 / Math.PI - 90
                color: Pk.accent
                antialiasing: true
            }
            Rectangle {
                id: dot
                // 8 to 14 px by strength; clicked, it grows a little. No ring.
                readonly property real d: nd.n.active ? 14 : 7 + 4 * Math.max(0, Math.min(1, nd.n.signal / 100))
                x: nd.px - d / 2; y: nd.py - d / 2; width: d; height: d; radius: d / 2
                color: nd.n.active ? Pk.accent : Theme.alpha(Pk.text, 0.4 + 0.6 * Math.min(1, nd.n.signal / 85))
                Behavior on color { ColorAnimation { duration: Pk.motionSize } }
                scale: nd.sel ? 1.5 : hov.hovered ? 1.2 : 1
                Behavior on scale { NumberAnimation { duration: 160; easing.type: Easing.OutBack } }
            }
            // Its own patch of the well under the name, so no ring runs through it.
            Rectangle {
                id: tag
                color: Pk.well
                radius: 4
                width: nd.spot.w; height: nd.spot.h
                x: nd.px + nd.dx; y: nd.py + nd.dy
                PkText {
                    id: name
                    x: 3; anchors.verticalCenter: parent.verticalCenter
                    width: parent.width - 6
                    text: nd.modelData
                    font.pixelSize: Pk.fsSmall
                    font.weight: nd.n.active ? Font.Bold : Font.Normal
                    color: nd.n.active ? Pk.text : Theme.alpha(Pk.text, 0.5 + 0.4 * Math.min(1, nd.n.signal / 85))
                }
            }
            Item {
                x: Math.min(tag.x, nd.px - 9); y: Math.min(tag.y, nd.py - 9)
                width: Math.max(tag.x + tag.width, nd.px + 9) - x
                height: Math.max(tag.y + tag.height, nd.py + 9) - y
                HoverHandler { id: hov; cursorShape: Qt.PointingHandCursor }
                // An exclusive grab: two can cross on the way to a new place, and
                // the default passive one would tap both.
                TapHandler { gesturePolicy: TapHandler.ReleaseWithinBounds; onTapped: r.clicked(nd.modelData) }
            }
        }
    }

    Rectangle {
        z: 2                             // over the connection, which is raised with its dot
        x: r.cx - 19; y: r.cy - 19; width: 38; height: 38; radius: 19
        color: Pk.text
        PkText { anchors.centerIn: parent; text: Pk.g(0xf0322); color: Pk.bg; font.pixelSize: 19 }
    }
    PkText {
        anchors { left: parent.left; bottom: parent.bottom; margins: 10 }
        id: more
        visible: r.nets.length > r.ids.length
        text: "+" + (r.nets.length - r.ids.length) + " in List"
        color: Pk.faint; font.pixelSize: Pk.fsTiny
    }
}
