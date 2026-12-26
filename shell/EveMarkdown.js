.pragma library

// EveMarkdown.js — Claude's Markdown, as Qt rich text in this shell's colours.
//
// Why not TextEdit.MarkdownText: it draws links and autolinked emails in
// Qt's default #0000ff whatever the palette says (measured offscreen
// 2026-10-20: palette.link had no effect), and it has no idea what a code
// block should look like. Ahaan's screenshot of an email in that blue: "looks
// really bad". An inline style on the <a> itself IS honoured, so the prose is
// converted here, with every colour handed in from Theme.
//
// Code blocks are not converted to HTML inside the prose: `blocks()` splits
// them out, and JarvisCard draws each as its own rounded panel ("make it look
// nice like it looks in an ide. Yet it should seamlessly blend in"), with
// `highlight()` colouring the tokens.
//
// A subset, on purpose — what a chat reply uses: headings, paragraphs, lists
// (nested by indent), quotes, rules, tables, fenced code; inline code, bold,
// italic, strike, links, bare URLs and emails. A fence still open at the end
// is code: that is what a reply looks like while it streams.

function esc(s) {
    return String(s).replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;").replace(/"/g, "&quot;")
}

// [{ type: "text", md }, { type: "code", lang, code, open }, { type: "image", alt, url }]
//
// A line that is nothing but images — ![alt](url), one or several — becomes
// image blocks, drawn by JarvisCard as real pictures (Ahaan, 2026-10-20:
// "allow eve to show me images there"). An image in the middle of a sentence
// stays a link; there is no room to draw it in a line of text.
//
// TARGET is what the brackets point at. A file on this machine may have spaces
// and "(1)" in its name (until 2026-12-24 such a picture stayed on the card as
// its own Markdown); a web address ends at the first space or bracket, which
// is also where privacy.py's clean() stops checking it. chat.py has the same
// pattern, and hands back `files` keyed by exactly what this matches.
const TARGET = '\\(\\s*(?:<((?:~\\/|\\/|file:\\/\\/)[^>\\n]*)>|((?:~\\/|\\/|file:\\/\\/)(?:[^()\\n]|\\([^()\\n]*\\))+?)|<?([^)\\s>]+)>?)(?:\\s+"[^"\\n]*")?\\s*\\)'
const IMAGE = new RegExp("!\\[([^\\]]*)\\]" + TARGET, "g")
const IMAGE_LINE = new RegExp("^\\s*(?:!\\[[^\\]]*\\]" + TARGET + "\\s*)+$")
const LINK = new RegExp("\\[([^\\]]+)\\]" + TARGET, "g")

