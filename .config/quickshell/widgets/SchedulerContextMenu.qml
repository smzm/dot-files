import QtQuick
import ".."

// One shared right-click menu for the whole Scheduler card.
//
// It is an overlay: fill the card with it (anchors.fill: parent, high z) and
// it stays invisible and inert until openAt() is called. A press anywhere
// outside the menu closes it (and is swallowed, so it never reaches the page
// below). Escape is handled by the card (see SchedulerCard.closeMenu).
//
// Items are plain objects:
//   { id: "remove", label: "Remove", icon: "trash", danger: true }
//   { id: "status", label: "Change status", icon: "list",
//     submenu: [ { id: "done", label: "Done", checked: true }, ... ] }
//   { separator: true }
// Optional flags: enabled (default true), checked, shortcut (right-aligned hint).
// Activating a leaf emits triggered(id) and closes the menu.
Item {
    id: root

    property var items: []
    property bool opened: false
    property real anchorX: 0
    property real anchorY: 0

    readonly property real menuWidth: 184
    readonly property real itemHeight: 30
    readonly property real sepHeight: 9
    readonly property real pad: 5
    readonly property real margin: 6

    signal triggered(string id)
    signal closed()

    anchors.fill: parent
    visible: opened || fade.running
    enabled: opened

    function heightFor(list) {
        let h = pad * 2
        for (let i = 0; i < list.length; i++)
            h += list[i].separator ? sepHeight : itemHeight
        return h
    }

    function openAt(x, y, list) {
        if (!list || list.length === 0)
            return
        items = list
        subIndex = -1
        anchorX = x
        anchorY = y
        opened = true
    }

    function close() {
        if (!opened)
            return
        opened = false
        subIndex = -1
        closed()
    }

    // Index of the item whose submenu is showing, or -1.
    property int subIndex: -1
    readonly property var subItems: subIndex >= 0 && items[subIndex] && items[subIndex].submenu
        ? items[subIndex].submenu : []

    readonly property real mainHeight: heightFor(items)
    readonly property real mainX: Math.max(margin, Math.min(anchorX, width - menuWidth - margin))
    readonly property real mainY: Math.max(margin, Math.min(anchorY, height - mainHeight - margin))

    function subTopFor(index) {
        let y = mainY + pad
        for (let i = 0; i < index; i++)
            y += items[i].separator ? sepHeight : itemHeight
        return y
    }

    readonly property real subHeight: heightFor(subItems)
    // Open to the right; flip to the left when that does not fit; when neither
    // side fits (a narrow card), tuck against the card edge over the main list.
    readonly property real subRightX: mainX + menuWidth + 4
    readonly property real subLeftX: mainX - menuWidth - 4
    readonly property real subX: subRightX + menuWidth <= width - margin ? subRightX
        : (subLeftX >= margin ? subLeftX : width - margin - menuWidth)
    readonly property bool subLeft: subX < mainX
    readonly property real subY: subIndex < 0 ? 0
        : Math.max(margin, Math.min(subTopFor(subIndex) - pad, height - subHeight - margin))

    // Catch-all backdrop.
    MouseArea {
        anchors.fill: parent
        acceptedButtons: Qt.AllButtons
        onPressed: root.close()
        onWheel: wheel => wheel.accepted = true
    }

    Item {
        id: stage
        anchors.fill: parent
        opacity: root.opened ? 1 : 0

        Behavior on opacity {
            NumberAnimation { id: fade; duration: 110; easing.type: Easing.OutCubic }
        }

        SchedulerContextMenuPanel {
            id: mainPanel
            menu: root
            x: root.mainX
            y: root.mainY
            entries: root.items
        }

        SchedulerContextMenuPanel {
            id: subPanel
            menu: root
            visible: root.subIndex >= 0 && root.subItems.length > 0
            x: root.subX
            y: root.subY
            isSub: true
            transformOrigin: root.subLeft ? Item.TopRight : Item.TopLeft
            entries: root.subItems
        }
    }
}
