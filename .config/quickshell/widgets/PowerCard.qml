import QtQuick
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
            radius: 13
            color: Theme.surface

            Column {
                id: rowsColumn
                width: parent.width
            }
        }
    }

    // One setting: its name on the left, its controls on the right. Put the
    // controls inside and anchor them to the right edge.
    component SettingRow: Item {
        id: row

        property string icon: ""
        property string label: ""
        property bool last: false

        width: parent.width
        height: 48

        Icon {
            id: rowIcon
            anchors { left: parent.left; leftMargin: 12; verticalCenter: parent.verticalCenter }
            name: row.icon
            size: 14
            strokeWidth: 2.1
            color: Theme.textMuted
        }

        Text {
            anchors {
                left: rowIcon.right
                leftMargin: 8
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
                      leftMargin: 12; rightMargin: 12 }
            height: 1
            color: Theme.border
        }
    }

    // A big, quiet action button. Destructive ones arm on the first click
    // and run on the second, with a thin line counting the three seconds.
    component ActionTile: Rectangle {
        id: tile

        property string icon: ""
        property string label: ""
        property bool destructive: false
        property bool needsConfirm: false
        property bool armed: false
        // A tile that cannot run stays visible but dimmed; hovering it asks
        // the card to slide the reason into the footer.
        property bool available: true
        readonly property bool hovered: mouse.containsMouse

        signal activated()

        implicitHeight: 66
        radius: 13
        color: armed
            ? (destructive ? "#30FF453A" : "#30FFD60A")
            : (mouse.containsMouse && available) ? Theme.surfaceHover : Theme.surface

        opacity: available ? 1 : 0.4
        scale: (mouse.pressed && available) ? 0.97 : 1
        Behavior on opacity { NumberAnimation { duration: 160 } }
        Behavior on scale { NumberAnimation { duration: 90 } }
        Behavior on color { ColorAnimation { duration: 130 } }

        Column {
            anchors.centerIn: parent
            spacing: 6

            Icon {
                anchors.horizontalCenter: parent.horizontalCenter
                name: tile.icon
                size: 20
                strokeWidth: 2
                color: tile.armed
                    ? (tile.destructive ? Theme.critical : Theme.warning)
                    : tile.destructive ? Theme.critical : Theme.text

                Behavior on color { ColorAnimation { duration: 160 } }
            }

            Text {
                anchors.horizontalCenter: parent.horizontalCenter
                text: tile.armed ? "Confirm" : tile.label
                color: tile.armed
                    ? (tile.destructive ? Theme.critical : Theme.warning)
                    : tile.destructive ? Theme.critical : Theme.text
                font.family: Theme.font
                font.pixelSize: 11
                font.weight: tile.armed ? Font.DemiBold : Font.Normal

                Behavior on color { ColorAnimation { duration: 130 } }
            }
        }

        // The arming countdown drains left to right.
        Rectangle {
            visible: tile.armed
            anchors { left: parent.left; bottom: parent.bottom; leftMargin: 10; bottomMargin: 9 }
            height: 2
            radius: 1
            color: tile.destructive ? Theme.critical : Theme.warning
            width: tile.armed ? 0 : parent.width - 20

            Behavior on width {
                enabled: tile.armed
                NumberAnimation { duration: 3000; easing.type: Easing.Linear }
            }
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
                    disarm.restart()
                    return
                }
                tile.armed = false
                disarm.stop()
                tile.activated()
            }
        }
    }

    // ---- content ----

    // Always the same six tiles in a 3 x 2 grid, so the layout never jumps.
    // One that is not available is dimmed and says why when hovered.
    readonly property var actionList: [
        { id: "lock", label: "Lock", icon: "lock", ok: actions.lock,
          why: "No screen locker was found. Install hyprlock to enable Lock." },
        { id: "suspend", label: "Sleep", icon: "moon", ok: actions.suspend,
          why: "Sleep is not available on this system." },
        { id: "hibernate", label: "Hibernate", icon: "hibernate", ok: actions.hibernate,
          confirm: true,
          why: PowerData.hibernateHint !== ""
              ? PowerData.hibernateHint : "Hibernate is not available on this system." },
        { id: "logout", label: "Log out", icon: "logout", ok: actions.logout,
          confirm: true, why: "Ending the session is not available." },
        { id: "reboot", label: "Restart", icon: "restart", ok: actions.reboot,
          confirm: true, why: "Restart is not permitted on this system." },
        { id: "poweroff", label: "Shut down", icon: "power", ok: actions.poweroff,
          confirm: true, destructive: true,
          why: "Shut down is not permitted on this system." }
    ]

    // Footer text: the reason for a dimmed tile slides in while it is hovered.
    property string hintText: ""
    property bool hintShown: false

    Column {
        id: body
        anchors { left: parent.left; right: parent.right; top: parent.top; margins: 18 }
        spacing: 16

        // Header
        Item {
            width: parent.width
            height: 36

            Rectangle {
                width: 36
                height: 36
                radius: 11
                color: "#330A84FF"

                Icon {
                    anchors.centerIn: parent
                    name: "power"
                    size: 19
                    strokeWidth: 2
                    color: Theme.accent
                }
            }

            Column {
                anchors {
                    left: parent.left
                    leftMargin: 48
                    right: parent.right
                    verticalCenter: parent.verticalCenter
                }
                spacing: 2

                Text {
                    width: parent.width
                    text: "Power"
                    color: Theme.text
                    font.family: Theme.font
                    font.pixelSize: 14
                    font.weight: Font.DemiBold
                }

                Text {
                    width: parent.width
                    text: {
                        const host = PowerData.host || "This machine"
                        const up = PowerData.uptimeLabel()
                        let line = up !== "" ? host + " · up " + up : host
                        if (PowerData.battery)
                            line += " · " + Math.round(PowerData.battery.percent) + "%"
                        return line
                    }
                    color: Theme.textMuted
                    font.family: Theme.font
                    font.pixelSize: 11
                    elide: Text.ElideRight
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
                spacing: 12

                Grid {
                    id: actionGrid

                    width: parent.width
                    columns: 3
                    spacing: 8

                    Repeater {
                        model: card.actionList

                        delegate: ActionTile {
                            required property var modelData

                            width: (actionGrid.width - actionGrid.spacing
                                * (actionGrid.columns - 1)) / actionGrid.columns
                            icon: modelData.icon
                            label: modelData.label
                            destructive: modelData.destructive === true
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
                        text: "Destructive actions ask for a second click."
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
