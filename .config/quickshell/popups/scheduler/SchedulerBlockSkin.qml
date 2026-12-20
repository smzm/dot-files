import QtQuick
import "SchedulerUtils.js" as SchedulerUtils
import "../../common"

// How a timeline block looks, painted inside the element the block opens into
// (a task row, a module or project summary card) while the two morph into each
// other. It is not a copy that flies by itself: it is a layer of the real
// element, so it is always exactly as big as that element and moves and resizes
// with it. As the morph runs the skin's box fades into the element's own box
// and the little marks that only a block has (its time, the bell, the status
// glyph, the colour edge) fade away, while the element's own marks fade in.
//
// A task's name is not drawn here (the row's own text travels). A module or
// project card has no name of its own, so `drawTitle` paints the block's name
// inside the box; it fades with the rest of the words and never leaves the box.
//
// `style` is what SchedulerDayColumn.heroStyle describes:
//   { radius, c0, c1, border, opacity,
//     bar:   { x, w, top, color, on } | null,
//     lines: [ { text, x, y, w, px, color, weight, strike } ],
//     glyph: { name, x, y, size, color } | null,
//     drill: { rx, y, size, name } | null,
//     bell:  { rx, y, size, on } | null,
//     hatch: { color, inset } | null }
// with every position in the block's own coordinates (its top-left corner).
Item {
    id: skin

    property var style: null
    property real radius: 11
    // How much of the block's box and of its words and marks still shows.
    property real surfaceAlpha: 1
    property real wordsAlpha: 1
    // Draw the block's name too (a summary card has no name of its own).
    property bool drawTitle: false

    visible: style !== null && (surfaceAlpha > 0.003 || wordsAlpha > 0.003)

    Rectangle {
        id: box
        anchors.fill: parent
        radius: skin.radius
        clip: true
        opacity: skin.surfaceAlpha
        border.width: 1
        border.color: skin.style ? skin.style.border : "transparent"
        gradient: Gradient {
            orientation: Gradient.Horizontal
            GradientStop { position: 0; color: skin.style ? skin.style.c0 : "transparent" }
            GradientStop { position: 1; color: skin.style ? skin.style.c1 : "transparent" }
        }

        // Done blocks: diagonal hatching in the project colour.
        SchedulerHatch {
            anchors.fill: parent
            visible: skin.style !== null && skin.style.hatch !== null && skin.style.hatch !== undefined
            inset: skin.style && skin.style.hatch ? skin.style.hatch.inset : 3
            color: skin.style && skin.style.hatch ? skin.style.hatch.color : "transparent"
        }

        // The colour edge: solid, or dotted for a block that lies in the past.
        Rectangle {
            readonly property var bar: skin.style ? skin.style.bar : null
            visible: bar !== null && bar.on === true
            x: bar ? bar.x : 0
            anchors {
                top: parent.top; bottom: parent.bottom
                topMargin: bar ? bar.top : 0; bottomMargin: bar ? bar.top : 0
            }
            width: bar ? bar.w : 0
            radius: width / 2
            color: bar ? bar.color : "transparent"
        }
        Item {
            readonly property var bar: skin.style ? skin.style.bar : null
            visible: bar !== null && bar.on !== true
            x: bar ? bar.x : 0
            y: 5
            width: 3
            height: box.height - 10
            Repeater {
                model: parent.visible ? Math.max(0, Math.floor((box.height - 10) / 6)) : 0
                delegate: Rectangle {
                    required property int index
                    y: index * 6
                    width: 3; height: 3; radius: 1.5
                    color: skin.style && skin.style.bar ? SchedulerUtils.colorAlpha(String(skin.style.bar.color), 0.8)
                        : "transparent"
                }
            }
        }
    }

    // Everything on the block except its name.
    Item {
        anchors.fill: parent
        opacity: skin.wordsAlpha

        Text {
            font.hintingPreference: Font.PreferDefaultHinting
            renderType: Text.NativeRendering
            readonly property var t: skin.style ? skin.style.title : null
            visible: skin.drawTitle && t !== null && t !== undefined
            x: t ? t.x : 0
            y: t ? t.y : 0
            width: t && t.w !== undefined ? Math.min(t.w, skin.width - x - 8) : implicitWidth
            text: t ? String(t.text) : ""
            color: t ? t.color : "transparent"
            font.family: Theme.font
            font.pixelSize: (t ? t.px : 12) * Theme.fontScale
            font.weight: t && t.weight !== undefined ? t.weight : Font.Normal
            font.strikeout: t ? t.strike === true : false
            elide: Text.ElideRight
            maximumLineCount: 1
        }

        Repeater {
            model: skin.style && skin.style.lines ? skin.style.lines : []
            delegate: Text {
                font.hintingPreference: Font.PreferDefaultHinting
                renderType: Text.NativeRendering
                required property var modelData
                x: modelData.x
                y: modelData.y
                width: modelData.w !== undefined ? modelData.w : implicitWidth
                text: String(modelData.text)
                color: modelData.color
                font.family: Theme.font
                font.pixelSize: modelData.px * Theme.fontScale
                font.weight: modelData.weight !== undefined ? modelData.weight : Font.Normal
                font.strikeout: modelData.strike === true
                elide: Text.ElideRight
                maximumLineCount: 1
            }
        }

        Icon {
            visible: skin.style !== null && skin.style.glyph !== null && skin.style.glyph !== undefined
            readonly property var g: skin.style ? skin.style.glyph : null
            x: g ? g.x : 0
            y: g ? g.y : 0
            name: g ? g.name : "check"
            size: g ? g.size : 11
            strokeWidth: 2.2
            color: g ? g.color : "transparent"
        }

        Item {
            id: drillSlot
            readonly property var d: skin.style ? skin.style.drill : null
            visible: d !== null && d !== undefined
            width: d ? d.size : 0
            height: width
            x: d ? skin.width - d.rx - d.size : 0
            y: d ? d.y : 0
            Rectangle {
                anchors.fill: parent
                radius: width / 2
                color: Theme.alpha(Theme.text, 0.1)
                border.width: 1
                border.color: Theme.alpha(Theme.text, 0.16)
            }
            Icon {
                anchors.centerIn: parent
                name: drillSlot.d && drillSlot.d.name ? drillSlot.d.name : "chevronright"
                size: parent.width < 18 ? 10 : 12
                strokeWidth: 2.3
                color: Theme.alpha(Theme.text, 0.6)
            }
        }

        Item {
            readonly property var b: skin.style ? skin.style.bell : null
            visible: b !== null && b !== undefined
            width: b ? b.size : 0
            height: width
            x: b ? skin.width - b.rx - b.size : 0
            y: b ? b.y : 0
            Rectangle {
                anchors.fill: parent
                radius: width / 2
                color: parent.b && parent.b.on ? Theme.alpha(Theme.accent, 0.26) : "transparent"
                border.width: parent.b && parent.b.on ? 1 : 0
                border.color: Theme.alpha(Theme.accent, 0.55)
            }
            Icon {
                anchors.centerIn: parent
                name: parent.b && parent.b.on ? "bell" : "belloff"
                size: parent.b && parent.b.size < 20 ? 10 : 12
                strokeWidth: 2.1
                color: parent.b && parent.b.on ? SchedulerUtils.lighten(String(Theme.accent), 0.3)
                    : Theme.alpha(Theme.text, 0.5)
            }
        }
    }
}
