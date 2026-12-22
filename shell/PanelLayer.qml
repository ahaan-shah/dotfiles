// PanelLayer.qml: the bar and its panels over a fullscreen window.
//
// Hyprland hides the Top surfaces that were there when a window went
// fullscreen and shows one mapped after it. So the bar was gone and a panel
// opened over it was not: the island's tenants draw only their contents and
// leave the ground to the bar, and the notification center came up as loose
// text on the page (Ahaan's screenshot, 2026-12-22; `hyprctl layers`:
// quickshell alpha 0, quickshell-notifications alpha 1).
//
// So the bar's window is unmapped while a window covers its screen, where it
// could not be seen anyway, and mapped again when something opens from it: new,
// it shows. Its space is held by a surface of its own (Bar.qml, barHolder), so
// no window moves for that.
//
// Moving the bar to Overlay and back was tried first and cannot work: a hidden
// surface gets no frame callbacks, so its request to change layer was never
// committed, and one that did get through stayed visible after going back.
//
// The panels go on Overlay there, above the bar whichever maps first: within
// one layer the later one is on top, and that was the bar as often as not.
pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Hyprland
import Quickshell.Wayland

Singleton {
    id: root
    // The bar's own dropdowns, told by Bar.qml.
    property bool dropdown: false
    // `amount` as well as `open`: a closing island is still the bar's ground.
    readonly property bool busy: root.dropdown || SpacesState.live || JarvisState.interactive || JarvisState.expanded
        || TodoState.open || TodoState.amount > 0.01 || CalendarState.open || CalendarState.amount > 0.01
        || RemindersState.open || RemindersState.amount > 0.01 || NotesState.open || NotesState.amount > 0.01
        || GitaState.open || GitaState.amount > 0.01 || MusicState.open || MusicState.amount > 0.01
        || NotifState.open || NotifState.amount > 0.01
        // Unlike the other two announcements: Ahaan just asked for this one.
        || BackupState.shown || BackupState.announceAmount > 0.01

    // Asked of the windows, never of the workspace's hasFullscreen. That is true for
    // a maximized window as well, which the bar stays up over, and it goes stale: a
    // workspace reply already on its way when fullscreen flips again overwrites the
    // new value, and Quickshell drops the refresh that would have put it right. It
    // was half of this check until 2026-12-22, and EVE's box came up over a page with
    // no island behind it (Ahaan's screenshot). 5 of 81 quick flips stuck like that,
    // the window's own state right in every one.
    function covered(monitor) {
        const ws = monitor ? monitor.activeWorkspace : null
        return !!ws && ws.toplevels.values.some(t => t.wayland && t.wayland.fullscreen)
    }
    readonly property bool now: root.covered(Hyprland.focusedMonitor)
    // Known before anything opens, and kept while something is: a panel that
    // changed layer when it was already up would be on its way there late.
    property bool over: false
    onNowChanged: if (!root.busy) root.over = root.now
    onBusyChanged: if (!root.busy) root.over = root.now
    Component.onCompleted: root.over = root.now
    readonly property int layer: root.over ? WlrLayer.Overlay : WlrLayer.Top
}
