// JarvisCard.qml — what the bar's centre island grows down to show.
//
// It is drawn INSIDE the island (Bar.qml, Island.belowData), not as a card
// hung under it, because Ahaan's spec is that the island itself expands — one
// shape getting taller, no seam where a second surface meets it. So this item
// has no background and no border of its own: those are the island's.
//
// It reports `wantHeight`, what it would like; the island grants what fits and
// the reply scrolls inside whatever it is given.
//
// Since EVE became Claude (2026-10-20) there are these kinds of card:
//   home     nothing asked yet: her face, a greeting, the message box, and
//            the chat list under it (2026-12-22, it replaced the pill)
//   status   the spinner words while she works, dropped down on their own:
//            the header alone, her face and the words beside her name
//   reply    Claude's answer, Markdown, streaming in and then staying put
//   approve  a command Claude wants to run, with No / Yes (manual mode)
//   error    what went wrong, for a few seconds
//   limit    out of usage: who answers instead (EveSwitch, 2026-12-23). The
//            home card has the same board while the limit lasts
// The planner's cards (pick, password, preview, search sources) went with it.
//
// Typography is the settings card's (Theme.font, fsRow/fsSub), not the bar's,
// because what is in here is read like a card, not glanced at like a label.
//
// 2026-12-19, the reading redesign (Ahaan, off a mockup of five versions:
// "Id like all of it"). What made easy answers hard to read was measured
// off this file: prose in the shell's monospace at 14 px, Qt's ~1.2 line
// height, ~85 characters a line at 760 px, body at 92 % and bold only a
// colour change, 10 px between every block. Now: the reply is set in
// Theme.eveFont (Settings -> AI -> Font; System font = the shell's) at
// 15 px with 155 % line height, in a 640 px card (Bar.qml); the first short
// paragraph is the answer, at 17 px (Ahaan: "a tad bit smaller" than the
// mockup's 19); numbered steps get badges, Note/Warning quotes and
// "**If …:**" quotes become panels, a closing Sources line becomes chips,
// and your prompt is a quiet "YOU" header over a hairline. The shapes are
// EveMarkdown.blocks()'s; chat.py's prompt asks for them.
import QtQuick
import QtQuick.Effects
import Quickshell
import "EveMarkdown.js" as Md

