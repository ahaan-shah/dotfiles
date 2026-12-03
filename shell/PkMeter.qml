import QtQuick
import QtQuick.Layouts

// A labelled bar: filled to the value, hatched beyond it. Battery health and
// the agents' limits (Ahaan: "copy the one for battery health"). The tick is
// where it should be by now.
ColumnLayout {
    id: m
    property string label: ""
    property string sub: ""
    property real value: 0               // 0..1
    property real pace: -1               // 0..1, -1 = no tick
    property bool hot: false
    readonly property color ink: hot ? Pk.danger : Pk.text
    Layout.fillWidth: true
    spacing: 5

    property real shown: Math.max(0, Math.min(1, value))
    Behavior on shown { NumberAnimation { duration: 300; easing.type: Easing.OutCubic } }
    onShownChanged: bar.repaint()
    onPaceChanged: bar.repaint()
    onInkChanged: bar.repaint()

    RowLayout {
        Layout.fillWidth: true
        PkText { text: m.label; Layout.fillWidth: true }
        PkText { text: Math.round(m.value * 100) + "%"; color: m.ink; font.weight: Font.Bold }
        PkText { visible: text !== ""; text: m.sub; color: Pk.dim; font.pixelSize: Pk.fsSmall }
    }
    // 14 tall for an 8 px bar: the tick stands 3 past it each way.
    PkCanvas {
        id: bar
        Layout.fillWidth: true
        Layout.preferredHeight: 14
        onDraw: (c, w, h) => {
            const e = m.shown > 0 ? Math.max(8, w * m.shown) : 0
            c.strokeStyle = Pk.faint; c.lineWidth = 1.6
            for (let x = e + (e > 0 ? 5 : 2); x < w - 2; x += 6) { c.beginPath(); c.moveTo(x, 10.5); c.lineTo(x + 3, 3.5); c.stroke() }
            if (e > 0) {
                c.lineCap = "round"; c.lineWidth = 8; c.strokeStyle = m.ink
                c.beginPath(); c.moveTo(4, 7); c.lineTo(Math.max(4.01, e - 4), 7); c.stroke()
            }
            if (m.pace >= 0) {
                const x = Math.max(1.5, Math.min(w - 1.5, w * m.pace))
                // A cut round the tick, unless the fill ends right there and the
                // cut would leave a crumb of it.
                if (Math.abs(x - e) > 10) { c.fillStyle = Pk.well; c.fillRect(x - 3.5, 0, 7, 14) }
                c.lineCap = "round"; c.lineWidth = 3; c.strokeStyle = Pk.accent
                c.beginPath(); c.moveTo(x, 1.5); c.lineTo(x, 12.5); c.stroke()
            }
        }
    }
}
