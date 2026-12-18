import QtQuick
import ".."
import "SchedulerUtils.js" as SchedulerUtils

// Scheduler popup. All sections live in one fixed-size column and slide
// horizontally inside a clipped body, while the header stays put and only
// swaps its title and actions. The timeline page is always the root of the
// stack, so going back never loses the day you were looking at.
//
// Opening a timeline block uses a container-transform (hero) transition
// instead of the slide: a copy of the block stays on screen and morphs into the
// element that stands for it on the new page (a task row, or the module/project
// summary card). The box, the words inside it, the page fading out and the page
// fading in are one orchestration, all driven by the same clock (see heroP).
//
// Going back to the timeline plays the same transition in reverse: the header's
// timeline button, the back arrow and Escape all fly the element on the page
// back into its block, while the page fades out and the timeline fades in. Only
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

    // ---- hero transition (timeline block <-> its page) ----
    // heroP is linear time, 0..1. The copy's geometry, and the words inside
    // it, follow heroE, which is heroP through an emphasized ease (fast out of
    // the start, long soft landing). Everything else is a smooth ramp of
    // heroP, overlapped on purpose so nothing is ever fully gone or fully there
    // for a frame. Going to a page (heroReverse false):
    //   0.00-0.30  the timeline fades out (the copy's own words 0.00-0.34)
    //   0.12-0.55  the new page fades in while it rises into place
    //   0.30-0.62  the words of the element being landed on fade in
    //   0.45-0.80  the real element on the new page is revealed
    //   0.78-1.00  the copy fades off the revealed element
    // Coming back (heroReverse true) the page being left fades out over
    // 0.00-0.35, the timeline fades in over 0.15-0.60 and the real block is
    // revealed over 0.45-0.80; the rest is the same.
    property bool heroActive: false
    property bool heroReverse: false
    property real heroP: 0
    readonly property real heroE: SchedulerUtils.cubicBezier(0.2, 0, 0, 1, heroP)
    property bool heroReady: false
    property int heroFromIndex: 0
    property var heroSource: null
    property var heroPage: null
    property string heroKind: ""
    property string heroRef: ""
    // The block the open pages came from: { kind, ref, blockId }. Kept while
    // those pages are on the stack so the way back can fly to the same block.
    property var heroMemo: null
    // The two ends of the flight in the card's coordinates, and how the
    // element looks (and where its words stand) at each end.
    property rect heroFrom: Qt.rect(0, 0, 0, 0)
    property rect heroTo: Qt.rect(0, 0, 0, 0)
    property real heroToRadius: 13
    property var heroStart: null
    property var heroEnd: null
    readonly property real heroOldOpacity: 1 - SchedulerUtils.smoothRamp(heroP, 0, heroReverse ? 0.35 : 0.30)
    readonly property real heroNewOpacity: heroReverse
        ? SchedulerUtils.smoothRamp(heroP, 0.15, 0.6)
        : SchedulerUtils.smoothRamp(heroP, 0.12, 0.55)
    // How much of the element being landed on is revealed (the page's own
    // element going forward, the real block coming back).
    // The real element stays hidden for the whole flight and takes over in
    // the very frame the copy leaves: there is never a second box or a second
    // set of words on screen.
    readonly property real heroReveal: heroP >= 0.999 ? 1 : 0
    // How far the new page still has to rise (px). Zero while the target is
    // being measured, so the copy lands on the final position, and zero on the
    // way back.
    readonly property real heroRise: heroActive && heroReady && !heroReverse
        ? 12 * (1 - SchedulerUtils.smoothRamp(heroP, 0, 0.5)) : 0
    onHeroRevealChanged: {
        if (!heroActive)
            return
        if (heroReverse) {
            if (heroSource && heroSource.item)
                heroSource.item.heroReveal = heroReveal
        } else if (heroPage) {
            heroPage.heroReveal = heroReveal
        }
    }
    // ---- home transition (any page -> the timeline) ----
    // activeIndex drops to 0 at once (so the header already shows the timeline)
    // while the page being left stays on screen and cross-fades with the
    // timeline. homeP is linear time, 0..1.
    property bool homeActive: false
    property real homeP: 0
    property int homeFromIndex: 0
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

    property real titleReveal: 0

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
        inputFocused = false
        pageHost.opacity = 1
        titleReveal = 1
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
        homeP = 0
        homeActive = true
        transitioning = true
        pendingPop = false
        inputFocused = false
        activeIndex = 0
        homeAnim.restart()
    }

    function finishHome() {
        homeAnim.stop()
        pages = [pages[0]]
        activeIndex = 0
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
            sub: null, lead: null, bell: null
        }
        if ((src.h || 0) >= 54 && src.subtitle)
            style.sub = { text: String(src.subtitle), x: 12, y: 25, w: Math.max(0, (src.w || 0) - 21), px: 10,
                          color: String(Theme.alpha(Theme.text, past ? 0.4 : 0.66)),
                          weight: Font.Normal, strike: false }
        return style
    }

    // The same for the element a page offers to land on, when the page cannot
    // describe it.
    function plainTargetStyle(target) {
        return {
            radius: target && target.radius !== undefined ? Number(target.radius) : 13,
            c0: Theme.surface, c1: Theme.surface, border: Theme.alpha(Theme.text, 0.06), opacity: 1,
            bar: null, title: null, sub: null, lead: null, bell: null
        }
    }

    // Open the pages for a block with the hero transition. The new page is
    // created at once but kept invisible; a moment later (when its rows have
    // been laid out) the element to land on is measured and the flight starts.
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
        heroStart = null
        heroEnd = null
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
        // The new page already exists and has its size, so the flight can be
        // measured and started in this same frame: no frame passes in which
        // the header has changed but nothing on the page has moved yet.
        startHero()
    }

    // Keep a block hidden (reveal 0) or show it again (reveal 1). The copy
    // stands in for it while it is hidden.
    function holdBlock(source, reveal) {
        if (!source || !source.item || source.blockId === undefined)
            return
        source.item.heroHideId = reveal >= 1 ? "" : source.blockId
        source.item.heroReveal = reveal
    }

    function startHero() {
        const slot = pageRepeater.itemAt(activeIndex)
        const page = slot ? slot.pageItem : null
        const target = page && page.heroTarget ? page.heroTarget(heroKind, heroRef) : null
        if (!target) {
            // Nothing on the new page to land on: fall back to the slide.
            endHero()
            slideOffset = 1
            navAnim.from = 1
            navAnim.to = 0
            navAnim.restart()
            return
        }
        const q = target.mapToItem(root, 0, 0)
        heroTo = Qt.rect(q.x, q.y, target.width, target.height)
        heroToRadius = target.radius !== undefined ? Number(target.radius) : 13
        heroPage = page
        // The block as it looks under the pointer is where the copy starts;
        // the element on the page is where it lands.
        heroStart = heroSource.styleHover ? heroSource.styleHover : plainBlockStyle(heroSource, true)
        const described = page.heroStyle ? page.heroStyle(heroKind, target) : null
        heroEnd = described ? described : plainTargetStyle(target)
        // The copy now stands in for the block: hide the block itself.
        holdBlock(heroSource, 0)
        page.heroHold(heroKind, heroRef)
        heroAnim.duration = 560
        heroReady = true
        heroAnim.restart()
        titleAnim.restart()
    }

    // The way back: fly the element on page `fromIndex` into the timeline block
    // it was opened from. Returns false (and changes nothing) when there is
    // nothing to land on; the caller then falls back to the cross-fade or slide.
    function startReverseHero(fromIndex) {
        const memo = heroMemo
        if (!memo || fromIndex <= 0 || fromIndex >= pages.length)
            return false
        const slot = pageRepeater.itemAt(fromIndex)
        const page = slot ? slot.pageItem : null
        const tlSlot = pageRepeater.itemAt(0)
        const tlPage = tlSlot ? tlSlot.pageItem : null
        if (!page || !tlPage || !page.heroTarget || !page.heroStyle || !tlPage.heroBlockSource)
            return false
        const target = page.heroTarget(memo.kind, memo.ref)
        if (!target)
            return false
        const src = tlPage.heroBlockSource(memo.blockId)
        if (!src)
            return false
        const a = target.mapToItem(root, 0, 0)
        const b = src.item.mapToItem(root, src.x, src.y)
        const described = page.heroStyle(memo.kind, target)
        if (!described)
            return false
        heroFrom = Qt.rect(a.x, a.y, target.width, target.height)
        heroTo = Qt.rect(b.x, b.y, src.w, src.h)
        heroToRadius = described.radius
        heroSource = src
        heroKind = memo.kind
        heroRef = memo.ref
        heroPage = page
        heroStart = described
        heroEnd = src.styleRest ? src.styleRest : plainBlockStyle(src, false)
        heroReverse = true
        heroP = 0
        heroFromIndex = fromIndex
        // The copy stands in for the page's element at once; the block stays
        // hidden until the copy has nearly landed on it.
        holdBlock(src, 0)
        page.heroHold(memo.kind, memo.ref)
        slideOffset = 0
        pendingPop = false
        inputFocused = false
        transitioning = true
        heroActive = true
        // The header already shows the timeline; the page being left stays on
        // screen (heroFromIndex) until the flight is over.
        activeIndex = 0
        heroAnim.duration = 520
        heroReady = true
        heroAnim.restart()
        return true
    }

    function endHero() {
        holdBlock(heroSource, 1)
        if (heroPage)
            heroPage.heroRelease()
        heroPage = null
        heroActive = false
        heroReady = false
        heroReverse = false
        heroSource = null
        heroStart = null
        heroEnd = null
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
            if (titleReveal < 1)
                titleReveal = 1
        } else {
            monthPopup.close()
            exitSelection()
            inputFocused = false
        }
    }
    onActiveIndexChanged: {
        if (activeIndex === 0 && !heroActive)
            heroMemo = null
    }
    onPageKindChanged: {
        ctxMenu.close()
        if (overlay)
            overlay.close()
        exitSelection()
    }
    onTitleTextChanged: startTitleReveal()
    onSubtitleTextChanged: startTitleReveal()

    function startTitleReveal() {
        if (!active)
            return
        titleAnim.restart()
    }

    Component.onCompleted: {
        syncPageModel()
        titleReveal = 1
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
        duration: 560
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

    NumberAnimation {
        id: titleAnim
        target: root
        property: "titleReveal"
        from: 0
        to: 1
        duration: 230
        easing.type: Easing.OutCubic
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
                opacity: root.activeIndex > 0 ? 1 : 0
                scale: root.activeIndex > 0 ? (backMouse.pressed ? 0.9 : 1) : 0.88
                visible: opacity > 0.01
                enabled: root.canGoBack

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

        // Title block: slides up slightly on each page change.
        Item {
            id: titleBlock
            anchors {
                left: leftSlot.right; leftMargin: 10
                right: rightSlot.left; rightMargin: 8
                verticalCenter: parent.verticalCenter
            }
            height: 38
            clip: true

            Text {
                id: headerTitle
                anchors { left: parent.left; right: parent.right; top: parent.top; topMargin: 1 }
                text: root.titleText
                color: Theme.text
                font.family: Theme.font
                font.pixelSize: 16
                font.weight: Font.DemiBold
                elide: Text.ElideRight
                opacity: root.titleReveal
                y: 1 + (1 - root.titleReveal) * 5
            }

            Text {
                id: headerSubtitle
                anchors { left: parent.left; right: parent.right; top: headerTitle.bottom; topMargin: 2 }
                text: root.subtitleText
                color: Theme.textMuted
                font.family: Theme.font
                font.pixelSize: 10
                elide: Text.ElideRight
                opacity: 0.55 + root.titleReveal * 0.45
                y: headerTitle.y + headerTitle.height + 2 + (1 - root.titleReveal) * 3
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
                readonly property bool homeNew: root.homeActive && index === 0

                width: pageHost.width
                height: pageHost.height
                x: (heroOld || homeOld || homeNew) ? 0
                    : (index - root.activeIndex) * width + root.slideOffset * pageHost.width
                y: heroNew ? root.heroRise
                    : homeOld ? 10 * SchedulerUtils.smoothRamp(root.homeP, 0, 1)
                    : homeNew ? -6 * (1 - SchedulerUtils.smoothRamp(root.homeP, 0, 0.8)) : 0
                opacity: heroOld ? root.heroOldOpacity
                    : heroNew ? root.heroNewOpacity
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

    // The flying copy (see SchedulerHeroCopy). It lives in a layer that covers
    // the page area only, so it can never draw over the header, and it is
    // above both pages and the calendar.
    Item {
        id: heroLayer
        x: 0
        y: header.height
        width: root.width
        height: root.height - header.height
        clip: true
        z: 80
        // Not `hero.visible`: that is the copy's effective visibility, which
        // already depends on this layer, so the layer could never turn on.
        visible: root.heroActive && root.heroSource !== null

        SchedulerHeroCopy {
            id: hero
            z: 80
            src: root.heroSource
            start: root.heroStart ? root.heroStart : blank
            end: root.heroEnd ? root.heroEnd : blank
            from: Qt.rect(root.heroFrom.x, root.heroFrom.y - header.height,
                          root.heroFrom.width, root.heroFrom.height)
            to: Qt.rect(root.heroTo.x, root.heroTo.y - header.height,
                        root.heroTo.width, root.heroTo.height)
            t: root.heroReady ? root.heroP : 0
            e: root.heroReady ? root.heroE : 0
            visible: root.heroActive && root.heroSource !== null
        }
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
