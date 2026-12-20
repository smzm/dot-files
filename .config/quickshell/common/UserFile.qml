import Quickshell
import Quickshell.Io
import QtQuick

// The path of one of the user's own files, kept in the shell's state folder.
// An older copy beside shell.qml is moved there first; `path` stays empty
// until that is done. If both exist, the old one is kept as *.from-config.
Scope {
    id: root

    required property string name
    property string path: ""
    readonly property string target: Quickshell.statePath("user/" + name)

    Process {
        running: true
        command: ["sh", "-c",
            "mkdir -p -- \"${2%/*}\"; [ -f \"$1\" ] || exit 0; "
            + "if [ -e \"$2\" ]; then mv -n -- \"$1\" \"$2.from-config\"; else mv -- \"$1\" \"$2\"; fi",
            "sh", Quickshell.shellPath(root.name), root.target]
        // A failed move leaves the old file where it is, untouched.
        onExited: root.path = root.target
    }
}
