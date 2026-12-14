import Quickshell
import QtQuick
import Quickshell.Wayland
import "widgets"

PanelWindow {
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
        anchors {
            left: clock.right
            leftMargin: 14
            verticalCenter: parent.verticalCenter
        }
    }

    // One popup window for the weather, the calendar, the world clock and
    // the media player.
    PopupHost {
        id: popup
        screen: modelData
        triggerHovered: media.hovered
    }

    // Which trigger the cursor is on: the time opens the world clock, the
    // date the calendar, the weather pill the weather, the music icon the
    // player. If several ever report hover, the first match wins, so there
    // is always one answer.
    readonly property string pointerTarget: MediaData.popupPinned ? "media"
        : clock.timeHovered ? "clock"
        : clock.dateHovered ? "calendar"
        : weather.hovered ? "weather"
        : media.hovered ? "media" : ""

    readonly property bool pointerInside:
        pointerTarget !== "" || popup.hovered

    // Switching triggers swaps the content straight away; nothing is
    // ever shown twice.
    onPointerTargetChanged: {
        if (pointerTarget !== "") {
            hideTimer.stop()
            popup.target = pointerTarget
            if (pointerTarget !== "media" && !MediaData.popupPinned && MediaData.browserVideoActive)
                MediaData.stopBrowserVideo(true)
        }
    }

    // Leaving everything only closes after a short grace period, so the
    // cursor can cross the gap between a trigger and the popup, or from
    // one trigger to the other.
    onPointerInsideChanged: {
        if (pointerInside)
            hideTimer.stop()
        else
            hideTimer.restart()
    }

    Timer {
        id: hideTimer
        interval: 300
        onTriggered: {
            if (!MediaData.popupPinned) {
                if (MediaData.browserVideoActive)
                    MediaData.stopBrowserVideo(true)
                popup.target = ""
            }
        }
    }

    Component.onCompleted: {
        if (MediaData.popupPinned)
            popup.target = "media"
    }

    // Right side
    Tray {
        anchors {
            right: parent.right
            rightMargin: 12
            verticalCenter: parent.verticalCenter
        }
    }
}
