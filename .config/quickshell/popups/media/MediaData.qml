pragma Singleton
import Quickshell
import Quickshell.Io
import Quickshell.Services.Mpris
import Quickshell.Services.Pipewire
import QtQuick
import "Chapters.js" as Chapters
import "Subtitles.js" as Subs
import "../../common"

// Everything the media widget knows, shared by all monitors.
//
// Players come from MPRIS, which Firefox, Chrome, Chromium, Brave, Edge,
// Vivaldi, Zen, Spotify, mpv (with mpv-mpris) and most other players expose.
// Lyrics come from LRCLIB and are cached on disk. Downloads use yt-dlp.
Singleton {
    id: root

    // ---- settings ----------------------------------------------------
    // Set to true to ignore players that are not web browsers.
    readonly property bool browsersOnly: false
    // Hide the bar icon completely while no player exists.
    readonly property bool hideWhenIdle: false
    // Where downloads go (Audio and Video subfolders are created inside).
    // Changed with the gear button in the download sheet.
    readonly property string defaultDownloadDir: Quickshell.env("HOME") + "/Music/Quickshell"
    readonly property string downloadDir: saved.downloadDir || defaultDownloadDir
    // One-shot request consumed by Bar.qml when the pointer leaves immediately
    // after approving a similar-upload search. It does not change normal hides.
    property bool similarSearchPopupHoldPending: false
    // Shared by the popup and fullscreen player: false shows total duration,
    // true shows the remaining time as a negative value.
    property bool showRemainingTime: false

    readonly property var audioFormats: ["mp3", "m4a", "opus", "flac", "wav", "ogg"]
    readonly property var videoFormats: ["mp4", "mkv", "webm"]
    readonly property var videoQualities: ["best", "1080", "720", "480"]

    readonly property var browserWords: [
        "firefox", "chrome", "chromium", "brave", "vivaldi", "opera", "edge",
        "zen", "librewolf", "floorp", "waterfox", "thorium", "epiphany",
        "falkon", "qutebrowser", "orion", "tor", "mullvad", "arc"
    ]

    function isBrowser(p) {
        const id = ((p.dbusName || "") + " " + (p.desktopEntry || "") + " "
                    + (p.identity || "")).toLowerCase()
        return root.browserWords.some(w => id.indexOf(w) >= 0)
    }

    // ---- which player to show ------------------------------------------
    // The one that is playing; if several are, keep the one already shown.
    // If none is playing, the one shown last, then the first with a track.
    property var sticky: null

    readonly property var candidates: Mpris.players.values.filter(p =>
        // playerctld is a proxy for the active player, not a separate player.
        // Ignore it here to prevent duplicate selection alongside the real
        // browser/player MPRIS object. Note: this QML filter runs after
        // Quickshell's MPRIS service has queried registered D-Bus players, so
        // it cannot suppress playerctld's NoActivePlayer GetAll warning.
        !p.dbusName.startsWith("org.mpris.MediaPlayer2.playerctld")
        && (p.trackTitle !== "" || p.isPlaying)
        && (!root.browsersOnly || root.isBrowser(p)))

    readonly property var player: {
        const list = root.candidates
        const playing = list.filter(p => p.isPlaying)
        if (playing.length > 0)
            return playing.indexOf(root.sticky) >= 0 ? root.sticky : playing[0]
        if (list.indexOf(root.sticky) >= 0)
            return root.sticky
        return list.length > 0 ? list[0] : null
    }

    // Deferred: writing sticky inside the change handler is a binding loop.
    property var repeatLoopPlayer: null
    property var repeatTargetPlayer: null
    property var repeatPreviousLoopState: null

    onPlayerChanged: {
        Qt.callLater(() => root.sticky = root.player)
        root.externalEngaged = root.player !== null && root.player.isPlaying
        root.externalWasPlaying = root.player !== null && root.player.isPlaying
        root.externalNearEnd = false
        if (root.tracking && browserArtDelay)
            browserArtDelay.restart()

        // Do not leave a repeat-one override behind on a player we stopped
        // controlling. Restore that player's previous repeat setting.
        if (root.repeatLoopPlayer && root.repeatLoopPlayer !== root.player) {
            if (root.repeatLoopPlayer.loopSupported && root.repeatLoopPlayer.canControl
                    && root.repeatPreviousLoopState !== null)
                root.repeatLoopPlayer.loopState = root.repeatPreviousLoopState
            root.repeatLoopPlayer = null
            root.repeatPreviousLoopState = null
        }
        if (root.repeatTargetPlayer && root.repeatTargetPlayer !== root.player) {
            root.repeatTargetPlayer = null
            root.repeatOne = false
        }
    }

    // While a saved file plays inside the popup, it takes over the title,
    // time and controls from the browser player.
    readonly property bool hasPlayer: offline || player !== null
    readonly property bool playing: offline
        ? (engine !== null ? engine.playing
            : (mpvProc.running && !mpvPaused && !mpvEof))
        : (player !== null && player.isPlaying)
    readonly property string source: offline ? (videoOn ? "Offline video" : "Offline audio")
        : player ? (player.identity || "") : ""
    readonly property bool fromBrowser: player !== null && isBrowser(player)
    // A few browser media integrations publish title/artist but omit
    // mpris:artUrl. In that case the popup resolves artwork on demand and
    // keeps the resulting image on disk in Quickshell's cache.
    property var browserArtworkCache: ({})
    property string browserArtworkAttempted: ""
    property string browserArtworkPendingKey: ""
    property var browserArtworkPendingArgs: null
    readonly property string externalArtworkKey: player
        ? Qt.md5([player.dbusName || player.identity || "", player.uniqueId,
            root.trackKey, root.pageUrl(), player.trackArtUrl || ""].join("|")) : ""
    readonly property string artUrl: offline ? coverUrl
        : player ? (browserArtworkCache[externalArtworkKey] || player.trackArtUrl || "") : ""

    // ---- track info, cleaned up -----------------------------------------
    // Browsers give raw page titles: "Artist - Song (Official Video)" with
    // the channel name as artist. Lyrics and file lookups need clean names.
    function cleanTitle(t) {
        return t
            .replace(/\s*[\(\[\{][^\)\]\}]*(official|video|audio|lyrics?|visuali[sz]er|remaster|hd|4k|mv|m\/v|explicit|clip|music)[^\)\]\}]*[\)\]\}]/gi, "")
            .replace(/\s*[\|\-]\s*((official|music|lyrics?|video|audio|visuali[sz]er|hd|4k)\s*)+$/gi, "")
            .replace(/\s+/g, " ")
            .trim()
    }

    function cleanArtist(a) {
        return a
            .replace(/\s*-\s*topic$/i, "")
            .replace(/vevo$/i, "")
            .replace(/\s*official$/i, "")
            .trim()
    }

    function parseTrack(rawTitle, rawArtist) {
        let title = root.cleanTitle(rawTitle || "")
        let artist = root.cleanArtist(rawArtist || "")
        const isTopic = /-\s*topic$/i.test(rawArtist || "")

        // "Artist - Song" in the title wins over a channel name.
        const m = title.match(/^(.+?)\s+[-\u2013\u2014]\s+(.+)$/)
        if (m && !isTopic) {
            artist = root.cleanArtist(m[1])
            title = m[2].trim()
        }
        return { title: title, artist: artist }
    }

    readonly property var parsed: localItem !== null
        ? { title: localItem.title, artist: localItem.artist || "" }
        : root.parseTrack(player ? player.trackTitle : "", player ? player.trackArtist : "")
    readonly property string title: parsed.title
    readonly property string artist: parsed.artist
    readonly property string album: localItem !== null ? (localItem.album || "")
        : player ? (player.trackAlbum || "") : ""
    readonly property string trackKey: (artist + "|" + title).toLowerCase()

    // ---- fonts -------------------------------------------------------------
    // Persian and Arabic text uses the same font as the Jalali calendar.
    function isRtl(text) {
        return /[\u0600-\u06FF\u0750-\u077F\uFB50-\uFDFF\uFE70-\uFEFF]/.test(text || "")
    }

    function fontFor(text) {
        return root.isRtl(text) ? Theme.persianFont : Theme.font
    }

    // ---- system volume -------------------------------------------------------
    // All volume controls in this widget intentionally target the system's
    // default PipeWire audio sink. Do not use MPRIS player.volume here:
    // browsers can expose their own per-tab/player volume, which would change
    // only that stream instead of the whole computer's output.
    readonly property var sink: Pipewire.defaultAudioSink
    readonly property bool sinkReady: sink !== null && sink.audio !== null && sink.audio !== undefined

    PwObjectTracker {
        objects: [root.sink]
    }

    readonly property real sinkVolume: sinkReady ? sink.audio.volume : 1
    readonly property bool sinkMuted: sinkReady && sink.audio.muted

    // These are aliases for the default system sink, used by the player UI.
    readonly property real volume: sinkVolume
    readonly property bool muted: sinkMuted || sinkVolume < 0.005

    property real premute: 0.5

    function setVolume(v) {
        if (!root.sinkReady)
            return

        const x = Math.max(0, Math.min(1, v))
        root.sink.audio.volume = x
        if (x > 0 && root.sink.audio.muted)
            root.sink.audio.muted = false
    }

    function changeVolume(delta) {
        if (!root.sinkReady)
            return

        // Scrolling while muted starts from zero and unmutes on an increase.
        const current = root.sinkMuted ? 0 : root.sinkVolume
        const next = Math.max(0, Math.min(1, current + delta))
        root.setVolume(next)
        // PipeWire's change notification also updates the readout for volume
        // keybindings and other applications. This immediate signal makes
        // scrolling feel responsive, including on slower audio backends.
        root.volumeNudged(next, next < 0.005, delta >= 0 ? 1 : -1)
    }

    function toggleMute() {
        if (!root.sinkReady)
            return

        if (root.sinkMuted) {
            // Preserve the sink's current level when unmuting, including when
            // mute was toggled by a system keybinding or another application.
            root.sink.audio.muted = false
        } else if (root.sinkVolume > 0.001) {
            root.premute = root.sinkVolume
            root.sink.audio.muted = true
        } else {
            root.setVolume(root.premute > 0.001 ? root.premute : 0.5)
        }
    }

    // Fired when the volume changes from outside the popup (a keybinding,
    // another app, the scroll wheel on the bar icon). The bar icon briefly
    // shows the percentage. direction is 1 for up, -1 for down.
    signal volumeNudged(real level, bool muted, int direction)

    // Ignore the changes caused by startup or by switching output device.
    property bool armed: false
    Timer {
        id: armTimer
        interval: 1500
        running: true
        onTriggered: root.armed = true
    }
    onSinkChanged: {
        root.prevSink = root.sinkVolume
        root.armed = false
        armTimer.restart()
    }

    Component.onCompleted: root.prevSink = root.sinkVolume

    function announce(level, muted, delta) {
        // Report actual system-sink changes even while the media popup is open.
        if (root.armed)
            root.volumeNudged(level, muted, delta >= 0 ? 1 : -1)
    }

    property real prevSink: 1
    onSinkVolumeChanged: {
        const d = root.sinkVolume - root.prevSink
        root.prevSink = root.sinkVolume
        if (Math.abs(d) > 0.0005)
            root.announce(root.sinkVolume, root.sinkMuted, d)
    }

    onSinkMutedChanged: {
        root.announce(root.sinkVolume, root.sinkMuted, root.sinkMuted ? -1 : 1)
    }

    // ---- playback --------------------------------------------------------
    readonly property bool canSeek: offline
        ? (engine !== null ? engine.seekable : mpvSeekable)
        : player !== null && player.canSeek && player.positionSupported
    readonly property real length: offline
        ? (engine ? engine.duration : mpvDuration)
        : player && player.lengthSupported ? Math.max(0, player.length) : 0
    readonly property real position: offline
        ? (engine ? engine.position : mpvPosition)
        : player && player.positionSupported ? player.position : 0

    readonly property bool canToggle: offline || (player !== null && player.canTogglePlaying)
    readonly property bool canNext: offline ? queueIndex < queue.length - 1
        : player !== null && player.canGoNext
    readonly property bool canPrevious: offline || (player !== null && player.canGoPrevious)

    // Number of media cards currently open on screen. Position polling and
    // artwork lookup stay active while either a card or the pinned lyric
    // window needs them, and stop when both are hidden.
    property int activePopups: 0
    readonly property bool tracking: activePopups > 0 || lyricPinned

    // Use MPRIS native repeat where supported. For players that do not expose
    // LoopStatus, watch for a stop very close to the track end as a fallback.
    property bool externalWasPlaying: false
    property bool externalNearEnd: false
    property string externalObservedTrack: ""

    Timer {
        // 2 Hz is enough for the seek bar and for lyric line changes; the
        // slider animates between samples. Polling at 4 Hz kept a DBus round
        // trip and a whole QML update running while the popup was open.
        interval: 500
        repeat: true
        running: !root.offline && root.player !== null
            && ((root.repeatOne && !(root.player.loopSupported && root.player.canControl)) || root.tracking)
        onTriggered: {
            const p = root.player
            if (!p)
                return
            if (p.positionSupported)
                p.positionChanged()

            if (root.externalObservedTrack !== root.trackKey) {
                root.externalObservedTrack = root.trackKey
                root.externalWasPlaying = p.isPlaying
                root.externalNearEnd = false
            }

            const duration = p.lengthSupported ? Math.max(0, p.length) : 0
            const position = p.positionSupported ? Math.max(0, p.position) : 0
            // Players with native MPRIS loop support are configured directly
            // to repeat the current track. Use the fallback only where loop
            // control is not exposed by the player.
            if (!(p.loopSupported && p.canControl)) {
                if (p.isPlaying) {
                    root.externalWasPlaying = true
                    if (duration > 0 && position >= Math.max(0, duration - 0.15))
                        root.externalNearEnd = true
                } else if (root.externalWasPlaying) {
                    const endedNaturally = root.externalNearEnd
                        || (duration > 0 && position >= Math.max(0, duration - 0.15))
                    root.externalWasPlaying = false
                    root.externalNearEnd = false
                    if (endedNaturally && root.repeatOne)
                        root.replayExternalPlayer(p)
                }
            }
        }
    }

    function toggleVideoFullscreen(screenName) {
        if (!root.videoOn)
            return
        if (root.engine) {
            if (root.videoFullscreen) {
                root.exitVideoFullscreen()
            } else {
                root.videoPreviousSurface = root.videoSurface
                root.videoFullscreenScreen = String(screenName || "")
                root.videoFullscreen = true
            }
            return
        }
        root.mpvFullscreen = !root.mpvFullscreen
        if (mpvSocket.connected)
            root.sendMpv({ command: ["set_property", "fullscreen", root.mpvFullscreen] })
    }

    function exitVideoFullscreen() {
        root.videoFullscreen = false
        root.videoFullscreenScreen = ""
        if (root.videoPreviousSurface)
            root.videoSurface = root.videoPreviousSurface
        root.videoPreviousSurface = null
        if (root.mpvFullscreen && mpvSocket.connected)
            root.sendMpv({ command: ["set_property", "fullscreen", false] })
        root.mpvFullscreen = false
    }

    function toggle() {
        if (root.offline) {
            // The final track may have ended while its playlist remains open.
            // Pressing Play on that finished item should replay it, not leave
            // the queue marked as finished with an inactive backend.
            if (root.queueFinished && root.queueIndex >= 0) {
                root.playAt(root.queueIndex, 0)
            } else if (root.engine) {
                root.engine.toggle()
            } else if (mpvSocket.connected) {
                root.sendMpv({ command: ["set_property", "pause", !root.mpvPaused] })
            }
        } else if (root.player && root.player.canTogglePlaying) {
            root.player.togglePlaying()
        }
    }

    // Repeat-one is an end-of-track setting. Toggling it never seeks, pauses,
    // or starts the current media; replay happens only after natural completion.
    property bool repeatOne: false

    readonly property bool canRepeatCurrent: root.offline
        ? (root.engine !== null ? root.engine.seekable : root.mpvSeekable)
        : (root.player !== null && (
            (root.player.loopSupported && root.player.canControl)
            || (root.player.canSeek && root.player.positionSupported
                && root.player.lengthSupported && root.player.canTogglePlaying)))

    function toggleRepeatOne() {
        if (root.repeatOne) {
            if (root.repeatLoopPlayer && root.repeatLoopPlayer.loopSupported
                    && root.repeatLoopPlayer.canControl
                    && root.repeatPreviousLoopState !== null)
                root.repeatLoopPlayer.loopState = root.repeatPreviousLoopState
            root.repeatLoopPlayer = null
            root.repeatTargetPlayer = null
            root.repeatPreviousLoopState = null
            root.repeatOne = false
            root.externalNearEnd = false
            return
        }

        if (!root.canRepeatCurrent)
            return

        // Ask the media player to repeat the current item natively when it
        // supports it. This avoids seeking, restarting, or racing an auto-next
        // transition at the end of a track.
        if (!root.offline && root.player) {
            root.repeatTargetPlayer = root.player
            if (root.player.loopSupported && root.player.canControl) {
                root.repeatLoopPlayer = root.player
                root.repeatPreviousLoopState = root.player.loopState
                root.player.loopState = MprisLoopState.Track
            }
        } else {
            root.repeatTargetPlayer = null
        }

        root.externalWasPlaying = root.player !== null && root.player.isPlaying
        root.externalNearEnd = false
        root.repeatOne = true
    }

    function replayExternalPlayer(p) {
        if (!p || p !== root.player || !p.canTogglePlaying
                || !p.positionSupported || !p.canSeek)
            return
        p.position = 0
        p.positionChanged()
        Qt.callLater(() => {
            if (p === root.player && !p.isPlaying && p.canTogglePlaying)
                p.togglePlaying()
        })
    }

    function next() {
        if (root.offline) {
            const nextIndex = root.queueIndex + 1
            if (nextIndex >= 0 && nextIndex < root.queue.length)
                root.playAt(nextIndex)
        } else if (root.player && root.player.canGoNext) {
            root.player.next()
        }
    }

    function previous() {
        if (root.offline) {
            // Like most players: restart first, go back if already near the start
            if (root.position > 3 || root.queueIndex === 0)
                root.seekTo(0)
            else
                root.playAt(root.queueIndex - 1)
        } else if (root.player && root.player.canGoPrevious) {
            root.player.previous()
        }
    }

    function seekTo(seconds) {
        if (!root.canSeek)
            return
        if (root.offline) {
            const to = Math.max(0, Math.min(seconds, root.length || seconds))
            if (root.engine) {
                root.engine.seek(to)
            } else if (mpvSocket.connected) {
                root.mpvPosition = to
                root.sendMpv({ command: ["seek", to, "absolute"] })
            }
            return
        }
        root.player.position = Math.max(0, Math.min(seconds, root.length || seconds))
        root.player.positionChanged()
    }

    // ---- popup pinning ----------------------------------------------------
    // PanelWindow is a layer-shell surface, so it remains visible on each
    // workspace while pinned. The choice is stored with the media settings.
    readonly property bool popupPinned: saved.popupPinned
    readonly property int popupOpacity: Math.max(0, Math.min(100,
        Number(saved.popupOpacity === undefined ? 100 : saved.popupOpacity)))
    // A single-line lyric surface pinned to the screen, independent of the
    // hover popup. Persisted next to the player pin.
    readonly property bool lyricPinned: saved.lyricPinned === true

    function togglePopupPinned() {
        saved.popupPinned = !saved.popupPinned
    }

    function toggleLyricPinned() {
        saved.lyricPinned = !saved.lyricPinned
        if (saved.lyricPinned) {
            root.lyricPinFollowing = true
            root.lyricPinManualIndex = 0
            lyricPinFollowTimer.stop()
        }
    }

    function setPopupOpacity(value) {
        saved.popupOpacity = Math.max(0, Math.min(100, Math.round(value)))
    }

    function adjustPopupOpacity(delta) {
        root.setPopupOpacity(root.popupOpacity + delta)
    }

    // ---- lyrics -----------------------------------------------------------
    readonly property bool lyricsWanted: activePopups > 0 || lyricPinned

    // Lyrics belong to media that is actually open: a saved file in the popup
    // (playing or paused), or a browser/MPRIS track that has been played.
    // A leftover paused player (a stale tab, or the browser track that was
    // paused to play a saved file) must not show lyrics for a song nobody
    // is listening to. Pressing play on it makes it eligible again, and it
    // stays eligible while paused so pausing never makes the lyrics vanish.
    property bool externalEngaged: false
    readonly property bool lyricsEligible: offline
        || (player !== null && (player.isPlaying || externalEngaged))
    readonly property bool lyricsAvailable: lyricsEligible
        && (lyricState === "synced" || lyricState === "plain")

    // "idle" | "loading" | "synced" | "plain" | "instrumental" | "none"
    property string lyricState: "idle"
    property var lyricLines: []
    property string plainLyrics: ""
    property string syncedText: ""
    property string lyricsFor: ""

    // Lyrics belong to a playback source as well as a track title. A browser
    // track and its downloaded copy can have identical metadata and duration;
    // without the source identity below, switching between them reuses the
    // previous result and never reads the offline file's embedded lyrics.
    readonly property string lyricSourceIdentity: offline
        ? "offline:" + (localItem ? localItem.path : "")
        : player ? "player:" + [player.dbusName || "", player.uniqueId || "",
            player.identity || "", root.pageUrl()].join("|") : "none"

    readonly property string lyricsKey:
        trackKey + "|" + Math.round(length) + "|"
        + Qt.md5(root.lyricSourceIdentity + "|" + root.album)

    // Lyrics saved by this widget carry [ti:]/[ar:] tags. If they
    // name a different track, the file belongs to some other media (a stale
    // or mis-associated download) and must not be shown.
    function lyricTag(text, letter) {
        const m = String(text || "").match(new RegExp("^\\[" + letter + ":(.*)\\]$", "m"))
        return m ? m[1].trim() : ""
    }

    function sameLyricName(a, b) {
        const norm = s => root.normalize(s)
            .replace(/[^0-9a-z\u0600-\u06FF]+/g, " ").trim()
        const x = norm(a)
        const y = norm(b)
        if (x === "" || y === "")
            return true
        if (x === y || x.indexOf(y) >= 0 || y.indexOf(x) >= 0)
            return true
        const words = y.split(" ").filter(w => w.length > 2)
        if (words.length === 0)
            return true
        let hits = 0
        words.forEach(w => { if (x.indexOf(w) >= 0) hits += 1 })
        return hits >= Math.min(2, words.length)
    }

    function lyricFileMatchesTrack(text) {
        const title = root.lyricTag(text, "ti")
        const artist = root.lyricTag(text, "ar")
        if (title === "" && artist === "")
            return true
        if (title !== "" && !root.sameLyricName(title, root.title))
            return false
        if (artist !== "" && !root.sameLyricName(artist, root.artist))
            return false
        return true
    }

    function parseLrc(text) {
        const out = []
        const stamp = /\[(\d+):(\d+(?:[.:]\d+)?)\]/g

        text.split(/\r?\n/).forEach(raw => {
            const words = raw.replace(/\[[^\]]*\]/g, "").trim()
            let m
            stamp.lastIndex = 0
            while ((m = stamp.exec(raw)) !== null) {
                const t = parseInt(m[1]) * 60 + parseFloat(m[2].replace(":", "."))
                out.push({ t: t, text: words === "" ? "\u266a" : words })
            }
        })

        out.sort((a, b) => a.t - b.t)
        return out
    }

    // A result may only be used when it names the track that is actually
    // playing. LRCLIB's search fallback happily returns unrelated songs (a
    // different track with a similar length, for example), which used to show
    // one artist's lyrics for another artist's media.
    function lyricEntryMatches(data) {
        if (!data)
            return false
        if (data.trackName && !root.sameLyricName(data.trackName, root.title))
            return false
        if (data.artistName && !root.sameLyricName(data.artistName, root.artist))
            return false
        return true
    }

    // The search fallback returns a list; take the closest in length among
    // the entries that actually match this track.
    function bestMatch(list) {
        if (!list.length)
            return null
        const matching = list.filter(x => root.lyricEntryMatches(x))
        if (matching.length === 0)
            return null
        const len = root.length
        const synced = matching.filter(x => x.syncedLyrics)
        const pool = synced.length ? synced : matching
        pool.sort((a, b) => Math.abs((a.duration || 0) - len) - Math.abs((b.duration || 0) - len))
        return pool[0]
    }

    function applyLyrics(raw, forKey) {
        // A Process can finish after the user has already changed tracks.
        // Never allow an older response to replace the current song's lyrics.
        if (forKey !== root.lyricsKey)
            return

        let data = null
        try { data = JSON.parse(raw) } catch (e) { data = null }
        if (Array.isArray(data))
            data = root.bestMatch(data)
        else if (data && !root.lyricEntryMatches(data))
            data = null

        root.lyricsFor = forKey
        root.lyricLines = []
        root.plainLyrics = ""
        root.syncedText = ""

        if (!data) {
            root.lyricState = "none"
            return
        }

        if (data.instrumental) {
            root.lyricState = "instrumental"
            return
        }

        const lines = data.syncedLyrics ? root.parseLrc(data.syncedLyrics) : []
        root.plainLyrics = data.plainLyrics || ""
        root.syncedText = data.syncedLyrics || ""
        root.keepLyrics(forKey)

        if (lines.length > 0) {
            root.lyricLines = lines
            root.lyricState = "synced"
        } else if (root.plainLyrics !== "") {
            root.lyricState = "plain"
        } else {
            root.lyricState = "none"
        }
    }

    // Index of the line being sung, or -1 before the first line.
    readonly property int lyricIndex: {
        const lines = root.lyricLines
        if (lines.length === 0)
            return -1
        const t = root.position + 0.2
        let lo = 0, hi = lines.length - 1, found = -1
        while (lo <= hi) {
            const mid = (lo + hi) >> 1
            if (lines[mid].t <= t) { found = mid; lo = mid + 1 } else { hi = mid - 1 }
        }
        return found
    }

    // ---- pinned lyric line ------------------------------------------------
    // The pinned window shows one line at a time. It follows playback until
    // the pointer wheel moves through the lyrics; after a few seconds of no
    // scrolling a synced lyric smoothly returns to the line being sung.
    // Normalised to the same { text } shape as synced lines so the pinned
    // window can show either lyric format.
    readonly property var plainLyricLines: plainLyrics === ""
        ? []
        : plainLyrics.split(/\r?\n/)
            .map(line => line.trim())
            .filter(line => line !== "")
            .map((line, index) => ({ t: index, text: line }))
    readonly property var lyricPinLines: lyricState === "synced" ? lyricLines
        : lyricState === "plain" ? plainLyricLines : []

    property bool lyricPinFollowing: true
    property int lyricPinManualIndex: 0

    Timer {
        id: lyricPinFollowTimer
        interval: 4500
        onTriggered: root.lyricPinFollowing = true
    }

    readonly property int lyricPinIndex: {
        const lines = root.lyricPinLines
        if (lines.length === 0)
            return -1
        let i
        if (root.lyricState === "synced" && root.lyricPinFollowing) {
            i = root.lyricIndex
            if (i < 0)
                i = 0
        } else {
            i = root.lyricPinFollowing ? 0 : root.lyricPinManualIndex
        }
        return Math.max(0, Math.min(lines.length - 1, i))
    }

    readonly property string lyricPinText: {
        const lines = root.lyricPinLines
        const i = root.lyricPinIndex
        if (i >= 0 && lines[i])
            return String(lines[i].text || "")
        if (root.lyricState === "loading")
            return "Searching for lyrics…"
        if (root.lyricState === "instrumental")
            return "Instrumental"
        if (root.lyricState === "none")
            return "No lyrics found"
        if (root.hasPlayer)
            return "Lyrics are searched automatically"
        return ""
    }

    // Positive delta moves to the next line (wheel down), negative to the
    // previous one (wheel up). Plain lyrics stay where the user left them;
    // synced lyrics rejoin playback after the short hold.
    function scrollLyricPin(delta) {
        const lines = root.lyricPinLines
        if (lines.length === 0 || !delta)
            return
        const base = root.lyricPinIndex < 0 ? 0 : root.lyricPinIndex
        root.lyricPinManualIndex = Math.max(0, Math.min(lines.length - 1, base + delta))
        root.lyricPinFollowing = false
        if (root.lyricState === "synced")
            lyricPinFollowTimer.restart()
        else
            lyricPinFollowTimer.stop()
    }

    function loadLyrics() {
        if (!root.hasPlayer || root.title === "" || root.videoOn || !root.lyricsEligible) {
            root.lyricState = "idle"
            root.lyricLines = []
            root.plainLyrics = ""
            root.syncedText = ""
            root.lyricsFor = ""
            return
        }
        if (root.lyricsFor === root.lyricsKey && root.lyricState !== "idle"
                && root.lyricState !== "loading")
            return

        if (lyricsProc.running && lyricsProc.forKey === root.lyricsKey)
            return
        if (lrcProc.running && lrcProc.forKey === root.lyricsKey)
            return

        root.lyricState = "loading"
        root.lyricLines = []
        root.plainLyrics = ""
        root.syncedText = ""
        root.lyricsFor = ""

        if (root.offline) {
            // Prefer lyrics embedded in the downloaded file. If it has none,
            // use the same LRCLIB lookup/cache as browser playback so offline
            // copies do not leave the previous browser track's lyrics visible.
            if (lrcProc.running) {
                lrcProc.restartWanted = true
                lrcProc.running = false
                return
            }
            lrcProc.launch()
            return
        }

        root.startLyricsLookup()
    }

    function startLyricsLookup() {
        if (lyricsProc.running) {
            if (lyricsProc.forKey === root.lyricsKey)
                return
            lyricsProc.restartWanted = true
            lyricsProc.running = false
            return
        }
        lyricsProc.launch()
    }

    onLyricsKeyChanged: {
        root.lyricState = "idle"
        root.lyricLines = []
        root.plainLyrics = ""
        root.syncedText = ""
        root.lyricsFor = ""
        root.lyricPinFollowing = true
        root.lyricPinManualIndex = 0
        lyricPinFollowTimer.stop()
        if (root.lyricsWanted)
            lyricsDebounce.restart()
    }

    onLyricsWantedChanged: {
        if (root.lyricsWanted)
            lyricsDebounce.restart()
    }

    onLyricsEligibleChanged: {
        if (root.lyricsEligible && root.lyricsWanted)
            lyricsDebounce.restart()
    }

    // A browser track counts as "opened" once it has played. Starting a saved
    // file, switching player or track all start from the player's real state.
    onOfflineChanged: {
        if (root.offline)
            root.externalEngaged = false
    }

    onTrackKeyChanged: {
        root.externalEngaged = root.player !== null && root.player.isPlaying
        root.checkLocal()
    }

    Connections {
        target: root.player
        ignoreUnknownSignals: true
        function onIsPlayingChanged() {
            if (root.player !== null && root.player.isPlaying)
                root.externalEngaged = true
        }
    }

    // Wait a moment: browsers send the title first and the length later.
    Timer {
        id: lyricsDebounce
        interval: 350
        onTriggered: root.loadLyrics()
    }

    Process {
        id: lrcProc

        property string forKey: ""
        property bool restartWanted: false

        function launch() {
            forKey = root.lyricsKey
            command = ["python3", "-I", "-c", root.lyricsReadScript,
                       root.localItem.path]
            running = true
        }

        stderr: StdioCollector {}
        stdout: StdioCollector {
            onStreamFinished: {
                if (lrcProc.forKey !== root.lyricsKey)
                    return
                if (text.trim() !== "" && root.lyricFileMatchesTrack(text))
                    root.applyLyrics(JSON.stringify(/\[\d+:\d+/.test(text)
                        ? { syncedLyrics: text } : { plainLyrics: text }), lrcProc.forKey)
                else
                    root.startLyricsLookup()
            }
        }

        onExited: {
            if (restartWanted) {
                restartWanted = false
                launch()
            } else if (forKey !== root.lyricsKey && root.lyricsWanted) {
                lyricsDebounce.restart()
            }
        }
    }

    Process {
        id: lyricsProc

        property bool restartWanted: false
        property string forKey: ""

        function launch() {
            forKey = root.lyricsKey
            command = [
                "bash", Quickshell.shellPath("popups/media/scripts/lyrics.sh"),
                forKey, Quickshell.cachePath("lyrics"),
                root.artist, root.title, root.album, String(Math.round(root.length))
            ]
            running = true
        }

        onExited: {
            if (restartWanted) {
                restartWanted = false
                launch()
            }
        }

        stdout: StdioCollector {
            onStreamFinished: {
                const nl = text.indexOf("\n")
                const head = nl < 0 ? text : text.slice(0, nl)
                const body = nl < 0 ? "" : text.slice(nl + 1).trim()

                // Ignore the answer for a track that is no longer showing.
                if (head !== "KEY:" + root.lyricsKey)
                    return

                if (body === "") {
                    root.lyricsFor = root.lyricsKey
                    root.lyricState = "none"
                    return
                }
                root.applyLyrics(body, root.lyricsKey)
            }
        }
    }

    // ---- download folder -------------------------------------------------
    property string dirError: ""
    property string pendingDir: ""
    signal downloadDirApplied()

    // "~/x/" -> "/home/me/x"; empty if the path is not absolute.
    function cleanPath(text) {
        let p = String(text || "").trim()
        if (p === "~" || p.indexOf("~/") === 0)
            p = Quickshell.env("HOME") + p.slice(1)
        if (p.charAt(0) !== "/")
            return ""
        return p.replace(/\/{2,}/g, "/").replace(/(.)\/$/, "$1")
    }

    // Create the folder if needed and use it only if it is writable.
    function setDownloadDir(text) {
        if (dirCheck.running)
            return
        const path = root.cleanPath(text)
        if (path === "") {
            root.dirError = "Enter a full path, such as ~/Downloads"
            return
        }
        root.dirError = ""
        root.pendingDir = path
        // Exit 3: the folder is inside the shell's own source folder.
        dirCheck.command = ["sh", "-c",
            "case \"$(realpath -m -- \"$1\")/\" in \"$(realpath -- \"$2\")\"/*) exit 3;; esac; "
            + "mkdir -p -- \"$1\" && [ -w \"$1\" ]",
            "sh", path, Quickshell.shellPath("")]
        dirCheck.running = true
    }

    Process {
        id: dirCheck

        onExited: (code, status) => {
            if (code !== 0) {
                root.dirError = code === 3 ? "Choose a folder outside the bar's source folder"
                    : "Cannot create or write to that folder"
                return
            }
            const path = root.pendingDir
            const isDefault = path === root.defaultDownloadDir
            if (!isDefault && saved.usedDirs.indexOf(path) < 0)
                saved.usedDirs = saved.usedDirs.concat([path])
            saved.downloadDir = isDefault ? "" : path
            root.refreshLibrary()
            root.downloadDirApplied()
        }
    }

    // ---- offline copies (yt-dlp) ------------------------------------------
    // Every unfinished download is a "job", remembered across restarts:
    //   queued | running | paused | cancelled | error
    // One runs at a time. Pause and cancel both keep the partial files, so
    // resuming (or downloading the same thing again) continues from there.
    // A finished job leaves the list and shows up in the library.
    readonly property var jobs: saved.jobs || []

    // Live progress of the running job
    property string activeId: ""
    property real dlPercent: 0
    property real dlDone: 0
    property real dlTotal: 0
    property real dlSpeed: 0
    property real dlEta: 0
    property string dlPhase: ""
    property bool dlArtworkFallback: false
    property string dlError: ""
    property string dlFile: ""
    property string activeDir: ""
    // Set when the script stopped to ask before searching for a similar upload
    property bool dlAsked: false
    property string dlAskReason: ""

    // Output of the current/recent download runs, kept per job in memory so
    // the info icon on the status card can put the full log on the clipboard.
    // Progress records and the large metadata record are omitted; the last
    // 64 KiB of real output is enough to diagnose a failed or stuck download.
    readonly property int downloadLogLimit: 64 * 1024
    property string dlLogId: ""
    property string dlLog: ""
    property var jobLogs: ({})

    // Saved files by track, remembered across restarts.
    property string localFile: ""

    // Sites and apps where what plays is sound only.
    readonly property var audioSites: ["music.youtube.com", "open.spotify.com",
        "soundcloud.com", "bandcamp.com", "mixcloud.com", "audiomack.com",
        "music.apple.com", "podcasts.apple.com", "deezer.com", "tidal.com",
        "castbox.fm", "play.radiojavan.com"]

    // MPRIS does not say whether a track has a picture, so go by its address.
    function isAudioOnly(url, browser, title) {
        // A file opened in a browser is titled with its name ("song.mp3"),
        // which helps when the browser gives no address.
        const named = String(title || "").toLowerCase()
            .match(/\.([a-z0-9]{2,4})(?=$|\s+[\(\[|\u2014\u2013-])/)
        if (named && root.audioExts.indexOf(named[1]) >= 0)
            return true

        // Music players may give no address. A browser without one could be
        // playing anything, so keep both choices there.
        if (url === "")
            return !browser
        const path = url.split(/[?#]/)[0].toLowerCase()
        const ext = path.slice(path.lastIndexOf(".") + 1)
        if (root.audioExts.indexOf(ext) >= 0)
            return true
        const m = url.match(/^https?:\/\/([^\/:?#]+)/i)
        const host = m ? m[1].toLowerCase() : ""
        return root.audioSites.some(s => host === s || host.endsWith("." + s))
    }

    readonly property bool audioOnly: player !== null
        && isAudioOnly(String((player.metadata || {})["xesam:url"] || ""), fromBrowser,
            player.trackTitle)

    // Chosen in the download sheet, remembered across restarts. An audio
    // track is always saved as audio, without changing the saved choice.
    readonly property string dlKind: audioOnly ? "audio" : saved.kind
    readonly property string dlFormat: dlKind === "video" ? saved.videoFormat : saved.audioFormat
    readonly property string dlQuality: saved.videoQuality
    readonly property bool useCookies: saved.cookies

    function setKind(k) { saved.kind = k }
    function setFormat(f) {
        if (root.dlKind === "video")
            saved.videoFormat = f
        else
            saved.audioFormat = f
    }
    function setQuality(q) { saved.videoQuality = q }
    function setCookies(on) { saved.cookies = on }

    // Subtitles saved with a download: off, a standalone file beside the
    // video, or attached to the video (and also kept beside it for the
    // offline player). Legacy manual/auto values map to attached.
    readonly property string subsMode: {
        const mode = String(saved.subs || "attach")
        return mode === "off" || mode === "file" ? mode : "attach"
    }
    readonly property bool subsEnabled: root.subsMode !== "off"
    readonly property string defaultSubLangs: {
        const sys = String(Qt.locale().name || "").split(/[_-]/)[0].toLowerCase()
        return sys !== "" && sys !== "c" && sys !== "en" ? sys + ".*,en.*" : "en.*"
    }
    readonly property string subLangsValue: saved.subLangs || root.defaultSubLangs
    function setSubs(mode) {
        saved.subs = mode === "off" || mode === "file" ? mode : "attach"
    }

    // The choices offered by the download sheet are the subtitle tracks the
    // playing video actually has, probed with yt-dlp (cached per page).
    property var subtitleOptions: []
    property string subtitleOptionsFor: ""
    property string subtitleOptionsState: "idle"  // idle | loading | ready | error
    property string subtitleOptionsError: ""
    property var subtitleOptionsCache: ({})
    readonly property var subtitleLanguageOptions: root.subtitleOptions
    readonly property string subtitleOptionsKey: {
        if (root.offline || root.dlKind !== "video")
            return ""
        const page = root.pageUrl()
        const site = root.siteUrl()
        if (page === "" && site === "")
            return ""
        return [page, site, root.useCookies ? root.playerIdentity() : ""].join("|")
    }

    function subLangSelected(code) {
        const target = String(code || "")
        if (target === "")
            return false
        return root.subLangsValue.split(",").some(v => {
            const pattern = v.trim()
            if (pattern === "")
                return false
            if (pattern === target)
                return true
            try {
                return new RegExp("^(?:" + pattern + ")$", "i").test(target)
            } catch (e) {
                return false
            }
        })
    }

    function toggleSubLang(code) {
        const options = root.subtitleLanguageOptions
        if (!options.some(o => o.code === code))
            return
        const selected = options.filter(o => root.subLangSelected(o.code)).map(o => o.code)
        const i = selected.indexOf(code)
        if (i >= 0)
            selected.splice(i, 1)
        else
            selected.push(code)
        // Keep at least one language selected; an empty selection would
        // silently fall back to the system defaults.
        if (selected.length > 0)
            saved.subLangs = selected.join(",")
    }

    function defaultSubtitleOption() {
        const options = root.subtitleLanguageOptions
        if (options.length === 0)
            return ""
        const sys = String(Qt.locale().name || "").split(/[_-]/)[0].toLowerCase()
        const rank = o => {
            const base = String(o.code || "").toLowerCase().replace(/-orig$/, "")
            return base === sys ? 0 : base === "en" ? 1 : 2
        }
        const pick = (r, manualOnly) => options.find(o =>
            rank(o) === r && (!manualOnly || !o.auto))
        return (pick(0, true) || pick(0, false) || pick(1, true)
            || pick(1, false) || options[0]).code
    }

    function syncSubtitleSelection() {
        const options = root.subtitleLanguageOptions
        if (options.length === 0 || root.subtitleOptionsFor !== root.subtitleOptionsKey)
            return
        let selected = options.filter(o => root.subLangSelected(o.code)).map(o => o.code)
        if (selected.length === 0)
            selected = [root.defaultSubtitleOption()]
        const next = selected.join(",")
        if (saved.subLangs !== next)
            saved.subLangs = next
    }

    function applySubtitleTracks(text, key) {
        if (key === "" || key !== root.subtitleOptionsKey)
            return
        let data = null
        try {
            const start = String(text || "").indexOf("{")
            data = JSON.parse(start >= 0 ? String(text).slice(start) : String(text))
        } catch (e) {
            data = null
        }
        if (!data || data.error) {
            root.subtitleOptions = []
            root.subtitleOptionsFor = key
            root.subtitleOptionsState = "error"
            root.subtitleOptionsError = String((data && data.error)
                || "The available subtitles could not be read")
            return
        }

        const raw = Array.isArray(data.tracks) ? data.tracks : []
        const seen = {}
        const options = []
        raw.forEach(t => {
            if (!t || !t.code || seen[t.code])
                return
            seen[t.code] = true
            options.push({
                code: String(t.code),
                name: String(t.name || t.code),
                auto: t.auto === true
            })
        })
        const sys = String(Qt.locale().name || "").split(/[_-]/)[0].toLowerCase()
        const rank = o => {
            const base = String(o.code || "").toLowerCase().replace(/-orig$/, "")
            return base === sys ? 0 : base === "en" ? 1 : 2
        }
        options.sort((a, b) => {
            const r = rank(a) - rank(b)
            if (r !== 0)
                return r
            if (a.auto !== b.auto)
                return a.auto ? 1 : -1
            return a.name.localeCompare(b.name)
        })

        const cache = Object.assign({}, root.subtitleOptionsCache)
        cache[key] = options
        root.subtitleOptionsCache = cache
        root.subtitleOptions = options
        root.subtitleOptionsFor = key
        root.subtitleOptionsState = "ready"
        root.subtitleOptionsError = ""
        root.syncSubtitleSelection()
    }

    function ensureSubtitleOptions(force) {
        const key = root.subtitleOptionsKey
        if (key === "") {
            root.subtitleOptions = []
            root.subtitleOptionsFor = ""
            root.subtitleOptionsState = "idle"
            root.subtitleOptionsError = ""
            return
        }
        if (!force && root.subtitleOptionsFor === key
                && (root.subtitleOptionsState === "ready"
                    || root.subtitleOptionsState === "loading"))
            return
        if (!force && Array.isArray(root.subtitleOptionsCache[key])) {
            root.subtitleOptions = root.subtitleOptionsCache[key]
            root.subtitleOptionsFor = key
            root.subtitleOptionsState = "ready"
            root.subtitleOptionsError = ""
            root.syncSubtitleSelection()
            return
        }
        if (subtitleTracksProc.running) {
            if (subtitleTracksProc.forKey === key)
                return
            subtitleTracksProc.restartWanted = true
            subtitleTracksProc.pendingKey = key
            subtitleTracksProc.pendingArgs = [
                root.pageUrl(), root.siteUrl(), root.cookieBrowser()
            ]
            subtitleTracksProc.running = false
            return
        }
        root.subtitleOptions = []
        root.subtitleOptionsFor = key
        root.subtitleOptionsState = "loading"
        root.subtitleOptionsError = ""
        subtitleTracksProc.launch(key, [
            root.pageUrl(), root.siteUrl(), root.cookieBrowser()
        ])
    }

    Process {
        id: subtitleTracksProc

        property string forKey: ""
        property bool restartWanted: false
        property string pendingKey: ""
        property var pendingArgs: null

        function launch(key, args) {
            forKey = key
            command = [
                "python3", Quickshell.shellPath("popups/media/scripts/subtitle-tracks.py"),
                args[0] || "", args[1] || "", args[2] || ""
            ]
            running = true
        }

        stdout: StdioCollector {
            onStreamFinished: root.applySubtitleTracks(text, subtitleTracksProc.forKey)
        }

        onExited: {
            if (!restartWanted)
                return
            restartWanted = false
            const key = pendingKey
            const args = pendingArgs
            pendingKey = ""
            pendingArgs = null
            if (key !== "" && key === root.subtitleOptionsKey) {
                root.subtitleOptions = []
                root.subtitleOptionsFor = key
                root.subtitleOptionsState = "loading"
                root.subtitleOptionsError = ""
                launch(key, args)
            }
        }
    }

    // Identity of the playing player ("dbus name|desktop entry|name"), or ""
    // when browser login is off. Resolved to a profile when a download runs.
    function cookieBrowser() {
        return root.useCookies ? root.playerIdentity() : ""
    }

    function playerIdentity() {
        if (!root.player)
            return ""
        // No browser names here: this identifies the player, and
        // scripts/cookie-spec.py finds the process that owns it and the
        // profile that process has open (any Firefox/Chromium based browser).
        const p = root.player
        return [p.dbusName || "", p.desktopEntry || "", p.identity || ""].join("|")
    }

    // Some players (Radio Javan) report only the site's home page. That names
    // no track, so leave it out and let the download search by name.
    function trackUrl(url) {
        return /^https?:\/\/[^\/?#]+\/?$/i.test(url) ? "" : url
    }

    function pageUrl() {
        const md = root.player ? root.player.metadata : null
        const u = md ? String(md["xesam:url"] || "") : ""
        return /^https?:\/\//.test(u) ? root.trackUrl(u) : ""
    }

    // The home page a player reported instead of a track page. It cannot be
    // downloaded, but it names the site, so the downloader can look the track
    // up there (Radio Javan) instead of searching other sites.
    function siteUrl() {
        const md = root.player ? root.player.metadata : null
        const u = md ? String(md["xesam:url"] || "") : ""
        return /^https?:\/\//.test(u) && root.trackUrl(u) === "" ? u : ""
    }

    // Spotify exposes track metadata and playback controls, not a public
    // endpoint for saving its audio as an ordinary file. Detect it from both
    // the MPRIS identity and its URL, since players do not always publish both.
    function isSpotifyUrl(value) {
        const u = String(value || "").trim()
        return /^spotify:/i.test(u)
            || /^https?:\/\/(?:open\.)?spotify\.com(?:[/:?#]|$)/i.test(u)
    }

    function isSpotifySource() {
        const p = root.player
        if (!p)
            return false
        const identity = [p.identity || "", p.dbusName || "", p.desktopEntry || ""].join(" ")
        const md = p.metadata || ({})
        const url = String(md["xesam:url"] || "")
        return /spotify/i.test(identity) || root.isSpotifyUrl(url)
    }

    function requestBrowserArtwork(force) {
        if (!root.tracking || !root.player || root.offline)
            return

        const key = root.externalArtworkKey
        if (key === "" || root.browserArtworkCache[key]
                || root.browserArtworkAttempted === key)
            return

        const direct = String(root.player.trackArtUrl || "")
        const page = root.pageUrl()
        // Use the MPRIS artwork URL directly first. Only resolve a cached
        // copy after it fails, or when the player publishes no artwork URL.
        if (!force && direct !== "")
            return
        if (direct === "" && page === "" && root.title === "")
            return

        const target = Quickshell.cachePath("browser-cover-" + key + ".jpg")
        const args = [target, direct, page, root.title, root.artist, root.cookieBrowser()]
        root.browserArtworkAttempted = key

        // Keep only the newest pending track. The current request is allowed
        // to finish and populate its disk cache, then the newest request starts.
        if (browserArtProc.running) {
            root.browserArtworkPendingKey = key
            root.browserArtworkPendingArgs = args
            return
        }
        root.startBrowserArtwork(key, args)
    }

    function startBrowserArtwork(key, args) {
        browserArtProc.artKey = key
        browserArtProc.targetPath = args[0]
        browserArtProc.command = ["python3", Quickshell.shellPath("popups/media/scripts/browser-artwork.py")].concat(args)
        browserArtProc.running = true
    }

    Timer {
        id: browserArtDelay
        interval: 1000
        repeat: false
        onTriggered: root.requestBrowserArtwork(false)
    }

    Connections {
        target: root.player
        ignoreUnknownSignals: true

        function onTrackChanged() { if (browserArtDelay) browserArtDelay.restart() }
        function onPostTrackChanged() { if (browserArtDelay) browserArtDelay.restart() }
        function onTrackArtUrlChanged() {
            if (!browserArtDelay)
                return
            if (root.player && root.player.trackArtUrl !== "")
                browserArtDelay.stop()
            else if (root.tracking)
                browserArtDelay.restart()
        }
    }

    Process {
        id: browserArtProc

        property string artKey: ""
        property string targetPath: ""

        onExited: (code, status) => {
            if (code === 0) {
                // Only cache file paths here, never image bytes. This keeps
                // revisited tracks instant without retaining decoded images.
                const next = Object.assign({}, root.browserArtworkCache)
                next[artKey] = root.fileUrl(targetPath)
                const keys = Object.keys(next)
                while (keys.length > 24)
                    delete next[keys.shift()]
                root.browserArtworkCache = next
            } else if (root.browserArtworkAttempted === artKey) {
                // Permit a retry next time the popup is opened if the page or
                // image server was temporarily unavailable.
                root.browserArtworkAttempted = ""
            }

            if (root.browserArtworkPendingKey !== "") {
                const nextKey = root.browserArtworkPendingKey
                const nextArgs = root.browserArtworkPendingArgs
                root.browserArtworkPendingKey = ""
                root.browserArtworkPendingArgs = null
                if (nextKey === root.externalArtworkKey && root.tracking)
                    root.startBrowserArtwork(nextKey, nextArgs)
            }
        }
    }

    function jobId(url, query, kind, format, quality) {
        return Qt.md5([url || query, kind, format, kind === "video" ? quality : ""].join("|"))
    }

    // The job matching the shown track with the options chosen right now
    readonly property string optionsId: offline || title === "" ? ""
        : jobId(pageUrl(), (artist + " " + title).trim(), dlKind, dlFormat, dlQuality)
    readonly property var optionsJob: findJob(optionsId, jobs)

    // The job to show on the player: the running one for this track first
    readonly property var trackJob: offline ? null
        : jobs.find(j => j.key === trackKey && j.id === activeId)
            || optionsJob || jobs.find(j => j.key === trackKey) || null

    function findJob(id, list) {
        return (list || root.jobs).find(j => j.id === id) || null
    }

    function updateJob(id, patch) {
        saved.jobs = root.jobs.map(j => j.id === id ? Object.assign({}, j, patch) : j)
    }

    function percentOf(job) {
        if (!job)
            return 0
        return job.id === root.activeId && job.state === "running" ? root.dlPercent : job.percent
    }

    function jobStatus(job) {
        if (!job)
            return ""
        const pct = Math.floor(root.percentOf(job)) + "%"

        if (job.state === "queued")
            return "Queued"
        if (job.state === "paused")
            return "Paused at " + pct
        if (job.state === "cancelled")
            return "Cancelled at " + pct
        if (job.state === "error")
            return "Download failed"
        if (job.state === "ask")
            return "Waiting for your permission"

        const parts = []
        if (root.dlTotal > 0)
            parts.push(pct, root.fmtSize(root.dlDone) + " of " + root.fmtSize(root.dlTotal))
        else if (root.dlDone > 0)
            parts.push(root.fmtSize(root.dlDone) + " received")
        else
            parts.push("Preparing")
        if (root.dlSpeed > 0)
            parts.push(root.fmtSize(root.dlSpeed) + "/s")
        if (root.dlEta > 0)
            parts.push(root.fmtTime(root.dlEta) + " left")
        return parts.join("  \u00b7  ")
    }

    function downloadStatusTitle(job) {
        if (!job)
            return root.localFile !== "" ? "Already saved offline" : "Ready to download"
        if (job.state === "queued")
            return "Waiting in the download queue"
        if (job.state === "paused")
            return "Download paused"
        if (job.state === "cancelled")
            return "Download stopped"
        if (job.state === "error")
            return "Download needs attention"
        if (job.state === "ask")
            return job.spotify ? "Spotify does not provide direct audio-file downloads"
                : "Could not download this directly"
        return root.dlPhase !== "" ? root.dlPhase : "Preparing the download"
    }

    // Why the page itself could not be downloaded, as one sentence.
    function askReason(reason, ytdlpError) {
        const own = String(reason || "").trim()
        let text = own !== "" ? own.charAt(0).toUpperCase() + own.slice(1)
            : String(ytdlpError || "").trim() !== "" ? root.friendlyDownloadError(ytdlpError, 3)
            : "No direct download link is available for this track."
        return /[.!?…]$/.test(text) ? text : text + "."
    }

    function downloadStatusText(job) {
        if (!job) {
            if (root.localFile !== "")
                return root.isVideoFile(root.localFile)
                    ? "A local video copy already exists. Its metadata and supported cover art are stored with the media; play it from the player or download again to refresh it."
                    : "The song is saved as one audio file. Its tags, available lyrics and cover artwork are embedded in it. Chapters are embedded when the format supports them; otherwise the player keeps their list in its app data."
            return root.dlKind === "audio"
                ? (root.artUrl !== ""
                    ? "When you press Download, the exact cover currently shown by the player is captured and embedded in the song. Tags and available lyrics are stored in the same audio file; chapters are embedded when the format supports them."
                    : "No cover image is exposed by the current player. The downloader will embed the source thumbnail instead. Tags and available lyrics stay in the audio file; chapters are embedded when supported.")
                : "The media, tags and chapters are saved together. The source thumbnail is embedded when the selected video container supports it."
        }

        if (job.state === "queued") {
            const active = root.findJob(root.activeId)
            if (active && active.id !== job.id)
                return "Waiting for “" + (active.title || "the current download")
                    + "” to finish. Quickshell runs one download at a time; this job starts automatically afterwards."
            return "The job is queued and waiting for the download worker to start. It should begin automatically as soon as the queue is free."
        }
        if (job.state === "paused")
            return "The downloader has stopped. Its incomplete files remain in the job's temporary folder, so Resume continues from the saved parts instead of starting over."
        if (job.state === "cancelled")
            return "The job was stopped manually. Any parts already received are kept; Resume continues when partial data exists, while Delete removes the job and its temporary data."
        if (job.state === "error")
            return (job.error || "The downloader reported an error.")
                + " Reusable partial data is kept when possible. Fix the issue and choose Resume to retry."
        if (job.state === "ask") {
            const directReason = job.spotify
                ? "Spotify does not provide third-party apps with a way to save its music as a normal MP3 or FLAC file. Spotify's offline downloads are managed inside the official Spotify app."
                : (job.error || "No direct download link is available for this track.")
            return directReason
                + " With your approval, Quickshell can search YouTube and then SoundCloud for a separately published upload matching the artist and title."
                + " It may be a different version, remix or re-upload; only save it if you have permission."
        }

        const phase = root.dlPhase
        const artworkNote = root.dlArtworkFallback
            ? "The player cover could not be read, so the source thumbnail will be used. " : ""
        if (phase === "Connecting to the source" || phase === "Connecting to the original page")
            return artworkNote + "Opening the original page and checking whether the media can be downloaded directly."
        if (/^Looking up the track on /.test(phase))
            return artworkNote + "The player did not report the track's page, so the site's own catalogue is being searched for this exact artist and title."
        if (/^Getting the direct download link from /.test(phase))
            return artworkNote + "Asking the site for the same file its player streams, the way its own app does. No other website is involved."
        if (phase === "The site refused that request, trying the same file another way")
            return artworkNote + "The site's media server turned down the first request. The same file is being requested again with different headers. No other website is involved."
        if (phase === "Searching for a matching audio or video upload")
            return artworkNote + "You allowed a search. The downloader is looking on YouTube for an upload with the same artist and title."
        if (phase === "Trying another source")
            return artworkNote + "The first search did not produce a usable file. The downloader is trying SoundCloud as an alternative source."
        if (phase === "Preparing the artwork currently shown in the player")
            return "Reading the exact cover image currently displayed by the player and keeping a copy with this job."
        if (phase.indexOf("player artwork could not be read") >= 0
                || phase.indexOf("player artwork format is unavailable") >= 0)
            return "The player's artwork is not accessible to the downloader. It will use the thumbnail supplied by the media source instead."
        if (phase === "Downloading media")
            return artworkNote + "The audio or video data is being transferred. Pause keeps the partial data; Resume continues from it."
        if (phase === "Converting audio to the selected format")
            return artworkNote + "The transfer is complete. FFmpeg is converting the downloaded audio into the selected format."
        if (phase === "Combining audio and video")
            return artworkNote + "The video and audio streams are being combined into the selected video container."
        if (phase === "Writing artist, title and other tags into the file")
            return artworkNote + "Artist, title and other available tags are being written into the media container, not saved as a separate metadata file."
        if (phase === "Preparing the cover artwork")
            return artworkNote + "The source thumbnail is being converted into a format suitable for embedding."
        if (phase === "Embedding the cover artwork")
            return artworkNote + "The source thumbnail is being attached to the media file as its cover artwork."
        if (phase === "Embedding the player artwork into the audio file")
            return "The captured player cover is replacing the source thumbnail inside the audio file. No separate cover image is created."
        if (phase === "Fetching subtitles")
            return artworkNote + "The selected subtitle tracks that the video offers are being fetched; automatic captions are included when no manual track exists."
        if (phase === "Attaching the selected subtitles to the video")
            return artworkNote + "The subtitle tracks are being attached to the video as soft subtitles; copies also stay beside the video for the offline player."
        if (phase === "Finishing the media file and embedding its metadata")
            return artworkNote + "The transfer has finished. The downloader is finalizing the format, embedded tags, chapters and cover artwork."
        if (phase === "Saving the finished file to your library")
            return artworkNote + "The finished file is being placed in your Audio or Video library and indexed for offline playback."
        if (phase === "Download complete — finishing the file")
            return artworkNote + "The media transfer reached 100%. Conversion and metadata/artwork embedding still need to finish before the file appears in your library."
        return artworkNote + "The downloader is working on this stage. When it finishes, the completed media file will appear in your offline library."
    }

    function download() {
        if (root.optionsId === "")
            return

        const id = root.optionsId
        const fresh = {
            url: root.pageUrl(), query: (root.artist + " " + root.title).trim(),
            site: root.siteUrl(),
            spotify: root.isSpotifySource(),
            // A new download never searches other sites unless asked again.
            allowSimilar: false,
            browser: root.cookieBrowser(),
            player: root.playerIdentity(),
            // Capture the displayed artwork now, not when a queued job starts.
            artwork: root.artUrl,
            subs: root.dlKind === "video" ? root.subsMode : "off",
            subLangs: root.subLangsValue,
            customTags: root.downloadTagSelection.slice()
        }

        // Make sure the lyrics are loaded so they can be saved next to it.
        root.loadLyrics()

        if (root.findJob(id)) {
            root.updateJob(id, fresh)
            root.resumeJob(id)
            return
        }

        const lyricsReady = root.lyricsFor === root.lyricsKey
        saved.jobs = root.jobs.concat([Object.assign(fresh, {
            id: id, dir: root.downloadDir, key: root.trackKey, title: root.title, artist: root.artist,
            album: root.album, kind: root.dlKind, format: root.dlFormat,
            quality: root.dlQuality, state: "queued", percent: 0, error: "",
            lyrics: lyricsReady ? (root.syncedText || root.plainLyrics) : ""
        })])
        Qt.callLater(root.startNext)
    }

    // Lyrics often arrive after the download has started. Keep them on active
    // jobs and also update an already-saved copy if the download finished first.
    function keepLyrics(forKey) {
        const text = root.syncedText || root.plainLyrics
        if (text === "")
            return
        root.jobs.filter(j => forKey.indexOf(j.key + "|") === 0 && !j.lyrics)
            .forEach(j => root.updateJob(j.id, { lyrics: text }))
        // lyricsKey now includes source identity after the track key. The
        // library's saved-file index is intentionally keyed by trackKey only.
        const key = root.trackKey
        const file = (saved.files || {})[key] || ""
        if (file !== "")
            root.saveLyricsNextTo(file, text)
    }

    function resumeJob(id) {
        const job = root.findJob(id)
        if (!job || job.state === "running" || job.state === "queued")
            return
        root.updateJob(id, { state: "queued", error: "", browser: root.jobBrowser(job) })
        // Let the JsonAdapter-backed jobs binding publish the new state before
        // the queue scans it. This avoids leaving a resumed job queued if the
        // scan happens against the previous snapshot.
        Qt.callLater(root.startNext)
    }

    // The login switch as it is now, not as it was when the job was created.
    // Older jobs have no player of their own: use the current one, but only
    // while it is still on the same track.
    function jobBrowser(job) {
        if (!root.useCookies)
            return ""
        return job.player || job.browser
            || (job.key === root.trackKey ? root.playerIdentity() : "")
    }

    // Approving the fallback is one atomic transition: record permission and
    // queue the job together, then kick the worker after the model updates.
    function approveSimilar(id) {
        const job = root.findJob(id)
        if (!job || job.state !== "ask")
            return
        // The confirmation controls disappear and the sheet becomes shorter.
        // Give the pointer one five-second chance to return to the popup.
        root.similarSearchPopupHoldPending = true
        root.updateJob(id, { allowSimilar: true, state: "queued", error: "",
            browser: root.jobBrowser(job) })
        Qt.callLater(root.startNext)
    }

    // The person said no: nothing was downloaded, so the job just goes away.
    function declineSimilar(id) { root.removeJob(id) }

    function pauseJob(id) { root.stopJob(id, "paused") }
    function cancelJob(id) { root.stopJob(id, "cancelled") }

    function stopJob(id, state) {
        const job = root.findJob(id)
        if (!job)
            return
        root.updateJob(id, { state: state, percent: root.percentOf(job) })
        if (id === root.activeId)
            dlProc.running = false
    }

    // Forget a job and delete its partial files.
    function removeJob(id) {
        const dir = root.jobDir(root.findJob(id))
        saved.jobs = root.jobs.filter(j => j.id !== id)
        root.clearDownloadLog(id)
        if (id === root.activeId)
            dlProc.running = false     // deleted once it has stopped
        else
            root.deletePartial(id, dir)
    }

    // Jobs from before the folder was configurable have no dir of their own.
    function jobDir(job) {
        return job && job.dir ? job.dir : root.defaultDownloadDir
    }

    function deletePartial(id, dir) {
        if (!/^[0-9a-f]{32}$/.test(id))
            return
        Quickshell.execDetached(["rm", "-rf", "--", dir + "/.partial/" + id])
    }

    function cleanDownloadLogLine(line) {
        let text = String(line || "").replace(/\r+$/, "")
        text = text.replace(/\x1b\[[0-9;]*[A-Za-z]/g, "")
        if (text === "" || text.indexOf("QSPROG|") === 0
                || text.indexOf("QSMETA:") === 0)
            return ""
        if (text.indexOf("QSPHASE|") === 0)
            return "Phase: " + text.slice(8)
        if (text.indexOf("QSASK|") === 0)
            return "Ask: " + text.slice(6)
        if (text.indexOf("QSFILE:") === 0)
            return "File: " + text.slice(7)
        return text
    }

    function beginDownloadLog(id) {
        const previous = String(root.jobLogs[id] || "")
        if (id in root.jobLogs) {
            const logs = Object.assign({}, root.jobLogs)
            delete logs[id]
            root.jobLogs = logs
        }
        root.dlLogId = id
        root.dlLog = previous === "" ? ""
            : previous + (previous.slice(-1) === "\n" ? "" : "\n")
                + "--- Resumed ---\n"
    }

    function recordDownloadLog(line) {
        if (root.dlLogId === "")
            return
        const text = root.cleanDownloadLogLine(line)
        if (text === "")
            return
        let next = root.dlLog + text + "\n"
        if (next.length > root.downloadLogLimit) {
            next = next.slice(next.length - root.downloadLogLimit)
            const cut = next.indexOf("\n")
            if (cut >= 0)
                next = next.slice(cut + 1)
        }
        root.dlLog = next
    }

    function archiveDownloadLog(id) {
        if (id === "" || root.dlLogId !== id)
            return
        if (root.findJob(id)) {
            const logs = Object.assign({}, root.jobLogs)
            logs[id] = root.dlLog
            root.jobLogs = logs
        }
        root.dlLogId = ""
        root.dlLog = ""
    }

    function clearDownloadLog(id) {
        const logs = Object.assign({}, root.jobLogs)
        if (id in logs) {
            delete logs[id]
            root.jobLogs = logs
        }
        if (root.dlLogId === id) {
            root.dlLogId = ""
            root.dlLog = ""
        }
    }

    function downloadLogFor(job) {
        if (!job)
            return ""
        if (job.id === root.dlLogId)
            return root.dlLog
        return String(root.jobLogs[job.id] || "")
    }

    function copyDownloadLog(job) {
        const text = root.downloadLogFor(job)
        if (text.trim() === "")
            return false
        Quickshell.execDetached(["wl-copy", "--", text])
        return true
    }

    function startNext() {
        if (root.activeId !== "")
            return
        const job = root.jobs.find(j => j.state === "queued")
        if (!job)
            return

        root.activeId = job.id
        root.activeDir = root.jobDir(job)
        root.dlPercent = job.percent
        root.dlDone = 0
        root.dlTotal = 0
        root.dlSpeed = 0
        root.dlEta = 0
        root.dlPhase = "Connecting to the source"
        root.dlArtworkFallback = false
        root.dlError = ""
        root.dlFile = ""
        root.dlAsked = false
        root.dlAskReason = ""
        root.dlInfo = ({})
        root.updateJob(job.id, { state: "running" })
        root.beginDownloadLog(job.id)

        dlProc.command = [
            "bash", Quickshell.shellPath("popups/media/scripts/download.sh"),
            root.trackUrl(job.url), job.query, root.activeDir, job.kind, job.format,
            job.quality, job.browser, job.id,
            job.subs || (job.kind === "video" ? root.subsMode : "off"),
            job.subLangs || root.subLangsValue, job.artwork || "",
            job.allowSimilar ? "yes" : "no", job.site || "",
            (job.spotify || root.isSpotifySource()
                || root.isSpotifyUrl(job.url) || root.isSpotifyUrl(job.site)) ? "yes" : "no"
        ]
        dlProc.running = true
    }

    // Nothing survives a restart of the shell, so unfinished jobs are paused.
    function restoreJobs() {
        if (root.activeId !== "")
            return
        saved.jobs = root.jobs.map(j => j.state === "running" || j.state === "queued"
            ? Object.assign({}, j, { state: "paused" }) : j)
    }

    property var dlInfo: ({})

    function friendlyDownloadError(message, code) {
        const raw = String(message || "").trim()
        const lower = raw.toLowerCase()
        if (!raw)
            return "The download stopped unexpectedly (exit code " + code + "). Check your connection and try again."
        if (/python-mutagen|no module named mutagen/.test(lower))
            return "Embedded audio artwork and lyrics need Mutagen. Install it with 'sudo pacman -S python-mutagen', then resume the download."
        if (/yt-dlp is not installed/.test(lower))
            return "yt-dlp is missing. Install it, then resume the download."
        if (/429|too many requests|rate.?limit/.test(lower))
            return "The website is temporarily limiting requests. Wait a little, then resume."
        if (/^x (reports|did not give up)/.test(lower))
            return raw
        if (/private|members.only|sign in|login required|authentication|cookies/.test(lower))
            return (root.useCookies
                ? "The site still asks for a login although browser login is on."
                : "This media needs an account or browser login. Enable browser login and try again.")
                + " yt-dlp said: " + raw.slice(0, 300)
        if (/unavailable|not available|removed|has been deleted|video is private/.test(lower))
            return "The source is unavailable or private. Check that the page still works."
        if (/unsupported url|no suitable extractor/.test(lower))
            return "This website or link is not supported by the downloader."
        if (/network|connection|timed out|temporary failure|name or service not known|unable to download webpage/.test(lower))
            return "A network problem interrupted the download. Check your connection and resume."
        if (/disk|no space left|quota|permission denied|read-only file system/.test(lower))
            return "The file could not be saved. Check free disk space and folder permissions."
        if (/ffmpeg|postprocessing|post-process|conversion failed/.test(lower))
            return "The download was received, but converting or preparing the file failed. Check that FFmpeg is installed and try again."
        if (/requested format is not available/.test(lower))
            return "The selected format is unavailable for this source. Choose another format."
        return raw.length > 180 ? raw.slice(0,177) + "…" : raw
    }

    function onDownloadLine(line) {
        root.recordDownloadLog(line)
        if (line.indexOf("QSPROG|") === 0) {
            const f = line.split("|")
            const num = v => parseFloat(v) || 0
            root.dlDone = num(f[1])
            root.dlTotal = num(f[2]) || num(f[3])
            root.dlSpeed = num(f[4])
            root.dlEta = num(f[5])
            // A progress record means the media transfer has actually begun.
            // This also replaces the earlier artwork-preparation phase.
            root.dlPhase = "Downloading media"
            if (root.dlTotal > 0)
                root.dlPercent = Math.min(100, root.dlDone / root.dlTotal * 100)
            return
        }

        if (line.indexOf("QSMETA:") === 0) {
            try { root.dlInfo = JSON.parse(line.slice(7)) } catch (e) { root.dlInfo = ({}) }
            return
        }

        if (line.indexOf("QSFILE:") === 0) {
            root.dlFile = line.slice(7)
            return
        }

        // The page could not be downloaded and the script stopped to ask
        // before searching other sites (it exits with status 3).
        if (line.indexOf("QSASK|") === 0) {
            root.dlAsked = true
            root.dlAskReason = line.slice(6)
            return
        }

        if (line.indexOf("QSPHASE|") === 0) {
            const phase = line.slice(8)
            if (phase.indexOf("player artwork could not be read") >= 0
                    || phase.indexOf("player artwork format is unavailable") >= 0)
                root.dlArtworkFallback = true
            root.dlPhase = phase
            return
        }

        if (/^\[download\] Destination:/.test(line))
            root.dlPhase = "Preparing the download"
        else if (/^\[ExtractAudio\]/.test(line))
            root.dlPhase = "Converting audio to the selected format"
        else if (/^\[(Merger|VideoRemuxer|Fixup)/.test(line))
            root.dlPhase = "Combining audio and video"
        else if (/^\[Metadata\]/.test(line))
            root.dlPhase = "Writing artist, title and other tags into the file"
        else if (/^\[EmbedThumbnail\]/.test(line))
            root.dlPhase = "Embedding the cover artwork"
        else if (/^\[ThumbnailsConvertor\]/.test(line))
            root.dlPhase = "Preparing the cover artwork"
        else if (/^\[download\] 100%/.test(line))
            root.dlPhase = "Download complete — finishing the file"
    }

    function finishJob(job, file) {
        // A re-download may replace the cover inside the same media path.
        // Invalidate any image extracted from the older version.
        const covers = Object.assign({}, root.embeddedCoverPaths)
        delete covers[file]
        root.embeddedCoverPaths = covers
        const staleCover = Quickshell.cachePath("cover-" + Qt.md5(file) + ".jpg")
        Quickshell.execDetached(["rm", "-f", "--", staleCover])

        const failures = Object.assign({}, root.coverFailures)
        delete failures[file]
        root.coverFailures = failures
        root.rememberFile(job.key, file)
        root.rememberMeta(file, root.buildMeta(job))
        root.rememberChapters(file, Chapters.fromInfo((root.dlInfo || {}).chapters))
        root.saveLyricsNextTo(file, job.lyrics, job.title, job.artist)
        // Preserve the selected playlists inside the completed media file.
        // Metadata tasks share one queue so lyrics and custom tags cannot race.
        if (Array.isArray(job.customTags))
            root.setFileTags(file, job.customTags)
        saved.jobs = root.jobs.filter(j => j.id !== job.id)
        root.refreshLibrary()
        root.checkLocal()
        Quickshell.execDetached(["notify-send", "-a", "Media",
            "-i", "folder-music", "Saved offline", job.title])
    }

    Process {
        id: dlProc

        stdout: SplitParser {
            onRead: data => root.onDownloadLine(data)
        }

        stderr: SplitParser {
            onRead: data => {
                root.recordDownloadLog(data)
                const line = data.trim()
                if (line !== "")
                    root.dlError = line.replace(/^ERROR:\s*/, "")
            }
        }

        onExited: (code, status) => {
            const id = root.activeId
            const job = root.findJob(id)

            if (!job)
                root.deletePartial(id, root.activeDir)
            else if (code === 0 && root.dlFile !== "")
                root.finishJob(job, root.dlFile)
            else if (code === 3 && root.dlAsked && job.state === "running")
                root.updateJob(id, {
                    state: "ask", percent: 0,
                    error: root.askReason(root.dlAskReason, root.dlError)
                })
            else if (job.state === "running")
                root.updateJob(id, {
                    state: "error", percent: root.dlPercent,
                    error: root.friendlyDownloadError(root.dlError, code)
                })
            // paused, cancelled or queued again: already recorded

            root.archiveDownloadLog(id)
            root.activeId = ""
            Qt.callLater(root.startNext)
        }
    }

    // Read lyrics only from metadata embedded in the media file.
    // Supports standard lyrics tags and source descriptions containing
    // "Official Lyrics:" (for example, YouTube synopsis metadata).
    readonly property string lyricsReadScript: [
        'import json, subprocess, sys, re, os',
        'p = sys.argv[1]',
        't = ""',
        'try:',
        '    ext = os.path.splitext(p)[1].lower()',
        '    if ext == ".mp3":',
        '        from mutagen.id3 import ID3',
        '        values = [frame.text for frame in ID3(p).getall("USLT")]',
        '    elif ext == ".m4a":',
        '        from mutagen.mp4 import MP4',
        '        values = (MP4(p).tags or {}).get("©lyr", [])',
        '    elif ext == ".flac":',
        '        from mutagen.flac import FLAC',
        '        values = FLAC(p).get("lyrics", [])',
        '    elif ext == ".ogg":',
        '        from mutagen.oggvorbis import OggVorbis',
        '        values = OggVorbis(p).get("lyrics", [])',
        '    elif ext == ".opus":',
        '        from mutagen.oggopus import OggOpus',
        '        values = OggOpus(p).get("lyrics", [])',
        '    elif ext == ".wav":',
        '        from mutagen.wave import WAVE',
        '        audio = WAVE(p)',
        '        values = [frame.text for frame in audio.tags.getall("USLT")] if audio.tags else []',
        '    else:',
        '        values = []',
        '    t = next((str(value).strip() for value in values if str(value).strip()), "")',
        'except Exception:',
        '    t = ""',
        'if not t:',
        '    try:',
        '        raw = subprocess.check_output(["ffprobe", "-v", "error", "-show_entries", "format_tags", "-of", "json", p], stderr=subprocess.DEVNULL)',
        '        tags = json.loads(raw).get("format", {}).get("tags", {})',
        '    except Exception:',
        '        tags = {}',
        '    lower = {str(k).lower(): str(v) for k, v in tags.items()}',
        '    t = next((lower[k] for k in ("lyrics", "unsyncedlyrics", "uslt", "©lyr", "lyrics-eng") if lower.get(k, "").strip()), "")',
        'if not t:',
        '    for k in ("synopsis", "description", "comment", "©des"):',
        '        v = lower.get(k, "") if "lower" in locals() else ""',
        '        if v.strip():',
        '            match = re.search(r"(?:►\\s*)?official\\s+lyrics\\s*:\\s*", v, re.I)',
        '            if match:',
        '                t = v[match.end():].strip()',
        '                break',
        'if t.strip(): print(t.strip())',
    ].join("\n")

    // Add lyrics through the same container-aware metadata writer as covers.
    // This avoids remuxing Opus/WAV files and never creates a lyrics sidecar.
    function saveLyricsNextTo(file, text, title, artist) {
        if (!text || !file)
            return
        root.enqueueMetadataTask(file, ["--lyrics", file, text], "lyrics", false)
    }

    // Remember which file belongs to which track.
    FileView {
        id: store

        path: Quickshell.statePath("media-downloads.json")
        watchChanges: false
        printErrors: false
        onAdapterUpdated: writeAdapter()
        onLoaded: {
            root.restoreJobs()
            root.checkLocal()
        }

        JsonAdapter {
            id: saved
            property var files: ({})
            property string downloadDir: ""     // empty: the default
            property var usedDirs: []           // still shown in the library
            property string kind: "audio"
            property string audioFormat: "mp3"
            property string videoFormat: "mp4"
            property string videoQuality: "best"
            property bool cookies: false
            property string subs: "attach"       // off | file | attach (manual/auto legacy)
            property string subLangs: ""        // yt-dlp patterns; empty: the default
            property string subLang: ""         // the language last picked in the player
            property bool subOff: false         // no subtitle track is selected
            property bool subtitlesVisible: true // selected subtitles are shown in the player
            property var meta: ({})
            property var chapters: ({})         // saved file -> [{ start, end, title }]
            property var jobs: []
            property string libKind: "all"
            property string libGroup: "date"
            property string libSort: "time"
            property bool libDesc: true
            // The tag-name catalogue and selected playlist are preferences.
            // fileTags is retained only for one-time migration from older builds;
            // new per-file assignments are embedded in each media container.
            property var customTags: []
            property var fileTags: ({})
            property var libTagFilters: []
            property bool popupPinned: false
            property int popupOpacity: 100
            property bool lyricPinned: false
        }
    }

    function asText(v) {
        if (v === undefined || v === null)
            return ""
        return Array.isArray(v) ? v.join(", ") : String(v)
    }

    // Everything worth searching, from yt-dlp and from the player. The
    // searchable metadata and chapters are embedded in the media file where supported.
    function buildMeta(job) {
        const i = root.dlInfo || {}
        const date = root.asText(i.upload_date)
        const year = root.asText(i.release_year) || date.slice(0, 4)

        return {
            title: job.title || root.asText(i.track) || root.asText(i.title),
            rawTitle: root.asText(i.title),
            artist: job.artist || root.asText(i.artist) || root.asText(i.creator),
            album: job.album || root.asText(i.album),
            genre: root.asText(i.genre),
            tags: (i.tags || []).slice(0, 30),
            categories: i.categories || [],
            uploader: root.asText(i.uploader) || root.asText(i.channel),
            description: root.asText(i.description).slice(0, 1500),
            year: year,
            uploadDate: date,
            language: root.asText(i.language),
            views: i.view_count || 0,
            source: root.sourceName(i.extractor_key, i.webpage_url),
            duration: parseFloat(i.duration) || 0,
            url: i.webpage_url || ""
        }
    }

    function rememberFile(key, file) {
        const next = Object.assign({}, saved.files)
        next[key] = file
        saved.files = next
        root.localFile = file
    }

    function rememberMeta(path, info) {
        const next = Object.assign({}, saved.meta)
        next[path] = info
        saved.meta = next
    }

    // The chapters of a saved file. Kept here, not only in the file: flac and
    // wav cannot carry them.
    function rememberChapters(path, list) {
        const next = Object.assign({}, saved.chapters)
        if (list && list.length > 0)
            next[path] = list
        else
            delete next[path]
        saved.chapters = next
    }

    function checkLocal() {
        const p = (saved.files || {})[root.trackKey] || ""
        if (p === "") {
            root.localFile = ""
            return
        }
        localCheck.candidate = p
        localCheck.running = false
        localCheck.command = ["test", "-f", p]
        localCheck.running = true
    }


    Process {
        id: localCheck

        property string candidate: ""

        onExited: code => {
            root.localFile = code === 0 ? candidate : ""
            if (code !== 0 && candidate !== "") {
                const next = Object.assign({}, saved.files)
                delete next[root.trackKey]
                saved.files = next
            }
        }
    }

    // ---- playing saved files inside the popup -------------------------------
    // Audio and video both play in the popup's player, using Qt's own media
    // player (QtMultimedia, loaded only when first needed). If it is not
    // installed, or cannot play a file, mpv takes over.
    property var engine: null
    property bool engineMissing: false
    property string engineError: ""

    property var queue: []
    property int queueIndex: -1
    // True when the final track has ended. Keep the queue and current index so
    // the complete playlist remains visible after playback reaches its end.
    property bool queueFinished: false
    // Incremented only when a new queue replaces the current one. It lets a
    // deferred tag scan safely finish building a playlist without modifying a
    // different queue the user started in the meantime.
    property int queueGeneration: 0
    property var pendingTaggedQueue: null
    readonly property var localItem: queueIndex >= 0 && queueIndex < queue.length
        ? queue[queueIndex] : null
    // Keep the immediately previous item visible as context while retaining
    // the complete playback history and all upcoming tracks in queue[].
    readonly property var previousQueueItem: queueIndex > 0 && queueIndex <= queue.length - 1
        ? queue[queueIndex - 1] : null
    // Upcoming is derived from the same queue, so selecting a previous or next
    // card never discards the tracks on either side of the current item.
    readonly property var upcomingQueue: queueIndex >= 0 && queueIndex < queue.length
        ? queue.slice(queueIndex + 1) : []
    readonly property bool offline: localItem !== null
    readonly property bool videoOn: localItem !== null && localItem.kind === "video"
    // Video drawn inside the popup by the Qt engine. Without QtMultimedia
    // (or after a codec failure) mpv opens its own window instead.
    readonly property bool embeddedVideo: videoOn && engine !== null

    // mpv fallback state, read from its JSON IPC socket. Keeping the state
    // here means the popup controls still work when mpv is the player.
    readonly property string mpvSocketPath:
        (Quickshell.env("XDG_RUNTIME_DIR") || "/tmp") + "/quickshell-mpv.sock"
    readonly property bool mpvConnected: mpvSocket.connected
    property bool mpvPaused: false
    property bool mpvFullscreen: false
    property bool videoFullscreen: false
    property string videoFullscreenScreen: ""
    property var videoPreviousSurface: null
    property bool mpvSeekable: false
    property real mpvPosition: 0
    property real mpvDuration: 0
    property bool mpvEof: false
    property int mpvConnectTries: 0

    // The surface that draws the frames: set by whichever popup is open.
    property var videoSurface: null

    // True while anything saved is playing, here or in mpv
    readonly property bool localPlaying: offline || mpvProc.running

    // Embedded cover of the saved audio file being played.
    property string coverUrl: ""
    // Covers are generated on demand when a file is played, then reused by
    // the library without eagerly decoding every file during a scan.
    property var embeddedCoverPaths: ({})
    property var coverRequests: []
    property var coverFailures: ({})

    function fileUrl(path) {
        return "file://" + path.split("/").map(encodeURIComponent).join("/")
    }

    // Playlist rows use the sidecar thumbnail first, then the extracted
    // embedded cover cache. The library lookup also covers queue entries
    // created before their item object carried the latest thumbnail field.
    function coverSourceForItem(item) {
        if (!item || !item.path)
            return ""
        const cached = root.embeddedCoverPaths[item.path] || ""
        const libraryItem = root.libItems.find(entry => entry.path === item.path)
        const thumb = item.thumb || (libraryItem ? libraryItem.thumb : "") || cached
        return thumb ? root.fileUrl(thumb) : ""
    }

    function requestCoverForItem(item) {
        if (item && item.path && root.coverSourceForItem(item) === "")
            root.requestCover(item.path)
    }

    function requestCover(path) {
        if (!path || root.embeddedCoverPaths[path] || root.coverFailures[path]
                || root.coverRequests.indexOf(path) >= 0
                || (coverProc.running && coverProc.source === path))
            return
        root.coverRequests = root.coverRequests.concat([path])
        root.processNextCover()
    }

    // Extract one cover at a time. Library rows request only the files they
    // actually instantiate, keeping CPU use and memory pressure predictable.
    function processNextCover() {
        if (coverProc.running || root.coverRequests.length === 0)
            return
        const path = root.coverRequests[0]
        root.coverRequests = root.coverRequests.slice(1)
        coverProc.source = path
        coverProc.target = Quickshell.cachePath("cover-" + Qt.md5(path) + ".jpg")
        coverProc.command = ["sh", "-c",
            "set -u; file=\"$1\"; target=\"$2\"; kind=\"$3\"; base=\"${1%.*}\"; "
            + "if [ ! -s \"$target\" ]; then mkdir -p \"$(dirname \"$target\")\"; "
            + "if ! ffmpeg -v error -y -i \"$file\" -map 0:v:disp:attached_pic -frames:v 1 \"$target\" >/dev/null 2>&1; then "
            + "rm -f -- \"$target\"; copied=0; "
            + "if [ \"$kind\" = video ]; then "
            + "for ext in jpg jpeg png webp; do if [ -s \"$base.$ext\" ]; then cp -f -- \"$base.$ext\" \"$target\"; copied=1; break; fi; done; "
            + "if [ \"$copied\" = 0 ]; then ffmpeg -v error -y -i \"$file\" -map 0:v:0 -frames:v 1 \"$target\" >/dev/null 2>&1 || rm -f -- \"$target\"; fi; "
            + "else for ext in jpg jpeg png webp; do if [ -s \"$base.$ext\" ]; then cp -f -- \"$base.$ext\" \"$target\"; break; fi; done; fi; "
            + "fi; fi; [ -s \"$target\" ]",
            "sh", path, coverProc.target, root.isVideoFile(path) ? "video" : "audio"]
        coverProc.running = true
    }

    function loadCover() {
        root.coverUrl = ""
        const item = root.localItem
        if (!item)
            return
        const cached = root.embeddedCoverPaths[item.path]
        if (cached) {
            root.coverUrl = root.fileUrl(cached)
            return
        }
        root.requestCover(item.path)
    }

    onLocalItemChanged: {
        root.loadCover()
        root.loadExtras()
    }

    Process {
        id: coverProc

        property string source: ""
        property string target: ""

        onExited: code => {
            if (code === 0) {
                const next = Object.assign({}, root.embeddedCoverPaths)
                next[source] = target
                root.embeddedCoverPaths = next
                if (root.localItem && root.localItem.path === source)
                    root.coverUrl = root.fileUrl(target)
            } else {
                const failed = Object.assign({}, root.coverFailures)
                failed[source] = true
                root.coverFailures = failed
            }
            Qt.callLater(root.processNextCover)
        }
    }

    // ---- chapters and subtitles of the saved file being played ------------
    // Chapters are what yt-dlp told us when the file was saved; a file made
    // some other way gives its own (read with ffprobe). Subtitles are the
    // "<name>.<language>.srt" files next to it.
    property var chapters: []
    property var subTracks: []      // [{ lang, path, auto, name }]
    property int subIndex: -1       // the one shown, -1 for none
    property var subCues: []
    // The file the lists above were made for. Answers for another file are ignored.
    property string extrasFor: ""

    readonly property var chapterStarts: chapters.map(c => c.start)
    readonly property int chapterIndex: Chapters.indexAt(chapters, position + 0.05)
    readonly property var chapter: chapterIndex >= 0 ? chapters[chapterIndex] : null

    readonly property int cueIndex: Subs.indexAt(subCues, position)
    // What is said right now ("" in a pause between two cues)
    readonly property bool subtitlesVisible: saved.subtitlesVisible !== false
    readonly property string cueText: {
        const i = cueIndex
        return root.subtitlesVisible && i >= 0 && position < subCues[i].end
            ? subCues[i].text : ""
    }

    // Languages in the order they are preferred: the last one picked, the
    // system's, English.
    function prefLangs() {
        const sys = String(Qt.locale().name || "").split(/[_-]/)[0].toLowerCase()
        return [String(saved.subLang || "").toLowerCase(), sys, "en"]
            .filter(x => x !== "" && x !== "c")
    }

    function loadExtras() {
        const item = root.localItem
        root.chapters = []
        root.subTracks = []
        root.subIndex = -1
        root.subCues = []
        root.extrasFor = item ? item.path : ""
        if (!item)
            return

        const known = (saved.chapters || {})[item.path]
        if (known && known.length > 0)
            root.chapters = known
        else
            chapProc.start(item.path)

        subsProc.start(item.path)
    }

    function applyProbe(text) {
        const nl = text.indexOf("\n")
        if ((nl < 0 ? text : text.slice(0, nl)) !== root.extrasFor || nl < 0)
            return
        let data = null
        try { data = JSON.parse(text.slice(nl + 1)) } catch (e) { return }

        const list = Chapters.fromProbe(data)
        if (list.length === 0)
            return
        root.chapters = list
        root.rememberChapters(root.extrasFor, list)
    }

    function applyTracks(text) {
        const lines = text.split("\n")
        if (lines[0] !== root.extrasFor)
            return

        const stem = root.extrasFor.replace(/\.[^.\/]+$/, "")
        const found = []
        lines.slice(1).forEach(path => {
            const t = path === "" ? null : Subs.trackFromPath(stem, path)
            if (t)
                found.push(t)
        })

        const tracks = Subs.sortTracks(Subs.unique(found), root.prefLangs())
        tracks.forEach(t => { t.name = Subs.languageName(t.lang) })
        root.subTracks = tracks

        // The best one is shown, unless subtitles were turned off
        if (tracks.length > 0 && !saved.subOff)
            root.openSub(0)
    }

    function openSub(i) {
        if (i < 0 || i >= root.subTracks.length)
            return
        root.subIndex = i
        root.subCues = []
        subFileProc.start(root.subTracks[i].path)
    }

    // -1 clears the selected track. Hiding with the player button is
    // separate: it keeps the selected language ready to show again.
    function selectSub(i) {
        if (i < 0 || i >= root.subTracks.length) {
            root.subIndex = -1
            root.subCues = []
            saved.subOff = true
            return
        }
        saved.subOff = false
        saved.subtitlesVisible = true
        saved.subLang = root.subTracks[i].lang
        root.openSub(i)
    }

    function toggleSubtitlesVisibility() {
        if (root.subTracks.length === 0)
            return
        if (root.subIndex < 0) {
            saved.subtitlesVisible = true
            saved.subOff = false
            root.openSub(0)
            return
        }
        saved.subtitlesVisible = !root.subtitlesVisible
    }

    // Off, then each language in turn
    function cycleSubs() {
        const n = root.subTracks.length
        if (n === 0)
            return
        root.selectSub(root.subIndex + 1 >= n ? -1 : root.subIndex + 1)
    }

    function applySub(text) {
        const nl = text.indexOf("\n")
        const track = root.subTracks[root.subIndex]
        if (nl < 0 || !track || text.slice(0, nl) !== track.path)
            return
        root.subCues = Subs.parse(text.slice(nl + 1), track.auto)
    }

    // Each of these prints the file it was asked about first, so an answer
    // that comes after another file was picked can be told apart and dropped.
    Process {
        id: chapProc

        property string wanted: ""
        property string launched: ""

        function start(path) {
            wanted = path
            if (!running)
                launch()
        }

        function launch() {
            launched = wanted
            command = ["sh", "-c",
                "printf '%s\\n' \"$1\"; ffprobe -v quiet -print_format json -show_chapters -i \"$1\" 2>/dev/null",
                "sh", wanted]
            running = true
        }

        stdout: StdioCollector {
            onStreamFinished: root.applyProbe(text)
        }

        onExited: {
            if (wanted !== launched)
                launch()
        }
    }

    Process {
        id: subsProc

        property string wanted: ""
        property string launched: ""

        function start(path) {
            wanted = path
            if (!running)
                launch()
        }

        // The name is quoted, so only the part after it is a pattern, and
        // brackets in a title are not.
        function launch() {
            launched = wanted
            command = ["sh", "-c",
                "printf '%s\\n' \"$1\"; s=\"${1%.*}\"; "
                + "for f in \"$s\".*.srt \"$s\".*.vtt \"$s\".srt \"$s\".vtt; do "
                + "[ -f \"$f\" ] && printf '%s\\n' \"$f\"; done; exit 0",
                "sh", wanted]
            running = true
        }

        stdout: StdioCollector {
            onStreamFinished: root.applyTracks(text)
        }

        onExited: {
            if (wanted !== launched)
                launch()
        }
    }

    Process {
        id: subFileProc

        property string wanted: ""
        property string launched: ""

        function start(path) {
            wanted = path
            if (!running)
                launch()
        }

        function launch() {
            launched = wanted
            command = ["sh", "-c", "printf '%s\\n' \"$1\"; cat -- \"$1\"", "sh", wanted]
            running = true
        }

        stdout: StdioCollector {
            onStreamFinished: root.applySub(text)
        }

        onExited: {
            if (wanted !== launched)
                launch()
        }
    }


    // One mpv at a time: switching tracks lets the old process exit before
    // the next file starts, so only the current media is ever open.
    Process {
        id: mpvProc

        property var pending: null

        onExited: {
            if (pending) {
                const c = pending
                pending = null
                command = c
                running = true
                return
            }

            mpvSocket.connected = false
            const ended = root.mpvEof
            root.mpvEof = false
            root.mpvPaused = false
            root.mpvSeekable = false
            root.mpvPosition = 0
            root.mpvDuration = 0

            if (root.offline) {
                if (ended)
                    root.playbackEnded()
                else
                    root.closeLocal()
            }
        }
    }

    Socket {
        id: mpvSocket
        path: root.mpvSocketPath
        parser: SplitParser { onRead: line => root.handleMpvLine(line) }

        onConnectionStateChanged: {
            if (connected) {
                root.mpvConnectTries = 0
                root.observeMpv()
                if (root.mpvFullscreen)
                    root.sendMpv({ command: ["set_property", "fullscreen", true] })
            }
        }
    }

    // mpv creates its socket shortly after starting, so retry until it is
    // there. This stops as soon as the connection succeeds, and also gives
    // up after a few seconds (mpv may be missing and xdg-open used instead).
    Timer {
        interval: 200
        repeat: true
        running: mpvProc.running && !mpvSocket.connected && root.mpvConnectTries < 20
        onTriggered: {
            root.mpvConnectTries += 1
            mpvSocket.connected = false
            mpvSocket.connected = true
        }
    }

    // Position is pulled at 2 Hz and only while the popup is open. Letting
    // mpv push every position change would repaint the popup constantly.
    Timer {
        interval: 500
        repeat: true
        running: root.tracking && root.offline && mpvSocket.connected
        onTriggered: root.sendMpv({ command: ["get_property", "time-pos"], request_id: 1 })
    }

    onTrackingChanged: {
        if (browserArtDelay) {
            if (root.tracking)
                browserArtDelay.restart()
            else
                browserArtDelay.stop()
        }
        if (root.tracking && root.offline && mpvSocket.connected)
            root.sendMpv({ command: ["get_property", "time-pos"], request_id: 1 })
    }

    function sendMpv(message) {
        if (!mpvSocket.connected)
            return
        mpvSocket.write(JSON.stringify(message) + "\n")
        mpvSocket.flush()
    }

    function observeMpv() {
        ["pause", "duration", "seekable", "eof-reached"].forEach((name, i) => {
            root.sendMpv({ command: ["observe_property", i + 1, name] })
        })
        root.sendMpv({ command: ["get_property", "time-pos"], request_id: 1 })
    }

    function handleMpvLine(line) {
        let msg
        try { msg = JSON.parse(line) } catch (e) { return }

        if (msg.event === "property-change") {
            if (msg.name === "pause")
                root.mpvPaused = msg.data === true
            else if (msg.name === "duration")
                root.mpvDuration = Number(msg.data) || 0
            else if (msg.name === "seekable")
                root.mpvSeekable = msg.data === true
            else if (msg.name === "eof-reached" && msg.data === true) {
                if (!root.mpvEof) {
                    root.mpvEof = true
                    // mpv is often configured with keep-open=yes, so it does
                    // not exit at the end of a file. Advance the queue here
                    // instead of waiting for the process to exit.
                    if (root.offline)
                        root.playbackEnded()
                }
            }
        } else if (msg.request_id === 1) {
            root.mpvPosition = Number(msg.data) || 0
        }
    }

    function isVideoFile(path) {
        return /\.(mp4|mkv|webm|mov|avi)$/i.test(path)
    }

    // Fallback player. Only the current file is handed to mpv; the rest of
    // the queue is advanced here, so mpv never keeps old files open.
    function playInMpv(path, video, start) {
        if (!path)
            return

        const script = "sock=\"$1\"; flag=\"$2\"; file=\"$3\"; start=\"$4\"; "
            + "input_conf=\"${sock}.input.conf\"; rm -f \"$sock\"; "
            + "if command -v mpv >/dev/null 2>&1; then "
            + "printf '%s\\n' 'WHEEL_UP seek -5' 'WHEEL_DOWN seek 5' > \"$input_conf\"; "
            + "mpv $flag ${start:+--start=\"$start\"} --input-conf=\"$input_conf\" "
            + "--input-ipc-server=\"$sock\" --no-terminal "
            + "--script-opts=autoload-disabled=yes "
            + "--no-resume-playback --no-save-position-on-quit --keep-open=yes -- \"$file\"; "
            + "else exec xdg-open \"$file\"; fi"
        const cmd = ["bash", "-c", script, "bash", root.mpvSocketPath,
            video ? "" : "--no-video", path, start > 0 ? String(start) : ""]

        root.mpvEof = false
        root.mpvConnectTries = 0
        if (mpvProc.running) {
            mpvSocket.connected = false
            mpvProc.pending = cmd
            mpvProc.running = false
        } else {
            mpvProc.command = cmd
            mpvProc.running = true
        }
    }

    function stopLocal() {
        root.closeLocal()
    }

    function ensureEngine() {
        if (root.engine)
            return true
        if (root.engineMissing)
            return false

        const c = Qt.createComponent(Qt.resolvedUrl("VideoEngine.qml"))
        const o = c.status === Component.Ready ? c.createObject(root) : null
        if (!o) {
            root.engineMissing = true
            root.engineError = c.errorString()
            return false
        }
        root.engine = o
        return true
    }

    // Where to begin, in seconds, once the file has loaded. The Qt engine
    // cannot seek before that, so the request waits here for it.
    property real pendingSeek: 0

    function applyPendingSeek() {
        if (root.pendingSeek <= 0 || !root.engine)
            return
        const t = root.pendingSeek
        root.pendingSeek = 0
        root.engine.seek(t)
    }

    // items: [{ path, kind, title, artist, album }]
    function playItems(items, index, start) {
        if (!items || items.length === 0)
            return

        // A direct play creates a new queue. Invalidate any tag grouping that
        // may still be waiting for the library's embedded-tag scan.
        root.queueGeneration += 1
        root.pendingTaggedQueue = null
        root.queueFinished = false

        if (root.player && root.player.isPlaying)
            root.player.pause()

        root.queue = items
        root.queueIndex = index

        // Load the Qt engine only if it exists on this system. When it does,
        // make sure a leftover mpv from an earlier fallback is closed.
        if (root.ensureEngine()) {
            mpvProc.pending = null
            if (mpvSocket.connected)
                mpvSocket.connected = false
            if (mpvProc.running)
                mpvProc.running = false
        }

        root.playAt(index, start)
    }

    function playAt(i, start) {
        if (i < 0 || i >= root.queue.length) {
            root.closeLocal()
            return
        }

        const item = root.queue[i]
        root.queueFinished = false
        root.exitVideoFullscreen()
        root.queueIndex = i
        root.pendingSeek = start > 0 ? start : 0
        root.mpvEof = false
        root.mpvPaused = false
        root.mpvSeekable = false
        root.mpvPosition = 0
        root.mpvDuration = 0

        if (root.engine) {
            root.engine.open(item.path)
            return
        }
        const at = root.pendingSeek
        root.pendingSeek = 0
        root.playInMpv(item.path, item.kind === "video", at)
    }

    // Start any item in the queue without discarding the rest. Selecting a
    // previous item moves the current item back into Up Next; selecting an
    // upcoming item leaves playback history in place.
    function playQueuedPath(path) {
        const index = root.queue.findIndex(item => item.path === path)
        // Selecting the finished current row is an explicit replay request.
        if (index >= 0 && (index !== root.queueIndex || root.queueFinished))
            root.playAt(index, 0)
    }

    // Append only new library files without interrupting the current item.
    // Paths already present anywhere in the queue (playing, history or
    // upcoming) are ignored so a track can never be selected twice.
    function appendQueueItems(items) {
        if (!Array.isArray(items) || items.length === 0
                || root.queueIndex < 0 || root.queueIndex >= root.queue.length)
            return 0

        const currentIndex = root.queueIndex
        const queuedPaths = new Set()
        root.queue.forEach(entry => {
            if (entry && typeof entry.path === "string")
                queuedPaths.add(entry.path)
        })

        const selectedPaths = new Set()
        const additions = []
        items.forEach(item => {
            if (!item || typeof item.path !== "string" || item.path === ""
                    || queuedPaths.has(item.path) || selectedPaths.has(item.path))
                return

            selectedPaths.add(item.path)
            additions.push(Object.assign({}, item))
        })

        if (additions.length === 0)
            return 0

        root.queue = root.queue.concat(additions)
        root.queueIndex = currentIndex
        return additions.length
    }

    // Only upcoming items can be removed. Removing the active item would
    // invalidate the media engine's current source and playback position.
    function removeQueueItemByPath(path) {
        if (!path || root.queueIndex < 0)
            return false
        const index = root.queue.findIndex((item, i) => i > root.queueIndex && item.path === path)
        if (index < 0)
            return false

        const next = root.queue.slice()
        next.splice(index, 1)
        root.queue = next
        return true
    }

    // Reorder only upcoming tracks. The current item is deliberately fixed,
    // so dragging the queue can never interrupt or restart the playing file.
    // Paths are used instead of delegate indexes because ListView indexes
    // change as soon as the array is replaced.
    function moveQueueItemByPath(sourcePath, targetPath, afterTarget) {
        if (!sourcePath || !targetPath || sourcePath === targetPath)
            return false

        const currentPath = root.localItem ? root.localItem.path : ""
        const next = root.queue.slice()
        const from = next.findIndex(item => item.path === sourcePath)
        const target = next.findIndex(item => item.path === targetPath)
        if (from <= root.queueIndex || target <= root.queueIndex || from < 0 || target < 0)
            return false

        const moving = next.splice(from, 1)[0]
        const targetAfterRemoval = next.findIndex(item => item.path === targetPath)
        if (targetAfterRemoval < 0)
            return false
        next.splice(targetAfterRemoval + (afterTarget ? 1 : 0), 0, moving)

        root.queue = next
        if (currentPath !== "")
            root.queueIndex = next.findIndex(item => item.path === currentPath)
        return true
    }

    function closeLocal() {
        root.exitVideoFullscreen()
        mpvProc.pending = null
        if (mpvSocket.connected)
            mpvSocket.connected = false
        if (mpvProc.running)
            mpvProc.running = false
        if (root.engine)
            root.engine.stop()
        if (root.queueIndex >= 0 || root.queue.length > 0) {
            root.queueFinished = false
            root.queueIndex = -1
            root.queue = []
        }
    }

    // From the engine
    function playbackEnded() {
        if (root.repeatOne && root.offline) {
            root.playAt(root.queueIndex)
            return
        }

        if (root.queueIndex < 0 || root.queueIndex >= root.queue.length)
            return

        const nextIndex = root.queueIndex + 1
        if (nextIndex < root.queue.length) {
            root.playAt(nextIndex)
        } else {
            // Natural completion of the final item must not call closeLocal():
            // that would erase the playlist. Leave the final item selected so
            // the user can review or replay the complete queue.
            root.queueFinished = true
        }
    }

    function playbackFailed(message) {
        if (!root.offline)
            return
        // Codec or backend problem: keep the queue and let mpv take over.
        const items = root.queue.slice()
        const at = root.queueIndex
        const wasFullscreen = root.videoFullscreen
        root.videoFullscreen = false
        root.videoFullscreenScreen = ""
        root.mpvFullscreen = false
        root.engineError = message
        root.engineMissing = true
        const bad = root.engine
        root.engine = null
        if (bad)
            bad.destroy()
        root.queue = items
        root.queueIndex = at
        root.playAt(at, root.pendingSeek)
        if (wasFullscreen) {
            root.mpvFullscreen = true
            if (mpvSocket.connected)
                root.sendMpv({ command: ["set_property", "fullscreen", true] })
        }
    }

    // The copy of the track being shown
    function playLocal() {
        if (root.localFile === "")
            return
        const libraryItem = root.libItems.find(item => item.path === root.localFile)
        if (libraryItem) {
            root.playLibraryItem(libraryItem)
            return
        }
        root.playItems([{
            path: root.localFile, title: root.title, artist: root.artist,
            album: root.album, kind: root.isVideoFile(root.localFile) ? "video" : "audio"
        }], 0)
    }

    // ---- download library ----------------------------------------------------------
    // Every audio and video file under the download folder, with where it
    // came from and when it was saved. Files made outside this widget show
    // up too, with their source marked "Other".
    property var libItems: []
    property string libQuery: ""

    // Playlist assignments are cached in memory only. Their source of truth
    // is the custom metadata field embedded in each media container.
    property var embeddedTagCache: ({})
    property var metadataQueue: []
    property var pendingTagScanPaths: []
    property var legacyTagMigrationQueued: ({})

    readonly property var audioExts: ["mp3", "m4a", "opus", "flac", "wav", "ogg", "aac"]
    readonly property var videoExts: ["mp4", "mkv", "webm", "mov", "avi"]
    // Saved next to a file: its thumbnail (best format first) and subtitles
    readonly property var imageExts: ["jpg", "jpeg", "png", "webp"]
    readonly property var subExts: ["srt", "vtt"]

    readonly property var customTags: Array.isArray(saved.customTags) ? saved.customTags : []
    readonly property var libTagFilters: {
        const filters = Array.isArray(saved.libTagFilters) ? saved.libTagFilters : []
        // Earlier versions allowed multiple active filters. A playlist is one tag,
        // so retain the first legacy selection and make the UI single-select.
        return filters.length > 1 ? [filters[0]] : filters
    }
    property var pendingDownloadTags: []
    property string pendingDownloadTagsKey: ""
    readonly property var downloadTagSelection: {
        const job = root.optionsJob || root.trackJob
        if (job && Array.isArray(job.customTags))
            return job.customTags
        if (root.localFile !== "")
            return root.fileTagsFor(root.localFile)
        if (root.pendingDownloadTagsKey === root.trackKey
                && Array.isArray(root.pendingDownloadTags))
            return root.pendingDownloadTags
        return []
    }
    readonly property var library: root.buildLibrary(root.libItems, saved.libKind,
        root.libQuery, saved.libSort, saved.libDesc, saved.libGroup,
        root.embeddedTagCache, root.libTagFilters)
    readonly property var libraryRows: library.rows
    readonly property int libraryCount: library.count
    readonly property int libraryTotal: libItems.length

    readonly property string libKind: saved.libKind
    readonly property string libGroup: saved.libGroup
    readonly property string libSort: saved.libSort
    readonly property bool libDesc: saved.libDesc

    function setLibKind(v) { saved.libKind = v }
    function setLibGroup(v) { saved.libGroup = v }
    function setLibSort(v) { saved.libSort = v }
    function toggleLibDesc() { saved.libDesc = !saved.libDesc }

    function createLibraryTag(rawName) {
        const name = String(rawName || "").replace(/\s+/g, " ").trim().slice(0, 32)
        if (name === "")
            return false
        const existing = root.customTags
        if (existing.some(tag => String(tag).toLowerCase() === name.toLowerCase()))
            return false
        saved.customTags = existing.concat([name])
        return true
    }

    function fileTagsFor(path) {
        if (!path)
            return []
        const values = root.embeddedTagCache[path]
        if (Array.isArray(values))
            return values
        const item = root.libItems.find(it => it.path === path)
        return item && Array.isArray(item.customTags) ? item.customTags : []
    }

    // Used by LibraryView's tag chips. Keep this as a dedicated model API
    // rather than duplicating tag-cache lookup logic in the delegate.
    function fileHasTag(path, tag) {
        if (!path || !tag)
            return false
        return root.fileTagsFor(path).indexOf(tag) >= 0
    }

    function updateEmbeddedTagCache(path, tags) {
        if (!path)
            return
        const valid = Array.isArray(tags)
            ? Array.from(new Set(tags.filter(tag => root.customTags.indexOf(tag) >= 0)))
            : []
        const nextCache = Object.assign({}, root.embeddedTagCache)
        if (valid.length > 0)
            nextCache[path] = valid
        else
            delete nextCache[path]
        root.embeddedTagCache = nextCache
        root.libItems = root.libItems.map(it => it.path === path
            ? Object.assign({}, it, { customTags: valid.slice() }) : it)
    }

    function enqueueMetadataTask(path, args, kind, legacyMigration) {
        if (!path || !Array.isArray(args))
            return
        const next = root.metadataQueue.slice()
        const task = {
            path: path,
            args: args.slice(),
            kind: kind || "other",
            legacyMigration: !!legacyMigration
        }
        // Coalesce rapid tag toggles for a file that has not started writing.
        const start = metadataWriter.running ? 1 : 0
        let replaced = false
        for (let i = start; i < next.length; i++) {
            if (next[i].path === path && next[i].kind === task.kind) {
                next[i] = task
                replaced = true
                break
            }
        }
        if (!replaced)
            next.push(task)
        root.metadataQueue = next
        root.pumpMetadataQueue()
    }

    function pumpMetadataQueue() {
        if (metadataWriter.running || embeddedTagScan.running || root.metadataQueue.length === 0)
            return
        const task = root.metadataQueue[0]
        metadataWriter.currentTask = task
        metadataWriter.command = ["python3", Quickshell.shellPath("popups/media/scripts/audio-metadata.py")]
            .concat(task.args)
        metadataWriter.running = true
    }

    function metadataTaskFinished(exitCode) {
        const task = metadataWriter.currentTask || root.metadataQueue[0]
        root.metadataQueue = root.metadataQueue.slice(1)
        metadataWriter.currentTask = null

        if (task && task.legacyMigration) {
            if (exitCode === 0) {
                const legacy = Object.assign({}, saved.fileTags || {})
                delete legacy[task.path]
                saved.fileTags = legacy
            }
            // Release the in-flight marker on both success and failure. A
            // failed migration keeps the legacy value for display and can be
            // retried on the next library scan.
            const queued = Object.assign({}, root.legacyTagMigrationQueued)
            delete queued[task.path]
            root.legacyTagMigrationQueued = queued
        }

        if (task && exitCode !== 0) {
            const details = metadataWriterStderr.text.trim()
            console.warn("Could not embed media metadata for " + task.path + ": " + details)
            if (task.kind === "tags") {
                Quickshell.execDetached(["notify-send", "-a", "Media",
                    "Could not save playlist tags inside the media file",
                    task.path.split("/").pop()])
            }
        }

        if (root.metadataQueue.length > 0) {
            Qt.callLater(() => root.pumpMetadataQueue())
            return
        }

        // Library scans wait until metadata writes finish, preventing a scan
        // from reading an older tag value while the file is being updated.
        if (root.pendingTagScanPaths.length > 0)
            Qt.callLater(() => root.pumpEmbeddedTagScan())
        else
            Qt.callLater(() => root.finishPendingTaggedQueue())
    }

    function setFileTags(path, tags, legacyMigration) {
        if (!path)
            return
        const valid = Array.isArray(tags)
            ? Array.from(new Set(tags.filter(tag => root.customTags.indexOf(tag) >= 0)))
            : []
        root.updateEmbeddedTagCache(path, valid)
        root.enqueueMetadataTask(path,
            ["--tags", path, JSON.stringify(valid)], "tags", !!legacyMigration)
    }

    function toggleFileTag(path, tag) {
        if (!path || root.customTags.indexOf(tag) < 0)
            return
        const next = root.fileTagsFor(path).slice()
        const at = next.indexOf(tag)
        if (at >= 0)
            next.splice(at, 1)
        else
            next.push(tag)
        root.setFileTags(path, next)
    }

    // Tags chosen in the download sheet stay with the queued job only until
    // its media file exists. finishJob then embeds them in that file's tags.
    function toggleDownloadTag(tag) {
        if (root.customTags.indexOf(tag) < 0)
            return
        const job = root.optionsJob || root.trackJob
        const next = root.downloadTagSelection.slice()
        const at = next.indexOf(tag)
        if (at >= 0)
            next.splice(at, 1)
        else
            next.push(tag)

        if (job) {
            root.updateJob(job.id, { customTags: next })
        } else if (root.localFile !== "") {
            root.setFileTags(root.localFile, next)
        } else {
            root.pendingDownloadTagsKey = root.trackKey
            root.pendingDownloadTags = next
        }
    }

    function queueEmbeddedTagScan(items) {
        const paths = items.map(it => it.path)
        root.pendingTagScanPaths = paths

        // Migrate assignments written by older versions to the actual media
        // containers, then clear the legacy JSON map only after a successful
        // embedded write. No new per-file mapping is persisted by this version.
        const legacy = saved.fileTags || {}
        const queued = Object.assign({}, root.legacyTagMigrationQueued)
        let hasMigration = false
        paths.forEach(path => {
            const tags = legacy[path]
            if (!Array.isArray(tags) || queued[path])
                return
            queued[path] = true
            hasMigration = true
            const names = root.customTags.slice()
            tags.forEach(tag => { if (names.indexOf(tag) < 0) names.push(tag) })
            if (names.length !== root.customTags.length)
                saved.customTags = names
            root.updateEmbeddedTagCache(path, tags)
            root.enqueueMetadataTask(path,
                ["--tags", path, JSON.stringify(tags)], "tags", true)
        })
        root.legacyTagMigrationQueued = queued

        if (!hasMigration && !metadataWriter.running && root.metadataQueue.length === 0)
            root.pumpEmbeddedTagScan()
    }

    function pumpEmbeddedTagScan() {
        if (metadataWriter.running || root.metadataQueue.length > 0 || embeddedTagScan.running)
            return
        if (root.pendingTagScanPaths.length === 0)
            return
        const batch = root.pendingTagScanPaths.slice(0, 80)
        root.pendingTagScanPaths = root.pendingTagScanPaths.slice(batch.length)
        embeddedTagScan.pathsInFlight = batch
        embeddedTagScan.command = ["python3", Quickshell.shellPath("popups/media/scripts/audio-metadata.py"),
            "--scan-tags", JSON.stringify(batch)]
        embeddedTagScan.running = true
    }

    function applyEmbeddedTagScan(raw, paths) {
        let found = {}
        try {
            const parsed = JSON.parse(raw || "{}")
            if (parsed && typeof parsed === "object")
                found = parsed
        } catch (error) {
            console.warn("Could not read embedded playlist tags: " + error)
            return
        }

        const nextCache = Object.assign({}, root.embeddedTagCache)
        paths.forEach(path => { delete nextCache[path] })
        for (const path in found) {
            if (Array.isArray(found[path]) && found[path].length > 0)
                nextCache[path] = found[path]
        }
        // Keep legacy values visible if a migration failed; the notification
        // explains that the file could not be updated, and the next scan can retry.
        const legacy = saved.fileTags || {}
        paths.forEach(path => {
            if (!nextCache[path] && Array.isArray(legacy[path]) && legacy[path].length > 0)
                nextCache[path] = legacy[path]
        })
        root.embeddedTagCache = nextCache
        root.libItems = root.libItems.map(it => Object.assign({}, it, {
            customTags: Array.isArray(nextCache[it.path]) ? nextCache[it.path].slice() : []
        }))

        const names = root.customTags.slice()
        for (const path in found) {
            const tags = found[path]
            if (!Array.isArray(tags))
                continue
            tags.forEach(tag => {
                if (names.indexOf(tag) < 0)
                    names.push(tag)
            })
        }
        if (names.length !== root.customTags.length)
            saved.customTags = names
    }

    function selectLibraryPlaylist(tag) {
        if (!tag || root.customTags.indexOf(tag) < 0) {
            saved.libTagFilters = []
            return
        }
        const selected = root.libTagFilters.length === 1 && root.libTagFilters[0] === tag
        saved.libTagFilters = selected ? [] : [tag]
    }

    function toggleLibTagFilter(tag) { root.selectLibraryPlaylist(tag) }
    function clearLibTagFilters() { saved.libTagFilters = [] }

    function sourceName(extractor, url) {
        const e = (extractor || "").toLowerCase()
        const known = {
            youtube: "YouTube", soundcloud: "SoundCloud", bandcamp: "Bandcamp",
            vimeo: "Vimeo", twitch: "Twitch", dailymotion: "Dailymotion",
            twitter: "X", tiktok: "TikTok", instagram: "Instagram",
            facebook: "Facebook", reddit: "Reddit", mixcloud: "Mixcloud",
            bilibili: "Bilibili", aparat: "Aparat", spotify: "Spotify"
        }
        if (e === "" || e === "generic") {
            const m = (url || "").match(/^https?:\/\/(?:www\.)?([^\/:]+)/)
            return m ? m[1] : "Other"
        }
        for (const k in known)
            if (e.indexOf(k) === 0)
                return known[k]
        return extractor.replace(/([a-z])([A-Z])/g, "$1 $2")
    }

    function dayLabel(ms) {
        const d = new Date(ms)
        const now = new Date()
        const a = new Date(d.getFullYear(), d.getMonth(), d.getDate()).getTime()
        const b = new Date(now.getFullYear(), now.getMonth(), now.getDate()).getTime()
        const diff = Math.round((b - a) / 86400000)
        if (diff === 0) return "Today"
        if (diff === 1) return "Yesterday"
        return Qt.formatDateTime(d, d.getFullYear() === now.getFullYear()
            ? "dddd, d MMM" : "d MMM yyyy")
    }

    function fmtTime(seconds) {
        const s = Math.max(0, Math.floor(seconds || 0))
        const h = Math.floor(s / 3600)
        const m = Math.floor((s % 3600) / 60)
        const r = s % 60
        const mm = h > 0 && m < 10 ? "0" + m : m
        return (h > 0 ? h + ":" : "") + mm + ":" + (r < 10 ? "0" + r : r)
    }

    function fmtSize(bytes) {
        if (bytes >= 1073741824) return (bytes / 1073741824).toFixed(1) + " GB"
        if (bytes >= 1048576) return (bytes / 1048576).toFixed(1) + " MB"
        return Math.max(1, Math.round(bytes / 1024)) + " KB"
    }

    function scanCommand() {
        const exts = root.audioExts.concat(root.videoExts, root.imageExts, root.subExts)
        // The default folder is scanned whole. In a chosen folder only Audio
        // and Video are, so picking ~/Music does not list all your music.
        const roots = [root.defaultDownloadDir]
        saved.usedDirs.forEach(d => roots.push(d + "/Audio", d + "/Video"))
        const c = ["find"].concat(roots, ["-name", ".partial", "-prune", "-o",
            "-type", "f", "("])
        exts.forEach((e, i) => {
            if (i > 0) c.push("-o")
            c.push("-iname", "*." + e)
        })
        c.push(")", "-printf", "%T@\\t%s\\t%p\\n")
        return c
    }

    function refreshLibrary() {
        if (scan.running) {
            scan.again = true
            return
        }
        scan.command = root.scanCommand()
        scan.running = true
    }

    function parseScan(text) {
        const meta = saved.meta || {}
        const marks = saved.chapters || {}
        const out = []
        const seen = {}     // folders can be nested in one another
        const pictures = {} // path without extension -> thumbnail
        const byStem = {}   // path without extension -> files of that name
        const subFiles = []

        text.split("\n").forEach(line => {
            if (line === "")
                return
            const a = line.indexOf("\t")
            const b = line.indexOf("\t", a + 1)
            if (a < 0 || b < 0)
                return

            const path = line.slice(b + 1)
            if (seen[path])
                return
            seen[path] = true
            const file = path.slice(path.lastIndexOf("/") + 1)
            const dot = file.lastIndexOf(".")
            const ext = (dot >= 0 ? file.slice(dot + 1) : "").toLowerCase()
            const base = dot >= 0 ? file.slice(0, dot) : file
            const stem = dot >= 0 ? path.slice(0, path.length - ext.length - 1) : path

            // Pictures and subtitles belong to the media file of the same name
            const pic = root.imageExts.indexOf(ext)
            if (pic >= 0) {
                const have = pictures[stem]
                if (!have || pic < root.imageExts.indexOf(have.slice(have.lastIndexOf(".") + 1).toLowerCase()))
                    pictures[stem] = path
                return
            }
            if (root.subExts.indexOf(ext) >= 0) {
                subFiles.push(path)
                return
            }

            const m = meta[path]

            let title = base, artist = ""
            if (!m) {
                const sp = base.match(/^(.+?) - (.+)$/)
                if (sp) {
                    artist = sp[1] === "Unknown" ? "" : sp[1]
                    title = sp[2]
                }
            }

            const item = {
                path: path,
                ext: ext,
                kind: root.videoExts.indexOf(ext) >= 0 ? "video" : "audio",
                time: parseFloat(line.slice(0, a)) * 1000,
                size: parseInt(line.slice(a + 1, b)),
                title: m && m.title ? m.title : title,
                artist: m ? (m.artist || "") : artist,
                album: m ? (m.album || "") : "",
                genre: m ? (m.genre || "") : "",
                year: m ? (m.year || "") : "",
                source: m && m.source ? m.source : "Other",
                duration: m ? (m.duration || 0) : 0,
                chapters: marks[path] || [],
                thumb: pictures[stem] || root.embeddedCoverPaths[path] || "",
                subs: []
            }

            // One normalized string per file; searching only scans this.
            item.search = root.normalize([
                item.title, item.artist, item.album, item.genre, item.year,
                item.source, item.ext, item.kind, base,
                m ? (m.rawTitle || "") : "",
                m ? root.asText(m.tags) : "",
                m ? root.asText(m.categories) : "",
                m ? (m.uploader || "") : "",
                m ? (m.language || "") : "",
                m ? (m.uploadDate || "") : "",
                m ? (m.description || "") : "",
                item.chapters.map(c => c.title).join(" ")
            ].join(" "))

            if (!byStem[stem])
                byStem[stem] = []
            byStem[stem].push(item)
            out.push(item)
        })

        for (const stem in byStem)
            byStem[stem].forEach(it => {
                it.thumb = pictures[stem] || root.embeddedCoverPaths[it.path] || ""
            })

        // "<name>.srt" has no language, "<name>.en.srt" has one
        subFiles.forEach(path => {
            const noExt = path.slice(0, path.lastIndexOf("."))
            const cut = noExt.lastIndexOf(".")
            const names = [noExt]
            if (cut > noExt.lastIndexOf("/"))
                names.push(noExt.slice(0, cut))
            for (let i = 0; i < names.length; i++) {
                const items = byStem[names[i]]
                const t = items ? Subs.trackFromPath(names[i], path) : null
                if (t) {
                    items.forEach(it => it.subs.push(t))
                    break
                }
            }
        })
        const prefs = root.prefLangs()
        out.forEach(it => { it.subs = Subs.sortTracks(Subs.unique(it.subs), prefs) })

        root.libItems = out
        root.queueEmbeddedTagScan(out)
    }

    // Lower case, no accents or Arabic diacritics, Arabic letters mapped to
    // their Persian forms, so "\u0643\u062a\u0627\u0628" finds "\u06a9\u062a\u0627\u0628".
    function normalize(text) {
        let t = String(text || "").toLowerCase()
        if (typeof t.normalize === "function")
            t = t.normalize("NFD").replace(/[\u0300-\u036f]/g, "")
        return t
            .replace(/[\u064B-\u065F\u0670\u0640]/g, "")
            .replace(/\u064A|\u0649/g, "\u06CC")
            .replace(/\u0643/g, "\u06A9")
            .replace(/\u200C/g, " ")
    }

    function buildLibrary(items, kind, query, sort, desc, group, fileTags, selectedTags) {
        // Per-file playlists are read from metadata embedded in each media
        // container. fileTags is only the in-memory cache of those values.
        const tagsByPath = fileTags || {}
        const prepared = items.map(it => {
            const cached = tagsByPath[it.path]
            const assigned = Array.isArray(cached) ? cached.slice()
                : Array.isArray(it.customTags) ? it.customTags.slice() : []
            const thumb = it.thumb || root.embeddedCoverPaths[it.path] || ""
            return Object.assign({}, it, {
                thumb: thumb,
                customTags: assigned,
                search: root.normalize((it.search || "") + " " + assigned.join(" "))
            })
        })
        const words = root.normalize(query).split(/\s+/).filter(w => w !== "")
        const tagFilters = Array.isArray(selectedTags) ? selectedTags : []
        const list = prepared.filter(it =>
            (kind === "all" || it.kind === kind)
            && words.every(w => it.search.indexOf(w) >= 0)
            && tagFilters.every(tag => it.customTags.indexOf(tag) >= 0))

        const dir = desc ? -1 : 1
        const key = it => sort === "name" ? it.title.toLowerCase()
            : sort === "size" ? it.size
            : sort === "length" ? it.duration
            : it.time
        list.sort((a, b) => {
            const x = key(a), y = key(b)
            return (x < y ? -1 : x > y ? 1 : 0) * dir
        })

        if (group === "none")
            return { rows: list.map(it => ({ header: false, item: it })), count: list.length }

        const name = it => group === "source" ? it.source
            : group === "artist" ? (it.artist || "Unknown artist")
            : group === "album" ? (it.album || "No album")
            : group === "genre" ? (it.genre || "No genre")
            : group === "year" ? (it.year || "Unknown year")
            : group === "format" ? it.ext.toUpperCase()
            : root.dayLabel(it.time)

        const buckets = {}
        const order = []
        list.forEach(it => {
            const k = name(it)
            if (!(k in buckets)) {
                buckets[k] = []
                order.push(k)
            }
            buckets[k].push(it)
        })

        if (group === "date") {
            const newest = k => Math.max.apply(null, buckets[k].map(i => i.time))
            order.sort((a, b) => (newest(a) - newest(b)) * dir)
        } else if (group === "year") {
            order.sort((a, b) => (a < b ? -1 : a > b ? 1 : 0) * dir)
        } else {
            order.sort((a, b) => a.toLowerCase() < b.toLowerCase() ? -1 : 1)
        }

        const rows = []
        order.forEach(k => {
            rows.push({ header: true, label: k, count: buckets[k].length })
            buckets[k].forEach(it => rows.push({ header: false, item: it }))
        })
        return { rows: rows, count: list.length }
    }

    // A tagged file defines its playlist: include every other library file
    // of the same media kind that shares at least one of its custom tags.
    // An untagged file plays on its own; unrelated media is never auto-queued.
    function libraryItemsWithSharedTag(item) {
        if (!item || !item.path)
            return []
        const assignedTags = root.fileTagsFor(item.path)
        if (assignedTags.length === 0)
            return [item]
        // If the user opened a specific tag playlist, follow that playlist
        // only. Otherwise include media sharing any tag assigned to the song.
        const activeTag = root.libTagFilters.length === 1
            && assignedTags.indexOf(root.libTagFilters[0]) >= 0
            ? root.libTagFilters[0] : ""
        const tags = activeTag !== "" ? [activeTag] : assignedTags
        const wanted = new Set(tags)
        const matching = root.libItems.filter(candidate => candidate
            && candidate.kind === item.kind
            && root.fileTagsFor(candidate.path).some(tag => wanted.has(tag)))
        if (!matching.some(candidate => candidate.path === item.path))
            matching.push(item)

        // Keep the same sort the user chose in the library, but do not inherit
        // search/group filters: a playlist tag always includes all its files.
        const key = candidate => root.libSort === "name" ? String(candidate.title || "").toLowerCase()
            : root.libSort === "size" ? Number(candidate.size || 0)
            : root.libSort === "length" ? Number(candidate.duration || 0)
            : Number(candidate.time || 0)
        const direction = root.libDesc ? -1 : 1
        matching.sort((a, b) => {
            const x = key(a), y = key(b)
            return (x < y ? -1 : x > y ? 1 : 0) * direction
        })
        // The clicked song is always first/current; all other matching-tag
        // songs follow it in the chosen library sort order.
        const selected = matching.find(candidate => candidate.path === item.path) || item
        return [selected].concat(matching.filter(candidate => candidate.path !== item.path))
    }

    function libraryTagsReady() {
        return root.pendingTagScanPaths.length === 0
            && !embeddedTagScan.running
            && !metadataWriter.running
            && root.metadataQueue.length === 0
    }

    // The selected song can start immediately while embedded tags are still
    // being scanned. Once the scan is complete, append only its matching-tag
    // siblings, provided the user has not replaced the queue in the meantime.
    function finishPendingTaggedQueue() {
        const pending = root.pendingTaggedQueue
        if (!pending || !root.libraryTagsReady())
            return
        root.pendingTaggedQueue = null
        if (pending.generation !== root.queueGeneration)
            return
        const seed = root.libItems.find(candidate => candidate.path === pending.path)
        if (!seed || root.queueIndex < 0)
            return
        const group = root.libraryItemsWithSharedTag(seed)
        root.appendQueueItems(group.filter(candidate => candidate.path !== seed.path))
    }

    // `start` (seconds) is where in the file to begin, for a chapter.
    function playLibraryItem(it, start) {
        if (!it || !it.path)
            return
        if (!root.libraryTagsReady()) {
            root.playItems([it], 0, start)
            root.pendingTaggedQueue = {
                path: it.path,
                generation: root.queueGeneration
            }
            return
        }
        const items = root.libraryItemsWithSharedTag(it)
        root.playItems(items, 0, start)
    }

    Process {
        id: metadataWriter

        property var currentTask: null

        stdout: StdioCollector { }
        stderr: StdioCollector { id: metadataWriterStderr }

        onExited: (code, status) => root.metadataTaskFinished(code)
    }

    Process {
        id: embeddedTagScan

        property var pathsInFlight: []

        stdout: StdioCollector {
            onStreamFinished: root.applyEmbeddedTagScan(text, embeddedTagScan.pathsInFlight)
        }

        onExited: {
            if (root.metadataQueue.length > 0)
                Qt.callLater(() => root.pumpMetadataQueue())
            else if (root.pendingTagScanPaths.length > 0)
                Qt.callLater(() => root.pumpEmbeddedTagScan())
            Qt.callLater(() => root.finishPendingTaggedQueue())
        }
    }

    Process {
        id: scan

        property bool again: false

        stdout: StdioCollector {
            onStreamFinished: root.parseScan(text)
        }

        onExited: {
            if (again) {
                again = false
                root.refreshLibrary()
            }
        }
    }

    // ---- removing a saved file -------------------------------------------
    property string removeError: ""

    // The media file goes to the trash (deleted if gio is not installed).
    // Legacy info/lyrics sidecars, thumbnails and subtitles are companions
    // from older versions; current lyrics and supported artwork live in-file.
    // companions, so they are deleted for good right away, whatever happens
    // to the trash. They are kept only while another media file with the
    // same name (a different format of the track) still uses them.
    function removeLibraryItem(it) {
        if (remover.running)
            return
        root.removeError = ""
        const stem = p => p.replace(/\.[^./]+$/, "")
        const base = stem(it.path)
        const shared = root.libItems.some(i => i.path !== it.path && stem(i.path) === base)
        remover.path = it.path
        remover.command = ["sh", "-c",
            "media=\"$1\"; base=\"$2\"; shared=\"$3\"; shift 3; "
            + "if [ -e \"$media\" ]; then "
            + "if command -v gio >/dev/null 2>&1; then gio trash -- \"$media\" || exit 1; "
            + "else rm -- \"$media\" || exit 1; fi; fi; "
            + "if [ \"$shared\" = 0 ]; then "
            + "rm -f -- \"$base.lrc\" \"$base.info.json\" \"$base.json\"; "
            + "for ext in jpg jpeg png webp srt vtt; do "
            + "f=\"$base.$ext\"; [ ! -f \"$f\" ] || rm -f -- \"$f\"; "
            + "for f in \"$base\".*.\"$ext\"; do "
            + "[ -f \"$f\" ] || continue; rm -f -- \"$f\"; done; "
            + "done; for f; do [ ! -f \"$f\" ] || rm -f -- \"$f\"; done; fi; exit 0",
            "sh", it.path, base, shared ? "1" : "0"].concat(shared ? []
                : (it.thumb ? [it.thumb] : []).concat((it.subs || []).map(t => t.path)))
        remover.running = true
    }

    function forgetFile(path) {
        const at = root.queue.findIndex(i => i.path === path)
        if (at >= 0) {
            const current = at === root.queueIndex
            const rest = root.queue.filter(i => i.path !== path)
            if (rest.length === 0 || (current && at >= rest.length)) {
                root.closeLocal()
            } else {
                const index = at < root.queueIndex ? root.queueIndex - 1 : root.queueIndex
                root.queue = rest
                root.queueIndex = index
                if (current)
                    root.playAt(index)
            }
        }

        const files = Object.assign({}, saved.files)
        for (const key in files)
            if (files[key] === path)
                delete files[key]
        saved.files = files

        const meta = Object.assign({}, saved.meta)
        delete meta[path]
        saved.meta = meta
        root.rememberChapters(path, [])

        root.libItems = root.libItems.filter(i => i.path !== path)

        const legacyTagMap = Object.assign({}, saved.fileTags || {})
        delete legacyTagMap[path]
        saved.fileTags = legacyTagMap
        const embeddedTags = Object.assign({}, root.embeddedTagCache)
        delete embeddedTags[path]
        root.embeddedTagCache = embeddedTags
        root.checkLocal()
    }

    Process {
        id: remover

        property string path: ""

        onExited: (code, status) => {
            if (code === 0)
                root.forgetFile(path)
            else
                root.removeError = "Could not remove the file"
        }
    }

    function openFolder() {
        Quickshell.execDetached(["sh", "-c", "mkdir -p -- \"$1\" && xdg-open \"$1\"",
            "sh", root.downloadDir])
    }
}
