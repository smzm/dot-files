import QtQuick
import "../../common"

// Usage tab: package ring, today's traffic, the last week, and limits.
Item {
    id: page
    clip: true

    property bool shown: false
    property bool limits: false
    property int hoverDay: -1
    property bool confirming: false
    readonly property bool typing: shown && (limitField.editing || usedField.editing)
    readonly property var d: UsageData.data
    readonly property bool ready: UsageData.ready

    onShownChanged: {
        if (!shown) {
            limits = false
            confirming = false
            limitField.release()
            usedField.release()
        }
    }

    component Label: Text {
        color: Theme.textMuted
        font.family: Theme.font
        font.pixelSize: 11 * Theme.fontScale
    }

    component Field: Item {
        id: field
        property string title
        property string value
        readonly property bool editing: input.activeFocus
        signal saved(real number)
        function release() { input.focus = false }
        width: parent.width
        height: 52
        Label { text: field.title }
        Rectangle {
            y: 18
            width: parent.width
            height: 32
            radius: 9
            color: Theme.surface
            TextInput {
                id: input
                anchors { fill: parent; leftMargin: 12; rightMargin: 12 }
                verticalAlignment: TextInput.AlignVCenter
                color: Theme.text
                font.family: Theme.font
                font.pixelSize: 12 * Theme.fontScale
                validator: RegularExpressionValidator { regularExpression: /\d{0,5}(\.\d{0,2})?/ }
                onAccepted: {
                    if (text !== "")
                        field.saved(Number(text))
                    focus = false
                }
                onActiveFocusChanged: if (!activeFocus) text = field.value
            }
            Label {
                anchors { right: parent.right; rightMargin: 12; verticalCenter: parent.verticalCenter }
                text: input.activeFocus ? "Enter to save" : "GB"
            }
        }
        onValueChanged: if (!editing) input.text = value
        Component.onCompleted: input.text = value
    }

    // Overview. Limits slides in from the top and pushes it down.
    Item {
        width: page.width
        height: page.height
        y: page.limits ? height : 0
        opacity: page.limits ? 0 : 1
        visible: opacity > 0.01
        enabled: !page.limits && !page.confirming
        Behavior on y { NumberAnimation { duration: 360; easing.type: Easing.InOutCubic } }
        Behavior on opacity { NumberAnimation { duration: 360; easing.type: Easing.InOutCubic } }

        // The package ring. It fills from empty whenever the tab opens, the
        // tick marks the warning level, the head glows, and the thin inner
        // ring shows how far through the month you are, so you can see at a
        // glance whether usage is ahead of time.
        Canvas {
            id: ring
            width: 156
            height: 156
            property real pct: page.shown ? UsageData.percent : 0
            property real value: Math.min(1, pct / 100)
            property real elapsed: UsageData.cycle ? UsageData.cycle.day / UsageData.cycle.days : -1
            property int level: UsageData.level
            property real warn: page.ready ? page.d.warn / 100 : 0.8
            Behavior on pct { NumberAnimation { duration: 1100; easing.type: Easing.OutCubic } }
            Behavior on elapsed { NumberAnimation { duration: 900; easing.type: Easing.OutCubic } }
            onValueChanged: requestPaint()
            onElapsedChanged: requestPaint()
            onLevelChanged: requestPaint()
            onWarnChanged: requestPaint()
            onPaint: {
                const c = getContext("2d")
                c.reset()
                const cx = 78, cy = 78, R = 66, top = -Math.PI / 2
                c.lineCap = "round"
                c.lineWidth = 12
                c.strokeStyle = "#16FFFFFF"
                c.beginPath()
                c.arc(cx, cy, R, 0, 2 * Math.PI)
                c.stroke()

                // Warning tick
                const wa = top + warn * 2 * Math.PI
                c.lineCap = "butt"
                c.lineWidth = 2
                c.strokeStyle = level > 0 ? Theme.tint(1, 0.3) : "#4DFFFFFF"
                c.beginPath()
                c.moveTo(cx + Math.cos(wa) * (R - 11), cy + Math.sin(wa) * (R - 11))
                c.lineTo(cx + Math.cos(wa) * (R + 11), cy + Math.sin(wa) * (R + 11))
                c.stroke()
                c.lineCap = "round"

                if (value > 0.004) {
                    const sweep = value * 2 * Math.PI, end = top + sweep
                    const steps = Math.max(2, Math.ceil(value * 96))
                    // A faint halo, then the gradient as short overlapping arcs,
                    // one colour step each.
                    c.lineWidth = 24
                    c.lineCap = "round"
                    const halo = c.createLinearGradient(0, 0, 156, 156)
                    halo.addColorStop(0, Theme.alpha(Theme.tint(level, 0), 0.14))
                    halo.addColorStop(1, Theme.alpha(Theme.tint(level, 1), 0.14))
                    c.strokeStyle = halo
                    c.beginPath()
                    c.arc(cx, cy, R, top, end)
                    c.stroke()
                    c.lineWidth = 12
                    c.lineCap = "butt"
                    for (let i = 0; i < steps; i++) {
                        const from = top + sweep * i / steps
                        const to = top + sweep * (i + 1) / steps + (i < steps - 1 ? 0.03 : 0)
                        c.strokeStyle = Theme.tint(level, i / (steps - 1))
                        c.beginPath()
                        c.arc(cx, cy, R, from, to)
                        c.stroke()
                    }
                    // Round the two ends, then a bright head.
                    c.fillStyle = Theme.tint(level, 0)
                    c.beginPath()
                    c.arc(cx + Math.cos(top) * R, cy + Math.sin(top) * R, 6, 0, 2 * Math.PI)
                    c.fill()
                    c.fillStyle = Theme.tint(level, 1)
                    c.beginPath()
                    c.arc(cx + Math.cos(end) * R, cy + Math.sin(end) * R, 6, 0, 2 * Math.PI)
                    c.fill()
                    c.fillStyle = "#F2FFFFFF"
                    c.beginPath()
                    c.arc(cx + Math.cos(end) * R, cy + Math.sin(end) * R, 2.6, 0, 2 * Math.PI)
                    c.fill()
                }

                if (elapsed >= 0) {
                    c.lineWidth = 3
                    c.strokeStyle = "#10FFFFFF"
                    c.beginPath()
                    c.arc(cx, cy, R - 15, 0, 2 * Math.PI)
                    c.stroke()
                    c.strokeStyle = "#7AFFFFFF"
                    c.beginPath()
                    c.arc(cx, cy, R - 15, top, top + Math.max(0.01, elapsed) * 2 * Math.PI)
                    c.stroke()
                }
            }
            Column {
                anchors.centerIn: parent
                spacing: 2
                CountText {
                    anchors.horizontalCenter: parent.horizontalCenter
                    width: 84
                    horizontalAlignment: Text.AlignHCenter
                    value: ring.pct
                    duration: 0
                    format: v => page.ready ? Math.round(v) + "%" : "…"
                    font.pixelSize: 26 * Theme.fontScale
                    font.weight: Font.DemiBold
                }
                Label {
                    anchors.horizontalCenter: parent.horizontalCenter
                    width: 84
                    horizontalAlignment: Text.AlignHCenter
                    elide: Text.ElideRight
                    text: !page.ready ? "" : page.d.used > page.d.limit
                        ? UsageData.size(page.d.used - page.d.limit) + " over"
                        : UsageData.size(page.d.limit - page.d.used) + " left"
                }
            }
        }

        Column {
            x: 176
            y: 2
            width: parent.width - x
            spacing: 0
            Label { text: "Today" }
            CountText {
                width: parent.width
                value: page.ready ? page.d.today[0] + page.d.today[1] : 0
                format: v => page.ready ? UsageData.size(v) : "…"
                font.pixelSize: 22 * Theme.fontScale
                font.weight: Font.DemiBold
            }
        }
        Repeater {
            model: 2
            Item {
                id: lane
                required property int index
                x: 176
                y: 56 + index * 52
                width: page.width - 176
                height: 48
                readonly property color a: index ? Theme.upFrom : Theme.tint(0, 0)
                readonly property color b: index ? Theme.upTo : Theme.tint(0, 1)
                Icon {
                    y: 2
                    name: "download"
                    size: 12
                    strokeWidth: 2.4
                    rotation: lane.index ? 180 : 0
                    color: lane.a
                }
                CountText {
                    x: 18
                    width: 70
                    value: page.ready ? page.d.today[lane.index] : 0
                    format: v => page.ready ? UsageData.size(v) : ""
                    color: Theme.text
                }
                CountText {
                    anchors.right: parent.right
                    width: 86
                    horizontalAlignment: Text.AlignRight
                    value: page.ready ? page.d.speed[lane.index] : 0
                    format: UsageData.rate
                    duration: 500
                    font.pixelSize: 11 * Theme.fontScale
                    color: lane.b
                }
                Sparkline {
                    y: 18
                    width: parent.width
                    height: 30
                    values: UsageData.speedHistory[lane.index]
                    capacity: UsageData.historyLength
                    minPeak: 150e3
                    grid: false
                    from: lane.a
                    to: lane.b
                    running: page.shown
                    slideDuration: 1500
                }
            }
        }

        Label {
            y: 166
            width: parent.width - 96
            elide: Text.ElideRight
            text: {
                if (!page.ready) return ""
                const used = UsageData.size(page.d.used) + " of " + UsageData.size(page.d.limit)
                const left = page.d.limit - page.d.used
                if (left <= 0 || page.d.average < 1e6) return used
                return used + ", about " + Math.ceil(left / page.d.average) + " days left"
            }
        }
        Label {
            y: 166
            anchors.right: parent.right
            width: 90
            horizontalAlignment: Text.AlignRight
            opacity: UsageData.cycle ? 1 : 0
            Behavior on opacity { NumberAnimation { duration: 300 } }
            text: UsageData.cycle ? "Day " + UsageData.cycle.day + " of " + UsageData.cycle.days : ""
        }

        // The last seven days, each bar stacked download over upload. The
        // dashed line is the daily average.
        Rectangle {
            y: 192
            width: parent.width
            height: 148
            radius: 14
            color: Theme.surface
            readonly property var week: page.d.week || []
            readonly property real peak: Math.max(1, ...week.map(v => v.down + v.up))
            readonly property real avg: page.ready ? page.d.average || 0 : 0
            readonly property int plot: 84
            Label {
                x: 14
                y: 9
                width: parent.width - 28
                text: {
                    const v = parent.week[page.hoverDay]
                    return v ? v.date + ":  " + UsageData.size(v.down + v.up)
                        + "   down " + UsageData.size(v.down) + "   up " + UsageData.size(v.up)
                        : "Last 7 days, " + UsageData.size(parent.avg) + " a day"
                }
            }
            Item {
                id: chart
                x: 14
                y: 34
                width: parent.width - 28
                height: 108

                // Daily average, as a dotted line
                Row {
                    y: chart.height - 18 - Math.min(1, chart.parent.avg / chart.parent.peak) * chart.parent.plot
                    spacing: 3
                    opacity: page.shown ? 1 : 0
                    Behavior on y { NumberAnimation { duration: 600; easing.type: Easing.OutCubic } }
                    Behavior on opacity { NumberAnimation { duration: 600 } }
                    Repeater {
                        model: Math.max(0, Math.floor(chart.width / 5))
                        Rectangle { width: 2; height: 1; color: "#55FFFFFF" }
                    }
                }

                Row {
                    Repeater {
                        model: 7
                        Item {
                            id: day
                            required property int index
                            readonly property var v: chart.parent.week[index] || ({ down: 0, up: 0, label: "" })
                            readonly property real total: Math.max(0, (day.v.down + day.v.up) / chart.parent.peak * chart.parent.plot)
                            readonly property real downH: day.v.down + day.v.up > 0 ? total * day.v.down / (day.v.down + day.v.up) : 0
                            readonly property bool lit: page.hoverDay === day.index || (page.hoverDay < 0 && day.index === 6)
                            width: chart.width / 7
                            height: chart.height

                            // Upload on top, tucked behind the download
                            // block so the join is seamless.
                            Rectangle {
                                anchors.horizontalCenter: parent.horizontalCenter
                                anchors.bottom: parent.bottom
                                anchors.bottomMargin: 18
                                width: 24
                                radius: 8
                                height: page.shown ? Math.max(5, day.total) : 5
                                opacity: day.lit ? 1 : 0.5
                                gradient: Gradient {
                                    GradientStop { position: 0; color: Theme.upFrom }
                                    GradientStop { position: 1; color: Theme.upTo }
                                }
                                Behavior on height { SequentialAnimation {
                                    PauseAnimation { duration: day.index * 45 }
                                    NumberAnimation { duration: 560; easing.type: Easing.OutCubic }
                                } }
                                Behavior on opacity { NumberAnimation { duration: 180 } }
                            }
                            Rectangle {
                                anchors.horizontalCenter: parent.horizontalCenter
                                anchors.bottom: parent.bottom
                                anchors.bottomMargin: 18
                                width: 24
                                radius: 8
                                height: page.shown ? Math.max(5, day.downH) : 5
                                opacity: day.lit ? 1 : 0.5
                                gradient: Gradient {
                                    GradientStop { position: 0; color: Theme.tint(0, 1) }
                                    GradientStop { position: 1; color: Theme.tint(0, 0) }
                                }
                                Behavior on height { SequentialAnimation {
                                    PauseAnimation { duration: day.index * 45 }
                                    NumberAnimation { duration: 560; easing.type: Easing.OutCubic }
                                } }
                                Behavior on opacity { NumberAnimation { duration: 180 } }
                            }
                            Label {
                                anchors.horizontalCenter: parent.horizontalCenter
                                anchors.bottom: parent.bottom
                                font.pixelSize: 10 * Theme.fontScale
                                text: day.v.label
                                color: day.lit ? Theme.text : Theme.textMuted
                                Behavior on color { ColorAnimation { duration: 160 } }
                            }
                            HoverHandler {
                                onHoveredChanged: page.hoverDay = hovered ? day.index : -1
                            }
                        }
                    }
                }
            }
        }

        Row {
            y: 352
            spacing: 8
            Button {
                width: (page.width - 8) / 2
                label: "Limits"
                icon: "sliders"
                onClicked: page.limits = true
            }
            Button {
                width: (page.width - 8) / 2
                label: "Reset package"
                icon: "replay"
                onClicked: page.confirming = true
            }
        }
    }

    // Limits
    Column {
        width: page.width
        spacing: 10
        y: page.limits ? 0 : -page.height
        opacity: page.limits ? 1 : 0
        visible: opacity > 0.01
        enabled: page.limits
        Behavior on y { NumberAnimation { duration: 360; easing.type: Easing.InOutCubic } }
        Behavior on opacity { NumberAnimation { duration: 360; easing.type: Easing.InOutCubic } }

        Item {
            width: parent.width
            height: 28
            IconButton {
                size: 28
                iconSize: 16
                tonal: true
                icon: "back"
                onClicked: {
                    limitField.release()
                    usedField.release()
                    page.limits = false
                }
            }
            Label {
                x: 40
                anchors.verticalCenter: parent.verticalCenter
                text: "Limits"
                color: Theme.text
                font.pixelSize: 13 * Theme.fontScale
                font.weight: Font.DemiBold
            }
        }

        Field {
            id: limitField
            title: "Package size"
            value: page.ready ? String(page.d.limit / 1e9) : ""
            onSaved: n => UsageData.send(["set", "limit", String(n)])
        }
        Field {
            id: usedField
            title: "Used so far (match your provider’s figure)"
            value: page.ready ? (page.d.used / 1e9).toFixed(2) : ""
            onSaved: n => UsageData.send(["set", "used", String(n)])
        }
        Label { text: "Warn me at" }
        Segmented {
            width: parent.width
            model: [{ id: "50", label: "50%" }, { id: "80", label: "80%" }, { id: "90", label: "90%" }]
            current: page.ready ? String(page.d.warn) : "80"
            onPicked: id => UsageData.send(["set", "warn", id])
        }
        // What the warning level means: the bar is the package, the tick is
        // where the warning fires, and the fill is what has been used.
        Item {
            width: parent.width
            height: 16
            Rectangle {
                y: 4; width: parent.width; height: 8; radius: 4
                color: "#16FFFFFF"
                Rectangle {
                    width: parent.width * Math.min(1, UsageData.percent / 100)
                    height: parent.height; radius: 4
                    gradient: Gradient {
                        orientation: Gradient.Horizontal
                        GradientStop { position: 0; color: Theme.tint(UsageData.level, 0) }
                        GradientStop { position: 1; color: Theme.tint(UsageData.level, 1) }
                    }
                    Behavior on width { NumberAnimation { duration: 500; easing.type: Easing.OutCubic } }
                }
            }
            Rectangle {
                x: parent.width * (page.ready ? page.d.warn : 80) / 100 - 1
                y: 0; width: 2; height: 16; radius: 1
                color: Theme.tint(1, 0.3)
                Behavior on x { NumberAnimation { duration: 300; easing.type: Easing.OutCubic } }
            }
        }
        Label { text: "When the package is used up" }
        Segmented {
            width: parent.width
            model: [{ id: "notify", label: "Notify only" }, { id: "disconnect", label: "Disconnect" }]
            current: page.ready ? page.d.action : "notify"
            onPicked: id => UsageData.send(["set", "action", id])
        }
        Item {
            width: parent.width
            height: 28
            readonly property int day: page.ready ? page.d.resetday : 0
            Label {
                anchors.verticalCenter: parent.verticalCenter
                color: Theme.text
                text: parent.day ? "Resets monthly on day " + parent.day : "Monthly reset"
            }
            Row {
                anchors.right: parent.right
                spacing: 6
                Chip {
                    label: "−"
                    visible: parent.parent.day > 1
                    onClicked: UsageData.send(["set", "resetday", String(parent.parent.day - 1)])
                }
                Chip {
                    label: "+"
                    visible: parent.parent.day > 0 && parent.parent.day < 28
                    onClicked: UsageData.send(["set", "resetday", String(parent.parent.day + 1)])
                }
                Toggle {
                    y: 3
                    on: parent.parent.day > 0
                    onToggled: value => UsageData.send(["set", "resetday", value ? "1" : "0"])
                }
            }
        }
    }

    // Reset confirmation: the page dims and a sheet rises from the bottom.
    Rectangle {
        anchors.fill: parent
        radius: 12
        color: "#B0000000"
        opacity: page.confirming ? 1 : 0
        visible: opacity > 0.01
        Behavior on opacity { NumberAnimation { duration: 240 } }
        MouseArea {
            anchors.fill: parent
            hoverEnabled: true
            onClicked: page.confirming = false
        }
    }
    Rectangle {
        width: page.width
        height: 184
        y: page.confirming ? page.height - height : page.height + 4
        visible: y < page.height
        radius: 16
        color: "#28282C"
        border.width: 1
        border.color: Theme.border
        Behavior on y { NumberAnimation { duration: 320; easing.type: Easing.OutCubic } }
        MouseArea { anchors.fill: parent }

        Rectangle {
            anchors.horizontalCenter: parent.horizontalCenter
            y: 16
            width: 44
            height: 44
            radius: 22
            gradient: Gradient {
                GradientStop { position: 0; color: Theme.tint(2, 0) }
                GradientStop { position: 1; color: Theme.tint(2, 1) }
            }
            Icon {
                anchors.centerIn: parent
                name: "replay"
                size: 20
                color: "#FFFFFF"
                rotation: page.confirming ? 0 : -270
                Behavior on rotation { NumberAnimation { duration: 600; easing.type: Easing.OutCubic } }
            }
        }
        Label {
            anchors.horizontalCenter: parent.horizontalCenter
            y: 72
            text: "Reset the package?"
            color: Theme.text
            font.pixelSize: 13 * Theme.fontScale
            font.weight: Font.DemiBold
        }
        Label {
            anchors.horizontalCenter: parent.horizontalCenter
            y: 96
            text: page.ready ? UsageData.size(page.d.used) + " used goes back to zero" : ""
        }
        Button {
            x: 12
            y: 134
            width: (parent.width - 32) / 2
            label: "Cancel"
            onClicked: page.confirming = false
        }
        GradientButton {
            x: parent.width / 2 + 4
            y: 134
            width: (parent.width - 32) / 2
            tone: 2
            label: "Reset"
            onClicked: {
                UsageData.send(["reset", "cycle"])
                page.confirming = false
            }
        }
    }
}
