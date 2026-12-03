import QtQuick
import QtQuick.Layouts

// What a clicked device or network opens: a title, a strip of short facts, a
// row per thing worth copying, and the actions as real buttons. The parts are
// 3 px apart with the outer corners round, so they read as one card.
ColumnLayout {
    id: d
    property string glyph: ""
    property string title: ""
    property string sub: ""
    property var facts: []               // [[name, value], …] short ones
    property var rows: []                // [[name, value], …] each copyable
    property var actions: []             // [{ id, glyph, label, kind? }]; kind primary | danger
    property string busyAction: ""
    default property alias extra: extraCol.data
    signal act(string id)
    signal closed()

    property string copied: ""
    Timer { id: copiedOff; interval: 1500; onTriggered: d.copied = "" }

    Layout.fillWidth: true
    spacing: 0

    Rectangle {
        Layout.fillWidth: true
        implicitHeight: 46
        color: Pk.well
        topLeftRadius: Pk.wellRadius; topRightRadius: Pk.wellRadius
        bottomLeftRadius: 6; bottomRightRadius: 6
        RowLayout {
            anchors { fill: parent; leftMargin: 10; rightMargin: 10 }
            spacing: 11
            Rectangle {
                implicitWidth: 28; implicitHeight: 28; radius: 14; color: Pk.text
                PkText { anchors.centerIn: parent; text: d.glyph; color: Pk.bg; font.pixelSize: 14 }
            }
            ColumnLayout {
                Layout.fillWidth: true
                spacing: 0
                PkText { Layout.fillWidth: true; text: d.title; font.weight: Font.Bold }
                PkText { Layout.fillWidth: true; visible: text !== ""; text: d.sub; color: Pk.dim; font.pixelSize: Pk.fsTiny }
            }
            Rectangle {
                implicitWidth: 26; implicitHeight: 26; radius: 13
                color: xHover.hovered ? Pk.hover : Pk.raised
                Behavior on color { ColorAnimation { duration: Pk.motionHover } }
                PkText { anchors.centerIn: parent; text: Pk.g(0xf0156); font.pixelSize: 13 }
                HoverHandler { id: xHover; cursorShape: Qt.PointingHandCursor }
                TapHandler { onTapped: d.closed() }
            }
        }
    }

    Rectangle {
        Layout.fillWidth: true
        Layout.topMargin: 3
        visible: d.facts.length > 0
        implicitHeight: 48
        radius: 6
        bottomLeftRadius: d.rows.length > 0 ? 6 : Pk.wellRadius
        bottomRightRadius: bottomLeftRadius
        color: Pk.well
        RowLayout {
            anchors { fill: parent; leftMargin: 14; rightMargin: 14 }
            spacing: 8
            Repeater {
                model: d.facts.length       // by count: these change every second or so
                delegate: ColumnLayout {
                    required property int index
                    readonly property var modelData: d.facts[index] || ["", ""]
                    Layout.fillWidth: true
                    spacing: 2
                    PkText { Layout.fillWidth: true; text: parent.modelData[0]; color: Pk.dim; font.pixelSize: Pk.fsTiny }
                    PkText { Layout.fillWidth: true; text: parent.modelData[1]; font.weight: Font.Bold; font.pixelSize: Pk.fsSmall }
                }
            }
        }
    }

    PkReveal {
    gap: 3; spacing: 3
    shown: d.rows.length > 0
    Repeater {
        model: d.rows.length
        delegate: Rectangle {
            id: row
            required property int index
            readonly property var modelData: d.rows[index] || ["", ""]
            readonly property bool done: d.copied !== "" && d.copied === modelData[0]
            Layout.fillWidth: true
            implicitHeight: 44
            color: Pk.well
            radius: 6
            readonly property bool tail: index === d.rows.length - 1
            bottomLeftRadius: tail ? Pk.wellRadius : 6
            bottomRightRadius: tail ? Pk.wellRadius : 6
            ColumnLayout {
                anchors { left: parent.left; leftMargin: 14; right: chip.left; rightMargin: 8; verticalCenter: parent.verticalCenter }
                spacing: 1
                PkText { Layout.fillWidth: true; text: row.modelData[0]; color: Pk.dim; font.pixelSize: Pk.fsTiny }
                PkText { Layout.fillWidth: true; text: row.modelData[1]; elide: Text.ElideMiddle }
            }
            Rectangle {
                id: chip
                anchors { right: parent.right; rightMargin: 8; verticalCenter: parent.verticalCenter }
                height: 28; radius: 14
                width: row.done ? chipRow.implicitWidth + 24 : 28
                Behavior on width { NumberAnimation { duration: 140; easing.type: Easing.OutCubic } }
                color: row.done ? Pk.text : rowHover.hovered ? Pk.hover : Pk.raised
                Behavior on color { ColorAnimation { duration: Pk.motionHover } }
                clip: true
                Row {
                    id: chipRow
                    anchors.centerIn: parent
                    spacing: 6
                    PkText { visible: row.done; text: "Copied"; color: Pk.bg; font.weight: Font.Bold; font.pixelSize: Pk.fsSmall }
                    PkText { text: Pk.g(row.done ? 0xf012c : 0xf018f); color: row.done ? Pk.bg : Pk.text; font.pixelSize: 13 }
                }
            }
            HoverHandler { id: rowHover; cursorShape: Qt.PointingHandCursor }
            TapHandler { onTapped: { Pk.copy(row.modelData[1]); d.copied = row.modelData[0]; copiedOff.restart() } }
        }
    }
    }

    // What goes here is a PkReveal. Never hide this
    // while it is empty: a hidden item's children have no height, and the
    // password field could then never appear (2026-11-25).
    ColumnLayout {
        id: extraCol
        Layout.fillWidth: true
        spacing: 0
    }

    RowLayout {
        Layout.fillWidth: true
        Layout.topMargin: 8
        visible: d.actions.length > 0
        spacing: 6
        Repeater {
            model: d.actions.length
            delegate: Rectangle {
                id: btn
                required property int index
                readonly property var modelData: d.actions[index] || ({ id: "", glyph: "", label: "" })
                readonly property bool primary: modelData.kind === "primary"
                readonly property bool bad: modelData.kind === "danger"
                readonly property color ink: primary ? Pk.bg : bad ? Pk.danger : Pk.text
                Layout.fillWidth: true
                Layout.preferredWidth: 1            // equal thirds whatever the words
                implicitHeight: 54
                radius: Pk.wellRadius
                color: primary ? (btnHover.hovered ? Theme.alpha(Pk.text, 0.88) : Pk.text)
                     : bad ? Qt.tint(Pk.bg, Theme.alpha(Pk.danger, btnHover.hovered ? 0.42 : 0.18))
                     : btnHover.hovered ? Pk.hover : Pk.raised
                Behavior on color { ColorAnimation { duration: Pk.motionHover } }
                ColumnLayout {
                    anchors.centerIn: parent
                    width: parent.width - 8
                    spacing: 3
                    PkText {
                        Layout.alignment: Qt.AlignHCenter
                        visible: d.busyAction !== btn.modelData.id
                        text: btn.modelData.glyph; color: btn.ink; font.pixelSize: 17
                    }
                    PkSpinner { Layout.alignment: Qt.AlignHCenter; visible: d.busyAction === btn.modelData.id; color: btn.ink; font.pixelSize: 17 }
                    PkText {
                        Layout.fillWidth: true
                        horizontalAlignment: Text.AlignHCenter
                        text: btn.modelData.label; color: btn.ink; font.pixelSize: Pk.fsSmall
                        font.weight: btn.primary ? Font.Bold : Font.Medium
                    }
                }
                HoverHandler { id: btnHover; cursorShape: Qt.PointingHandCursor }
                TapHandler { onTapped: d.act(btn.modelData.id) }
            }
        }
    }
}
