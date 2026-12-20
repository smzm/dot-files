import QtQuick
import QtTest
import "widgets"
import "widgets/Feeds.js" as Feeds

// The feed reader card, driven against the real FeedData logic with its
// script faked: a test plays the script by handing FeedData.apply() an answer.
TestCase {
    id: test
    name: "FeedCard"
    width: 420
    height: 580
    visible: true
    when: windowShown

    function state(over) {
        const now = Date.now()
        const base = {
            ok: true,
            feeds: [
                { id: "f1", title: "BBC", url: "https://b.test/rss", group: "g1", icon: "", error: "" },
                { id: "f2", title: "خبرگزاری", url: "https://x.test/rss", group: "g2", icon: "", error: "" },
                { id: "f3", title: "Blog", url: "https://c.test/atom", group: "", icon: "", error: "boom" }
            ],
            groups: [{ id: "g1", name: "World" }, { id: "g2", name: "فارسی" }],
            posts: [
                { id: "p1", feed: "f1", title: "English headline", link: "https://b.test/1", date: now - 3600e3, read: false },
                { id: "p2", feed: "f2", title: "عنوان خبر فارسی", link: "https://x.test/1", date: now - 7200e3, read: false },
                { id: "p3", feed: "f3", title: "A read post", link: "https://c.test/1", date: now - 86400e3, read: true },
                { id: "p4", feed: "f1", title: "Another English", link: "https://b.test/2", date: now - 90000e3, read: false }
            ],
            settings: { autoReadHours: 0, refreshMinutes: 30, unreadOnly: false, iconFollowsText: true, lastGroup: "" },
            lastRefresh: now
        }
        return Object.assign(base, over || {})
    }

    function seed(over) {
        FeedData.proc.running = false
        FeedData.proc.command = []
        FeedData.articleProcess.running = false
        FeedData.articleProcess.command = []
        FeedData.articleRequestId = ""
        FeedData.pendingArticleId = ""
        FeedData.articlePostId = ""
        FeedData.articleLoading = false
        FeedData.articleError = ""
        FeedData.article = FeedData.emptyArticle()
        FeedData.transcriptProcess.running = false
        FeedData.transcriptProcess.command = []
        FeedData.transcriptTarget = null
        FeedData.transcriptRestart = false
        FeedData.transcriptExiting = false
        FeedData.resetTranscript()
        FeedData.downloadProcess.running = false
        FeedData.downloadProcess.command = []
        FeedData.downloadBusy = false
        FeedData.downloadKind = ""
        FeedData.downloadMessage = ""
        FeedData.downloadPath = ""
        FeedData.downloadStderr = ""
        FeedData.queue = []
        FeedData.opened = []
        FeedData.held = ({})
        FeedData.group = ""
        FeedData.error = ""
        FeedData.adding = false
        FeedData.apply(JSON.stringify(state(over)), false, false)
    }

    // What the faked script was last asked, with the ones waiting after it.
    function commands() {
        const out = []
        if (FeedData.proc.command.length > 0)
            out.push(FeedData.proc.command.slice(2))
        for (const q of FeedData.queue)
            out.push(q)
        return out
    }

    Component {
        id: cardComponent
        FeedCard {
            width: 400
        }
    }

    function make(over) {
        seed(over)
        const card = createTemporaryObject(cardComponent, test)
        verify(card)
        tryVerify(() => card.postList.count > 0)
        return card
    }

    function rowFor(card, pid) {
        for (let i = 0; i < card.postList.count; i++) {
            const it = card.postList.itemAtIndex(i)
            if (it && it.pid === pid)
                return it
        }
        return null
    }

    function iconOf(row) {
        return row.children.find(c => c.size === 20)
    }

    function textOf(row, text) {
        return row.children.find(c => c.text === text)
    }

    function init() {
        FeedData.proc.running = false
        FeedData.articleProcess.running = false
    }

    function test_lists_posts_newest_first() {
        const card = make()
        compare(card.postList.count, 4)
        compare(card.postList.itemAtIndex(0).pid, "p1")
        compare(card.postList.itemAtIndex(1).pid, "p2")
        compare(FeedData.unread, 3)
        compare(FeedData.postsInGroup, 4)
    }

    function test_all_and_unread_counts_follow_the_feed_scope() {
        make()
        FeedData.setGroup("g1")
        compare(FeedData.postsInGroup, 2)
        compare(FeedData.unreadIn("g1"), 2)
        FeedData.setSetting("unreadOnly", true)
        compare(FeedData.shown.length, 2)
    }

    function test_clicking_long_post_opens_reader_with_full_title() {
        const longTitle = "A very long headline that continues beyond the two line limit and should be displayed in full in the sliding article reader"
        const card = make({ posts: state().posts.map(p => p.id === "p1"
            ? Object.assign({}, p, { title: longTitle }) : p) })
        const row = rowFor(card, "p1")
        const title = textOf(row, longTitle)
        compare(title.maximumLineCount, 2)
        compare(title.elide, Text.ElideRight)

        mouseClick(row, row.width / 2, row.height / 2)
        compare(FeedData.articlePostId, "p1")
        compare(card.articleTitleLabel.text, longTitle)
        compare(card.articleTitleLabel.maximumLineCount, -1)
        compare(card.articleTitleLabel.elide, Text.ElideNone)
    }

    function test_scope_picker_offers_all_posts_and_feed_groups() {
        const card = make()
        compare(card.scopeLabel, "All Posts")
        mouseClick(card.scopePickerControl, card.scopePickerControl.width / 2,
                   card.scopePickerControl.height / 2)
        verify(card.scopeMenuPanel.visible)
        compare(card.scopeGroupOptions.count, 2)

        const worldOption = card.scopeGroupOptions.itemAt(0)
        verify(worldOption)
        mouseClick(worldOption, worldOption.width / 2, worldOption.height / 2)
        compare(FeedData.group, "g1")
        compare(card.scopeLabel, "World")
        compare(card.postList.count, 2)
        verify(!card.scopeMenuPanel.visible)

        mouseClick(card.scopePickerControl, card.scopePickerControl.width / 2,
                   card.scopePickerControl.height / 2)
        mouseClick(card.scopeAllOption, card.scopeAllOption.width / 2,
                   card.scopeAllOption.height / 2)
        compare(FeedData.group, "")
        compare(card.scopeLabel, "All Posts")
        compare(card.postList.count, 4)
    }

    function test_wheel_on_the_selector_steps_through_categories() {
        const card = make()
        const c = card.scopePickerControl
        compare(FeedData.group, "")
        mouseWheel(c, c.width / 2, c.height / 2, 0, -120)
        compare(FeedData.group, "g1")
        mouseWheel(c, c.width / 2, c.height / 2, 0, -120)
        compare(FeedData.group, "g2")
        mouseWheel(c, c.width / 2, c.height / 2, 0, -120)
        compare(FeedData.group, "none")
        // Stops at the end instead of wrapping round.
        mouseWheel(c, c.width / 2, c.height / 2, 0, -120)
        compare(FeedData.group, "none")
        mouseWheel(c, c.width / 2, c.height / 2, 0, 120)
        compare(FeedData.group, "g2")
    }

    function test_scrolling_the_post_list_keeps_the_category() {
        const card = make()
        compare(card.scopeLabel, "All Posts")
        card.postList.contentY = 80
        wait(50)
        compare(FeedData.group, "")
        compare(card.scopeLabel, "All Posts")
    }

    function manyPosts(n, on) {
        const now = Date.now()
        const posts = []
        for (let i = 0; i < n; i++)
            posts.push({ id: "m" + i, feed: "f1", title: "Headline number " + i,
                         link: "https://b.test/m" + i, date: now - i * 60e3, read: false })
        return state({ posts: posts,
            settings: { autoReadHours: 0, refreshMinutes: 30, unreadOnly: false,
                        iconFollowsText: true, markOnScroll: on, lastGroup: "" } })
    }

    function isRead(id) { return FeedData.postMap[id].read }

    function test_scrolling_past_posts_marks_them_read_when_the_setting_is_on() {
        const card = make(manyPosts(40, true))
        card.active = true
        card.postList.contentY = 0
        wait(50)
        // Walk down the list the way a wheel does.
        for (let y = 60; y <= 360; y += 60) {
            card.postList.contentY = y
            wait(20)
        }
        tryVerify(() => isRead("m0"), 3000)
        tryVerify(() => isRead("m2"), 3000)
        // What is still on screen or below has not been passed.
        verify(!isRead("m39"))
        verify(!isRead("m30"))
        // The script was told, in one batch.
        const batch = commands().filter(c => c[0] === "read-many")
        verify(batch.length > 0)
    }

    function test_nothing_is_marked_by_scrolling_while_the_setting_is_off() {
        const card = make(manyPosts(40, false))
        for (let y = 60; y <= 360; y += 60) {
            card.postList.contentY = y
            wait(20)
        }
        wait(600)
        verify(!isRead("m0"))
        verify(!isRead("m2"))
    }

    function test_posts_a_jump_skipped_are_not_marked_unseen() {
        const card = make(manyPosts(40, true))
        card.active = true
        wait(50)
        // A scrollbar jump straight to the bottom: the rows in between were
        // never on screen.
        card.postList.contentY = Math.max(0, card.postList.contentHeight - card.postList.height)
        wait(700)
        verify(!isRead("m20"), "a post that was never shown stays unread")
        verify(!isRead("m39"))
    }

    function test_the_scroll_setting_has_a_switch_on_the_manage_page() {
        const card = make(manyPosts(5, false))
        compare(FeedData.markOnScroll, false)
        card.managing = true
        card.scrollReadSwitch.toggled(true)
        compare(FeedData.markOnScroll, true)
        verify(commands().some(c => c[0] === "set" && c[1] === "markOnScroll" && c[2] === "true"))
    }

    function test_ltr_row_has_icon_on_the_left() {
        const card = make()
        const row = rowFor(card, "p1")
        verify(!row.rtl)
        verify(!row.flip)
        const title = textOf(row, "English headline")
        verify(iconOf(row).x < title.x)
        compare(title.horizontalAlignment, Text.AlignLeft)
    }

    function test_rtl_row_is_mirrored_with_its_icon() {
        const card = make()
        const row = rowFor(card, "p2")
        verify(row.rtl)
        verify(row.flip)
        const title = textOf(row, "عنوان خبر فارسی")
        compare(title.horizontalAlignment, Text.AlignRight)
        compare(title.font.family, Theme.persianFont)
        // The icon is at the right edge and the text ends before it.
        verify(iconOf(row).x > row.width / 2)
        verify(title.x + title.width <= iconOf(row).x)
        // The quick "mark read" button moves to the other side.
        compare(rowFor(card, "p1").flip, false)
    }

    function test_icon_can_stay_on_the_left_for_rtl() {
        const card = make()
        FeedData.setSetting("iconFollowsText", false)
        const row = rowFor(card, "p2")
        verify(row.rtl)
        verify(!row.flip)
        verify(iconOf(row).x < row.width / 2)
        // The text itself is still right to left.
        compare(textOf(row, "عنوان خبر فارسی").horizontalAlignment, Text.AlignRight)
        compare(FeedData.proc.command.slice(2), ["set", "iconFollowsText", "false"])
    }

    function test_click_opens_article_inside_reader_and_marks_read() {
        const card = make()
        const row = rowFor(card, "p1")
        mouseClick(row, row.width / 2, row.height / 2)
        compare(FeedData.articlePostId, "p1")
        compare(FeedData.articleProcess.command.slice(2), ["article", "p1"])
        verify(FeedData.articleLoading)
        verify(FeedData.postMap["p1"].read)
        compare(FeedData.unread, 2)
        compare(commands()[0], ["read", "p1"])
    }

    function test_article_result_updates_the_in_popup_reader() {
        make()
        FeedData.open(FeedData.postMap["p1"])
        FeedData.applyArticle(JSON.stringify({
            ok: true, id: "p1", title: "Full article", url: "https://b.test/1",
            content: "The complete readable article text."
        }))
        verify(!FeedData.articleLoading)
        compare(FeedData.article.title, "Full article")
        compare(FeedData.article.content, "The complete readable article text.")
        FeedData.closeArticle()
        compare(FeedData.articlePostId, "")
    }

    function test_article_remembers_which_engine_rendered_it() {
        make()
        FeedData.open(FeedData.postMap["p1"])
        FeedData.applyArticle(JSON.stringify({
            ok: true, id: "p1", title: "Rendered", url: "https://b.test/1",
            content: "Text that only exists once scripts have run.", engine: "lightpanda", note: ""
        }))
        compare(FeedData.article.engine, "lightpanda")
        FeedData.open(FeedData.postMap["p2"])
        compare(FeedData.article.engine, "")
        FeedData.applyArticle(JSON.stringify({
            ok: true, id: "p2", title: "Plain", url: "https://b.test/2",
            content: "Plain HTML text.", engine: "direct", note: "Lightpanda is not installed"
        }))
        compare(FeedData.article.engine, "direct")
        compare(FeedData.article.note, "Lightpanda is not installed")
        FeedData.closeArticle()
    }

    function test_article_blocks_and_byline_data_reach_the_reader() {
        const card = make()
        FeedData.open(FeedData.postMap["p1"])
        compare(card.articleBlocks.length, 0)
        FeedData.applyArticle(JSON.stringify({
            ok: true, id: "p1", title: "Full", url: "https://b.test/1", content: "x",
            blocks: [{ type: "heading", level: 1, text: "Intro" }, { type: "p", text: "Body text." }],
            image: "https://b.test/hero.jpg", author: "Sara", site: "B Site", minutes: 3
        }))
        compare(card.articleBlocks.length, 2)
        compare(card.articleBlocks[0].type, "heading")
        compare(FeedData.article.image, "https://b.test/hero.jpg")
        compare(FeedData.article.author, "Sara")
        compare(card.articleReadTime, "3 min read")
        verify(card.articleDate !== "")
        verify(!card.articleRtl)
        FeedData.closeArticle()
    }

    function test_an_answer_with_only_flat_text_still_becomes_paragraphs() {
        const card = make()
        FeedData.open(FeedData.postMap["p1"])
        FeedData.applyArticle(JSON.stringify({
            ok: true, id: "p1", title: "Full", url: "https://b.test/1",
            content: "First paragraph.\n\nSecond paragraph."
        }))
        compare(card.articleBlocks.length, 2)
        compare(card.articleBlocks[1].text, "Second paragraph.")
        compare(card.articleBlocks[1].type, "p")
        FeedData.closeArticle()
    }

    function test_persian_article_gets_a_jalali_date_and_persian_reading_time() {
        const card = make()
        FeedData.open(FeedData.postMap["p2"])
        verify(card.articleRtl)
        verify(/[\u06F0-\u06F9]/.test(card.articleDate), "Jalali date in Persian digits")
        FeedData.applyArticle(JSON.stringify({
            ok: true, id: "p2", title: "Full", url: "https://x.test/1", content: "x",
            blocks: [{ type: "p", text: "\u0645\u062A\u0646" }], minutes: 3
        }))
        verify(card.articleReadTime.indexOf("\u06F3") === 0)
        verify(card.articleReadTime.indexOf("\u0645\u0637\u0627\u0644\u0639\u0647") > 0)
        FeedData.closeArticle()
    }

    function test_reader_text_size_defaults_to_the_middle_step_and_is_saved() {
        make()
        compare(FeedData.readerSize, 2)
        FeedData.setSetting("readerSize", 4)
        compare(FeedData.readerSize, 4)
        verify(commands().some(c => c[0] === "set" && c[1] === "readerSize" && c[2] === "4"))
    }

    function test_article_images_setting_has_a_switch_on_the_manage_page() {
        const card = make()
        compare(FeedData.readerImages, true)
        card.managing = true
        card.imagesSwitch.toggled(false)
        compare(FeedData.readerImages, false)
        verify(commands().some(c => c[0] === "set" && c[1] === "readerImages" && c[2] === "false"))
    }

    function test_lightpanda_setting_has_a_switch_on_the_manage_page() {
        const card = make()
        compare(FeedData.useLightpanda, true)
        card.managing = true
        card.lightpandaSwitch.toggled(false)
        compare(FeedData.useLightpanda, false)
        verify(commands().some(c => c[0] === "set" && c[1] === "useLightpanda" && c[2] === "false"))
    }

    function test_browser_is_an_explicit_action_from_the_article_view() {
        make()
        FeedData.openExternal(FeedData.postMap["p1"])
        compare(FeedData.opened.length, 1)
        compare(FeedData.opened[0], ["xdg-open", "https://b.test/1"])
    }

    function test_right_click_flips_read_state() {
        const card = make()
        const row = rowFor(card, "p3")
        mouseClick(row, row.width / 2, row.height / 2, Qt.RightButton)
        verify(!FeedData.postMap["p3"].read)
        compare(FeedData.opened.length, 0)
        mouseClick(row, row.width / 2, row.height / 2, Qt.RightButton)
        verify(FeedData.postMap["p3"].read)
    }

    function test_groups_filter_the_list() {
        const card = make()
        FeedData.setGroup("g1")
        compare(card.postList.count, 2)
        FeedData.setGroup("g2")
        compare(card.postList.count, 1)
        compare(card.postList.itemAtIndex(0).pid, "p2")
        FeedData.setGroup("none")
        compare(card.postList.count, 1)
        compare(card.postList.itemAtIndex(0).pid, "p3")
        FeedData.setGroup("")
        compare(card.postList.count, 4)
        compare(FeedData.unreadIn("g1"), 2)
        compare(FeedData.unreadIn("none"), 0)
        // The last group is remembered by the script.
        verify(commands().some(c => c[0] === "set" && c[1] === "lastGroup"))
    }

    function test_unread_only_keeps_a_row_until_the_card_closes() {
        const card = make()
        card.active = true
        FeedData.setSetting("unreadOnly", true)
        compare(card.postList.count, 3)
        const row = rowFor(card, "p1")
        mouseClick(row, row.width / 2, row.height / 2)
        // Read now, but still listed so it does not jump away.
        verify(FeedData.postMap["p1"].read)
        compare(card.postList.count, 3)
        card.active = false
        compare(card.postList.count, 2)
    }

    function test_mark_all_read_follows_the_group() {
        const card = make()
        FeedData.setGroup("g1")
        FeedData.markAllRead()
        verify(FeedData.postMap["p1"].read)
        verify(FeedData.postMap["p4"].read)
        verify(!FeedData.postMap["p2"].read)
        verify(commands().some(c => c[0] === "read-all" && c[1] === "group:g1"))
        FeedData.setGroup("")
        FeedData.markAllRead()
        compare(FeedData.unread, 0)
        verify(commands().some(c => c[0] === "read-all" && c[1] === "all"))
    }

    function test_answers_that_are_out_of_date_are_dropped() {
        const card = make()
        FeedData.markRead("p1", true)
        FeedData.markRead("p4", true)
        compare(FeedData.queue.length, 1)
        // The first command answers while the second still waits: not shown.
        FeedData.apply(JSON.stringify(state()), true, false)
        verify(FeedData.postMap["p1"].read)
        verify(FeedData.postMap["p4"].read)
        // Once nothing waits, the answer is the truth.
        FeedData.queue = []
        FeedData.apply(JSON.stringify(state()), true, false)
        verify(!FeedData.postMap["p1"].read)
    }

    function test_error_answers_are_shown() {
        const card = make()
        FeedData.adding = true
        FeedData.apply(JSON.stringify({ ok: false, error: "HTTP 404" }), true, true)
        compare(FeedData.error, "HTTP 404")
        verify(!FeedData.adding)
    }

    function test_manage_page_adds_a_feed_to_a_group() {
        const card = make()
        card.managing = true
        card.addGroup = "g1"
        card.addBox.text = "example.com"
        card.submitFeed()
        verify(FeedData.adding)
        compare(FeedData.proc.command.slice(2), ["add-feed", "example.com", "g1"])
        // The script answers: the box clears itself.
        const added = state()
        added.feeds = added.feeds.concat([{ id: "f4", title: "Example", url: "https://example.com/rss", group: "g1", icon: "", error: "" }])
        FeedData.apply(JSON.stringify(added), true, true)
        verify(!FeedData.adding)
        compare(card.addBox.text, "")
        compare(FeedData.feeds.length, 4)
    }

    function test_blank_address_is_not_sent() {
        const card = make()
        card.managing = true
        card.addBox.text = "   "
        card.submitFeed()
        verify(!FeedData.adding)
        compare(FeedData.proc.command.length, 0)
    }

    function test_removing_a_group_resets_the_filter_and_ungroups_feeds() {
        const card = make()
        FeedData.setGroup("g2")
        FeedData.removeGroup("g2")
        compare(FeedData.group, "")
        compare(FeedData.feedMap["f2"].group, "")
        compare(FeedData.groups.length, 1)
        verify(commands().some(c => c[0] === "remove-group" && c[1] === "g2"))
    }

    function test_saved_group_is_restored_on_first_load() {
        FeedData.loaded = false
        FeedData.group = ""
        FeedData.apply(JSON.stringify(state({ settings: { lastGroup: "g2", unreadOnly: false } })), false, false)
        compare(FeedData.group, "g2")
        // A group that is gone is not restored.
        FeedData.loaded = false
        FeedData.group = ""
        FeedData.apply(JSON.stringify(state({ settings: { lastGroup: "gone" } })), false, false)
        compare(FeedData.group, "")
    }

    function test_empty_card_offers_to_add_a_feed() {
        seed({ feeds: [], posts: [], groups: [] })
        const card = createTemporaryObject(cardComponent, test)
        verify(card)
        verify(!card.postList.visible)
        compare(card.postList.count, 0)
        compare(card.subtitle, "No feeds yet")
        card.openManage(false)
        verify(card.managing)
        seed()
    }

    function test_subtitle_and_unread_badge() {
        const card = make()
        verify(card.subtitle.indexOf("3 unread") === 0)
        FeedData.markAllRead()
        verify(card.subtitle.indexOf("All caught up") === 0)
    }

    function test_feed_removal_drops_its_posts() {
        const card = make()
        FeedData.removeFeed("f1")
        compare(card.postList.count, 2)
        compare(FeedData.feeds.length, 2)
        compare(commands()[0], ["remove-feed", "f1"])
    }
    // ---- podcasts -----------------------------------------------------------

    function podcastPost(over) {
        return Object.assign({
            id: "pod1", feed: "f1", title: "Episode One",
            link: "https://b.test/episode", date: Date.now() - 3600e3, read: false,
            audio: "file:///tmp/missing-podcast.mp3", audioType: "audio/mpeg",
            duration: 125, summary: "Show notes here",
            image: "https://b.test/cover.jpg"
        }, over || {})
    }

    function podcastAnswer(over) {
        return Object.assign({
            ok: true, id: "pod1", title: "Episode One",
            url: "https://b.test/episode", content: "Show notes here",
            engine: "podcast", note: "",
            audio: "file:///tmp/missing-podcast.mp3", audioType: "audio/mpeg",
            duration: 125,
            blocks: [{ type: "p", text: "Show notes here" }],
            image: "https://b.test/cover.jpg", media: [],
            author: "BBC", site: "https://b.test", minutes: 0
        }, over || {})
    }

    function openPodcast(card, answer) {
        FeedData.open(FeedData.postMap["pod1"])
        compare(FeedData.articleProcess.command.slice(2), ["article", "pod1"])
        FeedData.applyArticle(JSON.stringify(answer || podcastAnswer()))
        wait(0)
    }

    function test_clock_and_active_transcript_segment_helpers() {
        compare(Feeds.clock(0), "0:00")
        compare(Feeds.clock(65), "1:05")
        compare(Feeds.clock(3661), "1:01:01")
        compare(Feeds.clock(-4), "0:00")
        const segments = [
            { start: 0, end: 2, text: "a" },
            { start: 2.5, end: 5, text: "b" },
            { start: 6, end: 9, text: "c" }
        ]
        compare(Feeds.activeSegment([], 1), -1)
        compare(Feeds.activeSegment(segments, -1), -1)
        compare(Feeds.activeSegment(segments, 0), 0)
        compare(Feeds.activeSegment(segments, 2.4), 0)
        compare(Feeds.activeSegment(segments, 2.5), 1)
        compare(Feeds.activeSegment(segments, 10), 2)
    }

    function test_word_highlight_helpers() {
        const words = [
            { text: "Hello", start: 0, end: 0.5 },
            { text: "world", start: 0.6, end: 1.0 },
            { text: "<&>", start: 1.1, end: 1.5 }
        ]
        compare(Feeds.activeWord([], 0.2), -1)
        compare(Feeds.activeWord(words, -1), -1)
        compare(Feeds.activeWord(words, 0), 0)
        compare(Feeds.activeWord(words, 0.4), 0)
        compare(Feeds.activeWord(words, 0.55), -1)
        compare(Feeds.activeWord(words, 0.6), 1)
        compare(Feeds.activeWord(words, 0.8), 1)
        compare(Feeds.activeWord(words, 1.2), 2)
        compare(Feeds.activeWord(words, 1.5), -1)
        compare(Feeds.escapeHtml("<a href=\"x\">&"), "&lt;a href=&quot;x&quot;&gt;&amp;")
        compare(Feeds.wordMarkup(words, 1, "#ff0000"),
                'Hello <span style="background-color:#ff0000;color:#ffffff;">world</span> &lt;&amp;&gt;')
        compare(Feeds.wordMarkup(words, -1, "#ff0000"), "Hello world &lt;&amp;&gt;")
        compare(Feeds.wordMarkup([], 0, "#ff0000"), "")
    }

    function requestPodcastTranscript(card) {
        tryVerify(() => card.transcriptPanel.requestButton.visible)
        card.transcriptPanel.requestButton.clicked()
        wait(0)
    }

    function test_podcast_article_shows_player_and_requests_transcript() {
        const card = make({ posts: [podcastPost()] })
        openPodcast(card)
        verify(!FeedData.articleLoading)
        compare(FeedData.article.engine, "podcast")
        compare(FeedData.article.audio, "file:///tmp/missing-podcast.mp3")
        compare(FeedData.article.audioType, "audio/mpeg")
        compare(FeedData.article.duration, 125)
        compare(card.articleIsPodcast, true)
        tryVerify(() => card.podcastPlayer.visible
            && card.podcastPlayer.title === "Episode One"
            && card.podcastPlayer.audioUrl === "file:///tmp/missing-podcast.mp3"
            && card.podcastPlayer.durationHint === 125)
        // Transcription does not start on its own; the button asks for it.
        compare(FeedData.transcriptProcess.command.length, 0)
        verify(!FeedData.transcriptProcess.running)
        verify(!FeedData.transcriptLoading)
        compare(FeedData.transcriptTarget.url, "file:///tmp/missing-podcast.mp3")
        tryVerify(() => card.transcriptPanel.visible)
        compare(card.transcriptPanel.segments.length, 0)
        verify(card.transcriptPanel.requestButton.visible)
        requestPodcastTranscript(card)
        compare(FeedData.transcriptProcess.command[1], "podcast-asr.py")
        compare(FeedData.transcriptProcess.command.slice(2),
                ["--title", "Episode One", "file:///tmp/missing-podcast.mp3"])
        verify(FeedData.transcriptLoading)
        verify(FeedData.transcriptProcess.running)
        verify(FeedData.article.blocks.length > 0)
        FeedData.closeArticle()
        verify(!FeedData.transcriptProcess.running)
        compare(FeedData.transcript.length, 0)
    }

    function test_pinning_the_transcript_window_starts_transcription() {
        const card = make({ posts: [podcastPost()] })
        openPodcast(card)
        verify(!FeedData.transcriptLoading)
        FeedData.pinPlayer = card.podcastPlayer
        verify(FeedData.transcriptLoading)
        verify(FeedData.transcriptProcess.running)
        FeedData.pinPlayer = null
        FeedData.closeArticle()
    }

    function test_podcast_volume_is_the_system_volume() {
        const card = make({ posts: [podcastPost()] })
        openPodcast(card)
        const player = card.podcastPlayer
        player.setVolume(0.3)
        compare(MediaData.sinkVolume, 0.3)
        compare(player.volume, 0.3)
        // A change made elsewhere in the system shows in the player.
        MediaData.sinkVolume = 0.8
        compare(player.volume, 0.8)
        player.toggleMute()
        verify(MediaData.sinkMuted)
        player.toggleMute()
        MediaData.setVolume(0.5)
        FeedData.closeArticle()
    }

    function test_podcast_survives_the_popup_closing() {
        const card = make({ posts: [podcastPost()] })
        openPodcast(card)
        card.active = true
        card.active = false
        compare(FeedData.article.audio, "file:///tmp/missing-podcast.mp3")
        compare(card.podcastPlayer.audioUrl, "file:///tmp/missing-podcast.mp3")
        card.reset()
        compare(FeedData.article.engine, "podcast")
        FeedData.closeArticle()
    }

    function test_podcast_without_a_web_link_still_opens() {
        const card = make({ posts: [podcastPost({ link: "" })] })
        FeedData.open(FeedData.postMap["pod1"])
        compare(FeedData.articleError, "")
        FeedData.applyArticle(JSON.stringify(podcastAnswer({
            url: "file:///tmp/missing-podcast.mp3", blocks: []
        })))
        wait(0)
        compare(FeedData.article.engine, "podcast")
        verify(!FeedData.transcriptProcess.running)
        requestPodcastTranscript(card)
        verify(FeedData.transcriptProcess.running)
        FeedData.closeArticle()
    }

    function test_right_click_in_popup_transcript_shows_persian_meaning() {
        const card = make({ posts: [podcastPost()] })
        openPodcast(card)
        FeedData.transcript = [{ start: 0, end: 2, text: "resilience matters",
            words: [{ start: 0, text: "resilience" }, { start: 1, text: "matters" }] }]
        TranscriptStyle.set("dictEnabled", true)
        const panel = card.transcriptPanel
        tryVerify(() => panel.list.count === 1 && panel.list.itemAtIndex(0) !== null)
        panel.list.wordRequested("resilience")
        compare(DictionaryData.word, "resilience")
        verify(DictionaryData.owner === panel)
        DictionaryData.handle(JSON.stringify({ type: "meaning", word: "resilience",
            text: "", error: "The Persian dictionary is not downloaded yet.",
            missing: "eng-fas" }))
        compare(DictionaryData.missing, "eng-fas")
        DictionaryData.handle(JSON.stringify({ type: "meaning", word: "resilience",
            text: "\u200f[روان\u200cشناسی] تاب\u200cآوری\n\u200fبرجهندگی، قابلیت ارتجاع، فنریت" }))
        compare(DictionaryData.missing, "")
        wait(1500)
        grabImage(panel).save("/tmp/popup.png")
        FeedData.closeArticle()
        tryCompare(DictionaryData, "word", "")
        TranscriptStyle.set("dictEnabled", false)
    }

    function test_podcast_transcript_lines_stream_and_complete() {
        const card = make({ posts: [podcastPost()] })
        openPodcast(card)
        requestPodcastTranscript(card)
        FeedData.handleTranscriptLine(JSON.stringify({
            type: "status", stage: "transcribe", message: "Transcribing the podcast\u2026"
        }))
        compare(FeedData.transcriptStatus, "Transcribing the podcast\u2026")
        FeedData.handleTranscriptLine(JSON.stringify({ type: "lang", lang: "en", p: 0.91 }))
        compare(FeedData.transcriptLang, "en")
        compare(FeedData.transcriptLangP, 0.91)
        FeedData.handleTranscriptLine(JSON.stringify({
            type: "segment", start: 0, end: 1.5, text: "Hello world",
            words: [
                { text: "Hello", start: 0, end: 0.5 },
                { text: "world", start: 0.6, end: 1.0 }
            ]
        }))
        FeedData.handleTranscriptLine(JSON.stringify({
            type: "segment", start: 1.5, end: 3.0, text: "Second line", words: []
        }))
        wait(0)
        compare(FeedData.transcript.length, 2)
        compare(FeedData.transcript[0].text, "Hello world")
        compare(FeedData.transcript[0].words.length, 2)
        compare(FeedData.transcript[1].start, 1.5)
        compare(card.transcriptPanel.segments.length, 2)
        compare(card.transcriptPanel.langLabel, "EN \u00B7 91%")
        compare(card.transcriptPanel.activeIndex, 0)
        verify(FeedData.transcriptLoading)
        // Words are separate items so each can fade in.
        tryVerify(() => card.transcriptPanel.list.itemAtIndex(0) !== null)
        const line0 = card.transcriptPanel.list.itemAtIndex(0)
        verify(line0.hasWords)
        compare(line0.words.length, 2)
        FeedData.handleTranscriptLine(JSON.stringify({ type: "done", cached: false }))
        verify(!FeedData.transcriptLoading)
        verify(FeedData.transcriptDone)
        verify(!FeedData.transcriptCached)
        tryVerify(() => card.transcriptPanel.downloadButton.visible)
        // Anything after the final line is ignored.
        FeedData.handleTranscriptLine(JSON.stringify({
            type: "segment", start: 3, end: 4, text: "Late", words: []
        }))
        compare(FeedData.transcript.length, 2)
        FeedData.closeArticle()
    }

    function test_podcast_transcript_reports_errors_and_cached_runs() {
        const card = make({ posts: [podcastPost()] })
        openPodcast(card)
        requestPodcastTranscript(card)
        FeedData.handleTranscriptLine(JSON.stringify({
            type: "error", message: "ffmpeg could not read the podcast audio"
        }))
        verify(!FeedData.transcriptLoading)
        compare(FeedData.transcriptError, "ffmpeg could not read the podcast audio")
        compare(card.transcriptPanel.error, "ffmpeg could not read the podcast audio")
        FeedData.transcriptProcess.running = false
        FeedData.handleTranscriptExit(1)
        compare(FeedData.transcriptTarget.url, "file:///tmp/missing-podcast.mp3")
        // Retrying keeps the episode target and starts again.
        card.transcriptPanel.retryButton.clicked()
        wait(0)
        compare(FeedData.transcriptProcess.command[1], "podcast-asr.py")
        compare(FeedData.transcriptProcess.command.slice(2),
                ["--title", "Episode One", "file:///tmp/missing-podcast.mp3"])
        verify(FeedData.transcriptProcess.running)
        verify(FeedData.transcriptLoading)
        compare(FeedData.transcriptError, "")
        FeedData.closeArticle()
        FeedData.transcriptProcess.running = false
        FeedData.handleTranscriptExit(0)

        openPodcast(card)
        verify(!FeedData.transcriptProcess.running)
        requestPodcastTranscript(card)
        FeedData.handleTranscriptLine(JSON.stringify({ type: "status", message: "Loaded saved transcript" }))
        FeedData.handleTranscriptLine(JSON.stringify({ type: "lang", lang: "fr", p: 0 }))
        FeedData.handleTranscriptLine(JSON.stringify({
            type: "segment", start: 0, end: 2, text: "Bonjour", words: []
        }))
        FeedData.handleTranscriptLine(JSON.stringify({ type: "done", cached: true }))
        wait(0)
        verify(FeedData.transcriptCached)
        compare(card.transcriptPanel.langLabel, "FR \u00B7 saved")
        compare(FeedData.transcript.length, 1)
        FeedData.closeArticle()
    }

    function test_podcast_transcript_lines_from_a_closed_episode_are_ignored() {
        const card = make({ posts: [podcastPost()] })
        openPodcast(card)
        requestPodcastTranscript(card)
        FeedData.handleTranscriptLine(JSON.stringify({
            type: "segment", start: 0, end: 1, text: "Before close", words: []
        }))
        compare(FeedData.transcript.length, 1)
        FeedData.closeArticle()
        FeedData.handleTranscriptLine(JSON.stringify({
            type: "segment", start: 1, end: 2, text: "After close", words: []
        }))
        compare(FeedData.transcript.length, 0)
        verify(!FeedData.transcriptLoading)
    }

    function test_opening_another_podcast_restarts_the_transcript_when_requested() {
        const second = podcastPost({
            id: "pod2", title: "Episode Two",
            audio: "file:///tmp/missing-podcast-2.mp3"
        })
        const card = make({ posts: [podcastPost(), second] })
        openPodcast(card)
        requestPodcastTranscript(card)
        FeedData.open(FeedData.postMap["pod2"])
        FeedData.applyArticle(JSON.stringify(podcastAnswer({
            id: "pod2", title: "Episode Two", url: "https://b.test/episode-2",
            audio: "file:///tmp/missing-podcast-2.mp3", blocks: []
        })))
        // Opening another episode does not transcribe it by itself.
        verify(!FeedData.transcriptLoading)
        compare(FeedData.transcriptTarget.url, "file:///tmp/missing-podcast-2.mp3")
        // Asking while the old process is exiting launches once it has gone.
        card.transcriptPanel.requestButton.clicked()
        verify(FeedData.transcriptRestart)
        FeedData.handleTranscriptExit(0)
        wait(0)
        verify(!FeedData.transcriptRestart)
        compare(FeedData.transcriptProcess.command.slice(2),
                ["--title", "Episode Two", "file:///tmp/missing-podcast-2.mp3"])
        verify(FeedData.transcriptProcess.running)
        verify(FeedData.transcriptLoading)
        compare(FeedData.article.title, "Episode Two")
        FeedData.closeArticle()
    }

    function test_podcast_audio_download_command_progress_and_done() {
        const card = make({ posts: [podcastPost()] })
        openPodcast(card)
        verify(card.podcastPlayer.downloadButton.enabled)
        card.podcastPlayer.downloadButton.clicked()
        verify(FeedData.downloadBusy)
        compare(FeedData.downloadKind, "offline")
        compare(FeedData.downloadProcess.command[1], "podcast-download.py")
        compare(FeedData.downloadProcess.command.slice(2), [
            "save", "--url", "file:///tmp/missing-podcast.mp3",
            "--type", "audio/mpeg"
        ])
        compare(card.podcastPlayer.downloadMessage, FeedData.downloadMessage)
        verify(!card.podcastPlayer.downloadButton.enabled)
        compare(card.podcastPlayer.downloadButton.icon, "spinner")
        FeedData.handleDownloadLine(JSON.stringify({
            type: "status", message: "Downloading podcast audio\u2026"
        }))
        FeedData.handleDownloadLine(JSON.stringify({
            type: "progress", done: 50, total: 200
        }))
        compare(FeedData.downloadMessage, "Downloading podcast audio\u2026 25%")
        compare(card.podcastPlayer.downloadMessage, "Downloading podcast audio\u2026 25%")
        FeedData.handleDownloadLine(JSON.stringify({
            type: "done", kind: "audio",
            path: "/home/someone/Downloads/Episode One.mp3"
        }))
        verify(!FeedData.downloadBusy)
        compare(FeedData.downloadKind, "")
        compare(FeedData.downloadPath, "/home/someone/Downloads/Episode One.mp3")
        compare(FeedData.downloadMessage, "Saved audio: Episode One.mp3")
        compare(card.podcastPlayer.downloadMessage, "Saved audio: Episode One.mp3")
        verify(card.podcastPlayer.downloadButton.enabled)
        compare(card.podcastPlayer.downloadButton.icon, "download")
        FeedData.downloadProcess.running = false
        FeedData.handleDownloadExit(0)
        compare(FeedData.downloadMessage, "Saved audio: Episode One.mp3")
        FeedData.closeArticle()
    }

    function test_podcast_audio_download_failure_is_reported() {
        const card = make({ posts: [podcastPost()] })
        openPodcast(card)
        card.podcastPlayer.downloadButton.clicked()
        verify(FeedData.downloadBusy)
        FeedData.handleDownloadStderr("network is down")
        FeedData.downloadProcess.running = false
        FeedData.handleDownloadExit(1)
        verify(!FeedData.downloadBusy)
        compare(FeedData.downloadKind, "")
        compare(FeedData.downloadMessage, "network is down")
        compare(card.podcastPlayer.downloadMessage, "network is down")
        verify(card.podcastPlayer.downloadButton.enabled)
    }

    function test_podcast_transcript_download_requires_a_finished_transcript() {
        const card = make({ posts: [podcastPost()] })
        openPodcast(card)
        requestPodcastTranscript(card)
        // Nothing to save yet.
        FeedData.downloadTranscript()
        verify(!FeedData.downloadBusy)
        compare(FeedData.downloadProcess.command.length, 0)
        verify(!card.transcriptPanel.downloadButton.visible)
        FeedData.handleTranscriptLine(JSON.stringify({
            type: "segment", start: 0, end: 2, text: "Hello", words: []
        }))
        FeedData.handleTranscriptLine(JSON.stringify({ type: "done", cached: false }))
        wait(0)
        tryVerify(() => card.transcriptPanel.downloadButton.visible)
        card.transcriptPanel.downloadButton.clicked()
        verify(FeedData.downloadBusy)
        compare(FeedData.downloadKind, "transcript")
        compare(FeedData.downloadProcess.command[1], "podcast-download.py")
        compare(FeedData.downloadProcess.command.slice(2), [
            "transcript", "--url", "file:///tmp/missing-podcast.mp3",
            "--title", "Episode One"
        ])
        compare(card.transcriptPanel.downloadButton.label, "Saving\u2026")
        verify(!card.transcriptPanel.downloadButton.enabled)
        FeedData.handleDownloadLine(JSON.stringify({
            type: "done", kind: "transcript",
            path: "/home/someone/Downloads/Episode One.txt"
        }))
        verify(!FeedData.downloadBusy)
        compare(FeedData.downloadMessage, "Saved transcript: Episode One.txt")
        compare(card.podcastPlayer.downloadMessage, "Saved transcript: Episode One.txt")
        verify(card.transcriptPanel.downloadButton.enabled)
        compare(card.transcriptPanel.downloadButton.label, "Save .txt")
        FeedData.downloadProcess.running = false
        FeedData.handleDownloadExit(0)
        FeedData.closeArticle()
    }

    function test_podcast_download_error_line_is_shown() {
        const card = make({ posts: [podcastPost()] })
        openPodcast(card)
        FeedData.downloadAudio()
        verify(FeedData.downloadBusy)
        FeedData.handleDownloadLine(JSON.stringify({
            type: "error", message: "Could not download the podcast: 404"
        }))
        verify(!FeedData.downloadBusy)
        compare(FeedData.downloadKind, "")
        compare(FeedData.downloadMessage, "Could not download the podcast: 404")
        compare(card.podcastPlayer.downloadMessage,
                "Could not download the podcast: 404")
        FeedData.downloadProcess.running = false
        FeedData.handleDownloadExit(1)
        compare(FeedData.downloadMessage, "Could not download the podcast: 404")
    }

}
