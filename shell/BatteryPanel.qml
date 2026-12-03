import QtQuick
import QtQuick.Layouts
import Quickshell.Io
import Quickshell.Services.UPower

PkPanel {
    id: p
    title: "Battery"
    glyph: Pk.g(0xf0079)
    value: bar.batCap + "%"
    readonly property var dev: bar.batDev
    readonly property real eta: dev ? bar.batTimeSeconds : 0
    readonly property bool low: bar.batCap <= 20 && !bar.batCharging
    sub: eta > 0 ? bar.fmtDuration(eta) + (bar.batCharging ? " to full" : " left")
       : dev && dev.state === UPowerDeviceState.FullyCharged ? "Fully charged"
       : !UPower.onBattery ? "Plugged in" : ""

    // The past is UPower's own record: it keeps every reading and hands back
    // (time, percent, state), newest first. Nothing here has to log anything.
    property var past: []                // [[unix seconds, percent], …], oldest first
    Process {
        id: hist
        command: ["sh", "-c",
            "d=$(upower -e 2>/dev/null | grep -m1 battery_BAT) || exit 0; "
            + "busctl call org.freedesktop.UPower \"$d\" org.freedesktop.UPower.Device GetHistory suu charge 25200 160"]
        stdout: StdioCollector { onStreamFinished: {
            const t = (this.text || "").trim().split(/\s+/), out = []
            for (let i = 2; i + 2 < t.length; i += 3) {
                const at = Number(t[i]), pc = Number(t[i + 1])
                if (at > 0 && pc > 0) out.push([at, pc])
            }
            out.sort((a, b) => a[0] - b[0])
            p.past = out
            chart.repaint()
        } }
    }
    Timer { interval: 30000; running: p.bar.batVisible; repeat: true; triggeredOnStart: true; onTriggered: hist.running = true }
    onEtaChanged: chart.repaint()
    onValueChanged: chart.repaint()

    PkWell {
        Layout.topMargin: Pk.gap
        implicitHeight: 146 + (health.visible ? 46 : 0)
        PkCanvas {
            id: chart
            width: parent.width; height: 146
            onDraw: (c, W, h) => {
                const top = 20, bot = 114, Y = v => bot - v / 100 * (bot - top)
                const now = Date.now() / 1000, cap = p.bar.batCap
                // To scale, past and forecast on one axis. The past gets less
                // room the longer the forecast is, but an hour at least.
                const fut = p.eta > 0 ? Math.min(p.eta, 12 * 3600) : 0
                // Nor more than there is a record of.
                const known = p.past.length > 0 ? now - p.past[0][0] : 3600
                const back = Math.max(3600, Math.min(known, 6 * 3600, fut > 0 ? Math.max(3600, fut * 0.7) : 6 * 3600))
                const end = fut > 0 ? W - 16 : W - 24
                const X = t => end * (t - (now - back)) / (back + fut)
                const nx = X(now)
                c.lineWidth = 1; c.strokeStyle = Theme.alpha(Pk.text, 0.08)
                for (const v of [100, 50, 0]) { c.beginPath(); c.moveTo(0, Y(v)); c.lineTo(W, Y(v)); c.stroke() }

                const pts = []
                let before = null
                for (const [t, v] of p.past) {
                    if (t < now - back) { before = v; continue }
                    if (t <= now) pts.push([X(t), Y(v)])
                }
                if (before !== null) pts.unshift([0, Y(before)])
                pts.push([nx, Y(cap)])
                if (pts.length > 1) {
                    const g = c.createLinearGradient(0, top, 0, bot)
                    g.addColorStop(0, Theme.alpha(Pk.text, 0.28)); g.addColorStop(1, Theme.alpha(Pk.text, 0.02))
                    const path = () => { c.beginPath(); c.moveTo(pts[0][0], pts[0][1]); for (const q of pts) c.lineTo(q[0], q[1]) }
                    path(); c.lineTo(nx, bot); c.lineTo(pts[0][0], bot); c.closePath(); c.fillStyle = g; c.fill()
                    path(); c.lineWidth = 2.5; c.lineJoin = "round"; c.strokeStyle = Pk.text; c.stroke()
                }
                const ink = p.low ? Pk.danger : Pk.accent
                if (fut > 0) {
                    const ty = Y(p.bar.batCharging ? 100 : fut < p.eta ? cap * (1 - fut / p.eta) : 0), sy = Y(cap)
                    const len = Math.hypot(end - nx, ty - sy)
                    c.fillStyle = ink
                    for (let s = 13; s < len - 6; s += 7) {
                        c.beginPath(); c.arc(nx + (end - nx) * s / len, sy + (ty - sy) * s / len, 1.25, 0, 2 * Math.PI); c.fill()
                    }
                    c.beginPath(); c.arc(end, ty, 3.5, 0, 2 * Math.PI); c.fill()
                }
                c.lineWidth = 1; c.strokeStyle = Pk.faint
                c.beginPath(); c.moveTo(nx, Y(cap) + 9); c.lineTo(nx, bot); c.stroke()
                c.fillStyle = Pk.well; c.beginPath(); c.arc(nx, Y(cap), 9, 0, 2 * Math.PI); c.fill()
                c.fillStyle = p.low ? Pk.danger : Pk.text; c.beginPath(); c.arc(nx, Y(cap), 5.5, 0, 2 * Math.PI); c.fill()

                // Labels: Now, the end, then whole hours wherever there is room.
                c.font = "11px '" + Pk.font + "'"
                const taken = []
                const put = (s, x, ink2, must) => {
                    const w = c.measureText(s).width, l = Math.max(10, Math.min(W - w - 10, x - w / 2))
                    if (!must) for (const [a, b] of taken) if (l < b + 12 && l + w > a - 12) return
                    taken.push([l, l + w]); c.fillStyle = ink2; c.fillText(s, l, 133)
                }
                const clock = t => Qt.formatTime(new Date(t * 1000), "HH:mm")
                if (fut > 0 && fut === p.eta) put(clock(now + fut), end, ink, true)
                // Both must show, and with a short forecast the end sits a few
                // px right of Now: both were drawn regardless, so they printed
                // over each other ("Now" through "12:52"). Now steps left of it.
                const nw = c.measureText("Now").width
                let nl = Math.max(10, Math.min(W - nw - 10, nx - nw / 2))
                for (const [a, b] of taken) if (nl < b + 8 && nl + nw > a - 8) nl = Math.max(10, a - 8 - nw)
                taken.push([nl, nl + nw]); c.fillStyle = Pk.text; c.fillText("Now", nl, 133)
                // Local hours: rounding the epoch put every label on :30 here.
                const hr = new Date((now - back) * 1000)
                hr.setHours(hr.getHours() + 1, 0, 0, 0)
                for (let t = hr.getTime() / 1000; t < now + fut; t += 3600)
                    if (X(t) > 26) put(clock(t), X(t), Pk.dim, false)
            }
        }
        PkMeter {
            id: health
            visible: p.bar.batHealthPct >= 0
            anchors { left: parent.left; right: parent.right; bottom: parent.bottom; leftMargin: 14; rightMargin: 14; bottomMargin: 11 }
            // What the battery has lost is hatched.
            label: "Battery health"
            value: p.bar.batHealthPct / 100
            sub: p.bar.batSizeWh > 0 ? p.bar.batSizeWh.toFixed(0) + " of " + (p.bar.batSizeWh / p.bar.batHealthPct * 100).toFixed(0) + " Wh" : ""
        }
    }
    PkReveal {
        shown: p.bar.ppAvailable
        PkSeg {
            items: p.bar.ppItems.map(i => ({ glyph: i.glyph }))
            current: p.bar.ppItems.findIndex(i => i.value === p.bar.ppCurrent)
            onPicked: (i) => p.bar.setPowerProfile(p.bar.ppItems[i].value)
        }
    }
}
