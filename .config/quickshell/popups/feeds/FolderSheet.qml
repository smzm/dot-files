import QtQuick
import "../../common"

// Picks the folder podcasts or transcripts are saved in: type a path or click
// through the folders. A path that does not exist yet is created when chosen.
Rectangle {
    id: root

    // "podcasts", "transcripts", or "" while closed.
    property string what: ""
    readonly property bool typing: visible && input.activeFocus
    readonly property var listing: FeedData.folderListing

    function open(kind) {
        what = kind
        const start = FeedData.saveFolders[kind] || "~"
        input.text = start
        FeedData.browseFolder(start)
    }
    function close() {
        input.focus = false
        what = ""
    }
    function browse(path) {
        input.text = path
        FeedData.browseFolder(path)
    }

    visible: what !== ""
    color: Theme.bg

    // Swallow clicks and scrolling so nothing underneath reacts.
    MouseArea { anchors.fill: parent; hoverEnabled: true; onWheel: wheel => wheel.accepted = true }

    Connections {
        target: FeedData
        function onFolderChanged() { root.close() }
        function onFolderListingChanged() {
            if (root.visible)
                input.text = FeedData.folderListing.path
        }
    }

    Item {
        id: head
        anchors { left: parent.left; right: parent.right; top: parent.top; margins: 16 }
        height: 32

        IconButton {
            id: back
            anchors { left: parent.left; verticalCenter: parent.verticalCenter }
            size: 32
            iconSize: 16
            tonal: true
            icon: "back"
            onClicked: root.close()
        }

        Text {
            anchors { left: back.right; leftMargin: 10; verticalCenter: parent.verticalCenter }
            text: root.what === "transcripts" ? "Transcript folder" : "Podcast folder"
            color: Theme.text
            font.family: Theme.font
            font.pixelSize: 15 * Theme.fontScale
            font.weight: Font.DemiBold
        }
    }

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
            enabled: root.listing.path !== "/"
            onClicked: root.browse(root.listing.path.slice(0, root.listing.path.lastIndexOf("/")) || "/")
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
                onAccepted: root.browse(text)
            }
        }
    }

    Text {
        id: note
        anchors { left: parent.left; right: parent.right; top: pathRow.bottom; leftMargin: 16; rightMargin: 16; topMargin: 8 }
        wrapMode: Text.Wrap
        text: FeedData.folderError !== "" ? FeedData.folderError
            : root.what === "transcripts" ? "Saved and generated transcripts go here."
            : "Downloaded and offline episodes go here."
        color: FeedData.folderError !== "" ? Theme.holiday : Theme.textMuted
        font.family: Theme.font
        font.pixelSize: 10 * Theme.fontScale
    }

    ListView {
        id: view
        anchors { left: parent.left; right: parent.right; top: note.bottom; bottom: actions.top; margins: 16; topMargin: 8 }
        clip: true
        spacing: 4
        boundsBehavior: Flickable.StopAtBounds
        model: root.listing.folders

        delegate: Button {
            required property string modelData

            width: view.width
            implicitHeight: 34
            icon: "folder"
            label: modelData.length > 40 ? modelData.slice(0, 39) + "\u2026" : modelData
            onClicked: root.browse((root.listing.path === "/" ? "" : root.listing.path) + "/" + modelData)
        }

        Text {
            anchors.centerIn: parent
            visible: view.count === 0
            text: root.listing.exists ? "No subfolders" : "New folder, will be created"
            color: Theme.textMuted
            font.family: Theme.font
            font.pixelSize: 11 * Theme.fontScale
        }
    }

    Row {
        id: actions
        anchors { left: parent.left; right: parent.right; bottom: parent.bottom; margins: 16 }
        spacing: 8

        Button {
            width: (parent.width - 8) / 2
            icon: "replay"
            label: "Default"
            enabled: !FeedData.folderBusy
            onClicked: FeedData.setFolder(root.what, "")
        }
        Button {
            width: (parent.width - 8) / 2
            kind: "primary"
            icon: "check"
            label: "Use this folder"
            enabled: !FeedData.folderBusy
            onClicked: FeedData.setFolder(root.what, input.text)
        }
    }
}
