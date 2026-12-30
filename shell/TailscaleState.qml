pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io

// What the bar's Tailscale dropdown shows and does (Bar.qml, "TAILSCALE
// PANEL"), all through the `tailscale` CLI. No sudo anywhere: the daemon's
// OperatorUser pref is this user, which login() sees to. Polled only while the
// panel is open, or while a login is waiting for its page.
Singleton {
    id: root

    property bool open: false
    // Nothing is kept across a close: the first read asks everyone again.
    onOpenChanged: {
        menuId = ""; error = ""; copied = ""
        pings = ({}); _flag = ({}); _tries = ({}); _queue = []; waiting = ({}); links = ({})
    }

    // BackendState: Running | Stopped | NeedsLogin | Starting | ...;
    // "" until the first read, "down" when tailscaled does not answer,
    // "missing" when the package is not there.
    property string backend: ""
    property string selfName: ""
    property string selfIp: ""
    property string selfIp6: ""
    property string selfDns: ""
    property string authUrl: ""
    property string health: ""
    property string error: ""
    property string menuId: ""       // device whose actions are showing
    property var pings: ({})         // device ip -> { ms, direct }, or null: no reply
    property var waiting: ({})       // device ip -> true while a ping is out
    property var _flag: ({})         // device ip -> the Online flag last read
    property var _tries: ({})
    property string copied: ""
    property var peers: []
    // The rows' model is ids alone, so a device whose route or flag moves
    // updates its row in place. With `peers` as the model each such change
    // rebuilt the row, and the beacon started over before it ever fired.
    property var peerIds: []
    property var byId: ({})
    property var exits: []

    // The switch moves on the press and is held there until the daemon agrees
    // or the action fails; a poll that started earlier must not flip it back.
    property int want: -1            // -1 none, 0 off, 1 on
    readonly property bool on: want >= 0 ? want === 1 : backend === "Running"
    readonly property bool busy: act.running

    // A status read costs 8 ms. Every 3 s was a wait you could see.
    Timer { interval: 1000; running: root.open || root.loggingIn; repeat: true; triggeredOnStart: true; onTriggered: root.refresh() }
    function refresh() {
        if (!status.running) status.running = true
        if (root.open && root.backend === "Running" && !shareRead.running) shareRead.running = true
    }

    Process {
        id: status
        command: ["sh", "-c", "command -v tailscale >/dev/null || { echo missing; exit; }; exec timeout 5 tailscale status --json"]
        stdout: StdioCollector { onStreamFinished: root.read(this.text) }
    }

    // Reassigning a model rebuilds its delegates (hover, expansion), so a list
    // is replaced only when something shown changed. Byte counters are left out.
    function setList(key, val) {
        if (JSON.stringify(root[key]) !== JSON.stringify(val)) root[key] = val
    }

    function read(text) {
        let s
        try { s = JSON.parse(text) } catch (e) {
            root.backend = text.trim() === "missing" ? "missing" : "down"
            root.authUrl = ""; root.health = ""      // a stopped daemon's URL is a dead one
            setList("peers", []); setList("peerIds", []); setList("exits", [])
            return
        }
        root.backend = s.BackendState || "down"
        if (root.want >= 0 && (root.backend === "Running") === (root.want === 1)) root.want = -1
        const self = s.Self || {}
        root.selfName = label(self)
        root.selfIp = (s.TailscaleIPs || [])[0] || ""
        root.selfIp6 = (s.TailscaleIPs || [])[1] || ""
        root.selfDns = dns(self)
        root.authUrl = s.AuthURL || ""
        root.health = root.backend === "Running" ? (s.Health || []).join("\n") : ""
        if (root.loggingIn && root.authUrl !== "") openLogin()
        else if (root.loggingIn && root.backend === "Running") root.loggingIn = false
        const list = [], ex = []
        for (const k in (s.Peer || {})) {
            const p = s.Peer[k]
            const o = {
                id: p.ID, name: label(p), ip: (p.TailscaleIPs || [])[0] || "",
                ip6: (p.TailscaleIPs || [])[1] || "", dns: dns(p),
                os: p.OS || "", online: !!p.Online,
                // CurAddr is the direct path; an idle peer has no path yet.
                path: p.CurAddr ? "direct" : p.Active ? "relayed" : "", relay: p.Relay || "",
                seen: p.Online ? "" : (p.LastSeen || ""),
                // Off for a day: listed last. Not by online, which flaps.
                gone: !p.Online && Date.now() - Date.parse(p.LastSeen) > 86400000 ? 1 : 0,
                // ipnstate.TaildropTarget: 1 available, 5 offline. Offline
                // still offers it: a sleeping iPhone reads Offline yet
                // answered a ping in 116 ms. A failed send says so.
                canSend: p.TaildropTarget === 1 || p.TaildropTarget === 5, isExit: !!p.ExitNode
            }
            if (p.ExitNodeOption) ex.push(o)
            // Mullvad's exit nodes arrive as hundreds of peers; not devices.
            if ((p.Tags || []).indexOf("tag:mullvad-exit-node") < 0) list.push(o)
        }
        const order = (a, b) => (a.gone - b.gone) || a.name.localeCompare(b.name)
        setList("peers", list.sort(order))
        const m = {}
        for (const p of list) m[p.id] = p
        setList("byId", m); setList("peerIds", list.map(p => p.id))
         setList("exits", ex.sort(order))
        flags(list)
    }

    // HostName is whatever the OS says ("localhost" for an iPhone); the first
    // MagicDNS label is the name that works.
    function label(p) { return (p.DNSName || "").split(".")[0] || p.HostName || "" }

    // The full MagicDNS name, without the root dot it is reported with.
    function dns(p) { return (p.DNSName || "").replace(/\.$/, "") }

    // Who is there. The Online flag is pushed by the control server within a
    // second or so of a device connecting, so true is believed at once. False
    // is not quite "gone": a sleeping iPhone reads false and still answers, so
    // a ping reply outranks it. A failed ping never outranks true: it did once,
    // and a phone switched back on sat at "not answering" for 20 s.
    function state(p) {
        if (p.online || root.pings[p.ip]) return "online"
        return root.waiting[p.ip] ? "checking" : "offline"
    }
    function reachable(p) { return state(p) === "online" }
    // How it is reached: "Direct", "via BOM" (a Tailscale relay, by its region
    // code), or "" while nothing has been exchanged to tell. The status is
    // first, when it has a direct address; that lapses when idle, so then the
    // last ping's answer stands, and only then the status's relay.
    function route(p) {
        if (!reachable(p)) return ""
        const r = root.pings[p.ip]
        if (p.path === "direct" || (r && r.direct)) return "Direct"
        const via = r ? r.relay : p.path === "relayed" ? p.relay : ""
        return via ? "via " + via.toUpperCase() : ""
    }

    function os(p) {
        return p.os === "macOS" || p.os === "iOS" ? p.os : p.os.charAt(0).toUpperCase() + p.os.slice(1)
    }
    function latency(p) { const r = root.pings[p.ip]; return r && reachable(p) ? r.ms + " ms" : "" }
    function seen(p) {
        const t = Date.parse(p.seen)
        if (!(t > 0)) return ""
        const m = Math.max(0, Math.floor((Date.now() - t) / 60000))
        return m < 1 ? "just now" : (m < 60 ? m + " min" : m < 1440 ? Math.floor(m / 60) + " h"
                                          : Math.floor(m / 1440) + " d") + " ago"
    }
    function sub(p) {
        const k = state(p)
        let st = { online: "Online", checking: "Checking…", offline: "Offline" }[k]
        const via = route(p)
        if (via !== "") st += " · " + via
        const ago = k === "offline" ? seen(p) : ""
        if (ago !== "") st += ", " + ago
        return p.os ? os(p) + " · " + st : st
    }

    // Exit status and output arrive together, as one stream: "rc\noutput".
    Process {
        id: act
        stdout: StdioCollector { onStreamFinished: {
            const nl = this.text.indexOf("\n")
            const rc = parseInt(this.text)
            if (rc !== 0) {
                root.want = -1
                root.shareWant = ({})
                root.loggingIn = false
                // 3: the password box was cancelled, which is not an error.
                if (rc !== 3) root.error = this.text.slice(nl + 1).trim() || "Tailscale did not answer in time"
            }
            root.refresh()
        } }
    }
    function perform(args, limit) {
        if (act.running) return false
        root.error = ""
        act.command = ["sh", "-c", "t=$1; shift; out=$(timeout $t \"$@\" 2>&1); echo $?; printf '%s' \"$out\"", "sh", limit || 20].concat(args)
        act.running = true
        return true
    }
    function setOn(v) {
        if (v && root.backend === "NeedsLogin") { login(); return }
        if (perform(["tailscale", v ? "up" : "down"])) root.want = v ? 1 : 0
    }
    // ── Shared from this PC ────────────────────────────────────────────────
    // One row per app other devices can reach through `tailscale serve`, and
    // who is on it. The switch adds or removes the serve entry; the app runs
    // on regardless. These two are listed whenever they run, shared or not;
    // anything else served by hand is listed once it has been seen.
    readonly property var known: [
        { name: "T3 Code", icon: 0xf018d, kind: "https", port: 443, target: "http://127.0.0.1:3773" },
        { name: "Screen sharing", icon: 0xf0379, kind: "tcp", port: 5900, target: "tcp://127.0.0.1:5900" }
    ]
    property var shares: []          // { key, name, icon, kind, port, target, on, running, fixed, open, who: [names] }
    property var shareWant: ({})     // key -> the state pressed for, as `want`
    property var _seen: ({})         // key -> an entry not in `known`, kept so it can go back on

    // SSH is not a serve entry but is a way in all the same (Ahaan: "we cant
    // show ssh ones like herdr?"), so it has a row, last, whether on or off.
    // Who is on: tailnet-links.sh says so within 0.2 s, this fills in the rest.
    property var links: ({})         // local port -> "live" | "idle"
    Process {
        running: root.open && root.backend === "Running"
        command: [Settings.scriptDir + "/tailnet-links.sh"]
        stdout: SplitParser { onRead: (line) => {
            const m = {}
            for (const f of line.split("|")[0].trim().split(" "))
                if (f !== "") m[f.replace("~", "")] = f.endsWith("~") ? "idle" : "live"
            root.links = m
            if (!shareRead.running) shareRead.running = true
        } }
    }
    // The device behind a served connection is not reported anywhere, so it is
    // whichever has traffic now: exact with one, "a or b" with more.
    function whoIsOn() {
        let c = root.peers.filter(d => d.path !== "")
        if (c.length === 0) c = root.peers.filter(d => reachable(d))
        return c.length ? c.map(d => d.name).join(" or ") : "a device"
    }
    Process {
        id: shareRead
        command: ["sh", "-c", "timeout 5 tailscale serve status --json || exit; echo; echo @@; ss -ltnH; "
                  + "echo; echo @@; timeout 5 tailscale get ssh; \"$1\"", "sh", Settings.scriptDir + "/tailnet-ssh-who.sh"]
        stdout: StdioCollector { onStreamFinished: root.readShares(this.text) }
    }
    function targetPort(t) { return Number((String(t).match(/:(\d+)(\/.*)?$/) || [])[1] || 0) }
    // "100.1.2.3%tailscale0:443", "[fd7a::1]:443" -> [address, port]
    function endpoint(s) {
        const i = s.lastIndexOf(":")
        return [s.slice(0, i).replace(/[\[\]]/g, "").replace(/%.*/, ""), Number(s.slice(i + 1))]
    }
    function readShares(text) {
        const part = text.split("\n@@\n")
        if (part.length < 3) return
        let cfg
        try { cfg = JSON.parse(part[0]) || {} } catch (e) { return }

        const listening = {}
        for (const l of part[1].split("\n")) {
            const f = l.trim().split(/\s+/)
            if (f.length < 5) continue
            const e = endpoint(f[3])
            if (["127.0.0.1", "0.0.0.0", "*", "::", "::1"].indexOf(e[0]) >= 0) listening[e[1]] = true
        }
        const names = {}
        for (const d of root.peers) { names[d.ip] = d.name; names[d.ip6] = d.name }

        const served = []
        for (const port in (cfg.TCP || {})) {
            const t = cfg.TCP[port], e = { port: Number(port), kind: t.HTTPS ? "https" : t.HTTP ? "http" : "tcp", target: "", fixed: false, open: false }
            if (e.kind === "tcp") {
                e.target = "tcp://" + (t.TCPForward || "")
                e.fixed = !t.TCPForward || !!t.TerminateTLS
            } else {
                // Only the plain case, one app at "/", can be put back as it was.
                const hosts = Object.keys(cfg.Web || {}).filter(h => h.endsWith(":" + port))
                const h = hosts.length === 1 ? cfg.Web[hosts[0]].Handlers || {} : {}
                e.target = (h["/"] || {}).Proxy || ""
                e.fixed = e.target === "" || Object.keys(h).length !== 1
            }
            // Funnel: open to the whole internet, not just the tailnet.
            e.open = Object.keys(cfg.AllowFunnel || {}).some(h => h.endsWith(":" + port) && cfg.AllowFunnel[h])
            if (e.open) e.fixed = true
            served.push(e)
        }

        const out = []
        const add = (base, e) => {
            const o = Object.assign({}, base, e || {}, { on: !!e })
            o.key = base.name
            o.running = !!listening[targetPort(o.target)]
            const l = root.links[targetPort(o.target)]
            // A still picture is silent too, so only https needs to be live.
            o.who = l === "live" || (l && o.kind === "tcp") ? [whoIsOn()] : []
            out.push(o)
        }
        for (const k of root.known) {
            const i = served.findIndex(e => targetPort(e.target) === targetPort(k.target))
            const e = i >= 0 ? served.splice(i, 1)[0] : null
            if (e || listening[targetPort(k.target)])
                add(Object.assign({ fixed: false, open: false }, k), e)
        }
        for (const e of served) {
            const n = "Port " + (targetPort(e.target) || e.port)
            root._seen[n] = Object.assign({ name: n, icon: 0xf059f }, e)
        }
        for (const n in root._seen)
            add(root._seen[n], served.find(e => "Port " + (targetPort(e.target) || e.port) === n))

        const ssh = part[2].trim().split("\n"), sshOn = ssh.shift().trim()
        if (sshOn === "true" || sshOn === "false") {
            const w = []
            for (const l of ssh) {
                const f = l.trim().split(" ")
                if (f.length < 2) continue
                const n = (names[f[0]] || (f[0] === "-" ? "a device" : f[0])) + (f[1] === "herdr" ? " (herdr)" : "")
                if (w.indexOf(n) < 0) w.push(n)
            }
            out.push({ key: "ssh", name: "Terminal (SSH)", icon: 0xf08c0, kind: "ssh", port: 22, target: "",
                       fixed: false, open: false, on: sshOn === "true", running: true, who: w.sort() })
        }

        const w = {}
        for (const o of out) if (root.shareWant[o.key] !== undefined && root.shareWant[o.key] !== o.on) w[o.key] = root.shareWant[o.key]
        setList("shareWant", w)
        setList("shares", out)
    }
    function shareOn(o) { const w = root.shareWant[o.key]; return w !== undefined ? w : o.on }
    function shareSub(o) {
        const who = o.who.join(", ")
        // An open connection outlives the switch (tailnet-share.sh); say so.
        if (!shareOn(o)) return who !== "" && root.shareWant[o.key] === undefined ? "Off · " + who + " still connected" : "Off"
        if (o.open) return "Open to the whole internet"
        if (!o.running) return "On, but the app is not running"
        return who !== "" ? "Connected: " + who : "On · no device connected"
    }
    function setShare(o, v) {
        if (perform([Settings.scriptDir + "/tailnet-share.sh", v ? "on" : "off", o.kind, String(o.port), o.target], 30))
            root.shareWant = Object.assign({}, root.shareWant, { [o.key]: v })
    }

    function setExit(ip) { perform(["tailscale", "set", "--exit-node=" + ip]) }

    // From any state short of connected, a machine where tailscaled was never
    // started included: tailscale-login.sh does what is missing (one password)
    // and asks for a login, whose URL then comes from a poll. 300 s is for the
    // password. Until 2026-12-24 this was a bare `tailscale up` with its output
    // thrown away, so a fresh install was refused and nothing said so.
    property bool loggingIn: false
    signal loginOpened()             // the browser has the page: the panel gets out of its way
    function login() {
        if (root.loggingIn) return
        if (root.authUrl !== "") { openLogin(); return }
        if (perform([Settings.scriptDir + "/tailscale-login.sh"], 300)) root.loggingIn = true
    }
    function openLogin() {
        root.loggingIn = false
        Quickshell.execDetached(["xdg-open", root.authUrl])
        root.loginOpened()
    }
    // `up` just waits when it cannot reach Tailscale, so the page never comes.
    Timer {
        interval: 20000
        running: root.loggingIn && !act.running
        onTriggered: { root.loggingIn = false; root.error = "No login page came — check the internet connection and try again" }
    }

    function copy(text) {
        if (text === "") return
        Quickshell.execDetached(["sh", "-c", "printf %s \"$1\" | wl-copy >/dev/null 2>&1", "sh", text])
        root.copied = text; copiedOff.restart()
    }
    Timer { id: copiedOff; interval: 1500; onTriggered: root.copied = "" }

    // Pings are for events, not a loop: a device first seen (the panel just
    // opened), its Online flag changing, or a click. A changed flag also drops
    // the old answer, so nothing stale argues with it.
    function flags(list) {
        if (!root.open || root.backend !== "Running") return
        let changed = false
        const ask = [], first = [], keep = Object.assign({}, root.pings)
        // Mullvad's are not in `list`; the cap is for a very large tailnet.
        for (const p of list.slice(0, 24)) {
            // The first reply often comes by relay while the direct path is
            // still being found; once found, that is the answer to keep.
            if (p.path === "direct" && keep[p.ip] && !keep[p.ip].direct) {
                keep[p.ip] = Object.assign({}, keep[p.ip], { direct: true })
                changed = true
            }
            if (p.ip === "" || root._flag[p.ip] === p.online) continue
            // "Checking…" is only for a device met for the first time. One
            // that was here and whose flag fell is Offline at once (waiting
            // out its ping made that 2.8 s); an answer brings it back.
            if (root._flag[p.ip] === undefined && !p.online) first.push(p.ip)
            root._flag[p.ip] = p.online
            root._tries[p.ip] = 0
            delete keep[p.ip]
            ask.push(p.ip)
        }
        if (changed || ask.length) root.pings = keep
        if (ask.length === 0) return
        probe(ask, first)
    }
    // The two states a flag will not resolve: asleep but answering (the only
    // sign of it leaving is a missed ping), and just connected, where the
    // first pings can be lost while keys are exchanged. Five tries for that.
    Timer {
        interval: 2500; repeat: true
        running: root.open && root.backend === "Running"
        onTriggered: {
            const ask = []
            for (const p of root.peers) {
                const r = root.pings[p.ip]
                if (!p.online && r) ask.push(p.ip)
                // Lost, or relayed: a few more tries, for a better answer.
                else if ((r === null ? p.online : r && !r.direct) && (root._tries[p.ip] || 0) < 5) {
                    root._tries[p.ip] = (root._tries[p.ip] || 0) + 1
                    ask.push(p.ip)
                }
            }
            if (ask.length) root.probe(ask, [])
        }
    }

    property var _queue: []
    Process {
        id: probeProc
        stdout: SplitParser { onRead: (line) => {
            const cutAt = line.indexOf("\t")
            if (cutAt < 0) return
            const ip = line.slice(0, cutAt)
            const m = line.slice(cutAt + 1).match(/ via (.*) in ([0-9.]+)(m?s)\s*$/)
            const w = Object.assign({}, root.waiting), o = Object.assign({}, root.pings)
            delete w[ip]
            o[ip] = m ? { ms: Math.round(Number(m[2]) * (m[3] === "s" ? 1000 : 1)),
                          direct: m[1].indexOf("DERP") !== 0,
                          relay: (m[1].match(/^DERP\((.*)\)/) || [])[1] || "" } : null
            root.pings = o; root.waiting = w
        } }
        onExited: {
            const next = root._queue
            root._queue = []
            if (root.open && next.length) root.probe(next, [])
        }
    }
    // `show`: which of them read "Checking…" meanwhile (default all).
    function probe(ips, show) {
        const w = Object.assign({}, root.waiting)
        for (const ip of (show || ips)) w[ip] = true
        root.waiting = w
        if (probeProc.running) {
            root._queue = root._queue.concat(ips.filter(ip => root._queue.indexOf(ip) < 0))
            return
        }
        // All at once; each line lands as its device answers.
        probeProc.command = ["sh", "-c",
            "for ip; do (r=$(timeout 3 tailscale ping --c 1 --timeout 2s \"$ip\" 2>/dev/null | grep '^pong'); "
            + "printf '%s\\t%s\\n' \"$ip\" \"$r\") & done; wait", "sh"].concat(ips)
        probeProc.running = true
    }
    function tap(p) {
        root.menuId = root.menuId === p.id ? "" : p.id
        root._tries[p.ip] = 0
        probe([p.ip])
    }
}
