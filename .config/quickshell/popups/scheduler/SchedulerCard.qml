import QtQuick
import "SchedulerUtils.js" as SchedulerUtils
import "../../common"

// Scheduler popup. All sections live in one fixed-size column inside a clipped
// body, while the header stays put and only swaps its words and actions. The
// timeline page is always the root of the stack, so going back never loses the
// day you were looking at.
//
// One motion drives every page change.
//
//   navPos     Where the pages are, in page slots. It is a whole number at
//              rest and the only thing that changes while a page moves. Every
//              page is placed from it (x = (slot - navPos) * width), so the
//              page being left and the page being entered are always exactly
//              one page-width apart, whatever the direction, and nothing can
//              shift against anything else.
//   Opening    A page opened from another one comes in from the right.
//   Going back The page being left goes out to the right, and the page under
//              it returns from the left. Back arrow, Escape, the timeline
//              button and the path tree all do this.
//   Nothing is hidden, faded or swapped while a page moves. The two pages
//   keep every element they have until the move has ended, and only then are
//   the pages that were left dropped from the stack.
//   The header follows the same clock: the old words fade out in the first
//   part of the move and the new words fade in during the rest, so the
//   header has settled when the page has.
//
Item {
    id: root

    readonly property int cardWidth: 424
    readonly property int cardHeight: 620
    implicitWidth: cardWidth
    implicitHeight: cardHeight

    property bool active: false
    property bool inputFocused: false
    readonly property bool typing: inputFocused

    signal closeRequested()
    // Asks the timeline to show another day (the month popup uses it).
    signal dayRequested(string key)
    property int session: 0
    property string selectedDayKey: SchedulerUtils.keyForOffset(0)

    property var pages: [{ kind: "timeline" }]
    // The page the card is on, or on its way to.
    property int activeIndex: 0
    // Where the pages are, in slots. Pages marked `hidden` (a form that was
    // replaced by the page it created) take no slot.
    property real navPos: 0
    property bool transitioning: false
    // Page slot of every page of the stack.
    readonly property var slots: {
        const out = []
        let n = 0
        for (let i = 0; i < pages.length; i++) {
            out.push(n)
            if (!(pages[i] && pages[i].hidden === true))
                n++
        }
        return out
    }
    // After a move: the stack is cut to this many pages (-1: keep it all), and
    // the focus task goes with the pages that were left.
    property int settleLength: -1
    // Device pixels per logical pixel. Text is only crisp when it sits on whole
    // device pixels, so everything that moves is snapped to that grid, and
    // every texture the card makes is as large as the screen will show it.
    readonly property real dpr: Math.max(1, Screen.devicePixelRatio || 1)
    function snap(v) { return Math.round(v * dpr) / dpr }
    readonly property bool canGoHome: (pageKind === "project" || pageKind === "module") && !transitioning

    // Projects page: frozen projects are hidden from the list unless this is on
    // (the snowflake button in the header toggles it). It lives here, not in the
    // page, so the header button and the list always agree.
    property bool showFrozenProjects: false
    readonly property int frozenProjectCount: {
        const list = SchedulerUtils.validList(SchedulerData.projects)
        let n = 0
        for (let i = 0; i < list.length; i++)
            if (list[i] && list[i].frozen)
                n++
        return n
    }

    // A page-level overlay (the timeline's "Add to timeline" sheet) that wants
    // Escape before the card navigates back. It must have a close() method.
    property var overlay: null

    // Multi-select (tasks and modules on a project page). The page that is
    // selecting registers itself as `selectionOwner` (it must have a
    // `selecting` flag and an exitSelection() method) and keeps
    // `selectionCount` current. The header shows the count, Escape and the
    // back arrow leave the mode before they navigate.
    property var selectionOwner: null
    // The page holding a dragged item, so Escape can put it back.
    property var dragOwner: null
    property int selectionCount: 0
    readonly property bool selectionActive: selectionOwner !== null && selectionOwner.selecting === true

    function exitSelection() {
        if (selectionOwner && selectionOwner.exitSelection)
            selectionOwner.exitSelection()
    }

    ListModel { id: pageModel }

    onPagesChanged: {
        syncPageModel()
        Qt.callLater(refreshTree)
    }
    onActiveIndexChanged: Qt.callLater(refreshTree)

    // ---- the path tree ----
    // The tree of a project or module page is drawn here, once, above the
    // pages, so that it stays where it is while the pages slide beneath it.
    // It follows the page that is (or is becoming) the active one: rows are
    // added when a module is opened and removed when the way leads back up.
    property var treeSource: null
    readonly property var treeNodes: treeSource && treeSource.pathNodes ? treeSource.pathNodes : []

    function refreshTree() {
        const slot = pageRepeater.itemAt(activeIndex)
        const item = slot ? slot.pageItem : null
        treeSource = item && item.pathNodes !== undefined ? item : null
    }

    function treeActivate(node, index) {
        if (transitioning || !treeSource)
            return
        treeSource.pathActivate(node, index)
    }

    readonly property var currentPage: pages && pages.length > 0
        ? pages[Math.max(0, Math.min(activeIndex, pages.length - 1))]
        : ({ kind: "timeline" })
    readonly property string pageKind: currentPage && currentPage.kind ? currentPage.kind : "timeline"
    readonly property var currentProject: {
        if (!currentPage || !currentPage.projectId)
            return null
        return SchedulerUtils.findProject(SchedulerData.projects, currentPage.projectId)
    }
    readonly property var currentModuleHit: {
        if (pageKind !== "module" || !currentProject || !currentPage.moduleId)
            return null
        return SchedulerUtils.findModule(currentProject, currentPage.moduleId)
    }

    readonly property string titleText: {
        if (selectionActive)
            return selectionCount === 0 ? "Select items" : selectionCount + " selected"
        if (pageKind === "projects")
            return "Projects"
        if (pageKind === "newProject")
            return "New project"
        if (pageKind === "settings")
            return "Settings"
        if (pageKind === "project" || pageKind === "module") {
            if (pageKind === "module")
                return currentModuleHit && currentModuleHit.module
                    ? (currentModuleHit.module.name || "Untitled module") : "Module"
            return currentProject ? (currentProject.name || "Untitled project") : "Project"
        }
        return "Scheduler"
    }

    readonly property string subtitleText: {
        if (selectionActive)
            return "Click to select  ·  Esc to cancel"
        if (pageKind === "projects") {
            const total = SchedulerData.projects.length
            if (total === 0)
                return "No projects yet"
            // The list leaves frozen projects out unless they are shown.
            const hidden = showFrozenProjects ? 0 : frozenProjectCount
            const n = total - hidden
            const base = n === 0 ? "No active projects" : n + (n === 1 ? " project" : " projects")
            return hidden > 0 ? base + "  ·  " + hidden + " frozen hidden" : base
        }
        if (pageKind === "newProject")
            return "Set up a new workspace"
        if (pageKind === "settings")
            return "Data location and timeline"
        if (pageKind === "project") {
            if (!currentProject)
                return "Project"
            const s = SchedulerUtils.projectSummary(currentProject)
            return s.pct + "% complete  ·  " + s.done + "/" + s.total + " tasks"
        }
        if (pageKind === "module") {
            if (!currentModuleHit)
                return "Module"
            const m = SchedulerUtils.moduleSummary(currentProject, currentModuleHit.module)
            const parentName = currentProject ? currentProject.name : ""
            return parentName + "  ·  " + m.pct + "% complete"
        }
        return "Daily timeline  ·  projects  ·  tasks"
    }

    readonly property bool canGoBack: activeIndex > 0 && !transitioning
    // Project and module pages are navigated through the path tree at the top
    // of the page (and the timeline button), so they carry no back arrow.
    readonly property bool treeNav: pageKind === "project" || pageKind === "module"
    // The task whose block opened the pages on the stack, so the path tree can
    // end on it. Cleared once the timeline is back.
    property string focusTaskId: ""

    // The header's two titles (and subtitles): the one that is current and the
    // one on its way out. Each is a real text item for its whole life; a change
    // of page slides the old words out while the new ones slide in, and the
    // module or project name that a block opens into travels from the block.
    property string shownTitle: ""
    property string prevTitle: ""
    property string shownSub: ""
    property string prevSub: ""
    // Each of the four texts owns its opacity. A change fades the old words
    // out from however visible they are right now and the new ones in from
    // however visible they are right now, so an interrupted fade never snaps.
    property real titlePrevAlpha: 0
    property real titleCurAlpha: 1
    property real subPrevAlpha: 0
    property real subCurAlpha: 1

    // Show the final words at once (nothing is on screen to animate).
    function settleHeaderText() {
        titleAnim.stop()
        subAnim.stop()
        titlePrevAlpha = 0
        titleCurAlpha = 1
        subPrevAlpha = 0
        subCurAlpha = 1
    }

    function mixColor(a, b, k) {
        const c = Qt.color(a), d = Qt.color(b)
        return Qt.rgba(c.r + (d.r - c.r) * k, c.g + (d.g - c.g) * k,
                       c.b + (d.b - c.b) * k, c.a + (d.a - c.a) * k)
    }

    function syncTyping() {
        if (inputFocused !== typing)
            inputFocused = typing
    }

    function syncPageModel() {
        const n = pages ? pages.length : 0
        while (pageModel.count < n)
            pageModel.append({ slot: pageModel.count })
        while (pageModel.count > n)
            pageModel.remove(pageModel.count - 1)
    }

    function slotOf(index) {
        return index >= 0 && index < slots.length ? slots[index] : 0
    }

    // The nearest page below `index` that is on screen at some point (not
    // hidden), or 0.
    function pageBelow(index) {
        let i = index - 1
        while (i > 0 && pages[i] && pages[i].hidden === true)
            i--
        return Math.max(0, i)
    }

    function stopAnimations() {
        navAnim.stop()
        titleAnim.stop()
        subAnim.stop()
    }

    function reset() {
        ctxMenu.close()
        if (overlay)
            overlay.close()
        exitSelection()
        stopAnimations()
        transitioning = false
        settleLength = -1
        pages = [{ kind: "timeline" }]
        activeIndex = 0
        navPos = 0
        focusTaskId = ""
        inputFocused = false
        prevTitle = ""
        prevSub = ""
        shownTitle = titleText
        shownSub = subtitleText
        settleHeaderText()
        selectedDayKey = SchedulerUtils.keyForOffset(0)
        session = session + 1
    }

    // The popup was opened again. On the timeline it starts fresh, as it
    // always did (today, scrolled to now). Anywhere deeper (a project, a
    // module, a submodule, the project list, settings) the card stays where
    // it was left, scroll positions included: the pages are still alive under
    // the popup, so nothing has to be rebuilt. Only what belongs to the last
    // visit goes: an open menu or sheet, a selection, a half-typed field. A
    // page whose project or module was removed in the meantime is dropped
    // together with everything above it.
    function resume() {
        if (activeIndex <= 0) {
            reset()
            return
        }
        ctxMenu.close()
        if (overlay)
            overlay.close()
        exitSelection()
        if (transitioning) {
            navAnim.stop()
            finishNav()
        }
        inputFocused = false
        dropMissingPages()
    }

    // True when the page's project or module is still in the data.
    function pageExists(page) {
        if (!page)
            return false
        if (page.kind === "project")
            return SchedulerUtils.resolve(SchedulerData.projects, "project", page.projectId) !== null
        if (page.kind === "module")
            return SchedulerUtils.resolve(SchedulerData.projects, "module", page.moduleId) !== null
        return true
    }

    function dropMissingPages() {
        // Without data yet nothing can be judged; keep the stack.
        if (!SchedulerData.loaded)
            return
        for (let i = 1; i < pages.length; i++) {
            if (pageExists(pages[i]))
                continue
            // Keep the pages below, minus any hidden form that sits on top.
            let top = i - 1
            while (top > 0 && pages[top] && pages[top].hidden === true)
                top--
            pages = pages.slice(0, top + 1)
            activeIndex = Math.min(activeIndex, top)
            navPos = slotOf(activeIndex)
            if (activeIndex === 0)
                focusTaskId = ""
            return
        }
    }

    // ---- page navigation ----
    // Every move goes through slideTo: the stack already holds the pages that
    // will be on it, `index` is the page to end on, and the one animation
    // carries navPos there. `keep` is how many pages the stack is cut to once
    // the move is over (-1: none are dropped).
    function slideTo(index, keep) {
        navAnim.stop()
        closeMenu()
        inputFocused = false
        settleLength = keep
        activeIndex = index
        transitioning = true
        const from = navPos
        const to = slotOf(index)
        if (Math.abs(to - from) < 0.001) {
            finishNav()
            return
        }
        const hops = Math.abs(to - from)
        navAnim.from = from
        navAnim.to = to
        // A longer way takes a little longer, never more than a bit over half a second.
        navAnim.duration = Math.round(Math.min(560, 400 + 60 * (hops - 1)))
        navAnim.restart()
    }

    function finishNav() {
        navAnim.stop()
        if (settleLength >= 0 && settleLength < pages.length)
            pages = pages.slice(0, settleLength)
        settleLength = -1
        if (formHiddenAfter >= 0 && formHiddenAfter < pages.length) {
            const next = pages.slice()
            next[formHiddenAfter] = Object.assign({}, next[formHiddenAfter], { hidden: true })
            pages = next
        }
        formHiddenAfter = -1
        navPos = slotOf(activeIndex)
        if (activeIndex === 0)
            focusTaskId = ""
        transitioning = false
        inputFocused = false
        forceActiveFocus()
    }

    // Open pages on top of the current one; the first of them comes in from the right.
    function pushPages(descs) {
        if (transitioning || !descs || descs.length === 0)
            return
        pages = pages.concat(descs)
        slideTo(pages.length - 1, -1)
    }

    function pushPage(desc) {
        pushPages([desc])
    }

    // One page back: the page goes out to the right, the one below returns from the left.
    function back() {
        if (transitioning)
            return
        if (selectionActive) {
            exitSelection()
            return
        }
        if (activeIndex <= 0) {
            if (root.active)
                root.closeRequested()
            return
        }
        goToPage(pageBelow(activeIndex))
    }

    // Jump back to the timeline from any depth. The pages in between slide
    // past on the way and are dropped once it has landed; the timeline keeps
    // the day it was showing.
    function goHome() {
        goToPage(0)
    }

    // Go to an earlier page of the stack, `index` levels from the bottom.
    function goToPage(index) {
        if (transitioning || index < 0 || index >= activeIndex)
            return
        closeMenu()
        if (overlay)
            overlay.close()
        exitSelection()
        slideTo(index, index + 1)
    }

    // A new project was created on the form page: the project's page comes in
    // from the right like any other page. The form stays under it, out of the
    // way (hidden: it takes no slot), so going back skips it and the page
    // below keeps its place.
    function projectCreated(id) {
        if (!id || transitioning)
            return
        const formIndex = activeIndex
        pages = pages.concat([{ kind: "project", projectId: id, moduleId: "" }])
        formHiddenAfter = formIndex
        slideTo(pages.length - 1, -1)
    }
    property int formHiddenAfter: -1

    // The header's storage button was pressed: the timeline opens the sheet
    // of the day it shows.
    signal dayStorageRequested()

    // What waits in the selected day's storage (the header button shows it).
    readonly property int selectedBoxCount: SchedulerUtils.dayBoxCount(
        SchedulerData.projects, SchedulerData.dayBox, selectedDayKey)
    // Storage exists for today and later; a past day has none.
    readonly property bool selectedBoxOpen: SchedulerUtils.boxDayOpen(selectedDayKey)

    function openDayStorage() {
        if (pageKind !== "timeline" || transitioning)
            return
        dayStorageRequested()
    }

    function syncSelectedDay(offset) {
        selectedDayKey = SchedulerUtils.keyForOffset(offset)
    }

    // Show `key` ("YYYY-MM-DD") in the timeline. The timeline owns the day
    // and reports back through syncSelectedDay, so selectedDayKey follows.
    function goToDay(key) {
        if (SchedulerUtils.parseKey(key) === null)
            return
        dayRequested(key)
    }

    function toggleMonth() {
        if (pageKind !== "timeline" || transitioning)
            return
        monthPopup.toggle()
    }

    // Shows the calendar and hands the tapped day to `callback` (a "YYYY-MM-DD"
    // key) instead of changing the timeline's day.
    function pickDay(callback) {
        if (pageKind !== "timeline" || transitioning)
            return
        monthPopup.openPick(callback)
    }

    // Asks which day an item goes to. Used by the item menu's "Add to
    // timeline" and "Add to day storage" on any page; `callback` gets the
    // chosen day's "YYYY-MM-DD" key. opts: { mode: "timeline" | "storage",
    // name, kind, selectedKey }.
    function pickTargetDay(opts, callback) {
        if (transitioning)
            return
        ctxMenu.close()
        dayPicker.openFor(opts, callback)
    }

    // A link of the path tree: the page for a project, a module or the project
    // list, which is somewhere below the current page on the stack.
    function goToPath(kind, projectId, moduleId) {
        if (transitioning)
            return
        for (let i = activeIndex - 1; i >= 0; i--) {
            const p = pages[i]
            if (!p)
                continue
            const hit = kind === "projects" ? p.kind === "projects"
                : kind === "project" ? (p.kind === "project" && p.projectId === projectId)
                : (p.kind === "module" && p.projectId === projectId && p.moduleId === moduleId)
            if (hit) {
                goToPage(i)
                return
            }
        }
        // Not on the stack: open it as a page of its own.
        if (kind === "project")
            openProject(projectId)
        else if (kind === "module")
            openModule(projectId, moduleId)
    }

    // True when the project list is on the stack below this project or module
    // page. `stack` is the pages array, passed so a binding follows changes.
    function listBelow(projectId, moduleId, stack) {
        const list = stack || pages
        for (let i = 0; i < list.length; i++) {
            const p = list[i]
            if (p && (p.kind === "project" || p.kind === "module")
                    && p.projectId === projectId && (p.moduleId || "") === (moduleId || "")) {
                for (let j = 0; j < i; j++)
                    if (list[j] && list[j].kind === "projects")
                        return true
                return false
            }
        }
        return false
    }

    function openProjects() {
        if (pageKind === "timeline")
            pushPage({ kind: "projects" })
    }

    function openSettings() {
        if (pageKind === "timeline")
            pushPage({ kind: "settings" })
    }

    // Shared right-click menu. Pages call this with any item and a position
    // inside it; `handler(id)` runs when a menu entry is chosen.
    property var menuHandler: null

    function openMenu(sourceItem, x, y, items, handler) {
        if (transitioning || !sourceItem)
            return
        const p = sourceItem.mapToItem(root, x, y)
        menuHandler = handler || null
        ctxMenu.openAt(p.x, p.y, items)
    }

    function closeMenu() {
        ctxMenu.close()
    }

    function openNewProject() {
        pushPage({ kind: "newProject" })
    }

    function openProject(projectId) {
        if (!projectId)
            return
        pushPage({ kind: "project", projectId: projectId, moduleId: "" })
    }

    function openModule(projectId, moduleId) {
        if (!projectId || !moduleId)
            return
        pushPage({ kind: "module", projectId: projectId, moduleId: moduleId })
    }

    // Clicking a timeline block resolves straight to the project and, for
    // modules or tasks inside the hierarchy, all the module pages above it.
    function openBlock(kind, ref, source) {
        if (transitioning)
            return
        const r = SchedulerUtils.resolve(SchedulerData.projects, kind, ref)
        if (!r || !r.project)
            return
        const descs = [{ kind: "project", projectId: r.project.id, moduleId: "" }]
        const taskToFocus = kind === "task" ? String(ref) : ""
        const chain = r.chain || []
        for (let i = 0; i < chain.length; i++) {
            if (chain[i] && chain[i].id)
                descs.push({ kind: "module", projectId: r.project.id, moduleId: chain[i].id })
        }
        if (activeIndex !== 0) {
            // Only reachable if a block is activated while not at the root;
            // collapse to a clean stack so the path below stays consistent.
            pages = [{ kind: "timeline" }]
            activeIndex = 0
            navPos = 0
        }
        // Set before the pages open: the path tree on the new pages ends on
        // this task, and it must be there from the first frame of the move.
        focusTaskId = taskToFocus
        pushPages(descs)
    }

    onActiveChanged: {
        if (active) {
            forceActiveFocus()
            if (titleCurAlpha < 1 && !titleAnim.running)
                titleCurAlpha = 1
            if (subCurAlpha < 1 && !subAnim.running)
                subCurAlpha = 1
        } else {
            monthPopup.close()
            exitSelection()
            inputFocused = false
        }
    }
    onPageKindChanged: {
        ctxMenu.close()
        if (overlay)
            overlay.close()
        exitSelection()
    }
    // The words that were shown stay in the other slot while they fade out.
    onTitleTextChanged: {
        if (titleText === shownTitle)
            return
        const animate = active
        const visibleNow = titleCurAlpha
        prevTitle = shownTitle
        shownTitle = titleText
        if (animate) {
            // Carry on from the current opacity: no jump back to full.
            titlePrevAlpha = prevTitle === "" ? 0 : visibleNow
            titleCurAlpha = 0
            titleAnim.restart()
        } else {
            settleHeaderText()
        }
    }
    onSubtitleTextChanged: {
        if (subtitleText === shownSub)
            return
        const animate = active
        const visibleNow = subCurAlpha
        prevSub = shownSub
        shownSub = subtitleText
        if (animate) {
            subPrevAlpha = prevSub === "" ? 0 : visibleNow
            subCurAlpha = 0
            subAnim.restart()
        } else {
            settleHeaderText()
        }
    }

    Component.onCompleted: {
        syncPageModel()
        shownTitle = titleText
        shownSub = subtitleText
        settleHeaderText()
    }
    Component.onDestruction: inputFocused = false

    Keys.onEscapePressed: event => {
        if (dragOwner) {
            dragOwner.cancelDrag()
            event.accepted = true
        } else if (ctxMenu.opened) {
            ctxMenu.close()
            event.accepted = true
        } else if (overlay) {
            overlay.close()
            event.accepted = true
        } else if (selectionActive) {
            exitSelection()
            event.accepted = true
        } else if (activeIndex > 0) {
            back()
            event.accepted = true
        } else if (active) {
            closeRequested()
            event.accepted = true
        }
    }

    // Ctrl+Z anywhere in the scheduler reverts the last state change (a
    // deletion, an edit, a move, a schedule), whichever item has focus. A
    // focused text field keeps its own Ctrl+Z for undoing typing.
    Shortcut {
        sequence: "Ctrl+Z"
        enabled: root.active && !root.inputFocused && !root.overlay
        onActivated: {
            root.closeMenu()
            SchedulerData.undo(ok => {
                if (ok)
                    SchedulerData.announce("Undone")
            })
        }
    }

    // The one motion of a page change. A long, soft landing: the page leaves
    // at once, travels fast through the middle and settles over the last
    // third without ever stopping short (the curve of a sheet on a phone).
    NumberAnimation {
        id: navAnim
        target: root
        property: "navPos"
        duration: 420
        easing.type: Easing.BezierSpline
        easing.bezierCurve: [0.32, 0.72, 0, 1, 1, 1]
        onFinished: root.finishNav()
    }

    // Cross-fade of the header words: the old ones ease out while the new
    // ones ease in, overlapping a little so there is never a hard cut and
    // never a moment where both are fully visible on top of each other.
    ParallelAnimation {
        id: titleAnim
        NumberAnimation {
            target: root; property: "titlePrevAlpha"
            to: 0; duration: 170; easing.type: Easing.OutQuad
        }
        SequentialAnimation {
            PauseAnimation { duration: 110 }
            NumberAnimation {
                target: root; property: "titleCurAlpha"
                to: 1; duration: 310; easing.type: Easing.InOutSine
            }
        }
    }

    ParallelAnimation {
        id: subAnim
        NumberAnimation {
            target: root; property: "subPrevAlpha"
            to: 0; duration: 170; easing.type: Easing.OutQuad
        }
        SequentialAnimation {
            PauseAnimation { duration: 110 }
            NumberAnimation {
                target: root; property: "subCurAlpha"
                to: 1; duration: 310; easing.type: Easing.InOutSine
            }
        }
    }

    // ---- sticky header ----

    Item {
        id: header
        anchors { left: parent.left; right: parent.right; top: parent.top }
        height: 64
        // Above the month popup: the calendar slides out from behind this bar.
        z: 95

        // Dark glass behind the title and the buttons: a deep vertical fade,
        // a bloom of the accent from the left, a faint cool light from the
        // right, and a hairline of light along the top that is brightest in
        // the middle. Every gradient keeps one hue from end to end (a colour
        // that fades to "transparent" passes through grey on the way), and has
        // an extra stop so the ramp is smooth and does not band.
        Rectangle {
            id: headerBackground
            anchors.fill: parent
            gradient: Gradient {
                orientation: Gradient.Vertical
                GradientStop { position: 0.0; color: Qt.rgba(0.045, 0.055, 0.095, 0.70) }
                GradientStop { position: 0.6; color: Qt.rgba(0.045, 0.055, 0.095, 0.46) }
                GradientStop { position: 1.0; color: Qt.rgba(0.045, 0.055, 0.095, 0.36) }
            }

            Rectangle {
                anchors.fill: parent
                gradient: Gradient {
                    orientation: Gradient.Horizontal
                    GradientStop { position: 0.0; color: SchedulerUtils.colorAlpha(Theme.accent, 0.17) }
                    GradientStop { position: 0.28; color: SchedulerUtils.colorAlpha(Theme.accent, 0.08) }
                    GradientStop { position: 0.62; color: SchedulerUtils.colorAlpha(Theme.accent, 0.025) }
                    GradientStop { position: 1.0; color: SchedulerUtils.colorAlpha(Theme.accent, 0) }
                }
            }

            Rectangle {
                anchors.fill: parent
                gradient: Gradient {
                    orientation: Gradient.Horizontal
                    GradientStop { position: 0.55; color: SchedulerUtils.colorAlpha("#8B5CF6", 0) }
                    GradientStop { position: 1.0; color: SchedulerUtils.colorAlpha("#8B5CF6", 0.045) }
                }
            }

            Rectangle {
                anchors { left: parent.left; right: parent.right; top: parent.top }
                height: 1
                gradient: Gradient {
                    orientation: Gradient.Horizontal
                    GradientStop { position: 0.0; color: Theme.alpha(Theme.text, 0.02) }
                    GradientStop { position: 0.5; color: Theme.alpha(Theme.text, 0.10) }
                    GradientStop { position: 1.0; color: Theme.alpha(Theme.text, 0.02) }
                }
            }
        }

        // Contact shadow on whatever slides out from under the bar. Three
        // stops follow a soft falloff instead of a straight, banded ramp.
        Rectangle {
            anchors { left: parent.left; right: parent.right; top: parent.bottom }
            height: 14
            gradient: Gradient {
                orientation: Gradient.Vertical
                GradientStop { position: 0.0; color: "#3A000000" }
                GradientStop { position: 0.4; color: "#14000000" }
                GradientStop { position: 1.0; color: "#00000000" }
            }
        }

        // Left slot: calendar tile at root, back arrow on deeper pages.
        Item {
            id: leftSlot
            x: 12
            y: 15
            // A fixed footprint: the title's left edge is in the same place on
            // every page, so opening a page never slides or reflows the title.
            // (On project and module pages the slot is simply empty.)
            width: 34
            height: 34

            Rectangle {
                anchors.centerIn: parent
                width: 32; height: 32
                radius: 10
                color: SchedulerUtils.colorAlpha(Theme.accent,
                    monthPopup.opened ? 0.34 : (calendarMouse.containsMouse ? 0.26 : 0.16))
                border.width: 1
                border.color: SchedulerUtils.colorAlpha(Theme.accent,
                    monthPopup.opened || calendarMouse.containsMouse ? 0.5 : 0.28)
                opacity: root.activeIndex > 0 ? 0 : 1
                scale: root.activeIndex > 0 ? 0.88 : (calendarMouse.pressed ? 0.93 : 1)
                visible: opacity > 0.01

                Behavior on opacity { NumberAnimation { duration: 180 } }
                Behavior on scale { NumberAnimation { duration: 160; easing.type: Easing.OutCubic } }
                Behavior on color { ColorAnimation { duration: 120 } }
                Behavior on border.color { ColorAnimation { duration: 120 } }

                Icon {
                    anchors.centerIn: parent
                    name: "calendar"
                    size: 17
                    strokeWidth: 2
                    color: Theme.accent
                }

                // Opens the month popup.
                MouseArea {
                    id: calendarMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    enabled: root.activeIndex === 0 && !root.transitioning
                    cursorShape: Qt.PointingHandCursor
                    onClicked: root.toggleMonth()
                }
            }

            Rectangle {
                id: backButton
                anchors.fill: parent
                radius: 10
                color: backMouse.containsMouse ? Theme.surfaceHover : Theme.surface
                border.width: 1
                border.color: Theme.alpha(Theme.text, 0.1)
                opacity: root.activeIndex > 0 && !root.treeNav ? 1 : 0
                scale: root.activeIndex > 0 && !root.treeNav ? (backMouse.pressed ? 0.9 : 1) : 0.88
                visible: opacity > 0.01
                enabled: root.canGoBack && !root.treeNav

                Behavior on opacity { NumberAnimation { duration: 180 } }
                Behavior on scale { NumberAnimation { duration: 160; easing.type: Easing.OutCubic } }
                Behavior on color { ColorAnimation { duration: 120 } }

                Icon {
                    anchors.centerIn: parent
                    name: "back"
                    size: 15
                    strokeWidth: 2.2
                    color: backMouse.containsMouse ? Theme.text : Theme.textMuted
                }
                MouseArea {
                    id: backMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: root.back()
                }
            }
        }

        // Right action slot: fixed footprint, so the title never resizes when
        // pages change. Timeline offers Projects; the list offers New.
        Item {
            id: rightSlot
            anchors { right: parent.right; rightMargin: 12; verticalCenter: parent.verticalCenter }
            // Timeline: day storage + Projects + gear. Project and module pages: just the
            // timeline button. Projects: frozen toggle + New. Other pages keep the 96 px footprint.
            width: root.pageKind === "timeline" ? 172
                : (root.pageKind === "project" || root.pageKind === "module") ? 30
                : root.pageKind === "projects" ? 116 : 96
            height: 32

            Behavior on width { NumberAnimation { duration: 420; easing.type: Easing.BezierSpline; easing.bezierCurve: [0.32, 0.72, 0, 1, 1, 1] } }

            Rectangle {
                id: settingsButton
                anchors { right: parent.right; verticalCenter: parent.verticalCenter }
                width: 30; height: 30
                radius: 10
                color: settingsMouse.containsMouse ? Theme.surfaceHover : Theme.surface
                border.width: 1
                border.color: settingsMouse.containsMouse
                    ? SchedulerUtils.colorAlpha(Theme.accent, 0.38)
                    : Theme.alpha(Theme.text, 0.1)
                opacity: root.pageKind === "timeline" ? 1 : 0
                scale: root.pageKind === "timeline"
                    ? (settingsMouse.pressed ? 0.92 : 1) : 0.94
                visible: opacity > 0.01
                enabled: root.pageKind === "timeline" && !root.transitioning

                Behavior on opacity { NumberAnimation { duration: 170 } }
                Behavior on scale { NumberAnimation { duration: 170; easing.type: Easing.OutCubic } }
                Behavior on color { ColorAnimation { duration: 120 } }
                Behavior on border.color { ColorAnimation { duration: 120 } }

                Icon {
                    anchors.centerIn: parent
                    name: "gear"
                    size: 15
                    strokeWidth: 2
                    color: settingsMouse.containsMouse ? Theme.accent : Theme.textMuted
                    rotation: settingsMouse.containsMouse ? 45 : 0
                    Behavior on rotation { NumberAnimation { duration: 260; easing.type: Easing.OutCubic } }
                    Behavior on color { ColorAnimation { duration: 140 } }
                }
                MouseArea {
                    id: settingsMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: root.openSettings()
                }
            }

            // Day storage of the day on the timeline. Two looks, so the state
            // reads at a glance:
            //   empty   a quiet neutral well; amber only on hover
            //   filled  a glowing amber tray with the number of stored items
            //   past    dimmed: a day that has passed keeps no storage
            Item {
                id: boxButton
                objectName: "dayBoxButton"
                anchors { right: projectsButton.left; rightMargin: 8; verticalCenter: parent.verticalCenter }
                width: 30; height: 30
                readonly property int n: root.selectedBoxCount
                readonly property bool filled: n > 0 && root.selectedBoxOpen
                readonly property color tone: SchedulerUtils.BOX_COLOR
                readonly property bool shown: root.pageKind === "timeline"
                opacity: shown ? 1 : 0
                scale: shown ? 1 : 0.94
                visible: opacity > 0.01
                enabled: shown && !root.transitioning
                Behavior on opacity { NumberAnimation { duration: 170 } }
                Behavior on scale { NumberAnimation { duration: 170; easing.type: Easing.OutCubic } }

                onNChanged: if (n > 0) boxPulse.restart()

                // Soft halo behind a filled tray; flashes once when an item lands.
                Rectangle {
                    anchors.centerIn: parent
                    width: parent.width + 8; height: parent.height + 8
                    radius: 14
                    color: boxButton.tone
                    opacity: boxButton.filled ? 0.14 : 0
                    Behavior on opacity { NumberAnimation { duration: 320; easing.type: Easing.OutCubic } }
                    SequentialAnimation on scale {
                        id: boxPulse
                        running: false
                        NumberAnimation { to: 1.22; duration: 150; easing.type: Easing.OutCubic }
                        NumberAnimation { to: 1; duration: 420; easing.type: Easing.OutCubic }
                    }
                }

                Rectangle {
                    anchors.fill: parent
                    radius: 10
                    opacity: root.selectedBoxOpen ? 1 : 0.3
                    scale: boxMouse.pressed && root.selectedBoxOpen ? 0.93 : 1
                    color: boxButton.filled
                        ? Theme.alpha(boxButton.tone, boxMouse.containsMouse ? 0.36 : 0.26)
                        : (boxMouse.containsMouse && root.selectedBoxOpen ? Theme.alpha(boxButton.tone, 0.12) : Theme.surface)
                    border.width: 1
                    border.color: boxButton.filled
                        ? Theme.alpha(boxButton.tone, 0.7)
                        : (boxMouse.containsMouse && root.selectedBoxOpen ? Theme.alpha(boxButton.tone, 0.45) : Theme.alpha(Theme.text, 0.1))
                    Behavior on color { ColorAnimation { duration: 180 } }
                    Behavior on border.color { ColorAnimation { duration: 180 } }
                    Behavior on opacity { NumberAnimation { duration: 200 } }
                    Behavior on scale { NumberAnimation { duration: 90 } }

                    Icon {
                        anchors.centerIn: parent
                        name: "daybox"
                        size: 16
                        strokeWidth: boxButton.filled ? 2.2 : 1.8
                        color: boxButton.filled || (boxMouse.containsMouse && root.selectedBoxOpen)
                            ? boxButton.tone : Theme.textMuted
                        scale: boxButton.filled ? 1 : 0.92
                        Behavior on color { ColorAnimation { duration: 180 } }
                        Behavior on scale { NumberAnimation { duration: 220; easing.type: Easing.OutBack } }
                    }
                }

                // The count of what waits there.
                Rectangle {
                    objectName: "dayBoxBadge"
                    anchors { top: parent.top; right: parent.right; topMargin: -5; rightMargin: -5 }
                    width: Math.max(17, boxBadgeText.implicitWidth + 9)
                    height: 17; radius: 8.5
                    color: boxButton.tone
                    border.width: 1.5
                    border.color: Theme.bg
                    scale: boxButton.filled ? 1 : 0
                    opacity: boxButton.filled ? 1 : 0
                    visible: opacity > 0.01
                    Behavior on scale { NumberAnimation { duration: 260; easing.type: Easing.OutBack } }
                    Behavior on opacity { NumberAnimation { duration: 160 } }
                    Text {
                        id: boxBadgeText
                        font.hintingPreference: Font.PreferDefaultHinting
                        renderType: Text.NativeRendering
                        anchors.centerIn: parent
                        text: boxButton.n
                        color: "#1b1b1d"
                        font.family: Theme.font
                        font.pixelSize: 10 * Theme.fontScale
                        font.weight: Font.Bold
                    }
                }

                MouseArea {
                    id: boxMouse
                    objectName: "dayBoxButtonMouse"
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: root.openDayStorage()
                }
            }

            Rectangle {
                id: projectsButton
                anchors { right: settingsButton.left; rightMargin: 8; verticalCenter: parent.verticalCenter }
                width: 96; height: 30
                radius: 10
                color: projectsMouse.containsMouse
                    ? SchedulerUtils.colorAlpha(Theme.accent, 0.3)
                    : SchedulerUtils.colorAlpha(Theme.accent, 0.16)
                border.width: 1
                border.color: SchedulerUtils.colorAlpha(Theme.accent, 0.38)
                opacity: root.pageKind === "timeline" ? 1 : 0
                scale: root.pageKind === "timeline"
                    ? (projectsMouse.pressed ? 0.95 : 1) : 0.94
                visible: opacity > 0.01
                enabled: root.pageKind === "timeline" && !root.transitioning

                Behavior on opacity { NumberAnimation { duration: 170 } }
                Behavior on scale { NumberAnimation { duration: 170; easing.type: Easing.OutCubic } }
                Behavior on color { ColorAnimation { duration: 120 } }

                Row {
                    anchors.centerIn: parent
                    spacing: 6
                    Icon {
                        anchors.verticalCenter: parent.verticalCenter
                        name: "folder"
                        size: 13
                        strokeWidth: 2.1
                        color: "white"
                    }
                    Text {
                        font.hintingPreference: Font.PreferDefaultHinting
                        renderType: Text.NativeRendering
                        anchors.verticalCenter: parent.verticalCenter
                        text: "Projects"
                        color: "white"
                        font.family: Theme.font
                        font.pixelSize: 10 * Theme.fontScale
                        font.weight: Font.DemiBold
                    }
                }
                MouseArea {
                    id: projectsMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: root.openProjects()
                }
            }

            // Back to the timeline from a project, module or task page.
            Rectangle {
                id: homeButton
                anchors { right: parent.right; verticalCenter: parent.verticalCenter }
                width: 30; height: 30
                radius: 10
                readonly property bool shown: root.pageKind === "project" || root.pageKind === "module"
                color: homeMouse.containsMouse
                    ? SchedulerUtils.colorAlpha(Theme.accent, 0.3)
                    : SchedulerUtils.colorAlpha(Theme.accent, 0.16)
                border.width: 1
                border.color: SchedulerUtils.colorAlpha(Theme.accent, homeMouse.containsMouse ? 0.55 : 0.34)
                opacity: shown ? 1 : 0
                scale: shown ? (homeMouse.pressed ? 0.92 : 1) : 0.92
                visible: opacity > 0.01
                enabled: root.canGoHome

                Behavior on opacity { NumberAnimation { duration: 170 } }
                Behavior on scale { NumberAnimation { duration: 170; easing.type: Easing.OutCubic } }
                Behavior on color { ColorAnimation { duration: 120 } }
                Behavior on border.color { ColorAnimation { duration: 120 } }

                Icon {
                    anchors.centerIn: parent
                    name: "timeline"
                    size: 16
                    strokeWidth: 2
                    color: homeMouse.containsMouse ? "white" : Theme.accent
                    Behavior on color { ColorAnimation { duration: 120 } }
                }
                MouseArea {
                    id: homeMouse
                    objectName: "homeButton"
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: root.goHome()
                }
            }

            // Projects page: show / hide the frozen projects. Lit while they
            // are shown; when hidden, a small badge counts how many are.
            Rectangle {
                id: frozenButton
                objectName: "frozenToggle"
                anchors { right: newButton.left; rightMargin: 8; verticalCenter: parent.verticalCenter }
                width: 30; height: 30
                radius: 10
                readonly property bool shown: root.pageKind === "projects"
                readonly property bool on: root.showFrozenProjects
                color: on
                    ? SchedulerUtils.colorAlpha(Theme.accent, frozenMouse.containsMouse ? 0.34 : 0.22)
                    : (frozenMouse.containsMouse ? Theme.surfaceHover : Theme.surface)
                border.width: 1
                border.color: on
                    ? SchedulerUtils.colorAlpha(Theme.accent, 0.55)
                    : (frozenMouse.containsMouse ? SchedulerUtils.colorAlpha(Theme.accent, 0.38) : Theme.alpha(Theme.text, 0.1))
                opacity: shown ? 1 : 0
                scale: shown ? (frozenMouse.pressed ? 0.92 : 1) : 0.94
                visible: opacity > 0.01
                enabled: shown && !root.transitioning

                Behavior on opacity { NumberAnimation { duration: 170 } }
                Behavior on scale { NumberAnimation { duration: 170; easing.type: Easing.OutCubic } }
                Behavior on color { ColorAnimation { duration: 120 } }
                Behavior on border.color { ColorAnimation { duration: 120 } }

                Icon {
                    anchors.centerIn: parent
                    name: "snowflake"
                    size: 16
                    strokeWidth: 2
                    color: frozenButton.on || frozenMouse.containsMouse ? Theme.accent : Theme.textMuted
                }

                // How many frozen projects are hidden right now.
                Rectangle {
                    objectName: "frozenBadge"
                    anchors { right: parent.right; top: parent.top; rightMargin: -4; topMargin: -4 }
                    width: Math.max(14, badgeText.implicitWidth + 8)
                    height: 14
                    radius: 7
                    color: Theme.alpha(Theme.text, 0.2)
                    visible: !frozenButton.on && root.frozenProjectCount > 0
                    Text {
                        id: badgeText
                        font.hintingPreference: Font.PreferDefaultHinting
                        renderType: Text.NativeRendering
                        anchors.centerIn: parent
                        text: root.frozenProjectCount
                        color: Theme.text
                        font.family: Theme.font
                        font.pixelSize: 8 * Theme.fontScale
                        font.weight: Font.Bold
                    }
                }

                MouseArea {
                    id: frozenMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: root.showFrozenProjects = !root.showFrozenProjects
                }
            }

            Rectangle {
                id: newButton
                anchors { right: parent.right; verticalCenter: parent.verticalCenter }
                width: 78; height: 30
                radius: 10
                color: newMouse.containsMouse ? "#2A93FF" : Theme.accent
                opacity: root.pageKind === "projects" ? 1 : 0
                scale: root.pageKind === "projects"
                    ? (newMouse.pressed ? 0.95 : 1) : 0.94
                visible: opacity > 0.01
                enabled: root.pageKind === "projects" && !root.transitioning

                Behavior on opacity { NumberAnimation { duration: 170 } }
                Behavior on scale { NumberAnimation { duration: 170; easing.type: Easing.OutCubic } }
                Behavior on color { ColorAnimation { duration: 120 } }

                Row {
                    anchors.centerIn: parent
                    spacing: 5
                    Icon {
                        anchors.verticalCenter: parent.verticalCenter
                        name: "plus"
                        size: 12
                        strokeWidth: 2.3
                        color: "white"
                    }
                    Text {
                        font.hintingPreference: Font.PreferDefaultHinting
                        renderType: Text.NativeRendering
                        anchors.verticalCenter: parent.verticalCenter
                        text: "New"
                        color: "white"
                        font.family: Theme.font
                        font.pixelSize: 10 * Theme.fontScale
                        font.weight: Font.DemiBold
                    }
                }
                MouseArea {
                    id: newMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: root.openNewProject()
                }
            }
        }

        // The two lines of text in the bar. Each is a real item that stays
        // where it is: the current words fade in while the previous ones fade
        // out, in place, so nothing in the bar ever moves.
        component HeaderLine: Text {
            renderType: Text.NativeRendering
            id: line
            property real alpha: 1
            property real restY: 0

            anchors { left: parent.left; right: parent.right; top: parent.top; topMargin: restY }
            opacity: alpha
            visible: opacity > 0.01 && text !== ""
            elide: Text.ElideRight
            font.family: Theme.font
        }

        // Title block: the words cross-fade on each page change.
        Item {
            id: titleBlock
            anchors {
                left: leftSlot.right; leftMargin: 10
                right: rightSlot.left; rightMargin: 8
                verticalCenter: parent.verticalCenter
            }
            height: 38
            clip: true
            // While the words fade or the block slides to make room for the
            // back arrow, draw it as one texture so the text does not shimmer.
            layer.enabled: titleAnim.running || subAnim.running
            layer.smooth: true
            layer.textureSize: Qt.size(Math.ceil(width * root.dpr), Math.ceil(height * root.dpr))

            HeaderLine {
                id: headerTitlePrev
                text: root.prevTitle
                alpha: root.titlePrevAlpha
                restY: 1
                color: Theme.text
                font.pixelSize: 16 * Theme.fontScale
                font.weight: Font.DemiBold
            }

            HeaderLine {
                id: headerTitle
                text: root.shownTitle
                alpha: root.titleCurAlpha
                restY: 1
                color: Theme.text
                font.pixelSize: 16 * Theme.fontScale
                font.weight: Font.DemiBold
            }

            HeaderLine {
                id: headerSubtitlePrev
                text: root.prevSub
                alpha: root.subPrevAlpha
                restY: 21
                color: Theme.textMuted
                font.pixelSize: 10 * Theme.fontScale
                maximumLineCount: 1
            }

            HeaderLine {
                id: headerSubtitle
                text: root.shownSub
                alpha: root.subCurAlpha
                restY: 21
                color: Theme.textMuted
                font.pixelSize: 10 * Theme.fontScale
                maximumLineCount: 1
            }
        }

        // Hairline under the header: faint at the ends, clearer in the middle.
        Rectangle {
            anchors { left: parent.left; right: parent.right; bottom: parent.bottom }
            height: 1
            gradient: Gradient {
                orientation: Gradient.Horizontal
                GradientStop { position: 0.0; color: Theme.alpha(Theme.text, 0.035) }
                GradientStop { position: 0.5; color: Theme.alpha(Theme.text, 0.10) }
                GradientStop { position: 1.0; color: Theme.alpha(Theme.text, 0.035) }
            }
        }
    }

    // ---- sliding page host ----

    Item {
        id: pageHost
        anchors {
            left: parent.left; right: parent.right
            top: header.bottom; bottom: parent.bottom
        }
        clip: true

        // The pages live in one holder so the month popup can slide the whole
        // timeline down and out of the way (and back) without resizing it.
        Item {
            id: pageStack
            objectName: "pageStack"
            width: pageHost.width
            height: pageHost.height
            y: monthPopup.reveal * monthPopup.shift

        Repeater {
            id: pageRepeater
            // A ListModel that only ever grows or shrinks at the end. Giving
            // the Repeater the array (or its length) would destroy and rebuild
            // every page on each change, the timeline included, replaying its
            // entry animations and losing its scroll position.
            model: pageModel
            delegate: Item {
                id: pageSlot
                required property int index
                readonly property var desc: root.pages[index] || ({ kind: "timeline" })
                readonly property bool isActive: index === root.activeIndex && !root.transitioning
                readonly property alias pageItem: loader.item
                readonly property bool hidden: desc.hidden === true

                width: pageHost.width
                height: pageHost.height
                // Every page is placed from the one number navPos: a page is
                // always exactly (its slot - navPos) pages from the middle.
                x: root.snap((root.slotOf(index) - root.navPos) * pageHost.width)
                // While a page moves it is drawn as one texture: text drawn
                // straight onto a moving item is re-snapped to the pixel grid
                // every frame, which shimmers and blinks.
                layer.enabled: root.transitioning
                layer.smooth: true
                // One texel per device pixel, so the texture is shown 1:1 and
                // stays as sharp as live text.
                layer.textureSize: Qt.size(Math.ceil(width * root.dpr), Math.ceil(height * root.dpr))
                enabled: isActive
                // At rest only the page on screen is there. While moving, every
                // page stays there (the ones off to the side cost nothing), so
                // nothing appears or disappears in the middle of the move.
                visible: !hidden && (root.transitioning || index === root.activeIndex)

                Loader {
                    id: loader
                    anchors.fill: parent
                    sourceComponent: {
                        const kind = pageSlot.desc && pageSlot.desc.kind
                        if (kind === "projects")
                            return projectsComp
                        if (kind === "project" || kind === "module")
                            return projectComp
                        if (kind === "newProject")
                            return newProjectComp
                        if (kind === "settings")
                            return settingsComp
                        return timelineComp
                    }
                    onLoaded: {
                        item.controller = root
                        item.pageData = Qt.binding(function () { return pageSlot.desc })
                        if (item.pageActive !== undefined)
                            item.pageActive = Qt.binding(function () { return pageSlot.isActive })
                        Qt.callLater(root.refreshTree)
                    }
                }
            }
        }

        // The fixed path tree. It does not belong to any page: the pages slide
        // under it and it only gains or loses rows.
        SchedulerPathTree {
            id: pathTree
            x: 14
            y: 10
            z: 10
            width: pageHost.width - 28
            nodes: root.treeNodes.length > 1 ? root.treeNodes : []
            interactive: !root.transitioning
            onActivated: (node, index) => root.treeActivate(node, index)
        }
        }
    }

    Component {
        id: timelineComp
        SchedulerTimeline { }
    }
    Component {
        id: projectsComp
        SchedulerProjects { }
    }
    Component {
        id: projectComp
        SchedulerProject { }
    }
    Component {
        id: newProjectComp
        SchedulerNewProject { }
    }
    Component {
        id: settingsComp
        SchedulerSettings { }
    }

    // Month picker. Covers the page area only, so the header (and the tile
    // that opens it) stays usable; below the context menu.
    SchedulerMonthPopup {
        id: monthPopup
        anchors {
            left: parent.left; right: parent.right
            top: header.bottom; bottom: parent.bottom
        }
        z: 90
        // Nothing of the calendar may draw above the page area: while it
        // slides in it stays hidden behind the header and emerges from its
        // lower edge.
        clip: true
        controller: root
        selectedKey: root.selectedDayKey
        onDaySelected: key => root.goToDay(key)
    }

    // Day chooser for the item menu. Covers the whole card (header included),
    // above the month picker and below the context menu.
    SchedulerDayPicker {
        id: dayPicker
        objectName: "dayPicker"
        anchors.fill: parent
        z: 95
        controller: root
    }

    // Shared right-click menu, above every page and the header.
    SchedulerContextMenu {
        id: ctxMenu
        anchors.fill: parent
        z: 100
        onTriggered: id => {
            const h = root.menuHandler
            root.menuHandler = null
            if (h)
                h(id)
        }
    }

    // A quiet scroll hint rail is provided by each scrolling page; the card
    // itself carries no chrome because PopupHost draws the shared frame.
}
