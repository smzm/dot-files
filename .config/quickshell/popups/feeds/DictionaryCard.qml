import QtQuick
import "Feeds.js" as Feeds
import "../../common"

// The meaning of the right-clicked word, over the paused transcript.
Rectangle {
    id: root

    // The view whose lookups are shown here.
    property var host: null
    property bool suppressed: false
    signal playRequested()
    // With this on, a click on the card's background closes it and plays on.
    property bool closeOnBackground: false

    function dismiss() {
        DictionaryData.close()
        playRequested()
    }

    // The last word shown stays on the card while it closes.
    property string word: ""
    property string meaning: ""
    property int fadeMs: 180

    function keep() {
        if (DictionaryData.word === "" || DictionaryData.owner !== host)
            return
        word = DictionaryData.word
        meaning = DictionaryData.meaning
    }

    Component.onCompleted: keep()
    onHostChanged: keep()

    Connections {
        target: DictionaryData
        function onWordChanged() { root.keep() }
        function onMeaningChanged() { root.keep() }
        function onOwnerChanged() { root.keep() }
    }

    radius: 10
    color: "#F21C1C1E"
    opacity: DictionaryData.owner === host && DictionaryData.word !== "" && !suppressed ? 1 : 0
    visible: opacity > 0.01
    Behavior on opacity { NumberAnimation { duration: root.fadeMs; easing.type: Easing.OutCubic } }

    // Keeps clicks from reaching the text underneath.
    MouseArea {
        anchors.fill: parent
        acceptedButtons: Qt.AllButtons
        onClicked: mouse => {
            if (root.closeOnBackground && mouse.button === Qt.LeftButton)
                root.dismiss()
        }
    }

    Text {
        x: 12
        y: 10
        width: parent.width - 90
        text: root.word
        textFormat: Text.PlainText
        elide: Text.ElideRight
        horizontalAlignment: Text.AlignLeft
        color: "#F5F5F7"
        font.family: Feeds.needsPersianFont(text) ? Theme.persianFont : Theme.font
        font.pixelSize: 17 * Theme.fontScale
        font.weight: Font.DemiBold
    }

    Row {
        anchors { right: parent.right; top: parent.top; margins: 6 }

        IconButton {
            size: 30
            iconSize: 14
            icon: "play"
            onClicked: root.dismiss()
        }

        IconButton {
            size: 30
            iconSize: 14
            icon: "close"
            onClicked: DictionaryData.close()
        }
    }

    Flickable {
        id: scroller

        anchors {
            fill: parent
            margins: 12
            topMargin: 44
        }
        clip: true
        contentHeight: body.height
        boundsBehavior: Flickable.StopAtBounds

        // The meaning's area is background too; dragging it still scrolls.
        MouseArea {
            width: scroller.width
            height: Math.max(scroller.height, body.height)
            enabled: root.closeOnBackground
            onClicked: root.dismiss()
        }

        Column {
            id: body

            width: parent.width
            spacing: 10

            // Persian lines start with a right-to-left mark, so they align right.
            Text {
                width: parent.width
                text: root.meaning
                textFormat: Text.PlainText
                wrapMode: Text.Wrap
                color: "#D6D6DB"
                font.family: Feeds.needsPersianFont(text) ? Theme.persianFont : Theme.font
                font.pixelSize: (Feeds.needsPersianFont(text) ? 13 : 12) * Theme.fontScale
                lineHeight: 1.4
            }

            Button {
                visible: DictionaryData.missing !== "" && !DictionaryData.busy
                implicitHeight: 30
                label: "Download Persian dictionary"
                icon: "download"
                kind: "tonal"
                onClicked: DictionaryData.fetchMissing()
            }
        }

        Connections {
            target: DictionaryData
            function onWordChanged() { scroller.contentY = 0 }
        }
    }
}
