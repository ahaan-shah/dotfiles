import QtQuick
import QtQuick.Layouts

PkPanel {
    id: p
    title: "Wi-Fi"
    glyph: bar.wifiIcon(bar.wifiSignal)
    sub: !bar.wifiEnabled ? "Off" : bar.wifiBusySsid !== "" && bar.wifiBusySsid !== bar.wifiSsid ? "Connecting to " + bar.wifiBusySsid + "…"
       : bar.wifiLinkingSsid !== "" ? "Connecting to " + bar.wifiLinkingSsid + "…"
       : bar.wifiScanning ? "Scanning…" : bar.wifiConnected ? bar.wifiSsid : "Not connected"
    hasSwitch: true
    checked: bar.wifiEnabled
    onToggled: (v) => bar.wifiSetEnabled(v)
    // The round icon is the old gear: impala, for what this does not cover.
    glyphButton: true
    onGlyphClicked: { bar.netVisible = false; bar.runOnCurrentWorkspace("kitty --title impala zsh -i -c impala") }

    property bool listMode: false
    // Every network in range, saved or not. Unsaved ones used to wait for a
    // press of Scan, and Ahaan read that as the panel not finding networks
    // that impala listed (2026-12-11). The panel scans once on opening
    // instead (Bar.qml, onNetVisibleChanged).
    Connections {
        target: p.bar
        function onNetVisibleChanged() { if (!p.bar.netVisible) { p.listMode = false; radar.forget() } }
    }
    readonly property var nets: bar.wifiNets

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
        else if (id === "signin") bar.wifiOpenPortal()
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
    // A captive portal: the college/hotel login page. Only shown when NM says
    // so ("portal"), or says the link has no internet ("limited"), which is
    // how a portal that also blocks DNS until login reads. Opening the page
    // when neither is true is still one click away: Sign in on the connected
    // network's card below, for a portal NM did not catch.
    PkReveal {
        shown: p.bar.wifiEnabled && p.bar.wifiNeedsLogin
        Rectangle {
            id: portal
            readonly property bool sure: p.bar.wifiConnectivity === "portal"
            Layout.fillWidth: true
            implicitHeight: Math.max(56, portalLines.implicitHeight + 20)
            radius: Pk.wellRadius
            color: Qt.tint(Pk.bg, Theme.alpha(Pk.accent, 0.13))
            border.width: Pk.edgeW
            border.color: Qt.tint(Pk.bg, Theme.alpha(Pk.accent, 0.42))
            RowLayout {
                anchors { fill: parent; leftMargin: 10; rightMargin: 10 }
                spacing: 11
                Rectangle {
                    implicitWidth: 32; implicitHeight: 32; radius: 16
                    color: Pk.accent
                    // nf-md-web
                    PkText { anchors.centerIn: parent; text: Pk.g(0xf059f); color: Pk.bg; font.pixelSize: 16 }
                }
                ColumnLayout {
                    id: portalLines
                    Layout.fillWidth: true
                    spacing: 1
                    PkText {
                        Layout.fillWidth: true
                        text: portal.sure ? "Sign-in required" : "No internet"
                        font.weight: Font.Bold; elide: Text.ElideRight
                    }
                    PkText {
                        Layout.fillWidth: true
                        text: portal.sure ? p.bar.wifiSsid + " wants you to log in"
                                          : "This network may want a log-in"
                        color: Pk.dim; font.pixelSize: Pk.fsSmall; elide: Text.ElideRight
                    }
                }
                Rectangle {
                    implicitWidth: signLabel.implicitWidth + 26; implicitHeight: 32; radius: 16
                    color: signHover.hovered ? Theme.alpha(Pk.text, 0.88) : Pk.text
                    Behavior on color { ColorAnimation { duration: Pk.motionHover } }
                    PkText { id: signLabel; anchors.centerIn: parent; text: "Sign in"; color: Pk.bg
                             font.pixelSize: Pk.fsSmall; font.weight: Font.Bold }
                    HoverHandler { id: signHover; cursorShape: Qt.PointingHandCursor }
                    TapHandler { onTapped: p.bar.wifiOpenPortal() }
                }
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
                // Sign in opens the network's login page (bar.wifiOpenPortal).
                // It takes Password's place on an open network, which has no
                // password to show and is what nearly every portal is; on a
                // secured one only while NM says a login is pending, so the
                // card never grows past three buttons.
                const signin = { id: "signin", glyph: Pk.g(0xf059f), label: "Sign in" }
                const wantsSignin = n.active && (!n.secure || p.bar.wifiNeedsLogin)
                if (!n.known) return wantsSignin ? [off, signin] : [n.active ? off : on]
                return [n.active ? off : on,
                        wantsSignin ? signin
                            : { id: "password", glyph: Pk.g(0xf0208), label: p.bar.wifiPwSsid === n.ssid ? "Hide" : "Password" },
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
