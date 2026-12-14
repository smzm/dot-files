import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Services.SystemTray
import Quickshell.Widgets
import ".."

// System tray, shown on the right side of the bar.
// Drag an icon onto "<" to hide it, click "<" to slide the drawer open,
// and drag an icon out of the drawer to show it on the bar again.
Item {
    id: root

    implicitWidth: row.implicitWidth
    implicitHeight: row.implicitHeight

    readonly property int iconSize: Theme.fontSize + 5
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

    // Drawer state.
    property bool expanded: false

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

    function hideItem(id) {
        if (!isHiddenId(id))
            trayState.hidden = hiddenIds().concat([id])
    }

    function unhideItem(id) {
        trayState.hidden = hiddenIds().filter(entry => entry !== id)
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

        spacing: root.spacing

        // Icons shown on the bar.
        Repeater {
            model: root.visibleItems
            delegate: TrayIcon {}
        }

        // Drawer holding the hidden icons.
        Item {
            id: drawer

            implicitWidth: root.expanded ? drawerRow.implicitWidth : 0
            implicitHeight: root.iconSize

            width: implicitWidth
            height: implicitHeight
            visible: width > 0
            clip: true

            Behavior on implicitWidth {
                NumberAnimation {
                    duration: 200
                    easing.type: Easing.OutCubic
                }
            }

            Row {
                id: drawerRow

                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                spacing: root.spacing

                Repeater {
                    model: root.hiddenItems
                    delegate: TrayIcon {}
                }
            }
        }

        // Expander button.
        Item {
            id: chevron

            implicitWidth: root.iconSize
            implicitHeight: root.iconSize

            readonly property bool hovered: chevronMouse.containsMouse

            Rectangle {
                anchors.fill: parent
                radius: 5

                color: root.draggingOverChevron
                    ? Theme.surfaceHover
                    : (chevron.hovered ? Theme.surface : "transparent")

                Behavior on color {
                    ColorAnimation { duration: 120 }
                }
            }

            Text {
                anchors.centerIn: parent
                text: root.expanded ? ">" : "<"

                color: root.draggingOverChevron
                    ? Theme.accent
                    : (chevron.hovered || root.expanded
                        ? Theme.text
                        : Theme.textMuted)

                font.family: Theme.font
                font.pixelSize: Theme.fontSize + 1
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
            mipmap: true
            source: root.dragSource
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
        trayMenu.show(entry.modelData.menu, entry, win.screen,
            center.x, entry.QsWindow.contentItem.height + 6)
    }

    // A single tray icon, used both on the bar and in the drawer.
    component TrayIcon: Item {
        id: entry

        required property SystemTrayItem modelData

        readonly property bool isHidden: root.isHiddenId(modelData.id)

        implicitWidth: root.iconSize
        implicitHeight: root.iconSize

        opacity: root.dragActive && root.dragEntry === entry ? 0.35 : 1

        IconImage {
            anchors.fill: parent
            implicitSize: root.iconSize
            mipmap: true
            source: entry.modelData.icon
        }

        MouseArea {
            id: entryMouse

            anchors.fill: parent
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
