// Jarvis.qml — EVE's IPC. Everything she shows is in the bar's centre island:
// the card is JarvisCard.qml, the message box and the keys are Bar.qml's
// jarvisCatch, and the state is JarvisState.qml.
//
// This file was the pill: a floating launcher-style card in the middle of the
// screen that folded into the orb and flew to the bar on Enter (2026-10-05 to
// 2026-12-22). Ahaan: "Get rid of the floating pill and always open the agent
// panel." It is in git history, flight and all.
import QtQuick
import Quickshell
import Quickshell.Io

Scope {
    id: scope

    IpcHandler {
        target: "jarvis"
        function fresh(): void { JarvisState.open(false, true) }
        // SUPER+A: JarvisState.listen says what each press does.
        function voice(): void { JarvisState.listen() }
        function close(): void { JarvisState.dismiss() }
        // The home card's chat list: Down, and Enter on row i (0 = New chat).
        function chats(): void { if (!JarvisState.prompting) JarvisState.open(false, true); JarvisState.openList() }
        function pick(i: int): void { if (JarvisState.prompting) JarvisState.pick(i) }
        // SUPER+SHIFT+A: the current chat, open or shut.
        function peek(): void { JarvisState.showCurrent() }
        // SUPER+ALT+E: the selected text into a new conversation.
        function selection(): void { JarvisState.sendSelection() }
        // For driving it with no keyboard — which is how a repo instance gets
        // exercised before anything is deployed (CLAUDE.md step 2).
        function ask(text: string): void { JarvisState.open(false, false); askTimer.text = text; askTimer.restart() }
        // A feeling on her orb, by name (JarvisOrb.qml's `feelings`).
        function mood(name: string): void { JarvisState.preview(name) }
        function allow(): void { JarvisState.allow() }
        function deny(): void { JarvisState.deny() }
        function interrupt(): void { JarvisState.interrupt() }
        function state(): string {
            return JSON.stringify({ phase: JarvisState.phase, prompting: JarvisState.prompting,
                                    mood: JarvisState.mood, queue: JarvisState.queue,
                                    card: JarvisState.card, listOpen: JarvisState.listOpen,
                                    viewing: JarvisState.viewing, replies: JarvisState.replies.length, expanded: JarvisState.expanded,
                                    interactive: JarvisState.interactive,
                                    hidden: JarvisState.hidden, resting: JarvisState.resting,
                                    orb: JarvisState.orbVisible,
                                    session: JarvisState.sessionId, title: JarvisState.sessionTitle,
                                    model: JarvisState.model, sessions: JarvisState.sessions.length })
        }
    }
    Timer {
        id: askTimer
        property string text: ""
        interval: 350
        onTriggered: JarvisState.submit(text)
    }
}
