import QtQuick
import Quickshell
import Quickshell.Widgets
import "../common"

// One level of a tray menu. A row with children opens its submenu inline
// by loading another TrayMenuList underneath it.
Column {
    id: list

    // QsMenuHandle (a SystemTrayItem's menu, or a QsMenuEntry for submenus)
    property var menu: null

    // Emitted after an entry was triggered, so the window can close.
    signal activated()

    spacing: 2

    QsMenuOpener {
        id: opener
        menu: list.menu
    }

    // Reserve the icon / check column only if some row needs it, so plain
    // text menus are not indented for nothing.
    readonly property bool hasLeading: {
        const items = opener.children ? opener.children.values : []
        return items.some(e => !e.isSeparator
            && (e.icon !== "" || e.buttonType !== QsMenuButtonType.None))
    }

    Repeater {
        model: opener.children

        delegate: Column {
            id: row

            required property var modelData

            property bool expanded: false
            readonly property bool separator: modelData.isSeparator
            readonly property bool hasChildren: modelData.hasChildren

            width: list.width
            spacing: 2

            // ---- separator ----
            Item {
                visible: row.separator
                width: parent.width
                height: 9

                Rectangle {
                    anchors.centerIn: parent
                    width: parent.width - 16
                    height: 1
                    color: Theme.border
                }
            }

            // ---- entry ----
            Rectangle {
                id: entryRect

                visible: !row.separator
                width: parent.width
                height: 32
                radius: 8

                color: area.pressed && area.enabled
                    ? Theme.border
                    : area.containsMouse && area.enabled
                        ? Theme.surfaceHover
                        : row.expanded ? Theme.surface : "transparent"

                opacity: row.modelData.enabled ? 1 : 0.4

                Behavior on color {
                    ColorAnimation { duration: 90 }
                }

                // Icon, check mark or radio dot
                Item {
                    id: lead

                    x: 10
                    width: 16
                    height: parent.height
                    visible: list.hasLeading

                    IconImage {
                        anchors.centerIn: parent
                        implicitSize: 16
                        mipmap: true
                        source: row.modelData.icon
                        visible: row.modelData.buttonType === QsMenuButtonType.None
                            && row.modelData.icon !== ""
                    }

                    Text {
                        anchors.centerIn: parent
                        visible: row.modelData.buttonType === QsMenuButtonType.CheckBox
                            && row.modelData.checkState !== Qt.Unchecked
                        text: row.modelData.checkState === Qt.PartiallyChecked ? "–" : "✓"
                        color: Theme.accent
                        font.family: Theme.font
                        font.pixelSize: 14 * Theme.fontScale
                        font.weight: Font.DemiBold
                    }

                    Rectangle {
                        anchors.centerIn: parent
                        visible: row.modelData.buttonType === QsMenuButtonType.RadioButton
                            && row.modelData.checkState !== Qt.Unchecked
                        width: 7
                        height: 7
                        radius: 3.5
                        color: Theme.accent
                    }
                }

                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    x: list.hasLeading ? lead.x + lead.width + 10 : 12
                    width: parent.width - x - (row.hasChildren ? 30 : 12)

                    text: row.modelData.text
                    elide: Text.ElideRight
                    color: Theme.text
                    font.family: Theme.font
                    font.pixelSize: Theme.fontSize
                }

                Text {
                    visible: row.hasChildren
                    anchors.right: parent.right
                    anchors.rightMargin: 12
                    anchors.verticalCenter: parent.verticalCenter

                    text: "›"
                    color: Theme.textMuted
                    font.family: Theme.font
                    font.pixelSize: 16 * Theme.fontScale
                    rotation: row.expanded ? 90 : 0

                    Behavior on rotation {
                        NumberAnimation { duration: 150; easing.type: Easing.OutCubic }
                    }
                }

                MouseArea {
                    id: area

                    anchors.fill: parent
                    hoverEnabled: true
                    enabled: row.modelData.enabled
                    cursorShape: Qt.PointingHandCursor

                    onClicked: {
                        if (row.hasChildren) {
                            row.expanded = !row.expanded
                        } else {
                            row.modelData.triggered()
                            list.activated()
                        }
                    }
                }
            }

            // ---- submenu, indented under its parent row ----
            Loader {
                id: sub

                active: row.expanded && row.hasChildren
                visible: active
                x: 12
                width: parent.width - 12
                source: "TrayMenuList.qml"

                onLoaded: {
                    sub.item.menu = row.modelData
                    sub.item.width = Qt.binding(() => sub.width)
                }

                Connections {
                    target: sub.item
                    ignoreUnknownSignals: true

                    function onActivated() {
                        list.activated()
                    }
                }
            }
        }
    }
}
