import QtQuick

// A real, draggable scrollbar for a vertical Flickable.
//
// Dragging the handle moves the content the same way the handle moves (the
// handle follows the pointer), which is the opposite sense of grabbing the
// content itself. Clicking the track jumps there and carries on as a drag.
//
// Usage: place it over the Flickable, anchored to the same vertical range:
//   SchedulerScrollBar { flickable: flick; anchors { right: parent.right; top: flick.top; bottom: flick.bottom } }
Item {
    id: root

    property Flickable flickable: null
    property real topMargin: 10
    property real bottomMargin: 10

    readonly property bool needed: flickable !== null
        && flickable.contentHeight > flickable.height + 1
    readonly property real trackHeight: Math.max(0, height - topMargin - bottomMargin)
    readonly property real handleHeight: needed
        ? Math.min(trackHeight, Math.max(28, trackHeight * flickable.height / flickable.contentHeight))
        : 0
    readonly property real maxContentY: needed ? flickable.contentHeight - flickable.height : 0
    readonly property real travel: Math.max(1, trackHeight - handleHeight)
    // A ListView's first row is not always at contentY 0: rows of different
    // heights make it move its origin while scrolling.
    readonly property real minContentY: flickable ? flickable.originY : 0
    // 0 at the very top, 1 at the very bottom.
    readonly property real progress: maxContentY > 0
        ? clamp((flickable.contentY - minContentY) / maxContentY, 0, 1) : 0
    readonly property bool dragging: mouse.pressed
    readonly property bool hovered: mouse.containsMouse

    // Wide invisible hit area, thin visible rail.
    width: 14
    visible: needed

    function clamp(v, lo, hi) {
        return Math.max(lo, Math.min(hi, v))
    }

    function scrollToProgress(p) {
        const f = clamp(p, 0, 1)
        // At either end let a list place its own first or last row, which is
        // exact even while its height is still an estimate.
        if (f <= 0 && flickable.positionViewAtBeginning && !flickable.headerItem)
            flickable.positionViewAtBeginning()
        else if (f >= 1 && flickable.positionViewAtEnd && !flickable.footerItem)
            flickable.positionViewAtEnd()
        else
            flickable.contentY = minContentY + f * maxContentY
    }

    Rectangle {
        id: rail
        anchors { right: parent.right; rightMargin: 4; top: parent.top; topMargin: root.topMargin; bottom: parent.bottom; bottomMargin: root.bottomMargin }
        width: root.hovered || root.dragging ? 5 : 3
        radius: width / 2
        color: Theme.alpha(Theme.text, root.hovered || root.dragging ? 0.09 : 0.05)

        Behavior on width { NumberAnimation { duration: 120 } }
        Behavior on color { ColorAnimation { duration: 140 } }
    }

    Rectangle {
        id: handle
        anchors.horizontalCenter: rail.horizontalCenter
        width: rail.width
        radius: width / 2
        height: root.handleHeight
        y: root.topMargin + root.progress * root.travel
        color: Theme.alpha(Theme.text,
            root.dragging ? 0.55 : (root.hovered ? 0.42 : (root.flickable && root.flickable.moving ? 0.34 : 0.2)))

        Behavior on color { ColorAnimation { duration: 140 } }
    }

    MouseArea {
        id: mouse
        anchors.fill: parent
        hoverEnabled: true
        preventStealing: true
        cursorShape: Qt.ArrowCursor

        property real pressY: 0
        property real startProgress: 0

        onPressed: mouse => {
            if (!root.needed)
                return
            root.flickable.cancelFlick()
            const insideHandle = mouse.y >= handle.y && mouse.y <= handle.y + handle.height
            // A click on the track puts the middle of the handle there.
            startProgress = insideHandle ? root.progress
                : root.clamp((mouse.y - handle.height / 2 - root.topMargin) / root.travel, 0, 1)
            if (!insideHandle)
                root.scrollToProgress(startProgress)
            pressY = mouse.y
        }

        onPositionChanged: mouse => {
            if (!pressed || !root.needed)
                return
            // Handle movement maps linearly to content movement, same sign.
            root.scrollToProgress(startProgress + (mouse.y - pressY) / root.travel)
        }

        onReleased: root.flickable.returnToBounds()

        // Let the wheel keep scrolling the Flickable underneath.
        onWheel: wheel => wheel.accepted = false
    }
}
