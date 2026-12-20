import QtQuick
import QtMultimedia
import Quickshell.Widgets
import "Feeds.js" as Feeds
import "../../common"
import "../media"

// A podcast episode player inside the feed reader: cover art, title, a seek
// bar with elapsed and total time, skip back/forward, play/pause and volume.
// It owns a MediaPlayer only while the reader is showing the episode; closing
// the popup drops the decoder with it.
Item {
    id: root

    property string audioUrl: ""
    property string localUrl: ""
    property string source: ""
    readonly property bool localSaved: localUrl !== ""
    // What the decoder is really reading, not just what has been saved.
    readonly property bool offlineSource: source.startsWith("file:")
    // The saved copy is still being looked for.
    property bool localPending: false
    property bool playTimedOut: false
    property string title: ""
    property string author: ""
    property string image: ""
    property int durationHint: 0
    property bool live: true
    // The computer's output volume, shared with the media popup and the bar.
    readonly property real volume: MediaData.volume
    readonly property bool muted: MediaData.muted

    property bool ended: false
    property string error: ""
    property string notice: ""
    property bool playOnLoad: false
    property bool resetting: false
    property real pendingSeekMs: -1
    // Play was asked for, but the sound has not started moving yet.
    property bool waiting: false
    property real waitFrom: 0
    readonly property bool loading: error === "" && !ended && (playOnLoad || waiting
        || playTimer.running
        || (playing && media.mediaStatus === MediaPlayer.StalledMedia))
    property bool downloadBusy: false
    property string downloadKind: ""
    property string downloadMessage: ""

    signal downloadRequested()

    readonly property var media: engine.item ? engine.item.player : null
    readonly property alias downloadButton: audioDownloadButton
    readonly property var output: engine.item ? engine.item.output : null
    readonly property bool playing: media !== null
        && media.playbackState === MediaPlayer.PlayingState
    readonly property real positionMs: media ? media.position : 0
    readonly property real durationMs: media !== null && media.duration > 0
        ? media.duration : Math.max(0, durationHint) * 1000

    implicitHeight: card.height

    readonly property bool mediaActive: playing || playOnLoad || playTimer.running
    function mediaPause() {
        playOnLoad = false
        stop()
    }
    function mediaResume() { start() }
    Component.onCompleted: FeedData.addPlayer(root)
    Component.onDestruction: FeedData.removePlayer(root)

    // Switch between the stream and the saved copy only while not playing.
    function adoptSource() {
        const next = localUrl !== "" ? localUrl : audioUrl
        if (playing || next === source)
            return
        const at = media ? media.position : 0
        if (at > 0)
            pendingSeekMs = at
        source = next
    }

    onLocalUrlChanged: adoptSource()
    onLocalPendingChanged: {
        if (!localPending && playTimer.running) {
            playTimer.stop()
            start()
        }
    }
    onPlayingChanged: if (!playing) adoptSource()

    onAudioUrlChanged: {
        playTimer.stop()
        waiting = false
        source = localUrl !== "" ? localUrl : audioUrl
        ended = false
        error = ""
        notice = ""
        playOnLoad = false
        pendingSeekMs = -1
    }

    onLiveChanged: {
        if (!live) {
            playTimer.stop()
            waiting = false
            ended = false
            error = ""
            notice = ""
            playOnLoad = false
            resetting = false
        }
    }

    function say(text) {
        notice = text
        noticeTimer.restart()
    }

    function beginPlay() {
        // Give the lookup a moment, so a saved episode is not streamed.
        if (localPending && !playTimedOut) {
            playTimer.restart()
            return
        }
        playTimedOut = false
        playTimer.stop()
        adoptSource()
        waitFrom = media.position
        waiting = true
        media.play()
    }

    function sayVolume(level) {
        say("Volume " + Math.round(level * 100) + "%")
    }

    function setVolume(v) {
        if (!MediaData.sinkReady)
            return
        const next = Math.max(0, Math.min(1, v))
        MediaData.setVolume(next)
        sayVolume(next)
    }

    // Scrolling while muted starts from zero.
    function changeVolume(delta) {
        if (!MediaData.sinkReady)
            return
        const next = Math.max(0, Math.min(1, (MediaData.sinkMuted ? 0 : MediaData.sinkVolume) + delta))
        MediaData.changeVolume(delta)
        sayVolume(next)
    }

    function togglePlayback() {
        if (playTimer.running)
            return
        if (error !== "") {
            retry()
            return
        }
        if (!media) {
            if (live && audioUrl !== "")
                playOnLoad = true
            return
        }
        if (media.playbackState === MediaPlayer.PlayingState) {
            media.pause()
        } else {
            if (ended) {
                media.position = 0
                ended = false
            }
            beginPlay()
        }
    }

    function start() {
        if (playTimer.running)
            return
        if (error !== "") {
            retry()
            return
        }
        if (!media) {
            if (live && audioUrl !== "")
                playOnLoad = true
            return
        }
        if (media.playbackState !== MediaPlayer.PlayingState) {
            if (ended) {
                media.position = 0
                ended = false
            }
            beginPlay()
        }
    }

    function stop() {
        playTimer.stop()
        if (media)
            media.pause()
    }

    function seekTo(ms) {
        const target = Math.max(0, Number(ms) || 0)
        const limit = durationMs > 0 ? Math.min(target, durationMs) : target
        if (!media) {
            // A line clicked while the decoder is still being built is
            // applied as soon as the player exists.
            if (live && audioUrl !== "")
                pendingSeekMs = limit
            return
        }
        const ready = media.mediaStatus === MediaPlayer.LoadedMedia
            || media.mediaStatus === MediaPlayer.BufferingMedia
            || media.mediaStatus === MediaPlayer.BufferedMedia
            || media.mediaStatus === MediaPlayer.StalledMedia
            || media.mediaStatus === MediaPlayer.EndOfMedia
        if (ready) {
            pendingSeekMs = -1
            media.position = Math.round(limit)
        } else {
            pendingSeekMs = limit
        }
        if (ended && (durationMs <= 0 || limit < durationMs - 500))
            ended = false
    }

    function seekBy(seconds) {
        if (!media || durationMs <= 0)
            return
        seekTo(positionMs + seconds * 1000)
        say((seconds > 0 ? "+" : "\u2212") + Math.abs(seconds) + " s")
    }

    function toggleMute() {
        if (!MediaData.sinkReady)
            return
        const mute = !MediaData.sinkMuted && MediaData.sinkVolume > 0.001
        MediaData.toggleMute()
        if (mute)
            say("Muted")
        else
            sayVolume(MediaData.volume)
    }

    function retry() {
        if (!live || audioUrl === "")
            return
        error = ""
        playOnLoad = true
        resetting = true
        Qt.callLater(() => { root.resetting = false })
    }

    Loader {
        id: engine

        active: root.live && root.audioUrl !== "" && !root.resetting
        sourceComponent: Item {
            readonly property alias player: media
            readonly property alias output: audio

            MediaPlayer {
                id: media

                source: root.source
                audioOutput: audio

                onMediaStatusChanged: {
                    if (mediaStatus === MediaPlayer.EndOfMedia) {
                        root.ended = true
                    } else if (mediaStatus === MediaPlayer.LoadedMedia) {
                        root.error = ""
                        if (root.pendingSeekMs >= 0) {
                            media.position = Math.round(root.pendingSeekMs)
                            root.pendingSeekMs = -1
                        }
                        if (position === 0)
                            root.ended = false
                    }
                }
                onPlaybackStateChanged: {
                    if (playbackState === MediaPlayer.PlayingState)
                        root.ended = false
                    else
                        root.waiting = false
                }
                // A small step forward means sound; a jump is only a seek.
                onPositionChanged: {
                    if (!root.waiting || playbackState !== MediaPlayer.PlayingState)
                        return
                    const step = position - root.waitFrom
                    if (step > 0 && step < 2000)
                        root.waiting = false
                    else
                        root.waitFrom = position
                }
                onErrorOccurred: (code, message) => {
                    root.waiting = false
                    if (message && message !== "")
                        root.error = message
                }
            }

            // An open stream stays pinned to the device it started on, so
            // follow the default output (headphones plugged in or paired).
            MediaDevices { id: devices }

            AudioOutput {
                id: audio
                device: devices.defaultAudioOutput
                volume: 1.0
            }
        }
        onLoaded: {
            if (root.playOnLoad) {
                root.playOnLoad = false
                Qt.callLater(() => {
                    if (root.media)
                        root.beginPlay()
                })
            }
        }
    }

    // Stream anyway if the lookup never answers.
    Timer {
        id: playTimer
        interval: 2000
        onTriggered: {
            root.playTimedOut = true
            root.beginPlay()
        }
    }

    Timer {
        id: noticeTimer
        interval: 1400
        onTriggered: root.notice = ""
    }

    Rectangle {
        id: card

        width: root.width
        height: content.implicitHeight + 24
        radius: 14
        color: Theme.surface
        border.width: 1
        border.color: Theme.border

        Column {
            id: content

            x: 12
            y: 12
            width: parent.width - 24
            spacing: 10

            // Cover, episode title and show name.
            Item {
                width: parent.width
                height: Math.max(cover.height, info.implicitHeight)

                ClippingRectangle {
                    id: cover

                    width: 78
                    height: 78
                    radius: 12
                    color: Theme.surfaceHover

                    Image {
                        id: coverImage

                        anchors.fill: parent
                        source: root.image
                        fillMode: Image.PreserveAspectCrop
                        sourceSize.width: 240
                        asynchronous: true
                        smooth: true
                        visible: status === Image.Ready
                    }

                    Icon {
                        anchors.centerIn: parent
                        visible: coverImage.status !== Image.Ready
                        name: "headphones"
                        size: 28
                        strokeWidth: 1.7
                        color: Theme.textMuted
                    }
                }

                Column {
                    id: info

                    anchors {
                        left: cover.right
                        leftMargin: 12
                        right: parent.right
                        top: parent.top
                    }
                    spacing: 4

                    Text {
                        id: titleText

                        readonly property bool rtl: Feeds.isRtl(text)

                        width: parent.width
                        text: root.title !== "" ? root.title : "Podcast episode"
                        wrapMode: Text.Wrap
                        maximumLineCount: 2
                        elide: Text.ElideRight
                        horizontalAlignment: rtl ? Text.AlignRight : Text.AlignLeft
                        color: Theme.text
                        font.family: Feeds.needsPersianFont(text) ? Theme.persianFont : Theme.font
                        font.pixelSize: 12 * Theme.fontScale
                        font.weight: Font.DemiBold
                        lineHeight: Feeds.needsPersianFont(text) ? 1.5 : 1.2
                        lineHeightMode: Text.ProportionalHeight
                    }

                    Text {
                        width: parent.width
                        visible: text !== ""
                        text: root.author
                        elide: Text.ElideRight
                        color: Theme.textMuted
                        font.family: Feeds.needsPersianFont(text) ? Theme.persianFont : Theme.font
                        font.pixelSize: 10 * Theme.fontScale
                    }

                    // Where the sound comes from, once a download exists.
                    Rectangle {
                        id: sourceBadge

                        visible: root.error === "" && (root.offlineSource || root.localSaved)
                        width: Math.min(parent.width, badgeRow.implicitWidth + 16)
                        height: badgeRow.implicitHeight + 8
                        radius: height / 2
                        color: root.offlineSource ? Theme.alpha(Theme.accent, 0.16) : Theme.surface

                        Row {
                            id: badgeRow

                            anchors.centerIn: parent
                            spacing: 5

                            Icon {
                                anchors.verticalCenter: parent.verticalCenter
                                name: root.offlineSource ? "check" : "download"
                                size: 11
                                strokeWidth: 2.2
                                color: sourceText.color
                            }

                            Text {
                                id: sourceText

                                anchors.verticalCenter: parent.verticalCenter
                                text: !root.offlineSource ? "Streaming. Pause to use download"
                                    : root.playing ? "Playing offline" : "Ready to play offline"
                                color: root.offlineSource ? Theme.accent : Theme.textMuted
                                font.family: Theme.font
                                font.pixelSize: 9 * Theme.fontScale
                                font.weight: Font.DemiBold
                            }
                        }
                    }

                    Text {
                        width: parent.width
                        visible: root.error !== ""
                        text: root.error
                        wrapMode: Text.Wrap
                        maximumLineCount: 2
                        elide: Text.ElideRight
                        color: Theme.warning
                        font.family: Theme.font
                        font.pixelSize: 10 * Theme.fontScale
                    }
                }
            }

            // Seek bar, elapsed time and total duration.
            Item {
                width: parent.width
                height: 36

                SeekBar {
                    id: seek

                    anchors {
                        left: parent.left
                        right: parent.right
                        top: parent.top
                        topMargin: 3
                    }
                    value: root.positionMs
                    maximum: root.durationMs
                    seekable: root.durationMs > 0
                    onSeeked: to => root.seekTo(to)
                }

                Item {
                    anchors {
                        left: parent.left
                        right: parent.right
                        top: seek.bottom
                        topMargin: 3
                    }
                    height: 14

                    Text {
                        id: elapsedText

                        anchors.left: parent.left
                        text: Feeds.clock(root.positionMs / 1000)
                        color: Theme.textMuted
                        font.family: Theme.font
                        font.pixelSize: 9 * Theme.fontScale
                    }

                    Text {
                        id: totalText

                        anchors.right: parent.right
                        text: root.durationMs > 0 ? Feeds.clock(root.durationMs / 1000) : "--:--"
                        color: Theme.textMuted
                        font.family: Theme.font
                        font.pixelSize: 9 * Theme.fontScale
                    }

                    Text {
                        anchors {
                            left: elapsedText.right
                            right: totalText.left
                            leftMargin: 8
                            rightMargin: 8
                            verticalCenter: parent.verticalCenter
                        }
                        horizontalAlignment: Text.AlignHCenter
                        elide: Text.ElideRight
                        text: root.notice !== "" ? root.notice : root.downloadMessage
                        visible: text !== ""
                        color: root.notice !== "" ? Theme.accent : Theme.textMuted
                        font.family: Theme.font
                        font.pixelSize: 9 * Theme.fontScale
                        font.weight: root.notice !== "" ? Font.DemiBold : Font.Normal
                    }
                }
            }

            // Skip back 15 s, play/pause, skip forward 30 s, mute.
            Item {
                id: controls

                width: parent.width
                height: 42

                Row {
                    anchors.centerIn: parent
                    spacing: 14

                    Item {
                        id: backButton

                        anchors.verticalCenter: parent.verticalCenter
                        width: 38
                        height: 38
                        opacity: root.media !== null ? 1 : 0.4

                        Rectangle {
                            anchors.fill: parent
                            radius: width / 2
                            color: backMouse.containsMouse ? Theme.surfaceHover : "transparent"
                            Behavior on color { ColorAnimation { duration: 110 } }
                        }

                        Icon {
                            anchors.centerIn: parent
                            name: "replay"
                            size: 28
                            strokeWidth: 1.7
                            color: Theme.text
                        }

                        Text {
                            anchors.centerIn: parent
                            text: "15"
                            color: Theme.text
                            font.family: Theme.font
                            font.pixelSize: 8 * Theme.fontScale
                            font.weight: Font.DemiBold
                        }

                        MouseArea {
                            id: backMouse
                            anchors.fill: parent
                            enabled: root.media !== null && root.durationMs > 0
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: root.seekBy(-15)
                        }
                    }

                    IconButton {
                        anchors.verticalCenter: parent.verticalCenter
                        size: 42
                        iconSize: 20
                        primary: true
                        icon: root.ended ? "replay" : root.playing ? "pause" : "play"
                        onClicked: root.togglePlayback()

                        BusyRing {
                            anchors { fill: parent; margins: -5 }
                            running: root.loading
                        }
                    }

                    Item {
                        id: forwardButton

                        anchors.verticalCenter: parent.verticalCenter
                        width: 38
                        height: 38
                        opacity: root.media !== null ? 1 : 0.4

                        Rectangle {
                            anchors.fill: parent
                            radius: width / 2
                            color: forwardMouse.containsMouse ? Theme.surfaceHover : "transparent"
                            Behavior on color { ColorAnimation { duration: 110 } }
                        }

                        Icon {
                            anchors.centerIn: parent
                            name: "replay"
                            size: 28
                            strokeWidth: 1.7
                            color: Theme.text
                            rotation: 180
                        }

                        Text {
                            anchors.centerIn: parent
                            text: "30"
                            color: Theme.text
                            font.family: Theme.font
                            font.pixelSize: 8 * Theme.fontScale
                            font.weight: Font.DemiBold
                        }

                        MouseArea {
                            id: forwardMouse
                            anchors.fill: parent
                            enabled: root.media !== null && root.durationMs > 0
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: root.seekBy(30)
                        }
                    }
                }

                Row {
                    anchors {
                        right: parent.right
                        verticalCenter: parent.verticalCenter
                    }
                    spacing: 4

                    IconButton {
                        id: audioDownloadButton

                        anchors.verticalCenter: parent.verticalCenter
                        size: 34
                        iconSize: 17
                        tonal: true
                        enabled: !root.downloadBusy
                        readonly property bool busy: root.downloadBusy && root.downloadKind === "offline"
                        spinning: busy
                        // Saved shows a tick; pointing at it offers removal.
                        icon: busy ? "spinner" : root.localSaved ? (hovered ? "trash" : "check") : "download"
                        iconColor: root.localSaved ? Theme.accent : Theme.text
                        onClicked: root.downloadRequested()
                    }

                    VolumeRing {
                        anchors.verticalCenter: parent.verticalCenter
                        value: root.volume
                        muted: root.muted
                        onSetRequested: v => root.setVolume(v)
                        onStepRequested: delta => root.changeVolume(delta)
                        onMuteRequested: root.toggleMute()
                    }
                }
            }
        }
    }
}
