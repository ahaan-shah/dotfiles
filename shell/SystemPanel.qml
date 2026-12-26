import QtQuick
import QtQuick.Layouts
import Quickshell.Io

// The machine at a glance, so btop is opened less (Ahaan, 2026-12-27): CPU
// temperature, load per thread, memory, disk, fan, and the three programs
// using the most CPU and the most memory. The header icon opens btop itself.
//
// scripts/sys-stats.py does the reading and runs only while this is open; it
// also says how a program's figures are added up.
PkPanel {
    id: p
    title: "System"
    glyph: bar.g.cpu
    sub: s.model || ""
    value: s.temp !== undefined ? s.temp + "°" : ""
    glyphButton: true                    // btop, as F12 opens it
    onGlyphClicked: { bar.sysVisible = false; bar.openBtop() }

    // The last sample. Kept when the panel closes, so it opens at its full
    // height on old numbers and the new ones land 0.3 s later.
    property var s: ({})
    readonly property var cores: s.cores || []

    Process {
        command: [p.bar.sideScriptDir + "/sys-stats.py", "2"]
        running: p.bar.sysVisible
        stdout: SplitParser { onRead: (line) => {
            try { p.s = JSON.parse(line) } catch (e) { console.warn("system panel: bad sample", e) }
        } }
    }

    // Binary units under btop's short names, as it shows them here.
    function size(b) {
        const g = b / 1073741824
        return g >= 100 ? Math.round(g) + "G" : g >= 1 ? g.toFixed(1) + "G" : Math.round(b / 1048576) + "M"
    }
    function part(m) { return m ? m.used / m.total : 0 }
    function of(m) { return m ? size(m.used) + " / " + size(m.total) : "" }

    PkReveal {
        shown: p.cores.length === 0
        PkNote { text: "Reading…"; horizontalAlignment: Text.AlignHCenter }
    }

    PkReveal {
        shown: p.cores.length > 0

        PkWell {
            implicitHeight: cpuCol.implicitHeight + 24
            ColumnLayout {
                id: cpuCol
                anchors { left: parent.left; right: parent.right; top: parent.top; topMargin: 12; leftMargin: 15; rightMargin: 15 }
                spacing: 9
                PkMeter {
                    label: "CPU"
                    value: p.s.cpu || 0
                    hot: value >= 0.9
                    sub: p.s.ghz ? p.s.ghz.toFixed(1) + " GHz" : ""
                }
                // One bar a thread, in the kernel's order: on this Intel the
                // P-cores' twelve, then the eight E-cores, dimmer.
                Row {
                    id: threads
                    Layout.fillWidth: true
                    Layout.preferredHeight: 44
                    spacing: p.cores.length > 32 ? 1 : 4
                    Repeater {
                        model: p.cores.length
                        delegate: Rectangle {
                            id: th
                            required property int index
                            readonly property var core: p.cores[index] || ({ load: 0, small: false })
                            width: (threads.width - (p.cores.length - 1) * threads.spacing) / p.cores.length
                            height: threads.height
                            radius: Math.min(4, width / 2)
                            color: Pk.trace
                            Rectangle {
                                anchors.bottom: parent.bottom
                                width: parent.width; radius: parent.radius
                                height: Math.max(3, parent.height * th.core.load)
                                Behavior on height { NumberAnimation { duration: 300; easing.type: Easing.OutCubic } }
                                color: th.core.load >= 0.9 ? Pk.danger : th.core.small ? Pk.dim : Pk.text
                            }
                        }
                    }
                }
                RowLayout {
                    id: legend
                    readonly property int small: p.cores.filter(c => c.small).length
                    visible: small > 0
                    Layout.fillWidth: true
                    spacing: 0
                    PkText {
                        Layout.preferredWidth: (p.cores.length - legend.small) * (threads.width + threads.spacing) / Math.max(1, p.cores.length)
                        text: "Performance"; color: Pk.dim; font.pixelSize: Pk.fsTiny
                    }
                    PkText { Layout.fillWidth: true; text: "Efficiency"; color: Pk.dim; font.pixelSize: Pk.fsTiny }
                }
            }
        }

        PkWell {
            implicitHeight: memCol.implicitHeight + 24
            ColumnLayout {
                id: memCol
                anchors { left: parent.left; right: parent.right; top: parent.top; topMargin: 12; leftMargin: 15; rightMargin: 15 }
                spacing: 9
                PkMeter { label: "RAM"; value: p.part(p.s.ram); hot: value >= 0.9; sub: p.of(p.s.ram) }
                PkMeter { visible: !!p.s.swap; label: "Swap"; value: p.part(p.s.swap); hot: value >= 0.9; sub: p.of(p.s.swap) }
                PkMeter { label: "Disk"; value: p.part(p.s.disk); hot: value >= 0.9; sub: p.of(p.s.disk) }
            }
        }

        // Whatever of these the machine has, each an equal share of the row.
        RowLayout {
            id: tiles
            readonly property var items: {
                const out = []
                if (p.s.fan !== undefined) out.push({ k: "Fan", v: p.s.fan > 0 ? p.s.fan + " rpm" : "Off" })
                if (p.s.ssd !== undefined) out.push({ k: "SSD", v: p.s.ssd + "°" })
                // On battery this is the one that matters: awake, it drains.
                if (p.s.dgpu !== undefined) out.push({ k: "NVIDIA", v: p.s.dgpu ? "Awake" : "Asleep" })
                return out
            }
            visible: items.length > 0
            Layout.fillWidth: true
            spacing: Pk.gap
            Repeater {
                model: tiles.items.length
                delegate: PkWell {
                    id: tile
                    required property int index
                    readonly property var item: tiles.items[index] || ({ k: "", v: "" })
                    Layout.preferredWidth: 1
                    implicitHeight: 50
                    Column {
                        anchors.centerIn: parent
                        spacing: 2
                        PkText { anchors.horizontalCenter: parent.horizontalCenter; text: tile.item.v; font.weight: Font.Bold }
                        PkText { anchors.horizontalCenter: parent.horizontalCenter; text: tile.item.k; color: Pk.dim; font.pixelSize: Pk.fsTiny }
                    }
                }
            }
        }

        RowLayout {
            Layout.fillWidth: true
            spacing: Pk.gap
            Top {
                title: "Top CPU"; rows: p.s.topCpu || []
                show: (r) => (r.percent < 10 ? r.percent.toFixed(1) : Math.round(r.percent)) + "%"
            }
            Top { title: "Top memory"; rows: p.s.topMem || []; show: (r) => p.size(r.bytes) }
        }
    }

    // Two small cards side by side, like the tiles above them. The first cut,
    // one full-width table, was "too raw"; a filled capsule per program was
    // "too much" (Ahaan, 2026-12-27). How many processes a program has went
    // too: it is what the width had no room for.
    //
    // Always three lines: an idle machine can have fewer programs using any
    // CPU, and the card must not change height every two seconds.
    component Top: PkWell {
        id: t
        property string title: ""
        property var rows: []
        property var show: (r) => ""
        Layout.preferredWidth: 1         // equal halves
        implicitHeight: col.implicitHeight + 24
        ColumnLayout {
            id: col
            anchors { left: parent.left; right: parent.right; top: parent.top; topMargin: 12; leftMargin: 14; rightMargin: 14 }
            spacing: 6
            PkText { text: t.title; color: Pk.dim; font.pixelSize: Pk.fsTiny; Layout.bottomMargin: 1 }
            Repeater {
                model: 3
                delegate: RowLayout {
                    id: line
                    required property int index
                    readonly property var row: t.rows[index] || null
                    Layout.fillWidth: true
                    spacing: 6
                    PkText { Layout.fillWidth: true; text: line.row ? line.row.name : " "; font.pixelSize: Pk.fsSmall }
                    PkText { text: line.row ? t.show(line.row) : ""; font.pixelSize: Pk.fsSmall; font.weight: Font.Bold }
                }
            }
        }
    }
}
