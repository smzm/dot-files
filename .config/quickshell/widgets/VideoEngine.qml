import QtQuick
import QtMultimedia
import ".."

// The one player for saved audio and video. It is created on demand by
// MediaData (only the first time a saved file is played), so a system
// without QtMultimedia simply falls back to mpv.
//
// It has no picture of its own: it draws into `output`, the VideoOutput of
// whichever popup is currently open.
QtObject {
    id: engine

    property var output: MediaData.videoSurface

    readonly property bool playing: media.playbackState === MediaPlayer.PlayingState
    readonly property real position: media.position / 1000
    readonly property real duration: media.duration > 0 ? media.duration / 1000 : 0
    readonly property bool seekable: media.seekable
    property real pendingStart: -1

    function open(path) {
        pendingStart = -1
        media.stop()
        media.source = MediaData.fileUrl(path)
        media.play()
    }

    function openUrl(url, startSeconds) {
        pendingStart = startSeconds > 0 ? startSeconds : -1
        media.stop()
        media.source = url
        media.play()
    }

    function applyPendingStart() {
        if (pendingStart < 0 || !media.seekable || media.duration <= 0)
            return
        const target = Math.min(pendingStart * 1000, Math.max(0, media.duration - 1000))
        pendingStart = -1
        media.position = target
    }

    function toggle() {
        if (engine.playing)
            media.pause()
        else
            media.play()
    }

    function seek(seconds) {
        media.position = Math.round(seconds * 1000)
    }

    function stop() {
        pendingStart = -1
        media.stop()
        media.source = ""
    }

    property MediaPlayer backend: MediaPlayer {
        id: media

        audioOutput: AudioOutput {}
        videoOutput: MediaData.videoOn ? engine.output : null

        onMediaStatusChanged: {
            if (mediaStatus === MediaPlayer.EndOfMedia)
                MediaData.playbackEnded()
        }

        onDurationChanged: engine.applyPendingStart()
        onSeekableChanged: engine.applyPendingStart()
        onErrorOccurred: (error, errorString) => MediaData.playbackFailed(errorString)
    }
}
