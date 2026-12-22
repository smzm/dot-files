import Quickshell
import Quickshell.Wayland
import QtQuick
import "../common"
import "../popups/bluetooth"
import "../popups/calendar"
import "../popups/feeds"
import "../popups/flashcards"
import "../popups/language"
import "../popups/media"
import "../popups/monitor"
import "../popups/network"
import "../popups/notes"
import "../popups/notifications"
import "../popups/pass"
import "../popups/power"
import "../popups/reminders"
import "../popups/scheduler"
import "../popups/system"
import "../popups/vpn"
import "../popups/weather"
import "../popups/worldclock"

// One shared popup surface for all bar cards. Each trigger supplies its own
// screen-relative anchor, including the two separate clock hit zones and the
// two fold-out utility buttons.
//
// The target card cross-fades inside one persistent frame. Position, width,
// and height retarget together from the frame's current geometry, so moving
// between distant triggers still feels like one continuous popup.
//
// The host surface keeps a stable screen-sized footprint. Only the inner
// frame changes geometry, and the transparent remainder is excluded from
// input with `mask`, so it neither counts as hover nor blocks clicks below.
PanelWindow {
    id: root

    // "weather", "calendar", "clock", "media", "monitor", "system",
    // "bluetooth", "power", "reminder", "notes", "feeds", "flashcards", "notification",
    // "pass", or "" to close.
    property string target: ""
    property bool fullscreenActive: false
    property bool bottomDocked: false

    // Last non-empty target, so the card keeps showing while fading out.
    // Start empty: a default here would render that card at full opacity
    // behind the opening frame and flash it before the real card fades in.
    property string shown: ""
    // Remember the previous card for the duration of a retarget. A transition
    // entering or leaving media uses one shared edge timing on every axis.
    property string previousShown: ""
    readonly property bool mediaEdgeTransition: shown === "media"
        || previousShown === "media" || target === "media"
    // Media's page transition (MediaCard) is timed to this same duration and
    // curve (fast start, long soft settle), so blur and resize stay in sync.
    readonly property int edgeDuration: mediaEdgeTransition ? 340 : 320
    readonly property int edgeEasing: mediaEdgeTransition ? Easing.BezierSpline : Easing.OutCubic
    readonly property var edgeCurve: [0.2, 0, 0, 1, 1, 1]

    readonly property bool open: target !== ""

    // When a library item starts playing, the media card can become much
    // shorter. Keep the old hover hit-area until the pointer physically moves;
    // otherwise a geometry-only hover exit would dismiss the player under a
    // stationary cursor.
    property bool mediaResizeHold: false
    property real mediaResizeHoldHeight: 0
    property point mediaResizePointerPosition: Qt.point(-1, -1)

    function releaseMediaResizeHold() {
        if (mediaResizeHold)
            mediaResizeHold = false
    }

    onShownChanged: {
        if (shown !== "media")
            mediaResizeHold = false
    }

    onFullscreenActiveChanged: {
        if (fullscreenActive && !isPinned(shown))
            target = pinned
    }
    // The pointer is on the card.
    readonly property bool hovered: hover.hovered
    // A native file dialog (Scheduler backup, VPN config) is open. It is an
    // ordinary window, and those are always drawn under overlay surfaces, so
    // the popup steps down a layer and lets go of the keyboard until it is
    // closed again. The popup itself stays open (see holdOpen).
    readonly property bool dialogOpen: SchedulerData.picking || PassData.picking || vpnCard.browsing || flashcardsCard.browsing

    // A card is being typed into, or a file dialog is open: keep the popup
    // open even if the pointer has left it.
    readonly property bool holdOpen: open && (shown === "reminder" && reminderCard.typing
        || dialogOpen
        || shown === "network" && networkCard.typing
        || shown === "scheduler" && schedulerCard.typing
        || shown === "vpn" && vpnCard.typing
        || shown === "pass" && passCard.typing
        || shown === "notes" && notesCard.typing
        || shown === "feeds" && feedsCard.typing
        || shown === "flashcards" && flashcardsCard.typing)
    // Bluetooth's device context menu is a separate native PopupWindow, so
    // hovering it does not count as hovering this window. Keep the shared
    // popup alive for as long as that menu is open.
    readonly property bool bluetoothMenuOpen:
        shown === "bluetooth" && bluetoothCard.contextDevice !== null
    // Right-clicking an icon pins its card (right-click again to let go).
    // A small pin indicates which card is pinned. The scheduler fills its
    // icon with the accent colour instead of wearing a separate pin.
    // A pinned card stays open when the pointer leaves, and comes back after
    // a visit to another icon. Only one card fits the shared surface, so
    // pinning another lets go of the first. The player's pin is the saved one;
    // every other pin lasts until the shell restarts.
    property string pinnedOther: ""
    readonly property string pinned: MediaData.popupPinned ? "media" : pinnedOther

    function isPinned(name) {
        return name !== "" && pinned === name
    }

    function unpinAll() {
        pinnedOther = ""
        if (MediaData.popupPinned)
            MediaData.togglePopupPinned()
    }

    function togglePin(name) {
        if (name === "")
            return
        const was = isPinned(name)
        unpinAll()
        if (was)
            return
        if (name === "media")
            MediaData.togglePopupPinned()
        else
            pinnedOther = name
    }

    // A right-click on a trigger: pin its card (or let go if it is the pinned
    // one), and show it right away.
    function pinClick(name) {
        togglePin(name)
        if (isPinned(name))
            target = name
    }

    // A left-click on a trigger: show its card and leave the pin as it is.
    function openClick(name) {
        target = name
    }

    // Close the card for good: Escape, Cancel, the close buttons.
    function dismiss() {
        if (isPinned(shown))
            unpinAll()
        target = ""
    }

    // Pinning the player (from the bar) replaces any other pin.
    Connections {
        target: MediaData
        function onPopupPinnedChanged() {
            if (MediaData.popupPinned) {
                root.pinnedOther = ""
                root.mediaResizeHold = false
            }
        }
        function onLocalItemChanged() {
            if (root.open && root.shown === "media" && !root.isPinned("media")
                    && hover.hovered) {
                root.mediaResizeHoldHeight = frame.height
                root.mediaResizePointerPosition = hover.point.position
                root.mediaResizeHold = true
            }
        }
    }

    readonly property int cardWidth: 448
    readonly property int networkWidth: 400
    readonly property int vpnWidth: 400
    readonly property int monitorWidth: 340
    readonly property int systemWidth: 360
    readonly property int bluetoothWidth: 340
    readonly property int powerWidth: 392
    readonly property int utilityWidth: 340
    readonly property int schedulerWidth: 424
    readonly property int notesWidth: 380
    readonly property int feedsWidth: 400
    readonly property int flashcardsWidth: 680
    readonly property int passWidth: 380

    // Every popup has its own horizontal anchor, expressed as an X coordinate
    // in the screen-sized host window. Anchors are supplied by Bar.qml from
    // the actual center of each trigger, including the individual clock and
    // fold-out tool hit targets.
    property real weatherAnchorX: 0
    property real calendarAnchorX: 0
    property real clockAnchorX: 0
    property real mediaAnchorX: 0
    property real reminderAnchorX: 0
    property real notesAnchorX: 0
    property real feedsAnchorX: 0
    property real flashcardsAnchorX: 0
    property real notificationAnchorX: 0
    property real monitorAnchorX: 0
    property real systemAnchorX: 0
    property real bluetoothAnchorX: 0
    property real powerAnchorX: 0
    property real networkAnchorX: 0
    property real vpnAnchorX: 0
    property real schedulerAnchorX: 0
    property real passAnchorX: 0

    readonly property int frameWidth: widthOf(shown)

    function widthOf(name) {
        return name === "network" ? networkWidth
            : name === "vpn" ? vpnWidth
            : name === "monitor" ? monitorWidth
            : name === "system" ? systemWidth
            : name === "bluetooth" ? bluetoothWidth
            : name === "power" ? powerWidth
            : name === "scheduler" ? schedulerWidth
            : name === "notes" ? notesWidth
            : name === "feeds" ? feedsWidth
            : name === "flashcards" ? flashcardsWidth
            : name === "pass" ? passWidth
            : name === "reminder" || name === "notification" ? utilityWidth
            : cardWidth
    }

    function anchorXOf(name) {
        return name === "network" ? networkAnchorX
            : name === "vpn" ? vpnAnchorX
            : name === "weather" ? weatherAnchorX
            : name === "calendar" ? calendarAnchorX
            : name === "clock" ? clockAnchorX
            : name === "media" ? mediaAnchorX
            : name === "reminder" ? reminderAnchorX
            : name === "notes" ? notesAnchorX
            : name === "feeds" ? feedsAnchorX
            : name === "flashcards" ? flashcardsAnchorX
            : name === "notification" ? notificationAnchorX
            : name === "monitor" ? monitorAnchorX
            : name === "system" ? systemAnchorX
            : name === "bluetooth" ? bluetoothAnchorX
            : name === "power" ? powerAnchorX
            : name === "scheduler" ? schedulerAnchorX
            : name === "pass" ? passAnchorX
            : weatherAnchorX
    }

    readonly property real safeScreenWidth: screen ? screen.width : 1920
    // The frame sits on a whole device pixel: a popup that starts on a half
    // pixel draws all of its text soft, however it is rendered.
    readonly property real dpr: Math.max(1, Screen.devicePixelRatio || 1)
    readonly property real frameX: Math.round(Math.max(12, Math.min(
        anchorXOf(shown) - frameWidth / 2,
        Math.max(12, safeScreenWidth - frameWidth - 12))) * dpr) / dpr

    readonly property real frameHeight: Math.ceil(
        shown === "network" ? networkCard.implicitHeight
        : shown === "vpn" ? vpnCard.implicitHeight
        : shown === "calendar" ? calendar.implicitHeight
        : shown === "clock" ? worldClock.implicitHeight
        : shown === "media" ? media.implicitHeight
        : shown === "monitor" ? monitorCard.implicitHeight
        : shown === "system" ? systemCard.implicitHeight
        : shown === "bluetooth" ? bluetoothCard.implicitHeight
        : shown === "power" ? powerCard.implicitHeight
        : shown === "reminder" ? reminderCard.implicitHeight
        : shown === "notes" ? notesCard.implicitHeight
        : shown === "feeds" ? feedsCard.implicitHeight
        : shown === "flashcards" ? flashcardsCard.implicitHeight
        : shown === "notification" ? notificationCard.implicitHeight
        : shown === "scheduler" ? schedulerCard.implicitHeight
        : shown === "pass" ? passCard.implicitHeight
        : weather.implicitHeight)

    // A single shared frame handles every transition. Updating `shown`
    // retargets its position, width, and height from their current values;
    // no popup group or directional entrance is involved.
    onTargetChanged: {
        previousShown = shown
        if (target === "") {
            mediaResizeHold = false
            return
        }
        present(target)
    }

    // Swap the content inside the persistent popup surface. The shared frame
    // itself performs all movement and resizing; cards never slide separately.
    function present(name) {
        // Opening the calendar always starts on the current month, and the
        // world clock on its list of cities.
        if (name === "network")
            networkCard.reset()
        else if (name === "vpn")
            vpnCard.reset()
        else if (name === "calendar")
            calendar.resetMonth()
        // The world clock resets through activeChanged. Its active state is
        // held through the popup fade-out, so a quick re-entry during that
        // fade keeps the preview until the popup has fully closed.
        else if (name === "weather")
            weather.reset()
        else if (name === "media")
            media.reset()
        else if (name === "monitor")
            monitorCard.reset()
        else if (name === "system")
            systemCard.reset()
        else if (name === "bluetooth")
            bluetoothCard.reset()
        else if (name === "power")
            powerCard.reset()
        else if (name === "reminder")
            reminderCard.reset()
        else if (name === "notes")
            notesCard.reset()
        else if (name === "feeds")
            feedsCard.reset()
        else if (name === "flashcards")
            flashcardsCard.reset()
        else if (name === "notification")
            notificationCard.reset()
        else if (name === "scheduler")
            schedulerCard.resume()
        else if (name === "pass")
            passCard.reset()

        shown = name
    }

    // The host keeps a stable, screen-wide layer-surface size. Only the
    // masked popup frame moves and resizes, so every trigger can have a
    // separate location without remapping/repositioning the native surface.
    anchors.top: !bottomDocked
    anchors.bottom: bottomDocked
    anchors.left: true
    anchors.right: true
    margins.top: bottomDocked ? 0 : 6
    margins.bottom: bottomDocked ? 6 : 0
    margins.left: 0
    margins.right: 0
    exclusionMode: ExclusionMode.Normal

    implicitWidth: safeScreenWidth
    implicitHeight: Math.ceil(Math.max(weather.implicitHeight,
        calendar.implicitHeight, worldClock.implicitHeight,
        Math.max(media.implicitHeight, media.libraryHeight), monitorCard.windowHeight,
        systemCard.implicitHeight, bluetoothCard.windowHeight,
        powerCard.windowHeight, reminderCard.windowHeight, notesCard.implicitHeight,
        feedsCard.implicitHeight, flashcardsCard.implicitHeight,
        notificationCard.implicitHeight, networkCard.implicitHeight,
        schedulerCard.implicitHeight, vpnCard.implicitHeight,
        passCard.implicitHeight)) + 10

    color: "transparent"

    // Media card height that stays at the taller of the old and new page for
    // the duration of a resize. The animated viewport clips it, so the card
    // is never resized per frame. Released once the viewport has arrived.
    property real mediaPeak: 0
    property real lastMediaImplicit: 0
    function releaseMediaPeak() {
        if (mediaPeak > 0 && mediaViewport.height <= Math.ceil(media.implicitHeight) + 0.5)
            mediaPeak = 0
    }
    Connections {
        target: media
        function onImplicitHeightChanged() {
            const next = Math.ceil(media.implicitHeight)
            root.mediaPeak = Math.max(root.mediaPeak, root.lastMediaImplicit, next)
            root.lastMediaImplicit = next
            root.releaseMediaPeak()
        }
    }

    // Only the frame takes input; the rest of the window is click-through.
    mask: Region { item: frame }

    // Stay mapped until the fade-out has finished.
    // Overlay surfaces are otherwise above fullscreen clients on Hyprland.
    // Only the card that is explicitly pinned may remain visible there.
    visible: (open || frame.opacity > 0.01)
        && (!fullscreenActive || isPinned(shown))

    WlrLayershell.layer: dialogOpen ? WlrLayer.Bottom : WlrLayer.Overlay
    WlrLayershell.namespace: "quickshell-popup"

    // The city pickers (world clock, weather) have a search box, which needs
    // keyboard focus. On demand means the popup only takes it when clicked,
    // never on hover.
    // The reminder card needs it for its text boxes too, again only on click.
    // Dictation takes the keyboard while it is pointed at, so typing lands in
    // the answer box without a click first.
    WlrLayershell.keyboardFocus: open && !dialogOpen && shown === "flashcards"
            && hovered && flashcardsCard.wantsKeys ? WlrKeyboardFocus.Exclusive
        : open && !dialogOpen && (worldClock.editing >= 0 || weather.choosing || media.searching
        || powerCard.editing || shown === "reminder" || shown === "network"
        || shown === "scheduler" || shown === "vpn" || shown === "notes"
        || shown === "feeds" || shown === "flashcards" || shown === "pass")
        ? WlrKeyboardFocus.OnDemand
        : WlrKeyboardFocus.None

    SystemClock {
        id: dayClock
        precision: SystemClock.Minutes
    }

    // The visible popup: background, border and whichever card is showing.
    Item {
        id: frame

        // This is the single moving surface. Its destination geometry is
        // calculated from the new trigger, then x, width and height animate
        // together from the previous popup's exact geometry. In particular,
        // x targets the final width rather than a separately animated offset;
        // this keeps the frame's edge travel coherent while it resizes.
        width: root.frameWidth
        height: root.mediaResizeHold && root.shown === "media"
            ? root.mediaResizeHoldHeight : root.frameHeight
        x: root.frameX
        y: root.bottomDocked ? parent.height - height : 0
        clip: true

        // Retarget from the exact in-flight geometry when the pointer moves
        // between triggers. All dimensions use the same duration and easing.
        Behavior on x {
            enabled: root.open && frame.opacity > 0.02
            NumberAnimation { duration: root.edgeDuration; easing.type: root.edgeEasing; easing.bezierCurve: root.edgeCurve }
        }

        Behavior on width {
            enabled: root.open && frame.opacity > 0.02
            NumberAnimation { duration: root.edgeDuration; easing.type: root.edgeEasing; easing.bezierCurve: root.edgeCurve }
        }

        opacity: root.open ? 1 : 0

        Behavior on opacity {
            NumberAnimation { duration: 240; easing.type: Easing.OutCubic }
        }

        // Height changes with the same timing as X and width, including
        // transitions between the center, left, and right-side triggers.
        Behavior on height {
            enabled: root.open && frame.opacity > 0.02
                && !(root.shown === "monitor" && monitorCard.animating)
            NumberAnimation {
                duration: root.edgeDuration
                easing.type: root.edgeEasing
                easing.bezierCurve: root.edgeCurve
            }
        }

        HoverHandler {
            id: hover

            onPointChanged: {
                if (!root.mediaResizeHold)
                    return
                const current = point.position
                const previous = root.mediaResizePointerPosition
                if (Math.abs(current.x - previous.x) > 0.5
                        || Math.abs(current.y - previous.y) > 0.5)
                    root.releaseMediaResizeHold()
            }

            // Leaving the held input area is also an actual pointer movement.
            onHoveredChanged: {
                if (!hovered && root.mediaResizeHold)
                    root.releaseMediaResizeHold()
            }
        }

        Rectangle {
            id: frameSurface
            z: -1
            anchors { left: parent.left; right: parent.right; top: parent.top }
            // During an unpinned library-to-player transition, the frame keeps
            // its old input bounds but the visible surface follows the new
            // compact card height. The first real pointer movement releases
            // the temporary hit-area hold.
            height: root.frameHeight
            radius: 18
            color: Theme.bg

            Behavior on height {
                NumberAnimation { duration: root.edgeDuration
                    easing.type: root.edgeEasing
                    easing.bezierCurve: root.edgeCurve }
            }
        }

        WeatherCard {
            id: weather
            z: root.shown === "weather" ? 2 : 0
            width: parent.width

            // The frame draws the background and border.
            color: "transparent"
            border.width: 0

            active: root.open && root.shown === "weather"
            opacity: root.shown === "weather" ? 1 : 0
            visible: opacity > 0.01

            Behavior on opacity {
                NumberAnimation { duration: 220; easing.type: Easing.InOutQuad }
            }
        }

        CalendarCard {
            id: calendar
            z: root.shown === "calendar" ? 2 : 0
            width: parent.width
            today: dayClock.date

            color: "transparent"
            border.width: 0

            active: root.open && root.shown === "calendar"
            opacity: root.shown === "calendar" ? 1 : 0
            visible: opacity > 0.01

            Behavior on opacity {
                NumberAnimation { duration: 220; easing.type: Easing.InOutQuad }
            }
        }

        WorldClockCard {
            id: worldClock
            z: root.shown === "clock" ? 2 : 0
            width: parent.width
            today: dayClock.date
            color: "transparent"
            border.width: 0

            // Keep the clock active until the shared popup has finished
            // fading out. This defers preview reset until it is no longer
            // visible, and preserves it if the pointer re-enters mid-fade.
            active: root.shown === "clock" && (root.open || frame.opacity > 0.01)
            opacity: root.shown === "clock" ? 1 : 0
            visible: opacity > 0.01

            Behavior on opacity {
                NumberAnimation { duration: 220; easing.type: Easing.InOutQuad }
            }
        }

        // Keep the media card at its natural width inside a separate moving
        // viewport. If MediaCard itself followed frame.width, its rows and
        // controls would reflow while the edge travelled. A fixed-size canvas
        // means the viewport alone reveals/cuts content from both horizontal
        // edges, just as MediaCard's own clip does vertically.
        Item {
            id: mediaViewport
            z: root.shown === "media" ? 2 : 0
            width: parent.width
            height: frameSurface.height
            clip: true
            onHeightChanged: root.releaseMediaPeak()

            MediaCard {
                id: media
                width: root.cardWidth
                // Stable height: it changes in steps, never per animation
                // frame, so the blur layer texture is not reallocated and
                // content never reflows while the viewport moves its edge.
                height: Math.max(Math.ceil(implicitHeight), root.mediaPeak)
                x: (mediaViewport.width - width) / 2
                clip: true
                screenName: root.screen ? root.screen.name : ""

                color: "transparent"
                border.width: 0

                active: root.open && root.shown === "media"
                opacity: root.shown === "media" ? 1 : 0
                visible: opacity > 0.01

                Behavior on opacity {
                    NumberAnimation { duration: 220; easing.type: Easing.InOutQuad }
                }
            }
        }

        MonitorCard {
            id: monitorCard
            z: root.shown === "monitor" ? 2 : 0
            width: root.monitorWidth
            screenName: root.screen ? root.screen.name : ""

            color: "transparent"
            border.width: 0

            active: root.open && root.shown === "monitor"
            opacity: root.shown === "monitor" ? 1 : 0
            visible: opacity > 0.01

            Behavior on opacity {
                NumberAnimation { duration: 220; easing.type: Easing.InOutQuad }
            }
        }

        SystemCard {
            id: systemCard
            z: root.shown === "system" ? 2 : 0
            width: root.systemWidth

            color: "transparent"
            border.width: 0

            active: root.open && root.shown === "system"
            opacity: root.shown === "system" ? 1 : 0
            visible: opacity > 0.01

            Behavior on opacity {
                NumberAnimation { duration: 220; easing.type: Easing.InOutQuad }
            }
        }

        BluetoothCard {
            id: bluetoothCard
            z: root.shown === "bluetooth" ? 2 : 0
            width: root.bluetoothWidth

            color: "transparent"
            border.width: 0

            active: root.open && root.shown === "bluetooth"
            opacity: root.shown === "bluetooth" ? 1 : 0
            visible: opacity > 0.01

            Behavior on opacity {
                NumberAnimation { duration: 220; easing.type: Easing.InOutQuad }
            }
        }

        PowerCard {
            id: powerCard
            z: root.shown === "power" ? 2 : 0
            width: root.powerWidth

            color: "transparent"
            border.width: 0

            active: root.open && root.shown === "power"
            opacity: root.shown === "power" ? 1 : 0
            visible: opacity > 0.01

            Behavior on opacity {
                NumberAnimation { duration: 220; easing.type: Easing.InOutQuad }
            }
        }

        ReminderCard {
            id: reminderCard
            z: root.shown === "reminder" ? 2 : 0
            width: parent.width

            color: "transparent"
            border.width: 0

            active: root.open && root.shown === "reminder"
            opacity: root.shown === "reminder" ? 1 : 0
            visible: opacity > 0.01

            Behavior on opacity {
                NumberAnimation { duration: 220; easing.type: Easing.InOutQuad }
            }

            // Escape, Cancel, the close button and adding a reminder.
            onCloseRequested: root.dismiss()
        }

        NotesCard {
            id: notesCard
            z: root.shown === "notes" ? 2 : 0
            width: root.notesWidth
            height: implicitHeight

            color: "transparent"
            border.width: 0

            active: root.open && root.shown === "notes"
            opacity: root.shown === "notes" ? 1 : 0
            visible: opacity > 0.01

            Behavior on opacity {
                NumberAnimation { duration: 220; easing.type: Easing.InOutQuad }
            }

            onCloseRequested: root.dismiss()
        }

        FeedCard {
            id: feedsCard
            z: root.shown === "feeds" ? 2 : 0
            width: root.feedsWidth
            screenName: root.screen ? root.screen.name : ""

            color: "transparent"
            border.width: 0

            active: root.open && root.shown === "feeds"
            opacity: root.shown === "feeds" ? 1 : 0
            visible: opacity > 0.01

            Behavior on opacity {
                NumberAnimation { duration: 220; easing.type: Easing.InOutQuad }
            }

            onCloseRequested: root.dismiss()
        }

        LanguageCard {
            id: flashcardsCard
            maxHeight: root.screen ? root.screen.height - 70 : 660
            hovered: root.hovered
            z: root.shown === "flashcards" ? 2 : 0
            width: root.flashcardsWidth
            height: implicitHeight

            color: "transparent"
            border.width: 0

            active: root.open && root.shown === "flashcards"
            opacity: root.shown === "flashcards" ? 1 : 0
            visible: opacity > 0.01

            Behavior on opacity {
                NumberAnimation { duration: 220; easing.type: Easing.InOutQuad }
            }

            onCloseRequested: root.dismiss()
        }

        NotificationCard {
            id: notificationCard
            z: root.shown === "notification" ? 2 : 0
            width: parent.width

            color: "transparent"
            border.width: 0

            active: root.open && root.shown === "notification"
            opacity: root.shown === "notification" ? 1 : 0
            visible: opacity > 0.01

            Behavior on opacity {
                NumberAnimation { duration: 220; easing.type: Easing.InOutQuad }
            }
        }

        NetworkCard {
            id: networkCard
            z: root.shown === "network" ? 2 : 0
            width: root.networkWidth
            height: implicitHeight
            color: "transparent"

            active: root.open && root.shown === "network"
            opacity: root.shown === "network" ? 1 : 0
            visible: opacity > 0.01

            Behavior on opacity {
                NumberAnimation { duration: 220; easing.type: Easing.InOutQuad }
            }

            onCloseRequested: root.dismiss()
        }

        SchedulerCard {
            id: schedulerCard
            z: root.shown === "scheduler" ? 2 : 0
            width: root.schedulerWidth
            height: implicitHeight

            active: root.open && root.shown === "scheduler"
            opacity: root.shown === "scheduler" ? 1 : 0
            visible: opacity > 0.01

            Behavior on opacity {
                NumberAnimation { duration: 220; easing.type: Easing.InOutQuad }
            }

            onCloseRequested: root.dismiss()
        }

        VpnCard {
            id: vpnCard
            z: root.shown === "vpn" ? 2 : 0
            width: root.vpnWidth
            height: implicitHeight
            color: "transparent"

            active: root.open && root.shown === "vpn"
            opacity: root.shown === "vpn" ? 1 : 0
            visible: opacity > 0.01

            Behavior on opacity {
                NumberAnimation { duration: 220; easing.type: Easing.InOutQuad }
            }

            onCloseRequested: root.dismiss()
        }

        PassCard {
            id: passCard
            z: root.shown === "pass" ? 2 : 0
            width: root.passWidth
            height: implicitHeight
            color: "transparent"

            active: root.open && root.shown === "pass"
            opacity: root.shown === "pass" ? 1 : 0
            visible: opacity > 0.01

            Behavior on opacity {
                NumberAnimation { duration: 220; easing.type: Easing.InOutQuad }
            }

            onCloseRequested: root.dismiss()
        }

        // Border on top, so content never covers it.
        // It follows the visible surface height, not the frame's input height,
        // so after a library item starts playing the border shrinks with the
        // card while the frame keeps its hit area until the pointer moves.
        Rectangle {
            z: 3
            anchors { left: parent.left; right: parent.right; top: parent.top }
            height: frameSurface.height
            radius: 18
            color: "transparent"
            border.width: 1
            border.color: Theme.border
        }
    }
}
