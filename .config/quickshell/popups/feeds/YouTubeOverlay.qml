import QtQuick
import "../../common"

// Everything drawn over a YouTube video, inline and in full screen: subtitles,
// seek and volume messages, the control bar and its menus.
Item {
    id: root

    property var controller: null
    property bool fullscreenMode: false
    // Seconds per wheel notch. Scrolling down goes forward, as on the media card.
    readonly property int step: 5
    property real wheelSum: 0

    readonly property var c: controller
    readonly property bool shown: c !== null && c.started && c.error === ""
        && (hover.hovered || !c.playing || c.menu !== "" || seek.dragging || volumeBar.dragging)
    readonly property real textScale: (fullscreenMode ? 1.6 : 1) * Theme.fontScale

    function fmt(seconds) {
        const t = Math.max(0, Math.floor(seconds || 0))
        const h = Math.floor(t / 3600)
        const m = Math.floor(t / 60) % 60
        const s = String(t % 60).padStart(2, "0")
        return h > 0 ? h + ":" + String(m).padStart(2, "0") + ":" + s : m + ":" + s
    }

    function toggleMenu(name) { c.menu = c.menu === name ? "" : name }

    HoverHandler { id: hover }

    MouseArea {
        anchors.fill: parent
        cursorShape: Qt.PointingHandCursor
        onClicked: {
            if (root.c.menu !== "")
                root.c.menu = ""
            else
                root.c.togglePlayback()
        }
        onDoubleClicked: if (root.c.started) root.c.toggleFullscreen()
        onWheel: wheel => {
            // Before playback the page keeps scrolling as usual.
            if (!root.c.started || root.c.durationMs <= 0) {
                wheel.accepted = false
                return
            }
            // Touchpads send many small deltas; act once per full notch.
            root.wheelSum += wheel.angleDelta.y !== 0 ? wheel.angleDelta.y : wheel.pixelDelta.y * 3
            const notches = Math.trunc(root.wheelSum / 120)
            if (notches !== 0) {
                root.wheelSum -= notches * 120
                root.c.seekBy(-notches * root.step)
            }
            wheel.accepted = true
        }
    }

    component Pill: Rectangle {
        property alias text: label.text
        width: Math.min(root.width - 24, label.implicitWidth + 20)
        height: label.height + 10
        radius: 8
        color: "#C0000000"
        visible: label.text !== ""

        Text {
            id: label
            anchors.centerIn: parent
            width: Math.min(implicitWidth, root.width - 44)
            wrapMode: Text.Wrap
            horizontalAlignment: Text.AlignHCenter
            textFormat: Text.PlainText
            color: "#FFFFFF"
            font.family: Theme.font
            font.pixelSize: 11 * root.textScale
        }
    }

    function resizeSubtitle(by) {
        FeedData.setSetting("subtitleSize", Math.max(60, Math.min(250, FeedData.subtitleSize + by)))
        c.say("Subtitle size " + FeedData.subtitleSize + "%")
    }

    function resetSubtitle() {
        FeedData.setSetting("subtitleX", 50)
        FeedData.setSetting("subtitleY", 100)
    }

    // The subtitle: drag to move it, scroll on it to resize it, double-click
    // to put it back at the bottom.
    Rectangle {
        id: subtitle

        readonly property string live: root.c ? root.c.subtitleText : ""
        // Kept while dragging, so the box does not vanish between two lines.
        property string held: ""
        property real dragX: -1
        property real dragY: -1
        readonly property real freeX: Math.max(1, root.width - width - 12)
        readonly property real freeY: Math.max(1, root.height - height - 12)

        z: 2
        visible: (live !== "" || grab.pressed) && root.c.menu === ""
        width: Math.min(root.width - 12, subtitleLabel.implicitWidth + 18)
        height: subtitleLabel.height + 8
        radius: 7
        color: "#C0000000"
        x: 6 + freeX * (dragX >= 0 ? dragX : FeedData.subtitleX / 100)
        // Steps above the control bar while that is showing.
        y: Math.min(6 + freeY * (dragY >= 0 ? dragY : FeedData.subtitleY / 100),
            root.shown && !grab.pressed ? Math.max(0, root.height - height - 68) : root.height)

        Text {
            id: subtitleLabel
            anchors.centerIn: parent
            width: Math.min(implicitWidth, root.width - 30)
            text: grab.pressed ? subtitle.held : subtitle.live
            textFormat: Text.PlainText
            wrapMode: Text.Wrap
            horizontalAlignment: Text.AlignHCenter
            color: "#FFFFFF"
            font.family: Theme.font
            font.pixelSize: Math.max(8, 11 * root.textScale * FeedData.subtitleSize / 100)
        }

        MouseArea {
            id: grab

            property point from
            property point origin
            property real wheelSum: 0

            anchors.fill: parent
            preventStealing: true
            cursorShape: pressed ? Qt.ClosedHandCursor : Qt.OpenHandCursor
            onPressed: m => {
                subtitle.held = subtitle.live
                from = mapToItem(root, m.x, m.y)
                origin = Qt.point(subtitle.x, subtitle.y)
            }
            onPositionChanged: m => {
                const now = mapToItem(root, m.x, m.y)
                if (subtitle.dragX < 0 && Math.abs(now.x - from.x) + Math.abs(now.y - from.y) < 4)
                    return
                subtitle.dragX = Math.max(0, Math.min(1, (origin.x + now.x - from.x - 6) / subtitle.freeX))
                subtitle.dragY = Math.max(0, Math.min(1, (origin.y + now.y - from.y - 6) / subtitle.freeY))
            }
            onReleased: {
                if (subtitle.dragX < 0)
                    return
                FeedData.setSetting("subtitleX", Math.round(subtitle.dragX * 100))
                FeedData.setSetting("subtitleY", Math.round(subtitle.dragY * 100))
                subtitle.dragX = subtitle.dragY = -1
            }
            onCanceled: subtitle.dragX = subtitle.dragY = -1
            onDoubleClicked: root.resetSubtitle()
            onWheel: wheel => {
                wheelSum += wheel.angleDelta.y !== 0 ? wheel.angleDelta.y : wheel.pixelDelta.y * 3
                const notches = Math.trunc(wheelSum / 120)
                if (notches !== 0) {
                    wheelSum -= notches * 120
                    root.resizeSubtitle(notches * 10)
                }
            }
        }
    }

    Pill {
        anchors { horizontalCenter: parent.horizontalCenter; top: parent.top; topMargin: 10 }
        text: !root.c ? "" : root.c.error !== "" ? root.c.error + "\nClick to try again"
            : root.c.notice !== "" ? root.c.notice : ""
    }

    // Big play mark, or a spinner while the stream is fetched.
    Rectangle {
        anchors.centerIn: parent
        width: 52
        height: 52
        radius: 26
        color: "#A6000000"
        visible: root.c !== null && (root.c.loading || !root.c.wantPlaying) && root.c.menu === ""

        IconButton {
            anchors.centerIn: parent
            enabled: false
            opacity: 1
            icon: root.c && root.c.loading ? "spinner" : "play"
            spinning: root.c !== null && root.c.loading
            iconSize: 22
            iconColor: "#FFFFFF"
        }
    }

    component Tool: IconButton {
        size: 28
        iconSize: 15
        iconColor: "#FFFFFF"
        anchors.verticalCenter: parent ? parent.verticalCenter : undefined
    }

    Rectangle {
        anchors { left: parent.left; right: parent.right; bottom: parent.bottom }
        height: 66
        visible: root.shown
        gradient: Gradient {
            GradientStop { position: 0; color: "#00000000" }
            GradientStop { position: 1; color: "#E6000000" }
        }

        MouseArea { anchors.fill: parent; onWheel: wheel => wheel.accepted = false }

        SeekBar {
            id: seek
            anchors { left: parent.left; right: parent.right; top: parent.top; topMargin: 10; leftMargin: 12; rightMargin: 12 }
            value: root.c ? root.c.positionMs / 1000 : 0
            maximum: root.c ? root.c.durationMs / 1000 : 0
            chapters: root.c ? root.c.chapters : []
            wheelStep: root.step
            onSeeked: to => root.c.seekTo(to * 1000)
        }

        Row {
            anchors { left: parent.left; leftMargin: 6; bottom: parent.bottom; bottomMargin: 4 }
            height: 28
            spacing: 4

            Tool {
                icon: root.c && root.c.wantPlaying ? "pause" : "play"
                onClicked: root.c.togglePlayback()
            }

            Text {
                anchors.verticalCenter: parent.verticalCenter
                text: root.fmt(seek.dragging ? seek.dragValue : seek.value) + " / " + root.fmt(seek.maximum)
                color: "#FFFFFF"
                font.family: Theme.font
                font.pixelSize: 9 * Theme.fontScale
            }
        }

        Row {
            anchors { right: parent.right; rightMargin: 6; bottom: parent.bottom; bottomMargin: 4 }
            height: 28

            Tool {
                icon: "list"
                visible: root.c !== null && root.c.chapters.length > 0
                onClicked: root.toggleMenu("chapters")
            }

            Tool {
                icon: "cc"
                opacity: root.c && root.c.subtitles.length > 0 ? 1 : 0.35
                iconColor: root.c && root.c.subtitleIndex >= 0 ? Theme.accent : "#FFFFFF"
                onClicked: root.c.subtitles.length > 0 ? root.toggleMenu(root.c.menu.indexOf("sub") === 0 ? root.c.menu : "subtitles") : root.c.toggleSubtitles()
            }

            Tool {
                icon: "gear"
                onClicked: root.toggleMenu("quality")

                Text {
                    anchors { horizontalCenter: parent.horizontalCenter; bottom: parent.top; bottomMargin: -5 }
                    text: root.c && root.c.current ? root.c.current.label : ""
                    color: "#FFFFFF"
                    font.family: Theme.font
                    font.pixelSize: 7 * Theme.fontScale
                    font.weight: Font.Bold
                }
            }

            Tool {
                icon: !root.c || root.c.muted || root.c.volume <= 0.001 ? "volumemute"
                    : root.c.volume < 0.55 ? "volumelow" : "volume"
                onClicked: root.c.toggleMute()

                MouseArea {
                    anchors.fill: parent
                    acceptedButtons: Qt.NoButton
                    onWheel: wheel => root.c.setVolume(root.c.volume + (wheel.angleDelta.y > 0 ? 0.05 : -0.05))
                }
            }

            SeekBar {
                id: volumeBar
                anchors.verticalCenter: parent.verticalCenter
                width: root.fullscreenMode ? 110 : 52
                compact: true
                value: !root.c || root.c.muted ? 0 : root.c.volume * 100
                maximum: 100
                onMoved: to => root.c.setVolume(to / 100)
                onSeeked: to => root.c.setVolume(to / 100)

                MouseArea {
                    anchors.fill: parent
                    z: 4
                    acceptedButtons: Qt.NoButton
                    onWheel: wheel => root.c.setVolume(root.c.volume + (wheel.angleDelta.y > 0 ? 0.05 : -0.05))
                }
            }

            Tool {
                icon: root.fullscreenMode ? "fullscreenexit" : "fullscreen"
                onClicked: root.c.toggleFullscreen()
            }
        }
    }

    // Quality, subtitle and chapter lists.
    Rectangle {
        id: panel

        readonly property string kind: root.c ? root.c.menu : ""
        readonly property var entries: {
            if (kind === "quality")
                return root.c.qualities.map((q, i) => ({ text: q.label, on: i === root.c.quality, value: i }))
            if (kind === "subtitles") {
                const track = root.c.subtitles[root.c.subtitleIndex]
                return [{ text: "Language: " + (track ? track.name : "Off"), more: "sublang" },
                        { text: "Text size: " + FeedData.subtitleSize + "%", more: "subsize" },
                        { text: "Reset position", value: "reset" }]
            }
            if (kind === "sublang")
                return [{ text: "Off", on: root.c.subtitleIndex < 0, value: -1 }].concat(
                    root.c.subtitles.map((s, i) => ({ text: s.name, on: i === root.c.subtitleIndex, value: i })))
            if (kind === "subsize")
                return [75, 100, 125, 150, 200].map(n => ({ text: n + "%", on: n === FeedData.subtitleSize, value: n }))
            if (kind === "chapters")
                return root.c.chapters.map((ch, i) => ({
                    text: root.fmt(ch.start) + "  " + ch.title, on: i === root.c.chapterIndex, value: ch.start }))
            return []
        }

        readonly property string title: kind === "sublang" ? "Language" : kind === "subsize" ? "Text size" : ""
        readonly property real headerHeight: title !== "" ? 26 * root.textScale : 0

        visible: kind !== ""
        anchors { right: parent.right; rightMargin: 8; bottom: parent.bottom; bottomMargin: 68 }
        width: Math.min(root.width - 16, (kind === "chapters" ? 250 : 170) * root.textScale)
        height: Math.min(root.height - 76, menuList.contentHeight + 8 + headerHeight)
        radius: 10
        color: "#F01C1C1E"

        MouseArea { anchors.fill: parent; onWheel: wheel => wheel.accepted = true }

        Item {
            visible: panel.title !== ""
            anchors { left: parent.left; right: parent.right; top: parent.top; margins: 4 }
            height: panel.headerHeight

            IconButton {
                id: backButton
                anchors.verticalCenter: parent.verticalCenter
                size: 22 * root.textScale
                iconSize: 13 * root.textScale
                icon: "back"
                iconColor: "#FFFFFF"
                onClicked: root.c.menu = "subtitles"
            }

            Text {
                anchors { left: backButton.right; leftMargin: 6; verticalCenter: parent.verticalCenter }
                text: panel.title
                color: "#FFFFFF"
                font.family: Theme.font
                font.pixelSize: 10 * root.textScale
                font.weight: Font.Bold
            }

            Rectangle {
                anchors { left: parent.left; right: parent.right; bottom: parent.bottom }
                height: 1
                color: "#33FFFFFF"
            }
        }

        ListView {
            id: menuList
            anchors { fill: parent; margins: 4; topMargin: 4 + panel.headerHeight }
            clip: true
            boundsBehavior: Flickable.StopAtBounds
            model: panel.entries

            delegate: Rectangle {
                id: row
                required property var modelData
                width: menuList.width
                height: 24 * root.textScale
                radius: 6
                color: rowMouse.containsMouse ? "#26FFFFFF" : "transparent"

                Text {
                    anchors { fill: parent; leftMargin: 8; rightMargin: 8 }
                    verticalAlignment: Text.AlignVCenter
                    elide: Text.ElideRight
                    textFormat: Text.PlainText
                    text: row.modelData.text
                    color: row.modelData.on === true ? Theme.accent : "#FFFFFF"
                    font.family: Theme.font
                    font.pixelSize: 10 * root.textScale
                }

                Icon {
                    visible: row.modelData.more !== undefined
                    anchors { right: parent.right; rightMargin: 6; verticalCenter: parent.verticalCenter }
                    name: "chevronright"
                    size: 12 * root.textScale
                    color: "#FFFFFF"
                }

                MouseArea {
                    id: rowMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onWheel: wheel => wheel.accepted = false
                    onClicked: {
                        const value = row.modelData.value
                        if (row.modelData.more !== undefined) {
                            root.c.menu = row.modelData.more
                        } else if (value === "reset") {
                            root.resetSubtitle()
                            root.c.menu = ""
                        } else if (panel.kind === "quality") {
                            root.c.setQuality(value, true)
                        } else if (panel.kind === "sublang") {
                            root.c.setSubtitle(value)
                        } else if (panel.kind === "subsize") {
                            root.resizeSubtitle(value - FeedData.subtitleSize)
                        } else {
                            root.c.seekTo(value * 1000)
                            root.c.menu = ""
                        }
                    }
                }
            }
        }
    }
}
