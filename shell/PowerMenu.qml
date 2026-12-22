pragma Singleton

import QtQuick
import Quickshell.Io

// The power actions and their schedule. Began as a 1:1 port of
// scripts/powermenu.sh's option list + case dispatch. Icon glyphs are a
// separate field (not baked into the label string like the original rofi
// listing did) so Finder's icon tile can
// render them properly — these MDI codepoints are outside the BMP (need a
// UTF-16 surrogate pair), and Finder previously derived tile icons via
// title.charAt(0), which only grabs the lead surrogate and renders as a
// broken glyph ("?"). Rendering the full glyph string fixes that.
QtObject {
    id: root

    readonly property var items: [
        // First, on Ahaan's ask, and it is also the only row here that does
        // not end the session — everything below it either suspends the
        // machine or logs you out, so the one reversible action belongs where
        // the selection already is when the menu opens.
        { icon: "󰌾", label: "Lock",      key: "lock" },
        { icon: "󰤄", label: "Sleep",     key: "sleep" },
        { icon: "󰜗", label: "Hibernate", key: "hibernate" },
        { icon: "󰐥", label: "Shutdown",  key: "shutdown" },
        { icon: "󰜉", label: "Reboot",    key: "reboot" },
        { icon: "󰍃", label: "Logout",    key: "logout" }
    ]

    // What the menu lists: the actions, then the door to the Schedule page,
    // then the way out of a schedule while there is one. Both surfaces
    // (SUPER+Escape and Settings -> System) read this, and both turn
    // "schedule" into a page of their own; the page itself lists `items`.
    readonly property var menu: root.items.concat(
        [{ icon: "󰔛", label: "Schedule", key: "schedule" }],
        root.pending ? [{ icon: "󰅖", key: "cancel",
                          label: "Cancel " + root.labelOf(root.pending.key).toLowerCase()
                                 + " at " + root.clock(root.pending.at) }] : [])

    function labelOf(key) {
        const hit = root.items.find(p => p.key === key)
        return hit ? hit.label : key
    }
    function clock(epoch) { return Qt.formatDateTime(new Date(epoch * 1000), "hh:mm AP") }

    // ── the schedule ──────────────────────────────────────────────────────
    // null, or { key, at } with `at` in epoch seconds. The timer is
    // scripts/power-timer.sh, not a Timer here, so it outlives SUPER+K; this
    // is a copy of its state file, read again whenever a menu opens.
    property var pending: null
    // The minutes typed on Settings' Schedule page, for the page after it.
    property int minutes: 30
    readonly property int maxMinutes: 1440

    // 0 for anything that is not a whole number of minutes within a day.
    function parseMinutes(text) {
        const t = String(text).trim()
        const n = /^[0-9]+$/.test(t) ? parseInt(t, 10) : 0
        return n >= 1 && n <= root.maxMinutes ? n : 0
    }

    // Hardcoded to ~/.config for the reason written under "lock" below.
    readonly property string _timer: "~/.config/scripts/power-timer.sh"

    function refresh() { statusProc.running = true }

    function schedule(key, mins) {
        const cmd = root._command(key)
        if (!cmd || root.parseMinutes(mins) === 0) return
        const at = Math.floor(Date.now() / 1000) + mins * 60
        // Detached, both halves: this one has to live for hours.
        schedProc.command = ["bash", "-c",
            "setsid " + root._timer + " run \"$@\" </dev/null >/dev/null 2>&1 &",
            "_", key, String(at), root.labelOf(key)].concat(cmd)
        schedProc.running = true
        root.pending = { key: key, at: at }
    }

    function cancelSchedule() {
        schedProc.command = ["bash", "-c", root._timer + " cancel"]
        schedProc.running = true
        root.pending = null
    }

    function run(key) {
        const cmd = root._command(key)
        if (!cmd) return
        const proc = (key === "sleep" || key === "hibernate") ? sleepProc : runProc
        proc.command = cmd
        proc.running = true
    }

    // The argv for an action, for run() now and for schedule() later.
    function _command(key) {
        switch (key) {
        case "lock":
            // The same launcher SUPER+L runs, and never a bare
            // `quickshell -c lockscreen`: it must guard against a double
            // launch without ever pkill-ing an existing instance, because a
            // WlSessionLock process that dies without setting locked = false
            // leaves the compositor locked with nothing listening. See that
            // script's own header.
            //
            // The path is HARDCODED to ~/.config, deliberately, and this is
            // the one place in this repo where resolving beside the shell
            // would be wrong. Everything else here resolves a sibling
            // directory so a repo instance exercises the repo's copy with no
            // deploy (apply-wallpaper.sh, Settings.scriptDir) — but the thing
            // being exercised there is a wallpaper or a listing, and the
            // thing being exercised here is the only surface on this desktop
            // whose failure mode is an unrecoverable session. A repo instance
            // should lock with the lock screen that is known to work.
            // ensure-hypridle.sh below is hardcoded for the same reason and
            // has been since it was written.
            //
            // No detach wrapper, and that is not an oversight: the script
            // already spawns its quickshell with `setsid … </dev/null
            // >/dev/null 2>&1 9>&-` and then exits. It writes nothing to the
            // pipe it inherits from us in the two seconds it is alive, so
            // there is nothing for SIGPIPE to land on — same shape as the
            // systemctl calls below.
            return ["bash", "-c", "~/.config/lockscreen/lockscreen-launch.sh"]
        case "hibernate":
            // Suspend-to-disk. Set up 2026-08-26: a 20G /swapfile plus the
            // resume hook and resume=/resume_offset= on the cmdline, because
            // zram alone cannot hold the image (it lives in the RAM being
            // saved). Preferred over Sleep for long idles — s2idle drains
            // ~1.5%/h here (~20% overnight) and deep/S3 is unusable on this
            // Raptor Lake firmware, never waking without a hard power cycle.
            // Same hypridle guard as Sleep below: logind emits PrepareForSleep
            // for hibernate too, so hypridle's before_sleep_cmd runs and
            // inhibit_sleep=3 holds the inhibitor until the session is really
            // locked — the machine cannot write the image while still unlocked.
            return ["bash", "-c",
                "~/.config/scripts/ensure-hypridle.sh; systemctl hibernate"]
        case "sleep":
            // ensure-hypridle.sh, not an inline respawn. hypridle is what runs
            // before_sleep_cmd (raising the lockscreen) and what holds the
            // delay inhibitor until the session is genuinely locked, so if it
            // has been toggled off via idle-inhibitor.sh the machine would
            // otherwise sleep unlocked. The previous inline
            // `hypridle & disown; sleep 0.5` looked equivalent but was not:
            // a Quickshell Process hands its child a pipe, so that hypridle
            // was killed by SIGPIPE as soon as this command exited, taking its
            // inhibitor with it. See ensure-hypridle.sh.
            return ["bash", "-c",
                "~/.config/scripts/ensure-hypridle.sh; systemctl suspend"]
        case "shutdown":
            return ["systemctl", "poweroff"]
        case "reboot":
            return ["systemctl", "reboot"]
        case "logout":
            return ["bash", "-c",
                "if [ \"$XDG_CURRENT_DESKTOP\" = \"Hyprland\" ]; then " +
                "hyprctl dispatch 'hl.dsp.exit()'; " +
                "elif [ \"$DESKTOP_SESSION\" = \"plasma\" ]; then " +
                "qdbus org.kde.ksmserver /KSMServer logout 0 0 0; " +
                "else pkill -KILL -u \"$USER\"; fi"]
        }
        return null
    }

    property var runProc: Process { id: runProc; running: false }
    property var sleepProc: Process { id: sleepProc; running: false }
    property var schedProc: Process { id: schedProc; running: false }
    property var statusProc: Process {
        id: statusProc
        running: true
        command: ["bash", "-c", root._timer + " status"]
        stdout: StdioCollector {
            id: statusOut
            onStreamFinished: {
                const f = statusOut.text.trim().split(" ")
                const at = parseInt(f[1], 10)
                const next = f.length >= 2 && at * 1000 > Date.now() ? { key: f[0], at: at } : null
                // Assigned only on a change: a new object with the same
                // contents still rebuilds the list and drops the selection.
                if (JSON.stringify(next) !== JSON.stringify(root.pending)) root.pending = next
            }
        }
    }
}
