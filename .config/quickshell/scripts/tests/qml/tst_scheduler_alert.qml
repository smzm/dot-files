import QtQuick
import QtTest
import "widgets"

// The scheduler's notification card: born under the icon, spreads into a
// card, leaves the same way, and swaps text without closing.
TestCase {
    id: test
    name: "SchedulerAlertCard"
    width: 520
    height: 300
    visible: true
    when: windowShown

    readonly property var startAlert: ({
        event: "start", kind: "task", name: "Write the weekly report",
        project: "Work", color: "#5e6ad2", start: 840, dur: 60,
        label: "Task starting", preview: false })
    readonly property var endAlert: ({
        event: "end", kind: "task", name: "Review pull requests",
        project: "Work", color: "#4cb782", start: 780, dur: 45,
        label: "Task time finished", preview: false })

    Component {
        id: cardComponent
        SchedulerAlertCard {
            width: 392
            height: 230
            originX: 196
        }
    }

    function make() {
        const card = createTemporaryObject(cardComponent, test)
        verify(card)
        return card
    }

    function test_starts_hidden() {
        const card = make()
        compare(card.ch, 0)
        verify(!card.busy)
        verify(!card.bodyItem.visible)
    }

    function test_grows_into_card_and_back() {
        const card = make()
        card.alert = startAlert
        card.active = true
        verify(card.busy)
        // First it is only a small droplet under the icon...
        tryVerify(() => card.bodyItem.visible, 1000)
        verify(card.bodyItem.width < 40)
        // ...then it settles at the full card.
        tryVerify(() => card.settled, 3000)
        fuzzyCompare(card.bodyItem.width, card.fullWidth, 1)
        fuzzyCompare(card.bodyItem.height, card.targetHeight, 1)
        compare(card.contentOpacity, 1)
        // The card rests just under the icon, centred on originX.
        fuzzyCompare(card.bodyItem.x + card.bodyItem.width / 2, card.originX, 1)
        fuzzyCompare(card.bodyItem.y, card.restTop, 1)

        card.active = false
        tryVerify(() => !card.busy, 3000)
        compare(card.ch, 0)
    }

    function test_start_offers_snooze_end_offers_done() {
        const card = make()
        card.alert = startAlert
        card.active = true
        tryVerify(() => card.settled, 3000)
        verify(!card.canFinish)

        let snoozed = 0, dismissed = 0, finished = 0
        card.snoozed.connect(() => snoozed++)
        card.dismissed.connect(() => dismissed++)
        card.finished.connect(() => finished++)

        card.alert = endAlert
        tryVerify(() => card.shown === endAlert, 1000)
        tryVerify(() => card.contentOpacity === 1, 1000)
        verify(card.canFinish)
        verify(card.isEnd)
        // A block that has ended shows its meter full.
        tryCompare(card, "meterFraction", 1, 1000)
        compare(finished, 0)
    }

    function test_next_alert_keeps_card_open() {
        const card = make()
        card.alert = startAlert
        card.active = true
        tryVerify(() => card.settled, 3000)
        card.alert = endAlert
        // The card never collapses to its droplet while the text swaps.
        wait(60)
        verify(card.ch > card.dropHeight)
        tryVerify(() => card.shown === endAlert, 1000)
        tryVerify(() => card.contentOpacity === 1, 1000)
        fuzzyCompare(card.ch, card.targetHeight, 1)
    }

    function test_preview_cannot_mark_done() {
        const card = make()
        card.alert = ({ event: "end", kind: "task", name: "Sample", project: "",
                        color: "#5e6ad2", start: 0, dur: 30, label: "Task time finished",
                        preview: true })
        card.active = true
        tryVerify(() => card.settled, 3000)
        verify(!card.canFinish)
    }

    function test_stays_inside_window_near_the_edge() {
        const card = make()
        card.originX = 10      // icon right at the left edge of the window
        card.alert = startAlert
        card.active = true
        tryVerify(() => card.settled, 3000)
        verify(card.bodyItem.x >= 4)
        card.originX = 390
        verify(card.bodyItem.x + card.bodyItem.width <= card.width - 4 + 0.5)
    }
}
