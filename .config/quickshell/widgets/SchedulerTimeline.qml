import QtQuick
import QtQuick.Shapes
import ".."
import "SchedulerUtils.js" as SchedulerUtils
import "SchedulerLayout.js" as SchedulerLayout

// The daily timeline: a single vertical column of hours with scheduled
// project/module/task blocks laid into lanes. Everything scrolls inside the
// fixed card; the page itself never changes size.
//
// Hours do not share one fixed height. SchedulerLayout.js keeps a height per
// hour (normal, expanded or folded) and every position on this page goes
// through it: layout.yOf(minutes) and layout.minuteAt(y).
//
//   Sleep hours   The sleep range from Settings folds into one thin row per
//                 range ("Sleep · 23:00–07:00", or "until 07:00" / "from 23:00"
//                 when the range wraps past midnight). Click the row to unfold,
//                 click the "Fold sleep" pill to fold again. The state is the
//                 Scheduler app's own `sleep.open` flag, so both stay in step.
//                 Items inside a folded row stay visible as a count and dots on
//                 the row.
//   Quarter hours Double-click an empty spot to show the hour under the cursor
//                 and the hour on each side as 15-minute rows. One window at a
//                 time: double-click inside it to collapse it, double-click
//                 anywhere else to move it there. Folded rows ignore it.
//   Snapping      Right-click > Select schedules at the clicked time rounded to
//                 the nearest slot: 15 minutes inside the quarter-hour window,
//                 30 minutes everywhere else.
//
// Height changes are animated, and the minute under the cursor (or at the top
// of the view for a fold) stays put on screen while rows grow or shrink.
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
    readonly property real topPad: 20
    readonly property real bottomPad: 26

    // ---- per-hour layout ----

    readonly property var sleep: SchedulerData.sleep
    readonly property bool sleepOpen: sleep.open === true
    readonly property var zones: SchedulerLayout.sleepZones(sleep)
    // The quarter-hour window ({ from, to } in hours) or null.
    property var expansion: null
    property var shownExpansion: null
    onExpansionChanged: {
        if (expansion)
            shownExpansion = expansion
    }

    readonly property var hourKinds: SchedulerLayout.hourStates(sleep, expansion)
    readonly property var targetH: SchedulerLayout.targetHeights(hourKinds, sleep)
    // Heights actually on screen: they follow targetH through an animation.
    property var heights: SchedulerLayout.targetHeights(
        SchedulerLayout.hourStates(SchedulerData.sleep, null), SchedulerData.sleep)
    readonly property var layout: SchedulerLayout.build(heights)

    property var fromH: heights
    property var toH: heights
    property real morphT: 1
    property bool morphActive: false
    property var pendingAnchor: null
    property real anchorMinute: 0
    property real anchorScreenY: 0
    property bool sleepPending: false
    property bool built: false
    property var lastAdded: null

    readonly property bool canSchedule: dayKey >= SchedulerUtils.scheduleCutoff()

    function yOf(minutes) {
        return SchedulerLayout.yOf(layout, minutes)
    }

    function minuteAtY(y) {
        return SchedulerLayout.minuteAt(layout, y)
    }

    function sameHeights(a, b) {
        for (let h = 0; h < 24; h++)
            if (Math.abs(a[h] - b[h]) > 0.01)
                return false
        return true
    }

    onTargetHChanged: retarget()

    function retarget() {
        if (!built)
            return
        const target = targetH
        if (sameHeights(heights, target) && !morphActive) {
            pendingAnchor = null
            return
        }
        const ready = initialScrollDone && visible && flick.height > 0
        if (!ready) {
            morph.stop()
            morphActive = false
            heights = target
            pendingAnchor = null
            return
        }
        // Keep one minute still on screen while the rows change height: the
        // spot that was double-clicked, the folded row, or else the top of
        // the view.
        scrollAnim.stop()
        let anchor = pendingAnchor
        pendingAnchor = null
        if (!anchor) {
            const topMin = minuteAtY(Math.max(0, flick.contentY - topPad))
            anchor = { minute: topMin, screenY: topPad + yOf(topMin) - flick.contentY }
        }
        anchorMinute = anchor.minute
        anchorScreenY = anchor.screenY
        fromH = heights
        toH = target
        morphActive = true
        morph.restart()
    }

    onMorphTChanged: {
        if (morphActive)
            heights = SchedulerLayout.lerpHeights(fromH, toH, morphT)
    }

    onLayoutChanged: {
        if (!morphActive)
            return
        const maxY = Math.max(0, topPad + layout.total + bottomPad - flick.height)
        flick.contentY = Math.max(0, Math.min(maxY, topPad + yOf(anchorMinute) - anchorScreenY))
    }

    NumberAnimation {
        id: morph
        target: root
        property: "morphT"
        from: 0
        to: 1
        duration: 320
        easing.type: Easing.OutCubic
        onFinished: {
            root.morphActive = false
            root.heights = root.toH
        }
    }

    // Fold or unfold sleep. The row's own top edge stays where it is.
    function toggleSleep(zoneIndex) {
        if (sleepPending || zoneIndex < 0 || zoneIndex >= zones.length)
            return
        const startMin = zones[zoneIndex][0]
        pendingAnchor = { minute: startMin, screenY: topPad + yOf(startMin) - flick.contentY }
        sleepPending = true
        SchedulerData.setSleepOpen(!sleepOpen, () => { root.sleepPending = false })
    }

    // Double-click: expand (or collapse) the quarter-hour window.
    function toggleExpansionAt(y) {
        if (y < topPad || y > topPad + layout.total)
            return
        const raw = minuteAtY(y - topPad)
        const hour = Math.max(0, Math.min(23, Math.floor(raw / 60)))
        if (hourKinds[hour] === "folded")
            return
        pendingAnchor = { minute: raw, screenY: y - flick.contentY }
        expansion = SchedulerLayout.toggleExpansion(expansion, hour)
    }

    // Right-click on an empty spot.
    function openTimelineMenu(x, y) {
        if (!controller || y < topPad || y > topPad + layout.total)
            return
        const raw = minuteAtY(y - topPad)
        const hour = Math.max(0, Math.min(23, Math.floor(raw / 60)))
        if (hourKinds[hour] === "folded")
            return
        const start = SchedulerLayout.snapMinute(hourKinds, sleep, raw)
        const items = [{
            id: "select",
            label: "Select",
            icon: "plus",
            shortcut: SchedulerUtils.timeLabel(start),
            enabled: canSchedule
        }]
        controller.openMenu(timelineContent, x, y, items, id => {
            if (id === "select")
                root.openPicker(start)
        })
    }

    function openPicker(start) {
        picker.openAt(start, SchedulerLayout.slotFor(hourKinds, start))
    }

    // After a block is added, bring it into view if it landed off screen.
    function ensureVisible(startMin, durMin) {
        const top = topPad + yOf(startMin)
        const bottom = topPad + yOf(startMin + durMin)
        const maxY = Math.max(0, flick.contentHeight - flick.height)
        let target = flick.contentY
        if (top < flick.contentY + 12)
            target = top - 40
        else if (bottom > flick.contentY + flick.height - 12)
            target = bottom - flick.height + 40
        target = Math.max(0, Math.min(maxY, target))
        if (Math.abs(target - flick.contentY) < 1)
            return
        scrollAnim.stop()
        scrollAnim.from = flick.contentY
        scrollAnim.to = target
        scrollAnim.start()
    }

    function reset() {
        initialScrollDone = false
        if (dayOffset !== 0) {
            dayOffset = 0
        } else {
            Qt.callLater(scrollToFocus, true)
        }
    }

    // The month popup can reach any month, so the arrows no longer stop at a
    // short window around today; this is only a sanity bound (about ten years).
    readonly property int maxDayOffset: 3660

    function stepDay(delta) {
        const next = dayOffset + delta
        if (Math.abs(next) > maxDayOffset)
            return
        dayOffset = next
    }

    // Show the day `key` ("YYYY-MM-DD"), as picked in the month popup.
    function goToKey(key) {
        const offset = SchedulerUtils.offsetForKey(key)
        if (offset === null || Math.abs(offset) > maxDayOffset)
            return
        if (offset === dayOffset)
            return
        dayOffset = offset
    }

    // First minute worth showing on a day with nothing scheduled: 06:00, or
    // the end of the sleep row when 06:00 is folded away.
    function defaultFocusMinute() {
        const folded = SchedulerLayout.foldedZones(sleep)
        const zi = SchedulerLayout.zoneIndexOfMinute(folded, 6 * 60)
        return zi >= 0 ? folded[zi][1] : 6 * 60
    }

    function scrollToFocus(animated) {
        const maxY = Math.max(0, flick.contentHeight - flick.height)
        let target = topPad
        if (blocks.length > 0) {
            const first = blocks[0]
            const firstY = topPad + yOf(first.start)
            const nowMin = nowMinutes
            const nowY = topPad + yOf(nowMin)
            const focusY = (isToday && nowMin >= first.start && nowMin <= first.start + first.dur + 120)
                ? Math.min(firstY, nowY) : firstY
            target = focusY - 76
        } else if (isToday) {
            target = topPad + yOf(nowMinutes) - 150
        } else {
            target = topPad + yOf(defaultFocusMinute()) - 30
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
        function onDayRequested(key) {
            root.goToKey(key)
        }
        function onSessionChanged() {
            root.initialScrollDone = false
            picker.close()
            root.expansion = null
            if (root.dayOffset !== 0)
                root.dayOffset = 0
            else if (root.controller)
                root.controller.syncSelectedDay(0)
            Qt.callLater(root.scrollToFocus, false)
        }
    }

    Component.onCompleted: {
        built = true
        heights = targetH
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
            height: root.topPad + root.layout.total + root.bottomPad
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

            // The quarter-hour window: a faint panel behind its rows.
            Rectangle {
                readonly property var win: root.shownExpansion
                visible: win !== null && opacity > 0.01
                opacity: root.expansion ? 1 : 0
                x: root.blockLeft - 8
                width: timelineContent.width - x - 2
                y: win ? root.topPad + root.layout.hourTop[win.from] : 0
                height: win ? root.layout.hourTop[win.to] + root.layout.hourH[win.to]
                    - root.layout.hourTop[win.from] : 0
                radius: 12
                color: Theme.alpha(Theme.accent, 0.045)
                border.width: 1
                border.color: Theme.alpha(Theme.accent, 0.12)
                Behavior on opacity { NumberAnimation { duration: 200 } }
            }

            // Today's current hour band.
            Rectangle {
                visible: root.isToday && root.hourKinds[root.currentHour] !== "folded"
                x: root.blockLeft - 6
                width: timelineContent.width - x - 4
                y: root.topPad + root.layout.hourTop[root.currentHour]
                height: root.layout.hourH[root.currentHour]
                radius: 10
                color: Theme.alpha(Theme.accent, 0.06)
            }

            // Hour grid and labels. Hours squeezed into a folded sleep row fade
            // out as their height collapses, so nothing is drawn on top of the
            // thin row.
            Repeater {
                model: 24
                delegate: Item {
                    id: hourRow
                    required property int index

                    readonly property real rowHeight: root.layout.hourH[index]
                    readonly property bool current: root.isToday && index === root.currentHour
                    // 0 = normal height, 1 = fully quarter-hour.
                    readonly property real quarterness: Math.max(0, Math.min(1,
                        (rowHeight - SchedulerLayout.NORMAL_H) / (SchedulerLayout.EXPANDED_H - SchedulerLayout.NORMAL_H)))

                    y: root.topPad + root.layout.hourTop[index]
                    width: timelineContent.width
                    height: rowHeight
                    opacity: root.hourKinds[index] === "folded" ? 0
                        : Math.max(0, Math.min(1, (rowHeight - 14) / 40))
                    Behavior on opacity { NumberAnimation { duration: 140 } }

                    Rectangle {
                        x: root.blockLeft - 12
                        y: 0
                        width: timelineContent.width - x - root.blockRight + 4
                        height: 1
                        color: Theme.alpha(Theme.text, index === 0 ? 0.09 : 0.055)
                    }

                    // Half-hour tick, a quiet detail on the left rail. It gives
                    // way to the quarter rows when the hour is expanded.
                    Rectangle {
                        x: root.gutter - 5
                        y: hourRow.rowHeight / 2
                        width: 5
                        height: 1
                        color: Theme.alpha(Theme.text, 0.16)
                        opacity: 1 - hourRow.quarterness
                    }

                    // Quarter rows: a hairline, a rail tick and a time label
                    // at :15, :30 and :45.
                    Repeater {
                        model: 3
                        delegate: Item {
                            required property int index
                            readonly property int quarter: index + 1
                            y: hourRow.rowHeight * quarter / 4
                            width: hourRow.width
                            height: 1
                            visible: hourRow.quarterness > 0.01
                            opacity: hourRow.quarterness

                            Rectangle {
                                x: root.blockLeft - 12
                                width: timelineContent.width - x - root.blockRight + 4
                                height: 1
                                color: Theme.alpha(Theme.text, quarter === 2 ? 0.07 : 0.04)
                            }
                            Rectangle {
                                x: root.gutter - (quarter === 2 ? 5 : 3)
                                width: quarter === 2 ? 5 : 3
                                height: 1
                                color: Theme.alpha(Theme.text, quarter === 2 ? 0.22 : 0.14)
                            }
                            Text {
                                x: 4
                                y: -6
                                width: 42
                                horizontalAlignment: Text.AlignRight
                                text: SchedulerUtils.pad2(hourRow.index) + ":" + SchedulerUtils.pad2(quarter * 15)
                                color: Theme.textMuted
                                opacity: quarter === 2 ? 0.62 : 0.42
                                font.family: Theme.font
                                font.pixelSize: 9
                            }
                        }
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
                height: root.layout.total + 12
                color: Theme.alpha(Theme.text, 0.075)
            }

            // Background interaction: double-click expands or collapses the
            // quarter-hour window, right-click opens the add menu. Blocks and
            // the sleep rows sit above it and take their own clicks. Dragging
            // still scrolls, because the Flickable steals a drag from here.
            MouseArea {
                id: gridMouse
                anchors.fill: parent
                acceptedButtons: Qt.LeftButton | Qt.RightButton
                onDoubleClicked: mouse => {
                    if (mouse.button === Qt.LeftButton)
                        root.toggleExpansionAt(mouse.y)
                }
                onClicked: mouse => {
                    if (mouse.button === Qt.RightButton)
                        root.openTimelineMenu(mouse.x, mouse.y)
                }
            }

            // Scheduled blocks.
            Repeater {
                model: root.blocks
                delegate: Rectangle {
                    id: block
                    required property var modelData

                    readonly property real laneWidth: (timelineContent.width - root.blockLeft - root.blockRight) / Math.max(1, modelData.lanes)
                    readonly property real topY: root.yOf(modelData.start)
                    readonly property real blockHeight: root.yOf(modelData.end) - topY
                    readonly property bool compact: blockHeight < 42
                    readonly property color baseColor: modelData.color
                    readonly property bool hovered: blockMouse.containsMouse
                    // Entirely inside a folded sleep row: the row shows it.
                    readonly property bool inFold: SchedulerLayout.hiddenByFold(root.sleep, modelData)

                    visible: !inFold
                    x: root.blockLeft + modelData.lane * laneWidth
                    y: root.topPad + topY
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

                    // Accepts the right button too, so a right-click on a block
                    // never falls through to the timeline's add menu.
                    MouseArea {
                        id: blockMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        acceptedButtons: Qt.LeftButton | Qt.RightButton
                        cursorShape: Qt.PointingHandCursor
                        onClicked: mouse => {
                            if (mouse.button !== Qt.LeftButton)
                                return
                            if (root.controller)
                                root.controller.openBlock(block.modelData.kind, block.modelData.ref)
                        }
                    }
                }
            }

            // Sleep ranges. Folded: one thin row with the range, how many items
            // it hides and a dot per item. Unfolded: a faint band over the
            // hours with a small pill to fold them again.
            Repeater {
                model: root.zones
                delegate: Item {
                    id: zone
                    required property var modelData
                    required property int index

                    readonly property real a: modelData[0]
                    readonly property real b: modelData[1]
                    readonly property bool folded: !root.sleepOpen
                    readonly property var inside: SchedulerLayout.blocksIn(root.blocks, a, b)
                    readonly property string label: SchedulerLayout.zoneLabel(root.sleep, modelData)

                    y: root.topPad + root.yOf(a)
                    width: timelineContent.width
                    height: root.yOf(b) - root.yOf(a)

                    Rectangle {
                        x: root.blockLeft - 6
                        width: parent.width - x - 4
                        height: parent.height
                        radius: 10
                        color: Theme.alpha(Theme.text, 0.035)
                        opacity: zone.folded ? 0 : 1
                        Behavior on opacity { NumberAnimation { duration: 200 } }
                    }

                    Rectangle {
                        id: pill
                        x: zone.folded ? root.blockLeft - 12 : parent.width - root.blockRight - width - 2
                        y: zone.folded ? 3 : 4
                        width: zone.folded ? parent.width - (root.blockLeft - 12) - root.blockRight + 4 : 92
                        height: zone.folded ? Math.max(0, parent.height - 6) : 22
                        radius: zone.folded ? 10 : 8
                        color: pillMouse.containsMouse ? Theme.alpha(Theme.text, 0.12) : Theme.alpha(Theme.text, 0.07)
                        border.width: 1
                        border.color: pillMouse.containsMouse ? Theme.alpha(Theme.accent, 0.34) : Theme.alpha(Theme.text, 0.1)
                        clip: true
                        scale: pillMouse.pressed ? 0.985 : 1
                        enabled: !root.sleepPending

                        Behavior on x { NumberAnimation { duration: 220; easing.type: Easing.OutCubic } }
                        Behavior on y { NumberAnimation { duration: 220; easing.type: Easing.OutCubic } }
                        Behavior on width { NumberAnimation { duration: 220; easing.type: Easing.OutCubic } }
                        Behavior on height { NumberAnimation { duration: 220; easing.type: Easing.OutCubic } }
                        Behavior on color { ColorAnimation { duration: 120 } }
                        Behavior on border.color { ColorAnimation { duration: 120 } }
                        Behavior on scale { NumberAnimation { duration: 90 } }

                        // Folded content.
                        Item {
                            anchors.fill: parent
                            opacity: zone.folded && pill.height > 20 ? 1 : 0
                            visible: opacity > 0.01
                            Behavior on opacity { NumberAnimation { duration: 160 } }

                            Icon {
                                id: moonGlyph
                                anchors { left: parent.left; leftMargin: 10; verticalCenter: parent.verticalCenter }
                                name: "moon"
                                size: 13
                                strokeWidth: 2
                                color: Theme.accent
                            }
                            Text {
                                anchors { left: moonGlyph.right; leftMargin: 8; verticalCenter: parent.verticalCenter }
                                text: zone.label
                                color: Theme.text
                                opacity: 0.85
                                font.family: Theme.font
                                font.pixelSize: 11
                                font.weight: Font.DemiBold
                            }
                            Row {
                                anchors { right: chevron.left; rightMargin: 8; verticalCenter: parent.verticalCenter }
                                spacing: 6
                                visible: zone.inside.length > 0

                                Row {
                                    anchors.verticalCenter: parent.verticalCenter
                                    spacing: 3
                                    Repeater {
                                        model: Math.min(4, zone.inside.length)
                                        delegate: Rectangle {
                                            required property int index
                                            anchors.verticalCenter: parent.verticalCenter
                                            width: 6; height: 6; radius: 3
                                            color: SchedulerUtils.lighten(zone.inside[index].color, 0.1)
                                        }
                                    }
                                }
                                Text {
                                    anchors.verticalCenter: parent.verticalCenter
                                    text: zone.inside.length + (zone.inside.length === 1 ? " item" : " items")
                                    color: Theme.accent
                                    font.family: Theme.font
                                    font.pixelSize: 10
                                    font.weight: Font.DemiBold
                                }
                            }
                            Icon {
                                id: chevron
                                anchors { right: parent.right; rightMargin: 10; verticalCenter: parent.verticalCenter }
                                name: "sortdown"
                                size: 13
                                strokeWidth: 2.2
                                color: pillMouse.containsMouse ? Theme.text : Theme.textMuted
                            }
                        }

                        // Unfolded content.
                        Item {
                            anchors.fill: parent
                            opacity: zone.folded ? 0 : 1
                            visible: opacity > 0.01
                            Behavior on opacity { NumberAnimation { duration: 160 } }

                            Row {
                                anchors.centerIn: parent
                                spacing: 6
                                Icon {
                                    anchors.verticalCenter: parent.verticalCenter
                                    name: "moon"
                                    size: 11
                                    strokeWidth: 2
                                    color: Theme.accent
                                }
                                Text {
                                    anchors.verticalCenter: parent.verticalCenter
                                    text: "Fold sleep"
                                    color: pillMouse.containsMouse ? Theme.text : Theme.textMuted
                                    font.family: Theme.font
                                    font.pixelSize: 10
                                    font.weight: Font.DemiBold
                                }
                            }
                        }

                        MouseArea {
                            id: pillMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: root.toggleSleep(zone.index)
                            // A double-click must not also reach the grid
                            // underneath and open the quarter-hour window.
                            onDoubleClicked: mouse => mouse.accepted = true
                        }
                    }
                }
            }

            // Current time line.
            Item {
                visible: root.isToday
                y: root.topPad + root.yOf(root.nowMinutes)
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

    // Draggable scrollbar on the right edge. Dragging its handle scrolls the
    // same way the handle moves; dragging the day itself still grabs it.
    SchedulerScrollBar {
        flickable: flick
        anchors { right: parent.right; top: flick.top; bottom: flick.bottom }
    }

    // "Add to timeline" sheet, opened from the right-click menu.
    SchedulerPicker {
        id: picker
        controller: root.controller
        dayKey: root.dayKey
        dayText: SchedulerUtils.dayLabel(root.dayOffset) + "  \u00b7  " + SchedulerUtils.dateSubLabel(root.dayOffset)
        z: 50
        onScheduled: result => {
            root.lastAdded = result
            addedTimer.restart()
        }
    }

    // The new block arrives with the next reload of the state file; give it a
    // moment, then scroll to it if it landed off screen.
    Timer {
        id: addedTimer
        interval: 320
        onTriggered: {
            const added = root.lastAdded
            if (added)
                root.ensureVisible(added.start, added.dur)
        }
    }

    // A fold toggle that never got an answer must not lock the pill forever.
    Timer {
        interval: 3000
        running: root.sleepPending
        onTriggered: root.sleepPending = false
    }
}
