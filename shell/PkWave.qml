import QtQuick

// A volume capsule: the waveform is the slider. Drag (or scroll) sets it; a
// click that did not move toggles the device list under it; the icon mutes.
Item {
    id: w
    property real value: 0               // percent
    property string glyph: ""
    property color lit: Pk.text
    property bool muted: false
    property real level: -1              // 0..1 live peak, -1 = draw it still
    signal moved(real v)
    signal tapped()
    signal glyphClicked()
    implicitHeight: 52

    PkText {
        id: icon
        x: 10; width: 34; height: parent.height
        horizontalAlignment: Text.AlignHCenter; verticalAlignment: Text.AlignVCenter
        text: w.glyph; font.pixelSize: 17
        color: w.muted ? Pk.faint : Pk.text
        MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: w.glyphClicked() }
    }
    PkText {
        anchors { right: parent.right; rightMargin: 18; verticalCenter: parent.verticalCenter }
        text: w.muted ? "Muted" : Math.round(w.value)
        font.weight: Font.Bold; font.pixelSize: w.muted ? Pk.fsSmall : 13
        color: w.muted ? Pk.dim : Pk.text
    }
    Item {
        id: strip
        x: 50; width: w.width - 50 - 66; height: 34
        anchors.verticalCenter: parent.verticalCenter
        readonly property int n: Math.max(1, Math.floor(width / 5))
        readonly property real frac: Math.max(0, Math.min(1, w.value / 100))
        Repeater {
            model: strip.n
            delegate: Rectangle {
                required property int index
                readonly property real p: index / Math.max(1, strip.n - 1)
                // A fixed shape under a soft envelope: it is a slider's face,
                // not a recording.
                readonly property real shape: (0.35 + 0.65 * Math.sin(Math.PI * (0.08 + 0.84 * p)))
                    * (0.22 + 0.78 * Math.abs(Math.sin(index * 0.9) * 0.55 + Math.sin(index * 0.37 + 0.8) * 0.45))
                // The mic's bars breathe with the voice, which is the level
                // meter the old panel had under INPUT.
                readonly property real live: w.level < 0 || w.muted ? 1 : 0.5 + 0.9 * Math.min(1, w.level * 1.6)
                x: index * 5; width: 2.5; radius: 1.25
                height: Math.max(3, Math.min(strip.height, strip.height * shape * live))
                y: (strip.height - height) / 2
                color: p <= strip.frac && !w.muted ? w.lit : Pk.trace
                Behavior on color { ColorAnimation { duration: 100 } }
                Behavior on height { NumberAnimation { duration: 90 } }
            }
        }
        Rectangle {
            x: strip.frac * (strip.n - 1) * 5 - 0.25
            width: 3; height: strip.height; radius: 1.5
            opacity: w.muted ? 0 : 1
            Behavior on opacity { NumberAnimation { duration: Pk.motion } }
            Behavior on x { enabled: !grab.dragging; NumberAnimation { duration: 100 } }
            color: Pk.text
            border.width: 0
        }
    }
    MouseArea {
        id: grab
        x: strip.x - 6; width: w.width - x; height: w.height
        preventStealing: true
        cursorShape: Qt.PointingHandCursor
        property real downX: 0
        property bool dragging: false
        function apply(mx) { w.moved(Math.max(0, Math.min(100, (mx - 6) / ((strip.n - 1) * 5) * 100))) }
        onPressed: (e) => { downX = e.x; dragging = false }
        // 4 px before it is a drag, or every click would also nudge the volume.
        onPositionChanged: (e) => {
            if (!pressed) return
            if (!dragging && Math.abs(e.x - downX) > 4) dragging = true
            if (dragging) apply(e.x)
        }
        onReleased: { if (!dragging) w.tapped(); dragging = false }
        onCanceled: dragging = false
        onWheel: (e) => w.moved(Math.max(0, Math.min(100, w.value + (e.angleDelta.y > 0 ? 2 : -2))))
    }
}
