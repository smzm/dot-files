import QtQuick
import ".."

// An on/off switch.
Rectangle {
    id: toggle

    property bool on: false
    signal toggled(bool value)

    width: 38
    height: 22
    radius: 11
    color: on ? Theme.accent : "#33FFFFFF"
    antialiasing: true
    opacity: enabled ? 1 : 0.4

    Behavior on color { ColorAnimation { duration: 140 } }

    Rectangle {
        y: 2
        x: toggle.on ? parent.width - width - 2 : 2
        width: 18
        height: 18
        radius: 9
        antialiasing: true
        color: "#FFFFFF"

        Behavior on x { NumberAnimation { duration: 140; easing.type: Easing.OutCubic } }
    }

    MouseArea {
        anchors.fill: parent
        enabled: toggle.enabled
        cursorShape: Qt.PointingHandCursor
        onClicked: toggle.toggled(!toggle.on)
    }
}
