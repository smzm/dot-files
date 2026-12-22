import Quickshell
import Quickshell.Wayland
import Quickshell.Hyprland
import Quickshell.Widgets
import QtQuick
import QtQuick.Effects
import QtQuick.Shapes
import "../common"

// The app dock. One per screen; it is only on screen while the workspace that
// is active on that screen has no windows, and it slides away as soon as one
// opens (for example the app that was just started from the dock).
//
//   - Left click starts the app (the icon bounces until its window appears).
//   - Right click opens a small menu: open, the app's own actions, move, unpin.
//   - Drag an app sideways to put it somewhere else; the others make room.
//   - The "+" tile opens the app picker where installed apps are pinned. It is
//     only there while the bar is in edit mode: double-click the bar so its
//     settings button shows, and the dock appears with the "+" (even over open
//     windows); double-click again and both go.
//
// It sits at the top or bottom edge (DockData.position), next to the bar if
// they share an edge, never over it.
PanelWindow {
    id: root

    required property var modelData
    screen: modelData

    // ---- When the dock is wanted -------------------------------------------
    // Read from the monitor list (a property) rather than monitorFor(), so
    // this updates by itself once Hyprland has reported its monitors.
    readonly property var monitor: {
        const list = Hyprland.monitors.values
        for (let i = 0; i < list.length; i++) {
            if (list[i].name === modelData.name)
                return list[i]
        }
        return null
    }
    readonly property var workspace: monitor ? monitor.activeWorkspace : null
    readonly property bool workspaceEmpty:
        workspace !== null && workspace.toplevels.values.length === 0
    // The "+" tile only exists while this screen's bar is in edit mode.
    readonly property bool editing: BarState.isEditing(modelData.name)
    // Edit mode brings the dock up even over open windows, so it can be
    // arranged and added to from any workspace.
    readonly property bool wanted: DockData.enabled
        && (editing || (workspaceEmpty && DockData.slots.length > 0))

    // `shown` follows `wanted` with a short delay on the way in, so flicking
    // through workspaces does not make the dock flash on every empty one. It
    // leaves immediately.
    property bool shown: false
    property bool launchedHere: false

    onWantedChanged: {
        if (wanted) {
            showTimer.restart()
        } else {
            showTimer.stop()
            shown = false
            closeMenu()
            dragId = ""
            if (launchedHere) {
                launchedHere = false
                DockData.stopLaunching()
            }
        }
    }

    Component.onCompleted: {
        if (wanted)
            showTimer.restart()
    }

    Timer {
        id: showTimer
        interval: 140
        onTriggered: root.shown = root.wanted
    }

    // ---- Geometry ----------------------------------------------------------
    readonly property bool atBottom: DockData.atBottom
    // Direction icons grow and lift: away from the screen edge.
    readonly property int liftDir: atBottom ? -1 : 1

    readonly property real base: DockData.iconSize
    readonly property real gap: 14
    readonly property real pitch: base + gap
    readonly property real pad: 14
    readonly property int count: DockData.slots.length
    // Every app, plus the "+" tile while editing.
    readonly property int tiles: count + (editing ? 1 : 0)
    readonly property real cardW: pad * 2 + Math.max(1, tiles) * pitch - gap
    // Gap between the card and the screen edge (or the bar). The window itself
    // sits flush with the edge, so the shadow has the whole strip to fall into.
    readonly property real edgeGap: 16
    // Colour for lines, plates and outlines: white on a dark card, black on a
    // light one. With the card switched off the icons sit on the wallpaper.
    readonly property color tone: DockData.cardIsLight ? "#000000" : "#FFFFFF"
    readonly property color ink: DockData.cardIsLight ? "#1C1C1E" : Theme.text
    function toned(a) {
        return Qt.rgba(tone.r, tone.g, tone.b, a)
    }
    readonly property real cardH: base + pad * 2
    // Room above the card for magnified icons, a bouncing icon and a label.
    readonly property real zoomRoom: Math.round(base * 0.34) + 8
    readonly property real overflow: Math.round(base * 0.7) + 64
    readonly property real dpr: Math.max(1, modelData.devicePixelRatio || 1)
    // Icons are rasterised once at their largest on-screen size and only
    // scaled down, so they stay sharp while magnified.
    readonly property int iconPx: Math.round(base * 0.88 * 1.4 * dpr)

    // ---- Window ------------------------------------------------------------
    anchors {
        left: true
        right: true
        top: !root.atBottom
        bottom: root.atBottom
    }
    margins.top: 0
    margins.bottom: 0

    // Normal respects the bar's reserved space (so the dock never covers the
    // bar when both are on one edge) and reserves nothing itself.
    exclusionMode: ExclusionMode.Normal
    // Tall enough for the context menu; only the dock's own strip (or the
    // whole window while the menu is open) takes pointer input, see `mask`.
    implicitHeight: Math.ceil(cardH + edgeGap + 280)
    color: "transparent"

    visible: shown || dock.opacity > 0.01
    mask: Region { item: hit }

    // The card uses the shared frosted-glass background; only its rounded
    // shape is blurred, not the whole input/shadow window.
    BackgroundEffect.blurRegion: glass.blurRegion

    WlrLayershell.layer: WlrLayer.Top
    WlrLayershell.namespace: "quickshell-dock"
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.None

    // ---- Drag and drop -----------------------------------------------------
    // While an app is dragged, `dragIds` is the order at the start, `dragTo`
    // the place the app would take if dropped now, and `previewSlots` where
    // every tile belongs in that case (id -> place), so the others slide aside.
    property string dragId: ""
    property var dragIds: []
    property int dragTo: -1
    readonly property var previewSlots: {
        const map = {}
        if (dragId === "")
            return map
        const order = dragIds.filter(id => id !== dragId)
        order.splice(Math.max(0, Math.min(order.length, dragTo)), 0, dragId)
        for (let i = 0; i < order.length; i++)
            map[order[i]] = i
        return map
    }

    function beginDrag(cell) {
        cell.dragX = cell.x
        dragIds = DockData.slots.map(s => s.id)
        dragTo = cell.index
        dragId = cell.modelData.id
    }

    function endDrag(id) {
        DockData.moveTo(id, dragTo)
        // Clear a moment later so the tiles do not jump while the model
        // catches up with the new order.
        Qt.callLater(() => {
            dragId = ""
            dragIds = []
        })
    }

    // ---- Name label --------------------------------------------------------
    // One bubble for the whole dock (drawn above everything, not inside a
    // tile): it follows the app tile under the pointer.
    property var tipCell: null
    property var tipLast: null
    onTipCellChanged: {
        if (tipCell)
            tipLast = tipCell
    }

    // ---- Context menu state ------------------------------------------------
    property bool menuVisible: false
    property var menuSlot: null
    property real menuCenterX: 0
    property var menuRows: []

    function closeMenu() {
        menuVisible = false
    }

    function openMenu(cell) {
        const entry = cell.entry
        const rows = [{ kind: "open", label: "Open", icon: "play" }]
        const actions = entry && entry.actions ? entry.actions : []
        for (let i = 0; i < actions.length && i < 4; i++)
            rows.push({ kind: "action", label: actions[i].name,
                        icon: "chevronright", action: actions[i] })
        rows.push({ kind: "sep" })
        rows.push({ kind: "left", label: "Move left", icon: "chevronleft",
                    disabled: cell.index <= 0 })
        rows.push({ kind: "right", label: "Move right", icon: "chevronright",
                    disabled: cell.index >= root.count - 1 })
        rows.push({ kind: "sep" })
        rows.push({ kind: "unpin", label: "Unpin from dock", icon: "trash",
                    danger: true })

        menuSlot = cell.modelData
        menuCenterX = cell.mapToItem(stage, cell.width / 2, 0).x
        menuRows = rows
        menuVisible = true
    }

    function runMenu(row) {
        const slot = menuSlot
        closeMenu()
        if (!slot)
            return
        if (row.kind === "open") {
            launchedHere = true
            DockData.launch(slot.entry, slot.id)
        } else if (row.kind === "action") {
            row.action.execute()
        } else if (row.kind === "left") {
            DockData.move(slot.id, -1)
        } else if (row.kind === "right") {
            DockData.move(slot.id, 1)
        } else if (row.kind === "unpin") {
            DockData.unpin(slot.id)
        }
    }

    // ---- Frosted backdrop --------------------------------------------------
    // The dock only shows over an empty workspace, so all that is behind it is
    // the wallpaper. It is blurred here, once for the whole screen, and the
    // card shows the part of it behind itself. This works even where the
    // compositor does not blur the surface.
    readonly property real cardRadius: Math.min(28, cardH * 0.36)
    readonly property bool hasWallpaper: DockData.showBackground
        && wallImage.status === Image.Ready
    // Screen y of this window's top edge (the bar takes the strip it sits on).
    readonly property real barReserve:
        (atBottom === BarState.bottomDocked) ? Theme.barHeight : 0
    readonly property real winTop: atBottom
        ? modelData.height - barReserve - height : barReserve

    Image {
        id: wallImage
        visible: false
        width: modelData.width
        height: modelData.height
        source: root.visible && DockData.showBackground ? WallpaperData.url : ""
        fillMode: Image.PreserveAspectCrop
        asynchronous: true
        cache: false
        // Half resolution is plenty for something that gets blurred.
        sourceSize: Qt.size(Math.round(modelData.width * 0.5),
            Math.round(modelData.height * 0.5))
    }

    MultiEffect {
        id: wallBlur
        visible: false
        width: modelData.width
        height: modelData.height
        source: wallImage
        blurEnabled: true
        blurMax: 64
        blur: GlassData.blur
        saturation: 0.7
        brightness: 0.1
    }

    // ---- Content -----------------------------------------------------------
    Item {
        id: stage
        anchors.fill: parent

        // The area that takes pointer input. Everything else in this window
        // is transparent to the desktop. While the menu is open it grows to
        // the whole window so a click anywhere outside closes the menu.
        Item {
            id: hit
            width: root.menuVisible ? stage.width : root.cardW + 280
            height: root.menuVisible ? stage.height : root.cardH + root.overflow + root.edgeGap
            x: (stage.width - width) / 2
            y: root.atBottom ? stage.height - height : 0

            MouseArea {
                anchors.fill: parent
                enabled: root.menuVisible
                acceptedButtons: Qt.AllButtons
                onClicked: root.closeMenu()
            }
        }

        // The dock card.
        Item {
            id: dock

            width: root.cardW
            height: root.cardH
            x: Math.round((stage.width - width) / 2)

            readonly property real restY: root.atBottom
                ? stage.height - height - root.edgeGap : root.edgeGap
            readonly property real hiddenY: root.atBottom
                ? stage.height + 60 : -(height + 60)

            y: root.shown ? restY : hiddenY
            opacity: root.shown ? 1 : 0
            scale: root.shown ? 1 : 0.92
            transformOrigin: root.atBottom ? Item.Bottom : Item.Top

            // It rises from its edge with a small settle, and leaves a little
            // faster than it came.
            Behavior on y {
                NumberAnimation {
                    duration: root.shown ? 460 : 240
                    easing.type: root.shown ? Easing.OutBack : Easing.InCubic
                    easing.overshoot: 0.8
                }
            }
            Behavior on opacity {
                NumberAnimation { duration: root.shown ? 240 : 180 }
            }
            Behavior on scale {
                NumberAnimation {
                    duration: root.shown ? 400 : 220
                    easing.type: Easing.OutCubic
                }
            }
            // Pinning or unpinning an app grows or shrinks the card smoothly.
            Behavior on width {
                NumberAnimation { duration: 300; easing.type: Easing.OutCubic }
            }

            // The blurred wallpaper behind the card, cut to its rounded shape.
            // Not live: the wallpaper and blur only change when the dock
            // slides/resizes or the wallpaper or glass setting changes. A live
            // source repainted this full-screen blur every frame while the
            // dock was on screen, even though it was perfectly still.
            ShaderEffectSource {
                id: wallCrop
                visible: false
                width: dock.width
                height: dock.height
                sourceItem: wallBlur
                sourceRect: Qt.rect(dock.x, root.winTop + dock.y,
                    dock.width, dock.height)
                live: false
                onSourceRectChanged: scheduleUpdate()
                onWidthChanged: scheduleUpdate()
                onHeightChanged: scheduleUpdate()

                Connections {
                    target: wallImage
                    function onStatusChanged() { wallCrop.scheduleUpdate() }
                    function onSourceChanged() { wallCrop.scheduleUpdate() }
                }
                Connections {
                    target: DockData
                    function onShowBackgroundChanged() { wallCrop.scheduleUpdate() }
                }
                Connections {
                    target: GlassData
                    function onBlurChanged() { wallCrop.scheduleUpdate() }
                }
                Connections {
                    target: root
                    function onShownChanged() { wallCrop.scheduleUpdate() }
                }
            }

            Item {
                id: wallMask
                visible: false
                width: dock.width
                height: dock.height
                layer.enabled: true
                Rectangle {
                    anchors.fill: parent
                    radius: root.cardRadius
                }
            }

            MultiEffect {
                anchors.fill: parent
                visible: root.hasWallpaper
                source: wallCrop
                maskEnabled: true
                maskSource: wallMask
                maskThresholdMin: 0.5
                maskSpreadAtMin: 1.0
            }

            // The same shared frosted glass as the pinned lyric pill: 40%
            // tinted glass, compositor blur, faint top sheen. The dock's
            // saved colour/opacity still control the tint, and the card keeps
            // its soft drop shadow.
            GlassBackground {
                id: glass
                anchors.fill: parent
                visible: DockData.showBackground
                radius: root.cardRadius
                color: DockData.cardColor
                borderColor: root.toned(DockData.cardIsLight ? 0.16 : 0.24)
                shadowEnabled: true
                shadowColor: "#000000"
                shadowOpacity: DockData.cardIsLight ? 0.2 : 0.3
                shadowBlurMax: 64
                shadowBlurMultiplier: 2.0
                shadowBlur: 1.0
                shadowScale: 1.04
                shadowVerticalOffset: Math.round(root.base * 0.22)
                shadowHorizontalOffset: 0
            }

            // Divider before the "+" tile.
            Rectangle {
                visible: root.count > 0 && root.editing
                width: 1
                height: root.base * 0.56
                radius: 0.5
                color: root.toned(0.15)
                x: root.pad + root.count * root.pitch - root.gap / 2 - 0.5
                y: root.pad + (root.base - height) / 2
                Behavior on x {
                    NumberAnimation { duration: 280; easing.type: Easing.OutCubic }
                }
            }

            // Tracks the pointer over the card and the strip just above it
            // where magnified icons reach (the margin). It lives on the card
            // itself, NOT on an item stacked over the tiles: an overlay with a
            // HoverHandler stops the tiles' MouseAreas from getting plain hover,
            // so the name label never appeared. Passive: it takes no clicks.
            HoverHandler {
                id: dockHover
                blocking: false
                margin: root.zoomRoom
            }

            Repeater {
                model: ScriptModel {
                    values: root.editing
                        ? DockData.slots.concat([{ id: "__add__", entry: null }])
                        : DockData.slots
                    objectProp: "id"
                }

                delegate: Item {
                    id: cell

                    required property int index
                    required property var modelData

                    readonly property bool isAdd: modelData.id === "__add__"
                    readonly property var entry: modelData.entry
                    readonly property bool hovered: tileMouse.containsMouse
                    readonly property bool launching:
                        !isAdd && DockData.launchingId === modelData.id

                    width: root.base
                    height: root.base
                    y: root.pad
                    x: dragging ? dragX : root.pad + slot * root.pitch
                    // The hovered tile (and its name label) paints above its
                    // neighbours.
                    z: dragging ? 30 : (hovered ? 10 : 0)

                    // Drag and drop: the tile follows the pointer (dragX)
                    // while the others take the places in `previewSlots`.
                    readonly property bool dragging: !isAdd && root.dragId === modelData.id
                    property real dragX: 0
                    readonly property int slot: {
                        if (isAdd || root.dragId === "")
                            return index
                        const place = root.previewSlots[modelData.id]
                        return place === undefined ? index : place
                    }

                    // Tiles slide into place when the order changes, but a new
                    // tile does not slide in from the left edge.
                    property bool placed: false
                    Behavior on x {
                        enabled: cell.placed && !cell.dragging
                        NumberAnimation { duration: 300; easing.type: Easing.OutCubic }
                    }

                    // Entrance: each icon pops up a moment after the previous.
                    property bool reveal: false
                    property real appear: reveal ? 1 : 0
                    Behavior on appear {
                        SequentialAnimation {
                            PauseAnimation {
                                duration: cell.reveal ? 70 + Math.min(cell.index, 9) * 30 : 0
                            }
                            NumberAnimation {
                                duration: cell.reveal ? 460 : 160
                                easing.type: cell.reveal ? Easing.OutBack : Easing.InCubic
                                easing.overshoot: 1.6
                            }
                        }
                    }

                    Connections {
                        target: root
                        function onShownChanged() {
                            cell.reveal = root.shown
                        }
                    }

                    Component.onDestruction: {
                        if (root.tipCell === cell)
                            root.tipCell = null
                        if (root.tipLast === cell)
                            root.tipLast = null
                    }

                    Component.onCompleted: {
                        placed = true
                        if (!isAdd)
                            DockData.ensureIcon(entry)
                        if (root.shown)
                            Qt.callLater(() => { cell.reveal = true })
                    }

                    // Magnification: the icon under the pointer grows most and
                    // its neighbours a little less, following the pointer
                    // smoothly. Slots stay put, so nothing jitters.
                    property real zoom: {
                        if (!root.shown)
                            return 1
                        if (root.dragId !== "")
                            return cell.dragging ? 1.12 : 1
                        if (cell.isAdd)
                            return tileMouse.containsMouse ? 1.06 : 1
                        let z = tileMouse.containsMouse ? 1.1 : 1
                        if (DockData.magnify && dockHover.hovered) {
                            const d = (dockHover.point.position.x
                                       - (cell.x + cell.width / 2)) / root.pitch
                            z = Math.max(z, 1 + 0.34 * Math.exp(-d * d / 0.98))
                        }
                        return z
                    }
                    Behavior on zoom {
                        NumberAnimation { duration: 100; easing.type: Easing.OutCubic }
                    }

                    // Launch feedback: the icon hops until the app's window
                    // appears (and the dock leaves).
                    property real bounce: 0
                    SequentialAnimation {
                        running: cell.launching && root.shown
                        loops: Animation.Infinite
                        NumberAnimation {
                            target: cell; property: "bounce"
                            from: 0; to: 1; duration: 280; easing.type: Easing.OutQuad
                        }
                        NumberAnimation {
                            target: cell; property: "bounce"
                            from: 1; to: 0; duration: 280; easing.type: Easing.InQuad
                        }
                        PauseAnimation { duration: 140 }
                        onStopped: cell.bounce = 0
                    }

                    // The icon and its plate.
                    Item {
                        id: visual

                        width: cell.width
                        height: cell.height
                        transformOrigin: root.atBottom ? Item.Bottom : Item.Top

                        property real pressScale: tileMouse.pressed && !cell.dragging ? 0.9 : 1
                        Behavior on pressScale {
                            NumberAnimation { duration: 90; easing.type: Easing.OutCubic }
                        }

                        opacity: Math.min(1, cell.appear * 1.5)
                        scale: cell.zoom * (0.6 + 0.4 * cell.appear) * pressScale
                        y: root.liftDir * cell.bounce * root.base * 0.34
                           - root.liftDir * (1 - cell.appear) * 22

                        // Hover plate behind an app icon.
                        Rectangle {
                            id: plate
                            visible: !cell.isAdd
                            anchors.fill: parent
                            radius: root.base * 0.27
                            antialiasing: true
                            color: cell.hovered ? root.toned(0.1) : root.toned(0)
                            Behavior on color { ColorAnimation { duration: 120 } }
                        }

                        Item {
                            visible: !cell.isAdd
                            anchors.centerIn: parent
                            width: root.base * 0.88
                            height: width

                            AppIcon {
                                anchors.fill: parent
                                size: parent.width
                                pixels: root.iconPx
                                entry: cell.entry
                            }
                        }

                        // The "+" tile. At rest it is an empty slot: a dashed
                        // outline on a faint fill. On hover the outline turns
                        // solid-coloured and its dashes march round the tile, a
                        // soft accent glow blooms from the middle, and the plus
                        // springs up. Nothing here moves the tile itself, so it
                        // stays calm next to the magnified icons.
                        Item {
                            id: addTile
                            visible: cell.isAdd
                            anchors.fill: parent

                            readonly property real corner: root.base * 0.27
                            property real hot: cell.hovered ? 1 : 0
                            Behavior on hot {
                                NumberAnimation { duration: 280; easing.type: Easing.OutCubic }
                            }
                            // A separate, springier value for the plus.
                            property real pop: cell.hovered ? 1 : 0
                            Behavior on pop {
                                NumberAnimation {
                                    duration: 380
                                    easing.type: Easing.OutBack
                                    easing.overshoot: 2.4
                                }
                            }

                            readonly property color outlineColor: {
                                const a = root.toned(0.4)
                                const b = Theme.accent
                                return Qt.rgba(a.r + (b.r - a.r) * hot,
                                               a.g + (b.g - a.g) * hot,
                                               a.b + (b.b - a.b) * hot,
                                               a.a + (1 - a.a) * hot)
                            }
                            readonly property color glyphColor: {
                                const a = root.toned(0.72)
                                const b = Theme.accent
                                return Qt.rgba(a.r + (b.r - a.r) * hot,
                                               a.g + (b.g - a.g) * hot,
                                               a.b + (b.b - a.b) * hot, 1)
                            }

                            // A rounded square as SVG path data, inset half a
                            // stroke so the outline is not clipped.
                            function squarePath(size, radius, inset) {
                                const lo = inset
                                const hi = size - inset
                                const r = radius - inset
                                return "M " + (lo + r) + " " + lo
                                    + " H " + (hi - r)
                                    + " A " + r + " " + r + " 0 0 1 " + hi + " " + (lo + r)
                                    + " V " + (hi - r)
                                    + " A " + r + " " + r + " 0 0 1 " + (hi - r) + " " + hi
                                    + " H " + (lo + r)
                                    + " A " + r + " " + r + " 0 0 1 " + lo + " " + (hi - r)
                                    + " V " + (lo + r)
                                    + " A " + r + " " + r + " 0 0 1 " + (lo + r) + " " + lo
                                    + " Z"
                            }

                            // Breathes while nothing is pinned, to say where
                            // to start.
                            SequentialAnimation on opacity {
                                running: cell.isAdd && root.count === 0 && root.shown
                                loops: Animation.Infinite
                                NumberAnimation { to: 0.6; duration: 1000; easing.type: Easing.InOutSine }
                                NumberAnimation { to: 1.0; duration: 1000; easing.type: Easing.InOutSine }
                                onStopped: addTile.opacity = 1
                            }

                            // Faint resting fill.
                            Rectangle {
                                anchors.fill: parent
                                radius: addTile.corner
                                antialiasing: true
                                color: root.toned(0.05)
                                opacity: 1 - addTile.hot
                            }

                            // Glow that grows out of the middle.
                            Rectangle {
                                anchors.fill: parent
                                radius: addTile.corner
                                antialiasing: true
                                color: Theme.alpha(Theme.accent, 0.22)
                                opacity: addTile.hot
                                scale: 0.55 + 0.45 * addTile.hot
                            }

                            // The outline.
                            Shape {
                                anchors.fill: parent
                                preferredRendererType: Shape.CurveRenderer

                                ShapePath {
                                    id: outline
                                    strokeColor: addTile.outlineColor
                                    strokeWidth: 1.5
                                    fillColor: "transparent"
                                    capStyle: ShapePath.RoundCap
                                    strokeStyle: ShapePath.DashLine
                                    // In units of the stroke width.
                                    dashPattern: [1.6, 3.2]

                                    PathSvg {
                                        path: addTile.squarePath(root.base, addTile.corner, 0.75)
                                    }

                                    // One dash period is 4.8 units; the loop
                                    // is seamless. It only runs while hovered.
                                    NumberAnimation on dashOffset {
                                        from: 0
                                        to: -4.8
                                        duration: 700
                                        loops: Animation.Infinite
                                        running: cell.hovered && root.shown
                                    }
                                }
                            }

                            // The plus, drawn from two bars so it can spring.
                            Item {
                                id: glyph
                                anchors.centerIn: parent
                                width: root.base * 0.34
                                height: width
                                scale: 0.94 + 0.26 * addTile.pop

                                readonly property real bar: Math.max(2, Math.round(root.base * 0.05))

                                Rectangle {
                                    anchors.centerIn: parent
                                    width: parent.width
                                    height: glyph.bar
                                    radius: height / 2
                                    antialiasing: true
                                    color: addTile.glyphColor
                                }
                                Rectangle {
                                    anchors.centerIn: parent
                                    width: glyph.bar
                                    height: parent.height
                                    radius: width / 2
                                    antialiasing: true
                                    color: addTile.glyphColor
                                }
                            }
                        }
                    }

                    // A dot under an app that is starting.
                    Rectangle {
                        width: 5
                        height: 5
                        radius: 2.5
                        color: root.ink
                        x: (cell.width - width) / 2
                        y: root.atBottom ? cell.height + 5 : -width - 5
                        opacity: cell.launching ? 1 : 0
                        visible: opacity > 0.01
                        Behavior on opacity { NumberAnimation { duration: 160 } }
                    }

                    // Name label.
                    Rectangle {
                        id: tip

                        readonly property bool wanted:
                            cell.isAdd && root.shown && !root.menuVisible && root.dragId === ""
                            && (cell.hovered || root.count === 0)
                        readonly property real lift:
                            root.base * (cell.zoom - 1) + cell.bounce * root.base * 0.34

                        z: 20
                        height: 28
                        width: tipText.implicitWidth + 22
                        radius: 10
                        color: "#EE232329"
                        border.width: 1
                        border.color: "#2CFFFFFF"
                        antialiasing: true
                        x: (cell.width - width) / 2
                        y: root.atBottom ? -(height + 12 + lift) : cell.height + 12 + lift
                        opacity: wanted ? 1 : 0
                        visible: opacity > 0.01
                        Behavior on opacity { NumberAnimation { duration: 130 } }

                        Text {
                            id: tipText
                            anchors.centerIn: parent
                            text: cell.isAdd
                                ? (root.count === 0 ? "Pin your apps" : "Add apps")
                                : (cell.entry ? cell.entry.name : "")
                            color: Theme.text
                            font.family: Theme.font
                            font.pixelSize: 11 * Theme.fontScale
                            font.weight: Font.Medium
                            renderType: Text.NativeRendering
                        }
                    }

                    MouseArea {
                        id: tileMouse
                        anchors.fill: parent
                        // Cover the gap between tiles too, so the pointer is
                        // never "between" two icons.
                        anchors.margins: -root.gap / 2
                        hoverEnabled: true
                        acceptedButtons: Qt.LeftButton | Qt.RightButton
                        cursorShape: cell.dragging ? Qt.ClosedHandCursor : Qt.PointingHandCursor

                        // Drag and drop (apps only): press, move sideways
                        // past a small threshold, release where it should go.
                        property real pressX: 0
                        property real grab: 0
                        property bool moved: false

                        onEntered: {
                            if (cell.isAdd)
                                return
                            root.tipCell = cell
                        }
                        onExited: {
                            if (root.tipCell === cell)
                                root.tipCell = null
                        }

                        onPressed: mouse => {
                            moved = false
                            if (cell.isAdd || mouse.button !== Qt.LeftButton)
                                return
                            const p = tileMouse.mapToItem(dock, mouse.x, mouse.y).x
                            pressX = p
                            grab = p - cell.x
                        }

                        onPositionChanged: mouse => {
                            if (cell.isAdd || !pressed || !(pressedButtons & Qt.LeftButton))
                                return
                            const p = tileMouse.mapToItem(dock, mouse.x, mouse.y).x
                            if (!cell.dragging) {
                                if (Math.abs(p - pressX) < 8)
                                    return
                                root.closeMenu()
                                root.beginDrag(cell)
                            }
                            moved = true
                            const last = Math.max(0, root.count - 1)
                            cell.dragX = Math.max(root.pad,
                                Math.min(root.pad + last * root.pitch, p - grab))
                            root.dragTo = Math.max(0, Math.min(last,
                                Math.round((cell.dragX - root.pad) / root.pitch)))
                        }

                        onReleased: {
                            if (cell.dragging)
                                root.endDrag(cell.modelData.id)
                        }

                        onCanceled: {
                            if (cell.dragging) {
                                root.dragId = ""
                                root.dragIds = []
                            }
                        }

                        onClicked: mouse => {
                            if (moved) {
                                moved = false
                                return
                            }
                            if (cell.isAdd) {
                                root.closeMenu()
                                DockData.openPicker(root.modelData.name)
                                return
                            }
                            if (mouse.button === Qt.RightButton) {
                                root.openMenu(cell)
                                return
                            }
                            root.closeMenu()
                            root.launchedHere = true
                            DockData.launch(cell.entry, cell.modelData.id)
                        }
                    }
                }
            }
        }

        // App name label: follows the tile under the pointer.
        Rectangle {
            id: nameTip

            readonly property var cell: root.tipLast
            readonly property bool wanted: root.tipCell !== null && root.shown
                && !root.menuVisible && root.dragId === "" && DockData.showLabels
            readonly property real lift: cell
                ? root.base * (cell.zoom - 1) + cell.bounce * root.base * 0.34 : 0

            z: 40
            height: 28
            width: nameText.implicitWidth + 22
            radius: 10
            color: "#EE232329"
            border.width: 1
            border.color: "#2CFFFFFF"
            antialiasing: true
            x: cell ? dock.x + cell.x + (cell.width - width) / 2 : 0
            y: !cell ? 0 : (root.atBottom
                ? dock.y + cell.y - (height + 12 + lift)
                : dock.y + cell.y + cell.height + 12 + lift)
            opacity: wanted ? 1 : 0
            visible: opacity > 0.01
            Behavior on opacity { NumberAnimation { duration: 130 } }

            Text {
                id: nameText
                anchors.centerIn: parent
                text: nameTip.cell && nameTip.cell.entry ? nameTip.cell.entry.name : ""
                color: Theme.text
                font.family: Theme.font
                font.pixelSize: 11 * Theme.fontScale
                font.weight: Font.Medium
                renderType: Text.NativeRendering
            }
        }

        // Right-click menu.
        Rectangle {
            id: menu

            readonly property real clearance: root.base * 0.34 + 16

            z: 10
            width: 224
            height: menuCol.implicitHeight + 16
            radius: 16
            antialiasing: true
            color: "#F2202127"
            border.width: 1
            border.color: "#30FFFFFF"

            x: Math.max(8, Math.min(stage.width - width - 8, root.menuCenterX - width / 2))
            y: root.atBottom ? dock.y - height - clearance : dock.y + dock.height + clearance

            opacity: root.menuVisible ? 1 : 0
            visible: opacity > 0.01
            scale: root.menuVisible ? 1 : 0.92
            transformOrigin: root.atBottom ? Item.Bottom : Item.Top
            Behavior on opacity { NumberAnimation { duration: 140 } }
            Behavior on scale { NumberAnimation { duration: 200; easing.type: Easing.OutCubic } }

            // The menu swallows clicks so they do not reach the catcher below.
            MouseArea {
                anchors.fill: parent
                acceptedButtons: Qt.AllButtons
            }

            Column {
                id: menuCol
                x: 8
                y: 8
                width: parent.width - 16
                spacing: 2

                Repeater {
                    model: root.menuRows
                    delegate: Item {
                        id: row
                        required property var modelData

                        width: menuCol.width
                        height: modelData.kind === "sep" ? 9 : 34

                        Rectangle {
                            visible: row.modelData.kind === "sep"
                            anchors.centerIn: parent
                            width: parent.width - 12
                            height: 1
                            color: "#1FFFFFFF"
                        }

                        Rectangle {
                            visible: row.modelData.kind !== "sep"
                            anchors.fill: parent
                            radius: 10
                            antialiasing: true
                            color: rowMouse.containsMouse && !row.modelData.disabled
                                ? (row.modelData.danger ? "#33FF453A" : Theme.alpha(Theme.accent, 0.24))
                                : "transparent"
                            opacity: row.modelData.disabled ? 0.35 : 1
                            Behavior on color { ColorAnimation { duration: 90 } }

                            Row {
                                anchors.verticalCenter: parent.verticalCenter
                                anchors.left: parent.left
                                anchors.leftMargin: 11
                                spacing: 10

                                Icon {
                                    anchors.verticalCenter: parent.verticalCenter
                                    name: row.modelData.icon || "apps"
                                    size: 15
                                    color: row.modelData.danger ? Theme.critical : Theme.textMuted
                                }
                                Text {
                                    anchors.verticalCenter: parent.verticalCenter
                                    width: 160
                                    elide: Text.ElideRight
                                    text: row.modelData.label || ""
                                    color: row.modelData.danger ? Theme.critical : Theme.text
                                    font.family: Theme.font
                                    font.pixelSize: 11 * Theme.fontScale
                                    renderType: Text.NativeRendering
                                }
                            }

                            MouseArea {
                                id: rowMouse
                                anchors.fill: parent
                                enabled: !row.modelData.disabled
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: root.runMenu(row.modelData)
                            }
                        }
                    }
                }
            }
        }
    }
}
