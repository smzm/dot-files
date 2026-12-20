pragma Singleton
import Quickshell
import Quickshell.Io
import QtQuick

// Talks to scripts/dictionary.py: the list of dictionaries, downloads and
// word lookups. The chosen options are saved by TranscriptStyle.
Singleton {
    id: root

    readonly property string script: Quickshell.shellPath("popups/feeds/scripts/dictionary.py")
    readonly property string lang: FeedData.transcriptLang || "en"
    property var items: []
    property string source: ""
    property string sourceName: "These"
    property string working: ""
    property string message: ""
    readonly property bool busy: manage.running
    // The word being shown, or "" when the card is closed.
    property string word: ""
    property string meaning: ""
    // The view that asked, so only that one shows the card.
    property var owner: null
    // A dictionary the last lookup needed and can be downloaded in one click.
    property string missing: ""
    property bool retry: false

    // The chosen meaning language, falling back to the first installed one.
    readonly property var chosen: items.find(i => i.name === source + "-" + TranscriptStyle.values.dictTarget)
        || items.find(i => i.installed) || items[0] || null

    function run(args, text) {
        if (manage.running)
            return
        message = text
        manage.command = ["python3", script].concat(args, ["--lang", lang])
        manage.running = true
    }

    function refresh() { run(["list"], "Loading the list\u2026") }
    function install(name) {
        if (busy)
            return
        working = name
        TranscriptStyle.set("dictTarget", name.slice(4))
        run(["install", name], "Downloading\u2026")
    }

    function remove(name) {
        if (busy)
            return
        working = name
        run(["remove", name], "Removing\u2026")
    }

    onLangChanged: if (items.length > 0) refresh()

    // Downloads the missing dictionary, then looks the word up again.
    function fetchMissing() {
        if (busy || missing === "")
            return
        retry = true
        meaning = "Downloading\u2026"
        working = missing
        run(["install", missing], "Downloading\u2026")
    }

    function lookup(text, from) {
        owner = from
        missing = ""
        retry = false
        word = text
        meaning = "Looking it up\u2026"
        finder.running = false
        const target = TranscriptStyle.values.dictTarget
        const code = lang
        Qt.callLater(() => {
            finder.command = ["python3", root.script, "lookup", "--lang", code,
                "--to", target, "--", text]
            finder.running = true
        })
    }

    function close() {
        word = ""
        meaning = ""
        missing = ""
        retry = false
        owner = null
    }

    function handle(line) {
        let data
        try {
            data = JSON.parse(line)
        } catch (e) {
            return
        }
        if (data.type === "list") {
            items = data.items
            source = data.source
            sourceName = data.sourceName
            message = data.error || (data.items.length === 0 ? "No dictionary for this language." : "")
            // Keep the saved choice unless there is none yet.
            if (TranscriptStyle.values.dictTarget === "" && chosen)
                TranscriptStyle.set("dictTarget", chosen.name.slice(4))
        } else if (data.type === "meaning" && data.word === word) {
            meaning = data.text || data.error || ""
            missing = data.missing || ""
        } else if (data.type === "error") {
            message = data.message
            if (retry) {
                retry = false
                meaning = data.message
            }
        }
    }

    Process {
        id: manage
        stdout: SplitParser { onRead: line => root.handle(line) }
        onExited: {
            root.working = ""
            if (root.retry && root.word !== "")
                root.lookup(root.word, root.owner)
        }
    }

    Process {
        id: finder
        stdout: SplitParser { onRead: line => root.handle(line) }
    }
}
