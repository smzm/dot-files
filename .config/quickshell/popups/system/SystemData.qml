pragma Singleton
import Quickshell
import Quickshell.Io
import QtQuick

// Live system statistics for the System popup and the thermal state of the
// bar icon. While the card is open one long-lived script streams a sample
// every 2.5 s. While only the icon needs it, a tiny thermal-only read runs
// every 60 s (a few sysfs files, no process listing, no nvidia-smi).
Singleton {
    id: root

    property bool active: false
    property bool ready: false
    property var data: ({})

    // Temperatures for the bar icon, kept from either source.
    property var thermal: ({})

    // Small histories for the sparklines. 40 samples ≈ 100 seconds while open.
    readonly property int historyLength: 40
    property var cpuHistory: []
    property var gpuHistory: []

    readonly property var cpu: data.cpu || ({
        usage: 0, temp: null, freq: null, count: 0, cores: []
    })
    readonly property var memory: data.memory || ({
        used: 0, total: 0, swapUsed: 0, swapTotal: 0
    })
    readonly property var gpu: data.gpu || ({
        available: false, name: "", usage: 0, temp: null, memUsed: null,
        memTotal: null, power: null, powerLimit: null, fan: null, clock: null
    })
    readonly property var disks: data.disks || []
    readonly property var diskIO: data.diskIO || ({ read: 0, write: 0 })
    readonly property var diskTemp: data.diskTemp !== undefined ? data.diskTemp : null
    readonly property real uptime: data.uptime || 0
    readonly property var load: data.load || [0, 0, 0]
    readonly property int processes: data.processes || 0
    readonly property var fan: data.fan !== undefined ? data.fan : null
    readonly property var battery: data.battery || null

    // 0 = normal (white), 1 = warm (yellow), 2 = critical (red). Each part
    // has its own safe range; the worst part decides the icon colour.
    readonly property int cpuLevel: levelFor(thermal.cpu, 75, 90)
    readonly property int gpuLevel: levelFor(thermal.gpu, 75, 85)
    readonly property int diskLevel: levelFor(thermal.disk, 70, 82)
    readonly property int thermalLevel: Math.max(cpuLevel, gpuLevel, diskLevel)

    function levelFor(temp, warm, hot) {
        if (temp === null || temp === undefined || isNaN(temp))
            return 0
        return temp >= hot ? 2 : temp >= warm ? 1 : 0
    }

    function setActive(value) {
        active = value
    }

    function sample() {
        if (!active && !sampler.running)
            sampler.running = true
    }

    function applyThermal(text) {
        try {
            const next = JSON.parse(text)
            if (next && next.thermal)
                thermal = next.thermal
        } catch (e) {
        }
    }

    function pushed(history, value) {
        const next = history.concat([value])
        return next.length > historyLength
            ? next.slice(next.length - historyLength) : next
    }

    function apply(text) {
        let next
        try {
            next = JSON.parse(text)
        } catch (e) {
            return
        }
        if (!next || next.error !== undefined)
            return

        data = next
        ready = true
        thermal = {
            cpu: next.cpu ? next.cpu.temp : null,
            gpu: next.gpu ? next.gpu.temp : null,
            disk: next.diskTemp !== undefined ? next.diskTemp : null
        }

        cpuHistory = pushed(cpuHistory, next.cpu ? next.cpu.usage || 0 : 0)
        gpuHistory = pushed(gpuHistory, next.gpu ? next.gpu.usage || 0 : 0)
    }

    // Idle: one small sysfs read (CPU, disk and AMD GPU temperatures; NVIDIA
    // is only read while the card is open), started by the timer below.
    Process {
        id: sampler

        command: ["python3", Quickshell.shellPath("popups/system/scripts/system-stats.py"), "--thermal"]
        stdout: StdioCollector {
            onStreamFinished: root.applyThermal(text)
        }
    }

    // Card open: one process that stays alive and prints a line per sample,
    // instead of starting Python again for every sample. Each sample still
    // launches nvidia-smi, so 2.5 s keeps the dashboard readable without
    // polling the GPU forty times a minute.
    Process {
        id: watcher

        running: root.active
        command: ["python3", Quickshell.shellPath("popups/system/scripts/system-stats.py"), "--watch", "2.5"]
        stdout: SplitParser {
            onRead: line => root.apply(line)
        }
    }

    Timer {
        // The bar icon only changes colour at 75/90 degrees, so a minute is
        // plenty.
        interval: 60000
        running: !root.active
        repeat: true
        triggeredOnStart: true
        onTriggered: root.sample()
    }
}
