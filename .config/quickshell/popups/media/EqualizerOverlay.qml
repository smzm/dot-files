import Quickshell
import Quickshell.Wayland
import QtQuick
import "../../common"

// The animated equalizer, drawn in its own tiny layer-shell surface directly
// over the media pill. The bar itself stays still: animating an item inside
// the full-width bar window made Qt repaint that whole window at the frame
// rate, which used several percent of a core. This surface is only 48x26, so
// at 30 fps the whole shell costs about 3% of one core while media plays, and
// nothing while it is paused.
PanelWindow {
    id: root

    required property var modelData

    readonly property var pill: BarState.pillFor(modelData.name)
    readonly property bool pinnedFullscreen: pill !== null
        && pill.fullscreenActive && MediaData.popupPinned

    screen: modelData
    anchors {
        top: !BarState.bottomDocked
        bottom: BarState.bottomDocked
        left: true
    }
    margins {
        top: BarState.bottomDocked ? 0 : (pill ? Math.round(pill.y) : 0)
        bottom: BarState.bottomDocked && pill
            ? Math.round(Theme.barHeight - pill.y - pill.height) : 0
        left: pill ? Math.round(pill.x + pill.shiftX) : 0
    }
    implicitWidth: pill ? pill.width : 48
    implicitHeight: pill ? pill.height : 26

    color: "transparent"
    exclusionMode: ExclusionMode.Ignore
    // The bar lives in the Top layer, which a fullscreen window covers. This
    // surface must be covered with it, so it is also in the Top layer (mapped
    // after the bar, so it still draws over the pill). The Overlay layer is
    // always drawn above fullscreen video, so it is used only when the player
    // has been pinned over fullscreen on purpose.
    WlrLayershell.layer: root.pinnedFullscreen ? WlrLayer.Overlay : WlrLayer.Top
    WlrLayershell.namespace: "quickshell-equalizer"
    // Never take input: the pill underneath keeps handling hover and clicks.
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.None
    mask: Region {}

    // Stay mapped while the pill is mapped, so starting playback does not
    // remap a surface. Nothing is drawn and no timer runs while paused.
    visible: pill !== null && pill.visible
        && (!pill.fullscreenActive || root.pinnedFullscreen)
        && (pill.playing || root.pinnedFullscreen)

    property real phase: 0

    // 20 fps is smooth for these slowly moving bars. The cost is per frame,
    // so 60 fps would use three times as much CPU for very little gain.
    Timer {
        interval: 50
        repeat: true
        triggeredOnStart: true
        running: root.visible && root.pill !== null
            && root.pill.playing && !root.pill.showVolume
        onTriggered: root.phase = (root.phase + 0.05) % 10000
    }

    // When pinned over fullscreen, the bar itself may be covered. Recreate
    // only this tiny pill surface here; the rest of the bar remains untouched.
    Rectangle {
        anchors.fill: parent
        radius: root.pill ? root.pill.radius : 13
        color: root.pill ? root.pill.color : "transparent"
        antialiasing: true
        visible: root.pinnedFullscreen
    }

    EqualizerBars {
        // Compensate for the pill's fractional position: layer-shell margins
        // are whole pixels but the bar layout is not.
        x: root.pill ? root.pill.x + root.pill.shiftX - Math.round(root.pill.x + root.pill.shiftX) : 0
        y: root.pill ? root.pill.y - Math.round(root.pill.y) : 0
        width: parent.width
        height: parent.height
        playing: root.pill !== null && root.pill.playing
        phase: root.phase
        normalizedVolume: root.pill ? root.pill.normalizedVolume : 1
        muted: MediaData.muted
        opacity: root.pill !== null && !root.pill.showVolume
            && (root.pinnedFullscreen || root.pill.playing) ? 1 : 0
        visible: opacity > 0
    }

    Text {
        anchors.fill: parent
        horizontalAlignment: Text.AlignHCenter
        verticalAlignment: Text.AlignVCenter
        text: root.pill ? root.pill.volumePercent + "%" : ""
        color: Theme.text
        font.family: Theme.font
        font.pixelSize: 11 * Theme.fontScale
        font.weight: Font.DemiBold
        renderType: Text.QtRendering
        visible: root.pinnedFullscreen && root.pill !== null && root.pill.showVolume
    }
}
