pragma Singleton
import Quickshell
import Quickshell.Io
import QtQuick
import QtMultimedia
import "Dictation.js" as D

// The dictation trainer's state and player, shared by every bar (port of
// dictation-web/src/App.tsx). The card only draws it.
Singleton {
    id: root

    readonly property var actions: ["Open files", "Play or pause", "Replay", "Replay slowly", "Hint",
        "Say the word", "Reveal word", "Next", "Previous", "Jump to sentence", "Define word",
        "Save word", "Saved words", "Settings"]
    readonly property var defaultKeys: ({ "Open files": "Ctrl+O", "Play or pause": "Ctrl+Space",
        "Replay": "Alt+R", "Replay slowly": "Alt+S", "Hint": "Alt+H", "Say the word": "Alt+W",
        "Reveal word": "Alt+Return", "Next": "Alt+Right", "Previous": "Alt+Left",
        "Jump to sentence": "Alt+G", "Define word": "Alt+D", "Save word": "Alt+M",
        "Saved words": "Alt+L", "Settings": "Alt+P" })
    readonly property string initialHint: "Open a video or audio file together with its .srt or .vtt file."

    // ---- saved between sessions ----
    property string tab: "cards"
    property var customKeys: ({})
    readonly property var keys: Object.assign({}, defaultKeys, customKeys)
    property int count: 1
    property bool manual: false
    property var saved: []
    property var progress: null
    property real volume: 0.8
    property bool muted: false
    property bool stored: false

    // ---- session ----
    property string mediaPath: ""
    property string subsPath: ""
    property string mediaName: ""
    property double mediaSize: 0
    property var cues: []
    property int first: 0
    property var marks: null        // null: waiting for typing (manual mode)
    property string answer: ""
    property string hint: initialHint
    property int level: 0
    property string panel: ""       // "", words, settings, define, jump, setup, voices
    // { word, phonetic, state: "loading" | "ok" | "error", meanings: [] }
    property var definition: ({ word: "", phonetic: "", state: "loading", meanings: [] })
    property int lookup: 0
    readonly property bool picking: picker.running || subPicker.running
    // Asking for subtitles: "", "checking", "embedded", "extracting" or "file".
    property string subPrompt: ""
    property var tracks: []
    property string probed: ""
    property string extractFor: ""
    property string extractTo: ""
    property var surface: null      // the VideoOutput of the open card
    property bool shownOnScreen: false

    property var loadedCues: null
    property var jumpRequest: null
    property var pendingSeek: null
    property double rangeStart: 0
    property double rangeEnd: Infinity
    property string lastWord: ""

    readonly property bool practising: !!marks
    readonly property var words: practising ? D.wordsOf(cues.slice(first, first + count)) : []
    readonly property int current: marks ? marks.indexOf(0) : -1
    readonly property string target: current >= 0 && current < words.length ? words[current] : ""
    readonly property bool done: !!marks && current < 0
    readonly property bool hasMedia: mediaPath !== ""
    readonly property bool ready: hasMedia && cues.length > 0
    readonly property var resumable: !hasMedia && D.isProgress(progress) ? progress : null
    readonly property bool audioOnly: hasMedia && mediaReady && !player.hasVideo
    readonly property bool playing: player.playbackState === MediaPlayer.PlayingState
    readonly property bool mediaReady: player.mediaStatus === MediaPlayer.LoadedMedia
        || player.mediaStatus === MediaPlayer.BufferedMedia
        || player.mediaStatus === MediaPlayer.BufferingMedia
        || player.mediaStatus === MediaPlayer.EndOfMedia

    // ---- storage ----
    FileView {
        id: store
        path: Quickshell.statePath("dictation.json")
        atomicWrites: true
        printErrors: false
        onLoaded: {
            try {
                const s = JSON.parse(text())
                root.tab = s.tab === "dictation" ? "dictation" : "cards"
                root.customKeys = s.keys || {}
                root.count = Math.max(1, Math.min(5, s.count || 1))
                root.manual = !!s.manual
                root.saved = s.words || []
                root.progress = s.progress || null
                root.volume = typeof s.volume === "number" ? Math.max(0, Math.min(1, s.volume)) : 0.8
                root.muted = !!s.muted
            } catch (e) {
                console.warn("dictation: ignoring unreadable state", e)
            }
            root.stored = true
        }
        onLoadFailed: root.stored = true
    }
    function persist() {
        if (stored)
            saveTimer.restart()
    }
    Timer {
        id: saveTimer
        interval: 300
        onTriggered: store.setText(JSON.stringify({ tab: root.tab, keys: root.customKeys,
            count: root.count, manual: root.manual, words: root.saved, progress: root.progress,
            volume: root.volume, muted: root.muted }))
    }
    onTabChanged: persist()
    onCustomKeysChanged: persist()
    onSavedChanged: persist()
    onProgressChanged: persist()
    onVolumeChanged: persist()
    onMutedChanged: persist()
    onCountChanged: { persist(); if (ready) begin() }
    onManualChanged: { persist(); if (ready) begin() }
    onFirstChanged: remember()
    onMarksChanged: remember()

    function remember() {
        if (!ready || loadedCues !== cues)
            return
        progress = { file: { name: mediaName, size: mediaSize }, path: mediaPath, subs: subsPath,
            sig: D.cueSig(cues), total: cues.length, first: first, marks: marks ? marks.slice() : null,
            lastWord: lastWord, time: released ? releasedAt : Math.max(0, player.position / 1000), updated: Date.now() }
    }

    // ---- player ----
    MediaPlayer {
        id: player
        audioOutput: AudioOutput {
            volume: root.volume
            muted: root.muted
        }
        videoOutput: root.surface
        onMediaStatusChanged: {
            if (root.mediaReady)
                activeSubtitleTrack = -1
            root.applySeek()
        }
        onErrorOccurred: (error, errorString) => root.hint = "Could not play this file: " + errorString
    }
    function applySeek() {
        if (!pendingSeek || !mediaReady)
            return
        const s = pendingSeek
        pendingSeek = null
        player.position = Math.round(s.at * 1000)
        if (s.play && shownOnScreen)
            player.play()
        else
            player.pause()
    }
    function seek(at, andPlay) {
        pendingSeek = { at: at, play: andPlay }
        applySeek()
    }
    readonly property real position: player.position / 1000
    readonly property real duration: Math.max(0, player.duration / 1000)
    readonly property bool seekable: hasMedia && mediaReady && player.seekable

    function setVolume(v) {
        volume = Math.max(0, Math.min(1, v))
        muted = false
    }
    // Seek anywhere in the file. Leaving the practised sentence moves the
    // dictation to the one that was landed in; playing or paused stays as is.
    function seekTo(sec) {
        if (!seekable)
            return
        advance.stop()
        pendingSeek = null
        if (ready && marks && sec >= rangeStart && sec < rangeEnd) {
            player.position = Math.round(sec * 1000)
            if (done)
                advance.restart()
        } else {
            let i = cues.findIndex(c => c.end > sec)
            if (i < 0)
                i = cues.length - 1
            if (ready && marks && !manual) {
                prepare(i, Infinity)
                answer = ""
                const at = sec >= rangeStart && sec < rangeEnd ? sec : rangeStart
                player.position = Math.round(at * 1000)
            } else {
                player.position = Math.round(sec * 1000)
                if (ready) {
                    // Manual mode goes back to listening until you type again.
                    if (marks) {
                        marks = null
                        answer = ""
                        hint = "Press play, then start typing to pause."
                    }
                    first = i
                }
            }
        }
        remember()
    }
    function play(rate) {
        player.playbackRate = rate || 1
        seek(rangeStart, true)
    }
    // Pause at the end of the sentence being practised.
    Timer {
        interval: 20
        repeat: true
        running: root.playing && root.marks !== null
        onTriggered: if (player.position / 1000 >= root.rangeEnd) player.pause()
    }
    Timer {
        id: advance
        interval: 1400
        onTriggered: {
            if (root.manual) {
                root.marks = null
                player.playbackRate = 1
                player.play()
            } else if (root.first + root.count < root.cues.length) {
                root.load(root.first + root.count)
            } else {
                root.hint = "You finished the whole file."
            }
        }
    }

    // ---- closing the file ----
    // Unload the video (frees the decoder and its buffers) and forget it, so
    // "Continue where you left off" doesn't offer it again. Saved words stay.
    function closeMedia() {
        const path = mediaPath || (resumable && resumable.path) || ""
        advance.stop()
        opening = null
        sizer.running = false
        prober.running = false
        extractor.running = false
        jumpRequest = null
        pendingSeek = null
        loadedCues = null   // first, so nothing below saves the position again
        player.stop()
        player.source = ""
        release.stop()
        released = false
        player.playbackRate = 1
        marks = null
        cues = []
        first = 0
        level = 0
        answer = ""
        lastWord = ""
        rangeStart = 0
        rangeEnd = Infinity
        mediaPath = ""
        subsPath = ""
        mediaName = ""
        mediaSize = 0
        tracks = []
        subPrompt = ""
        probed = ""
        panel = ""
        progress = null
        hint = initialHint
        if (path)
            removeExtracted(path)
    }
    // Delete subtitle tracks pulled out of this video, except any that a saved
    // word still needs for "Practise". The video itself is never touched.
    function removeExtracted(path) {
        const prefix = Quickshell.statePath("dictation-subs/" + D.hash(path))
        Quickshell.execDetached(["sh", "-c",
            "p=$1; shift; for f in \"$p\"-*.srt; do for k; do [ \"$f\" = \"$k\" ] && continue 2; done;"
            + " rm -f -- \"$f\"; done", "sh", prefix].concat(saved.map(s => s.subs || "")))
    }

    // ---- memory while hidden ----
    // A paused player still holds the decoder and its frame buffers, so let
    // them go after a short while and reload at the same spot on reopening.
    property bool released: false
    property real releasedAt: 0
    function fileUrl(path) {
        return "file://" + path.split("/").map(encodeURIComponent).join("/")
    }
    Timer {
        id: release
        interval: 30000   // quick close and reopen stays instant
        onTriggered: {
            if (root.shownOnScreen || !root.hasMedia)
                return
            root.releasedAt = root.pendingSeek ? root.pendingSeek.at : player.position / 1000
            root.released = true
            root.pendingSeek = null
            player.stop()
            player.source = ""
        }
    }
    function restore() {
        release.stop()
        if (!released)
            return
        released = false
        pendingSeek = { at: releasedAt, play: false }
        player.source = fileUrl(mediaPath)
    }

    // ---- the popup ----
    function opened() {
        shownOnScreen = true
        restore()
        if (done)
            advance.restart()
    }
    function closed() {
        shownOnScreen = false
        advance.stop()
        panel = ""
        if (pendingSeek)
            pendingSeek.play = false
        player.pause()
        remember()
        release.restart()
    }

    // ---- sentences ----
    function prepare(i, end, list) {
        list = list || cues
        advance.stop()
        const last = Math.min(i + count, list.length) - 1
        rangeStart = Math.max(0, list[i].start - 0.15)
        rangeEnd = Math.min(end, list[last].end + 0.15)
        first = i
        marks = D.wordsOf(list.slice(i, i + count)).map(() => 0)
        level = 0
        hint = ""
        // A line with nothing to type moves straight on.
        if (marks.length === 0 && shownOnScreen)
            advance.restart()
    }
    function load(i) {
        if (!ready)
            return
        prepare(Math.max(0, Math.min(i, cues.length - 1)), Infinity)
        answer = ""
        play()
    }
    function step(dir) {
        const at = first + dir
        if (ready && at >= 0 && at < cues.length)
            load(at)
    }
    function jumpTo(i) {
        panel = ""
        load(i)
    }

    // Start once media and subtitles are both there, or the mode changes.
    function begin() {
        const fresh = loadedCues !== cues
        const wanted = jumpRequest
        const found = wanted && wanted.file === mediaName ? cues.findIndex(c => c.start === wanted.start) : -1
        const p = fresh && found < 0 && D.isProgress(progress) ? progress : null
        const resume = p && p.file.name === mediaName && p.file.size === mediaSize
            && p.total === cues.length && p.sig === D.cueSig(cues) ? p : null
        const at = found >= 0 ? found : resume ? resume.first : fresh ? 0 : Math.min(first, cues.length - 1)
        advance.stop()
        jumpRequest = null
        answer = ""
        level = 0
        const where = "Resumed sentence " + (at + 1) + " of " + cues.length + "."
        const group = D.wordsOf(cues.slice(at, at + count))
        const marksOk = !!resume && Array.isArray(resume.marks) && resume.marks.length === group.length

        if (marksOk) {
            const m = resume.marks.slice()
            const t = resume.time
            const word = resume.lastWord || ""
            prepare(at, Infinity)
            loadedCues = cues
            lastWord = word
            marks = m
            const complete = m.indexOf(0) < 0
            hint = where + (manual && !complete ? " Press play to continue." : "")
            if (manual)
                seek(Math.max(rangeStart, Math.min(isFinite(t) ? t : rangeStart, rangeEnd)), false)
            else
                seek(rangeStart, !complete)
            if (complete)
                advance.restart()
        } else if (manual) {
            loadedCues = cues
            marks = null
            first = at
            seek(cues[at].start, false)
            hint = resume ? where + " Press play, then start typing to pause."
                          : "Press play, then start typing to pause."
        } else {
            prepare(at, Infinity)
            loadedCues = cues
            play()
            if (resume)
                hint = where
        }
        remember()
    }

    // ---- answering ----
    function solve(state) {
        lastWord = target
        const at = current, size = words.length
        marks = marks.map((v, i) => i === at ? state : v)
        answer = ""
        level = 0
        hint = at === size - 1 ? "Sentence complete" : ""
        if (done && shownOnScreen)
            advance.restart()
    }
    function submit(value) {
        if (!value.trim() || !target)
            return
        const result = D.check(value, target)
        if (result.ok) {
            solve(1)
        } else {
            answer = value.trim()
            hint = result.msg
        }
    }
    function type(value) {
        if (manual && !marks && value && ready) {
            const pos = player.position / 1000
            player.pause()
            let now = 0
            for (let i = 0; i < cues.length; i++)
                if (cues[i].start + 0.5 <= pos)
                    now = i
            prepare(Math.max(0, now - count + 1), pos)
        }
        answer = value
        if (value.endsWith(" "))
            submit(value)
    }

    // ---- actions ----
    function act(name) {
        if (name === "Open files") pick()
        else if (name === "Play or pause") {
            if (playing) player.pause()
            else if (marks && player.position / 1000 >= rangeEnd - 0.05) play()
            else if (hasMedia) player.play()
        }
        else if (name === "Replay" && marks) play()
        else if (name === "Replay slowly" && marks) play(0.7)
        else if (name === "Hint" && target) { level += 1; hint = D.hintFor(target, level) }
        else if (name === "Say the word") say(target || lastWord)
        else if (name === "Reveal word" && target) solve(2)
        else if (name === "Next") step(1)
        else if (name === "Previous") step(-1)
        else if (name === "Jump to sentence") panel = "jump"
        else if (name === "Define word") define(done || !answer ? lastWord : answer)
        else if (name === "Save word") saveWord()
        else if (name === "Saved words") panel = "words"
        else if (name === "Settings") panel = "settings"
    }
    function saveWord(chosen) {
        const word = D.norm(chosen || target || lastWord)
        if (!word || !cues[first])
            return
        saved = saved.filter(s => s.word !== word).concat([{ word: word, sentence: cues[first].text,
            file: mediaName, start: cues[first].start, path: mediaPath, subs: subsPath }])
        hint = "Word saved for review"
    }
    function removeWord(word) {
        saved = saved.filter(s => s.word !== word)
    }
    function practise(s) {
        panel = ""
        const i = cues.findIndex(c => c.start === s.start)
        if (s.file === mediaName && i >= 0) {
            load(i)
            return
        }
        jumpRequest = s
        hint = "Open " + s.file + " and its subtitles to practise “" + s.word + "”."
        if (s.path && s.subs)
            open([s.path, s.subs])
    }
    function continueSaved() {
        const p = resumable
        if (!p)
            return
        hint = "Open " + p.file.name + " and its subtitles to continue."
        if (p.path && p.subs)
            open([p.path, p.subs])
        else
            pick()
    }
    function setKey(name, value) {
        if (actions.some(a => a !== name && keys[a] === value)) {
            hint = value + " is already in use."
            return false
        }
        const next = Object.assign({}, customKeys)
        next[name] = value
        customKeys = next
        return true
    }

    // The word as written in the subtitles, apostrophes and hyphens included,
    // without the punctuation around it.
    function spoken(word) {
        return (word || "").replace(/’/g, "'").replace(/^[^A-Za-z0-9]+|[^A-Za-z0-9]+$/g, "")
    }
    // A press while a word is still being made or played starts again once
    // that run has ended.
    property string sayNext: ""
    function say(word) {
        const text = spoken(word)
        if (!text)
            return
        if (!voiceReady && !setupSkipped) {
            setupWord = text
            if (panel !== "setup")
                setupReturn = panel
            if (installer.running)
                panel = "setup"
            else
                checkSetup(true)
            return
        }
        play_(text)
    }
    function play_(text) {
        if (muted || volume === 0) {
            hint = "Sound is muted. Unmute to hear the voice."
            return
        }
        sayNext = text
        if (speech.running)
            speech.running = false
        else
            speakNext()
    }
    function speakNext() {
        if (!sayNext || speech.running)
            return
        speech.command = ["python3", Quickshell.shellPath("popups/dictation/scripts/say.py"), "say", sayNext,
            String(muted ? 0 : volume)]
        sayNext = ""
        speech.running = true
    }
    Process {
        id: speech
        onExited: code => {
            if (code === 127)
                root.hint = "To hear words, set up Piper (see DICTATION.md) or install espeak-ng."
            Qt.callLater(root.speakNext)
        }
    }
    // ---- choosing a voice ----
    property var voices: []
    property string voiceName: ""
    property bool voicesOnline: true
    property string voiceWanted: ""  // being downloaded or selected
    property string voiceStatus: ""
    property string voiceError: ""

    function openVoices() {
        voiceError = ""
        panel = "voices"
        loadVoices()
    }
    function loadVoices() {
        if (voiceLister.running)
            return
        voiceLister.command = ["python3", sayScript, "voices"]
        voiceLister.running = true
    }
    function preview() {
        play_("Hello, this is how I sound")
    }
    function chooseVoice(name) {
        if (voiceGetter.running || installer.running)
            return
        voiceWanted = name
        voiceStatus = ""
        voiceError = ""
        voiceGetter.command = ["python3", sayScript, "use", name]
        voiceGetter.running = true
    }
    Process {
        id: voiceLister
        stdout: StdioCollector { id: voiceOut }
        onExited: code => Qt.callLater(() => {
            try {
                const data = JSON.parse(voiceOut.text)
                root.voices = data.voices
                root.voiceName = data.selected
                root.voicesOnline = data.online
            } catch (e) {
                root.voiceError = "Could not read the voice list."
            }
        })
    }
    Process {
        id: voiceGetter
        stdout: SplitParser { onRead: line => root.voiceStatus = line }
        stderr: StdioCollector { id: voiceErr }
        onExited: code => Qt.callLater(root.voiceChosen, code)
    }
    function voiceChosen(code) {
        voiceWanted = ""
        voiceStatus = ""
        if (code !== 0) {
            voiceError = voiceErr.text.trim().split("\n").slice(-3).join("\n") || "Could not get that voice."
            return
        }
        voiceReady = false   // check again on the next Say
        setupSkipped = false
        loadVoices()
        if (shownOnScreen && panel === "voices")
            preview()
    }

    // ---- voice setup: one step at a time, each only after approval ----
    property var setupStep: null
    property string setupError: ""
    property string setupWord: ""
    property string setupReturn: ""
    property string setupRan: ""     // the step that has just run
    property bool setupVenv: false
    property bool setupSkipped: false
    property bool voiceReady: false
    property bool setupAsk: false    // open the sheet with the next answer
    property bool setupNotify: false // a background step ended with the sheet closed
    property string setupVoice: ""   // picked in the sheet
    property string setupProgress: ""
    readonly property bool installing: installer.running
    readonly property string sayScript: Quickshell.shellPath("popups/dictation/scripts/say.py")

    function announce(text) {
        hint = text
        Quickshell.execDetached(["notify-send", "-a", "Dictation", "Voice setup", text])
    }
    function checkSetup(ask) {
        setupAsk = ask
        if (planner.running)
            return
        planner.command = ["python3", sayScript, "plan"].concat(setupVenv ? ["venv"] : [])
        planner.running = true
    }
    function planned(code) {
        let step = null
        try { step = JSON.parse(planOut.text) } catch (e) { code = code || 1 }
        const notify = setupNotify
        setupNotify = false
        if (code !== 0) {
            hint = "Could not check the voice setup."
            finishSetup()
        } else if (!step.id) {
            voiceReady = true
            if (notify)
                announce("The voice is ready.")
            finishSetup()
        } else {
            if (step.id === setupRan && !setupError)
                setupError = "That step did not finish. You can try it again."
            setupRan = ""
            setupStep = step
            if (step.voices && !step.voices.some(v => v.name === setupVoice))
                setupVoice = step.voices[0].name
            if (setupAsk)
                panel = "setup"
            if (notify)
                announce(setupError ? "A setup step failed. Press Say for details."
                    : "Ready for the next step: press Say.")
            else if (!setupAsk && panel !== "setup")
                hint = "The next voice setup step is waiting. Press Say."
        }
    }
    function finishSetup() {
        setupRan = ""
        setupStep = null
        if (panel === "setup")
            panel = setupReturn
        if (shownOnScreen && setupWord)
            play_(setupWord)
        setupWord = ""
    }
    function approveStep() {
        if (!setupStep || installer.running || planner.running)
            return
        setupError = ""
        setupRan = setupStep.id
        setupProgress = ""
        const id = setupStep.id === "voice" ? "voice:" + setupVoice : setupStep.id
        installer.command = ["python3", sayScript, "run", id].concat(setupVenv ? ["venv"] : [])
        installer.running = true
    }
    function useVenv() {
        setupVenv = true
        setupError = ""
        setupRan = ""
        checkSetup(true)
    }
    function skipSetup() {
        setupSkipped = true
        finishSetup()
    }
    Process {
        id: planner
        stdout: StdioCollector { id: planOut }
        onExited: code => Qt.callLater(root.planned, code)
    }
    // A step started before the shell restarted: wait for it.
    Timer {
        running: !!root.setupStep && root.setupStep.id === "busy" && root.panel === "setup"
        interval: 3000
        repeat: true
        onTriggered: root.checkSetup(false)
    }
    Process {
        id: installer
        stdout: SplitParser { onRead: line => root.setupProgress = line }
        stderr: StdioCollector { id: installErr }
        onExited: code => Qt.callLater(root.installed, code)
    }
    function installed(code) {
        if (code !== 0)
            setupError = installErr.text.trim().split("\n").slice(-3).join("\n") || "That step failed."
        // Show the next step only if the sheet is still open, else notify.
        setupNotify = panel !== "setup" || !shownOnScreen
        checkSetup(panel === "setup")
    }

    function define(word) {
        const w = (word || "").toLowerCase().replace(/^[^a-z]+|[^a-z]+$/g, "")
        if (!w)
            return
        panel = "define"
        const seq = ++lookup
        const show = (state, phonetic, meanings) => {
            // A slower answer for an earlier word is dropped.
            if (seq === lookup)
                definition = { word: w, phonetic: phonetic, state: state, meanings: meanings }
        }
        show("loading", "", [])
        const xhr = new XMLHttpRequest()
        xhr.onreadystatechange = () => {
            if (xhr.readyState !== XMLHttpRequest.DONE)
                return
            try {
                if (xhr.status !== 200) { show("error", "", []); return }
                const entry = JSON.parse(xhr.responseText)[0]
                const sounded = (entry.phonetics || []).filter(p => p.text)[0]
                show("ok", entry.phonetic || (sounded ? sounded.text : ""), entry.meanings.slice(0, 3).map(m => ({
                    part: m.partOfSpeech,
                    senses: m.definitions.slice(0, 2).map(d => ({ text: d.definition, example: d.example || "" })),
                    synonyms: (m.synonyms || []).slice(0, 5)
                })))
            } catch (e) { show("error", "", []) }
        }
        xhr.open("GET", "https://api.dictionaryapi.dev/api/v2/entries/en/" + encodeURIComponent(w))
        xhr.send()
    }

    // ---- opening files ----
    function pick() {
        if (!picking)
            picker.running = true
    }
    function pickSubs() {
        if (!picking)
            subPicker.running = true
    }

    // ---- subtitles inside the video ----
    function probe() {
        tracks = []
        subPrompt = "checking"
        hint = "Looking for subtitles in this file…"
        // A check still running for an earlier file starts this one when it ends.
        if (prober.running)
            return
        probed = mediaPath
        prober.command = ["sh", "-c", "exec ffprobe -v error -select_streams s"
            + " -show_entries stream=index,codec_name:stream_tags=language,title -of json -i \"$1\"", "sh", probed]
        prober.running = true
    }
    Process {
        id: prober
        stdout: StdioCollector { id: probeOut }
        onExited: code => Qt.callLater(root.probeDone, code)
    }
    function probeDone(code) {
        if (subPrompt !== "checking")
            return
        if (probed !== mediaPath) {
            probe()
            return
        }
        tracks = code === 0 ? D.textTracks(probeOut.text) : []
        subPrompt = tracks.length ? "embedded" : "file"
        hint = code === 127 ? "Install ffmpeg to read subtitles inside videos. You can still choose a file."
            : tracks.length ? "" : "No usable subtitles inside this file. Choose a subtitle file."
    }
    function useTrack(index) {
        if (extractor.running)
            return
        extractFor = mediaPath
        extractTo = Quickshell.statePath("dictation-subs/" + D.hash(mediaPath) + "-" + index + ".srt")
        subPrompt = "extracting"
        hint = ""
        extractor.command = ["sh", "-c", "mkdir -p \"$(dirname \"$3\")\" && exec ffmpeg -v error -nostdin -y"
            + " -i \"$1\" -map \"0:$2\" -f srt \"$3\"", "sh", mediaPath, String(index), extractTo]
        extractor.running = true
    }
    Process {
        id: extractor
        onExited: code => {
            // Another file, or a subtitle file, was opened meanwhile.
            if (root.subPrompt !== "extracting" || root.extractFor !== root.mediaPath)
                return
            if (code === 0) {
                root.open([root.extractTo])
            } else {
                root.subPrompt = "file"
                root.hint = "Could not read that track. Choose a subtitle file instead."
            }
        }
    }
    Process {
        id: subPicker
        command: ["sh", "-c", "if command -v zenity >/dev/null 2>&1; then"
            + " exec zenity --file-selection --title='Choose subtitles' --filename=\"$1/\""
            + " --file-filter='Subtitles | *.srt *.vtt *.SRT *.VTT' 2>/dev/null;"
            + " else exec kdialog --getopenfilename \"$1\" '*.srt *.vtt *.SRT *.VTT' 2>/dev/null; fi",
            "sh", root.mediaPath.slice(0, root.mediaPath.lastIndexOf("/"))]
        stdout: StdioCollector {
            onStreamFinished: {
                const path = text.replace(/\n$/, "")
                if (path !== "")
                    root.open([path])
            }
        }
        onExited: code => {
            if (code === 127)
                root.hint = "Install zenity or kdialog to choose files, or drop them here."
        }
    }
    Process {
        id: picker
        command: ["sh", "-c", "if command -v zenity >/dev/null 2>&1; then"
            + " exec zenity --file-selection --multiple --separator='\n' --title='Choose media and subtitles' 2>/dev/null;"
            + " else exec kdialog --multiple --separate-output --getopenfilename \"$HOME\" 2>/dev/null; fi"]
        stdout: StdioCollector {
            onStreamFinished: {
                const list = text.split("\n").filter(p => p !== "")
                if (list.length)
                    root.open(list)
            }
        }
        onExited: code => {
            if (code === 127)
                root.hint = "Install zenity or kdialog to choose files, or drop them here."
        }
    }
    FileView {
        id: subsFile
        blockLoading: true
        printErrors: false
    }
    property var opening: null
    function open(paths) {
        const subs = paths.find(p => /\.(srt|vtt)$/i.test(p)) || ""
        const media = paths.find(p => p !== subs) || ""
        let list = null
        if (subs) {
            subsFile.path = ""
            subsFile.path = subs
            list = D.parse(subsFile.text() || "")
        }
        if (!media) {
            if (list) {
                subsPath = subs
                marks = null
                cues = list
                opened_(list, false)
            }
            return
        }
        opening = { media: media, subs: subs, list: list }
        sizer.running = false
        sizer.command = ["stat", "-c", "%s", "--", media]
        sizer.running = true
    }
    Process {
        id: sizer
        stdout: StdioCollector { id: sizeOut }
        onExited: code => {
            const o = root.opening
            if (!o)
                return
            if (code !== 0) {
                root.hint = "Could not find " + o.media.split("/").pop() + ". Open it again from its new place."
                return
            }
            root.opening = null
            player.stop()
            root.pendingSeek = null
            root.marks = null
            root.cues = []
            root.mediaName = o.media.split("/").pop()
            root.mediaSize = Number(sizeOut.text.trim())
            root.mediaPath = o.media
            root.subsPath = o.subs
            root.released = false
            player.source = root.fileUrl(o.media)
            if (!root.shownOnScreen)
                release.restart()
            root.cues = o.list || []
            root.tracks = []
            root.subPrompt = ""
            root.opened_(o.list, true)
        }
    }
    function opened_(list, newMedia) {
        if (ready) {
            subPrompt = ""
            hint = ""
            begin()
        } else if (list) {
            subPrompt = hasMedia ? "file" : ""
            hint = "No sentences found in that subtitle file."
        } else if (newMedia) {
            probe()
        }
    }
}
