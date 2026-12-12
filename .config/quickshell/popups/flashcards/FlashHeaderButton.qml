import QtQuick
import "../../common"

// A round header button whose glyph can change: every glyph in `icons` is
// stacked in the same spot, and the chosen one fades and turns in while the
// old one turns out. `shown` fades the whole button without moving its slot.
Item {
    id: root

    property var icons: []
    property string icon: ""
    property bool shown: true
    property bool spinning: false
    property real size: 30
    property real iconSize: 15
    property color iconColor: Theme.text

    readonly property alias hovered: mouse.containsMouse
    signal clicked()

    implicitWidth: size
    implicitHeight: size
    opacity: shown ? (enabled ? 1 : 0.35) : 0
    scale: shown ? 1 : 0.7
    visible: opacity > 0.01

    Behavior on opacity { NumberAnimation { duration: 200; easing.type: Easing.OutCubic } }
    Behavior on scale { NumberAnimation { duration: 260; easing.type: Easing.OutBack } }

    Rectangle {
        anchors.fill: parent
        radius: width / 2
        antialiasing: true
        scale: mouse.pressed ? 0.92 : 1
        color: root.hovered && root.enabled ? Theme.surfaceHover : "transparent"
        Behavior on color { ColorAnimation { duration: 110 } }
        Behavior on scale { NumberAnimation { duration: 90 } }
    }

    Item {
        id: glyphs
        anchors.centerIn: parent
        width: root.iconSize
        height: root.iconSize

        RotationAnimation on rotation {
            from: 0
            to: 360
            duration: 900
            loops: Animation.Infinite
            running: root.spinning
            onRunningChanged: {
                if (!running)
                    glyphs.rotation = 0
            }
        }

        Repeater {
            model: root.icons
            delegate: Icon {
                required property string modelData
                readonly property bool on: root.icon === modelData
                anchors.centerIn: parent
                name: modelData
                size: root.iconSize
                strokeWidth: 2.1
                color: root.iconColor
                opacity: on ? 1 : 0
                scale: on ? 1 : 0.55
                rotation: on ? 0 : -50
                visible: opacity > 0.01
                Behavior on opacity { NumberAnimation { duration: 200 } }
                Behavior on scale { NumberAnimation { duration: 300; easing.type: Easing.OutBack } }
                Behavior on rotation { NumberAnimation { duration: 300; easing.type: Easing.OutCubic } }
            }
        }
    }

    MouseArea {
        id: mouse
        anchors.fill: parent
        enabled: root.enabled && root.shown
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        onClicked: root.clicked()
    }
}
