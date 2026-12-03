import QtQuick
import QtQuick.Layouts

// One bar of choices. The chosen pill fills the bar's full height and reaches
// its ends (Ahaan: "should touch the edges too, not float inside"). With
// `current` -1 it is a row of plain buttons.
Rectangle {
    id: s
    property var items: []               // [{ label, glyph?, icon?, bare? }]; bare: the icon stands for the label
    property int current: -1
    signal picked(int index)
    Layout.fillWidth: true
    implicitHeight: 38
    radius: height / 2
    color: Pk.well
    // Air between the cells, PkList's 4: edge to edge, the highlight ran into
    // the chosen pill next to it (Ahaan, 2026-11-26). The end cells still reach
    // the bar's ends.
    readonly property int between: 4
    readonly property real cell: (width + between) / Math.max(1, items.length) - between
    readonly property real step: cell + between

    // One highlight for the whole bar, gliding to the cell under the pointer
    // (see PkList). It slides under the chosen pill rather than going out there.
    property int over: 0
    HoverHandler {
        id: hov
        cursorShape: Qt.PointingHandCursor
        onPointChanged: if (hovered) s.look(point.position.x)
        onHoveredChanged: if (hovered) s.look(point.position.x)
    }
    function look(x) { over = Math.max(0, Math.min(items.length - 1, Math.floor((x + between / 2) / step))) }
    Rectangle {
        id: hi
        property bool settled: false
        readonly property bool on: hov.hovered
        onOnChanged: if (!on) settled = false; else Qt.callLater(() => { settled = hi.on })
        x: s.step * s.over; width: s.cell; height: s.height; radius: s.radius
        color: Pk.hover
        opacity: on ? 1 : 0
        Behavior on x { enabled: hi.settled; NumberAnimation { duration: Pk.motionGlide; easing.type: Easing.OutCubic } }
        Behavior on opacity { NumberAnimation { duration: Pk.motionHover } }
    }

    Rectangle {
        readonly property bool on: s.current >= 0 && s.current < s.items.length
        opacity: on ? 1 : 0
        visible: opacity > 0
        Behavior on opacity { NumberAnimation { duration: Pk.motion } }
        width: s.cell; height: s.height; radius: s.radius
        // Fading out, it stays where it was; it does not slide to the first.
        property int at: 0
        Binding on at { when: s.current >= 0; value: s.current; restoreMode: Binding.RestoreNone }
        x: s.step * at
        color: Pk.selected
        border.width: Pk.edgeW; border.color: Pk.edge
        Behavior on x { enabled: s.visible; NumberAnimation { duration: Pk.motionSize; easing.type: Easing.OutCubic } }
    }
    Repeater {
        model: s.items.length            // by count: a changed label must not rebuild a hovered cell
        delegate: Item {
            id: seg
            required property int index
            readonly property var modelData: s.items[index] || ({ label: "" })
            // Half the gap either side, so no strip between cells ignores a click.
            x: s.step * index - s.between / 2; width: s.step; height: s.height
            // Bare only once its mark has loaded: an agent with none keeps its name.
            readonly property bool bare: !!modelData.bare && mark.status === Image.Ready
            Row {
                anchors.centerIn: parent
                spacing: 7
                Image {
                    id: mark
                    visible: !!seg.modelData.icon && status === Image.Ready
                    source: seg.modelData.icon || ""
                    width: seg.bare ? 19 : 15; height: width; sourceSize: Qt.size(60, 60)
                    anchors.verticalCenter: parent.verticalCenter
                }
                PkText {
                    visible: !!seg.modelData.glyph
                    text: seg.modelData.glyph || ""; font.pixelSize: seg.modelData.label ? 14 : 18
                    anchors.verticalCenter: parent.verticalCenter
                }
                PkText {
                    visible: text !== "" && !seg.bare
                    text: seg.modelData.label || ""
                    font.weight: s.current === seg.index ? Font.Bold : Font.Normal
                    anchors.verticalCenter: parent.verticalCenter
                }
            }
            TapHandler { onTapped: s.picked(seg.index) }
        }
    }
}
