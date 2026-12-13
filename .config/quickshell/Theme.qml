pragma Singleton
import Quickshell
import QtQuick

Singleton {
    // Main colors
    readonly property color bg: "#1C1C1E"
    readonly property color barBackground: "#00141416"

    // Surfaces
    readonly property color surface: "#12FFFFFF"
    readonly property color surfaceHover: "#21FFFFFF"
    readonly property color border: "#1AFFFFFF"

    // Text
    readonly property color text: "#F5F5F7"
    readonly property color textMuted: "#A1A1A6"

    // Accent
    readonly property color accent: "#0A84FF"

    // Holidays
    readonly property color holiday: "#FF6B6B"

    // Typography
    readonly property string font: "JetBrainsMono Nerd Font"
    readonly property string persianFont: "Vazirmatn"
    readonly property int fontSize: 13

    // Dimensions
    readonly property int barHeight: 37
}
