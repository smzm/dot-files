import QtQuick
import "SchedulerUtils.js" as SchedulerUtils
import "../../common"

// New-project form. It lives in the same single-column stack as every other
// page, uses the Scheduler app's palette, and writes through SchedulerData.
Item {
    id: root

    property var controller
    property var pageData: ({})
    property int colorIndex: 0
    property bool submitting: false
    readonly property bool typing: nameInput.activeFocus || descInput.activeFocus
    readonly property color selectedColor: SchedulerUtils.COLORS[colorIndex]

    function syncTyping() {
        if (root.controller)
            root.controller.inputFocused = root.typing
    }
    Component.onDestruction: {
        if (root.controller)
            root.controller.inputFocused = false
    }
    Component.onCompleted: {
        SchedulerData.actionError = ""
        if (controller)
            controller.inputFocused = false
    }

    function submit() {
        const name = nameInput.text.trim()
        if (name === "" || root.submitting)
            return
        root.submitting = true
        SchedulerData.createProject(name, descInput.text.trim(), root.selectedColor, function (id) {
            root.submitting = false
            if (id !== "" && root.controller)
                root.controller.projectCreated(id)
        })
    }

    Timer {
        interval: 380
        running: true
        onTriggered: if (root.visible) nameInput.forceActiveFocus()
    }

    Item {
        id: body
        anchors { left: parent.left; right: parent.right; top: parent.top; margins: 18 }
        height: contentColumn.height

        Column {
            id: contentColumn
            width: parent.width
            spacing: 13

            Text {
                font.hintingPreference: Font.PreferDefaultHinting
                renderType: Text.NativeRendering
                width: parent.width
                text: "Set up a workspace for modules and tasks. It is saved straight into Scheduler."
                color: Theme.textMuted
                font.family: Theme.font
                font.pixelSize: 10 * Theme.fontScale
                wrapMode: Text.WordWrap
                lineHeight: 1.25
            }

            // Live preview of the card this project will become.
            Rectangle {
                width: parent.width
                height: 78
                radius: 15
                color: Theme.surface
                border.width: 1
                border.color: SchedulerUtils.colorAlpha(root.selectedColor, 0.4)

                Rectangle {
                    id: previewTile
                    x: 12
                    anchors.verticalCenter: parent.verticalCenter
                    width: 42; height: 42; radius: 13
                    color: SchedulerUtils.colorAlpha(root.selectedColor, 0.18)
                    border.width: 1
                    border.color: SchedulerUtils.colorAlpha(root.selectedColor, 0.32)

                    Icon {
                        anchors.centerIn: parent
                        name: "folder"
                        size: 19
                        color: SchedulerUtils.lighten(root.selectedColor, 0.22)
                    }
                }

                Column {
                    anchors {
                        left: previewTile.right; leftMargin: 12
                        right: parent.right; rightMargin: 14
                        verticalCenter: parent.verticalCenter
                    }
                    spacing: 5

                    Text {
                        font.hintingPreference: Font.PreferDefaultHinting
                        renderType: Text.NativeRendering
                        width: parent.width
                        text: nameInput.text.trim() !== "" ? nameInput.text.trim() : "Project name"
                        color: nameInput.text.trim() !== "" ? Theme.text : Theme.textMuted
                        font.family: Theme.font
                        font.pixelSize: 13 * Theme.fontScale
                        font.weight: Font.DemiBold
                        elide: Text.ElideRight
                    }
                    Text {
                        font.hintingPreference: Font.PreferDefaultHinting
                        renderType: Text.NativeRendering
                        width: parent.width
                        text: descInput.text.trim() !== "" ? descInput.text.trim() : "Your project description"
                        color: Theme.textMuted
                        font.family: Theme.font
                        font.pixelSize: 10 * Theme.fontScale
                        elide: Text.ElideRight
                    }
                    Rectangle {
                        width: parent.width
                        height: 4
                        radius: 2
                        color: Theme.alpha(Theme.text, 0.08)
                    }
                }
            }

            // ---- name field ----
            Column {
                width: parent.width
                spacing: 6

                Text {
                    font.hintingPreference: Font.PreferDefaultHinting
                    renderType: Text.NativeRendering
                    text: "NAME"
                    color: Theme.textMuted
                    font.family: Theme.font
                    font.pixelSize: 10 * Theme.fontScale
                    font.weight: Font.DemiBold
                    font.letterSpacing: 1.0
                }

                Rectangle {
                    width: parent.width
                    height: 42
                    radius: 12
                    color: Theme.surface
                    border.width: 1
                    border.color: nameInput.activeFocus ? SchedulerUtils.lighten(root.selectedColor, 0.1) : Theme.alpha(Theme.text, 0.1)
                    Behavior on border.color { ColorAnimation { duration: 130 } }

                    TextInput {
                        font.hintingPreference: Font.PreferDefaultHinting
                        renderType: TextInput.NativeRendering
                        id: nameInput
                        anchors { fill: parent; leftMargin: 13; rightMargin: 13 }
                        verticalAlignment: TextInput.AlignVCenter
                        color: Theme.text
                        selectionColor: Theme.accent
                        selectedTextColor: Theme.text
                        font.family: Theme.font
                        font.pixelSize: 12 * Theme.fontScale
                        maximumLength: 120
                        selectByMouse: true
                        clip: true
                        onActiveFocusChanged: root.syncTyping()

                        Keys.onReturnPressed: descInput.forceActiveFocus()
                        Keys.onEnterPressed: descInput.forceActiveFocus()
                        Keys.onEscapePressed: if (root.controller) root.controller.back()
                    }
                    Text {
                        font.hintingPreference: Font.PreferDefaultHinting
                        renderType: Text.NativeRendering
                        anchors { left: parent.left; leftMargin: 13; verticalCenter: parent.verticalCenter }
                        visible: nameInput.text === "" && nameInput.preeditText === ""
                        text: "e.g. Website relaunch"
                        color: Theme.alpha(Theme.textMuted, 0.7)
                        font.family: Theme.font
                        font.pixelSize: 12 * Theme.fontScale
                    }
                }
            }

            // ---- description field ----
            Column {
                width: parent.width
                spacing: 6

                Text {
                    font.hintingPreference: Font.PreferDefaultHinting
                    renderType: Text.NativeRendering
                    text: "DESCRIPTION"
                    color: Theme.textMuted
                    font.family: Theme.font
                    font.pixelSize: 10 * Theme.fontScale
                    font.weight: Font.DemiBold
                    font.letterSpacing: 1.0
                }

                Rectangle {
                    width: parent.width
                    height: 42
                    radius: 12
                    color: Theme.surface
                    border.width: 1
                    border.color: descInput.activeFocus ? SchedulerUtils.lighten(root.selectedColor, 0.1) : Theme.alpha(Theme.text, 0.1)
                    Behavior on border.color { ColorAnimation { duration: 130 } }

                    TextInput {
                        font.hintingPreference: Font.PreferDefaultHinting
                        renderType: TextInput.NativeRendering
                        id: descInput
                        anchors { fill: parent; leftMargin: 13; rightMargin: 13 }
                        verticalAlignment: TextInput.AlignVCenter
                        color: Theme.text
                        selectionColor: Theme.accent
                        selectedTextColor: Theme.text
                        font.family: Theme.font
                        font.pixelSize: 12 * Theme.fontScale
                        maximumLength: 400
                        selectByMouse: true
                        clip: true
                        onActiveFocusChanged: root.syncTyping()

                        Keys.onReturnPressed: root.submit()
                        Keys.onEnterPressed: root.submit()
                        Keys.onEscapePressed: if (root.controller) root.controller.back()
                    }
                    Text {
                        font.hintingPreference: Font.PreferDefaultHinting
                        renderType: Text.NativeRendering
                        anchors { left: parent.left; leftMargin: 13; verticalCenter: parent.verticalCenter }
                        visible: descInput.text === "" && descInput.preeditText === ""
                        text: "Optional — a short note about this project"
                        color: Theme.alpha(Theme.textMuted, 0.7)
                        font.family: Theme.font
                        font.pixelSize: 12 * Theme.fontScale
                    }
                }
            }

            // ---- colour picker ----
            Column {
                width: parent.width
                spacing: 8

                Text {
                    font.hintingPreference: Font.PreferDefaultHinting
                    renderType: Text.NativeRendering
                    text: "COLOR"
                    color: Theme.textMuted
                    font.family: Theme.font
                    font.pixelSize: 10 * Theme.fontScale
                    font.weight: Font.DemiBold
                    font.letterSpacing: 1.0
                }

                Row {
                    spacing: 11

                    Repeater {
                        model: SchedulerUtils.COLORS
                        delegate: Item {
                            id: swatch
                            required property string modelData
                            required property int index
                            readonly property bool selected: root.colorIndex === index

                            width: 34; height: 34

                            Rectangle {
                                anchors.centerIn: parent
                                width: 32; height: 32; radius: 16
                                color: "transparent"
                                border.width: swatch.selected ? 2 : 1
                                border.color: swatch.selected ? "#FFFFFF"
                                    : SchedulerUtils.colorAlpha(swatch.modelData, swatchMouse.containsMouse ? 0.9 : 0.35)
                                scale: swatchMouse.pressed ? 0.9 : swatchMouse.containsMouse ? 1.07 : 1
                                Behavior on border.color { ColorAnimation { duration: 130 } }
                                Behavior on scale { NumberAnimation { duration: 140; easing.type: Easing.OutCubic } }

                                Rectangle {
                                    anchors.centerIn: parent
                                    width: 22; height: 22; radius: 11
                                    color: swatch.modelData
                                }
                                Icon {
                                    anchors.centerIn: parent
                                    visible: swatch.selected
                                    name: "check"
                                    size: 12
                                    strokeWidth: 2.6
                                    color: "#FFFFFF"
                                }
                            }

                            MouseArea {
                                id: swatchMouse
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: root.colorIndex = swatch.index
                            }
                        }
                    }
                }
            }

            // Reserve one line for an error so the form never jumps.
            Text {
                font.hintingPreference: Font.PreferDefaultHinting
                renderType: Text.NativeRendering
                width: parent.width
                height: 18
                text: SchedulerData.actionError
                visible: text !== ""
                color: Theme.critical
                font.family: Theme.font
                font.pixelSize: 10 * Theme.fontScale
                elide: Text.ElideRight
                verticalAlignment: Text.AlignVCenter
            }
        }
    }

    // Footer actions stay pinned to the bottom of the page.
    Row {
        anchors { left: parent.left; right: parent.right; bottom: parent.bottom; leftMargin: 18; rightMargin: 18; bottomMargin: 18 }
        spacing: 10

        Rectangle {
            width: (parent.width - 10) * 0.36
            height: 40
            radius: 12
            color: cancelMouse.containsMouse ? Theme.surfaceHover : Theme.surface
            border.width: 1
            border.color: Theme.alpha(Theme.text, 0.08)
            scale: cancelMouse.pressed ? 0.98 : 1
            Behavior on color { ColorAnimation { duration: 120 } }
            Behavior on scale { NumberAnimation { duration: 90 } }

            Text {
                font.hintingPreference: Font.PreferDefaultHinting
                renderType: Text.NativeRendering
                anchors.centerIn: parent
                text: "Cancel"
                color: Theme.text
                font.family: Theme.font
                font.pixelSize: 12 * Theme.fontScale
                font.weight: Font.DemiBold
            }
            MouseArea {
                id: cancelMouse
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: if (root.controller) root.controller.back()
            }
        }

        Rectangle {
            id: createButton
            width: parent.width - (parent.width - 10) * 0.36 - 10
            height: 40
            radius: 12
            enabled: nameInput.text.trim() !== "" && !root.submitting
            opacity: enabled ? 1 : 0.42
            color: createMouse.containsMouse && enabled ? "#2A93FF" : Theme.accent
            scale: createMouse.pressed ? 0.98 : 1
            Behavior on color { ColorAnimation { duration: 120 } }
            Behavior on opacity { NumberAnimation { duration: 180 } }
            Behavior on scale { NumberAnimation { duration: 90 } }

            Row {
                anchors.centerIn: parent
                spacing: 7
                Icon {
                    anchors.verticalCenter: parent.verticalCenter
                    name: root.submitting ? "spinner" : "plus"
                    size: 14
                    strokeWidth: 2.2
                    color: "#FFFFFF"
                }
                Text {
                    font.hintingPreference: Font.PreferDefaultHinting
                    renderType: Text.NativeRendering
                    anchors.verticalCenter: parent.verticalCenter
                    text: root.submitting ? "Creating…" : "Create project"
                    color: "#FFFFFF"
                    font.family: Theme.font
                    font.pixelSize: 12 * Theme.fontScale
                    font.weight: Font.DemiBold
                }
            }
            MouseArea {
                id: createMouse
                anchors.fill: parent
                hoverEnabled: true
                enabled: createButton.enabled
                cursorShape: Qt.PointingHandCursor
                onClicked: root.submit()
            }
        }
    }
}
