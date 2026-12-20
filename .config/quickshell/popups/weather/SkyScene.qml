import QtQuick
import "../../common"

Item {
    id: sky

    property bool active: false
    property real clock: 12
    property int preview: -1     // -1 = live weather

    // [name, weather code, hour, wind km/h]
    readonly property var presets: [
        ["Sunny", 0, 12, 5], ["Sunset", 2, 0, 5], ["Clear night", 0, 23, 5],
        ["Cloudy", 3, 14, 8], ["Windy", 2, 15, 45], ["Rain", 63, 15, 18],
        ["Storm", 95, 21, 30], ["Snow", 73, 10, 8], ["Fog", 45, 8, 3]
    ]

    function hours(s, fallback) {
        return s ? Number(s.slice(0, 2)) + Number(s.slice(3, 5)) / 60 : fallback
    }

    readonly property var now: WeatherData.current
    readonly property var demo: preview < 0 ? null : presets[preview]
    readonly property real rise: hours(now.sunrise, 6)
    readonly property real set: hours(now.sunset, 18)
    readonly property real hour: !demo ? clock : demo[0] === "Sunset" ? set - 0.2 : demo[2]
    readonly property int code: demo ? demo[1] : (now.code || 0)
    readonly property real windSpeed: demo ? demo[3] : (now.wind || 0)

    readonly property bool sunUp: hour >= rise && hour < set
    // 0..1 along the sun's (or moon's) path across the sky
    readonly property real travel: sunUp ? (hour - rise) / (set - rise)
                                         : ((hour - set + 24) % 24) / (24 - set + rise)

    function level(list) { return list[code] || 0 }

    function moonPhase() {
        const days = (Date.now() - Date.UTC(2000, 0, 6, 18, 14)) / 86400000
        return (days / 29.530588) % 1
    }

    function tick() {
        const d = new Date()
        clock = d.getHours() + d.getMinutes() / 60
    }
    onActiveChanged: { tick(); if (!active) preview = -1 }
    Component.onCompleted: tick()
    Timer { interval: 30000; running: sky.active; repeat: true; onTriggered: sky.tick() }

    ShaderEffect {
        id: fx
        anchors.fill: parent
        fragmentShader: Qt.resolvedUrl("shaders/sky.frag.qsb")

        property real time: 0.5
        property size res: Qt.size(width, height)
        property point orb: Qt.point(width * (0.5 + 0.42 * sky.travel),
                                     80 - Math.sin(Math.PI * sky.travel) * 56)
        property real day: Math.max(0, Math.min(1, 0.5 + Math.min(sky.hour - sky.rise, sky.set - sky.hour) / 1.4))
        property real dusk: Math.max(0, 1 - Math.min(Math.abs(sky.hour - sky.rise),
                                                     Math.abs(sky.hour - sky.set)) / 1.3)
        property real phase: sky.moonPhase()
        property real cloud: sky.level({1: .2, 2: .45, 3: .85, 45: .3, 48: .3, 51: .7, 53: .75,
            55: .8, 56: .7, 57: .8, 61: .7, 63: .85, 65: .95, 66: .8, 67: .9, 71: .65, 73: .75,
            75: .9, 77: .7, 80: .6, 81: .75, 82: .95, 85: .7, 86: .9, 95: .95, 96: 1, 99: 1})
        property real rain: sky.level({51: .3, 53: .4, 55: .55, 56: .3, 57: .5, 61: .45, 63: .7,
            65: 1, 66: .5, 67: .8, 80: .5, 81: .75, 82: 1, 95: .85, 96: .9, 99: 1})
        property real snow: sky.level({71: .45, 73: .7, 75: 1, 77: .4, 85: .6, 86: 1})
        property real fog: sky.level({45: .85, 48: 1})
        property real storm: sky.code >= 95 ? 1 : 0
        property real wind: Math.max(0, Math.min(1, (sky.windSpeed - 14) / 26))
        property real radius: 17
        property color bg: Theme.bg
    }

    // 15 fps is plenty for slow clouds. A frame-driven animation repainted
    // the whole card at monitor refresh rate (120 Hz here) for no visible
    // benefit.
    Timer {
        interval: 66
        repeat: true
        running: sky.active
        onTriggered: fx.time = (fx.time + 0.066) % 3600
    }

    // Click the sky to preview every kind of weather.
    MouseArea {
        anchors.fill: parent
        cursorShape: Qt.PointingHandCursor
        onClicked: sky.preview = sky.preview + 1 >= sky.presets.length ? -1 : sky.preview + 1
    }

    Rectangle {
        visible: sky.preview >= 0
        anchors { right: parent.right; bottom: parent.bottom; margins: 10 }
        width: name.implicitWidth + 16
        height: 20
        radius: 10
        color: "#99000000"
        Text {
            id: name
            anchors.centerIn: parent
            text: sky.demo ? "Preview: " + sky.demo[0] : ""
            color: Theme.text
            font.family: Theme.font
            font.pixelSize: 10 * Theme.fontScale
        }
    }
}
