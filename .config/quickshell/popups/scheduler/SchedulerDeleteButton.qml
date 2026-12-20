import QtQuick
import QtQuick.Shapes
import "../../common"

// A trash button that deletes only after an animated confirmation.
//
//   idle   : a small round trash icon (22 px).
//   armed  : click it and it grows leftwards into a "Delete" pill with a tick
//            and a red ring growing around the icon as the countdown runs out.
//            Click the pill to confirm. It folds back by itself when the
//            countdown runs out, or shortly after the pointer leaves it
//            (`hoverCancelMs`).
//
// The item keeps a fixed footprint of `size` x `size`: the pill overflows to
// the left, so it can sit in a corner of a card without shifting layout.
// Emits confirmed() once, after a short confirm animation.
Item {
    id: root

    property real size: 22
    property string label: "Delete"
    property int timeout: 3200
    property int hoverCancelMs: 1200
    property bool armed: false
    readonly property bool busy: confirmAnim.running
    signal confirmed()
    signal cancelled()

    width: size
    height: size
    z: armed ? 20 : 0

    // `sticky` is for arming from a menu: the pointer is elsewhere, so only
    // the countdown (not the leave grace timer) folds the pill back.
    function arm(sticky) {
        if (armed || busy)
            return
        armed = true
        countdown.restart()
        if (!sticky && !mouse.containsMouse)
            leaveTimer.restart()
    }

    function cancel() {
        if (!armed || busy)
            return
        countdown.stop()
        leaveTimer.stop()
        armed = false
        progress = 1
        root.cancelled()
    }

    function confirm() {
        if (!armed || busy)
            return
        countdown.stop()
        leaveTimer.stop()
        confirmAnim.restart()
    }

    onVisibleChanged: if (!visible) { countdown.stop(); armed = false; progress = 1 }

    property real progress: 1

    readonly property real armedWidth: size + labelMetrics.width + 22

    TextMetrics {
        id: labelMetrics
        text: root.label
        font.family: Theme.font
        font.pixelSize: 10 * Theme.fontScale
        font.weight: Font.DemiBold
    }

    // Countdown: the bar drains, then the pill folds back by itself.
    NumberAnimation {
        id: countdown
        target: root
        property: "progress"
        from: 1
        to: 0
        duration: root.timeout
        onFinished: root.cancel()
    }

    // Leaving the armed pill starts a short grace timer; coming back stops it.
    Timer {
        id: leaveTimer
        interval: root.hoverCancelMs
        onTriggered: root.cancel()
    }

    SequentialAnimation {
        id: confirmAnim
        ParallelAnimation {
            NumberAnimation { target: pill; property: "scale"; to: 1.08; duration: 90; easing.type: Easing.OutCubic }
            NumberAnimation { target: pill; property: "flash"; to: 1; duration: 90 }
        }
        ParallelAnimation {
            NumberAnimation { target: pill; property: "scale"; to: 0.6; duration: 150; easing.type: Easing.InCubic }
            NumberAnimation { target: pill; property: "opacity"; to: 0; duration: 150 }
        }
        ScriptAction {
            script: {
                root.armed = false
                root.progress = 1
                pill.scale = 1
                pill.opacity = 1
                pill.flash = 0
                root.confirmed()
            }
        }
    }

    Rectangle {
        id: pill
        property real flash: 0

        anchors { right: parent.right; verticalCenter: parent.verticalCenter }
        height: root.size
        width: root.armed ? root.armedWidth : root.size
        radius: height / 2
        clip: true
        transformOrigin: Item.Right
        color: {
            const base = root.armed ? 0.22 : (mouse.containsMouse ? 0.18 : 0)
            const a = base + (0.78 - base) * flash
            return mouse.containsMouse || root.armed || flash > 0
                ? Theme.alpha(Theme.critical, a) : Theme.alpha(Theme.text, 0.06)
        }
        border.width: 1
        border.color: root.armed
            ? Theme.alpha(Theme.critical, 0.55)
            : Theme.alpha(Theme.text, mouse.containsMouse ? 0.0 : 0.08)

        Behavior on width { NumberAnimation { duration: 220; easing.type: Easing.OutCubic } }
        Behavior on color { ColorAnimation { duration: 120 } }
        Behavior on border.color { ColorAnimation { duration: 120 } }

        // Label, revealed as the pill grows.
        Text {
            font.hintingPreference: Font.PreferDefaultHinting
            renderType: Text.NativeRendering
            anchors { left: parent.left; leftMargin: 10; verticalCenter: parent.verticalCenter }
            text: root.label
            color: Theme.critical
            font.family: Theme.font
            font.pixelSize: 10 * Theme.fontScale
            font.weight: Font.DemiBold
            opacity: root.armed ? 1 : 0
            visible: opacity > 0.01
            Behavior on opacity { NumberAnimation { duration: root.armed ? 200 : 80 } }
        }

        // Trash (idle) and tick (armed) cross-fade in the same spot.
        Item {
            id: glyph
            anchors { right: parent.right; verticalCenter: parent.verticalCenter }
            width: root.size
            height: root.size

            Icon {
                anchors.centerIn: parent
                name: "trash"
                size: root.size * 0.58
                strokeWidth: 2.4
                color: mouse.containsMouse ? Theme.critical : Theme.textMuted
                opacity: root.armed ? 0 : 1
                rotation: root.armed ? 90 : 0
                Behavior on opacity { NumberAnimation { duration: 140 } }
                Behavior on rotation { NumberAnimation { duration: 200; easing.type: Easing.OutCubic } }
                Behavior on color { ColorAnimation { duration: 120 } }
            }
            Icon {
                anchors.centerIn: parent
                name: "check"
                size: root.size * 0.58
                strokeWidth: 2.6
                color: Theme.critical
                opacity: root.armed ? 1 : 0
                scale: root.armed ? 1 : 0.5
                Behavior on opacity { NumberAnimation { duration: 140 } }
                Behavior on scale { NumberAnimation { duration: 200; easing.type: Easing.OutBack } }
            }
        }

    }

    // The confirmation line grows as a red circle around the icon itself
    // instead of a straight bar along the bottom of the pill.
    Shape {
        id: ring
        objectName: "confirmRing"
        anchors.fill: parent
        opacity: root.armed && !root.busy ? 1 : 0
        visible: opacity > 0.01
        preferredRendererType: Shape.CurveRenderer
        Behavior on opacity { NumberAnimation { duration: 120 } }

        ShapePath {
            strokeColor: Theme.critical
            strokeWidth: 2
            fillColor: "transparent"
            capStyle: ShapePath.RoundCap
            PathAngleArc {
                id: confirmArc
                objectName: "confirmArc"
                centerX: root.size / 2
                centerY: root.size / 2
                radiusX: root.size / 2 - 1
                radiusY: root.size / 2 - 1
                startAngle: -90
                sweepAngle: 360 * (1 - root.progress)
            }
        }
    }

    // First click arms, second click (on the pill) confirms.
    MouseArea {
        id: mouse
        anchors { right: parent.right; top: parent.top; bottom: parent.bottom }
        width: root.armed ? root.armedWidth : root.size
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        acceptedButtons: Qt.LeftButton
        // Take the click so the card underneath never also opens.
        preventStealing: true

        onContainsMouseChanged: {
            if (!root.armed)
                return
            if (containsMouse)
                leaveTimer.stop()
            else
                leaveTimer.restart()
        }

        onClicked: {
            if (root.busy)
                return
            if (!root.armed)
                root.arm()
            else
                root.confirm()
        }
    }
}
