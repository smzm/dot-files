import QtQuick
import "../../common"

// A 24-hour time picker made of two spinners (hours, minutes). Click the
// arrows, hold them to repeat, or scroll over a number. It only reports
// changes; the owner decides whether to accept them.
Column {
    id: field

    property string label: ""
    property string time: "00:00"
    property int minuteStep: 5

    // Emitted with the new "HH:MM" value.
    signal edited(string value)

    readonly property int hours: Number(time.split(":")[0])
    readonly property int minutes: Number(time.split(":")[1])

    spacing: 6

    function pad(n) {
        return (n < 10 ? "0" : "") + n
    }

    function stepHours(delta) {
        field.edited(pad((hours + delta + 24) % 24) + ":" + pad(minutes))
    }

    function stepMinutes(delta) {
        const m = (Math.round(minutes / minuteStep) * minuteStep + delta * minuteStep + 60) % 60
        field.edited(pad(hours) + ":" + pad(m))
    }

    // A small arrow button. Hold it to repeat: slow first step, then faster.
    component Arrow: Item {
        id: arrow

        property string glyph: ""
        property int direction: 1

        signal step(int delta)

        height: 18

        Text {
            anchors.centerIn: parent
            text: arrow.glyph
            color: arrowMouse.containsMouse ? Theme.text : Theme.textMuted
            font.family: Theme.font
            font.pixelSize: 11 * Theme.fontScale
        }

        Timer {
            id: repeat
            interval: 380
            repeat: true
            onTriggered: {
                interval = 80
                arrow.step(arrow.direction)
            }
        }

        MouseArea {
            id: arrowMouse
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onPressed: {
                arrow.step(arrow.direction)
                repeat.interval = 380
                repeat.restart()
            }
            onReleased: repeat.stop()
            onCanceled: repeat.stop()
            onExited: repeat.stop()
        }
    }

    // One number with an arrow above and below.
    component Spinner: Item {
        id: spin

        property string value: ""
        signal step(int delta)

        implicitWidth: 40
        implicitHeight: 62

        Column {
            anchors.centerIn: parent
            spacing: 0

            Arrow { glyph: "▲"; direction: 1; width: spin.width; onStep: d => spin.step(d) }

            Text {
                width: spin.width
                height: 26
                horizontalAlignment: Text.AlignHCenter
                verticalAlignment: Text.AlignVCenter
                text: spin.value
                color: Theme.text
                font.family: Theme.font
                font.pixelSize: 17 * Theme.fontScale
                font.weight: Font.Medium
            }

            Arrow { glyph: "▼"; direction: -1; width: spin.width; onStep: d => spin.step(d) }
        }

        MouseArea {
            anchors.fill: parent
            acceptedButtons: Qt.NoButton
            onWheel: wheel => {
                spin.step(wheel.angleDelta.y > 0 ? 1 : -1)
                wheel.accepted = true
            }
        }
    }

    Text {
        text: field.label
        color: Theme.textMuted
        font.family: Theme.font
        font.pixelSize: 11 * Theme.fontScale
    }

    Rectangle {
        width: parent.width
        height: 70
        radius: 12
        color: Theme.bg

        Row {
            anchors.centerIn: parent
            spacing: 2

            Spinner {
                value: field.pad(field.hours)
                onStep: delta => field.stepHours(delta)
            }

            Text {
                anchors.verticalCenter: parent.verticalCenter
                text: ":"
                color: Theme.textMuted
                font.family: Theme.font
                font.pixelSize: 17 * Theme.fontScale
            }

            Spinner {
                value: field.pad(field.minutes)
                onStep: delta => field.stepMinutes(delta)
            }
        }
    }
}
