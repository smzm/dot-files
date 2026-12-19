import QtQuick
import "../../common/Cities.js" as Cities
import "../../common"

Rectangle {
    id: card

    readonly property var now: WeatherData.current
    readonly property var days: WeatherData.days
    readonly property var hours: WeatherData.hours
    readonly property real weekMin: days.length ? Math.min(...days.map(d => d.min)) : 0
    readonly property real weekMax: days.length ? Math.max(...days.map(d => d.max)) : 1
    readonly property real span: Math.max(1, weekMax - weekMin)
    readonly property color rainColor: "#64B5FF"

    implicitWidth: 448
    // Taller while the city picker is open, so its list has room even if
    // the weather is still loading.
    implicitHeight: Math.max(body.implicitHeight + 36, choosing ? 480 : 0)
    radius: 18
    color: Theme.bg
    border.width: 1
    border.color: Theme.border

    component Label: Text {
        color: Theme.text
        font.family: Theme.font
        font.pixelSize: 12 * Theme.fontScale
    }

    property bool active: false

    // True while the user is picking the city the weather is shown for.
    property bool choosing: false

    function reset() {
        choosing = false
    }

    // The animated shader is created only when the weather card is actually
    // shown. Keeping a ShaderEffect alive for a closed popup wastes GPU
    // resources and shader compilation time at startup.
    Rectangle {
        id: skyFallback
        anchors { left: parent.left; right: parent.right; top: parent.top; margins: 1 }
        height: 147
        visible: WeatherData.ready && !skyLoader.active
        gradient: Gradient {
            GradientStop { position: 0.0; color: "#2C3448" }
            GradientStop { position: 1.0; color: Theme.bg }
        }
    }

    Loader {
        id: skyLoader
        anchors { left: parent.left; right: parent.right; top: parent.top; margins: 1 }
        height: 147
        active: card.visible
        source: "SkyScene.qml"
        onLoaded: item.active = Qt.binding(() => card.active)
    }

    // Click the picture to choose another city.
    MouseArea {
        id: skyArea
        anchors { left: parent.left; right: parent.right; top: parent.top; margins: 1 }
        height: 147
        // Keep this clickable before the first weather fetch too, so a user
        // can choose a city when the OS timezone is not in the city catalog.
        visible: true
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        onClicked: card.choosing = true
    }

    // Shows which city the weather is for, and that it can be changed.
    Rectangle {
        visible: true
        anchors { right: parent.right; top: parent.top; rightMargin: 16; topMargin: 16 }
        width: cityLabel.implicitWidth + pin.implicitWidth + 26
        height: 26
        radius: 13
        color: skyArea.containsMouse ? "#66000000" : "#4D000000"

        Behavior on color {
            ColorAnimation { duration: 120 }
        }

        Text {
            id: pin
            anchors { left: parent.left; leftMargin: 9; verticalCenter: parent.verticalCenter }
            text: String.fromCodePoint(0xF034E)
            color: "#E6FFFFFF"
            font.family: Theme.font
            font.pixelSize: 13 * Theme.fontScale
        }

        Text {
            id: cityLabel
            anchors { left: pin.right; leftMargin: 5; verticalCenter: parent.verticalCenter }
            text: WeatherData.cityName
            color: "#F5F5F7"
            font.family: Theme.font
            font.pixelSize: 12 * Theme.fontScale
        }
    }

    Column {
        id: body
        anchors { left: parent.left; right: parent.right; top: parent.top; margins: 18 }
        spacing: 16

        Label {
            visible: !WeatherData.ready
            text: WeatherData.error === "Choose a city to show weather"
                ? "Choose a weather city"
                : WeatherData.error ? WeatherData.error + ". Retrying…" : "Loading weather…"
        }

        // Current conditions
        Item {
            visible: WeatherData.ready
            width: parent.width
            height: 124

            Label {
                id: bigTemp
                y: 0
                text: Math.round(card.now.temp || 0) + "°"
                font.pixelSize: 50 * Theme.fontScale
                font.weight: Font.Light
            }
            Column {
                anchors { left: bigTemp.right; leftMargin: 14; verticalCenter: bigTemp.verticalCenter }
                spacing: 5
                Label { text: WeatherData.describe(card.now.code); font.pixelSize: 16 * Theme.fontScale }
                Label {
                    color: "#D9FFFFFF"
                    text: "Feels like " + Math.round(card.now.feels || 0) + "°"
                }
            }
        }

        // Details
        Row {
            visible: WeatherData.ready
            width: parent.width
            Repeater {
                model: [
                    ["Humidity", (card.now.humidity || 0) + "%"],
                    ["Wind", Math.round(card.now.wind || 0) + " km/h"],
                    ["Sunrise", card.now.sunrise || ""],
                    ["Sunset", card.now.sunset || ""]
                ]
                delegate: Column {
                    required property var modelData
                    width: body.width / 4
                    spacing: 3
                    Label { text: modelData[0]; color: Theme.textMuted; font.pixelSize: 11 * Theme.fontScale }
                    Label { text: modelData[1] }
                }
            }
        }

        // Next 12 hours: icons over a temperature curve
        Item {
            visible: WeatherData.ready
            width: parent.width
            height: 132
            readonly property real step: width / Math.max(1, card.hours.length)

            Canvas {
                id: curve
                anchors.fill: parent
                onWidthChanged: requestPaint()
                Connections {
                    target: WeatherData
                    function onHoursChanged() { curve.requestPaint() }
                }
                onPaint: {
                    const ctx = getContext("2d")
                    ctx.reset()
                    const h = card.hours
                    if (h.length < 2) return
                    const temps = h.map(x => x.temp)
                    const lo = Math.min(...temps), range = Math.max(4, Math.max(...temps) - lo)
                    const step = width / h.length
                    const x = i => step * (i + 0.5)
                    const y = i => 108 - (h[i].temp - lo) / range * 34
                    const line = ctx.createLinearGradient(x(0), 0, x(h.length - 1), 0)
                    h.forEach((p, i) => line.addColorStop(i / (h.length - 1), WeatherData.tint(p.temp)))

                    ctx.strokeStyle = line
                    ctx.lineWidth = 2.5
                    ctx.beginPath()
                    ctx.moveTo(x(0), y(0))
                    for (let i = 1; i < h.length; i++) {
                        const mid = (x(i - 1) + x(i)) / 2
                        ctx.bezierCurveTo(mid, y(i - 1), mid, y(i), x(i), y(i))
                    }
                    ctx.stroke()

                    ctx.textAlign = "center"
                    ctx.font = "11px '" + Theme.font + "'"
                    h.forEach((p, i) => {
                        ctx.fillStyle = WeatherData.tint(p.temp)
                        ctx.beginPath()
                        ctx.arc(x(i), y(i), 3, 0, 2 * Math.PI)
                        ctx.fill()
                        ctx.fillStyle = Theme.text
                        ctx.fillText(Math.round(p.temp) + "°", x(i), y(i) + 18)
                    })
                }
            }

            Row {
                Repeater {
                    model: card.hours
                    delegate: Column {
                        id: hour
                        required property var modelData
                        width: hour.parent.parent.step
                        spacing: 4
                        Label {
                            anchors.horizontalCenter: parent.horizontalCenter
                            text: hour.modelData.label
                            color: Theme.textMuted
                            font.pixelSize: 11 * Theme.fontScale
                        }
                        Label {
                            anchors.horizontalCenter: parent.horizontalCenter
                            text: WeatherData.glyph(hour.modelData.code, hour.modelData.isDay)
                            font.pixelSize: 18 * Theme.fontScale
                        }
                        Label {
                            anchors.horizontalCenter: parent.horizontalCenter
                            text: hour.modelData.rain >= 10 ? hour.modelData.rain + "%" : " "
                            color: card.rainColor
                            font.pixelSize: 10 * Theme.fontScale
                        }
                    }
                }
            }
        }

        Rectangle {
            visible: WeatherData.ready
            width: parent.width
            height: 1
            color: Theme.border
        }

        // Week: each bar sits where that day falls in the week's range
        Column {
            visible: WeatherData.ready
            width: parent.width
            spacing: 4

            Repeater {
                model: card.days
                delegate: Item {
                    id: day
                    required property var modelData
                    required property int index
                    width: body.width
                    height: 24

                    component Cell: Label { anchors.verticalCenter: parent.verticalCenter }

                    Cell { text: day.modelData.label }
                    Cell {
                        x: 62
                        text: WeatherData.glyph(day.modelData.code, true)
                        font.pixelSize: 17 * Theme.fontScale
                    }
                    Cell {
                        x: 90
                        text: day.modelData.rain >= 10 ? day.modelData.rain + "%" : ""
                        color: card.rainColor
                        font.pixelSize: 11 * Theme.fontScale
                    }
                    Cell {
                        x: 130; width: 34
                        horizontalAlignment: Text.AlignRight
                        text: Math.round(day.modelData.min) + "°"
                        color: Theme.textMuted
                    }
                    Rectangle {
                        id: track
                        x: 176
                        width: parent.width - x - 46
                        height: 6
                        radius: 3
                        anchors.verticalCenter: parent.verticalCenter
                        color: Theme.surface

                        Rectangle {
                            x: (day.modelData.min - card.weekMin) / card.span * track.width
                            width: Math.max(6, (day.modelData.max - day.modelData.min) / card.span * track.width)
                            height: parent.height
                            radius: 3
                            gradient: Gradient {
                                orientation: Gradient.Horizontal
                                GradientStop { position: 0; color: WeatherData.tint(day.modelData.min) }
                                GradientStop { position: 1; color: WeatherData.tint(day.modelData.max) }
                            }
                        }
                        // Where the current temperature is today
                        Rectangle {
                            visible: day.index === 0
                            x: Math.max(0, Math.min(1, (card.now.temp - card.weekMin) / card.span)) * track.width - 5
                            y: -2
                            width: 10; height: 10; radius: 5
                            color: Theme.text
                            border.width: 2
                            border.color: Theme.bg
                        }
                    }
                    Cell {
                        anchors.right: parent.right
                        text: Math.round(day.modelData.max) + "°"
                    }
                }
            }
        }

        Label {
            visible: WeatherData.ready
            color: Theme.textMuted
            font.pixelSize: 10 * Theme.fontScale
            text: (WeatherData.error ? WeatherData.error + ". Showing data from " : "Updated ")
                + WeatherData.updated
        }
    }

    // City picker, covering the whole card.
    Rectangle {
        anchors.fill: parent
        visible: card.choosing
        radius: card.radius
        color: Theme.bg

        // keep clicks from reaching the sky behind
        MouseArea {
            anchors.fill: parent
            acceptedButtons: Qt.AllButtons
        }

        Loader {
            anchors { fill: parent; margins: 18 }
            active: card.choosing
            sourceComponent: cityPickerComponent
        }

        Component {
            id: cityPickerComponent

            CityPicker {
                anchors.fill: parent
                title: "Weather city"
                subtitle: "Showing weather for " + WeatherData.cityName
                currentSpec: CityStore.weatherCity

                onChosen: city => {
                    CityStore.setWeatherCity(Cities.specOf(city))
                    card.choosing = false
                }
                onCancelled: card.choosing = false
            }
        }
    }
}
