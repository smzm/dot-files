import QtQuick
import "../common"
import "../popups/feeds"
import "../popups/flashcards"
import "../popups/notifications"
import "../popups/reminders"

// A fold-out strip of small tools, left of the weather pill. The round
// "<" button at its right end is a toggle: click it and the tools slide out
// of it to the left, click again and they slide back in.
//
// Tools: the feed reader, the flashcards, a reminder button, the notepad and a bell. Hovering
// one asks the bar to show its popup (the popup itself lives in the shared
// PopupHost). Clicking the bell still switches notifications between normal
// and silent.
//
// One value, `progress`, drives everything (the tools' slide, their fade, the
// arrow's turn), so all parts move in perfect sync. Each tool is clipped by
// the toggle's edge and travels out of it, with a small delay between the
// tools, so they appear to come from underneath the "<" button.
Item {
    id: root

    // Set to a tool's name to show just that tool, without the "<" button:
    // that is a tool which was moved out of the group.
    property string single: ""
    readonly property bool open: single !== "" || BarState.toolsOpen
    property bool showReminder: true
    property bool showNotes: true
    property bool showFeeds: true
    property bool showFlashcards: true
    property bool showNotifications: true
    function enabledTool(name) {
        return name === "reminder" ? showReminder : name === "notes" ? showNotes
            : name === "feeds" ? showFeeds : name === "flashcards" ? showFlashcards
            : showNotifications
    }
    // The tools shown here, left to right.
    readonly property var tools: single !== "" ? (enabledTool(single) ? [single] : [])
        : BarState.orderedTools.filter(t => enabledTool(t) && BarState.toolsOut.indexOf(t) < 0)
    readonly property int visibleToolCount: tools.length
    // Where the strip of tools starts, in this item's coordinates.
    readonly property real stripLeft: reveal.x + toolRow.x
    readonly property bool anyToolEnabled: visibleToolCount > 0
    // True while the reminder popup is showing, so its button stays lit.
    property bool reminderActive: false

    // Hover state of each tool; the bar turns these into popups.
    readonly property bool reminderHovered: reminderBtn.hovered
    readonly property bool notifyHovered: notifyBtn.hovered
    readonly property bool notesHovered: notesBtn.hovered
    readonly property bool feedsHovered: feedsBtn.hovered
    readonly property bool flashcardsHovered: flashcardsBtn.hovered
    // True while the flashcards popup is showing, so its button stays lit.
    property bool flashcardsActive: false
    // True while the feed reader popup is showing, so its button stays lit.
    property bool feedsActive: false
    // True while the notepad popup is showing, so its button stays lit.
    property bool notesActive: false
    // Left-click opens the reminder popup; right-click pins either popup.
    // The notification bell keeps its direct DND toggle on left-click.
    signal reminderClicked()
    signal notifyClicked()
    signal reminderRightClicked()
    signal notesClicked()
    signal notesRightClicked()
    signal notifyRightClicked()
    signal feedsClicked()
    signal feedsRightClicked()
    signal flashcardsClicked()
    signal flashcardsRightClicked()

    // Each tool gets its own anchor, including its current slide position
    // while the fold-out strip is animating.
    readonly property real reminderCenterX: root.x + reveal.x + toolRow.x
        + reminderSlot.x + reminderSlot.width / 2 + reminderSlot.slideX
    readonly property real notifyCenterX: root.x + reveal.x + toolRow.x
        + notifySlot.x + notifySlot.width / 2 + notifySlot.slideX

    readonly property real notesCenterX: root.x + reveal.x + toolRow.x
        + notesSlot.x + notesSlot.width / 2 + notesSlot.slideX

    readonly property real feedsCenterX: root.x + reveal.x + toolRow.x
        + feedsSlot.x + feedsSlot.width / 2 + feedsSlot.slideX

    readonly property real flashcardsCenterX: root.x + reveal.x + toolRow.x
        + flashcardsSlot.x + flashcardsSlot.width / 2 + flashcardsSlot.slideX

    // 0 = folded away, 1 = fully out.
    property real progress: open ? 1 : 0

    // `progress` is a plain linear clock. The shaping happens per tool (see
    // toolProgress), so the tools can leave one after the other instead of
    // sharing one eased curve that makes them look simultaneous.
    Behavior on progress {
        NumberAnimation {
            duration: root.open ? 360 : 240
            easing.type: Easing.Linear
        }
    }

    // Soft in and out, symmetric so reversing mid-way never jumps.
    function ease(t) {
        return 0.5 - 0.5 * Math.cos(Math.PI * Math.max(0, Math.min(1, t)))
    }

    readonly property int gap: 8
    readonly property real toolsWidth: toolRow.implicitWidth + (single !== "" ? 0 : gap)

    implicitHeight: 26
    implicitWidth: single !== "" ? (tools.length ? 26 : 0)
        : toggle.width + toolsWidth * ease(progress)

    onOpenChanged: {
        if (open)
            NotifyData.refresh()
    }

    // Progress of one tool. `order` 0 is the tool nearest the toggle; the
    // others start a little later, so they leave one after the other.
    // Each tool runs for most of the animation and starts a little after the
    // previous one, nearest the "<" first, at the original overall speed.
    readonly property real stagger: 0.3
    function toolProgress(order) {
        if (visibleToolCount <= 0)
            return 0
        const total = 1 + stagger * (visibleToolCount - 1)
        return ease(Math.max(0, Math.min(1, progress * total - stagger * order)))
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
            anchors.right: parent.right
            anchors.rightMargin: 1
            y: BarState.bottomDocked ? parent.height - height - 1 : 1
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

        // Nearest the "<" leaves first.
        readonly property int order: Math.max(0, root.tools.length - 1 - place)
        property string name: ""
        default property alias content: holder.data
        readonly property int place: root.tools.indexOf(name)
        readonly property real p: root.toolProgress(order)
        readonly property real slideX:
            (reveal.width - toolRow.x - slot.x) * (1 - slot.p)

        visible: place >= 0
        x: Math.max(0, place) * 32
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

        x: root.single !== "" ? 0 : toggle.x - width
        anchors.verticalCenter: parent.verticalCenter
        width: root.toolsWidth
        height: parent.height
        clip: true
        visible: root.progress > 0.001

        // Placed by hand rather than in a Row, so the order can be changed.
        Item {
            id: toolRow

            implicitWidth: root.tools.length ? root.tools.length * 32 - 6 : 0
            width: implicitWidth
            height: 26
            anchors { right: parent.right; rightMargin: root.single !== "" ? 0 : root.gap; verticalCenter: parent.verticalCenter }

            Slot {
                id: feedsSlot
                name: "feeds"

                ToolButton {
                    id: feedsBtn

                    icon: "rss"
                    interactive: root.open
                    lit: root.feedsActive
                    badge: FeedData.unread > 0
                    iconColor: root.feedsActive ? Theme.accent : Theme.text
                    onClicked: root.feedsClicked()
                    onSecondaryClicked: root.feedsRightClicked()
                }
            }

            Slot {
                id: flashcardsSlot
                name: "flashcards"

                ToolButton {
                    id: flashcardsBtn

                    icon: "cards"
                    interactive: root.open
                    lit: root.flashcardsActive
                    badge: FlashData.connected && FlashData.due > 0
                    iconColor: root.flashcardsActive ? Theme.accent : Theme.text
                    onClicked: root.flashcardsClicked()
                    onSecondaryClicked: root.flashcardsRightClicked()
                }
            }

            Slot {
                id: reminderSlot
                name: "reminder"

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
                id: notesSlot
                name: "notes"

                ToolButton {
                    id: notesBtn

                    icon: "edit"
                    interactive: root.open
                    lit: root.notesActive
                    iconColor: root.notesActive ? Theme.accent : Theme.text
                    onClicked: root.notesClicked()
                    onSecondaryClicked: root.notesRightClicked()
                }
            }

            Slot {
                id: notifySlot
                name: "notification"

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

        visible: root.single === ""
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
            rotation: 180 * root.ease(root.progress)

            Behavior on color { ColorAnimation { duration: 140 } }
        }

        MouseArea {
            id: toggleMouse
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: BarState.toolsOpen = !BarState.toolsOpen
        }
    }
}
