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

    // A network keeps its place while the panel is up, however the list
    // reorders under it.
    readonly property var angles: [50, 310, 128, 232, 14, 270, 90, 180]
    property var slots: ({})
    property var ids: []
    readonly property var bySsid: { const m = {}; for (const n of nets) m[n.ssid] = n; return m }
    // Networks no earlier scan showed appear as the ring passes over them.
    property var shown: ({})
    function radiusOf(n) { return 56 + (1 - Math.max(0, Math.min(100, n.signal)) / 100) * 78 }
    function keep() {
        const pick = [], s = {}, used = {}
        for (const n of nets) if (pick.length < most) pick.push(n.ssid)
        for (const id of pick) if (r.slots[id] !== undefined) { s[id] = r.slots[id]; used[s[id]] = true }
        let k = 0
        for (const id of pick) if (s[id] === undefined) { while (used[k]) k++; s[id] = k; used[k] = true }
        r.slots = s
        if (JSON.stringify(pick) !== JSON.stringify(r.ids)) r.ids = pick
    }
    onNetsChanged: keep()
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
            readonly property real a: (r.angles[r.slots[modelData] || 0] || 0) * Math.PI / 180
            property real dist: Math.min(r.rim, r.radiusOf(n))
            Behavior on dist { enabled: r.visible; NumberAnimation { duration: 300; easing.type: Easing.OutCubic } }
            readonly property real px: r.cx + dist * Math.sin(a)
            readonly property real py: r.cy - dist * Math.cos(a)
            // Beside the dot where the name fits; else above or below it, away
            // from the laptop, so it cannot cover its own connection.
            readonly property bool east: Math.sin(a) >= -0.01 && name.implicitWidth < r.width - px - 24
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
                width: name.width + 6; height: name.implicitHeight + 2
                x: nd.east ? nd.px + 11 : Math.max(4, Math.min(r.width - width - 4, nd.px - width / 2))
                y: nd.east ? nd.py - height / 2 : nd.py < r.cy ? Math.max(2, nd.py - height - 10) : nd.py + 10
                PkText {
                    id: name
                    x: 3; y: 1
                    width: Math.min(implicitWidth, nd.east ? 1000 : 124)
                    text: nd.modelData
                    font.pixelSize: Pk.fsSmall
                    font.weight: nd.n.active ? Font.Bold : Font.Normal
                    color: nd.n.active ? Pk.text : Theme.alpha(Pk.text, 0.5 + 0.4 * Math.min(1, nd.n.signal / 85))
                }
            }
            Item {
                x: Math.min(tag.x, nd.px - 14); y: Math.min(tag.y, nd.py - 14)
                width: Math.max(tag.x + tag.width, nd.px + 14) - x
                height: Math.max(tag.y + tag.height, nd.py + 14) - y
                HoverHandler { id: hov; cursorShape: Qt.PointingHandCursor }
                // An exclusive grab: names can overlap, and the default passive one
                // would tap both.
                TapHandler { gesturePolicy: TapHandler.ReleaseWithinBounds; onTapped: r.clicked(nd.modelData) }
            }
        }
    }

    Rectangle {
        x: r.cx - 19; y: r.cy - 19; width: 38; height: 38; radius: 19
        color: Pk.text
        PkText { anchors.centerIn: parent; text: Pk.g(0xf0322); color: Pk.bg; font.pixelSize: 19 }
    }
    PkText {
        anchors { left: parent.left; bottom: parent.bottom; margins: 10 }
        visible: r.nets.length > r.most
        text: "+" + (r.nets.length - r.most) + " in List"
        color: Pk.faint; font.pixelSize: Pk.fsTiny
    }
}
