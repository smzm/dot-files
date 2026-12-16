import QtQuick
import ".."

// A segmented control: one track, equal segments, a highlight that slides.
// model: [{ id, label, icon (optional) }]
Rectangle {
    id: root

    property var model: []
    property string current: ""
    // How long the highlight takes to slide to the picked segment.
    property int slideDuration: 200
    signal picked(string id)

    readonly property int index: Math.max(0, model.findIndex(m => m.id === current))
    readonly property real segment: (width - 6) / Math.max(1, model.length)

    implicitHeight: 34
    radius: 11
    color: Theme.surface

    Rectangle {
        x: 3 + root.index * root.segment
        y: 3
        width: root.segment
        height: parent.height - 6
        radius: 8
        antialiasing: true
        color: "#2EFFFFFF"

        Behavior on x { NumberAnimation { duration: root.slideDuration; easing.type: Easing.OutCubic } }
    }

    Row {
        x: 3
        y: 3

        Repeater {
            model: root.model

            delegate: Item {
                id: seg

                required property var modelData
                readonly property bool on: root.current === modelData.id

                width: root.segment
                height: root.height - 6

                Row {
                    anchors.centerIn: parent
                    spacing: 6

                    Icon {
                        visible: !!seg.modelData.icon
                        anchors.verticalCenter: parent.verticalCenter
                        name: seg.modelData.icon || "note"
                        size: 13
                        strokeWidth: 2.2
                        color: seg.on ? Theme.text : Theme.textMuted
                    }
                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        text: seg.modelData.label
                        color: seg.on || tap.containsMouse ? Theme.text : Theme.textMuted
                        font.family: Theme.font
                        font.pixelSize: 11
                        font.weight: seg.on ? Font.DemiBold : Font.Normal
                    }
                }

                MouseArea {
                    id: tap
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: root.picked(seg.modelData.id)
                }
            }
        }
    }
}
