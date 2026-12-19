import QtQuick
import "../../common"

// The monitor icon in the bar. Hover for the settings, scroll to change the
// brightness in 5% steps.
Rectangle {
    id: root

    property string screenName: ""

    readonly property alias hovered: mouse.containsMouse
    // Left-click opens the popup; right-click pins or unpins it.
    signal clicked()
    signal rightClicked()
    readonly property var mon: MonitorData.monitors[screenName] || null

    implicitWidth: 30
    implicitHeight: 26
    radius: height / 2
    color: hovered ? Theme.surfaceHover : Theme.surface

    Behavior on color { ColorAnimation { duration: 110 } }

    Icon {
        anchors.centerIn: parent
        name: "monitor"
        size: 16
        strokeWidth: 2
        color: Theme.text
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

        onWheel: wheel => {
            if (!root.mon || !root.mon.brightnessSupported || root.mon.brightness === null)
                return
            MonitorData.setBrightness(root.screenName,
                root.mon.brightness + (wheel.angleDelta.y > 0 ? 5 : -5))
        }
    }
}
