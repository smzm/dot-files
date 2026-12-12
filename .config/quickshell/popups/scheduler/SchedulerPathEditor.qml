import QtQuick
import "../../common"

// Inline editor for a folder or file path: a text field, a Browse button,
// optional mode choices and Apply / Cancel. The parent decides what Apply
// does; this item only collects the answer.
Item {
    id: root

    property string path: ""
    property string applyLabel: "Apply"
    property string placeholder: "/home/you/folder"
    // "folder" or "file" picks the native chooser.
    property string browseKind: "folder"
    // [{ id, label, hint }]; leave empty for no choice.
    property var modes: []
    property string mode: modes.length > 0 ? modes[0].id : ""
    property bool confirmApply: false
    property bool busy: false
    property string error: ""
    readonly property bool typing: input.activeFocus

    signal applied(string path, string mode)
    signal cancelled()

    width: parent ? parent.width : 300
    height: column.height

    function open(initial) {
        error = ""
        path = initial || ""
        input.text = path
        input.forceActiveFocus()
        input.selectAll()
    }

    Column {
        id: column
        width: parent.width
        spacing: 8

        Rectangle {
            width: parent.width
            height: 34
            radius: 10
            color: Theme.alpha(Theme.text, 0.05)
            border.width: 1
            border.color: root.error !== "" ? Theme.alpha(Theme.critical, 0.7)
                : (input.activeFocus ? Theme.alpha(Theme.accent, 0.7) : Theme.alpha(Theme.text, 0.1))
            Behavior on border.color { ColorAnimation { duration: 130 } }

            TextInput {
                font.hintingPreference: Font.PreferDefaultHinting
                renderType: TextInput.NativeRendering
                id: input
                anchors { left: parent.left; right: browse.left; leftMargin: 11; rightMargin: 6; verticalCenter: parent.verticalCenter }
                color: Theme.text
                selectionColor: Theme.accent
                selectedTextColor: Theme.text
                font.family: Theme.font
                font.pixelSize: 10 * Theme.fontScale
                selectByMouse: true
                clip: true
                onTextChanged: { root.path = text; if (root.error !== "") root.error = "" }
                Keys.onReturnPressed: if (!root.confirmApply) root.submit()
                Keys.onEnterPressed: if (!root.confirmApply) root.submit()
                Keys.onEscapePressed: root.cancelled()
            }
            Text {
                font.hintingPreference: Font.PreferDefaultHinting
                renderType: Text.NativeRendering
                anchors { left: input.left; verticalCenter: parent.verticalCenter }
                visible: input.text === "" && input.preeditText === ""
                text: root.placeholder
                color: Theme.alpha(Theme.textMuted, 0.7)
                font.family: Theme.font
                font.pixelSize: 10 * Theme.fontScale
            }

            SchedulerPill {
                id: browse
                anchors { right: parent.right; rightMargin: 4; verticalCenter: parent.verticalCenter }
                height: 26
                text: "Browse"
                icon: "folder"
                busy: SchedulerData.picking
                onClicked: SchedulerData.pick(root.browseKind, result => {
                    if (result && result.ok && result.path) {
                        input.text = result.path
                        root.error = ""
                    } else if (result && result.error && result.error !== "cancelled") {
                        root.error = String(result.error)
                    }
                })
            }
        }

        // Mode choices, as a segmented control with a one-line explanation.
        Item {
            visible: root.modes.length > 0
            width: parent.width
            height: visible ? 28 + 6 + hint.implicitHeight : 0

            Row {
                id: segs
                spacing: 4
                Repeater {
                    model: root.modes
                    delegate: Rectangle {
                        required property var modelData
                        readonly property bool picked: root.mode === modelData.id
                        width: segText.implicitWidth + 20
                        height: 26
                        radius: 8
                        color: picked ? Theme.alpha(Theme.accent, 0.28) : Theme.alpha(Theme.text, 0.06)
                        border.width: 1
                        border.color: picked ? Theme.alpha(Theme.accent, 0.6) : Theme.alpha(Theme.text, 0.08)
                        Behavior on color { ColorAnimation { duration: 120 } }
                        Text {
                            font.hintingPreference: Font.PreferDefaultHinting
                            renderType: Text.NativeRendering
                            id: segText
                            anchors.centerIn: parent
                            text: modelData.label
                            color: picked ? Theme.text : Theme.textMuted
                            font.family: Theme.font
                            font.pixelSize: 10 * Theme.fontScale
                            font.weight: picked ? Font.DemiBold : Font.Normal
                        }
                        MouseArea {
                            anchors.fill: parent
                            cursorShape: Qt.PointingHandCursor
                            onClicked: root.mode = modelData.id
                        }
                    }
                }
            }
            Text {
                font.hintingPreference: Font.PreferDefaultHinting
                renderType: Text.NativeRendering
                id: hint
                anchors { left: parent.left; right: parent.right; top: segs.bottom; topMargin: 6 }
                text: {
                    for (let i = 0; i < root.modes.length; i++)
                        if (root.modes[i].id === root.mode)
                            return root.modes[i].hint || ""
                    return ""
                }
                color: Theme.textMuted
                font.family: Theme.font
                font.pixelSize: 9 * Theme.fontScale
                wrapMode: Text.WordWrap
            }
        }

        Text {
            font.hintingPreference: Font.PreferDefaultHinting
            renderType: Text.NativeRendering
            visible: root.error !== ""
            width: parent.width
            text: root.error
            color: Theme.critical
            font.family: Theme.font
            font.pixelSize: 10 * Theme.fontScale
            wrapMode: Text.WordWrap
        }

        Row {
            spacing: 6
            SchedulerPill {
                text: root.applyLabel
                primary: !root.confirmApply
                danger: root.confirmApply
                confirm: root.confirmApply
                confirmLabel: "Confirm " + root.applyLabel.toLowerCase()
                busy: root.busy
                enabled: root.path.trim() !== "" && !root.busy
                onClicked: root.submit()
            }
            SchedulerPill {
                text: "Cancel"
                enabled: !root.busy
                onClicked: root.cancelled()
            }
        }
    }

    function submit() {
        if (path.trim() === "" || busy)
            return
        applied(path.trim(), mode)
    }
}
