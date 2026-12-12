import QtQuick
import "../../common"
import "Flash.js" as Flash

// The home page: today's numbers in a gradient panel, then every deck with
// its new, learning and review counts. Click a deck to study it.
Item {
    id: page

    property color tint2: Theme.accent
    property bool active: false
    // Rows slide in once, the first time the page is seen, never on a refresh.
    property bool introDone: false

    signal deckClicked(double id)

    readonly property bool caughtUp: FlashData.due === 0
    property string activityFocus: ""
    // Heat ramp, quietest to busiest: indigo, blue, sky, mint. Every cell is
    // drawn as a small top-lit gradient of its level's colour.
    readonly property var activityTones: ["#FFFFFF", "#4B54E0", "#3B82F6", "#2FB6F5", "#5CF2D0"]
    readonly property int heatCell: 14
    readonly property int heatGap: 3
    readonly property int heroPad: 16

    readonly property string activityMonthLabel: {
        const fallback = new Date()
        const pieces = (FlashData.activityMonth || (fallback.getFullYear() + "-" + String(fallback.getMonth() + 1).padStart(2, "0"))).split("-")
        const year = Number(pieces[0])
        const month = Number(pieces[1])
        return Qt.locale().monthName(month - 1, Locale.LongFormat) + " " + year
    }

    // Calendar weeks the month needs (4 to 6), Sunday first, so a short month
    // does not leave empty rows under the grid.
    readonly property int calendarWeeks: {
        const fallback = new Date()
        const pieces = (FlashData.activityMonth || (fallback.getFullYear() + "-" + String(fallback.getMonth() + 1).padStart(2, "0"))).split("-")
        const year = Number(pieces[0])
        const month = Number(pieces[1])
        return Math.ceil((new Date(year, month - 1, 1).getDay() + new Date(year, month, 0).getDate()) / 7)
    }

    // One entry per calendar cell. The backend supplies real Anki revlog
    // counts for each date; padding cells stay empty and future days are drawn
    // as a faint outline.
    readonly property var calendarCells: {
        const fallback = new Date()
        const pieces = (FlashData.activityMonth || (fallback.getFullYear() + "-" + String(fallback.getMonth() + 1).padStart(2, "0"))).split("-")
        const year = Number(pieces[0])
        const month = Number(pieces[1])
        const firstWeekday = new Date(year, month - 1, 1).getDay()
        const daysInMonth = new Date(year, month, 0).getDate()
        const counts = Object.create(null)
        for (const entry of FlashData.activity || [])
            counts[entry.date] = Number(entry.count) || 0
        const today = FlashData.activityToday || (year + "-" + String(month).padStart(2, "0") + "-" + String(fallback.getDate()).padStart(2, "0"))
        const cells = []
        for (let i = 0; i < calendarWeeks * 7; i++) {
            const day = i - firstWeekday + 1
            if (day < 1 || day > daysInMonth) {
                cells.push({ inMonth: false, date: "", day: 0, count: 0, today: false, future: true, level: 0 })
                continue
            }
            const date = year + "-" + String(month).padStart(2, "0") + "-" + String(day).padStart(2, "0")
            const count = counts[date] || 0
            const level = count === 0 ? 0 : count <= 2 ? 1 : count <= 5 ? 2 : count <= 10 ? 3 : 4
            cells.push({ inMonth: true, date: date, day: day, count: count,
                today: date === today, future: date > today, level: level })
        }
        return cells
    }

    onActiveChanged: {
        if (active)
            introTimer.restart()
    }

    Timer {
        id: introTimer
        interval: 900
        onTriggered: page.introDone = true
    }

    // ---- the list's rows ---------------------------------------------------
    // Rows are changed in place when only their numbers changed, so a refresh
    // in the background never resets the scroll position.
    ListModel { id: rows }
    property var rowIds: []

    // Role names cannot be `id`, `new` or `parent` in QML.
    function rowOf(d) {
        return { deckId: d.id, deckName: d.name, deckPath: d.path, depth: d.level, cardTotal: d.total,
            nNew: d.new, nLearn: d.learn, nReview: d.review, hasKids: d.parent }
    }

    function sync() {
        const decks = FlashData.decks
        let same = decks.length === rowIds.length
        for (let i = 0; same && i < decks.length; i++)
            same = decks[i].id === rowIds[i]
        if (same) {
            for (let i = 0; i < decks.length; i++)
                rows.set(i, rowOf(decks[i]))
            return
        }
        const keep = list.contentY
        rows.clear()
        for (const deck of decks)
            rows.append(rowOf(deck))
        rowIds = decks.map(d => d.id)
        list.contentY = keep
        list.returnToBounds()
    }

    Connections {
        target: FlashData
        function onDecksChanged() { page.sync() }
    }
    Component.onCompleted: sync()

    // ---- the hero ----------------------------------------------------------
    // One flowing column, so every part sits under the one above it and the
    // panel grows to fit its content:
    //
    //   [ TODAY  number + counts ]            [ streak / done / cards ]
    //   [ ============ new / learning / review mix ============ ]
    //   [ month, reviews, hover readout, legend ]   [ heatmap grid ]
    Rectangle {
        id: hero

        width: parent.width
        height: heroBody.implicitHeight + 2 * page.heroPad
        radius: 20
        antialiasing: true
        border.width: 1
        border.color: "#2EFFFFFF"
        gradient: Gradient {
            orientation: Gradient.Horizontal
            GradientStop { position: 0; color: Qt.darker(Theme.accent, 1.7) }
            GradientStop { position: 0.55; color: Qt.darker(Qt.tint(Theme.accent, Theme.alpha(page.tint2, 0.55)), 2.1) }
            GradientStop { position: 1; color: Qt.darker(page.tint2, 2.5) }
        }

        // Two soft lights give the flat gradient some depth.
        FlashGlow {
            anchors.fill: parent
            cornerRadius: hero.radius
            cx: 56
            cy: 14
            reach: 250
            tone: Qt.lighter(Theme.accent, 1.35)
            strength: 0.5
        }
        FlashGlow {
            anchors.fill: parent
            cornerRadius: hero.radius
            cx: hero.width - 40
            cy: hero.height - 10
            reach: 240
            tone: page.tint2
            strength: 0.38
        }

        // A gentle sheen from the top.
        Rectangle {
            anchors.fill: parent
            radius: hero.radius
            gradient: Gradient {
                GradientStop { position: 0; color: "#1CFFFFFF" }
                GradientStop { position: 0.4; color: "#00FFFFFF" }
                GradientStop { position: 1; color: "#18000000" }
            }
        }

        Column {
            id: heroBody
            anchors { left: parent.left; right: parent.right; top: parent.top; margins: page.heroPad }
            spacing: 12

            // ---- today, and the collection's numbers --------------------------
            Item {
                id: topRow
                width: parent.width
                height: Math.max(todayCol.implicitHeight, statChip.height)

                Column {
                    id: todayCol
                    anchors { left: parent.left; verticalCenter: parent.verticalCenter }
                    spacing: 4

                    Text {
                        text: "TODAY"
                        color: "#B8FFFFFF"
                        font.family: Theme.font
                        font.pixelSize: 10 * Theme.fontScale
                        font.weight: Font.Bold
                        font.letterSpacing: 1.6
                    }

                    Row {
                        spacing: 7

                        CountText {
                            id: bigNumber
                            value: FlashData.due
                            color: "#FFFFFF"
                            font.pixelSize: 44 * Theme.fontScale
                            font.weight: Font.Bold
                            duration: 700
                        }
                        Text {
                            anchors.baseline: bigNumber.baseline
                            text: page.caughtUp ? "all caught up"
                                : FlashData.due === 1 ? "card to study" : "cards to study"
                            color: "#D0FFFFFF"
                            font.family: Theme.font
                            font.pixelSize: 11.5 * Theme.fontScale
                        }
                    }

                    // How the due cards split, in Anki's own colours.
                    Row {
                        spacing: 11

                        component Kind: Row {
                            property string kind: "new"
                            property int count: 0
                            property string label: ""
                            spacing: 4

                            Rectangle {
                                anchors.verticalCenter: parent.verticalCenter
                                width: 7
                                height: 7
                                radius: 3.5
                                color: Flash.KINDS[parent.kind].color
                            }
                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                text: parent.count
                                color: "#FFFFFF"
                                font.family: Theme.font
                                font.pixelSize: 11 * Theme.fontScale
                                font.weight: Font.Bold
                            }
                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                text: parent.label
                                color: "#B3FFFFFF"
                                font.family: Theme.font
                                font.pixelSize: 10 * Theme.fontScale
                            }
                        }

                        Kind { kind: "new"; count: FlashData.newCount; label: "new" }
                        Kind { kind: "learn"; count: FlashData.learnCount; label: "learn" }
                        Kind { kind: "review"; count: FlashData.reviewCount; label: "review" }
                    }
                }

                // Streak, reviewed today and collection size, in a glass chip.
                Rectangle {
                    id: statChip
                    anchors { right: parent.right; verticalCenter: parent.verticalCenter }
                    width: 142
                    height: stats.implicitHeight + 22
                    radius: 14
                    antialiasing: true
                    color: "#1CFFFFFF"
                    border.width: 1
                    border.color: "#24FFFFFF"

                    component StatRow: Item {
                        id: stat
                        property string icon: ""
                        property string label: ""
                        property real value: 0
                        property var format: v => String(Math.round(v))
                        property color tone: "#FFFFFF"

                        width: parent.width
                        height: Math.max(figure.implicitHeight, 16)

                        Icon {
                            id: glyph
                            anchors.verticalCenter: parent.verticalCenter
                            name: stat.icon
                            size: 14
                            strokeWidth: 2
                            color: stat.tone
                        }
                        Text {
                            anchors { left: glyph.right; leftMargin: 7; verticalCenter: parent.verticalCenter }
                            text: stat.label
                            color: "#B3FFFFFF"
                            font.family: Theme.font
                            font.pixelSize: 10.5 * Theme.fontScale
                        }
                        CountText {
                            id: figure
                            anchors { right: parent.right; verticalCenter: parent.verticalCenter }
                            value: stat.value
                            color: "#FFFFFF"
                            font.pixelSize: 12 * Theme.fontScale
                            font.weight: Font.DemiBold
                            format: stat.format
                        }
                    }

                    Column {
                        id: stats
                        anchors { left: parent.left; right: parent.right; verticalCenter: parent.verticalCenter; margins: 12 }
                        spacing: 7

                        StatRow {
                            icon: "flame"
                            label: "Streak"
                            value: FlashData.streak
                            tone: FlashData.streak > 0 ? "#FFB36B" : "#80FFFFFF"
                            format: v => Math.round(v) + (Math.round(v) === 1 ? " day" : " days")
                        }
                        StatRow {
                            icon: "check"
                            label: "Done"
                            value: FlashData.reviewedToday
                            tone: FlashData.reviewedToday > 0 ? "#7CF0B7" : "#80FFFFFF"
                        }
                        StatRow {
                            icon: "cards"
                            label: "Cards"
                            value: FlashData.cards
                            tone: "#D0FFFFFF"
                            format: v => Math.round(v).toLocaleString(Qt.locale(), "f", 0)
                        }
                    }
                }
            }

            // ---- the mix of what is due --------------------------------------
            Rectangle {
                id: mixTrack
                width: parent.width
                height: 6
                radius: 3
                color: "#26FFFFFF"
                clip: true

                readonly property real total: Math.max(1, FlashData.newCount + FlashData.learnCount + FlashData.reviewCount)

                component Seg: Rectangle {
                    property color tone: "#FFFFFF"
                    property int count: 0
                    height: mixTrack.height
                    width: mixTrack.width * count / mixTrack.total
                    gradient: Gradient {
                        orientation: Gradient.Horizontal
                        GradientStop { position: 0; color: Qt.lighter(tone, 1.2) }
                        GradientStop { position: 1; color: tone }
                    }
                    Behavior on width { NumberAnimation { duration: 600; easing.type: Easing.OutCubic } }
                }

                Row {
                    height: parent.height
                    Seg { tone: Flash.KINDS["new"].color; count: FlashData.newCount }
                    Seg { tone: Flash.KINDS["learn"].color; count: FlashData.learnCount }
                    Seg { tone: Flash.KINDS["review"].color; count: FlashData.reviewCount }
                }
            }

            // ---- month activity ----------------------------------------------
            Rectangle {
                id: heatPanel
                width: parent.width
                height: 2 * 13 + Math.max(heatGrid.height, info.implicitHeight + 10 + legend.height)
                radius: 15
                antialiasing: true
                color: "#42060A14"
                border.width: 1
                border.color: "#1CFFFFFF"

                // Left: what the month adds up to, and a legend.
                Column {
                    id: info
                    anchors { left: parent.left; leftMargin: 14; top: parent.top; topMargin: 13 }
                    width: heatGrid.x - 14 - 14
                    spacing: 2

                    Text {
                        text: "MONTH ACTIVITY"
                        color: "#9CB0CE"
                        font.family: Theme.font
                        font.pixelSize: 9 * Theme.fontScale
                        font.weight: Font.Bold
                        font.letterSpacing: 1.3
                    }
                    Text {
                        width: parent.width
                        text: page.activityMonthLabel
                        elide: Text.ElideRight
                        color: "#FFFFFF"
                        font.family: Theme.font
                        font.pixelSize: 15 * Theme.fontScale
                        font.weight: Font.DemiBold
                    }
                    Item { width: 1; height: 6 }
                    Row {
                        spacing: 6
                        CountText {
                            id: monthCount
                            value: FlashData.monthReviews
                            color: "#FFFFFF"
                            font.pixelSize: 30 * Theme.fontScale
                            font.weight: Font.Bold
                            duration: 450
                        }
                        Text {
                            anchors.baseline: monthCount.baseline
                            text: FlashData.monthReviews === 1 ? "review" : "reviews"
                            color: "#C2D0E5"
                            font.family: Theme.font
                            font.pixelSize: 11 * Theme.fontScale
                        }
                    }
                    // The day under the pointer, or the month's active days.
                    Text {
                        width: parent.width
                        text: page.activityFocus !== "" ? page.activityFocus
                            : FlashData.monthActiveDays + (FlashData.monthActiveDays === 1 ? " active day" : " active days")
                        elide: Text.ElideRight
                        color: page.activityFocus !== "" ? "#FFFFFF" : "#9CB0CE"
                        font.family: Theme.font
                        font.pixelSize: 10.5 * Theme.fontScale
                        font.weight: page.activityFocus !== "" ? Font.DemiBold : Font.Normal
                        Behavior on color { ColorAnimation { duration: 120 } }
                    }
                }

                Row {
                    id: legend
                    anchors { left: parent.left; leftMargin: 14; bottom: parent.bottom; bottomMargin: 13 }
                    spacing: 4

                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        text: "Less"
                        color: "#8CA0BF"
                        font.family: Theme.font
                        font.pixelSize: 9 * Theme.fontScale
                    }
                    Repeater {
                        model: page.activityTones.length
                        delegate: Rectangle {
                            required property int index
                            anchors.verticalCenter: parent.verticalCenter
                            width: 11
                            height: 11
                            radius: 3.5
                            gradient: Gradient {
                                GradientStop { position: 0; color: index === 0 ? "#1CFFFFFF" : Qt.lighter(page.activityTones[index], 1.28) }
                                GradientStop { position: 1; color: index === 0 ? "#0EFFFFFF" : page.activityTones[index] }
                            }
                        }
                    }
                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        text: "More"
                        color: "#8CA0BF"
                        font.family: Theme.font
                        font.pixelSize: 9 * Theme.fontScale
                    }
                }

                // Right: weekday initials over the month grid.
                Item {
                    id: heatGrid
                    readonly property real gridWidth: 7 * page.heatCell + 6 * page.heatGap
                    width: gridWidth
                    height: dayHeads.height + 4 + monthGrid.height
                    x: parent.width - width - 14
                    y: 13

                    Row {
                        id: dayHeads
                        spacing: page.heatGap
                        Repeater {
                            model: ["S", "M", "T", "W", "T", "F", "S"]
                            delegate: Text {
                                required property string modelData
                                width: page.heatCell
                                text: modelData
                                horizontalAlignment: Text.AlignHCenter
                                color: "#90A4C4"
                                font.family: Theme.font
                                font.pixelSize: 9 * Theme.fontScale
                                font.weight: Font.Medium
                            }
                        }
                    }

                    Grid {
                        id: monthGrid
                        y: dayHeads.height + 4
                        columns: 7
                        columnSpacing: page.heatGap
                        rowSpacing: page.heatGap

                        Repeater {
                            model: page.calendarCells
                            delegate: Item {
                                id: cell
                                required property var modelData
                                readonly property bool shown: modelData.inMonth && !modelData.future
                                readonly property bool hovered: cellMouse.containsMouse
                                readonly property color tone: page.activityTones[modelData.level]

                                width: page.heatCell
                                height: page.heatCell
                                z: hovered ? 2 : 0

                                // A halo behind today and the busiest days.
                                Rectangle {
                                    anchors.centerIn: parent
                                    width: parent.width + 6
                                    height: parent.height + 6
                                    radius: 7
                                    color: cell.modelData.today ? "#FFFFFF" : cell.tone
                                    opacity: !cell.modelData.inMonth ? 0
                                        : cell.modelData.today ? 0.2
                                        : cell.shown && cell.modelData.level >= 4 ? 0.12 : 0
                                    Behavior on opacity { NumberAnimation { duration: 160 } }
                                }

                                Rectangle {
                                    id: chip
                                    anchors.fill: parent
                                    radius: 4
                                    antialiasing: true
                                    visible: cell.modelData.inMonth
                                    scale: cell.hovered ? 1.22 : 1
                                    Behavior on scale { NumberAnimation { duration: 140; easing.type: Easing.OutBack } }

                                    // Past days fill with their level's gradient; days
                                    // still to come are an empty outline.
                                    gradient: Gradient {
                                        GradientStop {
                                            position: 0
                                            color: !cell.shown ? "transparent"
                                                : cell.modelData.level === 0 ? "#1EFFFFFF"
                                                : Qt.lighter(cell.tone, 1.3)
                                        }
                                        GradientStop {
                                            position: 1
                                            color: !cell.shown ? "transparent"
                                                : cell.modelData.level === 0 ? "#10FFFFFF"
                                                : cell.tone
                                        }
                                    }
                                    border.width: cell.modelData.today ? 1.5 : cell.shown ? 0 : 1
                                    border.color: cell.modelData.today ? "#FFFFFF" : "#1EFFFFFF"
                                }

                                MouseArea {
                                    id: cellMouse
                                    anchors.fill: parent
                                    enabled: cell.shown
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onEntered: {
                                        const bits = cell.modelData.date.split("-").map(Number)
                                        const loc = Qt.locale()
                                        const weekday = new Date(bits[0], bits[1] - 1, bits[2]).getDay()
                                        const label = loc.dayName(weekday, Locale.ShortFormat) + ", "
                                            + loc.monthName(bits[1] - 1, Locale.ShortFormat) + " " + bits[2]
                                        page.activityFocus = label + "  \u00B7  " + cell.modelData.count + (cell.modelData.count === 1 ? " review" : " reviews")
                                    }
                                    onExited: page.activityFocus = ""
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    // ---- the decks -----------------------------------------------------------
    Item {
        id: head
        y: hero.height + 14
        width: parent.width
        height: 14

        Text {
            text: "DECKS"
            color: Theme.textMuted
            font.family: Theme.font
            font.pixelSize: 10 * Theme.fontScale
            font.weight: Font.Bold
            font.letterSpacing: 1.2
            opacity: 0.8
        }
        Text {
            anchors.right: parent.right
            text: Flash.plural(FlashData.decks.length, "deck", "decks")
            color: Theme.textMuted
            font.family: Theme.font
            font.pixelSize: 10 * Theme.fontScale
            opacity: 0.8
        }
    }

    ListView {
        id: list

        y: head.y + head.height + 8
        width: parent.width
        height: parent.height - y
        clip: true
        spacing: 6
        model: rows
        boundsBehavior: Flickable.StopAtBounds
        interactive: contentHeight > height
        opacity: FlashData.decks.length > 0 ? 1 : 0
        Behavior on opacity { NumberAnimation { duration: 240 } }

        delegate: Item {
            id: row

            required property int index
            required property double deckId
            required property string deckName
            required property string deckPath
            required property int depth
            required property int cardTotal
            required property int nNew
            required property int nLearn
            required property int nReview
            required property bool hasKids

            readonly property real h: Flash.hue(deckPath.split("::")[0])
            readonly property bool done: nNew + nLearn + nReview === 0
            readonly property bool hovered: mouse.containsMouse
            readonly property bool last: FlashData.settings.lastDeck === deckId
            property real arrive: page.introDone ? 1 : 0

            width: list.width
            height: 56
            opacity: arrive
            transform: Translate { y: (1 - row.arrive) * 14 }

            SequentialAnimation on arrive {
                running: !page.introDone && page.active
                PauseAnimation { duration: Math.max(0, Math.min(row.index, 9)) * 36 }
                NumberAnimation { to: 1; duration: 380; easing.type: Easing.OutCubic }
            }

            Rectangle {
                id: plate
                anchors { fill: parent; leftMargin: Math.min(row.depth, 3) * 12 }
                radius: 14
                antialiasing: true
                color: row.hovered ? Theme.surfaceHover : Theme.surface
                border.width: 1
                border.color: row.hovered ? Theme.alpha(Qt.hsla(row.h, 0.7, 0.6, 1), 0.5) : "transparent"
                scale: mouse.pressed ? 0.985 : 1

                Behavior on color { ColorAnimation { duration: 130 } }
                Behavior on border.color { ColorAnimation { duration: 160 } }
                Behavior on scale { NumberAnimation { duration: 100 } }

                Rectangle {
                    id: tile
                    x: 10
                    anchors.verticalCenter: parent.verticalCenter
                    width: 36
                    height: 36
                    radius: 11
                    antialiasing: true
                    gradient: Gradient {
                        GradientStop { position: 0; color: Qt.hsla(row.h, 0.66, 0.58, 1) }
                        GradientStop { position: 1; color: Qt.hsla((row.h + 0.09) % 1, 0.72, 0.38, 1) }
                    }
                    scale: row.hovered ? 1.06 : 1
                    Behavior on scale { NumberAnimation { duration: 200; easing.type: Easing.OutBack } }

                    Rectangle {
                        x: 2; y: 2
                        width: parent.width - 4
                        height: parent.height * 0.46
                        radius: 9
                        gradient: Gradient {
                            GradientStop { position: 0; color: "#40FFFFFF" }
                            GradientStop { position: 1; color: "#00FFFFFF" }
                        }
                    }
                    Text {
                        anchors.centerIn: parent
                        text: Flash.initial(row.deckName)
                        color: "#FFFFFF"
                        font.family: Flash.needsPersianFont(row.deckName) ? Theme.persianFont : Theme.font
                        font.pixelSize: 15 * Theme.fontScale
                        font.weight: Font.Bold
                    }
                }

                Column {
                    anchors {
                        left: tile.right; leftMargin: 11
                        right: pills.left; rightMargin: 8
                        verticalCenter: parent.verticalCenter
                    }
                    spacing: 2

                    Text {
                        width: parent.width
                        text: row.deckName
                        elide: Text.ElideRight
                        color: Theme.text
                        font.family: Flash.needsPersianFont(row.deckName) ? Theme.persianFont : Theme.font
                        font.pixelSize: 13 * Theme.fontScale
                        font.weight: Font.DemiBold
                    }
                    Text {
                        width: parent.width
                        text: Flash.plural(row.cardTotal, "card", "cards") + (row.last ? "  \u00B7  last studied" : "")
                        elide: Text.ElideRight
                        color: Theme.textMuted
                        font.family: Theme.font
                        font.pixelSize: 10 * Theme.fontScale
                    }
                }

                Row {
                    id: pills
                    anchors { right: parent.right; rightMargin: 12; verticalCenter: parent.verticalCenter }
                    spacing: 5
                    layoutDirection: Qt.RightToLeft

                    // The chevron slides in on hover.
                    Item {
                        width: row.hovered ? 14 : 0
                        height: 14
                        anchors.verticalCenter: parent.verticalCenter
                        clip: true
                        Behavior on width { NumberAnimation { duration: 200; easing.type: Easing.OutCubic } }
                        Icon {
                            x: row.hovered ? 0 : -14
                            anchors.verticalCenter: parent.verticalCenter
                            name: "chevronright"
                            size: 14
                            strokeWidth: 2.4
                            color: Theme.textMuted
                            Behavior on x { NumberAnimation { duration: 220; easing.type: Easing.OutCubic } }
                        }
                    }

                    component Pill: Rectangle {
                        property int count: 0
                        property color tone: "#FFFFFF"
                        width: Math.max(26, label.implicitWidth + 14)
                        height: 22
                        radius: 11
                        color: Theme.alpha(tone, count > 0 ? 0.16 : 0.06)
                        Behavior on color { ColorAnimation { duration: 200 } }
                        Text {
                            id: label
                            anchors.centerIn: parent
                            text: parent.count > 999 ? "999+" : parent.count
                            color: parent.count > 0 ? parent.tone : Theme.alpha(Theme.textMuted, 0.6)
                            font.family: Theme.font
                            font.pixelSize: 10 * Theme.fontScale
                            font.weight: Font.Bold
                        }
                    }

                    Pill { visible: !row.done; count: row.nReview; tone: Flash.KINDS["review"].color }
                    Pill { visible: !row.done; count: row.nLearn; tone: Flash.KINDS["learn"].color }
                    Pill { visible: !row.done; count: row.nNew; tone: Flash.KINDS["new"].color }

                    Row {
                        visible: row.done
                        spacing: 5
                        anchors.verticalCenter: parent.verticalCenter
                        Icon {
                            anchors.verticalCenter: parent.verticalCenter
                            name: "check"
                            size: 13
                            strokeWidth: 2.4
                            color: Flash.KINDS["review"].color
                        }
                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            text: "Done"
                            color: Flash.KINDS["review"].color
                            font.family: Theme.font
                            font.pixelSize: 10 * Theme.fontScale
                            font.weight: Font.DemiBold
                        }
                    }
                }
            }

            MouseArea {
                id: mouse
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: page.deckClicked(row.deckId)
            }
        }
    }

    // A fade at the foot of the list while more rows wait below.
    Rectangle {
        anchors { left: parent.left; right: parent.right; bottom: parent.bottom }
        height: 30
        opacity: list.contentHeight - list.height - list.contentY > 4 ? 1 : 0
        visible: opacity > 0.01
        Behavior on opacity { NumberAnimation { duration: 180 } }
        gradient: Gradient {
            GradientStop { position: 0; color: Theme.alpha(Theme.bg, 0) }
            GradientStop { position: 1; color: Theme.bg }
        }
    }

    // ---- nothing to show yet ------------------------------------------------
    Column {
        anchors { horizontalCenter: parent.horizontalCenter; verticalCenter: parent.verticalCenter; verticalCenterOffset: 54 }
        spacing: 8
        width: parent.width - 40
        opacity: FlashData.decks.length === 0 ? 1 : 0
        visible: opacity > 0.01
        Behavior on opacity { NumberAnimation { duration: 260 } }

        Icon {
            anchors.horizontalCenter: parent.horizontalCenter
            name: FlashData.syncing ? "cloud" : "sparkle"
            size: 30
            strokeWidth: 1.6
            color: Theme.textMuted
        }
        Text {
            width: parent.width
            horizontalAlignment: Text.AlignHCenter
            text: FlashData.syncing ? "Fetching your decks\u2026" : "No decks yet"
            color: Theme.text
            font.family: Theme.font
            font.pixelSize: 13 * Theme.fontScale
            font.weight: Font.DemiBold
        }
        Text {
            width: parent.width
            horizontalAlignment: Text.AlignHCenter
            wrapMode: Text.WordWrap
            text: FlashData.syncing ? "The first sync can take a little while."
                : "Add cards in Anki, then sync. They will show up here."
            color: Theme.textMuted
            font.family: Theme.font
            font.pixelSize: 11 * Theme.fontScale
        }
    }
}
