pragma Singleton
import Quickshell
import Quickshell.Io
import QtQuick
import "SchedulerUtils.js" as SchedulerUtils
import "../../common"

// Scheduler alerts: the "notify when it starts / when its time ends" bells of
// the Scheduler app, shown by the shell itself instead of the desktop's
// notification daemon.
//
// The shell already holds the live state.json (SchedulerData), so it only
// has to watch the clock. It looks at yesterday's, today's and tomorrow's blocks,
// then sleeps until the next bell; a block whose notify.start / notify.end switch is on and whose time
// has just passed becomes an alert. Alerts wait in `queue`, one is shown at a
// time (`current`), and a card that nobody touches leaves by itself.
//
// The Scheduler app also checks these same bells and, on its own, would send
// a system notification. While this shell is alive it writes a small
// heartbeat file; the app (see scheduler-shell-alerts.patch) stays quiet when
// that file is fresh, and falls back to system notifications when it is not.
Singleton {
    id: root

    // Alerts waiting to be shown, oldest first. Each one:
    //   { key, event: "start"|"end", kind, ref, name, project, color,
    //     start, dur, label, preview }
    property var queue: []
    readonly property var current: queue.length > 0 ? queue[0] : null
    readonly property int waiting: Math.max(0, queue.length - 1)

    // How long an untouched card stays, and how long after a hover.
    property int showMs: 9000
    property int afterHoverMs: 4000
    // Cards currently under a pointer (one per screen at most). While any
    // card is hovered the clock stands still.
    property int holds: 0

    // Alerts that were already raised, so a block never rings twice.
    property var sent: ({})
    // Anything older than this when the shell starts is not "just now".
    property double lastCheck: Date.now() - 15000

    // Same folder the Scheduler app calls its config folder.
    readonly property string heartbeatDir: {
        const override = Quickshell.env("SCHEDULER_DATA_DIR")
        if (override && override.length > 0)
            return override + "/config"
        return SchedulerData.configRoot + "/Scheduler"
    }
    readonly property string heartbeatPath: heartbeatDir + "/shell-alerts-alive"

    // ---- actions ----

    function dismiss(key) {
        queue = queue.filter(a => a.key !== key)
    }

    function dismissAll() {
        queue = []
    }

    // Brings the same alert back after a while. A snoozed alert is kept here,
    // not in the Scheduler's file, so it is forgotten if the shell restarts.
    property var snoozed: []

    function snooze(alert, minutes) {
        if (!alert)
            return
        dismiss(alert.key)
        const again = Object.assign({}, alert)
        again.key = alert.key + "|snooze" + Date.now()
        snoozed = snoozed.concat([{ due: Date.now() + minutes * 60000, alert: again }])
    }

    // Moves snoozed alerts whose time has come back into the queue.
    function wake() {
        if (snoozed.length === 0)
            return
        const now = Date.now()
        const due = snoozed.filter(s => s.due <= now)
        if (due.length === 0)
            return
        snoozed = snoozed.filter(s => s.due > now)
        queue = queue.concat(due.map(s => s.alert))
        chime.running = true
    }

    // "Mark done" on the card of a task whose time has ended.
    function finish(alert) {
        if (!alert)
            return
        if (alert.kind === "task")
            SchedulerData.setStatus("task", alert.ref, "done")
        dismiss(alert.key)
    }

    function hold(on) {
        holds = Math.max(0, holds + (on ? 1 : -1))
        // After a hover the card gets a shorter second chance.
        if (holds === 0 && current) {
            autoTimer.interval = afterHoverMs
            autoTimer.restart()
        }
    }

    // `qs ipc call scheduleralert test [start|end]` shows a sample card.
    function test(event) {
        const end = event === "end"
        const now = new Date()
        const minutes = now.getHours() * 60 + now.getMinutes()
        push({
            key: "test-" + Date.now(),
            event: end ? "end" : "start",
            kind: "task",
            ref: "",
            name: end ? "Review pull requests" : "Write the weekly report",
            project: "Work",
            color: end ? "#4cb782" : "#5e6ad2",
            start: end ? minutes - 45 : minutes,
            dur: 45,
            label: end ? "Task time finished" : "Task starting",
            preview: true
        })
    }

    function push(alert) {
        queue = queue.concat([alert])
    }

    // ---- watching the clock ----

    function dayKeyOf(date) {
        return SchedulerUtils.ymd(date)
    }

    // Instead of polling, sleep until the next bell or snooze. The sleep is
    // capped because timers stand still during suspend and do not follow a
    // changed system clock: either is noticed within `maxSleepMs`.
    readonly property int maxSleepMs: 30000
    readonly property bool watching: BarState.showScheduler && SchedulerData.loaded
    property bool scanned: false

    function arm(next) {
        if (!watching) {
            nextTimer.stop()
            return
        }
        for (let i = 0; i < snoozed.length; i++)
            next = Math.min(next, snoozed[i].due)
        nextTimer.interval = Math.max(50, Math.min(maxSleepMs, Math.ceil(next - Date.now())))
        nextTimer.restart()
    }

    // An edited schedule must not ring for a time that had passed before the
    // edit; a bell that is due this very moment still does.
    function scheduleChanged() {
        if (scanned)
            lastCheck = Math.max(lastCheck, Date.now() - 2000)
        Qt.callLater(scan)
    }

    onWatchingChanged: Qt.callLater(scan)
    onSnoozedChanged: Qt.callLater(scan)
    Component.onCompleted: Qt.callLater(scan)

    Connections {
        target: SchedulerData
        function onSchedChanged() { root.scheduleChanged() }
        function onProjectsChanged() { root.scheduleChanged() }
    }

    function scan() {
        if (!watching) {
            nextTimer.stop()
            return
        }
        wake()
        scanned = true
        let next = Infinity
        const now = Date.now()
        const today = new Date(now)
        const yesterday = new Date(now)
        yesterday.setDate(yesterday.getDate() - 1)
        const tomorrow = new Date(now)
        tomorrow.setDate(tomorrow.getDate() + 1)
        const days = [dayKeyOf(yesterday), dayKeyOf(today), dayKeyOf(tomorrow)]
        const fresh = []
        // Copied only when an alert really fires, not on every scan.
        let sentNow = sent

        for (let d = 0; d < days.length; d++) {
            const dayKey = days[d]
            const blocks = SchedulerUtils.validList(
                SchedulerData.sched ? SchedulerData.sched[dayKey] : null)
            const parts = dayKey.split("-")
            for (let i = 0; i < blocks.length; i++) {
                const b = blocks[i]
                if (!b || !b.notify || (b.kind !== "task" && b.kind !== "module"))
                    continue
                if (!b.notify.start && !b.notify.end)
                    continue
                const hit = SchedulerUtils.resolve(SchedulerData.projects, b.kind, b.ref)
                if (!hit || hit.project.frozen === true)
                    continue
                if (b.kind === "task" && hit.item.status === "done")
                    continue

                const events = ["start", "end"]
                for (let e = 0; e < events.length; e++) {
                    const event = events[e]
                    if (!b.notify[event])
                        continue
                    const minutes = Number(b.start) + (event === "end" ? Number(b.dur) : 0)
                    // Minute 1440 (a block ending at midnight) rolls into the
                    // next day by itself.
                    const at = new Date(Number(parts[0]), Number(parts[1]) - 1,
                        Number(parts[2]), 0, minutes).getTime()
                    const key = (b.id || b.ref) + "|" + dayKey + "|" + event + "|" + minutes
                    if (at > now) {
                        next = Math.min(next, at)
                        continue
                    }
                    if (sentNow[key] || at <= lastCheck || now - at > 5 * 60000)
                        continue
                    if (sentNow === sent)
                        sentNow = Object.assign({}, sent)
                    sentNow[key] = true
                    const kindWord = SchedulerUtils.KIND_LABEL[b.kind]
                    fresh.push({
                        key: key,
                        event: event,
                        kind: b.kind,
                        ref: b.ref,
                        name: hit.name,
                        project: hit.project.name || "",
                        color: hit.color,
                        start: Number(b.start),
                        dur: Number(b.dur),
                        label: event === "start" ? kindWord + " starting"
                                                 : kindWord + " time finished",
                        preview: false,
                        at: at
                    })
                }
            }
        }
        lastCheck = now
        arm(next)
        if (fresh.length === 0)
            return
        fresh.sort((a, b) => a.at - b.at)
        sent = sentNow
        queue = queue.concat(fresh)
        chime.running = true
    }

    // The same short sound the reminders use; harmless if it is missing.
    Process {
        id: chime
        command: ["python3", Quickshell.shellPath("popups/reminders/scripts/reminder-ctl.py"), "chime"]
    }

    Timer {
        id: nextTimer
        repeat: false
        onTriggered: root.scan()
    }

    // The card leaves by itself unless the pointer is on it.
    Timer {
        id: autoTimer
        interval: root.showMs
        repeat: false
        running: root.current !== null && root.holds === 0
        onTriggered: {
            if (root.current)
                root.dismiss(root.current.key)
        }
    }

    // A new card in front always gets the full time.
    onCurrentChanged: {
        autoTimer.interval = showMs
        if (current)
            autoTimer.restart()
    }

    // Tells the Scheduler app that this shell shows its alerts. Written
    // every 15 s; the app treats it as fresh for 30 s.
    Process {
        id: beat
        command: ["sh", "-c", "mkdir -p \"$1\" && touch \"$1/shell-alerts-alive\"", "sh", root.heartbeatDir]
    }

    Timer {
        interval: 15000
        repeat: true
        // Only claim the alerts while this shell really shows them; with the
        // Scheduler module off the app must ring its own.
        running: BarState.showScheduler
        triggeredOnStart: true
        onTriggered: if (!beat.running) beat.running = true
    }

    // An alert can only ring inside the five minutes after its time, and
    // `lastCheck` already keeps the past from ringing again, so the sent map
    // is just a second guard. Starting over every ten minutes keeps it small.
    Timer {
        interval: 600000
        repeat: true
        running: true
        onTriggered: root.sent = ({})
    }
}
