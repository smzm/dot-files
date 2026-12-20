import QtQuick
import "Description.js" as Description
import "Feeds.js" as Feeds
import "../../common"

// A video's description: paragraphs, headings, lists, chapter rows and
// hashtags, with clickable links and timestamps.
Column {
    id: root

    property string text: ""
    property real textSize: 12
    property color textColor: Theme.text
    property real leading: 1.35
    signal jump(int seconds)

    spacing: 8

    function activate(link) {
        if (link.indexOf("seek:") === 0)
            root.jump(Number(link.slice(5)))
        else
            FeedData.openLink(link)
    }

    Repeater {
        model: Description.parse(root.text, String(Theme.textMuted))

        delegate: Item {
            id: block

            required property var modelData
            readonly property string kind: modelData.type
            readonly property bool rtl: Feeds.isRtl(modelData.text)
            readonly property real indent: kind === "li" ? 16 : kind === "quote" ? 12 : kind === "time" ? stamp.width + 10 : 0

            width: root.width
            height: kind === "rule" ? 9 : body.height + (kind === "head" ? 4 : 0)

            Rectangle {
                visible: block.kind === "rule"
                anchors.verticalCenter: parent.verticalCenter
                width: parent.width
                height: 1
                color: Theme.border
            }

            // Quote bar
            Rectangle {
                visible: block.kind === "quote"
                x: block.rtl ? parent.width - width : 0
                width: 3
                height: parent.height
                radius: 1.5
                color: Theme.accent
            }

            // Bullet mark
            Rectangle {
                visible: block.kind === "li"
                x: block.rtl ? parent.width - 9 : 4
                y: root.textSize * 0.6
                width: 5
                height: 5
                radius: 2.5
                color: Theme.accent
            }

            // Chapter time, clickable
            Rectangle {
                id: stamp
                visible: block.kind === "time"
                x: block.rtl ? parent.width - width : 0
                width: stampText.implicitWidth + 14
                height: stampText.implicitHeight + 6
                radius: 6
                color: stampMouse.containsMouse ? Theme.surfaceHover : Theme.surface

                Text {
                    id: stampText
                    anchors.centerIn: parent
                    text: block.modelData.stamp || ""
                    color: Theme.accent
                    font.family: Theme.font
                    font.pixelSize: root.textSize * 0.9
                    font.weight: Font.DemiBold
                }

                MouseArea {
                    id: stampMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: root.jump(block.modelData.seconds)
                }
            }

            Text {
                id: body
                visible: block.kind !== "rule"
                x: block.rtl ? 0 : block.indent
                y: block.kind === "head" ? 4 : block.kind === "time" ? 3 : 0
                width: parent.width - block.indent
                text: block.modelData.html
                textFormat: Text.StyledText
                wrapMode: Text.Wrap
                horizontalAlignment: block.rtl ? Text.AlignRight : Text.AlignLeft
                color: block.kind === "tags" || block.kind === "quote" ? Theme.textMuted : root.textColor
                linkColor: Theme.accent
                font.family: Feeds.needsPersianFont(block.modelData.text) ? Theme.persianFont : Theme.font
                font.pixelSize: root.textSize * (block.kind === "tags" ? 0.9 : block.kind === "head" ? 1.12 : 1)
                font.weight: block.kind === "head" ? Font.Bold : Font.Normal
                lineHeight: Feeds.needsPersianFont(block.modelData.text) ? Math.max(1.6, root.leading) : root.leading
                onLinkActivated: link => root.activate(link)

                HoverHandler { cursorShape: body.hoveredLink !== "" ? Qt.PointingHandCursor : Qt.ArrowCursor }
            }
        }
    }
}
