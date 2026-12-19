import QtQuick
import "../common"

// The small pin that marks a bar button whose popup is pinned open. Right-
// clicking the badge also unpins; left-clicks continue through to the trigger.
Rectangle {
    id: root

    // Fades and pops in while the popup is pinned.
    property bool shown: false
    signal clicked()

    width: 14
    height: 14
    radius: 7
    antialiasing: true
    color: Theme.bg
    border.width: 1
    border.color: Theme.alpha(Theme.accent, 0.55)
    opacity: shown ? 1 : 0
    scale: shown ? 1 : 0.2
    visible: opacity > 0.01
    z: 20

    Behavior on opacity { NumberAnimation { duration: 200 } }
    Behavior on scale { NumberAnimation { duration: 320; easing.type: Easing.OutBack } }

    Icon {
        anchors.centerIn: parent
        name: "pin"
        size: 9
        strokeWidth: 2.4
        color: Theme.accent
        rotation: 35
    }

    // Right-click only. No hover of its own, so the button underneath still
    // reports the pointer and its popup keeps following it.
    MouseArea {
        anchors { fill: parent; margins: -3 }
        enabled: root.shown
        cursorShape: Qt.PointingHandCursor
        acceptedButtons: Qt.RightButton
        onClicked: root.clicked()
    }
}
