.pragma library

// Shared read-only logic for the bar's scheduler card. The Scheduler app's
// state.json is the single source of truth; these helpers resolve its
// projects, nested modules, tasks and daily schedule entries into flat,
// easy-to-render rows.

var COLORS = ["#5e6ad2", "#26b5ce", "#4cb782", "#f2994a", "#eb5757", "#a77be4"]
var STATUS = [["todo", "Not started"], ["doing", "In progress"], ["done", "Done"]]
var PRIORITY = ["No priority", "Low", "Medium", "High", "Urgent"]
var KIND_LABEL = { project: "Project", module: "Module", task: "Task" }
// Day storage has a colour of its own (a warm amber) so it never reads as the
// timeline's accent: the tray button, its sheet and the day picker all use it.
var BOX_COLOR = "#FFB547"
// QML's JS engine has no Intl data, so date labels are assembled here rather
// than asking Date.toLocaleDateString for month and weekday names.
var MONTHS = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]
var WEEKDAYS = ["Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"]
var WEEKDAYS_SHORT = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"]

// A description on one line: line breaks and runs of spaces become a single
// separator, so multi-line text (Purpose / Final result / ...) never grows a
// row that has room for one line.
function oneLine(text) {
    return String(text === undefined || text === null ? "" : text)
        .replace(/[ \t]{2,}/g, " ")
        .replace(/\s*[\r\n]+\s*/g, "  \u00b7  ")
        .trim()
}

function pad2(n) {
    return (n < 10 ? "0" : "") + n
}

function ymd(d) {
    return d.getFullYear() + "-" + pad2(d.getMonth() + 1) + "-" + pad2(d.getDate())
}

function dateForOffset(offset) {
    var d = new Date()
    d.setHours(12, 0, 0, 0)
    d.setDate(d.getDate() + offset)
    return d
}

function keyForOffset(offset) {
    return ymd(dateForOffset(offset))
}

function dayLabel(offset) {
    if (offset === 0)
        return "Today"
    if (offset === -1)
        return "Yesterday"
    if (offset === 1)
        return "Tomorrow"
    var d = dateForOffset(offset)
    return WEEKDAYS[d.getDay()] + ", " + MONTHS[d.getMonth()] + " " + d.getDate()
}

function dateSubLabel(offset) {
    var d = dateForOffset(offset)
    return WEEKDAYS_SHORT[d.getDay()] + ", " + MONTHS[d.getMonth()] + " " + d.getDate()
}

function timeLabel(minutes) {
    var m = Math.max(0, Math.min(1440, Math.round(Number(minutes) || 0)))
    var h = Math.floor(m / 60) % 24
    return pad2(h) + ":" + pad2(m % 60)
}

function durationLabel(minutes) {
    var m = Math.max(0, Math.round(Number(minutes) || 0))
    if (m < 60)
        return m + "m"
    var h = Math.floor(m / 60)
    var r = m % 60
    return r > 0 ? h + "h " + r + "m" : h + "h"
}

// Minutes from what a person types: "45", "45m", "1h", "1.5h", "1h30",
// "1h 30m" or "1:30". Rounded to 5 minutes and kept between 5 and 1440;
// 0 when the text can't be read.
function parseDuration(text) {
    var t = String(text || "").trim().toLowerCase().replace(/\s+/g, "")
    if (t === "")
        return 0
    var minutes = NaN
    var m
    if ((m = /^(\d+):(\d{1,2})$/.exec(t)))
        minutes = Number(m[1]) * 60 + Number(m[2])
    else if ((m = /^(\d+(?:[.,]\d+)?)(?:h|hr|hrs|hour|hours)(?:(\d+)(?:m|min|mins|minutes)?)?$/.exec(t)))
        minutes = Number(m[1].replace(",", ".")) * 60 + (m[2] ? Number(m[2]) : 0)
    else if ((m = /^(\d+(?:[.,]\d+)?)(?:m|min|mins|minute|minutes)?$/.exec(t)))
        minutes = Number(m[1].replace(",", "."))
    if (!isFinite(minutes) || minutes <= 0)
        return 0
    return Math.max(5, Math.min(1440, Math.round(minutes / 5) * 5))
}

function validList(v) {
    if (!v)
        return []
    if (Array.isArray(v))
        return v
    // QML can hand nested arrays back as list-like wrappers when they cross
    // a delegate's modelData boundary; treat any indexed sequence as a list.
    if (typeof v === "object" && typeof v.length === "number") {
        var out = []
        for (var i = 0; i < v.length; i++)
            out.push(v[i])
        return out
    }
    return []
}

function findProject(projects, id) {
    var list = validList(projects)
    for (var i = 0; i < list.length; i++)
        if (list[i] && list[i].id === id)
            return list[i]
    return null
}

function findModule(project, moduleId) {
    if (!project || !moduleId)
        return null
    return findModuleIn(validList(project.modules), moduleId, [])
}

function findModuleIn(list, moduleId, trail) {
    for (var i = 0; i < list.length; i++) {
        var m = list[i]
        if (!m)
            continue
        var chain = trail.concat([m])
        if (m.id === moduleId)
            return { module: m, chain: chain }
        var hit = findModuleIn(validList(m.modules), moduleId, chain)
        if (hit)
            return hit
    }
    return null
}

function walkTasksInModule(module, out) {
    var tasks = validList(module.tasks)
    for (var i = 0; i < tasks.length; i++)
        if (tasks[i])
            out.push(tasks[i])
    var mods = validList(module.modules)
    for (var j = 0; j < mods.length; j++)
        if (mods[j])
            walkTasksInModule(mods[j], out)
}

function moduleTasks(module) {
    var out = []
    if (module)
        walkTasksInModule(module, out)
    return out
}

