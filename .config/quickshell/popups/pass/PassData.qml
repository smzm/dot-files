pragma Singleton
import Quickshell
import Quickshell.Io
import QtQuick

// State of the password card, kept by scripts/pass-ctl.py.
//
// The master password is the passphrase of the GPG key behind the store. It
// is asked once, checked by really decrypting an entry, and then kept in
// memory only until the card is locked: by hand, or automatically after
// autoLockMinutes since the card was last open. Locking also tells gpg-agent to
// forget the password, so a terminal `pass` asks for it again as well.
//
// The password goes to the helper on stdin (never on the command line, where
// `ps` could show it). Decrypted entries are not kept: a password is fetched
// when an entry is opened and dropped when it is closed. Only user names,
// links and one-time links are kept (the codes are computed from them).
Singleton {
    id: root

    readonly property string script: Quickshell.shellPath("popups/pass/scripts/pass-ctl.py")

    // Auto-lock choices shown in Settings. 0 means it stays unlocked until a
    // manual lock or reboot. The chosen value lives in pass-settings.json.
    readonly property var autoLockChoices: [
        { minutes: 5, label: "5 min" },
        { minutes: 15, label: "15 min" },
        { minutes: 30, label: "30 min" },
        { minutes: 60, label: "1 hour" },
        { minutes: 240, label: "4 hours" },
        { minutes: 720, label: "12 hours" },
        { minutes: 0, label: "Never" }
    ]
    readonly property int defaultAutoLockMinutes: 60
    // Minutes after the card closes before it locks itself (0 = never).
    readonly property int autoLockMinutes: {
        const m = settingsAdapter.autoLockMinutes
        return (m === 0 || m >= 1) ? Math.round(m) : root.defaultAutoLockMinutes
    }
    // Seconds a copied password stays on the clipboard.
    readonly property int clipboardSeconds: 45

    function setAutoLockMinutes(minutes) {
        const m = Math.max(0, Math.round(Number(minutes) || 0))
        if (settingsAdapter.autoLockMinutes !== m)
            settingsAdapter.autoLockMinutes = m
    }

    // The card is open. Every screen has its own card, so they count in and
    // out instead of writing a flag that they could overwrite each other.
    property int openCards: 0
    readonly property bool active: openCards > 0
    property bool statusKnown: false
    property string store: ""
    property bool storeExists: true
    property bool storeConfigured: false
    property var storeRecipients: []      // [{ id, secret }]
    property var keyList: []              // secret GPG keys usable as recipients
    property int secretKeyCount: 0
    property int publicKeyCount: 0
    property bool gpgMissing: false

    // First-run setup (creating the GPG key pair and the password store).
    property bool setupBusy: false
    property string setupError: ""
    property string setupErrorDetail: ""

    property bool unlocked: false
    property bool unlocking: false
    property string unlockError: ""
    property int shake: 0                // bumped on a wrong password
    property string passphrase: ""       // memory only

    property var entries: []             // names, sorted: "mail/work"
    property var folders: []             // folder paths, including empty ones
    property var meta: ({})              // name -> { user, url, hasPassword, otp?, otps? }
    property var metaErrors: []           // entries that could not be decrypted for indexing
    property bool metaReady: false
    property var favicons: ({})           // website host -> cached icon path
    property var entryIcons: ({})         // entry name -> cached icon path, known before any decryption
    property string faviconSignature: ""
    property int faviconRetries: 0

    // Backup / restore of the pass store and its GPG keys.
    property bool picking: false
    property bool backupBusy: false
    property string backupMessage: ""
    property bool backupOk: true
    property string backupDir: ""
    property var passBackups: []

    // The entry that is open, decrypted. null when none or still loading.
    property var detail: null
    property string detailWanted: ""

    property string busy: ""             // "Saving", "Removing", "Moving", folder actions
    property string error: ""
    property string errorDetail: ""
    property string copied: ""           // what was copied last, for the tick
    property var codes: ({})             // token id -> { code, period, left, at }
    property int codeWatchers: 0         // cards showing a page with codes
    readonly property bool codesWanted: codeWatchers > 0

    // One entry may contain several appended OTP URIs, so model each token
    // separately instead of assuming one code per password entry.
    readonly property var otpAccounts: {
        const out = []
        for (const name of entries) {
            const m = meta[name]
            if (!m)
                continue
            const list = Array.isArray(m.otps) && m.otps.length ? m.otps
                : m.otp ? [{ uri: m.otp, issuer: m.issuer || "", account: m.account || "", type: "totp" }] : []
            for (let i = 0; i < list.length; i++) {
                const item = list[i] || ({})
                if (!item.uri)
                    continue
                out.push({ id: name + "::otp:" + i, name: name, uri: item.uri,
                           issuer: item.issuer || "", account: item.account || "",
                           type: item.type || "totp" })
            }
        }
        return out
    }

    signal saved(string name)
    signal removed()
    signal generated(string password)
    signal structureChanged()
    signal setupDone(var data)
    signal statusUpdated()

    // -------------------------------------------------------------- helpers

    function cardOpen(on) {
        openCards = Math.max(0, openCards + (on ? 1 : -1))
    }
    function watchCodes(on) {
        codeWatchers = Math.max(0, codeWatchers + (on ? 1 : -1))
    }

    function dismissError() {
        error = ""
        errorDetail = ""
    }
    function fail(title, detail) {
        errorDetail = detail || ""
        error = title
        errorTimer.restart()
    }
    function say(d, fallback) {
        // A helper failure as { title, detail }.
        if (!d)
            return { title: fallback, detail: "The helper did not answer. Is python3 installed?" }
        return { title: d.error === "wrong" ? "Wrong password" : d.error, detail: d.detail || "" }
    }

    // ------------------------------------------------------------ lifecycle

    Component.onCompleted: refreshIconIndex()

    onActiveChanged: {
        if (active) {
            lockTimer.stop()
            if (!unlocked)
                refreshIconIndex()
            if (!unlocked)
                refreshStatus()
            if (unlocked)
                refreshFavicons()
        } else if (unlocked) {
            detail = null
            if (autoLockMinutes > 0)
                lockTimer.restart()
            else
                lockTimer.stop()
        }
    }
    onAutoLockMinutesChanged: {
        if (unlocked && !active) {
            if (autoLockMinutes > 0)
                lockTimer.restart()
            else
                lockTimer.stop()
        }
    }

    function refreshStatus() {
        if (statusJob.run(["status"], {}))
            return
        statusJob.again = true
    }
    function refreshIconIndex() {
        if (iconIndexJob.run(["icon-index"], {}))
            return
        iconIndexJob.again = true
    }

    // Create the GPG key pair and/or the password store from the setup page.
    function initStore(data) {
        if (setupBusy)
            return false
        if (!initJob.run(["init"], data || ({})))
            return false
        setupBusy = true
        setupError = ""
        setupErrorDetail = ""
        return true
    }
    function dismissSetupError() {
        setupError = ""
        setupErrorDetail = ""
    }
    onCodesWantedChanged: ensureCodes()

    function unlock(password) {
        if (unlocking || !password)
            return
        unlocking = true
        unlockError = ""
        passphrase = password
        if (!unlockJob.run(["unlock"], { passphrase: password })) {
            unlocking = false
            passphrase = ""
        }
    }

    function lock() {
        unlocked = false
        unlocking = false
        passphrase = ""
        entries = []
        folders = []
        meta = ({})
        metaErrors = []
        metaReady = false
        detail = null
        detailWanted = ""
        codes = ({})
        // Favicon values are local file paths, not secrets. Keep this small
        // map through lock/unlock cycles so reopening the popup doesn't start
        // another helper process for icons already resolved in this session.
        faviconSignature = ""
        faviconRetries = 0
        faviconRetryTimer.stop()
        otpTimer.stop()
        lockTimer.stop()
        forgetJob.run(["forget"], {})
    }

    // Lock after the card has been closed for a while.
    Timer {
        id: lockTimer
        interval: Math.max(1, root.autoLockMinutes) * 60000
        onTriggered: root.lock()
    }

    // Persisted preferences (currently the auto-lock timeout). Lives in the
    // shell state folder like the other cards' settings.
    FileView {
        id: settingsFile
        path: Quickshell.statePath("pass-settings.json")
        atomicWrites: true
        printErrors: false
        onAdapterUpdated: writeAdapter()
        onLoadFailed: error => {
            if (error === FileViewError.FileNotFound)
                writeAdapter()
        }

        JsonAdapter {
            id: settingsAdapter
            property int autoLockMinutes: 60
        }
    }
    Timer {
        id: errorTimer
        interval: 7000
        onTriggered: root.dismissError()
    }

    // --------------------------------------------------------------- reading

    function reload() {
        if (!unlocked)
            return
        listJob.run(["list"], {})
    }
    function loadMeta() {
        if (!unlocked)
            return
        if (!metaJob.run(["meta"], { passphrase: passphrase }))
            metaJob.again = true
    }

    function show(name) {
        detailWanted = name
        if (detail && detail.name !== name)
            detail = null
        if (!showJob.run(["show", name], { passphrase: passphrase }))
            showJob.again = true
    }
    function closeDetail() {
        detailWanted = ""
        detail = null
    }

    // Copy an entry's password straight from the list, without opening it.
    function copyPasswordOf(name) {
        quickJob.name = name
        quickJob.run(["show", name], { passphrase: passphrase })
    }

    // -------------------------------------------------------------- writing

    function save(entry) {
        if (busy !== "")
            return
        busy = "Saving"
        dismissError()
        saveJob.name = entry.name
        saveJob.run(["save"], entry)
    }
    function remove(name) {
        if (busy !== "")
            return
        busy = "Removing"
        dismissError()
        removeJob.run(["remove", name], {})
    }
    function createFolder(path) {
        if (busy !== "")
            return
        busy = "Creating folder"
        dismissError()
        folderJob.run(["folder"], { action: "create", path: path })
    }
    function removeFolder(path) {
        if (busy !== "")
            return
        busy = "Removing folder"
        dismissError()
        folderJob.run(["folder"], { action: "remove", path: path })
    }
    function moveItem(oldName, newName, kind) {
        if (busy !== "" || oldName === newName)
            return
        busy = "Moving"
        dismissError()
        moveJob.run(["move"], {
            old: oldName,
            name: newName,
            kind: kind || "",
            passphrase: passphrase
        })
    }
    function generate(length, symbols) {
        genJob.run(["generate", String(length), symbols ? "1" : "0"], {})
    }

    // ------------------------------------------------------------- backups

    function describeBackup(s) {
        if (!s)
            return ""
        const parts = []
        if (s.entries !== undefined)
            parts.push(s.entries + (s.entries === 1 ? " entry" : " entries"))
        if (s.folders !== undefined)
            parts.push(s.folders + (s.folders === 1 ? " folder" : " folders"))
        if (s.icons)
            parts.push(s.icons + (s.icons === 1 ? " website icon" : " website icons"))
        if (s.privateKey || s.publicKey)
            parts.push(s.privateKey ? "public + private keys" : "public key")
        return parts.join("  ·  ")
    }
    function backupWhen(ms) {
        return Qt.formatDateTime(new Date(ms), "d MMM yyyy, HH:mm")
    }
    function refreshPassBackups() {
        if (!backupListJob.run(["list-backups"], {}))
            backupListJob.again = true
    }
    function backupPassStore() {
        if (backupBusy)
            return
        if (!unlocked) {
            backupOk = false
            backupMessage = "Unlock the password store before making a backup."
            return
        }
        backupBusy = true
        backupMessage = ""
        if (!backupJob.run(["backup"], { passphrase: passphrase })) {
            backupBusy = false
            backupOk = false
            backupMessage = "The password helper is busy. Try again."
        }
    }
    function restorePassStore(path) {
        if (backupBusy)
            return
        const file = String(path || "").trim()
        if (file === "")
            return
        backupBusy = true
        backupMessage = ""
        if (!restoreJob.run(["restore"], { path: file, passphrase: passphrase })) {
            backupBusy = false
            backupOk = false
            backupMessage = "The password helper is busy. Try again."
        }
    }
    function pick(kind, callback) {
        if (picker.running)
            return
        picker.callback = callback || null
        root.picking = true
        if (!picker.run(kind))
            root.picking = false
    }
    function afterRestore() {
        const pw = passphrase
        refreshStatus()
        entries = []
        folders = []
        meta = ({})
        metaErrors = []
        metaReady = false
        detail = null
        detailWanted = ""
        codes = ({})
        // The favicon map is independent of the password store and remains
        // valid after restoring entries; the on-disk cache is not backed up.
        faviconSignature = ""
        faviconRetries = 0
        faviconRetryTimer.stop()
        unlocked = false
        if (pw !== "")
            unlock(pw)
    }

    function copyText(text, key) {
        if (!text)
            return
        copyJob.key = key
        copyJob.run(["copy", String(clipboardSeconds)], { text: text })
    }
    Timer {
        id: copiedTimer
        interval: 1600
        onTriggered: root.copied = ""
    }

    // ------------------------------------------------------------- favicons

    // Must match icon_site() in pass-ctl.py: lowercase host, no "www.",
    // optional port kept.
    function faviconHostOf(url) {
        let s = String(url || "").trim()
        if (s === "")
            return ""
        if (!/^[a-z][a-z0-9+.-]*:\/\//i.test(s))
            s = "https://" + s
        const m = /^(https?):\/\/([^/?#]+)/i.exec(s)
        if (!m)
            return ""
        let host = m[2].replace(/^.*@/, "").toLowerCase()
        if (host.indexOf("www.") === 0)
            host = host.slice(4)
        return host
    }
    function faviconHosts() {
        const hosts = []
        const seen = ({})
        for (const name in meta) {
            const m = meta[name]
            const host = m && m.url ? faviconHostOf(m.url) : ""
            if (host === "" || seen[host])
                continue
            seen[host] = true
            hosts.push(host)
        }
        return hosts
    }
    function pruneFavicons() {
        const live = ({})
        for (const host of faviconHosts())
            live[host] = true
        const next = ({})
        let changed = false
        for (const host in favicons) {
            if (live[host])
                next[host] = favicons[host]
            else
                changed = true
        }
        if (changed)
            favicons = next
    }
    function refreshFavicons() {
        if (!unlocked)
            return
        const urls = []
        const seen = ({})
        for (const name in meta) {
            const m = meta[name]
            if (!m || !m.url)
                continue
            const u = String(m.url).trim()
            if (u === "")
                continue
            const host = faviconHostOf(u)
            if (host === "" || favicons[host])
                continue
            const key = u.toLowerCase()
            if (seen[key])
                continue
            seen[key] = true
            urls.push(u)
        }
        urls.sort()
        if (urls.length === 0)
            return
        const signature = urls.join("\n")
        if (signature !== faviconSignature) {
            faviconSignature = signature
            faviconRetries = 0
            faviconRetryTimer.stop()
        }
        const named = ({})
        for (const name in meta) {
            const m = meta[name]
            if (m && m.url)
                named[name] = String(m.url).trim()
        }
        if (!faviconJob.run(["favicons"], { urls: urls, entries: named })) {
            faviconJob.again = true
            return
        }
    }
    Timer {
        id: faviconRetryTimer
        interval: 12000
        onTriggered: root.refreshFavicons()
    }

    // ----------------------------------------------------------------- codes

    function refreshCodes() {
        if (!unlocked || !codesWanted || otpAccounts.length === 0)
            return
        const items = otpAccounts.map(item => ({ id: item.id, uri: item.uri }))
        if (!otpJob.run(["otp"], { items: items }))
            otpJob.again = true
    }
    // Milliseconds until the earliest live code rotates, or -1 when the
    // current set has no time-based codes (all errors / HOTP only).
    function codeDelayMs() {
        let best = -1
        for (const id in codes) {
            const c = codes[id]
            if (!c || c.code === undefined || c.period === undefined)
                continue
            const ms = secondsLeft(id, Date.now()) * 1000
            if (best < 0 || ms < best)
                best = ms
        }
        return best
    }
    function armOtpTimer() {
        if (!unlocked || !codesWanted)
            return
        const ms = codeDelayMs()
        if (ms < 0) {
            otpTimer.stop()
            return
        }
        otpTimer.interval = Math.max(300, Math.max(0, ms) + 250)
        otpTimer.restart()
    }
    function applyCodes(data) {
        if (!data)
            return
        const now = Date.now()
        const next = {}
        for (const k in data) {
            const c = data[k]
            next[k] = c && c.error ? { error: c.error }
                : { code: c.code, period: c.period, left: c.left, at: now }
        }
        codes = next
        armOtpTimer()
    }
    // Show codes immediately when they are already known; only ask the
    // helper again when nothing is cached or the cached code has expired.
    function ensureCodes() {
        if (!unlocked || !codesWanted) {
            otpTimer.stop()
            return
        }
        const count = Object.keys(codes).length
        const delay = codeDelayMs()
        if (count === 0) {
            refreshCodes()
            return
        }
        if (delay >= 0 && delay <= 0) {
            refreshCodes()
            return
        }
        if (delay < 0)
            return
        armOtpTimer()
    }
    Timer {
        id: otpTimer
        onTriggered: root.refreshCodes()
    }
    onMetaChanged: {
        if (unlocked) {
            // Entries may have been removed or changed: forget cached icon
            // paths that no longer belong to any current entry. While locked
            // (meta becomes empty) the map is kept for a fast unlock.
            pruneFavicons()
            faviconSignature = ""
            faviconRetries = 0
            faviconRetryTimer.stop()
            refreshFavicons()
        }
    }

    // Seconds left of a code, counted from when it was computed.
    function secondsLeft(name, now) {
        const c = codes[name]
        if (!c || c.left === undefined)
            return 0
        return Math.max(0, c.left - (now - c.at) / 1000)
    }

    // -------------------------------------------------------------- the jobs

    component Job: Process {
        id: job
        property string payload: ""
        property bool again: false
        signal result(var d)
        // The process has really ended, so it can be started again.
        signal finished()

        function run(args, data) {
            if (running)
                return false
            command = ["python3", root.script].concat(args)
            payload = JSON.stringify(data || {})
            running = true
            return true
        }

        stdinEnabled: true
        onStarted: {
            write(payload + "\n")
            payload = ""
        }
        onExited: job.finished()
        stdout: StdioCollector {
            onStreamFinished: {
                let d = null
                try { d = JSON.parse(text) } catch (e) { d = null }
                job.result(d)
            }
        }
    }

    Job {
        id: statusJob
        onFinished: {
            if (again) {
                again = false
                root.refreshStatus()
            }
        }
        onResult: d => {
            if (!d || d.error) {
                root.fail("Password helper failed", d ? d.detail : "The helper did not answer. Is python3 installed?")
                return
            }
            // Update every field before announcing the new status: listeners
            // must never see statusKnown=true with stale store/key defaults.
            root.store = d.store
            root.storeExists = d.exists
            root.storeConfigured = !!d.gpgId
            root.storeRecipients = d.recipients || []
            root.keyList = d.keys || []
            root.secretKeyCount = d.secretKeyCount || 0
            root.publicKeyCount = d.publicKeyCount || 0
            root.gpgMissing = !d.gpg
            root.statusKnown = true
            root.statusUpdated()
        }
    }

    Job {
        id: initJob
        onResult: d => {
            root.setupBusy = false
            if (!d || d.error) {
                root.setupError = !d ? "The password helper did not answer"
                    : String(d.error)
                root.setupErrorDetail = d && d.detail ? String(d.detail) : ""
                return
            }
            root.setupError = ""
            root.setupErrorDetail = ""
            root.refreshStatus()
            root.setupDone(d)
        }
    }

    Job {
        id: iconIndexJob
        onFinished: {
            if (again) {
                again = false
                root.refreshIconIndex()
            }
        }
        onResult: d => {
            if (d && d.icons)
                root.entryIcons = d.icons
        }
    }

    Job {
        id: unlockJob
        onResult: d => {
            root.unlocking = false
            if (!d || d.error) {
                root.passphrase = ""
                root.unlockError = !d ? "The helper did not answer"
                    : d.error === "wrong" ? "Wrong password" : (d.detail || d.error)
                root.shake += 1
                return
            }
            root.entries = d.entries
            root.folders = d.folders || []
            if (d.meta !== undefined) {
                root.meta = d.meta
                root.metaErrors = d.errors || []
                root.metaReady = true
                if (d.codes)
                    root.applyCodes(d.codes)
            }
            root.unlocked = true
            root.ensureCodes()
            if (d.meta === undefined) {
                root.loadMeta()
            } else {
                // The unlock answer already carried metadata and codes, so
                // only the local icon maps need refreshing.
                root.pruneFavicons()
                root.refreshIconIndex()
                root.refreshFavicons()
            }
        }
    }

    Job {
        id: listJob
        onResult: d => {
            if (d && d.entries) {
                root.entries = d.entries
                root.folders = d.folders || []
            } else if (d && d.error) {
                root.fail(d.error, d.detail)
            }
            root.loadMeta()
        }
    }

    Job {
        id: metaJob
        onFinished: {
            if (again) {
                again = false
                root.loadMeta()
            }
        }
        onResult: d => {
            if (d && d.meta) {
                root.meta = d.meta
                root.metaErrors = d.errors || []
                root.metaReady = true
                if (d.codes)
                    root.applyCodes(d.codes)
                root.refreshIconIndex()
            } else if (d && d.error === "wrong") {
                // gpg-agent lost the password and the one we hold no longer fits.
                root.lock()
            }
        }
    }

    Job {
        id: showJob
        onResult: d => {
            if (!d || d.error) {
                const m = root.say(d, "Could not open the entry")
                root.fail(m.title, m.detail)
            } else if (d.name === root.detailWanted) {
                root.detail = d
            }
        }
        onFinished: {
            if (!again)
                return
            again = false
            if (root.detailWanted !== "" && (!root.detail || root.detail.name !== root.detailWanted))
                root.show(root.detailWanted)
        }
    }

    Job {
        id: quickJob
        property string name: ""
        onResult: d => {
            if (!d || d.error) {
                const m = root.say(d, "Could not open the entry")
                root.fail(m.title, m.detail)
                return
            }
            root.copyText(d.password, "pw:" + name)
        }
    }

    Job {
        id: saveJob
        property string name: ""
        onResult: d => {
            root.busy = ""
            if (!d || d.error) {
                const m = root.say(d, "Could not save")
                root.fail(m.title, m.detail)
                return
            }
            root.detail = null
            root.reload()
            root.saved(d.name || name)
        }
    }

    Job {
        id: removeJob
        onResult: d => {
            root.busy = ""
            if (!d || d.error) {
                const m = root.say(d, "Could not remove")
                root.fail(m.title, m.detail)
                return
            }
            root.detail = null
            root.detailWanted = ""
            root.reload()
            root.removed()
        }
    }

    Job {
        id: folderJob
        onResult: d => {
            root.busy = ""
            if (!d || d.error) {
                const m = root.say(d, "Could not update the folder")
                root.fail(m.title, m.detail)
                return
            }
            root.reload()
            root.structureChanged()
        }
    }

    Job {
        id: moveJob
        onResult: d => {
            root.busy = ""
            if (!d || d.error) {
                const m = root.say(d, "Could not move that item")
                root.fail(m.title, m.detail)
                return
            }
            root.reload()
            root.structureChanged()
        }
    }

    Job {
        id: faviconJob
        onFinished: {
            if (again) {
                again = false
                root.refreshFavicons()
            }
        }
        onResult: d => {
            if (!d || !d.icons || !root.unlocked)
                return
            root.favicons = Object.assign({}, root.favicons, d.icons)
            root.refreshIconIndex()
            const missing = root.faviconHosts().some(host => !root.favicons[host])
            if (missing && root.unlocked && root.faviconRetries < 3) {
                root.faviconRetries += 1
                faviconRetryTimer.restart()
            } else if (!missing) {
                root.faviconRetries = 0
                faviconRetryTimer.stop()
            }
        }
    }

    Job {
        id: backupJob
        onResult: d => {
            root.backupBusy = false
            if (!d || d.error) {
                const m = root.say(d, "Could not back up the password store")
                root.backupOk = false
                root.backupMessage = m.title + (m.detail ? " — " + m.detail : "")
                return
            }
            root.backupOk = true
            root.backupMessage = "Saved " + String(d.path).split("/").pop() + "\n"
                + String(d.dir) + (d.summary ? "\n" + root.describeBackup(d.summary) : "")
            root.refreshPassBackups()
        }
    }

    Job {
        id: restoreJob
        onResult: d => {
            root.backupBusy = false
            if (!d || d.error) {
                const m = root.say(d, "Could not restore the password backup")
                root.backupOk = false
                root.backupMessage = m.title + (m.detail ? " — " + m.detail : "")
                return
            }
            root.backupOk = true
            root.backupMessage = "Restored  ·  " + root.describeBackup(d.restored)
                + (d.safetyBackup
                    ? "\nThe previous store and keys are kept as " + String(d.safetyBackup).split("/").pop()
                    : "")
                + (d.safetyError ? "\nSafety copy skipped: " + d.safetyError : "")
            root.refreshPassBackups()
            root.afterRestore()
        }
    }

    Job {
        id: backupListJob
        onFinished: {
            if (again) {
                again = false
                root.refreshPassBackups()
            }
        }
        onResult: d => {
            if (!d || !d.ok)
                return
            root.backupDir = d.dir || ""
            root.passBackups = d.backups || []
        }
    }

    Process {
        id: picker
        property var callback: null
        function run(kind) {
            if (running)
                return false
            command = ["python3", root.script, kind === "folder" ? "pick-folder" : "pick-file"]
            running = true
            return true
        }
        stdout: StdioCollector {
            onStreamFinished: {
                let parsed = null
                try {
                    parsed = JSON.parse(text)
                } catch (e) {
                    parsed = { ok: false, error: "No answer from the file chooser" }
                }
                const cb = picker.callback
                picker.callback = null
                root.picking = false
                if (cb)
                    cb(parsed)
            }
        }
        onExited: root.picking = false
    }

    Job {
        id: genJob
        onResult: d => {
            if (d && d.password)
                root.generated(d.password)
        }
    }

    Job {
        id: copyJob
        property string key: ""
        onResult: d => {
            if (!d || d.error) {
                const m = root.say(d, "Could not copy")
                root.fail(m.title, m.detail)
                return
            }
            root.copied = key
            copiedTimer.restart()
        }
    }

    Job {
        id: otpJob
        onFinished: {
            if (again) {
                again = false
                root.refreshCodes()
            }
        }
        onResult: d => {
            if (!d || !d.codes)
                return
            root.applyCodes(d.codes)
        }
    }

    Job { id: forgetJob }
}
