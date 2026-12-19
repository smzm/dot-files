import QtQuick
import ".."

// The main action button: a soft gradient that brightens on hover, presses
// in, and can show a spinner while its work runs. tone 0 is calm, 2 is
// destructive (see Theme.tint).
Rectangle {
    id: root

    property string label: ""
    property string icon: ""
    property int tone: 0
    property bool busy: false

    readonly property alias hovered: mouse.containsMouse
    signal clicked()

    implicitHeight: 38
    implicitWidth: row.implicitWidth + 36
    radius: 11
    antialiasing: true
    scale: mouse.pressed ? 0.97 : 1
    opacity: enabled ? 1 : 0.4
    Behavior on scale { NumberAnimation { duration: 90 } }
    Behavior on opacity { NumberAnimation { duration: 180 } }

    property real lift: hovered ? 1 : 0
    Behavior on lift { NumberAnimation { duration: 160 } }

    gradient: Gradient {
        orientation: Gradient.Horizontal
        GradientStop { position: 0; color: Theme.tint(root.tone, 0.3 - root.lift * 0.3) }
        GradientStop { position: 1; color: Theme.tint(root.tone, 1 - root.lift * 0.3) }
    }

    Row {
        id: row
        anchors.centerIn: parent
        spacing: 8
        Icon {
            id: actionIcon
            anchors.verticalCenter: parent.verticalCenter
            visible: root.icon !== "" || root.busy
            name: root.busy ? "spinner" : root.icon
            size: 15
            color: "#FFFFFF"

            RotationAnimation {
                target: actionIcon
                property: "rotation"
                from: 0
                to: 360
                duration: 900
                loops: Animation.Infinite
                running: root.busy
                // Do not leave a partial turn on the icon after the busy
                // state ends; the next static glyph (for example, VPN X)
                // must always return to its designed orientation.
                onRunningChanged: {
                    if (!running)
                        actionIcon.rotation = 0
                }
            }
        }
        Text {
            anchors.verticalCenter: parent.verticalCenter
            text: root.label
            color: "#FFFFFF"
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
