import QtQuick
import "../../common"

// The power menu and power saving settings.
//
// Actions tab: a symmetrical grid of six equal tiles in two labelled rows,
//   PAUSE        Lock · Sleep · Hibernate
//   END SESSION  Log out · Restart · Shut down
// Tiles are quiet at rest (flat surface, tinted icon). Everything except Lock
// and Sleep asks for a second tap: the tile arms, a line drains toward its
// centre for three seconds, and the second tap inside that time runs it.
//
// Management tab: the idle rules (lock screen, monitors off, sleep, shut down).
//
// Motion is deliberately restrained and consistent: one ease-out curve for
// everything that arrives, short ease-out transitions for hover and press,
// and a small stagger so the grid is revealed row by row, left to right.
Rectangle {
    id: card

    property bool active: false
    property string tab: "actions"

    readonly property var actions: PowerData.actions
    // True while a duration box is being typed into; the popup window then
    // takes keyboard focus.
    readonly property bool editing: lockPicker.wantsKeys
        || displayPicker.wantsKeys || suspendIdlePicker.wantsKeys
        || poweroffPicker.wantsKeys

    implicitWidth: 392
    implicitHeight: body.implicitHeight + 36
    // The popup window keeps the taller tab's height, so switching tabs only
    // animates the frame and never resizes the layer surface.
    readonly property real windowHeight: implicitHeight + Math.max(0,
        Math.max(actionsPane.implicitHeight, managementPane.implicitHeight)
        - (tab === "management" ? managementPane.implicitHeight
            : actionsPane.implicitHeight))
    radius: 18
    color: Theme.bg
    border.width: 1
    border.color: Theme.border

    // ---- motion ----
    // `intro` runs when the card opens (header, tabs). `enter` runs when the
    // card opens and when the tab changes (tiles, rows). Each element reads
    // its own slice through stageOf(), which is what staggers them.
    property real intro: 1
    property real enter: 1

    // Quartic ease-out: fast start, long soft landing.
    function ease(t) {
        return 1 - Math.pow(1 - Math.max(0, Math.min(1, t)), 4)
    }

    function introStage(index) {
        return ease(intro * 1.5 - index * 0.2)
    }

    function stageOf(index) {
        return ease(enter * 1.5 - index * 0.09)
    }

    function replay() {
        enter = 0
        enterAnim.restart()
    }

    NumberAnimation { id: introAnim; target: card; property: "intro"; from: 0; to: 1; duration: 1260 }
    NumberAnimation { id: enterAnim; target: card; property: "enter"; from: 0; to: 1; duration: 1710 }

    onTabChanged: replay()

    function reset() {
        tab = "actions"
        hintShown = false
        lockPicker.reset()
        displayPicker.reset()
        suspendIdlePicker.reset()
        poweroffPicker.reset()
        PowerData.error = ""
    }

    onActiveChanged: {
        PowerData.active = active
        if (active) {
            PowerData.refresh()
            intro = 0
            introAnim.restart()
            replay()
        }
    }

    // ---- small pieces ----

    // A small caption above a block.
    component Caption: Text {
        leftPadding: 4
        color: Theme.textMuted
        font.family: Theme.font
        font.pixelSize: 10 * Theme.fontScale
        font.weight: Font.DemiBold
        font.letterSpacing: 0.9
    }

    // A titled block of settings on one rounded surface.
    component Group: Column {
        id: group

        property string title: ""
        default property alias rows: rowsColumn.data

        width: parent.width
        spacing: 8

        Caption { text: group.title }

        Rectangle {
            width: parent.width
            height: rowsColumn.implicitHeight
            radius: 16
            color: Theme.surface
            border.width: 1
            border.color: Theme.border

            Column {
                id: rowsColumn
                width: parent.width
            }
        }
    }

    // One setting: icon and name on the left, its controls on the right. Put
    // the controls inside; they are placed at the right edge by the row, and
    // the name always stops short of them (and is elided if it ever must),
    // so the two can never overlap. Rows rise in one after the other (`order`).
    component SettingRow: Item {
        id: row

        property string icon: ""
        property string label: ""
        property color tint: Theme.accent
        property bool last: false
        property int order: 0
        default property alias controls: controlsHolder.data
        readonly property real stage: card.stageOf(order)

        width: parent.width
        height: 54
        opacity: stage
        transform: Translate { y: (1 - row.stage) * 8 }

        Rectangle {
            id: rowDisc

            anchors { left: parent.left; leftMargin: 10; verticalCenter: parent.verticalCenter }
            width: 28
            height: 28
            radius: 9
            color: Qt.rgba(row.tint.r, row.tint.g, row.tint.b, 0.14)

            Icon {
                anchors.centerIn: parent
                name: row.icon
                size: 14
                strokeWidth: 2
                color: row.tint
            }
        }

        Item {
            id: controlsHolder

            anchors { right: parent.right; rightMargin: 9; verticalCenter: parent.verticalCenter }
            width: childrenRect.width
            height: childrenRect.height
        }

        Text {
            anchors {
                left: rowDisc.right
                leftMargin: 9
                right: controlsHolder.left
                rightMargin: 10
                verticalCenter: parent.verticalCenter
            }
            text: row.label
            color: Theme.text
            font.family: Theme.font
            font.pixelSize: 12 * Theme.fontScale
            font.weight: Font.Medium
            elide: Text.ElideRight
        }

        Rectangle {
            visible: !row.last
            anchors { left: parent.left; right: parent.right; bottom: parent.bottom
                      leftMargin: 47; rightMargin: 12 }
            height: 1
            color: Theme.border
        }
    }

    // A small stat at the edge of the header: an icon (or none) and a value.
    component StatPill: Rectangle {
        id: pill

        property string icon: ""
        property string text: ""
        property color tone: Theme.textMuted
        // Neutral pills use the normal text colour; a status tone replaces it.
        property bool neutral: true
        default property alias extra: extraRow.data

        height: 26
        width: pillRow.implicitWidth + 20
        radius: 13
        color: Qt.rgba(tone.r, tone.g, tone.b, 0.1)
        border.width: 1
        border.color: Qt.rgba(tone.r, tone.g, tone.b, 0.22)

        Row {
            id: pillRow

            anchors.centerIn: parent
            spacing: 6

            Icon {
                visible: pill.icon !== ""
                anchors.verticalCenter: parent.verticalCenter
                name: pill.icon === "" ? "clock" : pill.icon
                size: 11
                strokeWidth: 2.2
                color: pill.tone
            }

            Row {
                id: extraRow
                visible: children.length > 0
                anchors.verticalCenter: parent.verticalCenter
            }

            Text {
                anchors.verticalCenter: parent.verticalCenter
                text: pill.text
                color: pill.neutral ? Theme.text : pill.tone
                font.family: Theme.font
                font.pixelSize: 11 * Theme.fontScale
                font.weight: Font.Medium
            }
        }
    }

    // One action tile: an icon over a name, centred, with no outline. Hover
    // washes the tile with its tint and plays that icon's own animation
    // (lock wobbles, moon rocks, snowflake turns, restart spins, log out
    // nudges, power pulses); press shrinks the tile slightly. A tile that
    // needs confirming arms on the first tap: the name changes to "Confirm"
    // and a line drains toward the centre for three seconds. A second tap
    // inside that time runs it.
    component ActionTile: Item {
        id: tile

        property string icon: ""
        property string label: ""
        property color tint: Theme.accent
        property bool needsConfirm: false
        property bool armed: false
        // Set once the second tap has run the action. The tile keeps showing
        // "Confirm" (nothing else changes) until the card is closed or a few
        // seconds pass, so the name never flashes back mid-action.
        property bool fired: false
        // Set by the card: false once the card has been closed.
        property bool cardActive: true
        // A tile that cannot run stays visible but dimmed; hovering it asks
        // the card to slide the reason into the footer.
        property bool available: true
        property real remain: 0
        // Entrance progress (0..1), set by the card.
        property real stage: 1
        // 0 = name, 1 = "Confirm"; animated.
        property real swap: (armed || fired) ? 1 : 0
        // Icon motion: offsets, turn and size, driven by the animations below.
        property real dx: 0
        property real dy: 0
        property real rot: 0
        property real sc: 1
        // Extra size for the pop when the tile arms.
        property real popScale: 1
        readonly property bool hovered: mouse.containsMouse
        readonly property bool lit: hovered && available

        signal activated()

        implicitHeight: 86
        opacity: stage
        scale: 0.95 + 0.05 * stage
        transform: Translate { y: (1 - tile.stage) * 12 }

        Behavior on swap { NumberAnimation { duration: 400; easing.type: Easing.OutQuart } }

        Rectangle {
            id: face

            anchors.fill: parent
            radius: 16
            antialiasing: true
            opacity: tile.available ? 1 : 0.38
            scale: (mouse.pressed && tile.available) ? 0.965 : 1
            color: tile.lit ? Theme.surfaceHover : Theme.surface
            border.width: 0

            Behavior on opacity { NumberAnimation { duration: 320; easing.type: Easing.InOutSine } }
            Behavior on scale { NumberAnimation { duration: 290; easing.type: Easing.OutQuart } }
            Behavior on color { ColorAnimation { duration: 360; easing.type: Easing.OutQuart } }

            // Tint wash: fades in on hover and stays while armed.
            Rectangle {
                anchors.fill: parent
                radius: parent.radius
                color: Qt.rgba(tile.tint.r, tile.tint.g, tile.tint.b, 1)
                opacity: (tile.armed || tile.fired) ? 0.18 : tile.lit ? 0.11 : 0

                Behavior on opacity { NumberAnimation { duration: 400; easing.type: Easing.OutQuart } }
            }

            Icon {
                id: glyph

                x: (parent.width - width) / 2 + tile.dx
                y: 18 + tile.dy
                name: tile.icon
                size: 24
                strokeWidth: 2
                color: tile.tint
                rotation: tile.rot
                scale: tile.sc * tile.popScale
                // The lock swings from its base; everything else from its centre.
                transformOrigin: tile.icon === "lock" ? Item.Bottom : Item.Center
            }

            // Name and "Confirm" trade places with a short slide.
            Item {
                id: labels

                anchors { left: parent.left; right: parent.right; leftMargin: 6; rightMargin: 6 }
                y: 56
                height: 16

                Text {
                    width: parent.width
                    text: tile.label
                    color: Theme.text
                    font.family: Theme.font
                    font.pixelSize: 12 * Theme.fontScale
                    font.weight: Font.DemiBold
                    horizontalAlignment: Text.AlignHCenter
                    elide: Text.ElideRight
                    opacity: 1 - tile.swap
                    y: -7 * tile.swap
                }

                Text {
                    width: parent.width
                    text: "Confirm"
                    color: tile.tint
                    font.family: Theme.font
                    font.pixelSize: 12 * Theme.fontScale
                    font.weight: Font.DemiBold
                    horizontalAlignment: Text.AlignHCenter
                    opacity: tile.swap
                    y: 7 * (1 - tile.swap)
                }
            }

            // The time left to confirm: a line that drains toward the middle.
            Rectangle {
                anchors.horizontalCenter: parent.horizontalCenter
                y: parent.height - 9
                height: 2.5
                radius: 1.25
                width: (parent.width - 36) * tile.remain
                color: tile.tint
                opacity: tile.armed ? 1 : 0

                Behavior on opacity { NumberAnimation { duration: 290; easing.type: Easing.InOutSine } }
            }
        }

        // A small pop of the icon the moment the tile arms.
        SequentialAnimation {
            id: pop

            NumberAnimation { target: tile; property: "popScale"; to: 1.22; duration: 200; easing.type: Easing.OutQuart }
            NumberAnimation { target: tile; property: "popScale"; to: 1; duration: 470; easing.type: Easing.InOutSine }
        }

        // ---- one animation per icon, played while the pointer is on the tile ----

        // Lock: a quick wobble, once, that settles.
        SequentialAnimation {
            id: lockAnim

            NumberAnimation { target: tile; property: "rot"; to: -9; duration: 200; easing.type: Easing.OutQuart }
            NumberAnimation { target: tile; property: "rot"; to: 7; duration: 270; easing.type: Easing.InOutSine }
            NumberAnimation { target: tile; property: "rot"; to: -4; duration: 230; easing.type: Easing.InOutSine }
            NumberAnimation { target: tile; property: "rot"; to: 2; duration: 200; easing.type: Easing.InOutSine }
            NumberAnimation { target: tile; property: "rot"; to: 0; duration: 250; easing.type: Easing.OutQuart }
        }

        // Sleep: the moon rocks gently and drifts, for as long as it is hovered.
        SequentialAnimation {
            id: moonAnim

            running: tile.lit && tile.icon === "moon"
            loops: Animation.Infinite
            alwaysRunToEnd: true

            ParallelAnimation {
                NumberAnimation { target: tile; property: "rot"; to: -12; duration: 940; easing.type: Easing.InOutSine }
                NumberAnimation { target: tile; property: "dy"; to: -2; duration: 940; easing.type: Easing.InOutSine }
            }
            ParallelAnimation {
                NumberAnimation { target: tile; property: "rot"; to: 12; duration: 1870; easing.type: Easing.InOutSine }
                NumberAnimation { target: tile; property: "dy"; to: 1; duration: 1870; easing.type: Easing.InOutSine }
            }
            ParallelAnimation {
                NumberAnimation { target: tile; property: "rot"; to: 0; duration: 940; easing.type: Easing.InOutSine }
                NumberAnimation { target: tile; property: "dy"; to: 0; duration: 940; easing.type: Easing.InOutSine }
            }
        }

        // Hibernate: the snowflake turns a sixth of the way round and back
        // (set in onLitChanged below; this makes the turn smooth).
        Behavior on rot {
            enabled: tile.icon === "hibernate"
            NumberAnimation { duration: 1260; easing.type: Easing.OutQuart }
        }

        // Restart: one full turn each time the pointer arrives.
        NumberAnimation {
            id: restartAnim

            target: tile
            property: "rot"
            from: 0
            to: 360
            duration: 1300
            easing.type: Easing.OutQuart
        }

        // Log out: the arrow pushes out through the door and comes back.
        SequentialAnimation {
            id: logoutAnim

            running: tile.lit && tile.icon === "logout"
            loops: Animation.Infinite
            alwaysRunToEnd: true

            NumberAnimation { target: tile; property: "dx"; to: 5; duration: 680; easing.type: Easing.OutQuart }
            NumberAnimation { target: tile; property: "dx"; to: 0; duration: 760; easing.type: Easing.InOutSine }
            PauseAnimation { duration: 400 }
        }

        // Shut down: a steady pulse.
        SequentialAnimation {
            id: powerAnim

            running: tile.lit && tile.icon === "power"
            loops: Animation.Infinite
            alwaysRunToEnd: true

            NumberAnimation { target: tile; property: "sc"; to: 1.16; duration: 860; easing.type: Easing.InOutSine }
            NumberAnimation { target: tile; property: "sc"; to: 1; duration: 1010; easing.type: Easing.InOutSine }
        }

        // The wobble and the spin start when the pointer arrives.
        onLitChanged: {
            if (icon === "hibernate") {
                rot = lit ? 60 : 0
                return
            }
            if (!lit)
                return
            if (icon === "lock")
                lockAnim.restart()
            else if (icon === "restart")
                restartAnim.restart()
        }

        NumberAnimation {
            id: armAnim

            target: tile
            property: "remain"
            from: 1
            to: 0
            duration: 3000
            easing.type: Easing.Linear
        }

        Timer {
            id: disarm
            interval: 3000
            onTriggered: tile.armed = false
        }

        // Releases the "Confirm" label after the action has been sent.
        Timer {
            id: unfire
            interval: 4000
            onTriggered: tile.fired = false
        }

        // Closing the card puts the tile back at once, without animation.
        onCardActiveChanged: {
            if (cardActive)
                return
            unfire.stop()
            disarm.stop()
            armAnim.stop()
            armed = false
            fired = false
        }

        MouseArea {
            id: mouse
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: tile.available ? Qt.PointingHandCursor : Qt.ForbiddenCursor
            onClicked: {
                if (!tile.available)
                    return
                if (tile.needsConfirm && !tile.armed) {
                    tile.armed = true
                    armAnim.restart()
                    disarm.restart()
                    pop.restart()
                    return
                }
                tile.armed = false
                armAnim.stop()
                disarm.stop()
                if (tile.needsConfirm) {
                    tile.fired = true
                    unfire.restart()
                }
                tile.activated()
            }
        }
    }

    // ---- content ----

    // The six tiles, always in the same places so the layout never jumps. One
    // that is not available is dimmed and says why when hovered. `row` picks
    // the grid row, `order` the place in the entrance.
    readonly property var actionList: [
        { id: "lock", row: 0, order: 0, label: "Lock", icon: "lock",
          tint: "#0A84FF", ok: actions.lock,
          why: "No screen locker was found. Install hyprlock to enable Lock." },
        { id: "suspend", row: 0, order: 1, label: "Sleep", icon: "moon",
          tint: "#7D7AFF", ok: actions.suspend,
          why: "Sleep is not available on this system." },
        { id: "hibernate", row: 0, order: 2, label: "Hibernate", icon: "hibernate",
          tint: "#BF5AF2", ok: actions.hibernate, confirm: true,
          why: PowerData.hibernateHint !== ""
              ? PowerData.hibernateHint : "Hibernate is not available on this system." },
        { id: "logout", row: 1, order: 3, label: "Log out", icon: "logout",
          tint: "#FF9F0A", ok: actions.logout, confirm: true,
          why: "Ending the session is not available." },
        { id: "reboot", row: 1, order: 4, label: "Restart", icon: "restart",
          tint: "#FF9F0A", ok: actions.reboot, confirm: true,
          why: "Restart is not permitted on this system." },
        { id: "poweroff", row: 1, order: 5, label: "Shut down", icon: "power",
          tint: "#FF453A", ok: actions.poweroff, confirm: true,
          why: "Shut down is not permitted on this system." }
    ]

    // Footer text: the reason for a dimmed tile slides in while it is hovered.
    property string hintText: ""
    property bool hintShown: false

    Column {
        id: body
        anchors { left: parent.left; right: parent.right; top: parent.top; margins: 18 }
        spacing: 14

        // Header, symmetrical: uptime on the left, battery on the right, the
        // title and machine name centred between them. The side columns have
        // equal widths, so the title stays centred whatever is shown.
        Item {
            id: header

            width: parent.width
            height: 40
            opacity: card.introStage(0)
            transform: Translate { y: (1 - card.introStage(0)) * -6 }

            StatPill {
                anchors { left: parent.left; verticalCenter: parent.verticalCenter }
                visible: PowerData.uptimeLabel() !== ""
                icon: "clock"
                text: PowerData.uptimeLabel()
            }

            Column {
                anchors.centerIn: parent
                width: parent.width - 2 * 100
                spacing: 3

                Text {
                    width: parent.width
                    text: "Power"
                    color: Theme.text
                    font.family: Theme.font
                    font.pixelSize: 16 * Theme.fontScale
                    font.weight: Font.DemiBold
                    horizontalAlignment: Text.AlignHCenter
                }

                Text {
                    width: parent.width
                    text: PowerData.host || "This machine"
                    color: Theme.textMuted
                    font.family: Theme.font
                    font.pixelSize: 11 * Theme.fontScale
                    horizontalAlignment: Text.AlignHCenter
                    elide: Text.ElideRight
                }
            }

            // Battery: green while charging, yellow / red when it runs low.
            StatPill {
                id: batPill

                readonly property real percent: PowerData.battery ? PowerData.battery.percent : 0

                anchors { right: parent.right; verticalCenter: parent.verticalCenter }
                visible: PowerData.battery !== null
                text: Math.round(percent) + "%"
                neutral: !PowerData.battery
                    || (!PowerData.battery.charging && percent > 30)
                tone: !PowerData.battery ? Theme.textMuted
                    : PowerData.battery.charging ? "#30D158"
                    : percent <= 15 ? Theme.critical
                    : percent <= 30 ? Theme.warning
                    : Theme.textMuted

                Item {
                    width: 19
                    height: 10

                    Rectangle {
                        width: 17
                        height: 10
                        radius: 3
                        color: "transparent"
                        border.width: 1
                        border.color: batPill.neutral ? Theme.text : batPill.tone

                        Rectangle {
                            x: 2
                            y: 2
                            height: 6
                            radius: 1.5
                            width: Math.max(1, 11 * batPill.percent / 100)
                            color: batPill.neutral ? Theme.text : batPill.tone

                            Behavior on width { NumberAnimation { duration: 720; easing.type: Easing.OutQuart } }
                        }
                    }

                    Rectangle {
                        x: 17.5
                        y: 3
                        width: 1.5
                        height: 4
                        radius: 0.75
                        color: batPill.neutral ? Theme.text : batPill.tone
                    }
                }
            }
        }

        Segmented {
            width: parent.width
            slideDuration: 380
            opacity: card.introStage(1)
            transform: Translate { y: (1 - card.introStage(1)) * -6 }
            model: [
                { id: "actions", label: "Actions", icon: "power" },
                { id: "management", label: "Management", icon: "monitor" }
            ]
            current: card.tab
            onPicked: id => card.tab = id
        }

        // ---- Tab panes ----
        Item {
            id: paneArea

            width: parent.width
            implicitHeight: card.tab === "actions"
                ? actionsPane.implicitHeight : managementPane.implicitHeight

            // Both panes always stay laid out, so the taller tab's height is
            // known even while the other one is shown. That keeps the popup
            // window from resizing when the tab changes; the inactive pane
            // simply collapses to zero height.
            Column {
                id: actionsPane

                width: parent.width
                height: card.tab === "actions" ? implicitHeight : 0
                enabled: card.tab === "actions"
                opacity: card.tab === "actions" ? 1 : 0
                clip: true
                spacing: 8

                Behavior on opacity { NumberAnimation { duration: 320; easing.type: Easing.InOutSine } }

                Component {
                    id: tileDelegate

                    ActionTile {
                        required property var modelData

                        // Three equal columns.
                        width: (parent.width - 2 * parent.spacing) / 3
                        icon: modelData.icon
                        label: modelData.label
                        tint: modelData.tint
                        needsConfirm: modelData.confirm === true
                        cardActive: card.active
                        available: modelData.ok === true
                        stage: card.stageOf(modelData.order)
                        onActivated: PowerData.act(modelData.id)
                        onAvailableChanged: if (available && hovered) card.hintShown = false
                        onHoveredChanged: {
                            if (available)
                                return
                            if (hovered)
                                card.hintText = modelData.why
                            card.hintShown = hovered
                        }
                    }
                }

                Caption {
                    text: "PAUSE"
                    opacity: card.stageOf(0)
                }

                Row {
                    width: parent.width
                    spacing: 8

                    Repeater {
                        model: card.actionList.filter(a => a.row === 0)
                        delegate: tileDelegate
                    }
                }

                Item { width: 1; height: 4 }

                Caption {
                    text: "END SESSION"
                    opacity: card.stageOf(3)
                }

                Row {
                    width: parent.width
                    spacing: 8

                    Repeater {
                        model: card.actionList.filter(a => a.row === 1)
                        delegate: tileDelegate
                    }
                }

                Text {
                    visible: PowerData.error !== ""
                    width: parent.width
                    text: PowerData.error
                    color: Theme.holiday
                    font.family: Theme.font
                    font.pixelSize: 11 * Theme.fontScale
                    horizontalAlignment: Text.AlignHCenter
                    wrapMode: Text.WordWrap
                }

                // One fixed-height, centred footer, so the popup never
                // resizes. The usual note slides up and out while the reason
                // for a dimmed tile slides up from below.
                Item {
                    id: footer

                    width: parent.width
                    height: 34
                    clip: true
                    opacity: card.stageOf(6)

                    Text {
                        width: parent.width
                        height: parent.height
                        y: card.hintShown ? -height : 0
                        opacity: card.hintShown ? 0 : 1
                        text: "Tap twice to confirm. Lock and Sleep run right away."
                        color: Theme.textMuted
                        font.family: Theme.font
                        font.pixelSize: 10 * Theme.fontScale
                        horizontalAlignment: Text.AlignHCenter
                        verticalAlignment: Text.AlignVCenter

                        Behavior on y { NumberAnimation { duration: 470; easing.type: Easing.OutQuart } }
                        Behavior on opacity { NumberAnimation { duration: 320; easing.type: Easing.InOutSine } }
                    }

                    Text {
                        width: parent.width
                        height: parent.height
                        y: card.hintShown ? 0 : height
                        opacity: card.hintShown ? 1 : 0
                        text: card.hintText
                        color: Theme.text
                        font.family: Theme.font
                        font.pixelSize: 10 * Theme.fontScale
                        lineHeight: 1.2
                        horizontalAlignment: Text.AlignHCenter
                        verticalAlignment: Text.AlignVCenter
                        wrapMode: Text.WordWrap
                        maximumLineCount: 2
                        elide: Text.ElideRight

                        Behavior on y { NumberAnimation { duration: 470; easing.type: Easing.OutQuart } }
                        Behavior on opacity { NumberAnimation { duration: 320; easing.type: Easing.InOutSine } }
                    }
                }
            }

            // ---- Management ----
            Column {
                id: managementPane

                width: parent.width
                height: card.tab === "management" ? implicitHeight : 0
                enabled: card.tab === "management"
                opacity: card.tab === "management" ? 1 : 0
                clip: true
                spacing: 14

                Behavior on opacity { NumberAnimation { duration: 320; easing.type: Easing.InOutSine } }

                // Every rule is hypridle idle time: how long the computer sits
                // untouched before something happens.
                Group {
                    title: "AFTER BEING IDLE"

                    SettingRow {
                        icon: "lock"
                        label: "Lock screen"
                        tint: "#0A84FF"
                        order: 0

                        DurationPicker {
                            id: lockPicker
                            seconds: PowerData.idleSeconds("lock") || 0
                            defaultMinutes: 5
                            offLabel: "Never"
                            offSelected: PowerData.idleSeconds("lock") === 0
                            onApplied: value => PowerData.setIdle("lock", value)
                            onCleared: offSelected ? activate() : PowerData.setIdle("lock", 0)
                        }
                    }

                    SettingRow {
                        icon: "monitor"
                        label: "Monitors off"
                        tint: "#30B0C7"
                        order: 1

                        DurationPicker {
                            id: displayPicker
                            seconds: PowerData.idleSeconds("display") || 0
                            defaultMinutes: 10
                            offLabel: "Never"
                            offSelected: PowerData.idleSeconds("display") === 0
                            onApplied: value => PowerData.setIdle("display", value)
                            onCleared: offSelected ? activate() : PowerData.setIdle("display", 0)
                        }
                    }

                    SettingRow {
                        icon: "moon"
                        label: "Sleep"
                        tint: "#7D7AFF"
                        order: 2

                        DurationPicker {
                            id: suspendIdlePicker
                            seconds: PowerData.idleSeconds("suspend") || 0
                            defaultMinutes: 30
                            offLabel: "Never"
                            offSelected: PowerData.idleSeconds("suspend") === 0
                            onApplied: value => PowerData.setIdle("suspend", value)
                            onCleared: offSelected ? activate() : PowerData.setIdle("suspend", 0)
                        }
                    }

                    SettingRow {
                        icon: "power"
                        label: "Shut down"
                        tint: "#FF453A"
                        last: true
                        order: 3

                        DurationPicker {
                            id: poweroffPicker
                            seconds: PowerData.idleSeconds("poweroff") || 0
                            defaultMinutes: 120
                            offLabel: "Never"
                            offSelected: PowerData.idleSeconds("poweroff") === 0
                            onApplied: value => PowerData.setIdle("poweroff", value)
                            onCleared: offSelected ? activate() : PowerData.setIdle("poweroff", 0)
                        }
                    }
                }

                Text {
                    visible: PowerData.warning !== ""
                    width: parent.width
                    text: PowerData.warning
                    color: Theme.warning
                    font.family: Theme.font
                    font.pixelSize: 10 * Theme.fontScale
                    lineHeight: 1.25
                    wrapMode: Text.WordWrap
                }

                Text {
                    visible: PowerData.error !== ""
                    width: parent.width
                    text: PowerData.error
                    color: Theme.holiday
                    font.family: Theme.font
                    font.pixelSize: 11 * Theme.fontScale
                    wrapMode: Text.WordWrap
                }
            }
        }
    }
}
