import QtQuick
import "../../common"

// One line of text inside the Scheduler's flying copy (SchedulerHeroCopy).
//
// A line has a place at each end of the flight: `a` is where it is at the
// start, `b` where it is at the end, both in the box's own coordinates
// ({ text, x, y, w, px, color, weight, strike }). The line moves from one place
// to the other with the box, driven by `k`, so it is always in the same spot of
// the box and never lags behind it.
//
//   blend    the same words stand at both ends (a task's name on the timeline
//            and on its page): one line travels, and its size and colour blend.
//   useEnd   the words are the end's own (`b`); otherwise they are the start's.
//            Two lines are used when the words differ: one with the start's
//            words fades out while it travels, one with the end's words fades in.
//
// The text size does not step from one pixel size to the next: the line is
// laid out at the larger of the two sizes and scaled, so growing or shrinking
// is smooth. A missing end (`null`) keeps the other end's place.
Text {
    id: line

    property var a: null
    property var b: null
    property real k: 0
    property bool useEnd: false
    property bool blend: false
    // One line whose words change from the start's to the end's at the middle.
    property bool swap: false
    property bool active: true

    readonly property var ga: a ? a : b
    readonly property var gb: b ? b : a
    readonly property var own: swap ? (k < 0.5 ? (a ? a : b) : (b ? b : a)) : (useEnd ? b : a)
    readonly property bool placed: ga !== null && gb !== null
    readonly property real basePx: placed ? Math.max(ga.px, gb.px) : 10
    readonly property real px: placed ? ga.px + (gb.px - ga.px) * k : 10
    readonly property real ratio: px / basePx
    readonly property bool sized: placed && ga.w !== undefined && gb.w !== undefined

    function mixColor(c1, c2, t) {
        const p = Qt.color(c1), q = Qt.color(c2)
        return Qt.rgba(p.r + (q.r - p.r) * t, p.g + (q.g - p.g) * t,
                       p.b + (q.b - p.b) * t, p.a + (q.a - p.a) * t)
    }

    visible: active && own !== null && own !== undefined && String(own.text) !== ""
        && opacity > 0.003
    text: own ? String(own.text) : ""
    color: blend && a && b ? mixColor(a.color, b.color, k) : (own ? own.color : "transparent")
    font.family: Theme.font
    font.pixelSize: Math.round(basePx)
    font.weight: blend && a && b ? (k < 0.5 ? a.weight : b.weight)
        : (own && own.weight !== undefined ? own.weight : Font.DemiBold)
    font.strikeout: own ? own.strike === true : false
    opacity: swap ? Math.min(1, Math.abs(k - 0.5) * 4) : 1
    elide: Text.ElideRight
    maximumLineCount: 1
    transformOrigin: Item.TopLeft
    scale: ratio
    x: placed ? ga.x + (gb.x - ga.x) * k : 0
    y: placed ? ga.y + (gb.y - ga.y) * k : 0
    width: sized ? (ga.w + (gb.w - ga.w) * k) / ratio : implicitWidth
}
