import QtQuick
import "SchedulerUtils.js" as SchedulerUtils
import ".."

// The Scheduler's own notification. It is born as a small bead right under
// the scheduler icon, stretches down like a drop of liquid, then spreads into
// a card. It leaves the same way backwards: the card gathers, drips back up
// and is gone.
//
// This item only draws and animates. It owns no data: the window around it
// hands in the alert and listens to `dismissed`, `snoozed` and `finished`.
// Nothing in here is bigger than the card, and nothing resizes the window:
// only `body` changes size, which is what keeps the motion smooth.
Item {
    id: root

    // The alert to show: { event, kind, name, project, color, start, dur, label }
    property var alert: null
    // More alerts waiting behind this one.
    property int waiting: 0
    // True while a card should be on screen.
    property bool active: false
    // Horizontal centre of the scheduler icon, in this item's coordinates.
    property real originX: width / 2

    readonly property alias bodyItem: body
    readonly property bool hovered: hover.hovered
    // True while anything is visible or still moving; the window stays
    // mapped as long as this is true.
    readonly property bool busy: ch > 0.5 || showAnim.running || hideAnim.running

    signal dismissed()
    signal snoozed()
    signal finished()

    // ---- geometry ----

    readonly property real fullWidth: 360
    readonly property real fullRadius: 22
    readonly property real beadWidth: 16
    readonly property real dripWidth: 12
    readonly property real dripHeight: 56
    readonly property real targetHeight: Math.ceil(content.implicitHeight) + 32

    // These five are what the animations drive.
    property real cw: beadWidth
    property real ch: 0
    property real cr: 8
    // 0 while it is still a bead of colour, 1 once it is a dark card.
    property real spread: 0
    property real contentOpacity: 0
    property real beadOpacity: 0

    // The last alert, so the text stays while the card leaves.
    property var shown: null
    property bool settled: false
    property real meterFraction: 0

    readonly property color tone: shown && shown.color ? Qt.color(shown.color) : Theme.accent
    readonly property bool isEnd: shown !== null && shown.event === "end"
    readonly property bool canFinish: isEnd && shown !== null && shown.kind === "task" && !shown.preview

    function mix(a, b, t) {
        const x = Qt.color(a), y = Qt.color(b)
        return Qt.rgba(x.r + (y.r - x.r) * t, x.g + (y.g - x.g) * t,
                       x.b + (y.b - x.b) * t, 1)
    }

    onAlertChanged: {
        if (!alert)
            return
        if (settled && shown)
            swapAnim.restart()
        else
            shown = alert
    }

    onActiveChanged: {
        if (active) {
            hideAnim.stop()
            if (alert)
                shown = alert
            showAnim.restart()
        } else {
            showAnim.stop()
            swapAnim.stop()
            settled = false
            meterFraction = 0
            hideAnim.restart()
        }
    }

    // ---- the card ----

    Rectangle {
        id: body

        // Centred under the icon; once it is wide it is held inside the
        // window, so a bar button near a screen edge cannot push it out.
        width: root.cw
        height: root.ch
        x: Math.max(4, Math.min(root.width - 4 - width, root.originX - width / 2))
        y: 0
        radius: Math.min(root.cr, Math.min(width, height) / 2)
        antialiasing: true
        clip: true
        visible: root.ch > 0.5
        opacity: root.beadOpacity
        color: root.mix(root.tone, Theme.bg, root.spread)
        border.width: 1
        border.color: Theme.alpha("#FFFFFF", 0.10 * root.spread + 0.20 * (1 - root.spread))

        HoverHandler {
            id: hover
        }

        Column {
            id: content

            // Laid out at its final width from the start, so the text never
            // reflows while the card is still spreading.
            x: (body.width - width) / 2
            y: 16 + (1 - root.contentOpacity) * 6
            width: root.fullWidth - 32
            spacing: 14
            opacity: root.contentOpacity

            Row {
                width: parent.width
                spacing: 12

                Rectangle {
                    id: badge

                    width: 40
                    height: 40
                    radius: 13
                    color: Theme.alpha(root.tone, 0.22)

                    Icon {
                        anchors.centerIn: parent
                        name: root.isEnd ? "timer" : "play"
                        size: 19
                        strokeWidth: 2
                        color: root.tone
                    }
                }

                Column {
                    width: parent.width - badge.width - 12
                    spacing: 3

                    Item {
                        width: parent.width
                        height: caption.implicitHeight

                        Text {
                            id: caption

                            anchors.left: parent.left
                            anchors.right: more.left
                            anchors.rightMargin: 8
                            text: root.shown ? root.shown.label : ""
                            color: Theme.textMuted
                            font.family: Theme.font
                            font.pixelSize: 11
                            elide: Text.ElideRight
                        }

                        Text {
                            id: more

                            anchors.right: parent.right
                            visible: root.waiting > 0
                            text: "+" + root.waiting + " more"
                            color: Theme.textMuted
                            font.family: Theme.font
                            font.pixelSize: 11
                        }
                    }

                    Text {
                        width: parent.width
                        text: root.shown ? root.shown.name : ""
                        color: Theme.text
                        font.family: Theme.font
                        font.pixelSize: 15
                        font.weight: Font.Medium
                        wrapMode: Text.Wrap
                        maximumLineCount: 2
                        elide: Text.ElideRight
                    }

                    Row {
                        spacing: 6
                        visible: root.shown !== null && root.shown.project !== ""

                        Rectangle {
                            anchors.verticalCenter: parent.verticalCenter
                            width: 6
                            height: 6
                            radius: 3
                            color: root.tone
                        }

                        Text {
                            width: Math.min(implicitWidth, 220)
                            text: root.shown ? root.shown.project : ""
                            color: Theme.textMuted
                            font.family: Theme.font
                            font.pixelSize: 11
                            elide: Text.ElideRight
                        }
                    }
                }
            }

            // The block on a small time line: where we are inside it.
            Column {
                width: parent.width
                spacing: 6

                Rectangle {
                    id: track

                    width: parent.width
                    height: 4
                    radius: 2
                    color: Theme.alpha("#FFFFFF", 0.10)

                    Rectangle {
                        width: Math.max(height, track.width * root.meterFraction)
                        height: parent.height
                        radius: height / 2
                        color: root.tone

                        Behavior on width {
                            NumberAnimation { duration: 650; easing.type: Easing.OutCubic }
                        }
                    }
                }

                Item {
                    width: parent.width
                    height: startText.implicitHeight

                    Text {
                        id: startText

                        anchors.left: parent.left
                        text: root.shown ? SchedulerUtils.timeLabel(root.shown.start) : ""
                        color: root.isEnd ? Theme.textMuted : Theme.text
                        font.family: Theme.font
                        font.pixelSize: 11
                    }

                    Text {
                        anchors.right: parent.right
                        text: root.shown
                            ? SchedulerUtils.timeLabel(root.shown.start + root.shown.dur)
                              + "  ·  " + SchedulerUtils.durationLabel(root.shown.dur)
                            : ""
                        color: root.isEnd ? Theme.text : Theme.textMuted
                        font.family: Theme.font
                        font.pixelSize: 11
                    }
                }
            }

            Row {
                spacing: 8
                layoutDirection: Qt.RightToLeft
                width: parent.width

                Button {
                    implicitHeight: 34
                    label: root.canFinish ? "Mark done" : "Dismiss"
                    icon: root.canFinish ? "check" : ""
                    kind: "primary"
                    onClicked: root.canFinish ? root.finished() : root.dismissed()
                }

                Button {
                    implicitHeight: 34
                    label: root.canFinish ? "Dismiss" : "Snooze 5 min"
                    icon: root.canFinish ? "" : "timer"
                    onClicked: root.canFinish ? root.dismissed() : root.snoozed()
                }
            }
        }
    }

    // ---- the motion ----

    // Born: a bead under the icon, a drip that stretches, a card that spreads.
    SequentialAnimation {
        id: showAnim

        // 1. The bead appears, tinted with the project's colour.
        ParallelAnimation {
            NumberAnimation { target: root; property: "beadOpacity"; to: 1; duration: 90 }
            NumberAnimation { target: root; property: "cw"; to: root.beadWidth; duration: 110; easing.type: Easing.OutQuad }
            NumberAnimation { target: root; property: "ch"; to: 14; duration: 110; easing.type: Easing.OutQuad }
            NumberAnimation { target: root; property: "cr"; to: 8; duration: 110 }
        }
        // 2. It stretches downward and narrows, gathering like a drop.
        ParallelAnimation {
            NumberAnimation { target: root; property: "ch"; to: root.dripHeight; duration: 270; easing.type: Easing.InQuad }
            NumberAnimation { target: root; property: "cw"; to: root.dripWidth; duration: 270; easing.type: Easing.InOutQuad }
            NumberAnimation { target: root; property: "cr"; to: root.dripWidth / 2; duration: 270 }
        }
        // 3. It lands and spreads into the card. The height leads and the
        //    width follows a beat later, like liquid hitting a surface.
        ParallelAnimation {
            NumberAnimation { target: root; property: "ch"; to: root.targetHeight; duration: 480; easing.type: Easing.OutBack; easing.overshoot: 1.3 }
            SequentialAnimation {
                PauseAnimation { duration: 50 }
                NumberAnimation { target: root; property: "cw"; to: root.fullWidth; duration: 440; easing.type: Easing.OutBack; easing.overshoot: 0.9 }
            }
            NumberAnimation { target: root; property: "cr"; to: root.fullRadius; duration: 360; easing.type: Easing.OutCubic }
            NumberAnimation { target: root; property: "spread"; to: 1; duration: 380; easing.type: Easing.InOutQuad }
            SequentialAnimation {
                PauseAnimation { duration: 200 }
                NumberAnimation { target: root; property: "contentOpacity"; to: 1; duration: 230; easing.type: Easing.OutCubic }
            }
        }
        ScriptAction {
            script: {
                root.settled = true
                root.meterFraction = root.isEnd ? 1 : 0
            }
        }
    }

    // Gone: the card gathers, drips back up into the icon.
    SequentialAnimation {
        id: hideAnim

        NumberAnimation { target: root; property: "contentOpacity"; to: 0; duration: 110 }
        ParallelAnimation {
            NumberAnimation { target: root; property: "cw"; to: root.dripWidth; duration: 230; easing.type: Easing.InCubic }
            NumberAnimation { target: root; property: "ch"; to: root.dripHeight; duration: 230; easing.type: Easing.InCubic }
            // Rounder as it gathers, so it reads as a blob, not a shrinking box.
            NumberAnimation { target: root; property: "cr"; to: 40; duration: 230; easing.type: Easing.OutQuad }
            NumberAnimation { target: root; property: "spread"; to: 0; duration: 230 }
        }
        ParallelAnimation {
            NumberAnimation { target: root; property: "ch"; to: 0; duration: 200; easing.type: Easing.InQuad }
            NumberAnimation { target: root; property: "cw"; to: root.beadWidth; duration: 200 }
            NumberAnimation { target: root; property: "beadOpacity"; to: 0; duration: 200 }
        }
    }

    // The next alert while the card is already open: the text changes and
    // the card grows or shrinks to fit, without closing.
    SequentialAnimation {
        id: swapAnim

        ParallelAnimation {
            NumberAnimation { target: root; property: "contentOpacity"; to: 0; duration: 100 }
            ScriptAction { script: root.meterFraction = 0 }
        }
        ScriptAction {
            script: {
                root.shown = root.alert
                root.ch = root.ch
            }
        }
        ParallelAnimation {
            NumberAnimation { target: root; property: "ch"; to: root.targetHeight; duration: 220; easing.type: Easing.OutCubic }
            NumberAnimation { target: root; property: "contentOpacity"; to: 1; duration: 180 }
        }
        ScriptAction { script: root.meterFraction = root.isEnd ? 1 : 0 }
    }
}
