import QtQuick
import "../../common"

// Network icon in the bar: wired, Wi-Fi strength, or off. A warm tint and a
// dot mean the link is up but the internet is not reachable.
Rectangle {
    id: root

    readonly property alias hovered: mouse.containsMouse
    // Left-click opens the popup; right-click pins or unpins it.
    signal clicked()
    signal rightClicked()
    readonly property var dev: NetworkData.primary
    readonly property int signalLevel: NetworkData.activeNetwork ? NetworkData.activeNetwork.signal : 100
    readonly property string glyph: !dev ? "wifioff"
        : dev.type === "ethernet" ? "ethernet"
        : signalLevel < 34 ? "wifi1" : signalLevel < 67 ? "wifi2" : "wifi"
    readonly property color ink: !dev ? Theme.textMuted
        : NetworkData.connectivity === "full" || NetworkData.connectivity === "unknown"
        ? Theme.text : Theme.tint(1, 0.3)

    readonly property bool working: NetworkData.busy !== ""
    // Linked but the internet is not reachable (or a sign-in page is in the way).
    readonly property bool trouble: dev !== null
        && NetworkData.connectivity !== "full" && NetworkData.connectivity !== "unknown"

    implicitWidth: 30
    implicitHeight: 26
    radius: height / 2
    color: hovered ? Theme.surfaceHover : Theme.surface
    scale: mouse.pressed ? 0.94 : 1
    Behavior on color { ColorAnimation { duration: 110 } }
    Behavior on scale { NumberAnimation { duration: 90 } }

    Item {
        id: glyphs
        anchors.fill: parent
        Repeater {
            model: ["ethernet", "wifi", "wifi2", "wifi1", "wifioff"]
            delegate: Icon {
                required property string modelData
                readonly property bool on: root.glyph === modelData
                anchors.centerIn: parent
                name: modelData
                size: 16
                color: root.ink
                opacity: on ? 1 : 0
                scale: on ? 1 : 0.6
                visible: opacity > 0.01
                Behavior on color { ColorAnimation { duration: 300 } }
                Behavior on opacity { NumberAnimation { duration: 220 } }
                Behavior on scale { NumberAnimation { duration: 320; easing.type: Easing.OutBack } }
            }
        }
    }

    // While something is changing the glyph breathes.
    SequentialAnimation {
        id: breathe
        running: root.working
        loops: Animation.Infinite
        onRunningChanged: if (!running) glyphs.opacity = 1
        NumberAnimation { target: glyphs; property: "opacity"; to: 0.35; duration: 450; easing.type: Easing.InOutSine }
        NumberAnimation { target: glyphs; property: "opacity"; to: 1; duration: 450; easing.type: Easing.InOutSine }
    }

    // A small dot when the link is up but the internet is not.
    Rectangle {
        x: parent.width - 10
        y: BarState.bottomDocked ? parent.height - height - 3 : 3
        width: 6; height: 6; radius: 3
        color: Theme.tint(NetworkData.connectivity === "limited" ? 2 : 1, 0.3)
        opacity: root.trouble ? 1 : 0
        scale: root.trouble ? 1 : 0.2
        Behavior on opacity { NumberAnimation { duration: 240 } }
        Behavior on scale { NumberAnimation { duration: 320; easing.type: Easing.OutBack } }
        Behavior on color { ColorAnimation { duration: 300 } }
    }

    // Package meter under the icon once the warning level is reached.
    Rectangle {
        anchors.horizontalCenter: parent.horizontalCenter
        y: BarState.bottomDocked ? 1 : parent.height - height - 1
        width: 16 * Math.min(1, UsageData.percent / 100)
        Behavior on width { NumberAnimation { duration: 600; easing.type: Easing.OutCubic } }
        height: 2
        radius: 1
        opacity: UsageData.level > 0 ? 1 : 0
        gradient: Gradient {
            orientation: Gradient.Horizontal
            GradientStop { position: 0; color: Theme.tint(UsageData.level, 0) }
            GradientStop { position: 1; color: Theme.tint(UsageData.level, 1) }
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
