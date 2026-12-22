import Quickshell
import QtQuick
import Quickshell.Wayland
import Quickshell.Hyprland
import "../common"
import "../popups/bluetooth"
import "../popups/flashcards"
import "../popups/media"
import "../popups/monitor"
import "../popups/network"
import "../popups/notifications"
import "../popups/pass"
import "../popups/power"
import "../popups/scheduler"
import "../popups/system"
import "../popups/vpn"
import "../popups/weather"

PanelWindow {
    id: bar

    required property var modelData
    screen: modelData

    // The settings shortcut is transient, but its position is fixed at the
    // far-right end of the bar so it never follows the double-click location.
    property bool settingsShortcutShown: false
    property bool settingsWindowOpen: false

    // While the settings button is showing, this screen's dock shows its "+"
    // tile too. Both go away together.
    onSettingsShortcutShownChanged: BarState.setEditing(modelData.name, settingsShortcutShown)
    Component.onDestruction: {
        BarState.setEditing(modelData.name, false)
    }

    // Track fullscreen on this monitor so the media trigger and popup can
    // yield to the fullscreen client unless the player has been pinned.
    readonly property bool fullscreenOnThisScreen: {
        // The Wayland toplevel manager gives the active client's real
        // fullscreen state and the screens it covers. Hyprland.activeToplevel
        // in Quickshell 0.3.2 has no `fullscreen` property of its own (the
        // old `handle` wrapper can be null), so reading it there always
        // returned false and let the media overlay stay above fullscreen.
        const active = ToplevelManager.activeToplevel
        if (!active || !active.fullscreen)
            return false

        const screens = active.screens
        if (screens && screens.length > 0)
            return screens.some(screen => screen.name === modelData.name)

        return true
    }

    // Window position and size
    anchors {
        left: true
        right: true
        top: !BarState.bottomDocked
        bottom: BarState.bottomDocked
    }

    implicitHeight: Theme.barHeight

    // A vertical drag anywhere on the bar switches its dock edge. Pointer
    // handlers stay passive for ordinary clicks, so every button keeps its
    // existing behavior; only a deliberate drag takes over the gesture.
    DragHandler {
        id: dockDrag
        parent: bar.contentItem
        target: null
        acceptedButtons: Qt.LeftButton
        enabled: !bar.settingsWindowOpen
        dragThreshold: 10
        grabPermissions: PointerHandler.CanTakeOverFromItems
        xAxis.enabled: false
        yAxis.enabled: true
        cursorShape: active ? Qt.ClosedHandCursor : Qt.OpenHandCursor
        property bool changedThisDrag: false

        onActiveChanged: {
            if (active)
                changedThisDrag = false
        }

        onCentroidChanged: {
            if (!active || changedThisDrag)
                return

            // Use the pointer's screen-space position, not just drag distance:
            // the dock changes only when the user actually drags to the other
            // screen edge, rather than after a short accidental movement.
            const screenY = BarState.bottomDocked
                ? modelData.height - Theme.barHeight + centroid.position.y
                : centroid.position.y
            // Switch while the pointer is still over the bar after it snaps.
            const edgeZone = Theme.barHeight / 2
            if (!BarState.bottomDocked && screenY >= modelData.height - edgeZone) {
                BarState.setBottomDocked(true)
                changedThisDrag = true
            } else if (BarState.bottomDocked && screenY <= edgeZone) {
                BarState.setBottomDocked(false)
                changedThisDrag = true
            }
        }
    }

    // Make the actual window transparent
    color: "transparent"

    // Background layer
    Rectangle {
        anchors.fill: parent
        color: Theme.barBackground
    }

    // Only the empty background responds to the double-click shortcut. The
    // module items are stacked above this catcher and keep their own gestures.
    MouseArea {
        id: barBackgroundMouse
        anchors.fill: parent
        acceptedButtons: Qt.LeftButton
        enabled: !bar.settingsWindowOpen
        onDoubleClicked: mouse => {
            bar.settingsShortcutShown = !bar.settingsShortcutShown
        }
    }

    // The gear occupies a dedicated fixed slot at the right edge. The power
    // module yields this slot while the shortcut is visible, keeping a clear
    // gap and allowing the rest of the right-side modules to flow left.
    Rectangle {
        id: settingsShortcut
        z: 100
        width: 34
        height: 34
        radius: 12
        anchors.right: parent.right
        anchors.rightMargin: 12
        anchors.verticalCenter: parent.verticalCenter
        visible: true
        enabled: bar.settingsShortcutShown
        opacity: bar.settingsShortcutShown ? 1 : 0
        scale: bar.settingsShortcutShown ? 1 : 0.82
        color: settingsShortcutMouse.containsMouse ? Theme.alpha(Theme.accent, 0.27)
            : Theme.alpha(Theme.accent, 0.16)
        border.width: 1
        border.color: Theme.alpha(Theme.accent, 0.5)
        Behavior on opacity { NumberAnimation { duration: 150; easing.type: Easing.OutCubic } }
        Behavior on scale { NumberAnimation { duration: 190; easing.type: Easing.OutBack } }
        Icon {
            anchors.centerIn: parent
            name: "gear"
            size: 18
            color: Theme.text
        }
        MouseArea {
            id: settingsShortcutMouse
            anchors.fill: parent
            hoverEnabled: true
            enabled: bar.settingsShortcutShown
            cursorShape: Qt.PointingHandCursor
            onClicked: {
                popup.dismiss()
                tray.closeMenu()
                foldTools.open = false
                bar.settingsWindowOpen = true
                bar.settingsShortcutShown = false
            }
        }
    }

    BarSettingsWindow {
        id: barSettings
        targetScreen: modelData
        open: bar.settingsWindowOpen
        onCloseRequested: bar.settingsWindowOpen = false
    }

    // Left side
    Workspaces {
        visible: BarState.showWorkspaces
        anchors {
            left: parent.left
            leftMargin: 12
            verticalCenter: parent.verticalCenter
        }
    }

    // Center
    Clock {
        id: clock
        enabledOnBar: BarState.showClock
        anchors.centerIn: parent
        onDateClicked: popup.openClick("calendar")
        onDateRightClicked: popup.pinClick("calendar")
        onTimeClicked: popup.openClick("clock")
        onTimeRightClicked: popup.pinClick("clock")
    }

    // Weather pill, left of the clock
    Weather {
        id: weather
        visible: BarState.showWeather
        width: BarState.showWeather ? implicitWidth : 0
        onClicked: popup.openClick("weather")
        onRightClicked: popup.pinClick("weather")
        anchors {
            right: clock.left
            rightMargin: BarState.showWeather ? 18 : 0
            verticalCenter: parent.verticalCenter
        }
    }

    // Fold-out tools, left of the weather pill: the "<" button slides out
    // the reminder button and the notification switch. Hovering either shows
    // its card in the shared popup, on the side away from the bar edge.
    FoldTools {
        id: foldTools
        visible: BarState.showTools && anyToolEnabled
        width: BarState.showTools && anyToolEnabled ? implicitWidth : 0
        showReminder: BarState.showReminder
        showNotes: BarState.showNotes
        showFeeds: BarState.showFeeds
        showFlashcards: BarState.showFlashcards
        showNotifications: BarState.showNotifications
        reminderActive: popup.target === "reminder"
        notesActive: popup.target === "notes"
        feedsActive: popup.target === "feeds"
        flashcardsActive: popup.target === "flashcards"
        onFlashcardsClicked: popup.openClick("flashcards")
        onFlashcardsRightClicked: popup.pinClick("flashcards")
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
            rightMargin: BarState.showTools && foldTools.anyToolEnabled ? 14 : 0
            verticalCenter: parent.verticalCenter
        }
    }

    // Media pill, right of the clock: playing or not, hover for the player
    MediaPill {
        id: media
        showEnabled: BarState.showMedia
        width: media.visible ? implicitWidth : 0
        screenName: modelData.name
        fullscreenActive: bar.fullscreenOnThisScreen
        onRightClicked: popup.pinClick("media")
        anchors {
            left: clock.right
            leftMargin: media.visible ? 18 : 0
            verticalCenter: parent.verticalCenter
        }
    }

    // Scheduler, immediately right of the media pill: hover previews the daily
    // timeline and slides into its projects board.
    SchedulerButton {
        id: schedulerBtn
        visible: BarState.showScheduler
        width: BarState.showScheduler ? implicitWidth : 0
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
            leftMargin: BarState.showScheduler ? 8 : 0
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
        bottomDocked: BarState.bottomDocked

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
        flashcardsAnchorX: foldTools.flashcardsCenterX
        monitorAnchorX: monitorBtn.x + monitorBtn.width / 2
        systemAnchorX: systemBtn.x + systemBtn.width / 2
        bluetoothAnchorX: bluetoothBtn.x + bluetoothBtn.width / 2
        powerAnchorX: powerBtn.x + powerBtn.width / 2
        networkAnchorX: networkBtn.x + networkBtn.width / 2
        vpnAnchorX: vpnBtn.x + vpnBtn.width / 2
        schedulerAnchorX: schedulerBtn.x + schedulerBtn.width / 2
        passAnchorX: passBtn.x + passBtn.width / 2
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
        : foldTools.flashcardsHovered ? "flashcards"
        : passBtn.hovered ? "pass"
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
            hideTimer.interval = holdForSimilarSearch ? 5000 : BarState.popupCloseDelay
            hideTimer.restart()
        }
    }

    Timer {
        id: hideTimer
        interval: BarState.popupCloseDelay
        onTriggered: {
            popup.target = popup.pinned
            interval = BarState.popupCloseDelay
        }
    }

    Component.onCompleted: {
        if (popup.pinned !== "")
            popup.target = popup.pinned
    }

    // Passwords: a lock that opens the `pass` store after a master password.
    // Hovering it opens the card; clicking keeps it open; right-click pins it.
    PassButton {
        id: passBtn
        visible: BarState.showPass
        width: BarState.showPass ? implicitWidth : 0
        onClicked: popup.openClick("pass")
        onRightClicked: popup.pinClick("pass")
        anchors {
            right: networkBtn.left
            rightMargin: BarState.showPass ? 26 : 0
            verticalCenter: parent.verticalCenter
        }
    }

    // Internet group: network manager and VPN, set apart from the system group.
    NetworkButton {
        id: networkBtn
        visible: BarState.showNetwork
        width: BarState.showNetwork ? implicitWidth : 0
        onClicked: popup.openClick("network")
        onRightClicked: popup.pinClick("network")
        anchors {
            right: vpnBtn.left
            rightMargin: BarState.showNetwork ? 8 : 0
            verticalCenter: parent.verticalCenter
        }
    }

    VpnButton {
        id: vpnBtn
        visible: BarState.showVpn
        width: BarState.showVpn ? implicitWidth : 0
        pinned: popup.isPinned("vpn")
        onClicked: popup.openClick("vpn")
        onRightClicked: popup.pinClick("vpn")
        anchors {
            right: systemBtn.left
            rightMargin: BarState.showVpn ? 26 : 0
            verticalCenter: parent.verticalCenter
        }
    }

    // Right side: system stats, Bluetooth, the monitor settings, the tray,
    // then the power menu at the far edge.
    SystemButton {
        id: systemBtn
        visible: BarState.showSystem
        width: BarState.showSystem ? implicitWidth : 0
        onClicked: popup.openClick("system")
        onRightClicked: popup.pinClick("system")
        anchors {
            right: bluetoothBtn.left
            rightMargin: BarState.showSystem ? 8 : 0
            verticalCenter: parent.verticalCenter
        }
    }

    BluetoothButton {
        id: bluetoothBtn
        visible: BarState.showBluetooth
        width: BarState.showBluetooth ? implicitWidth : 0
        onClicked: popup.openClick("bluetooth")
        onRightClicked: popup.pinClick("bluetooth")
        anchors {
            right: monitorBtn.left
            rightMargin: BarState.showBluetooth ? 8 : 0
            verticalCenter: parent.verticalCenter
        }
    }

    MonitorButton {
        id: monitorBtn
        visible: BarState.showMonitor
        width: BarState.showMonitor ? implicitWidth : 0
        onClicked: popup.openClick("monitor")
        onRightClicked: popup.pinClick("monitor")
        screenName: modelData.name
        anchors {
            right: tray.left
            rightMargin: BarState.showMonitor ? 26 : 0
            verticalCenter: parent.verticalCenter
        }
    }

    Tray {
        id: tray
        visible: BarState.showTray
        width: BarState.showTray ? implicitWidth : 0
        anchors {
            right: powerBtn.left
            rightMargin: BarState.showTray ? 12 : 0
            verticalCenter: parent.verticalCenter
            verticalCenterOffset: tray.pixelAlignedCenterOffset
        }
    }

    PowerButton {
        id: powerBtn
        visible: BarState.showPower
        width: BarState.showPower ? implicitWidth : 0
        onClicked: popup.openClick("power")
        onRightClicked: popup.pinClick("power")
        anchors {
            right: parent.right
            // Reserve the fixed settings-gear slot even when the power module
            // is hidden, so the gear never overlaps the tray or another icon.
            rightMargin: bar.settingsShortcutShown ? 54 : (BarState.showPower ? 12 : 0)
            verticalCenter: parent.verticalCenter
        }
    }

    function closePopupIfHidden(name, enabled) {
        if (enabled)
            return
        if (popup.isPinned(name))
            popup.unpinAll()
        if (popup.target === name)
            popup.dismiss()
    }

    function closeToolPopupsIfHidden() {
        if (!BarState.showTools) {
            foldTools.open = false
            closePopupIfHidden("reminder", false)
            closePopupIfHidden("notes", false)
            closePopupIfHidden("feeds", false)
            closePopupIfHidden("flashcards", false)
            closePopupIfHidden("notification", false)
        } else if (!foldTools.anyToolEnabled) {
            foldTools.open = false
        }
    }

    Connections {
        target: BarState
        function onShowWeatherChanged() { bar.closePopupIfHidden("weather", BarState.showWeather) }
        function onShowClockChanged() {
            bar.closePopupIfHidden("clock", BarState.showClock)
            bar.closePopupIfHidden("calendar", BarState.showClock)
        }
        function onShowToolsChanged() { bar.closeToolPopupsIfHidden() }
        function onShowReminderChanged() {
            bar.closePopupIfHidden("reminder", BarState.showTools && BarState.showReminder)
            if (!foldTools.anyToolEnabled) foldTools.open = false
        }
        function onShowNotesChanged() {
            bar.closePopupIfHidden("notes", BarState.showTools && BarState.showNotes)
            if (!foldTools.anyToolEnabled) foldTools.open = false
        }
        function onShowFlashcardsChanged() {
            bar.closePopupIfHidden("flashcards", BarState.showTools && BarState.showFlashcards)
            if (!foldTools.anyToolEnabled) foldTools.open = false
        }
        function onShowFeedsChanged() {
            bar.closePopupIfHidden("feeds", BarState.showTools && BarState.showFeeds)
            if (!foldTools.anyToolEnabled) foldTools.open = false
        }
        function onShowNotificationsChanged() {
            bar.closePopupIfHidden("notification", BarState.showTools && BarState.showNotifications)
            if (!foldTools.anyToolEnabled) foldTools.open = false
        }
        function onShowMediaChanged() { bar.closePopupIfHidden("media", BarState.showMedia) }
        function onShowSchedulerChanged() { bar.closePopupIfHidden("scheduler", BarState.showScheduler) }
        function onShowNetworkChanged() { bar.closePopupIfHidden("network", BarState.showNetwork) }
        function onShowVpnChanged() { bar.closePopupIfHidden("vpn", BarState.showVpn) }
        function onShowPassChanged() { bar.closePopupIfHidden("pass", BarState.showPass) }
        function onShowSystemChanged() { bar.closePopupIfHidden("system", BarState.showSystem) }
        function onShowBluetoothChanged() { bar.closePopupIfHidden("bluetooth", BarState.showBluetooth) }
        function onShowMonitorChanged() { bar.closePopupIfHidden("monitor", BarState.showMonitor) }
        function onShowTrayChanged() { if (!BarState.showTray) tray.closeMenu() }
        function onShowPowerChanged() { bar.closePopupIfHidden("power", BarState.showPower) }
    }

    function moduleEnabled(name) {
        if (name === "weather") return BarState.showWeather
        if (name === "media") return BarState.showMedia
        if (name === "network") return BarState.showNetwork
        if (name === "system") return BarState.showSystem
        if (name === "bluetooth") return BarState.showBluetooth
        if (name === "monitor") return BarState.showMonitor
        if (name === "power") return BarState.showPower
        if (name === "pass") return BarState.showPass
        if (name === "reminder") return BarState.showReminder
        if (name === "notes") return BarState.showNotes
        if (name === "feeds") return BarState.showFeeds
        if (name === "flashcards") return BarState.showFlashcards
        if (name === "notification") return BarState.showNotifications
        return true
    }

    // ---- pin badges ----------------------------------------------------------
    // Right-clicking an icon pins its card; left-clicking only opens it. The
    // small pin is an indicator, not a separate click target. The VPN button
    // draws its own indicator.
    component TriggerPin: PinBadge {
        required property string name
        required property Item trigger

        shown: trigger.visible && bar.moduleEnabled(name) && popup.isPinned(name)
        onClicked: popup.togglePin(name)
        x: trigger.x + trigger.width - width + 2
        y: BarState.bottomDocked
            ? trigger.y + trigger.height - height + 2 : trigger.y - 2
    }

    TriggerPin { name: "weather"; trigger: weather }
    TriggerPin { name: "media"; trigger: media }
    TriggerPin { name: "network"; trigger: networkBtn }
    TriggerPin { name: "system"; trigger: systemBtn }
    TriggerPin { name: "bluetooth"; trigger: bluetoothBtn }
    TriggerPin { name: "monitor"; trigger: monitorBtn }
    TriggerPin { name: "power"; trigger: powerBtn }
    TriggerPin { name: "pass"; trigger: passBtn }

    // The two halves of the clock and the two fold-out tools have no box of
    // their own, so their pins sit at the corner of what they show.
    PinBadge {
        shown: BarState.showClock && popup.isPinned("calendar")
        onClicked: popup.togglePin("calendar")
        x: clock.x + clock.dateTextRight - 4
        y: BarState.bottomDocked ? clock.y + clock.height - height - 5 : clock.y + 5
    }

    PinBadge {
        shown: BarState.showClock && popup.isPinned("clock")
        onClicked: popup.togglePin("clock")
        x: clock.x + clock.timeTextRight - 4
        y: BarState.bottomDocked ? clock.y + clock.height - height - 5 : clock.y + 5
    }

    PinBadge {
        shown: BarState.showTools && BarState.showReminder && popup.isPinned("reminder") && foldTools.progress > 0.6
        onClicked: popup.togglePin("reminder")
        x: foldTools.reminderCenterX + 13 - width + 2
        y: BarState.bottomDocked
            ? foldTools.y + foldTools.height - height + 2 : foldTools.y - 2
    }

    PinBadge {
        shown: BarState.showTools && BarState.showNotes && popup.isPinned("notes") && foldTools.progress > 0.6
        onClicked: popup.togglePin("notes")
        x: foldTools.notesCenterX + 13 - width + 2
        y: BarState.bottomDocked
            ? foldTools.y + foldTools.height - height + 2 : foldTools.y - 2
    }

    PinBadge {
        shown: BarState.showTools && BarState.showFeeds && popup.isPinned("feeds") && foldTools.progress > 0.6
        onClicked: popup.togglePin("feeds")
        x: foldTools.feedsCenterX + 13 - width + 2
        y: BarState.bottomDocked
            ? foldTools.y + foldTools.height - height + 2 : foldTools.y - 2
    }

    PinBadge {
        shown: BarState.showTools && BarState.showFlashcards && popup.isPinned("flashcards") && foldTools.progress > 0.6
        onClicked: popup.togglePin("flashcards")
        x: foldTools.flashcardsCenterX + 13 - width + 2
        y: BarState.bottomDocked
            ? foldTools.y + foldTools.height - height + 2 : foldTools.y - 2
    }

    PinBadge {
        shown: BarState.showTools && BarState.showNotifications && popup.isPinned("notification") && foldTools.progress > 0.6
        onClicked: popup.togglePin("notification")
        x: foldTools.notifyCenterX + 13 - width + 2
        y: BarState.bottomDocked
            ? foldTools.y + foldTools.height - height + 2 : foldTools.y - 2
    }

    // While the standalone settings workspace is open, keep the bar visible
    // as a live preview but temporarily disable every bar interaction. The
    // settings window is a separate Overlay-layer surface above this shield.
    Rectangle {
        id: settingsModeShield
        anchors.fill: parent
        z: 90
        visible: bar.settingsWindowOpen
        color: "#26000000"

        MouseArea {
            anchors.fill: parent
            acceptedButtons: Qt.AllButtons
            hoverEnabled: true
            preventStealing: true
            onPressed: mouse => mouse.accepted = true
            onReleased: mouse => mouse.accepted = true
            onWheel: wheel => wheel.accepted = true
        }
    }
}
