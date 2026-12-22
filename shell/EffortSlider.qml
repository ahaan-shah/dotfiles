// EffortSlider.qml: how hard EVE's model thinks, as one slider with every level
// marked (Settings -> AI -> Agent -> an agent), under the models. Ahaan,
// 2026-12-22: "one single effort slider inside every one like in claude below
// the models, a slider that works with arrowkeys ... where their effort levels
// are marked". Before it each model row carried a ‹ chip › of its own.
//
// It only draws and reports: the levels are the provider's (Settings.effortOf),
// and the arrow keys arrive through SettingsPanel, whose search field owns the
// keyboard. Evenly spaced whatever the count: Claude has 5, ChatGPT up to 7.
import QtQuick

Item {
    id: s
    property var labels: []
    property int at: 0
    property string title: "Effort"
    property string note: ""            // which model it is for
    signal moved(int index)

    implicitHeight: 74

    // Seven levels are a size smaller: "Ultra" and "Persistent" touched.
    readonly property int labelPx: labels.length > 6 ? Theme.fsSub - 1 : Theme.fsSub
    // The end stops sit over the middle of their own labels, which start and
    // end near the rows' margins.
    TextMetrics { id: firstW; font.family: Theme.font; font.pixelSize: s.labelPx; font.weight: Font.DemiBold; text: s.labels[0] || "" }
    TextMetrics { id: lastW; font.family: Theme.font; font.pixelSize: s.labelPx; font.weight: Font.DemiBold; text: s.labels[s.labels.length - 1] || "" }
    readonly property real inset: 14 + firstW.advanceWidth / 2
    readonly property real step: labels.length > 1 ? (width - inset - 10 - lastW.advanceWidth / 2) / (labels.length - 1) : 0
    readonly property real trackY: 40

    Text {
        x: 14; y: 6
        text: s.title
        color: Theme.text
        font.family: Theme.font; font.pixelSize: Theme.fsRow
    }
    Text {
        anchors.right: parent.right; anchors.rightMargin: 14
        y: 9
        text: s.note
        color: Theme.dimmer
        font.family: Theme.font; font.pixelSize: Theme.fsSub
    }

    Rectangle {
        x: s.inset; y: s.trackY - height / 2
        width: s.step * (s.labels.length - 1); height: 4; radius: 2
        color: Theme.alpha(Theme.text, 0.14)
    }
    Rectangle {
        x: s.inset; y: s.trackY - height / 2
        width: knob.x + knob.width / 2 - s.inset; height: 4; radius: 2
        color: Theme.accent
    }
    Repeater {
        model: s.labels.length              // by count, so a step rebuilds nothing
        delegate: Item {
            id: stop
            required property int index
            readonly property bool here: stop.index === s.at
            x: s.inset + s.step * stop.index
            Rectangle {
                x: -3; y: s.trackY - 3
                width: 6; height: 6; radius: 3
                color: stop.index <= s.at ? Theme.accent : Qt.tint(Theme.bg, Theme.alpha(Theme.text, 0.4))
            }
            Text {
                x: -width / 2; y: s.trackY + 13
                text: s.labels[stop.index] || ""
                color: stop.here ? Theme.text : Theme.dimmer
                font.family: Theme.font; font.pixelSize: s.labelPx
                font.weight: stop.here ? Font.DemiBold : Font.Normal
            }
        }
    }
    Rectangle {
        id: knob
        width: 16; height: 16; radius: 8
        x: s.inset + s.step * s.at - 8
        y: s.trackY - 8
        color: Theme.accent
        border.width: 3; border.color: Theme.bg
        // The toggle's own motion, shorter: it is stepped with a held key.
        Behavior on x { NumberAnimation { duration: 110; easing.type: Easing.OutCubic } }
    }

    // The whole strip, labels included, so a level can be clicked by its name.
    MouseArea {
        x: 0; y: s.trackY - 14; width: parent.width; height: 44
        cursorShape: Qt.PointingHandCursor
        function pick(mx) {
            const i = Math.max(0, Math.min(s.labels.length - 1, Math.round((mx - s.inset) / Math.max(1, s.step))))
            if (i !== s.at) s.moved(i)
        }
        onPressed: e => pick(e.x)
        onPositionChanged: e => pick(e.x)
    }
}
