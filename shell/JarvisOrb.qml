// JarvisOrb.qml — EVE's face: the orb that is the assistant on screen.
//
// One component, drawn at any size. There is one of her (Bar.qml's eveFly):
// 16 px resting in the bar, 26 beside her name on a card, 64 in the middle of
// the home card, and flying between them.
//
// ── The design (2026-10-06) ──────────────────────────────────────────────
// From two references Ahaan sent (a white sphere with black capsule eyes; the
// "Grok Bot" disc), then: "eyes straight normally", "nice and big", "blink
// these long eyes", "morph into other shapes like >< and -- and circles like
// the agent bar bot", "super natural looking and cute AI types". So:
//
//   - a plain col7 disc (the bar's text colour, the agents bot's fill) with
//     big Theme.bg eyes that read as cut-outs on the bar's island;
//   - the eyes are one of three SHAPES, and every state is a shape plus where
//     the eyes are looking:
//         capsule  tall and upright — at rest, and thinking (glancing about)
//         circle   wide, like the agents bot — waiting on an answer
//         dash     – –  — something went wrong
//     A change of shape is a MORPH, not a cut: the blob's width, height and
//     corner radius animate (capsule ⇄ circle ⇄ dash are all one rounded
//     rectangle);
//   - "done" has NO shape of its own: she goes back to the open capsules
//     and hops. It was > < and then smile arcs with a blush; Ahaan,
//     2026-11-03: "Just open eyes is better than other emotes. I only want
//     the circle and eyes." So the face is the disc and the eyes, nothing
//     else is ever drawn on it;
//   - FEELINGS (2026-12-22, Ahaan: "some more emotions. Lean towards more
//     positive ones"): how a reply felt, picked by EVE herself (chat.py's
//     [mood:…] tag). Nine bright ones, happy included, to two gentle ones.
//     The rule above holds: no mouth, no blush, no arcs. A feeling is a short
//     run of BEATS — eye size, gaze, a blink, a wink, a hop — and then she is
//     back to open eyes and still. In the bar she is 16 px, where an eye is
//     2.4 px wide, so it is the movement that reads there, not the shape;
//   - she blinks — a squash to a slit and a slightly springy reopen, now and
//     then twice — and glances while idle, on randomised clocks, so the face
//     is never on a visible loop.
//
// ── Why nothing here is a Behavior ───────────────────────────────────────
// Pose and blink both shape the eye's height, so they are separate factors —
// eyeH * blinkK — each with exactly one animation writing it. Bar.qml's fifth
// toolkit trap: a Behavior cannot be stopped, so two animations on one
// property both write it every frame and the face settles at a size nothing
// chose. Rotation is gone entirely: "the eyes are turning on a pivot, real
// weird" — eyes move and change shape; they do not spin.
import QtQuick
import QtQuick.Shapes

