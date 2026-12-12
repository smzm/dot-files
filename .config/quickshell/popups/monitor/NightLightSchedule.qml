import QtQuick
import "../../common"

// Daily night light hours: a switch, and when it is on, the start and end
// time. Kept as its own panel so the Night light section above stays about
// the live state (switch + temperature) and this one about when it runs.
//
// Once the times are set, press Done and the pickers fold away, leaving only
// the times in the header; press the times again to edit them.
Rectangle {
    id: panel

    // True while the popup is open; closing it folds the pickers away.
    property bool active: false
    property bool editing: false

    readonly property var sched: MonitorData.schedule
    readonly property var nl: MonitorData.nightlight
    readonly property bool usable: nl.available && nl.canToggle && !nl.conflict
    readonly property bool open: usable && sched.enabled
    readonly property bool showPickers: open && editing

    // 0 = folded, 1 = pickers fully open. This drives the panel's height, so
    // everything below it in the popup slides along with it. The popup frame
    // follows the card height directly while this runs (see PopupHost), and
    // the popup window keeps a fixed size, so nothing is resized per frame.
    property real reveal: showPickers ? 1 : 0
    Behavior on reveal {
        NumberAnimation { id: revealAnim; duration: 240; easing.type: Easing.InOutCubic }
    }
    readonly property bool animating: revealAnim.running
    // Height the panel gains when the pickers are open, and how much of it is
    // still to come; the popup window reserves it up front.
    readonly property real pickersExtra: pickersBox.implicitHeight + 12
    readonly property real reserve: pickersExtra * (1 - reveal)

    implicitHeight: content.implicitHeight + 28
    radius: 14
    color: Theme.surface
    border.width: 1
    border.color: Theme.border
    antialiasing: true

    onActiveChanged: {
        if (!active)
            editing = false
    }

    function save(enabled, start, end) {
        MonitorData.setSchedule(enabled, start, end)
    }

    Column {
        id: content
        anchors { left: parent.left; right: parent.right; top: parent.top; margins: 14 }
        spacing: 0

        // Header: label, times, switch
        Item {
            width: parent.width
            height: 26

            Icon {
                id: clockIcon
                anchors { left: parent.left; verticalCenter: parent.verticalCenter }
                name: "clock"
                size: 14
                strokeWidth: 2.2
                color: panel.open ? Theme.accent : Theme.textMuted
            }

            Text {
                anchors { left: clockIcon.right; leftMargin: 8; verticalCenter: parent.verticalCenter }
                text: "Schedule"
                color: Theme.textMuted
                font.family: Theme.font
                font.pixelSize: 11 * Theme.fontScale
            }

            // The saved times. Press to open or fold the pickers.
            Rectangle {
                id: summary
                anchors { right: scheduleToggle.left; rightMargin: 10; verticalCenter: parent.verticalCenter }
                width: summaryText.implicitWidth + 16
                height: 24
                radius: 8
                antialiasing: true
                color: panel.editing ? "#330A84FF"
                    : summaryMouse.containsMouse && panel.open ? Theme.surfaceHover : "transparent"
                border.width: 1
                border.color: panel.editing ? Theme.accent : "transparent"

                Text {
                    id: summaryText
                    anchors.centerIn: parent
                    text: panel.open ? panel.sched.start + " – " + panel.sched.end : "Off"
                    color: Theme.text
                    font.family: Theme.font
                    font.pixelSize: 12 * Theme.fontScale
                }

                MouseArea {
                    id: summaryMouse
                    anchors.fill: parent
                    enabled: panel.open
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: panel.editing = !panel.editing
                }
            }

            Toggle {
                id: scheduleToggle
                anchors { right: parent.right; verticalCenter: parent.verticalCenter }
                on: panel.open
                enabled: panel.usable
                onToggled: value => {
                    panel.save(value, panel.sched.start, panel.sched.end)
                    // Turning it on opens the pickers so the times can be set.
                    panel.editing = value
                }
            }
        }

        // Start / end pickers. The wrapper's height follows `reveal`, which
        // is what makes the panel expand and shrink smoothly; the content is
        // clipped and fades with it.
        Item {
            id: pickersWrap
            width: parent.width
            height: pickersExtra * panel.reveal
            clip: true

            Column {
                id: pickersBox
                anchors { left: parent.left; right: parent.right; top: parent.top; topMargin: 12 }
                spacing: 12
                opacity: panel.reveal

                Row {
                    width: parent.width
                    spacing: 10

                    TimeField {
                        width: (parent.width - parent.spacing) / 2
                        label: "Turn on at"
                        time: panel.sched.start
                        onEdited: value => panel.save(true, value, panel.sched.end)
                    }

                    TimeField {
                        width: (parent.width - parent.spacing) / 2
                        label: "Turn off at"
                        time: panel.sched.end
                        onEdited: value => panel.save(true, panel.sched.start, value)
                    }
                }

                Item {
                    width: parent.width
                    height: doneChip.implicitHeight

                    Text {
                        anchors { left: parent.left; right: doneChip.left; rightMargin: 10; verticalCenter: parent.verticalCenter }
                        text: "Every day. Scroll the numbers or hold an arrow."
                        color: Theme.textMuted
                        font.family: Theme.font
                        font.pixelSize: 11 * Theme.fontScale
                        elide: Text.ElideRight
                    }

                    Chip {
                        id: doneChip
                        anchors { right: parent.right; verticalCenter: parent.verticalCenter }
                        label: "Done"
                        icon: "check"
                        selected: true
                        onClicked: panel.editing = false
                    }
                }
            }
        }

        Text {
            visible: !panel.usable
            width: parent.width
            topPadding: 12
            text: panel.nl.conflict
                ? "Stop the extra Night Light providers to use a schedule."
                : "A schedule needs a Night Light provider the widget can switch."
            color: Theme.textMuted
            font.family: Theme.font
            font.pixelSize: 11 * Theme.fontScale
            wrapMode: Text.WordWrap
        }
    }
}
