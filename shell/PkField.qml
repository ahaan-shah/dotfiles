import QtQuick
import QtQuick.Layouts

// One line of typing: a Wi-Fi password, a new Bluetooth name. The text is the
// owner's (bind `value`, listen to edited): the Wi-Fi panel's must survive a
// list refresh rebuilding whatever the field sits in.
Rectangle {
    id: f
    property string value: ""
    property string placeholder: ""
    property bool secret: false
    property bool bad: false
    signal edited(string text)
    signal accepted()
    signal escaped()
    property bool reveal: false

    Layout.fillWidth: true
    implicitHeight: 40
    radius: height / 2
    color: Pk.raised
    border.width: 1.5
    border.color: bad ? Pk.danger : input.activeFocus ? Pk.dim : "transparent"

    function take() { input.text = f.value; input.forceActiveFocus(); retry.restart() }
    function selectAll() { input.selectAll() }
    onVisibleChanged: if (visible) take(); else reveal = false
    onValueChanged: if (input.text !== value) input.text = value
    // The surface is given keyboard focus a moment after it asks for it.
    Timer { id: retry; interval: 60; onTriggered: if (f.visible && !input.activeFocus) input.forceActiveFocus() }

    RowLayout {
        anchors { fill: parent; leftMargin: 17; rightMargin: 8 }
        spacing: 6
        TextInput {
            id: input
            Layout.fillWidth: true
            Layout.preferredHeight: implicitHeight
            echoMode: f.secret && !f.reveal ? TextInput.Password : TextInput.Normal
            passwordCharacter: "●"
            color: Pk.text
            selectionColor: Theme.alpha(Pk.accent, 0.6)
            font.family: Pk.font
            font.pixelSize: Pk.fsBody
            clip: true
            selectByMouse: true
            onTextEdited: f.edited(text)
            onAccepted: f.accepted()
            Keys.onEscapePressed: f.escaped()
            PkText {
                anchors.verticalCenter: parent.verticalCenter
                width: parent.width
                visible: input.text === ""
                text: f.placeholder; color: Pk.faint
            }
        }
        Item {
            visible: f.secret
            implicitWidth: 28; implicitHeight: 28
            PkText { anchors.centerIn: parent; text: Pk.g(f.reveal ? 0xf06e : 0xf070); color: Pk.dim }
            MouseArea {
                anchors.fill: parent; cursorShape: Qt.PointingHandCursor
                onClicked: { f.reveal = !f.reveal; input.forceActiveFocus() }
            }
        }
    }
}
