import QtQuick
import "../../common"
import "Flash.js" as Flash

// A line of text that slides to its new value: the old text leaves upward
// while the new one rises into its place. The item keeps one fixed height, so
// nothing around it ever moves.
Item {
    id: root

    property string text: ""
    property color color: Theme.text
    property real pixelSize: 13
    property int weight: Font.Normal
    property int horizontalAlignment: Text.AlignLeft
    property int duration: 280

    implicitHeight: Math.ceil(first.implicitHeight)
    clip: true

    property Item front: first
    property Item back: second
    property bool ready: false

    component Line: Text {
        width: root.width
        elide: Text.ElideRight
        color: root.color
        horizontalAlignment: root.horizontalAlignment
        font.family: Flash.needsPersianFont(text) ? Theme.persianFont : Theme.font
        font.pixelSize: root.pixelSize * Theme.fontScale
        font.weight: root.weight
        Behavior on color { ColorAnimation { duration: 140 } }
    }

    Line { id: first; text: root.text }
    Line { id: second; opacity: 0; y: root.height }

    onTextChanged: {
        if (!ready) {
            front.text = text
            return
        }
        if (front.text === text)
            return
        const incoming = back
        const outgoing = front
        incoming.text = text
        incoming.y = root.height * 0.75
        incoming.opacity = 0
        inY.target = incoming
        inO.target = incoming
        outY.target = outgoing
        outO.target = outgoing
        inY.from = incoming.y
        outY.from = outgoing.y
        inO.from = 0
        outO.from = outgoing.opacity
        enter.restart()
        front = incoming
        back = outgoing
    }

    Component.onCompleted: {
        first.text = text
        ready = true
    }

    ParallelAnimation {
        id: enter

        NumberAnimation { id: inY; property: "y"; to: 0; duration: root.duration; easing.type: Easing.OutCubic }
        NumberAnimation { id: inO; property: "opacity"; to: 1; duration: root.duration; easing.type: Easing.OutCubic }
        NumberAnimation { id: outY; property: "y"; to: -root.height * 0.75; duration: root.duration; easing.type: Easing.OutCubic }
        NumberAnimation { id: outO; property: "opacity"; to: 0; duration: root.duration * 0.7; easing.type: Easing.OutCubic }
    }
}
