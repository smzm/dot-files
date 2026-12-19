import QtQuick
import ".."

// A number that rolls to its new value instead of jumping. Give it a
// monospaced font (the theme's is) and a fixed width so digits never push
// their neighbours around.
Text {
    id: root

    property real value: 0
    property var format: v => String(Math.round(v))
    property int duration: 600
    property real shown: value

    Behavior on shown { NumberAnimation { duration: root.duration; easing.type: Easing.OutCubic } }

    text: format(shown)
    color: Theme.text
    font.family: Theme.font
    font.pixelSize: 12 * Theme.fontScale
    textFormat: Text.PlainText
}
