import QtQuick
import Quickshell.Io
import ".."
import "Cities.js" as Cities
import "Sun.js" as Sun

// World clock card shown inside the shared popup (PopupHost.qml) while the
// time in the bar is hovered.
//
// The first row is the user's home timezone. It is initialized from the
// operating-system timezone on first run and can be changed by clicking it.
// Below it are four cities the user can swap by clicking them. Each row has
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
    readonly property int rowCount: 5          // home timezone + four cities
    readonly property int rowsHeight: rowCount * rowHeight + (rowCount - 1) * rowGap
    // List and picker fill the same space, so the popup keeps one height
    // while switching between them.
    readonly property int viewHeight: headerHeight + sectionGap + rowsHeight

    implicitWidth: 448
    implicitHeight: viewHeight + 2 * padding
    radius: 18
    color: Theme.bg
    border.width: 1
    border.color: Theme.border

    // ---- state ----
    // Slot being replaced (0-3), or -1 while showing the list.
    property int editing: -1

    // Zone id -> { offset: minutes from UTC, abbr: "CET" }. The first
    // entry is the editable home timezone; the rest are the four world cities.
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

    function reset() {
        card.editing = -1
    }

    function choose(city) {
        if (card.editing === 4)
            CityStore.setHomeCity(Cities.specOf(city))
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

    onActiveChanged: {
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
        const nowMs = card.today.getTime()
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
            font.pixelSize: 10
        }

        Text {
            visible: line.info.isLocal && line.info.hasSun
            x: line.info.set * line.width + 4
            y: line.height / 2 - 1
            text: "↓"
            color: Theme.textMuted
            font.family: Theme.font
            font.pixelSize: 10
        }

        // the time now: yellow in daylight, pale at night
        Rectangle {
            x: Math.max(0, Math.min(line.width - width, line.info.frac * line.width - width / 2))
            width: line.handleSize
            height: line.handleSize
            radius: width / 2
            color: line.info.isDay ? "#F2D12E" : "#AEB5CC"

            Behavior on x {
                NumberAnimation { duration: 200; easing.type: Easing.OutCubic }
            }
        }
    }

    // ---- one city ----
    component CityRow: Rectangle {
        id: row

        required property int index
        required property var info

        width: parent.width
        height: card.rowHeight
        radius: 12
        color: rowArea.pressed ? Theme.border
            : rowArea.containsMouse ? Theme.surfaceHover : Theme.surface

        Behavior on color {
            ColorAnimation { duration: 100 }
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
                    font.pixelSize: 14
                }

                Text {
                    width: parent.width - 22
                    text: row.info.name
                    elide: Text.ElideRight
                    color: Theme.text
                    font.family: Theme.font
                    font.pixelSize: 14
                    font.weight: Font.Medium
                }
            }

            Text {
                width: parent.width
                text: row.info.sub
                elide: Text.ElideRight
                color: Theme.textMuted
                font.family: Theme.font
                font.pixelSize: 11
            }
        }

        Column {
            id: timeColumn

            anchors {
                right: parent.right
                rightMargin: 16
                top: parent.top
                topMargin: 9
            }
            spacing: 2

            Text {
                anchors.right: parent.right
                text: row.info.time
                color: Theme.text
                font.family: Theme.font
                font.pixelSize: 22
                font.weight: Font.Medium
            }

            Text {
                anchors.right: parent.right
                text: row.info.zoneText
                color: Theme.textMuted
                font.family: Theme.font
                font.pixelSize: 11
            }
        }

        DayLine {
            x: 16
            y: 58
            width: parent.width - 32
            info: row.info
        }

        // Every row is clickable: the first edits the home timezone.
        MouseArea {
            id: rowArea

            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: card.editing = row.info.isLocal ? 4 : row.index - 1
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

                Column {
                    anchors {
                        left: parent.left
                        right: parent.right
                        verticalCenter: parent.verticalCenter
                    }
                    spacing: 4

                    Text {
                        width: parent.width
                        text: "World clock"
                        elide: Text.ElideRight
                        color: Theme.text
                        font.family: Theme.font
                        font.pixelSize: 20
                        font.weight: Font.Medium
                    }

                    Text {
                        width: parent.width
                        text: card.rows.length > 0
                            ? "It's " + card.rows[0].time + " here in " + card.rows[0].name
                            : "World clock"
                        elide: Text.ElideRight
                        color: Theme.textMuted
                        font.family: Theme.font
                        font.pixelSize: 12
                    }

                    Text {
                        width: parent.width
                        text: "Bright = daylight · Dim = night · First row is editable"
                        elide: Text.ElideRight
                        color: Theme.textMuted
                        font.family: Theme.font
                        font.pixelSize: 10
                    }
                }
            }

            Column {
                width: parent.width
                spacing: card.rowGap

                Repeater {
                    model: card.rows

                    delegate: CityRow {
                        required property var modelData
                        info: modelData
                    }
                }
            }
        }

        // ---- picker for the city being replaced ----
        CityPicker {
            width: body.width
            height: card.viewHeight
            visible: card.editing >= 0

            title: card.editing === 4 ? "Home time zone" : "Choose a city"
            subtitle: card.editing === 4
                ? "Currently " + card.rows[0].name
                : card.editing >= 0 ? "Replacing " + card.rows[card.editing + 1].name : ""
            currentSpec: card.editing === 4 ? card.homeCitySpec
                : card.editing >= 0 ? card.zones[card.editing] : ""
            takenSpecs: card.zones.map(z => Cities.specOf(Cities.find(z)))
                .concat([Cities.specOf(Cities.find(card.homeCitySpec))])

            onChosen: city => card.choose(city)
            onCancelled: card.reset()
        }
    }
}
