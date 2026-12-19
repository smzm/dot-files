import Quickshell
import Quickshell.Wayland
import QtQuick
import ".."

// A standalone, screen-centred control panel for the bar itself. It is a
// full-screen overlay surface only so it can dim the desktop and receive
// keyboard focus; the settings card is independent of the bar's geometry.
PanelWindow {
    id: root

    property var targetScreen: null
    property bool open: false
    property bool windowVisible: false
    property string activeTab: "appearance"

    onOpenChanged: {
        if (open) {
            closeWindowTimer.stop()
            windowVisible = true
        } else if (windowVisible) {
            closeWindowTimer.restart()
        }
    }

    signal closeRequested()

    screen: targetScreen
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
    WlrLayershell.namespace: "quickshell-bar-settings"
    WlrLayershell.keyboardFocus: open
        ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None

    readonly property real cardWidth: Math.max(560, Math.min(1040, width - 40))
    readonly property real cardHeight: Math.max(360, Math.min(720, height - 40))
    readonly property var tabs: [
        { id: "appearance", label: "Appearance", icon: "sliders", note: "Layout and surface" },
        { id: "modules", label: "Modules", icon: "apps", note: "Choose what is shown" },
        { id: "dock", label: "Dock", icon: "pin", note: "Pinned apps on empty workspaces" },
        { id: "typography", label: "Typography", icon: "textsize", note: "Fonts and sizing" },
        { id: "behavior", label: "Behavior", icon: "gear", note: "Interaction and timing" },
        { id: "backup", label: "Backup", icon: "download", note: "Save and restore everything" }
    ]

    // Backup page state: which inline path editor is open ("", "restore" or
    // "folder"). The results of backups themselves live in BackupData.
    property string backupEditing: ""

    function dismiss() {
        root.closeRequested()
    }

    Timer {
        id: closeWindowTimer
        interval: 250
        repeat: false
        onTriggered: if (!root.open) root.windowVisible = false
    }

    // Close on an Escape key even when focus is on one of the controls.
    Item {
        anchors.fill: parent
        focus: root.open
        Keys.onEscapePressed: root.dismiss()
    }

    // Backdrop is deliberately subtle: it separates the settings workspace
    // from the desktop without making the window feel like a system dialog.
    Rectangle {
        anchors.fill: parent
        color: "#A9000008"
        opacity: root.open ? 1 : 0
        Behavior on opacity { NumberAnimation { duration: 180; easing.type: Easing.OutCubic } }

        MouseArea {
            anchors.fill: parent
            onClicked: root.dismiss()
        }
    }

    Rectangle {
        id: card
        width: root.cardWidth
        height: root.cardHeight
        anchors.centerIn: parent
        radius: 24
        color: "#F0191B20"
        border.width: 1
        border.color: "#30FFFFFF"
        clip: true
        scale: root.open ? 1 : 0.985
        opacity: root.open ? 1 : 0
        Behavior on scale { NumberAnimation { duration: 220; easing.type: Easing.OutCubic } }
        Behavior on opacity { NumberAnimation { duration: 180; easing.type: Easing.OutCubic } }

        // The card itself consumes clicks so they do not reach the backdrop.
        MouseArea {
            anchors.fill: parent
            acceptedButtons: Qt.AllButtons
        }

        Column {
            anchors.fill: parent
            spacing: 0

            // Header
            Rectangle {
                width: parent.width
                height: 92
                color: "#16181D"

                Item {
                    anchors.fill: parent

                    Rectangle {
                        x: 28
                        width: 42
                        height: 42
                        radius: 14
                        anchors.verticalCenter: parent.verticalCenter
                        color: Theme.alpha(Theme.accent, 0.17)
                        border.width: 1
                        border.color: Theme.alpha(Theme.accent, 0.26)
                        Icon {
                            anchors.centerIn: parent
                            name: "gear"
                            size: 21
                            color: Theme.accent
                        }
                    }

                    Column {
                        x: 85
                        anchors.verticalCenter: parent.verticalCenter
                        spacing: 5
                        Text {
                            text: "Bar settings"
                            color: Theme.text
                            font.family: Theme.font
                            font.pixelSize: 19 * Theme.fontScale
                            font.weight: Font.DemiBold
                            renderType: Text.NativeRendering
                            font.hintingPreference: Font.PreferDefaultHinting
                        }
                        Text {
                            text: "Shape your workspace, modules and interactions"
                            color: Theme.textMuted
                            font.family: Theme.font
                            font.pixelSize: 11 * Theme.fontScale
                            renderType: Text.NativeRendering
                            font.hintingPreference: Font.PreferDefaultHinting
                        }
                    }

                    Rectangle {
                        x: parent.width - width - 24
                        width: 36
                        height: 36
                        radius: 12
                        anchors.verticalCenter: parent.verticalCenter
                        color: closeMouse.containsMouse ? "#28FFFFFF" : "#12FFFFFF"
                        border.width: 1
                        border.color: "#20FFFFFF"
                        Icon {
                            anchors.centerIn: parent
                            name: "close"
                            size: 17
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
            }

            // Main workspace: section navigation at left, live settings at right.
            Row {
                width: parent.width
                height: parent.height - 92
                spacing: 0

                Rectangle {
                    id: sidebar
                    width: Math.min(224, Math.max(160, parent.width * 0.24))
                    height: parent.height
                    color: "#101216"

                    Column {
                        anchors.fill: parent
                        anchors.topMargin: 24
                        anchors.leftMargin: 14
                        anchors.rightMargin: 14
                        spacing: 6

                        Text {
                            text: "CONTROL CENTER"
                            x: 12
                            color: "#69717D"
                            font.family: Theme.font
                            font.pixelSize: 9 * Theme.fontScale
                            font.weight: Font.Bold
                            font.letterSpacing: 1.2
                            renderType: Text.NativeRendering
                        }

                        Repeater {
                            model: root.tabs
                            delegate: Rectangle {
                                required property var modelData
                                width: sidebar.width - 28
                                height: 54
                                radius: 13
                                color: root.activeTab === modelData.id ? Theme.alpha(Theme.accent, 0.17)
                                    : tabMouse.containsMouse ? "#18FFFFFF" : "transparent"
                                border.width: root.activeTab === modelData.id ? 1 : 0
                                border.color: Theme.alpha(Theme.accent, 0.3)

                                Row {
                                    anchors.fill: parent
                                    anchors.leftMargin: 12
                                    spacing: 12

                                    Rectangle {
                                        width: 30
                                        height: 30
                                        radius: 10
                                        anchors.verticalCenter: parent.verticalCenter
                                        color: root.activeTab === modelData.id ? Theme.alpha(Theme.accent, 0.2) : "#12FFFFFF"
                                        Icon {
                                            anchors.centerIn: parent
                                            name: modelData.icon
                                            size: 16
                                            color: root.activeTab === modelData.id ? Theme.accent : "#89919D"
                                        }
                                    }

                                    Column {
                                        anchors.verticalCenter: parent.verticalCenter
                                        width: parent.width - 54
                                        spacing: 3
                                        Text {
                                            width: parent.width
                                            elide: Text.ElideRight
                                            text: modelData.label
                                            color: root.activeTab === modelData.id ? Theme.text : "#C2C7D0"
                                            font.family: Theme.font
                                            font.pixelSize: 11 * Theme.fontScale
                                            font.weight: root.activeTab === modelData.id ? Font.DemiBold : Font.Medium
                                            renderType: Text.NativeRendering
                                        }
                                        Text {
                                            width: parent.width
                                            elide: Text.ElideRight
                                            text: modelData.note
                                            color: "#78808B"
                                            font.family: Theme.font
                                            font.pixelSize: 9 * Theme.fontScale
                                            renderType: Text.NativeRendering
                                        }
                                    }
                                }

                                MouseArea {
                                    id: tabMouse
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: root.activeTab = modelData.id
                                }
                            }
                        }

                        Item { height: 22; width: 1 }

                        Rectangle {
                            width: sidebar.width - 28
                            height: 1
                            color: "#1FFFFFFF"
                        }

                        Row {
                            x: 10
                            spacing: 7
                            Icon { name: "check"; size: 13; color: "#65D6A5" }
                            Text {
                                text: "Saved automatically"
                                color: "#7F8995"
                                font.family: Theme.font
                                font.pixelSize: 9 * Theme.fontScale
                                renderType: Text.NativeRendering
                            }
                        }

                        Item { height: 16; width: 1 }
                    }
                }

                Rectangle {
                    width: parent.width - sidebar.width
                    height: parent.height
                    color: "#191B20"

                    Item {
                        anchors.fill: parent

                        Column {
                            id: pageHeading
                            x: 30
                            y: 25
                            spacing: 5
                            Text {
                                text: root.activeTab === "appearance" ? "Appearance"
                                    : root.activeTab === "modules" ? "Bar modules"
                                    : root.activeTab === "dock" ? "App dock"
                                    : root.activeTab === "typography" ? "Typography"
                                    : root.activeTab === "backup" ? "Backup and restore"
                                    : "Behavior"
                                color: Theme.text
                                font.family: Theme.font
                                font.pixelSize: 18 * Theme.fontScale
                                font.weight: Font.DemiBold
                                renderType: Text.NativeRendering
                                font.hintingPreference: Font.PreferDefaultHinting
                            }
                            Text {
                                text: root.activeTab === "appearance" ? "Tune the bar position, size and visual character."
                                    : root.activeTab === "modules" ? "Choose which controls and popup shortcuts live on the bar."
                                    : root.activeTab === "dock" ? "A launcher for your pinned apps that appears on empty workspaces."
                                    : root.activeTab === "typography" ? "Set the typeface and text scale used throughout the bar."
                                    : root.activeTab === "backup" ? "Keep a copy of the whole bar, so a fresh install can get everything back."
                                    : "Adjust how the bar responds to clicks and pointer movement."
                                color: Theme.textMuted
                                font.family: Theme.font
                                font.pixelSize: 10 * Theme.fontScale
                                renderType: Text.NativeRendering
                            }
                        }

                        Flickable {
                            id: pageFlick
                            x: 0
                            y: 106
                            width: parent.width
                            height: parent.height - 106
                            clip: true
                            contentWidth: width
                            contentHeight: pageLoader.height + 54
                            boundsBehavior: Flickable.StopAtBounds

                            Loader {
                                id: pageLoader
                                x: 30
                                y: 0
                                width: pageFlick.width - 60
                                height: item ? item.implicitHeight : 0
                                sourceComponent: root.activeTab === "appearance" ? appearancePage
                                    : root.activeTab === "modules" ? modulesPage
                                    : root.activeTab === "dock" ? dockPage
                                    : root.activeTab === "typography" ? typographyPage
                                    : root.activeTab === "backup" ? backupPage
                                    : behaviorPage
                            }
                        }
                    }
                }
            }
        }
    }

    // Shared controls keep spacing and interaction consistent across tabs.
    component SectionCard: Rectangle {
        id: section
        property string title: ""
        property string subtitle: ""
        default property alias content: sectionContent.data

        width: parent ? parent.width : 560
        implicitHeight: sectionLayout.implicitHeight + 28
        height: implicitHeight
        radius: 16
        color: "#20232A"
        border.width: 1
        border.color: "#1EFFFFFF"

        Column {
            id: sectionLayout
            x: 17
            y: 15
            width: parent.width - 34
            spacing: 12

            Column {
                width: parent.width
                spacing: 4
                Text {
                    text: section.title
                    color: Theme.text
                    font.family: Theme.font
                    font.pixelSize: 11 * Theme.fontScale
                    font.weight: Font.DemiBold
                    renderType: Text.NativeRendering
                }
                Text {
                    visible: section.subtitle !== ""
                    text: section.subtitle
                    color: Theme.textMuted
                    font.family: Theme.font
                    font.pixelSize: 9 * Theme.fontScale
                    wrapMode: Text.WordWrap
                    width: parent.width
                    renderType: Text.NativeRendering
                }
            }

            Column {
                id: sectionContent
                width: parent.width
                spacing: 8
            }
        }
    }

    component SwitchRow: Item {
        id: switchRow
        property string label: ""
        property string description: ""
        property bool checked: false
        signal toggled(bool value)

        width: parent ? parent.width : 500
        implicitHeight: description === "" ? 42 : 54
        height: implicitHeight

        Column {
            anchors.left: parent.left
            anchors.right: toggleSwitch.left
            anchors.rightMargin: 12
            anchors.verticalCenter: parent.verticalCenter
            spacing: 3
            Text {
                text: switchRow.label
                color: "#E7EAF0"
                font.family: Theme.font
                font.pixelSize: 10 * Theme.fontScale
                font.weight: Font.Medium
                renderType: Text.NativeRendering
                width: parent.width
                elide: Text.ElideRight
            }
            Text {
                visible: switchRow.description !== ""
                text: switchRow.description
                color: "#8E97A4"
                font.family: Theme.font
                font.pixelSize: 9 * Theme.fontScale
                renderType: Text.NativeRendering
                width: parent.width
                elide: Text.ElideRight
            }
        }

        Toggle {
            id: toggleSwitch
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            on: switchRow.checked
            onToggled: switchRow.toggled(value)
        }
    }

    component ChoiceRow: Item {
        id: choiceRow
        property string label: ""
        property string description: ""
        property var options: []
        property string value: ""
        signal selected(string value)

        width: parent ? parent.width : 500
        implicitHeight: Math.max(54, options.length > 3 ? 70 : 56)
        height: implicitHeight

        Column {
            anchors.left: parent.left
            anchors.right: choices.left
            anchors.rightMargin: 12
            anchors.verticalCenter: parent.verticalCenter
            spacing: 4
            Text {
                text: choiceRow.label
                color: "#E7EAF0"
                font.family: Theme.font
                font.pixelSize: 10 * Theme.fontScale
                font.weight: Font.Medium
                renderType: Text.NativeRendering
            }
            Text {
                visible: choiceRow.description !== ""
                text: choiceRow.description
                color: "#8E97A4"
                font.family: Theme.font
                font.pixelSize: 9 * Theme.fontScale
                renderType: Text.NativeRendering
                width: parent.width
                wrapMode: Text.WordWrap
            }
        }

        Row {
            id: choices
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            spacing: 5

            Repeater {
                model: choiceRow.options
                delegate: Rectangle {
                    required property var modelData
                    height: 31
                    width: Math.max(54, choiceText.implicitWidth + 20)
                    radius: 9
                    color: choiceRow.value === modelData.value ? Theme.alpha(Theme.accent, 0.2)
                        : choiceMouse.containsMouse ? "#25FFFFFF" : "#12FFFFFF"
                    border.width: choiceRow.value === modelData.value ? 1 : 0
                    border.color: Theme.alpha(Theme.accent, 0.45)

                    Text {
                        id: choiceText
                        anchors.centerIn: parent
                        text: modelData.label
                        color: choiceRow.value === modelData.value ? Theme.text : "#AEB6C2"
                        font.family: Theme.font
                        font.pixelSize: 9 * Theme.fontScale
                        font.weight: choiceRow.value === modelData.value ? Font.DemiBold : Font.Medium
                        renderType: Text.NativeRendering
                    }

                    MouseArea {
                        id: choiceMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: choiceRow.selected(modelData.value)
                    }
                }
            }
        }
    }

    component SliderRow: Item {
        id: sliderRow
        property string label: ""
        property string description: ""
        property real value: 0
        property real minimum: 0
        property real maximum: 100
        property string suffix: ""
        property bool percent: false
        signal changed(real value)

        width: parent ? parent.width : 500
        implicitHeight: 70
        height: implicitHeight
        readonly property real normalized: maximum > minimum
            ? Math.max(0, Math.min(1, (value - minimum) / (maximum - minimum))) : 0

        Column {
            anchors.left: parent.left
            anchors.right: parent.right
            spacing: 7

            Item {
                width: parent.width
                height: 15
                Text {
                    anchors.left: parent.left
                    text: sliderRow.label
                    color: "#E7EAF0"
                    font.family: Theme.font
                    font.pixelSize: 10 * Theme.fontScale
                    font.weight: Font.Medium
                    renderType: Text.NativeRendering
                }
                Text {
                    anchors.right: parent.right
                    text: sliderRow.percent ? Math.round(sliderRow.value * 100) + "%"
                        : Math.round(sliderRow.value) + sliderRow.suffix
                    color: Theme.accent
                    font.family: Theme.font
                    font.pixelSize: 10 * Theme.fontScale
                    font.weight: Font.DemiBold
                    renderType: Text.NativeRendering
                }
            }
            Text {
                visible: sliderRow.description !== ""
                text: sliderRow.description
                color: "#8E97A4"
                font.family: Theme.font
                font.pixelSize: 9 * Theme.fontScale
                renderType: Text.NativeRendering
            }

            Rectangle {
                id: sliderTrack
                width: parent.width
                height: 6
                radius: 3
                color: "#3AFFFFFF"

                Rectangle {
                    width: sliderTrack.width * sliderRow.normalized
                    height: parent.height
                    radius: 3
                    color: Theme.accent
                }
                Rectangle {
                    width: 15
                    height: 15
                    radius: 8
                    y: (parent.height - height) / 2
                    x: Math.max(0, Math.min(parent.width - width,
                        sliderTrack.width * sliderRow.normalized - width / 2))
                    color: "#F4F6FA"
                    border.width: 2
                    border.color: Theme.accent
                }

                MouseArea {
                    anchors.fill: parent
                    anchors.margins: -8
                    cursorShape: Qt.PointingHandCursor
                    function updateValue(px) {
                        const t = Math.max(0, Math.min(1, px / sliderTrack.width))
                        const next = sliderRow.minimum + t * (sliderRow.maximum - sliderRow.minimum)
                        sliderRow.changed(next)
                    }
                    onPressed: mouse => updateValue(mouse.x - 8)
                    onPositionChanged: mouse => { if (pressed) updateValue(mouse.x - 8) }
                }
            }
        }
    }

    // A row of colour swatches plus a field for any "#RRGGBB" value.
    component SwatchRow: Item {
        id: swatchRow
        property string label: ""
        property string description: ""
        // [{ name, value }]
        property var colors: []
        property string value: ""
        signal picked(string value)

        width: parent ? parent.width : 500
        implicitHeight: swatchColumn.implicitHeight
        height: implicitHeight

        Column {
            id: swatchColumn
            width: parent.width
            spacing: 8

            Text {
                text: swatchRow.label
                color: "#E7EAF0"
                font.family: Theme.font
                font.pixelSize: 10 * Theme.fontScale
                font.weight: Font.Medium
                renderType: Text.NativeRendering
            }
            Text {
                visible: swatchRow.description !== ""
                text: swatchRow.description
                color: "#8E97A4"
                font.family: Theme.font
                font.pixelSize: 9 * Theme.fontScale
                width: parent.width
                wrapMode: Text.WordWrap
                renderType: Text.NativeRendering
            }

            Flow {
                width: parent.width
                spacing: 9

                Repeater {
                    model: swatchRow.colors
                    delegate: Rectangle {
                        id: swatch
                        required property var modelData
                        readonly property bool picked:
                            String(swatchRow.value).toLowerCase() === String(modelData.value).toLowerCase()
                        width: 30
                        height: 30
                        radius: 15
                        color: modelData.value
                        border.width: picked ? 2 : 1
                        border.color: picked ? Theme.accent : "#44FFFFFF"
                        antialiasing: true
                        scale: swatchMouse.containsMouse ? 1.1 : 1
                        Behavior on scale { NumberAnimation { duration: 110; easing.type: Easing.OutCubic } }

                        MouseArea {
                            id: swatchMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: swatchRow.picked(swatch.modelData.value)
                        }
                    }
                }

                Rectangle {
                    width: 108
                    height: 30
                    radius: 10
                    color: "#15181D"
                    border.width: 1
                    border.color: hexInput.activeFocus ? Theme.alpha(Theme.accent, 0.8) : "#22FFFFFF"

                    TextInput {
                        id: hexInput
                        anchors.fill: parent
                        anchors.leftMargin: 11
                        anchors.rightMargin: 8
                        verticalAlignment: TextInput.AlignVCenter
                        text: swatchRow.value
                        color: Theme.text
                        selectionColor: Theme.accent
                        selectedTextColor: Theme.text
                        font.family: Theme.font
                        font.pixelSize: 10 * Theme.fontScale
                        maximumLength: 7
                        selectByMouse: true
                        clip: true
                        renderType: TextInput.NativeRendering
                        // A value is only applied once it is a whole colour;
                        // anything else is put back when the field is left.
                        onTextEdited: swatchRow.picked(text)
                        onActiveFocusChanged: if (!activeFocus) text = swatchRow.value
                    }
                }
            }
        }

        Connections {
            target: swatchRow
            function onValueChanged() {
                if (!hexInput.activeFocus)
                    hexInput.text = swatchRow.value
            }
        }
    }

    // APPEARANCE ---------------------------------------------------------------
    Component {
        id: appearancePage
        Column {
            width: pageLoader.width
            spacing: 14

            SectionCard {
                title: "Bar placement"
                subtitle: "Move the bar between screen edges. Popups automatically open away from the dock."
                ChoiceRow {
                    label: "Position"
                    description: "Choose where the bar lives."
                    options: [{ label: "Top", value: "top" }, { label: "Bottom", value: "bottom" }]
                    value: BarState.bottomDocked ? "bottom" : "top"
                    onSelected: value => BarState.setBottomDocked(value === "bottom")
                }
            }

            SectionCard {
                title: "Bar dimensions"
                subtitle: "Adjust the height and breathing room of the bar."
                ChoiceRow {
                    label: "Size"
                    options: [
                        { label: "Compact", value: "compact" },
                        { label: "Standard", value: "standard" },
                        { label: "Large", value: "large" }
                    ]
                    value: BarState.barSize
                    onSelected: value => BarState.barSize = value
                }
            }

            SectionCard {
                title: "Surface and accent"
                subtitle: "A subtle surface helps the controls stand out from the desktop."
                SliderRow {
                    label: "Background opacity"
                    description: "0% is fully transparent; higher values add a darker glass surface."
                    minimum: 0
                    maximum: 0.82
                    value: BarState.backgroundOpacity
                    percent: true
                    onChanged: value => BarState.backgroundOpacity = Math.round(value * 100) / 100
                }
                ChoiceRow {
                    label: "Accent color"
                    options: [
                        { label: "Blue", value: "blue" },
                        { label: "Violet", value: "violet" },
                        { label: "Mint", value: "mint" },
                        { label: "Rose", value: "rose" }
                    ]
                    value: BarState.accentPreset
                    onSelected: value => BarState.accentPreset = value
                }
            }
        }
    }

    // MODULES ------------------------------------------------------------------
    Component {
        id: modulesPage
        Column {
            width: pageLoader.width
            spacing: 14

            SectionCard {
                title: "Workspace and time"
                subtitle: "Core bar elements and the calendar / world-clock entry points."
                SwitchRow { label: "Workspaces"; description: "Virtual desktop indicators and switching."; checked: BarState.showWorkspaces; onToggled: value => BarState.showWorkspaces = value }
                SwitchRow { label: "Weather"; description: "Current conditions and forecast popup."; checked: BarState.showWeather; onToggled: value => BarState.showWeather = value }
                SwitchRow { label: "Clock and calendar"; description: "Date, time and world-clock popups."; checked: BarState.showClock; onToggled: value => BarState.showClock = value }
            }

            SectionCard {
                title: "Desktop"
                subtitle: "Shown on the desktop itself rather than on the bar."
                SwitchRow {
                    label: "App dock"
                    description: "Pinned apps, shown only on workspaces with no open windows. More options in the Dock tab."
                    checked: DockData.enabled
                    onToggled: value => DockData.enabled = value
                }
            }

            SectionCard {
                title: "Personal modules"
                subtitle: "The fold-out group contains reminders, notes, feeds and notification controls."
                SwitchRow { label: "Tools cluster"; description: "Master switch for the fold-out group."; checked: BarState.showTools; onToggled: value => BarState.showTools = value }
                SwitchRow { label: "Media player"; description: "Now playing, playback controls and equalizer."; checked: BarState.showMedia; onToggled: value => BarState.showMedia = value }
                SwitchRow { label: "Scheduler"; description: "Schedule timeline, projects and alerts."; checked: BarState.showScheduler; onToggled: value => BarState.showScheduler = value }
            }

            SectionCard {
                title: "Tools shortcuts"
                subtitle: "Show or hide individual icons inside the fold-out tools group."
                SwitchRow { label: "Reminders"; description: "Reminder list and timer popup."; checked: BarState.showReminder; onToggled: value => BarState.showReminder = value }
                SwitchRow { label: "Notes"; description: "Quick notes popup."; checked: BarState.showNotes; onToggled: value => BarState.showNotes = value }
                SwitchRow { label: "Feeds"; description: "RSS reader and unread feed badge."; checked: BarState.showFeeds; onToggled: value => BarState.showFeeds = value }
                SwitchRow { label: "Notifications"; description: "Notification controls and do-not-disturb toggle."; checked: BarState.showNotifications; onToggled: value => BarState.showNotifications = value }
            }

            SectionCard {
                title: "System modules"
                subtitle: "Hide individual system controls without disabling their background services."
                SwitchRow { label: "Network"; description: "Network status and connection controls."; checked: BarState.showNetwork; onToggled: value => BarState.showNetwork = value }
                SwitchRow { label: "VPN"; description: "VPN profile and connection status."; checked: BarState.showVpn; onToggled: value => BarState.showVpn = value }
                SwitchRow { label: "System monitor"; description: "CPU, memory and temperature details."; checked: BarState.showSystem; onToggled: value => BarState.showSystem = value }
                SwitchRow { label: "Bluetooth"; description: "Bluetooth device and adapter controls."; checked: BarState.showBluetooth; onToggled: value => BarState.showBluetooth = value }
                SwitchRow { label: "Displays"; description: "Monitor brightness and night-light controls."; checked: BarState.showMonitor; onToggled: value => BarState.showMonitor = value }
                SwitchRow { label: "System tray"; description: "Application status icons and overflow drawer."; checked: BarState.showTray; onToggled: value => BarState.showTray = value }
                SwitchRow { label: "Power menu"; description: "Lock, suspend, reboot and shutdown actions."; checked: BarState.showPower; onToggled: value => BarState.showPower = value }
            }
        }
    }

    // DOCK ---------------------------------------------------------------------
    Component {
        id: dockPage
        Column {
            width: pageLoader.width
            spacing: 14

            SectionCard {
                title: "Dock"
                subtitle: "The dock appears only on a workspace with no open windows, and slides away when an app opens."
                SwitchRow {
                    label: "Show dock on empty workspaces"
                    description: "Turn off to hide the dock everywhere."
                    checked: DockData.enabled
                    onToggled: value => DockData.enabled = value
                }
                ChoiceRow {
                    label: "Position"
                    description: "Which screen edge the dock uses."
                    options: [{ label: "Top", value: "top" }, { label: "Bottom", value: "bottom" }]
                    value: DockData.position
                    onSelected: value => DockData.position = value
                }
            }

            SectionCard {
                title: "Background"
                subtitle: "The card behind the icons."
                SwitchRow {
                    label: "Show dock background"
                    description: "Turn off to let the icons float on the desktop. Its shadow goes with it."
                    checked: DockData.showBackground
                    onToggled: value => DockData.showBackground = value
                }
                SwatchRow {
                    enabled: DockData.showBackground
                    opacity: DockData.showBackground ? 1 : 0.4
                    label: "Background color"
                    description: "Pick a color or type any hex value such as #1B2A3A."
                    value: DockData.backgroundColor
                    colors: [
                        { name: "Graphite", value: "#191A1F" },
                        { name: "Midnight", value: "#0F1B2D" },
                        { name: "Slate", value: "#2B3340" },
                        { name: "Forest", value: "#12301F" },
                        { name: "Wine", value: "#3A1620" },
                        { name: "Violet", value: "#2A1B4A" },
                        { name: "Snow", value: "#F2F2F5" }
                    ]
                    onPicked: value => DockData.setBackgroundColor(value)
                }
                SliderRow {
                    enabled: DockData.showBackground
                    opacity: DockData.showBackground ? 1 : 0.4
                    label: "Background opacity"
                    description: "Lower values show more of the desktop through the dock."
                    minimum: 0.2
                    maximum: 1
                    percent: true
                    value: DockData.backgroundOpacity
                    onChanged: value => DockData.backgroundOpacity = Math.round(value * 100) / 100
                }
            }

            SectionCard {
                title: "Icons"
                subtitle: "Size and behavior of the app icons."
                ChoiceRow {
                    label: "Icon size"
                    options: [
                        { label: "Small", value: "44" },
                        { label: "Medium", value: "56" },
                        { label: "Large", value: "68" }
                    ]
                    value: String(DockData.iconSize)
                    onSelected: value => DockData.iconSize = Number(value)
                }
                SwitchRow {
                    label: "Magnify on hover"
                    description: "Icons grow towards the pointer."
                    checked: DockData.magnify
                    onToggled: value => DockData.magnify = value
                }
            }

            SectionCard {
                title: "Pinned apps"
                subtitle: (DockData.slots.length === 1 ? "1 app is pinned. "
                    : DockData.slots.length + " apps are pinned. ")
                    + "Right-click an icon on the dock to move or unpin it. The + tile on the dock only shows while you have double-clicked the bar."
                Rectangle {
                    width: parent.width
                    height: 42
                    radius: 11
                    color: pinMouse.containsMouse ? Theme.alpha(Theme.accent, 0.3) : Theme.alpha(Theme.accent, 0.18)
                    border.width: 1
                    border.color: Theme.alpha(Theme.accent, 0.45)
                    Behavior on color { ColorAnimation { duration: 110 } }
                    Row {
                        anchors.centerIn: parent
                        spacing: 9
                        Icon { name: "plus"; size: 15; color: Theme.text }
                        Text {
                            text: "Add or remove apps"
                            color: Theme.text
                            font.family: Theme.font
                            font.pixelSize: 10 * Theme.fontScale
                            font.weight: Font.DemiBold
                            renderType: Text.NativeRendering
                        }
                    }
                    MouseArea {
                        id: pinMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            const screenName = root.targetScreen ? root.targetScreen.name : ""
                            root.dismiss()
                            DockData.openPicker(screenName)
                        }
                    }
                }
            }
        }
    }

    // TYPOGRAPHY ---------------------------------------------------------------
    Component {
        id: typographyPage
        Column {
            width: pageLoader.width
            spacing: 14

            SectionCard {
                title: "Typeface"
                subtitle: "The font family is shared by bar labels and text across popup cards."
                ChoiceRow {
                    label: "Font family"
                    description: "Choose an installed typeface. If it is unavailable, Qt will use its fallback."
                    options: [
                        { label: "JetBrains Mono", value: "JetBrainsMono Nerd Font" },
                        { label: "Inter", value: "Inter" },
                        { label: "Noto Sans", value: "Noto Sans" }
                    ]
                    value: BarState.fontFamily
                    onSelected: value => BarState.fontFamily = value
                }
            }

            SectionCard {
                title: "Text scale"
                subtitle: "Scales text throughout the bar and its popup cards together."
                SliderRow {
                    label: "Base font size"
                    minimum: 10
                    maximum: 18
                    value: BarState.fontSize
                    suffix: " px"
                    onChanged: value => BarState.fontSize = Math.round(value)
                }
                Rectangle {
                    width: parent.width
                    height: 68
                    radius: 12
                    color: "#15181D"
                    border.width: 1
                    border.color: "#18FFFFFF"
                    Column {
                        anchors.centerIn: parent
                        spacing: 4
                        Text {
                            text: "Preview · 12:45  ·  23°  ·  CPU 8%"
                            color: Theme.text
                            font.family: Theme.font
                            font.pixelSize: Theme.fontSize
                            font.weight: Font.Medium
                            renderType: Text.NativeRendering
                            font.hintingPreference: Font.PreferDefaultHinting
                        }
                        Text {
                            text: "A little more clarity, at the size you prefer."
                            color: Theme.textMuted
                            font.family: Theme.font
                            font.pixelSize: Math.max(9, Theme.fontSize - 3)
                            renderType: Text.NativeRendering
                        }
                    }
                }
            }
        }
    }

    // BEHAVIOR -----------------------------------------------------------------
    Component {
        id: behaviorPage
        Column {
            width: pageLoader.width
            spacing: 14

            SectionCard {
                title: "Settings shortcut"
                subtitle: "Double-click an empty area of the bar to reveal a small settings button."
                SwitchRow {
                    label: "Enable double-click shortcut"
                    description: "The gear button appears at the end of the bar, and the dock shows its + tile for adding apps. Double-click again to hide both."
                    checked: BarState.doubleClickSettingsEnabled
                    onToggled: value => BarState.doubleClickSettingsEnabled = value
                }
            }

            SectionCard {
                title: "Popup interaction"
                subtitle: "Control how long a popup stays open while moving between the bar and its card."
                ChoiceRow {
                    label: "Close delay"
                    description: "A longer delay makes it easier to move the pointer between controls."
                    options: [
                        { label: "300 ms", value: "300" },
                        { label: "500 ms", value: "500" },
                        { label: "800 ms", value: "800" }
                    ]
                    value: String(BarState.popupCloseDelay)
                    onSelected: value => BarState.popupCloseDelay = Number(value)
                }
            }

            SectionCard {
                title: "Restore defaults"
                subtitle: "Reset bar appearance, module visibility, dock options and interaction preferences. Your notes, schedules, pinned dock apps and other app data are not affected. To save all of that, use the Backup tab."
                Rectangle {
                    width: parent.width
                    height: 42
                    radius: 11
                    color: resetMouse.containsMouse ? "#3D4530" : "#2A3026"
                    border.width: 1
                    border.color: "#4A6040"
                    Row {
                        anchors.centerIn: parent
                        spacing: 9
                        Icon { name: "retry"; size: 15; color: "#B8D69B" }
                        Text {
                            text: "Restore bar defaults"
                            color: "#D3E5C0"
                            font.family: Theme.font
                            font.pixelSize: 10 * Theme.fontScale
                            font.weight: Font.DemiBold
                            renderType: Text.NativeRendering
                        }
                    }
                    MouseArea {
                        id: resetMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            BarState.resetPreferences()
                            DockData.reset()
                        }
                    }
                }
            }
        }
    }

    // BACKUP -------------------------------------------------------------------
    Component {
        id: backupPage
        Column {
            id: backupColumn
            width: pageLoader.width
            spacing: 14

            Component.onCompleted: BackupData.refresh()
            Component.onDestruction: root.backupEditing = ""

            readonly property color okColor: "#4cb782"

            SectionCard {
                title: "Full backup"
                subtitle: "One file with everything: bar and dock settings, pinned apps, notes, reminders, feeds, VPN profiles, network usage, monitor layouts, and your Scheduler projects, tasks and schedule."

                Row {
                    spacing: 6
                    SchedulerPill {
                        text: "Back up now"
                        icon: "download"
                        primary: true
                        busy: BackupData.busy
                        enabled: !BackupData.busy && !BackupData.reloading
                        onClicked: {
                            root.backupEditing = ""
                            BackupData.backupNow()
                        }
                    }
                    SchedulerPill {
                        text: "Restore from file…"
                        icon: "folder"
                        enabled: !BackupData.busy && !BackupData.reloading && root.backupEditing !== "restore"
                        onClicked: {
                            root.backupEditing = "restore"
                            BackupData.message = ""
                            restoreEditor.open("")
                        }
                    }
                }

                SchedulerPathEditor {
                    id: restoreEditor
                    visible: root.backupEditing === "restore"
                    applyLabel: "Restore"
                    browseKind: "file"
                    placeholder: "/path/to/bar-backup.json"
                    confirmApply: true
                    busy: BackupData.busy
                    onApplied: path => {
                        root.backupEditing = ""
                        BackupData.restore(path)
                    }
                    onCancelled: root.backupEditing = ""
                }

                Text {
                    visible: BackupData.message !== ""
                    width: parent.width
                    text: BackupData.message
                    color: BackupData.messageOk ? backupColumn.okColor : Theme.critical
                    font.family: Theme.font
                    font.pixelSize: 10 * Theme.fontScale
                    wrapMode: Text.WordWrap
                    renderType: Text.NativeRendering
                }

                Text {
                    width: parent.width
                    text: "The file is readable by you only, because it includes your VPN secrets. Keep it somewhere safe."
                    color: Theme.alpha(Theme.textMuted, 0.85)
                    font.family: Theme.font
                    font.pixelSize: 9 * Theme.fontScale
                    wrapMode: Text.WordWrap
                    renderType: Text.NativeRendering
                }
            }

            SectionCard {
                title: "Reinstalling?"
                subtitle: "Install the bar, open its settings (double-click the bar, then the gear), go to Backup, choose Restore from file and pick your backup. The bar reloads with every setting, pinned app, note, reminder, feed, VPN profile and Scheduler project back in place. Before restoring, what is on the machine is saved as a pre-restore file, so a restore can be undone."
            }

            SectionCard {
                title: "Backup folder"
                subtitle: "Where new backups are saved."

                Rectangle {
                    width: parent.width
                    height: 30
                    radius: 9
                    color: Theme.alpha(Theme.text, 0.05)
                    Text {
                        anchors { fill: parent; leftMargin: 10; rightMargin: 10 }
                        verticalAlignment: Text.AlignVCenter
                        text: BackupData.dir !== "" ? BackupData.dir : "…"
                        color: Theme.text
                        font.family: Theme.font
                        font.pixelSize: 10 * Theme.fontScale
                        elide: Text.ElideMiddle
                        renderType: Text.NativeRendering
                    }
                }

                Row {
                    visible: root.backupEditing !== "folder"
                    spacing: 6
                    SchedulerPill {
                        text: "Change…"
                        icon: "folder"
                        enabled: !BackupData.busy
                        onClicked: {
                            root.backupEditing = "folder"
                            folderEditor.open(BackupData.dir)
                        }
                    }
                    SchedulerPill {
                        visible: BarState.backupDir !== ""
                        text: "Use default"
                        enabled: !BackupData.busy
                        onClicked: BarState.backupDir = ""
                    }
                }

                SchedulerPathEditor {
                    id: folderEditor
                    visible: root.backupEditing === "folder"
                    applyLabel: "Use this folder"
                    onApplied: path => {
                        BarState.backupDir = path
                        root.backupEditing = ""
                    }
                    onCancelled: root.backupEditing = ""
                }
            }

            SectionCard {
                title: BackupData.backups.length > 0 ? "Recent backups" : "No backups in this folder yet"
                subtitle: BackupData.backups.length > 0
                    ? "Restoring replaces the bar's current settings and data with the ones in the file."
                    : "Use Back up now, or restore a file from somewhere else with Restore from file."

                Repeater {
                    model: BackupData.backups.slice(0, 6)
                    delegate: Rectangle {
                        id: backupRow
                        required property var modelData
                        width: parent.width
                        height: 46
                        radius: 11
                        color: Theme.alpha(Theme.text, 0.05)

                        Column {
                            anchors { left: parent.left; leftMargin: 12; right: restorePill.left
                                      rightMargin: 8; verticalCenter: parent.verticalCenter }
                            spacing: 2
                            Text {
                                width: parent.width
                                text: BackupData.whenText(backupRow.modelData.createdAtMs)
                                    + (backupRow.modelData.auto ? "  ·  before a restore" : "")
                                color: Theme.text
                                font.family: Theme.font
                                font.pixelSize: 10 * Theme.fontScale
                                font.weight: Font.Medium
                                elide: Text.ElideRight
                                renderType: Text.NativeRendering
                            }
                            Text {
                                width: parent.width
                                text: BackupData.describe(backupRow.modelData.summary)
                                color: Theme.textMuted
                                font.family: Theme.font
                                font.pixelSize: 9 * Theme.fontScale
                                elide: Text.ElideRight
                                renderType: Text.NativeRendering
                            }
                        }

                        SchedulerPill {
                            id: restorePill
                            anchors { right: parent.right; rightMargin: 8; verticalCenter: parent.verticalCenter }
                            text: "Restore"
                            confirm: true
                            confirmLabel: "Restore now?"
                            enabled: !BackupData.busy && !BackupData.reloading
                            onClicked: BackupData.restore(backupRow.modelData.path)
                        }
                    }
                }
            }
        }
    }
}
