import Quickshell
import Quickshell.Wayland
import QtQuick
import ".."

// The one popup window shared by the weather pill, the clock (its date
// opens the calendar, its time the world clock), the media icon and the
// monitor icon. The monitor card is not centred: it
// opens at the right, under its icon.
// The Bluetooth card hangs from the right edge the same way.
//
// Weather and calendar used to be two separate windows, each with its own
// hide timer, so moving the mouse from one trigger to the other left both
// on screen at once. Now there is a single window that swaps its content:
// whichever trigger is hovered sets `target`, and the cards cross-fade
// inside the same frame. Two popups can never overlap.
//
// The window itself never changes size while switching (resizing a layer
// surface is what made the switch jump). It is as tall as the taller card,
// and only the frame inside it animates between the two heights. The
// transparent remainder is excluded from input with `mask`, so it neither
// counts as hover nor blocks clicks on windows underneath.
PanelWindow {
    id: root

    // "weather", "calendar", "clock", "media", "monitor", "bluetooth", or "" to close.
    property string target: ""

    // Last non-empty target, so the card keeps showing while fading out.
    property string shown: "weather"

    readonly property bool open: target !== ""
    readonly property alias hovered: hover.hovered
    // Bluetooth's device context menu is a separate native PopupWindow, so
    // hovering it does not count as hovering this window. Keep the shared
    // popup alive for as long as that menu is open.
    readonly property bool bluetoothMenuOpen:
        bluetoothShown && bluetoothCard.contextDevice !== null
    // The pinned player stays on screen after the pointer leaves. It dims
    // rather than closing, and becomes fully visible again on hover.
    property bool triggerHovered: false
    readonly property bool playerHighlighted: hovered || triggerHovered

    readonly property int cardWidth: 448
    readonly property int monitorWidth: 340
    readonly property int bluetoothWidth: 340
    readonly property bool monitorShown: shown === "monitor"
    readonly property bool bluetoothShown: shown === "bluetooth"
    // The cards that hang from the right edge, under their bar icon.
    readonly property bool railShown: monitorShown || bluetoothShown
    readonly property int frameWidth: monitorShown ? monitorWidth
        : bluetoothShown ? bluetoothWidth : cardWidth

    // Distance from the right screen edge to the middle of each icon.
    property real monitorAnchor: 0
    property real bluetoothAnchor: 0

    readonly property real frameHeight: Math.ceil(
        shown === "calendar" ? calendar.implicitHeight
        : shown === "clock" ? worldClock.implicitHeight
        : shown === "media" ? media.implicitHeight
        : shown === "monitor" ? monitorCard.implicitHeight
        : shown === "bluetooth" ? bluetoothCard.implicitHeight
        : weather.implicitHeight)

    onTargetChanged: {
        if (target === "")
            return

        // Opening the calendar always starts on the current month, and the
        // world clock on its list of cities.
        if (target === "calendar")
            calendar.resetMonth()
        // The world clock resets through activeChanged. Its active state is
        // held through the popup fade-out, so a quick re-entry during that
        // fade keeps the preview until the popup has fully closed.
        else if (target === "weather")
            weather.reset()
        else if (target === "media")
            media.reset()
        else if (target === "monitor")
            monitorCard.reset()
        else if (target === "bluetooth")
            bluetoothCard.reset()

        shown = target
    }

    // Horizontally centred just below the bar, like the weather card was.
    // The monitor and Bluetooth cards instead hang from the right edge,
    // centred under their icon but never closer to the edge than the bar's
    // own margin.
    anchors.top: true
    anchors.right: railShown
    margins.top: 6
    margins.right: Math.max(12,
        (bluetoothShown ? bluetoothAnchor : monitorAnchor) - frameWidth / 2)
    exclusionMode: ExclusionMode.Normal

    implicitWidth: frameWidth
    implicitHeight: Math.ceil(Math.max(weather.implicitHeight,
        calendar.implicitHeight, worldClock.implicitHeight,
        media.implicitHeight, monitorCard.windowHeight,
        bluetoothCard.implicitHeight))

    color: "transparent"

    // Only the frame takes input; the rest of the window is click-through.
    mask: Region { item: frame }

    // Stay mapped until the fade-out has finished.
    visible: open || frame.opacity > 0.01

    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.namespace: "quickshell-popup"

    // The city pickers (world clock, weather) have a search box, which needs
    // keyboard focus. On demand means the popup only takes it when clicked,
    // never on hover.
    WlrLayershell.keyboardFocus: open && (worldClock.editing >= 0 || weather.choosing || media.searching)
        ? WlrKeyboardFocus.OnDemand
        : WlrKeyboardFocus.None

    SystemClock {
        id: dayClock
        precision: SystemClock.Minutes
    }

    // The visible popup: background, border and whichever card is showing.
    Item {
        id: frame

        width: root.frameWidth
        height: root.frameHeight
        clip: true

        opacity: root.open
            ? (MediaData.popupPinned && !root.playerHighlighted
                ? MediaData.popupOpacity / 100 : 1)
            : 0

        Behavior on opacity {
            NumberAnimation { duration: 240; easing.type: Easing.OutCubic }
        }

        // Follow the active card's height smoothly, but snap while the popup
        // is still fading in so it never grows out of a stale size.
        Behavior on height {
            enabled: root.open && frame.opacity > 0.99
                && !(root.shown === "monitor" && monitorCard.animating)
            NumberAnimation { duration: 220; easing.type: Easing.OutCubic }
        }

        HoverHandler { id: hover }

        Rectangle {
            anchors.fill: parent
            radius: 18
            color: Theme.bg
        }

        WeatherCard {
            id: weather
            width: parent.width

            // The frame draws the background and border.
            color: "transparent"
            border.width: 0

            active: root.open && root.shown === "weather"
            opacity: root.shown === "weather" ? 1 : 0
            visible: opacity > 0.01

            Behavior on opacity {
                NumberAnimation { duration: 180; easing.type: Easing.InOutQuad }
            }
        }

        CalendarCard {
            id: calendar
            width: parent.width
            today: dayClock.date

            color: "transparent"
            border.width: 0

            active: root.open && root.shown === "calendar"
            opacity: root.shown === "calendar" ? 1 : 0
            visible: opacity > 0.01

            Behavior on opacity {
                NumberAnimation { duration: 180; easing.type: Easing.InOutQuad }
            }
        }

        WorldClockCard {
            id: worldClock
            width: parent.width
            today: dayClock.date
            color: "transparent"
            border.width: 0

            // Keep the clock active until the shared popup has finished
            // fading out. This defers preview reset until it is no longer
            // visible, and preserves it if the pointer re-enters mid-fade.
            active: root.shown === "clock" && (root.open || frame.opacity > 0.01)
            opacity: root.shown === "clock" ? 1 : 0
            visible: opacity > 0.01

            Behavior on opacity {
                NumberAnimation { duration: 180; easing.type: Easing.InOutQuad }
            }
        }

        MediaCard {
            id: media
            width: parent.width
            screenName: root.screen ? root.screen.name : ""

            color: "transparent"
            border.width: 0

            active: root.open && root.shown === "media"
            opacity: root.shown === "media" ? 1 : 0
            visible: opacity > 0.01

            Behavior on opacity {
                NumberAnimation { duration: 180; easing.type: Easing.InOutQuad }
            }
        }

        MonitorCard {
            id: monitorCard
            width: parent.width
            screenName: root.screen ? root.screen.name : ""

            color: "transparent"
            border.width: 0

            active: root.open && root.shown === "monitor"
            opacity: root.shown === "monitor" ? 1 : 0
            visible: opacity > 0.01

            Behavior on opacity {
                NumberAnimation { duration: 180; easing.type: Easing.InOutQuad }
            }
        }

        BluetoothCard {
            id: bluetoothCard
            width: parent.width

            color: "transparent"
            border.width: 0

            active: root.open && root.shown === "bluetooth"
            opacity: root.shown === "bluetooth" ? 1 : 0
            visible: opacity > 0.01

            Behavior on opacity {
                NumberAnimation { duration: 180; easing.type: Easing.InOutQuad }
            }
        }

        // Border on top, so content never covers it.
        Rectangle {
            anchors.fill: parent
            radius: 18
            color: "transparent"
            border.width: 1
            border.color: Theme.border
        }
    }
}
