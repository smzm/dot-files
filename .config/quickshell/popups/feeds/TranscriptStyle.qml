pragma Singleton
import Quickshell
import Quickshell.Io
import QtQuick

// Look and place of the transcript window, saved in the shell's state folder.
// posX / posY of -1 mean "not moved": the window hangs from the bar.
Singleton {
    id: root

    readonly property alias values: adapter

    function set(key, value) {
        adapter[key] = value
    }

    function resetPosition() {
        adapter.posX = -1
        adapter.posY = -1
    }

    function resetAll() {
        resetPosition()
        adapter.blur = true
        adapter.gradientOn = false
        adapter.gradientFrom = "#1D2B64"
        adapter.gradientTo = "#6B2D5C"
        adapter.gradientSide = false
        adapter.backgroundOpacity = 0.78
        adapter.background = "#1C1C1E"
        adapter.textColor = "#F5F5F7"
        adapter.font = ""
        adapter.textSize = 16
        adapter.leading = 1.3
        adapter.others = 0.5
        adapter.radius = 16
        adapter.width = 380
        adapter.height = 260
    }

    FileView {
        path: Quickshell.statePath("transcript-window.json")
        atomicWrites: true
        printErrors: false
        onAdapterUpdated: writeAdapter()
        onLoadFailed: error => {
            if (error === FileViewError.FileNotFound)
                writeAdapter()
        }

        JsonAdapter {
            id: adapter
            property int posX: -1
            property int posY: -1
            property bool blur: true
            property bool gradientOn: false
            property string gradientFrom: "#1D2B64"
            property string gradientTo: "#6B2D5C"
            property bool gradientSide: false
            property real backgroundOpacity: 0.78
            property string background: "#1C1C1E"
            property string textColor: "#F5F5F7"
            property string font: ""
            property real textSize: 16
            property real leading: 1.3
            property real others: 0.5
            property real radius: 16
            property real width: 380
            property real height: 260
            property bool dictEnabled: false
            property string dictTarget: ""
        }
    }
}
