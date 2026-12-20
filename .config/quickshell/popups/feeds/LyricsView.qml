import QtQuick
import "Feeds.js" as Feeds
import "../../common"

// A transcript shown like lyrics. No highlight boxes: only opacity changes.
// The current line is full strength, its words fade in as they are spoken,
// and other lines recede with distance. Click a line to jump there.
ListView {
    id: list

    property var segments: []
    property int activeIndex: -1
    property real position: 0
    property real textSize: 14
    property color textColor: Theme.text
    property string fontFamily: ""
    property real leading: 1.3
    // How visible the lines next to the current one are.
    property real others: 0.5

    // Right-click looks a word up when this is on.
    property bool lookup: false

    // Scrolling by hand also moves playback to the line scrolled to.
    property bool scrollSeek: false

    signal seekRequested(real ms)
    signal wordRequested(string word)

    clip: true
    spacing: 4
    boundsBehavior: Flickable.StopAtBounds
    model: ListModel { id: rows }
    // Room to lift the very first and very last words to the reading height.
    topMargin: height * 0.4
    bottomMargin: height * 0.55

    readonly property int currentLine: Feeds.lyricLine(segments, activeIndex, position)

    // Rows are appended, so new segments never reset the scroll position.
    function fill() {
        if (segments.length < rows.count)
            rows.clear()
        while (rows.count < segments.length)
            rows.append({})
        Qt.callLater(follow)
    }

    // Keep the word being spoken a little above the middle. This follows the
    // word, not just the line, so a line taller than the window scrolls too.
    function follow() {
        if (hold.running || dragging || count === 0 || height <= 0)
            return
        const index = Math.max(0, currentLine)
        let item = itemAtIndex(index)
        if (!item) {
            positionViewAtIndex(index, ListView.Center)
            item = itemAtIndex(index)
            if (!item)
                return
        }
        const low = originY - topMargin
        const high = Math.max(low, originY + contentHeight + bottomMargin - height)
        const target = Math.round(Math.max(low,
            Math.min(high, item.y + item.focusY() - height * 0.45)))
        if (Math.abs(target - (glide.running ? glide.to : contentY)) < 3)
            return
        glide.stop()
        glide.from = contentY
        glide.to = target
        glide.start()
    }

    // The line at the reading height, the same spot follow() aims for.
    function readingLine() {
        if (count === 0)
            return -1
        const y = contentY + height * 0.45
        let index = indexAt(width / 2, y)
        if (index < 0)      // in the gap between two lines
            index = indexAt(width / 2, y - spacing - 1)
        if (index < 0)      // above the first line or below the last
            index = y < originY + contentHeight / 2 ? 0 : count - 1
        return index
    }

    function seekToReadingLine() {
        const segment = segments[readingLine()]
        if (!segment)
            return
        hold.stop()
        // Rounded up, so playback never lands just before the line.
        seekRequested(Math.ceil(Number(segment.start || 0) * 1000))
    }

    onSegmentsChanged: {
        if (segments.length === 0)
            seekDelay.stop()
        fill()
    }
    onPositionChanged: follow()
    onCurrentLineChanged: Qt.callLater(follow)
    onHeightChanged: Qt.callLater(follow)
    onWidthChanged: Qt.callLater(follow)
    onContentHeightChanged: Qt.callLater(follow)
    onVisibleChanged: Qt.callLater(follow)
    Component.onCompleted: fill()
    // Leave the list alone for a moment after the person scrolls it.
    // Only scrolling by hand counts as movement; follow() does not.
    onMovementStarted: {
        seekDelay.stop()
        glide.stop()
        hold.restart()
    }
    onMovementEnded: {
        hold.restart()
        if (scrollSeek)
            seekDelay.restart()
    }

    // Wait for the wheel to rest, so the audio does not stutter on every notch.
    Timer {
        id: seekDelay
        interval: 250
        onTriggered: list.seekToReadingLine()
    }

    NumberAnimation {
        id: glide
        target: list
        property: "contentY"
        duration: 420
        easing.type: Easing.OutCubic
    }

    Timer {
        id: hold
        interval: 3500
        onTriggered: list.follow()
    }

    delegate: Item {
        id: line

        required property int index

        readonly property var segment: list.segments[index] || ({})
        readonly property string lineText: String(segment.text || "")
        readonly property var words: (segment.words || []).filter(w => String(w.text).trim() !== "")
        readonly property bool hasWords: words.length > 0
        readonly property bool current: index === list.currentLine
        readonly property bool rtl: Feeds.isRtl(lineText)
        readonly property string family: list.fontFamily !== "" ? list.fontFamily
            : Feeds.needsPersianFont(lineText) ? Theme.persianFont : Theme.font

        // Height, inside this row, of the latest word heard.
        function focusY() {
            let spoken = null
            for (let i = 0; current && i < words.length; i++) {
                if (Number(words[i].start) > list.position)
                    break
                spoken = repeater.itemAt(i)
            }
            if (spoken)
                return flow.y + spoken.y + spoken.height / 2
            // Not spoken yet (or no word timings): aim at the first lines.
            return Math.min(height / 2, list.textSize + 8)
        }

        // A word with the pieces that are written joined to it.
        function wordAt(i) {
            let from = i
            while (from > 0 && words[from].join === true)
                from--
            let text = String(words[from].text)
            for (let n = from + 1; n < words.length && words[n].join === true; n++)
                text += words[n].text
            return text.replace(/^[\s.,;:!?"'()\[\]«»“”…—-]+|[\s.,;:!?"'()\[\]«»“”…—-]+$/g, "")
        }

        width: list.width
        height: (hasWords ? flow.height : plain.height) + 12
        opacity: current ? 1 : tap.containsMouse ? 0.75 : list.currentLine < 0
            ? list.others + 0.1
            : Math.max(list.others * 0.36,
                list.others - 0.14 * (Math.abs(index - list.currentLine) - 1))

        Behavior on opacity { NumberAnimation { duration: 360; easing.type: Easing.OutCubic } }

        FontMetrics {
            id: metrics
            font.family: line.family
            font.pixelSize: list.textSize * Theme.fontScale
        }

        Flow {
            id: flow

            x: 8
            y: 6
            width: parent.width - 16
            visible: line.hasWords
            layoutDirection: line.rtl ? Qt.RightToLeft : Qt.LeftToRight

            Repeater {
                id: repeater

                model: line.words

                Text {
                    required property var modelData
                    required property int index

                    readonly property bool joined: line.words[index + 1] !== undefined
                        && line.words[index + 1].join === true

                    text: modelData.text
                    textFormat: Text.PlainText
                    width: implicitWidth + (joined ? 0 : metrics.advanceWidth(" "))
                    horizontalAlignment: line.rtl ? Text.AlignRight : Text.AlignLeft
                    color: list.textColor
                    font: metrics.font
                    lineHeight: list.leading
                    opacity: !line.current || list.position >= Number(modelData.start) ? 1 : 0.38

                    Behavior on opacity { NumberAnimation { duration: 240 } }

                    // The left button falls through to the line below.
                    MouseArea {
                        anchors.fill: parent
                        enabled: list.lookup
                        acceptedButtons: Qt.RightButton
                        onClicked: list.wordRequested(line.wordAt(parent.index))
                    }
                }
            }
        }

        Text {
            id: plain

            x: 8
            y: 6
            width: parent.width - 16
            visible: !line.hasWords
            text: line.lineText
            textFormat: Text.PlainText
            wrapMode: Text.Wrap
            horizontalAlignment: line.rtl ? Text.AlignRight : Text.AlignLeft
            color: list.textColor
            font: metrics.font
            lineHeight: list.leading
        }

        // Lines without word timings: right-click picks the word under it.
        MouseArea {
            anchors.fill: plain
            enabled: list.lookup && !line.hasWords
            acceptedButtons: Qt.RightButton
            z: 2
            onClicked: mouse => {
                probe.cursorPosition = probe.positionAt(mouse.x, mouse.y)
                probe.selectWord()
                if (probe.selectedText !== "")
                    list.wordRequested(probe.selectedText)
            }
        }

        TextEdit {
            id: probe
            x: plain.x
            y: plain.y
            width: plain.width
            visible: false
            readOnly: true
            text: line.hasWords ? "" : line.lineText
            wrapMode: TextEdit.Wrap
            horizontalAlignment: plain.horizontalAlignment
            font: plain.font
        }

        MouseArea {
            id: tap

            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: {
                seekDelay.stop()
                hold.stop()
                list.seekRequested(Number(line.segment.start || 0) * 1000)
            }
        }
    }
}
