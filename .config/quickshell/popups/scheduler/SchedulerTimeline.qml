import QtQuick
import "SchedulerUtils.js" as SchedulerUtils
import "SchedulerLayout.js" as SchedulerLayout
import "../../common"

// The daily timeline: a single vertical column of hours with scheduled
// project/module/task blocks laid into lanes. Everything scrolls inside the
// fixed card; the page itself never changes size.
//
// This file owns what the two day columns share (SchedulerDayColumn.qml draws
// and handles one day): the per-hour layout, scrolling, the date toolbar and
// the slide between days.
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
//                 the row. Folding keeps the view steady: the edge of the row
//                 that is on screen stays where it is.
//   Quarter hours Double-click an empty spot to turn the one hour under the
//                 cursor (between 10:00 and 11:00, say) from two half-hour
//                 sections into four quarter-hour rows. One hour at a time:
//                 double-click inside it to collapse it, double-click anywhere
//                 else to move it there. Folded rows ignore it. The hour grows
//                 downward from its own top edge, so nothing above it moves.
//   Snapping      Right-click > Select schedules at the clicked time rounded to
//                 the nearest slot: 15 minutes inside the quarter-hour hour,
//                 30 minutes everywhere else. Dragging blocks uses the same grid.
//   Days          The arrows, the Today shortcut and the month popup all go
//                 through `dayOffset`. The new day slides in from the right when
//                 it is later and from the left when it is earlier. The slide is
//                 purely sideways: nothing scrolls up or down while it runs.
//                 Once it has landed, a day whose blocks are all out of view
//                 is brought to its first block.
//   Day name      Click the day name in the toolbar for the day's menu
//                 (remove everything from this day, after a confirmation).
//
// Height changes are animated and one minute stays put on screen while rows
// grow or shrink (the hour's top edge, the folded row's edge, or else the top
// of the view), so the day never jumps.
Item {
    id: root

    property var controller
    property var pageData: ({})
    // The card sets this to the page's visibility; a timeline that is not the
    // page on screen does not need to toast.
    property bool pageActive: true

    property int dayOffset: 0
    property int prevOffset: 0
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
    // Every item of the day is finished: the top box turns green.
    readonly property bool dayComplete: shownStats.count > 0 && shownStats.done === shownStats.count
    // Blue would vanish on the green header, so a finished day uses a light
    // mint for hover, the Today pill and the progress line instead.
    readonly property color headerAccent: dayComplete ? "#C9FFE3" : Theme.accent

    readonly property real gutter: 52
    readonly property real blockLeft: 64
    readonly property real blockRight: 12
    readonly property real topPad: 20
    readonly property real bottomPad: 26

    readonly property alias flickable: flick

    // ---- per-hour layout ----

    readonly property var sleep: SchedulerData.sleep
    readonly property bool sleepOpen: sleep.open === true
    // The sleep ranges as minute pairs. Kept as one array that is only replaced
    // when the ranges really change, so the sleep rows are never rebuilt (and
    // their fold animation never restarted) by a reload that changes nothing.
    property var zones: []
    // The quarter-hour window ({ from, to } in hours) or null.
    property var expansion: null
    property var shownExpansion: null
    onExpansionChanged: {
        if (expansion)
            shownExpansion = expansion
    }

    function refreshZones() {
        const z = SchedulerLayout.sleepZones(sleep)
        if (JSON.stringify(z) !== JSON.stringify(zones))
            zones = z
    }
    onSleepChanged: refreshZones()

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
    // { minute, from, to }: the minute that stays on screen during a height
    // change, and the screen y it starts and ends at (they differ only when a
    // growing hour has to be lifted to stay in view).
    property var pendingAnchor: null
    property real anchorMinute: 0
    property real anchorFromY: 0
    property real anchorToY: 0
    property bool sleepPending: false
    property bool built: false
    property var lastAdded: null

    // A stored item picked up from the day sheet: it follows the pointer over
    // the timeline as a ghost block and the next click places it at that time.
    property var placing: null
    property real placeMinute: 0
    property bool placingBusy: false

    readonly property bool canSchedule: dayKey >= SchedulerUtils.scheduleCutoff()

    // Escape / leaving the card cancels a placement through the card's one
    // overlay slot, just like the picker and the day sheet do.
    QtObject {
        id: placeOverlay
        function close() { root.cancelPlace() }
    }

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
        // Already on the way there (a reload that confirms the same state).
        if (morphActive && sameHeights(toH, target))
            return
        if (!morphActive && sameHeights(heights, target)) {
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
        // spot that was asked for, or else the top of the view.
        scrollAnim.stop()
        let anchor = pendingAnchor
        pendingAnchor = null
        if (!anchor) {
            const topMin = minuteAtY(Math.max(0, flick.contentY - topPad))
            const sy = topPad + yOf(topMin) - flick.contentY
            anchor = { minute: topMin, from: sy, to: sy }
        }
        anchorMinute = anchor.minute
        anchorFromY = anchor.from
        anchorToY = anchor.to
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
        const sy = anchorFromY + (anchorToY - anchorFromY) * morphT
        const maxY = Math.max(0, topPad + layout.total + bottomPad - flick.height)
        flick.contentY = Math.max(0, Math.min(maxY, topPad + yOf(anchorMinute) - sy))
    }

    NumberAnimation {
        id: morph
        target: root
        property: "morphT"
        from: 0
        to: 1
        duration: 380
        easing.type: Easing.InOutCubic
        onFinished: {
            root.morphActive = false
            root.heights = root.toH
        }
    }

    // Fold or unfold sleep. Whatever part of the row is on screen keeps its
    // place; the rest of the day makes room around it.
    function toggleSleep(zoneIndex) {
        if (sleepPending || zoneIndex < 0 || zoneIndex >= zones.length)
            return
        const a = SchedulerLayout.foldAnchor(layout, zones[zoneIndex],
            { top: flick.contentY - topPad, height: flick.height })
        pendingAnchor = { minute: a.minute, from: a.screenY, to: a.screenY }
        sleepPending = true
        SchedulerData.setSleepOpen(!sleepOpen, () => { root.sleepPending = false })
    }

    // Double-click: turn the hour under the cursor into quarter-hour rows (or
    // back into two halves). The hour's top edge is the fixed point.
    function toggleExpansionAt(y) {
        if (y < topPad || y > topPad + layout.total)
            return
        const raw = minuteAtY(y - topPad)
        const hour = Math.max(0, Math.min(23, Math.floor(raw / 60)))
        if (hourKinds[hour] === "folded")
            return
        const next = SchedulerLayout.toggleExpansion(expansion, hour)
        const hourTopScreen = topPad + yOf(hour * 60) - flick.contentY
        const endScreen = next
            ? SchedulerLayout.keepHourVisible(hourTopScreen, SchedulerLayout.EXPANDED_H, flick.height)
            : hourTopScreen
        pendingAnchor = { minute: hour * 60, from: hourTopScreen, to: endScreen }
        expansion = next
    }

    // The block `blockId` as the card's transition needs it, or null when it is
    // not on the day shown. The block is first brought fully into view, at
    // once: this page is not the one on screen while a copy flies back to it.
    function heroBlockSource(blockId) {
        const src = frontCol.heroSourceById(blockId)
        if (!src)
            return null
        const maxY = Math.max(0, flick.contentHeight - flick.height)
        let target = flick.contentY
        if (src.y < flick.contentY + 10)
            target = src.y - 24
        else if (src.y + src.h > flick.contentY + flick.height - 10)
            target = src.y + src.h - flick.height + 24
        target = Math.max(0, Math.min(maxY, target))
        if (Math.abs(target - flick.contentY) >= 1) {
            scrollAnim.stop()
            flick.contentY = target
        }
        return src
    }

    // The day's menu, opened from its name in the toolbar. One click removes every block of the day.
    function openDayMenu() {
        if (!controller || sliding)
            return
        const n = stats.count
        const items = [{
            id: "clear",
            label: n > 0 ? "Remove all items" : "Nothing on this day",
            icon: "trash",
            danger: true,
            enabled: n > 0
        }]
        controller.openMenu(dayTitleArea, 0, dayTitleArea.height + 2, items, id => {
            if (id === "clear")
                root.frontCol.removeAll()
        })
    }

    // Right-click on an empty spot of a day column.
    function openTimelineMenu(sourceItem, x, y) {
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
        controller.openMenu(sourceItem || stage, x, y, items, id => {
            if (id === "select")
                root.openPicker(start)
        })
    }

    // The day's storage sheet (the tray icon beside the day's name).
    function openDayBox() {
        if (!controller || sliding)
            return
        if (placing)
            cancelPlace()
        if (!SchedulerUtils.boxDayOpen(dayKey)) {
            showToast("Day storage is for today and the days ahead", false)
            return
        }
        dayBox.openFor(dayKey, SchedulerUtils.dayLabel(dayOffset) + "  \u00b7  " + SchedulerUtils.dateSubLabel(dayOffset))
    }

    function openPicker(start) {
        if (placing)
            cancelPlace()
        picker.openAt(start, SchedulerLayout.slotFor(hourKinds, start))
    }

    // A block's ">" (project/module) or "<" (task) button: change that block
    // to another module or task, keeping the day and time it already has.
    function openRefinePicker(block, blockDayKey) {
        if (!block)
            return
        if (placing)
            cancelPlace()
        picker.openForBlock(Object.assign({}, block, { dayKey: blockDayKey || dayKey }),
                            block.kind === "task")
    }

    // ---- placing a stored item on the timeline ----

    function snapPlaceMinute(raw, dur) {
        const d = Math.max(5, Math.min(1440, Number(dur) || 60))
        const snapped = SchedulerLayout.snapMinute(hourKinds, sleep, raw, 1440 - d)
        const escaped = SchedulerLayout.escapeFold(sleep, snapped, d)
        return Math.max(0, Math.min(1440 - d, escaped))
    }

    function setPlaceMinute(raw) {
        if (!placing)
            return
        placeMinute = snapPlaceMinute(raw, placing.dur)
    }

    function beginPlace(entry) {
        if (!entry || !controller)
            return
        if (sliding) {
            showToast("Wait for the day to finish turning", false)
            return
        }
        if (!canSchedule) {
            showToast("Days older than one month are not kept, so nothing can be placed there.", true)
            return
        }
        const dur = Math.max(5, Math.min(1440, Number(entry.dur) || 60))
        placing = {
            entryId: entry.id ? String(entry.id) : "",
            dayKey: dayKey,
            kind: entry.kind,
            ref: entry.ref,
            name: entry.name || "Untitled",
            color: String(entry.color || Theme.accent),
            projectName: entry.projectName || "",
            trail: entry.trail || "",
            dur: dur
        }
        placingBusy = false
        // Put the ghost in the part of the day already on screen so it shows
        // at once; moving the pointer over the timeline takes it from there.
        const viewMin = flick.height > 0
            ? minuteAtY(Math.max(0, flick.contentY - topPad) + flick.height * 0.38)
            : (isToday ? nowMinutes : defaultFocusMinute())
        placeMinute = snapPlaceMinute(viewMin, dur)
        controller.overlay = placeOverlay
    }

    function cancelPlace() {
        if (!placing)
            return
        placing = null
        placingBusy = false
        if (controller && controller.overlay === placeOverlay)
            controller.overlay = null
    }

    function commitPlace(start) {
        if (!placing || placingBusy)
            return
        if (!canSchedule) {
            cancelPlace()
            showToast("Days older than one month are not kept, so nothing can be placed there.", true)
            return
        }
        const p = placing
        const s = Math.max(0, Math.min(1440 - p.dur, Math.round(Number(start) || 0)))
        placingBusy = true
        SchedulerData.scheduleItem(p.dayKey, p.kind, p.ref, s, p.dur, result => {
            if (!(result && result.ok === true)) {
                if (root.placing === p)
                    root.placingBusy = false
                // The item stays in hand so another spot can be tried.
                root.showToast(result && result.error ? String(result.error)
                    : "Could not place " + p.name + " there", true)
                return
            }
            root.lastAdded = { start: s, dur: p.dur }
            addedTimer.restart()
            // The item now has a time on the timeline, so it leaves storage.
            if (p.entryId !== "")
                SchedulerData.boxRemove(p.dayKey, p.entryId, ok => {})
            // Escape or a new grab may have replaced this placement while the
            // helper was busy; only the placement still in hand is cleared.
            if (root.placing === p) {
                root.placing = null
                root.placingBusy = false
                if (root.controller && root.controller.overlay === placeOverlay)
                    root.controller.overlay = null
            }
            root.showToast("Placed " + p.name + " at " + SchedulerUtils.timeLabel(s))
        })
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

    // Put the view where a fresh visit should start, then allow animations.
    // Until this has run, height changes and day changes happen instantly (so a
    // page that is still being set up never visibly animates).
    function settle(animated) {
        scrollToFocus(animated)
        initialScrollDone = true
    }

    function reset() {
        initialScrollDone = false
        if (dayOffset !== 0)
            dayOffset = 0
        Qt.callLater(settle, true)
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

    // ---- sliding between days ----
    //
    // Two day columns sit side by side in the scrolling area. The one in front
    // shows the current day. To change day, the other one is loaded with the
    // new day just outside the view, and both slide across together; when they
    // land the roles swap. Both share the scroll position and the hour layout,
    // so only sideways movement is visible.

    property bool frontIsA: true
    readonly property var frontCol: frontIsA ? colA : colB
    readonly property var backCol: frontIsA ? colB : colA
    property bool sliding: false
    property int slideDir: 1
    property real slideT: 0
    property int titleDir: 1
    property real titleShift: 0
    property real titleAlpha: 1
    // The day the toolbar's words describe. It follows dayOffset with the
    // slide: the old words leave first, then the new ones come in, so the
    // words never change while they can be seen.
    property int shownOffset: 0
    readonly property var shownStats: SchedulerUtils.dayStats(
        SchedulerData.projects, SchedulerData.sched, SchedulerUtils.keyForOffset(shownOffset))
    // How many things wait in the shown day's storage (no time on the timeline).
    readonly property int shownBoxCount: SchedulerUtils.dayBoxCount(
        SchedulerData.projects, SchedulerData.dayBox, SchedulerUtils.keyForOffset(shownOffset))

    onDayOffsetChanged: {
        if (placing)
            cancelPlace()
        titleDir = dayOffset >= prevOffset ? 1 : -1
        prevOffset = dayOffset
        if (!built)
            shownOffset = dayOffset
        syncDay()
    }

    function syncDay() {
        if (!built)
            return
        if (sliding) {
            retargetSlide()
            return
        }
        if (frontCol.dayOffset === dayOffset) {
            shownOffset = dayOffset
            return
        }
        const ready = initialScrollDone && visible && stage.width > 0
        if (!ready) {
            frontCol.dayOffset = dayOffset
            shownOffset = dayOffset
            titleAnim.stop()
            titleShift = 0
            titleAlpha = 1
            Qt.callLater(scrollToFocus, false)
            return
        }
        const dir = dayOffset > frontCol.dayOffset ? 1 : -1
        slideDir = dir
        backCol.dayOffset = dayOffset
        backCol.x = dir * stage.width
        backCol.opacity = 1
        backCol.visible = true
        slideT = 0
        sliding = true
        runSlide(1)
        titleAnim.restart()
    }

    // Move the slide on from wherever it is to 0 (back to the day being left)
    // or 1 (on to the day being entered). The time it takes is the part of
    // the way that is left, so a turn-around is as smooth as a start.
    function runSlide(to) {
        slideAnim.stop()
        slideAnim.from = slideT
        slideAnim.to = to
        slideAnim.duration = Math.max(160, Math.round(slideBase * Math.abs(to - slideT)))
        slideAnim.restart()
    }
    readonly property int slideBase: 400

    // A step while a slide is running never snaps anything into place: the
    // columns carry on from where they are.
    function retargetSlide() {
        if (dayOffset === frontCol.dayOffset) {
            // Back to the day that was being left: turn the slide around.
            runSlide(0)
            titleAnim.restart()
            return
        }
        if (backCol.dayOffset !== dayOffset)
            backCol.dayOffset = dayOffset
        if (slideAnim.to < 0.5)
            runSlide(1)
        titleAnim.restart()
    }

    // The slide was turned around and has come back: the day that was in
    // front still is.
    function cancelSlide() {
        slideAnim.stop()
        backCol.visible = false
        backCol.x = 0
        frontCol.x = 0
        sliding = false
        slideT = 0
        shownOffset = dayOffset
    }

    onSlideTChanged: {
        if (!sliding)
            return
        // Both columns move on the x axis only, side by side, at full strength.
        frontCol.x = -slideDir * stage.width * slideT
        backCol.x = slideDir * stage.width * (1 - slideT)
    }

    function finishSlide() {
        slideAnim.stop()
        const oldFront = frontCol
        const newFront = backCol
        oldFront.visible = false
        oldFront.x = 0
        oldFront.opacity = 1
        newFront.x = 0
        newFront.opacity = 1
        frontIsA = !frontIsA
        sliding = false
        slideT = 0
        shownOffset = dayOffset
        Qt.callLater(focusAfterSlide)
    }

    // The slide never scrolls. When it has landed (and no other slide has
    // started), a day whose blocks are all above or below the view gets its
    // first block brought into view, as its own movement after the slide.
    function focusAfterSlide() {
        if (sliding || !initialScrollDone)
            return
        const list = blocks
        if (list.length === 0)
            return
        const top = flick.contentY - topPad
        const bottom = top + flick.height
        for (let i = 0; i < list.length; i++)
            if (yOf(list[i].end) > top && yOf(list[i].start) < bottom)
                return
        scrollToFocus(true)
    }

    NumberAnimation {
        id: slideAnim
        target: root
        property: "slideT"
        from: 0
        to: 1
        duration: 400
        // Soft start, long soft landing: the same curve as the page changes.
        easing.type: Easing.BezierSpline
        easing.bezierCurve: [0.32, 0.72, 0, 1, 1, 1]
        onFinished: {
            if (slideAnim.to >= 1)
                root.finishSlide()
            else
                root.cancelSlide()
        }
    }

    // The words of the toolbar: the old ones slip out and fade, then the new
    // ones come in from the side the new day comes from. Nothing is swapped
    // while it can be seen.
    SequentialAnimation {
        id: titleAnim
        ParallelAnimation {
            NumberAnimation {
                target: root; property: "titleShift"
                to: -root.titleDir * 14; duration: 130; easing.type: Easing.InQuad
            }
            NumberAnimation {
                target: root; property: "titleAlpha"
                to: 0; duration: 130; easing.type: Easing.InQuad
            }
        }
        ScriptAction {
            script: {
                root.shownOffset = root.dayOffset
                root.titleShift = root.titleDir * 14
            }
        }
        ParallelAnimation {
            NumberAnimation {
                target: root; property: "titleShift"
                to: 0; duration: 270; easing.type: Easing.OutCubic
            }
            NumberAnimation {
                target: root; property: "titleAlpha"
                to: 1; duration: 230; easing.type: Easing.OutCubic
            }
        }
    }

    onDayKeyChanged: {
        if (root.controller)
            root.controller.syncSelectedDay(root.dayOffset)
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
                Qt.callLater(settle, false)
        }
    }

    Connections {
        target: root.controller ? root.controller : null
        ignoreUnknownSignals: true
        function onDayRequested(key) {
            root.goToKey(key)
        }
        function onSessionChanged() {
            root.initialScrollDone = false
            picker.close()
            dayBox.close()
            root.cancelPlace()
            root.expansion = null
            if (root.dayOffset !== 0)
                root.dayOffset = 0
            else if (root.controller)
                root.controller.syncSelectedDay(0)
            Qt.callLater(root.settle, false)
        }
    }

    Component.onCompleted: {
        built = true
        shownOffset = dayOffset
        refreshZones()
        heights = targetH
        colA.dayOffset = dayOffset
        colB.dayOffset = dayOffset
        prevOffset = dayOffset
        if (SchedulerData.loaded)
            initialScrollDone = true
        Qt.callLater(scrollToFocus, false)
    }

    Timer {
        interval: 30000
        // The card closes or switches tabs without unloading this page, so
        // only tick while the timeline is actually the visible page of an
        // open card. triggeredOnStart updates the clock immediately on open.
        running: root.pageActive && !!root.controller && root.controller.active
        triggeredOnStart: true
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

    // ---- a short note at the bottom (confirmations and refused actions) ----

    property string toastText: ""
    property bool toastBad: false

    function showToast(text, bad) {
        toastText = text
        toastBad = bad === true
        toastTimer.restart()
    }

    Timer {
        id: toastTimer
        interval: 2600
        onTriggered: root.toastText = ""
    }

    Connections {
        target: SchedulerData
        ignoreUnknownSignals: true
        function onActionErrorChanged() {
            if (SchedulerData.actionError !== "" && root.pageActive)
                root.showToast(SchedulerData.actionError, true)
        }
    }

    // The storage button lives in the card's header; it asks the page on
    // screen to open the day's storage.
    Connections {
        target: root.controller
        ignoreUnknownSignals: true
        function onDayStorageRequested() {
            if (root.pageActive)
                root.openDayBox()
        }
    }

    // ---- date toolbar ----

    Item {
        id: toolbar
        anchors { left: parent.left; right: parent.right; top: parent.top }
        height: 62

        // A finished day: the whole header turns green, edge to edge.
        SchedulerDoneGlow {
            anchors.fill: parent
            active: root.dayComplete
            onScreen: !root.controller || root.controller.active
        }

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
            id: dayTitleArea
            objectName: "dayTitleArea"
            anchors {
                left: prev.right; leftMargin: 10
                right: todaySlot.left; rightMargin: 8
                verticalCenter: parent.verticalCenter
            }
            height: 40
            clip: true
            opacity: root.titleAlpha
            transform: Translate { x: root.titleShift }

            Text {
                font.hintingPreference: Font.PreferDefaultHinting
                renderType: Text.NativeRendering
                id: title
                anchors { left: parent.left; right: parent.right; rightMargin: 16; top: parent.top }
                text: SchedulerUtils.dayLabel(root.shownOffset)
                color: dayTitleMouse.containsMouse ? root.headerAccent : Theme.text
                Behavior on color { ColorAnimation { duration: 160 } }
                font.family: Theme.font
                font.pixelSize: 17 * Theme.fontScale
                font.weight: Font.DemiBold
                elide: Text.ElideRight
            }
            // A quiet chevron after the day name: it can be clicked.
            Icon {
                x: Math.min(title.implicitWidth + 5, dayTitleArea.width - 13)
                y: 7
                name: "sortdown"
                size: 12
                strokeWidth: 2.2
                color: dayTitleMouse.containsMouse ? root.headerAccent : Theme.textMuted
                opacity: dayTitleMouse.containsMouse ? 1 : 0.55
                Behavior on opacity { NumberAnimation { duration: 120 } }
                Behavior on color { ColorAnimation { duration: 120 } }
            }
            MouseArea {
                id: dayTitleMouse
                anchors.fill: parent
                hoverEnabled: true
                enabled: !root.sliding
                cursorShape: Qt.PointingHandCursor
                onClicked: root.openDayMenu()
            }
            Text {
                font.hintingPreference: Font.PreferDefaultHinting
                renderType: Text.NativeRendering
                anchors { left: parent.left; right: parent.right; top: title.bottom; topMargin: 2 }
                text: {
                    const shortDate = SchedulerUtils.dateSubLabel(root.shownOffset)
                    const count = root.shownStats.count
                    const parts = count > 0
                        ? count + (count === 1 ? " item" : " items")
                          + "  ·  " + SchedulerUtils.durationLabel(root.shownStats.minutes)
                        : "No scheduled items"
                    const stored = root.shownBoxCount > 0 ? "  \u00b7  " + root.shownBoxCount + " stored" : ""
                    // Today / Yesterday / Tomorrow don't carry the date in the
                    // title, so the subtitle supplies it. Named weekdays already
                    // show the date, and repeating it there just adds noise.
                    if (root.shownOffset === 0 || root.shownOffset === -1 || root.shownOffset === 1)
                        return shortDate + "  ·  " + parts + stored
                    return parts + stored
                }
                color: root.dayComplete ? "#D6F5E4" : Theme.textMuted
                Behavior on color { ColorAnimation { duration: 300 } }
                font.family: Theme.font
                font.pixelSize: 10 * Theme.fontScale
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
                color: todayMouse.containsMouse ? Theme.alpha(root.headerAccent, 0.30)
                    : Theme.alpha(root.headerAccent, 0.16)
                border.width: 1
                border.color: Theme.alpha(root.headerAccent, 0.38)
                Behavior on border.color { ColorAnimation { duration: 300 } }
                opacity: root.dayOffset === 0 ? 0 : 1
                scale: root.dayOffset === 0 ? 0.88 : 1
                visible: opacity > 0.01

                Behavior on opacity { NumberAnimation { duration: 180 } }
                Behavior on scale { NumberAnimation { duration: 220; easing.type: Easing.OutCubic } }
                Behavior on color { ColorAnimation { duration: 110 } }

                Text {
                    font.hintingPreference: Font.PreferDefaultHinting
                    renderType: Text.NativeRendering
                    anchors.centerIn: parent
                    text: "Today"
                    color: Theme.text
                    font.family: Theme.font
                    font.pixelSize: 10 * Theme.fontScale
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
            width: parent.width * (root.shownStats.count > 0 ? root.shownStats.done / root.shownStats.count : 0)
            color: root.headerAccent
            opacity: root.shownStats.count > 0 ? 0.9 : 0
            Behavior on color { ColorAnimation { duration: 500 } }
            Behavior on width { NumberAnimation { duration: 360; easing.type: Easing.OutCubic } }
            Behavior on opacity { NumberAnimation { duration: 220 } }
        }
    }

    // ---- scrollable day area ----

    Flickable {
        id: flick
        anchors {
            left: parent.left; right: parent.right
            top: toolbar.bottom; bottom: parent.bottom
        }
        clip: true
        contentWidth: width
        contentHeight: stage.height
        flickableDirection: Flickable.VerticalFlick
        boundsBehavior: Flickable.StopAtBounds
        pressDelay: 0

        Item {
            id: stage
            width: flick.width
            height: root.topPad + root.layout.total + root.bottomPad

            SchedulerDayColumn {
                id: colA
                tl: root
                width: stage.width
                height: stage.height
            }

            SchedulerDayColumn {
                id: colB
                tl: root
                width: stage.width
                height: stage.height
                visible: false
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

    // Day storage sheet, opened from the tray icon in the toolbar.
    SchedulerDayBox {
        id: dayBox
        controller: root.controller
        z: 52
        onEntryGrabbed: entry => root.beginPlace(entry)
    }

    Rectangle {
        id: toast
        z: 60
        anchors { horizontalCenter: parent.horizontalCenter; bottom: parent.bottom; bottomMargin: 16 }
        width: toastRow.implicitWidth + 28
        height: 32
        radius: 10
        color: "#F22C2C2E"
        border.width: 1
        border.color: root.toastBad ? Theme.alpha(Theme.critical, 0.5) : Theme.alpha(Theme.accent, 0.45)
        opacity: root.toastText !== "" ? 1 : 0
        visible: opacity > 0.01
        Behavior on opacity { NumberAnimation { duration: 180 } }

        Row {
            id: toastRow
            anchors.centerIn: parent
            spacing: 7
            Icon {
                anchors.verticalCenter: parent.verticalCenter
                name: root.toastBad ? "close" : "check"
                size: 10
                strokeWidth: 2.4
                color: root.toastBad ? Theme.critical : Theme.accent
            }
            Text {
                font.hintingPreference: Font.PreferDefaultHinting
                renderType: Text.NativeRendering
                anchors.verticalCenter: parent.verticalCenter
                text: root.toastText
                color: Theme.text
                font.family: Theme.font
                font.pixelSize: 10 * Theme.fontScale
                font.weight: Font.DemiBold
                elide: Text.ElideRight
            }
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
