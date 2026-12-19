import QtQuick
import ".."

// A labelled button. kind: "primary" (accent), "tonal" (soft) or "plain".
Rectangle {
    id: root

    property string label: ""
    property string icon: ""
    property string kind: "tonal"

    readonly property alias hovered: mouse.containsMouse
    signal clicked()

    readonly property color ink: kind === "primary" ? "#FFFFFF" : Theme.text

    implicitHeight: 38
    implicitWidth: row.implicitWidth + 32
    radius: 11
    antialiasing: true
    opacity: enabled ? 1 : 0.4
    scale: mouse.pressed ? 0.98 : 1
    color: kind === "primary" ? (hovered ? "#2A93FF" : Theme.accent)
        : hovered ? Theme.surfaceHover
        : kind === "plain" ? "transparent" : Theme.surface

    Behavior on color { ColorAnimation { duration: 120 } }
    Behavior on scale { NumberAnimation { duration: 90 } }

    Row {
        id: row
        anchors.centerIn: parent
        spacing: 8

        Icon {
            visible: root.icon !== ""
            anchors.verticalCenter: parent.verticalCenter
            name: root.icon
            size: 16
            color: root.ink
        }
        Text {
            anchors.verticalCenter: parent.verticalCenter
            text: root.label
            color: root.ink
            font.family: Theme.font
            font.pixelSize: 12 * Theme.fontScale
            font.weight: Font.DemiBold
        }
    }

    MouseArea {
        id: mouse
        anchors.fill: parent
        enabled: root.enabled
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        onClicked: root.clicked()
    }
}
