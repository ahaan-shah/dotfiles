pragma Singleton

import QtQuick
import Quickshell.Io

// Fuzzy filename search via `fd` (fast filesystem walk) piped through
// `fzf --filter` (fuzzy scoring, non-interactive) across the user's home dir.
// Also builds previews for the selected result: plain text dump for text
// files, direct image display for pictures, and a rendered first page (via
// pdftoppm) for PDFs.
QtObject {
    id: root

    property var results: []      // [{name, path, isDir, subtext}]
    property string _query: ""

    property var _searchProc: Process {
        id: searchProc
        running: false
        stdout: StdioCollector {
            id: searchOut
            onStreamFinished: root._parseResults(searchOut.text)
        }
    }

    function search(query, limit) {
        root._query = query
        if (!query || query.length < 2) { root.results = []; return }
        const n = limit || 10
        // fd: search files+dirs under $HOME only, case-insensitive. No --hidden
        // — dotfiles/dotdirs (.cache, .config, .mozilla, etc.) are noisy and
        // not what the user means by "search my files", so leave them at fd's
        // default (excluded), which also keeps the tree small enough that no
        // --max-results cap is needed (fd enumerates ~60ms even unbounded).
        // fzf --filter: score+sort by the same query, non-interactive, best matches first.
        const cmd =
            "fd --type f --type d --exclude node_modules . ~ 2>/dev/null | " +
            "fzf --filter=" + Sys.quote(query) + " 2>/dev/null | head -n " + n
        searchProc.command = ["bash", "-c", cmd]
        searchProc.running = true
    }

    function _parseResults(raw) {
        const home = Sys.home
        const lines = raw.split("\n").map(l => l.trim()).filter(l => l.length > 0)
        root.results = lines.map(rawPath => {
            // fd appends a trailing "/" to directory results.
            const isDir = rawPath.endsWith("/")
            const p = isDir ? rawPath.slice(0, -1) : rawPath
            const parts = p.split("/")
            const name = parts[parts.length - 1]
            let dir = parts.slice(0, -1).join("/")
            if (home && dir.startsWith(home)) dir = "~" + dir.slice(home.length)
            return { name, path: p, isDir, subtext: dir }
        })
    }


    // ── Preview ──────────────────────────────────────────────────────
    // previewFor() is async across up to two hops (mime detection, then
    // pdf/text rendering) — fills `preview` and bumps `previewToken` when done.
    //
    // Every hop is guarded by comparing the path it was launched for against
    // `_previewPath` (the most recently *requested* path) before applying its
    // result. Without this, fast selection changes race: reassigning a
    // Process's `command` while it's still `running` is a no-op until the
    // in-flight run finishes, so a stale result for the previous item could
    // land and get shown as if it belonged to the newly selected one. Forcing
    // `running = false` before restarting, plus the path check as a second
    // line of defense, closes both halves of that race.
    property var preview: null   // {type:"text"|"image"|"pdf"|"none", text, source}
    property int previewToken: 0
    property string _previewPath: ""
    property string _mimeCallPath: ""
    property string _pdfCallPath: ""
    property string _textCallPath: ""

    function previewFor(path) {
        root._previewPath = path
        root.preview = null
        root._mimeCallPath = path
        if (mimeProc.running) mimeProc.running = false
        mimeProc.command = ["bash", "-c", "file --mime-type -b " + Sys.quote(path)]
        mimeProc.running = true
    }


    property var mimeProc: Process {
        id: mimeProc
        running: false
        stdout: StdioCollector {
            id: mimeOut
            onStreamFinished: root._onMime(mimeOut.text.trim())
        }
    }

    function _onMime(mime) {
        const path = root._mimeCallPath
        if (path !== root._previewPath) return   // superseded by a newer selection

        if (mime.startsWith("image/")) {
            // Encoded: a # or a % in the name made it a different file, and the
            // preview stayed empty (2026-12-24).
            root.preview = { type: "image", source: "file://" + encodeURI(path).replace(/#/g, "%23").replace(/\?/g, "%3F") }
            root.previewToken++
        } else if (mime === "application/pdf") {
            root._pdfCallPath = path
            const prefix = "/tmp/finder-preview-" + Math.floor(Math.random() * 1000000)
            if (pdfProc.running) pdfProc.running = false
            pdfProc.command = ["bash", "-c",
                "pdftoppm -png -f 1 -l 1 -r 120 " + Sys.quote(path) + " " + Sys.quote(prefix) + " && ls " + prefix + "*"]
            pdfProc.running = true
        } else if (mime.startsWith("text/") || mime === "application/json" || mime === "inode/x-empty") {
            root._textCallPath = path
            if (textProc.running) textProc.running = false
            textProc.command = ["bash", "-c", "head -c 6000 " + Sys.quote(path)]
            textProc.running = true
        } else {
            root.preview = { type: "none" }
            root.previewToken++
        }
    }

    property var pdfProc: Process {
        id: pdfProc
        running: false
        stdout: StdioCollector {
            id: pdfOut
            onStreamFinished: {
                if (root._pdfCallPath !== root._previewPath) return
                const f = pdfOut.text.trim().split("\n")[0]
                if (f) { root.preview = { type: "image", source: "file://" + f }; root.previewToken++ }
                else   { root.preview = { type: "none" }; root.previewToken++ }
            }
        }
    }

    property var textProc: Process {
        id: textProc
        running: false
        stdout: StdioCollector {
            id: textOut
            onStreamFinished: {
                if (root._textCallPath !== root._previewPath) return
                root.preview = { type: "text", text: textOut.text }
                root.previewToken++
            }
        }
    }

    function open(path, isDir) {
        // Folders go to filefinder by name, not through xdg-open: whichever editor
        // was installed last can claim inode/directory (it was codium.desktop once,
        // and folders opened in VSCodium). It was nautilus by name until 2026-12-22,
        // when that was no longer installed and picking a folder did nothing at all.
        // xdg-open is the fallback for a machine without filefinder.
        //
        // Detached, both kinds. Run directly, the app WAS openProc: it stayed
        // `running` for as long as the window was open, so the next pick was a no-op,
        // and reloading the shell closed the window.
        openProc.command = ["sh", "-c",
            'if [ "$2" = dir ] && command -v filefinder >/dev/null; then set -- filefinder --gui "$1"; '
            + 'else set -- xdg-open "$1"; fi; setsid "$@" </dev/null >/dev/null 2>&1 &',
            "sh", path, isDir ? "dir" : "file"]
        openProc.running = true
    }
    property var openProc: Process { id: openProc; running: false }
}
