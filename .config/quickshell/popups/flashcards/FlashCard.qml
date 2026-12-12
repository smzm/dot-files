import QtQuick
import "../../common"
import "Flash.js" as Flash

// The flashcards card of the shared popup.
//
// It has one fixed size. Every page (sign-in, decks, studying, settings)
// sits at a place on a small grid and the viewport moves over the grid, so
// going from one page to another is always a slide, and nothing in the card
// is ever resized:
//
//      sign-in  ->  decks  ->  study          (left and right)
//                    |
//                  settings                   (up and down)
//
// The grid position is two animated numbers, so reversing half way (or
// jumping across several pages) glides straight to the new place.
Rectangle {
    id: card

    property bool active: false
    // The sign-in boxes have the keyboard: keep the popup open.
    readonly property bool typing: login.typing

    signal closeRequested()

    // For the tests.
    readonly property alias studyPage: study
    readonly property alias loginPage: login
    readonly property alias decksPage: decks
    readonly property alias settingsPage: settings

    readonly property int pad: 16
    implicitWidth: 400
    implicitHeight: 556
    radius: 18
    color: Theme.bg
    border.width: 1
    border.color: Theme.border

    // A second colour for gradients: the accent, turned a little round the wheel.
    readonly property color tint2: {
        const c = Qt.color(Theme.accent)
        return Qt.hsla((Math.max(0, c.hslHue) + 0.14) % 1, Math.max(0.55, c.hslSaturation), 0.55, 1)
    }

    property bool settingsOpen: false
    property double now: Date.now()

    readonly property string current: FlashData.studying ? "study"
        : (!FlashData.loaded || !FlashData.connected) ? "login"
        : settingsOpen ? "settings" : "decks"
    readonly property real targetX: current === "login" ? 0 : current === "study" ? 2 : 1
    readonly property real targetY: current === "settings" ? 1 : 0

    property real posX: targetX
    property real posY: targetY
    // The first answer from the helper may change the page; that is not a slide.
    property bool animateNav: false

    Behavior on posX {
        enabled: card.animateNav
        NumberAnimation { duration: 460; easing.type: Easing.BezierSpline; easing.bezierCurve: [0.2, 0, 0, 1, 1, 1] }
    }
    Behavior on posY {
        enabled: card.animateNav
        NumberAnimation { duration: 460; easing.type: Easing.BezierSpline; easing.bezierCurve: [0.2, 0, 0, 1, 1, 1] }
    }

    function reset() {
        if (!typing)
            settingsOpen = false
        now = Date.now()
        FlashData.opened()
    }

    onActiveChanged: {
        if (active) {
            now = Date.now()
            animateNav = true
        } else {
            FlashData.closed()
            login.blur()
        }
    }

    Timer {
        interval: 30000
        repeat: true
        running: card.active
        onTriggered: card.now = Date.now()
    }

    Connections {
        target: FlashData
        function onConnectedChanged() {
            if (!FlashData.connected)
                card.settingsOpen = false
        }
        function onNoticeSerialChanged() {
            toastHide.restart()
        }
    }

    Shortcut {
        sequence: "Escape"
        enabled: card.active
        onActivated: {
            if (login.typing)
                login.blur()
            else if (FlashData.choice !== null)
                FlashData.choice = null
            else if (FlashData.studying)
                FlashData.endStudy()
            else if (card.settingsOpen)
                card.settingsOpen = false
            else
                card.closeRequested()
        }
    }

    // ---- header ------------------------------------------------------------------
    readonly property string title: current === "study" ? (FlashData.studyName.split("::").pop() || "Studying")
        : current === "settings" ? "Settings"
        : "Flashcards"

    readonly property string subtitle: {
        if (current === "login")
            return FlashData.engine ? "Not connected" : "Setup needed"
        if (current === "settings")
            return "Account and preferences"
        if (current === "study") {
            const left = FlashData.counts["new"] + FlashData.counts.learn + FlashData.counts.review
            return FlashData.studyDone ? "Finished" : left > 0 ? Flash.plural(left, "card", "cards") + " left" : "Loading cards\u2026"
        }
        if (FlashData.syncing)
            return "Syncing with AnkiWeb\u2026"
        const head = FlashData.due > 0 ? Flash.plural(FlashData.due, "card", "cards") + " due today" : "All caught up"
        return FlashData.lastSync > 0 ? head + " \u00B7 synced " + Flash.ago(FlashData.lastSync, card.now) : head
    }

    Item {
        id: header

        x: card.pad
        y: card.pad
        width: parent.width - card.pad * 2
        height: 34

        Rectangle {
            id: badge

            width: 34
            height: 34
            radius: 11
            antialiasing: true
            gradient: Gradient {
                GradientStop { position: 0; color: Theme.accent }
                GradientStop { position: 1; color: card.tint2 }
            }

            Rectangle {
                x: 2; y: 2
                width: parent.width - 4
                height: parent.height * 0.46
                radius: 9
                gradient: Gradient {
                    GradientStop { position: 0; color: "#46FFFFFF" }
                    GradientStop { position: 1; color: "#00FFFFFF" }
                }
            }
            Icon {
                anchors.centerIn: parent
                name: "cards"
                size: 18
                strokeWidth: 1.9
                color: "#FFFFFF"
            }
            // A dot while cards are waiting.
            Rectangle {
                width: 9
                height: 9
                radius: 4.5
                color: Flash.KINDS["learn"].color
                border.width: 1.5
                border.color: Theme.bg
                anchors { right: parent.right; top: parent.top; rightMargin: -3; topMargin: -3 }
                scale: FlashData.due > 0 && card.current === "decks" ? 1 : 0
                Behavior on scale { NumberAnimation { duration: 320; easing.type: Easing.OutBack } }
            }
        }

        Column {
            id: titles
            anchors { left: badge.right; leftMargin: 11; right: buttons.left; rightMargin: 8; verticalCenter: parent.verticalCenter }
            spacing: 2

            FlashSlideText {
                width: parent.width
                text: card.title
                pixelSize: 14.5
                weight: Font.DemiBold
            }
            FlashSlideText {
                width: parent.width
                text: card.subtitle
                color: Theme.textMuted
                pixelSize: 10.5
            }
        }

        Item {
            id: buttons
            anchors { right: parent.right; verticalCenter: parent.verticalCenter }
            width: 64
            height: 30

            FlashHeaderButton {
                id: syncBtn
                x: 0
                icons: ["retry"]
                icon: "retry"
                shown: card.current === "decks" || card.current === "settings"
                spinning: FlashData.syncing
                enabled: !FlashData.syncing
                onClicked: FlashData.sync()
            }

            FlashHeaderButton {
                id: navBtn
                x: 34
                icons: ["sliders", "back"]
                icon: card.current === "decks" ? "sliders" : "back"
                shown: card.current !== "login"
                iconColor: card.current === "settings" ? Theme.accent : Theme.text
                onClicked: {
                    if (card.current === "decks")
                        card.settingsOpen = true
                    else if (card.current === "settings")
                        card.settingsOpen = false
                    else if (card.current === "study")
                        FlashData.endStudy()
                }
            }
        }
    }

    // ---- the pages ---------------------------------------------------------------------
    Item {
        id: viewport

        x: card.pad
        y: header.y + header.height + 14
        width: parent.width - card.pad * 2
        height: parent.height - y - card.pad
        clip: true

        component Place: Item {
            property real col: 0
            property real row: 0
            width: viewport.width
            height: viewport.height
            x: (col - card.posX) * width
            y: (row - card.posY) * height
            visible: x > -width && x < width && y > -height && y < height
        }

        Place {
            col: 0
            FlashLogin {
                id: login
                anchors.fill: parent
                tint2: card.tint2
                active: card.active && card.current === "login"
            }
        }

        Place {
            col: 1
            FlashDecks {
                id: decks
                anchors.fill: parent
                tint2: card.tint2
                active: card.active && card.current === "decks"
                onDeckClicked: id => FlashData.startStudy(id)
            }
        }

        Place {
            col: 2
            FlashStudy {
                id: study
                anchors.fill: parent
                tint2: card.tint2
                active: card.active && card.current === "study"
                onLeave: FlashData.endStudy()
            }
        }

        Place {
            col: 1
            row: 1
            FlashSettings {
                id: settings
                anchors.fill: parent
                tint2: card.tint2
                active: card.active && card.current === "settings"
            }
        }

        // ---- a decision: AnkiWeb and this copy have diverged ----
        Rectangle {
            id: scrim
            anchors.fill: parent
            color: "#000000"
            opacity: FlashData.choice !== null ? 0.5 : 0
            visible: opacity > 0.01
            Behavior on opacity { NumberAnimation { duration: 260 } }
            MouseArea {
                anchors.fill: parent
                enabled: FlashData.choice !== null
                onClicked: FlashData.choice = null
            }
        }

        Rectangle {
            id: choicePanel

            readonly property var choice: FlashData.choice
            property var lastChoice: ({ choices: [], message: "" })
            onChoiceChanged: {
                if (choice !== null)
                    lastChoice = choice
            }
            readonly property bool canDownload: lastChoice.choices.indexOf("download") >= 0
            readonly property bool canUpload: lastChoice.choices.indexOf("upload") >= 0

            width: parent.width
            height: 268
            y: FlashData.choice !== null ? parent.height - height : parent.height + 20
            radius: 18
            color: "#232327"
            border.width: 1
            border.color: Theme.alpha(Theme.warning, 0.45)
            visible: y < parent.height
            Behavior on y { NumberAnimation { duration: 420; easing.type: Easing.BezierSpline; easing.bezierCurve: [0.2, 0, 0, 1, 1, 1] } }

            Row {
                x: 16
                y: 16
                spacing: 10
                Rectangle {
                    width: 34; height: 34; radius: 11
                    color: Theme.alpha(Theme.warning, 0.16)
                    Icon {
                        anchors.centerIn: parent
                        name: "shieldalert"
                        size: 18
                        color: Theme.warning
                    }
                }
                Column {
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: 2
                    Text {
                        text: "Choose which copy to keep"
                        color: Theme.text
                        font.family: Theme.font
                        font.pixelSize: 13 * Theme.fontScale
                        font.weight: Font.DemiBold
                    }
                    Text {
                        text: "AnkiWeb and this computer have diverged"
                        color: Theme.textMuted
                        font.family: Theme.font
                        font.pixelSize: 10.5 * Theme.fontScale
                    }
                }
            }

            Column {
                x: 16
                y: 68
                width: parent.width - 32
                spacing: 7

                GradientButton {
                    width: parent.width
                    height: 40
                    visible: choicePanel.canDownload
                    label: "Use AnkiWeb\u2019s version"
                    icon: "download"
                    onClicked: FlashData.sync("download")
                }
                Text {
                    width: parent.width
                    visible: choicePanel.canDownload
                    text: "Replaces this computer\u2019s copy. Reviews not yet sent are lost."
                    wrapMode: Text.WordWrap
                    color: Theme.textMuted
                    font.family: Theme.font
                    font.pixelSize: 10 * Theme.fontScale
                }
                GradientButton {
                    width: parent.width
                    height: 40
                    visible: choicePanel.canUpload
                    tone: 2
                    label: "Keep this computer\u2019s version"
                    icon: "arrowup"
                    onClicked: FlashData.sync("upload")
                }
                Text {
                    width: parent.width
                    visible: choicePanel.canUpload
                    text: "Replaces what is on AnkiWeb, and every other device after it syncs."
                    wrapMode: Text.WordWrap
                    color: Theme.textMuted
                    font.family: Theme.font
                    font.pixelSize: 10 * Theme.fontScale
                }
            }

            Text {
                anchors { right: parent.right; rightMargin: 16; bottom: parent.bottom; bottomMargin: 12 }
                text: "Decide later"
                color: laterMouse.containsMouse ? Theme.text : Theme.textMuted
                font.family: Theme.font
                font.pixelSize: 11 * Theme.fontScale
                Behavior on color { ColorAnimation { duration: 120 } }
                MouseArea {
                    id: laterMouse
                    anchors { fill: parent; margins: -6 }
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: FlashData.choice = null
                }
            }
        }

        // ---- a short message ----
        Rectangle {
            id: toast

            property bool shown: false
            property string message: ""
            property string kind: "error"
            readonly property color tone: kind === "error" ? Theme.critical : Flash.KINDS.review.color

            width: parent.width
            height: 46
            y: shown ? parent.height - height : parent.height + 14
            radius: 14
            color: "#2A2A2F"
            border.width: 1
            border.color: Theme.alpha(tone, 0.5)
            opacity: shown && FlashData.choice === null ? 1 : 0
            visible: opacity > 0.01
            z: 5
            Behavior on y { NumberAnimation { duration: 380; easing.type: Easing.BezierSpline; easing.bezierCurve: [0.2, 0, 0, 1, 1, 1] } }
            Behavior on opacity { NumberAnimation { duration: 240 } }

            Icon {
                id: toastIcon
                x: 14
                anchors.verticalCenter: parent.verticalCenter
                name: toast.kind === "error" ? "shieldalert" : "check"
                size: 17
                color: toast.tone
            }
            Text {
                anchors { left: toastIcon.right; leftMargin: 11; right: parent.right; rightMargin: 14; verticalCenter: parent.verticalCenter }
                text: toast.message
                wrapMode: Text.WordWrap
                maximumLineCount: 2
                elide: Text.ElideRight
                color: Theme.text
                font.family: Theme.font
                font.pixelSize: 11 * Theme.fontScale
            }

            MouseArea {
                anchors.fill: parent
                onClicked: toast.shown = false
            }

            Connections {
                target: FlashData
                function onNoticeSerialChanged() {
                    toast.message = FlashData.notice
                    toast.kind = FlashData.noticeKind
                    toast.shown = FlashData.notice !== ""
                }
            }
        }
    }

    Timer {
        id: toastHide
        interval: 5000
        onTriggered: toast.shown = false
    }
}
