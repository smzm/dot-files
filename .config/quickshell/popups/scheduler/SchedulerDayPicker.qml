import QtQuick
import "SchedulerUtils.js" as SchedulerUtils
import "../../common"

// "Which day?" sheet. The right-click menu of a task or module opens it after
// "Add to timeline" or "Add to day storage"; a tap on a day finishes the job
// (the caller's handler gets the day's "YYYY-MM-DD" key) and the sheet closes.
//
//   quick row   today, tomorrow and the next three days, one tap each
//   calendar    any other day, with month arrows (or the mouse wheel)
//
// The two modes look different on purpose. Storage is amber and only accepts
// today and later days (it keeps nothing for days that have passed); the
// timeline uses the card's accent and reaches back as far as the timeline
// does. A day that already holds something is tinted and dotted in the mode's
// colour, so you can see where things are piling up before you add more.
//
// An overlay like SchedulerPicker: fill the card with it and it is invisible
// and inert until openFor() is called. It registers as controller.overlay, so
// the card's Escape handling closes it.
Item {
    id: root

    property var controller
    property bool opened: false
    // "storage" or "timeline"
    property string mode: "storage"
    property string itemName: ""
    property string itemKind: ""
    // The day on screen behind the sheet; marked in the calendar.
    property string selectedKey: ""
    property var handler: null

    // Set when the sheet opens (the day may change while the card stays alive).
    property string minKey: ""
    property string todayKey: ""
    property int viewYear: new Date().getFullYear()
    property int viewMonth: new Date().getMonth()

    readonly property bool storage: mode === "storage"
    readonly property color tone: storage ? SchedulerUtils.BOX_COLOR : Theme.accent
    readonly property var quick: opened ? SchedulerUtils.quickDays(5) : []
    readonly property var cells: SchedulerUtils.monthCells(viewYear, viewMonth, CityStore.firstDayOfWeek)
    readonly property var weekdayLabels: {
        const names = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"]
        const start = CityStore.firstDayOfWeek
        return names.slice(start).concat(names.slice(0, start))
    }
    readonly property string monthTitle:
        Qt.locale("en_US").toString(new Date(viewYear, viewMonth, 1, 12), "MMMM yyyy")
    readonly property bool viewingMinMonth: {
        const m = SchedulerUtils.parseKey(minKey)
        return m !== null && m.y === viewYear && m.m === viewMonth
    }
    // Items (stored) or blocks (timeline) per day number of the shown month.
    readonly property var marks: {
        if (!opened)
            return ({})
        if (storage)
            return SchedulerUtils.boxMarks(SchedulerData.projects, SchedulerData.dayBox, viewYear, viewMonth)
        const raw = SchedulerUtils.monthMarks(SchedulerData.projects, SchedulerData.sched, viewYear, viewMonth)
        const out = {}
        for (const day in raw)
            out[day] = raw[day].count
        return out
    }

    readonly property real pad: 16
    readonly property real gap: 4
    readonly property real cellHeight: 32
    readonly property real cellWidth: (width - 2 * pad - 6 * gap) / 7
    readonly property real gridHeight: 6 * cellHeight + 5 * gap

    anchors.fill: parent
    visible: opened || fade.running
    enabled: opened

    // How many things wait on `key`: stored items, or timeline blocks.
    function countOn(key, box, sched, projects) {
        if (storage)
            return SchedulerUtils.dayBoxCount(projects, box, key)
        return SchedulerUtils.dayStats(projects, sched, key).count
    }

    function dayOpen(key) {
        return key >= minKey
    }

    // opts: { mode, name, kind, selectedKey }
    function openFor(opts, callback) {
        const o = opts || ({})
        mode = o.mode === "timeline" ? "timeline" : "storage"
        itemName = o.name || ""
        itemKind = o.kind || ""
        todayKey = SchedulerUtils.keyForOffset(0)
        minKey = storage ? todayKey : SchedulerUtils.scheduleCutoff()
        selectedKey = o.selectedKey || todayKey
        handler = callback || null
        // Start on the month of the day on screen, never before the first
        // day that can be chosen.
        const start = SchedulerUtils.parseKey(selectedKey >= minKey ? selectedKey : todayKey)
        viewYear = start.y
        viewMonth = start.m
        if (controller) {
            if (controller.overlay && controller.overlay !== root)
                controller.overlay.close()
            controller.overlay = root
        }
        opened = true
    }

    function close() {
        if (!opened)
            return
        opened = false
        handler = null
        if (controller && controller.overlay === root)
            controller.overlay = null
    }

    function choose(key) {
        if (!opened || !dayOpen(key))
            return
        const h = handler
        close()
        if (h)
            h(key)
    }

    function stepMonth(delta) {
        if (delta < 0 && viewingMinMonth)
            return
        const next = SchedulerUtils.shiftMonth(viewYear, viewMonth, delta)
        viewYear = next.year
        viewMonth = next.month
        gridFade.restart()
    }

    component T: Text {
        font.hintingPreference: Font.PreferDefaultHinting
        renderType: Text.NativeRendering
        font.family: Theme.font
        color: Theme.text
    }

    component RoundButton: Rectangle {
        id: rb
        property string icon: ""
        property bool active: true
        signal clicked()
        width: 28; height: 28; radius: 9
        color: rbMouse.containsMouse && rb.active ? Theme.surfaceHover : Theme.surface
        opacity: rb.active ? 1 : 0.35
        scale: rbMouse.pressed && rb.active ? 0.92 : 1
        Behavior on color { ColorAnimation { duration: 110 } }
        Behavior on scale { NumberAnimation { duration: 80 } }
        Icon {
            anchors.centerIn: parent
            name: rb.icon
            size: 13
            strokeWidth: 2.2
            color: rbMouse.containsMouse && rb.active ? Theme.text : Theme.textMuted
        }
        MouseArea {
            id: rbMouse
            anchors.fill: parent
            hoverEnabled: true
            enabled: rb.active
            cursorShape: Qt.PointingHandCursor
            onClicked: rb.clicked()
        }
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
            opacity: 0.46
        }

        Rectangle {
            id: sheet
            objectName: "dayPickerSheet"
            anchors { left: parent.left; right: parent.right }
            height: Math.min(parent.height - 20, content.implicitHeight + 2 * root.pad)
            y: root.opened ? parent.height - height : parent.height - height + 50
            radius: 18
            color: "#252528"
            border.width: 1
            border.color: Theme.alpha(root.tone, 0.28)
            Behavior on y { NumberAnimation { duration: 260; easing.type: Easing.OutCubic } }
            Behavior on border.color { ColorAnimation { duration: 160 } }

            // Square off the bottom corners; the sheet sits on the card edge.
            Rectangle {
                anchors { left: parent.left; right: parent.right; bottom: parent.bottom }
                height: parent.radius
                color: parent.color
            }

            // A wash of the mode's colour from the top edge.
            Rectangle {
                anchors { left: parent.left; right: parent.right; top: parent.top }
                height: 96
                radius: 18
                gradient: Gradient {
                    GradientStop { position: 0; color: Theme.alpha(root.tone, 0.16) }
                    GradientStop { position: 1; color: Theme.alpha(root.tone, 0) }
                }
            }

            // Swallow presses on the sheet so they never reach the backdrop;
            // the wheel steps the month.
            MouseArea {
                anchors.fill: parent
                acceptedButtons: Qt.AllButtons
                property bool locked: false
                onWheel: wheel => {
                    wheel.accepted = true
                    if (locked || wheel.angleDelta.y === 0)
                        return
                    locked = true
                    wheelLock.restart()
                    root.stepMonth(wheel.angleDelta.y < 0 ? 1 : -1)
                }
                Timer { id: wheelLock; interval: 200; onTriggered: parent.locked = false }
            }

            Column {
                id: content
                x: root.pad
                y: root.pad
                width: parent.width - 2 * root.pad
                spacing: 10

                // ---- header ----
                Item {
                    width: parent.width
                    height: 40

                    Rectangle {
                        id: badge
                        anchors { left: parent.left; verticalCenter: parent.verticalCenter }
                        width: 38; height: 38; radius: 12
                        color: Theme.alpha(root.tone, 0.2)
                        border.width: 1
                        border.color: Theme.alpha(root.tone, 0.45)
                        Icon {
                            anchors.centerIn: parent
                            name: root.storage ? "daybox" : "timeline"
                            size: 18
                            strokeWidth: 2
                            color: root.tone
                        }
                    }

                    Column {
                        anchors {
                            left: badge.right; leftMargin: 11
                            right: closeButton.left; rightMargin: 8
                            verticalCenter: parent.verticalCenter
                        }
                        spacing: 2
                        T {
                            width: parent.width
                            text: root.storage ? "Add to day storage" : "Add to timeline"
                            font.pixelSize: 15 * Theme.fontScale
                            font.weight: Font.DemiBold
                            elide: Text.ElideRight
                        }
                        T {
                            width: parent.width
                            text: (root.itemKind !== "" ? SchedulerUtils.KIND_LABEL[root.itemKind] + "  \u00b7  " : "")
                                + (root.itemName !== "" ? root.itemName : "Choose a day")
                            color: Theme.textMuted
                            font.pixelSize: 10 * Theme.fontScale
                            elide: Text.ElideRight
                        }
                    }

                    RoundButton {
                        id: closeButton
                        objectName: "dayPickerClose"
                        anchors { right: parent.right; verticalCenter: parent.verticalCenter }
                        icon: "close"
                        onClicked: root.close()
                    }
                }

                // ---- quick days ----
                Row {
                    id: quickRow
                    width: parent.width
                    spacing: 6

                    Repeater {
                        model: root.quick

                        delegate: Rectangle {
                            id: chip
                            required property var modelData
                            readonly property int n: root.opened
                                ? root.countOn(modelData.key, SchedulerData.dayBox, SchedulerData.sched, SchedulerData.projects) : 0
                            readonly property bool current: modelData.key === root.selectedKey

                            objectName: "dayPickerQuick"
                            width: (quickRow.width - 4 * quickRow.spacing) / 5
                            height: 52
                            radius: 13
                            color: chipMouse.containsMouse ? Theme.alpha(root.tone, 0.3)
                                : (n > 0 ? Theme.alpha(root.tone, 0.14) : Theme.alpha(Theme.text, 0.06))
                            border.width: 1
                            border.color: current ? Theme.alpha(root.tone, 0.85)
                                : (n > 0 ? Theme.alpha(root.tone, 0.3) : Theme.alpha(Theme.text, 0.08))
                            scale: chipMouse.pressed ? 0.95 : 1
                            Behavior on color { ColorAnimation { duration: 110 } }
                            Behavior on scale { NumberAnimation { duration: 80 } }

                            Column {
                                anchors.centerIn: parent
                                spacing: 1
                                T {
                                    anchors.horizontalCenter: parent.horizontalCenter
                                    text: chip.modelData.label
                                    font.pixelSize: 11 * Theme.fontScale
                                    font.weight: Font.DemiBold
                                }
                                T {
                                    anchors.horizontalCenter: parent.horizontalCenter
                                    text: chip.modelData.sub
                                    color: chipMouse.containsMouse ? Theme.text : Theme.textMuted
                                    font.pixelSize: 9 * Theme.fontScale
                                }
                            }

                            // How much already waits there.
                            Rectangle {
                                visible: chip.n > 0
                                anchors { top: parent.top; right: parent.right; topMargin: 5; rightMargin: 5 }
                                width: Math.max(14, countLabel.implicitWidth + 8)
                                height: 14; radius: 7
                                color: root.tone
                                T {
                                    id: countLabel
                                    anchors.centerIn: parent
                                    text: chip.n
                                    color: "#1b1b1d"
                                    font.pixelSize: 9 * Theme.fontScale
                                    font.weight: Font.Bold
                                }
                            }

                            MouseArea {
                                id: chipMouse
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: root.choose(chip.modelData.key)
                            }
                        }
                    }
                }

                // ---- month bar ----
                Item {
                    width: parent.width
                    height: 28

                    T {
                        anchors { left: parent.left; verticalCenter: parent.verticalCenter }
                        text: root.monthTitle
                        font.pixelSize: 13 * Theme.fontScale
                        font.weight: Font.DemiBold
                    }
                    Row {
                        anchors { right: parent.right; verticalCenter: parent.verticalCenter }
                        spacing: 6
                        RoundButton {
                            objectName: "dayPickerPrev"
                            icon: "chevronleft"
                            active: !root.viewingMinMonth
                            onClicked: root.stepMonth(-1)
                        }
                        RoundButton {
                            objectName: "dayPickerNext"
                            icon: "chevronright"
                            onClicked: root.stepMonth(1)
                        }
                    }
                }

                // ---- weekdays ----
                Row {
                    width: parent.width
                    spacing: root.gap
                    Repeater {
                        model: root.weekdayLabels
                        delegate: T {
                            required property string modelData
                            width: root.cellWidth
                            height: 14
                            text: modelData
                            horizontalAlignment: Text.AlignHCenter
                            color: Theme.textMuted
                            font.pixelSize: 10 * Theme.fontScale
                        }
                    }
                }

                // ---- the month ----
                Item {
                    id: grid
                    width: parent.width
                    height: root.gridHeight

                    NumberAnimation {
                        id: gridFade
                        target: grid
                        property: "opacity"
                        from: 0.15; to: 1
                        duration: 200
                        easing.type: Easing.OutCubic
                    }

                    Repeater {
                        model: root.cells

                        delegate: Rectangle {
                            id: cell
                            required property var modelData
                            required property int index
                            readonly property bool valid: modelData.valid === true
                            readonly property bool open: valid && root.dayOpen(modelData.key)
                            readonly property int n: valid ? (root.marks[modelData.day] || 0) : 0
                            readonly property bool isToday: valid && modelData.key === root.todayKey
                            readonly property bool isShown: valid && modelData.key === root.selectedKey

                            objectName: "dayPickerCell"
                            visible: valid
                            x: (index % 7) * (root.cellWidth + root.gap)
                            y: Math.floor(index / 7) * (root.cellHeight + root.gap)
                            width: root.cellWidth
                            height: root.cellHeight
                            radius: 10
                            color: open && cellMouse.containsMouse ? Theme.alpha(root.tone, 0.34)
                                : (open && n > 0 ? Theme.alpha(root.tone, 0.15) : "transparent")
                            border.width: isToday || isShown ? 1.5 : 0
                            border.color: isToday ? root.tone : Theme.alpha(Theme.text, 0.35)
                            scale: open && cellMouse.pressed ? 0.92 : 1
                            Behavior on color { ColorAnimation { duration: 100 } }
                            Behavior on scale { NumberAnimation { duration: 80 } }

                            T {
                                anchors.centerIn: parent
                                anchors.verticalCenterOffset: cell.n > 0 ? -2 : 0
                                text: cell.valid ? cell.modelData.day : ""
                                color: !cell.open ? Theme.alpha(Theme.text, 0.2)
                                    : (cell.isToday ? root.tone : Theme.text)
                                font.pixelSize: 12 * Theme.fontScale
                                font.weight: cell.isToday || cell.n > 0 ? Font.DemiBold : Font.Normal
                            }
                            Rectangle {
                                visible: cell.n > 0 && cell.open
                                anchors { horizontalCenter: parent.horizontalCenter; bottom: parent.bottom; bottomMargin: 4 }
                                width: 4; height: 4; radius: 2
                                color: root.tone
                            }

                            MouseArea {
                                id: cellMouse
                                anchors.fill: parent
                                hoverEnabled: true
                                enabled: cell.open
                                cursorShape: Qt.PointingHandCursor
                                onClicked: root.choose(cell.modelData.key)
                            }
                        }
                    }
                }

                // ---- what this does ----
                Row {
                    width: parent.width
                    spacing: 7
                    Rectangle {
                        anchors.verticalCenter: parent.verticalCenter
                        width: 6; height: 6; radius: 3
                        color: root.tone
                    }
                    T {
                        anchors.verticalCenter: parent.verticalCenter
                        width: parent.width - 13
                        text: root.storage
                            ? "Kept for the day itself, with no time. Days that pass are cleared."
                            : "Lands on the first free half hour of the day you choose."
                        color: Theme.textMuted
                        font.pixelSize: 10 * Theme.fontScale
                        elide: Text.ElideRight
                    }
                }
            }
        }
    }
}
