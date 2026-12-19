pragma Singleton
import Quickshell
import QtQuick

Singleton {
    // Main colors
    readonly property color bg: "#1C1C1E"
    readonly property color barBackground: Qt.rgba(20 / 255, 20 / 255, 22 / 255,
        Math.max(0, Math.min(0.82, BarState.backgroundOpacity)))

    // Surfaces
    readonly property color surface: "#12FFFFFF"
    readonly property color surfaceHover: "#21FFFFFF"
    readonly property color border: "#1AFFFFFF"

    // Text
    readonly property color text: "#F5F5F7"
    readonly property color textMuted: "#A1A1A6"

    // Accent
    readonly property color accent: BarState.accentPreset === "violet" ? "#A78BFA"
        : BarState.accentPreset === "mint" ? "#62DDBB"
        : BarState.accentPreset === "rose" ? "#FB7185"
        : "#0A84FF"

    // Thermal states: normal stays white, high is warm yellow, critical red.
    readonly property color warning: "#FFD60A"
    readonly property color critical: "#FF453A"

    // Network gradients: calm (teal to indigo), warning (peach to rose),
    // critical (coral to wine). tint(level, t) picks a point along one.
    readonly property var tones: [["#67E8CF", "#6D7DF5"], ["#FFC3A0", "#D9689E"], ["#FF8A9B", "#A8285C"]]
    function tint(level, t) {
        const a = Qt.color(tones[level][0]), b = Qt.color(tones[level][1])
        return Qt.rgba(a.r + (b.r - a.r) * t, a.g + (b.g - a.g) * t, a.b + (b.b - a.b) * t, 1)
    }

    // Upload colours (pink to violet) pair with the teal-indigo of download.
    readonly property color upFrom: "#F0ABFC"
    readonly property color upTo: "#8B5CF6"
    function alpha(c, a) {
        const k = Qt.color(c)
        return Qt.rgba(k.r, k.g, k.b, a)
    }

    // Holidays
    readonly property color holiday: "#FF6B6B"

    // Typography
    readonly property string font: BarState.fontFamily
    readonly property string persianFont: "Vazirmatn"
    readonly property int fontSize: BarState.fontSize
    readonly property real fontScale: Math.max(0.77, Math.min(1.38, fontSize / 13))

    // Dimensions
    // Even on purpose: the 26 px pills and 24 px workspace cells then sit on
    // whole pixels, so nothing is blurred half a pixel off-centre.
    readonly property int barHeight: BarState.barSize === "compact" ? 34
        : BarState.barSize === "large" ? 46 : 38
}


