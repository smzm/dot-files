.pragma library

// Shared read-only logic for the bar's scheduler card. The Scheduler app's
// state.json is the single source of truth; these helpers resolve its
// projects, nested modules, tasks and daily schedule entries into flat,
// easy-to-render rows.

var COLORS = ["#5e6ad2", "#26b5ce", "#4cb782", "#f2994a", "#eb5757", "#a77be4"]
var STATUS = [["todo", "Not started"], ["doing", "In progress"], ["done", "Done"]]
var PRIORITY = ["No priority", "Low", "Medium", "High", "Urgent"]
var KIND_LABEL = { project: "Project", module: "Module", task: "Task" }
// QML's JS engine has no Intl data, so date labels are assembled here rather
// than asking Date.toLocaleDateString for month and weekday names.
var MONTHS = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]
var WEEKDAYS = ["Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"]
var WEEKDAYS_SHORT = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"]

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
            if (chain[i].color)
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
            done: (b.kind === "task" && r.item.status === "done")
                || (b.kind === "module" && moduleProgress(r.item).n > 0
                    && moduleProgress(r.item).done === moduleProgress(r.item).n),
            lane: 0,
            lanes: 1
        })
    }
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
