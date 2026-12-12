pragma Singleton
import Quickshell
import Quickshell.Io
import QtQuick

// State of the desktop dock: which apps are pinned, where the dock lives and
// how it looks. Everything is saved to dock.json in the shell's state folder,
// so it survives restarts. The dock itself (widgets/Dock.qml) only shows on a
// workspace that has no windows; this file knows nothing about workspaces.
Singleton {
    id: root

    // ---- Saved preferences -------------------------------------------------
    property alias enabled: adapter.enabled
    // "bottom" or "top". Shared by every screen.
    property alias position: adapter.position
    // Size of one icon slot in px (44 / 56 / 68 in the settings).
    property alias iconSize: adapter.iconSize
    property alias magnify: adapter.magnify
    property alias showLabels: adapter.showLabels
    // The dock's card. Turn it off and the icons float on the desktop.
    property alias showBackground: adapter.showBackground
    // "#RRGGBB". Always set it through setBackgroundColor(), which checks it.
    property alias backgroundColor: adapter.backgroundColor
    // 0.05 .. 1.0
    property alias backgroundOpacity: adapter.backgroundOpacity
    // Desktop entry ids, in dock order. Always assign a new array.
    property alias pinned: adapter.pinned

    readonly property bool atBottom: position !== "top"

    // The card colour with its opacity applied, and whether it is light enough
    // that the dock must draw its lines and plates dark instead of white.
    readonly property color cardColor: {
        const c = Qt.color(validColor(backgroundColor) ? backgroundColor : "#0E0F13")
        return Qt.rgba(c.r, c.g, c.b, Math.max(0.05, Math.min(1, backgroundOpacity)))
    }
    readonly property bool cardIsLight: showBackground
        && (0.2126 * cardColor.r + 0.7152 * cardColor.g + 0.0722 * cardColor.b) > 0.6

    function validColor(value) {
        return typeof value === "string" && /^#[0-9a-fA-F]{6}$/.test(value)
    }

    // Accepts "#RRGGBB" or "RRGGBB". Returns false (and changes nothing) for
    // anything else, so a half-typed value never breaks the dock.
    function setBackgroundColor(value) {
        let hex = String(value || "").trim()
        if (hex !== "" && hex[0] !== "#")
            hex = "#" + hex
        if (!validColor(hex))
            return false
        adapter.backgroundColor = hex.toUpperCase()
        return true
    }

    // ---- Runtime state -----------------------------------------------------
    // Id of the app that was just started and has no window yet (the icon
    // bounces while this is set).
    property string launchingId: ""
    // Name of the screen whose "add apps" picker is open, "" when closed.
    property string pickerScreen: ""

    // The pinned apps that are installed, as { id, entry } in dock order. An
    // app that is pinned but not installed (right now) is kept in `pinned`
    // and simply not shown, so it returns if the app is installed again.
    readonly property var slots: {
        const apps = DesktopEntries.applications.values
        const out = []
        for (const id of pinned) {
            let found = null
            for (let i = 0; i < apps.length; i++) {
                if (apps[i].id === id) {
                    found = apps[i]
                    break
                }
            }
            if (found)
                out.push({ id: id, entry: found })
        }
        return out
    }

    // ---- Pinning -----------------------------------------------------------
    function isPinned(id) {
        return pinned.indexOf(id) !== -1
    }

    function pin(id) {
        if (id === "" || isPinned(id))
            return
        pinned = pinned.concat([id])
    }

    function unpin(id) {
        if (isPinned(id))
            pinned = pinned.filter(entry => entry !== id)
    }

    function toggle(id) {
        if (isPinned(id))
            unpin(id)
        else
            pin(id)
    }

    // Move one place towards the start (delta -1) or the end (delta +1) among
    // the apps that are shown. Pinned apps that are not installed keep their
    // own place in the saved order.
    function move(id, delta) {
        const shown = slots
        let at = -1
        for (let i = 0; i < shown.length; i++) {
            if (shown[i].id === id) {
                at = i
                break
            }
        }
        const target = at + (delta < 0 ? -1 : 1)
        if (at === -1 || target < 0 || target >= shown.length)
            return

        const list = pinned.filter(entry => entry !== id)
        const neighbour = list.indexOf(shown[target].id)
        if (neighbour === -1)
            return
        list.splice(delta < 0 ? neighbour : neighbour + 1, 0, id)
        pinned = list
    }

    // Put an app at a given place (0 = first) among the apps that are shown,
    // used by drag and drop. Pinned apps that are not installed keep their
    // own place in the saved order.
    function moveTo(id, target) {
        const shown = slots
        let at = -1
        for (let i = 0; i < shown.length; i++) {
            if (shown[i].id === id) {
                at = i
                break
            }
        }
        if (at === -1)
            return
        target = Math.max(0, Math.min(shown.length - 1, target))
        if (target === at)
            return

        const others = shown.filter(s => s.id !== id)
        const list = pinned.filter(entry => entry !== id)
        if (target >= others.length) {
            const last = list.indexOf(others[others.length - 1].id)
            list.splice(last + 1, 0, id)
        } else {
            const before = list.indexOf(others[target].id)
            list.splice(before, 0, id)
        }
        pinned = list
    }

    function clearPinned() {
        pinned = []
    }

    // ---- Starting apps -----------------------------------------------------
    function launch(entry, id) {
        if (!entry)
            return
        launchingId = id
        launchTimer.restart()
        entry.execute()
    }

    function stopLaunching() {
        launchTimer.stop()
        launchingId = ""
    }

    Timer {
        id: launchTimer
        interval: 7000
        onTriggered: root.launchingId = ""
    }

    // ---- Picker ------------------------------------------------------------
    function openPicker(screenName) {
        pickerScreen = screenName
    }

    function closePicker() {
        pickerScreen = ""
    }

    // ---- Icons -------------------------------------------------------------
    // Icons the theme lookup could not find but scripts/icon-resolve.py did:
    // { iconName: "/abs/path" }. Replaced (never edited in place) so anything
    // showing an icon updates when a new one is found.
    property var foundIcons: ({})
    // Icon names already asked about, so each is searched for only once.
    property var asked: ({})
    property var iconQueue: []

    function isPath(value) {
        return value.startsWith("/") || value.startsWith(":/") || value.indexOf("://") > 0
    }

    // A full path with no file extension (Icon=/path/to/app, file app.png):
    // Qt cannot load it as it is, so the resolver script finds the real file.
    function needsResolve(value) {
        return value.startsWith("/") && !/\.[A-Za-z0-9]{2,5}$/.test(value)
    }

    // The icon name to look up for an app: its own, or failing that its id.
    function iconName(entry) {
        return entry ? (entry.icon || entry.id || "") : ""
    }

    // A plain "/usr/share/..." string given to an Image is resolved against the
    // component's own resources (qrc:/usr/share/...) and cannot be opened.
    // A real file needs a file:// URL.
    function fileUrl(value) {
        if (!value || !value.startsWith("/"))
            return value
        return "file://" + value.split("/").map(encodeURIComponent).join("/")
    }

    // Resolve an icon to something an image can load. Full paths and URLs are
    // used as they are; theme names are looked up, then icons found by the
    // resolver script, then a few generic names, and finally the bundled glyph,
    // so the dock never shows a broken image. iconPath(name, true) returns ""
    // when the theme has no such icon. Returns "" when no icon is found at all.
    function iconSource(name) {
        const value = name || ""
        if (isPath(value))
            return needsResolve(value) ? fileUrl(foundIcons[value] || "") : fileUrl(value)

        if (value !== "") {
            const themed = Quickshell.iconPath(value, true)
            if (themed !== "")
                return fileUrl(themed)
            const found = foundIcons[value]
            if (found)
                return fileUrl(found)
        }

        // Nothing found: "" tells the caller (widgets/AppIcon.qml) to draw its
        // own minimal placeholder.
        return ""
    }

    // Ask the resolver script about an app whose icon is not in the theme.
    // Call this once when an icon is first shown; it does nothing when the
    // theme already has the icon or it was asked about before.
    function ensureIcon(entry) {
        const name = iconName(entry)
        if (name === "" || (isPath(name) && !needsResolve(name)) || asked[name])
            return
        if (!isPath(name) && Quickshell.iconPath(name, true) !== "") {
            if (!asked["theme:" + name]) {
                asked["theme:" + name] = true
                console.warn("[dock-icon] theme has '" + name + "' -> " + Quickshell.iconPath(name, true))
            }
            return
        }
        asked[name] = true
        console.warn("[dock-icon] asking resolver for '" + name + "' (entry " + entry.id + ")")
        const command = entry.command && entry.command.length > 0 ? entry.command[0] : ""
        iconQueue = iconQueue.concat([[name, command]])
        runNextIcon()
    }

    function runNextIcon() {
        if (iconProc.running || iconQueue.length === 0)
            return
        const job = iconQueue[0]
        iconQueue = iconQueue.slice(1)
        iconProc.command = ["python3", Quickshell.shellPath("dock/scripts/icon-resolve.py"),
                            job[0], job[1]]
        iconProc.running = true
    }

    function iconFound(text) {
        let data
        try {
            data = JSON.parse(text)
        } catch (e) {
            return
        }
        console.warn("[dock-icon] resolver answered: " + text.trim())
        if (!data || !data.icon || !data.path)
            return
        const next = Object.assign({}, foundIcons)
        next[data.icon] = data.path
        foundIcons = next
    }

    Process {
        id: iconProc
        stdout: StdioCollector {
            onStreamFinished: root.iconFound(text)
        }
        onExited: root.runNextIcon()
    }

    function reset() {
        adapter.enabled = true
        adapter.position = "bottom"
        adapter.iconSize = 56
        adapter.magnify = true
        adapter.showLabels = true
        adapter.showBackground = true
        adapter.backgroundColor = "#0E0F13"
        adapter.backgroundOpacity = 0.20
    }

    FileView {
        id: file
        path: Quickshell.statePath("dock.json")
        atomicWrites: true
        printErrors: false
        onAdapterUpdated: writeAdapter()
        onLoadFailed: error => {
            if (error === FileViewError.FileNotFound)
                writeAdapter()
        }

        JsonAdapter {
            id: adapter
            property bool enabled: true
            property string position: "bottom"
            property int iconSize: 56
            property bool magnify: true
            property bool showLabels: true
            property bool showBackground: true
            property string backgroundColor: "#0E0F13"
            property real backgroundOpacity: 0.20
            property var pinned: []
        }
    }
}
