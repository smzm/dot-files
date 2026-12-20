import QtQuick
import QtTest
import "widgets"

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
}