function isLocal(u) { return !/^[a-z][a-z0-9+.-]*:/i.test(u) || /^file:/i.test(u) }
// A path as an Image source. "file://" + path alone broke on a # or a % in it.
function fileUrl(p) { return "file://" + encodeURI(p).replace(/#/g, "%23").replace(/\?/g, "%3F") }

// The card's shapes (2026-12-19, the redesign Ahaan picked off a mockup:
// "Id like all of it"). On top of fences and images, a reply is cut into:
//   { type: "lead", md, variant: "lead" | "figure" | "verdict", verdict }
//        the first paragraph, when it is short: the answer, set larger, so a
//        glance is enough. All bold and short = a figure (a formula, a
//        number); starting "Yes," / "No." / "Mostly, yes" = a verdict.
//   { type: "step", n, md }   one item of a numbered list, drawn with a badge
//   { type: "callout", tone, label, md }
//        a quote opening with Note / Tip / Warning ([!NOTE] too), or with a
//        bold condition ("> **If it says True:** ...") = an outcome panel;
//        md is the quote's own text and is cut into blocks again, so code
//        inside one is a real code panel. A plain quote stays prose.
//   { type: "table", head: [cells], rows: [[cells]] }
//        drawn by JarvisCard as real cells: Qt's rich text paints a cell's
//        background behind its text only, never its padding (measured
//        offscreen, four markups), so a striped HTML table came out as bars
//        with gaps between the columns.
//   { type: "sources", links: [{ url, label }] }
//        a closing "Sources: [a](u), [b](u)" line, drawn as chips.
// A code block straight after a step carries inStep, and sits under the
// step's text instead of at the margin. `nested` (a callout's inside) gets
// steps and callouts but no lead and no sources.
function blocks(md, nested) {
    const out = []
    const raw = rawBlocks(md)
    for (let i = 0; i < raw.length; i++) {
        if (raw[i].type !== "text") { out.push(raw[i]); continue }
        for (const b of shapes(raw[i].md)) out.push(b)
    }
    // A code block under a step: only blank lines between the two.
    for (let i = 1; i < out.length; i++)
        if (out[i].type === "code" && (out[i - 1].type === "step" || (out[i - 1].type === "code" && out[i - 1].inStep)))
            out[i].inStep = true
    if (nested) return out
    // The lead: the first paragraph of the first block, if that is prose.
    if (out.length && out[0].type === "text") {
        const lines = out[0].md.replace(/^\s*\n/, "").split("\n")
        let k = 0
        while (k < lines.length && lines[k].trim() !== "") k++
        const first = lines.slice(0, k).join(" ").trim()
        const rest = lines.slice(k).join("\n")
        const plain = first !== "" && !/^(#{1,6}\s|[-*+]\s|\d+[.)]\s|>|\||!\[)/.test(first)
        const lead = plain ? leadOf(first) : null
        if (lead) {
            out.splice(0, 1, lead)
            if (rest.trim() !== "") out.splice(1, 0, { type: "text", md: rest })
        }
    }
    // Sources: the last paragraph of the last block, if it is only links.
    const last = out[out.length - 1]
    if (last && last.type === "text") {
        const paras = last.md.replace(/\s+$/, "").split(/\n\s*\n/)
        const src = sourcesOf(paras[paras.length - 1])
        if (src) {
            paras.pop()
            if (paras.join("").trim() === "") out.pop()
            else last.md = paras.join("\n\n")
            out.push(src)
        }
    }
    return out
}

// Short enough to be the answer rather than the start of an essay: past this
// a 17 px paragraph is a wall. Measured against Ahaan's replies: their first
// paragraphs ran 40-230 characters.
const LEAD_MAX = 260
// Punctuation after the word is required: "No problem!" is not a verdict.
const VERDICT = /^(?:\*\*)?((?:mostly|probably|partly|basically),?\s+(?:yes|no)|not (?:quite|really|exactly)|yes and no|yes|no|probably not|partly)(?:\*\*)?([,.:;!]|\s[\u2014\u2013-])(?:\*\*)?\s*/i
// VERDICT and CALLOUT_WORD take the opening ** along with the word. When the
// bold ran on past it ("**Yes, settle it.** It moves"), the closing pair was
// left on the card as two stars (Ahaan's screenshot, 2026-12-25; 5 of the 53
// replies in the logs). The rest gets its opening pair back. Not while the
// closing one is still to stream in: that would show the stars at the front.
function reopen(taken, rest) {
    return /^\*\*/.test(taken) && taken.indexOf("**", 2) < 0 && rest.indexOf("**") >= 0 ? "**" + rest : rest
}
function leadOf(p) {
    if (p.length > LEAD_MAX) return null
    // All bold: "**a³ − b³ = (a − b)(a² + ab + b²)**"
    const fig = /^\*\*([^*]+)\*\*\.?$/.exec(p)
    if (fig && fig[1].length <= 90) return { type: "lead", variant: "figure", md: fig[1] }
    const v = VERDICT.exec(p)
    if (v && p.length > v[0].length) {
        // The word keeps its own punctuation ("No," / "Mostly, yes,"): without
        // it "No C is usually faster" read as one odd phrase (Ahaan, 2026-12-20).
        const punct = v[2].trim()
        const word = v[1].charAt(0).toUpperCase() + v[1].slice(1) + (/^[\u2014\u2013-]$/.test(punct) ? " " + punct : punct)
        return { type: "lead", variant: "verdict", verdict: word, md: reopen(v[0], p.slice(v[0].length)) }
    }
    return { type: "lead", variant: "lead", md: p }
}

const LINK_MD = /\[([^\]]+)\]\(\s*<?(https?:\/\/[^)\s>]+)>?(?:\s+"[^"]*")?\s*\)/g
function sourcesOf(p) {
    const m = /^\s*(?:\*\*|_)?sources?(?:\*\*|_)?\s*:\s*(?:\*\*)?([\s\S]*)$/i.exec(p || "")
    if (!m) return null
    const links = []
    let body = m[1].replace(LINK_MD, (_, label, url) => { links.push({ url: url, label: label }); return " " })
    body = body.replace(/<?(https?:\/\/[^\s<>()]+[^\s<>().,;:!?'"])>?/g, u => {
        links.push({ url: u.replace(/^<|>$/g, ""), label: "" }); return " " })
    // Nothing but separators may be left, or this was a sentence about sources.
    if (!links.length || body.replace(/[\s,;·•|*_-]|\band\b/g, "") !== "") return null
    return { type: "sources", links: links }
}

// One text block into prose, steps and callouts.
const ITEM = /^ {0,3}(\d+)[.)]\s+(.*)$/
const CALLOUT = /^\[!(note|tip|info|important|warning|caution)\]\s*(.*)$/i
const CALLOUT_WORD = /^(?:\*\*)?(note|tip|info|important|warning|caution|heads up)(?:\*\*)?\s*[:.](?:\*\*)?\s*(.*)$/i
const CASE = /^\*\*((?:if|when|otherwise|else|on|for)\b[^*]*?)[:.]?\*\*[:.]?\s*(.*)$/i
function shapes(md) {
    const out = []
    const lines = String(md).split("\n")
    let text = []
    const flush = () => { if (text.join("").trim() !== "") out.push({ type: "text", md: text.join("\n") }); text = [] }
    for (let i = 0; i < lines.length; i++) {
        const ln = lines[i]
        if (/^\s*\|.*\|\s*$/.test(ln) && /^\s*\|?[\s:|-]+\|?\s*$/.test(lines[i + 1] || "") && /-/.test(lines[i + 1] || "")) {
            flush()
            const cells = r => r.trim().replace(/^\||\|$/g, "").split("|").map(x => x.trim())
            const head = cells(ln), rows = []
            let j = i + 2
            while (j < lines.length && /^\s*\|.*\|\s*$/.test(lines[j])) {
                const r = cells(lines[j++])
                while (r.length < head.length) r.push("")
                rows.push(r.slice(0, head.length))
            }
            out.push({ type: "table", head: head, rows: rows })
            i = j - 1
            continue
        }
        if (/^\s*>/.test(ln)) {
            const q = []
            let j = i
            while (j < lines.length && /^\s*>/.test(lines[j])) q.push(lines[j++].replace(/^\s*>\s?/, ""))
            const head = q[0] || ""
            let m, tone = "", label = "", first = head
            if ((m = CALLOUT.exec(head))) { tone = m[1].toLowerCase(); first = m[2] }
            else if ((m = CALLOUT_WORD.exec(head))) {
                tone = m[1].toLowerCase()
                first = m[2].charAt(0).toUpperCase() + m[2].slice(1)
                first = reopen(head.slice(0, head.length - m[2].length), first)
            }
            else if ((m = CASE.exec(head))) { tone = "case"; label = m[1].trim(); first = m[2] }
            if (!tone) { for (const x of lines.slice(i, j)) text.push(x); i = j - 1; continue }
            if (tone === "heads up" || tone === "caution" || tone === "important") tone = "warning"
            if (tone === "info") tone = "note"
            flush()
            // "> **If it says True:** add it" reads "Add it" once the
            // condition is the tag above it.
            q[0] = first.charAt(0).toUpperCase() + first.slice(1)
            out.push({ type: "callout", tone: tone, label: label, md: q.join("\n").replace(/^\s*\n/, "") })
            i = j - 1
            continue
        }
        const it = ITEM.exec(ln)
        if (it) {
            flush()
            const body = [it[2]]
            let j = i + 1
            for (; j < lines.length; j++) {
                const l = lines[j]
                if (l.trim() === "") {
                    // A blank line ends the item unless the next line is indented.
                    let k = j + 1
                    while (k < lines.length && lines[k].trim() === "") k++
                    if (k < lines.length && /^( {2,}|\t)\S/.test(lines[k])) { body.push(""); continue }
                    break
                }
                if (ITEM.exec(l) || /^\s*(#{1,6}\s|>|\|)/.test(l)) break
                body.push(l)
            }
            // The item's own lines, out-dented by the least indent among them.
            const ind = body.slice(1).filter(l => l.trim() !== "").map(l => l.length - l.replace(/^\s+/, "").length)
            const cut = ind.length ? Math.min.apply(null, ind) : 0
            out.push({ type: "step", n: it[1], md: [body[0]].concat(body.slice(1).map(l => l.slice(Math.min(cut, l.length)))).join("\n") })
            i = j - 1
            continue
        }
        text.push(ln)
    }
    flush()
    return out
}

function rawBlocks(md) {
    const out = []
    const lines = String(md || "").replace(/\r/g, "").split("\n")
    let text = [], code = null
    for (const ln of lines) {
        if (code) {
            if (/^\s*(```|~~~)\s*$/.test(ln) && ln.trim().slice(0, 3) === code.fence) {
                out.push({ type: "code", lang: code.lang, code: code.lines.join("\n"), open: false })
                code = null
            } else code.lines.push(ln.slice(Math.min(code.indent, ln.length - ln.replace(/^\s+/, "").length)))
            continue
        }
        const m = /^(\s*)(```|~~~)\s*([\w+#.-]*)/.exec(ln)
        if (m) {
            if (text.length) { out.push({ type: "text", md: text.join("\n") }); text = [] }
            code = { fence: m[2], lang: m[3].toLowerCase(), lines: [], indent: m[1].length }
            continue
        }
        if (IMAGE_LINE.test(ln)) {
            if (text.length) { out.push({ type: "text", md: text.join("\n") }); text = [] }
            let im
            IMAGE.lastIndex = 0
            while ((im = IMAGE.exec(ln)) !== null) out.push({ type: "image", alt: im[1], url: im[2] || im[3] || im[4] })
            continue
        }
        text.push(ln)
    }
    if (code) out.push({ type: "code", lang: code.lang, code: code.lines.join("\n"), open: true })
    if (text.length && text.join("").trim() !== "") out.push({ type: "text", md: text.join("\n") })
    return out.filter(b => b.type !== "text" || b.md.trim() !== "")
}

// ── inline ───────────────────────────────────────────────────────────────
function inline(s, c) {
    const keep = []
    const hold = h => "\u0000" + (keep.push(h) - 1) + "\u0000"
    // Sealed (the conversation has read something local, chat.py): a web or
    // mail link is shown as text, not as something to click. Its URL was
    // written by a model holding private text, and opening it would send
    // whatever it spells out (2026-11-03). File links stay: they open here.
    const link = (href, label) => c.sealed && !/^(file:|reveal:)/.test(href)
        ? hold('<span style="color:' + c.dim + '">' + label + (label.indexOf(esc(href)) < 0 ? " (" + esc(href) + ")" : "") + "</span>")
        : hold('<a href="' + esc(href) + '" style="color:' + c.link + '; text-decoration:none">' + label + "</a>")

    // Files chat.py found to exist, keyed by how the reply wrote them: the
    // name opens it in its default app, and the folder glyph after it shows
    // it in the file browser — offered every time (Ahaan, 2026-10-20).
    const files = c.files || {}
    const fileLink = (tok, label) => {
        const f = files[tok]
        return hold('<a href="file://' + esc(encodeURI(f.path)) + '" style="color:' + c.link +
                    '; text-decoration:none">' + label + '</a>&nbsp;<a href="reveal:' + esc(encodeURIComponent(f.path)) +
                    '" style="color:' + c.dim + '; text-decoration:none">' + "󰝰" + "</a>&#8201;")
        // ^ a thin space after the glyph: a ":" straight after it touched it
    }

    // Code first, so nothing inside it is read as Markdown.
    s = s.replace(/`([^`]+)`/g, (_, t) => {
        // A code span that names a real file takes the link colour, so it
        // reads as something to click and not just as code.
        const span = '<span style="font-family:monospace; font-size:' + Math.max(10, c.size - 2) + 'px; background-color:' + c.codeBg +
                     '; color:' + (files[t] ? c.link : c.codeFg) + '">&nbsp;' + esc(t) + "&nbsp;</span>"
        return files[t] ? fileLink(t, span) : hold(span)
    })
    // One to a file here opens it like any other file name. One to a file that
    // is not there is no link: a click on it did nothing (2026-12-24).
    const to = (u, label) => files[u] ? fileLink(u, label)
        : isLocal(u) ? hold('<span style="color:' + c.dim + '">' + label + " (" + esc(u) + ")</span>") : link(u, label)
    s = s.replace(IMAGE, (_, t, a, b, d) => to(a || b || d, "󰋩&nbsp;" + esc(t || "image")))
    s = s.replace(LINK, (_, t, a, b, d) => to(a || b || d, esc(t)))
    // Longest first, so ~/a/b.txt is not taken as ~/a plus the rest.
    for (const tok of Object.keys(files).sort((a, b) => b.length - a.length)) {
        const q = tok.replace(/[.*+?^${}()|[\]\\]/g, "\\$&")
        s = s.replace(new RegExp("(^|[^\\w/~.@+-])" + q + "(?![\\w/@+-])", "g"), (_, pre) => pre + fileLink(tok, esc(tok)))
    }
    s = s.replace(/<(https?:\/\/[^>\s]+)>/g, (_, u) => link(u, esc(u)))
    s = s.replace(/\bhttps?:\/\/[^\s<>()]+[^\s<>().,;:!?'"]/g, u => link(u, esc(u)))
    s = s.replace(/[\w.+-]+@[\w-]+(\.[\w-]+)+/g, e => link("mailto:" + e, esc(e)))
    s = esc(s)
    s = s.replace(/\*\*(?=\S)(.+?)\*\*/g, '<span style="font-weight:600; color:' + c.strong + '">$1</span>')
    s = s.replace(/(^|[^\w])__(?=\S)(.+?)__(?!\w)/g, '$1<span style="font-weight:600; color:' + c.strong + '">$2</span>')
    s = s.replace(/(^|[^*\w])\*(?=\S)([^*]+?)\*(?!\w)/g, "$1<i>$2</i>")
    s = s.replace(/(^|[^\w])_(?=\S)([^_]+?)_(?!\w)/g, "$1<i>$2</i>")
    s = s.replace(/~~(?=\S)(.+?)~~/g, "<s>$1</s>")
    // Until none are left: a link's label can hold a code span — [the `re`
    // module](…) — whose placeholder is inside the link's own held HTML.
    while (/\u0000\d+\u0000/.test(s)) s = s.replace(/\u0000(\d+)\u0000/g, (_, i) => keep[+i])
    return s
}

// ── blocks of prose ──────────────────────────────────────────────────────
function html(md, c) {
    const lines = String(md).split("\n")
    const out = []
    let para = []
    let lists = []          // open lists: { tag, indent }
    // 130 %: the mockup's 155 was "too much" once live (Ahaan, 2026-12-20:
    // "If its 1.5 make it 1.3"). Qt's rich text takes a percentage here
    // (QTextBlockFormat::ProportionalHeight); TextEdit has no lineHeight of
    // its own. 12 px between paragraphs, from 9.
    const p = (body, style) => '<p style="margin-top:0; margin-bottom:12px; line-height:130%;' + (style || "") + '">' + body + "</p>"
    const flush = () => { if (para.length) { out.push(p(inline(para.join(" "), c))); para = [] } }
    const closeLists = (to) => { while (lists.length > to) out.push("</" + lists.pop().tag + ">") }

    for (let i = 0; i < lines.length; i++) {
        const ln = lines[i]
        if (ln.trim() === "") { flush(); if (!/^\s*([-*+]|\d+[.)])\s/.test(lines[i + 1] || "")) closeLists(0); continue }

        let m = /^(#{1,6})\s+(.*?)\s*#*\s*$/.exec(ln)
        if (m) {
            flush(); closeLists(0)
            const size = [0, 1.4, 1.25, 1.1, 1, 1, 1][m[1].length]
            out.push(p(inline(m[2], c), " margin-top:6px; font-weight:600; font-size:" + Math.round(c.size * size) +
                       "px; color:" + c.strong))
            continue
        }
        if (/^\s*([-*_])(\s*\1){2,}\s*$/.test(ln)) {
            flush(); closeLists(0)
            out.push('<table width="100%" cellspacing="0" cellpadding="0" style="margin-top:4px; margin-bottom:12px">' +
                     '<tr><td style="background-color:' + c.rule + '; font-size:1px">&nbsp;</td></tr></table>')
            continue
        }
        m = /^(\s*)([-*+]|\d+[.)])\s+(.*)$/.exec(ln)
        if (m) {
            flush()
            const indent = m[1].length, tag = /\d/.test(m[2]) ? "ol" : "ul"
            while (lists.length && indent < lists[lists.length - 1].indent) out.push("</" + lists.pop().tag + ">")
            // A numbered list straight after a bulleted one is a new list.
            if (lists.length && indent === lists[lists.length - 1].indent && tag !== lists[lists.length - 1].tag)
                out.push("</" + lists.pop().tag + ">")
            if (!lists.length || indent > lists[lists.length - 1].indent) {
                // Qt nests by -qt-list-indent, not by where the tag sits.
                out.push("<" + tag + ' style="margin-top:0; margin-bottom:6px; -qt-list-indent:' + (lists.length + 1) + '">')
                lists.push({ tag: tag, indent: indent })
            }
            out.push('<li style="margin-bottom:4px; line-height:130%">' + inline(m[3], c) + "</li>")
            continue
        }
        if (/^\s*>/.test(ln)) {
            flush(); closeLists(0)
            const q = []
            while (i < lines.length && /^\s*>/.test(lines[i])) q.push(lines[i++].replace(/^\s*>\s?/, ""))
            i--
            out.push('<table cellspacing="0" cellpadding="0" style="margin-bottom:9px"><tr>' +
                     '<td width="3" style="background-color:' + c.rule + '"></td><td width="10"></td>' +
                     '<td style="color:' + c.dim + '">' + inline(q.join(" "), c) + "</td></tr></table>")
            continue
        }
        if (/^\s*\|.*\|\s*$/.test(ln) && /^\s*\|?[\s:|-]+\|?\s*$/.test(lines[i + 1] || "") && /-/.test(lines[i + 1] || "")) {
            flush(); closeLists(0)
            const cells = r => r.trim().replace(/^\||\|$/g, "").split("|").map(x => x.trim())
            const head = cells(ln)
            i += 2
            let t = '<table width="100%" cellspacing="0" cellpadding="7" style="margin-bottom:12px; border-collapse:collapse">'
            // Qt draws no cell borders from CSS; the header gets a shade
            // instead, and every other row a fainter one (the mockup's
            // stripes), so a row can be followed across.
            t += "<tr>" + head.map(h => '<td bgcolor="' + c.codeBg + '" style="font-weight:600; color:' + c.strong + '">' +
                                        inline(h, c) + "</td>").join("") + "</tr>"
            let row = 0
            while (i < lines.length && /^\s*\|.*\|\s*$/.test(lines[i])) {
                const bg = row++ % 2 ? ' bgcolor="' + (c.zebra || c.codeBg) + '"' : ""
                t += "<tr>" + cells(lines[i++]).map(x => "<td" + bg + ">" + inline(x, c) + "</td>").join("") + "</tr>"
            }
            i--
            out.push(t + "</table>")
            continue
        }
        if (lists.length && /^\s+\S/.test(ln) && !para.length) {
            // A wrapped list item's next line: part of the item above.
            const last = out.length - 1
            out[last] = out[last].replace(/<\/li>$/, " " + inline(ln.trim(), c) + "</li>")
            continue
        }
        closeLists(0)
        para.push(ln.trim())
    }
    flush(); closeLists(0)
    // The last block's bottom margin would pad the card for nothing.
    return out.join("").replace(/margin-bottom:12px;([^>]*>)(?![\s\S]*margin-bottom:12px)/, "margin-bottom:0;$1")
}

// ── code ─────────────────────────────────────────────────────────────────
const KEYWORDS = new Set(("if else elif fi then do done while for in case esac function return break continue " +
    "def class import from as with try except finally raise yield lambda pass global nonlocal assert del not and or is " +
    "None True False null undefined true false let const var new this super extends implements interface type enum " +
    "public private protected static final abstract async await switch default throw throws catch typeof instanceof " +
    "void struct union impl fn mut pub use mod match loop where trait crate self Self package func go defer select " +
    "chan map range local end require export readonly property signal pragma echo unset declare source").split(" "))
// PowerShell is here too: it comments with #, and as C-like its URLs'
// "//" turned the rest of the line into a comment (seen 2026-12-19:
// `irm https://claude.ai/install.ps1 | iex` greyed out after "https:").
const HASH_COMMENT = new Set(["", "sh", "bash", "zsh", "shell", "console", "py", "python", "rb", "ruby", "yaml",
                              "powershell", "ps1", "pwsh", "ps",
                              "yml", "toml", "conf", "ini", "make", "makefile", "dockerfile", "r", "perl", "nix",
                              "fish", "text", "txt", "cmake"])
const DASH_COMMENT = new Set(["lua", "sql", "haskell", "hs"])

function highlight(code, lang, c) {
    lang = String(lang || "").toLowerCase()
    const span = (col, t, extra) => '<span style="color:' + col + (extra || "") + '">' + esc(t) + "</span>"
    const parts = []
    // PowerShell's $variables take the variable colour, as a shell's do.
    const shell = ["", "sh", "bash", "zsh", "shell", "console", "fish", "powershell", "ps1", "pwsh", "ps"].indexOf(lang) >= 0
    const hash = HASH_COMMENT.has(lang), dash = DASH_COMMENT.has(lang)
    const cLike = !hash && !dash
    const re = new RegExp([
        cLike ? "(\\/\\*[\\s\\S]*?(?:\\*\\/|$)|\\/\\/[^\\n]*)" : hash ? "(#(?!!)[^\\n]*)" : "(--[^\\n]*)",   // 1 comment
        '("""[\\s\\S]*?(?:"""|$)|\'\'\'[\\s\\S]*?(?:\'\'\'|$)|"(?:\\\\.|[^"\\\\\\n])*"?|\'(?:\\\\.|[^\'\\\\\\n])*\'?|`(?:\\\\.|[^`\\\\])*`?)', // 2 string
        "(\\$\\{[^}\\n]*\\}?|\\$[A-Za-z_][\\w]*|\\$[0-9@#?*!$-])",                                         // 3 variable
        "(\\b(?:0x[\\da-fA-F]+|\\d[\\d_]*(?:\\.\\d+)?(?:[eE][+-]?\\d+)?)\\b)",                             // 4 number
        "([A-Za-z_][\\w]*)(?=\\s*\\()",                                                                       // 5 call
        "([A-Za-z_][\\w-]*)",                                                                                 // 6 word
    ].join("|"), "g")
    let last = 0, m
    while ((m = re.exec(code)) !== null) {
        if (m.index > last) parts.push(span(c.punct, code.slice(last, m.index)))
        const t = m[0]
        if (m[1] !== undefined) parts.push(span(c.comment, t, "; font-style:italic"))
        else if (m[2] !== undefined) parts.push(span(c.string, t))
        else if (m[3] !== undefined) parts.push(span(shell || lang === "php" || lang === "perl" ? c.variable : c.punct, t))
        else if (m[4] !== undefined) parts.push(span(c.number, t))
        else if (m[5] !== undefined) parts.push(span(KEYWORDS.has(m[5]) ? c.keyword : c.func, t))
        else if (KEYWORDS.has(t)) parts.push(span(c.keyword, t))
        else if (/^[A-Z][a-z]/.test(t) && !shell) parts.push(span(c.type, t))
        else parts.push(span(c.plain, t))
        last = re.lastIndex
        if (t.length === 0) re.lastIndex++
    }
    if (last < code.length) parts.push(span(c.punct, code.slice(last)))
    return '<pre style="white-space:pre-wrap; margin:0">' + parts.join("") + "</pre>"
}
