import Quickshell
import Quickshell.Io
import QtQuick
import "../../common"

// Where downloads are saved: type a path or click through the folders.
// A path that does not exist yet is created when you choose it.
Rectangle {
    id: root

    signal closed()

    // The folder whose subfolders are listed
    property string dir: ""
    property var folders: []
    property bool missing: false

    color: Theme.bg
    radius: 17

    // Swallow clicks and hover so nothing underneath reacts.
    MouseArea { anchors.fill: parent; hoverEnabled: true; onWheel: wheel => wheel.accepted = true }

    Component.onCompleted: browse(MediaData.downloadDir)

    Connections {
        target: MediaData
        function onDownloadDirApplied() { root.closed() }
    }

    function browse(path) {
        const p = MediaData.cleanPath(path)
        if (p === "") {
            MediaData.dirError = "Enter a full path, such as ~/Downloads"
            return
        }
        MediaData.dirError = ""
        input.text = p
        dir = p
        scan()
    }

    function scan() {
        if (list.running) {
            list.again = true
            return
        }
        list.command = ["find", "-H", dir, "-mindepth", "1", "-maxdepth", "1",
            "-xtype", "d", "-not", "-name", ".*", "-printf", "%f\\n"]
        list.running = true
    }

    Process {
        id: list

        property bool again: false

        stdout: StdioCollector {
            onStreamFinished: root.folders = text.split("\n").filter(n => n !== "")
                .sort((a, b) => a.localeCompare(b))
        }

        onExited: (code, status) => {
            root.missing = code !== 0
            if (again) {
                again = false
                root.scan()
            }
        }
    }

    // ---- header ----
    Item {
        id: head
        anchors { left: parent.left; right: parent.right; top: parent.top; margins: 16 }
        height: 36

        IconButton {
            id: back
            anchors { left: parent.left; verticalCenter: parent.verticalCenter }
            size: 32
            iconSize: 16
            tonal: true
            icon: "back"
            onClicked: root.closed()
        }

        Text {
            anchors { left: back.right; leftMargin: 10; verticalCenter: parent.verticalCenter }
            text: "Download folder"
            color: Theme.text
            font.family: Theme.font
            font.pixelSize: 15 * Theme.fontScale
            font.weight: Font.DemiBold
        }
    }

    // ---- path ----
    Item {
        id: pathRow
        anchors { left: parent.left; right: parent.right; top: head.bottom; margins: 16 }
        height: 36

        IconButton {
            id: up
            anchors { left: parent.left; verticalCenter: parent.verticalCenter }
            size: 36
            iconSize: 16
            tonal: true
            icon: "sortup"
            enabled: root.dir !== "/"
            onClicked: root.browse(root.dir.slice(0, root.dir.lastIndexOf("/")) || "/")
        }

        Rectangle {
            anchors { left: up.right; leftMargin: 8; right: parent.right; top: parent.top; bottom: parent.bottom }
            radius: 11
            color: Theme.surface
            border.width: 1
            border.color: input.activeFocus ? Theme.accent : "transparent"

            TextInput {
                id: input
                anchors { left: parent.left; right: parent.right; margins: 12; verticalCenter: parent.verticalCenter }
                color: Theme.text
                selectionColor: Theme.accent
                selectByMouse: true
                clip: true
                font.family: Theme.font
                font.pixelSize: 12 * Theme.fontScale
                onTextEdited: MediaData.dirError = ""
                onAccepted: root.browse(text)
                Keys.onEscapePressed: focus = false
            }
        }
    }

    Text {
        id: note
        anchors { left: parent.left; right: parent.right; top: pathRow.bottom; leftMargin: 16; rightMargin: 16; topMargin: 8 }
        wrapMode: Text.Wrap
        text: MediaData.dirError !== "" ? MediaData.dirError
            : "Audio and Video folders are created inside."
        color: MediaData.dirError !== "" ? Theme.holiday : Theme.textMuted
        font.family: Theme.font
        font.pixelSize: 10 * Theme.fontScale
    }

    // ---- subfolders ----
    ListView {
        id: view
        anchors { left: parent.left; right: parent.right; top: note.bottom; bottom: actions.top; margins: 16; topMargin: 8 }
        clip: true
        spacing: 4
        boundsBehavior: Flickable.StopAtBounds
        model: root.missing ? [] : root.folders

        delegate: Button {
            required property string modelData

            width: view.width
            implicitHeight: 34
            icon: "folder"
            label: modelData.length > 40 ? modelData.slice(0, 39) + "\u2026" : modelData
            onClicked: root.browse((root.dir === "/" ? "" : root.dir) + "/" + modelData)
        }

        Text {
            anchors.centerIn: parent
            visible: view.count === 0
            text: root.missing ? "New folder, will be created" : "No subfolders"
            color: Theme.textMuted
            font.family: Theme.font
            font.pixelSize: 11 * Theme.fontScale
        }
    }

    // ---- actions ----
    Row {
        id: actions
        anchors { left: parent.left; right: parent.right; bottom: parent.bottom; margins: 16 }
        spacing: 8

        Button {
            width: (parent.width - 8) / 2
            icon: "replay"
            label: "Default"
            onClicked: root.browse(MediaData.defaultDownloadDir)
        }
        Button {
            width: (parent.width - 8) / 2
            kind: "primary"
            icon: "check"
            label: "Use this folder"
            onClicked: MediaData.setDownloadDir(input.text)
        }
    }
}
