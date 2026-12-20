import QtQuick
import "../../common"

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
    // Left-click toggles playback; right-click pins/unpins the player popup.
    signal rightClicked()
    // Set by the bar so the overlay on the same screen can find this pill.
    property string screenName: ""
    // How far the bar has moved this pill from its layout position.
    property real shiftX: 0
    property bool fullscreenActive: false
    // Controlled by the bar's media setting. Kept separate from `visible`
    // so the fullscreen visibility rules below remain effective at call sites.
    property bool showEnabled: true
    readonly property bool fullscreenVideoHere: MediaData.videoFullscreen
        && MediaData.videoFullscreenScreen === root.screenName

    // The playing animation is drawn by EqualizerOverlay in its own window.
    // Animating inside this full-width bar window repainted the whole bar at
    // 60 fps and cost several percent of a core.
    Component.onCompleted: BarState.registerPill(screenName, root)
    Component.onDestruction: BarState.unregisterPill(screenName, root)

    // Never draw the media trigger over the video surface. The internal
    // fullscreen player is a layer-shell window, so it is not always reported
    // by Hyprland's active-toplevel fullscreen state.
    visible: root.showEnabled && !root.fullscreenVideoHere
        && (!MediaData.hideWhenIdle || playing || showVolume || MediaData.popupPinned)
        && (!root.fullscreenActive || MediaData.popupPinned)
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
    // Their idle height tracks the system volume. While media plays the bars
    // are drawn by the overlay window instead, so this one stays still.
    EqualizerBars {
        anchors.fill: parent
        playing: false
        normalizedVolume: root.normalizedVolume
        muted: MediaData.muted

        // Hidden during playback (the overlay shows the same bars) and while
        // the numeric volume readout is visible.
        opacity: root.playing || root.showVolume ? 0 : 1
        scale: root.showVolume ? 0.72 : 1
        y: root.showVolume ? -root.direction * root.travel : 0

        Behavior on opacity { NumberAnimation { duration: 170 } }
        Behavior on scale {
            NumberAnimation { duration: 200; easing.type: Easing.OutCubic }
        }
        Behavior on y {
            NumberAnimation { duration: 200; easing.type: Easing.OutCubic }
        }
    }

    Text {
        anchors.fill: parent
        horizontalAlignment: Text.AlignHCenter
        verticalAlignment: Text.AlignVCenter
        text: root.volumePercent + "%"
        color: Theme.text
        font.family: Theme.font
        font.pixelSize: 11 * Theme.fontScale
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
        acceptedButtons: Qt.LeftButton | Qt.MiddleButton | Qt.RightButton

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
            else if (mouse.button === Qt.RightButton)
                root.rightClicked()
            else
                MediaData.toggle()
        }
    }
}
