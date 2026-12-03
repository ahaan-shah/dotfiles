import QtQuick

// On/off.
Rectangle {
    id: s
    property bool checked: false
    signal toggled(bool on)
    implicitWidth: 44; implicitHeight: 26; radius: 13
    color: checked ? Pk.text : Pk.raised
    Behavior on color { ColorAnimation { duration: Pk.motion } }
    Rectangle {
        width: 20; height: 20; radius: 10; y: 3
        x: s.checked ? s.width - 23 : 3
        color: s.checked ? Pk.bg : Pk.dim
        Behavior on x { NumberAnimation { duration: Pk.motion; easing.type: Easing.OutCubic } }
    }
    HoverHandler { cursorShape: Qt.PointingHandCursor }
    TapHandler { onTapped: s.toggled(!s.checked) }
}
