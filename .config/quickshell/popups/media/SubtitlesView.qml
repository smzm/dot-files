import QtQuick
import "../../common"

// The subtitles of the saved file being played: the languages to pick from,
// and under them what is said, line by line. The current line is highlighted
// and kept in view; click one to jump there.
Item {
    id: root

    // Hand the scroll back to the user for a few seconds after they touch it.
    Timer { id: hold; interval: 3500 }

    // ---- languages ---------------------------------------------------------
    Flickable {
        id: chips

        anchors { left: parent.left; right: parent.right; top: parent.top }
        height: Math.min(flow.implicitHeight, 62)
        contentWidth: width
        contentHeight: flow.implicitHeight
        clip: true
        boundsBehavior: Flickable.StopAtBounds

        Flow {
            id: flow
            width: chips.width
            spacing: 6

            Chip {
                label: "Off"
                selected: MediaData.subIndex < 0
                onClicked: MediaData.selectSub(-1)
            }

            Repeater {
                model: MediaData.subTracks

                delegate: Chip {
                    required property var modelData
                    required property int index

                    label: modelData.name
                    selected: MediaData.subIndex === index
                    onClicked: MediaData.selectSub(index)
                }
            }
        }
    }

    // ---- lines -----------------------------------------------------------------
    ListView {
        id: view

        anchors {
            left: parent.left; right: parent.right
            top: chips.bottom; topMargin: 6
            bottom: parent.bottom
        }
        visible: MediaData.subIndex >= 0 && MediaData.subCues.length > 0
        clip: true
        model: MediaData.subCues
        spacing: 2
        cacheBuffer: 600
        boundsBehavior: Flickable.StopAtBounds
        topMargin: height / 2
        bottomMargin: height / 2

        function follow(animate) {
            const i = MediaData.cueIndex
            if (hold.running || i < 0)
                return

            const item = itemAtIndex(i)
            if (!item) {
                positionViewAtIndex(i, ListView.Center)
                return
            }

            const target = item.y + item.height / 2 - height / 2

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
            function onCueIndexChanged() { view.follow(true) }
            function onSubCuesChanged() { Qt.callLater(() => view.follow(false)) }
        }

        Component.onCompleted: Qt.callLater(() => follow(false))

        delegate: Item {
            id: line

            required property var modelData
            required property int index

            readonly property bool current: index === MediaData.cueIndex
            readonly property int distance: Math.abs(index - MediaData.cueIndex)

            width: view.width
            height: label.implicitHeight + 10

            opacity: current ? 1 : Math.max(0.16, 0.62 - distance * 0.14)
            scale: current ? 1 : 0.94
            transformOrigin: Item.Center

            Behavior on opacity { NumberAnimation { duration: 240 } }
            Behavior on scale { NumberAnimation { duration: 240; easing.type: Easing.OutCubic } }

            Text {
                id: label
                x: 14
                width: parent.width - 28
                anchors.verticalCenter: parent.verticalCenter
                horizontalAlignment: Text.AlignHCenter
                wrapMode: Text.Wrap
                text: line.modelData.text
                color: line.current || tap.containsMouse ? Theme.text : Theme.textMuted
                font.family: MediaData.fontFor(line.modelData.text)
                font.pixelSize: (line.current ? 16 : 14) * Theme.fontScale
                font.weight: line.current ? Font.DemiBold : Font.Normal

                Behavior on color { ColorAnimation { duration: 160 } }
            }

            MouseArea {
                id: tap
                anchors.fill: parent
                hoverEnabled: true
                enabled: MediaData.canSeek
                cursorShape: enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
                onClicked: {
                    hold.stop()
                    MediaData.seekTo(line.modelData.start)
                }
            }
        }
    }

    // Soft fade at the top and bottom edge of the lines
    Rectangle {
        visible: view.visible
        anchors { left: parent.left; right: parent.right; top: chips.bottom; topMargin: 6 }
        height: 22
        gradient: Gradient {
            GradientStop { position: 0; color: Theme.bg }
            GradientStop { position: 1; color: "#001C1C1E" }
        }
    }
    Rectangle {
        visible: view.visible
        anchors { left: parent.left; right: parent.right; bottom: parent.bottom }
        height: 26
        gradient: Gradient {
            GradientStop { position: 0; color: "#001C1C1E" }
            GradientStop { position: 1; color: Theme.bg }
        }
    }

    // ---- nothing to show ------------------------------------------------------
    Text {
        anchors {
            left: parent.left; right: parent.right
            top: chips.bottom; bottom: parent.bottom
            leftMargin: 14; rightMargin: 14
        }
        visible: !view.visible
        horizontalAlignment: Text.AlignHCenter
        verticalAlignment: Text.AlignVCenter
        wrapMode: Text.Wrap
        text: MediaData.subIndex < 0 ? "Subtitles are off" : "Loading\u2026"
        color: Theme.textMuted
        font.family: Theme.font
        font.pixelSize: 12 * Theme.fontScale
    }
}
