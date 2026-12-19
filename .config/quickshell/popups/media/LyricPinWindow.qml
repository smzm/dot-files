import Quickshell
import Quickshell.Wayland
import Quickshell.Io
import QtQuick
import "../../common"

// One-line lyric pinned to the screen. A separate layer-shell surface so it
// stays above normal windows and never repaints the bar or popup. The surface
// is a little larger than the pill and kept out of input with `mask`
// everywhere except the pill. Drag the pill to move it (double-click resets).
//
// The desktop behind the pill is blurred by the compositor through
// ext-background-effect-v1 (BackgroundEffect.blurRegion). The tint is kept
// fairly transparent so that blur is clearly visible through the glass.
PanelWindow {
    id: root

    required property var modelData
    screen: modelData

    readonly property bool shown: MediaData.lyricPinned && MediaData.hasPlayer
        && !MediaData.videoOn && MediaData.lyricsAvailable
        && MediaData.lyricPinText !== ""

    readonly property int pillHeight: 44
    readonly property int pillRadius: 22
    readonly property int sidePadding: 26
    // Long lines are elided rather than making the pill span the screen.
    readonly property int maxPillWidth: Math.min(720, Math.max(180, modelData.width - 56))

    readonly property int inset: 14
    readonly property int windowWidth: maxPillWidth + inset * 2
    readonly property int windowHeight: pillHeight + inset * 2

    // Home spot: centred, 10 px clear of the bar (the window has `inset`
    // transparent pixels around the pill, hence the -4).
    readonly property real homeLeft: Math.round((modelData.width - windowWidth) / 2)
    readonly property real homeTop: BarState.bottomDocked
        ? modelData.height - windowHeight - (Theme.barHeight - 4)
        : Theme.barHeight - 4

    // Drag state. While dragging the live offset is used; on release it is
    // saved to LyricPinData. Double-click the pill to put it back. The
    // offset is clamped so the pill always stays on screen.
    property bool dragging: false
    property real dragOffX: 0
    property real dragOffY: 0
    readonly property real wantX: dragging ? dragOffX : LyricPinData.offsetX
    readonly property real wantY: dragging ? dragOffY : LyricPinData.offsetY
    readonly property real minX: pill.width / 2 - modelData.width / 2
    readonly property real maxX: modelData.width / 2 - pill.width / 2
    readonly property real offX: Math.max(minX, Math.min(maxX, wantX))
    readonly property real offY: Math.max(-(homeTop + inset),
        Math.min(modelData.height - pillHeight - inset - homeTop, wantY))

    anchors.top: !BarState.bottomDocked
    anchors.bottom: BarState.bottomDocked
    anchors.left: true
    margins.left: Math.round(homeLeft + offX)
    margins.top: BarState.bottomDocked ? 0 : Math.round(homeTop + offY)
    margins.bottom: BarState.bottomDocked
        ? Math.round(modelData.height - windowHeight - (homeTop + offY)) : 0
    implicitWidth: windowWidth
    implicitHeight: windowHeight + nudge

    color: "transparent"
    exclusionMode: ExclusionMode.Ignore
    visible: root.shown || pill.opacity > 0.01

    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.namespace: "quickshell-lyric-pin"
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.None

    // Only the pill takes pointer input, so the empty parts of this surface
    // never block clicks on windows underneath.
    mask: Region {
        item: pill
        radius: root.pillRadius
    }

    // Ask the compositor to blur the desktop behind the pill's rounded shape.
    // GlassBackground exposes the rounded blur region and clears it while the
    // pill is hidden or faded out.
    BackgroundEffect.blurRegion: pill.blurRegion

    // Hyprland sometimes does not blur a layer that has only just appeared
    // (it started working after a workspace switch). The blur is therefore
    // switched on a moment after the window is mapped, and the surface is
    // nudged by a pixel so the compositor re-evaluates it.
    property bool blurReady: false
    property int nudge: 0
    onShownChanged: {
        if (shown) {
            blurDelay.restart()
        } else {
            blurDelay.stop()
            blurReady = false
            nudge = 0
        }
    }
    Component.onCompleted: if (shown) blurDelay.restart()
    Timer {
        id: blurDelay
        interval: 140
        onTriggered: {
            root.blurReady = true
            root.nudge = 1
            nudgeBack.restart()
        }
    }
    Timer {
        id: nudgeBack
        interval: 60
        onTriggered: root.nudge = 0
    }

    property real wheelRemainder: 0
    property string shownText: MediaData.lyricPinText
    property int lastLineIndex: MediaData.lyricPinIndex
    property real lineDirection: 1

    onShownTextChanged: root.swapLine()

    function swapLine() {
        const next = root.shownText
        if (next === currentLabel.text && !lineAnim.running)
            return

        const idx = MediaData.lyricPinIndex
        const dir = idx < root.lastLineIndex ? -1 : 1
        root.lastLineIndex = idx
        root.lineDirection = dir

        // Hand the old line over to the outgoing label at its current visual
        // position, so even fast wheel scrolling never flashes or jumps.
        oldLabel.text = currentLabel.text
        oldLabel.opacity = currentLabel.opacity
        oldLabel.slideOffset = currentLabel.slideOffset

        currentLabel.text = next
        currentLabel.opacity = 0
        currentLabel.slideOffset = dir * 9

        lineAnim.stop()
        lineAnim.start()
    }

    ParallelAnimation {
        id: lineAnim

        NumberAnimation {
            target: oldLabel
            property: "opacity"
            to: 0
            duration: 140
            easing.type: Easing.OutCubic
        }
        NumberAnimation {
            target: oldLabel
            property: "slideOffset"
            to: -root.lineDirection * 9
            duration: 180
            easing.type: Easing.OutCubic
        }
        NumberAnimation {
            target: currentLabel
            property: "opacity"
            to: 1
            duration: 190
            easing.type: Easing.OutCubic
        }
        NumberAnimation {
            target: currentLabel
            property: "slideOffset"
            to: 0
            duration: 230
            easing.type: Easing.OutCubic
        }
    }

    // The measured width of the current line, used to size the pill so it
    // hugs short lines and settles smoothly when the text changes.
    TextMetrics {
        id: metrics
        text: root.shownText
        font.family: MediaData.fontFor(root.shownText)
        font.pixelSize: 15 * Theme.fontScale
        font.weight: Font.DemiBold
    }

    // Polls the cursor position (layout coordinates) while a drag is held.
    Process {
        id: cursor

        property bool haveOrigin: false
        property real originX: 0
        property real originY: 0
        property real startX: 0
        property real startY: 0

        command: ["sh", "-c",
            "while :; do hyprctl cursorpos; sleep 0.01; done"]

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
                root.dragging = true
                root.dragOffX = cursor.startX + dx
                root.dragOffY = cursor.startY + dy
            }
        }
    }

    GlassBackground {
        id: pill

        readonly property bool hovered: wheelArea.containsMouse
        readonly property real contentWidth: lineViewport.width

        width: Math.min(root.maxPillWidth, Math.ceil(contentWidth) + root.sidePadding * 2)
        height: root.pillHeight
        x: Math.round((root.width - width) / 2)
        y: root.inset + (root.shown ? 0 : (BarState.bottomDocked ? 10 : -10))

        radius: root.pillRadius
        blurEnabled: root.blurReady
        // GlassBackground supplies the blur region, tint and sheen; only the
        // hover border changes here.
        borderColor: pill.hovered
            ? Qt.rgba(1, 1, 1, 0.40) : Qt.rgba(1, 1, 1, 0.24)

        opacity: root.shown ? 1 : 0
        scale: root.shown ? 1 : 0.94
        transformOrigin: Item.Center

        Behavior on width {
            NumberAnimation { duration: 300; easing.type: Easing.OutCubic }
        }
        Behavior on opacity {
            NumberAnimation {
                duration: root.shown ? 260 : 170
                easing.type: root.shown ? Easing.OutCubic : Easing.InCubic
            }
        }
        Behavior on y {
            enabled: !root.dragging
            NumberAnimation {
                duration: root.shown ? 300 : 190
                easing.type: root.shown ? Easing.OutCubic : Easing.InCubic
            }
        }
        Behavior on scale {
            NumberAnimation {
                duration: root.shown ? 300 : 190
                easing.type: root.shown ? Easing.OutCubic : Easing.InCubic
            }
        }
        Behavior on borderColor {
            ColorAnimation { duration: 130; easing.type: Easing.OutCubic }
        }

        Item {
            id: lineViewport

            x: Math.round((pill.width - pill.contentWidth) / 2)
            anchors.verticalCenter: parent.verticalCenter
            width: Math.min(root.maxPillWidth - root.sidePadding * 2,
                Math.ceil(metrics.advanceWidth))
            height: 26
            clip: true

            Text {
                id: oldLabel

                property real slideOffset: 0

                anchors.verticalCenter: parent.verticalCenter
                anchors.verticalCenterOffset: slideOffset
                width: parent.width
                horizontalAlignment: Text.AlignHCenter
                wrapMode: Text.NoWrap
                elide: Text.ElideRight
                color: Theme.text
                opacity: 0
                font.family: MediaData.fontFor(text)
                font.pixelSize: 15 * Theme.fontScale
                font.weight: Font.DemiBold
                renderType: Text.QtRendering
                antialiasing: true
            }

            Text {
                id: currentLabel

                property real slideOffset: 0

                anchors.verticalCenter: parent.verticalCenter
                anchors.verticalCenterOffset: slideOffset
                width: parent.width
                horizontalAlignment: Text.AlignHCenter
                wrapMode: Text.NoWrap
                elide: Text.ElideRight
                text: root.shownText
                color: Theme.text
                opacity: 1
                font.family: MediaData.fontFor(text)
                font.pixelSize: 15 * Theme.fontScale
                font.weight: Font.DemiBold
                renderType: Text.QtRendering
                antialiasing: true
            }
        }

        // Wheel over the pill steps through the lyrics. Scrolling up goes to
        // the previous line, scrolling down to the next.
        MouseArea {
            id: wheelArea

            anchors.fill: parent
            hoverEnabled: true
            acceptedButtons: Qt.LeftButton
            cursorShape: root.dragging ? Qt.ClosedHandCursor : Qt.ArrowCursor

            // Drag the pill. The window moves under the pointer, so the
            // pointer position inside it is useless for measuring the drag
            // (it lags the window and jitters). The compositor's cursor
            // position is absolute, so it is polled while the button is held
            // and the drag is the difference from where it started.
            onPressed: {
                root.dragOffX = root.offX
                root.dragOffY = root.offY
                cursor.haveOrigin = false
                cursor.startX = root.offX
                cursor.startY = root.offY
                cursor.running = true
            }
            onReleased: {
                cursor.running = false
                if (root.dragging) {
                    LyricPinData.setOffset(root.offX, root.offY)
                    root.dragging = false
                }
            }
            onCanceled: {
                cursor.running = false
                root.dragging = false
            }
            onDoubleClicked: LyricPinData.reset()

            onWheel: wheel => {
                const raw = wheel.angleDelta.y !== 0
                    ? wheel.angleDelta.y : wheel.pixelDelta.y * 3
                root.wheelRemainder += raw
                const steps = Math.trunc(root.wheelRemainder / 120)
                if (steps !== 0) {
                    root.wheelRemainder -= steps * 120
                    MediaData.scrollLyricPin(-steps)
                }
                wheel.accepted = true
            }
        }
    }
}
