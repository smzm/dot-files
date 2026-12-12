import Quickshell
import QtQuick
import "../../common"

// Network manager: connections and their health, Wi-Fi networks, traffic
// usage and DNS.
//
// Nothing here changes size or position when data arrives. The card has one
// fixed size, every text sits in a box of fixed width (the theme font is
// monospaced), numbers roll to new values, graphs slide, and lists animate
// rows in, out and into their new places. Opacity and colour do the talking.
Rectangle {
    id: card

    property bool active: false
    property string tab: "status"
    property string dnsChoice: "auto"
    property string openSsid: ""          // network asking for a password
    property bool passwordFocused: false
    readonly property bool typing: active
        && (usage.typing || passwordFocused || dns1.editing || dns2.editing)
    readonly property var dev: NetworkData.current
    readonly property var tabs: ["status", "wifi", "usage", "dns"]
    readonly property int tabOrder: tabs.indexOf(tab)
    signal closeRequested()

    implicitWidth: 400
    implicitHeight: 522
    radius: 18
    color: Theme.bg

    // Health of the link in one number: 0 calm, 1 degraded, 2 bad.
    readonly property int health: {
        const c = NetworkData.connectivity
        if (c === "limited") return 2
        if (c === "portal") return 1
        const p = NetworkData.internetPing
        if (NetworkData.loss >= 20 || (NetworkData.history.length && p === null)) return 2
        if (NetworkData.loss > 5 || (p !== null && p > 150)) return 1
        return 0
    }
    readonly property bool offline: !dev || !dev.connected || NetworkData.connectivity === "none"
    readonly property string orbIcon: !dev || !dev.connected ? "wifioff"
        : dev.type === "ethernet" ? "ethernet"
        : !NetworkData.activeNetwork ? "wifi"
        : NetworkData.activeNetwork.signal < 34 ? "wifi1" : NetworkData.activeNetwork.signal < 67 ? "wifi2" : "wifi"

    // Ping statistics over the samples that answered.
    readonly property var answered: NetworkData.history.filter(v => v !== null)
    readonly property real avgPing: answered.length ? answered.reduce((a, b) => a + b, 0) / answered.length : 0
    readonly property real jitter: {
        if (answered.length < 2) return 0
        let sum = 0
        for (let i = 1; i < answered.length; i++)
            sum += Math.abs(answered[i] - answered[i - 1])
        return sum / (answered.length - 1)
    }

    function reset() {
        // Keep the selected tab for the lifetime of this Quickshell session.
        // NetworkCard is owned by the persistent PopupHost, so its initial
        // default remains "status" while closing/reopening preserves the tab.
        openSsid = ""
        syncDns()
    }
    function syncDns() {
        if (!dev)
            return
        dnsChoice = dev.dnsMode
        const custom = dev.dnsMode === "custom" ? dev.dnsServers : []
        dns1.text = custom[0] || ""
        dns2.text = custom[1] || ""
    }
    function pingLevel(ms) {
        return ms === null || ms === undefined ? 2 : ms > 150 ? 1 : 0
    }
    function ms(v) {
        return v === null || v === undefined ? "lost" : Math.round(v) + " ms"
    }
    function validIp(s) {
        const v4 = /^(\d{1,3})\.(\d{1,3})\.(\d{1,3})\.(\d{1,3})$/.exec(s)
        if (v4)
            return v4.slice(1).every(o => Number(o) <= 255)
        return /^[0-9a-fA-F:]+$/.test(s) && s.indexOf(":") >= 0 && s.length >= 3
    }
    // Which provider a server address belongs to, as a colour pair.
    function providerTone(ip) {
        return /^(1\.[01]\.[01]\.1|2606:4700)/.test(ip) ? ["#FFD29A", "#F08A4B"]
            : /^(8\.8\.[48]\.[48]|2001:4860)/.test(ip) ? ["#8EC5FF", "#4F7DF0"]
            : ["#8A8A90", "#5A5A60"]
    }

    readonly property var customList: [dns1.value, dns2.value].filter(s => s !== "")
    readonly property bool customValid: customList.length > 0 && customList.every(validIp)
    readonly property bool dnsDirty: dev !== null && (dnsChoice !== dev.dnsMode
        || (dnsChoice === "custom" && customList.join(",") !== dev.dnsServers.join(",")))

    onActiveChanged: {
        NetworkData.active = active
        UsageData.active = active
        if (!active) {
            openSsid = ""
            dns1.release()
            dns2.release()
        }
    }
    // Refill the DNS fields only when the connection or its setting changes,
    // never while something is being typed.
    readonly property string dnsKey: dev ? dev.uuid + dev.dnsMode + dev.dnsServers : ""
    onDnsKeyChanged: if (!typing) syncDns()

    Keys.onEscapePressed: closeRequested()

    component Label: Text {
        color: Theme.textMuted
        font.family: Theme.font
        font.pixelSize: 11 * Theme.fontScale
        textFormat: Text.PlainText
        elide: Text.ElideRight
    }

    // Pages slide a little in the direction of travel while they cross-fade.
    component Page: Item {
        required property string name
        required property int order
        readonly property bool on: card.tab === name
        width: parent.width
        height: parent.height
        x: on ? 0 : order < card.tabOrder ? -16 : 16
        opacity: on ? 1 : 0
        visible: opacity > 0.01
        enabled: on
        Behavior on x { NumberAnimation { duration: 340; easing.type: Easing.OutCubic } }
        Behavior on opacity { NumberAnimation { duration: 240 } }
    }

    // A DNS server field that says at a glance whether the address is valid.
    component DnsField: Rectangle {
        id: field
        property string hint
        property alias text: input.text
        readonly property string value: input.text.trim()
        readonly property bool editing: input.activeFocus
        readonly property bool bad: value !== "" && !card.validIp(value)
        function release() { input.focus = false }
        width: parent.width
        height: 36
        radius: 10
        color: Theme.surface
        border.width: 1
        border.color: bad ? Theme.alpha(Theme.tint(2, 0.3), 0.8) : "transparent"
        Behavior on border.color { ColorAnimation { duration: 200 } }
        TextInput {
            id: input
            anchors { fill: parent; leftMargin: 12; rightMargin: 34 }
            verticalAlignment: TextInput.AlignVCenter
            color: Theme.text
            font.family: Theme.font
            font.pixelSize: 12 * Theme.fontScale
            clip: true
            KeyNavigation.tab: field.KeyNavigation.tab
        }
        Label {
            x: 12
            anchors.verticalCenter: parent.verticalCenter
            visible: field.value === "" && !input.activeFocus
            text: field.hint
        }
        Icon {
            anchors { right: parent.right; rightMargin: 12; verticalCenter: parent.verticalCenter }
            name: field.bad ? "close" : "check"
            size: 14
            color: field.bad ? Theme.tint(2, 0.3) : Theme.tint(0, 0.2)
            opacity: field.value === "" ? 0 : 1
            scale: field.value === "" ? 0.5 : 1
            Behavior on opacity { NumberAnimation { duration: 180 } }
            Behavior on scale { NumberAnimation { duration: 260; easing.type: Easing.OutBack } }
        }
    }

    // A small tinted capsule with text, e.g. the band of a Wi-Fi network.
    component Tag: Rectangle {
        property alias text: tagText.text
        property color ink: Theme.textMuted
        implicitWidth: tagText.implicitWidth + 10
        implicitHeight: 14
        radius: 5
        color: "#14FFFFFF"
        Text {
            id: tagText
            anchors.centerIn: parent
            color: parent.ink
            font.family: Theme.font
            font.pixelSize: 9 * Theme.fontScale
            textFormat: Text.PlainText
        }
    }

    // A link in the path: dots flow along it while the hop answers.
    component Hop: Item {
        id: hop
        property var value: null
        property bool up: false
        readonly property int level: card.pingLevel(value)
        readonly property color tint: up ? Theme.tint(level, 0.3) : Theme.textMuted
        height: 56

        Rectangle {
            y: 17
            width: parent.width
            height: 2
            radius: 1
            opacity: 0.45
            gradient: Gradient {
                orientation: Gradient.Horizontal
                GradientStop { position: 0; color: hop.up ? Theme.tint(hop.level, 0) : Theme.textMuted }
                GradientStop { position: 1; color: hop.up ? Theme.tint(hop.level, 1) : Theme.textMuted }
            }
        }
        Item {
            id: flow
            y: 15
            width: parent.width
            height: 6
            clip: true
            opacity: hop.up && hop.value !== null ? 1 : 0
            Behavior on opacity { NumberAnimation { duration: 300 } }
            property real phase: 0
            NumberAnimation on phase {
                from: 0; to: 1; loops: Animation.Infinite
                duration: Math.max(500, Math.min(2400, (hop.value || 20) * 25))
                running: card.active && card.tab === "status"
            }
            Repeater {
                model: 5
                Rectangle {
                    required property int index
                    x: (index - 1 + flow.phase) * flow.width / 4
                    y: 1
                    width: 4; height: 4; radius: 2
                    color: Theme.tint(hop.level, Math.max(0, Math.min(1, x / Math.max(1, flow.width))))
                }
            }
        }
        Label {
            anchors.horizontalCenter: parent.horizontalCenter
            y: 28
            width: parent.width
            horizontalAlignment: Text.AlignHCenter
            text: !hop.up ? "off" : NetworkData.history.length ? card.ms(hop.value) : "…"
            color: hop.tint
            Behavior on color { ColorAnimation { duration: 300 } }
        }
    }

    // A stop on the path. A soft ring travels out of lit nodes, staggered so
    // the pulse seems to run from this PC to the internet.
    component Node: Item {
        id: node
        property string icon
        property string label
        property bool lit: false
        property int delay: 0
        width: 56
        height: 60

        Rectangle {
            id: wave
            property real t: 0
            anchors.horizontalCenter: parent.horizontalCenter
            y: 18 - height / 2
            width: 36 + t * 18
            height: width
            radius: width / 2
            color: "transparent"
            border.width: 1.5
            border.color: Theme.alpha(Theme.tint(card.health, 1), 0.45 * (1 - t))
            visible: node.lit
            SequentialAnimation on t {
                running: node.lit && card.active && card.tab === "status"
                loops: Animation.Infinite
                PauseAnimation { duration: node.delay }
                NumberAnimation { from: 0; to: 1; duration: 1800; easing.type: Easing.OutQuad }
                PauseAnimation { duration: 1600 - node.delay }
            }
        }
        Rectangle {
            id: chip
            anchors.horizontalCenter: parent.horizontalCenter
            width: 36; height: 36; radius: 13
            antialiasing: true
            color: Theme.surface
            Rectangle {
                anchors.fill: parent
                radius: parent.radius
                opacity: node.lit ? 1 : 0
                Behavior on opacity { NumberAnimation { duration: 400 } }
                gradient: Gradient {
                    GradientStop { position: 0; color: Theme.tint(card.health, 0) }
                    GradientStop { position: 1; color: Theme.tint(card.health, 1) }
                }
            }
            Icon {
                anchors.centerIn: parent
                name: node.icon
                size: 18
                color: node.lit ? "#FFFFFF" : Theme.textMuted
                Behavior on color { ColorAnimation { duration: 300 } }
            }
        }
        Label {
            y: 42
            width: parent.width
            horizontalAlignment: Text.AlignHCenter
            text: node.label
            color: node.lit ? Theme.text : Theme.textMuted
            Behavior on color { ColorAnimation { duration: 300 } }
        }
    }

    // Header: the orb, the title, a line of status and the live speed.
    StatusOrb {
        x: 18; y: 14
        icon: card.orbIcon
        level: card.health
        off: card.offline
        busy: NetworkData.busy !== ""
        running: card.active
    }
    Text {
        x: 66; y: 12
        text: "Network"
        color: Theme.text
        font.family: Theme.font
        font.pixelSize: 15 * Theme.fontScale
        font.weight: Font.DemiBold
    }
    Label {
        x: 66; y: 33
        width: parent.width - 66 - 120
        text: NetworkData.busy !== "" ? NetworkData.busy + "…"
            : NetworkData.connectivity === "full" ? "Connected to the internet"
            : NetworkData.connectivity === "portal" ? "Sign-in page required"
            : NetworkData.connectivity === "limited" ? "Connected, no internet"
            : NetworkData.connectivity === "none" ? "Offline" : "Checking…"
    }
    Column {
        anchors { right: parent.right; rightMargin: 18 }
        y: 13
        spacing: 3
        Repeater {
            model: 2
            Row {
                required property int index
                spacing: 6
                layoutDirection: Qt.RightToLeft
                CountText {
                    width: 70
                    horizontalAlignment: Text.AlignRight
                    value: UsageData.ready ? UsageData.data.speed[index] : 0
                    format: UsageData.rate
                    duration: 500
                    font.pixelSize: 11 * Theme.fontScale
                    color: Theme.text
                }
                Icon {
                    y: 2
                    name: "download"
                    size: 12
                    strokeWidth: 2.4
                    rotation: index ? 180 : 0
                    color: index ? Theme.upFrom : Theme.tint(0, 0)
                }
            }
        }
    }

    Segmented {
        x: 18; y: 60
        width: parent.width - 36
        model: [{ id: "status", label: "Status", icon: "pulse" }, { id: "wifi", label: "Wi-Fi", icon: "wifi" },
                { id: "usage", label: "Usage", icon: "download" }, { id: "dns", label: "DNS", icon: "globe" }]
        current: card.tab
        onPicked: id => {
            card.tab = id
            if (id === "wifi" && NetworkData.wifiOn)
                NetworkData.act("Scanning", ["rescan"])
        }
    }

    Item {
        x: 18; y: 106
        width: parent.width - 36
        height: 400

        // ------------------------------------------------------------ Status
        Page {
            name: "status"
            order: 0

            ListView {
                width: parent.width
                height: 108
                clip: true
                spacing: 4
                boundsBehavior: Flickable.StopAtBounds
                model: NetworkData.devices.length
                delegate: Rectangle {
                    id: row
                    required property int index
                    readonly property var d: NetworkData.devices[index] || ({})
                    readonly property bool wifi: d.type === "wifi"
                    readonly property bool picked: card.dev !== null && card.dev.name === d.name
                    width: ListView.view.width
                    height: 52
                    radius: 13
                    clip: true
                    color: picked ? Theme.surfaceHover : area.containsMouse ? "#18FFFFFF" : Theme.surface
                    Behavior on color { ColorAnimation { duration: 180 } }

                    // The picked row gets a teal wash and a slim accent bar.
                    Rectangle {
                        anchors.fill: parent
                        opacity: row.picked ? 1 : 0
                        Behavior on opacity { NumberAnimation { duration: 260 } }
                        gradient: Gradient {
                            orientation: Gradient.Horizontal
                            GradientStop { position: 0; color: Theme.alpha(Theme.tint(0, 0), 0.16) }
                            GradientStop { position: 0.7; color: Theme.alpha(Theme.tint(0, 1), 0) }
                        }
                    }
                    Rectangle {
                        x: 0
                        y: row.picked ? 12 : 26
                        width: 3
                        height: row.picked ? 28 : 0
                        radius: 1.5
                        gradient: Gradient {
                            GradientStop { position: 0; color: Theme.tint(0, 0) }
                            GradientStop { position: 1; color: Theme.tint(0, 1) }
                        }
                        Behavior on y { NumberAnimation { duration: 260; easing.type: Easing.OutCubic } }
                        Behavior on height { NumberAnimation { duration: 260; easing.type: Easing.OutCubic } }
                    }

                    MouseArea {
                        id: area
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: NetworkData.selected = row.d.name
                    }

                    Rectangle {
                        x: 12
                        anchors.verticalCenter: parent.verticalCenter
                        width: 34; height: 34; radius: 11
                        color: "#14FFFFFF"
                        Rectangle {
                            anchors.fill: parent
                            radius: parent.radius
                            opacity: row.d.connected ? 1 : 0
                            Behavior on opacity { NumberAnimation { duration: 400 } }
                            gradient: Gradient {
                                GradientStop { position: 0; color: Theme.tint(0, 0) }
                                GradientStop { position: 1; color: Theme.tint(0, 1) }
                            }
                        }
                        Icon {
                            anchors.centerIn: parent
                            name: row.wifi ? "wifi" : "ethernet"
                            size: 17
                            color: row.d.connected ? "#FFFFFF" : Theme.textMuted
                            Behavior on color { ColorAnimation { duration: 300 } }
                        }
                    }
                    Column {
                        x: 56
                        width: parent.width - 56 - 112
                        anchors.verticalCenter: parent.verticalCenter
                        spacing: 3
                        Label {
                            width: parent.width
                            text: row.wifi ? "Wi-Fi" : "Ethernet"
                            color: Theme.text
                            font.pixelSize: 13 * Theme.fontScale
                        }
                        Label {
                            width: parent.width
                            font.pixelSize: 10 * Theme.fontScale
                            text: (row.d.connected ? row.d.connection
                                : row.d.state === "unavailable" ? (row.wifi ? "Radio off" : "No cable")
                                : row.d.state || "") + "  " + (row.d.name || "")
                        }
                    }
                    // Signal for Wi-Fi, link speed for a cable.
                    Item {
                        anchors { right: parent.right; rightMargin: 62; verticalCenter: parent.verticalCenter }
                        width: 40; height: 18
                        opacity: row.d.connected ? 1 : 0
                        Behavior on opacity { NumberAnimation { duration: 300 } }
                        SignalBars {
                            anchors.right: parent.right
                            visible: row.wifi
                            strength: NetworkData.activeNetwork ? NetworkData.activeNetwork.signal : 0
                        }
                        Label {
                            anchors.right: parent.right
                            anchors.verticalCenter: parent.verticalCenter
                            visible: !row.wifi
                            color: Theme.text
                            font.pixelSize: 11 * Theme.fontScale
                            text: row.d.speed >= 1000 ? (row.d.speed / 1000) + " Gb/s" : row.d.speed + " Mb/s"
                        }
                    }
                    Toggle {
                        anchors { right: parent.right; rightMargin: 12; verticalCenter: parent.verticalCenter }
                        on: row.wifi ? NetworkData.wifiOn : row.d.connected === true
                        enabled: NetworkData.busy === "" && (row.wifi || row.d.state !== "unavailable")
                        onToggled: value => row.wifi
                            ? NetworkData.act(value ? "Turning Wi-Fi on" : "Turning Wi-Fi off", ["wifi", value ? "on" : "off"])
                            : NetworkData.act(value ? "Connecting" : "Disconnecting", ["device", value ? "up" : "down", row.d.name])
                    }
                }
            }

            // Where the packets go: this PC, the router, the internet.
            Item {
                y: 116
                width: parent.width
                height: 62
                readonly property bool up: card.dev !== null && card.dev.connected
                Node { id: pc; icon: "monitor"; label: "This PC"; lit: parent.up; delay: 0 }
                Node {
                    id: router
                    anchors.horizontalCenter: parent.horizontalCenter
                    icon: "router"; label: "Router"
                    lit: parent.up && NetworkData.gatewayPing !== null
                    delay: 450
                }
                Node {
                    id: web
                    anchors.right: parent.right
                    icon: "globe"; label: "Internet"
                    lit: parent.up && NetworkData.internetPing !== null
                    delay: 900
                }
                Hop {
                    anchors { left: pc.right; right: router.left }
                    up: parent.up
                    value: NetworkData.gatewayPing
                }
                Hop {
                    anchors { left: router.right; right: web.left }
                    up: parent.up
                    value: NetworkData.internetPing
                }
            }

            // Latency: the number now, three meters, and the last minute as
            // a graph. A red tick is a lost packet.
            Rectangle {
                id: pingPanel
                y: 188
                width: parent.width
                height: 116
                radius: 14
                color: Theme.surface

                readonly property bool hovering: graph.hoverIndex >= 0
                readonly property var shownPing: hovering ? graph.hoverValue : NetworkData.internetPing

                Item {
                    x: 14; y: 9
                    width: 120; height: 36
                    CountText {
                        id: pingNumber
                        width: 70
                        opacity: !NetworkData.history.length || pingPanel.shownPing === null ? 0 : 1
                        value: pingPanel.shownPing || 0
                        font.pixelSize: 26 * Theme.fontScale
                        font.weight: Font.DemiBold
                        Behavior on opacity { NumberAnimation { duration: 200 } }
                    }
                    Text {
                        x: pingNumber.contentWidth + 6; y: 13
                        opacity: !NetworkData.history.length || pingPanel.shownPing === null ? 0 : 1
                        text: "ms"
                        color: Theme.textMuted
                        font.family: Theme.font
                        font.pixelSize: 11 * Theme.fontScale
                        Behavior on opacity { NumberAnimation { duration: 200 } }
                    }
                    Text {
                        y: 4
                        opacity: NetworkData.history.length && pingPanel.shownPing === null ? 1 : 0
                        text: "lost"
                        color: Theme.tint(2, 0.2)
                        font.family: Theme.font
                        font.pixelSize: 26 * Theme.fontScale
                        font.weight: Font.DemiBold
                        Behavior on opacity { NumberAnimation { duration: 200 } }
                    }
                    Text {
                        y: 4
                        opacity: NetworkData.history.length ? 0 : 1
                        text: "…"
                        color: Theme.textMuted
                        font.family: Theme.font
                        font.pixelSize: 26 * Theme.fontScale
                        Behavior on opacity { NumberAnimation { duration: 200 } }
                    }
                }
                Label {
                    x: 14; y: 44
                    width: 130
                    font.pixelSize: 10 * Theme.fontScale
                    text: pingPanel.hovering ? ((NetworkData.history.length - 1 - graph.hoverIndex) * 2) + " s ago" : "Internet latency"
                }

                // Avg, jitter and loss, each with a little meter underneath.
                Row {
                    anchors { right: parent.right; rightMargin: 14 }
                    y: 10
                    spacing: 12
                    Repeater {
                        model: [
                            { title: "Avg", value: card.avgPing, full: 200, unit: " ms", level: card.pingLevel(card.avgPing) },
                            { title: "Jitter", value: card.jitter, full: 60, unit: " ms", level: card.jitter > 40 ? 1 : 0 },
                            { title: "Loss", value: NetworkData.loss, full: 100, unit: "%", level: NetworkData.loss > 5 ? (NetworkData.loss >= 20 ? 2 : 1) : 0 }
                        ]
                        Item {
                            id: stat
                            required property var modelData
                            width: 52; height: 42
                            Label { text: stat.modelData.title; font.pixelSize: 10 * Theme.fontScale }
                            CountText {
                                y: 14
                                width: parent.width
                                value: stat.modelData.value
                                format: v => Math.round(v) + stat.modelData.unit
                                font.pixelSize: 12 * Theme.fontScale
                                color: stat.modelData.level ? Theme.tint(stat.modelData.level, 0.3) : Theme.text
                                Behavior on color { ColorAnimation { duration: 300 } }
                            }
                            Rectangle {
                                y: 34
                                width: parent.width; height: 3; radius: 1.5
                                color: "#1AFFFFFF"
                                Rectangle {
                                    height: parent.height; radius: 1.5
                                    width: Math.max(3, parent.width * Math.min(1, stat.modelData.value / stat.modelData.full))
                                    gradient: Gradient {
                                        orientation: Gradient.Horizontal
                                        GradientStop { position: 0; color: Theme.tint(stat.modelData.level, 0) }
                                        GradientStop { position: 1; color: Theme.tint(stat.modelData.level, 1) }
                                    }
                                    Behavior on width { NumberAnimation { duration: 600; easing.type: Easing.OutCubic } }
                                }
                            }
                        }
                    }
                }

                Sparkline {
                    id: graph
                    x: 10; y: 62
                    width: parent.width - 20
                    height: 48
                    values: NetworkData.history
                    capacity: NetworkData.historyLength
                    minPeak: 50
                    from: Theme.tint(card.health, 0)
                    to: Theme.tint(card.health, 1)
                    running: card.active && card.tab === "status"
                }
            }

            // Details. Click a value to copy it.
            Grid {
                y: 312
                width: parent.width
                columns: 2
                spacing: 8
                Repeater {
                    model: 4
                    Rectangle {
                        id: tile
                        required property int index
                        readonly property var d: card.dev
                        readonly property bool wifi: d !== null && d.type === "wifi"
                        property bool copied: false
                        readonly property string title: ["IP address", "Gateway", "DNS", wifi ? "Signal" : "Link speed"][index]
                        readonly property string glyph: ["network", "router", "globe", wifi ? "wifi" : "ethernet"][index]
                        readonly property string value: {
                            if (!d || !d.connected) return "—"
                            if (index === 0) return d.ip || d.ip6 || "—"
                            if (index === 1) return d.gateway || "—"
                            if (index === 2) return d.dns[0] || "—"
                            if (!wifi) return d.speed > 0 ? d.speed + " Mb/s" : "—"
                            const n = NetworkData.activeNetwork
                            return n ? n.signal + "%, " + n.band : "—"
                        }
                        width: (parent.width - 8) / 2
                        height: 44
                        radius: 12
                        color: tap.containsMouse && index < 3 ? Theme.surfaceHover : Theme.surface
                        Behavior on color { ColorAnimation { duration: 140 } }

                        // A quick bloom when the value is copied.
                        Rectangle {
                            anchors.fill: parent
                            radius: parent.radius
                            opacity: tile.copied ? 1 : 0
                            Behavior on opacity { NumberAnimation { duration: tile.copied ? 80 : 700 } }
                            gradient: Gradient {
                                orientation: Gradient.Horizontal
                                GradientStop { position: 0; color: Theme.alpha(Theme.tint(0, 0), 0.30) }
                                GradientStop { position: 1; color: Theme.alpha(Theme.tint(0, 1), 0.12) }
                            }
                        }
                        Timer { id: copiedTimer; interval: 1100; onTriggered: tile.copied = false }

                        Rectangle {
                            x: 8
                            anchors.verticalCenter: parent.verticalCenter
                            width: 28; height: 28; radius: 9
                            color: "#12FFFFFF"
                            Icon {
                                anchors.centerIn: parent
                                name: tile.glyph
                                size: 14
                                color: Theme.textMuted
                                opacity: tile.copied ? 0 : 1
                                scale: tile.copied ? 0.5 : 1
                                Behavior on opacity { NumberAnimation { duration: 140 } }
                                Behavior on scale { NumberAnimation { duration: 220; easing.type: Easing.OutBack } }
                            }
                            Icon {
                                anchors.centerIn: parent
                                name: "check"
                                size: 14
                                color: Theme.tint(0, 0.2)
                                opacity: tile.copied ? 1 : 0
                                scale: tile.copied ? 1 : 0.4
                                Behavior on opacity { NumberAnimation { duration: 140 } }
                                Behavior on scale { NumberAnimation { duration: 260; easing.type: Easing.OutBack } }
                            }
                        }
                        Label { x: 44; y: 6; font.pixelSize: 10 * Theme.fontScale; width: parent.width - 52; text: tile.copied ? "Copied" : tile.title }
                        Label {
                            x: 44; y: 22
                            width: parent.width - 52
                            color: Theme.text
                            text: tile.value
                        }
                        MouseArea {
                            id: tap
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: tile.index < 3 ? Qt.PointingHandCursor : Qt.ArrowCursor
                            onClicked: {
                                if (tile.index > 2 || tile.value === "—")
                                    return
                                Quickshell.execDetached(["wl-copy", tile.value])
                                tile.copied = true
                                copiedTimer.restart()
                            }
                        }
                    }
                }
            }
        }

        // ------------------------------------------------------------- Wi-Fi
        Page {
            name: "wifi"
            order: 1

            Label {
                y: 8
                text: !NetworkData.wifiDevice ? "No Wi-Fi adapter found"
                    : NetworkData.wifiOn ? NetworkData.networks.length + " networks nearby" : "Wi-Fi is off"
            }
            IconButton {
                anchors { right: radio.left; rightMargin: 8 }
                size: 28; iconSize: 14
                icon: "retry"
                enabled: NetworkData.wifiOn && NetworkData.busy === ""
                spinning: NetworkData.busy === "Scanning"
                onClicked: NetworkData.act("Scanning", ["rescan"])
            }
            Toggle {
                id: radio
                y: 3
                anchors.right: parent.right
                on: NetworkData.wifiOn
                enabled: NetworkData.wifiDevice !== null && NetworkData.busy === ""
                onToggled: value => NetworkData.act(value ? "Turning Wi-Fi on" : "Turning Wi-Fi off", ["wifi", value ? "on" : "off"])
            }

            // A light sweeps along this line while the radio scans.
            Rectangle {
                id: sweepTrack
                y: 36
                width: parent.width
                height: 2
                radius: 1
                color: "#12FFFFFF"
                clip: true
                Rectangle {
                    id: sweep
                    width: 120
                    height: parent.height
                    opacity: NetworkData.busy === "Scanning" ? 1 : 0
                    Behavior on opacity { NumberAnimation { duration: 300 } }
                    gradient: Gradient {
                        orientation: Gradient.Horizontal
                        GradientStop { position: 0; color: Theme.alpha(Theme.tint(0, 0), 0) }
                        GradientStop { position: 0.5; color: Theme.tint(0, 0.5) }
                        GradientStop { position: 1; color: Theme.alpha(Theme.tint(0, 1), 0) }
                    }
                    NumberAnimation on x {
                        from: -120; to: sweepTrack.width
                        duration: 1100
                        loops: Animation.Infinite
                        running: NetworkData.busy === "Scanning" && card.active
                    }
                }
            }

            ListView {
                y: 46
                width: parent.width
                height: parent.height - 46
                clip: true
                spacing: 4
                boundsBehavior: Flickable.StopAtBounds
                // Keyed by name, so a refresh keeps rows, scrolling and typing.
                model: ScriptModel {
                    values: NetworkData.networks.map(n => n.ssid)
                }
                add: Transition {
                    ParallelAnimation {
                        NumberAnimation { property: "opacity"; from: 0; to: 1; duration: 260 }
                        NumberAnimation { property: "scale"; from: 0.94; to: 1; duration: 320; easing.type: Easing.OutCubic }
                    }
                }
                remove: Transition {
                    NumberAnimation { property: "opacity"; to: 0; duration: 180 }
                }
                move: Transition { NumberAnimation { property: "y"; duration: 340; easing.type: Easing.OutCubic } }
                displaced: Transition { NumberAnimation { property: "y"; duration: 340; easing.type: Easing.OutCubic } }

                delegate: Rectangle {
                    id: item
                    required property string modelData
                    readonly property var net: NetworkData.networks.find(n => n.ssid === modelData)
                        || ({ ssid: modelData, signal: 0, security: "", uuid: "", band: "", active: false })
                    readonly property bool asking: card.openSsid === net.ssid
                    readonly property bool joining: NetworkData.busy === "Connecting to " + net.ssid
                    function join(password) {
                        card.openSsid = ""
                        NetworkData.act("Connecting to " + net.ssid,
                            ["wifi-connect", NetworkData.wifiDevice.name, net.ssid, net.security], password)
                    }
                    width: ListView.view.width
                    height: asking ? 96 : 52
                    radius: 13
                    clip: true
                    color: hover.hovered ? Theme.surfaceHover : Theme.surface
                    Behavior on height { NumberAnimation { duration: 260; easing.type: Easing.OutCubic } }
                    Behavior on color { ColorAnimation { duration: 160 } }
                    HoverHandler { id: hover }

                    // The connected network: teal wash and an accent bar.
                    Rectangle {
                        anchors.fill: parent
                        opacity: item.net.active ? 1 : 0
                        Behavior on opacity { NumberAnimation { duration: 300 } }
                        gradient: Gradient {
                            orientation: Gradient.Horizontal
                            GradientStop { position: 0; color: Theme.alpha(Theme.tint(0, 0), 0.16) }
                            GradientStop { position: 0.7; color: Theme.alpha(Theme.tint(0, 1), 0) }
                        }
                    }
                    Rectangle {
                        y: item.net.active ? 12 : 26
                        width: 3
                        height: item.net.active ? 28 : 0
                        radius: 1.5
                        gradient: Gradient {
                            GradientStop { position: 0; color: Theme.tint(0, 0) }
                            GradientStop { position: 1; color: Theme.tint(0, 1) }
                        }
                        Behavior on y { NumberAnimation { duration: 260; easing.type: Easing.OutCubic } }
                        Behavior on height { NumberAnimation { duration: 260; easing.type: Easing.OutCubic } }
                    }
                    // Shimmer while joining.
                    Rectangle {
                        id: shimmer
                        width: 110
                        height: 52
                        opacity: item.joining ? 1 : 0
                        Behavior on opacity { NumberAnimation { duration: 200 } }
                        gradient: Gradient {
                            orientation: Gradient.Horizontal
                            GradientStop { position: 0; color: "#00FFFFFF" }
                            GradientStop { position: 0.5; color: "#1CFFFFFF" }
                            GradientStop { position: 1; color: "#00FFFFFF" }
                        }
                        NumberAnimation on x {
                            from: -110; to: item.width
                            duration: 1000
                            loops: Animation.Infinite
                            running: item.joining && card.active
                        }
                    }

                    MouseArea {
                        width: parent.width
                        height: 52
                        cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            const n = item.net
                            if (n.active)
                                NetworkData.act("Disconnecting", ["device", "down", NetworkData.wifiDevice.name])
                            else if (n.uuid || !n.security)
                                item.join("")
                            else
                                card.openSsid = item.asking ? "" : n.ssid
                        }
                    }

                    SignalBars {
                        x: 16; y: 17
                        strength: item.net.signal
                        lit: item.net.active
                    }
                    Label { x: 52; y: 9; width: parent.width - 52 - 56; color: Theme.text; font.pixelSize: 13 * Theme.fontScale; text: item.net.ssid }
                    Row {
                        x: 52; y: 29
                        spacing: 6
                        Label {
                            anchors.verticalCenter: parent.verticalCenter
                            width: 68   // fixed, so the band tag never slides
                            font.pixelSize: 10 * Theme.fontScale
                            color: item.net.active ? Theme.tint(0, 0.25) : Theme.textMuted
                            text: item.joining ? "Connecting…" : item.net.active ? "Connected" : item.net.uuid ? "Saved" : item.net.security || "Open"
                        }
                        Tag {
                            visible: item.net.band !== ""
                            anchors.verticalCenter: parent.verticalCenter
                            text: item.net.band
                            ink: item.net.band === "2.4 GHz" ? Theme.textMuted : Theme.tint(0, 0.2)
                        }
                    }
                    Icon {
                        anchors { right: parent.right; rightMargin: 18 }
                        y: 19
                        name: "lock"; size: 13
                        color: Theme.textMuted
                        opacity: item.net.security !== "" && !forget.visible && !item.joining ? 1 : 0
                        Behavior on opacity { NumberAnimation { duration: 160 } }
                    }
                    Icon {
                        anchors { right: parent.right; rightMargin: 17 }
                        y: 18
                        name: "spinner"; size: 15
                        color: Theme.tint(0, 0.2)
                        opacity: item.joining ? 1 : 0
                        Behavior on opacity { NumberAnimation { duration: 160 } }
                        RotationAnimation on rotation {
                            from: 0; to: 360; duration: 900; loops: Animation.Infinite
                            running: item.joining
                        }
                    }
                    IconButton {
                        id: forget
                        anchors { right: parent.right; rightMargin: 10 }
                        y: 12
                        size: 28; iconSize: 14
                        icon: "trash"
                        visible: item.net.uuid !== "" && hover.hovered && !item.joining
                        onClicked: NetworkData.act("Forgetting " + item.net.ssid, ["forget", item.net.uuid])
                    }
                    Rectangle {
                        x: 12; y: 56
                        width: parent.width - 24
                        height: 30
                        radius: 9
                        color: "#14FFFFFF"
                        opacity: item.asking ? 1 : 0
                        visible: opacity > 0.01
                        Behavior on opacity { NumberAnimation { duration: 220 } }
                        TextInput {
                            id: password
                            anchors { fill: parent; leftMargin: 10; rightMargin: 10 }
                            verticalAlignment: TextInput.AlignVCenter
                            echoMode: TextInput.Password
                            color: Theme.text
                            font.family: Theme.font
                            font.pixelSize: 12 * Theme.fontScale
                            clip: true
                            onActiveFocusChanged: card.passwordFocused = activeFocus
                            Component.onDestruction: if (activeFocus) card.passwordFocused = false
                            onAccepted: if (text.length >= 8) item.join(text)
                            Keys.onEscapePressed: card.openSsid = ""
                        }
                        Label {
                            x: 10
                            anchors.verticalCenter: parent.verticalCenter
                            visible: password.text === ""
                            text: "Password, then Enter"
                        }
                    }
                    onAskingChanged: {
                        password.text = ""
                        if (asking) password.forceActiveFocus()
                        else password.focus = false
                    }
                }
            }
        }

        // ------------------------------------------------------------- Usage
        Page {
            name: "usage"
            order: 2
            UsagePage {
                id: usage
                anchors.fill: parent
                shown: card.active && card.tab === "usage"
            }
        }

        // --------------------------------------------------------------- DNS
        Page {
            name: "dns"
            order: 3

            Label {
                width: parent.width
                text: card.dev && card.dev.connected ? "For " + card.dev.connection + " (" + card.dev.name + ")" : "Connect first to change DNS"
            }
            Grid {
                y: 24
                width: parent.width
                columns: 2
                spacing: 8
                Repeater {
                    model: [{ id: "auto", label: "Automatic", sub: "From your router", glyph: "router", a: "#67E8CF", b: "#6D7DF5" },
                            { id: "cloudflare", label: "Cloudflare", sub: "1.1.1.1", glyph: "globe", a: "#FFD29A", b: "#F08A4B" },
                            { id: "google", label: "Google", sub: "8.8.8.8", glyph: "globe", a: "#8EC5FF", b: "#4F7DF0" },
                            { id: "custom", label: "Custom", sub: "Your own servers", glyph: "sliders", a: "#F0ABFC", b: "#8B5CF6" }]
                    Rectangle {
                        id: choice
                        required property var modelData
                        readonly property bool on: card.dnsChoice === modelData.id
                        readonly property bool inUse: card.dev !== null && card.dev.dnsMode === modelData.id
                        width: (parent.width - 8) / 2
                        height: 70
                        radius: 14
                        color: area.containsMouse && !on ? Theme.surfaceHover : Theme.surface
                        scale: area.pressed ? 0.98 : 1
                        Behavior on color { ColorAnimation { duration: 180 } }
                        Behavior on scale { NumberAnimation { duration: 90 } }

                        // Gradient outline: a gradient rectangle with a
                        // surface-coloured one inset on top of it.
                        Rectangle {
                            anchors.fill: parent
                            radius: parent.radius
                            opacity: choice.on ? 1 : 0
                            Behavior on opacity { NumberAnimation { duration: 240 } }
                            gradient: Gradient {
                                orientation: Gradient.Horizontal
                                GradientStop { position: 0; color: choice.modelData.a }
                                GradientStop { position: 1; color: choice.modelData.b }
                            }
                            Rectangle {
                                anchors { fill: parent; margins: 1.5 }
                                radius: parent.radius - 1.5
                                color: "#262629"
                                Rectangle {
                                    anchors.fill: parent
                                    radius: parent.radius
                                    gradient: Gradient {
                                        orientation: Gradient.Horizontal
                                        GradientStop { position: 0; color: Theme.alpha(choice.modelData.a, 0.14) }
                                        GradientStop { position: 1; color: Theme.alpha(choice.modelData.b, 0.04) }
                                    }
                                }
                            }
                        }

                        Rectangle {
                            x: 12
                            anchors.verticalCenter: parent.verticalCenter
                            width: 36; height: 36; radius: 12
                            gradient: Gradient {
                                GradientStop { position: 0; color: choice.modelData.a }
                                GradientStop { position: 1; color: choice.modelData.b }
                            }
                            Icon {
                                anchors.centerIn: parent
                                name: choice.modelData.glyph
                                size: 18
                                strokeWidth: 2.2
                                color: "#FFFFFF"
                                scale: choice.on ? 1.12 : 1
                                Behavior on scale { NumberAnimation { duration: 320; easing.type: Easing.OutBack } }
                            }
                        }
                        Label { x: 58; y: 17; width: parent.width - 58 - 30; color: Theme.text; font.pixelSize: 13 * Theme.fontScale; text: choice.modelData.label }
                        Label { x: 58; y: 37; width: parent.width - 58 - 10; font.pixelSize: 10 * Theme.fontScale; text: choice.modelData.sub }

                        // Applied marker: a soft dot, so you can tell what is
                        // in use from what is merely selected.
                        Rectangle {
                            anchors { right: parent.right; rightMargin: 12 }
                            y: 13
                            width: 8; height: 8; radius: 4
                            color: Theme.tint(0, 0.2)
                            opacity: choice.inUse ? 1 : 0
                            scale: choice.inUse ? 1 : 0.2
                            Behavior on opacity { NumberAnimation { duration: 240 } }
                            Behavior on scale { NumberAnimation { duration: 320; easing.type: Easing.OutBack } }
                        }
                        MouseArea {
                            id: area
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: card.dnsChoice = choice.modelData.id
                        }
                    }
                }
            }
            Column {
                y: 186
                width: parent.width
                spacing: 8
                enabled: card.dnsChoice === "custom"
                opacity: enabled ? 1 : 0.35
                Behavior on opacity { NumberAnimation { duration: 220 } }
                DnsField { id: dns1; hint: "Primary server"; KeyNavigation.tab: dns2 }
                DnsField { id: dns2; hint: "Secondary server (optional)" }
            }
            GradientButton {
                y: 276
                width: parent.width
                height: 40
                label: NetworkData.busy === "Applying DNS" ? "Applying…" : card.dnsDirty ? "Apply DNS" : "Applied"
                icon: card.dnsDirty || NetworkData.busy === "Applying DNS" ? "" : "check"
                busy: NetworkData.busy === "Applying DNS"
                enabled: NetworkData.busy === "" && card.dev !== null && card.dev.connected
                    && card.dnsDirty && (card.dnsChoice !== "custom" || card.customValid)
                onClicked: {
                    const custom = card.dnsChoice === "custom" ? card.customList : []
                    NetworkData.act("Applying DNS", ["dns", card.dev.uuid, card.dev.name, card.dnsChoice].concat(custom))
                }
            }

            // What the system resolves with right now, each server tinted by
            // its provider.
            Label { y: 330; text: "In use now" }
            Flow {
                y: 350
                width: parent.width
                height: 28
                spacing: 6
                clip: true
                Repeater {
                    model: card.dev && card.dev.dns ? card.dev.dns : []
                    Rectangle {
                        id: server
                        required property string modelData
                        readonly property var tone: card.providerTone(modelData)
                        height: 26
                        width: serverText.implicitWidth + 32
                        radius: 9
                        color: Theme.surface
                        Rectangle {
                            x: 10
                            anchors.verticalCenter: parent.verticalCenter
                            width: 7; height: 7; radius: 3.5
                            gradient: Gradient {
                                GradientStop { position: 0; color: server.tone[0] }
                                GradientStop { position: 1; color: server.tone[1] }
                            }
                        }
                        Text {
                            id: serverText
                            x: 24
                            anchors.verticalCenter: parent.verticalCenter
                            text: server.modelData
                            color: Theme.text
                            font.family: Theme.font
                            font.pixelSize: 11 * Theme.fontScale
                        }
                    }
                }
            }
            Row {
                y: 382
                spacing: 6
                opacity: NetworkData.vpn ? 1 : 0
                Behavior on opacity { NumberAnimation { duration: 300 } }
                Icon { name: "shield"; size: 12; color: Theme.tint(0, 0.2) }
                Label { text: "A VPN is up and may use its own DNS." }
            }
        }
    }

    // Errors rise over the bottom edge, so nothing else moves.
    Rectangle {
        id: toast
        anchors { left: parent.left; right: parent.right; margins: 12 }
        height: 44
        y: NetworkData.error !== "" ? parent.height - height - 12 : parent.height
        radius: 12
        color: "#3A1F26"
        border.width: 1
        border.color: Theme.alpha(Theme.tint(2, 0.2), 0.35)
        opacity: NetworkData.error !== "" ? 1 : 0
        visible: opacity > 0.01
        Behavior on opacity { NumberAnimation { duration: 220 } }
        Behavior on y { NumberAnimation { duration: 320; easing.type: Easing.OutCubic } }
        // Keep the last message while the toast slides away.
        property string last: ""
        Connections {
            target: NetworkData
            function onErrorChanged() { if (NetworkData.error !== "") toast.last = NetworkData.error }
        }
        Rectangle {
            x: 10
            anchors.verticalCenter: parent.verticalCenter
            width: 26; height: 26; radius: 9
            gradient: Gradient {
                GradientStop { position: 0; color: Theme.tint(2, 0) }
                GradientStop { position: 1; color: Theme.tint(2, 1) }
            }
            Icon { anchors.centerIn: parent; name: "close"; size: 13; strokeWidth: 2.4; color: "#FFFFFF" }
        }
        Label {
            anchors { fill: parent; leftMargin: 46; rightMargin: 12 }
            verticalAlignment: Text.AlignVCenter
            wrapMode: Text.WordWrap
            maximumLineCount: 2
            color: Theme.text
            text: toast.last
        }
        MouseArea { anchors.fill: parent; onClicked: NetworkData.error = "" }
    }
}
