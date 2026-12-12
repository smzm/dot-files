pragma Singleton
import Quickshell
import Quickshell.Io
import QtQuick

// Whether notifications are silent. The script talks to whichever daemon is
// running (mako, dunst or swaync); this singleton keeps one copy for every
// bar and shows a click at once instead of waiting for the daemon to answer.
Singleton {
    id: root

    property var status: ({})
    property string error: ""
    readonly property string script: Quickshell.shellPath("popups/notifications/scripts/notify-ctl.py")

    readonly property bool available: status.available === true
    readonly property bool silent: status.silent === true
    readonly property string daemon: status.daemon || ""
    // True once the script has answered at least once.
    readonly property bool checked: status.ok === true
    // Why the switch cannot be used, in words (empty when it works).
    readonly property string reason: status.reason || ""

    function refresh() {
        if (actionProc.running)
            return
        if (statusProc.running) {
            statusProc.again = true
            return
        }
        statusProc.running = true
    }

    function apply(text) {
        let data
        try {
            data = JSON.parse(text)
        } catch (e) {
            return
        }
        if (!data || data.ok === false)
            return
        // A change still running would be undone by an older answer.
        if (actionProc.running)
            return
        status = data
    }

    function setSilent(value) {
        if (!available || actionProc.running)
            return
        const next = Object.assign({}, status)
        next.silent = value
        status = next
        actionProc.command = ["python3", script, "set", value ? "silent" : "loud"]
        actionProc.running = true
    }

    function toggle() {
        setSilent(!silent)
    }

    function report(text) {
        let data
        try {
            data = JSON.parse(text)
        } catch (e) {
            return
        }
        if (data.ok === false) {
            error = data.error || "Something went wrong"
            return
        }
        error = ""
        status = data
    }

    Process {
        id: statusProc

        property bool again: false

        command: ["python3", root.script, "status"]
        stdout: StdioCollector {
            onStreamFinished: root.apply(text)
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
            onStreamFinished: root.report(text)
        }
        // If the change failed, show what the daemon really says.
        onExited: root.refresh()
    }

    Timer {
        // The card and the tools fold-out refresh it when they open; this
        // only catches a daemon switched from outside.
        interval: 300000
        repeat: true
        running: true
        triggeredOnStart: true
        onTriggered: root.refresh()
    }
}
