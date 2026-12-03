import QtQuick
import QtQuick.Layouts

// Exactly what the old panel showed (Ahaan: "the same exact data with some
// additional drawings"): busiest day, refresh, agents by their own marks,
// accounts with plan and ACTIVE, every limit with its pace tick and reset,
// sign-in help, tokens by model.
PkPanel {
    id: p
    title: "Agents"
    glyph: bar.g.robotOn
    readonly property string day: bar.agentBusiestDay()
    sub: day !== "" ? "Busiest day: " + day : ""
    readonly property var agent: bar.agent
    headerRight: Rectangle {
        implicitWidth: 34; implicitHeight: 34; radius: 17
        color: rHover.hovered ? Pk.hover : Pk.raised
        PkText {
            id: rIcon
            anchors.centerIn: parent
            text: p.bar.g.refresh; font.pixelSize: 16
            RotationAnimation on rotation { running: p.bar.agentsBusy && p.bar.agentVisible; from: 0; to: 360; duration: 1200; loops: Animation.Infinite; onRunningChanged: if (!running) rIcon.rotation = 0 }
        }
        HoverHandler { id: rHover; cursorShape: Qt.PointingHandCursor }
        TapHandler { onTapped: p.bar.agentRefresh("force") }
    }

    // Marks alone (Ahaan, 2026-11-26, as agy made it three tabs). An agent with
    // no mark in assets/ gets its name; Image just errors.
    PkReveal {
        shown: p.bar.agents.length > 0
        PkSeg {
            items: p.bar.agents.map(a => ({ label: a.name, bare: true, icon: Qt.resolvedUrl("assets/" + a.id + ".svg") }))
            current: p.bar.agents.length > 0 ? p.bar.agentIndex : -1
            onPicked: (i) => p.bar.agentSelect(i)
        }
    }
    PkReveal {
        shown: !p.agent || !p.bar.agentHasData(p.agent)
        PkNote {
            text: p.bar.agentsBusy ? "Collecting usage…" : "No usage recorded yet"
            horizontalAlignment: Text.AlignHCenter
        }
    }

    // One agent's pages to another's: the new ones fade up while the card
    // takes their height.
    PkReveal {
        id: pages
        property real soft: 1
        opacity: soft
        Repeater {
            model: p.agent ? p.agent.accounts : []
            delegate: PkWell {
                id: ac
                required property var modelData
                readonly property var limits: p.bar.agentLimitRows(modelData)
                readonly property bool live: p.bar.agentAccountLive(p.agent ? p.agent.id : "", modelData)
                readonly property string status: modelData.usageStatusText
                readonly property string help: status !== "" ? modelData.authHelpText : ""
                // The collectors put the command in backticks inside the sentence;
                // it gets a row of its own to copy.
                readonly property string cmd: { const m = help.match(/`([^`]+)`/); return m ? m[1] : "" }
                implicitHeight: acCol.implicitHeight + 22
                ColumnLayout {
                    id: acCol
                    anchors { left: parent.left; right: parent.right; top: parent.top; topMargin: 11; leftMargin: 12; rightMargin: 12 }
                    spacing: 6
                    RowLayout {
                        Layout.fillWidth: true
                        Layout.leftMargin: 3; Layout.rightMargin: 1
                        spacing: 8
                        PkText { text: ac.modelData.name; font.weight: Font.Bold; font.pixelSize: 13; Layout.maximumWidth: 130 }
                        PkText {
                            Layout.fillWidth: true
                            text: ac.status !== "" ? ac.status : ac.modelData.tierLabel
                            color: ac.status !== "" ? p.bar.colWarning : Pk.dim; font.pixelSize: Pk.fsSmall
                        }
                        Rectangle {
                            visible: ac.live
                            implicitWidth: act.implicitWidth + 18; implicitHeight: 20; radius: 10
                            color: Pk.text
                            PkText { id: act; anchors.centerIn: parent; text: "ACTIVE"; color: Pk.bg; font.pixelSize: 9; font.weight: Font.Bold; font.letterSpacing: 0.6 }
                        }
                    }
                    Repeater {
                        model: ac.limits.length
                        delegate: PkMeter {
                            required property int index
                            readonly property var row: ac.limits[index] || ({ title: "", percent: 0 })
                            readonly property real resets: p.bar.agentResetMs(row)
                            Layout.leftMargin: 3; Layout.rightMargin: 3
                            Layout.topMargin: 3
                            label: row.title
                            value: row.percent
                            pace: p.bar.agentLimitPace(row)
                            hot: row.percent >= 0.9
                            sub: resets > 0 ? p.bar.agentFmtDuration(resets) : ""
                        }
                    }
                    PkNote {
                        Layout.leftMargin: 3
                        maximumLineCount: 8
                        text: ac.cmd === "" ? ac.help : ac.help.replace("`" + ac.cmd + "`", "the command below")
                    }
                    Rectangle {
                        id: cmdRow
                        visible: ac.cmd !== ""
                        property bool done: false
                        Timer { id: cmdOff; interval: 1500; onTriggered: cmdRow.done = false }
                        Layout.fillWidth: true
                        implicitHeight: Math.max(44, cmdText.implicitHeight + 18)
                        radius: 13; color: Pk.bg
                        PkText {
                            id: cmdText
                            anchors { left: parent.left; leftMargin: 12; right: cmdChip.left; rightMargin: 8; verticalCenter: parent.verticalCenter }
                            text: ac.cmd; wrapMode: Text.Wrap; font.pixelSize: Pk.fsTiny
                        }
                        Rectangle {
                            id: cmdChip
                            anchors { right: parent.right; rightMargin: 8; verticalCenter: parent.verticalCenter }
                            width: 28; height: 28; radius: 14
                            color: cmdRow.done ? Pk.text : cmdHover.hovered ? Pk.hover : Pk.raised
                            PkText { anchors.centerIn: parent; text: Pk.g(cmdRow.done ? 0xf012c : 0xf018f); color: cmdRow.done ? Pk.bg : Pk.text }
                        }
                        HoverHandler { id: cmdHover; cursorShape: Qt.PointingHandCursor }
                        TapHandler { onTapped: { Pk.copy(ac.cmd); cmdRow.done = true; cmdOff.restart() } }
                    }
                }
            }
        }

        PkWell {
            id: tk
            readonly property var rows: p.bar.agentModelRows(p.agent)
            readonly property var cols: [Pk.text, Theme.alpha(Pk.text, 0.66), Theme.alpha(Pk.text, 0.42), Theme.alpha(Pk.text, 0.24)]
            visible: rows.length > 0
            implicitHeight: 148
            PkText { x: 15; y: 11; text: "Tokens by model"; font.weight: Font.Bold }
            PkDonut {
                x: 14; y: 36
                values: tk.rows.map(r => r.total)
                colors: tk.cols
            }
            ColumnLayout {
                anchors { left: parent.left; leftMargin: 134; right: parent.right; rightMargin: 15 }
                y: 88 - height / 2
                spacing: 8
                Repeater {
                    model: tk.rows
                    delegate: RowLayout {
                        required property var modelData
                        required property int index
                        Layout.fillWidth: true
                        spacing: 8
                        Rectangle { implicitWidth: 8; implicitHeight: 8; radius: 4; color: tk.cols[parent.index] }
                        PkText { Layout.fillWidth: true; text: parent.modelData.name; font.pixelSize: Pk.fsSmall }
                        PkText { text: p.bar.agentFmtTokens(parent.modelData.total); font.pixelSize: Pk.fsSmall; font.weight: Font.Bold }
                    }
                }
            }
        }
        NumberAnimation { id: fadeUp; target: pages; property: "soft"; from: 0; to: 1; duration: 320; easing.type: Easing.OutCubic }
        Connections { target: p.bar; function onAgentIndexChanged() { fadeUp.restart() } }
    }
    PkAlert { text: p.bar.agentsError }
}
