import QtQuick
import QtQuick.Layouts

// Something went wrong. The messages are already written "what — what to do",
// so the dash splits them into a title and a line under it; printed as one red
// line they read as a log (Ahaan, 2026-11-25). Only the disc is full danger:
// small red text on a red tint is the hardest thing on a panel to read.
PkReveal {
    id: a
    property string text: ""
    property bool dismissable: false
    signal dismissed()
    // Kept while it closes.
    property string words: ""
    onTextChanged: if (text !== "") words = text
    readonly property int cut: words.indexOf(" — ")
    readonly property string head: cut < 0 ? words : words.slice(0, cut)
    readonly property string hint: {
        const s = cut < 0 ? "" : words.slice(cut + 3)
        return s.charAt(0).toUpperCase() + s.slice(1)
    }
    shown: text !== ""
    Rectangle {
        Layout.fillWidth: true
        implicitHeight: Math.max(48, lines.implicitHeight + 20)
        radius: Pk.wellRadius
        color: Qt.tint(Pk.bg, Theme.alpha(Pk.danger, 0.13))
        border.width: 1.5
        border.color: Qt.tint(Pk.bg, Theme.alpha(Pk.danger, 0.42))
        RowLayout {
            anchors { fill: parent; leftMargin: 10; rightMargin: 10 }
            spacing: 11
            Rectangle {
                implicitWidth: 28; implicitHeight: 28; radius: 14
                color: Pk.danger
                PkText { anchors.centerIn: parent; text: Pk.g(0xf0026); color: Pk.bg; font.pixelSize: 14 }
            }
            ColumnLayout {
                id: lines
                Layout.fillWidth: true
                spacing: 1
                PkText {
                    Layout.fillWidth: true
                    text: a.head; font.weight: Font.Bold
                    wrapMode: Text.Wrap; maximumLineCount: 4
                }
                PkText {
                    Layout.fillWidth: true
                    visible: text !== ""
                    text: a.hint; color: Pk.dim; font.pixelSize: Pk.fsSmall
                    wrapMode: Text.Wrap; maximumLineCount: 4
                }
            }
            Rectangle {
                visible: a.dismissable
                implicitWidth: 26; implicitHeight: 26; radius: 13
                color: Qt.tint(Pk.bg, Theme.alpha(Pk.danger, xHover.hovered ? 0.42 : 0.24))
                PkText { anchors.centerIn: parent; text: Pk.g(0xf0156); font.pixelSize: 13 }
                HoverHandler { id: xHover; cursorShape: Qt.PointingHandCursor }
                TapHandler { onTapped: a.dismissed() }
            }
        }
    }
}
