import Quickshell
import QtQuick
import Quickshell.Wayland
import "widgets"

PanelWindow {
    id: bar

    required property var modelData
    screen: modelData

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
    }

    // Weather pill, left of the clock
    Weather {
        id: weather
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
        anchors {
            left: clock.right
            leftMargin: 18
            verticalCenter: parent.verticalCenter
        }
    }

    // One popup window for the weather, the calendar, the world clock, the
    // media player, the monitor settings, Bluetooth, the reminders and the
    // notification switch.
    PopupHost {
        id: popup
        screen: modelData
        triggerHovered: media.hovered

        // Every popup is centered under its own trigger. These are absolute
        // X positions inside the screen-wide PopupHost surface.
        weatherAnchorX: weather.x + weather.width / 2
        calendarAnchorX: clock.x + clock.dateCenterX
        clockAnchorX: clock.x + clock.timeCenterX
        mediaAnchorX: media.x + media.width / 2
        reminderAnchorX: foldTools.reminderCenterX
        notificationAnchorX: foldTools.notifyCenterX
        monitorAnchorX: monitorBtn.x + monitorBtn.width / 2
        systemAnchorX: systemBtn.x + systemBtn.width / 2
        bluetoothAnchorX: bluetoothBtn.x + bluetoothBtn.width / 2
        powerAnchorX: powerBtn.x + powerBtn.width / 2
        networkAnchorX: networkBtn.x + networkBtn.width / 2
    }

    // Which trigger the cursor is on: the time opens the world clock, the
    // date the calendar, the weather pill the weather, the music icon the
    // player. If several ever report hover, the first match wins, so there
    // is always one answer.
    readonly property string pointerTarget: MediaData.popupPinned ? "media"
        : clock.timeHovered ? "clock"
        : clock.dateHovered ? "calendar"
        : weather.hovered ? "weather"
        : foldTools.reminderHovered ? "reminder"
        : foldTools.notifyHovered ? "notification"
        : networkBtn.hovered ? "network"
        : monitorBtn.hovered ? "monitor"
        : systemBtn.hovered ? "system"
        : bluetoothBtn.hovered ? "bluetooth"
        : powerBtn.hovered ? "power"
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
            if (!MediaData.popupPinned)
                popup.target = ""
            interval = 500
        }
    }

    Component.onCompleted: {
        if (MediaData.popupPinned)
            popup.target = "media"
    }

    // Internet group: network manager and VPN, set apart from the system group.
    NetworkButton {
        id: networkBtn
        anchors {
            right: vpnBtn.left
            rightMargin: 8
            verticalCenter: parent.verticalCenter
        }
    }

    VpnButton {
        id: vpnBtn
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
        anchors {
            right: bluetoothBtn.left
            rightMargin: 8
            verticalCenter: parent.verticalCenter
        }
    }

    BluetoothButton {
        id: bluetoothBtn
        anchors {
            right: monitorBtn.left
            rightMargin: 8
            verticalCenter: parent.verticalCenter
        }
    }

    MonitorButton {
        id: monitorBtn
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
        anchors {
            right: parent.right
            rightMargin: 12
            verticalCenter: parent.verticalCenter
        }
    }
}
