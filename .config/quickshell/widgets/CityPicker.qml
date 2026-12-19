import QtQuick
import ".."
import "Cities.js" as Cities

// Header + search box + scrolling list of cities, shared by the world clock
// (replace one of its cities) and the weather card (pick the weather place).
// Fills whatever size it is given. Emits chosen(city) or cancelled().
Item {
    id: picker

    property string title: "Choose a city"
    property string subtitle: ""

    // Saved choice ("zone|City") that is marked as current.
    property string currentSpec: ""
    // Saved choices that cannot be picked again.
    property var takenSpecs: []

    signal chosen(var city)
    signal cancelled()

    readonly property int headerHeight: 48
    readonly property int sectionGap: 14

    property string query: ""
    readonly property var matches: Cities.search(picker.query)

    function specOf(spec) {
        return Cities.specOf(Cities.find(spec))
    }

    // Start fresh, with the search box ready for typing.
    onVisibleChanged: {
        if (visible) {
            searchInput.text = ""
            searchInput.forceActiveFocus()
        }
    }

    // ---- header ----
    Item {
        id: header
        width: parent.width
        height: picker.headerHeight

        Column {
            anchors {
                left: parent.left
                right: cancel.left
                rightMargin: 12
                verticalCenter: parent.verticalCenter
            }
            spacing: 4

            Text {
                width: parent.width
                text: picker.title
                elide: Text.ElideRight
                color: Theme.text
                font.family: Theme.font
                font.pixelSize: 20 * Theme.fontScale
                font.weight: Font.Medium
            }

            Text {
                width: parent.width
                text: picker.subtitle
                elide: Text.ElideRight
                color: Theme.textMuted
                font.family: Theme.font
                font.pixelSize: 12 * Theme.fontScale
            }
        }

        Rectangle {
            id: cancel

            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            width: cancelLabel.implicitWidth + 24
            height: 30
            radius: 10
            color: cancelArea.pressed ? Theme.border
                : cancelArea.containsMouse ? Theme.surfaceHover : Theme.surface

            Text {
                id: cancelLabel
                anchors.centerIn: parent
                text: "Cancel"
                color: Theme.text
                font.family: Theme.font
                font.pixelSize: 12 * Theme.fontScale
            }

            MouseArea {
                id: cancelArea
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: picker.cancelled()
            }
        }
    }

    // ---- search ----
    Rectangle {
        id: search

        y: picker.headerHeight + picker.sectionGap
        width: parent.width
        height: 40
        radius: 12
        color: Theme.surface
        border.width: 1
        border.color: searchInput.activeFocus ? Theme.accent : Theme.border

        Text {
            id: searchIcon
            x: 14
            anchors.verticalCenter: parent.verticalCenter
            text: String.fromCodePoint(0xF0349)
            color: Theme.textMuted
            font.family: Theme.font
            font.pixelSize: 16 * Theme.fontScale
        }

        TextInput {
            id: searchInput

            anchors {
                left: searchIcon.right
                leftMargin: 10
                right: parent.right
                rightMargin: 14
                verticalCenter: parent.verticalCenter
            }
            color: Theme.text
            selectionColor: Theme.accent
            selectedTextColor: "#FFFFFF"
            font.family: Theme.font
            font.pixelSize: 13 * Theme.fontScale
            clip: true
            selectByMouse: true

            onTextChanged: picker.query = text
            Keys.onEscapePressed: picker.cancelled()
            Keys.onReturnPressed: {
                const first = picker.matches.find(
                    c => picker.takenSpecs.indexOf(Cities.specOf(c)) < 0)
                if (first)
                    picker.chosen(first)
            }

            Text {
                visible: searchInput.text === ""
                anchors.verticalCenter: parent.verticalCenter
                text: "Search city or country"
                color: Theme.textMuted
                font: searchInput.font
            }
        }
    }

    // ---- list ----
    ListView {
        y: search.y + search.height + 8
        width: parent.width
        height: parent.height - y
        clip: true
        spacing: 2
        boundsBehavior: Flickable.StopAtBounds
        model: picker.matches

        delegate: Rectangle {
            id: item

            required property var modelData

            readonly property string spec: Cities.specOf(modelData)
            readonly property bool current: picker.specOf(picker.currentSpec) === spec
            readonly property bool taken: !current && picker.takenSpecs.indexOf(spec) >= 0

            width: ListView.view.width
            height: 40
            radius: 10
            color: itemArea.containsMouse && !taken ? Theme.surfaceHover
                : current ? Theme.surface : "transparent"
            opacity: taken ? 0.4 : 1

            Text {
                anchors {
                    left: parent.left
                    leftMargin: 14
                    right: status.left
                    rightMargin: 10
                    verticalCenter: parent.verticalCenter
                }
                text: item.modelData.name
                elide: Text.ElideRight
                color: Theme.text
                font.family: Theme.font
                font.pixelSize: 13 * Theme.fontScale
            }

            Text {
                id: status
                anchors {
                    right: parent.right
                    rightMargin: 14
                    verticalCenter: parent.verticalCenter
                }
                text: item.current ? "✓" : item.taken ? "In use" : item.modelData.country
                color: item.current ? Theme.accent : Theme.textMuted
                font.family: Theme.font
                font.pixelSize: (item.current ? 14 : 11) * Theme.fontScale
            }

            MouseArea {
                id: itemArea
                anchors.fill: parent
                hoverEnabled: true
                enabled: !item.taken
                cursorShape: Qt.PointingHandCursor
                onClicked: picker.chosen(item.modelData)
            }
        }
    }
}
