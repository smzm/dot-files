import QtQuick
import QtQuick.Shapes
import "../../common"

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
    readonly property bool typing: input.activeFocus || timerHours.editing || timerMinutes.editing
        || clockHours.editing || clockMinutes.editing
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

    // Typed values. Each one changes only its own part and the other display
    // follows, exactly like stepping does.
    function typeTimerHours(value) {
        setTimerMinutes(Math.max(0, value) * 60 + durationMinutePart)
    }

    function typeTimerMinutes(value) {
        setTimerMinutes(durationHours * 60 + Math.max(0, value))
    }

    function typeClockHours(value) {
        const target = new Date(dueAt > 0 ? dueAt : defaultDueAt())
        target.setHours(Math.max(0, Math.min(23, value)), target.getMinutes(), 0, 0)
        applyClockTarget(target)
    }

    function typeClockMinutes(value) {
        const target = new Date(dueAt > 0 ? dueAt : defaultDueAt())
        target.setMinutes(Math.max(0, Math.min(59, value)), 0, 0)
        applyClockTarget(target)
    }

    function pad2(n) {
        return (n < 10 ? "0" : "") + n
    }

    // One number tile that rolls when it changes.
    //   scroll / click the top or bottom edge   step up / down
    //   click the middle (or Tab to it)         type a number
    // While typing: Up / Down step, Enter or Tab confirm and move on, Shift+Tab
    // goes back, Escape cancels. Two digits move on by themselves.
    // Touchpads send many tiny wheel events, so they are added up until they
    // make one notch.
    //   split: draws a flip-clock hinge line across the tile (clock only).
    component Digit: Item {
        id: dg

        property string value: ""
        property color accent: Theme.accent
        property color tile: "#17232B"
        property color tileHover: "#263846"
        property color edge: "#26353D"
        property real tileRadius: 8
        property bool split: false
        property int minValue: 0
        property int maxValue: 99
        // Where Tab / Shift+Tab / a finished entry go: another Digit or the
        // message box.
        property var nextTile: null
        property var prevTile: null
        readonly property bool editing: entry.activeFocus
        readonly property bool hovered: dgMouse.containsMouse || dg.editing
        signal step(int delta)
        signal typed(int number)

        // Set once an entry has been applied or cancelled, so losing focus
        // afterwards does not apply it a second time.
        property bool settled: false

        function beginEdit() {
            settled = false
            entry.text = dg.value
            entry.forceActiveFocus()
            entry.selectAll()
        }

        function leave(target) {
            if (!target)
                return
            if (target.beginEdit)
                target.beginEdit()
            else
                target.forceActiveFocus()
        }

        // Applies what was typed, if it is a number, and stops editing.
        function finish(target) {
            const n = parseInt(entry.text, 10)
            settled = true
            if (!isNaN(n) && n !== parseInt(dg.value, 10))
                dg.typed(Math.max(dg.minValue, Math.min(dg.maxValue, n)))
            if (target)
                dg.leave(target)
            else
                entry.focus = false
        }

        property int lastDelta: 1
        property real acc: 0

        width: 30
        height: 40

        onValueChanged: {
            roll.restart()
            if (dg.editing) {
                entry.text = dg.value
                entry.selectAll()
            }
        }

        Rectangle {
            anchors.fill: parent
            radius: dg.tileRadius
            color: dg.hovered ? dg.tileHover : dg.tile
            border.width: 1
            border.color: dg.hovered ? dg.accent : dg.edge

            Behavior on color { ColorAnimation { duration: 110 } }
            Behavior on border.color { ColorAnimation { duration: 110 } }
        }

        Text {
            id: num

            visible: !dg.editing
            anchors.centerIn: parent
            text: dg.value
            color: dg.accent
            font.family: Theme.font
            font.pixelSize: 22 * Theme.fontScale
            font.weight: Font.Bold
            horizontalAlignment: Text.AlignHCenter
            verticalAlignment: Text.AlignVCenter
        }

        TextInput {
            id: entry

            anchors.fill: parent
            visible: dg.editing
            horizontalAlignment: TextInput.AlignHCenter
            verticalAlignment: TextInput.AlignVCenter
            color: dg.accent
            selectionColor: dg.accent
            selectedTextColor: dg.tile
            font.family: Theme.font
            font.pixelSize: 22 * Theme.fontScale
            font.weight: Font.Bold
            maximumLength: 2
            inputMethodHints: Qt.ImhDigitsOnly
            validator: RegularExpressionValidator { regularExpression: /[0-9]{0,2}/ }
            selectByMouse: false
            clip: true

            // Two digits are a complete entry: accept and move on.
            onTextEdited: {
                if (text.length >= 2 && !selectedText)
                    dg.finish(dg.nextTile)
            }

            // Clicking elsewhere keeps what was typed, like Enter does.
            onActiveFocusChanged: {
                if (!activeFocus && !dg.settled)
                    dg.finish(null)
            }

            Keys.onReturnPressed: dg.finish(dg.nextTile)
            Keys.onEnterPressed: dg.finish(dg.nextTile)
            Keys.onTabPressed: dg.finish(dg.nextTile)
            Keys.onBacktabPressed: dg.finish(dg.prevTile)
            Keys.onUpPressed: dg.step(1)
            Keys.onDownPressed: dg.step(-1)
            Keys.onEscapePressed: {
                dg.settled = true
                entry.focus = false
            }
        }

        // Flip-clock hinge: a dark seam with a faint highlight under it.
        Rectangle {
            visible: dg.split
            anchors { left: parent.left; right: parent.right; verticalCenter: parent.verticalCenter }
            anchors.leftMargin: 1
            anchors.rightMargin: 1
            height: 1.5
            color: "#D9000000"
        }

        Rectangle {
            visible: dg.split
            anchors { left: parent.left; right: parent.right; verticalCenter: parent.verticalCenter }
            anchors.leftMargin: 1
            anchors.rightMargin: 1
            anchors.verticalCenterOffset: 1.5
            height: 1
            color: "#14FFFFFF"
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
            anchors { horizontalCenter: parent.horizontalCenter; top: parent.top; topMargin: 2 }
            text: "▲"
            font.pixelSize: 6 * Theme.fontScale
            color: dg.accent
            opacity: dg.hovered ? 0.9 : 0
            Behavior on opacity { NumberAnimation { duration: 100 } }
        }

        Text {
            anchors { horizontalCenter: parent.horizontalCenter; bottom: parent.bottom; bottomMargin: 2 }
            text: "▼"
            font.pixelSize: 6 * Theme.fontScale
            color: dg.accent
            opacity: dg.hovered ? 0.9 : 0
            Behavior on opacity { NumberAnimation { duration: 100 } }
        }

        MouseArea {
            id: dgMouse

            anchors.fill: parent
            hoverEnabled: true
            cursorShape: mouseY > height * 0.3 && mouseY < height * 0.7 ? Qt.IBeamCursor : Qt.PointingHandCursor

            // Top edge steps up, bottom edge steps down, the middle types.
            onClicked: mouse => {
                if (mouse.y > height * 0.3 && mouse.y < height * 0.7) {
                    dg.beginEdit()
                    return
                }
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

    // TIMER emblem: a stopwatch ring that drains as the minutes in the hour
    // run down, with the stopwatch icon in the middle.
    component TimerDial: Item {
        id: td

        property real fraction: 0
        property color accent: "#6CB4FF"
        property color track: "#22364F"

        width: 46
        height: 46

        Behavior on fraction { NumberAnimation { duration: 220; easing.type: Easing.OutCubic } }

        Shape {
            anchors.fill: parent
            preferredRendererType: Shape.CurveRenderer

            ShapePath {
                strokeColor: td.track
                strokeWidth: 4
                fillColor: "transparent"
                capStyle: ShapePath.RoundCap

                PathAngleArc {
                    centerX: 23; centerY: 23
                    radiusX: 20; radiusY: 20
                    startAngle: -90
                    sweepAngle: 359.9
                }
            }

            ShapePath {
                strokeColor: td.accent
                strokeWidth: 4
                fillColor: "transparent"
                capStyle: ShapePath.RoundCap

                PathAngleArc {
                    centerX: 23; centerY: 23
                    radiusX: 20; radiusY: 20
                    startAngle: -90
                    sweepAngle: Math.max(0.1, 359.9 * Math.min(1, td.fraction))
                }
            }
        }

        Icon {
            anchors.centerIn: parent
            name: "timer"
            size: 18
            strokeWidth: 2
            color: td.accent
        }
    }

    // CLOCK emblem: a real analog face whose hands point at the due time.
    component ClockDial: Item {
        id: cd

        property int hours: 0
        property int minutes: 0
        property color accent: "#FFB547"
        property color face: "#160F07"
        property color rim: "#5A3F1E"

        width: 46
        height: 46

        Rectangle {
            anchors.fill: parent
            radius: width / 2
            color: cd.face
            border.width: 2
            border.color: cd.rim
        }

        Repeater {
            model: 12

            delegate: Item {
                required property int index

                anchors.fill: parent
                rotation: index * 30

                Rectangle {
                    readonly property bool major: index % 3 === 0

                    x: parent.width / 2 - width / 2
                    y: 4
                    width: major ? 2 : 1
                    height: major ? 5 : 3
                    radius: 0.5
                    color: major ? cd.accent : "#8A6A3A"
                }
            }
        }

        // Hour hand
        Item {
            anchors.fill: parent
            rotation: (cd.hours % 12) * 30 + cd.minutes * 0.5

            Behavior on rotation {
                RotationAnimation { duration: 200; direction: RotationAnimation.Shortest }
            }

            Rectangle {
                x: parent.width / 2 - width / 2
                y: parent.height / 2 - height + 2
                width: 3
                height: 11
                radius: 1.5
                color: cd.accent
            }
        }

        // Minute hand
        Item {
            anchors.fill: parent
            rotation: cd.minutes * 6

            Behavior on rotation {
                RotationAnimation { duration: 200; direction: RotationAnimation.Shortest }
            }

            Rectangle {
                x: parent.width / 2 - width / 2
                y: parent.height / 2 - height + 2
                width: 2
                height: 16
                radius: 1
                color: "#FFE1B0"
            }
        }

        Rectangle {
            anchors.centerIn: parent
            width: 5
            height: 5
            radius: 2.5
            color: cd.accent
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
                    name: "bell"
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
                font.pixelSize: 14 * Theme.fontScale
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
                font.pixelSize: 13 * Theme.fontScale
                maximumLength: 200
                selectByMouse: true
                clip: true

                Keys.onReturnPressed: card.submit()
                Keys.onEnterPressed: card.submit()
                Keys.onEscapePressed: card.closeRequested()
                Keys.onTabPressed: timerHours.beginEdit()
            }

            Text {
                anchors { left: parent.left; leftMargin: 14; verticalCenter: parent.verticalCenter }
                visible: input.text === "" && input.preeditText === ""
                text: "Remind me to…"
                color: Theme.textMuted
                font.family: Theme.font
                font.pixelSize: 13 * Theme.fontScale
            }
        }

        Item { width: 1; height: 14 }

        // ---- synchronized TIMER (in how long) and CLOCK (at what time) ----
        // Both edit the same dueAt timestamp. They are built as two different
        // objects, not two colour variants of one: the timer is a blue
        // stopwatch ring with h / m units; the clock is an amber analog face
        // with flip-clock tiles and a blinking colon.
        Item {
            id: timePanel

            width: parent.width
            height: 68 + 14 + 68

            // ---------- TIMER ----------
            Rectangle {
                id: timerPanel

                width: parent.width
                height: 68
                radius: 14
                color: "#111C2B"
                border.width: 1
                border.color: "#27415F"

                TimerDial {
                    id: timerDial

                    anchors { left: parent.left; leftMargin: 11; verticalCenter: parent.verticalCenter }
                    accent: "#6CB4FF"
                    track: "#22364F"
                    fraction: {
                        const m = card.durationMinutePart
                        return (m === 0 && card.durationHours > 0) ? 1 : m / 60
                    }
                }

                Column {
                    anchors { left: timerDial.right; leftMargin: 11; verticalCenter: parent.verticalCenter }
                    spacing: 3

                    Text {
                        text: "TIMER"
                        color: "#8CC4FF"
                        font.family: Theme.font
                        font.pixelSize: 12 * Theme.fontScale
                        font.weight: Font.Bold
                        font.letterSpacing: 1.4
                    }

                    Text {
                        text: "Remind me in"
                        color: "#7F96B2"
                        font.family: Theme.font
                        font.pixelSize: 10 * Theme.fontScale
                    }
                }

                Row {
                    anchors { right: parent.right; rightMargin: 12; verticalCenter: parent.verticalCenter }
                    spacing: 4

                    Digit {
                        id: timerHours
                        maxValue: 99
                        prevTile: input
                        nextTile: timerMinutes
                        onTyped: n => card.typeTimerHours(n)
                        value: card.pad2(card.durationHours)
                        accent: "#9CCBFF"
                        tile: "#0B1522"
                        tileHover: "#1B2D44"
                        edge: "#25405E"
                        tileRadius: 10
                        onStep: delta => card.stepTimerHours(delta)
                    }

                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        anchors.verticalCenterOffset: 6
                        text: "h"
                        color: "#6CB4FF"
                        font.family: Theme.font
                        font.pixelSize: 12 * Theme.fontScale
                        font.weight: Font.DemiBold
                    }

                    Item { width: 3; height: 1 }

                    Digit {
                        id: timerMinutes
                        maxValue: 59
                        prevTile: timerHours
                        nextTile: clockHours
                        onTyped: n => card.typeTimerMinutes(n)
                        value: card.pad2(card.durationMinutePart)
                        accent: "#9CCBFF"
                        tile: "#0B1522"
                        tileHover: "#1B2D44"
                        edge: "#25405E"
                        tileRadius: 10
                        onStep: delta => card.stepTimerMinutes(delta)
                    }

                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        anchors.verticalCenterOffset: 6
                        text: "m"
                        color: "#6CB4FF"
                        font.family: Theme.font
                        font.pixelSize: 12 * Theme.fontScale
                        font.weight: Font.DemiBold
                    }
                }
            }

            // ---------- link: both rows describe the same moment ----------
            Item {
                id: linkBadge

                y: 68 + 7 - 9
                anchors.horizontalCenter: parent.horizontalCenter
                width: 18
                height: 18
                z: 2

                Rectangle {
                    anchors.fill: parent
                    radius: 9
                    color: Theme.bg
                    border.width: 1
                    border.color: "#3A3A3F"
                }

                Rectangle {
                    anchors.centerIn: parent
                    anchors.verticalCenterOffset: -2.5
                    width: 8
                    height: 1.5
                    radius: 0.75
                    color: "#A1A1A6"
                }

                Rectangle {
                    anchors.centerIn: parent
                    anchors.verticalCenterOffset: 2.5
                    width: 8
                    height: 1.5
                    radius: 0.75
                    color: "#A1A1A6"
                }
            }

            // ---------- CLOCK ----------
            Rectangle {
                id: clockPanel

                y: 68 + 14
                width: parent.width
                height: 68
                radius: 14
                color: "#241B10"
                border.width: 1
                border.color: "#5A4022"

                ClockDial {
                    id: clockDial

                    anchors { left: parent.left; leftMargin: 11; verticalCenter: parent.verticalCenter }
                    hours: card.targetHours
                    minutes: card.targetMinutePart
                }

                Column {
                    anchors { left: clockDial.right; leftMargin: 11; verticalCenter: parent.verticalCenter }
                    spacing: 3

                    Text {
                        text: "CLOCK"
                        color: "#FFC56B"
                        font.family: Theme.font
                        font.pixelSize: 12 * Theme.fontScale
                        font.weight: Font.Bold
                        font.letterSpacing: 1.4
                    }

                    Text {
                        text: "Remind me at"
                        color: "#A58E6C"
                        font.family: Theme.font
                        font.pixelSize: 10 * Theme.fontScale
                    }
                }

                Row {
                    anchors { right: parent.right; rightMargin: 12; verticalCenter: parent.verticalCenter }
                    spacing: 4

                    Digit {
                        id: clockHours
                        maxValue: 23
                        prevTile: timerMinutes
                        nextTile: clockMinutes
                        onTyped: n => card.typeClockHours(n)
                        value: card.pad2(card.targetHours)
                        accent: "#FFC56B"
                        tile: "#160F07"
                        tileHover: "#33240F"
                        edge: "#5A3F1E"
                        tileRadius: 4
                        split: true
                        onStep: delta => card.stepClockHours(delta)
                    }

                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        anchors.verticalCenterOffset: -1
                        text: ":"
                        color: "#FFB547"
                        font.family: Theme.font
                        font.pixelSize: 22 * Theme.fontScale
                        font.weight: Font.Bold

                        SequentialAnimation on opacity {
                            loops: Animation.Infinite
                            running: card.active
                            NumberAnimation { to: 0.3; duration: 500 }
                            NumberAnimation { to: 1; duration: 500 }
                        }
                    }

                    Digit {
                        id: clockMinutes
                        maxValue: 59
                        prevTile: clockHours
                        nextTile: input
                        onTyped: n => card.typeClockMinutes(n)
                        value: card.pad2(card.targetMinutePart)
                        accent: "#FFC56B"
                        tile: "#160F07"
                        tileHover: "#33240F"
                        edge: "#5A3F1E"
                        tileRadius: 4
                        split: true
                        onStep: delta => card.stepClockMinutes(delta)
                    }
                }
            }
        }

        Item { width: 1; height: 12 }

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
            font.pixelSize: 11 * Theme.fontScale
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
                        font.pixelSize: 13 * Theme.fontScale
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
                        font.pixelSize: 13 * Theme.fontScale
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
                    font.pixelSize: 10 * Theme.fontScale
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
                            font.pixelSize: 12 * Theme.fontScale
                            elide: Text.ElideRight
                        }

                        Text {
                            id: whenText

                            anchors { right: removeBtn.left; rightMargin: 6; verticalCenter: parent.verticalCenter }
                            text: ReminderData.whenLabel(row.modelData.due)
                            color: Theme.textMuted
                            font.family: Theme.font
                            font.pixelSize: 11 * Theme.fontScale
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
