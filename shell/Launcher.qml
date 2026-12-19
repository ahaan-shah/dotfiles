pragma ComponentBehavior: Bound

import QtQuick
import Quickshell
import Quickshell.Wayland
import Quickshell.Io

Scope {
    Variants {
        model: Quickshell.screens

        PanelWindow {
            id: win
            required property ShellScreen modelData
            screen: modelData

            anchors { top: true; left: true; right: true; bottom: true }

            // Mapped only while the launcher is actually up.
            //
            // Without this the window is a FULL-SCREEN layer surface on the
            // OVERLAY level for the entire life of the session — measured with
            // `hyprctl layers`, finder sat there at 1440x766 with nothing on
            // screen. Every frame the compositor ever draws then blends one more
            // full-screen layer over the top of everything, for a launcher that
            // is visible for a few seconds a day. Every one of the taskbar's own
            // full-screen click-catchers is bound to its panel's visibility for
            // exactly this reason (`visible: root.dispVisible`, and five more
            // like it); finder was the one that never was.
            //
            // The `mask` below stays as well. It is what makes clicks fall
            // through during the frame either side of a map/unmap, and it costs
            // nothing.
            visible: finder.shown

            WlrLayershell.layer:     WlrLayer.Overlay
            WlrLayershell.namespace: "finder"
            WlrLayershell.keyboardFocus: finder.shown
                                         ? WlrKeyboardFocus.Exclusive
                                         : WlrKeyboardFocus.None
            color:         "transparent"
            implicitWidth:  screen.width
            implicitHeight: screen.height

            mask: Region { item: finder.shown ? null : emptyRegion }
            Item { id: emptyRegion; width: 0; height: 0 }

            // The menu is never on screen without the keyboard: if it loses
            // it, or never gets it, it closes (2026-12-19). Exclusive alone
            // did not guarantee that; it was left visible and deaf to Esc
            // after a lock (the reported case) and other things not pinned
            // down. Taking the grab back was tried first and clashed with
            // slurp, so: one rule, no contest with the lock screen or anyone.
            //
            // The exception is a screenshot of the menu itself. slurp takes
            // the keys (F11, ALT+Print), and grim is in the list so the menu
            // is still there when the frame is taken. Window.active measured
            // on a 1 px layer: it follows the grab both ways.
            //
            // Losing the keys is acted on at once. The 300 ms timer is only for
            // a menu that never got them: at open there are a few frames
            // between mapping and focus. It was the only path at first, and
            // the close visibly lagged.
            Connections {
                target: finder
                function onHasKeysChanged() {
                    if (finder.shown && !finder.hasKeys) selectorCheck.running = true
                }
            }
            Timer {
                interval: 300; repeat: true
                running: finder.shown && !finder.hasKeys
                onTriggered: selectorCheck.running = true
            }
            Process {
                id: selectorCheck
                command: ["pgrep", "-x", "slurp|hyprpicker|grim"]
                onExited: code => { if (code !== 0 && !finder.hasKeys) finder.dismiss() }
            }

            Finder {
                id: finder
                anchors.fill: parent
                screenWidth:  win.screen.width
                screenHeight: win.screen.height
            }
        }
    }
}
