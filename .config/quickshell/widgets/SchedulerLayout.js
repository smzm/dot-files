.pragma library

// Per-hour layout model for the Scheduler timeline.
//
// Every hour of the day has a state and a height:
//
//   normal    NORMAL_H px, half-hour tick on the rail
//   expanded  four quarter-hour rows (4 * QUARTER_H px)
//   folded    part of a sleep range squeezed into one thin row; all the hours
//             of one range share FOLD_H px between them
//
// The model is plain data (arrays of 24 numbers) so QML can animate it by
// interpolating two height arrays and rebuilding the layout from the result.
// Everything that used to be `minutes / 60 * hourHeight` goes through yOf()
// and minuteAt() here, which stay exact for any mix of hour heights.
//
// Sleep ranges follow the Scheduler app: `sleep = { on, start, end, open }`
// with start/end as whole hours, `open` meaning "not folded". A range may wrap
// past midnight (start > end), which gives two zones: [0, end) and [start, 24).
//
// Expansion window (double-click): one window of up to three hours (the hour
// under the cursor and one on each side) shows quarter-hour rows. Only one
// window exists at a time. Double-clicking inside it collapses it;
// double-clicking anywhere else moves it there.

var HOURS = 24
var NORMAL_H = 64
var QUARTER_H = 28
var EXPANDED_H = QUARTER_H * 4
var FOLD_H = 36
var EXPAND_SPAN = 1

// Snap granularity in minutes: half hours normally, quarters when expanded.
var SLOT_NORMAL = 30
var SLOT_EXPANDED = 15

function pad2(n) {
    return (n < 10 ? "0" : "") + n
}

function hourLabel(hour) {
    return pad2(hour) + ":00"
}

// Sleep ranges as [startMinute, endMinute] pairs. Empty when sleep is off.
function sleepZones(sleep) {
    if (!sleep || sleep.on === false)
        return []
    var s = Number(sleep.start)
    var e = Number(sleep.end)
    if (!isFinite(s) || !isFinite(e) || s === e)
        return []
    s = Math.max(0, Math.min(23, Math.round(s)))
    e = Math.max(0, Math.min(23, Math.round(e)))
    if (s === e)
        return []
    var zones = s < e ? [[s * 60, e * 60]] : [[0, e * 60], [s * 60, 1440]]
    return zones.filter(function (z) { return z[1] > z[0] })
}

// The zones that are currently folded (none while the person has unfolded).
function foldedZones(sleep) {
    if (sleep && sleep.open === true)
        return []
    return sleepZones(sleep)
}

function zoneLabel(sleep, zone) {
    var zones = sleepZones(sleep)
    var a = zone[0]
    var b = zone[1]
    function t(m) { return pad2(Math.floor(m / 60) % 24) + ":00" }
    if (zones.length === 2)
        return a === 0 ? "Sleep until " + t(b) : "Sleep from " + t(a)
    return "Sleep  \u00b7  " + t(a) + "\u2013" + t(b)
}

function zoneIndexOfMinute(zones, minute) {
    for (var i = 0; i < zones.length; i++)
        if (minute >= zones[i][0] && minute < zones[i][1])
            return i
    return -1
}

// Expansion window for a double-click on `hour`, or null to collapse.
function toggleExpansion(current, hour) {
    if (current && hour >= current.from && hour <= current.to)
        return null
    return {
        from: Math.max(0, hour - EXPAND_SPAN),
        to: Math.min(HOURS - 1, hour + EXPAND_SPAN)
    }
}

// 24 hour states. Folded wins over expanded, so folding sleep never leaves a
// half-open window inside the thin row; unfolding brings the window back.
function hourStates(sleep, expansion) {
    var folded = foldedZones(sleep)
    var out = []
    for (var h = 0; h < HOURS; h++) {
        if (zoneIndexOfMinute(folded, h * 60) >= 0)
            out.push("folded")
        else if (expansion && h >= expansion.from && h <= expansion.to)
            out.push("expanded")
        else
            out.push("normal")
    }
    return out
}

