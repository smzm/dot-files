import Quickshell
import Quickshell.Wayland
import QtQuick
import ".."

// A full-screen surface on the monitor from which the user opened the player.
// The same VideoStage controls are reused, while MediaData.videoSurface is
// redirected to this window's VideoOutput.
PanelWindow {
    id: root

    required property var modelData
    screen: modelData

    readonly property bool requested: MediaData.videoFullscreen
        && MediaData.videoFullscreenScreen === modelData.name
        && MediaData.engine !== null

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
    WlrLayershell.namespace: "quickshell-fullscreen-video"
    WlrLayershell.keyboardFocus: visible
        ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None

    onVisibleChanged: {
        if (visible)
            Qt.callLater(() => {
                if (root.visible)
                    MediaData.videoSurface = stage.output
            })
    }

    VideoStage {
        id: stage
        anchors.fill: parent
        fullscreenMode: true
        screenName: root.modelData.name
    }
}
