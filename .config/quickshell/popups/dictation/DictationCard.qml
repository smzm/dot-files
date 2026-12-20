import QtQuick
import QtMultimedia
import "../../common"
import "../flashcards"
import "Dictation.js" as D

// The dictation page of the language popup.
Item {
    id: card
    clip: true

    property bool active: false
    property color tint2: Theme.accent
    readonly property var curve: [0.2, 0, 0, 1, 1, 1]
    // Being typed into, choosing files or dragging some in: keep the popup open.
    readonly property bool typing: active && (DictationData.ready && engaged && input.activeFocus
        || DictationData.picking || drop.containsDrag || capturing !== ""
        || seekBar.dragging || volumeBar.dragging)
    property string capturing: ""   // the action whose key is being set
    // True once the person has typed or clicked into the answer: from then on
    // the popup stays open while they type, even with the pointer elsewhere.
    property bool engaged: false
    // Ready for typing: the popup should take the keyboard while pointed at.
    readonly property bool wantsKeys: active && DictationData.ready
    readonly property color warm: "#EDC98B"

    signal closeRequested()

    function focusAnswer() {
        if (active && DictationData.panel === "")
            input.forceActiveFocus()
    }
    onWantsKeysChanged: if (wantsKeys) Qt.callLater(focusAnswer)
    function attach() {
        DictationData.surface = screenOut
        DictationData.opened()
    }
    onActiveChanged: {
        if (active) {
            attach()
        } else {
            capturing = ""
            engaged = false
            input.focus = false
            // Another screen's card may have taken over already.
            if (DictationData.surface === screenOut)
                DictationData.closed()
        }
    }
    Component.onCompleted: if (active) attach()
    onVisibleChanged: if (visible) Qt.callLater(focusAnswer)

    Connections {
        target: DictationData
        function onPanelChanged() {
            card.capturing = ""
            if (DictationData.panel === "")
                card.focusAnswer()
            else
                input.focus = false
        }
        function onAnswerChanged() {
            if (input.text !== DictationData.answer)
                input.text = DictationData.answer
        }
    }

    // ---- shortcuts ----
    Repeater {
        model: DictationData.actions
        delegate: Item {
            required property string modelData
            Shortcut {
                sequence: DictationData.keys[modelData]
                enabled: card.active && card.capturing === ""
                onActivated: DictationData.act(modelData)
            }
        }
    }
    Shortcut {
        sequence: "Escape"
        enabled: card.active && card.capturing === ""
        onActivated: {
            if (DictationData.panel !== "")
                DictationData.panel = ""
            else
                card.closeRequested()
        }
    }

    // The key combination of a press, written the way Shortcut reads it.
    function combo(event) {
        const named = {}
        named[Qt.Key_Space] = "Space"; named[Qt.Key_Return] = "Return"; named[Qt.Key_Enter] = "Enter"
        named[Qt.Key_Left] = "Left"; named[Qt.Key_Right] = "Right"; named[Qt.Key_Up] = "Up"
        named[Qt.Key_Down] = "Down"; named[Qt.Key_Backspace] = "Backspace"; named[Qt.Key_Delete] = "Del"
        named[Qt.Key_Home] = "Home"; named[Qt.Key_End] = "End"
        named[Qt.Key_PageUp] = "PgUp"; named[Qt.Key_PageDown] = "PgDown"
        const k = event.key
        const fn = k >= Qt.Key_F1 && k <= Qt.Key_F35
        const name = named[k] || (fn ? "F" + (k - Qt.Key_F1 + 1) : k > 32 && k < 127 ? String.fromCharCode(k) : "")
        if (!name)
            return ""
        const mods = event.modifiers
        if (!fn && !(mods & (Qt.ControlModifier | Qt.AltModifier | Qt.MetaModifier)))
            return "?"
        return (mods & Qt.ControlModifier ? "Ctrl+" : "") + (mods & Qt.AltModifier ? "Alt+" : "")
            + (mods & Qt.ShiftModifier ? "Shift+" : "") + (mods & Qt.MetaModifier ? "Meta+" : "") + name
    }

    component Label: Text {
        color: Theme.text
        font.family: Theme.font
        font.pixelSize: 11.5 * Theme.fontScale
        textFormat: Text.PlainText
        renderType: Text.NativeRendering
    }
    component Pill: Rectangle {
        id: pill
        property string label: ""
        property string icon: ""
        property string key: ""
        property bool strong: false
        signal clicked()
        implicitHeight: 34
        implicitWidth: pillRow.implicitWidth + 22
        radius: 11
        color: strong ? Theme.alpha(Theme.accent, pillMouse.containsMouse ? 0.34 : 0.24)
            : pillMouse.containsMouse && enabled ? Theme.surfaceHover : Theme.surface
        opacity: enabled ? 1 : 0.35
        scale: pillMouse.pressed ? 0.97 : 1
        antialiasing: true
        Behavior on color { ColorAnimation { duration: 120 } }
        Behavior on scale { NumberAnimation { duration: 90 } }
        Behavior on opacity { NumberAnimation { duration: 180 } }
        Row {
            id: pillRow
            anchors.centerIn: parent
            spacing: 6
            Icon {
                visible: pill.icon !== ""
                anchors.verticalCenter: parent.verticalCenter
                name: pill.icon || "note"
                size: 14
                strokeWidth: 2.1
            }
            Label {
                visible: pill.label !== ""
                anchors.verticalCenter: parent.verticalCenter
                text: pill.label
                font.weight: Font.DemiBold
            }
            Label {
                visible: pill.key !== ""
                anchors.verticalCenter: parent.verticalCenter
                text: pill.key
                color: Theme.textMuted
                font.pixelSize: 9 * Theme.fontScale
            }
        }
        MouseArea {
            id: pillMouse
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: pill.clicked()
        }
    }

    // ---- header ----
    Item {
        id: header
        width: parent.width
        height: 34

        Rectangle {
            id: badge
            width: 34
            height: 34
            radius: 11
            antialiasing: true
            gradient: Gradient {
                GradientStop { position: 0; color: Theme.accent }
                GradientStop { position: 1; color: card.tint2 }
            }
            Icon { anchors.centerIn: parent; name: "headphones"; size: 18; strokeWidth: 1.9; color: "#FFFFFF" }
        }
        Column {
            anchors { left: badge.right; leftMargin: 11; right: status.left; rightMargin: 10; verticalCenter: parent.verticalCenter }
            spacing: 2
            FlashSlideText { width: parent.width; text: "Dictation"; pixelSize: 14.5; weight: Font.DemiBold }
            FlashSlideText {
                width: parent.width
                text: DictationData.hasMedia ? DictationData.mediaName : "Listen, type, learn"
                color: Theme.textMuted
                pixelSize: 10.5
            }
        }
        TextMetrics {
            id: widest
            font.family: Theme.font
            font.pixelSize: 11.5 * Theme.fontScale
            font.weight: Font.DemiBold
            text: "Sentence " + DictationData.cues.length + " of " + DictationData.cues.length
        }
        Pill {
            id: status
            anchors { right: tools.left; rightMargin: 8; verticalCenter: parent.verticalCenter }
            width: Math.ceil(widest.advanceWidth) + 48
            height: 30
            enabled: DictationData.cues.length > 0
            opacity: enabled ? 1 : 0
            icon: "chevrondown"
            label: "Sentence " + (DictationData.first + 1) + " of " + DictationData.cues.length
            onClicked: DictationData.panel = "jump"
        }
        Row {
            id: tools
            anchors { right: parent.right; verticalCenter: parent.verticalCenter }
            spacing: 4
            FlashHeaderButton {
                icons: ["close"]
                icon: "close"
                shown: DictationData.hasMedia || !!DictationData.resumable
                onClicked: DictationData.closeMedia()
            }
            FlashHeaderButton { icons: ["folder"]; icon: "folder"; onClicked: DictationData.act("Open files") }
            FlashHeaderButton { icons: ["list"]; icon: "list"; onClicked: DictationData.panel = "words" }
            FlashHeaderButton { icons: ["gear"]; icon: "gear"; onClicked: DictationData.panel = "settings" }
        }
    }

    Rectangle {
        id: track
        y: 46
        width: parent.width
        height: 3
        radius: 1.5
        color: Theme.surface
        Rectangle {
            height: 3
            radius: 1.5
            color: Theme.accent
            width: DictationData.cues.length ? parent.width * (DictationData.first + 1) / DictationData.cues.length : 0
            Behavior on width { NumberAnimation { duration: 400; easing.type: Easing.OutCubic } }
        }
    }

    // ---- the stage: video, empty state, pager and words ----
    Rectangle {
        id: stage
        anchors { top: track.bottom; topMargin: 10; bottom: controls.top; bottomMargin: 6; left: parent.left; right: parent.right }
        radius: 16
        color: "#0C0C0F"
        border.width: 1
        border.color: Theme.border
        clip: true

        VideoOutput {
            id: screenOut
            anchors { fill: parent; margins: 1 }
            visible: DictationData.hasMedia
        }

        // One sentence per wheel gesture, so momentum never skips.
        MouseArea {
            anchors.fill: parent
            acceptedButtons: Qt.NoButton
            property double last: 0
            property real sum: 0
            property bool fired: false
            onWheel: wheel => {
                const dy = wheel.pixelDelta.y || wheel.angleDelta.y
                if (!DictationData.ready || DictationData.panel !== "" || !dy
                        || (wheel.modifiers & Qt.ControlModifier)) {
                    wheel.accepted = false
                    return
                }
                const now = Date.now()
                if (now - last > 160) { sum = 0; fired = false }
                last = now
                if (fired)
                    return
                sum += dy
                if (Math.abs(sum) >= 40) {
                    fired = true
                    DictationData.step(sum < 0 ? 1 : -1)
                }
            }
        }

        Column {
            anchors.centerIn: parent
            visible: !DictationData.hasMedia
            spacing: 12
            Label {
                anchors.horizontalCenter: parent.horizontalCenter
                text: "Listen, type, learn"
                font.pixelSize: 26 * Theme.fontScale
                font.weight: Font.DemiBold
            }
            Label {
                anchors.horizontalCenter: parent.horizontalCenter
                text: "Drop a video or audio file and its subtitles here."
                color: Theme.textMuted
            }
            Pill {
                anchors.horizontalCenter: parent.horizontalCenter
                strong: true
                label: "Choose files"
                onClicked: DictationData.pick()
            }
            Pill {
                anchors.horizontalCenter: parent.horizontalCenter
                visible: !!DictationData.resumable
                icon: "replay"
                label: "Continue where you left off"
                onClicked: DictationData.continueSaved()
            }
            Label {
                anchors.horizontalCenter: parent.horizontalCenter
                width: Math.min(implicitWidth, stage.width - 40)
                elide: Text.ElideMiddle
                color: Theme.textMuted
                font.pixelSize: 10 * Theme.fontScale
                text: DictationData.resumable
                    ? DictationData.resumable.file.name + " (sentence " + (DictationData.resumable.first + 1)
                        + " of " + DictationData.resumable.total + ")"
                    : ".srt or .vtt, files stay on your device"
            }
        }

        Column {
            anchors.centerIn: parent
            visible: DictationData.audioOnly && DictationData.cues.length > 0
            spacing: 10
            Row {
                anchors.horizontalCenter: parent.horizontalCenter
                spacing: 5
                height: 40
                Repeater {
                    model: [900, 700, 1200, 980]
                    delegate: Item {
                        id: eq
                        required property int modelData
                        property real level: 1
                        width: 6
                        height: 40
                        Rectangle {
                            anchors.bottom: parent.bottom
                            width: 6
                            height: 40 * eq.level
                            radius: 3
                            antialiasing: true
                            color: Theme.accent
                        }
                        SequentialAnimation on level {
                            running: card.active && DictationData.audioOnly
                            paused: running && !DictationData.playing
                            loops: Animation.Infinite
                            NumberAnimation { to: 0.28; duration: eq.modelData / 2; easing.type: Easing.InOutSine }
                            NumberAnimation { to: 1; duration: eq.modelData / 2; easing.type: Easing.InOutSine }
                        }
                    }
                }
            }
            Label { text: "Audio only"; color: Theme.textMuted }
        }

        // Video without subtitles: offer the tracks inside it, or a file.
        Rectangle {
            id: ask
            readonly property string mode: DictationData.subPrompt
            readonly property bool shown: DictationData.hasMedia && DictationData.cues.length === 0 && mode !== ""
            anchors.centerIn: parent
            width: Math.min(440, parent.width - 40)
            height: askColumn.height + 32
            radius: 14
            antialiasing: true
            color: "#F0121216"
            border.width: 1
            border.color: Theme.border
            opacity: shown ? 1 : 0
            visible: opacity > 0.01
            Behavior on opacity { NumberAnimation { duration: 220; easing.type: Easing.OutCubic } }

            Column {
                id: askColumn
                x: 16
                y: 16
                width: parent.width - 32
                spacing: 10

                Label {
                    width: parent.width
                    horizontalAlignment: Text.AlignHCenter
                    wrapMode: Text.WordWrap
                    font.pixelSize: 13 * Theme.fontScale
                    font.weight: Font.DemiBold
                    text: ask.mode === "checking" ? "Looking for subtitles…"
                        : ask.mode === "extracting" ? "Loading subtitles…"
                        : ask.mode === "embedded" ? "This video has subtitles inside" : "Add a subtitle file"
                }
                ListView {
                    id: trackList
                    width: parent.width
                    height: Math.min(contentHeight, 118)
                    visible: ask.mode === "embedded"
                    clip: true
                    spacing: 6
                    boundsBehavior: Flickable.StopAtBounds
                    model: DictationData.tracks
                    delegate: Pill {
                        required property var modelData
                        width: trackList.width
                        strong: true
                        icon: "cc"
                        label: "Use " + (modelData.label.length > 34 ? modelData.label.slice(0, 33) + "…" : modelData.label)
                        onClicked: DictationData.useTrack(modelData.index)
                    }
                }
                Pill {
                    width: parent.width
                    visible: ask.mode === "embedded"
                    icon: "folder"
                    label: "Load from another source"
                    onClicked: DictationData.subPrompt = "file"
                }
                // The field: click it to choose, or drop a file on the card.
                Rectangle {
                    width: parent.width
                    height: 48
                    visible: ask.mode === "file"
                    radius: 14
                    antialiasing: true
                    color: fieldMouse.containsMouse ? Theme.surfaceHover : Theme.surface
                    border.width: 1
                    border.color: fieldMouse.containsMouse ? Theme.accent : Theme.border
                    Behavior on color { ColorAnimation { duration: 120 } }
                    Behavior on border.color { ColorAnimation { duration: 160 } }
                    Icon { x: 14; anchors.verticalCenter: parent.verticalCenter; name: "cc"; size: 16; strokeWidth: 2.1; color: Theme.textMuted }
                    Label {
                        anchors { left: parent.left; leftMargin: 40; right: parent.right; rightMargin: 12; verticalCenter: parent.verticalCenter }
                        elide: Text.ElideRight
                        text: "Click to choose a .srt or .vtt file"
                        color: Theme.textMuted
                    }
                    MouseArea {
                        id: fieldMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: DictationData.pickSubs()
                    }
                }
                Pill {
                    anchors.horizontalCenter: parent.horizontalCenter
                    visible: ask.mode === "file" && DictationData.tracks.length > 0
                    icon: "back"
                    label: "Back to the video’s subtitles"
                    onClicked: DictationData.subPrompt = "embedded"
                }
            }
        }

        Rectangle {
            anchors { right: parent.right; top: parent.top; margins: 10 }
            visible: DictationData.ready && DictationData.cues.length > 1
            width: pager.width + 6
            height: 34
            radius: 17
            antialiasing: true
            color: "#E6121216"
            border.width: 1
            border.color: Theme.border
            Row {
                id: pager
                anchors.centerIn: parent
                spacing: 4
                IconButton { size: 28; iconSize: 14; icon: "chevronleft"; enabled: DictationData.first > 0; onClicked: DictationData.step(-1) }
                Label { anchors.verticalCenter: parent.verticalCenter; text: "Scroll"; color: Theme.textMuted; font.pixelSize: 10 * Theme.fontScale }
                IconButton { size: 28; iconSize: 14; icon: "chevronright"; enabled: DictationData.first < DictationData.cues.length - 1; onClicked: DictationData.step(1) }
            }
        }

        Rectangle {
            id: dock
            readonly property bool shown: DictationData.words.length > 0
            opacity: shown ? 1 : 0
            visible: opacity > 0.01
            anchors { left: parent.left; right: parent.right; bottom: parent.bottom; margins: 10; bottomMargin: shown ? 10 : 2 }
            Behavior on opacity { NumberAnimation { duration: 240; easing.type: Easing.OutCubic } }
            Behavior on anchors.bottomMargin { NumberAnimation { duration: 260; easing.type: Easing.OutCubic } }
            Behavior on height { enabled: dock.visible; NumberAnimation { duration: 200; easing.type: Easing.OutCubic } }
            height: Math.min(wordFlow.height + 24, stage.height * 0.58)
            radius: 14
            color: "#E6121216"
            border.width: 1
            border.color: Theme.border

            Flickable {
                anchors { fill: parent; margins: 12 }
                contentHeight: wordFlow.height
                interactive: contentHeight > height
                clip: true
                boundsBehavior: Flickable.StopAtBounds
                Flow {
                    id: wordFlow
                    width: parent.width
                    spacing: 12
                    Repeater {
                        model: DictationData.words
                        delegate: Item {
                            id: word
                            required property string modelData
                            required property int index
                            readonly property int mark: DictationData.marks ? DictationData.marks[index] || 0 : 0
                            width: wordText.implicitWidth
                            height: wordText.implicitHeight + 5
                            Text {
                                id: wordText
                                text: word.modelData
                                textFormat: Text.PlainText
                                renderType: Text.NativeRendering
                                Behavior on color { ColorAnimation { duration: 200 } }
                                font.family: Theme.font
                                font.pixelSize: 17 * Theme.fontScale
                                color: word.mark === 0 ? "transparent" : word.mark === 2 ? card.warm
                                    : wordMouse.containsMouse ? Theme.accent : Theme.text
                            }
                            Rectangle {
                                anchors.bottom: parent.bottom
                                width: parent.width
                                height: 2
                                visible: word.mark === 0
                                color: word.index === DictationData.current ? Theme.accent : "#40FFFFFF"
                                Behavior on color { ColorAnimation { duration: 160 } }
                            }
                            MouseArea {
                                id: wordMouse
                                anchors.fill: parent
                                enabled: word.mark !== 0
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: DictationData.define(word.modelData)
                            }
                        }
                    }
                }
            }
        }
    }

    // ---- player controls: play, seek, volume ----
    Item {
        id: controls
        anchors { left: parent.left; right: parent.right; bottom: hintText.top; bottomMargin: 2 }
        height: 34

        FlashHeaderButton {
            id: playButton
            anchors.verticalCenter: parent.verticalCenter
            size: 32
            enabled: DictationData.hasMedia
            icons: ["play", "pause"]
            icon: DictationData.playing ? "pause" : "play"
            onClicked: { DictationData.act("Play or pause"); card.focusAnswer() }
        }
        TextMetrics {
            id: timeWidth
            font.family: Theme.font
            font.pixelSize: 11.5 * Theme.fontScale
            text: total.text.replace(/[0-9]/g, "0")
        }
        Label {
            id: elapsed
            width: Math.ceil(timeWidth.advanceWidth) + 2
            horizontalAlignment: Text.AlignRight
            anchors { left: playButton.right; leftMargin: 10; verticalCenter: parent.verticalCenter }
            text: D.clock(seekBar.shown)
            color: Theme.textMuted
        }
        SeekBar {
            id: seekBar
            anchors { left: elapsed.right; leftMargin: 10; right: total.left; rightMargin: 10; verticalCenter: parent.verticalCenter }
            value: DictationData.position
            maximum: DictationData.duration
            seekable: DictationData.seekable
            wheelStep: 5
            onSeeked: to => { DictationData.seekTo(to); card.focusAnswer() }
        }
        Label {
            id: total
            anchors { right: muteButton.left; rightMargin: 12; verticalCenter: parent.verticalCenter }
            text: D.clock(DictationData.duration)
            color: Theme.textMuted
        }
        FlashHeaderButton {
            id: muteButton
            anchors { right: volumeBar.left; rightMargin: 8; verticalCenter: parent.verticalCenter }
            icons: ["volume", "volumelow", "volumemute"]
            icon: DictationData.muted || DictationData.volume === 0 ? "volumemute"
                : DictationData.volume < 0.5 ? "volumelow" : "volume"
            onClicked: DictationData.muted = !DictationData.muted
        }
        SeekBar {
            id: volumeBar
            anchors { right: parent.right; rightMargin: 6; verticalCenter: parent.verticalCenter }
            width: 90
            compact: true
            maximum: 1
            value: DictationData.muted ? 0 : DictationData.volume
            wheelStep: 0.05
            onMoved: to => DictationData.setVolume(to)
            onSeeked: to => DictationData.setVolume(to)
        }
    }

    // ---- hint, answer, buttons ----
    Label {
        id: hintText
        anchors { left: parent.left; right: parent.right; bottom: answerBox.top; bottomMargin: 6 }
        height: 34 * Theme.fontScale
        horizontalAlignment: Text.AlignHCenter
        verticalAlignment: Text.AlignVCenter
        wrapMode: Text.WordWrap
        maximumLineCount: 2
        elide: Text.ElideRight
        text: DictationData.hint
        color: DictationData.hint !== "" && DictationData.hint !== DictationData.initialHint ? card.warm : Theme.textMuted
        Behavior on color { ColorAnimation { duration: 160 } }
    }
    Rectangle {
        id: answerBox
        anchors { left: parent.left; right: parent.right; bottom: buttons.top; bottomMargin: 8 }
        height: 48
        radius: 14
        color: Theme.surface
        border.width: 1
        border.color: input.activeFocus ? Theme.accent : Theme.border
        Behavior on border.color { ColorAnimation { duration: 160 } }
        TextInput {
            id: input
            anchors { fill: parent; leftMargin: 16; rightMargin: 16 }
            verticalAlignment: TextInput.AlignVCenter
            clip: true
            renderType: TextInput.NativeRendering
            activeFocusOnPress: true
            inputMethodHints: Qt.ImhNoPredictiveText | Qt.ImhNoAutoUppercase
            color: Theme.text
            selectionColor: Theme.alpha(Theme.accent, 0.4)
            font.family: Theme.font
            font.pixelSize: 16 * Theme.fontScale
            onTextEdited: {
                card.engaged = true
                DictationData.type(text)
            }
            // TextInput has no "pressed" signal of its own.
            TapHandler { onPressedChanged: if (pressed) card.engaged = true }
            Keys.onPressed: event => {
                if ((event.key === Qt.Key_Return || event.key === Qt.Key_Enter) && !(event.modifiers & Qt.AltModifier)) {
                    DictationData.submit(text)
                    event.accepted = true
                }
            }
            Label {
                anchors.verticalCenter: parent.verticalCenter
                visible: input.text === ""
                text: "Type what you hear, then press Space"
                color: Theme.textMuted
                font.pixelSize: 13 * Theme.fontScale
            }
        }
    }
    Row {
        id: buttons
        anchors { bottom: parent.bottom; horizontalCenter: parent.horizontalCenter }
        spacing: 6
        Repeater {
            model: [{ a: "Replay", t: "Replay", i: "replay" }, { a: "Replay slowly", t: "Slowly", i: "clock" },
                { a: "Hint", t: "Hint", i: "sparkle" }, { a: "Say the word", t: "Say", i: "volume" },
                { a: "Define word", t: "Define", i: "search" }]
            delegate: Pill {
                required property var modelData
                required property int index
                strong: index === 0
                icon: modelData.i
                label: modelData.t
                key: Theme.fontScale <= 1.08 ? DictationData.keys[modelData.a] : ""
                onClicked: { DictationData.act(modelData.a); card.focusAnswer() }
            }
        }
    }

    // ---- sheets: definition, sentences, saved words, settings ----
    Rectangle {
        anchors.fill: parent
        opacity: DictationData.panel !== "" ? 1 : 0
        visible: opacity > 0.01
        color: "#80000000"
        Behavior on opacity { NumberAnimation { duration: 260 } }
        MouseArea {
            anchors.fill: parent
            enabled: DictationData.panel !== ""
            onClicked: DictationData.panel = ""
            onWheel: wheel => wheel.accepted = true
        }
    }
    Rectangle {
        id: sheet
        property string view: "settings"
        readonly property string wanted: DictationData.panel
        onWantedChanged: {
            if (wanted === "")
                return
            view = wanted
            if (wanted === "jump")
                Qt.callLater(() => cueList.positionViewAtIndex(DictationData.first, ListView.Center))
        }
        width: parent.width
        height: parent.height - 56
        y: wanted !== "" ? parent.height - height : parent.height + 30
        visible: y < parent.height + 20
        radius: 18
        color: "#232327"
        border.width: 1
        border.color: Theme.border
        Behavior on y { enabled: card.active; NumberAnimation { duration: 420; easing.type: Easing.BezierSpline; easing.bezierCurve: card.curve } }
        MouseArea { anchors.fill: parent; onWheel: wheel => wheel.accepted = true }

        Label {
            x: 16; y: 18
            text: sheet.view === "define" ? "Definition" : sheet.view === "words" ? "Saved words"
                : sheet.view === "jump" ? "Sentences" : sheet.view === "setup" ? "Set up the voice"
                : sheet.view === "voices" ? "Voices" : "Settings"
            font.pixelSize: 15 * Theme.fontScale
            font.weight: Font.DemiBold
        }
        FlashHeaderButton {
            anchors { right: parent.right; rightMargin: 12 }
            y: 11
            icons: ["close"]
            icon: "close"
            onClicked: DictationData.panel = ""
        }

        Item {
            id: body
            anchors { fill: parent; topMargin: 56; leftMargin: 16; rightMargin: 16; bottomMargin: 12 }
            clip: true

            Flickable {
                id: defineView
                anchors.fill: parent
                visible: sheet.view === "define"
                contentHeight: entry.height + 8
                boundsBehavior: Flickable.StopAtBounds
                readonly property var info: DictationData.definition
                onInfoChanged: contentY = 0

                Column {
                    id: entry
                    width: parent.width
                    spacing: 12

                    // the word itself, on a soft tint of the accent
                    Rectangle {
                        width: parent.width
                        height: 82
                        radius: 14
                        antialiasing: true
                        gradient: Gradient {
                            orientation: Gradient.Horizontal
                            GradientStop { position: 0; color: Theme.alpha(Theme.accent, 0.26) }
                            GradientStop { position: 1; color: Theme.alpha(card.tint2, 0.12) }
                        }
                        Column {
                            anchors { left: parent.left; leftMargin: 16; right: wordActions.left; rightMargin: 10; verticalCenter: parent.verticalCenter }
                            spacing: 4
                            Label {
                                width: parent.width
                                elide: Text.ElideRight
                                text: defineView.info.word
                                font.pixelSize: 26 * Theme.fontScale
                                font.weight: Font.Bold
                            }
                            Label {
                                visible: text !== ""
                                text: defineView.info.phonetic
                                color: Theme.textMuted
                                font.pixelSize: 12.5 * Theme.fontScale
                            }
                        }
                        Row {
                            id: wordActions
                            anchors { right: parent.right; rightMargin: 14; verticalCenter: parent.verticalCenter }
                            spacing: 6
                            Pill { icon: "volume"; label: "Say"; onClicked: DictationData.say(defineView.info.word) }
                            Pill {
                                readonly property bool kept: DictationData.saved.some(s => s.word === defineView.info.word.replace(/[^a-z0-9]/g, ""))
                                strong: !kept
                                enabled: !kept && DictationData.ready
                                icon: kept ? "check" : "plus"
                                label: kept ? "Saved" : "Save word"
                                onClicked: DictationData.saveWord(defineView.info.word)
                            }
                        }
                    }

                    Label {
                        width: parent.width
                        visible: defineView.info.state !== "ok"
                        topPadding: 24
                        horizontalAlignment: Text.AlignHCenter
                        wrapMode: Text.WordWrap
                        color: Theme.textMuted
                        text: defineView.info.state === "loading" ? "Looking it up…"
                            : "No definition found. Check the spelling or your connection."
                    }

                    Repeater {
                        model: defineView.info.meanings
                        delegate: Rectangle {
                            id: meaning
                            required property var modelData
                            required property int index
                            readonly property color tone: [Theme.accent, card.warm, "#62DDBB"][index % 3]
                            width: entry.width
                            height: inner.height + 28
                            radius: 14
                            antialiasing: true
                            color: Theme.surface

                            Column {
                                id: inner
                                x: 14
                                y: 14
                                width: parent.width - 28
                                spacing: 10

                                Rectangle {
                                    width: part.implicitWidth + 20
                                    height: part.implicitHeight + 8
                                    radius: height / 2
                                    color: Theme.alpha(meaning.tone, 0.18)
                                    Label { id: part; anchors.centerIn: parent; text: meaning.modelData.part; color: meaning.tone; font.weight: Font.DemiBold }
                                }
                                Repeater {
                                    model: meaning.modelData.senses
                                    delegate: Item {
                                        id: sense
                                        required property var modelData
                                        required property int index
                                        width: inner.width
                                        height: senseText.height
                                        Label { y: 1; text: sense.index + 1; color: meaning.tone; font.pixelSize: 13 * Theme.fontScale; font.weight: Font.Bold }
                                        Column {
                                            id: senseText
                                            x: 22
                                            width: parent.width - 22
                                            spacing: 6
                                            Label {
                                                width: parent.width
                                                wrapMode: Text.WordWrap
                                                lineHeight: 1.3
                                                text: sense.modelData.text
                                                font.pixelSize: 13 * Theme.fontScale
                                            }
                                            Item {
                                                width: parent.width
                                                height: example.height
                                                visible: sense.modelData.example !== ""
                                                Rectangle { width: 2; height: parent.height; radius: 1; color: Theme.alpha(meaning.tone, 0.6) }
                                                Label {
                                                    id: example
                                                    x: 10
                                                    width: parent.width - 10
                                                    wrapMode: Text.WordWrap
                                                    lineHeight: 1.25
                                                    text: "“" + sense.modelData.example + "”"
                                                    color: Theme.textMuted
                                                    font.italic: true
                                                }
                                            }
                                        }
                                    }
                                }
                                Flow {
                                    width: parent.width
                                    spacing: 6
                                    visible: meaning.modelData.synonyms.length > 0
                                    Label { text: "Similar"; color: Theme.textMuted; topPadding: 4 }
                                    Repeater {
                                        model: meaning.modelData.synonyms
                                        delegate: Chip {
                                            required property string modelData
                                            label: modelData
                                            onClicked: DictationData.define(modelData)
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }

            ListView {
                id: cueList
                anchors.fill: parent
                visible: sheet.view === "jump"
                model: DictationData.cues
                boundsBehavior: Flickable.StopAtBounds
                spacing: 4
                delegate: Rectangle {
                    required property var modelData
                    required property int index
                    width: cueList.width
                    height: cueText.height + 18
                    radius: 10
                    Behavior on color { ColorAnimation { duration: 110 } }
                    color: index === DictationData.first ? Theme.alpha(Theme.accent, 0.22)
                        : cueMouse.containsMouse ? Theme.surfaceHover : Theme.surface
                    Label { x: 10; anchors.verticalCenter: parent.verticalCenter; text: index + 1; color: Theme.textMuted }
                    Label { id: cueText; x: 52; y: 9; width: parent.width - 112; wrapMode: Text.WordWrap; text: modelData.text }
                    Label { anchors { right: parent.right; rightMargin: 10; verticalCenter: parent.verticalCenter }
                        text: D.clock(modelData.start); color: Theme.textMuted }
                    MouseArea {
                        id: cueMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: DictationData.jumpTo(index)
                    }
                }
            }

            ListView {
                id: wordList
                anchors.fill: parent
                visible: sheet.view === "words"
                model: DictationData.saved
                boundsBehavior: Flickable.StopAtBounds
                spacing: 6
                delegate: Rectangle {
                    id: row
                    required property var modelData
                    width: wordList.width
                    height: sentence.height + 56
                    radius: 12
                    color: Theme.surface
                    Label { x: 12; y: 14; text: row.modelData.word; font.pixelSize: 14 * Theme.fontScale; font.weight: Font.DemiBold }
                    Row {
                        anchors { right: parent.right; rightMargin: 8 }
                        y: 6
                        spacing: 4
                        Pill { label: "Say"; onClicked: DictationData.say(D.wordsOf([{ text: row.modelData.sentence }])
                            .find(w => D.norm(w) === row.modelData.word) || row.modelData.word) }
                        Pill { label: "Practise"; onClicked: DictationData.practise(row.modelData) }
                        Pill { label: "Remove"; onClicked: DictationData.removeWord(row.modelData.word) }
                    }
                    Label { id: sentence; x: 12; y: 46; width: parent.width - 24; wrapMode: Text.WordWrap
                        text: row.modelData.sentence; color: Theme.textMuted }
                }
            }
            Label {
                visible: sheet.view === "words" && DictationData.saved.length === 0
                text: "No saved words yet. Press " + DictationData.keys["Save word"] + " while practising."
                color: Theme.textMuted
            }

            Label {
                id: voiceNote
                width: parent.width
                visible: sheet.view === "voices" && text !== ""
                height: visible ? implicitHeight + 8 : 0
                wrapMode: Text.WordWrap
                color: DictationData.voiceError !== "" ? card.warm : Theme.textMuted
                text: DictationData.voiceError !== "" ? DictationData.voiceError
                    : DictationData.voiceWanted !== "" ? (DictationData.voiceStatus || "Working…")
                    : DictationData.voices.length === 0 ? "Loading voices…"
                    : DictationData.voicesOnline ? "" : "Offline: showing the voices already here."
            }
            ListView {
                anchors { fill: parent; topMargin: voiceNote.height }
                visible: sheet.view === "voices"
                model: DictationData.voices
                clip: true
                boundsBehavior: Flickable.StopAtBounds
                spacing: 6
                delegate: Rectangle {
                    id: voiceRow
                    required property var modelData
                    readonly property bool used: DictationData.voiceName === modelData.name
                    width: ListView.view.width
                    height: 48
                    radius: 12
                    color: used ? Theme.alpha(Theme.accent, 0.22) : Theme.surface
                    Column {
                        anchors { left: parent.left; leftMargin: 12; right: voicePill.left; rightMargin: 8; verticalCenter: parent.verticalCenter }
                        spacing: 2
                        Label { width: parent.width; elide: Text.ElideRight; text: voiceRow.modelData.label; font.weight: Font.DemiBold }
                        Label {
                            width: parent.width
                            elide: Text.ElideRight
                            color: Theme.textMuted
                            text: [voiceRow.modelData.region, voiceRow.modelData.quality,
                                voiceRow.modelData.installed ? "installed" : voiceRow.modelData.size]
                                .filter(part => part !== "").join("  ·  ")
                        }
                    }
                    Pill {
                        id: voicePill
                        anchors { right: parent.right; rightMargin: 8; verticalCenter: parent.verticalCenter }
                        enabled: DictationData.voiceWanted === ""
                        strong: voiceRow.used && voiceRow.modelData.installed
                        label: DictationData.voiceWanted === voiceRow.modelData.name ? "Working…"
                            : !voiceRow.modelData.installed ? "Download"
                            : voiceRow.used ? "Play sample" : "Use"
                        onClicked: voiceRow.used && voiceRow.modelData.installed
                            ? DictationData.preview() : DictationData.chooseVoice(voiceRow.modelData.name)
                    }
                }
            }

            Flickable {
                anchors.fill: parent
                visible: sheet.view === "setup"
                contentHeight: setupColumn.height
                boundsBehavior: Flickable.StopAtBounds
                Column {
                    id: setupColumn
                    width: parent.width
                    spacing: 10
                    readonly property var step: DictationData.setupStep
                    Label {
                        width: parent.width
                        wrapMode: Text.WordWrap
                        text: setupColumn.step ? setupColumn.step.title : ""
                        font.weight: Font.DemiBold
                    }
                    Label {
                        width: parent.width
                        wrapMode: Text.WordWrap
                        color: Theme.textMuted
                        text: setupColumn.step ? setupColumn.step.detail : ""
                    }
                    Label {
                        width: parent.width
                        wrapMode: Text.WrapAnywhere
                        font.family: "monospace"
                        visible: text !== ""
                        text: setupColumn.step && setupColumn.step.shown ? setupColumn.step.shown : ""
                    }
                    Column {
                        width: parent.width
                        spacing: 6
                        visible: !!setupColumn.step && !!setupColumn.step.voices
                        enabled: !DictationData.installing
                        Repeater {
                            model: setupColumn.step && setupColumn.step.voices ? setupColumn.step.voices : []
                            Pill {
                                required property var modelData
                                strong: DictationData.setupVoice === modelData.name
                                label: modelData.label + "  ·  " + modelData.size
                                onClicked: DictationData.setupVoice = modelData.name
                            }
                        }
                    }
                    Label {
                        width: parent.width
                        wrapMode: Text.WrapAnywhere
                        color: Theme.textMuted
                        visible: text !== ""
                        text: DictationData.installing ? "Working… you can close this and keep practising.\n"
                                + DictationData.setupProgress
                            : DictationData.setupError
                    }
                    Flow {
                        width: parent.width
                        spacing: 8
                        visible: !DictationData.installing
                        Pill {
                            strong: true
                            visible: !!setupColumn.step && setupColumn.step.id !== "busy"
                            label: DictationData.setupError ? "Try again"
                                : setupColumn.step && setupColumn.step.button ? setupColumn.step.button : ""
                            onClicked: DictationData.approveStep()
                        }
                        Pill { label: "View package"; visible: !!setupColumn.step && !!setupColumn.step.link; onClicked: Qt.openUrlExternally(setupColumn.step.link) }
                        Pill { label: "Use a private folder"; visible: !!setupColumn.step && (setupColumn.step.id === "aur" || setupColumn.step.id === "helper"); onClicked: DictationData.useVenv() }
                        Pill { label: "Not now"; onClicked: DictationData.skipSetup() }
                    }
                }
            }

            Flickable {
                anchors.fill: parent
                visible: sheet.view === "settings"
                contentHeight: settingsColumn.height
                boundsBehavior: Flickable.StopAtBounds
                Column {
                    id: settingsColumn
                    width: parent.width
                    spacing: 6
                    Item {
                        width: parent.width
                        height: 34
                        Label { anchors.verticalCenter: parent.verticalCenter; text: "Voice for “Say”" }
                        Pill {
                            anchors.right: parent.right
                            icon: "volume"
                            label: "Change"
                            onClicked: DictationData.openVoices()
                        }
                    }
                    Item {
                        width: parent.width
                        height: 34
                        Label { anchors.verticalCenter: parent.verticalCenter; text: "Sentences per pause" }
                        Row {
                            anchors.right: parent.right
                            spacing: 8
                            Pill { label: "−"; enabled: DictationData.count > 1; onClicked: DictationData.count -= 1 }
                            Label { anchors.verticalCenter: parent.verticalCenter; text: DictationData.count }
                            Pill { label: "+"; enabled: DictationData.count < 5; onClicked: DictationData.count += 1 }
                        }
                    }
                    Item {
                        width: parent.width
                        height: 34
                        Label { anchors.verticalCenter: parent.verticalCenter; text: "Pause only when I start typing" }
                        Toggle {
                            anchors { right: parent.right; verticalCenter: parent.verticalCenter }
                            on: DictationData.manual
                            onToggled: value => DictationData.manual = value
                        }
                    }
                    Label {
                        text: card.capturing !== "" ? "Press the new keys for “" + card.capturing + "” (Esc cancels). " + DictationData.hint
                            : "Click a key, then press the new keys."
                        width: parent.width
                        wrapMode: Text.WordWrap
                        color: Theme.textMuted
                    }
                    Repeater {
                        model: DictationData.actions
                        delegate: Item {
                            id: keyRow
                            required property string modelData
                            width: settingsColumn.width
                            height: 34
                            Label { anchors.verticalCenter: parent.verticalCenter; text: keyRow.modelData }
                            Pill {
                                anchors.right: parent.right
                                strong: card.capturing === keyRow.modelData
                                label: DictationData.keys[keyRow.modelData]
                                onClicked: { card.capturing = keyRow.modelData; catcher.forceActiveFocus() }
                            }
                        }
                    }
                }
            }
            Item {
                id: catcher
                Keys.onPressed: event => {
                    if (card.capturing === "")
                        return
                    event.accepted = true
                    if (event.key === Qt.Key_Escape) {
                        card.capturing = ""
                        return
                    }
                    const value = card.combo(event)
                    if (value === "?")
                        DictationData.hint = "Use Ctrl, Alt or a function key."
                    else if (value !== "" && DictationData.setKey(card.capturing, value))
                        card.capturing = ""
                }
                // Keep Escape and existing shortcuts for this box while it listens.
                Keys.onShortcutOverride: event => event.accepted = card.capturing !== ""
            }
        }
    }

    // ---- drag and drop ----
    DropArea {
        id: drop
        anchors.fill: parent
        onDropped: event => {
            if (!event.hasUrls)
                return
            event.accept()
            DictationData.open(event.urls.map(u => decodeURIComponent(u.toString().replace(/^file:\/\//, ""))))
        }
    }
    Rectangle {
        anchors.fill: parent
        visible: drop.containsDrag
        radius: 16
        color: "#CC101014"
        border.width: 2
        border.color: Theme.accent
        Label { anchors.centerIn: parent; text: "Drop to open"; font.pixelSize: 18 * Theme.fontScale }
    }
}