function projectTasks(project) {
    var out = []
    if (!project)
        return out
    var direct = validList(project.tasks)
    for (var i = 0; i < direct.length; i++)
        if (direct[i])
            out.push(direct[i])
    var mods = validList(project.modules)
    for (var j = 0; j < mods.length; j++)
        if (mods[j])
            walkTasksInModule(mods[j], out)
    return out
}

function progressOf(tasks) {
    var list = validList(tasks)
    var done = 0
    for (var i = 0; i < list.length; i++)
        if (list[i] && list[i].status === "done")
            done++
    var n = list.length
    return {
        n: n,
        done: done,
        pct: n > 0 ? Math.round(done * 100 / n) : 0
    }
}

function moduleProgress(module) {
    return progressOf(moduleTasks(module))
}

function projectProgress(project) {
    return progressOf(projectTasks(project))
}

function moduleColor(chain, project) {
    if (chain && chain.length) {
        for (var i = chain.length - 1; i >= 0; i--)
            if (chain[i] && chain[i].color)
                return chain[i].color
    }
    return (project && project.color) || COLORS[0]
}

function resolve(projects, kind, ref) {
    var list = validList(projects)
    if (kind === "project") {
        var p = findProject(list, ref)
        if (!p)
            return null
        return {
            kind: "project", item: p, project: p, module: null,
            chain: [], color: p.color || COLORS[0], name: p.name || "Untitled"
        }
    }
    for (var i = 0; i < list.length; i++) {
        var project = list[i]
        if (!project)
            continue
        if (kind === "module") {
            var found = findModuleIn(validList(project.modules), ref, [])
            if (found) {
                var m = found.module
                return {
                    kind: "module", item: m, project: project, module: m,
                    chain: found.chain,
                    color: moduleColor(found.chain, project),
                    name: m.name || "Untitled module"
                }
            }
        } else if (kind === "task") {
            var direct = validList(project.tasks)
            for (var t = 0; t < direct.length; t++) {
                if (direct[t] && direct[t].id === ref) {
                    return {
                        kind: "task", item: direct[t], project: project, module: null,
                        chain: [], color: project.color || COLORS[0],
                        name: direct[t].name || "Untitled task"
                    }
                }
            }
            var hit = resolveTaskInModules(validList(project.modules), ref, project, [])
            if (hit)
                return hit
        }
    }
    return null
}

function resolveTaskInModules(list, ref, project, trail) {
    for (var i = 0; i < list.length; i++) {
        var m = list[i]
        if (!m)
            continue
        var chain = trail.concat([m])
        var tasks = validList(m.tasks)
        for (var j = 0; j < tasks.length; j++) {
            if (tasks[j] && tasks[j].id === ref) {
                return {
                    kind: "task", item: tasks[j], project: project, module: m,
                    chain: chain, color: moduleColor(chain, project),
                    name: tasks[j].name || "Untitled task"
                }
            }
        }
        var hit = resolveTaskInModules(validList(m.modules), ref, project, chain)
        if (hit)
            return hit
    }
    return null
}

function isScheduled(sched, dayKey, kind, id) {
    var list = sched && Array.isArray(sched[dayKey]) ? sched[dayKey] : []
    for (var i = 0; i < list.length; i++) {
        var b = list[i]
        if (b && b.kind === kind && b.ref === id)
            return b
    }
    return null
}

function taskDueLabel(task) {
    if (!task || !task.due)
        return { label: "", overdue: false }
    var d = new Date(String(task.due) + "T12:00:00")
    if (isNaN(d.getTime()))
        return { label: "", overdue: false }
    var today = new Date()
    today.setHours(12, 0, 0, 0)
    var label = MONTHS[d.getMonth()] + " " + d.getDate()
    if (d.getFullYear() !== today.getFullYear())
        label += ", " + d.getFullYear()
    return {
        label: label,
        overdue: task.status !== "done" && d.getTime() < today.getTime()
    }
}

function priorityLabel(task) {
    var p = task ? Number(task.pri) : 0
    return PRIORITY[p] || PRIORITY[0]
}

function statusLabel(task) {
    var s = task ? task.status : "todo"
    for (var i = 0; i < STATUS.length; i++)
        if (STATUS[i][0] === s)
            return STATUS[i][1]
    return STATUS[0][1]
}

// "todo", "doing" or "done" for a timeline block. A task reports its own
// status; a module or project reports "done" when every task is done,
// "doing" when work has started (any task in progress or finished), "todo"
// when nothing has, and "" when it has no tasks at all.
function blockStatus(kind, item) {
    if (kind === "task")
        return (item && item.status) || "todo"
    var tasks = kind === "module" ? moduleTasks(item) : projectTasks(item)
    if (tasks.length === 0)
        return ""
    var done = 0, started = 0
    for (var i = 0; i < tasks.length; i++) {
        var st = (tasks[i] && tasks[i].status) || "todo"
        if (st === "done")
            done++
        if (st !== "todo")
            started++
    }
    return done === tasks.length ? "done" : (started > 0 ? "doing" : "todo")
}

// How strongly a timeline block is filled and outlined for its status:
// not started is light and hollow, in progress is vivid, done is calm.
// Blocks in the past stay faint whatever their status.
function blockLook(status, done, past, hover) {
    if (past)
        return { a0: hover ? 0.2 : 0.13, a1: hover ? 0.1 : 0.05, border: 0.3 }
    if (done)
        return { a0: hover ? 0.28 : 0.18, a1: hover ? 0.13 : 0.07, border: 0.42 }
    if (status === "doing")
        return { a0: hover ? 0.68 : 0.56, a1: hover ? 0.38 : 0.28, border: 0.9 }
    return { a0: hover ? 0.26 : 0.11, a1: hover ? 0.12 : 0.035, border: 0.5 }
}

