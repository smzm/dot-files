.pragma library

// Turns a YouTube description into blocks the reader can lay out:
// { type: "p" | "quote" | "li" | "head" | "tags" | "rule" | "time", text, html, seconds, stamp }

const URL_OR_STAMP = /(https?:\/\/[^\s<>"]+)|\b((?:\d{1,2}:)?[0-5]?\d:[0-5]\d)\b/g
const RULE = /^[\s\-_=~*•·═─━—–▬➖]{3,}$/
const CHAPTER = /^[*_]*[\[(]?((?:\d{1,2}:)?\d{1,2}:\d{2})[\])]?[*_]*\s*[-–—:|]?\s*(\S.*)$/
const BULLET = /^(?:(?:[•▪►▶➤‣✅✔]|👉|🔹|🔸)\uFE0F?\s*|[*\-–·]\s+)(\S.*)$/
const TAGS = /^(?:#[^\s#]+\s*)+$/

function escapeHtml(s) {
    return s.replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;").replace(/"/g, "&quot;")
}

function seconds(stamp) {
    return stamp.split(":").reduce((sum, part) => sum * 60 + Number(part), 0)
}

// Long addresses are shown without the scheme and cut in the middle of nowhere.
function shortUrl(url) {
    const bare = url.replace(/^https?:\/\/(www\.)?/, "").replace(/\/$/, "")
    return bare.length > 38 ? bare.slice(0, 36) + "…" : bare
}

// Inline Markdown plus links for addresses and timestamps. Code and links are
// set aside first, so their * and _ are never read as formatting.
const PROTECTED = /`([^`]+)`|\[([^\]]+)\]\((https?:\/\/[^\s()]*(?:\([^\s()]*\)[^\s()]*)*)\)|(https?:\/\/[^\s<>"]+)|\b((?:\d{1,2}:)?[0-5]?\d:[0-5]\d)\b/g

function anchor(href, label) {
    return '<a href="' + escapeHtml(href) + '">' + label + "</a>"
}

function emphasis(html) {
    return html
        .replace(/\*\*\*(?=\S)(.*?\S)\*\*\*/g, "<b><i>$1</i></b>")
        .replace(/\*\*(?=\S)(.*?\S)\*\*/g, "<b>$1</b>")
        .replace(/(^|[^\w])__(?=\S)(.*?\S)__(?!\w)/g, "$1<b>$2</b>")
        .replace(/~~(?=\S)(.*?\S)~~/g, "<del>$1</del>")
        .replace(/(^|[^\w*])\*(?=[^\s*])([^*<>]*[^\s*<>])\*(?![\w*])/g, "$1<i>$2</i>")
        .replace(/(^|[^\w])_(?=[^\s_])([^<>]*?[^\s_<>])_(?!\w)/g, "$1<i>$2</i>")
}

function rich(text, codeColor) {
    const kept = []
    const keep = html => "\u0001" + (kept.push(html) - 1) + "\u0002"
    const marked = text.replace(PROTECTED, (match, code, label, target, url, stamp, at) => {
        if (code)
            return keep('<font color="' + (codeColor || "#9aa0a6") + '">' + escapeHtml(code) + "</font>")
        if (target)
            return keep(anchor(target, emphasis(escapeHtml(label))))
        if (stamp)
            return keep(anchor("seek:" + seconds(stamp), stamp))
        // Closing marks and punctuation right after an address are not part of it.
        let clean = url.replace(/[.,;:!?)\]*~`]+$/, "")
        if (text.charAt(at - 1) === "_")
            clean = clean.replace(/_+$/, "")
        return keep(anchor(clean, escapeHtml(shortUrl(clean)))) + url.slice(clean.length)
    })
    return emphasis(escapeHtml(marked)).replace(/\u0001(\d+)\u0002/g, (m, i) => kept[Number(i)])
}

function parse(description, codeColor) {
    const blocks = []
    let para = []

    function add(type, text, extra) {
        blocks.push(Object.assign({ type: type, text: text, html: rich(text, codeColor) }, extra || {}))
    }
    function flush() {
        if (para.length === 0)
            return
        blocks.push({ type: "p", text: para.join("\n"), html: para.map(line => rich(line, codeColor)).join("<br>") })
        para = []
    }

    for (const raw of String(description || "").replace(/\r\n?/g, "\n").split("\n")) {
        const line = raw.trim()
        let m
        if (line === "") {
            flush()
        } else if (RULE.test(line)) {
            flush()
            add("rule", "")
        } else if ((m = CHAPTER.exec(line))) {
            flush()
            add("time", m[2], { stamp: m[1], seconds: seconds(m[1]) })
        } else if ((m = /^#{1,6}\s+(.*?)(?:\s+#+)?$/.exec(line))) {
            flush()
            add("head", m[1])
        } else if ((m = /^>\s?(.*)$/.exec(line))) {
            flush()
            add("quote", m[1])
        } else if ((m = BULLET.exec(line))) {
            flush()
            add("li", m[1])
        } else if (TAGS.test(line)) {
            flush()
            add("tags", line)
        } else if (line.length <= 48 && /[:：]$/.test(line) && line.indexOf("http") < 0) {
            flush()
            add("head", line.slice(0, -1))
        } else {
            para.push(line)
        }
    }
    flush()
    return blocks
}
