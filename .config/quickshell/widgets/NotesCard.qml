import QtQuick
import ".."

// A single-surface Markdown note editor.
// The block under the caret exposes its Markdown source while it is being
// edited; every other block is rendered in place. This mirrors the core
// interaction of Obsidian Live Preview without a second preview pane.
Rectangle {
    id: card

    property bool active: false
    property bool editorFocused: false
    property int editingIndex: -1
    property bool loadingBlocks: false
    property bool reflowScheduled: false
    property string markdownValue: ""

    // Keep the popup open while a note block owns keyboard focus.
    readonly property bool typing: active && editorFocused

    signal closeRequested()

    implicitWidth: 380
    implicitHeight: 300
    radius: 18
    color: Theme.bg
    border.width: 1
    border.color: Theme.border

    ListModel {
        id: noteBlocks
    }

    function splitIntoBlocks(value) {
        // Split at Markdown paragraph boundaries and ATX headings, while
        // keeping fenced code blocks intact. All original bytes stay in the
        // resulting blocks so saving never rewrites the Markdown source.
        const result = []
        const source = String(value || "")
        let blockStart = 0
        let blankStart = -1
        let blankEnd = -1
        let inFence = false
        let fenceCharacter = ""
        let fenceLength = 0
        let lineStart = 0

        while (lineStart < source.length) {
            const newlineAt = source.indexOf("\n", lineStart)
            const lineEnd = newlineAt < 0 ? source.length : newlineAt
            const nextLineStart = newlineAt < 0 ? source.length : newlineAt + 1
            const line = source.slice(lineStart, lineEnd).replace(/\r$/, "")
            const wasInFence = inFence
            const fenceMatch = line.match(/^\s{0,3}(`{3,}|~{3,})/)

            if (inFence) {
                if (fenceMatch
                        && fenceMatch[1].charAt(0) === fenceCharacter
                        && fenceMatch[1].length >= fenceLength
                        && /^\s*$/.test(line.slice(fenceMatch[0].length))) {
                    inFence = false
                }
            } else if (fenceMatch) {
                inFence = true
                fenceCharacter = fenceMatch[1].charAt(0)
                fenceLength = fenceMatch[1].length
            }

            const isHeading = !wasInFence && !fenceMatch
                && /^\s{0,3}#{1,6}(?:\s|$)/.test(line)

            if (isHeading) {
                if (blankStart >= 0) {
                    result.push({ markdownSource: source.slice(blockStart, blankEnd) })
                    blockStart = blankEnd
                    blankStart = -1
                    blankEnd = -1
                }
                if (lineStart > blockStart) {
                    result.push({ markdownSource: source.slice(blockStart, lineStart) })
                    blockStart = lineStart
                }

                // Keep following blank lines attached to the heading. The
                // next paragraph can then become the active block immediately.
                let headingEnd = nextLineStart
                while (headingEnd < source.length) {
                    const blankNewline = source.indexOf("\n", headingEnd)
                    const blankLineEnd = blankNewline < 0 ? source.length : blankNewline
                    const blankLine = source.slice(headingEnd, blankLineEnd).replace(/\r$/, "")
                    if (blankLine.trim().length !== 0)
                        break
                    headingEnd = blankNewline < 0 ? source.length : blankNewline + 1
                }

                result.push({ markdownSource: source.slice(blockStart, headingEnd) })
                blockStart = headingEnd
                if (newlineAt < 0)
                    break
                lineStart = headingEnd
                continue
            }

            const isBlankSeparator = !wasInFence && !fenceMatch
                && line.trim().length === 0 && lineStart > blockStart

            if (isBlankSeparator) {
                if (blankStart < 0)
                    blankStart = Math.max(blockStart, lineStart - 1)
                blankEnd = nextLineStart
            } else if (blankStart >= 0) {
                result.push({ markdownSource: source.slice(blockStart, blankEnd) })
                blockStart = blankEnd
                blankStart = -1
                blankEnd = -1
            }

            if (newlineAt < 0)
                break
            lineStart = nextLineStart
        }

        if (blankStart >= 0) {
            result.push({ markdownSource: source.slice(blockStart, blankEnd) })
            blockStart = blankEnd
        }

        result.push({ markdownSource: source.slice(blockStart) })
        return result
    }

    function serializedText() {
        let result = ""
        for (let i = 0; i < noteBlocks.count; ++i) {
            const block = noteBlocks.get(i)
            result += block.markdownSource
        }
        return result
    }

    function loadBlocks(value) {
        markdownValue = String(value || "")
        loadingBlocks = true
        editingIndex = -1
        editorFocused = false
        noteBlocks.clear()

        const parsed = splitIntoBlocks(value)
        for (let i = 0; i < parsed.length; ++i)
            noteBlocks.append(parsed[i])

        loadingBlocks = false
    }

    function updateBlock(index, value, cursorPosition) {
        if (loadingBlocks || index < 0 || index >= noteBlocks.count)
            return

        noteBlocks.setProperty(index, "markdownSource", value)
        const fullText = serializedText()
        markdownValue = fullText
        NoteData.edit(fullText)

        // If the user creates or removes a blank-line paragraph boundary,
        // rebuild the block list after the current key event. The absolute
        // cursor offset is used to restore the caret into the correct block.
        const parsed = splitIntoBlocks(fullText)
        if (parsed.length !== noteBlocks.count && !reflowScheduled) {
            let absoluteCursor = Math.max(0, cursorPosition)
            for (let i = 0; i < index; ++i)
                absoluteCursor += noteBlocks.get(i).markdownSource.length

            reflowScheduled = true
            Qt.callLater(function() {
                reflowScheduled = false
                if (card.active)
                    card.reflowBlocks(serializedText(), absoluteCursor)
            })
        }
    }

    function reflowBlocks(value, absoluteCursor) {
        markdownValue = value
        const parsed = splitIntoBlocks(value)
        let targetIndex = parsed.length - 1
        let targetCursor = parsed[targetIndex].markdownSource.length
        let start = 0

        for (let i = 0; i < parsed.length; ++i) {
            const blockLength = parsed[i].markdownSource.length
            const end = start + blockLength
            if (absoluteCursor < end || (i === parsed.length - 1 && absoluteCursor <= end)) {
                targetIndex = i
                targetCursor = Math.max(0, Math.min(blockLength, absoluteCursor - start))
                break
            }
            start = end
        }

        loadingBlocks = true
        editingIndex = -1
        editorFocused = false
        noteBlocks.clear()
        for (let i = 0; i < parsed.length; ++i)
            noteBlocks.append(parsed[i])
        loadingBlocks = false

        editingIndex = targetIndex
        Qt.callLater(function() {
            if (!card.active || card.editingIndex !== targetIndex)
                return
            const blockItem = blockRepeater.itemAt(targetIndex)
            if (blockItem)
                blockItem.focusEditor(targetCursor, 0, false)
        })
    }

    function beginEditing(index, x, y, usePoint) {
        if (index < 0 || index >= noteBlocks.count)
            return

        editingIndex = index
        Qt.callLater(function() {
            if (!card.active || card.editingIndex !== index)
                return
            const blockItem = blockRepeater.itemAt(index)
            if (!blockItem)
                return
            blockItem.focusEditor(x, y, usePoint)
        })
    }

    function reset() {
        if (typing)
            return

        const source = NoteData.dirty ? NoteData.pending : NoteData.text
        loadBlocks(source)

        if (active && noteBlocks.count > 0) {
            const lastIndex = noteBlocks.count - 1
            beginEditing(lastIndex, -1, 0, false)
        }
    }

    Connections {
        target: NoteData
        function onReadyChanged() {
            if (NoteData.ready)
                card.reset()
        }
    }

    onActiveChanged: {
        if (active) {
            reset()
        } else {
            editingIndex = -1
            editorFocused = false
            NoteData.flush()
        }
    }

    Component.onCompleted: reset()

    Shortcut {
        sequence: "Escape"
        enabled: card.active
        onActivated: {
            NoteData.flush()
            card.closeRequested()
        }
    }

    Text {
        x: 22
        y: 13
        text: "NOTE"
        color: Theme.textMuted
        opacity: 0.75
        font.family: Theme.font
        font.pixelSize: 10
        font.weight: Font.DemiBold
        font.letterSpacing: 1.1
    }

    // One scrollable document. Every paragraph is either the active source
    // editor or its formatted Markdown rendering, never both at once.
    Flickable {
        id: noteScroll

        x: 22
        y: 42
        width: parent.width - 40
        height: Math.max(80, card.height - 82)
        contentWidth: width
        contentHeight: Math.max(height, noteColumn.implicitHeight + 8)
        clip: true
        boundsBehavior: Flickable.StopAtBounds
        flickableDirection: Flickable.VerticalFlick

        Column {
            id: noteColumn
            width: noteScroll.width - 12
            spacing: 9

            Repeater {
                id: blockRepeater
                model: noteBlocks

                delegate: Item {
                    id: blockItem

                    required property int index
                    required property string markdownSource

                    readonly property bool isEditing: card.editingIndex === index

                    width: noteColumn.width
                    height: isEditing
                        ? Math.max(24, editor.contentHeight + 6)
                        : Math.max(20, rendered.implicitHeight)

                    function focusEditor(x, y, usePoint) {
                        editor.forceActiveFocus()
                        if (usePoint) {
                            editor.cursorPosition = Math.max(0, Math.min(editor.length, editor.positionAt(x, y)))
                        } else {
                            const requested = x < 0 ? editor.length : x
                            editor.cursorPosition = Math.max(0, Math.min(editor.length, requested))
                        }
                        Qt.callLater(keepCaretVisible)
                    }

                    function keepCaretVisible() {
                        if (!editor.activeFocus)
                            return
                        const caret = editor.cursorRectangle
                        const top = blockItem.y + caret.y
                        const bottom = top + caret.height
                        if (top < noteScroll.contentY)
                            noteScroll.contentY = Math.max(0, top)
                        else if (bottom > noteScroll.contentY + noteScroll.height)
                            noteScroll.contentY = Math.max(0, bottom - noteScroll.height)
                    }

                    TextEdit {
                        id: editor

                        anchors.left: parent.left
                        anchors.right: parent.right
                        anchors.top: parent.top
                        height: Math.max(24, contentHeight + 6)
                        visible: blockItem.isEditing
                        text: blockItem.markdownSource
                        color: Theme.text
                        selectionColor: Theme.accent
                        selectedTextColor: Theme.text
                        font.family: Theme.font
                        font.pixelSize: 13
                        wrapMode: TextEdit.Wrap
                        selectByMouse: true
                        persistentSelection: false
                        tabStopDistance: 28
                        textFormat: TextEdit.PlainText
                        activeFocusOnPress: true

                        onTextChanged: {
                            if (activeFocus && blockItem.isEditing)
                                card.updateBlock(blockItem.index, text, cursorPosition)
                        }

                        onCursorRectangleChanged: blockItem.keepCaretVisible()

                        onActiveFocusChanged: {
                            card.editorFocused = activeFocus
                            if (!activeFocus && card.editingIndex === blockItem.index) {
                                card.editingIndex = -1
                                NoteData.flush()
                            }
                        }

                        Text {
                            visible: editor.length === 0
                            x: 0
                            y: 0
                            text: "Write something…"
                            color: Theme.textMuted
                            opacity: 0.55
                            font: editor.font
                        }
                    }

                    Text {
                        id: rendered

                        anchors.left: parent.left
                        anchors.right: parent.right
                        anchors.top: parent.top
                        visible: !blockItem.isEditing
                        text: blockItem.markdownSource.length === 0
                            ? (noteBlocks.count === 1 ? "Write something…" : "")
                            : blockItem.markdownSource
                        color: blockItem.markdownSource.length === 0 ? Theme.textMuted : Theme.text
                        opacity: blockItem.markdownSource.length === 0 ? 0.55 : 1
                        linkColor: Theme.accent
                        font.family: Theme.font
                        font.pixelSize: 13
                        wrapMode: Text.Wrap
                        textFormat: Text.MarkdownText
                        onLinkActivated: link => Qt.openUrlExternally(link)
                    }

                    // This hit target exists only while the block is rendered.
                    // It turns that same block into the editor at the clicked
                    // location; links still open normally.
                    MouseArea {
                        anchors.fill: rendered
                        visible: !blockItem.isEditing
                        acceptedButtons: Qt.LeftButton
                        cursorShape: Qt.IBeamCursor
                        onClicked: mouse => {
                            const link = rendered.linkAt(mouse.x, mouse.y)
                            if (link.length > 0)
                                Qt.openUrlExternally(link)
                            else
                                card.beginEditing(index, mouse.x, mouse.y, true)
                        }
                    }
                }
            }
        }
    }

    // A slim scrollbar for longer notes, sharing the same single document area.
    Item {
        id: scrollIndicator

        readonly property bool needed: noteScroll.contentHeight > noteScroll.height + 1
        readonly property real travel: Math.max(0, track.height - thumb.height)

        visible: needed
        x: parent.width - 13
        y: noteScroll.y
        width: 7
        height: noteScroll.height

        Rectangle {
            id: track
            anchors { horizontalCenter: parent.horizontalCenter; top: parent.top; bottom: parent.bottom }
            width: 3
            radius: 1.5
            color: Theme.textMuted
            opacity: 0.16
        }

        Rectangle {
            id: thumb
            anchors.horizontalCenter: parent.horizontalCenter
            width: scrollMouse.containsMouse || scrollMouse.pressed ? 6 : 4
            height: Math.max(28, track.height * (noteScroll.height / noteScroll.contentHeight))
            radius: width / 2
            color: Theme.text
            opacity: scrollMouse.pressed ? 0.7 : scrollMouse.containsMouse || noteScroll.moving ? 0.55 : 0.32
            y: noteScroll.contentHeight > noteScroll.height
                ? scrollIndicator.travel * (noteScroll.contentY / (noteScroll.contentHeight - noteScroll.height)) : 0

            Behavior on width { NumberAnimation { duration: 100 } }
            Behavior on opacity { NumberAnimation { duration: 140 } }
        }

        MouseArea {
            id: scrollMouse
            anchors.fill: parent
            hoverEnabled: true
            preventStealing: true

            function scrollTo(my) {
                if (scrollIndicator.travel <= 0)
                    return
                const fraction = Math.max(0, Math.min(1, (my - thumb.height / 2) / scrollIndicator.travel))
                noteScroll.contentY = fraction * (noteScroll.contentHeight - noteScroll.height)
            }

            onPressed: mouse => scrollTo(mouse.y)
            onPositionChanged: mouse => {
                if (pressed)
                    scrollTo(mouse.y)
            }
        }
    }

    // Footer: save state and word count are based on the original Markdown.
    Item {
        anchors { left: parent.left; right: parent.right; bottom: parent.bottom }
        height: 34

        Rectangle {
            id: dot
            anchors { left: parent.left; leftMargin: 22; verticalCenter: parent.verticalCenter }
            width: 5
            height: 5
            radius: 2.5
            color: NoteData.dirty ? Theme.warning : Theme.textMuted
            opacity: NoteData.dirty ? 0.8 : (card.markdownValue.length === 0 ? 0 : 0.35)
            Behavior on opacity { NumberAnimation { duration: 240 } }
            Behavior on color { ColorAnimation { duration: 240 } }
        }

        Text {
            anchors { left: dot.right; leftMargin: 8; verticalCenter: parent.verticalCenter }
            text: NoteData.dirty ? "Saving…" : "Saved"
            color: Theme.textMuted
            font.family: Theme.font
            font.pixelSize: 10
            opacity: card.markdownValue.length === 0 ? 0 : 0.5
            Behavior on opacity { NumberAnimation { duration: 240 } }
        }

        Text {
            anchors { right: parent.right; rightMargin: 22; verticalCenter: parent.verticalCenter }
            readonly property int words: {
                const value = card.markdownValue.trim()
                return value === "" ? 0 : value.split(/\s+/).length
            }
            text: words === 1 ? "1 word" : words + " words"
            color: Theme.textMuted
            font.family: Theme.font
            font.pixelSize: 10
            opacity: words === 0 ? 0 : 0.5
            Behavior on opacity { NumberAnimation { duration: 240 } }
        }
    }
}
