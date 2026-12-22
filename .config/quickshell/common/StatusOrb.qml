import QtQuick
import QtQuick.Shapes

// The connection's health as one glowing disc. Colour follows the level
// (0 calm, 1 degraded, 2 bad), two soft rings pulse outward while it is
// healthy, and an arc spins while something is being changed.
Item {
    id: root

    property string icon: "wifi"
    // The glyphs this orb can morph between; the card lists its own.
    property var icons: ["ethernet", "wifi", "wifi2", "wifi1", "wifioff"]
    property int level: 0
    property bool off: false
    property bool busy: false
    property bool running: true

    property color c0: off ? "#48484C" : Theme.tint(level, 0)
    property color c1: off ? "#2E2E32" : Theme.tint(level, 1)

    width: 36
    height: 36

    Behavior on c0 { ColorAnimation { duration: 500 } }
    Behavior on c1 { ColorAnimation { duration: 500 } }

    // The two soft rings expand slowly. Stepping their shared phase at 20 Hz
    // instead of animating each frame looks the same for such a slow pulse and
    // cuts how often the card's scene graph has to redraw.
    property real phase: 0

    Timer {
        interval: 50
        repeat: true
        running: root.running && !root.off && !root.busy
        onTriggered: root.phase = (root.phase + 50 / 2600) % 1
    }

    Repeater {
        model: 2
        Rectangle {
            required property int index
            // Ease-out expansion, matching the original OutQuad timing.
            readonly property real t: {
                const p = (root.phase + index * 0.5) % 1
                return 1 - (1 - p) * (1 - p)
            }
            anchors.centerIn: parent
            width: root.width + t * 22
            height: width
            radius: width / 2
            color: "transparent"
            border.width: 1.5
            border.color: Theme.alpha(root.c1, 0.5 * (1 - t))
            visible: !root.off && root.running
        }
    }

    Rectangle {
        anchors.fill: parent
        radius: width / 2
        antialiasing: true
        gradient: Gradient {
            orientation: Gradient.Vertical
            GradientStop { position: 0; color: root.c0 }
            GradientStop { position: 1; color: root.c1 }
        }
    }
    // Glassy highlight on the upper half
    Rectangle {
        x: 4; y: 2
        width: parent.width - 8
        height: parent.height / 2 - 2
        radius: height
        gradient: Gradient {
            GradientStop { position: 0; color: "#38FFFFFF" }
            GradientStop { position: 1; color: "#00FFFFFF" }
        }
    }

    Repeater {
        model: root.icons
        delegate: Icon {
            required property string modelData
            readonly property bool on: root.icon === modelData
            anchors.centerIn: parent
            name: modelData
            size: 18
            strokeWidth: 2.2
            color: "#FFFFFF"
            opacity: on ? 1 : 0
            scale: on ? 1 : 0.6
            visible: opacity > 0.01
            Behavior on opacity { NumberAnimation { duration: 220 } }
            Behavior on scale { NumberAnimation { duration: 320; easing.type: Easing.OutBack } }
        }
    }

    Shape {
        anchors.centerIn: parent
        width: parent.width + 8
        height: parent.height + 8
        opacity: root.busy ? 1 : 0
        visible: opacity > 0.01
        preferredRendererType: Shape.CurveRenderer
        Behavior on opacity { NumberAnimation { duration: 200 } }
        ShapePath {
            strokeColor: Theme.alpha(root.c0, 0.95)
            strokeWidth: 2
            fillColor: "transparent"
            capStyle: ShapePath.RoundCap
            PathAngleArc {
                centerX: (root.width + 8) / 2; centerY: (root.height + 8) / 2
                radiusX: root.width / 2 + 2; radiusY: root.height / 2 + 2
                startAngle: -90; sweepAngle: 100
            }
        }
        RotationAnimation on rotation {
            from: 0; to: 360
            duration: 900
            loops: Animation.Infinite
            running: root.busy && root.running
        }
    }
}
