import QtQuick
import ".."
import "SchedulerUtils.js" as SchedulerUtils

// Scheduler popup. All sections live in one fixed-size column and slide
// horizontally inside a clipped body, while the header stays put and only
// swaps its title and actions. The timeline page is always the root of the
// stack, so going back never loses the day you were looking at.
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
        navAnim.stop()
        swapAnim.stop()
        titleAnim.stop()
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
        pendingPop = true
        transitioning = true
        navAnim.from = 0
        navAnim.to = 1
        navAnim.restart()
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
    function openBlock(kind, ref) {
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
        pushPages(descs)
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

    Component.onCompleted: titleReveal = 1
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
        height: 56

        // Left slot: calendar tile at root, back arrow on deeper pages.
        Item {
            id: leftSlot
            x: 12
            y: 11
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
            // Timeline: Projects + gear. Other pages keep the 96 px footprint.
            width: root.pageKind === "timeline" ? 134 : 96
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

        Repeater {
            model: root.pages
            delegate: Item {
                id: pageSlot
                required property var modelData
                required property int index
                readonly property bool isActive: index === root.activeIndex && !root.transitioning

                width: pageHost.width
                height: pageHost.height
                x: (index - root.activeIndex) * width + root.slideOffset * pageHost.width
                enabled: isActive
                visible: Math.abs(index - root.activeIndex + root.slideOffset) < 1.99

                Loader {
                    id: loader
                    anchors.fill: parent
                    sourceComponent: {
                        const kind = pageSlot.modelData && pageSlot.modelData.kind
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
                        item.pageData = pageSlot.modelData || ({})
                        if (item.pageActive !== undefined)
                            item.pageActive = Qt.binding(function () { return pageSlot.isActive })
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
        controller: root
        selectedKey: root.selectedDayKey
        onDaySelected: key => root.goToDay(key)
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
