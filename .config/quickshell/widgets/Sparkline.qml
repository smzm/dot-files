import QtQuick
import ".."

// A smooth live graph. New samples slide in from the right instead of
// jumping, the vertical scale eases when the peak changes, and a null sample
// is drawn as a red tick (a lost packet) with a gap in the line.
Canvas {
    id: root

    property var values: []
    property int capacity: 30
    property real minPeak: 50
    property color from: Theme.tint(0, 0)
    property color to: Theme.tint(0, 1)
    property color lostColor: Theme.tint(2, 0.3)
    property bool grid: true
    property bool running: true
    property int slideDuration: 700

    // Index of the sample under the pointer, or -1.
    property int hoverIndex: -1
    readonly property var hoverValue: hoverIndex >= 0 ? values[hoverIndex] : undefined

    property real phase: 1
    readonly property real target: {
        let m = minPeak
        for (const v of values)
            if (v)
                m = Math.max(m, v)
        return m * 1.15
    }
    property real ceiling: target

    Behavior on ceiling { NumberAnimation { duration: 500; easing.type: Easing.OutCubic } }
    onCeilingChanged: requestPaint()
    onPhaseChanged: requestPaint()
    onFromChanged: requestPaint()
    onToChanged: requestPaint()
    onHoverIndexChanged: requestPaint()
    onWidthChanged: requestPaint()
    onHeightChanged: requestPaint()
    onValuesChanged: {
        if (values.length > 1 && running)
            slide.restart()
        requestPaint()
    }

    NumberAnimation {
        id: slide
        target: root
        property: "phase"
        from: 0
        to: 1
        duration: root.slideDuration
        easing.type: Easing.OutCubic
    }

    HoverHandler {
        id: hover
        onPointChanged: {
            const step = root.width / (root.capacity - 1)
            const i = Math.round(point.position.x / step) - (root.capacity - root.values.length)
            root.hoverIndex = hovered && i >= 0 && i < root.values.length ? i : -1
        }
        onHoveredChanged: if (!hovered) root.hoverIndex = -1
    }

    onPaint: {
        const c = getContext("2d")
        c.reset()
        const w = width, h = height, n = capacity
        if (w < 2 || h < 2)
            return
        const step = w / (n - 1), off = (1 - phase) * step
        const base = h - 3, span = h - 9
        const len = values.length, start = n - len
        const X = i => (start + i) * step + off
        const Y = v => base - Math.min(1, v / ceiling) * span

        if (grid) {
            c.fillStyle = "#14FFFFFF"
            for (let x = 0; x < w; x += 6) {
                c.fillRect(x, Math.round(base - span / 2), 2, 1)
                c.fillRect(x, Math.round(base), 2, 1)
            }
        }

        const trace = pts => {
            c.moveTo(pts[0][0], pts[0][1])
            for (let k = 1; k < pts.length - 1; k++)
                c.quadraticCurveTo(pts[k][0], pts[k][1], (pts[k][0] + pts[k + 1][0]) / 2, (pts[k][1] + pts[k + 1][1]) / 2)
            if (pts.length > 1)
                c.lineTo(pts[pts.length - 1][0], pts[pts.length - 1][1])
        }
        const stroke = c.createLinearGradient(0, 0, w, 0)
        stroke.addColorStop(0, Theme.alpha(from, 0.55))
        stroke.addColorStop(1, to)
        const fill = c.createLinearGradient(0, base - span, 0, base)
        fill.addColorStop(0, Theme.alpha(to, 0.32))
        fill.addColorStop(1, Theme.alpha(from, 0))

        const lost = []
        let run = []
        const flush = () => {
            if (run.length > 1) {
                c.beginPath()
                trace(run)
                c.lineTo(run[run.length - 1][0], base)
                c.lineTo(run[0][0], base)
                c.closePath()
                c.fillStyle = fill
                c.fill()
                c.beginPath()
                trace(run)
                c.strokeStyle = stroke
                c.lineWidth = 2
                c.lineCap = "round"
                c.lineJoin = "round"
                c.stroke()
            } else if (run.length === 1) {
                c.beginPath()
                c.arc(run[0][0], run[0][1], 2, 0, 2 * Math.PI)
                c.fillStyle = to
                c.fill()
            }
            run = []
        }
        for (let i = 0; i < len; i++) {
            const v = values[i]
            if (v === null || v === undefined) {
                flush()
                lost.push(X(i))
            } else {
                run.push([X(i), Y(v)])
            }
        }
        flush()

        c.strokeStyle = Theme.alpha(lostColor, 0.85)
        c.lineWidth = 2
        c.lineCap = "round"
        for (const x of lost) {
            c.beginPath()
            c.moveTo(x, base)
            c.lineTo(x, base - span * 0.5)
            c.stroke()
        }

        // Head dot on the newest sample, or on the one under the pointer.
        const at = hoverIndex >= 0 ? hoverIndex : len - 1
        const v = values[at]
        if (len > 0 && v !== null && v !== undefined) {
            const x = Math.min(w - 4, X(at)), y = Y(v)
            if (hoverIndex >= 0) {
                c.fillStyle = "#26FFFFFF"
                c.fillRect(x, 0, 1, h)
            }
            c.beginPath()
            c.arc(x, y, 6, 0, 2 * Math.PI)
            c.fillStyle = Theme.alpha(to, 0.22)
            c.fill()
            c.beginPath()
            c.arc(x, y, 3, 0, 2 * Math.PI)
            c.fillStyle = "#FFFFFF"
            c.fill()
        }
    }
}
