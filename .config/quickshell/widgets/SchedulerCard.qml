import QtQuick
import ".."
import "SchedulerUtils.js" as SchedulerUtils

// Scheduler popup. All sections live in one fixed-size column and slide
// horizontally inside a clipped body, while the header stays put and only
// swaps its title and actions. The timeline page is always the root of the
// stack, so going back never loses the day you were looking at.
//
// Opening a timeline block is a morph, not a slide and not a flight of a copy.
// Every piece of the block exists exactly once, before, during and after:
//
//   the box     the element of the new page that stands for the block (a task
//               row, or the summary card of a module or project) is lifted into
//               a flight layer, starts at the block's place and size wearing the
//               block's skin, and moves and resizes to its own place. Its own
//               look fades in under the skin, its own marks (status circle, due
//               chip, percentage, progress bar) fade in on it as it grows. When
//               it has landed it is put back in its slot.
//   the name    the one piece of text both ends share is a real text item that
//               travels: a task's name is the row's own title; a module's or
//               project's name is the header's own title, which flies out of the
//               block into the bar and grows from the block's size to the
//               header's. The words that were in the header slide out as it
//               arrives.
//   the rest    the page being left drifts back and fades, the new page rises
//               into place and fades in, both as functions of the same clock.
//
// The clock is `heroM` (0 = the block, 1 = the page). Going back runs the same
// morph with `heroM` falling from 1 to 0: the header's back arrow, the
// timeline button and Escape all fold the element into its block again. Only
// when there is nothing to land on (the block is not on the day shown, or the
// page no longer holds the element) is the plain cross-fade (goHome) or slide
// used instead.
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
    property int activeIndex: 0
    property real slideOffset: 0
    property bool transitioning: false
    property bool pendingPop: false
    property var pendingReplace: null

    // ---- block morph (timeline block <-> its page) ----
    // heroP is linear time, 0..1. The geometry of the moving element follows
    // heroE, heroP through a standard ease (it leaves gently, travels at pace
    // and lands softly, so every stage of the move can be followed); heroM turns that into "how much of the page is there": 0 is the
    // block, 1 is the page, whichever way the morph runs. Everything else is a
    // smooth ramp of heroM, overlapped on purpose so nothing is ever fully gone
    // or fully there for a frame:
    //   0.00-0.30  the timeline fades (and drifts back)
    //   0.12-0.55  the page fades in while it rises into place
    //   0.00-0.50  the element's own box replaces the block's
    //   0.42-0.90  the element's own marks come in
    // and, in time rather than in heroM, the real block dissolves for the first
    // tenth of the flight (and comes back for the last tenth of the way home)
    // under the element that stands exactly where it is.
    property bool heroActive: false
    property bool heroReverse: false
    property real heroP: 0
    readonly property real heroE: SchedulerUtils.cubicBezier(0.4, 0, 0.2, 1, heroP)
    readonly property real heroM: !heroActive ? 1 : (heroReverse ? 1 - heroE : heroE)
    property bool heroReady: false
    property int heroFromIndex: 0
    property var heroSource: null
    property var heroPage: null
    property string heroKind: ""
    property string heroRef: ""
    // The block the open pages came from: { kind, ref, blockId }. Kept while
    // those pages are on the stack so the way back can fly to the same block.
    property var heroMemo: null
    // The two ends of the morph in the card's coordinates: the block and the
    // slot of the element on the page.
    property rect heroFrom: Qt.rect(0, 0, 0, 0)
    property rect heroTo: Qt.rect(0, 0, 0, 0)
    // The block's name as the header has to start from it, in the card's
    // coordinates ({ x, y, px, w, color, weight }); null unless the name is the
    // header's (module and project blocks). `titleFly` says which of the
    // header's two titles carries it: "cur" going in, "prev" coming back.
    property var heroTitleStart: null
    property string titleFly: ""
    readonly property real timelineOpacity: 1 - SchedulerUtils.smoothRamp(heroM, 0, 0.30)
    readonly property real detailOpacity: SchedulerUtils.smoothRamp(heroM, 0.12, 0.55)
    readonly property real heroOldOpacity: heroReverse ? detailOpacity : timelineOpacity
    readonly property real heroNewOpacity: heroReverse ? timelineOpacity : detailOpacity
    // How the two pages move while they cross-fade. Zero while the target is
    // being measured, so the element lands on the final position.
    readonly property bool heroMoving: heroActive && heroReady
    readonly property real detailRise: heroMoving ? 12 * (1 - SchedulerUtils.smoothRamp(heroM, 0, 0.5)) : 0
    readonly property real detailScale: heroMoving ? 0.985 + 0.015 * SchedulerUtils.smoothRamp(heroM, 0, 0.6) : 1
    readonly property real timelineLift: heroMoving ? -8 * SchedulerUtils.smoothRamp(heroM, 0, 0.35) : 0
    readonly property real timelineScale: heroMoving ? 1 - 0.02 * SchedulerUtils.smoothRamp(heroM, 0, 0.4) : 1
    // How much of the real block shows: it dissolves under its stand-in.
    readonly property real heroBlockAlpha: !heroActive ? 1
        : heroReverse ? SchedulerUtils.smoothRamp(heroP, 0.9, 1)
        : 1 - SchedulerUtils.smoothRamp(heroP, 0, 0.1)
    onHeroBlockAlphaChanged: {
        if (heroActive && heroSource && heroSource.item && heroSource.blockId !== undefined)
            heroSource.item.heroReveal = heroBlockAlpha
    }
    // ---- home transition (any page -> the timeline) ----
    // activeIndex drops to 0 at once (so the header already shows the timeline)
    // while the page being left stays on screen and cross-fades with the
    // timeline. homeP is linear time, 0..1.
    property bool homeActive: false
    property real homeP: 0
    property int homeFromIndex: 0
    // The page the home / path transition lands on (0 = the timeline).
    property int homeToIndex: 0
    readonly property bool canGoHome: (pageKind === "project" || pageKind === "module") && !transitioning

    // A page-level overlay (the timeline's "Add to timeline" sheet) that wants
    // Escape before the card navigates back. It must have a close() method.
    property var overlay: null

    // Multi-select (tasks and modules on a project page). The page that is
    // selecting registers itself as `selectionOwner` (it must have a
    // `selecting` flag and an exitSelection() method) and keeps
    // `selectionCount` current. The header shows the count, Escape and the
    // back arrow leave the mode before they navigate.
    property var selectionOwner: null
    property int selectionCount: 0
    readonly property bool selectionActive: selectionOwner !== null && selectionOwner.selecting === true

    function exitSelection() {
        if (selectionOwner && selectionOwner.exitSelection)
            selectionOwner.exitSelection()
    }

    ListModel { id: pageModel }

    function syncPageModel() {
        const n = pages ? pages.length : 0
        while (pageModel.count < n)
            pageModel.append({ slot: pageModel.count })
        while (pageModel.count > n)
            pageModel.remove(pageModel.count - 1)
    }
    onPagesChanged: syncPageModel()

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
            const n = SchedulerData.projects.length
            return n === 0 ? "No projects yet" : n + (n === 1 ? " project" : " projects")
        }
        if (pageKind === "newProject")
            return "Set up a new workspace"
        if (pageKind === "settings")
            return "Data, backup and timeline"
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
    // end on it. Cleared together with heroMemo.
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

    function stopAnimations() {
        heroAnim.stop()
        endHero()
        navAnim.stop()
        swapAnim.stop()
        titleAnim.stop()
        subAnim.stop()
        homeAnim.stop()
        homeActive = false
        homeP = 0
    }

    function reset() {
        ctxMenu.close()
        if (overlay)
            overlay.close()
        exitSelection()
        stopAnimations()
        transitioning = false
        pendingPop = false
        pendingReplace = null
        slideOffset = 0
        activeIndex = 0
        pages = [{ kind: "timeline" }]
        heroMemo = null
        focusTaskId = ""
        inputFocused = false
        pageHost.opacity = 1
        prevTitle = ""
        prevSub = ""
        shownTitle = titleText
        shownSub = subtitleText
        settleHeaderText()
        selectedDayKey = SchedulerUtils.keyForOffset(0)
        session = session + 1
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

    function pushPages(descs) {
        if (transitioning || !descs || descs.length === 0)
            return
        const next = pages.concat(descs)
        slideOffset = 1
        pages = next
        activeIndex = next.length - 1
        transitioning = true
        pendingPop = false
        inputFocused = false
        navAnim.from = 1
        navAnim.to = 0
        navAnim.restart()
    }

    function pushPage(desc) {
        pushPages([desc])
    }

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
        closeMenu()
        // From the page a timeline block opened, the way back is the way in.
        if (activeIndex === 1 && heroMemo && startReverseHero(1))
            return
        pendingPop = true
        transitioning = true
        navAnim.from = 0
        navAnim.to = 1
        navAnim.restart()
    }

    // Jump back to the timeline from any depth. The pages in between are
    // dropped; the timeline keeps the day it was showing.
    function goHome() {
        if (transitioning || activeIndex <= 0)
            return
        closeMenu()
        if (overlay)
            overlay.close()
        exitSelection()
        // Fly the element back into its block when there is one to land on.
        if (heroMemo && startReverseHero(activeIndex))
            return
        homeFromIndex = activeIndex
        homeToIndex = 0
        homeP = 0
        homeActive = true
        transitioning = true
        pendingPop = false
        inputFocused = false
        activeIndex = 0
        homeAnim.restart()
    }

    // Go to an earlier page of the stack, `index` levels from the bottom. One
    // level up slides back like the old back arrow did; further up the page
    // gives way to the target the way going home does, with the pages in
    // between dropped once it has landed.
    function goToPage(index) {
        if (transitioning || index < 0 || index >= activeIndex)
            return
        if (index === 0) {
            goHome()
            return
        }
        closeMenu()
        if (overlay)
            overlay.close()
        exitSelection()
        if (index === activeIndex - 1) {
            back()
            return
        }
        homeFromIndex = activeIndex
        homeToIndex = index
        homeP = 0
        homeActive = true
        transitioning = true
        pendingPop = false
        inputFocused = false
        activeIndex = index
        homeAnim.restart()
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

    function finishHome() {
        homeAnim.stop()
        const to = Math.max(0, Math.min(homeToIndex, pages.length - 1))
        pages = pages.slice(0, to + 1)
        activeIndex = to
        slideOffset = 0
        homeActive = false
        homeP = 0
        transitioning = false
        inputFocused = false
        forceActiveFocus()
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
            slideOffset = 0
        }
        // Set before the pages open: the morph measures where it lands, and
        // the path tree's height (it ends on this task) is part of that.
        focusTaskId = taskToFocus
        if (source && source.item && pageKind === "timeline")
            pushHero(descs, kind, ref, source)
        else
            pushPages(descs)
    }

    // How a block looks (and where its words stand) when its source did not
    // describe itself: the plain look, with the title and the time line where
    // a regular block puts them.
    function plainBlockStyle(src, hover) {
        const past = src.past === true
        const color = String(src.color || Theme.accent)
        const style = {
            radius: 11,
            c0: SchedulerUtils.colorAlpha(color, past ? (hover ? 0.2 : 0.13) : (hover ? 0.42 : 0.30)),
            c1: SchedulerUtils.colorAlpha(color, past ? (hover ? 0.1 : 0.05) : (hover ? 0.22 : 0.13)),
            border: hover ? SchedulerUtils.lighten(color, 0.25) : SchedulerUtils.colorAlpha(color, 0.48),
            opacity: 1,
            bar: { x: 1, w: 3, top: 6, color: SchedulerUtils.lighten(color, 0.12), on: !past },
            title: { text: String(src.title || ""), x: 12, y: 7, w: Math.max(0, (src.w || 0) - 21), px: 12,
                     color: past ? String(Theme.textMuted) : String(Theme.text),
                     weight: Font.DemiBold, strike: src.done === true },
            lines: [], glyph: null, bell: null
        }
        if ((src.h || 0) >= 54 && src.subtitle)
            style.lines.push({ text: String(src.subtitle), x: 12, y: 25, w: Math.max(0, (src.w || 0) - 21), px: 10,
                               color: String(Theme.alpha(Theme.text, past ? 0.4 : 0.66)),
                               weight: Font.Normal, strike: false })
        return style
    }

    // Open the pages for a block with the morph. The new page is created at
    // once but kept out of sight; in this same frame (its rows have been laid
    // out) the element to land on is measured and the morph starts.
    function pushHero(descs, kind, ref, source) {
        const p = source.item.mapToItem(root, source.x, source.y)
        heroFrom = Qt.rect(p.x, p.y, source.w, source.h)
        heroTo = heroFrom
        heroSource = source
        heroKind = kind
        heroRef = ref
        heroPage = null
        heroReady = false
        heroReverse = false
        heroP = 0
        heroFromIndex = activeIndex
        const next = pages.concat(descs)
        slideOffset = 0
        pages = next
        activeIndex = next.length - 1
        heroActive = true
        transitioning = true
        pendingPop = false
        inputFocused = false
        closeMenu()
        heroMemo = source.blockId !== undefined ? { kind: kind, ref: ref, blockId: source.blockId } : null
        // The new page already exists and has its size, so the morph can be
        // measured and started in this same frame: no frame passes in which
        // the header has changed but nothing on the page has moved yet.
        startHero()
    }

    // Keep a block dissolved under its stand-in (reveal 0..1), or give it back.
    function holdBlock(source, reveal) {
        if (!source || !source.item || source.blockId === undefined)
            return
        source.item.heroHideId = source.blockId
        source.item.heroReveal = reveal
    }

    function releaseBlock(source) {
        if (!source || !source.item || source.blockId === undefined)
            return
        source.item.heroHideId = ""
        source.item.heroReveal = 1
    }

    // The block's name, placed for the header: card coordinates, or null when
    // the name is not the header's (a task's name stays in its row).
    function headerTitleStart(kind, blockRect, style) {
        // Nothing travels outside the box: the name stays inside it.
        return null
    }

    // Where the header's title stands at rest, in the card's coordinates.
    function headerTitleHome() {
        const q = titleBlock.mapToItem(root, 0, 1)
        return Qt.point(q.x, q.y)
    }

    function startHero() {
        const slot = pageRepeater.itemAt(activeIndex)
        const page = slot ? slot.pageItem : null
        const target = page && page.heroTarget ? page.heroTarget(heroKind, heroRef) : null
        if (!target || !target.item || !target.body) {
            // Nothing on the new page to land on: fall back to the slide.
            endHero()
            slideOffset = 1
            navAnim.from = 1
            navAnim.to = 0
            navAnim.restart()
            return
        }
        const q = target.item.mapToItem(root, 0, 0)
        heroTo = Qt.rect(q.x, q.y, target.item.width, target.item.height)
        // The block as it looks under the pointer is where the morph starts.
        const style = heroSource.styleHover ? heroSource.styleHover : plainBlockStyle(heroSource, true)
        const h = header.height
        const began = page.heroBegin(heroKind, heroRef, heroLayer,
            Qt.rect(heroFrom.x, heroFrom.y - h, heroFrom.width, heroFrom.height),
            Qt.rect(heroTo.x, heroTo.y - h, heroTo.width, heroTo.height), style)
        if (!began) {
            endHero()
            slideOffset = 1
            navAnim.from = 1
            navAnim.to = 0
            navAnim.restart()
            return
        }
        heroPage = page
        heroTitleStart = headerTitleStart(heroKind, heroFrom, style)
        titleFly = heroTitleStart ? "cur" : ""
        // The block steps aside under its stand-in.
        holdBlock(heroSource, heroBlockAlpha)
        heroAnim.duration = 640
        heroReady = true
        heroAnim.restart()
        // The header words already started fading when the page changed;
        // restarting that here is what used to make them jump.
    }

    // The way back: fold the element on page `fromIndex` into the timeline
    // block it was opened from. Returns false (and changes nothing) when there
    // is nothing to land on; the caller then falls back to the cross-fade or
    // slide.
    function startReverseHero(fromIndex) {
        const memo = heroMemo
        if (!memo || fromIndex <= 0 || fromIndex >= pages.length)
            return false
        const slot = pageRepeater.itemAt(fromIndex)
        const page = slot ? slot.pageItem : null
        const tlSlot = pageRepeater.itemAt(0)
        const tlPage = tlSlot ? tlSlot.pageItem : null
        if (!page || !tlPage || !page.heroTarget || !page.heroBegin || !tlPage.heroBlockSource)
            return false
        const target = page.heroTarget(memo.kind, memo.ref)
        if (!target || !target.item || !target.body)
            return false
        const src = tlPage.heroBlockSource(memo.blockId)
        if (!src)
            return false
        // Put the pages where the morph keeps them (both at x = 0) before
        // measuring: until then the timeline is parked a page to the left.
        slideOffset = 0
        pendingPop = false
        inputFocused = false
        transitioning = true
        heroReverse = true
        heroP = 0
        heroReady = false
        heroActive = true
        heroFromIndex = fromIndex
        // The header already shows the timeline; the page being left stays on
        // screen (heroFromIndex) until the morph is over.
        activeIndex = 0
        const a = target.item.mapToItem(root, 0, 0)
        const b = src.item.mapToItem(root, src.x, src.y)
        // The way back lands on the block as it looks at rest.
        const style = src.styleRest ? src.styleRest : plainBlockStyle(src, false)
        const h = header.height
        const pageRect = Qt.rect(a.x, a.y - h, target.item.width, target.item.height)
        const blockRect = Qt.rect(b.x, b.y - h, src.w, src.h)
        if (!page.heroBegin(memo.kind, memo.ref, heroLayer, blockRect, pageRect, style)) {
            // Cannot happen (the target was just found); undo anyway.
            heroActive = false
            heroReverse = false
            activeIndex = fromIndex
            transitioning = false
            return false
        }
        heroFrom = Qt.rect(a.x, a.y, target.item.width, target.item.height)
        heroTo = Qt.rect(b.x, b.y, src.w, src.h)
        heroSource = src
        heroKind = memo.kind
        heroRef = memo.ref
        heroPage = page
        // The block stays dissolved under the element until it has landed.
        holdBlock(src, heroBlockAlpha)
        heroTitleStart = headerTitleStart(memo.kind, heroTo, style)
        titleFly = heroTitleStart ? "prev" : ""
        heroAnim.duration = 600
        heroReady = true
        heroAnim.restart()
        return true
    }

    function endHero() {
        releaseBlock(heroSource)
        if (heroPage)
            heroPage.heroEnd()
        heroPage = null
        heroActive = false
        heroReady = false
        heroReverse = false
        heroSource = null
        heroTitleStart = null
        titleFly = ""
        heroP = 0
    }

    function finishHero() {
        const reverse = heroReverse
        endHero()
        if (reverse) {
            // Back on the timeline: the pages that were left are dropped.
            pages = [pages[0]]
            activeIndex = 0
            slideOffset = 0
            heroMemo = null
            focusTaskId = ""
        }
        transitioning = false
        inputFocused = false
        forceActiveFocus()
    }

    function projectCreated(id) {
        if (!id || transitioning)
            return
        pendingReplace = { kind: "project", projectId: id, moduleId: "" }
        transitioning = true
        swapAnim.restart()
    }

    function finishReplace() {
        if (!pendingReplace)
            return
        const next = pages.slice(0, pages.length - 1)
        next.push(pendingReplace)
        pendingReplace = null
        slideOffset = 0
        pages = next
        activeIndex = next.length - 1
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
    onActiveIndexChanged: {
        if (activeIndex === 0 && !heroActive) {
            heroMemo = null
            focusTaskId = ""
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
        const animate = active || heroActive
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
        const animate = active || heroActive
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
        if (ctxMenu.opened) {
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

    NumberAnimation {
        id: heroAnim
        target: root
        property: "heroP"
        from: 0
        to: 1
        duration: 640
        easing.type: Easing.Linear
        onFinished: root.finishHero()
    }

    NumberAnimation {
        id: homeAnim
        target: root
        property: "homeP"
        from: 0
        to: 1
        duration: 340
        easing.type: Easing.Linear
        onFinished: root.finishHome()
    }

    NumberAnimation {
        id: navAnim
        target: root
        property: "slideOffset"
        duration: 340
        easing.type: Easing.OutCubic

        onFinished: {
            if (root.pendingPop) {
                const next = root.pages.slice(0, root.pages.length - 1)
                root.pages = next
                root.activeIndex = Math.max(0, next.length - 1)
                root.slideOffset = 0
                root.pendingPop = false
            }
            root.transitioning = false
            root.inputFocused = false
            root.forceActiveFocus()
        }
    }

    SequentialAnimation {
        id: swapAnim
        NumberAnimation {
            target: pageHost
            property: "opacity"
            from: 1
            to: 0
            duration: 110
            easing.type: Easing.InQuad
        }
        ScriptAction { script: root.finishReplace() }
        NumberAnimation {
            target: pageHost
            property: "opacity"
            from: 0
            to: 1
            duration: 200
            easing.type: Easing.OutCubic
        }
        onFinished: root.transitioning = false
    }

    // Cross-fade of the header words: the old ones ease out while the new
    // ones ease in, overlapping a little so there is never a hard cut and
    // never a moment where both are fully visible on top of each other.
    ParallelAnimation {
        id: titleAnim
        NumberAnimation {
            target: root; property: "titlePrevAlpha"
            to: 0; duration: 220; easing.type: Easing.InOutSine
        }
        SequentialAnimation {
            PauseAnimation { duration: 110 }
            NumberAnimation {
                target: root; property: "titleCurAlpha"
                to: 1; duration: 300; easing.type: Easing.InOutSine
            }
        }
    }

    ParallelAnimation {
        id: subAnim
        NumberAnimation {
            target: root; property: "subPrevAlpha"
            to: 0; duration: 220; easing.type: Easing.InOutSine
        }
        SequentialAnimation {
            PauseAnimation { duration: 110 }
            NumberAnimation {
                target: root; property: "subCurAlpha"
                to: 1; duration: 300; easing.type: Easing.InOutSine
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

        // Soft dark glass behind the title and the buttons. A low-opacity
        // vertical fade, a faint accent wash from the left, and a hairline of
        // light on the top edge.
        Rectangle {
            id: headerBackground
            anchors.fill: parent
            gradient: Gradient {
                orientation: Gradient.Vertical
                GradientStop { position: 0.0; color: Qt.rgba(0.04, 0.05, 0.09, 0.62) }
                GradientStop { position: 1.0; color: Qt.rgba(0.04, 0.05, 0.09, 0.34) }
            }

            Rectangle {
                anchors.fill: parent
                gradient: Gradient {
                    orientation: Gradient.Horizontal
                    GradientStop { position: 0.0; color: SchedulerUtils.colorAlpha(Theme.accent, 0.13) }
                    GradientStop { position: 0.55; color: SchedulerUtils.colorAlpha(Theme.accent, 0.03) }
                    GradientStop { position: 1.0; color: "#0A8B5CF6" }
                }
            }

            Rectangle {
                anchors { left: parent.left; right: parent.right; top: parent.top }
                height: 1
                color: Theme.alpha(Theme.text, 0.06)
            }
        }

        // Contact shadow on whatever slides out from under the bar.
        Rectangle {
            anchors { left: parent.left; right: parent.right; top: parent.bottom }
            height: 12
            gradient: Gradient {
                orientation: Gradient.Vertical
                GradientStop { position: 0.0; color: "#38000000" }
                GradientStop { position: 1.0; color: "#00000000" }
            }
        }

        // Left slot: calendar tile at root, back arrow on deeper pages.
        Item {
            id: leftSlot
            x: 12
            y: 15
            width: root.treeNav ? 0 : 34
            height: 34

            Behavior on width { NumberAnimation { duration: 170; easing.type: Easing.OutCubic } }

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
            // Timeline: Projects + gear. Project and module pages: just the
            // timeline button. Other pages keep the 96 px footprint.
            width: root.pageKind === "timeline" ? 134
                : (root.pageKind === "project" || root.pageKind === "module") ? 30 : 96
            height: 32

            Behavior on width { NumberAnimation { duration: 170; easing.type: Easing.OutCubic } }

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
                        renderType: Text.NativeRendering
                        anchors.verticalCenter: parent.verticalCenter
                        text: "Projects"
                        color: "white"
                        font.family: Theme.font
                        font.pixelSize: 10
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
                        renderType: Text.NativeRendering
                        anchors.verticalCenter: parent.verticalCenter
                        text: "New"
                        color: "white"
                        font.family: Theme.font
                        font.pixelSize: 10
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

        // The two lines of text in the bar. Each is a real item: the current
        // words fade in while the previous ones fade out, in place.
        // A module's or project's name, when a block opens into it, is the one
        // that travels: it leaves the block at the block's size and grows into
        // the bar (and, on the way back, the other way round).
        component HeaderLine: Text {
            renderType: Text.NativeRendering
            id: line
            property real px: 16
            // The line's own opacity while it is not carried by the morph.
            property real alpha: 1
            property bool outgoing: false
            // The card's morph carries this line.
            property bool fly: false
            property real restY: 0
            readonly property var st: fly ? root.heroTitleStart : null
            readonly property real m: root.heroM
            readonly property real s0: st ? st.px / px : 1
            // Re-measured whenever the card starts or ends carrying this line.
            readonly property point home: { const dep = line.st; return root.headerTitleHome() }

            anchors { left: parent.left; top: parent.top; topMargin: restY }
            width: st && st.w !== undefined
                ? (st.w + (parent.width - st.w) * m) / scale : parent.width
            transformOrigin: Item.TopLeft
            scale: st ? s0 + (1 - s0) * m : 1
            transform: Translate {
                x: line.st ? (line.st.x - line.home.x) * (1 - line.m) : 0
                y: line.st ? (line.st.y - line.home.y) * (1 - line.m)
                    : 0
            }
            // The words that leave are gone before the new ones are really
            // there, so the two never read on top of each other.
            opacity: st ? (outgoing ? 1 - SchedulerUtils.smoothRamp(root.heroP, 0.9, 1) : 1)
                : alpha
            visible: opacity > 0.01 && text !== ""
            elide: Text.ElideRight
            font.family: Theme.font
        }

        // Title block: the words cross-fade on each page change.
        Item {
            id: titleBlock
            anchors {
                left: leftSlot.right; leftMargin: root.treeNav ? 6 : 10
                right: rightSlot.left; rightMargin: 8
                verticalCenter: parent.verticalCenter
            }
            height: 38
            // The name that travels may not be cut by the bar's edges.
            clip: root.titleFly === ""

            HeaderLine {
                id: headerTitlePrev
                text: root.prevTitle
                outgoing: true
                alpha: root.titlePrevAlpha
                fly: root.titleFly === "prev"
                restY: 1
                color: st ? root.mixColor(st.color, Theme.text, m) : Theme.text
                font.pixelSize: 16
                font.weight: st && m < 0.5 ? st.weight : Font.DemiBold
            }

            HeaderLine {
                id: headerTitle
                text: root.shownTitle
                alpha: root.titleCurAlpha
                fly: root.titleFly === "cur"
                restY: 1
                color: st ? root.mixColor(st.color, Theme.text, m) : Theme.text
                font.pixelSize: 16
                font.weight: st && m < 0.5 ? st.weight : Font.DemiBold
            }

            HeaderLine {
                id: headerSubtitlePrev
                text: root.prevSub
                outgoing: true
                alpha: root.subPrevAlpha
                restY: 21
                px: 10
                color: Theme.textMuted
                font.pixelSize: 10
                maximumLineCount: 1
            }

            HeaderLine {
                id: headerSubtitle
                text: root.shownSub
                alpha: root.subCurAlpha
                restY: 21
                px: 10
                color: Theme.textMuted
                font.pixelSize: 10
                maximumLineCount: 1
            }
        }

        // Hairline under the header.
        Rectangle {
            anchors { left: parent.left; right: parent.right; bottom: parent.bottom }
            height: 1
            color: Theme.alpha(Theme.text, 0.07)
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
                readonly property bool heroOld: root.heroActive && index === root.heroFromIndex
                readonly property bool heroNew: root.heroActive && index === root.activeIndex
                readonly property bool homeOld: root.homeActive && index === root.homeFromIndex
                readonly property bool homeNew: root.homeActive && index === root.homeToIndex
                // In the morph the timeline is the page at the block's end of
                // it and every other page is the one at the element's end.
                readonly property bool heroTimeline: index === 0

                width: pageHost.width
                height: pageHost.height
                x: (heroOld || heroNew || homeOld || homeNew) ? 0
                    : (index - root.activeIndex) * width + root.slideOffset * pageHost.width
                y: (heroOld || heroNew) ? (heroTimeline ? root.timelineLift : root.detailRise)
                    : homeOld ? 10 * SchedulerUtils.smoothRamp(root.homeP, 0, 1)
                    : homeNew ? -6 * (1 - SchedulerUtils.smoothRamp(root.homeP, 0, 0.8)) : 0
                scale: (heroOld || heroNew) ? (heroTimeline ? root.timelineScale : root.detailScale) : 1
                opacity: (heroOld || heroNew) ? (heroTimeline ? root.timelineOpacity : root.detailOpacity)
                    : homeOld ? 1 - SchedulerUtils.smoothRamp(root.homeP, 0, 0.4)
                    : homeNew ? SchedulerUtils.smoothRamp(root.homeP, 0.25, 0.75) : 1
                enabled: isActive
                visible: root.heroActive ? (heroOld || heroNew)
                    : root.homeActive ? (homeOld || homeNew)
                    : Math.abs(index - root.activeIndex + root.slideOffset) < 1.99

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
                    }
                }
            }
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

    // The flight layer: the element that morphs from (or into) a timeline block
    // is moved in here for the length of the morph, so that no page's clip or
    // fade touches it. It covers the page area only, so what moves can never
    // draw over the header, and it is above both pages and the calendar.
    Item {
        id: heroLayer
        objectName: "heroLayer"
        x: 0
        y: header.height
        width: root.width
        height: root.height - header.height
        clip: true
        z: 80
        visible: root.heroActive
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
