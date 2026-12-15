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

    // Thermal states: normal stays white, high is warm yellow, critical red.
    readonly property color warning: "#FFD60A"
    readonly property color critical: "#FF453A"

    // Holidays
    readonly property color holiday: "#FF6B6B"

    // Typography
    readonly property string font: "JetBrainsMono Nerd Font"
    readonly property string persianFont: "Vazirmatn"
    readonly property int fontSize: 13

    // Dimensions
    // Even on purpose: the 26 px pills and 24 px workspace cells then sit on
    // whole pixels, so nothing is blurred half a pixel off-centre.
    readonly property int barHeight: 38
}


