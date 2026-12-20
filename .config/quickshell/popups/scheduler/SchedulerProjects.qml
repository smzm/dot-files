import QtQuick
import "SchedulerUtils.js" as SchedulerUtils
import "../../common"

// Projects overview: the board's projects as a polished, scrollable list.
// Every card opens its detail page with a horizontal slide.
Item {
    id: root

    property var controller
    property var pageData: ({})
    // Set by the card so only the page on screen shows transient notices.
    property bool pageActive: false
    readonly property var projects: SchedulerData.projects
    // Frozen projects are left out of the list unless the header's snowflake
    // button is on. (Without a controller, as in tests, they stay hidden.)
    property bool showFrozen: controller ? controller.showFrozenProjects === true : false
    readonly property var visibleProjects: {
        const list = SchedulerUtils.validList(projects)
        if (showFrozen)
            return list
        const out = []
        for (let i = 0; i < list.length; i++)
            if (list[i] && !list[i].frozen)
                out.push(list[i])
        return out
    }
    // There are projects, but every one of them is frozen and hidden.
    readonly property bool onlyFrozenHidden: SchedulerUtils.validList(projects).length > 0
        && visibleProjects.length === 0

    // Ids only, edited in place: the data file is read again after every
    // change with brand new objects, and a Repeater fed the array itself would
    // rebuild every card (each one fading in from nothing again: a blink).
    ListModel { id: projectIds }
    property var projectCache: ({})
    function projectById(id) {
        const list = SchedulerUtils.validList(projects)
        for (let i = 0; i < list.length; i++) {
            if (list[i] && String(list[i].id) === id) {
                projectCache[id] = list[i]
                return list[i]
            }
        }
        return projectCache[id] || null
    }
    function syncProjects() {
        SchedulerUtils.syncIdModel(projectIds, visibleProjects)
    }
    onVisibleProjectsChanged: syncProjects()
    Component.onCompleted: syncProjects()

    function reset() {
        flick.contentY = 0
        editSheet.close()
    }

    // "todo" / "doing" / "done" when every task in the project agrees.
    function uniformStatus(project) {
        const list = SchedulerUtils.projectTasks(project)
        if (list.length === 0)
            return ""
        const first = list[0].status || "todo"
        for (let i = 1; i < list.length; i++)
            if ((list[i].status || "todo") !== first)
                return ""
        return first
    }

    // Right-click on a project card: Update, Change status, Remove. Remove
    // only arms the card's trash button, so it still asks before deleting.
    function openProjectMenu(project, card, x, y) {
        if (!controller || !project)
            return
        if (project.frozen) {
            controller.openMenu(card, x, y,
                [{ id: "frozen", label: "Frozen  ·  read-only", icon: "lock", enabled: false }],
                function () {})
            return
        }
        const current = uniformStatus(project)
        const statuses = []
        for (let i = 0; i < SchedulerUtils.STATUS.length; i++)
            statuses.push({
                id: "status:" + SchedulerUtils.STATUS[i][0],
                label: SchedulerUtils.STATUS[i][1],
                checked: current === SchedulerUtils.STATUS[i][0]
            })
        const items = [
            { id: "update", label: "Update", icon: "edit" },
            { id: "status", label: "Change status", icon: "list", submenu: statuses,
              enabled: SchedulerUtils.projectTasks(project).length > 0 },
            { separator: true },
            { id: "remove", label: "Remove", icon: "trash", danger: true }
        ]
        controller.openMenu(card, x, y, items, id => {
            if (id === "update")
                editSheet.openFor("project", project.id, project.name, project.desc, 0,
                    project.color || SchedulerUtils.COLORS[0])
            else if (id === "remove")
                card.armRemove()
            else if (id.indexOf("status:") === 0)
                SchedulerData.setStatus("project", project.id, id.substring(7))
        })
    }

    Flickable {
        id: flick
        anchors.fill: parent
        clip: true
        contentWidth: width
        contentHeight: contentColumn.height + 28
        flickableDirection: Flickable.VerticalFlick
        boundsBehavior: Flickable.StopAtBounds

        Item {
            width: flick.width
            height: flick.contentHeight

            Column {
                id: contentColumn
                x: 14
                y: 10
                width: flick.width - 28
                spacing: 8

                Repeater {
                    model: projectIds
                    delegate: Rectangle {
                        id: cardItem
                        required property string rid
                        required property int index
                        readonly property var proj: root.projectById(rid)

                        readonly property var summary: SchedulerUtils.projectSummary(proj)
                        readonly property color tint: proj.color || SchedulerUtils.COLORS[0]
                        // The same colour, lightened where needed so text and
                        // icons stay readable on the dark theme.
                        readonly property color readableTint: SchedulerUtils.readable(tint)
                        // HoverHandler, not the MouseArea: the trash button on top would
                        // steal the MouseArea's hover and make it flicker.
                        readonly property bool hovered: cardHover.hovered
                        property bool removing: false
                        property real enterY: 9

                        function armRemove() { projectDelete.arm(true) }

                        width: contentColumn.width
                        height: 100
                        radius: 16
                        color: hovered ? Theme.surfaceHover : Theme.surface
                        border.width: 1
                        border.color: hovered ? SchedulerUtils.colorAlpha(tint, 0.55) : Theme.alpha(Theme.text, 0.065)
                        opacity: 0
                        enabled: !removing
                        transform: Translate { y: cardItem.enterY }
                        scale: removing ? 0.96 : (cardMouse.pressed ? 0.994 : 1)
                        transformOrigin: Item.Center

                        Behavior on color { ColorAnimation { duration: 130 } }
                        Behavior on border.color { ColorAnimation { duration: 150 } }
                        Behavior on scale { NumberAnimation { duration: 90 } }

                        SequentialAnimation {
                            id: appear
                            PauseAnimation { duration: Math.max(0, Math.min(cardItem.index, 10)) * 28 }
                            ParallelAnimation {
                                NumberAnimation { target: cardItem; property: "opacity"; to: 1; duration: 340; easing.type: Easing.OutCubic }
                                NumberAnimation { target: cardItem; property: "enterY"; to: 0; duration: 420; easing.type: Easing.OutCubic }
                            }
                        }
                        onRemovingChanged: {
                            if (removing) {
                                appear.stop()
                                fadeOut.start()
                            } else {
                                fadeOut.stop()
                                opacity = 1
                            }
                        }
                        NumberAnimation { id: fadeOut; target: cardItem; property: "opacity"; to: 0; duration: 180 }
                        Component.onCompleted: appear.start()

                        // A soft wash of the project colour from the left edge.
                        Rectangle {
                            anchors.fill: parent
                            anchors.margins: 1
                            radius: parent.radius - 1
                            gradient: Gradient {
                                orientation: Gradient.Horizontal
                                GradientStop { position: 0; color: SchedulerUtils.colorAlpha(cardItem.tint, cardItem.hovered ? 0.24 : 0.16) }
                                GradientStop { position: 0.3; color: SchedulerUtils.colorAlpha(cardItem.tint, cardItem.hovered ? 0.12 : 0.085) }
                                GradientStop { position: 0.7; color: SchedulerUtils.colorAlpha(cardItem.tint, 0.03) }
                                GradientStop { position: 1; color: SchedulerUtils.colorAlpha(cardItem.tint, 0) }
                            }
                        }

                        // Accent bar: the project's colour at a glance, even
                        // in a long list. It lengthens a little on hover.
                        Rectangle {
                            id: accentBar
                            x: 0
                            anchors.verticalCenter: parent.verticalCenter
                            width: 4
                            height: parent.height - (cardItem.hovered ? 20 : 30)
                            radius: 2
                            color: cardItem.tint
                            Behavior on height { NumberAnimation { duration: 160; easing.type: Easing.OutCubic } }
                        }

                        // Badge: the project's initial (a lock when frozen).
                        Rectangle {
                            id: iconTile
                            x: 17
                            anchors.verticalCenter: parent.verticalCenter
                            width: 46; height: 46; radius: 14
                            color: SchedulerUtils.colorAlpha(cardItem.tint, cardItem.hovered ? 0.34 : 0.26)
                            border.width: 1
                            border.color: SchedulerUtils.colorAlpha(cardItem.tint, 0.5)
                            scale: cardItem.hovered ? 1.04 : 1
                            Behavior on color { ColorAnimation { duration: 150 } }
                            Behavior on scale { NumberAnimation { duration: 180; easing.type: Easing.OutCubic } }

                            Text {
                                font.hintingPreference: Font.PreferDefaultHinting
                                renderType: Text.NativeRendering
                                visible: !cardItem.proj.frozen
                                anchors.centerIn: parent
                                text: SchedulerUtils.initial(cardItem.proj.name)
                                color: cardItem.readableTint
                                font.family: Theme.font
                                font.pixelSize: 20 * Theme.fontScale
                                font.weight: Font.Bold
                            }
                            Icon {
                                visible: !!cardItem.proj.frozen
                                anchors.centerIn: parent
                                name: "lock"
                                size: 19
                                strokeWidth: 1.9
                                color: cardItem.readableTint
                            }
                        }

                        Item {
                            anchors {
                                left: iconTile.right; leftMargin: 13
                                right: arrow.left; rightMargin: 8
                                top: parent.top; bottom: parent.bottom
                            }

                            Row {
                                id: titleRow
                                anchors { left: parent.left; right: parent.right; top: parent.top; topMargin: 14 }
                                spacing: 6

                                Text {
                                    font.hintingPreference: Font.PreferDefaultHinting
                                    renderType: Text.NativeRendering
                                    anchors.verticalCenter: parent.verticalCenter
                                    width: parent.width - (frozenTag.visible ? frozenTag.width + 6 : 0)
                                    text: cardItem.proj.name || "Untitled project"
                                    color: Theme.text
                                    font.family: Theme.font
                                    font.pixelSize: 15 * Theme.fontScale
                                    font.weight: Font.Bold
                                    elide: Text.ElideRight
                                }

                                Rectangle {
                                    id: frozenTag
                                    visible: !!cardItem.proj.frozen
                                    anchors.verticalCenter: parent.verticalCenter
                                    width: frozenLabel.implicitWidth + 12
                                    height: 17
                                    radius: 6
                                    color: Theme.alpha(Theme.text, 0.08)
                                    Text {
                                        font.hintingPreference: Font.PreferDefaultHinting
                                        renderType: Text.NativeRendering
                                        id: frozenLabel
                                        anchors.centerIn: parent
                                        text: "FROZEN"
                                        color: Theme.textMuted
                                        font.family: Theme.font
                                        font.pixelSize: 8 * Theme.fontScale
                                        font.weight: Font.DemiBold
                                        font.letterSpacing: 0.4
                                    }
                                }
                            }

                            Text {
                                font.hintingPreference: Font.PreferDefaultHinting
                                renderType: Text.NativeRendering
                                anchors {
                                    left: parent.left; right: parent.right
                                    top: titleRow.bottom; topMargin: 4
                                }
                                text: SchedulerUtils.oneLine(cardItem.proj.desc) !== ""
                                    ? SchedulerUtils.oneLine(cardItem.proj.desc)
                                    : cardItem.summary.modules + (cardItem.summary.modules === 1 ? " module" : " modules")
                                color: Theme.textMuted
                                font.family: Theme.font
                                font.pixelSize: 10 * Theme.fontScale
                                elide: Text.ElideRight
                                maximumLineCount: 1
                                wrapMode: Text.NoWrap
                                textFormat: Text.PlainText
                            }

                            // Progress bar and "done / total tasks".
                            Item {
                                anchors { left: parent.left; right: parent.right; bottom: parent.bottom; bottomMargin: 14 }
                                height: 14

                                Rectangle {
                                    id: progressTrack
                                    anchors { left: parent.left; right: countText.left; rightMargin: 10; verticalCenter: parent.verticalCenter }
                                    height: 5
                                    radius: 2.5
                                    color: Theme.alpha(Theme.text, 0.1)

                                    Rectangle {
                                        height: parent.height
                                        radius: 2.5
                                        width: parent.width * cardItem.summary.pct / 100
                                        color: cardItem.tint

                                        Behavior on width { NumberAnimation { duration: 420; easing.type: Easing.OutCubic } }
                                    }
                                }
                                Text {
                                    font.hintingPreference: Font.PreferDefaultHinting
                                    renderType: Text.NativeRendering
                                    id: countText
                                    anchors { right: parent.right; verticalCenter: parent.verticalCenter }
                                    width: 112
                                    horizontalAlignment: Text.AlignRight
                                    text: cardItem.summary.total > 0
                                        ? cardItem.summary.done + "/" + cardItem.summary.total
                                            + (cardItem.summary.total === 1 ? " task" : " tasks")
                                            + "  ·  " + cardItem.summary.pct + "%"
                                        : "No tasks"
                                    color: cardItem.summary.pct === 100 && cardItem.summary.total > 0
                                        ? cardItem.readableTint : Theme.textMuted
                                    font.family: Theme.font
                                    font.pixelSize: 10 * Theme.fontScale
                                    font.weight: cardItem.summary.pct === 100 && cardItem.summary.total > 0 ? Font.DemiBold : Font.Normal
                                }
                            }
                        }

                        Icon {
                            id: arrow
                            anchors.verticalCenter: parent.verticalCenter
                            name: "chevronright"
                            size: 14
                            strokeWidth: 2.2
                            color: cardItem.hovered ? Theme.text : Theme.alpha(Theme.text, 0.3)
                            x: parent.width - width - 12 + (cardItem.hovered ? 2 : 0)
                            Behavior on x { NumberAnimation { duration: 160; easing.type: Easing.OutCubic } }
                            Behavior on color { ColorAnimation { duration: 140 } }
                        }

                        HoverHandler { id: cardHover }
                        MouseArea {
                            id: cardMouse
                            anchors.fill: parent
                            acceptedButtons: Qt.LeftButton | Qt.RightButton
                            cursorShape: Qt.PointingHandCursor
                            onClicked: mouse => {
                                if (mouse.button === Qt.RightButton)
                                    root.openProjectMenu(cardItem.proj, cardItem, mouse.x, mouse.y)
                                else if (root.controller)
                                    root.controller.openProject(cardItem.proj.id)
                            }
                        }

                        // The only way to remove a project: a trash button that asks first.
                        SchedulerDeleteButton {
                            id: projectDelete
                            anchors { right: parent.right; top: parent.top; rightMargin: 9; topMargin: 8 }
                            size: 22
                            label: "Remove"
                            visible: !cardItem.proj.frozen && (cardItem.hovered || armed)
                            onConfirmed: {
                                cardItem.removing = true
                                SchedulerData.removeProject(cardItem.proj.id, ok => {
                                    if (!ok)
                                        cardItem.removing = false
                                })
                            }
                        }
                    }
                }

                // Footer call to action, always available below the projects.
                Rectangle {
                    visible: root.visibleProjects.length > 0
                    width: contentColumn.width
                    height: 50
                    radius: 14
                    color: newMouse.containsMouse ? Theme.alpha(Theme.accent, 0.13) : Theme.alpha(Theme.accent, 0)
                    border.width: 1
                    border.color: newMouse.containsMouse ? Theme.alpha(Theme.accent, 0.5) : Theme.alpha(Theme.text, 0.11)
                    scale: newMouse.pressed ? 0.99 : 1
                    Behavior on color { ColorAnimation { duration: 130 } }
                    Behavior on border.color { ColorAnimation { duration: 130 } }
                    Behavior on scale { NumberAnimation { duration: 90 } }

                    Row {
                        anchors.centerIn: parent
                        spacing: 7
                        Icon {
                            anchors.verticalCenter: parent.verticalCenter
                            name: "plus"
                            size: 14
                            strokeWidth: 2.1
                            color: newMouse.containsMouse ? Theme.accent : Theme.textMuted
                        }
                        Text {
                            font.hintingPreference: Font.PreferDefaultHinting
                            renderType: Text.NativeRendering
                            anchors.verticalCenter: parent.verticalCenter
                            text: "New project"
                            color: newMouse.containsMouse ? Theme.text : Theme.textMuted
                            font.family: Theme.font
                            font.pixelSize: 11 * Theme.fontScale
                            font.weight: Font.DemiBold
                        }
                    }
                    MouseArea {
                        id: newMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: if (root.controller) root.controller.openNewProject()
                    }
                }
            }
        }
    }

    // Empty-data state.
    Rectangle {
        visible: opacity > 0.01
        opacity: root.visibleProjects.length === 0 && SchedulerData.loaded ? 1 : 0
        scale: opacity > 0.01 ? 1 : 0.96
        anchors.centerIn: parent
        width: 292
        height: 196
        radius: 18
        color: Theme.surface
        border.width: 1
        border.color: Theme.alpha(Theme.text, 0.09)
        Behavior on opacity { NumberAnimation { duration: 220 } }
        Behavior on scale { NumberAnimation { duration: 260; easing.type: Easing.OutCubic } }

        Rectangle {
            id: emptyIcon
            anchors { horizontalCenter: parent.horizontalCenter; top: parent.top; topMargin: 22 }
            width: 44; height: 44; radius: 14
            color: Theme.alpha(Theme.accent, 0.15)
            Icon { anchors.centerIn: parent; name: "folder"; size: 21; color: Theme.accent }
        }
        Text {
            font.hintingPreference: Font.PreferDefaultHinting
            renderType: Text.NativeRendering
            anchors { left: parent.left; right: parent.right; top: emptyIcon.bottom; topMargin: 12 }
            horizontalAlignment: Text.AlignHCenter
            text: SchedulerData.error !== "" ? "Scheduler data unavailable"
                : root.onlyFrozenHidden ? "All projects are frozen" : "No projects yet"
            color: Theme.text
            font.family: Theme.font
            font.pixelSize: 13 * Theme.fontScale
            font.weight: Font.DemiBold
        }
        Text {
            font.hintingPreference: Font.PreferDefaultHinting
            renderType: Text.NativeRendering
            anchors { left: parent.left; right: parent.right; top: emptyIcon.bottom; topMargin: 32; leftMargin: 26; rightMargin: 26 }
            horizontalAlignment: Text.AlignHCenter
            text: SchedulerData.error !== ""
                ? SchedulerData.error + ". Start Scheduler once to create its data file."
                : root.onlyFrozenHidden
                    ? "Frozen projects are hidden. Tap the snowflake above to show them, or start a new project."
                    : "Create a project to organize modules, tasks and daily plans."
            color: Theme.textMuted
            font.family: Theme.font
            font.pixelSize: 10 * Theme.fontScale
            wrapMode: Text.WordWrap
        }
        Rectangle {
            anchors { horizontalCenter: parent.horizontalCenter; bottom: parent.bottom; bottomMargin: 18 }
            width: 136; height: 32; radius: 10
            color: emptyNewMouse.containsMouse ? "#2A93FF" : Theme.accent
            scale: emptyNewMouse.pressed ? 0.96 : 1
            Behavior on color { ColorAnimation { duration: 120 } }
            Behavior on scale { NumberAnimation { duration: 90 } }
            Row {
                anchors.centerIn: parent
                spacing: 6
                Icon { anchors.verticalCenter: parent.verticalCenter; name: "plus"; size: 13; color: "#FFFFFF" }
                Text {
                    font.hintingPreference: Font.PreferDefaultHinting
                    renderType: Text.NativeRendering
                    anchors.verticalCenter: parent.verticalCenter
                    text: "New project"
                    color: "#FFFFFF"
                    font.family: Theme.font
                    font.pixelSize: 10 * Theme.fontScale
                    font.weight: Font.DemiBold
                }
            }
            MouseArea {
                id: emptyNewMouse
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: if (root.controller) root.controller.openNewProject()
            }
        }
    }

    SchedulerEditSheet {
        id: editSheet
        z: 40
        controller: root.controller
    }

    // Failed actions (for example removing a frozen project) say why.
    Rectangle {
        id: errorToast
        z: 26
        visible: opacity > 0.01
        opacity: root.pageActive && SchedulerData.actionError !== "" && !editSheet.opened ? 1 : 0
        anchors { horizontalCenter: parent.horizontalCenter; bottom: parent.bottom; bottomMargin: 14 }
        width: errorRow.implicitWidth + 28
        height: 32
        radius: 10
        color: "#F22C2C2E"
        border.width: 1
        border.color: Theme.alpha(Theme.critical, 0.5)
        Behavior on opacity { NumberAnimation { duration: 160 } }

        Row {
            id: errorRow
            anchors.centerIn: parent
            spacing: 7
            Icon { anchors.verticalCenter: parent.verticalCenter; name: "close"; size: 9; strokeWidth: 2.4; color: Theme.critical }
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

    Timer {
        id: errorTimer
        interval: 2800
        onTriggered: SchedulerData.actionError = ""
    }

    Connections {
        target: SchedulerData
        function onActionErrorChanged() {
            if (root.pageActive && SchedulerData.actionError !== "")
                errorTimer.restart()
        }
    }
}
