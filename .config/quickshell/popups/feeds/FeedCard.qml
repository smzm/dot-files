import QtQuick
import QtQuick.Effects
import QtMultimedia
import Quickshell.Widgets
import "Feeds.js" as Feeds
import "../../common/PersianCalendar.js" as PC
import "../../common"

// The feed reader card of the shared popup.
//
// Reading: a group selector and unread filter sit above the posts, newest first.
// Scrolling the mouse wheel over the group selector steps through the
// categories (All Posts, each group, Ungrouped); scrolling the post list
// only scrolls the posts and never changes the category.
// Click a post to read it in the popup (it is marked read; see the reader
// below: Vazirmatn and right-to-left layout per paragraph, text size A-/A+,
// arrow and page keys to scroll), right-click to flip
// its read state. Each row starts with the site's favicon.
// With "Mark as read when scrolled past" on (Manage page), posts that scroll
// off the top of the list are marked read.
// Persian, Arabic and Hebrew titles are laid out right to left, and their
// icon moves to the right with them.
//
// Managing (the sliders button): add a feed or a site address, make groups,
// move feeds between them, rename or remove a feed, and choose when posts
// are marked read by themselves.
//
// Hovering never takes the keyboard: the popup window only asks for it once
// a box is clicked, and it stays open while one has focus.
Rectangle {
    id: card

    property bool active: false
    property string screenName: ""
    property bool managing: false
    // The feed whose details are open on the manage page.
    property string openFeed: ""
    // The group a feed being added will join.
    property string addGroup: ""
    // Re-read on a timer so "5m" labels keep up.
    property double now: Date.now()
    readonly property bool articleVisible: FeedData.articlePostId !== ""
    readonly property var articlePost: FeedData.postMap[FeedData.articlePostId] || null
    readonly property var articleFeed: articlePost ? FeedData.feedMap[articlePost.feed] || null : null

    // What the reader shows above the text.
    readonly property string articleHeadline: articlePost && articlePost.title
        ? articlePost.title : (FeedData.article.title || "Article")
    readonly property bool articleRtl: Feeds.isRtl(articleHeadline)
    readonly property var articleBlocks: FeedData.article.blocks || []
    readonly property var articleMedia: FeedData.article.media || []
    // Posts from X are shown as the tweet itself: author, text and media.
    readonly property bool articleIsTweet: FeedData.article.engine === "post"
    readonly property bool articleIsVideo: FeedData.article.engine === "youtube"
    readonly property bool articleIsPodcast: FeedData.article.engine === "podcast"
    readonly property bool articleHasContent: articleIsTweet || articleIsPodcast || articleBlocks.length > 0
    readonly property string articleAuthorName: {
        const title = FeedData.article.author || (articleFeed ? articleFeed.title : "") || ""
        const handle = articleFeed && articleFeed.handle ? String(articleFeed.handle) : ""
        const suffix = handle ? " (@" + handle + ")" : ""
        if (suffix !== "" && title.toLocaleLowerCase().endsWith(suffix.toLocaleLowerCase()))
            return title.slice(0, title.length - suffix.length)
        return title || (handle ? "@" + handle : "Post")
    }
    readonly property string articleAuthorHandle: articleFeed && articleFeed.handle
        ? "@" + articleFeed.handle : ""
    readonly property string articleDate: {
        if (!articlePost || !articlePost.date)
            return ""
        const d = new Date(articlePost.date)
        if (articleRtl) {
            const j = PC.toJalaliDate(d)
            return PC.toPersianDigits(j.jd) + " " + PC.MONTHS[j.jm - 1] + " " + PC.toPersianDigits(j.jy)
        }
        return Qt.formatDate(d, "d MMM yyyy")
    }
    readonly property string articleReadTime: {
        if (articleIsTweet)
            return ""
        const m = FeedData.article.minutes || 0
        if (m <= 0)
            return ""
        return articleRtl ? PC.toPersianDigits(m) + " \u062F\u0642\u06CC\u0642\u0647 \u0645\u0637\u0627\u0644\u0639\u0647"
            : m + " min read"
    }

    // The box that has the keyboard, if any (see Field).
    property Item focusedField: null
    // Keeps the popup open while a box has focus.
    readonly property bool typing: (focusedField !== null && focusedField.focused)
        || folderSheet.typing

    signal closeRequested()

    // For the tests.
    readonly property alias postList: list
    readonly property alias autoRefreshSwitch: autoRefreshToggle
    readonly property alias scrollReadSwitch: scrollReadToggle
    readonly property alias lightpandaSwitch: lightpandaToggle
    readonly property alias imagesSwitch: imagesToggle
    readonly property alias addBox: addField
    readonly property alias scopePickerControl: scopeSelectorButton
    readonly property alias scopeMenuPanel: scopeMenu
    readonly property alias scopeAllOption: allPostsOption
    readonly property alias scopeGroupOptions: groupScopeOptions
    readonly property alias articleTitleLabel: articleTitle
    readonly property alias podcastPlayer: podcast
    readonly property alias transcriptPanel: transcriptView
    readonly property string scopeLabel: FeedData.group === "" ? "All Posts"
        : FeedData.group === "none" ? "Ungrouped"
        : (FeedData.groupName(FeedData.group) || "All Posts")

    readonly property int pad: 16
    implicitWidth: 400
    implicitHeight: 560
    radius: 18
    color: Theme.bg
    border.width: 1
    border.color: Theme.border

    // The scopes the selector can step through, in menu order.
    readonly property var scopeIds: {
        const ids = [""]
        for (const g of FeedData.groups)
            ids.push(g.id)
        if (FeedData.groups.length > 0 && FeedData.hasUngrouped)
            ids.push("none")
        return ids
    }

    // Move to the next (+1) or previous (-1) category. Stops at both ends.
    function stepScope(dir) {
        const ids = scopeIds
        const at = Math.max(0, ids.indexOf(FeedData.group))
        const to = Math.max(0, Math.min(ids.length - 1, at + dir))
        if (to !== at)
            FeedData.setGroup(ids[to])
    }

    // Scroll the open article to `y` (clamped), easing there.
    function scrollArticleTo(y) {
        const max = Math.max(0, articleScroll.contentHeight - articleScroll.height)
        scrollAnim.stop()
        scrollAnim.from = articleScroll.contentY
        scrollAnim.to = Math.max(0, Math.min(max, y))
        scrollAnim.start()
    }

    function scrollArticleBy(dy) {
        scrollArticleTo((scrollAnim.running ? scrollAnim.to : articleScroll.contentY) + dy)
    }

    onManagingChanged: {
        if (managing)
            FeedData.loadFolders()
        else
            folderSheet.close()
    }

    function reset() {
        if (!typing) {
            managing = false
            openFeed = ""
            if (!card.articleIsPodcast)
                FeedData.closeArticle()
        }
        now = Date.now()
    }

    function openManage(focusAdd) {
        managing = true
        if (focusAdd)
            Qt.callLater(() => addField.forceFocus())
    }

    function blurField() {
        if (focusedField)
            focusedField.blur()
    }

    function submitFeed() {
        if (addField.text.trim() === "" || FeedData.adding)
            return
        FeedData.addFeed(addField.text, card.addGroup)
    }

    function submitGroup() {
        if (newGroupField.text.trim() === "")
            return
        FeedData.addGroup(newGroupField.text)
        newGroupField.text = ""
    }

    onActiveChanged: {
        if (active) {
            now = Date.now()
            Qt.callLater(noteVisible)
            // Opening the feed reader checks every feed for new posts when
            // automatic fetching is switched on.
            if (FeedData.autoRefresh)
                FeedData.refresh()
        } else {
            seenIds = ({})
            FeedData.releaseHeld()
            blurField()
            // purgeVideo() also empties the article, so an open podcast
            // must skip both or its player is destroyed.
            if (!card.articleIsPodcast) {
                FeedData.closeArticle()
                FeedData.purgeVideo()
            }
        }
    }

    Connections {
        target: FeedData

        function onShownChanged() { card.sync() }
        function onArticlePostIdChanged() {
            scrollAnim.stop()
            articleScroll.contentY = 0
        }
        // A feed went in: the address box is ready for the next one.
        function onAddedCountChanged() { addField.text = "" }
    }

    Component.onCompleted: sync()

    Timer {
        interval: 30000
        repeat: true
        running: card.active
        onTriggered: card.now = Date.now()
    }

    Shortcut {
        sequence: "Escape"
        enabled: card.active
        onActivated: {
            if (card.typing)
                card.blurField()
            else if (filters.scopeMenuOpen)
                filters.scopeMenuOpen = false
            else if (youtube.menu !== "")
                youtube.menu = ""
            else if (folderSheet.what !== "")
                folderSheet.close()
            else if (card.articleVisible && !card.articleIsPodcast)
                FeedData.closeArticle()
            else if (card.managing)
                card.managing = false
            else
                card.closeRequested()
        }
    }

    // Keyboard reading: arrows and page keys scroll the open article.
    Shortcut { sequence: "Down"; enabled: card.active && card.articleVisible && !card.typing; onActivated: card.scrollArticleBy(64) }
    Shortcut { sequence: "Up"; enabled: card.active && card.articleVisible && !card.typing; onActivated: card.scrollArticleBy(-64) }
    Shortcut { sequence: "PgDown"; enabled: card.active && card.articleVisible && !card.typing; onActivated: card.scrollArticleBy(articleScroll.height * 0.9) }
    Shortcut { sequence: "PgUp"; enabled: card.active && card.articleVisible && !card.typing; onActivated: card.scrollArticleBy(-articleScroll.height * 0.9) }
    Shortcut { sequence: "Home"; enabled: card.active && card.articleVisible && !card.typing; onActivated: card.scrollArticleTo(0) }
    Shortcut { sequence: "End"; enabled: card.active && card.articleVisible && !card.typing; onActivated: card.scrollArticleTo(articleScroll.contentHeight) }

    // Video keys, while a video is open.
    readonly property bool videoKeys: active && articleVisible && articleIsVideo && !managing && !typing
    Shortcut { sequence: "Space"; enabled: card.videoKeys; onActivated: youtube.togglePlayback() }
    Shortcut { sequence: "Left"; enabled: card.videoKeys; onActivated: youtube.seekBy(-5) }
    Shortcut { sequence: "Right"; enabled: card.videoKeys; onActivated: youtube.seekBy(5) }
    Shortcut { sequence: "M"; enabled: card.videoKeys; onActivated: youtube.toggleMute() }
    Shortcut { sequence: "C"; enabled: card.videoKeys; onActivated: youtube.toggleSubtitles() }
    Shortcut { sequence: "F"; enabled: card.videoKeys && youtube.started; onActivated: youtube.toggleFullscreen() }

    // Podcast keys, while an episode is open.
    readonly property bool podcastKeys: active && articleVisible && articleIsPodcast && !managing && !typing
    Shortcut { sequence: "Space"; enabled: card.podcastKeys; onActivated: podcast.togglePlayback() }
    Shortcut { sequence: "Left"; enabled: card.podcastKeys; onActivated: podcast.seekBy(-15) }
    Shortcut { sequence: "Right"; enabled: card.podcastKeys; onActivated: podcast.seekBy(30) }
    Shortcut { sequence: "M"; enabled: card.podcastKeys; onActivated: podcast.toggleMute() }

    // ---- the list's rows -----------------------------------------------------
    // The list model only changes when which posts are shown (or their order)
    // changes, never when one is merely read. Rows look their post up by id,
    // so marking one read repaints it without rebuilding the list or moving
    // the scroll position.
    ListModel { id: rows }
    property var rowIds: []
    property string lastView: ""

    function sync() {
        const ids = FeedData.shown.map(p => p.id)
        const view = FeedData.group + "|" + FeedData.unreadOnly
        let same = ids.length === rowIds.length
        for (let i = 0; same && i < ids.length; i++)
            same = ids[i] === rowIds[i]
        if (same)
            return
        const keep = list.contentY - list.originY
        rows.clear()
        for (const id of ids)
            rows.append({ pid: id })
        rowIds = ids
        if (view !== lastView) {
            lastView = view
            list.positionViewAtBeginning()
        } else {
            list.forceLayout()
            list.contentY = list.originY + keep
            list.returnToBounds()
        }
        Qt.callLater(noteVisible)
    }

    // ---- mark as read while scrolling (a setting on the manage page) ----
    // Only posts that were really on screen count, so ones a refresh pushed
    // above the view, or that a scrollbar jump skipped, are never marked unseen.
    property var seenIds: ({})

    // Remembers the rows now in view; returns the index of the top one.
    function noteVisible() {
        if (rows.count === 0)
            return -1
        let top = -1
        for (const dy of [4, 14, 30]) {
            top = list.indexAt(24, list.contentY + dy)
            if (top >= 0)
                break
        }
        if (top < 0)
            return -1
        let bottom = list.indexAt(24, list.contentY + list.height - 4)
        if (bottom < 0)
            bottom = rows.count - 1
        for (let i = top; i <= bottom && i < rows.count; i++)
            seenIds[rows.get(i).pid] = true
        return top
    }

    // Every seen, unread row that is now wholly above the top edge is read.
    function markScrolledPast() {
        if (!FeedData.markOnScroll || !active || managing || articleVisible)
            return
        const top = noteVisible()
        if (top <= 0)
            return
        const ids = []
        for (let i = 0; i < top; i++) {
            const pid = rows.get(i).pid
            const post = FeedData.postMap[pid]
            if (post && !post.read && seenIds[pid])
                ids.push(pid)
        }
        if (ids.length > 0)
            FeedData.markManyRead(ids)
    }

    Timer {
        id: scrollReadTimer
        interval: 300
        onTriggered: card.markScrolledPast()
    }

    Connections {
        target: list

        function onContentYChanged() {
            card.noteVisible()
            if (FeedData.markOnScroll)
                scrollReadTimer.restart()
        }
    }

    // ---- small pieces ----------------------------------------------------------

    // A rounded text box. `focused` and `blur()` let the card keep the popup
    // open while one is being typed in.
    component Field: Rectangle {
        id: fld

        property alias text: input.text
        property string placeholder: ""
        property int maxLength: 200
        readonly property bool focused: input.activeFocus
        signal accepted()

        function forceFocus() { input.forceActiveFocus() }
        function blur() { input.focus = false }

        implicitHeight: 34
        radius: 10
        color: Theme.surface
        border.width: 1
        border.color: focused ? Theme.accent : Theme.border

        Behavior on border.color { ColorAnimation { duration: 110 } }

        onFocusedChanged: {
            if (focused)
                card.focusedField = fld
            else if (card.focusedField === fld)
                card.focusedField = null
        }

        TextInput {
            id: input

            anchors { fill: parent; leftMargin: 11; rightMargin: 11 }
            verticalAlignment: TextInput.AlignVCenter
            color: Theme.text
            selectionColor: Theme.accent
            selectedTextColor: Theme.text
            font.family: Feeds.needsPersianFont(text) ? Theme.persianFont : Theme.font
            font.pixelSize: 12 * Theme.fontScale
            maximumLength: fld.maxLength
            selectByMouse: true
            clip: true

            Keys.onReturnPressed: fld.accepted()
            Keys.onEnterPressed: fld.accepted()
        }

        Text {
            anchors { fill: parent; leftMargin: 11; rightMargin: 11 }
            verticalAlignment: Text.AlignVCenter
            visible: input.text === "" && input.preeditText === ""
            text: fld.placeholder
            elide: Text.ElideRight
            color: Theme.textMuted
            opacity: 0.7
            font.family: Theme.font
            font.pixelSize: 12 * Theme.fontScale
        }
    }

    // The site a post came from: its own icon, or a coloured letter until
    // (or unless) the icon is there.
    component SourceIcon: Item {
        id: si

        property var feed: null
        property real size: 20

        width: size
        height: size

        Rectangle {
            anchors.fill: parent
            radius: si.size * 0.3
            visible: img.status !== Image.Ready
            color: Qt.hsla(Feeds.hue(si.feed ? si.feed.title : ""), 0.45, 0.4, 1)

            Text {
                anchors.centerIn: parent
                text: Feeds.initial(si.feed ? si.feed.title : "")
                color: "#FFFFFF"
                font.family: Feeds.needsPersianFont(text) ? Theme.persianFont : Theme.font
                font.pixelSize: si.size * 0.55
                font.weight: Font.Bold
            }
        }

        Image {
            id: img

            anchors.fill: parent
            visible: status === Image.Ready
            source: si.feed && si.feed.icon ? "file://" + si.feed.icon : ""
            sourceSize: Qt.size(64, 64)
            fillMode: Image.PreserveAspectFit
            asynchronous: true
            smooth: true
            mipmap: true
        }
    }

    // A photo, video or animated GIF attached to a tweet, shown inline in
    // the reader. Videos start paused on their poster and gain a seek bar,
    // time, volume and fullscreen controls.
    component TweetMedia: Item {
        id: mediaRoot

        property var media: null
        property bool started: false
        property real pendingSeekMs: -1
        property string screenName: ""
        property real cellWidth: 0
        property real minHeight: 130
        property real maxHeight: 520
        property bool live: true

        readonly property string kind: media && media.type ? String(media.type) : "photo"
        readonly property bool isVideo: kind === "video" || kind === "animated_gif"
        readonly property bool isGif: kind === "animated_gif"
        readonly property bool hasControls: kind === "video"
        readonly property string videoUrl: media && media.url ? String(media.url) : ""
        readonly property string poster: {
            if (!media)
                return ""
            if (isVideo)
                return media.poster ? String(media.poster) : ""
            return media.url ? String(media.url) : ""
        }
        readonly property real ratio: {
            const w = Number(media && media.width) || 0
            const h = Number(media && media.height) || 0
            return w > 0 && h > 0 ? w / h : 16 / 9
        }
        readonly property real frameHeight: Math.round(Math.max(minHeight, Math.min(maxHeight, width / ratio)))
        readonly property bool playing: player.playbackState === MediaPlayer.PlayingState
        readonly property bool sourceReady: started
            && (player.mediaStatus === MediaPlayer.LoadedMedia
                || player.mediaStatus === MediaPlayer.BufferedMedia
                || player.mediaStatus === MediaPlayer.BufferingMedia
                || player.mediaStatus === MediaPlayer.StalledMedia
                || player.mediaStatus === MediaPlayer.EndOfMedia)
        readonly property real positionMs: pendingSeekMs >= 0
            ? pendingSeekMs : player.position
        readonly property real durationMs: player.duration > 0
            ? player.duration : (Number(media && media.duration) || 0)
        readonly property real volume: audio.volume
        readonly property bool muted: audio.muted
        readonly property bool fullscreen: FeedData.videoFullscreen
            && FeedData.videoController === mediaRoot
        readonly property bool controlsShown: hasControls
            && (mediaHover.hovered || !playing || !started || videoControls.busy)

        function startPlayback() {
            if (!isVideo)
                return
            if (!started) {
                started = true
                player.source = videoUrl
                player.play()
            }
        }

        function togglePlayback() {
            if (!isVideo)
                return
            if (!started) {
                startPlayback()
            } else if (player.playbackState === MediaPlayer.PlayingState) {
                player.pause()
            } else {
                if (player.mediaStatus === MediaPlayer.EndOfMedia
                        && (durationMs <= 0 || player.position >= durationMs - 100)) {
                    pendingSeekMs = -1
                    player.position = 0
                }
                player.play()
            }
        }

        function seekTo(ms) {
            if (!isVideo || durationMs <= 0)
                return
            const target = Math.max(0, Math.min(durationMs, Number(ms) || 0))
            // Before the media is loaded (or while it is still loading) a
            // position assignment is lost, so remember it and apply it once
            // the player reports loaded/buffered media.
            if (!sourceReady) {
                pendingSeekMs = target
                return
            }
            pendingSeekMs = -1
            player.position = target
        }

        function setVolume(value) {
            const next = Math.max(0, Math.min(1, Number(value) || 0))
            audio.volume = next
            if (next > 0)
                audio.muted = false
        }

        function toggleMute() {
            audio.muted = !audio.muted
        }

        // GIFs are silent loops, not something to pause.
        readonly property bool mediaActive: isVideo && !isGif && playing
        function mediaPause() { if (mediaActive) togglePlayback() }
        function mediaResume() { if (started && !playing) togglePlayback() }
        Component.onCompleted: FeedData.addPlayer(mediaRoot)
        Component.onDestruction: FeedData.removePlayer(mediaRoot)

        function toggleFullscreen() {
            if (fullscreen) {
                FeedData.exitTweetVideoFullscreen()
                return
            }
            FeedData.enterTweetVideoFullscreen(mediaRoot, mediaRoot.screenName)
        }

        width: cellWidth > 0 ? cellWidth : (parent ? parent.width : 0)
        height: frameHeight

        onLiveChanged: {
            if (!live) {
                player.stop()
                player.source = ""
                mediaRoot.started = false
                mediaRoot.pendingSeekMs = -1
            }
        }

        // A closed popup shows nothing: drop the video unless it is fullscreen.
        Connections {
            target: card
            function onActiveChanged() {
                if (!card.active && !mediaRoot.fullscreen) {
                    player.stop()
                    player.source = ""
                    mediaRoot.started = false
                    mediaRoot.pendingSeekMs = -1
                }
            }
        }

        onMediaChanged: {
            player.stop()
            player.source = ""
            mediaRoot.started = false
            mediaRoot.pendingSeekMs = -1
        }

        HoverHandler {
            id: mediaHover
            enabled: mediaRoot.isVideo
            cursorShape: mediaRoot.isVideo ? Qt.PointingHandCursor : Qt.ArrowCursor
        }

        ClippingRectangle {
            anchors.fill: parent
            radius: 14
            color: "#0B0B0C"

            // The poster (or the photo itself) sits under the video output.
            Image {
                id: posterImage

                anchors.fill: parent
                visible: !mediaRoot.started || !mediaRoot.isVideo
                source: mediaRoot.poster
                sourceSize.width: 1000
                fillMode: Image.PreserveAspectFit
                asynchronous: true
                smooth: true
                mipmap: true
            }

            VideoOutput {
                id: videoOut

                anchors.fill: parent
                visible: mediaRoot.started
                fillMode: VideoOutput.PreserveAspectFit
            }

            MediaPlayer {
                id: player

                // Fullscreen moves the same player to the overlay surface.
                // Keep drawing inline until that surface has actually been
                // claimed, so there is no black frame during the hand-off.
                videoOutput: mediaRoot.fullscreen && FeedData.videoSurface
                    ? FeedData.videoSurface : videoOut
                audioOutput: AudioOutput {
                    id: audio
                    volume: 0.9
                }
                loops: mediaRoot.isGif ? MediaPlayer.Infinite : 1

                onMediaStatusChanged: {
                    if (mediaRoot.pendingSeekMs >= 0
                            && (mediaStatus === MediaPlayer.LoadedMedia
                                || mediaStatus === MediaPlayer.BufferedMedia)) {
                        const target = mediaRoot.pendingSeekMs
                        mediaRoot.pendingSeekMs = -1
                        player.position = target
                    }
                }
            }

            // Play/pause and the whole surface can be clicked.
            MouseArea {
                id: mediaMouse

                anchors.fill: parent
                enabled: mediaRoot.isVideo
                hoverEnabled: mediaRoot.isVideo
                cursorShape: mediaRoot.isVideo ? Qt.PointingHandCursor : Qt.ArrowCursor
                onClicked: mediaRoot.togglePlayback()
                onWheel: wheel => { wheel.accepted = false }
            }

            // GIF badge (videos show their duration in the controls).
            Rectangle {
                visible: mediaRoot.isGif
                anchors { left: parent.left; bottom: parent.bottom; margins: 10 }
                width: label.implicitWidth + 14
                height: 22
                radius: 7
                color: "#B3000000"

                Text {
                    id: label
                    anchors.centerIn: parent
                    text: "GIF"
                    color: "#FFFFFF"
                    font.family: Theme.font
                    font.pixelSize: 9 * Theme.fontScale
                    font.weight: Font.DemiBold
                }
            }

            // Big play mark while paused.
            Rectangle {
                anchors.centerIn: parent
                width: 54
                height: 54
                radius: 27
                color: "#A6000000"
                visible: mediaRoot.isVideo && (!mediaRoot.playing || !mediaRoot.started)
                    && !videoControls.busy
                opacity: visible ? 1 : 0

                Icon {
                    anchors.centerIn: parent
                    name: mediaRoot.playing ? "pause" : "play"
                    size: 22
                    color: "#FFFFFF"
                }

                Behavior on opacity { NumberAnimation { duration: 140 } }
            }

            TweetVideoControls {
                id: videoControls

                anchors { left: parent.left; right: parent.right; bottom: parent.bottom }
                controller: mediaRoot
                visible: mediaRoot.hasControls
                opacity: mediaRoot.controlsShown ? 1 : 0

                Behavior on opacity { NumberAnimation { duration: 160 } }
            }
        }

        Rectangle {
            anchors.fill: parent
            radius: 14
            color: "transparent"
            border.width: 1
            border.color: Theme.border
        }
    }

    // A tweet's photos and videos in the familiar layout: one attachment at
    // full width, otherwise pairs side by side, with an odd last item full
    // width. Every attachment is shown.
    component TweetGallery: Column {
        id: gallery

        property var items: []
        property bool live: true
        property string screenName: ""
        readonly property real gap: 6

        readonly property var rows: {
            const list = Array.isArray(items) ? items : []
            const out = []
            let i = 0
            while (i < list.length) {
                const left = list.length - i
                if (left === 1 || left === 3) {
                    out.push({ full: true, a: list[i], b: null })
                    i += 1
                } else {
                    out.push({ full: false, a: list[i], b: i + 1 < list.length ? list[i + 1] : null })
                    i += 2
                }
            }
            return out
        }

        width: parent ? parent.width : 0
        spacing: gap

        Repeater {
            model: gallery.rows

            delegate: Item {
                id: rowItem

                required property var modelData
                readonly property real cellWidth: modelData.b
                    ? Math.floor((gallery.width - gallery.gap) / 2)
                    : gallery.width

                width: gallery.width
                height: Math.max(left.height, right.visible ? right.height : 0)

                TweetMedia {
                    id: left
                    media: rowItem.modelData.a
                    screenName: gallery.screenName
                    cellWidth: rowItem.cellWidth
                    maxHeight: rowItem.modelData.b ? 360 : 520
                    live: gallery.live
                }

                TweetMedia {
                    id: right
                    visible: !!rowItem.modelData.b
                    x: rowItem.cellWidth + gallery.gap
                    media: rowItem.modelData.b
                    screenName: gallery.screenName
                    cellWidth: rowItem.cellWidth
                    maxHeight: 360
                    live: gallery.live
                }
            }
        }
    }

    // A row in the feed-scope drop-down.
    component ScopeOption: Item {
        id: option

        property string label: ""
        property string scopeId: ""
        property bool selected: false
        signal chosen(string value)

        height: 30

        Rectangle {
            anchors.fill: parent
            radius: 7
            color: option.selected ? "#330A84FF"
                : optionMouse.containsMouse ? Theme.surfaceHover : "transparent"

            Text {
                anchors { left: parent.left; leftMargin: 9; right: parent.right; rightMargin: 9; verticalCenter: parent.verticalCenter }
                text: option.label
                elide: Text.ElideRight
                color: option.selected ? Theme.text : Theme.textMuted
                font.family: Feeds.needsPersianFont(option.label) ? Theme.persianFont : Theme.font
                font.pixelSize: 11 * Theme.fontScale
                font.weight: option.selected ? Font.DemiBold : Font.Normal
            }
        }

        MouseArea {
            id: optionMouse
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: option.chosen(option.scopeId)
        }
    }

    // A group's pill: its name and how many posts are unread in it.
    component GroupChip: Rectangle {
        id: pill

        property string label: ""
        property int count: 0
        property bool selected: false
        signal clicked()

        implicitHeight: 28
        implicitWidth: pillRow.implicitWidth + 22
        radius: 9
        antialiasing: true
        color: selected ? "#330A84FF" : pillMouse.containsMouse ? Theme.surfaceHover : Theme.surface
        border.width: 1
        border.color: selected ? Theme.accent : "transparent"

        Behavior on color { ColorAnimation { duration: 110 } }

        Row {
            id: pillRow
            anchors.centerIn: parent
            spacing: 6

            Text {
                anchors.verticalCenter: parent.verticalCenter
                text: pill.label
                color: pill.selected ? Theme.text : Theme.textMuted
                font.family: Feeds.needsPersianFont(pill.label) ? Theme.persianFont : Theme.font
                font.pixelSize: 11 * Theme.fontScale
            }

            Text {
                anchors.verticalCenter: parent.verticalCenter
                visible: pill.count > 0
                text: pill.count > 99 ? "99+" : pill.count
                color: pill.selected ? Theme.accent : Theme.textMuted
                font.family: Theme.font
                font.pixelSize: 10 * Theme.fontScale
                font.weight: Font.Bold
            }
        }

        MouseArea {
            id: pillMouse
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: pill.clicked()
        }
    }

    component SectionLabel: Text {
        color: Theme.textMuted
        font.family: Theme.font
        font.pixelSize: 10 * Theme.fontScale
        font.weight: Font.Bold
        font.letterSpacing: 1.2
        opacity: 0.8
    }

    // ---- header ---------------------------------------------------------------
    readonly property string hint: refreshBtn.hovered ? "Refresh now"
        : markBtn.hovered ? (FeedData.group === "" ? "Mark all as read"
            : FeedData.group === "none" ? "Mark ungrouped as read"
            : "Mark \u201C" + FeedData.groupName(FeedData.group) + "\u201D as read")
        : manageBtn.hovered ? "Manage feeds"
        : ""

    readonly property string subtitle: {
        if (managing) {
            const f = FeedData.feeds.length
            const g = FeedData.groups.length
            return f + (f === 1 ? " feed" : " feeds") + " \u00B7 " + g + (g === 1 ? " group" : " groups")
        }
        if (FeedData.feeds.length === 0)
            return "No feeds yet"
        if (FeedData.refreshing)
            return "Refreshing\u2026"
        const head = FeedData.unread > 0 ? FeedData.unread + " unread" : "All caught up"
        return FeedData.lastRefresh > 0
            ? head + " \u00B7 updated " + Feeds.ago(FeedData.lastRefresh, card.now) : head
    }

    Item {
        id: header

        x: card.pad
        y: card.pad
        width: parent.width - card.pad * 2
        height: 32

        Rectangle {
            id: badge

            width: 32
            height: 32
            radius: 10
            color: "#330A84FF"

            Icon {
                anchors.centerIn: parent
                name: "rss"
                size: 17
                strokeWidth: 2
                color: Theme.accent
            }

            Rectangle {
                visible: FeedData.unread > 0 && !card.managing
                width: 8
                height: 8
                radius: 4
                color: Theme.accent
                border.width: 1.5
                border.color: Theme.bg
                anchors { right: parent.right; top: parent.top; rightMargin: -2; topMargin: -2 }
            }
        }

        Column {
            anchors { left: badge.right; leftMargin: 10; right: buttons.left; rightMargin: 8; verticalCenter: parent.verticalCenter }
            spacing: 1

            Text {
                text: card.managing ? "Manage feeds" : "Feeds"
                color: Theme.text
                font.family: Theme.font
                font.pixelSize: 14 * Theme.fontScale
                font.weight: Font.DemiBold
            }

            Text {
                width: parent.width
                text: card.hint !== "" ? card.hint : card.subtitle
                elide: Text.ElideRight
                color: card.hint !== "" ? Theme.accent : Theme.textMuted
                font.family: Theme.font
                font.pixelSize: 10 * Theme.fontScale

                Behavior on color { ColorAnimation { duration: 120 } }
            }
        }

        Row {
            id: buttons

            anchors { right: parent.right; verticalCenter: parent.verticalCenter }
            spacing: 2

            IconButton {
                id: refreshBtn
                opacity: !card.managing && !card.articleVisible ? (enabled ? 1 : 0.35) : 0
                visible: opacity > 0.01
                Behavior on opacity { NumberAnimation { duration: 180 } }
                size: 30
                iconSize: 15
                icon: FeedData.refreshing ? "spinner" : "retry"
                spinning: FeedData.refreshing
                enabled: FeedData.feeds.length > 0 && !FeedData.refreshing
                onClicked: FeedData.refresh()
            }

            IconButton {
                id: markBtn
                opacity: !card.managing && !card.articleVisible ? (enabled ? 1 : 0.35) : 0
                visible: opacity > 0.01
                Behavior on opacity { NumberAnimation { duration: 180 } }
                size: 30
                iconSize: 16
                icon: "checkall"
                enabled: FeedData.unreadIn(FeedData.group) > 0
                onClicked: FeedData.markAllRead()
            }

            IconButton {
                id: manageBtn
                opacity: !card.articleVisible ? (enabled ? 1 : 0.35) : 0
                visible: opacity > 0.01
                Behavior on opacity { NumberAnimation { duration: 180 } }
                size: 30
                iconSize: 15
                tonal: card.managing
                icon: card.managing ? "back" : "sliders"
                iconColor: card.managing ? Theme.accent : Theme.text
                onClicked: {
                    card.blurField()
                    card.managing = !card.managing
                }
            }
        }
    }

    // ---- the two pages ----------------------------------------------------------
    Item {
        id: body

        x: card.pad
        y: header.y + header.height + 12
        width: parent.width - card.pad * 2
        height: parent.height - y - card.pad

        // ================= reading =================
        Item {
            id: reading

            anchors.fill: parent
            opacity: card.managing || card.articleVisible ? 0 : 1
            visible: opacity > 0.01

            Behavior on opacity { NumberAnimation { duration: 160 } }

            // Select the feed scope in one compact field. The independent
            // unread toggle narrows that scope without mixing group selection
            // with post read-state filtering.
            Item {
                id: filters
                z: 5

                property bool scopeMenuOpen: false
                width: parent.width
                height: 30

                function pickScope(id) {
                    FeedData.setGroup(id)
                    scopeMenuOpen = false
                }

                Rectangle {
                    id: scopeSelectorButton

                    anchors.left: parent.left
                    anchors.verticalCenter: parent.verticalCenter
                    width: parent.width - unreadToggle.width - 8
                    height: 28
                    radius: 9
                    color: filters.scopeMenuOpen || scopeMouse.containsMouse ? Theme.surfaceHover : Theme.surface
                    border.width: 1
                    border.color: filters.scopeMenuOpen ? Theme.accent : Theme.border

                    Behavior on color { ColorAnimation { duration: 110 } }
                    Behavior on border.color { ColorAnimation { duration: 110 } }

                    Row {
                        anchors.fill: parent
                        anchors.leftMargin: 10
                        anchors.rightMargin: 9
                        spacing: 7

                        Icon {
                            anchors.verticalCenter: parent.verticalCenter
                            name: "list"
                            size: 14
                            strokeWidth: 2
                            color: filters.scopeMenuOpen ? Theme.accent : Theme.textMuted
                        }

                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            width: Math.max(0, parent.width - 14 - 13
                                - scopeCount.implicitWidth - parent.spacing * 3)
                            text: card.scopeLabel
                            elide: Text.ElideRight
                            color: Theme.text
                            font.family: Feeds.needsPersianFont(text) ? Theme.persianFont : Theme.font
                            font.pixelSize: 11 * Theme.fontScale
                            font.weight: Font.DemiBold
                        }

                        Text {
                            id: scopeCount
                            anchors.verticalCenter: parent.verticalCenter
                            text: FeedData.postsInGroup > 99 ? "99+" : FeedData.postsInGroup
                            color: Theme.textMuted
                            font.family: Theme.font
                            font.pixelSize: 9 * Theme.fontScale
                            font.weight: Font.Bold
                        }

                        Icon {
                            anchors.verticalCenter: parent.verticalCenter
                            name: filters.scopeMenuOpen ? "chevronup" : "chevrondown"
                            size: 13
                            strokeWidth: 2.2
                            color: Theme.textMuted
                        }
                    }

                    MouseArea {
                        id: scopeMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: filters.scopeMenuOpen = !filters.scopeMenuOpen

                        // Scrolling over the selector (not the post list)
                        // steps through the categories, one per wheel notch.
                        property real wheelAcc: 0
                        onWheel: wheel => {
                            wheelAcc += wheel.angleDelta.y
                            while (Math.abs(wheelAcc) >= 120) {
                                card.stepScope(wheelAcc < 0 ? 1 : -1)
                                wheelAcc += wheelAcc < 0 ? 120 : -120
                            }
                            wheel.accepted = true
                        }
                    }
                }

                Rectangle {
                    id: unreadToggle

                    anchors.right: parent.right
                    anchors.verticalCenter: parent.verticalCenter
                    width: 116
                    height: 28
                    radius: 9
                    color: FeedData.unreadOnly ? "#330A84FF"
                        : unreadMouse.containsMouse ? Theme.surfaceHover : Theme.surface
                    border.width: 1
                    border.color: FeedData.unreadOnly ? Theme.accent : Theme.border

                    Behavior on color { ColorAnimation { duration: 110 } }
                    Behavior on border.color { ColorAnimation { duration: 110 } }

                    Row {
                        anchors.centerIn: parent
                        spacing: 6

                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            text: "Unread only"
                            color: FeedData.unreadOnly ? Theme.text : Theme.textMuted
                            font.family: Theme.font
                            font.pixelSize: 10 * Theme.fontScale
                            font.weight: FeedData.unreadOnly ? Font.DemiBold : Font.Normal
                        }

                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            text: FeedData.unreadIn(FeedData.group) > 99 ? "99+" : FeedData.unreadIn(FeedData.group)
                            color: FeedData.unreadOnly ? Theme.accent : Theme.textMuted
                            font.family: Theme.font
                            font.pixelSize: 9 * Theme.fontScale
                            font.weight: Font.Bold
                        }
                    }

                    MouseArea {
                        id: unreadMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            filters.scopeMenuOpen = false
                            FeedData.setSetting("unreadOnly", !FeedData.unreadOnly)
                        }
                    }
                }

                // The menu is an overlay above the list, so it remains fully
                // visible even when the feed list is scrolled underneath it.
                Rectangle {
                    id: scopeMenu

                    x: 0
                    y: 32
                    z: 20
                    width: scopeSelectorButton.width
                    height: Math.min(scopeOptions.implicitHeight + 8, 184)
                    radius: 10
                    visible: filters.scopeMenuOpen
                    color: Theme.bg
                    border.width: 1
                    border.color: Theme.border

                    Flickable {
                        anchors.fill: parent
                        anchors.margins: 4
                        clip: true
                        contentWidth: width
                        contentHeight: scopeOptions.implicitHeight
                        boundsBehavior: Flickable.StopAtBounds
                        flickableDirection: Flickable.VerticalFlick

                        Column {
                            id: scopeOptions
                            width: parent.width
                            spacing: 2

                            ScopeOption {
                                id: allPostsOption
                                width: parent.width
                                label: "All Posts"
                                scopeId: ""
                                selected: FeedData.group === ""
                                onChosen: value => filters.pickScope(value)
                            }

                            Repeater {
                                id: groupScopeOptions
                                model: FeedData.groups

                                delegate: ScopeOption {
                                    required property var modelData
                                    width: parent.width
                                    label: modelData.name
                                    scopeId: modelData.id
                                    selected: FeedData.group === modelData.id
                                    onChosen: value => filters.pickScope(value)
                                }
                            }

                            ScopeOption {
                                visible: FeedData.groups.length > 0 && FeedData.hasUngrouped
                                width: parent.width
                                label: "Ungrouped"
                                scopeId: "none"
                                selected: FeedData.group === "none"
                                onChosen: value => filters.pickScope(value)
                            }
                        }
                    }
                }
            }

            ListView {
                id: list

                anchors {
                    left: parent.left; right: parent.right; bottom: parent.bottom
                    top: filters.visible ? filters.bottom : parent.top
                    topMargin: filters.visible ? 10 : 0
                }
                model: rows
                clip: true
                spacing: 2
                boundsBehavior: Flickable.StopAtBounds
                visible: count > 0

                delegate: Item {
                    id: row

                    required property string pid

                    readonly property var post: FeedData.postMap[pid] || ({ id: "", title: "", feed: "", read: true, date: 0, link: "" })
                    readonly property var feed: FeedData.feedMap[post.feed] || null
                    readonly property bool rtl: Feeds.isRtl(post.title)
                    // The icon sits at the start of the title: on the right
                    // for a right-to-left one, when that is switched on.
                    readonly property bool flip: rtl && FeedData.iconFollowsText
                    readonly property bool unread: !post.read
                    readonly property real inset: 10
                    readonly property real iconGap: 10
                    readonly property real iconSize: 20
                    readonly property real textStart: inset + iconSize + iconGap

                    width: list.width - 12
                    height: Math.max(50, 10 + title.height + 3 + meta.height + 10)

                    Rectangle {
                        anchors.fill: parent
                        radius: 10
                        color: rowMouse.containsMouse ? Theme.surface : "transparent"

                        Behavior on color { ColorAnimation { duration: 100 } }
                    }

                    SourceIcon {
                        id: icon
                        feed: row.feed
                        size: row.iconSize
                        x: row.flip ? row.width - row.inset - width : row.inset
                        y: 11
                        opacity: row.unread ? 1 : 0.5

                        Behavior on opacity { NumberAnimation { duration: 140 } }

                        Rectangle {
                            visible: row.unread
                            width: 8
                            height: 8
                            radius: 4
                            color: Theme.accent
                            border.width: 1.5
                            border.color: Theme.bg
                            x: row.flip ? -3 : parent.width - 5
                            y: -3
                        }
                    }

                    Text {
                        id: title

                        x: row.flip ? 12 : row.textStart
                        y: 9
                        width: row.width - row.textStart - 12
                        text: row.post.title
                        wrapMode: Text.Wrap
                        maximumLineCount: 2
                        elide: Text.ElideRight
                        horizontalAlignment: row.rtl ? Text.AlignRight : Text.AlignLeft
                        color: row.unread ? Theme.text : Theme.textMuted
                        font.family: Feeds.needsPersianFont(row.post.title) ? Theme.persianFont : Theme.font
                        font.pixelSize: 13 * Theme.fontScale
                        font.weight: row.unread ? Font.DemiBold : Font.Normal

                        Behavior on color { ColorAnimation { duration: 140 } }
                    }

                    // Source and age are separate pieces, so a Hebrew or
                    // Persian site name never reorders the time beside it.
                    Row {
                        id: meta

                        x: title.x
                        y: title.y + title.height + 3
                        width: title.width
                        spacing: 6
                        layoutDirection: row.rtl ? Qt.RightToLeft : Qt.LeftToRight
                        opacity: 0.75

                        Text {
                            width: Math.min(implicitWidth,
                                meta.width - dot.implicitWidth - age.implicitWidth - meta.spacing * 2)
                            text: row.feed ? row.feed.title : ""
                            elide: Text.ElideRight
                            color: Theme.textMuted
                            font.family: Feeds.needsPersianFont(text) ? Theme.persianFont : Theme.font
                            font.pixelSize: 10 * Theme.fontScale
                        }

                        Text {
                            id: dot
                            text: "\u00B7"
                            color: Theme.textMuted
                            font.family: Theme.font
                            font.pixelSize: 10 * Theme.fontScale
                        }

                        Text {
                            id: age
                            text: Feeds.ago(row.post.date, card.now)
                            color: Theme.textMuted
                            font.family: Theme.font
                            font.pixelSize: 10 * Theme.fontScale
                        }
                    }

                    MouseArea {
                        id: rowMouse

                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        acceptedButtons: Qt.LeftButton | Qt.RightButton
                        onClicked: mouse => {
                            if (mouse.button === Qt.RightButton)
                                FeedData.toggleRead(row.pid)
                            else {
                                filters.scopeMenuOpen = false
                                FeedData.open(row.post)
                            }
                        }
                    }

                    // Mark one read without opening it. It sits at the far
                    // end from the icon.
                    Rectangle {
                        id: quick

                        visible: row.unread && (rowMouse.containsMouse || quickMouse.containsMouse)
                        width: 22
                        height: 22
                        radius: 11
                        x: row.flip ? 6 : row.width - width - 6
                        y: 6
                        color: quickMouse.containsMouse ? Theme.surfaceHover : Theme.bg
                        border.width: 1
                        border.color: Theme.border

                        Icon {
                            anchors.centerIn: parent
                            name: "check"
                            size: 12
                            strokeWidth: 2.4
                            color: quickMouse.containsMouse ? Theme.accent : Theme.textMuted
                        }

                        MouseArea {
                            id: quickMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: FeedData.markRead(row.pid, true)
                        }
                    }
                }
            }

            SchedulerScrollBar {
                flickable: list
                visible: needed
                anchors { right: parent.right; top: list.top; bottom: list.bottom }
                topMargin: 2
                bottomMargin: 2
            }

            // ---- nothing to list ----
            Column {
                id: empty

                visible: !list.visible
                anchors.centerIn: parent
                width: parent.width - 40
                spacing: 10

                Rectangle {
                    anchors.horizontalCenter: parent.horizontalCenter
                    width: 52
                    height: 52
                    radius: 18
                    color: Theme.surface

                    Icon {
                        anchors.centerIn: parent
                        name: FeedData.feeds.length === 0 ? "rss" : "checkall"
                        size: 24
                        strokeWidth: 1.8
                        color: Theme.textMuted
                    }
                }

                Text {
                    width: parent.width
                    horizontalAlignment: Text.AlignHCenter
                    text: FeedData.feeds.length === 0 ? "No feeds yet"
                        : FeedData.unreadOnly && FeedData.posts.length > 0 ? "All caught up"
                        : "No posts here yet"
                    color: Theme.text
                    font.family: Theme.font
                    font.pixelSize: 14 * Theme.fontScale
                    font.weight: Font.DemiBold
                }

                Text {
                    width: parent.width
                    horizontalAlignment: Text.AlignHCenter
                    wrapMode: Text.Wrap
                    text: FeedData.feeds.length === 0 ? "Add a feed, a site address, a YouTube channel, or a public @X account."
                        : FeedData.unreadOnly && FeedData.posts.length > 0 ? "Nothing unread in this view."
                        : "Refresh to fetch the latest posts."
                    color: Theme.textMuted
                    font.family: Theme.font
                    font.pixelSize: 11 * Theme.fontScale
                }

                Button {
                    anchors.horizontalCenter: parent.horizontalCenter
                    implicitHeight: 34
                    kind: FeedData.feeds.length === 0 ? "primary" : "tonal"
                    label: FeedData.feeds.length === 0 ? "Add a feed" : "Show read posts"
                    icon: FeedData.feeds.length === 0 ? "plus" : ""
                    visible: FeedData.feeds.length === 0 || (FeedData.unreadOnly && FeedData.posts.length > 0)
                    onClicked: {
                        if (FeedData.feeds.length === 0)
                            card.openManage(true)
                        else
                            FeedData.setSetting("unreadOnly", false)
                    }
                }
            }
        }

        // ================= managing =================
        Item {
            id: manage

            anchors.fill: parent
            opacity: card.managing && !card.articleVisible ? 1 : 0
            visible: opacity > 0.01

            Behavior on opacity { NumberAnimation { duration: 160 } }

            Flickable {
                id: mflick

                anchors.fill: parent
                contentWidth: width
                contentHeight: mcol.height + 4
                clip: true
                boundsBehavior: Flickable.StopAtBounds
                flickableDirection: Flickable.VerticalFlick

                Column {
                    id: mcol

                    width: mflick.width - 14
                    spacing: 0

                    // ---- add a feed ----
                    SectionLabel { text: "ADD A FEED" }
                    Item { width: 1; height: 8 }

                    Row {
                        width: parent.width
                        spacing: 8

                        Field {
                            id: addField
                            width: parent.width - addButton.width - 8
                            placeholder: "Feed, website, YouTube channel, or @X"
                            maxLength: 500
                            onAccepted: card.submitFeed()
                        }

                        Button {
                            id: addButton
                            implicitHeight: 34
                            kind: "primary"
                            label: FeedData.adding ? "Adding\u2026" : "Add"
                            enabled: addField.text.trim() !== "" && !FeedData.adding
                            onClicked: card.submitFeed()
                        }
                    }

                    Item { visible: FeedData.groups.length > 0; width: 1; height: 8 }

                    Flow {
                        visible: FeedData.groups.length > 0
                        width: parent.width
                        spacing: 6

                        GroupChip {
                            label: "No group"
                            selected: card.addGroup === ""
                            onClicked: card.addGroup = ""
                        }

                        Repeater {
                            model: FeedData.groups

                            delegate: GroupChip {
                                required property var modelData

                                label: modelData.name
                                selected: card.addGroup === modelData.id
                                onClicked: card.addGroup = modelData.id
                            }
                        }
                    }

                    Item { visible: FeedData.error !== ""; width: 1; height: 8 }

                    Text {
                        visible: FeedData.error !== ""
                        width: parent.width
                        wrapMode: Text.Wrap
                        text: FeedData.error
                        color: Theme.critical
                        font.family: Theme.font
                        font.pixelSize: 11 * Theme.fontScale
                    }

                    Item { width: 1; height: 22 }

                    // ---- groups ----
                    SectionLabel { text: "GROUPS" }
                    Item { width: 1; height: 8 }

                    Repeater {
                        model: FeedData.groups

                        delegate: Item {
                            id: groupRow

                            required property var modelData

                            width: mcol.width
                            height: 40

                            Field {
                                id: nameField

                                anchors { left: parent.left; right: groupDelete.left; rightMargin: 6; verticalCenter: parent.verticalCenter }
                                text: groupRow.modelData.name
                                maxLength: 60
                                onAccepted: blur()
                                onFocusedChanged: {
                                    if (focused)
                                        return
                                    const name = text.trim()
                                    if (name !== "" && name !== groupRow.modelData.name)
                                        FeedData.renameGroup(groupRow.modelData.id, name)
                                    else
                                        text = groupRow.modelData.name
                                }
                            }

                            IconButton {
                                id: groupDelete

                                anchors { right: parent.right; verticalCenter: parent.verticalCenter }
                                size: 30
                                iconSize: 14
                                icon: "trash"
                                iconColor: Theme.textMuted
                                onClicked: FeedData.removeGroup(groupRow.modelData.id)
                            }
                        }
                    }

                    Text {
                        visible: FeedData.groups.length === 0
                        width: parent.width
                        wrapMode: Text.Wrap
                        text: "Groups collect feeds, so you can read only some of them."
                        color: Theme.textMuted
                        opacity: 0.8
                        font.family: Theme.font
                        font.pixelSize: 11 * Theme.fontScale
                        bottomPadding: 8
                    }

                    Row {
                        width: parent.width
                        spacing: 6

                        Field {
                            id: newGroupField
                            width: parent.width - newGroupButton.width - 6
                            placeholder: "New group"
                            maxLength: 60
                            onAccepted: card.submitGroup()
                        }

                        IconButton {
                            id: newGroupButton
                            size: 34
                            iconSize: 15
                            tonal: true
                            icon: "plus"
                            enabled: newGroupField.text.trim() !== ""
                            onClicked: card.submitGroup()
                        }
                    }

                    Item { width: 1; height: 22 }

                    // ---- feeds ----
                    SectionLabel { text: "FEEDS" }
                    Item { width: 1; height: 8 }

                    Text {
                        visible: FeedData.feeds.length === 0
                        width: parent.width
                        wrapMode: Text.Wrap
                        text: "No feeds yet."
                        color: Theme.textMuted
                        opacity: 0.8
                        font.family: Theme.font
                        font.pixelSize: 11 * Theme.fontScale
                    }

                    Repeater {
                        model: FeedData.feeds

                        delegate: Item {
                            id: feedRow

                            required property var modelData
                            readonly property bool expanded: card.openFeed === modelData.id

                            width: mcol.width
                            height: 40 + (expanded ? details.height + 8 : 0)
                            clip: true

                            Behavior on height { NumberAnimation { duration: 160; easing.type: Easing.OutCubic } }

                            Rectangle {
                                anchors { left: parent.left; right: parent.right; top: parent.top }
                                height: 36
                                radius: 10
                                color: feedMouse.containsMouse || feedRow.expanded ? Theme.surface : "transparent"

                                Behavior on color { ColorAnimation { duration: 110 } }
                            }

                            SourceIcon {
                                id: feedIcon
                                feed: feedRow.modelData
                                size: 20
                                x: 8
                                y: 8
                            }

                            Text {
                                anchors { left: feedIcon.right; leftMargin: 10; right: feedGroup.left; rightMargin: 8 }
                                y: 0
                                height: 36
                                verticalAlignment: Text.AlignVCenter
                                text: feedRow.modelData.title
                                elide: Text.ElideRight
                                // Beside the icon, whichever way the name reads.
                                horizontalAlignment: Text.AlignLeft
                                color: Theme.text
                                font.family: Feeds.needsPersianFont(text) ? Theme.persianFont : Theme.font
                                font.pixelSize: 12 * Theme.fontScale
                            }

                            Text {
                                id: feedGroup

                                anchors { right: chevron.left; rightMargin: 6 }
                                width: Math.min(implicitWidth, 90)
                                height: 36
                                verticalAlignment: Text.AlignVCenter
                                elide: Text.ElideRight
                                text: FeedData.groupName(feedRow.modelData.group)
                                color: Theme.textMuted
                                font.family: Feeds.needsPersianFont(text) ? Theme.persianFont : Theme.font
                                font.pixelSize: 10 * Theme.fontScale
                            }

                            Icon {
                                id: chevron
                                anchors { right: parent.right; rightMargin: 10 }
                                y: 11
                                name: "chevronright"
                                size: 14
                                strokeWidth: 2.2
                                color: feedRow.modelData.error ? Theme.critical : Theme.textMuted
                                rotation: feedRow.expanded ? 90 : 0

                                Behavior on rotation { NumberAnimation { duration: 160; easing.type: Easing.OutCubic } }
                            }

                            MouseArea {
                                id: feedMouse

                                anchors { left: parent.left; right: parent.right; top: parent.top }
                                height: 36
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: {
                                    card.blurField()
                                    card.openFeed = feedRow.expanded ? "" : feedRow.modelData.id
                                }
                            }

                            // Opened details: name, address, group, remove.
                            Loader {
                                id: details

                                y: 42
                                width: parent.width
                                active: feedRow.expanded
                                visible: active

                                sourceComponent: Column {
                                    id: detailCol

                                    width: details.width
                                    spacing: 8
                                    property bool confirm: false

                                    Field {
                                        width: parent.width
                                        text: feedRow.modelData.title
                                        placeholder: "Name"
                                        maxLength: 120
                                        onAccepted: blur()
                                        onFocusedChanged: {
                                            if (focused)
                                                return
                                            const name = text.trim()
                                            if (name !== feedRow.modelData.title)
                                                FeedData.renameFeed(feedRow.modelData.id, name)
                                        }
                                    }

                                    Text {
                                        width: parent.width
                                        text: feedRow.modelData.url
                                        elide: Text.ElideMiddle
                                        color: Theme.textMuted
                                        opacity: 0.8
                                        font.family: Theme.font
                                        font.pixelSize: 10 * Theme.fontScale
                                    }

                                    Text {
                                        visible: feedRow.modelData.error !== ""
                                        width: parent.width
                                        wrapMode: Text.Wrap
                                        text: "Last refresh failed: " + feedRow.modelData.error
                                        color: Theme.critical
                                        font.family: Theme.font
                                        font.pixelSize: 10 * Theme.fontScale
                                    }

                                    Flow {
                                        width: parent.width
                                        spacing: 6

                                        GroupChip {
                                            label: "No group"
                                            selected: !feedRow.modelData.group
                                            onClicked: FeedData.moveFeed(feedRow.modelData.id, "")
                                        }

                                        Repeater {
                                            model: FeedData.groups

                                            delegate: GroupChip {
                                                required property var modelData

                                                label: modelData.name
                                                selected: feedRow.modelData.group === modelData.id
                                                onClicked: FeedData.moveFeed(feedRow.modelData.id, modelData.id)
                                            }
                                        }
                                    }

                                    // Removing drops the feed's posts, so it asks twice.
                                    Rectangle {
                                        width: removeText.implicitWidth + 26
                                        height: 30
                                        radius: 9
                                        color: detailCol.confirm ? "#44FF453A"
                                            : removeMouse.containsMouse ? "#22FF453A" : Theme.surface

                                        Behavior on color { ColorAnimation { duration: 110 } }

                                        Text {
                                            id: removeText
                                            anchors.centerIn: parent
                                            text: detailCol.confirm ? "Click again to remove" : "Remove feed"
                                            color: Theme.critical
                                            font.family: Theme.font
                                            font.pixelSize: 11 * Theme.fontScale
                                            font.weight: Font.DemiBold
                                        }

                                        MouseArea {
                                            id: removeMouse
                                            anchors.fill: parent
                                            hoverEnabled: true
                                            cursorShape: Qt.PointingHandCursor
                                            onClicked: {
                                                if (detailCol.confirm) {
                                                    card.openFeed = ""
                                                    FeedData.removeFeed(feedRow.modelData.id)
                                                } else {
                                                    detailCol.confirm = true
                                                }
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }

                    Item { width: 1; height: 22 }

                    // ---- reading ----
                    SectionLabel { text: "READING" }
                    Item { width: 1; height: 10 }

                    Text {
                        text: "Mark as read after"
                        color: Theme.text
                        font.family: Theme.font
                        font.pixelSize: 12 * Theme.fontScale
                    }

                    Item { width: 1; height: 8 }

                    Flow {
                        width: parent.width
                        spacing: 6

                        Repeater {
                            model: [0, 6, 12, 24, 48, 72, 168]

                            delegate: Chip {
                                required property int modelData

                                label: modelData === 0 ? "Never" : modelData < 24 ? modelData + " h"
                                    : (modelData / 24) + (modelData === 24 ? " day" : " days")
                                selected: FeedData.autoReadHours === modelData
                                onClicked: FeedData.setSetting("autoReadHours", modelData)
                            }
                        }
                    }

                    Item { width: 1; height: 6 }

                    Text {
                        width: parent.width
                        wrapMode: Text.Wrap
                        text: FeedData.autoReadHours === 0
                            ? "Posts stay unread until you read them."
                            : "A post you have not opened for " + Feeds.hoursLabel(FeedData.autoReadHours)
                              + " after it arrived is marked read by itself."
                        color: Theme.textMuted
                        opacity: 0.8
                        font.family: Theme.font
                        font.pixelSize: 10 * Theme.fontScale
                    }

                    Item { width: 1; height: 16 }

                    Item {
                        width: parent.width
                        height: 34

                        Column {
                            anchors { left: parent.left; right: scrollReadToggle.left; rightMargin: 12; verticalCenter: parent.verticalCenter }
                            spacing: 2

                            Text {
                                text: "Mark as read when scrolled past"
                                color: Theme.text
                                font.family: Theme.font
                                font.pixelSize: 12 * Theme.fontScale
                            }

                            Text {
                                width: parent.width
                                elide: Text.ElideRight
                                text: "Posts you scroll past in the list become read."
                                color: Theme.textMuted
                                opacity: 0.8
                                font.family: Theme.font
                                font.pixelSize: 10 * Theme.fontScale
                            }
                        }

                        Toggle {
                            id: scrollReadToggle
                            anchors { right: parent.right; verticalCenter: parent.verticalCenter }
                            on: FeedData.markOnScroll
                            onToggled: value => FeedData.setSetting("markOnScroll", value)
                        }
                    }

                    Item { width: 1; height: 16 }

                    Item {
                        width: parent.width
                        height: 34

                        Column {
                            anchors { left: parent.left; right: autoRefreshToggle.left; rightMargin: 12; verticalCenter: parent.verticalCenter }
                            spacing: 2

                            Text {
                                text: "Auto refresh feeds"
                                color: Theme.text
                                font.family: Theme.font
                                font.pixelSize: 12 * Theme.fontScale
                            }

                            Text {
                                width: parent.width
                                elide: Text.ElideRight
                                text: FeedData.refreshMinutes === 0
                                    ? "Only when the reader opens."
                                    : "Fetch on a timer and when the reader opens."
                                color: Theme.textMuted
                                opacity: 0.8
                                font.family: Theme.font
                                font.pixelSize: 10 * Theme.fontScale
                            }
                        }

                        Toggle {
                            id: autoRefreshToggle
                            anchors { right: parent.right; verticalCenter: parent.verticalCenter }
                            on: FeedData.autoRefresh
                            onToggled: value => FeedData.setSetting("autoRefresh", value)
                        }
                    }

                    Item { visible: FeedData.autoRefresh; width: 1; height: 16 }

                    Text {
                        visible: FeedData.autoRefresh
                        text: "Refresh every"
                        color: Theme.text
                        font.family: Theme.font
                        font.pixelSize: 12 * Theme.fontScale
                    }

                    Item { visible: FeedData.autoRefresh; width: 1; height: 8 }

                    Flow {
                        visible: FeedData.autoRefresh
                        width: parent.width
                        spacing: 6

                        Repeater {
                            model: [0, 15, 30, 60, 120, 360]

                            delegate: Chip {
                                required property int modelData

                                label: modelData === 0 ? "Never"
                                    : modelData < 60 ? modelData + " min"
                                    : (modelData / 60) + " h"
                                selected: FeedData.refreshMinutes === modelData
                                onClicked: FeedData.setSetting("refreshMinutes", modelData)
                            }
                        }
                    }

                    Item { width: 1; height: 16 }

                    Item {
                        width: parent.width
                        height: 34

                        Column {
                            anchors { left: parent.left; right: dirToggle.left; rightMargin: 12; verticalCenter: parent.verticalCenter }
                            spacing: 2

                            Text {
                                text: "Icon follows text direction"
                                color: Theme.text
                                font.family: Theme.font
                                font.pixelSize: 12 * Theme.fontScale
                            }

                            Text {
                                width: parent.width
                                elide: Text.ElideRight
                                text: "Right-to-left titles show it on the right."
                                color: Theme.textMuted
                                opacity: 0.8
                                font.family: Theme.font
                                font.pixelSize: 10 * Theme.fontScale
                            }
                        }

                        Toggle {
                            id: dirToggle
                            anchors { right: parent.right; verticalCenter: parent.verticalCenter }
                            on: FeedData.iconFollowsText
                            onToggled: value => FeedData.setSetting("iconFollowsText", value)
                        }
                    }

                    Item { width: 1; height: 16 }

                    Item {
                        width: parent.width
                        height: 34

                        Column {
                            anchors { left: parent.left; right: lightpandaToggle.left; rightMargin: 12; verticalCenter: parent.verticalCenter }
                            spacing: 2

                            Text {
                                text: "Read articles with Lightpanda"
                                color: Theme.text
                                font.family: Theme.font
                                font.pixelSize: 12 * Theme.fontScale
                            }

                            Text {
                                width: parent.width
                                elide: Text.ElideRight
                                text: "Runs the page's scripts first. Needs lightpanda installed."
                                color: Theme.textMuted
                                opacity: 0.8
                                font.family: Theme.font
                                font.pixelSize: 10 * Theme.fontScale
                            }
                        }

                        Toggle {
                            id: lightpandaToggle
                            anchors { right: parent.right; verticalCenter: parent.verticalCenter }
                            on: FeedData.useLightpanda
                            onToggled: value => FeedData.setSetting("useLightpanda", value)
                        }
                    }

                    Item { width: 1; height: 16 }

                    Item {
                        width: parent.width
                        height: 34

                        Column {
                            anchors { left: parent.left; right: imagesToggle.left; rightMargin: 12; verticalCenter: parent.verticalCenter }
                            spacing: 2

                            Text {
                                text: "Show article images"
                                color: Theme.text
                                font.family: Theme.font
                                font.pixelSize: 12 * Theme.fontScale
                            }

                            Text {
                                width: parent.width
                                elide: Text.ElideRight
                                text: "The lead image at the top of an opened article."
                                color: Theme.textMuted
                                opacity: 0.8
                                font.family: Theme.font
                                font.pixelSize: 10 * Theme.fontScale
                            }
                        }

                        Toggle {
                            id: imagesToggle
                            anchors { right: parent.right; verticalCenter: parent.verticalCenter }
                            on: FeedData.readerImages
                            onToggled: value => FeedData.setSetting("readerImages", value)
                        }
                    }

                    Item { width: 1; height: 16 }

                    Repeater {
                        model: [
                            { what: "podcasts", title: "Podcast folder" },
                            { what: "transcripts", title: "Transcript folder" }
                        ]

                        delegate: Item {
                            id: folderRow

                            required property var modelData

                            width: parent.width
                            height: 42

                            Column {
                                anchors { left: parent.left; right: changeFolder.left; rightMargin: 12; verticalCenter: parent.verticalCenter }
                                spacing: 2

                                Text {
                                    text: folderRow.modelData.title
                                    color: Theme.text
                                    font.family: Theme.font
                                    font.pixelSize: 12 * Theme.fontScale
                                }

                                Text {
                                    width: parent.width
                                    elide: Text.ElideMiddle
                                    text: FeedData.saveFolders[folderRow.modelData.what] || "Default location"
                                    color: Theme.textMuted
                                    opacity: 0.8
                                    font.family: Theme.font
                                    font.pixelSize: 10 * Theme.fontScale
                                }
                            }

                            IconButton {
                                id: changeFolder
                                anchors { right: parent.right; verticalCenter: parent.verticalCenter }
                                size: 32
                                iconSize: 16
                                tonal: true
                                icon: "folder"
                                onClicked: folderSheet.open(folderRow.modelData.what)
                            }
                        }
                    }

                    Item { width: 1; height: 8 }
                }
            }

            SchedulerScrollBar {
                flickable: mflick
                visible: needed
                anchors { right: parent.right; top: mflick.top; bottom: mflick.bottom }
                topMargin: 2
                bottomMargin: 2
            }
        }

        // ================= in-popup article reader =============================
        // A reading view: lead image, headline, byline, then the article laid
        // out block by block (headings, paragraphs, quotes, lists, code). Each
        // block picks its own direction and font, so Persian and Arabic
        // paragraphs use Vazirmatn (as the calendar does), right-aligned with
        // generous line spacing, even inside an English article and vice versa.
        Item {
            id: articleReader

            property bool shown: card.articleVisible && !card.managing
            // Body text sizes for the A-/A+ control, before the bar's font scale.
            readonly property var sizeSteps: [10, 11, 12, 14, 16]
            readonly property real bodySize: sizeSteps[Math.max(0, Math.min(4, FeedData.readerSize))] * Theme.fontScale
            readonly property real scrollMax: Math.max(0, articleScroll.contentHeight - articleScroll.height)
            readonly property real progress: scrollMax > 1 ? Math.max(0, Math.min(1, articleScroll.contentY / scrollMax)) : 0
            // Pulses the loading skeleton.
            property real pulse: 0.35

            anchors.top: parent.top
            anchors.bottom: parent.bottom
            width: parent.width
            visible: opacity > 0.01
            opacity: shown ? 1 : 0
            x: shown ? 0 : width
            z: 5

            Behavior on opacity { NumberAnimation { duration: 180; easing.type: Easing.OutCubic } }
            Behavior on x { NumberAnimation { duration: 230; easing.type: Easing.OutCubic } }

            SequentialAnimation on pulse {
                loops: Animation.Infinite
                running: FeedData.articleLoading && articleReader.shown
                NumberAnimation { to: 0.75; duration: 700; easing.type: Easing.InOutSine }
                NumberAnimation { to: 0.35; duration: 700; easing.type: Easing.InOutSine }
            }

            // ---- top bar: back, source, text size, browser ----
            Item {
                id: readerBar

                width: parent.width
                height: 34

                IconButton {
                    id: readerBack
                    anchors.verticalCenter: parent.verticalCenter
                    size: 30
                    iconSize: 15
                    // A podcast stays open until this close button is pressed.
                    icon: card.articleIsPodcast ? "close" : "back"
                    onClicked: FeedData.closeArticle()
                }

                SourceIcon {
                    id: readerSource
                    anchors { left: readerBack.right; leftMargin: 8; verticalCenter: parent.verticalCenter }
                    feed: card.articleFeed
                    size: 22
                }

                Column {
                    anchors {
                        left: readerSource.right; leftMargin: 8
                        right: sizePill.left; rightMargin: 8
                        verticalCenter: parent.verticalCenter
                    }
                    spacing: 1

                    Text {
                        width: parent.width
                        text: card.articleFeed ? card.articleFeed.title : (FeedData.article.site || "Article")
                        elide: Text.ElideRight
                        color: Theme.text
                        font.family: Feeds.needsPersianFont(text) ? Theme.persianFont : Theme.font
                        font.pixelSize: 11 * Theme.fontScale
                        font.weight: Font.DemiBold
                    }

                    Text {
                        width: parent.width
                        text: FeedData.articleLoading
                            ? (FeedData.useLightpanda ? "Opening with Lightpanda\u2026" : "Opening\u2026")
                            : FeedData.article.engine === "lightpanda" ? "Rendered with Lightpanda"
                            : card.articleIsTweet ? "Post from X"
                            : card.articleIsVideo ? "Video from YouTube"
                            : card.articleIsPodcast ? "Podcast"
                            : FeedData.article.note !== "" ? "In-app reader \u00B7 " + FeedData.article.note
                            : "In-app reader"
                        elide: Text.ElideRight
                        color: Theme.textMuted
                        font.family: Theme.font
                        font.pixelSize: 9 * Theme.fontScale
                    }
                }

                // Smaller / larger text.
                Rectangle {
                    id: sizePill

                    anchors { right: browserButton.left; rightMargin: 6; verticalCenter: parent.verticalCenter }
                    width: 64
                    height: 28
                    radius: 9
                    color: Theme.surface
                    visible: !FeedData.articleLoading && FeedData.articleError === ""

                    Row {
                        anchors.fill: parent

                        Item {
                            width: parent.width / 2
                            height: parent.height
                            opacity: FeedData.readerSize > 0 ? 1 : 0.35

                            Rectangle {
                                anchors.fill: parent
                                radius: 9
                                color: smallerMouse.containsMouse && FeedData.readerSize > 0 ? Theme.surfaceHover : "transparent"
                            }

                            Text {
                                anchors.centerIn: parent
                                text: "A"
                                color: Theme.text
                                font.family: Theme.font
                                font.pixelSize: 10 * Theme.fontScale
                                font.weight: Font.DemiBold
                            }

                            MouseArea {
                                id: smallerMouse
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: {
                                    if (FeedData.readerSize > 0)
                                        FeedData.setSetting("readerSize", FeedData.readerSize - 1)
                                }
                            }
                        }

                        Item {
                            width: parent.width / 2
                            height: parent.height
                            opacity: FeedData.readerSize < 4 ? 1 : 0.35

                            Rectangle {
                                anchors.fill: parent
                                radius: 9
                                color: largerMouse.containsMouse && FeedData.readerSize < 4 ? Theme.surfaceHover : "transparent"
                            }

                            Text {
                                anchors.centerIn: parent
                                text: "A"
                                color: Theme.text
                                font.family: Theme.font
                                font.pixelSize: 15 * Theme.fontScale
                                font.weight: Font.DemiBold
                            }

                            MouseArea {
                                id: largerMouse
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: {
                                    if (FeedData.readerSize < 4)
                                        FeedData.setSetting("readerSize", FeedData.readerSize + 1)
                                }
                            }
                        }
                    }

                    Rectangle {
                        anchors.centerIn: parent
                        width: 1
                        height: 14
                        color: Theme.border
                    }
                }

                IconButton {
                    id: browserButton
                    anchors { right: parent.right; verticalCenter: parent.verticalCenter }
                    size: 30
                    iconSize: 15
                    tonal: true
                    icon: "globe"
                    enabled: !!card.articlePost && !!card.articlePost.link
                    onClicked: FeedData.openExternal(card.articlePost)
                }
            }

            // ---- reading progress ----
            Rectangle {
                id: progressTrack

                anchors { top: readerBar.bottom; topMargin: 8 }
                width: parent.width
                height: 2
                radius: 1
                color: Theme.border

                Rectangle {
                    width: parent.width * articleReader.progress
                    height: parent.height
                    radius: 1
                    color: Theme.accent
                    visible: FeedData.articleError === "" && !FeedData.articleLoading

                    Behavior on width { NumberAnimation { duration: 90 } }
                }
            }

            // ---- the page ----
            Item {
                id: articleContentArea

                anchors { top: progressTrack.bottom; topMargin: 4; bottom: parent.bottom }
                width: parent.width

                Flickable {
                    id: articleScroll

                    anchors.fill: parent
                    readonly property bool ready: !FeedData.articleLoading && FeedData.articleError === ""
                    opacity: ready ? 1 : 0
                    visible: opacity > 0.01
                    Behavior on opacity { NumberAnimation { duration: 240; easing.type: Easing.OutCubic } }
                    clip: true
                    contentWidth: width
                    contentHeight: pageColumn.height + 28
                    boundsBehavior: Flickable.StopAtBounds
                    flickableDirection: Flickable.VerticalFlick

                    NumberAnimation {
                        id: scrollAnim
                        target: articleScroll
                        property: "contentY"
                        duration: 170
                        easing.type: Easing.OutCubic
                    }

                    Column {
                        id: pageColumn

                        // Leaves a gutter for the scrollbar.
                        width: articleScroll.width - 14
                        spacing: 0

                        // Lead image, shown once it has loaded, with rounded corners.
                        Item {
                            id: hero

                            readonly property bool wanted: !card.articleIsVideo && !card.articleIsPodcast
                                && FeedData.readerImages && FeedData.article.image !== ""
                            width: parent.width
                            height: heroImage.status === Image.Ready ? Math.round(width * 0.52) + 14 : 0
                            visible: height > 0
                            opacity: heroImage.status === Image.Ready ? 1 : 0

                            Behavior on opacity { NumberAnimation { duration: 260 } }

                            Image {
                                id: heroImage
                                width: parent.width
                                height: Math.round(parent.width * 0.52)
                                visible: false
                                source: hero.wanted ? FeedData.article.image : ""
                                fillMode: Image.PreserveAspectCrop
                                sourceSize.width: 900
                                asynchronous: true
                                smooth: true
                                mipmap: true
                            }

                            Item {
                                id: heroMask
                                width: heroImage.width
                                height: heroImage.height
                                visible: false
                                layer.enabled: true

                                Rectangle {
                                    anchors.fill: parent
                                    radius: 14
                                }
                            }

                            MultiEffect {
                                width: heroImage.width
                                height: heroImage.height
                                source: heroImage
                                maskEnabled: true
                                maskSource: heroMask
                                maskThresholdMin: 0.5
                                maskSpreadAtMin: 1.0
                            }

                            Rectangle {
                                width: heroImage.width
                                height: heroImage.height
                                radius: 14
                                color: "transparent"
                                border.width: 1
                                border.color: Theme.border
                            }
                        }

                        YouTubePlayer {
                            id: youtube

                            visible: card.articleIsVideo
                            width: parent.width
                            height: visible ? implicitHeight : 0
                            videoId: card.articleIsVideo ? (FeedData.article.videoId || "") : ""
                            poster: card.articleIsVideo ? FeedData.article.image : ""
                            screenName: card.screenName
                            // A closed popup or another page stops the video.
                            live: fullscreen || (card.articleVisible && !card.managing)
                        }

                        Item { visible: card.articleIsVideo; width: 1; height: 12 }

                        PodcastPlayer {
                            id: podcast

                            // Only one screen plays; a second one takes over
                            // from where the first had got to.
                            onPlayingChanged: {
                                const old = FeedData.activePlayer
                                if (!playing || old === podcast)
                                    return
                                if (old && old.playing && old.audioUrl === audioUrl) {
                                    seekTo(old.positionMs)
                                    old.stop()
                                }
                                FeedData.activePlayer = podcast
                                if (FeedData.pinPlayer)
                                    FeedData.pinPlayer = podcast
                            }

                            visible: card.articleIsPodcast
                            width: parent.width
                            height: visible ? implicitHeight : 0
                            audioUrl: card.articleIsPodcast ? (FeedData.article.audio || "") : ""
                            title: card.articleIsPodcast ? card.articleHeadline : ""
                            author: card.articleIsPodcast ? (FeedData.article.author || "") : ""
                            image: card.articleIsPodcast ? (FeedData.article.image || "") : ""
                            durationHint: card.articleIsPodcast ? (FeedData.article.duration || 0) : 0
                            downloadBusy: FeedData.downloadBusy
                            downloadKind: FeedData.downloadKind
                            downloadMessage: FeedData.downloadMessage
                            live: card.articleVisible && (!card.managing || FeedData.pinPlayer === podcast)
                            onDownloadRequested: FeedData.toggleOffline()
                            localUrl: card.articleIsPodcast && FeedData.offlinePath !== ""
                                ? "file://" + FeedData.offlinePath.split("/")
                                    .map(encodeURIComponent).join("/") : ""
                            localPending: card.articleIsPodcast && FeedData.offlineChecking
                        }

                        Item { visible: card.articleIsPodcast; width: 1; height: 14 }

                        // Byline: date and reading time (the source is in the top bar).
                        Flow {
                            id: byline

                            visible: !card.articleIsTweet
                            readonly property bool rtl: card.articleRtl
                            width: parent.width
                            spacing: 7
                            layoutDirection: rtl ? Qt.RightToLeft : Qt.LeftToRight

                            Text {
                                id: dateText
                                text: card.articleDate
                                color: Theme.textMuted
                                font.family: byline.rtl ? Theme.persianFont : Theme.font
                                font.pixelSize: 10 * Theme.fontScale
                            }

                            Text {
                                text: "\u00B7"
                                visible: dateText.text !== "" && minutesText.text !== ""
                                color: Theme.textMuted
                                font.family: Theme.font
                                font.pixelSize: 10 * Theme.fontScale
                            }

                            Text {
                                id: minutesText
                                text: card.articleReadTime
                                color: Theme.textMuted
                                font.family: byline.rtl ? Theme.persianFont : Theme.font
                                font.pixelSize: 10 * Theme.fontScale
                            }
                        }

                        Item { width: 1; height: 8 }

                        // Tweet author: avatar, display name, handle and date.
                        Item {
                            visible: card.articleIsTweet
                            width: parent.width
                            height: 46

                            SourceIcon {
                                id: tweetAvatar
                                anchors.verticalCenter: parent.verticalCenter
                                feed: card.articleFeed
                                size: 42
                            }

                            Column {
                                anchors {
                                    left: tweetAvatar.right; leftMargin: 10
                                    right: parent.right; verticalCenter: parent.verticalCenter
                                }
                                spacing: 2

                                Text {
                                    width: parent.width
                                    text: card.articleAuthorName
                                    elide: Text.ElideRight
                                    color: Theme.text
                                    font.family: Feeds.needsPersianFont(text) ? Theme.persianFont : Theme.font
                                    font.pixelSize: 14 * Theme.fontScale
                                    font.weight: Font.Bold
                                }

                                Text {
                                    width: parent.width
                                    elide: Text.ElideRight
                                    text: card.articleAuthorHandle
                                        + (card.articleDate !== "" ? " \u00B7 " + card.articleDate : "")
                                    color: Theme.textMuted
                                    font.family: Feeds.needsPersianFont(text) ? Theme.persianFont : Theme.font
                                    font.pixelSize: 10 * Theme.fontScale
                                }
                            }
                        }

                        Item { visible: card.articleIsTweet; width: 1; height: 14 }

                        // The tweet itself, with line breaks kept as written.
                        Text {
                            id: tweetText

                            readonly property bool fa: Feeds.needsPersianFont(text)
                            visible: card.articleIsTweet && text !== ""
                            width: parent.width
                            text: card.articleIsTweet ? (FeedData.article.content || "") : ""
                            textFormat: Text.PlainText
                            wrapMode: Text.WordWrap
                            horizontalAlignment: Feeds.isRtl(text) ? Text.AlignRight : Text.AlignLeft
                            color: Theme.text
                            font.family: fa ? Theme.persianFont : Theme.font
                            font.pixelSize: Math.round(articleReader.bodySize * (fa ? 1.12 : 1.12))
                            lineHeight: fa ? 1.75 : 1.45
                            lineHeightMode: Text.ProportionalHeight
                        }

                        Item {
                            visible: card.articleIsTweet && card.articleMedia.length > 0
                            width: 1
                            height: 14
                        }

                        TweetGallery {
                            visible: card.articleMedia.length > 0
                            width: parent.width
                            items: card.articleMedia
                            screenName: card.screenName
                            live: card.articleVisible && !card.managing
                        }

                        Item {
                            visible: card.articleIsTweet && card.articleMedia.length > 0
                            width: 1
                            height: 14
                        }

                        Text {
                            id: articleTitle

                            visible: !card.articleIsTweet && !card.articleIsPodcast
                            width: parent.width
                            text: card.articleHeadline
                            wrapMode: Text.Wrap
                            maximumLineCount: -1
                            elide: Text.ElideNone
                            horizontalAlignment: card.articleRtl ? Text.AlignRight : Text.AlignLeft
                            color: Theme.text
                            font.family: Feeds.needsPersianFont(text) ? Theme.persianFont : Theme.font
                            font.pixelSize: Math.round(articleReader.bodySize * (Feeds.needsPersianFont(text) ? 1.12 : 1.1))
                            font.weight: Font.DemiBold
                            lineHeight: Feeds.needsPersianFont(text) ? 1.6 : 1.28
                            lineHeightMode: Text.ProportionalHeight
                        }

                        Item {
                            visible: !card.articleIsTweet && !card.articleIsPodcast
                            width: parent.width
                            height: 3 + 20

                            Rectangle {
                                x: card.articleRtl ? parent.width - width : 0
                                y: 12
                                width: 38
                                height: 3
                                radius: 1.5
                                color: Theme.accent
                            }
                        }

                        PodcastTranscript {
                            id: transcriptView

                            visible: card.articleIsPodcast
                            width: parent.width
                            height: visible ? implicitHeight : 0
                            segments: card.articleIsPodcast ? FeedData.transcript : []
                            activeIndex: card.articleIsPodcast
                                ? Feeds.activeSegment(FeedData.transcript, podcast.positionMs / 1000)
                                : -1
                            position: card.articleIsPodcast
                                ? podcast.positionMs / 1000 : 0
                            loading: FeedData.transcriptLoading
                            done: FeedData.transcriptDone
                            error: FeedData.transcriptError
                            status: FeedData.transcriptStatus
                            lang: FeedData.transcriptLang
                            langP: FeedData.transcriptLangP
                            cached: FeedData.transcriptCached
                            downloadBusy: FeedData.downloadBusy
                            downloadKind: FeedData.downloadKind
                            onSeekRequested: ms => podcast.seekTo(ms)
                            onPauseRequested: podcast.stop()
                            onPlayRequested: podcast.start()
                            pinned: FeedData.pinPlayer !== null
                            onPinRequested: {
                                FeedData.pinScreen = card.screenName
                                FeedData.pinPlayer = FeedData.pinPlayer ? null : podcast
                            }
                            onTranscriptRequested: FeedData.requestTranscript()
                            onDownloadRequested: FeedData.downloadTranscript()
                        }

                        Item { visible: card.articleIsPodcast; width: 1; height: 16 }

                        Text {
                            visible: card.articleIsPodcast && notes.text !== ""
                            width: parent.width
                            bottomPadding: 12
                            text: "About this episode"
                            color: Theme.textMuted
                            font.family: Theme.font
                            font.pixelSize: 11 * Theme.fontScale
                            font.weight: Font.DemiBold
                        }

                        YouTubeDescription {
                            id: notes

                            visible: card.articleIsPodcast
                            width: parent.width
                            text: card.articleIsPodcast ? (FeedData.article.content || "") : ""
                            textSize: articleReader.bodySize
                            textColor: "#D6D6DB"
                            leading: 1.55
                            spacing: 13
                            onJump: seconds => {
                                podcast.seekTo(seconds * 1000)
                                podcast.start()
                            }
                        }

                        YouTubeDescription {
                            visible: card.articleIsVideo
                            width: parent.width
                            text: card.articleIsVideo ? (FeedData.article.content || "") : ""
                            textSize: articleReader.bodySize
                            onJump: seconds => {
                                youtube.jumpTo(seconds)
                                card.scrollArticleTo(0)
                            }
                        }

                        // The article, one block at a time.
                        Repeater {
                            model: card.articleIsTweet || card.articleIsVideo || card.articleIsPodcast ? [] : card.articleBlocks

                            delegate: Item {
                                id: blk

                                required property var modelData
                                required property int index

                                readonly property string kind: modelData.type || "p"
                                readonly property string blockText: modelData.text || ""
                                readonly property bool isHead: kind === "heading"
                                readonly property bool isQuote: kind === "quote"
                                readonly property bool isList: kind === "li"
                                readonly property bool isCode: kind === "pre"
                                readonly property bool rtl: !isCode && Feeds.isRtl(blockText)
                                readonly property bool fa: Feeds.needsPersianFont(blockText)
                                // Persian glyphs sit small in their line box, so
                                // they get a little more size and much more leading.
                                readonly property real base: articleReader.bodySize * (fa ? 1.07 : 1)
                                readonly property real mt: isHead ? (index === 0 ? 0 : 14) : (isQuote || isCode ? 4 : 0)
                                readonly property real mb: isHead ? 6 : isList ? 7 : (isQuote || isCode ? 14 : (fa ? 15 : 12))
                                readonly property real innerV: isQuote ? 10 : isCode ? 9 : 0
                                readonly property real padStart: isQuote ? 18 : isList ? 20 : isCode ? 12 : 0
                                readonly property real padEnd: isQuote ? 12 : isCode ? 12 : 0

                                width: pageColumn.width
                                height: mt + innerV * 2 + txt.height + mb

                                // Quote and code backgrounds.
                                Loader {
                                    active: blk.isQuote || blk.isCode
                                    sourceComponent: Rectangle {
                                        x: 0
                                        y: blk.mt
                                        width: blk.width
                                        height: txt.height + blk.innerV * 2
                                        radius: 10
                                        color: blk.isCode ? "#33000000" : Theme.surface
                                        border.width: blk.isCode ? 1 : 0
                                        border.color: Theme.border

                                        Rectangle {
                                            visible: blk.isQuote
                                            x: blk.rtl ? parent.width - width - 6 : 6
                                            y: 8
                                            width: 3
                                            height: parent.height - 16
                                            radius: 1.5
                                            color: Theme.accent
                                            opacity: 0.8
                                        }
                                    }
                                }

                                // List bullet.
                                Loader {
                                    active: blk.isList
                                    sourceComponent: Rectangle {
                                        x: blk.rtl ? blk.width - 12 : 6
                                        y: txt.y + txt.font.pixelSize * txt.lineHeight * 0.6 - 2.5
                                        width: 5
                                        height: 5
                                        radius: 2.5
                                        color: Theme.accent
                                    }
                                }

                                Text {
                                    id: txt

                                    x: blk.rtl ? blk.padEnd : blk.padStart
                                    y: blk.mt + blk.innerV
                                    width: blk.width - blk.padStart - blk.padEnd
                                    text: blk.blockText
                                    textFormat: Text.PlainText
                                    wrapMode: blk.isCode ? Text.WrapAnywhere : Text.WordWrap
                                    horizontalAlignment: blk.rtl ? Text.AlignRight : Text.AlignLeft
                                    color: blk.isQuote ? Theme.textMuted : Theme.text
                                    font.family: blk.isCode ? "monospace"
                                        : blk.fa ? Theme.persianFont : Theme.font
                                    font.pixelSize: Math.round(blk.isHead
                                            ? blk.base * (modelData.level === 1 ? 1.12 : modelData.level === 2 ? 1.06 : 1.0)
                                        : blk.isCode ? blk.base * 0.86
                                        : blk.base)
                                    font.weight: blk.isHead ? Font.Bold : Font.Normal
                                    font.italic: blk.isQuote && !blk.fa
                                    lineHeight: blk.isHead ? (blk.fa ? 1.55 : 1.3)
                                        : blk.isCode ? 1.35
                                        : blk.fa ? 1.9 : 1.55
                                    lineHeightMode: Text.ProportionalHeight
                                }
                            }
                        }

                        // Footer: where it came from, and a way out to the page.
                        Item { width: 1; height: 10; visible: card.articleHasContent }

                        Rectangle {
                            visible: card.articleHasContent
                            width: parent.width
                            height: 1
                            color: Theme.border
                        }

                        Item { width: 1; height: 14 }

                        Column {
                            visible: card.articleHasContent
                            width: parent.width
                            spacing: 10

                            Text {
                                width: parent.width
                                horizontalAlignment: Text.AlignHCenter
                                elide: Text.ElideMiddle
                                visible: text !== ""
                                text: FeedData.article.author
                                color: Theme.textMuted
                                font.family: Feeds.needsPersianFont(text) ? Theme.persianFont : Theme.font
                                font.pixelSize: 10 * Theme.fontScale
                            }

                            Button {
                                anchors.horizontalCenter: parent.horizontalCenter
                                implicitHeight: 32
                                kind: "tonal"
                                label: card.articleIsTweet ? "View on X"
                                    : card.articleIsVideo ? "Open on YouTube"
                                    : card.articleIsPodcast ? "Open episode page" : "Open original"
                                icon: "globe"
                                enabled: !!card.articlePost && !!card.articlePost.link
                                onClicked: FeedData.openExternal(card.articlePost)
                            }
                        }
                    }
                }

                // Fades the text out at the bottom edge.
                Rectangle {
                    anchors { left: parent.left; right: parent.right; bottom: parent.bottom }
                    height: 26
                    visible: articleScroll.visible && articleReader.progress < 0.995
                    gradient: Gradient {
                        GradientStop { position: 0; color: Theme.alpha(Theme.bg, 0) }
                        GradientStop { position: 1; color: Theme.bg }
                    }
                }

                SchedulerScrollBar {
                    flickable: articleScroll
                    visible: needed && articleScroll.visible
                    anchors { right: parent.right; top: parent.top; bottom: parent.bottom }
                    topMargin: 2
                    bottomMargin: 2
                }

                // Back to the top, once well down the page.
                Rectangle {
                    id: toTop

                    anchors { right: parent.right; rightMargin: 14; bottom: parent.bottom; bottomMargin: 12 }
                    width: 34
                    height: 34
                    radius: 17
                    color: "#2C2C2E"
                    border.width: 1
                    border.color: Theme.border
                    opacity: articleScroll.visible && articleScroll.contentY > 420 ? 1 : 0
                    visible: opacity > 0.01

                    Behavior on opacity { NumberAnimation { duration: 160 } }

                    IconButton {
                        anchors.centerIn: parent
                        size: 34
                        iconSize: 15
                        icon: "chevronup"
                        onClicked: card.scrollArticleTo(0)
                    }
                }

                // ---- loading: a skeleton of the page to come ----
                Column {
                    id: skeleton

                    anchors { left: parent.left; right: parent.right; top: parent.top; topMargin: 6 }
                    spacing: 11
                    visible: FeedData.articleLoading

                    Rectangle { width: parent.width; height: Math.round(parent.width * 0.36); radius: 14; color: Theme.surfaceHover; opacity: articleReader.pulse }
                    Rectangle { width: parent.width * 0.32; height: 8; radius: 4; color: Theme.surfaceHover; opacity: articleReader.pulse }
                    Rectangle { width: parent.width * 0.92; height: 18; radius: 6; color: Theme.surfaceHover; opacity: articleReader.pulse }
                    Rectangle { width: parent.width * 0.64; height: 18; radius: 6; color: Theme.surfaceHover; opacity: articleReader.pulse }
                    Item { width: 1; height: 4 }
                    Repeater {
                        model: [1, 0.97, 0.99, 0.9, 1, 0.55]

                        delegate: Rectangle {
                            required property real modelData
                            width: skeleton.width * modelData
                            height: 9
                            radius: 4.5
                            color: Theme.surfaceHover
                            opacity: articleReader.pulse
                        }
                    }

                    Text {
                        width: parent.width
                        topPadding: 6
                        horizontalAlignment: Text.AlignHCenter
                        text: FeedData.useLightpanda ? "Rendering the page with Lightpanda"
                            : "Extracting readable text from the source"
                        color: Theme.textMuted
                        font.family: Theme.font
                        font.pixelSize: 10 * Theme.fontScale
                    }
                }

                // ---- could not load ----
                Column {
                    anchors.centerIn: parent
                    width: parent.width - 32
                    spacing: 12
                    visible: !FeedData.articleLoading && FeedData.articleError !== ""

                    Rectangle {
                        anchors.horizontalCenter: parent.horizontalCenter
                        width: 52
                        height: 52
                        radius: 18
                        color: Theme.surface

                        Icon {
                            anchors.centerIn: parent
                            name: "globe"
                            size: 24
                            strokeWidth: 1.8
                            color: Theme.textMuted
                        }
                    }

                    Text {
                        width: parent.width
                        horizontalAlignment: Text.AlignHCenter
                        wrapMode: Text.Wrap
                        text: FeedData.articleError
                        color: Theme.textMuted
                        font.family: Theme.font
                        font.pixelSize: 11 * Theme.fontScale
                    }

                    Button {
                        anchors.horizontalCenter: parent.horizontalCenter
                        implicitHeight: 32
                        kind: "tonal"
                        label: "Open original article"
                        icon: "globe"
                        enabled: !!card.articlePost && !!card.articlePost.link
                        onClicked: FeedData.openExternal(card.articlePost)
                    }
                }
            }
        }
    }

    FolderSheet {
        id: folderSheet
        anchors.fill: parent
        radius: card.radius
        z: 100
    }
}