Item {
    id: card

    property var r: JarvisState.current
    // The conversation has read something local (chat.py's header): no
    // remote image is loaded and no web link is clickable, because either
    // would send whatever its URL spells out.
    readonly property bool sealed: !!(r && r.sealed)
    readonly property string kind: r ? r.kind : ""
    property real maxHeight: 400
    // 20, from 16: the redesign's calmer card. Bar.qml's reply box uses the
    // same inset (jcReplyBox.pad) so its edges line up with the text.
    readonly property real pad: 20
    // How far a step's text (and a code block under it) sits from the margin.
    readonly property real stepIndent: 36
    // A finished reply keeps a strip free at its bottom for the reply box,
    // which Bar.qml draws there from the catcher window (it is the surface
    // that can hold the keyboard).
    readonly property real inputRoom: kind === "reply" && r && !r.streaming ? 38 + 12 : 0
    readonly property real wantHeight: kind === "home"
        ? JarvisState.homeHeight + (JarvisState.listOpen ? JarvisState.listHeight : 0)
        : oneLine ? Math.max(headFull, headText.implicitHeight + 26)
        : col.y + col.implicitHeight + pad + inputRoom

    // ── the header, and where her face goes (2026-12-22) ────────────────
    // Ahaan: "when i open the agent panel, the eve orb floats into the place
    // it was at before ... (beside its name). it was bigger and it would be
    // easier to see these emotions and it feels like im talking to eve too.
    // Then when i close the panel eve goes back to the bar". There is ONE of
    // her: Bar.qml's eveFly draws the orb and flies it between the bar and the
    // two places given here, so the card only leaves the room. On the home
    // card that is the middle, big; two faces there was what took the one
    // beside the name out (a5df3d3).
    //
    // The header is on every card but keeps still while what is under it
    // cross-fades (`fade`, the content's opacity, was the whole card's), so
    // she and her name hold their place from the thinking words to the answer.
    // headT is eveFly's way from the middle (0) to beside the name (1); the
    // name makes room by it.
    property real fade: 1
    property real headT: 0
    readonly property real homeOrb: 64
    // 26, from 36 (Ahaan, 2026-12-22): "wayy to huge and draws attention from
    // the work". Still well over the bar's 16; the row came down with her.
    readonly property real headOrb: 26
    readonly property real headFull: 50
    readonly property point homeDock: Qt.point(width / 2, homeCol.y + homeOrb / 2)
    readonly property point headDock: Qt.point(pad + headOrb / 2, headFull / 2)
    // What she is doing, or what went wrong, is said beside her name.
    readonly property bool oneLine: kind === "status" || kind === "error"
    // Out of usage, on this card: said beside her name too, in the same words
    // on the card a message was refused on and on the home card after it.
    readonly property var limit: kind === "limit" ? r.limit
        : kind === "home" && JarvisState.blocked ? JarvisState.limitOf(JarvisState.provider) : null
    Item {
        id: head
        readonly property real cy: 27 + (card.headDock.y - 27) * card.headT
        x: card.pad
        width: parent.width - card.pad * 2
        height: card.headFull
        Text {
            id: eveLbl
            // Out of the way before she lands on it: at her own pace the orb
            // covered the name for the last few frames.
            x: (card.headOrb + 10) * Math.min(1, card.headT * 1.8)
            y: head.cy - height / 2
            text: "EVE"
            font.family: Theme.eveFont; font.pixelSize: Theme.fsRow - 1
            font.weight: Font.DemiBold; font.letterSpacing: 0.8
            color: Theme.accent
        }
        Text {
            id: headText
            anchors.left: eveLbl.right; anchors.leftMargin: 10
            anchors.right: modelChip.left; anchors.rightMargin: 12
            y: Math.max(12, head.cy - height / 2)
            // One status goes and the next comes, instead of a cut (Ahaan,
            // 2026-12-24: "natural and slower"). `said` is what is drawn;
            // everything that is not a status changes at once, as before.
            property real there: 1
            readonly property string word: card.oneLine && card.r && card.r.msg ? card.r.msg : ""
            property string said: ""
            onWordChanged: {
                // r's own kind: card.kind can still be the last card's here.
                if (card.r && card.r.kind === "status" && said !== "") { turnOver.restart(); return }
                turnOver.stop(); there = 1; said = word
            }
            SequentialAnimation {
                id: turnOver
                NumberAnimation { target: headText; property: "there"; to: 0; duration: 220; easing.type: Easing.InOutSine }
                ScriptAction { script: headText.said = headText.word }
                NumberAnimation { target: headText; property: "there"; to: 1; duration: 420; easing.type: Easing.InOutSine }
            }
            opacity: card.fade * there
            // Nothing for a new chat, and nothing when the title is only the
            // prompt under it over again: a chat is named after its first
            // message (chat.py title_of).
            readonly property string title: {
                const t = JarvisState.sessionTitle
                const q = card.r && card.r.query ? card.r.query.replace(/\s+/g, " ").trim() : ""
                return card.kind === "reply" && t !== "" && q.indexOf(t.replace(/…$/, "")) === 0 ? "" : t
            }
            text: card.limit ? JarvisState.limitText(card.limit) : card.oneLine ? said : title
            textFormat: Text.PlainText
            wrapMode: card.kind === "error" ? Text.Wrap : Text.NoWrap
            maximumLineCount: card.kind === "error" ? 3 : 1
            elide: Text.ElideRight
            font.family: Theme.eveFont; font.pixelSize: Theme.fsRow - 1
            // The status is quieter than a result: it is what she is doing,
            // not what she found.
            color: card.kind === "error" || card.limit ? Theme.danger : card.kind === "status" ? Theme.dim : Theme.alpha(Theme.text, 0.7)
        }
        Rectangle {
            id: modelChip
            visible: !JarvisState.noAi
            anchors.right: parent.right
            y: head.cy - height / 2
            width: modelLbl.implicitWidth + 18; height: 22
            radius: 11
            color: Theme.alpha(Theme.text, 0.06)
            Text {
                id: modelLbl
                anchors.centerIn: parent
                text: JarvisState.chosen.name
                font.family: Theme.eveFont; font.pixelSize: Theme.fsSub
                color: Theme.dim
            }
        }
    }
    Connections {
        target: JarvisState
        function onListOpenChanged() { if (card.kind === "home") card.glide() }
    }

    // A drop on the island while a finished reply is up: the reply box sits
    // over this card's bottom strip, but it is drawn by the catcher window,
    // whose input region has the island cut out — so a drag over the box
    // arrives HERE, on the bar's surface. Same handling as the catcher's.
    DropArea {
        anchors.fill: parent
        enabled: card.kind === "home" || (card.kind === "reply" && !!card.r && !card.r.streaming)
        onEntered: drag => { drag.accepted = drag.hasUrls || drag.hasText; JarvisState.dragOver = drag.accepted }
        onExited: JarvisState.dragOver = false
        onDropped: drop => { JarvisState.dragOver = false; card.dropped(drop) }
    }
    signal dropped(var drop)
    // The card is about to change size on its own (the prompt opening):
    // Bar.qml lets the island glide to it instead of snapping.
    signal glide()

    // ── copying ─────────────────────────────────────────────────────────
    // The reply's prose and code are read-only TextEdits, so a drag selects
    // — but this card is drawn on the BAR's surface, which never holds the
    // keyboard (the catcher does; Bar.qml jarvisCatch says why). So Ctrl+C
    // never reached the selection: it went to the reply box, which had
    // nothing selected, and nothing was copied. Now the catcher's keys copy
    // JarvisState.selection on Ctrl+C, and a selection starting raises
    // `selecting` so Bar.qml makes sure the keys are on the catcher at all.
    //
    // One selection across the whole reply (2026-12-20, Ahaan: copying
    // "only works line by line ... I want to be able to copy the entire
    // thing"). Each block is its own TextEdit, and a TextEdit's own drag
    // stops at its edges. So the card watches every press and drag itself
    // (selPoint, a PASSIVE PointHandler: it never takes the press from a
    // TextEdit, a link or a copy button) and, once a drag leaves the block it
    // started in, sets each block's selection: the first from the press to
    // its end, the ones between whole, the last from its start to the mouse.
    // A press anywhere in the card, empty space included, clears what was
    // selected (Ahaan: "clicking anywhere in eves box should work"), except
    // in the block pressed, which handles its own (a double-click's word).
    //
    // Every TextEdit of a reply registers in `editors` (Prose, a code
    // block's text). What is selected, in reading order, goes to
    // JarvisState.selection, because the catcher cannot reach this card by
    // id (it is inside the bar's per-screen Variants delegate).
    property var editors: []
    function addEditor(e) { editors.push(e) }
    function dropEditor(e) { const i = editors.indexOf(e); if (i >= 0) editors.splice(i, 1) }
    // Where each live editor is, in card coordinates, in reading order:
    // top to bottom, and left to right within a row (a table's cells).
    function laidOut() {
        const g = []
        for (const e of editors) {
            if (!e || !e.visible || e.width <= 0) continue
            const p = e.mapToItem(card, 0, 0)
            g.push({ e: e, x: p.x, y: p.y, w: e.width, h: e.height })
        }
        g.sort((a, b) => Math.abs(a.y - b.y) < 2 ? a.x - b.x : a.y - b.y)
        return g
    }
    // A point as (editor, character): the editor under it; else one level
    // with it, nearest across; else, in a gap, the start of the next one
    // down (or the end of the last).
    function docPos(g, pt) {
        let best = -1, dx = 1e9
        for (let i = 0; i < g.length; i++) {
            if (pt.y < g[i].y || pt.y >= g[i].y + g[i].h) continue
            const d = pt.x < g[i].x ? g[i].x - pt.x : pt.x > g[i].x + g[i].w ? pt.x - g[i].x - g[i].w : 0
            if (d < dx) { dx = d; best = i }
        }
        if (best >= 0) {
            const q = g[best]
            return { i: best, pos: q.e.positionAt(Math.max(0, Math.min(q.w - 1, pt.x - q.x)), pt.y - q.y) }
        }
        for (let i = 0; i < g.length; i++) if (g[i].y > pt.y) return { i: i, pos: 0 }
        return g.length ? { i: g.length - 1, pos: g[g.length - 1].e.length } : null
    }
    function before(a, b) { return a.i < b.i || (a.i === b.i && a.pos <= b.pos) }
    function selectSpan(a, b) {
        const g = laidOut()
        const pa = docPos(g, a), pb = docPos(g, b)
        if (!pa || !pb) return
        const s0 = before(pa, pb) ? pa : pb, s1 = s0 === pa ? pb : pa
        for (let i = 0; i < g.length; i++) {
            const e = g[i].e
            if (i < s0.i || i > s1.i) { if (e.selectedText !== "") e.deselect() }
            else if (i === s0.i && i === s1.i) e.select(s0.pos, s1.pos)
            else if (i === s0.i) e.select(s0.pos, e.length)
            else if (i === s1.i) e.select(0, s1.pos)
            else e.select(0, e.length)
        }
    }
    function clearSelection(except) {
        for (const e of editors) if (e && e !== except && e.selectedText !== "") e.deselect()
    }
    // The text of every selected block, in reading order: blocks a blank
    // line apart, cells of one table row a tab apart.
    function selectionText() {
        const g = laidOut()
        let out = "", lastY = null
        for (const q of g) {
            const t = q.e.selectedText.replace(/\u2029|\u2028/g, "\n")
            if (t === "") continue
            if (out !== "") out += lastY !== null && Math.abs(q.y - lastY) < 2 ? "\t" : "\n\n"
            out += t
            lastY = q.y
        }
        return out
    }
    function selected() { Qt.callLater(() => JarvisState.selection = card.selectionText()) }
    signal selecting()
    // The mouse let go. selecting() — the catcher taking the keys — runs
    // only now, never mid-drag: takeKeys() is a brief Exclusive grab, and an
    // Exclusive layer gets every pointer event (the trap in memory), which
    // cut a drag off under the mouse. The selection also goes to the primary
    // selection, so a middle-click pastes it whoever holds the keys.
    function settled() {
        const t = selectionText()
        JarvisState.selection = t
        if (t === "") return
        Quickshell.execDetached(["wl-copy", "--primary", "--", t])
        selecting()
    }
    // On a transparent layer OVER the content: a handler on the card itself
    // sat under the TextEdits, which accept the press, so it never saw a
    // drag that began on text (QtTest drag, 2026-12-20). From above, a
    // passive PointHandler is offered the press first, takes nothing, and the
    // press carries on down to the text, the links and the copy buttons.
    Item {
        anchors.fill: parent
        z: 1000
    PointHandler {
        id: selPoint
        acceptedButtons: Qt.LeftButton
        enabled: card.kind === "reply"
        property point anchor
        property bool spanning: false
        property var home: null            // the editor the press landed in
        onActiveChanged: {
            if (active) {
                anchor = point.pressPosition
                spanning = false
                const g = card.laidOut(), h = card.docPos(g, anchor)
                home = h && g[h.i] && anchor.y >= g[h.i].y && anchor.y < g[h.i].y + g[h.i].h
                       && anchor.x >= g[h.i].x && anchor.x < g[h.i].x + g[h.i].w ? g[h.i].e : null
                card.clearSelection(home)
            } else card.settled()
        }
        onPointChanged: {
            if (!active) return
            const p = point.position
            if (!spanning) {
                if (Math.abs(p.x - anchor.x) + Math.abs(p.y - anchor.y) < 4) return
                // Inside the block it started in, that block's own drag is
                // the selection; the card takes over once it leaves (or when
                // it started in a gap, where no block has the drag).
                if (home) {
                    const q = home.mapFromItem(card, p.x, p.y)
                    if (q.x >= 0 && q.x < home.width && q.y >= 0 && q.y < home.height) return
                }
                spanning = true
            }
            card.selectSpan(anchor, p)
        }
    }
    }
    property bool copiedAll: false
    Timer { id: copiedAllTimer; interval: 1500; onTriggered: card.copiedAll = false }
    function copy(t, all) {
        if (!t) return false
        // wl-copy forks its own server and exits; execDetached is not a
        // Process pipe, so the SIGPIPE rule does not bite.
        Quickshell.execDetached(["wl-copy", "--", t])
        if (all) { copiedAll = true; copiedAllTimer.restart() }
        return true
    }
    // A new reply (or a new card) starts with nothing selected. `r` is a
    // new object on every streamed delta too, so "new" is told by what was
    // asked, not by the object.
    property string shownKey: ""
    onRChanged: {
        const key = r ? r.kind + "\u0001" + (r.query || "") + "\u0001" + (r.title || "") : ""
        if (key !== shownKey) {
            shownKey = key
            clearSelection(null)
            JarvisState.selection = ""
            asked.open = false      // each reply starts with its prompt folded
        }
        if (!r || !r.streaming) { fadeT = ({}); replyFlick.follow = true }
        syncBlocks()
    }

    // ── the reply's blocks, kept in place while it streams ──────────────
    // The Repeater used to take Md.blocks(body) as its model: a fresh array
    // on every delta (80 ms apart), so every block was destroyed and made
    // again each time. Its cursor handler went with it, so the pointer
    // flickered between the I-beam and the arrow over text that was not even
    // changing (Ahaan, 2026-12-20, scrolled to the top of a long reply), and
    // a selection could not last. Now the model is a ListModel of empty rows,
    // grown and shrunk to the block count, and each delegate reads its block
    // from blockList by index: a delta re-renders only the block whose text
    // changed. Removed first, assigned, then added, so no delegate reads past
    // the end.
    property var blockList: []
    ListModel { id: blockModel }
    // r.kind, never `kind`: syncBlocks runs from onRChanged, and Qt does not
    // promise the `kind` binding has caught up with the new r by then. A
    // reply that arrives in ONE change (Esc folded the thinking words, the
    // answer landed while hidden) read the old "status", built no blocks,
    // and showed an empty card until browsing away and back (Ahaan,
    // 2026-12-20; reproduced offscreen: one status -> reply change, 0 blocks).
    // While streaming, the next delta always corrected it, which hid this.
    function syncBlocks() {
        const list = r && r.kind === "reply" && r.body ? Md.blocks(r.body) : []
        while (blockModel.count > list.length) blockModel.remove(blockModel.count - 1)
        blockList = list
        while (blockModel.count < list.length) blockModel.append({})
    }

    // ── blocks fading in as they stream ─────────────────────────────────
    // The time a block was first seen is kept here, by index, and a delegate
    // picks its fade up from that age. Written when every delta remade every
    // delegate; with syncBlocks a delegate is made once, so this now only
    // matters when a block changes kind (a Loader swap) mid-fade. Only while streaming: a finished or browsed reply is
    // drawn whole at once.
    property var fadeT: ({})
    readonly property int fadeMs: 240
    function fadeIn(item, i) {
        if (!r || !r.streaming) return
        const now = Date.now()
        if (fadeT[i] === undefined) fadeT[i] = now
        const age = now - fadeT[i]
        if (age >= fadeMs) return
        item.opacity = age / fadeMs
        item.fade.duration = fadeMs - age
        item.fade.start()
    }
    function compFor(t) {
        return t === "code" ? codeBlock : t === "image" ? imageBlock : t === "lead" ? leadBlock
             : t === "step" ? stepBlock : t === "callout" ? calloutBlock : t === "sources" ? sourcesBlock
             : t === "table" ? tableBlock
             : proseBlock
    }

    // ── home: nothing asked yet ─────────────────────────────────────────
    // Ahaan, 2026-12-22, off a friend's panel: a header (EVE, the chat if it
    // is an old one, the model), her face big in the middle over a greeting, and
    // the message box at the bottom. The box is Bar.qml's jcReplyBox, on the
    // surface that can hold the keyboard. Down grows the island and the chats
    // unfold below the box, which stays where it is.
    Item {
        id: home
        visible: card.kind === "home"
        opacity: card.fade
        anchors.fill: parent
        clip: true
        readonly property bool listening: JarvisState.voice && JarvisState.voxState === "recording"

        // The header's line (the header itself is `head`, above).
        Rectangle { id: homeLine; x: card.pad; y: 43; width: parent.width - card.pad * 2; height: 1; color: Theme.hairline }

        // Centred between the header's line and the box.
        // Out of usage: the board in place of her greeting. She waits beside
        // her name (Bar.qml's dockT), and floats back here when one is picked.
        EveSwitch {
            id: homeSwitch
            x: card.pad; width: parent.width - card.pad * 2
            y: homeCol.under + (JarvisState.homeHeight - card.pad - 38 - homeCol.under - height) / 2
            visible: opacity > 0.01
            opacity: JarvisState.blocked ? 1 : 0
            Behavior on opacity { NumberAnimation { duration: 180 } }
            live: home.visible && JarvisState.prompting && JarvisState.blocked
        }
        Column {
            id: homeCol
            // After the board has gone, not across it.
            opacity: homeSwitch.opacity > 0.05 ? 0 : 1
            Behavior on opacity { NumberAnimation { duration: 200 } }
            anchors.horizontalCenter: parent.horizontalCenter
            readonly property real under: homeLine.y + 1
            y: under + (JarvisState.homeHeight - card.pad - 38 - under - height) / 2
            spacing: 0
            Item { width: card.homeOrb; height: card.homeOrb }      // hers: homeDock
            Item { width: 1; height: 18 }
            Text {
                anchors.horizontalCenter: parent.horizontalCenter
                text: !JarvisState.voice ? JarvisState.hint
                    : JarvisState.voxOff ? "Voice typing is off (Settings, Tools)"
                    : home.listening ? "Listening…"
                    : JarvisState.voxState === "transcribing" ? "Writing it down…"
                    : JarvisState.hint
                // On its own: the "Type a message and press Enter" under it
                // went the same day (Ahaan: "useless").
                font.family: Theme.eveFont; font.pixelSize: 19
                color: Theme.alpha(Theme.text, 0.78)
            }
        }

        // "New chat", then her conversations newest first. The selection is
        // the launcher's: one Theme.rowSel wash, no outline (Ahaan: the
        // outlined one "looks cheap"). Always laid out, at its full size, so
        // the island growing over it is all that reveals it.
        Item {
            y: JarvisState.homeHeight
            width: parent.width
            height: JarvisState.listHeight
            visible: home.height > JarvisState.homeHeight + 0.5
            Rectangle { x: card.pad; width: parent.width - card.pad * 2; height: 1; color: Theme.hairline }
            ListView {
                id: chatList
                x: 8; y: 9
                width: parent.width - 16
                height: parent.height - 17
                clip: true
                model: JarvisState.listRows
                currentIndex: JarvisState.listSel
                boundsBehavior: Flickable.StopAtBounds
                highlight: Rectangle { width: chatList.width; radius: Theme.rowRadius; color: Theme.rowSel }
                highlightFollowsCurrentItem: true
                highlightMoveDuration: 0
                highlightResizeDuration: 0
                highlightMoveVelocity: -1
                highlightResizeVelocity: -1
                highlightRangeMode: ListView.ApplyRange
                preferredHighlightBegin: 0
                preferredHighlightEnd: height
                delegate: Item {
                    id: chatRow
                    required property int index
                    readonly property var s: index > 0 ? JarvisState.sessions[index - 1] || null : null
                    readonly property bool here: !!s && s.id === JarvisState.sessionId
                    width: chatList.width
                    height: JarvisState.listRowH
                    function ago(t) {
                        const s = Math.max(0, Date.now() / 1000 - t)
                        return s < 60 ? "now" : s < 3600 ? Math.floor(s / 60) + "m"
                             : s < 86400 ? Math.floor(s / 3600) + "h" : Math.floor(s / 86400) + "d"
                    }
                    Text {
                        id: chatIcon
                        x: 12; width: 18
                        anchors.verticalCenter: parent.verticalCenter
                        text: chatRow.s ? (chatRow.here ? "󰍩" : "󰍪") : "󰐕"
                        font.family: Theme.font; font.pixelSize: Theme.fsRow
                        color: chatRow.here ? Theme.text : Theme.dim
                    }
                    Text {
                        id: chatAgo
                        anchors.right: parent.right; anchors.rightMargin: 12
                        anchors.verticalCenter: parent.verticalCenter
                        text: chatRow.s ? chatRow.ago(chatRow.s.updated) : ""
                        font.family: Theme.font; font.pixelSize: Theme.fsSub
                        color: Theme.dimmer
                    }
                    Text {
                        anchors.left: chatIcon.right; anchors.leftMargin: 10
                        anchors.right: chatAgo.left; anchors.rightMargin: 10
                        anchors.verticalCenter: parent.verticalCenter
                        text: chatRow.s ? chatRow.s.title : "New chat"
                        textFormat: Text.PlainText
                        elide: Text.ElideRight
                        font.family: Theme.eveFont; font.pixelSize: Theme.fsRow - 1
                        color: chatRow.index === JarvisState.listSel || chatHov.hovered ? Theme.text : Theme.alpha(Theme.text, 0.75)
                    }
                    HoverHandler { id: chatHov; cursorShape: Qt.PointingHandCursor }
                    TapHandler { onTapped: JarvisState.pick(chatRow.index) }
                }
            }
        }
    }

    Column {
        id: col
        visible: card.kind !== "home"
        opacity: card.fade
        x: card.pad; y: card.headFull + 2
        width: card.width - card.pad * 2
        spacing: 16

        // ── a reply ─────────────────────────────────────────────────────
        // What was asked, one line, so a reply read later still says what
        // it answers. A finished reply also gets a "copy" at the right of
        // that line for the whole answer, as Markdown, the way a code
        // block's strip has one for its code (Ahaan, 2026-11-03: "allow me
        // to copy text from eve's response"). Not while it streams: half an
        // answer on the clipboard is a trap.
        // A small row above it: "‹ 2/5 ›" (where Left/Right in the reply box
        // has got to, only with more than one reply) and "copy" at the right
        // (Ahaan, 2026-11-13: "a little above the prompt text line"). The
        // prompt is one line, elided; the › before it opens it to its full
        // length and back, for a long one. Opening grows the card, which
        // glides (`glide`) so the reply box on the other surface follows.
        // The redesign's header (2026-12-19): one quiet row, "YOU" and the
        // prompt, with ‹ 2/5 › and copy at its right, over a hairline that
        // runs the card's whole width, so it is clear where her answer starts.
        // A long prompt is elided; a click on it opens it to its full length
        // and back (it was a › before it, which the YOU label replaced).
        Item {
            id: asked
            // On a refused one it is what a pick sends again.
            readonly property bool hasQuery: (card.kind === "reply" || card.kind === "limit") && (!!card.r.query || !!(card.r.attached && card.r.attached.length))
            readonly property bool canCopy: card.kind === "reply" && !card.r.streaming && !!card.r.body
            readonly property bool multi: canCopy && JarvisState.replies.length > 1
            property bool open: false
            // Too long for its one line (or several lines): only then is there
            // anything to open. Measured with TextMetrics rather than read off
            // askedText.truncated, which depends on the width the chevron
            // takes, which would depend on it.
            readonly property bool long: open || askedText.text.indexOf("\n") >= 0
                || askM.advanceWidth > tools.x - askedText.x - 14
            TextMetrics { id: askM; font.family: Theme.eveFont; font.pixelSize: Theme.fsSub + 2; text: askedText.text }
            readonly property real rowH: Math.max(tools.height, 20)
            visible: hasQuery || canCopy
            width: parent.width
            // Folded: one row. Open (2026-12-20, Ahaan: the prompt opened "still
            // does not look very nice"; it was the same dim 13 px line, wrapped
            // tight beside the label): the row keeps YOU, ‹ › and copy, and the
            // whole message drops into its own panel under it, full width, at
            // the body's size and an easy line height.
            height: (open && hasQuery ? rowH + 10 + bubble.height : rowH) + 14
            Text {
                id: youLbl
                visible: asked.hasQuery
                y: (asked.rowH - height) / 2
                text: "YOU"
                font.family: Theme.eveFont
                font.pixelSize: 10
                font.weight: Font.DemiBold
                font.letterSpacing: 0.8
                color: asked.hot ? Theme.dim : Theme.dimmer
            }
            // Says the prompt opens, and which way it will go. Its slot is
            // kept whether it shows or not, so the text never shifts under it.
            Text {
                id: askChev
                visible: asked.hasQuery && asked.long
                x: youLbl.implicitWidth + 4
                y: (asked.rowH - height) / 2
                width: 16
                horizontalAlignment: Text.AlignHCenter
                text: asked.open ? "󰅃" : "󰅀"
                font.family: Theme.font
                font.pixelSize: 13
                color: asked.hot ? Theme.text : Theme.dimmer
            }
            Rectangle {
                id: bubble
                visible: asked.open && asked.hasQuery
                y: asked.rowH + 10
                width: parent.width
                height: visible ? askedText.implicitHeight + 24 : 0
                radius: 12
                color: Qt.tint(Theme.bg, Theme.alpha(Theme.text, 0.05))
                border.width: 1
                border.color: asked.hot ? Theme.alpha(Theme.text, 0.18) : Theme.hairline
            }
            Text {
                id: askedText
                visible: asked.hasQuery
                x: asked.open ? 16 : youLbl.implicitWidth + 4 + 16 + 8
                y: asked.open ? bubble.y + 12 : (asked.rowH - implicitHeight) / 2
                width: asked.open ? parent.width - 32 : tools.x - x - 14
                // Files sent with it follow the words, after a paperclip.
                text: card.r ? (card.r.query || "")
                             + (card.r.attached && card.r.attached.length ? "   󰏢 " + card.r.attached.join(", ") : "") : ""
                textFormat: Text.PlainText
                wrapMode: asked.open ? Text.Wrap : Text.NoWrap
                elide: asked.open ? Text.ElideNone : Text.ElideRight
                maximumLineCount: asked.open ? 1000 : 1
                font.family: Theme.eveFont
                font.pixelSize: asked.open ? Theme.fsRow : Theme.fsSub + 2
                lineHeight: asked.open ? 1.4 : 1.0
                color: Theme.alpha(Theme.text, asked.open ? (asked.hot ? 0.95 : 0.86)
                                               : asked.hot ? 0.85 : 0.62)
            }
            // One target for the whole prompt (2026-12-20, Ahaan: "fold these
            // 2 into one click and highlight"): YOU, the chevron and the line,
            // and the panel too once open. They each had their own hover and
            // tap, so the chevron lit alone or the text lit alone though either
            // click did the same thing. It stops short of ‹ › and copy.
            readonly property bool hot: askHit.hovered && long
            Item {
                visible: asked.hasQuery
                width: asked.open ? parent.width : tools.x - 8
                height: asked.open ? bubble.y + bubble.height : asked.rowH
                HoverHandler { id: askHit; cursorShape: asked.long ? Qt.PointingHandCursor : Qt.ArrowCursor }
                TapHandler { onTapped: if (asked.long) { card.glide(); asked.open = !asked.open } }
            }
            // ‹ 2/5 › and copy. The arrows are clickable, the same as Left /
            // Right in the reply box; one at an end of the list is dimmer and
            // does nothing.
            Row {
                id: tools
                anchors.right: parent.right
                y: (asked.rowH - height) / 2
                spacing: 14
                // Every piece centred on the row: the arrows are a size up from
                // the count and the copy glyph three, and a Row lines up tops,
                // so "9/9" sat above the arrows (Ahaan's screenshot, 2026-12-20).
                Row {
                    visible: asked.multi
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: 6
                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        text: "‹"
                        font.family: Theme.font; font.pixelSize: Theme.fsSub + 2
                        color: prevHov.hovered && JarvisState.viewing > 0 ? Theme.text : Theme.dimmer
                        opacity: JarvisState.viewing > 0 ? 1 : 0.5
                        HoverHandler { id: prevHov; cursorShape: JarvisState.viewing > 0 ? Qt.PointingHandCursor : Qt.ArrowCursor }
                        TapHandler { onTapped: JarvisState.browse(-1) }
                    }
                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        text: (JarvisState.viewing + 1) + "/" + JarvisState.replies.length
                        font.family: Theme.eveFont; font.pixelSize: Theme.fsSub
                        color: Theme.dimmer
                    }
                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        text: "›"
                        font.family: Theme.font; font.pixelSize: Theme.fsSub + 2
                        color: nextHov.hovered && JarvisState.viewing < JarvisState.replies.length - 1 ? Theme.text : Theme.dimmer
                        opacity: JarvisState.viewing < JarvisState.replies.length - 1 ? 1 : 0.5
                        HoverHandler { id: nextHov; cursorShape: JarvisState.viewing < JarvisState.replies.length - 1 ? Qt.PointingHandCursor : Qt.ArrowCursor }
                        TapHandler { onTapped: JarvisState.browse(1) }
                    }
                }
                Text {
                    id: copyAll
                    anchors.verticalCenter: parent.verticalCenter
                    visible: asked.canCopy
                    // A glyph, not the word: the mockup's copy icon. "copied"
                    // still says so for a moment after.
                    text: card.copiedAll ? "󰄬 copied" : "󰆏"
                    font.family: Theme.font
                    font.pixelSize: card.copiedAll ? Theme.fsSub : Theme.fsSub + 3
                    color: copyAllHov.hovered || card.copiedAll ? Theme.text : Theme.dimmer
                    HoverHandler { id: copyAllHov; cursorShape: Qt.PointingHandCursor }
                    TapHandler { onTapped: card.copy(card.r.body, true) }
                }
            }
            Rectangle {
                x: -card.pad
                width: card.width
                y: parent.height - 1
                height: 1
                color: Theme.hairline
            }
        }
        Flickable {
            id: replyFlick
            visible: card.kind === "reply"
            width: parent.width
            height: visible ? Math.min(replyCol.implicitHeight,
                                       Math.max(60, card.maxHeight - col.y - card.pad - card.inputRoom
                                                - (asked.visible ? asked.height + col.spacing : 0)
                                                - (webRow.visible ? webRow.height + col.spacing : 0))) : 0
            contentHeight: replyCol.implicitHeight
            clip: true
            boundsBehavior: Flickable.StopAtBounds
            // Not interactive (2026-12-20, Ahaan: "I cannot select text in it"
            // and scrolling "feels slightly clunky"). An interactive Flickable
            // filters its children's presses and takes any drag past the
            // threshold as a flick, so a drag meant to select text scrolled
            // instead; and its wheel jumps in fixed steps with no easing. It
            // is only a clipped viewport now: drags go to the TextEdits
            // (selection, double-click for a word), and the WheelHandler below
            // scrolls it.
            interactive: false
            readonly property real maxY: Math.max(0, contentHeight - height)
            // Where a run of wheel notches is heading, so a fast spin adds up
            // instead of each notch restarting from wherever the glide is.
            property real targetY: 0
            // Whether a streaming reply keeps its newest words in view. It
            // stops the moment the wheel takes you up from the bottom, and
            // comes back if you scroll down to the end again (Ahaan,
            // 2026-12-20: scrolling up to read while it streams, "it keeps
            // pushing me back down until the reply is done"). Every new reply
            // starts following (onRChanged).
            property bool follow: true
            function scrollTo(y) {
                targetY = Math.max(0, Math.min(maxY, y))
                follow = targetY >= maxY - 24
                scrollAnim.to = targetY
                scrollAnim.restart()
            }
            NumberAnimation {
                id: scrollAnim
                target: replyFlick
                property: "contentY"
                duration: 260
                easing.type: Easing.OutCubic
            }
            // A mouse wheel (angleDelta, 120 a notch) glides 80 px a notch; a
            // touchpad (pixelDelta) already arrives in small smooth steps and
            // moves the text with the fingers, no animation on top.
            WheelHandler {
                target: null
                acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad
                onWheel: ev => {
                    if (ev.pixelDelta.y !== 0) {
                        scrollAnim.stop()
                        replyFlick.contentY = Math.max(0, Math.min(replyFlick.maxY, replyFlick.contentY - ev.pixelDelta.y))
                        replyFlick.targetY = replyFlick.contentY
                        replyFlick.follow = replyFlick.contentY >= replyFlick.maxY - 24
                    } else if (ev.angleDelta.y !== 0) {
                        const from = scrollAnim.running ? replyFlick.targetY : replyFlick.contentY
                        replyFlick.scrollTo(from - ev.angleDelta.y / 120 * 80)
                    }
                }
            }
            // While it streams, the newest words stay in view.
            onContentHeightChanged: if (card.r && card.r.streaming && follow) {
                scrollAnim.stop()
                contentY = maxY
                targetY = contentY
            }

            // Prose and code blocks, in order. Prose is EveMarkdown's HTML in
            // Theme's colours; each code block is its own panel.
            Column {
                id: replyCol
                width: replyFlick.width - 8
                spacing: 14
                Repeater {
                    model: blockModel
                    delegate: Loader {
                        id: blk
                        required property int index
                        readonly property var modelData: card.blockList[index] || ({ type: "text", md: "" })
                        // A code block under a step lines up with the step's text.
                        x: modelData.inStep ? card.stepIndent : 0
                        width: replyCol.width - x
                        sourceComponent: card.compFor(modelData.type)
                        property NumberAnimation fade: NumberAnimation { target: blk; property: "opacity"; to: 1; easing.type: Easing.OutCubic }
                        Component.onCompleted: card.fadeIn(blk, index)
                    }
                }
            }
            // Where you are in it, only when there is somewhere to go.
            Rectangle {
                visible: replyFlick.contentHeight > replyFlick.height + 1
                x: replyFlick.width - 3; width: 3; radius: 1.5
                y: replyFlick.contentY + replyFlick.visibleArea.yPosition * replyFlick.height
                height: Math.max(20, replyFlick.visibleArea.heightRatio * replyFlick.height)
                color: Theme.alpha(Theme.text, 0.35)
            }
        }
        // A sealed reply that needs the web ends with `WEB: <request>`
        // (chat.py strips it into r.web): the request, whole, and a button
        // that starts a NEW conversation with it in the pill. Shown in full
        // so what would leave is read before it can be sent.
        Rectangle {
            id: webRow
            visible: card.kind === "reply" && !card.r.streaming && !!card.r.web
            width: parent.width
            height: visible ? webCol.implicitHeight + 20 : 0
            radius: 10
            color: Qt.tint(Theme.bg, Theme.alpha(Theme.text, 0.055))
            Column {
                id: webCol
                x: 14; y: 10
                width: parent.width - 28
                spacing: 8
                Text {
                    width: parent.width
                    text: "󰖟  Needs the web — this conversation has read local files"
                    font.family: Theme.font; font.pixelSize: Theme.fsSub
                    color: Theme.dimmer
                }
                Text {
                    width: parent.width
                    text: card.r && card.r.web ? card.r.web : ""
                    wrapMode: Text.Wrap
                    textFormat: Text.PlainText
                    font.family: Theme.eveFont; font.pixelSize: Theme.fsRow
                    color: Theme.text
                }
                CardButton {
                    primary: true
                    text: "Continue in a new conversation"
                    onClicked: JarvisState.continueOnWeb(card.r.web)
                }
            }
        }

        // ── out of usage: who answers instead ───────────────────────────
        EveSwitch {
            visible: card.kind === "limit"
            width: parent.width
            live: card.kind === "limit" && JarvisState.current === card.r && !JarvisState.prompting && !JarvisState.hidden
        }

        // ── manual mode: a command, yes or no ───────────────────────────
        Text {
            id: askText
            visible: card.kind === "approve"
            width: parent.width
            text: card.r && card.r.msg ? card.r.msg : ""
            wrapMode: Text.Wrap
            maximumLineCount: 3
            elide: Text.ElideRight
            font.family: Theme.font
            font.pixelSize: Theme.fsRow
            font.weight: Font.DemiBold
            color: Theme.text
        }
        Rectangle {
            id: cmdBox
            visible: card.kind === "approve"
            width: parent.width
            height: visible ? cmd.implicitHeight + 20 : 0
            radius: 8
            color: Theme.alpha(Theme.text, 0.06)
            Text {
                id: cmd
                x: 12; y: 10
                width: parent.width - 24
                text: card.r && card.r.command ? card.r.command : ""
                wrapMode: Text.WrapAnywhere
                // A write's diff needs room; a command or a path does not.
                maximumLineCount: card.r && card.r.what === "write" ? 24 : 8
                elide: Text.ElideRight
                font.family: "monospace"
                font.pixelSize: Theme.fsSub + 1
                color: Theme.text
            }
        }
        // A file read waiting on the yes shows what it is a yes TO: the
        // screenshot that was taken, a PDF's first page, a text file's first
        // lines (Ahaan, 2026-10-26). broker.py puts these in the ask; Claude
        // has seen none of it — it gets the file only after the yes. The
        // picture takes whatever height the card has left, fitted.
        readonly property real peekRoom: Math.max(120, card.maxHeight - col.y - card.pad - askText.height
                                                  - cmdBox.height - 30 - spacing * 3)
        Item {
            id: peekImg
            readonly property string src: card.kind === "approve" && card.r && card.r.peekImage
                                          ? Md.fileUrl(card.r.peekImage) : ""
            readonly property real aspect: pk.implicitHeight > 0 ? pk.implicitWidth / pk.implicitHeight : 1.6
            readonly property real picW: Math.min(width, col.peekRoom * aspect)
            visible: src !== ""
            width: parent.width
            height: visible ? (pk.status === Image.Ready ? picW / aspect : pk.status === Image.Error ? 0 : 140) : 0
            Image {
                id: pk
                x: (parent.width - peekImg.picW) / 2
                width: peekImg.picW; height: peekImg.picW / peekImg.aspect
                source: peekImg.src
                asynchronous: true
                cache: false            // the same screenshot path never changes, but a PDF page might
                fillMode: Image.PreserveAspectFit
                sourceSize.width: 1400
                smooth: true; mipmap: true
                layer.enabled: true
                layer.effect: MultiEffect {
                    maskEnabled: true
                    maskSource: peekMask
                    maskThresholdMin: 0.5
                    maskSpreadAtMin: 1.0
                }
            }
            Rectangle {
                id: peekMask
                width: pk.width; height: pk.height
                radius: 10
                visible: false
                layer.enabled: true
            }
        }
        Rectangle {
            visible: card.kind === "approve" && !!(card.r && card.r.peekText)
            width: parent.width
            height: visible ? Math.min(peekTxt.implicitHeight + 20, col.peekRoom) : 0
            radius: 8
            clip: true
            color: Theme.alpha(Theme.text, 0.04)
            Text {
                id: peekTxt
                x: 12; y: 10
                width: parent.width - 24
                text: card.r && card.r.peekText ? card.r.peekText : ""
                wrapMode: Text.WrapAnywhere
                textFormat: Text.PlainText
                font.family: "monospace"
                font.pixelSize: Theme.fsSub + 1
                color: Theme.dim
            }
        }
        Item {
            visible: card.kind === "approve"
            width: parent.width
            height: visible ? 30 : 0
            // No key hint here (Ahaan, 2026-10-21): the accent on the
            // picked button is the only cue. Only the queue count is left.
            Text {
                anchors.verticalCenter: parent.verticalCenter
                text: card.r && card.r.privileged ? "Password box is open · Esc refuses"
                    : card.r && card.r.more > 0 ? card.r.more + " more waiting" : ""
                font.family: Theme.font
                font.pixelSize: Theme.fsSub
                color: Theme.dimmer
            }
            Row {
                anchors.right: parent.right
                spacing: 8
                visible: !(card.r && card.r.privileged)
                // The accent marks the keyboard's pick, not a fixed default:
                // it starts on Yes and follows Left/Right (Bar.qml's catcher).
                CardButton {
                    primary: JarvisState.approvePick === 0
                    text: "No"
                    // A click moves the pick first, so the card fades out
                    // with the answer given lit, not the keyboard's pick.
                    onClicked: { JarvisState.approvePick = 0; JarvisState.deny() }
                }
                CardButton {
                    primary: JarvisState.approvePick === 1
                    text: card.r && card.r.yes ? card.r.yes : "Yes, run it"
                    onClicked: { JarvisState.approvePick = 1; JarvisState.allow() }
                }
                // A read outside ~/EVE: the rest of that folder too, for this
                // conversation (broker.may_read).
                CardButton {
                    visible: !!(card.r && card.r.always)
                    // What No and Yes leave of the row (queue count sits left).
                    maxWidth: Math.max(160, parent.parent.width - 2 * 8 - 100 - 150)
                    primary: JarvisState.approvePick === 2
                    text: card.r && card.r.always ? card.r.always : ""
                    onClicked: { JarvisState.approvePick = 2; JarvisState.allow() }
                }
            }
        }
    }

    // ── the reply's pieces ──────────────────────────────────────────────
    // Colours for EveMarkdown, all from the palette. Syntax colours keep each
    // wal colour's HUE and lift it to a readable lightness: this palette's
    // color1-6 are dark wine and violet (#6E3B45, #4C3B6F …), unreadable as
    // text on its own #1a0000, but their hues are what makes the code look
    // like part of this desktop rather than a pasted-in IDE theme.
    function hue(c, sat, light) {
        const h = c.hslHue < 0 ? Theme.accent.hslHue : c.hslHue
        return String(Qt.hsla(Math.max(0, h), sat, light, 1))
    }
    function solid(c) { return String(Qt.tint(Theme.bg, c)) }
    // A file's name opens it in its default app; the folder glyph after it
    // shows it in the file browser; anything else is a web or mail link.
    function follow(link) {
        if (link.startsWith("file://")) JarvisState.openPath(decodeURI(link.slice(7)))
        else if (link.startsWith("reveal:")) JarvisState.revealPath(decodeURIComponent(link.slice(7)))
        else Qt.openUrlExternally(link)
    }
    // Bold that is only a colour change does not read as bold (the old
    // strong was the text colour itself): lift it toward white on a dark
    // palette, toward black on a light one.
    readonly property string strongCol: String(Qt.tint(Theme.text, Theme.text.hslLightness > 0.5
                                                       ? Qt.rgba(1, 1, 1, 0.45) : Qt.rgba(0, 0, 0, 0.35)))
    readonly property real proseSize: Theme.fsRow + 1          // 15
    readonly property var colors: ({
        size: card.proseSize,
        link: hue(Theme.accent, 0.55, 0.74),
        strong: card.strongCol,
        zebra: solid(Theme.alpha(Theme.text, 0.035)),
        dim: solid(Theme.alpha(Theme.text, 0.6)),
        rule: solid(Theme.alpha(Theme.text, 0.16)),
        codeBg: solid(Theme.alpha(Theme.text, 0.09)),
        codeFg: hue(WalColors.color3, 0.5, 0.80),
        // code panel tokens
        keyword: hue(WalColors.color1, 0.55, 0.72),
        string: hue(WalColors.color2, 0.42, 0.76),
        number: hue(WalColors.color3, 0.55, 0.74),
        func: hue(WalColors.color5, 0.45, 0.80),
        type: hue(WalColors.color4, 0.40, 0.78),
        variable: hue(WalColors.color6, 0.45, 0.78),
        comment: solid(Theme.alpha(Theme.text, 0.42)),
        punct: solid(Theme.alpha(Theme.text, 0.62)),
        plain: solid(Theme.alpha(Theme.text, 0.90))
    })

    // Every piece of prose in a reply: a paragraph run, a step's text, a
    // callout's text, the lead. The reply's files ride along with the
    // colours: EveMarkdown links any it finds.
    function mdOpts() { return Object.assign({ files: card.r && card.r.files ? card.r.files : {}, sealed: card.sealed }, card.colors) }
    component Prose: TextEdit {
        id: prose
        property string md: ""
        property string html: ""
        readOnly: true
        selectByMouse: true
        wrapMode: TextEdit.Wrap
        textFormat: TextEdit.RichText
        text: html !== "" ? html : Md.html(md, card.mdOpts())
        font.family: Theme.eveFont
        font.pixelSize: card.proseSize
        color: Theme.text
        selectionColor: Theme.alpha(Theme.accent, 0.45)
        // Kept when focus moves: by default a TextEdit drops its selection
        // on focus-out, and the keys moving to the catcher is exactly that,
        // so Ctrl+C found nothing left to copy.
        persistentSelection: true
        onLinkActivated: link => card.follow(link)
        onSelectedTextChanged: card.selected()
        Component.onCompleted: card.addEditor(prose)
        Component.onDestruction: card.dropEditor(prose)
        HoverHandler { cursorShape: parent.hoveredLink ? Qt.PointingHandCursor : Qt.IBeamCursor }
    }

    Component {
        id: proseBlock
        Prose { md: parent && parent.modelData ? parent.modelData.md : "" }
    }

    // The answer, first: a short first paragraph at 17 px, a verdict ("Mostly,
    // yes") larger still in front of the rest, or an all-bold short answer (a
    // formula, a number) as a figure on its own panel.
    Component {
        id: leadBlock
        Item {
            id: lb
            readonly property var b: parent ? parent.modelData : null
            readonly property bool figure: !!b && b.variant === "figure"
            implicitHeight: figure ? figBox.height : leadText.implicitHeight
            height: implicitHeight
            Rectangle {
                id: figBox
                visible: lb.figure
                width: parent.width
                height: figText.implicitHeight + 34
                radius: 14
                color: Qt.tint(Theme.bg, Theme.alpha(Theme.text, 0.045))
                Prose {
                    id: figText
                    x: 16; y: 17
                    width: parent.width - 32
                    html: lb.figure ? '<p align="center" style="margin:0; line-height:125%">' + Md.inline(lb.b.md, card.mdOpts()) + "</p>" : " "
                    font.pixelSize: 24
                    font.weight: Font.DemiBold
                    color: card.strongCol
                }
            }
            Prose {
                id: leadText
                visible: !lb.figure
                width: parent.width
                html: !lb.b || lb.figure ? " "
                    : '<p style="margin:0; line-height:130%">'
                      // The verdict is the lead's own size, only bolder: a
                      // 22 px word before 17 px text "looks odd" (Ahaan,
                      // 2026-12-20). Its punctuation stays with it.
                      + (lb.b.variant === "verdict" ? '<span style="font-weight:700; color:' + card.strongCol + '">'
                                                      + Md.esc(lb.b.verdict) + "</span> " : "")
                      + Md.inline(lb.b.md, card.mdOpts()) + "</p>"
                font.pixelSize: 17
                font.weight: Font.Medium
                color: card.strongCol
            }
        }
    }

    // A numbered step: its number in a badge, its text beside it. A code
    // block after it is indented to the text (EveMarkdown's inStep).
    readonly property color badgeBg: Qt.tint(Theme.bg, Theme.alpha(hue(Theme.accent, 0.40, 0.62), 0.22))
    readonly property color badgeFg: hue(Theme.accent, 0.45, 0.82)
    Component {
        id: stepBlock
        Item {
            id: sb
            readonly property var b: parent ? parent.modelData : null
            implicitHeight: Math.max(badge.height, stepText.implicitHeight)
            height: implicitHeight
            Rectangle {
                id: badge
                // Centred on the first line: 15 px at 130 % is a ~20 px line.
                y: -2
                width: Math.max(24, num.implicitWidth + 12); height: 24
                radius: 12
                color: card.badgeBg
                Text {
                    id: num
                    anchors.centerIn: parent
                    text: sb.b ? sb.b.n : ""
                    font.family: Theme.eveFont
                    font.pixelSize: 12
                    font.weight: Font.Bold
                    color: card.badgeFg
                }
            }
            Prose {
                id: stepText
                x: card.stepIndent
                width: parent.width - x
                md: sb.b ? sb.b.md : ""
            }
        }
    }

    // A callout: Note / Tip / Warning with its glyph, or an outcome ("If it
    // says True") with its condition as a tag. Its inside is blocks again, so
    // a code block in it is a real code panel.
    function toneFg(t) {
        return t === "warning" ? Theme.warn : t === "tip" ? Theme.good : hue(Theme.accent, 0.45, 0.75)
    }
    // 0.22 for a note: at 0.10 (and 0.16) its tint of this palette's grey-violet accent
    // was hardly there (offscreen render, 2026-12-19).
    function toneBg(t) {
        return t === "case" ? Qt.tint(Theme.bg, Theme.alpha(Theme.text, 0.045))
             : Qt.tint(Theme.bg, Theme.alpha(toneFg(t), t === "warning" ? 0.12 : 0.22))
    }
    Component {
        id: calloutBlock
        Rectangle {
            id: co
            readonly property var b: parent ? parent.modelData : null
            readonly property string tone: b ? b.tone : "note"
            implicitHeight: inner.implicitHeight + 26
            height: implicitHeight
            radius: 12
            color: card.toneBg(tone)
            Text {
                visible: co.tone !== "case"
                x: 14; y: 14
                text: co.tone === "warning" ? "󰀪" : co.tone === "tip" ? "󰌵" : "󰋽"
                font.family: Theme.font
                font.pixelSize: 16
                color: card.toneFg(co.tone)
            }
            Column {
                id: inner
                x: co.tone === "case" ? 14 : 42
                y: 13
                width: parent.width - x - 14
                spacing: 10
                Rectangle {
                    visible: co.tone === "case" && !!(co.b && co.b.label)
                    width: tag.implicitWidth + 16; height: 22
                    radius: 6
                    color: hue(Theme.accent, 0.35, 0.72)
                    Text {
                        id: tag
                        anchors.centerIn: parent
                        text: co.b && co.b.label ? co.b.label : ""
                        font.family: Theme.eveFont
                        font.pixelSize: 12
                        font.weight: Font.DemiBold
                        color: Theme.bg
                    }
                }
                Repeater {
                    model: co.b ? Md.blocks(co.b.md, true) : []
                    delegate: Loader {
                        required property var modelData
                        x: modelData.inStep ? card.stepIndent : 0
                        width: inner.width - x
                        sourceComponent: card.compFor(modelData.type)
                    }
                }
            }
        }
    }

    // A table, as real cells (EveMarkdown says why not rich text): a shaded
    // header, every other row striped, columns shared out by how much text
    // each holds (each at least 70 px), every cell's text wrapping in it.
    function colWidths(b, w) {
        if (!b || !b.head.length) return []
        const plain = x => String(x).replace(/\[([^\]]+)\]\([^)]*\)/g, "$1").replace(/[*_`]/g, "")
        const len = b.head.map((h, i) => Math.min(40, Math.max(4, plain(h).length,
                                       ...b.rows.map(r => plain(r[i] || "").length))))
        const sum = len.reduce((a, x) => a + x, 0)
        const min = Math.min(70, w / len.length)
        let ws = len.map(x => Math.max(min, w * x / sum))
        const over = ws.reduce((a, x) => a + x, 0) - w
        if (over > 0) {
            const room = ws.reduce((a, x) => a + (x - min), 0)
            ws = ws.map(x => x - (room > 0 ? over * (x - min) / room : over / ws.length))
        }
        return ws
    }
    Component {
        id: tableBlock
        Column {
            id: tb
            readonly property var b: parent ? parent.modelData : null
            readonly property var widths: card.colWidths(b, width)
            Repeater {
                model: tb.b ? [tb.b.head].concat(tb.b.rows) : []
                delegate: Row {
                    id: trow
                    required property var modelData
                    required property int index
                    readonly property real rowH: {
                        let m = 0
                        for (let i = 0; i < children.length; i++) m = Math.max(m, children[i].textH || 0)
                        return m + 16
                    }
                    Repeater {
                        model: trow.modelData
                        delegate: Rectangle {
                            id: cell
                            required property var modelData
                            required property int index
                            readonly property real textH: cellText.implicitHeight
                            width: tb.widths[index] || 0
                            height: trow.rowH
                            color: trow.index === 0 ? Qt.tint(Theme.bg, Theme.alpha(Theme.text, 0.09))
                                 : trow.index % 2 === 0 ? Qt.tint(Theme.bg, Theme.alpha(Theme.text, 0.035)) : "transparent"
                            Prose {
                                id: cellText
                                x: 10; y: 8
                                width: parent.width - 20
                                html: '<p style="margin:0; line-height:130%">' + Md.inline(String(cell.modelData), card.mdOpts()) + "</p>"
                                font.pixelSize: card.proseSize - 1
                                font.weight: trow.index === 0 ? Font.DemiBold : Font.Normal
                                color: trow.index === 0 ? card.strongCol : Theme.text
                            }
                        }
                    }
                }
            }
        }
    }

    // A closing "Sources:" line as chips: one per site (with a count when a
    // site was cited more than once), a letter for a favicon. Not real
    // favicons: that would be a fetch per site, and a sealed card fetches
    // nothing. Sealed, they are names only, not clickable (the link rule).
    function chipsOf(links) {
        const out = [], at = {}
        for (const l of links || []) {
            const host = String(l.url).replace(/^https?:\/\//, "").split(/[\/?#]/)[0].replace(/^www\./, "")
            if (at[host] !== undefined) { out[at[host]].n++; continue }
            at[host] = out.length
            out.push({ host: host, url: l.url, n: 1 })
        }
        return out.map(c => ({ url: c.url, letter: (c.host[0] || "?").toUpperCase(),
                               label: c.host + (c.n > 1 ? " · " + c.n : "") }))
    }
    Component {
        id: sourcesBlock
        Flow {
            id: sf
            readonly property var b: parent ? parent.modelData : null
            spacing: 8
            Repeater {
                model: sf.b ? card.chipsOf(sf.b.links) : []
                delegate: Rectangle {
                    id: chip
                    required property var modelData
                    height: 26
                    width: chipRow.implicitWidth + 16
                    radius: 13
                    color: Qt.tint(Theme.bg, Theme.alpha(Theme.text, chipHov.hovered && !card.sealed ? 0.10 : 0.055))
                    border.width: 1
                    border.color: Theme.hairline
                    Row {
                        id: chipRow
                        x: 5
                        anchors.verticalCenter: parent.verticalCenter
                        spacing: 6
                        Rectangle {
                            width: 16; height: 16; radius: 8
                            color: Theme.alpha(Theme.text, 0.14)
                            Text {
                                anchors.centerIn: parent
                                text: chip.modelData.letter
                                font.family: Theme.eveFont; font.pixelSize: 9; font.weight: Font.Bold
                                color: Theme.text
                            }
                        }
                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            text: chip.modelData.label
                            font.family: Theme.eveFont; font.pixelSize: Theme.fsSub + 1
                            color: card.sealed ? Theme.dimmer : Theme.dim
                        }
                    }
                    HoverHandler { id: chipHov; cursorShape: card.sealed ? Qt.ArrowCursor : Qt.PointingHandCursor }
                    TapHandler { enabled: !card.sealed; onTapped: Qt.openUrlExternally(chip.modelData.url) }
                }
            }
        }
    }

    // An image: Claude's ![alt](url) on a line of its own. A web image loads
    // straight from its URL; ~/ and / paths are local files. Shown whole —
    // fitted to the panel's width and at most 380 tall — with the corners of
    // the rows here, and its alt text under it. A click opens the full image:
    // the browser for a URL, the default viewer (imv) for a file. One that
    // fails to load says so and keeps the link, rather than leaving a hole.
    // chat.py's `files` says where a local one really is. While the reply
    // streams there is none yet, so a full path is tried as it stands.
    function imagePath(u, known) {
        u = String(u || "")
        if (known) return known.path
        if (r && !r.streaming) return ""
        return u.startsWith("~/") ? (Quickshell.env("HOME") || "") + u.slice(1) : u.startsWith("/") ? u : ""
    }
    Component {
        id: imageBlock
        Item {
            id: ib
            readonly property var b: parent ? parent.modelData : null
            readonly property string url: b ? String(b.url || "") : ""
            readonly property bool local: Md.isLocal(url)
            readonly property string path: local ? card.imagePath(url, card.r && card.r.files ? card.r.files[url] : null) : ""
            readonly property string want: !local ? url : path !== "" ? Md.fileUrl(path) : ""
            // The reply is finished and there is no such file: nothing to
            // load, and nothing a click could open.
            readonly property bool gone: local && url !== "" && path === "" && !!card.r && !card.r.streaming
            readonly property bool failed: gone || pic.status === Image.Error
            // Sealed: a web image is not fetched at all, only named.
            readonly property bool held: card.sealed && !local
            readonly property string src: held ? "" : want
            readonly property real aspect: pic.implicitHeight > 0 ? pic.implicitWidth / pic.implicitHeight : 1.6
            readonly property real picW: Math.min(width, 380 * aspect)
            readonly property real picH: picW / aspect
            implicitHeight: (held ? 34 : failed ? 34 : pic.status === Image.Ready ? picH : 140)
                            + (cap.visible ? cap.height + 6 : 0)
            height: implicitHeight
            function open() {
                if (local) JarvisState.openPath(path)
                else Qt.openUrlExternally(src)
            }

            // Loading: a panel-coloured block the size a picture usually is.
            Rectangle {
                visible: !ib.held && !ib.failed && (pic.status === Image.Loading || pic.status === Image.Null)
                width: parent.width; height: 140
                radius: 10
                color: Qt.tint(Theme.bg, Theme.alpha(Theme.text, 0.055))
                Text {
                    anchors.centerIn: parent
                    text: "󰋩  loading image" + (pic.progress > 0 ? "  " + Math.round(pic.progress * 100) + "%" : "…")
                    font.family: Theme.font; font.pixelSize: Theme.fsSub
                    color: Theme.dimmer
                }
            }
            Image {
                id: pic
                x: (parent.width - ib.picW) / 2
                width: ib.picW; height: ib.picH
                visible: status === Image.Ready
                source: ib.src
                asynchronous: true
                cache: true
                fillMode: Image.PreserveAspectFit
                sourceSize.width: 1400
                smooth: true; mipmap: true
                // Rounded the way the rest of the shell rounds a picture: the
                // image rendered to a layer and masked by a rounded rectangle.
                layer.enabled: true
                layer.effect: MultiEffect {
                    maskEnabled: true
                    maskSource: picMask
                    maskThresholdMin: 0.5
                    maskSpreadAtMin: 1.0
                }
                HoverHandler { cursorShape: Qt.PointingHandCursor }
                TapHandler { onTapped: ib.open() }
            }
            Rectangle {
                id: picMask
                width: ib.picW; height: ib.picH
                radius: 10
                visible: false
                layer.enabled: true
            }
            // Held back by the seal: what it is and where from, no click.
            Text {
                visible: ib.held
                width: parent.width; height: 34
                verticalAlignment: Text.AlignVCenter
                text: "󰋩  " + (ib.b && ib.b.alt ? ib.b.alt : "image") + " — not loaded: this conversation has read local files"
                elide: Text.ElideRight
                font.family: Theme.font; font.pixelSize: Theme.fsSub + 1
                color: Theme.dimmer
            }
            // Failed: say so, and keep it one click from the browser or viewer.
            Text {
                visible: ib.failed
                width: parent.width; height: 34
                verticalAlignment: Text.AlignVCenter
                text: ib.gone ? "󰋩  no such picture: " + ib.url : "󰋩  couldn't load this image — open it"
                elide: Text.ElideRight
                font.family: Theme.font; font.pixelSize: Theme.fsSub + 1
                color: Theme.dim
                HoverHandler { enabled: !ib.gone; cursorShape: Qt.PointingHandCursor }
                TapHandler { enabled: !ib.gone; onTapped: ib.open() }
            }
            Text {
                id: cap
                visible: !!(ib.b && ib.b.alt) && !ib.failed
                y: (pic.status === Image.Ready ? ib.picH : 140) + 6
                width: parent.width
                horizontalAlignment: Text.AlignHCenter
                text: ib.b && ib.b.alt ? ib.b.alt : ""
                elide: Text.ElideRight
                font.family: Theme.font; font.pixelSize: Theme.fsSub
                color: Theme.dimmer
            }
        }
    }

    // A code block: the island's own colour, a shade lighter, rounded like the
    // rows in a settings card — no border, so it reads as a part of the panel.
    // The language and a copy button sit in its top strip, the way an
    // editor's tab does.
    Component {
        id: codeBlock
        Rectangle {
            id: cb
            readonly property var b: parent ? parent.modelData : null
            implicitHeight: codeHead.height + codeText.implicitHeight + 14
            height: implicitHeight
            radius: 10
            color: Qt.tint(Theme.bg, Theme.alpha(Theme.text, 0.055))
            property bool copied: false
            Item {
                id: codeHead
                width: parent.width
                height: 28
                Text {
                    x: 14
                    anchors.verticalCenter: parent.verticalCenter
                    text: cb.b && cb.b.lang ? cb.b.lang : "code"
                    font.family: Theme.font
                    font.pixelSize: Theme.fsSub
                    color: Theme.dimmer
                }
                Text {
                    id: copyBtn
                    anchors.right: parent.right; anchors.rightMargin: 12
                    anchors.verticalCenter: parent.verticalCenter
                    text: cb.copied ? "󰄬  copied" : "󰆏  copy"
                    font.family: Theme.font
                    font.pixelSize: Theme.fsSub
                    color: copyHov.hovered || cb.copied ? Theme.text : Theme.dimmer
                    HoverHandler { id: copyHov; cursorShape: Qt.PointingHandCursor }
                    TapHandler {
                        onTapped: {
                            Quickshell.execDetached(["wl-copy", "--", cb.b.code])
                            cb.copied = true
                            copiedTimer.restart()
                        }
                    }
                }
                Timer { id: copiedTimer; interval: 1500; onTriggered: cb.copied = false }
                Rectangle {
                    anchors.bottom: parent.bottom
                    width: parent.width; height: 1
                    color: Theme.alpha(Theme.text, 0.06)
                }
            }
            TextEdit {
                id: codeText
                x: 14
                y: codeHead.height + 7
                width: parent.width - 28
                readOnly: true
                selectByMouse: true
                wrapMode: TextEdit.Wrap
                textFormat: TextEdit.RichText
                text: cb.b ? Md.highlight(cb.b.code, cb.b.lang, card.colors) : ""
                font.family: "monospace"
                font.pixelSize: Theme.fsSub + 2
                color: Theme.text
                selectionColor: Theme.alpha(Theme.accent, 0.45)
                persistentSelection: true          // as Prose: survives the keys moving
                onSelectedTextChanged: card.selected()
                Component.onCompleted: card.addEditor(codeText)
                Component.onDestruction: card.dropEditor(codeText)
            }
        }
    }

    component CardButton: Rectangle {
        id: btn
        property string text: ""
        property bool primary: false
        signal clicked()
        // maxWidth lets a long label ("Yes, all of ~/…/pdfs/") shrink with an
        // ellipsis rather than push the row past the card's left edge, which
        // cut off "No" and the start of the second button (Ahaan, 2026-11-13).
        property real maxWidth: 100000
        width: Math.min(label.implicitWidth + 28, maxWidth)
        height: 30
        radius: 9
        color: btn.primary ? Theme.alpha(Theme.accent, hov.hovered ? 0.38 : 0.26)
                           : Theme.alpha(Theme.text, hov.hovered ? 0.10 : 0.05)
        border.width: btn.primary ? 1.5 : 0
        border.color: Theme.alpha(Theme.accent, 0.75)
        Text {
            id: label
            anchors.centerIn: parent
            width: Math.min(implicitWidth, btn.width - 28)
            elide: Text.ElideMiddle
            text: btn.text
            font.family: Theme.font
            font.pixelSize: Theme.fsRow - 1
            color: Theme.text
        }
        HoverHandler { id: hov }
        TapHandler { onTapped: btn.clicked() }
    }
}
