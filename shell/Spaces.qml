// Spaces.qml — the spaces drawer: out of the screen's left edge, under the
// bar's arch button (Ahaan, 2026-12-22: "the arch button in the bar can open
// it out and close it back, otherwise it stays hidden"). SpacesState.qml has
// the model and what a space is.
//
// Home, each space, New space, and nothing else. It listed the windows and the
// space's apps as well at first; the bar says that already.
//
// ── It is a piece of the bar ──────────────────────────────────────────────
// Ahaan: "the drawer should take the same design choice as the bar". So:
//   compact  flush with the screen's edge and grown out of the strip, one
//            shape with one line round it, down to the bottom
//   full     a second strip, floating as the first does, down to the bottom
//   islands  one more island, as long as what is in it
// The ground is opaque where the bar's is 0.9, the rule for anything of the
// bar's that is read over windows; a strip goes opaque with it (Bar.qml, wantA).
//
// ── It lies OVER the windows and reserves nothing ─────────────────────────
// omarchy's pushes them aside. Here that would break two things already
// written down: the scrolling layout keeps its scroll in absolute pixels, so
// every open and close would leave the strip out of place (system map, bar and
// dock, "Scrolling layout vs a side bar"), and window-zoom.sh takes the largest
// reserved inset to be the bar. So it is a dropdown that comes in sideways:
// going somewhere, a click outside, Esc or the arch button puts it away.

import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import Quickshell.Wayland

