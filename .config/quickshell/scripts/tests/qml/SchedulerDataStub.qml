pragma Singleton
import QtQuick

// Test stub: same surface as the real singleton; every call is recorded and
// answered with success, so the UI's own behaviour can be checked.
QtObject {
    id: root
    property var projects: []
    property var sched: ({})
    property var sleep: ({ on: true, start: 0, end: 7, open: false })
    property bool loaded: true
    property string error: ""
    property string actionError: ""
    property bool busy: false
    property bool picking: false
    property string dataRoot: "/tmp/x"
    property int revision: 0
    property var calls: []
    property bool nextOk: true

    function rec(name, args, cb) { calls = calls.concat([{ name: name, args: args }]); if (cb) cb(nextOk); }
    function target(kind, id) { return kind + ":" + id }
    function removeItems(t, cb) { rec("removeItems", [t], cb) }
    function removeProject(id, cb) { rec("removeProject", [id], cb) }
    function setStatus(k, id, s, cb) { rec("setStatus", [k, id, s], cb) }
    function bulkSetStatus(s, t, cb) { rec("bulkSetStatus", [s, t], cb) }
    function updateItem(k, id, n, d, dur, cb) { rec("updateItem", [k, id, n, d, dur], cb) }
    function cycleTask(id) { rec("cycleTask", [id]) }
    function addTask() {}
    function addModule() {}
    function createProject() {}
    function setSleep() {}
    function setSleepOpen() {}
    function scheduleItem() {}
    function moveBlock(from, id, to, start, dur, cb) { calls = calls.concat([{ name: "moveBlock", args: [from, id, to, start, dur] }]); if (cb) cb({ ok: nextOk }) }
    function removeBlock(day, id, cb) { rec("removeBlock", [day, id], cb) }
    function setBlockNotify(day, id, on, cb) { rec("setBlockNotify", [day, id, on], cb) }
    function clearDay(day, cb) { calls = calls.concat([{ name: "clearDay", args: [day] }]); if (cb) cb({ ok: nextOk, removed: 1 }) }
    function getSettings(cb) { if (cb) cb({ ok: true }) }
    function setDataDir() {}
    function setBackupDir() {}
    function backupNow() {}
    function listBackups() {}
    function restoreBackup() {}
    function pick() {}
    function reset(projects, sched) { calls = []; actionError = ""; nextOk = true; root.sched = sched || ({}); root.sleep = { on: false, start: 0, end: 7, open: false }; root.projects = projects }
}
