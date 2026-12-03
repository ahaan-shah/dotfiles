import QtQuick
import QtQuick.Layouts

// A line of prose: an empty state. Errors are PkAlert.
PkText {
    Layout.fillWidth: true
    Layout.leftMargin: 6; Layout.rightMargin: 6
    visible: text !== ""
    color: Pk.dim
    font.pixelSize: Pk.fsSmall
    wrapMode: Text.Wrap
    maximumLineCount: 5
}
