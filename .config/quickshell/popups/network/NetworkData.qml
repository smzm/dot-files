pragma Singleton
import Quickshell
import Quickshell.Io
import QtQuick

// Live network state from scripts/net-ctl.py. `nmcli monitor` triggers a
// refresh on every change; pings run only while the card is open. Wi-Fi and
// ethernet switched off here stay off after a reboot (see net-ctl.py).
Singleton {
    id: root

    readonly property string script: Quickshell.shellPath("popups/network/scripts/net-ctl.py")

    property bool active: false
    // Fires for every NetworkManager event; VpnData listens to this instead
    // of running a second `nmcli monitor`.
    signal nmEvent()
    property var data: ({})
    property string selected: ""   // device name picked in the card
    property string busy: ""       // what is being changed right now
    property string error: ""

    readonly property var devices: data.devices || []
    readonly property var networks: data.networks || []
    readonly property bool wifiOn: data.wifiOn === true
    readonly property bool vpn: data.vpn === true
    readonly property string connectivity: data.connectivity || "unknown"
    readonly property var wifiDevice: devices.find(d => d.type === "wifi") || null
    readonly property var primary: devices.find(d => d.name === data.primary)
        || devices.find(d => d.connected) || null
    readonly property var current: devices.find(d => d.name === selected)
        || primary || devices[0] || null
    readonly property var activeNetwork: networks.find(n => n.active) || null

    // Last 30 ping samples of the current device; null means lost.
    readonly property int historyLength: 30
    property var history: []
    property var gatewayPing: null
    readonly property var internetPing: history.length ? history[history.length - 1] : null
    readonly property int loss: history.length
        ? Math.round(history.filter(v => v === null).length * 100 / history.length) : 0

    readonly property string currentName: current && current.connected ? current.name : ""
    onCurrentNameChanged: { history = []; gatewayPing = null; samplePing() }
    onActiveChanged: {
        if (!active)
            return
        error = ""
        refresh()
        samplePing()
    }

    function refresh() {
        if (!statusProc.running)
            statusProc.running = true
    }

    function samplePing() {
        if (!active || currentName === "" || pingProc.running)
            return
        pingProc.sampled = currentName
        pingProc.command = ["python3", script, "ping", currentName, current.gateway || ""]
        pingProc.running = true
    }

    function act(label, args, secret) {
        if (busy !== "")
            return
        busy = label
        error = ""
        actionProc.secret = secret || ""
        actionProc.command = ["python3", script].concat(args)
        actionProc.running = true
    }

    function parse(text) {
        try { return JSON.parse(text) } catch (e) { return null }
    }

    Process {
        id: statusProc
        command: ["python3", root.script, "status"]
        stdout: StdioCollector {
            onStreamFinished: {
                const d = root.parse(text)
                if (!d)
                    return
                if (d.error)
                    root.error = d.error
                else
                    root.data = d
            }
        }
    }

    Process {
        id: pingProc
        property string sampled: ""
        stdout: StdioCollector {
            onStreamFinished: {
                const d = root.parse(text)
                if (!d || d.error || pingProc.sampled !== root.currentName)
                    return
                root.gatewayPing = d.gateway
                root.history = root.history.concat([d.internet]).slice(-root.historyLength)
            }
        }
    }

    Process {
        id: actionProc
        property string secret: ""
        stdinEnabled: true
        onStarted: {
            write(secret + "\n")
            secret = ""
        }
        stdout: StdioCollector {
            onStreamFinished: {
                const d = root.parse(text)
                if (d && d.error)
                    root.error = d.error
            }
        }
        onExited: {
            root.busy = ""
            root.refresh()
        }
    }

    // Once per boot, re-applies what was switched off before the reboot.
    Process {
        command: ["python3", root.script, "reconcile"]
        running: true
        onExited: root.refresh()
    }

    Process {
        id: monitor
        command: ["nmcli", "monitor"]
        running: true
        stdout: SplitParser { onRead: { root.nmEvent(); debounce.restart() } }
    }

    Timer { id: debounce; interval: 500; onTriggered: root.refresh() }

    Timer {
        // `nmcli monitor` reports connects and disconnects at once, so the
        // idle timer only has to catch slow changes such as signal strength.
        interval: root.active ? 5000 : 180000
        running: true
        repeat: true
        triggeredOnStart: true
        onTriggered: root.refresh()
    }

    Timer {
        interval: 2000
        running: root.active
        repeat: true
        onTriggered: root.samplePing()
    }
}
