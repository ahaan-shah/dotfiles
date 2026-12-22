import QtQuick

// The config backup in the centre island: a line of text over a bar that fills left to
// right. It filled outward from its middle for its first evening; Ahaan, 2026-12-22:
// "Can it just be towards the right?" BackupState has the rest.
Item {
    id: drop
    property real fontSize: 14
    readonly property bool failed: BackupState.shownResult === "fail"
    readonly property bool finished: BackupState.shownResult !== ""
    readonly property color tint: drop.failed ? Theme.danger : drop.finished ? Theme.good : Theme.accent

    visible: BackupState.announceAmount > 0.001
    opacity: Math.max(0, (BackupState.announceAmount - 0.35) / 0.65)

    TapHandler { enabled: BackupState.shown; onTapped: BackupState.dismiss() }
    HoverHandler { enabled: BackupState.shown; cursorShape: Qt.PointingHandCursor }

    Column {
        anchors.centerIn: parent
        spacing: 10
        Row {
            anchors.horizontalCenter: parent.horizontalCenter
            spacing: 8
            Text {
                visible: drop.finished
                text: drop.failed ? "\uf06a" : "\uf058"
                color: drop.tint
                font.family: Theme.font
                font.pixelSize: drop.fontSize + 3
                anchors.verticalCenter: parent.verticalCenter
                scale: drop.finished ? 1 : 0.3
                Behavior on scale { NumberAnimation { duration: 260; easing.type: Easing.OutBack } }
            }
            Text {
                text: BackupState.text
                color: Theme.col7
                font.family: Theme.font
                font.pixelSize: drop.fontSize
                anchors.verticalCenter: parent.verticalCenter
            }
        }
        Rectangle {
            id: track
            anchors.horizontalCenter: parent.horizontalCenter
            width: Math.min(280, drop.width - 60)
            height: 4; radius: 2
            color: Theme.alpha(Theme.col7, 0.16)
            Rectangle {
                anchors.left: parent.left
                width: track.width * Math.min(100, BackupState.pct) / 100
                height: parent.height; radius: 2
                color: drop.tint
                Behavior on color { ColorAnimation { duration: 200 } }
            }
        }
    }
}
