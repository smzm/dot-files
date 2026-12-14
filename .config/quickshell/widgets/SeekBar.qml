import QtQuick
import ".."

// A thin progress bar with a knob that appears on hover. Click or drag to
// seek; the new position is sent once, when the button is released.
Item {
    id: root

    property real value: 0
    property real maximum: 0
    property bool seekable: true
    // A slimmer bar with a smaller knob, for the volume control.
    property bool compact: false
    readonly property alias hovered: mouse.containsMouse

    signal seeked(real to)
    // Emitted continuously while dragging (used by the volume slider).
    signal moved(real to)

    implicitHeight: compact ? 16 : 18

    readonly property bool dragging: mouse.pressed
    property real dragValue: 0

    readonly property real shown: dragging ? dragValue : value
    readonly property real fraction: maximum > 0
        ? Math.max(0, Math.min(1, shown / maximum)) : 0

    function valueAt(x) {
        return Math.max(0, Math.min(1, x / width)) * maximum
    }

    Rectangle {
        id: track
        anchors { left: parent.left; right: parent.right; verticalCenter: parent.verticalCenter }
        height: root.compact
            ? (mouse.containsMouse || root.dragging ? 4 : 3)
            : (mouse.containsMouse || root.dragging ? 6 : 4)
        radius: height / 2
        color: "#26FFFFFF"

        Behavior on height { NumberAnimation { duration: 100 } }

        Rectangle {
            width: parent.width * root.fraction
            height: parent.height
            radius: parent.radius
            color: Theme.text

            Behavior on width {
                enabled: !root.dragging
                NumberAnimation { duration: 200 }
            }
        }
    }

    Rectangle {
        visible: root.seekable && root.maximum > 0
        width: root.compact ? 9 : 12
        height: width
        radius: width / 2
        antialiasing: true
        color: "#FFFFFF"
        x: track.width * root.fraction - width / 2

        Behavior on x {
            enabled: !root.dragging
            NumberAnimation { duration: 200 }
        }
        anchors.verticalCenter: parent.verticalCenter
        opacity: mouse.containsMouse || root.dragging ? 1 : 0
        scale: root.dragging ? 1.15 : 1

        Behavior on opacity { NumberAnimation { duration: 120 } }
        Behavior on scale { NumberAnimation { duration: 90 } }
    }

    MouseArea {
        id: mouse
        anchors.fill: parent
        enabled: root.seekable && root.maximum > 0
        hoverEnabled: true
        cursorShape: enabled ? Qt.PointingHandCursor : Qt.ArrowCursor

        onPressed: m => {
            root.dragValue = root.valueAt(m.x)
            root.moved(root.dragValue)
        }
        onPositionChanged: m => {
            if (pressed) {
                root.dragValue = root.valueAt(m.x)
                root.moved(root.dragValue)
            }
        }
        onReleased: m => root.seeked(root.valueAt(m.x))
    }
}
