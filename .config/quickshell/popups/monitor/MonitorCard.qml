import QtQuick
import "../../common"

// Settings for the monitor this bar is on: brightness, night light and its
// schedule, refresh rate, scale, text size.
// Every control applies as soon as it is changed and is saved by the script.
Rectangle {
    id: card

    property bool active: false
    property string screenName: ""

    readonly property var mon: MonitorData.monitors[screenName] || null

    implicitWidth: 340
    implicitHeight: body.implicitHeight + 36

    // True while the schedule panel expands or folds. The popup frame then
    // follows implicitHeight directly instead of adding its own animation.
    readonly property bool animating: schedule.animating
    // Height the popup window should keep: the card with the schedule
    // pickers open, so the window is not resized while they animate.
    readonly property real windowHeight: implicitHeight + schedule.reserve
    radius: 18
    color: Theme.bg
    border.width: 1
    border.color: Theme.border

    function reset() {}

    // Read the monitors fresh every time the card opens.
    onActiveChanged: {
        if (active) {
            MonitorData.refresh()
            MonitorData.refreshNightlight()
        }
    }

    // hyprsunset profiles can switch while this popup stays open. Poll only
    // the small Night Light status command, not the full monitor/DDC scan.
    Timer {
        interval: 5000
        repeat: true
        running: card.active
        onTriggered: MonitorData.refreshNightlight()
    }

    readonly property var nl: MonitorData.nightlight

    function trimmed(v) {
        return Number(Number(v).toFixed(2)).toString()
    }

    readonly property string currentHz: {
        if (!mon)
            return ""
        const cur = mon.rates.find(r => r.current)
        return cur ? cur.label : Math.round(mon.refresh).toString()
    }

    component Section: Item {
        id: section

        property string icon: ""
        property string label: ""
        property string value: ""
        // Optional wheel support for section headings. A zero step leaves
        // ordinary headings completely passive.
        property real wheelStep: 0
        property real wheelRemainder: 0
        signal wheelStepped(int steps)

        width: parent.width
        height: 18

        Icon {
            id: sectionIcon
            anchors { left: parent.left; verticalCenter: parent.verticalCenter }
            name: section.icon
            size: 14
            strokeWidth: 2.2
            color: Theme.textMuted
        }

        Text {
            anchors { left: sectionIcon.right; leftMargin: 8; verticalCenter: parent.verticalCenter }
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

        MouseArea {
            anchors.fill: parent
            z: 5
            enabled: section.wheelStep > 0
            acceptedButtons: Qt.NoButton
            hoverEnabled: false

            onWheel: wheel => {
                const angle = wheel.angleDelta ? wheel.angleDelta.y : 0
                const pixels = wheel.pixelDelta ? wheel.pixelDelta.y : 0
                const rawDelta = angle !== 0 ? angle : pixels * 8
                if (rawDelta === 0) {
                    wheel.accepted = false
                    return
                }
                section.wheelRemainder += rawDelta
                const steps = Math.trunc(section.wheelRemainder / 120)
                if (steps !== 0) {
                    section.wheelRemainder -= steps * 120
                    section.wheelStepped(steps)
                }
                wheel.accepted = true
            }
        }
    }

    Text {
        visible: !card.mon
        anchors.centerIn: parent
        text: "Loading monitor…"
        color: Theme.textMuted
        font.family: Theme.font
        font.pixelSize: 12 * Theme.fontScale
    }

    Column {
        id: body
        visible: card.mon !== null
        anchors { left: parent.left; right: parent.right; top: parent.top; margins: 18 }
        spacing: 22

        // Header
        Row {
            spacing: 12

            Rectangle {
                width: 36
                height: 36
                radius: 11
                color: "#330A84FF"

                Icon {
                    anchors.centerIn: parent
                    name: "monitor"
                    size: 19
                    color: Theme.accent
                }
            }

            Column {
                anchors.verticalCenter: parent.verticalCenter
                spacing: 2

                Text {
                    text: card.mon ? (card.mon.model || card.mon.name) : ""
                    color: Theme.text
                    font.family: Theme.font
                    font.pixelSize: 14 * Theme.fontScale
                    font.weight: Font.DemiBold
                }

                Text {
                    text: card.mon
                        ? card.mon.name + " · " + card.mon.width + "×" + card.mon.height
                            + " · " + card.currentHz + " Hz"
                        : ""
                    color: Theme.textMuted
                    font.family: Theme.font
                    font.pixelSize: 11 * Theme.fontScale
                }
            }
        }

        // Brightness
        Column {
            width: parent.width
            spacing: 8

            Section {
                icon: "sun"
                label: "Brightness"
                value: card.mon && card.mon.brightnessSupported && card.mon.brightness !== null
                    ? card.mon.brightness + "%" : "—"
                wheelStep: 5
                onWheelStepped: steps => {
                    if (card.mon && card.mon.brightnessSupported && card.mon.brightness !== null)
                        MonitorData.setBrightness(card.screenName,
                            card.mon.brightness - steps * section.wheelStep)
                }
            }

            SeekBar {
                width: parent.width
                maximum: 100
                value: card.mon && card.mon.brightness !== null ? card.mon.brightness : 0
                wheelStep: 5
                seekable: card.mon !== null && card.mon.brightnessSupported
                opacity: seekable ? 1 : 0.4
                onMoved: to => MonitorData.setBrightness(card.screenName, to)
                onSeeked: to => MonitorData.setBrightness(card.screenName, to)
            }

            Text {
                visible: card.mon !== null && !card.mon.brightnessSupported
                width: parent.width
                text: card.mon && !card.mon.ddcInstalled
                    ? "Install ddcutil to control brightness."
                    : "No DDC/CI display found for this monitor."
                color: Theme.textMuted
                font.family: Theme.font
                font.pixelSize: 11 * Theme.fontScale
                wrapMode: Text.WordWrap
            }
        }

        // Night light
        Column {
            width: parent.width
            spacing: 10

            Item {
                width: parent.width
                height: 22

                Icon {
                    id: moonIcon
                    anchors { left: parent.left; verticalCenter: parent.verticalCenter }
                    name: "moon"
                    size: 14
                    strokeWidth: 2.2
                    color: card.nl.enabled ? Theme.accent : Theme.textMuted
                }

                Text {
                    anchors { left: moonIcon.right; leftMargin: 8; verticalCenter: parent.verticalCenter }
                    text: "Night light"
                    color: Theme.textMuted
                    font.family: Theme.font
                    font.pixelSize: 11 * Theme.fontScale
                }

                Text {
                    anchors { right: nlToggle.left; rightMargin: 10; verticalCenter: parent.verticalCenter }
                    visible: card.nl.available
                    text: card.nl.statusText || (!card.nl.stateKnown ? "Unknown"
                        : card.nl.enabled ? card.nl.temp + " K" : "Off")
                    color: Theme.text
                    font.family: Theme.font
                    font.pixelSize: 12 * Theme.fontScale
                }

                Toggle {
                    id: nlToggle
                    anchors { right: parent.right; verticalCenter: parent.verticalCenter }
                    visible: card.nl.available
                    on: card.nl.stateKnown && card.nl.enabled
                    enabled: card.nl.canToggle
                    onToggled: value => MonitorData.setNightlight(value, card.nl.temp)
                }

                MouseArea {
                    id: nightLightWheel
                    anchors.fill: parent
                    z: 5
                    enabled: card.nl.available && card.nl.canSetTemp
                    acceptedButtons: Qt.NoButton
                    hoverEnabled: false
                    scrollGestureEnabled: true
                    property real wheelRemainder: 0

                    onWheel: wheel => {
                        const angle = wheel.angleDelta ? wheel.angleDelta.y : 0
                        const pixels = wheel.pixelDelta ? wheel.pixelDelta.y : 0
                        const rawDelta = angle !== 0 ? angle : pixels * 8
                        if (rawDelta === 0) {
                            wheel.accepted = false
                            return
                        }
                        nightLightWheel.wheelRemainder += rawDelta
                        const steps = Math.trunc(nightLightWheel.wheelRemainder / 120)
                        if (steps !== 0) {
                            nightLightWheel.wheelRemainder -= steps * 120
                            MonitorData.setNightlight(card.nl.enabled,
                                card.nl.temp - steps * 250)
                        }
                        wheel.accepted = true
                    }
                }
            }

            // Warm on the left, cool on the right.
            SeekBar {
                visible: card.nl.available && card.nl.canSetTemp
                width: parent.width
                maximum: card.nl.max - card.nl.min
                value: card.nl.temp - card.nl.min
                wheelStep: 250
                seekable: card.nl.enabled && card.nl.canSetTemp
                opacity: seekable ? 1 : 0.4
                onMoved: to => MonitorData.setNightlight(true, card.nl.min + to)
                onSeeked: to => MonitorData.setNightlight(true, card.nl.min + to)
            }

            Text {
                width: parent.width
                text: !card.nl.available
                    ? "Install hyprsunset, wl-gammarelay, wl-gammarelay-rs, hypr-dim, gammastep or wlsunset. GNOME Night Light is also supported."
                    : card.nl.conflict
                        ? "Multiple Night Light providers are active (" + card.nl.backend + "). Stop all but one; QS_NIGHTLIGHT selects the widget backend but does not stop other services."
                        : !card.nl.stateKnown
                            ? "Using " + card.nl.backend + " · live state could not be read. Update the provider or select one backend with QS_NIGHTLIGHT."
                            : card.nl.scheduled
                                ? "Using " + card.nl.backend + " · the switch starts/stops the scheduler; its own schedule decides when the display is warm."
                                : "Using " + card.nl.backend + " · synchronized with its live state."
                color: Theme.textMuted
                font.family: Theme.font
                font.pixelSize: 11 * Theme.fontScale
                wrapMode: Text.WordWrap
            }
        }

        // Night light schedule (own panel, separate from the live controls)
        NightLightSchedule {
            id: schedule
            width: parent.width
            active: card.active
        }

        // Refresh rate
        Column {
            width: parent.width
            spacing: 10

            Section {
                icon: "pulse"
                label: "Refresh rate"
                value: card.currentHz + " Hz"
            }

            Flow {
                width: parent.width
                spacing: 6

                Repeater {
                    model: card.mon ? card.mon.rates : []

                    delegate: Chip {
                        required property var modelData

                        label: modelData.label + " Hz"
                        selected: modelData.current
                        onClicked: MonitorData.setMode(card.screenName, modelData.mode, modelData.hz)
                    }
                }
            }
        }

        // Scale
        Column {
            width: parent.width
            spacing: 10

            Section {
                icon: "scale"
                label: "Scale"
                value: card.mon ? card.trimmed(card.mon.scale) + "×" : ""
            }

            Flow {
                width: parent.width
                spacing: 6

                Repeater {
                    model: card.mon ? card.mon.scales : []

                    delegate: Chip {
                        required property var modelData

                        label: card.trimmed(modelData) + "×"
                        selected: Math.abs(modelData - card.mon.scale) < 0.001
                        onClicked: MonitorData.setScale(card.screenName, modelData)
                    }
                }
            }
        }

        // Text size of the whole system (GTK, Qt and XWayland apps)
        Column {
            width: parent.width
            spacing: 10

            Section {
                icon: "textsize"
                label: "System text size"
                value: card.trimmed(MonitorData.textScale) + "×"
                wheelStep: 0.05
                onWheelStepped: steps =>
                    MonitorData.setTextScale(MonitorData.textScale - steps * section.wheelStep, false)
            }

            // 1× on the left, 2× on the right.
            Item {
                width: parent.width
                height: textScaleSlider.implicitHeight + noticeSlot.height

                SeekBar {
                    id: textScaleSlider
                    anchors { left: parent.left; right: parent.right; top: parent.top }
                    maximum: 1
                    value: MonitorData.textScale - 1
                    wheelStep: 0.05
                    onMoved: to => MonitorData.setTextScale(1 + to, true)
                    onSeeked: to => MonitorData.setTextScale(1 + to, false)
                }

                // The slot expands and clips the message as it slides in,
                // then collapses it smoothly when the ten-second timer ends.
                Item {
                    id: noticeSlot
                    anchors { left: parent.left; right: parent.right; top: textScaleSlider.bottom }
                    height: MonitorData.noticeVisible ? noticeText.implicitHeight + 8 : 0
                    clip: true

                    Behavior on height {
                        NumberAnimation { duration: 220; easing.type: Easing.OutCubic }
                    }
                    Behavior on opacity {
                        NumberAnimation { duration: 180; easing.type: Easing.OutCubic }
                    }
                    opacity: MonitorData.noticeVisible ? 1 : 0

                    Text {
                        id: noticeText
                        width: parent.width
                        height: implicitHeight
                        y: MonitorData.noticeVisible ? 8 : -implicitHeight
                        text: MonitorData.notice
                        color: Theme.textMuted
                        font.family: Theme.font
                        font.pixelSize: 11 * Theme.fontScale
                        wrapMode: Text.WordWrap

                        Behavior on y {
                            NumberAnimation { duration: 220; easing.type: Easing.OutCubic }
                        }
                    }
                }
            }
        }

        Text {
            visible: MonitorData.error !== ""
            width: parent.width
            text: MonitorData.error
            color: Theme.holiday
            font.family: Theme.font
            font.pixelSize: 11 * Theme.fontScale
            wrapMode: Text.WordWrap
        }
    }
}
