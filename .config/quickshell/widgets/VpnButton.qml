import QtQuick
import "../"

// VPN indicator: green while a tunnel is up. The manager card comes later.
Rectangle {
    implicitWidth: 30
    implicitHeight: 26
    radius: height / 2
    color: Theme.surface

    Icon {
        anchors.centerIn: parent
        name: "shield"
        size: 16
        color: NetworkData.vpn ? Theme.tint(0, 0) : Theme.textMuted
        Behavior on color { ColorAnimation { duration: 300 } }
    }
}
