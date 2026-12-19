pragma Singleton
import Quickshell
import Quickshell.Io
import QtQuick

// Reminders: a saved list (the script keeps it in a file, so it survives a
// restart) plus a timer that wakes exactly when the next one is due. A
// reminder that is due moves to `fired` and stays there, shown on screen, until it is dismissed or snoozed.
// One that came due while the shell was off is shown as soon as it starts.
Singleton {
    id: root

    property var reminders: []
    property var fired: []
    property string error: ""
    property var queue: []
    readonly property string script: Quickshell.shellPath("popups/reminders/scripts/reminder-ctl.py")

    readonly property var current: fired.length > 0 ? fired[0] : null
    // Waiting reminders, soonest first.
    readonly property var upcoming: reminders.filter(
        r => !fired.some(f => f.id === r.id))

    // ---- actions ----

    function add(text, due) {
        enqueue(["add", String(Math.round(due)), text])
    }

    function remove(id) {
        enqueue(["remove", id])
    }

    function dismiss(id) {
        fired = fired.filter(f => f.id !== id)
        remove(id)
    }

    function snooze(id, minutes) {
        const item = fired.find(f => f.id === id)
        if (!item)
            return
        fired = fired.filter(f => f.id !== id)
        remove(id)
        add(item.text, Date.now() + minutes * 60000)
    }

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

    function apply(text) {
        let data
        try {
            data = JSON.parse(text)
        } catch (e) {
            return
        }
        if (data.ok === false) {
            error = data.error || "Something went wrong"
            return
        }
        error = ""
        if (data.reminders) {
            reminders = data.reminders
            check()
        }
    }

    // Anything due and not yet shown moves to the on-screen list.
    function check() {
        const now = Date.now()
        const due = reminders.filter(
            r => r.due <= now && !fired.some(f => f.id === r.id))
        if (due.length === 0)
            return
        due.sort((a, b) => a.due - b.due)
        fired = fired.concat(due)
        chimeProc.running = true
    }

    // ---- labels ----

    function whenLabel(due) {
        const target = new Date(due)
        const now = new Date()
        const time = Qt.formatDateTime(target, "HH:mm")
        const dayStart = d => new Date(d.getFullYear(), d.getMonth(), d.getDate()).getTime()
        const days = Math.round((dayStart(target) - dayStart(now)) / 86400000)
        if (days <= 0)
            return "today " + time
        if (days === 1)
            return "tomorrow " + time
        return Qt.formatDateTime(target, "ddd d MMM, HH:mm")
    }

    function inLabel(ms) {
        const minutes = Math.max(1, Math.ceil(ms / 60000))
        if (minutes < 60)
            return minutes + " min"
        const hours = Math.floor(minutes / 60)
        const rest = minutes % 60
        if (hours < 24)
            return rest > 0 ? hours + "h " + rest + "m" : hours + "h"
        const days = Math.floor(hours / 24)
        return days + (days === 1 ? " day" : " days")
    }

    Process {
        id: storeProc

        stdout: StdioCollector {
            onStreamFinished: root.apply(text)
        }
        onExited: {
            if (root.queue.length > 0)
                root.runNext()
        }
    }

    Process {
        id: chimeProc
        command: ["python3", root.script, "chime"]
    }

    // ---- waking up ----
    // One wake-up at the moment the next waiting reminder is due, instead of
    // looking at the clock every second. Reminders already on screen are
    // not waiting, so they need no timer. The wait is capped at a minute so
    // a suspend or a changed system clock is noticed within a minute.
    readonly property double nextDue: upcoming.length > 0
        ? Math.min.apply(null, upcoming.map(r => r.due)) : 0

    function arm() {
        if (nextDue <= 0) {
            wake.stop()
            return
        }
        wake.interval = Math.max(50, Math.min(60000, Math.ceil(nextDue - Date.now())))
        wake.restart()
    }

    onNextDueChanged: arm()

    Timer {
        id: wake

        repeat: false
        onTriggered: {
            root.check()
            root.arm()
        }
    }

    Component.onCompleted: enqueue(["list"])
}
