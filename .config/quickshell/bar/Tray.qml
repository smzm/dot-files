import QtQuick
import QtQuick.Shapes
import Quickshell
import Quickshell.Io
import Quickshell.Services.SystemTray
import Quickshell.Widgets
import "../common"

// System tray, shown on the right side of the bar.
// Drag an icon onto "<" to hide it, click "<" to slide the drawer open,
// and drag an icon out of the drawer to show it on the bar again.
Item {
    id: root

    implicitWidth: row.implicitWidth
    implicitHeight: row.implicitHeight

    // Tray icons are rasterized at the display's physical pixel density.
    // IconImage's default sourceSize is logical pixels, which can be too small
    // on fractional/high-DPI outputs and then gets enlarged by the compositor.
    readonly property real devicePixelRatio: Math.max(1, Screen.devicePixelRatio || 1)
    readonly property real iconSize: Math.round(20 * devicePixelRatio) / devicePixelRatio
    readonly property int iconSourceSize: Math.round(iconSize * devicePixelRatio)
    readonly property real pixelAlignedCenterOffset: {
        const top = (Theme.barHeight - iconSize) / 2
        return Math.round(top * devicePixelRatio) / devicePixelRatio - top
    }
    readonly property int spacing: 8

    // Applications moved into the drawer, remembered across restarts.
    FileView {
        id: stateFile

        path: Quickshell.statePath("tray.json")
        watchChanges: false
        printErrors: false
        onAdapterUpdated: writeAdapter()

        JsonAdapter {
            id: trayState
            property var hidden: []
        }
    }

    // Drawer state. "progress" is the single value that drives the whole
    // animation (drawer width, icon slide / fade / grow, chevron rotation), so
    // every part moves in perfect sync instead of each one running its own
    // timer. The timing, stagger, fade and grow are the same as the fold-out
    // reminder / do-not-disturb strip (FoldTools.qml), so both feel alike.
    property bool expanded: false
    // 0 = folded away, 1 = fully out.
    property real progress: expanded ? 1 : 0

    Behavior on progress {
        NumberAnimation {
            duration: root.expanded ? 360 : 240
            easing.type: root.expanded ? Easing.OutCubic : Easing.InOutCubic
        }
    }

    // Each hidden icon leaves the chevron a moment after the one before it
    // (the nearest first) and returns in the opposite order.
    readonly property real stagger: 0.22

    // Progress of the hidden icon that is `order` places from the chevron.
    function iconProgress(order) {
        const total = 1 + stagger * Math.max(0, hiddenItems.length - 1)
        return Math.max(0, Math.min(1, progress * total - stagger * order))
    }

    onExpandedChanged: hoveredItem = null

    // Gap that is only needed when something sits to the left of it.
    readonly property int lead: visibleItems.length > 0 ? spacing : 0

    // Drag state.
    property bool dragPending: false
    property bool dragActive: false
    property var dragEntry: null
    property string dragSource: ""
    property point dragStart: Qt.point(0, 0)
    property point dragPos: Qt.point(0, 0)

    // Hovered icon, used to place the tooltip.
    property Item hoveredItem: null
    property string hoveredText: ""

    readonly property var allItems: SystemTray.items.values

    readonly property var visibleItems:
        allItems.filter(item => !root.isHiddenId(item.id))

    readonly property var hiddenItems:
        allItems.filter(item => root.isHiddenId(item.id))

    readonly property bool draggingOverChevron:
        dragActive && isOverChevron(dragPos)

    readonly property bool draggingOverDrawer:
        dragActive && itemContains(drawer, dragPos)

    function hiddenIds() {
        return trayState.hidden ? Array.from(trayState.hidden) : []
    }

    function isHiddenId(id) {
        return hiddenIds().indexOf(id) !== -1
    }

    // System tray icon sources can be either complete URLs (SNI-provided
    // pixmaps/files) or bare icon-theme names. Keep URLs untouched, but resolve
    // theme names through Quickshell so a missing app-specific icon has a
    // sensible fallback instead of producing a broken tray image.
    function trayIconSource(source) {
        let value = String(source || "")

        // Quickshell hands tray icons over as "image://icon/<name>" (with
        // "?path=<dir>" when the app ships its own theme directory). That is
        // exactly the request that logs "Could not load icon" for a name the
        // theme lacks, so unwrap bare names and check them ourselves. Names
        // with a "?path=" are the app's own icons and are left untouched.
        const prefix = "image://icon/"
        if (value.startsWith(prefix)) {
            const rest = value.substring(prefix.length)
            if (rest.indexOf("?") !== -1)
                return value
            try {
                value = decodeURIComponent(rest)
            } catch (e) {
                value = rest
            }
        }

        // Complete URLs / file paths from the SNI item are used untouched.
        if (value.startsWith("/") || value.startsWith(":/")
                || /^[a-z][a-z0-9+.-]*:/i.test(value))
            return value

        // Bare theme names: the app's own name, then sensible generic names.
        // iconPath(name, true) returns "" when the theme lacks the icon.
        const candidates = value ? [value] : []
        if (value.toLowerCase().startsWith("blueman"))
            candidates.push("bluetooth-active", "bluetooth",
                            "preferences-system-bluetooth")
        candidates.push("application-x-executable", "application-default-icon",
                        "applications-other")

        for (let i = 0; i < candidates.length; i++) {
            const path = Quickshell.iconPath(candidates[i], true)
            if (path !== "")
                return path
        }

        // The theme has none of them (e.g. hicolor-icon-theme missing): use
        // the bundled glyph so the tray never shows a broken image.
        return Qt.resolvedUrl("../common/assets/icons/app.svg")
    }

    function hideItem(id) {
        if (!isHiddenId(id))
            trayState.hidden = hiddenIds().concat([id])
    }

    function unhideItem(id) {
        trayState.hidden = hiddenIds().filter(entry => entry !== id)
    }

    // Called when the user hides the tray module in Bar settings. The tray
    // owns a separate menu window and tooltip surface, so close those too.
    function closeMenu() {
        trayMenu.close()
        expanded = false
        hoveredItem = null
        hoveredText = ""
    }

    function itemContains(item, pos) {
        if (!item) return false

        const origin = item.mapToItem(root, 0, 0)
        return pos.x >= origin.x && pos.x <= origin.x + item.width
            && pos.y >= origin.y && pos.y <= origin.y + item.height
    }

    // The chevron is a small target, so give it a little extra padding while
    // dragging.
    function isOverChevron(pos) {
        const origin = chevron.mapToItem(root, 0, 0)
        return pos.x >= origin.x - 6
            && pos.x <= origin.x + chevron.width + 6
            && pos.y >= origin.y - 6
            && pos.y <= origin.y + chevron.height + 6
    }

    function beginDrag(entry, pos) {
        dragPending = true
        dragActive = false
        dragEntry = entry
        dragSource = entry.modelData.icon
        dragStart = pos
        dragPos = pos
        hoveredItem = null
    }

    function updateDrag(pos) {
        if (!dragPending) return

        dragPos = pos

        if (!dragActive
                && Math.hypot(pos.x - dragStart.x, pos.y - dragStart.y) > 8)
            dragActive = true
    }

    function endDrag() {
        if (dragActive) dropDrag()

        dragPending = false
        dragActive = false
        dragEntry = null
    }

    function cancelDrag() {
        dragPending = false
        dragActive = false
        dragEntry = null
    }

    function dropDrag() {
        if (!dragEntry) return

        const id = dragEntry.modelData.id
        const intoChevron = isOverChevron(dragPos)
        const intoDrawer = itemContains(drawer, dragPos)

        if (dragEntry.isHidden) {
            // Dragged out of the drawer: keep the app on the bar.
            if (!intoDrawer && !intoChevron)
                Qt.callLater(() => root.unhideItem(id))
        } else if (intoChevron || intoDrawer) {
            // Dragged onto the drawer: hide the app.
            Qt.callLater(() => root.hideItem(id))
        }
    }

    Row {
        id: row

        // All gaps live inside the pieces below, so nothing jumps when the
        // drawer appears or disappears.
        spacing: 0

        // Icons shown on the bar.
        Row {
            id: barRow

            spacing: root.spacing

            add: iconAdd
            move: iconMove

            Repeater {
                model: root.visibleItems
                delegate: TrayIcon {}
            }
        }

        // Gap between the bar icons and whatever comes next.
        Item {
            width: root.lead
            height: root.iconSize
        }

        // Drawer holding the hidden icons. Its width grows with `progress`
        // and pushes the bar along; the icons themselves travel through a
        // fixed window (below) whose right edge is the chevron's left edge,
        // so they slide out from underneath the "<" button.
        Item {
            id: drawer

            // The icons plus the gap between them and the chevron.
            readonly property real contentWidth: root.hiddenItems.length > 0
                ? hiddenRow.implicitWidth + root.spacing
                : 0

            // Whole pixels once settled; exact while moving, so the bar
            // glides instead of stepping.
            width: (root.progress <= 0 || root.progress >= 1)
                ? Math.round(contentWidth * root.progress)
                : contentWidth * root.progress
            height: root.iconSize
            visible: width > 0

            // The window the icons slide through: full width at all times,
            // clipped at the chevron's edge. Like the fold-out strip, it is
            // not cut by the growing drawer; each icon's own progress does
            // the revealing.
            Item {
                id: drawerReveal

                anchors.right: parent.right
                width: drawer.contentWidth
                height: parent.height
                clip: true

                Row {
                    id: hiddenRow

                    anchors.right: parent.right
                    anchors.rightMargin: root.spacing
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: root.spacing

                    add: iconAdd
                    move: iconMove

                    Repeater {
                        model: root.hiddenItems
                        delegate: TrayIcon {}
                    }
                }
            }
        }

        // Expander button.
        Item {
            id: chevronHolder

            width: root.iconSize
            height: root.iconSize

            Item {
                id: chevron

                anchors.right: parent.right
                width: root.iconSize
                height: root.iconSize

                readonly property bool hovered: chevronMouse.containsMouse

                property color tint: root.draggingOverChevron
                    ? Theme.accent
                    : (hovered || root.expanded
                        ? Theme.text
                        : Theme.textMuted)

                Behavior on tint {
                    ColorAnimation { duration: 140 }
                }

                Rectangle {
                    anchors.fill: parent
                    radius: 5

                    color: root.draggingOverChevron
                        ? Theme.surfaceHover
                        : (chevron.hovered ? Theme.surface : "transparent")

                    Behavior on color {
                        ColorAnimation { duration: 140 }
                    }
                }

                // The arrow is a vector shape, not a text glyph. It turns
                // from "<" into ">" by rotating, so it never swaps or pops,
                // and the edges stay sharp at any display scale.
                Shape {
                    id: arrow

                    width: 10
                    height: 14
                    anchors.centerIn: parent

                    rotation: 180 * root.progress
                    preferredRendererType: Shape.CurveRenderer

                    ShapePath {
                        strokeColor: chevron.tint
                        strokeWidth: 1.7
                        fillColor: "transparent"
                        capStyle: ShapePath.RoundCap
                        joinStyle: ShapePath.RoundJoin

                        PathSvg { path: "M 6.5 2.5 L 3 7 L 6.5 11.5" }
                    }
                }

                MouseArea {
                    id: chevronMouse

                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor

                    onClicked: root.expanded = !root.expanded
                }
            }
        }
    }

    // Shared transitions: a new icon fades and grows in, and its neighbours
    // glide to their new place instead of jumping.
    property Transition iconAdd: Transition {
        ParallelAnimation {
            NumberAnimation {
                property: "opacity"
                from: 0
                to: 1
                duration: 180
            }
            NumberAnimation {
                property: "scale"
                from: 0.6
                to: 1
                duration: 220
                easing.type: Easing.OutCubic
            }
        }
    }

    property Transition iconMove: Transition {
        NumberAnimation {
            properties: "x,y"
            duration: 200
            easing.type: Easing.OutCubic
        }
    }

    // Icon following the cursor while dragging.
    Item {
        id: ghost

        width: root.iconSize
        height: root.iconSize
        x: root.dragPos.x - width / 2
        y: root.dragPos.y - height / 2
        z: 100

        visible: root.dragActive && root.dragSource !== ""
        opacity: 0.85

        IconImage {
            anchors.fill: parent
            implicitSize: root.iconSize
            mipmap: false
            backer.sourceSize: Qt.size(root.iconSourceSize, root.iconSourceSize)
            backer.smooth: true
            source: root.trayIconSource(root.dragSource)
        }
    }

    // Tooltip for the hovered icon.
    PopupWindow {
        id: tooltip

        visible: root.hoveredItem !== null && root.hoveredText !== ""

        anchor {
            item: root.hoveredItem
            edges: Edges.Top | Edges.Left
            gravity: Edges.Bottom | Edges.Right
            adjustment: PopupAdjustment.Flip

            rect.x: 0
            rect.y: root.hoveredItem ? root.hoveredItem.height + 4 : 0
            rect.width: root.hoveredItem ? root.hoveredItem.width : 1
            rect.height: 1
        }

        color: "transparent"
        implicitWidth: box.width
        implicitHeight: box.height

        Rectangle {
            id: box

            width: label.implicitWidth + 16
            height: label.implicitHeight + 10

            radius: 6
            color: Theme.bg
            border.width: 1
            border.color: Theme.border

            Text {
                id: label

                anchors.centerIn: parent
                text: root.hoveredText

                color: Theme.text
                font.family: Theme.font
                font.pixelSize: Theme.fontSize - 2
            }
        }
    }

    // Right-click menu, drawn by the shell.
    TrayMenu {
        id: trayMenu
    }

    function openMenu(entry) {
        const win = entry.QsWindow.window
        const center = entry.QsWindow.contentItem.mapFromItem(
            entry, entry.width / 2, 0)

        root.hoveredItem = null
        const edgeY = BarState.bottomDocked
            ? win.screen.height - Theme.barHeight - 6
            : entry.QsWindow.contentItem.height + 6
        trayMenu.show(entry.modelData.menu, entry, win.screen, center.x, edgeY)
    }

    // A single tray icon, used both on the bar and in the drawer.
    component TrayIcon: Item {
        id: entry

        required property SystemTrayItem modelData

        readonly property bool isHidden: root.isHiddenId(modelData.id)

        // Icons in the drawer slide out of the chevron. `order` is the
        // distance from the chevron in icons (0 = nearest).
        readonly property int order: isHidden
            ? Math.max(0, root.hiddenItems.length - 1 - slotIndex) : 0
        readonly property real reveal: isHidden ? root.iconProgress(order) : 1
        // Distance from this icon to the window's right edge (the chevron's
        // left edge): it starts completely hidden there and travels back to
        // its place, like the tools of the fold-out strip.
        readonly property real travel: isHidden
            ? drawerReveal.width - hiddenRow.x - entry.x : 0

        // Position in its list, looked up because the model is a plain array.
        readonly property int slotIndex: {
            const list = isHidden ? root.hiddenItems : root.visibleItems
            for (let i = 0; i < list.length; i++) {
                if (list[i] === modelData)
                    return i
            }
            return 0
        }

        implicitWidth: root.iconSize
        implicitHeight: root.iconSize

        transform: Translate { x: entry.travel * (1 - entry.reveal) }

        // The slide, fade and grow live on this wrapper so they never fight
        // with the drag highlight on the icon itself.
        Item {
            id: fader

            anchors.fill: parent
            opacity: entry.isHidden ? Math.min(1, entry.reveal * 1.5) : 1
            scale: entry.isHidden ? 0.72 + 0.28 * entry.reveal : 1

            IconImage {
                anchors.fill: parent
                implicitSize: root.iconSize
                mipmap: false
                // Ask the icon provider for enough pixels for this output's DPR.
                // IconImage otherwise requests only its logical display size.
                backer.sourceSize: Qt.size(root.iconSourceSize, root.iconSourceSize)
                backer.smooth: true
                source: root.trayIconSource(entry.modelData.icon)

                opacity: root.dragActive && root.dragEntry === entry ? 0.35 : 1

                Behavior on opacity {
                    NumberAnimation { duration: 120 }
                }
            }
        }

        MouseArea {
            id: entryMouse

            anchors.fill: parent
            // A hidden icon only reacts once the drawer is really open.
            enabled: !entry.isHidden || root.expanded
            acceptedButtons: Qt.LeftButton | Qt.MiddleButton | Qt.RightButton
            cursorShape: Qt.PointingHandCursor
            hoverEnabled: true

            property int pressButton: Qt.NoButton

            onPressed: mouse => {
                pressButton = mouse.button

                if (mouse.button === Qt.LeftButton)
                    root.beginDrag(entry, mapToItem(root, mouse.x, mouse.y))
            }

            onPositionChanged: mouse => {
                if (pressButton === Qt.LeftButton && pressed)
                    root.updateDrag(mapToItem(root, mouse.x, mouse.y))
            }

            onReleased: mouse => {
                const wasDragging = root.dragActive
                root.endDrag()

                if (!wasDragging && pressButton === mouse.button)
                    entry.handleClick(mouse.button)

                pressButton = Qt.NoButton
            }

            onCanceled: {
                root.cancelDrag()
                pressButton = Qt.NoButton
            }

            onWheel: wheel => entry.modelData.scroll(
                wheel.angleDelta.y,
                wheel.angleDelta.x !== 0
            )

            onContainsMouseChanged: {
                if (!containsMouse) {
                    if (root.hoveredItem === entry)
                        root.hoveredItem = null

                    return
                }

                if (root.dragPending) return

                root.hoveredItem = entry
                root.hoveredText = entry.modelData.tooltipTitle
                    || entry.modelData.title
            }
        }

        function handleClick(button) {
            const item = entry.modelData

            // Middle click does what a left click would do.
            if (button === Qt.MiddleButton) {
                item.activate()
                return
            }

            // No menu: left click activates, right click asks for the
            // secondary action.
            if (!item.hasMenu || !item.menu) {
                if (button === Qt.LeftButton)
                    item.activate()
                else if (button === Qt.RightButton)
                    item.secondaryActivate()

                return
            }

            // Left click activates unless the item only offers a menu,
            // right click always opens the menu.
            if (button === Qt.LeftButton && !item.onlyMenu) {
                item.activate()
                return
            }

            root.openMenu(entry)
        }
    }
}
