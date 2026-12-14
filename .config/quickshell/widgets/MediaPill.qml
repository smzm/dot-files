import QtQuick
import ".."

// The bar pill doubles as a compact system-volume meter and media trigger.
// Idle/paused: the colored bars grow with the output volume. Playing: those
// same bars animate as an equalizer. Hovering opens the player and reveals
// the exact system-volume percentage.
Rectangle {
    id: root

    readonly property alias hovered: mouse.containsMouse
    readonly property bool playing: MediaData.playing
    readonly property real normalizedVolume: MediaData.muted
        ? 0 : Math.max(0, Math.min(1, MediaData.volume))
    readonly property int volumePercent: Math.round(normalizedVolume * 100)
    readonly property real travel: 8
    readonly property bool showVolume: hovered || volumePulse

    property bool volumePulse: false
    property int direction: 1
    property real wheelRemainder: 0

    visible: !MediaData.hideWhenIdle || playing || showVolume
    // Reserve enough room for the widest readout (100%) at all times.
    // Keeping both dimensions fixed prevents hover from shifting nearby bar items.
    width: 48
    height: 26
    implicitWidth: 48
    implicitHeight: 26
    radius: height / 2
    color: hovered ? Theme.surfaceHover : Theme.surface
    clip: true

    Behavior on color { ColorAnimation { duration: 120 } }

    Connections {
        target: MediaData
        function onVolumeNudged(level, muted, dir) {
            root.direction = dir
            root.volumePulse = true
            hideVolume.restart()
        }
    }

    Timer {
        id: hideVolume
        interval: 1400
        onTriggered: root.volumePulse = false
    }

    // Keep the five bars visually balanced, with a cool-to-warm spectrum.
    // Their idle height tracks volume; playback swaps in a gently moving
    // envelope without changing the icon's overall silhouette.
    Item {
        anchors.fill: parent
        opacity: root.showVolume ? 0 : 1
        scale: root.showVolume ? 0.72 : 1
        y: root.showVolume ? -root.direction * root.travel : 0

        Behavior on opacity { NumberAnimation { duration: 170 } }
        Behavior on scale {
            NumberAnimation { duration: 200; easing.type: Easing.OutCubic }
        }
        Behavior on y {
            NumberAnimation { duration: 200; easing.type: Easing.OutCubic }
        }

        Row {
            anchors.centerIn: parent
            spacing: 2.4

            Repeater {
                model: [
                    { peak: 0.56, low: 0.22, high: 0.90, up: 390, down: 450, color: "#5AC8FA" },
                    { peak: 0.82, low: 0.34, high: 1.00, up: 320, down: 410, color: "#30D5C8" },
                    { peak: 1.00, low: 0.26, high: 0.88, up: 430, down: 350, color: "#34C759" },
                    { peak: 0.78, low: 0.38, high: 0.98, up: 350, down: 470, color: "#FFD60A" },
                    { peak: 0.52, low: 0.20, high: 0.82, up: 410, down: 390, color: "#FF9F0A" }
                ]

                delegate: Item {
                    id: slot
                    required property var modelData
                    property real animatedLevel: modelData.low
                    readonly property real idleHeight: 2.2 + 12.8 * root.normalizedVolume * modelData.peak
                    readonly property real playbackHeight: 2.2 + 12.8 * slot.animatedLevel

                    width: 3.2
                    height: 15

                    SequentialAnimation on animatedLevel {
                        running: root.playing && !root.showVolume
                        loops: Animation.Infinite
                        NumberAnimation {
                            to: slot.modelData.high
                            duration: slot.modelData.up
                            easing.type: Easing.InOutSine
                        }
                        NumberAnimation {
                            to: slot.modelData.low
                            duration: slot.modelData.down
                            easing.type: Easing.InOutSine
                        }
                    }

                    Rectangle {
                        width: parent.width
                        height: root.playing ? slot.playbackHeight : slot.idleHeight
                        anchors.bottom: parent.bottom
                        radius: width / 2
                        antialiasing: true
                        color: MediaData.muted ? "#75818D" : slot.modelData.color
                        opacity: root.playing ? 1
                            : root.normalizedVolume > 0.01 ? 1 : 0.42

                        Behavior on height {
                            enabled: !root.playing
                            NumberAnimation {
                                duration: 180
                                easing.type: Easing.OutCubic
                            }
                        }
                        Behavior on opacity { NumberAnimation { duration: 160 } }
                    }
                }
            }
        }
    }

    Text {
        anchors.fill: parent
        horizontalAlignment: Text.AlignHCenter
        verticalAlignment: Text.AlignVCenter
        text: root.volumePercent + "%"
        color: Theme.text
        font.family: Theme.font
        font.pixelSize: 11
        font.weight: Font.DemiBold
        opacity: root.showVolume ? 1 : 0
        scale: root.showVolume ? 1 : 0.72
        y: root.showVolume ? 0 : root.direction * root.travel
        renderType: Text.QtRendering

        Behavior on opacity { NumberAnimation { duration: 170 } }
        Behavior on scale {
            NumberAnimation { duration: 200; easing.type: Easing.OutCubic }
        }
        Behavior on y {
            NumberAnimation { duration: 200; easing.type: Easing.OutCubic }
        }
    }

    MouseArea {
        id: mouse
        anchors.fill: parent
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        acceptedButtons: Qt.LeftButton | Qt.MiddleButton

        onWheel: wheel => {
            const rawDelta = wheel.angleDelta.y !== 0
                ? wheel.angleDelta.y : wheel.pixelDelta.y * 3
            root.wheelRemainder += rawDelta
            const steps = Math.trunc(root.wheelRemainder / 120)
            if (steps !== 0) {
                root.wheelRemainder -= steps * 120
                MediaData.changeVolume(steps * 0.05)
            }
            wheel.accepted = true
        }

        onClicked: mouse => {
            if (mouse.button === Qt.MiddleButton)
                MediaData.next()
            else
                MediaData.toggle()
        }
    }
}
