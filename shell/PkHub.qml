import QtQuick
import QtQuick.Layouts

// This laptop and the devices around it: the Tailscale and Bluetooth map.
// Two columns, one row per pair, so it grows down rather than crowding.
PkWell {
    id: hub
    property var nodes: []      // [{ id, glyph, name, sub, on, ring (-1..1), low, dot }]
    property string selected: ""
    property string centerName: "this laptop"
    property string centerId: ""        // "" = the laptop is not clickable
    signal clicked(string id)

    // Delegates are keyed by id, so a ping or a battery reading changes a node
    // in place instead of rebuilding it (the Tailscale rows' lesson).
    property var ids: []
    readonly property var byId: { const m = {}; for (const n of nodes) m[n.id] = n; return m }
    function keep() {
        const k = nodes.map(n => n.id)
        if (JSON.stringify(k) !== JSON.stringify(ids)) ids = k
        lines.repaint()
    }
    onNodesChanged: keep()
    Component.onCompleted: keep()
    // A selection fades in as the last one fades out: each node is drawn both
    // ways, in proportion.
    property string lit: ""
    property string was: ""
    property real sw: 1
    onSelectedChanged: { was = lit; lit = selected; swap.restart() }
    onSwChanged: lines.repaint()
    NumberAnimation { id: swap; target: hub; property: "sw"; from: 0; to: 1; duration: Pk.motionSize; easing.type: Easing.OutCubic }

    readonly property int rows: Math.max(1, Math.ceil(ids.length / 2))
    readonly property real rowH: 98
    implicitHeight: Math.max(150, rows * rowH + 10)
    readonly property real cx: width / 2
    readonly property real cy: height / 2 - 6
    function nx(i) { return i % 2 === 0 ? 56 : width - 56 }
    function ny(i) {
        if (ids.length <= 2) return height / 2 - 14
        return 34 + Math.floor(i / 2) * rowH
    }

    PkCanvas {
        id: lines
        anchors.fill: parent
        onDraw: (c, w, h) => {
            c.lineCap = "round"
            for (let i = 0; i < hub.ids.length; i++) {
                const n = hub.byId[hub.ids[i]]
                if (!n) continue
                const x = hub.nx(i), y = hub.ny(i), s = x < hub.cx ? -1 : 1, f = n.id === hub.lit ? hub.sw : n.id === hub.was ? 1 - hub.sw : 0
                for (const sel of [false, true]) {
                    c.globalAlpha = sel ? f : 1 - f
                    if (c.globalAlpha <= 0) continue
                    // Dots are short strokes with round caps. Canvas has no dash
                    // on a bezier worth trusting, so they are walked by hand.
                    const P = [[hub.cx, hub.cy], [hub.cx + s * 62, hub.cy], [x - s * 66, y], [x, y]]
                    c.strokeStyle = c.fillStyle = sel ? Pk.accent : n.on ? Theme.alpha(Pk.text, 0.62) : Pk.faint
                    if (n.on || sel) {
                        c.lineWidth = 2
                        c.beginPath(); c.moveTo(P[0][0], P[0][1])
                        c.bezierCurveTo(P[1][0], P[1][1], P[2][0], P[2][1], P[3][0], P[3][1]); c.stroke()
                    } else for (let t = 0.04; t < 1; t += 0.045) {
                        const u = 1 - t, q = k => u*u*u*P[0][k] + 3*u*u*t*P[1][k] + 3*u*t*t*P[2][k] + t*t*t*P[3][k]
                        c.beginPath(); c.arc(q(0), q(1), 0.9, 0, 2 * Math.PI); c.fill()
                    }
                    // A ring sits ON the icon's edge, no gap (Ahaan, on the mock).
                    if (n.ring >= 0) {
                        c.lineWidth = 3
                        c.strokeStyle = Pk.trace
                        c.beginPath(); c.arc(x, y, 20, 0, 2 * Math.PI); c.stroke()
                        c.strokeStyle = n.low ? Pk.danger : sel ? Pk.accent : Pk.text
                        c.beginPath(); c.arc(x, y, 20, -Math.PI / 2, -Math.PI / 2 + 2 * Math.PI * Math.max(0.02, n.ring)); c.stroke()
                    } else if (sel) {
                        c.lineWidth = 3
                        c.beginPath(); c.arc(x, y, 20, 0, 2 * Math.PI); c.stroke()
                    }
                }
                c.globalAlpha = 1
            }
        }
    }

    Rectangle {
        x: hub.cx - 27; y: hub.cy - 27; width: 54; height: 54; radius: 27
        color: Pk.text
        PkText { anchors.centerIn: parent; text: Pk.g(0xf0322); color: Pk.bg; font.pixelSize: 25 }
        HoverHandler { enabled: hub.centerId !== ""; cursorShape: Qt.PointingHandCursor }
        TapHandler { enabled: hub.centerId !== ""; onTapped: hub.clicked(hub.centerId) }
    }
    PkText {
        x: hub.cx - width / 2; y: hub.cy + 33
        width: Math.min(implicitWidth, 112)
        text: hub.centerName
        font.weight: Font.Bold; font.pixelSize: Pk.fsSmall
        horizontalAlignment: Text.AlignHCenter
    }

    Repeater {
        model: hub.ids
        delegate: Item {
            id: nd
            required property string modelData
            required property int index
            readonly property var n: hub.byId[modelData] || ({ name: "", sub: "", glyph: "", on: false, ring: -1 })
            x: hub.nx(index) - 50; y: hub.ny(index) - 24
            width: 100; height: 78
            Rectangle {
                x: 31; y: 5; width: 38; height: 38; radius: 19
                color: nd.n.on ? Pk.selected : Pk.raised
                Behavior on color { ColorAnimation { duration: Pk.motionSize } }
                scale: ndHover.hovered ? 1.05 : 1
                Behavior on scale { NumberAnimation { duration: 120 } }
                PkText {
                    anchors.centerIn: parent
                    visible: !nd.n.busy
                    text: nd.n.glyph; font.pixelSize: 18
                    color: nd.n.on ? Pk.text : Pk.faint
                }
                PkSpinner { anchors.centerIn: parent; visible: !!nd.n.busy }
            }
            Rectangle {                          // reachable
                visible: !!nd.n.dot
                x: 57; y: 2; width: 14; height: 14; radius: 7; color: Pk.well
                Rectangle { anchors.centerIn: parent; width: 8; height: 8; radius: 4; color: Pk.accent }
            }
            PkText {
                y: 49; width: parent.width; horizontalAlignment: Text.AlignHCenter
                text: nd.n.name; font.pixelSize: Pk.fsSmall
                font.weight: nd.n.on ? Font.Medium : Font.Normal
                color: nd.n.on ? Pk.text : Pk.dim
            }
            PkText {
                y: 64; width: parent.width; horizontalAlignment: Text.AlignHCenter
                text: nd.n.sub; font.pixelSize: Pk.fsTiny
                color: nd.n.low ? Pk.danger : nd.n.on ? Pk.dim : Pk.faint
            }
            HoverHandler { id: ndHover; cursorShape: Qt.PointingHandCursor }
            TapHandler { onTapped: hub.clicked(nd.modelData) }
        }
    }
}
