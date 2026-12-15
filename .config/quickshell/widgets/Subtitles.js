.pragma library

// Subtitles saved next to a media file as "<name>.<language>.srt" (or .vtt).
// A cue is { start, end, text } with the times in seconds.

function seconds(stamp) {
    const parts = String(stamp).replace(",", ".").split(":")
    let s = 0
    for (let i = 0; i < parts.length; i++)
        s = s * 60 + parseFloat(parts[i])
    return s
}

const STAMP = "((?:\\d+:)?\\d+:\\d+[.,]\\d+)"
const TIMING = new RegExp(STAMP + "\\s*-->\\s*" + STAMP)

// Styling tags and positioning codes out, entities decoded
function plain(text) {
    return text
        .replace(/<[^>]*>/g, "")
        .replace(/\\?\{\\[^}]*\}/g, "")
        .replace(/&nbsp;/g, " ")
        .replace(/&lt;/g, "<")
        .replace(/&gt;/g, ">")
        .replace(/&quot;/g, "\"")
        .replace(/&#39;/g, "'")
        .replace(/&amp;/g, "&")
}

// YouTube's automatic captions roll: every cue repeats the line before it,
// and tiny cues only copy the previous text. Keep each line once, when it
// first appears.
function unroll(cues) {
    const out = []
    let seen = []

    cues.forEach(c => {
        const lines = c.text.split("\n")
        const fresh = lines.filter(l => seen.indexOf(l) < 0)
        seen = lines

        if (fresh.length === 0) {
            if (out.length > 0 && c.end > out[out.length - 1].end)
                out[out.length - 1].end = c.end
            return
        }
        out.push({ start: c.start, end: c.end, text: fresh.join("\n") })
    })
    return out
}

// SRT and WebVTT share the "start --> end" line; everything else is skipped
// (headers, notes, cue numbers).
function parse(text, rolling) {
    const cues = []
    const blocks = String(text || "")
        .replace(/^\uFEFF/, "")
        .replace(/\r\n?/g, "\n")
        .split(/\n{2,}/)

    blocks.forEach(block => {
        const lines = block.split("\n")
        let at = -1
        for (let i = 0; i < lines.length; i++) {
            if (lines[i].indexOf("-->") >= 0) {
                at = i
                break
            }
        }
        if (at < 0)
            return

        const m = TIMING.exec(lines[at])
        if (!m)
            return

        const body = lines.slice(at + 1)
            .map(l => plain(l).replace(/\s+/g, " ").trim())
            .filter(l => l !== "")
        if (body.length === 0)
            return

        cues.push({ start: seconds(m[1]), end: seconds(m[2]), text: body.join("\n") })
    })

    cues.sort((a, b) => a.start - b.start)
    return rolling ? unroll(cues) : cues
}

// Index of the last cue that has started by time t, or -1.
function indexAt(cues, t) {
    let lo = 0
    let hi = cues.length - 1
    let found = -1
    while (lo <= hi) {
        const mid = (lo + hi) >> 1
        if (cues[mid].start <= t) {
            found = mid
            lo = mid + 1
        } else {
            hi = mid - 1
        }
    }
    return found
}

// A subtitle file of the media whose path without extension is `stem`.
// "<stem>.en.srt" is English, "<stem>.srt" has no language, and
// "<stem>.en-orig.srt" is the automatic captions in the video's own language.
// A file that belongs to a longer name ("<stem>.live.en.srt") is not ours.
function trackFromPath(stem, path) {
    const m = /\.(srt|vtt)$/i.exec(path)
    if (!m || path.indexOf(stem) !== 0)
        return null

    const mid = path.slice(stem.length, path.length - m[0].length)
    if (mid !== "" && mid.charAt(0) !== ".")
        return null

    const lang = mid.slice(1)
    if (lang.indexOf(".") >= 0)
        return null

    return {
        lang: lang !== "" ? lang : "und",
        path: path,
        ext: m[1].toLowerCase(),
        auto: /-orig$/i.test(lang)
    }
}

// One file per language; .srt wins over .vtt
function unique(tracks) {
    const by = {}
    tracks.forEach(t => {
        const have = by[t.lang]
        if (!have || (have.ext !== "srt" && t.ext === "srt"))
            by[t.lang] = t
    })
    return Object.keys(by).map(k => by[k])
}

function rank(t, prefs) {
    const lang = t.lang.toLowerCase()
    let i = prefs.indexOf(lang)
    if (i < 0)
        i = prefs.indexOf(lang.split("-")[0])
    return i < 0 ? 99 : i
}

// Subtitles made by people first, then automatic ones; inside each group the
// languages you prefer come first.
function sortTracks(tracks, prefs) {
    return tracks.slice().sort((a, b) => {
        if (a.auto !== b.auto)
            return a.auto ? 1 : -1
        const r = rank(a, prefs) - rank(b, prefs)
        if (r !== 0)
            return r
        return a.lang < b.lang ? -1 : a.lang > b.lang ? 1 : 0
    })
}

const NAMES = {
    en: "English", fa: "Persian", ar: "Arabic", es: "Spanish", fr: "French",
    de: "German", it: "Italian", pt: "Portuguese", ru: "Russian", tr: "Turkish",
    zh: "Chinese", ja: "Japanese", ko: "Korean", hi: "Hindi", ur: "Urdu",
    nl: "Dutch", pl: "Polish", sv: "Swedish", uk: "Ukrainian", he: "Hebrew",
    id: "Indonesian", vi: "Vietnamese", th: "Thai", el: "Greek", cs: "Czech",
    ro: "Romanian", hu: "Hungarian", fi: "Finnish", da: "Danish", no: "Norwegian",
    bn: "Bengali", ku: "Kurdish", az: "Azerbaijani", ps: "Pashto", ta: "Tamil"
}

// "en" -> "English", "pt-BR" -> "Portuguese (BR)", "en-orig" -> "English, auto"
function languageName(code) {
    const auto = /-orig$/i.test(code)
    const parts = String(code || "").replace(/-orig$/i, "").split("-")
    const base = parts[0].toLowerCase()

    let name = base === "" || base === "und" ? "Subtitles" : (NAMES[base] || base.toUpperCase())
    if (parts.length > 1)
        name += " (" + parts.slice(1).join("-") + ")"
    return auto ? name + ", auto" : name
}
