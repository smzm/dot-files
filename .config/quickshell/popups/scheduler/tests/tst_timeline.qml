import QtQuick
import QtTest
import "widgets"
import "widgets/SchedulerUtils.js" as SchedulerUtils
import "."

// The Scheduler timeline: one-hour expansion, dragging and resizing blocks,
// the block right-click menu, the slide between days, past styling and the
// calendar that slides the page down.
TestCase {
    id: tc
    name: "Timeline"
    width: 520
    height: 700
    when: windowShown
    visible: true

    readonly property var fixture: ([
        { id: "p1", name: "Alpha", color: "#5e6ad2",
          tasks: [ { id: "t0", name: "Write", status: "todo", duration: 60 } ], modules: [] }
    ])

    function schedFor(offsets) {
        var s = {}
        for (var i = 0; i < offsets.length; i++)
            s[SchedulerUtils.keyForOffset(offsets[i])] = [{ id: "b1", kind: "task", ref: "t0", start: 600, dur: 60 }]
        return s
    }

    QtObject {
        id: ctl
        property var menus: []
        property var opened: []
        property var picked: null
        property var overlay: null
        property bool inputFocused: false
        function openMenu(src, x, y, items, handler) { menus = menus.concat([{ items: items, handler: handler }]) }
        function closeMenu() {}
        function openBlock(kind, ref) { opened = opened.concat([kind + ":" + ref]) }
        function syncSelectedDay(o) {}
        function pickDay(cb) { picked = cb }
    }

    Component { id: tlComp; SchedulerTimeline { width: 424; height: 560 } }
    Component { id: cardComp; SchedulerCard { width: 424; height: 620 } }

    function walk(item, pred, out) {
        if (pred(item)) out.push(item)
        for (var i = 0; i < item.children.length; i++) walk(item.children[i], pred, out)
        return out
    }
    function find(root, pred) { var r = walk(root, pred, []); return r.length ? r[0] : null }
    function all(root, pred) { return walk(root, pred, []) }

    function makeTimeline(offsets) {
        SchedulerData.reset(fixture, schedFor(offsets || [0]))
        ctl.menus = []
        ctl.opened = []
        var tl = createTemporaryObject(tlComp, tc)
        tl.controller = ctl
        wait(150)
        return tl
    }
    function lastCall(name) {
        var c = SchedulerData.calls.filter(function (x) { return x.name === name })
        return c.length ? c[c.length - 1] : null
    }
    // Point inside the front column for a minute / x.
    function ypx(tl, minute) { return tl.topPad + tl.yOf(minute) }

    function test_double_click_expands_only_the_hour_under_the_cursor() {
        var tl = makeTimeline()
        compare(tl.heights[10], 64)
        tl.toggleExpansionAt(ypx(tl, 10 * 60 + 20))
        tryCompare(tl, "morphActive", false, 2000)
        compare(tl.heights[10], 112)
        compare(tl.heights[9], 64)
        compare(tl.heights[11], 64)
        compare(tl.layout.total, 24 * 64 + 48)
        // toggling inside the window collapses it again
        tl.toggleExpansionAt(ypx(tl, 10 * 60 + 40))
        tryCompare(tl, "morphActive", false, 2000)
        compare(tl.heights[10], 64)
        // another hour moves the window there
        tl.toggleExpansionAt(ypx(tl, 14 * 60 + 5))
        tryCompare(tl, "morphActive", false, 2000)
        compare(tl.heights[14], 112)
        compare(tl.heights[10], 64)
    }

    function test_expanding_keeps_the_hours_top_edge_still() {
        var tl = makeTimeline()
        tl.flickable.contentY = 600
        var hour = 12
        var before = ypx(tl, hour * 60) - tl.flickable.contentY
        tl.toggleExpansionAt(ypx(tl, hour * 60 + 30))
        tryCompare(tl, "morphActive", false, 2000)
        var after = ypx(tl, hour * 60) - tl.flickable.contentY
        fuzzyCompare(after, before, 0.5)
    }

    function test_an_hour_at_the_bottom_edge_is_lifted_just_enough_to_stay_visible() {
        var tl = makeTimeline()
        tl.flickable.contentY = 300
        var hour = 12
        tl.toggleExpansionAt(ypx(tl, hour * 60 + 30))
        tryCompare(tl, "morphActive", false, 2000)
        var top = ypx(tl, hour * 60) - tl.flickable.contentY
        var bottom = ypx(tl, (hour + 1) * 60) - tl.flickable.contentY
        verify(top >= 8 - 0.5, "top visible: " + top)
        verify(bottom <= tl.flickable.height - 8 + 0.5, "bottom visible: " + bottom)
    }

    function test_drag_moves_a_block_and_snaps() {
        var tl = makeTimeline()
        var col = tl.frontCol
        var x = tl.blockLeft + 60
        var y0 = ypx(tl, 630)
        mousePress(col, x, y0, Qt.LeftButton)
        mouseMove(col, x, y0 + 20, 10, Qt.LeftButton)
        mouseMove(col, x, y0 + 64 * 2, 10, Qt.LeftButton)
        verify(col.dragActive, "drag is active")
        mouseRelease(col, x, y0 + 64 * 2, Qt.LeftButton)
        var call = lastCall("moveBlock")
        verify(call !== null, "moveBlock called")
        compare(call.args[1], "b1")
        compare(call.args[3], 720)
        compare(call.args[4], 60)
        compare(ctl.opened.length, 0, "a drag is not a click")
    }

    function test_resize_from_the_bottom_and_top_edges() {
        var tl = makeTimeline()
        var col = tl.frontCol
        var x = tl.blockLeft + 60
        var bottom = ypx(tl, 660) - 4
        mousePress(col, x, bottom, Qt.LeftButton)
        mouseMove(col, x, bottom + 10, 10, Qt.LeftButton)
        mouseMove(col, x, bottom + 32, 10, Qt.LeftButton)
        mouseRelease(col, x, bottom + 32, Qt.LeftButton)
        var call = lastCall("moveBlock")
        compare(call.args[3], 600)
        compare(call.args[4], 90)

        tl = makeTimeline()
        col = tl.frontCol
        var top = ypx(tl, 600) + 2
        mousePress(col, x, top, Qt.LeftButton)
        mouseMove(col, x, top - 10, 10, Qt.LeftButton)
        mouseMove(col, x, top - 32, 10, Qt.LeftButton)
        mouseRelease(col, x, top - 32, Qt.LeftButton)
        call = lastCall("moveBlock")
        compare(call.args[3], 570)
        compare(call.args[4], 90)
    }

    function test_a_plain_click_opens_the_item() {
        var tl = makeTimeline()
        var col = tl.frontCol
        mouseClick(col, tl.blockLeft + 60, ypx(tl, 630), Qt.LeftButton)
        compare(ctl.opened.length, 1)
        compare(ctl.opened[0], "task:t0")
    }

    function test_right_click_menu_has_remove_status_and_move() {
        var tl = makeTimeline()
        var col = tl.frontCol
        mouseClick(col, tl.blockLeft + 60, ypx(tl, 630), Qt.RightButton)
        compare(ctl.menus.length, 1)
        var ids = ctl.menus[0].items.filter(function (i) { return !i.separator }).map(function (i) { return i.id })
        compare(ids, ["open", "status", "move", "remove"])
        var status = ctl.menus[0].items[1].submenu.map(function (i) { return i.id })
        compare(status, ["status:todo", "status:doing", "status:done"])
        ctl.menus[0].handler("status:done")
        compare(lastCall("setStatus").args, ["task", "t0", "done"])
        ctl.menus[0].handler("move:1")
        var mv = lastCall("moveBlock")
        compare(mv.args[0], SchedulerUtils.keyForOffset(0))
        compare(mv.args[2], SchedulerUtils.keyForOffset(1))
        ctl.menus[0].handler("remove")
        compare(lastCall("removeBlock").args[1], "b1")
    }

    function test_right_click_on_empty_space_still_offers_select() {
        var tl = makeTimeline()
        var col = tl.frontCol
        mouseClick(col, tl.blockLeft + 60, ypx(tl, 900), Qt.RightButton)
        compare(ctl.menus.length, 1)
        compare(ctl.menus[0].items[0].id, "select")
    }

    function test_failed_move_brings_the_block_back() {
        var tl = makeTimeline()
        var col = tl.frontCol
        SchedulerData.nextOk = false
        var x = tl.blockLeft + 60
        var y0 = ypx(tl, 630)
        mousePress(col, x, y0, Qt.LeftButton)
        mouseMove(col, x, y0 + 20, 10, Qt.LeftButton)
        mouseMove(col, x, y0 + 128, 10, Qt.LeftButton)
        mouseRelease(col, x, y0 + 128, Qt.LeftButton)
        compare(Object.keys(col.pending).length, 0)
        compare(col.blocks[0].start, 600)
    }

    function test_days_slide_and_swap_roles() {
        var tl = makeTimeline([0, 1, -1])
        var first = tl.frontCol
        tl.stepDay(1)
        verify(tl.sliding)
        compare(tl.slideDir, 1)
        verify(tl.backCol.visible)
        compare(tl.backCol.dayOffset, 1)
        tryCompare(tl, "sliding", false, 2000)
        verify(tl.frontCol !== first)
        compare(tl.frontCol.dayOffset, 1)
        compare(tl.frontCol.x, 0)
        verify(!first.visible)
        tl.stepDay(-2)
        compare(tl.slideDir, -1)
        tryCompare(tl, "sliding", false, 2000)
        compare(tl.frontCol.dayOffset, -1)
    }

    function test_turning_a_day_slide_around_never_jumps() {
        var tl = makeTimeline([0, 1])
        var first = tl.frontCol
        tl.stepDay(1)
        wait(140)
        verify(tl.sliding)
        var at = first.x
        verify(at < -5 && at > -tl.width + 5, "mid slide: " + at)
        tl.stepDay(-1)
        // right after the turn the columns are where they were: no snap
        verify(Math.abs(first.x - at) < tl.width * 0.12, "no jump: " + first.x + " vs " + at)
        var last = first.x
        while (tl.sliding) {
            verify(first.x >= last - 0.5, "comes straight back")
            last = first.x
            wait(16)
        }
        verify(tl.frontCol === first, "the day that was in front still is")
        compare(tl.frontCol.dayOffset, 0)
        compare(first.x, 0)
        verify(!tl.backCol.visible)
        compare(tl.shownOffset, 0)
    }

    function test_the_toolbar_words_change_while_they_are_out_of_sight() {
        var tl = makeTimeline([0, 1])
        compare(tl.shownOffset, 0)
        tl.stepDay(1)
        compare(tl.shownOffset, 0, "still the old words in the first frame")
        var sawHidden = false
        while (tl.sliding || tl.titleAlpha < 1) {
            if (tl.shownOffset === 1 && !sawHidden)
                sawHidden = tl.titleAlpha < 0.2
            wait(8)
        }
        verify(sawHidden, "the words were swapped while invisible")
        compare(tl.shownOffset, 1)
    }

    function test_a_second_step_during_a_slide_lands_cleanly() {
        var tl = makeTimeline([0, 1, 2])
        tl.stepDay(1)
        tl.stepDay(1)
        tryCompare(tl, "sliding", false, 3000)
        compare(tl.frontCol.dayOffset, 2)
        compare(tl.frontCol.x, 0)
    }

    function test_blocks_in_the_past_are_marked_and_future_ones_are_not() {
        var tl = makeTimeline([-1, 0, 1])
        tl.dayOffset = -1
        tryCompare(tl, "sliding", false, 2000)
        verify(tl.frontCol.isPast(tl.frontCol.blocks[0]), "yesterday is past")
        tl.dayOffset = 1
        tryCompare(tl, "sliding", false, 2000)
        verify(!tl.frontCol.isPast(tl.frontCol.blocks[0]), "tomorrow is not")
        tl.dayOffset = 0
        tryCompare(tl, "sliding", false, 2000)
        tl.nowMinutes = 12 * 60
        verify(tl.frontCol.isPast(tl.frontCol.blocks[0]), "10:00-11:00 is over at 12:00")
        tl.nowMinutes = 10 * 60 + 30
        verify(!tl.frontCol.isPast(tl.frontCol.blocks[0]), "in progress is not past")
    }

    function test_folding_sleep_keeps_the_view_steady() {
        SchedulerData.reset(fixture, schedFor([0]))
        SchedulerData.sleep = { on: true, start: 0, end: 7, open: true }
        var tl = createTemporaryObject(tlComp, tc)
        tl.controller = ctl
        wait(150)
        tl.flickable.contentY = 7 * 64 + 100
        var before = ypx(tl, 9 * 60) - tl.flickable.contentY
        SchedulerData.sleep = { on: true, start: 0, end: 7, open: false }
        tryCompare(tl, "morphActive", false, 2000)
        var after = ypx(tl, 9 * 60) - tl.flickable.contentY
        fuzzyCompare(after, before, 0.5)
    }

    function test_the_sleep_rows_survive_a_reload_that_changes_nothing() {
        SchedulerData.reset(fixture, schedFor([0]))
        SchedulerData.sleep = { on: true, start: 0, end: 7, open: false }
        var tl = createTemporaryObject(tlComp, tc)
        tl.controller = ctl
        wait(100)
        var zones = tl.zones
        SchedulerData.sleep = { on: true, start: 0, end: 7, open: false }
        verify(tl.zones === zones, "same array instance")
    }

    function test_calendar_slides_the_page_down_and_back() {
        SchedulerData.reset(fixture, schedFor([0]))
        var card = createTemporaryObject(cardComp, tc)
        wait(200)
        var stack = find(card, function (o) { return o.objectName === "pageStack" })
        var pop = find(card, function (o) { return o.reveal !== undefined && o.openPick !== undefined })
        verify(stack && pop)
        compare(stack.y, 0)
        card.toggleMonth()
        wait(120)
        verify(stack.y > 0 && stack.y < pop.shift, "mid slide: " + stack.y)
        tryCompare(pop, "reveal", 1, 2000)
        fuzzyCompare(stack.y, pop.shift, 0.5)
        verify(pop.shift > 300)
        card.toggleMonth()
        tryCompare(pop, "reveal", 0, 2000)
        fuzzyCompare(stack.y, 0, 0.01)
    }

    function test_choose_a_day_hands_the_key_to_the_caller() {
        SchedulerData.reset(fixture, schedFor([0]))
        var card = createTemporaryObject(cardComp, tc)
        wait(200)
        var pop = find(card, function (o) { return o.reveal !== undefined && o.openPick !== undefined })
        var got = ""
        card.pickDay(function (key) { got = key })
        tryCompare(pop, "reveal", 1, 2000)
        var cell = -1
        for (var i = 0; i < pop.currentCells.length; i++)
            if (pop.currentCells[i].valid) { cell = i; break }
        pop.pick(cell)
        verify(got !== "")
        compare(pop.opened, false)
    }

    function test_header_has_a_background_and_sits_above_the_calendar() {
        SchedulerData.reset(fixture, schedFor([0]))
        var card = createTemporaryObject(cardComp, tc)
        wait(200)
        var header = find(card, function (o) { return o.z === 95 && o.height === 64 })
        var bg = find(card, function (o) { return o.gradient !== undefined && o.parent === header && o.width === header.width })
        var pop = find(card, function (o) { return o.reveal !== undefined && o.openPick !== undefined })
        verify(header, "header is 64px tall and above everything but the menu")
        verify(bg, "header has its own gradient background")
        verify(header.z > pop.z)
        verify(pop.clip, "the calendar is clipped to the page area")
        fuzzyCompare(pop.mapToItem(card, 0, 0).y, header.height, 0.5)
        var panel = find(pop, function (o) { return o.radius === 18 && o.width === pop.width - 2 * pop.panelMargin })
        verify(panel)
        card.toggleMonth()
        wait(60)
        verify(panel.y < 0, "the panel starts above the page area, i.e. behind the header: " + panel.y)
        tryCompare(pop, "reveal", 1, 2000)
        fuzzyCompare(panel.y, 8, 0.5)
    }

    // ---- page navigation: one motion ----

    readonly property var heroFixture: ([
        { id: "p1", name: "Alpha", color: "#5e6ad2",
          tasks: [ { id: "t0", name: "Write", status: "todo", duration: 60 } ],
          modules: [ { id: "m1", name: "Mod", desc: "", tasks: [ { id: "t1", name: "Inner", status: "todo", duration: 30 } ], modules: [] } ] }
    ])

    function heroCard(blocks) {
        var s = {}
        s[SchedulerUtils.keyForOffset(0)] = blocks
        SchedulerData.reset(heroFixture, s)
        var card = createTemporaryObject(cardComp, tc)
        wait(200)
        return card
    }
    function timelineOf(card) {
        return find(card, function (o) { return o.frontCol !== undefined && o.toggleExpansionAt !== undefined })
    }
    function homeButton(card) { return find(card, function (o) { return o.objectName === "homeButton" }) }
    // The page holders of the card, in stack order.
    function slotsOf(card) {
        var all = walk(card, function (o) { return o.pageItem !== undefined && o.desc !== undefined }, [])
        all.sort(function (a, b) { return a.index - b.index })
        return all
    }
    function openedTaskCard(ref, id) {
        var card = heroCard([{ id: id, kind: "task", ref: ref, start: 600, dur: 60 }])
        var tl = timelineOf(card)
        mouseClick(tl.frontCol, tl.blockLeft + 60, ypx(tl, 630), Qt.LeftButton)
        tryCompare(card, "transitioning", false, 3000)
        return card
    }

    function test_opening_a_block_slides_the_page_in_from_the_right() {
        var card = heroCard([{ id: "b1", kind: "task", ref: "t0", start: 600, dur: 60 }])
        var tl = timelineOf(card)
        var w = card.width
        mouseClick(tl.frontCol, tl.blockLeft + 60, ypx(tl, 630), Qt.LeftButton)
        verify(card.transitioning, "starts in the click's own frame")
        compare(card.pages.length, 2)
        var last = -1
        var steps = 0
        while (card.transitioning) {
            var s = slotsOf(card)
            verify(s[0].visible && s[1].visible, "both pages stay on screen for the whole move")
            compare(s[0].opacity, 1, "the timeline is never faded")
            compare(s[1].opacity, 1, "the new page is never faded")
            compare(s[0].scale, 1)
            compare(s[1].scale, 1)
            compare(s[0].y, 0)
            compare(s[1].y, 0)
            fuzzyCompare(s[1].x - s[0].x, w, 0.6, "the two pages never move against each other")
            verify(s[0].x <= 0.01, "the timeline moves left")
            verify(s[1].x >= -0.01, "the page comes from the right")
            verify(card.navPos >= last - 1e-9, "one direction only")
            last = card.navPos
            steps++
            wait(16)
        }
        verify(steps > 5, "it is a real animation: " + steps)
        compare(card.navPos, 1)
        compare(slotsOf(card)[1].x, 0)
        compare(card.pageKind, "project")
    }

    function test_going_back_slides_the_page_out_to_the_right() {
        var card = openedTaskCard("t0", "b1")
        var w = card.width
        card.back()
        verify(card.transitioning)
        compare(card.activeIndex, 0, "the header switches at once")
        var last = 2
        var steps = 0
        while (card.transitioning) {
            var s = slotsOf(card)
            verify(s[0].visible && s[1].visible, "both pages stay on screen for the whole move")
            compare(s[0].opacity, 1)
            compare(s[1].opacity, 1)
            fuzzyCompare(s[1].x - s[0].x, w, 0.6, "the two pages never move against each other")
            verify(s[0].x <= 0.01, "the timeline returns from the left")
            verify(s[1].x >= -0.01, "the page leaves to the right")
            verify(card.navPos <= last + 1e-9, "one direction only")
            last = card.navPos
            steps++
            wait(16)
        }
        verify(steps > 5)
        compare(card.navPos, 0)
        compare(card.pages.length, 1)
        compare(card.pageKind, "timeline")
    }

    function test_the_header_words_have_settled_when_the_page_has() {
        var card = openedTaskCard("t0", "b1")
        wait(80)
        compare(card.titleCurAlpha, 1)
        compare(card.titlePrevAlpha, 0)
        compare(card.subCurAlpha, 1)
        compare(card.subPrevAlpha, 0)
    }

    function test_the_header_buttons_never_change_size_or_place_while_a_page_moves() {
        var card = heroCard([{ id: "b1", kind: "task", ref: "t0", start: 600, dur: 60 }])
        var header = find(card, function (o) { return o.z === 95 && o.height === 64 })
        var tl = timelineOf(card)
        var title = find(card, function (o) { return o.objectName === "dayTitleArea" })
        var h0 = header.height
        mouseClick(tl.frontCol, tl.blockLeft + 60, ypx(tl, 630), Qt.LeftButton)
        while (card.transitioning) {
            compare(header.height, h0)
            compare(card.y, 0)
            wait(16)
        }
    }

    function test_timeline_button_is_hidden_on_the_timeline() {
        SchedulerData.reset(fixture, schedFor([0]))
        var card = createTemporaryObject(cardComp, tc)
        wait(250)
        var btn = homeButton(card)
        verify(btn)
        compare(btn.parent.visible, false)
        compare(card.canGoHome, false)
    }

    function test_timeline_button_slides_back_from_a_task_page() {
        var card = openedTaskCard("t0", "b1")
        compare(card.pageKind, "project")
        var btn = homeButton(card)
        tryCompare(btn.parent, "opacity", 1, 1000)
        mouseClick(btn)
        compare(card.pageKind, "timeline", "the header switches at once")
        compare(card.activeIndex, 0)
        verify(card.transitioning)
        var s = slotsOf(card)
        verify(s[1].x >= 0, "the page being left goes out to the right")
        tryCompare(card, "transitioning", false, 3000)
        compare(card.pages.length, 1)
        compare(card.pageKind, "timeline")
        compare(card.navPos, 0)
    }

    function test_timeline_button_skips_every_page_in_between() {
        var card = openedTaskCard("t1", "b3")
        compare(card.pageKind, "module")
        compare(card.activeIndex, 2)
        var btn = homeButton(card)
        tryCompare(btn.parent, "opacity", 1, 1000)
        mouseClick(btn)
        var w = card.width
        while (card.transitioning) {
            var s = slotsOf(card)
            for (var i = 1; i < s.length; i++)
                fuzzyCompare(s[i].x - s[i - 1].x, w, 0.6, "the stack moves as one strip")
            wait(16)
        }
        compare(card.activeIndex, 0)
        compare(card.pages.length, 1)
    }

    function test_going_home_ignores_double_taps() {
        var card = openedTaskCard("t0", "b1")
        card.goHome()
        card.goHome()
        verify(card.transitioning)
        tryCompare(card, "transitioning", false, 3000)
        card.goHome()
        compare(card.transitioning, false, "nothing to do on the timeline")
    }

    function test_escape_slides_back() {
        var card = openedTaskCard("t0", "b1")
        keyClick(Qt.Key_Escape)
        verify(card.transitioning)
        tryCompare(card, "transitioning", false, 3000)
        compare(card.pageKind, "timeline")
    }

    function test_a_second_open_during_a_move_is_ignored() {
        var card = heroCard([{ id: "b1", kind: "task", ref: "t0", start: 600, dur: 60 }])
        card.openProjects()
        verify(card.transitioning)
        card.openSettings()
        card.back()
        tryCompare(card, "transitioning", false, 3000)
        compare(card.pages.length, 2)
        compare(card.pageKind, "projects")
    }

    function test_a_created_project_slides_in_and_the_form_is_skipped_on_the_way_back() {
        var card = heroCard([])
        card.openProjects()
        tryCompare(card, "transitioning", false, 3000)
        card.openNewProject()
        tryCompare(card, "transitioning", false, 3000)
        compare(card.pageKind, "newProject")
        card.projectCreated("p1")
        verify(card.transitioning)
        var w = card.width
        while (card.transitioning) {
            var s = slotsOf(card)
            fuzzyCompare(s[s.length - 1].x - s[s.length - 2].x, w, 0.6)
            wait(16)
        }
        compare(card.pageKind, "project")
        compare(card.pages[2].hidden, true, "the form no longer takes a place")
        compare(card.navPos, 2, "the page keeps the place it was sliding to")
        compare(slotsOf(card)[3].x, 0)
        card.back()
        tryCompare(card, "transitioning", false, 3000)
        compare(card.pageKind, "projects", "the form is skipped")
    }

    // ---- pages stay alive ----

    function test_the_timeline_is_never_rebuilt_by_navigation() {
        var card = heroCard([{ id: "b1", kind: "task", ref: "t0", start: 600, dur: 60 }])
        var before = timelineOf(card)
        var col = before.frontCol
        mouseClick(col, before.blockLeft + 60, ypx(before, 630), Qt.LeftButton)
        while (card.transitioning) {
            var now = timelineOf(card)
            verify(now === before, "same timeline object while opening")
            compare(now.frontCol.width, col.width)
            wait(16)
        }
        var contentY = before.flickable.contentY
        card.goHome()
        while (card.transitioning) {
            verify(timelineOf(card) === before, "same timeline object while going home")
            wait(16)
        }
        verify(timelineOf(card) === before, "same timeline object afterwards")
        compare(before.flickable.contentY, contentY, "scroll position kept")
    }

    function test_the_page_that_is_left_keeps_its_content_until_it_has_gone() {
        var card = openedTaskCard("t0", "b1")
        var page = slotsOf(card)[1].pageItem
        card.back()
        while (card.transitioning) {
            verify(slotsOf(card)[1].pageItem === page, "the page is not rebuilt or emptied")
            verify(card.focusTaskId === "t0" || card.focusTaskId === "", "path tree keeps its ending until the end")
            wait(16)
        }
        compare(card.focusTaskId, "")
    }

    function test_emphasized_ease_is_monotonic_and_front_loaded() {
        var prev = 0
        for (var i = 1; i <= 20; i++) {
            var v = SchedulerUtils.cubicBezier(0.2, 0, 0, 1, i / 20)
            verify(v >= prev - 1e-9, "monotonic at " + i)
            prev = v
        }
        compare(SchedulerUtils.cubicBezier(0.2, 0, 0, 1, 0), 0)
        compare(SchedulerUtils.cubicBezier(0.2, 0, 0, 1, 1), 1)
        verify(SchedulerUtils.cubicBezier(0.2, 0, 0, 1, 0.25) > 0.5)
        compare(SchedulerUtils.smoothRamp(0.5, 0, 1), 0.5)
        compare(SchedulerUtils.smoothRamp(-1, 0, 1), 0)
        compare(SchedulerUtils.smoothRamp(2, 0, 1), 1)
    }

    // ---- notification bell ----

    // A day ahead with the same block: today's 10:00 block loses its bell once
    // that hour has passed, which would make these tests depend on the clock.
    function makeBellTimeline() {
        var tl = makeTimeline([0, 1])
        tl.dayOffset = 1
        tryCompare(tl, "sliding", false, 2000)
        return tl
    }

    function bellCenter(tl, startMin, endMin) {
        var col = tl.frontCol
        var g = col.geomOf(startMin, endMin, 0, 1)
        var r = col.bellRect(g, col.blocks[0])
        return { x: r.x + r.size / 2, y: r.y + r.size / 2 }
    }

    function test_the_bell_switches_notifications_for_one_block() {
        var tl = makeBellTimeline()
        var col = tl.frontCol
        compare(col.blocks[0].canNotify, true)
        compare(col.notifyOf(col.blocks[0]), false)
        var c = bellCenter(tl, 600, 660)
        mouseClick(col, c.x, c.y, Qt.LeftButton)
        var call = lastCall("setBlockNotify")
        verify(call, "the helper was asked")
        compare(call.args[0], tl.dayKey)
        compare(call.args[1], "b1")
        compare(call.args[2], true)
        compare(col.notifyOf(col.blocks[0]), true, "shown at once")
        compare(tl.controller.opened.length, 0, "the click did not open the item")
        mouseClick(col, c.x, c.y, Qt.LeftButton)
        compare(lastCall("setBlockNotify").args[2], false)
        compare(col.notifyOf(col.blocks[0]), false)
    }

    function test_a_refused_switch_is_taken_back() {
        var tl = makeBellTimeline()
        var col = tl.frontCol
        SchedulerData.nextOk = false
        var c = bellCenter(tl, 600, 660)
        mouseClick(col, c.x, c.y, Qt.LeftButton)
        compare(col.notifyOf(col.blocks[0]), false)
    }

    function test_the_bell_follows_the_saved_state() {
        var s = {}
        s[SchedulerUtils.keyForOffset(0)] = [{ id: "b1", kind: "task", ref: "t0", start: 600, dur: 60,
                                              notify: { start: true, end: false } }]
        SchedulerData.reset(fixture, s)
        var tl = createTemporaryObject(tlComp, tc)
        tl.controller = ctl
        wait(150)
        compare(tl.frontCol.notifyOf(tl.frontCol.blocks[0]), true, "start only still counts as on")
    }

    function test_a_project_block_has_no_bell() {
        var s = {}
        s[SchedulerUtils.keyForOffset(0)] = [{ id: "pb", kind: "project", ref: "p1", start: 600, dur: 60 }]
        SchedulerData.reset(fixture, s)
        var tl = createTemporaryObject(tlComp, tc)
        tl.controller = ctl
        wait(150)
        var col = tl.frontCol
        compare(col.blocks[0].canNotify, false)
        var g = col.geomOf(600, 660, 0, 1)
        var r = col.bellRect(g)
        var hit = col.hitTest(r.x + r.size / 2, r.y + r.size / 2)
        compare(hit.zone !== "bell", true)
    }

    function test_dragging_from_the_bell_does_not_move_the_block() {
        var tl = makeBellTimeline()
        var col = tl.frontCol
        var c = bellCenter(tl, 600, 660)
        mousePress(col, c.x, c.y, Qt.LeftButton)
        mouseMove(col, c.x, c.y + 40, 10, Qt.LeftButton)
        mouseRelease(col, c.x, c.y + 40, Qt.LeftButton)
        compare(col.dragActive, false)
        compare(lastCall("moveBlock"), null)
    }

    // ---- the day name's menu ----

    function test_the_day_name_opens_a_menu_with_one_flat_remove_all() {
        var tl = makeTimeline()
        tl.openDayMenu()
        compare(ctl.menus.length, 1)
        compare(ctl.menus[0].items.length, 1)
        var item = ctl.menus[0].items[0]
        compare(item.id, "clear")
        compare(item.label, "Remove all items")
        compare(item.enabled, true)
        compare(item.danger, true)
        compare(item.submenu, undefined, "no expandable menu")
        compare(lastCall("clearDay"), null)
        ctl.menus[0].handler("clear")
        // the blocks fade first, then the day is emptied
        compare(tl.frontCol.blocks.length, 1)
        tryVerify(function () { return lastCall("clearDay") !== null }, 2000)
        compare(lastCall("clearDay").args[0], tl.dayKey)
        compare(tl.frontCol.blocks.length, 0)
    }

    function test_remove_all_fades_the_blocks_out() {
        var tl = makeTimeline()
        tl.openDayMenu()
        ctl.menus[0].handler("clear")
        var seenMid = false
        for (var i = 0; i < 40 && lastCall("clearDay") === null; i++) {
            wait(16)
            var b = find(tl, function (o) { return o.fadeK !== undefined && o.fadeK > 0.02 && o.fadeK < 0.98 })
            if (b) seenMid = true
        }
        verify(seenMid, "opacity passes through intermediate values")
    }

    function test_an_empty_day_offers_nothing_to_remove() {
        SchedulerData.reset(fixture, {})
        var tl = createTemporaryObject(tlComp, tc)
        tl.controller = ctl
        ctl.menus = []
        wait(150)
        tl.openDayMenu()
        compare(ctl.menus[0].items[0].enabled, false)
    }

    function test_a_refused_clear_brings_the_blocks_back() {
        var tl = makeTimeline()
        SchedulerData.nextOk = false
        tl.openDayMenu()
        ctl.menus[0].handler("clear:yes")
        compare(tl.frontCol.blocks.length, 1)
    }

    function test_clicking_the_day_name_opens_the_menu() {
        var tl = makeTimeline()
        var area = find(tl, function (o) { return o.objectName === "dayTitleArea" })
        verify(area)
        mouseClick(area, 10, 10, Qt.LeftButton)
        compare(ctl.menus.length, 1)
    }

    // ---- the day slide is sideways only ----

    function test_the_slide_between_days_never_scrolls_up_or_down() {
        var tl = makeTimeline([0, 1])
        tl.flickable.contentY = 200
        var y0 = tl.flickable.contentY
        tl.stepDay(1)
        verify(tl.sliding)
        var xs = []
        while (tl.sliding) {
            compare(tl.flickable.contentY, y0)
            compare(tl.frontCol.y, 0)
            compare(tl.backCol.y, 0)
            compare(tl.frontCol.opacity, 1)
            compare(tl.backCol.opacity, 1)
            xs.push(tl.backCol.x)
            wait(16)
        }
        compare(tl.flickable.contentY, y0)
        verify(xs.length > 3, "it really animated")
        for (var i = 1; i < xs.length; i++)
            verify(xs[i] <= xs[i - 1] + 0.01, "moves one way only")
    }

    function test_a_day_with_everything_out_of_view_is_scrolled_to_after_the_slide() {
        var tl = makeTimeline([1])
        tl.flickable.contentY = 0
        // 10:00 is below the view when the top of the day is shown and the view is short
        tl.flickable.contentY = 0
        tl.stepDay(1)
        var y0 = tl.flickable.contentY
        while (tl.sliding) {
            compare(tl.flickable.contentY, y0, "no vertical movement during the slide")
            wait(16)
        }
        wait(600)
        var top = tl.flickable.contentY - tl.topPad
        var y = tl.yOf(600)
        verify(y >= top - 1 && y <= top + tl.flickable.height, "the block is in view afterwards")
    }

    // ---- name-only blocks and the ">" refinement button ----

    function test_a_project_block_shows_only_its_name_and_a_drill_button() {
        var rich = ([
            { id: "p1", name: "Alpha", color: "#5e6ad2",
              tasks: [ { id: "t0", name: "Write", status: "todo", duration: 60 } ],
              modules: [
                  { id: "m1", name: "Mod", tasks: [ { id: "t1", name: "Inner", status: "todo", duration: 45 } ],
                    modules: [ { id: "m2", name: "Sub", tasks: [], modules: [] } ] }
              ] }
        ])
        var s = {}
        s[SchedulerUtils.keyForOffset(0)] = [{ id: "b1", kind: "project", ref: "p1", start: 600, dur: 120 }]
        SchedulerData.reset(rich, s)
        ctl.menus = []
        ctl.opened = []
        var tl = createTemporaryObject(tlComp, tc)
        tl.controller = ctl
        wait(150)
        var col = tl.frontCol
        var block = find(col, function (o) { return o.bid === "b1" && o.label !== undefined })
        verify(block, "project block found")
        compare(block.label, "Alpha")
        // Only the name is drawn on the block: no time or duration line.
        var texts = all(block, function (o) { return o.text !== undefined && o.text !== "" && o.visible })
        compare(texts.map(function (o) { return o.text }), ["Alpha"])

        var drill = find(block, function (o) { return o.objectName === "blockDrill" })
        verify(drill && drill.visible)
        var g = col.geomOf(600, 720, 0, 1)
        var r = col.drillRect(g)
        var hit = col.hitTest(r.x + r.size / 2, r.y + r.size / 2)
        verify(hit && hit.zone === "drill", "the '>' button has its own hit zone")

        var p = drill.mapToItem(col, drill.width / 2, drill.height / 2)
        mouseClick(col, p.x, p.y, Qt.LeftButton)
        var picker = find(tl, function (o) { return o.openAt !== undefined && o.openForBlock !== undefined })
        verify(picker && picker.opened)
        compare(picker.mode, "refine")
        compare(picker.path.map(function (x) { return x.id }), ["p1"])
        compare(picker.entries.map(function (e) { return e.ref }), ["m1", "t0"])
        // Picking the module refines the same block without changing its time.
        picker.choose(picker.entries.filter(function (e) { return e.ref === "m1" })[0])
        compare(lastCall("retargetBlock").args, [SchedulerUtils.keyForOffset(0), "b1", "module", "m1"])
        verify(!picker.opened)
    }

    function test_a_past_module_block_keeps_its_bell_alongside_the_drill_button() {
        var rich = ([
            { id: "p1", name: "Alpha", color: "#5e6ad2", tasks: [],
              modules: [ { id: "m1", name: "Mod",
                  tasks: [ { id: "t1", name: "Inner", status: "todo", duration: 45 } ],
                  modules: [] } ] }
        ])
        var pastKey = SchedulerUtils.keyForOffset(-1)
        var s = {}
        s[pastKey] = [{ id: "b1", kind: "module", ref: "m1", start: 600, dur: 60 }]
        SchedulerData.reset(rich, s)
        ctl.menus = []
        ctl.opened = []
        var tl = createTemporaryObject(tlComp, tc)
        tl.controller = ctl
        tl.dayOffset = -1
        tryCompare(tl, "sliding", false, 2000)
        var col = tl.frontCol
        verify(col.isPastDay)
        var block = find(col, function (o) { return o.bid === "b1" && o.label !== undefined })
        verify(block && block.showDrill && block.showBell, "both buttons stay on the block")
        var g = col.geomOf(600, 660, 0, 1)
        var dr = col.drillRect(g)
        var br = col.bellRect(g, col.blocks[0])
        compare(col.hitTest(dr.x + dr.size / 2, dr.y + dr.size / 2).zone, "drill")
        compare(col.hitTest(br.x + br.size / 2, br.y + br.size / 2).zone, "bell")
        // Bring the 10:00 block into the flickable's viewport before clicking.
        var cy = Math.max(0, tl.topPad + tl.yOf(600) - 200)
        var bx = br.x + br.size / 2
        var by = br.y + br.size / 2
        tl.flickable.contentY = cy
        wait(50)
        mouseClick(col, bx, by, Qt.LeftButton)
        compare(lastCall("setBlockNotify").args[2], true)
        compare(find(tl, function (o) { return o.openAt !== undefined && o.openForBlock !== undefined && o.opened }), null)
    }

    function test_a_task_block_shows_a_back_chevron_to_change_its_item() {
        var rich = ([
            { id: "p1", name: "Alpha", color: "#5e6ad2",
              tasks: [ { id: "t0", name: "Write", status: "todo", duration: 60 } ],
              modules: [ { id: "m1", name: "Mod",
                  tasks: [ { id: "t1", name: "Inner", status: "todo", duration: 45 },
                           { id: "t2", name: "Other", status: "todo", duration: 45 } ],
                  modules: [] } ] }
        ])
        var s = {}
        s[SchedulerUtils.keyForOffset(0)] = [{ id: "b1", kind: "task", ref: "t1", start: 600, dur: 45 }]
        SchedulerData.reset(rich, s)
        ctl.menus = []
        ctl.opened = []
        var tl = createTemporaryObject(tlComp, tc)
        tl.controller = ctl
        wait(150)
        var col = tl.frontCol
        var block = find(col, function (o) { return o.bid === "b1" && o.label !== undefined })
        verify(block)
        // At the last layer the ">" disappears and "<" steps back up.
        compare(find(block, function (o) { return o.objectName === "blockDrill" }), null)
        var back = find(block, function (o) { return o.objectName === "blockBack" })
        verify(back && back.visible)
        var g = col.geomOf(600, 645, 0, 1)
        var r = col.drillRect(g)
        compare(col.hitTest(r.x + r.size / 2, r.y + r.size / 2).zone, "drill")
        var cy = Math.max(0, tl.topPad + tl.yOf(600) - 200)
        var p = back.mapToItem(col, back.width / 2, back.height / 2)
        tl.flickable.contentY = cy
        wait(50)
        mouseClick(col, p.x, p.y, Qt.LeftButton)
        var picker = find(tl, function (o) { return o.openAt !== undefined && o.openForBlock !== undefined })
        verify(picker && picker.opened)
        compare(picker.mode, "refine")
        verify(picker.refiningBack)
        compare(picker.path.map(function (x) { return x.id }), ["p1", "m1"])
        compare(picker.entries.map(function (e) { return e.ref }).sort(), ["t1", "t2"])
        // Choosing another task keeps the day and time of the block.
        picker.choose(picker.entries.filter(function (e) { return e.ref === "t2" })[0])
        compare(lastCall("retargetBlock").args, [SchedulerUtils.keyForOffset(0), "b1", "task", "t2"])
        verify(!picker.opened)
    }

}
