.pragma library

// Small pure helpers for the feed reader: text direction, filtering, counts
// and labels. No Qt types, so they can be tested with plain node.

var HEBREW = /[\u0590-\u05FF\uFB1D-\uFB4F]/
var ARABIC = /[\u0600-\u06FF\u0750-\u077F\u08A0-\u08FF\uFB50-\uFDFF\uFE70-\uFEFF]/
// Letters of the scripts we meet in feeds that read left to right.
var LATIN = /[A-Za-z\u00C0-\u024F\u0370-\u03FF\u0400-\u04FF\u3040-\u30FF\u4E00-\u9FFF\uAC00-\uD7AF]/
var RTL_RANGES = /[\u0590-\u08FF\uFB1D-\uFDFF\uFE70-\uFEFF]/

// A title reads right to left when its first letter does, which is how the
// Unicode algorithm picks a paragraph's direction. "BBC خبر" stays left to
// right; "خبر BBC" is right to left.
function isRtl(text) {
    var s = text || ""
    for (var i = 0; i < s.length; i++) {
        var c = s[i]
        if (RTL_RANGES.test(c))
            return true
        if (LATIN.test(c))
            return false
    }
    return false
}

// Persian and Arabic text uses the same font as the Jalali calendar.
function needsPersianFont(text) {
    return ARABIC.test(text || "")
}

// The groups a feed may be shown under. "" is every feed, "none" the feeds
// without a group, anything else a group id.
function inGroup(feed, group) {
    if (!feed)
        return false
    if (group === "")
        return true
    if (group === "none")
        return !feed.group
    return feed.group === group
}

// Posts to list: the chosen group, unread only if asked. `held` is a set of
// post ids that stay listed although they are read now, so a post does not
// vanish under the pointer the moment it is opened.
function filterPosts(posts, feedMap, group, unreadOnly, held) {
    var out = []
    for (var i = 0; i < posts.length; i++) {
        var p = posts[i]
        if (!inGroup(feedMap[p.feed], group))
            continue
        if (unreadOnly && p.read && !(held && held[p.id]))
            continue
        out.push(p)
    }
    return out
}

// Unread posts per group: { all, none, <group id>: n }.
function unreadCounts(posts, feedMap) {
    var counts = { all: 0, none: 0 }
    for (var i = 0; i < posts.length; i++) {
        var p = posts[i]
        var feed = feedMap[p.feed]
        if (p.read || !feed)
            continue
        counts.all++
        if (feed.group)
            counts[feed.group] = (counts[feed.group] || 0) + 1
        else
            counts.none++
    }
    return counts
}

// The same scope names the script understands: all, none, group:<id>, feed:<id>.
function scopeOf(group) {
    return group === "" ? "all" : group === "none" ? "none" : "group:" + group
}

function inScope(post, feedMap, scope) {
    if (scope === "all")
        return true
    if (scope.indexOf("feed:") === 0)
        return post.feed === scope.substring(5)
    var feed = feedMap[post.feed]
    if (!feed)
        return false
    if (scope === "none")
        return !feed.group
    return feed.group === scope.substring(6)
}

// "now", "5m", "3h", "2d", "3w", then a date. Numerals stay Latin so a row
// reads the same in either direction.
function ago(ms, now) {
    var s = Math.max(0, Math.floor(((now || Date.now()) - ms) / 1000))
    if (s < 60)
        return "now"
    var m = Math.floor(s / 60)
    if (m < 60)
        return m + "m"
    var h = Math.floor(m / 60)
    if (h < 24)
        return h + "h"
    var d = Math.floor(h / 24)
    if (d < 7)
        return d + "d"
    if (d < 60)
        return Math.floor(d / 7) + "w"
    return Math.floor(d / 30) + "mo"
}

// "6 hours", "1 day": for the auto-read setting.
function hoursLabel(hours) {
    if (hours <= 0)
        return "Off"
    if (hours < 24)
        return hours + "h"
    return (hours / 24) + "d"
}

// A steady colour for a feed with no icon, from its name.
function hue(text) {
    var h = 0
    var s = text || "?"
    for (var i = 0; i < s.length; i++)
        h = (h * 31 + s.charCodeAt(i)) % 360
    return h / 360
}

// First letter to show on an icon-less badge.
function initial(text) {
    var s = (text || "").replace(/^[^\w\u00C0-\uFFFF]+/, "")
    return s.length ? s.charAt(0).toUpperCase() : "?"
}

// Paragraph blocks from plain text, one per line. The script normally sends
// typed blocks; this covers an answer that only has flat text.
function paragraphs(text) {
    var out = []
    var parts = (text || "").split(/\n+/)
    for (var i = 0; i < parts.length; i++) {
        var t = parts[i].replace(/^\s+|\s+$/g, "")
        if (t !== "")
            out.push({ type: "p", text: t })
    }
    return out
}

// "example.com" from an address.
function host(url) {
    return (url || "").replace(/^[a-z]+:\/\/(www\.)?/i, "").split(/[\/?#]/)[0]
}
