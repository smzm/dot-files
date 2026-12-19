import QtQuick
import "../../common"

// The notification card of the shared popup: shows whether notifications are
// silent and lets the person switch them. If the switch cannot be used, it says
// why instead of just looking disabled.
Rectangle {
    id: card

    property bool active: false

    implicitWidth: 340
    implicitHeight: body.implicitHeight + 32
    radius: 18
    color: Theme.bg
    border.width: 1
    border.color: Theme.border

    function reset() {
        NotifyData.refresh()
    }

    onActiveChanged: {
        if (active)
            NotifyData.refresh()
    }

    Column {
        id: body

        x: 16
        y: 16
        width: parent.width - 32
        spacing: 12

        // ---- header ----
        Item {
            width: parent.width
            height: 30

            Rectangle {
                id: badge

                width: 30
                height: 30
                radius: 10
                color: NotifyData.silent ? "#33FFD60A" : "#330A84FF"

                Behavior on color { ColorAnimation { duration: 160 } }

                Icon {
                    anchors.centerIn: parent
                    name: NotifyData.silent ? "belloff" : "bell"
                    size: 16
                    strokeWidth: 2
                    color: NotifyData.silent ? Theme.warning : Theme.accent

                    Behavior on color { ColorAnimation { duration: 160 } }
                }
            }

            Text {
                anchors { left: badge.right; leftMargin: 10; verticalCenter: parent.verticalCenter }
                text: "Notifications"
                color: Theme.text
                font.family: Theme.font
                font.pixelSize: 14 * Theme.fontScale
                font.weight: Font.DemiBold
            }

            Text {
                anchors { right: parent.right; verticalCenter: parent.verticalCenter }
                visible: NotifyData.daemon !== ""
                text: NotifyData.daemon
                color: Theme.textMuted
                font.family: Theme.font
                font.pixelSize: 11 * Theme.fontScale
            }
        }

        // ---- do not disturb ----
        Rectangle {
            width: parent.width
            height: 56
            radius: 13
            color: Theme.surface
            opacity: NotifyData.available ? 1 : 0.55

            Behavior on opacity { NumberAnimation { duration: 160 } }

            Column {
                anchors { left: parent.left; leftMargin: 14; right: sw.left; rightMargin: 12
                          verticalCenter: parent.verticalCenter }
                spacing: 2

                Text {
                    text: "Do not disturb"
                    color: Theme.text
                    font.family: Theme.font
                    font.pixelSize: 13 * Theme.fontScale
                    font.weight: Font.Medium
                }

                Text {
                    width: parent.width
                    text: NotifyData.silent ? "New notifications are hidden"
                                            : "Notifications appear as usual"
                    color: Theme.textMuted
                    font.family: Theme.font
                    font.pixelSize: 11 * Theme.fontScale
                    elide: Text.ElideRight
                }
            }

            Toggle {
                id: sw

                anchors { right: parent.right; rightMargin: 14; verticalCenter: parent.verticalCenter }
                on: NotifyData.silent
                enabled: NotifyData.available
                onToggled: NotifyData.toggle()
            }
        }

        // ---- status line: only shown when there is something to explain ----
        Text {
            width: parent.width
            height: 30
            visible: text !== ""
            wrapMode: Text.Wrap
            maximumLineCount: 2
            elide: Text.ElideRight
            verticalAlignment: Text.AlignTop
            color: NotifyData.error !== "" || (NotifyData.checked && !NotifyData.available)
                ? Theme.warning : Theme.textMuted
            font.family: Theme.font
            font.pixelSize: 11 * Theme.fontScale
            text: NotifyData.error !== "" ? NotifyData.error
                : !NotifyData.checked ? "Checking the notification daemon…"
                : !NotifyData.available ? NotifyData.reason
                : ""
        }
    }
}
