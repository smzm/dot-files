pragma Singleton
import Quickshell
import Quickshell.Io
import QtQuick

// Where the user dragged the pinned lyric pill. The offset is in pixels from
// the default spot (centred under or above the bar), saved to lyric-pin.json
// in the shell's state folder so it survives restarts. Double-click the pill
// to put it back.
Singleton {
    id: root

    property alias offsetX: adapter.offsetX
    property alias offsetY: adapter.offsetY

    function setOffset(x, y) {
        adapter.offsetX = Math.round(x)
        adapter.offsetY = Math.round(y)
    }

    function reset() {
        setOffset(0, 0)
    }

    FileView {
        id: file
        path: Quickshell.statePath("lyric-pin.json")
        atomicWrites: true
        printErrors: false
        onAdapterUpdated: writeAdapter()
        onLoadFailed: error => {
            if (error === FileViewError.FileNotFound)
                writeAdapter()
        }

        JsonAdapter {
            id: adapter
            property real offsetX: 0
            property real offsetY: 0
        }
    }
}
