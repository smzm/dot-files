import QtQuick
import "../../common"

// Small rounded button used on the Settings page.
//
//   primary  filled with the accent colour
//   danger   red text/outline (for destructive actions)
//   confirm  needs a second click: the label turns into `confirmLabel`
//            with a draining bar, then triggers; it falls back by itself.
Rectangle {
    id: root

    property string text: ""
    property string icon: ""
    property string confirmLabel: "Sure?"
    property bool primary: false
    property bool danger: false
    property bool confirm: false
    property bool busy: false
    property int confirmTimeout: 3000
    readonly property bool armed: arming
    property bool arming: false
    property real progress: 1

    signal clicked()

    readonly property color tone: danger ? Theme.critical : Theme.accent
    readonly property bool hot: mouse.containsMouse && enabled

    implicitWidth: row.implicitWidth + 24
    implicitHeight: 28
    height: implicitHeight
    radius: 9
    opacity: enabled ? 1 : 0.4
    scale: mouse.pressed ? 0.96 : 1
    clip: true
    color: {
        if (arming)
            return Theme.alpha(Theme.critical, 0.28)
        if (primary)
            return hot ? "#2A93FF" : Theme.accent
        return hot ? Theme.alpha(tone, danger ? 0.22 : 0.2) : Theme.alpha(Theme.text, 0.07)
    }
    border.width: primary && !arming ? 0 : 1
    border.color: arming ? Theme.alpha(Theme.critical, 0.6)
        : (hot ? Theme.alpha(tone, 0.5) : Theme.alpha(Theme.text, 0.1))

    Behavior on color { ColorAnimation { duration: 120 } }
    Behavior on border.color { ColorAnimation { duration: 120 } }
    Behavior on scale { NumberAnimation { duration: 90 } }
    Behavior on implicitWidth { NumberAnimation { duration: 160; easing.type: Easing.OutCubic } }

    function disarm() {
        drain.stop()
        arming = false
        progress = 1
    }

    onEnabledChanged: if (!enabled) disarm()

    NumberAnimation {
        id: drain
        target: root
        property: "progress"
        from: 1
        to: 0
        duration: root.confirmTimeout
        onFinished: root.disarm()
    }

    Row {
        id: row
        anchors.centerIn: parent
        spacing: 6

        Icon {
            visible: root.icon !== "" && !root.busy
            anchors.verticalCenter: parent.verticalCenter
            name: root.icon
            size: 12
            strokeWidth: 2.2
            color: root.primary && !root.arming ? "white" : (root.arming ? Theme.critical : root.tone)
        }
        Icon {
            visible: root.busy
            anchors.verticalCenter: parent.verticalCenter
            name: "spinner"
            size: 12
            strokeWidth: 2.2
            color: root.primary ? "white" : root.tone
            RotationAnimator on rotation { running: root.busy; from: 0; to: 360; duration: 900; loops: Animation.Infinite }
        }
        Text {
            font.hintingPreference: Font.PreferDefaultHinting
            renderType: Text.NativeRendering
            anchors.verticalCenter: parent.verticalCenter
            text: root.arming ? root.confirmLabel : root.text
            color: root.arming ? Theme.critical
                : (root.primary ? "white" : (root.danger ? Theme.critical : Theme.text))
            font.family: Theme.font
            font.pixelSize: 10 * Theme.fontScale
            font.weight: Font.DemiBold
        }
    }

    Rectangle {
        anchors { left: parent.left; bottom: parent.bottom }
        height: 2
        width: parent.width * root.progress
        color: Theme.alpha(Theme.critical, 0.75)
        visible: root.arming
    }

    MouseArea {
        id: mouse
        anchors.fill: parent
        hoverEnabled: true
        enabled: root.enabled && !root.busy
        cursorShape: Qt.PointingHandCursor
        onClicked: {
            if (!root.confirm) {
                root.clicked()
            } else if (!root.arming) {
                root.arming = true
                root.progress = 1
                drain.restart()
            } else {
                root.disarm()
                root.clicked()
            }
        }
    }
}
