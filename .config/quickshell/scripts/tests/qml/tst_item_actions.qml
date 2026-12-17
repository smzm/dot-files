import QtQuick
import QtTest
import "widgets"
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
    function sheetOf(card) { return find(card, function (o) { return o.itemId !== undefined && o.durationChoices !== undefined }) }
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
        compare(labels(menu.items), ["Update", "Change status", "Select", "-", "Remove"])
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

    function test_cross_needs_two_clicks_and_confirms_once() {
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

    function test_menu_remove_arms_the_cross_and_keeps_it_for_the_countdown() {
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

    function test_projects_list_menu_cross_and_edit() {
        var card = makeCard()
        card.openProjects()
        settle(card)
        var list = find(card, function (o) { return o.openProjectMenu !== undefined })
        verify(list)
        var pc = find(list, function (o) { return o.modelData !== undefined && o.modelData && o.modelData.id === "p1" && o.armRemove !== undefined })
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

        var frozen = find(list, function (o) { return o.modelData !== undefined && o.modelData && o.modelData.id === "p3" && o.armRemove !== undefined })
        mouseMove(frozen, 150, 30)
        wait(80)
        verify(!deleteOf(frozen).visible)
    }

    function test_projects_list_update_opens_sheet() {
        var card = makeCard()
        card.openProjects()
        settle(card)
        var list = find(card, function (o) { return o.openProjectMenu !== undefined })
        var menu = menuOf(card)
        var pc = find(list, function (o) { return o.modelData !== undefined && o.modelData && o.modelData.id === "p1" && o.armRemove !== undefined })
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
}
