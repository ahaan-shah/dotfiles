import QtQuick
import QtQuick.Layouts

// A PkWave whose capsule opens into its device list.
Rectangle {
    id: k
    property bool open: false
    property alias wave: w
    property var devices: []             // pipewire nodes
    property var current: null
    property var iconFor: (n) => ""
    property var labelFor: (n) => ""
    signal picked(var node)
    Layout.fillWidth: true
    implicitHeight: w.implicitHeight + (open ? list.implicitHeight : 0)
    Layout.preferredHeight: animH
    property real animH: implicitHeight
    Behavior on animH { enabled: k.visible; NumberAnimation { duration: Pk.motionSize; easing.type: Easing.InOutCubic } }
    radius: 26
    // At the bottom the last pill IS the edge, so the corners are its own: at
    // 26 its rounder ends stuck out past the capsule's.
    bottomLeftRadius: list.visible ? 19 : 26
    bottomRightRadius: bottomLeftRadius
    color: Pk.well
    clip: animH !== implicitHeight

    PkWave { id: w; width: parent.width; onTapped: k.open = !k.open }
    PkList {
        id: list
        y: w.implicitHeight
        width: parent.width
        opacity: k.open ? 1 : 0
        Behavior on opacity { NumberAnimation { duration: Pk.motionSize } }
        visible: k.open || k.animH > w.implicitHeight + 1
        Repeater {
            model: k.devices
            delegate: PkRow {
                required property var modelData
                glyph: k.iconFor(modelData)
                label: k.labelFor(modelData)
                active: !!k.current && k.current.id === modelData.id
                trailGlyph: active ? Pk.g(0xf012c) : ""
                onClicked: k.picked(modelData)
            }
        }
    }
}
