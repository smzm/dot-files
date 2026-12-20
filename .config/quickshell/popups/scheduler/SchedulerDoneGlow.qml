import QtQuick
import QtQuick.Shapes
import "SchedulerUtils.js" as SchedulerUtils

// The header of the timeline on a day whose items are all done.
//
// Full-bleed and square-edged: no rounded box and no outline. It is an
// emerald-to-teal wash that is strongest at the top and dissolves into the
// card towards the bottom, so it reads as light falling into the header
// rather than as a box drawn on it. Over the wash sit two soft blooms, one
// slow sheen that drifts across now and then, a few faded sparkles, and a
// green hairline along the bottom edge.
//
// Everything animates only while `active` and showing, so other days and a
// closed popup cost nothing.
Item {
    id: root

    property bool active: false
    property bool onScreen: true
    readonly property bool shining: active && visible && onScreen

    clip: true
    opacity: active ? 1 : 0
    visible: opacity > 0.01
    Behavior on opacity { NumberAnimation { duration: 600; easing.type: Easing.OutCubic } }

    onActiveChanged: if (active) sheenAnim.restart()

    readonly property color emerald: "#10C97A"
    readonly property color teal: "#14B8A6"
    readonly property color mint: "#6EF0B4"

    // 1. The wash: deepest at the top edge, gone by the bottom.
    Rectangle {
        anchors.fill: parent
        gradient: Gradient {
            orientation: Gradient.Vertical
            GradientStop { position: 0.0; color: SchedulerUtils.colorAlpha(root.emerald, 0.34) }
            GradientStop { position: 0.55; color: SchedulerUtils.colorAlpha(root.emerald, 0.13) }
            GradientStop { position: 1.0; color: SchedulerUtils.colorAlpha(root.teal, 0.04) }
        }
    }

    // 2. A slow colour drift from teal on the left to fresh green on the right.
    Rectangle {
        anchors.fill: parent
        gradient: Gradient {
            orientation: Gradient.Horizontal
            GradientStop { position: 0.0; color: SchedulerUtils.colorAlpha(root.teal, 0.16) }
            GradientStop { position: 0.5; color: "#0010C97A" }
            GradientStop { position: 1.0; color: SchedulerUtils.colorAlpha("#7CF29A", 0.14) }
        }
    }

    // 3. Two soft blooms of light.
    Shape {
        anchors.fill: parent
        preferredRendererType: Shape.CurveRenderer
        ShapePath {
            strokeWidth: -1
            fillGradient: RadialGradient {
                centerX: root.width * 0.18; centerY: -root.height * 0.15
                centerRadius: root.width * 0.55
                focalX: centerX; focalY: centerY
                GradientStop { position: 0.0; color: SchedulerUtils.colorAlpha(root.mint, 0.34) }
                GradientStop { position: 0.55; color: SchedulerUtils.colorAlpha(root.mint, 0.09) }
                GradientStop { position: 1.0; color: SchedulerUtils.colorAlpha(root.mint, 0.0) }
            }
            PathRectangle { x: 0; y: 0; width: root.width; height: root.height }
        }
        ShapePath {
            strokeWidth: -1
            fillGradient: RadialGradient {
                centerX: root.width * 0.92; centerY: root.height * 1.1
                centerRadius: root.width * 0.42
                focalX: centerX; focalY: centerY
                GradientStop { position: 0.0; color: SchedulerUtils.colorAlpha(root.teal, 0.26) }
                GradientStop { position: 1.0; color: SchedulerUtils.colorAlpha(root.teal, 0.0) }
            }
            PathRectangle { x: 0; y: 0; width: root.width; height: root.height }
        }
    }

    // 4. One wide, very soft sheen that drifts across, then rests.
    Item {
        anchors.fill: parent
        clip: true
        Rectangle {
            id: sheen
            property real travel: 0
            width: root.width * 0.34
            height: root.height * 2.4
            y: -root.height * 0.7
            x: -width + travel * (root.width + width * 2)
            rotation: 18
            antialiasing: true
            gradient: Gradient {
                orientation: Gradient.Horizontal
                GradientStop { position: 0.0; color: "#00FFFFFF" }
                GradientStop { position: 0.5; color: "#1CFFFFFF" }
                GradientStop { position: 1.0; color: "#00FFFFFF" }
            }
        }
    }

    SequentialAnimation {
        id: sheenAnim
        running: root.shining
        loops: Animation.Infinite
        PauseAnimation { duration: 1200 }
        NumberAnimation { target: sheen; property: "travel"; from: 0; to: 1; duration: 2600; easing.type: Easing.InOutSine }
        PauseAnimation { duration: 6500 }
    }

    // 5. A faded sparkle: a soft halo and a thin four-point cross that swell
    // and fade together. Never fully bright, never in step with the others.
    component Sparkle: Item {
        id: sp
        property real size: 9
        property real peak: 0.6
        property int delay: 0
        property int period: 3400
        width: size
        height: size
        opacity: 0
        scale: 0.5

        Shape {
            anchors.centerIn: parent
            width: sp.size * 3; height: sp.size * 3
            preferredRendererType: Shape.CurveRenderer
            ShapePath {
                strokeWidth: -1
                fillGradient: RadialGradient {
                    centerX: sp.size * 1.5; centerY: sp.size * 1.5
                    centerRadius: sp.size * 1.5
                    focalX: centerX; focalY: centerY
                    GradientStop { position: 0.0; color: "#59D8FFE8" }
                    GradientStop { position: 1.0; color: "#00D8FFE8" }
                }
                PathRectangle { x: 0; y: 0; width: sp.size * 3; height: sp.size * 3 }
            }
        }
        Rectangle {
            anchors.centerIn: parent
            width: sp.size; height: 1
            gradient: Gradient {
                orientation: Gradient.Horizontal
                GradientStop { position: 0.0; color: "#00F2FFF8" }
                GradientStop { position: 0.5; color: "#F2F2FFF8" }
                GradientStop { position: 1.0; color: "#00F2FFF8" }
            }
        }
        Rectangle {
            anchors.centerIn: parent
            width: 1; height: sp.size
            gradient: Gradient {
                orientation: Gradient.Vertical
                GradientStop { position: 0.0; color: "#00F2FFF8" }
                GradientStop { position: 0.5; color: "#F2F2FFF8" }
                GradientStop { position: 1.0; color: "#00F2FFF8" }
            }
        }
        Rectangle { anchors.centerIn: parent; width: 2; height: 2; radius: 1; color: "#FFFFFF" }

        SequentialAnimation {
            running: root.shining
            loops: Animation.Infinite
            PauseAnimation { duration: sp.delay }
            ParallelAnimation {
                NumberAnimation { target: sp; property: "opacity"; to: sp.peak; duration: sp.period * 0.4; easing.type: Easing.InOutSine }
                NumberAnimation { target: sp; property: "scale"; to: 1; duration: sp.period * 0.4; easing.type: Easing.OutCubic }
            }
            ParallelAnimation {
                NumberAnimation { target: sp; property: "opacity"; to: 0; duration: sp.period * 0.6; easing.type: Easing.InOutSine }
                NumberAnimation { target: sp; property: "scale"; to: 0.5; duration: sp.period * 0.6; easing.type: Easing.InOutSine }
            }
            PauseAnimation { duration: 500 }
        }
    }

    Sparkle { x: root.width * 0.14; y: root.height * 0.26; size: 9; peak: 0.60; delay: 200; period: 3200 }
    Sparkle { x: root.width * 0.31; y: root.height * 0.66; size: 6; peak: 0.40; delay: 1700; period: 3600 }
    Sparkle { x: root.width * 0.52; y: root.height * 0.18; size: 7; peak: 0.50; delay: 900; period: 3800 }
    Sparkle { x: root.width * 0.68; y: root.height * 0.70; size: 6; peak: 0.38; delay: 2500; period: 3400 }
    Sparkle { x: root.width * 0.86; y: root.height * 0.30; size: 9; peak: 0.58; delay: 600; period: 4000 }

    // 6. A bright green hairline along the bottom edge, fading out at the ends.
    Rectangle {
        anchors { left: parent.left; right: parent.right; bottom: parent.bottom }
        height: 1
        gradient: Gradient {
            orientation: Gradient.Horizontal
            GradientStop { position: 0.0; color: "#0010C97A" }
            GradientStop { position: 0.2; color: SchedulerUtils.colorAlpha(root.mint, 0.55) }
            GradientStop { position: 0.8; color: SchedulerUtils.colorAlpha(root.mint, 0.55) }
            GradientStop { position: 1.0; color: "#0010C97A" }
        }
    }
}
