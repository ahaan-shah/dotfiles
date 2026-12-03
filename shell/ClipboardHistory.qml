pragma Singleton

import QtQuick
import Quickshell.Io

// cliphist isn't installed on this system, so this is a small homegrown
// clipboard history: a persistent `wl-paste --watch` listener writes each new
// clipboard entry — text OR image — to its own file under
// ~/.cache/finder/clipboard/, deduped against the most recent entry by
// content hash and capped at 200 files. Reading the history lists that
// directory newest-first; text entries are cat'd inline (marker-delimited),
// image entries are listed by filename only and previewed straight off disk
// by the UI — their bytes never get read into a JS string, which would
// corrupt them (command substitution / QString can't hold NUL bytes safely).
QtObject {
    id: root

    readonly property string dir: Sys.cacheDir + "/finder/clipboard"

    // [{kind, text, preview, file, path}], newest first. kind is what the
    // row's icon says: "image" (preview is its name, see _onCopy), "link"
    // (one URL and nothing else), "file" (a file manager's copy: file://
    // lines only) or "text". link and file are still text on disk and copy
    // back as text — the kind only decides how the row reads.
    property var entries: []

    // ── Persistent watcher — started once, runs for the life of the shell ──
    // Reads each clipboard change into a temp file first (binary-safe — no
    // shell variable ever holds the raw bytes), sniffs its mime type, dedupes
    // against the previous entry by sha256 (works uniformly for text and
    // binary), then moves it into place with an extension that encodes kind
    // (.txt for text, the sniffed image extension otherwise).
    //
    // `wl-paste --watch` can fire the callback multiple times in quick
    // succession for a single copy (confirmed live: one `wl-copy < img.png`
    // produced 4 near-simultaneous invocations) — without serializing them,
    // every invocation reads "last entry" before any of the others have
    // written theirs, so the sha256 dedup check races and all 4 copies land
    // as separate history entries. `flock` on a lockfile in $dir forces the
    // check-then-write to run as one atomic section per invocation.
    // The callback script travels as its own argv element ("$1" below)
    // instead of being spliced into the outer `bash -c` string: it used to be
    // nested inside single quotes there, which ruled out every single quote
    // in it — and the name sniffing below needs them.
    //
    // Images get a NAME, recorded at copy time because it only exists then:
    // the image bytes carry none, but the same copy usually offers a sibling
    // type that does. A file manager's copy offers text/uri-list (the file's
    // path); a browser's "Copy image" offers text/html with an <img src=…>
    // (the image's URL). Either one's last path segment is the name, the
    // query string and fragment cut off, a data: URI rejected because it has
    // no name to give. A grim/screenshot copy offers image/png and nothing
    // else, so it falls back to the format and pixel size `file` reports
    // ("PNG image · 1920×1080"), which still tells two screenshots apart.
    // The name goes to .meta/<entry file>: a dot-dir, so the `ls -t` below
    // and in the reader never lists it as an entry, and pruning removes an
    // entry's name with the entry.
    readonly property string _onCopy:
        "dir=" + root.dir + "; meta=\"$dir/.meta\"\n" +
        "tmpf=$(mktemp); cat > \"$tmpf\"\n" +
        "[ -s \"$tmpf\" ] || { rm -f \"$tmpf\"; exit 0; }\n" +
        "( flock -x 200\n" +
        "mime=$(file --mime-type -b \"$tmpf\")\n" +
        "case \"$mime\" in image/*) ext=\"${mime#image/}\";; *) ext=txt;; esac\n" +
        "newsum=$(sha256sum \"$tmpf\" | cut -d' ' -f1)\n" +
        "last=$(ls -t \"$dir\" 2>/dev/null | grep -v '\\.lock$' | head -1)\n" +
        "if [ -n \"$last\" ] && [ \"$(sha256sum \"$dir/$last\" 2>/dev/null | cut -d' ' -f1)\" = \"$newsum\" ]; then rm -f \"$tmpf\"; exit 0; fi\n" +
        "f=\"$(date +%s%N).$ext\"\n" +
        "mv \"$tmpf\" \"$dir/$f\"\n" +
        "if [ \"$ext\" != txt ]; then\n" +
        "  types=$(wl-paste --list-types 2>/dev/null); name=''\n" +
        "  case \"$types\" in *text/uri-list*) name=$(wl-paste -n -t text/uri-list 2>/dev/null | grep -v '^#' | head -1 | tr -d '\\r');; esac\n" +
        "  if [ -z \"$name\" ]; then case \"$types\" in *text/html*) name=$(wl-paste -t text/html 2>/dev/null | grep -o '<img[^>]*src=\"[^\"]*\"' | head -1 | sed 's/.*src=\"//; s/\"$//');; esac; fi\n" +
        "  case \"$name\" in data:*) name='';; esac\n" +
        "  name=${name%%[?#]*}; name=${name%/}; name=${name##*/}\n" +
        "  if [ -z \"$name\" ]; then\n" +
        "    dims=$(file -b \"$dir/$f\" | grep -o '[0-9]\\+ x [0-9]\\+' | head -1 | tr -d ' ')\n" +
        "    name=\"${ext^^} image${dims:+ · ${dims/x/×}}\"\n" +
        "  fi\n" +
        "  mkdir -p \"$meta\"; printf '%s\\n' \"$name\" > \"$meta/$f\"\n" +
        "fi\n" +
        "ls -t \"$dir\" | grep -v '\\.lock$' | tail -n +201 | while read -r old; do rm -f \"$dir/$old\" \"$meta/$old\"; done\n" +
        ") 200>\"$dir/.lock\"\n"

    property var _watchProc: Process {
        id: watchProc
        running: false
        command: ["bash", "-c",
            "mkdir -p " + Sys.quote(root.dir) + "; exec wl-paste --watch bash -c \"$1\"",
            "_", root._onCopy]
    }

    function startWatching() {
        if (!watchProc.running) watchProc.running = true
    }

    // ── Reading history ─────────────────────────────────────────────
    property var _readProc: Process {
        id: readProc
        running: false
        command: ["bash", "-c",
            "dir=" + root.dir + "; mkdir -p \"$dir\"; " +
            "for f in $(ls -t \"$dir\" 2>/dev/null | grep -v '\\.lock$'); do " +
            "echo '---CLIP_ENTRY_START---'; echo \"FILE=$f\"; " +
            "case \"$f\" in *.txt) cat \"$dir/$f\";; " +
            "*) [ -f \"$dir/.meta/$f\" ] && head -1 \"$dir/.meta/$f\";; esac; done"]
        stdout: StdioCollector {
            id: readOut
            onStreamFinished: root._parse(readOut.text)
        }
    }

    function refresh() {
        readProc.running = true
    }

    function _parse(raw) {
        const blocks = raw.split("---CLIP_ENTRY_START---")
        const list = []
        blocks.forEach(rawBlock => {
            // Each block after the split starts with the newline left over
            // from the marker's own `echo`, which would otherwise shift the
            // "FILE=..." line detection below by one line — strip it first.
            const b = rawBlock.replace(/^\n/, "")
            if (!b.trim()) return
            const nl = b.indexOf("\n")
            const fileLine = (nl < 0 ? b : b.slice(0, nl)).trim()
            const file = fileLine.startsWith("FILE=") ? fileLine.slice(5) : ""
            if (!file) return
            const path = root.dir + "/" + file

            const body = (nl < 0 ? "" : b.slice(nl + 1)).replace(/\n$/, "")

            if (!file.endsWith(".txt")) {
                // Entries from before names were recorded have no .meta
                // line and say "Image", as every image row used to.
                const name = root._decode(body.trim()) || "Image"
                list.push({ kind: "image", text: "", preview: name, file, path })
                return
            }

            const text = body
            const t = text.trim()
            if (!t) return
            let kind = "text", preview
            const lines = t.split(/\r?\n/).map(l => l.trim()).filter(l => l)
            if (/^(https?:\/\/|www\.)\S+$/i.test(t)) {
                // Read the way a link is read aloud: no scheme, no www.,
                // no trailing slash — "en.wikipedia.org/wiki/Butterfly".
                kind = "link"
                preview = root._decode(t.replace(/^https?:\/\//i, "").replace(/^www\./i, "").replace(/\/$/, ""))
            } else if (lines.every(l => l.startsWith("file://"))) {
                kind = "file"
                preview = lines.map(l => root._decode(l.replace(/\/$/, "").split("/").pop())).join(", ")
            } else {
                // The first line with anything on it, without its indent: a
                // copy that began on a blank line or mid-indent used to show
                // as a row of leading spaces, or nothing.
                preview = lines[0]
            }
            if (preview.length > 120) preview = preview.slice(0, 120) + "…"
            list.push({ kind, text, preview, file, path })
        })
        root.entries = list
    }

    function search(query, limit) {
        const n = limit || 50
        if (!query) return root.entries.slice(0, n)
        const q = query.toLowerCase()
        // An image is found by its name or by the word "image"; the rest by
        // their full text, not just the line the row shows.
        return root.entries.filter(e =>
            e.kind === "image" ? (e.preview + " image").toLowerCase().includes(q)
                               : e.text.toLowerCase().includes(q)
        ).slice(0, n)
    }

    // %20 and friends out of a URL or path. A malformed escape throws, and
    // a name half-decoded is worse than the raw one, so that keeps the raw.
    function _decode(s) {
        try { return decodeURIComponent(s) } catch (e) { return s }
    }

    // entry.file is always a "<epoch-nanos>.<ext>" name we generated ourselves
    // (see the watcher command above), so it's safe to interpolate directly.
    function copyBack(entry) {
        if (entry.kind === "image") {
            const ext = entry.file.split(".").pop()
            copyProc.command = ["bash", "-c", "wl-copy -t image/" + ext + " < " + Sys.quote(entry.path)]
        } else {
            copyProc.command = ["bash", "-c", "wl-copy < " + Sys.quote(entry.path)]
        }
        copyProc.running = true
    }


    property var copyProc: Process { id: copyProc; running: false }

    // The watcher used to be kicked off from the $HOME probe's callback; with
    // $HOME known synchronously it just starts with the singleton.
    Component.onCompleted: root.startWatching()
}
