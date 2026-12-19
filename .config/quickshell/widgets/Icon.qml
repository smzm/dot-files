import QtQuick
import QtQuick.Shapes
import ".."
import "Icons.js" as Icons

// Icons are drawn from SVG path data directly by Qt Quick Shapes. This keeps
// every glyph vector-based at its final display size instead of rasterizing
// an SVG into a small texture and tinting that texture afterward.
//
// Quality notes:
//  - `strokeWidth` is the weight on the 24-unit design grid (2 = native). A
//    plain scale would give a 1.33 px line at 16 px and a 1.17 px line at
//    14 px, which smears across two pixel rows. The on-screen stroke is
//    instead snapped to a half device pixel (never below one), so small icons
//    keep a crisp, consistent weight and large ones keep the designed one.
//  - Dots are tiny filled circles, not zero-length round-capped lines, which
//    some renderers drop.
//  - If the curve renderer is unavailable, the shape falls back to a
//    4x multisampled layer so edges stay smooth instead of jagged.
Item {
    id: root

    property string name: "note"
    property color color: Theme.text
    property real size: 18
    property real strokeWidth: 2
    // Turn off to draw the exact designed weight with no pixel snapping.
    property bool snapStroke: true

    // A hover or state change eases the colour; it never snaps (a snap reads
    // as a blink on small glyphs).
    Behavior on color { ColorAnimation { duration: 110; easing.type: Easing.OutCubic } }

    readonly property var paths: Icons.defs[root.name] || ({})

    readonly property real dpr: Math.max(1, Screen.devicePixelRatio || 1)
    readonly property real unitsToPx: size / 24
    // On-screen stroke in logical px, snapped to half device pixels.
    readonly property real snappedPx: Math.max(1, Math.round(strokeWidth * unitsToPx * dpr * 2) / 2) / dpr
    // The same stroke back in design-grid units (the Shape is drawn at 24x24).
    readonly property real gridStroke: snapStroke && unitsToPx > 0
        ? snappedPx / unitsToPx : strokeWidth

    width: size
    height: size
    antialiasing: true

    Shape {
        id: shape

        width: 24
        height: 24
        x: Math.round((root.width - width) / 2 * root.dpr) / root.dpr
        y: Math.round((root.height - height) / 2 * root.dpr) / root.dpr
        scale: root.unitsToPx
        antialiasing: true
        preferredRendererType: Shape.CurveRenderer

        // Analytic anti-aliasing comes with the curve renderer; any other
        // renderer gets multisampling instead.
        layer.enabled: shape.rendererType !== Shape.CurveRenderer
            && shape.rendererType !== Shape.UnknownRenderer
        layer.samples: 4
        layer.smooth: true

        // Outline icons.
        ShapePath {
            strokeColor: root.color
            strokeWidth: root.gridStroke
            fillColor: "transparent"
            capStyle: ShapePath.RoundCap
            joinStyle: ShapePath.RoundJoin
            miterLimit: 2

            PathSvg { path: root.paths.stroke || "" }
        }

        // Solid details (play triangles, stop squares, dots). The thin edge
        // rounds the corners and follows the stroke weight, so solid parts
        // never look heavier or lighter than the lines next to them.
        ShapePath {
            strokeColor: root.color
            strokeWidth: root.gridStroke * 0.4
            fillColor: root.color
            fillRule: ShapePath.WindingFill
            capStyle: ShapePath.RoundCap
            joinStyle: ShapePath.RoundJoin

            PathSvg { path: root.paths.fill || "" }
        }
    }
}
