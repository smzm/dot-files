import QtQuick
import "SchedulerUtils.js" as SchedulerUtils
import "SchedulerLayout.js" as SchedulerLayout
import "../../common"

// One day of the Scheduler timeline: the hour grid, the scheduled blocks, the
// sleep rows and the current-time line. SchedulerTimeline owns two of these
// and slides one out while the other slides in, so going to another day looks
// like turning a page. All sizes come from the timeline (`tl`): the per-hour
// layout, the quarter-hour window and the scroll position are shared, so both
// columns always agree about where a minute is.
//
// Blocks
//   Click         opens the item.
//   Drag          press on a block and move: the block follows the pointer and
//                 snaps to the grid (15 minutes inside the quarter-hour hour,
//                 30 elsewhere). Near the top or bottom of the view the day
//                 scrolls by itself.
//   Edges         the top and bottom edge of a block are handles: dragging one
//                 changes the start or the length and keeps the other edge.
//   Bell          the small bell on a task or module block turns its start and
//                 finish notifications on or off. It is part of the block's hit
//                 test (zone "bell"), so it never starts a drag or opens the item.
//   Right-click   Open, Change status, Move to another day, Send to storage,
//                 Remove from timeline.
//
// A drop is shown at once (`pending`) and handed to the Scheduler helper; the
// saved state then arrives and the pending entry is dropped. If the helper
// refuses, the block glides back and the card shows the reason.
//
// Everything that reacts to the mouse lives in the one MouseArea at the bottom
// of the stacking order. The block delegates only draw, which means a reload of
// the saved state can never destroy the item that is being dragged.
Item {
    id: col
    // `visible` stays true in a closed popup; only animate while it is open.
    readonly property bool onScreen: visible && (!tl || !tl.controller || tl.controller.active)

    property var tl
    property int dayOffset: 0

    readonly property string dayKey: SchedulerUtils.keyForOffset(dayOffset)
    readonly property bool isToday: dayOffset === 0
    readonly property bool isPastDay: dayOffset < 0
    readonly property int nowMin: tl ? tl.nowMinutes : 0
    readonly property bool canSchedule: dayKey >= SchedulerUtils.scheduleCutoff()
    // A stored item is held for the timeline: this visible day draws its ghost
    // and takes the click that places it.
    readonly property bool placingActive: tl !== null && tl.placing !== null
        && col.visible && col.dayKey === tl.dayKey && tl.placing.dayKey === col.dayKey

    readonly property var rawBlocks: SchedulerUtils.timelineBlocks(
        SchedulerData.projects, SchedulerData.sched, dayKey)
    // Drops that the saved state has not confirmed yet: id -> { start, dur } or
    // { gone: true } for a block that left this day.
    property var pending: ({})
    readonly property var blocks: applyPending(rawBlocks, pending)

    // ---- pointer state ----

    // The block that is turning into (or coming back from) its page, see
    // SchedulerCard's hero. The real element of the page is what moves, so the
    // block only has to step aside: `heroReveal` (0..1) is how much of it still
    // shows. It is only ever the short dissolve at either end of the flight,
    // under something that looks exactly like it.
    property string heroHideId: ""
    property real heroReveal: 1
    property string hoverId: ""
    property string hoverZone: ""
    property string dragId: ""
    property string dragMode: ""
    property bool dragActive: false
    property var dragBase: ({ start: 0, dur: 0 })
    property var dragCur: ({ start: 0, dur: 0 })
    property real dragPressMinute: 0
    property int dragLane: 0
    property int dragLanes: 1
    property var pressHit: null
    property real pressY: 0
    property real lastViewY: 0
    property bool justDragged: false
    // True while a block is being dragged and for a moment after, so moves
    // glide instead of jumping. Layout changes (quarter hours, folding) have
    // their own animation and are never delayed by this.
    property bool glide: false

    readonly property real minDur: 15

    function applyPending(list, pend) {
        let out = list
        for (const id in pend) {
            const p = pend[id]
            if (p.gone)
                out = SchedulerUtils.withoutBlock(out, id)
            else
                out = SchedulerUtils.withOverride(out, id, p.start, p.dur)
        }
        return out
    }

    function setPending(id, value) {
        const next = {}
        for (const k in pending)
            next[k] = pending[k]
        if (value === null)
            delete next[id]
        else
            next[id] = value
        pending = next
        if (value !== null)
            pendingTimer.restart()
    }

    // Notification switches that the saved state has not confirmed yet:
    // id -> true / false.
    property var pendingNotify: ({})

    function notifyOf(b) {
        const p = pendingNotify[b.id]
        return p !== undefined ? p : b.notifyOn === true
    }

    function setPendingNotify(id, value) {
        const next = {}
        for (const k in pendingNotify)
            next[k] = pendingNotify[k]
        if (value === null)
            delete next[id]
        else
            next[id] = value
        pendingNotify = next
        if (value !== null)
            pendingNotifyTimer.restart()
        syncModel()
    }

    function reconcileNotify() {
        let changed = false
        const next = {}
        for (const id in pendingNotify) {
            let match = null
            for (let i = 0; i < rawBlocks.length; i++)
                if (rawBlocks[i].id === id) {
                    match = rawBlocks[i]
                    break
                }
            if (match === null || match.notifyOn === pendingNotify[id])
                changed = true
            else
                next[id] = pendingNotify[id]
        }
        if (changed) {
            pendingNotify = next
            syncModel()
        }
    }

    Timer {
        id: pendingNotifyTimer
        interval: 2500
        onTriggered: {
            col.pendingNotify = ({})
            col.syncModel()
        }
    }

    // Switch one block's start and finish notifications.
    function toggleNotify(b) {
        if (!b || !b.canNotify)
            return
        const next = !notifyOf(b)
        setPendingNotify(b.id, next)
        SchedulerData.setBlockNotify(dayKey, b.id, next, ok => {
            if (!ok)
                col.setPendingNotify(b.id, null)
            else if (col.tl)
                col.tl.showToast(next ? "Notifications on  \u00b7  start and finish" : "Notifications off")
        })
    }

    // Take every block off this day (the timeline has already asked). The
    // blocks fade out first; only then is the day really emptied.
    property var fading: ({})
    property var fadeList: []
    function removeAll() {
        const list = blocks
        if (list.length === 0 || fadeTimer.running)
            return
        const f = {}
        for (let i = 0; i < list.length; i++)
            f[list[i].id] = true
        fadeList = list
        fading = f
        fadeTimer.restart()
    }

    function finishRemoveAll() {
        const list = fadeList
        const next = {}
        for (const k in pending)
            next[k] = pending[k]
        for (let i = 0; i < list.length; i++)
            next[list[i].id] = { gone: true }
        pending = next
        pendingTimer.restart()
        SchedulerData.clearDay(dayKey, result => {
            col.fading = ({})
            if (!result || result.ok !== true)
                col.pending = ({})
            else if (col.tl) {
                const n = result.removed || list.length
                col.tl.showToast("Removed " + n + (n === 1 ? " item" : " items") + " from this day")
            }
        })
        fading = ({})
    }

    Timer {
        id: fadeTimer
        interval: 280
        onTriggered: col.finishRemoveAll()
    }

    // Drop pending entries the saved state now agrees with.
    function reconcile() {
        let changed = false
        const next = {}
        for (const id in pending) {
            const p = pending[id]
            let match = null
            for (let i = 0; i < rawBlocks.length; i++)
                if (rawBlocks[i].id === id) {
                    match = rawBlocks[i]
                    break
                }
            const settled = p.gone ? match === null
                : (match === null || (match.start === p.start && match.dur === p.dur))
            if (settled)
                changed = true
            else
                next[id] = p
        }
        if (changed)
            pending = next
    }

    onRawBlocksChanged: {
        reconcile()
        reconcileNotify()
    }
    onBlocksChanged: syncModel()
    Component.onCompleted: syncModel()

    Timer {
        id: pendingTimer
        interval: 2500
        onTriggered: col.pending = ({})
    }

    Timer {
        id: glideTimer
        interval: 650
        onTriggered: col.glide = false
    }

    // The delegates hang off a ListModel that is updated in place, so a block
    // keeps its item (and its hover and animation state) across reloads.
    ListModel { id: blockModel }

    function syncModel() {
        const list = blocks
        const seen = {}
        for (let i = 0; i < list.length; i++)
            seen[list[i].id] = true
        for (let r = blockModel.count - 1; r >= 0; r--)
            if (!seen[blockModel.get(r).bid])
                blockModel.remove(r)
        const at = {}
        for (let r = 0; r < blockModel.count; r++)
            at[blockModel.get(r).bid] = r
        for (let i = 0; i < list.length; i++) {
            const b = list[i]
            const row = {
                bid: b.id, kind: b.kind, ref: b.ref, start: b.start, dur: b.dur,
                end: b.end, label: b.name, tint: b.color,
                projectName: b.projectName || "", done: b.done === true,
                status: b.status || "",
                canNotify: b.canNotify === true, notifyOn: notifyOf(b),
                lane: b.lane, lanes: b.lanes
            }
            if (at[b.id] === undefined)
                blockModel.append(row)
            else
                blockModel.set(at[b.id], row)
        }
    }

    // ---- geometry shared by drawing and hit testing ----

    function geomOf(start, end, lane, lanes) {
        const laneWidth = (width - tl.blockLeft - tl.blockRight) / Math.max(1, lanes)
        const top = tl.yOf(start)
        return {
            x: tl.blockLeft + lane * laneWidth,
            y: tl.topPad + top,
            w: Math.max(60, laneWidth - (lanes > 1 ? 5 : 0)),
            h: Math.max(20, tl.yOf(end) - top - 2)
        }
    }

    // The chevron on a block: ">" on a project or module opens the sheet that
    // picks a more specific module or task; "<" on a task (the last layer)
    // steps back up its structure so another module or task can be chosen.
    function drillShown(b, g) {
        return g.w >= 80
    }

    function drillGlyph(b) {
        return b.kind === "task" ? "chevronleft" : "chevronright"
    }

    function drillRect(g) {
        const compact = g.h + 2 < 42
        const size = compact ? 16 : 22
        return { x: g.x + g.w - size - 5, y: g.y + (compact ? (g.h - size) / 2 : 4), size: size }
    }

    // The bell of a block: shown on tasks and modules. A block that has the
    // ">" button always keeps its bell, even once its hour is past; a plain
    // past block with no notifications to switch off hides it. Compact blocks
    // (one line) get a smaller bell centred in the line.
    function bellShown(b, g) {
        return b.canNotify === true && g.w >= 80
            && (drillShown(b, g) || notifyOf(b) || !isPast(b))
    }

    function bellRect(g, b) {
        const compact = g.h + 2 < 42
        const size = compact ? 16 : 22
        const drillSpace = b && drillShown(b, g) ? size + 4 : 0
        return { x: g.x + g.w - drillSpace - size - 5,
            y: g.y + (compact ? (g.h - size) / 2 : 4), size: size }
    }

    // The block under (x, y) and which part of it: "top" and "bottom" are the
    // resize edges, "drill" the ">" refinement button, "bell" the notification
    // switch, "body" the rest. Later blocks are drawn above earlier ones, so
    // they win.
    function hitTest(x, y) {
        const list = blocks
        for (let i = list.length - 1; i >= 0; i--) {
            const b = list[i]
            if (SchedulerLayout.hiddenByFold(tl.sleep, b))
                continue
            const g = geomOf(b.start, b.end, b.lane, b.lanes)
            if (x < g.x || x > g.x + g.w || y < g.y || y > g.y + g.h)
                continue
            if (drillShown(b, g)) {
                const r = drillRect(g)
                if (x >= r.x - 3 && x <= r.x + r.size + 3 && y >= r.y - 3 && y <= r.y + r.size + 3)
                    return { block: b, zone: "drill" }
            }
            if (bellShown(b, g)) {
                const r = bellRect(g, b)
                if (x >= r.x - 3 && x <= r.x + r.size + 3 && y >= r.y - 3 && y <= r.y + r.size + 3)
                    return { block: b, zone: "bell" }
            }
            const edge = Math.min(7, g.h * 0.28)
            const zone = y - g.y < edge ? "top" : (g.y + g.h - y < edge ? "bottom" : "body")
            return { block: b, zone: zone }
        }
        return null
    }

    function isPast(b) {
        return isPastDay || (isToday && b.start + b.dur <= nowMin)
    }

    // The delegate that draws block `id`, or null.
    function blockItem(id) {
        for (let i = 0; i < blockRepeater.count; i++) {
            const it = blockRepeater.itemAt(i)
            if (it && it.bid === id)
                return it
        }
        return null
    }

    // What the card needs to morph block `b` into its page (or back): where it
    // is (in this column's coordinates) and how it looks. `styleHover` is the
    // block as it looks under the pointer (the way it is left), `styleRest` the
    // way it looks at rest (the way it is returned to); both carry the exact
    // place of every word and mark, so the element it turns into can wear them.
    function heroSource(b) {
        const g = geomOf(b.start, b.end, b.lane, b.lanes)
        const past = isPast(b)
        const it = blockItem(b.id)
        return {
            item: col, blockId: b.id, hot: true, x: g.x, y: g.y, w: g.w, h: g.h,
            color: past ? SchedulerUtils.mutedColor(b.color, 0.8) : b.color,
            title: b.name, past: past, done: b.done === true, kind: b.kind,
            subtitle: SchedulerUtils.timeLabel(b.start) + "\u2013" + SchedulerUtils.timeLabel(b.start + b.dur)
                + "  \u00b7  " + SchedulerUtils.durationLabel(b.dur),
            styleHover: it ? it.heroStyle(true) : null,
            styleRest: it ? it.heroStyle(false) : null
        }
    }

    // The same, looked up by block id (null when the block is not on this day).
    function heroSourceById(id) {
        const list = blocks
        for (let i = 0; i < list.length; i++)
            if (list[i].id === id && !SchedulerLayout.hiddenByFold(tl.sleep, list[i]))
                return heroSource(list[i])
        return null
    }

    function timeText(start, dur) {
        return SchedulerUtils.timeLabel(start) + " \u2013 " + SchedulerUtils.timeLabel(start + dur)
    }

    // ---- dragging ----

    function beginDrag() {
        const hit = pressHit
        if (!hit)
            return
        const b = hit.block
        dragId = b.id
        dragMode = hit.zone === "body" ? "move" : hit.zone
        dragBase = { start: b.start, dur: b.dur }
        dragCur = { start: b.start, dur: Math.max(b.dur, minDur) }
        dragLane = b.lane
        dragLanes = b.lanes
        dragActive = true
        glide = true
        glideTimer.stop()
        hoverId = b.id
        tl.controller && tl.controller.closeMenu()
    }

    function updateDrag(contentY) {
        const m = tl.minuteAtY(contentY - tl.topPad)
        const res = SchedulerLayout.dragResult(
            tl.hourKinds, tl.sleep, dragMode, dragBase, m - dragPressMinute, minDur)
        if (res.start !== dragCur.start || res.dur !== dragCur.dur)
            dragCur = res
    }

    function endDrag(commit) {
        if (!dragActive) {
            clearPress()
            return
        }
        const id = dragId
        const res = dragCur
        const base = dragBase
        dragActive = false
        dragId = ""
        dragMode = ""
        justDragged = true
        clearPress()
        glideTimer.restart()
        if (!commit || (res.start === base.start && res.dur === base.dur))
            return
        setPending(id, { start: res.start, dur: res.dur })
        SchedulerData.moveBlock(dayKey, id, dayKey, res.start, res.dur, result => {
            if (!result || result.ok !== true) {
                glide = true
                glideTimer.restart()
                setPending(id, null)
            }
        })
    }

    function clearPress() {
        pressHit = null
        tl.flickable.interactive = true
    }

    Timer {
        id: autoScroll
        interval: 16
        repeat: true
        running: col.dragActive || col.placingActive
        onTriggered: {
            const flick = col.tl.flickable
            const zone = 44
            let speed = 0
            if (col.lastViewY < zone)
                speed = -Math.min(14, (zone - col.lastViewY) * 0.45)
            else if (col.lastViewY > flick.height - zone)
                speed = Math.min(14, (col.lastViewY - (flick.height - zone)) * 0.45)
            if (speed === 0)
                return
            const maxY = Math.max(0, flick.contentHeight - flick.height)
            const next = Math.max(0, Math.min(maxY, flick.contentY + speed))
            if (next === flick.contentY)
                return
            flick.contentY = next
            if (col.dragActive)
                col.updateDrag(col.lastViewY + flick.contentY)
            else if (col.placingActive)
                col.tl.setPlaceMinute(col.tl.minuteAtY(col.lastViewY + flick.contentY - col.tl.topPad))
        }
    }

    // The little status mark of a timeline block. Not started: a hollow ring.
    // In progress: a ring with a core and a halo that breathe. Done: a disc in
    // the project colour with a tick.
    component StatusMark: Item {
        id: mark
        property real size: 14
        property string status: ""
        property bool done: false
        property bool past: false
        property bool animate: true
        property string tone: "#5e6ad2"
        width: size
        height: size

        readonly property color ringColor: past ? Theme.alpha(Theme.text, 0.28)
            : SchedulerUtils.lighten(tone, 0.5)

        Rectangle {
            visible: !mark.done && mark.status !== "doing"
            anchors.fill: parent
            radius: width / 2
            color: "transparent"
            border.width: Math.max(1, mark.size / 9)
            border.color: mark.past ? mark.ringColor : Theme.alpha(mark.ringColor, 0.75)
        }
        Rectangle {
            id: halo
            visible: !mark.done && mark.status === "doing" && !mark.past
            anchors.centerIn: parent
            width: mark.size
            height: width
            radius: width / 2
            color: "transparent"
            border.width: 1
            border.color: mark.ringColor
            property real k: 0
            scale: 1 + k * 0.7
            opacity: 0.7 * (1 - k)
            NumberAnimation on k {
                running: halo.visible && mark.animate
                loops: Animation.Infinite
                from: 0; to: 1; duration: 1600; easing.type: Easing.OutCubic
            }
        }
        Rectangle {
            visible: !mark.done && mark.status === "doing"
            anchors.fill: parent
            radius: width / 2
            color: "transparent"
            border.width: Math.max(1, mark.size / 9)
            border.color: mark.ringColor
            Rectangle {
                anchors.centerIn: parent
                width: Math.round(mark.size * 0.42)
                height: width
                radius: width / 2
                color: mark.ringColor
            }
        }
        Rectangle {
            visible: mark.done
            anchors.fill: parent
            radius: width / 2
            color: mark.past ? Theme.alpha(Theme.text, 0.3) : SchedulerUtils.lighten(mark.tone, 0.1)
            Icon {
                anchors.centerIn: parent
                name: "check"
                size: Math.round(mark.size * 0.66)
                strokeWidth: 2.6
                color: "#14151A"
            }
        }
    }

    // ---- context menu ----

    function statusOf(b) {
        const r = SchedulerUtils.resolve(SchedulerData.projects, b.kind, b.ref)
        if (!r)
            return ""
        if (b.kind === "task")
            return r.item.status || "todo"
        const tasks = b.kind === "module"
            ? SchedulerUtils.moduleTasks(r.item) : SchedulerUtils.projectTasks(r.item)
        if (tasks.length === 0)
            return ""
        const first = tasks[0].status || "todo"
        for (let i = 1; i < tasks.length; i++)
            if ((tasks[i].status || "todo") !== first)
                return ""
        return first
    }

    function hasTasks(b) {
        if (b.kind === "task")
            return true
        const r = SchedulerUtils.resolve(SchedulerData.projects, b.kind, b.ref)
        if (!r)
            return false
        return (b.kind === "module" ? SchedulerUtils.moduleTasks(r.item)
            : SchedulerUtils.projectTasks(r.item)).length > 0
    }

    function dayChoice(id, label, delta) {
        const key = SchedulerUtils.shiftKey(dayKey, delta)
        return { id: id, label: label, enabled: key !== null && key >= SchedulerUtils.scheduleCutoff() }
    }

    function openBlockMenu(b, x, y) {
        if (!tl.controller)
            return
        const current = statusOf(b)
        const statuses = []
        for (let i = 0; i < SchedulerUtils.STATUS.length; i++)
            statuses.push({
                id: "status:" + SchedulerUtils.STATUS[i][0],
                label: SchedulerUtils.STATUS[i][1],
                checked: current === SchedulerUtils.STATUS[i][0]
            })
        const days = [
            dayChoice("move:-1", "Previous day", -1),
            dayChoice("move:1", "Next day", 1),
            dayChoice("move:7", "Same day next week", 7),
            { id: "move:pick", label: "Choose a day\u2026" }
        ]
        const items = [
            { id: "open", label: "Open", icon: "folder" },
            { id: "status", label: "Change status", icon: "list", submenu: statuses, enabled: hasTasks(b) },
            { id: "move", label: "Move to day", icon: "calendar", submenu: days }
        ]
        // Storage is intentionally limited to today and future days. Past
        // timeline entries remain removable, but cannot be sent to day storage.
        if (dayKey >= SchedulerData.localDayKey()) {
            items.push({ separator: true })
            items.push({ id: "toStorage", label: "Send to storage", icon: "daybox" })
        }
        items.push({ separator: true })
        items.push({ id: "remove", label: "Remove from timeline", icon: "trash", danger: true })

        tl.controller.openMenu(col, x, y, items, id => {
            if (id === "open")
                tl.controller.openBlock(b.kind, b.ref, heroSource(b))
            else if (id === "toStorage")
                sendToStorage(b)
            else if (id === "remove")
                removeBlock(b)
            else if (id === "move:pick")
                pickDayFor(b)
            else if (id.indexOf("move:") === 0)
                moveToDay(b, SchedulerUtils.shiftKey(dayKey, Number(id.slice(5))))
            else if (id.indexOf("status:") === 0)
                SchedulerData.setStatus(b.kind, b.ref, id.slice(7))
        })
    }

    function sendToStorage(b) {
        if (!b || dayKey < SchedulerData.localDayKey())
            return
        setPending(b.id, { gone: true })
        SchedulerData.boxFromTimeline(dayKey, b.id, result => {
            if (!result || result.ok !== true) {
                setPending(b.id, null)
                return
            }
            if (tl)
                tl.showToast(result.duplicate ? "Already in day storage" : "Sent to day storage")
        })
    }

    function removeBlock(b) {
        setPending(b.id, { gone: true })
        SchedulerData.removeBlock(dayKey, b.id, ok => {
            if (!ok)
                setPending(b.id, null)
        })
    }

    function moveToDay(b, key) {
        if (!key || key === dayKey)
            return
        setPending(b.id, { gone: true })
        SchedulerData.moveBlock(dayKey, b.id, key, b.start, b.dur, result => {
            if (!result || result.ok !== true)
                setPending(b.id, null)
            else if (tl)
                tl.showToast("Moved to " + SchedulerUtils.dayTitle(key))
        })
    }

    function pickDayFor(b) {
        if (tl.controller && tl.controller.pickDay)
            tl.controller.pickDay(key => col.moveToDay(b, key))
    }

    // ---- day grid ----

    // Everything before now on today (or the whole day when it has passed)
    // sits under a faint veil, so the hours that are over read as over.
    Rectangle {
        visible: col.isPastDay || (col.isToday && col.nowMin > 0)
        x: col.tl.blockLeft - 8
        width: col.width - x - 2
        y: col.tl.topPad
        height: col.isPastDay ? col.tl.layout.total : col.tl.yOf(col.nowMin)
        radius: 10
        color: Theme.alpha(Theme.text, 0.028)
    }

    // The quarter-hour window: a faint panel behind its rows.
    Rectangle {
        readonly property var win: col.tl.shownExpansion
        visible: win !== null && opacity > 0.01
        opacity: col.tl.expansion ? 1 : 0
        x: col.tl.blockLeft - 8
        width: col.width - x - 2
        y: win ? col.tl.topPad + col.tl.layout.hourTop[win.from] : 0
        height: win ? col.tl.layout.hourTop[win.to] + col.tl.layout.hourH[win.to]
            - col.tl.layout.hourTop[win.from] : 0
        radius: 12
        color: Theme.alpha(Theme.accent, 0.05)
        border.width: 1
        border.color: Theme.alpha(Theme.accent, 0.14)
        Behavior on opacity { NumberAnimation { duration: 220 } }
    }

    // Today's current hour band.
    Rectangle {
        visible: col.isToday && col.tl.hourKinds[col.tl.currentHour] !== "folded"
        x: col.tl.blockLeft - 6
        width: col.width - x - 4
        y: col.tl.topPad + col.tl.layout.hourTop[col.tl.currentHour]
        height: col.tl.layout.hourH[col.tl.currentHour]
        radius: 10
        color: Theme.alpha(Theme.accent, 0.06)
    }

    // Hour grid and labels. Hours squeezed into a folded sleep row fade out as
    // their height collapses, so nothing is drawn on top of the thin row.
    Repeater {
        model: 24
        delegate: Item {
            id: hourRow
            required property int index

            readonly property real rowHeight: col.tl.layout.hourH[index]
            readonly property bool current: col.isToday && index === col.tl.currentHour
            // 0 = normal height, 1 = fully quarter-hour.
            readonly property real quarterness: Math.max(0, Math.min(1,
                (rowHeight - SchedulerLayout.NORMAL_H) / (SchedulerLayout.EXPANDED_H - SchedulerLayout.NORMAL_H)))

            y: col.tl.topPad + col.tl.layout.hourTop[index]
            width: col.width
            height: rowHeight
            opacity: col.tl.hourKinds[index] === "folded" ? 0
                : Math.max(0, Math.min(1, (rowHeight - 14) / 40))
            Behavior on opacity { NumberAnimation { duration: 140 } }

            Rectangle {
                x: col.tl.blockLeft - 12
                y: 0
                width: col.width - x - col.tl.blockRight + 4
                height: 1
                color: Theme.alpha(Theme.text, index === 0 ? 0.09 : 0.055)
            }

            // Half-hour tick, a quiet detail on the left rail. It gives way to
            // the quarter rows when the hour is expanded.
            Rectangle {
                x: col.tl.gutter - 5
                y: hourRow.rowHeight / 2
                width: 5
                height: 1
                color: Theme.alpha(Theme.text, 0.16)
                opacity: 1 - hourRow.quarterness
            }

            // Quarter rows: a hairline, a rail tick and a time label at :15,
            // :30 and :45.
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
                        x: col.tl.blockLeft - 12
                        width: col.width - x - col.tl.blockRight + 4
                        height: 1
                        color: Theme.alpha(Theme.text, quarter === 2 ? 0.07 : 0.04)
                    }
                    Rectangle {
                        x: col.tl.gutter - (quarter === 2 ? 5 : 3)
                        width: quarter === 2 ? 5 : 3
                        height: 1
                        color: Theme.alpha(Theme.text, quarter === 2 ? 0.22 : 0.14)
                    }
                    Text {
                        font.hintingPreference: Font.PreferDefaultHinting
                        renderType: Text.NativeRendering
                        x: 4
                        y: -6
                        width: 42
                        horizontalAlignment: Text.AlignRight
                        text: SchedulerUtils.pad2(hourRow.index) + ":" + SchedulerUtils.pad2(quarter * 15)
                        color: Theme.textMuted
                        opacity: quarter === 2 ? 0.62 : 0.42
                        font.family: Theme.font
                        font.pixelSize: 9 * Theme.fontScale
                    }
                }
            }

            Text {
                font.hintingPreference: Font.PreferDefaultHinting
                renderType: Text.NativeRendering
                x: 4
                y: -7
                width: 42
                horizontalAlignment: Text.AlignRight
                text: SchedulerUtils.pad2(index) + ":00"
                color: current ? Theme.accent : Theme.textMuted
                opacity: current ? 1 : 0.72
                font.family: Theme.font
                font.pixelSize: 10 * Theme.fontScale
                font.weight: current ? Font.DemiBold : Font.Normal
            }
        }
    }

    // Vertical rail.
    Rectangle {
        x: col.tl.gutter
        y: col.tl.topPad - 6
        width: 1
        height: col.tl.layout.total + 12
        color: Theme.alpha(Theme.text, 0.075)
    }

    // ---- pointer ----

    MouseArea {
        id: ma
        anchors.fill: parent
        enabled: col.visible
        hoverEnabled: true
        acceptedButtons: Qt.LeftButton | Qt.RightButton
        preventStealing: col.dragActive || col.placingActive
        cursorShape: {
            if (col.placingActive)
                return Qt.CrossCursor
            if (col.dragActive)
                return col.dragMode === "move" ? Qt.ClosedHandCursor : Qt.SizeVerCursor
            if (col.hoverZone === "top" || col.hoverZone === "bottom")
                return Qt.SizeVerCursor
            if (col.hoverZone === "body" || col.hoverZone === "bell")
                return Qt.PointingHandCursor
            return Qt.ArrowCursor
        }

        onPressed: mouse => {
            col.justDragged = false
            col.lastViewY = mouse.y - col.tl.flickable.contentY
            if (col.placingActive) {
                if (mouse.button === Qt.LeftButton)
                    col.tl.setPlaceMinute(col.tl.minuteAtY(mouse.y - col.tl.topPad))
                return
            }
            if (mouse.button !== Qt.LeftButton)
                return
            const hit = col.hitTest(mouse.x, mouse.y)
            if (!hit || hit.zone === "bell")
                return
            col.pressHit = hit
            col.pressY = mouse.y
            col.dragPressMinute = col.tl.minuteAtY(mouse.y - col.tl.topPad)
            // The block, not the day, takes this drag.
            col.tl.flickable.interactive = false
        }

        onPositionChanged: mouse => {
            col.lastViewY = mouse.y - col.tl.flickable.contentY
            if (col.placingActive) {
                col.tl.setPlaceMinute(col.tl.minuteAtY(mouse.y - col.tl.topPad))
                return
            }
            if (col.pressHit && (mouse.buttons & Qt.LeftButton)) {
                if (!col.dragActive && Math.abs(mouse.y - col.pressY) >= 4)
                    col.beginDrag()
                if (col.dragActive)
                    col.updateDrag(mouse.y)
                return
            }
            const hit = col.hitTest(mouse.x, mouse.y)
            col.hoverId = hit ? hit.block.id : ""
            col.hoverZone = hit ? hit.zone : ""
        }

        onReleased: mouse => col.endDrag(true)
        onCanceled: col.endDrag(false)
        onExited: {
            if (!col.dragActive && !col.placingActive) {
                col.hoverId = ""
                col.hoverZone = ""
            }
        }

        onClicked: mouse => {
            if (col.placingActive) {
                if (mouse.button === Qt.RightButton) {
                    col.tl.cancelPlace()
                } else {
                    col.tl.setPlaceMinute(col.tl.minuteAtY(mouse.y - col.tl.topPad))
                    col.tl.commitPlace(col.tl.placeMinute)
                }
                return
            }
            if (col.justDragged)
                return
            const hit = col.hitTest(mouse.x, mouse.y)
            if (mouse.button === Qt.RightButton) {
                if (hit)
                    col.openBlockMenu(hit.block, mouse.x, mouse.y)
                else
                    col.tl.openTimelineMenu(col, mouse.x, mouse.y)
                return
            }
            if (hit && hit.zone === "drill") {
                col.tl.openRefinePicker(hit.block, col.dayKey)
                return
            }
            if (hit && hit.zone === "bell") {
                col.toggleNotify(hit.block)
                return
            }
            if (hit && col.tl.controller)
                col.tl.controller.openBlock(hit.block.kind, hit.block.ref, col.heroSource(hit.block))
        }

        onDoubleClicked: mouse => {
            if (col.placingActive)
                return
            if (mouse.button === Qt.LeftButton && !col.hitTest(mouse.x, mouse.y))
                col.tl.toggleExpansionAt(mouse.y)
        }
    }

    // ---- scheduled blocks ----

    Repeater {
        id: blockRepeater
        model: blockModel
        delegate: Item {
            id: block

            required property string bid
            required property string kind
            required property string ref
            required property real start
            required property real dur
            required property real end
            required property string label
            required property string tint
            required property string projectName
            required property bool done
            required property string status
            required property bool canNotify
            required property bool notifyOn
            required property int lane
            required property int lanes

            readonly property bool dragging: col.dragActive && col.dragId === bid
            readonly property real bStart: dragging ? col.dragCur.start : start
            readonly property real bDur: dragging ? col.dragCur.dur : dur
            readonly property real bEnd: dragging ? Math.min(1440, bStart + Math.max(bDur, 20)) : end
            readonly property real topY: col.tl.yOf(bStart)
            readonly property real blockHeight: col.tl.yOf(bEnd) - topY
            readonly property real laneWidth: (col.width - col.tl.blockLeft - col.tl.blockRight) / Math.max(1, lanes)
            readonly property bool compact: blockHeight < 42
            readonly property bool past: !dragging && (col.isPastDay || (col.isToday && start + dur <= col.nowMin))
            readonly property bool hovered: col.hoverId === bid || dragging
            readonly property color baseColor: past ? SchedulerUtils.mutedColor(tint, 0.8) : tint
            // What the block's status looks like: a finished block is hatched in
            // its project colour, a block in progress is vivid and glows, one
            // not started is light and hollow.
            readonly property bool isDoing: !done && status === "doing"
            readonly property bool isTodo: !done && status !== "doing"
            readonly property string tone: String(baseColor)
            readonly property color titleTone: past ? Theme.textMuted
                : done ? Theme.alpha(Theme.text, 0.62) : Theme.text
            function lookFor(hover) { return SchedulerUtils.blockLook(status, done, past, hover) }
            function borderFor(hover) {
                const l = lookFor(hover)
                return hover ? SchedulerUtils.lighten(tone, 0.25)
                    : SchedulerUtils.colorAlpha(isDoing && !past ? SchedulerUtils.lighten(tone, 0.2) : tone, l.border)
            }
            readonly property bool inFold: SchedulerLayout.hiddenByFold(col.tl.sleep, { start: start, end: end })

            readonly property bool heldByHero: col.heroHideId === bid
            // ">" on projects and modules, "<" on tasks: see drillShown().
            readonly property bool showDrill: width >= 80
            readonly property string drillGlyph: col.drillGlyph({ kind: kind })
            readonly property real drillSize: compact ? 16 : 22
            readonly property real drillX: width - drillSize - 5
            readonly property real drillY: compact ? (height - drillSize) / 2 : 4
            readonly property real drillReserve: showDrill ? drillSize + 4 : 0
            // The bell: see bellShown() above; this is the same rule for drawing.
            readonly property bool showBell: canNotify && width >= 80 && (showDrill || notifyOn || !past)
            readonly property real bellSize: compact ? 16 : 22
            readonly property real bellX: width - bellSize - 5 - drillReserve
            readonly property real bellY: compact ? (height - bellSize) / 2 : 4
            readonly property real bellReserve: (showBell ? bellSize + 6 : 0) + drillReserve

            visible: !inFold && !(heldByHero && col.heroReveal <= 0.001)
            z: dragging ? 4 : 2
            x: Math.round(col.tl.blockLeft + lane * laneWidth)
            y: Math.round(col.tl.topPad + topY)
            width: Math.round(Math.max(60, laneWidth - (lanes > 1 ? 5 : 0)))
            height: Math.round(Math.max(20, blockHeight - 2))
            scale: dragging ? 1.018 : 1
            property real fadeK: col.fading[bid] === true ? 0 : 1
            Behavior on fadeK { NumberAnimation { duration: 240; easing.type: Easing.OutCubic } }
            // A block that is new to the day eases in; it never pops.
            property real enterK: 0
            Behavior on enterK { NumberAnimation { duration: 280; easing.type: Easing.OutCubic } }
            Component.onCompleted: enterK = 1
            opacity: (heldByHero ? col.heroReveal : 1) * fadeK * enterK
                * (past && !hovered ? 0.6 : (done && !hovered ? 0.8 : 1))

            // Everything the morph needs to start from, or land on, this block:
            // its surface, the exact place of its name (which travels as the real
            // text of the element it opens into) and of every other word and mark
            // (in this block's own coordinates).
            function heroStyle(hover) {
                const base = String(block.baseColor)
                const past = block.past
                const lk = block.lookFor(hover)
                const style = {
                    radius: body.radius,
                    c0: SchedulerUtils.colorAlpha(block.tone, lk.a0),
                    c1: SchedulerUtils.colorAlpha(block.tone, lk.a1),
                    border: block.borderFor(hover),
                    opacity: hover ? 1 : (past ? 0.6 : (block.done ? 0.8 : 1)),
                    hatch: block.done ? { color: SchedulerUtils.colorAlpha(SchedulerUtils.lighten(block.tone, 0.15), past ? 0.22 : (hover ? 0.5 : 0.38)),
                                          inset: block.compact ? 2 : 3 } : null,
                    bar: { x: 1, w: block.isDoing ? 4 : 3, top: block.compact ? 4 : 6,
                           color: SchedulerUtils.lighten(base, 0.12), on: !past },
                    title: null, lines: [], glyph: null, bell: null, drill: null
                }
                const titleColor = String(block.titleTone)
                const weight = past || block.isTodo ? (past ? Font.Normal : Font.Medium) : Font.DemiBold
                if (block.compact) {
                    const t = compactTitle.mapToItem(block, 0, 0)
                    style.title = { text: block.label, x: t.x, y: t.y, w: compactTitle.width, px: 10,
                                    color: titleColor, weight: weight, strike: block.done }
                } else {
                    const t = regTitle.mapToItem(block, 0, 0)
                    style.title = { text: block.label, x: t.x, y: t.y, w: regTitle.width, px: 12,
                                    color: titleColor, weight: weight, strike: block.done }
                    if (statusGlyph.visible && statusGlyph.name !== "") {
                        const g = statusGlyph.mapToItem(block, 0, 0)
                        style.glyph = { name: statusGlyph.name, x: g.x, y: g.y, size: statusGlyph.size,
                                        color: String(statusGlyph.color) }
                    }
                }
                if (block.showDrill)
                    style.drill = { rx: block.width - block.drillX - block.drillSize, y: block.drillY,
                                    size: block.drillSize, name: block.drillGlyph }
                if (block.showBell)
                    style.bell = { rx: block.width - block.bellX - block.bellSize, y: block.bellY,
                                   size: block.bellSize, on: block.notifyOn }
                return style
            }

            Behavior on x { NumberAnimation { duration: 170; easing.type: Easing.OutCubic } }
            Behavior on width { NumberAnimation { duration: 170; easing.type: Easing.OutCubic } }
            Behavior on y { enabled: col.glide; NumberAnimation { duration: 120; easing.type: Easing.OutCubic } }
            Behavior on height { enabled: col.glide; NumberAnimation { duration: 120; easing.type: Easing.OutCubic } }
            Behavior on scale { NumberAnimation { duration: 140; easing.type: Easing.OutCubic } }
            Behavior on opacity { enabled: !block.heldByHero; NumberAnimation { duration: 160 } }

            // Soft shadow under a block that is being moved.
            Rectangle {
                anchors.fill: body
                anchors.topMargin: 5
                anchors.leftMargin: 2
                anchors.rightMargin: 2
                radius: body.radius
                color: "#000000"
                opacity: block.dragging ? 0.34 : 0
                Behavior on opacity { NumberAnimation { duration: 160 } }
            }

            // In progress: a soft outline that breathes around the block.
            Rectangle {
                id: glow
                visible: block.isDoing && !block.past
                anchors.fill: body
                anchors.margins: -2
                radius: body.radius + 2
                color: "transparent"
                border.width: 2
                border.color: SchedulerUtils.colorAlpha(SchedulerUtils.lighten(block.tone, 0.2), glowA)
                property real glowA: 0.16
                SequentialAnimation on glowA {
                    running: glow.visible && col.onScreen
                    loops: Animation.Infinite
                    NumberAnimation { to: 0.46; duration: 1300; easing.type: Easing.InOutSine }
                    NumberAnimation { to: 0.16; duration: 1300; easing.type: Easing.InOutSine }
                }
            }

            Rectangle {
                id: body
                anchors.fill: parent
                radius: block.compact ? 7 : 11
                clip: true
                border.width: 1
                border.color: block.dragging ? SchedulerUtils.lighten(block.tone, 0.45)
                    : block.borderFor(block.hovered)

                gradient: Gradient {
                    orientation: Gradient.Horizontal
                    GradientStop {
                        position: 0
                        color: SchedulerUtils.colorAlpha(block.tone, block.lookFor(block.hovered).a0)
                    }
                    GradientStop {
                        position: 1
                        color: SchedulerUtils.colorAlpha(block.tone, block.lookFor(block.hovered).a1)
                    }
                }

                Behavior on border.color { ColorAnimation { duration: 140 } }

                // Done: diagonal hatching in the project colour.
                SchedulerHatch {
                    anchors.fill: parent
                    visible: block.done
                    inset: block.compact ? 2 : 3
                    color: SchedulerUtils.colorAlpha(SchedulerUtils.lighten(block.tone, 0.15),
                                                      block.past ? 0.22 : (block.hovered ? 0.5 : 0.38))
                }

                // Project/module colour edge. A block that lies in the past
                // gets a dotted edge instead of a solid one.
                Rectangle {
                    visible: !block.past
                    anchors {
                        left: parent.left; leftMargin: 1
                        top: parent.top; bottom: parent.bottom
                        topMargin: block.compact ? 4 : 6; bottomMargin: block.compact ? 4 : 6
                    }
                    width: block.isDoing ? 4 : 3
                    radius: width / 2
                    color: SchedulerUtils.lighten(block.baseColor, 0.12)
                }
                Item {
                    visible: block.past
                    anchors {
                        left: parent.left; leftMargin: 1
                        top: parent.top; bottom: parent.bottom
                        topMargin: 5; bottomMargin: 5
                    }
                    width: 3
                    Repeater {
                        model: Math.max(0, Math.floor((block.height - 10) / 6))
                        delegate: Rectangle {
                            required property int index
                            y: index * 6
                            width: 3
                            height: 3
                            radius: 1.5
                            color: SchedulerUtils.colorAlpha(block.baseColor, 0.8)
                        }
                    }
                }

                // Compact rows: only the item's name (and its status mark),
                // so a block reads as just "project", "module" or "task".
                Row {
                    visible: block.compact
                    anchors { left: parent.left; leftMargin: 11; right: parent.right; rightMargin: 8 + block.bellReserve; verticalCenter: parent.verticalCenter }
                    spacing: 6
                    StatusMark {
                        id: compactDot
                        anchors.verticalCenter: parent.verticalCenter
                        visible: block.status !== ""
                        size: 9
                        status: block.status
                        done: block.done
                        past: block.past
                        animate: col.onScreen
                        tone: block.tone
                    }
                    Text {
                        font.hintingPreference: Font.PreferDefaultHinting
                        renderType: Text.NativeRendering
                        id: compactTitle
                        anchors.verticalCenter: parent.verticalCenter
                        width: parent.width - (compactDot.visible ? compactDot.width + parent.spacing : 0)
                        text: block.label
                        color: block.titleTone
                        font.family: Theme.font
                        font.pixelSize: 10 * Theme.fontScale
                        font.weight: block.past ? Font.Normal : (block.isTodo ? Font.Medium : Font.DemiBold)
                        elide: Text.ElideRight
                        font.strikeout: block.done
                    }
                }

                // Regular rows: just the name plus a small status mark.
                Row {
                    visible: !block.compact
                    anchors {
                        left: parent.left; leftMargin: 12
                        right: parent.right; rightMargin: 9 + block.bellReserve
                        top: parent.top; topMargin: 7
                    }
                    spacing: 6

                    Text {
                        font.hintingPreference: Font.PreferDefaultHinting
                        renderType: Text.NativeRendering
                        id: regTitle
                        anchors.verticalCenter: parent.verticalCenter
                        width: parent.width - statusGlyph.width - parent.spacing
                        text: block.label
                        color: block.titleTone
                        font.family: Theme.font
                        font.pixelSize: 12 * Theme.fontScale
                        font.weight: block.past ? Font.Normal : (block.isTodo ? Font.Medium : Font.DemiBold)
                        elide: Text.ElideRight
                        maximumLineCount: 1
                        font.strikeout: block.done
                    }
                    // Status mark: a hollow ring (not started), a pulsing
                    // ring (in progress) or a filled tick (done). A module
                    // or project with no tasks keeps its folder glyph.
                    Item {
                        id: statusGlyph
                        anchors.verticalCenter: parent.verticalCenter
                        readonly property real size: 14
                        readonly property string name: block.done ? "check" : ""
                        readonly property color color: SchedulerUtils.lighten(block.baseColor, 0.45)
                        visible: block.status !== "" || block.kind === "module"
                        width: size
                        height: size
                        StatusMark {
                            anchors.centerIn: parent
                            visible: block.status !== ""
                            size: 14
                            status: block.status
                            done: block.done
                            past: block.past
                            animate: col.onScreen
                            tone: block.tone
                        }
                        Icon {
                            anchors.centerIn: parent
                            visible: block.status === "" && block.kind === "module"
                            name: "folder"
                            size: 11
                            strokeWidth: 2.2
                            color: Theme.textMuted
                        }
                    }
                }

                // Grips on the two resize edges, shown on hover.
                Rectangle {
                    anchors { horizontalCenter: parent.horizontalCenter; top: parent.top; topMargin: 2 }
                    width: 22; height: 3; radius: 1.5
                    color: SchedulerUtils.lighten(block.baseColor, 0.6)
                    opacity: block.hovered ? (col.hoverZone === "top" || (block.dragging && col.dragMode === "top") ? 0.95 : 0.4) : 0
                    Behavior on opacity { NumberAnimation { duration: 140 } }
                }
                Rectangle {
                    anchors { horizontalCenter: parent.horizontalCenter; bottom: parent.bottom; bottomMargin: 2 }
                    width: 22; height: 3; radius: 1.5
                    color: SchedulerUtils.lighten(block.baseColor, 0.6)
                    opacity: block.hovered ? (col.hoverZone === "bottom" || (block.dragging && col.dragMode === "bottom") ? 0.95 : 0.4) : 0
                    Behavior on opacity { NumberAnimation { duration: 140 } }
                }
            }

            // ">" on projects and modules, "<" on tasks: part of the block's
            // own hit test (zone "drill"), so this item only draws.
            Item {
                id: drill
                objectName: block.kind === "task" ? "blockBack" : "blockDrill"
                visible: block.showDrill
                x: block.drillX
                y: block.drillY
                width: block.drillSize
                height: block.drillSize
                z: 5
                readonly property bool hot: col.hoverId === block.bid && col.hoverZone === "drill"
                scale: hot ? 1.14 : 1
                Behavior on scale { NumberAnimation { duration: 140; easing.type: Easing.OutBack } }

                Rectangle {
                    anchors.fill: parent
                    radius: width / 2
                    color: drill.hot ? Theme.alpha(Theme.accent, 0.34)
                        : (block.hovered ? Theme.alpha(Theme.text, 0.12) : Theme.alpha(Theme.text, 0.06))
                    border.width: 1
                    border.color: Theme.alpha(Theme.text, block.hovered ? 0.24 : 0.12)
                    Behavior on color { ColorAnimation { duration: 130 } }
                }
                Icon {
                    anchors.centerIn: parent
                    name: block.drillGlyph
                    size: block.compact ? 10 : 12
                    strokeWidth: 2.3
                    color: drill.hot ? Theme.text : Theme.alpha(Theme.text, block.hovered ? 0.78 : 0.5)
                    Behavior on color { ColorAnimation { duration: 130 } }
                }
            }

            // Notification bell. Part of the block's own hit test (zone
            // "bell"), so this item only draws. It rings once when switched on.
            Item {
                id: bell
                visible: block.showBell
                x: block.bellX
                y: block.bellY
                width: block.bellSize
                height: block.bellSize
                z: 5
                readonly property bool hot: col.hoverId === block.bid && col.hoverZone === "bell"
                scale: hot ? 1.14 : 1
                Behavior on scale { NumberAnimation { duration: 140; easing.type: Easing.OutBack } }

                Rectangle {
                    anchors.fill: parent
                    radius: width / 2
                    color: block.notifyOn
                        ? Theme.alpha(Theme.accent, bell.hot ? 0.4 : 0.26)
                        : (bell.hot ? Theme.alpha(Theme.text, 0.16) : (block.hovered ? Theme.alpha(Theme.text, 0.07) : Theme.alpha(Theme.text, 0)))
                    border.width: block.notifyOn ? 1 : 0
                    border.color: Theme.alpha(Theme.accent, 0.55)
                    Behavior on color { ColorAnimation { duration: 130 } }
                }
                Icon {
                    id: bellGlyph
                    anchors.centerIn: parent
                    name: block.notifyOn ? "bell" : "belloff"
                    size: block.compact ? 10 : 12
                    strokeWidth: 2.1
                    color: block.notifyOn ? SchedulerUtils.lighten(String(Theme.accent), 0.3)
                        : (bell.hot ? Theme.text : Theme.alpha(Theme.text, block.hovered ? 0.62 : 0.34))
                    transformOrigin: Item.Top
                    Behavior on color { ColorAnimation { duration: 130 } }
                }
                SequentialAnimation {
                    id: ringAnim
                    NumberAnimation { target: bellGlyph; property: "rotation"; to: -20; duration: 70; easing.type: Easing.OutQuad }
                    NumberAnimation { target: bellGlyph; property: "rotation"; to: 16; duration: 100; easing.type: Easing.InOutQuad }
                    NumberAnimation { target: bellGlyph; property: "rotation"; to: -9; duration: 90; easing.type: Easing.InOutQuad }
                    NumberAnimation { target: bellGlyph; property: "rotation"; to: 0; duration: 90; easing.type: Easing.OutQuad }
                }
            }

            onNotifyOnChanged: {
                if (notifyOn && showBell)
                    ringAnim.restart()
            }
        }
    }

    // Time bubble that follows the block being dragged.
    Rectangle {
        id: badge
        readonly property var g: col.dragActive
            ? col.geomOf(col.dragCur.start, Math.min(1440, col.dragCur.start + Math.max(col.dragCur.dur, 20)),
                col.dragLane, col.dragLanes)
            : ({ x: 0, y: 0, w: 0, h: 0 })
        z: 6
        visible: opacity > 0.01
        opacity: col.dragActive ? 1 : 0
        x: Math.max(col.tl.blockLeft, Math.min(col.width - width - 6, g.x + g.w - width - 6))
        y: g.y > 30 ? g.y - height - 4 : g.y + g.h + 4
        width: badgeText.implicitWidth + 18
        height: 22
        radius: 11
        color: "#F22C2C2E"
        border.width: 1
        border.color: Theme.alpha(Theme.accent, 0.55)
        Behavior on opacity { NumberAnimation { duration: 140 } }
        Behavior on y { NumberAnimation { duration: 90; easing.type: Easing.OutCubic } }

        Text {
            font.hintingPreference: Font.PreferDefaultHinting
            renderType: Text.NativeRendering
            id: badgeText
            anchors.centerIn: parent
            text: col.timeText(col.dragCur.start, col.dragCur.dur)
                + "  \u00b7  " + SchedulerUtils.durationLabel(col.dragCur.dur)
            color: Theme.text
            font.family: Theme.font
            font.pixelSize: 10 * Theme.fontScale
            font.weight: Font.DemiBold
        }
    }

    // ---- placing a stored item ----
    //
    // The ghost sits at the snapped minute under the pointer (in the item's
    // own tint) and the bubble above it says the exact range. One click on the
    // column schedules it; Esc or a right-click puts it back in storage.
    Item {
        id: placeGhost
        objectName: "placeGhost"
        readonly property var p: col.tl.placing
        readonly property bool active: col.placingActive && p !== null
        readonly property real start: active ? col.tl.placeMinute : 0
        readonly property real dur: active ? Math.max(5, Number(p.dur) || 60) : 60
        readonly property real gTop: col.tl.topPad + col.tl.yOf(start)
        readonly property real gBottom: col.tl.topPad + col.tl.yOf(Math.min(1440, start + dur))
        readonly property real gHeight: Math.max(20, gBottom - gTop - 2)
        readonly property color tint: active && p.color ? p.color : Theme.accent
        readonly property bool compact: gHeight < 42

        visible: opacity > 0.01
        opacity: active ? 1 : 0
        z: 5
        x: Math.round(col.tl.blockLeft)
        y: Math.round(gTop)
        width: Math.round(Math.max(60, col.width - col.tl.blockLeft - col.tl.blockRight))
        height: Math.round(gHeight)
        Behavior on opacity { NumberAnimation { duration: 140 } }

        Rectangle {
            anchors.fill: parent
            anchors.topMargin: 5
            radius: placeGhost.compact ? 7 : 11
            color: "#000000"
            opacity: 0.32
        }

        Rectangle {
            id: ghostBody
            anchors.fill: parent
            radius: placeGhost.compact ? 7 : 11
            border.width: 1.5
            border.color: SchedulerUtils.lighten(String(placeGhost.tint), 0.35)
            gradient: Gradient {
                orientation: Gradient.Horizontal
                GradientStop { position: 0; color: SchedulerUtils.colorAlpha(String(placeGhost.tint), 0.34) }
                GradientStop { position: 1; color: SchedulerUtils.colorAlpha(String(placeGhost.tint), 0.16) }
            }

            Rectangle {
                anchors {
                    left: parent.left; leftMargin: 1
                    top: parent.top; bottom: parent.bottom
                    topMargin: placeGhost.compact ? 4 : 6
                    bottomMargin: placeGhost.compact ? 4 : 6
                }
                width: 3
                radius: 1.5
                color: SchedulerUtils.lighten(String(placeGhost.tint), 0.12)
            }

            Row {
                visible: placeGhost.compact
                anchors {
                    left: parent.left; leftMargin: 11; right: parent.right; rightMargin: 8
                    verticalCenter: parent.verticalCenter
                }
                spacing: 6
                Text {
                    font.hintingPreference: Font.PreferDefaultHinting
                    renderType: Text.NativeRendering
                    anchors.verticalCenter: parent.verticalCenter
                    text: SchedulerUtils.timeLabel(placeGhost.start)
                    color: SchedulerUtils.lighten(String(placeGhost.tint), 0.55)
                    font.family: Theme.font
                    font.pixelSize: 10 * Theme.fontScale
                    font.weight: Font.DemiBold
                }
                Text {
                    font.hintingPreference: Font.PreferDefaultHinting
                    renderType: Text.NativeRendering
                    anchors.verticalCenter: parent.verticalCenter
                    width: parent.width - 42
                    text: placeGhost.p ? placeGhost.p.name : ""
                    color: Theme.text
                    font.family: Theme.font
                    font.pixelSize: 10 * Theme.fontScale
                    font.weight: Font.DemiBold
                    elide: Text.ElideRight
                }
            }

            Column {
                visible: !placeGhost.compact
                anchors {
                    left: parent.left; leftMargin: 12; right: parent.right; rightMargin: 9
                    top: parent.top; topMargin: 7
                }
                spacing: 3
                Text {
                    font.hintingPreference: Font.PreferDefaultHinting
                    renderType: Text.NativeRendering
                    width: parent.width
                    text: placeGhost.p ? placeGhost.p.name : ""
                    color: Theme.text
                    font.family: Theme.font
                    font.pixelSize: 12 * Theme.fontScale
                    font.weight: Font.DemiBold
                    elide: Text.ElideRight
                }
                Text {
                    font.hintingPreference: Font.PreferDefaultHinting
                    renderType: Text.NativeRendering
                    width: parent.width
                    visible: placeGhost.gHeight >= 54
                    text: SchedulerUtils.timeLabel(placeGhost.start) + "\u2013"
                        + SchedulerUtils.timeLabel(placeGhost.start + placeGhost.dur)
                        + "  \u00b7  " + SchedulerUtils.durationLabel(placeGhost.dur)
                    color: Theme.alpha(Theme.text, 0.66)
                    font.family: Theme.font
                    font.pixelSize: 10 * Theme.fontScale
                    elide: Text.ElideRight
                }
                Text {
                    font.hintingPreference: Font.PreferDefaultHinting
                    renderType: Text.NativeRendering
                    width: parent.width
                    visible: placeGhost.gHeight >= 82 && placeGhost.p && placeGhost.p.projectName !== ""
                    text: placeGhost.p ? placeGhost.p.projectName : ""
                    color: Theme.alpha(Theme.text, 0.46)
                    font.family: Theme.font
                    font.pixelSize: 10 * Theme.fontScale
                    elide: Text.ElideRight
                }
            }
        }
    }

    // Time bubble for the held item: same look as the drag bubble.
    Rectangle {
        id: placeBadge
        readonly property bool active: col.placingActive && col.tl.placing !== null
        readonly property real dur: active ? Math.max(5, Number(col.tl.placing.dur) || 60) : 60
        readonly property real gTop: col.tl.topPad + col.tl.yOf(col.tl.placeMinute)
        readonly property real gBottom: col.tl.topPad + col.tl.yOf(Math.min(1440, col.tl.placeMinute + dur))
        z: 7
        visible: opacity > 0.01
        opacity: active ? 1 : 0
        x: Math.max(col.tl.blockLeft, col.width - col.tl.blockRight - width - 6)
        y: gTop > 30 ? gTop - height - 4 : gBottom + 4
        width: placeBadgeText.implicitWidth + 18
        height: 22
        radius: 11
        color: "#F22C2C2E"
        border.width: 1
        border.color: Theme.alpha(Theme.accent, 0.55)
        Behavior on opacity { NumberAnimation { duration: 140 } }
        Behavior on y { NumberAnimation { duration: 90; easing.type: Easing.OutCubic } }

        Text {
            font.hintingPreference: Font.PreferDefaultHinting
            renderType: Text.NativeRendering
            id: placeBadgeText
            anchors.centerIn: parent
            text: SchedulerUtils.timeLabel(col.tl.placeMinute) + " \u2013 "
                + SchedulerUtils.timeLabel(col.tl.placeMinute + placeBadge.dur)
                + "  \u00b7  " + SchedulerUtils.durationLabel(placeBadge.dur)
            color: Theme.text
            font.family: Theme.font
            font.pixelSize: 10 * Theme.fontScale
            font.weight: Font.DemiBold
        }
    }

    // ---- sleep ranges ----
    //
    // Folded: one thin row with the range, how many items it hides and a dot
    // per item, a drifting moon and a few twinkling stars. Unfolded: a faint
    // night band over the hours with a small pill to fold them again. The pill
    // is one item that changes shape, so folding looks like the band rolling up
    // into it and unfolding like it opening out.

    Repeater {
        model: col.tl.zones.length
        delegate: Item {
            id: zone
            required property int index

            readonly property var span: col.tl.zones[index] || [0, 0]
            readonly property real a: span[0]
            readonly property real b: span[1]
            readonly property bool folded: !col.tl.sleepOpen
            readonly property var inside: SchedulerLayout.blocksIn(col.blocks, a, b)
            readonly property string label: SchedulerLayout.zoneLabel(col.tl.sleep, span)
            readonly property bool animating: col.onScreen && col.tl.visible

            z: 3
            y: col.tl.topPad + col.tl.yOf(a)
            width: col.width
            height: col.tl.yOf(b) - col.tl.yOf(a)

            // The night band, visible while the hours are open.
            Rectangle {
                x: col.tl.blockLeft - 6
                width: parent.width - x - 4
                height: parent.height
                radius: 10
                opacity: zone.folded ? 0 : 1
                border.width: 1
                border.color: Theme.alpha("#9D8CFF", 0.12)
                gradient: Gradient {
                    GradientStop { position: 0; color: Theme.alpha("#7C6CF0", 0.15) }
                    GradientStop { position: 1; color: Theme.alpha("#2D4A9E", 0.05) }
                }
                Behavior on opacity { NumberAnimation { duration: 260; easing.type: Easing.OutCubic } }

                Repeater {
                    model: [[0.14, 0.12], [0.36, 0.3], [0.62, 0.18], [0.82, 0.42], [0.24, 0.62], [0.7, 0.76], [0.9, 0.9], [0.48, 0.88]]
                    delegate: Rectangle {
                        required property var modelData
                        required property int index
                        x: parent.width * modelData[0]
                        y: parent.height * modelData[1]
                        width: index % 3 === 0 ? 3 : 2
                        height: width
                        radius: width / 2
                        color: "#E8E4FF"
                        opacity: 0.12
                        SequentialAnimation on opacity {
                            running: zone.animating && !zone.folded
                            loops: Animation.Infinite
                            PauseAnimation { duration: index * 230 }
                            NumberAnimation { to: 0.7; duration: 900 + index * 110; easing.type: Easing.InOutSine }
                            NumberAnimation { to: 0.12; duration: 1100 + index * 90; easing.type: Easing.InOutSine }
                        }
                    }
                }
            }

            Rectangle {
                id: pill
                x: zone.folded ? col.tl.blockLeft - 12 : parent.width - col.tl.blockRight - width - 2
                y: zone.folded ? 3 : 6
                width: zone.folded ? parent.width - (col.tl.blockLeft - 12) - col.tl.blockRight + 4 : 98
                height: zone.folded ? Math.max(0, parent.height - 6) : 24
                radius: zone.folded ? 10 : 12
                border.width: 1
                border.color: pillMouse.containsMouse ? Theme.alpha("#B4A8FF", 0.55) : Theme.alpha("#9D8CFF", 0.22)
                clip: true
                scale: pillMouse.pressed ? 0.985 : 1
                enabled: !col.tl.sleepPending

                gradient: Gradient {
                    orientation: Gradient.Horizontal
                    GradientStop { position: 0; color: Theme.alpha("#5B4BC4", pillMouse.containsMouse ? 0.42 : 0.3) }
                    GradientStop { position: 1; color: Theme.alpha("#2B3F94", pillMouse.containsMouse ? 0.3 : 0.18) }
                }

                Behavior on x { NumberAnimation { duration: 340; easing.type: Easing.OutBack; easing.overshoot: 0.7 } }
                Behavior on y { NumberAnimation { duration: 300; easing.type: Easing.OutCubic } }
                Behavior on width { NumberAnimation { duration: 340; easing.type: Easing.OutBack; easing.overshoot: 0.7 } }
                Behavior on height { NumberAnimation { duration: 300; easing.type: Easing.OutCubic } }
                Behavior on radius { NumberAnimation { duration: 300 } }
                Behavior on border.color { ColorAnimation { duration: 140 } }
                Behavior on scale { NumberAnimation { duration: 100 } }

                // Folded content.
                Item {
                    anchors.fill: parent
                    opacity: zone.folded && pill.height > 20 ? 1 : 0
                    visible: opacity > 0.01
                    Behavior on opacity { NumberAnimation { duration: 200 } }

                    // A few quiet stars behind the text.
                    Repeater {
                        model: [[0.34, 0.3], [0.5, 0.7], [0.58, 0.28], [0.7, 0.62]]
                        delegate: Rectangle {
                            required property var modelData
                            required property int index
                            x: parent.width * modelData[0]
                            y: parent.height * modelData[1]
                            width: 2
                            height: 2
                            radius: 1
                            color: "#E8E4FF"
                            opacity: 0.15
                            SequentialAnimation on opacity {
                                running: zone.animating && zone.folded
                                loops: Animation.Infinite
                                PauseAnimation { duration: index * 400 }
                                NumberAnimation { to: 0.75; duration: 800; easing.type: Easing.InOutSine }
                                NumberAnimation { to: 0.15; duration: 1000; easing.type: Easing.InOutSine }
                            }
                        }
                    }

                    Item {
                        id: moonBox
                        property real bob: 0
                        anchors { left: parent.left; leftMargin: 10; verticalCenter: parent.verticalCenter }
                        width: 18
                        height: 18
                        SequentialAnimation on bob {
                            running: zone.animating && zone.folded
                            loops: Animation.Infinite
                            NumberAnimation { to: -1.4; duration: 1800; easing.type: Easing.InOutSine }
                            NumberAnimation { to: 1.4; duration: 1800; easing.type: Easing.InOutSine }
                        }

                        // Slow halo behind the moon.
                        Rectangle {
                            id: halo
                            anchors.centerIn: parent
                            width: 18; height: 18; radius: 9
                            color: Theme.alpha("#B4A8FF", 0.35)
                            opacity: 0
                            scale: 1
                            ParallelAnimation {
                                running: zone.animating && zone.folded
                                loops: Animation.Infinite
                                NumberAnimation { target: halo; property: "scale"; from: 0.9; to: 1.7; duration: 2400; easing.type: Easing.OutCubic }
                                SequentialAnimation {
                                    NumberAnimation { target: halo; property: "opacity"; from: 0.5; to: 0.0; duration: 2400; easing.type: Easing.OutCubic }
                                }
                            }
                        }
                        Icon {
                            id: moonGlyph
                            anchors.centerIn: parent
                            anchors.verticalCenterOffset: moonBox.bob
                            name: "moon"
                            size: 13
                            strokeWidth: 2
                            color: "#C9BEFF"
                            rotation: pillMouse.containsMouse ? -14 : 0
                            Behavior on rotation { NumberAnimation { duration: 260; easing.type: Easing.OutBack } }
                        }
                    }
                    Text {
                        font.hintingPreference: Font.PreferDefaultHinting
                        renderType: Text.NativeRendering
                        anchors { left: moonBox.right; leftMargin: 6; verticalCenter: parent.verticalCenter }
                        text: zone.label
                        color: Theme.text
                        opacity: 0.88
                        font.family: Theme.font
                        font.pixelSize: 11 * Theme.fontScale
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
                            font.hintingPreference: Font.PreferDefaultHinting
                            renderType: Text.NativeRendering
                            anchors.verticalCenter: parent.verticalCenter
                            text: zone.inside.length + (zone.inside.length === 1 ? " item" : " items")
                            color: "#C9BEFF"
                            font.family: Theme.font
                            font.pixelSize: 10 * Theme.fontScale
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
                        transform: Translate {
                            y: pillMouse.containsMouse ? 1.5 : 0
                            Behavior on y { NumberAnimation { duration: 180; easing.type: Easing.OutBack } }
                        }
                    }
                }

                // Unfolded content.
                Item {
                    anchors.fill: parent
                    opacity: zone.folded ? 0 : 1
                    visible: opacity > 0.01
                    Behavior on opacity { NumberAnimation { duration: 200 } }

                    Row {
                        anchors.centerIn: parent
                        spacing: 6
                        Icon {
                            anchors.verticalCenter: parent.verticalCenter
                            name: "moon"
                            size: 11
                            strokeWidth: 2
                            color: "#C9BEFF"
                            rotation: pillMouse.containsMouse ? 18 : 0
                            Behavior on rotation { NumberAnimation { duration: 260; easing.type: Easing.OutBack } }
                        }
                        Text {
                            font.hintingPreference: Font.PreferDefaultHinting
                            renderType: Text.NativeRendering
                            anchors.verticalCenter: parent.verticalCenter
                            text: "Fold sleep"
                            color: pillMouse.containsMouse ? Theme.text : Theme.alpha(Theme.text, 0.75)
                            font.family: Theme.font
                            font.pixelSize: 10 * Theme.fontScale
                            font.weight: Font.DemiBold
                        }
                    }
                }

                MouseArea {
                    id: pillMouse
                    anchors.fill: parent
                    enabled: !col.placingActive
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: col.tl.toggleSleep(zone.index)
                    // A double-click must not also reach the grid underneath
                    // and open the quarter-hour window.
                    onDoubleClicked: mouse => mouse.accepted = true
                }
            }
        }
    }

    // ---- current time ----

    Item {
        visible: col.isToday
        z: 5
        y: col.tl.topPad + col.tl.yOf(col.nowMin)
        x: 0
        width: col.width
        height: 1

        Rectangle {
            x: col.tl.gutter - 4
            y: -1.25
            width: col.width - x - col.tl.blockRight + 4
            height: 1.5
            radius: 0.75
            color: Theme.accent
            opacity: 0.9
        }
        Rectangle {
            x: col.tl.gutter - 4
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
                font.hintingPreference: Font.PreferDefaultHinting
                renderType: Text.NativeRendering
                id: nowLabel
                anchors.centerIn: parent
                text: SchedulerUtils.timeLabel(col.nowMin)
                color: "#FFFFFF"
                font.family: Theme.font
                font.pixelSize: 9 * Theme.fontScale
                font.weight: Font.DemiBold
            }
        }
    }
}
