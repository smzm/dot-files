import QtQuick
import "SchedulerUtils.js" as SchedulerUtils
import "../../common"

// "Add to timeline" / "Make more specific" sheet. The timeline opens it from
// the right-click menu (Select) with the clicked time already filled in, or
// from a block's ">" button with that block's time kept as it is.
//
// There are no Tasks / Modules / Projects tabs: the sheet walks one level at a
// time. It opens on the projects; a ">" icon on a row goes one layer deeper
// into that project (or module), where the direct sub-modules and tasks are
// shown. A "<" icon on a task row steps back up the structure. Tapping a row
// itself picks that one project, module or task: whatever is on the current
// level is the only kind of item that can be chosen.
//
// It is an overlay: fill the timeline with it and it stays invisible and inert
// until openAt() or openForBlock() is called. The card's Escape handling closes
// it through controller.overlay.
Item {
    id: root

    property var controller
    property string dayKey: ""
    property string dayText: ""
    property bool opened: false
    property int startMinute: 540
    property int step: 30
    property string mode: "add"          // "add" | "refine"
    property bool refiningBack: false    // refining from a task: step back up
    property var path: []                // [{ kind, id, name }, ...]; [] = projects
    property var targetBlock: null       // block being made more specific
    property string query: ""
    property bool submitting: false
    property string errorText: ""

    readonly property bool refining: mode === "refine"
    readonly property bool typing: opened && search.activeFocus
    readonly property real maxStart: Math.floor((1440 - 5) / step) * step
    readonly property string locationText: path.length === 0 ? "Projects"
        : path.map(p => p.name).join("  \u203a  ")
    readonly property var entries: opened
        ? SchedulerUtils.pickerPathEntries(SchedulerData.projects, path, query, SchedulerData.sched, dayKey)
        : []

    signal scheduled(var result)

    anchors.fill: parent
    visible: opened || fade.running
    enabled: opened

    onTypingChanged: {
        if (controller)
            controller.inputFocused = typing
    }

    function openAt(minute, stepMinutes) {
        step = stepMinutes > 0 ? stepMinutes : 30
        startMinute = Math.max(0, Math.min(minute, maxStart))
        mode = "add"
        refiningBack = false
        targetBlock = null
        path = []
        query = ""
        search.text = ""
        errorText = ""
        submitting = false
        opened = true
        if (controller)
            controller.overlay = root
    }

    // Refine an existing block: start inside its project / module so only the
    // items on that layer can be chosen. For a task block, `back` steps up to
    // its parent structure. Its time never changes.
    function openForBlock(block, back) {
        if (!block)
            return
        step = 30
        startMinute = Math.max(0, Math.min(Number(block.start) || 0, 1440 - 5))
        mode = "refine"
        refiningBack = back === true
        targetBlock = block
        path = SchedulerUtils.pickerPathForItem(SchedulerData.projects, block.kind, block.ref)
        query = ""
        search.text = ""
        errorText = ""
        submitting = false
        opened = true
        if (controller)
            controller.overlay = root
    }

    function close() {
        if (!opened)
            return
        opened = false
        search.focus = false
        if (controller) {
            if (controller.overlay === root)
                controller.overlay = null
            controller.inputFocused = false
        }
    }

    function nudge(delta) {
        const next = Math.round((startMinute + delta * step) / step) * step
        startMinute = Math.max(0, Math.min(next, maxStart))
        errorText = ""
    }

    // Go one layer deeper into a project or module.
    function enter(entry) {
        if (!entry || !entry.canExpand)
            return
        path = path.concat([{ kind: entry.kind, id: entry.ref, name: entry.name }])
        query = ""
        search.text = ""
        errorText = ""
    }

    // Back to `level` (default: one layer up; 0 is the projects list).
    function goBack(level) {
        const next = level === undefined ? Math.max(0, path.length - 1) : Math.max(0, level)
        if (next === path.length)
            return
        path = path.slice(0, next)
        query = ""
        search.text = ""
        errorText = ""
    }

    function choose(entry) {
        if (submitting)
            return
        if (entry.frozen) {
            errorText = "This project is frozen. Unfreeze it to schedule it."
            return
        }
        submitting = true
        errorText = ""
        if (refining) {
            if (!targetBlock)
                return close()
            SchedulerData.retargetBlock(
                targetBlock.dayKey || dayKey, targetBlock.id, entry.kind, entry.ref, result => {
                    root.submitting = false
                    if (result && result.ok) {
                        root.scheduled(result)
                        root.close()
                    } else {
                        root.errorText = result && result.error ? result.error : "Could not change that item"
                    }
                })
            return
        }
        // Keep the block inside the day, like the Scheduler app does.
        const start = Math.min(startMinute, 1440 - entry.dur)
        SchedulerData.scheduleItem(dayKey, entry.kind, entry.ref, start, entry.dur, result => {
            root.submitting = false
            if (result && result.ok) {
                root.scheduled(result)
                root.close()
            } else {
                root.errorText = result && result.error ? result.error : "Could not schedule that"
            }
        })
    }

    // Dim backdrop: a press outside the sheet closes it and goes no further.
    MouseArea {
        anchors.fill: parent
        acceptedButtons: Qt.AllButtons
        onPressed: root.close()
        onWheel: wheel => wheel.accepted = true
    }

    Item {
        id: stage
        anchors.fill: parent
        opacity: root.opened ? 1 : 0

        Behavior on opacity {
            NumberAnimation { id: fade; duration: 160; easing.type: Easing.OutCubic }
        }

        Rectangle {
            anchors.fill: parent
            color: "#000000"
            opacity: 0.42
        }

        Rectangle {
            id: sheet
            anchors { left: parent.left; right: parent.right }
            height: Math.min(parent.height - 34, 520)
            y: root.opened ? parent.height - height : parent.height - height + 44
            radius: 18
            color: "#252528"
            border.width: 1
            border.color: Theme.alpha(Theme.text, 0.1)
            // Square off the bottom corners; the sheet sits on the card edge.
            Rectangle {
                anchors { left: parent.left; right: parent.right; bottom: parent.bottom }
                height: parent.radius
                color: parent.color
            }

            Behavior on y { NumberAnimation { duration: 240; easing.type: Easing.OutCubic } }

            // Swallow presses on the sheet so they never reach the backdrop.
            MouseArea {
                anchors.fill: parent
                acceptedButtons: Qt.AllButtons
                onWheel: wheel => wheel.accepted = true
            }

            // ---- header ----
            Item {
                id: head
                anchors { left: parent.left; right: parent.right; top: parent.top }
                height: 52

                Column {
                    anchors { left: parent.left; leftMargin: 16; verticalCenter: parent.verticalCenter }
                    spacing: 2
                    Text {
                        font.hintingPreference: Font.PreferDefaultHinting
                        renderType: Text.NativeRendering
                        text: root.refining
                            ? (root.refiningBack ? "Change item" : "Make more specific")
                            : "Add to timeline"
                        color: Theme.text
                        font.family: Theme.font
                        font.pixelSize: 15 * Theme.fontScale
                        font.weight: Font.DemiBold
                    }
                    Text {
                        font.hintingPreference: Font.PreferDefaultHinting
                        renderType: Text.NativeRendering
                        text: root.dayText
                        color: Theme.textMuted
                        font.family: Theme.font
                        font.pixelSize: 10 * Theme.fontScale
                    }
                }

                Rectangle {
                    anchors { right: parent.right; rightMargin: 12; verticalCenter: parent.verticalCenter }
                    width: 28; height: 28
                    radius: 9
                    color: closeMouse.containsMouse ? Theme.surfaceHover : Theme.surface
                    scale: closeMouse.pressed ? 0.92 : 1
                    Behavior on color { ColorAnimation { duration: 110 } }
                    Behavior on scale { NumberAnimation { duration: 80 } }
                    Icon {
                        anchors.centerIn: parent
                        name: "close"
                        size: 13
                        strokeWidth: 2.2
                        color: closeMouse.containsMouse ? Theme.text : Theme.textMuted
                    }
                    MouseArea {
                        id: closeMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: root.close()
                    }
                }
            }

            // ---- start time ----
            Item {
                id: timeRow
                anchors { left: parent.left; right: parent.right; top: head.bottom }
                height: 40

                Text {
                    font.hintingPreference: Font.PreferDefaultHinting
                    renderType: Text.NativeRendering
                    anchors { left: parent.left; leftMargin: 16; verticalCenter: parent.verticalCenter }
                    text: root.refining ? "Time" : "Starts at"
                    color: Theme.textMuted
                    font.family: Theme.font
                    font.pixelSize: 11 * Theme.fontScale
                }

                Row {
                    anchors { right: parent.right; rightMargin: 14; verticalCenter: parent.verticalCenter }
                    spacing: 6

                    component StepBtn: Rectangle {
                        id: btn
                        property int delta: 1
                        width: 26; height: 26
                        radius: 8
                        color: area.containsMouse ? Theme.alpha(Theme.accent, 0.25) : Theme.alpha(Theme.text, 0.07)
                        border.width: 1
                        border.color: Theme.alpha(Theme.text, 0.1)
                        scale: area.pressed ? 0.92 : 1
                        Behavior on color { ColorAnimation { duration: 110 } }
                        Behavior on scale { NumberAnimation { duration: 80 } }
                        Icon {
                            anchors.centerIn: parent
                            visible: btn.delta > 0
                            name: "plus"
                            size: 12
                            strokeWidth: 2.4
                            color: Theme.text
                        }
                        Rectangle {
                            anchors.centerIn: parent
                            visible: btn.delta < 0
                            width: 9; height: 2; radius: 1
                            color: Theme.text
                        }
                        MouseArea {
                            id: area
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: root.nudge(btn.delta)
                        }
                    }

                    StepBtn { delta: -1; visible: !root.refining }
                    Rectangle {
                        width: 64; height: 26
                        radius: 8
                        color: Theme.alpha(Theme.accent, 0.14)
                        border.width: 1
                        border.color: Theme.alpha(Theme.accent, 0.34)
                        Text {
                            font.hintingPreference: Font.PreferDefaultHinting
                            renderType: Text.NativeRendering
                            anchors.centerIn: parent
                            text: SchedulerUtils.timeLabel(root.startMinute)
                            color: Theme.text
                            font.family: Theme.font
                            font.pixelSize: 12 * Theme.fontScale
                            font.weight: Font.DemiBold
                        }
                    }
                    StepBtn { delta: 1; visible: !root.refining }
                }
            }

            // ---- path navigation (replaces the old Tasks/Modules/Projects tabs) ----
            Item {
                id: navRow
                anchors { left: parent.left; right: parent.right; top: timeRow.bottom; leftMargin: 14; rightMargin: 14 }
                height: 38

                Rectangle {
                    id: backBtn
                    objectName: "pickerBack"
                    anchors { left: parent.left; verticalCenter: parent.verticalCenter }
                    visible: root.path.length > 0
                    width: 28; height: 28
                    radius: 9
                    color: backArea.containsMouse ? Theme.alpha(Theme.text, 0.12) : Theme.alpha(Theme.text, 0.06)
                    border.width: 1
                    border.color: Theme.alpha(Theme.text, 0.1)
                    scale: backArea.pressed ? 0.92 : 1
                    Behavior on color { ColorAnimation { duration: 110 } }
                    Behavior on scale { NumberAnimation { duration: 80 } }
                    Icon {
                        anchors.centerIn: parent
                        name: "chevronleft"
                        size: 14
                        strokeWidth: 2.4
                        color: Theme.text
                    }
                    MouseArea {
                        id: backArea
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: root.goBack()
                    }
                }

                Text {
                    font.hintingPreference: Font.PreferDefaultHinting
                    renderType: Text.NativeRendering
                    id: locationText
                    objectName: "pickerLocation"
                    anchors {
                        left: backBtn.visible ? backBtn.right : parent.left
                        leftMargin: backBtn.visible ? 8 : 4
                        right: hintText.left; rightMargin: 8
                        verticalCenter: parent.verticalCenter
                    }
                    text: root.locationText
                    color: Theme.text
                    font.family: Theme.font
                    font.pixelSize: 12 * Theme.fontScale
                    font.weight: Font.DemiBold
                    elide: Text.ElideRight
                    maximumLineCount: 1
                }

                Text {
                    font.hintingPreference: Font.PreferDefaultHinting
                    renderType: Text.NativeRendering
                    id: hintText
                    anchors { right: parent.right; rightMargin: 2; verticalCenter: parent.verticalCenter }
                    visible: root.entries.some(e => e.canExpand)
                    text: "\u203a for inside"
                    color: Theme.alpha(Theme.text, 0.42)
                    font.family: Theme.font
                    font.pixelSize: 10 * Theme.fontScale
                }
            }

            // ---- search ----
            Rectangle {
                id: searchBox
                anchors { left: parent.left; right: parent.right; top: navRow.bottom; leftMargin: 14; rightMargin: 14; topMargin: 4 }
                height: 34
                radius: 11
                color: Theme.alpha(Theme.text, 0.05)
                border.width: 1
                border.color: search.activeFocus ? Theme.alpha(Theme.accent, 0.7) : Theme.alpha(Theme.text, 0.1)
                Behavior on border.color { ColorAnimation { duration: 120 } }

                Icon {
                    id: searchGlyph
                    anchors { left: parent.left; leftMargin: 10; verticalCenter: parent.verticalCenter }
                    name: "search"
                    size: 13
                    strokeWidth: 2.1
                    color: Theme.textMuted
                }
                TextInput {
                    font.hintingPreference: Font.PreferDefaultHinting
                    renderType: TextInput.NativeRendering
                    id: search
                    anchors { left: searchGlyph.right; leftMargin: 8; right: parent.right; rightMargin: 10; verticalCenter: parent.verticalCenter }
                    color: Theme.text
                    selectionColor: Theme.accent
                    selectedTextColor: Theme.text
                    font.family: Theme.font
                    font.pixelSize: 12 * Theme.fontScale
                    maximumLength: 80
                    selectByMouse: true
                    clip: true
                    onTextChanged: root.query = text
                    Keys.onEscapePressed: root.close()
                }
                Text {
                    font.hintingPreference: Font.PreferDefaultHinting
                    renderType: Text.NativeRendering
                    anchors { left: searchGlyph.right; leftMargin: 8; verticalCenter: parent.verticalCenter }
                    visible: search.text === "" && search.preeditText === ""
                    text: root.path.length === 0 ? "Search projects…"
                        : (root.refining ? "Search inside…" : "Search modules and tasks…")
                    color: Theme.alpha(Theme.text, 0.38)
                    font.family: Theme.font
                    font.pixelSize: 12 * Theme.fontScale
                }
            }

            // ---- error ----
            Text {
                font.hintingPreference: Font.PreferDefaultHinting
                renderType: Text.NativeRendering
                id: errorLine
                anchors { left: parent.left; right: parent.right; top: searchBox.bottom; leftMargin: 16; rightMargin: 16; topMargin: 8 }
                visible: root.errorText !== ""
                height: visible ? implicitHeight : 0
                text: root.errorText
                color: Theme.critical
                wrapMode: Text.WordWrap
                font.family: Theme.font
                font.pixelSize: 11 * Theme.fontScale
            }

            // ---- entries ----
            ListView {
                id: list
                anchors {
                    left: parent.left; right: parent.right
                    top: errorLine.bottom; topMargin: 8
                    bottom: parent.bottom; bottomMargin: 8
                    leftMargin: 8; rightMargin: 8
                }
                clip: true
                model: root.entries
                spacing: 2
                boundsBehavior: Flickable.StopAtBounds

                delegate: Rectangle {
                    id: row
                    required property var modelData

                    readonly property real endMinute: Math.min(1440, Math.min(root.startMinute, 1440 - modelData.dur) + modelData.dur)

                    width: ListView.view.width
                    height: 50
                    radius: 11
                    color: rowMouse.containsMouse && !modelData.frozen ? Theme.alpha(Theme.text, 0.07) : Theme.alpha(Theme.text, 0)
                    opacity: modelData.frozen ? 0.45 : (modelData.done ? 0.7 : 1)
                    Behavior on color { ColorAnimation { duration: 100 } }

                    Rectangle {
                        id: bar
                        anchors { left: parent.left; leftMargin: 8; verticalCenter: parent.verticalCenter }
                        width: 3; height: 28; radius: 1.5
                        color: SchedulerUtils.lighten(row.modelData.color, 0.12)
                    }

                    Column {
                        anchors {
                            left: bar.right; leftMargin: 10
                            right: navBtn.left; rightMargin: 8
                            verticalCenter: parent.verticalCenter
                        }
                        spacing: 2
                        Text {
                            font.hintingPreference: Font.PreferDefaultHinting
                            renderType: Text.NativeRendering
                            width: parent.width
                            text: row.modelData.name
                            color: Theme.text
                            font.family: Theme.font
                            font.pixelSize: 12 * Theme.fontScale
                            font.weight: Font.DemiBold
                            font.strikeout: row.modelData.done && row.modelData.kind === "task"
                            elide: Text.ElideRight
                        }
                        Text {
                            font.hintingPreference: Font.PreferDefaultHinting
                            renderType: Text.NativeRendering
                            width: parent.width
                            text: {
                                let parts = []
                                if (row.modelData.projectName !== "")
                                    parts.push(row.modelData.projectName)
                                if (row.modelData.trail !== "")
                                    parts.push(row.modelData.trail)
                                parts.push(row.modelData.frozen ? "Frozen" : row.modelData.detail)
                                if (row.modelData.scheduled)
                                    parts.push("On this day")
                                return parts.join("  \u00b7  ")
                            }
                            color: Theme.textMuted
                            font.family: Theme.font
                            font.pixelSize: 10 * Theme.fontScale
                            elide: Text.ElideRight
                        }
                    }

                    // ">" on a project or module goes one layer deeper; "<" on
                    // a task (the end of that branch) steps back up the path.
                    Rectangle {
                        id: navBtn
                        objectName: row.modelData.canExpand ? "pickerDrill" : "pickerBackRow"
                        anchors { right: timeText.left; rightMargin: 6; verticalCenter: parent.verticalCenter }
                        width: 26; height: 26
                        radius: 8
                        color: navArea.containsMouse ? Theme.alpha(Theme.accent, 0.3) : Theme.alpha(Theme.text, 0.07)
                        border.width: 1
                        border.color: Theme.alpha(Theme.text, 0.1)
                        scale: navArea.pressed ? 0.9 : 1
                        Behavior on color { ColorAnimation { duration: 110 } }
                        Behavior on scale { NumberAnimation { duration: 80 } }
                        Icon {
                            anchors.centerIn: parent
                            name: row.modelData.canExpand ? "chevronright" : "chevronleft"
                            size: 13
                            strokeWidth: 2.4
                            color: navArea.containsMouse ? Theme.text : Theme.textMuted
                        }
                        MouseArea {
                            id: navArea
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                if (row.modelData.canExpand)
                                    root.enter(row.modelData)
                                else
                                    root.goBack()
                            }
                        }
                    }

                    Text {
                        font.hintingPreference: Font.PreferDefaultHinting
                        renderType: Text.NativeRendering
                        id: timeText
                        anchors { right: parent.right; rightMargin: 10; verticalCenter: parent.verticalCenter }
                        text: SchedulerUtils.timeLabel(Math.min(root.startMinute, 1440 - row.modelData.dur))
                            + "\u2013" + SchedulerUtils.timeLabel(row.endMinute)
                        color: Theme.alpha(Theme.text, 0.55)
                        font.family: Theme.font
                        font.pixelSize: 10 * Theme.fontScale
                    }

                    MouseArea {
                        id: rowMouse
                        anchors {
                            left: parent.left
                            right: navBtn.left
                            rightMargin: 4
                            top: parent.top; bottom: parent.bottom
                        }
                        hoverEnabled: true
                        cursorShape: row.modelData.frozen ? Qt.ArrowCursor : Qt.PointingHandCursor
                        onClicked: root.choose(row.modelData)
                    }
                }

                Text {
                    font.hintingPreference: Font.PreferDefaultHinting
                    renderType: Text.NativeRendering
                    anchors.centerIn: parent
                    visible: list.count === 0
                    text: root.query !== "" ? "Nothing matches that"
                        : (root.path.length === 0 ? "No projects yet" : "Nothing inside here yet")
                    color: Theme.textMuted
                    font.family: Theme.font
                    font.pixelSize: 12 * Theme.fontScale
                }
            }
        }
    }
}
