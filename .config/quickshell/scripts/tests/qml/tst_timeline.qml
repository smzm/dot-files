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
        compare(stack.y, 0)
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

    // ---- hero transition ----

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
    function heroLayer(card) { return find(card, function (o) { return o.z === 80 && o.src !== undefined }) }
    function projectPage(card) { return find(card, function (o) { return o.heroTarget !== undefined }) }

    function test_a_task_block_flies_to_its_row_while_the_rest_fades() {
        var card = heroCard([{ id: "b1", kind: "task", ref: "t0", start: 600, dur: 60 }])
        var tl = find(card, function (o) { return o.frontCol !== undefined && o.toggleExpansionAt !== undefined })
        var col = tl.frontCol
        mouseClick(col, tl.blockLeft + 60, ypx(tl, 630), Qt.LeftButton)
        verify(card.heroActive, "hero started")
        verify(card.transitioning)
        // nothing has moved or faded yet; the copy sits exactly over the block
        var hero = heroLayer(card)
        verify(hero.visible)
        compare(card.heroOldOpacity, 1)
        tryVerify(function () { return card.heroReady }, 1000)
        compare(card.heroTo.height, 62, "lands on the 62px task row")
        verify(card.heroTo.width > 300)
        // part way: the old page has faded, the copy is between the two places
        tryVerify(function () { return card.heroP > 0.45 }, 1000)
        verify(card.heroOldOpacity === 0, "old page is gone by 22%")
        verify(hero.x !== card.heroFrom.x || hero.y !== card.heroFrom.y)
        var page = projectPage(card)
        verify(page.heroTask === "t0", "the row is held while the copy flies")
        tryCompare(card, "heroActive", false, 3000)
        compare(card.pageKind, "project")
        compare(card.transitioning, false)
        compare(page.heroTask, "")
        compare(page.heroReveal, 1)
        compare(hero.visible, false)
    }

    function test_the_copy_lands_exactly_on_the_row() {
        var card = heroCard([{ id: "b1", kind: "task", ref: "t0", start: 600, dur: 60 }])
        var tl = find(card, function (o) { return o.frontCol !== undefined && o.toggleExpansionAt !== undefined })
        mouseClick(tl.frontCol, tl.blockLeft + 60, ypx(tl, 630), Qt.LeftButton)
        tryVerify(function () { return card.heroReady }, 1000)
        // the page rises into place while the copy flies, so the copy aims at
        // the row's final position, not where it sits at the start
        var to = card.heroTo
        verify(card.heroRise > 0 || card.heroP > 0.4, "the page starts a little low")
        tryCompare(card, "heroActive", false, 3000)
        var row = projectPage(card).heroTarget("task", "t0")
        var q = row.mapToItem(card, 0, 0)
        fuzzyCompare(q.x, to.x, 0.5)
        fuzzyCompare(q.y, to.y, 0.5)
    }

    function test_a_module_block_lands_on_the_summary_card() {
        var card = heroCard([{ id: "b2", kind: "module", ref: "m1", start: 600, dur: 60 }])
        var tl = find(card, function (o) { return o.frontCol !== undefined && o.toggleExpansionAt !== undefined })
        mouseClick(tl.frontCol, tl.blockLeft + 60, ypx(tl, 630), Qt.LeftButton)
        tryVerify(function () { return card.heroReady }, 1000)
        compare(card.heroTo.height, 96)
        tryCompare(card, "heroActive", false, 3000)
        compare(card.pageKind, "module")
        compare(projectPage(card).heroSummary, false)
    }

    function test_a_task_inside_a_module_opens_the_module_page_and_lands_on_its_row() {
        var card = heroCard([{ id: "b3", kind: "task", ref: "t1", start: 600, dur: 60 }])
        var tl = find(card, function (o) { return o.frontCol !== undefined && o.toggleExpansionAt !== undefined })
        mouseClick(tl.frontCol, tl.blockLeft + 60, ypx(tl, 630), Qt.LeftButton)
        tryVerify(function () { return card.heroReady }, 1000)
        compare(card.heroTo.height, 62)
        tryCompare(card, "heroActive", false, 3000)
        compare(card.pageKind, "module")
        compare(card.activeIndex, 2)
    }

    function test_without_a_target_the_normal_slide_is_used() {
        var card = heroCard([{ id: "b1", kind: "task", ref: "t0", start: 600, dur: 60 }])
        var tl = find(card, function (o) { return o.frontCol !== undefined && o.toggleExpansionAt !== undefined })
        // a task that is not on the page that opens: nothing to land on
        card.pushHero([{ kind: "project", projectId: "p1", moduleId: "" }], "task", "missing",
            { item: tl.frontCol, x: 10, y: 10, w: 100, h: 40, color: "#5e6ad2", title: "x", subtitle: "", done: false })
        // no element to land on: the hero gives up at once and the slide runs
        verify(!card.heroActive)
        verify(card.transitioning, "the slide is running instead")
        tryCompare(card, "transitioning", false, 3000)
        compare(card.pageKind, "project")
        compare(card.slideOffset, 0)
    }

    function test_back_still_slides_home_after_a_hero_open() {
        var card = heroCard([{ id: "b1", kind: "task", ref: "t0", start: 600, dur: 60 }])
        var tl = find(card, function (o) { return o.frontCol !== undefined && o.toggleExpansionAt !== undefined })
        mouseClick(tl.frontCol, tl.blockLeft + 60, ypx(tl, 630), Qt.LeftButton)
        tryCompare(card, "heroActive", false, 3000)
        card.back()
        tryCompare(card, "transitioning", false, 3000)
        compare(card.pageKind, "timeline")
        compare(card.activeIndex, 0)
    }

    // ---- header, calendar layering ----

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

    // ---- motion helpers ----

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

    // ---- hero overlap rules ----

    function test_the_hero_fades_overlap_so_nothing_blinks() {
        var card = heroCard([{ id: "b1", kind: "task", ref: "t0", start: 600, dur: 60 }])
        var tl = find(card, function (o) { return o.frontCol !== undefined && o.toggleExpansionAt !== undefined })
        mouseClick(tl.frontCol, tl.blockLeft + 60, ypx(tl, 630), Qt.LeftButton)
        tryVerify(function () { return card.heroReady }, 1000)
        var page = projectPage(card)
        var sawOverlap = false
        var maxJump = 0
        var last = card.heroE
        while (card.heroActive) {
            if (card.heroOldOpacity > 0 && card.heroNewOpacity > 0)
                sawOverlap = true
            maxJump = Math.max(maxJump, Math.abs(card.heroE - last))
            last = card.heroE
            wait(16)
        }
        verify(sawOverlap, "old and new page are on screen together")
        verify(maxJump < 0.25, "the copy never jumps: " + maxJump)
        compare(card.heroRise, 0)
        compare(page.heroReveal, 1)
    }

    // ---- back to the timeline from any depth ----

    function openedTaskCard(ref, id) {
        var card = heroCard([{ id: id, kind: "task", ref: ref, start: 600, dur: 60 }])
        var tl = find(card, function (o) { return o.frontCol !== undefined && o.toggleExpansionAt !== undefined })
        mouseClick(tl.frontCol, tl.blockLeft + 60, ypx(tl, 630), Qt.LeftButton)
        tryCompare(card, "heroActive", false, 3000)
        return card
    }
    function homeButton(card) { return find(card, function (o) { return o.objectName === "homeButton" }) }

    function test_timeline_button_is_hidden_on_the_timeline() {
        SchedulerData.reset(fixture, schedFor([0]))
        var card = createTemporaryObject(cardComp, tc)
        wait(250)
        var btn = homeButton(card)
        verify(btn)
        compare(btn.parent.visible, false)
        compare(card.canGoHome, false)
    }

    function test_timeline_button_returns_from_a_task_page() {
        var card = openedTaskCard("t0", "b1")
        compare(card.pageKind, "project")
        var btn = homeButton(card)
        tryCompare(btn.parent, "opacity", 1, 1000)
        mouseClick(btn)
        compare(card.pageKind, "timeline", "the header switches at once")
        compare(card.activeIndex, 0)
        verify(card.heroActive && card.heroReverse, "the row flies back into its block")
        verify(card.transitioning)
        tryCompare(card, "transitioning", false, 3000)
        compare(card.homeActive, false)
        compare(card.heroActive, false)
        compare(card.pages.length, 1)
        compare(card.pageKind, "timeline")
        compare(card.slideOffset, 0)
    }

    function test_timeline_button_skips_every_page_in_between() {
        var card = openedTaskCard("t1", "b3")
        compare(card.pageKind, "module")
        compare(card.activeIndex, 2)
        var btn = homeButton(card)
        tryCompare(btn.parent, "opacity", 1, 1000)
        mouseClick(btn)
        tryCompare(card, "transitioning", false, 3000)
        compare(card.activeIndex, 0)
        compare(card.pages.length, 1)
    }

    function test_both_pages_cross_fade_while_going_home() {
        var card = openedTaskCard("t0", "b1")
        var btn = homeButton(card)
        tryCompare(btn.parent, "opacity", 1, 1000)
        card.goHome()
        wait(120)
        var visiblePages = 0
        var rep = find(card, function (o) { return o.objectName === "pageStack" })
        for (var i = 0; i < rep.children.length; i++)
            if (rep.children[i].visible && rep.children[i].width > 0 && rep.children[i].opacity > 0.01)
                visiblePages++
        compare(visiblePages, 2, "timeline and the page being left")
        tryCompare(card, "transitioning", false, 3000)
    }

    function test_going_home_leaves_selection_mode_and_ignores_double_taps() {
        var card = openedTaskCard("t0", "b1")
        card.goHome()
        card.goHome()
        verify(card.homeActive || card.heroReverse)
        tryCompare(card, "transitioning", false, 3000)
        card.goHome()
        compare(card.homeActive, false, "nothing to do on the timeline")
    }

    // ---- pages stay alive ----

    function test_the_timeline_is_never_rebuilt_by_navigation() {
        var card = heroCard([{ id: "b1", kind: "task", ref: "t0", start: 600, dur: 60 }])
        var before = find(card, function (o) { return o.frontCol !== undefined && o.toggleExpansionAt !== undefined })
        var col = before.frontCol
        mouseClick(col, before.blockLeft + 60, ypx(before, 630), Qt.LeftButton)
        // right after the click and all through the flight
        while (card.heroActive) {
            var now = find(card, function (o) { return o.frontCol !== undefined && o.toggleExpansionAt !== undefined })
            verify(now === before, "same timeline object during the hero")
            compare(now.frontCol.width, col.width)
            wait(16)
        }
        var contentY = before.flickable.contentY
        card.goHome()
        while (card.transitioning) {
            var mid = find(card, function (o) { return o.frontCol !== undefined && o.toggleExpansionAt !== undefined })
            verify(mid === before, "same timeline object while going home")
            wait(16)
        }
        var after = find(card, function (o) { return o.frontCol !== undefined && o.toggleExpansionAt !== undefined })
        verify(after === before, "same timeline object afterwards")
        compare(after.flickable.contentY, contentY, "scroll position kept")
    }

    function test_back_also_keeps_the_timeline() {
        var card = heroCard([{ id: "b1", kind: "task", ref: "t0", start: 600, dur: 60 }])
        var before = find(card, function (o) { return o.frontCol !== undefined && o.toggleExpansionAt !== undefined })
        mouseClick(before.frontCol, before.blockLeft + 60, ypx(before, 630), Qt.LeftButton)
        tryCompare(card, "heroActive", false, 3000)
        card.back()
        tryCompare(card, "transitioning", false, 3000)
        var after = find(card, function (o) { return o.frontCol !== undefined && o.toggleExpansionAt !== undefined })
        verify(after === before)
    }

    function test_the_source_block_is_hidden_while_its_copy_flies_and_back_after() {
        var card = heroCard([{ id: "b1", kind: "task", ref: "t0", start: 600, dur: 60 }])
        var tl = find(card, function (o) { return o.frontCol !== undefined && o.toggleExpansionAt !== undefined })
        var col = tl.frontCol
        mouseClick(col, tl.blockLeft + 60, ypx(tl, 630), Qt.LeftButton)
        verify(card.heroReady, "the flight starts in the same frame as the click")
        compare(col.heroHideId, "b1")
        var block = find(col, function (o) { return o.bid === "b1" })
        verify(block)
        compare(block.visible, false, "no ghost left behind under the copy")
        tryCompare(card, "heroActive", false, 3000)
        compare(col.heroHideId, "")
        card.goHome()
        tryCompare(card, "transitioning", false, 3000)
        compare(block.visible, true, "the block is back on the timeline")
    }

    // ---- the way back flies the element into its block ----

    function timelineOf(card) {
        return find(card, function (o) { return o.frontCol !== undefined && o.toggleExpansionAt !== undefined })
    }

    function test_back_flies_the_row_back_into_its_block() {
        var card = openedTaskCard("t0", "b1")
        var tl = timelineOf(card)
        var col = tl.frontCol
        var page = projectPage(card)
        var row = page.heroTarget("task", "t0")
        var rowRect = row.mapToItem(card, 0, 0)
        card.back()
        verify(card.heroActive && card.heroReverse, "the return is a flight too")
        verify(card.transitioning)
        compare(card.activeIndex, 0, "the header shows the timeline at once")
        compare(col.heroHideId, "b1", "the block waits under the copy")
        compare(col.heroReveal, 0)
        compare(page.heroTask, "t0", "the row is replaced by the copy")
        var hero = heroLayer(card)
        verify(hero.visible)
        // the copy starts exactly over the row ...
        fuzzyCompare(card.heroFrom.x, rowRect.x, 0.5)
        fuzzyCompare(card.heroFrom.y, rowRect.y, 0.5)
        compare(card.heroFrom.height, 62)
        // ... and ends exactly over the block
        var g = col.geomOf(600, 660, 0, 1)
        fuzzyCompare(card.heroTo.width, g.w, 0.5)
        fuzzyCompare(card.heroTo.height, g.h, 0.5)
        tryCompare(card, "heroActive", false, 3000)
        compare(col.heroHideId, "")
        compare(col.heroReveal, 1)
        compare(card.pages.length, 1)
        compare(card.pageKind, "timeline")
        compare(card.transitioning, false)
        compare(card.heroMemo, null)
    }

    function test_the_words_ride_along_with_the_box() {
        var card = openedTaskCard("t0", "b1")
        card.back()
        tryVerify(function () { return card.heroP > 0.3 }, 1000)
        var hero = heroLayer(card)
        var texts = walk(hero, function (o) { return o.ratio !== undefined && o.visible }, [])
        verify(texts.length > 0, "there is text in the copy")
        for (var i = 0; i < texts.length; i++) {
            var p = texts[i].mapToItem(hero, 0, 0)
            verify(p.x >= -2 && p.x <= hero.width, "text " + i + " is inside the box horizontally: " + p.x)
            verify(p.y >= -2 && p.y <= hero.height, "text " + i + " is inside the box vertically: " + p.y)
        }
        tryCompare(card, "heroActive", false, 3000)
    }

    function test_a_task_keeps_one_line_of_words_all_the_way() {
        var card = heroCard([{ id: "b1", kind: "task", ref: "t0", start: 600, dur: 60 }])
        var tl = timelineOf(card)
        mouseClick(tl.frontCol, tl.blockLeft + 60, ypx(tl, 630), Qt.LeftButton)
        tryVerify(function () { return card.heroReady }, 1000)
        var hero = heroLayer(card)
        verify(hero.sameTitle, "the block and the row both say Write: one line travels")
        tryCompare(card, "heroActive", false, 3000)
    }

    function test_the_copy_never_draws_over_the_header() {
        var card = openedTaskCard("t0", "b1")
        var header = find(card, function (o) { return o.z === 95 && o.height === 64 })
        var layer = find(card, function (o) { return o.z === 80 && o.clip === true && o.src === undefined })
        verify(layer)
        fuzzyCompare(layer.mapToItem(card, 0, 0).y, header.height, 0.5)
        compare(layer.clip, true)
    }

    function test_back_slides_when_the_block_left_the_day() {
        var card = openedTaskCard("t0", "b1")
        SchedulerData.sched = ({})
        card.back()
        verify(!card.heroActive, "nothing to land on")
        verify(card.transitioning, "the slide runs instead")
        tryCompare(card, "transitioning", false, 3000)
        compare(card.pageKind, "timeline")
        compare(card.activeIndex, 0)
    }

    function test_escape_also_flies_back() {
        var card = openedTaskCard("t0", "b1")
        keyClick(Qt.Key_Escape)
        verify(card.heroActive && card.heroReverse)
        tryCompare(card, "transitioning", false, 3000)
        compare(card.pageKind, "timeline")
    }

    function test_a_module_block_flies_back_from_its_summary_card() {
        var card = heroCard([{ id: "b2", kind: "module", ref: "m1", start: 600, dur: 60 }])
        var tl = timelineOf(card)
        mouseClick(tl.frontCol, tl.blockLeft + 60, ypx(tl, 630), Qt.LeftButton)
        tryCompare(card, "heroActive", false, 3000)
        card.goHome()
        verify(card.heroActive && card.heroReverse)
        compare(card.heroFrom.height, 96, "starts on the summary card")
        tryCompare(card, "transitioning", false, 3000)
        compare(card.pages.length, 1)
    }

    // ---- notification bell ----

    function bellCenter(tl, startMin, endMin) {
        var col = tl.frontCol
        var g = col.geomOf(startMin, endMin, 0, 1)
        var r = col.bellRect(g)
        return { x: r.x + r.size / 2, y: r.y + r.size / 2 }
    }

    function test_the_bell_switches_notifications_for_one_block() {
        var tl = makeTimeline()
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
        var tl = makeTimeline()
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
        var tl = makeTimeline()
        var col = tl.frontCol
        var c = bellCenter(tl, 600, 660)
        mousePress(col, c.x, c.y, Qt.LeftButton)
        mouseMove(col, c.x, c.y + 40, 10, Qt.LeftButton)
        mouseRelease(col, c.x, c.y + 40, Qt.LeftButton)
        compare(col.dragActive, false)
        compare(lastCall("moveBlock"), null)
    }

    // ---- the day name's menu ----

    function test_the_day_name_opens_a_menu_with_a_confirmed_clear() {
        var tl = makeTimeline()
        tl.openDayMenu()
        compare(ctl.menus.length, 1)
        var item = ctl.menus[0].items[0]
        compare(item.id, "clear")
        compare(item.enabled, true)
        compare(item.danger, true)
        compare(item.submenu.length, 2)
        compare(item.submenu[0].id, "clear:yes")
        verify(item.submenu[0].label.indexOf("1 item") >= 0)
        // nothing happens until the second step
        compare(lastCall("clearDay"), null)
        ctl.menus[0].handler("clear:yes")
        var call = lastCall("clearDay")
        verify(call)
        compare(call.args[0], tl.dayKey)
        compare(tl.frontCol.blocks.length, 0, "the day empties at once")
    }

    function test_keeping_them_changes_nothing() {
        var tl = makeTimeline()
        tl.openDayMenu()
        ctl.menus[0].handler("clear:no")
        compare(lastCall("clearDay"), null)
        compare(tl.frontCol.blocks.length, 1)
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

    function test_one_box_and_one_line_per_role_during_the_flight() {
        var card = heroCard([{ id: "b1", kind: "task", ref: "t0", start: 600, dur: 60 }])
        var tl = find(card, function (o) { return o.frontCol !== undefined && o.toggleExpansionAt !== undefined })
        mouseClick(tl.frontCol, tl.blockLeft + 60, ypx(tl, 630), Qt.LeftButton)
        tryVerify(function () { return card.heroReady }, 1000)
        var page = projectPage(card)
        var hero = heroLayer(card)
        var steps = 0
        while (card.heroActive && card.heroP < 0.98) {
            compare(page.heroReveal, 0, "the real row stays hidden while the copy flies")
            compare(hero.opacity, 1, "the copy never fades, so it never overlaps the row")
            var shown = walk(hero, function (o) { return o.ratio !== undefined && o.visible }, [])
            verify(shown.length <= 4, "no doubled text: " + shown.length)
            wait(16)
            steps++
        }
        tryCompare(card, "heroActive", false, 3000)
        compare(page.heroReveal, 1)
        verify(steps > 3)
    }
}
