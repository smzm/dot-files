import Quickshell
import QtQuick
import "../../common"

// Download options for the shown track. While it has an unfinished download,
// the main button gives way to the progress row with pause and cancel.
Rectangle {
    id: root

    signal closed()
    signal showLibrary()

    readonly property bool video: MediaData.dlKind === "video"
    readonly property var job: MediaData.optionsJob || MediaData.trackJob

    // Layout moves use the same timing and curve as the shared popup's media
    // height animation, so content slides with the frame instead of snapping
    // and then waiting for the box edge to catch up.
    readonly property int resizeDuration: 340
    readonly property var resizeCurve: [0.2, 0, 0, 1, 1, 1]
    // Fetched subtitle chips are shown in a list of at most this height.
    readonly property int subtitleListHeight: 132
    // The live area changes height only between these three target sizes.
    // actionSlot animates to the target while the sheet reports the final
    // size immediately, so the shared popup edge and the slot follow the
    // same curve without any intermediate layout jump.
    readonly property bool asking: root.job !== null && root.job.state === "ask"
    readonly property int actionSlotTargetHeight: root.job === null ? 38 : asking ? 84 : 96
    // Keep the first layout pass instant; animations are for later changes.
    property bool layoutReady: false
    // Request on-demand keyboard focus only while the playlist-tag field is active.
    readonly property bool searching: tagNameInput.activeFocus

    // Shared description tooltip: helper text lives here instead of on the page.
    property Item tipOwner: null
    property string tipText: ""
    function showTip(owner, text) {
        if (!text)
            return
        root.tipOwner = owner
        root.tipText = text
        Qt.callLater(root.placeTip)
    }
    function hideTip(owner) {
        if (root.tipOwner === owner) {
            root.tipOwner = null
            root.tipText = ""
        }
    }
    function placeTip() {
        const owner = root.tipOwner
        if (!owner)
            return
        const p = owner.mapToItem(root, 0, 0)
        tipBubble.x = Math.max(10, Math.min(root.width - tipBubble.width - 10, p.x - 4))
        let y = p.y + owner.height + 8
        if (y + tipBubble.height > root.height - 10)
            y = p.y - tipBubble.height - 8
        tipBubble.y = Math.max(10, y)
    }

    color: Theme.bg
    radius: 17
    implicitHeight: 16 + head.height + 16 + optionsPanel.implicitHeight
        + 12 + statusPanel.implicitHeight + 12
        + (root.actionSlotTargetHeight + actionsPanel.spacing + bottomActions.implicitHeight) + 16

    Component.onCompleted: {
        if (root.video && MediaData.subsEnabled)
            MediaData.ensureSubtitleOptions()
    }

    Timer {
        interval: 60
        running: true
        onTriggered: root.layoutReady = true
    }

    Connections {
        target: MediaData
        function onSubtitleOptionsKeyChanged() {
            if (root.video && MediaData.subsEnabled)
                MediaData.ensureSubtitleOptions()
        }
    }

    // Swallow clicks and hover so nothing underneath reacts.
    MouseArea { anchors.fill: parent; hoverEnabled: true }

    component Label: Text {
        color: Theme.textMuted
        font.family: Theme.font
        font.pixelSize: 11 * Theme.fontScale
    }

    // Small information dot that reveals its description as a tooltip.
    // When clickable, tapping it performs the card's action (copying the log).
    component InfoDot: Item {
        id: dot

        property string tip: ""
        property Item host: null
        property bool clickable: false
        property bool copied: false
        signal clicked()

        width: 14
        height: 14

        Rectangle {
            anchors.centerIn: parent
            width: 13
            height: 13
            radius: 7
            antialiasing: true
            color: hover.hovered ? Theme.surfaceHover : "transparent"
            border.width: 1
            border.color: hover.hovered || dot.copied ? Theme.accent : Theme.border

            Text {
                anchors.centerIn: parent
                bottomPadding: dot.copied ? 0 : 1
                text: dot.copied ? "\u2713" : "i"
                color: hover.hovered || dot.copied ? Theme.accent : Theme.textMuted
                font.family: Theme.font
                font.pixelSize: (dot.copied ? 8 : 9) * Theme.fontScale
                font.weight: Font.DemiBold
            }
        }

        HoverHandler {
            id: hover
            cursorShape: dot.clickable ? Qt.PointingHandCursor : Qt.ArrowCursor
        }
        TapHandler {
            enabled: dot.clickable
            acceptedButtons: Qt.LeftButton
            onTapped: dot.clicked()
        }

        Timer {
            interval: 260
            running: hover.hovered && dot.tip !== ""
            onTriggered: if (dot.host) dot.host.showTip(dot, dot.tip)
        }
        Connections {
            target: hover
            function onHoveredChanged() {
                if (!hover.hovered && dot.host)
                    dot.host.hideTip(dot)
            }
        }
        Component.onDestruction: if (host) host.hideTip(dot)
    }

    component TipLabel: Row {
        id: tl

        property string text: ""
        property string tip: ""
        property Item host: null

        spacing: 6

        Label {
            anchors.verticalCenter: parent.verticalCenter
            text: tl.text
        }
        InfoDot {
            visible: tl.tip !== ""
            anchors.verticalCenter: parent.verticalCenter
            tip: tl.tip
            host: tl.host
        }
    }

    // Three pulsing dots used while subtitle tracks are being checked.
    component DotsSpinner: Row {
        id: dots

        property bool running: true

        width: 16
        height: 12
        spacing: 2

        Repeater {
            model: 3
            delegate: Item {
                required property int index
                width: 4
                height: dots.height

                Rectangle {
                    id: pip
                    width: 4
                    height: 4
                    radius: 2
                    x: 0
                    y: 4
                    color: Theme.accent
                    opacity: 0.25

                    SequentialAnimation {
                        running: dots.running && dots.visible
                        loops: Animation.Infinite
                        PauseAnimation { duration: index * 150 }
                        ParallelAnimation {
                            NumberAnimation {
                                target: pip; property: "y"
                                from: 4; to: 1; duration: 180
                                easing.type: Easing.OutQuad
                            }
                            NumberAnimation {
                                target: pip; property: "opacity"
                                from: 0.25; to: 1; duration: 180
                                easing.type: Easing.OutQuad
                            }
                        }
                        ParallelAnimation {
                            NumberAnimation {
                                target: pip; property: "y"
                                from: 1; to: 4; duration: 220
                                easing.type: Easing.InQuad
                            }
                            NumberAnimation {
                                target: pip; property: "opacity"
                                from: 1; to: 0.25; duration: 220
                                easing.type: Easing.InQuad
                            }
                        }
                        PauseAnimation { duration: (2 - index) * 150 + 60 }
                    }
                }
            }
        }
    }

    function options(list, name) {
        return list.map(v => ({ id: v, label: name(v) }))
    }

    function createAndAssignTag() {
        const name = String(tagNameInput.text || "").replace(/\s+/g, " ").trim().slice(0, 32)
        if (name === "")
            return
        const existing = MediaData.customTags.find(tag =>
            String(tag).toLowerCase() === name.toLowerCase())
        if (existing) {
            if (MediaData.downloadTagSelection.indexOf(existing) < 0)
                MediaData.toggleDownloadTag(existing)
            tagNameInput.text = ""
            return
        }
        if (MediaData.createLibraryTag(name))
            MediaData.toggleDownloadTag(name)
        tagNameInput.text = ""
    }

    // ---- header ----
    Item {
        id: head
        anchors { left: parent.left; right: parent.right; top: parent.top; margins: 16 }
        height: 36

        Column {
            anchors { left: parent.left; right: close.left; rightMargin: 8; verticalCenter: parent.verticalCenter }
            spacing: 3

            Text {
                text: "Save offline"
                color: Theme.text
                font.family: Theme.font
                font.pixelSize: 15 * Theme.fontScale
                font.weight: Font.DemiBold
            }
            Label {
                width: parent.width
                elide: Text.ElideRight
                text: MediaData.title
                font.family: MediaData.fontFor(text)
            }
        }

        IconButton {
            id: close
            anchors { right: parent.right; verticalCenter: parent.verticalCenter }
            size: 32
            iconSize: 13
            tonal: true
            icon: "close"
            onClicked: root.closed()
        }
    }

    // ---- options ----
    // Explicit vertical layout instead of a Column: a Column positions its
    // children directly, which bypasses Behavior on y, so sections below a
    // growing/shrinking block would snap. Each collapsible block animates its
    // own height on the shared popup curve; every section below follows those
    // heights directly, while the final target height is reported at once so
    // the popup edge and sheet size travel on the same timeline.
    Item {
        id: optionsPanel
        anchors { left: parent.left; right: parent.right; top: head.bottom; margins: 16 }
        readonly property int gap: 10
        readonly property real kindTargetHeight: kindChoice.visible ? kindChoice.height + gap : 0
        readonly property real formatTargetEnd: kindTargetHeight + formatSection.height
        // The area is only as tall as what it currently has to show: a single
        // status line while fetching/empty/error, then it grows to the fetched
        // chips (capped at subtitleListHeight) as the sheet slides open.
        readonly property bool subtitleOptionsShown: root.video && MediaData.subsEnabled
            && MediaData.subtitleOptionsState === "ready"
            && MediaData.subtitleLanguageOptions.length > 0
        readonly property real subtitleCompactHeight: Math.max(22,
            Math.ceil(availableLabel.implicitHeight) + 9)
        readonly property real subtitleReadyListHeight: Math.max(28,
            Math.min(root.subtitleListHeight, Math.ceil(subtitleFlow.implicitHeight)))
        readonly property real subtitleAreaHeight: availableLabel.implicitHeight + 5
            + (subtitleOptionsShown ? subtitleReadyListHeight : subtitleCompactHeight)
        readonly property real subtitleBaseHeight: subtitlesTip.implicitHeight + 6 + subtitleModes.implicitHeight
        readonly property real qualityTargetHeight: root.video ? qualityContent.implicitHeight + gap : 0
        readonly property real subtitlesTargetHeight: root.video
            ? subtitleBaseHeight + (MediaData.subsEnabled ? 6 + subtitleAreaHeight : 0) + gap
            : 0
        readonly property real loginTargetY: formatTargetEnd + gap
            + qualityTargetHeight + subtitlesTargetHeight
        readonly property real playlistTargetY: loginTargetY + loginItem.height + gap
        implicitHeight: playlistTargetY + playlistSection.implicitHeight

        // Nothing to choose for an audio track
        Item {
            id: kindBlock
            y: 0
            width: parent.width
            height: optionsPanel.kindTargetHeight
            clip: true
            visible: height > 0.01

            Behavior on height {
                enabled: root.layoutReady
                NumberAnimation {
                    duration: root.resizeDuration
                    easing.type: Easing.BezierSpline
                    easing.bezierCurve: root.resizeCurve
                }
            }

            Segmented {
                id: kindChoice
                visible: !MediaData.audioOnly
                width: parent.width
                model: [{ id: "audio", label: "Audio", icon: "note" },
                        { id: "video", label: "Video", icon: "video" }]
                current: MediaData.dlKind
                onPicked: id => {
                    MediaData.setKind(id)
                    if (id === "video" && MediaData.subsEnabled)
                        MediaData.ensureSubtitleOptions()
                }
            }
        }

        Column {
            id: formatSection
            y: kindBlock.height
            width: parent.width
            spacing: 6

            TipLabel {
                host: root
                text: "Format"
                tip: "Audio formats save one audio file; video formats choose the video's container."
            }
            Segmented {
                width: parent.width
                model: root.options(root.video ? MediaData.videoFormats : MediaData.audioFormats,
                                    v => v)
                current: MediaData.dlFormat
                onPicked: id => MediaData.setFormat(id)
            }
        }

        Item {
            id: qualityBlock
            y: formatSection.y + formatSection.height + optionsPanel.gap
            width: parent.width
            height: optionsPanel.qualityTargetHeight
            clip: true
            visible: height > 0.01
            opacity: root.video ? 1 : 0
            enabled: root.video

            Behavior on height {
                enabled: root.layoutReady
                NumberAnimation {
                    duration: root.resizeDuration
                    easing.type: Easing.BezierSpline
                    easing.bezierCurve: root.resizeCurve
                }
            }
            Behavior on opacity {
                enabled: root.layoutReady
                NumberAnimation { duration: 160; easing.type: Easing.OutCubic }
            }

            Column {
                id: qualityContent
                y: 0
                width: parent.width
                spacing: 6

                TipLabel {
                    host: root
                    text: "Quality"
                    tip: "The highest video height to download. Best keeps the highest quality the source offers."
                }
                Segmented {
                    width: parent.width
                    model: root.options(MediaData.videoQualities,
                                        v => v === "best" ? "Best" : v + "p")
                    current: MediaData.dlQuality
                    onPicked: id => MediaData.setQuality(id)
                }
            }
        }

        Item {
            id: subtitlesBlock
            y: qualityBlock.y + qualityBlock.height
            width: parent.width
            height: optionsPanel.subtitlesTargetHeight
            clip: true
            visible: height > 0.01
            opacity: root.video ? 1 : 0
            enabled: root.video

            Behavior on height {
                enabled: root.layoutReady
                NumberAnimation {
                    duration: root.resizeDuration
                    easing.type: Easing.BezierSpline
                    easing.bezierCurve: root.resizeCurve
                }
            }
            Behavior on opacity {
                enabled: root.layoutReady
                NumberAnimation { duration: 160; easing.type: Easing.OutCubic }
            }

            TipLabel {
                id: subtitlesTip
                y: 0
                host: root
                text: "Subtitles"
                tip: "Standalone file saves subtitles as .srt files beside the video. Attached to video embeds soft subtitle tracks in the video and keeps a copy beside it for the offline player. Automatic captions are used when no manual subtitle exists."
            }
            Segmented {
                id: subtitleModes
                y: subtitlesTip.implicitHeight + 6
                width: parent.width
                model: [{ id: "off", label: "Off" },
                        { id: "file", label: "Standalone file" },
                        { id: "attach", label: "Attached to video" }]
                current: MediaData.subsMode
                onPicked: id => {
                    MediaData.setSubs(id)
                    if (id !== "off")
                        MediaData.ensureSubtitleOptions()
                }
            }

            // Subtitle area: compact while fetching or when there is nothing
            // to choose, then it grows to fit the fetched chips (capped and
            // scrollable). Its slot height is derived from the animated
            // section height, so it opens/closes on the same curve as the
            // sections below it instead of reserving blank space up front.
            Item {
                id: subtitleAreaSlot
                y: optionsPanel.subtitleBaseHeight
                width: parent.width
                height: Math.max(0, subtitlesBlock.height
                    - optionsPanel.subtitleBaseHeight - optionsPanel.gap)
                clip: true
                visible: height > 0.01
                enabled: root.video && MediaData.subsEnabled && height >= full - 0.5
                readonly property real full: 6 + optionsPanel.subtitleAreaHeight

                Item {
                    y: 6 * Math.min(1, subtitleAreaSlot.height / subtitleAreaSlot.full)
                    width: parent.width
                    height: optionsPanel.subtitleAreaHeight

                    TipLabel {
                        id: availableLabel
                        anchors { left: parent.left; right: parent.right; top: parent.top }
                        host: root
                        text: "Available subtitles"
                        tip: "The subtitle tracks this video actually offers. Manual subtitles are preferred; automatic captions are marked auto."
                    }

                    Item {
                        anchors {
                            left: parent.left
                            right: parent.right
                            top: availableLabel.bottom
                            topMargin: 5
                            bottom: parent.bottom
                        }

                        Row {
                            visible: MediaData.subtitleOptionsState === "loading"
                            anchors { left: parent.left; top: parent.top; topMargin: 6 }
                            spacing: 7
                            height: 16

                            DotsSpinner {
                                anchors.verticalCenter: parent.verticalCenter
                                running: parent.visible
                            }
                            Label {
                                anchors.verticalCenter: parent.verticalCenter
                                text: "Fetching subtitles"
                            }
                        }
                        TipLabel {
                            visible: MediaData.subtitleOptionsState === "error"
                            anchors { left: parent.left; top: parent.top; topMargin: 6 }
                            host: root
                            text: "Could not load subtitles"
                            tip: MediaData.subtitleOptionsError
                        }
                        Label {
                            visible: MediaData.subtitleOptionsState === "ready"
                                && MediaData.subtitleLanguageOptions.length === 0
                            anchors { left: parent.left; top: parent.top; topMargin: 9 }
                            text: "No subtitles available"
                        }
                        TipLabel {
                            visible: MediaData.subtitleOptionsState === "idle"
                            anchors { left: parent.left; top: parent.top; topMargin: 6 }
                            host: root
                            text: "Subtitles unavailable"
                            tip: "Available subtitles are checked when the video's page is open."
                        }

                        Flickable {
                            id: subtitleScroll
                            visible: MediaData.subtitleOptionsState === "ready"
                                && MediaData.subtitleLanguageOptions.length > 0
                            anchors.fill: parent
                            contentWidth: width
                            contentHeight: subtitleFlow.implicitHeight
                            clip: true
                            boundsBehavior: Flickable.StopAtBounds
                            flickableDirection: Flickable.VerticalFlick

                            Flow {
                                id: subtitleFlow
                                width: subtitleScroll.width
                                spacing: 5

                                Repeater {
                                    model: MediaData.subtitleLanguageOptions

                                    delegate: Chip {
                                        required property var modelData
                                        label: modelData.name + (modelData.auto ? " · auto" : "")
                                        selected: MediaData.subLangSelected(modelData.code)
                                        onClicked: MediaData.toggleSubLang(modelData.code)
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }

        // Browser login switch
        Item {
            id: loginItem
            y: subtitlesBlock.y + subtitlesBlock.height
            width: parent.width
            height: 34

            Row {
                anchors.verticalCenter: parent.verticalCenter
                spacing: 6

                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    text: "Use browser login"
                    color: Theme.text
                    font.family: Theme.font
                    font.pixelSize: 12 * Theme.fontScale
                }
                InfoDot {
                    anchors.verticalCenter: parent.verticalCenter
                    host: root
                    tip: "Uses the logged-in browser profile for private or age-limited media."
                }
            }

            Rectangle {
                anchors { right: parent.right; verticalCenter: parent.verticalCenter }
                width: 40
                height: 24
                radius: 12
                color: MediaData.useCookies ? Theme.accent : "#33FFFFFF"

                Behavior on color { ColorAnimation { duration: 140 } }

                Rectangle {
                    x: MediaData.useCookies ? 18 : 2
                    y: 2
                    width: 20
                    height: 20
                    radius: 10
                    color: "#FFFFFF"

                    Behavior on x { NumberAnimation { duration: 160; easing.type: Easing.OutCubic } }
                }

                MouseArea {
                    anchors.fill: parent
                    cursorShape: Qt.PointingHandCursor
                    onClicked: {
                        MediaData.setCookies(!MediaData.useCookies)
                        if (root.video && MediaData.subsEnabled)
                            MediaData.ensureSubtitleOptions()
                    }
                }
            }
        }

        // A download can be assigned to any number of user-created playlists.
        Item {
            id: playlistSection
            y: loginItem.y + loginItem.height + optionsPanel.gap
            width: parent.width
            readonly property int gap: 6
            readonly property real flowY: playlistTip.implicitHeight + gap
            readonly property real inputY: flowY + tagFlow.implicitHeight + gap
            implicitHeight: inputY + tagInputRow.height

            TipLabel {
                id: playlistTip
                y: 0
                host: root
                text: "Add to playlists"
                tip: "Create a playlist tag here or in Downloads. The download is added to every selected playlist."
            }

            Flow {
                id: tagFlow
                y: playlistSection.flowY
                width: parent.width
                spacing: 5
                clip: true
                height: implicitHeight

                // Grow the clipped flow into place so newly wrapped rows are
                // revealed as the input row below makes room for them.
                Behavior on height {
                    enabled: root.layoutReady
                    NumberAnimation {
                        duration: root.resizeDuration
                        easing.type: Easing.BezierSpline
                        easing.bezierCurve: root.resizeCurve
                    }
                }

                Repeater {
                    model: MediaData.customTags
                    delegate: Chip {
                        required property var modelData
                        label: modelData
                        icon: "tag"
                        selected: MediaData.downloadTagSelection.indexOf(modelData) >= 0
                        onClicked: MediaData.toggleDownloadTag(modelData)
                    }
                }
            }

            Row {
                id: tagInputRow
                y: playlistSection.inputY
                width: parent.width
                spacing: 8

                Behavior on y {
                    enabled: root.layoutReady
                    NumberAnimation {
                        duration: root.resizeDuration
                        easing.type: Easing.BezierSpline
                        easing.bezierCurve: root.resizeCurve
                    }
                }

                Rectangle {
                    width: parent.width - addTagButton.width - 8
                    height: 32
                    radius: 9
                    color: Theme.surface
                    border.width: 1
                    border.color: tagNameInput.activeFocus ? Theme.accent : Theme.border

                    TextInput {
                        id: tagNameInput
                        anchors { fill: parent; leftMargin: 10; rightMargin: 8 }
                        verticalAlignment: TextInput.AlignVCenter
                        color: Theme.text
                        selectionColor: Theme.accent
                        selectedTextColor: "#FFFFFF"
                        font.family: Theme.font
                        font.pixelSize: 11 * Theme.fontScale
                        maximumLength: 32
                        clip: true
                        Keys.onReturnPressed: root.createAndAssignTag()
                        Keys.onEnterPressed: root.createAndAssignTag()

                        Text {
                            anchors.fill: parent
                            verticalAlignment: Text.AlignVCenter
                            text: "Create playlist tag"
                            color: Theme.textMuted
                            font.family: Theme.font
                            font.pixelSize: 11 * Theme.fontScale
                            visible: tagNameInput.text === "" && !tagNameInput.activeFocus
                        }
                    }
                }

                Button {
                    id: addTagButton
                    kind: "tonal"
                    icon: "plus"
                    label: "Add"
                    enabled: tagNameInput.text.trim() !== ""
                    onClicked: root.createAndAssignTag()
                }
            }
        }
    }

    // ---- live state and actions ---------------------------------------------
    // Compact status row: the full explanation is in its tooltip.
    Rectangle {
        id: statusPanel
        x: 16
        width: parent.width - 32
        y: optionsPanel.y + optionsPanel.implicitHeight + 12
        implicitHeight: 46
        height: implicitHeight
        radius: 12
        color: Theme.surface

        Behavior on y {
            enabled: root.layoutReady
            NumberAnimation {
                duration: root.resizeDuration
                easing.type: Easing.BezierSpline
                easing.bezierCurve: root.resizeCurve
            }
        }

        Row {
            id: statusHeader
            anchors {
                left: parent.left
                right: parent.right
                verticalCenter: parent.verticalCenter
                leftMargin: 14
                rightMargin: 14
            }
            spacing: 6

            Text {
                width: parent.width - statusInfo.width - 6
                text: MediaData.downloadStatusTitle(root.job)
                color: Theme.text
                font.family: Theme.font
                font.pixelSize: 13 * Theme.fontScale
                font.weight: Font.DemiBold
                wrapMode: Text.NoWrap
                elide: Text.ElideRight
                maximumLineCount: 1
            }
            InfoDot {
                id: statusInfo
                anchors.verticalCenter: parent.verticalCenter
                host: root
                readonly property bool hasLog: MediaData.downloadLogFor(root.job) !== ""
                tip: MediaData.downloadStatusText(root.job)
                    + (hasLog ? "\n\nClick the info icon to copy the download log." : "")
                clickable: hasLog
                onClicked: {
                    if (!MediaData.copyDownloadLog(root.job))
                        return
                    statusInfo.copied = true
                    logCopiedTimer.restart()
                    root.showTip(statusInfo, "Download log copied to clipboard.")
                }
            }
        }

        Timer {
            id: logCopiedTimer
            interval: 1600
            onTriggered: statusInfo.copied = false
        }
    }

    Column {
        id: actionsPanel
        x: 16
        width: parent.width - 32
        // Derived from the final options height, not statusPanel.y, so both
        // panels run their own matching animation from the same starting y
        // instead of one chasing the other frame by frame.
        y: optionsPanel.y + optionsPanel.implicitHeight + 12 + statusPanel.height + 12
        spacing: 8

        Behavior on y {
            enabled: root.layoutReady
            NumberAnimation {
                duration: root.resizeDuration
                easing.type: Easing.BezierSpline
                easing.bezierCurve: root.resizeCurve
            }
        }

        // One stable-height slot holds the idle Download button, the active
        // job row or the fallback choices. They cross-fade in place, so
        // pressing Download, pausing or resuming never resizes or shifts the
        // rest of the page.
        Item {
            id: actionSlot
            width: parent.width
            height: root.actionSlotTargetHeight
            clip: true

            Behavior on height {
                enabled: root.layoutReady
                NumberAnimation {
                    duration: root.resizeDuration
                    easing.type: Easing.BezierSpline
                    easing.bezierCurve: root.resizeCurve
                }
            }

            Button {
                id: downloadButton
                anchors { left: parent.left; right: parent.right; top: parent.top }
                enabled: root.job === null && MediaData.optionsId !== ""
                opacity: root.job === null ? (downloadButton.enabled ? 1 : 0.4) : 0
                visible: opacity > 0.01
                icon: MediaData.localFile !== "" ? "check" : "download"
                label: MediaData.localFile !== "" ? "Saved, download again" : "Download"

                Behavior on opacity {
                    NumberAnimation { duration: 160; easing.type: Easing.OutCubic }
                }
                onClicked: MediaData.download()
            }

            JobRow {
                id: jobRow
                anchors { left: parent.left; right: parent.right; top: parent.top }
                readonly property bool shown: root.job !== null && root.job.state !== "ask"
                job: root.job
                enabled: shown
                visible: opacity > 0.01
                opacity: shown ? 1 : 0
                scale: shown ? 1 : 0.985

                Behavior on opacity {
                    NumberAnimation { duration: 170; easing.type: Easing.OutCubic }
                }
                Behavior on scale {
                    NumberAnimation { duration: 170; easing.type: Easing.OutCubic }
                }
            }

            // The direct download failed. Searching other sites for a similar
            // upload only happens if it is allowed here.
            Item {
                id: askChoices
                anchors { left: parent.left; right: parent.right; top: parent.top }
                height: askColumn.implicitHeight
                readonly property bool shown: root.asking
                enabled: shown
                visible: opacity > 0.01
                opacity: shown ? 1 : 0
                scale: shown ? 1 : 0.985

                Behavior on opacity {
                    NumberAnimation { duration: 170; easing.type: Easing.OutCubic }
                }
                Behavior on scale {
                    NumberAnimation { duration: 170; easing.type: Easing.OutCubic }
                }

                Column {
                    id: askColumn
                    width: parent.width
                    spacing: 8

                    Row {
                        width: parent.width
                        spacing: 8

                        Button {
                            width: (parent.width - 8) / 2
                            icon: "retry"
                            label: "Retry original"
                            onClicked: MediaData.resumeJob(root.job.id)
                        }
                        Button {
                            width: (parent.width - 8) / 2
                            icon: "close"
                            label: "Don't search"
                            onClicked: MediaData.declineSimilar(root.job.id)
                        }
                    }
                    Button {
                        width: parent.width
                        kind: "primary"
                        icon: "search"
                        label: "Search for a similar upload"
                        onClicked: MediaData.approveSimilar(root.job.id)
                    }
                }
            }
        }

        Row {
            id: bottomActions
            width: parent.width
            spacing: 8

            Button {
                width: (parent.width - 8) / 2
                icon: "list"
                label: "Downloads"
                onClicked: root.showLibrary()
            }
            Button {
                width: (parent.width - 8) / 2
                icon: "folder"
                label: "Open folder"
                onClicked: MediaData.openFolder()
            }
        }
    }

    // Shared description bubble, drawn over the sheet so tooltips never add
    // to its layout height.
    Rectangle {
        id: tipBubble
        z: 100
        visible: opacity > 0.01
        opacity: root.tipOwner ? 1 : 0
        width: Math.min(300, tipMetrics.width + 26)
        height: tipLabel.implicitHeight + 18
        radius: 10
        color: "#F2101216"
        border.width: 1
        border.color: "#2EFFFFFF"

        Behavior on opacity { NumberAnimation { duration: 120; easing.type: Easing.OutCubic } }

        TextMetrics {
            id: tipMetrics
            font.family: Theme.font
            font.pixelSize: 10 * Theme.fontScale
            text: root.tipText
        }
        Text {
            id: tipLabel
            x: 13
            y: 9
            width: parent.width - 26
            text: root.tipText
            color: "#DDE1E8"
            font.family: Theme.font
            font.pixelSize: 10 * Theme.fontScale
            wrapMode: Text.WordWrap
            renderType: Text.NativeRendering
        }
    }
}
