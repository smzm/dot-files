import QtQuick
import QtQuick.Shapes

// A spinning arc drawn around a button while something is getting ready.
Shape {
    id: root

    property bool running: false

    visible: running
    preferredRendererType: Shape.CurveRenderer

    ShapePath {
        strokeColor: Theme.accent
        strokeWidth: 2.4
        fillColor: "transparent"
        capStyle: ShapePath.RoundCap

        PathAngleArc {
            centerX: root.width / 2
            centerY: root.height / 2
            radiusX: root.width / 2 - 1.5
            radiusY: root.height / 2 - 1.5
            startAngle: -90
            sweepAngle: 100
        }
    }

    RotationAnimation on rotation {
        from: 0
        to: 360
        duration: 900
        loops: Animation.Infinite
        running: root.running
    }
}
