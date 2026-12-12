import QtQuick
import "SchedulerUtils.js" as SchedulerUtils
import "../../common"

// The Scheduler's own notification. A small round droplet swells out of the
// scheduler icon, hangs for a breath, lets go and falls a short way, then
// opens like a ripple into the card. It leaves the same way backwards: the
// card gathers into a droplet, rises and is drawn back into the icon.
//
// This item only draws and animates. It owns no data: the window around it
// hands in the alert and listens to `dismissed`, `snoozed` and `finished`.
// Nothing in here is bigger than the card, and nothing resizes the window:
// only `body` moves and changes size, which is what keeps the motion smooth.
Item {
    id: root

    // The alert to show: { event, kind, name, project, color, start, dur, label }
    property var alert: null
    // More alerts waiting behind this one.
    property int waiting: 0
    // True while a card should be on screen.
    property bool active: false
    // The card grows upward from the scheduler icon when the bar is bottom-docked.
    property bool bottomDocked: false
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
    // The droplet: a circle of dropSize while it swells, a touch taller than
    // wide while it hangs and falls (a drop, never a bar).
    readonly property real dropSize: 12
    readonly property real dropWidth: 10
    readonly property real dropHeight: 15
    // How far it falls before it opens, and where the finished card rests.
    readonly property real fallTop: 20
    readonly property real restTop: 8
    readonly property real targetHeight: Math.ceil(content.implicitHeight) + 32

    // These six are what the animations drive. `cy` is the card's offset from
    // the icon edge; bottom docking maps it to the card's lower edge instead.
    property real cw: dropSize
    property real ch: 0
    property real cy: 0
    property real cr: dropSize / 2
    // 0 while it is still a droplet of colour, 1 once it is a dark card.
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

        // Centred on the icon; once it is wide it is held inside the
        // window, so a bar button near a screen edge cannot push it out.
        width: root.cw
        height: root.ch
        x: Math.max(4, Math.min(root.width - 4 - width, root.originX - width / 2))
        y: root.bottomDocked ? root.height - root.cy - height : root.cy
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
                            font.hintingPreference: Font.PreferDefaultHinting
                            renderType: Text.NativeRendering
                            id: caption

                            anchors.left: parent.left
                            anchors.right: more.left
                            anchors.rightMargin: 8
                            text: root.shown ? root.shown.label : ""
                            color: Theme.textMuted
                            font.family: Theme.font
                            font.pixelSize: 11 * Theme.fontScale
                            elide: Text.ElideRight
                        }

                        Text {
                            font.hintingPreference: Font.PreferDefaultHinting
                            renderType: Text.NativeRendering
                            id: more

                            anchors.right: parent.right
                            visible: root.waiting > 0
                            text: "+" + root.waiting + " more"
                            color: Theme.textMuted
                            font.family: Theme.font
                            font.pixelSize: 11 * Theme.fontScale
                        }
                    }

                    Text {
                        font.hintingPreference: Font.PreferDefaultHinting
                        renderType: Text.NativeRendering
                        width: parent.width
                        text: root.shown ? root.shown.name : ""
                        color: Theme.text
                        font.family: Theme.font
                        font.pixelSize: 15 * Theme.fontScale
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
                            font.hintingPreference: Font.PreferDefaultHinting
                            renderType: Text.NativeRendering
                            width: Math.min(implicitWidth, 220)
                            text: root.shown ? root.shown.project : ""
                            color: Theme.textMuted
                            font.family: Theme.font
                            font.pixelSize: 11 * Theme.fontScale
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
                        font.hintingPreference: Font.PreferDefaultHinting
                        renderType: Text.NativeRendering
                        id: startText

                        anchors.left: parent.left
                        text: root.shown ? SchedulerUtils.timeLabel(root.shown.start) : ""
                        color: root.isEnd ? Theme.textMuted : Theme.text
                        font.family: Theme.font
                        font.pixelSize: 11 * Theme.fontScale
                    }

                    Text {
                        font.hintingPreference: Font.PreferDefaultHinting
                        renderType: Text.NativeRendering
                        anchors.right: parent.right
                        text: root.shown
                            ? SchedulerUtils.timeLabel(root.shown.start + root.shown.dur)
                              + "  ·  " + SchedulerUtils.durationLabel(root.shown.dur)
                            : ""
                        color: root.isEnd ? Theme.text : Theme.textMuted
                        font.family: Theme.font
                        font.pixelSize: 11 * Theme.fontScale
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

    // Born: a droplet swells out of the icon, hangs, falls, then opens.
    SequentialAnimation {
        id: showAnim

        // 0. Start from nothing, glued to the bottom of the icon.
        ScriptAction {
            script: {
                // Only when nothing is on screen; an alert that arrives while
                // the card is still leaving simply continues from where it is.
                if (root.ch < 0.5) {
                    root.cy = 0
                    root.cw = 0
                    root.cr = root.dropSize
                    root.spread = 0
                    root.contentOpacity = 0
                }
            }
        }
        // 1. It swells into a round bead, tinted with the project's colour.
        ParallelAnimation {
            NumberAnimation { target: root; property: "beadOpacity"; to: 1; duration: 140; easing.type: Easing.OutQuad }
            NumberAnimation { target: root; property: "cw"; to: root.dropSize; duration: 220; easing.type: Easing.OutCubic }
            NumberAnimation { target: root; property: "ch"; to: root.dropSize; duration: 220; easing.type: Easing.OutCubic }
        }
        // 2. It gathers weight: a little longer and slimmer, still hanging.
        ParallelAnimation {
            NumberAnimation { target: root; property: "cw"; to: root.dropWidth; duration: 150; easing.type: Easing.InOutSine }
            NumberAnimation { target: root; property: "ch"; to: root.dropHeight; duration: 150; easing.type: Easing.InOutSine }
        }
        // 3. It lets go and falls, speeding up, as one round drop.
        NumberAnimation { target: root; property: "cy"; to: root.fallTop; duration: 230; easing.type: Easing.InQuad }
        // 4. It lands softly (a quick squash back to round), then opens.
        ParallelAnimation {
            NumberAnimation { target: root; property: "cw"; to: root.dropSize + 2; duration: 90; easing.type: Easing.OutQuad }
            NumberAnimation { target: root; property: "ch"; to: root.dropSize; duration: 90; easing.type: Easing.OutQuad }
        }
        // 5. It spreads into the card like a ripple: the corners stay very
        //    round and ease out as the card widens, with no overshoot.
        ParallelAnimation {
            NumberAnimation { target: root; property: "ch"; to: root.targetHeight; duration: 560; easing.type: Easing.OutQuart }
            NumberAnimation { target: root; property: "cw"; to: root.fullWidth; duration: 520; easing.type: Easing.OutQuart }
            NumberAnimation { target: root; property: "cy"; to: root.restTop; duration: 520; easing.type: Easing.OutCubic }
            NumberAnimation { target: root; property: "cr"; to: root.fullRadius; duration: 560; easing.type: Easing.OutCubic }
            NumberAnimation { target: root; property: "spread"; to: 1; duration: 420; easing.type: Easing.InOutSine }
            SequentialAnimation {
                PauseAnimation { duration: 240 }
                NumberAnimation { target: root; property: "contentOpacity"; to: 1; duration: 260; easing.type: Easing.OutCubic }
            }
        }
        ScriptAction {
            script: {
                root.settled = true
                root.meterFraction = root.isEnd ? 1 : 0
            }
        }
    }

    // Gone: the card gathers into a droplet, rises and is drawn into the icon.
    SequentialAnimation {
        id: hideAnim

        NumberAnimation { target: root; property: "contentOpacity"; to: 0; duration: 120; easing.type: Easing.OutQuad }
        // 1. The card closes in on itself, round again, at the drop's place.
        ParallelAnimation {
            NumberAnimation { target: root; property: "cw"; to: root.dropSize + 2; duration: 340; easing.type: Easing.InOutCubic }
            NumberAnimation { target: root; property: "ch"; to: root.dropSize; duration: 340; easing.type: Easing.InOutCubic }
            NumberAnimation { target: root; property: "cy"; to: root.fallTop; duration: 340; easing.type: Easing.InOutCubic }
            NumberAnimation { target: root; property: "cr"; to: root.dropSize; duration: 340; easing.type: Easing.InOutCubic }
            NumberAnimation { target: root; property: "spread"; to: 0; duration: 300; easing.type: Easing.InOutSine }
        }
        // 2. It rises, stretching a little, back to the icon.
        ParallelAnimation {
            NumberAnimation { target: root; property: "cy"; to: 0; duration: 240; easing.type: Easing.InOutQuad }
            NumberAnimation { target: root; property: "cw"; to: root.dropWidth; duration: 240; easing.type: Easing.InOutSine }
            NumberAnimation { target: root; property: "ch"; to: root.dropHeight; duration: 240; easing.type: Easing.InOutSine }
        }
        // 3. The icon draws it in: it shrinks into the bar and fades.
        ParallelAnimation {
            NumberAnimation { target: root; property: "ch"; to: 0; duration: 180; easing.type: Easing.InQuad }
            NumberAnimation { target: root; property: "cw"; to: 0; duration: 180; easing.type: Easing.InQuad }
            NumberAnimation { target: root; property: "beadOpacity"; to: 0; duration: 180; easing.type: Easing.InQuad }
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
