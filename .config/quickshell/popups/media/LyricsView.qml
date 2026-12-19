import QtQuick
import "../../common"

// Lyrics for the current track. Synced lyrics follow the song and the
// current line is highlighted; click a line to jump there. Plain lyrics
// are just scrollable text.
Item {
    id: root

    readonly property string mode: MediaData.lyricState

    // Hand the scroll back to the user for a few seconds after they touch it.
    Timer { id: hold; interval: 3500 }

    // ---- synced ------------------------------------------------------
    ListView {
        id: view

        anchors.fill: parent
        visible: root.mode === "synced"
        clip: true
        model: MediaData.lyricLines
        spacing: 2
        // A small buffer keeps the next/previous lines ready without
        // instantiating hundreds of off-screen lyric delegates.
        cacheBuffer: 600
        boundsBehavior: Flickable.StopAtBounds
        topMargin: height / 2
        bottomMargin: height / 2

        function follow(animate) {
            if (hold.running || MediaData.lyricLines.length === 0)
                return

            const i = MediaData.lyricIndex
            let target = -topMargin

            if (i >= 0) {
                const item = itemAtIndex(i)
                if (!item) {
                    positionViewAtIndex(i, ListView.Center)
                    return
                }
                target = item.y + item.height / 2 - height / 2
            }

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
            function onLyricsKeyChanged() {
                hold.stop()
                scroll.stop()
                Qt.callLater(() => {
                    view.positionViewAtBeginning()
                    view.contentY = -view.topMargin
                    plainView.contentY = 0
                })
            }
            function onLyricIndexChanged() { view.follow(true) }
            function onLyricLinesChanged() { Qt.callLater(() => view.follow(false)) }
        }

        Component.onCompleted: Qt.callLater(() => follow(false))

        delegate: Item {
            id: line

            required property var modelData
            required property int index

            readonly property bool current: index === MediaData.lyricIndex
            readonly property int distance: Math.abs(index - MediaData.lyricIndex)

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
                    MediaData.seekTo(line.modelData.t)
                }
            }
        }
    }

    // Soft fade at the top and bottom edge of the synced view
    Rectangle {
        visible: view.visible
        anchors { left: parent.left; right: parent.right; top: parent.top }
        height: 26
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

    // ---- plain -------------------------------------------------------
    Flickable {
        id: plainView
        anchors.fill: parent
        visible: root.mode === "plain"
        clip: true
        contentWidth: width
        contentHeight: plain.implicitHeight + 24
        boundsBehavior: Flickable.StopAtBounds

        Text {
            id: plain
            x: 14
            y: 4
            width: parent.width - 28
            horizontalAlignment: Text.AlignHCenter
            wrapMode: Text.Wrap
            lineHeight: 1.25
            text: MediaData.plainLyrics
            color: Theme.text
            opacity: 0.85
            font.family: MediaData.fontFor(MediaData.plainLyrics)
            font.pixelSize: 14 * Theme.fontScale
        }

        Connections {
            target: MediaData
            function onPlainLyricsChanged() { plainView.contentY = 0 }
        }
    }

    // ---- empty states ------------------------------------------------------
    Column {
        anchors.centerIn: parent
        spacing: 10
        visible: root.mode !== "synced" && root.mode !== "plain"

        Icon {
            anchors.horizontalCenter: parent.horizontalCenter
            name: root.mode === "loading" ? "spinner" : "lyrics"
            size: 26
            color: Theme.textMuted
            opacity: 0.8

            RotationAnimator on rotation {
                running: root.mode === "loading" && root.visible
                from: 0
                to: 360
                duration: 900
                loops: Animation.Infinite
            }
        }

        // Icon only: the header in the media card explains the state
        // in a tooltip.
    }
}
