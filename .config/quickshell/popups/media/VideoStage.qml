import QtQuick
import QtMultimedia
import Quickshell.Widgets
import "../../common"

// Where the lyrics usually are: the video, in a rounded frame.
//   hover   the close button and the control bar fade in
//   click   play or pause (a play mark pops in while paused)
Item {
    id: root

    property bool fullscreenMode: false
    property string screenName: ""

    // The surface MediaData's engine draws into
    readonly property alias output: video

    focus: fullscreenMode
    Keys.onEscapePressed: if (fullscreenMode) MediaData.exitVideoFullscreen()

    // One mouse-wheel notch (120 angle units), or roughly 40 touchpad
    // pixels, moves playback by five seconds. The gesture is handled by the
    // video MouseArea below so it cannot be intercepted by that overlay.
    // Negative/down scroll seeks forward; positive/up scroll seeks backward.
    readonly property real wheelSeekStep: 5

    ClippingRectangle {
        anchors.fill: parent
        radius: root.fullscreenMode ? 0 : 12
        color: "#000000"

        VideoOutput {
            id: video
            anchors.fill: parent
            fillMode: VideoOutput.PreserveAspectFit
        }

        // Top shade and close button, only while hovering
        Rectangle {
            anchors { left: parent.left; right: parent.right; top: parent.top }
            height: 54
            opacity: hover.hovered ? 1 : 0
            gradient: Gradient {
                GradientStop { position: 0; color: "#99000000" }
                GradientStop { position: 1; color: "#00000000" }
            }

            Behavior on opacity { NumberAnimation { duration: 180 } }
        }

        // Keep the active chapter visible in fullscreen. The seek-bar
        // markers still show their individual titles on hover; this label
        // identifies the chapter currently playing even when the controls
        // have faded away.
        Rectangle {
            id: currentChapterBadge
            visible: root.fullscreenMode && MediaData.chapter !== null
                && MediaData.chapter.title !== ""
            anchors {
                left: parent.left
                top: parent.top
                leftMargin: 16
                topMargin: 16
            }
            width: Math.min(Math.max(120, currentChapterLabel.implicitWidth + 24),
                Math.max(120, parent.width * 0.55))
            height: 36
            radius: 9
            color: "#B3000000"
            border.width: 1
            border.color: "#40FFFFFF"
            z: 5

            Text {
                id: currentChapterLabel
                anchors {
                    fill: parent
                    leftMargin: 12
                    rightMargin: 12
                }
                verticalAlignment: Text.AlignVCenter
                text: MediaData.chapter ? MediaData.chapter.title : ""
                color: "#FFFFFF"
                font.family: Theme.font
                font.pixelSize: 13 * Theme.fontScale
                elide: Text.ElideRight
                wrapMode: Text.NoWrap
            }
        }

        // Click anywhere to play or pause
        MouseArea {
            anchors.fill: parent
            cursorShape: Qt.PointingHandCursor

            // Handle wheel input on the same surface that receives the video
            // click/pause gesture. A separate WheelHandler can miss this event
            // because this MouseArea covers the VideoOutput.
            onWheel: wheel => {
                if (!MediaData.videoOn || !MediaData.canSeek || MediaData.length <= 0) {
                    wheel.accepted = false
                    return
                }

                const angleDelta = wheel.angleDelta.y
                const pixelDelta = wheel.pixelDelta.y
                const scrollUnits = angleDelta !== 0
                    ? angleDelta / 120
                    : pixelDelta / 40

                if (scrollUnits === 0) {
                    wheel.accepted = false
                    return
                }

                MediaData.seekTo(MediaData.position - scrollUnits * root.wheelSeekStep)
                wheel.accepted = true
            }

            onClicked: MediaData.toggle()
        }

        // Pause mark
        Rectangle {
            anchors.centerIn: parent
            width: 58
            height: 58
            radius: 29
            color: "#99000000"
            opacity: MediaData.videoOn && !MediaData.playing && MediaData.position > 0 ? 1 : 0
            scale: opacity > 0.5 ? 1 : 0.7

            Behavior on opacity { NumberAnimation { duration: 180 } }
            Behavior on scale { NumberAnimation { duration: 220; easing.type: Easing.OutBack } }

            Icon {
                anchors.centerIn: parent
                name: "play"
                size: 24
                color: "#FFFFFF"
            }
        }

        // Subtitles, above the control bar while that is showing
        Item {
            id: cue

            visible: MediaData.subIndex >= 0 && MediaData.cueText !== ""
            anchors {
                left: parent.left; right: parent.right; bottom: parent.bottom
                leftMargin: 16; rightMargin: 16
                bottomMargin: bar.shown ? 62 : 14
            }
            height: cueLabel.contentHeight + 12

            Behavior on anchors.bottomMargin { NumberAnimation { duration: 180 } }

            Rectangle {
                anchors.centerIn: parent
                width: cueLabel.contentWidth + 20
                height: parent.height
                radius: 8
                color: "#B3000000"
            }

            Text {
                id: cueLabel
                anchors.centerIn: parent
                width: parent.width - 20
                horizontalAlignment: Text.AlignHCenter
                wrapMode: Text.Wrap
                text: MediaData.cueText
                color: "#FFFFFF"
                font.family: MediaData.fontFor(text)
                font.pixelSize: 14 * Theme.fontScale
            }
        }

        // Control bar: play or pause, time, seek. Stays while paused.
        Rectangle {
            id: bar

            readonly property bool shown: hover.hovered || seekBar.dragging || !MediaData.playing

            anchors { left: parent.left; right: parent.right; bottom: parent.bottom }
            height: 56
            opacity: shown ? 1 : 0
            visible: opacity > 0.01
            gradient: Gradient {
                GradientStop { position: 0; color: "#00000000" }
                GradientStop { position: 1; color: "#CC000000" }
            }

            Behavior on opacity { NumberAnimation { duration: 180 } }

            // A click between the controls must not pause the video
            MouseArea { anchors { fill: parent; topMargin: 18 } }

            IconButton {
                id: playButton
                anchors { left: parent.left; leftMargin: 6; bottom: parent.bottom; bottomMargin: 4 }
                size: 30
                iconSize: 16
                icon: MediaData.playing ? "pause" : "play"
                iconColor: "#FFFFFF"
                onClicked: MediaData.toggle()
            }
            Text {
                id: elapsed
                anchors { left: playButton.right; leftMargin: 6; verticalCenter: playButton.verticalCenter }
                text: MediaData.fmtTime(seekBar.shown)
                color: "#FFFFFF"
                font.family: Theme.font
                font.pixelSize: 11 * Theme.fontScale
            }
            SeekBar {
                id: seekBar
                anchors { left: elapsed.right; leftMargin: 10; right: total.left; rightMargin: 10
                          verticalCenter: playButton.verticalCenter }
                value: MediaData.position
                maximum: MediaData.length
                chapters: MediaData.chapters
                marks: MediaData.chapterStarts
                seekable: MediaData.canSeek
                onSeeked: to => MediaData.seekTo(to)
            }
            Text {
                id: total
                anchors {
                    right: ccButton.visible ? ccButton.left : fullscreenButton.left
                    rightMargin: ccButton.visible ? 2 : 12
                    verticalCenter: playButton.verticalCenter
                }
                text: MediaData.showRemainingTime
                    ? "-" + MediaData.fmtTime(Math.max(0, MediaData.length - seekBar.shown))
                    : MediaData.fmtTime(MediaData.length)
                color: "#FFFFFF"
                font.family: Theme.font
                font.pixelSize: 11 * Theme.fontScale

                HoverHandler { cursorShape: Qt.PointingHandCursor }
                TapHandler {
                    onTapped: MediaData.showRemainingTime = !MediaData.showRemainingTime
                }
            }

            // Subtitle visibility and fullscreen controls
            IconButton {
                id: fullscreenButton
                visible: MediaData.videoOn
                anchors { right: parent.right; rightMargin: 6; verticalCenter: playButton.verticalCenter }
                size: 30
                iconSize: 16
                icon: root.fullscreenMode ? "fullscreenexit" : "fullscreen"
                iconColor: "#FFFFFF"
                onClicked: MediaData.toggleVideoFullscreen(root.screenName)
            }

            // Show or hide the selected subtitle track without losing its
            // language choice. Languages are selected in the Subtitles pane.
            IconButton {
                id: ccButton
                visible: MediaData.subTracks.length > 0
                anchors { right: fullscreenButton.left; rightMargin: 2; verticalCenter: playButton.verticalCenter }
                size: 30
                iconSize: 17
                icon: "cc"
                iconColor: MediaData.subIndex >= 0 && MediaData.subtitlesVisible
                    ? Theme.accent : "#FFFFFF"
                onClicked: MediaData.toggleSubtitlesVisibility()
            }
        }

        IconButton {
            anchors { top: parent.top; right: parent.right; topMargin: 8; rightMargin: 8 }
            size: 28
            iconSize: 14
            icon: "close"
            iconColor: "#FFFFFF"
            opacity: hover.hovered ? 1 : 0
            enabled: hover.hovered
            onClicked: root.fullscreenMode
                ? MediaData.exitVideoFullscreen() : MediaData.stopLocal()

            Behavior on opacity { NumberAnimation { duration: 180 } }
        }
    }

    HoverHandler { id: hover }
}
