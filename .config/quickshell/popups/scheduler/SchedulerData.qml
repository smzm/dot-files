pragma Singleton
import Quickshell
import Quickshell.Io
import QtQuick

// Live view of the Scheduler app's own state file. The card never copies or
// owns the data: reads come straight from state.json and every edit goes
// through scripts/scheduler-ctl.py, which keeps the app's backup/timestamp
// contract intact. External edits by the Scheduler app appear here at once.
Singleton {
    id: root

    readonly property string configRoot: {
        const configHome = Quickshell.env("XDG_CONFIG_HOME")
        if (configHome && configHome.length > 0)
            return configHome
        return Quickshell.env("HOME") + "/.config"
    }
    // Shell-only settings (custom data / backup folder). They live in the
    // config folder and never move, so the shell can always find them.
    readonly property string settingsPath: {
        const override = Quickshell.env("SCHEDULER_SHELL_SETTINGS")
        if (override && override.length > 0)
            return override
        return configRoot + "/Scheduler/shell-settings.json"
    }
    readonly property string defaultDataRoot: {
        const override = Quickshell.env("SCHEDULER_DATA_DIR")
        if (override && override.length > 0)
            return override + "/data"
        return configRoot + "/Scheduler/data"
    }
    // Chosen in Settings; empty means the default folder.
    property string customDataDir: ""
    readonly property string dataRoot: customDataDir !== "" ? customDataDir : defaultDataRoot
    readonly property string statePath: dataRoot + "/state.json"
    readonly property string script: Quickshell.shellPath("popups/scheduler/scripts/scheduler-ctl.py")

    property var state: ({})
    property var projects: []
    property var sched: ({})
    // Day storage: { "YYYY-MM-DD": [{ id, kind, ref }] }. Things that belong
    // to a day but have no time on the timeline.
    property var dayBox: ({})
    // A short confirmation ("Added to Mon 21") that the page on screen shows
    // for a moment; cleared by itself.
    property string notice: ""
    // Sleep hours as stored in state.json (shared with the Scheduler app):
    // on, start and end hour, and `open` = the folded block is expanded.
    property var sleep: ({ on: true, start: 0, end: 7, open: false })
    property bool loaded: false
    property string error: ""
    property string actionError: ""
    property bool busy: false
    property int revision: 0
    property string lastRaw: ""

    function resetState() {
        state = ({})
        projects = []
        sched = ({})
        dayBox = ({})
        sleep = ({ on: true, start: 0, end: 7, open: false })
        lastRaw = ""
    }

    function consumeSettings(raw) {
        let dir = ""
        try {
            const parsed = JSON.parse(raw || "{}")
            if (parsed && typeof parsed.dataDir === "string")
                dir = parsed.dataDir
        } catch (e) {
            dir = ""
        }
        if (dir !== customDataDir)
            customDataDir = dir
    }

    function consume(raw) {
        if (!raw || raw.trim() === "") {
            loaded = true
            return
        }
        // reload() emits both loaded and textChanged for one change; parse
        // the same snapshot only once.
        if (raw === lastRaw && loaded)
            return
        let record
        try {
            record = JSON.parse(raw)
        } catch (e) {
            // A non-atomic edit can be caught mid-write. Keep the last good
            // view rather than flashing an empty card.
            console.warn("SchedulerData: could not parse state.json:", e)
            lastRaw = raw
            if (!loaded) {
                loaded = true
                error = "Scheduler data could not be read"
            }
            return
        }
        let st = null
        if (record && typeof record === "object") {
            if (record.state && typeof record.state === "object")
                st = record.state
            else if (Array.isArray(record.projects))
                st = record
        }
        if (!st) {
            loaded = true
            error = "Scheduler data has an unexpected format"
            return
        }
        state = st
        projects = Array.isArray(st.projects) ? st.projects : []
        sched = st.sched && typeof st.sched === "object" ? st.sched : ({})
        dayBox = st.dayBox && typeof st.dayBox === "object" && !Array.isArray(st.dayBox) ? st.dayBox : ({})
        const sl = st.sleep && typeof st.sleep === "object" ? st.sleep : ({})
        const nextSleep = {
            on: sl.on !== false,
            start: typeof sl.start === "number" ? sl.start : 0,
            end: typeof sl.end === "number" ? sl.end : 7,
            open: sl.open === true
        }
        // Only replace the object when a value really changed. The timeline
        // rebuilds its sleep rows from this object, so a reload that merely
        // confirms what is already shown (the common case right after a fold
        // toggle) must not disturb them mid-animation.
        if (nextSleep.on !== sleep.on || nextSleep.start !== sleep.start
                || nextSleep.end !== sleep.end || nextSleep.open !== sleep.open)
            sleep = nextSleep
        lastRaw = raw
        loaded = true
        error = ""
        revision++
        // A day that has passed keeps no storage: have the helper drop it.
        Qt.callLater(root.pruneBox)
    }

    function refresh() {
        file.reload()
    }

    // ---- actions: one serialized writer, then reload the live file ----

    property var queue: []

    function call(args, callback) {
        queue = queue.concat([{ args: args, callback: callback || null }])
        runNext()
    }

    function runNext() {
        if (ctl.running || queue.length === 0)
            return
        const job = queue[0]
        queue = queue.slice(1)
        ctl.job = job
        ctl.command = ["python3", script].concat(job.args)
        busy = true
        ctl.running = true
    }

    function finishAction(item) {
        actionError = ""
        if (!item || item.ok !== true) {
            actionError = item && item.error ? String(item.error) : "Scheduler action failed"
            console.warn("SchedulerData:", actionError)
            return false
        }
        return true
    }

    function createProject(name, desc, color, callback) {
        call(["create-project", name, desc || "", color || "#5e6ad2"], result => {
            const ok = finishAction(result)
            if (ok && result.project) {
                // Make the new project visible at once; the watched file
                // reload confirms it a beat later.
                let exists = false
                for (let i = 0; i < projects.length; i++)
                    if (projects[i] && projects[i].id === result.id)
                        exists = true
                if (!exists)
                    projects = projects.concat([result.project])
            }
            if (callback)
                callback(ok ? result.id : "")
        })
    }

    function cycleTask(taskId) {
        call(["cycle-task", taskId], result => finishAction(result))
    }

    function addTask(projectId, moduleId, name, desc, duration, callback) {
        call(["add-task", projectId, moduleId || "", name, desc || "", String(duration || 60)], result => {
            const id = finishAction(result) ? result.id : ""
            if (callback)
                callback(id)
        })
    }

    function addModule(projectId, parentId, name, desc, color, callback) {
        call(["add-module", projectId, parentId || "", name, desc || "", color || ""], result => {
            const id = finishAction(result) ? result.id : ""
            if (callback)
                callback(id)
        })
    }

    // ---- item actions ----
    // Targets are "kind:id" strings ("task:abc", "module:def", "project:ghi").
    // Removal always goes through bulk-remove / remove-project, so one
    // selection is one read and one atomic write. Callers are responsible
    // for asking first: nothing here confirms anything.

    function target(kind, id) { return kind + ":" + id }

    function removeItems(targets, callback) {
        actionError = ""
        if (!targets || targets.length === 0) {
            if (callback)
                callback(false)
            return
        }
        call(["bulk-remove"].concat(targets), result => {
            const ok = finishAction(result)
            if (ok && result.skipped && result.skipped.length > 0)
                actionError = result.skipped.length + (result.skipped.length === 1
                    ? " item was skipped (frozen or already gone)"
                    : " items were skipped (frozen or already gone)")
            if (callback)
                callback(ok)
        })
    }

    function removeProject(projectId, callback) {
        actionError = ""
        call(["remove-project", projectId], result => {
            const ok = finishAction(result)
            if (callback)
                callback(ok)
        })
    }

    function setStatus(kind, id, status, callback) {
        actionError = ""
        call(["set-status", kind, id, status], result => {
            const ok = finishAction(result)
            if (callback)
                callback(ok)
        })
    }

    function bulkSetStatus(status, targets, callback) {
        actionError = ""
        if (!targets || targets.length === 0) {
            if (callback)
                callback(false)
            return
        }
        call(["bulk-set-status", status].concat(targets), result => {
            const ok = finishAction(result)
            if (ok && result.skipped && result.skipped.length > 0)
                actionError = result.skipped.length + (result.skipped.length === 1
                    ? " item was skipped (frozen or already gone)"
                    : " items were skipped (frozen or already gone)")
            if (callback)
                callback(ok)
        })
    }

    // Edit name and description (and, for a task, its duration in minutes;
    // for a project or module, its own colour).
    function updateItem(kind, id, name, desc, duration, color, callback) {
        if (typeof color === "function") {
            callback = color
            color = ""
        }
        actionError = ""
        const args = ["update-item", kind, id, name, desc || ""]
        if (kind === "task") {
            if (duration > 0)
                args.push(String(duration))
        } else if (color !== undefined && color !== null && String(color) !== "") {
            args.push("", String(color))
        }
        call(args, result => {
            const ok = finishAction(result)
            if (callback)
                callback(ok)
        })
    }

    // Grab one module or task and drop it at `index` among the children of
    // (targetKind, targetId). The index is the combined child order the helper
    // uses: modules first, then tasks.
    function moveItem(kind, id, targetKind, targetId, index, callback) {
        actionError = ""
        call(["move-item", kind, id, targetKind, targetId, String(index)], result => {
            const ok = finishAction(result)
            if (callback)
                callback(ok)
        })
    }

    // Bring back the state from just before the last change (delete, edit,
    // move, schedule, ...).
    function undo(callback) {
        actionError = ""
        call(["undo"], result => {
            const ok = finishAction(result)
            if (callback)
                callback(ok)
        })
    }

    // ---- settings ----
    // These return the script's JSON result to `callback` ({ ok, error, ... });
    // errors are shown by the Settings page itself, not in actionError.

    function request(args, callback) {
        call(args, result => {
            if (callback)
                callback(result && typeof result === "object"
                    ? result : { ok: false, error: "Scheduler helper did not answer" })
        })
    }

    function getSettings(callback) { request(["get-settings"], callback) }
    function setDataDir(path, mode, callback) { request(["set-data-dir", path || "", mode || "use"], callback) }

    // ---- backup and restore ----
    // One JSON file in the Scheduler app's own export format. backupNow makes
    // scheduler-backup-<date>.json in the backup folder (or in `dir`);
    // restoreBackup replaces the current data with a file's, after saving a
    // pre-restore copy. The file watcher shows the restored data at once.
    function backupNow(dir, callback) { request(dir ? ["backup", dir] : ["backup"], callback) }
    function restoreBackup(path, callback) { request(["restore", path], callback) }
    function listBackups(callback) { request(["list-backups"], callback) }
    function setBackupDir(path, callback) { request(["set-backup-dir", path || ""], callback) }

    function setSleep(on, start, end, callback) {
        // Show the change at once; the file watcher confirms it a beat later.
        sleep = { on: on, start: start, end: end, open: sleep.open }
        request(["set-sleep", on ? "1" : "0", String(start), String(end)], callback)
    }

    // Folds or unfolds the sleep rows on the timeline. `open` is the same flag
    // the Scheduler app uses, so both always agree.
    function setSleepOpen(open, callback) {
        sleep = { on: sleep.on, start: sleep.start, end: sleep.end, open: open }
        request(["set-sleep-open", open ? "1" : "0"], callback)
    }

    // ---- timeline ----

    // Adds a block for a task, module or project to a day. `day` is
    // YYYY-MM-DD, `start` minutes since midnight. The callback gets the
    // helper's result ({ ok, id, start, dur, moved } or { ok: false, error }).
    function scheduleItem(day, kind, ref, start, dur, callback) {
        actionError = ""
        call(["schedule-item", day, kind, ref, String(Math.round(start)), String(Math.round(dur))], result => {
            const ok = finishAction(result)
            if (callback)
                callback(ok ? result : { ok: false, error: actionError })
        })
    }

    // Points one timeline block at a more specific task, module or project,
    // keeping its day, start and duration. The callback gets the helper's
    // result ({ ok, id, day, kind, ref, start, dur } or { ok: false, error }).
    function retargetBlock(day, blockId, kind, ref, callback) {
        actionError = ""
        call(["retarget-block", day, blockId, kind, ref], result => {
            const ok = finishAction(result)
            if (callback)
                callback(ok ? result : { ok: false, error: actionError })
        })
    }

    // Re-times and/or moves one block of the timeline. `fromDay` and `toDay`
    // are YYYY-MM-DD, `start` minutes since midnight. The callback gets the
    // helper's result ({ ok, id, day, start, dur } or { ok: false, error }).
    function moveBlock(fromDay, blockId, toDay, start, dur, callback) {
        actionError = ""
        call(["move-block", fromDay, blockId, toDay, String(Math.round(start)), String(Math.round(dur))], result => {
            const ok = finishAction(result)
            if (callback)
                callback(ok ? result : { ok: false, error: actionError })
        })
    }

    // Takes one block off the timeline. The task, module or project stays.
    function removeBlock(day, blockId, callback) {
        actionError = ""
        call(["remove-block", day, blockId], result => {
            const ok = finishAction(result)
            if (callback)
                callback(ok)
        })
    }

    // Turns the start and finish notifications of one block on or off. The
    // callback gets true when the helper accepted it.
    function setBlockNotify(day, blockId, on, callback) {
        actionError = ""
        call(["set-block-notify", day, blockId, on ? "1" : "0"], result => {
            const ok = finishAction(result)
            if (callback)
                callback(ok)
        })
    }

    // Shows `text` for a moment (see `notice`).
    function announce(text) {
        notice = text
        noticeTimer.restart()
    }

    Timer {
        id: noticeTimer
        interval: 2600
        onTriggered: root.notice = ""
    }

    // ---- day storage ----

    // Day storage only lives for today and the days ahead. The helper drops
    // past days on every save; this asks it to do so when the card opens and
    // when midnight passes, so an idle card never shows yesterday's list.
    property bool pruning: false

    function localDayKey() {
        const d = new Date()
        const two = n => (n < 10 ? "0" : "") + n
        return d.getFullYear() + "-" + two(d.getMonth() + 1) + "-" + two(d.getDate())
    }

    function hasPastBox() {
        const today = localDayKey()
        for (const key in dayBox)
            if (!/^\d{4}-\d{2}-\d{2}$/.test(key) || key < today)
                return true
        return false
    }

    function pruneBox() {
        if (pruning || !loaded || !hasPastBox())
            return
        pruning = true
        // Housekeeping: no error toast if it fails; the next check retries.
        call(["box-prune"], result => { root.pruning = false })
    }

    Timer {
        id: midnightWatch
        interval: 60000
        repeat: true
        running: true
        onTriggered: root.pruneBox()
    }

    // Puts a task, module or project into a day's storage. The callback gets
    // the helper's result ({ ok, id, duplicate } or { ok: false, error }).
    function boxAdd(day, kind, ref, callback) {
        actionError = ""
        call(["box-add", day, kind, ref], result => {
            const ok = finishAction(result)
            if (callback)
                callback(ok ? result : { ok: false, error: actionError })
        })
    }

    // Atomically moves a timeline block into storage for the same day. The
    // helper keeps an existing storage entry instead of making a duplicate.
    function boxFromTimeline(day, blockId, callback) {
        actionError = ""
        call(["box-from-timeline", day, blockId], result => {
            const ok = finishAction(result)
            if (callback)
                callback(ok ? result : { ok: false, error: actionError })
        })
    }

    // Takes one entry out of a day's storage. The item itself stays.
    function boxRemove(day, entryId, callback) {
        actionError = ""
        call(["box-remove", day, entryId], result => {
            const ok = finishAction(result)
            if (callback)
                callback(ok)
        })
    }

    // Empties a day's storage.
    function boxClear(day, callback) {
        actionError = ""
        call(["box-clear", day], result => {
            const ok = finishAction(result)
            if (callback)
                callback(ok ? result : { ok: false, error: actionError })
        })
    }

    // Takes every block off one day. The tasks, modules and projects stay.
    // The callback gets the helper's result ({ ok, removed } or
    // { ok: false, error }).
    function clearDay(day, callback) {
        actionError = ""
        call(["clear-day", day], result => {
            const ok = finishAction(result)
            if (callback)
                callback(ok ? result : { ok: false, error: actionError })
        })
    }

    // Native chooser (zenity/kdialog/yad via the helper). Kept off the action
    // queue because it waits for the person.
    property bool picking: false

    function pick(kind, callback) {
        if (picker.running)
            return
        picker.callback = callback || null
        picker.command = ["python3", script, kind === "folder" ? "pick-folder" : "pick-file"]
        picking = true
        picker.running = true
    }

    Process {
        id: picker
        property var callback: null

        stdout: StdioCollector {
            id: pickOutput
            onStreamFinished: {
                let parsed = null
                try {
                    parsed = JSON.parse(text)
                } catch (e) {
                    parsed = { ok: false, error: "No answer from the file chooser" }
                }
                const cb = picker.callback
                picker.callback = null
                root.picking = false
                if (cb)
                    cb(parsed)
            }
        }
        onExited: root.picking = false
    }

    FileView {
        id: settingsFile
        path: root.settingsPath
        watchChanges: true
        printErrors: false

        onLoaded: root.consumeSettings(settingsFile.text())
        onFileChanged: settingsFile.reload()
        onLoadFailed: root.customDataDir = ""
    }

    FileView {
        id: file
        path: root.statePath
        watchChanges: true
        printErrors: false

        onLoaded: root.consume(file.text())
        onTextChanged: root.consume(file.text())
        onFileChanged: file.reload()
        onLoadFailed: error => {
            if (error === FileViewError.FileNotFound) {
                root.resetState()
                root.loaded = true
                root.error = ""
            } else {
                root.loaded = true
                root.error = "Could not read Scheduler data"
            }
        }
    }

    Process {
        id: ctl
        property var job: null

        stdout: StdioCollector {
            id: output
            onStreamFinished: {
                const job = ctl.job
                if (!job)
                    return
                let parsed = null
                try {
                    parsed = JSON.parse(text)
                } catch (e) {
                    parsed = null
                }
                if (job.callback)
                    job.callback(parsed)
            }
        }

        onExited: {
            ctl.job = null
            root.refresh()
            Qt.callLater(() => {
                root.runNext()
                root.busy = ctl.running || root.queue.length > 0
            })
        }
    }
}
