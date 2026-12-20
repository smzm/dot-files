import QtQuick
import "SchedulerUtils.js" as SchedulerUtils
import "../../common"

// Day storage sheet. Things that have to be done on a day but not at a
// particular time live here instead of on the timeline. The tray button in the
// card's header opens it (the timeline hosts the sheet).
//
// Two views on one sheet:
//   list  what the day holds: tap a row to pick the item up for the timeline
//         (the sheet closes and one click on the timeline places it at that
//         time), tap the circle of a task to change its status, the trash button
//         takes the entry out of the day (the item itself stays everywhere else)
//   add   the same tasks / modules / projects list as "Add to timeline", minus
//         the time: tap an entry to put it in the day; the sheet stays open so
//         several can be added one after another
//
// Storage has two looks. A day with nothing in it is calm and neutral: a short
// sheet with a breathing tray and one bold invitation to add something. A day
// that holds items turns amber: the sheet grows to fit them, the header glows
// and counts what is done, and each item is a tinted card. The sheet height,
// the glow and the colours all animate between the two, so adding the first
// item (or removing the last) is one smooth change rather than a swap.
//
// It is an overlay like SchedulerPicker: fill the timeline with it and it is
// invisible and inert until openFor() is called. The card's Escape handling
// closes it through controller.overlay.
Item {
    id: root

    property var controller
    property string dayKey: ""
    property string dayText: ""
    property bool opened: false
    // "list" or "add"
    property string view: "list"
    // The way into the project tree in the add view: [] is the project list,
    // then { kind, id, name } for the project and each module entered.
    property var path: []
    property string query: ""
    property string errorText: ""
    property bool busy: false

    // A stored row was tapped: the timeline takes it from here.
    signal entryGrabbed(var entry)

    readonly property bool typing: opened && view === "add" && search.activeFocus
    readonly property var stored: opened
        ? SchedulerUtils.dayBoxEntries(SchedulerData.projects, SchedulerData.dayBox, dayKey)
        : []
    readonly property bool hasItems: stored.length > 0
    readonly property color tone: SchedulerUtils.BOX_COLOR
    readonly property int doneCount: {
        let n = 0
        for (let i = 0; i < stored.length; i++)
            if (stored[i].done)
                n++
        return n
    }
    // "Today" out of "Today  ·  Mon, Dec 21".
    readonly property string dayWord: dayText.split("  \u00b7  ")[0]
    readonly property bool searching: query.trim() !== ""
    readonly property var entries: {
        if (!(opened && view === "add"))
            return []
        if (searching)
            return SchedulerUtils.browseSearch(SchedulerData.projects, query, SchedulerData.sched, dayKey)
        return SchedulerUtils.browseEntries(SchedulerData.projects, path) || []
    }
    // True when the way in leads to something that was removed meanwhile.
    readonly property bool pathBroken: opened && view === "add" && !searching
        && SchedulerUtils.browseEntries(SchedulerData.projects, path) === null
    onPathBrokenChanged: if (pathBroken) path = []
    readonly property string whereText: {
        const names = []
        for (let i = 0; i < path.length; i++)
            names.push(path[i].name)
        return names.join("  \u203a  ")
    }

    anchors.fill: parent
    visible: opened || fade.running
    enabled: opened

    onTypingChanged: {
        if (controller)
            controller.inputFocused = typing
    }

    function openFor(key, text) {
        dayKey = key
        dayText = text
        view = "list"
        path = []
        query = ""
        search.text = ""
        errorText = ""
        busy = false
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

    function showAdd() {
        errorText = ""
        query = ""
        search.text = ""
        path = []
        view = "add"
    }

    // One layer deeper into an entry's project or module.
    function enter(entry) {
        if (!entry.canEnter || searching)
            return
        errorText = ""
        path = path.concat([{ kind: entry.kind, id: entry.ref, name: entry.name }])
    }

    // One layer up; from the top layer, back to the day's list.
    function up() {
        errorText = ""
        if (searching) {
            search.text = ""
            return
        }
        if (path.length > 0)
            path = path.slice(0, -1)
        else
            showList()
    }

    function showList() {
        search.focus = false
        errorText = ""
        view = "list"
    }

    function add(entry) {
        if (busy)
            return
        if (entry.frozen) {
            errorText = "This project is frozen. Unfreeze it to add its items to a day."
            return
        }
        if (SchedulerUtils.inDayBox(SchedulerData.dayBox, dayKey, entry.kind, entry.ref))
            return
        busy = true
        errorText = ""
        SchedulerData.boxAdd(dayKey, entry.kind, entry.ref, result => {
            root.busy = false
            if (!(result && result.ok))
                root.errorText = result && result.error ? result.error : "Could not add that"
        })
    }

    function removeEntry(entry) {
        errorText = ""
        SchedulerData.boxRemove(dayKey, entry.id, ok => {
            if (!ok)
                root.errorText = SchedulerData.actionError
        })
    }

    function clearAll() {
        errorText = ""
        SchedulerData.boxClear(dayKey, result => {
            if (!(result && result.ok))
                root.errorText = SchedulerData.actionError
        })
    }

    // Hands the stored item to the timeline: the sheet closes and the item is
    // held as a ghost block until one click on the timeline places it at that
    // time (and takes it out of storage).
    function grabEntry(entry) {
        if (!controller || !entry)
            return
        close()
        entryGrabbed(entry)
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
            objectName: "dayBoxSheet"
            anchors { left: parent.left; right: parent.right }
            readonly property real maxHeight: Math.min(parent.height - 34, 520)
            // Empty: a short sheet. Filled: tall enough for every row (head,
            // rows, the add button); the add view always takes the full height.
            readonly property real wantedHeight: root.view === "add" ? maxHeight
                : (root.hasItems ? 52 + 12 + root.stored.length * 59 + 66 : 312)
            height: Math.min(maxHeight, wantedHeight)
            // The rise on open is its own offset: y must follow height changes
            // exactly, or the sheet would lag behind its own resizing.
            property real rise: root.opened ? 0 : 44
            y: parent.height - height + rise
            radius: 18
            color: "#252528"
            border.width: 1
            border.color: root.hasItems && root.view === "list"
                ? Theme.alpha(root.tone, 0.38) : Theme.alpha(Theme.text, 0.1)
            Behavior on height { NumberAnimation { duration: 280; easing.type: Easing.OutCubic } }
            Behavior on border.color { ColorAnimation { duration: 260 } }
            // Square off the bottom corners; the sheet sits on the card edge.
            Rectangle {
                anchors { left: parent.left; right: parent.right; bottom: parent.bottom }
                height: parent.radius
                color: parent.color
            }

            Behavior on rise { NumberAnimation { duration: 240; easing.type: Easing.OutCubic } }

            // The glow of a day that holds something: amber from the top edge.
            Rectangle {
                anchors { left: parent.left; right: parent.right; top: parent.top }
                height: 110
                radius: 18
                opacity: root.hasItems && root.view === "list" ? 1 : 0
                Behavior on opacity { NumberAnimation { duration: 320; easing.type: Easing.OutCubic } }
                gradient: Gradient {
                    GradientStop { position: 0; color: Theme.alpha(root.tone, 0.2) }
                    GradientStop { position: 1; color: Theme.alpha(root.tone, 0) }
                }
            }

            // Swallow presses on the sheet so they never reach the backdrop.
            MouseArea {
                anchors.fill: parent
                acceptedButtons: Qt.AllButtons
                onWheel: wheel => wheel.accepted = true
            }

            component SmallButton: Rectangle {
                id: sb
                property string icon: ""
                property string text: ""
                property bool danger: false
                signal clicked()
                height: 28
                width: label.visible ? label.implicitWidth + 24 : 28
                radius: 9
                color: sbMouse.containsMouse ? Theme.surfaceHover : Theme.surface
                scale: sbMouse.pressed ? 0.94 : 1
                Behavior on color { ColorAnimation { duration: 110 } }
                Behavior on scale { NumberAnimation { duration: 80 } }
                Icon {
                    anchors.centerIn: parent
                    visible: sb.icon !== ""
                    name: sb.icon
                    size: 13
                    strokeWidth: 2.2
                    color: sbMouse.containsMouse ? (sb.danger ? Theme.critical : Theme.text) : Theme.textMuted
                }
                Text {
                    id: label
                    font.hintingPreference: Font.PreferDefaultHinting
                    renderType: Text.NativeRendering
                    anchors.centerIn: parent
                    visible: sb.text !== ""
                    text: sb.text
                    color: sbMouse.containsMouse ? (sb.danger ? Theme.critical : Theme.text) : Theme.textMuted
                    font.family: Theme.font
                    font.pixelSize: 11 * Theme.fontScale
                    font.weight: Font.DemiBold
                }
                MouseArea {
                    id: sbMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: sb.clicked()
                }
            }

            // ---- header ----
            Item {
                id: head
                anchors { left: parent.left; right: parent.right; top: parent.top }
                height: 52

                SmallButton {
                    id: backButton
                    objectName: "dayBoxBack"
                    anchors { left: parent.left; leftMargin: 12; verticalCenter: parent.verticalCenter }
                    visible: root.view === "add"
                    icon: "chevronleft"
                    onClicked: root.up()
                }

                // The tray, in the state of the day: a neutral well when empty,
                // amber with the count when it holds something.
                Rectangle {
                    id: trayBadge
                    objectName: "dayBoxBadge"
                    visible: root.view === "list"
                    anchors { left: parent.left; leftMargin: 14; verticalCenter: parent.verticalCenter }
                    width: 34; height: 34; radius: 11
                    color: root.hasItems ? Theme.alpha(root.tone, 0.24) : Theme.alpha(Theme.text, 0.06)
                    border.width: 1
                    border.color: root.hasItems ? Theme.alpha(root.tone, 0.6) : Theme.alpha(Theme.text, 0.1)
                    Behavior on color { ColorAnimation { duration: 260 } }
                    Behavior on border.color { ColorAnimation { duration: 260 } }
                    Icon {
                        anchors.centerIn: parent
                        name: "daybox"
                        size: 16
                        strokeWidth: root.hasItems ? 2.2 : 1.8
                        color: root.hasItems ? root.tone : Theme.textMuted
                        Behavior on color { ColorAnimation { duration: 260 } }
                    }
                    Rectangle {
                        anchors { top: parent.top; right: parent.right; topMargin: -5; rightMargin: -5 }
                        width: Math.max(16, countText.implicitWidth + 8)
                        height: 16; radius: 8
                        color: root.tone
                        border.width: 1.5
                        border.color: "#252528"
                        scale: root.hasItems ? 1 : 0
                        Behavior on scale { NumberAnimation { duration: 280; easing.type: Easing.OutBack } }
                        Text {
                            id: countText
                            font.hintingPreference: Font.PreferDefaultHinting
                            renderType: Text.NativeRendering
                            anchors.centerIn: parent
                            text: root.stored.length
                            color: "#1b1b1d"
                            font.family: Theme.font
                            font.pixelSize: 9 * Theme.fontScale
                            font.weight: Font.Bold
                        }
                    }
                }

                Column {
                    anchors {
                        left: backButton.visible ? backButton.right : trayBadge.right
                        leftMargin: backButton.visible ? 10 : 11
                        right: headButtons.left; rightMargin: 8
                        verticalCenter: parent.verticalCenter
                    }
                    spacing: 2
                    Text {
                        font.hintingPreference: Font.PreferDefaultHinting
                        renderType: Text.NativeRendering
                        width: parent.width
                        text: root.view === "add" ? "Add to this day" : "Day storage"
                        color: Theme.text
                        font.family: Theme.font
                        font.pixelSize: 15 * Theme.fontScale
                        font.weight: Font.DemiBold
                        elide: Text.ElideRight
                    }
                    Text {
                        font.hintingPreference: Font.PreferDefaultHinting
                        renderType: Text.NativeRendering
                        width: parent.width
                        text: {
                            const n = root.stored.length
                            if (root.view === "add" && root.whereText !== "" && !root.searching)
                                return root.whereText
                            if (n === 0)
                                return root.dayText + "  \u00b7  Empty"
                            const count = n + (n === 1 ? " item" : " items")
                            const done = root.doneCount > 0 ? "  \u00b7  " + root.doneCount + " done" : ""
                            return root.dayText + "  \u00b7  " + count + done
                        }
                        color: root.hasItems && root.view === "list" ? Theme.alpha(root.tone, 0.95) : Theme.textMuted
                        Behavior on color { ColorAnimation { duration: 260 } }
                        font.family: Theme.font
                        font.pixelSize: 10 * Theme.fontScale
                        elide: Text.ElideRight
                    }
                }

                Row {
                    id: headButtons
                    anchors { right: parent.right; rightMargin: 12; verticalCenter: parent.verticalCenter }
                    spacing: 6
                    SmallButton {
                        objectName: "dayBoxClear"
                        visible: root.view === "list" && root.stored.length > 1
                        text: "Clear"
                        danger: true
                        onClicked: root.clearAll()
                    }
                    SmallButton {
                        objectName: "dayBoxClose"
                        icon: root.view === "add" ? "check" : "close"
                        text: ""
                        onClicked: root.close()
                    }
                }
            }

            // How much of the day's storage is finished.
            Rectangle {
                id: progressTrack
                objectName: "dayBoxProgress"
                anchors { left: parent.left; right: parent.right; top: head.bottom; leftMargin: 16; rightMargin: 16 }
                height: 3; radius: 1.5
                color: Theme.alpha(Theme.text, 0.08)
                opacity: root.hasItems && root.view === "list" ? 1 : 0
                visible: opacity > 0.01
                Behavior on opacity { NumberAnimation { duration: 260 } }
                Rectangle {
                    height: parent.height; radius: parent.radius
                    width: root.hasItems ? parent.width * root.doneCount / root.stored.length : 0
                    color: root.tone
                    Behavior on width { NumberAnimation { duration: 360; easing.type: Easing.OutCubic } }
                }
            }

            // ---- error ----
            Text {
                font.hintingPreference: Font.PreferDefaultHinting
                renderType: Text.NativeRendering
                id: errorLine
                objectName: "dayBoxError"
                anchors { left: parent.left; right: parent.right; top: head.bottom; topMargin: 6; leftMargin: 16; rightMargin: 16 }
                visible: root.errorText !== ""
                height: visible ? contentHeight + 6 : 0
                text: root.errorText
                color: Theme.critical
                wrapMode: Text.WordWrap
                font.family: Theme.font
                font.pixelSize: 11 * Theme.fontScale
            }

            // =========================== list view ===========================
            Item {
                id: listView
                anchors { left: parent.left; right: parent.right; top: errorLine.bottom; bottom: parent.bottom }
                visible: root.view === "list"

                ListView {
                    id: storedList
                    objectName: "dayBoxList"
                    anchors {
                        left: parent.left; right: parent.right
                        top: parent.top; bottom: addBar.top
                        leftMargin: 8; rightMargin: 8; bottomMargin: 6
                    }
                    clip: true
                    model: root.stored
                    spacing: 5
                    topMargin: 12
                    boundsBehavior: Flickable.StopAtBounds

                    delegate: Rectangle {
                        id: row
                        required property var modelData

                        width: ListView.view.width
                        height: 54
                        radius: 13
                        // A stored item is a card tinted in the storage colour.
                        color: rowMouse.containsMouse ? Theme.alpha(root.tone, 0.15) : Theme.alpha(root.tone, 0.07)
                        border.width: 1
                        border.color: rowMouse.containsMouse ? Theme.alpha(root.tone, 0.4) : Theme.alpha(root.tone, 0.16)
                        opacity: modelData.done ? 0.7 : 1
                        Behavior on color { ColorAnimation { duration: 110 } }
                        Behavior on border.color { ColorAnimation { duration: 110 } }

                        // Done: diagonal hatching in the project colour.
                        SchedulerHatch {
                            anchors.fill: parent
                            visible: row.modelData.done === true
                            inset: 5
                            color: SchedulerUtils.colorAlpha(SchedulerUtils.lighten(row.modelData.color, 0.15),
                                                              rowMouse.containsMouse ? 0.4 : 0.28)
                        }

                        Rectangle {
                            id: bar
                            anchors { left: parent.left; leftMargin: 8; verticalCenter: parent.verticalCenter }
                            width: 3; height: 30; radius: 1.5
                            color: SchedulerUtils.lighten(row.modelData.color, 0.12)
                        }

                        MouseArea {
                            id: rowMouse
                            objectName: "dayBoxRow"
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: root.grabEntry(row.modelData)
                        }

                        // Status of a task; tap to change it. Modules and
                        // projects show their kind instead.
                        Rectangle {
                            id: dot
                            objectName: "dayBoxStatus"
                            anchors { left: bar.right; leftMargin: 10; verticalCenter: parent.verticalCenter }
                            width: 20; height: 20; radius: 10
                            visible: row.modelData.kind === "task"
                            color: row.modelData.status === "done" ? row.modelData.color : "transparent"
                            border.width: 1.6
                            border.color: row.modelData.status === "done" ? row.modelData.color
                                : (row.modelData.status === "doing" ? Theme.accent : Theme.alpha(Theme.text, 0.35))
                            Rectangle {
                                anchors.centerIn: parent
                                visible: row.modelData.status === "doing"
                                width: 8; height: 8; radius: 4
                                color: Theme.accent
                            }
                            Icon {
                                anchors.centerIn: parent
                                visible: row.modelData.status === "done"
                                name: "check"
                                size: 11
                                strokeWidth: 2.6
                                color: "#ffffff"
                            }
                            MouseArea {
                                anchors.fill: parent
                                anchors.margins: -4
                                cursorShape: Qt.PointingHandCursor
                                onClicked: SchedulerData.cycleTask(row.modelData.ref)
                            }
                        }
                        Text {
                            id: kindTag
                            font.hintingPreference: Font.PreferDefaultHinting
                            renderType: Text.NativeRendering
                            anchors { left: bar.right; leftMargin: 10; verticalCenter: parent.verticalCenter }
                            width: 20
                            horizontalAlignment: Text.AlignHCenter
                            visible: row.modelData.kind !== "task"
                            text: row.modelData.kind === "module" ? "M" : "P"
                            color: Theme.textMuted
                            font.family: Theme.font
                            font.pixelSize: 11 * Theme.fontScale
                            font.weight: Font.Bold
                        }

                        Column {
                            anchors {
                                left: dot.right; leftMargin: 10
                                right: removeButton.left; rightMargin: 6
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
                                    const parts = []
                                    if (row.modelData.projectName !== "")
                                        parts.push(row.modelData.projectName)
                                    if (row.modelData.trail !== "")
                                        parts.push(row.modelData.trail)
                                    parts.push(row.modelData.detail)
                                    return parts.join("  \u00b7  ")
                                }
                                color: Theme.textMuted
                                font.family: Theme.font
                                font.pixelSize: 10 * Theme.fontScale
                                elide: Text.ElideRight
                            }
                        }

                        Rectangle {
                            id: removeButton
                            objectName: "dayBoxRemove"
                            anchors { right: parent.right; rightMargin: 8; verticalCenter: parent.verticalCenter }
                            width: 26; height: 26; radius: 8
                            color: removeMouse.containsMouse ? Theme.alpha(Theme.critical, 0.18) : "transparent"
                            opacity: rowMouse.containsMouse || removeMouse.containsMouse ? 1 : 0.45
                            Behavior on color { ColorAnimation { duration: 110 } }
                            Behavior on opacity { NumberAnimation { duration: 110 } }
                            Icon {
                                anchors.centerIn: parent
                                name: "trash"
                                size: 12
                                strokeWidth: 2.2
                                color: removeMouse.containsMouse ? Theme.critical : Theme.textMuted
                            }
                            MouseArea {
                                id: removeMouse
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: root.removeEntry(row.modelData)
                            }
                        }
                    }

                }

                // ---- empty day: calm, neutral, one clear invitation ----
                Item {
                    id: emptyState
                    objectName: "dayBoxEmpty"
                    anchors {
                        left: parent.left; right: parent.right
                        top: parent.top; bottom: addBar.top
                        bottomMargin: 6
                    }
                    opacity: root.hasItems ? 0 : 1
                    visible: opacity > 0.01
                    Behavior on opacity { NumberAnimation { duration: 220 } }

                    Column {
                        anchors.centerIn: parent
                        spacing: 14

                        // A tray in two slow rings; the outer one breathes.
                        Item {
                            anchors.horizontalCenter: parent.horizontalCenter
                            width: 92; height: 92

                            Rectangle {
                                id: ringOuter
                                anchors.centerIn: parent
                                width: 92; height: 92; radius: 46
                                color: "transparent"
                                border.width: 1
                                border.color: Theme.alpha(Theme.text, 0.07)
                                SequentialAnimation on scale {
                                    running: emptyState.visible && root.opened
                                    loops: Animation.Infinite
                                    NumberAnimation { to: 1.06; duration: 2200; easing.type: Easing.InOutSine }
                                    NumberAnimation { to: 1; duration: 2200; easing.type: Easing.InOutSine }
                                }
                            }
                            Rectangle {
                                anchors.centerIn: parent
                                width: 68; height: 68; radius: 34
                                color: Theme.alpha(Theme.text, 0.04)
                                border.width: 1
                                border.color: Theme.alpha(Theme.text, 0.1)
                            }
                            Icon {
                                anchors.centerIn: parent
                                name: "daybox"
                                size: 28
                                strokeWidth: 1.6
                                color: Theme.alpha(Theme.text, 0.42)
                            }
                        }

                        Column {
                            anchors.horizontalCenter: parent.horizontalCenter
                            spacing: 5
                            Text {
                                font.hintingPreference: Font.PreferDefaultHinting
                                renderType: Text.NativeRendering
                                anchors.horizontalCenter: parent.horizontalCenter
                                text: "Nothing stored for " + root.dayWord
                                color: Theme.text
                                font.family: Theme.font
                                font.pixelSize: 14 * Theme.fontScale
                                font.weight: Font.DemiBold
                            }
                            Text {
                                font.hintingPreference: Font.PreferDefaultHinting
                                renderType: Text.NativeRendering
                                anchors.horizontalCenter: parent.horizontalCenter
                                width: Math.min(emptyState.width - 48, 260)
                                horizontalAlignment: Text.AlignHCenter
                                wrapMode: Text.WordWrap
                                text: "Park things that belong to this day but have no set time."
                                color: Theme.textMuted
                                font.family: Theme.font
                                font.pixelSize: 11 * Theme.fontScale
                            }
                        }
                    }
                }

                // Empty day: a bold amber button. Day with items: a quiet outline,
                // so the items stay the loudest thing on the sheet.
                Rectangle {
                    id: addBar
                    objectName: "dayBoxAdd"
                    anchors { left: parent.left; right: parent.right; bottom: parent.bottom; leftMargin: 14; rightMargin: 14; bottomMargin: 14 }
                    height: 40
                    radius: 13
                    color: root.hasItems
                        ? (addMouse.containsMouse ? Theme.alpha(root.tone, 0.2) : Theme.alpha(root.tone, 0.1))
                        : (addMouse.containsMouse ? Qt.lighter(root.tone, 1.12) : root.tone)
                    border.width: 1
                    border.color: root.hasItems ? Theme.alpha(root.tone, 0.4) : Theme.alpha(root.tone, 0)
                    scale: addMouse.pressed ? 0.985 : 1
                    Behavior on color { ColorAnimation { duration: 200 } }
                    Behavior on border.color { ColorAnimation { duration: 200 } }
                    Behavior on scale { NumberAnimation { duration: 80 } }
                    Row {
                        anchors.centerIn: parent
                        spacing: 7
                        Icon {
                            anchors.verticalCenter: parent.verticalCenter
                            name: "plus"
                            size: 13
                            strokeWidth: 2.5
                            color: root.hasItems ? root.tone : "#1b1b1d"
                            Behavior on color { ColorAnimation { duration: 200 } }
                        }
                        Text {
                            font.hintingPreference: Font.PreferDefaultHinting
                            renderType: Text.NativeRendering
                            anchors.verticalCenter: parent.verticalCenter
                            text: root.hasItems ? "Add another" : "Add your first item"
                            color: root.hasItems ? root.tone : "#1b1b1d"
                            font.family: Theme.font
                            font.pixelSize: 12 * Theme.fontScale
                            font.weight: Font.DemiBold
                            Behavior on color { ColorAnimation { duration: 200 } }
                        }
                    }
                    MouseArea {
                        id: addMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: root.showAdd()
                    }
                }
            }

            // ============================ add view ============================
            Item {
                id: addView
                anchors { left: parent.left; right: parent.right; top: errorLine.bottom; bottom: parent.bottom }
                visible: root.view === "add"

                // ---- search ----
                Rectangle {
                    id: searchBox
                    anchors { left: parent.left; right: parent.right; top: parent.top; leftMargin: 14; rightMargin: 14 }
                    height: 34
                    radius: 11
                    color: Theme.alpha(Theme.text, 0.05)
                    border.width: 1
                    border.color: search.activeFocus ? Theme.alpha(root.tone, 0.7) : Theme.alpha(Theme.text, 0.1)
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
                        objectName: "dayBoxSearch"
                        anchors { left: searchGlyph.right; leftMargin: 8; right: parent.right; rightMargin: 10; verticalCenter: parent.verticalCenter }
                        color: Theme.text
                        selectionColor: root.tone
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
                        text: "Search projects, modules and tasks…"
                        color: Theme.alpha(Theme.text, 0.38)
                        font.family: Theme.font
                        font.pixelSize: 12 * Theme.fontScale
                    }
                }

                // ---- one layer of the tree (or the search results) ----
                ListView {
                    id: pickList
                    objectName: "dayBoxPickList"
                    anchors {
                        left: parent.left; right: parent.right
                        top: searchBox.bottom; topMargin: 8
                        bottom: parent.bottom; bottomMargin: 8
                        leftMargin: 8; rightMargin: 8
                    }
                    clip: true
                    model: root.entries
                    spacing: 2
                    boundsBehavior: Flickable.StopAtBounds

                    delegate: Rectangle {
                        id: pick
                        required property var modelData

                        // Follows the live storage so the tick appears as
                        // soon as the helper has saved the entry.
                        readonly property bool inBox: SchedulerData.dayBox !== undefined
                            && SchedulerUtils.inDayBox(SchedulerData.dayBox, root.dayKey, modelData.kind, modelData.ref) !== null
                        readonly property bool enterable: modelData.canEnter === true && !root.searching

                        width: ListView.view.width
                        height: 50
                        radius: 11
                        color: inBox ? Theme.alpha(root.tone, 0.12)
                            : (pickMouse.containsMouse && enterable ? Theme.alpha(Theme.text, 0.07) : Theme.alpha(Theme.text, 0))
                        opacity: modelData.frozen ? 0.45 : (modelData.done ? 0.7 : 1)
                        Behavior on color { ColorAnimation { duration: 100 } }

                        // Behind the buttons: a tap on the row goes in.
                        MouseArea {
                            id: pickMouse
                            objectName: "dayBoxPick"
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: pick.enterable ? Qt.PointingHandCursor : Qt.ArrowCursor
                            onClicked: root.enter(pick.modelData)
                        }

                        Rectangle {
                            id: pbar
                            anchors { left: parent.left; leftMargin: 8; verticalCenter: parent.verticalCenter }
                            width: 3; height: 28; radius: 1.5
                            color: SchedulerUtils.lighten(pick.modelData.color, 0.12)
                        }

                        Column {
                            anchors {
                                left: pbar.right; leftMargin: 10
                                right: buttons.left; rightMargin: 8
                                verticalCenter: parent.verticalCenter
                            }
                            spacing: 2
                            Text {
                                font.hintingPreference: Font.PreferDefaultHinting
                                renderType: Text.NativeRendering
                                width: parent.width
                                text: pick.modelData.name
                                color: Theme.text
                                font.family: Theme.font
                                font.pixelSize: 12 * Theme.fontScale
                                font.weight: Font.DemiBold
                                font.strikeout: pick.modelData.done && pick.modelData.kind === "task"
                                elide: Text.ElideRight
                            }
                            Text {
                                font.hintingPreference: Font.PreferDefaultHinting
                                renderType: Text.NativeRendering
                                width: parent.width
                                text: {
                                    const parts = []
                                    parts.push(SchedulerUtils.KIND_LABEL[pick.modelData.kind])
                                    if (pick.modelData.projectName !== "")
                                        parts.push(pick.modelData.projectName)
                                    if (pick.modelData.trail !== "")
                                        parts.push(pick.modelData.trail)
                                    parts.push(pick.modelData.frozen ? "Frozen" : pick.modelData.detail)
                                    return parts.join("  \u00b7  ")
                                }
                                color: Theme.textMuted
                                font.family: Theme.font
                                font.pixelSize: 10 * Theme.fontScale
                                elide: Text.ElideRight
                            }
                        }

                        Row {
                            id: buttons
                            anchors { right: parent.right; rightMargin: 8; verticalCenter: parent.verticalCenter }
                            spacing: 6

                            // Add to the day.
                            Rectangle {
                                id: addButton
                                objectName: "dayBoxAddButton"
                                width: 28; height: 28; radius: 9
                                color: pick.inBox ? root.tone
                                    : (addBtnMouse.containsMouse ? Theme.alpha(root.tone, 0.3) : Theme.alpha(Theme.text, 0.07))
                                border.width: 1
                                border.color: pick.inBox ? root.tone : (addBtnMouse.containsMouse ? Theme.alpha(root.tone, 0.6) : Theme.alpha(Theme.text, 0.12))
                                scale: addBtnMouse.pressed ? 0.92 : 1
                                Behavior on color { ColorAnimation { duration: 110 } }
                                Behavior on scale { NumberAnimation { duration: 80 } }
                                Icon {
                                    anchors.centerIn: parent
                                    name: pick.inBox ? "check" : "plus"
                                    size: 12
                                    strokeWidth: 2.4
                                    color: pick.inBox ? "#1b1b1d" : (addBtnMouse.containsMouse ? root.tone : Theme.textMuted)
                                }
                                MouseArea {
                                    id: addBtnMouse
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: pick.modelData.frozen || pick.inBox ? Qt.ArrowCursor : Qt.PointingHandCursor
                                    onClicked: root.add(pick.modelData)
                                }
                            }

                            // One layer deeper.
                            Rectangle {
                                id: enterButton
                                objectName: "dayBoxEnterButton"
                                visible: pick.enterable
                                width: 28; height: 28; radius: 9
                                color: enterMouse.containsMouse ? Theme.surfaceHover : Theme.surface
                                scale: enterMouse.pressed ? 0.92 : 1
                                Behavior on color { ColorAnimation { duration: 110 } }
                                Behavior on scale { NumberAnimation { duration: 80 } }
                                Icon {
                                    anchors.centerIn: parent
                                    name: "chevronright"
                                    size: 13
                                    strokeWidth: 2.2
                                    color: enterMouse.containsMouse ? Theme.text : Theme.textMuted
                                }
                                MouseArea {
                                    id: enterMouse
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: root.enter(pick.modelData)
                                }
                            }
                        }
                    }

                    Text {
                        font.hintingPreference: Font.PreferDefaultHinting
                        renderType: Text.NativeRendering
                        anchors.centerIn: parent
                        visible: pickList.count === 0
                        text: root.searching ? "Nothing matches that"
                            : (root.path.length === 0 ? "No projects yet" : "Nothing in here yet")
                        color: Theme.textMuted
                        font.family: Theme.font
                        font.pixelSize: 12 * Theme.fontScale
                    }
                }
            }
        }
    }
}