// Entries for one day, with visual lanes so overlapping blocks never cover
// each other. A small minimum duration keeps five-minute tasks readable.
function timelineBlocks(projects, sched, dayKey) {
    var raw = sched && Array.isArray(sched[dayKey]) ? sched[dayKey] : []
    var out = []
    for (var i = 0; i < raw.length; i++) {
        var b = raw[i]
        if (!b || !isFinite(b.start) || !isFinite(b.dur))
            continue
        var r = resolve(projects, b.kind, b.ref)
        if (!r)
            continue
        var start = Math.max(0, Math.min(1440, Number(b.start)))
        var dur = Math.max(5, Number(b.dur) || 60)
        var visualDur = Math.max(dur, 20)
        out.push({
            id: b.id || (b.kind + "-" + b.ref + "-" + start),
            kind: b.kind,
            ref: b.ref,
            start: start,
            dur: dur,
            end: Math.min(1440, start + visualDur),
            name: r.name,
            color: r.color,
            projectId: r.project.id,
            projectName: r.project.name || "",
            moduleId: r.module ? r.module.id : "",
            chainIds: r.chain.map(function (m) { return m.id }),
            status: blockStatus(b.kind, r.item),
            done: (b.kind === "task" && r.item.status === "done")
                || (b.kind === "module" && moduleProgress(r.item).n > 0
                    && moduleProgress(r.item).done === moduleProgress(r.item).n),
            // Start / finish notifications (stored on the block by the helper
            // and shared with the Scheduler app). Only tasks and modules can
            // notify.
            canNotify: b.kind === "task" || b.kind === "module",
            notifyOn: !!(b.notify && (b.notify.start || b.notify.end)),
            lane: 0,
            lanes: 1
        })
    }
    return assignLanes(out)
}

// Lane assignment for a list of blocks (sorted in place). Used on its own
// too, so a block that was just dragged can be laid out again before the
// saved state has caught up.
function assignLanes(out) {
    out.sort(function (a, b) { return a.start - b.start || b.end - a.end })

    // First pass: standard interval-graph lane assignment. Every block gets
    // a lane that no overlapping block occupies.
    var laneEnds = []
    for (var k = 0; k < out.length; k++) {
        var x = out[k]
        var placed = -1
        for (var l = 0; l < laneEnds.length; l++) {
            if (laneEnds[l] <= x.start + 0.001) {
                placed = l
                break
            }
        }
        if (placed < 0) {
            placed = laneEnds.length
            laneEnds.push(x.end)
        } else {
            laneEnds[placed] = x.end
        }
        x.lane = placed
    }

    // Second pass: how many columns this block actually needs. A block only
    // shares its width with blocks it directly overlaps (and their mutual
    // overlaps), so an isolated afternoon item stays full-width even when it
    // sits in the same busy day as the morning cluster.
    function overlaps(a, b) {
        return a !== b && a.start < b.end - 0.001 && b.start < a.end - 0.001
    }
    for (var i = 0; i < out.length; i++) {
        var self = out[i]
        var cluster = []
        for (var j = 0; j < out.length; j++) {
            if (out[j] === self || overlaps(self, out[j]))
                cluster.push(out[j])
        }
        var depth = 1
        for (var c = 0; c < cluster.length; c++) {
            var at = cluster[c].start
            var live = 0
            for (var e = 0; e < cluster.length; e++) {
                if (cluster[e].start <= at + 0.001 && cluster[e].end > at + 0.001)
                    live++
            }
            if (live > depth)
                depth = live
        }
        self.lanes = depth
    }
    return out
}

// A copy of `list` where block `id` has a new start and duration, laid out
// again. This is how a drop is shown at once while the helper is still saving.
function withOverride(list, id, start, dur) {
    var copy = []
    for (var i = 0; i < list.length; i++) {
        var b = {}
        for (var k in list[i])
            b[k] = list[i][k]
        if (b.id === id) {
            b.start = Math.max(0, Math.min(1440, Number(start)))
            b.dur = Math.max(5, Number(dur))
            b.end = Math.min(1440, b.start + Math.max(b.dur, 20))
        }
        b.lane = 0
        b.lanes = 1
        copy.push(b)
    }
    return assignLanes(copy)
}

// A copy of `list` without block `id`, laid out again.
function withoutBlock(list, id) {
    var copy = []
    for (var i = 0; i < list.length; i++) {
        if (list[i].id === id)
            continue
        var b = {}
        for (var k in list[i])
            b[k] = list[i][k]
        b.lane = 0
        b.lanes = 1
        copy.push(b)
    }
    return assignLanes(copy)
}

// "Fri, Dec 18" for a day key; the key itself when it is not a real day.
function dayTitle(key) {
    var p = parseKey(key)
    if (!p)
        return String(key)
    var d = new Date(p.y, p.m, p.d, 12)
    return WEEKDAYS_SHORT[d.getDay()] + ", " + MONTHS[p.m] + " " + p.d
}

// `key` moved by whole days ("2026-12-17", 1 -> "2026-12-18").
function shiftKey(key, delta) {
    var p = parseKey(key)
    if (!p)
        return null
    return ymd(new Date(p.y, p.m, p.d + delta, 12))
}

// Pull a colour towards grey: 0 leaves it alone, 1 is fully grey. Used for
// blocks that lie in the past.
function mutedColor(color, amount) {
    var c = String(color || "#5e6ad2")
    if (c.charAt(0) !== "#" || c.length !== 7)
        return c
    var v = parseInt(c.slice(1), 16)
    var r = (v >> 16) & 255
    var g = (v >> 8) & 255
    var b = v & 255
    var grey = 0.3 * r + 0.59 * g + 0.11 * b
    var t = Math.max(0, Math.min(1, amount))
    r = Math.round(r + (grey - r) * t)
    g = Math.round(g + (grey - g) * t)
    b = Math.round(b + (grey - b) * t)
    return "#" + ((1 << 24) + (r << 16) + (g << 8) + b).toString(16).slice(1)
}

