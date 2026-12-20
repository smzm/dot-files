import QtQuick
import "../../common"
import "../flashcards"
import "../dictation"

// The language-learning card of the shared popup: Anki flashcards and
// dictation practice behind one switch. Both pages use the same size, so
// switching never moves the popup out from under the pointer.
Rectangle {
    id: card

    property bool active: false
    property real maxHeight: 660
    readonly property string tab: DictationData.tab
    readonly property bool typing: tab === "cards" ? flash.typing : dictation.typing
    readonly property bool browsing: DictationData.picking

    // Set by the host while the pointer is on the popup.
    property bool hovered: false
    readonly property bool wantsKeys: tab === "dictation" && dictation.wantsKeys
    onHoveredChanged: if (hovered && wantsKeys) dictation.focusAnswer()

    signal closeRequested()

    implicitWidth: 680
    implicitHeight: Math.min(660, maxHeight)
    radius: 18
    color: Theme.bg
    border.width: 1
    border.color: Theme.border

    // One animated position for both pages, on the same curve as the
    // flashcards' own page slides. Nothing slides while the popup is closed.
    property real pos: tab === "cards" ? 0 : 1
    Behavior on pos {
        enabled: card.active
        NumberAnimation { duration: 460; easing.type: Easing.BezierSpline; easing.bezierCurve: [0.2, 0, 0, 1, 1, 1] }
    }

    function reset() {
        if (tab === "cards")
            flash.reset()
    }
    function show(name) {
        if (name === tab)
            return
        DictationData.tab = name
        if (name === "cards")
            flash.reset()
    }

    Shortcut {
        sequence: "Ctrl+Tab"
        enabled: card.active
        onActivated: card.show(card.tab === "cards" ? "dictation" : "cards")
    }

    Segmented {
        id: switcher
        y: 16
        slideDuration: 320
        anchors.horizontalCenter: parent.horizontalCenter
        width: 300
        model: [{ id: "cards", label: "Flashcards", icon: "cards" },
                { id: "dictation", label: "Dictation", icon: "headphones" }]
        current: card.tab
        onPicked: id => card.show(id)
    }

    Item {
        y: switcher.y + switcher.height
        width: parent.width
        height: parent.height - y
        clip: true

        FlashCard {
            id: flash
            width: parent.width
            height: parent.height
            x: -card.pos * width
            visible: card.pos < 0.999
            color: "transparent"
            border.width: 0
            active: card.active && card.tab === "cards"
            onCloseRequested: card.closeRequested()
        }

        DictationCard {
            id: dictation
            x: (1 - card.pos) * parent.width + 16
            y: 16
            width: parent.width - 32
            height: parent.height - 32
            visible: card.pos > 0.001
            tint2: flash.tint2
            active: card.active && card.tab === "dictation"
            onCloseRequested: card.closeRequested()
        }
    }
}
