import Quickshell
import Quickshell.Wayland
import Quickshell.Hyprland
import QtQuick
import "../common"
import "ScrollDots.js" as ScrollDots

// One small dot per window at the bottom of the screen while its workspace
// uses the scrolling layout; the focused window's dot takes the accent colour.
// Clicking a dot focuses its window.
PanelWindow {
    id: root

    required property var modelData
    screen: modelData

    readonly property var dots: BarState.showScrollDots
        ? ScrollDots.dotsFor(ScrollDotsData.snapshot, modelData.name)
        : ({ count: 0, focused: -1, addresses: [] })

    visible: dots.count > 0
    color: "transparent"
    anchors.bottom: true
    margins.bottom: 4
    // Reserves no room, but stays clear of a bar docked at the bottom.
    exclusiveZone: 0
    implicitWidth: row.implicitWidth + 12
    implicitHeight: 19
    WlrLayershell.layer: WlrLayer.Top
    WlrLayershell.namespace: "quickshell-scroll-dots"
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.None

    function focusWindow(index) {
        const command = ScrollDots.focusDispatch(dots.addresses[index] || "", Hyprland.usingLua)
        if (command !== "")
            Hyprland.dispatch(command)
    }

    Item {
        anchors.fill: parent
        opacity: BarState.scrollDotsOpacity

        // A faint backing keeps the dots readable over a light wallpaper.
        Rectangle {
            anchors.fill: parent
            radius: height / 2
            color: Theme.alpha(Theme.bg, 0.6)
        }

        // The cells touch each other and fill the height, so each small dot
        // has a comfortable area to click.
        Row {
            id: row
            anchors.centerIn: parent

            Repeater {
                model: root.dots.count
                delegate: Item {
                    id: cell
                    required property int index
                    width: 15
                    height: root.implicitHeight

                    Rectangle {
                        anchors.centerIn: parent
                        width: 7
                        height: 7
                        radius: 3.5
                        color: cell.index === root.dots.focused ? Theme.accent
                            : Theme.alpha(Theme.text, cellMouse.containsMouse ? 0.75 : 0.35)
                        Behavior on color { ColorAnimation { duration: 150 } }
                    }

                    MouseArea {
                        id: cellMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: root.focusWindow(cell.index)
                    }
                }
            }
        }
    }
}
