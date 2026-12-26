pragma Singleton

// JarvisState.qml — the one place EVE's state lives, for the surfaces that
// show it: the orb and the card in the bar's centre island (Bar.qml,
// JarvisCard.qml), and the keys and message box on its catcher (Bar.qml
// jarvisCatch). None of them talk to each other; all of them read this.
//
// Since 2026-10-20 EVE is Claude, not a local planner: Ahaan scrapped the
// Qwen-on-the-3050 brain ("not too good on my gpu and hardware setup") and
// asked for "claude via my own setup here instead of an app" — the quick
// questions he would otherwise open claude.ai for. Each message is one turn
// of a Claude Code session, run by ../jarvis/chat.py (the repo's copy from a
// repo-path instance, the deployed one from ~/.config/shell), which prints
// JSON lines this turns into a phase and a card:
//
//   idle ──open()──▶ (home card) ──submit()──▶ working ──▶ result
//     ▲                  │ Esc          (status drops down, then the  │
//     │                  │               reply streams into it)       │
//     └──────────────────┴──────────────── dismiss() ◀────────────────┘
//
// Until 2026-12-22 a message was typed in a floating pill in the middle of
// the screen, which folded into the orb and flew to the bar (Jarvis.qml, in
// git history). Ahaan, off a friend's version of this shell: "Get rid of the
// floating pill and always open the agent panel. Same for voice". So the
// empty launch is a card of the island too, kind "home", and there is no
// "launch" phase, because nothing flies any more.
//
// Sessions: SUPER+SPACE starts a new conversation, SUPER+SHIFT+A opens the
// current one, and Down on the home card lists EVE's chats to go into.
// The id is made HERE, so a second message typed while the first of a new
// conversation is still running goes to the same conversation (chat.py
// decides per turn whether the id is new or resumed).
//
// The old planner's files (brain.py, jarvis.py, server.sh, eval/) were deleted
// on 2026-10-26; they are in git history. act.py stays: `chat.py open` uses
// its launcher. Nothing here starts a model server or wakes the dGPU.
import QtQuick
import Quickshell
import Quickshell.Io

