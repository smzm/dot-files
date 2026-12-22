import Quickshell
import QtQuick
import QtQuick.Shapes
import "../../common"

// Password card for a `pass` store.
//
//   lock    master password prompt (the passphrase of the store's GPG key)
//   list    password tree, with search, favicons, folders, drag-to-move, copy
//   otp     one-time codes of the entries that have an otpauth:// link
//   detail  one entry: user, password, link, code, notes; edit and delete
//   edit    add a new entry or change one (also renames it)
//   settings backup and restore of the store and its GPG keys
//
// Pages cross-fade and slide a little in the direction of travel. The card
// is taller once unlocked; the shared popup frame animates that change.
Rectangle {
    id: card

    property bool active: false
    signal closeRequested()

    property string page: "lock"        // lock | list | otp | detail | edit | settings
    property string tab: "list"         // the list page last used: list | otp
    property string openName: ""        // the entry shown in detail
    property string editOrig: ""        // the entry being edited ("" = a new one)
    property string editUserKey: "user"
    property string editUrlKey: "url"
    property var editExtraOtps: []        // additional OTP URIs preserved while editing
    property var collapsedFolders: []     // folders the user has folded in the tree
    property bool revealed: false       // the password in detail is shown
    property bool lockPasswordRevealed: false // the master password prompt is visible
    property bool confirmDelete: false
    property bool editConfirmDelete: false
    property real now: Date.now()       // ticks while a code is on screen
    property int focusCount: 0          // text boxes that have the keyboard

    // Folder dialog (new / rename / delete) and drag-to-move state.
    property string folderAction: ""     // "" | "new" | "rename" | "delete"
    property string folderTarget: ""
    property string folderError: ""
    property bool dragging: false
    property string dragSourcePath: ""
    property string dragSourceKind: ""
    property string dragNewPath: ""
    property bool dragHasTarget: false
    property int dragTargetRow: -1
    property bool dragRoot: false
    property string dragPreviewName: ""
    property real dragPreviewX: 12
    property real dragPreviewY: 12
    property real dragCardX: 0
    property real dragCardY: 0
    property int dragScrollDir: 0

    // Backup & restore page state.
    property string settingsEdit: ""     // "" | "restore"
    property string restorePath: ""
    property string restoreError: ""
    property bool restoreConfirm: false

    // Holds the popup open with the pointer elsewhere, only while keys are
    // actually being pressed. A box that merely has focus (the lock screen
    // focuses its own) must not keep the popup on screen.
    readonly property bool typing: active && (focusCount > 0 && recentInput.running
        || PassData.picking)
    Timer { id: recentInput; interval: 4000 }
    readonly property string query: search.text
    readonly property var order: ({ lock: 0, list: 1, otp: 2, detail: 3, edit: 4, settings: 5 })
    readonly property int pageOrder: order[page] !== undefined ? order[page] : 0
    readonly property var detail: PassData.detail && PassData.detail.name === openName
        ? PassData.detail : null
    readonly property bool canSave: nameField.text.trim() !== ""
        && (passField.text !== "" || otpField.text.trim() !== "")

    implicitWidth: 380
    implicitHeight: (PassData.unlocked || page === "settings") ? 500 : lockColumn.height + 56
    radius: 18
    color: Theme.bg

    // -------------------------------------------------------------- helpers

    function baseOf(n) {
        const i = n.lastIndexOf("/")
        return i < 0 ? n : n.slice(i + 1)
    }
    function folderOf(n) {
        const i = n.lastIndexOf("/")
        return i < 0 ? "" : n.slice(0, i)
    }
    function initial(n) {
        return baseOf(n).charAt(0).toUpperCase()
    }
    function groupCode(c) {
        if (!c)
            return ""
        return c.length === 6 ? c.slice(0, 3) + " " + c.slice(3)
            : c.length === 8 ? c.slice(0, 4) + " " + c.slice(4) : c
    }
    function shortPath(p) {
        const home = Quickshell.env("HOME") || ""
        return home !== "" && p.indexOf(home) === 0 ? "~" + p.slice(home.length) : p
    }
    function hostOf(u) {
        let s = (u || "").trim()
        if (s === "")
            return ""
        if (!/^[a-z][a-z0-9+.-]*:\/\//i.test(s))
            s = "https://" + s
        const m = /^[a-z][a-z0-9+.-]*:\/\/([^/?#]+)/i.exec(s)
        if (!m)
            return ""
        return m[1].replace(/^.*@/, "").replace(/^www\./i, "").toLowerCase()
    }
    function subtitleOf(name) {
        const m = PassData.meta[name]
        if (!m)
            return ""
        if (m.user)
            return m.user
        return hostOf(m.url)
    }
    // Tree geometry: guide lines sit under the parent chevron, and row
    // content starts one step to the right of its own guide line.
    function guideX(depth) { return 10 + depth * 22 }
    function contentX(depth) { return 23 + depth * 22 }
    function matches(name, extra) {
        const q = query.toLowerCase().trim()
        if (q === "")
            return true
        return name.toLowerCase().indexOf(q) >= 0 || (extra || "").toLowerCase().indexOf(q) >= 0
    }

    // Standalone OTP entries (pass-otp tokens with no password of their own)
    // belong only on the OTP page, never in the password tree.
    readonly property var passwordEntries: {
        const m = PassData.meta
        return PassData.entries.filter(n => {
            const e = m[n]
            return !(e && e.otp && e.hasPassword === false)
        })
    }
    readonly property var filtered: {
        const m = PassData.meta
        return passwordEntries.filter(n => matches(n, m[n] ? m[n].user + " " + m[n].url : ""))
    }
    readonly property var filteredOtp: {
        return PassData.otpAccounts.filter(item => matches(item.name,
            (item.issuer || "") + " " + (item.account || "")))
    }
    // Folders that belong in the password tree: folders holding at least one
    // password entry, plus genuinely empty folders the user created. A folder
    // that exists only because of standalone OTP entries is left to the OTP
    // page, just like those entries.
    readonly property var visibleFolders: {
        const allEntries = PassData.entries
        const pwd = passwordEntries
        function hasPwd(f) {
            for (const n of pwd) {
                if (n.indexOf(f + "/") === 0)
                    return true
            }
            return false
        }
        function hasAny(f) {
            for (const n of allEntries) {
                if (n.indexOf(f + "/") === 0)
                    return true
            }
            return false
        }
        function hiddenOnly(f) {
            return !hasPwd(f) && hasAny(f)
        }
        const out = []
        const raw = PassData.folders || []
        for (const f of raw) {
            if (hasPwd(f)) {
                out.push(f)
                continue
            }
            if (hasAny(f))
                continue
            let hiddenAncestor = false
            const parts = f.split("/")
            let p = ""
            for (let i = 0; i < parts.length - 1; i++) {
                p = p === "" ? parts[i] : p + "/" + parts[i]
                if (hiddenOnly(p)) {
                    hiddenAncestor = true
                    break
                }
            }
            if (!hiddenAncestor)
                out.push(f)
        }
        return out
    }
    readonly property var allFolderPaths: {
        const seen = ({})
        const out = []
        function add(path) {
            const parts = path.split("/")
            let p = ""
            for (let i = 0; i < parts.length; i++) {
                p = p === "" ? parts[i] : p + "/" + parts[i]
                const key = "$" + p
                if (!seen[key]) {
                    seen[key] = true
                    out.push(p)
                }
            }
        }
        for (const f of visibleFolders)
            add(f)
        for (const name of passwordEntries) {
            const i = name.lastIndexOf("/")
            if (i > 0)
                add(name.slice(0, i))
        }
        return out
    }
    readonly property bool allCollapsed: {
        const paths = allFolderPaths
        if (paths.length === 0)
            return false
        for (let i = 0; i < paths.length; i++) {
            if (collapsedFolders.indexOf(paths[i]) < 0)
                return false
        }
        return true
    }
    readonly property var treeRows: buildTreeRows()

    // Turn the pass entry paths into a folder/file hierarchy and flatten only
    // expanded branches for the scrolling view. Each row keeps its depth and
    // the rail flags of its ancestors so the view can draw a proper tree.
    // A non-empty search automatically opens matching paths.
    function buildTreeRows() {
        const root = { children: [], folders: ({}) }
        function ensureFolder(parts) {
            let parent = root
            let path = ""
            for (let i = 0; i < parts.length; i++) {
                path = path === "" ? parts[i] : path + "/" + parts[i]
                const folderKey = "$" + parts[i]
                if (!parent.folders[folderKey]) {
                    const folder = { kind: "folder", name: parts[i], path: path,
                                     children: [], folders: ({}) }
                    parent.folders[folderKey] = folder
                    parent.children.push(folder)
                }
                parent = parent.folders[folderKey]
            }
            return parent
        }
        const searching = query.trim() !== ""
        if (!searching) {
            for (const folderPath of visibleFolders)
                ensureFolder(folderPath.split("/"))
        }
        for (const name of filtered) {
            const parts = name.split("/")
            const parent = ensureFolder(parts.slice(0, -1))
            const last = parts[parts.length - 1]
            parent.children.push({ kind: "entry", name: last, path: name })
        }

        function countEntries(node) {
            if (node.kind === "entry")
                return 1
            let total = 0
            for (const child of node.children)
                total += countEntries(child)
            node.count = total
            return total
        }
        countEntries(root)

        const rows = []
        function visit(children, ancestors) {
            const ordered = children.slice().sort((a, b) => {
                if (a.kind !== b.kind)
                    return a.kind === "folder" ? -1 : 1
                const aa = a.name.toLowerCase(), bb = b.name.toLowerCase()
                return aa < bb ? -1 : aa > bb ? 1 : 0
            })
            for (let i = 0; i < ordered.length; i++) {
                const node = ordered[i]
                const last = i === ordered.length - 1
                const expanded = node.kind !== "folder" || searching
                    || collapsedFolders.indexOf(node.path) < 0
                rows.push({ kind: node.kind, name: node.name, path: node.path,
                            depth: ancestors.length, rails: ancestors,
                            last: last, expanded: expanded,
                            count: node.count || 0,
                            first: ancestors.length === 0 && rows.length === 0 })
                if (node.kind === "folder" && expanded)
                    visit(node.children, ancestors.concat([!last]))
            }
        }
        visit(root.children, [])
        return rows
    }

    function toggleFolder(path) {
        const next = collapsedFolders.slice()
        const i = next.indexOf(path)
        if (i >= 0)
            next.splice(i, 1)
        else
            next.push(path)
        collapsedFolders = next
    }
    function toggleAllFolders() {
        collapsedFolders = allCollapsed ? [] : allFolderPaths.slice()
    }

    function showMetaErrors() {
        const details = PassData.metaErrors.map(e => e.name + ": " + (e.detail || e.error)).join("\n")
        PassData.fail("Some password entries could not be scanned", details || "Check the entry's GPG recipients and key availability.")
    }

    function folderEntryCount(path) {
        const prefix = path + "/"
        let n = 0
        for (const name of PassData.entries) {
            if (name.indexOf(prefix) === 0)
                n++
        }
        return n
    }
    function folderDeleteText(path) {
        const n = folderEntryCount(path)
        if (n === 0)
            return "The empty folder \u201C" + path + "\u201D will be removed."
        return "\u201C" + path + "\u201D and " + n + (n === 1 ? " entry" : " entries")
            + " inside it will be deleted. This cannot be undone."
    }

    function startNewFolder() {
        folderTarget = ""
        folderAction = "new"
        folderInput.text = ""
        folderError = ""
        Qt.callLater(() => folderInput.forceActiveFocus())
    }
    function startRenameFolder(path) {
        folderTarget = path
        folderAction = "rename"
        folderInput.text = path
        folderError = ""
        Qt.callLater(() => {
            folderInput.forceActiveFocus()
            folderInput.selectAll()
        })
    }
    function startDeleteFolder(path) {
        folderTarget = path
        folderAction = "delete"
        folderError = ""
    }
    function closeFolderDialog() {
        folderAction = ""
        folderTarget = ""
        folderError = ""
        card.forceActiveFocus()
    }
    function submitFolderDialog() {
        if (folderAction === "delete") {
            const target = folderTarget
            closeFolderDialog()
            if (target !== "")
                PassData.removeFolder(target)
            return
        }
        const path = folderInput.text.trim().replace(/\\/g, "/")
        if (path === "") {
            folderError = "Give the folder a name"
            return
        }
        const parts = path.split("/")
        if (path.charAt(0) === "/" || parts.some(p => p === "" || p === "."
                || p === ".." || p.charAt(0) === ".")) {
            folderError = "Use a name like mail/work"
            return
        }
        if (folderAction === "new") {
            if (PassData.folders.indexOf(path) >= 0 || PassData.entries.indexOf(path) >= 0) {
                folderError = "That folder already exists"
                return
            }
            closeFolderDialog()
            PassData.createFolder(path)
        } else if (folderAction === "rename") {
            if (path === folderTarget) {
                closeFolderDialog()
                return
            }
            if (path.indexOf(folderTarget + "/") === 0) {
                folderError = "A folder cannot be moved into itself"
                return
            }
            if (PassData.folders.indexOf(path) >= 0 || PassData.entries.indexOf(path) >= 0) {
                folderError = "That name is already in use"
                return
            }
            const oldPath = folderTarget
            closeFolderDialog()
            noteMoved(oldPath, path)
            PassData.moveItem(oldPath, path, "folder")
        }
    }

    // Drag-to-move: the dragged item becomes a folder or entry under the
    // folder row under the pointer (or the root when dropped on the summary
    // bar or empty list space).
    function dropNewPath(sourcePath, sourceKind, folder) {
        if (sourcePath === "")
            return ""
        const base = baseOf(sourcePath)
        if (sourceKind === "folder") {
            if (folder === sourcePath || folder.indexOf(sourcePath + "/") === 0)
                return ""
            const next = folder === "" ? base : folder + "/" + base
            if (next === sourcePath)
                return ""
            if (PassData.entries.indexOf(next) >= 0 || PassData.folders.indexOf(next) >= 0)
                return ""
            return next
        }
        if (folder === folderOf(sourcePath))
            return ""
        const next = folder === "" ? base : folder + "/" + base
        if (PassData.entries.indexOf(next) >= 0 || PassData.folders.indexOf(next) >= 0)
            return ""
        return next
    }
    function noteMoved(oldPath, newPath) {
        let next = collapsedFolders.map(p => {
            if (p === oldPath)
                return newPath
            if (p.indexOf(oldPath + "/") === 0)
                return newPath + p.slice(oldPath.length)
            return p
        })
        const dest = folderOf(newPath)
        const parts = dest === "" ? [] : dest.split("/")
        let p = ""
        for (let i = 0; i < parts.length; i++) {
            p = p === "" ? parts[i] : p + "/" + parts[i]
            next = next.filter(x => x !== p)
        }
        collapsedFolders = next
    }
    function updateDragPointer(handle, point) {
        if (!dragging)
            return
        const p = handle.mapToItem(card, point.x, point.y)
        dragCardX = p.x
        dragCardY = p.y
        dragPreviewX = Math.max(8, Math.min(card.width - 198, p.x + 12))
        dragPreviewY = Math.max(8, Math.min(card.height - 44, p.y + 12))
        updateDragTarget(p.x, p.y)
    }
    function updateDragTarget(px, py) {
        if (!dragging)
            return
        let target = null
        let rowIndex = -1
        let rootTarget = false
        let scrollDir = 0
        if (py >= 103 && py <= 131 && px >= 16 && px <= card.width - 16) {
            target = ""
            rootTarget = true
        } else {
            const lp = passList.mapFromItem(card, px, py)
            if (lp.x >= 0 && lp.x <= passList.width && lp.y >= 0 && lp.y <= passList.height) {
                const contentX = lp.x + passList.contentX
                const contentY = lp.y + passList.contentY
                rowIndex = passList.indexAt(contentX, contentY)
                if (rowIndex >= 0 && rowIndex < treeRows.length) {
                    const data = treeRows[rowIndex]
                    target = data.kind === "folder" ? data.path : folderOf(data.path)
                } else {
                    target = ""
                    rootTarget = true
                }
                if (lp.y < 28 && passList.contentY > 0)
                    scrollDir = -1
                else if (lp.y > passList.height - 28
                        && passList.contentY < passList.contentHeight - passList.height)
                    scrollDir = 1
            }
        }
        const next = target === null ? "" : dropNewPath(dragSourcePath, dragSourceKind, target)
        dragHasTarget = next !== ""
        dragNewPath = next
        dragRoot = dragHasTarget && rootTarget
        dragTargetRow = dragHasTarget && rowIndex >= 0 ? rowIndex : -1
        dragScrollDir = scrollDir
    }
    function finishDrag() {
        const oldPath = dragSourcePath
        const oldKind = dragSourceKind
        const next = dragHasTarget ? dragNewPath : ""
        const wasDragging = dragging
        dragging = false
        dragSourcePath = ""
        dragSourceKind = ""
        dragNewPath = ""
        dragHasTarget = false
        dragTargetRow = -1
        dragRoot = false
        dragPreviewName = ""
        dragScrollDir = 0
        if (wasDragging && oldPath !== "" && next !== "" && next !== oldPath) {
            // Let the drag handler finish before the tree can rebuild.
            Qt.callLater(() => {
                card.noteMoved(oldPath, next)
                PassData.moveItem(oldPath, next, oldKind)
            })
        }
    }

    // ----------------------------------------------------------- navigation

    function reset() {
        recentInput.stop()
        confirmDelete = false
        revealed = false
        card.forceActiveFocus()
        if (page === "lock")
            focusTimer.restart()
    }

    function go(p) {
        confirmDelete = false
        revealed = false
        page = p
        if (p === "list" || p === "otp")
            tab = p
        if (p === "settings") {
            settingsEdit = ""
            restoreConfirm = false
            restoreError = ""
            PassData.refreshPassBackups()
        }
        card.forceActiveFocus()
    }
    function openSettings() {
        PassData.backupMessage = ""
        go("settings")
    }
    function closeSettings() {
        if (PassData.unlocked)
            go(tab)
        else
            go("lock")
    }
    function closeRestoreEditor() {
        settingsEdit = ""
        restorePath = ""
        restoreError = ""
        restoreConfirm = false
        restorePathInput.text = ""
    }
    function openRestoreEditor(initial) {
        settingsEdit = "restore"
        restorePath = initial || ""
        restoreError = ""
        restoreConfirm = false
        restorePathInput.text = restorePath
        Qt.callLater(() => {
            restorePathInput.forceActiveFocus()
            restorePathInput.selectAll()
        })
    }
    function browseRestore() {
        PassData.pick("file", result => {
            if (result && result.ok && result.path) {
                restorePath = result.path
                restorePathInput.text = result.path
                restoreError = ""
                restoreConfirm = false
            } else if (result && result.error && result.error !== "cancelled") {
                restoreError = String(result.error)
            }
        })
    }
    function submitRestore() {
        const path = restorePath.trim()
        if (path === "") {
            restoreError = "Choose a password backup zip"
            return
        }
        if (!restoreConfirm) {
            restoreConfirm = true
            return
        }
        restoreConfirm = false
        settingsEdit = ""
        restorePath = ""
        restoreError = ""
        restorePathInput.text = ""
        PassData.restorePassStore(path)
    }

    function openEntry(name) {
        openName = name
        PassData.show(name)
        go("detail")
    }

    function back() {
        if (page === "edit" && editOrig !== "" && PassData.meta[editOrig] !== undefined) {
            openEntry(editOrig)
            return
        }
        PassData.closeDetail()
        go(tab)
    }

    function clearForm() {
        nameField.text = ""
        userField.text = ""
        passField.text = ""
        passField.reveal = false
        urlField.text = ""
        otpField.text = ""
        editExtraOtps = []
        editConfirmDelete = false
        notesEdit.text = ""
    }

    function startAdd() {
        clearForm()
        editOrig = ""
        editUserKey = "user"
        editUrlKey = "url"
        go("edit")
        nameField.inputItem.forceActiveFocus()
    }

    function startEdit() {
        const d = detail
        if (!d)
            return
        clearForm()
        editOrig = d.name
        editUserKey = d.userKey || "user"
        editUrlKey = d.urlKey || "url"
        nameField.text = d.name
        userField.text = d.user
        passField.text = d.password
        urlField.text = d.url
        otpField.text = d.otp
        editExtraOtps = Array.isArray(d.otps) ? d.otps.slice(1) : []
        notesEdit.text = d.notes
        go("edit")
    }

    function submit() {
        if (!canSave || PassData.busy !== "")
            return
        PassData.save({
            name: nameField.text.trim(),
            old: editOrig,
            password: passField.text,
            user: userField.text.trim(),
            userKey: editUserKey,
            url: urlField.text.trim(),
            urlKey: editUrlKey,
            otp: otpField.text.trim(),
            extraOtps: editExtraOtps,
            notes: notesEdit.text
        })
    }

    function tryUnlock() {
        if (lockInput.text === "")
            return
        const pw = lockInput.text
        lockInput.text = ""
        lockPasswordRevealed = false
        PassData.unlock(pw)
    }

    function openUrl(u) {
        if (/^https?:\/\//i.test(u))
            Quickshell.execDetached(["xdg-open", u])
    }

    Keys.onEscapePressed: {
        if (folderAction !== "")
            closeFolderDialog()
        else if (page === "settings" && settingsEdit !== "")
            closeRestoreEditor()
        else if (page === "settings")
            closeSettings()
        else if (page === "detail")
            back()
        else if (page === "edit")
            back()
        else
            closeRequested()
    }

    // ------------------------------------------------------------ the state

    onActiveChanged: {
        PassData.cardOpen(active)
        if (active) {
            if (page === "detail" && openName !== "")
                PassData.show(openName)
            if (page === "lock")
                focusTimer.restart()
        } else {
            revealed = false
            confirmDelete = false
            folderAction = ""
            folderTarget = ""
            folderError = ""
            settingsEdit = ""
            restorePath = ""
            restoreError = ""
            restoreConfirm = false
            dragging = false
            card.forceActiveFocus()
        }
        syncCodes()
    }
    onPageChanged: syncCodes()

    // Whether this card shows something that needs live codes. OTP codes are
    // shown only on the OTP page, never in the password list or detail page.
    property bool watching: false
    function syncCodes() {
        const want = active && PassData.unlocked && page === "otp"
        if (want !== watching) {
            watching = want
            PassData.watchCodes(want)
        }
    }
    Connections {
        target: PassData

        function onUnlockedChanged() {
            if (PassData.unlocked) {
                if (card.page !== "settings")
                    card.go("list")
            } else {
                card.openName = ""
                card.editOrig = ""
                search.text = ""
                card.clearForm()
                if (card.page !== "settings")
                    card.go("lock")
                if (card.active)
                    focusTimer.restart()
            }
            card.syncCodes()
        }
        function onShakeChanged() {
            shake.restart()
            lockInput.forceActiveFocus()
        }
        function onSaved(name) {
            if (!card.active)
                return
            card.openName = name
            PassData.show(name)
            card.go("detail")
        }
        function onRemoved() {
            if (!card.active)
                return
            card.openName = ""
            card.go(card.tab)
        }
        function onGenerated(password) {
            if (!card.active || card.page !== "edit")
                return
            passField.text = password
            passField.reveal = true
        }
    }

    Timer {
        id: focusTimer
        interval: 140
        onTriggered: if (card.page === "lock") lockInput.forceActiveFocus()
    }

    Timer {
        interval: 1000
        repeat: true
        running: card.watching
        onTriggered: card.now = Date.now()
        onRunningChanged: if (running) card.now = Date.now()
    }

    // Keep the list scrolling while a dragged row rests near its top or bottom.
    Timer {
        interval: 45
        repeat: true
        running: card.dragging && card.dragScrollDir !== 0
        onTriggered: {
            const maxY = Math.max(0, passList.contentHeight - passList.height)
            const before = passList.contentY
            passList.contentY = Math.max(0, Math.min(maxY, before + 10 * card.dragScrollDir))
            if (passList.contentY !== before)
                card.updateDragTarget(card.dragCardX, card.dragCardY)
        }
    }

    // A shown password hides again by itself.
    Timer {
        interval: 20000
        running: card.revealed
        onTriggered: card.revealed = false
    }

    // ------------------------------------------------------------ components

    component Lbl: Text {
        color: Theme.textMuted
        font.family: Theme.font
        font.pixelSize: 11 * Theme.fontScale
        textFormat: Text.PlainText
        elide: Text.ElideRight
    }

    // Pages slide a little in the direction of travel while they cross-fade.
    component Pg: Item {
        required property string name
        readonly property bool on: card.page === name
        width: parent.width
        height: parent.height
        x: on ? 0 : (card.order[name] < card.pageOrder ? -16 : 16)
        opacity: on ? 1 : 0
        visible: opacity > 0.01
        enabled: on
        Behavior on x { NumberAnimation { duration: 320; easing.type: Easing.OutCubic } }
        Behavior on opacity { NumberAnimation { duration: 220 } }
    }

    // Text boxes tell the card when they hold the keyboard, so the popup
    // stays open while something is being typed.
    component PInput: TextInput {
        color: Theme.text
        selectionColor: Theme.alpha(Theme.accent, 0.5)
        selectedTextColor: "#FFFFFF"
        font.family: Theme.font
        font.pixelSize: 12 * Theme.fontScale
        verticalAlignment: TextInput.AlignVCenter
        clip: true
        selectByMouse: true
        onActiveFocusChanged: card.focusCount = Math.max(0, card.focusCount + (activeFocus ? 1 : -1))
        onTextEdited: recentInput.restart()
        Component.onDestruction: if (activeFocus) card.focusCount = Math.max(0, card.focusCount - 1)
    }

    // A site's favicon in a soft tile, falling back to a muted initial while
    // the icon is still being fetched or when the entry has no website.
    component SiteIcon: Item {
        id: si
        property string name: ""
        property string url: ""
        property real box: 30
        readonly property string iconPath: {
            // The host map is exact once the entry is decrypted; before that
            // the on-disk index (entry name -> icon) already has the icon.
            if (si.url) {
                const byHost = PassData.favicons[card.hostOf(si.url)]
                if (byHost)
                    return byHost
            }
            return PassData.entryIcons[si.name] || ""
        }
        width: box
        height: box

        Rectangle {
            anchors.fill: parent
            radius: si.box * 0.28
            antialiasing: true
            color: Theme.alpha(Theme.text, 0.05)
            border.width: 1
            border.color: Theme.alpha(Theme.text, 0.045)
            Text {
                anchors.centerIn: parent
                visible: faviconImage.status !== Image.Ready
                text: card.initial(si.name)
                color: Theme.textMuted
                font.family: Theme.font
                font.pixelSize: si.box * 0.42
                font.weight: Font.DemiBold
                textFormat: Text.PlainText
            }
        }
        Image {
            id: faviconImage
            anchors.centerIn: parent
            width: Math.round(si.box * 0.76)
            height: width
            visible: status === Image.Ready
            source: si.iconPath !== "" ? "file://" + si.iconPath : ""
            sourceSize: Qt.size(64, 64)
            fillMode: Image.PreserveAspectFit
            asynchronous: true
            cache: true
            smooth: true
            mipmap: true
        }
    }

    // The small grip on the right of a row. Dragging it moves the entry or
    // folder into another folder (or the root) without disturbing list clicks.
    component DragGrip: Item {
        id: grip
        property string path: ""
        property string kind: "entry"
        property string label: ""
        width: 20
        height: 28

        HoverHandler {
            id: gripHover
            cursorShape: gripHandler.active ? Qt.ClosedHandCursor : Qt.OpenHandCursor
        }
        Icon {
            anchors.centerIn: parent
            name: "grip"
            size: 14
            color: gripHover.hovered || gripHandler.active ? Theme.accent : Theme.textMuted
        }
        DragHandler {
            id: gripHandler
            target: null
            acceptedButtons: Qt.LeftButton
            onActiveChanged: {
                if (active) {
                    card.dragging = true
                    card.dragSourcePath = grip.path
                    card.dragSourceKind = grip.kind
                    card.dragPreviewName = grip.label
                    card.dragNewPath = ""
                    card.dragHasTarget = false
                    card.dragTargetRow = -1
                    card.dragRoot = false
                    card.dragScrollDir = 0
                    card.updateDragPointer(grip, centroid.position)
                } else {
                    card.finishDrag()
                }
            }
            onCentroidChanged: if (active) card.updateDragPointer(grip, centroid.position)
        }
    }

    // A labelled text box of the edit page.
    component Field: Item {
        id: f
        property string label
        property string hint
        property alias text: ti.text
        property alias inputItem: ti
        property bool secret: false
        property bool reveal: false
        property bool generator: false
        property Item nextItem: null
        signal accepted()

        width: parent ? parent.width : 300
        height: 58

        Lbl {
            text: f.label
            font.pixelSize: 10 * Theme.fontScale
            width: parent.width
        }
        Rectangle {
            y: 18
            width: parent.width
            height: 36
            radius: 10
            color: Theme.surface
            border.width: 1
            border.color: ti.activeFocus ? Theme.alpha(Theme.accent, 0.7) : "transparent"
            Behavior on border.color { ColorAnimation { duration: 160 } }

            PInput {
                id: ti
                anchors { fill: parent; leftMargin: 12; rightMargin: f.secret ? (f.generator ? 74 : 40) : 12 }
                echoMode: f.secret && !f.reveal ? TextInput.Password : TextInput.Normal
                inputMethodHints: f.secret ? Qt.ImhSensitiveData | Qt.ImhNoPredictiveText : Qt.ImhNone
                KeyNavigation.tab: f.nextItem
                onAccepted: f.accepted()
            }
            Lbl {
                x: 12
                anchors.verticalCenter: parent.verticalCenter
                visible: ti.text === "" && !ti.activeFocus
                text: f.hint
                opacity: 0.7
            }
            Row {
                anchors { right: parent.right; rightMargin: 4; verticalCenter: parent.verticalCenter }
                visible: f.secret
                IconButton {
                    visible: f.generator
                    size: 30
                    iconSize: 15
                    icon: "dice"
                    iconColor: Theme.textMuted
                    onClicked: PassData.generate(20, true)
                }
                IconButton {
                    size: 30
                    iconSize: 15
                    icon: f.reveal ? "eyeoff" : "eye"
                    iconColor: Theme.textMuted
                    onClicked: f.reveal = !f.reveal
                }
            }
        }
    }

    // A row of the detail page: label, value and actions on the right.
    component InfoRow: Rectangle {
        id: ir
        property string label
        property string value
        property string glyph: "key"
        property color ink: Theme.text
        default property alias actions: actionRow.data

        width: parent ? parent.width : 300
        height: 54
        radius: 12
        color: Theme.surface

        Icon {
            x: 14
            anchors.verticalCenter: parent.verticalCenter
            name: ir.glyph
            size: 16
            color: Theme.textMuted
        }
        Column {
            x: 44
            anchors.verticalCenter: parent.verticalCenter
            width: parent.width - 44 - actionRow.width - 14
            spacing: 2
            Lbl {
                text: ir.label
                width: parent.width
                font.pixelSize: 10 * Theme.fontScale
            }
            Text {
                width: parent.width
                text: ir.value
                color: ir.ink
                elide: Text.ElideRight
                textFormat: Text.PlainText
                font.family: Theme.font
                font.pixelSize: 13 * Theme.fontScale
                Behavior on color { ColorAnimation { duration: 200 } }
            }
        }
        Row {
            id: actionRow
            anchors { right: parent.right; rightMargin: 8; verticalCenter: parent.verticalCenter }
            spacing: 0
        }
    }

    // ================================================================ PAGES

    Item {
        id: stage
        anchors.fill: parent
        clip: true

        // ------------------------------------------------------------- lock
        Pg {
            name: "lock"

            IconButton {
                anchors { top: parent.top; right: parent.right; topMargin: 14; rightMargin: 14 }
                size: 28
                iconSize: 15
                icon: "gear"
                tonal: true
                onClicked: card.openSettings()
            }

            Column {
                id: lockColumn
                x: 32
                y: 26
                width: parent.width - 64
                spacing: 10

                Item {
                    anchors.horizontalCenter: parent.horizontalCenter
                    width: 58
                    height: 58

                    Rectangle {
                        anchors.fill: parent
                        radius: 20
                        antialiasing: true
                        gradient: Gradient {
                            GradientStop { position: 0; color: Theme.tint(0, 0) }
                            GradientStop { position: 1; color: Theme.tint(0, 1) }
                        }
                    }
                    Icon {
                        anchors.centerIn: parent
                        name: "lock"
                        size: 26
                        color: "#FFFFFF"
                        opacity: PassData.unlocking ? 0 : 1
                        scale: PassData.unlocking ? 0.6 : 1
                        Behavior on opacity { NumberAnimation { duration: 180 } }
                        Behavior on scale { NumberAnimation { duration: 260; easing.type: Easing.OutBack } }
                    }
                    Icon {
                        anchors.centerIn: parent
                        name: "spinner"
                        size: 26
                        color: "#FFFFFF"
                        opacity: PassData.unlocking ? 1 : 0
                        visible: opacity > 0.01
                        Behavior on opacity { NumberAnimation { duration: 180 } }
                        RotationAnimation on rotation {
                            from: 0; to: 360; duration: 900; loops: Animation.Infinite
                            running: PassData.unlocking
                        }
                    }
                }

                Text {
                    width: parent.width
                    horizontalAlignment: Text.AlignHCenter
                    text: "Password store"
                    color: Theme.text
                    font.family: Theme.font
                    font.pixelSize: 15 * Theme.fontScale
                    font.weight: Font.DemiBold
                    textFormat: Text.PlainText
                }

                Text {
                    id: lockSub
                    readonly property bool problem: PassData.statusKnown
                        && (PassData.gpgMissing || !PassData.storeExists)
                    width: parent.width
                    horizontalAlignment: Text.AlignHCenter
                    wrapMode: Text.Wrap
                    maximumLineCount: 3
                    elide: Text.ElideRight
                    textFormat: Text.PlainText
                    font.family: Theme.font
                    font.pixelSize: 11 * Theme.fontScale
                    color: problem ? Theme.warning : Theme.textMuted
                    text: PassData.gpgMissing ? "gpg is not installed"
                        : PassData.statusKnown && !PassData.storeExists
                            ? "No store at " + card.shortPath(PassData.store) + ". Create one with: pass init <gpg-id>"
                        : PassData.store !== "" ? "Enter the master password for " + card.shortPath(PassData.store)
                        : "Enter the master password"
                }

                Item { width: 1; height: 2 }

                Rectangle {
                    id: lockField
                    readonly property bool failed: PassData.unlockError !== ""
                    width: parent.width
                    height: 42
                    radius: 13
                    // Preserve the original themed field fill. Hover changes only
                    // the border, so the input never turns into a white surface.
                    color: Theme.surface
                    border.width: 1
                    border.color: failed ? Theme.alpha(Theme.tint(2, 0.3), 0.85)
                        : lockInput.activeFocus ? Theme.alpha(Theme.accent, 0.72)
                        : lockFieldHover.hovered ? Theme.alpha(Theme.accent, 0.34) : "transparent"
                    opacity: PassData.storeExists && !PassData.gpgMissing ? 1 : 0.45
                    Behavior on border.color { ColorAnimation { duration: 180 } }
                    transform: Translate { id: shift }

                    HoverHandler { id: lockFieldHover }

                    SequentialAnimation {
                        id: shake
                        NumberAnimation { target: shift; property: "x"; to: -10; duration: 50 }
                        NumberAnimation { target: shift; property: "x"; to: 9; duration: 70 }
                        NumberAnimation { target: shift; property: "x"; to: -6; duration: 60 }
                        NumberAnimation { target: shift; property: "x"; to: 0; duration: 70 }
                    }

                    PInput {
                        id: lockInput
                        anchors { fill: parent; leftMargin: 14; rightMargin: 72 }
                        enabled: !PassData.unlocking && PassData.storeExists && !PassData.gpgMissing
                        echoMode: card.lockPasswordRevealed ? TextInput.Normal : TextInput.Password
                        passwordCharacter: "\u25CF"
                        passwordMaskDelay: 0
                        inputMethodHints: Qt.ImhSensitiveData | Qt.ImhNoPredictiveText
                        font.pixelSize: 13 * Theme.fontScale
                        // Separate masked characters so the password prompt feels less cramped.
                        font.letterSpacing: card.lockPasswordRevealed ? 0 : 3.2 * Theme.fontScale
                        onTextChanged: if (text !== "" && PassData.unlockError !== "") PassData.unlockError = ""
                        onAccepted: card.tryUnlock()
                    }
                    Lbl {
                        x: 14
                        anchors.verticalCenter: parent.verticalCenter
                        visible: lockInput.text === ""
                        text: "Master password"
                        font.pixelSize: 12 * Theme.fontScale
                        opacity: 0.8
                    }

                    // Keep the visibility control and submit button separated,
                    // both inside the field so the password text never overlaps them.
                    Row {
                        anchors { right: parent.right; rightMargin: 5; verticalCenter: parent.verticalCenter }
                        spacing: 3

                        IconButton {
                            size: 28
                            iconSize: 15
                            tonal: true
                            icon: card.lockPasswordRevealed ? "eyeoff" : "eye"
                            iconColor: card.lockPasswordRevealed ? Theme.accent : Theme.textMuted
                            enabled: lockInput.enabled
                            onClicked: card.lockPasswordRevealed = !card.lockPasswordRevealed
                        }

                        Rectangle {
                            width: 30
                            height: 30
                            radius: 10
                            antialiasing: true
                            readonly property bool ready: lockInput.text !== "" && lockInput.enabled
                            color: ready ? (goMouse.containsMouse ? "#2A93FF" : Theme.accent) : Theme.surface
                            scale: goMouse.pressed ? 0.93 : 1
                            Behavior on color { ColorAnimation { duration: 140 } }
                            Behavior on scale { NumberAnimation { duration: 90 } }
                            Icon {
                                anchors.centerIn: parent
                                name: "chevronright"
                                size: 16
                                color: parent.ready ? "#FFFFFF" : Theme.textMuted
                            }
                            MouseArea {
                                id: goMouse
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: card.tryUnlock()
                            }
                        }
                    }

                    // A click anywhere on the box puts the cursor in it.
                    MouseArea {
                        anchors.fill: parent
                        z: -1
                        onPressed: mouse => { lockInput.forceActiveFocus(); mouse.accepted = false }
                    }
                }

                Text {
                    width: parent.width
                    height: 16
                    horizontalAlignment: Text.AlignHCenter
                    text: PassData.unlockError
                    color: Theme.tint(2, 0.3)
                    elide: Text.ElideRight
                    textFormat: Text.PlainText
                    font.family: Theme.font
                    font.pixelSize: 11 * Theme.fontScale
                    opacity: PassData.unlockError !== "" ? 1 : 0
                    Behavior on opacity { NumberAnimation { duration: 180 } }
                }
            }
        }

        // ------------------------------------------- header of list and otp
        Item {
            id: header
            readonly property bool on: card.page === "list" || card.page === "otp"
            x: 0
            y: 0
            width: parent.width
            height: 100
            opacity: on ? 1 : 0
            visible: opacity > 0.01
            enabled: on
            Behavior on opacity { NumberAnimation { duration: 220 } }

            Segmented {
                x: 16
                y: 14
                width: 196
                height: 32
                model: [{ id: "list", label: "Passwords", icon: "key" },
                        { id: "otp", label: "OTP", icon: "timer" }]
                current: card.tab
                onPicked: id => card.go(id)
            }

            Row {
                anchors { right: parent.right; rightMargin: 14; top: parent.top; topMargin: 14 }
                spacing: 4
                IconButton {
                    size: 32
                    iconSize: 16
                    icon: "folderplus"
                    tonal: true
                    onClicked: card.startNewFolder()
                }
                IconButton {
                    size: 32
                    iconSize: 16
                    icon: "plus"
                    tonal: true
                    onClicked: card.startAdd()
                }
                IconButton {
                    size: 32
                    iconSize: 16
                    icon: "gear"
                    tonal: true
                    onClicked: card.openSettings()
                }
                IconButton {
                    size: 32
                    iconSize: 16
                    icon: "lock"
                    tonal: true
                    onClicked: PassData.lock()
                }
            }

            Rectangle {
                x: 16
                y: 56
                width: parent.width - 32
                height: 34
                radius: 11
                color: Theme.surface
                border.width: 1
                border.color: search.activeFocus ? Theme.alpha(Theme.accent, 0.6) : "transparent"
                Behavior on border.color { ColorAnimation { duration: 160 } }

                Icon {
                    x: 11
                    anchors.verticalCenter: parent.verticalCenter
                    name: "search"
                    size: 14
                    color: Theme.textMuted
                }
                PInput {
                    id: search
                    anchors { fill: parent; leftMargin: 34; rightMargin: 34 }
                    Keys.onEscapePressed: event => {
                        if (text !== "") {
                            text = ""
                            event.accepted = true
                        } else {
                            event.accepted = false
                        }
                    }
                }
                Lbl {
                    x: 34
                    anchors.verticalCenter: parent.verticalCenter
                    visible: search.text === ""
                    text: card.page === "otp" ? "Search codes" : "Search passwords"
                    opacity: 0.8
                }
                Icon {
                    anchors { right: parent.right; rightMargin: 11; verticalCenter: parent.verticalCenter }
                    name: "spinner"
                    size: 14
                    color: Theme.textMuted
                    opacity: PassData.unlocked && !PassData.metaReady ? 1 : 0
                    visible: opacity > 0.01
                    Behavior on opacity { NumberAnimation { duration: 200 } }
                    RotationAnimation on rotation {
                        from: 0; to: 360; duration: 900; loops: Animation.Infinite
                        running: PassData.unlocked && !PassData.metaReady && card.active
                    }
                }
                IconButton {
                    anchors { right: parent.right; rightMargin: 3; verticalCenter: parent.verticalCenter }
                    size: 28
                    iconSize: 12
                    icon: "close"
                    visible: search.text !== ""
                    onClicked: search.text = ""
                }
            }
        }

        // -------------------------------------------------------------- list
        Pg {
            name: "list"

            // Store summary: store name, entry count, collapse/expand all.
            // It also doubles as the drop zone for moving something to the
            // top level while dragging.
            Rectangle {
                id: summaryBar
                x: 16
                y: 103
                width: parent.width - 32
                height: 28
                radius: 9
                color: card.dragRoot ? Theme.alpha(Theme.accent, 0.13) : Theme.alpha(Theme.text, 0.025)
                border.width: 1
                border.color: card.dragRoot ? Theme.alpha(Theme.accent, 0.75) : Theme.alpha(Theme.text, 0.04)
                Behavior on color { ColorAnimation { duration: 120 } }
                Behavior on border.color { ColorAnimation { duration: 120 } }

                Icon {
                    x: 10
                    anchors.verticalCenter: parent.verticalCenter
                    name: "folder-open"
                    size: 14
                    color: card.dragRoot ? Theme.accent : Theme.textMuted
                }
                Text {
                    x: 30
                    anchors.verticalCenter: parent.verticalCenter
                    width: Math.max(30, parent.width - 30 - summaryRight.width - 14)
                    text: card.dragging
                        ? (card.dragRoot ? "Release to move to top level"
                            : card.dragHasTarget ? "Release to move here"
                            : "Drag onto a folder or the top level")
                        : card.baseOf(PassData.store || "Password Store")
                    color: card.dragRoot ? Theme.accent : Theme.textMuted
                    textFormat: Text.PlainText
                    font.family: Theme.font
                    font.pixelSize: 10.5 * Theme.fontScale
                    font.weight: card.dragRoot ? Font.DemiBold : Font.Medium
                    elide: Text.ElideRight
                }
                Row {
                    id: summaryRight
                    anchors { right: parent.right; rightMargin: 5; verticalCenter: parent.verticalCenter }
                    spacing: 5

                    Rectangle {
                        visible: PassData.metaErrors.length === 0
                        width: countLabel.implicitWidth + 14
                        height: 20
                        radius: 7
                        color: Theme.alpha(Theme.text, 0.055)
                        Text {
                            id: countLabel
                            anchors.centerIn: parent
                            text: card.passwordEntries.length + (card.passwordEntries.length === 1 ? " entry" : " entries")
                            color: Theme.textMuted
                            textFormat: Text.PlainText
                            font.family: Theme.font
                            font.pixelSize: 9.5 * Theme.fontScale
                            font.weight: Font.DemiBold
                        }
                    }

                    Rectangle {
                        visible: PassData.metaErrors.length > 0
                        width: errLabel.implicitWidth + 27
                        height: 20
                        radius: 7
                        color: Theme.alpha(Theme.warning, 0.14)
                        Icon {
                            x: 7
                            anchors.verticalCenter: parent.verticalCenter
                            name: "shieldalert"
                            size: 11
                            color: Theme.warning
                        }
                        Text {
                            id: errLabel
                            x: 22
                            anchors.verticalCenter: parent.verticalCenter
                            text: PassData.metaErrors.length + " unreadable"
                            color: Theme.warning
                            textFormat: Text.PlainText
                            font.family: Theme.font
                            font.pixelSize: 9.5 * Theme.fontScale
                            font.weight: Font.DemiBold
                        }
                        MouseArea {
                            anchors.fill: parent
                            cursorShape: Qt.PointingHandCursor
                            onClicked: card.showMetaErrors()
                        }
                    }

                    Rectangle {
                        visible: card.query === "" && card.allFolderPaths.length > 0 && !card.dragging
                        width: collapseRow.implicitWidth + 14
                        height: 20
                        radius: 7
                        color: collapseHover.hovered ? Theme.surfaceHover : Theme.alpha(Theme.text, 0.045)
                        Behavior on color { ColorAnimation { duration: 120 } }
                        Row {
                            id: collapseRow
                            anchors.centerIn: parent
                            spacing: 3
                            Icon {
                                anchors.verticalCenter: parent.verticalCenter
                                name: card.allCollapsed ? "chevrondown" : "chevronup"
                                size: 10
                                color: Theme.textMuted
                            }
                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                text: card.allCollapsed ? "Expand" : "Collapse"
                                color: Theme.textMuted
                                textFormat: Text.PlainText
                                font.family: Theme.font
                                font.pixelSize: 9.5 * Theme.fontScale
                                font.weight: Font.Medium
                            }
                        }
                        HoverHandler { id: collapseHover }
                        MouseArea {
                            anchors.fill: parent
                            cursorShape: Qt.PointingHandCursor
                            onClicked: card.toggleAllFolders()
                        }
                    }
                }
            }

            ListView {
                id: passList
                x: 12
                y: 136
                width: parent.width - 24
                height: parent.height - 136 - 24
                clip: true
                spacing: 1
                model: card.treeRows
                boundsBehavior: Flickable.StopAtBounds
                reuseItems: false
                interactive: !card.dragging

                delegate: Item {
                    id: row
                    required property var modelData
                    required property int index
                    readonly property bool isFolder: modelData.kind === "folder"
                    readonly property var m: !isFolder ? (PassData.meta[modelData.path] || null) : null
                    readonly property bool copied: !isFolder && PassData.copied === "pw:" + modelData.path
                    readonly property bool dropHighlight: card.dragging && card.dragTargetRow === row.index
                    readonly property bool dragSource: card.dragging
                        && card.dragSourcePath === modelData.path
                        && card.dragSourceKind === modelData.kind
                    readonly property real cx: card.contentX(modelData.depth)
                    width: ListView.view.width
                    height: isFolder ? 38 : 48

                    // Soft row background: folders read as section headers,
                    // entries light up on hover. The drop target gets an
                    // accent outline while something is dragged over it.
                    Rectangle {
                        anchors.fill: parent
                        anchors.topMargin: 1
                        anchors.bottomMargin: 1
                        radius: 10
                        color: row.dropHighlight
                            ? Theme.alpha(Theme.accent, 0.14)
                            : row.isFolder
                                ? (rowHover.hovered ? Theme.surfaceHover : Theme.alpha(Theme.text, 0.035))
                                : (rowHover.hovered ? Theme.surface : "transparent")
                        border.width: row.dropHighlight ? 1 : 0
                        border.color: Theme.alpha(Theme.accent, 0.75)
                        Behavior on color { ColorAnimation { duration: 120 } }
                    }

                    // Subtle vertical rails for ancestors that continue below.
                    Repeater {
                        model: row.modelData.rails
                        delegate: Rectangle {
                            required property bool modelData
                            required property int index
                            visible: modelData
                            x: card.guideX(index)
                            y: 0
                            width: 1
                            height: row.height
                            color: Theme.alpha(Theme.text, 0.075)
                        }
                    }

                    // The curved branch that joins this row to its parent.
                    Shape {
                        id: branch
                        anchors.fill: parent
                        preferredRendererType: Shape.CurveRenderer
                        readonly property real railX: card.guideX(row.modelData.depth)
                        readonly property real endX: row.cx - 4
                        readonly property real cy: row.height / 2
                        readonly property bool firstRoot: row.modelData.first === true

                        ShapePath {
                            strokeWidth: 1.2
                            strokeColor: Theme.alpha(Theme.text, 0.12)
                            fillColor: "transparent"
                            capStyle: ShapePath.RoundCap
                            joinStyle: ShapePath.RoundJoin
                            startX: branch.railX
                            startY: branch.firstRoot ? branch.cy : 0
                            PathLine { x: branch.railX; y: branch.firstRoot ? branch.cy : branch.cy - 5 }
                            PathQuad { x: branch.railX + 5; y: branch.cy
                                       controlX: branch.railX; controlY: branch.cy }
                            PathLine { x: branch.endX; y: branch.cy }
                        }
                        ShapePath {
                            strokeWidth: 1.2
                            strokeColor: row.modelData.last ? "transparent" : Theme.alpha(Theme.text, 0.12)
                            fillColor: "transparent"
                            capStyle: ShapePath.RoundCap
                            startX: branch.railX
                            startY: branch.cy
                            PathLine { x: branch.railX; y: row.height }
                        }
                    }

                    HoverHandler { id: rowHover }
                    MouseArea {
                        anchors.fill: parent
                        // Leave the trailing actions and drag grip to their own
                        // handlers so clicking or dragging them never opens a row.
                        anchors.rightMargin: row.isFolder ? 98 : 54
                        enabled: !card.dragging
                        cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            if (row.isFolder)
                                card.toggleFolder(row.modelData.path)
                            else
                                card.openEntry(row.modelData.path)
                        }
                    }

                    // Folder row: chevron, tinted folder tile, name, count and
                    // hover actions (rename, delete, drag handle).
                    Item {
                        visible: row.isFolder
                        x: row.cx
                        anchors.verticalCenter: parent.verticalCenter
                        width: row.width - row.cx - 10
                        height: 26
                        opacity: row.dragSource ? 0.45 : 1

                        Icon {
                            anchors.verticalCenter: parent.verticalCenter
                            name: row.modelData.expanded ? "chevrondown" : "chevronright"
                            size: 13
                            color: Theme.textMuted
                        }
                        Rectangle {
                            x: 22
                            anchors.verticalCenter: parent.verticalCenter
                            width: 26
                            height: 26
                            radius: 8
                            antialiasing: true
                            color: Theme.alpha(Theme.accent, row.modelData.expanded ? 0.18 : 0.10)
                            Icon {
                                anchors.centerIn: parent
                                name: row.modelData.expanded ? "folder-open" : "folder"
                                size: 15
                                color: Theme.accent
                            }
                        }
                        Text {
                            x: 58
                            anchors.verticalCenter: parent.verticalCenter
                            width: Math.max(24, parent.width - 58 - folderTrailing.width - 8)
                            text: row.modelData.name
                            color: Theme.text
                            elide: Text.ElideRight
                            textFormat: Text.PlainText
                            font.family: Theme.font
                            font.pixelSize: 12.5 * Theme.fontScale
                            font.weight: Font.DemiBold
                        }
                        Row {
                            id: folderTrailing
                            anchors { right: parent.right; verticalCenter: parent.verticalCenter }
                            height: 28
                            spacing: 0

                            Item {
                                visible: row.modelData.count > 0
                                width: visible ? folderCountText.implicitWidth + 12 : 0
                                height: 28
                                Rectangle {
                                    anchors.verticalCenter: parent.verticalCenter
                                    width: parent.width
                                    height: 18
                                    radius: 9
                                    color: Theme.alpha(Theme.text, 0.07)
                                    Text {
                                        id: folderCountText
                                        anchors.centerIn: parent
                                        text: String(row.modelData.count)
                                        color: Theme.textMuted
                                        textFormat: Text.PlainText
                                        font.family: Theme.font
                                        font.pixelSize: 9.5 * Theme.fontScale
                                        font.weight: Font.DemiBold
                                    }
                                }
                            }
                            IconButton {
                                y: 2
                                size: 24
                                iconSize: 12
                                icon: "edit"
                                iconColor: Theme.textMuted
                                opacity: rowHover.hovered ? 1 : 0.6
                                Behavior on opacity { NumberAnimation { duration: 100 } }
                                onClicked: card.startRenameFolder(row.modelData.path)
                            }
                            DragGrip {
                                path: row.modelData.path
                                kind: "folder"
                                label: row.modelData.name
                                opacity: rowHover.hovered ? 1 : 0.55
                                Behavior on opacity { NumberAnimation { duration: 100 } }
                            }
                        }
                    }

                    // Entry row: site favicon, name + username/host, copy and
                    // drag handle.
                    Item {
                        visible: !row.isFolder
                        x: row.cx
                        anchors.verticalCenter: parent.verticalCenter
                        width: row.width - row.cx - 10
                        height: 34
                        opacity: row.dragSource ? 0.45 : 1

                        SiteIcon {
                            box: 30
                            anchors.verticalCenter: parent.verticalCenter
                            name: row.modelData.path
                            url: row.m && row.m.url ? row.m.url : ""
                        }
                        Column {
                            x: 40
                            anchors.verticalCenter: parent.verticalCenter
                            width: Math.max(30, parent.width - 40 - entryTrailing.width - 6)
                            spacing: 1
                            Text {
                                width: parent.width
                                text: row.modelData.name
                                color: Theme.text
                                elide: Text.ElideRight
                                textFormat: Text.PlainText
                                font.family: Theme.font
                                font.pixelSize: 12.5 * Theme.fontScale
                                font.weight: Font.Medium
                            }
                            Lbl {
                                width: parent.width
                                visible: text !== ""
                                text: card.subtitleOf(row.modelData.path)
                                font.pixelSize: 10 * Theme.fontScale
                            }
                        }
                        Row {
                            id: entryTrailing
                            anchors { right: parent.right; rightMargin: 2; verticalCenter: parent.verticalCenter }
                            height: 28
                            spacing: 0
                            IconButton {
                                size: 28
                                iconSize: 14
                                icon: row.copied ? "check" : "copy"
                                iconColor: row.copied ? Theme.tint(0, 0.2) : Theme.textMuted
                                opacity: rowHover.hovered || row.copied ? 1 : 0.42
                                Behavior on opacity { NumberAnimation { duration: 120 } }
                                onClicked: PassData.copyPasswordOf(row.modelData.path)
                            }
                            DragGrip {
                                path: row.modelData.path
                                kind: "entry"
                                label: row.modelData.name
                                opacity: rowHover.hovered ? 1 : 0.5
                                Behavior on opacity { NumberAnimation { duration: 100 } }
                            }
                        }
                    }
                }
            }

            SchedulerScrollBar {
                flickable: passList
                visible: needed
                anchors { right: parent.right; top: passList.top; bottom: passList.bottom }
                topMargin: 2
                bottomMargin: 2
            }

            Text {
                visible: card.passwordEntries.length > 0 && !card.dragging
                anchors { horizontalCenter: parent.horizontalCenter; bottom: parent.bottom; bottomMargin: 3 }
                text: "Drag the grip to move  ·  use / in a name to set its folder"
                color: Theme.textMuted
                opacity: 0.62
                textFormat: Text.PlainText
                font.family: Theme.font
                font.pixelSize: 9 * Theme.fontScale
            }

            Column {
                anchors.centerIn: parent
                anchors.verticalCenterOffset: 52
                width: parent.width - 80
                spacing: 8
                visible: card.filtered.length === 0
                Icon {
                    anchors.horizontalCenter: parent.horizontalCenter
                    name: card.query !== "" ? "search" : "key"
                    size: 26
                    color: Theme.textMuted
                    opacity: 0.7
                }
                Text {
                    width: parent.width
                    horizontalAlignment: Text.AlignHCenter
                    wrapMode: Text.Wrap
                    color: Theme.textMuted
                    textFormat: Text.PlainText
                    font.family: Theme.font
                    font.pixelSize: 12 * Theme.fontScale
                    text: card.query !== "" ? "Nothing matches \u201C" + card.query.trim() + "\u201D"
                        : "No passwords yet"
                }
                Button {
                    anchors.horizontalCenter: parent.horizontalCenter
                    visible: card.query === ""
                    kind: "primary"
                    icon: "plus"
                    label: "Add password"
                    onClicked: card.startAdd()
                }
            }

            // Floating pill that follows the pointer while dragging a row.
            Rectangle {
                id: dragPreview
                visible: card.dragging && card.dragPreviewName !== ""
                x: card.dragPreviewX
                y: card.dragPreviewY
                width: 190
                height: 34
                radius: 10
                antialiasing: true
                color: Theme.surfaceHover
                border.width: 1
                border.color: card.dragHasTarget ? Theme.accent : Theme.alpha(Theme.text, 0.18)
                z: 60

                Row {
                    anchors { fill: parent; leftMargin: 12; rightMargin: 12 }
                    spacing: 7
                    Icon {
                        anchors.verticalCenter: parent.verticalCenter
                        name: card.dragSourceKind === "folder" ? "folder" : "key"
                        size: 14
                        color: card.dragHasTarget ? Theme.accent : Theme.textMuted
                    }
                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        width: parent.width - 21
                        text: card.dragPreviewName
                        color: Theme.text
                        elide: Text.ElideRight
                        textFormat: Text.PlainText
                        font.family: Theme.font
                        font.pixelSize: 11.5 * Theme.fontScale
                        font.weight: Font.Medium
                    }
                }
            }

            // New / rename / delete folder dialog.
            Item {
                id: folderOverlay
                anchors.fill: parent
                visible: card.folderAction !== ""
                enabled: visible
                z: 80

                Rectangle {
                    anchors.fill: parent
                    color: "#99000000"
                    MouseArea {
                        anchors.fill: parent
                        onClicked: card.closeFolderDialog()
                    }
                }

                Rectangle {
                    id: folderPanel
                    anchors.centerIn: parent
                    width: Math.min(parent.width - 48, 320)
                    height: folderCol.implicitHeight + 32
                    radius: 16
                    color: Theme.bg
                    border.width: 1
                    border.color: Theme.alpha(Theme.text, 0.10)

                    MouseArea { anchors.fill: parent }

                    Column {
                        id: folderCol
                        x: 16
                        y: 16
                        width: parent.width - 32
                        spacing: 10

                        Text {
                            width: parent.width
                            text: card.folderAction === "new" ? "New folder"
                                : card.folderAction === "rename" ? "Rename or move folder" : "Delete folder"
                            color: Theme.text
                            textFormat: Text.PlainText
                            font.family: Theme.font
                            font.pixelSize: 14 * Theme.fontScale
                            font.weight: Font.DemiBold
                        }

                        Rectangle {
                            visible: card.folderAction !== "delete"
                            width: parent.width
                            height: 36
                            radius: 10
                            color: Theme.surface
                            border.width: 1
                            border.color: folderInput.activeFocus ? Theme.alpha(Theme.accent, 0.7) : "transparent"
                            Behavior on border.color { ColorAnimation { duration: 160 } }

                            PInput {
                                id: folderInput
                                anchors { fill: parent; leftMargin: 12; rightMargin: 12 }
                                onAccepted: card.submitFolderDialog()
                                Keys.onEscapePressed: card.closeFolderDialog()
                            }
                            Lbl {
                                x: 12
                                anchors.verticalCenter: parent.verticalCenter
                                visible: folderInput.text === "" && !folderInput.activeFocus
                                text: card.folderAction === "rename" ? card.folderTarget : "mail/work"
                                opacity: 0.7
                            }
                        }

                        Text {
                            visible: card.folderAction === "rename"
                            width: parent.width
                            wrapMode: Text.Wrap
                            text: "Use / to set the directory: archive/finance moves the folder into archive and renames it finance."
                            color: Theme.textMuted
                            textFormat: Text.PlainText
                            font.family: Theme.font
                            font.pixelSize: 10.5 * Theme.fontScale
                            lineHeight: 1.2
                        }

                        // Keep destructive folder management in the folder
                        // editor instead of showing a trash icon on every row.
                        Item {
                            visible: card.folderAction === "rename"
                            width: parent.width
                            height: visible ? 22 : 0

                            Text {
                                id: removeFolderText
                                anchors.left: parent.left
                                anchors.verticalCenter: parent.verticalCenter
                                text: "Remove this folder"
                                color: removeFolderMouse.containsMouse
                                    ? "#FF5E54" : Theme.tint(2, 0.3)
                                textFormat: Text.PlainText
                                font.family: Theme.font
                                font.pixelSize: 10.5 * Theme.fontScale
                                font.weight: Font.Medium
                            }
                            MouseArea {
                                id: removeFolderMouse
                                anchors.fill: parent
                                cursorShape: Qt.PointingHandCursor
                                onClicked: {
                                    card.folderError = ""
                                    card.folderAction = "delete"
                                }
                            }
                        }

                        Text {
                            visible: card.folderAction === "delete"
                            width: parent.width
                            wrapMode: Text.Wrap
                            text: card.folderDeleteText(card.folderTarget)
                            color: Theme.textMuted
                            textFormat: Text.PlainText
                            font.family: Theme.font
                            font.pixelSize: 11.5 * Theme.fontScale
                            lineHeight: 1.25
                        }

                        Text {
                            visible: card.folderError !== ""
                            width: parent.width
                            wrapMode: Text.Wrap
                            text: card.folderError
                            color: Theme.tint(2, 0.3)
                            textFormat: Text.PlainText
                            font.family: Theme.font
                            font.pixelSize: 10.5 * Theme.fontScale
                        }

                        Row {
                            width: parent.width
                            height: 34
                            spacing: 8
                            Item {
                                width: Math.max(0, parent.width - cancelFolder.width - folderConfirm.width - parent.spacing)
                                height: 1
                            }
                            Button {
                                id: cancelFolder
                                kind: "plain"
                                label: "Cancel"
                                implicitHeight: 34
                                onClicked: card.closeFolderDialog()
                            }
                            Rectangle {
                                id: folderConfirm
                                readonly property bool danger: card.folderAction === "delete"
                                width: folderConfirmText.implicitWidth + 28
                                height: 34
                                radius: 11
                                antialiasing: true
                                color: danger
                                    ? (folderConfirmMouse.containsMouse ? "#FF5E54" : Theme.critical)
                                    : (folderConfirmMouse.containsMouse ? "#2A93FF" : Theme.accent)
                                scale: folderConfirmMouse.pressed ? 0.97 : 1
                                Behavior on color { ColorAnimation { duration: 120 } }
                                Behavior on scale { NumberAnimation { duration: 90 } }
                                Text {
                                    id: folderConfirmText
                                    anchors.centerIn: parent
                                    text: card.folderAction === "new" ? "Create"
                                        : card.folderAction === "rename" ? "Rename" : "Delete"
                                    color: "#FFFFFF"
                                    textFormat: Text.PlainText
                                    font.family: Theme.font
                                    font.pixelSize: 12 * Theme.fontScale
                                    font.weight: Font.DemiBold
                                }
                                MouseArea {
                                    id: folderConfirmMouse
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: card.submitFolderDialog()
                                }
                            }
                        }
                    }
                }
            }
        }

        // --------------------------------------------------------------- otp
        Pg {
            name: "otp"

            Item {
                x: 16
                y: 105
                width: parent.width - 32
                height: 22
                Icon {
                    anchors.verticalCenter: parent.verticalCenter
                    name: PassData.metaErrors.length > 0 ? "shieldalert" : "timer"
                    size: 14
                    color: PassData.metaErrors.length > 0 ? Theme.warning : Theme.textMuted
                }
                Text {
                    x: 21
                    anchors.verticalCenter: parent.verticalCenter
                    width: parent.width - 21
                    text: PassData.metaErrors.length > 0
                        ? PassData.metaErrors.length + " entr" + (PassData.metaErrors.length === 1 ? "y" : "ies")
                          + " couldn't be scanned — tap for details"
                        : "One-time codes"
                    color: PassData.metaErrors.length > 0 ? Theme.warning : Theme.textMuted
                    textFormat: Text.PlainText
                    font.family: Theme.font
                    font.pixelSize: 10 * Theme.fontScale
                    elide: Text.ElideRight
                }
                MouseArea {
                    anchors.fill: parent
                    enabled: PassData.metaErrors.length > 0
                    cursorShape: Qt.PointingHandCursor
                    onClicked: card.showMetaErrors()
                }
            }

            ListView {
                id: otpList
                x: 10
                y: 130
                width: parent.width - 20
                height: parent.height - 130 - 10
                clip: true
                spacing: 2
                model: card.filteredOtp
                boundsBehavior: Flickable.StopAtBounds
                reuseItems: false

                delegate: Item {
                    id: orow
                    required property var modelData
                    readonly property var m: modelData || ({})
                    readonly property var c: PassData.codes[m.id] || null
                    readonly property real secs: c && c.period ? PassData.secondsLeft(m.id, card.now) : 0
                    readonly property bool soon: c && c.code !== undefined && secs <= 5
                    readonly property bool copied: PassData.copied === "otp:" + m.id
                    width: ListView.view.width - 8
                    height: 62

                    Rectangle {
                        anchors.fill: parent
                        radius: 12
                        color: oHover.hovered ? Theme.surface : "transparent"
                        Behavior on color { ColorAnimation { duration: 120 } }
                    }
                    SiteIcon {
                        x: 9
                        anchors.verticalCenter: parent.verticalCenter
                        box: 34
                        name: orow.m.name
                        url: PassData.meta[orow.m.name] && PassData.meta[orow.m.name].url
                            ? PassData.meta[orow.m.name].url : ""
                    }
                    Column {
                        x: 56
                        anchors.verticalCenter: parent.verticalCenter
                        width: parent.width - 56 - 144
                        spacing: 2
                        Text {
                            width: parent.width
                            text: orow.m.issuer || card.baseOf(orow.m.name)
                            color: Theme.text
                            elide: Text.ElideRight
                            textFormat: Text.PlainText
                            font.family: Theme.font
                            font.pixelSize: 13 * Theme.fontScale
                            font.weight: Font.Medium
                        }
                        Lbl {
                            width: parent.width
                            text: orow.m.account || orow.m.name
                            font.pixelSize: 10.5 * Theme.fontScale
                        }
                    }

                    IconButton {
                        z: 2
                        anchors { right: parent.right; rightMargin: 108; verticalCenter: parent.verticalCenter }
                        size: 30
                        iconSize: 14
                        icon: "edit"
                        tonal: true
                        onClicked: card.openEntry(orow.m.name)
                    }

                    Column {
                        anchors { right: parent.right; rightMargin: 12; verticalCenter: parent.verticalCenter }
                        spacing: 5
                        Text {
                            anchors.right: parent.right
                            text: orow.copied ? "Copied"
                                : orow.c && orow.c.error ? (orow.m.type === "hotp" ? "HOTP" : "invalid")
                                : orow.c && orow.c.code ? card.groupCode(orow.c.code)
                                : "\u00B7\u00B7\u00B7 \u00B7\u00B7\u00B7"
                            color: orow.copied ? Theme.tint(0, 0.2)
                                : orow.c && orow.c.error ? Theme.tint(2, 0.3)
                                : orow.soon ? Theme.warning : Theme.accent
                            textFormat: Text.PlainText
                            font.family: Theme.font
                            font.pixelSize: 17 * Theme.fontScale
                            font.weight: Font.DemiBold
                            Behavior on color { ColorAnimation { duration: 200 } }
                        }
                        Rectangle {
                            anchors.right: parent.right
                            width: 88
                            height: 3
                            radius: 1.5
                            color: Theme.alpha(Theme.text, 0.08)
                            opacity: orow.c && orow.c.code ? 1 : 0
                            Rectangle {
                                height: parent.height
                                radius: parent.radius
                                width: orow.c && orow.c.period
                                    ? parent.width * Math.max(0, Math.min(1, orow.secs / orow.c.period)) : 0
                                color: orow.soon ? Theme.warning : Theme.accent
                                Behavior on width { NumberAnimation { duration: 1000 } }
                                Behavior on color { ColorAnimation { duration: 200 } }
                            }
                        }
                    }

                    HoverHandler { id: oHover }
                    MouseArea {
                        anchors.fill: parent
                        cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            if (orow.c && orow.c.code)
                                PassData.copyText(orow.c.code, "otp:" + orow.m.id)
                        }
                    }
                }
            }

            SchedulerScrollBar {
                flickable: otpList
                visible: needed
                anchors { right: parent.right; top: otpList.top; bottom: otpList.bottom }
                topMargin: 2
                bottomMargin: 2
            }

            Column {
                anchors.centerIn: parent
                anchors.verticalCenterOffset: 52
                width: parent.width - 80
                spacing: 8
                visible: card.filteredOtp.length === 0
                Icon {
                    anchors.horizontalCenter: parent.horizontalCenter
                    name: "timer"
                    size: 26
                    color: Theme.textMuted
                    opacity: 0.7
                }
                Text {
                    width: parent.width
                    horizontalAlignment: Text.AlignHCenter
                    wrapMode: Text.Wrap
                    color: Theme.textMuted
                    textFormat: Text.PlainText
                    font.family: Theme.font
                    font.pixelSize: 12 * Theme.fontScale
                    text: card.query !== "" ? "Nothing matches \u201C" + card.query.trim() + "\u201D"
                        : !PassData.metaReady ? "Looking for one-time links\u2026"
                        : PassData.metaErrors.length > 0 ? "Some entries could not be scanned. Tap the warning above for details."
                        : "No one-time codes yet. Add an otpauth:// link to an entry."
                }
            }
        }

        // ------------------------------------------------------------ detail
        Pg {
            name: "detail"

            Item {
                x: 14
                y: 14
                width: parent.width - 28
                height: 36

                IconButton {
                    size: 32
                    iconSize: 16
                    icon: "chevronleft"
                    tonal: true
                    anchors.verticalCenter: parent.verticalCenter
                    onClicked: card.back()
                }
                Column {
                    x: 42
                    anchors.verticalCenter: parent.verticalCenter
                    width: parent.width - 42 - 76
                    spacing: 1
                    Lbl {
                        width: parent.width
                        visible: card.folderOf(card.openName) !== ""
                        text: card.folderOf(card.openName)
                        font.pixelSize: 10 * Theme.fontScale
                    }
                    Text {
                        width: parent.width
                        text: card.baseOf(card.openName)
                        color: Theme.text
                        elide: Text.ElideRight
                        textFormat: Text.PlainText
                        font.family: Theme.font
                        font.pixelSize: 15 * Theme.fontScale
                        font.weight: Font.DemiBold
                    }
                }
                Row {
                    anchors { right: parent.right; verticalCenter: parent.verticalCenter }
                    spacing: 4
                    IconButton {
                        size: 32
                        iconSize: 15
                        icon: "edit"
                        tonal: true
                        enabled: card.detail !== null
                        onClicked: card.startEdit()
                    }
                }
            }

            Flickable {
                id: detailFlick
                x: 14
                y: 62
                width: parent.width - 28
                height: parent.height - 62 - 12
                contentHeight: detailColumn.height
                clip: true
                boundsBehavior: Flickable.StopAtBounds
                flickableDirection: Flickable.VerticalFlick
                opacity: card.detail ? 1 : 0
                enabled: card.detail !== null
                Behavior on opacity { NumberAnimation { duration: 200 } }

                Column {
                    id: detailColumn
                    width: parent.width
                    spacing: 8

                    InfoRow {
                        visible: !!card.detail && card.detail.user !== ""
                        label: "Username"
                        glyph: "user"
                        value: card.detail ? card.detail.user : ""
                        IconButton {
                            readonly property bool done: PassData.copied === "user:" + card.openName
                            size: 32; iconSize: 15
                            icon: done ? "check" : "copy"
                            iconColor: done ? Theme.tint(0, 0.2) : Theme.textMuted
                            onClicked: PassData.copyText(card.detail.user, "user:" + card.openName)
                        }
                    }

                    InfoRow {
                        label: "Password"
                        glyph: "key"
                        value: !card.detail ? ""
                            : card.revealed ? card.detail.password
                            : card.detail.password !== "" ? "\u25CF\u25CF\u25CF\u25CF\u25CF\u25CF\u25CF\u25CF\u25CF\u25CF" : "\u2014"
                        IconButton {
                            size: 32; iconSize: 15
                            icon: card.revealed ? "eyeoff" : "eye"
                            iconColor: Theme.textMuted
                            onClicked: card.revealed = !card.revealed
                        }
                        IconButton {
                            readonly property bool done: PassData.copied === "pw:" + card.openName
                            size: 32; iconSize: 15
                            icon: done ? "check" : "copy"
                            iconColor: done ? Theme.tint(0, 0.2) : Theme.textMuted
                            onClicked: PassData.copyText(card.detail.password, "pw:" + card.openName)
                        }
                    }

                    InfoRow {
                        visible: !!card.detail && card.detail.url !== ""
                        label: "Website"
                        glyph: "link"
                        value: card.detail ? card.detail.url : ""
                        IconButton {
                            visible: !!card.detail && /^https?:\/\//i.test(card.detail.url)
                            size: 32; iconSize: 15
                            icon: "globe"
                            iconColor: Theme.textMuted
                            onClicked: card.openUrl(card.detail.url)
                        }
                        IconButton {
                            readonly property bool done: PassData.copied === "url:" + card.openName
                            size: 32; iconSize: 15
                            icon: done ? "check" : "copy"
                            iconColor: done ? Theme.tint(0, 0.2) : Theme.textMuted
                            onClicked: PassData.copyText(card.detail.url, "url:" + card.openName)
                        }
                    }

                    Rectangle {
                        visible: !!card.detail && card.detail.notes !== ""
                        width: parent.width
                        height: notesCol.implicitHeight + 22
                        radius: 12
                        color: Theme.surface
                        Column {
                            id: notesCol
                            x: 14
                            y: 11
                            width: parent.width - 28
                            spacing: 4
                            Lbl { text: "Notes"; font.pixelSize: 10 * Theme.fontScale; width: parent.width }
                            TextEdit {
                                width: parent.width
                                text: card.detail ? card.detail.notes : ""
                                readOnly: true
                                selectByMouse: true
                                wrapMode: TextEdit.Wrap
                                color: Theme.text
                                selectionColor: Theme.alpha(Theme.accent, 0.5)
                                font.family: Theme.font
                                font.pixelSize: 12 * Theme.fontScale
                                textFormat: TextEdit.PlainText
                            }
                        }
                    }

                    Item { width: 1; height: 56 }
                }
            }

            Icon {
                anchors.centerIn: parent
                name: "spinner"
                size: 22
                color: Theme.textMuted
                opacity: card.detail ? 0 : 1
                visible: opacity > 0.01
                Behavior on opacity { NumberAnimation { duration: 200 } }
                RotationAnimation on rotation {
                    from: 0; to: 360; duration: 900; loops: Animation.Infinite
                    running: !card.detail && card.page === "detail" && card.active
                }
            }

            // Asked before an entry is removed.
            Rectangle {
                id: confirm
                anchors { left: parent.left; right: parent.right; bottom: parent.bottom
                          leftMargin: 14; rightMargin: 14; bottomMargin: 14 }
                height: 52
                radius: 14
                color: "#2A1D1F"
                border.width: 1
                border.color: Theme.alpha(Theme.critical, 0.5)
                opacity: card.confirmDelete ? 1 : 0
                visible: opacity > 0.01
                enabled: card.confirmDelete
                transform: Translate { y: card.confirmDelete ? 0 : 10; Behavior on y { NumberAnimation { duration: 240; easing.type: Easing.OutCubic } } }
                Behavior on opacity { NumberAnimation { duration: 200 } }

                Text {
                    x: 16
                    anchors.verticalCenter: parent.verticalCenter
                    width: parent.width - 16 - 170
                    text: "Delete this entry?"
                    color: Theme.text
                    elide: Text.ElideRight
                    textFormat: Text.PlainText
                    font.family: Theme.font
                    font.pixelSize: 12 * Theme.fontScale
                    font.weight: Font.Medium
                }
                Row {
                    anchors { right: parent.right; rightMargin: 8; verticalCenter: parent.verticalCenter }
                    spacing: 6
                    Button {
                        kind: "plain"
                        label: "Cancel"
                        implicitHeight: 34
                        onClicked: card.confirmDelete = false
                    }
                    Rectangle {
                        width: delText.implicitWidth + 28
                        height: 34
                        radius: 11
                        antialiasing: true
                        color: delMouse.containsMouse ? "#FF5E54" : Theme.critical
                        opacity: PassData.busy === "" ? 1 : 0.5
                        scale: delMouse.pressed ? 0.97 : 1
                        Behavior on color { ColorAnimation { duration: 120 } }
                        Behavior on scale { NumberAnimation { duration: 90 } }
                        Text {
                            id: delText
                            anchors.centerIn: parent
                            text: PassData.busy === "Removing" ? "Deleting\u2026" : "Delete"
                            color: "#FFFFFF"
                            font.family: Theme.font
                            font.pixelSize: 12 * Theme.fontScale
                            font.weight: Font.DemiBold
                        }
                        MouseArea {
                            id: delMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                if (PassData.busy === "")
                                    PassData.remove(card.openName)
                            }
                        }
                    }
                }
            }
        }

        // -------------------------------------------------------------- edit
        Pg {
            name: "edit"

            Item {
                x: 14
                y: 14
                width: parent.width - 28
                height: 36

                IconButton {
                    size: 32
                    iconSize: 16
                    icon: "chevronleft"
                    tonal: true
                    anchors.verticalCenter: parent.verticalCenter
                    onClicked: card.back()
                }
                Text {
                    x: 42
                    anchors.verticalCenter: parent.verticalCenter
                    width: parent.width - 42 - 96
                    text: card.editOrig === "" ? "New password" : "Edit entry"
                    color: Theme.text
                    elide: Text.ElideRight
                    textFormat: Text.PlainText
                    font.family: Theme.font
                    font.pixelSize: 15 * Theme.fontScale
                    font.weight: Font.DemiBold
                }
                Button {
                    anchors { right: parent.right; verticalCenter: parent.verticalCenter }
                    implicitHeight: 32
                    kind: "primary"
                    icon: PassData.busy === "Saving" ? "spinner" : "check"
                    label: PassData.busy === "Saving" ? "Saving" : "Save"
                    enabled: card.canSave && PassData.busy === ""
                    onClicked: card.submit()
                }
            }

            Flickable {
                x: 14
                y: 62
                width: parent.width - 28
                height: parent.height - 62 - 12
                contentHeight: editColumn.height + 8
                clip: true
                boundsBehavior: Flickable.StopAtBounds
                flickableDirection: Flickable.VerticalFlick

                Column {
                    id: editColumn
                    width: parent.width
                    spacing: 6

                    Field {
                        id: nameField
                        label: card.editOrig === "" ? "Name" : "Name or folder/name"
                        hint: "mail/work, or just a name"
                        nextItem: userField.inputItem
                        onAccepted: userField.inputItem.forceActiveFocus()
                    }
                    Lbl {
                        width: parent.width
                        visible: nameField.text.indexOf("/") >= 0
                        text: {
                            const raw = nameField.text.trim().replace(/\\/g, "/").replace(/^\/+|\/+$/g, "")
                            const i = raw.lastIndexOf("/")
                            if (i < 0)
                                return ""
                            const dir = raw.slice(0, i)
                            const base = raw.slice(i + 1)
                            return base === ""
                                ? "Folder: " + dir + "  ·  add a name after /"
                                : "Folder: " + dir + "  ·  Name: " + base
                        }
                        font.pixelSize: 10 * Theme.fontScale
                    }
                    Field {
                        id: userField
                        label: "Username"
                        hint: "optional"
                        nextItem: passField.inputItem
                        onAccepted: passField.inputItem.forceActiveFocus()
                    }
                    Field {
                        id: passField
                        label: "Password"
                        hint: "type one, or press the dice"
                        secret: true
                        generator: true
                        nextItem: urlField.inputItem
                        onAccepted: urlField.inputItem.forceActiveFocus()
                    }
                    Field {
                        id: urlField
                        label: "Website"
                        hint: "optional"
                        nextItem: otpField.inputItem
                        onAccepted: otpField.inputItem.forceActiveFocus()
                    }
                    Field {
                        id: otpField
                        label: "One-time link"
                        hint: "otpauth://totp/\u2026  (optional)"
                        secret: true
                        nextItem: notesEdit
                        onAccepted: card.submit()
                    }

                    Item {
                        width: parent.width
                        height: 18 + notesBox.height
                        Lbl {
                            text: "Notes"
                            font.pixelSize: 10 * Theme.fontScale
                            width: parent.width
                        }
                        Rectangle {
                            id: notesBox
                            y: 18
                            width: parent.width
                            height: Math.max(84, notesEdit.contentHeight + 24)
                            radius: 10
                            color: Theme.surface
                            border.width: 1
                            border.color: notesEdit.activeFocus ? Theme.alpha(Theme.accent, 0.7) : "transparent"
                            Behavior on border.color { ColorAnimation { duration: 160 } }
                            TextEdit {
                                id: notesEdit
                                x: 12
                                y: 12
                                width: parent.width - 24
                                wrapMode: TextEdit.Wrap
                                color: Theme.text
                                selectionColor: Theme.alpha(Theme.accent, 0.5)
                                selectedTextColor: "#FFFFFF"
                                font.family: Theme.font
                                font.pixelSize: 12 * Theme.fontScale
                                textFormat: TextEdit.PlainText
                                selectByMouse: true
                                onTextChanged: if (activeFocus) recentInput.restart()
                                onActiveFocusChanged: card.focusCount = Math.max(0, card.focusCount + (activeFocus ? 1 : -1))
                                Component.onDestruction: if (activeFocus) card.focusCount = Math.max(0, card.focusCount - 1)
                                KeyNavigation.priority: KeyNavigation.BeforeItem
                                KeyNavigation.tab: nameField.inputItem
                            }
                            Lbl {
                                x: 12
                                y: 12
                                visible: notesEdit.text === "" && !notesEdit.activeFocus
                                text: "optional"
                                opacity: 0.7
                            }
                        }
                    }

                    Item { width: 1; height: 8; visible: card.editOrig !== "" }
                    Rectangle {
                        visible: card.editOrig !== ""
                        width: parent.width
                        height: editConfirmDelete ? 78 : 42
                        radius: 11
                        color: Theme.alpha(Theme.critical, 0.07)
                        border.width: 1
                        border.color: Theme.alpha(Theme.critical, 0.24)
                        Behavior on height { NumberAnimation { duration: 180; easing.type: Easing.OutCubic } }

                        Column {
                            anchors.fill: parent
                            anchors.margins: 8
                            spacing: 6

                            Item {
                                width: parent.width
                                height: 26

                                Text {
                                    anchors.left: parent.left
                                    anchors.leftMargin: 0
                                    anchors.right: removeEntryToggle.left
                                    anchors.rightMargin: 8
                                    anchors.verticalCenter: parent.verticalCenter
                                    text: "Remove entry"
                                    color: Theme.text
                                    elide: Text.ElideRight
                                    textFormat: Text.PlainText
                                    font.family: Theme.font
                                    font.pixelSize: 11 * Theme.fontScale
                                    font.weight: Font.Medium
                                }
                                Rectangle {
                                    id: removeEntryToggle
                                    anchors.right: parent.right
                                    anchors.verticalCenter: parent.verticalCenter
                                    width: removeEntryLabel.implicitWidth + 20
                                    height: 26
                                    radius: 8
                                    color: Theme.alpha(Theme.critical, 0.16)
                                    Text {
                                        id: removeEntryLabel
                                        anchors.centerIn: parent
                                        text: card.editConfirmDelete ? "Cancel" : "Remove"
                                        color: Theme.tint(2, 0.2)
                                        font.family: Theme.font
                                        font.pixelSize: 10 * Theme.fontScale
                                    }
                                    MouseArea {
                                        anchors.fill: parent
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: card.editConfirmDelete = !card.editConfirmDelete
                                    }
                                }
                            }

                            Item {
                                visible: card.editConfirmDelete
                                width: parent.width
                                height: 30
                                Text {
                                    anchors.left: parent.left
                                    anchors.right: confirmRemoveButton.left
                                    anchors.rightMargin: 8
                                    anchors.verticalCenter: parent.verticalCenter
                                    text: "Permanently delete this entry?"
                                    color: Theme.textMuted
                                    elide: Text.ElideRight
                                    textFormat: Text.PlainText
                                    font.family: Theme.font
                                    font.pixelSize: 10 * Theme.fontScale
                                }
                                Button {
                                    id: confirmRemoveButton
                                    anchors.right: parent.right
                                    anchors.verticalCenter: parent.verticalCenter
                                    kind: "plain"
                                    label: PassData.busy === "Removing" ? "Removing…" : "Confirm remove"
                                    implicitHeight: 28
                                    enabled: PassData.busy === ""
                                    onClicked: PassData.remove(card.editOrig)
                                }
                            }
                        }
                    }
                }
            }
        }

        // ---------------------------------------------------------- settings
        Pg {
            name: "settings"

            Item {
                x: 14
                y: 14
                width: parent.width - 28
                height: 36

                IconButton {
                    size: 32
                    iconSize: 16
                    icon: "chevronleft"
                    tonal: true
                    anchors.verticalCenter: parent.verticalCenter
                    onClicked: card.closeSettings()
                }
                Text {
                    x: 42
                    anchors.verticalCenter: parent.verticalCenter
                    width: parent.width - 42
                    text: "Backup & restore"
                    color: Theme.text
                    elide: Text.ElideRight
                    textFormat: Text.PlainText
                    font.family: Theme.font
                    font.pixelSize: 15 * Theme.fontScale
                    font.weight: Font.DemiBold
                }
            }

            Flickable {
                id: settingsFlick
                x: 14
                y: 62
                width: parent.width - 28
                height: parent.height - 62 - 10
                contentHeight: settingsColumn.height + 8
                clip: true
                boundsBehavior: Flickable.StopAtBounds
                flickableDirection: Flickable.VerticalFlick

                Column {
                    id: settingsColumn
                    width: parent.width
                    spacing: 10

                    Rectangle {
                        width: parent.width
                        height: backupCol.implicitHeight + 24
                        radius: 12
                        color: Theme.surface
                        border.width: 1
                        border.color: Theme.alpha(Theme.text, 0.05)

                        Column {
                            id: backupCol
                            x: 12
                            y: 12
                            width: parent.width - 24
                            spacing: 7

                            Text {
                                width: parent.width
                                text: "Back up the password store"
                                color: Theme.text
                                textFormat: Text.PlainText
                                font.family: Theme.font
                                font.pixelSize: 12.5 * Theme.fontScale
                                font.weight: Font.DemiBold
                            }
                            Text {
                                width: parent.width
                                wrapMode: Text.Wrap
                                text: "Saves one zip with the whole pass store and its GPG public and private keys. Keep it somewhere safe: it contains the encrypted keys and all your password entries."
                                color: Theme.textMuted
                                textFormat: Text.PlainText
                                font.family: Theme.font
                                font.pixelSize: 10.5 * Theme.fontScale
                                lineHeight: 1.2
                            }
                            Text {
                                width: parent.width
                                visible: PassData.backupDir !== ""
                                elide: Text.ElideMiddle
                                text: "Backup folder: " + card.shortPath(PassData.backupDir)
                                color: Theme.textMuted
                                textFormat: Text.PlainText
                                font.family: Theme.font
                                font.pixelSize: 9.5 * Theme.fontScale
                            }
                            Row {
                                spacing: 8
                                Button {
                                    implicitHeight: 34
                                    kind: "primary"
                                    icon: PassData.backupBusy ? "spinner" : "download"
                                    label: PassData.backupBusy ? "Backing up…" : "Back up now"
                                    enabled: PassData.unlocked && !PassData.backupBusy
                                    onClicked: PassData.backupPassStore()
                                }
                            }
                            Text {
                                width: parent.width
                                visible: !PassData.unlocked
                                wrapMode: Text.Wrap
                                text: "Unlock the password store first: the private key needs your master password to be exported."
                                color: Theme.warning
                                textFormat: Text.PlainText
                                font.family: Theme.font
                                font.pixelSize: 10 * Theme.fontScale
                                lineHeight: 1.2
                            }
                            Text {
                                width: parent.width
                                visible: PassData.backupMessage !== ""
                                wrapMode: Text.Wrap
                                text: PassData.backupMessage
                                color: PassData.backupOk ? Theme.tint(0, 0.25) : Theme.tint(2, 0.3)
                                textFormat: Text.PlainText
                                font.family: Theme.font
                                font.pixelSize: 10.5 * Theme.fontScale
                                lineHeight: 1.2
                            }
                        }
                    }

                    Rectangle {
                        width: parent.width
                        height: restoreCardCol.implicitHeight + 24
                        radius: 12
                        color: Theme.surface
                        border.width: 1
                        border.color: Theme.alpha(Theme.text, 0.05)

                        Column {
                            id: restoreCardCol
                            x: 12
                            y: 12
                            width: parent.width - 24
                            spacing: 7

                            Text {
                                width: parent.width
                                text: "Restore from a backup"
                                color: Theme.text
                                textFormat: Text.PlainText
                                font.family: Theme.font
                                font.pixelSize: 12.5 * Theme.fontScale
                                font.weight: Font.DemiBold
                            }
                            Text {
                                width: parent.width
                                wrapMode: Text.Wrap
                                text: "Replaces the current password store and imports the GPG keys from a backup zip. When the store is unlocked, what is here now is saved as a pre-restore zip first."
                                color: Theme.textMuted
                                textFormat: Text.PlainText
                                font.family: Theme.font
                                font.pixelSize: 10.5 * Theme.fontScale
                                lineHeight: 1.2
                            }
                            Row {
                                visible: card.settingsEdit !== "restore"
                                spacing: 8
                                Button {
                                    implicitHeight: 34
                                    kind: "tonal"
                                    icon: "folder"
                                    label: "Restore from file…"
                                    enabled: !PassData.backupBusy
                                    onClicked: card.openRestoreEditor("")
                                }
                            }

                            Column {
                                id: restoreEditorCol
                                visible: card.settingsEdit === "restore"
                                width: parent.width
                                spacing: 7

                                Row {
                                    width: parent.width
                                    spacing: 6
                                    Rectangle {
                                        width: parent.width - browseRestoreBtn.width - parent.spacing
                                        height: 34
                                        radius: 10
                                        color: Theme.alpha(Theme.text, 0.05)
                                        border.width: 1
                                        border.color: restorePathInput.activeFocus
                                            ? Theme.alpha(Theme.accent, 0.7)
                                            : Theme.alpha(Theme.text, 0.1)
                                        Behavior on border.color { ColorAnimation { duration: 140 } }
                                        PInput {
                                            id: restorePathInput
                                            anchors { fill: parent; leftMargin: 11; rightMargin: 11 }
                                            onTextChanged: {
                                                card.restorePath = text
                                                if (card.restoreConfirm)
                                                    card.restoreConfirm = false
                                                if (card.restoreError !== "")
                                                    card.restoreError = ""
                                            }
                                            onAccepted: card.submitRestore()
                                            Keys.onEscapePressed: card.closeRestoreEditor()
                                        }
                                        Lbl {
                                            x: 11
                                            anchors.verticalCenter: parent.verticalCenter
                                            visible: restorePathInput.text === "" && !restorePathInput.activeFocus
                                            text: "/path/to/pass-backup.zip"
                                            opacity: 0.7
                                        }
                                    }
                                    Button {
                                        id: browseRestoreBtn
                                        implicitHeight: 34
                                        kind: "tonal"
                                        icon: "folder"
                                        label: "Browse"
                                        enabled: !PassData.picking && !PassData.backupBusy
                                        onClicked: card.browseRestore()
                                    }
                                }
                                Text {
                                    visible: card.restoreError !== ""
                                    width: parent.width
                                    wrapMode: Text.Wrap
                                    text: card.restoreError
                                    color: Theme.tint(2, 0.3)
                                    textFormat: Text.PlainText
                                    font.family: Theme.font
                                    font.pixelSize: 10.5 * Theme.fontScale
                                }
                                Text {
                                    visible: card.restoreConfirm
                                    width: parent.width
                                    wrapMode: Text.Wrap
                                    text: "This will replace your current password store and keys. Press Confirm restore to continue."
                                    color: Theme.warning
                                    textFormat: Text.PlainText
                                    font.family: Theme.font
                                    font.pixelSize: 10.5 * Theme.fontScale
                                    lineHeight: 1.2
                                }
                                Row {
                                    spacing: 8
                                    Button {
                                        implicitHeight: 34
                                        kind: "primary"
                                        icon: PassData.backupBusy ? "spinner" : "restart"
                                        label: PassData.backupBusy ? "Restoring…"
                                            : card.restoreConfirm ? "Confirm restore" : "Restore"
                                        enabled: card.restorePath.trim() !== "" && !PassData.backupBusy
                                        onClicked: card.submitRestore()
                                    }
                                    Button {
                                        implicitHeight: 34
                                        kind: "plain"
                                        label: "Cancel"
                                        enabled: !PassData.backupBusy
                                        onClicked: card.closeRestoreEditor()
                                    }
                                }
                            }
                        }
                    }

                    Rectangle {
                        visible: PassData.passBackups.length > 0
                        width: parent.width
                        height: recentCol.implicitHeight + 24
                        radius: 12
                        color: Theme.surface
                        border.width: 1
                        border.color: Theme.alpha(Theme.text, 0.05)

                        Column {
                            id: recentCol
                            x: 12
                            y: 12
                            width: parent.width - 24
                            spacing: 7

                            Text {
                                width: parent.width
                                text: "Recent backups"
                                color: Theme.text
                                textFormat: Text.PlainText
                                font.family: Theme.font
                                font.pixelSize: 12.5 * Theme.fontScale
                                font.weight: Font.DemiBold
                            }
                            Repeater {
                                model: PassData.passBackups.slice(0, 6)
                                delegate: Rectangle {
                                    id: backupRow
                                    required property var modelData
                                    width: parent.width
                                    height: 46
                                    radius: 9
                                    color: Theme.alpha(Theme.text, 0.04)

                                    Column {
                                        anchors { left: parent.left; leftMargin: 10; right: restoreRowBtn.left
                                                  rightMargin: 8; verticalCenter: parent.verticalCenter }
                                        spacing: 2
                                        Text {
                                            width: parent.width
                                            text: PassData.backupWhen(backupRow.modelData.createdAtMs)
                                                + (backupRow.modelData.auto ? "  ·  before a restore" : "")
                                            color: Theme.text
                                            elide: Text.ElideRight
                                            textFormat: Text.PlainText
                                            font.family: Theme.font
                                            font.pixelSize: 10.5 * Theme.fontScale
                                            font.weight: Font.Medium
                                        }
                                        Text {
                                            width: parent.width
                                            text: PassData.describeBackup(backupRow.modelData.summary)
                                            color: Theme.textMuted
                                            elide: Text.ElideRight
                                            textFormat: Text.PlainText
                                            font.family: Theme.font
                                            font.pixelSize: 9.5 * Theme.fontScale
                                        }
                                    }
                                    Button {
                                        id: restoreRowBtn
                                        anchors { right: parent.right; rightMargin: 6; verticalCenter: parent.verticalCenter }
                                        implicitHeight: 28
                                        kind: "tonal"
                                        label: "Restore…"
                                        enabled: !PassData.backupBusy
                                        onClicked: card.openRestoreEditor(backupRow.modelData.path)
                                    }
                                }
                            }
                        }
                    }
                }
            }

            SchedulerScrollBar {
                flickable: settingsFlick
                visible: needed
                anchors { right: parent.right; top: settingsFlick.top; bottom: settingsFlick.bottom }
                topMargin: 2
                bottomMargin: 2
            }
        }

    }

    // ------------------------------------------------- toast: errors, copied
    Rectangle {
        id: toast
        property string title: ""
        property string body: ""
        property bool isError: false
        readonly property bool shown: PassData.error !== "" || PassData.copied !== ""

        anchors { horizontalCenter: parent.horizontalCenter; bottom: parent.bottom; bottomMargin: 14 }
        width: parent.width - 28
        height: toastCol.implicitHeight + 20
        radius: 13
        antialiasing: true
        color: "#2A2A2E"
        border.width: 1
        border.color: isError ? Theme.alpha(Theme.tint(2, 0.3), 0.6) : "#22FFFFFF"
        z: 20
        opacity: shown ? 1 : 0
        visible: opacity > 0.01
        transform: Translate { y: toast.shown ? 0 : 8; Behavior on y { NumberAnimation { duration: 260; easing.type: Easing.OutCubic } } }
        Behavior on opacity { NumberAnimation { duration: 200 } }

        Connections {
            target: PassData
            function onErrorChanged() {
                if (PassData.error === "")
                    return
                toast.title = PassData.error
                toast.body = PassData.errorDetail
                toast.isError = true
            }
            function onCopiedChanged() {
                if (PassData.copied === "" || PassData.error !== "")
                    return
                toast.title = "Copied"
                toast.body = "Clears from the clipboard in " + PassData.clipboardSeconds + " s"
                toast.isError = false
            }
        }

        Column {
            id: toastCol
            anchors { left: parent.left; right: parent.right; verticalCenter: parent.verticalCenter
                      leftMargin: 18; rightMargin: 18 }
            spacing: 2
            Text {
                id: toastTitle
                width: parent.width
                text: toast.title
                color: toast.isError ? Theme.tint(2, 0.3) : Theme.text
                elide: Text.ElideRight
                textFormat: Text.PlainText
                font.family: Theme.font
                font.pixelSize: 12 * Theme.fontScale
                font.weight: Font.DemiBold
            }
            Text {
                id: toastBody
                width: parent.width
                visible: toast.body !== ""
                text: toast.body
                color: Theme.textMuted
                wrapMode: Text.Wrap
                maximumLineCount: 3
                elide: Text.ElideRight
                textFormat: Text.PlainText
                font.family: Theme.font
                font.pixelSize: 10.5 * Theme.fontScale
            }
        }
        MouseArea {
            anchors.fill: parent
            onClicked: if (toast.isError) PassData.dismissError()
        }
    }
}
