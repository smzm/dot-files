import QtQuick
import QtTest
import "widgets"
import "widgets/SchedulerUtils.js" as SchedulerUtils
import "."

// The real context menu (not a stub): a click on a submenu's entry must reach
// the handler, even though closing the menu empties the submenu.
TestCase {
    id: tc
    name: "MenuClick"
    width: 520; height: 700
    when: windowShown
    visible: true
    Component { id: cardComp; SchedulerCard { width: 424; height: 620 } }
    function walk(item, pred, out) { if (pred(item)) out.push(item); for (var i = 0; i < item.children.length; i++) walk(item.children[i], pred, out); return out }
    function find(root, pred) { var r = walk(root, pred, []); return r.length ? r[0] : null }

    function test_move_to_day_submenu_entry_moves_the_block() {
        var s = {}
        s[SchedulerUtils.keyForOffset(0)] = [{ id: "b1", kind: "task", ref: "t0", start: 600, dur: 60 }]
        SchedulerData.reset([{ id: "p1", name: "Alpha", color: "#5e6ad2", tasks: [{ id: "t0", name: "Write", status: "todo", duration: 60 }], modules: [] }], s)
        var card = createTemporaryObject(cardComp, tc)
        wait(300)
        var tl = find(card, function (o) { return o.frontCol !== undefined && o.toggleExpansionAt !== undefined })
        mouseClick(tl.frontCol, tl.blockLeft + 60, tl.topPad + tl.yOf(630), Qt.RightButton)
        wait(300)
        var menu = find(card, function (o) { return o.subIndex !== undefined && o.openAt !== undefined })
        verify(menu.opened)
        mouseMove(card, menu.mainX + 40, menu.mainY + menu.pad + menu.itemHeight * 2 + 15)
        wait(200)
        mouseMove(card, menu.subX + 40, menu.subY + 45)
        wait(200)
        mouseClick(card, menu.subX + 40, menu.subY + 50, Qt.LeftButton)
        wait(300)
        var moves = SchedulerData.calls.filter(function (c) { return c.name === "moveBlock" })
        compare(moves.length, 1)
    }
}
