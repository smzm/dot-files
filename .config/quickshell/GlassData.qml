pragma Singleton
import Quickshell
import Quickshell.Io
import QtQuick

// How strong the frosted-glass blur is (pinned lyric pill and dock). Saved to
// glass.json in the shell's state folder.
//
//   - The dock blurs the wallpaper inside Quickshell, so it follows `blur`
//     directly.
//   - The lyric pill is blurred by Hyprland. Hyprland has one blur setting for
//     the whole desktop, so this also asks it to change that setting
//     (decoration:blur size and passes) while the shell is running.
Singleton {
    id: root

    // 0.1 (light) .. 1.0 (heavy)
    property alias blur: adapter.blur

    readonly property int hyprSize: Math.round(2 + root.blur * 14)
    readonly property int hyprPasses: 1 + Math.round(root.blur * 3)

    onHyprSizeChanged: apply.restart()
    onHyprPassesChanged: apply.restart()

    Timer {
        id: apply
        interval: 250
        onTriggered: {
            const s = root.hyprSize
            const p = root.hyprPasses
            hypr.command = ["sh", "-c",
                "hyprctl keyword decoration:blur:size " + s
                + "; hyprctl keyword decoration:blur:passes " + p
                + "; hyprctl dispatch \"hl.config({ decoration = { blur = { size = "
                + s + ", passes = " + p + " } } })\""]
            hypr.running = false
            hypr.running = true
        }
    }

    Process {
        id: hypr
    }

    FileView {
        id: file
        path: Quickshell.statePath("glass.json")
        atomicWrites: true
        printErrors: false
        onAdapterUpdated: writeAdapter()
        onLoaded: apply.restart()
        onLoadFailed: error => {
            if (error === FileViewError.FileNotFound)
                writeAdapter()
        }

        JsonAdapter {
            id: adapter
            property real blur: 0.6
        }
    }
}
