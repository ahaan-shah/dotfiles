import QtQuick
import QtQuick.Layouts

// A column of PkRows with ONE highlight, which glides to the row under the
// pointer. Each row lighting itself meant two of them fading past each other
// and nothing lit in the gap between, which flickered as the pointer crossed
// the list (Ahaan, 2026-11-25). In a gap the highlight stays where it was.
Item {
    id: l
    default property alias rows: col.data
    implicitHeight: col.implicitHeight
    Layout.fillWidth: true

    property Item under: null
    HoverHandler {
        id: hov
        cursorShape: l.under ? Qt.PointingHandCursor : Qt.ArrowCursor
        onPointChanged: if (hovered) l.look(point.position.x, point.position.y)
        onHoveredChanged: if (hovered) l.look(point.position.x, point.position.y)
    }
    function look(x, y) {
        const c = col.childAt(x, y)
        if (c && c.isRow) under = c
    }
    Rectangle {
        id: hi
        readonly property bool on: hov.hovered && l.under !== null && l.under.visible
        // Entering the list it appears in place; only then does it travel.
        property bool settled: false
        onOnChanged: if (!on) settled = false; else Qt.callLater(() => { settled = hi.on })
        width: parent.width
        height: l.under ? l.under.height : 0
        y: l.under ? l.under.y : 0
        radius: height / 2
        color: Pk.hover
        opacity: on ? 1 : 0
        Behavior on y { enabled: hi.settled; NumberAnimation { duration: Pk.motionGlide; easing.type: Easing.OutCubic } }
        Behavior on opacity { NumberAnimation { duration: Pk.motionHover } }
    }
    ColumnLayout { id: col; width: parent.width; spacing: 4 }
}
