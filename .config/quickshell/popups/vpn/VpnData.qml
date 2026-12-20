pragma Singleton
import Quickshell
import Quickshell.Io
import QtQuick
import "../network"

// Live VPN state from scripts/vpn-ctl.py. `tick` keeps the firewall and the
// routes in line with the saved settings and reconnects a dropped tunnel;
// `probe` measures the tunnel while it is up; `geo` finds the exit country.
// Everything the person chose is saved by the script, so it survives a reboot.
Singleton {
    id: root

    readonly property string script: Quickshell.shellPath("popups/vpn/scripts/vpn-ctl.py")

    property bool active: false          // the card is open
    property var data: ({})
    property string busy: ""             // what is being changed right now
    // The last failure: a headline, what went wrong, and log lines that help
    // to find out why. The card shows them under itself until they are
    // dismissed or have been read for a while.
    property string error: ""
    property string errorTitle: ""
    property string errorDetail: ""
    property string dismissed: ""        // a quiet error the person already saw
    property bool ready: data.state !== undefined

    readonly property string stateName: data.state || "off"
    readonly property var profiles: data.profiles || []
    readonly property var settings: data.settings || ({ killswitch: "off", lan: true, dns: true,
                                                         reconnect: true, autoconnect: false, split: "off",
                                                         splitLists: "off", splitApps: "exclude" })
    // Per-tab split mode: networks, lists and apps each choose their own.
    readonly property var splitModes: data.splitModes || ({
        networks: settings.split || "off",
        lists: settings.splitLists !== undefined ? settings.splitLists : (settings.split || "off"),
        apps: settings.splitApps !== undefined ? settings.splitApps : "exclude"
    })
    readonly property bool splitActive: data.splitActive === true
    readonly property var rules: data.rules || []
    readonly property var domains: data.domains || []   // sites: { name, ips }
    readonly property var lists: data.lists || []       // rule lists: { id, url, enabled, ... }
    readonly property var apps: data.apps || []
    readonly property var geo: data.geo || ({})
    readonly property string iface: data.iface || ""
    // While switching servers the old tunnel is not reported as connected.
    readonly property bool switching: starting && pendingUuid !== "" && pendingUuid !== (data.active || "")
    readonly property bool connected: stateName === "connected" && !switching
    // The server a connect started from this card is aimed at. It is set the
    // moment the person asks, so the right row answers at once instead of
    // waiting for the next status check to report `wanted`.
    property string pendingUuid: ""
    // True while a cancel is being carried out.
    property bool aborting: false
    readonly property bool starting: busy.indexOf("Connecting") === 0 || busy.indexOf("Reconnecting") === 0
    readonly property bool connecting: !aborting && (stateName === "connecting" || starting)
    // Which server is being connected right now ("" when none). Exactly one
    // row of the server list answers to this, whatever was wanted before.
    readonly property string connectingUuid: {
        if (!connecting)
            return ""
        if (starting && pendingUuid !== "")
            return pendingUuid
        return stateName === "connecting" ? (data.active || "") : ""
    }
    readonly property bool dropped: stateName === "dropped" && !connecting
    readonly property bool blocking: data.blocking === true
    readonly property var activeProfile: profiles.find(p => p.uuid === data.active) || null
    // The server the big button connects: the one wanted or last used.
    readonly property var target: profiles.find(p => p.uuid === (data.wanted || data.last))
        || profiles[0] || null

    // Last 30 probe samples of the tunnel; null means lost.
    readonly property int historyLength: 30
    property var history: []
    readonly property var internetPing: history.length ? history[history.length - 1] : null
    readonly property int loss: history.length
        ? Math.round(history.filter(v => v === null).length * 100 / history.length) : 0
    readonly property bool verified: connected && history.length > 0

    // Bytes per second through the tunnel.
    property real rxRate: 0
    property real txRate: 0
    property var lastBytes: null

    // 0 calm, 1 degraded, 2 bad (see Theme.tint).
    readonly property int health: {
        if (!connected)
            return blocking || dropped ? 2 : 0
        if (history.length && (loss >= 20 || internetPing === null))
            return 2
        if (loss > 5 || (internetPing !== null && internetPing > 200))
            return 1
        return 0
    }
    // The picture that stands for the VPN, in the bar and in the card.
    readonly property string glyph: {
        if (connected)
            return !verified ? "shield" : health === 0 ? "shieldcheck" : health === 1 ? "shieldalert" : "shieldx"
        if (connecting)
            return "shield"
        if (blocking)
            return "shieldlock"
        return dropped ? "shieldoff" : "shield"
    }
    readonly property var glyphs: ["shield", "shieldcheck", "shieldalert", "shieldx", "shieldlock", "shieldoff"]

    // Flag emoji for a two letter country code. Needs an emoji font; without
    // one the card shows the letters instead.
    readonly property bool emojiFont: {
        try {
            return Qt.fontFamilies().some(f => /emoji|twemoji|joypixels/i.test(f))
        } catch (e) {
            return true
        }
    }
    function flag(cc) {
        if (!cc || cc.length !== 2)
            return ""
        const u = cc.toUpperCase()
        return String.fromCodePoint(0x1F1E6 + u.charCodeAt(0) - 65, 0x1F1E6 + u.charCodeAt(1) - 65)
    }

    onActiveChanged: {
        if (!active)
            return
        refresh()
        samplePing()
    }

    function fail(title, message, detail) {
        errorTitle = title
        errorDetail = detail || ""
        error = message || title
    }
    // For things that repeat on their own (status checks, location lookups):
    // after the person has seen one, the same message is not shown again.
    function failQuietly(title, message, detail) {
        if (message !== dismissed)
            fail(title, message, detail)
    }
    function dismissError() {
        dismissed = error
        error = ""
        errorTitle = ""
        errorDetail = ""
    }
    function clearError() {
        dismissed = ""
        error = ""
        errorTitle = ""
        errorDetail = ""
    }
    function failTitle(label) {
        return label === "Importing" ? "Import failed"
            : label === "Adding proxy" ? "Could not add the proxy"
            : label === "Connecting" || label === "Reconnecting" ? "Connection failed"
            : label === "Disconnecting" ? "Could not disconnect"
            : label === "Saving" ? "Could not save the change"
            : label === "Removing" ? "Could not remove the server"
            : label === "Adding list" ? "Could not add the list"
            : label === "Updating list" ? "Could not update the list"
            : label === "Installing helper" ? "Could not install the firewall helper"
            : label + " failed"
    }

    // A new tunnel starts a new graph, and a new exit location lookup.
    onIfaceChanged: {
        history = []
        rxRate = 0
        txRate = 0
        lastBytes = null
        geoFailedAt = 0
        if (iface !== "")
            samplePing()
    }
    onConnectedChanged: maybeGeo()
    onDataChanged: maybeGeo()

    function refresh() {
        if (!statusProc.running)
            statusProc.running = true
    }

    function samplePing() {
        if (iface === "" || pingProc.running)
            return
        pingProc.sampled = iface
        pingProc.command = ["python3", script, "probe", iface, data.gateway || ""]
        pingProc.running = true
    }

    property double geoFailedAt: 0
    function maybeGeo(force) {
        if (!connected || iface === "" || geoProc.running)
            return
        // The answer is kept ten minutes, then asked again: address databases
        // change, and a server can be moved to another country.
        const age = geo.at ? Date.now() / 1000 - geo.at : 0
        const known = geo.uuid === data.active && geo.cc !== undefined && age < 600
        if (known && force !== true)
            return
        if (force !== true && Date.now() - geoFailedAt < 20000)
            return
        geoProc.command = ["python3", script, "geo", iface, data.ip || ""]
        geoProc.running = true
    }

    function act(label, args, secret) {
        if (busy !== "")
            return
        busy = label
        clearError()
        pendingUuid = args.length > 1 && args[0] === "connect" ? args[1] : ""
        actionProc.title = failTitle(label)
        actionProc.reported = false
        actionProc.cancelled = false
        actionProc.secret = secret || ""
        actionProc.command = ["python3", script].concat(args)
        actionProc.running = true
    }

    // A server picked while another one is still connecting. It starts as
    // soon as the old attempt has stopped.
    property var queued: null

    function connectTo(uuid, user, password) {
        if (busy !== "" && starting && !aborting && actionProc.running) {
            // pendingUuid is always the latest choice, queued or running.
            if (uuid === pendingUuid)
                return
            pendingUuid = uuid
            // Stop the old helper only. A full "cancel" would also drop the
            // kill switch for a moment; the new connect turns the old VPN off.
            queued = { uuid: uuid, user: user, password: password }
            actionProc.cancelled = true
            actionProc.running = false
            return
        }
        act("Connecting", ["connect", uuid], user ? user + "\n" + password : "")
    }
    function addProxy(name, kind, host, port, user, password) {
        const secret = user ? user + "\n" + password : ""
        act("Adding proxy", ["proxy", "add", name, kind, host, port], secret)
    }
    function disconnectAll() {
        act("Disconnecting", ["disconnect"])
    }
    // Stops a connection attempt that is still under way, whether the person
    // started it or the card is retrying by itself. The helper ends the
    // attempt, drops the half-made tunnel and forgets the wish to connect,
    // so nothing retries. The attempt's own failure is not shown as an error.
    function abortConnect() {
        if (aborting || !connecting)
            return
        queued = null
        aborting = true
        actionProc.cancelled = true
        busy = "Cancelling"
        clearError()
        abortProc.command = ["python3", script, "cancel"]
        abortProc.running = true
    }
    function setOption(key, value) {
        act("Saving", ["set", key, value])
    }

    function parse(text) {
        try { return JSON.parse(text) } catch (e) { return null }
    }

    // After a cancel the card keeps saying "Cancelling" until a status check
    // that began after the cancel has been applied. A check that was already
    // running when the cancel finished may still report the half-made tunnel.
    property bool abortSettling: false
    function settleAbort() {
        if (!abortSettling || statusProc.again)
            return
        abortSettling = false
        aborting = false
        busy = ""
        pendingUuid = ""
    }

    Process {
        id: statusProc
        property bool again: false
        command: ["python3", root.script, "tick"]
        stdout: StdioCollector {
            onStreamFinished: {
                const d = root.parse(text)
                if (d) {
                    if (d.error) {
                        root.failQuietly("Status check failed", d.error, d.detail)
                    } else {
                        root.data = d
                        if (root.errorTitle === "Status check failed")
                            root.clearError()
                    }
                }
                root.settleAbort()
            }
        }
        onExited: {
            if (again) {
                again = false
                running = true
                return
            }
            // Nothing was reported (the check failed): do not stay stuck.
            Qt.callLater(() => root.settleAbort())
        }
    }

    Process {
        id: pingProc
        property string sampled: ""
        stdout: StdioCollector {
            onStreamFinished: {
                const d = root.parse(text)
                if (!d || d.error || pingProc.sampled !== root.iface)
                    return
                root.history = root.history.concat([d.ms]).slice(-root.historyLength)
                const last = root.lastBytes
                if (last && d.t > last.t) {
                    const dt = d.t - last.t
                    root.rxRate = Math.max(0, (d.rx - last.rx) / dt)
                    root.txRate = Math.max(0, (d.tx - last.tx) / dt)
                }
                root.lastBytes = d
            }
        }
    }

    Process {
        id: geoProc
        stdout: StdioCollector {
            onStreamFinished: {
                const d = root.parse(text)
                if (!d || d.error) {
                    root.geoFailedAt = Date.now()
                    root.failQuietly("Location lookup failed", d ? d.error : "No answer from the lookup", d ? d.detail : "")
                } else if (root.errorTitle === "Location lookup failed") {
                    root.clearError()
                }
                root.refresh()
            }
        }
    }

    // The country of every saved server, from the server's own address. Run
    // once at start and whenever the list of servers changes.
    property string serversKey: ""
    function updateServers() {
        const key = profiles.map(p => p.uuid + "|" + p.endpoint).join(",")
        if (key === "" || key === serversKey || serversProc.running)
            return
        serversKey = key
        serversProc.running = true
    }
    onProfilesChanged: updateServers()
    Process {
        id: serversProc
        command: ["python3", root.script, "servers"]
        stdout: StdioCollector { onStreamFinished: root.refresh() }
    }

    Process {
        id: actionProc
        property string secret: ""
        property string title: ""
        property bool reported: false
        // The person cancelled this attempt: its failure is expected.
        property bool cancelled: false
        stdinEnabled: true
        onStarted: {
            write(secret + "\n")
            secret = ""
        }
        stdout: StdioCollector {
            onStreamFinished: {
                const d = root.parse(text)
                // A connect returns the new status, so the row is right at once.
                if (d && d.status && !actionProc.cancelled)
                    root.data = d.status
                if (d && d.error && !actionProc.cancelled) {
                    actionProc.reported = true
                    root.fail(actionProc.title, d.error, d.detail)
                }
            }
        }
        stderr: StdioCollector { id: actionErr }
        onExited: code => {
            // A cancel in progress owns `busy` until it has finished.
            // With another server queued, stay "Connecting" to it.
            if (!root.aborting && !root.queued) {
                root.busy = ""
                root.pendingUuid = ""
            }
            root.refresh()
            root.geoFailedAt = 0
            const next = root.queued
            if (next) {
                root.queued = null
                Qt.callLater(() => {
                    root.busy = ""
                    root.connectTo(next.uuid, next.user, next.password)
                })
                return
            }
            // The script died without saying why (it prints its own errors).
            Qt.callLater(() => {
                if (code !== 0 && !actionProc.reported && !actionProc.cancelled)
                    root.fail(actionProc.title, "The VPN helper script stopped (exit code " + code + ")",
                              actionErr.text.trim().split("\n").slice(-8).join("\n"))
            })
        }
    }

    Process {
        id: abortProc
        stdout: StdioCollector {
            onStreamFinished: {
                const d = root.parse(text)
                if (d && d.error)
                    root.fail("Could not cancel the connection", d.error, d.detail)
            }
        }
        onExited: {
            // Whatever the attempt was doing must be over by now; make sure.
            if (actionProc.running)
                actionProc.running = false
            root.geoFailedAt = 0
            // Settle once a status check that starts now has been applied.
            root.abortSettling = true
            if (statusProc.running)
                statusProc.again = true
            else
                statusProc.running = true
        }
    }

    // NetworkManager says when a tunnel comes or goes. NetworkData already
    // runs `nmcli monitor`; share its events instead of a second process.
    Connections {
        target: NetworkData
        function onNmEvent() { debounce.restart() }
    }
    Timer { id: debounce; interval: 600; onTriggered: root.refresh() }

    // The first two minutes after the shell starts, when the saved state is
    // restored and the tick may need to run again soon.
    property bool settled: false
    Timer { interval: 120000; running: true; onTriggered: root.settled = true }

    // The tick also restores the saved state after a reboot, so it runs from
    // the very start and not only while the card is open.
    Timer {
        // Fast while the card is open or while something is in flight
        // (connecting, dropped, kill switch holding). A calm, settled tunnel
        // is also reported by the NetworkManager monitor, so it is checked
        // rarely.
        interval: root.data.waitingNetwork === true ? 2000
            : root.active ? 3000
            : (!root.settled || root.connecting || root.dropped || root.blocking
               || root.busy !== "") ? 6000
            // Calm: a live tunnel is watched fairly often (the ping health
            // is separate), but with the VPN off there is nothing to catch
            // between NetworkManager events.
            : root.connected ? 20000 : 60000
        running: true
        repeat: true
        triggeredOnStart: true
        onTriggered: root.refresh()
    }

    Timer {
        interval: root.active ? 2000 : 30000
        running: root.connected
        repeat: true
        onTriggered: root.samplePing()
    }

    Timer {
        interval: 20000
        running: root.connected
        repeat: true
        onTriggered: root.maybeGeo()
    }
}
