import Quickshell
import Quickshell.Wayland
import QtQuick
import "../../common"

// Hosts the scheduler's notification card. One per screen, like the reminder
// toast, placed against this screen's scheduler icon so the card grows away
// from the bar and returns into the icon from either dock edge.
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
    // Centre of the icon and the bar-local edge from which the card grows.
    readonly property real iconX: button ? button.x + button.shiftX + button.width / 2 : modelData.width / 2
    readonly property real iconTop: button ? button.y : 6
    readonly property real iconBottom: button ? button.y + button.height : Theme.barHeight - 6
    readonly property real edgeMargin: BarState.bottomDocked
        ? Theme.barHeight - iconTop + 2 : iconBottom + 2

    // Keep the window on the screen; the card follows the icon inside it.
    readonly property real windowX: Math.max(0, Math.min(modelData.width - windowWidth,
        Math.round(iconX - windowWidth / 2)))

    screen: modelData
    anchors {
        top: !BarState.bottomDocked
        bottom: BarState.bottomDocked
        left: true
    }
    margins {
        top: BarState.bottomDocked ? 0 : Math.round(edgeMargin)
        bottom: BarState.bottomDocked ? Math.round(edgeMargin) : 0
        left: windowX
    }
    implicitWidth: windowWidth
    // Tall enough for the longest card (two-line title) resting beyond its
    // small edge-relative fall; fixed on purpose.
    implicitHeight: 250

    color: "transparent"
    exclusionMode: ExclusionMode.Ignore
    visible: BarState.showScheduler && (SchedulerAlertData.current !== null || card.busy)
    mask: Region { item: card.bodyItem }

    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.namespace: "quickshell-scheduler-alert"
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.None

    SchedulerAlertCard {
        id: card

        anchors.fill: parent
        originX: root.iconX - root.windowX
        bottomDocked: BarState.bottomDocked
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
