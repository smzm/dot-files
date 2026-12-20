.pragma library

// Obsidian-style "live preview" for the notes card.
//
// toHtml() turns Markdown *source* into Qt rich text in which every source
// character is still there: `**sad**` becomes the characters `**sad**`, where
// `sad` is bold and the two `**` pairs are either dimmed (the caret is on that
// token, so you can edit it) or collapsed to an invisible 1 px (the caret is
// elsewhere, so you only see the bold word). Because no character is added or
// removed, a position in the editor is the same position in the source, and
// the saved note is always the exact text that was typed.
//
//   src    the Markdown source of one block
//   caret  caret offset inside src, or -1 when the block is only displayed
//   pal    { text, muted, accent, bg, codeBg, markBg } as "#rrggbb" strings
//   opts   { links: true }        wrap [text](url) in a real link
//          { scale: 1.2 }          enlarge headings along with the body text
//          { dropTrailing: true } leave out the empty last line that follows
//                                 a final newline (display only)

// Sized for a 15 px body: each step down is about 2 px.
var HEADING_SIZES = [27, 24, 22, 20, 18, 16]

function esc(s) {
    return s.replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;")
}

function escAttr(s) {
    return esc(s).replace(/"/g, "&quot;")
}

// One run of text with a style. An empty style is just the escaped text.
function span(st, text, c) {
    if (text.length === 0)
        return ""
    var css = []
    var deco = []
    if (st.size)
        css.push("font-size:" + st.size + "px")
    if (st.b)
        css.push("font-weight:bold")
    if (st.i)
        css.push("font-style:italic")
    if (st.s)
        deco.push("line-through")
    if (st.link)
        deco.push("underline")
    if (deco.length)
        css.push("text-decoration:" + deco.join(" "))
    if (st.h)
        css.push("background-color:" + c.pal.markBg)
    if (st.code)
        css.push("background-color:" + c.pal.codeBg)
    if (st.link)
        css.push("color:" + c.pal.accent)
    else if (st.color)
        css.push("color:" + st.color)
    var body = css.length ? "<span style=\"" + css.join(";") + "\">" + esc(text) + "</span>" : esc(text)
    if (st.link && c.links && st.href)
        return "<a href=\"" + escAttr(st.href) + "\" style=\"text-decoration:none\">" + body + "</a>"
    return body
}

// Syntax characters. Shown dimmed while the caret touches their token,
// collapsed to nothing visible otherwise.
function marker(text, tokStart, tokEnd, st, c) {
    if (text.length === 0)
        return ""
    var shown = c.caret >= tokStart && c.caret <= tokEnd
    if (shown) {
        var css = ["color:" + c.pal.muted]
        if (st.size)
            css.push("font-size:" + st.size + "px")
        return "<span style=\"" + css.join(";") + "\">" + esc(text) + "</span>"
    }
    return "<span style=\"font-size:1px;color:" + c.pal.bg + "\">" + esc(text) + "</span>"
}

function copy(st, extra) {
    var o = {}
    for (var k in st)
        o[k] = st[k]
    for (var e in extra)
        o[e] = extra[e]
    return o
}

// Finds the closing delimiter `d` for an opener whose content starts at `from`.
function findClose(s, from, d) {
    var ch = d.charAt(0)
    var j = from
    while ((j = s.indexOf(d, j)) !== -1) {
        if (j > from) {
            var prev = s.charAt(j - 1)
            var next = s.charAt(j + d.length)
            var ok = !/\s/.test(prev) && prev !== ch && next !== ch
            if (ok && ch === "_" && next !== "" && /\w/.test(next))
                ok = false
            if (ok)
                return j
        }
        j++
    }
    return -1
}

// Inline formatting of one line (or a piece of it). `base` is the offset of
// s[0] inside the whole block, so tokens can be compared with the caret.
function inline(s, base, st, c) {
    var out = ""
    var buf = ""
    var i = 0

    function flush() {
        if (buf.length) {
            out += span(st, buf, c)
            buf = ""
        }
    }

    while (i < s.length) {
        var ch = s.charAt(i)

        // A backslash keeps the next punctuation character literal.
        if (ch === "\\" && i + 1 < s.length && /[\\`*_{}\[\]()#+\-.!~=>|]/.test(s.charAt(i + 1))) {
            buf += s.substr(i, 2)
            i += 2
            continue
        }

        // `code`
        if (ch === "`") {
            var n = 1
            while (s.charAt(i + n) === "`")
                n++
            var fence = s.substr(i, n)
            var close = -1
            var from = i + n
            while (true) {
                var k = s.indexOf(fence, from)
                if (k === -1)
                    break
                if (s.charAt(k + n) !== "`" && s.charAt(k - 1) !== "`") {
                    close = k
                    break
                }
                from = k + 1
            }
            if (close > i + n - 1 && close > i + n) {
                flush()
                var a = base + i
                var b = base + close + n
                out += marker(fence, a, b, st, c)
                out += span(copy(st, { code: true }), s.slice(i + n, close), c)
                out += marker(fence, a, b, st, c)
                i = close + n
                continue
            }
            buf += fence
            i += n
            continue
        }

        // [text](url)
        if (ch === "[") {
            var m = /^\[([^\]\n]*)\]\(([^)\s]*)\)/.exec(s.slice(i))
            if (m) {
                flush()
                var ls = base + i
                var le = ls + m[0].length
                out += marker("[", ls, le, st, c)
                out += inline(m[1], base + i + 1, copy(st, { link: true, href: m[2] }), c)
                out += marker("](" + m[2] + ")", ls, le, st, c)
                i += m[0].length
                continue
            }
        }

        // **bold**, *italic*, ***both***, __bold__, _italic_, ~~strike~~, ==mark==
        if (ch === "*" || ch === "_" || ch === "~" || ch === "=") {
            var run = 1
            while (s.charAt(i + run) === ch)
                run++
            var cands = ch === "*" ? [3, 2, 1] : ch === "_" ? [2, 1] : [2]
            var done = false
            // An underscore inside a word (snake_case) is not emphasis.
            var intraword = ch === "_" && i > 0 && /\w/.test(s.charAt(i - 1))
            for (var ci = 0; ci < cands.length && !done && !intraword; ci++) {
                var len = cands[ci]
                if (len > run)
                    continue
                var d = ch.repeat(len)
                var first = s.charAt(i + len)
                if (first === "" || /\s/.test(first) || first === ch)
                    continue
                var j = findClose(s, i + len, d)
                if (j === -1)
                    continue
                flush()
                var ts = base + i
                var te = base + j + len
                var extra = {}
                if (ch === "~") extra.s = true
                else if (ch === "=") extra.h = true
                else if (len === 3) { extra.b = true; extra.i = true }
                else if (len === 2) extra.b = true
                else extra.i = true
                out += marker(d, ts, te, st, c)
                out += inline(s.slice(i + len, j), base + i + len, copy(st, extra), c)
                out += marker(d, ts, te, st, c)
                i = j + len
                done = true
            }
            if (done)
                continue
            buf += s.substr(i, run)
            i += run
            continue
        }

        buf += ch
        i++
    }
    flush()
    return out
}

