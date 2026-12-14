import QtQuick
import QtMultimedia
import Quickshell.Widgets
import ".."

// Where the lyrics usually are: the video, in a rounded frame.
//   hover   the close button fades in
//   click   play or pause (a play mark pops in while paused)
Item {
    id: root

    // The surface MediaData's engine draws into
    readonly property alias output: video

    ClippingRectangle {
        anchors.fill: parent
        radius: 12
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

        // Click anywhere to play or pause
        MouseArea {
            anchors.fill: parent
            cursorShape: Qt.PointingHandCursor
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

        IconButton {
            anchors { top: parent.top; right: parent.right; topMargin: 8; rightMargin: 8 }
            size: 28
            iconSize: 14
            icon: "close"
            iconColor: "#FFFFFF"
            opacity: hover.hovered ? 1 : 0
            enabled: hover.hovered
            onClicked: MediaData.stopLocal()

            Behavior on opacity { NumberAnimation { duration: 180 } }
        }
    }

    HoverHandler { id: hover }
}
