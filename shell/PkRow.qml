import QtQuick
import QtQuick.Layouts

// One line of a PkList. The active one is a full-width pill, edge to edge.
Rectangle {
    id: r
    property string glyph: ""
    property string label: ""
    property string trail: ""
    property string trailGlyph: ""
    property bool active: false
    property bool busy: false
    readonly property bool isRow: true
    signal clicked()
    Layout.fillWidth: true
    implicitHeight: 38
    radius: height / 2
    color: active ? Pk.selected : Theme.alpha(Pk.selected, 0)   // pointed at: PkList's highlight, behind
    Behavior on color { ColorAnimation { duration: Pk.motionHover } }
    border.width: active ? Pk.edgeW : 0
    border.color: Pk.edge
    RowLayout {
        anchors { fill: parent; leftMargin: 17; rightMargin: 17 }
        spacing: 12
        PkText { text: r.glyph; font.pixelSize: 15; color: r.active || rowHover.hovered ? Pk.text : Pk.dim
            Behavior on color { ColorAnimation { duration: Pk.motionHover } }
            Layout.preferredWidth: 18; horizontalAlignment: Text.AlignHCenter }
        PkText {
            Layout.fillWidth: true
            text: r.label; color: r.active || rowHover.hovered ? Pk.text : Theme.alpha(Pk.text, 0.75)
            font.weight: r.active ? Font.Bold : Font.Normal
        }
        PkText { visible: text !== ""; text: r.trail; color: Pk.dim; font.pixelSize: Pk.fsSmall }
        PkText { visible: text !== "" && !r.busy; text: r.trailGlyph; color: r.active ? Pk.text : Pk.dim; font.pixelSize: 13 }
        PkSpinner { visible: r.busy }
    }
    HoverHandler { id: rowHover; cursorShape: Qt.PointingHandCursor }
    TapHandler { onTapped: r.clicked() }
}
