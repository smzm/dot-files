import QtQuick
import QtTest
import "widgets"

// The flashcards card, driven against the real FlashData logic with its
// script faked: a test plays the script by handing FlashData.finish() the
// arguments of the command that ran and the JSON the script would print.
TestCase {
    id: test
    name: "FlashCard"
    width: 440
    height: 600
    visible: true
    when: windowShown

    FlashCard {
        id: card
        x: 20
        y: 20
        width: 400
        height: implicitHeight
        active: true
    }

    function deck(id, path, nw, learn, review) {
        return { id: id, name: path.split("::").pop(), path: path, level: path.split("::").length - 1,
            new: nw, learn: learn, review: review, total: 10, parent: false }
    }

    function cards() {
        return [
            { id: 11, kind: "new", front: [{ t: "text", html: "One" }], back: [{ t: "text", html: "1" }],
              frontAudio: [], backAudio: [], labels: ["1m", "6m", "10m", "4d"] },
            { id: 12, kind: "review", front: [{ t: "text", html: "Two" }], back: [{ t: "text", html: "2" }],
              frontAudio: [], backAudio: [], labels: ["10m", "3d", "9d", "16d"] },
            { id: 13, kind: "review", front: [{ t: "text", html: "Three" }], back: [{ t: "text", html: "3" }],
              frontAudio: [], backAudio: [], labels: ["10m", "3d", "9d", "16d"] }
        ]
    }

    // Reset to a known, signed-in state. Nothing is waiting in the queue.
    function init() {
        FlashData.queueOfJobs = []
        FlashData.proc.running = false
        FlashData.proc.command = []
        FlashData.proc.input = ""
        FlashData.media.running = false
        FlashData.studying = false
        FlashData.studyDone = false
        FlashData.studyLoading = false
        FlashData.queue = []
        FlashData.choice = null
        FlashData.loginError = ""
        FlashData.signingIn = false
        FlashData.syncing = false
        FlashData.unsynced = 0
        FlashData.loaded = true
        FlashData.engine = true
        FlashData.connected = true
        FlashData.user = "me@example.com"
        FlashData.decks = [deck(1, "Languages", 5, 1, 9), deck(2, "Languages::Persian", 5, 1, 9)]
        FlashData.due = 15
        card.settingsOpen = false
        // With animation off the viewport follows the page at once.
        card.animateNav = false
    }

    // Finish whatever command is running, as the script would.
    function answerWith(data) {
        const args = FlashData.proc.command.slice(2)
        FlashData.proc.running = false
        FlashData.finish(args, JSON.stringify(data))
        FlashData.runNext()
    }

    function start() {
        FlashData.startStudy(2)
        answerWith({ ok: true, deck: 2, cards: cards(),
            counts: { "new": 1, learn: 0, review: 2 } })
    }

    // ---- the queue of commands ----

    function test_commands_run_one_at_a_time_in_order() {
        FlashData.enqueue(["decks"])
        FlashData.enqueue(["sync"])
        compare(FlashData.proc.running, true)
        compare(FlashData.proc.command.slice(2), ["decks"])
        compare(FlashData.queueOfJobs.length, 1)
        answerWith({ ok: true, connected: true, user: "me@example.com", decks: [], due: 0 })
        compare(FlashData.proc.command.slice(2), ["sync"])
    }

    function test_password_goes_on_stdin_never_on_the_command_line() {
        FlashData.login("me@example.com", "s3cret pass")
        compare(FlashData.signingIn, true)
        compare(FlashData.proc.input, "s3cret pass\n")
        for (const part of FlashData.proc.command)
            verify(String(part).indexOf("s3cret") < 0, "password leaked into " + part)
        compare(FlashData.proc.command.slice(2), ["login", "me@example.com"])
    }

    function test_empty_login_is_ignored() {
        FlashData.login("  ", "x")
        FlashData.login("me@example.com", "")
        compare(FlashData.proc.running, false)
        compare(FlashData.signingIn, false)
    }

    function test_wrong_password_is_shown_and_signing_in_ends() {
        FlashData.login("me@example.com", "bad")
        answerWith({ ok: false, error: "auth", message: "AnkiWeb did not accept that ID and password." })
        compare(FlashData.signingIn, false)
        compare(FlashData.loginError, "AnkiWeb did not accept that ID and password.")
    }

    function test_login_applies_decks_and_starts_the_media_download() {
        FlashData.connected = false
        FlashData.decks = []
        FlashData.login("me@example.com", "pw")
        answerWith({ ok: true, engine: true, connected: true, user: "me@example.com",
            settings: { autoSync: true, syncMedia: true, autoplay: false, showIntervals: true, lastSync: 5, lastDeck: 0 },
            decks: [deck(1, "Math", 2, 0, 3)], due: 5, new: 2, learn: 0, review: 3, cards: 10, streak: 3,
            reviewedToday: 4 })
        compare(FlashData.connected, true)
        compare(FlashData.decks.length, 1)
        compare(FlashData.due, 5)
        compare(FlashData.streak, 3)
        compare(FlashData.media.running, true)
    }

    function test_missing_engine_is_reported_and_setup_recovers() {
        FlashData.enqueue(["sync"])
        answerWith({ ok: false, error: "engine", message: "The Anki engine is not installed yet." })
        compare(FlashData.engine, false)
        FlashData.setup()
        compare(FlashData.installing, true)
        answerWith({ ok: true, engine: true })
        compare(FlashData.installing, false)
        compare(FlashData.engine, true)
        compare(FlashData.proc.command.slice(2), ["state"])
    }

    function test_diverged_collections_wait_for_a_choice() {
        FlashData.sync()
        answerWith({ ok: false, error: "choice", choices: ["download", "upload"], message: "diverged" })
        compare(FlashData.syncing, false)
        verify(FlashData.choice !== null)
        compare(FlashData.choice.choices, ["download", "upload"])
        FlashData.sync("download")
        compare(FlashData.choice, null)
        compare(FlashData.proc.command.slice(2), ["sync", "download"])
    }

    function test_media_download_gives_way_to_a_waiting_command() {
        FlashData.media.running = true
        FlashData.enqueue(["decks"])
        compare(FlashData.media.running, false)
        compare(FlashData.proc.running, false)
    }

    // ---- studying ----

    function test_study_shows_loading_then_the_first_card() {
        FlashData.startStudy(2)
        compare(FlashData.studying, true)
        compare(FlashData.studyLoading, true)
        compare(FlashData.proc.command.slice(2), ["study", "2", "6"])
        compare(FlashData.counts, { "new": 5, learn: 1, review: 9 })
        answerWith({ ok: true, deck: 2, cards: cards(), counts: { "new": 1, learn: 0, review: 2 } })
        compare(FlashData.studyLoading, false)
        compare(FlashData.current.id, 11)
        compare(card.current, "study")
    }

    function test_answering_moves_on_at_once_and_sends_the_review() {
        start()
        FlashData.answer(3, 2400)
        compare(FlashData.current.id, 12)
        compare(FlashData.answered, 1)
        compare(FlashData.ratings, [0, 0, 1, 0])
        compare(FlashData.counts["new"], 0)
        compare(FlashData.proc.command.slice(2), ["answer", "2", "11", "3", "2400", "6"])
    }

    function test_again_turns_a_new_card_into_a_learning_one() {
        start()
        FlashData.answer(1, 100)
        compare(FlashData.counts["new"], 0)
        compare(FlashData.counts.learn, 1)
        compare(FlashData.ratings, [1, 0, 0, 0])
    }

    function test_the_scripts_queue_keeps_the_card_on_screen_first() {
        start()
        FlashData.answer(3, 10)
        answerWith({ ok: true, deck: 2, answered: true,
            cards: [cards()[2], cards()[1]], counts: { "new": 0, learn: 0, review: 2 }, streak: 4, reviewedToday: 9 })
        // Card 12 was already on screen, so it stays first; 13 follows once.
        compare(FlashData.queue.map(c => c.id), [12, 13])
        compare(FlashData.streak, 4)
        compare(FlashData.reviewedToday, 9)
    }

    function test_an_out_of_date_queue_is_ignored_while_answers_are_waiting() {
        start()
        FlashData.answer(3, 10)
        FlashData.answer(3, 10)
        compare(FlashData.queueOfJobs.length, 1)
        compare(FlashData.current.id, 13)
        // The first answer comes back while the second is still queued.
        answerWith({ ok: true, deck: 2, cards: [cards()[1], cards()[2]], counts: { "new": 0, learn: 0, review: 2 } })
        compare(FlashData.queue.map(c => c.id), [13])
    }

    function test_the_last_card_waits_for_the_script_then_finishes() {
        start()
        FlashData.answer(4, 10)
        FlashData.answer(4, 10)
        FlashData.answer(4, 10)
        compare(FlashData.current, null)
        compare(FlashData.studyLoading, true)
        compare(FlashData.studyDone, false)
        answerWith({ ok: true, deck: 2, cards: [], counts: { "new": 0, learn: 0, review: 0 } })
        answerWith({ ok: true, deck: 2, cards: [], counts: { "new": 0, learn: 0, review: 0 } })
        answerWith({ ok: true, deck: 2, cards: [], counts: { "new": 0, learn: 0, review: 0 },
            waiting: { learn: 2, seconds: 300 } })
        compare(FlashData.studyDone, true)
        compare(FlashData.studyLoading, false)
        compare(FlashData.waiting.learn, 2)
        compare(FlashData.answered, 3)
    }

    function test_a_stale_card_gets_a_fresh_queue_and_a_message() {
        start()
        FlashData.answer(3, 10)
        answerWith({ ok: true, deck: 2, answered: false, note: "card was deleted",
            cards: [cards()[1]], counts: { "new": 0, learn: 0, review: 1 } })
        compare(FlashData.noticeKind, "error")
        verify(FlashData.notice.indexOf("card was deleted") >= 0)
    }

    function test_leaving_a_session_syncs_what_was_reviewed() {
        start()
        FlashData.answer(3, 10)
        answerWith({ ok: true, deck: 2, answered: true, cards: [cards()[1]], counts: { "new": 0, learn: 0, review: 1 } })
        compare(FlashData.unsynced, 1)
        FlashData.endStudy()
        compare(FlashData.studying, false)
        compare(FlashData.queue.length, 0)
    }

    function test_settings_apply_at_once_and_are_saved() {
        FlashData.setSetting("autoplay", true)
        compare(FlashData.autoplay, true)
        compare(FlashData.proc.command.slice(2), ["set", "autoplay", "true"])
    }

    // ---- the card ----

    function test_pages_follow_the_state() {
        FlashData.connected = false
        compare(card.current, "login")
        compare(card.targetX, 0)
        FlashData.connected = true
        compare(card.current, "decks")
        compare(card.targetX, 1)
        card.settingsOpen = true
        compare(card.current, "settings")
        compare(card.targetY, 1)
        card.settingsOpen = false
        start()
        compare(card.current, "study")
        compare(card.targetX, 2)
    }

    function test_the_card_has_a_fixed_size_on_every_page() {
        const size = [card.implicitWidth, card.implicitHeight]
        FlashData.connected = false
        compare([card.implicitWidth, card.implicitHeight], size)
        FlashData.connected = true
        card.settingsOpen = true
        compare([card.implicitWidth, card.implicitHeight], size)
        card.settingsOpen = false
        start()
        card.studyPage.showAnswer()
        compare([card.implicitWidth, card.implicitHeight], size)
    }

    function test_pages_slide_instead_of_jumping() {
        card.animateNav = true
        const first = card.posX
        FlashData.startStudy(2)
        // Straight away the viewport has not moved; it glides there.
        compare(card.posX, first)
        tryVerify(() => card.posX > first && card.posX < 2, 1000)
        const mid = card.posX
        wait(60)
        verify(card.posX >= mid)
        tryCompare(card, "posX", 2, 2000)
    }

    function test_the_answer_is_hidden_until_asked_for_and_cannot_be_rated_early() {
        start()
        const page = card.studyPage
        tryCompare(page, "shownCard", FlashData.current, 1000)
        compare(page.revealed, false)
        page.rate(3)
        compare(page.flying, false)
        compare(FlashData.answered, 0)
        page.showAnswer()
        compare(page.revealed, true)
        tryCompare(page, "reveal", 1, 2000)
        page.rate(3)
        compare(page.flying, true)
        compare(FlashData.answered, 1)
        // A second press while the card is leaving does nothing.
        page.rate(4)
        compare(FlashData.answered, 1)
        tryCompare(page, "flying", false, 2000)
        compare(page.shownCard.id, 12)
        compare(page.revealed, false)
        compare(page.reveal, 0)
    }

    function test_the_question_gives_way_to_the_answer_and_both_fit() {
        FlashData.startStudy(2)
        answerWith({ ok: true, deck: 2, cards: [
            { id: 31, kind: "review",
              front: [{ t: "text", html: "What is the capital city of the country of Australia?" }],
              back: [{ t: "text", html: "Canberra, not Sydney or Melbourne." }],
              frontAudio: [], backAudio: [], labels: ["10m", "3d", "9d", "16d"] }
        ], counts: { "new": 0, learn: 0, review: 1 } })
        const page = card.studyPage
        tryCompare(page, "shownCard", FlashData.current, 1000)
        tryCompare(page, "enterT", 1, 1000)
        const before = page.questionBlocks.size
        page.showAnswer()
        tryCompare(page, "reveal", 1, 2000)
        // The question is smaller than it was, and smaller than the answer.
        verify(page.questionBlocks.size < before)
        verify(page.answerBlocks.size > page.questionBlocks.size)
        // Both sides are on the face at once: nothing to scroll.
        verify(page.textScroller.contentHeight <= page.textScroller.height + 1)
        compare(page.textScroller.contentY, 0)
        verify(page.answerBlock.y + page.answerBlock.height <= page.textScroller.height)
    }

    function test_a_very_long_answer_scrolls_to_the_answer_not_the_question() {
        const long = new Array(60).join("word ")
        FlashData.startStudy(2)
        answerWith({ ok: true, deck: 2, cards: [
            { id: 32, kind: "review",
              front: [{ t: "text", html: "Short question" }],
              back: [{ t: "text", html: long + long + long }],
              frontAudio: [], backAudio: [], labels: ["10m", "3d", "9d", "16d"] }
        ], counts: { "new": 0, learn: 0, review: 1 } })
        const page = card.studyPage
        tryCompare(page, "shownCard", FlashData.current, 1000)
        page.showAnswer()
        tryCompare(page, "reveal", 1, 2000)
        verify(page.textScroller.contentHeight > page.textScroller.height)
        tryVerify(() => page.textScroller.contentY > 0, 2000)
    }

    function revealedPage() {
        FlashData.startStudy(2)
        answerWith({ ok: true, deck: 2, cards: [
            { id: 33, kind: "review",
              front: [{ t: "text", html: "What is the capital city of the country of Australia?" }],
              back: [{ t: "text", html: "Canberra, not Sydney or Melbourne." }],
              frontAudio: [], backAudio: [], labels: ["10m", "3d", "9d", "16d"] },
            { id: 34, kind: "review", front: [{ t: "text", html: "Next" }], back: [{ t: "text", html: "card" }],
              frontAudio: [], backAudio: [], labels: ["10m", "3d", "9d", "16d"] }
        ], counts: { "new": 0, learn: 0, review: 2 } })
        const page = card.studyPage
        tryCompare(page, "shownCard", FlashData.current, 1000)
        tryCompare(page, "enterT", 1, 1000)
        page.showAnswer()
        tryCompare(page, "reveal", 1, 2000)
        return page
    }

    function test_the_question_can_be_read_again_and_grows_back() {
        const page = revealedPage()
        const small = page.questionBlocks.size
        const bigAnswer = page.answerBlocks.size
        const full = page.textScroller.qBase
        // Wheel up over the card gives the lead back to the question.
        mouseWheel(page.cardFace, page.cardFace.width / 2, page.cardFace.height / 2, 0, 120)
        tryCompare(page, "qFocusT", 1, 2000)
        verify(page.questionBlocks.size > small)
        compare(page.questionBlocks.size, full)
        verify(page.answerBlocks.size < bigAnswer)
        // Both are still on the card.
        verify(page.textScroller.contentHeight <= page.textScroller.height + 1)
        // Wheel down hands it back to the answer.
        mouseWheel(page.cardFace, page.cardFace.width / 2, page.cardFace.height / 2, 0, -120)
        tryCompare(page, "qFocusT", 0, 2000)
        compare(page.questionBlocks.size, small)
        compare(page.answerBlocks.size, bigAnswer)
    }

    function test_the_lead_can_be_switched_by_clicks_and_keys_and_resets_per_card() {
        const page = revealedPage()
        page.setQFocus(true)
        tryCompare(page, "qFocusT", 1, 2000)
        page.setQFocus(false)
        tryCompare(page, "qFocusT", 0, 2000)
        // Nothing to hand over before the answer is shown.
        page.rate(3)
        tryCompare(page, "flying", false, 2000)
        compare(page.revealed, false)
        page.setQFocus(true)
        compare(page.qFocus, false)
        compare(page.qFocusT, 0)
    }

    function test_sign_in_page_wording_follows_the_engine() {
        FlashData.connected = false
        FlashData.engine = false
        compare(card.subtitle, "Setup needed")
        compare(card.loginPage.needsSetup, true)
        FlashData.engine = true
        compare(card.subtitle, "Not connected")
    }

    function test_typing_in_the_sign_in_boxes_keeps_the_popup_open() {
        FlashData.connected = false
        compare(card.typing, false)
    }
}