function dayStats(projects, sched, dayKey) {
    var list = timelineBlocks(projects, sched, dayKey)
    var minutes = 0
    var done = 0
    for (var i = 0; i < list.length; i++) {
        minutes += list[i].dur
        if (list[i].done)
            done++
    }
    return { count: list.length, minutes: minutes, done: done }
}

// ---- day storage ----
// Things that belong to a day but have no time on it. `box` is
// state.dayBox: { "YYYY-MM-DD": [{ id, kind, ref }] }.

// The day's stored entries, resolved against the projects. Entries whose item
// is gone are left out (the helper prunes them the next time it saves).
function dayBoxEntries(projects, box, dayKey) {
    // Storage only exists from today on. The helper deletes the rest, but a
    // past day must read as empty even in the moment before it does.
    if (!boxDayOpen(dayKey))
        return []
    var raw = box && Array.isArray(box[dayKey]) ? box[dayKey] : []
    var out = []
    for (var i = 0; i < raw.length; i++) {
        var e = raw[i]
        if (!e || !e.id)
            continue
        var r = resolve(projects, e.kind, e.ref)
        if (!r)
            continue
        var detail = ""
        var done = false
        var status = ""
        if (e.kind === "task") {
            status = r.item.status || "todo"
            done = status === "done"
            detail = durationLabel(blockDuration("task", r.item))
        } else {
            var prog = e.kind === "module" ? moduleProgress(r.item) : projectProgress(r.item)
            done = prog.n > 0 && prog.done === prog.n
            detail = prog.n > 0 ? prog.done + "/" + prog.n + " tasks" : "No tasks"
        }
        out.push({
            id: String(e.id),
            kind: e.kind,
            ref: e.ref,
            name: r.name,
            color: r.color,
            dur: blockDuration(e.kind, r.item),
            projectId: r.project.id,
            projectName: e.kind === "project" ? "" : (r.project.name || ""),
            moduleId: r.module ? r.module.id : "",
            chainIds: r.chain.map(function (m) { return m.id }),
            trail: r.chain.slice(0, e.kind === "module" ? -1 : r.chain.length)
                .map(function (m) { return m.name || "" }).join(" \u203a "),
            status: status,
            done: done,
            frozen: r.project.frozen === true,
            detail: detail
        })
    }
    return out
}

function dayBoxCount(projects, box, dayKey) {
    return dayBoxEntries(projects, box, dayKey).length
}

// True for today and every later day: the only days that can hold storage.
// Day keys compare as strings.
function boxDayOpen(dayKey) {
    return parseKey(dayKey) !== null && String(dayKey) >= keyForOffset(0)
}

// Which days of a month hold stored items: { "<day number>": count }. Only
// today and later can appear.
function boxMarks(projects, box, year, month) {
    var out = {}
    if (!box)
        return out
    var count = new Date(year, month + 1, 0).getDate()
    for (var d = 1; d <= count; d++) {
        var key = keyForDate(year, month, d)
        if (!boxDayOpen(key))
            continue
        var n = dayBoxCount(projects, box, key)
        if (n > 0)
            out[d] = n
    }
    return out
}

// The next `count` days from today as quick choices:
// [{ key, label, sub }] ("Today", "Tomorrow", then "Wed" / "23").
function quickDays(count) {
    var out = []
    for (var i = 0; i < count; i++) {
        var d = dateForOffset(i)
        out.push({
            key: ymd(d),
            offset: i,
            label: i === 0 ? "Today" : (i === 1 ? "Tomorrow" : WEEKDAYS_SHORT[d.getDay()]),
            sub: MONTHS[d.getMonth()] + " " + d.getDate()
        })
    }
    return out
}

// One layer of the project tree for the day-storage browser. `path` is the
// way in: [] shows the projects; [{kind:"project", id}] the modules and tasks
// of that project; further {kind:"module", id} entries go one module deeper.
// Returns null when the way no longer exists. Each entry says whether it can
// be entered (`canEnter`).
function browseEntries(projects, path) {
    var list = validList(projects)
    var out = []
    var i
    if (!path || path.length === 0) {
        for (i = 0; i < list.length; i++) {
            var p = list[i]
            if (!p)
                continue
            var prog = projectProgress(p)
            out.push({
                kind: "project", ref: p.id, name: p.name || "Untitled", projectName: "", trail: "",
                color: p.color || COLORS[0], frozen: p.frozen === true,
                done: prog.n > 0 && prog.done === prog.n,
                detail: prog.n > 0 ? prog.done + "/" + prog.n + " tasks" : "No tasks",
                canEnter: validList(p.modules).length + validList(p.tasks).length > 0
            })
        }
        return out
    }
    var project = findProject(list, path[0].id)
    if (!project)
        return null
    var chain = []
    var node = project
    for (i = 1; i < path.length; i++) {
        var next = null
        var kids = validList(node.modules)
        for (var k = 0; k < kids.length; k++)
            if (kids[k] && kids[k].id === path[i].id)
                next = kids[k]
        if (!next)
            return null
        chain = chain.concat([next])
        node = next
    }
    var frozen = project.frozen === true
    var mods = validList(node.modules)
    for (i = 0; i < mods.length; i++) {
        var m = mods[i]
        if (!m)
            continue
        var sub = chain.concat([m])
        var mp = moduleProgress(m)
        out.push({
            kind: "module", ref: m.id, name: m.name || "Untitled module", projectName: "", trail: "",
            color: moduleColor(sub, project), frozen: frozen,
            done: mp.n > 0 && mp.done === mp.n,
            detail: mp.n > 0 ? mp.done + "/" + mp.n + " tasks" : "No tasks",
            canEnter: validList(m.modules).length + validList(m.tasks).length > 0
        })
    }
    var tasks = validList(node.tasks)
    for (i = 0; i < tasks.length; i++) {
        if (!tasks[i])
            continue
        var te = taskEntry(tasks[i], project, chain, frozen)
        te.projectName = ""
        te.trail = ""
        te.canEnter = false
        out.push(te)
    }
    return out
}

