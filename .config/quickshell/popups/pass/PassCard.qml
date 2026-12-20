import Quickshell
import QtQuick
import QtQuick.Shapes
import "../../common"

// Password card for a `pass` store.
//
//   setup   first-run helper: create the GPG key pair and the password store
//   lock    master password prompt (the passphrase of the store's GPG key)
//   list    unified tree: passwords and one-time codes side by side
//   detail  one entry: user, password + one-time codes, link, notes; edit
//   edit    add a new entry or change one (also renames it)
//   settings auto-lock timeout, manual lock, backup and restore
//
// Pages cross-fade and slide a little in the direction of travel. The card
// is taller once unlocked; the shared popup frame animates that change.
Rectangle {
    id: card

    property bool active: false
    signal closeRequested()

    property string page: "lock"        // setup | lock | list | detail | edit | settings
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

    // First-run setup page state.
    property string setupChoice: "new"   // "new" | "existing"
    property int setupKeyIndex: 0
    property string setupError: ""
    property string setupErrorDetail: ""
    property string pendingSetupPass: ""

    // Holds the popup open with the pointer elsewhere, only while keys are
    // actually being pressed. A box that merely has focus (the lock screen
    // focuses its own) must not keep the popup on screen.
    readonly property bool typing: active && (focusCount > 0 && recentInput.running
        || PassData.picking)
    Timer { id: recentInput; interval: 4000 }
    readonly property string query: search.text
    readonly property var order: ({ setup: 0, lock: 1, list: 2, detail: 3, edit: 4, settings: 5 })
    readonly property int pageOrder: order[page] !== undefined ? order[page] : 0
    readonly property var detail: PassData.detail && PassData.detail.name === openName
        ? PassData.detail : null
    readonly property var detailOtps: {
        const d = detail
        if (!d)
            return []
        const uris = Array.isArray(d.otps) && d.otps.length ? d.otps
            : d.otp ? [d.otp] : []
        const info = (PassData.meta[openName] && Array.isArray(PassData.meta[openName].otps))
            ? PassData.meta[openName].otps : []
        return uris.map((uri, i) => {
            const item = info[i] || {}
            return {
                id: openName + "::otp:" + i,
                uri: uri,
                issuer: item.issuer || "",
                account: item.account || "",
                type: item.type || (/^otpauth:\/\/hotp/i.test(uri) ? "hotp" : "totp")
            }
        })
    }
    readonly property bool canSave: nameField.text.trim() !== ""
        && (passField.text !== "" || otpField.text.trim() !== "" || editExtraOtps.length > 0)
    readonly property bool setupBlockedStore: PassData.statusKnown && PassData.storeExists
        && PassData.storeConfigured && !PassData.storeRecipients.some(r => r.secret)
    readonly property bool setupReady: PassData.statusKnown && !PassData.gpgMissing
        && (!PassData.storeExists || !PassData.storeConfigured
            || !PassData.storeRecipients.some(r => r.secret))

    implicitWidth: 380
    implicitHeight: (PassData.unlocked || page === "settings" || page === "setup") ? 500 : lockColumn.height + 56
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
    // Metadata lines stacked under the account name in a tree row: just the
    // username/email. The website address is shown after opening the entry.
    // Standalone OTP entries without a user show issuer/account instead.
    function metaLinesOf(name) {
        const m = PassData.meta[name]
        if (!m)
            return []
        const out = []
        function add(value) {
            const text = String(value || "").trim()
            if (text === "")
                return
            const lower = text.toLowerCase()
            for (let i = 0; i < out.length; i++) {
                if (out[i].toLowerCase() === lower)
                    return
            }
            out.push(text)
        }
        add(m.user)
        if (out.length === 0) {
            for (const o of metaOtps(name)) {
                add(o.issuer || "")
                add(o.account || "")
                if (out.length > 0)
                    break
            }
        }
        return out
    }
    function metaOtps(name) {
        const m = PassData.meta[name]
        if (!m)
            return []
        if (Array.isArray(m.otps) && m.otps.length)
            return m.otps
        return m.otp ? [{ uri: m.otp, issuer: m.issuer || "", account: m.account || "",
                          type: "totp" }] : []
    }
    function searchTextOf(name) {
        const m = PassData.meta[name]
        if (!m)
            return ""
        const parts = [m.user || "", m.url || ""]
        for (const o of metaOtps(name))
            parts.push(o.issuer || "", o.account || "")
        return parts.join(" ")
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

    // Every entry lives in one tree: passwords, one-time codes and entries
    // that hold both. Standalone OTP entries are no longer kept aside.
    readonly property var treeEntries: PassData.entries
    readonly property var filtered: {
        return treeEntries.filter(n => matches(n, searchTextOf(n)))
    }
    readonly property var visibleFolders: PassData.folders || []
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
        for (const name of treeEntries) {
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
                // Entries belonging to this folder come before subfolders,
                // then each group is sorted by name.
                if (a.kind !== b.kind)
                    return a.kind === "entry" ? -1 : 1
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

    // Rebuilding treeRows replaces the ListView model, which resets its
    // contentY to the top. Toggling a folder must keep the list where it was;
    // restoring both right away and after the queued model update covers the
    // synchronous reset and the layout pass that follows it.
    function restoreListScroll(y) {
        const maxY = Math.max(0, passList.contentHeight - passList.height)
        passList.contentY = Math.max(0, Math.min(y, maxY))
    }
    function keepListScroll(y) {
        passList.forceLayout()
        restoreListScroll(y)
        Qt.callLater(() => card.restoreListScroll(y))
    }
    function toggleFolder(path) {
        const keepY = passList.contentY
        const next = collapsedFolders.slice()
        const i = next.indexOf(path)
        if (i >= 0)
            next.splice(i, 1)
        else
            next.push(path)
        collapsedFolders = next
        keepListScroll(keepY)
    }
    function toggleAllFolders() {
        const keepY = passList.contentY
        collapsedFolders = allCollapsed ? [] : allFolderPaths.slice()
        keepListScroll(keepY)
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
        if (PassData.unlocked) {
            go("list")
        } else {
            go("lock")
            syncStatusPage()
        }
    }

    // --------------------------------------------------------------- setup

    function clearSetupForm() {
        setupName.text = ""
        setupEmail.text = ""
        setupPass.text = ""
        setupPass.reveal = false
        setupConfirm.text = ""
        setupConfirm.reveal = false
        pendingSetupPass = ""
        setupError = ""
        setupErrorDetail = ""
        PassData.dismissSetupError()
    }
    function prepareSetup() {
        setupChoice = PassData.keyList.length > 0 ? "existing" : "new"
        setupKeyIndex = 0
        clearSetupForm()
    }
    // Hold off on the first-run setup page until a follow-up status check
    // confirms it. A check right after boot can briefly report a missing store
    // or secret key while the home directory or gpg-agent/keyboxd is starting,
    // and that must never flash the setup helper over a ready vault.
    property bool setupConfirmPending: false
    Timer {
        id: setupConfirmTimer
        interval: 900
        onTriggered: {
            card.setupConfirmPending = false
            card.syncStatusPage(true)
        }
    }
    // Route between the setup helper, the lock prompt and the vault whenever
    // the store/key status changes (first run, completed setup, restore).
    function syncStatusPage(confirmed) {
        if (!PassData.statusKnown || PassData.unlocked)
            return
        if (PassData.gpgMissing) {
            setupConfirmPending = false
            setupConfirmTimer.stop()
            if (page === "setup")
                go("lock")
            return
        }
        if (setupReady) {
            if (page !== "setup" && page !== "settings") {
                if (confirmed) {
                    prepareSetup()
                    go("setup")
                } else if (!setupConfirmPending) {
                    setupConfirmPending = true
                    setupConfirmTimer.restart()
                    PassData.refreshStatus()
                }
            }
        } else {
            setupConfirmPending = false
            setupConfirmTimer.stop()
            if (page === "setup")
                go("lock")
        }
    }
    function setupNew() {
        if (PassData.setupBusy)
            return
        setupError = ""
        setupErrorDetail = ""
        PassData.dismissSetupError()
        const name = setupName.text.trim()
        const email = setupEmail.text.trim()
        const pw = setupPass.text
        const again = setupConfirm.text
        if (name === "") {
            setupError = "Your name is needed"
            setupErrorDetail = "Enter a name for the new GPG key."
            setupName.inputItem.forceActiveFocus()
            return
        }
        if (!/^[^@\s]+@[^@\s]+\.[^@\s]+$/.test(email)) {
            setupError = "Check the email address"
            setupErrorDetail = "Use an address like you@example.com."
            setupEmail.inputItem.forceActiveFocus()
            return
        }
        if (pw.length < 6) {
            setupError = "Choose a master password"
            setupErrorDetail = "Use at least 6 characters so the key can be protected."
            setupPass.inputItem.forceActiveFocus()
            return
        }
        if (pw !== again) {
            setupError = "The passwords do not match"
            setupErrorDetail = "Type the same master password again."
            setupConfirm.inputItem.forceActiveFocus()
            return
        }
        pendingSetupPass = pw
        if (!PassData.initStore({ mode: "generate", name: name, email: email, passphrase: pw }))
            pendingSetupPass = ""
    }
    function setupExisting() {
        if (PassData.setupBusy)
            return
        setupError = ""
        setupErrorDetail = ""
        PassData.dismissSetupError()
        const key = PassData.keyList[setupKeyIndex]
        if (!key) {
            setupError = "Choose a key"
            setupErrorDetail = "Select one of your GPG keys first."
            return
        }
        pendingSetupPass = ""
        PassData.initStore({
            mode: "existing",
            recipient: key.fingerprint || key.keyid || key.email || ""
        })
    }
    function afterSetupDone(d) {
        const generated = !!(d && d.generated)
        const pw = pendingSetupPass
        clearSetupForm()
        if (generated && pw !== "") {
            // The key was just created with this passphrase: unlock straight
            // into the new vault instead of asking for it again.
            PassData.unlock(pw)
        } else {
            go("lock")
            if (active)
                focusTimer.restart()
        }
    }
    function restoreFromSetup() {
        openSettings()
        openRestoreEditor("")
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
        go("list")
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
            setupError = ""
            setupErrorDetail = ""
            pendingSetupPass = ""
            PassData.dismissSetupError()
            card.forceActiveFocus()
        }
        syncCodes()
    }
    onPageChanged: syncCodes()

    // Live codes are needed wherever they are visible: the unified tree and
    // the entry detail page (never on edit/setup/lock/settings).
    property bool watching: false
    function syncCodes() {
        const want = active && PassData.unlocked && (page === "list" || page === "detail")
        if (want !== watching) {
            watching = want
            PassData.watchCodes(want)
        }
    }
    Connections {
        target: PassData

        function onStatusUpdated() { card.syncStatusPage() }
        function onKeyListChanged() {
            if (card.setupKeyIndex >= PassData.keyList.length)
                card.setupKeyIndex = 0
            if (PassData.keyList.length === 0 && card.page === "setup")
                card.setupChoice = "new"
        }
        function onSetupDone(data) {
            if (card.active)
                card.afterSetupDone(data)
        }
        function onUnlockedChanged() {
            if (PassData.unlocked) {
                if (card.page !== "settings")
                    card.go("list")
            } else {
                card.openName = ""
                card.editOrig = ""
                search.text = ""
                card.clearForm()
                if (card.page !== "settings") {
                    card.go("lock")
                    card.syncStatusPage()
                }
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
            card.go("list")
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

    // Pages glide a little in the direction of travel while they cross-fade
    // and settle from a slight zoom, so navigation feels connected.
    component Pg: Item {
        required property string name
        readonly property bool on: card.page === name
        width: parent.width
        height: parent.height
        x: on ? 0 : (card.order[name] < card.pageOrder ? -22 : 22)
        scale: on ? 1 : 0.985
        opacity: on ? 1 : 0
        visible: opacity > 0.004
        enabled: on
        transformOrigin: Item.Center
        Behavior on x { NumberAnimation { duration: 340; easing.type: Easing.OutCubic } }
        Behavior on scale { NumberAnimation { duration: 340; easing.type: Easing.OutCubic } }
        Behavior on opacity { NumberAnimation { duration: 230; easing.type: Easing.OutCubic } }
    }

    // A small icon in a tinted rounded tile, used on cards and form fields.
    component GlyphTile: Rectangle {
        id: gt
        property string glyph: "key"
        property real box: 36
        property real glyphSize: 16
        property color tint: Theme.accent
        property bool active: false

        width: box
        height: box
        radius: Math.round(box * 0.30)
        antialiasing: true
        color: Theme.alpha(tint, active ? 0.20 : 0.11)
        border.width: 1
        border.color: Theme.alpha(tint, active ? 0.28 : 0.07)
        Behavior on color { ColorAnimation { duration: 160; easing.type: Easing.OutCubic } }
        Behavior on border.color { ColorAnimation { duration: 160; easing.type: Easing.OutCubic } }

        Icon {
            anchors.centerIn: parent
            name: gt.glyph
            size: gt.glyphSize
            color: gt.tint
        }
    }

    component SectionLabel: Text {
        color: Theme.textMuted
        font.family: Theme.font
        font.pixelSize: 9.5 * Theme.fontScale
        font.weight: Font.DemiBold
        font.letterSpacing: 0.9
        textFormat: Text.PlainText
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

    // A labelled text box of the edit page: soft focus ring, optional glyph
    // and inline secret actions.
    component Field: Item {
        id: f
        property string label
        property string hint
        property string glyph: ""
        property alias text: ti.text
        property alias inputItem: ti
        property bool secret: false
        property bool reveal: false
        property bool generator: false
        property Item nextItem: null
        signal accepted()

        readonly property real inputLeft: f.glyph !== "" ? 36 : 12

        width: parent ? parent.width : 300
        height: 66

        Lbl {
            text: f.label
            font.pixelSize: 10.5 * Theme.fontScale
            font.weight: Font.Medium
            width: parent.width
        }
        Rectangle {
            id: fieldBox
            y: 20
            width: parent.width
            height: 40
            radius: 11
            antialiasing: true
            color: ti.activeFocus
                ? Theme.alpha(Theme.text, 0.075)
                : fieldHover.hovered ? Theme.alpha(Theme.text, 0.065) : Theme.surface
            border.width: 1
            border.color: ti.activeFocus ? Theme.alpha(Theme.accent, 0.68) : Theme.alpha(Theme.text, 0.045)
            Behavior on color { ColorAnimation { duration: 150; easing.type: Easing.OutCubic } }
            Behavior on border.color { ColorAnimation { duration: 150; easing.type: Easing.OutCubic } }

            HoverHandler { id: fieldHover }

            Icon {
                visible: f.glyph !== ""
                x: 12
                anchors.verticalCenter: parent.verticalCenter
                name: f.glyph
                size: 14
                color: ti.activeFocus ? Theme.accent : Theme.textMuted
                Behavior on color { ColorAnimation { duration: 150; easing.type: Easing.OutCubic } }
            }
            PInput {
                id: ti
                anchors { fill: parent; leftMargin: f.inputLeft
                          rightMargin: f.secret ? (f.generator ? 74 : 42) : 12 }
                echoMode: f.secret && !f.reveal ? TextInput.Password : TextInput.Normal
                inputMethodHints: f.secret ? Qt.ImhSensitiveData | Qt.ImhNoPredictiveText : Qt.ImhNone
                KeyNavigation.tab: f.nextItem
                onAccepted: f.accepted()
            }
            Lbl {
                x: f.inputLeft
                anchors.verticalCenter: parent.verticalCenter
                visible: ti.text === "" && !ti.activeFocus
                text: f.hint
                opacity: 0.62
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
                    iconColor: f.reveal ? Theme.accent : Theme.textMuted
                    onClicked: f.reveal = !f.reveal
                }
            }
        }
    }

    // A row of the detail page: glyph tile, label, value and actions.
    component InfoRow: Rectangle {
        id: ir
        property string label
        property string value
        property string glyph: "link"
        property color ink: Theme.text
        default property alias actions: actionRow.data

        width: parent ? parent.width : 300
        height: 64
        radius: 14
        antialiasing: true
        color: irHover.hovered ? Theme.alpha(Theme.text, 0.075) : Theme.surface
        border.width: 1
        border.color: Theme.alpha(Theme.text, 0.04)
        Behavior on color { ColorAnimation { duration: 150; easing.type: Easing.OutCubic } }

        HoverHandler { id: irHover }

        GlyphTile {
            x: 12
            anchors.verticalCenter: parent.verticalCenter
            glyph: ir.glyph
            box: 36
            glyphSize: 15
        }
        Column {
            x: 60
            anchors.verticalCenter: parent.verticalCenter
            width: Math.max(20, parent.width - 60 - actionRow.width - 10)
            spacing: 2
            Lbl {
                text: ir.label
                width: parent.width
                font.pixelSize: 9.5 * Theme.fontScale
                font.weight: Font.Medium
            }
            Text {
                width: parent.width
                text: ir.value
                color: ir.ink
                elide: Text.ElideRight
                textFormat: Text.PlainText
                font.family: Theme.font
                font.pixelSize: 12.5 * Theme.fontScale
                font.weight: Font.Medium
                Behavior on color { ColorAnimation { duration: 200 } }
            }
        }
        Row {
            id: actionRow
            anchors { right: parent.right; rightMargin: 6; verticalCenter: parent.verticalCenter }
            spacing: 0
        }
    }

    // ================================================================ PAGES

    Item {
        id: stage
        anchors.fill: parent
        clip: true

        // ------------------------------------------------------------ setup
        Pg {
            name: "setup"

            Flickable {
                id: setupFlick
                x: 16
                y: 16
                width: parent.width - 32
                height: parent.height - 32
                contentHeight: setupCol.height + 8
                clip: true
                boundsBehavior: Flickable.StopAtBounds
                flickableDirection: Flickable.VerticalFlick

                Column {
                    id: setupCol
                    width: parent.width
                    spacing: 10

                    Row {
                        width: parent.width
                        spacing: 12

                        Rectangle {
                            width: 46
                            height: 46
                            radius: 15
                            antialiasing: true
                            gradient: Gradient {
                                GradientStop { position: 0; color: Theme.tint(0, 0) }
                                GradientStop { position: 1; color: Theme.tint(0, 1) }
                            }
                            Icon {
                                anchors.centerIn: parent
                                name: card.setupBlockedStore ? "shieldalert" : "shieldlock"
                                size: 22
                                color: "#FFFFFF"
                            }
                        }
                        Column {
                            width: parent.width - 58
                            anchors.verticalCenter: parent.verticalCenter
                            spacing: 3
                            Text {
                                width: parent.width
                                text: card.setupBlockedStore ? "Private key needed" : "Set up your password vault"
                                color: Theme.text
                                elide: Text.ElideRight
                                textFormat: Text.PlainText
                                font.family: Theme.font
                                font.pixelSize: 15 * Theme.fontScale
                                font.weight: Font.DemiBold
                            }
                            Text {
                                width: parent.width
                                wrapMode: Text.Wrap
                                text: card.setupBlockedStore
                                    ? "The store on this computer cannot be opened yet."
                                    : "Create the password store and the GPG key pair that protects it."
                                color: Theme.textMuted
                                textFormat: Text.PlainText
                                font.family: Theme.font
                                font.pixelSize: 10.5 * Theme.fontScale
                                lineHeight: 1.2
                            }
                        }
                    }

                    // Existing store whose secret key is missing on this machine.
                    Column {
                        visible: card.setupBlockedStore
                        width: parent.width
                        spacing: 8

                        Rectangle {
                            width: parent.width
                            height: blockedCol.implicitHeight + 22
                            radius: 12
                            color: Theme.alpha(Theme.warning, 0.10)
                            border.width: 1
                            border.color: Theme.alpha(Theme.warning, 0.28)

                            Column {
                                id: blockedCol
                                x: 12
                                y: 11
                                width: parent.width - 24
                                spacing: 5
                                Text {
                                    width: parent.width
                                    wrapMode: Text.Wrap
                                    text: "The password store at " + card.shortPath(PassData.store)
                                        + " needs its private key, and that key is not on this computer."
                                    color: Theme.text
                                    textFormat: Text.PlainText
                                    font.family: Theme.font
                                    font.pixelSize: 11 * Theme.fontScale
                                    lineHeight: 1.2
                                }
                                Text {
                                    width: parent.width
                                    wrapMode: Text.Wrap
                                    text: "Missing recipient: " + PassData.storeRecipients
                                        .filter(r => !r.secret).map(r => r.id).join(", ")
                                    color: Theme.warning
                                    textFormat: Text.PlainText
                                    font.family: Theme.font
                                    font.pixelSize: 10 * Theme.fontScale
                                    lineHeight: 1.2
                                }
                                Text {
                                    width: parent.width
                                    wrapMode: Text.Wrap
                                    text: "Restore a backup zip (it brings the store and its keys back), or import the secret key with gpg --import and reopen this card."
                                    color: Theme.textMuted
                                    textFormat: Text.PlainText
                                    font.family: Theme.font
                                    font.pixelSize: 10 * Theme.fontScale
                                    lineHeight: 1.2
                                }
                            }
                        }
                    }

                    // Ordinary first-run setup: choose an existing key or
                    // create a fresh GPG key pair plus the store directory.
                    Column {
                        visible: !card.setupBlockedStore
                        width: parent.width
                        spacing: 10

                        Text {
                            width: parent.width
                            wrapMode: Text.Wrap
                            text: PassData.keyList.length > 0
                                ? "Use a GPG key already on this computer, or create a new key pair. The store will be created at "
                                    + card.shortPath(PassData.store) + "."
                                : "A GPG key pair locks your passwords. It will be created together with the store at "
                                    + card.shortPath(PassData.store) + "."
                            color: Theme.textMuted
                            textFormat: Text.PlainText
                            font.family: Theme.font
                            font.pixelSize: 10.5 * Theme.fontScale
                            lineHeight: 1.25
                        }

                        // Pick one of the existing secret keys.
                        Column {
                            visible: PassData.keyList.length > 0 && card.setupChoice === "existing"
                            width: parent.width
                            spacing: 6

                            Lbl {
                                width: parent.width
                                text: "Choose a GPG key"
                                font.pixelSize: 10 * Theme.fontScale
                            }

                            Repeater {
                                model: PassData.keyList

                                delegate: Rectangle {
                                    id: keyRow
                                    required property var modelData
                                    required property int index
                                    readonly property bool selected: card.setupKeyIndex === index
                                    width: parent.width
                                    height: 46
                                    radius: 11
                                    color: selected ? Theme.alpha(Theme.accent, 0.14)
                                        : keyMouse.containsMouse ? Theme.surfaceHover
                                        : Theme.alpha(Theme.text, 0.035)
                                    border.width: 1
                                    border.color: selected ? Theme.alpha(Theme.accent, 0.6) : "transparent"
                                    Behavior on color { ColorAnimation { duration: 120 } }

                                    Rectangle {
                                        x: 10
                                        anchors.verticalCenter: parent.verticalCenter
                                        width: 26
                                        height: 26
                                        radius: 8
                                        color: Theme.alpha(Theme.accent, 0.16)
                                        Icon {
                                            anchors.centerIn: parent
                                            name: "key"
                                            size: 14
                                            color: Theme.accent
                                        }
                                    }
                                    Column {
                                        x: 44
                                        anchors.verticalCenter: parent.verticalCenter
                                        width: parent.width - 44 - (keyCheck.visible ? 32 : 12)
                                        spacing: 2
                                        Text {
                                            width: parent.width
                                            text: keyRow.modelData.uid || keyRow.modelData.email
                                                || keyRow.modelData.keyid
                                            color: Theme.text
                                            elide: Text.ElideRight
                                            textFormat: Text.PlainText
                                            font.family: Theme.font
                                            font.pixelSize: 11 * Theme.fontScale
                                            font.weight: Font.Medium
                                        }
                                        Lbl {
                                            width: parent.width
                                            text: "Secret key ready  ·  " + keyRow.modelData.keyid
                                            font.pixelSize: 9 * Theme.fontScale
                                        }
                                    }
                                    Icon {
                                        id: keyCheck
                                        visible: keyRow.selected
                                        anchors { right: parent.right; rightMargin: 12; verticalCenter: parent.verticalCenter }
                                        name: "check"
                                        size: 15
                                        color: Theme.accent
                                    }
                                    MouseArea {
                                        id: keyMouse
                                        anchors.fill: parent
                                        hoverEnabled: true
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: card.setupKeyIndex = keyRow.index
                                    }
                                }
                            }

                            Button {
                                width: parent.width
                                implicitHeight: 36
                                kind: "primary"
                                icon: PassData.setupBusy ? "spinner" : "check"
                                label: PassData.setupBusy ? "Creating store\u2026" : "Use this key"
                                enabled: !PassData.setupBusy
                                onClicked: card.setupExisting()
                            }
                            Button {
                                width: parent.width
                                implicitHeight: 32
                                kind: "plain"
                                icon: "plus"
                                label: "Create a new key instead"
                                enabled: !PassData.setupBusy
                                onClicked: {
                                    card.setupError = ""
                                    card.setupErrorDetail = ""
                                    PassData.dismissSetupError()
                                    card.setupChoice = "new"
                                    Qt.callLater(() => setupName.inputItem.forceActiveFocus())
                                }
                            }
                        }

                        // Create a new GPG key pair (also the only form when
                        // no keys exist yet).
                        Column {
                            visible: card.setupChoice === "new" || PassData.keyList.length === 0
                            width: parent.width
                            spacing: 6

                            Field {
                                id: setupName
                                label: "Your name"
                                hint: "name shown on the GPG key"
                                nextItem: setupEmail.inputItem
                                onAccepted: setupEmail.inputItem.forceActiveFocus()
                            }
                            Field {
                                id: setupEmail
                                label: "Email"
                                hint: "you@example.com"
                                nextItem: setupPass.inputItem
                                onAccepted: setupPass.inputItem.forceActiveFocus()
                            }
                            Field {
                                id: setupPass
                                label: "Master password"
                                hint: "at least 6 characters"
                                secret: true
                                nextItem: setupConfirm.inputItem
                                onAccepted: setupConfirm.inputItem.forceActiveFocus()
                            }
                            Field {
                                id: setupConfirm
                                label: "Confirm master password"
                                hint: "type it again"
                                secret: true
                                nextItem: setupName.inputItem
                                onAccepted: card.setupNew()
                            }
                            Text {
                                width: parent.width
                                wrapMode: Text.Wrap
                                text: "This master password protects the private key. Keep it safe: it cannot be recovered if you forget it."
                                color: Theme.textMuted
                                textFormat: Text.PlainText
                                font.family: Theme.font
                                font.pixelSize: 9.5 * Theme.fontScale
                                lineHeight: 1.2
                            }
                            Button {
                                width: parent.width
                                implicitHeight: 38
                                kind: "primary"
                                icon: PassData.setupBusy ? "spinner" : "shieldcheck"
                                label: PassData.setupBusy ? "Creating key & store\u2026"
                                    : "Create key & store"
                                enabled: !PassData.setupBusy
                                onClicked: card.setupNew()
                            }
                            Button {
                                visible: PassData.keyList.length > 0
                                width: parent.width
                                implicitHeight: 32
                                kind: "plain"
                                icon: "key"
                                label: "Use an existing key instead"
                                enabled: !PassData.setupBusy
                                onClicked: {
                                    card.setupError = ""
                                    card.setupErrorDetail = ""
                                    PassData.dismissSetupError()
                                    card.setupChoice = "existing"
                                }
                            }
                        }
                    }

                    // Shared validation / helper error.
                    Text {
                        visible: {
                            const title = card.setupError !== "" ? card.setupError : PassData.setupError
                            return title !== ""
                        }
                        width: parent.width
                        wrapMode: Text.Wrap
                        text: {
                            const title = card.setupError !== "" ? card.setupError : PassData.setupError
                            const detail = card.setupError !== "" ? card.setupErrorDetail : PassData.setupErrorDetail
                            return detail !== "" ? title + " — " + detail : title
                        }
                        color: Theme.tint(2, 0.3)
                        textFormat: Text.PlainText
                        font.family: Theme.font
                        font.pixelSize: 10.5 * Theme.fontScale
                        lineHeight: 1.2
                    }

                    Rectangle {
                        width: parent.width
                        height: 1
                        color: Theme.alpha(Theme.text, 0.07)
                    }

                    Column {
                        width: parent.width
                        spacing: 5
                        Button {
                            width: parent.width
                            implicitHeight: 36
                            kind: "tonal"
                            icon: "restart"
                            label: "Restore from a backup"
                            enabled: !PassData.setupBusy
                            onClicked: card.restoreFromSetup()
                        }
                        Text {
                            width: parent.width
                            wrapMode: Text.Wrap
                            text: "Already have a backup zip? Restoring brings back the store and its GPG keys."
                            color: Theme.textMuted
                            textFormat: Text.PlainText
                            font.family: Theme.font
                            font.pixelSize: 9.5 * Theme.fontScale
                            lineHeight: 1.2
                        }
                    }
                }
            }

            SchedulerScrollBar {
                flickable: setupFlick
                visible: needed
                anchors { right: parent.right; top: setupFlick.top; bottom: setupFlick.bottom }
                topMargin: 2
                bottomMargin: 2
            }
        }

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

        // ------------------------------------------------------ list header
        Item {
            id: header
            readonly property bool on: card.page === "list"
            x: 0
            y: 0
            width: parent.width
            height: 100
            opacity: on ? 1 : 0
            visible: opacity > 0.01
            enabled: on
            Behavior on opacity { NumberAnimation { duration: 220 } }

            Row {
                x: 16
                y: 14
                height: 32
                spacing: 9

                Rectangle {
                    anchors.verticalCenter: parent.verticalCenter
                    width: 30
                    height: 30
                    radius: 10
                    antialiasing: true
                    color: Theme.alpha(Theme.accent, 0.16)
                    Icon {
                        anchors.centerIn: parent
                        name: "shieldlock"
                        size: 16
                        color: Theme.accent
                    }
                }
                Column {
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: 0
                    Text {
                        text: "Passwords & OTP"
                        color: Theme.text
                        textFormat: Text.PlainText
                        font.family: Theme.font
                        font.pixelSize: 13 * Theme.fontScale
                        font.weight: Font.DemiBold
                    }
                    Text {
                        text: PassData.metaReady
                            ? PassData.entries.length + (PassData.entries.length === 1 ? " entry" : " entries")
                            : "Loading\u2026"
                        color: Theme.textMuted
                        textFormat: Text.PlainText
                        font.family: Theme.font
                        font.pixelSize: 9 * Theme.fontScale
                    }
                }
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
                    text: "Search passwords & codes"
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
                            text: card.treeEntries.length + (card.treeEntries.length === 1 ? " entry" : " entries")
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
                spacing: 2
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
                    readonly property var metaLines: !isFolder ? card.metaLinesOf(modelData.path) : []
                    readonly property var otps: !isFolder ? card.metaOtps(modelData.path) : []
                    readonly property int otpCount: otps.length
                    readonly property bool hasPassword: !isFolder && (m ? m.hasPassword !== false : true)
                    readonly property bool copied: !isFolder && PassData.copied === "pw:" + modelData.path
                    readonly property bool dropHighlight: card.dragging && card.dragTargetRow === row.index
                    readonly property bool dragSource: card.dragging
                        && card.dragSourcePath === modelData.path
                        && card.dragSourceKind === modelData.kind
                    readonly property real cx: card.contentX(modelData.depth)
                    readonly property real entryTrailingW: (hasPassword ? 30 : 0)
                        + (otpCount > 0 ? 68 + (hasPassword ? 4 : 0) : 0)
                        + ((hasPassword || otpCount > 0) ? 4 : 0) + 20
                    width: ListView.view.width
                    height: isFolder ? 40
                        : Math.max(54, 18 + metaLines.length * 14, 18 + otpCount * 24)

                    // Soft glass row: folder headers carry a subtle surface,
                    // entries stay quiet until hovered, drop targets glow.
                    Rectangle {
                        anchors.fill: parent
                        anchors.topMargin: 1
                        anchors.bottomMargin: 1
                        radius: row.isFolder ? 12 : 11
                        antialiasing: true
                        color: row.dropHighlight
                            ? Theme.alpha(Theme.accent, 0.16)
                            : row.isFolder
                                ? (rowHover.hovered ? Theme.alpha(Theme.text, 0.085)
                                                    : Theme.alpha(Theme.text, 0.045))
                                : (rowHover.hovered ? Theme.alpha(Theme.text, 0.06) : "transparent")
                        border.width: 1
                        border.color: row.dropHighlight
                            ? Theme.alpha(Theme.accent, 0.8)
                            : row.isFolder
                                ? (rowHover.hovered ? Theme.alpha(Theme.accent, 0.28)
                                                    : Theme.alpha(Theme.text, 0.06))
                                : (rowHover.hovered ? Theme.alpha(Theme.text, 0.07)
                                                    : Theme.alpha(Theme.text, 0))
                        Behavior on color { ColorAnimation { duration: 150; easing.type: Easing.OutCubic } }
                        Behavior on border.color { ColorAnimation { duration: 150; easing.type: Easing.OutCubic } }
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
                            color: Theme.alpha(Theme.text, rowHover.hovered ? 0.14 : 0.085)
                            Behavior on color { ColorAnimation { duration: 150 } }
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
                            strokeColor: Theme.alpha(Theme.text, rowHover.hovered ? 0.19 : 0.105)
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
                            strokeColor: row.modelData.last ? "transparent"
                                : Theme.alpha(Theme.text, rowHover.hovered ? 0.19 : 0.105)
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
                        // handlers so a click there never opens or folds a row.
                        anchors.rightMargin: row.isFolder ? 46 : row.entryTrailingW + 8
                        enabled: !card.dragging
                        cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            if (row.isFolder)
                                card.toggleFolder(row.modelData.path)
                            else
                                card.openEntry(row.modelData.path)
                        }
                    }

                    // Folder row: animated chevron, tinted folder tile, name,
                    // count and hover actions (rename, drag handle).
                    Item {
                        visible: row.isFolder
                        x: row.cx
                        anchors.verticalCenter: parent.verticalCenter
                        width: row.width - row.cx - 8
                        height: 32
                        opacity: row.dragSource ? 0.45 : 1
                        Behavior on opacity { NumberAnimation { duration: 140 } }

                        Icon {
                            anchors.verticalCenter: parent.verticalCenter
                            name: "chevronright"
                            size: 13
                            color: row.modelData.expanded ? Theme.accent : Theme.textMuted
                            rotation: row.modelData.expanded ? 90 : 0
                            Behavior on rotation {
                                NumberAnimation { duration: 190; easing.type: Easing.OutCubic }
                            }
                        }
                        Rectangle {
                            x: 20
                            anchors.verticalCenter: parent.verticalCenter
                            width: 27
                            height: 27
                            radius: 8
                            antialiasing: true
                            color: Theme.alpha(Theme.accent, row.modelData.expanded ? 0.19 : 0.10)
                            border.width: 1
                            border.color: Theme.alpha(Theme.accent, row.modelData.expanded ? 0.24 : 0.06)
                            Behavior on color { ColorAnimation { duration: 170; easing.type: Easing.OutCubic } }
                            Behavior on border.color { ColorAnimation { duration: 170; easing.type: Easing.OutCubic } }

                            Icon {
                                anchors.centerIn: parent
                                name: "folder"
                                size: 15
                                color: Theme.accent
                                opacity: row.modelData.expanded ? 0 : 1
                                scale: row.modelData.expanded ? 0.82 : 1
                                Behavior on opacity { NumberAnimation { duration: 150 } }
                                Behavior on scale {
                                    NumberAnimation { duration: 190; easing.type: Easing.OutCubic }
                                }
                            }
                            Icon {
                                anchors.centerIn: parent
                                name: "folder-open"
                                size: 15
                                color: Theme.accent
                                opacity: row.modelData.expanded ? 1 : 0
                                scale: row.modelData.expanded ? 1 : 0.82
                                Behavior on opacity { NumberAnimation { duration: 150 } }
                                Behavior on scale {
                                    NumberAnimation { duration: 190; easing.type: Easing.OutCubic }
                                }
                            }
                        }
                        Text {
                            x: 55
                            anchors.verticalCenter: parent.verticalCenter
                            width: Math.max(24, parent.width - 55 - folderTrailing.width - 8)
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
                            anchors { right: parent.right; rightMargin: 2; verticalCenter: parent.verticalCenter }
                            height: 28
                            spacing: 0

                            Item {
                                visible: row.modelData.count > 0
                                width: visible ? folderCountText.implicitWidth + 15 : 0
                                height: 28
                                Rectangle {
                                    anchors.verticalCenter: parent.verticalCenter
                                    width: parent.width
                                    height: 18
                                    radius: 7
                                    antialiasing: true
                                    color: Theme.alpha(Theme.text, rowHover.hovered ? 0.09 : 0.06)
                                    border.width: 1
                                    border.color: Theme.alpha(Theme.text, 0.04)
                                    Behavior on color { ColorAnimation { duration: 140 } }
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
                                iconColor: rowHover.hovered ? Theme.text : Theme.textMuted
                                opacity: rowHover.hovered ? 1 : 0
                                transform: Translate {
                                    x: rowHover.hovered ? 0 : 4
                                    Behavior on x {
                                        NumberAnimation { duration: 150; easing.type: Easing.OutCubic }
                                    }
                                }
                                Behavior on opacity { NumberAnimation { duration: 130 } }
                                onClicked: card.startRenameFolder(row.modelData.path)
                            }
                            DragGrip {
                                path: row.modelData.path
                                kind: "folder"
                                label: row.modelData.name
                                opacity: rowHover.hovered || card.dragging ? 1 : 0.42
                                Behavior on opacity { NumberAnimation { duration: 130 } }
                            }
                        }
                    }

                    // Entry row: site favicon, name + username, then a subtle
                    // key action, live OTP pills and the drag handle.
                    Item {
                        visible: !row.isFolder
                        x: row.cx
                        anchors.verticalCenter: parent.verticalCenter
                        width: row.width - row.cx - 8
                        height: Math.max(36, entryTrailing.implicitHeight)
                        opacity: row.dragSource ? 0.45 : 1
                        Behavior on opacity { NumberAnimation { duration: 140 } }

                        SiteIcon {
                            box: 32
                            anchors.verticalCenter: parent.verticalCenter
                            name: row.modelData.path
                            url: row.m && row.m.url ? row.m.url : ""
                        }
                        Column {
                            x: 44
                            anchors.verticalCenter: parent.verticalCenter
                            width: Math.max(30, parent.width - 44 - entryTrailing.width - 8)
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
                            Repeater {
                                model: row.metaLines
                                delegate: Lbl {
                                    required property var modelData
                                    width: parent.width
                                    text: String(modelData || "")
                                    font.pixelSize: 10 * Theme.fontScale
                                }
                            }
                        }
                        Row {
                            id: entryTrailing
                            anchors { right: parent.right; rightMargin: 2; verticalCenter: parent.verticalCenter }
                            spacing: 4

                            // Password beside the OTP codes: copies the entry's
                            // password without opening it.
                            Rectangle {
                                visible: row.hasPassword
                                width: 30
                                height: 30
                                radius: 9
                                antialiasing: true
                                color: row.copied
                                    ? Theme.alpha(Theme.tint(0, 0.25), 0.18)
                                    : pwMouse.containsMouse ? Theme.alpha(Theme.text, 0.13)
                                    : Theme.alpha(Theme.text, 0.055)
                                border.width: 1
                                border.color: row.copied
                                    ? Theme.alpha(Theme.tint(0, 0.25), 0.3)
                                    : Theme.alpha(Theme.text, 0.055)
                                opacity: rowHover.hovered || row.copied || pwMouse.containsMouse ? 1 : 0.82
                                scale: pwMouse.pressed ? 0.93 : 1
                                Behavior on color { ColorAnimation { duration: 130 } }
                                Behavior on border.color { ColorAnimation { duration: 130 } }
                                Behavior on opacity { NumberAnimation { duration: 120 } }
                                Behavior on scale { NumberAnimation { duration: 90 } }

                                Icon {
                                    anchors.centerIn: parent
                                    name: row.copied ? "check" : "key"
                                    size: 14
                                    color: row.copied ? Theme.tint(0, 0.2)
                                        : pwMouse.containsMouse ? Theme.text : Theme.textMuted
                                }
                                MouseArea {
                                    id: pwMouse
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: PassData.copyPasswordOf(row.modelData.path)
                                }
                            }

                            // Live one-time codes (one compact tinted pill per token).
                            Column {
                                id: otpCol
                                visible: row.otpCount > 0
                                width: 68
                                spacing: 2

                                Repeater {
                                    model: row.otps
                                    delegate: Item {
                                        id: otpPill
                                        required property var modelData
                                        required property int index
                                        readonly property string oid: row.modelData.path + "::otp:" + index
                                        readonly property var c: PassData.codes[oid] || null
                                        readonly property real secs: c && c.period
                                            ? PassData.secondsLeft(oid, card.now) : 0
                                        readonly property bool err: !!c && !!c.error
                                        readonly property bool hasCode: !!c
                                            && c.code !== undefined && c.code !== null && c.code !== ""
                                        readonly property bool soon: hasCode && secs <= 5
                                        readonly property bool done: PassData.copied === "otp:" + oid
                                        width: 68
                                        height: 24

                                        Rectangle {
                                            anchors.fill: parent
                                            radius: 8
                                            antialiasing: true
                                            color: otpPill.done
                                                ? Theme.alpha(Theme.tint(0, 0.25), 0.18)
                                                : otpPill.err
                                                    ? Theme.alpha(Theme.tint(2, 0.3), 0.12)
                                                    : otpHover.hovered
                                                        ? Theme.alpha(Theme.accent, 0.19)
                                                        : Theme.alpha(Theme.accent, 0.085)
                                            border.width: 1
                                            border.color: otpPill.done
                                                ? Theme.alpha(Theme.tint(0, 0.25), 0.3)
                                                : otpPill.soon
                                                    ? Theme.alpha(Theme.warning, 0.45)
                                                    : otpHover.hovered
                                                        ? Theme.alpha(Theme.accent, 0.42)
                                                        : Theme.alpha(Theme.accent, 0.13)
                                            Behavior on color { ColorAnimation { duration: 130 } }
                                            Behavior on border.color { ColorAnimation { duration: 130 } }
                                        }
                                        Text {
                                            anchors.horizontalCenter: parent.horizontalCenter
                                            anchors.verticalCenter: parent.verticalCenter
                                            anchors.verticalCenterOffset: -1
                                            width: parent.width - 10
                                            horizontalAlignment: Text.AlignHCenter
                                            elide: Text.ElideRight
                                            text: otpPill.done ? "Copied"
                                                : otpPill.err
                                                    ? (otpPill.modelData.type === "hotp" ? "HOTP" : "invalid")
                                                : otpPill.hasCode
                                                    ? card.groupCode(otpPill.c.code)
                                                    : "\u00B7\u00B7\u00B7"
                                            color: otpPill.done ? Theme.tint(0, 0.2)
                                                : otpPill.err ? Theme.tint(2, 0.3)
                                                : otpPill.soon ? Theme.warning : Theme.accent
                                            textFormat: Text.PlainText
                                            font.family: Theme.font
                                            font.pixelSize: (otpPill.done || otpPill.err || !otpPill.hasCode ? 9 : 10.5) * Theme.fontScale
                                            font.weight: Font.DemiBold
                                            font.letterSpacing: otpPill.hasCode && !otpPill.done ? 0.4 : 0
                                            Behavior on color { ColorAnimation { duration: 200 } }
                                        }
                                        Rectangle {
                                            x: 8
                                            y: parent.height - 4
                                            width: parent.width - 16
                                            height: 2
                                            radius: 1
                                            color: Theme.alpha(Theme.text, 0.07)
                                            visible: otpPill.hasCode && otpPill.c.period
                                            Rectangle {
                                                height: parent.height
                                                radius: parent.radius
                                                width: otpPill.c && otpPill.c.period
                                                    ? parent.width * Math.max(0, Math.min(1, otpPill.secs / otpPill.c.period)) : 0
                                                color: otpPill.soon ? Theme.warning : Theme.accent
                                                Behavior on width { NumberAnimation { duration: 1000 } }
                                                Behavior on color { ColorAnimation { duration: 200 } }
                                            }
                                        }
                                        HoverHandler { id: otpHover }
                                        MouseArea {
                                            anchors.fill: parent
                                            cursorShape: Qt.PointingHandCursor
                                            onClicked: {
                                                if (otpPill.hasCode)
                                                    PassData.copyText(otpPill.c.code, "otp:" + otpPill.oid)
                                            }
                                        }
                                    }
                                }
                            }

                            DragGrip {
                                path: row.modelData.path
                                kind: "entry"
                                label: row.modelData.name
                                opacity: rowHover.hovered || card.dragging ? 1 : 0.48
                                Behavior on opacity { NumberAnimation { duration: 130 } }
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
                visible: card.treeEntries.length > 0 && !card.dragging
                anchors { horizontalCenter: parent.horizontalCenter; bottom: parent.bottom; bottomMargin: 3 }
                text: "Click the key to copy a password  ·  the code to copy an OTP"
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
                        : "No passwords or one-time codes yet"
                }
                Button {
                    anchors.horizontalCenter: parent.horizontalCenter
                    visible: card.query === ""
                    kind: "primary"
                    icon: "plus"
                    label: "Add entry"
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
                Row {
                    anchors { right: parent.right; verticalCenter: parent.verticalCenter }
                    spacing: 4
                    IconButton {
                        size: 32
                        iconSize: 15
                        icon: "lock"
                        tonal: true
                        onClicked: PassData.lock()
                    }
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
                contentHeight: detailColumn.height + 8
                clip: true
                boundsBehavior: Flickable.StopAtBounds
                flickableDirection: Flickable.VerticalFlick
                opacity: card.detail ? 1 : 0
                enabled: card.detail !== null
                transform: Translate {
                    y: card.detail ? 0 : 10
                    Behavior on y {
                        NumberAnimation { duration: 280; easing.type: Easing.OutCubic }
                    }
                }
                Behavior on opacity {
                    NumberAnimation { duration: 220; easing.type: Easing.OutCubic }
                }

                Column {
                    id: detailColumn
                    width: parent.width
                    spacing: 10

                    // Hero: favicon, entry name, folder path and username.
                    Rectangle {
                        id: heroCard
                        width: parent.width
                        height: 82
                        radius: 16
                        antialiasing: true
                        border.width: 1
                        border.color: Theme.alpha(Theme.text, 0.07)
                        gradient: Gradient {
                            GradientStop { position: 0.0; color: Theme.alpha(Theme.accent, 0.16) }
                            GradientStop { position: 0.55; color: Theme.alpha(Theme.text, 0.055) }
                            GradientStop { position: 1.0; color: Theme.alpha(Theme.text, 0.035) }
                        }

                        SiteIcon {
                            x: 14
                            anchors.verticalCenter: parent.verticalCenter
                            box: 48
                            name: card.openName
                            url: card.detail && card.detail.url ? card.detail.url : ""
                        }
                        Column {
                            x: 76
                            width: parent.width - 76 - 14
                            anchors.verticalCenter: parent.verticalCenter
                            spacing: 2

                            Row {
                                visible: card.folderOf(card.openName) !== ""
                                spacing: 4
                                Icon {
                                    anchors.verticalCenter: parent.verticalCenter
                                    name: "folder"
                                    size: 10
                                    color: Theme.textMuted
                                }
                                Lbl {
                                    anchors.verticalCenter: parent.verticalCenter
                                    text: card.folderOf(card.openName)
                                    font.pixelSize: 9.5 * Theme.fontScale
                                }
                            }
                            Text {
                                width: parent.width
                                text: card.baseOf(card.openName)
                                color: Theme.text
                                elide: Text.ElideRight
                                textFormat: Text.PlainText
                                font.family: Theme.font
                                font.pixelSize: 16 * Theme.fontScale
                                font.weight: Font.DemiBold
                            }
                            Item {
                                visible: !!card.detail && card.detail.user !== ""
                                width: parent.width
                                height: 20
                                Icon {
                                    anchors.verticalCenter: parent.verticalCenter
                                    name: "user"
                                    size: 11
                                    color: Theme.textMuted
                                }
                                Text {
                                    x: 16
                                    anchors.verticalCenter: parent.verticalCenter
                                    width: parent.width - 16 - 26
                                    text: card.detail ? card.detail.user : ""
                                    color: Theme.textMuted
                                    elide: Text.ElideRight
                                    textFormat: Text.PlainText
                                    font.family: Theme.font
                                    font.pixelSize: 10.5 * Theme.fontScale
                                    font.weight: Font.Medium
                                }
                                IconButton {
                                    readonly property bool done: PassData.copied === "user:" + card.openName
                                    anchors { right: parent.right; verticalCenter: parent.verticalCenter }
                                    size: 22
                                    iconSize: 11
                                    icon: done ? "check" : "copy"
                                    iconColor: done ? Theme.tint(0, 0.2) : Theme.textMuted
                                    onClicked: PassData.copyText(card.detail.user, "user:" + card.openName)
                                }
                            }
                        }
                    }

                    // Password card: reveal and copy sit on the right.
                    Rectangle {
                        id: passCard
                        readonly property bool hasPassword: !!card.detail && card.detail.password !== ""
                        width: parent.width
                        height: 86
                        radius: 16
                        antialiasing: true
                        color: passHover.hovered ? Theme.alpha(Theme.text, 0.065)
                            : Theme.alpha(Theme.text, 0.04)
                        border.width: 1
                        border.color: passHover.hovered ? Theme.alpha(Theme.accent, 0.24)
                            : Theme.alpha(Theme.text, 0.06)
                        HoverHandler { id: passHover }
                        Behavior on color { ColorAnimation { duration: 150; easing.type: Easing.OutCubic } }
                        Behavior on border.color { ColorAnimation { duration: 150; easing.type: Easing.OutCubic } }

                        GlyphTile {
                            x: 14
                            anchors.verticalCenter: parent.verticalCenter
                            glyph: "key"
                            box: 36
                            glyphSize: 16
                            tint: Theme.accent
                            active: passHover.hovered
                        }
                        Column {
                            x: 62
                            anchors.verticalCenter: parent.verticalCenter
                            width: Math.max(20, parent.width - 62 - passActions.width - 18)
                            spacing: 4
                            SectionLabel {
                                text: "PASSWORD"
                                width: parent.width
                            }
                            Text {
                                width: parent.width
                                text: !card.detail ? ""
                                    : card.revealed ? card.detail.password
                                    : card.detail.password !== "" ? "\u2022\u2022\u2022\u2022\u2022\u2022\u2022\u2022\u2022\u2022" : "\u2014"
                                color: card.revealed ? Theme.text : Theme.textMuted
                                elide: Text.ElideRight
                                textFormat: Text.PlainText
                                font.family: Theme.font
                                font.pixelSize: 14 * Theme.fontScale
                                font.weight: Font.DemiBold
                                font.letterSpacing: card.revealed ? 0 : 1.4
                                Behavior on color { ColorAnimation { duration: 160 } }
                            }
                        }
                        Row {
                            id: passActions
                            anchors { right: parent.right; rightMargin: 10; verticalCenter: parent.verticalCenter }
                            spacing: 4
                            IconButton {
                                size: 32
                                iconSize: 15
                                tonal: true
                                icon: card.revealed ? "eyeoff" : "eye"
                                iconColor: card.revealed ? Theme.accent : Theme.textMuted
                                enabled: passCard.hasPassword
                                onClicked: card.revealed = !card.revealed
                            }
                            IconButton {
                                readonly property bool done: PassData.copied === "pw:" + card.openName
                                size: 32
                                iconSize: 15
                                tonal: true
                                icon: done ? "check" : "copy"
                                iconColor: done ? Theme.tint(0, 0.2) : Theme.textMuted
                                enabled: passCard.hasPassword
                                onClicked: PassData.copyText(card.detail.password, "pw:" + card.openName)
                            }
                        }
                    }

                    // One-time codes: full-width rows with countdown and copy.
                    Rectangle {
                        id: otpCard
                        width: parent.width
                        height: otpBody.implicitHeight + 24
                        radius: 16
                        antialiasing: true
                        color: Theme.alpha(Theme.text, 0.04)
                        border.width: 1
                        border.color: Theme.alpha(Theme.text, 0.06)

                        Column {
                            id: otpBody
                            x: 12
                            y: 12
                            width: parent.width - 24
                            spacing: 9

                            Row {
                                width: parent.width
                                spacing: 8
                                GlyphTile {
                                    anchors.verticalCenter: parent.verticalCenter
                                    glyph: "timer"
                                    box: 30
                                    glyphSize: 14
                                    tint: Theme.accent
                                }
                                Column {
                                    anchors.verticalCenter: parent.verticalCenter
                                    width: parent.width - 30 - 8
                                    spacing: 1
                                    SectionLabel {
                                        text: card.detailOtps.length > 1 ? "ONE-TIME CODES" : "ONE-TIME CODE"
                                    }
                                    Text {
                                        text: card.detailOtps.length > 0
                                            ? "Tap a code to copy it" : "Not set up for this entry"
                                        color: Theme.textMuted
                                        textFormat: Text.PlainText
                                        font.family: Theme.font
                                        font.pixelSize: 9.5 * Theme.fontScale
                                    }
                                }
                            }

                            Repeater {
                                model: card.detailOtps
                                delegate: Rectangle {
                                    id: detailOtp
                                    required property var modelData
                                    required property int index
                                    readonly property var c: PassData.codes[detailOtp.modelData.id] || null
                                    readonly property real secs: c && c.period
                                        ? PassData.secondsLeft(detailOtp.modelData.id, card.now) : 0
                                    readonly property bool err: !!c && !!c.error
                                    readonly property bool hasCode: !!c
                                        && c.code !== undefined && c.code !== null && c.code !== ""
                                    readonly property bool soon: hasCode && secs <= 5
                                    readonly property bool done: PassData.copied === "otp:" + detailOtp.modelData.id
                                    width: otpBody.width
                                    height: 50
                                    radius: 11
                                    antialiasing: true
                                    color: done ? Theme.alpha(Theme.tint(0, 0.25), 0.16)
                                        : dOtpMouse.containsMouse ? Theme.alpha(Theme.accent, 0.14)
                                        : Theme.alpha(Theme.accent, 0.065)
                                    border.width: 1
                                    border.color: done ? Theme.alpha(Theme.tint(0, 0.25), 0.3)
                                        : soon ? Theme.alpha(Theme.warning, 0.42)
                                        : dOtpMouse.containsMouse ? Theme.alpha(Theme.accent, 0.36)
                                        : Theme.alpha(Theme.accent, 0.13)
                                    Behavior on color { ColorAnimation { duration: 140 } }
                                    Behavior on border.color { ColorAnimation { duration: 140 } }

                                    Text {
                                        x: 12
                                        y: 6
                                        width: parent.width - 12 - otpRight.width - 24
                                        text: {
                                            if (detailOtp.modelData.issuer && detailOtp.modelData.account)
                                                return detailOtp.modelData.issuer + " \u00B7 " + detailOtp.modelData.account
                                            return detailOtp.modelData.issuer || detailOtp.modelData.account || "Authenticator code"
                                        }
                                        color: Theme.textMuted
                                        elide: Text.ElideRight
                                        textFormat: Text.PlainText
                                        font.family: Theme.font
                                        font.pixelSize: 9.5 * Theme.fontScale
                                        font.weight: Font.Medium
                                    }
                                    Text {
                                        x: 12
                                        y: 19
                                        width: parent.width - 12 - otpRight.width - 24
                                        text: detailOtp.done ? "Copied"
                                            : detailOtp.err
                                                ? (detailOtp.modelData.type === "hotp" ? "HOTP" : "Invalid code")
                                            : detailOtp.hasCode
                                                ? card.groupCode(detailOtp.c.code)
                                                : "\u00B7\u00B7\u00B7 \u00B7\u00B7\u00B7"
                                        color: detailOtp.done ? Theme.tint(0, 0.2)
                                            : detailOtp.err ? Theme.tint(2, 0.3)
                                            : detailOtp.soon ? Theme.warning : Theme.accent
                                        elide: Text.ElideRight
                                        textFormat: Text.PlainText
                                        font.family: Theme.font
                                        font.pixelSize: (detailOtp.hasCode || detailOtp.done || detailOtp.err ? 18 : 13) * Theme.fontScale
                                        font.weight: Font.DemiBold
                                        font.letterSpacing: 1.1
                                        Behavior on color { ColorAnimation { duration: 200 } }
                                    }
                                    Row {
                                        id: otpRight
                                        anchors { right: parent.right; rightMargin: 10; verticalCenter: parent.verticalCenter }
                                        spacing: 7
                                        Text {
                                            anchors.verticalCenter: parent.verticalCenter
                                            visible: detailOtp.c && detailOtp.c.code !== undefined && !!detailOtp.c.period
                                            width: visible ? 22 : 0
                                            horizontalAlignment: Text.AlignRight
                                            text: Math.ceil(detailOtp.secs) + "s"
                                            color: detailOtp.soon ? Theme.warning : Theme.textMuted
                                            textFormat: Text.PlainText
                                            font.family: Theme.font
                                            font.pixelSize: 9.5 * Theme.fontScale
                                            font.weight: Font.DemiBold
                                            Behavior on color { ColorAnimation { duration: 200 } }
                                        }
                                        Icon {
                                            anchors.verticalCenter: parent.verticalCenter
                                            name: detailOtp.done ? "check" : "copy"
                                            size: 13
                                            color: detailOtp.done ? Theme.tint(0, 0.2)
                                                : dOtpMouse.containsMouse ? Theme.accent : Theme.textMuted
                                        }
                                    }
                                    Rectangle {
                                        x: 12
                                        y: parent.height - 6
                                        width: parent.width - 24
                                        height: 2.5
                                        radius: 1.25
                                        color: Theme.alpha(Theme.text, 0.07)
                                        visible: detailOtp.hasCode && !!detailOtp.c.period
                                        Rectangle {
                                            height: parent.height
                                            radius: parent.radius
                                            width: detailOtp.c && detailOtp.c.period
                                                ? parent.width * Math.max(0, Math.min(1, detailOtp.secs / detailOtp.c.period)) : 0
                                            color: detailOtp.soon ? Theme.warning : Theme.accent
                                            Behavior on width { NumberAnimation { duration: 1000 } }
                                            Behavior on color { ColorAnimation { duration: 200 } }
                                        }
                                    }
                                    MouseArea {
                                        id: dOtpMouse
                                        anchors.fill: parent
                                        hoverEnabled: true
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: {
                                            if (detailOtp.hasCode)
                                                PassData.copyText(detailOtp.c.code, "otp:" + detailOtp.modelData.id)
                                        }
                                    }
                                }
                            }

                            Rectangle {
                                visible: card.detailOtps.length === 0
                                width: parent.width
                                height: 40
                                radius: 11
                                antialiasing: true
                                color: addOtpMouse.containsMouse ? Theme.alpha(Theme.accent, 0.16)
                                    : Theme.alpha(Theme.text, 0.035)
                                border.width: 1
                                border.color: addOtpMouse.containsMouse ? Theme.alpha(Theme.accent, 0.42)
                                    : Theme.alpha(Theme.text, 0.05)
                                Behavior on color { ColorAnimation { duration: 140 } }
                                Behavior on border.color { ColorAnimation { duration: 140 } }
                                Row {
                                    anchors { left: parent.left; leftMargin: 12; verticalCenter: parent.verticalCenter }
                                    spacing: 6
                                    Icon {
                                        anchors.verticalCenter: parent.verticalCenter
                                        name: "plus"
                                        size: 12
                                        color: Theme.accent
                                    }
                                    Text {
                                        anchors.verticalCenter: parent.verticalCenter
                                        text: "Add a code"
                                        color: Theme.accent
                                        textFormat: Text.PlainText
                                        font.family: Theme.font
                                        font.pixelSize: 11 * Theme.fontScale
                                        font.weight: Font.DemiBold
                                    }
                                }
                                Icon {
                                    anchors { right: parent.right; rightMargin: 12; verticalCenter: parent.verticalCenter }
                                    name: "chevronright"
                                    size: 12
                                    color: Theme.accent
                                }
                                MouseArea {
                                    id: addOtpMouse
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: card.startEdit()
                                }
                            }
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
                        height: notesBody.implicitHeight + 24
                        radius: 16
                        antialiasing: true
                        color: Theme.alpha(Theme.text, 0.04)
                        border.width: 1
                        border.color: Theme.alpha(Theme.text, 0.06)

                        Column {
                            id: notesBody
                            x: 14
                            y: 12
                            width: parent.width - 28
                            spacing: 8
                            Row {
                                spacing: 6
                                GlyphTile {
                                    anchors.verticalCenter: parent.verticalCenter
                                    glyph: "note"
                                    box: 24
                                    glyphSize: 12
                                    tint: Theme.accent
                                }
                                SectionLabel {
                                    anchors.verticalCenter: parent.verticalCenter
                                    text: "NOTES"
                                }
                            }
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

                    Item { width: 1; height: 8 }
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
                Column {
                    x: 42
                    anchors.verticalCenter: parent.verticalCenter
                    width: parent.width - 42 - 42
                    spacing: 0
                    Text {
                        width: parent.width
                        text: card.editOrig === "" ? "New password" : "Edit entry"
                        color: Theme.text
                        elide: Text.ElideRight
                        textFormat: Text.PlainText
                        font.family: Theme.font
                        font.pixelSize: 15 * Theme.fontScale
                        font.weight: Font.DemiBold
                    }
                    Lbl {
                        width: parent.width
                        text: card.editOrig === ""
                            ? "Create a new entry"
                            : (card.folderOf(card.editOrig) !== ""
                                ? "In " + card.folderOf(card.editOrig) : "Update this entry")
                        font.pixelSize: 9.5 * Theme.fontScale
                    }
                }
                IconButton {
                    anchors { right: parent.right; verticalCenter: parent.verticalCenter }
                    size: 32
                    iconSize: 15
                    icon: "lock"
                    tonal: true
                    onClicked: PassData.lock()
                }
            }

            Flickable {
                x: 14
                y: 62
                width: parent.width - 28
                height: parent.height - 62 - 64
                contentHeight: editColumn.height + 12
                clip: true
                boundsBehavior: Flickable.StopAtBounds
                flickableDirection: Flickable.VerticalFlick

                Column {
                    id: editColumn
                    width: parent.width
                    spacing: 10

                    // Entry basics: name and username.
                    Column {
                        width: parent.width
                        spacing: 6
                        SectionLabel {
                            x: 2
                            text: "ENTRY"
                        }
                        Rectangle {
                            width: parent.width
                            height: detailsCol.implicitHeight + 20
                            radius: 16
                            antialiasing: true
                            color: Theme.alpha(Theme.text, 0.04)
                            border.width: 1
                            border.color: Theme.alpha(Theme.text, 0.06)

                            Column {
                                id: detailsCol
                                x: 10
                                y: 10
                                width: parent.width - 20
                                spacing: 2

                                Field {
                                    id: nameField
                                    glyph: "tag"
                                    label: card.editOrig === "" ? "Name" : "Name or folder/name"
                                    hint: "mail/work, or just a name"
                                    nextItem: userField.inputItem
                                    onAccepted: userField.inputItem.forceActiveFocus()
                                }
                                Lbl {
                                    x: 2
                                    width: parent.width - 4
                                    visible: nameField.text.indexOf("/") >= 0
                                    text: {
                                        const raw = nameField.text.trim().replace(/\\/g, "/").replace(/^\/+|\/+$/g, "")
                                        const i = raw.lastIndexOf("/")
                                        if (i < 0)
                                            return ""
                                        const dir = raw.slice(0, i)
                                        const base = raw.slice(i + 1)
                                        return base === ""
                                            ? "Folder: " + dir + "  \u00B7  add a name after /"
                                            : "Folder: " + dir + "  \u00B7  Name: " + base
                                    }
                                    font.pixelSize: 10 * Theme.fontScale
                                }
                                Field {
                                    id: userField
                                    glyph: "user"
                                    label: "Username"
                                    hint: "optional"
                                    nextItem: passField.inputItem
                                    onAccepted: passField.inputItem.forceActiveFocus()
                                }
                            }
                        }
                    }

                    // Security: password and one-time link on their own rows.
                    Column {
                        width: parent.width
                        spacing: 6
                        SectionLabel {
                            x: 2
                            text: "SECURITY"
                        }
                        Rectangle {
                            width: parent.width
                            height: securityCol.implicitHeight + 20
                            radius: 16
                            antialiasing: true
                            color: Theme.alpha(Theme.text, 0.04)
                            border.width: 1
                            border.color: Theme.alpha(Theme.text, 0.06)

                            Column {
                                id: securityCol
                                x: 10
                                y: 10
                                width: parent.width - 20
                                spacing: 2

                                Field {
                                    id: passField
                                    glyph: "key"
                                    label: "Password"
                                    hint: "type or roll"
                                    secret: true
                                    generator: true
                                    nextItem: otpField.inputItem
                                    onAccepted: otpField.inputItem.forceActiveFocus()
                                }
                                Field {
                                    id: otpField
                                    glyph: "timer"
                                    label: "One-time link"
                                    hint: "otpauth://\u2026"
                                    secret: true
                                    nextItem: urlField.inputItem
                                    onAccepted: urlField.inputItem.forceActiveFocus()
                                }
                                Lbl {
                                    x: 2
                                    width: parent.width - 4
                                    visible: card.editExtraOtps.length > 0
                                    text: card.editExtraOtps.length + " more one-time "
                                        + (card.editExtraOtps.length === 1 ? "link is" : "links are")
                                        + " kept unchanged"
                                    font.pixelSize: 9.5 * Theme.fontScale
                                }
                            }
                        }
                    }

                    // Website and notes.
                    Column {
                        width: parent.width
                        spacing: 6
                        SectionLabel {
                            x: 2
                            text: "WEB & NOTES"
                        }
                        Rectangle {
                            width: parent.width
                            height: webCol.implicitHeight + 20
                            radius: 16
                            antialiasing: true
                            color: Theme.alpha(Theme.text, 0.04)
                            border.width: 1
                            border.color: Theme.alpha(Theme.text, 0.06)

                            Column {
                                id: webCol
                                x: 10
                                y: 10
                                width: parent.width - 20
                                spacing: 2

                                Field {
                                    id: urlField
                                    glyph: "link"
                                    label: "Website"
                                    hint: "optional"
                                    nextItem: notesEdit
                                    onAccepted: notesEdit.forceActiveFocus()
                                }

                                Item {
                                    width: parent.width
                                    height: 20 + notesBox.height
                                    Lbl {
                                        text: "Notes"
                                        font.pixelSize: 10.5 * Theme.fontScale
                                        font.weight: Font.Medium
                                        width: parent.width
                                    }
                                    Rectangle {
                                        id: notesBox
                                        y: 20
                                        width: parent.width
                                        height: Math.max(96, notesEdit.contentHeight + 28)
                                        radius: 11
                                        antialiasing: true
                                        color: notesEdit.activeFocus
                                            ? Theme.alpha(Theme.text, 0.075)
                                            : notesHover.hovered ? Theme.alpha(Theme.text, 0.065)
                                            : Theme.surface
                                        border.width: 1
                                        border.color: notesEdit.activeFocus
                                            ? Theme.alpha(Theme.accent, 0.68)
                                            : Theme.alpha(Theme.text, 0.045)
                                        Behavior on color { ColorAnimation { duration: 150; easing.type: Easing.OutCubic } }
                                        Behavior on border.color { ColorAnimation { duration: 150; easing.type: Easing.OutCubic } }

                                        HoverHandler { id: notesHover }

                                        Icon {
                                            x: 12
                                            y: 14
                                            name: "note"
                                            size: 14
                                            color: notesEdit.activeFocus ? Theme.accent : Theme.textMuted
                                            Behavior on color { ColorAnimation { duration: 150; easing.type: Easing.OutCubic } }
                                        }
                                        TextEdit {
                                            id: notesEdit
                                            x: 36
                                            y: 12
                                            width: parent.width - 36 - 12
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
                                            x: 36
                                            y: 12
                                            width: parent.width - 36 - 12
                                            visible: notesEdit.text === "" && !notesEdit.activeFocus
                                            text: "Optional notes, recovery codes, hints\u2026"
                                            opacity: 0.62
                                        }
                                    }
                                }
                            }
                        }
                    }

                    // Destructive zone stays out of the way until opened.
                    Rectangle {
                        visible: card.editOrig !== ""
                        width: parent.width
                        height: removeCol.implicitHeight + 20
                        radius: 16
                        antialiasing: true
                        color: Theme.alpha(Theme.critical, 0.055)
                        border.width: 1
                        border.color: Theme.alpha(Theme.critical, card.editConfirmDelete ? 0.36 : 0.17)
                        Behavior on border.color { ColorAnimation { duration: 160 } }

                        Column {
                            id: removeCol
                            x: 10
                            y: 10
                            width: parent.width - 20
                            spacing: 8

                            Row {
                                width: parent.width
                                height: 32
                                spacing: 8

                                GlyphTile {
                                    anchors.verticalCenter: parent.verticalCenter
                                    glyph: "trash"
                                    box: 30
                                    glyphSize: 14
                                    tint: Theme.critical
                                }
                                Column {
                                    anchors.verticalCenter: parent.verticalCenter
                                    width: Math.max(20, parent.width - 30 - 8 - removeToggle.width - 8)
                                    spacing: 1
                                    Text {
                                        width: parent.width
                                        text: "Remove entry"
                                        color: Theme.text
                                        elide: Text.ElideRight
                                        textFormat: Text.PlainText
                                        font.family: Theme.font
                                        font.pixelSize: 11.5 * Theme.fontScale
                                        font.weight: Font.Medium
                                    }
                                    Lbl {
                                        width: parent.width
                                        text: card.editConfirmDelete
                                            ? "Confirm below to delete it"
                                            : "Delete this entry from the store"
                                        font.pixelSize: 9.5 * Theme.fontScale
                                    }
                                }
                                Rectangle {
                                    id: removeToggle
                                    anchors.verticalCenter: parent.verticalCenter
                                    width: removeToggleText.implicitWidth + 22
                                    height: 28
                                    radius: 9
                                    antialiasing: true
                                    color: removeToggleMouse.containsMouse
                                        ? Theme.alpha(Theme.critical, 0.24)
                                        : Theme.alpha(Theme.critical, 0.14)
                                    border.width: 1
                                    border.color: Theme.alpha(Theme.critical, 0.28)
                                    scale: removeToggleMouse.pressed ? 0.96 : 1
                                    Behavior on color { ColorAnimation { duration: 120 } }
                                    Behavior on scale { NumberAnimation { duration: 90 } }

                                    Text {
                                        id: removeToggleText
                                        anchors.centerIn: parent
                                        text: card.editConfirmDelete ? "Cancel" : "Remove"
                                        color: Theme.tint(2, 0.2)
                                        textFormat: Text.PlainText
                                        font.family: Theme.font
                                        font.pixelSize: 10.5 * Theme.fontScale
                                        font.weight: Font.DemiBold
                                    }
                                    MouseArea {
                                        id: removeToggleMouse
                                        anchors.fill: parent
                                        hoverEnabled: true
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: card.editConfirmDelete = !card.editConfirmDelete
                                    }
                                }
                            }

                            Item {
                                width: parent.width
                                height: card.editConfirmDelete ? 32 : 0
                                clip: true
                                visible: height > 0.5
                                Behavior on height {
                                    NumberAnimation { duration: 180; easing.type: Easing.OutCubic }
                                }

                                Text {
                                    anchors.left: parent.left
                                    anchors.right: confirmRemove.left
                                    anchors.rightMargin: 8
                                    anchors.verticalCenter: parent.verticalCenter
                                    text: "Permanently delete this entry?"
                                    color: Theme.textMuted
                                    elide: Text.ElideRight
                                    textFormat: Text.PlainText
                                    font.family: Theme.font
                                    font.pixelSize: 10 * Theme.fontScale
                                }
                                Rectangle {
                                    id: confirmRemove
                                    anchors { right: parent.right; verticalCenter: parent.verticalCenter }
                                    width: confirmRemoveText.implicitWidth + 24
                                    height: 28
                                    radius: 9
                                    antialiasing: true
                                    color: confirmRemoveMouse.containsMouse ? "#FF5E54" : Theme.critical
                                    opacity: PassData.busy === "" ? 1 : 0.5
                                    scale: confirmRemoveMouse.pressed ? 0.96 : 1
                                    Behavior on color { ColorAnimation { duration: 120 } }
                                    Behavior on scale { NumberAnimation { duration: 90 } }

                                    Text {
                                        id: confirmRemoveText
                                        anchors.centerIn: parent
                                        text: PassData.busy === "Removing" ? "Removing\u2026" : "Delete entry"
                                        color: "#FFFFFF"
                                        textFormat: Text.PlainText
                                        font.family: Theme.font
                                        font.pixelSize: 10.5 * Theme.fontScale
                                        font.weight: Font.DemiBold
                                    }
                                    MouseArea {
                                        id: confirmRemoveMouse
                                        anchors.fill: parent
                                        hoverEnabled: true
                                        cursorShape: Qt.PointingHandCursor
                                        enabled: PassData.busy === ""
                                        onClicked: PassData.remove(card.editOrig)
                                    }
                                }
                            }
                        }
                    }
                }
            }

            // Soft fade into the sticky action bar so scrolled content
            // dissolves instead of ending on a hard clip.
            Rectangle {
                x: 14
                y: parent.height - 84
                width: parent.width - 28
                height: 24
                z: 1
                gradient: Gradient {
                    GradientStop { position: 0.0; color: Theme.alpha(Theme.bg, 0) }
                    GradientStop { position: 1.0; color: Theme.bg }
                }
            }

            // Sticky action bar keeps Cancel and Save always in reach.
            Rectangle {
                x: 0
                y: parent.height - 60
                width: parent.width
                height: 60
                z: 2
                color: Theme.bg
                bottomLeftRadius: card.radius
                bottomRightRadius: card.radius

                Rectangle {
                    anchors { top: parent.top; left: parent.left; right: parent.right
                              leftMargin: 14; rightMargin: 14 }
                    height: 1
                    color: Theme.alpha(Theme.text, 0.07)
                }
                Row {
                    x: 14
                    anchors.verticalCenter: parent.verticalCenter
                    width: parent.width - 28
                    spacing: 8

                    Button {
                        width: (parent.width - parent.spacing) * 0.36
                        height: 38
                        kind: "tonal"
                        label: "Cancel"
                        onClicked: card.back()
                    }
                    Button {
                        width: parent.width - (parent.width - parent.spacing) * 0.36 - parent.spacing
                        height: 38
                        kind: "primary"
                        icon: PassData.busy === "Saving" ? "spinner" : "check"
                        label: PassData.busy === "Saving" ? "Saving\u2026"
                            : (card.editOrig === "" ? "Add entry" : "Save changes")
                        enabled: card.canSave && PassData.busy === ""
                        onClicked: card.submit()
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
                    text: "Settings"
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
                        height: autoLockCol.implicitHeight + 24
                        radius: 12
                        color: Theme.surface
                        border.width: 1
                        border.color: Theme.alpha(Theme.text, 0.05)

                        Column {
                            id: autoLockCol
                            x: 12
                            y: 12
                            width: parent.width - 24
                            spacing: 7

                            Text {
                                width: parent.width
                                text: "Auto-lock"
                                color: Theme.text
                                textFormat: Text.PlainText
                                font.family: Theme.font
                                font.pixelSize: 12.5 * Theme.fontScale
                                font.weight: Font.DemiBold
                            }
                            Text {
                                width: parent.width
                                wrapMode: Text.Wrap
                                text: "How long the vault stays unlocked after you close the popup. Reopening within this time does not ask for your master password again. Locking by hand or rebooting still locks it immediately."
                                color: Theme.textMuted
                                textFormat: Text.PlainText
                                font.family: Theme.font
                                font.pixelSize: 10.5 * Theme.fontScale
                                lineHeight: 1.2
                            }
                            Flow {
                                width: parent.width
                                spacing: 6

                                Repeater {
                                    model: PassData.autoLockChoices

                                    delegate: Chip {
                                        required property var modelData
                                        label: modelData.label
                                        selected: PassData.autoLockMinutes === modelData.minutes
                                        onClicked: PassData.setAutoLockMinutes(modelData.minutes)
                                    }
                                }
                            }
                            Row {
                                spacing: 8
                                Button {
                                    implicitHeight: 34
                                    kind: "tonal"
                                    icon: "lock"
                                    label: "Lock now"
                                    enabled: PassData.unlocked
                                    onClicked: {
                                        PassData.lock()
                                        card.go("lock")
                                        card.syncStatusPage()
                                    }
                                }
                            }
                            Text {
                                width: parent.width
                                visible: !PassData.unlocked
                                wrapMode: Text.Wrap
                                text: "The vault is locked right now."
                                color: Theme.textMuted
                                textFormat: Text.PlainText
                                font.family: Theme.font
                                font.pixelSize: 9.5 * Theme.fontScale
                            }
                        }
                    }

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
                                text: "Saves one zip with everything: the whole pass store (passwords, websites, usernames, notes, one-time codes and folders), cached website icons, and the GPG public and private keys. Keep it somewhere safe: it contains the encrypted keys and all your password entries."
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
                                text: "Replaces the current password store and imports its cached website icons and GPG keys from a backup zip. When the store is unlocked, what is here now is saved as a pre-restore zip first."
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
