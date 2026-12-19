import QtQuick
import Quickshell
import Quickshell.Bluetooth
import Quickshell.Io
import "../../common"

// Bluetooth settings: power, connect / disconnect, pair new devices and
// forget old ones. It talks to BlueZ directly through Quickshell.Bluetooth,
// so nothing else (blueman, bluetoothctl) is needed for everyday use.
Rectangle {
    id: card

    property bool active: false

    readonly property var adapter: Bluetooth.defaultAdapter
    readonly property bool powered: adapter !== null && adapter.enabled
    readonly property bool blocked: adapter !== null
        && adapter.state === BluetoothAdapterState.Blocked
    readonly property bool scanning: adapter !== null && adapter.discovering

    // Devices by group. These bindings read connected / paired / name of
    // every device, so they refresh on their own when any of those change.
    function byName(a, b) {
        return (a.name || "").localeCompare(b.name || "")
    }

    function hasName(d) {
        return !!d.name && d.name.replace(/-/g, ":") !== d.address
    }

    readonly property var all: Bluetooth.devices.values
    readonly property var connectedDevices:
        all.filter(d => d.connected).sort(byName)
    readonly property var pairedDevices:
        all.filter(d => d.paired && !d.connected).sort(byName)
    readonly property var nearbyDevices:
        all.filter(d => !d.paired && !d.blocked && hasName(d)).sort(byName)

    readonly property int deviceCount:
        connectedDevices.length + pairedDevices.length + nearbyDevices.length

    // The device we are pairing right now, connected once pairing succeeds.
    property var pairing: null
    property var contextDevice: null
    property real contextX: 0
    property real contextY: 0

    function openDeviceMenu(dev, rowItem, mouseX, mouseY) {
        // Anchor to the persistent card, not to a virtualized Flickable
        // delegate. A delegate can be recycled or leave the viewport while
        // the pointer travels from the row into the native popup.
        const pointInCard = rowItem.mapToItem(card, mouseX, mouseY)
        contextX = pointInCard.x
        contextY = pointInCard.y
        contextDevice = dev
        deviceMenu.visible = true
    }

    function closeDeviceMenu() {
        // Hide the native popup before releasing the device reference.
        deviceMenu.visible = false
        contextDevice = null
    }

    function setAudioProfile(profile) {
        const dev = contextDevice
        if (!dev || !dev.address)
            return
        const cardName = "bluez_card." + dev.address.replace(/:/g, "_")
        audioProfileProcess.command = ["pactl", "set-card-profile", cardName, profile]
        audioProfileProcess.running = true
        closeDeviceMenu()
    }

    // The device list is at most 288 px tall and grows or shrinks smoothly. The
    // card reports its FINAL height, so the popup frame can animate to it at
    // the same pace; reporting the animated height made the frame chase a
    // moving target (and resized the popup window on every frame).
    readonly property real listTarget: Math.min(list.implicitHeight, 288)

    implicitWidth: 340
    implicitHeight: (powered ? body.implicitHeight - flick.height + listTarget
                             : body.implicitHeight) + 36
    // The popup window is sized once for the tallest this card can be, so it
    // is never resized while switching to or from this card.
    readonly property real windowHeight: 36 + 36 + 16 + 24 + 10 + 288 + 10 + 40
    radius: 18
    color: Theme.bg
    border.width: 1
    border.color: Theme.border

    // The device menu is deliberately persistent: moving the pointer out of
    // the originating row or across the card must never dismiss it. It closes
    // only after a menu action, a device action, or a new right-click target.

    function reset() {}

    onActiveChanged: {
        if (!active)
            stopScan()
    }

    onPoweredChanged: {
        if (!powered)
            stopScan()
    }

    function startScan() {
        if (adapter && adapter.enabled) {
            adapter.discovering = true
            scanTimer.restart()
        }
    }

    function stopScan() {
        scanTimer.stop()
        if (adapter && adapter.discovering)
            adapter.discovering = false
    }

    function toggleScan() {
        if (scanning)
            stopScan()
        else
            startScan()
    }

    function activate(dev) {
        if (dev.pairing
                || dev.state === BluetoothDeviceState.Connecting
                || dev.state === BluetoothDeviceState.Disconnecting)
            return

        if (dev.connected) {
            dev.disconnect()
        } else if (dev.paired) {
            dev.connect()
        } else {
            // New device: trust it so it reconnects by itself later, pair,
            // then connect as soon as BlueZ reports it as paired.
            card.pairing = dev
            pairTimeout.restart()
            dev.trusted = true
            dev.pair()
        }
    }

    Connections {
        target: card.pairing
        ignoreUnknownSignals: true

        function onPairedChanged() {
            const dev = card.pairing
            if (dev && dev.paired) {
                card.pairing = null
                pairTimeout.stop()
                dev.connect()
            }
        }
    }

    Timer {
        id: pairTimeout
        interval: 60000
        onTriggered: card.pairing = null
    }

    // Stop scanning on its own: it drains the battery and makes the list
    // jump around.
    Timer {
        id: scanTimer
        interval: 30000
        onTriggered: card.stopScan()
    }

    function iconFor(dev) {
        const i = dev.icon || ""
        if (i.indexOf("headset") >= 0 || i.indexOf("headphone") >= 0)
            return "headphones"
        if (i.indexOf("audio") >= 0 || i.indexOf("speaker") >= 0)
            return "speaker"
        if (i.indexOf("mouse") >= 0)
            return "mouse"
        if (i.indexOf("keyboard") >= 0)
            return "keyboard"
        if (i.indexOf("gaming") >= 0 || i.indexOf("joystick") >= 0)
            return "gamepad"
        if (i.indexOf("phone") >= 0)
            return "phone"
        if (i.indexOf("computer") >= 0 || i.indexOf("laptop") >= 0)
            return "laptop"
        return "bluetooth"
    }

    function statusOf(dev) {
        if (dev.pairing)
            return "Pairing…"
        if (dev.state === BluetoothDeviceState.Connecting)
            return "Connecting…"
        if (dev.state === BluetoothDeviceState.Disconnecting)
            return "Disconnecting…"
        if (dev.connected) {
            return dev.batteryAvailable
                ? "Connected · " + Math.round(dev.battery * 100) + "%"
                : "Connected"
        }
        return dev.paired ? "Paired" : "Available"
    }

    // One device. Click to connect, disconnect or pair; hover a paired
    // device to forget it.
    component DeviceRow: Rectangle {
        id: row

        required property var dev

        readonly property bool busy: dev.pairing
            || dev.state === BluetoothDeviceState.Connecting
            || dev.state === BluetoothDeviceState.Disconnecting
            || card.pairing === dev
        readonly property bool hot: rowMouse.containsMouse || forget.hovered

        width: parent ? parent.width : 0
        height: 48
        radius: 12
        antialiasing: true
        color: hot ? Theme.surfaceHover : "transparent"

        Behavior on color { ColorAnimation { duration: 110 } }

        MouseArea {
            id: rowMouse
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: row.busy ? Qt.BusyCursor : Qt.PointingHandCursor
            acceptedButtons: Qt.LeftButton
            onClicked: {
                card.closeDeviceMenu()
                card.activate(row.dev)
            }
        }

        Rectangle {
            id: tile
            anchors { left: parent.left; leftMargin: 8; verticalCenter: parent.verticalCenter }
            width: 32
            height: 32
            radius: 10
            color: row.dev.connected ? "#330A84FF" : Theme.surface

            Behavior on color { ColorAnimation { duration: 140 } }

            Icon {
                anchors.centerIn: parent
                name: card.iconFor(row.dev)
                size: 16
                color: row.dev.connected ? Theme.accent : Theme.textMuted
            }
        }

        Column {
            anchors {
                left: tile.right
                leftMargin: 12
                right: trailing.left
                rightMargin: 8
                verticalCenter: parent.verticalCenter
            }
            spacing: 2

            Text {
                width: parent.width
                text: row.dev.name || row.dev.address
                color: Theme.text
                font.family: Theme.font
                font.pixelSize: 13 * Theme.fontScale
                elide: Text.ElideRight
            }

            Text {
                width: parent.width
                text: card.statusOf(row.dev)
                color: row.dev.connected ? Theme.accent : Theme.textMuted
                font.family: Theme.font
                font.pixelSize: 11 * Theme.fontScale
                elide: Text.ElideRight
            }
        }

        Row {
            id: trailing
            anchors { right: parent.right; rightMargin: 8; verticalCenter: parent.verticalCenter }
            spacing: 2

            IconButton {
                id: forget
                visible: row.dev.paired && row.hot && !row.busy
                size: 28
                iconSize: 14
                icon: "trash"
                iconColor: Theme.textMuted
                onClicked: row.dev.forget()
            }

            Icon {
                visible: row.busy
                anchors.verticalCenter: parent.verticalCenter
                name: "spinner"
                size: 16
                color: Theme.textMuted

                RotationAnimation on rotation {
                    from: 0
                    to: 360
                    duration: 900
                    loops: Animation.Infinite
                    running: row.busy
                }
            }

            Text {
                visible: !row.dev.paired && !row.busy
                anchors.verticalCenter: parent.verticalCenter
                rightPadding: 6
                text: "Pair"
                color: Theme.accent
                font.family: Theme.font
                font.pixelSize: 11 * Theme.fontScale
                font.weight: Font.DemiBold
            }
        }

        // This right-button-only area sits above every delegate child. The
        // previous combined MouseArea was underneath labels, the device tile,
        // and trailing controls, so those areas could swallow right-clicks.
        // It accepts no left clicks, preserving normal row and button actions.
        MouseArea {
            anchors.fill: parent
            z: 100
            acceptedButtons: Qt.RightButton
            onClicked: mouse => {
                card.openDeviceMenu(row.dev, row, mouse.x, mouse.y)
                mouse.accepted = true
            }
        }
    }

    component GroupLabel: Text {
        width: parent ? parent.width : 0
        leftPadding: 8
        topPadding: 6
        bottomPadding: 2
        color: Theme.textMuted
        font.family: Theme.font
        font.pixelSize: 11 * Theme.fontScale
    }

    // Audio profile changes are delegated to PipeWire/PulseAudio via pactl.
    Process {
        id: audioProfileProcess
    }

    // Native popup window: it renders above Flickable/card clipping, uses the
    // persistent card as its anchor, and stays open while the pointer moves
    // between the device row and this separate native window.
    PopupWindow {
        id: deviceMenu

        // The compositor dismisses this popup when a press occurs outside
        // its surface. Keep the card's menu state in sync with that dismissal
        // so the shared Bluetooth popup can resume its normal hover behavior.
        grabFocus: true
        onVisibleChanged: {
            if (!visible && card.contextDevice !== null)
                card.contextDevice = null
        }

        anchor {
            // The card is a stable, non-virtualized anchor. Never anchor this
            // popup to a delegate inside the scrolling device list.
            item: card
            edges: Edges.Top | Edges.Left
            gravity: Edges.Bottom | Edges.Right
            adjustment: PopupAdjustment.Flip
            rect.x: card.contextX
            rect.y: card.contextY
            rect.width: 1
            rect.height: 1
        }

        color: "transparent"
        implicitWidth: menuSurface.width
        implicitHeight: menuSurface.height

        Rectangle {
            id: menuSurface
            width: 252
            height: menuContent.implicitHeight + 16
            radius: 13
            // Theme.surface is intentionally translucent (~7% opacity),
            // which is unsuitable as the sole backing of a native window.
            color: "#242429"
            border.width: 1
            border.color: "#55555F"

        Column {
            id: menuContent
            anchors { fill: parent; margins: 8 }
            spacing: 2

            Text {
                width: parent.width
                text: card.contextDevice
                    ? (card.contextDevice.name || card.contextDevice.address)
                    : "Device"
                color: Theme.text
                font.family: Theme.font
                font.pixelSize: 12 * Theme.fontScale
                font.weight: Font.DemiBold
                elide: Text.ElideRight
                leftPadding: 8
                topPadding: 5
                bottomPadding: 5
            }

            Rectangle { width: parent.width; height: 1; color: Theme.border }

            component MenuAction: Item {
                required property string label
                required property string iconName
                required property var action
                width: parent.width
                height: 34

                Rectangle {
                    anchors.fill: parent
                    radius: 8
                    color: menuActionMouse.containsMouse ? Theme.surfaceHover : "transparent"
                }
                Row {
                    anchors { left: parent.left; leftMargin: 8; verticalCenter: parent.verticalCenter }
                    spacing: 9
                    Icon {
                        anchors.verticalCenter: parent.verticalCenter
                        name: parent.parent.iconName
                        size: 14
                        color: Theme.textMuted
                    }
                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        text: parent.parent.label
                        color: Theme.text
                        font.family: Theme.font
                        font.pixelSize: 11 * Theme.fontScale
                    }
                }
                MouseArea {
                    id: menuActionMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: parent.action()
                }
            }

            MenuAction {
                label: card.contextDevice && card.contextDevice.trusted
                    ? "Remove trusted status" : "Trust this device"
                iconName: "shield-check"
                action: () => {
                    if (card.contextDevice)
                        card.contextDevice.trusted = !card.contextDevice.trusted
                    card.closeDeviceMenu()
                }
            }
            MenuAction {
                label: card.contextDevice && card.contextDevice.connected
                    ? "Disconnect" : "Connect"
                iconName: card.contextDevice && card.contextDevice.connected ? "unlink" : "link"
                action: () => {
                    if (card.contextDevice) {
                        if (card.contextDevice.connected) card.contextDevice.disconnect()
                        else if (card.contextDevice.paired) card.contextDevice.connect()
                        else card.activate(card.contextDevice)
                    }
                    card.closeDeviceMenu()
                }
            }

            Rectangle { width: parent.width; height: 1; color: Theme.border }

            Text {
                width: parent.width
                visible: card.contextDevice !== null && card.contextDevice.connected
                text: "Audio profile"
                color: Theme.textMuted
                font.family: Theme.font
                font.pixelSize: 10 * Theme.fontScale
                leftPadding: 8
                topPadding: 5
                bottomPadding: 2
            }
            MenuAction {
                visible: card.contextDevice !== null && card.contextDevice.connected
                label: "High quality · A2DP output"
                iconName: "speaker"
                action: () => card.setAudioProfile("a2dp-sink")
            }
            MenuAction {
                visible: card.contextDevice !== null && card.contextDevice.connected
                label: "Headset · output + microphone"
                iconName: "headset"
                action: () => card.setAudioProfile("headset-head-unit")
            }
            MenuAction {
                visible: card.contextDevice !== null && card.contextDevice.connected
                label: "Headset · wideband (mSBC)"
                iconName: "mic"
                action: () => card.setAudioProfile("headset-head-unit-msbc")
            }

            Rectangle { width: parent.width; height: 1; color: Theme.border }

            MenuAction {
                visible: card.contextDevice !== null && card.contextDevice.paired
                label: "Forget device"
                iconName: "trash"
                action: () => {
                    if (card.contextDevice && card.contextDevice.paired)
                        card.contextDevice.forget()
                    card.closeDeviceMenu()
                }
            }
        }

        }
    }

    Column {
        id: body
        anchors { left: parent.left; right: parent.right; top: parent.top; margins: 18 }
        spacing: 16

        // Header
        Item {
            width: parent.width
            height: 36

            Rectangle {
                id: headerTile
                width: 36
                height: 36
                radius: 11
                color: card.powered ? "#330A84FF" : Theme.surface

                Behavior on color { ColorAnimation { duration: 140 } }

                Icon {
                    anchors.centerIn: parent
                    name: "bluetooth"
                    size: 19
                    color: card.powered ? Theme.accent : Theme.textMuted
                }
            }

            Column {
                anchors { left: headerTile.right; leftMargin: 12; verticalCenter: parent.verticalCenter }
                spacing: 2

                Text {
                    text: "Bluetooth"
                    color: Theme.text
                    font.family: Theme.font
                    font.pixelSize: 14 * Theme.fontScale
                    font.weight: Font.DemiBold
                }

                Text {
                    text: !card.adapter ? "No adapter"
                        : card.blocked ? "Blocked"
                        : !card.powered ? "Off"
                        : card.connectedDevices.length > 0
                            ? card.connectedDevices.length + " connected"
                        : card.scanning ? "Scanning…" : "On"
                    color: Theme.textMuted
                    font.family: Theme.font
                    font.pixelSize: 11 * Theme.fontScale
                }
            }

            Toggle {
                anchors { right: parent.right; verticalCenter: parent.verticalCenter }
                enabled: card.adapter !== null && !card.blocked
                on: card.powered
                onToggled: value => card.adapter.enabled = value
            }
        }

        // Nothing to show: no adapter, off, or blocked
        Text {
            visible: !card.powered
            width: parent.width
            text: !card.adapter ? "No Bluetooth adapter was found. Is bluetooth.service running?"
                : card.blocked ? "Bluetooth is blocked. Unblock it with rfkill, then switch it on here."
                : "Switch Bluetooth on to see and manage your devices."
            color: Theme.textMuted
            font.family: Theme.font
            font.pixelSize: 11 * Theme.fontScale
            wrapMode: Text.WordWrap
        }

        // Devices
        Column {
            visible: card.powered
            width: parent.width
            spacing: 10

            // Section header with the scan control
            Item {
                width: parent.width
                height: 24

                Icon {
                    id: devicesIcon
                    anchors { left: parent.left; verticalCenter: parent.verticalCenter }
                    name: "list"
                    size: 14
                    strokeWidth: 2.2
                    color: Theme.textMuted
                }

                Text {
                    anchors { left: devicesIcon.right; leftMargin: 8; verticalCenter: parent.verticalCenter }
                    text: "Devices"
                    color: Theme.textMuted
                    font.family: Theme.font
                    font.pixelSize: 11 * Theme.fontScale
                }

                Chip {
                    anchors { right: parent.right; verticalCenter: parent.verticalCenter }
                    height: 24
                    icon: card.scanning ? "close" : "search"
                    label: card.scanning ? "Stop" : "Scan"
                    selected: card.scanning
                    onClicked: card.toggleScan()
                }
            }

            Flickable {
                id: flick
                width: parent.width
                height: Math.min(list.implicitHeight, 288)
                contentWidth: width
                contentHeight: list.implicitHeight
                clip: true
                boundsBehavior: Flickable.StopAtBounds
                interactive: contentHeight > height

                Behavior on height {
                    NumberAnimation { duration: 260; easing.type: Easing.OutCubic }
                }

                Column {
                    id: list
                    width: flick.width
                    spacing: 2

                    GroupLabel {
                        visible: card.connectedDevices.length > 0
                        text: "Connected"
                    }
                    Repeater {
                        model: card.connectedDevices
                        delegate: DeviceRow {
                            required property var modelData
                            dev: modelData
                        }
                    }

                    GroupLabel {
                        visible: card.pairedDevices.length > 0
                        text: "My devices"
                    }
                    Repeater {
                        model: card.pairedDevices
                        delegate: DeviceRow {
                            required property var modelData
                            dev: modelData
                        }
                    }

                    GroupLabel {
                        visible: card.nearbyDevices.length > 0
                        text: "Nearby"
                    }
                    Repeater {
                        model: card.nearbyDevices
                        delegate: DeviceRow {
                            required property var modelData
                            dev: modelData
                        }
                    }
                }
            }

            Text {
                visible: card.deviceCount === 0
                width: parent.width
                text: card.scanning
                    ? "Looking for devices… put yours in pairing mode."
                    : "No devices yet. Put a device in pairing mode and press Scan."
                color: Theme.textMuted
                font.family: Theme.font
                font.pixelSize: 11 * Theme.fontScale
                wrapMode: Text.WordWrap
            }
        }
    }
}
