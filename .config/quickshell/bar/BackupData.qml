pragma Singleton
import Quickshell
import Quickshell.Io
import QtQuick
import "../common"

// Full backup and restore of the whole bar, driven by scripts/bar-backup.py.
// One backup file holds the bar and dock settings, notes, reminders, feeds,
// VPN profiles, network usage, monitor layouts and the Scheduler's projects
// and schedule. The settings page (Bar settings > Backup) is its only user.
Singleton {
    id: root

    readonly property string script: Quickshell.shellPath("bar/scripts/bar-backup.py")

    // The folder of this install's own state files. The backup never stores
    // folder paths, so a backup restores onto an install in another folder.
    readonly property string stateDir: parentOf(Quickshell.statePath("bar-layout.json"))
    readonly property string shellDir: parentOf(Quickshell.shellPath("notes.json"))

    // Where backups are saved. Empty means the helper's default folder.
    readonly property string customDir: BarState.backupDir
    // The folder in use, as reported by the helper.
    property string dir: ""
    property var backups: []

    property bool busy: false
    property string message: ""
    property bool messageOk: true
    // Set after a restore: the shell reloads so everything is read again.
    property bool reloading: false

    function parentOf(path) {
        const text = String(path || "")
        const cut = text.lastIndexOf("/")
        return cut > 0 ? text.substring(0, cut) : text
    }

    function dirArgs() {
        return customDir !== "" ? ["--dir", customDir] : []
    }

    function plural(n, one, many) {
        return n + " " + (n === 1 ? one : many)
    }

    // "8 files  ·  2 pinned apps  ·  1 project  ·  4 tasks"
    function describe(summary) {
        if (!summary)
            return ""
        const parts = []
        if (summary.files !== undefined)
            parts.push(plural(summary.files, "file", "files"))
        if (summary.pinned !== undefined)
            parts.push(plural(summary.pinned, "pinned app", "pinned apps"))
        if (summary.projects !== undefined)
            parts.push(plural(summary.projects, "project", "projects"))
        if (summary.tasks !== undefined)
            parts.push(plural(summary.tasks, "task", "tasks"))
        return parts.join("  ·  ")
    }

    function whenText(ms) {
        return Qt.formatDateTime(new Date(ms), "ddd d MMM yyyy, HH:mm")
    }

    // ---- Running the helper ------------------------------------------------
    property var pending: null

    function run(args, callback) {
        if (proc.running)
            return false
        pending = callback || null
        proc.command = ["python3", script].concat(args)
        proc.running = true
        return true
    }

    function finish(result) {
        const cb = pending
        pending = null
        if (cb)
            cb(result && typeof result === "object"
               ? result : { ok: false, error: "The backup helper did not answer" })
    }

    Process {
        id: proc
        stdout: StdioCollector {
            onStreamFinished: {
                let parsed = null
                try {
                    parsed = JSON.parse(text)
                } catch (e) {
                    return
                }
                root.finish(parsed)
            }
        }
        stderr: StdioCollector { id: errors }
        // If the helper died without printing a result, say so instead of
        // leaving the page waiting forever.
        onExited: noAnswer.restart()
    }

    Timer {
        id: noAnswer
        interval: 400
        onTriggered: {
            if (root.pending)
                root.finish({ ok: false, error: errors.text.trim() !== ""
                    ? errors.text.trim().split("\n").pop()
                    : "The backup helper stopped unexpectedly (is python3 installed?)" })
        }
    }

    // ---- Actions -----------------------------------------------------------
    function refresh() {
        run(["list"].concat(dirArgs()), result => {
            if (result && result.ok) {
                dir = result.dir
                backups = result.backups
            }
        })
    }

    // A result arrives while the helper is still shutting down, so the next
    // run has to wait a moment.
    function refreshSoon() {
        refreshTimer.restart()
    }

    Timer {
        id: refreshTimer
        interval: 350
        onTriggered: root.refresh()
    }

    function backupNow() {
        busy = true
        message = ""
        const started = run(["backup", "--state-dir", stateDir, "--shell-dir", shellDir]
            .concat(dirArgs()), result => {
            busy = false
            messageOk = result.ok === true
            message = result.ok
                ? "Saved " + String(result.path).split("/").pop() + "\n" + result.dir
                    + "\n" + describe(result.summary)
                : String(result.error || "Backup failed")
            refreshSoon()
        })
        if (!started)
            busy = false
    }

    function restore(path) {
        busy = true
        message = ""
        const started = run(["restore", path, "--state-dir", stateDir, "--shell-dir", shellDir]
            .concat(dirArgs()), result => {
            busy = false
            messageOk = result.ok === true
            if (result.ok) {
                message = "Restored  ·  " + describe(result.summary)
                    + (result.safetyBackup
                        ? "\nWhat was here before is kept as " + String(result.safetyBackup).split("/").pop()
                        : "")
                    + "\nReloading the bar…"
                reloading = true
                reloadTimer.restart()
            } else {
                message = String(result.error || "Restore failed")
            }
        })
        if (!started)
            busy = false
    }

    // Every singleton reads its file when the shell loads, so a reload is
    // what makes the restored settings and data take effect.
    Timer {
        id: reloadTimer
        interval: 1800
        onTriggered: Quickshell.reload(true)
    }

    onCustomDirChanged: refreshSoon()
}
