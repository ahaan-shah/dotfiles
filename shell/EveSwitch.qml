// EveSwitch.qml — out of usage: who answers instead (2026-12-23).
//
// Ahaan, with the audio panel's routing board as the picture: "when any
// provider hits limit it shows that with a link line to opencode with the
// otehrs as cards below it like in this ... and i can select the one and it
// switches to that". So it is that board (AudioPanel.qml): the model that ran
// out on the left, the others on the right, one cable between them.
//
// Who is on it, which one the cable goes to and what a pick does are
// JarvisState's (switchFrom, switchTo, switchAt, switchGo); the arrow keys and
// Enter reach that through Bar.qml's jarvisCatch.
//
// The motion: the cable grows out of the left card and lands on the pick,
// whose ring lights as it does; then a swell runs along it three times, left
// to right, and it is still. Another pick swings the end over and starts the
// swell again. Nothing runs after that: the card can stay up for hours.
import QtQuick
import QtQuick.Shapes

Rectangle {
    id: sw
    // On screen and current. Going true plays it from the start.
    property bool live: false
    property string fromId: ""
    property string fromName: ""
    property var options: []            // [{ id, name, model, off }]
    property int at: 0
    // Once a pick is made the state is already the next one's, while this is
    // still fading out: it keeps what it showed (JarvisState.switching).
    property bool frozen: false
    readonly property bool follow: live && !frozen
    Binding on fromId { when: sw.follow; value: JarvisState.switchFrom; restoreMode: Binding.RestoreNone }
    Binding on fromName { when: sw.follow; value: JarvisState.choiceOf(JarvisState.switchFrom).name; restoreMode: Binding.RestoreNone }
    Binding on options { when: sw.follow; value: JarvisState.switchTo; restoreMode: Binding.RestoreNone }
    Binding on at { when: sw.follow; value: JarvisState.switchAt; restoreMode: Binding.RestoreNone }
    Connections {
        target: JarvisState
        function onSwitching() { sw.frozen = true }
    }

    readonly property real step: 46
    readonly property real x1: 8 + 190              // where the cable leaves
    readonly property real x2: width - 8 - 272      // and where it lands
    readonly property real y1: height / 2
    function rowY(i) { return 7 + i * step + step / 2 }

    implicitHeight: Math.max(1, options.length) * step + 14
    radius: Pk.wellRadius
    color: Pk.well

    // ── the cable ───────────────────────────────────────────────────────
    property real grow: 0               // how far along it has come, 0..1
    property real end: rowY(Math.max(0, at))
    property real swell: -1             // the middle of the swell, off the ends when idle
    readonly property bool landed: grow > 0.985
    Behavior on end { enabled: sw.landed; NumberAnimation { duration: 260; easing.type: Easing.OutCubic } }
    function play() {
        swellAnim.stop(); growAnim.stop()
        swell = -1; grow = 0
        if (live && at >= 0) growAnim.start()
    }
    onLiveChanged: { if (live) { frozen = false; play() } }
    Component.onCompleted: play()
    onAtChanged: if (landed && live && at >= 0) swellAnim.restart()
    SequentialAnimation {
        id: growAnim
        PauseAnimation { duration: 260 }        // the card is still opening
        NumberAnimation { target: sw; property: "grow"; to: 1; duration: 620; easing.type: Easing.InOutCubic }
        ScriptAction { script: swellAnim.restart() }
    }
    SequentialAnimation {
        id: swellAnim
        loops: 3
        PauseAnimation { duration: 240 }
        NumberAnimation { target: sw; property: "swell"; from: -0.12; to: 1.12; duration: 900; easing.type: Easing.InOutSine }
    }

    component Cable: ShapePath {
        strokeColor: Pk.text
        fillColor: "transparent"
        capStyle: ShapePath.RoundCap
        startX: sw.x1; startY: sw.y1
        PathCubic {
            x: sw.x2; y: sw.end
            control1X: sw.x1 + (sw.x2 - sw.x1) * 0.55; control1Y: sw.y1
            control2X: sw.x2 - (sw.x2 - sw.x1) * 0.55; control2Y: sw.end
        }
    }
    Shape {
        anchors.fill: parent
        visible: sw.grow > 0.002
        preferredRendererType: Shape.CurveRenderer
        Cable { strokeWidth: 2.5; trim.end: sw.grow }
    }
    Shape {
        anchors.fill: parent
        visible: sw.swell > -0.1 && sw.swell < 1.1
        preferredRendererType: Shape.CurveRenderer
        Cable { strokeWidth: 5.5; trim.start: Math.max(0, sw.swell - 0.09); trim.end: Math.min(1, sw.swell + 0.09) }
    }

    component Face: Image {
        width: 16; height: 16
        sourceSize: Qt.size(48, 48)
        anchors.verticalCenter: parent.verticalCenter
    }
    component Socket: Rectangle {
        width: 10; height: 10; radius: 5
        color: Pk.text
    }

    // ── the one that ran out ────────────────────────────────────────────
    Rectangle {
        x: 8; y: sw.y1 - 18
        width: sw.x1 - 8; height: 36; radius: 18
        color: Pk.raised
        Face { id: fromLogo; x: 14; source: sw.fromId ? Qt.resolvedUrl("assets/" + sw.fromId + ".svg") : ""; opacity: 0.55 }
        Text {
            anchors { left: fromLogo.right; leftMargin: 9; right: parent.right; rightMargin: 14; verticalCenter: parent.verticalCenter }
            text: sw.fromName
            elide: Text.ElideRight
            font.family: Theme.eveFont; font.pixelSize: Theme.fsRow - 1
            color: Pk.dim
        }
        Socket { x: parent.width - 5; anchors.verticalCenter: parent.verticalCenter }
    }

    // ── the others ──────────────────────────────────────────────────────
    Repeater {
        model: sw.options
        delegate: Rectangle {
            id: to
            required property var modelData
            required property int index
            readonly property bool sel: sw.at === index
            readonly property bool lit: sel && sw.landed
            x: sw.x2; y: sw.rowY(index) - 19
            width: sw.width - sw.x2 - 8; height: 38; radius: 19
            opacity: modelData.off ? 0.45 : 1
            color: lit ? Pk.selected : hov.hovered && !modelData.off ? Pk.hover : Pk.raised
            Behavior on color { ColorAnimation { duration: Pk.motionHover } }
            border.width: lit ? 2 : 0
            border.color: Pk.edge
            Face { id: logo; x: 15; source: Qt.resolvedUrl("assets/" + to.modelData.id + ".svg") }
            Text {
                id: nameLbl
                anchors { left: logo.right; leftMargin: 9; verticalCenter: parent.verticalCenter }
                text: to.modelData.name
                font.family: Theme.eveFont; font.pixelSize: Theme.fsRow - 1
                color: Pk.text
            }
            // Its model, or that it is out as well.
            Text {
                anchors { left: nameLbl.right; leftMargin: 10; right: parent.right; rightMargin: 15; verticalCenter: parent.verticalCenter }
                horizontalAlignment: Text.AlignRight
                text: to.modelData.off ? "limit reached" : to.modelData.model === to.modelData.name ? "" : to.modelData.model
                elide: Text.ElideRight
                font.family: Theme.eveFont; font.pixelSize: Theme.fsSub
                color: Pk.dim
            }
            HoverHandler { id: hov; enabled: !to.modelData.off; cursorShape: Qt.PointingHandCursor }
            TapHandler { enabled: !to.modelData.off; onTapped: JarvisState.switchGo(to.index) }
        }
    }
    // Where the cable lands. One, riding its end: a socket on each card was
    // already on the next one while the cable was still on its way there.
    Socket {
        x: sw.x2 - 5; y: sw.end - 5
        visible: sw.grow > 0.9
        scale: Math.min(1, Math.max(0, (sw.grow - 0.9) * 10))
    }
}
