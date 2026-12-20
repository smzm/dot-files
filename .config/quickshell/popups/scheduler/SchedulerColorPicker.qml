import QtQuick
import "SchedulerUtils.js" as SchedulerUtils
import "../../common"

// Palette for a project colour: the six Scheduler presets plus a custom
// picker (saturation/value square, hue bar and a #RRGGBB field) for any
// colour of the user's own. `value` is always a lowercase #RRGGBB string;
// every change is announced through picked(), and setColor() fills the
// picker when a sheet opens.
Item {
    id: root

    property string value: SchedulerUtils.COLORS[0]
    property var presets: SchedulerUtils.COLORS
    property bool expanded: false
    readonly property bool custom: presets.indexOf(SchedulerUtils.normalizeHex(value, "")) < 0
    readonly property bool typing: hexInput.activeFocus

    signal picked(string color)

    implicitHeight: contentColumn.height
    height: implicitHeight

    // HSV state of the custom picker. Kept separately so dragging on the
    // square or hue bar never loses the hue when saturation or value is 0.
    property real hue: 0
    property real sat: 0
    property real val: 0
    property bool hsvDriving: false

    function syncHsv() {
        const hsv = SchedulerUtils.hexToHsv(value)
        if (!hsv)
            return
        hue = hsv.h
        sat = hsv.s
        val = hsv.v
    }

    function setHexText(text) {
        if (typeof hexInput !== "undefined" && hexInput !== null && hexInput.text !== text)
            hexInput.text = text
    }

    function setColor(color) {
        const n = SchedulerUtils.normalizeHex(color, "")
        if (n === "")
            return
        hsvDriving = true
        value = n
        hsvDriving = false
        syncHsv()
        setHexText(n)
        expanded = presets.indexOf(n) < 0
    }

    function applyColor(color, fromHsv) {
        const n = SchedulerUtils.normalizeHex(color, "")
        if (n === "")
            return
        const changed = n !== value
        if (changed) {
            hsvDriving = fromHsv === true
            value = n
            hsvDriving = false
        }
        if (!fromHsv)
            syncHsv()
        setHexText(n)
        if (changed)
            picked(n)
    }

    function applyPreset(color) {
        expanded = false
        applyColor(color, false)
    }

    function applyFromHsv() {
        applyColor(SchedulerUtils.hsvToHex(hue, sat, val), true)
    }

    function commitHex() {
        if (typeof hexInput === "undefined" || hexInput === null)
            return
        const raw = hexInput.text
        const n = SchedulerUtils.normalizeHex(raw, "")
        if (n === "") {
            hexInvalid = raw.trim() !== ""
            return
        }
        hexInvalid = false
        if (n !== value)
            applyColor(n, false)
        else
            setHexText(n)
    }

    property bool hexInvalid: false
    readonly property string previewColor: SchedulerUtils.normalizeHex(value, SchedulerUtils.COLORS[0])

    onValueChanged: {
        const n = SchedulerUtils.normalizeHex(value, "")
        if (n !== "" && n !== value) {
            value = n
            return
        }
        if (n === "")
            return
        setHexText(n)
        if (!hsvDriving)
            syncHsv()
    }

    Component.onCompleted: {
        const n = SchedulerUtils.normalizeHex(value, SchedulerUtils.COLORS[0])
        if (n !== value) {
            value = n
        }
        syncHsv()
        setHexText(value)
    }

    Column {
        id: contentColumn
        width: root.width
        spacing: 8

        // ---- presets + custom toggle ----
        Row {
            spacing: 8

            Repeater {
                model: root.presets
                delegate: Item {
                    id: swatch
                    required property string modelData
                    required property int index
                    readonly property bool selected: SchedulerUtils.normalizeHex(root.value, "")
                        === SchedulerUtils.normalizeHex(swatch.modelData, "")
                    readonly property color swatchColor: SchedulerUtils.normalizeHex(swatch.modelData, "#5e6ad2")

                    width: 32; height: 32

                    Rectangle {
                        anchors.centerIn: parent
                        width: 30; height: 30; radius: 15
                        color: "transparent"
                        border.width: swatch.selected ? 2 : 1
                        border.color: swatch.selected ? "#FFFFFF"
                            : SchedulerUtils.colorAlpha(swatch.swatchColor, swatchMouse.containsMouse ? 0.9 : 0.35)
                        scale: swatchMouse.pressed ? 0.9 : swatchMouse.containsMouse ? 1.07 : 1
                        Behavior on border.color { ColorAnimation { duration: 130 } }
                        Behavior on scale { NumberAnimation { duration: 140; easing.type: Easing.OutCubic } }

                        Rectangle {
                            anchors.centerIn: parent
                            width: 20; height: 20; radius: 10
                            color: swatch.swatchColor
                        }
                        Icon {
                            anchors.centerIn: parent
                            visible: swatch.selected
                            name: "check"
                            size: 11
                            strokeWidth: 2.6
                            color: "#FFFFFF"
                        }
                    }

                    MouseArea {
                        id: swatchMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: root.applyPreset(swatch.modelData)
                    }
                }
            }

            // Opens the custom picker below. When a custom colour is active
            // the button carries it, so the chosen colour stays identifiable
            // even with the picker folded.
            Rectangle {
                id: customButton
                width: 92; height: 32; radius: 10
                color: root.custom
                    ? SchedulerUtils.colorAlpha(root.previewColor, 0.2)
                    : customMouse.containsMouse ? Theme.surfaceHover : Theme.alpha(Theme.text, 0.05)
                border.width: 1
                border.color: root.custom
                    ? SchedulerUtils.colorAlpha(root.previewColor, 0.8)
                    : root.expanded ? Theme.alpha(Theme.accent, 0.6) : Theme.alpha(Theme.text, 0.12)
                scale: customMouse.pressed ? 0.96 : 1
                Behavior on color { ColorAnimation { duration: 130 } }
                Behavior on border.color { ColorAnimation { duration: 130 } }
                Behavior on scale { NumberAnimation { duration: 90 } }

                Row {
                    anchors.centerIn: parent
                    spacing: 6
                    Rectangle {
                        visible: root.custom
                        anchors.verticalCenter: parent.verticalCenter
                        width: 13; height: 13; radius: 6.5
                        color: root.previewColor
                        border.width: 1
                        border.color: SchedulerUtils.colorAlpha("#FFFFFF", 0.55)
                    }
                    Icon {
                        visible: !root.custom
                        anchors.verticalCenter: parent.verticalCenter
                        name: "plus"
                        size: 11
                        strokeWidth: 2.2
                        color: root.expanded ? Theme.accent : Theme.textMuted
                    }
                    Text {
                        font.hintingPreference: Font.PreferDefaultHinting
                        renderType: Text.NativeRendering
                        anchors.verticalCenter: parent.verticalCenter
                        text: "Custom"
                        color: root.custom ? SchedulerUtils.lighten(root.previewColor, 0.38)
                            : root.expanded ? Theme.text : Theme.textMuted
                        font.family: Theme.font
                        font.pixelSize: 10 * Theme.fontScale
                        font.weight: Font.DemiBold
                    }
                }

                MouseArea {
                    id: customMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: root.expanded = !root.expanded
                }
            }
        }

        // ---- custom colour picker ----
        Column {
            visible: root.expanded
            width: parent.width
            spacing: 8

            // Saturation (left to right) and value/brightness (top to bottom).
            Rectangle {
                id: svArea
                width: parent.width
                height: 84
                radius: 10
                clip: true
                color: Qt.hsla(root.hue / 360, 1, 0.5, 1)

                Rectangle {
                    anchors.fill: parent
                    gradient: Gradient {
                        orientation: Gradient.Horizontal
                        GradientStop { position: 0; color: "#FFFFFFFF" }
                        GradientStop { position: 1; color: "#00FFFFFF" }
                    }
                }
                Rectangle {
                    anchors.fill: parent
                    gradient: Gradient {
                        orientation: Gradient.Vertical
                        GradientStop { position: 0; color: "#00000000" }
                        GradientStop { position: 1; color: "#FF000000" }
                    }
                }

                Rectangle {
                    width: 14; height: 14; radius: 7
                    x: Math.max(0, Math.min(svArea.width - width, root.sat * svArea.width - width / 2))
                    y: Math.max(0, Math.min(svArea.height - height, (1 - root.val) * svArea.height - height / 2))
                    color: "transparent"
                    border.width: 2
                    border.color: "#FFFFFF"

                    Rectangle {
                        anchors.centerIn: parent
                        width: 6; height: 6; radius: 3
                        color: root.previewColor
                    }
                }

                MouseArea {
                    anchors.fill: parent
                    onPressed: mouse => {
                        root.sat = Math.max(0, Math.min(1, mouse.x / svArea.width))
                        root.val = 1 - Math.max(0, Math.min(1, mouse.y / svArea.height))
                        root.applyFromHsv()
                    }
                    onPositionChanged: mouse => {
                        if (!pressed)
                            return
                        root.sat = Math.max(0, Math.min(1, mouse.x / svArea.width))
                        root.val = 1 - Math.max(0, Math.min(1, mouse.y / svArea.height))
                        root.applyFromHsv()
                    }
                }
            }

            // Hue strip.
            Rectangle {
                id: hueBar
                width: parent.width
                height: 12
                radius: 6

                gradient: Gradient {
                    orientation: Gradient.Horizontal
                    GradientStop { position: 0.0 / 6.0; color: "#ff0000" }
                    GradientStop { position: 1.0 / 6.0; color: "#ffff00" }
                    GradientStop { position: 2.0 / 6.0; color: "#00ff00" }
                    GradientStop { position: 3.0 / 6.0; color: "#00ffff" }
                    GradientStop { position: 4.0 / 6.0; color: "#0000ff" }
                    GradientStop { position: 5.0 / 6.0; color: "#ff00ff" }
                    GradientStop { position: 1; color: "#ff0000" }
                }

                Rectangle {
                    width: 6; height: 18; radius: 3
                    y: (hueBar.height - height) / 2
                    x: Math.max(0, Math.min(hueBar.width - width, (root.hue / 360) * hueBar.width - width / 2))
                    color: "#FFFFFF"
                    border.width: 1
                    border.color: SchedulerUtils.colorAlpha("#000000", 0.35)
                }

                MouseArea {
                    anchors.fill: parent
                    onPressed: mouse => {
                        root.hue = Math.max(0, Math.min(359.9, (mouse.x / hueBar.width) * 360))
                        root.applyFromHsv()
                    }
                    onPositionChanged: mouse => {
                        if (!pressed)
                            return
                        root.hue = Math.max(0, Math.min(359.9, (mouse.x / hueBar.width) * 360))
                        root.applyFromHsv()
                    }
                }
            }

            // Preview and hex field.
            Item {
                width: parent.width
                height: 30

                Rectangle {
                    id: previewSwatch
                    anchors.verticalCenter: parent.verticalCenter
                    width: 30; height: 30; radius: 9
                    color: root.previewColor
                    border.width: 1
                    border.color: SchedulerUtils.colorAlpha("#FFFFFF", 0.28)
                    Behavior on color { ColorAnimation { duration: 110 } }
                }

                Text {
                    font.hintingPreference: Font.PreferDefaultHinting
                    renderType: Text.NativeRendering
                    id: hexLabel
                    anchors { left: previewSwatch.right; leftMargin: 10; verticalCenter: parent.verticalCenter }
                    text: "HEX"
                    color: Theme.textMuted
                    font.family: Theme.font
                    font.pixelSize: 9 * Theme.fontScale
                    font.weight: Font.DemiBold
                    font.letterSpacing: 0.8
                }

                Rectangle {
                    anchors {
                        left: hexLabel.right; leftMargin: 8
                        right: parent.right
                        verticalCenter: parent.verticalCenter
                    }
                    height: 30
                    radius: 9
                    color: Theme.surface
                    border.width: 1
                    border.color: root.hexInvalid ? Theme.critical
                        : hexInput.activeFocus ? SchedulerUtils.lighten(root.previewColor, 0.1)
                        : Theme.alpha(Theme.text, 0.1)
                    Behavior on border.color { ColorAnimation { duration: 120 } }

                    TextInput {
                        font.hintingPreference: Font.PreferDefaultHinting
                        renderType: TextInput.NativeRendering
                        id: hexInput
                        anchors { fill: parent; leftMargin: 10; rightMargin: 10 }
                        verticalAlignment: TextInput.AlignVCenter
                        color: Theme.text
                        selectionColor: Theme.accent
                        selectedTextColor: Theme.text
                        font.family: Theme.font
                        font.pixelSize: 11 * Theme.fontScale
                        maximumLength: 7
                        selectByMouse: true
                        clip: true
                        onTextEdited: root.commitHex()
                        onEditingFinished: {
                            const n = SchedulerUtils.normalizeHex(hexInput.text, "")
                            if (n === "")
                                hexInput.text = root.value
                            else
                                hexInput.text = n
                            root.hexInvalid = false
                        }
                        Keys.onEscapePressed: {
                            hexInput.text = root.value
                            root.hexInvalid = false
                            hexInput.focus = false
                        }
                    }

                    Text {
                        font.hintingPreference: Font.PreferDefaultHinting
                        renderType: Text.NativeRendering
                        anchors { left: parent.left; leftMargin: 10; verticalCenter: parent.verticalCenter }
                        visible: hexInput.text === "" && hexInput.preeditText === ""
                        text: "#RRGGBB"
                        color: Theme.alpha(Theme.textMuted, 0.65)
                        font.family: Theme.font
                        font.pixelSize: 11 * Theme.fontScale
                    }
                }
            }
        }
    }
}
