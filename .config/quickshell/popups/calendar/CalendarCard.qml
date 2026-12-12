import QtQuick
import "../../common/PersianCalendar.js" as PC
import "IranHolidays.js" as Holidays
import "GregorianHolidays.js" as GregorianHolidays
import "../../common"

// A single Gregorian calendar. When enabled in the settings, each day also
// shows its corresponding Jalali day number in the lower-right corner.
// The persistent footer follows the hovered day and falls back to today.
Rectangle {
    id: card

    required property var today
    property bool active: false

    readonly property int padding: 18
    readonly property int sectionGap: 14
    readonly property int gap: 4
    readonly property real contentWidth: width - 2 * padding
    readonly property real cellWidth: (contentWidth - 6 * gap) / 7
    readonly property int cellHeight: 42
    readonly property int weekdayHeight: 24
    readonly property int headerHeight: 48
    readonly property int footerHeight: 72
    readonly property int footerContentHeight: 54
    readonly property int pageHeight: weekdayHeight + gap + 6 * cellHeight + 5 * gap
    readonly property var weekdayLabels: {
        const names = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"]
        const start = CityStore.firstDayOfWeek
        return names.slice(start).concat(names.slice(0, start))
    }

    // The calendar and its settings are two horizontally sliding pages in
    // the same popup frame. The popup itself keeps the same dimensions.
    property bool settingsOpen: false

    implicitWidth: 448
    implicitHeight: body.implicitHeight + 2 * padding
    radius: 18
    clip: true
    color: Theme.bg
    border.width: 1
    border.color: Theme.border

    // The cursor is always a Gregorian date. Jalali is an annotation, never
    // a second page or a separate calendar grid.
    property date cursor: new Date(today.getFullYear(), today.getMonth(), today.getDate())

    readonly property int gYear: cursor.getFullYear()
    readonly property int gMonth: cursor.getMonth()
    // Keep Gregorian labels English even when the desktop locale is not.
    readonly property string gregorianTitle:
        Qt.locale("en_US").toString(new Date(gYear, gMonth, 1), "MMMM yyyy")
    readonly property var cursorJalali: PC.toJalali(gYear, gMonth + 1, cursor.getDate())
    readonly property string jalaliMonthTitle:
        PC.MONTHS[cursorJalali.jm - 1] + " " + PC.toPersianDigits(cursorJalali.jy)

    function makeDay(year, month, day) {
        const date = new Date(year, month - 1, day)
        const jalali = PC.toJalali(year, month, day)
        const gregorianNames = CityStore.showGregorianHolidays
            ? GregorianHolidays.get(year, month, day) : []
        const jalaliNames = CityStore.showJalaliCalendar && CityStore.showJalaliHolidays
            ? Holidays.get(jalali.jy, jalali.jm, jalali.jd) : []

        return {
            valid: true,
            day: day,
            isToday: today.getFullYear() === year
                && today.getMonth() === month - 1
                && today.getDate() === day,
            holiday: gregorianNames.length > 0 || jalaliNames.length > 0,
            jalaliDay: PC.toPersianDigits(jalali.jd),
            gregorianLabel: Qt.locale("en_US").toString(date, "dddd, d MMMM yyyy"),
            jalaliLabel: PC.WEEKDAYS_LONG[date.getDay()] + "، "
                + PC.toPersianDigits(jalali.jd) + " "
                + PC.MONTHS[jalali.jm - 1] + " "
                + PC.toPersianDigits(jalali.jy),
            gregorianHolidays: gregorianNames,
            jalaliHolidays: jalaliNames
        }
    }

    // Forty-two Gregorian cells. The selected weekday becomes the first
    // column, so both the weekday labels and day positions move together.
    // Empty leading/trailing cells keep neighbouring months out of the grid.
    function buildGregorianMonth() {
        const first = new Date(card.gYear, card.gMonth, 1)
        const count = new Date(card.gYear, card.gMonth + 1, 0).getDate()
        const offset = (first.getDay() - CityStore.firstDayOfWeek + 7) % 7
        const cells = []

        for (let i = 0; i < 42; i++) {
            const day = i - offset + 1
            if (day < 1 || day > count) {
                cells.push({ valid: false })
                continue
            }
            cells.push(card.makeDay(card.gYear, card.gMonth + 1, day))
        }

        return cells
    }

    readonly property var gregorianMonth: card.active ? card.buildGregorianMonth() : []

    // The bottom panel is always populated. Hovered days take priority;
    // when the pointer leaves the grid, today's details are shown again.
    readonly property var activeCell: {
        if (card.active && pager.hoverIndex >= 0
                && pager.hoverIndex < card.gregorianMonth.length) {
            const hovered = card.gregorianMonth[pager.hoverIndex]
            if (hovered && hovered.valid)
                return hovered
        }
        return card.makeDay(today.getFullYear(), today.getMonth() + 1, today.getDate())
    }

    // The footer is a fixed, vertically centered panel. Its content is bound
    // directly to activeCell, so dates update immediately without sliding,
    // resizing, or changing the card's geometry.

    readonly property bool isCurrentMonth:
        gYear === today.getFullYear() && gMonth === today.getMonth()

    function openSettings() {
        pager.hoverIndex = -1
        settingsOpen = true
    }

    function closeSettings() {
        settingsOpen = false
    }

    Connections {
        target: CityStore
        function onFirstDayOfWeekChanged() {
            pager.hoverIndex = -1
        }
    }

    function shiftMonth(delta) {
        const targetMonth = gMonth + delta
        const daysInTarget = new Date(gYear, targetMonth + 1, 0).getDate()
        const targetDay = Math.min(cursor.getDate(), daysInTarget)
        cursor = new Date(gYear, targetMonth, targetDay)
        pager.hoverIndex = -1
    }

    function resetMonth() {
        cursor = new Date(today.getFullYear(), today.getMonth(), today.getDate())
        pager.hoverIndex = -1
        settingsOpen = false
    }

    onActiveChanged: {
        if (!active) {
            pager.hoverIndex = -1
            settingsOpen = false
        }
    }

    component NavButton: Rectangle {
        id: nav

        required property string glyph
        signal activated()

        width: 30
        height: 30
        radius: 10
        color: navArea.pressed ? Theme.border
            : navArea.containsMouse ? Theme.surfaceHover : Theme.surface

        Behavior on color { ColorAnimation { duration: 120 } }

        Text {
            anchors.centerIn: parent
            anchors.verticalCenterOffset: -1
            text: nav.glyph
            color: navArea.containsMouse ? Theme.text : Theme.textMuted
            font.family: Theme.font
            font.pixelSize: 18 * Theme.fontScale
        }

        MouseArea {
            id: navArea
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: nav.activated()
        }
    }

    // Compact preference row with a lightweight animated switch.
    component SettingToggle: Item {
        id: setting

        property string title: ""
        property string description: ""
        property bool checked: false
        signal toggled(bool value)

        implicitHeight: 62
        height: implicitHeight

        Column {
            anchors {
                left: parent.left
                right: toggleTrack.left
                rightMargin: 12
                verticalCenter: parent.verticalCenter
            }
            spacing: 4

            Text {
                width: parent.width
                text: setting.title
                color: Theme.text
                font.family: Theme.font
                font.pixelSize: 12 * Theme.fontScale
                font.weight: Font.DemiBold
                elide: Text.ElideRight
            }

            Text {
                width: parent.width
                text: setting.description
                color: Theme.textMuted
                font.family: Theme.font
                font.pixelSize: 10 * Theme.fontScale
                elide: Text.ElideRight
            }
        }

        Rectangle {
            id: toggleTrack
            width: 38
            height: 22
            radius: 11
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            color: setting.checked ? Qt.alpha(Theme.accent, 0.28) : Theme.surface
            border.width: 1
            border.color: setting.checked ? Theme.accent : Theme.border

            Behavior on color { ColorAnimation { duration: 130 } }
            Behavior on border.color { ColorAnimation { duration: 130 } }

            Rectangle {
                width: 16
                height: 16
                radius: 8
                y: 2
                x: setting.checked ? 19 : 3
                color: setting.checked ? Theme.accent : Theme.textMuted
                Behavior on x {
                    NumberAnimation { duration: 150; easing.type: Easing.OutCubic }
                }
                Behavior on color { ColorAnimation { duration: 130 } }
            }
        }

        MouseArea {
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: setting.toggled(!setting.checked)
        }
    }

    // The date stays exactly centered. Holiday text is added beneath it
    // without moving the date; when there is no holiday, that line is empty.
    component FooterDateBlock: Item {
        id: footerDate

        required property var day
        property bool persian: false
        readonly property var holidayNames: day
            ? (persian ? day.jalaliHolidays : day.gregorianHolidays)
            : []

        Text {
            id: dateText
            anchors.centerIn: parent
            width: parent.width
            height: 18
            text: footerDate.enabled && footerDate.day
                ? (footerDate.persian
                    ? "\u2067" + footerDate.day.jalaliLabel + "\u2069"
                    : "\u2066" + footerDate.day.gregorianLabel + "\u2069")
                : ""
            elide: footerDate.persian ? Text.ElideLeft : Text.ElideRight
            wrapMode: Text.NoWrap
            horizontalAlignment: footerDate.persian ? Text.AlignRight : Text.AlignLeft
            verticalAlignment: Text.AlignVCenter
            color: Theme.text
            font.family: footerDate.persian ? Theme.persianFont : Theme.font
            font.pixelSize: 11 * Theme.fontScale
            font.weight: Font.DemiBold
        }

        Text {
            anchors.top: dateText.bottom
            anchors.topMargin: 2
            anchors.left: parent.left
            anchors.right: parent.right
            height: 16
            text: footerDate.enabled && footerDate.holidayNames.length > 0
                ? (footerDate.persian
                    ? "\u2067" + footerDate.holidayNames.join(" · ") + "\u2069"
                    : "\u2066" + footerDate.holidayNames.join(" · ") + "\u2069")
                : ""
            elide: footerDate.persian ? Text.ElideLeft : Text.ElideRight
            wrapMode: Text.NoWrap
            maximumLineCount: 1
            horizontalAlignment: footerDate.persian ? Text.AlignRight : Text.AlignLeft
            verticalAlignment: Text.AlignVCenter
            color: Theme.holiday
            font.family: footerDate.persian ? Theme.persianFont : Theme.font
            font.pixelSize: 9 * Theme.fontScale
        }
    }

    // Both pages live inside one clipped viewport. This is deliberately
    // separate from the card's rounded outer clip: every child of the outgoing
    // page is clipped at the same moving-page boundary, so borders, controls,
    // and shadows cannot remain visible along the left edge during a slide.
    Item {
        id: pageViewport
        anchors.fill: parent
        clip: true

        Column {
            id: body
            x: card.settingsOpen ? -width - 12 : card.padding
            y: card.padding
            width: card.contentWidth
            spacing: 0
            visible: !card.settingsOpen || x + width > 0

            Behavior on x {
                NumberAnimation { duration: 230; easing.type: Easing.OutCubic }
            }

        // Header: Gregorian month remains the primary and only calendar title.
        Item {
            id: header
            width: body.width
            height: card.headerHeight

            Row {
                id: controls
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                spacing: 8

                IconButton {
                    size: 30
                    iconSize: 15
                    icon: "gear"
                    tonal: true
                    iconColor: card.settingsOpen ? Theme.accent : Theme.textMuted
                    onClicked: card.openSettings()
                }

                Row {
                    spacing: 4

                    NavButton {
                        glyph: "‹"
                        onActivated: card.shiftMonth(-1)
                    }

                    NavButton {
                        glyph: "›"
                        onActivated: card.shiftMonth(1)
                    }
                }
            }

            Column {
                anchors {
                    left: parent.left
                    right: controls.left
                    rightMargin: 12
                    verticalCenter: parent.verticalCenter
                }
                spacing: 3

                Text {
                    width: parent.width
                    text: card.gregorianTitle
                    elide: Text.ElideRight
                    horizontalAlignment: Text.AlignLeft
                    color: Theme.text
                    font.family: Theme.font
                    font.pixelSize: 20 * Theme.fontScale
                    font.weight: Font.Medium
                }

                Row {
                    spacing: 8

                    Text {
                        visible: CityStore.showJalaliCalendar
                        anchors.verticalCenter: parent.verticalCenter
                        text: card.jalaliMonthTitle
                        color: Theme.textMuted
                        font.family: Theme.persianFont
                        font.pixelSize: 11 * Theme.fontScale
                    }

                    Rectangle {
                        visible: !card.isCurrentMonth
                        anchors.verticalCenter: parent.verticalCenter
                        width: todayLabel.implicitWidth + 14
                        height: 18
                        radius: 9
                        color: Qt.alpha(Theme.accent, todayArea.containsMouse ? 0.28 : 0.18)

                        Text {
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
                            onClicked: card.resetMonth()
                        }
                    }
                }
            }
        }

        Item {
            width: body.width
            height: card.sectionGap
        }

        // One Gregorian month grid. Jalali day numbers are small annotations
        // tucked into the lower-right of each corresponding Gregorian cell.
        Item {
            id: pager
            width: body.width
            height: card.pageHeight
            clip: true

            property int hoverIndex: -1

            Row {
                width: parent.width
                height: card.weekdayHeight
                spacing: card.gap

                Repeater {
                    model: card.weekdayLabels

                    delegate: Text {
                        required property string modelData
                        required property int index
                        width: card.cellWidth
                        height: card.weekdayHeight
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

            Grid {
                y: card.weekdayHeight + card.gap
                columns: 7
                columnSpacing: card.gap
                rowSpacing: card.gap

                Repeater {
                    model: card.gregorianMonth

                    delegate: Rectangle {
                        id: cell
                        required property var modelData
                        required property int index

                        readonly property bool hovered:
                            index === pager.hoverIndex && modelData.valid

                        width: card.cellWidth
                        height: card.cellHeight
                        radius: 10
                        color: modelData.valid && modelData.isToday
                            ? (hovered ? Qt.lighter(Theme.accent, 1.12) : Theme.accent)
                            : hovered
                                ? Theme.surfaceHover
                                : modelData.valid && modelData.holiday
                                    ? Qt.alpha(Theme.holiday, 0.12)
                                    : "transparent"

                        Behavior on color { ColorAnimation { duration: 90 } }

                        Text {
                            anchors.centerIn: parent
                            anchors.verticalCenterOffset: CityStore.showJalaliCalendar ? -2 : 0
                            text: modelData.valid ? String(modelData.day) : ""
                            color: modelData.isToday
                                ? "#FFFFFF"
                                : modelData.holiday ? Theme.holiday : Theme.text
                            font.family: Theme.font
                            font.pixelSize: 14 * Theme.fontScale
                            font.weight: modelData.isToday ? Font.DemiBold : Font.Normal
                        }

                        Text {
                            visible: modelData.valid && CityStore.showJalaliCalendar
                            anchors {
                                right: parent.right
                                bottom: parent.bottom
                                rightMargin: 6
                                bottomMargin: 4
                            }
                            text: modelData.valid ? modelData.jalaliDay : ""
                            color: modelData.isToday
                                ? Qt.alpha("#FFFFFF", 0.9)
                                : modelData.holiday ? Theme.holiday : Theme.textMuted
                            font.family: Theme.persianFont
                            font.pixelSize: 9 * Theme.fontScale
                        }

                        // A subtle marker distinguishes holiday dates without
                        // taking the lower-right Jalali-number position.
                        Rectangle {
                            visible: modelData.valid && modelData.holiday
                            width: 4
                            height: 4
                            radius: 2
                            color: modelData.isToday ? "#FFFFFF" : Theme.holiday
                            anchors.left: parent.left
                            anchors.bottom: parent.bottom
                            anchors.leftMargin: 6
                            anchors.bottomMargin: 5
                        }
                    }
                }
            }

            function updateHover(px, py) {
                const gridY = card.weekdayHeight + card.gap
                if (py < gridY || px < 0 || px >= pager.width) {
                    pager.hoverIndex = -1
                    return
                }

                const localY = py - gridY
                const rowPitch = card.cellHeight + card.gap
                const columnPitch = card.cellWidth + card.gap
                const row = Math.floor(localY / rowPitch)
                const column = Math.floor(px / columnPitch)
                const inRowGap = localY - row * rowPitch >= card.cellHeight
                const inColumnGap = px - column * columnPitch >= card.cellWidth

                if (row < 0 || row > 5 || column < 0 || column > 6
                        || inRowGap || inColumnGap) {
                    pager.hoverIndex = -1
                    return
                }

                pager.hoverIndex = row * 7 + column
            }

            MouseArea {
                id: dragArea
                anchors.fill: parent
                hoverEnabled: true
                preventStealing: true

                property bool dragging: false
                property real pressX: 0
                property real startOffset: 0

                onPressed: (mouse) => {
                    pager.updateHover(mouse.x, mouse.y)
                    dragArea.pressX = mouse.x
                    dragging = false
                }

                onPositionChanged: (mouse) => {
                    pager.updateHover(mouse.x, mouse.y)
                    if (!pressed)
                        return

                    if (!dragging && Math.abs(mouse.x - dragArea.pressX)
                            > Math.max(12, card.cellWidth * 0.14))
                        dragging = true
                }

                onReleased: (mouse) => {
                    if (dragging) {
                        const dx = mouse.x - dragArea.pressX
                        if (dx < 0)
                            card.shiftMonth(1)
                        else
                            card.shiftMonth(-1)
                    } else {
                        pager.updateHover(mouse.x, mouse.y)
                    }
                    dragging = false
                }

                onCanceled: dragging = false
                onExited: {
                    if (!pressed)
                        pager.hoverIndex = -1
                }
            }
        }

        Item {
            width: body.width
            height: card.sectionGap
        }

        // Persistent bilingual date and observance panel. The panel and text
        // geometry never move; only the displayed date changes on hover.
        Rectangle {
            id: footer
            width: body.width
            height: card.footerHeight
            radius: 12
            color: Theme.surface
            border.width: 1
            border.color: Theme.border
            clip: true

            Item {
                id: footerViewport
                anchors.fill: parent
                anchors.leftMargin: 14
                anchors.rightMargin: 14
                anchors.topMargin: 8
                anchors.bottomMargin: 8
                clip: true

                Row {
                    anchors.fill: parent
                    spacing: 12
                    layoutDirection: Qt.LeftToRight
                    LayoutMirroring.enabled: false

                    FooterDateBlock {
                        width: (parent.width - 25) / 2
                        height: parent.height
                        day: card.activeCell
                        persian: false
                    }

                    Rectangle {
                        width: 1
                        height: Math.min(38, parent.height - 4)
                        anchors.verticalCenter: parent.verticalCenter
                        color: Theme.border
                    }

                    FooterDateBlock {
                        width: (parent.width - 25) / 2
                        height: parent.height
                        day: card.activeCell
                        persian: true
                        enabled: CityStore.showJalaliCalendar
                    }
                }
            }
        }
    }

    // Settings is a second page inside the same card. Both pages slide in
    // opposite directions; changing preferences is saved immediately.
        Item {
            id: settingsPage
            x: card.settingsOpen ? card.padding : card.width + 12
            y: card.padding
            width: card.contentWidth
            height: body.implicitHeight
            clip: true
            // Hide only after the whole outgoing page has left the viewport.
            visible: card.settingsOpen || x < card.width
            z: 2

        Behavior on x {
            NumberAnimation { duration: 230; easing.type: Easing.OutCubic }
        }

        Rectangle {
            anchors.fill: parent
            color: Theme.bg
        }

        Column {
            anchors.fill: parent
            spacing: 0

            Item {
                width: parent.width
                height: card.headerHeight

                IconButton {
                    id: settingsBack
                    anchors.left: parent.left
                    anchors.verticalCenter: parent.verticalCenter
                    size: 30
                    iconSize: 16
                    icon: "back"
                    tonal: true
                    iconColor: Theme.text
                    onClicked: card.closeSettings()
                }

                Text {
                    anchors {
                        left: settingsBack.right
                        leftMargin: 10
                        right: parent.right
                        verticalCenter: parent.verticalCenter
                    }
                    text: "Calendar settings"
                    color: Theme.text
                    font.family: Theme.font
                    font.pixelSize: 19 * Theme.fontScale
                    font.weight: Font.Medium
                }
            }

            Item { width: parent.width; height: 10 }

            Item {
                id: weekStartPicker
                width: parent.width
                height: 58

                readonly property var dayNames: ["Sunday", "Monday", "Tuesday", "Wednesday",
                    "Thursday", "Friday", "Saturday"]
                property int displayedDay: CityStore.firstDayOfWeek
                property int incomingDay: CityStore.firstDayOfWeek
                property string displayedName: dayNames[CityStore.firstDayOfWeek]
                property string incomingName: ""
                // +1 rolls the next weekday into view from below; -1 rolls
                // the previous weekday into view from above.
                property int direction: 1
                property int queuedSteps: 0

                function requestStep(step) {
                    queuedSteps = Math.max(-14, Math.min(14, queuedSteps + step))
                    if (!rollAnimation.running)
                        startNextRoll()
                }

                function startNextRoll() {
                    if (queuedSteps === 0)
                        return

                    direction = queuedSteps > 0 ? 1 : -1
                    queuedSteps -= direction
                    incomingDay = (displayedDay + direction + 7) % 7
                    incomingName = dayNames[incomingDay]
                    currentDayLabel.y = 14
                    currentDayLabel.opacity = 1
                    incomingDayLabel.y = direction > 0 ? 50 : -22
                    incomingDayLabel.opacity = 0
                    rollAnimation.start()
                }

                Connections {
                    target: CityStore
                    function onFirstDayOfWeekChanged() {
                        if (!rollAnimation.running && weekStartPicker.queuedSteps === 0) {
                            weekStartPicker.displayedDay = CityStore.firstDayOfWeek
                            weekStartPicker.incomingDay = CityStore.firstDayOfWeek
                            weekStartPicker.displayedName = weekStartPicker.dayNames[CityStore.firstDayOfWeek]
                            weekStartPicker.incomingName = ""
                        }
                    }
                }

                Rectangle {
                    id: weekStartField
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.verticalCenter: parent.verticalCenter
                    height: 48
                    radius: 12
                    color: weekStartArea.containsMouse ? Theme.surfaceHover : Theme.surface
                    border.width: 1
                    border.color: weekStartArea.containsMouse ? Theme.accent : Theme.border

                    Behavior on color { ColorAnimation { duration: 130 } }
                    Behavior on border.color { ColorAnimation { duration: 150 } }

                    Text {
                        id: weekStartTitle
                        anchors.left: parent.left
                        anchors.leftMargin: 14
                        anchors.verticalCenter: parent.verticalCenter
                        width: parent.width * 0.52
                        text: "Start day of the week"
                        color: Theme.text
                        font.family: Theme.font
                        font.pixelSize: 12 * Theme.fontScale
                        font.weight: Font.Medium
                        elide: Text.ElideRight
                        verticalAlignment: Text.AlignVCenter
                    }

                    Item {
                        id: weekStartWheelViewport
                        anchors.left: weekStartTitle.right
                        anchors.leftMargin: 6
                        anchors.right: parent.right
                        anchors.rightMargin: 38
                        anchors.top: parent.top
                        anchors.bottom: parent.bottom
                        clip: true

                        Text {
                            id: currentDayLabel
                            anchors.horizontalCenter: parent.horizontalCenter
                            width: parent.width
                            height: 20
                            y: 14
                            text: weekStartPicker.displayedName
                            color: Theme.accent
                            font.family: Theme.font
                            font.pixelSize: 13 * Theme.fontScale
                            font.weight: Font.DemiBold
                            horizontalAlignment: Text.AlignHCenter
                            verticalAlignment: Text.AlignVCenter
                        }

                        Text {
                            id: incomingDayLabel
                            anchors.horizontalCenter: parent.horizontalCenter
                            width: parent.width
                            height: 20
                            y: 50
                            opacity: 0
                            text: weekStartPicker.incomingName
                            color: Theme.accent
                            font.family: Theme.font
                            font.pixelSize: 13 * Theme.fontScale
                            font.weight: Font.DemiBold
                            horizontalAlignment: Text.AlignHCenter
                            verticalAlignment: Text.AlignVCenter
                        }

                        ParallelAnimation {
                            id: rollAnimation
                            NumberAnimation {
                                target: currentDayLabel
                                property: "y"
                                to: weekStartPicker.direction > 0 ? -22 : 50
                                duration: 190
                                easing.type: Easing.OutCubic
                            }
                            NumberAnimation {
                                target: currentDayLabel
                                property: "opacity"
                                to: 0
                                duration: 150
                                easing.type: Easing.OutCubic
                            }
                            NumberAnimation {
                                target: incomingDayLabel
                                property: "y"
                                to: 14
                                duration: 220
                                easing.type: Easing.OutCubic
                            }
                            NumberAnimation {
                                target: incomingDayLabel
                                property: "opacity"
                                to: 1
                                duration: 175
                                easing.type: Easing.OutCubic
                            }
                            onFinished: {
                                weekStartPicker.displayedDay = weekStartPicker.incomingDay
                                weekStartPicker.displayedName = weekStartPicker.incomingName
                                CityStore.setFirstDayOfWeek(weekStartPicker.displayedDay)
                                currentDayLabel.y = 14
                                currentDayLabel.opacity = 1
                                incomingDayLabel.y = weekStartPicker.direction > 0 ? 50 : -22
                                incomingDayLabel.opacity = 0
                                weekStartPicker.incomingName = ""
                                weekStartPicker.startNextRoll()
                            }
                        }
                    }

                    // The entire fixed-height field accepts wheel input. A
                    // click on its upper/lower half is also a one-day nudge.
                    MouseArea {
                        id: weekStartArea
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onWheel: wheel => {
                            if (wheel.angleDelta.y !== 0) {
                                weekStartPicker.requestStep(wheel.angleDelta.y > 0 ? -1 : 1)
                                wheel.accepted = true
                            }
                        }
                        onClicked: mouse =>
                            weekStartPicker.requestStep(mouse.y < height / 2 ? -1 : 1)
                    }

                    Text {
                        anchors.right: parent.right
                        anchors.rightMargin: 12
                        anchors.verticalCenter: parent.verticalCenter
                        text: "↕"
                        color: Theme.textMuted
                        font.family: Theme.font
                        font.pixelSize: 18 * Theme.fontScale
                    }
                }
            }

            Item { width: parent.width; height: 10 }

            Text {
                width: parent.width
                height: 18
                text: "Date display"
                color: Theme.textMuted
                font.family: Theme.font
                font.pixelSize: 10 * Theme.fontScale
                font.weight: Font.DemiBold
                verticalAlignment: Text.AlignVCenter
            }

            SettingToggle {
                width: parent.width
                title: "Show Jalali dates"
                description: "Add Persian day numbers to Gregorian dates"
                checked: CityStore.showJalaliCalendar
                onToggled: value => CityStore.setShowJalaliCalendar(value)
            }

            Item { width: parent.width; height: 10 }

            Text {
                width: parent.width
                height: 18
                text: "Holiday calendars"
                color: Theme.textMuted
                font.family: Theme.font
                font.pixelSize: 10 * Theme.fontScale
                font.weight: Font.DemiBold
                verticalAlignment: Text.AlignVCenter
            }

            SettingToggle {
                width: parent.width
                title: "Gregorian holidays"
                description: "Show Gregorian holiday markers and names"
                checked: CityStore.showGregorianHolidays
                onToggled: value => CityStore.setShowGregorianHolidays(value)
            }

            // Keep the setting in the page layout and animate both its own
            // slide/fade and the slot height, so enabling Jalali never pops
            // text into place or abruptly pushes the following settings.
            Item {
                id: jalaliHolidaySettingSlot
                width: parent.width
                height: CityStore.showJalaliCalendar ? 62 : 0
                clip: true

                Behavior on height {
                    NumberAnimation { duration: 210; easing.type: Easing.OutCubic }
                }

                SettingToggle {
                    width: parent.width
                    height: 62
                    y: CityStore.showJalaliCalendar ? 0 : -14
                    x: CityStore.showJalaliCalendar ? 0 : -18
                    opacity: CityStore.showJalaliCalendar ? 1 : 0
                    enabled: CityStore.showJalaliCalendar
                    title: "Show Jalali holidays too?"
                    description: "Show Iranian holiday markers and names"
                    checked: CityStore.showJalaliHolidays
                    onToggled: value => CityStore.setShowJalaliHolidays(value)

                    Behavior on x {
                        NumberAnimation { duration: 210; easing.type: Easing.OutCubic }
                    }
                    Behavior on y {
                        NumberAnimation { duration: 210; easing.type: Easing.OutCubic }
                    }
                    Behavior on opacity {
                        NumberAnimation { duration: 150; easing.type: Easing.OutCubic }
                    }
                }
            }

            Item { width: parent.width; height: 10 }

            Text {
                width: parent.width
                text: "Changes are saved automatically."
                color: Theme.textMuted
                font.family: Theme.font
                font.pixelSize: 10 * Theme.fontScale
            }
        }
        }
    }
}
