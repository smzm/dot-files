pragma Singleton
import Quickshell
import Quickshell.Io
import QtQuick

// Live system statistics for the System popup and the thermal state of the
// bar icon. Sampling is fast while the card is open and relaxed while only
// the icon needs it, so an idle bar touches the sensors every few seconds.
Singleton {
    id: root

    property bool active: false
    property bool ready: false
    property var data: ({})

    // Fast while the card is open; relaxed while only the icon is visible.
    readonly property int sampleInterval: active ? 1500 : 5000

    // Small histories for the sparklines. 40 samples ≈ one minute while open.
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
    readonly property int cpuLevel: levelFor(cpu.temp, 75, 90)
    readonly property int gpuLevel: levelFor(gpu.temp, 75, 85)
    readonly property int diskLevel: levelFor(diskTemp, 70, 82)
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
        if (!sampler.running)
            sampler.running = true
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

        cpuHistory = pushed(cpuHistory, next.cpu ? next.cpu.usage || 0 : 0)
        gpuHistory = pushed(gpuHistory, next.gpu ? next.gpu.usage || 0 : 0)
    }

    Process {
        id: sampler

        command: ["python3", Quickshell.shellPath("scripts/system-stats.py")]
        stdout: StdioCollector {
            onStreamFinished: root.apply(text)
        }
    }

    Timer {
        interval: root.sampleInterval
        running: true
        repeat: true
        triggeredOnStart: true
        onTriggered: root.sample()
    }
}
