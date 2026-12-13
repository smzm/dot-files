import Quickshell
import QtQuick
import ".."

// The bar clock. Its two halves are separate hover zones:
//   date  ("Sun 13 Dec")  -> calendar popup
//   time  ("11:22")       -> world clock popup
// Both zones are as tall as the bar and touch each other, so the cursor
// never falls into a dead gap while moving between them or down to a popup.
Item {
    id: root

    SystemClock { id: clock; precision: SystemClock.Minutes }

    readonly property alias dateHovered: dateHover.hovered
    readonly property alias timeHovered: timeHover.hovered
    readonly property bool hovered: dateHovered || timeHovered

    readonly property int sidePadding: 8

    width: row.implicitWidth
    height: Theme.barHeight

    Row {
        id: row
        height: parent.height

        Item {
            width: dateText.implicitWidth + root.sidePadding
            height: parent.height

            Text {
                id: dateText
                anchors.left: parent.left
                anchors.verticalCenter: parent.verticalCenter
                color: Theme.text
                font.family: Theme.font
                font.pixelSize: Theme.fontSize
                text: Qt.formatDateTime(clock.date, "ddd d MMM")
            }

            HoverHandler { id: dateHover }
        }

        Item {
            width: timeText.implicitWidth + root.sidePadding
            height: parent.height

            Text {
                id: timeText
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                color: Theme.text
                font.family: Theme.font
                font.pixelSize: Theme.fontSize
                text: Qt.formatDateTime(clock.date, "HH:mm")
            }

            HoverHandler { id: timeHover }
        }
    }
}
