import QtQuick
import QtQuick.Layouts

// A capsule slider: the fill IS the value. The icon is its own button.
Rectangle {
    id: s
    property real from: 0
    property real to: 100
    property real value: 0               // bind it; a drag reports through moved()
    property string glyph: ""
    property string label: ""
    property color fill: Pk.selected
    property color ink: Pk.text          // the icon and label where the fill is under them
    property bool lit: true              // dimmed, still settable, when off
    property bool glyphButton: false
    signal moved(real v)
    signal glyphClicked()

    Layout.fillWidth: true
    implicitHeight: 44
    radius: height / 2
    color: Pk.well
    readonly property real frac: to > from ? Math.max(0, Math.min(1, (value - from) / (to - from))) : 0

    Rectangle {
        id: bar
        height: s.height; radius: s.radius
        width: Math.max(s.height, s.width * s.frac)
        Behavior on width { enabled: !grab.pressed; NumberAnimation { duration: 110; easing.type: Easing.OutCubic } }
        color: s.fill
        opacity: s.lit ? 1 : 0.4
        Behavior on opacity { NumberAnimation { duration: Pk.motion } }
    }
    PkText {
        anchors { right: parent.right; rightMargin: 18; verticalCenter: parent.verticalCenter }
        text: s.label; font.weight: Font.Bold; font.pixelSize: 13
    }
    MouseArea {
        id: grab
        anchors.fill: parent
        preventStealing: true            // a scrolling card must not take the drag
        cursorShape: Qt.PointingHandCursor
        function apply(mx) {
            s.moved(s.from + Math.max(0, Math.min(1, mx / s.width)) * (s.to - s.from))
        }
        onPressed: (e) => apply(e.x)
        onPositionChanged: (e) => { if (pressed) apply(e.x) }
        onWheel: (e) => s.moved(Math.max(s.from, Math.min(s.to,
                            s.value + (e.angleDelta.y > 0 ? 1 : -1) * (s.to - s.from) / 50)))
    }
    Item {
        width: 48; height: s.height
        PkText {
            anchors.centerIn: parent
            text: s.glyph; font.pixelSize: 17
            color: s.lit ? Pk.text : Pk.dim
        }
        MouseArea {
            anchors.fill: parent; enabled: s.glyphButton
            cursorShape: Qt.PointingHandCursor
            onClicked: s.glyphClicked()
        }
    }
    // The icon and label again in `ink`, clipped to the fill: on a white fill
    // the text-coloured ones underneath cannot be seen, and the label changes
    // over mid-digit as the fill passes it.
    Item {
        visible: s.ink !== Pk.text
        width: bar.width; height: s.height
        clip: true
        Item {
            width: 48; height: s.height
            PkText { anchors.centerIn: parent; text: s.glyph; font.pixelSize: 17; color: s.ink }
        }
        PkText {
            x: s.width - 18 - width
            anchors.verticalCenter: parent.verticalCenter
            text: s.label; font.weight: Font.Bold; font.pixelSize: 13; color: s.ink
        }
    }
}
