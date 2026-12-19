import QtQuick
import "../../common"

// The power icon at the far right of the bar. Hover for power actions and
// power saving settings. The glyph warms to the danger colour on hover, so
// the button reads as the one that can end the session.
Rectangle {
    id: root

    readonly property alias hovered: mouse.containsMouse
    // Left-click opens the popup; right-click pins or unpins it.
    signal clicked()
    signal rightClicked()

    implicitWidth: 30
    implicitHeight: 26
    radius: height / 2
    color: hovered ? Theme.surfaceHover : Theme.surface

    Behavior on color { ColorAnimation { duration: 110 } }

    Icon {
        anchors.centerIn: parent
        name: "power"
        size: 16
        strokeWidth: 2
        color: root.hovered ? Theme.critical : Theme.text

        Behavior on color {
            ColorAnimation { duration: 160; easing.type: Easing.OutCubic }
        }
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
