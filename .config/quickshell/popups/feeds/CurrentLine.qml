import QtQuick
import "Feeds.js" as Feeds
import "../../common"

// The transcript as a single row that holds still and changes one sentence at
// a time. A sentence too long for the row is shown in row-sized parts.
// Scroll to read back or ahead. With scrollSeek, playback moves there too;
// without it, the row returns to the spoken words after a moment.
// Right-click a word to look it up.
Item {
    id: root

    property var segments: []
    property real position: 0
    property real textSize: 16
    property color textColor: Theme.text
    property string fontFamily: ""
    property bool lookup: false

    property bool scrollSeek: false

    signal wordRequested(string word)
    signal seekRequested(real ms)

    // All words, grouped into sentences. A sentence also ends at a long pause,
    // or after 60 words when the transcript has no punctuation.
    readonly property var sentences: {
        const out = []
        let open = []
        const close = () => {
            if (open.length > 0)
                out.push(open)
            open = []
        }
        for (const segment of segments) {
            const start = Number(segment.start || 0)
            let words = (segment.words || []).filter(w => String(w.text).trim() !== "")
            // A line without word timings gets them spread over its duration.
            if (words.length === 0) {
                const parts = String(segment.text || "").split(/\s+/).filter(t => t !== "")
                const step = Math.max(0, Number(segment.end || start) - start) / Math.max(1, parts.length)
                words = parts.map((text, i) => ({ text: text, start: start + step * i }))
            }
            if (open.length > 0 && words.length > 0
                    && Number(words[0].start) - Number(open[open.length - 1].start) > 2.5)
                close()
            for (let i = 0; i < words.length; i++) {
                open.push(words[i])
                const joined = words[i + 1] !== undefined && words[i + 1].join === true
                if (!joined && (/[.!?…؟۔。！？]["'”’»)\]]*$/.test(String(words[i].text).trim())
                        || open.length >= 60))
                    close()
            }
        }
        close()
        return out
    }
    // Where the person has scrolled to; -1 follows the speech.
    property int browsed: -1
    property int browsedPart: 0
    readonly property int live: {
        let at = 0
        for (let i = 1; i < sentences.length && Number(sentences[i][0].start) <= position; i++)
            at = i
        return at
    }
    readonly property int shownSentence: browsed >= 0
        ? Math.min(browsed, sentences.length - 1) : live
    // The shown sentence, and the latest word heard in it.
    readonly property var sentence: sentences[shownSentence] || []
    readonly property int spoken: {
        let at = 0
        for (let i = 1; i < sentence.length && Number(sentence[i].start) <= position; i++)
            at = i
        return at
    }
    // Where each row-sized part of the sentence begins.
    readonly property var breaks: {
        const starts = [0]
        const space = metrics.advanceWidth(" ")
        let used = 0
        let from = 0
        while (from < sentence.length) {
            // Pieces written together stay in one part.
            let to = from
            let wide = metrics.advanceWidth(String(sentence[to].text))
            while (sentence[to + 1] !== undefined && sentence[to + 1].join === true)
                wide += metrics.advanceWidth(String(sentence[++to].text))
            if (used > 0 && used + wide > width - 4) {
                starts.push(from)
                used = 0
            }
            used += wide + space
            from = to + 1
        }
        return starts
    }
    readonly property int livePart: Math.max(0, breaks.filter(i => i <= spoken).length - 1)
    readonly property int part: browsed >= 0
        ? Math.min(browsedPart, breaks.length - 1) : livePart
    readonly property int first: breaks[part] || 0
    readonly property var words: sentence.slice(first, breaks[part + 1] || sentence.length)
    readonly property string lineText: words.map(w => w.text).join(" ")
    readonly property bool rtl: Feeds.isRtl(sentence.map(w => w.text).join(" "))
    readonly property string key: words.length > 0 ? String(words[0].start) : ""

    // One row forward (1) or back (-1), crossing into the next sentence.
    function step(direction) {
        if (sentences.length === 0)
            return
        let at = shownSentence
        let row = part + direction
        if (row < 0) {
            if (at === 0)
                return
            at--
            row = 9999      // its last part
        } else if (row >= breaks.length) {
            if (at >= sentences.length - 1)
                return
            at++
            row = 0
        }
        browsedPart = row
        browsed = at
        // Back at the spoken words: follow them again.
        if (at === live && part === livePart)
            follow()
        else if (scrollSeek)
            seekDelay.restart()
        else
            hold.restart()
    }
    function follow() {
        seekDelay.stop()
        hold.stop()
        browsed = -1
    }

    clip: true
    onKeyChanged: fade.restart()
    onVisibleChanged: follow()
    // A new episode starts with an empty transcript.
    onSegmentsChanged: if (segments.length === 0) follow()

    Timer {
        id: hold
        interval: 3500
        onTriggered: root.follow()
    }

    // Seek once the wheel rests, to the first word of the row on screen.
    Timer {
        id: seekDelay
        interval: 250
        onTriggered: {
            const word = root.words[0]
            if (word)
                root.seekRequested(Math.ceil(Number(word.start) * 1000))
            root.follow()
        }
    }

    MouseArea {
        property real remainder: 0

        anchors.fill: parent
        z: 1
        acceptedButtons: Qt.NoButton
        onWheel: wheel => {
            remainder += wheel.angleDelta.y !== 0 ? wheel.angleDelta.y : wheel.pixelDelta.y * 8
            const steps = Math.trunc(remainder / 120)
            remainder -= steps * 120
            // Wheel down reads on, like the tall view.
            for (let i = 0; i < Math.abs(steps); i++)
                root.step(steps > 0 ? -1 : 1)
        }
    }

    NumberAnimation { id: fade; target: row; property: "opacity"; from: 0; to: 1; duration: 180 }

    FontMetrics {
        id: metrics
        font.family: root.fontFamily !== "" ? root.fontFamily
            : Feeds.needsPersianFont(root.lineText) ? Theme.persianFont : Theme.font
        font.pixelSize: root.textSize * Theme.fontScale
    }

    Row {
        id: row

        anchors.centerIn: parent
        layoutDirection: root.rtl ? Qt.RightToLeft : Qt.LeftToRight

        Repeater {
            id: repeater

            model: root.words

            Text {
                required property var modelData
                required property int index

                readonly property bool joined: root.words[index + 1] !== undefined
                    && root.words[index + 1].join === true

                text: modelData.text
                textFormat: Text.PlainText
                width: implicitWidth + (joined ? 0 : metrics.advanceWidth(" "))
                horizontalAlignment: root.rtl ? Text.AlignRight : Text.AlignLeft
                color: root.textColor
                font: metrics.font
                opacity: root.position >= Number(modelData.start) ? 1 : 0.38

                Behavior on opacity { NumberAnimation { duration: 240 } }

                // The left button falls through, to drag the window.
                MouseArea {
                    anchors.fill: parent
                    enabled: root.lookup
                    acceptedButtons: Qt.RightButton
                    onClicked: {
                        let from = parent.index
                        while (from > 0 && root.words[from].join === true)
                            from--
                        let text = String(root.words[from].text)
                        for (let n = from + 1; n < root.words.length && root.words[n].join === true; n++)
                            text += root.words[n].text
                        root.wordRequested(text.replace(
                            /^[\s.,;:!?"'()\[\]«»“”…—-]+|[\s.,;:!?"'()\[\]«»“”…—-]+$/g, ""))
                    }
                }
            }
        }
    }
}
