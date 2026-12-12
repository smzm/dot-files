import Quickshell
import Quickshell.Wayland
import Quickshell.Widgets
import QtQuick
import "../common"

// "Add apps" picker for the dock: every installed application with a search
// box. Click an app (or press Enter on the highlighted one) to pin or unpin
// it. One per screen; it opens on the screen named in DockData.pickerScreen,
// from the dock's "+" tile or from Bar settings.
PanelWindow {
    id: root

    required property var modelData
    screen: modelData

    readonly property bool open:
        DockData.pickerScreen !== "" && DockData.pickerScreen === modelData.name
    property bool windowVisible: false
    property string query: ""
    readonly property real dpr: Math.max(1, modelData.devicePixelRatio || 1)

    onOpenChanged: {
        if (open) {
            closeTimer.stop()
            query = ""
            search.text = ""
            list.currentIndex = 0
            windowVisible = true
            focusTimer.restart()
        } else if (windowVisible) {
            closeTimer.restart()
        }
    }

    function dismiss() {
        DockData.closePicker()
    }

    // Installed apps that match the search, best matches first.
    readonly property var results: {
        if (!windowVisible)
            return []
        const apps = DesktopEntries.applications.values
        const q = query.trim().toLowerCase()
        const out = []
        for (let i = 0; i < apps.length; i++) {
            const app = apps[i]
            if (app.noDisplay)
                continue
            if (q !== "") {
                const keywords = app.keywords ? app.keywords.join(" ") : ""
                const hay = (app.name + " " + app.genericName + " " + app.id
                             + " " + keywords).toLowerCase()
                if (hay.indexOf(q) === -1)
                    continue
            }
            out.push(app)
        }
        out.sort((a, b) => {
            if (q !== "") {
                const sa = a.name.toLowerCase().startsWith(q) ? 0 : 1
                const sb = b.name.toLowerCase().startsWith(q) ? 0 : 1
                if (sa !== sb)
                    return sa - sb
            }
            return a.name.localeCompare(b.name)
        })
        return out
    }

    visible: windowVisible
    anchors {
        top: true
        bottom: true
        left: true
        right: true
    }
    exclusionMode: ExclusionMode.Ignore
    color: "transparent"

    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.namespace: "quickshell-dock-picker"
    WlrLayershell.keyboardFocus: open ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None

    Timer {
        id: closeTimer
        interval: 260
        onTriggered: if (!root.open) root.windowVisible = false
    }

    Timer {
        id: focusTimer
        interval: 60
        onTriggered: search.forceActiveFocus()
    }

    Rectangle {
        anchors.fill: parent
        color: "#9A000008"
        opacity: root.open ? 1 : 0
        Behavior on opacity { NumberAnimation { duration: 180; easing.type: Easing.OutCubic } }

        MouseArea {
            anchors.fill: parent
            onClicked: root.dismiss()
        }
    }

    Rectangle {
        id: card

        width: Math.min(540, root.width - 40)
        height: Math.min(620, root.height - 80)
        anchors.centerIn: parent
        radius: 24
        color: "#F0191B20"
        border.width: 1
        border.color: "#30FFFFFF"
        clip: true
        opacity: root.open ? 1 : 0
        scale: root.open ? 1 : 0.96
        Behavior on opacity { NumberAnimation { duration: 180; easing.type: Easing.OutCubic } }
        Behavior on scale { NumberAnimation { duration: 260; easing.type: Easing.OutCubic } }

        MouseArea {
            anchors.fill: parent
            acceptedButtons: Qt.AllButtons
        }

        // Header
        Item {
            id: header
            width: parent.width
            height: 76

            Rectangle {
                x: 22
                anchors.verticalCenter: parent.verticalCenter
                width: 38
                height: 38
                radius: 12
                color: Theme.alpha(Theme.accent, 0.17)
                border.width: 1
                border.color: Theme.alpha(Theme.accent, 0.26)
                Icon {
                    anchors.centerIn: parent
                    name: "pin"
                    size: 18
                    color: Theme.accent
                }
            }

            Column {
                x: 72
                anchors.verticalCenter: parent.verticalCenter
                spacing: 4
                Text {
                    text: "Pin apps to the dock"
                    color: Theme.text
                    font.family: Theme.font
                    font.pixelSize: 16 * Theme.fontScale
                    font.weight: Font.DemiBold
                    renderType: Text.NativeRendering
                }
                Text {
                    text: "The dock shows on empty workspaces."
                    color: Theme.textMuted
                    font.family: Theme.font
                    font.pixelSize: 10 * Theme.fontScale
                    renderType: Text.NativeRendering
                }
            }

            Rectangle {
                x: parent.width - width - 18
                anchors.verticalCenter: parent.verticalCenter
                width: 32
                height: 32
                radius: 11
                color: closeMouse.containsMouse ? "#28FFFFFF" : "#12FFFFFF"
                Behavior on color { ColorAnimation { duration: 110 } }
                Icon {
                    anchors.centerIn: parent
                    name: "close"
                    size: 15
                    color: closeMouse.containsMouse ? Theme.text : Theme.textMuted
                }
                MouseArea {
                    id: closeMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: root.dismiss()
                }
            }
        }

        // Search
        Rectangle {
            id: searchBox
            x: 20
            y: header.height
            width: parent.width - 40
            height: 42
            radius: 13
            color: "#14FFFFFF"
            border.width: 1
            border.color: search.activeFocus ? Theme.alpha(Theme.accent, 0.6) : "#1AFFFFFF"
            Behavior on border.color { ColorAnimation { duration: 120 } }

            Icon {
                x: 14
                anchors.verticalCenter: parent.verticalCenter
                name: "search"
                size: 16
                color: Theme.textMuted
            }

            TextInput {
                id: search
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.leftMargin: 42
                anchors.rightMargin: 14
                anchors.verticalCenter: parent.verticalCenter
                color: Theme.text
                selectionColor: Theme.alpha(Theme.accent, 0.5)
                selectedTextColor: Theme.text
                font.family: Theme.font
                font.pixelSize: 12 * Theme.fontScale
                renderType: Text.NativeRendering
                clip: true
                focus: root.open

                onTextChanged: {
                    root.query = text
                    list.currentIndex = 0
                    list.positionViewAtBeginning()
                }

                Keys.onEscapePressed: root.dismiss()
                Keys.onDownPressed: {
                    list.currentIndex = Math.min(list.count - 1, list.currentIndex + 1)
                    list.positionViewAtIndex(list.currentIndex, ListView.Contain)
                }
                Keys.onUpPressed: {
                    list.currentIndex = Math.max(0, list.currentIndex - 1)
                    list.positionViewAtIndex(list.currentIndex, ListView.Contain)
                }
                Keys.onReturnPressed: list.toggleCurrent()
                Keys.onEnterPressed: list.toggleCurrent()

                Text {
                    visible: search.text === ""
                    anchors.verticalCenter: parent.verticalCenter
                    text: "Search installed apps"
                    color: "#6C7480"
                    font: search.font
                    renderType: Text.NativeRendering
                }
            }
        }

        // App list
        ListView {
            id: list
            x: 12
            y: header.height + searchBox.height + 12
            width: parent.width - 24
            height: parent.height - y - footer.height - 8
            clip: true
            spacing: 2
            boundsBehavior: Flickable.StopAtBounds
            currentIndex: 0

            model: ScriptModel { values: root.results }

            function toggleCurrent() {
                if (currentIndex >= 0 && currentIndex < root.results.length)
                    DockData.toggle(root.results[currentIndex].id)
            }

            delegate: Rectangle {
                id: appRow

                required property var modelData
                required property int index

                readonly property bool pinned: DockData.isPinned(modelData.id)
                readonly property bool current: ListView.isCurrentItem

                Component.onCompleted: DockData.ensureIcon(modelData)

                width: list.width
                height: 56
                radius: 13
                color: rowMouse.containsMouse ? "#1CFFFFFF"
                    : current ? "#12FFFFFF" : "transparent"
                Behavior on color { ColorAnimation { duration: 90 } }

                AppIcon {
                    id: appIcon
                    x: 12
                    anchors.verticalCenter: parent.verticalCenter
                    size: 36
                    pixels: Math.round(36 * root.dpr)
                    entry: appRow.modelData
                }

                Column {
                    anchors.left: appIcon.right
                    anchors.leftMargin: 14
                    anchors.right: pill.left
                    anchors.rightMargin: 12
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: 3

                    Text {
                        width: parent.width
                        elide: Text.ElideRight
                        text: appRow.modelData.name
                        color: Theme.text
                        font.family: Theme.font
                        font.pixelSize: 12 * Theme.fontScale
                        font.weight: Font.Medium
                        renderType: Text.NativeRendering
                    }
                    Text {
                        width: parent.width
                        elide: Text.ElideRight
                        visible: text !== ""
                        text: appRow.modelData.genericName || appRow.modelData.comment || ""
                        color: Theme.textMuted
                        font.family: Theme.font
                        font.pixelSize: 10 * Theme.fontScale
                        renderType: Text.NativeRendering
                    }
                }

                Rectangle {
                    id: pill
                    anchors.right: parent.right
                    anchors.rightMargin: 12
                    anchors.verticalCenter: parent.verticalCenter
                    height: 28
                    width: pillRow.implicitWidth + 24
                    radius: 14
                    antialiasing: true
                    color: appRow.pinned ? Theme.alpha(Theme.accent, 0.22)
                        : rowMouse.containsMouse ? "#26FFFFFF" : "#12FFFFFF"
                    border.width: appRow.pinned ? 1 : 0
                    border.color: Theme.alpha(Theme.accent, 0.5)
                    Behavior on color { ColorAnimation { duration: 120 } }
                    Behavior on width { NumberAnimation { duration: 160; easing.type: Easing.OutCubic } }

                    Row {
                        id: pillRow
                        anchors.centerIn: parent
                        spacing: 6
                        Icon {
                            anchors.verticalCenter: parent.verticalCenter
                            name: appRow.pinned ? "check" : "plus"
                            size: 13
                            color: appRow.pinned ? Theme.accent : Theme.textMuted
                        }
                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            text: appRow.pinned ? "Pinned" : "Pin"
                            color: appRow.pinned ? Theme.text : Theme.textMuted
                            font.family: Theme.font
                            font.pixelSize: 10 * Theme.fontScale
                            font.weight: Font.Medium
                            renderType: Text.NativeRendering
                        }
                    }
                }

                MouseArea {
                    id: rowMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: {
                        list.currentIndex = appRow.index
                        DockData.toggle(appRow.modelData.id)
                    }
                }
            }

            Text {
                visible: list.count === 0 && root.windowVisible
                anchors.centerIn: parent
                text: "No apps match \u201C" + root.query + "\u201D"
                color: Theme.textMuted
                font.family: Theme.font
                font.pixelSize: 11 * Theme.fontScale
                renderType: Text.NativeRendering
            }
        }

        // Footer
        Item {
            id: footer
            anchors.bottom: parent.bottom
            width: parent.width
            height: 42

            Rectangle {
                width: parent.width
                height: 1
                color: "#18FFFFFF"
            }

            Text {
                x: 22
                anchors.verticalCenter: parent.verticalCenter
                text: DockData.slots.length === 1 ? "1 app pinned"
                    : DockData.slots.length + " apps pinned"
                color: Theme.textMuted
                font.family: Theme.font
                font.pixelSize: 10 * Theme.fontScale
                renderType: Text.NativeRendering
            }

            Text {
                anchors.right: parent.right
                anchors.rightMargin: 22
                anchors.verticalCenter: parent.verticalCenter
                text: "\u2191\u2193 choose   \u21B5 pin   Esc close"
                color: "#6C7480"
                font.family: Theme.font
                font.pixelSize: 10 * Theme.fontScale
                renderType: Text.NativeRendering
            }
        }
    }
}
