import Quickshell
import QtQuick
import "../common"

// The bar clock. Its two halves are separate hover zones:
//   date  ("Sun 13 Dec")  -> calendar popup
//   time  ("11:22")       -> world clock popup
// Both zones are as tall as the bar and touch each other, so the cursor
// never falls into a dead gap while moving between them or down to a popup.
Item {
    id: root

    property bool enabledOnBar: true

    SystemClock { id: clock; precision: SystemClock.Minutes }

    readonly property alias dateHovered: dateHover.hovered
    readonly property alias timeHovered: timeHover.hovered
    readonly property bool hovered: dateHovered || timeHovered
    // Left-click opens the corresponding popup; right-click pins it.
    signal dateClicked()
    signal timeClicked()
    signal dateRightClicked()
    signal timeRightClicked()

    // Trigger centers in this component's coordinate space. Bar.qml adds
    // the component's own X coordinate to get screen-relative anchors.
    readonly property real dateCenterX: dateZone.x + dateZone.width / 2
    readonly property real timeCenterX: timeZone.x + timeZone.width / 2
    // Where the text of each half ends, for the pin badges in the bar.
    readonly property real dateTextRight: dateZone.x + dateText.implicitWidth
    readonly property real timeTextRight: timeZone.x + timeZone.width

    readonly property int sidePadding: 8

    width: enabledOnBar ? row.implicitWidth : 0
    height: Theme.barHeight
    visible: enabledOnBar

    Row {
        id: row
        height: parent.height

        Item {
            id: dateZone
            width: dateText.implicitWidth + root.sidePadding
            height: parent.height

            Text {
                id: dateText
                anchors { left: parent.left; top: parent.top; bottom: parent.bottom }
                verticalAlignment: Text.AlignVCenter
                color: Theme.text
                font.family: Theme.font
                font.pixelSize: Theme.fontSize
                text: Qt.formatDateTime(clock.date, "ddd d MMM")
            }

            HoverHandler { id: dateHover; cursorShape: Qt.PointingHandCursor }
            MouseArea {
                anchors.fill: parent
                acceptedButtons: Qt.LeftButton | Qt.RightButton
                onClicked: mouse => {
                    if (mouse.button === Qt.RightButton)
                        root.dateRightClicked()
                    else
                        root.dateClicked()
                }
            }
        }

        Item {
            id: timeZone
            width: timeText.implicitWidth + root.sidePadding
            height: parent.height

            Text {
                id: timeText
                anchors { right: parent.right; top: parent.top; bottom: parent.bottom }
                verticalAlignment: Text.AlignVCenter
                color: Theme.text
                font.family: Theme.font
                font.pixelSize: Theme.fontSize
                text: Qt.formatDateTime(clock.date, "HH:mm")
            }

            HoverHandler { id: timeHover; cursorShape: Qt.PointingHandCursor }
            MouseArea {
                anchors.fill: parent
                acceptedButtons: Qt.LeftButton | Qt.RightButton
                onClicked: mouse => {
                    if (mouse.button === Qt.RightButton)
                        root.timeRightClicked()
                    else
                        root.timeClicked()
                }
            }
        }
    }
}
