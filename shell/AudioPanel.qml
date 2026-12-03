import QtQuick
import QtQuick.Layouts
import Quickshell.Services.Pipewire

PkPanel {
    id: p
    title: "Audio"
    glyph: bar.audMuted ? bar.g.volumeOff : bar.g.volume
    sub: bar.audNodeLabel(bar.audSink)
    hasSwitch: true                      // master mute: on = audible
    checked: !bar.audMuted
    onToggled: (v) => { if (bar.audSink && bar.audSink.audio) bar.audSink.audio.muted = !v }
    glyphButton: true                    // wiremix, the old gear
    onGlyphClicked: { bar.audVisible = false; bar.runOnCurrentWorkspace("kitty --title wiremix zsh -i -c wiremix") }

    Connections {
        target: p.bar
        function onAudVisibleChanged() { if (!p.bar.audVisible) { outPick.open = false; inPick.open = false; p.picked = "" } }
    }

    PkPicker {
        Layout.topMargin: Pk.gap
        id: outPick
        devices: p.bar.audSinks
        current: p.bar.audSink
        iconFor: (n) => p.bar.audNodeIcon(n, true)
        labelFor: (n) => p.bar.audNodeLabel(n)
        onOpenChanged: if (open) inPick.open = false
        onPicked: (n) => p.bar.audSetSink(n)
        wave.glyph: p.bar.audMuted ? p.bar.g.volumeOff : p.bar.audSink ? p.bar.audNodeIcon(p.bar.audSink, true) : p.bar.g.speaker
        wave.value: p.bar.audVol
        wave.muted: p.bar.audMuted
        wave.onMoved: (v) => p.bar.audSetVol(p.bar.audSink, v)
        wave.onGlyphClicked: if (p.bar.audSink && p.bar.audSink.audio) p.bar.audSink.audio.muted = !p.bar.audSink.audio.muted
    }
    PkPicker {
        Layout.topMargin: Pk.gap
        id: inPick
        devices: p.bar.audSources
        current: p.bar.audSource
        iconFor: (n) => p.bar.audNodeIcon(n, false)
        labelFor: (n) => p.bar.audNodeLabel(n)
        onOpenChanged: if (open) outPick.open = false
        onPicked: (n) => p.bar.audSetSource(n)
        wave.lit: Pk.accent
        wave.glyph: p.bar.audMicMuted ? p.bar.g.micOff : p.bar.g.mic
        wave.value: p.bar.audMicVol
        wave.muted: p.bar.audMicMuted
        wave.level: p.bar.audVisible ? p.bar.audMicLevel : -1
        wave.onMoved: (v) => p.bar.audSetVol(p.bar.audSource, v)
        wave.onGlyphClicked: if (p.bar.audSource && p.bar.audSource.audio) p.bar.audSource.audio.muted = !p.bar.audSource.audio.muted
    }

    //---- routing: each playing app, cabled to the output it plays on --------
    readonly property var streams: {
        const out = []
        if (!bar.audVisible || !Pipewire.nodes) return out
        for (const n of Pipewire.nodes.values) if (n.isStream && n.audio) out.push(n)
        return out
    }
    // Held so `properties` is filled in; the class decides who is an app.
    PwObjectTracker { objects: p.streams }
    readonly property var apps: {
        const by = {}, out = []
        for (const n of streams) {
            const q = n.properties || ({})
            if (q["media.class"] !== "Stream/Output/Audio") continue
            // "Speaker Pro" is itself a stream, playing into the real speaker
            // (the bass-route filter). It carries a link group; apps do not.
            if (q["node.link-group"]) continue
            const name = q["application.name"] || n.description || n.name || "App"
            if (!by[name]) { by[name] = { name: name, nodes: [] }; out.push(by[name]) }
            by[name].nodes.push(n)
        }
        out.sort((a, b) => a.name.localeCompare(b.name))
        return out
    }
    // Where each app plays, read off the graph. Not PwNodeLinkTracker: it
    // gave 0 groups for every playback stream (measured 2026-11-25; such a
    // stream counts as a sink there, so it seems to look for links INTO it).
    readonly property var playsOn: {     // app name -> sink node name
        const m = {}, links = bar.audVisible && Pipewire.linkGroups ? Pipewire.linkGroups.values : []
        for (const a of apps) for (const g of links)
            if (g.source && g.target && a.nodes.some(n => n.id === g.source.id)) { m[a.name] = g.target.name; break }
        return m
    }
    // An asked-for move is drawn at once and held until the graph agrees.
    onPlaysOnChanged: {
        const q = {}; let n = 0
        for (const k in moving) if (playsOn[k] === moving[k]) n++; else q[k] = moving[k]
        if (n) moving = q
    }
    property var moving: ({})            // app name -> sink name asked for, until it is true
    // The app tapped to route on its own. While one is picked, tapping an
    // output moves just that app; with none picked the tap sets the default,
    // which carries every app that has no target of its own (Ahaan, 2026-11-27:
    // "all go to the same one" -- the default tap was the only click route).
    // Kept by name: `apps` is rebuilt as new objects on every graph change.
    property string picked: ""
    onAppsChanged: if (picked !== "" && !apps.some(a => a.name === picked)) picked = ""
    Timer { id: movingOff; interval: 2500; onTriggered: p.moving = ({}) }
    function sinkOf(name) { return moving[name] || playsOn[name] || (bar.audSink ? bar.audSink.name : "") }

    // Moved by pactl: its sink-input index is the pipewire node's serial.
    // WirePlumber remembers the target, so the app stays there next time.
    function move(app, sink) {
        if (sinkOf(app.name) === sink.name) return
        let cmd = ""
        for (const n of app.nodes) {
            const s = (n.properties || ({}))["object.serial"]
            if (s !== undefined) cmd += "pactl move-sink-input " + bar.shq(s) + " " + bar.shq(sink.name) + "; "
        }
        if (cmd === "") return
        const m = Object.assign({}, p.moving); m[app.name] = sink.name; p.moving = m
        movingOff.restart()
        bar.run(cmd)
    }

    PkReveal {
        shown: p.apps.length > 0
        PkWell {
            id: rt
            property var drag: null          // the app whose cable is in hand
            property point at: Qt.point(0, 0)
            // Every output while a cable is being dragged; otherwise the default,
            // the ones in use and anything that is not a bare HDMI port.
            readonly property var outs: p.bar.audSinks.filter(s => rt.drag !== null || p.picked !== ""
                || (p.bar.audSink && s.id === p.bar.audSink.id)
                || p.apps.some(a => p.sinkOf(a.name) === s.name)
                || p.bar.audNodeIcon(s, true) !== p.bar.g.hdmi)
            readonly property real step: 46
            readonly property int lines: Math.max(p.apps.length, outs.length)
            implicitHeight: lines * step + 14
            function ry(i, n) { return 7 + (lines - n) * step / 2 + i * step + step / 2 }
            readonly property real x1: 126
            readonly property real x2: width - 134
            onOutsChanged: cables.repaint()
            onAtChanged: cables.repaint()
            onLinesChanged: cables.repaint()
            Connections {
                target: p
                function onPlaysOnChanged() { cables.repaint() }
                function onMovingChanged() { cables.repaint() }
                function onAppsChanged() { cables.repaint() }
                function onPickedChanged() { cables.repaint() }
            }
            function outAt(x, y) {
                if (x < rt.width * 0.45) return -1
                for (let i = 0; i < outs.length; i++) if (Math.abs(y - ry(i, outs.length)) < step / 2) return i
                return -1
            }

            PkCanvas {
                id: cables
                anchors.fill: parent
                onDraw: (c, w, h) => {
                    c.lineCap = "round"
                    for (let i = 0; i < p.apps.length; i++) {
                        const a = p.apps[i], y = rt.ry(i, p.apps.length), held = rt.drag === a
                        c.lineWidth = a.name === p.picked ? 3.5 : 2.5
                        const sink = p.sinkOf(a.name), j = rt.outs.findIndex(s => s.name === sink)
                        if (!held && j < 0) continue
                        const ex = held ? rt.at.x : rt.x2, ey = held ? rt.at.y : rt.ry(j, rt.outs.length)
                        // One colour for every cable (Ahaan, 2026-11-27); the picked
                        // app's is told apart by weight alone.
                        c.strokeStyle = c.fillStyle = Pk.text
                        const k = Math.max(20, (ex - rt.x1) * 0.55)
                        c.beginPath(); c.moveTo(rt.x1, y); c.bezierCurveTo(rt.x1 + k, y, ex - k, ey, ex, ey); c.stroke()
                    }
                }
            }
            Repeater {
                model: rt.outs
                delegate: Rectangle {
                    id: o
                    required property var modelData
                    required property int index
                    readonly property bool def: !!p.bar.audSink && p.bar.audSink.id === modelData.id
                    readonly property bool used: p.apps.some(a => p.sinkOf(a.name) === o.modelData.name)
                    // The ring marks the picked app's output while one is picked,
                    // so the whole connection reads as one; otherwise the default.
                    readonly property bool lit: p.picked !== "" ? p.sinkOf(p.picked) === modelData.name : def
                    readonly property bool aimed: rt.drag !== null && rt.outAt(rt.at.x, rt.at.y) === index
                    x: rt.x2; width: rt.width - rt.x2 - 8
                    y: rt.ry(index, rt.outs.length) - 19; height: 38; radius: 19
                    color: aimed ? Pk.hover : lit ? Pk.selected : oHover.hovered ? Pk.hover : Pk.raised
                    Behavior on color { ColorAnimation { duration: Pk.motionHover } }
                    border.width: aimed || lit ? 2 : 0
                    border.color: Pk.edge
                    // The socket only where a cable lands.
                    Rectangle {
                        visible: o.used
                        x: -5; width: 10; height: 10; radius: 5
                        anchors.verticalCenter: parent.verticalCenter
                        color: Pk.text
                    }
                    RowLayout {
                        anchors { fill: parent; leftMargin: 15; rightMargin: 10 }
                        spacing: 8
                        PkText { text: p.bar.audNodeIcon(o.modelData, true); font.pixelSize: 15 }
                        PkText { Layout.fillWidth: true; text: p.bar.audNodeLabel(o.modelData); font.pixelSize: Pk.fsSmall }
                    }
                    HoverHandler { id: oHover; cursorShape: Qt.PointingHandCursor }
                    // A picked app moves alone; otherwise this makes it the default.
                    TapHandler {
                        onTapped: {
                            const a = p.apps.find(x => x.name === p.picked)
                            if (a) p.move(a, o.modelData); else p.bar.audSetSink(o.modelData)
                        }
                    }
                }
            }
            Repeater {
                model: p.apps
                delegate: Rectangle {
                    id: ap
                    required property var modelData
                    required property int index
                    readonly property bool sel: p.picked === modelData.name
                    x: 8; width: rt.x1 - 8
                    y: rt.ry(index, p.apps.length) - 18; height: 36; radius: 18
                    color: ap.sel ? Pk.selected : apDrag.containsMouse ? Pk.hover : Pk.raised
                    Behavior on color { ColorAnimation { duration: Pk.motionHover } }
                    border.width: ap.sel ? 2 : 0
                    border.color: Pk.edge
                    RowLayout {
                        anchors { fill: parent; leftMargin: 12; rightMargin: 14 }
                        spacing: 8
                        PkText { text: Pk.g(0xf075a); font.pixelSize: 14 }
                        PkText { Layout.fillWidth: true; text: ap.modelData.name; font.pixelSize: Pk.fsSmall }
                    }
                    Rectangle {
                        x: parent.width - 5; width: 10; height: 10; radius: 5
                        anchors.verticalCenter: parent.verticalCenter
                        color: Pk.text
                    }
                    MouseArea {
                        id: apDrag
                        anchors.fill: parent
                        anchors.rightMargin: -14
                        hoverEnabled: true
                        preventStealing: true
                        cursorShape: pressed ? Qt.ClosedHandCursor : Qt.OpenHandCursor
                        function put(e) { const q = mapToItem(rt, e.x, e.y); rt.at = Qt.point(q.x, q.y) }
                        onPressed: (e) => put(e)
                        onPositionChanged: (e) => { if (pressed) { put(e); if (rt.drag === null) rt.drag = ap.modelData } }
                        onReleased: {
                            const a = rt.drag, i = a ? rt.outAt(rt.at.x, rt.at.y) : -1, s = i >= 0 ? rt.outs[i] : null
                            rt.drag = null
                            if (a && s) p.move(a, s)
                            // No drag means a tap: pick this app, or let it go.
                            else if (!a) p.picked = ap.sel ? "" : ap.modelData.name
                            cables.repaint()
                        }
                        onCanceled: rt.drag = null
                    }
                }
            }
        }
    }
}
