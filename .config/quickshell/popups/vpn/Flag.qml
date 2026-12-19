import QtQuick
import "../../common"

// A country as a round badge. The flag is the country's emoji; if the system
// has no emoji font the two letters of the country code are shown instead,
// and without a country a globe. A change of country pops in softly.
Item {
    id: root

    property string cc: ""
    property real size: 28
    // Draw the dark disc behind the flag.
    property bool disc: true
    property bool dim: false

    readonly property bool known: cc.length === 2
    readonly property bool emoji: known && VpnData.emojiFont

    implicitWidth: size
    implicitHeight: size

    Rectangle {
        anchors.fill: parent
        visible: root.disc
        radius: width / 2
        antialiasing: true
        color: "#26262A"
        border.width: 1
        border.color: "#22FFFFFF"
    }

    Item {
        id: face
        anchors.fill: parent
        opacity: root.dim ? 0.45 : 1
        Behavior on opacity { NumberAnimation { duration: 300 } }

        Text {
            anchors.centerIn: parent
            visible: root.emoji
            text: VpnData.flag(root.cc)
            font.pixelSize: root.size * 0.6
            renderType: Text.NativeRendering
        }
        Text {
            anchors.centerIn: parent
            visible: root.known && !root.emoji
            text: root.cc.toUpperCase()
            color: Theme.text
            font.family: Theme.font
            font.pixelSize: root.size * 0.34
            font.weight: Font.DemiBold
        }
        Icon {
            anchors.centerIn: parent
            visible: !root.known
            name: "globe"
            size: root.size * 0.52
            color: Theme.textMuted
        }

        transform: Scale {
            id: pop
            origin.x: root.width / 2
            origin.y: root.height / 2
            xScale: 1
            yScale: xScale
        }
    }

    onCcChanged: popIn.restart()
    ParallelAnimation {
        id: popIn
        NumberAnimation { target: pop; property: "xScale"; from: 0.5; to: 1; duration: 420; easing.type: Easing.OutBack }
        NumberAnimation { target: face; property: "opacity"; from: 0; to: root.dim ? 0.45 : 1; duration: 260 }
    }
}