var PSTYLE = "margin-left:0px;margin-right:0px;white-space:pre-wrap"

// One source line. Qt gives every <p> a default 12 px margin, hence the
// explicit ones; an empty line is Qt's own idiom for an empty block.
function paragraph(inner, top, bottom) {
    var margins = "margin-top:" + (top || 0) + "px;margin-bottom:" + (bottom || 0) + "px;"
    if (inner.length === 0)
        return "<p style=\"" + margins + PSTYLE + ";-qt-paragraph-type:empty\"><br></p>"
    return "<p style=\"" + margins + PSTYLE + "\">" + inner + "</p>"
}

// One bullet list item. Every item is its own one-item list; the indent level
// follows how far the source line is indented.
function bullet(inner, level) {
    return "<ul style=\"margin-top:0px;margin-bottom:0px;margin-left:0px;margin-right:0px;-qt-list-indent:" + level + "\">"
        + "<li style=\"margin-top:0px;margin-bottom:0px;white-space:pre-wrap\">" + inner + "</li></ul>"
}

function toHtml(src, caret, pal, opts) {
    opts = opts || {}
    var c = { caret: caret, pal: pal, links: opts.links === true }
    var lines = String(src).split("\n")
    if (opts.dropTrailing && lines.length > 1 && lines[lines.length - 1] === "")
        lines.pop()

    var html = ""
    var off = 0
    var fenceCh = ""
    var fenceLen = 0

    for (var li = 0; li < lines.length; li++) {
        var line = lines[li]
        var start = off
        var end = off + line.length
        var onLine = caret >= start && caret <= end
        off = end + 1
        var m

        if (fenceCh !== "") {
            var closing = /^\s{0,3}(`{3,}|~{3,})\s*$/.exec(line)
            var isClose = closing && closing[1].charAt(0) === fenceCh && closing[1].length >= fenceLen
            html += paragraph(span({ code: true, color: isClose ? pal.muted : null }, line, c))
            if (isClose)
                fenceCh = ""
            continue
        }

        m = /^\s{0,3}(`{3,}|~{3,})/.exec(line)
        if (m) {
            fenceCh = m[1].charAt(0)
            fenceLen = m[1].length
            html += paragraph(span({ code: true, color: pal.muted }, line, c))
            continue
        }

        // Heading: the # marks show only while the caret is on the line.
        m = /^(#{1,6})([ \t]+)(.*)$/.exec(line)
        if (m) {
            var level = m[1].length
            var hs = { b: true, size: Math.round(HEADING_SIZES[level - 1] * (opts.scale || 1)) }
            var mlen = m[1].length + m[2].length
            var shown = onLine
            var mk = shown
                ? "<span style=\"color:" + pal.muted + ";font-size:" + hs.size + "px\">" + esc(m[1] + m[2]) + "</span>"
                : "<span style=\"font-size:1px;color:" + pal.bg + "\">" + esc(m[1] + m[2]) + "</span>"
            html += paragraph(mk + inline(m[3], start + mlen, hs, c), li === 0 ? 0 : 4, 2)
            continue
        }

        // Horizontal rule.
        if (/^\s{0,3}([-*_])(\s*\1){2,}\s*$/.test(line)) {
            html += paragraph(span({ color: pal.muted }, line, c))
            continue
        }

        // Quote.
        m = /^(\s{0,3}>[ ]?)(.*)$/.exec(line)
        if (m) {
            html += paragraph(span({ color: pal.accent, b: true }, m[1], c)
                + inline(m[2], start + m[1].length, { color: pal.muted }, c))
            continue
        }

        // List item, with an optional task box.
        m = /^(\s*)([-*+]|\d+[.)])([ \t]+)(\[[ xX]?\][ \t]+)?(.*)$/.exec(line)
        if (m) {
            var lead = m[1].length
            var head = span({}, m[1], c) + span({ color: pal.accent, b: true }, m[2], c) + span({}, m[3], c)
            var pos = lead + m[2].length + m[3].length
            var st = {}
            if (m[4]) {
                var done = /[xX]/.test(m[4])
                head += span({ color: pal.accent }, m[4], c)
                pos += m[4].length
                if (done)
                    st = { s: true, color: pal.muted }
            }
            // `- `, `* ` and `+ ` become a real bullet as soon as the space is
            // typed. The marker characters stay in the text (so positions and
            // the saved note are unchanged) but are collapsed to nothing, and
            // Qt draws the bullet itself, which is not a text character.
            if (/^[-*+]$/.test(m[2]) && !m[4]) {
                // An empty item has no text to give the line its height, so
                // its last space keeps the normal size (still invisible);
                // otherwise the line collapses onto its neighbours.
                var gone = m[1] + m[2] + m[3]
                var hidden
                if (m[5].length === 0) {
                    hidden = "<span style=\"font-size:1px;color:" + pal.bg + "\">" + esc(gone.slice(0, -1)) + "</span>"
                        + "<span style=\"color:" + pal.bg + "\">" + esc(gone.slice(-1)) + "</span>"
                } else {
                    hidden = "<span style=\"font-size:1px;color:" + pal.bg + "\">" + esc(gone) + "</span>"
                }
                html += bullet(hidden + inline(m[5], start + pos, st, c), lead > 1 ? Math.min(3, Math.floor(lead / 2) + 1) : 1)
                continue
            }
            html += paragraph(head + inline(m[5], start + pos, st, c))
            continue
        }

        html += paragraph(inline(line, start, {}, c))
    }
    return html
}
