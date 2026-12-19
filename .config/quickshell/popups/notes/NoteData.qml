pragma Singleton
import Quickshell
import Quickshell.Io
import QtQuick

// The notepad's text. It lives in notes.json next to the shell config, so it
// survives restarts and reboots. Typing is saved shortly after the last
// keystroke; closing the popup saves immediately.
Singleton {
    id: root

    // The saved note.
    property alias text: adapter.text
    // True once the file has been read (or found missing on first run).
    property bool ready: false
    // Last time a save was written, for the card's quiet "saved" indicator.
    property double savedAt: 0

    property string pending: ""
    property bool dirty: false

    // Called on every edit; the write happens after a short pause.
    function edit(value) {
        pending = value
        dirty = true
        saveTimer.restart()
    }

    // Write any unsaved edit right now.
    function flush() {
        saveTimer.stop()
        if (!dirty)
            return
        dirty = false
        if (adapter.text !== pending)
            adapter.text = pending
        else
            file.writeAdapter()
        savedAt = Date.now()
    }

    Timer {
        id: saveTimer
        interval: 500
        onTriggered: root.flush()
    }

    FileView {
        id: file

        path: Quickshell.shellPath("notes.json")
        atomicWrites: true

        onAdapterUpdated: writeAdapter()
        onLoaded: root.ready = true
        onLoadFailed: error => {
            root.ready = true
            if (error === FileViewError.FileNotFound)
                writeAdapter()
        }

        JsonAdapter {
            id: adapter
            property string text: ""
        }
    }

    // Never lose the last few keystrokes when the shell exits.
    Component.onDestruction: flush()
}
