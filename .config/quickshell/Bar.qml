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
            leftMargin: 14
            verticalCenter: parent.verticalCenter
        }
    }

    // One popup window for the weather, the calendar, the world clock, the
    // media player, the monitor settings and Bluetooth.
    PopupHost {
        id: popup
        screen: modelData
        triggerHovered: media.hovered

        // The monitor card opens under its icon, at the right of the bar:
        // distance from the right screen edge to the middle of the icon.
        monitorAnchor: bar.width - (monitorBtn.x + monitorBtn.width / 2)
        bluetoothAnchor: bar.width - (bluetoothBtn.x + bluetoothBtn.width / 2)
    }

    // Which trigger the cursor is on: the time opens the world clock, the
    // date the calendar, the weather pill the weather, the music icon the
    // player. If several ever report hover, the first match wins, so there
    // is always one answer.
    readonly property string pointerTarget: MediaData.popupPinned ? "media"
        : clock.timeHovered ? "clock"
        : clock.dateHovered ? "calendar"
        : weather.hovered ? "weather"
        : monitorBtn.hovered ? "monitor"
        : bluetoothBtn.hovered ? "bluetooth"
        : media.hovered ? "media" : ""

    // A native Bluetooth context menu is outside the shared popup window's
    // hover region, but it is still part of the popup interaction.
    readonly property bool pointerInside:
        pointerTarget !== "" || popup.hovered || popup.bluetoothMenuOpen

    // Switching triggers swaps the content straight away; nothing is
    // ever shown twice.
    onPointerTargetChanged: {
        if (pointerTarget !== "") {
            hideTimer.stop()
            popup.target = pointerTarget
        }
    }

    // Leaving everything only closes after a short grace period, so the
    // cursor can cross the gap between a trigger and the popup, or from
    // one trigger to the other.
    onPointerInsideChanged: {
        if (pointerInside) {
            hideTimer.stop()
        } else {
            // Only approval of "Search for a similar upload" may extend
            // this one hide cycle. All ordinary popup exits remain 300 ms.
            const holdForSimilarSearch = MediaData.similarSearchPopupHoldPending
            MediaData.similarSearchPopupHoldPending = false
            hideTimer.interval = holdForSimilarSearch ? 5000 : 300
            hideTimer.restart()
        }
    }

    Timer {
        id: hideTimer
        interval: 300
        onTriggered: {
            if (!MediaData.popupPinned)
                popup.target = ""
            interval = 300
        }
    }

    Component.onCompleted: {
        if (MediaData.popupPinned)
            popup.target = "media"
    }

    // Right side: Bluetooth, then the monitor settings, then the system tray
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
            rightMargin: 14
            verticalCenter: parent.verticalCenter
        }
    }

    Tray {
        id: tray
        anchors {
            right: parent.right
            rightMargin: 12
            verticalCenter: parent.verticalCenter
            verticalCenterOffset: tray.pixelAlignedCenterOffset
        }
    }
}
