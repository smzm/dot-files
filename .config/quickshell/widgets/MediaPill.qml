import QtQuick
import ".."

// The media/volume pill in the bar. During playback it shows equalizer bars;
// while paused or idle it shows the system speaker. Hovering opens the popup
// and temporarily replaces the glyph with the system output percentage.
Rectangle {
    id: root

    readonly property alias hovered: mouse.containsMouse
    readonly property bool playing: MediaData.playing
    readonly property bool active: MediaData.playing

    property bool volumePulse: false
    property int direction: 1
    readonly property bool showVolume: hovered || volumePulse
    readonly property int volumePercent: Math.round((MediaData.muted ? 0 : MediaData.volume) * 100)
    readonly property real travel: 8

    visible: !MediaData.hideWhenIdle || active || showVolume
    implicitWidth: showVolume ? 48 : 34
    implicitHeight: 26
    radius: height / 2
    color: hovered ? Theme.surfaceHover : Theme.surface
    clip: true

    Behavior on implicitWidth { NumberAnimation { duration: 220; easing.type: Easing.OutCubic } }
    Behavior on color { ColorAnimation { duration: 120 } }

    readonly property color tint: playing ? Theme.accent
        : active ? Theme.textMuted
        : MediaData.muted ? Theme.textMuted
        : MediaData.volume < 0.35 ? Theme.textMuted : Theme.text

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

    Item {
        anchors.fill: parent

        opacity: root.showVolume ? 0 : 1
        scale: root.showVolume ? 0.7 : 1
        y: root.showVolume ? -root.direction * root.travel : 0

        Behavior on opacity { NumberAnimation { duration: 170 } }
        Behavior on scale { NumberAnimation { duration: 200; easing.type: Easing.OutCubic } }
        Behavior on y { NumberAnimation { duration: 200; easing.type: Easing.OutCubic } }

        Row {
            anchors.centerIn: parent
            spacing: 2.5
            visible: root.active

            Repeater {
                model: [
                    { idle: 0.30, lo: 0.25, hi: 0.95, up: 380, down: 460 },
                    { idle: 0.55, lo: 0.35, hi: 1.00, up: 310, down: 400 },
                    { idle: 0.40, lo: 0.20, hi: 0.80, up: 440, down: 340 },
                    { idle: 0.22, lo: 0.30, hi: 0.90, up: 350, down: 500 }
                ]
                delegate: Item {
                    id: slot
                    required property var modelData
                    property real level: modelData.lo
                    width: 3
                    height: 14

                    SequentialAnimation on level {
                        running: root.playing && !root.showVolume
                        loops: Animation.Infinite
                        NumberAnimation { to: slot.modelData.hi; duration: slot.modelData.up; easing.type: Easing.InOutSine }
                        NumberAnimation { to: slot.modelData.lo; duration: slot.modelData.down; easing.type: Easing.InOutSine }
                    }

                    Rectangle {
                        width: parent.width
                        height: Math.max(3, parent.height * (root.playing ? slot.level : slot.modelData.idle))
                        anchors.bottom: parent.bottom
                        radius: width / 2
                        antialiasing: true
                        color: root.tint
                        Behavior on height {
                            enabled: !root.playing
                            NumberAnimation { duration: 220; easing.type: Easing.OutCubic }
                        }
                    }
                }
            }
        }

        // Idle state is a system volume indicator, not a generic media glyph.
        Icon {
            anchors.centerIn: parent
            name: MediaData.muted ? "volumemute"
                : MediaData.volume < 0.35 ? "volumelow" : "volume"
            size: 19
            color: root.tint
            visible: !root.active
            opacity: root.showVolume ? 0 : 1
            scale: root.showVolume ? 0.72 : 1
            Behavior on opacity { NumberAnimation { duration: 170 } }
            Behavior on scale { NumberAnimation { duration: 200; easing.type: Easing.OutCubic } }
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
        scale: root.showVolume ? 1 : 0.7
        y: root.showVolume ? 0 : root.direction * root.travel
        Behavior on opacity { NumberAnimation { duration: 170 } }
        Behavior on scale { NumberAnimation { duration: 200; easing.type: Easing.OutCubic } }
        Behavior on y { NumberAnimation { duration: 200; easing.type: Easing.OutCubic } }
    }

    property real wheelRemainder: 0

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
