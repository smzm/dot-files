import QtQuick
import ".."

// The reminder card of the shared popup: a message box, a time (after a delay,
// or at a clock time) and the reminders already waiting. It opens when the
// pointer rests on the reminder button, like the weather and calendar cards.
//
// Hovering never takes the keyboard: the popup window only asks for it once
// the card is clicked. A half-written reminder survives the popup closing, so
// moving the pointer away by accident loses nothing.
Rectangle {
    id: card

    property bool active: false

    // "in": after a delay. "at": at a clock time.
    property string mode: "in"
    // 0 = not chosen yet; the box is empty until a number is typed.
    property int minutes: 0
    // True for a moment after pressing "Add reminder": the button confirms
    // with "Added", then the card clears itself, ready for the next one. The
    // popup stays open.
    property bool adding: false
    property string atTime: "09:00"
    // Bumped while shown so the "in 42 min" line stays current.
    property int tick: 0

    // The popup stays open while a box is being typed into, even if the
    // pointer has left it.
    readonly property bool typing: input.activeFocus || custom.activeFocus
    readonly property bool canAdd: input.text.trim() !== ""
        && (mode === "at" || minutes >= 1)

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
        const now = Date.now()
        if (mode === "in")
            return now + Math.max(1, minutes) * 60000
        const parts = atTime.split(":")
        const target = new Date()
        target.setHours(Number(parts[0]), Number(parts[1]), 0, 0)
        // A time that has already passed today means tomorrow.
        if (target.getTime() <= now + 15000)
            target.setDate(target.getDate() + 1)
        return target.getTime()
    }

    function defaultAt() {
        const target = new Date(Date.now() + 3600000)
        target.setMinutes(Math.round(target.getMinutes() / 5) * 5, 0, 0)
        return Qt.formatDateTime(target, "HH:mm")
    }

    // Called each time the popup opens. A draft is kept; an empty card just
    // gets fresh defaults.
    function reset() {
        if (input.text.trim() === "") {
            mode = "in"
            minutes = 0
            atTime = defaultAt()
        }
    }

    function clearDraft() {
        input.text = ""
        custom.text = ""
        mode = "in"
        minutes = 0
        atTime = defaultAt()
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

    Component.onCompleted: atTime = defaultAt()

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

    // Steps the "at" time by whole hours or minutes (wraps around).
    function stepHours(delta) {
        const parts = atTime.split(":")
        const h = (Number(parts[0]) + delta + 24) % 24
        atTime = pad2(h) + ":" + parts[1]
    }

    function stepClockMinutes(delta) {
        const parts = atTime.split(":")
        const m = (Number(parts[1]) + delta + 60) % 60
        atTime = parts[0] + ":" + pad2(m)
    }

    function pad2(n) {
        return (n < 10 ? "0" : "") + n
    }

    // Scrolling the delay: fine steps when small, bigger ones above ten.
    function stepDelay(delta) {
        const next = delta > 0
            ? (minutes < 10 ? minutes + 1 : Math.floor(minutes / 5) * 5 + 5)
            : (minutes <= 10 ? minutes - 1 : Math.ceil(minutes / 5) * 5 - 5)
        minutes = Math.max(0, Math.min(99999, next))
        custom.text = minutes > 0 ? String(minutes) : ""
    }

    // One big number that rolls when it changes. Scroll over it, or use the
    // arrows that appear on hover. Touchpads send many tiny wheel events, so
    // they are added up until they make one notch.
    component Digit: Item {
        id: dg

        property string value: ""
        readonly property bool hovered: dgMouse.containsMouse
        signal step(int delta)

        property int lastDelta: 1
        property real acc: 0

        width: 56
        height: 44

        onValueChanged: roll.restart()

        Rectangle {
            anchors.fill: parent
            radius: 11
            color: dg.hovered ? "#1FFFFFFF" : "#14FFFFFF"
            border.width: 1
            border.color: dg.hovered ? Theme.accent : "transparent"

            Behavior on color { ColorAnimation { duration: 120 } }
            Behavior on border.color { ColorAnimation { duration: 120 } }
        }

        Text {
            id: num

            anchors.centerIn: parent
            text: dg.value
            color: Theme.text
            font.family: Theme.font
            font.pixelSize: 22
            font.weight: Font.Medium
        }

        ParallelAnimation {
            id: roll

            NumberAnimation {
                target: num; property: "anchors.verticalCenterOffset"
                from: -8 * dg.lastDelta; to: 0
                duration: 170; easing.type: Easing.OutCubic
            }
            NumberAnimation {
                target: num; property: "opacity"
                from: 0.2; to: 1
                duration: 170
            }
        }

        Text {
            anchors { horizontalCenter: parent.horizontalCenter; top: parent.top; topMargin: 1 }
            text: "▲"
            font.pixelSize: 7
            color: Theme.textMuted
            opacity: dg.hovered ? 1 : 0
            Behavior on opacity { NumberAnimation { duration: 120 } }
        }

        Text {
            anchors { horizontalCenter: parent.horizontalCenter; bottom: parent.bottom; bottomMargin: 1 }
            text: "▼"
            font.pixelSize: 7
            color: Theme.textMuted
            opacity: dg.hovered ? 1 : 0
            Behavior on opacity { NumberAnimation { duration: 120 } }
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

        // ---- when ----
        Segmented {
            width: parent.width
            model: [
                { id: "in", label: "In", icon: "timer" },
                { id: "at", label: "At a time", icon: "clock" }
            ]
            current: card.mode
            onPicked: id => card.mode = id
        }

        Item { width: 1; height: 12 }

        // One panel, always the same size, holding either the delay or the
        // clock time. The two cross-fade, so nothing resizes.
        Rectangle {
            id: timePanel

            width: parent.width
            height: 62
            radius: 12
            color: Theme.surface

            // "In": a number of minutes.
            Item {
                anchors.fill: parent
                opacity: card.mode === "in" ? 1 : 0
                visible: opacity > 0.01

                Behavior on opacity {
                    NumberAnimation { duration: 160; easing.type: Easing.InOutQuad }
                }

                Row {
                    anchors.centerIn: parent
                    spacing: 12

                    Rectangle {
                        width: 84
                        height: 44
                        radius: 11
                        color: customMouse.containsMouse || custom.activeFocus
                            ? "#1FFFFFFF" : "#14FFFFFF"
                        border.width: 1
                        border.color: custom.activeFocus ? Theme.accent : "transparent"

                        Behavior on color { ColorAnimation { duration: 120 } }
                        Behavior on border.color { ColorAnimation { duration: 120 } }

                        TextInput {
                            id: custom

                            anchors.fill: parent
                            horizontalAlignment: TextInput.AlignHCenter
                            verticalAlignment: TextInput.AlignVCenter
                            color: Theme.text
                            selectionColor: Theme.accent
                            selectedTextColor: Theme.text
                            font.family: Theme.font
                            font.pixelSize: 22
                            font.weight: Font.Medium
                            maximumLength: 5
                            inputMethodHints: Qt.ImhDigitsOnly
                            validator: IntValidator { bottom: 0; top: 99999 }
                            selectByMouse: true

                            onTextChanged: {
                                const value = parseInt(text, 10)
                                card.minutes = value > 0 ? value : 0
                            }

                            Keys.onReturnPressed: card.submit()
                            Keys.onEnterPressed: card.submit()
                            Keys.onEscapePressed: card.closeRequested()
                        }

                        Text {
                            anchors.centerIn: parent
                            visible: custom.text === ""
                            text: "—"
                            color: Theme.textMuted
                            font.family: Theme.font
                            font.pixelSize: 22
                        }

                        // Scroll over the box to change the number.
                        MouseArea {
                            id: customMouse

                            property real acc: 0

                            anchors.fill: parent
                            hoverEnabled: true
                            acceptedButtons: Qt.NoButton
                            onWheel: wheel => {
                                acc += wheel.angleDelta.y
                                while (Math.abs(acc) >= 120) {
                                    const d = acc > 0 ? 1 : -1
                                    card.stepDelay(d)
                                    acc -= d * 120
                                }
                                wheel.accepted = true
                            }
                        }
                    }

                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        text: "minutes"
                        color: Theme.textMuted
                        font.family: Theme.font
                        font.pixelSize: 12
                    }
                }
            }

            // "At a time": hours and minutes, each changed by scrolling.
            Item {
                anchors.fill: parent
                opacity: card.mode === "at" ? 1 : 0
                visible: opacity > 0.01

                Behavior on opacity {
                    NumberAnimation { duration: 160; easing.type: Easing.InOutQuad }
                }

                Row {
                    anchors.centerIn: parent
                    spacing: 8

                    Digit {
                        value: card.atTime.split(":")[0]
                        onStep: delta => card.stepHours(delta)
                    }

                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        text: ":"
                        color: Theme.textMuted
                        font.family: Theme.font
                        font.pixelSize: 26
                    }

                    Digit {
                        value: card.atTime.split(":")[1]
                        onStep: delta => card.stepClockMinutes(delta)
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
                if (card.mode === "in" && card.minutes < 1)
                    return "Type or scroll to set the minutes"
                const due = card.dueTime()
                return "Shows " + ReminderData.whenLabel(due)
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
