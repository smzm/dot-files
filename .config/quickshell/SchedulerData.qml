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

    readonly property string dataRoot: {
        const override = Quickshell.env("SCHEDULER_DATA_DIR")
        if (override && override.length > 0)
            return override + "/data"
        const configHome = Quickshell.env("XDG_CONFIG_HOME")
        if (configHome && configHome.length > 0)
            return configHome + "/Scheduler/data"
        return Quickshell.env("HOME") + "/.config/Scheduler/data"
    }
    readonly property string statePath: dataRoot + "/state.json"
    readonly property string script: Quickshell.shellPath("scripts/scheduler-ctl.py")

    property var state: ({})
    property var projects: []
    property var sched: ({})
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
        lastRaw = ""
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
        lastRaw = raw
        loaded = true
        error = ""
        revision++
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

    function removeTask(taskId, callback) {
        actionError = ""
        call(["remove-task", taskId], result => {
            const ok = finishAction(result)
            if (callback)
                callback(ok)
        })
    }

    function removeModule(projectId, moduleId, callback) {
        actionError = ""
        call(["remove-module", projectId, moduleId], result => {
            const ok = finishAction(result)
            if (callback)
                callback(ok)
        })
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
