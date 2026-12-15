import QtQuick
import QtQuick.Shapes
import ".."

// The power menu and power saving settings: log out, sleep, restart and
// shut down, plus the idle rules that lock the screen, turn the monitors off,
// sleep or shut the machine down on their own. Destructive actions ask for a second click.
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
        if (active)
            PowerData.refresh()
    }

    // ---- small pieces ----

    // A titled block of settings on one rounded surface.
    component Group: Column {
        id: group

        property string title: ""
        default property alias rows: rowsColumn.data

        width: parent.width
        spacing: 7

        Text {
            leftPadding: 4
            text: group.title
            color: Theme.textMuted
            font.family: Theme.font
            font.pixelSize: 10
            font.weight: Font.DemiBold
            font.letterSpacing: 0.8
        }

        Rectangle {
            width: parent.width
            height: rowsColumn.implicitHeight
            radius: 14
            color: Theme.surface
            border.width: 1
            border.color: Theme.border

            Column {
                id: rowsColumn
                width: parent.width
            }
        }
    }

    // One setting: a tinted icon disc and its name on the left, its controls on
    // the right. Put the controls inside and anchor them to the right edge.
    component SettingRow: Item {
        id: row

        property string icon: ""
        property string label: ""
        property color tint: Theme.accent
        property bool last: false

        width: parent.width
        height: 52

        Rectangle {
            id: rowDisc

            anchors { left: parent.left; leftMargin: 10; verticalCenter: parent.verticalCenter }
            width: 28
            height: 28
            radius: 9
            color: Qt.rgba(row.tint.r, row.tint.g, row.tint.b, 0.16)

            Icon {
                anchors.centerIn: parent
                name: row.icon
                size: 14
                strokeWidth: 2.1
                color: row.tint
            }
        }

        Text {
            anchors {
                left: rowDisc.right
                leftMargin: 10
                verticalCenter: parent.verticalCenter
            }
            text: row.label
            color: Theme.text
            font.family: Theme.font
            font.pixelSize: 12
        }

        Rectangle {
            visible: !row.last
            anchors { left: parent.left; right: parent.right; bottom: parent.bottom
                      leftMargin: 46; rightMargin: 12 }
            height: 1
            color: Theme.border
        }
    }

    // An action button. The icon sits on a tinted disc; the tint says how
    // serious the action is (blue / indigo instant, violet / amber ask first,
    // red ends everything). Actions that need confirming arm on the first
    // click: the disc fills in, a ring drains for three seconds, and the
    // second click inside that time runs it.
    component ActionTile: Rectangle {
        id: tile

        property string icon: ""
        property string label: ""
        property string sublabel: ""
        property color tint: Theme.accent
        // Wide: icon on the left, text on the right. Otherwise stacked.
        property bool wide: false
        property bool needsConfirm: false
        property bool armed: false
        // A tile that cannot run stays visible but dimmed; hovering it asks
        // the card to slide the reason into the footer.
        property bool available: true
        property real remain: 0
        readonly property bool hovered: mouse.containsMouse

        signal activated()

        implicitHeight: wide ? 60 : 84
        radius: 14
        antialiasing: true
        color: armed ? Qt.rgba(tint.r, tint.g, tint.b, 0.14)
            : (hovered && available) ? Theme.surfaceHover : Theme.surface
        border.width: 1
        border.color: armed ? Qt.rgba(tint.r, tint.g, tint.b, 0.6)
            : (hovered && available) ? Qt.rgba(tint.r, tint.g, tint.b, 0.35)
            : Theme.border

        opacity: available ? 1 : 0.4
        scale: (mouse.pressed && available) ? 0.97 : 1
        Behavior on opacity { NumberAnimation { duration: 160 } }
        Behavior on scale { NumberAnimation { duration: 90 } }
        Behavior on color { ColorAnimation { duration: 140 } }
        Behavior on border.color { ColorAnimation { duration: 140 } }

        // Icon disc with the confirmation ring around it.
        Item {
            id: disc

            width: 44
            height: 44
            x: tile.wide ? 10 : (tile.width - width) / 2
            y: tile.wide ? (tile.height - height) / 2 : 9

            Rectangle {
                anchors.centerIn: parent
                width: 34
                height: 34
                radius: 17
                color: tile.armed ? tile.tint
                    : Qt.rgba(tile.tint.r, tile.tint.g, tile.tint.b,
                              (tile.hovered && tile.available) ? 0.26 : 0.16)

                Behavior on color { ColorAnimation { duration: 160 } }

                Icon {
                    anchors.centerIn: parent
                    name: tile.icon
                    size: 17
                    strokeWidth: 2.1
                    color: tile.armed ? "#FFFFFF" : tile.tint

                    Behavior on color { ColorAnimation { duration: 160 } }
                }
            }

            Shape {
                anchors.fill: parent
                visible: tile.armed
                preferredRendererType: Shape.CurveRenderer

                ShapePath {
                    strokeColor: tile.tint
                    strokeWidth: 2.5
                    fillColor: "transparent"
                    capStyle: ShapePath.RoundCap

                    PathAngleArc {
                        centerX: 22; centerY: 22
                        radiusX: 20.25; radiusY: 20.25
                        startAngle: -90
                        sweepAngle: Math.max(0.1, 359.9 * tile.remain)
                    }
                }
            }
        }

        Text {
            id: labelText

            text: tile.armed ? (tile.wide ? "Tap again to confirm" : "Confirm") : tile.label
            color: tile.armed ? tile.tint : Theme.text
            font.family: Theme.font
            font.pixelSize: tile.wide ? 13 : 12
            font.weight: Font.DemiBold
            elide: Text.ElideRight
            horizontalAlignment: tile.wide ? Text.AlignLeft : Text.AlignHCenter
            x: tile.wide ? disc.x + disc.width + 10 : 6
            width: tile.wide ? tile.width - x - 10 : tile.width - 12
            y: tile.wide
                ? (tile.height - (implicitHeight
                    + (subText.visible ? subText.implicitHeight + 2 : 0))) / 2
                : disc.y + disc.height + 6

            Behavior on color { ColorAnimation { duration: 140 } }
        }

        Text {
            id: subText

            visible: tile.wide && (tile.sublabel !== "" || tile.armed)
            text: tile.armed ? "Press again to " + tile.label.toLowerCase() : tile.sublabel
            color: Theme.textMuted
            font.family: Theme.font
            font.pixelSize: 10
            elide: Text.ElideRight
            x: labelText.x
            width: labelText.width
            y: labelText.y + labelText.implicitHeight + 2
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
                    return
                }
                tile.armed = false
                armAnim.stop()
                disarm.stop()
                tile.activated()
            }
        }
    }

    // ---- content ----

    // Always the same six tiles, in three tiers of seriousness, so the layout
    // never jumps. One that is not available is dimmed and says why when
    // hovered.
    readonly property var actionList: [
        { id: "lock", tier: 1, label: "Lock", sub: "Secure screen", icon: "lock",
          tint: "#0A84FF", ok: actions.lock,
          why: "No screen locker was found. Install hyprlock to enable Lock." },
        { id: "suspend", tier: 1, label: "Sleep", sub: "Quick resume", icon: "moon",
          tint: "#7D7AFF", ok: actions.suspend,
          why: "Sleep is not available on this system." },
        { id: "hibernate", tier: 2, label: "Hibernate", icon: "hibernate",
          tint: "#BF5AF2", ok: actions.hibernate, confirm: true,
          why: PowerData.hibernateHint !== ""
              ? PowerData.hibernateHint : "Hibernate is not available on this system." },
        { id: "logout", tier: 2, label: "Log out", icon: "logout",
          tint: "#FF9F0A", ok: actions.logout, confirm: true,
          why: "Ending the session is not available." },
        { id: "reboot", tier: 2, label: "Restart", icon: "restart",
          tint: "#FF9F0A", ok: actions.reboot, confirm: true,
          why: "Restart is not permitted on this system." },
        { id: "poweroff", tier: 3, label: "Shut down", sub: "Power off completely",
          icon: "power", tint: "#FF453A", ok: actions.poweroff, confirm: true,
          why: "Shut down is not permitted on this system." }
    ]

    // Footer text: the reason for a dimmed tile slides in while it is hovered.
    property string hintText: ""
    property bool hintShown: false

    Column {
        id: body
        anchors { left: parent.left; right: parent.right; top: parent.top; margins: 18 }
        spacing: 16

        // Header: a solid badge, the machine's name, and live status chips.
        Item {
            width: parent.width
            height: 44

            Rectangle {
                id: headBadge

                width: 44
                height: 44
                radius: 14
                antialiasing: true

                gradient: Gradient {
                    GradientStop { position: 0; color: "#4AA3FF" }
                    GradientStop { position: 1; color: "#0A66DB" }
                }

                Icon {
                    anchors.centerIn: parent
                    name: "power"
                    size: 22
                    strokeWidth: 2.2
                    color: "#FFFFFF"
                }
            }

            Column {
                anchors {
                    left: headBadge.right
                    leftMargin: 12
                    verticalCenter: parent.verticalCenter
                }
                width: parent.width - headBadge.width - 12 - chips.width - 8
                spacing: 3

                Text {
                    width: parent.width
                    text: "Power"
                    color: Theme.text
                    font.family: Theme.font
                    font.pixelSize: 15
                    font.weight: Font.DemiBold
                }

                Text {
                    width: parent.width
                    text: PowerData.host || "This machine"
                    color: Theme.textMuted
                    font.family: Theme.font
                    font.pixelSize: 11
                    elide: Text.ElideRight
                }
            }

            Row {
                id: chips

                anchors { right: parent.right; verticalCenter: parent.verticalCenter }
                spacing: 6

                // Uptime
                Rectangle {
                    visible: PowerData.uptimeLabel() !== ""
                    height: 26
                    width: upRow.implicitWidth + 18
                    radius: 13
                    color: Theme.surface
                    border.width: 1
                    border.color: Theme.border

                    Row {
                        id: upRow

                        anchors.centerIn: parent
                        spacing: 5

                        Icon {
                            anchors.verticalCenter: parent.verticalCenter
                            name: "clock"
                            size: 11
                            strokeWidth: 2.2
                            color: Theme.textMuted
                        }

                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            text: PowerData.uptimeLabel()
                            color: Theme.text
                            font.family: Theme.font
                            font.pixelSize: 10
                            font.weight: Font.Medium
                        }
                    }
                }

                // Battery: a small gauge. Green while charging, yellow / red
                // when it runs low.
                Rectangle {
                    id: batChip

                    readonly property real percent: PowerData.battery
                        ? PowerData.battery.percent : 0
                    readonly property color tone: !PowerData.battery ? Theme.text
                        : PowerData.battery.charging ? "#30D158"
                        : percent <= 15 ? Theme.critical
                        : percent <= 30 ? Theme.warning
                        : Theme.text

                    visible: PowerData.battery !== null
                    height: 26
                    width: batRow.implicitWidth + 18
                    radius: 13
                    color: Qt.rgba(tone.r, tone.g, tone.b, 0.12)
                    border.width: 1
                    border.color: Qt.rgba(tone.r, tone.g, tone.b, 0.35)

                    Row {
                        id: batRow

                        anchors.centerIn: parent
                        spacing: 6

                        Item {
                            anchors.verticalCenter: parent.verticalCenter
                            width: 19
                            height: 10

                            Rectangle {
                                width: 17
                                height: 10
                                radius: 3
                                color: "transparent"
                                border.width: 1
                                border.color: batChip.tone

                                Rectangle {
                                    x: 2
                                    y: 2
                                    height: 6
                                    radius: 1.5
                                    width: Math.max(1, 11 * batChip.percent / 100)
                                    color: batChip.tone
                                }
                            }

                            Rectangle {
                                x: 17.5
                                y: 3
                                width: 1.5
                                height: 4
                                radius: 0.75
                                color: batChip.tone
                            }
                        }

                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            text: Math.round(batChip.percent) + "%"
                            color: batChip.tone
                            font.family: Theme.font
                            font.pixelSize: 10
                            font.weight: Font.Medium
                        }
                    }
                }
            }
        }

        Segmented {
            width: parent.width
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
                clip: true
                spacing: 10

                Component {
                    id: tileDelegate

                    ActionTile {
                        required property var modelData

                        // The Row it sits in says how many tiles share it.
                        width: (parent.width - parent.spacing * (parent.cols - 1)) / parent.cols
                        icon: modelData.icon
                        label: modelData.label
                        sublabel: modelData.sub || ""
                        tint: modelData.tint
                        wide: modelData.tier !== 2
                        needsConfirm: modelData.confirm === true
                        available: modelData.ok === true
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

                // Tier 1: instant.
                Row {
                    property int cols: 2

                    width: parent.width
                    spacing: 8

                    Repeater {
                        model: card.actionList.filter(a => a.tier === 1)
                        delegate: tileDelegate
                    }
                }

                // Divider: everything below asks first.
                Item {
                    width: parent.width
                    height: 16

                    Rectangle {
                        anchors { left: parent.left; right: cap.left; rightMargin: 10
                                  verticalCenter: parent.verticalCenter }
                        height: 1
                        color: Theme.border
                    }

                    Text {
                        id: cap

                        anchors.centerIn: parent
                        text: "ASKS TO CONFIRM"
                        color: Theme.textMuted
                        font.family: Theme.font
                        font.pixelSize: 9
                        font.weight: Font.DemiBold
                        font.letterSpacing: 1.2
                    }

                    Rectangle {
                        anchors { left: cap.right; leftMargin: 10; right: parent.right
                                  verticalCenter: parent.verticalCenter }
                        height: 1
                        color: Theme.border
                    }
                }

                // Tier 2: ends or pauses the session.
                Row {
                    property int cols: 3

                    width: parent.width
                    spacing: 8

                    Repeater {
                        model: card.actionList.filter(a => a.tier === 2)
                        delegate: tileDelegate
                    }
                }

                // Tier 3: shut down, full width.
                Row {
                    property int cols: 1

                    width: parent.width
                    spacing: 8

                    Repeater {
                        model: card.actionList.filter(a => a.tier === 3)
                        delegate: tileDelegate
                    }
                }

                Text {
                    visible: PowerData.error !== ""
                    width: parent.width
                    text: PowerData.error
                    color: Theme.holiday
                    font.family: Theme.font
                    font.pixelSize: 11
                    wrapMode: Text.WordWrap
                }

                // One fixed-height footer, so the popup never resizes. The
                // usual note slides up and out while the reason for a dimmed
                // tile slides up from below.
                Item {
                    id: footer

                    width: parent.width
                    height: 30
                    clip: true

                    Text {
                        width: parent.width
                        y: card.hintShown ? -footer.height : 0
                        opacity: card.hintShown ? 0 : 1
                        text: "Idle rules  ·  lock " + PowerData.idleLabel("lock").toLowerCase()
                            + "  ·  screen off " + PowerData.idleLabel("display").toLowerCase()
                            + "  ·  sleep " + PowerData.idleLabel("suspend").toLowerCase()
                        color: Theme.textMuted
                        font.family: Theme.font
                        font.pixelSize: 10

                        Behavior on y { NumberAnimation { duration: 240; easing.type: Easing.OutCubic } }
                        Behavior on opacity { NumberAnimation { duration: 160 } }
                    }

                    Text {
                        width: parent.width
                        y: card.hintShown ? 0 : footer.height
                        opacity: card.hintShown ? 1 : 0
                        text: card.hintText
                        color: Theme.text
                        font.family: Theme.font
                        font.pixelSize: 10
                        lineHeight: 1.25
                        wrapMode: Text.WordWrap

                        Behavior on y { NumberAnimation { duration: 240; easing.type: Easing.OutCubic } }
                        Behavior on opacity { NumberAnimation { duration: 160 } }
                    }
                }
            }

            // ---- Management ----
            Column {
                id: managementPane

                width: parent.width
                height: card.tab === "management" ? implicitHeight : 0
                enabled: card.tab === "management"
                clip: true
                spacing: 16

                // Every rule is hypridle idle time: how long the computer sits
                // untouched before something happens.
                Group {
                    title: "AFTER BEING IDLE"

                    SettingRow {
                        icon: "lock"
                        label: "Lock screen"
                        tint: "#0A84FF"

                        DurationPicker {
                            id: lockPicker

                            anchors { right: parent.right; rightMargin: 9
                                      verticalCenter: parent.verticalCenter }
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

                        DurationPicker {
                            id: displayPicker

                            anchors { right: parent.right; rightMargin: 9
                                      verticalCenter: parent.verticalCenter }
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

                        DurationPicker {
                            id: suspendIdlePicker

                            anchors { right: parent.right; rightMargin: 9
                                      verticalCenter: parent.verticalCenter }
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

                        DurationPicker {
                            id: poweroffPicker

                            anchors { right: parent.right; rightMargin: 9
                                      verticalCenter: parent.verticalCenter }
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
                    font.pixelSize: 10
                    lineHeight: 1.25
                    wrapMode: Text.WordWrap
                }

                Text {
                    visible: PowerData.error !== ""
                    width: parent.width
                    text: PowerData.error
                    color: Theme.holiday
                    font.family: Theme.font
                    font.pixelSize: 11
                    wrapMode: Text.WordWrap
                }
            }
        }
    }
}
