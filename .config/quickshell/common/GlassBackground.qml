import Quickshell
import QtQuick
import QtQuick.Effects

// Shared frosted-glass background for layer-shell surfaces.
//
// It draws the translucent tint, border, top sheen and optional soft shadow,
// and exposes a compositor blur region for the rounded shape through
// ext-background-effect-v1. The LyricPinWindow pill and the dock card both use
// this same component so every glass surface in the shell matches.
//
// Usage from any PanelWindow (or any other layer-shell window):
//
//   PanelWindow {
//       id: root
//       BackgroundEffect.blurRegion: glass.blurRegion
//
//       GlassBackground {
//           id: glass
//           anchors.fill: parent
//           radius: 20
//       }
//   }
//
// `blurRegion` is null while the glass is hidden or fully faded out, so the
// window never blurs more than the visible rounded surface.
//
// Tune `color` (tint including alpha), `radius`, `borderColor`, `sheenOpacity`
// and the shadow properties for different sections. The defaults are the
// pinned-lyric glass.
Item {
    id: root

    // Surface appearance. `color` includes the opacity, e.g. #660E0F13.
    property alias color: surface.color
    property alias radius: surface.radius
    property alias borderColor: surface.border.color
    property alias borderWidth: surface.border.width

    // The faint gloss along the top edge. Set to 0 for a flat glass pane.
    property real sheenOpacity: 1
    property color sheenColor: "#FFFFFF"

    // Optional soft drop shadow (MultiEffect), same look the dock used before.
    property bool shadowEnabled: false
    property color shadowColor: "#000000"
    property real shadowOpacity: 0.3
    property int shadowBlurMax: 64
    property real shadowBlurMultiplier: 2.0
    property real shadowBlur: 1.0
    property real shadowScale: 1.0
    property real shadowVerticalOffset: 0
    property real shadowHorizontalOffset: 0

    // Set to false when a section wants to suspend compositor blur without
    // hiding the pane. Callers bind their window's BackgroundEffect.blurRegion
    // to `blurRegion` and nothing else is needed.
    property bool blurEnabled: true

    readonly property bool blurActive: root.blurEnabled
        && root.visible && root.opacity > 0.005
    readonly property var blurRegion: root.blurActive ? region : null

    // The compositor blur region follows the rounded surface geometry, even
    // while the width/height animates.
    Region {
        id: region
        item: surface
        radius: Math.round(root.radius)
    }

    Rectangle {
        id: surface

        anchors.fill: parent
        radius: 20
        // A light smoke tint. The compositor blur does the frosting; the
        // layers below add the milky body, the lit edge and the depth.
        color: Qt.rgba(0.10, 0.11, 0.14, 0.14)
        border.width: 1
        border.color: Qt.rgba(1, 1, 1, 0.24)
        antialiasing: true

        // Shadow: one soft blur of the glass shape, rendered offscreen and
        // padded so the shadow is not clipped by the card bounds.
        layer.enabled: root.shadowEnabled
        layer.smooth: true
        layer.samples: 4
        layer.effect: MultiEffect {
            autoPaddingEnabled: true
            shadowEnabled: true
            shadowColor: root.shadowColor
            shadowOpacity: root.shadowOpacity
            blurMax: root.shadowBlurMax
            blurMultiplier: root.shadowBlurMultiplier
            shadowBlur: root.shadowBlur
            shadowScale: root.shadowScale
            shadowVerticalOffset: root.shadowVerticalOffset
            shadowHorizontalOffset: root.shadowHorizontalOffset
        }

        // Frosted body: a milky wash, lighter at the top and fading down, so
        // the pane reads as glass even over a flat wallpaper.
        Rectangle {
            anchors.fill: parent
            radius: parent.radius
            antialiasing: true
            visible: root.sheenOpacity > 0
            gradient: Gradient {
                GradientStop {
                    position: 0.0
                    color: Qt.rgba(root.sheenColor.r, root.sheenColor.g,
                        root.sheenColor.b, 0.12 * root.sheenOpacity)
                }
                GradientStop {
                    position: 0.5
                    color: Qt.rgba(root.sheenColor.r, root.sheenColor.g,
                        root.sheenColor.b, 0.04 * root.sheenOpacity)
                }
                GradientStop {
                    position: 1.0
                    color: Qt.rgba(root.sheenColor.r, root.sheenColor.g,
                        root.sheenColor.b, 0.015 * root.sheenOpacity)
                }
            }
        }

        // Light falling from the top left: a diagonal-feeling glow that
        // fades out before the middle.
        Rectangle {
            anchors.fill: parent
            radius: parent.radius
            antialiasing: true
            visible: root.sheenOpacity > 0
            gradient: Gradient {
                orientation: Gradient.Horizontal
                GradientStop {
                    position: 0.0
                    color: Qt.rgba(root.sheenColor.r, root.sheenColor.g,
                        root.sheenColor.b, 0.10 * root.sheenOpacity)
                }
                GradientStop {
                    position: 0.55
                    color: Qt.rgba(root.sheenColor.r, root.sheenColor.g,
                        root.sheenColor.b, 0)
                }
                GradientStop {
                    position: 1.0
                    color: Qt.rgba(root.sheenColor.r, root.sheenColor.g,
                        root.sheenColor.b, 0)
                }
            }
        }

        // Soft depth along the bottom edge.
        Rectangle {
            anchors.fill: parent
            radius: parent.radius
            antialiasing: true
            visible: root.sheenOpacity > 0
            gradient: Gradient {
                GradientStop { position: 0.0; color: Qt.rgba(0, 0, 0, 0) }
                GradientStop { position: 0.7; color: Qt.rgba(0, 0, 0, 0) }
                GradientStop { position: 1.0; color: Qt.rgba(0, 0, 0, 0.06 * root.sheenOpacity) }
            }
        }

        // Inner hairline just inside the border, for a thick-glass edge.
        Rectangle {
            anchors.fill: parent
            anchors.margins: 1
            radius: Math.max(0, parent.radius - 1)
            color: "transparent"
            border.width: 1
            border.color: Qt.rgba(root.sheenColor.r, root.sheenColor.g,
                root.sheenColor.b, 0.07 * root.sheenOpacity)
            antialiasing: true
            visible: root.sheenOpacity > 0
        }

        // Specular highlight: a thin bright line along the top edge that
        // fades to nothing at both ends.
        Rectangle {
            x: Math.round(parent.radius * 0.7)
            y: 1
            width: Math.max(0, parent.width - Math.round(parent.radius * 1.4))
            height: 1
            visible: root.sheenOpacity > 0
            gradient: Gradient {
                orientation: Gradient.Horizontal
                GradientStop { position: 0.0; color: Qt.rgba(1, 1, 1, 0) }
                GradientStop { position: 0.5; color: Qt.rgba(1, 1, 1, 0.55 * root.sheenOpacity) }
                GradientStop { position: 1.0; color: Qt.rgba(1, 1, 1, 0) }
            }
        }
    }
}
