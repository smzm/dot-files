import Quickshell
import QtQuick
import "../../common"

// Download options for the shown track. While it has an unfinished download,
// the main button gives way to the progress row with pause and cancel.
Rectangle {
    id: root

    signal closed()
    signal showLibrary()

    readonly property bool video: MediaData.dlKind === "video"
    readonly property var job: MediaData.optionsJob || MediaData.trackJob
    // Request on-demand keyboard focus only while the playlist-tag field is active.
    readonly property bool searching: tagNameInput.activeFocus

    color: Theme.bg
    radius: 17
    implicitHeight: 16 + head.height + 16 + optionsPanel.implicitHeight
        + 12 + statusPanel.implicitHeight + 12 + actionsPanel.implicitHeight + 16

    // Swallow clicks and hover so nothing underneath reacts.
    MouseArea { anchors.fill: parent; hoverEnabled: true }

    component Label: Text {
        color: Theme.textMuted
        font.family: Theme.font
        font.pixelSize: 11 * Theme.fontScale
    }

    function options(list, name) {
        return list.map(v => ({ id: v, label: name(v) }))
    }

    function createAndAssignTag() {
        const name = String(tagNameInput.text || "").replace(/\s+/g, " ").trim().slice(0, 32)
        if (name === "")
            return
        const existing = MediaData.customTags.find(tag =>
            String(tag).toLowerCase() === name.toLowerCase())
        if (existing) {
            if (MediaData.downloadTagSelection.indexOf(existing) < 0)
                MediaData.toggleDownloadTag(existing)
            tagNameInput.text = ""
            return
        }
        if (MediaData.createLibraryTag(name))
            MediaData.toggleDownloadTag(name)
        tagNameInput.text = ""
    }

    // ---- header ----
    Item {
        id: head
        anchors { left: parent.left; right: parent.right; top: parent.top; margins: 16 }
        height: 36

        Column {
            anchors { left: parent.left; right: close.left; rightMargin: 8; verticalCenter: parent.verticalCenter }
            spacing: 3

            Text {
                text: "Save offline"
                color: Theme.text
                font.family: Theme.font
                font.pixelSize: 15 * Theme.fontScale
                font.weight: Font.DemiBold
            }
            Label {
                width: parent.width
                elide: Text.ElideRight
                text: MediaData.title
                font.family: MediaData.fontFor(text)
            }
        }

        IconButton {
            id: close
            anchors { right: parent.right; verticalCenter: parent.verticalCenter }
            size: 32
            iconSize: 13
            tonal: true
            icon: "close"
            onClicked: root.closed()
        }
    }

    // ---- options ----
    Column {
        id: optionsPanel
        anchors { left: parent.left; right: parent.right; top: head.bottom; margins: 16 }
        spacing: 10

        // Nothing to choose for an audio track
        Segmented {
            visible: !MediaData.audioOnly
            width: parent.width
            model: [{ id: "audio", label: "Audio", icon: "note" },
                    { id: "video", label: "Video", icon: "video" }]
            current: MediaData.dlKind
            onPicked: id => MediaData.setKind(id)
        }

        Column {
            width: parent.width
            spacing: 6

            Label { text: "Format" }
            Segmented {
                width: parent.width
                model: root.options(root.video ? MediaData.videoFormats : MediaData.audioFormats,
                                    v => v)
                current: MediaData.dlFormat
                onPicked: id => MediaData.setFormat(id)
            }
        }

        Column {
            visible: root.video
            width: parent.width
            spacing: 6

            Label { text: "Quality" }
            Segmented {
                width: parent.width
                model: root.options(MediaData.videoQualities,
                                    v => v === "best" ? "Best" : v + "p")
                current: MediaData.dlQuality
                onPicked: id => MediaData.setQuality(id)
            }
        }

        Column {
            visible: root.video
            width: parent.width
            spacing: 6

            Label { text: "Subtitles" }
            Segmented {
                width: parent.width
                model: [{ id: "off", label: "Off" },
                        { id: "manual", label: "Subtitles" },
                        { id: "auto", label: "+ Auto captions" }]
                current: MediaData.subsMode
                onPicked: id => MediaData.setSubs(id)
            }
            Label {
                width: parent.width
                wrapMode: Text.Wrap
                font.pixelSize: 10 * Theme.fontScale
                text: MediaData.subsMode === "off" ? "The cover and supported metadata are embedded in the video"
                    : MediaData.subsMode === "manual" ? "Download manually uploaded subtitles in the selected languages"
                    : "Prefer manual subtitles; use matching automatic captions when none are available"
            }

            Column {
                visible: root.video && MediaData.subsMode !== "off"
                width: parent.width
                spacing: 5

                Label { text: "Subtitle languages" }

                Flow {
                    width: parent.width
                    spacing: 5

                    Repeater {
                        model: MediaData.subtitleLanguageOptions

                        delegate: Chip {
                            required property var modelData
                            label: modelData.label
                            selected: MediaData.subLangSelected(modelData.code)
                            onClicked: MediaData.toggleSubLang(modelData.code)
                        }
                    }
                }
            }
        }

        // Browser login switch
        Item {
            width: parent.width
            height: 34

            Column {
                anchors.verticalCenter: parent.verticalCenter
                spacing: 3

                Text {
                    text: "Use browser login"
                    color: Theme.text
                    font.family: Theme.font
                    font.pixelSize: 12 * Theme.fontScale
                }
                Label { text: "For private or age-limited media"; font.pixelSize: 10 * Theme.fontScale }
            }

            Rectangle {
                anchors { right: parent.right; verticalCenter: parent.verticalCenter }
                width: 40
                height: 24
                radius: 12
                color: MediaData.useCookies ? Theme.accent : "#33FFFFFF"

                Behavior on color { ColorAnimation { duration: 140 } }

                Rectangle {
                    x: MediaData.useCookies ? 18 : 2
                    y: 2
                    width: 20
                    height: 20
                    radius: 10
                    color: "#FFFFFF"

                    Behavior on x { NumberAnimation { duration: 160; easing.type: Easing.OutCubic } }
                }

                MouseArea {
                    anchors.fill: parent
                    cursorShape: Qt.PointingHandCursor
                    onClicked: MediaData.setCookies(!MediaData.useCookies)
                }
            }
        }

        // A download can be assigned to any number of user-created playlists.
        Column {
            width: parent.width
            spacing: 6

            Label { text: "Add to playlists" }

            Flow {
                width: parent.width
                spacing: 5

                Repeater {
                    model: MediaData.customTags
                    delegate: Chip {
                        required property var modelData
                        label: modelData
                        icon: "tag"
                        selected: MediaData.downloadTagSelection.indexOf(modelData) >= 0
                        onClicked: MediaData.toggleDownloadTag(modelData)
                    }
                }

                Text {
                    visible: MediaData.customTags.length === 0
                    text: "Create a playlist here or in Downloads."
                    color: Theme.textMuted
                    font.family: Theme.font
                    font.pixelSize: 10 * Theme.fontScale
                }
            }

            Row {
                width: parent.width
                spacing: 8

                Rectangle {
                    width: parent.width - addTagButton.width - 8
                    height: 32
                    radius: 9
                    color: Theme.surface
                    border.width: 1
                    border.color: tagNameInput.activeFocus ? Theme.accent : Theme.border

                    TextInput {
                        id: tagNameInput
                        anchors { fill: parent; leftMargin: 10; rightMargin: 8 }
                        verticalAlignment: TextInput.AlignVCenter
                        color: Theme.text
                        selectionColor: Theme.accent
                        selectedTextColor: "#FFFFFF"
                        font.family: Theme.font
                        font.pixelSize: 11 * Theme.fontScale
                        maximumLength: 32
                        clip: true
                        Keys.onReturnPressed: root.createAndAssignTag()
                        Keys.onEnterPressed: root.createAndAssignTag()

                        Text {
                            anchors.fill: parent
                            verticalAlignment: Text.AlignVCenter
                            text: "Create playlist tag"
                            color: Theme.textMuted
                            font.family: Theme.font
                            font.pixelSize: 11 * Theme.fontScale
                            visible: tagNameInput.text === "" && !tagNameInput.activeFocus
                        }
                    }
                }

                Button {
                    id: addTagButton
                    kind: "tonal"
                    icon: "plus"
                    label: "Add"
                    enabled: tagNameInput.text.trim() !== ""
                    onClicked: root.createAndAssignTag()
                }
            }
        }
    }

    // ---- live state and actions ---------------------------------------------
    // The status card is only as tall as its title and wrapped explanation.
    // It used to stretch between the options and action areas, leaving large
    // blank bands above and below the text on tall popups.
    Rectangle {
        id: statusPanel
        anchors {
            left: parent.left
            right: parent.right
            top: optionsPanel.bottom
            leftMargin: 16
            rightMargin: 16
            topMargin: 12
        }
        implicitHeight: statusContent.implicitHeight + 24
        height: implicitHeight
        radius: 12
        color: Theme.surface

        Column {
            id: statusContent
            anchors {
                left: parent.left
                right: parent.right
                verticalCenter: parent.verticalCenter
                leftMargin: 14
                rightMargin: 14
            }
            spacing: 5

            Text {
                width: parent.width
                text: MediaData.downloadStatusTitle(root.job)
                color: Theme.text
                font.family: Theme.font
                font.pixelSize: 13 * Theme.fontScale
                font.weight: Font.DemiBold
                wrapMode: Text.Wrap
            }

            // Read-only text is selectable, and whatever gets highlighted is copied
            // to the clipboard automatically. The popup is a layer-shell surface
            // that may not hold keyboard focus, so wl-copy is used instead of
            // TextEdit.copy().
            TextEdit {
                id: statusDescription

                property string lastCopied: ""

                // Wait until the drag settles so one selection means one copy.
                Timer {
                    id: copyTimer
                    interval: 200
                    onTriggered: {
                        const picked = statusDescription.selectedText
                        if (picked !== "" && picked !== statusDescription.lastCopied) {
                            statusDescription.lastCopied = picked
                            Quickshell.execDetached(["wl-copy", "--", picked])
                        }
                    }
                }

                onSelectedTextChanged: {
                    if (selectedText !== "")
                        copyTimer.restart()
                    else
                        // Allow the same words to be copied again after deselecting.
                        lastCopied = ""
                }

                width: parent.width
                height: Math.max(14, contentHeight)
                text: MediaData.downloadStatusText(root.job)
                color: Theme.textMuted
                font.family: Theme.font
                font.pixelSize: 11 * Theme.fontScale
                wrapMode: TextEdit.Wrap
                textFormat: TextEdit.PlainText
                readOnly: true
                selectByMouse: true
                selectByKeyboard: true
                persistentSelection: true
                cursorVisible: false
                leftPadding: 0
                rightPadding: 0
                topPadding: 0
                bottomPadding: 0
            }
        }
    }

    Column {
        id: actionsPanel
        anchors {
            left: parent.left
            right: parent.right
            top: statusPanel.bottom
            leftMargin: 16
            rightMargin: 16
            topMargin: 12
        }
        spacing: 8

        JobRow {
            width: parent.width
            visible: root.job !== null
            job: root.job
        }

        // The direct download failed. Searching other sites for a similar
        // upload only happens if it is allowed here.
        Column {
            width: parent.width
            visible: root.job !== null && root.job.state === "ask"
            spacing: 8

            Button {
                width: parent.width
                kind: "primary"
                icon: "search"
                label: "Search for a similar upload"
                onClicked: MediaData.approveSimilar(root.job.id)
            }
            Button {
                width: parent.width
                icon: "close"
                label: "Don't search"
                onClicked: MediaData.declineSimilar(root.job.id)
            }
        }

        Button {
            width: parent.width
            visible: root.job === null
            kind: "primary"
            icon: MediaData.localFile !== "" ? "check" : "download"
            label: MediaData.localFile !== "" ? "Saved, download again" : "Download"
            enabled: MediaData.optionsId !== ""
            onClicked: MediaData.download()
        }

        Row {
            width: parent.width
            spacing: 8

            Button {
                width: (parent.width - 8) / 2
                icon: "list"
                label: "Downloads"
                onClicked: root.showLibrary()
            }
            Button {
                width: (parent.width - 8) / 2
                icon: "folder"
                label: "Open folder"
                onClicked: MediaData.openFolder()
            }
        }
    }
}
