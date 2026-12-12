import QtQuick
import QtQuick.Shapes

// Diagonal hatch lines ("////") painted in one colour. Used on items whose
// status is done, in the colour of the project the item belongs to, so a
// finished item reads as "struck through with stripes" instead of turning
// green. Fill the parent with it; `inset` keeps the stripes off rounded
// corners (about 0.3 x the corner radius is right).
Item {
    id: root

    property color color: "#ffffff"
    property real spacing: 7
    property real lineWidth: 1.4
    property real inset: 0

    // Stripes run from bottom-left to top-right.
    readonly property var stripes: {
        const w = Math.max(0, width), h = Math.max(0, height)
        const out = []
        if (w <= 0 || h <= 0 || spacing < 2)
            return out
        for (let k = -h; k < w; k += spacing)
            out.push([Qt.point(k, h), Qt.point(k + h, 0)])
        return out
    }

    Item {
        anchors.fill: parent
        anchors.margins: root.inset
        clip: true

        Shape {
            anchors.fill: parent
            preferredRendererType: Shape.CurveRenderer
            ShapePath {
                strokeColor: root.color
                strokeWidth: root.lineWidth
                fillColor: "transparent"
                capStyle: ShapePath.FlatCap
                PathMultiline { paths: root.stripes }
            }
        }
    }
}
