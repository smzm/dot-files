import QtQuick

// A round icon button. `primary` makes it a solid light circle (play/pause).
Item {
    id: root

    property string icon: "play"
    property real size: 36
    property real iconSize: 18
    property bool primary: false
    // A soft filled circle, for actions that should read as buttons
    property bool tonal: false
    property bool spinning: false
    property color iconColor: Theme.text

    readonly property alias hovered: mouse.containsMouse
    signal clicked()

    // A stopped spin must not leave the next icon tilted.
    onSpinningChanged: if (!spinning) glyph.rotation = 0

    implicitWidth: size
    implicitHeight: size
    opacity: enabled ? 1 : 0.35

    Rectangle {
        anchors.fill: parent
        radius: width / 2
        antialiasing: true
        scale: mouse.pressed ? 0.92 : 1
        color: root.primary
            ? (root.hovered ? "#FFFFFF" : "#F5F5F7")
            : root.hovered ? Theme.surfaceHover
            : root.tonal ? Theme.surface : "transparent"

        Behavior on color { ColorAnimation { duration: 110 } }
        Behavior on scale { NumberAnimation { duration: 90 } }
    }

    Icon {
        id: glyph
        anchors.centerIn: parent
        name: root.icon
        size: root.iconSize
        color: root.primary ? "#1C1C1E" : root.iconColor

        RotationAnimation on rotation {
            from: 0
            to: 360
            duration: 900
            loops: Animation.Infinite
            running: root.spinning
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
