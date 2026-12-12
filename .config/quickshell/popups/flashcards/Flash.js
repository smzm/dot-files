.pragma library

// Small helpers for the flashcards card.

var ARABIC = /[\u0600-\u06FF\u0750-\u077F\u08A0-\u08FF\uFB50-\uFDFF\uFE70-\uFEFF]/

// Persian, Arabic and Urdu text uses the bar's Persian font.
function needsPersianFont(text) {
    return ARABIC.test(text || "")
}

// A stable 0..1 hue for a name, so each deck keeps its colour.
function hue(text) {
    var h = 0
    var s = text || "?"
    for (var i = 0; i < s.length; i++)
        h = (h * 31 + s.charCodeAt(i)) % 360
    return h / 360
}

// First letter to show on a deck tile.
function initial(text) {
    var s = (text || "").replace(/^[^\w\u00C0-\uFFFF]+/, "")
    return s.length ? s.charAt(0).toUpperCase() : "?"
}

// The text of a block of card HTML, with tags removed.
function plain(html) {
    return (html || "").replace(/<br\s*\/?>/g, " ").replace(/<[^>]*>/g, "").replace(/&nbsp;/g, " ")
        .replace(/&lt;/g, "<").replace(/&gt;/g, ">").replace(/&amp;/g, "&")
}

// All the text on one side of a card, for choosing a font and a size.
function sideText(blocks) {
    var out = ""
    for (var i = 0; i < (blocks || []).length; i++)
        if (blocks[i].t === "text")
            out += plain(blocks[i].html) + " "
    return out.trim()
}

// Big text for short cards, smaller as they get longer.
function fontSizeFor(length) {
    if (length <= 24)
        return 26
    if (length <= 60)
        return 21
    if (length <= 140)
        return 17
    if (length <= 320)
        return 15
    return 13
}

function ago(ms, now) {
    if (!ms)
        return ""
    var s = Math.max(0, Math.floor(((now || Date.now()) - ms) / 1000))
    if (s < 45)
        return "just now"
    var m = Math.floor(s / 60)
    if (m < 60)
        return Math.max(1, m) + "m ago"
    var h = Math.floor(m / 60)
    if (h < 24)
        return h + "h ago"
    return Math.floor(h / 24) + "d ago"
}

// "2:05", "48s"
function clock(seconds) {
    var s = Math.max(0, Math.round(seconds))
    if (s < 60)
        return s + "s"
    var m = Math.floor(s / 60)
    var r = s % 60
    return m + ":" + (r < 10 ? "0" : "") + r
}

function waitText(seconds) {
    if (seconds < 90)
        return "under a minute"
    var m = Math.round(seconds / 60)
    if (m < 60)
        return m + " min"
    return Math.round(m / 60) + " h"
}

function plural(n, one, many) {
    return n + " " + (n === 1 ? one : many)
}

// Every rating's look, in button order: Again, Hard, Good, Easy.
var RATINGS = [
    { name: "Again", from: "#FF7A7A", to: "#D6336C" },
    { name: "Hard", from: "#FFC857", to: "#E0851B" },
    { name: "Good", from: "#4ADE9C", to: "#0E9F6E" },
    { name: "Easy", from: "#6FB7FF", to: "#4F5BEF" }
]

// Anki's own colours for the three kinds of card in a queue.
var KINDS = {
    "new": { label: "New", color: "#5AA9FF" },
    "learn": { label: "Learning", color: "#FF9F5A" },
    "review": { label: "Review", color: "#4ADE9C" }
}
