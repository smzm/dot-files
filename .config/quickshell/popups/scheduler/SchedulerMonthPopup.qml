import QtQuick
import "../../common/PersianCalendar.js" as PC
import "SchedulerUtils.js" as SchedulerUtils
import "../../common"

// Month picker for the scheduler card. The calendar tile in the header opens
// it; tapping a day closes it and loads that day in the timeline.
//
// Calendar convention: the same as CalendarCard. The Gregorian grid follows
// the shared first-day-of-week preference; day keys remain Gregorian "YYYY-MM-DD",
// and Jalali day numbers appear as a small annotation only when the Jalali
// setting is on. There is never a separate Jalali grid.
//
// Days that hold scheduled items get a dot under the number. The dots are
// bindings on SchedulerData.projects / SchedulerData.sched, so they appear and
// disappear on their own while the popup is open.
//
// Month navigation: drag the grid sideways (it follows the pointer and
// settles on release), scroll the wheel, or use the arrows. The card has no
// swipe gesture of its own (pages only slide from code) and the timeline's
// Flickable is vertical-only, so the swipe cannot clash with either; the
// popup's backdrop also keeps presses and wheel turns from reaching the page
// underneath.
//
// Opening: the calendar slides down from the top edge of the page area while
// the timeline slides down and out of the way (the card moves the page by
// `reveal * shift`); closing plays the same motion backwards. `reveal` runs
// from 0 (closed) to 1 (fully open).
//
// Pick mode: openPick(callback) shows the same calendar, but a tapped day goes
// to the callback instead of changing the timeline's day (used by "Move to
// day > Choose a day" in a block's right-click menu).
//
// It is an overlay like the context menu and the picker sheet: invisible and
// inert until open() is called, and registered as controller.overlay so the
// card's Escape handling closes it first. The card positions it (anchors).
Item {
    id: root

    property var controller
    // Day currently shown in the timeline ("YYYY-MM-DD").
    property string selectedKey: ""
    property bool opened: false
    property var pickHandler: null
    // 0 closed .. 1 open; drives the calendar and, through the card, the page.
    property real reveal: opened ? 1 : 0
    Behavior on reveal {
        NumberAnimation { id: revealAnim; duration: 440; easing.type: Easing.OutCubic }
    }
    // How far the page below is pushed down: the calendar's height plus gaps.
    readonly property real shift: panel.height + 8 + 14

    property int viewYear: new Date().getFullYear()
    property int viewMonth: new Date().getMonth()
    property string todayKey: SchedulerUtils.keyForOffset(0)
    property int hoverIndex: -1

    // Sliding state: dragX is the grid's offset from rest while dragging or
    // settling; pendingDelta is the month step that applies once it lands.
    property real dragX: 0
    property bool sliding: false
    property int pendingDelta: 0
    property bool wheelLocked: false

    readonly property real panelMargin: 12
    readonly property real panelPad: 14
    readonly property real gap: 4
    readonly property real headerHeight: 52
    readonly property real weekdayHeight: 22
    readonly property real cellHeight: 38
    readonly property real gridHeight: 6 * cellHeight + 5 * gap
    readonly property real viewportWidth: width - 2 * panelMargin - 2 * panelPad
    readonly property real cellWidth: (viewportWidth - 6 * gap) / 7
    readonly property var weekdayLabels: {
        const names = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"]
        const start = CityStore.firstDayOfWeek
        return names.slice(start).concat(names.slice(0, start))
    }

    readonly property var currentCells: SchedulerUtils.monthCells(
        viewYear, viewMonth, CityStore.firstDayOfWeek)
    readonly property bool viewingToday: {
        const t = SchedulerUtils.parseKey(todayKey)
        return t !== null && t.y === viewYear && t.m === viewMonth
    }
    // Gregorian labels stay English whatever the desktop locale is.
    readonly property string monthTitle:
        Qt.locale("en_US").toString(new Date(viewYear, viewMonth, 1, 12), "MMMM yyyy")
    // A Gregorian month usually spans two Jalali months, so show both.
    readonly property string jalaliTitle: {
        if (!CityStore.showJalaliCalendar)
            return ""
        const last = new Date(viewYear, viewMonth + 1, 0).getDate()
        const a = PC.toJalali(viewYear, viewMonth + 1, 1)
        const b = PC.toJalali(viewYear, viewMonth + 1, last)
        let text = PC.MONTHS[a.jm - 1] + " " + PC.toPersianDigits(a.jy)
        if (a.jm !== b.jm)
            text += " – " + PC.MONTHS[b.jm - 1]
                + (b.jy !== a.jy ? " " + PC.toPersianDigits(b.jy) : "")
        return "\u2066" + text + "\u2069"
    }

    signal daySelected(string key)

    visible: opened || revealAnim.running
    enabled: opened

    function open() {
        const p = SchedulerUtils.parseKey(selectedKey)
        const now = new Date()
        slideAnim.stop()
        sliding = false
        pendingDelta = 0
        dragX = 0
        viewYear = p ? p.y : now.getFullYear()
        viewMonth = p ? p.m : now.getMonth()
        todayKey = SchedulerUtils.keyForOffset(0)
        hoverIndex = -1
        opened = true
        if (controller) {
            // One overlay at a time: the picker sheet gives way to this.
            if (controller.overlay && controller.overlay !== root)
                controller.overlay.close()
            controller.overlay = root
        }
    }

    Connections {
        target: CityStore
        function onFirstDayOfWeekChanged() {
            root.hoverIndex = -1
        }
    }

    function openPick(handler) {
        if (!opened)
            open()
        pickHandler = handler || null
    }

    function close() {
        if (!opened)
            return
        opened = false
        pickHandler = null
        hoverIndex = -1
        if (controller && controller.overlay === root)
            controller.overlay = null
    }

    function toggle() {
        if (opened)
            close()
        else
            open()
    }

    // Animate to the next (+1) or previous (-1) month.
    function slide(delta) {
        if (sliding || delta === 0)
            return
        sliding = true
        pendingDelta = delta
        hoverIndex = -1
        slideAnim.stop()
        slideAnim.from = dragX
        slideAnim.to = -delta * viewport.width
        slideAnim.start()
    }

    function snapBack() {
        sliding = true
        pendingDelta = 0
        slideAnim.stop()
        slideAnim.from = dragX
        slideAnim.to = 0
        slideAnim.start()
    }

    function goToToday() {
        const t = SchedulerUtils.parseKey(todayKey)
        if (!t)
            return
        const delta = (t.y * 12 + t.m) - (viewYear * 12 + viewMonth)
        if (delta === 0)
            return
        if (Math.abs(delta) === 1) {
            slide(delta)
        } else {
            viewYear = t.y
            viewMonth = t.m
            hoverIndex = -1
        }
    }

    function cellAt(px, py) {
        const column = Math.floor(px / (cellWidth + gap))
        const row = Math.floor(py / (cellHeight + gap))
        if (px < 0 || py < 0 || column < 0 || column > 6 || row < 0 || row > 5)
            return -1
        const i = row * 7 + column
        return currentCells[i] && currentCells[i].valid ? i : -1
    }

    function pick(index) {
        const cell = index >= 0 ? currentCells[index] : null
        if (!cell || !cell.valid)
            return
        const handler = pickHandler
        if (handler) {
            close()
            handler(cell.key)
            return
        }
        daySelected(cell.key)
        close()
    }

    NumberAnimation {
        id: slideAnim
        target: root
        property: "dragX"
        duration: 230
        easing.type: Easing.OutCubic

        onFinished: {
            if (root.pendingDelta !== 0) {
                const next = SchedulerUtils.shiftMonth(root.viewYear, root.viewMonth, root.pendingDelta)
                // Month and offset change in the same step, so the frame
                // after the slide looks exactly like the last one.
                root.viewYear = next.year
                root.viewMonth = next.month
            }
            root.dragX = 0
            root.pendingDelta = 0
            root.sliding = false
        }
    }

    Timer {
        id: wheelTimer
        interval: 260
        onTriggered: root.wheelLocked = false
    }

    // Backdrop: a press outside the panel closes the popup and goes no
    // further; wheel turns step the month instead of scrolling the page.
    MouseArea {
        anchors.fill: parent
        acceptedButtons: Qt.AllButtons
        onPressed: root.close()
        onWheel: wheel => {
            wheel.accepted = true
            if (root.wheelLocked || root.sliding || wheel.angleDelta.y === 0)
                return
            root.wheelLocked = true
            wheelTimer.restart()
            root.slide(wheel.angleDelta.y < 0 ? 1 : -1)
        }
    }

    Item {
        id: stage
        anchors.fill: parent

        Rectangle {
            anchors.fill: parent
            color: "#000000"
            opacity: 0.34 * root.reveal
        }

        Rectangle {
            id: panel
            x: root.panelMargin
            y: -height + (height + 8) * root.reveal
            width: root.width - 2 * root.panelMargin
            height: root.panelPad * 2 + root.headerHeight + root.weekdayHeight
                + root.gap + root.gridHeight + 6
            radius: 18
            color: "#252528"
            border.width: 1
            border.color: Theme.alpha(Theme.text, 0.1)
            opacity: 0.35 + 0.65 * root.reveal

            // Swallow presses on the panel so the backdrop never sees them.
            MouseArea {
                anchors.fill: parent
                acceptedButtons: Qt.AllButtons
            }

            // ---- header: month title, Today shortcut, arrows ----
            Item {
                id: head
                x: root.panelPad
                y: root.panelPad
                width: root.viewportWidth
                height: root.headerHeight

                Row {
                    id: arrows
                    anchors { right: parent.right; verticalCenter: parent.verticalCenter }
                    spacing: 6

                    NavButton {
                        icon: "chevronleft"
                        onActivated: root.slide(-1)
                    }
                    NavButton {
                        icon: "chevronright"
                        onActivated: root.slide(1)
                    }
                }

                Column {
                    anchors {
                        left: parent.left
                        right: arrows.left
                        rightMargin: 10
                        verticalCenter: parent.verticalCenter
                    }
                    spacing: 3

                    Text {
                        font.hintingPreference: Font.PreferDefaultHinting
                        renderType: Text.NativeRendering
                        width: parent.width
                        text: root.monthTitle
                        elide: Text.ElideRight
                        color: Theme.text
                        font.family: Theme.font
                        font.pixelSize: 18 * Theme.fontScale
                        font.weight: Font.Medium
                    }

                    Row {
                        spacing: 8

                        Text {
                            font.hintingPreference: Font.PreferDefaultHinting
                            renderType: Text.NativeRendering
                            visible: root.jalaliTitle !== ""
                            anchors.verticalCenter: parent.verticalCenter
                            text: root.jalaliTitle
                            color: Theme.textMuted
                            font.family: Theme.persianFont
                            font.pixelSize: 11 * Theme.fontScale
                        }

                        Rectangle {
                            visible: !root.viewingToday
                            anchors.verticalCenter: parent.verticalCenter
                            width: todayLabel.implicitWidth + 14
                            height: 18
                            radius: 9
                            color: Qt.alpha(Theme.accent, todayArea.containsMouse ? 0.28 : 0.18)

                            Text {
                                font.hintingPreference: Font.PreferDefaultHinting
                                renderType: Text.NativeRendering
                                id: todayLabel
                                anchors.centerIn: parent
                                text: "Today"
                                color: Theme.accent
                                font.family: Theme.font
                                font.pixelSize: 10 * Theme.fontScale
                            }

                            MouseArea {
                                id: todayArea
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: root.goToToday()
                            }
                        }
                    }
                }
            }

            // ---- weekday letters (fixed; only the grid slides) ----
            Row {
                x: root.panelPad
                y: root.panelPad + root.headerHeight + 6
                width: root.viewportWidth
                spacing: root.gap

                Repeater {
                    model: root.weekdayLabels

                    delegate: Text {
                        font.hintingPreference: Font.PreferDefaultHinting
                        renderType: Text.NativeRendering
                        required property string modelData
                        required property int index
                        width: root.cellWidth
                        height: root.weekdayHeight
                        text: modelData
                        horizontalAlignment: Text.AlignHCenter
                        verticalAlignment: Text.AlignVCenter
                        color: index === 0 ? Theme.accent : Theme.textMuted
                        font.family: Theme.font
                        font.pixelSize: 10 * Theme.fontScale
                        font.weight: index === 0 ? Font.DemiBold : Font.Normal
                    }
                }
            }

            // ---- the sliding month grids: previous, current, next ----
            Item {
                id: viewport
                x: root.panelPad
                y: root.panelPad + root.headerHeight + 6 + root.weekdayHeight + root.gap
                width: root.viewportWidth
                height: root.gridHeight
                clip: true

                Item {
                    id: strip
                    x: -viewport.width + root.dragX
                    width: viewport.width * 3
                    height: viewport.height

                    MonthGrid {
                        x: 0
                        popup: root
                        year: SchedulerUtils.shiftMonth(root.viewYear, root.viewMonth, -1).year
                        month: SchedulerUtils.shiftMonth(root.viewYear, root.viewMonth, -1).month
                    }
                    MonthGrid {
                        x: viewport.width
                        popup: root
                        year: root.viewYear
                        month: root.viewMonth
                    }
                    MonthGrid {
                        x: viewport.width * 2
                        popup: root
                        year: SchedulerUtils.shiftMonth(root.viewYear, root.viewMonth, 1).year
                        month: SchedulerUtils.shiftMonth(root.viewYear, root.viewMonth, 1).month
                    }
                }

                MouseArea {
                    id: pointer
                    anchors.fill: parent
                    hoverEnabled: true
                    preventStealing: true

                    property real pressX: 0
                    property real lastX: 0
                    property real lastT: 0
                    property real velocity: 0
                    property bool dragged: false
                    // False when the press began mid-slide: such a press must
                    // not turn into a day pick when it is released.
                    property bool armed: false

                    onPressed: mouse => {
                        armed = !root.sliding
                        if (!armed)
                            return
                        pressX = mouse.x
                        lastX = mouse.x
                        lastT = Date.now()
                        velocity = 0
                        dragged = false
                        root.hoverIndex = root.cellAt(mouse.x, mouse.y)
                    }

                    onPositionChanged: mouse => {
                        if (!pressed) {
                            if (!root.sliding)
                                root.hoverIndex = root.cellAt(mouse.x, mouse.y)
                            return
                        }
                        if (!armed || root.sliding)
                            return
                        const dx = mouse.x - pressX
                        if (!dragged && Math.abs(dx) > 8) {
                            dragged = true
                            root.hoverIndex = -1
                        }
                        if (!dragged)
                            return
                        root.dragX = dx
                        const now = Date.now()
                        if (now > lastT) {
                            velocity = (mouse.x - lastX) / (now - lastT)
                            lastX = mouse.x
                            lastT = now
                        }
                    }

                    onReleased: mouse => {
                        if (!armed || root.sliding) {
                            armed = false
                            return
                        }
                        armed = false
                        if (dragged) {
                            dragged = false
                            const dx = root.dragX
                            const far = Math.abs(dx) > viewport.width * 0.22
                            const fast = Math.abs(velocity) > 0.45
                            if (far || fast) {
                                const forward = far ? dx < 0 : velocity < 0
                                root.slide(forward ? 1 : -1)
                            } else {
                                root.snapBack()
                            }
                            return
                        }
                        root.pick(root.cellAt(mouse.x, mouse.y))
                    }

                    onCanceled: {
                        armed = false
                        if (dragged) {
                            dragged = false
                            root.snapBack()
                        }
                    }

                    onExited: {
                        if (!pressed)
                            root.hoverIndex = -1
                    }
                }
            }
        }
    }

    // Round arrow button used by the header.
    component NavButton: Rectangle {
        id: nav

        required property string icon
        signal activated()

        width: 28
        height: 28
        radius: 9
        color: navArea.pressed ? Theme.border
            : navArea.containsMouse ? Theme.surfaceHover : Theme.surface
        scale: navArea.pressed ? 0.92 : 1

        Behavior on color { ColorAnimation { duration: 110 } }
        Behavior on scale { NumberAnimation { duration: 120; easing.type: Easing.OutCubic } }

        Icon {
            anchors.centerIn: parent
            name: nav.icon
            size: 14
            strokeWidth: 2.2
            color: navArea.containsMouse ? Theme.text : Theme.textMuted
        }

        MouseArea {
            id: navArea
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: nav.activated()
        }
    }

    // One month of day cells. Everything it needs comes through properties,
    // so it stays independent of the popup's ids.
    component MonthGrid: Item {
        id: mg

        required property var popup
        required property int year
        required property int month

        readonly property bool current: year === popup.viewYear && month === popup.viewMonth
        readonly property var cells: SchedulerUtils.monthCells(
            year, month, CityStore.firstDayOfWeek)
        // Re-evaluated whenever projects or the schedule change, which is
        // what keeps the dots live.
        readonly property var marks: SchedulerUtils.monthMarks(
            SchedulerData.projects, SchedulerData.sched, year, month)

        width: popup.viewportWidth
        height: popup.gridHeight

        Grid {
            columns: 7
            columnSpacing: mg.popup.gap
            rowSpacing: mg.popup.gap

            Repeater {
                model: mg.cells

                delegate: Rectangle {
                    id: cell

                    required property var modelData
                    required property int index

                    readonly property var mark: modelData.valid ? mg.marks[modelData.day] : undefined
                    readonly property bool hasMark: mark !== undefined && mark !== null
                    readonly property bool isToday: modelData.valid && modelData.key === mg.popup.todayKey
                    readonly property bool isSelected: modelData.valid && modelData.key === mg.popup.selectedKey
                    readonly property bool hovered: mg.current && modelData.valid
                        && index === mg.popup.hoverIndex

                    width: mg.popup.cellWidth
                    height: mg.popup.cellHeight
                    radius: 10
                    color: isToday
                        ? (hovered ? Qt.lighter(Theme.accent, 1.12) : Theme.accent)
                        : hovered ? Theme.surfaceHover
                        : isSelected ? Qt.alpha(Theme.accent, 0.16)
                        : Qt.alpha(Theme.text, 0)
                    border.width: isSelected ? 1.5 : 0
                    border.color: isToday ? Qt.alpha("#FFFFFF", 0.85) : Theme.accent

                    Behavior on color { ColorAnimation { duration: 90 } }

                    Text {
                        font.hintingPreference: Font.PreferDefaultHinting
                        renderType: Text.NativeRendering
                        anchors.centerIn: parent
                        anchors.verticalCenterOffset: -3
                        text: cell.modelData.valid ? String(cell.modelData.day) : ""
                        color: cell.isToday ? "#FFFFFF" : Theme.text
                        font.family: Theme.font
                        font.pixelSize: 14 * Theme.fontScale
                        font.weight: cell.isToday || cell.isSelected ? Font.DemiBold : Font.Normal
                    }

                    // Jalali day number, only when that setting is on.
                    Text {
                        font.hintingPreference: Font.PreferDefaultHinting
                        renderType: Text.NativeRendering
                        visible: cell.modelData.valid && CityStore.showJalaliCalendar
                        anchors { right: parent.right; bottom: parent.bottom; rightMargin: 5; bottomMargin: 3 }
                        text: cell.modelData.valid && CityStore.showJalaliCalendar
                            ? PC.toPersianDigits(PC.toJalali(mg.year, mg.month + 1, cell.modelData.day).jd)
                            : ""
                        color: cell.isToday ? Qt.alpha("#FFFFFF", 0.9) : Theme.textMuted
                        font.family: Theme.persianFont
                        font.pixelSize: 9 * Theme.fontScale
                    }

                    // Scheduled-day dot: accent while something is open,
                    // green once everything that day is done.
                    Rectangle {
                        anchors { horizontalCenter: parent.horizontalCenter; bottom: parent.bottom; bottomMargin: 6 }
                        width: 5
                        height: 5
                        radius: 2.5
                        color: cell.isToday ? "#FFFFFF"
                            : (cell.hasMark && cell.mark.done ? "#4cb782" : Theme.accent)
                        opacity: cell.hasMark ? 1 : 0
                        scale: cell.hasMark ? 1 : 0.4

                        Behavior on opacity { NumberAnimation { duration: 160 } }
                        Behavior on scale { NumberAnimation { duration: 180; easing.type: Easing.OutBack } }
                    }
                }
            }
        }
    }
}
