import QtQuick
import Quickshell.Io
import "../../common/Cities.js" as Cities
import "Sun.js" as Sun
import "../../common"

// World clock card shown inside the shared popup (PopupHost.qml) while the
// time in the bar is hovered.
//
// The first row is the user's home timezone. It is initialized from the
// operating-system timezone on first run and can be changed by clicking it.
// Below it are up to five more cities (six rows in all): click one to swap it,
// press its x to remove it, and use the + button in the header to add another.
// Each row has
// a day line: the daylight hours of that city, with a handle
// at its current time, so the difference between the time zones can be seen
// at a glance. Metrics, colors and type scale match CalendarCard and
// WeatherCard.
Rectangle {
    id: card

    // Current time, updated every minute by the host.
    required property var today

    // True while the popup is showing this card.
    property bool active: false

    // ---- layout ----
    readonly property int padding: 18
    readonly property int sectionGap: 14
    readonly property int headerHeight: 60
    readonly property int rowHeight: 80
    readonly property int rowGap: 8
    // Rows shown: the home timezone plus the saved cities (at most
    // CityStore.maxCities). The rows themselves are a fixed set of six
    // instances, of which the first `rowCount` are visible, instead of a
    // Repeater.
    readonly property int rowCount: 1 + card.zones.length
    readonly property bool canAdd: card.zones.length < CityStore.maxZones
    readonly property int rowsHeight: rowCount * rowHeight + (rowCount - 1) * rowGap
    readonly property int listHeight: headerHeight + sectionGap + rowsHeight
    // The picker needs room for its search box and a scrolling list, so it is
    // never shorter than a five-row list.
    readonly property int pickerHeight: headerHeight + sectionGap + 5 * rowHeight + 4 * rowGap
    readonly property int viewHeight: card.editing >= 0
        ? Math.max(card.listHeight, card.pickerHeight) : card.listHeight

    implicitWidth: 448
    implicitHeight: viewHeight + 2 * padding
    radius: 18
    color: Theme.bg
    border.width: 1
    border.color: Theme.border

    // ---- state ----
    // What the picker is for: the saved city being replaced (0 and up), the
    // home timezone (homeSlot), a new city (addSlot), or -1 while showing the
    // list.
    readonly property int homeSlot: 1000
    readonly property int addSlot: 1001
    property int editing: -1

    // A temporary time preview driven by the home-row day-line handle. This
    // is never persisted and is cleared whenever the popup closes/reopens.
    property double previewTimestamp: 0
    property real wheelRemainder: 0
    readonly property bool previewActive: card.previewTimestamp > 0
    readonly property var displayDate: new Date(
        card.previewActive ? card.previewTimestamp : card.today.getTime())

    // Zone id -> { offset: minutes from UTC, abbr: "CET" }. The first
    // entry is the editable home timezone; the rest are the saved cities.
    property var offsets: ({})
    property bool refreshPending: false

    // Saved choices, "zone|City"; Cities.zoneOf() gives the zone id.
    readonly property var zones: CityStore.zones
    readonly property string homeCitySpec: CityStore.homeCity
    readonly property string homeZoneId: homeCitySpec !== ""
        ? Cities.zoneOf(homeCitySpec) : ""
    readonly property var homeCity: homeCitySpec !== ""
        ? Cities.find(homeCitySpec)
        : ({ tz: "", name: "Detecting timezone", country: "", lat: null, lon: null })

    readonly property int localOffset: offsets[homeZoneId]
        ? offsets[homeZoneId].offset : -card.today.getTimezoneOffset()
    readonly property string localAbbr: offsets[homeZoneId]
        ? offsets[homeZoneId].abbr : Qt.formatDateTime(card.today, "t")
    // Letters abbreviation if the zone has one, otherwise "UTC+3:30".
    readonly property string localZone: card.zoneLabel(card.localAbbr, card.localOffset)

    function buildRows() {
        const list = [card.describe(card.homeCity, card.localOffset, card.localZone, true)]

        card.zones.forEach(spec => {
            const city = Cities.find(spec)
            const info = card.offsets[city.tz]
            list.push(info
                ? card.describe(city, info.offset, card.zoneLabel(info.abbr, info.offset), false)
                : card.placeholder(city))
        })

        return list
    }

    // Built only while the card is on screen. A hidden world clock used to
    // recalculate five cities and their sun times on every minute tick.
    readonly property var rows: card.active ? card.buildRows() : []

    // CityRow and DayLine require a complete info object. The list is normally
    // populated before the popup is shown, but keep a harmless fallback for
    // the inactive/initialization transition so their bindings are never
    // evaluated with undefined data.
    readonly property var emptyRowInfo: ({
        name: "",
        sub: "",
        zoneText: "",
        time: "--:--",
        frac: 0,
        rise: 0,
        set: 0,
        hasSun: false,
        isDay: true,
        isLocal: false
    })

    function rowInfo(index) {
        const currentRows = card.rows
        return currentRows && index >= 0 && index < currentRows.length
            && currentRows[index] ? currentRows[index] : card.emptyRowInfo
    }

    function reset() {
        card.editing = -1
        card.previewTimestamp = 0
        card.wheelRemainder = 0
    }

    // Move the home-time marker to a requested point in the current local day.
    // Store an absolute preview instant so it does not drift as the live clock
    // ticks, and use that same instant for every timezone row.
    function setHomeTimeFraction(fraction) {
        if (!Number.isFinite(fraction))
            return
        const local = new Date(card.today.getTime() + card.localOffset * 60000)
        const targetMinute = Math.max(0, Math.min(1439,
            Math.round(Math.max(0, Math.min(1, fraction)) * 1439)))
        const localDayStart = Date.UTC(
            local.getUTCFullYear(), local.getUTCMonth(), local.getUTCDate())
            - card.localOffset * 60000
        card.previewTimestamp = localDayStart + targetMinute * 60000
    }

    // Scroll anywhere in the World Clock list to move the shared preview.
    // A standard wheel notch changes the preview by five minutes.
    function stepHomeTimeMinutes(deltaMinutes) {
        if (!Number.isFinite(deltaMinutes) || deltaMinutes === 0)
            return
        const base = card.previewActive ? card.previewTimestamp : card.today.getTime()
        card.previewTimestamp = base + deltaMinutes * 60000
    }

    function handleWheel(wheel) {
        if (!card.active || card.editing >= 0) {
            wheel.accepted = false
            return
        }

        const angle = wheel.angleDelta ? wheel.angleDelta.y : 0
        const pixels = wheel.pixelDelta ? wheel.pixelDelta.y : 0
        const rawDelta = angle !== 0 ? angle : pixels * 8
        if (rawDelta === 0) {
            wheel.accepted = false
            return
        }

        card.wheelRemainder += rawDelta
        const steps = Math.trunc(card.wheelRemainder / 120)
        if (steps !== 0) {
            card.wheelRemainder -= steps * 120
            // Wheel-down advances every timezone row by five minutes.
            card.stepHomeTimeMinutes(-steps * 5)
        }
        wheel.accepted = true
    }

    function choose(city) {
        if (card.editing === card.homeSlot)
            CityStore.setHomeCity(Cities.specOf(city))
        else if (card.editing === card.addSlot)
            CityStore.addZone(Cities.specOf(city))
        else if (card.editing >= 0)
            CityStore.setZone(card.editing, Cities.specOf(city))

        card.reset()
    }

    // ---- time zone data ----
    // Qt's JavaScript has no IANA timezone database. Ask the system date
    // command for the current UTC offset and abbreviation of the selected
    // home timezone and each world city. The selected home timezone comes
    // from CityStore, whose first-run value is detected from the OS settings.
    function refresh() {
        if (card.homeZoneId === "")
            return
        if (offsetProcess.running) {
            card.refreshPending = true
            return
        }

        const specs = [card.homeCitySpec].concat(card.zones)
        offsetProcess.command = [
            "sh", "-c",
            "for z in \"$@\"; do TZ=\"$z\" date +\"%z|%Z\"; done",
            "worldclock"
        ].concat(specs.map(spec => Cities.zoneOf(spec)))
        offsetProcess.running = true
    }

    function parseOffsets(text) {
        const lines = text.trim().split("\n")
        const next = {}
        const specs = [card.homeCitySpec].concat(card.zones)

        specs.forEach((spec, i) => {
            const parts = (lines[i] || "").split("|")
            const z = parts[0]

            if (parts.length < 2 || !/^[+-]\d{4}$/.test(z))
                return

            const sign = z[0] === "-" ? -1 : 1
            next[Cities.zoneOf(spec)] = {
                offset: sign * (parseInt(z.substr(1, 2)) * 60 + parseInt(z.substr(3, 2))),
                abbr: parts[1]
            }
        })

        card.offsets = next
    }

    function resetPreview() {
        card.previewTimestamp = 0
    }

    onActiveChanged: {
        // `active` remains true throughout the popup's fade-out. Reset only
        // when the clock card has actually left the popup, not as soon as the
        // pointer leaves the card or the hide timer starts.
        card.reset()
        if (active)
            refresh()
    }

    onZonesChanged: if (card.active) refresh()
    onHomeCitySpecChanged: if (card.active) refresh()

    Process {
        id: offsetProcess

        stdout: StdioCollector {
            onStreamFinished: {
                card.parseOffsets(text)
                if (card.refreshPending) {
                    card.refreshPending = false
                    card.refresh()
                }
            }
        }
    }

    // ---- formatting ----
    readonly property var dayNames: ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"]
    readonly property var monthNames: ["Jan", "Feb", "Mar", "Apr", "May", "Jun",
                                       "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]

    function pad(n) {
        return n < 10 ? "0" + n : "" + n
    }

    function utcLabel(minutes) {
        const abs = Math.abs(minutes)
        const mm = abs % 60
        return "UTC" + (minutes < 0 ? "-" : "+") + Math.floor(abs / 60)
            + (mm ? ":" + card.pad(mm) : "")
    }

    // "JST" and "+04" are shown as they are; "+0330" becomes "UTC+3:30".
    function zoneLabel(abbr, minutes) {
        return /^([A-Za-z]{2,5}|[+-]\d{2})$/.test(abbr) ? abbr : card.utcLabel(minutes)
    }

    // Difference to the selected home timezone, e.g. "+9h" or "−3:30h".
    function diffLabel(minutes) {
        const abs = Math.abs(minutes)
        const mm = abs % 60
        return (minutes < 0 ? "−" : "+") + Math.floor(abs / 60)
            + (mm ? ":" + card.pad(mm) : "") + "h"
    }

    function placeholder(city) {
        return { name: city.name, sub: city.country, zoneText: "", time: "--:--",
                 frac: 0, rise: 0, set: 0, hasSun: false, isDay: true, isLocal: false }
    }

    function describe(city, offset, zoneName, isLocal) {
        const nowMs = card.displayDate.getTime()
        const cityMs = nowMs + offset * 60000
        const localMs = nowMs + card.localOffset * 60000
        const dayShift = Math.floor(cityMs / 86400000) - Math.floor(localMs / 86400000)

        // UTC getters read the city's wall clock, because cityMs is shifted.
        const date = new Date(cityMs)
        const hour = date.getUTCHours()
        const frac = (hour * 60 + date.getUTCMinutes()) / 1440

        const hasSun = city.lat !== null && city.lat !== undefined
        const sun = hasSun ? Sun.daylight(city.lat, city.lon, cityMs, offset) : null
        const isDay = sun
            ? (sun.rise <= sun.set ? frac >= sun.rise && frac <= sun.set
                                   : frac >= sun.rise || frac <= sun.set)
            : hour >= 6 && hour < 19

        let sub = card.dayNames[date.getUTCDay()] + " " + card.monthNames[date.getUTCMonth()]
            + " " + date.getUTCDate()
        if (dayShift !== 0)
            sub += " · " + (dayShift > 0 ? "Tomorrow" : "Yesterday")

        const diff = offset - card.localOffset
        const zoneText = isLocal ? zoneName
            : zoneName + " " + (diff === 0 ? "same time" : card.diffLabel(diff))

        return {
            name: city.name,
            sub: sub,
            zoneText: zoneText,
            time: card.pad(hour) + ":" + card.pad(date.getUTCMinutes()),
            frac: frac,
            rise: sun ? sun.rise : 0,
            set: sun ? sun.set : 0,
            hasSun: hasSun,
            isDay: isDay,
            isLocal: isLocal
        }
    }

    // ---- day line: daylight hours of a city with a handle at its time ----
    component DayLine: Item {
        id: line

        required property var info

        readonly property real handleSize: 14
        readonly property color trackColor: "#343B43"
        readonly property color daylightColor: "#75C4CC"
        signal timeRequested(real fraction)

        height: handleSize

        // whole day
        Rectangle {
            anchors.verticalCenter: parent.verticalCenter
            width: parent.width
            height: 4
            radius: 2
            color: line.trackColor
        }

        // daylight, as one or two stretches when it wraps past midnight
        Repeater {
            model: {
                const i = line.info
                if (!i.hasSun || (i.rise === 0 && i.set === 0))
                    return []
                return i.rise <= i.set ? [[i.rise, i.set]] : [[i.rise, 1], [0, i.set]]
            }

            delegate: Rectangle {
                required property var modelData

                x: modelData[0] * line.width
                width: (modelData[1] - modelData[0]) * line.width
                anchors.verticalCenter: parent.verticalCenter
                height: 4
                radius: 2
                color: line.daylightColor
            }
        }

        // sunrise and sunset marks, on the home-timezone row only
        Text {
            visible: line.info.isLocal && line.info.hasSun
            x: line.info.rise * line.width - width - 4
            y: line.height / 2 - height + 1
            text: "↑"
            color: Theme.textMuted
            font.family: Theme.font
            font.pixelSize: 10 * Theme.fontScale
        }

        Text {
            visible: line.info.isLocal && line.info.hasSun
            x: line.info.set * line.width + 4
            y: line.height / 2 - 1
            text: "↓"
            color: Theme.textMuted
            font.family: Theme.font
            font.pixelSize: 10 * Theme.fontScale
        }

        // the time now: yellow in daylight, pale at night
        Rectangle {
            x: Math.max(0, Math.min(line.width - width, line.info.frac * line.width - width / 2))
            width: line.handleSize
            height: line.handleSize
            radius: width / 2
            color: line.info.isDay ? "#F2D12E" : "#AEB5CC"
            border.width: line.info.isLocal ? 2 : 0
            border.color: line.info.isLocal ? Qt.alpha(Theme.bg, 0.9) : "transparent"

            // Follow pointer input directly. Animating this coordinate made
            // the indicator trail behind the pointer during a drag.
        }

        // Only the home row is draggable. Dragging its circle changes the
        // reference instant; all other city markers and clocks follow it.
        MouseArea {
            anchors.fill: parent
            enabled: line.info.isLocal
            hoverEnabled: true
            cursorShape: enabled ? Qt.SizeHorCursor : Qt.ArrowCursor
            preventStealing: true

            function seek(mouseX) {
                if (line.width <= 0)
                    return
                line.timeRequested(Math.max(0, Math.min(1, mouseX / line.width)))
            }

            acceptedButtons: Qt.LeftButton
            onPressed: mouse => seek(mouse.x)
            onPositionChanged: mouse => {
                if (pressed)
                    seek(mouse.x)
            }
            onReleased: mouse => seek(mouse.x)
        }
    }

    // ---- one city ----
    component CityRow: Rectangle {
        id: row

        // Explicitly supplied by the Repeater. A required `index` property
        // on this custom component is not injected reliably by Qt 6.12.
        property int rowIndex: 0
        required property var info

        width: parent.width
        height: card.rowHeight
        radius: 12
        color: rowArea.pressed ? Theme.border
            : rowArea.containsMouse ? Theme.surfaceHover : Theme.surface

        Behavior on color {
            ColorAnimation { duration: 100 }
        }

        // A row that appears (a city was added) fades in.
        onVisibleChanged: if (visible) appear.restart()

        NumberAnimation {
            id: appear

            target: row
            property: "opacity"
            from: 0
            to: 1
            duration: 320
            easing.type: Easing.OutCubic
        }

        Column {
            anchors {
                left: parent.left
                leftMargin: 16
                right: timeColumn.left
                rightMargin: 12
                top: parent.top
                topMargin: 12
            }
            spacing: 3

            Row {
                width: parent.width
                spacing: 6

                Text {
                    width: 16
                    text: String.fromCodePoint(row.info.isDay ? 0xF0599 : 0xF0594)
                    horizontalAlignment: Text.AlignHCenter
                    color: row.info.isDay ? "#F2D12E" : "#AEB5CC"
                    font.family: Theme.font
                    font.pixelSize: 14 * Theme.fontScale
                }

                Text {
                    width: parent.width - 22
                    text: row.info.name
                    elide: Text.ElideRight
                    color: Theme.text
                    font.family: Theme.font
                    font.pixelSize: 14 * Theme.fontScale
                    font.weight: Font.Medium
                }
            }

            Text {
                width: parent.width
                text: row.info.sub
                elide: Text.ElideRight
                color: Theme.textMuted
                font.family: Theme.font
                font.pixelSize: 11 * Theme.fontScale
            }
        }

        Column {
            id: timeColumn

            // The right edge keeps a column free for the remove button (or the
            // home mark), so the times line up on every row.
            anchors {
                right: parent.right
                rightMargin: 16 + 30
                top: parent.top
                topMargin: 9
            }
            spacing: 2

            Text {
                anchors.right: parent.right
                text: row.info.time
                color: Theme.text
                font.family: Theme.font
                font.pixelSize: 22 * Theme.fontScale
                font.weight: Font.Medium
            }

            Text {
                anchors.right: parent.right
                text: row.info.zoneText
                color: Theme.textMuted
                font.family: Theme.font
                font.pixelSize: 11 * Theme.fontScale
            }
        }

        DayLine {
            x: 16
            y: 58
            width: parent.width - 32
            z: 2
            info: row.info
            onTimeRequested: fraction => card.setHomeTimeFraction(fraction)
        }

        // Every row is clickable: the first edits the home timezone, the
        // others swap their city.
        MouseArea {
            id: rowArea

            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: card.editing = row.info.isLocal ? card.homeSlot : row.rowIndex - 1
        }

        // Home mark: the first row is always there and cannot be removed.
        Icon {
            visible: row.info.isLocal
            anchors { right: parent.right; rightMargin: 19; top: parent.top; topMargin: 18 }
            name: "pin"
            size: 14
            strokeWidth: 2
            color: Theme.textMuted
            opacity: 0.55
        }

        // Remove this city. Quiet until the row is hovered.
        Rectangle {
            id: removeButton

            visible: !row.info.isLocal
            z: 3
            anchors { right: parent.right; rightMargin: 12; top: parent.top; topMargin: 12 }
            width: 26
            height: 26
            radius: 13
            color: removeArea.pressed ? Qt.rgba(1, 0.27, 0.23, 0.3)
                : removeArea.containsMouse ? Qt.rgba(1, 0.27, 0.23, 0.18) : "transparent"
            opacity: (rowArea.containsMouse || removeArea.containsMouse) ? 1 : 0.4

            Behavior on color { ColorAnimation { duration: 140 } }
            Behavior on opacity { NumberAnimation { duration: 200; easing.type: Easing.OutCubic } }

            Icon {
                anchors.centerIn: parent
                name: "close"
                size: 12
                strokeWidth: 2.2
                color: removeArea.containsMouse ? Theme.critical : Theme.textMuted

                Behavior on color { ColorAnimation { duration: 140 } }
            }

            MouseArea {
                id: removeArea

                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: CityStore.removeZone(row.rowIndex - 1)
            }
        }
    }

    Column {
        id: body

        x: card.padding
        y: card.padding
        width: card.width - 2 * card.padding

        // ---- list ----
        Column {
            width: body.width
            spacing: card.sectionGap
            visible: card.editing < 0

            Item {
                width: parent.width
                height: card.headerHeight

                // Add a city: a small round button. Dimmed while all six
                // time zones are in use.
                Rectangle {
                    id: addButton

                    anchors { right: parent.right; top: parent.top; topMargin: 2 }
                    width: 32
                    height: 32
                    radius: 16
                    opacity: card.canAdd ? 1 : 0.35
                    color: !card.canAdd ? Theme.surface
                        : addArea.pressed ? Qt.rgba(0.04, 0.52, 1, 0.34)
                        : addArea.containsMouse ? Qt.rgba(0.04, 0.52, 1, 0.24)
                        : Theme.surface

                    Behavior on color { ColorAnimation { duration: 160 } }
                    Behavior on opacity { NumberAnimation { duration: 200 } }

                    Icon {
                        anchors.centerIn: parent
                        name: "plus"
                        size: 16
                        strokeWidth: 2.2
                        color: card.canAdd && addArea.containsMouse ? Theme.accent : Theme.text
                        rotation: card.canAdd && addArea.containsMouse ? 90 : 0

                        Behavior on color { ColorAnimation { duration: 160 } }
                        Behavior on rotation { NumberAnimation { duration: 280; easing.type: Easing.OutCubic } }
                    }

                    MouseArea {
                        id: addArea

                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: card.canAdd ? Qt.PointingHandCursor : Qt.ForbiddenCursor
                        onClicked: if (card.canAdd) card.editing = card.addSlot
                    }
                }

                Column {
                    anchors {
                        left: parent.left
                        right: addButton.left
                        rightMargin: 12
                        verticalCenter: parent.verticalCenter
                    }
                    spacing: 4

                    Text {
                        width: parent.width
                        text: "World clock"
                        elide: Text.ElideRight
                        color: Theme.text
                        font.family: Theme.font
                        font.pixelSize: 20 * Theme.fontScale
                        font.weight: Font.Medium
                    }

                    Text {
                        width: parent.width
                        text: card.rows.length > 0
                            ? "It's " + card.rowInfo(0).time + " here in " + card.rowInfo(0).name
                            : "World clock"
                        elide: Text.ElideRight
                        color: Theme.textMuted
                        font.family: Theme.font
                        font.pixelSize: 12 * Theme.fontScale
                    }

                    Text {
                        width: parent.width
                        text: !card.previewActive
                            ? "Bright = daylight · Drag the home-time marker to preview"
                            : "Preview time · Drag the home-time marker · Leave popup to reset"
                        elide: Text.ElideRight
                        color: Theme.textMuted
                        font.family: Theme.font
                        font.pixelSize: 10 * Theme.fontScale
                    }
                }
            }

            Column {
                width: parent.width
                spacing: card.rowGap

                // A fixed set of six rows; only the first `rowCount` show.
                // They are instantiated directly so there is no Repeater
                // model-role/context-property handoff between the clock data
                // and the inline CityRow component.
                CityRow {
                    rowIndex: 0
                    info: card.rowInfo(0)
                }
                CityRow {
                    rowIndex: 1
                    visible: card.rowCount > 1
                    info: card.rowInfo(1)
                }
                CityRow {
                    rowIndex: 2
                    visible: card.rowCount > 2
                    info: card.rowInfo(2)
                }
                CityRow {
                    rowIndex: 3
                    visible: card.rowCount > 3
                    info: card.rowInfo(3)
                }
                CityRow {
                    rowIndex: 4
                    visible: card.rowCount > 4
                    info: card.rowInfo(4)
                }
                CityRow {
                    rowIndex: 5
                    visible: card.rowCount > 5
                    info: card.rowInfo(5)
                }
            }
        }

        // ---- picker: replace a city, change home, or add a city ----
        CityPicker {
            width: body.width
            height: card.viewHeight
            visible: card.editing >= 0

            title: card.editing === card.homeSlot ? "Home time zone"
                : card.editing === card.addSlot ? "Add a city" : "Choose a city"
            subtitle: card.editing === card.homeSlot
                ? "Currently " + card.rowInfo(0).name
                : card.editing === card.addSlot
                ? card.rowCount + " of " + CityStore.maxCities + " time zones in use"
                : card.editing >= 0 ? "Replacing " + card.rowInfo(card.editing + 1).name : ""
            currentSpec: card.editing === card.homeSlot ? card.homeCitySpec
                : card.editing === card.addSlot ? ""
                : card.editing >= 0 ? card.zones[card.editing] : ""
            takenSpecs: card.zones.map(z => Cities.specOf(Cities.find(z)))
                .concat([Cities.specOf(Cities.find(card.homeCitySpec))])

            onChosen: city => card.choose(city)
            onCancelled: card.reset()
        }
    }

    // A wheel-only input layer spans the whole visible card. It accepts no
    // mouse buttons, so city-row clicks and the draggable home-time marker
    // continue to receive normal press/move/release events underneath.
    MouseArea {
        anchors.fill: parent
        z: 100
        enabled: card.active && card.editing < 0
        acceptedButtons: Qt.NoButton
        hoverEnabled: false
        scrollGestureEnabled: true
        onWheel: wheel => card.handleWheel(wheel)
    }

}
