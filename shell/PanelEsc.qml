import QtQuick

// Esc closes a bar dropdown (2026-12-11; Ahaan: Esc already closed the
// island's tenants, and the dropdowns could only be closed by clicking
// somewhere on the screen). One per dropdown window in Bar.qml.
//
// The windows already asked for OnDemand keyboard focus, but nothing in
// them held it, so a key went nowhere. This item takes it whenever `armed`
// turns true: on open, and again when a text field closes (Wi-Fi password,
// Bluetooth rename). A field that is open has focus instead, and its own
// Esc cancels just the field; the next Esc then reaches this and closes.
//
// A layer surface is not reliably focusable on the frame it maps, so it
// retries the way Calendar.qml and the todo list do: every 40 ms, up to
// 12 times, until it has active focus.
Item {
    id: esc
    property bool armed: false
    signal escaped()

    focus: true
    Keys.onEscapePressed: esc.escaped()

    onArmedChanged: if (armed) { retry.tries = 0; retry.start() } else retry.stop()
    Timer {
        id: retry
        property int tries: 0
        interval: 40; repeat: true
        onTriggered: {
            esc.forceActiveFocus()
            if (esc.activeFocus || ++tries > 12) stop()
        }
    }
}
