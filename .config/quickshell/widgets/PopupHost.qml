import Quickshell
import Quickshell.Wayland
import QtQuick
import ".."

// One shared popup surface for all bar cards. Each trigger supplies its own
// screen-relative anchor, including the two separate clock hit zones and the
// two fold-out utility buttons.
//
// The target card cross-fades inside one persistent frame. Position, width,
// and height retarget together from the frame's current geometry, so moving
// between distant triggers still feels like one continuous popup.
//
// The host surface keeps a stable screen-sized footprint. Only the inner
// frame changes geometry, and the transparent remainder is excluded from
// input with `mask`, so it neither counts as hover nor blocks clicks below.
PanelWindow {
    id: root

    // "weather", "calendar", "clock", "media", "monitor", "system",
    // "bluetooth", "power", "reminder", "notification", or "" to close.
    property string target: ""

    // Last non-empty target, so the card keeps showing while fading out.
    property string shown: "weather"

    readonly property bool open: target !== ""
    readonly property alias hovered: hover.hovered
    // The reminder card is being typed into: keep the popup open even if the
    // pointer has left it.
    readonly property bool holdOpen: open && (shown === "reminder" && reminderCard.typing
        || shown === "network" && networkCard.typing)
    // Bluetooth's device context menu is a separate native PopupWindow, so
    // hovering it does not count as hovering this window. Keep the shared
    // popup alive for as long as that menu is open.
    readonly property bool bluetoothMenuOpen:
        shown === "bluetooth" && bluetoothCard.contextDevice !== null
    // The pinned player stays on screen after the pointer leaves. It dims
    // rather than closing, and becomes fully visible again on hover.
    property bool triggerHovered: false
    readonly property bool playerHighlighted: hovered || triggerHovered

    readonly property int cardWidth: 448
    readonly property int networkWidth: 400
    readonly property int monitorWidth: 340
    readonly property int systemWidth: 360
    readonly property int bluetoothWidth: 340
    readonly property int powerWidth: 392
    readonly property int utilityWidth: 340

    // Every popup has its own horizontal anchor, expressed as an X coordinate
    // in the screen-sized host window. Anchors are supplied by Bar.qml from
    // the actual center of each trigger, including the individual clock and
    // fold-out tool hit targets.
    property real weatherAnchorX: 0
    property real calendarAnchorX: 0
    property real clockAnchorX: 0
    property real mediaAnchorX: 0
    property real reminderAnchorX: 0
    property real notificationAnchorX: 0
    property real monitorAnchorX: 0
    property real systemAnchorX: 0
    property real bluetoothAnchorX: 0
    property real powerAnchorX: 0
    property real networkAnchorX: 0

    readonly property int frameWidth: widthOf(shown)

    function widthOf(name) {
        return name === "network" ? networkWidth
            : name === "monitor" ? monitorWidth
            : name === "system" ? systemWidth
            : name === "bluetooth" ? bluetoothWidth
            : name === "power" ? powerWidth
            : name === "reminder" || name === "notification" ? utilityWidth
            : cardWidth
    }

    function anchorXOf(name) {
        return name === "network" ? networkAnchorX
            : name === "weather" ? weatherAnchorX
            : name === "calendar" ? calendarAnchorX
            : name === "clock" ? clockAnchorX
            : name === "media" ? mediaAnchorX
            : name === "reminder" ? reminderAnchorX
            : name === "notification" ? notificationAnchorX
            : name === "monitor" ? monitorAnchorX
            : name === "system" ? systemAnchorX
            : name === "bluetooth" ? bluetoothAnchorX
            : name === "power" ? powerAnchorX
            : weatherAnchorX
    }

    readonly property real safeScreenWidth: screen ? screen.width : 1920
    readonly property real frameX: Math.max(12, Math.min(
        anchorXOf(shown) - frameWidth / 2,
        Math.max(12, safeScreenWidth - frameWidth - 12)))

    readonly property real frameHeight: Math.ceil(
        shown === "network" ? networkCard.implicitHeight
        : shown === "calendar" ? calendar.implicitHeight
        : shown === "clock" ? worldClock.implicitHeight
        : shown === "media" ? media.implicitHeight
        : shown === "monitor" ? monitorCard.implicitHeight
        : shown === "system" ? systemCard.implicitHeight
        : shown === "bluetooth" ? bluetoothCard.implicitHeight
        : shown === "power" ? powerCard.implicitHeight
        : shown === "reminder" ? reminderCard.implicitHeight
        : shown === "notification" ? notificationCard.implicitHeight
        : weather.implicitHeight)

    // A single shared frame handles every transition. Updating `shown`
    // retargets its position, width, and height from their current values;
    // no popup group or directional entrance is involved.
    onTargetChanged: {
        if (target === "")
            return
        present(target)
    }

    // Swap the content inside the persistent popup surface. The shared frame
    // itself performs all movement and resizing; cards never slide separately.
    function present(name) {
        // Opening the calendar always starts on the current month, and the
        // world clock on its list of cities.
        if (name === "network")
            networkCard.reset()
        else if (name === "calendar")
            calendar.resetMonth()
        // The world clock resets through activeChanged. Its active state is
        // held through the popup fade-out, so a quick re-entry during that
        // fade keeps the preview until the popup has fully closed.
        else if (name === "weather")
            weather.reset()
        else if (name === "media")
            media.reset()
        else if (name === "monitor")
            monitorCard.reset()
        else if (name === "system")
            systemCard.reset()
        else if (name === "bluetooth")
            bluetoothCard.reset()
        else if (name === "power")
            powerCard.reset()
        else if (name === "reminder")
            reminderCard.reset()
        else if (name === "notification")
            notificationCard.reset()

        shown = name
    }

    // The host keeps a stable, screen-wide layer-surface size. Only the
    // masked popup frame moves and resizes, so every trigger can have a
    // separate location without remapping/repositioning the native surface.
    anchors.top: true
    anchors.left: true
    anchors.right: true
    margins.top: 6
    margins.left: 0
    margins.right: 0
    exclusionMode: ExclusionMode.Normal

    implicitWidth: safeScreenWidth
    implicitHeight: Math.ceil(Math.max(weather.implicitHeight,
        calendar.implicitHeight, worldClock.implicitHeight,
        media.implicitHeight, monitorCard.windowHeight,
        systemCard.implicitHeight, bluetoothCard.windowHeight,
        powerCard.windowHeight, reminderCard.windowHeight,
        notificationCard.implicitHeight, networkCard.implicitHeight))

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
    // The reminder card needs it for its text boxes too, again only on click.
    WlrLayershell.keyboardFocus: open && (worldClock.editing >= 0 || weather.choosing || media.searching
        || powerCard.editing || shown === "reminder" || shown === "network")
        ? WlrKeyboardFocus.OnDemand
        : WlrKeyboardFocus.None

    SystemClock {
        id: dayClock
        precision: SystemClock.Minutes
    }

    // The visible popup: background, border and whichever card is showing.
    Item {
        id: frame

        // This is the single moving surface. Its destination geometry is
        // calculated from the new trigger, then x, width and height animate
        // together from the previous popup's exact geometry. In particular,
        // x targets the final width rather than a separately animated offset;
        // this keeps the frame's edge travel coherent while it resizes.
        width: root.frameWidth
        height: root.frameHeight
        x: root.frameX
        clip: true

        // Retarget from the exact in-flight geometry when the pointer moves
        // between triggers. All dimensions use the same duration and easing.
        Behavior on x {
            enabled: root.open && frame.opacity > 0.02
            NumberAnimation { duration: 320; easing.type: Easing.OutCubic }
        }

        Behavior on width {
            enabled: root.open && frame.opacity > 0.02
            NumberAnimation { duration: 320; easing.type: Easing.OutCubic }
        }

        opacity: root.open
            ? (MediaData.popupPinned && !root.playerHighlighted
                ? MediaData.popupOpacity / 100 : 1)
            : 0

        Behavior on opacity {
            NumberAnimation { duration: 240; easing.type: Easing.OutCubic }
        }

        // Height changes with the same timing as X and width, including
        // transitions between the center, left, and right-side triggers.
        Behavior on height {
            enabled: root.open && frame.opacity > 0.02
                && !(root.shown === "monitor" && monitorCard.animating)
            NumberAnimation { duration: 320; easing.type: Easing.OutCubic }
        }

        HoverHandler { id: hover }

        Rectangle {
            z: -1
            anchors.fill: parent
            radius: 18
            color: Theme.bg
        }

        WeatherCard {
            id: weather
            z: root.shown === "weather" ? 2 : 0
            width: parent.width

            // The frame draws the background and border.
            color: "transparent"
            border.width: 0

            active: root.open && root.shown === "weather"
            opacity: root.shown === "weather" ? 1 : 0
            visible: opacity > 0.01

            Behavior on opacity {
                NumberAnimation { duration: 220; easing.type: Easing.InOutQuad }
            }
        }

        CalendarCard {
            id: calendar
            z: root.shown === "calendar" ? 2 : 0
            width: parent.width
            today: dayClock.date

            color: "transparent"
            border.width: 0

            active: root.open && root.shown === "calendar"
            opacity: root.shown === "calendar" ? 1 : 0
            visible: opacity > 0.01

            Behavior on opacity {
                NumberAnimation { duration: 220; easing.type: Easing.InOutQuad }
            }
        }

        WorldClockCard {
            id: worldClock
            z: root.shown === "clock" ? 2 : 0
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
                NumberAnimation { duration: 220; easing.type: Easing.InOutQuad }
            }
        }

        MediaCard {
            id: media
            z: root.shown === "media" ? 2 : 0
            width: parent.width
            screenName: root.screen ? root.screen.name : ""

            color: "transparent"
            border.width: 0

            active: root.open && root.shown === "media"
            opacity: root.shown === "media" ? 1 : 0
            visible: opacity > 0.01

            Behavior on opacity {
                NumberAnimation { duration: 220; easing.type: Easing.InOutQuad }
            }
        }

        MonitorCard {
            id: monitorCard
            z: root.shown === "monitor" ? 2 : 0
            width: root.monitorWidth
            screenName: root.screen ? root.screen.name : ""

            color: "transparent"
            border.width: 0

            active: root.open && root.shown === "monitor"
            opacity: root.shown === "monitor" ? 1 : 0
            visible: opacity > 0.01

            Behavior on opacity {
                NumberAnimation { duration: 220; easing.type: Easing.InOutQuad }
            }
        }

        SystemCard {
            id: systemCard
            z: root.shown === "system" ? 2 : 0
            width: root.systemWidth

            color: "transparent"
            border.width: 0

            active: root.open && root.shown === "system"
            opacity: root.shown === "system" ? 1 : 0
            visible: opacity > 0.01

            Behavior on opacity {
                NumberAnimation { duration: 220; easing.type: Easing.InOutQuad }
            }
        }

        BluetoothCard {
            id: bluetoothCard
            z: root.shown === "bluetooth" ? 2 : 0
            width: root.bluetoothWidth

            color: "transparent"
            border.width: 0

            active: root.open && root.shown === "bluetooth"
            opacity: root.shown === "bluetooth" ? 1 : 0
            visible: opacity > 0.01

            Behavior on opacity {
                NumberAnimation { duration: 220; easing.type: Easing.InOutQuad }
            }
        }

        PowerCard {
            id: powerCard
            z: root.shown === "power" ? 2 : 0
            width: root.powerWidth

            color: "transparent"
            border.width: 0

            active: root.open && root.shown === "power"
            opacity: root.shown === "power" ? 1 : 0
            visible: opacity > 0.01

            Behavior on opacity {
                NumberAnimation { duration: 220; easing.type: Easing.InOutQuad }
            }
        }

        ReminderCard {
            id: reminderCard
            z: root.shown === "reminder" ? 2 : 0
            width: parent.width

            color: "transparent"
            border.width: 0

            active: root.open && root.shown === "reminder"
            opacity: root.shown === "reminder" ? 1 : 0
            visible: opacity > 0.01

            Behavior on opacity {
                NumberAnimation { duration: 220; easing.type: Easing.InOutQuad }
            }

            // Escape, Cancel, the close button and adding a reminder.
            onCloseRequested: root.target = ""
        }

        NotificationCard {
            id: notificationCard
            z: root.shown === "notification" ? 2 : 0
            width: parent.width

            color: "transparent"
            border.width: 0

            active: root.open && root.shown === "notification"
            opacity: root.shown === "notification" ? 1 : 0
            visible: opacity > 0.01

            Behavior on opacity {
                NumberAnimation { duration: 220; easing.type: Easing.InOutQuad }
            }
        }

        NetworkCard {
            id: networkCard
            z: root.shown === "network" ? 2 : 0
            width: root.networkWidth
            height: implicitHeight
            color: "transparent"

            active: root.open && root.shown === "network"
            opacity: root.shown === "network" ? 1 : 0
            visible: opacity > 0.01

            Behavior on opacity {
                NumberAnimation { duration: 220; easing.type: Easing.InOutQuad }
            }

            onCloseRequested: root.target = ""
        }

        // Border on top, so content never covers it.
        Rectangle {
            z: 3
            anchors.fill: parent
            radius: 18
            color: "transparent"
            border.width: 1
            border.color: Theme.border
        }
    }
}
