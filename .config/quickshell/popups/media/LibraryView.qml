import QtQuick
import Quickshell.Widgets
import "../../common"

// The download library: every audio and video file you saved, filtered,
// grouped and sorted by what you pick. Click a file to play it; the files
// with the same custom tag become the play queue; untagged files play alone.
Item {
    id: root

    signal back()
    // A file was clicked: the card goes back to the player
    signal played()
    // In queue-selection mode, return all selected library items together.
    signal addToQueue(var items)

    // Reuse the download library as a multi-select queue picker.
    property bool queueSelectMode: false
    property var selectedPaths: []

    // Only files absent from the queue can be selected. The current track,
    // playback history and all upcoming entries are unavailable in this picker.
    readonly property int selectedCount: selectedPaths.filter(path =>
        root.isSelectableForQueue(path)).length

    function queuePosition(path) {
        return MediaData.queue.findIndex(item => item.path === path)
    }

    function isAlreadyQueued(path) {
        return queuePosition(path) > MediaData.queueIndex
    }

    function isUnavailableForQueue(path) {
        const index = queuePosition(path)
        return index >= 0 && index <= MediaData.queueIndex
    }

    function isSelectableForQueue(path) {
        return !!path
            && !root.isUnavailableForQueue(path)
            && !root.isAlreadyQueued(path)
    }

    function toggleSelected(path) {
        if (!root.queueSelectMode || !root.isSelectableForQueue(path))
            return
        const next = root.selectedPaths.slice()
        const index = next.indexOf(path)
        if (index >= 0)
            next.splice(index, 1)
        else
            next.push(path)
        root.selectedPaths = next
    }

    function selectedItemsForQueue() {
        const selected = []
        root.selectedPaths.forEach(path => {
            const item = MediaData.libItems.find(it => it.path === path)
            if (item && root.isSelectableForQueue(path))
                selected.push(item)
        })
        return selected
    }

    onQueueSelectModeChanged: {
        if (!queueSelectMode)
            selectedPaths = []
    }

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

    function createTag() {
        if (MediaData.createLibraryTag(tagInput.text))
            tagInput.text = ""
    }

    // True while a text field needs the keyboard
    readonly property bool searching: searchInput.activeFocus
        || (!queueSelectMode && tagInput.activeFocus) || settingsOpen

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
            anchors {
                left: backButton.right; leftMargin: 12
                right: headerActions.left; rightMargin: 8
                verticalCenter: parent.verticalCenter
            }
            spacing: 2

            Text {
                text: root.queueSelectMode ? "Add to queue" : "Downloads"
                color: Theme.text
                font.family: Theme.font
                font.pixelSize: 15 * Theme.fontScale
                font.weight: Font.DemiBold
            }
            Text {
                text: root.queueSelectMode
                    ? root.selectedCount + " selected  \u00b7  tap files to choose"
                    : MediaData.removeError !== "" ? MediaData.removeError : (MediaData.libraryCount === MediaData.libraryTotal
                        ? MediaData.libraryTotal + (MediaData.libraryTotal === 1 ? " file" : " files")
                        : MediaData.libraryCount + " of " + MediaData.libraryTotal)
                    + (root.totalSize > 0 ? "  \u00b7  " + MediaData.fmtSize(root.totalSize) : "")
                color: Theme.textMuted
                font.family: Theme.font
                font.pixelSize: 10 * Theme.fontScale
            }
        }

        Row {
            id: headerActions
            anchors { right: parent.right; verticalCenter: parent.verticalCenter }
            spacing: 6
            visible: !root.queueSelectMode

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

        Button {
            visible: root.queueSelectMode
            anchors { right: parent.right; verticalCenter: parent.verticalCenter }
            width: implicitWidth
            height: 32
            label: "Add " + root.selectedCount
            icon: "plus"
            kind: "primary"
            enabled: root.selectedCount > 0
            onClicked: {
                const items = root.selectedItemsForQueue()
                if (items.length > 0)
                    root.addToQueue(items)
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
                    font.pixelSize: 12 * Theme.fontScale
                    text: MediaData.libQuery
                    onTextChanged: MediaData.libQuery = text
                    Keys.onEscapePressed: {
                        text = ""
                        focus = false
                    }

                    Text {
                        visible: parent.text === ""
                        text: root.queueSelectMode ? "Search media to add" : "Search downloads"
                        color: Theme.textMuted
                        font.family: Theme.font
                        font.pixelSize: 12 * Theme.fontScale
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

        // Each custom tag is a playlist: choose one to show and play only the
        // files carrying that tag. The horizontal strip stays compact as tags grow.
        Column {
            width: parent.width
            spacing: 4
            visible: MediaData.customTags.length > 0

            Text {
                text: "Playlists"
                color: Theme.textMuted
                font.family: Theme.font
                font.pixelSize: 10 * Theme.fontScale
                font.weight: Font.DemiBold
            }

            Flickable {
                width: parent.width
                height: 30
                clip: true
                contentWidth: playlistRow.implicitWidth
                contentHeight: height
                interactive: contentWidth > width
                boundsBehavior: Flickable.StopAtBounds

                Row {
                    id: playlistRow
                    height: parent.height
                    spacing: 6

                    Chip {
                        label: "All downloads"
                        icon: "list"
                        selected: MediaData.libTagFilters.length === 0
                        onClicked: MediaData.clearLibTagFilters()
                    }

                    Repeater {
                        model: MediaData.customTags
                        delegate: Chip {
                            required property var modelData
                            label: modelData
                            icon: "tag"
                            selected: MediaData.libTagFilters.length === 1
                                && MediaData.libTagFilters[0] === modelData
                            onClicked: MediaData.selectLibraryPlaylist(modelData)
                        }
                    }
                }
            }
        }

        Column {
            visible: root.optionsOpen
            width: parent.width
            spacing: 8

            Text {
                text: "Group by"
                color: Theme.textMuted
                font.family: Theme.font
                font.pixelSize: 10 * Theme.fontScale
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
                width: parent.width
                text: "Each tag above is a playlist. Create and assign tags here or from the download popup."
                color: Theme.textMuted
                font.family: Theme.font
                font.pixelSize: 10 * Theme.fontScale
                wrapMode: Text.Wrap
            }

            Row {
                width: parent.width
                spacing: 8

                Rectangle {
                    width: parent.width - createTagButton.width - 8
                    height: 34
                    radius: 10
                    color: Theme.surface

                    TextInput {
                        id: tagInput
                        anchors { fill: parent; leftMargin: 10; rightMargin: 10 }
                        verticalAlignment: TextInput.AlignVCenter
                        color: Theme.text
                        selectionColor: Theme.accent
                        selectedTextColor: "#FFFFFF"
                        font.family: Theme.font
                        font.pixelSize: 12 * Theme.fontScale
                        maximumLength: 32
                        clip: true
                        Keys.onReturnPressed: root.createTag()
                        Keys.onEnterPressed: root.createTag()

                        Text {
                            anchors.fill: parent
                            verticalAlignment: Text.AlignVCenter
                            text: "Create a playlist tag"
                            color: Theme.textMuted
                            font.family: Theme.font
                            font.pixelSize: 12 * Theme.fontScale
                            visible: tagInput.text === "" && !tagInput.activeFocus
                        }
                    }
                }

                Button {
                    id: createTagButton
                    icon: "plus"
                    label: "Create"
                    kind: "tonal"
                    enabled: tagInput.text.trim() !== ""
                    onClicked: root.createTag()
                }
            }

            Text {
                text: "Sort by"
                color: Theme.textMuted
                font.family: Theme.font
                font.pixelSize: 10 * Theme.fontScale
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
            readonly property bool selectedForQueue: root.queueSelectMode
                && root.selectedPaths.indexOf(it.path) >= 0
                && root.isSelectableForQueue(it.path)
            readonly property bool alreadyQueued: root.queueSelectMode && root.isAlreadyQueued(it.path)
            readonly property bool inPlaylist: root.queueSelectMode && root.queuePosition(it.path) >= 0
            readonly property var chapters: it.chapters || []
            readonly property int subCount: (it.subs || []).length
            readonly property bool open: !isHeader && chapters.length > 0
                && root.openRows[it.path] === true
            property bool tagsOpen: false
            // The trash button was clicked once and waits for a second click
            property bool armed: false

            width: list.width
            height: isHeader ? 30 : 54
                + (tagsOpen ? tagsEditor.implicitHeight + 4 : 0)
                + (open ? chaptersColumn.height + 6 : 0)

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
                    font.pixelSize: 11 * Theme.fontScale
                    font.weight: Font.DemiBold
                }
                Text {
                    anchors { right: parent.right; rightMargin: 8; bottom: parent.bottom; bottomMargin: 4 }
                    text: row.isHeader ? String(row.modelData.count) : ""
                    color: Theme.textMuted
                    opacity: 0.7
                    font.family: Theme.font
                    font.pixelSize: 11 * Theme.fontScale
                }
            }

            // File
            Rectangle {
                id: fileRow
                visible: !row.isHeader
                anchors { left: parent.left; right: parent.right; top: parent.top }
                height: 54
                radius: 12
                // Queue selection is indicated by the standalone checkmark;
                // do not add a filled row or a white badge behind it.
                color: row.current ? "#240A84FF"
                    : row.inPlaylist ? Theme.surface
                    : rowHover.hovered ? Theme.surface : "transparent"
                border.width: row.inPlaylist ? 1 : 0
                border.color: Theme.border
                // Items already in playback history or Up Next are visibly
                // disabled in the add picker and cannot be selected again.
                opacity: row.inPlaylist ? 0.52 : 1

                HoverHandler {
                    id: rowHover
                    cursorShape: !root.queueSelectMode || root.isSelectableForQueue(row.it.path)
                        ? Qt.PointingHandCursor : Qt.ArrowCursor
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
                        right: root.queueSelectMode ? queueState.left : meta.left
                        rightMargin: 8
                        verticalCenter: parent.verticalCenter
                    }
                    spacing: 2

                    Text {
                        width: parent.width
                        text: row.it.title || ""
                        color: Theme.text
                        elide: Text.ElideRight
                        font.family: MediaData.fontFor(text)
                        font.pixelSize: 13 * Theme.fontScale
                    }
                    Text {
                        width: parent.width
                        text: [row.it.artist, row.it.album, row.it.source,
                               row.it.duration > 0 ? MediaData.fmtTime(row.it.duration) : "",
                               row.chapters.length > 0 ? row.chapters.length
                                   + (row.chapters.length === 1 ? " chapter" : " chapters") : "",
                               row.subCount > 0 ? "CC" : "",
                               (row.it.customTags || []).map(t => "#" + t).join(" ")]
                            .filter(x => x).join("  \u00b7  ")
                        color: Theme.textMuted
                        elide: Text.ElideRight
                        font.family: MediaData.fontFor(text)
                        font.pixelSize: 11 * Theme.fontScale
                    }
                }

                Column {
                    id: meta
                    width: 86
                    visible: !root.queueSelectMode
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
                        font.pixelSize: 11 * Theme.fontScale
                    }
                    Text {
                        width: parent.width
                        horizontalAlignment: Text.AlignRight
                        text: row.it.ext ? row.it.ext + "  \u00b7  " + MediaData.fmtSize(row.it.size) : ""
                        color: Theme.textMuted
                        font.family: Theme.font
                        font.pixelSize: 11 * Theme.fontScale
                    }
                }

                // Normal library playback uses a MouseArea. In queue-select
                // mode it is disabled and a TapHandler is used instead: the
                // handler cooperates with ListView/Flickable scrolling and is
                // not blocked by the trailing selection indicator.
                MouseArea {
                    id: tap
                    anchors.fill: parent
                    enabled: !root.queueSelectMode
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: {
                        // Already loaded: just go back to it
                        if (!row.current)
                            MediaData.playLibraryItem(row.it)
                        root.played()
                    }
                }

                TapHandler {
                    id: queueSelectTap
                    enabled: root.queueSelectMode && root.isSelectableForQueue(row.it.path)
                    acceptedButtons: Qt.LeftButton
                    // Passive grab: a real drag still belongs to the ListView,
                    // while a stationary left click toggles this item.
                    gesturePolicy: TapHandler.DragThreshold
                    onTapped: root.toggleSelected(row.it.path)
                }

                // The checkmark appears only for an explicit selection made
                // in this picker. Files already in the queue show a muted
                // status label and cannot be selected again.
                Item {
                    id: queueState
                    visible: root.queueSelectMode
                    width: row.current ? 76
                        : root.isUnavailableForQueue(row.it.path) ? 44
                        : row.alreadyQueued && !row.selectedForQueue ? 54 : 18
                    height: 24
                    anchors { right: parent.right; rightMargin: 12; verticalCenter: parent.verticalCenter }

                    Icon {
                        anchors.centerIn: parent
                        visible: row.selectedForQueue
                        name: "check"
                        size: 18
                        color: Theme.text
                    }

                    Text {
                        anchors.fill: parent
                        visible: row.alreadyQueued && !row.selectedForQueue
                        text: "In playlist"
                        color: Theme.textMuted
                        horizontalAlignment: Text.AlignRight
                        verticalAlignment: Text.AlignVCenter
                        font.family: Theme.font
                        font.pixelSize: 10 * Theme.fontScale
                    }

                    Text {
                        anchors.fill: parent
                        visible: root.isUnavailableForQueue(row.it.path) && !row.current
                        text: "Played"
                        color: Theme.textMuted
                        horizontalAlignment: Text.AlignRight
                        verticalAlignment: Text.AlignVCenter
                        font.family: Theme.font
                        font.pixelSize: 10 * Theme.fontScale
                    }

                    Text {
                        anchors.fill: parent
                        visible: row.current
                        text: "Now playing"
                        color: Theme.textMuted
                        horizontalAlignment: Text.AlignRight
                        verticalAlignment: Text.AlignVCenter
                        font.family: Theme.font
                        font.pixelSize: 10 * Theme.fontScale
                    }
                }

                // Remove: one click to arm, a second one to confirm.
                // Declared after the row's click area so it sits on top.
                Rectangle {
                    id: trashButton
                    anchors { right: parent.right; rightMargin: 10; verticalCenter: parent.verticalCenter }
                    visible: rowHover.hovered && !root.queueSelectMode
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
                            font.pixelSize: 11 * Theme.fontScale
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

                // Open the multi-tag editor for this one downloaded file.
                IconButton {
                    id: tagButton
                    visible: rowHover.hovered && !row.armed && !root.queueSelectMode
                    anchors { right: trashButton.left; rightMargin: 6; verticalCenter: parent.verticalCenter }
                    size: 32
                    iconSize: 15
                    tonal: true
                    icon: "tag"
                    iconColor: row.tagsOpen ? Theme.accent : Theme.textMuted
                    onClicked: row.tagsOpen = !row.tagsOpen
                }

                // Show or hide the chapters of this file
                Rectangle {
                    visible: rowHover.hovered && !row.armed && !root.queueSelectMode && row.chapters.length > 0
                    anchors { right: tagButton.left; rightMargin: 6; verticalCenter: parent.verticalCenter }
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
                            font.pixelSize: 11 * Theme.fontScale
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

            // Assign any number of app-owned tags to this downloaded file.
            Column {
                id: tagsEditor
                visible: row.tagsOpen && !root.queueSelectMode
                anchors {
                    left: parent.left; right: parent.right; top: fileRow.bottom
                    topMargin: 5; leftMargin: 56; rightMargin: 8
                }
                spacing: 5
                height: implicitHeight

                Text {
                    text: "Tags for this download"
                    color: Theme.textMuted
                    font.family: Theme.font
                    font.pixelSize: 10 * Theme.fontScale
                }

                Flow {
                    width: parent.width
                    spacing: 5

                    Repeater {
                        model: MediaData.customTags
                        delegate: Chip {
                            required property var modelData
                            label: modelData
                            selected: MediaData.fileHasTag(row.it.path, modelData)
                            onClicked: MediaData.toggleFileTag(row.it.path, modelData)
                        }
                    }
                }

                Text {
                    visible: MediaData.customTags.length === 0
                    text: "Create tags in Filters to assign them here."
                    color: Theme.textMuted
                    font.family: Theme.font
                    font.pixelSize: 11 * Theme.fontScale
                }
            }

            // The chapters, unfolded under the file. Click one to play from there.
            Column {
                id: chaptersColumn
                visible: row.open
                anchors {
                    left: parent.left; right: parent.right
                    top: row.tagsOpen ? tagsEditor.bottom : fileRow.bottom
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
                            font.pixelSize: 11 * Theme.fontScale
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
                            font.pixelSize: 12 * Theme.fontScale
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
            font.pixelSize: 12 * Theme.fontScale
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
