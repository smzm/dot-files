import QtQuick
import "SchedulerUtils.js" as SchedulerUtils
import "../../common"

// The flying copy of the Scheduler's container transform.
//
// It stands in for one element at the start of the flight and for another at
// the end: a timeline block and the task row or summary card it opens into, in
// either direction. Everything that makes up the element moves as one piece:
//
//   box      position, size, corner radius, fill, border and the colour bar
//            follow the eased progress `e`.
//   text     every line is placed inside the box (see SchedulerHeroText) and
//            follows the same `e`, so the words ride along with the box. A line
//            that reads the same at both ends just travels; a line that reads
//            differently fades out as it travels and the end's own words fade
//            in, overlapping in the middle.
//   chrome   what only one end has (a compact block's time, the bell) fades
//            with the first or last part of the flight.
//   lift     a soft shadow raises the copy mid-flight and lowers it at the end.
//   hand-over the surface (and its words) fade off only once the real element
//            underneath has been revealed, so nothing ever blinks.
//
// The styles `start` and `end` are plain objects (see SchedulerDayColumn's
// heroStyle and SchedulerProject's heroStyle):
//   { radius, c0, c1, border, opacity,
//     bar: { x, w, top, color, on } | null,
//     title / sub / lead: { text, x, y, w, px, color, weight, strike } | null,
//     bell: { rx, y, size, on } | null }
// `from` and `to` are the two rectangles, in this item's parent's coordinates.
Item {
    id: copy

    // The block the copy belongs to (kept so tests and the card can inspect it).
    property var src: null
    readonly property var blank: ({
        radius: 11, c0: "#00000000", c1: "#00000000", border: "#00000000", opacity: 1,
        bar: null, title: null, sub: null, lead: null, bell: null
    })
    property var start: blank
    property var end: blank
    property rect from: Qt.rect(0, 0, 0, 0)
    property rect to: Qt.rect(0, 0, 0, 0)
    // Linear progress 0..1 and the same through the emphasized ease.
    property real t: 0
    property real e: 0

    readonly property real lift: Math.sin(Math.PI * Math.min(1, e))
    // The whole copy leaves in the last quarter, after the real element is in.
    readonly property real surfaceFade: 0
    // Words of the start leave early; the end's words arrive as they go.
    readonly property real wordsOut: 1 - SchedulerUtils.smoothRamp(t, 0, 0.34)
    readonly property real wordsIn: SchedulerUtils.smoothRamp(t, 0.30, 0.62)
    // Things only one end has.
    readonly property real chromeOut: 1 - SchedulerUtils.smoothRamp(t, 0, 0.28)
    readonly property real chromeIn: SchedulerUtils.smoothRamp(t, 0.72, 1)

    readonly property bool sameTitle: start.title !== null && end.title !== null
        && start.title.text === end.title.text
    readonly property bool sameSub: start.sub !== null && end.sub !== null
        && start.sub.text === end.sub.text

    function lerp(a, b, k) { return a + (b - a) * k }

    function mix(a, b, k) {
        const c = Qt.color(a), d = Qt.color(b)
        return Qt.rgba(c.r + (d.r - c.r) * k, c.g + (d.g - c.g) * k,
                       c.b + (d.b - c.b) * k, c.a + (d.a - c.a) * k)
    }

    x: from.x + (to.x - from.x) * e
    y: from.y + (to.y - from.y) * e
    width: from.width + (to.width - from.width) * e
    height: from.height + (to.height - from.height) * e
    opacity: lerp(start.opacity, end.opacity, e) * (1 - surfaceFade)

    // Three stacked, fading rounded rectangles stand in for a blurred shadow.
    Repeater {
        model: 3
        delegate: Rectangle {
            required property int index
            readonly property real grow: 3 + index * 5
            x: -grow
            y: -grow + 3 + 5 * copy.lift
            width: copy.width + grow * 2
            height: copy.height + grow * 2
            radius: surface.radius + grow
            color: "black"
            opacity: 0.1 * copy.lift
        }
    }

    Rectangle {
        id: surface
        anchors.fill: parent
        radius: copy.lerp(copy.start.radius, copy.end.radius, copy.e)
        clip: true
        border.width: 1
        border.color: copy.mix(copy.start.border, copy.end.border, copy.e)
        gradient: Gradient {
            orientation: Gradient.Horizontal
            GradientStop { position: 0; color: copy.mix(copy.start.c0, copy.end.c0, copy.e) }
            GradientStop { position: 1; color: copy.mix(copy.start.c1, copy.end.c1, copy.e) }
        }

        // The colour edge on the left: block bar to row bar (or to nothing).
        Rectangle {
            readonly property var a: copy.start.bar
            readonly property var b: copy.end.bar
            readonly property var ga: a ? a : b
            readonly property var gb: b ? b : a
            readonly property real k: SchedulerUtils.smoothRamp(copy.t, 0.08, 0.7)
            visible: ga !== null && opacity > 0.01
            x: ga ? ga.x : 0
            anchors {
                top: parent.top; bottom: parent.bottom
                topMargin: ga ? copy.lerp(ga.top, gb.top, copy.e) : 0
                bottomMargin: ga ? copy.lerp(ga.top, gb.top, copy.e) : 0
            }
            width: ga ? copy.lerp(ga.w, gb.w, copy.e) : 0
            radius: width / 2
            color: ga ? copy.mix(ga.color, gb.color, k) : "transparent"
            opacity: (a && a.on ? 1 : 0) * (1 - k) + (b && b.on ? 1 : 0) * k
        }

        // Title and second line: one line each, always. When the words are
        // the same the line just travels and blends; when they differ the one
        // line changes its words at the middle of the flight (dipping there),
        // so two copies of a text are never on screen together.
        SchedulerHeroText {
            a: copy.start.title
            b: copy.end.title
            k: copy.e
            blend: copy.sameTitle
            swap: !copy.sameTitle
        }
        SchedulerHeroText {
            a: copy.start.sub
            b: copy.end.sub
            k: copy.e
            blend: copy.sameSub
            swap: !copy.sameSub
        }

        // A compact block's time, which only the block has.
        SchedulerHeroText {
            a: copy.start.lead
            b: null
            k: 0
            opacity: copy.chromeOut
        }
        SchedulerHeroText {
            a: null
            b: copy.end.lead
            k: 0
            useEnd: true
            opacity: copy.chromeIn
        }

        // The notification bell, which only a block has.
        component Bell: Item {
            property var spec: null
            property real alpha: 1
            visible: spec !== null && alpha > 0.01
            opacity: alpha
            width: spec ? spec.size : 0
            height: width
            x: spec ? parent.width - spec.rx - spec.size : 0
            y: spec ? spec.y : 0
            Rectangle {
                anchors.fill: parent
                radius: width / 2
                color: spec && spec.on ? Theme.alpha(Theme.accent, 0.26) : "transparent"
                border.width: spec && spec.on ? 1 : 0
                border.color: Theme.alpha(Theme.accent, 0.55)
            }
            Icon {
                anchors.centerIn: parent
                name: spec && spec.on ? "bell" : "belloff"
                size: spec && spec.size < 20 ? 10 : 12
                strokeWidth: 2.1
                color: spec && spec.on ? SchedulerUtils.lighten(String(Theme.accent), 0.3)
                    : Theme.alpha(Theme.text, 0.5)
            }
        }
        Bell { spec: copy.start.bell; alpha: copy.chromeOut }
        Bell { spec: copy.end.bell; alpha: copy.chromeIn }
    }
}
