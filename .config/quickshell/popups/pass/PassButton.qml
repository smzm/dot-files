import QtQuick
import "../../common"

// Password icon in the bar. A closed lock while the store is locked, an open
// lock in the accent colour while it is unlocked. Like the other bar icons it
// opens its card on hover; clicking opens it too and right-click pins it open.
Rectangle {
    id: root

    readonly property alias hovered: mouse.containsMouse
    signal clicked()
    signal rightClicked()

    readonly property bool open: PassData.unlocked

    implicitWidth: 30
    implicitHeight: 26
    radius: height / 2
    color: hovered ? Theme.surfaceHover : Theme.surface
    scale: mouse.pressed ? 0.94 : 1

    Behavior on color { ColorAnimation { duration: 110 } }
    Behavior on scale { NumberAnimation { duration: 90 } }

    Repeater {
        model: [{ glyph: "lock", on: false }, { glyph: "unlock", on: true }]

        delegate: Icon {
            required property var modelData
            readonly property bool shown: root.open === modelData.on
            anchors.centerIn: parent
            name: modelData.glyph
            size: 16
            color: root.open ? Theme.accent : Theme.textMuted
            opacity: shown ? 1 : 0
            scale: shown ? 1 : 0.6
            visible: opacity > 0.01
            Behavior on opacity { NumberAnimation { duration: 200 } }
            Behavior on scale { NumberAnimation { duration: 300; easing.type: Easing.OutBack } }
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
