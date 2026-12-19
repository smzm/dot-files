import QtQuick
import "../../common"

// Persistent local-playback playlist. Every item stays in the same list as
// queueIndex advances: played tracks are muted, the current track is
// highlighted, and upcoming tracks can be removed or reordered.
Item {
    id: root

    signal back()
    signal playRequested()
    signal addRequested()

    property bool dragging: false
    property string dragSourcePath: ""
    property string dragTargetPath: ""
    property bool dragInsertAfter: false
    property string dragPreviewTitle: ""
    property real dragPreviewX: 12
    property real dragPreviewY: 12

    function updateDragPointer(handle, point) {
        const listPoint = handle.mapToItem(queueList, point.x, point.y)
        // ListView.indexAt() uses content coordinates, not viewport-local
        // coordinates. Include the current scroll offset for scrolled lists.
        const contentX = listPoint.x + queueList.contentX
        const contentY = listPoint.y + queueList.contentY
        const targetIndex = queueList.indexAt(contentX, contentY)
        const target = targetIndex > MediaData.queueIndex
            ? MediaData.queue[targetIndex] : null
        root.dragTargetPath = target ? target.path : ""

        const targetRow = targetIndex > MediaData.queueIndex
            ? queueList.itemAtIndex(targetIndex) : null
        const targetMiddle = targetRow
            ? targetRow.mapToItem(queueList, 0, targetRow.height / 2).y + queueList.contentY
            : contentY
        root.dragInsertAfter = targetRow !== null && contentY > targetMiddle

        const previewPoint = handle.mapToItem(root, point.x, point.y)
        root.dragPreviewX = Math.max(8, Math.min(root.width - dragPreview.width - 8, previewPoint.x + 12))
        root.dragPreviewY = Math.max(8, Math.min(root.height - dragPreview.height - 8, previewPoint.y + 12))
    }

    function playQueued(path) {
        MediaData.playQueuedPath(path)
        root.playRequested()
    }

    // Keep numbering understated: plain text, no badge, fill, or border.
    function queueNumber(value) {
        return String(value)
    }

    function keepCurrentVisible() {
        const index = MediaData.queueIndex
        if (index < 0 || index >= MediaData.queue.length)
            return
        Qt.callLater(() => {
            if (index === MediaData.queueIndex && queueList.count > index)
                queueList.positionViewAtIndex(index, ListView.Contain)
        })
    }

    Connections {
        target: MediaData
        function onLocalItemChanged() {
            MediaData.requestCoverForItem(MediaData.localItem)
        }
        function onQueueIndexChanged() {
            root.keepCurrentVisible()
        }
    }

    Column {
        anchors.fill: parent
        anchors.margins: 16
        spacing: 8

        Item {
            id: header
            width: parent.width
            height: 38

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
                    right: addMediaButton.left; rightMargin: 8
                    verticalCenter: parent.verticalCenter
                }
                spacing: 2

                Text {
                    text: "Playback queue"
                    color: Theme.text
                    font.family: Theme.font
                    font.pixelSize: 15 * Theme.fontScale
                    font.weight: Font.DemiBold
                }
                Text {
                    text: MediaData.queue.length === 0 ? "No tracks"
                        : (MediaData.queueFinished
                            ? "Finished · " + MediaData.queue.length + " tracks"
                            : "Track " + Math.max(1, MediaData.queueIndex + 1)
                                + " of " + MediaData.queue.length)
                    color: Theme.textMuted
                    font.family: Theme.font
                    font.pixelSize: 10 * Theme.fontScale
                }
            }

            Button {
                id: addMediaButton
                anchors { right: parent.right; verticalCenter: parent.verticalCenter }
                width: implicitWidth
                height: 32
                label: "Add media"
                icon: "plus"
                kind: "tonal"
                onClicked: root.addRequested()
            }
        }

        Item {
            id: listArea
            width: parent.width
            height: Math.max(70, parent.height - header.height - parent.spacing)

            ListView {
                id: queueList
                anchors.fill: parent
                clip: true
                spacing: 6
                model: MediaData.queue
                boundsBehavior: Flickable.StopAtBounds
                interactive: contentHeight > height && !root.dragging
                reuseItems: true

                Component.onCompleted: root.keepCurrentVisible()

                move: Transition {
                    NumberAnimation { properties: "y"; duration: 150; easing.type: Easing.OutCubic }
                }

                delegate: Rectangle {
                    id: queueRow
                    required property int index
                    required property var modelData

                    readonly property bool isPast: index < MediaData.queueIndex
                    readonly property bool isCurrent: index === MediaData.queueIndex
                    readonly property bool isUpcoming: index > MediaData.queueIndex
                    readonly property string mediaPath: modelData && modelData.path ? modelData.path : ""

                    width: ListView.view.width
                    height: 68
                    radius: 10
                    color: root.dragging && root.dragTargetPath === queueRow.mediaPath
                        ? Theme.surfaceHover : (queueRow.isCurrent ? Theme.surfaceHover : Theme.surface)
                    border.width: queueRow.isCurrent
                        || (root.dragging && root.dragTargetPath === queueRow.mediaPath) ? 1 : 0
                    border.color: queueRow.isCurrent ? Theme.accent : Theme.border
                    opacity: root.dragging && root.dragSourcePath === queueRow.mediaPath
                        ? 0.58 : (queueRow.isPast ? 0.58 : 1)

                    // Clicking any played or upcoming card changes the current
                    // position without removing any other playlist entry.
                    // Reserve the trailing controls only for upcoming rows.
                    MouseArea {
                        anchors {
                            left: parent.left
                            top: parent.top
                            bottom: parent.bottom
                            right: parent.right
                            rightMargin: queueRow.isUpcoming ? 72 : 0
                        }
                        acceptedButtons: Qt.LeftButton
                        cursorShape: queueRow.isCurrent ? Qt.ArrowCursor : Qt.PointingHandCursor
                        onClicked: {
                            if (!queueRow.isCurrent || MediaData.queueFinished)
                                root.playQueued(queueRow.mediaPath)
                        }
                    }

                    Component.onCompleted: MediaData.requestCoverForItem(queueRow.modelData)
                    onModelDataChanged: MediaData.requestCoverForItem(queueRow.modelData)

                    Row {
                        anchors {
                            fill: parent
                            leftMargin: 10
                            rightMargin: queueRow.isUpcoming ? 8 : 10
                        }
                        spacing: 8

                        Rectangle {
                            width: 44
                            height: 44
                            radius: 8
                            anchors.verticalCenter: parent.verticalCenter
                            color: Theme.bg
                            clip: true

                            Image {
                                id: rowCover
                                anchors.fill: parent
                                source: MediaData.coverSourceForItem(queueRow.modelData)
                                sourceSize: Qt.size(100, 100)
                                fillMode: Image.PreserveAspectCrop
                                asynchronous: true
                                cache: false
                            }
                            Icon {
                                anchors.centerIn: parent
                                visible: rowCover.status !== Image.Ready
                                name: queueRow.modelData.kind === "video" ? "video" : "note"
                                size: 18
                                color: queueRow.isCurrent ? Theme.accent : Theme.textMuted
                            }
                        }

                        Column {
                            width: Math.max(1, parent.width - 44
                                - (queueRow.isUpcoming ? 48 + parent.spacing * 3 : parent.spacing))
                            anchors.verticalCenter: parent.verticalCenter
                            spacing: 4

                            Row {
                                width: parent.width
                                spacing: 6

                                Text {
                                    id: queueIndexLabel
                                    width: implicitWidth
                                    text: root.queueNumber(queueRow.index + 1)
                                    color: queueRow.isCurrent ? Theme.accent : Theme.textMuted
                                    font.family: Theme.font
                                    font.pixelSize: 10 * Theme.fontScale
                                    font.weight: queueRow.isCurrent ? Font.DemiBold : Font.Normal
                                    verticalAlignment: Text.AlignVCenter
                                }

                                Text {
                                    width: Math.max(1, parent.width - queueIndexLabel.width - parent.spacing)
                                    text: queueRow.modelData.title || "Unknown title"
                                    color: queueRow.isPast ? Theme.textMuted : Theme.text
                                    elide: Text.ElideRight
                                    font.family: MediaData.fontFor(text)
                                    font.pixelSize: 11 * Theme.fontScale
                                    font.weight: queueRow.isCurrent ? Font.DemiBold : Font.Medium
                                    verticalAlignment: Text.AlignVCenter
                                }
                            }

                            Text {
                                width: parent.width
                                text: queueRow.isCurrent && MediaData.queueFinished
                                    ? "Finished"
                                    : (queueRow.modelData.artist
                                        || (queueRow.modelData.kind === "video" ? "Video" : "Unknown artist"))
                                color: Theme.textMuted
                                elide: Text.ElideRight
                                font.family: MediaData.fontFor(text)
                                font.pixelSize: 9 * Theme.fontScale
                            }
                        }

                        IconButton {
                            visible: queueRow.isUpcoming
                            opacity: 1
                            enabled: true
                            anchors.verticalCenter: parent.verticalCenter
                            size: 26
                            iconSize: 14
                            icon: "close"
                            iconColor: Theme.textMuted
                            onClicked: MediaData.removeQueueItemByPath(queueRow.mediaPath)
                        }

                        Item {
                            id: dragHandle
                            visible: queueRow.isUpcoming
                            width: 22
                            height: 38
                            anchors.verticalCenter: parent.verticalCenter

                            Icon {
                                anchors.centerIn: parent
                                name: "list"
                                size: 16
                                color: dragHover.hovered ? Theme.accent : Theme.textMuted
                            }
                            HoverHandler {
                                id: dragHover
                                cursorShape: handler.active ? Qt.ClosedHandCursor : Qt.OpenHandCursor
                            }
                            DragHandler {
                                id: handler
                                target: null
                                onActiveChanged: {
                                    if (active) {
                                        root.dragging = true
                                        root.dragSourcePath = queueRow.mediaPath
                                        root.dragTargetPath = queueRow.mediaPath
                                        root.dragInsertAfter = false
                                        root.dragPreviewTitle = queueRow.modelData.title || "Unknown title"
                                        root.updateDragPointer(dragHandle, centroid.position)
                                    } else {
                                        const sourcePath = root.dragSourcePath
                                        const targetPath = root.dragTargetPath
                                        const insertAfter = root.dragInsertAfter
                                        Qt.callLater(() => {
                                            if (sourcePath !== "" && targetPath !== "" && sourcePath !== targetPath)
                                                MediaData.moveQueueItemByPath(sourcePath, targetPath, insertAfter)
                                            root.dragging = false
                                            root.dragSourcePath = ""
                                            root.dragTargetPath = ""
                                            root.dragInsertAfter = false
                                            root.dragPreviewTitle = ""
                                        })
                                    }
                                }
                                onCentroidChanged: {
                                    if (active)
                                        root.updateDragPointer(dragHandle, centroid.position)
                                }
                            }
                        }
                    }
                }
            }

            Column {
                anchors.centerIn: parent
                spacing: 8
                visible: MediaData.queue.length === 0
                Icon {
                    anchors.horizontalCenter: parent.horizontalCenter
                    name: "playlist"
                    size: 28
                    color: Theme.textMuted
                }
                Text {
                    anchors.horizontalCenter: parent.horizontalCenter
                    text: "No tracks in playlist"
                    color: Theme.textMuted
                    font.family: Theme.font
                    font.pixelSize: 12 * Theme.fontScale
                }
            }
        }
    }

    // Lightweight drag feedback follows the pointer without moving the
    // ListView delegate itself. The target row is highlighted; on release the
    // queue array is reordered once, avoiding intermediate playback changes.
    Rectangle {
        id: dragPreview
        visible: root.dragging && root.dragPreviewTitle !== ""
        x: root.dragPreviewX
        y: root.dragPreviewY
        width: Math.min(210, Math.max(140, previewTitle.implicitWidth + 28))
        height: 34
        radius: 9
        color: Theme.surfaceHover
        border.width: 1
        border.color: Theme.accent
        z: 20

        Text {
            id: previewTitle
            anchors { fill: parent; leftMargin: 12; rightMargin: 12 }
            verticalAlignment: Text.AlignVCenter
            text: root.dragPreviewTitle
            color: Theme.text
            elide: Text.ElideRight
            font.family: MediaData.fontFor(text)
            font.pixelSize: 11 * Theme.fontScale
        }
    }
}
