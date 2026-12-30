import QtQuick
import QtQuick.Layouts

// State and every command live in TailscaleState.qml.
PkPanel {
    id: p
    readonly property bool up: TailscaleState.backend === "Running"
    readonly property int online: TailscaleState.peers.filter(x => TailscaleState.reachable(x)).length
    title: "Tailscale"
    glyph: bar.g.vpn
    sub: TailscaleState.backend === "missing" ? "Not installed"
       : TailscaleState.backend === "down" ? "Not running"
       : TailscaleState.backend === "NeedsLogin" ? "Logged out"
       : TailscaleState.backend === "Stopped" ? "Off"
       : TailscaleState.backend === "" ? "Reading…"
       : !up ? TailscaleState.backend + "…"
       : online + " of " + TailscaleState.peers.length + " online"
    readonly property bool down: TailscaleState.backend === "down"
    hasSwitch: !down && TailscaleState.backend !== "missing"
    checked: TailscaleState.on
    switchBusy: TailscaleState.busy
    onToggled: (v) => TailscaleState.setOn(v)

    property bool exitOpen: false
    Connections {
        target: TailscaleState
        function onOpenChanged() { if (!TailscaleState.open) p.exitOpen = false }
        // Closed for the browser: the catcher would eat the first click on it.
        function onLoginOpened() { p.bar.tsVisible = false }
    }

    readonly property string selId: TailscaleState.menuId
    // The last one stays while its card closes.
    property string lastId: ""
    onSelIdChanged: if (selId !== "") lastId = selId
    readonly property string cardId: selId !== "" ? selId : lastId
    readonly property bool self: cardId === "self"
    readonly property var dev: self ? null : TailscaleState.byId[cardId] || null
    readonly property var exit: dev ? TailscaleState.exits.find(e => e.id === dev.id) || null : null
    readonly property var current: TailscaleState.exits.find(e => e.isExit) || null
    function icon(d) {
        return d.os === "iOS" || d.os === "android" ? bar.g.phone : d.os === "macOS" ? bar.g.laptop
             : d.os === "linux" ? Pk.g(0xf048b) : bar.g.monitor
    }
    function act(id) {
        const d = p.dev
        if (!d) return
        if (id === "ping") TailscaleState.probe([d.ip])
        else if (id === "exit") TailscaleState.setExit(p.exit && p.exit.isExit ? "" : d.ip)
        else if (id === "send") {
            // Closed first: the catcher would cover the picker.
            bar.tsVisible = false
            bar.run("setsid " + bar.shq(bar.sideScriptDir + "/taildrop.sh") + " send "
                    + bar.shq(d.ip) + " " + bar.shq(d.name) + " </dev/null >/dev/null 2>&1 &")
        }
    }

    PkReveal {
        shown: p.down || TailscaleState.backend === "NeedsLogin"
        PkSeg {
            items: [{ label: TailscaleState.loggingIn ? "One moment…" : p.down ? "Set up Tailscale" : "Log in with the browser" }]
            current: 0
            onPicked: TailscaleState.login()
        }
    }
    PkReveal {
        shown: TailscaleState.backend === "missing"
        PkNote { text: "Install the tailscale package first"; horizontalAlignment: Text.AlignHCenter }
    }
    PkAlert {
        text: TailscaleState.error || TailscaleState.health
        dismissable: TailscaleState.error !== ""     // health is tailscaled's, and stays until it is fixed
        onDismissed: TailscaleState.error = ""
    }

    PkReveal {
        shown: p.up
        PkHub {
            centerName: TailscaleState.selfName
            centerId: "self"
            selected: p.selId
            nodes: TailscaleState.peers.map(d => {
                const s = TailscaleState.state(d)
                return { id: d.id, glyph: p.icon(d), name: d.name, on: s === "online", dot: s === "online", ring: -1, low: false,
                         sub: s === "online" ? TailscaleState.latency(d) || "online" : s === "checking" ? "checking…" : "offline" }
            })
            onClicked: (id) => {
                if (id === "self") TailscaleState.menuId = p.selId === "self" ? "" : "self"
                else if (TailscaleState.byId[id]) TailscaleState.tap(TailscaleState.byId[id])
            }
        }
    }
    PkReveal {
        shown: p.up && TailscaleState.peers.length === 0
        PkNote { text: "No other devices"; horizontalAlignment: Text.AlignHCenter }
    }

    PkReveal {
        shown: p.up && p.selId !== "" && (p.self || p.dev !== null)
        fluid: false
        PkDetails {
            glyph: p.self ? p.bar.g.laptop : p.dev ? p.icon(p.dev) : ""
            title: p.self ? TailscaleState.selfName : p.dev ? p.dev.name : ""
            sub: p.self ? "This machine" : p.dev && p.dev.os ? TailscaleState.os(p.dev) : ""
            facts: {
                const d = p.dev
                if (!d) return []
                const s = TailscaleState.state(d), f = [["Status", { online: "Online", checking: "Checking…", offline: "Offline" }[s]]]
                const r = TailscaleState.route(d), l = TailscaleState.latency(d)
                if (r !== "") f.push(["Route", r])
                if (l !== "") f.push(["Ping", l])
                f.push(["Seen", s === "online" ? "Now" : TailscaleState.seen(d) || "—"])
                return f
            }
            rows: {
                const d = p.self ? { ip: TailscaleState.selfIp, ip6: TailscaleState.selfIp6, dns: TailscaleState.selfDns } : p.dev
                if (!d) return []
                return [["IPv4", d.ip], ["IPv6", d.ip6], ["Name", d.dns]].filter(x => x[1])
            }
            actions: {
                const d = p.dev
                if (!d) return []
                const a = []
                if (d.canSend) a.push({ id: "send", glyph: Pk.g(0xf048a), label: "Send file", kind: "primary" })
                a.push({ id: "ping", glyph: Pk.g(0xf0430), label: "Ping" })
                if (p.exit) a.push({ id: "exit", glyph: Pk.g(0xf0206), label: p.exit.isExit ? "Stop exit" : "Use as exit" })
                return a
            }
            busyAction: p.dev && TailscaleState.waiting[p.dev.ip] ? "ping" : ""
            onAct: (id) => p.act(id)
            onClosed: TailscaleState.menuId = ""
        }
    }
    PkReveal {
        shown: p.up && p.exitOpen && TailscaleState.exits.length > 0
        PkWell {
            radius: 19
            implicitHeight: Math.min(38 * 5 + 16, exits.implicitHeight)
            Flickable {
                anchors.fill: parent
                contentHeight: exits.implicitHeight
                clip: contentHeight > height
                boundsBehavior: Flickable.StopAtBounds
                PkList {
                    id: exits
                    width: parent.width
                    PkRow {
                        glyph: p.bar.g.vpn; label: "None"; active: !p.current
                        trailGlyph: active ? Pk.g(0xf012c) : ""
                        onClicked: TailscaleState.setExit("")
                    }
                    Repeater {
                        model: TailscaleState.exits
                        delegate: PkRow {
                            required property var modelData
                            glyph: p.bar.g.vpn; label: modelData.name; active: modelData.isExit
                            trail: modelData.online ? "" : "offline"
                            trailGlyph: active ? Pk.g(0xf012c) : ""
                            onClicked: TailscaleState.setExit(modelData.ip)
                        }
                    }
                }
            }
        }
    }
    // What this machine shares, and who is on it (TailscaleState, "Shared from
    // this PC").
    PkReveal {
        shown: p.up && p.selId === "" && TailscaleState.shares.length > 0
        spacing: 3
        PkText { Layout.leftMargin: 6; Layout.bottomMargin: 2; text: "Shared from this PC"; color: Pk.dim; font.pixelSize: Pk.fsSmall }
        Repeater {
            model: TailscaleState.shares.length      // by count: a poll must not rebuild a row mid-press
            delegate: Rectangle {
                id: sh
                required property int index
                readonly property var o: TailscaleState.shares[index] || ({ key: "", name: "", icon: 0, who: [], on: false, fixed: true })
                readonly property bool tail: index === TailscaleState.shares.length - 1
                Layout.fillWidth: true
                implicitHeight: 46
                color: Pk.well
                topLeftRadius: index === 0 ? Pk.wellRadius : 6; topRightRadius: topLeftRadius
                bottomLeftRadius: tail ? Pk.wellRadius : 6; bottomRightRadius: bottomLeftRadius
                RowLayout {
                    anchors { fill: parent; leftMargin: 17; rightMargin: 14 }
                    spacing: 12
                    PkText { text: Pk.g(sh.o.icon); font.pixelSize: 15; color: TailscaleState.shareOn(sh.o) ? Pk.text : Pk.dim
                             Layout.preferredWidth: 18; horizontalAlignment: Text.AlignHCenter }
                    ColumnLayout {
                        Layout.fillWidth: true
                        spacing: 1
                        PkText { Layout.fillWidth: true; text: sh.o.name }
                        PkText { Layout.fillWidth: true; text: TailscaleState.shareSub(sh.o); font.pixelSize: Pk.fsSmall
                                 color: sh.o.open ? Pk.danger : Pk.dim }
                    }
                    PkSwitch {
                        visible: !sh.o.fixed
                        checked: TailscaleState.shareOn(sh.o)
                        opacity: TailscaleState.busy ? 0.6 : 1
                        onToggled: (v) => TailscaleState.setShare(sh.o, v)
                    }
                }
            }
        }
    }
    PkReveal {
        shown: p.up && p.selId === ""
        PkSeg {
            readonly property bool hasExits: TailscaleState.exits.length > 0
            items: (hasExits ? [{ label: p.current ? "Exit: " + p.current.name : "Exit node" }] : []).concat([{ label: "Receive" }])
            current: p.exitOpen && hasExits ? 0 : -1
            onPicked: (i) => {
                if (hasExits && i === 0) p.exitOpen = !p.exitOpen
                // Files other devices sent wait in tailscaled's inbox; this moves
                // them to Downloads.
                else p.bar.run("setsid " + p.bar.shq(p.bar.sideScriptDir + "/taildrop.sh") + " receive </dev/null >/dev/null 2>&1 &")
            }
        }
    }
}
