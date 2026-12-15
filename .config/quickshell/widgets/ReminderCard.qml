import QtQuick
import ".."

// The reminder card of the shared popup: a message, one synchronized timer / due-time
// control, and the reminders already waiting. The duration and wall-clock time
// are two views of the same due timestamp, so changing either updates the other.
//
// Hovering never takes the keyboard: the popup window only asks for it once
// the card is clicked. A half-written reminder survives the popup closing, so
// moving the pointer away by accident loses nothing.
Rectangle {
    id: card

    property bool active: false

    // A single due timestamp drives both the countdown and the wall-clock
    // display. Editing either side updates this value and therefore the other.
    property double dueAt: 0
    property bool adding: false
    property int tick: 0

    readonly property int maxDurationMinutes: 99 * 60 + 59
    readonly property int remainingMinutes: {
        card.tick
        if (dueAt <= 0)
            return 0
        return Math.max(0, Math.min(maxDurationMinutes,
            Math.ceil((dueAt - Date.now()) / 60000)))
    }
    readonly property int durationHours: Math.floor(remainingMinutes / 60)
    readonly property int durationMinutePart: remainingMinutes % 60
    readonly property int targetHours: dueAt > 0 ? new Date(dueAt).getHours() : 0
    readonly property int targetMinutePart: dueAt > 0 ? new Date(dueAt).getMinutes() : 0

    // The popup stays open while the message field is being typed into, even
    // if the pointer has left it.
    readonly property bool typing: input.activeFocus
    readonly property bool canAdd: {
        card.tick
        return input.text.trim() !== "" && dueAt > Date.now()
    }

    // Asks the popup to close (Escape, Cancel, the close button, after adding).
    signal closeRequested()

    // ---- sizes ----
    // The card's layout is animated, but its size is reported as the final
    // size so the popup frame can animate to it at the same pace.
    readonly property int pad: 18
    readonly property int upcomingRows: Math.min(4, ReminderData.upcoming.length)

    function upcomingHeight(rows) {
        // divider gap + "UPCOMING" label + one 30 px row (and 2 px gap) each
        return rows > 0 ? 18 + upLabel.implicitHeight + rows * 32 : 0
    }

    implicitWidth: 340
    implicitHeight: content.implicitHeight - upcomingHolder.height
        + upcomingHeight(upcomingRows) + pad * 2
    // The popup window keeps room for four waiting reminders, so adding or
    // removing one animates the frame and never resizes the layer surface.
    readonly property real windowHeight: implicitHeight
        - upcomingHeight(upcomingRows) + upcomingHeight(4)

    radius: 18
    color: Theme.bg
    border.width: 1
    border.color: Theme.border

    function dueTime() {
        return dueAt
    }

    function defaultDueAt() {
        const now = Date.now()
        const target = new Date(now + 3600000)
        target.setMinutes(Math.round(target.getMinutes() / 5) * 5, 0, 0)
        if (target.getTime() <= now)
            target.setDate(target.getDate() + 1)
        return target.getTime()
    }

    function reset() {
        if (input.text.trim() === "")
            dueAt = defaultDueAt()
    }

    function clearDraft() {
        input.text = ""
        dueAt = defaultDueAt()
    }

    function submit() {
        if (!canAdd || adding)
            return
        ReminderData.add(input.text.trim(), dueTime())
        adding = true
        closeTimer.restart()
    }

    // Let the "Added" confirmation be seen, then clear for the next one.
    Timer {
        id: closeTimer
        interval: 900
        onTriggered: {
            card.adding = false
            card.clearDraft()
        }
    }

    Component.onCompleted: dueAt = defaultDueAt()

    Shortcut {
        sequence: "Escape"
        enabled: card.active
        onActivated: card.closeRequested()
    }

    Timer {
        interval: 15000
        repeat: true
        running: card.active
        onTriggered: card.tick++
    }

    function clampDuration(value) {
        return Math.max(1, Math.min(maxDurationMinutes, Math.round(value)))
    }

    // Timer edits are relative to the current moment. The displayed clock is
    // derived from this same timestamp and updates immediately.
    function setTimerMinutes(value) {
        const duration = clampDuration(value)
        dueAt = Date.now() + duration * 60000
    }

    function stepTimerHours(delta) {
        setTimerMinutes(remainingMinutes + delta * 60)
    }

    function stepTimerMinutes(delta) {
        setTimerMinutes(remainingMinutes + delta)
    }

    // Clock edits move the due timestamp; the remaining timer is then
    // recalculated from it. Keep edits in the future, rolling into tomorrow
    // when the selected wall-clock time has already passed today.
    function applyClockTarget(target) {
        const now = Date.now()
        if (target.getTime() <= now + 15000)
            target.setDate(target.getDate() + 1)
        const maxDue = now + maxDurationMinutes * 60000
        dueAt = Math.min(target.getTime(), maxDue)
    }

    function stepClockHours(delta) {
        const target = new Date(dueAt > 0 ? dueAt : defaultDueAt())
        target.setHours(target.getHours() + delta, target.getMinutes(), 0, 0)
        applyClockTarget(target)
    }

    function stepClockMinutes(delta) {
        const target = new Date(dueAt > 0 ? dueAt : defaultDueAt())
        target.setMinutes(target.getMinutes() + delta, 0, 0)
        applyClockTarget(target)
    }

    function pad2(n) {
        return (n < 10 ? "0" : "") + n
    }

    // One big number that rolls when it changes. Scroll over it, or use the
    // arrows that appear on hover. Touchpads send many tiny wheel events, so
    // they are added up until they make one notch.
    component Digit: Item {
        id: dg

        property string value: ""
        property color accent: Theme.accent
        readonly property bool hovered: dgMouse.containsMouse
        signal step(int delta)

        property int lastDelta: 1
        property real acc: 0

        width: 28
        height: 34

        onValueChanged: roll.restart()

        Rectangle {
            anchors.fill: parent
            radius: 6
            color: dg.hovered ? "#263846" : "#17232B"
            border.width: 1
            border.color: dg.hovered ? dg.accent : "#26353D"

            Behavior on color { ColorAnimation { duration: 110 } }
            Behavior on border.color { ColorAnimation { duration: 110 } }
        }

        Text {
            id: num

            anchors.centerIn: parent
            text: dg.value
            color: dg.accent
            font.family: Theme.font
            font.pixelSize: 20
            font.weight: Font.Bold
            horizontalAlignment: Text.AlignHCenter
            verticalAlignment: Text.AlignVCenter
        }

        ParallelAnimation {
            id: roll

            NumberAnimation {
                target: num; property: "anchors.verticalCenterOffset"
                from: -6 * dg.lastDelta; to: 0
                duration: 150; easing.type: Easing.OutCubic
            }
            NumberAnimation {
                target: num; property: "opacity"
                from: 0.25; to: 1
                duration: 150
            }
        }

        Text {
            anchors { horizontalCenter: parent.horizontalCenter; top: parent.top; topMargin: 1 }
            text: "▲"
            font.pixelSize: 6
            color: dg.accent
            opacity: dg.hovered ? 0.9 : 0
            Behavior on opacity { NumberAnimation { duration: 100 } }
        }

        Text {
            anchors { horizontalCenter: parent.horizontalCenter; bottom: parent.bottom; bottomMargin: 1 }
            text: "▼"
            font.pixelSize: 6
            color: dg.accent
            opacity: dg.hovered ? 0.9 : 0
            Behavior on opacity { NumberAnimation { duration: 100 } }
        }

        MouseArea {
            id: dgMouse

            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor

            // Top half steps up, bottom half steps down.
            onClicked: mouse => {
                dg.lastDelta = mouse.y < height / 2 ? 1 : -1
                dg.step(dg.lastDelta)
            }

            onWheel: wheel => {
                dg.acc += wheel.angleDelta.y
                while (Math.abs(dg.acc) >= 120) {
                    dg.lastDelta = dg.acc > 0 ? 1 : -1
                    dg.step(dg.lastDelta)
                    dg.acc -= dg.lastDelta * 120
                }
                wheel.accepted = true
            }
        }
    }

    Column {
        id: content

        x: card.pad
        y: card.pad
        width: parent.width - card.pad * 2
        // All gaps are explicit spacers, so a part that collapses takes its
        // gap with it and nothing jumps at the end of an animation.
        spacing: 0

        // ---- header ----
        Item {
            width: parent.width
            height: 30

            Rectangle {
                id: badge

                width: 30
                height: 30
                radius: 10
                color: "#330A84FF"

                Icon {
                    anchors.centerIn: parent
                    name: "timer"
                    size: 16
                    strokeWidth: 2
                    color: Theme.accent
                }
            }

            Text {
                anchors { left: badge.right; leftMargin: 10; verticalCenter: parent.verticalCenter }
                text: "New reminder"
                color: Theme.text
                font.family: Theme.font
                font.pixelSize: 14
                font.weight: Font.DemiBold
            }

        }

        Item { width: 1; height: 16 }

        // ---- message ----
        Rectangle {
            width: parent.width
            height: 42
            radius: 12
            color: Theme.surface
            border.width: 1
            border.color: input.activeFocus ? Theme.accent : Theme.border

            Behavior on border.color { ColorAnimation { duration: 110 } }

            TextInput {
                id: input

                anchors { fill: parent; leftMargin: 14; rightMargin: 14 }
                verticalAlignment: TextInput.AlignVCenter
                color: Theme.text
                selectionColor: Theme.accent
                selectedTextColor: Theme.text
                font.family: Theme.font
                font.pixelSize: 13
                maximumLength: 200
                selectByMouse: true
                clip: true

                Keys.onReturnPressed: card.submit()
                Keys.onEnterPressed: card.submit()
                Keys.onEscapePressed: card.closeRequested()
            }

            Text {
                anchors { left: parent.left; leftMargin: 14; verticalCenter: parent.verticalCenter }
                visible: input.text === "" && input.preeditText === ""
                text: "Remind me to…"
                color: Theme.textMuted
                font.family: Theme.font
                font.pixelSize: 13
            }
        }

        Item { width: 1; height: 14 }

        // ---- synchronized countdown and digital due-time clock ----
        // Both displays edit the same dueAt timestamp, but use distinct
        // surfaces, labels, icons, and colours so their purposes are obvious.
        Rectangle {
            id: timePanel

            width: parent.width
            height: 132
            color: "transparent"

            Column {
                anchors.fill: parent
                spacing: 8

                // Remaining duration: cool blue, clearly labelled as a timer.
                Rectangle {
                    width: parent.width
                    height: 62
                    radius: 12
                    color: "#151F2C"
                    border.width: 1
                    border.color: "#2A3E57"

                    Row {
                        anchors.fill: parent
                        anchors.margins: 8
                        spacing: 8

                        Rectangle {
                            width: 30
                            height: 36
                            radius: 9
                            anchors.verticalCenter: parent.verticalCenter
                            color: "#263D5B"

                            Icon {
                                anchors.centerIn: parent
                                name: "timer"
                                size: 15
                                strokeWidth: 2
                                color: "#91BEFF"
                            }
                        }

                        Column {
                            width: 82
                            anchors.verticalCenter: parent.verticalCenter
                            spacing: 3

                            Text {
                                text: "TIME LEFT"
                                color: "#A9CBFF"
                                font.family: Theme.font
                                font.pixelSize: 10
                                font.weight: Font.Bold
                                font.letterSpacing: 0.7
                            }

                            Text {
                                text: "COUNTDOWN"
                                color: "#8296AF"
                                font.family: Theme.font
                                font.pixelSize: 8
                                font.weight: Font.Medium
                                font.letterSpacing: 0.6
                            }
                        }

                        Rectangle {
                            width: 142
                            height: 42
                            anchors.verticalCenter: parent.verticalCenter
                            radius: 9
                            color: "#0C141E"
                            border.width: 1
                            border.color: "#263A50"

                            Row {
                                anchors.centerIn: parent
                                spacing: 2

                                Digit {
                                    value: card.pad2(card.durationHours)
                                    accent: "#9CC8FF"
                                    onStep: delta => card.stepTimerHours(delta)
                                }

                                Text {
                                    anchors.verticalCenter: parent.verticalCenter
                                    text: ":"
                                    color: "#83A9D4"
                                    font.family: Theme.font
                                    font.pixelSize: 22
                                    font.weight: Font.Bold
                                }

                                Digit {
                                    value: card.pad2(card.durationMinutePart)
                                    accent: "#9CC8FF"
                                    onStep: delta => card.stepTimerMinutes(delta)
                                }
                            }
                        }
                    }
                }

                // Wall-clock due time: mint digital-clock display and explicit
                // local-time label. Its blinking colon reinforces the clock cue.
                Rectangle {
                    width: parent.width
                    height: 62
                    radius: 12
                    color: "#122521"
                    border.width: 1
                    border.color: "#285448"

                    Row {
                        anchors.fill: parent
                        anchors.margins: 8
                        spacing: 8

                        Rectangle {
                            width: 30
                            height: 36
                            radius: 9
                            anchors.verticalCenter: parent.verticalCenter
                            color: "#1B4038"

                            Icon {
                                anchors.centerIn: parent
                                name: "clock"
                                size: 15
                                strokeWidth: 2
                                color: "#75E2C2"
                            }
                        }

                        Column {
                            width: 82
                            anchors.verticalCenter: parent.verticalCenter
                            spacing: 3

                            Text {
                                text: "DUE TIME"
                                color: "#8BE5CB"
                                font.family: Theme.font
                                font.pixelSize: 10
                                font.weight: Font.Bold
                                font.letterSpacing: 0.7
                            }

                            Text {
                                text: "LOCAL CLOCK · 24H"
                                color: "#7DA99C"
                                font.family: Theme.font
                                font.pixelSize: 8
                                font.weight: Font.Medium
                                font.letterSpacing: 0.2
                            }
                        }

                        Rectangle {
                            width: 142
                            height: 42
                            anchors.verticalCenter: parent.verticalCenter
                            radius: 9
                            color: "#091713"
                            border.width: 1
                            border.color: "#245044"

                            Row {
                                anchors.centerIn: parent
                                spacing: 2

                                Digit {
                                    value: card.pad2(card.targetHours)
                                    accent: "#8AF0CE"
                                    onStep: delta => card.stepClockHours(delta)
                                }

                                Text {
                                    anchors.verticalCenter: parent.verticalCenter
                                    text: ":"
                                    color: "#67C9A8"
                                    font.family: Theme.font
                                    font.pixelSize: 22
                                    font.weight: Font.Bold

                                    SequentialAnimation on opacity {
                                        loops: Animation.Infinite
                                        NumberAnimation { to: 0.35; duration: 500 }
                                        NumberAnimation { to: 1; duration: 500 }
                                    }
                                }

                                Digit {
                                    value: card.pad2(card.targetMinutePart)
                                    accent: "#8AF0CE"
                                    onStep: delta => card.stepClockMinutes(delta)
                                }
                            }
                        }
                    }
                }
            }
        }

        Item { width: 1; height: 10 }

        // ---- summary ----
        Text {
            width: parent.width
            horizontalAlignment: Text.AlignHCenter
            text: {
                card.tick
                const due = card.dueTime()
                if (due <= Date.now())
                    return "Choose a future time"
                return "Reminder at " + ReminderData.whenLabel(due)
                    + "  ·  in " + ReminderData.inLabel(due - Date.now())
            }
            color: Theme.textMuted
            font.family: Theme.font
            font.pixelSize: 11
        }

        Item { width: 1; height: 14 }

        // ---- buttons: two equal halves ----
        Row {
            width: parent.width
            spacing: 8

            Button {
                width: (parent.width - 8) / 2
                label: "Cancel"
                kind: "tonal"
                onClicked: {
                    card.clearDraft()
                    card.closeRequested()
                }
            }

            // Blue "Add reminder" that turns green "Added" and back, with the
            // colour and the two labels cross-fading.
            Rectangle {
                id: addBtn

                width: (parent.width - 8) / 2
                height: 38
                radius: 11
                antialiasing: true
                opacity: (card.canAdd || card.adding) ? 1 : 0.4
                scale: addMouse.pressed && card.canAdd ? 0.98 : 1
                color: card.adding ? "#30D158"
                    : (addMouse.containsMouse && card.canAdd ? "#2A93FF" : Theme.accent)

                Behavior on color { ColorAnimation { duration: 260; easing.type: Easing.InOutQuad } }
                Behavior on opacity { NumberAnimation { duration: 160 } }
                Behavior on scale { NumberAnimation { duration: 90 } }

                Row {
                    anchors.centerIn: parent
                    spacing: 8
                    opacity: card.adding ? 0 : 1

                    Behavior on opacity { NumberAnimation { duration: 180 } }

                    Icon {
                        anchors.verticalCenter: parent.verticalCenter
                        name: "check"
                        size: 16
                        color: "#FFFFFF"
                    }

                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        text: "Add reminder"
                        color: "#FFFFFF"
                        font.family: Theme.font
                        font.pixelSize: 13
                        font.weight: Font.Medium
                    }
                }

                Row {
                    anchors.centerIn: parent
                    spacing: 8
                    opacity: card.adding ? 1 : 0
                    scale: card.adding ? 1 : 0.85

                    Behavior on opacity { NumberAnimation { duration: 180 } }
                    Behavior on scale { NumberAnimation { duration: 220; easing.type: Easing.OutBack } }

                    Icon {
                        anchors.verticalCenter: parent.verticalCenter
                        name: "check"
                        size: 16
                        strokeWidth: 2.6
                        color: "#FFFFFF"
                    }

                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        text: "Added"
                        color: "#FFFFFF"
                        font.family: Theme.font
                        font.pixelSize: 13
                        font.weight: Font.Medium
                    }
                }

                MouseArea {
                    id: addMouse

                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: card.canAdd ? Qt.PointingHandCursor : Qt.ArrowCursor
                    onClicked: card.submit()
                }
            }
        }

        // ---- waiting reminders ----
        // Grows and shrinks as reminders come and go; its top gap is part of
        // it, so it vanishes completely when there is nothing waiting.
        Item {
            id: upcomingHolder

            width: parent.width
            height: card.upcomingHeight(card.upcomingRows)
            clip: true
            opacity: card.upcomingRows > 0 ? 1 : 0

            Behavior on height {
                NumberAnimation { duration: 220; easing.type: Easing.OutCubic }
            }

            Behavior on opacity {
                NumberAnimation { duration: 160 }
            }

            Rectangle {
                y: 8
                width: parent.width
                height: 1
                color: Theme.border
            }

            Column {
                y: 18
                width: parent.width
                spacing: 2

                Text {
                    id: upLabel

                    leftPadding: 4
                    bottomPadding: 4
                    text: "UPCOMING"
                    color: Theme.textMuted
                    font.family: Theme.font
                    font.pixelSize: 10
                    font.weight: Font.DemiBold
                    font.letterSpacing: 0.8
                }

                Repeater {
                    model: ReminderData.upcoming.slice(0, 4)

                    delegate: Item {
                        id: row

                        required property var modelData

                        width: parent.width
                        height: 30

                        Text {
                            anchors { left: parent.left; leftMargin: 4; verticalCenter: parent.verticalCenter }
                            width: parent.width - whenText.implicitWidth - 44
                            text: row.modelData.text
                            color: Theme.text
                            font.family: Theme.font
                            font.pixelSize: 12
                            elide: Text.ElideRight
                        }

                        Text {
                            id: whenText

                            anchors { right: removeBtn.left; rightMargin: 6; verticalCenter: parent.verticalCenter }
                            text: ReminderData.whenLabel(row.modelData.due)
                            color: Theme.textMuted
                            font.family: Theme.font
                            font.pixelSize: 11
                        }

                        IconButton {
                            id: removeBtn

                            anchors { right: parent.right; verticalCenter: parent.verticalCenter }
                            size: 24
                            iconSize: 12
                            icon: "close"
                            iconColor: Theme.textMuted
                            onClicked: ReminderData.remove(row.modelData.id)
                        }
                    }
                }
            }
        }
    }
}
