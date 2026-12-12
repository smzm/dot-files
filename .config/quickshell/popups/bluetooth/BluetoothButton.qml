import QtQuick
import Quickshell.Bluetooth
import "../../common"

// The Bluetooth icon in the bar. Hover for the device list. The glyph is
// muted while Bluetooth is off and accent-coloured while a device is connected.
Rectangle {
    id: root

    readonly property alias hovered: mouse.containsMouse
    // Left-click opens the popup; right-click pins or unpins it.
    signal clicked()
    signal rightClicked()

    readonly property var adapter: Bluetooth.defaultAdapter
    readonly property bool powered: adapter !== null && adapter.enabled
    readonly property bool linked: powered
        && Bluetooth.devices.values.some(d => d.connected)

    implicitWidth: 30
    implicitHeight: 26
    radius: height / 2
    color: hovered ? Theme.surfaceHover : Theme.surface

    Behavior on color { ColorAnimation { duration: 110 } }

    Icon {
        anchors.centerIn: parent
        name: "bluetooth"
        size: 16
        strokeWidth: 2
        color: root.linked ? Theme.accent
            : root.powered ? Theme.text : Theme.textMuted

        Behavior on color { ColorAnimation { duration: 140 } }
    }

    MouseArea {
        id: mouse
        anchors.fill: parent
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        acceptedButtons: Qt.LeftButton | Qt.RightButton
        onClicked: mouse => {
            if (mouse.button === Qt.RightButton)
                root.rightClicked()
            else
                root.clicked()
        }
    }
}
