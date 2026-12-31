pragma Singleton
import Quickshell
import Quickshell.Io
import QtQuick

// State shared between the bar window and the tiny equalizer overlay window.
// The overlay cannot be a child of the bar: a window nested inside another
// window makes Qt repaint the whole bar every frame. As a sibling window it
// only repaints its own 48x26 surface, so the animation costs much less.
Singleton {
    id: root

    // The dock edge is shared by every monitor and retained between shell
    // restarts. The bar can be moved back to the top by dragging it upward.
    property alias bottomDocked: layoutAdapter.bottomDocked

    // User-facing appearance and module preferences. These live beside the
    // dock preference in one small JSON file and are shared by every screen.
    property alias barSize: layoutAdapter.barSize
    property alias fontFamily: layoutAdapter.fontFamily
    property alias fontSize: layoutAdapter.fontSize
    property alias accentPreset: layoutAdapter.accentPreset
    property alias backgroundOpacity: layoutAdapter.backgroundOpacity
    property alias popupCloseDelay: layoutAdapter.popupCloseDelay
    // How long the pointer must rest on an icon before its popup opens.
    property alias popupOpenDelay: layoutAdapter.popupOpenDelay
    // Folder where full backups are saved. Empty means the default folder.
    property alias backupDir: layoutAdapter.backupDir
    // Icons the user has dragged: name -> position (see bar/BarLayout.js).
    // Replaced, never edited in place, so bindings update.
    property alias iconPositions: layoutAdapter.iconPositions
    // The tools behind the "<" button: their order (left to right), the ones
    // moved out onto the bar, and whether the group is left open.
    property alias toolOrder: layoutAdapter.toolOrder
    property alias toolsOut: layoutAdapter.toolsOut
    property alias toolsOpen: layoutAdapter.toolsOpen
    readonly property var allTools: ["feeds", "flashcards", "reminder", "notes", "notification"]
    readonly property var orderedTools: {
        const saved = toolOrder.filter(t => allTools.indexOf(t) >= 0)
        return saved.concat(allTools.filter(t => saved.indexOf(t) < 0))
    }

    function resetArrangement() {
        layoutAdapter.iconPositions = ({})
        layoutAdapter.toolOrder = []
        layoutAdapter.toolsOut = []
    }

    property alias showWorkspaces: layoutAdapter.showWorkspaces
    property alias showWeather: layoutAdapter.showWeather
    property alias showClock: layoutAdapter.showClock
    property alias showTools: layoutAdapter.showTools
    property alias showReminder: layoutAdapter.showReminder
    property alias showNotes: layoutAdapter.showNotes
    property alias showFeeds: layoutAdapter.showFeeds
    property alias showFlashcards: layoutAdapter.showFlashcards
    property alias showNotifications: layoutAdapter.showNotifications
    property alias showMedia: layoutAdapter.showMedia
    property alias showScheduler: layoutAdapter.showScheduler
    property alias showNetwork: layoutAdapter.showNetwork
    property alias showVpn: layoutAdapter.showVpn
    property alias showPass: layoutAdapter.showPass
    property alias showSystem: layoutAdapter.showSystem
    property alias showBluetooth: layoutAdapter.showBluetooth
    property alias showMonitor: layoutAdapter.showMonitor
    property alias showTray: layoutAdapter.showTray
    property alias showPower: layoutAdapter.showPower
    property alias showScrollDots: layoutAdapter.showScrollDots
    property alias scrollDotsOpacity: layoutAdapter.scrollDotsOpacity

    function setBottomDocked(value) {
        const next = !!value
        if (layoutAdapter.bottomDocked !== next)
            layoutAdapter.bottomDocked = next
    }

    function resetPreferences() {
        layoutAdapter.bottomDocked = false
        layoutAdapter.barSize = "standard"
        layoutAdapter.fontFamily = "JetBrainsMono Nerd Font"
        layoutAdapter.fontSize = 13
        layoutAdapter.accentPreset = "blue"
        layoutAdapter.backgroundOpacity = 0.0
        layoutAdapter.popupCloseDelay = 300
        layoutAdapter.popupOpenDelay = 150
        layoutAdapter.showWorkspaces = true
        layoutAdapter.showWeather = true
        layoutAdapter.showClock = true
        layoutAdapter.showTools = true
        layoutAdapter.showReminder = true
        layoutAdapter.showNotes = true
        layoutAdapter.showFeeds = true
        layoutAdapter.showFlashcards = true
        layoutAdapter.showNotifications = true
        layoutAdapter.showMedia = true
        layoutAdapter.showScheduler = true
        layoutAdapter.showNetwork = true
        layoutAdapter.showVpn = true
        layoutAdapter.showPass = true
        layoutAdapter.showSystem = true
        layoutAdapter.showBluetooth = true
        layoutAdapter.showMonitor = true
        layoutAdapter.showTray = true
        layoutAdapter.showPower = true
        layoutAdapter.showScrollDots = true
        layoutAdapter.scrollDotsOpacity = 1.0
        layoutAdapter.toolsOpen = false
        resetArrangement()
    }

    FileView {
        id: layoutFile
        path: Quickshell.statePath("bar-layout.json")
        atomicWrites: true
        printErrors: false
        onAdapterUpdated: writeAdapter()
        onLoadFailed: error => {
            if (error === FileViewError.FileNotFound)
                writeAdapter()
        }

        JsonAdapter {
            id: layoutAdapter
            property bool bottomDocked: false

            property string barSize: "standard"
            property string fontFamily: "JetBrainsMono Nerd Font"
            property int fontSize: 13
            property string accentPreset: "blue"
            property real backgroundOpacity: 0.0
            property int popupCloseDelay: 300
            property int popupOpenDelay: 150
            property string backupDir: ""
            property var iconPositions: ({})
            property var toolOrder: []
            property var toolsOut: []
            property bool toolsOpen: false

            property bool showWorkspaces: true
            property bool showWeather: true
            property bool showClock: true
            property bool showTools: true
            property bool showReminder: true
            property bool showNotes: true
            property bool showFeeds: true
            property bool showFlashcards: true
            property bool showNotifications: true
            property bool showMedia: true
            property bool showScheduler: true
            property bool showNetwork: true
            property bool showVpn: true
            property bool showPass: true
            property bool showSystem: true
            property bool showBluetooth: true
            property bool showMonitor: true
            property bool showTray: true
            property bool showPower: true
            property bool showScrollDots: true
            property real scrollDotsOpacity: 1.0
        }
    }

    // Screens whose bar is in "edit" mode: the user double-clicked the bar and
    // its settings button is showing. The dock shows its "+" tile only then.
    // Replaced, never edited in place, so bindings update.
    property var editScreens: ({})

    function setEditing(screenName, on) {
        if (screenName === "" || (editScreens[screenName] === true) === !!on)
            return
        const next = Object.assign({}, editScreens)
        if (on)
            next[screenName] = true
        else
            delete next[screenName]
        editScreens = next
    }

    function isEditing(screenName) {
        return screenName !== "" && editScreens[screenName] === true
    }

    // Media pills by screen name. One bar and one overlay exist per screen, so
    // each overlay must follow the pill on its own screen.
    property var pills: ({})

    function registerPill(screenName, pill) {
        if (screenName === "")
            return
        const next = Object.assign({}, pills)
        next[screenName] = pill
        pills = next
    }

    function unregisterPill(screenName, pill) {
        if (pills[screenName] !== pill)
            return
        const next = Object.assign({}, pills)
        delete next[screenName]
        pills = next
    }

    function pillFor(screenName) {
        return screenName !== "" && pills[screenName] ? pills[screenName] : null
    }

    // Scheduler buttons by screen name. The scheduler's notification card is
    // a window of its own and grows out of the button on its own screen, so
    // it has to know where that button is.
    property var schedulers: ({})

    function registerScheduler(screenName, button) {
        if (screenName === "")
            return
        const next = Object.assign({}, schedulers)
        next[screenName] = button
        schedulers = next
    }

    function unregisterScheduler(screenName, button) {
        if (schedulers[screenName] !== button)
            return
        const next = Object.assign({}, schedulers)
        delete next[screenName]
        schedulers = next
    }

    function schedulerFor(screenName) {
        return screenName !== "" && schedulers[screenName] ? schedulers[screenName] : null
    }
}
