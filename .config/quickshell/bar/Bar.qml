import Quickshell
import QtQuick
import Quickshell.Wayland
import Quickshell.Hyprland
import "../common"
import "../popups/bluetooth"
import "../popups/flashcards"
import "../popups/feeds"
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
import "BarLayout.js" as BarLayout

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
    onSettingsShortcutShownChanged: {
        BarState.setEditing(modelData.name, settingsShortcutShown)
        dragName = ""
        if (settingsShortcutShown) {
            popup.dismiss()
            tray.closeMenu()
        }
    }

    // ---- icon placement ------------------------------------------------------
    // The anchors below give the default layout. A dragged icon is only shifted
    // on screen from there. All visible icons are then laid out together, so
    // none covers another, also while a "<" group or the tray opens and closes.
    readonly property var movable: [
        { name: "workspaces", item: workspaces }, { name: "weather", item: weather },
        { name: "clock", item: clock }, { name: "tools", item: foldTools },
        { name: "media", item: media }, { name: "scheduler", item: schedulerBtn },
        { name: "pass", item: passBtn }, { name: "network", item: networkBtn },
        { name: "vpn", item: vpnBtn }, { name: "system", item: systemBtn },
        { name: "bluetooth", item: bluetoothBtn }, { name: "monitor", item: monitorBtn },
        { name: "tray", item: tray }, { name: "power", item: powerBtn },
        { name: "tool:feeds", item: outFeeds }, { name: "tool:flashcards", item: outFlashcards },
        { name: "tool:reminder", item: outReminder }, { name: "tool:notes", item: outNotes },
        { name: "tool:notification", item: outNotification }]
    property string dragName: ""
    property real dragLeft: 0
    readonly property int iconGap: 4

    function shown(m) {
        return m.item.visible && m.item.width > 0
    }
    // Where an icon wants to be: where it was put, else its default place.
    function wanted(m) {
        const saved = BarState.iconPositions[m.name]
        return saved === undefined ? m.item.x
            : BarLayout.left(saved, m.name === "workspaces", m.item.width, bar.width)
    }
    function entry(name, left, width) {
        return { name: name, left: left, width: width, leftEdge: name === "workspaces" }
    }
    readonly property var baseLayout: BarLayout.resolve(
        movable.filter(shown).map(m => entry(m.name, wanted(m), m.item.width)), bar.width, iconGap)
    // The same icons where they are now, with `name` moved to `left`.
    function makeWay(name, left, width) {
        const items = movable.filter(m => m.name !== name && shown(m))
            .map(m => entry(m.name, baseLayout[m.name], m.item.width))
        items.push(entry(name, left, width))
        return BarLayout.resolve(items, bar.width, iconGap, name)
    }
    // A tool dragged over the "<" group is about to join it: nothing moves away.
    readonly property bool joining: dragName.indexOf("tool:") === 0 && overGroup(dragLeft + 13)
    readonly property var layout: {
        const held = movable.find(m => m.name === dragName)
        return held && !joining ? makeWay(dragName, dragLeft, held.item.width) : baseLayout
    }
    function shiftOf(name, item) {
        if (joining && dragName === name)
            return dragLeft - item.x
        const left = layout[name]
        return left === undefined ? 0 : Math.round(left - item.x)
    }

    // Icons glide only when a drag moves them. While a group opens they follow
    // its width frame by frame: easing on top of that would lag and overlap.
    readonly property bool sliding: dragName !== "" || slideTimer.running
    Timer { id: slideTimer; interval: 260 }

    // Save a drop. Icons that made way keep their new place; the rest keep
    // the one they want, so they come back when an open group closes again.
    function hold(after, name, width) {
        const next = Object.assign({}, BarState.iconPositions)
        for (const m of movable.filter(shown)) {
            if (m.name === name)
                continue
            const moved = Math.abs(after[m.name] - baseLayout[m.name]) > 0.5
            next[m.name] = BarLayout.save(moved ? after[m.name] : wanted(m),
                m.name === "workspaces", m.item.width, bar.width)
        }
        next[name] = BarLayout.save(after[name], name === "workspaces", width, bar.width)
        slideTimer.restart()
        BarState.iconPositions = next
    }
    // Is this point over the "<" group?
    function overGroup(x) {
        const left = baseLayout["tools"]
        return left !== undefined && x >= left - 4 && x <= left + foldTools.width + 4
    }
    // Put a tool into the group at the pointer's place in it.
    function intoGroup(tool, x) {
        const group = foldTools.tools.filter(t => t !== tool)
        const start = foldTools.x + shiftOf("tools", foldTools) + foldTools.stripLeft
        const place = !BarState.toolsOpen ? group.length
            : Math.max(0, Math.min(group.length, Math.round((x - 13 - start) / 32)))
        const order = BarState.orderedTools.filter(t => t !== tool)
        order.splice(place < group.length ? order.indexOf(group[place]) : order.length, 0, tool)
        BarState.toolOrder = order
        BarState.toolsOut = BarState.toolsOut.filter(t => t !== tool)
        const next = Object.assign({}, BarState.iconPositions)
        delete next["tool:" + tool]
        BarState.iconPositions = next
    }
    // A tool dragged out of the group and released at `left`.
    function outOfGroup(tool, left) {
        const name = "tool:" + tool
        hold(makeWay(name, left, 26), name, 26)
        BarState.toolsOut = BarState.toolsOut.filter(t => t !== tool).concat([tool])
    }
    function drop(name, item) {
        if (joining) {
            const centre = dragLeft + item.width / 2
            dragName = ""
            intoGroup(name.slice(5), centre)
            return
        }
        hold(layout, name, item.width)
        dragName = ""
    }
    property real shiftStart: 0   // where the drag began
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
        enabled: !bar.settingsWindowOpen && !bar.settingsShortcutShown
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

    // Anywhere on the bar, empty space included, keeps an open popup alive
    // (see pointerInside). It opens nothing: only the icons do that.
    HoverHandler {
        id: barHover
        parent: bar.contentItem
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

    // Edit mode's buttons sit just off the bar, so no icon has to move to make
    // room for them: what is arranged is exactly what normal use shows.
    // An icon's shift from its anchored place.
    component Shift: Translate {
        id: shift
        required property string name
        required property Item target
        x: bar.shiftOf(name, target)
        Behavior on x {
            enabled: bar.sliding && bar.dragName !== shift.name
            NumberAnimation { duration: 220; easing.type: Easing.OutCubic }
        }
    }

    component EditButton: Rectangle {
        id: editButton
        property string label: ""
        property string icon: ""
        signal clicked()
        width: label !== "" ? editLabel.implicitWidth + 24 : 34
        height: 34
        radius: 12
        color: editMouse.containsMouse ? Theme.alpha(Theme.accent, 0.3) : Theme.alpha(Theme.accent, 0.16)
        border.width: 1
        border.color: Theme.alpha(Theme.accent, 0.5)
        Icon { anchors.centerIn: parent; visible: editButton.icon !== ""; name: editButton.icon || "gear"; size: 18; color: Theme.text }
        Text {
            id: editLabel
            anchors.centerIn: parent
            text: editButton.label
            color: Theme.text
            font.family: Theme.font
            font.pixelSize: Theme.fontSize
        }
        MouseArea {
            id: editMouse
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: editButton.clicked()
        }
    }

    PopupWindow {
        id: editBar
        anchor.window: bar
        anchor.rect.x: bar.width - implicitWidth - 12
        anchor.rect.y: BarState.bottomDocked ? -implicitHeight - 6 : bar.height + 6
        implicitWidth: editRow.width + 12
        implicitHeight: 46
        visible: bar.settingsShortcutShown
        color: "transparent"

        Rectangle {
            anchors.fill: parent
            radius: 16
            color: Theme.bg
            border.width: 1
            border.color: Theme.border
            Row {
                id: editRow
                anchors.centerIn: parent
                spacing: 6
                EditButton { label: "Default"; onClicked: BarState.resetArrangement() }
                EditButton { label: "Done"; onClicked: bar.settingsShortcutShown = false }
                EditButton {
                    icon: "gear"
                    onClicked: {
                        popup.dismiss()
                        tray.closeMenu()
                        bar.settingsWindowOpen = true
                        bar.settingsShortcutShown = false
                    }
                }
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
        id: workspaces
        transform: Shift { name: "workspaces"; target: workspaces }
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
        transform: Shift { name: "clock"; target: clock }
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
        transform: Shift { name: "weather"; target: weather }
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
    component Tools: FoldTools {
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
    }
    // A tool on the bar by itself.
    component OutTool: Tools {
        visible: BarState.showTools && BarState.toolsOut.indexOf(single) >= 0 && anyToolEnabled
        width: visible ? implicitWidth : 0
    }

    Tools {
        id: foldTools
        // Stays while editing even when empty, so tools can be dragged back.
        visible: BarState.showTools && (anyToolEnabled
            || bar.settingsShortcutShown && BarState.toolsOut.length > 0)
        width: visible ? implicitWidth : 0
        transform: Shift { name: "tools"; target: foldTools }
        anchors {
            right: weather.left
            rightMargin: foldTools.visible ? 14 : 0
            verticalCenter: parent.verticalCenter
        }
    }
    OutTool {
        id: outFeeds
        single: "feeds"
        transform: Shift { name: "tool:feeds"; target: outFeeds }
        anchors { right: foldTools.left; rightMargin: 8; verticalCenter: parent.verticalCenter }
    }
    OutTool {
        id: outFlashcards
        single: "flashcards"
        transform: Shift { name: "tool:flashcards"; target: outFlashcards }
        anchors { right: foldTools.left; rightMargin: 8; verticalCenter: parent.verticalCenter }
    }
    OutTool {
        id: outReminder
        single: "reminder"
        transform: Shift { name: "tool:reminder"; target: outReminder }
        anchors { right: foldTools.left; rightMargin: 8; verticalCenter: parent.verticalCenter }
    }
    OutTool {
        id: outNotes
        single: "notes"
        transform: Shift { name: "tool:notes"; target: outNotes }
        anchors { right: foldTools.left; rightMargin: 8; verticalCenter: parent.verticalCenter }
    }
    OutTool {
        id: outNotification
        single: "notification"
        transform: Shift { name: "tool:notification"; target: outNotification }
        anchors { right: foldTools.left; rightMargin: 8; verticalCenter: parent.verticalCenter }
    }

    // Media pill, right of the clock: playing or not, hover for the player
    MediaPill {
        id: media
        shiftX: bar.shiftOf("media", media)
        Behavior on shiftX {
            enabled: bar.sliding && bar.dragName !== "media"
            NumberAnimation { duration: 220; easing.type: Easing.OutCubic }
        }
        transform: Translate { x: media.shiftX }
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
        property real shiftX: bar.shiftOf("scheduler", schedulerBtn)
        Behavior on shiftX {
            enabled: bar.sliding && bar.dragName !== "scheduler"
            NumberAnimation { duration: 220; easing.type: Easing.OutCubic }
        }
        transform: Translate { x: schedulerBtn.shiftX }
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
        weatherAnchorX: weather.x + bar.shiftOf("weather", weather) + weather.width / 2
        calendarAnchorX: clock.x + bar.shiftOf("clock", clock) + clock.dateCenterX
        clockAnchorX: clock.x + bar.shiftOf("clock", clock) + clock.timeCenterX
        mediaAnchorX: media.x + bar.shiftOf("media", media) + media.width / 2
        reminderAnchorX: bar.toolX("reminder")
        notificationAnchorX: bar.toolX("notification")
        notesAnchorX: bar.toolX("notes")
        feedsAnchorX: bar.toolX("feeds")
        flashcardsAnchorX: bar.toolX("flashcards")
        monitorAnchorX: monitorBtn.x + bar.shiftOf("monitor", monitorBtn) + monitorBtn.width / 2
        systemAnchorX: systemBtn.x + bar.shiftOf("system", systemBtn) + systemBtn.width / 2
        bluetoothAnchorX: bluetoothBtn.x + bar.shiftOf("bluetooth", bluetoothBtn) + bluetoothBtn.width / 2
        powerAnchorX: powerBtn.x + bar.shiftOf("power", powerBtn) + powerBtn.width / 2
        networkAnchorX: networkBtn.x + bar.shiftOf("network", networkBtn) + networkBtn.width / 2
        vpnAnchorX: vpnBtn.x + bar.shiftOf("vpn", vpnBtn) + vpnBtn.width / 2
        schedulerAnchorX: schedulerBtn.x + bar.shiftOf("scheduler", schedulerBtn) + schedulerBtn.width / 2
        passAnchorX: passBtn.x + bar.shiftOf("pass", passBtn) + passBtn.width / 2
    }

    function toolHost(tool) {
        if (BarState.toolsOut.indexOf(tool) < 0)
            return foldTools
        return tool === "feeds" ? outFeeds : tool === "flashcards" ? outFlashcards
            : tool === "reminder" ? outReminder : tool === "notes" ? outNotes : outNotification
    }
    // The centre of a tool's button on screen.
    function toolX(tool) {
        const host = toolHost(tool)
        const centre = tool === "notification" ? host.notifyCenterX
            : tool === "feeds" ? host.feedsCenterX : tool === "flashcards" ? host.flashcardsCenterX
            : tool === "reminder" ? host.reminderCenterX : host.notesCenterX
        return centre + shiftOf(host === foldTools ? "tools" : "tool:" + tool, host)
    }
    function toolHovered(tool) {
        const host = toolHost(tool)
        return tool === "notification" ? host.notifyHovered : tool === "feeds" ? host.feedsHovered
            : tool === "flashcards" ? host.flashcardsHovered
            : tool === "reminder" ? host.reminderHovered : host.notesHovered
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
        : bar.toolHovered("reminder") ? "reminder"
        : bar.toolHovered("notification") ? "notification"
        : bar.toolHovered("notes") ? "notes"
        : bar.toolHovered("feeds") ? "feeds"
        : bar.toolHovered("flashcards") ? "flashcards"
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
        pointerTarget !== "" || barHover.hovered || popup.hovered || popup.bluetoothMenuOpen
        || popup.holdOpen || FeedData.videoFullscreen

    // Hovering opens (or switches) a popup only after the pointer has rested
    // on the icon, so passing over it by accident does nothing. Clicks don't
    // wait. Leaving the icon first cancels.
    onPointerTargetChanged: {
        openTimer.stop()
        if (pointerTarget !== "") {
            hideTimer.stop()
            if (popup.target !== pointerTarget)
                openTimer.restart()
        }
    }

    Timer {
        id: openTimer
        interval: BarState.popupOpenDelay
        onTriggered: {
            if (bar.pointerTarget !== "")
                popup.target = bar.pointerTarget
        }
    }

    // Leaving both the popup and the bar closes after popupCloseDelay, a brief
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
        transform: Shift { name: "pass"; target: passBtn }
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
        transform: Shift { name: "network"; target: networkBtn }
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
        transform: Shift { name: "vpn"; target: vpnBtn }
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
        transform: Shift { name: "system"; target: systemBtn }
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
        transform: Shift { name: "bluetooth"; target: bluetoothBtn }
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
        transform: Shift { name: "monitor"; target: monitorBtn }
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
        transform: Shift { name: "tray"; target: tray }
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
        transform: Shift { name: "power"; target: powerBtn }
        visible: BarState.showPower
        width: BarState.showPower ? implicitWidth : 0
        onClicked: popup.openClick("power")
        onRightClicked: popup.pinClick("power")
        anchors {
            right: parent.right
            rightMargin: BarState.showPower ? 12 : 0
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
            closePopupIfHidden("reminder", false)
            closePopupIfHidden("notes", false)
            closePopupIfHidden("feeds", false)
            closePopupIfHidden("flashcards", false)
            closePopupIfHidden("notification", false)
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
        }
        function onShowNotesChanged() {
            bar.closePopupIfHidden("notes", BarState.showTools && BarState.showNotes)
        }
        function onShowFlashcardsChanged() {
            bar.closePopupIfHidden("flashcards", BarState.showTools && BarState.showFlashcards)
        }
        function onShowFeedsChanged() {
            bar.closePopupIfHidden("feeds", BarState.showTools && BarState.showFeeds)
        }
        function onShowNotificationsChanged() {
            bar.closePopupIfHidden("notification", BarState.showTools && BarState.showNotifications)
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
        x: trigger.x + bar.shiftOf(name, trigger) + trigger.width - width + 2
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
        x: clock.x + bar.shiftOf("clock", clock) + clock.dateTextRight - 4
        y: BarState.bottomDocked ? clock.y + clock.height - height - 5 : clock.y + 5
    }

    PinBadge {
        shown: BarState.showClock && popup.isPinned("clock")
        onClicked: popup.togglePin("clock")
        x: clock.x + bar.shiftOf("clock", clock) + clock.timeTextRight - 4
        y: BarState.bottomDocked ? clock.y + clock.height - height - 5 : clock.y + 5
    }

    PinBadge {
        shown: BarState.showTools && BarState.showReminder && popup.isPinned("reminder") && bar.toolHost("reminder").progress > 0.6
        onClicked: popup.togglePin("reminder")
        x: bar.toolX("reminder") + 13 - width + 2
        y: BarState.bottomDocked
            ? foldTools.y + foldTools.height - height + 2 : foldTools.y - 2
    }

    PinBadge {
        shown: BarState.showTools && BarState.showNotes && popup.isPinned("notes") && bar.toolHost("notes").progress > 0.6
        onClicked: popup.togglePin("notes")
        x: bar.toolX("notes") + 13 - width + 2
        y: BarState.bottomDocked
            ? foldTools.y + foldTools.height - height + 2 : foldTools.y - 2
    }

    PinBadge {
        shown: BarState.showTools && BarState.showFeeds && popup.isPinned("feeds") && bar.toolHost("feeds").progress > 0.6
        onClicked: popup.togglePin("feeds")
        x: bar.toolX("feeds") + 13 - width + 2
        y: BarState.bottomDocked
            ? foldTools.y + foldTools.height - height + 2 : foldTools.y - 2
    }

    PinBadge {
        shown: BarState.showTools && BarState.showFlashcards && popup.isPinned("flashcards") && bar.toolHost("flashcards").progress > 0.6
        onClicked: popup.togglePin("flashcards")
        x: bar.toolX("flashcards") + 13 - width + 2
        y: BarState.bottomDocked
            ? foldTools.y + foldTools.height - height + 2 : foldTools.y - 2
    }

    PinBadge {
        shown: BarState.showTools && BarState.showNotifications && popup.isPinned("notification") && bar.toolHost("notification").progress > 0.6
        onClicked: popup.togglePin("notification")
        x: bar.toolX("notification") + 13 - width + 2
        y: BarState.bottomDocked
            ? foldTools.y + foldTools.height - height + 2 : foldTools.y - 2
    }

    // Edit mode: a handle over each icon takes the drag, so the icon itself
    // doesn't react while it is being arranged.
    Repeater {
        model: bar.settingsShortcutShown ? bar.movable : []
        delegate: Rectangle {
            id: handle
            required property var modelData
            readonly property Item target: modelData.item
            z: bar.dragName === modelData.name ? 89 : 80
            visible: target.visible && target.width > 0
            // An open "<" group is dragged by its button; its tools have their
            // own handles.
            readonly property bool group: modelData.name === "tools"
            readonly property real grab: group ? Math.min(26, target.width) : target.width
            x: target.x + bar.shiftOf(modelData.name, target) + target.width - grab - 2
            anchors.verticalCenter: parent.verticalCenter
            width: grab + 4
            Behavior on x {
                enabled: bar.sliding && bar.dragName !== handle.modelData.name
                NumberAnimation { duration: 220; easing.type: Easing.OutCubic }
            }
            height: 32
            radius: 10
            color: Theme.alpha(Theme.accent, grip.pressed ? 0.3 : 0.1)
            border.width: 1
            border.color: Theme.alpha(Theme.accent, 0.6)

            MouseArea {
                id: grip
                anchors.fill: parent
                hoverEnabled: true
                preventStealing: true
                cursorShape: pressed ? Qt.ClosedHandCursor : Qt.OpenHandCursor
                property real from: 0
                property bool moved: false
                // Positions are read in the bar's coordinates: the handle
                // itself moves under the pointer.
                onPressed: mouse => {
                    from = mapToItem(bar.contentItem, mouse.x, 0).x
                    bar.shiftStart = bar.shiftOf(handle.modelData.name, handle.target)
                    moved = false
                }
                onPositionChanged: mouse => {
                    if (!pressed)
                        return
                    const delta = mapToItem(bar.contentItem, mouse.x, 0).x - from
                    if (!moved && Math.abs(delta) < 4)
                        return
                    moved = true
                    const left = Math.max(0, Math.min(handle.target.x + bar.shiftStart + delta,
                        bar.width - handle.target.width))
                    bar.dragLeft = left
                    bar.dragName = handle.modelData.name
                }
                onReleased: {
                    if (moved)
                        bar.drop(handle.modelData.name, handle.target)
                    else if (handle.group)
                        BarState.toolsOpen = !BarState.toolsOpen
                }
                onCanceled: bar.dragName = ""
            }
        }
    }

    // Handles for the tools inside the open group: drag along it to reorder,
    // or away from it to put the tool on the bar by itself.
    Repeater {
        model: bar.settingsShortcutShown && BarState.toolsOpen && foldTools.visible ? foldTools.tools : []
        delegate: Rectangle {
            id: toolHandle
            required property string modelData
            required property int index
            property real dragged: -1
            readonly property real home: foldTools.x + bar.shiftOf("tools", foldTools)
                + foldTools.stripLeft + index * 32
            z: dragged >= 0 ? 89 : 81
            x: (dragged >= 0 ? dragged : home) - 2
            anchors.verticalCenter: parent.verticalCenter
            width: 30
            height: 30
            radius: 15
            color: Theme.alpha(Theme.accent, toolGrip.pressed ? 0.45 : 0.14)
            border.width: 1
            border.color: Theme.accent
            Icon {
                anchors.centerIn: parent
                visible: toolHandle.dragged >= 0
                name: ({ feeds: "rss", flashcards: "cards", reminder: "timer", notes: "edit",
                    notification: "bell" })[toolHandle.modelData]
                size: 14
                color: Theme.text
            }

            MouseArea {
                id: toolGrip
                anchors.fill: parent
                preventStealing: true
                cursorShape: pressed ? Qt.ClosedHandCursor : Qt.OpenHandCursor
                property real from: 0
                property real start: 0
                onPressed: mouse => {
                    from = mapToItem(bar.contentItem, mouse.x, 0).x
                    start = toolHandle.home
                }
                onPositionChanged: mouse => {
                    const delta = mapToItem(bar.contentItem, mouse.x, 0).x - from
                    if (pressed && (toolHandle.dragged >= 0 || Math.abs(delta) >= 4))
                        toolHandle.dragged = Math.max(0, Math.min(start + delta, bar.width - 26))
                }
                onReleased: {
                    const left = toolHandle.dragged, tool = toolHandle.modelData
                    toolHandle.dragged = -1
                    if (left < 0)
                        return
                    // Changing the list removes this handle, so do it afterwards.
                    Qt.callLater(() => bar.overGroup(left + 13)
                        ? bar.intoGroup(tool, left + 13) : bar.outOfGroup(tool, left))
                }
                onCanceled: toolHandle.dragged = -1
            }
        }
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
