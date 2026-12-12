import QtQuick
import QtQuick.Effects
import QtQuick.Shapes
import Quickshell.Widgets
import "../../common"

// The media popup: cover, title, seek bar, controls, lyrics and the
// offline-copy button. Shown while hovering the bar icon.
Rectangle {
    id: card

    property bool active: false
    property string screenName: ""

    implicitWidth: 448
    // "player" or "library" (the list of downloads)
    property string page: "player"
    property string previousPage: page
    // Keep an outgoing tall page mounted while the card's clipping edge moves
    // down to the compact player. It is released exactly when the edge passes.
    property string outgoingPage: ""

    // Switching from the downloads/queue view to the player is a two-stage
    // transition: soften the outgoing view, commit the page change at peak
    // blur, then bring the player into focus while the shared clipping edge
    // contracts. The blur is enabled only for this short transition.
    property bool pageTransitionRunning: false
    property real pageTransitionBlur: 0
    // Fade the composited card output while it is blurred. The page itself is
    // swapped beneath the effect at peak blur, then fades back into focus.
    // Derived from the blur so both can never drift apart: a smoothstep dip
    // that reaches 30% at peak blur and recovers in lockstep with focus.
    readonly property real pageTransitionOpacity:
        1 - 0.7 * pageTransitionBlur * pageTransitionBlur * (3 - 2 * pageTransitionBlur)
    property string pendingPage: ""

    readonly property bool inLibrary: page === "library"
    readonly property bool inQueue: page === "queue"
    readonly property bool inQueueAdd: page === "queueAdd"
    readonly property bool inLibraryPage: inLibrary || inQueueAdd
    readonly property bool searching: (inLibraryPage
        && libraryLoader.item !== null && libraryLoader.item.searching)
        || (sheetOpen && sheetLoader.item !== null && sheetLoader.item.searching)

    readonly property int libraryHeight: 531

    // Library pages keep a stable height; the player sizes itself to the
    // actual media content. The download sheet sizes itself from real content
    // without reserving hundreds of empty pixels around its state explanation.
    // The card itself is the moving clip viewport. Its children retain their
    // natural size while PopupHost moves this edge, so content is revealed or
    // cut by one synchronized boundary instead of disappearing before it.
    implicitHeight: sheetOpen
        ? (sheetLoader.item ? sheetLoader.item.implicitHeight + 2 : 531)
        : (inLibrary || inQueue || inQueueAdd) ? libraryHeight
        : MediaData.hasPlayer
            ? (stageSection.hasContent ? body.implicitHeight + 36 : body.y + stageSection.y)
            : 170
    radius: 18
    color: Theme.bg
    clip: true
    border.width: 1
    border.color: Theme.border

    // Video remains mounted until the collapsing viewport edge has passed the
    // start of the lower pane. This avoids tearing down a visible stage early.
    property bool videoStageRetained: MediaData.embeddedVideo

    function navigateToPage(nextPage) {
        if (nextPage === page && pendingPage === "")
            return

        // Every page change (player, downloads, queue) uses the same
        // focus-pull: defocus the current page, commit the change at peak
        // blur, then refocus while the shared popup edge moves. A change
        // requested mid-flight simply retargets the pending page.
        if (active && nextPage !== page) {
            pendingPage = nextPage
            if (pageSwitchAnimation.running) {
                // Already defocusing/swapped: let the running animation
                // finish; it commits whatever is pending at its peak.
                return
            }
            pageTransitionBlur = 0
            pageTransitionRunning = true
            pageSwitchAnimation.start()
            return
        }

        if (pageSwitchAnimation.running)
            pageSwitchAnimation.stop()
        pendingPage = ""
        pageTransitionBlur = 0
        pageTransitionRunning = false
        page = nextPage
    }

    function commitPendingPage() {
        const nextPage = pendingPage
        pendingPage = ""
        if (nextPage !== "")
            page = nextPage
    }

    onPageChanged: {
        const previous = previousPage
        previousPage = page
        const wasTallPage = previous === "library" || previous === "queue"
            || previous === "queueAdd"
        // Keep the old loader alive immediately; a deferred check handles the
        // equal-height case where no edge movement is required.
        outgoingPage = page === "player" && wasTallPage ? previous : ""
        if (outgoingPage !== "") {
            Qt.callLater(() => {
                if (card.page === "player" && card.height <= Math.ceil(card.implicitHeight) + 0.5)
                    card.outgoingPage = ""
            })
        }
    }

    SequentialAnimation {
        id: pageSwitchAnimation

        // Defocus: eases in and out so it neither snaps on nor stops
        // abruptly at the swap.
        NumberAnimation {
            target: card
            property: "pageTransitionBlur"
            to: 1.0
            duration: 130
            easing.type: Easing.InOutSine
        }

        // Swap at peak blur; the popup edge starts moving on this frame.
        ScriptAction { script: card.commitPendingPage() }

        // Refocus on the same curve and length as PopupHost's media edge, so
        // the new page settles exactly as the window arrives.
        NumberAnimation {
            target: card
            property: "pageTransitionBlur"
            to: 0
            duration: 340
            easing.type: Easing.BezierSpline
            easing.bezierCurve: [0.2, 0, 0, 1, 1, 1]
        }

        onStopped: {
            if (card.pendingPage !== "")
                card.commitPendingPage()
            card.pageTransitionBlur = 0
            card.pageTransitionRunning = false
        }
    }

    // Blur the complete media surface as one composited layer. A full-strength
    // 64 px blur hides page details completely at the swap point; the layer
    // fades the outgoing and incoming pages without per-child animations.
    // The effect is active only during page swaps to avoid idle GPU work.
    layer.enabled: pageTransitionRunning
    layer.smooth: true
    layer.effect: MultiEffect {
        autoPaddingEnabled: false
        blurEnabled: card.pageTransitionRunning
        blurMax: 64
        blur: card.pageTransitionBlur
        // Slight saturation/brightness lift while defocused, like light
        // spreading through frosted glass.
        saturation: 0.08 * card.pageTransitionBlur
        brightness: 0.03 * card.pageTransitionBlur
        opacity: card.pageTransitionOpacity
    }

    onHeightChanged: {
        // Do not tear down the old page until the animated card edge has
        // reached the new player's actual bottom edge.
        if (outgoingPage !== "" && height <= Math.ceil(implicitHeight) + 0.5)
            outgoingPage = ""

        if (!stageSection.hasContent
                && height <= Math.ceil(body.y + stageSection.y) + 0.5) {
            // Once the moving clip edge has passed the whole lower pane, release
            // any retained video/chapters/subtitles view. Keeping it until this
            // exact point avoids early disappearance without leaving heavy
            // loaders alive after the pane is fully out of sight.
            videoStageRetained = false
            stageSection.displayedPane = "main"
            stageSection.retainedStageHeight = stageSection.naturalStageHeight
        }
    }

    // Poll the position (for the slider and the lyrics) only while visible.
    // The video is drawn by the popup that is open (there is one bar, and so
    // one card, per screen).
    function claimVideo() {
        if (active && !MediaData.videoFullscreen && stageLoader.item)
            MediaData.videoSurface = stageLoader.item.output
    }

    Connections {
        target: MediaData
        function onEmbeddedVideoChanged() {
            card.claimVideo()
            if (MediaData.embeddedVideo) {
                card.videoStageRetained = true
                stageSection.retainedStageHeight = stageSection.naturalStageHeight
            } else if (stageSection.hasContent) {
                // Another pane is still available, so this is a content swap,
                // not a collapse. It can be replaced immediately.
                card.videoStageRetained = false
            }
        }
        function onEngineChanged() { Qt.callLater(card.claimVideo) }
        function onVideoFullscreenChanged() {
            if (!MediaData.videoFullscreen)
                Qt.callLater(card.claimVideo)
        }
        function onLocalItemChanged() { card.pane = "main" }
        function onOfflineChanged() {
            if (!MediaData.offline && (card.inQueue || card.inQueueAdd))
                card.navigateToPage("player")
        }
    }

    onActiveChanged: {
        if (active) {
            claimVideo()
            MediaData.activePopups += 1
        } else {
            sheetOpen = false
            MediaData.activePopups = Math.max(0, MediaData.activePopups - 1)
        }
    }

    Component.onDestruction: {
        if (active)
            MediaData.activePopups = Math.max(0, MediaData.activePopups - 1)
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
        // A saved track without lyrics uses its available text content in
        // place of the lyrics pane. Prefer subtitles, then chapters.
        if (!MediaData.videoOn && !MediaData.lyricsAvailable && hasSubs)
            return "subs"
        if (!MediaData.videoOn && !MediaData.lyricsAvailable && hasChapters)
            return "chapters"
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
        id: emptyState
        z: 2
        anchors.horizontalCenter: parent.horizontalCenter
        // Centered in the card's target height, not its (possibly taller,
        // transition-stable) current height.
        y: Math.round((card.implicitHeight - height) / 2)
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
            font.pixelSize: 13 * Theme.fontScale
        }
        Chip {
            anchors.horizontalCenter: parent.horizontalCenter
            icon: "list"
            label: "Downloads"
            onClicked: card.navigateToPage("library")
        }
    }

    // ---- player ------------------------------------------------------------
    Rectangle {
        id: playerSurface
        z: 1
        width: parent.width
        height: Math.ceil(card.implicitHeight)
        // This is a geometry canvas for the player, not an opaque backdrop.
        // Keeping it transparent lets the blurred cover behind the controls
        // remain visible throughout playback.
        color: "transparent"
        visible: MediaData.hasPlayer && !card.inLibrary && !card.inQueue && !card.inQueueAdd
    }

    Column {
        id: body
        z: 2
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
                width: parent.width - cover.width - parent.spacing - 76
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
                        font.pixelSize: 11 * Theme.fontScale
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
                    font.pixelSize: 17 * Theme.fontScale
                    font.weight: Font.DemiBold
                }

                Text {
                    width: parent.width
                    visible: text !== ""
                    text: MediaData.artist
                    color: "#D9FFFFFF"
                    elide: Text.ElideRight
                    font.family: MediaData.fontFor(text)
                    font.pixelSize: 13 * Theme.fontScale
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
                    font.pixelSize: 11 * Theme.fontScale

                    HoverHandler { id: chapterHover; cursorShape: Qt.PointingHandCursor }
                    TapHandler { onTapped: card.pane = card.pane === "chapters" ? "main" : "chapters" }
                }

                Text {
                    anchors.left: parent.left
                    text: card.fmt(MediaData.position)
                    color: Theme.textMuted
                    font.family: Theme.font
                    font.pixelSize: 11 * Theme.fontScale
                }
                Text {
                    anchors.right: parent.right
                    visible: MediaData.length > 0
                    text: MediaData.showRemainingTime
                        ? "-" + MediaData.fmtTime(Math.max(0, MediaData.length - MediaData.position))
                        : card.fmt(MediaData.length)
                    color: Theme.textMuted
                    font.family: Theme.font
                    font.pixelSize: 11 * Theme.fontScale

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

            // Circular volume control: the speaker sits inside a progress ring.
            // The active arc thickens as volume rises and uses a conical gradient.
            Item {
                id: volume
                width: 40
                height: 40
                anchors { right: parent.right; verticalCenter: parent.verticalCenter }

                readonly property real level: MediaData.muted
                    ? 0 : Math.max(0, Math.min(1, MediaData.volume))
                readonly property bool hovered: muteButton.hovered || ringInput.containsMouse
                property real wheelRemainder: 0

                function setFromPoint(px, py) {
                    const dx = px - width / 2
                    const dy = py - height / 2
                    const radius = Math.sqrt(dx * dx + dy * dy)
                    // Only the visible ring is a volume target. The central
                    // speaker remains a dedicated mute/unmute button.
                    if (radius < 13 || radius > 20)
                        return

                    const angle = Math.atan2(dy, dx) * 180 / Math.PI
                    const fraction = ((angle + 90 + 360) % 360) / 360
                    MediaData.setVolume(Math.max(0, Math.min(1, fraction)))
                }

                Shape {
                    id: volumeRing
                    anchors.fill: parent
                    antialiasing: true
                    // CurveRenderer keeps circular strokes mathematically
                    // curved and supplies native high-quality antialiasing.
                    preferredRendererType: Shape.CurveRenderer

                    // Quiet full-circle track behind the active volume arc.
                    ShapePath {
                        strokeColor: "#38FFFFFF"
                        strokeWidth: 2.2
                        fillColor: "transparent"
                        capStyle: ShapePath.RoundCap

                        PathAngleArc {
                            centerX: 20; centerY: 20
                            radiusX: 16.2; radiusY: 16.2
                            startAngle: -90
                            sweepAngle: 360
                        }
                    }

                    // A colored, rounded arc that grows clockwise from 12 o'clock.
                    ShapePath {
                        id: activeVolumePath
                        strokeWidth: volume.level > 0.001 ? 2.8 + volume.level * 1.5 : 0
                        strokeColor: "#FFFFFFFF"
                        fillColor: "transparent"
                        capStyle: ShapePath.RoundCap

                        Behavior on strokeWidth {
                            NumberAnimation {
                                duration: 150
                                easing.type: Easing.OutCubic
                            }
                        }

                        PathAngleArc {
                            id: activeVolumeArc
                            centerX: 20; centerY: 20
                            radiusX: 16.2; radiusY: 16.2
                            startAngle: -90
                            sweepAngle: 360 * volume.level

                            Behavior on sweepAngle {
                                NumberAnimation {
                                    duration: 150
                                    easing.type: Easing.OutCubic
                                }
                            }
                        }
                    }
                }

                // Clicking or dragging the ring directly adjusts volume.
                // The speaker button above it retains its independent mute action.
                MouseArea {
                    id: ringInput
                    anchors.fill: parent
                    z: 1
                    hoverEnabled: true
                    acceptedButtons: Qt.LeftButton
                    cursorShape: Qt.PointingHandCursor
                    preventStealing: true

                    onPressed: mouse => volume.setFromPoint(mouse.x, mouse.y)
                    onPositionChanged: mouse => {
                        if (pressed)
                            volume.setFromPoint(mouse.x, mouse.y)
                    }
                    onReleased: mouse => volume.setFromPoint(mouse.x, mouse.y)
                }

                IconButton {
                    id: muteButton
                    anchors.centerIn: parent
                    z: 2
                    size: 25
                    iconSize: 14
                    iconColor: MediaData.muted ? Theme.textMuted : Theme.text
                    icon: MediaData.muted ? "volumemute"
                        : MediaData.volume < 0.5 ? "volumelow" : "volume"
                    onClicked: MediaData.toggleMute()
                }

                // Keep wheel volume control available over the whole circular
                // control without stealing clicks from the ring or mute button.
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
                            // Wheel up (positive) raises the volume, wheel down lowers it.
                            MediaData.changeVolume(steps * 0.05)
                        }
                        wheel.accepted = true
                    }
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

        // Keep the lower pane at its natural geometry even when it no longer
        // contributes to the card's implicit height. MediaCard's outer clip is
        // the one moving edge: it reveals this content on expansion and cuts it
        // away on shrink, with no inner height/opacity animation to get ahead.
        Item {
            id: stageSection
            width: parent.width
            readonly property bool hasContent: MediaData.embeddedVideo
                || MediaData.lyricsAvailable || card.hasChapters || card.hasSubs
            readonly property real naturalStageHeight: MediaData.embeddedVideo ? 232
                : MediaData.offline ? Math.max(168, stage.fillHeight) : 168
            // Keep the content's full geometry stable while the card viewport
            // expands/collapses. The outer card edge performs the actual wipe.
            property real retainedStageHeight: naturalStageHeight
            property string displayedPane: card.stagePane
            height: stage.y + retainedStageHeight
            implicitHeight: height
            clip: false

            onHasContentChanged: {
                if (hasContent) {
                    retainedStageHeight = naturalStageHeight
                    displayedPane = card.stagePane
                }
            }
            onNaturalStageHeightChanged: {
                if (hasContent)
                    retainedStageHeight = naturalStageHeight
            }

            Connections {
                target: card
                function onStagePaneChanged() {
                    if (stageSection.hasContent)
                        stageSection.displayedPane = card.stagePane
                }
            }

            // Divider
            Rectangle {
                id: divider
                width: parent.width
                height: 1
                y: 0
                color: Theme.border
            }

            // Lyrics / video / offline text header
            Item {
                id: stageHeader
                x: 0
                y: 15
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
                        visible: card.hasChapters || stageSection.displayedPane === "chapters"
                        anchors.verticalCenter: parent.verticalCenter
                        size: 22
                        iconSize: 13
                        icon: "list"
                        iconColor: stageSection.displayedPane === "chapters" ? Theme.accent : Theme.textMuted
                        onClicked: card.pane = stageSection.displayedPane === "chapters" ? "main" : "chapters"
                    }
                    IconButton {
                        id: subsTab
                        visible: card.hasSubs || stageSection.displayedPane === "subs"
                        anchors.verticalCenter: parent.verticalCenter
                        size: 22
                        iconSize: 14
                        icon: "cc"
                        iconColor: stageSection.displayedPane === "subs" ? Theme.accent : Theme.textMuted
                        onClicked: card.pane = stageSection.displayedPane === "subs" ? "main" : "subs"
                    }

                    // Pin the current lyric line as a small always-on-top
                    // window on each screen. Stays visible after the popup
                    // closes; click again to unpin.
                    IconButton {
                        id: lyricsPinButton
                        visible: MediaData.lyricPinned
                            || (!MediaData.videoOn && MediaData.lyricsAvailable)
                        anchors.verticalCenter: parent.verticalCenter
                        size: 22
                        iconSize: 13
                        icon: "pin"
                        iconColor: MediaData.lyricPinned ? Theme.accent : Theme.textMuted
                        onClicked: MediaData.toggleLyricPinned()
                    }
                }

                // Status of the offline copy
                Text {
                    anchors { right: parent.right; verticalCenter: parent.verticalCenter }
                    width: parent.width * 0.62
                    horizontalAlignment: Text.AlignRight
                    elide: Text.ElideRight
                    font.family: Theme.font
                    font.pixelSize: 11 * Theme.fontScale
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
                        : lyricsPinButton.hovered ? (MediaData.lyricPinned
                            ? "Unpin lyrics from screen"
                            : "Pin current lyric to screen")
                        : repeatButton.hovered ? (MediaData.repeatOne
                            ? "Repeat one enabled · replay after each finish"
                            : "Repeat current media after it finishes")
                        : volume.hovered ? "Volume " + Math.round((MediaData.muted ? 0 : MediaData.volume) * 100) + "%"
                        : eject.hovered ? "Back to the browser"
                        : mpvFullscreenButton.hovered ? (MediaData.mpvFullscreen ? "Exit fullscreen" : "Fullscreen")
                        : saveButton.hovered ? "Download options"
                        : playLocalButton.hovered ? "Play the offline copy"
                        : MediaData.offline ? ""
                        : save.job ? MediaData.jobStatus(save.job)
                        : save.saved ? "Saved offline"
                        : ""
                }
            }

            // Lyrics, or the video when a saved video is playing. The area
            // grows to a 16:9 frame and the two cross-fade.
            Item {
                id: stage
                x: 0
                y: 47
                width: parent.width
                // Keep a stable natural height. The MediaCard viewport clips
                // this stage as its edge travels; it is never hidden or resized
                // ahead of that edge.
                readonly property real fillHeight: Math.max(0,
                    card.libraryHeight - 36 - body.y - stageSection.y - y)
                height: stageSection.retainedStageHeight
                implicitHeight: height
                visible: true
                clip: true

                LyricsView {
                    anchors.fill: parent
                    visible: !card.videoStageRetained && stageSection.displayedPane === "main"
                }

                // Keep an outgoing video mounted until the moving viewport edge
                // has completely covered it. On expansion it is ready before
                // the edge reveals it.
                Loader {
                    id: stageLoader
                    anchors.fill: parent
                    active: card.videoStageRetained
                    source: "VideoStage.qml"
                    visible: active

                    onLoaded: {
                        item.screenName = card.screenName
                        card.claimVideo()
                    }
                }

                // Built only while shown: a long video has thousands of lines.
                // Retain the outgoing pane during a collapse so the viewport,
                // not a visibility toggle, decides when it disappears.
                Loader {
                    anchors.fill: parent
                    active: stageSection.displayedPane === "chapters"
                    visible: active
                    source: "ChaptersView.qml"
                }
                Loader {
                    anchors.fill: parent
                    active: stageSection.displayedPane === "subs"
                    visible: active
                    source: "SubtitlesView.qml"
                }
            }
        }
    }

    // ---- download sheet ------------------------------------------------------
    // Created only while it is open, so its controls and bindings do not
    // exist in the background.
    Loader {
        id: sheetLoader
        anchors { top: parent.top; left: parent.left; right: parent.right; margins: 1 }
        height: Math.ceil(card.implicitHeight) - 2
        active: card.sheetOpen
        visible: card.sheetOpen && MediaData.hasPlayer && !MediaData.localPlaying
            && !card.inLibrary && !card.inQueue && !card.inQueueAdd
        opacity: card.sheetOpen ? 1 : 0
        z: 3
        source: "DownloadSheet.qml"

        Behavior on opacity { NumberAnimation { duration: 160 } }

        onLoaded: {
            item.width = Qt.binding(() => sheetLoader.width)
            item.height = Qt.binding(() => sheetLoader.height)
            item.closed.connect(() => card.sheetOpen = false)
            item.showLibrary.connect(() => {
                card.sheetOpen = false
                card.navigateToPage("library")
            })
        }
    }

    // ---- current local playback queue ---------------------------------------
    IconButton {
        id: queueButton
        z: 3
        visible: MediaData.offline && MediaData.queue.length > 0
            && !card.inLibrary && !card.inQueue && !card.inQueueAdd && !card.sheetOpen
        anchors { top: parent.top; right: parent.right; topMargin: 12; rightMargin: 48 }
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
                font.pixelSize: 8 * Theme.fontScale
                font.weight: Font.Bold
            }
        }

        onClicked: card.navigateToPage("queue")
    }

    // ---- downloads library -----------------------------------------------------
    IconButton {
        z: 3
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
            card.navigateToPage("library")
        }
    }

    // The downloads page is heavy (a scan, a filtered model, list delegates).
    // It is created when opened and released when the popup closes.
    Loader {
        id: libraryLoader
        anchors { top: parent.top; left: parent.left; right: parent.right }
        height: card.libraryHeight
        z: 0
        enabled: card.outgoingPage === ""
        active: (card.inLibraryPage || card.outgoingPage === "library"
            || card.outgoingPage === "queueAdd"
            || card.pendingPage === "library" || card.pendingPage === "queueAdd")
            && card.active
        visible: card.inLibraryPage || card.outgoingPage === "library"
            || card.outgoingPage === "queueAdd"
        source: "LibraryView.qml"

        onLoaded: {
            item.width = Qt.binding(() => libraryLoader.width)
            item.height = Qt.binding(() => libraryLoader.height)
            item.queueSelectMode = Qt.binding(() => card.inQueueAdd || card.outgoingPage === "queueAdd")
            item.back.connect(() => card.navigateToPage(card.inQueueAdd ? "queue" : "player"))
            item.played.connect(() => card.navigateToPage("player"))
            item.addToQueue.connect(items => {
                MediaData.appendQueueItems(items)
                card.navigateToPage("queue")
            })
        }
    }

    // The local queue is a separate page so the player remains compact.
    Loader {
        id: queueLoader
        anchors { top: parent.top; left: parent.left; right: parent.right }
        height: card.libraryHeight
        z: 0
        enabled: card.outgoingPage === ""
        active: (card.inQueue || card.outgoingPage === "queue"
            || card.pendingPage === "queue") && card.active
        visible: card.inQueue || card.outgoingPage === "queue"
        source: "QueueView.qml"

        onLoaded: {
            item.width = Qt.binding(() => queueLoader.width)
            item.height = Qt.binding(() => queueLoader.height)
            item.back.connect(() => card.navigateToPage("player"))
            item.playRequested.connect(() => card.navigateToPage("player"))
            item.addRequested.connect(() => card.navigateToPage("queueAdd"))
        }
    }
}
