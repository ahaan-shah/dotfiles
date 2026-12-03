import QtQuick
import QtQuick.Layouts

// Anything in a panel that comes, goes or changes size goes in one of these.
// The panel has NO height animation of its own: it is exactly as tall as what
// it holds, and what it holds moves. Animating both (until 2026-11-25) had the
// card easing after a content that had already jumped, or after one that moved
// every frame, restarting its curve each time: that was the choppiness.
//
// So for the same reason two of them nest only with the outer `fluid: false`.
Item {
    id: r
    property bool shown: true
    property bool fluid: true            // ease a change of the content's own size
    // Space above the content, part of the height: the layouts these sit in
    // have spacing 0. As layout spacing it came and went in one step, and a
    // negative margin cannot take it back (the layout clamps at zero; measured
    // as an 8 px jump at both ends of every opening).
    property real gap: Pk.gap
    default property alias content: box.data
    property alias spacing: box.spacing

    // Not while the panel is closed: it must open already in place.
    readonly property bool live: Window.visibility !== Window.Hidden
    property real t: shown ? 1 : 0
    Behavior on t { enabled: r.live; NumberAnimation { duration: Pk.motionSize; easing.type: Easing.InOutCubic } }
    property real full: box.implicitHeight > 0 ? box.implicitHeight + gap : 0
    Behavior on full {
        enabled: r.live && r.fluid && (r.t >= 1 || !r.shown)
        NumberAnimation { duration: Pk.motionSize; easing.type: Easing.InOutCubic }
    }

    Layout.fillWidth: true
    implicitHeight: full * t
    visible: shown || t > 0
    opacity: t
    clip: height < box.y + box.implicitHeight - 0.5

    ColumnLayout { id: box; y: r.gap; width: r.width; spacing: Pk.gap }
}
