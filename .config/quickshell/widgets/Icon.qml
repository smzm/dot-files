import QtQuick
import QtQuick.Effects
import ".."

// Scalable SVG icon. Qt rasterizes each vector at 4x the display dimensions,
// then downsamples it with smooth filtering for crisp edges at small sizes.
Item {
    id: root

    property string name: "note"
    property color color: Theme.text
    property real size: 18
    // Kept for compatibility with existing Icon call sites; SVG strokes are
    // authored consistently at vector scale and rasterized at 4x resolution.
    property real strokeWidth: 2

    width: size
    height: size

    Image {
        id: sourceImage
        anchors.fill: parent
        source: Qt.resolvedUrl("../assets/icons/" + root.name + ".svg")
        sourceSize: Qt.size(Math.max(1, Math.ceil(root.size * 4)),
                            Math.max(1, Math.ceil(root.size * 4)))
        fillMode: Image.PreserveAspectFit
        asynchronous: true
        cache: true
        smooth: true
        mipmap: true
        visible: false
    }

    MultiEffect {
        anchors.fill: parent
        source: sourceImage
        colorization: 1.0
        colorizationColor: root.color
    }
}
