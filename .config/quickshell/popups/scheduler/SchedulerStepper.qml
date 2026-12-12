import QtQuick
import "../../common"

// "–  07:00  +" hour stepper that wraps around midnight and never lands on
// `avoid` (so a sleep range can't collapse to zero length).
Item {
    id: root

    property int value: 0
    property int avoid: -1
    signal stepped(int hour)

    width: 26 + 4 + 56 + 4 + 26
    height: 26
    opacity: enabled ? 1 : 0.4

    function step(delta) {
        let v = (value + delta + 24) % 24
        if (v === avoid)
            v = (v + delta + 24) % 24
        stepped(v)
    }

    component StepButton: Rectangle {
        id: btn
        property int delta: 1
        property Item owner: null
        width: 26; height: 26
        radius: 8
        color: area.containsMouse ? Theme.alpha(Theme.accent, 0.25) : Theme.alpha(Theme.text, 0.07)
        border.width: 1
        border.color: Theme.alpha(Theme.text, 0.1)
        scale: area.pressed ? 0.92 : 1
        Behavior on color { ColorAnimation { duration: 110 } }
        Behavior on scale { NumberAnimation { duration: 80 } }

        Icon {
            anchors.centerIn: parent
            visible: btn.delta > 0
            name: "plus"
            size: 12
            strokeWidth: 2.4
            color: Theme.text
        }
        Rectangle {
            anchors.centerIn: parent
            visible: btn.delta < 0
            width: 9; height: 2; radius: 1
            color: Theme.text
        }
        MouseArea {
            id: area
            anchors.fill: parent
            hoverEnabled: true
            enabled: btn.owner !== null && btn.owner.enabled
            cursorShape: Qt.PointingHandCursor
            onClicked: btn.owner.step(btn.delta)
        }
    }

    StepButton { x: 0; delta: -1; owner: root }

    Text {
        font.hintingPreference: Font.PreferDefaultHinting
        renderType: Text.NativeRendering
        x: 26 + 4
        width: 56
        height: 26
        horizontalAlignment: Text.AlignHCenter
        verticalAlignment: Text.AlignVCenter
        text: (root.value < 10 ? "0" : "") + root.value + ":00"
        color: Theme.text
        font.family: Theme.font
        font.pixelSize: 12 * Theme.fontScale
        font.weight: Font.DemiBold
    }

    StepButton { x: 26 + 4 + 56 + 4; delta: 1; owner: root }
}
