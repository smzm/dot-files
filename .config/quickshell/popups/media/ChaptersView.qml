import QtQuick
import "../../common"

// The chapters of the saved file being played: start time and title, the
// current one highlighted and kept in view. Click one to jump there.
Item {
    id: root

    // Hand the scroll back to the user for a few seconds after they touch it.
    Timer { id: hold; interval: 3500 }

    ListView {
        id: view

        anchors.fill: parent
        clip: true
        model: MediaData.chapters
        spacing: 2
        cacheBuffer: 400
        boundsBehavior: Flickable.StopAtBounds

        function follow(animate) {
            const i = MediaData.chapterIndex
            if (hold.running || i < 0)
                return

            const item = itemAtIndex(i)
            if (!item) {
                positionViewAtIndex(i, ListView.Center)
                return
            }

            const top = originY
            const bottom = Math.max(top, originY + contentHeight - height)
            const target = Math.max(top, Math.min(bottom, item.y + item.height / 2 - height / 2))

            scroll.stop()
            if (!animate) {
                contentY = target
                return
            }
            scroll.from = contentY
            scroll.to = target
            scroll.start()
        }

        NumberAnimation {
            id: scroll
            target: view
            property: "contentY"
            duration: 380
            easing.type: Easing.OutCubic
        }

        onMovementStarted: { scroll.stop(); hold.restart() }
        onMovementEnded: hold.restart()

        Connections {
            target: MediaData
            function onChapterIndexChanged() { view.follow(true) }
        }

        Component.onCompleted: Qt.callLater(() => follow(false))

        delegate: Item {
            id: row

            required property var modelData
            required property int index

            readonly property bool current: index === MediaData.chapterIndex

            width: view.width
            height: Math.max(34, label.implicitHeight + 14)

            Rectangle {
                anchors.fill: parent
                radius: 10
                color: row.current ? "#240A84FF" : tap.containsMouse ? Theme.surface : "transparent"

                Behavior on color { ColorAnimation { duration: 120 } }
            }

            Text {
                id: stamp
                anchors { left: parent.left; leftMargin: 12; verticalCenter: parent.verticalCenter }
                width: 52
                text: MediaData.fmtTime(row.modelData.start)
                color: row.current ? Theme.accent : Theme.textMuted
                font.family: Theme.font
                font.pixelSize: 11 * Theme.fontScale
            }

            Text {
                id: label
                anchors {
                    left: stamp.right; leftMargin: 8
                    right: parent.right; rightMargin: 12
                    verticalCenter: parent.verticalCenter
                }
                text: row.modelData.title
                color: row.current || tap.containsMouse ? Theme.text : "#D9FFFFFF"
                wrapMode: Text.Wrap
                maximumLineCount: 2
                elide: Text.ElideRight
                font.family: MediaData.fontFor(text)
                font.pixelSize: 13 * Theme.fontScale
                font.weight: row.current ? Font.DemiBold : Font.Normal
            }

            MouseArea {
                id: tap
                anchors.fill: parent
                hoverEnabled: true
                enabled: MediaData.canSeek
                cursorShape: enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
                onClicked: {
                    hold.stop()
                    MediaData.seekTo(row.modelData.start)
                }
            }
        }
    }
}
