import Quickshell
import Quickshell.Io
import QtQuick
import QtQuick.Shapes
import "../../common"
import "../network"

// VPN manager: connection and its health, servers (OpenVPN and WireGuard),
// the kill switch and split tunnelling.
//
// Like the network card, nothing here changes size or position when data
// arrives. Every text sits in a box of fixed width, rows and panels slide to
// their new places, and opacity and colour do the talking.
Rectangle {
    id: card

    property bool active: false
    property string tab: "status"
    property string splitTab: "networks"
    property string authUuid: ""          // server asking for a user name and password
    property string removeUuid: ""        // server waiting for the remove confirmation
    property bool importOpen: false
    property bool proxyAdd: false
    property string proxyKind: "socks5"
    property int editingCount: 0
    property real now: Date.now() / 1000

    // The native "Choose a VPN config" dialog is open.
    readonly property bool browsing: browseProc.running
    readonly property bool typing: active && (editingCount > 0 || browseProc.running)
    readonly property var tabs: ["status", "servers", "shield", "split"]
    readonly property int tabOrder: tabs.indexOf(tab)
    readonly property int splitOrder: splitTab === "networks" ? 0 : splitTab === "lists" ? 1 : 2
    readonly property int level: VpnData.health
    readonly property bool off: !VpnData.connected && !VpnData.connecting
        && !VpnData.blocking && !VpnData.dropped
    readonly property var d: VpnData.data
    readonly property var geo: VpnData.geo
    readonly property bool splitUsed: VpnData.rules.length > 0 || VpnData.domains.length > 0
        || VpnData.lists.some(l => l.enabled && (l.rules > 0 || l.domains > 0))
    readonly property string splitMode: VpnData.splitModes[splitTab] || "off"
    readonly property bool helperWanted: VpnData.settings.killswitch !== "off"
        || splitUsed || VpnData.apps.length > 0
        || VpnData.profiles.some(p => p.type === "socks5" || p.type === "https")
    readonly property bool helperNotice: helperWanted
        && (!VpnData.data.helper || VpnData.data.helperCurrent === false
            || VpnData.data.fwError !== "")
    signal closeRequested()

    implicitWidth: 400
    // Give the pages a little more vertical room. Their scrollable content
    // grows with this value, so the extra height is useful rather than blank.
    readonly property real pageHeight: 460
    readonly property real contentExtra: pageHeight - 420
    readonly property real baseHeight: 120 + pageHeight
    // The error panel opens under the card and the popup grows with it.
    readonly property real errorExtra: errorPanel.open ? errorPanel.height + 8 : 0
    implicitHeight: baseHeight + errorExtra
    radius: 18
    color: Theme.bg

    // Ping statistics over the samples that answered.
    readonly property var answered: VpnData.history.filter(v => v !== null)
    readonly property real avgPing: answered.length ? answered.reduce((a, b) => a + b, 0) / answered.length : 0
    readonly property real jitter: {
        if (answered.length < 2) return 0
        let sum = 0
        for (let i = 1; i < answered.length; i++)
            sum += Math.abs(answered[i] - answered[i - 1])
        return sum / (answered.length - 1)
    }

    function reset() {
        tab = "status"
        splitTab = "networks"
        authUuid = ""
        removeUuid = ""
        importOpen = false
        proxyAdd = false
        proxyKind = "socks5"
    }
    function pingLevel(ms) {
        return ms === null || ms === undefined ? 2 : ms > 200 ? 1 : 0
    }
    function ms(v) {
        return v === null || v === undefined ? "lost" : Math.round(v) + " ms"
    }
    function two(n) { return (n < 10 ? "0" : "") + n }
    function uptime(since) {
        if (!since) return "-"
        const t = Math.max(0, Math.floor(now - since))
        return Math.floor(t / 3600) + "h " + two(Math.floor(t % 3600 / 60)) + "m " + two(t % 60) + "s"
    }
    function validCidr(s) {
        const m = /^([^\/]+)(?:\/(\d{1,3}))?$/.exec(s)
        if (!m) return false
        const p = m[2] === undefined ? -1 : Number(m[2])
        const v4 = /^(\d{1,3})\.(\d{1,3})\.(\d{1,3})\.(\d{1,3})$/.exec(m[1])
        if (v4)
            return v4.slice(1).every(o => Number(o) <= 255) && p <= 32 && p !== 0
        return /^[0-9a-fA-F:]+$/.test(m[1]) && m[1].indexOf(":") >= 0 && p <= 128 && p !== 0
    }
    // A site name such as example.com or https://www.example.com/page.
    function validSite(s) {
        return /^(?:[a-z][a-z0-9+.-]*:\/\/)?(?:\*\.)?(?:[a-z0-9_-]+\.)+[a-z0-9-]{2,}(?::\d+)?(?:[\/?#].*)?$/i.test(s)
            && !/^[\d.\/:]+$/.test(s)
    }
    function protocol(p) {
        return p.type === "wireguard" ? "WireGuard"
            : p.type === "socks5" ? "SOCKS5"
            : p.type === "https" ? "HTTPS CONNECT"
            : "OpenVPN"
    }
    function validListUrl(s) {
        return /^https?:\/\/\S+$/i.test(s)
    }
    function listName(url) {
        const m = /^[a-z][a-z0-9+.-]*:\/\/([^\/]+)(?:\/(.*))?$/i.exec(url)
        if (!m) return url
        const parts = (m[2] || "").split("/").filter(x => x.length > 0)
        return parts.length ? parts[parts.length - 1] : m[1]
    }
    function listWhen(ts) {
        if (!ts) return "not updated"
        const now = d && d.now ? d.now : Date.now() / 1000
        const age = Math.max(0, now - ts)
        if (age < 60) return "just now"
        if (age < 3600) return Math.floor(age / 60) + "m ago"
        if (age < 86400) return Math.floor(age / 3600) + "h ago"
        return Math.floor(age / 86400) + "d ago"
    }
    function listSummary(item) {
        if (item.error) return item.error
        const parts = []
        if (item.rules > 0) parts.push(item.rules + (item.rules === 1 ? " network" : " networks"))
        if (item.domains > 0) parts.push(item.domains + (item.domains === 1 ? " site" : " sites"))
        if (item.skipped > 0) parts.push(item.skipped + " skipped")
        return (parts.length ? parts.join(", ") : "No entries") + "  ·  " + listWhen(item.updated)
    }

    readonly property string statusLine: {
        if (VpnData.error !== "") return VpnData.errorTitle
        if (VpnData.busy !== "") return VpnData.busy + "..."
        if (VpnData.connected)
            return (VpnData.activeProfile && (VpnData.activeProfile.type === "socks5" || VpnData.activeProfile.type === "https")
                ? "Proxy protected" : VpnData.verified ? "Protected" : "Checking the tunnel")
                + (geo.country ? "  " + geo.country : "")
        if (d.proxy && d.proxy.error) return "Proxy blocked: " + d.proxy.error
        if (VpnData.connecting) return "Connecting..."
        if (VpnData.blocking) return "Kill switch is holding traffic"
        if (VpnData.dropped) return d.reconnecting ? "Connection lost, retrying" : "Connection lost"
        return "Not protected"
    }

    onImportOpenChanged: {
        if (!importOpen) {
            proxyUserField.text = ""
            proxyPassField.text = ""
        }
    }
    onActiveChanged: {
        VpnData.active = active
        UsageData.active = active
        if (!active) {
            authUuid = ""
            removeUuid = ""
        }
    }
    Timer {
        interval: 1000
        repeat: true
        running: card.active && VpnData.connected && card.tab === "status"
        triggeredOnStart: true
        onTriggered: card.now = Date.now() / 1000
    }

    Keys.onEscapePressed: closeRequested()

    Process {
        id: browseProc
        // kdialog is used only when zenity is missing, so cancelling one
        // chooser does not open the other.
        command: ["sh", "-c", "if command -v zenity >/dev/null 2>&1; then"
            + " exec zenity --file-selection --title='Choose a VPN config' 2>/dev/null;"
            + " else exec kdialog --getopenfilename \"$HOME\" '*.ovpn *.conf' 2>/dev/null; fi"]
        stdout: StdioCollector {
            onStreamFinished: {
                const p = text.trim()
                if (p !== "")
                    importPathField.text = p
            }
        }
    }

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

    // The same, for the three parts of the split page. They sit side by side
    // in a clipped strip and slide horizontally in the direction of travel.
    component SubPage: Item {
        required property string name
        required property int order
        readonly property bool on: card.splitTab === name
        width: parent.width
        height: parent.height
        x: on ? 0 : order < card.splitOrder ? -width : width
        enabled: on
        Behavior on x { NumberAnimation { duration: 360; easing.type: Easing.OutCubic } }
    }

    // A one line text field.
    component Field: Rectangle {
        id: field
        property string hint
        property alias text: input.text
        property bool secret: false
        property bool bad: false
        readonly property string value: input.text.trim()
        readonly property bool editing: input.activeFocus
        signal accepted()
        function release() { input.focus = false }
        function grab() { input.forceActiveFocus() }
        // The popup is a layer-shell surface, where Qt's own clipboard
        // paste often gets nothing. wl-paste reads it directly instead.
        function paste() { if (!pasteProc.running) pasteProc.running = true }
        function insertText(t) {
            const clean = t.replace(/[\r\n]+/g, "")
            if (clean === "")
                return
            if (input.selectedText !== "")
                input.remove(input.selectionStart, input.selectionEnd)
            input.insert(input.cursorPosition, clean)
        }
        width: parent.width
        height: 36
        radius: 10
        color: Theme.surface
        border.width: 1
        border.color: bad ? Theme.alpha(Theme.tint(2, 0.3), 0.8) : "transparent"
        Behavior on border.color { ColorAnimation { duration: 200 } }
        onEditingChanged: card.editingCount = Math.max(0, card.editingCount + (editing ? 1 : -1))
        Component.onDestruction: if (editing) card.editingCount = Math.max(0, card.editingCount - 1)
        TextInput {
            id: input
            anchors { fill: parent; leftMargin: 12; rightMargin: 12 }
            verticalAlignment: TextInput.AlignVCenter
            echoMode: field.secret ? TextInput.Password : TextInput.Normal
            color: Theme.text
            font.family: Theme.font
            font.pixelSize: 12 * Theme.fontScale
            clip: true
            selectByMouse: true
            onAccepted: field.accepted()
            Keys.onEscapePressed: field.release()
            Keys.onPressed: event => {
                const ctrl = (event.modifiers & Qt.ControlModifier) !== 0
                // 55 is the physical V key, so Ctrl+V also works on a
                // keyboard layout that has no Latin V.
                if (event.matches(StandardKey.Paste) || (ctrl && (event.key === Qt.Key_V || event.nativeScanCode === 55))
                        || (event.key === Qt.Key_Insert && (event.modifiers & Qt.ShiftModifier))) {
                    event.accepted = true
                    field.paste()
                }
            }
        }
        Process {
            id: pasteProc
            command: ["wl-paste", "--no-newline"]
            stdout: StdioCollector {
                onStreamFinished: field.insertText(text)
            }
            // Nothing from wl-paste: let Qt try its own paste.
            onExited: code => { if (code !== 0) input.paste() }
        }
        Label {
            x: 12
            anchors.verticalCenter: parent.verticalCenter
            width: parent.width - 24
            visible: field.value === "" && !input.activeFocus
            text: field.hint
        }
    }

    // A composer-style input: a type glyph, the text, an optional quick
    // action and a submit button that morphs from plus to an arrow when there
    // is something ready to add. Height stays fixed, so focus, errors and
    // typing only change colours and small scales, never the layout.
    component AddBar: Item {
        id: bar
        property string hint: ""
        property string glyph: "plus"
        property bool bad: false
        property string chip: ""
        readonly property alias text: input.text
        readonly property string value: input.text.trim()
        readonly property bool editing: input.activeFocus
        readonly property bool ready: value !== "" && !bad && VpnData.busy === ""
        readonly property bool hovered: barMouse.containsMouse
        // Space kept free at the right for the quick chip and submit button.
        readonly property real rightRoom: bar.chip !== "" ? 90 : 42
        signal submitted(string value)
        signal chipClicked()
        function release() { input.focus = false }
        function grab() { input.forceActiveFocus() }
        function insertText(t) {
            const clean = t.replace(/[\r\n]+/g, "")
            if (clean === "")
                return
            if (input.selectedText !== "")
                input.remove(input.selectionStart, input.selectionEnd)
            input.insert(input.cursorPosition, clean)
        }
        function paste() { if (!pasteProc.running) pasteProc.running = true }
        function submit() {
            const v = value
            if (v === "" || bad || VpnData.busy !== "")
                return
            // `text` is a read-only alias, so the field is cleared through
            // the input itself. Assigning to the alias threw an error before
            // `submitted` could fire, which made the add button do nothing.
            input.text = ""
            submitted(v)
        }
        width: parent.width
        height: 42

        // Soft halo behind the field while typing or when the input is wrong.
        Rectangle {
            anchors.fill: parent
            anchors.margins: -3
            radius: 17
            color: bar.bad ? Theme.alpha(Theme.tint(2, 0.2), 0.12)
                : Theme.alpha(Theme.accent, 0.12)
            opacity: bar.bad || bar.editing ? 1 : 0
            Behavior on opacity { NumberAnimation { duration: 220; easing.type: Easing.OutCubic } }
            Behavior on color { ColorAnimation { duration: 180 } }
        }

        Rectangle {
            id: shell
            anchors.fill: parent
            radius: 14
            color: bar.bad ? "#14FFFFFF"
                : bar.editing ? "#1EFFFFFF"
                : bar.hovered ? "#18FFFFFF" : Theme.surface
            border.width: 1
            border.color: bar.bad ? Theme.alpha(Theme.tint(2, 0.3), 0.8)
                : bar.editing ? Theme.alpha(Theme.accent, 0.65)
                : bar.hovered ? "#2AFFFFFF" : "#14FFFFFF"
            Behavior on color { ColorAnimation { duration: 170 } }
            Behavior on border.color { ColorAnimation { duration: 180 } }

            Rectangle {
                anchors.fill: parent
                radius: parent.radius
                opacity: bar.editing ? 1 : 0
                Behavior on opacity { NumberAnimation { duration: 220 } }
                gradient: Gradient {
                    orientation: Gradient.Horizontal
                    GradientStop { position: 0; color: Theme.alpha(Theme.accent, 0.14) }
                    GradientStop { position: 0.55; color: "#00FFFFFF" }
                }
            }
        }

        // Clicking the blank space in the field focuses the text like a
        // native composer; child controls sit above and keep their own clicks.
        MouseArea {
            id: barMouse
            anchors.fill: parent
            hoverEnabled: true
            acceptedButtons: Qt.LeftButton
            cursorShape: Qt.IBeamCursor
            onClicked: input.forceActiveFocus()
        }

        Rectangle {
            id: lead
            x: 7
            anchors.verticalCenter: parent.verticalCenter
            width: 28; height: 28; radius: 9
            color: bar.bad ? Theme.alpha(Theme.tint(2, 0.2), 0.16)
                : bar.editing || bar.ready ? Theme.alpha(Theme.accent, 0.22)
                : "#14FFFFFF"
            scale: bar.editing ? 1.04 : 1
            Behavior on color { ColorAnimation { duration: 180 } }
            Behavior on scale { NumberAnimation { duration: 200; easing.type: Easing.OutCubic } }
            Icon {
                anchors.centerIn: parent
                name: bar.glyph
                size: 14
                strokeWidth: 2.1
                color: bar.bad ? Theme.tint(2, 0.3)
                    : bar.editing || bar.ready ? "#8CC8FF" : Theme.textMuted
                Behavior on color { ColorAnimation { duration: 180 } }
            }
        }

        TextInput {
            id: input
            anchors {
                left: lead.right
                leftMargin: 9
                right: parent.right
                rightMargin: bar.rightRoom
                verticalCenter: parent.verticalCenter
            }
            height: parent.height
            verticalAlignment: TextInput.AlignVCenter
            color: Theme.text
            selectionColor: Theme.accent
            selectedTextColor: "#FFFFFF"
            font.family: Theme.font
            font.pixelSize: 12 * Theme.fontScale
            clip: true
            selectByMouse: true
            onAccepted: { if (bar.ready) bar.submit() }
            Keys.onEscapePressed: bar.release()
            Keys.onPressed: event => {
                const ctrl = (event.modifiers & Qt.ControlModifier) !== 0
                if (event.matches(StandardKey.Paste) || (ctrl && (event.key === Qt.Key_V || event.nativeScanCode === 55))
                        || (event.key === Qt.Key_Insert && (event.modifiers & Qt.ShiftModifier))) {
                    event.accepted = true
                    bar.paste()
                }
            }
        }
        Label {
            x: 44
            anchors.verticalCenter: parent.verticalCenter
            width: parent.width - x - bar.rightRoom
            opacity: bar.value === "" ? (bar.editing ? 0.65 : 1) : 0
            visible: opacity > 0.01
            Behavior on opacity { NumberAnimation { duration: 160 } }
            text: bar.hint
        }

        Rectangle {
            id: quick
            visible: bar.chip !== ""
            anchors { right: parent.right; rightMargin: 42; verticalCenter: parent.verticalCenter }
            width: chipText.implicitWidth + 18
            height: 26
            radius: 9
            color: chipMouse.pressed ? "#2EFFFFFF"
                : chipMouse.containsMouse ? "#26FFFFFF" : "#16FFFFFF"
            border.width: 1
            border.color: chipMouse.containsMouse ? "#30FFFFFF" : "#18FFFFFF"
            scale: chipMouse.pressed ? 0.94 : 1
            Behavior on color { ColorAnimation { duration: 140 } }
            Behavior on border.color { ColorAnimation { duration: 140 } }
            Behavior on scale { NumberAnimation { duration: 110 } }
            Text {
                id: chipText
                anchors.centerIn: parent
                text: bar.chip
                color: chipMouse.containsMouse ? Theme.text : Theme.textMuted
                font.family: Theme.font
                font.pixelSize: 9 * Theme.fontScale
                font.weight: Font.DemiBold
                font.letterSpacing: 0.4
                Behavior on color { ColorAnimation { duration: 140 } }
            }
            MouseArea {
                id: chipMouse
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: bar.chipClicked()
            }
        }

        Item {
            id: addButton
            anchors { right: parent.right; rightMargin: 5; verticalCenter: parent.verticalCenter }
            width: 32; height: 32
            opacity: bar.ready ? 1 : 0.62
            scale: addMouse.pressed && bar.ready ? 0.9
                : addMouse.containsMouse && bar.ready ? 1.05 : 1
            Behavior on opacity { NumberAnimation { duration: 180 } }
            Behavior on scale { NumberAnimation { duration: 140; easing.type: Easing.OutCubic } }

            // A soft glow grows behind the button once the field is ready.
            Rectangle {
                anchors.centerIn: parent
                width: 36; height: 36; radius: 18
                color: Theme.alpha(Theme.accent, 0.24)
                opacity: bar.ready ? 1 : 0
                scale: bar.ready ? 1 : 0.7
                Behavior on opacity { NumberAnimation { duration: 220 } }
                Behavior on scale { NumberAnimation { duration: 260; easing.type: Easing.OutCubic } }
            }
            Rectangle {
                anchors.fill: parent
                radius: 11
                color: addMouse.containsMouse ? "#20FFFFFF" : "#14FFFFFF"
                border.width: 1
                border.color: "#1AFFFFFF"
                Behavior on color { ColorAnimation { duration: 180 } }
            }
            Rectangle {
                anchors.fill: parent
                radius: 11
                opacity: bar.ready ? 1 : 0
                Behavior on opacity { NumberAnimation { duration: 220 } }
                gradient: Gradient {
                    orientation: Gradient.Horizontal
                    GradientStop { position: 0; color: "#2AA7FF" }
                    GradientStop { position: 1; color: Theme.tint(0, 1) }
                }
            }
            Icon {
                anchors.centerIn: parent
                name: "plus"
                size: 16
                strokeWidth: 2.3
                color: Theme.textMuted
                opacity: bar.ready ? 0 : 1
                rotation: bar.ready ? 45 : 0
                scale: bar.ready ? 0.6 : 1
                Behavior on opacity { NumberAnimation { duration: 150 } }
                Behavior on rotation { NumberAnimation { duration: 240; easing.type: Easing.OutCubic } }
                Behavior on scale { NumberAnimation { duration: 240; easing.type: Easing.OutCubic } }
            }
            Icon {
                anchors.centerIn: parent
                name: "arrowup"
                size: 15
                strokeWidth: 2.4
                color: "#FFFFFF"
                opacity: bar.ready ? 1 : 0
                rotation: bar.ready ? 0 : -45
                scale: bar.ready ? 1 : 0.55
                Behavior on opacity { NumberAnimation { duration: 160 } }
                Behavior on rotation { NumberAnimation { duration: 240; easing.type: Easing.OutCubic } }
                Behavior on scale { NumberAnimation { duration: 240; easing.type: Easing.OutCubic } }
            }
            MouseArea {
                id: addMouse
                anchors.fill: parent
                hoverEnabled: true
                enabled: bar.ready
                cursorShape: bar.ready ? Qt.PointingHandCursor : Qt.ArrowCursor
                onClicked: bar.submit()
            }
        }
        Process {
            id: pasteProc
            command: ["wl-paste", "--no-newline"]
            stdout: StdioCollector {
                onStreamFinished: bar.insertText(text)
            }
            // Nothing from wl-paste: let Qt try its own paste.
            onExited: code => { if (code !== 0) input.paste() }
        }
    }

    // A soft empty state that fades in when a split list has no rows.
    component EmptyState: Item {
        id: empty
        property string glyph: "network"
        property string title: ""
        property string hint: ""
        property bool shown: false
        width: 320
        height: 88
        anchors.centerIn: parent
        opacity: shown ? 1 : 0
        visible: opacity > 0.01
        scale: shown ? 1 : 0.96
        Behavior on opacity { NumberAnimation { duration: 240 } }
        Behavior on scale { NumberAnimation { duration: 280; easing.type: Easing.OutCubic } }

        Rectangle {
            anchors.horizontalCenter: parent.horizontalCenter
            width: 42; height: 42; radius: 21
            color: "#12FFFFFF"
            border.width: 1
            border.color: "#18FFFFFF"
            Icon { anchors.centerIn: parent; name: empty.glyph; size: 19; color: Theme.textMuted }
        }
        Label {
            anchors.horizontalCenter: parent.horizontalCenter
            y: 50
            font.pixelSize: 11 * Theme.fontScale
            color: Theme.textMuted
            text: empty.title
        }
        Label {
            anchors.horizontalCenter: parent.horizontalCenter
            y: 68
            width: parent.width
            horizontalAlignment: Text.AlignHCenter
            font.pixelSize: 10 * Theme.fontScale
            opacity: 0.8
            text: empty.hint
        }
    }

    // A small tinted capsule with text.
    component Tag: Rectangle {
        property alias text: tagText.text
        property color ink: Theme.textMuted
        property bool lit: true
        implicitWidth: tagText.implicitWidth + 10
        implicitHeight: 14
        radius: 5
        color: "#14FFFFFF"
        opacity: lit ? 1 : 0
        Behavior on opacity { NumberAnimation { duration: 260 } }
        Text {
            id: tagText
            anchors.centerIn: parent
            color: parent.ink
            font.family: Theme.font
            font.pixelSize: 9 * Theme.fontScale
            textFormat: Text.PlainText
        }
    }

    // A link in the path: dots flow along it while the tunnel carries traffic.
    component Hop: Item {
        id: hop
        property bool up: false
        property string text: ""
        property color tintColor: up ? Theme.tint(VpnData.health, 0.3) : Theme.textMuted
        height: 56

        Rectangle {
            y: 17
            width: parent.width
            height: 2
            radius: 1
            opacity: 0.45
            gradient: Gradient {
                orientation: Gradient.Horizontal
                GradientStop { position: 0; color: hop.up ? Theme.tint(VpnData.health, 0) : Theme.textMuted }
                GradientStop { position: 1; color: hop.up ? Theme.tint(VpnData.health, 1) : Theme.textMuted }
            }
        }
        Item {
            id: flow
            y: 15
            width: parent.width
            height: 6
            clip: true
            opacity: hop.up ? 1 : 0
            Behavior on opacity { NumberAnimation { duration: 300 } }
            property real phase: 0
            NumberAnimation on phase {
                from: 0; to: 1; loops: Animation.Infinite
                duration: 1500
                running: card.active && card.tab === "status" && hop.up
            }
            Repeater {
                model: 5
                Rectangle {
                    required property int index
                    x: (index - 1 + flow.phase) * flow.width / 4
                    y: 1
                    width: 4; height: 4; radius: 2
                    color: Theme.tint(VpnData.health, Math.max(0, Math.min(1, x / Math.max(1, flow.width))))
                }
            }
        }
        Label {
            anchors.horizontalCenter: parent.horizontalCenter
            y: 28
            width: parent.width
            horizontalAlignment: Text.AlignHCenter
            text: hop.up ? hop.text : "off"
            color: hop.tintColor
            Behavior on color { ColorAnimation { duration: 300 } }
        }
    }

    // A stop on the path; a soft ring travels out of lit nodes.
    component Node: Item {
        id: node
        property string icon
        property string cc: ""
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
            border.color: Theme.alpha(Theme.tint(VpnData.health, 1), 0.45 * (1 - t))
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
                    GradientStop { position: 0; color: Theme.tint(VpnData.health, 0) }
                    GradientStop { position: 1; color: Theme.tint(VpnData.health, 1) }
                }
            }
            Icon {
                anchors.centerIn: parent
                name: node.icon
                size: 18
                visible: node.cc === ""
                color: node.lit ? "#FFFFFF" : Theme.textMuted
                Behavior on color { ColorAnimation { duration: 300 } }
            }
            Flag {
                anchors.centerIn: parent
                visible: node.cc !== ""
                size: 28
                disc: false
                cc: node.cc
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

    // ------------------------------------------------------------- Errors
    // Waits to be read: it closes by itself 14 seconds after the card is
    // open and the pointer is not on it, or with the close button.
    Timer {
        id: errorTimer
        interval: 14000
        running: card.active && errorPanel.open && !errorHover.hovered
        onTriggered: VpnData.dismissError()
    }
    Connections {
        target: VpnData
        function onErrorChanged() { if (errorTimer.running) errorTimer.restart(); errorPanel.capture() }
        function onErrorTitleChanged() { errorPanel.capture() }
        function onErrorDetailChanged() { errorPanel.capture() }
    }

    Rectangle {
        id: errorPanel
        readonly property bool open: VpnData.error !== ""
        // The last error stays in the panel while it folds away.
        property string title: ""
        property string message: ""
        property string detail: ""
        readonly property color ink: Theme.tint(2, 0.3)
        function capture() {
            if (VpnData.error === "")
                return
            title = VpnData.errorTitle
            message = VpnData.error
            detail = VpnData.errorDetail
        }
        Component.onCompleted: capture()

        x: 18
        y: card.baseHeight - 6
        width: card.width - 36
        height: 12 + 20 + 6 + errorMessage.contentHeight
            + (detail !== "" ? 8 + errorDetail.contentHeight : 0) + 12
        radius: 14
        color: Theme.alpha(ink, 0.12)
        border.width: 1
        border.color: Theme.alpha(ink, 0.35)
        opacity: open ? 1 : 0
        visible: opacity > 0.01
        Behavior on opacity { NumberAnimation { duration: 220 } }

        HoverHandler { id: errorHover }

        Icon { x: 12; y: 12; name: "shieldalert"; size: 14; color: errorPanel.ink }
        Label {
            x: 34; y: 12
            width: parent.width - 34 - 68
            height: 14
            text: errorPanel.title
            color: errorPanel.ink
            font.pixelSize: 12 * Theme.fontScale
            font.weight: Font.DemiBold
        }
        IconButton {
            x: parent.width - 62; y: 7
            size: 24; iconSize: 12
            icon: "copy"
            onClicked: Quickshell.execDetached(["wl-copy", "--",
                errorPanel.title + "\n" + errorPanel.message + (errorPanel.detail !== "" ? "\n\n" + errorPanel.detail : "")])
        }
        IconButton {
            x: parent.width - 34; y: 7
            size: 24; iconSize: 12
            icon: "close"
            onClicked: VpnData.dismissError()
        }
        Text {
            id: errorMessage
            x: 12; y: 38
            width: parent.width - 24
            text: errorPanel.message
            color: Theme.text
            font.family: Theme.font
            font.pixelSize: 11 * Theme.fontScale
            wrapMode: Text.Wrap
            maximumLineCount: 4
            elide: Text.ElideRight
            textFormat: Text.PlainText
        }
        Text {
            id: errorDetail
            x: 12; y: 38 + errorMessage.contentHeight + 8
            width: parent.width - 24
            visible: errorPanel.detail !== ""
            text: errorPanel.detail
            color: Theme.textMuted
            font.family: "monospace"
            font.pixelSize: 10 * Theme.fontScale
            wrapMode: Text.WrapAnywhere
            maximumLineCount: 8
            elide: Text.ElideRight
            textFormat: Text.PlainText
        }
    }

    // ------------------------------------------------------------- Header
    StatusOrb {
        x: 18; y: 14
        icons: VpnData.glyphs
        icon: VpnData.glyph
        level: card.level
        off: card.off
        busy: VpnData.busy !== "" || VpnData.connecting
        running: card.active
    }
    Text {
        x: 66; y: 12
        text: "VPN"
        color: Theme.text
        font.family: Theme.font
        font.pixelSize: 15 * Theme.fontScale
        font.weight: Font.DemiBold
    }
    Label {
        x: 66; y: 33
        width: parent.width - 66 - 120
        text: card.statusLine
        color: VpnData.error !== "" ? Theme.tint(2, 0.3) : Theme.textMuted
        Behavior on color { ColorAnimation { duration: 250 } }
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
                    value: VpnData.connected ? (index ? VpnData.txRate : VpnData.rxRate) : 0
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
        model: [{ id: "status", label: "Status", icon: "pulse" }, { id: "servers", label: "Servers", icon: "server" },
                { id: "shield", label: "Shield", icon: "shield" }, { id: "split", label: "Split", icon: "split" }]
        current: card.tab
        onPicked: id => card.tab = id
    }

    Item {
        x: 18; y: 106
        width: parent.width - 36
        height: card.pageHeight

        // ------------------------------------------------------------ Status
        Page {
            name: "status"
            order: 0

            // The country and the connection, with a flag inside an orbit.
            Rectangle {
                id: hero
                width: parent.width
                height: 112
                radius: 16
                color: Theme.surface
                clip: true
                // How much of the right side the flag takes; the text leaves it free.
                property real flagRoom: backdrop.item ? backdrop.item.room : 0
                Behavior on flagRoom { NumberAnimation { duration: 500; easing.type: Easing.OutCubic } }

                // The exit country's flag behind the box's content, while
                // connected. First child, so everything else is drawn on top.
                Loader {
                    id: backdrop
                    anchors.fill: parent
                    source: "VpnBackdrop.qml"
                    onLoaded: item.cornerRadius = hero.radius
                }
                // The backdrop's slow drift only runs while it can be seen.
                Binding {
                    target: backdrop.item
                    property: "animate"
                    value: card.active && card.tab === "status"
                    when: backdrop.item !== null
                }

                Rectangle {
                    anchors.fill: parent
                    opacity: VpnData.connected ? 1 : 0
                    Behavior on opacity { NumberAnimation { duration: 500 } }
                    gradient: Gradient {
                        orientation: Gradient.Horizontal
                        GradientStop { position: 0; color: Theme.alpha(Theme.tint(card.level, 0), 0.20) }
                        GradientStop { position: 0.8; color: Theme.alpha(Theme.tint(card.level, 1), 0) }
                    }
                }
                // A light sweeps across while the tunnel is being made.
                Rectangle {
                    id: sheen
                    width: 140
                    height: parent.height
                    opacity: VpnData.connecting ? 1 : 0
                    Behavior on opacity { NumberAnimation { duration: 300 } }
                    gradient: Gradient {
                        orientation: Gradient.Horizontal
                        GradientStop { position: 0; color: "#00FFFFFF" }
                        GradientStop { position: 0.5; color: "#18FFFFFF" }
                        GradientStop { position: 1; color: "#00FFFFFF" }
                    }
                    NumberAnimation on x {
                        from: -140; to: hero.width
                        duration: 1300
                        loops: Animation.Infinite
                        running: VpnData.connecting && card.active && card.tab === "status"
                    }
                }

                Item {
                    id: stage
                    x: 14; y: 20
                    width: 72; height: 72

                    Repeater {
                        model: 2
                        Rectangle {
                            required property int index
                            property real t: index * 0.5
                            anchors.centerIn: parent
                            width: 56 + t * 16
                            height: width
                            radius: width / 2
                            color: "transparent"
                            border.width: 1.5
                            border.color: Theme.alpha(Theme.tint(card.level, 1), 0.45 * (1 - t))
                            visible: VpnData.connected
                            NumberAnimation on t {
                                from: 0; to: 1; loops: Animation.Infinite
                                duration: 2800
                                running: VpnData.connected && card.active && card.tab === "status"
                                easing.type: Easing.OutQuad
                            }
                        }
                    }
                    // A dotted orbit that turns slowly, faster while connecting.
                    Shape {
                        id: orbit
                        anchors.fill: parent
                        preferredRendererType: Shape.CurveRenderer
                        opacity: card.off ? 0.35 : 1
                        Behavior on opacity { NumberAnimation { duration: 400 } }
                        ShapePath {
                            strokeColor: card.off ? Theme.textMuted : Theme.tint(card.level, 0.5)
                            strokeWidth: 2
                            fillColor: "transparent"
                            capStyle: ShapePath.RoundCap
                            strokeStyle: ShapePath.DashLine
                            dashPattern: [0.1, 3.6]
                            PathAngleArc {
                                centerX: 36; centerY: 36
                                radiusX: 34; radiusY: 34
                                startAngle: 0; sweepAngle: 359.9
                            }
                        }
                        RotationAnimation on rotation {
                            from: 0; to: 360
                            duration: VpnData.connecting ? 4000 : 24000
                            loops: Animation.Infinite
                            running: !card.off && card.active && card.tab === "status"
                        }
                    }
                    // The disc the flag sits on.
                    Rectangle {
                        anchors.centerIn: parent
                        width: 52; height: 52; radius: 26
                        antialiasing: true
                        color: "#26262A"
                        Rectangle {
                            anchors.fill: parent
                            radius: parent.radius
                            opacity: VpnData.connected ? 0.9 : 0
                            Behavior on opacity { NumberAnimation { duration: 500 } }
                            gradient: Gradient {
                                GradientStop { position: 0; color: Theme.tint(card.level, 0) }
                                GradientStop { position: 1; color: Theme.tint(card.level, 1) }
                            }
                        }
                        Flag {
                            anchors.centerIn: parent
                            size: 44
                            disc: false
                            cc: VpnData.connected ? (geo.cc || "") : ""
                            dim: !VpnData.connected
                        }
                    }
                }

                Label {
                    x: 98; y: 20
                    width: parent.width - 98 - 14 - hero.flagRoom
                    color: Theme.text
                    font.pixelSize: 15 * Theme.fontScale
                    font.weight: Font.DemiBold
                    text: VpnData.connected ? (geo.country || (VpnData.activeProfile ? VpnData.activeProfile.name : "Connected"))
                        : VpnData.connecting ? "Connecting"
                        : VpnData.blocking ? "Traffic blocked"
                        : VpnData.dropped ? "Connection lost" : "Not connected"
                }
                Label {
                    x: 98; y: 44
                    width: parent.width - 98 - 14 - hero.flagRoom
                    text: VpnData.connected ? ((geo.city ? geo.city : "") + (geo.city && geo.isp ? "  " : "") + (geo.isp || ""))
                        : VpnData.target ? "Ready: " + VpnData.target.name : "Add a server to begin"
                }
                Row {
                    x: 98; y: 72
                    spacing: 5
                    Tag {
                        text: VpnData.activeProfile ? card.protocol(VpnData.activeProfile)
                            : VpnData.target ? card.protocol(VpnData.target) : "VPN"
                        ink: Theme.text
                    }
                    Tag { text: "Kill switch"; lit: VpnData.settings.killswitch !== "off" && d.killArmed === true; ink: Theme.tint(0, 0.2) }
                    Tag { text: "Split"; lit: d.settings !== undefined && VpnData.splitActive === true; ink: Theme.upFrom }
                }
            }

            // Where the traffic goes: this PC, the tunnel, the internet.
            Item {
                y: 120
                width: parent.width
                height: 70
                Node { id: pc; icon: "monitor"; label: "This PC"; lit: VpnData.connected; delay: 0 }
                Node {
                    id: tunnel
                    anchors.horizontalCenter: parent.horizontalCenter
                    icon: "shield"; label: "Tunnel"
                    cc: VpnData.connected ? (geo.cc || "") : ""
                    lit: VpnData.connected
                    delay: 450
                }
                Node {
                    id: web
                    anchors.right: parent.right
                    icon: "globe"; label: "Internet"
                    lit: VpnData.connected && VpnData.internetPing !== null
                    delay: 900
                }
                Hop { anchors { left: pc.right; right: tunnel.left } up: VpnData.connected; text: "encrypted" }
                Hop {
                    anchors { left: tunnel.right; right: web.left }
                    up: VpnData.connected
                    text: VpnData.history.length ? card.ms(VpnData.internetPing) : "..."
                }
            }

            // Latency through the tunnel: the number, three meters, a graph.
            Rectangle {
                id: pingPanel
                y: 198
                width: parent.width
                height: 128
                radius: 14
                color: Theme.surface

                readonly property bool hovering: graph.hoverIndex >= 0
                readonly property var shownPing: hovering ? graph.hoverValue : VpnData.internetPing

                Item {
                    x: 14; y: 8
                    width: 120; height: 34
                    CountText {
                        id: pingNumber
                        width: 70
                        opacity: !VpnData.history.length || pingPanel.shownPing === null ? 0 : 1
                        value: pingPanel.shownPing || 0
                        font.pixelSize: 24 * Theme.fontScale
                        font.weight: Font.DemiBold
                        Behavior on opacity { NumberAnimation { duration: 200 } }
                    }
                    Text {
                        x: pingNumber.contentWidth + 6; y: 12
                        opacity: !VpnData.history.length || pingPanel.shownPing === null ? 0 : 1
                        text: "ms"
                        color: Theme.textMuted
                        font.family: Theme.font
                        font.pixelSize: 11 * Theme.fontScale
                        Behavior on opacity { NumberAnimation { duration: 200 } }
                    }
                    Text {
                        y: 3
                        opacity: VpnData.history.length && pingPanel.shownPing === null ? 1 : 0
                        text: "lost"
                        color: Theme.tint(2, 0.2)
                        font.family: Theme.font
                        font.pixelSize: 24 * Theme.fontScale
                        font.weight: Font.DemiBold
                        Behavior on opacity { NumberAnimation { duration: 200 } }
                    }
                    Text {
                        y: 3
                        opacity: VpnData.history.length ? 0 : 1
                        text: VpnData.connected ? "..." : "-"
                        color: Theme.textMuted
                        font.family: Theme.font
                        font.pixelSize: 24 * Theme.fontScale
                        Behavior on opacity { NumberAnimation { duration: 200 } }
                    }
                }
                Label {
                    x: 14; y: 40
                    width: 130
                    font.pixelSize: 10 * Theme.fontScale
                    text: pingPanel.hovering ? ((VpnData.history.length - 1 - graph.hoverIndex) * 2) + " s ago" : "Tunnel latency"
                }

                Row {
                    anchors { right: parent.right; rightMargin: 14 }
                    y: 9
                    spacing: 12
                    Repeater {
                        model: [
                            { title: "Avg", value: card.avgPing, full: 250, unit: " ms", level: card.pingLevel(card.avgPing) },
                            { title: "Jitter", value: card.jitter, full: 60, unit: " ms", level: card.jitter > 40 ? 1 : 0 },
                            { title: "Loss", value: VpnData.loss, full: 100, unit: "%", level: VpnData.loss > 5 ? (VpnData.loss >= 20 ? 2 : 1) : 0 }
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
                    x: 10; y: 70
                    width: parent.width - 20
                    height: 50
                    values: VpnData.history
                    capacity: VpnData.historyLength
                    minPeak: 50
                    from: Theme.tint(card.level, 0)
                    to: Theme.tint(card.level, 1)
                    running: card.active && card.tab === "status"
                }
            }

            // Public address and how long the tunnel has been up.
            Row {
                y: 334
                width: parent.width
                spacing: 8
                Repeater {
                    model: 2
                    Rectangle {
                        id: tile
                        required property int index
                        property bool copied: false
                        readonly property string title: index ? "Connected for" : "Public IP"
                        readonly property string value: !VpnData.connected ? "-"
                            : index ? card.uptime(d.since) : (geo.ip || d.ip || "-")
                        width: (parent.width - 8) / 2
                        height: 52
                        radius: 12
                        color: tap.containsMouse && index === 0 ? Theme.surfaceHover : Theme.surface
                        Behavior on color { ColorAnimation { duration: 140 } }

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
                                name: tile.index ? "clock" : "network"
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
                        Label { x: 44; y: 9; font.pixelSize: 10 * Theme.fontScale; width: parent.width - 52; text: tile.copied ? "Copied" : tile.title }
                        Label { x: 44; y: 25; width: parent.width - 52; color: Theme.text; text: tile.value }
                        MouseArea {
                            id: tap
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: tile.index === 0 ? Qt.PointingHandCursor : Qt.ArrowCursor
                            onClicked: {
                                if (tile.index !== 0 || tile.value === "-")
                                    return
                                Quickshell.execDetached(["wl-copy", tile.value])
                                tile.copied = true
                                copiedTimer.restart()
                            }
                        }
                    }
                }
            }

            GradientButton {
                y: 398
                width: parent.width
                height: 48
                tone: VpnData.connected || VpnData.connecting ? 2 : 0
                icon: VpnData.connected || VpnData.connecting ? "close" : "shieldcheck"
                // The spinner stays off while connecting: the button then
                // says Cancel and the shield in the header already turns.
                busy: VpnData.aborting || (VpnData.busy !== "" && !VpnData.connecting)
                enabled: VpnData.connecting
                    || (VpnData.busy === "" && !VpnData.aborting
                        && (VpnData.connected || VpnData.target !== null))
                label: VpnData.aborting ? "Cancelling..."
                    : VpnData.connecting ? "Cancel"
                    : VpnData.connected ? "Disconnect"
                    : VpnData.target ? "Connect to " + VpnData.target.name : "Add a server first"
                onClicked: {
                    if (VpnData.connecting)
                        VpnData.abortConnect()
                    else if (VpnData.connected)
                        VpnData.disconnectAll()
                    else if (VpnData.target && VpnData.target.needsAuth) {
                        card.authUuid = VpnData.target.uuid
                        card.tab = "servers"
                    } else if (VpnData.target)
                        VpnData.connectTo(VpnData.target.uuid, "", "")
                }
            }
        }

        // ----------------------------------------------------------- Servers
        Page {
            name: "servers"
            order: 1

            Label {
                y: 8
                text: VpnData.profiles.length === 0 ? "No servers yet"
                    : VpnData.profiles.length + (VpnData.profiles.length === 1 ? " server" : " servers")
            }
            IconButton {
                anchors.right: parent.right
                size: 28; iconSize: 14
                tonal: true
                icon: card.importOpen ? "close" : "plus"
                onClicked: card.importOpen = !card.importOpen
            }

            // Server composer: normal VPN import stays intact; proxy profiles
            // use the same list and connect lifecycle.
            Item {
                id: importPanel
                y: 36
                width: parent.width
                height: card.importOpen ? (card.proxyAdd ? 232 : 112) : 0
                clip: true
                Behavior on height { NumberAnimation { duration: 280; easing.type: Easing.OutCubic } }
                opacity: card.importOpen ? 1 : 0
                Behavior on opacity { NumberAnimation { duration: 220 } }

                Row {
                    y: 0
                    width: parent.width
                    height: 28
                    spacing: 6
                    Repeater {
                        model: ["VPN file", "Proxy"]
                        Rectangle {
                            required property string modelData
                            width: (importPanel.width - 6) / 2
                            height: 28
                            radius: 8
                            color: ((modelData === "Proxy") === card.proxyAdd) ? Theme.alpha(Theme.accent, 0.18) : Theme.surface
                            border.width: 1
                            border.color: ((modelData === "Proxy") === card.proxyAdd) ? Theme.alpha(Theme.accent, 0.42) : "transparent"
                            Label { anchors.centerIn: parent; text: parent.modelData; color: parent.color === Theme.surface ? Theme.textMuted : Theme.text }
                            MouseArea {
                                anchors.fill: parent
                                onClicked: {
                                    card.proxyAdd = modelData === "Proxy"
                                    importPathField.text = ""
                                    if (!card.proxyAdd) {
                                        proxyUserField.text = ""
                                        proxyPassField.text = ""
                                    }
                                }
                            }
                        }
                    }
                }

                Item {
                    visible: !card.proxyAdd
                    y: 34
                    width: parent.width
                    height: 78
                    Field {
                        id: importPathField
                        width: parent.width - 44
                        hint: "Path to a .ovpn or WireGuard .conf file"
                        onAccepted: importButton.clicked()
                    }
                    IconButton {
                        anchors.right: parent.right
                        y: 2
                        size: 32; iconSize: 16
                        tonal: true
                        icon: "folder"
                        onClicked: browseProc.running = true
                    }
                    GradientButton {
                        id: importButton
                        y: 42
                        width: parent.width
                        height: 34
                        icon: "download"
                        label: "Import"
                        enabled: importPathField.value !== "" && VpnData.busy === ""
                        onClicked: {
                            VpnData.act("Importing", ["import", importPathField.value])
                            importPathField.text = ""
                            card.importOpen = false
                        }
                    }
                }

                Item {
                    visible: card.proxyAdd
                    y: 34
                    width: parent.width
                    height: 198
                    Row {
                        width: parent.width
                        height: 26
                        spacing: 4
                        Repeater {
                            model: [{ value: "socks5", label: "SOCKS5" }, { value: "https", label: "HTTPS CONNECT" }]
                            Rectangle {
                                required property var modelData
                                width: (importPanel.width - 4) / 2
                                height: 26
                                radius: 7
                                color: card.proxyKind === modelData.value ? Theme.alpha(Theme.accent, 0.22) : Theme.surface
                                border.width: 1
                                border.color: card.proxyKind === modelData.value ? Theme.alpha(Theme.accent, 0.5) : "transparent"
                                Label { anchors.centerIn: parent; text: modelData.label; color: Theme.text; font.pixelSize: 10 * Theme.fontScale }
                                MouseArea { anchors.fill: parent; onClicked: card.proxyKind = modelData.value }
                            }
                        }
                    }
                    Row {
                        y: 34
                        width: parent.width
                        height: 34
                        spacing: 8
                        Field { id: proxyNameField; width: 112; hint: "Name (optional)" }
                        Field { id: proxyHostField; width: parent.width - 120; hint: "Proxy host or IP"; onAccepted: proxyPortField.grab() }
                    }
                    Row {
                        y: 74
                        width: parent.width
                        height: 34
                        spacing: 6
                        Field { id: proxyPortField; width: 62; hint: "Port"; onAccepted: proxyUserField.grab() }
                        Field { id: proxyUserField; width: 143; hint: "User (optional)"; onAccepted: proxyPassField.grab() }
                        Field { id: proxyPassField; width: parent.width - 217; hint: "Password"; secret: true; onAccepted: proxyAddButton.clicked() }
                    }
                    Label {
                        y: 151
                        width: parent.width
                        height: 44
                        text: card.proxyKind === "https"
                            ? "TLS certificate verification is on. CONNECT carries TCP only; UDP is blocked, never sent direct.\nSystem-wide by default; split and app bypass rules still apply."
                            : "SOCKS5 has no TLS (logins are plaintext). UDP needs server support and a relay on the same IP.\nSystem-wide by default; split and app bypass rules still apply."
                        color: Theme.textMuted
                        font.pixelSize: 9 * Theme.fontScale
                        wrapMode: Text.WordWrap
                    }
                    GradientButton {
                        id: proxyAddButton
                        y: 114
                        width: parent.width
                        height: 34
                        icon: "plus"
                        label: card.proxyKind === "socks5" ? "Add SOCKS5 proxy" : "Add HTTPS CONNECT proxy"
                        enabled: proxyHostField.value !== "" && proxyPortField.value !== "" && VpnData.busy === ""
                        onClicked: {
                            VpnData.addProxy(proxyNameField.value, card.proxyKind, proxyHostField.value,
                                             proxyPortField.value, proxyUserField.value, proxyPassField.text)
                            proxyNameField.text = ""
                            proxyHostField.text = ""
                            proxyPortField.text = ""
                            proxyUserField.text = ""
                            proxyPassField.text = ""
                            card.importOpen = false
                        }
                    }
                }
            }

            ListView {
                id: serverList
                y: 40 + importPanel.height + (card.importOpen ? 4 : 0)
                width: parent.width
                height: parent.height - y
                clip: true
                spacing: 4
                boundsBehavior: Flickable.StopAtBounds
                model: ScriptModel { values: VpnData.profiles.map(p => p.uuid) }
                add: Transition {
                    ParallelAnimation {
                        NumberAnimation { property: "opacity"; from: 0; to: 1; duration: 260 }
                        NumberAnimation { property: "scale"; from: 0.94; to: 1; duration: 320; easing.type: Easing.OutCubic }
                    }
                }
                remove: Transition { NumberAnimation { property: "opacity"; to: 0; duration: 180 } }
                move: Transition { NumberAnimation { property: "y"; duration: 340; easing.type: Easing.OutCubic } }
                displaced: Transition { NumberAnimation { property: "y"; duration: 340; easing.type: Easing.OutCubic } }

                delegate: Rectangle {
                    id: row
                    required property string modelData
                    readonly property var p: VpnData.profiles.find(x => x.uuid === modelData)
                        || ({ uuid: modelData, name: "", type: "openvpn", needsAuth: false, cc: "", country: "", endpoint: "" })
                    // One server at a time answers to a connect: the one being
                    // connected (joining). While that is under way no other row
                    // shows as on, so the switches never fight each other.
                    readonly property bool joining: VpnData.connectingUuid === p.uuid
                    readonly property bool isActive: d.active === p.uuid && VpnData.connected
                        && VpnData.connectingUuid === ""
                    readonly property bool asking: card.authUuid === p.uuid
                    function start(user, pass) {
                        card.authUuid = ""
                        VpnData.connectTo(p.uuid, user, pass)
                    }
                    function toggle() {
                        if (joining)
                            VpnData.abortConnect()
                        else if (isActive)
                            VpnData.disconnectAll()
                        else if (p.needsAuth)
                            card.authUuid = asking ? "" : p.uuid
                        else
                            start("", "")
                    }
                    width: ListView.view.width
                    height: asking ? 144 : 52
                    radius: 13
                    clip: true
                    color: hover.hovered ? Theme.surfaceHover : Theme.surface
                    Behavior on height { NumberAnimation { duration: 260; easing.type: Easing.OutCubic } }
                    Behavior on color { ColorAnimation { duration: 160 } }
                    HoverHandler { id: hover }

                    Rectangle {
                        anchors.fill: parent
                        opacity: row.isActive ? 1 : 0
                        Behavior on opacity { NumberAnimation { duration: 300 } }
                        gradient: Gradient {
                            orientation: Gradient.Horizontal
                            GradientStop { position: 0; color: Theme.alpha(Theme.tint(0, 0), 0.16) }
                            GradientStop { position: 0.7; color: Theme.alpha(Theme.tint(0, 1), 0) }
                        }
                    }
                    Rectangle {
                        y: row.isActive ? 12 : 26
                        width: 3
                        height: row.isActive ? 28 : 0
                        radius: 1.5
                        gradient: Gradient {
                            GradientStop { position: 0; color: Theme.tint(0, 0) }
                            GradientStop { position: 1; color: Theme.tint(0, 1) }
                        }
                        Behavior on y { NumberAnimation { duration: 260; easing.type: Easing.OutCubic } }
                        Behavior on height { NumberAnimation { duration: 260; easing.type: Easing.OutCubic } }
                    }
                    Rectangle {
                        id: shimmer
                        width: 110
                        height: 52
                        opacity: row.joining ? 1 : 0
                        Behavior on opacity { NumberAnimation { duration: 200 } }
                        gradient: Gradient {
                            orientation: Gradient.Horizontal
                            GradientStop { position: 0; color: "#00FFFFFF" }
                            GradientStop { position: 0.5; color: "#1CFFFFFF" }
                            GradientStop { position: 1; color: "#00FFFFFF" }
                        }
                        NumberAnimation on x {
                            from: -110; to: row.width
                            duration: 1000
                            loops: Animation.Infinite
                            running: row.joining && card.active
                        }
                    }

                    MouseArea {
                        width: parent.width
                        height: 52
                        cursorShape: Qt.PointingHandCursor
                        onClicked: row.toggle()
                    }

                    Rectangle {
                        x: 12; y: 9
                        width: 34; height: 34; radius: 11
                        color: "#14FFFFFF"
                        Rectangle {
                            anchors.fill: parent
                            radius: parent.radius
                            opacity: row.isActive ? 1 : 0
                            Behavior on opacity { NumberAnimation { duration: 400 } }
                            gradient: Gradient {
                                GradientStop { position: 0; color: Theme.tint(0, 0) }
                                GradientStop { position: 1; color: Theme.tint(0, 1) }
                            }
                        }
                        Icon {
                            anchors.centerIn: parent
                            name: row.isActive ? "shieldcheck" : "shield"
                            size: 17
                            color: row.isActive ? "#FFFFFF" : Theme.textMuted
                            Behavior on color { ColorAnimation { duration: 300 } }
                        }
                        // The country this server was last seen in.
                        Flag {
                            x: parent.width - 12; y: parent.height - 12
                            size: 16
                            cc: row.p.cc
                            opacity: row.p.cc !== "" ? 1 : 0
                            Behavior on opacity { NumberAnimation { duration: 300 } }
                        }
                    }
                    Label {
                        x: 56; y: 9
                        width: parent.width - 56 - 112
                        color: Theme.text
                        font.pixelSize: 13 * Theme.fontScale
                        text: row.p.name
                    }
                    Row {
                        x: 56; y: 29
                        spacing: 6
                        Tag { text: card.protocol(row.p); ink: row.p.type === "wireguard" ? Theme.tint(0, 0.2) : Theme.upFrom }
                        Label {
                            anchors.verticalCenter: parent.verticalCenter
                            width: 120
                            font.pixelSize: 10 * Theme.fontScale
                            color: row.isActive ? Theme.tint(0, 0.25) : Theme.textMuted
                            text: row.joining ? (hover.hovered ? "Tap to cancel" : "Connecting...")
                                : row.isActive ? "Connected"
                                : row.p.country || row.p.endpoint
                        }
                    }
                    // Change a saved user name and password.
                    IconButton {
                        anchors { right: parent.right; rightMargin: 86 }
                        y: 12
                        size: 28; iconSize: 14
                        icon: "lock"
                        opacity: row.p.hasLogin && (hover.hovered || row.asking) ? 1 : 0
                        visible: opacity > 0.01
                        Behavior on opacity { NumberAnimation { duration: 160 } }
                        onClicked: card.authUuid = row.asking ? "" : row.p.uuid
                    }
                    IconButton {
                        anchors { right: parent.right; rightMargin: 58 }
                        y: 12
                        size: 28; iconSize: 14
                        icon: "trash"
                        opacity: hover.hovered ? 1 : 0
                        visible: opacity > 0.01
                        Behavior on opacity { NumberAnimation { duration: 160 } }
                        onClicked: card.removeUuid = row.p.uuid
                    }
                    Toggle {
                        anchors { right: parent.right; rightMargin: 12 }
                        y: 15
                        on: row.isActive || row.joining
                        enabled: !VpnData.aborting && (VpnData.busy === "" || VpnData.starting)
                        onToggled: row.toggle()
                    }

                    // User name and password for servers that ask for them.
                    Item {
                        x: 12; y: 58
                        width: parent.width - 24
                        height: 80
                        opacity: row.asking ? 1 : 0
                        visible: opacity > 0.01
                        Behavior on opacity { NumberAnimation { duration: 220 } }
                        Field {
                            id: userField
                            hint: "User name"
                            height: 34
                            KeyNavigation.tab: passField
                            onAccepted: passField.grab()
                        }
                        Field {
                            id: passField
                            y: 40
                            height: 34
                            hint: "Password, then Enter"
                            secret: true
                            onAccepted: if (userField.value !== "" && text !== "") row.start(userField.value, text)
                        }
                    }
                    onAskingChanged: {
                        userField.text = ""
                        passField.text = ""
                        if (asking) userField.grab()
                        else { userField.release(); passField.release() }
                    }
                }
            }

            // Nothing added yet.
            Column {
                anchors.horizontalCenter: parent.horizontalCenter
                y: 130
                spacing: 10
                opacity: VpnData.profiles.length === 0 && !card.importOpen ? 1 : 0
                visible: opacity > 0.01
                Behavior on opacity { NumberAnimation { duration: 300 } }
                Rectangle {
                    anchors.horizontalCenter: parent.horizontalCenter
                    width: 56; height: 56; radius: 28
                    color: Theme.surface
                    Icon { anchors.centerIn: parent; name: "shield"; size: 26; color: Theme.textMuted }
                }
                Label {
                    width: 260
                    horizontalAlignment: Text.AlignHCenter
                    color: Theme.text
                    text: "Add your first server"
                }
                Label {
                    width: 260
                    horizontalAlignment: Text.AlignHCenter
                    wrapMode: Text.WordWrap
                    elide: Text.ElideNone
                    text: VpnData.data.plugins && !VpnData.data.plugins.openvpn
                        ? "Press + to add SOCKS5 or HTTPS CONNECT, choose a WireGuard .conf file, or install networkmanager-openvpn for OpenVPN."
                        : "Press + to add a SOCKS5 or HTTPS CONNECT proxy, or import an OpenVPN .ovpn or WireGuard .conf file."
                }
            }
        }

        // ------------------------------------------------------------ Shield
        Page {
            name: "shield"
            order: 2

            // The shield: green-blue when armed, coral while it holds traffic.
            Rectangle {
                id: shieldBox
                width: parent.width
                height: 100
                radius: 16
                color: Theme.surface
                clip: true
                readonly property bool armed: d.killArmed === true
                readonly property int tone: VpnData.blocking ? 2 : 0

                Rectangle {
                    anchors.fill: parent
                    opacity: shieldBox.armed ? 1 : 0
                    Behavior on opacity { NumberAnimation { duration: 500 } }
                    gradient: Gradient {
                        orientation: Gradient.Horizontal
                        GradientStop { position: 0; color: Theme.alpha(Theme.tint(shieldBox.tone, 0), 0.22) }
                        GradientStop { position: 0.8; color: Theme.alpha(Theme.tint(shieldBox.tone, 1), 0) }
                    }
                }
                Rectangle {
                    id: shieldWave
                    property real t: 0
                    x: 16 + 27 - width / 2; y: shieldBox.height / 2 - height / 2
                    width: 54 + t * 24
                    height: width
                    radius: width / 2
                    color: "transparent"
                    border.width: 1.5
                    border.color: Theme.alpha(Theme.tint(shieldBox.tone, 1), 0.5 * (1 - t))
                    visible: shieldBox.armed
                    NumberAnimation on t {
                        from: 0; to: 1; loops: Animation.Infinite
                        duration: VpnData.blocking ? 1400 : 2800
                        running: shieldBox.armed && card.active && card.tab === "shield"
                        easing.type: Easing.OutQuad
                    }
                }
                Rectangle {
                    x: 16; y: 23
                    width: 54; height: 54; radius: 27
                    antialiasing: true
                    color: "#26262A"
                    Rectangle {
                        anchors.fill: parent
                        radius: parent.radius
                        opacity: shieldBox.armed ? 1 : 0
                        Behavior on opacity { NumberAnimation { duration: 500 } }
                        gradient: Gradient {
                            GradientStop { position: 0; color: Theme.tint(shieldBox.tone, 0) }
                            GradientStop { position: 1; color: Theme.tint(shieldBox.tone, 1) }
                        }
                    }
                    Icon {
                        anchors.centerIn: parent
                        name: shieldBox.armed ? "shieldlock" : "shieldoff"
                        size: 26
                        strokeWidth: 2.1
                        color: shieldBox.armed ? "#FFFFFF" : Theme.textMuted
                        Behavior on color { ColorAnimation { duration: 300 } }
                    }
                }
                Label {
                    x: 86; y: 25
                    width: parent.width - 86 - 14
                    color: Theme.text
                    font.pixelSize: 14 * Theme.fontScale
                    font.weight: Font.DemiBold
                    text: "Kill switch"
                }
                Label {
                    x: 86; y: 49
                    width: parent.width - 86 - 14
                    text: VpnData.blocking ? "Holding all traffic until the VPN is back"
                        : shieldBox.armed ? "Armed, nothing leaves outside the tunnel"
                        : VpnData.settings.killswitch === "off" ? "Off" : "Waiting for you to connect"
                }
            }

            Segmented {
                y: 108
                width: parent.width
                model: [{ id: "off", label: "Off" }, { id: "auto", label: "Auto" }, { id: "always", label: "Always" }]
                current: VpnData.settings.killswitch
                onPicked: id => VpnData.setOption("killswitch", id)
            }
            // One sentence per mode, cross-faded in a box of fixed height.
            Item {
                y: 148
                width: parent.width
                height: 34
                Repeater {
                    model: [{ id: "off", text: "No firewall rules. If the VPN drops, traffic uses your normal connection." },
                            { id: "auto", text: "Blocks everything outside the tunnel from connecting until you disconnect yourself." },
                            { id: "always", text: "Blocks everything outside the VPN at all times, even at startup. Connect to get online." }]
                    Label {
                        required property var modelData
                        width: parent.width
                        height: 34
                        wrapMode: Text.WordWrap
                        elide: Text.ElideNone
                        font.pixelSize: 10 * Theme.fontScale
                        text: modelData.text
                        opacity: VpnData.settings.killswitch === modelData.id ? 1 : 0
                        Behavior on opacity { NumberAnimation { duration: 240 } }
                    }
                }
            }

            Column {
                y: 188
                width: parent.width
                spacing: 6
                Repeater {
                    model: [{ key: "lan", title: "Allow local network", sub: "Printers, NAS and other devices at home", glyph: "router" },
                            { key: "dns", title: "Block DNS leaks", sub: "No DNS queries outside the tunnel", glyph: "globe" },
                            { key: "reconnect", title: "Auto-reconnect", sub: "Bring the tunnel back when it drops", glyph: "retry" },
                            { key: "autoconnect", title: "Start on boot", sub: "Connect to the last selected server at boot", glyph: "power" }]
                    Rectangle {
                        id: opt
                        required property var modelData
                        width: parent.width
                        height: 48
                        radius: 12
                        color: Theme.surface
                        Rectangle {
                            x: 8
                            anchors.verticalCenter: parent.verticalCenter
                            width: 28; height: 28; radius: 9
                            color: "#12FFFFFF"
                            Icon { anchors.centerIn: parent; name: opt.modelData.glyph; size: 14; color: Theme.textMuted }
                        }
                        Label { x: 44; y: 8; width: parent.width - 44 - 64; color: Theme.text; text: opt.modelData.title }
                        Label { x: 44; y: 25; width: parent.width - 44 - 64; font.pixelSize: 10 * Theme.fontScale; text: opt.modelData.sub }
                        Toggle {
                            anchors { right: parent.right; rightMargin: 12; verticalCenter: parent.verticalCenter }
                            on: VpnData.settings[opt.modelData.key] === true
                            enabled: VpnData.busy === ""
                            onToggled: value => VpnData.setOption(opt.modelData.key, value ? "yes" : "no")
                        }
                    }
                }
            }

            HelperNote { y: 406; width: parent.width; wanted: card.helperWanted }
        }

        // ------------------------------------------------------------- Split
        Page {
            name: "split"
            order: 3

            Segmented {
                width: parent.width
                height: 32
                slideDuration: 280
                dark: true
                model: [{ id: "networks", label: "Networks", icon: "network" },
                        { id: "lists", label: "Rule lists", icon: "playlist" },
                        { id: "apps", label: "Apps", icon: "apps" }]
                current: card.splitTab
                onPicked: id => card.splitTab = id
            }

            // Each tab has its own split mode. The selector shows and changes
            // the mode of the tab that is currently open.
            Segmented {
                y: 36
                width: parent.width
                height: 32
                slideDuration: 280
                dark: true
                accent: card.splitMode !== "off"
                model: [{ id: "off", label: "Off" },
                        { id: "exclude", label: "Skip the VPN" },
                        { id: "include", label: "Through the VPN" }]
                current: card.splitMode
                onPicked: id => VpnData.act("Saving", ["split", "mode", card.splitTab, id])
            }

            Item {
                y: 72
                width: parent.width
                height: 28
                Repeater {
                    model: [{ key: "off", tab: "networks", text: "Networks and sites on this tab are off." },
                            { key: "exclude", tab: "networks", text: "Networks and sites on this tab skip the VPN." },
                            { key: "include", tab: "networks", text: "Only networks and sites on this tab use the VPN." },
                            { key: "off", tab: "lists", text: "Enabled rule lists on this tab are off." },
                            { key: "exclude", tab: "lists", text: "Destinations in enabled rule lists on this tab skip the VPN." },
                            { key: "include", tab: "lists", text: "Only destinations in enabled rule lists on this tab use the VPN." },
                            { key: "off", tab: "apps", text: "Apps started from this tab follow normal VPN routing." },
                            { key: "exclude", tab: "apps", text: "Apps started from this tab skip the VPN." },
                            { key: "include", tab: "apps", text: "Only apps started from this tab use the VPN." }]
                    Label {
                        required property var modelData
                        width: parent.width
                        height: 28
                        wrapMode: Text.WordWrap
                        elide: Text.ElideNone
                        font.pixelSize: 10 * Theme.fontScale
                        text: modelData.text
                        opacity: card.splitTab === modelData.tab && card.splitMode === modelData.key ? 1 : 0
                        Behavior on opacity { NumberAnimation { duration: 240 } }
                    }
                }
            }

            // The three split pages form one horizontal strip inside this
            // clipped viewport, so the tabs and mode selector never move.
            Item {
                y: 104
                width: parent.width
                height: parent.height - 104
                clip: true

                // Networks that skip the VPN, or the ones that use it.
                SubPage {
                    name: "networks"
                    order: 0

                    ListView {
                        id: ruleList
                        width: parent.width
                        // The composer stays pinned to the bottom. When a note is
                        // needed above it, the list gives up the space smoothly.
                        readonly property bool reconnectPending: d.reconnectNeeded === true
                        height: (card.helperNotice ? (reconnectPending ? 158 : 204)
                            : reconnectPending ? 204 : 256) + card.contentExtra
                        Behavior on height { NumberAnimation { duration: 280; easing.type: Easing.OutCubic } }
                        clip: true
                        spacing: 4
                        boundsBehavior: Flickable.StopAtBounds
                        model: ScriptModel { values: VpnData.rules.concat(VpnData.domains.map(x => x.name)) }
                        add: Transition {
                            ParallelAnimation {
                                NumberAnimation { property: "opacity"; from: 0; to: 1; duration: 260 }
                                NumberAnimation { property: "scale"; from: 0.94; to: 1; duration: 320; easing.type: Easing.OutCubic }
                            }
                        }
                        remove: Transition { NumberAnimation { property: "opacity"; to: 0; duration: 180 } }
                        displaced: Transition { NumberAnimation { property: "y"; duration: 300; easing.type: Easing.OutCubic } }
                        delegate: Rectangle {
                            id: rule
                            required property string modelData
                            // Set when this row is a site and not a network.
                            readonly property var site: VpnData.domains.find(x => x.name === modelData) || null
                            width: ListView.view.width
                            height: 38
                            radius: 11
                            color: ruleHover.hovered ? Theme.surfaceHover : Theme.surface
                            border.width: 1
                            border.color: ruleHover.hovered ? "#26FFFFFF" : "#10FFFFFF"
                            Behavior on color { ColorAnimation { duration: 160 } }
                            Behavior on border.color { ColorAnimation { duration: 160 } }
                            HoverHandler { id: ruleHover }
                            Rectangle {
                                x: 8
                                anchors.verticalCenter: parent.verticalCenter
                                width: 24; height: 24; radius: 8
                                color: ruleHover.hovered ? Theme.alpha(Theme.accent, 0.18) : "#12FFFFFF"
                                Behavior on color { ColorAnimation { duration: 160 } }
                                Icon {
                                    anchors.centerIn: parent
                                    name: rule.site ? "globe" : "network"
                                    size: 13
                                    color: ruleHover.hovered ? "#8CC8FF" : Theme.textMuted
                                    Behavior on color { ColorAnimation { duration: 160 } }
                                }
                            }
                            Label { x: 42; width: parent.width - 42 - 74; anchors.verticalCenter: parent.verticalCenter; color: Theme.text; text: rule.modelData }
                            // How many addresses the site has now; the bin takes its place on hover.
                            Label {
                                anchors { right: parent.right; rightMargin: 14; verticalCenter: parent.verticalCenter }
                                horizontalAlignment: Text.AlignRight
                                width: 60
                                font.pixelSize: 10 * Theme.fontScale
                                visible: rule.site !== null
                                opacity: ruleHover.hovered ? 0 : 1
                                Behavior on opacity { NumberAnimation { duration: 160 } }
                                text: rule.site ? rule.site.ips + (rule.site.ips === 1 ? " address" : " addresses") : ""
                            }
                            IconButton {
                                anchors { right: parent.right; rightMargin: 6; verticalCenter: parent.verticalCenter }
                                size: 28; iconSize: 14
                                icon: "trash"
                                opacity: ruleHover.hovered ? 1 : 0
                                visible: opacity > 0.01
                                Behavior on opacity { NumberAnimation { duration: 160 } }
                                onClicked: VpnData.act("Saving", ["split", "del", rule.modelData])
                            }
                        }
                        EmptyState {
                            glyph: "network"
                            title: "No networks or sites yet"
                            hint: "Add one below, or use LAN for local networks"
                            shown: VpnData.rules.length === 0 && VpnData.domains.length === 0
                        }
                    }

                    AddBar {
                        id: ruleBar
                        y: 264 + card.contentExtra
                        glyph: "network"
                        hint: "192.168.1.0/24 or example.com"
                        bad: value !== "" && !card.validCidr(value) && !card.validSite(value)
                        chip: "LAN"
                        onChipClicked: VpnData.act("Saving", ["split", "lan"])
                        onSubmitted: v => VpnData.act("Saving", ["split", "add", v])
                    }

                    // Routing the default way needs a fresh tunnel.
                    Rectangle {
                        y: (card.helperNotice ? 166 : 212) + card.contentExtra
                        width: parent.width
                        height: 40
                        radius: 12
                        color: Theme.surface
                        opacity: d.reconnectNeeded === true ? 1 : 0
                        Behavior on y { NumberAnimation { duration: 280; easing.type: Easing.OutCubic } }
                        Behavior on opacity { NumberAnimation { duration: 260 } }
                        Rectangle {
                            anchors.fill: parent
                            radius: parent.radius
                            gradient: Gradient {
                                orientation: Gradient.Horizontal
                                GradientStop { position: 0; color: Theme.alpha(Theme.tint(1, 0), 0.22) }
                                GradientStop { position: 1; color: Theme.alpha(Theme.tint(1, 1), 0.04) }
                            }
                        }
                        Label { x: 12; anchors.verticalCenter: parent.verticalCenter; width: parent.width - 24 - 90; color: Theme.text; text: "Reconnect to apply" }
                        Button {
                            anchors { right: parent.right; rightMargin: 6; verticalCenter: parent.verticalCenter }
                            height: 28
                            label: "Reconnect"
                            enabled: d.reconnectNeeded === true && VpnData.busy === ""
                            onClicked: VpnData.act("Reconnecting", ["connect", d.active])
                        }
                    }
                }

                // Rule lists add networks and sites to the split.
                SubPage {
                    name: "lists"
                    order: 1

                    ListView {
                        id: sourceList
                        width: parent.width
                        height: (card.helperNotice ? 204 : 256) + card.contentExtra
                        Behavior on height { NumberAnimation { duration: 280; easing.type: Easing.OutCubic } }
                        clip: true
                        spacing: 4
                        boundsBehavior: Flickable.StopAtBounds
                        model: ScriptModel { values: VpnData.lists.map(l => l.id) }
                        add: Transition {
                            ParallelAnimation {
                                NumberAnimation { property: "opacity"; from: 0; to: 1; duration: 260 }
                                NumberAnimation { property: "scale"; from: 0.94; to: 1; duration: 320; easing.type: Easing.OutCubic }
                            }
                        }
                        remove: Transition { NumberAnimation { property: "opacity"; to: 0; duration: 180 } }
                        displaced: Transition { NumberAnimation { property: "y"; duration: 300; easing.type: Easing.OutCubic } }
                        delegate: Rectangle {
                            id: source
                            required property string modelData
                            readonly property var item: VpnData.lists.find(x => x.id === modelData)
                                || ({ id: modelData, url: "", enabled: false, rules: 0, domains: 0,
                                      addresses: 0, skipped: 0, updated: 0, error: "" })
                            width: ListView.view.width
                            height: 46
                            radius: 12
                            color: sourceHover.hovered ? Theme.surfaceHover : Theme.surface
                            border.width: 1
                            border.color: source.item.enabled ? Theme.alpha(Theme.accent, 0.26)
                                : sourceHover.hovered ? "#26FFFFFF" : "#10FFFFFF"
                            Behavior on color { ColorAnimation { duration: 160 } }
                            Behavior on border.color { ColorAnimation { duration: 220 } }
                            HoverHandler { id: sourceHover }
                            Rectangle {
                                x: 8
                                anchors.verticalCenter: parent.verticalCenter
                                width: 30; height: 30; radius: 10
                                color: source.item.enabled ? Theme.alpha(Theme.accent, 0.20) : "#12FFFFFF"
                                Behavior on color { ColorAnimation { duration: 220 } }
                                Icon {
                                    anchors.centerIn: parent
                                    name: "playlist"
                                    size: 15
                                    color: source.item.enabled ? "#8CC8FF" : Theme.textMuted
                                    Behavior on color { ColorAnimation { duration: 220 } }
                                }
                            }
                            Label {
                                x: 46; y: 5
                                width: parent.width - 46 - 118
                                color: Theme.text
                                font.pixelSize: 12 * Theme.fontScale
                                text: card.listName(source.item.url)
                            }
                            Label {
                                x: 46; y: 22
                                width: parent.width - 46 - 118
                                font.pixelSize: 10 * Theme.fontScale
                                color: source.item.error ? Theme.tint(2, 0) : Theme.textMuted
                                text: card.listSummary(source.item)
                            }
                            IconButton {
                                anchors { right: parent.right; rightMargin: 86; verticalCenter: parent.verticalCenter }
                                size: 28; iconSize: 14
                                icon: "trash"
                                opacity: sourceHover.hovered ? 1 : 0
                                visible: opacity > 0.01
                                enabled: VpnData.busy === ""
                                Behavior on opacity { NumberAnimation { duration: 160 } }
                                onClicked: VpnData.act("Saving", ["list", "del", source.item.id])
                            }
                            IconButton {
                                anchors { right: parent.right; rightMargin: 54; verticalCenter: parent.verticalCenter }
                                size: 28; iconSize: 14
                                icon: "retry"
                                enabled: VpnData.busy === ""
                                onClicked: VpnData.act("Updating list", ["list", "update", source.item.id])
                            }
                            Toggle {
                                anchors { right: parent.right; rightMargin: 10; verticalCenter: parent.verticalCenter }
                                on: source.item.enabled
                                enabled: VpnData.busy === ""
                                onToggled: value => VpnData.act("Saving", ["list", "enable", source.item.id, value ? "yes" : "no"])
                            }
                        }
                        EmptyState {
                            glyph: "playlist"
                            title: "No rule lists yet"
                            hint: "Paste a link to a plain text list below"
                            shown: VpnData.lists.length === 0
                        }
                    }

                    AddBar {
                        id: listBar
                        y: 264 + card.contentExtra
                        glyph: "playlist"
                        hint: "https://example.com/rules.txt"
                        bad: value !== "" && !card.validListUrl(value)
                        onSubmitted: v => VpnData.act("Adding list", ["list", "add", v])
                    }
                }

                // Apps that always bypass the VPN.
                SubPage {
                    name: "apps"
                    order: 2

                    ListView {
                        width: parent.width
                        height: (card.helperNotice ? 204 : 256) + card.contentExtra
                        Behavior on height { NumberAnimation { duration: 280; easing.type: Easing.OutCubic } }
                        clip: true
                        spacing: 4
                        boundsBehavior: Flickable.StopAtBounds
                        model: ScriptModel { values: VpnData.apps.map(a => a.id) }
                        add: Transition {
                            ParallelAnimation {
                                NumberAnimation { property: "opacity"; from: 0; to: 1; duration: 260 }
                                NumberAnimation { property: "scale"; from: 0.94; to: 1; duration: 320; easing.type: Easing.OutCubic }
                            }
                        }
                        remove: Transition { NumberAnimation { property: "opacity"; to: 0; duration: 180 } }
                        displaced: Transition { NumberAnimation { property: "y"; duration: 300; easing.type: Easing.OutCubic } }
                        delegate: Rectangle {
                            id: app
                            required property string modelData
                            readonly property var a: VpnData.apps.find(x => x.id === modelData) || ({ id: modelData, name: "", cmd: "" })
                            width: ListView.view.width
                            height: 46
                            radius: 12
                            color: appHover.hovered ? Theme.surfaceHover : Theme.surface
                            border.width: 1
                            border.color: appHover.hovered ? "#26FFFFFF" : "#10FFFFFF"
                            Behavior on color { ColorAnimation { duration: 160 } }
                            Behavior on border.color { ColorAnimation { duration: 160 } }
                            HoverHandler { id: appHover }
                            Rectangle {
                                x: 8
                                anchors.verticalCenter: parent.verticalCenter
                                width: 30; height: 30; radius: 10
                                color: appHover.hovered ? Theme.alpha(Theme.accent, 0.18) : "#12FFFFFF"
                                Behavior on color { ColorAnimation { duration: 160 } }
                                Icon {
                                    anchors.centerIn: parent
                                    name: "apps"
                                    size: 15
                                    color: appHover.hovered ? "#8CC8FF" : Theme.textMuted
                                    Behavior on color { ColorAnimation { duration: 160 } }
                                }
                            }
                            Label { x: 48; y: 5; width: parent.width - 48 - 76; color: Theme.text; font.pixelSize: 12 * Theme.fontScale; text: app.a.name }
                            Label { x: 48; y: 22; width: parent.width - 48 - 76; font.pixelSize: 10 * Theme.fontScale; text: app.a.cmd }
                            IconButton {
                                anchors { right: parent.right; rightMargin: 40; verticalCenter: parent.verticalCenter }
                                size: 28; iconSize: 14
                                icon: "play"
                                tonal: true
                                iconColor: "#8CC8FF"
                                onClicked: Quickshell.execDetached(["systemd-run", "--user", "--scope", "--quiet",
                                    "--slice=qsvpn-bypass.slice", "--collect", "--", "sh", "-c", app.a.cmd])
                            }
                            IconButton {
                                anchors { right: parent.right; rightMargin: 6; verticalCenter: parent.verticalCenter }
                                size: 28; iconSize: 14
                                icon: "trash"
                                opacity: appHover.hovered ? 1 : 0
                                visible: opacity > 0.01
                                Behavior on opacity { NumberAnimation { duration: 160 } }
                                onClicked: VpnData.act("Saving", ["app", "del", app.a.id])
                            }
                        }
                        EmptyState {
                            glyph: "apps"
                            title: "No apps yet"
                            hint: "Add a command below to run it outside the VPN"
                            shown: VpnData.apps.length === 0
                        }
                    }

                    AddBar {
                        id: appBar
                        y: 264 + card.contentExtra
                        glyph: "apps"
                        hint: "Command, for example firefox"
                        onSubmitted: v => {
                            const name = v.split(" ")[0].split("/").pop()
                            VpnData.act("Saving", ["app", "add", name, v])
                        }
                    }
                }

            }

            HelperNote { y: 316 + card.contentExtra; width: parent.width; wanted: card.helperWanted }
        }
    }

    // A note that appears when the firewall helper is missing, outdated or
    // needs attention. The button asks for administrator approval through
    // pkexec and installs the copy that came with the app.
    component HelperNote: Rectangle {
        id: note
        property bool wanted: false
        readonly property bool missing: !VpnData.data.helper
        readonly property bool outdated: VpnData.data.helper === true
            && VpnData.data.helperCurrent === false
        readonly property bool shown: wanted
            && (missing || outdated || VpnData.data.fwError !== "")
        readonly property bool installing: VpnData.busy === "Installing helper"
        height: 44
        radius: 12
        color: Theme.surface
        opacity: shown ? 1 : 0
        visible: opacity > 0.01
        Behavior on opacity { NumberAnimation { duration: 260 } }
        Rectangle {
            anchors.fill: parent
            radius: parent.radius
            gradient: Gradient {
                orientation: Gradient.Horizontal
                GradientStop { position: 0; color: Theme.alpha(Theme.tint(1, 0), 0.22) }
                GradientStop { position: 1; color: Theme.alpha(Theme.tint(1, 1), 0.04) }
            }
        }
        Label {
            x: 12; y: 6
            width: parent.width - 12 - 8 - installButton.width - 8
            color: Theme.text
            text: note.missing ? "Firewall helper not installed"
                : note.outdated ? "Firewall helper update available"
                : "Firewall helper needs attention"
        }
        Label {
            x: 12; y: 23
            width: parent.width - 12 - 8 - installButton.width - 8
            font.pixelSize: 10 * Theme.fontScale
            text: note.installing ? "Waiting for administrator approval..."
                : note.missing ? "Install it here to enable protection"
                : note.outdated ? "Install the current version from the card"
                : VpnData.data.fwError
        }
        Button {
            id: installButton
            anchors { right: parent.right; rightMargin: 8; verticalCenter: parent.verticalCenter }
            height: 28
            kind: "primary"
            icon: "download"
            label: note.missing ? "Install" : note.outdated ? "Update" : "Repair"
            enabled: VpnData.busy === ""
            onClicked: VpnData.act("Installing helper", ["helper", "install"])
        }
    }

    // Remove confirmation: the card dims and a sheet rises from the bottom.
    Rectangle {
        anchors.fill: parent
        radius: card.radius
        color: "#B0000000"
        opacity: card.removeUuid !== "" ? 1 : 0
        visible: opacity > 0.01
        Behavior on opacity { NumberAnimation { duration: 240 } }
        MouseArea { anchors.fill: parent; hoverEnabled: true; onClicked: card.removeUuid = "" }
    }
    Rectangle {
        id: sheet
        readonly property var p: VpnData.profiles.find(x => x.uuid === card.removeUuid) || null
        property string shownName: ""
        onPChanged: if (p) shownName = p.name
        width: card.width
        height: 184
        y: card.removeUuid !== "" ? card.height - height : card.height + 4
        visible: y < card.height
        radius: 18
        color: "#28282C"
        border.width: 1
        border.color: Theme.border
        Behavior on y { NumberAnimation { duration: 320; easing.type: Easing.OutCubic } }
        MouseArea { anchors.fill: parent }

        Rectangle {
            anchors.horizontalCenter: parent.horizontalCenter
            y: 16
            width: 44; height: 44; radius: 22
            gradient: Gradient {
                GradientStop { position: 0; color: Theme.tint(2, 0) }
                GradientStop { position: 1; color: Theme.tint(2, 1) }
            }
            Icon {
                anchors.centerIn: parent
                name: "trash"
                size: 20
                color: "#FFFFFF"
                rotation: card.removeUuid !== "" ? 0 : -25
                Behavior on rotation { NumberAnimation { duration: 500; easing.type: Easing.OutBack } }
            }
        }
        Label {
            anchors.horizontalCenter: parent.horizontalCenter
            y: 72
            width: parent.width - 40
            horizontalAlignment: Text.AlignHCenter
            color: Theme.text
            font.pixelSize: 13 * Theme.fontScale
            font.weight: Font.DemiBold
            text: "Remove " + sheet.shownName + "?"
        }
        Label {
            anchors.horizontalCenter: parent.horizontalCenter
            y: 96
            text: "The server is deleted from NetworkManager"
        }
        Button {
            x: 12; y: 134
            width: (parent.width - 32) / 2
            label: "Cancel"
            onClicked: card.removeUuid = ""
        }
        GradientButton {
            x: parent.width / 2 + 4; y: 134
            width: (parent.width - 32) / 2
            tone: 2
            label: "Remove"
            onClicked: {
                VpnData.act("Removing", ["remove", card.removeUuid])
                card.removeUuid = ""
            }
        }
    }
}
