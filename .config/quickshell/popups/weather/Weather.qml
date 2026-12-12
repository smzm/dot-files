import QtQuick
import "../../common"

// The pill in the bar. Left-click opens and refreshes; right-click pins.
Rectangle {
    id: root

    readonly property alias hovered: mouse.containsMouse
    signal clicked()
    signal rightClicked()

    implicitWidth: row.implicitWidth + 18
    implicitHeight: 26
    radius: height / 2
    color: hovered ? Theme.surfaceHover : Theme.surface
    opacity: WeatherData.error ? 0.55 : 1

    Row {
        id: row
        anchors.centerIn: parent
        height: parent.height
        spacing: 7

        Text {
            height: parent.height
            verticalAlignment: Text.AlignVCenter
            text: WeatherData.ready
                ? WeatherData.glyph(WeatherData.current.code, WeatherData.current.isDay)
                : String.fromCodePoint(0xF0590)
            color: WeatherData.ready ? WeatherData.tint(WeatherData.current.temp) : Theme.textMuted
            font.family: Theme.font
            font.pixelSize: Theme.fontSize + 3
        }

        Text {
            height: parent.height
            verticalAlignment: Text.AlignVCenter
            text: WeatherData.ready ? Math.round(WeatherData.current.temp) + "°" : "--"
            color: Theme.text
            font.family: Theme.font
            font.pixelSize: Theme.fontSize
        }
    }

    MouseArea {
        id: mouse
        anchors.fill: parent
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        acceptedButtons: Qt.LeftButton | Qt.RightButton
        onClicked: mouse => {
            if (mouse.button === Qt.RightButton) {
                root.rightClicked()
            } else {
                WeatherData.refresh()
                root.clicked()
            }
        }
    }
}
