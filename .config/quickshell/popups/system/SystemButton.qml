import QtQuick
import "../../common"

// The system icon in the bar. Hover for live CPU, GPU, memory, disk and
// other statistics. The chip is white while temperatures are normal,
// turns yellow when a part runs warm, and red with a soft pulse when a part
// is close to its limit.
Rectangle {
    id: root

    readonly property alias hovered: mouse.containsMouse
    // Left-click opens the popup; right-click pins or unpins it.
    signal clicked()
    signal rightClicked()
    readonly property int level: SystemData.thermalLevel
    readonly property color thermalColor: level >= 2 ? Theme.critical
        : level >= 1 ? Theme.warning : Theme.text

    implicitWidth: 30
    implicitHeight: 26
    radius: height / 2
    color: hovered ? Theme.surfaceHover : Theme.surface

    Behavior on color { ColorAnimation { duration: 110 } }

    // A very soft halo that breathes at critical temperatures.
    Rectangle {
        id: glow

        anchors.centerIn: parent
        width: 24
        height: 24
        radius: 12
        color: root.level >= 2 ? Theme.critical : Theme.warning
        visible: root.level >= 1

        property real breath: 0
        opacity: root.level >= 2 ? 0.08 + breath * 0.18 : 0.08

        SequentialAnimation on breath {
            running: root.level >= 2
            // A few breaths, then steady: an endless pulse repaints the whole
            // bar at full frame rate just when the machine is already hot.
            loops: 3

            NumberAnimation {
                from: 0; to: 1; duration: 1100
                easing.type: Easing.InOutSine
            }
            NumberAnimation {
                from: 1; to: 0; duration: 1100
                easing.type: Easing.InOutSine
            }
        }
    }

    Icon {
        id: glyph

        anchors.centerIn: parent
        name: "chip"
        size: 16
        strokeWidth: 2
        color: root.thermalColor

        Behavior on color {
            ColorAnimation { duration: 420; easing.type: Easing.OutCubic }
        }

        // A small nudge whenever the icon enters a warmer state.
        SequentialAnimation on scale {
            id: bump
            running: false

            NumberAnimation {
                from: 1; to: 1.16; duration: 160
                easing.type: Easing.OutCubic
            }
            NumberAnimation {
                from: 1.16; to: 1; duration: 280
                easing.type: Easing.OutCubic
            }
        }
    }

    onLevelChanged: {
        if (level > 0)
            bump.restart()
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
