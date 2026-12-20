import QtQuick
import "MarkdownLive.js" as MarkdownLive
import "../../common"

// A single-surface Markdown note editor in the style of Obsidian's Live
// Preview. Formatting appears while you type: as soon as `**sad**` is closed,
// "sad" turns bold. The syntax characters stay in the text (so the saved
// note is exactly what was typed) but are dimmed while the caret is on that
// piece of formatting and hidden when it is not. Blocks the caret is not in
// are drawn with the same styling, so nothing jumps when you click into one.
Rectangle {
    id: card

    property bool active: false
    property bool editorFocused: false
    property int editingIndex: -1
    property bool loadingBlocks: false
    property bool reflowScheduled: false
    property string markdownValue: ""
    // Live styling needs the editor to hold rich text. If a block ever comes
    // back from it with different characters than were put in, this goes
    // false and the editor falls back to plain Markdown source, so a note can
    // never be altered by the styling.
    property bool richOk: true
    // The size of the note's text. Headings are sized from it in MarkdownLive.js.
    readonly property real bodySize: NoteData.fontSize

    // Colours handed to the Markdown renderer as plain "#rrggbb" strings.
    readonly property var palette: ({
        text: String(Theme.text),
        muted: String(Theme.textMuted),
        accent: String(Theme.accent),
        bg: String(Theme.bg),
        codeBg: String(Qt.tint(Theme.bg, Theme.alpha("#FFFFFF", 0.10))),
        markBg: String(Qt.tint(Theme.bg, Theme.alpha(Theme.warning, 0.32)))
    })

    // Undo history for the whole note. The editor swaps its rich text on
    // every edit, which clears Qt's own undo, so the note keeps its own.
    property var undoStack: []
    property var redoStack: []
    property string histText: ""
    property int histCursor: 0
    property double histTime: 0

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
                && /^\s{0,3}#{1,6}[ \t]/.test(line)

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

        // Only open a fresh empty block at the end when the text really ends
        // in a line break. A heading typed at the very end of the note stays
        // the block being edited, so the caret does not jump away from it.
        if (blockStart < source.length || result.length === 0 || source.charAt(source.length - 1) === "\n")
            result.push({ markdownSource: source.slice(blockStart) })
        return result
    }

    function html(source, caret, display) {
        return MarkdownLive.toHtml(source, caret, palette, { links: display, dropTrailing: display,
                                                     scale: bodySize / NoteData.defaultFontSize })
    }

    function disableRich() {
        if (!richOk) {
            return
        }
        console.warn("NotesCard: live Markdown styling changed the text, falling back to plain editing")
        richOk = false
    }

    function recordEdit(value, absoluteCursor) {
        const now = Date.now()
        // Typing in one burst is one undo step.
        if (now - histTime > 700) {
            undoStack.push({ text: histText, cursor: histCursor })
            if (undoStack.length > 200)
                undoStack.shift()
        }
        redoStack = []
        histText = value
        histCursor = absoluteCursor
        histTime = now
    }

    function applyHistory(entry) {
        histText = entry.text
        histCursor = entry.cursor
        histTime = 0
        markdownValue = entry.text
        NoteData.edit(entry.text)
        reflowBlocks(entry.text, entry.cursor)
    }

    function undo() {
        if (undoStack.length === 0)
            return
        redoStack.push({ text: histText, cursor: histCursor })
        applyHistory(undoStack.pop())
    }

    function redo() {
        if (redoStack.length === 0)
            return
        undoStack.push({ text: histText, cursor: histCursor })
        applyHistory(redoStack.pop())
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

        undoStack = []
        redoStack = []
        histText = markdownValue
        histCursor = 0
        histTime = 0
    }

    function updateBlock(index, value, cursorPosition) {
        if (loadingBlocks || index < 0 || index >= noteBlocks.count)
            return

        noteBlocks.setProperty(index, "markdownSource", value)
        const fullText = serializedText()
        markdownValue = fullText
        NoteData.edit(fullText)

        let editCursor = Math.max(0, cursorPosition)
        for (let b = 0; b < index; ++b)
            editCursor += noteBlocks.get(b).markdownSource.length
        recordEdit(fullText, editCursor)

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

    // Offset of the first character of block `index` in the whole note.
    function blockOffset(index) {
        let offset = 0
        for (let i = 0; i < index && i < noteBlocks.count; ++i)
            offset += noteBlocks.get(i).markdownSource.length
        return offset
    }

    // Moves the caret into a neighbouring block. Going back puts it at the
    // end of that block's text, in front of the line break that ends it.
    function moveToBlock(index, atEnd) {
        if (index < 0 || index >= noteBlocks.count)
            return false
        const source = noteBlocks.get(index).markdownSource
        let position = 0
        if (atEnd)
            position = source.charAt(source.length - 1) === "\n" ? source.length - 1 : source.length
        beginEditing(index, position, 0, false)
        return true
    }

    // Backspace at the very start of a block: remove the line break that
    // ends the block before it, which joins the two and puts the caret at
    // the join. This is how you get back out of a freshly opened block.
    function joinWithPrevious(index) {
        const offset = blockOffset(index)
        if (index <= 0 || offset <= 0)
            return false
        const full = serializedText()
        const joined = full.slice(0, offset - 1) + full.slice(offset)
        markdownValue = joined
        NoteData.edit(joined)
        recordEdit(joined, offset - 1)
        reflowBlocks(joined, offset - 1)
        return true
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
        font.hintingPreference: Font.PreferDefaultHinting
        renderType: Text.NativeRendering
        x: 22
        y: 13
        text: "NOTE"
        color: Theme.textMuted
        opacity: 0.75
        font.family: Theme.font
        font.pixelSize: 12 * Theme.fontScale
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
            // Blank lines are part of the blocks and drawn as blank lines,
            // like in Obsidian, so the blocks need no gap of their own.
            spacing: 2

            Repeater {
                id: blockRepeater
                model: noteBlocks

                delegate: Item {
                    id: blockItem

                    required property int index
                    required property string markdownSource

                    readonly property bool isEditing: card.editingIndex === index

                    // The characters the editor held at the last edit, so a
                    // change that came from the editor is not loaded back.
                    property string lastPlain: ""
                    // True while the editor's text is being replaced by us.
                    property bool syncing: false
                    property string appliedHtml: ""
                    property bool restylePending: false

                    // The characters of the editor, without any formatting.
                    function plainText() {
                        return editor.getText(0, editor.length).replace(/[\u2028\u2029]/g, "\n")
                    }

                    // Puts `source` into the editor, styled.
                    function applySource(source, caret) {
                        syncing = true
                        lastPlain = source
                        if (card.richOk) {
                            const markup = card.html(source, caret, false)
                            editor.text = markup
                            appliedHtml = markup
                            if (plainText() !== source) {
                                card.disableRich()
                                editor.text = source
                            }
                        } else {
                            editor.text = source
                        }
                        syncing = false
                    }

                    // Re-styles the block under the caret after an edit or a
                    // caret move, keeping the caret and the selection.
                    function restyle(force) {
                        if (!card.richOk || syncing || !isEditing)
                            return
                        if (editor.inputMethodComposing || press.active) {
                            restylePending = true
                            return
                        }
                        const from = editor.selectionStart
                        const to = editor.selectionEnd
                        const selecting = from !== to
                        if (selecting && force !== true)
                            return

                        restylePending = false
                        const source = plainText()
                        const caret = editor.cursorPosition
                        const markup = card.html(source, caret, false)
                        if (markup === appliedHtml)
                            return

                        syncing = true
                        editor.text = markup
                        appliedHtml = markup
                        if (plainText() !== source) {
                            card.disableRich()
                            editor.text = source
                        }
                        if (selecting) {
                            // Keep which end of the selection the caret is on.
                            if (caret === from)
                                editor.select(to, from)
                            else
                                editor.select(from, to)
                        } else {
                            editor.cursorPosition = caret
                        }
                        syncing = false
                    }

                    Connections {
                        target: card
                        function onBodySizeChanged() { Qt.callLater(blockItem.restyle, true) }
                    }

                    onIsEditingChanged: {
                        if (isEditing)
                            applySource(markdownSource, -1)
                    }

                    onMarkdownSourceChanged: {
                        if (isEditing && markdownSource !== lastPlain)
                            applySource(markdownSource, -1)
                    }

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
                        font.hintingPreference: Font.PreferDefaultHinting
                        renderType: Text.NativeRendering
                        id: editor

                        anchors.left: parent.left
                        anchors.right: parent.right
                        anchors.top: parent.top
                        height: Math.max(24, contentHeight + 6)
                        visible: blockItem.isEditing
                        color: Theme.text
                        selectionColor: Theme.accent
                        selectedTextColor: Theme.text
                        font.family: Theme.font
                        font.pixelSize: card.bodySize * Theme.fontScale
                        wrapMode: TextEdit.Wrap
                        selectByMouse: true
                        persistentSelection: false
                        tabStopDistance: 28
                        textFormat: card.richOk ? TextEdit.RichText : TextEdit.PlainText
                        activeFocusOnPress: true

                        // While a mouse button is down the text must not be
                        // replaced, or a drag selection would be lost.
                        PointHandler {
                            id: press
                            acceptedButtons: Qt.LeftButton
                            onActiveChanged: if (!active && blockItem.restylePending)
                                Qt.callLater(blockItem.restyle, true)
                        }

                        onInputMethodComposingChanged: if (!inputMethodComposing && blockItem.restylePending)
                            Qt.callLater(blockItem.restyle, true)

                        onTextChanged: {
                            if (blockItem.syncing || !activeFocus || !blockItem.isEditing)
                                return
                            const typed = blockItem.plainText()
                            blockItem.lastPlain = typed
                            card.updateBlock(blockItem.index, typed, cursorPosition)
                            // Style it right after this key event has finished.
                            Qt.callLater(blockItem.restyle)
                        }

                        // Moving the caret reveals or hides the syntax
                        // characters of the formatting it touches.
                        onCursorPositionChanged: {
                            if (!blockItem.syncing && blockItem.isEditing)
                                Qt.callLater(blockItem.restyle)
                        }

                        Keys.onPressed: event => {
                            // Leaving a block with the keyboard: every block is
                            // its own editor, so the arrow keys and Backspace
                            // have to hand the caret over at the block edges.
                            if (!(event.modifiers & (Qt.ControlModifier | Qt.ShiftModifier | Qt.AltModifier | Qt.MetaModifier))
                                    && editor.selectionStart === editor.selectionEnd
                                    && !editor.inputMethodComposing) {
                                const atStart = editor.cursorPosition === 0
                                const atEnd = editor.cursorPosition === editor.length
                                const rect = editor.cursorRectangle
                                const onFirstLine = rect.y < rect.height
                                const onLastLine = rect.y + rect.height >= editor.contentHeight - 2
                                let handled = false
                                if (event.key === Qt.Key_Backspace && atStart)
                                    handled = card.joinWithPrevious(blockItem.index)
                                else if ((event.key === Qt.Key_Left && atStart)
                                         || (event.key === Qt.Key_Up && onFirstLine))
                                    handled = card.moveToBlock(blockItem.index - 1, true)
                                else if ((event.key === Qt.Key_Right && atEnd)
                                         || (event.key === Qt.Key_Down && onLastLine))
                                    handled = card.moveToBlock(blockItem.index + 1, false)
                                if (handled) {
                                    event.accepted = true
                                    return
                                }
                            }
                            if (!(event.modifiers & Qt.ControlModifier))
                                return
                            if (event.key === Qt.Key_Z) {
                                if (event.modifiers & Qt.ShiftModifier)
                                    card.redo()
                                else
                                    card.undo()
                                event.accepted = true
                            } else if (event.key === Qt.Key_Y) {
                                card.redo()
                                event.accepted = true
                            }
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
                            renderType: Text.NativeRendering
                            visible: editor.length === 0
                            x: 0
                            y: 0
                            text: "Write something…"
                            color: Theme.textMuted
                            opacity: 0.55
                            font.family: editor.font.family
                            font.pixelSize: editor.font.pixelSize
                            font.weight: editor.font.weight
                            font.hintingPreference: Font.PreferDefaultHinting
                        }
                    }

                    Text {
                        font.hintingPreference: Font.PreferDefaultHinting
                        renderType: Text.NativeRendering
                        id: rendered

                        anchors.left: parent.left
                        anchors.right: parent.right
                        anchors.top: parent.top
                        visible: !blockItem.isEditing
                        text: blockItem.markdownSource.length === 0
                            ? (noteBlocks.count === 1 ? "Write something…" : "")
                            : (card.richOk ? card.html(blockItem.markdownSource, -1, true)
                                           : blockItem.markdownSource)
                        color: blockItem.markdownSource.length === 0 ? Theme.textMuted : Theme.text
                        opacity: blockItem.markdownSource.length === 0 ? 0.55 : 1
                        linkColor: Theme.accent
                        font.family: Theme.font
                        font.pixelSize: card.bodySize * Theme.fontScale
                        wrapMode: Text.Wrap
                        textFormat: blockItem.markdownSource.length === 0 ? Text.PlainText
                            : (card.richOk ? Text.RichText : Text.MarkdownText)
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
            font.hintingPreference: Font.PreferDefaultHinting
            renderType: Text.NativeRendering
            anchors { left: dot.right; leftMargin: 8; verticalCenter: parent.verticalCenter }
            text: NoteData.dirty ? "Saving…" : "Saved"
            color: Theme.textMuted
            font.family: Theme.font
            font.pixelSize: 11 * Theme.fontScale
            opacity: card.markdownValue.length === 0 ? 0 : 0.5
            Behavior on opacity { NumberAnimation { duration: 240 } }
        }

        Text {
            font.hintingPreference: Font.PreferDefaultHinting
            renderType: Text.NativeRendering
            anchors { right: parent.right; rightMargin: 22; verticalCenter: parent.verticalCenter }
            readonly property int words: {
                const value = card.markdownValue.trim()
                return value === "" ? 0 : value.split(/\s+/).length
            }
            text: words === 1 ? "1 word" : words + " words"
            color: Theme.textMuted
            font.family: Theme.font
            font.pixelSize: 11 * Theme.fontScale
            opacity: words === 0 ? 0 : 0.5
            Behavior on opacity { NumberAnimation { duration: 240 } }
        }
    }

    // Ctrl + scroll changes the text size. It sits on top to see the wheel
    // before the Flickable; clicks and plain scrolling pass through.
    MouseArea {
        anchors.fill: parent
        acceptedButtons: Qt.NoButton
        // Touchpads send many small deltas: one step per full wheel notch.
        property real wheelRest: 0
        onWheel: wheel => {
            if (!(wheel.modifiers & Qt.ControlModifier)) {
                wheelRest = 0
                wheel.accepted = false
                return
            }
            wheelRest += wheel.angleDelta.y
            const steps = Math.trunc(wheelRest / 120)
            if (steps === 0)
                return
            wheelRest -= steps * 120
            NoteData.zoom(steps)
            // A smaller text may leave the view past the end of the note.
            Qt.callLater(() => noteScroll.returnToBounds())
        }
    }
}
