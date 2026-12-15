import QtQuick
import Quickshell.Widgets
import ".."

// The download library: every audio and video file you saved, filtered,
// grouped and sorted by what you pick. Click a file to play it; the files
// of the same kind that are shown become the play queue.
Item {
    id: root

    signal back()
    // A file was clicked: the card goes back to the player
    signal played()

    // Group and sort options, folded away until asked for
    property bool optionsOpen: false

    // The download folder settings, drawn over the list
    property bool settingsOpen: false

    // Files whose chapter list is unfolded, by path
    property var openRows: ({})

    function toggleOpen(path) {
        const next = Object.assign({}, root.openRows)
        if (next[path])
            delete next[path]
        else
            next[path] = true
        root.openRows = next
    }

    // True while a text field needs the keyboard
    readonly property bool searching: searchInput.activeFocus || settingsOpen

    readonly property var kinds: [
        { id: "all", label: "All", icon: "list" },
        { id: "audio", label: "Audio", icon: "note" },
        { id: "video", label: "Video", icon: "video" }
    ]
    readonly property var groups: [
        { id: "none", label: "None" },
        { id: "source", label: "Source" },
        { id: "date", label: "Date" },
        { id: "artist", label: "Artist" },
        { id: "album", label: "Album" },
        { id: "genre", label: "Genre" },
        { id: "year", label: "Year" },
        { id: "format", label: "Format" }
    ]
    readonly property var sorts: [
        { id: "time", label: "Time" },
        { id: "name", label: "Name" },
        { id: "size", label: "Size" },
        { id: "length", label: "Length" }
    ]

    // Rescan when the page is created/opened, so files added or removed
    // outside the widget show up too. The page itself is now created on
    // demand by MediaCard.
    Component.onCompleted: MediaData.refreshLibrary()

    readonly property real totalSize: MediaData.libItems.reduce((n, i) => n + i.size, 0)

    // ---- header --------------------------------------------------------
    Item {
        id: head
        anchors { left: parent.left; right: parent.right; top: parent.top; margins: 16 }
        height: 36

        IconButton {
            id: backButton
            anchors { left: parent.left; verticalCenter: parent.verticalCenter }
            size: 32
            iconSize: 16
            tonal: true
            icon: "back"
            onClicked: root.back()
        }

        Column {
            anchors { left: backButton.right; leftMargin: 12; verticalCenter: parent.verticalCenter }
            spacing: 2

            Text {
                text: "Downloads"
                color: Theme.text
                font.family: Theme.font
                font.pixelSize: 15
                font.weight: Font.DemiBold
            }
            Text {
                text: MediaData.removeError !== "" ? MediaData.removeError : (MediaData.libraryCount === MediaData.libraryTotal
                        ? MediaData.libraryTotal + (MediaData.libraryTotal === 1 ? " file" : " files")
                        : MediaData.libraryCount + " of " + MediaData.libraryTotal)
                    + (root.totalSize > 0 ? "  \u00b7  " + MediaData.fmtSize(root.totalSize) : "")
                color: Theme.textMuted
                font.family: Theme.font
                font.pixelSize: 10
            }
        }

        Row {
            anchors { right: parent.right; verticalCenter: parent.verticalCenter }
            spacing: 6

            OpacityPinButton {
                size: 32
            }

            // Only shown while a saved file is playing
            IconButton {
                visible: MediaData.localPlaying
                size: 32
                iconSize: 14
                tonal: true
                icon: "stop"
                iconColor: Theme.holiday
                onClicked: MediaData.stopLocal()
            }
            IconButton {
                size: 32
                iconSize: 15
                tonal: true
                icon: "retry"
                onClicked: MediaData.refreshLibrary()
            }
            IconButton {
                size: 32
                iconSize: 15
                tonal: true
                icon: "folder"
                onClicked: MediaData.openFolder()
            }
            // Where downloads are saved
            IconButton {
                size: 32
                iconSize: 16
                tonal: true
                icon: "gear"
                onClicked: {
                    searchInput.focus = false
                    MediaData.dirError = ""
                    root.settingsOpen = true
                }
            }
        }
    }

    // ---- search and filters ----------------------------------------------
    Column {
        id: filters
        anchors { left: parent.left; right: parent.right; top: head.bottom; margins: 16 }
        anchors.topMargin: 14
        spacing: 8

        Item {
            width: parent.width
            height: 36

            Rectangle {
                anchors { left: parent.left; top: parent.top; bottom: parent.bottom; right: optionsButton.left; rightMargin: 8 }
                radius: 11
                color: Theme.surface
                border.width: 1
                border.color: searchInput.activeFocus ? Theme.accent : "transparent"

                Icon {
                    id: searchIcon
                    anchors { left: parent.left; leftMargin: 12; verticalCenter: parent.verticalCenter }
                    name: "search"
                    size: 14
                    strokeWidth: 2.2
                    color: Theme.textMuted
                }

                TextInput {
                    id: searchInput
                    anchors {
                        left: searchIcon.right; leftMargin: 8
                        right: clear.left; rightMargin: 6
                        verticalCenter: parent.verticalCenter
                    }
                    color: Theme.text
                    selectionColor: Theme.accent
                    clip: true
                    font.family: MediaData.fontFor(text)
                    font.pixelSize: 12
                    text: MediaData.libQuery
                    onTextChanged: MediaData.libQuery = text
                    Keys.onEscapePressed: {
                        text = ""
                        focus = false
                    }

                    Text {
                        visible: parent.text === ""
                        text: "Search downloads"
                        color: Theme.textMuted
                        font.family: Theme.font
                        font.pixelSize: 12
                    }
                }

                IconButton {
                    id: clear
                    anchors { right: parent.right; rightMargin: 6; verticalCenter: parent.verticalCenter }
                    visible: searchInput.text !== ""
                    size: 24
                    iconSize: 11
                    icon: "close"
                    iconColor: Theme.textMuted
                    onClicked: searchInput.text = ""
                }
            }

            IconButton {
                id: optionsButton
                anchors { right: parent.right; verticalCenter: parent.verticalCenter }
                size: 36
                iconSize: 16
                tonal: true
                icon: "sliders"
                iconColor: root.optionsOpen ? Theme.accent : Theme.text
                onClicked: root.optionsOpen = !root.optionsOpen
            }
        }

        Segmented {
            width: parent.width
            model: root.kinds
            current: MediaData.libKind
            onPicked: id => MediaData.setLibKind(id)
        }

        Column {
            visible: root.optionsOpen
            width: parent.width
            spacing: 8

            Text {
                text: "Group by"
                color: Theme.textMuted
                font.family: Theme.font
                font.pixelSize: 10
            }
            Flow {
                width: parent.width
                spacing: 6

                Repeater {
                    model: root.groups
                    delegate: Chip {
                        required property var modelData
                        label: modelData.label
                        selected: MediaData.libGroup === modelData.id
                        onClicked: MediaData.setLibGroup(modelData.id)
                    }
                }
            }

            Text {
                text: "Sort by"
                color: Theme.textMuted
                font.family: Theme.font
                font.pixelSize: 10
            }
            Row {
                spacing: 6

                Repeater {
                    model: root.sorts
                    delegate: Chip {
                        required property var modelData
                        label: modelData.label
                        selected: MediaData.libSort === modelData.id
                        onClicked: MediaData.setLibSort(modelData.id)
                    }
                }
                Chip {
                    icon: MediaData.libDesc ? "sortdown" : "sortup"
                    label: MediaData.libSort === "name"
                        ? (MediaData.libDesc ? "Z-A" : "A-Z")
                        : (MediaData.libDesc ? "High" : "Low")
                    onClicked: MediaData.toggleLibDesc()
                }
            }
        }

        // Unfinished downloads; scrolls when there are more than two
        ListView {
            id: jobList
            visible: count > 0
            width: parent.width
            height: Math.min(contentHeight, root.optionsOpen ? 70 : 148)
            clip: true
            spacing: 8
            boundsBehavior: Flickable.StopAtBounds
            model: MediaData.jobs
            delegate: JobRow {
                required property var modelData
                width: jobList.width
                job: modelData
            }
        }
    }

    // ---- list --------------------------------------------------------------
    ListView {
        id: list

        anchors {
            left: parent.left; right: parent.right
            top: filters.bottom; bottom: parent.bottom
            leftMargin: 8; rightMargin: 8; bottomMargin: 8
        }
        anchors.topMargin: 8
        clip: true
        model: MediaData.libraryRows

        property real keepY: -1
        onModelChanged: {
            if (keepY < 0)
                return
            const y = keepY
            keepY = -1
            Qt.callLater(() => {
                list.forceLayout()
                list.contentY = Math.max(list.originY,
                    Math.min(y, list.originY + list.contentHeight - list.height))
            })
        }
        boundsBehavior: Flickable.StopAtBounds
        spacing: 2

        delegate: Item {
            id: row

            required property var modelData

            readonly property bool isHeader: modelData.header === true
            readonly property var it: modelData.item || ({})
            readonly property bool current: MediaData.localItem !== null
                && MediaData.localItem.path === it.path
            readonly property var chapters: it.chapters || []
            readonly property int subCount: (it.subs || []).length
            readonly property bool open: !isHeader && chapters.length > 0
                && root.openRows[it.path] === true
            // The trash button was clicked once and waits for a second click
            property bool armed: false

            width: list.width
            height: isHeader ? 30 : 54 + (open ? chaptersColumn.height + 6 : 0)

            // Audio covers are embedded in their media file. Extract them to
            // the on-disk cache only for rows that the ListView creates.
            Component.onCompleted: {
                if (!row.isHeader && !row.it.thumb)
                    MediaData.requestCover(row.it.path)
            }

            // Group header
            Item {
                visible: row.isHeader
                anchors.fill: parent

                Text {
                    anchors { left: parent.left; leftMargin: 8; bottom: parent.bottom; bottomMargin: 4 }
                    text: row.isHeader ? row.modelData.label : ""
                    color: Theme.textMuted
                    font.family: MediaData.fontFor(text)
                    font.pixelSize: 11
                    font.weight: Font.DemiBold
                }
                Text {
                    anchors { right: parent.right; rightMargin: 8; bottom: parent.bottom; bottomMargin: 4 }
                    text: row.isHeader ? String(row.modelData.count) : ""
                    color: Theme.textMuted
                    opacity: 0.7
                    font.family: Theme.font
                    font.pixelSize: 11
                }
            }

            // File
            Rectangle {
                id: fileRow
                visible: !row.isHeader
                anchors { left: parent.left; right: parent.right; top: parent.top }
                height: 54
                radius: 12
                color: row.current ? "#240A84FF" : rowHover.hovered ? Theme.surface : "transparent"

                HoverHandler {
                    id: rowHover
                    onHoveredChanged: if (!hovered) row.armed = false
                }

                Behavior on color { ColorAnimation { duration: 100 } }

                // The thumbnail saved with the file (wide for a video), or an icon
                ClippingRectangle {
                    id: badge
                    anchors { left: parent.left; leftMargin: 8; verticalCenter: parent.verticalCenter }
                    width: row.it.thumb && row.it.kind === "video" ? 64 : 36
                    height: 36
                    radius: 10
                    color: row.current ? Theme.accent : Theme.surface

                    Image {
                        id: thumb
                        anchors.fill: parent
                        source: row.it.thumb ? MediaData.fileUrl(row.it.thumb) : ""
                        sourceSize: Qt.size(128, 72)
                        fillMode: Image.PreserveAspectCrop
                        asynchronous: true
                        opacity: status === Image.Ready ? 1 : 0
                    }

                    // Dims the picture under the icon
                    Rectangle {
                        anchors.fill: parent
                        color: "#73000000"
                        visible: thumb.status === Image.Ready && (tap.containsMouse || row.current)
                    }

                    Icon {
                        anchors.centerIn: parent
                        visible: thumb.status !== Image.Ready || tap.containsMouse || row.current
                        name: tap.containsMouse ? "play" : (row.it.kind === "video" ? "video" : "note")
                        size: 15
                        color: tap.containsMouse || row.current ? Theme.text : Theme.textMuted
                    }
                }

                Column {
                    anchors {
                        left: badge.right; leftMargin: 12
                        right: meta.left; rightMargin: 8
                        verticalCenter: parent.verticalCenter
                    }
                    spacing: 2

                    Text {
                        width: parent.width
                        text: row.it.title || ""
                        color: Theme.text
                        elide: Text.ElideRight
                        font.family: MediaData.fontFor(text)
                        font.pixelSize: 13
                    }
                    Text {
                        width: parent.width
                        text: [row.it.artist, row.it.album, row.it.source,
                               row.it.duration > 0 ? MediaData.fmtTime(row.it.duration) : "",
                               row.chapters.length > 0 ? row.chapters.length
                                   + (row.chapters.length === 1 ? " chapter" : " chapters") : "",
                               row.subCount > 0 ? "CC" : ""]
                            .filter(x => x).join("  \u00b7  ")
                        color: Theme.textMuted
                        elide: Text.ElideRight
                        font.family: MediaData.fontFor(text)
                        font.pixelSize: 11
                    }
                }

                Column {
                    id: meta
                    width: 86
                    // Makes way for the remove button
                    opacity: rowHover.hovered ? 0 : 1
                    anchors { right: parent.right; rightMargin: 8; verticalCenter: parent.verticalCenter }
                    spacing: 2

                    Text {
                        width: parent.width
                        horizontalAlignment: Text.AlignRight
                        text: row.it.time
                            ? Qt.formatDateTime(new Date(row.it.time),
                                MediaData.libGroup === "date" ? "HH:mm" : "d MMM, HH:mm")
                            : ""
                        color: Theme.text
                        opacity: 0.8
                        font.family: Theme.font
                        font.pixelSize: 11
                    }
                    Text {
                        width: parent.width
                        horizontalAlignment: Text.AlignRight
                        text: row.it.ext ? row.it.ext + "  \u00b7  " + MediaData.fmtSize(row.it.size) : ""
                        color: Theme.textMuted
                        font.family: Theme.font
                        font.pixelSize: 11
                    }
                }

                MouseArea {
                    id: tap
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: {
                        // Already loaded: just go back to it
                        if (!row.current)
                            MediaData.playLibraryItem(row.it)
                        root.played()
                    }
                }

                // Remove: one click to arm, a second one to confirm.
                // Declared after the row's click area so it sits on top.
                Rectangle {
                    id: trashButton
                    anchors { right: parent.right; rightMargin: 10; verticalCenter: parent.verticalCenter }
                    visible: rowHover.hovered
                    width: row.armed ? 82 : 32
                    height: 32
                    radius: 10
                    color: row.armed ? Theme.holiday
                        : trashArea.containsMouse ? Theme.surfaceHover : Theme.surface

                    Row {
                        anchors.centerIn: parent
                        spacing: 6

                        Icon {
                            anchors.verticalCenter: parent.verticalCenter
                            name: "trash"
                            size: 15
                            color: row.armed ? "#FFFFFF" : Theme.textMuted
                        }
                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            visible: row.armed
                            text: "Remove"
                            color: "#FFFFFF"
                            font.family: Theme.font
                            font.pixelSize: 11
                        }
                    }

                    MouseArea {
                        id: trashArea
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            if (!row.armed) {
                                row.armed = true
                                return
                            }
                            // The list is rebuilt: stay at the same place
                            list.keepY = list.contentY
                            MediaData.removeLibraryItem(row.it)
                        }
                    }
                }

                // Show or hide the chapters of this file
                Rectangle {
                    visible: rowHover.hovered && !row.armed && row.chapters.length > 0
                    anchors { right: trashButton.left; rightMargin: 6; verticalCenter: parent.verticalCenter }
                    width: pillRow.implicitWidth + 18
                    height: 32
                    radius: 10
                    color: row.open ? "#330A84FF" : pillArea.containsMouse ? Theme.surfaceHover : Theme.surface

                    Row {
                        id: pillRow
                        anchors.centerIn: parent
                        spacing: 5

                        Icon {
                            anchors.verticalCenter: parent.verticalCenter
                            name: "list"
                            size: 14
                            color: row.open ? Theme.accent : Theme.textMuted
                        }
                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            text: row.chapters.length
                            color: row.open ? Theme.text : Theme.textMuted
                            font.family: Theme.font
                            font.pixelSize: 11
                        }
                    }

                    MouseArea {
                        id: pillArea
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: root.toggleOpen(row.it.path)
                    }
                }
            }

            // The chapters, unfolded under the file. Click one to play from there.
            Column {
                id: chaptersColumn
                visible: row.open
                anchors {
                    left: parent.left; right: parent.right; top: fileRow.bottom
                    topMargin: 2; leftMargin: 56; rightMargin: 8
                }
                spacing: 1

                Repeater {
                    model: row.open ? row.chapters : []

                    delegate: Item {
                        id: ch

                        required property var modelData
                        required property int index

                        readonly property bool now: row.current && MediaData.chapterIndex === index

                        width: chaptersColumn.width
                        height: 26

                        Rectangle {
                            anchors.fill: parent
                            radius: 8
                            color: ch.now ? "#240A84FF" : chTap.containsMouse ? Theme.surface : "transparent"
                        }

                        Text {
                            id: chTime
                            anchors { left: parent.left; leftMargin: 8; verticalCenter: parent.verticalCenter }
                            width: 50
                            text: MediaData.fmtTime(ch.modelData.start)
                            color: ch.now ? Theme.accent : Theme.textMuted
                            font.family: Theme.font
                            font.pixelSize: 11
                        }
                        Text {
                            anchors {
                                left: chTime.right; leftMargin: 6
                                right: parent.right; rightMargin: 8
                                verticalCenter: parent.verticalCenter
                            }
                            text: ch.modelData.title
                            color: ch.now || chTap.containsMouse ? Theme.text : "#D9FFFFFF"
                            elide: Text.ElideRight
                            font.family: MediaData.fontFor(text)
                            font.pixelSize: 12
                        }

                        MouseArea {
                            id: chTap
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                if (row.current)
                                    MediaData.seekTo(ch.modelData.start)
                                else
                                    MediaData.playLibraryItem(row.it, ch.modelData.start)
                                root.played()
                            }
                        }
                    }
                }
            }
        }
    }

    // Nothing to show
    Column {
        anchors { horizontalCenter: parent.horizontalCenter; verticalCenter: list.verticalCenter }
        spacing: 10
        visible: MediaData.libraryCount === 0 && list.height > 60

        Icon {
            anchors.horizontalCenter: parent.horizontalCenter
            name: MediaData.libraryTotal === 0 ? "download" : "search"
            size: 26
            color: Theme.textMuted
            opacity: 0.8
        }
        Text {
            anchors.horizontalCenter: parent.horizontalCenter
            text: MediaData.libraryTotal === 0 ? "No downloads yet" : "Nothing matches"
            color: Theme.textMuted
            font.family: Theme.font
            font.pixelSize: 12
        }
    }

    // ---- download folder -----------------------------------------------
    Loader {
        anchors.fill: parent
        anchors.margins: 1
        active: root.settingsOpen
        sourceComponent: DownloadSettings {
            onClosed: root.settingsOpen = false
        }
    }
}
