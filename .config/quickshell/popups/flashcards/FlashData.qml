pragma Singleton
import Quickshell
import Quickshell.Io
import QtQuick

// The flashcards' data: the AnkiWeb account, the decks and the card that is
// being studied. Everything real happens in scripts/anki-ctl.py, which uses
// Anki's own engine; this singleton holds one copy for every bar, answers a
// click at once (the next card is shown first, the script confirms it) and
// syncs by itself.
//
// All commands go through one queue, because the collection can only be
// opened by one helper at a time. The media download is the one long job; it
// runs on its own and is stopped the moment anything else is waiting, then
// simply starts again at the next sync.
Singleton {
    id: root

    // ---- account and decks ----
    // True once the script has answered at least once.
    property bool loaded: false
    property bool engine: true
    property bool connected: false
    property string user: ""
    property var settings: ({ autoSync: true, syncMedia: true, autoplay: false,
        showIntervals: true, lastSync: 0, lastDeck: 0 })
    property var decks: []
    property int due: 0
    property int newCount: 0
    property int learnCount: 0
    property int reviewCount: 0
    property int cards: 0
    property int streak: 0
    property int reviewedToday: 0
    // Daily review totals for the current Anki calendar month.
    property string activityMonth: ""
    property string activityToday: ""
    property var activity: []
    property int monthReviews: 0
    property int monthActiveDays: 0

    // ---- what is going on ----
    property bool signingIn: false
    property bool syncing: false
    property bool installing: false
    property bool mediaSyncing: false
    readonly property bool working: signingIn || syncing || installing
    // The reason a sign-in failed, shown under the form.
    property string loginError: ""
    property string setupError: ""
    // A short message for the toast, and a counter so the same message shows
    // again.
    property string notice: ""
    property string noticeKind: "error"
    property int noticeSerial: 0
    // Set when AnkiWeb and this copy diverged: { choices: [...], message }.
    property var choice: null

    // ---- studying ----
    property bool studying: false
    // Anki deck ids are millisecond timestamps, too big for a 32-bit int.
    property double studyDeck: 0
    property string studyName: ""
    // The cards still to come; the first one is on screen.
    property var queue: []
    readonly property var current: queue.length > 0 ? queue[0] : null
    property var counts: ({ "new": 0, "learn": 0, "review": 0 })
    // True from the first request until the first cards arrive, and again
    // whenever the shown queue ran dry and the script has not answered yet.
    property bool studyLoading: false
    property bool studyDone: false
    // When nothing is due now but learning cards are waiting: { learn, seconds }.
    property var waiting: null
    property int answered: 0
    property var ratings: [0, 0, 0, 0]
    property double studyStarted: 0
    property double studyEnded: 0
    // Reviews answered since the last sync.
    property int unsynced: 0

    readonly property int batch: 6
    readonly property var script: Quickshell.shellPath("popups/flashcards/scripts/anki-ctl.py")
    readonly property bool autoSync: settings.autoSync !== false
    readonly property bool syncMediaToo: settings.syncMedia !== false
    readonly property bool autoplay: settings.autoplay === true
    readonly property bool showIntervals: settings.showIntervals !== false
    readonly property double lastSync: settings.lastSync || 0

    property var queueOfJobs: []
    readonly property alias audioProcess: audioProc

    function deckById(id) {
        return decks.find(d => d.id === id) || null
    }

    function say(message, kind) {
        notice = message
        noticeKind = kind || "error"
        noticeSerial++
    }

    // ---- account ----

    function refresh() {
        if (!engine)
            return
        enqueue(["decks"])
    }

    // The popup opened: show today's counts, and bring AnkiWeb up to date if
    // it has been a while.
    function opened() {
        if (!loaded) {
            enqueue(["state"])
            return
        }
        if (!connected)
            return
        refresh()
        if (autoSync && !working && Date.now() - lastSync > 15 * 60000)
            sync()
    }

    // The popup closed: reviews done meanwhile go to AnkiWeb.
    function closed() {
        if (connected && autoSync && unsynced > 0 && !syncing)
            syncSoon.restart()
    }

    function login(id, password) {
        const name = id.trim()
        if (name === "" || password === "" || signingIn)
            return
        signingIn = true
        loginError = ""
        enqueue(["login", name], password + "\n")
    }

    function logout(force) {
        enqueue(force ? ["logout", "--force"] : ["logout"])
    }

    function sync(resolve) {
        if (!connected || syncing)
            return
        syncing = true
        choice = null
        enqueue(resolve ? ["sync", resolve] : ["sync"])
    }

    function setup() {
        if (installing)
            return
        installing = true
        setupError = ""
        enqueue(["setup"])
    }

    function setSetting(key, value) {
        const next = Object.assign({}, settings)
        next[key] = value
        settings = next
        enqueue(["set", key, String(value)])
    }

    // ---- studying ----

    function startStudy(id) {
        const deck = deckById(id)
        studyDeck = id
        studyName = deck ? deck.path : ""
        queue = []
        counts = deck ? { "new": deck.new, "learn": deck.learn, "review": deck.review }
            : { "new": 0, "learn": 0, "review": 0 }
        waiting = null
        answered = 0
        ratings = [0, 0, 0, 0]
        studyDone = false
        studyLoading = true
        studyStarted = Date.now()
        studyEnded = 0
        studying = true
        enqueue(["study", String(id), String(batch)])
    }

    function endStudy() {
        if (!studying)
            return
        studying = false
        studyLoading = false
        queue = []
        refresh()
        if (autoSync && unsynced > 0)
            syncSoon.restart()
    }

    function answer(rating, millis) {
        const card = current
        if (!studying || !card)
            return
        const rest = queue.slice(1)
        const next = Object.assign({}, counts)
        const kind = card.kind
        // The counts move at once; the script's answer settles them.
        if (rating === 1) {
            if (kind !== "learn") {
                next[kind] = Math.max(0, next[kind] - 1)
                next.learn += 1
            }
        } else {
            next[kind] = Math.max(0, next[kind] - 1)
        }
        counts = next
        const tally = ratings.slice()
        tally[rating - 1] += 1
        ratings = tally
        answered += 1
        unsynced += 1
        queue = rest
        // Out of cards: ask again, and show the wait meanwhile.
        if (rest.length === 0)
            studyLoading = true
        enqueue(["answer", String(studyDeck), String(card.id), String(rating),
            String(Math.max(0, Math.round(millis || 0))), String(batch)])
    }

    function applyQueue(data) {
        if (!studying || data.deck !== studyDeck)
            return
        // Answers still waiting would make this queue out of date.
        if (jobPending("answer"))
            return
        const fresh = data.cards || []
        const shown = queue.length > 0 ? queue[0] : null
        if (shown)
            queue = [shown].concat(fresh.filter(c => c.id !== shown.id))
        else
            queue = fresh
        counts = data.counts || counts
        waiting = data.waiting || null
        studyLoading = false
        if (queue.length === 0) {
            studyDone = true
            studyEnded = Date.now()
        } else {
            studyDone = false
        }
    }

    function playAudio(path) {
        if (!path)
            return
        audioProc.running = false
        audioProc.command = ["mpv", "--no-video", "--really-quiet", "--no-terminal", path]
        audioProc.running = true
    }

    // ---- the script ----

    function jobPending(name) {
        return queueOfJobs.some(j => j.args[0] === name)
    }

    function enqueue(args, input) {
        queueOfJobs = queueOfJobs.concat([{ args: args, input: input || "" }])
        runNext()
    }

    function runNext() {
        if (storeProc.running || queueOfJobs.length === 0)
            return
        // The media download gives way to anything that is waiting.
        if (mediaProc.running) {
            mediaProc.running = false
            return
        }
        const job = queueOfJobs[0]
        queueOfJobs = queueOfJobs.slice(1)
        storeProc.input = job.input
        storeProc.command = ["python3", script].concat(job.args)
        storeProc.running = true
    }

    function parse(text) {
        try {
            return JSON.parse(text)
        } catch (e) {
            return null
        }
    }

    function applyState(data) {
        if (data.engine === false) {
            engine = false
            connected = false
            loaded = true
            return
        }
        engine = true
        loaded = true
        if (data.connected !== undefined) {
            connected = data.connected === true
            user = data.user || ""
        }
        if (data.settings)
            settings = data.settings
        if (!connected) {
            decks = []
            due = newCount = learnCount = reviewCount = cards = streak = reviewedToday = 0
            activityMonth = ""
            activityToday = ""
            activity = []
            monthReviews = monthActiveDays = 0
            return
        }
        if (data.decks) {
            decks = data.decks
            due = data.due || 0
            newCount = data.new || 0
            learnCount = data.learn || 0
            reviewCount = data.review || 0
            cards = data.cards || 0
            streak = data.streak || 0
            reviewedToday = data.reviewedToday || 0
            activityMonth = data.activityMonth || ""
            activityToday = data.activityToday || ""
            activity = data.activity || []
            monthReviews = data.monthReviews || 0
            monthActiveDays = data.monthActiveDays || 0
        }
    }

    function finish(args, text) {
        const command = args[0]
        const data = parse(text)
        if (command === "login")
            signingIn = false
        else if (command === "sync")
            syncing = false
        else if (command === "setup")
            installing = false
        if (data === null) {
            if (command === "login")
                loginError = "The helper did not answer. Is python3 installed?"
            else if (command === "setup")
                setupError = "The helper did not answer. Is python3 installed?"
            else if (command === "sync")
                say("Sync failed: the helper did not answer")
            return
        }

        if (data.ok === false) {
            if (data.error === "engine") {
                engine = false
                loaded = true
                return
            }
            if (command === "login") {
                if (data.error === "choice") {
                    // Signed in, but this copy and AnkiWeb need a decision.
                    connected = true
                    user = args[1]
                    choice = { choices: data.choices || [], message: data.message || "" }
                } else {
                    loginError = data.message || "Could not sign in."
                }
            } else if (command === "setup") {
                setupError = data.message || "Could not install the Anki engine."
            } else if (command === "sync" && data.error === "choice") {
                choice = { choices: data.choices || [], message: data.message || "" }
            } else if (command === "logout") {
                say(data.message || "Could not sign out.")
                logoutNeedsForce = data.error === "unsynced"
            } else if (command === "answer" || command === "study") {
                say(data.message || "Something went wrong.")
                // Ask again, so the card on screen matches the collection.
                if (studying)
                    enqueue(["study", String(studyDeck), String(batch)])
                else
                    studyLoading = false
            } else if (command === "sync" || command === "media") {
                if (data.error !== "signedout")
                    say(data.message || "Sync failed.")
            }
            return
        }

        if (command === "setup") {
            engine = true
            enqueue(["state"])
            return
        }
        if (command === "answer" || command === "study") {
            applyQueue(data)
            if (command === "answer") {
                reviewedToday = data.reviewedToday !== undefined ? data.reviewedToday : reviewedToday
                streak = data.streak !== undefined ? data.streak : streak
                if (data.activity !== undefined) {
                    activityMonth = data.activityMonth || activityMonth
                    activityToday = data.activityToday || activityToday
                    activity = data.activity
                    monthReviews = data.monthReviews || 0
                    monthActiveDays = data.monthActiveDays || 0
                }
                if (data.answered === false && data.note)
                    say("That card changed elsewhere: " + data.note)
            }
            return
        }
        if (command === "logout") {
            logoutNeedsForce = false
            applyState({ engine: true, connected: false, user: "", settings: settings })
            choice = null
            return
        }
        if (command === "media")
            return

        applyState(data)
        if (command === "login" || command === "sync") {
            unsynced = 0
            if (syncMediaToo)
                startMedia()
        }
    }
    property bool logoutNeedsForce: false

    function startMedia() {
        if (mediaProc.running || !connected)
            return
        mediaSyncing = true
        mediaProc.running = true
    }

    Process {
        id: storeProc

        property string input: ""
        stdinEnabled: true
        onStarted: {
            if (input !== "")
                write(input)
            input = ""
        }
        stdout: StdioCollector {
            onStreamFinished: root.finish(storeProc.command.slice(2), text)
        }
        onExited: {
            if (root.signingIn && storeProc.command[2] === "login")
                root.signingIn = false
            root.runNext()
        }
    }

    Process {
        id: mediaProc

        command: ["python3", root.script, "media"]
        stdout: StdioCollector {
            onStreamFinished: {
                const data = root.parse(text)
                if (data && data.ok === false && data.error !== "signedout")
                    root.say(data.message || "Could not download images and audio.")
            }
        }
        onExited: {
            root.mediaSyncing = false
            root.runNext()
        }
    }

    Process {
        id: audioProc

        running: false
    }

    // Reviews are sent a moment after the card closes, not on every click.
    Timer {
        id: syncSoon
        interval: 4000
        onTriggered: {
            if (root.connected && !root.syncing)
                root.sync()
        }
    }

    // The bar's badge follows today's counts.
    Timer {
        interval: 300000
        repeat: true
        running: root.connected && !root.studying
        onTriggered: {
            if (!root.working)
                root.refresh()
        }
    }

    // And AnkiWeb is visited now and then, so cards added elsewhere arrive.
    Timer {
        interval: 2700000
        repeat: true
        running: root.connected && root.autoSync
        onTriggered: {
            if (!root.working && !root.studying)
                root.sync()
        }
    }

    Component.onCompleted: enqueue(["state"])
}
