import QtQuick
import QtQuick.Effects
import QtQuick.Shapes
import Quickshell.Widgets
import ".."

// The media popup: cover, title, seek bar, controls, lyrics and the
// offline-copy button. Shown while hovering the bar icon.
Rectangle {
    id: card

    property bool active: false

    implicitWidth: 448
    // "player" or "library" (the list of downloads)
    property string page: "player"
    readonly property bool inLibrary: page === "library"
    readonly property bool searching: inLibrary
        && libraryLoader.item !== null && libraryLoader.item.searching

    // Downloads and the saved-media player share one height, so clicking a
    // file never shrinks the popup away from under the pointer.
    implicitHeight: inLibrary || sheetOpen ? 531
        : MediaData.hasPlayer ? body.implicitHeight + 36 : 170
    radius: 18
    color: Theme.bg
    border.width: 1
    border.color: Theme.border

    // Poll the position (for the slider and the lyrics) only while visible.
    // The video is drawn by the popup that is open (there is one bar, and so
    // one card, per screen).
    function claimVideo() {
        if (active && stageLoader.item)
            MediaData.videoSurface = stageLoader.item.output
    }

    Connections {
        target: MediaData
        function onEmbeddedVideoChanged() { card.claimVideo() }
        function onEngineChanged() { Qt.callLater(card.claimVideo) }
    }

    onActiveChanged: {
        if (active)
            claimVideo()
        if (!active)
            sheetOpen = false
        MediaData.tracking = active
        MediaData.lyricsWanted = active
    }

    // The download options sheet, drawn over the lyrics.
    property bool sheetOpen: false

    function reset() { sheetOpen = false }

    function fmt(seconds) {
        const s = Math.max(0, Math.floor(seconds))
        const m = Math.floor(s / 60)
        const r = s % 60
        return m + ":" + (r < 10 ? "0" + r : r)
    }

    // ---- blurred cover as a soft backdrop for the top half --------------
    ClippingRectangle {
        id: backdrop
        visible: MediaData.hasPlayer && !card.inLibrary
        anchors { left: parent.left; right: parent.right; top: parent.top; margins: 1 }
        height: body.y + controls.y + controls.height + 24
        radius: card.radius - 1
        color: "transparent"

        Image {
            id: bgSource
            anchors.fill: parent
            // Only fetch/decode artwork while the popup is actually open.
            source: card.active ? MediaData.artUrl : ""
            sourceSize: Qt.size(64, 64)
            fillMode: Image.PreserveAspectCrop
            asynchronous: true
            cache: false
            visible: false
        }

        MultiEffect {
            anchors.fill: parent
            source: bgSource
            blurEnabled: card.active
            blurMax: 24
            blur: 1.0
            saturation: 0.35
            brightness: -0.1
            opacity: bgSource.status === Image.Ready ? 0.5 : 0

            Behavior on opacity { NumberAnimation { duration: 300 } }
        }

        Rectangle {
            anchors.fill: parent
            gradient: Gradient {
                GradientStop { position: 0.0; color: "#661C1C1E" }
                GradientStop { position: 1.0; color: Theme.bg }
            }
        }
    }

    // ---- nothing is playing ---------------------------------------------
    Column {
        anchors.centerIn: parent
        spacing: 12
        visible: !MediaData.hasPlayer && !card.inLibrary

        Icon {
            anchors.horizontalCenter: parent.horizontalCenter
            name: "note"
            size: 30
            color: Theme.textMuted
        }
        Text {
            anchors.horizontalCenter: parent.horizontalCenter
            text: "Nothing is playing"
            color: Theme.textMuted
            font.family: Theme.font
            font.pixelSize: 13
        }
        Chip {
            anchors.horizontalCenter: parent.horizontalCenter
            icon: "list"
            label: "Downloads"
            onClicked: card.page = "library"
        }
    }

    // ---- player ------------------------------------------------------------
    Column {
        id: body
        visible: MediaData.hasPlayer && !card.inLibrary
        anchors { left: parent.left; right: parent.right; top: parent.top; margins: 18 }
        spacing: 14

        // Cover and text
        Row {
            id: header
            width: parent.width
            height: 96
            spacing: 16

            ClippingRectangle {
                id: cover
                width: 96
                height: 96
                radius: 14
                color: Theme.surface

                Image {
                    id: coverImage
                    anchors.fill: parent
                    source: card.active ? MediaData.artUrl : ""
                    sourceSize: Qt.size(192, 192)
                    fillMode: Image.PreserveAspectCrop
                    asynchronous: true
                    cache: false
                    opacity: status === Image.Ready ? 1 : 0

                    Behavior on opacity { NumberAnimation { duration: 220 } }
                }

                Icon {
                    anchors.centerIn: parent
                    visible: coverImage.status !== Image.Ready
                    name: MediaData.videoOn ? "video" : "note"
                    size: 34
                    color: Theme.textMuted
                }
            }

            Column {
                width: parent.width - cover.width - parent.spacing - 112
                anchors.verticalCenter: parent.verticalCenter
                spacing: 4

                // Where it is playing
                Row {
                    spacing: 6

                    Rectangle {
                        anchors.verticalCenter: parent.verticalCenter
                        width: 6
                        height: 6
                        radius: 3
                        color: MediaData.playing ? Theme.accent : Theme.textMuted
                    }
                    Text {
                        text: MediaData.source
                        color: Theme.textMuted
                        font.family: Theme.font
                        font.pixelSize: 11
                    }
                }

                Text {
                    width: parent.width
                    text: MediaData.title !== "" ? MediaData.title : "Unknown title"
                    color: Theme.text
                    elide: Text.ElideRight
                    wrapMode: Text.Wrap
                    maximumLineCount: 2
                    font.family: MediaData.fontFor(text)
                    font.pixelSize: 17
                    font.weight: Font.DemiBold
                }

                Text {
                    width: parent.width
                    visible: text !== ""
                    text: MediaData.artist
                    color: "#D9FFFFFF"
                    elide: Text.ElideRight
                    font.family: MediaData.fontFor(text)
                    font.pixelSize: 13
                }
            }
        }

        // Seek bar and times
        Column {
            id: seek
            width: parent.width
            spacing: 0

            SeekBar {
                width: parent.width
                value: MediaData.position
                maximum: MediaData.length
                seekable: MediaData.canSeek
                onSeeked: to => MediaData.seekTo(to)
            }

            Item {
                width: parent.width
                height: 14

                Text {
                    anchors.left: parent.left
                    text: card.fmt(MediaData.position)
                    color: Theme.textMuted
                    font.family: Theme.font
                    font.pixelSize: 11
                }
                Text {
                    anchors.right: parent.right
                    visible: MediaData.length > 0
                    text: card.fmt(MediaData.length)
                    color: Theme.textMuted
                    font.family: Theme.font
                    font.pixelSize: 11
                }
            }
        }

        // Controls
        Item {
            id: controls
            width: parent.width
            height: 46

            // Save for offline use. Opens the download sheet; the ring shows
            // the progress of an unfinished download.
            Item {
                id: save
                width: 36
                height: 36
                // Hide every save/download affordance while a local file is
                // playing, including when playback has fallen back to mpv.
                visible: !MediaData.localPlaying
                anchors { left: parent.left; verticalCenter: parent.verticalCenter }

                readonly property var job: MediaData.trackJob
                readonly property string phase: job ? job.state : ""
                readonly property bool busy: phase === "running" || phase === "queued"
                readonly property bool saved: MediaData.localFile !== ""

                // Progress ring
                Shape {
                    anchors.fill: parent
                    visible: save.job !== null
                    layer.enabled: true
                    layer.samples: 4

                    ShapePath {
                        strokeColor: "#26FFFFFF"
                        strokeWidth: 2
                        fillColor: "transparent"
                        PathAngleArc {
                            centerX: 18; centerY: 18; radiusX: 16; radiusY: 16
                            startAngle: 0; sweepAngle: 360
                        }
                    }
                    ShapePath {
                        strokeColor: save.busy ? Theme.accent : "#8E8E93"
                        strokeWidth: 2
                        fillColor: "transparent"
                        capStyle: ShapePath.RoundCap
                        PathAngleArc {
                            centerX: 18; centerY: 18; radiusX: 16; radiusY: 16
                            startAngle: -90
                            sweepAngle: 360 * Math.max(0.03, MediaData.percentOf(save.job) / 100)
                        }
                    }
                }

                IconButton {
                    id: saveButton
                    anchors.fill: parent
                    size: 36
                    iconSize: 17
                    tonal: save.job === null
                    icon: save.phase === "paused" ? "pause"
                        : save.phase === "error" ? "retry"
                        : save.job === null && save.saved ? "check"
                        : "download"
                    iconColor: save.phase === "error" ? Theme.holiday
                        : save.busy ? Theme.accent
                        : save.job === null && save.saved ? "#30D158"
                        : Theme.text
                    enabled: MediaData.title !== ""
                    onClicked: card.sheetOpen = true
                }
            }

            // Back to the browser
            IconButton {
                id: eject
                visible: MediaData.offline
                anchors { left: parent.left; verticalCenter: parent.verticalCenter }
                size: 36
                iconSize: 14
                tonal: true
                icon: "close"
                onClicked: MediaData.stopLocal()
            }

            // Transport
            Row {
                anchors.centerIn: parent
                spacing: 8

                IconButton {
                    id: repeatButton
                    anchors.verticalCenter: parent.verticalCenter
                    icon: MediaData.repeatOne ? "repeatone" : "replay"
                    iconColor: MediaData.repeatOne ? Theme.accent : Theme.text
                    size: 32
                    iconSize: 17
                    enabled: MediaData.canRepeatCurrent || MediaData.repeatOne
                    onClicked: MediaData.toggleRepeatOne()
                }

                IconButton {
                    anchors.verticalCenter: parent.verticalCenter
                    icon: "prev"
                    size: 38
                    iconSize: 19
                    enabled: MediaData.canPrevious
                    onClicked: MediaData.previous()
                }

                IconButton {
                    anchors.verticalCenter: parent.verticalCenter
                    icon: MediaData.playing ? "pause" : "play"
                    primary: true
                    size: 46
                    iconSize: 20
                    enabled: MediaData.canToggle
                    onClicked: MediaData.toggle()
                }

                IconButton {
                    anchors.verticalCenter: parent.verticalCenter
                    icon: "next"
                    size: 38
                    iconSize: 19
                    enabled: MediaData.canNext
                    onClicked: MediaData.next()
                }
            }

            // Volume: a small speaker and a short slider
            Item {
                id: volume
                width: 24 + 2 + 56
                height: 24
                anchors { right: parent.right; verticalCenter: parent.verticalCenter }

                readonly property bool hovered: muteButton.hovered || volumeBar.hovered

                WheelHandler {
                    onWheel: event => MediaData.changeVolume(event.angleDelta.y > 0 ? 0.05 : -0.05)
                }

                IconButton {
                    id: muteButton
                    anchors { left: parent.left; verticalCenter: parent.verticalCenter }
                    size: 24
                    iconSize: 14
                    iconColor: Theme.textMuted
                    icon: MediaData.muted ? "volumemute"
                        : MediaData.volume < 0.5 ? "volumelow" : "volume"
                    onClicked: MediaData.toggleMute()
                }

                SeekBar {
                    id: volumeBar
                    anchors { left: muteButton.right; leftMargin: 2; verticalCenter: parent.verticalCenter }
                    width: 56
                    compact: true
                    value: MediaData.muted ? 0 : MediaData.volume
                    maximum: 1
                    onMoved: to => MediaData.setVolume(to)
                    onSeeked: to => MediaData.setVolume(to)
                }
            }

            // Play the saved copy, next to the download button
            IconButton {
                id: playLocalButton
                anchors { left: save.right; leftMargin: 4; verticalCenter: parent.verticalCenter }
                visible: !MediaData.localPlaying && MediaData.localFile !== ""
                icon: "playcircle"
                size: 36
                iconSize: 19
                onClicked: MediaData.playLocal()
            }
        }

        // Divider and lyrics header
        Rectangle {
            id: divider
            width: parent.width
            height: 1
            color: Theme.border
        }

        Item {
            width: parent.width
            height: 18

            Row {
                anchors.verticalCenter: parent.verticalCenter
                spacing: 7

                Icon {
                    anchors.verticalCenter: parent.verticalCenter
                    name: MediaData.videoOn ? "video" : "lyrics"
                    size: 14
                    strokeWidth: 2.1
                    color: Theme.textMuted
                }
                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    text: MediaData.videoOn ? "Video"
                        : MediaData.lyricState === "synced" ? "Lyrics, synced"
                        : MediaData.lyricState === "plain" ? "Lyrics"
                        : MediaData.lyricState === "loading" ? "Searching for lyrics…"
                        : MediaData.lyricState === "instrumental" ? "Instrumental"
                        : MediaData.lyricState === "none" ? "No lyrics found"
                        : "Lyrics will be searched automatically"
                    color: Theme.textMuted
                    font.family: Theme.font
                    font.pixelSize: 11
                }
            }

            // Status of the offline copy
            Text {
                anchors { right: parent.right; verticalCenter: parent.verticalCenter }
                width: parent.width * 0.62
                horizontalAlignment: Text.AlignRight
                elide: Text.ElideRight
                font.family: Theme.font
                font.pixelSize: 11
                color: save.phase === "error" ? Theme.holiday
                    : save.busy ? Theme.accent
                    : Theme.textMuted
                text: repeatButton.hovered ? (MediaData.repeatOne
                        ? "Repeat one enabled · replay after each finish"
                        : "Repeat current media after it finishes")
                    : volume.hovered ? "Volume " + Math.round((MediaData.muted ? 0 : MediaData.volume) * 100) + "%"
                    : eject.hovered ? "Back to the browser"
                    : saveButton.hovered ? "Download options"
                    : playLocalButton.hovered ? "Play the offline copy"
                    : pinButton.hovered ? "Opacity " + MediaData.popupOpacity + "% · scroll to adjust; click to pin"
                    : MediaData.offline ? (MediaData.queue.length > 1
                        ? (MediaData.queueIndex + 1) + " of " + MediaData.queue.length : "")
                    : save.job ? MediaData.jobStatus(save.job)
                    : save.saved ? "Saved offline"
                    : ""
            }
        }

        // Lyrics, or the video when a saved video is playing. The area grows
        // to a 16:9 frame and the two cross-fade.
        Item {
            id: stage
            width: parent.width
            height: MediaData.embeddedVideo ? 232 : MediaData.lyricsAvailable ? 168 : 0
            implicitHeight: height
            visible: height > 0.5
            clip: true

            Behavior on height { NumberAnimation { duration: 380; easing.type: Easing.OutCubic } }

            LyricsView {
                anchors.fill: parent
                opacity: MediaData.lyricsAvailable && !MediaData.embeddedVideo ? 1 : 0
                y: MediaData.lyricsAvailable && !MediaData.embeddedVideo ? 0 : 24
                scale: MediaData.lyricsAvailable && !MediaData.embeddedVideo ? 1 : 0.98
                visible: opacity > 0.01

                Behavior on opacity { NumberAnimation { duration: 260 } }
                Behavior on y { NumberAnimation { duration: 380; easing.type: Easing.OutCubic } }
                Behavior on scale { NumberAnimation { duration: 320; easing.type: Easing.OutCubic } }
            }

            // Created only once the video engine exists (QtMultimedia present)
            Loader {
                id: stageLoader
                anchors.fill: parent
                active: MediaData.embeddedVideo
                source: "VideoStage.qml"

                opacity: MediaData.embeddedVideo ? 1 : 0
                scale: MediaData.embeddedVideo ? 1 : 0.94
                visible: opacity > 0.01

                Behavior on opacity { NumberAnimation { duration: 280 } }
                Behavior on scale { NumberAnimation { duration: 360; easing.type: Easing.OutCubic } }

                onLoaded: card.claimVideo()
            }
        }
    }

    // ---- download sheet ------------------------------------------------------
    // Created only while it is open, so its controls and bindings do not
    // exist in the background.
    Loader {
        id: sheetLoader
        anchors.fill: parent
        anchors.margins: 1
        active: card.sheetOpen
        visible: card.sheetOpen && MediaData.hasPlayer && !MediaData.localPlaying && !card.inLibrary
        opacity: card.sheetOpen ? 1 : 0
        source: "DownloadSheet.qml"

        Behavior on opacity { NumberAnimation { duration: 160 } }

        onLoaded: {
            item.width = Qt.binding(() => sheetLoader.width)
            item.height = Qt.binding(() => sheetLoader.height)
            item.closed.connect(() => card.sheetOpen = false)
            item.showLibrary.connect(() => {
                card.sheetOpen = false
                card.page = "library"
            })
        }
    }

    // ---- popup pin control -----------------------------------------------
    OpacityPinButton {
        id: pinButton
        visible: MediaData.hasPlayer && !card.inLibrary && !card.sheetOpen
        anchors { top: parent.top; right: parent.right; topMargin: 12; rightMargin: 48 }
        size: 30
    }

    // ---- downloads library -----------------------------------------------------
    IconButton {
        visible: MediaData.hasPlayer && !card.inLibrary && !card.sheetOpen
        anchors { top: parent.top; right: parent.right; topMargin: 12; rightMargin: 12 }
        size: 30
        iconSize: 16
        tonal: true
        icon: "list"
        iconColor: Theme.text

        // A dot while something is downloading
        Rectangle {
            visible: MediaData.activeId !== ""
            anchors { right: parent.right; top: parent.top }
            width: 8
            height: 8
            radius: 4
            color: Theme.accent
        }

        onClicked: {
            card.sheetOpen = false
            card.page = "library"
        }
    }

    // The downloads page is heavy (a scan, a filtered model, list delegates).
    // It is created when opened and released when the popup closes.
    Loader {
        id: libraryLoader
        anchors.fill: parent
        active: card.inLibrary && card.active
        visible: card.inLibrary
        source: "LibraryView.qml"

        onLoaded: {
            item.width = Qt.binding(() => libraryLoader.width)
            item.height = Qt.binding(() => libraryLoader.height)
            item.back.connect(() => card.page = "player")
            item.played.connect(() => card.page = "player")
        }
    }
}