// Search across every level at once: projects, then modules, then tasks.
function browseSearch(projects, query, sched, dayKey) {
    var all = pickerEntries(projects, "project", query, sched, dayKey)
        .concat(pickerEntries(projects, "module", query, sched, dayKey))
        .concat(pickerEntries(projects, "task", query, sched, dayKey))
    for (var i = 0; i < all.length; i++)
        all[i].canEnter = false
    return all
}

function inDayBox(box, dayKey, kind, ref) {
    var raw = box && Array.isArray(box[dayKey]) ? box[dayKey] : []
    for (var i = 0; i < raw.length; i++)
        if (raw[i] && raw[i].kind === kind && raw[i].ref === ref)
            return raw[i]
    return null
}

// First start (a multiple of `step` minutes) at which a block of `dur`
// minutes fits on the day without sitting on another block or on the sleep
// hours. The search begins at `from` (the time now on today, 09:00 on other
// days) and wraps to the start of the day; when nothing is free the block
// goes at `from` anyway, because overlapping blocks are allowed.
function nextFreeStart(sched, dayKey, dur, from, sleep, step) {
    step = step > 0 ? step : 30
    dur = Math.max(5, Math.min(1440, Number(dur) || 60))
    var busy = []
    var raw = sched && Array.isArray(sched[dayKey]) ? sched[dayKey] : []
    for (var i = 0; i < raw.length; i++) {
        var b = raw[i]
        if (b && isFinite(b.start) && isFinite(b.dur))
            busy.push([Number(b.start), Number(b.start) + Math.max(5, Number(b.dur))])
    }
    if (sleep && sleep.on !== false && isFinite(sleep.start) && isFinite(sleep.end)
            && sleep.start !== sleep.end) {
        var s0 = sleep.start * 60
        var s1 = sleep.end * 60
        if (s0 < s1) {
            busy.push([s0, s1])
        } else {
            busy.push([0, s1])
            busy.push([s0, 1440])
        }
    }
    var last = 1440 - dur
    function free(t) {
        for (var k = 0; k < busy.length; k++)
            if (t < busy[k][1] && t + dur > busy[k][0])
                return false
        return true
    }
    var base = Math.max(0, Math.min(last, Math.ceil(Number(from) / step) * step))
    var t
    for (t = base; t <= last; t += step)
        if (free(t))
            return t
    for (t = 0; t < base; t += step)
        if (free(t))
            return t
    return base
}

function projectSummary(project) {
    var p = progressOf(projectTasks(project))
    var directModules = validList(project && project.modules).length
    var directTasks = validList(project && project.tasks).length
    return {
        total: p.n,
        done: p.done,
        pct: p.pct,
        modules: directModules,
        directTasks: directTasks,
        scheduled: 0
    }
}

function moduleSummary(project, module) {
    var p = progressOf(moduleTasks(module))
    return {
        total: p.n,
        done: p.done,
        pct: p.pct,
        submodules: validList(module && module.modules).length,
        directTasks: validList(module && module.tasks).length,
        color: moduleColor([module], project)
    }
}

function colorAlpha(color, alpha) {
    // QML's Qt.rgba is not available in a pragma library, so return a
    // #AARRGGBB string. Works for the project palette's #RRGGBB values.
    var c = String(color || "#5e6ad2")
    if (c.charAt(0) === "#" && c.length === 7) {
        var a = Math.max(0, Math.min(255, Math.round(alpha * 255)))
        var hex = a.toString(16)
        if (hex.length < 2)
            hex = "0" + hex
        return "#" + hex + c.slice(1)
    }
    return c
}

function lighten(color, amount) {
    var c = String(color || "#5e6ad2")
    if (c.charAt(0) !== "#" || c.length !== 7)
        return c
    var v = parseInt(c.slice(1), 16)
    var r = (v >> 16) & 255
    var g = (v >> 8) & 255
    var b = v & 255
    var t = Math.max(0, Math.min(1, amount))
    r = Math.round(r + (255 - r) * t)
    g = Math.round(g + (255 - g) * t)
    b = Math.round(b + (255 - b) * t)
    return "#" + ((1 << 24) + (r << 16) + (g << 8) + b).toString(16).slice(1)
}