function targetHeights(states, sleep) {
    var folded = foldedZones(sleep)
    var out = []
    for (var h = 0; h < HOURS; h++) {
        if (states[h] === "folded") {
            var zi = zoneIndexOfMinute(folded, h * 60)
            var hours = zi >= 0 ? (folded[zi][1] - folded[zi][0]) / 60 : 1
            out.push(FOLD_H / hours)
        } else if (states[h] === "expanded") {
            out.push(EXPANDED_H)
        } else {
            out.push(NORMAL_H)
        }
    }
    return out
}

function lerpHeights(from, to, t) {
    var out = []
    for (var h = 0; h < HOURS; h++)
        out.push(from[h] + (to[h] - from[h]) * t)
    return out
}

function build(heights) {
    var top = []
    var y = 0
    for (var h = 0; h < HOURS; h++) {
        top.push(y)
        y += heights[h]
    }
    return { hourTop: top, hourH: heights.slice(), total: y }
}

function layoutFor(sleep, expansion) {
    return build(targetHeights(hourStates(sleep, expansion), sleep))
}

// Minutes since midnight -> y inside the day column (0 = top of 00:00).
function yOf(layout, minutes) {
    var m = Math.max(0, Math.min(1440, Number(minutes) || 0))
    var h = Math.min(HOURS - 1, Math.floor(m / 60))
    return layout.hourTop[h] + (m - h * 60) / 60 * layout.hourH[h]
}

// y inside the day column -> minutes since midnight (fractional).
function minuteAt(layout, y) {
    var v = Math.max(0, Math.min(layout.total, Number(y) || 0))
    for (var h = 0; h < HOURS; h++) {
        var bottom = layout.hourTop[h] + layout.hourH[h]
        if (v <= bottom || h === HOURS - 1) {
            var frac = layout.hourH[h] > 0 ? (v - layout.hourTop[h]) / layout.hourH[h] : 0
            return h * 60 + Math.max(0, Math.min(1, frac)) * 60
        }
    }
    return 0
}

function slotFor(states, minute) {
    var h = Math.max(0, Math.min(HOURS - 1, Math.floor(minute / 60)))
    return states[h] === "expanded" ? SLOT_EXPANDED : SLOT_NORMAL
}

// Round a raw minute to the nearest slot of the area it falls in (15 minutes
// inside the expansion window, 30 elsewhere). The result never lands inside a
// folded sleep row: it rounds away from the fold instead. `maxStart` keeps a
// block of the chosen length inside the day.
function snapMinute(states, sleep, raw, maxStart) {
    var m = Math.max(0, Math.min(1440, Number(raw) || 0))
    var slot = slotFor(states, m)
    var snapped = Math.round(m / slot) * slot
    var folded = foldedZones(sleep)
    var zi = zoneIndexOfMinute(folded, snapped)
    if (zi >= 0) {
        snapped = m < folded[zi][0]
            ? Math.floor(m / slot) * slot
            : Math.ceil(m / slot) * slot
    }
    var limit = maxStart === undefined ? 1440 - 5 : maxStart
    return Math.max(0, Math.min(snapped, limit))
}

// Blocks (from SchedulerUtils.timelineBlocks) that touch [a, b).
function blocksIn(blocks, a, b) {
    var out = []
    for (var i = 0; i < blocks.length; i++) {
        var x = blocks[i]
        if (x.start < b && Math.max(x.end, x.start + 1) > a)
            out.push(x)
    }
    return out
}

// A block that lies completely inside a folded row has nowhere to draw: the
// row itself shows it as a count instead.
function hiddenByFold(sleep, block) {
    var folded = foldedZones(sleep)
    for (var i = 0; i < folded.length; i++)
        if (block.start >= folded[i][0] && block.end <= folded[i][1])
            return true
    return false
}
