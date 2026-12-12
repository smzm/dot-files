import QtQuick
import QtQuick.Shapes
import "SchedulerUtils.js" as SchedulerUtils
import "../../common"

// The path tree of the project and module pages: where the page being shown
// sits in the project, as a tree of links (Projects > Project > Module > ...).
//
// It belongs to the card, not to a page, so it does not move when the pages
// slide. The pages slide beneath it; the tree only changes by itself. Going
// into a module adds a row at the end (built layer by layer, as before),
// going back up fades the rows that are no longer on the path and removes
// them. Rows that stay on the path are never touched.
//
// `nodes` is the wanted path: [{ kind, id, name, color, done }, ...] (empty:
// no tree). `activated(node, index)` is sent for a click on a row.
Rectangle {
    id: tree

    property var nodes: []
    property bool interactive: true
    signal activated(var node, int index)

    // Rows that are on the path (any after them are leaving).
    property int liveCount: 0
    // Index of the first row that is new in the latest change: only rows from
    // here wait for the one above them when they build.
    property int batchStart: 0

    readonly property int wantedCount: nodes ? nodes.length : 0
    readonly property real wantedHeight: wantedCount > 0 ? 16 + wantedCount * 26 : 0

    height: wantedHeight
    visible: height > 0.5
    clip: true
    radius: 14
    color: Theme.alpha(Theme.text, 0.035)
    border.width: 1
    border.color: Theme.alpha(Theme.text, 0.07)
    Behavior on height { NumberAnimation { duration: 240; easing.type: Easing.OutCubic } }

    ListModel { id: rows }

    function idText(n) {
        return String(n.id === undefined || n.id === null ? "" : n.id)
    }

    function rowData(n) {
        return {
            kind: String(n.kind || ""),
            nodeId: idText(n),
            name: String(n.name || ""),
            nodeColor: String(n.color || "#888888"),
            done: n.done === true,
            leaving: false
        }
    }

    function sameNode(i, n) {
        const r = rows.get(i)
        return r.kind === String(n.kind || "") && r.nodeId === idText(n)
    }

    function dropLeaving() {
        while (rows.count > liveCount)
            rows.remove(rows.count - 1)
    }

    // Once the leaving rows have faded: remove them, then build what is missing.
    function settle() {
        leaveTimer.stop()
        dropLeaving()
        const want = nodes || []
        if (rows.count >= want.length)
            return
        batchStart = rows.count
        liveCount = want.length
        for (let i = rows.count; i < want.length; i++)
            rows.append(rowData(want[i]))
    }

    function sync() {
        // A change that comes while rows are still leaving ends their fade.
        if (leaveTimer.running) {
            leaveTimer.stop()
            dropLeaving()
        }
        const want = nodes || []
        let keep = 0
        while (keep < liveCount && keep < want.length && sameNode(keep, want[keep]))
            keep++
        // Rows that stay may still change their words, colour or tick.
        for (let i = 0; i < keep; i++) {
            const d = rowData(want[i])
            rows.setProperty(i, "name", d.name)
            rows.setProperty(i, "nodeColor", d.nodeColor)
            rows.setProperty(i, "done", d.done)
        }
        if (liveCount > keep) {
            for (let j = keep; j < liveCount; j++)
                rows.setProperty(j, "leaving", true)
            liveCount = keep
            leaveTimer.restart()
            return
        }
        settle()
    }

    onNodesChanged: sync()
    Component.onCompleted: sync()

    // The time the leaving rows need to fade before the new ones are built.
    Timer {
        id: leaveTimer
        interval: 130
        onTriggered: tree.settle()
    }

    Repeater {
        model: rows
        delegate: PathRow {}
    }

    // One node of the path tree: an elbow joining it to the node above, and a
    // pill with the kind's icon and the name. The tree builds itself layer by
    // layer, top to bottom. For each layer the elbow is drawn first (the line
    // runs down from the node above, then turns toward this node), the pill
    // opens out of the elbow's end, its icon pops in, then the name appears.
    // The next layer starts while this one is still settling, so it reads as
    // one quick, continuous growth. The node the person is on gets a soft
    // "you are here" pulse at the end.
    component PathRow: Item {
        id: row
        required property int index
        required property string kind
        required property string nodeId
        required property string name
        required property string nodeColor
        required property bool done
        // True while the row fades out because its node is no longer on the path.
        required property bool leaving
        readonly property int count: tree.liveCount
        // The last node is where the person is; the others are places above it.
        readonly property bool current: index === count - 1
        readonly property color tone: nodeColor
        readonly property string iconName: kind === "projects" ? "list"
            : kind === "project" ? "folder"
            : kind === "module" ? "apps"
            : (done ? "check" : "checksquare")
        function nodeData() {
            return { kind: kind, id: nodeId, name: name, color: nodeColor, done: done }
        }
        // 0..1 progress of each stage of this layer.
        property real elbowDown: 0
        property real elbowTurn: 0
        property real pillOpen: 0
        property real iconPop: 0
        property real textShown: 0
        property real pulse: 0

        // Whole pixels only: text that sits on a fractional position or
        // moves while it is drawn is what makes it look soft.
        x: 8 + index * 20
        y: 8 + index * 26
        width: Math.max(44, Math.min(Math.ceil(9 + 14 + 7 + labelMetrics.advanceWidth + 12), tree.width - x - 8))
        height: 26
        // A row that leaves fades out where it is; one that comes builds itself.
        opacity: leaving ? 0 : 1
        Behavior on opacity { NumberAnimation { duration: 110; easing.type: Easing.OutQuad } }

        TextMetrics {
            id: labelMetrics
            font.family: Theme.font
            font.hintingPreference: Font.PreferDefaultHinting
            font.pixelSize: 11 * Theme.fontScale
            font.weight: row.current ? Font.DemiBold : Font.Normal
            text: row.name
        }

        // The whole tree, from the click to the last pulse, takes 700 ms:
        // a layer needs 336 ms, the closing pulse 210 ms, and what is left
        // is shared out as the delay between layers (so a deep tree packs its
        // layers closer, but each one still starts after the one above).
        readonly property real layerStep: Math.min(126, 154 / Math.max(1, count - 1))

        SequentialAnimation {
            running: true
            // Layers start one after another.
            // Only the rows that are new in this change wait for the ones
            // above them; rows that were already there stay as they are.
            PauseAnimation { duration: Math.round(Math.max(0, row.index - tree.batchStart) * row.layerStep) }
            ParallelAnimation {
                // The elbow: down first, then the turn, as one drawn line.
                SequentialAnimation {
                    NumberAnimation { target: row; property: "elbowDown"; to: 1; duration: 84; easing.type: Easing.OutQuad }
                    NumberAnimation { target: row; property: "elbowTurn"; to: 1; duration: 70; easing.type: Easing.OutQuad }
                }
                // The pill opens from the end of the elbow.
                SequentialAnimation {
                    PauseAnimation { duration: 105 }
                    ParallelAnimation {
                        NumberAnimation { target: row; property: "pillOpen"; to: 1; duration: 231; easing.type: Easing.OutCubic }
                        NumberAnimation { target: row; property: "iconPop"; to: 1; duration: 231; easing.type: Easing.OutBack; easing.overshoot: 2.2 }
                        SequentialAnimation {
                            PauseAnimation { duration: 70 }
                            NumberAnimation { target: row; property: "textShown"; to: 1; duration: 161; easing.type: Easing.OutQuad }
                        }
                    }
                }
            }
            // "You are here": one soft pulse on the node the person is on.
            NumberAnimation { target: row; property: "pulse"; to: row.current ? 1 : 0; duration: 1 }
            NumberAnimation { target: row; property: "pulse"; to: 0; duration: row.current ? 209 : 1; easing.type: Easing.OutQuad }
        }

        // The elbow from the icon of the node above to this node's icon. A
        // clip uncovers it: first its height (the line runs down), then its
        // width (the line turns toward the node).
        Item {
            visible: row.index > 0
            x: -4
            y: -4
            width: 2 + row.elbowTurn * 9
            height: Math.ceil(19 * row.elbowDown)
            clip: true
            Shape {
                width: 11
                height: 19
                preferredRendererType: Shape.CurveRenderer
                ShapePath {
                    strokeWidth: 1.2
                    strokeColor: row.current ? SchedulerUtils.colorAlpha(row.tone, 0.62) : Theme.alpha(Theme.text, 0.2)
                    fillColor: "transparent"
                    capStyle: ShapePath.RoundCap
                    joinStyle: ShapePath.RoundJoin
                    startX: 0.5
                    startY: 0
                    PathLine { x: 0.5; y: 11 }
                    PathQuad { x: 6.5; y: 17; controlX: 0.5; controlY: 17 }
                    PathLine { x: 9.5; y: 17 }
                }
            }
        }

        // Soft ring that marks the current node once the tree has built.
        Rectangle {
            anchors { fill: pill; margins: -2 }
            radius: pill.radius + 2
            color: "transparent"
            border.width: 1.5
            border.color: SchedulerUtils.colorAlpha(row.tone, 0.5)
            opacity: row.pulse
            scale: 1 + (1 - row.pulse) * 0.06
            visible: row.pulse > 0.01
        }

        Rectangle {
            id: pill
            x: 0
            y: 2
            height: row.height - 4
            // The pill opens out from its left edge; the words inside are
            // laid out for the full width the whole time so nothing re-wraps
            // or re-elides while it grows.
            width: Math.max(height, Math.round(row.width * row.pillOpen))
            visible: row.pillOpen > 0.001
            clip: true
            radius: 9
            scale: pathMouse.pressed ? 0.97 : 1
            color: row.current
                ? SchedulerUtils.colorAlpha(row.tone, pathMouse.containsMouse ? 0.28 : 0.2)
                : (pathMouse.containsMouse ? SchedulerUtils.colorAlpha(row.tone, 0.14) : SchedulerUtils.colorAlpha(row.tone, 0))
            border.width: row.current ? 1 : 0
            border.color: SchedulerUtils.colorAlpha(row.tone, 0.42)
            Behavior on color { ColorAnimation { duration: 120 } }
            Behavior on scale { NumberAnimation { duration: 120; easing.type: Easing.OutCubic } }

            Icon {
                x: 9
                anchors.verticalCenter: parent.verticalCenter
                name: row.iconName
                size: 14
                strokeWidth: 2
                scale: 0.55 + 0.45 * row.iconPop
                opacity: Math.min(1, row.iconPop * 2)
                color: row.current ? SchedulerUtils.lighten(row.tone, 0.12) : SchedulerUtils.colorAlpha(row.tone, 0.92)
            }

            Text {
                renderType: Text.NativeRendering
                font.hintingPreference: Font.PreferDefaultHinting
                x: 9 + 14 + 7
                width: Math.max(0, row.width - x - 8)
                anchors.verticalCenter: parent.verticalCenter
                text: row.name
                elide: Text.ElideRight
                maximumLineCount: 1
                font.family: Theme.font
                font.pixelSize: 11 * Theme.fontScale
                font.weight: row.current ? Font.DemiBold : Font.Normal
                font.strikeout: row.kind === "task" && row.done
                opacity: row.textShown
                color: row.current || pathMouse.containsMouse ? Theme.text : Theme.alpha(Theme.text, 0.72)
                Behavior on color { ColorAnimation { duration: 120 } }
            }
        }

        MouseArea {
            id: pathMouse
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            enabled: tree.interactive && !row.leaving
            onClicked: tree.activated(row.nodeData(), row.index)
        }
    }

}
