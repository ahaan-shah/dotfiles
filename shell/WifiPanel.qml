import QtQuick
import QtQuick.Layouts

PkPanel {
    id: p
    title: "Wi-Fi"
    glyph: bar.wifiIcon(bar.wifiSignal)
    sub: !bar.wifiEnabled ? "Off" : bar.wifiScanning ? "Scanning…" : bar.wifiConnected ? bar.wifiSsid : "Not connected"
    hasSwitch: true
    checked: bar.wifiEnabled
    onToggled: (v) => bar.wifiSetEnabled(v)
    // The round icon is the old gear: impala, for what this does not cover.
    glyphButton: true
    onGlyphClicked: { bar.netVisible = false; bar.runOnCurrentWorkspace("kitty --title impala zsh -i -c impala") }

    property bool listMode: false
    // Unsaved networks stay off the map until a scan this opening, then stay
    // on it: gating them on a RUNNING scan, as the old list did, would take a
    // network away the moment Stop was pressed to look at it.
    property bool scanned: false
    Connections {
        target: p.bar
        function onWifiScanningChanged() { if (p.bar.wifiScanning) p.scanned = true }
        function onNetVisibleChanged() { if (!p.bar.netVisible) { p.scanned = false; p.listMode = false; radar.forget() } }
    }
    readonly property var nets: bar.wifiNets.filter(n => n.known || n.active || p.scanned
                                    || n.ssid === bar.wifiBusySsid || n.ssid === bar.wifiPromptSsid)

    // A rejected password reopens the prompt on its network, so that wins.
    readonly property string selSsid: bar.wifiPromptSsid !== "" ? bar.wifiPromptSsid : bar.wifiMenuSsid
    readonly property bool prompting: selSsid !== "" && bar.wifiPromptSsid === selSsid
    // A network being connected to can drop out of the scan for a moment; the
    // card it is being driven from must not go with it.
    // The last one stays while its card closes.
    property string lastSsid: ""
    onSelSsidChanged: if (selSsid !== "") lastSsid = selSsid
    readonly property string cardSsid: selSsid !== "" ? selSsid : lastSsid
    readonly property var sel: cardSsid === "" ? null
        : bar.wifiNets.find(n => n.ssid === cardSsid)
          || ({ ssid: cardSsid, signal: 0, secure: true, sec: "", band: "", active: false, known: bar.wifiIsKnown(cardSsid) })
    function pick(ssid) {
        const again = selSsid === ssid
        clear()
        if (!again) bar.wifiMenuSsid = ssid
    }
    function clear() {
        bar.wifiMenuSsid = ""; bar.wifiPwSsid = ""; bar.wifiPwText = ""
        bar.wifiPromptSsid = ""; bar.wifiPromptError = ""; bar.wifiPromptText = ""
    }
    function ask(ssid) {
        bar.wifiMenuSsid = ssid
        bar.wifiPromptError = ""; bar.wifiPromptText = ""; bar.wifiPromptSsid = ssid
    }
    function act(id) {
        const n = p.sel
        if (!n) return
        if (id === "disconnect") bar.wifiDisconnect()
        else if (id === "forget") bar.wifiForget(n.ssid)
        else if (id === "password") bar.wifiTogglePassword(n.ssid)
        else if (id === "cancel") { const s = n.ssid; clear(); bar.wifiMenuSsid = s }
        else if (id === "connect") {
            if (p.prompting) { if (bar.wifiPromptText !== "") bar.wifiConnect(n.ssid, bar.wifiPromptText); else bar.wifiPromptError = "Type the password first" }
            // A saved profile already holds the key; only a new one is asked for.
            else if (n.secure && !n.known) ask(n.ssid)
            else bar.wifiConnect(n.ssid, "")
        }
    }
    // Kb/s under one megabit: an idle link moves 10-40 Kb/s, which as Mb/s was
    // a constant 0.0 and looked broken.
    function rate(b) {
        const k = b * 8 / 1e3
        return k < 1000 ? [k.toFixed(0), "Kb/s"] : [(k / 1000).toFixed(k < 10000 ? 1 : 0), "Mb/s"]
    }
    readonly property var down: rate(bar.wifiRxRate)
    readonly property var up: rate(bar.wifiTxRate)

    PkReveal {
        shown: !p.bar.wifiEnabled
        PkNote { text: "Wi-Fi is turned off"; horizontalAlignment: Text.AlignHCenter }
    }
    PkAlert {
        text: p.bar.wifiPromptSsid === "" ? p.bar.wifiError : ""
        dismissable: true; onDismissed: p.bar.wifiError = ""
    }

    PkReveal {
        shown: p.bar.wifiEnabled && p.bar.wifiConnected
        PkWell {
            implicitHeight: 44
            radius: 22
            RowLayout {
                anchors { fill: parent; leftMargin: 18; rightMargin: 18 }
                component Stat: RowLayout {
                    property string n
                    property string u
                    Layout.fillWidth: false
                    spacing: 5
                    PkText { text: parent.n; font.pixelSize: 17; font.weight: Font.Bold; Layout.alignment: Qt.AlignBaseline }
                    PkText { text: parent.u; color: Pk.dim; font.pixelSize: Pk.fsTiny; Layout.alignment: Qt.AlignBaseline }
                }
                Stat { n: p.bar.wifiPing !== "" ? p.bar.wifiPing : "—"; u: "ms" }
                Item { Layout.fillWidth: true }
                Stat { n: p.down[0]; u: p.down[1] + " down" }
                Item { Layout.fillWidth: true }
                Stat { n: p.up[0]; u: p.up[1] + " up" }
            }
        }
    }
    // Map and list share one well. `m` is how far it is toward the list: the
    // well takes each height between, and one fades under the other.
    PkReveal {
        shown: p.bar.wifiEnabled
        fluid: false
        PkWell {
            id: stage
            property real m: p.listMode ? 1 : 0
            Behavior on m { enabled: p.bar.netVisible; NumberAnimation { duration: 320; easing.type: Easing.InOutCubic } }
            property real listH: Math.min(262, Math.max(38, rows.implicitHeight))
            Behavior on listH { enabled: p.bar.netVisible; NumberAnimation { duration: Pk.motionSize; easing.type: Easing.InOutCubic } }
            radius: 19
            implicitHeight: radar.implicitHeight + (listH - radar.implicitHeight) * m
            clip: m > 0 && m < 1
            PkRadar {
                id: radar
                width: parent.width; height: implicitHeight
                color: "transparent"
                // Each is gone by two thirds of the way, so the two are never
                // both legible on top of each other.
                opacity: Math.max(0, 1 - stage.m * 1.6)
                visible: opacity > 0
                scale: 1 - 0.06 * stage.m
                nets: p.nets
                selected: p.selSsid
                scanning: p.bar.wifiScanning
                onClicked: (ssid) => p.pick(ssid)
            }
            Flickable {
                anchors.fill: parent
                opacity: Math.max(0, stage.m * 1.6 - 0.6)
                visible: opacity > 0
                contentHeight: rows.implicitHeight
                clip: contentHeight > height
                boundsBehavior: Flickable.StopAtBounds
                PkList {
                    id: rows
                    width: parent.width
                    Repeater {
                        model: p.nets.length     // by count: the poll replaces every object
                        delegate: PkRow {
                            required property int index
                            readonly property var net: p.nets[index] || ({ ssid: "", signal: 0, active: false, known: false, secure: false })
                            glyph: p.bar.wifiIcon(net.signal)
                            label: net.ssid
                            active: net.active
                            busy: p.bar.wifiBusySsid === net.ssid
                            trail: net.active ? "Connected" : net.known ? "Saved" : ""
                            trailGlyph: net.active ? Pk.g(0xf012c) : net.secure ? p.bar.g.lock : ""
                            onClicked: p.pick(net.ssid)
                        }
                    }
                }
            }
        }
    }

    PkReveal {
        shown: p.bar.wifiEnabled && p.selSsid !== ""
        fluid: false
        PkDetails {
            glyph: p.bar.wifiIcon(p.sel ? p.sel.signal : 0)
            title: p.sel ? p.sel.ssid : ""
            sub: !p.sel ? "" : [p.sel.active ? "Connected" : p.sel.known ? "Saved" : "", p.sel.sec || (p.sel.secure ? "Secured" : "Open"), p.sel.band].filter(s => s).join(" · ")
            facts: !p.sel ? [] : !p.sel.active ? [["Signal", p.sel.signal + "%"]]
                 : [["Signal", p.sel.signal + "%"],
                    ["Link", p.bar.wifiRate.replace(/ ?Mbit\/s/, "M") || "—"],
                    ["Loss", p.bar.wifiLoss !== "" ? p.bar.wifiLoss + "%" : "—"],
                    ["Down", p.bar.fmtBytes(p.bar.wifiRxTotal)],
                    ["Up", p.bar.fmtBytes(p.bar.wifiTxTotal)]]
            rows: {
                if (!p.sel) return []
                const r = []
                if (p.sel.active) {
                    if (p.bar.wifiIp !== "") r.push(["IP address", p.bar.wifiIp])
                    if (p.bar.wifiGw !== "") r.push(["Gateway", p.bar.wifiGw])
                    if (p.bar.wifiIface !== "") r.push(["Interface", p.bar.wifiIface])
                }
                if (p.bar.wifiPwSsid === p.sel.ssid && p.bar.wifiPwText !== "") r.push(["Password", p.bar.wifiPwText])
                return r
            }
            busyAction: p.sel && p.bar.wifiBusySsid === p.sel.ssid ? (p.sel.active ? "disconnect" : "connect") : ""
            actions: {
                const n = p.sel
                if (!n) return []
                const off = { id: "disconnect", glyph: Pk.g(0xf0338), label: "Disconnect", kind: "primary" }
                const on = { id: "connect", glyph: Pk.g(0xf0337), label: "Connect", kind: "primary" }
                if (p.prompting) return [on, { id: "cancel", glyph: Pk.g(0xf0156), label: "Cancel" }]
                if (!n.known) return [n.active ? off : on]
                return [n.active ? off : on,
                        { id: "password", glyph: Pk.g(0xf0208), label: p.bar.wifiPwSsid === n.ssid ? "Hide" : "Password" },
                        { id: "forget", glyph: Pk.g(0xf0a7a), label: "Forget", kind: "danger" }]
            }
            onAct: (id) => p.act(id)
            onClosed: p.clear()

            PkReveal {
                shown: p.prompting
                gap: 6
                PkField {
                    secret: true
                    bad: p.bar.wifiPromptError !== ""
                    placeholder: "Password for " + p.cardSsid
                    value: p.bar.wifiPromptText
                    onEdited: (t) => { p.bar.wifiPromptText = t; p.bar.wifiPromptError = "" }
                    onAccepted: p.act("connect")
                    onEscaped: p.act("cancel")
                }
            }
            PkAlert { gap: 6; text: p.prompting ? p.bar.wifiPromptError : "" }
        }
    }
    PkReveal {
        shown: p.bar.wifiEnabled && p.selSsid === ""
        PkSeg {
            items: [{ label: p.bar.wifiScanning ? "Stop" : "Scan" }, { label: p.listMode ? "Map" : "List" }]
            current: p.bar.wifiScanning ? 0 : -1
            onPicked: (i) => { if (i === 0) p.bar.wifiSetScanning(!p.bar.wifiScanning); else p.listMode = !p.listMode }
        }
    }
}
