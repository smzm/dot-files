import Quickshell
import Quickshell.Wayland
import QtQuick
import "../../common"

// The message of a reminder that has come due. It slides away from whichever
// edge the bar occupies and stays until dismissed or snoozed. It is
// the shell's own window, so it shows even when notifications are silent.
PanelWindow {
    id: root

    required property var modelData

    readonly property var current: ReminderData.current
    // The last item, so the text stays while the card slides away.
    property var last: null

    onCurrentChanged: {
        if (current)
            last = current
    }

    screen: modelData
    anchors.top: !BarState.bottomDocked
    anchors.bottom: BarState.bottomDocked
    margins.top: BarState.bottomDocked ? 0 : 6
    margins.bottom: BarState.bottomDocked ? 6 : 0
    exclusionMode: ExclusionMode.Normal

    implicitWidth: 380
    // A fixed height, tall enough for the longest message (five lines). The
    // window is never resized while the card grows or shrinks, which is what
    // made it jump; only the card inside animates. The transparent rest of
    // the window is excluded from input by the mask below.
    implicitHeight: 200
    color: "transparent"

    visible: current !== null || card.opacity > 0.01
    mask: Region { item: card }

    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.namespace: "quickshell-reminder-toast"
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.None

    Rectangle {
        id: card

        width: root.implicitWidth
        implicitHeight: content.implicitHeight + 32
        height: implicitHeight
        radius: 18
        color: Theme.bg
        border.width: 1
        border.color: Theme.border
        opacity: root.current ? 1 : 0
        y: root.current
            ? (BarState.bottomDocked ? root.height - height : 0)
            : (BarState.bottomDocked ? root.height + 8 : -(implicitHeight + 8))

        Behavior on opacity { NumberAnimation { duration: 180 } }

        // Slides in quickly and settles; leaves a little faster than it came.
        Behavior on y {
            NumberAnimation {
                duration: root.current ? 320 : 220
                easing.type: root.current ? Easing.OutCubic : Easing.InCubic
            }
        }

        // A longer or shorter message (or the next reminder) grows or shrinks
        // the card smoothly instead of snapping.
        Behavior on height {
            enabled: root.current !== null && card.opacity > 0.99
            NumberAnimation { duration: 200; easing.type: Easing.OutCubic }
        }

        Column {
            id: content

            x: 16
            y: 16
            width: parent.width - 32
            spacing: 14

            Row {
                width: parent.width
                spacing: 12

                Rectangle {
                    id: badge

                    width: 36
                    height: 36
                    radius: 11
                    color: "#33FFD60A"

                    Icon {
                        anchors.centerIn: parent
                        name: "bell"
                        size: 19
                        strokeWidth: 2
                        color: Theme.warning
                    }
                }

                Column {
                    width: parent.width - badge.width - 12
                    spacing: 4

                    Text {
                        width: parent.width
                        text: ReminderData.fired.length > 1
                            ? "Reminder  ·  " + (ReminderData.fired.length - 1) + " more waiting"
                            : "Reminder"
                        color: Theme.textMuted
                        font.family: Theme.font
                        font.pixelSize: 11 * Theme.fontScale
                        elide: Text.ElideRight
                    }

                    Text {
                        width: parent.width
                        text: root.last ? root.last.text : ""
                        color: Theme.text
                        font.family: Theme.font
                        font.pixelSize: 14 * Theme.fontScale
                        font.weight: Font.Medium
                        wrapMode: Text.Wrap
                        maximumLineCount: 5
                        elide: Text.ElideRight
                    }
                }
            }

            Row {
                spacing: 8
                layoutDirection: Qt.RightToLeft
                width: parent.width

                Button {
                    implicitHeight: 34
                    label: "Dismiss"
                    kind: "primary"
                    onClicked: if (root.current) ReminderData.dismiss(root.current.id)
                }

                Button {
                    implicitHeight: 34
                    label: "Snooze 10 min"
                    icon: "timer"
                    onClicked: if (root.current) ReminderData.snooze(root.current.id, 10)
                }
            }
        }
    }
}
