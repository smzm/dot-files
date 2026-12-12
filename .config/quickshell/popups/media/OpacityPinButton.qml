import QtQuick
import "../../common"

Item {
    id: root

    property real size: 30
    readonly property alias hovered: mouse.containsMouse

    width: size
    height: size

    Rectangle {
        anchors.fill: parent
        radius: width / 2
        color: mouse.pressed ? Theme.surfaceHover
            : mouse.containsMouse ? Theme.surfaceHover : Theme.surface
        Behavior on color { ColorAnimation { duration: 110 } }
    }

    Icon {
        anchors.centerIn: parent
        name: "pin"
        size: 15
        color: MediaData.popupPinned ? Theme.accent : Theme.text
        opacity: mouse.containsMouse ? 0 : 1
        Behavior on opacity { NumberAnimation { duration: 120 } }
    }

    Text {
        anchors.centerIn: parent
        text: MediaData.popupOpacity + "%"
        color: Theme.text
        font.family: Theme.font
        font.pixelSize: 9
        font.weight: Font.DemiBold
        opacity: mouse.containsMouse ? 1 : 0
        Behavior on opacity { NumberAnimation { duration: 120 } }
    }

    property real wheelRemainder: 0

    MouseArea {
        id: mouse
        anchors.fill: parent
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        acceptedButtons: Qt.LeftButton
        onClicked: MediaData.togglePopupPinned()
        onWheel: wheel => {
            const raw = wheel.angleDelta.y !== 0
                ? wheel.angleDelta.y : wheel.pixelDelta.y * 3
            root.wheelRemainder += raw
            const steps = Math.trunc(root.wheelRemainder / 120)
            if (steps !== 0) {
                root.wheelRemainder -= steps * 120
                MediaData.adjustPopupOpacity(steps * 5)
            }
            wheel.accepted = true
        }
    }
}