Scope {
    id: root

    // The places in the list: Home is 0, spaces from 1, New space last.
    readonly property int count: SpacesState.spaces.length + 2
    readonly property int hereAt: SpacesState.current
        ? SpacesState.spaces.indexOf(SpacesState.current) + 1 : 0
    // The one highlight. It starts on the space you are in and is moved by
    // the pointer and the arrow keys alike.
    property int hot: 0

    function pick(i) {
        SpacesState.close()
        if (i === root.count - 1) root.create()
        else SpacesState.goIndex(i)
    }
    function create() { Settings.openPage("setup/spaces/" + SpacesState.add().id, "name") }
    function edit(i) {
        SpacesState.close()
        const sp = SpacesState.spaces[i - 1]
        Settings.openPage(sp ? "setup/spaces/" + sp.id : "setup/spaces", "")
    }

    Connections {
        target: SpacesState
        function onOpenChanged() { if (SpacesState.open) root.hot = root.hereAt }
    }

    // `go` takes a place in the list, not a slot. Nothing is bound to these.
    IpcHandler {
        target: "spaces"
        function toggle(): void { SpacesState.open ? SpacesState.close() : SpacesState.show() }
        function open(): void { SpacesState.show() }
        function close(): void { SpacesState.close() }
        function go(place: int): void { SpacesState.goIndex(place) }
        function next(): void { SpacesState.step(1) }
        function prev(): void { SpacesState.step(-1) }
        function list(): string {
            return ["Home"].concat(SpacesState.spaces.map(s => s.emoji + " " + s.name))
                .map((t, i) => (i === root.hereAt ? "* " : "  ") + i + "  " + t).join("\n")
        }
    }

    component Label: Text {
        color: Theme.text
        font.family: Theme.font
        font.pixelSize: Theme.fsRow
        textFormat: Text.PlainText
        elide: Text.ElideRight
    }

    PanelWindow {
        id: win
        screen: SpacesState.screen
        visible: SpacesState.live
        color: "transparent"
        anchors { top: true; left: true; right: true; bottom: true }
        exclusiveZone: 0                // starts past the bar, which stays clickable
        // Compact reaches back over the gap below the strip and the strip's
        // own 2 px line, so its ground covers that line where the two meet.
        // 31 is that strip (Bar.qml, barStrip).
        readonly property bool flush: UiConfig.barStyle === "compact"
        readonly property int back: flush ? -(UiConfig.barZone - 31 + Theme.cardBorder) : 0
        margins { top: UiConfig.barEdge === "top" ? back : 0
                  left: UiConfig.barEdge === "left" ? back : 0
                  right: UiConfig.barEdge === "right" ? back : 0 }
        WlrLayershell.layer: PanelLayer.layer
        WlrLayershell.namespace: "quickshell-spaces"
        WlrLayershell.keyboardFocus: SpacesState.open ? WlrKeyboardFocus.OnDemand : WlrKeyboardFocus.None
        // On its way out it takes no clicks.
        mask: Region { item: SpacesState.open ? everything : nothing }
        Item { id: everything; anchors.fill: parent }
        Item { id: nothing }

        MouseArea { anchors.fill: parent; onClicked: SpacesState.close() }

        // A layer is not reliably focusable on the frame it maps: PanelEsc's
        // retry, with more keys on it.
        Item {
            id: keys
            focus: true
            Keys.onPressed: e => {
                if (e.key === Qt.Key_Escape) SpacesState.close()
                else if (e.key === Qt.Key_Down || e.key === Qt.Key_Tab) root.hot = (root.hot + 1) % root.count
                else if (e.key === Qt.Key_Up || e.key === Qt.Key_Backtab) root.hot = (root.hot + root.count - 1) % root.count
                else if (e.key === Qt.Key_Return || e.key === Qt.Key_Enter) root.pick(root.hot)
                else if (e.key === Qt.Key_E) root.edit(root.hot)
                else return
                e.accepted = true
            }
            Connections {
                target: SpacesState
                function onOpenChanged() { if (SpacesState.open) { retry.tries = 0; retry.start() } else retry.stop() }
            }
            Timer {
                id: retry
                property int tries: 0
                interval: 40; repeat: true
                onTriggered: { keys.forceActiveFocus(); if (keys.Window.active || ++tries > 12) stop() }
            }
        }

        Rectangle {
            id: card
            readonly property bool onRight: UiConfig.barEdge === "right"
            readonly property bool onTop: UiConfig.barEdge === "top"
            // 5 off the screen's edges, as the bar is; the zone it starts past
            // already has the gap to the bar in it.
            readonly property int gap: win.flush || !onTop ? 0 : 5
            readonly property int pad: 8
            // No allowance for the bar, even under Always hide: this being
            // open keeps the bar out (Bar.qml, barBusy), and out it reserves
            // its zone, which this window starts past.
            readonly property real away: (1 - SpacesState.amount) * (width + gap + Theme.rowRadius)
            width: 240
            x: onRight ? parent.width - width - gap + away : gap - away
            y: win.flush || onTop ? 0 : 5
            readonly property real tallest: parent.height - y - (win.flush ? 0 : 5)
            height: UiConfig.barStyle === "islands"
                ? Math.min(tallest, list.implicitHeight + foot.height + 2 + 2 * pad) : tallest
            radius: win.flush ? 0 : Theme.rowRadius
            color: Theme.bg
            border.width: win.flush ? 0 : Theme.cardBorder
            border.color: Theme.barLine

            // Compact's one line, down the inner side, and the curve that
            // turns the strip's line into it.
            Rectangle {
                visible: win.flush
                x: card.onRight ? 0 : card.width - width
                y: card.onTop ? Theme.cardBorder + Theme.rowRadius - 1 : 0
                width: Theme.cardBorder; height: card.height - y
                color: Theme.barLine
            }
            Bar.JoinFillet {
                visible: win.flush && card.onTop
                ground: Theme.bg; line: Theme.barLine
                a: -1; tx: card.width; ty: Theme.cardBorder
            }

            MouseArea { anchors.fill: parent }      // swallow: the catcher closes

            Flickable {
                id: flick
                anchors { fill: parent; margins: card.pad; topMargin: card.pad + (win.flush && card.onTop ? Theme.cardBorder : 0) }
                anchors.bottomMargin: card.pad + foot.height
                contentHeight: list.implicitHeight
                clip: contentHeight > height + 0.5  // a clip is a render target (map, traps)
                interactive: contentHeight > height + 0.5
                boundsBehavior: Flickable.StopAtBounds

                Column {
                    id: list
                    width: flick.width
                    spacing: 2
                    Repeater {
                        model: [{ slot: 0, name: "Home", emoji: "" }].concat(SpacesState.spaces)
                        delegate: Rectangle {
                            id: place
                            required property var modelData
                            required property int index
                            readonly property bool here: index === root.hereAt
                            width: list.width; height: Theme.rowHeight
                            radius: Theme.rowRadius
                            color: root.hot === place.index ? Theme.rowSel : "transparent"
                            RowLayout {
                                anchors { fill: parent; leftMargin: 12; rightMargin: 14 }
                                spacing: 10
                                Label {
                                    Layout.preferredWidth: 24
                                    horizontalAlignment: Text.AlignHCenter
                                    text: place.modelData.slot === 0 ? "󰋜" : place.modelData.emoji
                                    font.pixelSize: 17
                                }
                                Label {
                                    Layout.fillWidth: true
                                    text: place.modelData.name
                                    color: place.here ? Theme.text : Theme.alpha(Theme.text, 0.65)
                                    font.weight: place.here ? Font.Bold : Font.Normal
                                }
                                // How many windows are waiting there. Not on
                                // the one you are in.
                                Label {
                                    readonly property int n: SpacesState.live && !place.here
                                        ? SpacesState.windowsIn(place.modelData.slot).length : 0
                                    visible: n > 0
                                    text: n
                                    color: Theme.dim
                                    font.pixelSize: Theme.fsSub
                                }
                            }
                            HoverHandler { onHoveredChanged: if (hovered) root.hot = place.index }
                            MouseArea {
                                anchors.fill: parent
                                acceptedButtons: Qt.LeftButton | Qt.RightButton
                                cursorShape: Qt.PointingHandCursor
                                onClicked: e => e.button === Qt.RightButton ? root.edit(place.index) : root.pick(place.index)
                            }
                        }
                    }
                }
            }

            // New space, and the settings menu's door: the arch button was
            // that until it became this drawer's.
            RowLayout {
                id: foot
                anchors { left: parent.left; right: parent.right; bottom: parent.bottom; margins: card.pad }
                height: Theme.rowHeight
                spacing: 2
                Rectangle {
                    Layout.fillWidth: true; Layout.fillHeight: true
                    radius: Theme.rowRadius
                    color: root.hot === root.count - 1 ? Theme.rowSel : "transparent"
                    Label { x: 12; width: 24; height: parent.height
                            horizontalAlignment: Text.AlignHCenter; verticalAlignment: Text.AlignVCenter
                            text: "󰐕"; font.pixelSize: 17; color: Theme.alpha(Theme.text, 0.65) }
                    Label { x: 46; height: parent.height; verticalAlignment: Text.AlignVCenter
                            text: "New space"; color: Theme.alpha(Theme.text, 0.65) }
                    HoverHandler { onHoveredChanged: if (hovered) root.hot = root.count - 1 }
                    MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: root.pick(root.count - 1) }
                }
                Item {
                    Layout.preferredWidth: 40; Layout.fillHeight: true
                    Label { anchors.centerIn: parent; text: "󰒓"; font.pixelSize: 16
                            color: gearHover.hovered ? Theme.text : Theme.alpha(Theme.text, 0.65) }
                    HoverHandler { id: gearHover }
                    MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor
                                onClicked: { SpacesState.close(); Settings.openPage("", "") } }
                }
            }
        }
    }
}