Item {
    id: orb

    // idle | think | ask | error, or a feeling (a key of `feelings`)
    property string mood: "idle"
    // Glance about once a feeling is over, as "idle" does. The home card's orb
    // only: a reply can rest in the bar for hours, and each glance is a redraw.
    property bool lively: false
    // On her way somewhere (Bar.qml's eveFly): a feeling waits, and plays when
    // she lands, where there is a face big enough to see it on.
    property bool hold: false
    onHoldChanged: if (feelings[mood] !== undefined) play()
    property real headSize: 16

    readonly property color skin: Theme.col7
    readonly property color ink: Theme.bg

    implicitWidth: headSize
    implicitHeight: headSize

    // ── pose, all in head diameters so it scales ───────────────────────
    property real eyeW: 0.15
    property real eyeH: 0.36
    property real gazeX: 0
    property real gazeY: 0
    property real skew: 0        // the right eye bigger and the left smaller, or the reverse
    property real blinkK: 1      // owned by the blink animations alone
    property real winkK: 1       // the right eye's own lid; owned by `wink` alone

    readonly property real dia: headSize
    readonly property real eyeDX: 0.19

    function _pose(w, h, gx, gy, ms, sk) {
        poseAnim.stop()
        aw.to = w; ah.to = h; ax.to = gx; ay.to = gy; ak.to = sk || 0
        for (const a of [aw, ah, ax, ay, ak]) a.duration = ms
        poseAnim.start()
    }
    function _look(gx, gy, ms) {      // move without changing shape
        _pose(eyeW, eyeH, gx, gy, ms, skew)
    }
    ParallelAnimation {
        id: poseAnim
        NumberAnimation { id: aw; target: orb; property: "eyeW";  easing.type: Easing.OutBack; easing.overshoot: 1.2 }
        NumberAnimation { id: ah; target: orb; property: "eyeH";  easing.type: Easing.OutBack; easing.overshoot: 1.2 }
        NumberAnimation { id: ax; target: orb; property: "gazeX"; easing.type: Easing.InOutSine }
        NumberAnimation { id: ay; target: orb; property: "gazeY"; easing.type: Easing.InOutSine }
        NumberAnimation { id: ak; target: orb; property: "skew";  easing.type: Easing.InOutSine }
    }

    // ── blinking ────────────────────────────────────────────────────────
    // A squash to a slit, held a beat, and a reopen with a little spring —
    // the shape a cartoon eye blinks with. Sometimes twice.
    SequentialAnimation {
        id: blink
        NumberAnimation { target: orb; property: "blinkK"; to: 0.12; duration: 65;  easing.type: Easing.InQuad }
        PauseAnimation  { duration: 35 }
        NumberAnimation { target: orb; property: "blinkK"; to: 1.0;  duration: 150; easing.type: Easing.OutBack; easing.overshoot: 1.6 }
    }
    SequentialAnimation {
        id: doubleBlink
        NumberAnimation { target: orb; property: "blinkK"; to: 0.12; duration: 60; easing.type: Easing.InQuad }
        NumberAnimation { target: orb; property: "blinkK"; to: 1.0;  duration: 90; easing.type: Easing.OutQuad }
        PauseAnimation  { duration: 90 }
        NumberAnimation { target: orb; property: "blinkK"; to: 0.12; duration: 60; easing.type: Easing.InQuad }
        NumberAnimation { target: orb; property: "blinkK"; to: 1.0;  duration: 150; easing.type: Easing.OutBack; easing.overshoot: 1.6 }
    }
    // One eye, held shut long enough to be a wink and not half a blink.
    SequentialAnimation {
        id: wink
        NumberAnimation { target: orb; property: "winkK"; to: 0.12; duration: 80;  easing.type: Easing.InQuad }
        PauseAnimation  { duration: 260 }
        NumberAnimation { target: orb; property: "winkK"; to: 1.0;  duration: 190; easing.type: Easing.OutBack; easing.overshoot: 1.6 }
    }
    readonly property bool canBlink: mood !== "error"
    Timer {
        interval: 2800; repeat: true
        running: orb.visible && orb.canBlink
        onTriggered: {
            interval = 2200 + Math.random() * 3600
            if (blink.running || doubleBlink.running) return
            (Math.random() < 0.18 ? doubleBlink : blink).restart()
        }
    }
    function blinkNow() { blink.restart() }

    // ── idle life: the occasional glance ────────────────────────────────
    Timer {
        interval: 4000; repeat: true
        running: orb.visible && !orb.acting && (orb.mood === "idle" || (orb.lively && orb.feelings[orb.mood] !== undefined))
        onTriggered: {
            interval = 3500 + Math.random() * 4000
            if (Math.random() < 0.45) orb._look(0, 0, 420)                       // back to centre
            else orb._look((Math.random() < 0.5 ? -1 : 1) * 0.06, (Math.random() - 0.6) * 0.06, 380)
        }
    }

    // Thinking: looking about while working something out — side, up, other
    // side — gliding, never turning.
    property int _step: 0
    readonly property var _thinkPath: [[0.08, -0.04], [-0.08, -0.04], [0.06, 0.0], [-0.07, -0.05]]
    Timer {
        interval: 700; repeat: true
        running: orb.mood === "think"
        triggeredOnStart: true
        onTriggered: {
            const p = orb._thinkPath[orb._step++ % orb._thinkPath.length]
            orb._pose(0.15, 0.36, p[0], p[1], 420)
        }
    }

    // A little bob — scale, not position, so it cannot move the orb off the
    // pixel the bar placed it on. The one animation that writes the scale:
    // every size and speed of hop goes through _hop(). 1.2 is the most that
    // fits, 16 px in the bar's 20 px slot.
    SequentialAnimation {
        id: hop
        NumberAnimation { id: hopUp;   target: body; property: "scale"; duration: 130; easing.type: Easing.OutQuad }
        NumberAnimation { id: hopDown; target: body; property: "scale"; to: 1.0; duration: 280; easing.type: Easing.OutBack }
    }
    function _hop(size, up, down) {
        hop.stop()
        hopUp.to = Math.min(1.2, size); hopUp.duration = up || 130; hopDown.duration = down || 280
        hop.start()
    }

    // ── feelings ────────────────────────────────────────────────────────
    // Each is a list of beats, played once by beatTimer. A beat:
    //   t      ms until the next one
    //   eyes   [width, height, gaze x, gaze y, skew] in `ms`; absent = as is
    //   hop    [size, ms up, ms down]
    //   blink  1 or 2;  wink  true
    // The names are chat.py's MOODS: a new one goes in both. One missing here
    // is played as happy.
    readonly property var feelings: ({
        // open capsules + a hop: "done", and a reply with no feeling given
        happy:   [{ t: 600,  eyes: [0.15, 0.36, 0, 0], ms: 340, hop: [1.14] }],
        // wide and tall, three quick hops, a flutter
        excited: [{ t: 330,  eyes: [0.19, 0.41, 0, -0.03], ms: 160, hop: [1.2, 90, 190] },
                  { t: 330,  hop: [1.2, 90, 190] },
                  { t: 900,  hop: [1.2, 90, 240], blink: 2 },
                  { t: 1500, eyes: [0.18, 0.39, 0, -0.01], ms: 260, hop: [1.12] }],
        // chin up: a slow swell, held
        proud:   [{ t: 1700, eyes: [0.16, 0.39, 0, -0.07], ms: 460, hop: [1.17, 420, 900] },
                  { t: 1500, blink: 1 }],
        // big round eyes and a heartbeat, lub-dub
        love:    [{ t: 210,  eyes: [0.25, 0.28, 0, 0], ms: 380, hop: [1.09, 80, 120] },
                  { t: 850,  hop: [1.17, 100, 420] },
                  { t: 210,  hop: [1.09, 80, 120] },
                  { t: 850,  hop: [1.17, 100, 420] },
                  { t: 210,  blink: 1, hop: [1.09, 80, 120] },
                  { t: 1100, hop: [1.17, 100, 420] }],
        // a look to the side, a wink, and the other side
        playful: [{ t: 380,  eyes: [0.16, 0.37, -0.07, -0.02], ms: 220 },
                  { t: 850,  eyes: [0.17, 0.37, 0.03, 0], ms: 200, wink: true, hop: [1.12] },
                  { t: 600,  eyes: [0.16, 0.37, 0.07, -0.02], ms: 240 },
                  { t: 1000, eyes: [0.17, 0.37, 0, 0], ms: 220, wink: true, hop: [1.12] }],
        // leaning in: the eye on the side she looks to is the bigger one
        curious: [{ t: 1000, eyes: [0.18, 0.37, 0.07, -0.06, 0.14], ms: 300 },
                  { t: 1000, eyes: [0.18, 0.37, -0.07, -0.05, -0.14], ms: 340 },
                  { t: 1100, eyes: [0.20, 0.36, 0, 0.01], ms: 300, blink: 2 }],
        // whoa: round and huge at once, then a disbelieving double blink
        amazed:  [{ t: 1300, eyes: [0.28, 0.32, 0, -0.02], ms: 150, hop: [1.18, 100, 420] },
                  { t: 1500, blink: 2 }],
        // soft lids and two slow breaths
        calm:    [{ t: 1700, eyes: [0.16, 0.25, 0, 0.02], ms: 650, hop: [1.06, 750, 900] },
                  { t: 1700, blink: 1, hop: [1.06, 750, 900] }],
        // looks away, peeks back, looks away again
        shy:     [{ t: 950,  eyes: [0.15, 0.27, -0.08, 0.09], ms: 300 },
                  { t: 480,  eyes: [0.15, 0.32, 0.02, -0.01], ms: 200 },
                  { t: 950,  eyes: [0.15, 0.27, -0.08, 0.09], ms: 220, blink: 1 },
                  { t: 700,  eyes: [0.15, 0.34, 0, 0], ms: 420, hop: [1.08] }],
        // the two gentle ones: one eyebrow's worth of doubt, and eyes down
        unsure:  [{ t: 1100, eyes: [0.17, 0.31, 0.05, -0.03, 0.24], ms: 320 },
                  { t: 1100, eyes: [0.17, 0.31, -0.05, -0.03, -0.24], ms: 360 },
                  { t: 600,  blink: 1 }],
        sorry:   [{ t: 1700, eyes: [0.15, 0.27, 0, 0.09], ms: 560 },
                  { t: 1500, blink: 1 }],
    })
    property var _beats: []
    property int _beat: 0
    readonly property bool acting: beatTimer.running
    Timer {
        id: beatTimer
        onTriggered: orb._nextBeat()
    }
    function _nextBeat() {
        // Over: open eyes, and nothing left running but the blink.
        if (_beat >= _beats.length) { _pose(0.15, 0.36, 0, 0, 380); return }
        const b = _beats[_beat++]
        if (b.eyes) _pose(b.eyes[0], b.eyes[1], b.eyes[2], b.eyes[3], b.ms, b.eyes[4])
        if (b.hop) _hop(b.hop[0], b.hop[1], b.hop[2])
        if (b.wink) wink.restart()
        // Not over a blink of her own already under way: two animations on
        // one lid is the trap at the top of this file.
        if (b.blink && !blink.running && !doubleBlink.running) (b.blink === 2 ? doubleBlink : blink).restart()
        beatTimer.interval = b.t
        beatTimer.restart()
    }

    function play() {
        beatTimer.stop()
        switch (mood) {
        case "think": break                                                 // the timer drives it
        case "ask":   _pose(0.22, 0.22, 0, 0.05, 300); blinkNow(); break   // circles, looking down at the card
        case "error": _pose(0.24, 0.07, 0, 0.05, 280); break               // – –
        case "idle":  _pose(0.15, 0.36, 0, 0, 340); break                  // tall capsules
        default:
            _beats = hold ? [] : feelings[mood] || feelings.happy
            _beat = 0
            _nextBeat()                                                    // none: open eyes
        }
    }
    onMoodChanged: play()
    // Shown again is the moment to show it, also when the mood is the same one.
    onVisibleChanged: if (visible) play(); else beatTimer.stop()

    Item {
        id: body
        anchors.centerIn: parent
        width: orb.dia; height: orb.dia

        // The disc under the CurveRenderer, as the agents bot draws its head:
        // the bar has no multisampling, and a radius'd 14 px circle measured
        // as a stepped edge. Ahaan: "make sure the edge is clean".
        Shape {
            anchors.fill: parent
            preferredRendererType: Shape.CurveRenderer
            ShapePath {
                fillColor: orb.skin
                strokeColor: "transparent"
                strokeWidth: 0
                PathAngleArc {
                    centerX: orb.dia / 2; centerY: orb.dia / 2
                    radiusX: orb.dia / 2; radiusY: orb.dia / 2
                    startAngle: 0; sweepAngle: 360
                }
            }
        }

        Repeater {
            model: [-1, 1]
            delegate: Item {
                id: eye
                required property int modelData
                readonly property int side: modelData
                readonly property real big: 1 + side * orb.skew
                readonly property real lid: orb.blinkK * (side > 0 ? orb.winkK : 1)
                width: orb.dia * 0.4; height: width
                x: orb.dia / 2 + side * orb.eyeDX * orb.dia + orb.gazeX * orb.dia - width / 2
                y: orb.dia / 2 - orb.dia * 0.03 + orb.gazeY * orb.dia - height / 2

                // The blob: capsule, circle or dash — one rounded rectangle.
                Rectangle {
                    anchors.centerIn: parent
                    width: orb.eyeW * orb.dia * big
                    height: Math.max(orb.dia * 0.035, orb.eyeH * orb.dia * big * lid)
                    radius: Math.min(width, height) / 2
                    color: orb.ink
                    antialiasing: true
                }
            }
        }
    }
}
