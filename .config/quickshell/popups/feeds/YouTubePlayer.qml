import QtQuick
import QtMultimedia
import Quickshell.Widgets
import "../media/Chapters.js" as Chapters
import "../media/Subtitles.js" as Subtitles
import "../../common"

// A YouTube video inside the reader. Low qualities are one stream with sound;
// higher ones are a silent picture plus a separate audio stream, which leads
// while the picture is nudged to stay with it.
Item {
    id: yt

    property string videoId: ""
    property string poster: ""
    property string screenName: ""
    property bool live: true

    readonly property bool isYouTube: true
    readonly property bool isGif: false
    property bool started: false
    property bool wantPlaying: false
    property var info: null
    property int quality: -1
    property string error: ""
    property real pendingMs: -1
    property int subtitleIndex: -1
    property var cues: []
    property real volume: 0.9
    property bool muted: false
    // "", "quality", "subtitles" or "chapters"
    property string menu: ""
    property string notice: ""

    readonly property var qualities: info ? info.qualities : []
    readonly property var current: quality >= 0 && quality < qualities.length ? qualities[quality] : null
    readonly property bool split: current !== null && current.audio !== ""
    readonly property var picture: engine.item ? engine.item.picture : null
    readonly property var sound: engine.item ? engine.item.sound : null
    readonly property var master: split ? sound : picture
    readonly property bool playing: wantPlaying && master !== null && master.playbackState === MediaPlayer.PlayingState
    readonly property bool loading: started && error === ""
        && (info === null || isLoading(picture) || (split && isLoading(sound)))
    readonly property real positionMs: pendingMs >= 0 ? pendingMs : master ? master.position : 0
    readonly property real durationMs: master && master.duration > 0 ? master.duration
        : (info ? info.duration * 1000 : 0)
    readonly property var chapters: info ? Chapters.fromInfo(info.chapters) : []
    readonly property int chapterIndex: Chapters.indexAt(chapters, positionMs / 1000)
    readonly property var subtitles: info ? info.subtitles : []
    readonly property string subtitleText: {
        const t = positionMs / 1000
        const i = Subtitles.indexAt(cues, t)
        return i >= 0 && t <= cues[i].end ? cues[i].text : ""
    }
    readonly property bool fullscreen: FeedData.videoFullscreen && FeedData.videoController === yt

    implicitHeight: Math.round(width * 9 / 16)

    function isLoading(p) { return p !== null && p.mediaStatus === MediaPlayer.LoadingMedia }

    function isReady(p) {
        return p !== null && p.mediaStatus !== MediaPlayer.NoMedia && p.mediaStatus !== MediaPlayer.LoadingMedia
            && p.mediaStatus !== MediaPlayer.InvalidMedia
    }

    function say(text) {
        notice = text
        noticeTimer.restart()
    }

    function release() {
        for (const p of [picture, sound]) {
            if (p) {
                p.stop()
                p.source = ""
            }
        }
    }

    function stop() {
        release()
        if (fullscreen)
            FeedData.exitTweetVideoFullscreen()
        started = wantPlaying = false
        info = null
        quality = -1
        pendingMs = -1
        subtitleIndex = -1
        cues = []
        menu = error = notice = ""
    }

    function start() {
        if (videoId === "")
            return
        error = ""
        started = wantPlaying = true
        FeedData.resolveVideo(videoId)
    }

    // Start again with fresh addresses (they expire after a few hours).
    function retry() {
        const at = positionMs
        stop()
        pendingMs = at > 0 ? at : -1
        start()
    }

    function setQuality(i, remember) {
        if (i < 0 || i >= qualities.length)
            return
        const at = positionMs
        release()
        pendingMs = at > 0 ? at : -1
        quality = i
        picture.source = current.video
        sound.source = current.audio
        menu = ""
        if (remember) {
            FeedData.setSetting("videoHeight", current.height)
            say(current.label)
        }
        Qt.callLater(resume)
    }

    // Applies a waiting seek and play/pause once every stream is loaded.
    function resume() {
        if (!current || !isReady(picture) || (split && !isReady(sound)))
            return
        if (pendingMs >= 0) {
            const at = pendingMs
            pendingMs = -1
            picture.position = at
            if (split)
                sound.position = at
        }
        for (const p of split ? [picture, sound] : [picture]) {
            if (wantPlaying)
                p.play()
            else
                p.pause()
        }
    }

    readonly property bool mediaActive: started && wantPlaying && error === ""
    function mediaPause() { if (mediaActive) togglePlayback() }
    function mediaResume() { if (started && !wantPlaying) togglePlayback() }
    Component.onCompleted: FeedData.addPlayer(yt)
    Component.onDestruction: FeedData.removePlayer(yt)

    function togglePlayback() {
        if (!started || error !== "") {
            error !== "" ? retry() : start()
            return
        }
        if (!wantPlaying && master && master.mediaStatus === MediaPlayer.EndOfMedia)
            pendingMs = 0
        wantPlaying = !wantPlaying
        resume()
    }

    function seekTo(ms) {
        if (durationMs <= 0)
            return
        pendingMs = Math.max(0, Math.min(durationMs - 500, ms))
        resume()
    }

    // From a timestamp in the description; starts the video if needed.
    function jumpTo(seconds) {
        if (!started || durationMs <= 0) {
            pendingMs = seconds * 1000
            if (!started)
                start()
        } else {
            seekTo(seconds * 1000)
        }
    }

    function seekBy(seconds) {
        if (durationMs <= 0)
            return
        seekTo(positionMs + seconds * 1000)
        say((seconds > 0 ? "+" : "\u2212") + Math.abs(seconds) + " s")
    }

    function setVolume(v) {
        volume = Math.max(0, Math.min(1, v))
        muted = false
        say("Volume " + Math.round(volume * 100) + "%")
    }

    function toggleMute() {
        muted = !muted
        say(muted ? "Muted" : "Volume " + Math.round(volume * 100) + "%")
    }

    function setSubtitle(i) {
        subtitleIndex = i
        cues = []
        menu = ""
        if (i >= 0) {
            say("Loading subtitles\u2026")
            FeedData.loadSubtitle(subtitles[i].url)
        } else {
            say("Subtitles off")
        }
    }

    function toggleSubtitles() {
        if (subtitles.length > 0)
            setSubtitle(subtitleIndex >= 0 ? -1 : 0)
        else
            say("No subtitles for this video")
    }

    function toggleFullscreen() {
        if (fullscreen)
            FeedData.exitTweetVideoFullscreen()
        else
            FeedData.enterTweetVideoFullscreen(yt, screenName)
    }

    function failed(message) {
        if (!started)
            return
        // Some streams are refused: try the next quality down first.
        if (quality >= 0 && quality + 1 < qualities.length) {
            say("That quality failed, trying a lower one")
            setQuality(quality + 1, false)
        } else {
            wantPlaying = false
            error = message || "This video could not be played"
        }
    }

    onVideoIdChanged: stop()
    onLiveChanged: if (!live) stop()

    Connections {
        target: FeedData

        function onStreamChanged() {
            const data = FeedData.stream
            if (!data || data.key !== yt.videoId || !yt.started || yt.info)
                return
            if (!data.ok) {
                yt.error = data.error
                yt.wantPlaying = false
                return
            }
            yt.info = data
            const wanted = FeedData.videoHeight
            const i = data.qualities.findIndex(q => q.height <= wanted)
            yt.setQuality(i >= 0 ? i : data.qualities.length - 1, false)
        }

        function onSubtitleDataChanged() {
            const data = FeedData.subtitleData
            const track = yt.subtitles[yt.subtitleIndex]
            if (!data || !track || data.key !== track.url)
                return
            yt.cues = data.ok ? Subtitles.parse(data.text, track.auto) : []
            yt.say(data.ok ? track.name : data.error)
        }
    }

    // The players exist only while a video is open: closing destroys them
    // together with their decoders and buffered data.
    Loader {
        id: engine
        active: yt.started
        sourceComponent: Item {
            readonly property alias picture: pictureItem
            readonly property alias sound: soundItem

            MediaPlayer {
                id: pictureItem
                videoOutput: yt.fullscreen && FeedData.videoSurface ? FeedData.videoSurface : inlineOutput
                audioOutput: yt.split ? null : pictureAudio
                onMediaStatusChanged: {
                    if (mediaStatus === MediaPlayer.LoadedMedia)
                        Qt.callLater(yt.resume)
                    else if (mediaStatus === MediaPlayer.EndOfMedia && !yt.split)
                        yt.wantPlaying = false
                }
                onErrorOccurred: (code, message) => Qt.callLater(yt.failed, message)
            }

            MediaPlayer {
                id: soundItem
                audioOutput: AudioOutput { volume: yt.volume; muted: yt.muted }
                onMediaStatusChanged: {
                    if (mediaStatus === MediaPlayer.LoadedMedia)
                        Qt.callLater(yt.resume)
                    else if (mediaStatus === MediaPlayer.EndOfMedia && yt.split) {
                        pictureItem.pause()
                        yt.wantPlaying = false
                    }
                }
                onErrorOccurred: (code, message) => Qt.callLater(yt.failed, message)
            }

            AudioOutput { id: pictureAudio; volume: yt.volume; muted: yt.muted }
        }
    }

    // Keeps the silent picture with the sound: small drift is corrected by
    // speed, a large one by jumping.
    Timer {
        interval: 500
        repeat: true
        running: yt.split && yt.playing
        onTriggered: {
            const drift = picture.position - sound.position
            if (Math.abs(drift) > 1500)
                picture.position = sound.position
            picture.playbackRate = Math.abs(drift) < 120 || Math.abs(drift) > 1500 ? 1
                : drift > 0 ? 0.95 : 1.05
        }
    }

    Timer { id: noticeTimer; interval: 1200; onTriggered: yt.notice = "" }

    ClippingRectangle {
        anchors.fill: parent
        radius: 14
        color: "#000000"

        Image {
            anchors.fill: parent
            visible: !yt.started || yt.info === null
            source: yt.poster
            cache: false
            fillMode: Image.PreserveAspectCrop
            asynchronous: true
        }

        VideoOutput {
            id: inlineOutput
            anchors.fill: parent
        }

        YouTubeOverlay {
            anchors.fill: parent
            controller: yt
        }
    }
}
