import QtQuick
import "SchedulerUtils.js" as SchedulerUtils
import "../../common"

// The scheduler trigger in the bar, just right of the media pill. A small
// calendar tile with a live dot when the selected day has something planned.
Rectangle {
    id: root

    readonly property alias hovered: mouse.containsMouse
    // Left-click opens the popup; right-click pins it, or lets it go again.
    signal clicked()
    signal rightClicked()
    // True while the popup is pinned: the icon is filled with the accent.
    property bool pinned: false
    // True while a scheduler alert is showing: the icon glows with the accent
    // and the card hangs from it.
    property bool alerting: false
    readonly property string todayKey: SchedulerUtils.keyForOffset(0)
    readonly property int todayCount: {
        const list = SchedulerUtils.validList(SchedulerData.sched ? SchedulerData.sched[todayKey] : null)
        return list.length
    }

    implicitWidth: 30
    implicitHeight: 26
    width: 30
    height: 26
    radius: height / 2
    color: pinned ? (hovered ? "#2A93FF" : Theme.accent)
        : alerting ? Theme.alpha(Theme.accent, 0.32)
        : hovered ? Theme.alpha(Theme.accent, 0.24) : Theme.surface
    border.width: pinned ? 1 : 0
    border.color: Theme.alpha("#FFFFFF", 0.4)
    scale: mouse.pressed ? 0.93 : 1

    Behavior on color { ColorAnimation { duration: 120 } }
    Behavior on scale { NumberAnimation { duration: 90 } }

    Icon {
        anchors.centerIn: parent
        name: "calendar"
        size: 15
        strokeWidth: 2
        color: root.pinned ? "#FFFFFF" : (root.hovered || root.alerting) ? Theme.accent : Theme.textMuted
        Behavior on color { ColorAnimation { duration: 140 } }
    }

    // A tiny beacon when today has scheduled items.
    Rectangle {
        anchors.right: parent.right
        anchors.rightMargin: 4
        y: BarState.bottomDocked ? parent.height - height - 3 : 3
        width: 5
        height: 5
        radius: 2.5
        color: root.pinned ? "#FFFFFF" : Theme.accent
        opacity: root.todayCount > 0 ? 1 : 0
        scale: root.todayCount > 0 ? 1 : 0.2

        Behavior on opacity { NumberAnimation { duration: 220 } }
        Behavior on scale { NumberAnimation { duration: 260; easing.type: Easing.OutBack } }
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