// A #RRGGBB colour from whatever the palette or hex field produced. Accepts
// an optional leading '#', three-digit shorthand and either case; returns
// `fallback` (or "") when the text is not a colour.
function normalizeHex(value, fallback) {
    var s = String(value === undefined || value === null ? "" : value).trim().toLowerCase()
    if (s === "")
        return fallback === undefined ? "" : fallback
    if (s.charAt(0) !== "#")
        s = "#" + s
    if (/^#[0-9a-f]{3}$/.test(s))
        s = "#" + s.charAt(1) + s.charAt(1) + s.charAt(2) + s.charAt(2) + s.charAt(3) + s.charAt(3)
    if (/^#[0-9a-f]{6}$/.test(s))
        return s
    return fallback === undefined ? "" : fallback
}

function hexToRgb(value) {
    var n = normalizeHex(value, "")
    if (n === "")
        return null
    var v = parseInt(n.slice(1), 16)
    return { r: (v >> 16) & 255, g: (v >> 8) & 255, b: v & 255 }
}

function rgbToHsv(r, g, b) {
    r = r / 255
    g = g / 255
    b = b / 255
    var max = Math.max(r, g, b)
    var min = Math.min(r, g, b)
    var d = max - min
    var h = 0
    if (d !== 0) {
        if (max === r)
            h = ((g - b) / d) % 6
        else if (max === g)
            h = (b - r) / d + 2
        else
            h = (r - g) / d + 4
        h *= 60
        if (h < 0)
            h += 360
    }
    return { h: h, s: max === 0 ? 0 : d / max, v: max }
}

function hsvToRgb(h, s, v) {
    h = ((h % 360) + 360) % 360
    s = Math.max(0, Math.min(1, s))
    v = Math.max(0, Math.min(1, v))
    var c = v * s
    var x = c * (1 - Math.abs(((h / 60) % 2) - 1))
    var m = v - c
    var r = 0, g = 0, b = 0
    if (h < 60) { r = c; g = x }
    else if (h < 120) { r = x; g = c }
    else if (h < 180) { g = c; b = x }
    else if (h < 240) { g = x; b = c }
    else if (h < 300) { r = x; b = c }
    else { r = c; b = x }
    return {
        r: Math.round((r + m) * 255),
        g: Math.round((g + m) * 255),
        b: Math.round((b + m) * 255)
    }
}

function hexToHsv(value) {
    var rgb = hexToRgb(value)
    if (!rgb)
        return null
    return rgbToHsv(rgb.r, rgb.g, rgb.b)
}

function hsvToHex(h, s, v) {
    var rgb = hsvToRgb(h, s, v)
    return "#" + ((1 << 24) + (rgb.r << 16) + (rgb.g << 8) + rgb.b).toString(16).slice(1)
}

// Default length of a new block: a task's own duration (5 min steps, 5 min to
// 24 h, 60 when unset); modules and projects get an hour.
function blockDuration(kind, item) {
    if (kind !== "task")
        return 60
    var d = Number(item && item.duration)
    if (!isFinite(d) || d < 5 || d > 1440)
        return 60
    return Math.max(5, Math.round(d / 5) * 5)
}

function collectModules(list, project, trail, out) {
    var mods = validList(list)
    for (var i = 0; i < mods.length; i++) {
        var m = mods[i]
        if (!m)
            continue
        var chain = trail.concat([m])
        out.push({ module: m, project: project, chain: chain })
        collectModules(m.modules, project, chain, out)
    }
}

// Everything a block can point at, flattened for the "add to timeline" list.
// `kind` is "task", "module" or "project"; `query` filters on the item, its
// module path and its project name. Finished tasks sink to the bottom.
function pickerEntries(projects, kind, query, sched, dayKey) {
    var q = String(query || "").trim().toLowerCase()
    var out = []
    var list = validList(projects)

    function push(entry) {
        var hay = (entry.name + " " + entry.projectName + " " + entry.trail).toLowerCase()
        if (q !== "" && hay.indexOf(q) < 0)
            return
        entry.scheduled = isScheduled(sched, dayKey, entry.kind, entry.ref) !== null
        out.push(entry)
    }

    for (var i = 0; i < list.length; i++) {
        var p = list[i]
        if (!p)
            continue
        var frozen = p.frozen === true
        var pname = p.name || "Untitled"
        if (kind === "project") {
            var prog = projectProgress(p)
            push({
                kind: "project", ref: p.id, name: pname, projectName: "", trail: "",
                color: p.color || COLORS[0], dur: 60, frozen: frozen, done: prog.n > 0 && prog.done === prog.n,
                detail: prog.n > 0 ? prog.done + "/" + prog.n + " tasks" : "No tasks"
            })
        } else if (kind === "module") {
            var mods = []
            collectModules(p.modules, p, [], mods)
            for (var j = 0; j < mods.length; j++) {
                var mh = mods[j]
                var mp = moduleProgress(mh.module)
                push({
                    kind: "module", ref: mh.module.id, name: mh.module.name || "Untitled module",
                    projectName: pname,
                    trail: mh.chain.slice(0, -1).map(function (x) { return x.name || "" }).join(" \u203a "),
                    color: moduleColor(mh.chain, p), dur: 60, frozen: frozen,
                    done: mp.n > 0 && mp.done === mp.n,
                    detail: mp.n > 0 ? mp.done + "/" + mp.n + " tasks" : "No tasks"
                })
            }
        } else {
            var rootTasks = validList(p.tasks)
            for (var t = 0; t < rootTasks.length; t++) {
                if (rootTasks[t])
                    push(taskEntry(rootTasks[t], p, [], frozen))
            }
            var all = []
            collectModules(p.modules, p, [], all)
            for (var k = 0; k < all.length; k++) {
                var tasks = validList(all[k].module.tasks)
                for (var u = 0; u < tasks.length; u++) {
                    if (tasks[u])
                        push(taskEntry(tasks[u], p, all[k].chain, frozen))
                }
            }
        }
    }
    // Stable partition: open items first, done ones after.
    var open = out.filter(function (e) { return !e.done })
    var finished = out.filter(function (e) { return e.done })
    return open.concat(finished)
}

function taskEntry(task, project, chain, frozen) {
    return {
        kind: "task", ref: task.id, name: task.name || "Untitled task",
        projectName: project.name || "Untitled",
        trail: chain.map(function (x) { return x.name || "" }).join(" \u203a "),
        color: moduleColor(chain, project), dur: blockDuration("task", task),
        frozen: frozen, done: task.status === "done",
        detail: durationLabel(blockDuration("task", task))
    }
}

// The drill-down path of the "Add to timeline" sheet. [] shows the projects;
// the first step is { kind: "project", id, name } and every later step is a
// { kind: "module", id, name } one level deeper. Only the direct children of
// the last step are shown, so there is always exactly one kind of thing to add
// at each level: a project at the root, or a module / sub-module / task inside.
function pickerPathForItem(projects, kind, ref) {
    var r = resolve(projects, kind, ref)
    if (!r || !r.project)
        return []
    var path = [{ kind: "project", id: r.project.id, name: r.project.name || "Untitled" }]
    for (var i = 0; i < r.chain.length; i++)
        path.push({
            kind: "module", id: r.chain[i].id,
            name: r.chain[i].name || "Untitled module"
        })
    return path
}

function pickerPathEntries(projects, path, query, sched, dayKey) {
    var steps = validList(path)
    var list = validList(projects)
    var q = String(query || "").trim().toLowerCase()
    var out = []
    var p = steps.length > 0 ? findProject(list, steps[0].id) : null
    if (steps.length > 0 && !p)
        steps = []

    function push(entry) {
        var hay = (entry.name + " " + entry.projectName + " " + entry.trail).toLowerCase()
        if (q !== "" && hay.indexOf(q) < 0)
            return
        entry.scheduled = isScheduled(sched, dayKey, entry.kind, entry.ref) !== null
        out.push(entry)
    }

    if (steps.length === 0) {
        for (var i = 0; i < list.length; i++) {
            var proj = list[i]
            if (!proj)
                continue
            var frozenRoot = proj.frozen === true
            var prog = projectProgress(proj)
            push({
                kind: "project", ref: proj.id, name: proj.name || "Untitled",
                projectName: "", trail: "",
                color: proj.color || COLORS[0], dur: 60, frozen: frozenRoot,
                done: prog.n > 0 && prog.done === prog.n,
                detail: prog.n > 0 ? prog.done + "/" + prog.n + " tasks" : "No tasks",
                canExpand: true
            })
        }
    } else {
        var pname = p.name || "Untitled"
        var frozen = p.frozen === true
        var chain = []
        var container = p
        for (var s = 1; s < steps.length; s++) {
            var hit = findModuleIn(validList(container.modules), steps[s].id, [])
            if (!hit)
                break
            chain = hit.chain
            container = hit.module
        }
        var mods = validList(container.modules)
        for (var j = 0; j < mods.length; j++) {
            var m = mods[j]
            var mchain = chain.concat([m])
            var mp = moduleProgress(m)
            push({
                kind: "module", ref: m.id, name: m.name || "Untitled module",
                projectName: pname,
                trail: chain.map(function (x) { return x.name || "" }).join(" \u203a "),
                color: moduleColor(mchain, p), dur: 60, frozen: frozen,
                done: mp.n > 0 && mp.done === mp.n,
                detail: mp.n > 0 ? mp.done + "/" + mp.n + " tasks" : "No tasks",
                canExpand: true
            })
        }
        var tasks = validList(container.tasks)
        for (var t = 0; t < tasks.length; t++) {
            if (!tasks[t])
                continue
            var te = taskEntry(tasks[t], p, chain, frozen)
            te.canExpand = false
            push(te)
        }
    }
    var open = out.filter(function (e) { return !e.done })
    var finished = out.filter(function (e) { return e.done })
    return open.concat(finished)
}

// Oldest day that can hold blocks: one calendar month back (Mar 31 -> Feb 28),
// the same rule scheduler-ctl.py enforces. Compare day keys as strings.
function scheduleCutoff() {
    var now = new Date()
    now.setHours(12, 0, 0, 0)
    var year = now.getFullYear()
    var month = now.getMonth() - 1
    if (month < 0) {
        month = 11
        year -= 1
    }
    var lastDay = new Date(year, month + 1, 0).getDate()
    return ymd(new Date(year, month, Math.min(now.getDate(), lastDay), 12))
}

// ---- month view helpers ----
//
// The month popup uses the same configurable week-start convention as
// CalendarCard. Day keys remain Gregorian "YYYY-MM-DD" values, and `month`
// is 0-based, like Date.getMonth().

// "2026-03-09" -> { y: 2026, m: 2, d: 9 }, or null when it is not a real day.
function parseKey(key) {
    var m = /^(\d{4})-(\d{2})-(\d{2})$/.exec(String(key || ""))
    if (!m)
        return null
    var y = Number(m[1]), mo = Number(m[2]) - 1, d = Number(m[3])
    var probe = new Date(y, mo, d, 12)
    if (probe.getFullYear() !== y || probe.getMonth() !== mo || probe.getDate() !== d)
        return null
    return { y: y, m: mo, d: d }
}

function keyForDate(year, month, day) {
    return ymd(new Date(year, month, day, 12))
}

// Whole days from today to `key` (negative for the past); null for a bad key.
// Counted in UTC so a daylight-saving change never shifts the answer by one.
function offsetForKey(key) {
    var p = parseKey(key)
    if (!p)
        return null
    var now = new Date()
    var today = Date.UTC(now.getFullYear(), now.getMonth(), now.getDate())
    return Math.round((Date.UTC(p.y, p.m, p.d) - today) / 86400000)
}

// The month `delta` steps away: { year, month }, rolling over year ends.
function shiftMonth(year, month, delta) {
    var total = year * 12 + month + delta
    return { year: Math.floor(total / 12), month: ((total % 12) + 12) % 12 }
}

// Forty-two cells (six weeks). `firstDayOfWeek` follows Date.getDay():
// Sunday = 0 through Saturday = 6. Days outside the month are { valid: false }.
function monthCells(year, month, firstDayOfWeek) {
    var start = Number(firstDayOfWeek)
    if (!isFinite(start) || Math.floor(start) !== start || start < 0 || start > 6)
        start = 0
    var weekday = new Date(year, month, 1, 12).getDay()
    var offset = (weekday - start + 7) % 7
    var count = new Date(year, month + 1, 0).getDate()
    var cells = []
    for (var i = 0; i < 42; i++) {
        var day = i - offset + 1
        if (day < 1 || day > count)
            cells.push({ valid: false })
        else
            cells.push({ valid: true, day: day, key: keyForDate(year, month, day) })
    }
    return cells
}

// Which days of a month hold scheduled items: { "<day number>": { count, done } }
// where `done` means every item of that day is finished. It reads the same
// resolved blocks the timeline draws, so a dot never promises a block the
// timeline would not show.
function monthMarks(projects, sched, year, month) {
    var out = {}
    if (!sched)
        return out
    var count = new Date(year, month + 1, 0).getDate()
    for (var d = 1; d <= count; d++) {
        var key = keyForDate(year, month, d)
        var raw = sched[key]
        if (!Array.isArray(raw) || raw.length === 0)
            continue
        var blocks = timelineBlocks(projects, sched, key)
        if (blocks.length === 0)
            continue
        var done = true
        for (var i = 0; i < blocks.length; i++)
            if (!blocks[i].done)
                done = false
        out[d] = { count: blocks.length, done: done }
    }
    return out
}

// Relative luminance (0..1) of a #RRGGBB colour.
function luminance(color) {
    var c = String(color || "#5e6ad2")
    if (c.charAt(0) !== "#" || c.length !== 7)
        return 0.5
    var v = parseInt(c.slice(1), 16)
    var ch = [(v >> 16) & 255, (v >> 8) & 255, v & 255].map(function (x) {
        x /= 255
        return x <= 0.03928 ? x / 12.92 : Math.pow((x + 0.055) / 1.055, 2.4)
    })
    return 0.2126 * ch[0] + 0.7152 * ch[1] + 0.0722 * ch[2]
}

// A project colour made readable as text or an icon on the dark theme: dark
// colours are lightened until they pass roughly 4.5:1 against the card.
function readable(color) {
    var c = String(color || "#5e6ad2")
    for (var t = 0; t <= 1.001; t += 0.08)
        if (luminance(lighten(c, t)) >= 0.24)
            return lighten(c, t)
    return lighten(c, 1)
}

// First letter (or digit) of a name for the project badge.
function initial(name) {
    var m = String(name || "").trim().match(/[^\s\-_.#@\[\](){}"']/u)
    return m ? m[0].toUpperCase() : "#"
}

// ---- motion helpers (used by the card's hero and home transitions) ----

// 0 before `a`, 1 after `b`, a smoothstep in between. Lets one linear progress
// value drive several overlapping fades without any of them starting or
// stopping abruptly.
function smoothRamp(p, a, b) {
    var t = Math.max(0, Math.min(1, (p - a) / (b - a)))
    return t * t * (3 - 2 * t)
}

// CSS-style cubic-bezier(x1, y1, x2, y2) easing: the y for a given time t.
// The x(s) = t equation is solved with a few Newton steps, then a bisection
// fallback if the slope is too flat to trust.
function cubicBezier(x1, y1, x2, y2, t) {
    if (t <= 0)
        return 0
    if (t >= 1)
        return 1
    var cx = 3 * x1, bx = 3 * (x2 - x1) - cx, ax = 1 - cx - bx
    var cy = 3 * y1, by = 3 * (y2 - y1) - cy, ay = 1 - cy - by
    var s = t
    for (var i = 0; i < 6; i++) {
        var x = ((ax * s + bx) * s + cx) * s - t
        if (Math.abs(x) < 1e-5)
            break
        var d = (3 * ax * s + 2 * bx) * s + cx
        if (Math.abs(d) < 1e-6)
            break
        s -= x / d
    }
    if (s < 0 || s > 1) {
        var lo = 0, hi = 1
        s = t
        for (var j = 0; j < 20; j++) {
            var xv = ((ax * s + bx) * s + cx) * s
            if (xv < t) lo = s; else hi = s
            s = (lo + hi) / 2
        }
    }
    return ((ay * s + by) * s + cy) * s
}


// Make a ListModel of { rid } rows match `items` (objects with an `id`), in
// order, by removing, inserting and moving rows in place. A Repeater on such a
// model keeps the delegates of every row that stays, where one handed the
// array itself would destroy and rebuild all of them on each reload.
function syncIdModel(model, items) {
    var want = []
    var list = validList(items)
    for (var i = 0; i < list.length; i++)
        if (list[i] && list[i].id !== undefined && list[i].id !== null)
            want.push(String(list[i].id))
    var have = {}
    for (var w = 0; w < want.length; w++)
        have[want[w]] = true
    for (var r = model.count - 1; r >= 0; r--)
        if (!have[model.get(r).rid])
            model.remove(r)
    for (var j = 0; j < want.length; j++) {
        if (j < model.count && model.get(j).rid === want[j])
            continue
        var from = -1
        for (var k = j + 1; k < model.count; k++) {
            if (model.get(k).rid === want[j]) {
                from = k
                break
            }
        }
        if (from >= 0)
            model.move(from, j, 1)
        else
            model.insert(j, { rid: want[j] })
    }
}

// The module a held row would move *into*, or "" when the pointer means
// "reorder". `rows` are the module cards as { id, y, height }. A task can never
// sit among the modules, so the whole card takes it. A held module reorders on
// a card's top and bottom quarters and moves inside on its middle half.
function dropIntoModule(rows, y, kind, dragId) {
    for (var i = 0; i < rows.length; i++) {
        var r = rows[i]
        if (!r || y < r.y || y >= r.y + r.height)
            continue
        if (r.id === dragId)
            return ""
        var edge = kind === "module" ? r.height / 4 : 0
        return y >= r.y + edge && y < r.y + r.height - edge ? r.id : ""
    }
    return ""
}

// The gap before an item, and the one right after it, leave it where it is.
function isSamePlace(from, gap) {
    return gap === from || gap === from + 1
}
