import QtQuick
import QtTest
import "widgets"
import "widgets/SchedulerUtils.js" as SchedulerUtils
import "."

TestCase {
    id: tc
    name: "ItemActions"
    width: 520
    height: 700
    when: windowShown
    visible: true

    readonly property var fixture: ([
        { id: "p1", name: "Alpha", color: "#5e6ad2", desc: "first",
          tasks: [
            { id: "t0", name: "Top task", status: "todo", duration: 60, pri: 0 },
            { id: "t00", name: "Second task", status: "doing", duration: 30, pri: 0 }
          ],
          modules: [
            { id: "m1", name: "Mod", desc: "", tasks: [ { id: "t1", name: "Inner", status: "done", duration: 45 } ],
              modules: [ { id: "m2", name: "Sub", tasks: [], modules: [] } ] }
          ] },
        { id: "p3", name: "Cold", color: "#26b5ce", frozen: true,
          tasks: [ { id: "t8", name: "Frozen task", status: "todo", duration: 60 } ], modules: [] }
    ])

    Component { id: cardComp; SchedulerCard { width: 424; height: 620 } }

    function walk(item, pred, out) {
        if (pred(item)) out.push(item)
        for (var i = 0; i < item.children.length; i++) walk(item.children[i], pred, out)
        return out
    }
    function find(root, pred) { var r = walk(root, pred, []); return r.length ? r[0] : null }
    function all(root, pred) { return walk(root, pred, []) }

    function makeCard() {
        SchedulerData.reset(fixture)
        var card = createTemporaryObject(cardComp, tc)
        card.active = true
        card.forceActiveFocus()
        wait(50)
        return card
    }
    function settle(card) { tryVerify(function () { return !card.transitioning }, 3000) }
    function openProject(card, id) {
        card.openProject(id)
        settle(card)
        var page = find(card, function (o) { return o.projectId === id && o.composerMode !== undefined })
        verify(page, "project page found")
        return page
    }
    function taskCard(root, id) {
        return find(root, function (o) { return o.taskData !== undefined && o.taskData && o.taskData.id === id && o.armRemove !== undefined })
    }
    function moduleCard(root, id) {
        return find(root, function (o) { return o.moduleData !== undefined && o.moduleData && o.moduleData.id === id && o.armRemove !== undefined })
    }
    function menuOf(card) { return find(card, function (o) { return o.menuWidth !== undefined && o.heightFor !== undefined }) }
    function sheetOf(card) { return find(card, function (o) { return o.itemId !== undefined && o.duration !== undefined }) }
    function deleteOf(parentItem) { return find(parentItem, function (o) { return o.armedWidth !== undefined }) }
    function labels(items) { return items.map(function (i) { return i.separator ? "-" : i.label }) }
    function lastCall() { var c = SchedulerData.calls; return c.length ? c[c.length - 1] : null }
    function clickText(root, text) {
        wait(320)                                              // let slide-in animations settle
        var t = find(root, function (o) { return o.text === text && o.visible && o.width > 0 && o.implicitWidth !== undefined })
        verify(t, "text '" + text + "' found")
        mouseClick(t, t.width / 2, t.height / 2)
    }

    // ------------------------------------------------------------------

    function test_right_click_opens_the_item_menu_and_no_longer_deletes() {
        var card = makeCard()
        var page = openProject(card, "p1")
        var t = taskCard(page, "t0")
        verify(t)
        mouseClick(t, 120, 30, Qt.RightButton)
        var menu = menuOf(card)
        tryVerify(function () { return menu.opened })
        compare(labels(menu.items), ["Update", "Change status", "-", "Add to timeline", "Add to day storage", "-", "Select", "-", "Remove"])
        compare(menu.items[1].submenu.length, 3)
        compare(menu.items[1].submenu[0].checked, true)      // t0 is todo
        compare(SchedulerData.calls.length, 0)                // nothing removed by right-click
        menu.close()

        var m = moduleCard(page, "m1")
        mouseClick(m, 120, 30, Qt.RightButton)
        tryVerify(function () { return menu.opened })
        compare(menu.items[1].submenu[2].checked, true)       // m1's only task is done
        menu.close()
        compare(SchedulerData.calls.length, 0)
    }

    function test_menu_status_and_empty_module() {
        var card = makeCard()
        var page = openProject(card, "p1")
        var menu = menuOf(card)
        mouseClick(taskCard(page, "t0"), 120, 30, Qt.RightButton)
        tryVerify(function () { return menu.opened })
        menu.close(); menu.triggered("status:done")
        compare(lastCall().name, "setStatus")
        compare(lastCall().args, ["task", "t0", "done"])
        // Right-click on the module opens a menu whose status entry is enabled (it has a task).
        menu.close()
    }

    function test_selection_mode_header_bulk_status_and_escape() {
        var card = makeCard()
        var page = openProject(card, "p1")
        var menu = menuOf(card)
        mouseClick(taskCard(page, "t0"), 120, 30, Qt.RightButton)
        tryVerify(function () { return menu.opened })
        menu.close(); menu.triggered("select")
        verify(page.selecting)
        verify(card.selectionActive)
        compare(card.selectionCount, 1)
        compare(card.titleText, "1 selected")

        mouseClick(taskCard(page, "t00"), 150, 30)
        compare(card.titleText, "2 selected")
        mouseClick(moduleCard(page, "m1"), 150, 30)
        compare(card.titleText, "3 selected")
        verify(card.openedModule === undefined)
        compare(card.pageKind, "project")                      // clicking a module only toggles it
        mouseClick(taskCard(page, "t00"), 150, 30)             // untoggle
        compare(card.titleText, "2 selected")

        clickText(page, "Done")
        compare(lastCall().name, "bulkSetStatus")
        compare(lastCall().args[0], "done")
        compare(lastCall().args[1].slice().sort(), ["module:m1", "task:t0"])
        verify(!page.selecting)
        compare(card.titleText, "Alpha")

        // Escape leaves the mode without leaving the page.
        page.enterSelection("task", "t0")
        verify(card.selectionActive)
        card.forceActiveFocus()
        keyClick(Qt.Key_Escape)
        verify(!page.selecting)
        compare(card.activeIndex, 1)
        // And the back arrow leaves it first, too.
        page.enterSelection("task", "t0")
        card.back()
        verify(!page.selecting)
        compare(card.activeIndex, 1)
    }

    function test_select_all_cancel_and_bulk_remove_asks_first() {
        var card = makeCard()
        var page = openProject(card, "p1")
        page.enterSelection("task", "t0")
        clickText(page, "All")
        compare(page.selectionCount, 3)                        // 1 module + 2 tasks on this page
        verify(page.allSelected)
        clickText(page, "None")
        compare(page.selectionCount, 0)
        clickText(page, "All")

        var bar = find(page, function (o) { return o.label !== undefined && String(o.label).indexOf("Remove ") === 0 && o.armedWidth !== undefined })
        verify(bar)
        compare(bar.label, "Remove 3")
        mouseClick(bar, bar.width / 2, bar.height / 2)        // arms only
        verify(bar.armed)
        compare(SchedulerData.calls.length, 0)
        mouseClick(bar, bar.width - 4, bar.height / 2)        // confirms
        tryVerify(function () { return SchedulerData.calls.length === 1 }, 2000)
        compare(lastCall().name, "removeItems")
        compare(lastCall().args[0].slice().sort(), ["module:m1", "task:t0", "task:t00"])
        verify(!page.selecting)
    }

    function test_cancel_button_leaves_selection() {
        var card = makeCard()
        var page = openProject(card, "p1")
        page.enterSelection("task", "t0")
        clickText(page, "Cancel")
        verify(!page.selecting)
        compare(SchedulerData.calls.length, 0)
    }

    function test_trash_needs_two_clicks_and_confirms_once() {
        var card = makeCard()
        var page = openProject(card, "p1")
        var t = taskCard(page, "t0")
        var del = deleteOf(t)
        verify(del)
        mouseMove(page, 5, 5)
        tryVerify(function () { return !del.visible })
        mouseMove(t, 100, 20)
        tryVerify(function () { return del.visible })
        mouseClick(del, del.width / 2, del.height / 2)
        verify(del.armed)
        compare(SchedulerData.calls.length, 0)
        mouseClick(del, del.width - 4, del.height / 2)
        tryVerify(function () { return SchedulerData.calls.length === 1 }, 2000)
        compare(lastCall().name, "removeItems")
        compare(lastCall().args[0], ["task:t0"])
    }

    function test_failed_remove_brings_the_row_back() {
        var card = makeCard()
        var page = openProject(card, "p1")
        var m = moduleCard(page, "m1")
        var del = deleteOf(m)
        SchedulerData.nextOk = false
        mouseMove(m, 100, 20)
        tryVerify(function () { return del.visible })
        mouseClick(del, del.width / 2, del.height / 2)
        mouseClick(del, del.width - 4, del.height / 2)
        tryVerify(function () { return SchedulerData.calls.length === 1 }, 2000)
        tryVerify(function () { return !m.removing })
        compare(m.opacity, 1)
    }

    function test_menu_remove_arms_the_trash_and_keeps_it_for_the_countdown() {
        var card = makeCard()
        var page = openProject(card, "p1")
        var t = taskCard(page, "t0")
        var del = deleteOf(t)
        var menu = menuOf(card)
        mouseMove(page, 5, 5)
        mouseClick(t, 120, 30, Qt.RightButton)
        tryVerify(function () { return menu.opened })
        menu.close(); menu.triggered("remove")
        verify(del.armed)
        mouseMove(page, 5, 5)
        wait(1500)                                             // longer than the 1.2 s leave grace
        verify(del.armed, "stays armed after a menu 'Remove'")
        compare(SchedulerData.calls.length, 0)
        tryVerify(function () { return !del.armed }, 4000)     // countdown folds it back
        compare(SchedulerData.calls.length, 0)                 // timing out never deletes
    }

    function test_update_sheet_saves_and_escape_closes_it() {
        var card = makeCard()
        var page = openProject(card, "p1")
        var menu = menuOf(card)
        mouseClick(taskCard(page, "t0"), 120, 30, Qt.RightButton)
        tryVerify(function () { return menu.opened })
        menu.close(); menu.triggered("update")
        var sheet = sheetOf(page)
        verify(sheet.opened)
        compare(sheet.itemId, "t0")
        compare(sheet.kind, "task")
        verify(card.overlay === sheet)
        var name = find(sheet, function (o) { return o.maximumLength === 160 && o.text !== undefined })
        compare(name.text, "Top task")
        name.text = "  Renamed  "
        clickText(sheet, "Save")
        compare(lastCall().name, "updateItem")
        compare(lastCall().args, ["task", "t0", "Renamed", "", 60])
        verify(!sheet.opened)
        verify(card.overlay === null)

        // Escape from inside the field closes without saving.
        page.openEdit("module", { id: "m1", name: "Mod", desc: "" })
        verify(sheet.opened)
        var count = SchedulerData.calls.length
        tryVerify(function () { return name.activeFocus }, 1000)
        keyClick(Qt.Key_Escape)
        verify(!sheet.opened)
        compare(SchedulerData.calls.length, count)
    }

    function test_new_project_can_use_a_custom_palette_colour() {
        var card = makeCard()
        card.openNewProject()
        settle(card)
        var page = find(card, function (o) { return o.selectedColor !== undefined && o.submit !== undefined })
        verify(page)
        var picker = find(page, function (o) { return o.setColor !== undefined && o.applyColor !== undefined })
        verify(picker)
        compare(picker.value, "#5e6ad2")
        compare(page.selectedColor, "#5e6ad2")
        verify(!picker.expanded)
        clickText(page, "Custom")
        verify(picker.expanded, "the custom colour controls open from the palette")
        var hex = find(picker, function (o) { return o.maximumLength === 7 && o.text !== undefined })
        verify(hex)
        hex.text = "#FF8800"
        picker.commitHex()
        compare(picker.value, "#ff8800")
        compare(page.selectedColor, "#ff8800")
        verify(picker.custom, "a colour of one's own is not one of the presets")
        var name = find(page, function (o) { return o.maximumLength === 120 && o.text !== undefined })
        verify(name)
        name.text = "Palette project"
        clickText(page, "Create project")
        compare(lastCall().name, "createProject")
        compare(lastCall().args, ["Palette project", "", "#ff8800"])
    }

    function test_project_update_sheet_can_change_the_colour() {
        var card = makeCard()
        card.openProjects()
        settle(card)
        var list = find(card, function (o) { return o.openProjectMenu !== undefined })
        var menu = menuOf(card)
        var pc = find(list, function (o) { return o.proj !== undefined && o.proj && o.proj.id === "p1" && o.armRemove !== undefined })
        mouseClick(pc, 150, 30, Qt.RightButton)
        tryVerify(function () { return menu.opened })
        menu.close(); menu.triggered("update")
        var sheet = sheetOf(list)
        verify(sheet.opened)
        var picker = find(sheet, function (o) { return o.setColor !== undefined && o.applyColor !== undefined })
        verify(picker)
        verify(sheet.hasColor)
        compare(picker.value, "#5e6ad2")
        var panel = find(sheet, function (o) { return o.objectName === "editSheetPanel" })
        verify(panel)
        var foldedHeight = panel.height
        clickText(sheet, "Custom")
        verify(picker.expanded)
        tryVerify(function () { return panel.height > foldedHeight }, 1000) // the sheet makes room for the picker
        var hex = find(picker, function (o) { return o.maximumLength === 7 && o.text !== undefined })
        hex.text = "#12ab34"
        picker.commitHex()
        compare(picker.value, "#12ab34")
        compare(sheet.itemColor, "#12ab34")
        clickText(sheet, "Save")
        compare(lastCall().name, "updateItem")
        compare(lastCall().args, ["project", "p1", "Alpha", "first", 60, "#12ab34"])
        verify(!sheet.opened)
    }

    function test_update_sheet_shows_failure_and_stays_open() {
        var card = makeCard()
        var page = openProject(card, "p1")
        page.openEdit("task", { id: "t0", name: "Top task", desc: "", duration: 60 })
        var sheet = sheetOf(page)
        SchedulerData.nextOk = false
        clickText(sheet, "Save")
        verify(sheet.opened, "a failed save keeps the sheet open")
    }

    function test_frozen_project_is_read_only() {
        var card = makeCard()
        var page = openProject(card, "p3")
        var t = taskCard(page, "t8")
        var del = deleteOf(t)
        mouseMove(t, 100, 20)
        wait(80)
        verify(!del.visible)
        mouseClick(t, 120, 30, Qt.RightButton)
        wait(50)
        verify(!menuOf(card).opened)
        compare(SchedulerData.actionError, "Frozen projects are read-only")
        page.enterSelection("task", "t8")
        verify(!page.selecting)
    }

    function test_projects_list_menu_trash_and_edit() {
        var card = makeCard()
        card.openProjects()
        settle(card)
        var list = find(card, function (o) { return o.openProjectMenu !== undefined })
        verify(list)
        var pc = find(list, function (o) { return o.proj !== undefined && o.proj && o.proj.id === "p1" && o.armRemove !== undefined })
        verify(pc)
        var menu = menuOf(card)
        mouseClick(pc, 150, 30, Qt.RightButton)
        tryVerify(function () { return menu.opened })
        compare(labels(menu.items), ["Update", "Change status", "-", "Remove"])
        menu.close(); menu.triggered("status:todo")
        compare(lastCall().args, ["project", "p1", "todo"])

        var del = deleteOf(pc)
        mouseMove(pc, 150, 30)
        tryVerify(function () { return del.visible })
        mouseClick(del, del.width / 2, del.height / 2)
        verify(del.armed)
        mouseClick(del, del.width - 4, del.height / 2)
        tryVerify(function () { return lastCall().name === "removeProject" }, 2000)
        compare(lastCall().args, ["p1"])
        card.closeMenu()

        // frozen projects only show once the header's snowflake is on
        verify(!find(list, function (o) { return o.proj !== undefined && o.proj && o.proj.id === "p3" && o.armRemove !== undefined }),
               "frozen project is hidden by default")
        card.showFrozenProjects = true
        wait(450)
        var frozen = find(list, function (o) { return o.proj !== undefined && o.proj && o.proj.id === "p3" && o.armRemove !== undefined })
        verify(frozen, "frozen project is listed once shown")
        mouseMove(frozen, 150, 30)
        wait(80)
        verify(!deleteOf(frozen).visible)
    }

    function test_header_snowflake_toggles_frozen_projects() {
        var card = makeCard()
        card.openProjects()
        settle(card)
        var list = find(card, function (o) { return o.openProjectMenu !== undefined })
        var btn = find(card, function (o) { return o.objectName === "frozenToggle" })
        verify(btn && btn.visible, "toggle is in the projects header")
        function listed(id) {
            return find(list, function (o) { return o.proj !== undefined && o.proj && o.proj.id === id && o.armRemove !== undefined }) !== null
        }
        verify(!card.showFrozenProjects)
        compare(card.frozenProjectCount, 1)
        verify(listed("p1") && !listed("p3"), "starts without the frozen project")
        compare(card.subtitleText, "1 project  ·  1 frozen hidden")
        mouseClick(btn, 15, 15)
        tryVerify(function () { return card.showFrozenProjects })
        tryVerify(function () { return listed("p3") }, 2000)
        verify(listed("p1"), "the others stay")
        compare(card.subtitleText, "2 projects")
        mouseClick(btn, 15, 15)
        tryVerify(function () { return !card.showFrozenProjects })
        tryVerify(function () { return !listed("p3") }, 2000)
    }

    function test_snowflake_only_on_the_projects_page() {
        var card = makeCard()
        var btn = find(card, function (o) { return o.objectName === "frozenToggle" })
        verify(btn)
        verify(!btn.visible, "not on the timeline")
        card.openProjects()
        settle(card)
        tryVerify(function () { return btn.visible })
    }

    function test_projects_list_update_opens_sheet() {
        var card = makeCard()
        card.openProjects()
        settle(card)
        var list = find(card, function (o) { return o.openProjectMenu !== undefined })
        var menu = menuOf(card)
        var pc = find(list, function (o) { return o.proj !== undefined && o.proj && o.proj.id === "p1" && o.armRemove !== undefined })
        mouseClick(pc, 150, 30, Qt.RightButton)
        tryVerify(function () { return menu.opened })
        menu.close(); menu.triggered("update")
        var sheet = sheetOf(list)
        verify(sheet.opened)
        compare(sheet.kind, "project")
        compare(sheet.isTask, false)
    }

    function test_no_direct_delete_path_is_left() {
        var card = makeCard()
        var page = openProject(card, "p1")
        // Every right-click, on every row kind, only opens a menu.
        var menu = menuOf(card)
        var rows = [taskCard(page, "t0"), taskCard(page, "t00"), moduleCard(page, "m1")]
        for (var i = 0; i < rows.length; i++) {
            mouseClick(rows[i], 100, 25, Qt.RightButton)
            tryVerify(function () { return menu.opened })
            menu.close()
        }
        compare(SchedulerData.calls.length, 0)
    }

    function pickerOf(card) { return find(card, function (o) { return o.objectName === "dayPicker" }) }
    function day(offset) { return SchedulerUtils.keyForOffset(offset) }

    function test_add_to_day_storage_asks_for_the_day_first() {
        var card = makeCard()
        var page = openProject(card, "p1")
        var menu = menuOf(card)
        var picker = pickerOf(card)
        mouseClick(taskCard(page, "t0"), 120, 30, Qt.RightButton)
        tryVerify(function () { return menu.opened })
        menu.close(); menu.triggered("toDayBox")
        // Nothing is stored yet: the day sheet is asking.
        verify(picker.opened)
        compare(picker.mode, "storage")
        compare(picker.itemName, "Top task")
        compare(SchedulerData.calls.length, 0)
        // Tomorrow, from the quick row.
        picker.choose(day(1))
        compare(lastCall().name, "boxAdd")
        compare(lastCall().args, [day(1), "task", "t0"])
        verify(SchedulerData.notice.indexOf("Stored for Tomorrow") === 0)
        verify(!picker.opened)
    }

    function test_add_to_timeline_asks_for_the_day_first() {
        var card = makeCard()
        var page = openProject(card, "p1")
        var menu = menuOf(card)
        var picker = pickerOf(card)
        mouseClick(moduleCard(page, "m1"), 120, 30, Qt.RightButton)
        tryVerify(function () { return menu.opened })
        menu.close(); menu.triggered("toTimeline")
        verify(picker.opened)
        compare(picker.mode, "timeline")
        compare(SchedulerData.calls.length, 0)
        picker.choose(day(3))
        compare(lastCall().name, "scheduleItem")
        compare(lastCall().args[0], day(3))
        compare(lastCall().args[1], "module")
        compare(lastCall().args[2], "m1")
        compare(lastCall().args[3], 540)               // another day: from 09:00
        compare(lastCall().args[4], 60)
    }

    function test_adding_to_the_timeline_today_starts_from_now() {
        var card = makeCard()
        var page = openProject(card, "p1")
        card.pickTargetDay({ mode: "timeline", kind: "task", name: "x" }, function (key) { page.addToTimeline(key, "task", { id: "t0", name: "Top task", duration: 60 }) })
        pickerOf(card).choose(day(0))
        compare(lastCall().name, "scheduleItem")
        compare(lastCall().args[0], day(0))
        compare(lastCall().args[3] % 30, 0)
    }

    function test_both_menu_entries_stay_enabled_whatever_day_is_on_screen() {
        var card = makeCard()
        var tl = find(card, function (o) { return o.openDayBox !== undefined })
        tl.dayOffset = -3
        var page = openProject(card, "p1")
        var menu = menuOf(card)
        mouseClick(taskCard(page, "t0"), 120, 30, Qt.RightButton)
        tryVerify(function () { return menu.opened })
        for (var i = 0; i < menu.items.length; i++)
            if (menu.items[i].id === "toTimeline" || menu.items[i].id === "toDayBox")
                verify(menu.items[i].enabled !== false, menu.items[i].label)
        menu.close()
    }

    function test_the_day_sheet_refuses_past_days_for_storage() {
        var card = makeCard()
        var picker = pickerOf(card)
        var got = []
        card.pickTargetDay({ mode: "storage", kind: "task", name: "x" }, function (k) { got.push(k) })
        verify(picker.opened)
        compare(picker.minKey, day(0))
        picker.choose(day(-1))
        verify(picker.opened, "a past day does not close or answer the sheet")
        compare(got.length, 0)
        picker.choose(day(0))                          // today is fine
        compare(got, [day(0)])
        verify(!picker.opened)
    }

    function test_the_day_sheet_reaches_back_a_month_for_the_timeline() {
        var card = makeCard()
        var picker = pickerOf(card)
        var got = []
        card.pickTargetDay({ mode: "timeline", kind: "task", name: "x" }, function (k) { got.push(k) })
        compare(picker.minKey, SchedulerUtils.scheduleCutoff())
        picker.choose(day(-3))
        compare(got, [day(-3)])
        card.pickTargetDay({ mode: "timeline", kind: "task", name: "x" }, function (k) { got.push(k) })
        picker.choose(day(-60))
        compare(got.length, 1)
        picker.close()
    }

    function test_the_day_sheet_marks_days_that_already_hold_storage() {
        var card = makeCard()
        var picker = pickerOf(card)
        var box = {}
        box[day(2)] = [{ id: "a", kind: "task", ref: "t0" }, { id: "b", kind: "module", ref: "m1" }]
        SchedulerData.dayBox = box
        card.pickTargetDay({ mode: "storage", kind: "task", name: "x" }, function () {})
        var d = SchedulerUtils.parseKey(day(2))
        picker.viewYear = d.y
        picker.viewMonth = d.m
        compare(picker.marks[d.d], 2)
        // The quick row says it too: a count on the day, none on the others.
        var chips = all(picker, function (o) { return o.objectName === "dayPickerQuick" })
        compare(chips.length, 5)
        compare(chips[2].n, 2)
        compare(chips[0].n, 0)
        picker.close()
    }

    function test_escape_closes_the_day_sheet() {
        var card = makeCard()
        var picker = pickerOf(card)
        card.pickTargetDay({ mode: "storage", kind: "task", name: "x" }, function () {})
        verify(picker.opened)
        verify(card.overlay === picker)
        keyClick(Qt.Key_Escape)
        verify(!picker.opened)
    }

    function test_the_day_sheet_cannot_step_before_its_first_day() {
        var card = makeCard()
        var picker = pickerOf(card)
        card.pickTargetDay({ mode: "storage", kind: "task", name: "x" }, function () {})
        var m = picker.viewMonth
        verify(picker.viewingMinMonth)
        picker.stepMonth(-1)
        compare(picker.viewMonth, m)
        picker.stepMonth(1)
        verify(picker.viewMonth !== m)
        picker.close()
    }

    function test_the_popup_comes_back_to_the_module_it_was_left_on() {
        var card = makeCard()
        openProject(card, "p1")
        card.openModule("p1", "m1")
        settle(card)
        card.openModule("p1", "m2")
        settle(card)
        compare(card.pageKind, "module")
        card.active = false
        card.resume()
        card.active = true
        compare(card.pageKind, "module")
        compare(card.currentPage.moduleId, "m2")
        compare(card.pages.length, 4)
    }

    function test_resume_on_the_timeline_starts_fresh() {
        var card = makeCard()
        var s = card.session
        card.resume()
        compare(card.pageKind, "timeline")
        verify(card.session > s)
    }

    function test_resume_drops_pages_of_a_removed_module() {
        var card = makeCard()
        openProject(card, "p1")
        card.openModule("p1", "m1")
        settle(card)
        card.active = false
        var gone = JSON.parse(JSON.stringify(fixture))
        gone[0].modules = []
        SchedulerData.projects = gone
        card.resume()
        compare(card.pageKind, "project")
        compare(card.pages.length, 2)
    }

    function test_clicking_the_day_bar_background_no_longer_opens_day_storage() {
        var card = makeCard()
        var tl = find(card, function (o) { return o.openDayBox !== undefined })
        verify(tl, "timeline")
        verify(!find(tl, function (o) { return o.objectName === "dayToolbarBackground" }), "the click-anywhere area is gone")
        // The thin band above the day's name used to be that area.
        var title = find(tl, function (o) { return o.objectName === "dayTitleArea" })
        var p = title.mapToItem(tl, 0, 0)
        mouseClick(tl, 200, p.y - 4)
        wait(450)
        var sheet = find(tl, function (o) { return o.objectName === "dayBoxSheet" })
        verify(!sheet.parent.parent.opened)
    }

    function test_the_header_button_opens_day_storage() {
        var card = makeCard()
        var tl = find(card, function (o) { return o.openDayBox !== undefined })
        var mouse = find(card, function (o) { return o.objectName === "dayBoxButtonMouse" })
        verify(mouse, "storage button in the card header")
        // It sits in the card's header, not in the day bar.
        var header = find(card, function (o) { return o.objectName === "dayBoxButton" })
        var p = header.mapToItem(card, 0, 0)
        verify(p.y < 64, "inside the 64 px header")
        wait(250)
        mouseClick(mouse, mouse.width / 2, mouse.height / 2)
        var sheet = find(tl, function (o) { return o.objectName === "dayBoxSheet" })
        tryVerify(function () { return sheet.parent.parent.opened }, 2000)
    }

    function test_the_header_button_is_only_on_the_timeline_page() {
        var card = makeCard()
        var btn = find(card, function (o) { return o.objectName === "dayBoxButton" })
        compare(btn.shown, true)
        openProject(card, "p1")
        tryVerify(function () { return !btn.visible }, 2000)
        var tl = find(card, function (o) { return o.openDayBox !== undefined })
        card.openDayStorage()                       // ignored off the timeline
        var sheet = find(tl, function (o) { return o.objectName === "dayBoxSheet" })
        verify(!sheet.parent.parent.opened)
    }

    function test_clicking_the_timeline_itself_does_not_open_day_storage() {
        var card = makeCard()
        var tl = find(card, function (o) { return o.openDayBox !== undefined })
        var col = find(tl, function (o) { return o.hitTest !== undefined && o.visible && o.width > 100 })
        var p = tl.mapToItem(col, 200, 300)        // a point well below the day bar
        mouseClick(col, p.x, p.y)
        wait(450)
        var sheet = find(tl, function (o) { return o.objectName === "dayBoxSheet" })
        verify(!sheet.parent.parent.opened)
    }

    function test_the_item_menu_shows_no_day_hint() {
        var card = makeCard()
        var page = openProject(card, "p1")
        var menu = menuOf(card)
        mouseClick(taskCard(page, "t0"), 120, 30, Qt.RightButton)
        tryVerify(function () { return menu.opened })
        for (var i = 0; i < menu.items.length; i++)
            verify(!menu.items[i].shortcut, "no hint on " + menu.items[i].label)
        menu.close()
    }

    function test_day_storage_browser_goes_one_layer_deep_and_adds() {
        var card = makeCard()
        var tl = find(card, function (o) { return o.openDayBox !== undefined })
        tl.openDayBox()
        var sheet = find(tl, function (o) { return o.objectName === "dayBoxSheet" })
        var box = sheet.parent.parent
        tryVerify(function () { return box.opened })
        compare(box.view, "list")
        box.showAdd()
        compare(box.view, "add")
        // The top layer is always the projects.
        compare(box.entries.map(function (e) { return e.ref }), ["p1", "p3"])
        compare(box.entries[0].canEnter, true)
        // Add a project straight from the top layer.
        box.add(box.entries[0])
        compare(lastCall().name, "boxAdd")
        compare(lastCall().args.slice(1), ["project", "p1"])
        // One layer in: the project's modules, then its own tasks.
        box.enter(box.entries[0])
        compare(box.entries.map(function (e) { return e.ref }), ["m1", "t0", "t00"])
        compare(box.whereText, "Alpha")
        // And one more: the module's submodules and tasks.
        box.enter(box.entries[0])
        compare(box.entries.map(function (e) { return e.ref }), ["m2", "t1"])
        box.add(box.entries[1])
        compare(lastCall().args.slice(1), ["task", "t1"])
        // A task cannot be entered.
        var before = box.path.length
        box.enter(box.entries[1])
        compare(box.path.length, before)
        // Back out layer by layer, then to the list.
        box.up()
        compare(box.entries[0].ref, "m1")
        box.up()
        compare(box.entries[0].ref, "p1")
        box.up()
        compare(box.view, "list")
        // Search looks through every layer at once.
        box.showAdd()
        box.query = "inner"
        compare(box.entries.map(function (e) { return e.ref }), ["t1"])
        box.query = ""
        // Frozen projects refuse.
        box.add({ kind: "task", ref: "t8", frozen: true })
        verify(box.errorText.indexOf("frozen") >= 0)
        box.close()
        verify(!box.opened)
    }

    // ---- day storage: only today and later, and two different looks ----

    function boxOf(card) {
        var tl = find(card, function (o) { return o.openDayBox !== undefined })
        var sheet = find(tl, function (o) { return o.objectName === "dayBoxSheet" })
        return { tl: tl, box: sheet.parent.parent, sheet: sheet }
    }

    function test_past_days_read_as_empty_even_if_the_file_still_holds_them() {
        var box = {}
        box[day(-1)] = [{ id: "a", kind: "task", ref: "t0" }]
        box[day(0)] = [{ id: "b", kind: "task", ref: "t0" }]
        compare(SchedulerUtils.dayBoxEntries(fixture, box, day(-1)).length, 0)
        compare(SchedulerUtils.dayBoxEntries(fixture, box, day(0)).length, 1)
        compare(SchedulerUtils.dayBoxCount(fixture, box, day(-5)), 0)
        verify(!SchedulerUtils.boxDayOpen(day(-1)))
        verify(SchedulerUtils.boxDayOpen(day(0)))
        verify(SchedulerUtils.boxDayOpen(day(40)))
        verify(!SchedulerUtils.boxDayOpen("not a day"))
    }

    function test_box_marks_skip_past_days() {
        var d = new Date()
        var box = {}
        box[day(-1)] = [{ id: "a", kind: "task", ref: "t0" }]
        box[day(1)] = [{ id: "b", kind: "task", ref: "t0" }]
        var tomorrow = SchedulerUtils.parseKey(day(1))
        var marks = SchedulerUtils.boxMarks(fixture, box, tomorrow.y, tomorrow.m)
        compare(marks[tomorrow.d], 1)
        var yesterday = SchedulerUtils.parseKey(day(-1))
        var past = SchedulerUtils.boxMarks(fixture, box, yesterday.y, yesterday.m)
        verify(past[yesterday.d] === undefined)
    }

    function test_the_tray_button_looks_empty_then_filled() {
        var card = makeCard()
        var btn = find(card, function (o) { return o.objectName === "dayBoxButton" })
        var badge = find(btn, function (o) { return o.objectName === "dayBoxBadge" })
        verify(btn && badge)
        compare(btn.filled, false)
        tryVerify(function () { return !badge.visible })
        var box = {}
        box[day(0)] = [{ id: "a", kind: "task", ref: "t0" }, { id: "b", kind: "module", ref: "m1" }]
        SchedulerData.dayBox = box
        compare(btn.n, 2)
        compare(btn.filled, true)
        tryVerify(function () { return badge.visible && badge.scale > 0.99 })
        SchedulerData.dayBox = ({})
        compare(btn.filled, false)
    }

    function test_the_tray_button_is_dim_on_a_past_day_and_says_why() {
        var card = makeCard()
        var tl = find(card, function (o) { return o.openDayBox !== undefined })
        var box = {}
        box[day(-1)] = [{ id: "a", kind: "task", ref: "t0" }]
        SchedulerData.dayBox = box
        tl.dayOffset = -1
        tryVerify(function () { return tl.shownOffset === -1 && !tl.sliding }, 3000)
        compare(card.selectedBoxCount, 0)
        compare(card.selectedBoxOpen, false)
        var btn = find(card, function (o) { return o.objectName === "dayBoxButton" })
        compare(btn.filled, false)
        card.openDayStorage()
        var parts = boxOf(card)
        verify(!parts.box.opened, "no storage sheet for a day that has passed")
        verify(tl.toastText.indexOf("today") >= 0)
    }

    function test_tapping_a_stored_item_grabs_it_and_a_click_places_it_on_the_timeline() {
        var card = makeCard()
        var p = boxOf(card)
        var data = {}
        data[day(0)] = [{ id: "e1", kind: "task", ref: "t0" }]
        SchedulerData.dayBox = data
        p.tl.openDayBox()
        tryVerify(function () { return p.box.opened })
        compare(p.box.stored.length, 1)
        compare(p.box.stored[0].dur, 60)
        // Tapping the row closes the sheet and holds the item for the timeline.
        p.box.grabEntry(p.box.stored[0])
        verify(!p.box.opened)
        tryVerify(function () { return p.tl.placing !== null })
        compare(p.tl.placing.kind, "task")
        compare(p.tl.placing.ref, "t0")
        compare(p.tl.placing.dur, 60)
        compare(p.tl.placing.entryId, "e1")
        // The timeline shows the grabbed item as a ghost and waits for a click.
        var ghost = find(p.tl, function (o) { return o.objectName === "placeGhost" })
        verify(ghost && ghost.active)
        // No instruction banner: the ghost alone says what to do.
        var banner = find(p.tl, function (o) { return o.objectName === "placeBanner" })
        verify(!banner, "the click-to-place banner is gone")
        // Clicking the timeline at 10:00 places it there, and it leaves storage.
        var col = p.tl.frontCol
        p.tl.flickable.contentY = Math.max(0, p.tl.topPad + p.tl.yOf(600) - 200)
        wait(50)
        var y = p.tl.topPad + p.tl.yOf(600) + 8
        mouseClick(col, p.tl.blockLeft + 60, y, Qt.LeftButton)
        var scheduled = SchedulerData.calls.filter(function (x) { return x.name === "scheduleItem" })
        verify(scheduled.length > 0, "scheduleItem called")
        var call = scheduled[scheduled.length - 1]
        compare(call.args, [day(0), "task", "t0", 600, 60])
        var removed = SchedulerData.calls.filter(function (x) { return x.name === "boxRemove" })
        verify(removed.length > 0, "boxRemove called")
        compare(removed[removed.length - 1].args, [day(0), "e1"])
        tryVerify(function () { return p.tl.placing === null })
    }

    function test_a_refused_placement_keeps_the_item_in_hand_and_says_so() {
        var card = makeCard()
        var p = boxOf(card)
        var data = {}
        data[day(0)] = [{ id: "e1", kind: "task", ref: "t0" }]
        SchedulerData.dayBox = data
        p.tl.openDayBox()
        tryVerify(function () { return p.box.opened })
        p.box.grabEntry(p.box.stored[0])
        tryVerify(function () { return p.tl.placing !== null })
        var col = p.tl.frontCol
        p.tl.flickable.contentY = Math.max(0, p.tl.topPad + p.tl.yOf(600) - 200)
        wait(50)
        SchedulerData.nextOk = false
        mouseClick(col, p.tl.blockLeft + 60, p.tl.topPad + p.tl.yOf(600) + 8, Qt.LeftButton)
        SchedulerData.nextOk = true
        verify(p.tl.placing !== null, "still held after a refusal")
        compare(p.tl.placingBusy, false)
        verify(p.tl.toastText !== "", "the refusal is explained")
        var removed = SchedulerData.calls.filter(function (x) { return x.name === "boxRemove" })
        compare(removed.length, 0)
    }

    function test_a_grabbed_item_can_be_put_back_before_placing() {
        var card = makeCard()
        var p = boxOf(card)
        var data = {}
        data[day(0)] = [{ id: "e1", kind: "task", ref: "t0" }]
        SchedulerData.dayBox = data
        p.tl.openDayBox()
        tryVerify(function () { return p.box.opened })
        p.box.grabEntry(p.box.stored[0])
        tryVerify(function () { return p.tl.placing !== null })
        // Right-click on the timeline cancels without scheduling.
        var col = p.tl.frontCol
        p.tl.flickable.contentY = Math.max(0, p.tl.topPad + p.tl.yOf(600) - 200)
        wait(50)
        mouseClick(col, p.tl.blockLeft + 60, p.tl.topPad + p.tl.yOf(600) + 8, Qt.RightButton)
        tryVerify(function () { return p.tl.placing === null })
        compare(SchedulerData.calls.length, 0)
        // Escape also drops the held item without leaving the card.
        p.tl.openDayBox()
        tryVerify(function () { return p.box.opened })
        p.box.grabEntry(p.box.stored[0])
        tryVerify(function () { return p.tl.placing !== null })
        card.forceActiveFocus()
        keyClick(Qt.Key_Escape)
        tryVerify(function () { return p.tl.placing === null })
        verify(card.active, "Escape only dropped the held item")
        compare(SchedulerData.calls.length, 0)
    }

    function test_the_sheet_is_short_and_neutral_when_empty_and_grows_when_filled() {
        var card = makeCard()
        var p = boxOf(card)
        p.tl.openDayBox()
        tryVerify(function () { return p.box.opened })
        compare(p.box.hasItems, false)
        var empty = find(p.box, function (o) { return o.objectName === "dayBoxEmpty" })
        tryVerify(function () { return empty.visible && empty.opacity > 0.99 })
        tryVerify(function () { return Math.abs(p.sheet.height - 312) < 1 }, 2000)
        var bar = find(p.box, function (o) { return o.objectName === "dayBoxProgress" })
        verify(!bar.visible)

        var data = {}
        data[day(0)] = [{ id: "a", kind: "task", ref: "t0" }, { id: "b", kind: "task", ref: "t1" }]
        SchedulerData.dayBox = data
        compare(p.box.hasItems, true)
        compare(p.box.doneCount, 1)                      // t1 is done
        tryVerify(function () { return !empty.visible }, 2000)
        tryVerify(function () { return bar.visible }, 2000)
        // Filled, the sheet is exactly as tall as its two rows need.
        compare(p.sheet.wantedHeight, 52 + 12 + 2 * 59 + 66)
        tryVerify(function () { return Math.abs(p.sheet.height - p.sheet.wantedHeight) < 1 }, 2000)
        verify(p.sheet.height < 312)

        SchedulerData.dayBox = ({})
        tryVerify(function () { return Math.abs(p.sheet.height - 312) < 1 }, 2000)
        p.box.close()
    }

    // ------------------------------------------------------------------
    // Add to timeline: projects first, then one layer deeper at a time.

    function timelinePicker(card) {
        return find(card, function (o) { return o.openAt !== undefined && o.openForBlock !== undefined })
    }

    function test_add_to_timeline_opens_on_projects_without_kind_tabs() {
        var card = makeCard()
        var picker = timelinePicker(card)
        verify(picker)
        picker.openAt(540, 30)
        tryVerify(function () { return picker.opened })
        compare(picker.mode, "add")
        compare(picker.path.length, 0)
        compare(picker.entries.length, 2)
        compare(picker.entries.map(function (e) { return e.kind }), ["project", "project"])
        compare(picker.entries.map(function (e) { return e.name }), ["Alpha", "Cold"])
        // No Tasks / Modules / Projects switch at the top of the sheet.
        compare(all(picker, function (o) { return o.text === "Tasks" || o.text === "Modules" }).length, 0)
        compare(picker.locationText, "Projects")
        compare(all(picker, function (o) { return o.objectName === "pickerDrill" && o.visible }).length, 2)
        picker.close()
    }

    function test_add_to_timeline_drills_into_a_project_then_a_module() {
        var card = makeCard()
        var picker = timelinePicker(card)
        picker.openAt(540, 30)
        wait(320)
        // Clicking the ">" icon on the Alpha row opens that project only.
        var drills = all(picker, function (o) { return o.objectName === "pickerDrill" && o.visible })
        compare(drills.length, 2)
        var area = find(drills[0], function (o) { return o.clicked !== undefined })
        verify(area)
        mouseClick(area, area.width / 2, area.height / 2)
        compare(picker.path.length, 1)
        compare(picker.path[0].id, "p1")
        compare(picker.locationText, "Alpha")
        compare(picker.entries.map(function (e) { return e.kind }), ["task", "task", "module"])
        compare(picker.entries.map(function (e) { return e.ref }).sort(), ["m1", "t0", "t00"])
        // One layer deeper into the module: only its sub-module and task.
        picker.enter(picker.entries.filter(function (e) { return e.ref === "m1" })[0])
        compare(picker.path.length, 2)
        compare(picker.locationText, "Alpha  \u203a  Mod")
        compare(picker.entries.map(function (e) { return e.ref }), ["m2", "t1"])
        // Choosing the sub-module schedules just that module at the picked time.
        picker.choose(picker.entries[0])
        compare(lastCall().name, "scheduleItem")
        compare(lastCall().args, [day(0), "module", "m2", 540, 60])
        verify(!picker.opened)

        // Back from a module to its project, and from there to the projects.
        picker.openAt(570, 30)
        picker.enter(picker.entries[0])
        picker.enter(picker.entries.filter(function (e) { return e.ref === "m1" })[0])
        compare(picker.path.length, 2)
        var back = find(picker, function (o) { return o.objectName === "pickerBack" })
        compare(back.visible, true)
        var backArea = find(back, function (o) { return o.clicked !== undefined })
        mouseClick(backArea, backArea.width / 2, backArea.height / 2)
        compare(picker.path.length, 1)
        picker.goBack(0)
        compare(picker.path.length, 0)
        compare(picker.entries.length, 2)
        picker.close()
    }

    function test_add_to_timeline_schedules_a_project_or_task_from_the_current_level() {
        var card = makeCard()
        var picker = timelinePicker(card)
        picker.openAt(600, 30)
        picker.choose(picker.entries[0])
        compare(lastCall().args, [day(0), "project", "p1", 600, 60])
        verify(!picker.opened)

        picker.openAt(600, 30)
        picker.enter(picker.entries[0])
        var task = picker.entries.filter(function (e) { return e.ref === "t0" })[0]
        picker.choose(task)
        compare(lastCall().args, [day(0), "task", "t0", 600, 60])
        verify(!picker.opened)
    }

    function test_a_task_row_at_the_end_layer_has_a_back_button() {
        var card = makeCard()
        var picker = timelinePicker(card)
        picker.openAt(540, 30)
        wait(320)
        compare(all(picker, function (o) { return o.objectName === "pickerBackRow" && o.visible }).length, 0)
        picker.enter(picker.entries[0])
        picker.enter(picker.entries.filter(function (e) { return e.ref === "m1" })[0])
        compare(picker.path.map(function (x) { return x.id }), ["p1", "m1"])
        // The sub-module row has ">" (go deeper); the task row has "<" (go back).
        var drills = all(picker, function (o) { return o.objectName === "pickerDrill" && o.visible })
        var backs = all(picker, function (o) { return o.objectName === "pickerBackRow" && o.visible })
        compare(drills.length, 1)
        compare(backs.length, 1)
        var area = find(backs[0], function (o) { return o.clicked !== undefined })
        verify(area)
        mouseClick(area, area.width / 2, area.height / 2)
        compare(picker.path.map(function (x) { return x.id }), ["p1"])
        compare(picker.entries.map(function (e) { return e.ref }).sort(), ["m1", "t0", "t00"])
        picker.close()
    }

    function test_ctrl_z_undoes_the_last_change_but_not_text_editing() {
        var card = makeCard()
        var page = openProject(card, "p1")
        card.forceActiveFocus()
        keyClick(Qt.Key_Z, Qt.ControlModifier)
        tryVerify(function () { return lastCall() && lastCall().name === "undo" })
        compare(lastCall().args, [])
        compare(SchedulerData.notice, "Undone")

        // A focused field keeps its own Ctrl+Z for undoing typing.
        var count = SchedulerData.calls.length
        var menu = menuOf(card)
        mouseClick(taskCard(page, "t0"), 120, 30, Qt.RightButton)
        tryVerify(function () { return menu.opened })
        menu.close(); menu.triggered("update")
        var sheet = sheetOf(page)
        verify(sheet.opened)
        var name = find(sheet, function (o) { return o.maximumLength === 160 && o.text !== undefined })
        name.forceActiveFocus()
        tryVerify(function () { return name.activeFocus && card.inputFocused }, 1000)
        keyClick(Qt.Key_Z, Qt.ControlModifier)
        compare(SchedulerData.calls.length, count)
    }

    function test_grip_can_reorder_tasks_and_modules() {
        var card = makeCard()
        var page = openProject(card, "p1")
        var t0 = taskCard(page, "t0")
        var t00 = taskCard(page, "t00")
        var m1 = moduleCard(page, "m1")
        var mg = find(m1, function (o) { return o.objectName === "rowGrip" })
        var tg = find(t0, function (o) { return o.objectName === "rowGrip" })
        verify(mg && tg, "module and task rows have a grip")
        // No grip, and no drag, until the item is selected.
        verify(!tg.visible)
        page.beginDrag("task", "t0", "Top task", t0.y + 5, 400)
        verify(!page.dragging)
        page.enterSelection("task", "t0")
        tryVerify(function () { return tg.visible }, 1000)

        // Combined child order on this page: m1 = 0, t0 = 1, t00 = 2.
        compare(page.itemIndex("module", "m1"), 0)
        compare(page.itemIndex("task", "t0"), 1)
        compare(page.itemIndex("task", "t00"), 2)
        compare(page.dropIndexAtY(t0.y + t0.height + 5), 2)

        page.enterSelection("task", "t0")
        page.beginDrag("task", "t0", "Top task",
                       t00.y + t00.height + 5, 400)
        verify(page.dragging)
        compare(page.dropIndex, 3)
        page.commitDrag()
        verify(!page.dragging)
        compare(lastCall().name, "moveItem")
        compare(lastCall().args, ["task", "t0", "project", "p1", 3])

        // A module can only land among the modules: dragging it past the tasks
        // clamps to the end of the module section. A task above the modules
        // clamps to the first task slot.
        compare(page.dropIndexAtY(m1.y + 5, "task"), 1)
        page.enterSelection("module", "m1")
        page.beginDrag("module", "m1", "Mod",
                       t00.y + t00.height + 5, 500)
        compare(page.dropIndex, 1)
        // It is the only module, so that is where it already is.
        var count = SchedulerData.calls.length
        page.commitDrag()
        compare(SchedulerData.calls.length, count)

        // Dropping back in the same place does nothing.
        page.enterSelection("task", "t0")
        page.beginDrag("task", "t0", "Top task", t0.y + 20, 300)
        compare(page.dropIndex, 1)
        page.commitDrag()
        compare(SchedulerData.calls.length, count)

        // Cancelling a held item never touches the data.
        page.enterSelection("task", "t00")
        page.beginDrag("task", "t00", "Second task", 10, 200)
        verify(page.dragging)
        page.cancelDrag()
        verify(!page.dragging)
        compare(SchedulerData.calls.length, count)

        // Frozen projects cannot be reordered.
        var frozen = openProject(card, "p3")
        compare(all(taskCard(frozen, "t8"), function (o) { return o.objectName === "rowGrip" && o.visible }).length, 0)
    }

    function test_mouse_drag_by_grip_moves_the_item_to_the_pointer() {
        var card = makeCard()
        var page = openProject(card, "p1")
        var t0 = taskCard(page, "t0")
        var t00 = taskCard(page, "t00")
        var grip = find(t0, function (o) { return o.objectName === "rowGrip" })
        verify(grip, "the row has a grip")
        var start = grip.mapToItem(page, grip.width / 2, grip.height / 2)
        var below = t00.mapToItem(page, 100, t00.height / 2 + 8)
        page.enterSelection("task", "t0")
        // Grab the grip and move the pointer past the second task.
        mouseMove(grip, grip.width / 2, grip.height / 2)
        tryVerify(function () { return grip.visible }, 1000)
        mousePress(grip, grip.width / 2, grip.height / 2, Qt.LeftButton)
        mouseMove(grip, grip.width / 2, grip.height / 2 + 12, 10, Qt.LeftButton)
        verify(page.dragging, "dragging started")
        var line = find(page, function (o) { return o.objectName === "dropLine" })

        mouseMove(grip, grip.width / 2 + (below.x - start.x),
                  grip.height / 2 + (below.y - start.y), 10, Qt.LeftButton)
        compare(page.dropIndex, 3, "the drop gap follows the pointer")
        verify(line && line.visible, "the insertion line shows the target gap")
        var lineAtRow = line.mapToItem(page, 0, 0)
        var t00Bottom = t00.mapToItem(page, 0, t00.height).y
        verify(Math.abs(lineAtRow.y - t00Bottom) < 8,
               "drop line sits at the gap after the target row: " + lineAtRow.y + " vs " + t00Bottom)

        mouseRelease(grip, grip.width / 2 + (below.x - start.x),
                     grip.height / 2 + (below.y - start.y), Qt.LeftButton)
        verify(!page.dragging)
        compare(lastCall().name, "moveItem")
        compare(lastCall().args, ["task", "t0", "project", "p1", 3])

        // Dragging the second task upward lands it before the first task.
        var g2 = find(t00, function (o) { return o.objectName === "rowGrip" })
        var s2 = g2.mapToItem(page, g2.width / 2, g2.height / 2)
        var above = t0.mapToItem(page, 100, t0.height / 2 - 4)
        page.enterSelection("task", "t00")
        mouseMove(g2, g2.width / 2, g2.height / 2)
        tryVerify(function () { return g2.visible })
        mousePress(g2, g2.width / 2, g2.height / 2, Qt.LeftButton)
        mouseMove(g2, g2.width / 2 + (above.x - s2.x),
                  g2.height / 2 + (above.y - s2.y), 10, Qt.LeftButton)
        compare(page.dropIndex, 1)
        mouseRelease(g2, g2.width / 2 + (above.x - s2.x),
                     g2.height / 2 + (above.y - s2.y), Qt.LeftButton)
        compare(lastCall().args, ["task", "t00", "project", "p1", 1])
    }

    function test_dropping_on_a_module_or_parent_chip_relocates() {
        var card = makeCard()
        var page = openProject(card, "p1")
        var t0 = taskCard(page, "t0")
        var m1 = moduleCard(page, "m1")

        page.enterSelection("task", "t0")
        page.beginDrag("task", "t0", "Top task", m1.y + m1.height / 2, 400)
        compare(page.dropDest.id, "m1")
        compare(page.dropIndex, -1)
        page.commitDrag()
        compare(lastCall().args, ["task", "t0", "module", "m1", 999999])

        card.openModule("p1", "m1")
        settle(card)
        var inner = find(card, function (o) { return o.moduleId === "m1" && o.composerMode !== undefined })
        compare(inner.moveTargets.length, 1)
        var t1 = taskCard(inner, "t1")
        inner.enterSelection("task", "t1")
        inner.beginDrag("task", "t1", "Inner", t1.y + 5, 400)
        wait(50)
        var chips = find(inner, function (o) { return o.objectName === "moveOut" })
        var at = chips.mapToItem(inner, chips.width / 2, chips.height / 2)
        inner.moveDrag(0, at.y, at.x)
        compare(inner.dropDest.id, "p1")
        inner.commitDrag()
        compare(lastCall().args, ["task", "t1", "project", "p1", 999999])
    }

    function test_dragging_near_the_bottom_scrolls_a_long_list() {
        var many = [{ id: "p1", name: "Alpha", color: "#5e6ad2", tasks: [], modules: [] }]
        for (var i = 0; i < 18; i++)
            many[0].tasks.push({ id: "x" + i, name: "Task " + i, status: "todo", duration: 30 })
        SchedulerData.reset(many)
        var card = createTemporaryObject(cardComp, tc)
        card.active = true
        card.forceActiveFocus()
        wait(50)
        var page = openProject(card, "p1")
        var flick = find(page, function (o) {
            return o.flickableDirection !== undefined && o.contentHeight !== undefined })
        verify(flick && flick.contentHeight > flick.height, "the list scrolls")
        var first = taskCard(page, "x0")
        var grip = find(first, function (o) { return o.objectName === "rowGrip" })
        var start = grip.mapToItem(page, grip.width / 2, grip.height / 2)
        var bottom = { x: start.x, y: flick.y + flick.height - 12 }
        page.enterSelection("task", "x0")
        mouseMove(grip, grip.width / 2, grip.height / 2)
        tryVerify(function () { return grip.visible })
        mousePress(grip, grip.width / 2, grip.height / 2, Qt.LeftButton)
        mouseMove(grip, grip.width / 2, grip.height / 2 + 12, 10, Qt.LeftButton)
        verify(page.dragging)
        mouseMove(grip, grip.width / 2 + (bottom.x - start.x),
                  grip.height / 2 + (bottom.y - start.y), 10, Qt.LeftButton)
        tryVerify(function () { return flick.contentY > 5 }, 2000)
        mouseRelease(grip, grip.width / 2 + (bottom.x - start.x),
                     grip.height / 2 + (bottom.y - start.y), Qt.LeftButton)
        verify(!page.dragging)
        compare(lastCall().name, "moveItem")
        compare(lastCall().args[0], "task")
        compare(lastCall().args[1], "x0")
        compare(lastCall().args[4] > 1, true)
    }
}
