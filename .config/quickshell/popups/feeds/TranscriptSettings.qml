import QtQuick
import "../../common"

// The settings inside the transcript window: a live preview, then four tabs.
// Changes apply at once. Every part has a fixed place, so nothing jumps when
// the language list arrives or a switch reveals more options.
Item {
    id: root

    readonly property var style: TranscriptStyle.values
    property string tab: "text"
    readonly property var tabs: [
        { id: "text", label: "Text" },
        { id: "look", label: "Background" },
        { id: "window", label: "Window" },
        { id: "words", label: "Dictionary" }
    ]
    readonly property int tabIndex: Math.max(0, tabs.findIndex(t => t.id === tab))

    // "" stands for the shell's own font.
    readonly property var fonts: [""].concat(Qt.fontFamilies())
    readonly property int fontIndex: Math.max(0, fonts.indexOf(style.font))

    function stepFont(by) {
        const next = Math.max(0, Math.min(fonts.length - 1, fontIndex + by))
        if (next !== fontIndex)
            TranscriptStyle.set("font", fonts[next])
    }

    readonly property bool dictOn: TranscriptStyle.values.dictEnabled
    // Fetched as soon as settings open, so it is usually ready before the
    // Dictionary tab is picked.
    function loadList() {
        if (visible && dictOn)
            DictionaryData.refresh()
    }
    onVisibleChanged: loadList()
    onDictOnChanged: loadList()

    // ---- building blocks -----------------------------------------------------

    // One tab's content. Pages sit side by side and glide past each other.
    component Page: Flickable {
        id: page

        property int at: 0
        default property alias content: stack.data

        width: pages.width
        height: pages.height
        x: (at - root.tabIndex) * 28
        opacity: at === root.tabIndex ? 1 : 0
        visible: opacity > 0.01
        enabled: at === root.tabIndex
        clip: true
        contentHeight: stack.height
        boundsBehavior: Flickable.StopAtBounds

        Behavior on x { NumberAnimation { duration: 260; easing.type: Easing.OutCubic } }
        Behavior on opacity { NumberAnimation { duration: 200 } }

        Column {
            id: stack
            width: page.width
            spacing: 8
        }
    }

    // Related options on one soft surface.
    component Group: Rectangle {
        default property alias content: inside.data

        width: parent.width
        height: inside.height + 16
        radius: 12
        color: "#0FFFFFFF"
        border.width: 1
        border.color: "#14FFFFFF"

        Column {
            id: inside
            x: 12
            y: 8
            width: parent.width - 24
            spacing: 4
        }
    }

    // Opens and closes by growing, so what is below slides instead of jumping.
    component Reveal: Item {
        id: reveal

        property bool open: false
        default property alias content: hidden.data

        width: parent.width
        height: open ? hidden.height : 0
        opacity: open ? 1 : 0
        visible: height > 0.5
        clip: true

        Behavior on height { NumberAnimation { duration: 240; easing.type: Easing.OutCubic } }
        Behavior on opacity { NumberAnimation { duration: 200 } }

        Column {
            id: hidden
            width: parent.width
            spacing: 4
        }
    }

    component Label: Text {
        anchors.verticalCenter: parent.verticalCenter
        color: Theme.text
        font.family: Theme.font
        font.pixelSize: 11 * Theme.fontScale
    }

    component Switch: Item {
        id: option

        property string label: ""
        property string key: ""

        width: parent.width
        height: 30

        Label { text: option.label }

        Toggle {
            anchors { right: parent.right; verticalCenter: parent.verticalCenter }
            on: TranscriptStyle.values[option.key]
            onToggled: value => TranscriptStyle.set(option.key, value)
        }
    }

    component Slide: Item {
        id: slide

        property string label: ""
        property string key: ""
        property real from: 0
        property real to: 1
        property var show: value => Math.round(value)
        // Window size waits for release, so the slider does not move under
        // the pointer while it is being dragged.
        property bool live: true

        width: parent.width
        height: 30

        Label { width: 86; text: slide.label; elide: Text.ElideRight }

        SeekBar {
            id: bar

            anchors {
                left: parent.left
                leftMargin: 92
                right: parent.right
                rightMargin: 46
                verticalCenter: parent.verticalCenter
            }
            maximum: slide.to - slide.from
            value: TranscriptStyle.values[slide.key] - slide.from
            onSeeked: v => TranscriptStyle.set(slide.key, slide.from + v)
            onMoved: v => {
                if (slide.live)
                    TranscriptStyle.set(slide.key, slide.from + v)
            }
        }

        Label {
            anchors.right: parent.right
            text: slide.show(slide.from + bar.shown)
            color: Theme.textMuted
            font.pixelSize: 10 * Theme.fontScale
        }
    }

    component Swatches: Item {
        id: swatches

        property string label: ""
        property string key: ""
        property var colors: []

        width: parent.width
        height: 30

        Label { text: swatches.label }

        Row {
            anchors { right: parent.right; verticalCenter: parent.verticalCenter }
            spacing: 6

            Repeater {
                model: swatches.colors

                // The ring around the chosen colour fades and settles in.
                Item {
                    id: swatch

                    required property string modelData
                    readonly property bool chosen: TranscriptStyle.values[swatches.key] === modelData

                    width: 24
                    height: 24

                    Rectangle {
                        anchors.fill: parent
                        radius: 12
                        color: "transparent"
                        border.width: 2
                        border.color: Theme.accent
                        opacity: swatch.chosen ? 1 : 0
                        scale: swatch.chosen ? 1 : 0.7

                        Behavior on opacity { NumberAnimation { duration: 160 } }
                        Behavior on scale { NumberAnimation { duration: 200; easing.type: Easing.OutCubic } }
                    }

                    Rectangle {
                        anchors.centerIn: parent
                        width: 16
                        height: 16
                        radius: 8
                        color: swatch.modelData
                        border.width: 1
                        border.color: "#55FFFFFF"
                    }

                    MouseArea {
                        anchors.fill: parent
                        cursorShape: Qt.PointingHandCursor
                        onClicked: TranscriptStyle.set(swatches.key, swatch.modelData)
                    }
                }
            }
        }
    }

    // ---- preview -------------------------------------------------------------

    // The chosen look on a sample line: two words spoken, the rest to come.
    Rectangle {
        id: preview

        width: parent.width
        height: 58
        radius: Math.min(root.style.radius, 20)
        clip: true
        color: root.style.background
        border.width: 1
        border.color: "#26FFFFFF"

        Behavior on color { ColorAnimation { duration: 200 } }

        Rectangle {
            anchors.fill: parent
            radius: parent.radius
            opacity: !root.style.blur && root.style.gradientOn ? 1 : 0
            visible: opacity > 0.01
            gradient: Gradient {
                orientation: root.style.gradientSide ? Gradient.Horizontal : Gradient.Vertical
                GradientStop { position: 0; color: root.style.gradientFrom }
                GradientStop { position: 1; color: root.style.gradientTo }
            }

            Behavior on opacity { NumberAnimation { duration: 200 } }
        }

        Row {
            anchors.centerIn: parent
            spacing: root.style.textSize * 0.3

            Repeater {
                model: ["Words", "light", "as", "spoken"]

                Text {
                    required property string modelData
                    required property int index

                    text: modelData
                    color: root.style.textColor
                    opacity: index < 2 ? 1 : 0.38
                    font.family: root.style.font || Theme.font
                    font.pixelSize: root.style.textSize * Theme.fontScale
                }
            }
        }
    }

    Segmented {
        id: tabBar

        anchors { top: preview.bottom; topMargin: 8; left: parent.left; right: parent.right }
        model: root.tabs
        current: root.tab
        slideDuration: 260
        onPicked: id => root.tab = id
    }

    Item {
        id: pages

        anchors {
            top: tabBar.bottom
            topMargin: 8
            left: parent.left
            right: parent.right
            bottom: parent.bottom
        }
        clip: true

        // ---- text ------------------------------------------------------------
        Page {
            at: 0

            // Roll the wheel over the list to try fonts. The highlighted one
            // is in use. Rolling quickly jumps several at a time.
            Rectangle {
                id: fontBox

                width: parent.width
                height: 4 * 26 + 8
                radius: 12
                color: "#0FFFFFFF"
                border.width: 1
                border.color: fontWheel.containsMouse ? Theme.accent : "#14FFFFFF"

                Behavior on border.color { ColorAnimation { duration: 140 } }

                ListView {
                    id: fontList

                    anchors { fill: parent; margins: 4 }
                    clip: true
                    interactive: false
                    model: root.fonts
                    currentIndex: root.fontIndex
                    highlightRangeMode: ListView.ApplyRange
                    preferredHighlightBegin: (height - 26) / 2
                    preferredHighlightEnd: preferredHighlightBegin + 26
                    highlightMoveDuration: 90
                    highlightMoveVelocity: -1
                    highlight: Rectangle { radius: 8; color: "#330A84FF" }

                    delegate: Item {
                        id: fontRow

                        required property string modelData
                        required property int index

                        width: ListView.view.width
                        height: 26

                        Text {
                            anchors {
                                left: parent.left
                                leftMargin: 8
                                right: sample.left
                                rightMargin: 8
                                verticalCenter: parent.verticalCenter
                            }
                            text: fontRow.modelData || "Default font"
                            elide: Text.ElideRight
                            color: fontRow.index === root.fontIndex ? Theme.accent : Theme.text
                            font.family: Theme.font
                            font.pixelSize: 10.5 * Theme.fontScale
                        }

                        // A sample, so symbol fonts never hide their own name.
                        Text {
                            id: sample

                            anchors {
                                right: parent.right
                                rightMargin: 8
                                verticalCenter: parent.verticalCenter
                            }
                            text: "Aa"
                            color: Theme.textMuted
                            font.family: fontRow.modelData || Theme.font
                            font.pixelSize: 12 * Theme.fontScale
                        }

                        MouseArea {
                            anchors.fill: parent
                            cursorShape: Qt.PointingHandCursor
                            onClicked: TranscriptStyle.set("font", fontRow.modelData)
                        }
                    }
                }

                // Takes the wheel, so the page stays where it is.
                MouseArea {
                    id: fontWheel

                    property real remainder: 0
                    property real last: 0
                    property int speed: 1

                    anchors.fill: parent
                    acceptedButtons: Qt.NoButton
                    hoverEnabled: true
                    onWheel: wheel => {
                        wheel.accepted = true
                        remainder += wheel.angleDelta.y !== 0 ? wheel.angleDelta.y : wheel.pixelDelta.y * 8
                        const notches = Math.trunc(remainder / 120)
                        if (notches === 0)
                            return
                        remainder -= notches * 120
                        const now = Date.now()
                        speed = now - last < 90 ? Math.min(8, speed + 1) : 1
                        last = now
                        // Wheel down moves down the list.
                        root.stepFont(-notches * speed)
                    }
                }
            }

            Group {
                Slide { label: "Size"; key: "textSize"; from: 11; to: 32 }
                Slide { label: "Line spacing"; key: "leading"; from: 1; to: 2; show: v => v.toFixed(2) }
                Slide {
                    label: "Other lines"
                    key: "others"
                    from: 0.15
                    to: 0.9
                    show: v => Math.round(v * 100) + "%"
                }
                Swatches {
                    label: "Colour"
                    key: "textColor"
                    colors: ["#F5F5F7", "#FFE9B0", "#BDE8D0", "#BFDCFF", "#1C1C1E"]
                }
            }
        }

        // ---- background ------------------------------------------------------
        Page {
            at: 1

            Group {
                Switch { label: "Blur behind"; key: "blur" }

                Reveal {
                    open: !root.style.blur

                    Switch { label: "Gradient"; key: "gradientOn" }
                }

                Reveal {
                    open: !root.style.blur && root.style.gradientOn

                    Flow {
                        width: parent.width
                        spacing: 6

                        Repeater {
                            model: [["#1D2B64", "#6B2D5C"], ["#0F2027", "#2C5364"],
                                ["#134E4A", "#0F172A"], ["#42275A", "#734B6D"],
                                ["#7C2D12", "#1E1B4B"], ["#000000", "#434343"],
                                ["#0B3D2E", "#1F6F50"], ["#3A1C71", "#B0475C"]]

                            Rectangle {
                                required property var modelData

                                width: (parent.width - 18) / 4
                                height: 24
                                radius: 8
                                border.width: 1
                                border.color: root.style.gradientFrom === modelData[0]
                                    && root.style.gradientTo === modelData[1] ? Theme.accent : "#33FFFFFF"
                                gradient: Gradient {
                                    orientation: Gradient.Horizontal
                                    GradientStop { position: 0; color: modelData[0] }
                                    GradientStop { position: 1; color: modelData[1] }
                                }

                                MouseArea {
                                    anchors.fill: parent
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: {
                                        TranscriptStyle.set("gradientFrom", parent.modelData[0])
                                        TranscriptStyle.set("gradientTo", parent.modelData[1])
                                    }
                                }
                            }
                        }
                    }

                    Swatches {
                        label: "Start"
                        key: "gradientFrom"
                        colors: ["#1D2B64", "#0F766E", "#6D28D9", "#9F1239", "#B45309", "#000000"]
                    }
                    Swatches {
                        label: "End"
                        key: "gradientTo"
                        colors: ["#6B2D5C", "#0F172A", "#1D4ED8", "#BE185D", "#166534", "#000000"]
                    }
                    Switch { label: "Sideways"; key: "gradientSide" }
                }
            }

            Group {
                Swatches {
                    label: "Colour"
                    key: "background"
                    colors: ["#1C1C1E", "#000000", "#14213D", "#2B1E2F", "#F2EFE9"]
                }
                Slide {
                    label: "Opacity"
                    key: "backgroundOpacity"
                    from: 0.1
                    to: 1
                    show: v => Math.round(v * 100) + "%"
                }
                Slide { label: "Corners"; key: "radius"; from: 0; to: 28 }
            }
        }

        // ---- window ----------------------------------------------------------
        Page {
            at: 2

            Group {
                Slide { label: "Width"; key: "width"; from: 240; to: 1600; live: false }
                Slide { label: "Height"; key: "height"; from: 40; to: 700; live: false }
            }

            Text {
                width: parent.width
                wrapMode: Text.Wrap
                text: "Drag the window's edges to resize it. A low height shows one sentence at a time."
                color: Theme.textMuted
                font.family: Theme.font
                font.pixelSize: 10 * Theme.fontScale
            }

            Button {
                implicitHeight: 30
                label: "Reset style and position"
                icon: "undo"
                kind: "tonal"
                onClicked: TranscriptStyle.resetAll()
            }
        }

        // ---- dictionary ------------------------------------------------------
        Page {
            id: wordsPage

            at: 3
            interactive: false

            Group {
                Switch { label: "Look up words on right-click"; key: "dictEnabled" }
            }

            Item {
                id: picker

                readonly property bool loading: DictionaryData.items.length === 0 && DictionaryData.busy
                readonly property var matches: DictionaryData.items.filter(
                    i => i.label.toLowerCase().indexOf(search.text.trim().toLowerCase()) >= 0)

                width: parent.width
                // Takes the rest of the page whatever the list holds.
                height: Math.max(120, wordsPage.height - 54)
                opacity: root.dictOn ? 1 : 0
                visible: opacity > 0.01

                Behavior on opacity { NumberAnimation { duration: 220 } }

                Text {
                    id: source

                    width: parent.width
                    elide: Text.ElideRight
                    text: DictionaryData.sourceName + " words, explained in"
                    color: Theme.textMuted
                    font.family: Theme.font
                    font.pixelSize: 10 * Theme.fontScale
                }

                Rectangle {
                    id: searchBox

                    anchors { top: source.bottom; topMargin: 6; left: parent.left; right: parent.right }
                    height: 30
                    radius: 9
                    color: "#0FFFFFFF"
                    border.width: 1
                    border.color: search.activeFocus ? Theme.accent : "#14FFFFFF"

                    Behavior on border.color { ColorAnimation { duration: 140 } }

                    TextInput {
                        id: search

                        anchors { fill: parent; leftMargin: 10; rightMargin: 10 }
                        verticalAlignment: TextInput.AlignVCenter
                        clip: true
                        color: Theme.text
                        font.family: Theme.font
                        font.pixelSize: 11 * Theme.fontScale

                        Text {
                            anchors.fill: parent
                            verticalAlignment: Text.AlignVCenter
                            visible: search.text === ""
                            text: "Search language\u2026"
                            color: Theme.textMuted
                            font: search.font
                        }
                    }
                }

                Item {
                    anchors {
                        top: searchBox.bottom
                        topMargin: 6
                        left: parent.left
                        right: parent.right
                        bottom: status.top
                        bottomMargin: 6
                    }

                    // Placeholders, shaped like the rows that are coming.
                    Column {
                        width: parent.width
                        spacing: 4
                        opacity: picker.loading ? 1 : 0
                        visible: opacity > 0.01

                        Behavior on opacity { NumberAnimation { duration: 220 } }

                        Repeater {
                            model: Math.max(1, Math.floor((parent.parent.height + 4) / 38))

                            Rectangle {
                                width: parent.width
                                height: 34
                                radius: 9
                                color: "#14FFFFFF"

                                SequentialAnimation on opacity {
                                    running: picker.loading && root.visible
                                    loops: Animation.Infinite
                                    NumberAnimation { to: 0.45; duration: 600; easing.type: Easing.InOutSine }
                                    NumberAnimation { to: 1; duration: 600; easing.type: Easing.InOutSine }
                                }
                            }
                        }
                    }

                    ListView {
                        id: languages

                        // Kept across refreshes, which replace the whole list.
                        property real keptY: 0

                        anchors.fill: parent
                        clip: true
                        spacing: 4
                        boundsBehavior: Flickable.StopAtBounds
                        model: picker.matches
                        opacity: picker.loading ? 0 : 1
                        onMovementEnded: keptY = contentY
                        onModelChanged: Qt.callLater(() => contentY = Math.max(0,
                            Math.min(keptY, contentHeight - height)))

                        Behavior on opacity { NumberAnimation { duration: 260 } }

                        delegate: Rectangle {
                            id: entry

                            required property var modelData
                            readonly property bool selected: DictionaryData.chosen !== null
                                && DictionaryData.chosen.name === modelData.name
                            readonly property bool working: DictionaryData.working === modelData.name

                            width: ListView.view.width
                            height: 34
                            radius: 9
                            color: selected ? "#330A84FF" : pick.containsMouse ? "#1FFFFFFF" : "#0FFFFFFF"
                            border.width: 1
                            border.color: selected ? Theme.accent : "#14FFFFFF"

                            Behavior on color { ColorAnimation { duration: 140 } }
                            Behavior on border.color { ColorAnimation { duration: 140 } }

                            MouseArea {
                                id: pick
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: TranscriptStyle.set("dictTarget", entry.modelData.name.slice(4))
                            }

                            Text {
                                anchors {
                                    left: parent.left
                                    leftMargin: 10
                                    right: detail.left
                                    verticalCenter: parent.verticalCenter
                                }
                                text: entry.modelData.label
                                elide: Text.ElideRight
                                color: entry.selected ? Theme.accent : Theme.text
                                font.family: Theme.font
                                font.pixelSize: 11 * Theme.fontScale
                            }

                            Text {
                                id: detail

                                anchors {
                                    right: action.left
                                    rightMargin: 6
                                    verticalCenter: parent.verticalCenter
                                }
                                text: entry.modelData.installed ? "Downloaded"
                                    : entry.modelData.size > 0
                                    ? (entry.modelData.size / 1048576).toFixed(1) + " MB" : ""
                                color: Theme.textMuted
                                font.family: Theme.font
                                font.pixelSize: 9 * Theme.fontScale
                            }

                            IconButton {
                                id: action

                                anchors { right: parent.right; verticalCenter: parent.verticalCenter }
                                size: 30
                                iconSize: 15
                                enabled: !DictionaryData.busy
                                spinning: entry.working
                                icon: entry.working ? "spinner"
                                    : entry.modelData.installed ? "trash" : "download"
                                onClicked: entry.modelData.installed
                                    ? DictionaryData.remove(entry.modelData.name)
                                    : DictionaryData.install(entry.modelData.name)
                            }
                        }
                    }
                }

                // Always one line high, so a new message moves nothing.
                Text {
                    id: status

                    anchors { left: parent.left; right: parent.right; bottom: parent.bottom }
                    height: 16
                    elide: Text.ElideRight
                    text: picker.loading ? "Loading languages\u2026"
                        : DictionaryData.message || (DictionaryData.chosen && DictionaryData.chosen.installed
                            ? "Ready. Right-click a word." : "Download a language to use the dictionary.")
                    color: Theme.textMuted
                    font.family: Theme.font
                    font.pixelSize: 10 * Theme.fontScale
                }
            }
        }
    }
}
