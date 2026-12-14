import QtQuick
import QtQuick.Shapes
import ".."
import "Icons.js" as Icons

// Icons are drawn from SVG path data directly by Qt Quick Shapes. This keeps
// every glyph vector-based at its final display size instead of rasterizing
// an SVG into a small texture and tinting that texture afterward.
Item {
    id: root

    property string name: "note"
    property color color: Theme.text
    property real size: 18
    property real strokeWidth: 2

    readonly property var paths: Icons.defs[root.name] || ({})

    width: size
    height: size

    Shape {
        width: 24
        height: 24
        anchors.centerIn: parent
        scale: root.size / 24
        preferredRendererType: Shape.CurveRenderer

        // Outline icons: CurveRenderer provides native high-quality
        // anti-aliasing, including at fractional display scales.
        ShapePath {
            strokeColor: root.color
            strokeWidth: root.strokeWidth
            fillColor: "transparent"
            capStyle: ShapePath.RoundCap
            joinStyle: ShapePath.RoundJoin

            PathSvg { path: root.paths.stroke || "" }
        }

        // Solid details (play triangles, stop squares, and so on) are drawn
        // separately so their fill remains crisp and their tint stays exact.
        ShapePath {
            strokeColor: root.color
            strokeWidth: 0.8
            fillColor: root.color
            capStyle: ShapePath.RoundCap
            joinStyle: ShapePath.RoundJoin

            PathSvg { path: root.paths.fill || "" }
        }
    }
}
