import Quickshell
import QtQuick
import Quickshell.Wayland
import Quickshell.Hyprland
import "widgets"

PanelWindow {
    id: bar

    required property var modelData
    screen: modelData

    // Track fullscreen on this monitor so the media trigger and popup can
    // yield to the fullscreen client unless the player has been pinned.
    readonly property bool fullscreenOnThisScreen: {
        const active = Hyprland.activeToplevel
        if (!active)
            return false

        // Quickshell releases have exposed activeToplevel both as a native
        // Toplevel and as a HyprlandToplevel wrapper with a `handle`.
        const window = active.handle || active
        if (!window || !window.fullscreen)
            return false

        const screens = window.screens
        if (screens && screens.length > 0)
            return screens.some(screen => screen.name === modelData.name)

        // Compatibility fallback for the wrapper API, which reports its
        // monitor directly instead of exposing Toplevel.screens.
        const monitor = active.monitor || window.monitor
        return !monitor || monitor.name === modelData.name
    }

    // Window position and size
    anchors {
        left: true
        right: true
        top: true
    }

    implicitHeight: Theme.barHeight

    // Make the actual window transparent
    color: "transparent"

    // Background layer
    Rectangle {
        anchors.fill: parent
        color: Theme.barBackground
    }

    // Left side
    Workspaces {
        anchors {
            left: parent.left
            leftMargin: 12
            verticalCenter: parent.verticalCenter
        }
    }

    // Center
    Clock {
        id: clock
        anchors.centerIn: parent
        onDateClicked: popup.openClick("calendar")
        onDateRightClicked: popup.pinClick("calendar")
        onTimeClicked: popup.openClick("clock")
        onTimeRightClicked: popup.pinClick("clock")
    }

    // Weather pill, left of the clock
    Weather {
        id: weather
        onClicked: popup.openClick("weather")
        onRightClicked: popup.pinClick("weather")
        anchors {
            right: clock.left
            rightMargin: 18
            verticalCenter: parent.verticalCenter
        }
    }

    // Fold-out tools, left of the weather pill: the "<" button slides out
    // the reminder button and the notification switch. Hovering either shows
    // its card in the shared popup below.
    FoldTools {
        id: foldTools
        reminderActive: popup.target === "reminder"
        notesActive: popup.target === "notes"
        feedsActive: popup.target === "feeds"
        onFeedsClicked: popup.openClick("feeds")
        onFeedsRightClicked: popup.pinClick("feeds")
        onNotesClicked: popup.openClick("notes")
        onNotesRightClicked: popup.pinClick("notes")
        onReminderClicked: popup.openClick("reminder")
        onReminderRightClicked: popup.pinClick("reminder")
        onNotifyClicked: NotifyData.toggle()
        onNotifyRightClicked: popup.pinClick("notification")
        anchors {
            right: weather.left
            rightMargin: 14
            verticalCenter: parent.verticalCenter
        }
    }

    // Media pill, right of the clock: playing or not, hover for the player
    MediaPill {
        id: media
        screenName: modelData.name
        fullscreenActive: bar.fullscreenOnThisScreen
        onRightClicked: popup.pinClick("media")
        anchors {
            left: clock.right
            leftMargin: 18
            verticalCenter: parent.verticalCenter
        }
    }

    // Scheduler, immediately right of the media pill: hover previews the daily
    // timeline and slides into its projects board.
    SchedulerButton {
        id: schedulerBtn
        Component.onCompleted: BarState.registerScheduler(modelData.name, schedulerBtn)
        Component.onDestruction: BarState.unregisterScheduler(modelData.name, schedulerBtn)
        // The icon glows while an alert hangs from it.
        alerting: SchedulerAlertData.current !== null
        // Left-click opens; right-click pins (and unpins). The icon itself is
        // filled while pinned, so it has no separate pin badge.
        pinned: popup.isPinned("scheduler")
        onClicked: popup.openClick("scheduler")
        onRightClicked: popup.pinClick("scheduler")
        anchors {
            left: media.right
            leftMargin: 8
            verticalCenter: parent.verticalCenter
        }
    }

    // One popup window for the weather, the calendar, the world clock, the
    // media player, the monitor settings, Bluetooth, the reminders, the
    // notepad, the feed reader and the notification switch.
    PopupHost {
        id: popup
        screen: modelData
        fullscreenActive: bar.fullscreenOnThisScreen

        // Every popup is centered under its own trigger. These are absolute
        // X positions inside the screen-wide PopupHost surface.
        weatherAnchorX: weather.x + weather.width / 2
        calendarAnchorX: clock.x + clock.dateCenterX
        clockAnchorX: clock.x + clock.timeCenterX
        mediaAnchorX: media.x + media.width / 2
        reminderAnchorX: foldTools.reminderCenterX
        notificationAnchorX: foldTools.notifyCenterX
        notesAnchorX: foldTools.notesCenterX
        feedsAnchorX: foldTools.feedsCenterX
        monitorAnchorX: monitorBtn.x + monitorBtn.width / 2
        systemAnchorX: systemBtn.x + systemBtn.width / 2
        bluetoothAnchorX: bluetoothBtn.x + bluetoothBtn.width / 2
        powerAnchorX: powerBtn.x + powerBtn.width / 2
        networkAnchorX: networkBtn.x + networkBtn.width / 2
        vpnAnchorX: vpnBtn.x + vpnBtn.width / 2
        schedulerAnchorX: schedulerBtn.x + schedulerBtn.width / 2
    }

    // Which trigger the cursor is on: the time opens the world clock, the
    // date the calendar, the weather pill the weather, the music icon the
    // player. If several ever report hover, the first match wins, so there
    // is always one answer.
    // A pinned card is not in this list: it comes back by itself when the
    // pointer has left everything (see hideTimer).
    readonly property string pointerTarget: clock.timeHovered ? "clock"
        : clock.dateHovered ? "calendar"
        : weather.hovered ? "weather"
        : foldTools.reminderHovered ? "reminder"
        : foldTools.notifyHovered ? "notification"
        : foldTools.notesHovered ? "notes"
        : foldTools.feedsHovered ? "feeds"
        : networkBtn.hovered ? "network"
        : vpnBtn.hovered ? "vpn"
        : monitorBtn.hovered ? "monitor"
        : systemBtn.hovered ? "system"
        : bluetoothBtn.hovered ? "bluetooth"
        : powerBtn.hovered ? "power"
        : schedulerBtn.hovered ? "scheduler"
        : media.hovered ? "media" : ""

    // A native Bluetooth context menu is outside the shared popup window's
    // hover region, but it is still part of the popup interaction. So is a
    // reminder that is being typed.
    readonly property bool pointerInside:
        pointerTarget !== "" || popup.hovered || popup.bluetoothMenuOpen
        || popup.holdOpen

    // Switching triggers swaps the content straight away; nothing is
    // ever shown twice.
    onPointerTargetChanged: {
        if (pointerTarget !== "") {
            hideTimer.stop()
            popup.target = pointerTarget
        }
    }

    // Leaving everything closes after 500 ms, giving the cursor a brief
    // grace period to cross the gap between the popup and any trigger.
    onPointerInsideChanged: {
        if (pointerInside) {
            hideTimer.stop()
        } else {
            // Leave a generous grace period so moving between the popup and
            // nearby triggers never causes a premature close. The explicit
            // similar-search flow keeps its longer, dedicated hold.
            const holdForSimilarSearch = MediaData.similarSearchPopupHoldPending
            MediaData.similarSearchPopupHoldPending = false
            hideTimer.interval = holdForSimilarSearch ? 5000 : 500
            hideTimer.restart()
        }
    }

    Timer {
        id: hideTimer
        interval: 500
        onTriggered: {
            popup.target = popup.pinned
            interval = 500
        }
    }

    Component.onCompleted: {
        if (popup.pinned !== "")
            popup.target = popup.pinned
    }

    // Internet group: network manager and VPN, set apart from the system group.
    NetworkButton {
        id: networkBtn
        onClicked: popup.openClick("network")
        onRightClicked: popup.pinClick("network")
        anchors {
            right: vpnBtn.left
            rightMargin: 8
            verticalCenter: parent.verticalCenter
        }
    }

    VpnButton {
        id: vpnBtn
        pinned: popup.isPinned("vpn")
        onClicked: popup.openClick("vpn")
        onRightClicked: popup.pinClick("vpn")
        anchors {
            right: systemBtn.left
            rightMargin: 26
            verticalCenter: parent.verticalCenter
        }
    }

    // Right side: system stats, Bluetooth, the monitor settings, the tray,
    // then the power menu at the far edge.
    SystemButton {
        id: systemBtn
        onClicked: popup.openClick("system")
        onRightClicked: popup.pinClick("system")
        anchors {
            right: bluetoothBtn.left
            rightMargin: 8
            verticalCenter: parent.verticalCenter
        }
    }

    BluetoothButton {
        id: bluetoothBtn
        onClicked: popup.openClick("bluetooth")
        onRightClicked: popup.pinClick("bluetooth")
        anchors {
            right: monitorBtn.left
            rightMargin: 8
            verticalCenter: parent.verticalCenter
        }
    }

    MonitorButton {
        id: monitorBtn
        onClicked: popup.openClick("monitor")
        onRightClicked: popup.pinClick("monitor")
        screenName: modelData.name
        anchors {
            right: tray.left
            rightMargin: 26
            verticalCenter: parent.verticalCenter
        }
    }

    Tray {
        id: tray
        anchors {
            right: powerBtn.left
            rightMargin: 12
            verticalCenter: parent.verticalCenter
            verticalCenterOffset: tray.pixelAlignedCenterOffset
        }
    }

    PowerButton {
        id: powerBtn
        onClicked: popup.openClick("power")
        onRightClicked: popup.pinClick("power")
        anchors {
            right: parent.right
            rightMargin: 12
            verticalCenter: parent.verticalCenter
        }
    }

    // ---- pin badges ----------------------------------------------------------
    // Right-clicking an icon pins its card; left-clicking only opens it. The
    // small pin is an indicator, not a separate click target. The VPN button
    // draws its own indicator.
    component TriggerPin: PinBadge {
        required property string name
        required property Item trigger

        shown: popup.isPinned(name)
        onClicked: popup.togglePin(name)
        anchors {
            right: trigger.right
            top: trigger.top
            rightMargin: -2
            topMargin: -2
        }
    }

    TriggerPin { name: "weather"; trigger: weather }
    TriggerPin { name: "media"; trigger: media }
    TriggerPin { name: "network"; trigger: networkBtn }
    TriggerPin { name: "system"; trigger: systemBtn }
    TriggerPin { name: "bluetooth"; trigger: bluetoothBtn }
    TriggerPin { name: "monitor"; trigger: monitorBtn }
    TriggerPin { name: "power"; trigger: powerBtn }

    // The two halves of the clock and the two fold-out tools have no box of
    // their own, so their pins sit at the corner of what they show.
    PinBadge {
        shown: popup.isPinned("calendar")
        onClicked: popup.togglePin("calendar")
        x: clock.x + clock.dateTextRight - 4
        y: clock.y + 5
    }

    PinBadge {
        shown: popup.isPinned("clock")
        onClicked: popup.togglePin("clock")
        x: clock.x + clock.timeTextRight - 4
        y: clock.y + 5
    }

    PinBadge {
        shown: popup.isPinned("reminder") && foldTools.progress > 0.6
        onClicked: popup.togglePin("reminder")
        x: foldTools.reminderCenterX + 13 - width + 2
        y: foldTools.y - 2
    }

    PinBadge {
        shown: popup.isPinned("notes") && foldTools.progress > 0.6
        onClicked: popup.togglePin("notes")
        x: foldTools.notesCenterX + 13 - width + 2
        y: foldTools.y - 2
    }

    PinBadge {
        shown: popup.isPinned("feeds") && foldTools.progress > 0.6
        onClicked: popup.togglePin("feeds")
        x: foldTools.feedsCenterX + 13 - width + 2
        y: foldTools.y - 2
    }

    PinBadge {
        shown: popup.isPinned("notification") && foldTools.progress > 0.6
        onClicked: popup.togglePin("notification")
        x: foldTools.notifyCenterX + 13 - width + 2
        y: foldTools.y - 2
    }
}
