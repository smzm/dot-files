import Quickshell
import Quickshell.Wayland
import QtQuick
import "../common"

// Right-click menu of a tray icon, drawn in the shell's own style instead
// of the platform's native menu.
//
// It is one transparent overlay covering the screen: the card sits against the
// icon and a click anywhere else closes it. Keeping both in a single window
// avoids any stacking-order problems between a click catcher and the card.
PanelWindow {
    id: root

    // QsMenuHandle currently shown
    property var menu: null
    // Tray icon that opened the menu
    property var owner: null
    // Icon centre (x) and the near edge of the card (y), in screen coordinates.
    property real anchorX: 0
    property real anchorY: 0

    property bool open: false

    readonly property int cardWidth: 240
    readonly property int pad: 6
    // Keep the menu inside the available space on either dock edge.
    readonly property real availableHeight: Math.max(0,
        (BarState.bottomDocked ? anchorY : height - anchorY) - 16)

    function show(handle, from, targetScreen, x, y) {
        menu = handle
        owner = from
        screen = targetScreen
        anchorX = x
        anchorY = y
        open = true
    }

    function close() {
        open = false
    }

    // Appears and disappears instantly, no animation.
    visible: open
    onVisibleChanged: {
        if (!visible) {
            menu = null
            owner = null
        }
    }

    anchors {
        top: true
        bottom: true
        left: true
        right: true
    }
    exclusionMode: ExclusionMode.Ignore
    color: "transparent"

    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.namespace: "quickshell-tray-menu"
    WlrLayershell.keyboardFocus: open
        ? WlrKeyboardFocus.Exclusive
        : WlrKeyboardFocus.None

    // Click outside the card closes the menu.
    MouseArea {
        anchors.fill: parent
        acceptedButtons: Qt.AllButtons
        onPressed: root.close()
    }

    Item {
        anchors.fill: parent
        focus: true
        Keys.onEscapePressed: root.close()
    }

    Rectangle {
        id: card

        x: Math.max(8, Math.min(root.width - width - 8, root.anchorX - width / 2))
        y: BarState.bottomDocked ? root.anchorY - height : root.anchorY
        width: root.cardWidth
        height: Math.min(list.implicitHeight,
            Math.max(0, root.availableHeight - 2 * root.pad)) + 2 * root.pad

        radius: 14
        color: Theme.bg
        border.width: 1
        border.color: Theme.border

        // Clicks on the padding belong to the card, not the click catcher.
        MouseArea {
            anchors.fill: parent
            acceptedButtons: Qt.AllButtons
        }

        Flickable {
            x: root.pad
            y: root.pad
            width: card.width - 2 * root.pad
            height: card.height - 2 * root.pad
            contentWidth: width
            contentHeight: list.implicitHeight
            clip: true
            boundsBehavior: Flickable.StopAtBounds

            TrayMenuList {
                id: list

                width: parent.width
                menu: root.menu
                onActivated: root.close()
            }
        }
    }
}
