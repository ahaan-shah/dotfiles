pragma Singleton

import QtQuick
import Quickshell

// The panel kit's look: the colours and type every bar dropdown is drawn with
// (the Pk*.qml pieces and the seven *Panel.qml, 2026-11-25). The designs were
// settled as images first, under ~/Pictures/panel-ideas/final.
//
// EVERY COLOUR HERE IS THE PALETTE'S. The terracotta in those images was only
// what pywal held that day (Ahaan: "colors will be the system palettes,
// orange is just cuz of pywal rn").
Singleton {
    id: root

    readonly property string font: UiConfig.fontFamily

    readonly property color bg:   Theme.bg
    readonly property color text: Theme.text
    readonly property color dim:   Theme.alpha(Theme.text, 0.60)
    readonly property color faint: Theme.alpha(Theme.text, 0.36)
    readonly property color trace: Theme.alpha(Theme.text, 0.14)   // tracks, hairlines

    // Opaque mixes of text into background rather than alphas: they stack (a
    // capsule on a well on the card) and an alpha would add up where they do.
    // Mixing toward the text also makes the same numbers right on the light
    // palettes, where a surface has to darken.
    function mix(t) { return Qt.tint(root.bg, Theme.alpha(root.text, t)) }
    readonly property color well:     mix(0.075)   // an inset area
    readonly property color raised:   mix(0.15)    // a button or capsule in one
    // Pointed at: the selected grey, a step brighter, and no outline; that is
    // the chosen one's alone (Ahaan, 2026-11-25, after a fainter grey read as
    // dull and the accent as wrong).
    readonly property color hover:    mix(0.46)
    readonly property color selected: mix(0.36)    // the chosen pill, a slider's fill
    // The outline of what is chosen. Fill alone read as unfinished (Ahaan,
    // 2026-11-25).
    readonly property color edge:     mix(0.88)
    readonly property real edgeW: 1.5

    // The one highlight: the live connection, the selected device, "now".
    // Slot 9 is the system's accent (map, theme: it is the accent in all 22
    // palettes), but it is documented as a FILL: pywal promises nothing about
    // it, and here it has to read as a 2 px line and a small dot. On the day
    // this was written it was #8a8c7c, chroma 0.06, a grey no different from
    // the dim text. So: slot 9 when it is an actual colour that stands off the
    // background, else the most colourful of slots 2-6 that does (not 1: it is
    // red in every palette, and red is `danger` below), else slot 9
    // anyway (vantablack, white: no colour to find, and that is their point).
    readonly property color accent: {
        const c9 = Theme.accent
        if (root.chroma(c9) >= 0.15 && root.contrast(c9) >= 2.5) return c9
        let best = c9, n = 0.15
        for (const s of [WalColors.color2, WalColors.color3,
                         WalColors.color4, WalColors.color5, WalColors.color6]) {
            const c = Qt.color(s), k = root.chroma(c)
            if (k >= n && root.contrast(c) >= 3) { best = c; n = k }
        }
        return best
    }
    // Trouble: a low battery, Forget, an error. Not Theme.danger, whose
    // #e0796f cannot be told from a terracotta accent; low battery and
    // "selected" both reading orange was the clash found in the mock-ups.
    readonly property color danger: "#f0524a"

    function chroma(c) { return Math.max(c.r, c.g, c.b) - Math.min(c.r, c.g, c.b) }
    function lin(v) { return v <= 0.03928 ? v / 12.92 : Math.pow((v + 0.055) / 1.055, 2.4) }
    function lum(c) { return 0.2126 * lin(c.r) + 0.7152 * lin(c.g) + 0.0722 * lin(c.b) }
    function contrast(c) {
        const a = root.lum(c), b = root.lum(root.bg)
        return (Math.max(a, b) + 0.05) / (Math.min(a, b) + 0.05)
    }

    readonly property int width: 350
    readonly property int pad: 14
    readonly property int gap: 8
    readonly property int radius: 28        // the card
    readonly property int wellRadius: 18
    readonly property int motion: Theme.motion
    readonly property int motionSize: 260   // a panel's parts opening and closing
    readonly property int motionHover: 120
    readonly property int motionGlide: 170  // the highlight, option to option

    readonly property int fsTitle: 15
    readonly property int fsBody: 12
    readonly property int fsSmall: 11
    readonly property int fsTiny: 10

    // Material-range codepoints, never pasted glyphs (map, traps).
    function g(cp) { return String.fromCodePoint(cp) }

    // Detached, and wl-copy's output thrown away: it forks a selection server
    // that would otherwise hold the pipe (SIGPIPE rule).
    function copy(s) {
        Quickshell.execDetached(["sh", "-c", "printf %s \"$1\" | wl-copy >/dev/null 2>&1", "sh", s])
    }
}
