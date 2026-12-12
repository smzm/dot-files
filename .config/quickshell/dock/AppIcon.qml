import Quickshell.Widgets
import QtQuick
import "../common"

// An app's icon. When the app has none (or the file cannot be loaded) a small
// minimal placeholder is drawn instead: a soft rounded square in a muted tint
// taken from the app's name, with its first letter. The tint is the same every
// time, so each app keeps its own look.
Item {
    id: root

    property var entry: null
    property real size: 48
    // Pixels to rasterise the icon at (size x device pixel ratio, or more).
    property int pixels: 96

    readonly property string source: DockData.iconSource(DockData.iconName(entry))
    readonly property bool missing: source === "" || img.backer.status === Image.Error

    readonly property string label: entry ? (entry.name || entry.id || "") : ""
    readonly property string letter: {
        const m = label.match(/[A-Za-z0-9\u00C0-\u024F\u0400-\u04FF\u0600-\u06FF]/)
        return m ? m[0].toUpperCase() : "•"
    }
    readonly property real hue: {
        let h = 0
        for (let i = 0; i < label.length; i++)
            h = (h * 31 + label.charCodeAt(i)) % 360
        return h / 360
    }

    implicitWidth: size
    implicitHeight: size
    width: size
    height: size

    IconImage {
        id: img
        anchors.fill: parent
        visible: !root.missing
        implicitSize: root.size
        mipmap: true
        backer.sourceSize: Qt.size(root.pixels, root.pixels)
        backer.smooth: true
        source: root.source
    }

    Item {
        anchors.fill: parent
        visible: root.missing

        Rectangle {
            anchors.fill: parent
            anchors.margins: root.size * 0.04
            radius: root.size * 0.25
            antialiasing: true
            border.width: 1
            border.color: "#26FFFFFF"
            gradient: Gradient {
                GradientStop { position: 0.0; color: Qt.hsla(root.hue, 0.2, 0.36, 1) }
                GradientStop { position: 1.0; color: Qt.hsla(root.hue, 0.24, 0.24, 1) }
            }
        }

        Text {
            anchors.centerIn: parent
            text: root.letter
            color: "#E6FFFFFF"
            font.family: Theme.font
            font.pixelSize: Math.round(root.size * 0.42)
            font.weight: Font.DemiBold
            renderType: Text.NativeRendering
        }
    }
}
