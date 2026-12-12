import QtQuick
import "../../common"

// VPN icon in the bar. The shield changes with the tunnel: plain while off,
// a check once the tunnel answers, a warning or a cross when it struggles,
// a lock while the kill switch holds traffic. A soft ring pulses while it is
// healthy, a proper little flag of the exit country sits in the corner, and a small
// pin shows while the card is pinned open.
Rectangle {
    id: root

    readonly property alias hovered: mouse.containsMouse
    property bool pinned: false
    signal clicked()
    signal rightClicked()
    readonly property int level: VpnData.health
    readonly property bool on: VpnData.connected
    readonly property bool working: VpnData.connecting || VpnData.busy !== ""
    readonly property color ink: on ? Theme.tint(level, 0.3)
        : VpnData.blocking || VpnData.dropped ? Theme.tint(2, 0.3) : Theme.textMuted

    implicitWidth: 30
    implicitHeight: 26
    radius: height / 2
    color: hovered ? Theme.surfaceHover : Theme.surface
    scale: mouse.pressed ? 0.94 : 1
    Behavior on color { ColorAnimation { duration: 110 } }
    Behavior on scale { NumberAnimation { duration: 90 } }

    // Ring that spreads out of the shield while the tunnel is healthy.
    Rectangle {
        id: ring
        property real t: 0
        anchors.centerIn: parent
        width: 14 + t * 14
        height: width
        radius: width / 2
        color: "transparent"
        border.width: 1.5
        border.color: Theme.alpha(Theme.tint(root.level, 1), 0.5 * (1 - t))
        visible: root.on && t > 0 && t < 1
        // Two soft pulses when the tunnel comes up, turns healthy, or the
        // pointer arrives, then it rests. An endless pulse made the bar
        // redraw every frame for as long as the VPN was connected.
        NumberAnimation on t {
            id: ringAnim
            from: 0; to: 1
            duration: 2600
            loops: 2
            running: false
            easing.type: Easing.OutQuad
        }
    }

    function pulse() {
        if (root.on && root.level === 0)
            ringAnim.restart()
    }
    onOnChanged: {
        if (on) {
            pulse()
        } else {
            ringAnim.stop()
            ring.t = 0
        }
    }
    onLevelChanged: pulse()
    onHoveredChanged: if (hovered) pulse()

    Item {
        id: glyphs
        anchors.fill: parent
        anchors.leftMargin: badge.shown ? -3 : 0
        anchors.rightMargin: badge.shown ? 3 : 0
        anchors.topMargin: badge.shown ? (BarState.bottomDocked ? 2 : -2) : 0
        anchors.bottomMargin: badge.shown ? (BarState.bottomDocked ? -2 : 2) : 0
        Behavior on anchors.leftMargin { NumberAnimation { duration: 260; easing.type: Easing.OutCubic } }
        Behavior on anchors.rightMargin { NumberAnimation { duration: 260; easing.type: Easing.OutCubic } }
        Behavior on anchors.topMargin { NumberAnimation { duration: 260; easing.type: Easing.OutCubic } }
        Behavior on anchors.bottomMargin { NumberAnimation { duration: 260; easing.type: Easing.OutCubic } }
        Repeater {
            model: VpnData.glyphs
            delegate: Icon {
                required property string modelData
                readonly property bool shown: VpnData.glyph === modelData
                anchors.centerIn: parent
                name: modelData
                size: 16
                color: root.ink
                opacity: shown ? 1 : 0
                scale: shown ? 1 : 0.6
                visible: opacity > 0.01
                Behavior on color { ColorAnimation { duration: 300 } }
                Behavior on opacity { NumberAnimation { duration: 220 } }
                Behavior on scale { NumberAnimation { duration: 320; easing.type: Easing.OutBack } }
            }
        }
    }

    // The glyph breathes while the tunnel is being made.
    SequentialAnimation {
        running: root.working
        loops: Animation.Infinite
        onRunningChanged: if (!running) glyphs.opacity = 1
        NumberAnimation { target: glyphs; property: "opacity"; to: 0.35; duration: 450; easing.type: Easing.InOutSine }
        NumberAnimation { target: glyphs; property: "opacity"; to: 1; duration: 450; easing.type: Easing.InOutSine }
    }

    // Flag of the exit country: a proper little flag at the outer-right
    // corner. It moves to the upper side when the bar is bottom-docked.
    Item {
        id: badge
        readonly property string cc: {
            const c = root.on ? String(VpnData.geo.cc || "").toLowerCase() : ""
            return /^[a-z]{2}$/.test(c) ? c : ""
        }
        readonly property bool shown: cc !== ""
        // Small on purpose: it is a hint of the country, not a second icon.
        width: 14; height: 10.5
        x: parent.width - width - 3
        y: BarState.bottomDocked ? 3 : parent.height - height - 3
        opacity: shown ? 1 : 0
        scale: shown ? 1 : 0.2
        visible: opacity > 0.01
        Behavior on opacity { NumberAnimation { duration: 240 } }
        Behavior on scale { NumberAnimation { duration: 320; easing.type: Easing.OutBack } }

        Rectangle {                                  // the ring
            anchors.centerIn: parent
            width: parent.width + 2; height: parent.height + 2
            radius: 3
            antialiasing: true
            color: root.hovered ? Qt.tint(Theme.bg, Theme.surfaceHover) : Qt.tint(Theme.bg, Theme.surface)
            Behavior on color { ColorAnimation { duration: 110 } }
        }
        Image {
            id: badgeImg
            visible: false
            source: badge.cc !== "" ? Qt.resolvedUrl("assets/flags/" + badge.cc + ".svg") : ""
            sourceSize: Qt.size(160, 120)
            smooth: true
            mipmap: true
        }
        ShaderEffect {
            id: badgeFx
            anchors.fill: parent
            visible: status !== ShaderEffect.Error && badgeImg.status === Image.Ready
            fragmentShader: Qt.resolvedUrl("shaders/badge.frag.qsb")
            property variant source: badgeImg
            property size res: Qt.size(width, height)
            property real radius: 2
        }
        Rectangle {                                  // without the shader: still the flag, squared off
            anchors.fill: parent
            visible: badgeFx.status === ShaderEffect.Error && badgeImg.status === Image.Ready
            radius: 2
            clip: true
            color: "transparent"
            Image { anchors.fill: parent; source: badgeImg.source; sourceSize: Qt.size(160, 120); smooth: true; mipmap: true }
        }
        Text {                                       // without the flag file: the emoji
            anchors.centerIn: parent
            visible: badgeImg.status === Image.Error && VpnData.emojiFont
            text: VpnData.flag(badge.cc)
            font.pixelSize: 8 * Theme.fontScale
            renderType: Text.NativeRendering
        }
    }

    // A small pin at the outer-right corner while the card is pinned open.
    Rectangle {
        id: pinBadge
        x: parent.width - width + 2
        y: BarState.bottomDocked ? parent.height - height + 2 : -2
        width: 14; height: 14; radius: 7
        antialiasing: true
        color: Theme.bg
        border.width: 1
        border.color: Theme.alpha(Theme.accent, 0.55)
        opacity: root.pinned ? 1 : 0
        scale: root.pinned ? 1 : 0.2
        visible: opacity > 0.01
        Behavior on opacity { NumberAnimation { duration: 200 } }
        Behavior on scale { NumberAnimation { duration: 320; easing.type: Easing.OutBack } }
        Icon {
            anchors.centerIn: parent
            name: "pin"
            size: 9
            strokeWidth: 2.4
            color: Theme.accent
            rotation: 35
        }
    }

    MouseArea {
        id: mouse
        anchors.fill: parent
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        acceptedButtons: Qt.LeftButton | Qt.RightButton
        onClicked: mouse => {
            if (mouse.button === Qt.RightButton)
                root.rightClicked()
            else
                root.clicked()
        }
    }
}
