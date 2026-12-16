import QtQuick
import QtQuick.Shapes
import ".."
import "SchedulerUtils.js" as SchedulerUtils

// The daily timeline: a single vertical column of hours with scheduled
// project/module/task blocks laid into lanes. Everything scrolls inside the
// fixed card; the page itself never changes size.
Item {
    id: root

    property var controller
    property var pageData: ({})

    property int dayOffset: 0
    property bool initialScrollDone: false
    property int nowMinutes: {
        const n = new Date()
        return n.getHours() * 60 + n.getMinutes()
    }
    readonly property int currentHour: Math.floor(nowMinutes / 60)
    readonly property string dayKey: SchedulerUtils.keyForOffset(dayOffset)
    readonly property var blocks: SchedulerUtils.timelineBlocks(
        SchedulerData.projects, SchedulerData.sched, dayKey)
    readonly property var stats: SchedulerUtils.dayStats(
        SchedulerData.projects, SchedulerData.sched, dayKey)
    readonly property bool isToday: dayOffset === 0

    readonly property real gutter: 52
    readonly property real blockLeft: 64
    readonly property real blockRight: 12
    readonly property real hourHeight: 64
    readonly property real topPad: 20
    readonly property real bottomPad: 26

    function reset() {
        initialScrollDone = false
        if (dayOffset !== 0) {
            dayOffset = 0
        } else {
            Qt.callLater(scrollToFocus, true)
        }
    }

    function stepDay(delta) {
        const next = dayOffset + delta
        if (next > 30 || next < -60)
            return
        dayOffset = next
    }

    function scrollToFocus(animated) {
        const maxY = Math.max(0, flick.contentHeight - flick.height)
        let target = topPad
        if (blocks.length > 0) {
            const first = blocks[0]
            const firstY = topPad + first.start / 60 * hourHeight
            const nowMin = nowMinutes
            const nowY = topPad + nowMin / 60 * hourHeight
            const focusY = (isToday && nowMin >= first.start && nowMin <= first.start + first.dur + 120)
                ? Math.min(firstY, nowY) : firstY
            target = focusY - 76
        } else if (isToday) {
            target = topPad + nowMinutes / 60 * hourHeight - 150
        } else {
            target = 6 * hourHeight
        }
        target = Math.max(0, Math.min(maxY, target))
        if (animated) {
            scrollAnim.stop()
            scrollAnim.from = flick.contentY
            scrollAnim.to = target
            scrollAnim.start()
        } else {
            flick.contentY = target
        }
    }

    onDayKeyChanged: {
        if (root.controller)
            root.controller.syncSelectedDay(root.dayOffset)
        dayFade.restart()
        Qt.callLater(scrollToFocus, true)
    }

    onBlocksChanged: {
        if (!initialScrollDone && (blocks.length > 0 || SchedulerData.loaded)) {
            initialScrollDone = true
            Qt.callLater(scrollToFocus, false)
        }
    }

    onControllerChanged: {
        if (controller) {
            initialScrollDone = false
            if (blocks.length > 0 || SchedulerData.loaded)
                Qt.callLater(scrollToFocus, false)
        }
    }

    Connections {
        target: root.controller
        ignoreUnknownSignals: true
        function onSessionChanged() {
            root.initialScrollDone = false
            if (root.dayOffset !== 0)
                root.dayOffset = 0
            else if (root.controller)
                root.controller.syncSelectedDay(0)
            Qt.callLater(root.scrollToFocus, false)
        }
    }

    Component.onCompleted: {
        if (SchedulerData.loaded)
            initialScrollDone = true
        Qt.callLater(scrollToFocus, false)
    }

    Timer {
        interval: 30000
        running: true
        repeat: true
        onTriggered: root.refreshNow()
    }

    function refreshNow() {
        const n = new Date()
        nowMinutes = n.getHours() * 60 + n.getMinutes()
    }

    NumberAnimation {
        id: scrollAnim
        target: flick
        property: "contentY"
        duration: 420
        easing.type: Easing.OutCubic
    }

    // ---- date toolbar ----

    Item {
        id: toolbar
        anchors { left: parent.left; right: parent.right; top: parent.top }
        height: 62

        component DayArrow: Rectangle {
            id: arrow
            property string icon: "chevronleft"
            property bool enabled: true
            width: 30; height: 30
            radius: 10
            color: mouse.containsMouse && arrow.enabled ? Theme.surfaceHover : Theme.surface
            opacity: arrow.enabled ? 1 : 0.35
            scale: mouse.pressed ? 0.92 : 1
            Behavior on color { ColorAnimation { duration: 120 } }
            Behavior on scale { NumberAnimation { duration: 90 } }
            Icon {
                anchors.centerIn: parent
                name: arrow.icon
                size: 14
                strokeWidth: 2.2
                color: mouse.containsMouse ? Theme.text : Theme.textMuted
            }
            MouseArea {
                id: mouse
                anchors.fill: parent
                hoverEnabled: true
                enabled: arrow.enabled
                cursorShape: Qt.PointingHandCursor
                onClicked: arrow.clicked()
            }
            signal clicked()
        }

        DayArrow {
            id: prev
            anchors { left: parent.left; leftMargin: 14; verticalCenter: parent.verticalCenter }
            icon: "chevronleft"
            onClicked: root.stepDay(-1)
        }

        Item {
            anchors {
                left: prev.right; leftMargin: 10
                right: todaySlot.left; rightMargin: 8
                verticalCenter: parent.verticalCenter
            }
            height: 40

            Text {
                id: title
                anchors { left: parent.left; right: parent.right; top: parent.top }
                text: SchedulerUtils.dayLabel(root.dayOffset)
                color: Theme.text
                font.family: Theme.font
                font.pixelSize: 17
                font.weight: Font.DemiBold
                elide: Text.ElideRight
            }
            Text {
                anchors { left: parent.left; right: parent.right; top: title.bottom; topMargin: 2 }
                text: {
                    const shortDate = SchedulerUtils.dateSubLabel(root.dayOffset)
                    const count = root.stats.count
                    const parts = count > 0
                        ? count + (count === 1 ? " item" : " items")
                          + "  ·  " + SchedulerUtils.durationLabel(root.stats.minutes)
                        : "No scheduled items"
                    // Today / Yesterday / Tomorrow don't carry the date in the
                    // title, so the subtitle supplies it. Named weekdays already
                    // show the date, and repeating it there just adds noise.
                    if (root.dayOffset === 0 || root.dayOffset === -1 || root.dayOffset === 1)
                        return shortDate + "  ·  " + parts
                    return parts
                }
                color: Theme.textMuted
                font.family: Theme.font
                font.pixelSize: 10
                elide: Text.ElideRight
            }
        }

        // Reserve this slot at all times so the header never shifts when the
        // Today shortcut fades in on another day.
        Item {
            id: todaySlot
            anchors { right: next.left; rightMargin: 6; verticalCenter: parent.verticalCenter }
            width: 52
            height: 26

            Rectangle {
                anchors.centerIn: parent
                width: 48; height: 24
                radius: 8
                color: todayMouse.containsMouse ? Theme.alpha(Theme.accent, 0.28)
                    : Theme.alpha(Theme.accent, 0.14)
                border.width: 1
                border.color: Theme.alpha(Theme.accent, 0.34)
                opacity: root.dayOffset === 0 ? 0 : 1
                scale: root.dayOffset === 0 ? 0.88 : 1
                visible: opacity > 0.01

                Behavior on opacity { NumberAnimation { duration: 180 } }
                Behavior on scale { NumberAnimation { duration: 220; easing.type: Easing.OutCubic } }
                Behavior on color { ColorAnimation { duration: 110 } }

                Text {
                    anchors.centerIn: parent
                    text: "Today"
                    color: Theme.text
                    font.family: Theme.font
                    font.pixelSize: 10
                    font.weight: Font.DemiBold
                }
                MouseArea {
                    id: todayMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    enabled: root.dayOffset !== 0
                    cursorShape: Qt.PointingHandCursor
                    onClicked: root.dayOffset = 0
                }
            }
        }

        DayArrow {
            id: next
            anchors { right: parent.right; rightMargin: 14; verticalCenter: parent.verticalCenter }
            icon: "chevronright"
            onClicked: root.stepDay(1)
        }

        // A hairline under the toolbar with a progress highlight for the day.
        Rectangle {
            anchors { left: parent.left; right: parent.right; bottom: parent.bottom }
            height: 1
            color: Theme.alpha(Theme.text, 0.07)
        }
        Rectangle {
            anchors { left: parent.left; bottom: parent.bottom }
            height: 1.5
            width: parent.width * (root.stats.count > 0 ? root.stats.done / root.stats.count : 0)
            color: Theme.accent
            opacity: root.stats.count > 0 ? 0.9 : 0
            Behavior on width { NumberAnimation { duration: 360; easing.type: Easing.OutCubic } }
            Behavior on opacity { NumberAnimation { duration: 220 } }
        }
    }

    // ---- scrollable day column ----

    Flickable {
        id: flick
        anchors {
            left: parent.left; right: parent.right
            top: toolbar.bottom; bottom: parent.bottom
        }
        clip: true
        contentWidth: width
        contentHeight: timelineContent.height
        flickableDirection: Flickable.VerticalFlick
        boundsBehavior: Flickable.StopAtBounds
        pressDelay: 0

        Item {
            id: timelineContent
            width: flick.width
            height: root.topPad + 24 * root.hourHeight + root.bottomPad
            opacity: 1

            NumberAnimation {
                id: dayFade
                target: timelineContent
                property: "opacity"
                from: 0.25
                to: 1
                duration: 280
                easing.type: Easing.OutCubic
            }

            // Today's current hour band.
            Rectangle {
                visible: root.isToday
                x: root.blockLeft - 6
                width: timelineContent.width - x - 4
                y: root.topPad + root.currentHour * root.hourHeight
                height: root.hourHeight
                radius: 10
                color: Theme.alpha(Theme.accent, 0.06)
            }

            // Hour grid and labels.
            Repeater {
                model: 24
                delegate: Item {
                    required property int index
                    y: root.topPad + index * root.hourHeight
                    width: timelineContent.width
                    height: root.hourHeight

                    readonly property bool current: root.isToday && index === root.currentHour

                    Rectangle {
                        x: root.blockLeft - 12
                        y: 0
                        width: timelineContent.width - x - root.blockRight + 4
                        height: 1
                        color: Theme.alpha(Theme.text, index === 0 ? 0.09 : 0.055)
                    }

                    // Half-hour tick, a quiet detail on the left rail.
                    Rectangle {
                        x: root.gutter - 5
                        y: root.hourHeight / 2
                        width: 5
                        height: 1
                        color: Theme.alpha(Theme.text, 0.16)
                    }

                    Text {
                        x: 4
                        y: -7
                        width: 42
                        horizontalAlignment: Text.AlignRight
                        text: SchedulerUtils.pad2(index) + ":00"
                        color: current ? Theme.accent : Theme.textMuted
                        opacity: current ? 1 : 0.72
                        font.family: Theme.font
                        font.pixelSize: 10
                        font.weight: current ? Font.DemiBold : Font.Normal
                    }
                }
            }

            // Vertical rail.
            Rectangle {
                x: root.gutter
                y: root.topPad - 6
                width: 1
                height: 24 * root.hourHeight + 12
                color: Theme.alpha(Theme.text, 0.075)
            }

            // Scheduled blocks.
            Repeater {
                model: root.blocks
                delegate: Rectangle {
                    id: block
                    required property var modelData

                    readonly property real laneWidth: (timelineContent.width - root.blockLeft - root.blockRight) / Math.max(1, modelData.lanes)
                    readonly property real blockHeight: (modelData.end - modelData.start) / 60 * root.hourHeight
                    readonly property bool compact: blockHeight < 42
                    readonly property color baseColor: modelData.color
                    readonly property bool hovered: blockMouse.containsMouse

                    x: root.blockLeft + modelData.lane * laneWidth
                    y: root.topPad + modelData.start / 60 * root.hourHeight
                    width: Math.max(60, laneWidth - (modelData.lanes > 1 ? 5 : 0))
                    height: Math.max(20, blockHeight - 2)
                    radius: compact ? 7 : 11
                    border.width: 1
                    border.color: hovered ? SchedulerUtils.lighten(baseColor, 0.25)
                        : SchedulerUtils.colorAlpha(baseColor, modelData.done ? 0.28 : 0.48)
                    opacity: modelData.done && !hovered ? 0.74 : 1
                    clip: true

                    gradient: Gradient {
                        orientation: Gradient.Horizontal
                        GradientStop { position: 0; color: SchedulerUtils.colorAlpha(block.baseColor, block.hovered ? 0.42 : 0.30) }
                        GradientStop { position: 1; color: SchedulerUtils.colorAlpha(block.baseColor, block.hovered ? 0.22 : 0.13) }
                    }

                    Behavior on border.color { ColorAnimation { duration: 140 } }
                    Behavior on opacity { NumberAnimation { duration: 160 } }

                    // Project/module color edge.
                    Rectangle {
                        anchors { left: parent.left; leftMargin: 1; top: parent.top; bottom: parent.bottom; topMargin: compact ? 4 : 6; bottomMargin: compact ? 4 : 6 }
                        width: 3
                        radius: 1.5
                        color: SchedulerUtils.lighten(block.baseColor, 0.12)
                    }

                    // Compact rows: time and title in one line.
                    Row {
                        visible: block.compact
                        anchors { left: parent.left; leftMargin: 11; right: parent.right; rightMargin: 8; verticalCenter: parent.verticalCenter }
                        spacing: 6
                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            text: SchedulerUtils.timeLabel(block.modelData.start)
                            color: SchedulerUtils.lighten(block.baseColor, 0.55)
                            font.family: Theme.font
                            font.pixelSize: 10
                            font.weight: Font.DemiBold
                        }
                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            width: parent.width - 42
                            text: block.modelData.name
                            color: Theme.text
                            font.family: Theme.font
                            font.pixelSize: 10
                            font.weight: Font.DemiBold
                            elide: Text.ElideRight
                            font.strikeout: block.modelData.done
                        }
                    }

                    // Regular rows: title plus time/kind line.
                    Column {
                        visible: !block.compact
                        anchors {
                            left: parent.left; leftMargin: 12
                            right: parent.right; rightMargin: 9
                            top: parent.top; topMargin: 7
                        }
                        spacing: 3

                        Row {
                            width: parent.width
                            spacing: 6

                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                width: parent.width - statusGlyph.width - 6
                                text: block.modelData.name
                                color: Theme.text
                                font.family: Theme.font
                                font.pixelSize: 12
                                font.weight: Font.DemiBold
                                elide: Text.ElideRight
                                maximumLineCount: 1
                                font.strikeout: block.modelData.done
                            }
                            Icon {
                                id: statusGlyph
                                anchors.verticalCenter: parent.verticalCenter
                                visible: block.modelData.done || block.modelData.kind === "module"
                                name: block.modelData.done ? "check" : "folder"
                                size: 11
                                strokeWidth: 2.2
                                color: block.modelData.done ? SchedulerUtils.lighten(block.baseColor, 0.45) : Theme.textMuted
                            }
                        }

                        Text {
                            width: parent.width
                            visible: block.height >= 54
                            text: SchedulerUtils.timeLabel(block.modelData.start) + "–"
                                + SchedulerUtils.timeLabel(block.modelData.start + block.modelData.dur)
                                + "  ·  " + SchedulerUtils.durationLabel(block.modelData.dur)
                            color: Theme.alpha(Theme.text, 0.66)
                            font.family: Theme.font
                            font.pixelSize: 10
                            elide: Text.ElideRight
                        }

                        // Taller blocks have room for the project context too.
                        Text {
                            width: parent.width
                            visible: block.height >= 82 && block.modelData.kind !== "project"
                                && String(block.modelData.projectName || "") !== ""
                            text: block.modelData.projectName || ""
                            color: Theme.alpha(Theme.text, 0.46)
                            font.family: Theme.font
                            font.pixelSize: 10
                            elide: Text.ElideRight
                        }
                    }

                    MouseArea {
                        id: blockMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            if (root.controller)
                                root.controller.openBlock(block.modelData.kind, block.modelData.ref)
                        }
                    }
                }
            }

            // Current time line.
            Item {
                visible: root.isToday
                y: root.topPad + root.nowMinutes / 60 * root.hourHeight
                x: 0
                width: timelineContent.width
                height: 1

                Rectangle {
                    x: root.gutter - 4
                    y: -1.25
                    width: timelineContent.width - x - root.blockRight + 4
                    height: 1.5
                    radius: 0.75
                    color: Theme.accent
                    opacity: 0.9
                }
                Rectangle {
                    x: root.gutter - 4
                    y: -4
                    width: 10
                    height: 10
                    radius: 5
                    color: Theme.accent
                    border.width: 2
                    border.color: "#B31C1C1E"
                }
                Rectangle {
                    anchors { right: parent.right; rightMargin: 10; verticalCenter: parent.verticalCenter }
                    width: nowLabel.implicitWidth + 12
                    height: 17
                    radius: 8.5
                    color: Theme.accent
                    Text {
                        id: nowLabel
                        anchors.centerIn: parent
                        text: SchedulerUtils.timeLabel(root.nowMinutes)
                        color: "#FFFFFF"
                        font.family: Theme.font
                        font.pixelSize: 9
                        font.weight: Font.DemiBold
                    }
                }
            }
        }
    }

    // Soft scrollbar rail on the right edge.
    Rectangle {
        visible: flick.contentHeight > flick.height + 1
        anchors { right: parent.right; rightMargin: 4; top: flick.top; bottom: flick.bottom; topMargin: 10; bottomMargin: 10 }
        width: 3
        radius: 1.5
        color: Theme.alpha(Theme.text, 0.05)

        Rectangle {
            width: parent.width
            radius: 1.5
            height: Math.max(24, flick.height * flick.height / flick.contentHeight)
            y: {
                const max = flick.contentHeight - flick.height
                return max > 0 ? Math.max(0, Math.min(parent.height - height,
                    flick.contentY / max * (parent.height - height))) : 0
            }
            color: Theme.alpha(Theme.text, flick.moving ? 0.34 : 0.2)
            Behavior on color { ColorAnimation { duration: 140 } }
        }
    }
}
