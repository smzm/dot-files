import Quickshell
import Quickshell.Wayland
import QtQuick
import QtMultimedia

// Full-screen surface for a tweet video. The player stays in the feed reader
// and moves its VideoOutput here while this window is visible.
PanelWindow {
    id: root

    required property var modelData
    screen: modelData

    readonly property var controller: FeedData.videoController
    readonly property bool requested: FeedData.videoFullscreen
        && (FeedData.videoFullscreenScreen === modelData.name
            || (FeedData.videoFullscreenScreen === ""
                && modelData === Quickshell.screens[0]))
        && controller !== null

    anchors {
        left: true
        right: true
        top: true
        bottom: true
    }

    visible: requested
    color: "#000000"
    exclusionMode: ExclusionMode.Ignore

    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.namespace: "quickshell-feed-video"
    WlrLayershell.keyboardFocus: visible
        ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None

    function claimSurface() {
        if (root.visible && root.requested)
            FeedData.videoSurface = videoOut
    }

    onVisibleChanged: {
        if (visible)
            Qt.callLater(claimSurface)
        else if (FeedData.videoSurface === videoOut)
            FeedData.videoSurface = null
    }

    onRequestedChanged: {
        if (requested)
            Qt.callLater(claimSurface)
        else if (FeedData.videoSurface === videoOut)
            FeedData.videoSurface = null
    }

    onControllerChanged: {
        if (requested)
            Qt.callLater(claimSurface)
    }

    Component.onCompleted: {
        if (requested)
            Qt.callLater(claimSurface)
    }

    FocusScope {
        id: stage

        anchors.fill: parent
        focus: true

        Keys.onEscapePressed: event => {
            if (root.requested) {
                FeedData.exitTweetVideoFullscreen()
                event.accepted = true
            }
        }
        Keys.onSpacePressed: event => {
            if (root.requested && root.controller) {
                root.controller.togglePlayback()
                event.accepted = true
            }
        }
        Keys.onLeftPressed: event => {
            if (root.requested && root.controller) {
                root.controller.seekTo(root.controller.positionMs - 5000)
                event.accepted = true
            }
        }
        Keys.onRightPressed: event => {
            if (root.requested && root.controller) {
                root.controller.seekTo(root.controller.positionMs + 5000)
                event.accepted = true
            }
        }

        readonly property bool youtube: root.controller !== null && root.controller.isYouTube === true

        Keys.onPressed: event => {
            if (!stage.youtube)
                return
            if (event.key === Qt.Key_M)
                root.controller.toggleMute()
            else if (event.key === Qt.Key_C)
                root.controller.toggleSubtitles()
            else if (event.key === Qt.Key_F)
                root.controller.toggleFullscreen()
            else
                return
            event.accepted = true
        }

        Image {
            anchors.fill: parent
            visible: root.controller !== null && !root.controller.started
            source: root.controller ? root.controller.poster : ""
            fillMode: Image.PreserveAspectFit
            asynchronous: true
            smooth: true
        }

        VideoOutput {
            id: videoOut
            anchors.fill: parent
            fillMode: VideoOutput.PreserveAspectFit
        }

        HoverHandler { id: fullHover }

        MouseArea {
            anchors.fill: parent
            hoverEnabled: true
            onClicked: if (root.controller) root.controller.togglePlayback()
            onWheel: wheel => {
                if (!root.controller)
                    return
                const step = wheel.angleDelta.y > 0 ? -5000 : 5000
                root.controller.seekTo(root.controller.positionMs + step)
                wheel.accepted = true
            }
        }

        Loader {
            anchors.fill: parent
            active: stage.youtube && root.requested
            sourceComponent: YouTubeOverlay {
                controller: root.controller
                fullscreenMode: true
            }
        }

        TweetVideoControls {
            id: controls

            anchors { left: parent.left; right: parent.right; bottom: parent.bottom }
            controller: root.controller
            fullscreenMode: true
            opacity: (fullHover.hovered || controls.busy
                || (root.controller !== null && !root.controller.playing)) ? 1 : 0
            visible: opacity > 0.01 && !stage.youtube

            Behavior on opacity { NumberAnimation { duration: 160 } }
        }
    }
}
