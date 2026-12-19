import QtQuick
import "SchedulerUtils.js" as SchedulerUtils
import "../../common"

// "Update" sheet for a project, module or task: name, description and (for a
// task) duration. Fill its page (anchors.fill: parent, high z); it is inert
// until openFor() is called. A click on the dimmed area, Escape or Cancel
// closes it. While open it registers itself as the card's `overlay`, so the
// card's Escape handling closes it before navigating back.
Item {
    id: root

    property var controller
    property color tint: Theme.accent

    property bool opened: false
    property string kind: "task"
    property string itemId: ""
    property int duration: 60
    property bool submitting: false

    readonly property bool typing: nameField.activeFocus || descField.activeFocus
    readonly property bool isTask: kind === "task"
    readonly property string kindLabel: kind === "project" ? "project" : kind === "module" ? "module" : "task"

    // Common choices, plus the item's own duration when it is none of them.
    readonly property var durationChoices: {
        const base = [15, 30, 60, 90, 120]
        if (base.indexOf(duration) < 0)
            base.push(duration)
        base.sort((a, b) => a - b)
        return base.map(v => ({ value: v, label: SchedulerUtils.durationLabel(v) }))
    }

    anchors.fill: parent
    visible: opened || fade.running
    enabled: opened

    function openFor(itemKind, id, name, desc, minutes) {
        if (!id)
            return
        SchedulerData.actionError = ""
        kind = itemKind
        itemId = id
        duration = minutes > 0 ? minutes : 60
        submitting = false
        nameField.text = name || ""
        descField.text = desc || ""
        opened = true
        if (controller)
            controller.overlay = root
        focusTimer.restart()
    }

    function close() {
        if (!opened)
            return
        opened = false
        submitting = false
        nameField.focus = false
        descField.focus = false
        SchedulerData.actionError = ""
        if (controller) {
            if (controller.overlay === root)
                controller.overlay = null
            controller.inputFocused = false
        }
    }

    function save() {
        const name = nameField.text.trim()
        if (name === "" || submitting)
            return
        submitting = true
        SchedulerData.updateItem(kind, itemId, name, descField.text, duration, ok => {
            root.submitting = false
            if (ok)
                root.close()
        })
    }

    onTypingChanged: if (controller && opened) controller.inputFocused = typing

    Timer {
        id: focusTimer
        interval: 120
        onTriggered: {
            if (root.opened) {
                nameField.forceActiveFocus()
                nameField.selectAll()
            }
        }
    }

    // Dim the page and catch outside clicks.
    Rectangle {
        anchors.fill: parent
        color: "#000000"
        opacity: root.opened ? 0.42 : 0
        Behavior on opacity { NumberAnimation { id: fade; duration: 160 } }
    }
    MouseArea {
        anchors.fill: parent
        acceptedButtons: Qt.AllButtons
        onClicked: root.close()
        onWheel: wheel => wheel.accepted = true
    }

    Rectangle {
        id: sheet
        x: 12
        width: parent.width - 24
        height: root.isTask ? 190 : 154
        radius: 16
        color: "#FF1C1C1E"
        border.width: 1
        border.color: root.opened ? SchedulerUtils.colorAlpha(root.tint, 0.6) : Theme.alpha(Theme.text, 0.1)
        opacity: root.opened ? 1 : 0
        y: parent.height - height - 12 + (root.opened ? 0 : height + 24)

        Behavior on y { NumberAnimation { duration: 240; easing.type: Easing.OutCubic } }
        Behavior on opacity { NumberAnimation { duration: 170 } }
        Behavior on height { NumberAnimation { duration: 160; easing.type: Easing.OutCubic } }

        // Swallow clicks so they never reach the dismiss area below.
        MouseArea { anchors.fill: parent }

        Row {
            anchors { left: parent.left; right: parent.right; top: parent.top; leftMargin: 14; rightMargin: 10; topMargin: 11 }
            height: 24
            spacing: 6

            Icon {
                anchors.verticalCenter: parent.verticalCenter
                name: "edit"
                size: 13
                strokeWidth: 2.1
                color: SchedulerUtils.lighten(root.tint, 0.25)
            }
            Text {
                font.hintingPreference: Font.PreferDefaultHinting
                renderType: Text.NativeRendering
                anchors.verticalCenter: parent.verticalCenter
                width: parent.width - 38
                text: "Update " + root.kindLabel
                color: Theme.text
                font.family: Theme.font
                font.pixelSize: 10 * Theme.fontScale
                font.weight: Font.DemiBold
                elide: Text.ElideRight
            }
            Rectangle {
                anchors.verticalCenter: parent.verticalCenter
                width: 24; height: 24; radius: 8
                color: closeMouse.containsMouse ? Theme.surfaceHover : Theme.alpha(Theme.text, 0)
                Behavior on color { ColorAnimation { duration: 110 } }
                Icon { anchors.centerIn: parent; name: "close"; size: 12; strokeWidth: 2.2; color: Theme.textMuted }
                MouseArea {
                    id: closeMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: root.close()
                }
            }
        }

        // Name
        Rectangle {
            id: nameBox
            anchors { left: parent.left; right: parent.right; top: parent.top; leftMargin: 14; rightMargin: 14; topMargin: 42 }
            height: 34
            radius: 10
            color: Theme.surface
            border.width: 1
            border.color: SchedulerData.actionError !== "" ? Theme.critical
                : nameField.activeFocus ? SchedulerUtils.lighten(root.tint, 0.1) : Theme.alpha(Theme.text, 0.1)
            Behavior on border.color { ColorAnimation { duration: 120 } }

            TextInput {
                font.hintingPreference: Font.PreferDefaultHinting
                renderType: TextInput.NativeRendering
                id: nameField
                anchors { fill: parent; leftMargin: 11; rightMargin: 11 }
                verticalAlignment: TextInput.AlignVCenter
                color: Theme.text
                selectionColor: Theme.accent
                selectedTextColor: Theme.text
                font.family: Theme.font
                font.pixelSize: 12 * Theme.fontScale
                maximumLength: 160
                selectByMouse: true
                clip: true
                KeyNavigation.tab: descField
                Keys.onReturnPressed: root.save()
                Keys.onEnterPressed: root.save()
                Keys.onEscapePressed: root.close()
            }
            Text {
                font.hintingPreference: Font.PreferDefaultHinting
                renderType: Text.NativeRendering
                anchors { left: parent.left; leftMargin: 11; verticalCenter: parent.verticalCenter }
                visible: nameField.text === "" && nameField.preeditText === ""
                text: "Name…"
                color: Theme.alpha(Theme.textMuted, 0.7)
                font.family: Theme.font
                font.pixelSize: 12 * Theme.fontScale
            }
        }

        // Description
        Rectangle {
            id: descBox
            anchors { left: parent.left; right: parent.right; top: nameBox.bottom; leftMargin: 14; rightMargin: 14; topMargin: 8 }
            height: 34
            radius: 10
            color: Theme.surface
            border.width: 1
            border.color: descField.activeFocus ? SchedulerUtils.lighten(root.tint, 0.1) : Theme.alpha(Theme.text, 0.1)
            Behavior on border.color { ColorAnimation { duration: 120 } }

            TextInput {
                font.hintingPreference: Font.PreferDefaultHinting
                renderType: TextInput.NativeRendering
                id: descField
                anchors { fill: parent; leftMargin: 11; rightMargin: 11 }
                verticalAlignment: TextInput.AlignVCenter
                color: Theme.text
                selectionColor: Theme.accent
                selectedTextColor: Theme.text
                font.family: Theme.font
                font.pixelSize: 12 * Theme.fontScale
                maximumLength: root.isTask ? 1000 : 400
                selectByMouse: true
                clip: true
                KeyNavigation.tab: nameField
                Keys.onReturnPressed: root.save()
                Keys.onEnterPressed: root.save()
                Keys.onEscapePressed: root.close()
            }
            Text {
                font.hintingPreference: Font.PreferDefaultHinting
                renderType: Text.NativeRendering
                anchors { left: parent.left; leftMargin: 11; verticalCenter: parent.verticalCenter }
                visible: descField.text === "" && descField.preeditText === ""
                text: "Description (optional)…"
                color: Theme.alpha(Theme.textMuted, 0.7)
                font.family: Theme.font
                font.pixelSize: 12 * Theme.fontScale
            }
        }

        // Task duration
        Row {
            visible: root.isTask
            anchors { left: parent.left; top: descBox.bottom; leftMargin: 14; topMargin: 9 }
            spacing: 4

            Text {
                font.hintingPreference: Font.PreferDefaultHinting
                renderType: Text.NativeRendering
                anchors.verticalCenter: parent.verticalCenter
                text: "Duration"
                color: Theme.textMuted
                font.family: Theme.font
                font.pixelSize: 10 * Theme.fontScale
            }
            Item { width: 3; height: 1 }
            Repeater {
                model: root.durationChoices
                delegate: Rectangle {
                    required property var modelData
                    readonly property bool selected: root.duration === modelData.value
                    width: Math.max(35, chipLabel.implicitWidth + 14); height: 25; radius: 8
                    anchors.verticalCenter: parent.verticalCenter
                    color: selected ? Theme.alpha(Theme.accent, 0.24)
                        : chipMouse.containsMouse ? Theme.surfaceHover : Theme.surface
                    border.width: 1
                    border.color: selected ? Theme.alpha(Theme.accent, 0.55) : Theme.alpha(Theme.text, 0.07)
                    Behavior on color { ColorAnimation { duration: 110 } }
                    Text {
                        font.hintingPreference: Font.PreferDefaultHinting
                        renderType: Text.NativeRendering
                        id: chipLabel
                        anchors.centerIn: parent
                        text: modelData.label
                        color: selected ? Theme.text : Theme.textMuted
                        font.family: Theme.font
                        font.pixelSize: 9 * Theme.fontScale
                        font.weight: selected ? Font.DemiBold : Font.Normal
                    }
                    MouseArea {
                        id: chipMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: root.duration = modelData.value
                    }
                }
            }
        }

        // Footer: error (if any) and Save
        Item {
            anchors { left: parent.left; right: parent.right; bottom: parent.bottom; leftMargin: 14; rightMargin: 14; bottomMargin: 12 }
            height: 30

            Text {
                font.hintingPreference: Font.PreferDefaultHinting
                renderType: Text.NativeRendering
                visible: SchedulerData.actionError !== ""
                anchors { left: parent.left; right: saveButton.left; rightMargin: 8; verticalCenter: parent.verticalCenter }
                text: SchedulerData.actionError
                color: Theme.critical
                font.family: Theme.font
                font.pixelSize: 10 * Theme.fontScale
                elide: Text.ElideRight
            }

            Rectangle {
                id: saveButton
                anchors { right: parent.right; verticalCenter: parent.verticalCenter }
                width: 78; height: 30; radius: 10
                enabled: nameField.text.trim() !== "" && !root.submitting
                opacity: enabled ? 1 : 0.42
                color: saveMouse.containsMouse && enabled ? "#2A93FF" : Theme.accent
                scale: saveMouse.pressed ? 0.96 : 1
                Behavior on color { ColorAnimation { duration: 120 } }
                Behavior on opacity { NumberAnimation { duration: 160 } }
                Behavior on scale { NumberAnimation { duration: 90 } }

                Text {
                    font.hintingPreference: Font.PreferDefaultHinting
                    renderType: Text.NativeRendering
                    anchors.centerIn: parent
                    text: root.submitting ? "Saving…" : "Save"
                    color: "#FFFFFF"
                    font.family: Theme.font
                    font.pixelSize: 10 * Theme.fontScale
                    font.weight: Font.DemiBold
                }
                MouseArea {
                    id: saveMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    enabled: saveButton.enabled
                    cursorShape: Qt.PointingHandCursor
                    onClicked: root.save()
                }
            }
        }
    }
}
