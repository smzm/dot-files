import QtQuick
import QtTest
import "widgets"
import "widgets/SchedulerUtils.js" as SchedulerUtils
import "."

// Milestone 6: project identity on the projects list, and the scheduler bar
// icon's double-click pin.
TestCase {
    id: tc
    name: "VisualPolish"
    width: 520
    height: 700
    when: windowShown
    visible: true

    readonly property var fixture: ([
        { id: "p1", name: "alpha", color: "#5e6ad2", desc: "first",
          tasks: [ { id: "t0", name: "A", status: "done", duration: 60 },
                   { id: "t1", name: "B", status: "todo", duration: 30 } ],
          modules: [] },
        { id: "p2", name: "Empty one", color: "#26b5ce", tasks: [], modules: [] },
        { id: "p3", name: "Cold", color: "#eb5757", frozen: true,
          tasks: [ { id: "t8", name: "F", status: "done", duration: 60 } ], modules: [] }
    ])

    Component { id: projectsComp; SchedulerProjects { width: 424; height: 560; showFrozen: true } }
    Component { id: projectsHidingComp; SchedulerProjects { width: 424; height: 560 } }
    Component {
        id: buttonComp
        SchedulerButton {
            property int clicks: 0
            property int doubles: 0
            onClicked: clicks++
            onDoubleClicked: doubles++
        }
    }

    function walk(item, pred, out) {
        if (pred(item)) out.push(item)
        for (var i = 0; i < item.children.length; i++) walk(item.children[i], pred, out)
        return out
    }
    function all(root, pred) { return walk(root, pred, []) }
    function texts(root) {
        return all(root, function (o) { return o.text !== undefined && o.visible && o.width > 0 })
            .map(function (o) { return String(o.text) })
    }

    function test_helpers() {
        compare(SchedulerUtils.initial("alpha"), "A")
        compare(SchedulerUtils.initial("  #1 plan"), "1")
        compare(SchedulerUtils.initial(""), "#")
        // dark colours are lightened, light ones are left alone
        verify(SchedulerUtils.luminance(SchedulerUtils.readable("#5e6ad2")) >= 0.24)
        verify(SchedulerUtils.luminance(SchedulerUtils.readable("#111111")) >= 0.24)
        compare(SchedulerUtils.readable("#4cb782"), "#4cb782")
    }

    function test_project_cards_show_identity_and_progress() {
        SchedulerData.reset(fixture)
        var list = createTemporaryObject(projectsComp, tc)
        wait(400)
        var t = texts(list)
        verify(t.indexOf("A") >= 0, "initial badge for alpha: " + t)
        verify(t.indexOf("E") >= 0, "initial badge for Empty one")
        verify(t.indexOf("1/2 tasks  ·  50%") >= 0, "done / total shown: " + t)
        verify(t.indexOf("No tasks") >= 0, "empty project says so")
        verify(t.indexOf("1/1 task  ·  100%") >= 0, "singular task label")
        // the frozen project shows a lock, not its initial
        verify(t.indexOf("C") < 0, "frozen project shows no initial")
        var bars = all(list, function (o) { return o.width === 4 && o.radius === 2 && o.height > 40 })
        compare(bars.length, 3, "one accent bar per project")
        var titles = all(list, function (o) { return o.text === "alpha" })
        compare(titles.length, 1)
        verify(titles[0].font.pixelSize >= 15, "bigger title")
    }

    function test_frozen_projects_are_left_out_unless_shown() {
        SchedulerData.reset(fixture)
        var list = createTemporaryObject(projectsHidingComp, tc)
        wait(400)
        var bars = all(list, function (o) { return o.width === 4 && o.radius === 2 && o.height > 40 })
        compare(bars.length, 2, "frozen project is not listed")
        verify(texts(list).indexOf("Cold") < 0, "frozen project name is not shown")
        list.showFrozen = true
        wait(400)
        bars = all(list, function (o) { return o.width === 4 && o.radius === 2 && o.height > 40 })
        compare(bars.length, 3, "frozen project is listed again")
        verify(texts(list).indexOf("Cold") >= 0, "frozen project name is shown")
        list.showFrozen = false
        wait(300)
        bars = all(list, function (o) { return o.width === 4 && o.radius === 2 && o.height > 40 })
        compare(bars.length, 2, "and hidden again")
    }

    function test_only_frozen_projects_hidden_says_so() {
        SchedulerData.reset([fixture[2]])
        var list = createTemporaryObject(projectsHidingComp, tc)
        wait(400)
        verify(list.onlyFrozenHidden)
        verify(texts(list).indexOf("All projects are frozen") >= 0, "explains why the list is empty: " + texts(list))
        list.showFrozen = true
        wait(400)
        verify(!list.onlyFrozenHidden)
        verify(texts(list).indexOf("All projects are frozen") < 0)
    }

    function test_single_click_only_opens_double_click_pins() {
        var b = createTemporaryObject(buttonComp, tc, { x: 20, y: 20 })
        mouseClick(b, 10, 10)
        wait(500)                                   // no delayed second event
        compare(b.clicks, 1)
        compare(b.doubles, 0)
        b.clicks = 0
        mouseDoubleClickSequence(b, 10, 10)
        wait(500)
        compare(b.doubles, 1)
        verify(b.clicks <= 1, "at most the first click of the pair")
    }

    function test_pinned_icon_is_accentuated() {
        var b = createTemporaryObject(buttonComp, tc, { x: 20, y: 20 })
        var before = b.color
        b.pinned = true
        tryCompare(b, "color", Qt.color("#0a84ff"), 1000)
        compare(b.border.width, 1)
        b.pinned = false
        tryVerify(function () { return Qt.colorEqual(b.color, before) }, 1000)
        compare(b.border.width, 0)
    }
}
