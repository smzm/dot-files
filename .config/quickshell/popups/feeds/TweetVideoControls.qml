import QtQuick
import "../../common"

// Playback controls for a tweet video: play/pause, seek bar, elapsed and
// total time, volume, and fullscreen. Used both inline in the feed reader and
// on the fullscreen video surface, so both stay in sync through `controller`.
Item {
    id: root

    property var controller: null
    property bool fullscreenMode: false
    // Narrow inline cells drop the volume slider to keep the row usable.
    property bool compact: width < 300

    readonly property bool hasVideo: controller !== null && !controller.isGif
    readonly property bool playing: controller ? controller.playing : false
    readonly property real duration: controller ? controller.durationMs : 0
    readonly property real position: controller ? controller.positionMs : 0
    readonly property real volume: controller ? controller.volume : 1
    readonly property bool muted: controller ? controller.muted : false
    readonly property bool busy: seekBar.dragging || volumeBar.dragging

    implicitHeight: 72

    function fmt(ms) {
        const total = Math.max(0, Math.floor((Number(ms) || 0) / 1000))
        const h = Math.floor(total / 3600)
        const m = Math.floor((total % 3600) / 60)
        const s = total % 60
        if (h > 0)
            return h + ":" + (m < 10 ? "0" + m : m) + ":" + (s < 10 ? "0" + s : s)
        return m + ":" + (s < 10 ? "0" + s : s)
    }

    // Keep clicks on empty control space from reaching the video surface.
    MouseArea {
        anchors.fill: parent
        onWheel: wheel => { wheel.accepted = false }
    }

    Rectangle {
        anchors.fill: parent
        gradient: Gradient {
            GradientStop { position: 0; color: "#00000000" }
            GradientStop { position: 0.45; color: "#88000000" }
            GradientStop { position: 1; color: "#D9000000" }
        }
    }

    SeekBar {
        id: seekBar

        anchors {
            left: parent.left; right: parent.right
            top: parent.top; topMargin: 7
            leftMargin: 12; rightMargin: 12
        }
        value: root.position
        maximum: root.duration
        seekable: root.hasVideo && root.duration > 0
        wheelStep: 5000
        onSeeked: to => { if (root.controller) root.controller.seekTo(to) }
    }

    IconButton {
        id: playButton

        anchors { left: parent.left; leftMargin: 8; bottom: parent.bottom; bottomMargin: 4 }
        size: 28
        iconSize: 15
        icon: root.playing ? "pause" : "play"
        iconColor: "#FFFFFF"
        enabled: root.hasVideo
        onClicked: if (root.controller) root.controller.togglePlayback()
    }

    Text {
        id: timeLabel

        anchors { left: playButton.right; leftMargin: 6; verticalCenter: playButton.verticalCenter }
        text: root.fmt(seekBar.dragging ? seekBar.dragValue : root.position)
            + " / " + root.fmt(root.duration)
        color: "#FFFFFF"
        font.family: Theme.font
        font.pixelSize: (root.compact ? 9 : 10) * Theme.fontScale
    }

    IconButton {
        id: fullscreenButton

        anchors { right: parent.right; rightMargin: 6; verticalCenter: playButton.verticalCenter }
        size: 28
        iconSize: 15
        icon: root.fullscreenMode ? "fullscreenexit" : "fullscreen"
        iconColor: "#FFFFFF"
        enabled: root.hasVideo
        onClicked: if (root.controller) root.controller.toggleFullscreen()
    }

    IconButton {
        id: volumeButton

        anchors { right: fullscreenButton.left; rightMargin: 2; verticalCenter: playButton.verticalCenter }
        size: 28
        iconSize: 15
        icon: root.muted || root.volume <= 0.001 ? "volumemute"
            : root.volume < 0.55 ? "volumelow" : "volume"
        iconColor: "#FFFFFF"
        enabled: root.hasVideo
        onClicked: if (root.controller) root.controller.toggleMute()
    }

    // Wheel over the speaker adjusts the volume without stealing clicks.
    MouseArea {
        anchors.fill: volumeButton
        acceptedButtons: Qt.NoButton
        onWheel: wheel => {
            if (!root.controller)
                return
            root.controller.setVolume(root.volume + (wheel.angleDelta.y > 0 ? 0.05 : -0.05))
            wheel.accepted = true
        }
    }

    SeekBar {
        id: volumeBar

        visible: !root.compact
        anchors {
            right: volumeButton.left; rightMargin: 4
            verticalCenter: playButton.verticalCenter
        }
        width: Math.min(96, Math.max(48, root.width * 0.22))
        compact: true
        value: root.muted ? 0 : root.volume * 100
        maximum: 100
        seekable: root.hasVideo
        onMoved: to => { if (root.controller) root.controller.setVolume(to / 100) }
        onSeeked: to => { if (root.controller) root.controller.setVolume(to / 100) }
    }
}
