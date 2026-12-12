import QtQuick
import "SchedulerUtils.js" as SchedulerUtils
import "../../common"

// A titled card on the Settings page. Children go into the body.
Rectangle {
    id: root

    property string icon: "folder"
    property string title: ""
    property string subtitle: ""
    property string chip: ""
    default property alias content: body.data

    width: parent ? parent.width : 300
    height: head.height + body.height + 26 + (body.children.length > 0 ? 10 : 0)
    radius: 15
    color: Theme.surface
    border.width: 1
    border.color: Theme.alpha(Theme.text, 0.065)

    Item {
        id: head
        x: 14
        y: 13
        width: parent.width - 28
        height: Math.max(34, titleColumn.implicitHeight)

        Rectangle {
            id: badge
            width: 34; height: 34
            radius: 10
            color: SchedulerUtils.colorAlpha(Theme.accent, 0.16)
            Icon {
                anchors.centerIn: parent
                name: root.icon
                size: 17
                strokeWidth: 2
                color: Theme.accent
            }
        }

        Column {
            id: titleColumn
            anchors { left: badge.right; leftMargin: 12; right: chipBox.left; rightMargin: 8; verticalCenter: parent.verticalCenter }
            spacing: 3
            Text {
                font.hintingPreference: Font.PreferDefaultHinting
                renderType: Text.NativeRendering
                width: parent.width
                text: root.title
                color: Theme.text
                font.family: Theme.font
                font.pixelSize: 12 * Theme.fontScale
                font.weight: Font.DemiBold
                elide: Text.ElideRight
            }
            Text {
                font.hintingPreference: Font.PreferDefaultHinting
                renderType: Text.NativeRendering
                width: parent.width
                visible: root.subtitle !== ""
                text: root.subtitle
                color: Theme.textMuted
                font.family: Theme.font
                font.pixelSize: 10 * Theme.fontScale
                wrapMode: Text.WordWrap
            }
        }

        Rectangle {
            id: chipBox
            anchors { right: parent.right; verticalCenter: parent.verticalCenter }
            visible: root.chip !== ""
            width: visible ? chipText.implicitWidth + 14 : 0
            height: 20
            radius: 10
            color: Theme.alpha(Theme.text, 0.07)
            Text {
                font.hintingPreference: Font.PreferDefaultHinting
                renderType: Text.NativeRendering
                id: chipText
                anchors.centerIn: parent
                text: root.chip
                color: Theme.textMuted
                font.family: Theme.font
                font.pixelSize: 9 * Theme.fontScale
                font.weight: Font.DemiBold
            }
        }
    }

    Column {
        id: body
        x: 14
        y: head.y + head.height + 10
        width: parent.width - 28
        spacing: 8
    }
}
