import Quickshell
import Quickshell.Wayland
import QtQuick
import ".."

// Hosts the scheduler's notification card. One per screen, like the reminder
// toast, but placed straight under this screen's scheduler icon: the card
// grows out of the icon and goes back into it.
//
// The window never changes size or place while a card is open. Only the card
// inside it animates; everything else in the window is excluded from input
// by the mask, so the transparent corners never catch a click.
PanelWindow {
    id: root

    required property var modelData

    // The scheduler button of this screen's bar (see BarState).
    readonly property var button: BarState.schedulerFor(modelData.name)
    readonly property real windowWidth: 392
    // Centre of the icon on the screen, and the line just under it.
    readonly property real iconX: button ? button.x + button.width / 2 : modelData.width / 2
    readonly property real iconBottom: button ? button.y + button.height : 32

    // Keep the window on the screen; the card follows the icon inside it.
    readonly property real windowX: Math.max(0, Math.min(modelData.width - windowWidth,
        Math.round(iconX - windowWidth / 2)))

    screen: modelData
    anchors {
        top: true
        left: true
    }
    margins {
        top: Math.round(iconBottom) + 2
        left: windowX
    }
    implicitWidth: windowWidth
    // Tall enough for the longest card (two-line title) resting below its
    // fall; fixed on purpose.
    implicitHeight: 250

    color: "transparent"
    exclusionMode: ExclusionMode.Ignore
    visible: SchedulerAlertData.current !== null || card.busy
    mask: Region { item: card.bodyItem }

    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.namespace: "quickshell-scheduler-alert"
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.None

    SchedulerAlertCard {
        id: card

        anchors.fill: parent
        originX: root.iconX - root.windowX
        active: SchedulerAlertData.current !== null
        alert: SchedulerAlertData.current
        waiting: SchedulerAlertData.waiting

        onDismissed: if (SchedulerAlertData.current)
            SchedulerAlertData.dismiss(SchedulerAlertData.current.key)
        onSnoozed: SchedulerAlertData.snooze(SchedulerAlertData.current, 5)
        onFinished: SchedulerAlertData.finish(SchedulerAlertData.current)

        // While a pointer is on the card the clock stands still.
        onHoveredChanged: SchedulerAlertData.hold(hovered)
    }
}
