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
    // Tint the highlight with the accent colour when a mode is active.
    property bool accent: false
    // A deep, joined control: dark recessed track, hairline dividers and a
    // darker selected segment that stays readable against the track.
    property bool dark: false
    signal picked(string id)

    readonly property int index: Math.max(0, model.findIndex(m => m.id === current))
    readonly property real segment: (width - 6) / Math.max(1, model.length)

    implicitHeight: 34
    radius: 11
    color: dark ? "#0C0C0F" : Theme.surface
    border.width: dark ? 1 : 0
    border.color: dark
        ? (accent ? Theme.alpha(Theme.accent, 0.30) : "#16FFFFFF")
        : "transparent"
    Behavior on border.color { ColorAnimation { duration: 220 } }

    // Hairline dividers tie the three choices into one connected strip.
    // The sliding highlight is drawn over them, so it reads as one piece.
    Repeater {
        model: root.dark ? Math.max(0, root.model.length - 1) : 0

        Rectangle {
            required property int index
            x: 3 + (index + 1) * root.segment - 0.5
            y: 10
            width: 1
            height: root.height - 20
            color: "#16FFFFFF"
        }
    }

    Item {
        id: thumb
        x: 3 + root.index * root.segment
        y: 3
        width: root.segment
        height: root.height - 6

        Behavior on x { NumberAnimation { duration: root.slideDuration; easing.type: Easing.OutCubic } }

        // Neutral selection: dark and slightly lifted off the recessed track.
        Rectangle {
            anchors.fill: parent
            radius: 8
            antialiasing: true
            color: root.dark ? "#222227" : "#2EFFFFFF"
            border.width: root.dark ? 1 : 0
            border.color: "#22FFFFFF"
            opacity: root.accent ? 0 : 1
            Behavior on opacity { ColorAnimation { duration: 220 } }
        }

        // Active selection: a deep accent fill tied to the mode that is on.
        Rectangle {
            anchors.fill: parent
            radius: 8
            antialiasing: true
            visible: opacity > 0.01
            opacity: root.accent && !root.dark ? 1 : 0
            color: Theme.alpha(Theme.accent, 0.30)
            Behavior on opacity { ColorAnimation { duration: 220 } }
        }
        Rectangle {
            anchors.fill: parent
            radius: 8
            antialiasing: true
            visible: opacity > 0.01
            opacity: root.accent && root.dark ? 1 : 0
            border.width: 1
            border.color: Theme.alpha(Theme.accent, 0.55)
            gradient: Gradient {
                orientation: Gradient.Vertical
                GradientStop { position: 0; color: "#1B4A7C" }
                GradientStop { position: 1; color: "#0F2E52" }
            }
            Behavior on opacity { ColorAnimation { duration: 220 } }
        }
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

                Rectangle {
                    anchors.fill: parent
                    anchors.margins: 1
                    radius: 7
                    color: tap.containsMouse && !seg.on ? "#10FFFFFF" : "transparent"
                    Behavior on color { ColorAnimation { duration: 150 } }
                }

                Row {
                    anchors.centerIn: parent
                    spacing: 6

                    Icon {
                        visible: !!seg.modelData.icon
                        anchors.verticalCenter: parent.verticalCenter
                        name: seg.modelData.icon || "note"
                        size: 13
                        strokeWidth: 2.2
                        color: seg.on
                            ? (root.dark && root.accent ? "#DCEEFF" : Theme.text)
                            : Theme.textMuted
                        Behavior on color { ColorAnimation { duration: 160 } }
                    }
                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        text: seg.modelData.label
                        color: seg.on
                            ? (root.dark && root.accent ? "#E4F1FF" : Theme.text)
                            : tap.containsMouse ? Theme.text : Theme.textMuted
                        font.family: Theme.font
                        font.pixelSize: 11 * Theme.fontScale
                        font.weight: seg.on ? Font.DemiBold : Font.Normal
                        Behavior on color { ColorAnimation { duration: 160 } }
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
