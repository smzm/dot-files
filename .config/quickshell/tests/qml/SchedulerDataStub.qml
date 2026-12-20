pragma Singleton
import QtQuick

// Test stub: same surface as the real singleton; every call is recorded and
// answered with success, so the UI's own behaviour can be checked.
QtObject {
    id: root
    property var projects: []
    property var sched: ({})
    property var dayBox: ({})
    property string notice: ""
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
    function updateItem(k, id, n, d, dur, color, cb) {
        if (typeof color === "function") { cb = color; color = "" }
        var a = [k, id, n, d, dur]
        if (k !== "task" && color) a.push(color)
        rec("updateItem", a, cb)
    }
    function moveItem(k, id, tk, tid, index, cb) { rec("moveItem", [k, id, tk, tid, index], cb) }
    function undo(cb) { rec("undo", [], cb) }
    function cycleTask(id) { rec("cycleTask", [id]) }
    function addTask() {}
    function addModule() {}
    function createProject(name, desc, color, cb) {
        calls = calls.concat([{ name: "createProject", args: [name, desc, color] }])
        if (cb) cb(nextOk ? "p1" : "")
    }
    function setSleep() {}
    function setSleepOpen() {}
    function scheduleItem(day, kind, ref, start, dur, cb) { calls = calls.concat([{ name: "scheduleItem", args: [day, kind, ref, start, dur] }]); if (cb) cb({ ok: nextOk }) }
    function retargetBlock(day, id, kind, ref, cb) { calls = calls.concat([{ name: "retargetBlock", args: [day, id, kind, ref] }]); if (cb) cb({ ok: nextOk }) }
    function localDayKey() { return "2099-01-01" }
    function announce(t) { notice = t }
    function boxAdd(day, kind, ref, cb) { calls = calls.concat([{ name: "boxAdd", args: [day, kind, ref] }]); if (cb) cb({ ok: nextOk, duplicate: false }) }
    function pruneBox() {}
    function boxRemove(day, id, cb) { rec("boxRemove", [day, id], cb) }
    function boxClear(day, cb) { calls = calls.concat([{ name: "boxClear", args: [day] }]); if (cb) cb({ ok: nextOk, removed: 1 }) }
    function moveBlock(from, id, to, start, dur, cb) { calls = calls.concat([{ name: "moveBlock", args: [from, id, to, start, dur] }]); if (cb) cb({ ok: nextOk }) }
    function removeBlock(day, id, cb) { rec("removeBlock", [day, id], cb) }
    function setBlockNotify(day, id, on, cb) { rec("setBlockNotify", [day, id, on], cb) }
    function clearDay(day, cb) { calls = calls.concat([{ name: "clearDay", args: [day] }]); if (cb) cb({ ok: nextOk, removed: 1 }) }
    function getSettings(cb) { if (cb) cb({ ok: true }) }
    function setDataDir() {}
    function pick() {}
    function reset(projects, sched) { calls = []; actionError = ""; nextOk = true; root.sched = sched || ({}); root.dayBox = ({}); root.notice = ""; root.sleep = { on: false, start: 0, end: 7, open: false }; root.projects = projects }
}
