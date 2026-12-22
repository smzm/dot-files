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
    readonly property string script: Quickshell.shellPath("popups/feeds/scripts/rss-ctl.py")
    readonly property alias articleProcess: articleProc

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
            title: title || "", url: url || "", content: "", engine: "", note: "",
            blocks: [], image: "", media: [], author: "", site: "", minutes: 0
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
        clearTweetVideo()
        articlePostId = post.id
        articleError = ""
        articleLoading = true
        article = emptyArticle(post.title || "Article", post.link || "")
        if (!post.link) {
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
            content: data.content || "",
            engine: data.engine || "",
            note: data.note || "",
            blocks: Array.isArray(data.blocks) && data.blocks.length > 0
                ? data.blocks : Feeds.paragraphs(data.content),
            image: data.image || "",
            media: Array.isArray(data.media) ? data.media : [],
            author: data.author || "",
            site: data.site || "",
            minutes: data.minutes || 0
        }
    }

    function closeArticle() {
        clearTweetVideo()
        articlePostId = ""
        pendingArticleId = ""
        articleLoading = false
        articleError = ""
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
