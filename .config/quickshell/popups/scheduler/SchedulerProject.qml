import QtQuick
import QtQuick.Shapes
import "SchedulerUtils.js" as SchedulerUtils
import "../../common"

// Project and module detail. The same page renders either a project's direct
// modules/tasks or one module's submodules/tasks; the controller slides in a
// new page for every module so the hierarchy stays navigable.
Item {
    id: root
    clip: true

    property var controller
    property var pageData: ({})

    // Set by the card so only the page actually on screen drives transient
    // notices (old pages stay loaded while they slide away).
    property bool pageActive: false

    readonly property string projectId: pageData && pageData.projectId ? pageData.projectId : ""
    readonly property string moduleId: pageData && pageData.moduleId ? pageData.moduleId : ""
    readonly property bool isModule: moduleId !== ""
    readonly property var project: SchedulerUtils.findProject(SchedulerData.projects, projectId)
    readonly property var moduleMatch: isModule && project ? SchedulerUtils.findModule(project, moduleId) : null
    readonly property var module: moduleMatch ? moduleMatch.module : null
    readonly property var chain: moduleMatch ? moduleMatch.chain : []
    readonly property bool ready: project !== null && (!isModule || module !== null)
    readonly property bool frozen: project ? !!project.frozen : false
    readonly property color tint: isModule
        ? SchedulerUtils.moduleColor(chain, project)
        : (project ? (project.color || SchedulerUtils.COLORS[0]) : Theme.accent)
    readonly property var submodules: isModule
        ? (module ? SchedulerUtils.validList(module.modules) : [])
        : (project ? SchedulerUtils.validList(project.modules) : [])
    readonly property var tasks: isModule
        ? (module ? SchedulerUtils.validList(module.tasks) : [])
        : (project ? SchedulerUtils.validList(project.tasks) : [])
    readonly property bool hasContent: submodules.length > 0 || tasks.length > 0
    // A module page shows the module's description in a box above its list.
    readonly property bool hasDescription: ready && isModule && module !== null
        && String(module.desc || "").trim() !== ""
    readonly property var summary: isModule
        ? SchedulerUtils.moduleSummary(project, module)
        : SchedulerUtils.projectSummary(project || ({}))
    readonly property string targetName: isModule
        ? (module ? module.name : "") : (project ? project.name : "")
    readonly property string dayKey: controller ? controller.selectedDayKey : SchedulerUtils.keyForOffset(0)

    // ---- morph with a timeline block ----
    // Opening a timeline block does not fly a copy of it. The element of this
    // page that stands for the block (a task row, or the summary card of a
    // module or project) is itself lifted into the card's flight layer. It
    // starts at the block's place and size wearing the block's skin, and moves
    // and resizes to its own place while the skin gives way to its own look and
    // its own marks come in. Nothing is created or removed: when it has landed
    // it is put back in its slot. The way back is the same morph run in
    // reverse. The card drives it through `controller.heroM` (0 = the block,
    // 1 = this page).
    property var heroBody: null
    // What the morph is carrying, for the card and the tests.
    property string heroTask: ""
    property bool heroSummary: false

    function mixColor(a, b, k) {
        const c = Qt.color(a), d = Qt.color(b)
        return Qt.rgba(c.r + (d.r - c.r) * k, c.g + (d.g - c.g) * k,
                       c.b + (d.b - c.b) * k, c.a + (d.a - c.a) * k)
    }

    // The element that stands for (kind, ref) on this page, scrolled into view,
    // as { item, body, radius }: `item` is its slot in the layout (where it
    // lands), `body` the thing that moves. null when this page has no such
    // element.
    function heroTarget(kind, ref) {
        if (!ready)
            return null
        if (kind === "project")
            return isModule ? null : { item: summarySlot, body: summaryCard, radius: 16 }
        if (kind === "module")
            return (isModule && moduleId === ref) ? { item: summarySlot, body: summaryCard, radius: 16 } : null
        if (kind !== "task")
            return null
        listColumn.forceLayout()
        for (let i = 0; i < taskRepeater.count; i++) {
            const it = taskRepeater.itemAt(i)
            if (!it || !it.taskData || it.taskData.id !== ref)
                continue
            const top = listColumn.y + it.y
            const view = flick.height
            const maxY = Math.max(0, flick.contentHeight - view)
            const onScreen = top - flick.contentY >= 8 && top + it.height - flick.contentY <= view - 8
            if (!onScreen)
                flick.contentY = Math.max(0, Math.min(maxY, top - (view - it.height) / 2))
            return { item: it, body: it.body, radius: 13 }
        }
        return null
    }

    // Lift the element into `layer` and start it where the block is. `from` and
    // `to` are rectangles in the layer's coordinates, `style` is how the block
    // looks (see SchedulerDayColumn.heroStyle).
    function heroBegin(kind, ref, layer, from, to, style) {
        const t = heroTarget(kind, ref)
        if (!t || !t.body)
            return false
        heroEnd()
        const body = t.body
        if (kind === "task")
            body.measureTitle(style.title)
        body.skinStyle = style
        body.rectFrom = from
        body.rectTo = to
        body.parent = layer
        body.flying = true
        heroBody = body
        if (kind === "task")
            heroTask = ref
        else
            heroSummary = true
        return true
    }

    // Put the element back in its slot. It is already exactly there.
    function heroEnd() {
        const body = heroBody
        heroBody = null
        heroTask = ""
        heroSummary = false
        if (!body)
            return
        body.flying = false
        if (body.home)
            body.parent = body.home
        body.skinStyle = null
    }

    // ---- stable lists ----
    // The data file is read again after every change and hands over brand new
    // objects. A Repeater given the arrays themselves would destroy and rebuild
    // every card each time, and the whole list would blink. These models hold
    // only ids, edited in place, and each card looks its data up by id, so the
    // cards that stay are never touched.
    ListModel { id: moduleIds }
    ListModel { id: taskIds }
    property var moduleCache: ({})
    property var taskCache: ({})

    function moduleById(id) {
        const list = submodules
        for (let i = 0; i < list.length; i++) {
            if (list[i] && String(list[i].id) === id) {
                moduleCache[id] = list[i]
                return list[i]
            }
        }
        return moduleCache[id] || null
    }

    function taskById(id) {
        const list = tasks
        for (let i = 0; i < list.length; i++) {
            if (list[i] && String(list[i].id) === id) {
                taskCache[id] = list[i]
                return list[i]
            }
        }
        return taskCache[id] || null
    }

    function syncLists() {
        SchedulerUtils.syncIdModel(moduleIds, ready ? submodules : [])
        SchedulerUtils.syncIdModel(taskIds, ready ? tasks : [])
        // The held item was removed or moved by someone else.
        if (dragging && itemIndex(dragKind, dragId) < 0)
            cancelDrag()
    }
    onSubmodulesChanged: syncLists()
    onTasksChanged: syncLists()

    // ---- path tree ----
    // Where this page sits: [Projects ->] Project -> Module -> ... [-> Task].
    // Every node above the page is a link; the task is only there when the
    // page was opened from that task's block in the timeline.
    readonly property string focusTaskId: controller && controller.focusTaskId ? controller.focusTaskId : ""
    readonly property var focusTask: {
        if (!ready || focusTaskId === "")
            return null
        for (let i = 0; i < tasks.length; i++)
            if (tasks[i] && tasks[i].id === focusTaskId)
                return tasks[i]
        return null
    }
    readonly property bool fromList: controller
        ? controller.listBelow(projectId, moduleId, controller.pages) : false
    readonly property var pathNodes: {
        if (!ready)
            return []
        const out = []
        if (fromList)
            out.push({ kind: "projects", id: "", name: "Projects", color: String(Theme.accent), done: false })
        out.push({ kind: "project", id: project.id, name: project.name || "Untitled project",
                   color: project.color || SchedulerUtils.COLORS[0], done: false })
        const ch = chain || []
        for (let i = 0; i < ch.length; i++)
            out.push({ kind: "module", id: ch[i].id, name: ch[i].name || "Untitled module",
                       color: SchedulerUtils.moduleColor(ch.slice(0, i + 1), project), done: false })
        if (focusTask)
            out.push({ kind: "task", id: focusTask.id, name: focusTask.name || "Untitled task",
                       color: String(tint), done: focusTask.status === "done" })
        return out
    }
    // A lone project name says nothing the title does not, so no tree then.
    readonly property bool showPath: ready && pathNodes.length > 1
    readonly property real pathWidth: width - 28
    readonly property real pathHeight: showPath ? 16 + pathNodes.length * 26 : 0
    // Room the tree takes above the summary card.
    readonly property real treeBlock: showPath ? pathHeight + 8 : 0

    property string flashId: ""
    property real flashAmt: 0

    function scrollTo(y) {
        scrollAnim.stop()
        scrollAnim.from = flick.contentY
        scrollAnim.to = y
        scrollAnim.restart()
    }

    // Bring a task row into view and ring it once.
    function flashTask(id) {
        listColumn.forceLayout()
        for (let i = 0; i < taskRepeater.count; i++) {
            const it = taskRepeater.itemAt(i)
            if (!it || !it.taskData || it.taskData.id !== id)
                continue
            const top = listColumn.y + it.y
            const maxY = Math.max(0, flick.contentHeight - flick.height)
            const onScreen = top - flick.contentY >= 8 && top + it.height - flick.contentY <= flick.height - 8
            if (!onScreen)
                scrollTo(Math.max(0, Math.min(maxY, top - (flick.height - it.height) / 2)))
            break
        }
        flashId = id
        flashAnim.restart()
    }

    // A click on a node of the tree.
    function pathActivate(node, index) {
        if (!node)
            return
        if (node.kind === "task") {
            flashTask(node.id)
            return
        }
        const pageIndex = focusTask ? pathNodes.length - 2 : pathNodes.length - 1
        if (index >= pageIndex) {
            scrollTo(0)
            return
        }
        if (!controller)
            return
        if (node.kind === "projects")
            controller.goToPath("projects", "", "")
        else if (node.kind === "project")
            controller.goToPath("project", projectId, "")
        else
            controller.goToPath("module", projectId, node.id)
    }

    NumberAnimation {
        id: scrollAnim
        target: flick
        property: "contentY"
        duration: 280
        easing.type: Easing.OutCubic
    }

    SequentialAnimation {
        id: flashAnim
        PauseAnimation { duration: 85 }
        NumberAnimation { target: root; property: "flashAmt"; to: 1; duration: 155; easing.type: Easing.OutCubic }
        PauseAnimation { duration: 125 }
        NumberAnimation { target: root; property: "flashAmt"; to: 0; duration: 335; easing.type: Easing.InOutSine }
    }

    property string composerMode: ""
    property int composerDuration: 60
    property bool composerSubmitting: false
    readonly property bool composerOpen: composerMode !== ""
    readonly property bool composerTyping: composerOpen && (composerName.activeFocus || composerDurationChips.typing)

    readonly property var durationChoices: [
        { value: 30, label: "30m" },
        { value: 60, label: "1h" },
        { value: 90, label: "1.5h" },
        { value: 120, label: "2h" }
    ]

    // ---- selection mode ----
    // `selection` maps an id to its kind ("task" or "module"). It is always
    // replaced, never mutated, so bindings see every change.
    property bool selecting: false
    property var selection: ({})
    readonly property int selectionCount: Object.keys(selection).length
    readonly property bool canMutate: ready && !frozen
    readonly property bool allSelected: selectionCount > 0
        && selectionCount === submodules.length + tasks.length

    function isSelected(id) {
        return selection[id] !== undefined
    }

    function toggleSelected(kind, id) {
        const next = Object.assign({}, selection)
        if (next[id] !== undefined)
            delete next[id]
        else
            next[id] = kind
        selection = next
    }

    function enterSelection(kind, id) {
        if (!canMutate)
            return
        closeComposer()
        const next = ({})
        if (id)
            next[id] = kind
        selection = next
        selecting = true
    }

    // ---- grab and relocate ----
    // Right-click an item and choose Select to make it grabbable. Then drag it
    // by its row or grip and drop it in a gap to
    // reorder it, on a module card to move it inside, or on one of the parent
    // chips (module pages) to move it out. The gap index is the combined child
    // index (modules first, then tasks) that `move-item` expects.
    property string dragKind: ""
    property string dragId: ""
    property string dragName: ""
    property real dragPointerY: 0
    property int dropIndex: -1
    property real dragPointerX: 0
    // Set while the held item is over another parent: { kind, id, name }.
    property var dropDest: null
    readonly property bool dragging: dragId !== ""
    // Only the one item picked through right-click -> Select can be grabbed.
    readonly property bool canDrag: canMutate && selecting && selectionCount === 1
        && !composerOpen && !heroBody
    function canDragItem(id) {
        return canDrag && isSelected(id)
    }
    onCanDragChanged: if (!canDrag && dragging) cancelDrag()
    // A drag left behind by a closed or swapped page would keep its timer going.
    onVisibleChanged: if (!visible && dragging) cancelDrag()
    // The card asks the owner of a drag to cancel it on Escape.
    onDraggingChanged: if (controller) controller.dragOwner = dragging ? root : null

    // Where a module page can send an item: the project, then each module
    // above this one.
    readonly property var moveTargets: {
        if (!ready || !isModule)
            return []
        const out = [{ kind: "project", id: projectId, name: project.name || "Untitled project" }]
        for (let i = 0; i < chain.length - 1; i++)
            out.push({ kind: "module", id: chain[i].id, name: chain[i].name || "Untitled module" })
        return out
    }

    function itemIndex(kind, id) {
        const list = kind === "module" ? submodules : tasks
        for (let i = 0; i < list.length; i++) {
            if (list[i] && String(list[i].id) === id)
                return kind === "module" ? i : submodules.length + i
        }
        return -1
    }

    // Which gap between the cards the pointer is over, in combined child order.
    // A module can only land among the modules, a task only among the tasks, so
    // the gap is clamped to that section and the insertion line matches the
    // position the helper will actually use.
    function dropIndexAtY(yInColumn, kind) {
        for (let i = 0; i < moduleRepeater.count; i++) {
            const it = moduleRepeater.itemAt(i)
            if (it && yInColumn < it.y + it.height / 2)
                return clampDrop(i, kind)
        }
        for (let i = 0; i < taskRepeater.count; i++) {
            const it = taskRepeater.itemAt(i)
            if (it && yInColumn < it.y + it.height / 2)
                return clampDrop(moduleRepeater.count + i, kind)
        }
        return clampDrop(moduleRepeater.count + taskRepeater.count, kind)
    }

    function clampDrop(idx, kind) {
        const mCount = moduleRepeater.count
        if (kind === "module")
            return Math.min(idx, mCount)
        if (kind === "task")
            return Math.max(idx, mCount)
        return idx
    }

    // Where to draw the insertion line, in `flick`'s viewport coordinates.
    function dropLineY(idx) {
        const mCount = moduleRepeater.count
        const tCount = taskRepeater.count
        let yc = null
        if (idx < mCount) {
            const it = moduleRepeater.itemAt(idx)
            if (it)
                yc = it.y - 3
        } else if (idx === mCount) {
            if (tCount > 0) {
                const it = taskRepeater.itemAt(0)
                if (it)
                    yc = it.y - 3
            } else if (mCount > 0) {
                const it = moduleRepeater.itemAt(mCount - 1)
                if (it)
                    yc = it.y + it.height + 3
            }
        } else {
            const ti = idx - mCount
            if (ti < tCount) {
                const it = taskRepeater.itemAt(ti)
                if (it)
                    yc = it.y - 3
            } else if (tCount > 0) {
                const it = taskRepeater.itemAt(tCount - 1)
                if (it)
                    yc = it.y + it.height + 3
            } else if (mCount > 0) {
                const it = moduleRepeater.itemAt(mCount - 1)
                if (it)
                    yc = it.y + it.height + 3
            }
        }
        if (yc === null)
            yc = descBox.height + 20
        return flick.y + listColumn.y + yc - flick.contentY
    }

    // Works out what releasing now would do: move into a module (dropDest),
    // or land in a gap (dropIndex).
    function aimAt(yInColumn) {
        const rows = []
        for (let i = 0; i < moduleRepeater.count; i++) {
            const it = moduleRepeater.itemAt(i)
            if (it)
                rows.push({ id: it.rid, y: it.y, height: it.height })
        }
        const into = SchedulerUtils.dropIntoModule(rows, yInColumn, dragKind, dragId)
        const module = into !== "" ? moduleById(into) : null
        if (module) {
            setDest({ kind: "module", id: into, name: module.name || "Untitled module" })
            dropIndex = -1
        } else {
            setDest(null)
            dropIndex = dropIndexAtY(yInColumn, dragKind)
        }
    }

    // Only assigned on a real change: the drag timer aims many times a second.
    function setDest(dest) {
        if ((dest ? dest.id : "") !== (dropDest ? dropDest.id : ""))
            dropDest = dest
    }

    function chipAt(x, y) {
        for (let i = 0; i < chipRepeater.count; i++) {
            const chip = chipRepeater.itemAt(i)
            if (chip && chip.contains(chip.mapFromItem(root, x, y)))
                return moveTargets[i]
        }
        return null
    }

    function beginDrag(kind, id, name, yInColumn, pointerY) {
        if (!canDragItem(id))
            return
        dragKind = kind
        dragId = id
        dragName = name
        dragPointerY = pointerY
        dragPointerX = root.width / 2
        flick.interactive = false
        aimAt(yInColumn)
    }

    function moveDrag(yInColumn, pointerY, pointerX) {
        if (!dragging)
            return
        dragPointerY = pointerY
        if (pointerX !== undefined)
            dragPointerX = pointerX
        const chip = chipAt(dragPointerX, dragPointerY)
        // Off the popup, or up on the header: releasing there changes nothing.
        if (chip || dragPointerX < 0 || dragPointerX > root.width
                || dragPointerY > root.height || dragPointerY < flick.y - 6) {
            setDest(chip)
            dropIndex = -1
            return
        }
        // Edge scrolling while a row is held near the top or bottom.
        const top = flick.y + 34
        const bottom = flick.y + flick.height - 34
        if (dragPointerY < top)
            flick.contentY = Math.max(0, flick.contentY - (top - dragPointerY) / 3)
        else if (dragPointerY > bottom)
            flick.contentY = Math.min(Math.max(0, flick.contentHeight - flick.height),
                                      flick.contentY + (dragPointerY - bottom) / 3)
        aimAt(dragPointerY - flick.y + flick.contentY - listColumn.y)
    }

    function commitDrag() {
        if (!dragging)
            return
        const kind = dragKind, id = dragId, name = dragName
        const idx = dropIndex, dest = dropDest
        const from = itemIndex(kind, id)
        cancelDrag()
        const moves = from >= 0
            && (dest !== null || (idx >= 0 && !SchedulerUtils.isSamePlace(from, idx)))
        if (!moves)
            return
        // One Select, one move.
        exitSelection()
        const done = ok => {
            if (!ok)
                SchedulerData.announce("Could not move that item")
            else if (dest)
                SchedulerData.announce("Moved " + name + " to " + dest.name + "  \u00b7  Ctrl+Z to undo")
        }
        if (dest)
            // Past the end, so the helper appends it there.
            SchedulerData.moveItem(kind, id, dest.kind, dest.id, 999999, done)
        else
            SchedulerData.moveItem(kind, id, isModule ? "module" : "project",
                                   isModule ? moduleId : projectId, idx, done)
    }

    function cancelDrag() {
        dragKind = ""
        dragId = ""
        dropIndex = -1
        dropDest = null
        dragScroll.stop()
        flick.interactive = true
    }

    Timer {
        id: dragScroll
        interval: 45
        repeat: true
        running: root.dragging
        onTriggered: root.moveDrag(0, root.dragPointerY)
    }

    // Presses on a row or its grip. Moving past `slop` lifts the item; a
    // press that stays put is an ordinary click, reported by `tapped`.
    component LiftArea: MouseArea {
        id: lift
        property string kind: ""
        property string itemId: ""
        property string itemName: ""
        property real slop: 8
        property point origin: Qt.point(0, 0)
        property bool lifting: false
        property bool moved: false
        signal tapped(var mouse)

        // Disabling the area that holds the pointer would drop the drag.
        enabled: !root.dragging || lifting
        preventStealing: root.canDragItem(itemId)
        onPressed: mouse => {
            moved = false
            lifting = mouse.button === Qt.LeftButton && root.canDragItem(itemId)
            origin = Qt.point(mouse.x, mouse.y)
        }
        onPositionChanged: mouse => {
            if (!lifting)
                return
            const inColumn = lift.mapToItem(listColumn, mouse.x, mouse.y)
            const inPage = lift.mapToItem(root, mouse.x, mouse.y)
            if (!moved) {
                if (Math.hypot(mouse.x - origin.x, mouse.y - origin.y) < slop)
                    return
                moved = true
                root.beginDrag(kind, itemId, itemName, inColumn.y, inPage.y)
            }
            // Does nothing once the drag was cancelled with Escape.
            root.moveDrag(inColumn.y, inPage.y, inPage.x)
        }
        onReleased: {
            lifting = false
            if (root.dragging && root.dragId === itemId)
                root.commitDrag()
        }
        onCanceled: {
            lifting = false
            if (root.dragging && root.dragId === itemId)
                root.cancelDrag()
        }
        onClicked: mouse => {
            if (!moved)
                lift.tapped(mouse)
        }
    }

    // The grip on the selected row: it shows the row can be picked up, and
    // lifts it with less travel than the row itself.
    component DragGrip: Item {
        id: grip
        objectName: "rowGrip"
        property string kind: ""
        property string itemId: ""
        property string itemName: ""
        property bool cardHovered: false
        property bool blocked: false
        readonly property bool shown: root.canDragItem(itemId) && !blocked
        readonly property bool lifted: root.dragging && root.dragId === grip.itemId

        width: 24
        height: 24
        visible: shown
        opacity: lifted || gripArea.containsMouse ? 1 : 0.7
        Behavior on opacity { NumberAnimation { duration: 120 } }

        Rectangle {
            anchors.fill: parent
            radius: 7
            color: gripArea.containsMouse ? Theme.alpha(Theme.text, 0.12) : "transparent"
        }
        Icon {
            anchors.centerIn: parent
            name: "grip"
            size: 13
            color: gripArea.containsMouse ? Theme.text : Theme.textMuted
        }
        LiftArea {
            id: gripArea
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: root.dragging ? Qt.ClosedHandCursor : Qt.OpenHandCursor
            kind: grip.kind
            itemId: grip.itemId
            itemName: grip.itemName
            slop: 4
        }
    }

    function exitSelection() {
        selecting = false
        selection = ({})
    }

    function selectAll() {
        const next = ({})
        for (let i = 0; i < submodules.length; i++)
            if (submodules[i] && submodules[i].id)
                next[submodules[i].id] = "module"
        for (let j = 0; j < tasks.length; j++)
            if (tasks[j] && tasks[j].id)
                next[tasks[j].id] = "task"
        selection = next
    }

    function selectionTargets() {
        const out = []
        const ids = Object.keys(selection)
        for (let i = 0; i < ids.length; i++)
            out.push(SchedulerData.target(selection[ids[i]], ids[i]))
        return out
    }

    // Items can vanish under the selection (removed here or in Scheduler).
    function pruneSelection() {
        if (!selecting)
            return
        const alive = ({})
        for (let i = 0; i < submodules.length; i++)
            if (submodules[i])
                alive[submodules[i].id] = true
        for (let j = 0; j < tasks.length; j++)
            if (tasks[j])
                alive[tasks[j].id] = true
        const next = ({})
        const ids = Object.keys(selection)
        let changed = false
        for (let k = 0; k < ids.length; k++) {
            if (alive[ids[k]])
                next[ids[k]] = selection[ids[k]]
            else
                changed = true
        }
        if (changed)
            selection = next
    }

    function syncSelection() {
        if (!controller)
            return
        if (selecting) {
            controller.selectionOwner = root
            controller.selectionCount = selectionCount
        } else if (controller.selectionOwner === root) {
            controller.selectionOwner = null
            controller.selectionCount = 0
        }
    }

    onSelectingChanged: syncSelection()
    onSelectionCountChanged: if (selecting && controller) controller.selectionCount = selectionCount
    onPageActiveChanged: if (!pageActive && selecting) exitSelection()

    function applyBulkStatus(status) {
        if (selectionCount === 0)
            return
        SchedulerData.bulkSetStatus(status, selectionTargets(), ok => {
            if (ok)
                root.exitSelection()
        })
    }

    function removeSelection() {
        if (selectionCount === 0)
            return
        SchedulerData.removeItems(selectionTargets(), ok => {
            if (ok)
                root.exitSelection()
        })
    }

    // ---- item menu (right-click) ----

    // "todo" / "doing" / "done" when every task agrees, otherwise "".
    function uniformStatus(kind, data) {
        const list = kind === "task" ? [data] : SchedulerUtils.moduleTasks(data)
        if (list.length === 0)
            return ""
        const first = list[0].status || "todo"
        for (let i = 1; i < list.length; i++)
            if ((list[i].status || "todo") !== first)
                return ""
        return first
    }

    function openEdit(kind, data) {
        if (!data)
            return
        editSheet.openFor(kind, data.id, data.name, data.desc,
            kind === "task" ? Number(data.duration) : 0,
            kind === "project" ? (data.color || SchedulerUtils.COLORS[0]) : "")
    }

    // `card` is the row that was clicked: it is the position source for the
    // menu and owns the confirmed remove control (armRemove()).
    function openItemMenu(kind, data, card, x, y) {
        if (!controller || !ready || !data || selecting)
            return
        if (frozen) {
            SchedulerData.actionError = "Frozen projects are read-only"
            return
        }
        const current = uniformStatus(kind, data)
        const statuses = []
        for (let i = 0; i < SchedulerUtils.STATUS.length; i++)
            statuses.push({
                id: "status:" + SchedulerUtils.STATUS[i][0],
                label: SchedulerUtils.STATUS[i][1],
                checked: current === SchedulerUtils.STATUS[i][0]
            })
        const hasTasks = kind === "task" || SchedulerUtils.moduleTasks(data).length > 0
        const items = [
            { id: "update", label: "Update", icon: "edit" },
            { id: "status", label: "Change status", icon: "list", submenu: statuses, enabled: hasTasks },
            { separator: true },
            { id: "toTimeline", label: "Add to timeline", icon: "timeline" },
            { id: "toDayBox", label: "Add to day storage", icon: "daybox" },
            { separator: true },
            { id: "select", label: "Select", icon: "checksquare" },
            { separator: true },
            { id: "remove", label: "Remove", icon: "trash", danger: true }
        ]
        controller.openMenu(card, x, y, items, id => {
            if (id === "toTimeline")
                root.chooseDay("timeline", kind, data)
            else if (id === "toDayBox")
                root.chooseDay("storage", kind, data)
            else if (id === "update")
                root.openEdit(kind, data)
            else if (id === "select")
                root.enterSelection(kind, data.id)
            else if (id === "remove")
                card.armRemove()
            else if (id.indexOf("status:") === 0)
                SchedulerData.setStatus(kind, data.id, id.substring(7))
        })
    }

    // ---- add to the timeline / to the day's storage ----
    // Both ask for the day first: the day sheet opens (marking the day the
    // timeline is showing) and the tap on a day does the adding.

    function targetDayKey() {
        return controller && controller.selectedDayKey
            ? controller.selectedDayKey : SchedulerUtils.keyForOffset(0)
    }

    function dayHint(key) {
        const offset = SchedulerUtils.offsetForKey(key)
        if (offset === null)
            return ""
        if (offset === 0)
            return "Today"
        if (offset === 1)
            return "Tomorrow"
        if (offset === -1)
            return "Yesterday"
        return SchedulerUtils.dateSubLabel(offset)
    }

    // mode: "timeline" or "storage".
    function chooseDay(mode, kind, data) {
        if (!data || !controller || !controller.pickTargetDay)
            return
        controller.pickTargetDay({
            mode: mode,
            kind: kind,
            name: data.name || "",
            selectedKey: targetDayKey()
        }, key => {
            if (mode === "storage")
                root.addToDayBox(key, kind, data)
            else
                root.addToTimeline(key, kind, data)
        })
    }

    function addToDayBox(day, kind, data) {
        if (!data)
            return
        const hint = dayHint(day)
        SchedulerData.boxAdd(day, kind, data.id, result => {
            if (result && result.ok)
                SchedulerData.announce(result.duplicate
                    ? "Already stored for " + hint
                    : "Stored for " + hint)
        })
    }

    // At the first free half hour of `day`: from now on today, from 09:00 on
    // other days, around existing blocks and the sleep hours.
    function addToTimeline(day, kind, data) {
        if (!data)
            return
        const dur = SchedulerUtils.blockDuration(kind, data)
        const now = new Date()
        const from = SchedulerUtils.offsetForKey(day) === 0
            ? now.getHours() * 60 + now.getMinutes() : 540
        const start = SchedulerUtils.nextFreeStart(SchedulerData.sched, day, dur, from, SchedulerData.sleep, 30)
        const hint = dayHint(day)
        SchedulerData.scheduleItem(day, kind, data.id, start, dur, result => {
            if (result && result.ok)
                SchedulerData.announce("On the timeline  \u00b7  " + hint + " " + SchedulerUtils.timeLabel(start))
        })
    }

    function resetView() {
        cancelDrag()
        flick.contentY = 0
        composerMode = ""
        composerSubmitting = false
        exitSelection()
        editSheet.close()
        syncTyping()
    }

    function syncTyping() {
        if (controller)
            controller.inputFocused = composerTyping
    }

    function openComposer(mode) {
        SchedulerData.actionError = ""
        if (composerMode === mode) {
            closeComposer()
            return
        }
        composerMode = mode
        composerDuration = 60
        composerName.text = ""
        composerSubmitting = false
        composerFocusTimer.restart()
    }

    function closeComposer() {
        composerMode = ""
        composerSubmitting = false
        composerName.focus = false
        SchedulerData.actionError = ""
        if (controller)
            controller.inputFocused = false
    }

    function submitComposer() {
        const name = composerName.text.trim()
        if (name === "" || composerSubmitting || !ready || frozen)
            return
        composerSubmitting = true
        if (composerMode === "task") {
            SchedulerData.addTask(projectId, moduleId, name, "", composerDuration, function (id) {
                root.composerSubmitting = false
                if (id !== "") {
                    composerName.text = ""
                    root.closeComposer()
                    root.scrollToEnd()
                }
            })
        } else if (composerMode === "module") {
            SchedulerData.addModule(projectId, moduleId, name, "", "", function (id) {
                root.composerSubmitting = false
                if (id !== "") {
                    composerName.text = ""
                    root.closeComposer()
                    root.scrollToEnd()
                }
            })
        }
    }

    function scrollToEnd() {
        Qt.callLater(() => {
            const maxY = Math.max(0, flick.contentHeight - flick.height)
            scrollEndAnim.stop()
            scrollEndAnim.from = flick.contentY
            scrollEndAnim.to = maxY
            scrollEndAnim.start()
        })
    }

    property bool primed: false
    // A page gets its pageData after it is created, so the lists are filled
    // again whenever the page becomes ready or is pointed at other data.
    // Without this a module page could settle with an empty list of
    // submodules and tasks: syncLists leaves the lists empty while the page is
    // not ready, and nothing else asked for them again.
    onPageDataChanged: {
        resetView()
        Qt.callLater(() => root.syncLists())
    }
    onReadyChanged: {
        if (!ready) {
            resetView()
        } else {
            syncLists()
            if (!primed)
                Qt.callLater(() => { root.primed = true })
        }
    }
    Component.onCompleted: {
        syncLists()
        syncTyping()
        if (ready)
            primed = true
    }
    Component.onDestruction: {
        if (controller && controller.dragOwner === root)
            controller.dragOwner = null
        if (controller && controller.inputFocused)
            controller.inputFocused = false
        if (controller && controller.selectionOwner === root) {
            controller.selectionOwner = null
            controller.selectionCount = 0
        }
    }

    Connections {
        target: SchedulerData
        function onProjectsChanged() { root.pruneSelection() }
    }

    Timer {
        id: composerFocusTimer
        interval: 120
        onTriggered: {
            if (root.composerOpen) {
                composerName.forceActiveFocus()
                root.syncTyping()
            }
        }
    }

    NumberAnimation {
        id: scrollEndAnim
        target: flick
        property: "contentY"
        duration: 320
        easing.type: Easing.OutCubic
    }

    // ---- inline row components ----

    component SectionHeader: Item {
        id: section
        property string label: ""
        property int count: 0
        implicitHeight: 24

        Row {
            anchors { left: parent.left; leftMargin: 3; verticalCenter: parent.verticalCenter }
            spacing: 7

            Text {
                font.hintingPreference: Font.PreferDefaultHinting
                renderType: Text.NativeRendering
                anchors.verticalCenter: parent.verticalCenter
                text: section.label
                color: Theme.textMuted
                font.family: Theme.font
                font.pixelSize: 10 * Theme.fontScale
                font.weight: Font.DemiBold
                font.letterSpacing: 1.0
            }
            Rectangle {
                anchors.verticalCenter: parent.verticalCenter
                visible: section.count > 0
                width: sectionCount.implicitWidth + 12
                height: 17
                radius: 8.5
                color: Theme.alpha(Theme.text, 0.075)
                Text {
                    font.hintingPreference: Font.PreferDefaultHinting
                    renderType: Text.NativeRendering
                    id: sectionCount
                    anchors.centerIn: parent
                    text: section.count
                    color: Theme.textMuted
                    font.family: Theme.font
                    font.pixelSize: 9 * Theme.fontScale
                    font.weight: Font.DemiBold
                }
            }
        }
    }

    component PriorityBars: Row {
        id: bars
        property int pri: 0
        visible: pri > 0
        spacing: 2
        width: 4 * 2.4 + 3 * 2
        height: 12

        Repeater {
            model: 4
            delegate: Rectangle {
                required property int index
                width: 2.4
                height: 4 + index * 2.3
                radius: 1.2
                y: 12 - height
                color: index < bars.pri
                    ? (bars.pri >= 4 ? Theme.critical
                        : bars.pri === 3 ? "#FF9F0A"
                        : bars.pri === 2 ? Theme.warning : Theme.textMuted)
                    : Theme.alpha(Theme.text, 0.16)
            }
        }
    }

    component ModuleCard: Rectangle {
        id: modCard
        property var moduleData: null
        property var projectData: null

        readonly property var stats: SchedulerUtils.moduleSummary(modCard.projectData, modCard.moduleData)
        readonly property var modChain: {
            if (!modCard.projectData || !modCard.moduleData)
                return []
            const hit = SchedulerUtils.findModule(modCard.projectData, modCard.moduleData.id)
            return hit ? hit.chain : []
        }
        readonly property color modColor: SchedulerUtils.moduleColor(modCard.modChain, modCard.projectData)
        readonly property bool hovered: modHover.hovered
        readonly property bool scheduled: SchedulerUtils.isScheduled(
            SchedulerData.sched, root.dayKey, "module", modCard.moduleData.id) !== null
        readonly property bool complete: stats.total > 0 && stats.done === stats.total
        readonly property bool picked: !!(root.selecting && modCard.moduleData
            && root.isSelected(modCard.moduleData.id))
        property bool removing: false

        readonly property bool targeted: !!(root.dropDest && root.dropDest.id === modCard.rid)

        function armRemove() { modDelete.arm(true) }

        width: parent ? parent.width : 0
        // Title and progress only: the description is shown on the module's
        // own page, so more modules fit in the list.
        height: 48
        radius: 12
        color: targeted ? SchedulerUtils.colorAlpha(modColor, 0.24)
            : picked ? SchedulerUtils.colorAlpha(modColor, 0.16)
            : hovered ? Theme.surfaceHover : Theme.surface
        border.width: targeted ? 2 : 1
        border.color: targeted ? modColor
            : picked ? SchedulerUtils.colorAlpha(modColor, 0.7)
            : hovered ? SchedulerUtils.colorAlpha(modColor, 0.45) : Theme.alpha(Theme.text, 0.06)
        opacity: removing ? 0 : (root.dragging && root.dragKind === "module"
            && root.dragId === modCard.rid ? 0.45 : 1)
        scale: removing ? 0.96 : 1
        enabled: !removing

        Behavior on opacity { NumberAnimation { duration: 180 } }
        Behavior on scale { NumberAnimation { duration: 180; easing.type: Easing.OutCubic } }

        Behavior on color { ColorAnimation { duration: 130 } }
        Behavior on border.color { ColorAnimation { duration: 150 } }

        // Scheduled highlight rail.
        Rectangle {
            anchors { left: parent.left; leftMargin: 1; verticalCenter: parent.verticalCenter }
            width: 2
            height: parent.height - 24
            radius: 1
            color: Theme.accent
            opacity: modCard.scheduled ? 1 : 0
            Behavior on opacity { NumberAnimation { duration: 180 } }
        }

        Rectangle {
            id: modIcon
            x: 10
            anchors.verticalCenter: parent.verticalCenter
            width: 30; height: 30; radius: 9
            color: SchedulerUtils.colorAlpha(modCard.modColor, modCard.complete ? 0.28 : 0.15)
            border.width: 1
            border.color: SchedulerUtils.colorAlpha(modCard.modColor, 0.28)
            Icon {
                anchors.centerIn: parent
                name: modCard.targeted ? "folderplus" : modCard.complete ? "check" : "folder"
                size: 14
                strokeWidth: 2
                color: SchedulerUtils.lighten(modCard.modColor, 0.24)
            }
        }

        Item {
            anchors {
                left: modIcon.right; leftMargin: 10
                right: modArrow.left; rightMargin: 8
                top: parent.top; bottom: parent.bottom
            }

            Row {
                id: modTitleRow
                anchors { left: parent.left; right: parent.right; top: parent.top; topMargin: 8 }
                spacing: 6
                Text {
                    font.hintingPreference: Font.PreferDefaultHinting
                    renderType: Text.NativeRendering
                    width: parent.width - (modScheduledDot.visible ? modScheduledDot.width + 6 : 0)
                    text: modCard.moduleData.name || "Untitled module"
                    color: Theme.text
                    font.family: Theme.font
                    font.pixelSize: 12 * Theme.fontScale
                    font.weight: Font.DemiBold
                    elide: Text.ElideRight
                }
                Rectangle {
                    id: modScheduledDot
                    visible: modCard.scheduled
                    anchors.verticalCenter: parent.verticalCenter
                    width: 6; height: 6; radius: 3
                    color: Theme.accent
                }
            }

            Rectangle {
                id: modProgressTrack
                anchors { left: parent.left; right: modCount.left; rightMargin: 8; bottom: parent.bottom; bottomMargin: 10 }
                height: 3
                radius: 1.5
                color: Theme.alpha(Theme.text, 0.085)

                Rectangle {
                    height: parent.height
                    radius: 1.5
                    width: parent.width * modCard.stats.pct / 100
                    color: modCard.modColor
                    Behavior on width { NumberAnimation { duration: 380; easing.type: Easing.OutCubic } }
                }
            }
            Text {
                font.hintingPreference: Font.PreferDefaultHinting
                renderType: Text.NativeRendering
                id: modCount
                anchors { right: parent.right; bottom: parent.bottom; bottomMargin: 5 }
                width: 46
                horizontalAlignment: Text.AlignRight
                text: modCard.stats.done + "/" + modCard.stats.total
                color: Theme.textMuted
                font.family: Theme.font
                font.pixelSize: 9 * Theme.fontScale
            }
        }

        Icon {
            id: modArrow
            anchors.verticalCenter: parent.verticalCenter
            name: "chevronright"
            size: 13
            strokeWidth: 2.2
            opacity: root.selecting || modDelete.visible || modGrip.visible ? 0 : 1
            color: modCard.hovered ? Theme.text : Theme.alpha(Theme.text, 0.28)
            x: parent.width - width - 11 + (modCard.hovered ? 2 : 0)
            Behavior on x { NumberAnimation { duration: 160; easing.type: Easing.OutCubic } }
            Behavior on color { ColorAnimation { duration: 140 } }
            Behavior on opacity { NumberAnimation { duration: 140 } }
        }

        // Selection checkbox, in the chevron's place.
        Rectangle {
            anchors { right: parent.right; rightMargin: 10; verticalCenter: parent.verticalCenter }
            width: 20; height: 20; radius: 6
            opacity: root.selecting ? 1 : 0
            visible: opacity > 0.01
            color: modCard.picked ? modCard.modColor : SchedulerUtils.colorAlpha(modCard.modColor, 0)
            border.width: modCard.picked ? 0 : 1.5
            border.color: Theme.alpha(Theme.text, 0.4)
            Behavior on opacity { NumberAnimation { duration: 140 } }
            Behavior on color { ColorAnimation { duration: 120 } }
            Icon {
                anchors.centerIn: parent
                visible: modCard.picked
                name: "check"
                size: 12
                strokeWidth: 2.6
                color: "#FFFFFF"
            }
        }

        DragGrip {
            id: modGrip
            anchors { right: parent.right; rightMargin: 38; verticalCenter: parent.verticalCenter }
            z: 12
            kind: "module"
            itemId: modCard.moduleData ? modCard.moduleData.id : ""
            itemName: modCard.moduleData ? (modCard.moduleData.name || "Untitled module") : ""
            cardHovered: modCard.hovered
            blocked: modDelete.armed
        }

        HoverHandler { id: modHover }
        LiftArea {
            anchors.fill: parent
            acceptedButtons: Qt.LeftButton | Qt.RightButton
            cursorShape: root.dragging ? Qt.ClosedHandCursor
                : root.canDragItem(itemId) ? Qt.OpenHandCursor : Qt.PointingHandCursor
            kind: "module"
            itemId: modCard.moduleData ? modCard.moduleData.id : ""
            itemName: modCard.moduleData ? (modCard.moduleData.name || "Untitled module") : ""
            onTapped: mouse => {
                if (!modCard.moduleData)
                    return
                if (mouse.button === Qt.RightButton) {
                    root.openItemMenu("module", modCard.moduleData, modCard, mouse.x, mouse.y)
                } else if (root.selecting) {
                    root.toggleSelected("module", modCard.moduleData.id)
                } else if (root.controller) {
                    root.controller.openModule(root.projectId, modCard.moduleData.id)
                }
            }
        }

        // The only way to remove a module: a trash icon that asks first.
        SchedulerDeleteButton {
            id: modDelete
            anchors { right: parent.right; verticalCenter: parent.verticalCenter; rightMargin: 9 }
            size: 22
            label: "Remove"
            visible: root.canMutate && !root.selecting && (modCard.hovered || armed)
            onConfirmed: {
                modCard.removing = true
                SchedulerData.removeItems([SchedulerData.target("module", modCard.moduleData.id)], ok => {
                    if (!ok)
                        modCard.removing = false
                })
            }
        }
    }

    // The part of an element that moves in the block morph (see heroBegin):
    // a box that sits in its slot, and in flight is positioned and sized from
    // the block's rectangle to its own by `m`.
    component MorphBox: Item {
        id: mb
        property Item home: null
        property bool flying: false
        property real m: 1
        property rect rectFrom: Qt.rect(0, 0, 0, 0)
        property rect rectTo: Qt.rect(0, 0, 0, 0)
        property var skinStyle: null
        property real restRadius: 13
        property real restOpacity: 1

        readonly property real radiusNow: flying && skinStyle
            ? skinStyle.radius + (restRadius - skinStyle.radius) * m : restRadius
        // How much of its own box shows (the rest of the box is the block's),
        // how much of the block's words and marks, and of its own marks.
        readonly property real ownBox: flying ? SchedulerUtils.smoothRamp(m, 0, 0.5) : 1
        readonly property real blockWords: flying ? 1 - SchedulerUtils.smoothRamp(m, 0, 0.3) : 0
        readonly property real chrome: flying ? SchedulerUtils.smoothRamp(m, 0.42, 0.9) : 1

        Binding on m {
            when: mb.flying
            value: root.controller ? root.controller.heroM : 1
        }

        // In flight the box lands on whole pixels every frame. The words inside
        // it are drawn with the platform's glyph hinting; moved by fractions of
        // a pixel they swim and shimmer, on whole pixels they stay crisp.
        x: flying ? Math.round(rectFrom.x + (rectTo.x - rectFrom.x) * m) : 0
        y: flying ? Math.round(rectFrom.y + (rectTo.y - rectFrom.y) * m) : 0
        width: flying ? Math.round(rectFrom.width + (rectTo.width - rectFrom.width) * m) : (home ? home.width : 0)
        height: flying ? Math.round(rectFrom.height + (rectTo.height - rectFrom.height) * m) : (home ? home.height : 0)
        opacity: flying
            ? (skinStyle ? skinStyle.opacity : 1) + (restOpacity - (skinStyle ? skinStyle.opacity : 1)) * m
            : restOpacity
        Behavior on opacity { enabled: !mb.flying; NumberAnimation { duration: 180 } }
    }

    component TaskCard: Item {
        id: taskCard
        property var taskData: null

        // The two lines of text and the moving box, for the block morph.
        readonly property Item titleItem: taskTitleText
        readonly property Item subItem: taskSubText
        readonly property Item body: taskBody
        readonly property real taskTopInset: 10

        readonly property bool hovered: taskHover.hovered
        readonly property bool done: taskData && taskData.status === "done"
        readonly property bool doing: taskData && taskData.status === "doing"
        readonly property var due: SchedulerUtils.taskDueLabel(taskData || ({}))
        readonly property int pri: taskData && isFinite(Number(taskData.pri)) ? Number(taskData.pri) : 0
        readonly property bool scheduled: taskData
            ? SchedulerUtils.isScheduled(SchedulerData.sched, root.dayKey, "task", taskData.id) !== null
            : false
        readonly property bool picked: !!(root.selecting && taskData && root.isSelected(taskData.id))
        property bool removing: false

        function armRemove() { taskDelete.arm(true) }

        width: parent ? parent.width : 0
        height: 62

        // A row that goes away in mid-flight takes its moving box with it.
        Component.onDestruction: if (taskBody.flying) taskBody.destroy()

        // The ring that answers a click on the task at the end of the path tree.
        Rectangle {
            anchors.fill: parent
            z: 20
            radius: 13
            color: "transparent"
            border.width: 2
            border.color: SchedulerUtils.colorAlpha(root.tint, 0.9)
            opacity: taskCard.taskData && root.flashId === taskCard.taskData.id ? root.flashAmt : 0
            visible: opacity > 0.01
            enabled: false
        }

        MorphBox {
            id: taskBody
            home: taskCard
            restOpacity: taskCard.removing ? 0
                : (root.dragging && root.dragKind === "task"
                   && root.dragId === taskCard.rid ? 0.45 : (taskCard.done ? 0.82 : 1))
            scale: taskCard.removing ? 0.96 : 1
            enabled: !taskCard.removing && !flying
            Behavior on scale { NumberAnimation { duration: 180; easing.type: Easing.OutCubic } }

            // Where the title stands at the start of the flight, relative to
            // where it stands at rest (both in this box), and how it looks.
            property var titleStart: null
            property real titleDX: 0
            property real titleDY: 0

            function measureTitle(spec) {
                titleStart = spec || null
                if (!spec) {
                    titleDX = 0
                    titleDY = 0
                    return
                }
                // Worked out from the layout, not measured: the page was
                // created in this very frame and its anchors are not resolved
                // yet, so a measurement would be stale.
                const restX = statusButton.x + statusButton.width + 10
                const restY = taskCard.taskTopInset
                    + Math.max(0, (taskTopRow.implicitHeight - taskTitleText.implicitHeight) / 2)
                titleDX = spec.x - restX
                titleDY = spec.y - restY
            }

            Rectangle {
                id: taskSurface
                anchors.fill: parent
                radius: taskBody.radiusNow
                color: taskCard.picked ? SchedulerUtils.colorAlpha(root.tint, 0.16)
                    : taskCard.hovered ? Theme.surfaceHover : Theme.surface
                border.width: 1
                border.color: taskCard.picked ? SchedulerUtils.colorAlpha(root.tint, 0.7)
                    : taskCard.hovered ? SchedulerUtils.colorAlpha(root.tint, 0.4) : Theme.alpha(Theme.text, 0.06)
                opacity: taskBody.ownBox

                Behavior on color { ColorAnimation { duration: 130 } }
                Behavior on border.color { ColorAnimation { duration: 150 } }

                // Done: diagonal hatching in the project colour.
                SchedulerHatch {
                    anchors.fill: parent
                    visible: taskCard.done
                    inset: Math.round(taskBody.radiusNow * 0.3) + 1
                    color: SchedulerUtils.colorAlpha(SchedulerUtils.lighten(String(root.tint), 0.15),
                                                      taskCard.hovered ? 0.34 : 0.22)
                }
            }

            SchedulerBlockSkin {
                anchors.fill: parent
                style: taskBody.flying ? taskBody.skinStyle : null
                radius: taskBody.radiusNow
                surfaceAlpha: 1 - taskBody.ownBox
                wordsAlpha: taskBody.blockWords
            }

            // Right-click opens the item menu; in selection mode a click toggles
            // the row. Kept underneath the status circle, so the circle still
            // advances the status as before.
            LiftArea {
                anchors.fill: parent
                acceptedButtons: Qt.LeftButton | Qt.RightButton
                cursorShape: root.dragging ? Qt.ClosedHandCursor
                    : root.canDragItem(itemId) ? Qt.OpenHandCursor
                    : root.selecting ? Qt.PointingHandCursor : Qt.ArrowCursor
                kind: "task"
                itemId: taskCard.taskData ? taskCard.taskData.id : ""
                itemName: taskCard.taskData ? (taskCard.taskData.name || "Untitled task") : ""
                onTapped: mouse => {
                    if (!taskCard.taskData)
                        return
                    if (mouse.button === Qt.RightButton)
                        root.openItemMenu("task", taskCard.taskData, taskCard, mouse.x, mouse.y)
                    else if (root.selecting)
                        root.toggleSelected("task", taskCard.taskData.id)
                }
            }

            Rectangle {
                anchors { left: parent.left; leftMargin: 1; verticalCenter: parent.verticalCenter }
                width: 2
                height: parent.height - 26
                radius: 1
                color: Theme.accent
                opacity: (taskCard.scheduled ? 1 : 0) * taskBody.chrome
                Behavior on opacity { enabled: !taskBody.flying; NumberAnimation { duration: 180 } }
            }

            // Status circle: click to advance todo -> doing -> done.
            Rectangle {
                id: statusButton
                x: 12
                anchors.verticalCenter: parent.verticalCenter
                width: 22; height: 22
                // A round status circle normally; a square checkbox while selecting.
                radius: root.selecting ? 7 : 11
                color: root.selecting ? (taskCard.picked ? root.tint : SchedulerUtils.colorAlpha(root.tint, 0))
                    : taskCard.done ? root.tint
                    : taskCard.doing ? Theme.alpha(Theme.warning, 0.16) : SchedulerUtils.colorAlpha(root.tint, 0)
                border.width: root.selecting ? (taskCard.picked ? 0 : 1.5)
                    : taskCard.done ? 0 : 1.5
                border.color: root.selecting ? Theme.alpha(Theme.text, 0.4)
                    : taskCard.doing ? Theme.warning : Theme.alpha(Theme.text, 0.32)
                scale: (statusMouse.pressed ? 0.88 : statusHover.hovered && !root.frozen && !root.selecting ? 1.08 : 1)
                    * (0.6 + 0.4 * taskBody.chrome)
                opacity: (root.frozen ? 0.55 : 1) * taskBody.chrome

                Behavior on radius { NumberAnimation { duration: 160; easing.type: Easing.OutCubic } }
                Behavior on color { ColorAnimation { duration: 160 } }
                Behavior on border.color { ColorAnimation { duration: 160 } }
                Behavior on scale { enabled: !taskBody.flying; NumberAnimation { duration: 130; easing.type: Easing.OutCubic } }

                Icon {
                    anchors.centerIn: parent
                    visible: root.selecting ? taskCard.picked : taskCard.done
                    name: "check"
                    size: 12
                    strokeWidth: 2.6
                    color: "#FFFFFF"
                }
                Rectangle {
                    anchors.centerIn: parent
                    visible: taskCard.doing && !root.selecting
                    width: 7; height: 7; radius: 3.5
                    color: Theme.warning
                }

                HoverHandler { id: statusHover }
                MouseArea {
                    id: statusMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    enabled: !root.frozen && !root.selecting && !root.dragging
                    cursorShape: Qt.PointingHandCursor
                    onClicked: if (taskCard.taskData) SchedulerData.cycleTask(taskCard.taskData.id)
                }
            }

            Item {
                anchors {
                    left: statusButton.right; leftMargin: 10
                    right: parent.right; rightMargin: root.canMutate && (!root.selecting || taskGrip.shown) ? 40 : 11
                    top: parent.top; bottom: parent.bottom
                }

                Row {
                    id: taskTopRow
                    anchors { left: parent.left; right: parent.right; top: parent.top; topMargin: taskCard.taskTopInset }
                    spacing: 6

                    // The one piece of text the block and the row share. It is
                    // the same item before, during and after the morph: it
                    // starts where the block's name stands, at the block's size,
                    // and travels to its place here.
                    Text {
                        font.hintingPreference: Font.PreferDefaultHinting
                        renderType: Text.NativeRendering
                        id: taskTitleText
                        readonly property real layoutWidth: parent.width
                            - (taskDue.visible ? taskDue.width + 6 : 0)
                            - (taskPrio.visible ? taskPrio.width + 6 : 0)
                        readonly property var st: taskBody.flying ? taskBody.titleStart : null
                        readonly property real s0: st ? st.px / 12 : 1
                        readonly property real k: taskBody.m
                        anchors.verticalCenter: parent.verticalCenter
                        transformOrigin: Item.TopLeft
                        scale: st ? s0 + (1 - s0) * k : 1
                        transform: Translate {
                            x: taskTitleText.st ? taskBody.titleDX * (1 - taskTitleText.k) : 0
                            y: taskTitleText.st ? taskBody.titleDY * (1 - taskTitleText.k) : 0
                        }
                        width: st && st.w !== undefined
                            ? (st.w + (layoutWidth - st.w) * k) / scale : layoutWidth
                        text: taskCard.taskData ? (taskCard.taskData.name || "Untitled task") : ""
                        color: st ? root.mixColor(st.color, Theme.text, k) : Theme.text
                        font.family: Theme.font
                        font.pixelSize: 12 * Theme.fontScale
                        font.weight: st && k < 0.5 ? st.weight : Font.DemiBold
                        elide: Text.ElideRight
                        font.strikeout: taskCard.done
                    }

                    Rectangle {
                        id: taskDue
                        visible: taskCard.due.label !== ""
                        anchors.verticalCenter: parent.verticalCenter
                        width: visible ? dueLabel.implicitWidth + 10 : 0
                        height: 17
                        radius: 6
                        opacity: taskBody.chrome
                        color: taskCard.due.overdue
                            ? Theme.alpha(Theme.critical, 0.18)
                            : Theme.alpha(Theme.text, 0.075)
                        Text {
                            font.hintingPreference: Font.PreferDefaultHinting
                            renderType: Text.NativeRendering
                            id: dueLabel
                            anchors.centerIn: parent
                            text: taskCard.due.label
                            color: taskCard.due.overdue ? Theme.critical : Theme.textMuted
                            font.family: Theme.font
                            font.pixelSize: 9 * Theme.fontScale
                            font.weight: Font.DemiBold
                        }
                    }

                    PriorityBars {
                        id: taskPrio
                        anchors.verticalCenter: parent.verticalCenter
                        pri: taskCard.pri
                        opacity: taskBody.chrome
                    }
                }

                Text {
                    font.hintingPreference: Font.PreferDefaultHinting
                    renderType: Text.NativeRendering
                    id: taskSubText
                    anchors { left: parent.left; right: parent.right; top: taskTopRow.bottom; topMargin: 4 }
                    opacity: taskBody.chrome
                    text: {
                        if (!taskCard.taskData)
                            return ""
                        let s = (taskCard.scheduled ? "Scheduled  ·  " : "")
                            + SchedulerUtils.statusLabel(taskCard.taskData)
                            + "  ·  " + SchedulerUtils.durationLabel(taskCard.taskData.duration)
                        const d = SchedulerUtils.oneLine(taskCard.taskData.desc)
                        if (d !== "")
                            s += "  ·  " + d
                        return s
                    }
                    color: Theme.textMuted
                    font.family: Theme.font
                    font.pixelSize: 10 * Theme.fontScale
                    elide: Text.ElideRight
                    maximumLineCount: 1
                    wrapMode: Text.NoWrap
                    textFormat: Text.PlainText
                }
            }

            HoverHandler { id: taskHover }

            // The only way to remove a task: a trash button that asks first.
            SchedulerDeleteButton {
                id: taskDelete
                anchors { right: parent.right; rightMargin: 10; verticalCenter: parent.verticalCenter }
                size: 22
                label: "Remove"
                visible: root.canMutate && !root.selecting && (taskCard.hovered || armed)
                onConfirmed: {
                    taskCard.removing = true
                    SchedulerData.removeItems([SchedulerData.target("task", taskCard.taskData.id)], ok => {
                        if (!ok)
                            taskCard.removing = false
                    })
                }
            }

            DragGrip {
                id: taskGrip
                anchors { right: parent.right; rightMargin: 10; verticalCenter: parent.verticalCenter }
                z: 12
                kind: "task"
                itemId: taskCard.taskData ? taskCard.taskData.id : ""
                itemName: taskCard.taskData ? (taskCard.taskData.name || "Untitled task") : ""
                cardHovered: taskCard.hovered
                blocked: taskDelete.armed
            }
        }
    }

    // ---- fixed top summary ----

    Item {
        id: topArea
        anchors { left: parent.left; right: parent.right; top: parent.top }
        height: 154 + root.treeBlock

        // The path tree (where this page is in the project) is drawn by the
        // card, above the pages, so it stays put while the pages slide. This
        // page only keeps the room for it: `treeBlock`.

        // The slot keeps the layout while the card itself is away in a morph.
        Item {
            id: summarySlot
            x: 14
            y: 10 + root.treeBlock
            width: parent.width - 28
            height: 96

            Component.onDestruction: if (summaryCard.flying) summaryCard.destroy()

            MorphBox {
                id: summaryCard
                home: summarySlot
                restRadius: 16

                Rectangle {
                    id: summarySurface
                    anchors.fill: parent
                    radius: summaryCard.radiusNow
                    opacity: summaryCard.ownBox
                    border.width: 1
                    border.color: SchedulerUtils.colorAlpha(root.tint, 0.38)
                    gradient: Gradient {
                        GradientStop { position: 0; color: SchedulerUtils.colorAlpha(root.tint, 0.24) }
                        GradientStop { position: 1; color: SchedulerUtils.colorAlpha(root.tint, 0.07) }
                    }
                }

                SchedulerBlockSkin {
                    anchors.fill: parent
                    style: summaryCard.flying ? summaryCard.skinStyle : null
                    radius: summaryCard.radiusNow
                    surfaceAlpha: 1 - summaryCard.ownBox
                    wordsAlpha: summaryCard.blockWords
                    drawTitle: true
                }

                // What only this card has.
                Item {
                    anchors.fill: parent
                    opacity: summaryCard.chrome

                    Text {
                        font.hintingPreference: Font.PreferDefaultHinting
                        renderType: Text.NativeRendering
                        id: summaryDesc
                        anchors { left: parent.left; right: pctBlock.left; top: parent.top; leftMargin: 14; rightMargin: 10; topMargin: 12 }
                        text: root.ready
                            ? (root.isModule
                                ? root.project.name + "  ·  " + (root.chain.length > 1 ? root.chain[root.chain.length - 2].name : root.project.name)
                                : (SchedulerUtils.oneLine(root.project.desc) !== "" ? SchedulerUtils.oneLine(root.project.desc) : "No description"))
                            : ""
                        color: Theme.alpha(Theme.text, 0.9)
                        font.family: Theme.font
                        font.pixelSize: 10 * Theme.fontScale
                        wrapMode: Text.WordWrap
                        elide: Text.ElideRight
                        maximumLineCount: 2
                        lineHeight: 1.15
                    }

                    Text {
                        font.hintingPreference: Font.PreferDefaultHinting
                        renderType: Text.NativeRendering
                        id: summaryMeta
                        anchors { left: parent.left; right: pctBlock.left; bottom: progressTrack.top; bottomMargin: 15; leftMargin: 14; rightMargin: 10 }
                        text: {
                            if (!root.ready)
                                return ""
                            const s = root.summary
                            return s.done + " of " + s.total + (s.total === 1 ? " task" : " tasks") + " complete"
                                + (root.frozen ? "  ·  Frozen (read-only)" : "")
                        }
                        color: Theme.alpha(Theme.text, 0.7)
                        font.family: Theme.font
                        font.pixelSize: 10 * Theme.fontScale
                        elide: Text.ElideRight
                    }

                    Item {
                        id: pctBlock
                        anchors { right: parent.right; top: parent.top; rightMargin: 15; topMargin: 13 }
                        width: 70
                        height: 50

                        Text {
                            font.hintingPreference: Font.PreferDefaultHinting
                            renderType: Text.NativeRendering
                            anchors { right: parent.right; top: parent.top }
                            text: root.ready ? root.summary.pct + "%" : "—"
                            color: SchedulerUtils.lighten(root.tint, 0.38)
                            font.family: Theme.font
                            font.pixelSize: 22 * Theme.fontScale
                            font.weight: Font.DemiBold
                        }
                        Text {
                            font.hintingPreference: Font.PreferDefaultHinting
                            renderType: Text.NativeRendering
                            anchors { right: parent.right; bottom: parent.bottom }
                            text: "complete"
                            color: Theme.alpha(Theme.text, 0.62)
                            font.family: Theme.font
                            font.pixelSize: 9 * Theme.fontScale
                        }
                    }

                    Rectangle {
                        id: progressTrack
                        anchors { left: parent.left; right: parent.right; bottom: parent.bottom; leftMargin: 14; rightMargin: 14; bottomMargin: 13 }
                        height: 4
                        radius: 2
                        color: Theme.alpha(Theme.text, 0.13)

                        Rectangle {
                            height: parent.height
                            radius: 2
                            width: parent.width * (root.ready ? root.summary.pct / 100 : 0)
                            color: SchedulerUtils.lighten(root.tint, 0.08)
                            Behavior on width { NumberAnimation { duration: 420; easing.type: Easing.OutCubic } }
                        }
                    }
                }
            }
        }

        // Composer triggers / frozen notice.
        Row {
            id: actionRow
            anchors {
                left: parent.left; right: parent.right; top: summarySlot.bottom
                leftMargin: 14; rightMargin: 14; topMargin: 9
            }
            spacing: 8
            // Adding is paused while items are being picked.
            opacity: moveOut.visible ? 0 : root.selecting ? 0.3 : 1
            enabled: !root.selecting
            Behavior on opacity { NumberAnimation { duration: 160 } }

            Rectangle {
                id: addTaskButton
                visible: root.ready && !root.frozen
                width: 96; height: 30; radius: 10
                color: root.composerMode === "task"
                    ? Theme.alpha(Theme.accent, 0.26)
                    : addTaskMouse.containsMouse ? Theme.surfaceHover : Theme.surface
                border.width: 1
                border.color: root.composerMode === "task"
                    ? Theme.alpha(Theme.accent, 0.55) : Theme.alpha(Theme.text, 0.07)
                scale: addTaskMouse.pressed ? 0.96 : 1
                Behavior on color { ColorAnimation { duration: 120 } }
                Behavior on border.color { ColorAnimation { duration: 130 } }
                Behavior on scale { NumberAnimation { duration: 90 } }

                Row {
                    anchors.centerIn: parent
                    spacing: 5
                    Icon {
                        anchors.verticalCenter: parent.verticalCenter
                        name: "plus"
                        size: 12
                        strokeWidth: 2.2
                        color: root.composerMode === "task" ? Theme.accent : Theme.textMuted
                    }
                    Text {
                        font.hintingPreference: Font.PreferDefaultHinting
                        renderType: Text.NativeRendering
                        anchors.verticalCenter: parent.verticalCenter
                        text: "Add task"
                        color: root.composerMode === "task" ? Theme.text : Theme.alpha(Theme.text, 0.86)
                        font.family: Theme.font
                        font.pixelSize: 10 * Theme.fontScale
                        font.weight: Font.DemiBold
                    }
                }
                MouseArea {
                    id: addTaskMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: root.openComposer("task")
                }
            }

            Rectangle {
                id: addModuleButton
                visible: root.ready && !root.frozen
                width: root.isModule ? 112 : 106
                height: 30; radius: 10
                color: root.composerMode === "module"
                    ? Theme.alpha(Theme.accent, 0.26)
                    : addModuleMouse.containsMouse ? Theme.surfaceHover : Theme.surface
                border.width: 1
                border.color: root.composerMode === "module"
                    ? Theme.alpha(Theme.accent, 0.55) : Theme.alpha(Theme.text, 0.07)
                scale: addModuleMouse.pressed ? 0.96 : 1
                Behavior on color { ColorAnimation { duration: 120 } }
                Behavior on border.color { ColorAnimation { duration: 130 } }
                Behavior on scale { NumberAnimation { duration: 90 } }

                Row {
                    anchors.centerIn: parent
                    spacing: 5
                    Icon {
                        anchors.verticalCenter: parent.verticalCenter
                        name: "plus"
                        size: 12
                        strokeWidth: 2.2
                        color: root.composerMode === "module" ? Theme.accent : Theme.textMuted
                    }
                    Text {
                        font.hintingPreference: Font.PreferDefaultHinting
                        renderType: Text.NativeRendering
                        anchors.verticalCenter: parent.verticalCenter
                        text: root.isModule ? "Add submodule" : "Add module"
                        color: root.composerMode === "module" ? Theme.text : Theme.alpha(Theme.text, 0.86)
                        font.family: Theme.font
                        font.pixelSize: 10 * Theme.fontScale
                        font.weight: Font.DemiBold
                    }
                }
                MouseArea {
                    id: addModuleMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: root.openComposer("module")
                }
            }

            Text {
                font.hintingPreference: Font.PreferDefaultHinting
                renderType: Text.NativeRendering
                visible: root.ready && !root.frozen && root.hasContent
                width: parent.width - addTaskButton.width - addModuleButton.width - 16
                anchors.verticalCenter: parent.verticalCenter
                horizontalAlignment: Text.AlignRight
                text: "Right-click for actions"
                color: Theme.alpha(Theme.textMuted, 0.78)
                font.family: Theme.font
                font.pixelSize: 9 * Theme.fontScale
                elide: Text.ElideRight
            }

            Row {
                visible: root.ready && root.frozen
                spacing: 6
                anchors.verticalCenter: parent.verticalCenter
                Icon { anchors.verticalCenter: parent.verticalCenter; name: "lock"; size: 13; color: Theme.textMuted }
                Text {
                    font.hintingPreference: Font.PreferDefaultHinting
                    renderType: Text.NativeRendering
                    anchors.verticalCenter: parent.verticalCenter
                    text: "Frozen project  ·  read-only"
                    color: Theme.textMuted
                    font.family: Theme.font
                    font.pixelSize: 10 * Theme.fontScale
                }
            }
        }
    }

    // While an item is held on a module page, the add buttons give way to the
    // places above it where it can be dropped.
    Row {
        id: moveOut
        objectName: "moveOut"
        visible: root.dragging && root.moveTargets.length > 0
        x: 14
        y: topArea.y + actionRow.y
        z: 40
        width: root.width - 28
        height: 30
        spacing: 6

        Repeater {
            id: chipRepeater
            model: root.moveTargets
            delegate: Rectangle {
                id: chip
                required property var modelData
                readonly property bool targeted: !!(root.dropDest && root.dropDest.id === modelData.id)
                width: (moveOut.width - moveOut.spacing * (chipRepeater.count - 1))
                    / Math.max(1, chipRepeater.count)
                height: moveOut.height
                radius: 10
                color: targeted ? Theme.alpha(Theme.accent, 0.3) : Theme.surface
                border.width: targeted ? 2 : 1
                border.color: targeted ? Theme.accent : Theme.alpha(Theme.text, 0.18)

                Row {
                    anchors.centerIn: parent
                    spacing: 5
                    Icon {
                        anchors.verticalCenter: parent.verticalCenter
                        name: "arrowup"
                        size: 11
                        color: chip.targeted ? Theme.text : Theme.textMuted
                    }
                    Text {
                        font.hintingPreference: Font.PreferDefaultHinting
                        renderType: Text.NativeRendering
                        anchors.verticalCenter: parent.verticalCenter
                        width: Math.max(0, Math.min(implicitWidth, chip.width - 30))
                        text: chip.modelData.name
                        textFormat: Text.PlainText
                        color: chip.targeted ? Theme.text : Theme.textMuted
                        font.family: Theme.font
                        font.pixelSize: 10 * Theme.fontScale
                        font.weight: Font.DemiBold
                        elide: Text.ElideRight
                    }
                }
            }
        }
    }

    // ---- scrollable modules + tasks ----

    Flickable {
        id: flick
        anchors {
            left: parent.left; right: parent.right
            top: topArea.bottom; bottom: parent.bottom
        }
        clip: true
        contentWidth: width
        contentHeight: listColumn.height
        flickableDirection: Flickable.VerticalFlick
        boundsBehavior: Flickable.StopAtBounds

        Column {
            id: listColumn
            x: 14
            y: 4
            width: flick.width - 28
            spacing: 7

            // The module's description, shown in full once the module is open
            // (the list items carry only the title).
            Rectangle {
                id: descBox
                visible: root.hasDescription
                width: listColumn.width
                height: visible ? descText.implicitHeight + 24 : 0
                radius: 12
                color: Theme.alpha(Theme.text, 0.045)
                border.width: 1
                border.color: Theme.alpha(Theme.text, 0.07)

                Text {
                    id: descText
                    font.hintingPreference: Font.PreferDefaultHinting
                    renderType: Text.NativeRendering
                    anchors { left: parent.left; right: parent.right; top: parent.top; margins: 12 }
                    text: root.hasDescription ? String(root.module.desc).trim() : ""
                    textFormat: Text.PlainText
                    wrapMode: Text.WordWrap
                    color: Theme.alpha(Theme.text, 0.85)
                    font.family: Theme.font
                    font.pixelSize: 10.5 * Theme.fontScale
                    lineHeight: 1.2
                }
            }

            Item {
                visible: root.ready && root.submodules.length > 0
                width: listColumn.width
                height: visible ? 24 : 0
                SectionHeader {
                    anchors.fill: parent
                    label: root.isModule ? "SUBMODULES" : "MODULES"
                    count: root.submodules.length
                }
            }

            Repeater {
                id: moduleRepeater
                model: moduleIds
                delegate: ModuleCard {
                    required property string rid
                    moduleData: root.moduleById(rid)
                    projectData: root.project
                }
            }

            Item {
                visible: root.ready && root.tasks.length > 0
                width: listColumn.width
                height: visible ? (root.submodules.length > 0 ? 34 : 24) : 0
                SectionHeader {
                    anchors { left: parent.left; right: parent.right; bottom: parent.bottom; bottomMargin: 4 }
                    label: "TASKS"
                    count: root.tasks.length
                }
            }

            Repeater {
                id: taskRepeater
                model: taskIds
                delegate: TaskCard {
                    required property string rid
                    taskData: root.taskById(rid)
                }
            }

            Item {
                width: 1
                height: !root.ready ? 0 : root.composerOpen ? 150 : root.selecting ? 78 : 18
                Behavior on height { NumberAnimation { duration: 240; easing.type: Easing.OutCubic } }
            }
        }
    }

    // Draggable scrollbar for long lists of modules and tasks. It only shows
    // when the list is taller than the view.
    SchedulerScrollBar {
        flickable: flick
        anchors { right: parent.right; top: flick.top; bottom: flick.bottom }
    }

    // The line that shows where the held module or task will land.
    Rectangle {
        objectName: "dropLine"
        visible: root.dragging && root.dropIndex >= 0
            && !SchedulerUtils.isSamePlace(root.itemIndex(root.dragKind, root.dragId), root.dropIndex)
        x: listColumn.x
        width: listColumn.width
        y: root.dropLineY(root.dropIndex)
        height: 2
        radius: 1
        color: Theme.accent
        z: 50
        Rectangle {
            anchors { left: parent.left; verticalCenter: parent.verticalCenter }
            width: 7; height: 7; radius: 3.5
            color: Theme.accent
        }
    }

    // ---- empty project / module state ----

    Rectangle {
        id: emptyState
        visible: opacity > 0.01
        opacity: root.ready && !root.hasContent && !root.composerOpen ? 1 : 0
        scale: opacity > 0.01 ? 1 : 0.96
        x: (parent.width - width) / 2
        y: topArea.height + (descBox.visible ? descBox.height + 11 : 0)
            + Math.max(0, (parent.height - topArea.height - (descBox.visible ? descBox.height + 11 : 0) - height) / 2) - 10
        width: 284
        height: 176
        radius: 18
        color: Theme.alpha(Theme.text, 0.045)
        border.width: 1
        border.color: Theme.alpha(Theme.text, 0.09)

        Behavior on opacity { NumberAnimation { duration: 220 } }
        Behavior on scale { NumberAnimation { duration: 260; easing.type: Easing.OutCubic } }

        Rectangle {
            id: emptyTile
            anchors { horizontalCenter: parent.horizontalCenter; top: parent.top; topMargin: 20 }
            width: 42; height: 42; radius: 13
            color: SchedulerUtils.colorAlpha(root.tint, 0.16)
            Icon { anchors.centerIn: parent; name: "list"; size: 20; color: SchedulerUtils.lighten(root.tint, 0.2) }
        }
        Text {
            font.hintingPreference: Font.PreferDefaultHinting
            renderType: Text.NativeRendering
            anchors { left: parent.left; right: parent.right; top: emptyTile.bottom; topMargin: 11 }
            horizontalAlignment: Text.AlignHCenter
            text: root.isModule ? "This module is empty" : "This project is empty"
            color: Theme.text
            font.family: Theme.font
            font.pixelSize: 12 * Theme.fontScale
            font.weight: Font.DemiBold
        }
        Text {
            font.hintingPreference: Font.PreferDefaultHinting
            renderType: Text.NativeRendering
            anchors { left: parent.left; right: parent.right; top: emptyTile.bottom; topMargin: 30; leftMargin: 24; rightMargin: 24 }
            horizontalAlignment: Text.AlignHCenter
            text: root.frozen
                ? "Frozen projects are read-only."
                : root.isModule ? "Add a task or a submodule inside it." : "Add a task or a module to get started."
            color: Theme.textMuted
            font.family: Theme.font
            font.pixelSize: 10 * Theme.fontScale
            wrapMode: Text.WordWrap
        }
        Rectangle {
            visible: root.ready && !root.frozen
            anchors { horizontalCenter: parent.horizontalCenter; bottom: parent.bottom; bottomMargin: 16 }
            width: 112; height: 30; radius: 10
            color: emptyAddMouse.containsMouse ? "#2A93FF" : Theme.accent
            scale: emptyAddMouse.pressed ? 0.96 : 1
            Behavior on color { ColorAnimation { duration: 120 } }
            Behavior on scale { NumberAnimation { duration: 90 } }
            Row {
                anchors.centerIn: parent
                spacing: 5
                Icon { anchors.verticalCenter: parent.verticalCenter; name: "plus"; size: 12; color: "#FFFFFF" }
                Text {
                    font.hintingPreference: Font.PreferDefaultHinting
                    renderType: Text.NativeRendering
                    anchors.verticalCenter: parent.verticalCenter
                    text: "Add task"
                    color: "#FFFFFF"
                    font.family: Theme.font
                    font.pixelSize: 10 * Theme.fontScale
                    font.weight: Font.DemiBold
                }
            }
            MouseArea {
                id: emptyAddMouse
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: root.openComposer("task")
            }
        }
    }

    // ---- loading / missing project state ----

    Item {
        visible: opacity > 0.01
        opacity: root.ready ? 0 : 1
        anchors.fill: parent
        // The first time the page becomes ready the notice is simply not
        // there (a page that opens must not flash "Opening project" while it
        // is morphing in); later changes (the project is removed) fade.
        Behavior on opacity { enabled: root.primed; NumberAnimation { duration: 180 } }

        Icon {
            id: loadingIcon
            anchors { horizontalCenter: parent.horizontalCenter; verticalCenter: parent.verticalCenter; verticalCenterOffset: -16 }
            name: SchedulerData.loaded && !root.project ? "note" : "spinner"
            size: 24
            color: Theme.textMuted
            RotationAnimator on rotation {
                from: 0; to: 360
                duration: 900
                loops: Animation.Infinite
                running: loadingIcon.name === "spinner" && parent.visible
            }
        }
        Text {
            font.hintingPreference: Font.PreferDefaultHinting
            renderType: Text.NativeRendering
            anchors { left: parent.left; right: parent.right; top: loadingIcon.bottom; topMargin: 12 }
            horizontalAlignment: Text.AlignHCenter
            text: SchedulerData.loaded && !root.project ? "Project not found" : "Opening project…"
            color: Theme.textMuted
            font.family: Theme.font
            font.pixelSize: 11 * Theme.fontScale
        }
    }

    // ---- transient action error (e.g. an action on a frozen project) ----

    Rectangle {
        id: actionToast
        z: 26
        visible: opacity > 0.01
        opacity: root.pageActive && SchedulerData.actionError !== "" && !root.composerOpen && !editSheet.opened ? 1 : 0
        anchors { horizontalCenter: parent.horizontalCenter; bottom: parent.bottom; bottomMargin: root.selecting ? 76 : 14 }
        width: toastRow.implicitWidth + 28
        height: 32
        radius: 10
        color: "#F22C2C2E"
        border.width: 1
        border.color: Theme.alpha(Theme.critical, 0.5)

        Behavior on opacity { NumberAnimation { duration: 160 } }
        Behavior on anchors.bottomMargin { NumberAnimation { duration: 200; easing.type: Easing.OutCubic } }

        Row {
            id: toastRow
            anchors.centerIn: parent
            spacing: 7
            Icon {
                anchors.verticalCenter: parent.verticalCenter
                name: "close"
                size: 9
                strokeWidth: 2.4
                color: Theme.critical
            }
            Text {
                font.hintingPreference: Font.PreferDefaultHinting
                renderType: Text.NativeRendering
                anchors.verticalCenter: parent.verticalCenter
                text: SchedulerData.actionError
                color: Theme.text
                font.family: Theme.font
                font.pixelSize: 10 * Theme.fontScale
                font.weight: Font.DemiBold
                elide: Text.ElideRight
            }
        }
    }

    Rectangle {
        id: noticeToast
        objectName: "noticeToast"
        z: 26
        visible: opacity > 0.01
        opacity: root.pageActive && SchedulerData.notice !== "" && SchedulerData.actionError === ""
            && !root.composerOpen && !editSheet.opened ? 1 : 0
        anchors { horizontalCenter: parent.horizontalCenter; bottom: parent.bottom; bottomMargin: root.selecting ? 76 : 14 }
        width: noticeText.implicitWidth + 40
        height: 32
        radius: 10
        color: "#F22C2C2E"
        border.width: 1
        border.color: Theme.alpha("#4cb782", 0.55)
        Behavior on opacity { NumberAnimation { duration: 160 } }
        Row {
            anchors.centerIn: parent
            spacing: 7
            Icon {
                anchors.verticalCenter: parent.verticalCenter
                name: "check"
                size: 10
                strokeWidth: 2.6
                color: "#4cb782"
            }
            Text {
                id: noticeText
                font.hintingPreference: Font.PreferDefaultHinting
                renderType: Text.NativeRendering
                anchors.verticalCenter: parent.verticalCenter
                text: SchedulerData.notice
                color: Theme.text
                font.family: Theme.font
                font.pixelSize: 10 * Theme.fontScale
                font.weight: Font.DemiBold
            }
        }
    }

    Timer {
        id: actionToastTimer
        interval: 2800
        onTriggered: if (!root.composerOpen) SchedulerData.actionError = ""
    }

    Connections {
        target: SchedulerData
        function onActionErrorChanged() {
            if (root.pageActive && SchedulerData.actionError !== "" && !root.composerOpen)
                actionToastTimer.restart()
        }
    }

    // ---- inline composer sheet, slides up over the list ----

    Rectangle {
        id: composer
        z: 30
        x: 12
        width: parent.width - 24
        height: 132
        radius: 16
        color: "#FF1C1C1E"
        border.width: 1
        border.color: root.composerOpen
            ? SchedulerUtils.colorAlpha(root.tint, 0.6)
            : Theme.alpha(Theme.text, 0.1)
        opacity: root.composerOpen ? 1 : 0
        visible: opacity > 0.005
        y: parent.height - height - 12 + (root.composerOpen ? 0 : height + 24)

        Behavior on y { NumberAnimation { duration: 260; easing.type: Easing.OutCubic } }
        Behavior on opacity { NumberAnimation { duration: 180 } }
        Behavior on border.color { ColorAnimation { duration: 150 } }

        // header
        Row {
            anchors { left: parent.left; right: parent.right; top: parent.top; leftMargin: 14; rightMargin: 10; topMargin: 11 }
            height: 22
            spacing: 6

            Icon {
                anchors.verticalCenter: parent.verticalCenter
                name: root.composerMode === "module" ? "folder" : "plus"
                size: 13
                strokeWidth: 2.1
                color: SchedulerUtils.lighten(root.tint, 0.25)
            }
            Text {
                font.hintingPreference: Font.PreferDefaultHinting
                renderType: Text.NativeRendering
                anchors.verticalCenter: parent.verticalCenter
                width: parent.width - 38
                text: (root.composerMode === "module"
                    ? (root.isModule ? "New submodule in  " : "New module in  ")
                    : "New task in  ") + root.targetName
                color: Theme.text
                font.family: Theme.font
                font.pixelSize: 10 * Theme.fontScale
                font.weight: Font.DemiBold
                elide: Text.ElideRight
            }
            Rectangle {
                anchors.verticalCenter: parent.verticalCenter
                width: 24; height: 24; radius: 8
                color: closeComposerMouse.containsMouse ? Theme.surfaceHover : Theme.alpha(Theme.text, 0)
                Behavior on color { ColorAnimation { duration: 110 } }
                Icon {
                    anchors.centerIn: parent
                    name: "close"
                    size: 12
                    strokeWidth: 2.2
                    color: Theme.textMuted
                }
                MouseArea {
                    id: closeComposerMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: root.closeComposer()
                }
            }
        }

        // name field
        Rectangle {
            id: composerField
            anchors { left: parent.left; right: parent.right; top: parent.top; leftMargin: 14; rightMargin: 14; topMargin: 42 }
            height: 36
            radius: 10
            color: Theme.surface
            border.width: 1
            border.color: SchedulerData.actionError !== "" ? Theme.critical
                : composerName.activeFocus ? SchedulerUtils.lighten(root.tint, 0.1) : Theme.alpha(Theme.text, 0.1)
            Behavior on border.color { ColorAnimation { duration: 120 } }

            TextInput {
                font.hintingPreference: Font.PreferDefaultHinting
                renderType: TextInput.NativeRendering
                id: composerName
                anchors { fill: parent; leftMargin: 11; rightMargin: 11 }
                verticalAlignment: TextInput.AlignVCenter
                color: Theme.text
                selectionColor: Theme.accent
                selectedTextColor: Theme.text
                font.family: Theme.font
                font.pixelSize: 12 * Theme.fontScale
                maximumLength: 160
                selectByMouse: true
                clip: true
                onActiveFocusChanged: root.syncTyping()

                Keys.onReturnPressed: root.submitComposer()
                Keys.onEnterPressed: root.submitComposer()
                Keys.onEscapePressed: root.closeComposer()
            }
            Text {
                font.hintingPreference: Font.PreferDefaultHinting
                renderType: Text.NativeRendering
                anchors { left: parent.left; leftMargin: 11; verticalCenter: parent.verticalCenter }
                visible: composerName.text === "" && composerName.preeditText === ""
                text: root.composerMode === "module" ? "Module name…" : "Task name…"
                color: Theme.alpha(Theme.textMuted, 0.7)
                font.family: Theme.font
                font.pixelSize: 12 * Theme.fontScale
            }
        }

        // footer: task duration chips + submit
        Item {
            anchors { left: parent.left; right: parent.right; bottom: parent.bottom; leftMargin: 14; rightMargin: 14; bottomMargin: 12 }
            height: 30

            Row {
                visible: root.composerMode === "task" && SchedulerData.actionError === ""
                anchors { left: parent.left; verticalCenter: parent.verticalCenter }
                spacing: 4

                Text {
                    font.hintingPreference: Font.PreferDefaultHinting
                    renderType: Text.NativeRendering
                    anchors.verticalCenter: parent.verticalCenter
                    text: "Duration"
                    color: Theme.textMuted
                    font.family: Theme.font
                    font.pixelSize: 10 * Theme.fontScale
                }
                Item { width: 3; height: 1 }
                SchedulerDurationChips {
                    id: composerDurationChips
                    anchors.verticalCenter: parent.verticalCenter
                    value: root.composerDuration
                    presets: [30, 60, 90, 120]
                    onPicked: minutes => root.composerDuration = minutes
                }
            }

            // A failed write keeps the composer open, with the reason in
            // place of the duration chips so it can't be missed.
            Text {
                font.hintingPreference: Font.PreferDefaultHinting
                renderType: Text.NativeRendering
                visible: SchedulerData.actionError !== ""
                anchors { left: parent.left; right: composerSubmit.left; rightMargin: 8; verticalCenter: parent.verticalCenter }
                text: SchedulerData.actionError
                color: Theme.critical
                font.family: Theme.font
                font.pixelSize: 10 * Theme.fontScale
                elide: Text.ElideRight
            }

            Rectangle {
                id: composerSubmit
                anchors { right: parent.right; verticalCenter: parent.verticalCenter }
                width: 78; height: 30; radius: 10
                enabled: composerName.text.trim() !== "" && !root.composerSubmitting
                opacity: enabled ? 1 : 0.42
                color: submitMouse.containsMouse && enabled ? "#2A93FF" : Theme.accent
                scale: submitMouse.pressed ? 0.96 : 1
                Behavior on color { ColorAnimation { duration: 120 } }
                Behavior on opacity { NumberAnimation { duration: 160 } }
                Behavior on scale { NumberAnimation { duration: 90 } }

                Text {
                    font.hintingPreference: Font.PreferDefaultHinting
                    renderType: Text.NativeRendering
                    anchors.centerIn: parent
                    text: root.composerSubmitting ? "Adding…"
                        : root.composerMode === "module" ? "Add" : "Add task"
                    color: "#FFFFFF"
                    font.family: Theme.font
                    font.pixelSize: 10 * Theme.fontScale
                    font.weight: Font.DemiBold
                }
                MouseArea {
                    id: submitMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    enabled: composerSubmit.enabled
                    cursorShape: Qt.PointingHandCursor
                    onClicked: root.submitComposer()
                }
            }
        }
    }

    // ---- bulk action bar (selection mode) ----

    Rectangle {
        id: bulkBar
        z: 28
        x: 12
        width: parent.width - 24
        height: 52
        radius: 16
        color: "#FF1C1C1E"
        border.width: 1
        border.color: SchedulerUtils.colorAlpha(root.tint, 0.5)
        // Out of the way while an item is held, so it never hides the drop line.
        opacity: root.selecting && !root.dragging ? 1 : 0
        visible: opacity > 0.005
        y: parent.height - height - 12 + (root.selecting ? 0 : height + 24)

        Behavior on y { NumberAnimation { duration: 240; easing.type: Easing.OutCubic } }
        Behavior on opacity { NumberAnimation { duration: 170 } }

        // Swallow clicks so nothing underneath is toggled through the bar.
        MouseArea { anchors.fill: parent }

        Row {
            anchors { left: parent.left; leftMargin: 10; verticalCenter: parent.verticalCenter }
            spacing: 6

            Rectangle {
                width: cancelLabel.implicitWidth + 20; height: 30; radius: 10
                color: cancelMouse.containsMouse ? Theme.surfaceHover : Theme.surface
                border.width: 1
                border.color: Theme.alpha(Theme.text, 0.08)
                Behavior on color { ColorAnimation { duration: 110 } }
                Text {
                    font.hintingPreference: Font.PreferDefaultHinting
                    renderType: Text.NativeRendering
                    id: cancelLabel
                    anchors.centerIn: parent
                    text: "Cancel"
                    color: Theme.text
                    font.family: Theme.font
                    font.pixelSize: 10 * Theme.fontScale
                    font.weight: Font.DemiBold
                }
                MouseArea {
                    id: cancelMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: root.exitSelection()
                }
            }

            Rectangle {
                width: allLabel.implicitWidth + 20; height: 30; radius: 10
                color: allMouse.containsMouse ? Theme.surfaceHover : Theme.surface
                border.width: 1
                border.color: Theme.alpha(Theme.text, 0.08)
                Behavior on color { ColorAnimation { duration: 110 } }
                Text {
                    font.hintingPreference: Font.PreferDefaultHinting
                    renderType: Text.NativeRendering
                    id: allLabel
                    anchors.centerIn: parent
                    text: root.allSelected ? "None" : "All"
                    color: Theme.text
                    font.family: Theme.font
                    font.pixelSize: 10 * Theme.fontScale
                    font.weight: Font.DemiBold
                }
                MouseArea {
                    id: allMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: {
                        if (root.allSelected)
                            root.selection = ({})
                        else
                            root.selectAll()
                    }
                }
            }
        }

        // Status for the whole selection.
        Row {
            id: statusChips
            anchors { right: bulkDelete.left; rightMargin: 10; verticalCenter: parent.verticalCenter }
            spacing: 4
            opacity: root.selectionCount > 0 ? 1 : 0.4
            enabled: root.selectionCount > 0
            Behavior on opacity { NumberAnimation { duration: 140 } }

            Repeater {
                model: [
                    { id: "todo", label: "To do", color: "#A1A1A6" },
                    { id: "doing", label: "Doing", color: "#FFD60A" },
                    { id: "done", label: "Done", color: "#4cb782" }
                ]
                delegate: Rectangle {
                    required property var modelData
                    width: chipText.implicitWidth + 26; height: 30; radius: 10
                    color: chipMouse2.containsMouse ? Theme.alpha(modelData.color, 0.22) : Theme.surface
                    border.width: 1
                    border.color: chipMouse2.containsMouse ? Theme.alpha(modelData.color, 0.6) : Theme.alpha(Theme.text, 0.08)
                    scale: chipMouse2.pressed ? 0.95 : 1
                    Behavior on color { ColorAnimation { duration: 110 } }
                    Behavior on border.color { ColorAnimation { duration: 110 } }
                    Behavior on scale { NumberAnimation { duration: 90 } }

                    Row {
                        anchors.centerIn: parent
                        spacing: 5
                        Rectangle {
                            anchors.verticalCenter: parent.verticalCenter
                            width: 6; height: 6; radius: 3
                            color: modelData.color
                        }
                        Text {
                            font.hintingPreference: Font.PreferDefaultHinting
                            renderType: Text.NativeRendering
                            id: chipText
                            anchors.verticalCenter: parent.verticalCenter
                            text: modelData.label
                            color: Theme.text
                            font.family: Theme.font
                            font.pixelSize: 10 * Theme.fontScale
                            font.weight: Font.DemiBold
                        }
                    }
                    MouseArea {
                        id: chipMouse2
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: root.applyBulkStatus(modelData.id)
                    }
                }
            }
        }

        // Bulk remove asks first, like every other delete.
        SchedulerDeleteButton {
            id: bulkDelete
            anchors { right: parent.right; rightMargin: 11; verticalCenter: parent.verticalCenter }
            size: 30
            label: "Remove " + root.selectionCount
            enabled: root.selectionCount > 0
            opacity: enabled ? 1 : 0.35
            onConfirmed: root.removeSelection()
        }
    }

    SchedulerEditSheet {
        id: editSheet
        z: 40
        controller: root.controller
        tint: root.tint
    }
}
