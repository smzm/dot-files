import QtQuick
import ".."
import "PersianCalendar.js" as PC
import "IranHolidays.js" as Holidays
import "GregorianHolidays.js" as GregorianHolidays

// The calendar card shown inside the shared popup (PopupHost.qml).
//
// It deliberately mirrors WeatherCard: same width, corner radius, border,
// 18px padding and type scale, so switching between the two feels like one
// window changing its content. Everything is in logical pixels, so it
// scales with the compositor instead of the monitor resolution.
//
// Shows the Gregorian and Persian (Jalali) months and lets the user swipe
// or toggle between them.
Rectangle {
    id: card

    required property var today

    // True while the popup is showing this card.
    property bool active: false

    // ---- layout ----
    readonly property int padding: 18
    readonly property int sectionGap: 14
    readonly property int gap: 4
    readonly property real contentWidth: width - 2 * padding
    readonly property real cellWidth: (contentWidth - 6 * gap) / 7
    readonly property int cellHeight: 38
    readonly property int weekdayHeight: 24
    readonly property int headerHeight: 48
    readonly property int footerHeight: 52
    readonly property int pageHeight: weekdayHeight + gap + 6 * cellHeight + 5 * gap

    implicitWidth: 448
    implicitHeight: body.implicitHeight + 2 * padding
    radius: 18
    color: Theme.bg
    border.width: 1
    border.color: Theme.border

    // 0 = Gregorian, 1 = Persian
    property int mode: 0
    onModeChanged: {
        pager.hoverIndex = -1
        pager.pinnedIndex = -1
        pager.offset = mode * pager.width
    }

    // Exposed for tests: horizontal position of the sliding pager.
    readonly property real pageOffset: pager.offset

    // The default mode is only applied at construction time, when
    // onModeChanged does not fire, so align the pager once.
    Component.onCompleted: pager.offset = mode * pager.width

    // The month currently being browsed, shared by both calendars so that
    // sliding from one to the other keeps showing roughly the same date.
    property date cursor: new Date(today.getFullYear(), today.getMonth(), today.getDate())

    readonly property int gYear: cursor.getFullYear()
    readonly property int gMonth: cursor.getMonth()

    readonly property var jalali: PC.toJalali(gYear, gMonth + 1, cursor.getDate())
    readonly property int jYear: jalali.jy
    readonly property int jMonth: jalali.jm
    readonly property var jalaliToday: PC.toJalaliDate(today)

    readonly property string gregorianTitle:
        Qt.formatDate(new Date(gYear, gMonth, 1), "MMMM yyyy")

    readonly property string persianTitle:
        PC.MONTHS[jMonth - 1] + " " + PC.toPersianDigits(jYear)

    // 42 Gregorian cells (6 weeks), no cell outside the month.
    // This is only built while the card is on screen. A hidden calendar used
    // to rebuild both months on every minute tick and keep 84 cell delegates
    // alive, which was pure background work.
    function buildGregorianMonth() {
        const first = new Date(card.gYear, card.gMonth, 1)
        const count = new Date(card.gYear, card.gMonth + 1, 0).getDate()
        const offset = first.getDay()
        const cells = []

        for (let i = 0; i < 42; i++) {
            const day = i - offset + 1

            if (day < 1 || day > count) {
                cells.push({ valid: false })
                continue
            }

            const j = PC.toJalali(card.gYear, card.gMonth + 1, day)
            const names = GregorianHolidays.get(card.gYear, card.gMonth + 1, day)
            const date = new Date(card.gYear, card.gMonth, day)

            cells.push({
                valid: true,
                day: day,
                names: names,
                holiday: names.length > 0,
                isToday: card.today.getFullYear() === card.gYear
                    && card.today.getMonth() === card.gMonth
                    && card.today.getDate() === day,
                gregorianLabel: Qt.formatDate(date, "d MMM yyyy"),
                jalaliLabel: PC.toPersianDigits(j.jd) + " " + PC.MONTHS[j.jm - 1]
                    + " " + PC.toPersianDigits(j.jy),
                gregorianShort: Qt.formatDate(date, "d MMM"),
                jalaliShort: PC.toPersianDigits(j.jd) + " " + PC.MONTHS[j.jm - 1]
            })
        }

        return cells
    }

    readonly property var gregorianMonth: card.active ? card.buildGregorianMonth() : []

    // 42 Persian cells, weeks starting on Saturday.
    function buildPersianMonth() {
        const count = PC.monthLength(card.jYear, card.jMonth)
        const offset = PC.jalaliWeekday(card.jYear, card.jMonth, 1)
        const cells = []

        for (let i = 0; i < 42; i++) {
            const day = i - offset + 1

            if (day < 1 || day > count) {
                cells.push({ valid: false })
                continue
            }

            const names = Holidays.get(card.jYear, card.jMonth, day)
            const g = PC.toGregorian(card.jYear, card.jMonth, day)
            const date = new Date(g.gy, g.gm - 1, g.gd)

            cells.push({
                valid: true,
                day: day,
                names: names,
                holiday: names.length > 0,
                isToday: card.jalaliToday.jy === card.jYear
                    && card.jalaliToday.jm === card.jMonth
                    && card.jalaliToday.jd === day,
                gregorianLabel: Qt.formatDate(date, "d MMM yyyy"),
                jalaliLabel: PC.toPersianDigits(day) + " " + PC.MONTHS[card.jMonth - 1]
                    + " " + PC.toPersianDigits(card.jYear),
                gregorianShort: Qt.formatDate(date, "d MMM"),
                jalaliShort: PC.toPersianDigits(day) + " " + PC.MONTHS[card.jMonth - 1]
            })
        }

        return cells
    }

    readonly property var persianMonth: card.active ? card.buildPersianMonth() : []

    readonly property var activeCell: {
        if (!card.active)
            return null

        const list = card.mode === 0 ? card.gregorianMonth : card.persianMonth
        const index = pager.hoverIndex >= 0 ? pager.hoverIndex : pager.pinnedIndex

        if (index < 0 || index >= list.length)
            return null

        const cell = list[index]
        return cell && cell.valid ? cell : null
    }

    // First holiday of the active calendar from today onwards, so the
    // footer is useful even when the visible month has none.
    readonly property var nextHoliday: {
        if (!card.active)
            return null

        if (card.mode === 0)
            return card.nextGregorianHoliday

        const t = card.jalaliToday
        let jy = t.jy
        let jm = t.jm
        let jd = t.jd

        for (let i = 0; i < 400; i++) {
            const names = Holidays.get(jy, jm, jd)

            if (names.length > 0) {
                const g = PC.toGregorian(jy, jm, jd)
                const date = new Date(g.gy, g.gm - 1, g.gd)

                return {
                    names: names,
                    ahead: i,
                    gregorianShort: Qt.formatDate(date, "d MMM yyyy"),
                    jalaliShort: PC.toPersianDigits(jd) + " " + PC.MONTHS[jm - 1]
                        + " " + PC.toPersianDigits(jy)
                }
            }

            jd += 1
            if (jd > PC.monthLength(jy, jm)) {
                jd = 1
                jm += 1
                if (jm > 12) {
                    jm = 1
                    jy += 1
                }
            }
        }

        return null
    }

    readonly property var nextGregorianHoliday: {
        if (!card.active)
            return null

        const start = new Date(card.today.getFullYear(), card.today.getMonth(),
            card.today.getDate())

        for (let i = 0; i < 400; i++) {
            const date = new Date(start.getFullYear(), start.getMonth(), start.getDate() + i)
            const names = GregorianHolidays.get(date.getFullYear(), date.getMonth() + 1,
                date.getDate())

            if (names.length > 0) {
                const j = PC.toJalali(date.getFullYear(), date.getMonth() + 1, date.getDate())

                return {
                    names: names,
                    ahead: i,
                    gregorianShort: Qt.formatDate(date, "d MMM yyyy"),
                    jalaliShort: PC.toPersianDigits(j.jd) + " " + PC.MONTHS[j.jm - 1]
                        + " " + PC.toPersianDigits(j.jy)
                }
            }
        }

        return null
    }

    function setMode(value) {
        if (card.mode !== value)
            card.mode = value
    }

    function shiftMonth(delta) {
        if (card.mode === 0) {
            const day = Math.min(card.cursor.getDate(), 28)
            card.cursor = new Date(card.gYear, card.gMonth + delta, day)
        } else {
            let year = card.jYear
            let month = card.jMonth + delta

            if (month < 1) {
                month = 12
                year -= 1
            } else if (month > 12) {
                month = 1
                year += 1
            }

            const day = Math.min(card.jalali.jd, PC.monthLength(year, month))
            card.cursor = PC.toGregorianDate(year, month, day)
        }

        pager.hoverIndex = -1
        pager.pinnedIndex = -1
    }

    // Called when the popup opens so it always starts on today's month.
    function resetMonth() {
        card.cursor = new Date(today.getFullYear(), today.getMonth(), today.getDate())
        pager.hoverIndex = -1
        pager.pinnedIndex = -1
    }

    readonly property bool isCurrentMonth: card.mode === 0
        ? (card.gYear === card.today.getFullYear() && card.gMonth === card.today.getMonth())
        : (card.jYear === card.jalaliToday.jy && card.jMonth === card.jalaliToday.jm)

    // Footer: the hovered (or tapped) day, otherwise the next holiday.
    // The Gregorian text is always on the left and the Jalali text on the
    // right, whichever calendar is showing. The prefix ("Next holiday") and
    // the holiday names go on the side of the calendar being viewed.
    readonly property var footerSource: {
        const cell = card.activeCell
        if (cell)
            return { greg: cell.gregorianLabel, jalali: cell.jalaliLabel,
                     names: cell.names, prefix: "" }

        const next = card.nextHoliday
        if (!next)
            return null

        const today = next.ahead === 0
        return { greg: next.gregorianShort, jalali: next.jalaliShort, names: next.names,
                 prefix: card.mode === 0
                     ? (today ? "Today · " : "Next holiday · ")
                     : (today ? "امروز: " : "تعطیل بعدی: ") }
    }

    readonly property string footerLeft: {
        const src = card.footerSource
        if (!src)
            return card.mode === 0 ? "Hover a day for details" : ""
        return (card.mode === 0 ? src.prefix : "") + src.greg
    }

    readonly property string footerRight: {
        const src = card.footerSource
        if (!src)
            return card.mode === 1 ? "برای جزئیات روی یک روز بروید" : ""
        return (card.mode === 1 ? src.prefix : "") + src.jalali
    }

    readonly property string footerDetail: card.footerSource
        ? card.footerSource.names.join(" · ")
        : ""

    readonly property bool footerHighlight: footerDetail !== ""


    component NavButton: Rectangle {
        id: nav

        required property string glyph
        signal activated()

        width: 30
        height: 30
        radius: 10
        color: navArea.pressed ? Theme.border
            : navArea.containsMouse ? Theme.surfaceHover : Theme.surface

        Behavior on color {
            ColorAnimation { duration: 120 }
        }

        Text {
            anchors.centerIn: parent
            anchors.verticalCenterOffset: -1
            text: nav.glyph
            color: navArea.containsMouse ? Theme.text : Theme.textMuted
            font.family: Theme.font
            font.pixelSize: 18
        }

        MouseArea {
            id: navArea
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: nav.activated()
        }
    }

    // Segmented control with a sliding thumb.
    component ModeToggle: Rectangle {
        id: toggle

        readonly property real inset: 3

        width: 140
        height: 30
        radius: 10
        color: Theme.surface
        border.width: 1
        border.color: Theme.border

        Rectangle {
            x: toggle.inset + card.mode * (toggle.width - 2 * toggle.inset) / 2
            y: toggle.inset
            width: (toggle.width - 2 * toggle.inset) / 2
            height: toggle.height - 2 * toggle.inset
            radius: toggle.radius - 3
            color: Theme.surfaceHover

            Behavior on x {
                NumberAnimation { duration: 180; easing.type: Easing.OutCubic }
            }
        }

        Row {
            anchors.fill: parent
            anchors.margins: toggle.inset

            Repeater {
                model: ["Gregorian", "Jalali"]

                delegate: Item {
                    required property string modelData
                    required property int index

                    width: parent.width / 2
                    height: parent.height

                    Text {
                        anchors.centerIn: parent
                        text: modelData
                        color: card.mode === index ? Theme.text : Theme.textMuted
                        font.family: Theme.font
                        font.pixelSize: 11

                        Behavior on color {
                            ColorAnimation { duration: 150 }
                        }
                    }

                    MouseArea {
                        anchors.fill: parent
                        cursorShape: Qt.PointingHandCursor
                        onClicked: card.setMode(index)
                    }
                }
            }
        }
    }

    component MonthPage: Item {
        id: page

        required property var days
        required property var weekdays
        required property bool rtl
        required property int hoverIndex

        Row {
            width: page.width
            height: card.weekdayHeight
            spacing: card.gap
            layoutDirection: page.rtl ? Qt.RightToLeft : Qt.LeftToRight

            Repeater {
                model: page.weekdays

                delegate: Text {
                    required property string modelData

                    width: card.cellWidth
                    height: card.weekdayHeight
                    text: modelData
                    horizontalAlignment: Text.AlignHCenter
                    verticalAlignment: Text.AlignVCenter
                    color: Theme.textMuted
                    font.family: page.rtl ? Theme.persianFont : Theme.font
                    font.pixelSize: 11
                }
            }
        }

        Grid {
            y: card.weekdayHeight + card.gap
            columns: 7
            columnSpacing: card.gap
            rowSpacing: card.gap
            layoutDirection: page.rtl ? Qt.RightToLeft : Qt.LeftToRight

            Repeater {
                model: page.days

                delegate: Rectangle {
                    id: cell

                    required property var modelData
                    required property int index

                    readonly property bool hovered: index === page.hoverIndex && modelData.valid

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

                    Behavior on color {
                        ColorAnimation { duration: 90 }
                    }

                    Text {
                        anchors.centerIn: parent
                        text: modelData.valid
                            ? (page.rtl
                                ? PC.toPersianDigits(modelData.day)
                                : "" + modelData.day)
                            : ""
                        color: modelData.isToday
                            ? "#FFFFFF"
                            : modelData.holiday
                                ? Theme.holiday
                                : Theme.text
                        font.family: page.rtl ? Theme.persianFont : Theme.font
                        font.pixelSize: 14
                        font.weight: modelData.isToday ? Font.DemiBold : Font.Normal
                    }

                    // Holiday marker under the number
                    Rectangle {
                        visible: modelData.valid && modelData.holiday
                        width: 4
                        height: 4
                        radius: 2
                        color: modelData.isToday ? "#FFFFFF" : Theme.holiday
                        anchors.horizontalCenter: parent.horizontalCenter
                        anchors.bottom: parent.bottom
                        anchors.bottomMargin: 5
                    }
                }
            }
        }
    }

    Column {
        id: body

        x: card.padding
        y: card.padding
        width: card.contentWidth
        spacing: card.sectionGap

        // ---- header: month title, calendar switch, month navigation ----
        Item {
            id: header
            width: body.width
            height: card.headerHeight

            Row {
                id: controls
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                spacing: 8

                ModeToggle {}

                Row {
                    spacing: 4

                    NavButton {
                        glyph: "‹"
                        onActivated: card.shiftMonth(card.mode === 0 ? -1 : 1)
                    }

                    NavButton {
                        glyph: "›"
                        onActivated: card.shiftMonth(card.mode === 0 ? 1 : -1)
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
                spacing: 4

                Text {
                    width: parent.width
                    text: card.mode === 0 ? card.gregorianTitle : card.persianTitle
                    elide: Text.ElideRight
                    horizontalAlignment: Text.AlignLeft
                    color: Theme.text
                    font.family: card.mode === 0 ? Theme.font : Theme.persianFont
                    font.pixelSize: 20
                    font.weight: Font.Medium
                }

                Row {
                    spacing: 8

                    // The same month in the other calendar
                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        text: card.mode === 0 ? card.persianTitle : card.gregorianTitle
                        color: Theme.textMuted
                        font.family: card.mode === 0 ? Theme.persianFont : Theme.font
                        font.pixelSize: 12
                    }

                    // Only offered while browsing another month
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
                            font.pixelSize: 10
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

        // ---- month grid: both calendars side by side, one in view ----
        Item {
            id: pager

            width: body.width
            height: card.pageHeight
            clip: true

            property real offset: 0
            property bool manual: false
            property int hoverIndex: -1
            property int pinnedIndex: -1

            // Tapped day stays highlighted on touch screens
            readonly property int highlightIndex: hoverIndex >= 0 ? hoverIndex : pinnedIndex

            onWidthChanged: {
                if (!manual)
                    offset = card.mode * width
            }

            Behavior on offset {
                enabled: !pager.manual
                NumberAnimation {
                    duration: 260
                    easing.type: Easing.OutCubic
                }
            }

            MonthPage {
                x: -pager.offset
                width: pager.width
                days: card.gregorianMonth
                weekdays: ["S", "M", "T", "W", "T", "F", "S"]
                rtl: false
                hoverIndex: card.mode === 0 ? pager.highlightIndex : -1
            }

            MonthPage {
                x: pager.width - pager.offset
                width: pager.width
                days: card.persianMonth
                weekdays: PC.WEEKDAYS_SHORT
                rtl: true
                hoverIndex: card.mode === 1 ? pager.highlightIndex : -1
            }

            function updateHover(px, py) {
                const gridY = card.weekdayHeight + card.gap

                if (py < gridY || px < 0 || px >= pager.width) {
                    pager.hoverIndex = -1
                    return
                }

                const row = Math.floor((py - gridY) / (card.cellHeight + card.gap))
                let column = Math.floor(px / (card.cellWidth + card.gap))

                if (row < 0 || row > 5) {
                    pager.hoverIndex = -1
                    return
                }

                column = Math.max(0, Math.min(6, column))
                if (card.mode === 1)
                    column = 6 - column

                pager.hoverIndex = row * 7 + column
            }

            function settle() {
                pager.manual = false
                pager.offset = card.mode * pager.width
            }

            MouseArea {
                id: dragArea

                anchors.fill: parent
                hoverEnabled: true
                preventStealing: true

                property bool dragging: false
                property real pressX: 0
                property real pressTime: 0
                property real startOffset: 0

                onPressed: (mouse) => {
                    // A touch tap has no preceding hover, so resolve the
                    // pressed cell here as well as while moving.
                    pager.updateHover(mouse.x, mouse.y)
                    pager.manual = true
                    dragArea.pressX = mouse.x
                    dragArea.pressTime = Date.now()
                    dragArea.startOffset = pager.offset
                    dragging = false
                }

                onPositionChanged: (mouse) => {
                    pager.updateHover(mouse.x, mouse.y)

                    if (!pressed)
                        return

                    const dx = mouse.x - dragArea.pressX

                    if (!dragging && Math.abs(dx) > Math.max(6, card.cellWidth * 0.08))
                        dragging = true

                    if (dragging) {
                        const limit = pager.width * 0.2
                        pager.offset = Math.max(-limit, Math.min(pager.width + limit,
                            dragArea.startOffset - dx))
                    }
                }

                onReleased: (mouse) => {
                    if (dragging) {
                        const dx = mouse.x - dragArea.pressX
                        const elapsed = Math.max(1, Date.now() - dragArea.pressTime)
                        const velocity = dx / elapsed
                        let target = card.mode

                        if (dx < -pager.width * 0.14 || velocity < -0.35)
                            target = 1
                        else if (dx > pager.width * 0.14 || velocity > 0.35)
                            target = 0

                        dragging = false
                        pager.manual = false

                        if (target !== card.mode)
                            card.mode = target
                        else
                            pager.offset = card.mode * pager.width
                    } else {
                        // A tap pins the day so its details stay visible on
                        // touch screens, where there is no hover.
                        pager.pinnedIndex = pager.hoverIndex
                    }

                    pager.updateHover(mouse.x, mouse.y)
                }

                onCanceled: {
                    dragging = false
                    pager.settle()
                }

                onExited: {
                    if (!pressed)
                        pager.hoverIndex = -1
                }
            }
        }

        // ---- footer: hovered day, otherwise the next holiday ----
        // Gregorian on the left, Jalali on the right. Holiday names sit on
        // the side of the calendar being viewed.
        Rectangle {
            id: footer

            width: body.width
            height: card.footerHeight
            radius: 12
            color: Theme.surface

            Rectangle {
                id: marker
                anchors {
                    left: parent.left
                    leftMargin: 12
                    verticalCenter: parent.verticalCenter
                }
                width: 3
                height: 24
                radius: 1.5
                color: card.footerHighlight ? Theme.holiday : Theme.border

                Behavior on color {
                    ColorAnimation { duration: 120 }
                }
            }

            Column {
                id: footerText

                anchors {
                    left: marker.right
                    leftMargin: 12
                    right: parent.right
                    rightMargin: 14
                    verticalCenter: parent.verticalCenter
                }
                spacing: 2

                Item {
                    width: parent.width
                    height: leftText.implicitHeight

                    Text {
                        id: leftText
                        anchors.left: parent.left
                        width: Math.min(implicitWidth, parent.width - rightText.width - 12)
                        text: card.footerLeft
                        elide: Text.ElideRight
                        horizontalAlignment: Text.AlignLeft
                        color: Theme.text
                        font.family: Theme.font
                        font.pixelSize: 12
                    }

                    Text {
                        id: rightText
                        anchors.right: parent.right
                        width: Math.min(implicitWidth, parent.width - 12 - 80)
                        text: card.footerRight
                        elide: Text.ElideRight
                        horizontalAlignment: Text.AlignRight
                        color: Theme.text
                        font.family: Theme.persianFont
                        font.pixelSize: 12
                    }
                }

                Text {
                    visible: text !== ""
                    width: parent.width
                    text: card.footerDetail
                    elide: Text.ElideRight
                    horizontalAlignment: card.mode === 0 ? Text.AlignLeft : Text.AlignRight
                    color: Theme.holiday
                    font.family: card.mode === 0 ? Theme.font : Theme.persianFont
                    font.pixelSize: 11
                }
            }
        }
    }
}
