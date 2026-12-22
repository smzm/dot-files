import QtQuick
import QtMultimedia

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

    function open(path) {
        media.stop()
        media.source = MediaData.fileUrl(path)
        media.play()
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
        media.stop()
        media.source = ""
    }

    property MediaPlayer backend: MediaPlayer {
        id: media

        audioOutput: AudioOutput {}
        // Decode pictures only while something shows them. With the popup
        // closed the audio carries on and the video work stops.
        videoOutput: MediaData.videoOn && (MediaData.activePopups > 0 || MediaData.videoFullscreen)
            ? engine.output : null

        onMediaStatusChanged: {
            if (mediaStatus === MediaPlayer.EndOfMedia)
                MediaData.playbackEnded()
            else if (mediaStatus === MediaPlayer.LoadedMedia || mediaStatus === MediaPlayer.BufferedMedia)
                MediaData.applyPendingSeek()
        }

        onErrorOccurred: (error, errorString) => MediaData.playbackFailed(errorString)
    }
}
