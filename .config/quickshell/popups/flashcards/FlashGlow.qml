import QtQuick
import QtQuick.Shapes
import "../../common"

// A soft radial glow that is drawn inside a rounded rectangle, so it follows
// the corners of the panel it lights instead of spilling over them. Stack two
// or three of these on a linear gradient for a modern, mesh-like background.
Shape {
    id: root

    // Corner radius of the panel being lit.
    property real cornerRadius: 18
    // Where the glow is centred, and how far it reaches.
    property real cx: width / 2
    property real cy: height / 2
    property real reach: 160
    property color tone: "#FFFFFF"
    // Opacity at the centre; it fades to nothing at `reach`.
    property real strength: 0.4

    readonly property string outline: {
        const w = width, h = height, r = Math.max(0, Math.min(cornerRadius, w / 2, h / 2))
        return "M " + r + " 0 H " + (w - r)
            + " A " + r + " " + r + " 0 0 1 " + w + " " + r
            + " V " + (h - r)
            + " A " + r + " " + r + " 0 0 1 " + (w - r) + " " + h
            + " H " + r
            + " A " + r + " " + r + " 0 0 1 0 " + (h - r)
            + " V " + r
            + " A " + r + " " + r + " 0 0 1 " + r + " 0 Z"
    }

    layer.enabled: true
    layer.samples: 4

    ShapePath {
        strokeColor: "transparent"
        strokeWidth: -1
        fillGradient: RadialGradient {
            centerX: root.cx
            centerY: root.cy
            centerRadius: root.reach
            focalX: root.cx
            focalY: root.cy
            GradientStop { position: 0; color: Theme.alpha(root.tone, root.strength) }
            GradientStop { position: 0.5; color: Theme.alpha(root.tone, root.strength * 0.35) }
            GradientStop { position: 1; color: Theme.alpha(root.tone, 0) }
        }
        PathSvg { path: root.outline }
    }
}
