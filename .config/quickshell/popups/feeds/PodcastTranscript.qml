import QtQuick
import "Feeds.js" as Feeds
import "../../common"

// The transcript of the open podcast episode. Segments appear while the
// episode is transcribed; the word being spoken is highlighted and the list
// follows the current line, and clicking a line jumps playback to its start.
// Transcription starts only when the person asks for it.
Item {
    id: root

    property var segments: []
    property int activeIndex: -1
    property real position: 0
    property bool loading: false
    property bool done: false
    property string error: ""
    property string status: ""
    property string lang: ""
    property real langP: 0
    property bool cached: false
    property bool downloadBusy: false
    property string downloadKind: ""

    signal seekRequested(real ms)
    signal transcriptRequested()
    signal downloadRequested()
    signal pinRequested()
    signal pauseRequested()
    signal playRequested()
    property bool pinned: false

    readonly property alias requestButton: generateButton
    readonly property alias retryButton: tryAgainButton
    readonly property alias downloadButton: saveTranscriptButton
    readonly property alias list: lyrics
    readonly property alias pinButton: dockButton
    readonly property bool saving: downloadBusy && downloadKind === "transcript"

    readonly property string langLabel: {
        if (lang === "")
            return ""
        let label = lang.toUpperCase()
        if (langP > 0 && langP < 0.999)
            label += " \u00B7 " + Math.round(langP * 100) + "%"
        if (cached)
            label += " \u00B7 saved"
        return label
    }

    implicitHeight: panel.implicitHeight

    function closeMeaning() {
        if (DictionaryData.owner === root)
            DictionaryData.close()
    }
    onSegmentsChanged: if (segments.length === 0) closeMeaning()
    onVisibleChanged: if (!visible) closeMeaning()

    // Height changes (lines arriving, errors) glide instead of jumping.
    clip: true
    Behavior on height { NumberAnimation { duration: 280; easing.type: Easing.OutCubic } }

    Column {
        id: panel

        width: parent.width
        spacing: 8

        Item {
            width: parent.width
            height: 32

            Text {
                id: heading

                anchors.verticalCenter: parent.verticalCenter
                text: "Transcript"
                color: Theme.text
                font.family: Theme.font
                font.pixelSize: 10.5 * Theme.fontScale
                font.weight: Font.DemiBold
            }

            Text {
                anchors {
                    left: heading.right
                    right: actions.left
                    leftMargin: 10
                    rightMargin: 8
                    verticalCenter: parent.verticalCenter
                }
                horizontalAlignment: Text.AlignRight
                elide: Text.ElideRight
                text: root.loading ? (root.status || "Preparing\u2026") : root.langLabel
                color: Theme.textMuted
                font.family: Theme.font
                font.pixelSize: 9.5 * Theme.fontScale
            }

            Row {
                id: actions

                anchors { right: parent.right; verticalCenter: parent.verticalCenter }
                spacing: 4

                IconButton {
                    id: generateButton
                    visible: root.segments.length === 0 && !root.loading && !root.done && root.error === ""
                    size: 30
                    iconSize: 16
                    tonal: true
                    icon: "cc"
                    onClicked: root.transcriptRequested()
                }

                IconButton {
                    id: saveTranscriptButton
                    visible: root.done && root.segments.length > 0
                    size: 30
                    iconSize: 16
                    enabled: !root.downloadBusy
                    spinning: root.saving
                    icon: root.saving ? "spinner" : "download"
                    onClicked: root.downloadRequested()
                }

                IconButton {
                    size: 30
                    iconSize: 16
                    visible: root.segments.length > 0
                    icon: "book"
                    iconColor: TranscriptStyle.values.dictEnabled ? Theme.accent : Theme.text
                    onClicked: {
                        TranscriptStyle.set("dictEnabled", !TranscriptStyle.values.dictEnabled)
                        root.closeMeaning()
                    }
                }

                IconButton {
                    id: dockButton
                    size: 30
                    iconSize: 16
                    icon: "pip"
                    iconColor: root.pinned ? Theme.accent : Theme.text
                    onClicked: root.pinRequested()
                }
            }
        }

        Rectangle {
            id: errorBox

            visible: root.error !== ""
            width: parent.width
            height: errorRow.implicitHeight + 20
            radius: 12
            color: Theme.surface
            border.width: 1
            border.color: Theme.border

            Row {
                id: errorRow

                anchors {
                    left: parent.left
                    right: parent.right
                    leftMargin: 10
                    rightMargin: 10
                    verticalCenter: parent.verticalCenter
                }
                spacing: 8

                Icon {
                    anchors.verticalCenter: parent.verticalCenter
                    name: "shieldalert"
                    size: 14
                    color: Theme.warning
                }

                Text {
                    width: errorRow.width - 14 - tryAgainButton.width - 16
                    text: root.error
                    textFormat: Text.PlainText
                    wrapMode: Text.Wrap
                    color: Theme.textMuted
                    font.family: Feeds.needsPersianFont(text) ? Theme.persianFont : Theme.font
                    font.pixelSize: 10 * Theme.fontScale
                    lineHeight: 1.3
                    lineHeightMode: Text.ProportionalHeight
                }

                Button {
                    id: tryAgainButton

                    anchors.verticalCenter: parent.verticalCenter
                    implicitHeight: 28
                    label: "Try again"
                    icon: "retry"
                    kind: "tonal"
                    onClicked: root.transcriptRequested()
                }
            }
        }

        Text {
            visible: root.segments.length === 0 && root.error === "" && (root.loading || root.done)
            width: parent.width
            horizontalAlignment: Text.AlignHCenter
            wrapMode: Text.Wrap
            text: root.loading ? (root.status || "Preparing the transcript\u2026")
                : "No speech was found in this episode."
            color: Theme.textMuted
            font.family: Theme.font
            font.pixelSize: 10 * Theme.fontScale
        }

        Text {
            visible: lyrics.visible && lyrics.lookup
            width: parent.width
            text: "Right-click a word for its meaning."
            color: Theme.textMuted
            font.family: Theme.font
            font.pixelSize: 9.5 * Theme.fontScale
        }

        LyricsView {
            id: lyrics

            opacity: root.segments.length > 0 ? 1 : 0
            visible: root.segments.length > 0
            Behavior on opacity { NumberAnimation { duration: 320 } }
            width: parent.width
            height: 280
            segments: root.segments
            activeIndex: root.activeIndex
            position: root.position
            onSeekRequested: ms => root.seekRequested(ms)
            lookup: TranscriptStyle.values.dictEnabled
            onWordRequested: word => {
                if (word === "")
                    return
                root.pauseRequested()
                DictionaryData.lookup(word, root)
            }

            // A child of the list would scroll with it, so it sits on the root.
            DictionaryCard {
                parent: root
                y: panel.y + lyrics.y
                width: lyrics.width
                height: lyrics.height
                host: root
                onPlayRequested: root.playRequested()
            }
        }
    }
}
