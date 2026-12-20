pragma Singleton
import Quickshell
import Quickshell.Io
import QtQuick
import "Feeds.js" as Feeds

// The feed reader's data: feeds, groups, posts and settings. Everything is
// kept in a file by scripts/rss-ctl.py, so it survives a restart; this
// singleton holds one copy for every bar, answers clicks at once (the change
// is shown first, the script confirms it) and refreshes the feeds on a timer.
Singleton {
    id: root

    property var feeds: []
    property var groups: []
    property var posts: []
    property var settings: ({})
    property double lastRefresh: 0
    // True once the script has answered at least once.
    property bool loaded: false
    property bool refreshing: false
    // True while a new feed is being fetched, which can take a few seconds.
    property bool adding: false
    property string error: ""
    // Incremented when a feed was added, so the card can clear its box.
    property int addedCount: 0

    // The article currently shown inside the popup. Article requests are
    // fetched by rss-ctl.py so they share the reader's URL validation and
    // redirects policy, without opening a browser window.
    property string articlePostId: ""
    property string articleError: ""
    property bool articleLoading: false
    // `engine` is "lightpanda" or "direct"; `note` says why Lightpanda was skipped.
    property var article: emptyArticle()
    property string pendingArticleId: ""
    property string articleRequestId: ""
    // A tweet video can move to a full-screen surface on its monitor while
    // the same player keeps running.
    property bool videoFullscreen: false
    property string videoFullscreenScreen: ""
    property var videoController: null
    property var videoSurface: null

    property var queue: []

    // YouTube player: the last answers of scripts/yt-stream.py.
    readonly property string streamScript: script.replace("rss-ctl.py", "yt-stream.py")
    property var stream: null
    property var subtitleData: null
    property string streamWanted: ""
    property string subtitleWanted: ""
    // Subtitle text size in percent, and its place as a percentage of the free
    // space across and down the picture.
    readonly property int subtitleSize: settings.subtitleSize !== undefined ? settings.subtitleSize : 100
    readonly property int subtitleX: settings.subtitleX !== undefined ? settings.subtitleX : 50
    readonly property int subtitleY: settings.subtitleY !== undefined ? settings.subtitleY : 100
    readonly property int videoHeight: settings.videoHeight !== undefined ? settings.videoHeight : 720
    readonly property string script: Quickshell.shellPath("popups/feeds/scripts/rss-ctl.py")
    readonly property alias articleProcess: articleProc

    // Podcast transcription, streamed by scripts/podcast-asr.py while the
    // episode's audio plays. Segments are shown as they arrive; finished
    // transcripts are cached by the script and replayed on the next open.
    readonly property string asrScript: script.replace("rss-ctl.py", "podcast-asr.py")
    property var transcript: []
    property bool transcriptLoading: false
    property string transcriptError: ""
    property string transcriptStatus: ""
    property string transcriptLang: ""
    property real transcriptLangP: 0
    property string transcriptPostId: ""
    property bool transcriptDone: false
    property bool transcriptCached: false
    property string transcriptStderr: ""
    property var transcriptTarget: null
    property bool transcriptRestart: false
    property bool transcriptExiting: false
    readonly property alias transcriptProcess: transcriptProc

    // Saving the podcast audio or its finished transcript.
    readonly property string downloadScript: script.replace("rss-ctl.py", "podcast-download.py")
    property bool downloadBusy: false
    property string downloadKind: ""
    property string downloadMessage: ""
    property string downloadPath: ""
    property string downloadStderr: ""
    readonly property alias downloadProcess: downloadProc

    // Chosen save folders ("" is the default) and the folder picker's listing.
    property var saveFolders: ({ podcasts: "", transcripts: "" })
    property var folderListing: ({ path: "", folders: [], exists: true })
    property string folderError: ""
    readonly property bool folderBusy: folderProc.running
    signal folderChanged()

    function folderCommand(args) {
        if (folderProc.running)
            return false
        folderError = ""
        folderProc.command = ["python3", downloadScript].concat(args)
        folderProc.running = true
        return true
    }
    function loadFolders() { folderCommand(["folders"]) }
    function browseFolder(path) { folderCommand(["browse", "--path=" + path]) }
    // Files in use must not move underneath a download or a transcription.
    function setFolder(what, path) {
        if (downloadBusy || transcriptLoading) {
            folderError = "Wait for the download or transcript to finish"
            return
        }
        folderCommand(["set-folder", "--what", what, "--path=" + path])
    }
    function handleFolderLine(line) {
        const data = parseAnswer(line)
        if (!data || typeof data !== "object")
            return
        if (data.type === "browse") {
            folderListing = data
        } else if (data.type === "folders") {
            saveFolders = { podcasts: data.podcasts || "", transcripts: data.transcripts || "" }
            if (data.changed) {
                if (article.audio)
                    findOffline()
                folderChanged()
            }
        } else if (data.type === "error") {
            folderError = String(data.message || "Could not use that folder")
        }
    }

    // Offline copy of the open episode ("" when not saved).
    property string offlinePath: ""
    // Still looking for it, so play should wait rather than stream.
    property bool offlineChecking: false
    // The player and screen feeding the transcript window on the bar.
    property var pinPlayer: null
    // The one podcast player that is making sound, across all screens.
    property var activePlayer: null
    // Every player in the reader, on all screens, for the global pause key.
    // Each has mediaActive, mediaPause() and mediaResume().
    property var players: []
    function addPlayer(p) { players = players.concat([p]) }
    function removePlayer(p) { players = players.filter(other => other !== p) }
    property string pinScreen: ""

    // Opening the transcript window starts the subtitles by itself. This does
    // nothing if they are already there or being made.
    onPinPlayerChanged: if (pinPlayer) requestTranscript()

    function findOffline() {
        offlineChecking = true
        offlineProc.running = false
        Qt.callLater(() => {
            if (!root.article.audio)
                return
            offlineProc.command = ["python3", root.downloadScript, "find", "--url", root.article.audio]
            offlineProc.running = true
        })
    }

    function toggleOffline() {
        if (downloadBusy || !article.audio)
            return
        startDownload("offline", [offlinePath !== "" ? "remove" : "save",
            "--url", article.audio, "--type", article.audioType || ""])
    }

    Process {
        id: folderProc

        stdout: SplitParser {
            onRead: line => root.handleFolderLine(line)
        }
    }

    Process {
        id: offlineProc

        stdout: SplitParser {
            onRead: line => root.handleDownloadLine(line)
        }
    }

    // What the list shows: "" every feed, "none" feeds without a group, or a
    // group id.
    property string group: ""
    // Posts that were read in this visit, kept in the "unread" list until the
    // card closes so they do not jump away when opened.
    property var held: ({})

    // ---- settings, with defaults for before the first answer ----
    readonly property bool unreadOnly: settings.unreadOnly === true
    readonly property int autoReadHours: settings.autoReadHours !== undefined ? settings.autoReadHours : 0
    // Refresh on the timer and when the reader opens. Manual refresh still works.
    readonly property bool autoRefresh: settings.autoRefresh !== false
    readonly property int refreshMinutes: settings.refreshMinutes !== undefined ? settings.refreshMinutes : 30
    readonly property bool iconFollowsText: settings.iconFollowsText !== false
    // Posts scrolled past in the list are marked read.
    readonly property bool markOnScroll: settings.markOnScroll === true
    // Render articles with Lightpanda (when it is installed).
    readonly property bool useLightpanda: settings.useLightpanda !== false
    // Reader text size step (0 to 4) and whether the lead image is shown.
    readonly property int readerSize: settings.readerSize !== undefined
        ? Math.max(0, Math.min(4, settings.readerSize)) : 2
    readonly property bool readerImages: settings.readerImages !== false

    // ---- derived ----
    readonly property var feedMap: {
        const map = {}
        for (const feed of feeds)
            map[feed.id] = feed
        return map
    }
    readonly property var postMap: {
        const map = {}
        for (const post of posts)
            map[post.id] = post
        return map
    }
    readonly property var counts: Feeds.unreadCounts(posts, feedMap)
    readonly property int unread: counts.all
    readonly property int postsInGroup: posts.filter(p => {
        const feed = feedMap[p.feed]
        return feed && Feeds.inGroup(feed, group)
    }).length
    // The newest few hundred of the chosen group are enough to scroll through.
    readonly property var shown: Feeds.filterPosts(posts, feedMap, group, unreadOnly, held).slice(0, 300)
    readonly property bool hasUngrouped: feeds.some(f => !f.group)

    function groupName(id) {
        const g = groups.find(x => x.id === id)
        return g ? g.name : ""
    }

    function unreadIn(id) {
        return counts[id === "" ? "all" : id] || 0
    }

    // ---- actions ----

    function refresh() {
        if (refreshProc.running || feeds.length === 0)
            return
        refreshing = true
        refreshProc.command = ["python3", script, "refresh"]
        refreshProc.running = true
    }

    function setGroup(id) {
        if (group === id)
            return
        group = id
        setSetting("lastGroup", id)
    }

    function markRead(id, value) {
        posts = posts.map(p => p.id === id ? Object.assign({}, p, { read: value }) : p)
        if (value && unreadOnly) {
            const next = Object.assign({}, held)
            next[id] = true
            held = next
        }
        enqueue([value ? "read" : "unread", id])
    }

    function toggleRead(id) {
        const post = posts.find(p => p.id === id)
        if (post)
            markRead(id, !post.read)
    }

    // Marks several posts read in one go (posts scrolled past in the list).
    function markManyRead(ids) {
        const want = {}
        for (const id of ids)
            want[id] = true
        const next = Object.assign({}, held)
        let any = false
        posts = posts.map(p => {
            if (!want[p.id] || p.read)
                return p
            any = true
            if (unreadOnly)
                next[p.id] = true
            return Object.assign({}, p, { read: true })
        })
        if (!any)
            return
        held = next
        // Long lists go to the script in chunks of its argument limit.
        for (let i = 0; i < ids.length; i += 100)
            enqueue(["read-many"].concat(ids.slice(i, i + 100)))
    }

    // Marks everything in the list's current group read.
    function markAllRead(scope) {
        const target = scope === undefined ? Feeds.scopeOf(group) : scope
        const map = feedMap
        const next = Object.assign({}, held)
        posts = posts.map(p => {
            if (p.read || !Feeds.inScope(p, map, target))
                return p
            if (unreadOnly)
                next[p.id] = true
            return Object.assign({}, p, { read: true })
        })
        held = next
        enqueue(["read-all", target])
    }

    function emptyArticle(title, url) {
        return {
            title: title || "", url: url || "", videoId: "", content: "", engine: "", note: "",
            blocks: [], image: "", media: [], author: "", site: "", minutes: 0,
            audio: "", audioType: "", duration: 0
        }
    }

    function enterTweetVideoFullscreen(controller, screenName) {
        if (!controller)
            return
        videoController = controller
        videoFullscreenScreen = String(screenName || "")
        videoFullscreen = true
    }

    function exitTweetVideoFullscreen() {
        videoFullscreen = false
        videoFullscreenScreen = ""
        videoSurface = null
    }

    function clearTweetVideo() {
        exitTweetVideoFullscreen()
        videoController = null
    }

    function open(post) {
        pinPlayer = null
        offlinePath = ""
        offlineChecking = false
        clearTweetVideo()
        stopTranscript()
        resetTranscript()
        if (!downloadBusy) {
            downloadMessage = ""
            downloadPath = ""
        }
        articlePostId = post.id
        articleError = ""
        articleLoading = true
        article = emptyArticle(post.title || "Article", post.link || "")
        if (!post.link && !post.audio) {
            pendingArticleId = ""
            articleLoading = false
            articleError = "This post has no readable web address"
        } else if (articleProc.running) {
            // Keep only the newest selection while an existing request exits.
            pendingArticleId = post.id === articleRequestId ? "" : post.id
        } else {
            requestArticle(post.id)
        }
        if (!post.read)
            markRead(post.id, true)
    }

    function requestArticle(id) {
        pendingArticleId = ""
        articleRequestId = id
        articleProc.command = ["python3", script, "article", id]
        articleProc.running = true
    }

    function applyArticle(text) {
        let data
        try {
            data = JSON.parse(text)
        } catch (e) {
            return
        }
        // A request can finish after the reader has moved to another post.
        if (data.id !== articlePostId)
            return
        articleLoading = false
        if (data.ok === false) {
            articleError = data.error || "Could not load this article"
            return
        }
        articleError = ""
        article = {
            title: data.title || article.title,
            url: data.url || article.url,
            videoId: data.videoId || "",
            content: data.content || "",
            engine: data.engine || "",
            note: data.note || "",
            blocks: Array.isArray(data.blocks) && data.blocks.length > 0
                ? data.blocks : Feeds.paragraphs(data.content),
            image: data.image || "",
            media: Array.isArray(data.media) ? data.media : [],
            author: data.author || "",
            site: data.site || "",
            minutes: data.minutes || 0,
            audio: data.audio || "",
            audioType: data.audioType || "",
            duration: Number(data.duration || 0)
        }
        if (article.engine === "podcast" && article.audio !== "") {
            findOffline()
            resetTranscript()
            transcriptPostId = data.id
            transcriptTarget = {
                postId: data.id, url: article.audio, title: article.title || ""
            }
        }
    }

    // ---- podcast transcripts ----

    function resetTranscript() {
        transcript = []
        transcriptLoading = false
        transcriptError = ""
        transcriptStatus = ""
        transcriptLang = ""
        transcriptLangP = 0
        transcriptPostId = ""
        transcriptDone = false
        transcriptCached = false
        transcriptStderr = ""
    }

    function stopTranscript() {
        transcriptTarget = null
        transcriptRestart = false
        if (transcriptProc.running) {
            transcriptExiting = true
            transcriptProc.running = false
        }
        transcriptLoading = false
        transcriptStatus = ""
    }

    // The reader only starts transcribing when the person asks for it.
    function requestTranscript() {
        const target = transcriptTarget
        if (!target || !target.url || transcriptLoading || transcriptDone)
            return
        resetTranscript()
        transcriptPostId = target.postId
        transcriptLoading = true
        transcriptStatus = "Preparing the transcript\u2026"
        if (transcriptProc.running || transcriptExiting) {
            transcriptRestart = true
            if (transcriptProc.running) {
                transcriptExiting = true
                transcriptProc.running = false
            }
        } else {
            launchTranscript()
        }
    }

    function launchTranscript() {
        const target = transcriptTarget
        if (!target)
            return
        const args = ["python3", asrScript]
        if (target.title !== "")
            args.push("--title", target.title)
        if (offlinePath !== "")
            args.push("--file", offlinePath)
        args.push(target.url)
        transcriptProc.command = args
        transcriptProc.running = true
    }

    function handleTranscriptStderr(line) {
        const text = String(line || "").trim()
        if (text !== "")
            transcriptStderr = text
    }

    function handleTranscriptLine(line) {
        if (!transcriptLoading || transcriptExiting || transcriptRestart)
            return
        const data = parseAnswer(line)
        if (!data || typeof data !== "object")
            return
        if (data.type === "status") {
            transcriptStatus = String(data.message || "")
        } else if (data.type === "lang") {
            transcriptLang = String(data.lang || "")
            transcriptLangP = Number(data.p || 0)
        } else if (data.type === "segment") {
            const segment = {
                start: Math.max(0, Number(data.start || 0)),
                end: Math.max(0, Number(data.end || 0)),
                text: String(data.text || ""),
                words: Array.isArray(data.words) ? data.words : []
            }
            if (segment.text !== "")
                transcript = transcript.concat([segment])
        } else if (data.type === "done") {
            transcriptDone = true
            transcriptCached = data.cached === true
            transcriptLoading = false
            transcriptStatus = ""
        } else if (data.type === "error") {
            transcriptError = String(data.message || "Transcription failed")
            transcriptLoading = false
            transcriptStatus = ""
        }
    }

    function handleTranscriptExit(code) {
        transcriptExiting = false
        if (transcriptRestart) {
            transcriptRestart = false
            if (transcriptTarget)
                launchTranscript()
            return
        }
        if (transcriptLoading) {
            transcriptLoading = false
            transcriptStatus = ""
            if (transcriptError === "" && code !== 0) {
                transcriptError = transcriptStderr !== ""
                    ? transcriptStderr : "Transcription stopped unexpectedly"
            }
        }
    }

    // ---- saving downloads ----

    function startDownload(kind, args) {
        if (downloadBusy)
            return
        downloadBusy = true
        downloadKind = kind
        downloadMessage = kind === "transcript"
            ? "Preparing the transcript file\u2026" : "Downloading podcast audio\u2026"
        downloadPath = ""
        downloadStderr = ""
        downloadProc.command = ["python3", downloadScript].concat(args)
        downloadProc.running = true
    }

    function downloadAudio() {
        if (downloadBusy || article.audio === "")
            return
        startDownload("audio", [
            "audio",
            "--url", article.audio,
            "--title", article.title || "podcast",
            "--type", article.audioType || ""
        ])
    }

    function downloadTranscript() {
        if (downloadBusy || !transcriptDone || transcript.length === 0)
            return
        const url = (transcriptTarget && transcriptTarget.url) || article.audio
        if (url === "")
            return
        const title = (transcriptTarget && transcriptTarget.title)
            || article.title || "podcast"
        startDownload("transcript", [
            "transcript", "--url", url, "--title", title
        ])
    }

    function handleDownloadStderr(line) {
        const text = String(line || "").trim()
        if (text !== "")
            downloadStderr = text
    }

    function handleDownloadLine(line) {
        const data = parseAnswer(line)
        if (!data || typeof data !== "object")
            return
        if (data.type === "offline") {
            if (data.url === article.audio) {
                offlinePath = String(data.path || "")
                offlineChecking = false
                // A saved transcript is shown without being asked for.
                if (data.transcript === true)
                    requestTranscript()
            }
            return
        }
        if (data.type === "done" && (data.kind === "offline" || data.kind === "removed")) {
            downloadBusy = false
            downloadKind = ""
            if (data.url === article.audio) {
                offlinePath = String(data.path || "")
                offlineChecking = false
                // Saving an episode saves its transcript too.
                if (data.kind === "offline")
                    requestTranscript()
            }
            downloadMessage = data.kind === "offline" ? "Saved for offline" : "Offline copy removed"
            return
        }
        if (data.type === "status") {
            downloadMessage = String(data.message || "")
        } else if (data.type === "progress") {
            const total = Number(data.total || 0)
            const done = Number(data.done || 0)
            if (total > 0)
                downloadMessage = "Downloading podcast audio\u2026 "
                    + Math.min(100, Math.floor(done * 100 / total)) + "%"
        } else if (data.type === "done") {
            downloadBusy = false
            downloadKind = ""
            downloadPath = String(data.path || "")
            const name = downloadPath.split("/").pop()
            downloadMessage = (data.kind === "transcript"
                ? "Saved transcript: " : "Saved audio: ")
                + (name !== "" ? name : downloadPath)
        } else if (data.type === "error") {
            downloadBusy = false
            downloadKind = ""
            downloadMessage = String(data.message || "Download failed")
        }
    }

    function handleDownloadExit(code) {
        if (downloadBusy) {
            downloadBusy = false
            downloadKind = ""
            downloadMessage = downloadStderr !== ""
                ? downloadStderr : "Download failed"
        } else if (code !== 0 && downloadMessage === "") {
            downloadMessage = downloadStderr !== ""
                ? downloadStderr : "Download failed"
        }
    }

    function closeArticle() {
        pinPlayer = null
        offlinePath = ""
        offlineChecking = false
        clearTweetVideo()
        stopTranscript()
        resetTranscript()
        articlePostId = ""
        pendingArticleId = ""
        articleLoading = false
        articleError = ""
    }

    function openLink(url) {
        if (/^https?:\/\//.test(url))
            Quickshell.execDetached(["xdg-open", url])
    }

    function openExternal(post) {
        if (post && post.link)
            Quickshell.execDetached(["xdg-open", post.link])
    }

    function releaseHeld() {
        if (Object.keys(held).length > 0)
            held = ({})
    }

    function addFeed(url, groupId) {
        const text = url.trim()
        if (text === "" || adding)
            return
        adding = true
        error = ""
        enqueue(groupId ? ["add-feed", text, groupId] : ["add-feed", text])
    }

    function removeFeed(id) {
        feeds = feeds.filter(f => f.id !== id)
        posts = posts.filter(p => p.feed !== id)
        enqueue(["remove-feed", id])
    }

    function renameFeed(id, title) {
        enqueue(["rename-feed", id, title])
    }

    function moveFeed(id, groupId) {
        feeds = feeds.map(f => f.id === id ? Object.assign({}, f, { group: groupId }) : f)
        enqueue(["move-feed", id, groupId])
    }

    function addGroup(name) {
        if (name.trim() === "")
            return
        error = ""
        enqueue(["add-group", name])
    }

    function renameGroup(id, name) {
        enqueue(["rename-group", id, name])
    }

    function removeGroup(id) {
        if (group === id)
            group = ""
        groups = groups.filter(g => g.id !== id)
        feeds = feeds.map(f => f.group === id ? Object.assign({}, f, { group: "" }) : f)
        enqueue(["remove-group", id])
    }

    function setSetting(key, value) {
        const next = Object.assign({}, settings)
        next[key] = value
        settings = next
        enqueue(["set", key, String(value)])
    }

    function resolveVideo(id) {
        streamWanted = id
        if (streamProc.running)
            return
        streamProc.command = ["python3", streamScript, "resolve", id]
        streamProc.running = true
    }

    function loadSubtitle(url) {
        subtitleWanted = url
        if (subtitleProc.running)
            return
        subtitleProc.command = ["python3", streamScript, "subtitle", url]
        subtitleProc.running = true
    }

    // The popup closed: forget stream addresses, subtitles and the article's
    // media, and stop a lookup that is still running.
    function purgeVideo() {
        streamWanted = ""
        subtitleWanted = ""
        streamProc.running = false
        subtitleProc.running = false
        stream = null
        subtitleData = null
        clearTweetVideo()
        stopTranscript()
        resetTranscript()
        article = emptyArticle()
    }

    function parseAnswer(text) {
        try {
            return JSON.parse(text)
        } catch (e) {
            return null
        }
    }

    Process {
        id: streamProc

        stdout: StdioCollector {
            onStreamFinished: root.stream = root.parseAnswer(text)
        }
        onExited: code => {
            const asked = command[3]
            if (root.streamWanted === "")
                return
            if (root.streamWanted !== asked)
                root.resolveVideo(root.streamWanted)
            else if (code !== 0)
                root.stream = { key: asked, ok: false, error: "The stream helper failed" }
        }
    }

    Process {
        id: subtitleProc

        stdout: StdioCollector {
            onStreamFinished: root.subtitleData = root.parseAnswer(text)
        }
        onExited: {
            if (root.subtitleWanted !== "" && root.subtitleWanted !== command[3])
                root.loadSubtitle(root.subtitleWanted)
        }
    }

    // ---- the script ----

    function enqueue(args) {
        queue = queue.concat([args])
        runNext()
    }

    function runNext() {
        if (storeProc.running || queue.length === 0)
            return
        const args = queue[0]
        queue = queue.slice(1)
        storeProc.command = ["python3", script].concat(args)
        storeProc.running = true
    }

    // Every command answers with the whole state. While more commands are
    // waiting, an answer is out of date by the time it arrives (it would undo
    // a click shown a moment ago), so only the last one is used.
    function apply(text, fromQueue, wasAdd) {
        let data
        try {
            data = JSON.parse(text)
        } catch (e) {
            if (wasAdd)
                adding = false
            return
        }
        if (wasAdd)
            adding = false
        if (data.ok === false) {
            error = data.error || "Something went wrong"
            return
        }
        error = ""
        if (wasAdd)
            addedCount++
        if (fromQueue && queue.length > 0)
            return
        feeds = data.feeds || []
        groups = data.groups || []
        posts = data.posts || []
        settings = data.settings || ({})
        lastRefresh = data.lastRefresh || 0
        if (!loaded) {
            loaded = true
            const saved = settings.lastGroup || ""
            if (saved === "" || saved === "none" || groups.some(g => g.id === saved))
                group = saved
        }
        // A group that no longer exists cannot be the filter.
        if (group !== "" && group !== "none" && !groups.some(g => g.id === group))
            group = ""
    }

    Process {
        id: storeProc

        stdout: StdioCollector {
            onStreamFinished: root.apply(text, true, storeProc.command[2] === "add-feed")
        }
        onExited: {
            if (root.queue.length > 0)
                root.runNext()
        }
    }

    Process {
        id: refreshProc

        stdout: StdioCollector {
            onStreamFinished: {
                root.refreshing = false
                // A click still waiting would be undone by this answer; ask
                // again once the queue has run.
                if (storeProc.running || root.queue.length > 0)
                    root.enqueue(["state"])
                else
                    root.apply(text, false)
            }
        }
        onExited: root.refreshing = false
    }

    Process {
        id: articleProc

        stdout: StdioCollector {
            onStreamFinished: root.applyArticle(text)
        }
        onExited: {
            if (root.articleLoading && root.articlePostId === root.articleRequestId) {
                root.articleLoading = false
                if (root.articleError === "")
                    root.articleError = "Could not read article text from this source"
            }
            root.articleRequestId = ""
            if (root.pendingArticleId !== "")
                root.requestArticle(root.pendingArticleId)
        }
    }

    Process {
        id: transcriptProc

        stdout: SplitParser {
            onRead: line => root.handleTranscriptLine(line)
        }
        stderr: SplitParser {
            onRead: line => root.handleTranscriptStderr(line)
        }
        onExited: code => root.handleTranscriptExit(code)
    }

    Process {
        id: downloadProc

        stdout: SplitParser {
            onRead: line => root.handleDownloadLine(line)
        }
        stderr: SplitParser {
            onRead: line => root.handleDownloadStderr(line)
        }
        onExited: code => root.handleDownloadExit(code)
    }

    // Feeds are fetched when they are older than the chosen interval.
    Timer {
        interval: 60000
        repeat: true
        running: root.feeds.length > 0 && root.autoRefresh && root.refreshMinutes > 0
        triggeredOnStart: true
        onTriggered: {
            if (Date.now() - root.lastRefresh >= root.refreshMinutes * 60000)
                root.refresh()
        }
    }

    // Posts left unread for too long are marked read (the script decides).
    Timer {
        interval: 300000
        repeat: true
        running: root.autoReadHours > 0
        onTriggered: root.enqueue(["sweep"])
    }

    Component.onCompleted: enqueue(["state"])
}
