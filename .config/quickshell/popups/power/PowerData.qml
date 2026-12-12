pragma Singleton
import Quickshell
import Quickshell.Io
import QtQuick

// State and actions for the power card. The script does the real work
// (systemd actions and the hypridle config); this singleton keeps one copy
// for the bar button and the popup, and refreshes it only while the card is
// open.
Singleton {
    id: root

    property bool active: false
    property var status: ({})
    property string error: ""
    readonly property string script: Quickshell.shellPath("popups/power/scripts/power-ctl.py")

    readonly property var actions: status.actions || ({
        lock: false, suspend: false, hibernate: false,
        logout: true, reboot: true, poweroff: true
    })
    readonly property var idle: status.hypridle || ({
        running: false, config: "", lock: null, display: null,
        suspend: null, poweroff: null
    })
    readonly property string host: status.host || ""
    readonly property real uptime: status.uptime || 0
    readonly property var battery: status.battery || null
    readonly property string warning: status.warning || ""
    readonly property string locker: status.locker || ""
    readonly property string hibernateState: status.hibernateState || "unknown"
    // Why there is no Hibernate tile, shown under the tiles when it is missing.
    readonly property string hibernateHint: hibernateState === "na"
        ? "Hibernate is off: it needs a swap area at least as large as your RAM "
            + "and a resume= kernel parameter."
        : hibernateState === "no"
        ? "Hibernate is disabled by the system (swap, resume= or policy)."
        : hibernateState === "unknown"
        ? "Hibernate support could not be read from logind."
        : ""

    property var queue: []
    property bool ensureTried: false

    function refresh() {
        if (statusProc.running) {
            statusProc.again = true
            return
        }
        statusProc.running = true
    }

    function applyStatus(text) {
        let data
        try {
            data = JSON.parse(text)
        } catch (e) {
            return
        }
        if (!data || data.ok === false)
            return
        // A change still waiting to run would be undone by this refresh.
        if (queue.length > 0 || actionProc.running)
            return
        status = data
        // hypridle owns every idle rule, so bring it up if it is down.
        if (data.hypridle && !data.hypridle.running && !ensureTried) {
            ensureTried = true
            enqueue(["ensure"])
        }
    }

    function enqueue(args) {
        queue = queue.concat([args])
        runNext()
    }

    function runNext() {
        if (actionProc.running || queue.length === 0)
            return
        const args = queue[0]
        queue = queue.slice(1)
        actionProc.command = ["python3", script].concat(args)
        actionProc.running = true
    }

    function act(name) {
        enqueue(["act", name])
    }

    function setIdle(rule, seconds) {
        // Show the choice at once (Never included); the script's reply and
        // the next refresh confirm it.
        const next = Object.assign({}, status)
        const idleNow = Object.assign({}, next.hypridle || {})
        idleNow[rule] = seconds <= 0 ? 604800 : Math.max(60, Math.min(604800, seconds))
        next.hypridle = idleNow
        status = next
        enqueue(["idle", rule, String(seconds)])
    }

    function report(text) {
        let data
        try {
            data = JSON.parse(text)
        } catch (e) {
            return
        }
        if (data.ok === false) {
            error = data.error || "Something went wrong"
            errorTimer.restart()
            return
        }
        error = ""
        // Show the new values at once, then let the refresh confirm them.
        if (data.hypridle) {
            const next = Object.assign({}, status)
            next.hypridle = data.hypridle
            status = next
        }
    }

    // ---- labels ----

    // Idle values saved in hypridle. A week of idleness is shown as "Never".
    // A rule hypridle has no listener for never fires, so it counts as Never.
    function idleSeconds(rule) {
        const value = idle[rule]
        if (value === null || value === undefined)
            return 0
        return value >= 604800 ? 0 : value
    }

    function idleLabel(rule) {
        const value = idleSeconds(rule)
        return value === 0 ? "Never" : duration(value)
    }

    function duration(seconds) {
        const total = Math.max(0, Math.round(seconds))
        const hours = Math.floor(total / 3600)
        const minutes = Math.floor((total % 3600) / 60)
        if (hours > 0)
            return minutes > 0 ? hours + "h " + minutes + "m" : hours + "h"
        if (minutes > 0)
            return minutes + "m"
        return total + "s"
    }

    function uptimeLabel() {
        if (!uptime)
            return ""
        const total = Math.floor(uptime)
        const days = Math.floor(total / 86400)
        const hours = Math.floor((total % 86400) / 3600)
        const minutes = Math.floor((total % 3600) / 60)
        if (days > 0)
            return days + "d " + hours + "h"
        if (hours > 0)
            return hours + "h " + minutes + "m"
        return minutes + "m"
    }

    Process {
        id: statusProc

        property bool again: false

        command: ["python3", root.script, "status"]
        stdout: StdioCollector {
            onStreamFinished: root.applyStatus(text)
        }
        onExited: {
            if (again) {
                again = false
                running = true
            }
        }
    }

    Process {
        id: actionProc

        stdout: StdioCollector {
            onStreamFinished: root.report(text)
        }
        onExited: {
            if (root.queue.length > 0)
                root.runNext()
            else
                root.refresh()
        }
    }

    Timer {
        interval: 15000
        repeat: true
        running: root.active
        triggeredOnStart: true
        onTriggered: root.refresh()
    }

    Timer {
        id: errorTimer
        interval: 8000
        onTriggered: root.error = ""
    }
}
