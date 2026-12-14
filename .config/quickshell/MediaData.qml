pragma Singleton
import Quickshell
import Quickshell.Io
import Quickshell.Services.Mpris
import Quickshell.Services.Pipewire
import QtQuick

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
    readonly property string downloadDir: Quickshell.env("HOME") + "/Music/Quickshell"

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
        (p.trackTitle !== "" || p.isPlaying) && (!root.browsersOnly || root.isBrowser(p)))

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
        root.externalWasPlaying = root.player !== null && root.player.isPlaying
        root.externalNearEnd = false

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
    readonly property string artUrl: offline ? coverUrl
        : player ? (player.trackArtUrl || "") : ""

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

    // True while the popup is open: only then is the position polled.
    property bool tracking: false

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

    function toggle() {
        if (root.offline) {
            if (root.engine)
                root.engine.toggle()
            else if (mpvSocket.connected)
                root.sendMpv({ command: ["set_property", "pause", !root.mpvPaused] })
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
        if (root.offline)
            root.playAt(root.queueIndex + 1)
        else if (root.player && root.player.canGoNext)
            root.player.next()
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

    function togglePopupPinned() {
        saved.popupPinned = !saved.popupPinned
    }

    function setPopupOpacity(value) {
        saved.popupOpacity = Math.max(0, Math.min(100, Math.round(value)))
    }

    function adjustPopupOpacity(delta) {
        root.setPopupOpacity(root.popupOpacity + delta)
    }

    // ---- lyrics -----------------------------------------------------------
    property bool lyricsWanted: false
    readonly property bool lyricsAvailable: lyricState === "synced" || lyricState === "plain"

    // "idle" | "loading" | "synced" | "plain" | "instrumental" | "none"
    property string lyricState: "idle"
    property var lyricLines: []
    property string plainLyrics: ""
    property string syncedText: ""
    property string lyricsFor: ""

    readonly property string lyricsKey:
        trackKey + "|" + Math.round(length)

    // Local .lrc files saved by this widget carry [ti:]/[ar:] tags. If they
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

    function loadLyrics() {
        if (!root.hasPlayer || root.title === "" || root.videoOn) {
            root.lyricState = "idle"
            return
        }
        if (root.lyricsFor === root.lyricsKey && root.lyricState !== "idle"
                && root.lyricState !== "loading")
            return

        if (lyricsProc.running && lyricsProc.forKey === root.lyricsKey)
            return

        root.lyricState = "loading"
        root.lyricLines = []
        root.plainLyrics = ""
        root.lyricsFor = ""

        if (root.offline) {
            // Still reading for another track: onExited asks again
            if (lrcProc.running)
                return
            lrcProc.forKey = root.lyricsKey
            lrcProc.command = ["cat", root.localItem.path.replace(/\.[^./]+$/, "") + ".lrc"]
            lrcProc.running = true
            return
        }

        if (lyricsProc.running) {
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
        root.lyricsFor = ""
        if (root.lyricsWanted)
            lyricsDebounce.restart()
    }

    onLyricsWantedChanged: {
        if (root.lyricsWanted)
            lyricsDebounce.restart()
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

        stderr: StdioCollector {}
        stdout: StdioCollector {
            onStreamFinished: {
                if (lrcProc.forKey !== root.lyricsKey)
                    return
                if (text.trim() !== "" && root.lyricFileMatchesTrack(text))
                    root.applyLyrics(JSON.stringify(/\[\d+:\d+/.test(text)
                        ? { syncedLyrics: text } : { plainLyrics: text }), lrcProc.forKey)
                else if (!lyricsProc.running)
                    lyricsProc.launch()
                else {
                    lyricsProc.restartWanted = true
                    lyricsProc.running = false
                }
            }
        }

        onExited: {
            if (forKey !== root.lyricsKey)
                lyricsDebounce.restart()
        }
    }

    Process {
        id: lyricsProc

        property bool restartWanted: false
        property string forKey: ""

        function launch() {
            forKey = root.lyricsKey
            command = [
                "bash", Quickshell.shellPath("scripts/lyrics.sh"),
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
    property string dlError: ""
    property string dlFile: ""

    // Saved files by track, remembered across restarts.
    property string localFile: ""

    // Chosen in the download sheet, remembered across restarts.
    readonly property string dlKind: saved.kind
    readonly property string dlFormat: saved.kind === "video" ? saved.videoFormat : saved.audioFormat
    readonly property string dlQuality: saved.videoQuality
    readonly property bool useCookies: saved.cookies

    function setKind(k) { saved.kind = k }
    function setFormat(f) {
        if (saved.kind === "video")
            saved.videoFormat = f
        else
            saved.audioFormat = f
    }
    function setQuality(q) { saved.videoQuality = q }
    function setCookies(on) { saved.cookies = on }

    // Browser name yt-dlp understands, for --cookies-from-browser.
    function cookieBrowser() {
        if (!root.player || !root.useCookies)
            return ""
        const id = ((root.player.dbusName || "") + " " + (root.player.desktopEntry || "")).toLowerCase()
        const known = ["firefox", "chromium", "chrome", "brave", "vivaldi", "opera", "edge", "zen"]
        for (let i = 0; i < known.length; i++)
            if (id.indexOf(known[i]) >= 0)
                return known[i] === "edge" ? "edge" : known[i]
        return ""
    }

    function pageUrl() {
        const md = root.player ? root.player.metadata : null
        const u = md ? String(md["xesam:url"] || "") : ""
        return /^https?:\/\//.test(u) ? u : ""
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
            return "Waiting to start"
        if (job.state === "paused")
            return "Paused at " + pct
        if (job.state === "cancelled")
            return job.percent > 0 ? "Cancelled at " + pct + ", can resume" : "Cancelled"
        if (job.state === "error")
            return job.error || "Download failed"

        if (root.dlPhase !== "")
            return root.dlPhase
        const parts = [pct]
        if (root.dlTotal > 0)
            parts.push(root.fmtSize(root.dlDone) + " of " + root.fmtSize(root.dlTotal))
        if (root.dlSpeed > 0)
            parts.push(root.fmtSize(root.dlSpeed) + "/s")
        if (root.dlEta > 0)
            parts.push(root.fmtTime(root.dlEta) + " left")
        return parts.join("  \u00b7  ")
    }

    function download() {
        if (root.optionsId === "")
            return

        const id = root.optionsId
        const fresh = {
            url: root.pageUrl(), query: (root.artist + " " + root.title).trim(),
            browser: root.cookieBrowser()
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
            id: id, key: root.trackKey, title: root.title, artist: root.artist,
            album: root.album, kind: root.dlKind, format: root.dlFormat,
            quality: root.dlQuality, state: "queued", percent: 0, error: "",
            lyrics: lyricsReady ? (root.syncedText || root.plainLyrics) : ""
        })])
        root.startNext()
    }

    // Lyrics often arrive after the download has started.
    function keepLyrics(forKey) {
        const text = root.syncedText || root.plainLyrics
        if (text === "")
            return
        root.jobs.filter(j => forKey.indexOf(j.key + "|") === 0 && !j.lyrics)
            .forEach(j => root.updateJob(j.id, { lyrics: text }))
    }

    function resumeJob(id) {
        const job = root.findJob(id)
        if (!job || job.state === "running" || job.state === "queued")
            return
        root.updateJob(id, { state: "queued", error: "" })
        root.startNext()
    }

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
        saved.jobs = root.jobs.filter(j => j.id !== id)
        if (id === root.activeId)
            dlProc.running = false     // deleted once it has stopped
        else
            root.deletePartial(id)
    }

    function deletePartial(id) {
        if (!/^[0-9a-f]{32}$/.test(id))
            return
        Quickshell.execDetached(["rm", "-rf", "--", root.downloadDir + "/.partial/" + id])
    }

    function startNext() {
        if (root.activeId !== "")
            return
        const job = root.jobs.find(j => j.state === "queued")
        if (!job)
            return

        root.activeId = job.id
        root.dlPercent = job.percent
        root.dlDone = 0
        root.dlTotal = 0
        root.dlSpeed = 0
        root.dlEta = 0
        root.dlPhase = "Looking it up"
        root.dlError = ""
        root.dlFile = ""
        root.dlInfo = ({})
        root.updateJob(job.id, { state: "running" })

        dlProc.command = [
            "bash", Quickshell.shellPath("scripts/download.sh"),
            job.url, job.query, root.downloadDir, job.kind, job.format,
            job.quality, job.browser, job.id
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

    function onDownloadLine(line) {
        if (line.indexOf("QSPROG|") === 0) {
            const f = line.split("|")
            const num = v => parseFloat(v) || 0
            root.dlDone = num(f[1])
            root.dlTotal = num(f[2]) || num(f[3])
            root.dlSpeed = num(f[4])
            root.dlEta = num(f[5])
            root.dlPhase = ""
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

        if (/^\[(Merger|ExtractAudio|VideoRemuxer|Metadata|EmbedThumbnail|ThumbnailsConvertor|Fixup)/.test(line))
            root.dlPhase = "Converting"
    }

    function finishJob(job, file) {
        root.rememberFile(job.key, file)
        root.rememberMeta(file, root.buildMeta(job))
        root.saveLyricsNextTo(file, job.lyrics, job.title, job.artist)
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
                const line = data.trim()
                if (line !== "")
                    root.dlError = line.replace(/^ERROR:\s*/, "")
            }
        }

        onExited: (code, status) => {
            const id = root.activeId
            const job = root.findJob(id)

            if (!job)
                root.deletePartial(id)
            else if (code === 0 && root.dlFile !== "")
                root.finishJob(job, root.dlFile)
            else if (job.state === "running")
                root.updateJob(id, {
                    state: "error", percent: root.dlPercent,
                    error: code === 127 ? "Install yt-dlp and ffmpeg"
                        : root.dlError || "Download failed"
                })
            // paused, cancelled or queued again: already recorded

            root.activeId = ""
            Qt.callLater(root.startNext)
        }
    }

    function saveLyricsNextTo(file, text, title, artist) {
        if (!text)
            return
        const lrc = file.replace(/\.[^./]+$/, "") + ".lrc"
        // Standard LRC tags identify the track, so a file that later ends up
        // next to the wrong media can be recognised and ignored.
        const head = "[ti:" + String(title || "") + "]\n[ar:" + String(artist || "") + "]\n"
        Quickshell.execDetached(["sh", "-c", "printf '%s\\n' \"$1\" > \"$2\"",
            "sh", head + text, lrc])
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
            property string kind: "audio"
            property string audioFormat: "mp3"
            property string videoFormat: "mp4"
            property string videoQuality: "best"
            property bool cookies: false
            property var meta: ({})
            property var jobs: []
            property string libKind: "all"
            property string libGroup: "date"
            property string libSort: "time"
            property bool libDesc: true
            property bool popupPinned: false
            property int popupOpacity: 100
        }
    }

    function asText(v) {
        if (v === undefined || v === null)
            return ""
        return Array.isArray(v) ? v.join(", ") : String(v)
    }

    // Everything worth searching, from yt-dlp and from the player. The
    // complete record is also kept on disk as "<name>.info.json".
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

    onTrackKeyChanged: root.checkLocal()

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
    readonly property var localItem: queueIndex >= 0 && queueIndex < queue.length
        ? queue[queueIndex] : null
    readonly property bool offline: localItem !== null
    readonly property bool videoOn: localItem !== null && localItem.kind === "video"
    // Video drawn inside the popup by the Qt engine. Without QtMultimedia
    // (or after a codec failure) mpv opens its own window instead.
    readonly property bool embeddedVideo: videoOn && engine !== null

    // mpv fallback state, read from its JSON IPC socket. Keeping the state
    // here means the popup controls still work when mpv is the player.
    readonly property string mpvSocketPath:
        (Quickshell.env("XDG_RUNTIME_DIR") || "/tmp") + "/quickshell-mpv.sock"
    property bool mpvPaused: false
    property bool mpvSeekable: false
    property real mpvPosition: 0
    property real mpvDuration: 0
    property bool mpvEof: false
    property int mpvConnectTries: 0

    // The surface that draws the frames: set by whichever popup is open.
    property var videoSurface: null

    // True while anything saved is playing, here or in mpv
    readonly property bool localPlaying: offline || mpvProc.running

    // Embedded cover of the saved audio file being played
    property string coverUrl: ""

    function fileUrl(path) {
        return "file://" + path.split("/").map(encodeURIComponent).join("/")
    }

    function loadCover() {
        root.coverUrl = ""
        const item = root.localItem
        // Still busy with the previous file: onExited calls this again
        if (!item || item.kind === "video" || coverProc.running)
            return
        coverProc.source = item.path
        coverProc.target = Quickshell.cachePath("cover-" + Qt.md5(item.path) + ".jpg")
        coverProc.command = ["sh", "-c",
            "[ -s \"$2\" ] || { mkdir -p \"$(dirname \"$2\")\" && "
            + "ffmpeg -v quiet -y -i \"$1\" -an -frames:v 1 \"$2\"; }; [ -s \"$2\" ]",
            "sh", item.path, coverProc.target]
        coverProc.running = true
    }

    onLocalItemChanged: root.loadCover()

    Process {
        id: coverProc

        property string source: ""
        property string target: ""

        onExited: code => {
            if (!root.localItem || root.localItem.path !== source)
                Qt.callLater(root.loadCover)
            else if (code === 0)
                root.coverUrl = root.fileUrl(target)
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
    function playInMpv(path, video) {
        if (!path)
            return

        const script = "sock=\"$1\"; flag=\"$2\"; file=\"$3\"; rm -f \"$sock\"; "
            + "if command -v mpv >/dev/null 2>&1; then "
            + "exec mpv $flag --input-ipc-server=\"$sock\" --no-terminal "
            + "--script-opts=autoload-disabled=yes "
            + "--no-resume-playback --no-save-position-on-quit --keep-open=yes -- \"$file\"; "
            + "else exec xdg-open \"$file\"; fi"
        const cmd = ["bash", "-c", script, "bash", root.mpvSocketPath,
            video ? "" : "--no-video", path]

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

        const c = Qt.createComponent(Qt.resolvedUrl("widgets/VideoEngine.qml"))
        const o = c.status === Component.Ready ? c.createObject(root) : null
        if (!o) {
            root.engineMissing = true
            root.engineError = c.errorString()
            return false
        }
        root.engine = o
        return true
    }

    // items: [{ path, kind, title, artist, album }]
    function playItems(items, index) {
        if (!items || items.length === 0)
            return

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

        root.playAt(index)
    }

    function playAt(i) {
        if (i < 0 || i >= root.queue.length) {
            root.closeLocal()
            return
        }

        const item = root.queue[i]
        root.queueIndex = i
        root.mpvEof = false
        root.mpvPaused = false
        root.mpvSeekable = false
        root.mpvPosition = 0
        root.mpvDuration = 0

        if (root.engine) {
            root.engine.open(item.path)
            return
        }
        root.playInMpv(item.path, item.kind === "video")
    }

    function closeLocal() {
        mpvProc.pending = null
        if (mpvSocket.connected)
            mpvSocket.connected = false
        if (mpvProc.running)
            mpvProc.running = false
        if (root.engine)
            root.engine.stop()
        if (root.queueIndex >= 0 || root.queue.length > 0) {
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
        root.playAt(root.queueIndex + 1)
    }

    function playbackFailed(message) {
        if (!root.offline)
            return
        // Codec or backend problem: keep the queue and let mpv take over.
        const items = root.queue.slice()
        const at = root.queueIndex
        root.engineError = message
        root.engineMissing = true
        const bad = root.engine
        root.engine = null
        if (bad)
            bad.destroy()
        root.queue = items
        root.queueIndex = at
        root.playAt(at)
    }

    // The copy of the track being shown
    function playLocal() {
        if (root.localFile === "")
            return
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

    readonly property var audioExts: ["mp3", "m4a", "opus", "flac", "wav", "ogg", "aac"]
    readonly property var videoExts: ["mp4", "mkv", "webm", "mov", "avi"]

    readonly property var library: root.buildLibrary(root.libItems, saved.libKind,
        root.libQuery, saved.libSort, saved.libDesc, saved.libGroup)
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
        const exts = root.audioExts.concat(root.videoExts)
        const c = ["find", root.downloadDir, "-name", ".partial", "-prune", "-o",
            "-type", "f", "("]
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
        const out = []

        text.split("\n").forEach(line => {
            if (line === "")
                return
            const a = line.indexOf("\t")
            const b = line.indexOf("\t", a + 1)
            if (a < 0 || b < 0)
                return

            const path = line.slice(b + 1)
            const file = path.slice(path.lastIndexOf("/") + 1)
            const dot = file.lastIndexOf(".")
            const ext = (dot >= 0 ? file.slice(dot + 1) : "").toLowerCase()
            const base = dot >= 0 ? file.slice(0, dot) : file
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
                duration: m ? (m.duration || 0) : 0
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
                m ? (m.description || "") : ""
            ].join(" "))

            out.push(item)
        })

        root.libItems = out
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

    function buildLibrary(items, kind, query, sort, desc, group) {
        // Every word must match somewhere in the file's metadata.
        const words = root.normalize(query).split(/\s+/).filter(w => w !== "")
        const list = items.filter(it =>
            (kind === "all" || it.kind === kind)
            && words.every(w => it.search.indexOf(w) >= 0))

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

    // Play one file, queueing the other files of the same kind that are
    // currently shown, in the order shown.
    function playLibraryItem(it) {
        const items = root.libraryRows
            .filter(r => !r.header && r.item.kind === it.kind)
            .map(r => r.item)
        root.playItems(items, Math.max(0, items.findIndex(i => i.path === it.path)))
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

    function openFolder() {
        Quickshell.execDetached(["xdg-open", root.downloadDir])
    }
}
