import QtQuick
import ".."

// A fold-out strip of small tools, left of the weather pill. The round
// "<" button at its right end is a toggle: click it and the tools slide out
// of it to the left, click again and they slide back in.
//
// Tools: a reminder button and a bell. Hovering either one asks the bar to
// show its popup (the popup itself lives in the shared PopupHost). Clicking
// the bell still switches notifications between normal and silent.
//
// One value, `progress`, drives everything (the tools' slide, their fade, the
// arrow's turn), so all parts move in perfect sync. Each tool is clipped by
// the toggle's edge and travels out of it, with a small delay between the
// tools, so they appear to come from underneath the "<" button.
Item {
    id: root

    property bool open: false
    // True while the reminder popup is showing, so its button stays lit.
    property bool reminderActive: false

    // Hover state of each tool; the bar turns these into popups.
    readonly property bool reminderHovered: reminderBtn.hovered
    readonly property bool notifyHovered: notifyBtn.hovered
    // Left-click opens the reminder popup; right-click pins either popup.
    // The notification bell keeps its direct DND toggle on left-click.
    signal reminderClicked()
    signal notifyClicked()
    signal reminderRightClicked()
    signal notifyRightClicked()

    // Each tool gets its own anchor, including its current slide position
    // while the fold-out strip is animating.
    readonly property real reminderCenterX: root.x + reveal.x + toolRow.x
        + reminderSlot.x + reminderSlot.width / 2 + reminderSlot.slideX
    readonly property real notifyCenterX: root.x + reveal.x + toolRow.x
        + notifySlot.x + notifySlot.width / 2 + notifySlot.slideX

    // 0 = folded away, 1 = fully out.
    property real progress: open ? 1 : 0

    Behavior on progress {
        NumberAnimation {
            duration: root.open ? 360 : 240
            easing.type: root.open ? Easing.OutCubic : Easing.InOutCubic
        }
    }

    readonly property int gap: 8
    readonly property real toolsWidth: toolRow.implicitWidth + gap

    implicitHeight: 26
    implicitWidth: toggle.width + toolsWidth * progress

    onOpenChanged: {
        if (open)
            NotifyData.refresh()
    }

    // Progress of one tool. `order` 0 is the tool nearest the toggle; the
    // others start a little later, so they leave one after the other.
    readonly property real stagger: 0.22
    function toolProgress(order) {
        const total = 1 + stagger * (toolRow.children.length - 1)
        return Math.max(0, Math.min(1, progress * total - stagger * order))
    }

    // A round 26 px button with one icon. The strip's tools all use it.
    component ToolButton: Rectangle {
        id: tool

        property string icon: ""
        property color iconColor: Theme.text
        // A soft tint behind the icon for a tool that is switched on.
        property bool lit: false
        property color litColor: "#330A84FF"
        // Shows a small dot in the corner.
        property bool badge: false
        property bool usable: true
        // Tools only react while the strip is open (not while it folds away).
        property bool interactive: true

        readonly property bool hovered: toolMouse.containsMouse
        // The owner assigns the primary and secondary actions for each tool.
        signal clicked()
        signal secondaryClicked()

        width: 26
        height: 26
        radius: 13
        opacity: usable ? 1 : 0.4
        scale: (toolMouse.pressed && usable) ? 0.94 : 1
        color: lit ? litColor : (hovered && usable) ? Theme.surfaceHover : Theme.surface

        Behavior on color { ColorAnimation { duration: 110 } }
        Behavior on scale { NumberAnimation { duration: 90 } }
        Behavior on opacity { NumberAnimation { duration: 160 } }

        Icon {
            anchors.centerIn: parent
            name: tool.icon
            size: 14
            strokeWidth: 2.1
            color: tool.iconColor

            Behavior on color { ColorAnimation { duration: 140 } }
        }

        Rectangle {
            visible: tool.badge
            width: 7
            height: 7
            radius: 3.5
            color: Theme.accent
            border.width: 1.5
            border.color: Theme.bg
            anchors { right: parent.right; top: parent.top; rightMargin: 1; topMargin: 1 }
        }

        MouseArea {
            id: toolMouse
            anchors.fill: parent
            enabled: tool.interactive
            hoverEnabled: true
            // Not usable still shows the hand: the hover card explains why.
            cursorShape: Qt.PointingHandCursor
            acceptedButtons: Qt.LeftButton | Qt.RightButton
            onClicked: mouse => {
                if (mouse.button === Qt.RightButton) {
                    if (tool.usable)
                        tool.secondaryClicked()
                } else {
                    tool.clicked()
                }
            }
        }
    }

    // Wraps a tool so the slide, fade and grow animation never touches the
    // tool's own opacity and scale (which show its disabled and pressed state).
    component Slot: Item {
        id: slot

        property int order: 0
        default property alias content: holder.data
        readonly property real p: root.toolProgress(order)
        readonly property real slideX:
            (reveal.width - toolRow.x - slot.x) * (1 - slot.p)

        width: 26
        height: 26
        opacity: Math.min(1, p * 1.5)
        scale: 0.72 + 0.28 * p

        // Travel from the clip edge (under the toggle) to the final place.
        transform: Translate {
            x: slot.slideX
        }

        Item {
            id: holder
            anchors.fill: parent
        }
    }

    // The window the tools slide through. Its right edge is the toggle's left
    // edge and it clips whatever is still "inside" the toggle.
    Item {
        id: reveal

        anchors { right: toggle.left; verticalCenter: parent.verticalCenter }
        width: root.toolsWidth
        height: parent.height
        clip: true
        visible: root.progress > 0.001

        Row {
            id: toolRow

            anchors { right: parent.right; rightMargin: root.gap; verticalCenter: parent.verticalCenter }
            spacing: 6

            Slot {
                id: reminderSlot
                order: 1

                ToolButton {
                    id: reminderBtn

                    icon: "timer"
                    interactive: root.open
                    lit: root.reminderActive
                    badge: ReminderData.upcoming.length > 0 || ReminderData.fired.length > 0
                    iconColor: root.reminderActive ? Theme.accent : Theme.text
                    onClicked: root.reminderClicked()
                    onSecondaryClicked: root.reminderRightClicked()
                }
            }

            Slot {
                id: notifySlot
                order: 0

                ToolButton {
                    id: notifyBtn

                    icon: NotifyData.silent ? "belloff" : "bell"
                    interactive: root.open
                    lit: NotifyData.silent
                    litColor: "#33FFD60A"
                    iconColor: NotifyData.silent ? Theme.warning : Theme.text
                    usable: NotifyData.available
                    // Keep the quick DND toggle on left-click; right-click pins
                    // the notification popup, like every other popup trigger.
                    onClicked: root.notifyClicked()
                    onSecondaryClicked: root.notifyRightClicked()
                }
            }
        }
    }

    // The toggle. The arrow turns around together with the tools.
    Rectangle {
        id: toggle

        anchors { right: parent.right; verticalCenter: parent.verticalCenter }
        width: 26
        height: 26
        radius: 13
        color: toggleMouse.containsMouse ? Theme.surfaceHover : Theme.surface
        scale: toggleMouse.pressed ? 0.94 : 1

        Behavior on color { ColorAnimation { duration: 110 } }
        Behavior on scale { NumberAnimation { duration: 90 } }

        Icon {
            anchors.centerIn: parent
            name: "chevronleft"
            size: 14
            strokeWidth: 2.4
            color: root.open || toggleMouse.containsMouse ? Theme.text : Theme.textMuted
            rotation: 180 * root.progress

            Behavior on color { ColorAnimation { duration: 140 } }
        }

        MouseArea {
            id: toggleMouse
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: root.open = !root.open
        }
    }
}
