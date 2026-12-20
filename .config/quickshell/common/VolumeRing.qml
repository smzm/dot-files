import QtQuick
import QtQuick.Shapes

// Circular volume control: the speaker sits inside a progress ring. The active
// arc thickens as volume rises. Click or drag the ring, or scroll anywhere on
// the control; the speaker mutes.
Item {
    id: volume

    property real value: 0
    property bool muted: false

    signal setRequested(real v)
    signal stepRequested(real delta)
    signal muteRequested()

    width: 40
    height: 40

    readonly property real level: volume.muted
        ? 0 : Math.max(0, Math.min(1, volume.value))
    readonly property bool hovered: muteButton.hovered || ringInput.containsMouse
    property real wheelRemainder: 0

    function setFromPoint(px, py) {
        const dx = px - width / 2
        const dy = py - height / 2
        const radius = Math.sqrt(dx * dx + dy * dy)
        // Only the visible ring is a volume target. The central
        // speaker remains a dedicated mute/unmute button.
        if (radius < 13 || radius > 20)
            return

        const angle = Math.atan2(dy, dx) * 180 / Math.PI
        const fraction = ((angle + 90 + 360) % 360) / 360
        volume.setRequested(Math.max(0, Math.min(1, fraction)))
    }

    Shape {
        id: volumeRing
        anchors.fill: parent
        antialiasing: true
        // CurveRenderer keeps circular strokes mathematically
        // curved and supplies native high-quality antialiasing.
        preferredRendererType: Shape.CurveRenderer

        // Quiet full-circle track behind the active volume arc.
        ShapePath {
            strokeColor: "#38FFFFFF"
            strokeWidth: 2.2
            fillColor: "transparent"
            capStyle: ShapePath.RoundCap

            PathAngleArc {
                centerX: 20; centerY: 20
                radiusX: 16.2; radiusY: 16.2
                startAngle: -90
                sweepAngle: 360
            }
        }

        // A colored, rounded arc that grows clockwise from 12 o'clock.
        ShapePath {
            id: activeVolumePath
            strokeWidth: volume.level > 0.001 ? 2.8 + volume.level * 1.5 : 0
            strokeColor: "#FFFFFFFF"
            fillColor: "transparent"
            capStyle: ShapePath.RoundCap

            Behavior on strokeWidth {
                NumberAnimation {
                    duration: 150
                    easing.type: Easing.OutCubic
                }
            }

            PathAngleArc {
                id: activeVolumeArc
                centerX: 20; centerY: 20
                radiusX: 16.2; radiusY: 16.2
                startAngle: -90
                sweepAngle: 360 * volume.level

                Behavior on sweepAngle {
                    NumberAnimation {
                        duration: 150
                        easing.type: Easing.OutCubic
                    }
                }
            }
        }
    }

    // Clicking or dragging the ring directly adjusts volume.
    // The speaker button above it retains its independent mute action.
    MouseArea {
        id: ringInput
        anchors.fill: parent
        z: 1
        hoverEnabled: true
        acceptedButtons: Qt.LeftButton
        cursorShape: Qt.PointingHandCursor
        preventStealing: true

        onPressed: mouse => volume.setFromPoint(mouse.x, mouse.y)
        onPositionChanged: mouse => {
            if (pressed)
                volume.setFromPoint(mouse.x, mouse.y)
        }
        onReleased: mouse => volume.setFromPoint(mouse.x, mouse.y)
    }

    IconButton {
        id: muteButton
        anchors.centerIn: parent
        z: 2
        size: 25
        iconSize: 14
        iconColor: volume.muted ? Theme.textMuted : Theme.text
        icon: volume.muted || volume.value <= 0 ? "volumemute"
            : volume.value < 0.5 ? "volumelow" : "volume"
        onClicked: volume.muteRequested()
    }

    // Keep wheel volume control available over the whole circular
    // control without stealing clicks from the ring or mute button.
    MouseArea {
        anchors.fill: parent
        z: 10
        acceptedButtons: Qt.NoButton
        hoverEnabled: false
        scrollGestureEnabled: true

        onWheel: wheel => {
            const angle = wheel.angleDelta ? wheel.angleDelta.y : 0
            const pixels = wheel.pixelDelta ? wheel.pixelDelta.y : 0
            const rawDelta = angle !== 0 ? angle : pixels * 8
            if (rawDelta === 0) {
                wheel.accepted = false
                return
            }

            volume.wheelRemainder += rawDelta
            const steps = Math.trunc(volume.wheelRemainder / 120)
            if (steps !== 0) {
                volume.wheelRemainder -= steps * 120
                // Wheel up (positive) raises the volume, wheel down lowers it.
                volume.stepRequested(steps * 0.05)
            }
            wheel.accepted = true
        }
    }
}
