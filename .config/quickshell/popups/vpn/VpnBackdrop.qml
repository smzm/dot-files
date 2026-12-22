import QtQuick
import "../../common"

// The status box's backdrop: the exit country's flag as a large, soft,
// colour-graded picture behind the text. It is bigger than the box (cropped,
// never stretched), melts into the box on its left, and sits over a glow of
// the flag's own colours, with a pane of light and a shade at the foot. All of
// it is drawn by one small shader (shaders/flag.frag): the box stays one flat
// layer, with no blur or mask effects stacked on top of each other.
//
// Motion: a new flag glides in from the right while the old one fades under
// it; a connected flag sways slowly, and a faint glint crosses it every few
// seconds. All motion stops when the popup is closed or on another tab.
//
// Kept in its own file and loaded through a Loader: if the shader cannot be
// loaded, the flag is shown as a plain image, and if even that fails the box
// simply stays as it was.
Item {
    id: root

    property real cornerRadius: 16
    // Set by the card: false while the popup is closed or on another tab.
    property bool animate: true
    // Room the card should leave on the right for the flag, px. The flag lies
    // behind the text, so this only keeps long lines off its brightest part.
    readonly property real room: lit ? 96 : 0

    // The box's own colour: the card background with the box's light fill on top.
    readonly property color base: Qt.tint(Theme.bg, Theme.surface)
    readonly property string wanted: {
        const cc = VpnData.connected ? String(VpnData.geo.cc || "").toLowerCase() : ""
        return /^[a-z]{2}$/.test(cc) ? cc : ""
    }
    readonly property bool lit: layerA.opacity > 0.004 || layerB.opacity > 0.004
    property var front: layerA

    // Shared by both layers: one loop of the wave, and the highlight's place.
    property real phase: 0
    property real sheenPos: -2
    property real cycle: 0

    visible: lit
    onWantedChanged: show(wanted)
    Component.onCompleted: show(wanted)

    // The slow sway and the occasional glint advance at 20 fps instead of on
    // every compositor frame. At this speed the steps are not visible, and
    // the flag shader only repaints a third as often.
    Timer {
        interval: 50
        repeat: true
        running: root.animate && root.lit
        onTriggered: {
            root.phase = (root.phase + 50 / 9000) % 1
            root.cycle = (root.cycle + 50) % 5600
            if (root.cycle > 3800) {
                const u = (root.cycle - 3800) / 1800
                root.sheenPos = -0.45 + 1.95 * (0.5 - 0.5 * Math.cos(Math.PI * u))
            } else {
                root.sheenPos = -2
            }
        }
    }

    function show(cc) {
        if (cc === "") {
            front.shown = false
            return
        }
        if (front.cc === cc) {
            if (!front.shown)
                front.enter()
            return
        }
        const back = front === layerA ? layerB : layerA
        back.shown = false
        back.pending = true
        back.cc = cc
        Qt.callLater(() => { if (back.pending && back.ready) root.reveal(back) })
    }
    function reveal(layer) {
        layer.pending = false
        if (front !== layer)
            front.shown = false
        front = layer
        layer.enter()
    }

    component FlagLayer: Item {
        id: fl
        property string cc: ""
        property bool shown: false
        property bool pending: false
        property real intro: 1       // 0 just arrived, 1 settled
        // Handed in from outside: an inline component cannot rely on the file's ids.
        property real phase: 0
        property real sheenPos: -2
        property color base: "#2C2C2E"
        property real cornerRadius: 16
        signal arrived()
        readonly property bool ready: img.status === Image.Ready || img.status === Image.Error

        anchors.fill: parent
        opacity: shown ? 1 : 0
        Behavior on opacity {
            NumberAnimation { duration: fl.shown ? 700 : 550; easing.type: Easing.OutCubic }
        }

        onReadyChanged: if (ready && pending) arrived()

        function enter() {
            intro = 0
            shown = true
            introAnim.restart()
        }
        NumberAnimation { id: introAnim; target: fl; property: "intro"; from: 0; to: 1
                          duration: 1500; easing.type: Easing.OutCubic }

        // The flag file, read as a texture for the shader. Flags are 4:3.
        Image {
            id: img
            visible: false
            source: fl.cc !== "" ? Qt.resolvedUrl("assets/flags/" + fl.cc + ".svg") : ""
            sourceSize: Qt.size(480, 360)
            fillMode: Image.Stretch
            smooth: true
            mipmap: true
            cache: true
        }

        ShaderEffect {
            id: fx
            anchors.fill: parent
            visible: status !== ShaderEffect.Error && img.status === Image.Ready
            fragmentShader: Qt.resolvedUrl("shaders/flag.frag.qsb")

            property variant source: img
            property size res: Qt.size(width, height)
            property color base: fl.base
            property real radius: fl.cornerRadius
            property real aspect: 4 / 3
            property real phase: fl.phase
            property real sheen: fl.sheenPos
            property real intro: fl.intro
        }

        // Without the shader: the flag still shows, plain, at its true shape.
        Item {
            visible: fx.status === ShaderEffect.Error && img.status === Image.Ready
            anchors.fill: parent
            clip: true
            Image {
                readonly property real h: parent.height * 1.30
                source: img.source
                sourceSize: Qt.size(480, 360)
                width: h * 4 / 3
                height: h
                x: parent.width - width + 6
                anchors.verticalCenter: parent.verticalCenter
                opacity: 0.6
                smooth: true
                mipmap: true
            }
            // Melts the flag into the box on its left.
            Rectangle {
                anchors.fill: parent
                gradient: Gradient {
                    orientation: Gradient.Horizontal
                    GradientStop { position: 0.45; color: fl.base }
                    GradientStop { position: 0.85; color: Theme.alpha(fl.base, 0) }
                }
            }
        }
        Text {
            anchors { right: parent.right; rightMargin: 24; verticalCenter: parent.verticalCenter }
            visible: img.status === Image.Error && VpnData.emojiFont
            text: VpnData.flag(fl.cc)
            font.pixelSize: parent.height * 0.7
            opacity: 0.5
            renderType: Text.NativeRendering
        }
    }

    FlagLayer {
        id: layerA
        phase: root.phase; sheenPos: root.sheenPos; base: root.base; cornerRadius: root.cornerRadius
        onArrived: root.reveal(layerA)
    }
    FlagLayer {
        id: layerB
        phase: root.phase; sheenPos: root.sheenPos; base: root.base; cornerRadius: root.cornerRadius
        onArrived: root.reveal(layerB)
    }
}
