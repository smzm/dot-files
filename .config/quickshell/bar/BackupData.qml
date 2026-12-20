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
    readonly property string userDir: parentOf(Quickshell.statePath("user/notes.json"))

    // Where backups are saved. Empty means the helper's default folder.
    readonly property string customDir: BarState.backupDir
    // The folder in use, as reported by the helper.
    property string dir: ""
    property var backups: []

    // What to include. The password manager is opt-in because its master
    // password is needed to export the private key and because it is extra
    // sensitive. Keep these ids in step with bar-backup.py.
    readonly property var sectionDefs: [
        { id: "bar", label: "Bar and dock", hint: "Look, layout, dock, tray and media downloads" },
        { id: "notes", label: "Notes and cities", hint: "Notepad, world clock, weather city and calendar options" },
        { id: "reminders", label: "Reminders", hint: "Reminders and alarms" },
        { id: "feeds", label: "Feeds", hint: "RSS feeds and read state" },
        { id: "network", label: "Network and power", hint: "Network usage and on/off state" },
        { id: "vpn", label: "VPN", hint: "VPN profiles and their secrets" },
        { id: "other", label: "Other app data", hint: "Anything else saved under app state" },
        { id: "monitor", label: "Monitor layouts", hint: "Saved monitor layouts" },
        { id: "scheduler", label: "Scheduler", hint: "Projects, tasks and the schedule" },
        { id: "passwords", label: "Password manager", hint: "The pass store and its GPG public and private keys; needs the master password" }
    ]
    property var selectedSections: ({
        bar: true, notes: true, reminders: true, feeds: true, network: true,
        vpn: true, other: true, monitor: true, scheduler: true, passwords: false
    })
    // Only held in memory for the operation that needs it.
    property string passphrase: ""
    readonly property bool passwordsSelected: selectedSections["passwords"] === true
    readonly property int selectedCount: {
        let count = 0
        for (const def of sectionDefs) {
            if (selectedSections[def.id] === true)
                count += 1
        }
        return count
    }

    property bool busy: false
    property string message: ""
    property bool messageOk: true
    // Set after a restore: the shell reloads so everything is read again.
    property bool reloading: false

    function setSection(id, on) {
        if (busy || reloading)
            return
        const next = Object.assign({}, selectedSections)
        next[id] = !!on
        selectedSections = next
    }
    function selectedIds() {
        const ids = []
        for (const def of sectionDefs) {
            if (selectedSections[def.id] === true)
                ids.push(def.id)
        }
        return ids
    }
    function sectionArgs() {
        return ["--sections", selectedIds().join(",")]
    }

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

    // "8 files  ·  2 pinned apps  ·  1 project  ·  4 tasks  ·  1 password entry"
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
        const pass = summary.passwords
        if (pass && typeof pass === "object") {
            if (pass.entries !== undefined)
                parts.push(plural(pass.entries, "password entry", "password entries"))
            if (pass.privateKey || pass.publicKey)
                parts.push(pass.privateKey ? "password keys" : "password public key")
        }
        return parts.join("  ·  ")
    }

    function whenText(ms) {
        return Qt.formatDateTime(new Date(ms), "ddd d MMM yyyy, HH:mm")
    }

    // ---- Running the helper ------------------------------------------------
    property var pending: null
    property string payload: ""

    function run(args, callback, data) {
        if (proc.running)
            return false
        pending = callback || null
        payload = JSON.stringify(data || {})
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
        stdinEnabled: true
        onStarted: {
            write(root.payload + "\n")
            root.payload = ""
        }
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

    function backupNow(password) {
        const ids = selectedIds()
        if (ids.length === 0) {
            messageOk = false
            message = "Choose at least one section to back up."
            return
        }
        const pw = String(password || "")
        if (ids.indexOf("passwords") >= 0 && pw === "") {
            messageOk = false
            message = "Enter the password manager master password to include passwords."
            return
        }
        busy = true
        message = ""
        const started = run(["backup", "--state-dir", stateDir, "--shell-dir", userDir]
            .concat(dirArgs(), sectionArgs()), result => {
            busy = false
            messageOk = result.ok === true
            if (result.ok) {
                message = "Saved " + String(result.path).split("/").pop() + "\n" + result.dir
                    + "\n" + describe(result.summary)
                passphrase = ""
            } else {
                message = String(result.error || "Backup failed")
            }
            refreshSoon()
        }, { passphrase: pw })
        if (!started)
            busy = false
    }

    function restore(path, password) {
        const ids = selectedIds()
        if (ids.length === 0) {
            messageOk = false
            message = "Choose at least one section to restore."
            return
        }
        busy = true
        message = ""
        const started = run(["restore", path, "--state-dir", stateDir, "--shell-dir", userDir]
            .concat(dirArgs(), sectionArgs()), result => {
            busy = false
            messageOk = result.ok === true
            if (result.ok) {
                message = "Restored  ·  " + describe(result.summary)
                    + (result.safetyBackup
                        ? "\nWhat was here before is kept as " + String(result.safetyBackup).split("/").pop()
                        : "")
                    + (result.passwordSafetyBackup
                        ? "\nThe previous password store is kept as " + String(result.passwordSafetyBackup).split("/").pop()
                        : "")
                    + (result.passwordSafetyError ? "\n" + result.passwordSafetyError : "")
                    + "\nReloading the bar…"
                passphrase = ""
                reloading = true
                reloadTimer.restart()
            } else {
                message = String(result.error || "Restore failed")
            }
        }, { passphrase: String(password || "") })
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
