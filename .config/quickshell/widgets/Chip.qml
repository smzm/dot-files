import QtQuick
import ".."

// A small selectable pill.
Rectangle {
    id: root

    property string label: ""
    property bool selected: false
    property string icon: ""

    signal clicked()

    implicitHeight: 28
    implicitWidth: row.implicitWidth + 22
    radius: 9
    antialiasing: true
    color: selected ? "#330A84FF" : mouse.containsMouse ? Theme.surfaceHover : Theme.surface
    border.width: 1
    border.color: selected ? Theme.accent : "transparent"

    Behavior on color { ColorAnimation { duration: 110 } }

    Row {
        id: row
        anchors.centerIn: parent
        spacing: 6

        Icon {
            visible: root.icon !== ""
            anchors.verticalCenter: parent.verticalCenter
            name: root.icon
            size: 13
            strokeWidth: 2.2
            color: root.selected ? Theme.accent : Theme.textMuted
        }

        Text {
            anchors.verticalCenter: parent.verticalCenter
            text: root.label
            color: root.selected ? Theme.text : Theme.textMuted
            font.family: Theme.font
            font.pixelSize: 11 * Theme.fontScale
        }
    }

    MouseArea {
        id: mouse
        anchors.fill: parent
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        onClicked: root.clicked()
    }
}
