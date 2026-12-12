import QtQuick
import "../../common"
import "Flash.js" as Flash

// A text box with a glyph on the left. The border and a soft glow ease in
// while it has the keyboard. `secret` hides the text and adds an eye button.
Rectangle {
    id: root

    property alias text: input.text
    property string placeholder: ""
    property string icon: ""
    property bool secret: false
    property bool revealed: false
    property bool invalid: false
    readonly property bool focused: input.activeFocus
    readonly property alias input: input

    signal accepted()
    signal focusChanged2(bool focused)

    function forceFocus() { input.forceActiveFocus() }
    function blur() { input.focus = false }

    implicitHeight: 42
    radius: 12
    antialiasing: true
    color: focused ? "#18FFFFFF" : Theme.surface
    border.width: 1
    border.color: invalid ? Theme.critical : focused ? Theme.accent : Theme.border

    Behavior on color { ColorAnimation { duration: 140 } }
    Behavior on border.color { ColorAnimation { duration: 160 } }

    // The glow.
    Rectangle {
        z: -1
        anchors.fill: parent
        anchors.margins: -3
        radius: root.radius + 3
        color: "transparent"
        border.width: 3
        border.color: Theme.alpha(root.invalid ? Theme.critical : Theme.accent, 0.22)
        opacity: root.focused || root.invalid ? 1 : 0
        Behavior on opacity { NumberAnimation { duration: 180 } }
    }

    onFocusedChanged: focusChanged2(focused)

    Icon {
        id: lead
        anchors { left: parent.left; leftMargin: 13; verticalCenter: parent.verticalCenter }
        name: root.icon
        size: 16
        strokeWidth: 2
        color: root.focused ? Theme.accent : Theme.textMuted
    }

    TextInput {
        id: input
        anchors {
            left: lead.right; leftMargin: 10
            right: eye.left; rightMargin: 6
            verticalCenter: parent.verticalCenter
        }
        color: Theme.text
        selectionColor: Theme.accent
        selectedTextColor: Theme.text
        font.family: Theme.font
        font.pixelSize: 13 * Theme.fontScale
        echoMode: root.secret && !root.revealed ? TextInput.Password : TextInput.Normal
        passwordCharacter: "\u2022"
        selectByMouse: true
        clip: true
        maximumLength: 200
        inputMethodHints: root.secret ? Qt.ImhSensitiveData | Qt.ImhNoPredictiveText : Qt.ImhEmailCharactersOnly
        Keys.onReturnPressed: root.accepted()
        Keys.onEnterPressed: root.accepted()
    }

    Text {
        anchors.fill: input
        verticalAlignment: Text.AlignVCenter
        visible: input.text === "" && input.preeditText === ""
        text: root.placeholder
        elide: Text.ElideRight
        color: Theme.textMuted
        opacity: 0.7
        font.family: Theme.font
        font.pixelSize: 13 * Theme.fontScale
    }

    Item {
        id: eye
        anchors { right: parent.right; rightMargin: root.secret ? 6 : 0; verticalCenter: parent.verticalCenter }
        width: root.secret ? 30 : 0
        height: 30
        visible: root.secret

        Icon {
            anchors.centerIn: parent
            name: root.revealed ? "eyeoff" : "eye"
            size: 16
            color: eyeMouse.containsMouse ? Theme.text : Theme.textMuted
        }
        MouseArea {
            id: eyeMouse
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: root.revealed = !root.revealed
        }
    }
}
