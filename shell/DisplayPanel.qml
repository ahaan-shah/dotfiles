import QtQuick
import QtQuick.Layouts

PkPanel {
    id: p
    title: "Display"
    glyph: bar.g.monitor
    readonly property var mon: bar.dispMon
    readonly property var mons: bar.dispMonitors
    sub: mon ? p.nameOf(mon) : "No displays reported"
    function nameOf(m) { return bar.dispIsInternal(m) ? "Built-in" : (m.model || m.name) }

    // Logical rectangles as the compositor lays them out, fitted to the well.
    readonly property var boxes: {
        const out = []
        let x0 = 1e9, y0 = 1e9, x1 = -1e9, y1 = -1e9
        for (const m of mons) {
            const turned = m.transform % 2 === 1, s = Number(m.scale) || 1
            const b = { name: m.name, x: m.x, y: m.y,
                        w: (turned ? m.height : m.width) / s, h: (turned ? m.width : m.height) / s }
            out.push(b)
            x0 = Math.min(x0, b.x); y0 = Math.min(y0, b.y); x1 = Math.max(x1, b.x + b.w); y1 = Math.max(y1, b.y + b.h)
        }
        if (out.length === 0) return out
        const aw = well.width - 32, ah = well.mapH - 32
        // One screen alone is not blown up to fill the well.
        const k = Math.min(aw / (x1 - x0), ah / (y1 - y0), out.length === 1 ? 148 / (x1 - x0) : 1e9)
        const ox = (well.width - (x1 - x0) * k) / 2, oy = (well.mapH - (y1 - y0) * k) / 2
        return out.map(b => ({ name: b.name, x: ox + (b.x - x0) * k + 2, y: oy + (b.y - y0) * k + 2, w: b.w * k - 4, h: b.h * k - 4 }))
    }

    PkReveal {
        PkWell {
            id: well
            readonly property real mapH: p.mons.length > 1 ? 170 : 124
            implicitHeight: mapH
            Repeater {
                model: p.boxes
                delegate: Rectangle {
                    id: scr
                    required property var modelData
                    readonly property var m: p.mons.find(x => x.name === modelData.name) || null
                    readonly property bool sel: !!p.mon && p.mon.name === modelData.name
                    x: modelData.x; y: modelData.y; width: modelData.w; height: modelData.h
                    radius: 8
                    color: sel ? Pk.selected : Pk.bg
                    Behavior on color { ColorAnimation { duration: Pk.motion } }
                    border.width: sel ? 2 : 1.5
                    border.color: sel ? Pk.text : Pk.faint
                    ColumnLayout {
                        anchors.centerIn: parent
                        width: parent.width - 10
                        spacing: 1
                        PkText {
                            Layout.fillWidth: true; horizontalAlignment: Text.AlignHCenter
                            text: scr.m ? p.nameOf(scr.m) : ""; font.weight: Font.Bold; font.pixelSize: Pk.fsSmall
                        }
                        PkText {
                            Layout.fillWidth: true; horizontalAlignment: Text.AlignHCenter
                            visible: scr.height > 40
                            text: !scr.m ? "" : scr.width > 110 ? scr.m.width + "×" + scr.m.height : Math.round(scr.m.refreshRate) + " Hz"
                            color: Pk.dim; font.pixelSize: Pk.fsTiny
                        }
                    }
                    HoverHandler { cursorShape: Qt.PointingHandCursor }
                    TapHandler { onTapped: p.bar.dispTarget = scr.modelData.name }
                }
            }
            Rectangle {                              // the laptop's own base
                visible: p.boxes.length === 1 && !!p.mon && p.bar.dispIsInternal(p.mon)
                x: visible ? p.boxes[0].x - 11 : 0
                y: visible ? p.boxes[0].y + p.boxes[0].h + 5 : 0
                width: visible ? p.boxes[0].w + 22 : 0
                height: 5; radius: 2.5; color: Pk.selected
            }
        }
    }
    // Only the built-in panel: brightnessctl drives that one, and an outside
    // monitor needs DDC, which nothing on this machine speaks (no ddcutil).
    // Moving the laptop's light under another screen's name would be a lie.
    PkReveal {
        shown: !!p.mon && p.bar.dispIsInternal(p.mon)
        PkBar {
            glyph: Pk.g(0xf00e0)
            fill: Pk.text                    // the volume waveform's white (Ahaan, 2026-11-25)
            ink: Pk.bg
            // 1, not 0: brightnessctl will take the screen this is on to black.
            from: 1; to: 100
            value: p.bar.brightPercent
            label: p.bar.brightPercent + "%"
            onMoved: (v) => p.bar.setBrightness(v)
        }
    }
    // Night light is every screen's; hyprsunset has no per-monitor setting.
    // The moon is its switch. Dimmed, not disabled, while off: the warmth is
    // still worth setting first, and the script stores it.
    PkBar {
        Layout.topMargin: Pk.gap
        glyph: Pk.g(0xf0594)
        glyphButton: true
        fill: Qt.tint(Pk.bg, Theme.alpha(Pk.accent, 0.62))
        lit: p.bar.nlOn
        value: p.bar.nlPct(p.bar.nlTemp)
        // To the nearest 100: one percent of travel is 40 K, and a readout
        // jumping by forties looked like it was skipping.
        label: p.bar.nlOn ? Math.round(p.bar.nlTemp / 100) * 100 + " K" : "Off"
        onMoved: (v) => p.bar.nlSetTemp(p.bar.nlKelvin(v))
        onGlyphClicked: p.bar.nlSetEnabled(!p.bar.nlOn)
    }
    PkSeg {
        Layout.topMargin: Pk.gap
        items: p.bar.dispScales.map(s => ({ label: s + "×" }))
        current: p.mon ? p.bar.dispScales.indexOf(p.bar.dispNearestScale(Number(p.mon.scale))) : -1
        onPicked: (i) => p.bar.dispSetScale(p.mon, p.bar.dispScales[i])
    }
}
