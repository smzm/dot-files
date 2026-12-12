pragma Singleton
import Quickshell
import Quickshell.Io
import QtQuick

// State and actions for the monitor widget. All the real work (hyprctl,
// ddcutil, editing the Lua config) lives in scripts/monitor-ctl.py; this
// singleton keeps one copy of the monitors for every bar and popup.
//
// Changes are optimistic: the control moves at once and the script follows.
// Refresh rate and scale changes run one after another. Brightness changes
// are coalesced, so dragging the slider only ever sends the latest value.
Singleton {
    id: root

    // name -> { name, model, width, height, refresh, scale, rates, scales,
    //           brightness, brightnessSupported, ddcInstalled }
    property var monitors: ({})
    property string error: ""
    // A harmless note from the last change, such as "log in again".
    property string notice: ""
    property bool noticeVisible: false

    // System text scaling factor (1 = default).
    property real textScale: 1
    // The value before the current slider drag began. This lets us avoid
    // saving or showing the GTK notice when the slider ends at its start value.
    property real textScaleDragStart: -1
    // Invalidates results from older text-size requests that finish late.
    property int textScaleRevision: 0

    // Night light is a screen-wide setting, not per monitor.
    // Backend-specific live state. Unknown external processes must not be
    // displayed as Off or receive a blind toggle.
    // { available, backend, enabled, stateKnown, canToggle, canSetTemp, temp, min, max }
    property var nightlight: ({ available: false, backend: "", enabled: false,
                                stateKnown: false, canToggle: false, canSetTemp: false,
                                temp: 4500, min: 2000, max: 6500 })
    property var pendingNightlight: null

    // Daily night light hours, saved by the script and applied here: the
    // shell switches Night Light on at `start` and off at `end` (HH:MM, 24 h;
    // the window may cross midnight). Works with every backend because it only
    // uses the same on/off control as the switch in the popup.
    property var schedule: ({ enabled: false, start: "20:00", end: "06:00" })
    property var pendingSchedule: null
    // 1 = inside the window at the last check, 0 = outside, -1 = not checked.
    property int scheduleState: -1

    readonly property string script: Quickshell.shellPath("popups/monitor/scripts/monitor-ctl.py")

    property var queue: []
    property var pendingBrightness: ({})

    function patch(name, props) {
        if (!monitors[name])
            return
        const next = Object.assign({}, monitors)
        next[name] = Object.assign({}, next[name], props)
        monitors = next
    }

    function refresh() {
        if (infoProc.running) {
            infoProc.again = true
            return
        }
        infoProc.running = true
    }

    function applyInfo(text) {
        let data
        try {
            data = JSON.parse(text)
        } catch (e) {
            return
        }
        // While a change is in flight the script's answer may still show
        // the old value; the refresh after the last change settles it.
        if (actionProc.running || queue.length > 0)
            return

        const next = {}
        for (const m of data.monitors || []) {
            const old = monitors[m.name]
            const inFlight = pendingBrightness[m.name] !== undefined
                || (briProc.running && briProc.name === m.name)
            if (old && inFlight)
                m.brightness = old.brightness
            next[m.name] = m
        }
        monitors = next

        if (data.textScale && pendingText === null && !tsProc.running)
            textScale = data.textScale

        if (data.nightlight && pendingNightlight === null && !nlProc.running)
            nightlight = data.nightlight
        acceptSchedule(data.nightlight)
        evaluateSchedule(false)
    }

    function hideNotice() {
        noticeVisible = false
        noticeTimer.stop()
    }

    function reportResult(text, fromTextScale, value, savesTextScale, revision) {
        let res
        try {
            res = JSON.parse(text)
        } catch (e) {
            return
        }
        error = res.ok === false ? (res.error || "Something went wrong")
            : (res.warning || "")

        // Only a successful, final text-size save may show this message.
        // Ignore an older result if a newer slider drag has already started.
        if (fromTextScale && savesTextScale && res.ok !== false
                && res.notice !== undefined
                && textScaleDragStart < 0
                && revision === textScaleRevision
                && Math.abs(value - textScale) < 0.001) {
            notice = res.notice
            noticeVisible = notice !== ""
            if (noticeVisible)
                noticeTimer.restart()
        }
    }

    // ---- refresh rate and scale ----
    function setMode(name, mode, hz) {
        const m = monitors[name]
        if (!m)
            return
        patch(name, {
            refresh: hz,
            rates: m.rates.map(r => Object.assign({}, r, { current: r.mode === mode }))
        })
        enqueue(["mode", name, mode])
    }

    function setScale(name, scale) {
        patch(name, { scale: scale })
        enqueue(["scale", name, String(scale)])
    }

    // ---- system text size ----
    // While dragging only the instant parts are applied (live). The last
    // call, on release, also saves the setting for Qt apps. Only the newest
    // request is kept, so dragging never builds a backlog.
    property var pendingText: null

    function setTextScale(value, live) {
        const v = Math.max(1, Math.min(2, Math.round(value * 20) / 20))

        if (live) {
            if (textScaleDragStart < 0) {
                textScaleDragStart = textScale
                textScaleRevision += 1
            }
            hideNotice()
            textScale = v
            pendingText = { value: v, live: true, revision: textScaleRevision }
            nextText()
            return
        }

        const startValue = textScaleDragStart >= 0 ? textScaleDragStart : textScale
        const changed = Math.abs(v - startValue) >= 0.001
        const wasDragging = textScaleDragStart >= 0
        textScaleDragStart = -1
        if (!wasDragging && changed)
            textScaleRevision += 1
        textScale = v

        if (!changed) {
            // A drag can end a fraction away from its last live event. Apply
            // that final value to GTK, but do not save or show a notice.
            if (wasDragging) {
                pendingText = { value: v, live: true, revision: textScaleRevision }
                nextText()
            }
            return
        }

        hideNotice()
        pendingText = { value: v, live: false, revision: textScaleRevision }
        nextText()
    }

    function nextText() {
        if (tsProc.running || pendingText === null)
            return
        const job = pendingText
        pendingText = null
        tsProc.value = job.value
        tsProc.savesTextScale = !job.live
        tsProc.revision = job.revision
        tsProc.command = ["python3", script, "textscale", String(job.value)]
            .concat(job.live ? ["--live"] : [])
        tsProc.running = true
    }

    Process {
        id: tsProc

        property real value: 1
        property bool savesTextScale: false
        property int revision: 0

        stdout: StdioCollector {
            onStreamFinished: root.reportResult(text, true, tsProc.value,
                                                tsProc.savesTextScale, tsProc.revision)
        }
        onExited: root.nextText()
    }

    Timer {
        id: noticeTimer
        interval: 10000
        repeat: false
        onTriggered: root.noticeVisible = false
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

    // ---- brightness ----
    function setBrightness(name, percent) {
        const pct = Math.max(0, Math.min(100, Math.round(percent)))
        patch(name, { brightness: pct })
        const next = Object.assign({}, pendingBrightness)
        next[name] = pct
        pendingBrightness = next
        nextBrightness()
    }

    function nextBrightness() {
        const names = Object.keys(pendingBrightness)
        if (briProc.running || names.length === 0)
            return
        const name = names[0]
        const value = pendingBrightness[name]
        const rest = Object.assign({}, pendingBrightness)
        delete rest[name]
        pendingBrightness = rest
        briProc.name = name
        briProc.command = ["python3", script, "brightness", name, String(value)]
        briProc.running = true
    }

    // ---- night light ----
    function setNightlight(enabled, temp) {
        if (!nightlight.available || !nightlight.canToggle)
            return
        if (temp !== nightlight.temp && !nightlight.canSetTemp)
            return

        const t = Math.max(nightlight.min, Math.min(nightlight.max, Math.round(temp / 50) * 50))
        // Update the UI immediately, but serialize backend commands. If the
        // user toggles again while a command is running, only the newest
        // requested state is sent next.
        nightlight = Object.assign({}, nightlight, { enabled: enabled, temp: t })
        pendingNightlight = { enabled: enabled, temp: t }
        nextNightlight()
    }

    function nextNightlight() {
        if (nlProc.running)
            return
        if (pendingNightlight === null) {
            refreshNightlight()
            return
        }
        const job = pendingNightlight
        pendingNightlight = null
        nlProc.command = ["python3", script, "nightlight", job.enabled ? "1" : "0", String(job.temp)]
        nlProc.running = true
    }

    // Lightweight refresh path for the system-wide night-light state. It
    // avoids running the full monitor/DDC discovery command every few seconds.
    function refreshNightlight() {
        if (nlProc.running || pendingNightlight !== null)
            return
        if (nlInfoProc.running) {
            nlInfoProc.again = true
            return
        }
        nlInfoProc.running = true
    }

    function applyNightlightInfo(text) {
        if (nlProc.running || pendingNightlight !== null)
            return
        let data
        try {
            data = JSON.parse(text)
        } catch (e) {
            return
        }
        if (data.nightlight)
            nightlight = data.nightlight
        acceptSchedule(data.nightlight)
        evaluateSchedule(false)
    }

    // ---- night light schedule ----
    function acceptSchedule(info) {
        if (!info || !info.schedule || pendingSchedule !== null || schedProc.running)
            return
        schedule = info.schedule
    }

    function toMinutes(text) {
        const parts = String(text).split(":")
        return Number(parts[0]) * 60 + Number(parts[1])
    }

    function pad2(n) {
        return (n < 10 ? "0" : "") + n
    }

    function formatTime(minutes) {
        const m = ((minutes % 1440) + 1440) % 1440
        return pad2(Math.floor(m / 60)) + ":" + pad2(m % 60)
    }

    function inWindow(now, start, end) {
        return start < end ? (now >= start && now < end)
                           : (now >= start || now < end)
    }

    function setSchedule(enabled, start, end) {
        if (toMinutes(start) === toMinutes(end))
            return
        schedule = { enabled: enabled, start: start, end: end }
        pendingSchedule = schedule
        scheduleState = -1
        nextSchedule()
        // Wait for the pickers to settle so stepping through times does not
        // flip Night Light on and off with every click.
        scheduleApplyTimer.restart()
    }

    function nextSchedule() {
        if (schedProc.running || pendingSchedule === null)
            return
        const job = pendingSchedule
        pendingSchedule = null
        schedProc.command = ["python3", script, "nightlight-schedule",
                             job.enabled ? "1" : "0", job.start, job.end]
        schedProc.running = true
    }

    // Edge-triggered: Night Light is switched only when the clock crosses
    // the start or end time, so a manual toggle inside the window is not
    // undone every few seconds. A fresh check (shell start, schedule
    // edited) only switches when the current state differs from the window.
    function evaluateSchedule(force) {
        if (!schedule.enabled) {
            scheduleState = -1
            return
        }
        if (!nightlight.available || !nightlight.stateKnown || !nightlight.canToggle)
            return

        const now = new Date()
        const wantOn = inWindow(now.getHours() * 60 + now.getMinutes(),
                                toMinutes(schedule.start), toMinutes(schedule.end))
        const want = wantOn ? 1 : 0
        if (!force && want === scheduleState)
            return

        const crossed = scheduleState !== -1 && want !== scheduleState
        scheduleState = want
        if (crossed || nightlight.enabled !== wantOn)
            setNightlight(wantOn, nightlight.temp)
    }

    Timer {
        interval: 15000
        repeat: true
        running: root.schedule.enabled
        onTriggered: root.evaluateSchedule(false)
    }

    Timer {
        id: scheduleApplyTimer
        interval: 600
        repeat: false
        onTriggered: root.evaluateSchedule(true)
    }

    Process {
        id: schedProc

        stdout: StdioCollector {
            onStreamFinished: root.reportResult(text, false, 0, false, 0)
        }
        onExited: root.nextSchedule()
    }

    Process {
        id: nlProc

        stdout: StdioCollector {
            onStreamFinished: root.reportResult(text, false, 0, false, 0)
        }
        onExited: {
            if (root.pendingNightlight !== null)
                root.nextNightlight()
            else
                root.refreshNightlight()
        }
    }

    Process {
        id: nlInfoProc

        property bool again: false

        command: ["python3", root.script, "nightlight-info"]
        stdout: StdioCollector {
            onStreamFinished: root.applyNightlightInfo(text)
        }
        onExited: {
            if (again) {
                again = false
                running = true
            }
        }
    }

    Process {
        id: infoProc

        property bool again: false

        command: ["python3", root.script, "info"]
        stdout: StdioCollector {
            onStreamFinished: root.applyInfo(text)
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
            onStreamFinished: root.reportResult(text, false, 0, false, 0)
        }
        onExited: {
            if (root.queue.length > 0)
                root.runNext()
            else
                root.refresh()
        }
    }

    Process {
        id: briProc

        property string name: ""

        stdout: StdioCollector {
            onStreamFinished: root.reportResult(text, false, 0, false, 0)
        }
        onExited: root.nextBrightness()
    }

    // At login, restore saved monitor brightness, text scaling and the last
    // widget-controlled Night Light state before refreshing the UI. The
    // backend leaves GNOME/system-owned Night Light providers untouched.
    Process {
        id: restoreProc

        command: ["python3", root.script, "restore"]
        stdout: StdioCollector {
            onStreamFinished: root.reportResult(text, false, 0, false, 0)
        }
        onExited: root.refresh()
    }

    Component.onCompleted: restoreProc.running = true
}
