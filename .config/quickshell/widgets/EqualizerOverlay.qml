import Quickshell
import Quickshell.Wayland
import QtQuick
import ".."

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

    screen: modelData
    anchors {
        top: true
        left: true
    }
    margins {
        top: pill ? Math.round(pill.y) : 0
        left: pill ? Math.round(pill.x) : 0
    }
    implicitWidth: pill ? pill.width : 48
    implicitHeight: pill ? pill.height : 26

    color: "transparent"
    exclusionMode: ExclusionMode.Ignore
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.namespace: "quickshell-equalizer"
    // Never take input: the pill underneath keeps handling hover and clicks.
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.None
    mask: Region {}

    // Stay mapped while the pill is mapped, so starting playback does not
    // remap a surface. Nothing is drawn and no timer runs while paused.
    visible: pill !== null && pill.visible

    property real phase: 0

    // 30 fps is smooth for these slowly moving bars. The cost is per frame,
    // so 60 fps would use about twice as much CPU for very little gain.
    Timer {
        interval: 33
        repeat: true
        triggeredOnStart: true
        running: root.visible && root.pill !== null
            && root.pill.playing && !root.pill.showVolume
        onTriggered: root.phase = (root.phase + 0.033) % 10000
    }

    EqualizerBars {
        // Compensate for the pill's fractional position: layer-shell margins
        // are whole pixels but the bar layout is not.
        x: root.pill ? root.pill.x - Math.round(root.pill.x) : 0
        y: root.pill ? root.pill.y - Math.round(root.pill.y) : 0
        width: parent.width
        height: parent.height
        playing: true
        phase: root.phase
        normalizedVolume: root.pill ? root.pill.normalizedVolume : 1
        muted: MediaData.muted
        opacity: root.pill !== null && root.pill.playing && !root.pill.showVolume ? 1 : 0
        visible: opacity > 0
    }
}
