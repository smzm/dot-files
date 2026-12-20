import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import QtQuick
import "Feeds.js" as Feeds
import "../../common"

// The pinned transcript window. It starts attached to the bar, can be dragged
// anywhere by its title and resized by its edges. Made low enough, it becomes
// a single row with one sentence. It never takes the keyboard.
//
// The layer surface covers the whole screen and never changes size. Only the
// glass panel inside it moves and grows, so every frame is drawn by the shell
// and nothing jumps. Clicks outside the panel pass through.
PanelWindow {
    id: root

    required property var modelData
    screen: modelData

    readonly property var style: TranscriptStyle.values
    readonly property var player: FeedData.pinPlayer
    readonly property bool shown: player !== null && FeedData.pinScreen === modelData.name
    readonly property real seconds: shown ? player.positionMs / 1000 : 0
    property bool settingsOpen: false

    // ---- size ---------------------------------------------------------------
    // Saved in TranscriptStyle, so it holds for every podcast. liveW / liveH
    // are the size while an edge is being dragged.
    property real liveW: -1
    property real liveH: -1
    readonly property real linePx: style.textSize * Theme.fontScale * 1.4
    readonly property real minW: Math.min(240, modelData.width)
    readonly property real minH: Math.ceil(linePx + 14)
    readonly property real wantW: Math.max(minW, liveW > 0 ? liveW : style.width)
    readonly property real wantH: Math.max(minH, liveH > 0 ? liveH : style.height)
    readonly property bool dictOpen: DictionaryData.owner === root && DictionaryData.word !== ""
    // Too low for the title bar and more than one line. It depends only on the
    // chosen size, so opening something never swaps the row for another view.
    readonly property bool compact: wantH < 2 * linePx + 56
    // Too small to hold the dictionary, so it slides out in a drawer.
    readonly property bool small: compact || wantH < 260

    // ---- place --------------------------------------------------------------
    property bool dragging: false
    property real dragX: 0
    property real dragY: 0
    readonly property bool moved: dragging || style.posX >= 0
    // The resting box: the size and place the person chose.
    readonly property real restW: Math.round(Math.min(wantW, modelData.width))
    readonly property real restH: Math.round(Math.min(wantH, modelData.height - Theme.barHeight))
    readonly property real homeX: modelData.width - restW - 12
    readonly property real homeY: BarState.bottomDocked
        ? modelData.height - restH - Theme.barHeight : Theme.barHeight
    readonly property real atX: Math.round(Math.max(0, Math.min(modelData.width - restW,
        dragging ? dragX : style.posX >= 0 ? style.posX : homeX)))
    readonly property real atY: Math.round(Math.max(0, Math.min(modelData.height - restH,
        dragging ? dragY : style.posY >= 0 ? style.posY : homeY)))

    // ---- opening and closing -------------------------------------------------
    // Something opens downwards, or upwards when there is no room below.
    readonly property real floor: modelData.height - (BarState.bottomDocked ? Theme.barHeight : 0)
    readonly property real drawerH: Math.max(0,
        Math.min(220, modelData.height - Theme.barHeight - restH))
    readonly property bool drawerUp: atY + restH + drawerH > floor
    readonly property bool drawerOpen: dictOpen && small && !settingsOpen

    readonly property real setW: Math.min(Math.max(restW, 380), modelData.width)
    readonly property real setH: Math.min(Math.max(restH, 460), modelData.height - Theme.barHeight)
    readonly property real setLeft: atX + setW > modelData.width
        ? Math.max(0, atX + restW - setW) : atX
    readonly property real setTop: atY + setH > floor ? Math.max(0, atY + restH - setH) : atY

    // The panel's four edges. An edge that should stay put never changes, so
    // it cannot shake; only the edges that move are animated.
    readonly property bool animate: shown && !dragging && sheet.opacity > 0.99
    readonly property int slideMs: 340

    property real edgeLeft: settingsOpen ? setLeft : atX
    property real edgeRight: settingsOpen ? setLeft + setW : atX + restW
    property real edgeTop: settingsOpen ? setTop
        : drawerOpen && drawerUp ? atY - drawerH : atY
    property real edgeBottom: settingsOpen ? setTop + setH
        : drawerOpen && !drawerUp ? atY + restH + drawerH : atY + restH
    // 0 to 1 as settings open, to carry the buttons along.
    property real setMix: settingsOpen ? 1 : 0

    Behavior on edgeLeft { enabled: root.animate; NumberAnimation { duration: root.slideMs; easing.type: Easing.OutCubic } }
    Behavior on edgeRight { enabled: root.animate; NumberAnimation { duration: root.slideMs; easing.type: Easing.OutCubic } }
    Behavior on edgeTop { enabled: root.animate; NumberAnimation { duration: root.slideMs; easing.type: Easing.OutCubic } }
    Behavior on edgeBottom { enabled: root.animate; NumberAnimation { duration: root.slideMs; easing.type: Easing.OutCubic } }
    Behavior on setMix { enabled: root.animate; NumberAnimation { duration: root.slideMs; easing.type: Easing.OutCubic } }

    function lookUp(word) {
        if (word === "")
            return
        player.stop()   // pauses
        DictionaryData.lookup(word, root)
    }

    // Stay mapped until the slide-out has finished.
    visible: shown || sheet.opacity > 0.01
    anchors { top: true; bottom: true; left: true; right: true }
    // Takes a pixel off the surface once, for the blur fix below.
    margins.bottom: nudge
    // Only the panel takes the pointer.
    mask: Region {
        x: Math.round(sheet.x)
        y: Math.round(sheet.y)
        width: Math.round(sheet.width)
        height: Math.round(sheet.height)
    }

    // Hyprland may not blur a layer that has only just appeared, so blur is
    // switched on a moment later and the surface nudged by a pixel.
    property bool blurReady: false
    property int nudge: 0
    readonly property bool wantsBlur: shown && style.blur
    onWantsBlurChanged: {
        blurReady = false
        if (wantsBlur)
            blurDelay.restart()
    }
    Component.onCompleted: if (wantsBlur) blurDelay.restart()

    Timer {
        id: blurDelay
        interval: 340 // after the slide-in
        onTriggered: {
            root.blurReady = root.wantsBlur
            root.nudge = 1
            nudgeBack.restart()
        }
    }
    Timer {
        id: nudgeBack
        interval: 60
        onTriggered: root.nudge = 0
    }
    color: "transparent"
    exclusionMode: ExclusionMode.Ignore

    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.namespace: "quickshell-transcript"
    // The keyboard is only needed for the language search in settings.
    WlrLayershell.keyboardFocus: settingsOpen ? WlrKeyboardFocus.OnDemand
        : WlrKeyboardFocus.None

    BackgroundEffect.blurRegion: sheet.blurActive ? blurBox : null

    Region {
        id: blurBox
        x: Math.round(sheet.x)
        y: Math.round(sheet.y)
        width: Math.round(sheet.width)
        height: Math.round(sheet.height)
        radius: Math.round(root.style.radius)
    }

    // The window moves under the pointer during a drag, so the compositor's
    // own cursor position is read instead (as the lyric pill does).
    Process {
        id: cursor

        property bool haveOrigin: false
        property real originX: 0
        property real originY: 0
        property real startX: 0
        property real startY: 0
        property real startW: 0
        property real startH: 0
        // The edge being resized (-1, 0, 1 each way); 0, 0 moves the window.
        property int edgeX: 0
        property int edgeY: 0

        function begin(ex, ey) {
            edgeX = ex
            edgeY = ey
            haveOrigin = false
            startX = root.atX
            startY = root.atY
            startW = root.restW
            startH = root.restH
            running = true
        }

        command: ["sh", "-c", "while :; do hyprctl cursorpos; sleep 0.01; done"]

        stdout: SplitParser {
            onRead: line => {
                const m = line.match(/(-?\d+(?:\.\d+)?)\s*,\s*(-?\d+(?:\.\d+)?)/)
                if (!m)
                    return
                const x = parseFloat(m[1])
                const y = parseFloat(m[2])
                if (!cursor.haveOrigin) {
                    cursor.haveOrigin = true
                    cursor.originX = x
                    cursor.originY = y
                    return
                }
                const dx = x - cursor.originX
                const dy = y - cursor.originY
                if (!root.dragging && Math.abs(dx) + Math.abs(dy) < 4)
                    return
                const ex = cursor.edgeX
                const ey = cursor.edgeY
                if (ex === 0 && ey === 0) {
                    root.dragX = cursor.startX + dx
                    root.dragY = cursor.startY + dy
                } else {
                    // The opposite edge stays put, and the screen is the limit.
                    const screenW = root.modelData.width
                    const screenH = root.modelData.height - Theme.barHeight
                    const w = ex === 0 ? cursor.startW : Math.max(root.minW, Math.min(
                        ex > 0 ? screenW - cursor.startX : cursor.startX + cursor.startW,
                        cursor.startW + ex * dx))
                    const h = ey === 0 ? cursor.startH : Math.max(root.minH, Math.min(
                        ey > 0 ? root.modelData.height - cursor.startY
                            : cursor.startY + cursor.startH,
                        screenH, cursor.startH + ey * dy))
                    root.liveW = w
                    root.liveH = h
                    root.dragX = ex < 0 ? cursor.startX + cursor.startW - w : cursor.startX
                    root.dragY = ey < 0 ? cursor.startY + cursor.startH - h : cursor.startY
                }
                root.dragging = true
            }
        }
    }

    function endDrag(save) {
        // A plain click (no drag) outside the dictionary card dismisses it.
        const dismiss = save && !dragging && dictOpen
            && cursor.edgeX === 0 && cursor.edgeY === 0
        cursor.running = false
        if (dragging && save) {
            TranscriptStyle.set("posX", Math.round(atX))
            TranscriptStyle.set("posY", Math.round(atY))
            if (liveW > 0) {
                TranscriptStyle.set("width", Math.round(liveW))
                TranscriptStyle.set("height", Math.round(liveH))
            }
        }
        dragging = false
        liveW = -1
        liveH = -1
        if (dismiss)
            drawerCard.dismiss()
    }

    onShownChanged: if (!shown) {
        endDrag(false)
        if (DictionaryData.owner === root)
            DictionaryData.close()
        settingsOpen = false
    }

    GlassBackground {
        id: sheet

        // The slide on showing and hiding, apart from the edges above.
        property real slide: root.shown ? 0 : (BarState.bottomDocked ? 24 : -24)

        x: root.edgeLeft
        y: root.edgeTop + slide
        width: root.edgeRight - root.edgeLeft
        height: root.edgeBottom - root.edgeTop
        clip: true
        opacity: root.shown ? 1 : 0
        radius: root.style.radius
        blurEnabled: root.blurReady
        color: {
            const c = Qt.color(root.style.background)
            // Blur needs a thin tint to show through; a gradient replaces it.
            const alpha = root.style.blur ? root.style.backgroundOpacity * 0.4
                : root.style.gradientOn ? 0 : root.style.backgroundOpacity
            return Qt.rgba(c.r, c.g, c.b, alpha)
        }
        borderColor: Qt.rgba(0.5, 0.5, 0.5, 0.28)
        sheenOpacity: root.style.blur ? 0.5 : 0

        Behavior on opacity { NumberAnimation { duration: 220; easing.type: Easing.OutCubic } }
        Behavior on slide { NumberAnimation { duration: 300; easing.type: Easing.OutCubic } }

        Rectangle {
            anchors.fill: parent
            radius: root.style.radius
            visible: !root.style.blur && root.style.gradientOn
            opacity: root.style.backgroundOpacity
            gradient: Gradient {
                orientation: root.style.gradientSide ? Gradient.Horizontal : Gradient.Vertical
                GradientStop { position: 0; color: root.style.gradientFrom }
                GradientStop { position: 1; color: root.style.gradientTo }
            }
        }

        HoverHandler { id: hover }

        // The resting box inside the panel. It stays at the same spot on the
        // screen while the panel grows around it.
        Item {
            id: restBox

            x: root.atX - root.edgeLeft
            y: root.atY - root.edgeTop
            width: root.restW
            height: root.restH
        }

        // The title bar (the whole row when compact) is the drag handle.
        // Double-click sends the window home.
        MouseArea {
            x: restBox.x * (1 - root.setMix)
            y: restBox.y * (1 - root.setMix)
            width: root.settingsOpen ? parent.width : restBox.width
            height: root.compact && !root.settingsOpen ? restBox.height : 40
            cursorShape: root.dragging ? Qt.ClosedHandCursor : Qt.OpenHandCursor
            onPressed: cursor.begin(0, 0)
            onReleased: root.endDrag(true)
            onCanceled: root.endDrag(false)
            onDoubleClicked: TranscriptStyle.resetPosition()
        }

        // Transcript, in the resting box. It keeps its size, so nothing in it
        // wraps or moves while the drawer slides.
        Item {
            x: restBox.x
            y: restBox.y
            width: restBox.width
            height: restBox.height
            opacity: 1 - root.setMix
            visible: opacity > 0.01

            CurrentLine {
                anchors {
                    fill: parent
                    leftMargin: 12
                    // Room for the buttons is always kept, so the words do not
                    // move when they appear.
                    rightMargin: controls.width + 12
                }
                visible: root.compact && FeedData.transcript.length > 0
                segments: root.shown && root.compact ? FeedData.transcript : []
                position: root.seconds
                textSize: root.style.textSize
                textColor: root.style.textColor
                fontFamily: root.style.font
                lookup: root.style.dictEnabled
                onWordRequested: word => root.lookUp(word)
                scrollSeek: true
                onSeekRequested: ms => root.player.seekTo(ms)
            }

            Text {
                anchors {
                    fill: parent
                    leftMargin: 12
                    rightMargin: controls.width + 12
                }
                visible: root.compact && FeedData.transcript.length === 0
                verticalAlignment: Text.AlignVCenter
                elide: Text.ElideRight
                text: status.text
                color: root.style.textColor
                opacity: 0.7
                font.family: Theme.font
                font.pixelSize: 11 * Theme.fontScale
            }

            Item {
                id: content

                visible: !root.compact
                anchors {
                    fill: parent
                    topMargin: 40
                    leftMargin: 10
                    rightMargin: 10
                    bottomMargin: 6
                }

                LyricsView {
                    id: lyrics

                    anchors.fill: parent
                    visible: FeedData.transcript.length > 0

                    segments: root.shown && !root.compact ? FeedData.transcript : []
                    activeIndex: Feeds.activeSegment(segments, root.seconds)
                    position: root.seconds
                    textSize: root.style.textSize
                    textColor: root.style.textColor
                    fontFamily: root.style.font
                    leading: root.style.leading
                    others: root.style.others
                    scrollSeek: true
                    onSeekRequested: ms => root.player.seekTo(ms)
                    lookup: root.style.dictEnabled
                    onWordRequested: word => root.lookUp(word)
                }

                Text {
                    id: status

                    anchors.centerIn: parent
                    width: parent.width - 20
                    visible: FeedData.transcript.length === 0
                    horizontalAlignment: Text.AlignHCenter
                    wrapMode: Text.Wrap
                    text: FeedData.transcriptError || FeedData.transcriptStatus
                        || (FeedData.transcriptDone ? "No speech was found." : "Press CC to transcribe.")
                    color: root.style.textColor
                    opacity: 0.7
                    font.family: Theme.font
                    font.pixelSize: 11 * Theme.fontScale
                }

                // A large window shows the meaning over the transcript.
                DictionaryCard {
                    anchors.fill: parent
                    host: root
                    suppressed: root.small || root.settingsOpen
                    closeOnBackground: true
                    onPlayRequested: root.player.start()
                }
            }
        }

        // A small window slides the meaning out below the row, or above it.
        // The card has a fixed size and rides the moving edge.
        Item {
            id: drawer

            x: restBox.x
            y: root.drawerUp ? 0 : restBox.y + restBox.height
            width: restBox.width
            height: Math.max(0, root.drawerUp ? restBox.y : parent.height - y)
            visible: root.small && root.setMix < 0.99 && height > 0.5
            opacity: 1 - root.setMix
            clip: true

            DictionaryCard {
                id: drawerCard

                x: 6
                y: root.drawerUp ? 6 : drawer.height - height - 6
                width: drawer.width - 12
                height: Math.max(0, root.drawerH - 6)
                host: root
                fadeMs: root.slideMs
                suppressed: !root.small || root.settingsOpen
                closeOnBackground: true
                onPlayRequested: root.player.start()
            }
        }

        // Settings get a see-through backing, so changes can be previewed.
        // They are laid out at full size and revealed as the panel grows.
        Rectangle {
            x: 10
            y: 40
            width: root.setW - 20
            height: root.setH - 46
            radius: 10
            color: "#D91C1C1E"
            opacity: root.setMix
            visible: opacity > 0.01

            TranscriptSettings {
                anchors.fill: parent
                anchors.margins: 10
            }
        }

        Text {
            visible: !root.compact || root.settingsOpen
            x: restBox.x * (1 - root.setMix) + 18
            y: controls.y + (controls.height - height) / 2
            width: Math.max(0, controls.x - x - 8)
            text: root.player ? root.player.title : ""
            elide: Text.ElideRight
            color: root.style.textColor
            opacity: 0.65
            font.family: Feeds.needsPersianFont(text) ? Theme.persianFont : Theme.font
            font.pixelSize: 10 * Theme.fontScale
        }

        Row {
            id: controls

            // At rest they belong to the resting box; with settings open they
            // travel to the top of the panel.
            x: (restBox.x + restBox.width) * (1 - root.setMix)
                + parent.width * root.setMix - width - 6
            y: (restBox.y + (root.compact ? (restBox.height - height) / 2 : 6))
                * (1 - root.setMix) + 6 * root.setMix
            // In the single row the buttons show only under the pointer.
            readonly property bool wanted: !root.compact || hover.hovered
                || drawerCard.visible || root.setMix > 0
            opacity: wanted ? 1 : 0
            enabled: wanted
            spacing: 2

            Behavior on opacity { NumberAnimation { duration: 180 } }

            IconButton {
                size: 28
                iconSize: 14
                visible: !FeedData.transcriptLoading && !FeedData.transcriptDone
                icon: "cc"
                iconColor: root.style.textColor
                onClicked: FeedData.requestTranscript()
            }

            IconButton {
                size: 28
                iconSize: 14
                enabled: root.player !== null
                icon: root.player && root.player.playing ? "pause" : "play"
                iconColor: root.style.textColor
                onClicked: root.player.togglePlayback()

                BusyRing {
                    anchors.fill: parent
                    running: root.player !== null && root.player.loading
                }
            }

            IconButton {
                size: 28
                iconSize: 14
                icon: "gear"
                iconColor: root.settingsOpen ? Theme.accent : root.style.textColor
                onClicked: root.settingsOpen = !root.settingsOpen
            }

            IconButton {
                size: 28
                iconSize: 14
                icon: "close"
                iconColor: root.style.textColor
                onClicked: {
                    if (root.player)
                        root.player.stop()   // pauses, keeping the position
                    FeedData.pinPlayer = null
                }
            }
        }

        // Resize handles: the four edges, then the four corners on top.
        Repeater {
            model: [[-1, 0], [1, 0], [0, -1], [0, 1], [-1, -1], [1, -1], [-1, 1], [1, 1]]

            MouseArea {
                required property var modelData
                readonly property int ex: modelData[0]
                readonly property int ey: modelData[1]

                width: ex === 0 ? sheet.width - 24 : ey === 0 ? 7 : 12
                height: ey === 0 ? sheet.height - 24 : ex === 0 ? 5 : 12
                x: ex < 0 ? 0 : ex > 0 ? sheet.width - width : 12
                y: ey < 0 ? 0 : ey > 0 ? sheet.height - height : 12
                enabled: !root.settingsOpen && !root.dictOpen
                visible: enabled
                cursorShape: ex === 0 ? Qt.SizeVerCursor : ey === 0 ? Qt.SizeHorCursor
                    : ex === ey ? Qt.SizeFDiagCursor : Qt.SizeBDiagCursor
                onPressed: cursor.begin(ex, ey)
                onReleased: root.endDrag(true)
                onCanceled: root.endDrag(false)
            }
        }
    }
}