Singleton {
    id: root

    readonly property string dir: {
        const d = String(Quickshell.shellDir || "").replace(/^file:\/\//, "")
        const cut = d.lastIndexOf("/")
        return cut > 0 ? d.substring(0, cut) + "/jarvis"
                       : (Quickshell.env("HOME") || "") + "/.config/jarvis"
    }
    readonly property string runtimeDir: Quickshell.env("XDG_RUNTIME_DIR") || "/run/user/1000"
    readonly property string chat: root.dir + "/chat.py"

    // The run: idle | working | result.
    property string phase: "idle"
    // The home card is up. NOT a phase: it can be open while a request is running, so a
    // second one can be typed and queued (Ahaan, 2026-10-06: "if i press super
    // space, it allows me to send in another request which sends after the
    // first one is done").
    property bool prompting: false
    property var queue: []              // [{ text, sid }]
    property bool voice: false
    // `voxtype record start` failed: the daemon is off (Settings -> Tools ->
    // Voice typing). The pill says so and stays usable for typing.
    property bool voxOff: false
    property string query: ""
    property var current: null          // the card: a reply, an error, a command to approve
    property int selected: 0            // unused since the planner went; JarvisCard's pick list reads it
    property bool awaitingPassword: false

    // The bar's island, registered by Bar.qml so the click-catcher knows what
    // not to cover.
    property var island: null
    signal cancelled()                  // the home card closed unsent: its words go

    // ── the home card ───────────────────────────────────────────────────
    // Its height without the chat list, and the list's. Here because the card
    // is drawn on the bar's surface and the message box on the catcher's, and
    // both place things by it.
    readonly property real homeHeight: 330
    property bool listOpen: false
    property int listSel: 0
    readonly property int listRows: sessions.length + 1      // "New chat" first
    readonly property real listRowH: 38
    readonly property real listHeight: Math.min(listRows, 7) * listRowH + 2 * 8 + 1
    function openList() {
        listSessions()
        const i = sessions.findIndex(x => x.id === sessionId)
        listSel = i >= 0 ? i + 1 : 0
        listOpen = true
    }
    function pick(i) {
        listOpen = false
        if (i <= 0) useSession(null)
        else if (sessions[i - 1]) openChat(sessions[i - 1])
    }
    // A different greeting each time (Ahaan, 2026-10-06: "hey ahaan, wassup?
    // or how can i help you or whats on your mind?"), never the same twice
    // running. The name is the login name, so nothing personal is in here.
    readonly property string who: {
        const u = Quickshell.env("USER") || ""
        return u ? u.charAt(0).toUpperCase() + u.slice(1) : ""
    }
    // Each comes with the feeling the home card's orb says it with (2026-12-22).
    readonly property var hints: [
        ["Hey " + who + ", wassup?", "playful"], ["How can I help?", "happy"],
        ["What's on your mind?", "curious"], ["What should I do?", "excited"],
        ["Need a hand" + (who ? ", " + who : "") + "?", "shy"], ["Tell me what you need", "calm"],
        ["Ready when you are", "proud"],
    ]
    property int _hintAt: 0
    readonly property string hint: hints[_hintAt][0]
    readonly property string hintMood: hints[_hintAt][1]
    function _newHint() {
        let i = _hintAt
        while (i === _hintAt) i = Math.floor(Math.random() * hints.length)
        _hintAt = i
    }

    // `ipc call jarvis mood <name>`: see a feeling without asking her anything.
    // On the orb in the bar if there is one, else on the home card's. Lasts
    // until that card shuts or the next message goes.
    property string previewMood: ""
    function preview(name) {
        if (!enabled) return
        if (!prompting && !orbVisible) open(false, false)
        previewMood = ""                // so the same one twice plays twice
        previewMood = String(name || "").trim().toLowerCase()
    }

    readonly property bool busy: phase === "working"
    readonly property bool orbVisible: phase === "working" || phase === "result"

    // What the island shows. While she works it stays shut: the spinner words
    // are in the bar beside her orb (`barWords`, Bar.qml's jarvisSlot) and the
    // island drops down with the finished reply. From 2026-10-20 it dropped
    // down with the words and took the keys, so every message cost an Esc
    // (Ahaan, 2026-12-26: "90% of the time i prompt, It's in the middle of me
    // doing something else ... Skip that escape step, just show it in the
    // bar"). A click on the orb or the words still opens the card, with the
    // reply streaming into it. A command waiting for a yes or no comes down
    // by itself, whatever `hidden` says.
    // The home card outranks even that: an approval starts with Enter on Yes,
    // so one arriving mid-sentence would take the Enter meant for the message.
    // It waits underneath and comes up once the message is sent or dropped.
    readonly property var _home: ({ kind: "home" })
    readonly property var card: {
        if (prompting) return _home
        if (approvals.length) return _approveCard(approvals[0])
        if (current) return hidden ? null : current
        if (phase !== "working" || hidden) return null
        if (live !== "") return { kind: "reply", body: live, streaming: true, sealed: liveSealed, query: query, attached: queryFiles }
        return { kind: "status", msg: status + (queue.length ? "   ·   " + queue.length + " queued" : "") }
    }
    // The same words for the bar, "" when it is only her orb there: a reply
    // that has been given and rests is the face alone.
    readonly property string barWords: busy && !expanded ? status + (queue.length ? " +" + queue.length : "") : ""
    readonly property bool expanded: card !== null
    // Her face while the home card is up: listening, or the greeting's feeling.
    readonly property string homeMood: voice && voxState === "recording" ? "ask" : (previewMood || (blocked ? "sorry" : hintMood))
    // A finished reply stays until a click elsewhere, like a panel (Ahaan,
    // 2026-10-20); so does a command to approve, whose keys need the catcher.
    // A reply still streaming took no keyboard until 2026-11-03 (below).
    // Since 2026-11-02 the thinking words and a streaming reply raise the
    // catcher too, and since 2026-11-03 it takes their keys as well, so Esc
    // folds them the way a click outside does (Bar.qml's jarvisCatch). Ahaan: "if i click
    // outside the eve box like while it is thinking before response, it
    // closes that expansion, but it still does the thing i asked it to … so
    // the expand thing isnt in my way". The click hides the card (dismiss()
    // while busy), the run goes on, and the reply drops down by itself
    // (_show unhides).
    readonly property bool interactive: expanded && card !== null &&
        (card.kind === "home" || card.kind === "approve" || card.kind === "reply" || card.kind === "status" || card.kind === "limit")
    readonly property string mood: {
        if (approvals.length) return "ask"
        if (busy) return "think"
        if (previewMood !== "") return previewMood
        if (!current) return "idle"
        if (current.kind === "error") return "error"
        if (current.kind === "limit") return "sorry"
        // How she felt about this reply: chat.py's `mood`, a key of
        // JarvisOrb's `feelings`. None given is the plain happy hop.
        return current.mood || "happy"
    }

    // ── entry points ────────────────────────────────────────────────────
    // Settings -> AI. Off means off: no pill, no voice.
    readonly property bool enabled: UiConfig.aiEnabled !== "off"
    onEnabledChanged: {
        if (enabled) return
        if (liveProc.running) liveProc.running = false     // and Claude with it
        cancel()
        clear()
    }
    // Who answers, with which model and how hard it thinks (Settings -> AI ->
    // Agent). `providers` is what each CLI says it offers today (chat.py
    // models): { claude: { name, ready, why, models: [{ id, name, efforts,
    // effort, default }] }, … }. No model name is written down here. Asked at
    // startup, and again when the panel or Settings opens if the last answer is
    // over 10 min old, so a CLI update shows up without a relaunch.
    readonly property var providerIds: ["claude", "codex", "agy", "opencode"]
    property var providers: ({})
    // None of the four is needed since 2026-12-24 (the installer's Apps list), so the one
    // picked in Settings may not be here: then it is the first that is.
    readonly property string provider: {
        const want = providerIds.indexOf(UiConfig.aiProvider) >= 0 ? UiConfig.aiProvider : "claude"
        const here = p => !providers[p] || providers[p].installed !== false
        return here(want) ? want : providerIds.find(here) || want
    }
    // And with none of them she stays off and says why (Ahaan, same day: "if none are
    // selected eve should stay disabled and show no model provider selected or sumn").
    readonly property bool noAi: providerIds.every(p => providers[p] && providers[p].installed === false)
    // -> true, having said so, when there is nobody to ask. It also looks again, so the
    // press after installing one works.
    function _nobody() {
        if (!noAi) return false
        if (phase === "idle" || phase === "result") _show({ kind: "error", msg: "No AI selected. Install Claude Code, Codex, Gemini or OpenCode" })
        forgetModels(); refreshModels()
        return true
    }
    readonly property var chosen: choiceOf(provider)
    readonly property string model: chosen.model
    readonly property string effort: chosen.effort
    function providerName(p) { return providers[p] ? providers[p].name : ({ claude: "Claude", codex: "ChatGPT", agy: "Gemini", opencode: "OpenCode" })[p] }
    // -> { model, effort, name }, the same fallbacks as chat.py's pick(): a
    // model or an effort that is gone becomes that provider's default, effort too:
    // "max" was chosen for the model that left.
    function choiceOf(p) {
        const raw = p === "claude" ? (UiConfig.aiPickClaude || UiConfig.aiModel + ":medium")
                  : p === "codex" ? UiConfig.aiPickCodex : p === "opencode" ? UiConfig.aiPickOpencode : UiConfig.aiPickAgy
        const have = providers[p] && providers[p].models ? providers[p].models : []
        const cut = raw.indexOf(":")
        const id = cut < 0 ? raw : raw.slice(0, cut), want = cut < 0 ? "" : raw.slice(cut + 1)
        const own = have.find(x => x.id === id)
        const m = own || have.find(x => x.default) || have[0]
        if (!m) return { model: id, effort: want, name: id ? id.charAt(0).toUpperCase() + id.slice(1) : providerName(p) }
        return { model: m.id, effort: own && (m.efforts || []).indexOf(want) >= 0 ? want : (m.effort || ""), name: m.name }
    }
    property double _modelsAt: 0
    // After a sign-in the last answer is wrong, however new it is.
    function forgetModels() { _modelsAt = 0 }
    function refreshModels() {
        if (modelsProc.running || Date.now() - _modelsAt < 600000) return
        _modelsAt = Date.now()
        modelsProc.running = true
    }
    Process {
        id: modelsProc
        command: ["python3", root.chat, "models"]
        stdout: StdioCollector {
            onStreamFinished: { try { root.providers = JSON.parse(text) } catch (e) {} }
        }
        stderr: StdioCollector {}
    }
    // ── out of usage: who answers instead (2026-12-23) ─────────────────
    // Ahaan: "when any provider hits limit it shows that with a link line to
    // opencode with the others as cards below it ... and i can select the one
    // and it switches to that". EveSwitch.qml draws it, in two places: the card
    // a refused message ends on (kind "limit"), where picking also sends that
    // message again, and the home card for as long as the limit lasts.
    //
    // A limit is what chat.py last heard: { name, until (ms, 0 unknown), at,
    // model ("" for all of them) }. In memory only. After a relaunch the next
    // message finds out again, and a refusal costs nothing.
    property var limits: ({})
    property double now: Date.now()
    function limitOf(p) {
        const l = limits[p]
        if (!l || (l.model !== "" && l.model !== choiceOf(p).model)) return null
        // With no time given, half an hour, then it is worth another try.
        return now < (l.until || l.at + 1800000) ? l : null
    }
    // "Session limit reached, resets in 2h 14m": his wording (2026-11-11),
    // chosen over one with the clock time. Whole minutes, rounded UP:
    // truncating made 3d 4h read "3d 3h" a second later, and the last minute
    // "resets in 0m".
    function limitText(l) {
        if (!l) return ""
        if (!l.until || l.until <= now) return l.name + " reached"
        const mins = Math.ceil((l.until - now) / 60000), h = Math.floor(mins / 60)
        return l.name + " reached, resets in " + (h >= 24 ? Math.floor(h / 24) + "d " + h % 24 + "h" : h ? h + "h " + mins % 60 + "m" : mins + "m")
    }
    Timer {
        interval: 15000; repeat: true
        running: root.expanded && Object.keys(root.limits).length > 0
        triggeredOnStart: true
        onTriggered: root.now = Date.now()
    }
    // Everyone but `from`, OpenCode first (free, so it is the one always
    // there), ready ones only. One that is out itself is shown and cannot be
    // picked.
    function othersThan(from) {
        const ids = ["opencode"].concat(providerIds.filter(p => p !== "opencode"))
        return ids.filter(p => p !== from && providers[p] && providers[p].ready)
            .map(p => ({ id: p, name: providerName(p), model: choiceOf(p).name, off: !!limitOf(p) }))
    }
    // Who ran out: the refused message's, else the one chosen now.
    readonly property string switchFrom: !prompting && current && current.kind === "limit" ? current.provider : provider
    readonly property var switchTo: othersThan(switchFrom)
    readonly property bool switchable: switchTo.some(o => !o.off)
    // The home card shows the board in place of her greeting.
    readonly property bool blocked: switchable && !!limitOf(provider)
    // The one the cable goes to, by name: the list can change under it.
    property string switchPick: ""
    readonly property int switchAt: {
        const i = switchTo.findIndex(o => o.id === switchPick && !o.off)
        return i >= 0 ? i : switchTo.findIndex(o => !o.off)
    }
    function switchStep(d) {
        for (let i = switchAt + d; i >= 0 && i < switchTo.length; i += d)
            if (!switchTo[i].off) { switchPick = switchTo[i].id; return }
    }
    // A click on another one lets the cable get there first.
    function switchGo(i) {
        const o = switchTo[i]
        if (!o || o.off || switchTimer.running) return
        switchTimer.interval = i === switchAt ? 1 : 340
        switchPick = o.id
        switchTimer.start()
    }
    signal switching()                  // a pick is being made: the board holds still
    Timer {
        id: switchTimer
        onTriggered: {
            const p = root.switchPick
            if (!p || !root.switchTo.some(o => o.id === p && !o.off)) return
            root.switching()
            root.switchPick = ""
            // The same key Settings writes, and set here too so it is true now.
            UiConfig.aiProvider = p
            Quickshell.execDetached([Settings.scriptDir + "/ui-prefs.sh", "set", "AI_PROVIDER", p])
            const c = root.current
            if (root.prompting) root.warm()
            else if (c && c.kind === "limit" && c.job) root._start(c.job)
        }
    }

    // Settings -> AI -> EVE's capabilities (Basic / Advanced) is gone since
    // 2026-11-03: there is one kit, the broker's (chat.py's header says why).
    // UiConfig still reads AI_LEVEL from an old ui.conf; nothing uses it.

    // "Continue on the web" on a sealed reply (JarvisCard): a NEW
    // conversation, with the request in the pill for Ahaan to read, edit and
    // send. Nothing goes anywhere until he presses Enter.
    property string draft: ""
    function continueOnWeb(text) {
        if (!enabled) return
        dismiss()
        draft = String(text || "")
        open(false, true)
    }

    // SUPER+ALT+E: the selected text, as an attachment of a NEW conversation
    // (chat.py selection), so "explain this" needs no copy and paste.
    function sendSelection() {
        if (!enabled || _nobody()) return
        selProc.running = false
        selProc.running = true
    }
    Process {
        id: selProc
        command: ["python3", root.chat, "selection"]
        stdout: StdioCollector {
            onStreamFinished: {
                let f = []
                try { f = JSON.parse(text).files || [] } catch (e) {}
                root.open(false, true)
                if (f.length) root.attach(f)
            }
        }
        stderr: StdioCollector {}
    }

    // fresh: SUPER+SPACE, a new conversation from this message on.
    function open(withVoice, fresh) {
        if (!enabled || _nobody()) return
        voice = !!withVoice
        voxOff = false
        // SUPER+SPACE again on a new chat not started yet: it is already that.
        if (prompting && fresh && sessionTitle === "" && sessionId !== _openSid) { listOpen = false; return }
        // What the card started from, so Esc can put it back: a cancelled
        // SUPER+SPACE must not leave the reply box under a resting reply
        // sending into a conversation nobody started.
        if (!prompting) { _openSid = sessionId; _openTitle = sessionTitle; _newHint() }
        if (fresh || sessionId === "") newSession()
        listOpen = false
        prompting = true
        // A finished reply that was on screen rests behind the orb, so Esc
        // here closes the island instead of uncovering it. One with a queue
        // behind it does not: the queue runs when it is dismissed.
        if (phase === "result" && _keeps(current) && !queue.length) {
            hidden = true; _parked = false; resting = true
        }
        listSessions()
        refreshModels()
        warm()
    }

    property string _openSid: ""
    property string _openTitle: ""
    function cancel() {
        if (!prompting) return
        if (_openSid !== "" && sessionId !== _openSid) {
            sessionId = _openSid; sessionTitle = _openTitle
            // A reply still on screen needs Claude on ITS session again.
            if (phase === "result" && !resting && current && current.kind === "reply") warm()
        }
        if (voice && voxState !== "idle") _vox("cancel")
        voice = false
        listOpen = false
        _histFor = ""
        prompting = false
        previewMood = ""
        attachments = []
        cancelled()
        _closeIfDone()
    }

    function submit(text) {
        text = String(text || "").trim()
        if (!prompting) return
        if (text === "" && !attachments.length) { cancel(); return }
        voice = false
        listOpen = false
        _histFor = ""
        // Before prompting goes, or the card is null for one binding pass and
        // the island starts to close.
        _enqueue({ text: text, sid: sessionId, title: sessionTitle, files: _takeFiles() })
        hidden = true                   // the words are in the bar, "+1" if this one waits
        prompting = false
    }

    // The reply box under a finished answer (Bar.qml): the same as sending
    // from the pill, without the pill — no flight, the card simply turns into
    // the status line and then the next reply, in the same conversation.
    function followUp(text) {
        text = String(text || "").trim()
        if (!enabled || (text === "" && !attachments.length)) return
        _enqueue({ text: text, sid: sessionId, title: sessionTitle, files: _takeFiles() })
    }

    // Behind whatever is already waiting. A finished reply is simply replaced.
    function _enqueue(job) {
        queue = queue.concat([job])
        if (phase === "result") { _clear(); phase = "idle" }
        if (phase !== "idle") return
        const next = queue[0]
        queue = queue.slice(1)
        _start(next)
    }

    // The conversation the running turn belongs to. Not always sessionId: the
    // home card can be open on another one while this runs.
    property string _runSid: ""
    property var _job: null             // its message, to send again elsewhere
    function _start(job) {
        _clear()
        previewMood = ""
        _runSid = job.sid
        if (!prompting && sessionId !== job.sid) { sessionId = job.sid; sessionTitle = job.title || "" }
        _job = job
        query = job.text
        queryFiles = (job.files || []).map(f => f.split("/").pop())
        hidden = true               // in the bar, and the keys go back to the window (see `card`)
        _status()                   // first, or the bar opens on the last turn's word
        phase = "working"
        _send(job)
    }

    // A finished reply clicked away (or Esc, or a tenant opening) RESTS
    // rather than ending (Ahaan, 2026-11-02: "leave the eve icon in the bar
    // so if i close the reply box (post reply), i can open again right there
    // by left clicking the eve icon"). The orb stays, the reply is kept,
    // a left click on the orb brings it back with its reply box — the same
    // conversation goes on from there — and a right click clears it for good
    // (interrupt() when not busy). Claude itself is stopped while it rests:
    // its life is still "something open on screen" (see _closeIfDone), and a
    // parked orb can sit there for hours. Reopening warms it again — ~1 s
    // more to the first word of the next follow-up, measured cold vs warm
    // below (2.3 s / 1.2 s).
    // Errors still go by themselves after 4 s: nothing in one to come back to.
    // A queue waiting on this card still runs the moment it is clicked away.
    property bool resting: false
    // A refused message rests too: it is not sent yet, and could be long.
    function _keeps(c) { return !!c && (c.kind === "reply" || c.kind === "limit") }
    function dismiss() {
        // The home card goes, and what is under it too, except an approval:
        // it has not been seen yet, so this click cannot be the answer to it.
        if (prompting) { cancel(); if (approvals.length) return }
        // Clicking away from a command is a no: it is the answer that changes
        // nothing, and the run is blocked until there is one.
        if (approvals.length) { deny(); return }
        if (busy) { hidden = true; return }     // the run carries on; the orb brings it back
        if (phase === "idle") return
        if (phase === "result" && _keeps(current) && !queue.length) {
            if (resting) return
            hidden = true; _parked = false; resting = true
            if (!prompting) attachments = []    // staged in a reply box clicked away
            _closeIfDone()
            return
        }
        clear()
    }
    // The whole card gone, orb and all: the right click on a resting or
    // finished reply, an error's 4 s, Settings turning EVE off.
    function clear() {
        if (approvals.length) { deny(); return }
        if (busy || phase === "idle") return
        _clear()
        if (!prompting) attachments = []        // staged in a reply box clicked away
        phase = "idle"
        if (queue.length) {                     // the next one goes the moment this is done
            const next = queue[0]
            queue = queue.slice(1)
            _start(next)
        } else _closeIfDone()
    }

    // The orb, right-clicked: Esc in Claude Code (Ahaan, 2026-10-26). Stops
    // the turn in flight by stopping chat.py — Claude and the broker with it;
    // the broker notices it was orphaned and drops any wait — and says so for
    // 4 s. The next message starts Claude again on the same session, so the
    // conversation goes on; anything queued runs once the card goes. A password
    // box EVE raised is closed: the root action it was for is off too.
    property bool _interrupted: false
    // Not busy, it clears a finished reply — shown or resting — orb and all
    // (Ahaan, 2026-11-02: "also clears eve from the bar if i right click
    // after a reply is done").
    function interrupt() {
        if (!busy) { clear(); return }
        if (approvals.length && approvals[0].kind === "privileged") privilegedCancel()
        approvals = []
        _result = null
        _interrupted = true
        if (liveProc.running) liveProc.running = false
        else { _interrupted = false; _show({ kind: "error", msg: "Interrupted", interrupted: true }) }
    }

    // The orb, clicked: closes a card, or brings back the one you hid.
    function orbClicked() {
        if (!enabled) return
        if (busy) { hidden = !hidden; return }
        // A parked reply (islandTaken) or a resting one: back, with its reply
        // box, and Claude started again for it.
        if (current && hidden) {
            hidden = false; _parked = false; resting = false
            if (current.kind === "reply") warm()
            return
        }
        if (current) dismiss()
    }

    // SUPER+SHIFT+A (`ipc call jarvis peek`): the current chat, open or shut
    // (Ahaan, 2026-12-22: "supershiftA opens the current chat"). It was the
    // orb's click and did nothing without an orb. Now with nothing in the bar
    // the last conversation comes back on its last reply, after a restart too
    // (chat.py history), and a chat with none opens the home card on it.
    function showCurrent() {
        if (!enabled || _nobody()) return
        if (prompting) {
            const fresh = _openSid !== "" && sessionId !== _openSid
            cancel()
            if (!fresh || (current && !hidden)) return     // it was on it already: shut
        }
        if (busy || current) { orbClicked(); return }
        const s = sessions.find(x => x.id === sessionId)
        if (s) openChat(s)
        else open(false, false)
    }

    // ── going into a chat ───────────────────────────────────────────────
    // On its last reply, with the reply box, and Left / Right through the
    // earlier ones. While another turn runs there is one card and it is that
    // turn's, so the home card stays up on the picked chat instead, and what
    // is sent from it waits its turn.
    property string _histFor: ""
    property string _histTitle: ""
    function openChat(s) {
        if (busy || queue.length || approvals.length) {
            if (!prompting) open(false, false)
            useSession(s)
            return
        }
        _histFor = s.id; _histTitle = s.title || ""
        const have = _store[s.id]
        if (have && have.length) { _showChat(s.id, have); return }
        histProc.running = false
        histProc.command = ["python3", root.chat, "history", s.id]
        histProc.running = true
    }
    function _showChat(sid, list) {
        if (_histFor !== sid) return            // cancelled, or another picked since
        _histFor = ""
        if (!list.length || busy || queue.length) {
            if (!prompting) open(false, false)
            useSession({ id: sid, title: _histTitle })
            return
        }
        if (voice && voxState !== "idle") _vox("cancel")
        voice = false
        _keep(sid, list)
        _clear()
        sessionId = sid; sessionTitle = _histTitle
        replies = list
        viewing = list.length - 1
        phase = "result"
        // Cross-fade and glide, as stepping through the replies does. Under
        // the home card this changes nothing yet; prompting going is the swap.
        browsing = true
        current = list[viewing]
        prompting = false
        browsing = false
        warm()
    }
    Process {
        id: histProc
        stdout: StdioCollector {
            onStreamFinished: {
                let d
                try { d = JSON.parse(text) } catch (e) { return }
                root._showChat(d.session, d.replies || [])
            }
        }
        stderr: StdioCollector {}
    }

    // ── sessions ────────────────────────────────────────────────────────
    property string sessionId: ""
    property string sessionTitle: ""            // "" for a conversation not started yet
    property var sessions: []                   // [{ id, title, model, updated }], newest first

    function newSession() {
        // RFC 4122 v4 from Math.random: an id for a transcript file, not a
        // secret, and chat.py checks its shape before using it.
        const h = "0123456789abcdef"
        let s = ""
        for (let i = 0; i < 36; i++) {
            if (i === 8 || i === 13 || i === 18 || i === 23) s += "-"
            else if (i === 14) s += "4"
            else if (i === 19) s += h[8 + Math.floor(Math.random() * 4)]
            else s += h[Math.floor(Math.random() * 16)]
        }
        sessionId = s
        sessionTitle = ""
    }
    function useSession(s) {
        if (!s) newSession()
        else { sessionId = s.id; sessionTitle = s.title || "" }
        if (prompting) warm()
    }
    function listSessions() { if (!listProc.running) listProc.running = true }

    Process {
        id: listProc
        command: ["python3", root.chat, "list"]
        stdout: StdioCollector {
            onStreamFinished: {
                let d
                try { d = JSON.parse(text) } catch (e) { return }
                root.sessions = d.sessions || []
                // First run after a restart: carry on where the last one was.
                if (root.sessionId === "" && d.current) {
                    const s = root.sessions.find(x => x.id === d.current)
                    if (s) root.useSession(s)
                }
                if (root.sessionId === "") root.newSession()
                // A title arrives once a new conversation's first answer does.
                const me = root.sessions.find(x => x.id === root.sessionId)
                if (me) root.sessionTitle = me.title
            }
        }
        stderr: StdioCollector {}
    }
    Component.onCompleted: { listSessions(); refreshModels() }

    // ── the status line ─────────────────────────────────────────────────
    property bool hidden: false
    property string live: ""
    property bool liveSealed: false     // the conversation has read something local (chat.py)
    property string status: "Thinking…"
    property string stepTool: ""
    // What she is doing, when there is a step to name; otherwise one of these,
    // "like you do", Ahaan said, meaning Claude Code's own spinner words. They
    // changed every 1.1 s until 2026-12-24: "this text also changes too
    // quickly. Let it be natural and slower". See _status() for the pace.
    readonly property var verbs: ["Thinking", "Mulling", "Pondering", "Skedaddling", "Noodling", "Cogitating",
                                  "Rummaging", "Tinkering", "Percolating", "Scheming", "Brewing", "Moseying",
                                  "Puzzling", "Wrangling", "Conjuring", "Fiddling", "Dazzling", "Marinating"]
    readonly property var steps: ({
        "WebSearch": "Searching the web", "WebFetch": "Reading a page", "web_search": "Searching the web",
        "web_fetch": "Reading a page", "web": "Searching the web",
        // jarvis/broker.py's tools, then `desktop`'s actions by their own names.
        "read": "Reading", "find": "Looking through your files", "study": "Reading all of it", "write": "Writing",
        "edit": "Editing", "bash": "Running a command", "look": "Looking at your screen", "status": "Checking your laptop",
        "todo": "Checking your tasks", "reminder": "Checking your reminders", "agenda": "Checking your day",
        "calendar": "Opening your calendar", "notes": "Opening your notes", "gita": "Opening the Gita", "docs": "Reading the manual",
        "open_url": "Opening a page", "open_app": "Opening an app", "open_file": "Opening a file", "files": "Moving files",
        "music": "On the music", "play_spotify": "Putting it on", "queue_music": "Lining it up", "settings": "In your settings",
        "wallpaper": "Changing the wallpaper", "screenshot": "Taking a screenshot", "record": "Recording" })
    // chat.py's own words for a step ("Read 3 of 12 parts") win over these.
    property string stepLabel: ""
    // The pace: a word stays 4 to 6 s, never the same twice running and never
    // on a beat; a real step 8 s, or until the next one, because nothing says
    // when a step has ended and 1.1 s took "Searching the web" away while it
    // was still searching. Nothing is up for less than 1.6 s: of steps that
    // come faster than that, only the last is shown.
    property double _saidAt: 0
    function _status() {
        const step = stepLabel || steps[stepTool] || ""
        let v = step + "…"
        while (!step && (v === "…" || v === status)) v = verbs[Math.floor(Math.random() * verbs.length)] + "…"
        if (v !== status) _saidAt = Date.now()
        status = v
        // A new interval also starts the wait again.
        _nextWord.interval = step ? 8000 + Math.random() * 500 : 4000 + Math.random() * 2000
    }
    function _step(tool, label) {
        // `desktop` is followed at once by which action it is (broker.py), and
        // an action with no words of its own leaves what is there.
        if (tool === "desktop" && !label) return
        stepTool = tool
        stepLabel = label
        if (!label && !steps[tool]) return
        const early = 1600 - (Date.now() - _saidAt)
        if (early <= 0) _status()
        else if (!_soon.running) { _soon.interval = early; _soon.start() }
    }
    Timer { id: _soon; onTriggered: if (root.phase === "working") root._status() }
    Timer {
        id: _nextWord
        interval: 4000; repeat: true
        // While a reply streams the card shows that instead, but the bar still
        // shows the words, and one that never changed would look hung.
        running: root.phase === "working" && (root.live === "" || root.hidden)
        // A labelled step stays until the next one: it is a count going up.
        onTriggered: { root.stepTool = ""; root._status() }
    }

    // ── manual mode: a command, yes or no ───────────────────────────────
    // chat.py's hook holds every Bash command until it is answered here.
    // Claude can ask for several at once (measured: uptime and whoami in one
    // turn), so they are queued and asked one by one.
    property var approvals: []          // [{ dir, id, command, description }]
    // Which button the keyboard is on: Left/Right move it, Enter answers it
    // (Ahaan, 2026-10-21, replacing Ctrl+Left/Right). It starts on Yes for
    // every command — his call the same day, over a first cut that started
    // on No. From 2026-12-22 the riskier ones started on No again; since
    // 2026-12-24 none do ("put the default for requests on the yes instead of
    // the no. Easier for me"). The cost is known: this surface takes the
    // keyboard the moment the card appears, so an Enter meant for something
    // else would be the yes. enter() is what stands against that.
    property bool approveYes: true
    // A third answer on a read outside ~/EVE: "Yes, all of <folder>/", the
    // rest of that folder free for the conversation (broker.may_read). The
    // keyboard's pick is 0 No, 1 Yes, 2 the folder; approveYes stays the
    // name the rest of the shell reads ("is the pick a yes of some kind").
    property int approvePick: 1
    onApprovePickChanged: approveYes = approvePick > 0
    onApproveYesChanged: if (approveYes !== (approvePick > 0)) approvePick = approveYes ? 1 : 0
    property double askedAt: 0          // when the card on screen came up
    function _startPick() { approvePick = 1; askedAt = Date.now() }
    // Enter on a card. Not in its first 0.6 s, and not a held key: nobody has
    // read it by then, so that Enter was the end of a sentence being typed, or
    // the answer to the card before it. A click has no such wait.
    function enter(repeat) {
        if (repeat || Date.now() - askedAt < 600) return
        if (approveYes) allow()
        else deny()
    }
    function allowFolder() {
        if (approvals.length && approvals[0].always) _answer(true, "folder")
    }
    // Advanced mode's broker asks through the same channel, with a `kind`
    // (action / read / write / privileged) and its own button label. A
    // privileged one has no buttons: the answer is the password box.
    function _approveCard(a) {
        return { kind: "approve", msg: a.description || "Run this command?", command: a.command,
                 yes: a.yes || "", what: a.kind || "command", privileged: a.kind === "privileged",
                 peekImage: a.peek_image || "", peekText: a.peek_text || "",
                 always: a.always || "", more: approvals.length - 1 }
    }
    // Enter / the Yes button never answers a privileged ask: only a password
    // the box accepted does (privilegedDone below).
    function allow() {
        if (!approvals.length || approvals[0].kind === "privileged") return
        if (approvePick === 2 && approvals[0].always) _answer(true, "folder")
        else _answer(true)
    }
    function deny()  {
        if (approvals.length && approvals[0].kind === "privileged") privilegedCancel()
        _answer(false)
    }
    function _answer(yes, word) {
        if (!approvals.length) return
        const a = approvals[0]
        approvals = approvals.slice(1)
        // The pick goes back to Yes only for a NEXT ask in the queue. With
        // none, the answered card is still drawn while the island fades it
        // out, and resetting here lit Yes on it for that moment after a No
        // (Ahaan, 2026-10-26: "for a flash of a second i saw the highlight go
        // onto the yes again"). A fresh ask resets it in _event instead.
        if (approvals.length) _startPick()
        // Detached and fire-and-forget: the answer is one small file.
        Quickshell.execDetached(["python3", root.chat, "answer", a.dir, a.id, word || (yes ? "yes" : "no")])
        _raiseNext()
    }

    // ── root, through the password box ─────────────────────────────────
    // The broker names an ACTION; the command is chosen here, from this
    // table, never taken from Claude. Finder raises the box (it already
    // refuses to open one over its socket — a box asked for by whatever
    // wanted the password); the password goes box -> privileged-run.sh and
    // never reaches chat.py. EVE hears only whether it went through.
    signal privilegedRequested(string reason, string command)
    signal privilegedCancel()
    readonly property var _rootCommands: ({
        firewall_on:  ["firewall.sh", "on"],
        firewall_off: ["firewall.sh", "off"]
    })
    function _raiseNext() {
        if (!approvals.length || approvals[0].kind !== "privileged" || awaitingPassword) return
        const c = _rootCommands[approvals[0].action]
        if (!c) { _answer(false); return }
        awaitingPassword = true
        privilegedRequested(approvals[0].description,
                            Sys.quote(Settings.scriptDir + "/" + c[0]) + " " + c.slice(1).join(" "))
    }
    function privilegedDone(ok) {
        if (!awaitingPassword) return
        awaitingPassword = false
        if (approvals.length && approvals[0].kind === "privileged") _answer(ok)
    }

    // ── files a reply names ─────────────────────────────────────────────
    // chat.py does the opening (Settings' editor for text, the xdg default
    // for the rest, the file manager for "reveal"); the card stays up, so a
    // second file can be opened from the same answer.
    function openPath(p)   { Quickshell.execDetached(["python3", root.chat, "open", String(p)]) }
    function revealPath(p) { Quickshell.execDetached(["python3", root.chat, "reveal", String(p)]) }

    // ── attachments ─────────────────────────────────────────────────────
    // Files and images sent WITH the next message (Ahaan, 2026-10-26:
    // "attach replies as images/files ... simply paste it, and [in the reply
    // box] even a drag and drop"). Ctrl+V in the pill or the reply box asks
    // `chat.py paste` first: a copied image is saved to the runtime dir and a
    // copied file is taken by its path; plain text pastes as it always did.
    // A drop on the reply box (or anywhere on the reply's catcher) adds the
    // dropped files. chat.py reads them into the message itself — images and
    // PDFs as blocks Claude sees, text inline — so none of it asks for a yes:
    // attaching is choosing to show it. Keys and vaults are still never sent.
    // One list for both surfaces; it goes with whichever sends first, and a
    // pill cancelled or a reply clicked away drops it.
    property var attachments: []        // [{ path, name, image }]
    property var queryFiles: []         // names sent with the message on screen
    property bool dragOver: false       // a drag is over a drop target: the box lights up
    // Text selected in the reply card, for the catcher's Ctrl+C. The card is
    // on the bar's surface (one per screen, inside a Variants delegate) and
    // the keys are on the catcher, which cannot reach it by id — so the card
    // writes its selection here and the catcher reads it (JarvisCard's
    // "copying" has the rest).
    property string selection: ""
    function copySelection() {
        if (selection === "") return false
        Quickshell.execDetached(["wl-copy", "--", selection])
        return true
    }
    function attach(paths) {
        let a = attachments.slice()
        for (let p of paths) {
            p = String(p || "")
            if (p.startsWith("file://")) p = decodeURIComponent(p.slice(7))
            if (!p.startsWith("/") || a.some(x => x.path === p)) continue
            a.push({ path: p, name: p.split("/").pop(),
                     image: /\.(png|jpe?g|webp|gif|bmp|tiff?|heic|avif|jxl|svg)$/i.test(p) })
        }
        attachments = a.slice(0, 10)    // chat.py's MAX_ATTACH
    }
    function detach(i) {
        if (i < 0) i = attachments.length - 1
        if (i < 0 || i >= attachments.length) return
        const a = attachments.slice()
        a.splice(i, 1)
        attachments = a
    }
    function _takeFiles() {
        const f = attachments.map(x => x.path)
        attachments = []
        return f
    }
    // target: the TextInput the Ctrl+V was pressed in; it gets the ordinary
    // text paste when the clipboard holds no file or image.
    function paste(target) {
        pasteProc.target = target
        if (!pasteProc.running) pasteProc.running = true
    }
    Process {
        id: pasteProc
        property var target: null
        command: ["python3", root.chat, "paste"]
        stdout: StdioCollector {
            onStreamFinished: {
                let f = []
                try { f = JSON.parse(text).files || [] } catch (e) {}
                if (f.length) root.attach(f)
                else if (pasteProc.target) pasteProc.target.paste()
            }
        }
        stderr: StdioCollector {}
    }

    // ── internals ───────────────────────────────────────────────────────
    function _clear() {
        query = ""; queryFiles = []; current = null; selected = 0; live = ""; hidden = false; _parked = false; resting = false
        awaitingPassword = false; stepTool = ""; stepLabel = ""; liveSealed = false; _soon.stop()
    }

    function _event(line) {
        let e
        try { e = JSON.parse(line) } catch (err) { console.warn("eve: bad line:", line); return }
        if (e.ev === "step") root._step(e.tool || "", e.label || "")
        else if (e.ev === "delta") { root.stepLabel = ""; root.live = e.text || ""; root.liveSealed = !!e.sealed }
        else if (e.ev === "approve") { if (!root.approvals.length) root._startPick(); root.approvals = root.approvals.concat([e]); root._raiseNext() }    // `hidden` stays as it is: answered, the card goes back up
        else if (e.ev === "result") {
            if (e.kind === "reply") { e.query = root.query; e.attached = root.queryFiles; if (root._runSid === root.sessionId) root.sessionTitle = e.title || root.sessionTitle }
            if (e.kind === "limit") {
                root.now = Date.now()
                root.limits = Object.assign({}, root.limits, { [e.provider]:
                    { name: e.name || "Usage limit", until: (e.resets || 0) * 1000, at: root.now, model: e.model || "" } })
                // Nobody to offer: said like any other error.
                const l = root.limits[e.provider]
                e = root.othersThan(e.provider).some(o => !o.off)
                    ? { kind: "limit", provider: e.provider, limit: l, query: root.query, attached: root.queryFiles, job: root._job }
                    : { kind: "error", msg: root.limitText(l) }
                root.switchPick = ""
            } else if (e.kind === "reply" && root.limits[root._liveKey.split("|")[0]]) {
                const l = Object.assign({}, root.limits)        // it answers again
                delete l[root._liveKey.split("|")[0]]
                root.limits = l
            }
            root._result = e
        }
        else if (e.ev === "done") _finish()
    }
    property var _result: null

    function _finish() {
        const card = _result || { kind: "error", msg: providerName(provider) + " didn't answer" }
        _result = null
        approvals = []
        listSessions()
        _show(card)
    }

    // Another tenant holding the island (todo, calendar, reminders, music,
    // Gita), told by Bar.qml. A reply that lands while one is open waits
    // behind the orb instead of taking the island: "open my calendar" opened
    // it, then "Opened the calendar." arrived, expanded EVE, and islandOnly
    // closed the calendar again a second later (Ahaan, 2026-10-26). It comes
    // up by itself once that panel closes (Ahaan: "eves reply can show after
    // i close that panel"), or sooner from a click on the orb.
    property bool islandTaken: false
    property bool _parked: false
    onIslandTakenChanged: {
        if (islandTaken || !_parked) return
        _parked = false
        if (phase === "result" && current) hidden = false
    }

    // The finished replies of this conversation, oldest first, so Left/Right
    // in the empty reply box can go back to an earlier answer and the prompt
    // it answered (Ahaan, 2026-11-13: "i can only see the latest one and i
    // might wanna go back too"). In memory only: a restart, a new
    // conversation or another picked from the list starts it empty. Capped,
    // since each holds a whole answer. `viewing` is the one on the card.
    //
    // Kept PER SESSION (2026-11-13): SUPER+SPACE swaps in a fresh id at once
    // and Down in the pill swaps it again to an older chat, so wiping on every
    // change lost the "1/3" of a conversation that was never left (Ahaan: Down
    // into the same chat, or Esc on the pill, "removes the prompt history even
    // though im in the same chat"). Switching now loads that session's list.
    property var replies: []
    property int viewing: -1
    property var _store: ({})
    onSessionIdChanged: {
        replies = _store[sessionId] || []
        viewing = replies.length - 1
    }
    // `browsing` is true only while the swap below runs, so Bar.qml's
    // onCardChanged can tell a step through the replies from a new one: it
    // cross-fades the card and glides the island to the new size, with the
    // reply box (another surface) staying where it is and following the
    // island's bottom edge. (Hiding the box around the swap was tried first
    // and read as choppy: Ahaan, 2026-11-13.)
    property bool browsing: false
    function browse(d) {
        if (prompting || phase !== "result" || !current || current.kind !== "reply" || queue.length) return false
        const i = Math.max(0, Math.min(replies.length - 1, viewing + d))
        if (i === viewing || !replies[i]) return false
        viewing = i
        browsing = true
        current = replies[i]
        browsing = false
        return true
    }

    // Only the 3 newest conversations: each holds whole answers.
    function _keep(sid, list) {
        const st = Object.assign({}, _store)
        delete st[sid]                  // back in as the newest
        st[sid] = list
        const ids = Object.keys(st)
        if (ids.length > 3) delete st[ids[0]]
        _store = st
    }

    function _show(card) {
        if (card.kind === "reply") {
            const sid = _runSid || sessionId
            const list = (_store[sid] || []).concat([card]).slice(-30)
            _keep(sid, list)
            // The home card may be up on another chat: leave it there.
            if (!prompting && sessionId !== sid) { sessionId = sid; sessionTitle = card.title || "" }
            if (sessionId === sid) { replies = list; viewing = list.length - 1 }
        }
        current = card
        hidden = islandTaken            // an error too: the orb's mood says it, for its 4 s
        _parked = islandTaken
        phase = "result"
        collapseTimer.stop()
        // An error says what went wrong and goes after 4 s; a reply stays.
        if (card.kind === "error") { collapseTimer.interval = card.interrupted ? 3000 : 4000; collapseTimer.restart() }
        // A reply comes with a reply box: have Claude ready for it.
        if (card.kind === "reply") warm()
    }

    // "Interrupted" shows for 3 s (other errors 4), then the conversation's
    // last reply comes back with its reply box, so it can go on from there
    // (Ahaan, 2026-11-13: after an interrupt "i cannot continue the session
    // unless i manually go into it with super space and down arrow"). With no
    // earlier reply there is nothing to show, so it clears as before.
    Timer {
        id: collapseTimer
        onTriggered: {
            const last = replies.length ? replies[replies.length - 1] : null
            if (current && current.interrupted && last && !queue.length && !prompting && !approvals.length) {
                viewing = replies.length - 1
                browsing = true            // cross-fade, as stepping through replies does
                current = last
                browsing = false
                hidden = islandTaken; _parked = islandTaken
                warm()
            } else root.clear()
        }
    }

    // ── Claude, kept running ────────────────────────────────────────────
    // `chat.py serve MODEL SESSION` is started when the pill opens and when a
    // reply box appears, before anything is typed, and stays up for the
    // follow-ups: Enter then skips Claude Code's startup (measured from Enter
    // to the first word: 2.3 s started cold, 1.2 s pre-started). Messages go
    // in as JSON lines on its stdin; each turn ends with a "done" line. It is
    // keyed by model and session — picking another of either restarts it.
    //
    // Its life is the conversation's on screen (Ahaan, 2026-10-20): up from
    // the moment either key opens the pill, up while the reply panel is open
    // — so every reply from the box is fast — and stopped the moment nothing
    // is open: the panel clicked away, or the pill cancelled unsent. The
    // next ask (ipc `ask`) starts it again on the same session. A 2-minute idle
    // timer did this for one commit, and stopped Claude under an open panel.
    //
    // Waiting costs nothing: no request is made until a message is sent.
    // Staying up saves TIME, not tokens — each turn still sends the whole
    // conversation; what makes that cheap is the API's prompt cache
    // (~5 min), which works the same whether the process stayed up or not.
    property string _liveKey: ""                 // provider|model:effort|session of the running one
    property var _want: null                     // { key, sid, provider, model } to start next
    property var _outbox: []                     // lines waiting for it to be up

    // Never mid-turn: _ensure restarts Claude for another session, and the
    // home card opened on a new chat while she worked would have killed the
    // turn it was opened over. The queued message starts its own (_send).
    function warm() { if (!busy) _ensure(root.sessionId) }
    function _ensure(sid) {
        if (!enabled || !sid) return
        const pick = root.model + ":" + root.effort
        const key = root.provider + "|" + pick + "|" + sid
        if (liveProc.running && _liveKey === key) return
        _want = { key: key, sid: sid, provider: root.provider, model: pick }
        if (liveProc.running) liveProc.running = false     // onRunningChanged starts the new one
        else _launch()
    }
    // Nothing on screen and nothing running: Claude goes too.
    // A resting reply (dismiss) counts as nothing open: the orb is a way
    // back to it, not a conversation on screen.
    function _closeIfDone() {
        if (prompting || (phase !== "idle" && !resting) || queue.length || approvals.length) return
        _want = null
        _outbox = []
        if (liveProc.running) liveProc.running = false
    }
    function _launch() {
        if (!_want) return
        const w = _want
        _want = null
        _liveKey = w.key
        liveProc.command = ["python3", root.chat, "serve", w.provider, w.model, w.sid]
        liveProc.running = true
    }
    function _send(job) {
        _ensure(job.sid)
        _outbox = _outbox.concat([JSON.stringify({ text: job.text, files: job.files || [] }) + "\n"])
        if (liveProc.running && !_want) _flush()
    }
    function _flush() {
        const out = _outbox
        _outbox = []
        for (const l of out) liveProc.write(l)
    }

    Process {
        id: liveProc
        stdinEnabled: true
        // The broker's IPC calls go to THIS shell — a repo instance while
        // testing, the live one once deployed — not a hardcoded path.
        environment: ({ EVE_QS: String(Quickshell.shellDir || "").replace(/^file:\/\//, "") })
        stdout: SplitParser { onRead: data => root._event(data) }
        stderr: StdioCollector { id: liveErr }
        onStarted: root._flush()
        onRunningChanged: {
            if (running) return
            root._liveKey = ""
            if (root._want) root._launch()
        }
        onExited: (code, status) => {
            // Stopped on purpose (panel closed, or another model/session) between
            // turns is normal; mid-turn it is a failure to report.
            if (root._interrupted) {
                root._interrupted = false
                root._show({ kind: "error", msg: "Interrupted", interrupted: true })
            } else if (root.busy && !root._want) {
                console.warn("chat.py serve ended mid-turn:", liveErr.text)
                root._show({ kind: "error", msg: "Something went wrong — see the shell log" })
            }
        }
    }

    // Kept so Finder/Settings' jarvis password path still resolves; nothing
    // raises it since the planner went.
    function confirm() {}
    function choose(i) {}
    function passwordAccepted(token) { awaitingPassword = false }
    function passwordCancelled() { awaitingPassword = false }

    // ── voice ───────────────────────────────────────────────────────────
    // voxtype types into whatever has the keyboard, and the pill has it, so
    // the transcription simply arrives as typing. All this needs is to start
    // it, and to stop it on Enter and wait for the text.
    // (Its key went to "new conversation" on 2026-10-20, and came back as
    // SUPER+A on 2026-11-05: Ahaan wants to talk straight into Claude.)
    property string voxState: "idle"          // idle | recording | transcribing
    FileView {
        path: root.runtimeDir + "/voxtype/state"
        watchChanges: true
        onFileChanged: reload()
        onLoaded: root.voxState = (text() || "idle").trim()
    }
    Process {
        id: voxProc
        stderr: StdioCollector {}
        // Exit 1, "Voxtype daemon is not running" (measured with no daemon).
        // voxState cannot say this: the daemon deletes its state file on a
        // clean exit, and the watch leaves the last value in place.
        onExited: code => { if (code !== 0 && command[2] === "start") root.voxOff = true }
    }
    function _vox(verb) {
        voxProc.command = ["voxtype", "record", verb]
        voxProc.running = true
    }
    // Not `=== "idle"`, for the same stale value: from a state that says the
    // daemon is gone, trying is what finds out, and what sets voxOff.
    function startVoice() { if (voxState !== "recording" && voxState !== "transcribing") { voxOff = false; _vox("start") } }
    function stopVoice()  { if (voxState === "recording") _vox("stop") }

    // SUPER+A (`ipc call jarvis voice`). Closed: a new conversation, listening,
    // the same way SUPER+SPACE is the new-conversation key. Listening: stop, so
    // the words can be read and edited before Enter (Enter alone stops AND
    // sends; see Bar.qml jarvisCatch.send()). Otherwise, pill already up: dictate into
    // it, at the cursor, keeping what is there.
    function listen() {
        if (!enabled) return
        if (!prompting) { open(true, true); return }
        voice = true
        if (voxState === "recording") listenStop.restart()
        else if (voxState !== "transcribing") startVoice()
    }
    // The stop comes from a key chord, so SUPER can still be down when
    // transcription ends (0.16 s after a stop on Parakeet, voice-typing.sh).
    // wtype's keys and a held SUPER may read as compositor binds, and the
    // transcript can hold a "c" (SUPER+C closes the window). That combination
    // is reasoned, not measured. Waiting costs a little extra recording.
    Timer {
        id: listenStop
        interval: 350
        onTriggered: if (root.prompting) root.stopVoice()
    }
}
