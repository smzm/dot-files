import QtQuick
import ".."

// Download options for the shown track. While it has an unfinished download,
// the main button gives way to the progress row with pause and cancel.
Rectangle {
    id: root

    signal closed()
    signal showLibrary()

    readonly property bool video: MediaData.dlKind === "video"
    readonly property var job: MediaData.optionsJob || MediaData.trackJob

    color: Theme.bg
    radius: 17

    // Swallow clicks and hover so nothing underneath reacts.
    MouseArea { anchors.fill: parent; hoverEnabled: true }

    component Label: Text {
        color: Theme.textMuted
        font.family: Theme.font
        font.pixelSize: 11
    }

    function options(list, name) {
        return list.map(v => ({ id: v, label: name(v) }))
    }

    // ---- header ----
    Item {
        id: head
        anchors { left: parent.left; right: parent.right; top: parent.top; margins: 16 }
        height: 36

        Column {
            anchors { left: parent.left; right: pin.left; rightMargin: 8; verticalCenter: parent.verticalCenter }
            spacing: 3

            Text {
                text: "Save offline"
                color: Theme.text
                font.family: Theme.font
                font.pixelSize: 15
                font.weight: Font.DemiBold
            }
            Label {
                width: parent.width
                elide: Text.ElideRight
                text: MediaData.title
                font.family: MediaData.fontFor(text)
            }
        }

        OpacityPinButton {
            id: pin
            anchors { right: close.left; rightMargin: 6; verticalCenter: parent.verticalCenter }
            size: 32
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
        anchors { left: parent.left; right: parent.right; top: head.bottom; margins: 16 }
        spacing: 14

        Segmented {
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
                    font.pixelSize: 12
                }
                Label { text: "For private or age-limited media"; font.pixelSize: 10 }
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
    }

    // ---- actions ----
    Column {
        anchors { left: parent.left; right: parent.right; bottom: parent.bottom; margins: 16 }
        spacing: 8

        JobRow {
            width: parent.width
            visible: root.job !== null
            job: root.job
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
