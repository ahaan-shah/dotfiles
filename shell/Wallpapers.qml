pragma Singleton

import QtQuick
import Quickshell

// Setting the wallpaper. One call, and it is a shell-out.
//
// The apply pipeline (record the path, then pywal, the cava gradient sync and
// `hyprctl reload` through palette.sh) lives in apply-wallpaper.sh alongside
// this file — it is a shell pipeline with a lot of independent side effects,
// not worth reimplementing inline in QML piece by piece, and it has to stay
// runnable from a terminal because install.sh calls it on a fresh machine.
//
// ── This file used to do the LISTING too ──────────────────────────────────
// It held the directory walk (`ls -1 ~/Pictures/wallpapers`), the cached list
// and a substring search over it, because finder had a wallpaper MODE — ALT+W,
// its own result list — and that mode was its only caller. On 2026-09-15 the
// picker became a settings page instead (Settings.qml, Theme → Wallpapers) and
// the keybind went with it. A settings listing comes from a script, like every
// other listing on that card, so the directory walk moved to
// scripts/wallpapers.sh — which has to walk two shapes rather than one:
// Ahaan's own, flat at the top of ~/Pictures/wallpapers, and the per-palette
// <theme>/ directories beside them that the "By palette" page reads.
//
// What is left is the half nothing replaced. Settings.activate() calls it with
// the absolute path the listing carried.
QtObject {
    id: root

    function apply(path) {
        // Detached, one run per pick. As a single Process, a pick made while the
        // last one was still running was dropped, and since 2026-12-25 the script
        // waits for the fade, so that would be most quick picks.
        Quickshell.execDetached(["setsid", "sh", "-c",
            'exec "$0" "$1" </dev/null >/dev/null 2>&1',
            Quickshell.shellPath("apply-wallpaper.sh"), path])
    }
}
