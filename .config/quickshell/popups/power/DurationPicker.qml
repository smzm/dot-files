import QtQuick
import "../../common"

// An exact duration picker: hours and minutes boxes you can type into, step
// with - / + (hold to repeat), or scroll over. A value is applied shortly
// after the last change, so stepping through numbers sends one update, not
// many. "Never" switches the rule off and locks the boxes; clicking it again
// switches the rule on with the default value.
Item {
    id: root

    // The value in effect, in seconds. 0 means off. Only used to fill the
    // boxes (idle rules); leave it at 0 for countdowns, whose remaining time
    // changes every second.
    property int seconds: 0
    // Minutes shown when nothing is in effect.
    property int defaultMinutes: 30
    property string offLabel: "Never"
    property bool offSelected: false

    // True while a box wants the keyboard. The popup window only takes
    // keyboard focus when something asks for it, never on plain hover.
    readonly property bool wantsKeys: hoursBox.wants || minutesBox.wants

    readonly property int minMinutes: 1
    readonly property int maxMinutes: 99 * 60 + 59

    // Draft value in whole minutes.
    property int draft: defaultMinutes
    property bool draftChanged: false

    signal applied(int seconds)
    signal cleared()

    implicitWidth: layout.implicitWidth
    implicitHeight: 30

    function clampMinutes(value) {
        return Math.max(minMinutes, Math.min(maxMinutes, Math.round(value)))
    }

    function setDraft(value) {
        draft = clampMinutes(value)
        draftChanged = true
        applyTimer.restart()
    }

    function syncFromValue() {
        if (!draftChanged && seconds > 0)
            draft = clampMinutes(seconds / 60)
    }

    function reset() {
        applyTimer.stop()
        draftChanged = false
        hoursBox.wants = false
        minutesBox.wants = false
        syncFromValue()
    }

    // Turn the rule on with its default value.
    function activate() {
        applyTimer.stop()
        draft = defaultMinutes
        commit()
    }

    function commit() {
        applyTimer.stop()
        applied(draft * 60)
        draftChanged = false
        hoursBox.wants = false
        minutesBox.wants = false
    }

    Timer {
        id: applyTimer
        interval: 700
        onTriggered: if (!root.offSelected) root.commit()
    }

    onSecondsChanged: syncFromValue()
    Component.onCompleted: syncFromValue()

    // A small - / + button. Hold it to repeat: slow first step, then fast.
    component Stepper: Item {
        id: stepper

        property string glyph: ""
        signal step()

        implicitWidth: 16
        implicitHeight: 28

        Text {
            anchors.fill: parent
            horizontalAlignment: Text.AlignHCenter
            verticalAlignment: Text.AlignVCenter
            text: stepper.glyph
            color: stepMouse.containsMouse ? Theme.text : Theme.textMuted
            font.family: Theme.font
            font.pixelSize: 14 * Theme.fontScale
        }

        Timer {
            id: repeat
            interval: 380
            repeat: true
            onTriggered: {
                interval = 70
                stepper.step()
            }
        }

        MouseArea {
            id: stepMouse
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onPressed: {
                stepper.step()
                repeat.interval = 380
                repeat.restart()
            }
            onReleased: repeat.stop()
            onCanceled: repeat.stop()
            onExited: repeat.stop()
        }
    }

    // One number box: [-] 12 h [+]. `unit` is the label after the number,
    // `value` the shown number, `perStep` how many minutes one step moves.
    component NumberBox: Rectangle {
        id: box

        property string unit: ""
        property int value: 0
        property int perStep: 1
        property int maxDigits: 2
        // True while this box has been clicked for typing.
        property bool wants: false
        // Receives what was typed, as a number, or a step in minutes.
        signal typed(int number)
        signal stepped(int minutes)

        implicitWidth: 66
        implicitHeight: 30
        radius: 9
        color: Theme.bg
        border.width: 1
        border.color: input.activeFocus ? Theme.accent : Theme.border

        Behavior on border.color { ColorAnimation { duration: 110 } }

        Row {
            anchors.centerIn: parent
            spacing: 0

            Stepper {
                glyph: "−"
                onStep: box.stepped(-box.perStep)
            }

            TextInput {
                id: input

                width: 20
                height: 28
                horizontalAlignment: TextInput.AlignHCenter
                verticalAlignment: TextInput.AlignVCenter
                color: Theme.text
                selectionColor: Theme.accent
                selectedTextColor: Theme.text
                font.family: Theme.font
                font.pixelSize: 13 * Theme.fontScale
                font.weight: Font.Medium
                maximumLength: box.maxDigits
                inputMethodHints: Qt.ImhDigitsOnly
                validator: IntValidator { bottom: 0; top: 99 }
                selectByMouse: true

                // The number follows the draft unless it is being typed.
                Binding {
                    target: input
                    property: "text"
                    value: String(box.value)
                    when: !input.activeFocus
                    restoreMode: Binding.RestoreNone
                }

                onActiveFocusChanged: {
                    if (activeFocus) {
                        selectAll()
                    } else {
                        box.wants = false
                    }
                }

                onEditingFinished: {
                    box.typed(text === "" ? 0 : parseInt(text, 10))
                    focus = false
                }

                Keys.onEscapePressed: {
                    text = String(box.value)
                    focus = false
                }

                // Clicking asks the popup for keyboard focus, then takes it
                // once the window has it.
                TapHandler {
                    onPressedChanged: {
                        if (pressed) {
                            box.wants = true
                            grab.restart()
                        }
                    }
                }

                Timer {
                    id: grab
                    interval: 70
                    onTriggered: input.forceActiveFocus()
                }
            }

            Text {
                anchors.verticalCenter: parent.verticalCenter
                width: 9
                text: box.unit
                color: Theme.textMuted
                font.family: Theme.font
                font.pixelSize: 11 * Theme.fontScale
            }

            Stepper {
                glyph: "+"
                onStep: box.stepped(box.perStep)
            }
        }

        // Scroll over a box to step it.
        MouseArea {
            anchors.fill: parent
            acceptedButtons: Qt.NoButton
            onWheel: wheel => {
                box.stepped((wheel.angleDelta.y > 0 ? 1 : -1) * box.perStep)
                wheel.accepted = true
            }
        }
    }

    Row {
        id: layout

        anchors.fill: parent
        spacing: 5

        NumberBox {
            id: hoursBox

            anchors.verticalCenter: parent.verticalCenter
            enabled: !root.offSelected
            opacity: enabled ? 1 : 0.35
            unit: "h"
            perStep: 60
            value: Math.floor(root.draft / 60)
            onTyped: number => root.setDraft(number * 60 + root.draft % 60)
            onStepped: minutes => root.setDraft(root.draft + minutes)
        }

        NumberBox {
            id: minutesBox

            anchors.verticalCenter: parent.verticalCenter
            enabled: !root.offSelected
            opacity: enabled ? 1 : 0.35
            unit: "m"
            perStep: 1
            value: root.draft % 60
            // 90 minutes typed here carries into the hours box.
            onTyped: number => root.setDraft(Math.floor(root.draft / 60) * 60 + number)
            onStepped: minutes => root.setDraft(root.draft + minutes)
        }

        Chip {
            anchors.verticalCenter: parent.verticalCenter
            label: root.offLabel
            selected: root.offSelected
            // Toggles "Never": the owner decides what each state does. A
            // pending step must not fire afterwards and undo it.
            onClicked: {
                applyTimer.stop()
                root.draftChanged = false
                hoursBox.wants = false
                minutesBox.wants = false
                root.cleared()
            }
        }
    }
}
