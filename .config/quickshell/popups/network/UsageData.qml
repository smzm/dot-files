pragma Singleton
import Quickshell
import Quickshell.Io
import QtQuick

// Counts traffic all the time, through scripts/usage-ctl.py.
Singleton {
    id: root

    property bool active: false
    // Keep a complete, harmless snapshot available from the beginning. `ready`
    // remains false until a full, validated response has arrived.
    property var data: ({
        limit: 0,
        used: 0,
        warn: 80,
        action: "notify",
        resetday: 0,
        since: "",
        speed: [0, 0],
        today: [0, 0],
        average: 0,
        week: []
    })
    property bool hasSnapshot: false
    property var queue: []
    readonly property bool ready: hasSnapshot
    readonly property real percent: ready && data.limit > 0 ? data.used * 100 / data.limit : 0
    readonly property int level: percent >= 100 ? 2 : ready && percent >= data.warn ? 1 : 0

    function finiteNumber(value) {
        return typeof value === "number" && isFinite(value)
    }

    function validPair(value) {
        return Array.isArray(value) && value.length >= 2
            && finiteNumber(value[0]) && finiteNumber(value[1])
    }

    // Never mark the model ready based on one field. UsagePage and the
    // NetworkCard consume all of these fields, so accept only a complete
    // response from usage-ctl.py.
    function validSnapshot(value) {
        if (!value || typeof value !== "object")
            return false
        if (!finiteNumber(value.limit) || value.limit <= 0
                || !finiteNumber(value.used) || value.used < 0
                || !finiteNumber(value.warn) || value.warn < 1 || value.warn > 99
                || (value.action !== "notify" && value.action !== "disconnect")
                || !finiteNumber(value.resetday) || value.resetday < 0
                || value.resetday > 28 || value.resetday % 1 !== 0
                || typeof value.since !== "string" || value.since.length === 0
                || !validPair(value.speed) || !validPair(value.today)
                || !finiteNumber(value.average) || value.average < 0
                || !Array.isArray(value.week) || value.week.length !== 7)
            return false

        return value.week.every(day => day && typeof day === "object"
            && typeof day.date === "string" && typeof day.label === "string"
            && finiteNumber(day.down) && day.down >= 0
            && finiteNumber(day.up) && day.up >= 0)
    }

    function acceptOutput(output) {
        try {
            const parsed = JSON.parse(output)
            if (!validSnapshot(parsed)) {
                console.warn("UsageData: ignored incomplete or invalid output from usage-ctl.py")
                return
            }
            data = parsed
            hasSnapshot = true
        } catch (e) {
            console.warn("UsageData: could not parse output from usage-ctl.py:", e)
        }
    }

    // Last 30 speed samples (down, up) in bytes per second, kept while the
    // card is open so the live graphs have something to draw.
    readonly property int historyLength: 30
    property var speedHistory: [[], []]
    onDataChanged: {
        if (active && validPair(data.speed))
            speedHistory = [0, 1].map(i => speedHistory[i].concat([data.speed[i]]).slice(-historyLength))
    }
    onActiveChanged: {
        if (active) {
            speedHistory = [[], []]
            next()
        }
    }

    // Where we are in the monthly cycle, or null when resets are manual.
    readonly property var cycle: {
        if (!ready || !data.resetday)
            return null
        const now = new Date()
        const today = new Date(now.getFullYear(), now.getMonth(), now.getDate())
        const since = data.since ? new Date(data.since + "T00:00:00") : today
        let next = new Date(today.getFullYear(), today.getMonth(), data.resetday)
        if (next <= today)
            next = new Date(today.getFullYear(), today.getMonth() + 1, data.resetday)
        const days = Math.max(1, Math.round((next - since) / 864e5))
        return { day: Math.max(1, Math.min(days, Math.round((today - since) / 864e5) + 1)), days: days }
    }

    function rate(b) {
        return b >= 1e6 ? (b / 1e6).toFixed(1) + " MB/s" : (b / 1e3).toFixed(0) + " KB/s"
    }
    function size(b) {
        return b >= 1e9 ? (b / 1e9).toFixed(2) + " GB"
            : b >= 1e6 ? (b / 1e6).toFixed(0) + " MB" : (b / 1e3).toFixed(0) + " KB"
    }
    function send(args) {
        queue = queue.concat([args])
        next()
    }
    function next() {
        if (proc.running)
            return
        const args = queue.length ? queue[0] : ["tick"]
        queue = queue.slice(1)
        proc.command = ["python3", Quickshell.shellPath("popups/network/scripts/usage-ctl.py")].concat(args)
        proc.running = true
    }

    Process {
        id: proc
        stdout: StdioCollector {
            onStreamFinished: root.acceptOutput(text)
        }
        onExited: if (root.queue.length) Qt.callLater(root.next)
    }

    Timer {
        // The byte counters only grow, so a slow idle tick loses nothing;
        // it just keeps the saved total and the limit check current.
        interval: root.active ? 2000 : 120000
        running: true
        repeat: true
        triggeredOnStart: true
        onTriggered: root.next()
    }
}
