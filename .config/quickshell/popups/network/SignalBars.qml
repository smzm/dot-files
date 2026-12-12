import QtQuick
import "../../common"

// Four signal bars. Each bar grows from a stub and fades its gradient in as
// the strength passes its step, so a changing signal glides.
Item {
    id: root

    property real strength: 0      // 0 to 100
    property bool lit: true        // false greys it out
    property real barWidth: 3
    property real gap: 2

    implicitWidth: 4 * barWidth + 3 * gap
    implicitHeight: 18

    Repeater {
        model: 4
        Item {
            id: bar
            required property int index
            readonly property bool on: root.strength > index * 25 + 3
            x: index * (root.barWidth + root.gap)
            width: root.barWidth
            height: root.height
            Rectangle {
                anchors.bottom: parent.bottom
                width: parent.width
                height: 6 + bar.index * (root.height - 6) / 3
                radius: width / 2
                color: "#26FFFFFF"
            }
            Rectangle {
                anchors.bottom: parent.bottom
                width: parent.width
                height: 6 + bar.index * (root.height - 6) / 3
                radius: width / 2
                opacity: bar.on ? 1 : 0
                scale: bar.on ? 1 : 0.7
                transformOrigin: Item.Bottom
                gradient: Gradient {
                    GradientStop { position: 0; color: root.lit ? Theme.tint(0, 0) : Theme.text }
                    GradientStop { position: 1; color: root.lit ? Theme.tint(0, 1) : Theme.textMuted }
                }
                Behavior on opacity { NumberAnimation { duration: 260 } }
                Behavior on scale { NumberAnimation { duration: 320; easing.type: Easing.OutBack } }
            }
        }
    }
}
