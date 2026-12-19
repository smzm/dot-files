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
    // Optional wheel adjustment. A value of zero keeps the slider unchanged.
    // One wheel notch changes the value by this amount.
    property real wheelStep: 0
    property real wheelRemainder: 0
    property real wheelTarget: 0
    property bool wheelTargetValid: false
    // Chapter start times and titles, for labeled hover markers.
    property var chapters: []
    // Kept for the volume slider and older callers that only have times.
    property var marks: []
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

    function handleWheel(wheel) {
        if (!root.seekable || root.maximum <= 0 || root.wheelStep <= 0) {
            wheel.accepted = false
            return
        }

        // Mouse wheels normally report 120-unit angle deltas. Touchpads often
        // report smaller pixel deltas, so normalize those into the same scale.
        const angle = wheel.angleDelta ? wheel.angleDelta.y : 0
        const pixels = wheel.pixelDelta ? wheel.pixelDelta.y : 0
        const rawDelta = angle !== 0 ? angle : pixels * 8
        if (rawDelta === 0) {
            wheel.accepted = false
            return
        }

        root.wheelRemainder += rawDelta
        const steps = Math.trunc(root.wheelRemainder / 120)
        if (steps !== 0) {
            root.wheelRemainder -= steps * 120
            const base = root.wheelTargetValid ? root.wheelTarget : root.value
            // Qt: wheel-up is positive, wheel-down is negative. Down increases.
            const next = Math.max(0, Math.min(root.maximum,
                base - steps * root.wheelStep))
            root.wheelTarget = next
            root.wheelTargetValid = true
            if (Math.abs(next - base) > 0.000001)
                root.seeked(next)
            wheelTargetReset.restart()
        }
        wheel.accepted = true
    }

    Timer {
        id: wheelTargetReset
        interval: 250
        repeat: false
        onTriggered: root.wheelTargetValid = false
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

        // One cut where each chapter begins. The larger invisible hover
        // target makes the marker practical to point at without disturbing
        // the seek bar's click handling.
        Repeater {
            model: root.maximum > 0
                ? (root.chapters.length > 0 ? root.chapters
                    : root.marks.map(v => ({ start: v, title: "" }))) : []

            delegate: Item {
                id: chapterMark
                required property var modelData

                readonly property bool inRange: modelData.start > 0.5
                    && modelData.start < root.maximum - 0.5
                readonly property real markerX: track.width
                    * Math.min(1, modelData.start / root.maximum)

                visible: inRange
                x: markerX - width / 2
                y: -36
                width: 14
                height: root.height + 36
                z: 2

                Rectangle {
                    x: (parent.width - width) / 2
                    y: 36 + (track.height - height) / 2
                    width: 2
                    height: track.height
                    color: "#B3000000"
                }

                // The hover region extends above the line to cover the
                // tooltip too, so it does not disappear while being read.
                HoverHandler { id: markerHover }

                Rectangle {
                    visible: markerHover.hovered && chapterMark.modelData.title !== ""
                    x: Math.max(0, Math.min(root.width - width,
                        chapterMark.markerX - width / 2)) - chapterMark.x
                    y: 0
                    width: Math.min(root.width - 12, markerLabel.implicitWidth + 18)
                    height: markerLabel.implicitHeight + 10
                    radius: 7
                    color: "#E61C1C1E"
                    border.width: 1
                    border.color: "#40FFFFFF"

                    Text {
                        id: markerLabel
                        anchors.centerIn: parent
                        width: parent.width - 14
                        text: chapterMark.modelData.title
                        color: "#FFFFFF"
                        font.family: Theme.font
                        font.pixelSize: 10 * Theme.fontScale
                        elide: Text.ElideRight
                        horizontalAlignment: Text.AlignHCenter
                        wrapMode: Text.NoWrap
                    }
                }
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
        // Keep the original click/drag layer behind the chapter-marker
        // hover targets. Wheel input is handled by the separate overlay below.
        z: -1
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
        onReleased: m => {
            root.wheelTargetValid = false
            root.seeked(root.valueAt(m.x))
        }
    }

    // Wheel-only overlay: no accepted buttons and no hover handling, so the
    // original drag target and chapter-marker HoverHandlers remain untouched.
    MouseArea {
        anchors.fill: parent
        z: 3
        acceptedButtons: Qt.NoButton
        hoverEnabled: false
        scrollGestureEnabled: true
        enabled: root.seekable && root.maximum > 0 && root.wheelStep > 0
        onWheel: wheel => root.handleWheel(wheel)
    }
}
