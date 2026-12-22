.pragma library
// Port of dictation-web/src/lib.ts. Qt's JS engine has no regex lookbehind,
// matchAll or flatMap, so those are written out by hand.

function parse(src) {
    const out = []
    let cur = null
    const blocks = src.replace(/^\uFEFF/, "").replace(/\r/g, "").split(/\n\s*\n/)
    for (let b0 = 0; b0 < blocks.length; b0++) {
        const lines = blocks[b0].split("\n")
        const i = lines.findIndex(l => l.indexOf("-->") >= 0)
        if (i < 0)
            continue
        const time = /(?:(\d+):)?(\d\d):(\d\d)[,.](\d{3})/g
        const t = []
        let m
        while ((m = time.exec(lines[i])) !== null)
            t.push(+(m[1] || 0) * 3600 + +m[2] * 60 + +m[3] + +m[4] / 1000)
        const a = t[0], b = t[1]
        const line = lines.slice(i + 1).join(" ").replace(/\{\\[^}]*\}/g, " ").replace(/<[^>]*>|\[[^\]]*\]|\([^)]*\)|♪/g, " ")
            .replace(/\s+/g, " ").trim()
        if (b === undefined || !line)
            continue
        let pos = 0
        // cut after . ! ? … followed by space
        const pieces = line.replace(/([.!?…])\s+/g, "$1\n").split("\n")
        for (let k = 0; k < pieces.length; k++) {
            const piece = pieces[k]
            const start = a + (b - a) * pos / line.length
            pos += piece.length + 1
            const end = a + (b - a) * Math.min(pos - 1, line.length) / line.length
            cur = cur ? { start: cur.start, end: end, text: cur.text + " " + piece }
                      : { start: start, end: end, text: piece }
            if (/[.!?…]["'”’]?$/.test(piece) || cur.text.split(" ").length >= 25) {
                out.push(cur)
                cur = null
            }
        }
    }
    if (cur)
        out.push(cur)
    return out
}

const numbers = "zero one two three four five six seven eight nine ten eleven twelve thirteen fourteen fifteen sixteen seventeen eighteen nineteen twenty".split(" ")

function norm(s) {
    const w = s.toLowerCase().replace(/[^a-z0-9]/g, "")
    return /^\d+$/.test(w) ? (numbers[+w] !== undefined ? numbers[+w] : w) : w
}

// Subtitles often glue two words together ("wait—what", "no...yes", "done.Now").
// Pull them apart, keeping "don't", "well-known", "U.S." and "1,000" whole.
function separate(text) {
    return text.replace(/\\[Nnh]|&nbsp;|—|–|--+|…|\.{2,}/g, " ")
        .replace(/([A-Za-z]{2})\/(?=[A-Za-z]{2})/g, "$1 ")
        .replace(/([,;:!?])(?=[A-Za-z])/g, "$1 ")
        .replace(/([a-z]{2}\.)(?=[A-Z][a-z])/g, "$1 ")
}

function wordsOf(cues) {
    let all = []
    for (let i = 0; i < cues.length; i++)
        all = all.concat(separate(cues[i].text).split(/\s+/))
    return all.filter(w => norm(w))
}

function sound(s) {
    const t = s.replace(/ph/g, "f").replace(/^kn/, "n").replace(/^wr/, "r").replace(/gh/g, "").replace(/ck|c/g, "k")
    return (t.slice(0, 1) + t.slice(1).replace(/[aeiouy]/g, "")).replace(/(.)\1+/g, "$1")
}

function check(typed, target) {
    const a = norm(typed), b = norm(target)
    if (a === b)
        return { ok: true, msg: "" }
    // longest common subsequence shows which letters are already right
    const t = []
    for (let i = 0; i <= a.length; i++)
        t.push(new Array(b.length + 1).fill(0))
    for (let i = a.length - 1; i >= 0; i--)
        for (let j = b.length - 1; j >= 0; j--)
            t[i][j] = a[i] === b[j] ? t[i + 1][j + 1] + 1 : Math.max(t[i + 1][j], t[i][j + 1])
    if (2 * t[0][0] / (a.length + b.length) < 0.6 && sound(a) !== sound(b))
        return { ok: false, msg: "Not that word yet. Replay it or ask for a hint." }
    const mask = new Array(b.length).fill("_")
    for (let i = 0, j = 0; i < a.length && j < b.length;) {
        if (a[i] === b[j]) { mask[j] = b[j]; i++; j++ }
        else if (t[i + 1][j] >= t[i][j + 1]) i++
        else j++
    }
    return { ok: false, msg: "Close, check the spelling: " + mask.join(" ") + " (" + b.length + " letters)" }
}

function hintFor(word, level) {
    const w = norm(word)
    return w.split("").map((c, i) => i < level - 1 ? c : "_").join(" ") + " (" + w.length + " letters)"
}

// Cheap content signature so resumed progress only applies to the same subtitles.
function cueSig(list) {
    let h = 2166136261
    const add = s => { for (let i = 0; i < s.length; i++) { h ^= s.charCodeAt(i); h = Math.imul(h, 16777619) } }
    for (let i = 0; i < list.length; i++) {
        add(list[i].text)
        add("|" + list[i].start.toFixed(3) + "|" + list[i].end.toFixed(3))
    }
    return (h >>> 0).toString(36)
}

function isProgress(p) {
    return !!p && !!p.file && typeof p.file.name === "string" && p.file.name.length > 0
        && typeof p.file.size === "number" && typeof p.sig === "string"
        && Number.isInteger(p.total) && p.total > 0
        && Number.isInteger(p.first) && p.first >= 0 && p.first < p.total
        && (p.marks === null || (Array.isArray(p.marks) && p.marks.every(v => v === 0 || v === 1 || v === 2)))
}

// Text subtitle streams in ffprobe's JSON. Picture subtitles (PGS, DVD) have
// no text to practise with, so they are left out.
function textTracks(json) {
    const usable = ["subrip", "srt", "ass", "ssa", "webvtt", "mov_text", "text"]
    let streams = []
    try { streams = JSON.parse(json).streams || [] } catch (e) { return [] }
    return streams.filter(s => usable.indexOf(s.codec_name) >= 0).map((s, n) => {
        const tags = s.tags || {}
        const lang = tags.language && tags.language !== "und" ? tags.language.toUpperCase() : ""
        const name = [lang, tags.title || ""].filter(x => x !== "").join(", ")
        return { index: s.index, label: name || "Track " + (n + 1) }
    })
}

function hash(s) {
    let h = 2166136261
    for (let i = 0; i < s.length; i++) { h ^= s.charCodeAt(i); h = Math.imul(h, 16777619) }
    return (h >>> 0).toString(36)
}

function clock(s) {
    const sec = Math.floor(s % 60)
    return Math.floor(s / 60) + ":" + (sec < 10 ? "0" : "") + sec
}
