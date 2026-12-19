import QtQuick

// The five equalizer bars. They are shared by the bar pill (where they stay
// still and show the volume) and by the tiny overlay window that animates
// them while media plays. Keeping the animation in its own small surface
// means the full-width bar never has to repaint at the frame rate.
Item {
    id: root

    // While false the bars show the system volume (the idle look).
    property bool playing: false
    // Advanced by the overlay's clock; each bar uses it at a different speed.
    property real phase: 0
    property real normalizedVolume: 1
    property bool muted: false

    readonly property var bars: [
        { peak: 0.56, low: 0.22, high: 0.90, color: "#5AC8FA" },
        { peak: 0.82, low: 0.34, high: 1.00, color: "#30D5C8" },
        { peak: 1.00, low: 0.26, high: 0.88, color: "#34C759" },
        { peak: 0.78, low: 0.38, high: 0.98, color: "#FFD60A" },
        { peak: 0.52, low: 0.20, high: 0.82, color: "#FF9F0A" }
    ]

    Row {
        anchors.centerIn: parent
        spacing: 2.4

        Repeater {
            model: root.bars

            delegate: Item {
                id: slot
                required property var modelData
                required property int index

                readonly property real level: {
                    if (!root.playing)
                        return modelData.low
                    const speed = 1.8 + index * 0.35
                    const angle = root.phase * speed + index * 1.3
                    return modelData.low
                        + (modelData.high - modelData.low) * (0.5 + 0.5 * Math.sin(angle))
                }
                readonly property real idleHeight: 2.2 + 12.8 * root.normalizedVolume * modelData.peak
                readonly property real playbackHeight: 2.2 + 12.8 * slot.level

                width: 3.2
                height: 15

                Rectangle {
                    width: parent.width
                    height: root.playing ? slot.playbackHeight : slot.idleHeight
                    anchors.bottom: parent.bottom
                    radius: width / 2
                    antialiasing: true
                    color: root.muted ? "#75818D" : slot.modelData.color
                    opacity: root.playing ? 1
                        : root.normalizedVolume > 0.01 ? 1 : 0.42

                    Behavior on height {
                        enabled: !root.playing
                        NumberAnimation { duration: 180; easing.type: Easing.OutCubic }
                    }
                    Behavior on opacity { NumberAnimation { duration: 160 } }
                }
            }
        }
    }
}
