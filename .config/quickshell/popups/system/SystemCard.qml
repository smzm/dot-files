import QtQuick
import "../../common"

// Live system dashboard: CPU and GPU load with temperatures, memory, swap,
// storage, disk activity, uptime and load average.
// The backend is only polled while this card is open.
Rectangle {
    id: card

    property bool active: false

    readonly property var cpu: SystemData.cpu
    readonly property var gpu: SystemData.gpu
    readonly property var mem: SystemData.memory
    readonly property var disk: SystemData.disks.length > 0 ? SystemData.disks[0] : null

    readonly property color gpuAccent: "#5E5CE6"
    readonly property color gpuAccent2: "#BF5AF2"
    readonly property color cyan: "#64D2FF"
    readonly property color warm: Theme.warning
    readonly property color hot: Theme.critical

    // Mirrors the bar icon so the popup agrees with it at a glance.
    readonly property color thermalColor: SystemData.thermalLevel >= 2 ? hot
        : SystemData.thermalLevel >= 1 ? warm : Theme.accent
    readonly property color thermalTint: SystemData.thermalLevel >= 2 ? "#33FF453A"
        : SystemData.thermalLevel >= 1 ? "#33FFD60A" : "#330A84FF"

    implicitWidth: 360
    implicitHeight: body.implicitHeight + 36
    radius: 18
    color: Theme.bg
    border.width: 1
    border.color: Theme.border

    function reset() {}

    onActiveChanged: SystemData.setActive(active)

    function fmtBytes(value, digits) {
        if (!value || value < 1)
            return "0 B"
        const units = ["B", "KB", "MB", "GB", "TB"]
        let size = value
        let unit = 0
        while (size >= 1024 && unit < units.length - 1) {
            size /= 1024
            unit += 1
        }
        const places = digits !== undefined ? digits
            : unit >= 3 ? 1 : size >= 100 ? 0 : size >= 10 ? 1 : 2
        return size.toFixed(places) + " " + units[unit]
    }

    function fmtRate(value) {
        return fmtBytes(value || 0, 1) + "/s"
    }

    function fmtTemp(value) {
        return value === null || value === undefined ? "—" : Math.round(value) + "°C"
    }

    function tempColor(value, level) {
        if (value === null || value === undefined)
            return Theme.textMuted
        return level >= 2 ? hot : level >= 1 ? warm : Theme.text
    }

    function fmtUptime(seconds) {
        if (!seconds)
            return "—"
        const total = Math.floor(seconds)
        const days = Math.floor(total / 86400)
        const hours = Math.floor((total % 86400) / 3600)
        const minutes = Math.floor((total % 3600) / 60)
        if (days > 0)
            return days + "d " + hours + "h"
        if (hours > 0)
            return hours + "h " + minutes + "m"
        return minutes + "m"
    }

    function gpuName() {
        if (!gpu.available || !gpu.name)
            return ""
        return gpu.name.replace("NVIDIA GeForce ", "")
    }

    // A circular load gauge with a soft gradient and a rounded cap.
    component Ring: Canvas {
        id: ring

        property real value: 0
        property color startColor: Theme.accent
        property color endColor: card.cyan

        onValueChanged: requestPaint()
        onStartColorChanged: requestPaint()
        onEndColorChanged: requestPaint()
        onWidthChanged: requestPaint()
        onHeightChanged: requestPaint()

        onPaint: {
            const ctx = getContext("2d")
            ctx.reset()

            const center = Math.min(width, height) / 2
            const radius = center - 5
            const fraction = Math.max(0, Math.min(1, value / 100))

            ctx.lineWidth = 5
            ctx.lineCap = "round"
            ctx.strokeStyle = "#26FFFFFF"
            ctx.beginPath()
            ctx.arc(center, center, radius, 0, Math.PI * 2)
            ctx.stroke()

            if (fraction <= 0.003)
                return

            const gradient = ctx.createLinearGradient(0, 0, width, height)
            gradient.addColorStop(0, startColor)
            gradient.addColorStop(1, endColor)
            ctx.strokeStyle = gradient
            ctx.beginPath()
            ctx.arc(center, center, radius, -Math.PI / 2,
                    -Math.PI / 2 + Math.PI * 2 * fraction)
            ctx.stroke()
        }
    }

    // A small filled trend line. `maximum` 0 scales to the values.
    component Sparkline: Canvas {
        id: spark

        property var values: []
        property color lineColor: Theme.accent
        property real maximum: 0

        onValuesChanged: requestPaint()
        onLineColorChanged: requestPaint()
        onWidthChanged: requestPaint()
        onHeightChanged: requestPaint()

        onPaint: {
            const ctx = getContext("2d")
            ctx.reset()

            const points = values || []
            if (points.length < 2 || width < 2 || height < 2)
                return

            const top = maximum > 0 ? maximum : Math.max(1, ...points)
            const step = width / (points.length - 1)
            const y = value => height - 2
                - Math.max(0, Math.min(1, value / top)) * (height - 4)

            const area = ctx.createLinearGradient(0, 0, 0, height)
            area.addColorStop(0, Qt.rgba(lineColor.r, lineColor.g, lineColor.b, 0.30))
            area.addColorStop(1, Qt.rgba(lineColor.r, lineColor.g, lineColor.b, 0))
            ctx.beginPath()
            ctx.moveTo(0, height)
            for (let i = 0; i < points.length; i++)
                ctx.lineTo(i * step, y(points[i]))
            ctx.lineTo(width, height)
            ctx.closePath()
            ctx.fillStyle = area
            ctx.fill()

            ctx.beginPath()
            for (let i = 0; i < points.length; i++) {
                if (i === 0)
                    ctx.moveTo(i * step, y(points[i]))
                else
                    ctx.lineTo(i * step, y(points[i]))
            }
            ctx.strokeStyle = lineColor
            ctx.lineWidth = 1.6
            ctx.lineJoin = "round"
            ctx.lineCap = "round"
            ctx.stroke()
        }
    }

    // One of the two hero gauges: ring, trend, temperature and extra detail.
    component Gauge: Item {
        id: gauge

        property string label: ""
        property string caption: ""
        property real value: 0
        property var temp: null
        property int level: 0
        property string detail: ""
        property var history: []
        property color startColor: Theme.accent
        property color endColor: card.cyan

        width: parent.width / 2
        height: 142

        // Animate only the number shown to the eye; the data stays exact.
        property real shown: value
        Behavior on shown {
            NumberAnimation { duration: 600; easing.type: Easing.OutCubic }
        }

        Item {
            id: dial
            width: 96
            height: 96
            anchors.horizontalCenter: parent.horizontalCenter

            Ring {
                anchors.fill: parent
                value: gauge.shown
                startColor: gauge.startColor
                endColor: gauge.endColor
            }

            Column {
                anchors.centerIn: parent
                spacing: 0

                Text {
                    anchors.horizontalCenter: parent.horizontalCenter
                    text: Math.round(gauge.shown) + "%"
                    color: Theme.text
                    font.family: Theme.font
                    font.pixelSize: 23 * Theme.fontScale
                    font.weight: Font.DemiBold
                }

                Text {
                    anchors.horizontalCenter: parent.horizontalCenter
                    text: gauge.caption
                    color: Theme.textMuted
                    font.family: Theme.font
                    font.pixelSize: 9 * Theme.fontScale
                    font.letterSpacing: 1
                }
            }
        }

        Sparkline {
            y: 102
            width: parent.width - 26
            height: 20
            anchors.horizontalCenter: parent.horizontalCenter
            values: gauge.history
            lineColor: gauge.startColor
            maximum: 100
        }

        Row {
            y: 126
            anchors.horizontalCenter: parent.horizontalCenter
            spacing: 5

            Text {
                anchors.verticalCenter: parent.verticalCenter
                text: card.fmtTemp(gauge.temp)
                color: card.tempColor(gauge.temp, gauge.level)
                font.family: Theme.font
                font.pixelSize: 11 * Theme.fontScale

                Behavior on color {
                    ColorAnimation { duration: 400; easing.type: Easing.OutCubic }
                }
            }

            Text {
                visible: gauge.detail !== ""
                anchors.verticalCenter: parent.verticalCenter
                text: "· " + gauge.detail
                color: Theme.textMuted
                font.family: Theme.font
                font.pixelSize: 10 * Theme.fontScale
            }
        }
    }

    component SectionLabel: Item {
        id: section

        property string icon: ""
        property string label: ""
        property string value: ""

        width: parent.width
        height: 16

        Icon {
            id: sectionIcon
            anchors { left: parent.left; verticalCenter: parent.verticalCenter }
            name: section.icon
            size: 13
            strokeWidth: 2.2
            color: Theme.textMuted
        }

        Text {
            anchors { left: sectionIcon.right; leftMargin: 7; verticalCenter: parent.verticalCenter }
            text: section.label
            color: Theme.textMuted
            font.family: Theme.font
            font.pixelSize: 11 * Theme.fontScale
        }

        Text {
            anchors { right: parent.right; verticalCenter: parent.verticalCenter }
            text: section.value
            color: Theme.text
            font.family: Theme.font
            font.pixelSize: 12 * Theme.fontScale
        }
    }

    component Meter: Item {
        id: meter

        property real fraction: 0
        property color startColor: Theme.accent
        property color endColor: card.cyan

        width: parent.width
        height: 6

        Rectangle {
            anchors.fill: parent
            radius: height / 2
            color: "#26FFFFFF"
        }

        Rectangle {
            visible: meter.fraction > 0.004
            width: Math.max(parent.height, parent.width
                * Math.max(0, Math.min(1, meter.fraction)))
            height: parent.height
            radius: height / 2
            gradient: Gradient {
                orientation: Gradient.Horizontal
                GradientStop { position: 0; color: meter.startColor }
                GradientStop { position: 1; color: meter.endColor }
            }

            Behavior on width {
                NumberAnimation { duration: 550; easing.type: Easing.OutCubic }
            }
        }
    }

    Column {
        id: body
        anchors { left: parent.left; right: parent.right; top: parent.top; margins: 18 }
        spacing: 16

        // Header
        Item {
            width: parent.width
            height: 36

            Rectangle {
                id: headerTile
                width: 36
                height: 36
                radius: 11
                color: card.thermalTint

                Behavior on color {
                    ColorAnimation { duration: 400; easing.type: Easing.OutCubic }
                }

                Icon {
                    anchors.centerIn: parent
                    name: "chip"
                    size: 19
                    color: card.thermalColor

                    Behavior on color {
                        ColorAnimation { duration: 400; easing.type: Easing.OutCubic }
                    }
                }
            }

            Rectangle {
                id: liveBadge
                anchors { right: parent.right; verticalCenter: parent.verticalCenter }
                width: liveRow.implicitWidth + 16
                height: 20
                radius: 10
                color: Theme.surface

                Row {
                    id: liveRow
                    anchors.centerIn: parent
                    spacing: 5

                    Rectangle {
                        width: 5
                        height: 5
                        radius: 2.5
                        color: Theme.accent
                        anchors.verticalCenter: parent.verticalCenter

                        SequentialAnimation on opacity {
                            running: card.active
                            loops: Animation.Infinite
                            NumberAnimation {
                                from: 1; to: 0.3; duration: 900
                                easing.type: Easing.InOutQuad
                            }
                            NumberAnimation {
                                from: 0.3; to: 1; duration: 900
                                easing.type: Easing.InOutQuad
                            }
                        }
                    }

                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        text: "LIVE"
                        color: Theme.textMuted
                        font.family: Theme.font
                        font.pixelSize: 9 * Theme.fontScale
                        font.letterSpacing: 1
                        font.weight: Font.DemiBold
                    }
                }
            }

            Column {
                anchors {
                    left: headerTile.right
                    leftMargin: 12
                    right: liveBadge.left
                    rightMargin: 10
                    verticalCenter: parent.verticalCenter
                }
                spacing: 2

                Text {
                    width: parent.width
                    text: "System"
                    color: Theme.text
                    font.family: Theme.font
                    font.pixelSize: 14 * Theme.fontScale
                    font.weight: Font.DemiBold
                }

                Text {
                    width: parent.width
                    text: !SystemData.ready ? "Reading sensors…"
                        : (card.cpu.count > 0 ? card.cpu.count + " cores" : "")
                            + (card.gpuName() !== "" ? " · " + card.gpuName() : "")
                    color: Theme.textMuted
                    font.family: Theme.font
                    font.pixelSize: 11 * Theme.fontScale
                    elide: Text.ElideRight
                }
            }
        }

        // CPU and GPU
        Row {
            width: parent.width
            spacing: 0

            Gauge {
                label: "Processor"
                caption: "CPU"
                value: card.cpu.usage
                temp: card.cpu.temp
                level: SystemData.cpuLevel
                detail: card.cpu.freq !== null && card.cpu.freq !== undefined
                    ? card.cpu.freq.toFixed(1) + " GHz" : ""
                history: SystemData.cpuHistory
                startColor: Theme.accent
                endColor: card.cyan
            }

            Gauge {
                label: "Graphics"
                caption: "GPU"
                value: card.gpu.available ? card.gpu.usage : 0
                temp: card.gpu.temp
                level: SystemData.gpuLevel
                detail: !card.gpu.available ? "Not detected"
                    : card.gpu.power !== null && card.gpu.power !== undefined
                        ? Math.round(card.gpu.power) + " W" : ""
                history: SystemData.gpuHistory
                startColor: card.gpuAccent
                endColor: card.gpuAccent2
            }
        }

        // Memory
        Column {
            width: parent.width
            spacing: 8

            SectionLabel {
                icon: "memory"
                label: "Memory"
                value: card.fmtBytes(card.mem.used) + " / " + card.fmtBytes(card.mem.total)
            }

            Meter {
                fraction: card.mem.total > 0 ? card.mem.used / card.mem.total : 0
            }

            Item {
                width: parent.width
                height: 14

                Text {
                    anchors { left: parent.left; verticalCenter: parent.verticalCenter }
                    text: "Swap"
                    color: Theme.textMuted
                    font.family: Theme.font
                    font.pixelSize: 10 * Theme.fontScale
                }

                Text {
                    anchors { right: parent.right; verticalCenter: parent.verticalCenter }
                    text: card.fmtBytes(card.mem.swapUsed) + " / " + card.fmtBytes(card.mem.swapTotal)
                    color: Theme.textMuted
                    font.family: Theme.font
                    font.pixelSize: 10 * Theme.fontScale
                }
            }
        }

        // Storage
        Column {
            width: parent.width
            spacing: 8

            SectionLabel {
                icon: "disk"
                label: "Storage"
                value: card.disk
                    ? card.fmtBytes(card.disk.used) + " / " + card.fmtBytes(card.disk.total)
                    : "—"
            }

            Meter {
                fraction: card.disk && card.disk.total > 0
                    ? card.disk.used / card.disk.total : 0
            }

            Item {
                width: parent.width
                height: 14

                Row {
                    anchors { left: parent.left; verticalCenter: parent.verticalCenter }
                    spacing: 12

                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        text: "R " + card.fmtRate(SystemData.diskIO.read)
                        color: Theme.textMuted
                        font.family: Theme.font
                        font.pixelSize: 10 * Theme.fontScale
                    }

                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        text: "W " + card.fmtRate(SystemData.diskIO.write)
                        color: Theme.textMuted
                        font.family: Theme.font
                        font.pixelSize: 10 * Theme.fontScale
                    }
                }

                Text {
                    anchors { right: parent.right; verticalCenter: parent.verticalCenter }
                    visible: SystemData.diskTemp !== null && SystemData.diskTemp !== undefined
                    text: card.fmtTemp(SystemData.diskTemp)
                    color: card.tempColor(SystemData.diskTemp, SystemData.diskLevel)
                    font.family: Theme.font
                    font.pixelSize: 10 * Theme.fontScale

                    Behavior on color {
                        ColorAnimation { duration: 400; easing.type: Easing.OutCubic }
                    }
                }
            }
        }

        // Footer
        Rectangle {
            width: parent.width
            height: 1
            color: Theme.border
        }

        Item {
            width: parent.width
            height: 14

            Text {
                anchors { left: parent.left; verticalCenter: parent.verticalCenter }
                text: "up " + card.fmtUptime(SystemData.uptime)
                    + " · load " + (SystemData.load[0] !== undefined
                        ? Number(SystemData.load[0]).toFixed(2) : "—")
                    + (SystemData.fan !== null && SystemData.fan !== undefined
                        ? " · fan " + Math.round(SystemData.fan) + " rpm" : "")
                color: Theme.textMuted
                font.family: Theme.font
                font.pixelSize: 10 * Theme.fontScale
            }

            Text {
                anchors { right: parent.right; verticalCenter: parent.verticalCenter }
                text: (SystemData.battery
                        ? Math.round(SystemData.battery.percent) + "% · " : "")
                    + SystemData.processes + " tasks"
                color: Theme.textMuted
                font.family: Theme.font
                font.pixelSize: 10 * Theme.fontScale
            }
        }
    }
}
