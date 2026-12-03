import QtQuick
import QtQuick.Layouts

PkPanel {
    id: p
    title: "Bluetooth"
    glyph: !bar.btOn ? bar.g.btOff : bar.btConnectedCount > 0 ? bar.g.btConn : bar.g.bt
    sub: !bar.btAdapter ? "No adapter found" : !bar.btOn ? "Off" : bar.btScanning ? "Scanning…"
       : bar.btConnectedCount > 0 ? bar.btConnectedCount + " connected" : "Nothing connected"
    hasSwitch: !!bar.btAdapter
    checked: bar.btOn
    onToggled: (v) => { if (bar.btAdapter) bar.btAdapter.enabled = v }
    glyphButton: true                    // bluetui, the old gear
    onGlyphClicked: { bar.btVisible = false; bar.runOnCurrentWorkspace("kitty --title bluetui zsh -i -c bluetui") }

    property string newName: ""
    // The last one stays while its card closes.
    property string lastPath: ""
    readonly property string selPath: bar.btMenuPath
    onSelPathChanged: if (selPath !== "") lastPath = selPath
    readonly property var sel: bar.btAllDevices.find(d => d.dbusPath === (selPath || lastPath)) || null
    readonly property bool opened: selPath !== "" && sel !== null
    readonly property bool renaming: sel !== null && bar.btRenamePath === sel.dbusPath
    function pick(path) {
        bar.btRenamePath = ""
        bar.btMenuPath = bar.btMenuPath === path ? "" : path
    }
    function saveName() { const d = p.sel, keep = bar.btMenuPath; bar.btRename(d, p.newName); bar.btMenuPath = keep }
    function act(id) {
        const d = p.sel
        if (!d) return
        if (id === "tap") bar.btTap(d)
        else if (id === "rename") { p.newName = bar.btLabel(d); bar.btRenamePath = d.dbusPath; nameField.selectAll() }
        else if (id === "save") saveName()
        else if (id === "cancel") bar.btRenamePath = ""
        else if (id === "forget") bar.btUnpair(d)
    }
    function low(d) { return d.batteryAvailable && d.battery <= 0.2 }

    PkReveal {
        shown: !p.bar.btOn
        PkNote {
            horizontalAlignment: Text.AlignHCenter
            text: p.bar.btAdapter ? "Bluetooth is turned off" : "No Bluetooth adapter found"
        }
    }
    PkAlert { text: p.bar.btError; dismissable: true; onDismissed: p.bar.btError = "" }

    PkReveal {
        shown: p.bar.btOn
        PkHub {
            selected: p.bar.btMenuPath
            nodes: p.bar.btPaired.map(d => ({
                id: d.dbusPath, glyph: p.bar.btIcon(d), name: p.bar.btLabel(d), on: d.connected,
                sub: p.bar.btIsBusy(d) ? p.bar.btStateLabel(d) || "…" : d.connected
                     ? (d.batteryAvailable ? Math.round(d.battery * 100) + "%" : "connected") : "saved",
                ring: d.connected && d.batteryAvailable ? d.battery : -1, low: d.connected && p.low(d),
                busy: p.bar.btIsBusy(d), dot: false }))
            onClicked: (id) => p.pick(id)
        }
    }
    PkReveal {
        shown: p.bar.btOn && (p.bar.btScanning || p.bar.btAvailable.length > 0)
        PkWell {
            radius: 19
            implicitHeight: Math.min(38 * 4 + 12, Math.max(38, found.implicitHeight))
            Flickable {
                anchors.fill: parent
                contentHeight: found.implicitHeight
                clip: contentHeight > height
                boundsBehavior: Flickable.StopAtBounds
                PkList {
                    id: found
                    width: parent.width
                    Repeater {
                        model: p.bar.btAvailable
                        delegate: PkRow {
                            required property var modelData
                            glyph: p.bar.btIcon(modelData)
                            label: p.bar.btLabel(modelData)
                            busy: !!p.bar.btIsBusy(modelData)
                            trail: busy ? "" : "Pair"
                            onClicked: p.bar.btTap(modelData)
                        }
                    }
                    PkNote {
                        visible: p.bar.btAvailable.length === 0
                        Layout.topMargin: 11
                        text: "Looking for devices…"; horizontalAlignment: Text.AlignHCenter
                    }
                }
            }
        }
    }
    PkReveal {
        shown: p.bar.btOn && p.opened
        fluid: false
        PkDetails {
            glyph: p.bar.btIcon(p.sel)
            title: p.bar.btLabel(p.sel)
            sub: p.sel && p.sel.deviceName && p.sel.deviceName !== title ? p.sel.deviceName : ""
            facts: !p.sel ? [] : [["Status", p.bar.btStateLabel(p.sel) || "Not paired"]]
                .concat(p.sel.batteryAvailable ? [["Battery", Math.round(p.sel.battery * 100) + "%"]] : [])
                .concat([["Trusted", p.sel.trusted ? "Yes" : "No"]])
            rows: p.sel ? [["Address", p.sel.address]] : []
            busyAction: p.sel && p.bar.btIsBusy(p.sel) ? "tap" : ""
            actions: !p.sel ? [] : p.renaming
                ? [{ id: "save", glyph: Pk.g(0xf012c), label: "Save", kind: "primary" },
                   { id: "cancel", glyph: Pk.g(0xf0156), label: "Cancel" }]
                : [{ id: "tap", kind: "primary",
                     glyph: Pk.g(p.sel.connected ? 0xf0338 : 0xf0337), label: p.sel.connected ? "Disconnect" : "Connect" },
                   { id: "rename", glyph: Pk.g(0xf03eb), label: "Rename" },
                   { id: "forget", glyph: Pk.g(0xf0a7a), label: "Forget", kind: "danger" }]
            onAct: (id) => p.act(id)
            onClosed: { p.bar.btMenuPath = ""; p.bar.btRenamePath = "" }
            PkReveal {
                shown: p.renaming
                gap: 6
                PkField {
                    id: nameField
                    placeholder: "Name"
                    value: p.newName
                    onEdited: (t) => p.newName = t
                    onAccepted: p.saveName()
                    onEscaped: p.bar.btRenamePath = ""
                }
            }
        }
    }
    PkReveal {
        shown: p.bar.btOn && !p.opened
        PkSeg {
            items: [{ label: p.bar.btScanning ? "Stop scanning" : "Scan for devices" }]
            current: p.bar.btScanning ? 0 : -1
            onPicked: p.bar.btSetScanning(!p.bar.btScanning)
        }
    }
}
