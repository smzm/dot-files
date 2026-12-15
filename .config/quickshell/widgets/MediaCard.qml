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
    property string screenName: ""

    implicitWidth: 448
    // "player" or "library" (the list of downloads)
    property string page: "player"
    readonly property bool inLibrary: page === "library"
    readonly property bool inQueue: page === "queue"
    readonly property bool inQueueAdd: page === "queueAdd"
    readonly property bool inLibraryPage: inLibrary || inQueueAdd
    readonly property bool searching: (inLibraryPage
        && libraryLoader.item !== null && libraryLoader.item.searching)
        || (sheetOpen && sheetLoader.item !== null && sheetLoader.item.searching)

    // Downloads and the saved-media player share one height, so clicking a
    // file never shrinks the popup away from under the pointer.
    // The download sheet sizes itself from its real content. It no longer
    // reserves hundreds of empty pixels around the state explanation.
    implicitHeight: sheetOpen
        ? (sheetLoader.item ? sheetLoader.item.implicitHeight + 2 : 531)
        : (inLibrary || inQueue || inQueueAdd) ? 531
        : MediaData.hasPlayer ? body.implicitHeight + 36 : 170
    radius: 18
    color: Theme.bg
    border.width: 1
    border.color: Theme.border

    // Poll the position (for the slider and the lyrics) only while visible.
    // The video is drawn by the popup that is open (there is one bar, and so
    // one card, per screen).
    function claimVideo() {
        if (active && !MediaData.videoFullscreen && stageLoader.item)
            MediaData.videoSurface = stageLoader.item.output
    }

    Connections {
        target: MediaData
        function onEmbeddedVideoChanged() { card.claimVideo() }
        function onEngineChanged() { Qt.callLater(card.claimVideo) }
        function onVideoFullscreenChanged() {
            if (!MediaData.videoFullscreen)
                Qt.callLater(card.claimVideo)
        }
        function onLocalItemChanged() { card.pane = "main" }
        function onOfflineChanged() {
            if (!MediaData.offline && (card.inQueue || card.inQueueAdd))
                card.page = "player"
        }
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

    // What the area under the controls shows: "main" (the video, or the
    // lyrics), "chapters" or "subs". A new file starts on "main".
    property string pane: "main"
    readonly property bool hasChapters: MediaData.offline && MediaData.chapters.length > 0
    readonly property bool hasSubs: MediaData.offline && MediaData.subTracks.length > 0
    readonly property string stagePane: {
        if (pane === "chapters" && hasChapters)
            return "chapters"
        if (pane === "subs" && hasSubs)
            return "subs"
        // A saved track without lyrics shows its subtitles in their place
        if (!MediaData.videoOn && !MediaData.lyricsAvailable && hasSubs)
            return "subs"
        return "main"
    }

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
        visible: MediaData.hasPlayer && !card.inLibrary && !card.inQueue && !card.inQueueAdd
        anchors { left: parent.left; right: parent.right; top: parent.top; margins: 1 }
        height: body.y + controls.y + controls.height + 24
        radius: card.radius - 1
        color: "transparent"

        Image {
            id: bgSource
            anchors.fill: parent
            // Only fetch/decode artwork while the popup is actually open.
            source: card.active ? MediaData.artUrl : ""
            sourceSize: Qt.size(256, 256)
            fillMode: Image.PreserveAspectCrop
            asynchronous: true
            cache: false
            visible: false
            onStatusChanged: {
                if (status === Image.Error && !MediaData.offline)
                    MediaData.requestBrowserArtwork(true)
            }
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
        visible: !MediaData.hasPlayer && !card.inLibrary && !card.inQueue && !card.inQueueAdd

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
        visible: MediaData.hasPlayer && !card.inLibrary && !card.inQueue && !card.inQueueAdd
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

                    onStatusChanged: {
                        if (status === Image.Error && !MediaData.offline)
                            MediaData.requestBrowserArtwork(true)
                    }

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
                chapters: MediaData.chapters
                marks: MediaData.chapterStarts
                seekable: MediaData.canSeek
                wheelStep: 5
                onSeeked: to => MediaData.seekTo(to)
            }

            Item {
                width: parent.width
                height: 14

                // The chapter being played; click for the list of them
                Text {
                    id: chapterLabel
                    anchors {
                        left: parent.left; right: parent.right
                        leftMargin: 64; rightMargin: 64
                        verticalCenter: parent.verticalCenter
                    }
                    visible: card.hasChapters && MediaData.chapter !== null
                    horizontalAlignment: Text.AlignHCenter
                    elide: Text.ElideRight
                    text: MediaData.chapter ? MediaData.chapter.title : ""
                    color: chapterHover.hovered ? Theme.text : Theme.textMuted
                    font.family: MediaData.fontFor(text)
                    font.pixelSize: 11

                    HoverHandler { id: chapterHover; cursorShape: Qt.PointingHandCursor }
                    TapHandler { onTapped: card.pane = card.pane === "chapters" ? "main" : "chapters" }
                }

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
                    text: MediaData.showRemainingTime
                        ? "-" + MediaData.fmtTime(Math.max(0, MediaData.length - MediaData.position))
                        : card.fmt(MediaData.length)
                    color: Theme.textMuted
                    font.family: Theme.font
                    font.pixelSize: 11

                    HoverHandler { cursorShape: Qt.PointingHandCursor }
                    TapHandler {
                        onTapped: MediaData.showRemainingTime = !MediaData.showRemainingTime
                    }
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
                        : save.phase === "ask" ? "search"
                        : save.job === null && save.saved ? "check"
                        : "download"
                    iconColor: save.phase === "error" ? Theme.holiday
                        : save.busy || save.phase === "ask" ? Theme.accent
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

            // QtMultimedia renders in VideoStage; mpv has its own video
            // window, so expose the same fullscreen action beside the eject control.
            IconButton {
                id: mpvFullscreenButton
                visible: MediaData.offline && MediaData.videoOn && !MediaData.embeddedVideo
                anchors { left: eject.right; leftMargin: 4; verticalCenter: parent.verticalCenter }
                size: 32
                iconSize: 16
                tonal: true
                icon: MediaData.mpvFullscreen ? "fullscreenexit" : "fullscreen"
                iconColor: MediaData.mpvFullscreen ? Theme.accent : Theme.text
                enabled: MediaData.mpvConnected
                onClicked: MediaData.toggleVideoFullscreen(card.screenName)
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
                property real wheelRemainder: 0

                // Wheel-only overlay catches input over both the speaker and
                // slider, but accepts no mouse buttons so clicks still reach
                // the mute button and the slider underneath.
                MouseArea {
                    anchors.fill: parent
                    z: 10
                    acceptedButtons: Qt.NoButton
                    hoverEnabled: false
                    scrollGestureEnabled: true

                    onWheel: wheel => {
                        const angle = wheel.angleDelta ? wheel.angleDelta.y : 0
                        const pixels = wheel.pixelDelta ? wheel.pixelDelta.y : 0
                        const rawDelta = angle !== 0 ? angle : pixels * 8
                        if (rawDelta === 0) {
                            wheel.accepted = false
                            return
                        }

                        volume.wheelRemainder += rawDelta
                        const steps = Math.trunc(volume.wheelRemainder / 120)
                        if (steps !== 0) {
                            volume.wheelRemainder -= steps * 120
                            // Qt reports wheel-down as negative; invert it to increase volume.
                            MediaData.changeVolume(-steps * 0.05)
                        }
                        wheel.accepted = true
                    }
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

                // Icon only; what it means is shown as a tooltip (in the
                // status line on the right) while it is hovered.
                Icon {
                    id: lyricsIcon
                    anchors.verticalCenter: parent.verticalCenter
                    name: MediaData.videoOn ? "video" : "lyrics"
                    size: 14
                    strokeWidth: 2.1
                    color: lyricsHover.hovered || card.stagePane === "main" && (card.hasChapters || card.hasSubs)
                        ? Theme.text : Theme.textMuted

                    HoverHandler {
                        id: lyricsHover
                        cursorShape: card.hasChapters || card.hasSubs ? Qt.PointingHandCursor : Qt.ArrowCursor
                    }
                    TapHandler { onTapped: card.pane = "main" }
                }

                // Chapters and subtitles of a saved file
                IconButton {
                    id: chaptersTab
                    visible: card.hasChapters
                    anchors.verticalCenter: parent.verticalCenter
                    size: 22
                    iconSize: 13
                    icon: "list"
                    iconColor: card.stagePane === "chapters" ? Theme.accent : Theme.textMuted
                    onClicked: card.pane = card.stagePane === "chapters" ? "main" : "chapters"
                }
                IconButton {
                    id: subsTab
                    visible: card.hasSubs
                    anchors.verticalCenter: parent.verticalCenter
                    size: 22
                    iconSize: 14
                    icon: "cc"
                    iconColor: card.stagePane === "subs" ? Theme.accent : Theme.textMuted
                    onClicked: card.pane = card.stagePane === "subs" ? "main" : "subs"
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
                    : save.busy || save.phase === "ask" ? Theme.accent
                    : Theme.textMuted
                text: chaptersTab.hovered ? "Chapters, " + MediaData.chapters.length
                    : subsTab.hovered ? "Subtitles, " + MediaData.subTracks.length
                        + (MediaData.subTracks.length === 1 ? " language" : " languages")
                    : lyricsHover.hovered ? (MediaData.videoOn ? "Video"
                        : MediaData.lyricState === "synced" ? "Lyrics, synced"
                        : MediaData.lyricState === "plain" ? "Lyrics"
                        : MediaData.lyricState === "loading" ? "Searching for lyrics…"
                        : MediaData.lyricState === "instrumental" ? "Instrumental"
                        : MediaData.lyricState === "none" ? "No lyrics found"
                        : "Lyrics are searched automatically")
                    : repeatButton.hovered ? (MediaData.repeatOne
                        ? "Repeat one enabled · replay after each finish"
                        : "Repeat current media after it finishes")
                    : volume.hovered ? "Volume " + Math.round((MediaData.muted ? 0 : MediaData.volume) * 100) + "%"
                    : eject.hovered ? "Back to the browser"
                    : mpvFullscreenButton.hovered ? (MediaData.mpvFullscreen ? "Exit fullscreen" : "Fullscreen")
                    : saveButton.hovered ? "Download options"
                    : playLocalButton.hovered ? "Play the offline copy"
                    : pinButton.hovered ? "Opacity " + MediaData.popupOpacity + "% · scroll to adjust; click to pin"
                    : MediaData.offline ? ""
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
            height: card.stagePane !== "main" ? (MediaData.embeddedVideo ? 232 : 168)
                : MediaData.embeddedVideo ? 232 : MediaData.lyricsAvailable ? 168 : 0
            implicitHeight: height
            visible: height > 0.5
            clip: true

            Behavior on height { NumberAnimation { duration: 380; easing.type: Easing.OutCubic } }

            LyricsView {
                anchors.fill: parent
                opacity: MediaData.lyricsAvailable && !MediaData.embeddedVideo
                    && card.stagePane === "main" ? 1 : 0
                y: MediaData.lyricsAvailable && !MediaData.embeddedVideo
                    && card.stagePane === "main" ? 0 : 24
                scale: MediaData.lyricsAvailable && !MediaData.embeddedVideo
                    && card.stagePane === "main" ? 1 : 0.98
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

                opacity: MediaData.embeddedVideo && card.stagePane === "main" ? 1 : 0
                scale: MediaData.embeddedVideo && card.stagePane === "main" ? 1 : 0.94
                visible: opacity > 0.01

                Behavior on opacity { NumberAnimation { duration: 280 } }
                Behavior on scale { NumberAnimation { duration: 360; easing.type: Easing.OutCubic } }

                onLoaded: {
                    item.screenName = card.screenName
                    card.claimVideo()
                }
            }

            // Built only while shown: a long video has thousands of lines
            Loader {
                anchors.fill: parent
                active: card.stagePane === "chapters"
                visible: active
                source: "ChaptersView.qml"
            }
            Loader {
                anchors.fill: parent
                active: card.stagePane === "subs"
                visible: active
                source: "SubtitlesView.qml"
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
        visible: card.sheetOpen && MediaData.hasPlayer && !MediaData.localPlaying
            && !card.inLibrary && !card.inQueue && !card.inQueueAdd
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
        visible: MediaData.hasPlayer && !card.inLibrary && !card.inQueue && !card.inQueueAdd && !card.sheetOpen
        anchors { top: parent.top; right: parent.right; topMargin: 12; rightMargin: 48 }
        size: 30
    }

    // ---- current local playback queue ---------------------------------------
    IconButton {
        id: queueButton
        visible: MediaData.offline && MediaData.queue.length > 0
            && !card.inLibrary && !card.inQueue && !card.inQueueAdd && !card.sheetOpen
        anchors { top: parent.top; right: parent.right; topMargin: 12; rightMargin: 84 }
        size: 30
        iconSize: 16
        tonal: true
        icon: "playlist"
        iconColor: Theme.text

        Rectangle {
            visible: MediaData.upcomingQueue.length > 0
            anchors { right: parent.right; top: parent.top; margins: -1 }
            width: 15
            height: 15
            radius: 8
            color: "#FFFFFF"
            border.width: 1
            border.color: "#B8BEC6"
            Text {
                anchors.centerIn: parent
                text: String(MediaData.upcomingQueue.length)
                color: "#1C1C1E"
                font.family: Theme.font
                font.pixelSize: 8
                font.weight: Font.Bold
            }
        }

        onClicked: card.page = "queue"
    }

    // ---- downloads library -----------------------------------------------------
    IconButton {
        visible: MediaData.hasPlayer && !card.inLibrary && !card.inQueue && !card.inQueueAdd && !card.sheetOpen
        anchors { top: parent.top; right: parent.right; topMargin: 12; rightMargin: 12 }
        size: 30
        iconSize: 16
        tonal: true
        icon: "folder"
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
        active: card.inLibraryPage && card.active
        visible: card.inLibraryPage
        source: "LibraryView.qml"

        onLoaded: {
            item.width = Qt.binding(() => libraryLoader.width)
            item.height = Qt.binding(() => libraryLoader.height)
            item.queueSelectMode = Qt.binding(() => card.inQueueAdd)
            item.back.connect(() => card.page = card.inQueueAdd ? "queue" : "player")
            item.played.connect(() => card.page = "player")
            item.addToQueue.connect(items => {
                MediaData.appendQueueItems(items)
                card.page = "queue"
            })
        }
    }

    // The local queue is a separate page so the player remains compact.
    Loader {
        id: queueLoader
        anchors.fill: parent
        active: card.inQueue && card.active
        visible: card.inQueue
        source: "QueueView.qml"

        onLoaded: {
            item.width = Qt.binding(() => queueLoader.width)
            item.height = Qt.binding(() => queueLoader.height)
            item.back.connect(() => card.page = "player")
            item.playRequested.connect(() => card.page = "player")
            item.addRequested.connect(() => card.page = "queueAdd")
        }
    }
}
