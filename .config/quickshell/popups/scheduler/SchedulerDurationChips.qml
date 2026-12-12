import QtQuick
import "SchedulerUtils.js" as SchedulerUtils
import "../../common"

// Duration picker: a few preset chips plus a "Custom" chip. Clicking Custom
// turns it into a small field where any length can be typed, for example
// 45, 45m, 1h, 1.5h, 1h30 or 1:30. Enter applies it, Escape cancels. Lengths
// are rounded to 5 minutes and kept between 5 minutes and 24 hours, which is
// what the helper stores. The chip shows the value when it isn't a preset.
Row {
    id: root

    property int value: 60
    property var presets: [15, 30, 60, 90, 120]
    property real chipWidth: 35
    readonly property bool typing: editing
    readonly property bool customActive: presets.indexOf(value) < 0
    property bool editing: false
    property bool invalid: false

    signal picked(int minutes)

    spacing: 4

    function beginEdit() {
        invalid = false
        field.text = customActive ? String(value) : ""
        editing = true
        field.forceActiveFocus()
        field.selectAll()
    }
    function cancelEdit() {
        editing = false
        invalid = false
        field.focus = false
    }
    function commitEdit() {
        if (!editing)
            return
        const minutes = SchedulerUtils.parseDuration(field.text)
        if (minutes > 0) {
            root.picked(minutes)
            cancelEdit()
        } else if (field.text.trim() === "") {
            cancelEdit()
        } else {
            invalid = true
            shake.restart()
        }
    }

    Repeater {
        model: root.presets
        delegate: Rectangle {
            required property var modelData
            readonly property bool selected: root.value === modelData
            width: Math.max(root.chipWidth, presetLabel.implicitWidth + 14); height: 25; radius: 8
            anchors.verticalCenter: parent.verticalCenter
            color: selected ? Theme.alpha(Theme.accent, 0.24)
                : presetMouse.containsMouse ? Theme.surfaceHover : Theme.surface
            border.width: 1
            border.color: selected ? Theme.alpha(Theme.accent, 0.55) : Theme.alpha(Theme.text, 0.07)
            Behavior on color { ColorAnimation { duration: 110 } }
            Text {
                id: presetLabel
                font.hintingPreference: Font.PreferDefaultHinting
                renderType: Text.NativeRendering
                anchors.centerIn: parent
                text: SchedulerUtils.durationLabel(modelData)
                color: selected ? Theme.text : Theme.textMuted
                font.family: Theme.font
                font.pixelSize: 9 * Theme.fontScale
                font.weight: selected ? Font.DemiBold : Font.Normal
            }
            MouseArea {
                id: presetMouse
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: {
                    root.cancelEdit()
                    root.picked(modelData)
                }
            }
        }
    }

    // Custom chip: label, or a text field while it is being edited.
    Rectangle {
        id: custom
        anchors.verticalCenter: parent.verticalCenter
        height: 25
        radius: 8
        width: root.editing ? 86 : Math.max(50, customLabel.implicitWidth + 24)
        color: root.editing ? Theme.alpha(Theme.text, 0.06)
            : root.customActive ? Theme.alpha(Theme.accent, 0.24)
            : customMouse.containsMouse ? Theme.surfaceHover : Theme.surface
        border.width: 1
        border.color: root.invalid ? Theme.critical
            : root.editing ? Theme.alpha(Theme.accent, 0.7)
            : root.customActive ? Theme.alpha(Theme.accent, 0.55) : Theme.alpha(Theme.text, 0.07)
        Behavior on width { NumberAnimation { duration: 140; easing.type: Easing.OutCubic } }
        Behavior on color { ColorAnimation { duration: 110 } }
        Behavior on border.color { ColorAnimation { duration: 110 } }

        transform: Translate { id: nudge }
        SequentialAnimation {
            id: shake
            NumberAnimation { target: nudge; property: "x"; to: -4; duration: 45 }
            NumberAnimation { target: nudge; property: "x"; to: 4; duration: 70 }
            NumberAnimation { target: nudge; property: "x"; to: 0; duration: 45 }
        }

        Text {
            id: customLabel
            font.hintingPreference: Font.PreferDefaultHinting
            renderType: Text.NativeRendering
            anchors.centerIn: parent
            visible: !root.editing
            text: root.customActive ? SchedulerUtils.durationLabel(root.value) : "Custom"
            color: root.customActive ? Theme.text : Theme.textMuted
            font.family: Theme.font
            font.pixelSize: 9 * Theme.fontScale
            font.weight: root.customActive ? Font.DemiBold : Font.Normal
        }
        TextInput {
            id: field
            anchors { fill: parent; leftMargin: 8; rightMargin: 8 }
            visible: root.editing
            verticalAlignment: TextInput.AlignVCenter
            color: Theme.text
            selectionColor: Theme.alpha(Theme.accent, 0.45)
            font.family: Theme.font
            font.pixelSize: 10 * Theme.fontScale
            clip: true
            selectByMouse: true
            onTextChanged: root.invalid = false
            onAccepted: root.commitEdit()
            onActiveFocusChanged: {
                if (!activeFocus && root.editing)
                    root.commitEdit()
            }
            Keys.onEscapePressed: event => {
                root.cancelEdit()
                event.accepted = true
            }
            Text {
                anchors.verticalCenter: parent.verticalCenter
                visible: field.text === "" && field.preeditText === ""
                text: "1h30, 45m"
                color: Theme.alpha(Theme.textMuted, 0.7)
                font.family: Theme.font
                font.pixelSize: 9 * Theme.fontScale
            }
        }
        MouseArea {
            id: customMouse
            anchors.fill: parent
            enabled: !root.editing
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: root.beginEdit()
        }
    }
}
