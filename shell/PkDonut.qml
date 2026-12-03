import QtQuick

// Shares of a whole, biggest first, with the biggest one's percent inside.
Item {
    id: d
    property var values: []
    property var colors: []
    implicitWidth: 104; implicitHeight: 104
    readonly property real total: values.reduce((a, b) => a + b, 0)
    onValuesChanged: c.repaint()
    onColorsChanged: c.repaint()
    PkCanvas {
        id: c
        anchors.fill: parent
        onDraw: (x, w0, h0) => {
            const X = w0 / 2, r = 40
            x.lineWidth = 13
            if (!(d.total > 0)) return
            // A sliver under 3° would not be drawn at all: 3° is its floor,
            // taken from the biggest. The numbers beside it stay exact.
            const deg = d.values.map(v => Math.max(v > 0 ? 3 : 0, v / d.total * 360))
            deg[0] -= deg.reduce((a, b) => a + b, 0) - 360
            let a = -90
            for (let i = 0; i < deg.length; i++) {
                const cut = deg.length > 1 && deg[i] > 6 ? 1.5 : 0.4
                x.strokeStyle = d.colors[i % d.colors.length]
                x.beginPath()
                x.arc(X, X, r, (a + cut) * Math.PI / 180, (a + deg[i] - cut) * Math.PI / 180); x.stroke()
                a += deg[i]
            }
        }
    }
    PkText {
        anchors.centerIn: parent
        text: d.total > 0 ? Math.round(d.values[0] / d.total * 100) + "%" : ""
        font.pixelSize: 17; font.weight: Font.Bold
    }
}
