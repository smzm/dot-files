import QtQuick
import "../../common"

// One panel of SchedulerContextMenu (the main list or a submenu). Not meant
// to be used on its own.
Rectangle {
    id: panel
    property Item menu
    property var entries: []
    property bool isSub: false
    width: menu.menuWidth
    height: menu.heightFor(entries)
    radius: 12
    color: "#2A2A2D"
    border.width: 1
    border.color: Theme.alpha(Theme.text, 0.12)
    scale: menu.opened ? 1 : 0.96
    transformOrigin: Item.TopLeft
    Behavior on scale { NumberAnimation { duration: 140; easing.type: Easing.OutCubic } }

    Column {
        x: menu.pad
        y: menu.pad
        width: parent.width - menu.pad * 2

        Repeater {
            model: panel.entries
            delegate: Item {
                id: row
                required property var modelData
                required property int index

                readonly property Item menu: panel.menu
                readonly property bool isSep: !!modelData.separator
                readonly property bool isEnabled: modelData.enabled !== false
                readonly property bool hasSub: !!modelData.submenu
                readonly property bool hot: rowMouse.containsMouse && isEnabled
                    || (!panel.isSub && hasSub && menu.subIndex === index)

                width: parent.width
                height: isSep ? menu.sepHeight : menu.itemHeight

                Rectangle {
                    visible: row.isSep
                    anchors { left: parent.left; right: parent.right; leftMargin: 6; rightMargin: 6; verticalCenter: parent.verticalCenter }
                    height: 1
                    color: Theme.alpha(Theme.text, 0.09)
                }

                Rectangle {
                    visible: !row.isSep
                    anchors.fill: parent
                    radius: 8
                    color: row.hot
                        ? (row.modelData.danger ? Theme.alpha(Theme.critical, 0.2) : Theme.alpha(Theme.accent, 0.28))
                        : Theme.alpha(row.modelData.danger ? Theme.critical : Theme.accent, 0)
                    Behavior on color { ColorAnimation { duration: 90 } }
                }

                Row {
                    visible: !row.isSep
                    anchors { left: parent.left; leftMargin: 9; verticalCenter: parent.verticalCenter }
                    spacing: 8
                    opacity: row.isEnabled ? 1 : 0.4

                    Item {
                        width: 14; height: 14
                        anchors.verticalCenter: parent.verticalCenter
                        Icon {
                            anchors.centerIn: parent
                            visible: !!row.modelData.icon || !!row.modelData.checked
                            name: row.modelData.icon ? row.modelData.icon : "check"
                            size: 14
                            strokeWidth: 2
                            color: row.modelData.danger ? Theme.critical
                                : (row.hot ? Theme.text : Theme.textMuted)
                        }
                    }
                    Text {
                        font.hintingPreference: Font.PreferDefaultHinting
                        renderType: Text.NativeRendering
                        anchors.verticalCenter: parent.verticalCenter
                        text: row.modelData.label || ""
                        color: row.modelData.danger ? Theme.critical : Theme.text
                        font.family: Theme.font
                        font.pixelSize: 11 * Theme.fontScale
                        font.weight: Font.Medium
                    }
                }

                Text {
                    font.hintingPreference: Font.PreferDefaultHinting
                    renderType: Text.NativeRendering
                    visible: !row.isSep && !row.hasSub && !!row.modelData.shortcut
                    anchors { right: parent.right; rightMargin: 10; verticalCenter: parent.verticalCenter }
                    text: row.modelData.shortcut || ""
                    color: Theme.textMuted
                    font.family: Theme.font
                    font.pixelSize: 9 * Theme.fontScale
                }

                // Submenu chevron.
                Icon {
                    visible: row.hasSub
                    anchors { right: parent.right; rightMargin: 8; verticalCenter: parent.verticalCenter }
                    name: "back"
                    size: 12
                    strokeWidth: 2
                    rotation: 180
                    color: Theme.textMuted
                }

                MouseArea {
                    id: rowMouse
                    visible: !row.isSep
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: row.isEnabled ? Qt.PointingHandCursor : Qt.ArrowCursor
                    onEntered: {
                        if (panel.isSub)
                            return
                        menu.subIndex = row.hasSub && row.isEnabled ? row.index : -1
                    }
                    onClicked: {
                        if (!row.isEnabled || row.hasSub)
                            return
                        const id = String(row.modelData.id || "")
                        // Closing empties a submenu's entries, which destroys
                        // this very row; keep what is still needed in locals.
                        const m = row.menu
                        m.close()
                        m.triggered(id)
                    }
                }
            }
        }
    }
}
