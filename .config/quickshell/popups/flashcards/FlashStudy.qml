import QtQuick
import QtQuick.Effects
import QtQuick.Shapes
import "../../common"
import "Flash.js" as Flash

// Studying one deck.
//
// The card never reflows. How far the answer is revealed is one number,
// `reveal` (0 to 1), and every position and fade is computed from it: the
// question glides up as the answer rises into the freed space, the "Show
// answer" button sinks while the four rating buttons climb into its place.
//
// Rating a card sends it away (left for Hard, Good and Easy; down for Again)
// and the next one comes up from the pile behind it. The face the page shows
// is its own copy of the card (`shownCard`), so it stays put while the next
// card is already known to the data.
Item {
    id: page

    property color tint2: Theme.accent
    property bool active: false

    signal leave()

    // For the tests.
    readonly property alias textScroller: scroller
    readonly property alias questionBlocks: qCol
    readonly property alias answerBlocks: aCol
    readonly property alias answerBlock: aBlock
    readonly property alias cardFace: face

    // ---- state ---------------------------------------------------------------
    property var shownCard: null
    property bool revealed: false
    property real reveal: 0
    property bool flying: false
    property real shownAt: 0
    // 0 while the card is out of sight, 1 once it sits on the pile.
    property real enterT: 1
    property real flyX: 0
    property real flyY: 0
    property real flyRot: 0
    property real flyOp: 1
    // Once the answer is shown, the answer leads and the question is small.
    // Reading the question again (wheel up, click it, or Up) hands the lead
    // back to it: qFocusT glides 0 (answer leads) to 1 (question leads).
    property bool qFocus: false
    property real qFocusT: 0

    readonly property real dockH: 68
    readonly property bool done: FlashData.studyDone && !flying
    readonly property bool cardReady: shownCard !== null && !FlashData.studyDone
    property real readyT: cardReady ? 1 : 0
    property real doneT: done ? 1 : 0
    readonly property int remaining: FlashData.counts["new"] + FlashData.counts.learn + FlashData.counts.review
    readonly property real progress: FlashData.answered / Math.max(1, FlashData.answered + remaining)
    readonly property real hue: Flash.hue((FlashData.studyName || "").split("::")[0])
    readonly property color deckColor: Qt.hsla(hue, 0.7, 0.6, 1)

    Behavior on readyT { NumberAnimation { duration: 320; easing.type: Easing.OutCubic } }
    Behavior on doneT { NumberAnimation { duration: 520; easing.type: Easing.BezierSpline; easing.bezierCurve: [0.2, 0, 0, 1, 1, 1] } }

    function ease(t) { return Math.max(0, Math.min(1, t)) }

    // ---- showing cards ---------------------------------------------------------
    function present(card) {
        shownCard = card
        revealAnim.stop()
        revealed = false
        reveal = 0
        scrollAnim.stop()
        revealScrollAnim.stop()
        qFocusAnim.stop()
        qFocus = false
        qFocusT = 0
        scroller.contentY = 0
        shownAt = Date.now()
        flyX = 0
        flyY = 0
        flyRot = 0
        flyOp = 1
        enterT = 0
        enterAnim.restart()
        if (card && FlashData.autoplay && card.frontAudio.length > 0)
            FlashData.playAudio(card.frontAudio[0])
    }

    function presentCurrent() {
        if (!FlashData.studying)
            return
        const next = FlashData.current
        if (next && !FlashData.studyDone) {
            if (!shownCard || shownCard.id !== next.id)
                present(next)
        } else if (!flying) {
            shownCard = null
        }
    }

    function setQFocus(on) {
        if (!revealed || flying || qFocus === on)
            return
        qFocus = on
        qFocusAnim.stop()
        qFocusAnim.to = on ? 1 : 0
        qFocusAnim.restart()
        if (on) {
            revealScrollAnim.stop()
            scrollAnim.stop()
            scrollAnim.to = 0
            scrollAnim.restart()
        }
    }

    // Where a card taller than the face ends up scrolled once its answer is
    // fully shown, worked out from the final sizes so the scroll can travel
    // with the reveal instead of starting after it. -1 when the card fits.
    function revealedScrollTarget() {
        const qScale = Math.max(12, scroller.qBase * 0.64) / scroller.qBase
        const qShown = qCol.height * qScale
        const total = scroller.qHead + qShown + 24 + aCol.height + 36
        const room = Math.max(scroller.height, 2 * scroller.padV + total) - scroller.height
        if (room <= 1)
            return -1
        const y0 = Math.max(scroller.padV, (scroller.height - total) / 2)
        return Math.min(room, Math.max(0, y0 + scroller.qHead + qShown - 6))
    }

    function showAnswer() {
        if (!cardReady || revealed || flying)
            return
        revealed = true
        revealAnim.to = 1
        revealAnim.restart()
        const target = revealedScrollTarget()
        if (target >= 0) {
            scrollAnim.stop()
            revealScrollAnim.to = target
            revealScrollAnim.restart()
        }
        if (FlashData.autoplay && shownCard.backAudio.length > 0)
            FlashData.playAudio(shownCard.backAudio[0])
    }

    // Once the answer has settled, a card that is still taller than the face
    // (a very long answer) is scrolled so the answer, not the question, is in
    // view. Most cards fit: the question shrinks to make room.
    function settleScroll() {
        if (qFocus)
            return
        revealScrollAnim.stop()
        scrollAnim.stop()
        const room = scroller.contentHeight - scroller.height
        if (room > 1) {
            scrollAnim.to = Math.min(room, Math.max(0, aBlock.y - 6))
            scrollAnim.restart()
        }
    }

    function rate(rating) {
        if (!cardReady || !revealed || flying)
            return
        flying = true
        const taken = Date.now() - shownAt
        flyAway.again = rating === 1
        FlashData.answer(rating, taken)
        flyAway.restart()
    }

    function landed() {
        // The old card is gone: bring the next one, or the wait.
        flying = false
        flyX = 0
        flyY = 0
        flyRot = 0
        flyOp = 1
        const next = FlashData.current
        if (next && !FlashData.studyDone)
            present(next)
        else
            shownCard = null
    }

    function playPrimary() {
        if (!shownCard)
            return
        const side = revealed && shownCard.backAudio.length > 0 ? shownCard.backAudio : shownCard.frontAudio
        if (side.length > 0)
            FlashData.playAudio(side[0])
    }

    NumberAnimation { id: revealAnim; target: page; property: "reveal"; duration: 460
        easing.type: Easing.BezierSpline; easing.bezierCurve: [0.2, 0, 0, 1, 1, 1]
        onFinished: page.settleScroll() }
    NumberAnimation { id: qFocusAnim; target: page; property: "qFocusT"; duration: 340
        easing.type: Easing.OutCubic
        onFinished: page.settleScroll() }
    NumberAnimation { id: revealScrollAnim; target: scroller; property: "contentY"; duration: 460
        easing.type: Easing.BezierSpline; easing.bezierCurve: [0.2, 0, 0, 1, 1, 1] }
    NumberAnimation { id: scrollAnim; target: scroller; property: "contentY"; duration: 320
        easing.type: Easing.OutCubic }
    NumberAnimation { id: enterAnim; target: page; property: "enterT"; from: 0; to: 1; duration: 380
        easing.type: Easing.OutCubic }

    SequentialAnimation {
        id: flyAway
        property bool again: false
        ParallelAnimation {
            NumberAnimation { target: page; property: "flyX"; to: flyAway.again ? 0 : -page.width * 1.1
                duration: 240; easing.type: Easing.InCubic }
            NumberAnimation { target: page; property: "flyY"; to: flyAway.again ? stage.height * 0.55 : -14
                duration: 240; easing.type: Easing.InCubic }
            NumberAnimation { target: page; property: "flyRot"; to: flyAway.again ? 5 : -9
                duration: 240; easing.type: Easing.InCubic }
            SequentialAnimation {
                PauseAnimation { duration: 90 }
                NumberAnimation { target: page; property: "flyOp"; to: 0; duration: 150 }
            }
        }
        ScriptAction { script: page.landed() }
    }

    Connections {
        target: FlashData
        function onCurrentChanged() { if (!page.flying) page.presentCurrent() }
        function onStudyDoneChanged() { if (!page.flying) page.presentCurrent() }
        function onStudyingChanged() {
            if (FlashData.studying) {
                clearTimer.stop()
                page.flying = false
                flyAway.stop()
                page.shownCard = null
                page.revealed = false
                page.reveal = 0
                qFocusAnim.stop()
                page.qFocus = false
                page.qFocusT = 0
                page.presentCurrent()
            } else {
                clearTimer.restart()
            }
        }
    }

    // After the page has slid away, forget the last card.
    Timer {
        id: clearTimer
        interval: 700
        onTriggered: {
            page.shownCard = null
            page.revealed = false
            page.reveal = 0
            qFocusAnim.stop()
            page.qFocus = false
            page.qFocusT = 0
        }
    }

    Shortcut {
        sequences: ["Space", "Return", "Enter"]
        enabled: page.active && FlashData.studying && !page.flying
        onActivated: {
            if (page.done)
                page.leave()
            else if (!page.revealed)
                page.showAnswer()
            else
                page.rate(3)
        }
    }
    Shortcut { sequence: "1"; enabled: page.active && FlashData.studying; onActivated: page.rate(1) }
    Shortcut { sequence: "2"; enabled: page.active && FlashData.studying; onActivated: page.rate(2) }
    Shortcut { sequence: "3"; enabled: page.active && FlashData.studying; onActivated: page.rate(3) }
    Shortcut { sequence: "4"; enabled: page.active && FlashData.studying; onActivated: page.rate(4) }
    Shortcut { sequence: "Up"; enabled: page.active && FlashData.studying && page.revealed; onActivated: page.setQFocus(true) }
    Shortcut { sequence: "Down"; enabled: page.active && FlashData.studying && page.revealed; onActivated: page.setQFocus(false) }
    Shortcut { sequence: "R"; enabled: page.active && FlashData.studying; onActivated: page.playPrimary() }

    // ---- top: deck and counts, progress -------------------------------------------
    Item {
        id: top

        width: parent.width
        height: 26

        Row {
            anchors { left: parent.left; right: counters.left; rightMargin: 10; verticalCenter: parent.verticalCenter }
            spacing: 8

            Rectangle {
                width: 8
                height: 8
                radius: 4
                anchors.verticalCenter: parent.verticalCenter
                color: page.deckColor
            }
            Text {
                anchors.verticalCenter: parent.verticalCenter
                width: parent.width - 16
                text: FlashData.studyName.replace(/::/g, "  \u203A  ")
                elide: Text.ElideLeft
                color: Theme.textMuted
                font.family: Flash.needsPersianFont(text) ? Theme.persianFont : Theme.font
                font.pixelSize: 11 * Theme.fontScale
                font.weight: Font.DemiBold
            }
        }

        Row {
            id: counters
            anchors { right: parent.right; verticalCenter: parent.verticalCenter }
            spacing: 12

            component Counter: Row {
                property string kind: "new"
                property int count: 0
                readonly property bool on: page.shownCard !== null && page.shownCard.kind === kind
                spacing: 4
                Rectangle {
                    width: 6; height: 6; radius: 3
                    anchors.verticalCenter: parent.verticalCenter
                    color: Flash.KINDS[parent.kind].color
                    scale: parent.on ? 1.3 : 1
                    Behavior on scale { NumberAnimation { duration: 200; easing.type: Easing.OutBack } }
                }
                CountText {
                    anchors.verticalCenter: parent.verticalCenter
                    value: parent.count
                    duration: 350
                    color: parent.on ? Flash.KINDS[parent.kind].color : Theme.textMuted
                    font.pixelSize: 11 * Theme.fontScale
                    font.weight: parent.on ? Font.Bold : Font.DemiBold
                    font.underline: parent.on
                }
            }

            Counter { kind: "new"; count: FlashData.counts["new"] }
            Counter { kind: "learn"; count: FlashData.counts.learn }
            Counter { kind: "review"; count: FlashData.counts.review }
        }
    }

    Rectangle {
        id: track
        y: top.height + 4
        width: parent.width
        height: 4
        radius: 2
        color: Theme.surface
        clip: true

        Rectangle {
            height: parent.height
            width: track.width * page.progress
            radius: 2
            gradient: Gradient {
                orientation: Gradient.Horizontal
                GradientStop { position: 0; color: page.deckColor }
                GradientStop { position: 1; color: Theme.accent }
            }
            Behavior on width { NumberAnimation { duration: 500; easing.type: Easing.OutCubic } }
        }
    }

    // ---- the stage ---------------------------------------------------------------
    Item {
        id: stage

        y: track.y + track.height + 12
        width: parent.width
        height: parent.height - y - page.dockH - 8

        readonly property real cardW: width - 12
        readonly property real cardH: height - 24

        // The pile behind the card.
        component Ghost: Rectangle {
            property int depth: 1
            property bool present: page.remaining > depth
            // Each card in the pile is a little narrower and a little lower, so
            // its bottom edge shows under the one in front.
            property real lift: page.flying ? 1 : 0
            width: stage.cardW * (1 - (depth - lift) * 0.07)
            height: stage.cardH
            x: (stage.width - width) / 2
            radius: 20
            antialiasing: true
            color: depth === 1 ? "#2A2A30" : "#242429"
            border.width: 1
            border.color: "#1AFFFFFF"
            opacity: present ? 1 : 0
            y: (depth - lift) * 11
            Behavior on opacity { NumberAnimation { duration: 260 } }
            Behavior on lift { NumberAnimation { duration: 240; easing.type: Easing.OutCubic } }
            // Tinted a little by the deck.
            Rectangle {
                anchors.fill: parent
                radius: parent.radius
                color: Theme.alpha(page.deckColor, 0.06)
            }
        }

        Ghost { depth: 2 }
        Ghost { depth: 1 }

        // The card itself, with its shadow.
        Item {
            id: cardBody

            width: stage.cardW
            height: stage.cardH
            x: (stage.width - width) / 2 + page.flyX
            y: page.flyY + (1 - page.enterT) * 9
            rotation: page.flyRot
            transformOrigin: Item.Bottom
            scale: 0.95 + 0.05 * page.enterT
            opacity: page.shownCard !== null ? page.flyOp * Math.min(1, 0.4 + page.enterT * 0.6) : 0
            visible: opacity > 0.01

            Rectangle {
                id: caster
                anchors.fill: parent
                radius: 20
                color: "#000000"
                visible: false
                layer.enabled: true
            }
            MultiEffect {
                anchors.fill: caster
                source: caster
                shadowEnabled: true
                shadowColor: "#000000"
                shadowOpacity: 0.6
                shadowBlur: 1.0
                shadowVerticalOffset: 8
                autoPaddingEnabled: true
            }

            // A hairline rim that is lit at the top and fades toward the bottom.
            Rectangle {
                id: rim

                anchors.fill: parent
                radius: 20
                antialiasing: true
                gradient: Gradient {
                    GradientStop { position: 0; color: "#52FFFFFF" }
                    GradientStop { position: 0.45; color: "#1CFFFFFF" }
                    GradientStop { position: 1; color: "#0AFFFFFF" }
                }
            }

            Rectangle {
                id: face

                anchors.fill: parent
                anchors.margins: 1
                radius: 19
                antialiasing: true
                clip: true
                gradient: Gradient {
                    GradientStop { position: 0; color: "#323238" }
                    GradientStop { position: 1; color: "#212125" }
                }

                // Showing the answer washes the whole card in "Seoul afterglow",
                // taken dark and blue: midnight navy with an indigo light on the
                // left and a cobalt one on the right. It is drawn once and only
                // its opacity follows `reveal`, so it costs nothing per frame.
                Item {
                    id: afterglow
                    anchors.fill: parent
                    opacity: page.reveal
                    visible: opacity > 0.005

                    Rectangle {
                        anchors.fill: parent
                        radius: face.radius
                        antialiasing: true
                        gradient: Gradient {
                            GradientStop { position: 0; color: "#141B35" }
                            GradientStop { position: 1; color: "#0C1020" }
                        }
                    }
                    FlashGlow {
                        anchors.fill: parent
                        cornerRadius: face.radius
                        cx: 0
                        cy: parent.height * 0.32
                        reach: parent.width * 1.0
                        tone: "#2A4690"
                        strength: 0.42
                    }
                    FlashGlow {
                        anchors.fill: parent
                        cornerRadius: face.radius
                        cx: parent.width
                        cy: parent.height * 0.78
                        reach: parent.width * 1.05
                        tone: "#3A589C"
                        strength: 0.46
                    }
                }


                // The lit top edge.
                Rectangle {
                    anchors { left: parent.left; right: parent.right; top: parent.top; leftMargin: 18; rightMargin: 18 }
                    height: 1
                    gradient: Gradient {
                        orientation: Gradient.Horizontal
                        GradientStop { position: 0; color: "#00FFFFFF" }
                        GradientStop { position: 0.5; color: "#66FFFFFF" }
                        GradientStop { position: 1; color: "#00FFFFFF" }
                    }
                }

                // What kind of card this is, and its sound.
                Row {
                    id: badgeRow
                    x: 14
                    y: 13
                    spacing: 6
                    readonly property var kind: page.shownCard ? Flash.KINDS[page.shownCard.kind] || Flash.KINDS.review
                        : Flash.KINDS.review

                    Rectangle {
                        height: 20
                        width: kindText.implicitWidth + 22
                        radius: 10
                        color: Theme.alpha(badgeRow.kind.color, 0.16)
                        Behavior on color { ColorAnimation { duration: 200 } }
                        Rectangle {
                            x: 8; width: 6; height: 6; radius: 3
                            anchors.verticalCenter: parent.verticalCenter
                            color: badgeRow.kind.color
                        }
                        Text {
                            id: kindText
                            x: 18
                            anchors.verticalCenter: parent.verticalCenter
                            text: badgeRow.kind.label
                            color: badgeRow.kind.color
                            font.family: Theme.font
                            font.pixelSize: 10 * Theme.fontScale
                            font.weight: Font.Bold
                        }
                    }
                }

                Rectangle {
                    id: soundBtn
                    readonly property bool has: page.shownCard !== null
                        && (page.shownCard.frontAudio.length > 0
                            || (page.revealed && page.shownCard.backAudio.length > 0))
                    anchors { right: parent.right; rightMargin: 12; top: parent.top; topMargin: 9 }
                    width: 28
                    height: 28
                    radius: 14
                    color: soundMouse.containsMouse ? "#2EFFFFFF" : "#16FFFFFF"
                    opacity: has ? 1 : 0
                    scale: has ? 1 : 0.6
                    visible: opacity > 0.01
                    Behavior on opacity { NumberAnimation { duration: 200 } }
                    Behavior on scale { NumberAnimation { duration: 280; easing.type: Easing.OutBack } }
                    Behavior on color { ColorAnimation { duration: 110 } }
                    Icon {
                        anchors.centerIn: parent
                        name: "volume"
                        size: 15
                        color: Theme.text
                    }
                    MouseArea {
                        id: soundMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: page.playPrimary()
                    }
                }

                // ---- the text, laid out from `reveal` ----
                Flickable {
                    id: scroller

                    anchors { fill: parent; topMargin: 42; bottomMargin: 10 }
                    clip: true
                    contentWidth: width
                    contentHeight: Math.max(height, 2 * padV + qHead + qCol.shownHeight + page.reveal * aBlock.height)
                    boundsBehavior: Flickable.StopAtBounds
                    interactive: contentHeight > height + 1
                    flickableDirection: Flickable.VerticalFlick

                    readonly property real padH: 22
                    readonly property real padV: 8
                    // Room for the small "QUESTION" label above the question.
                    readonly property real qHead: 22
                    readonly property real total: qHead + qCol.shownHeight + page.reveal * aBlock.height
                    readonly property real y0: Math.max(padV, (height - total) / 2)

                    readonly property string qText: page.shownCard ? Flash.sideText(page.shownCard.front) : ""
                    readonly property string aText: page.shownCard ? Flash.sideText(page.shownCard.back) : ""
                    readonly property real qBase: Flash.fontSizeFor(qText.length)
                    // The question gives way to the answer: it shrinks as the
                    // answer is revealed, so both fit and the answer leads.
                    readonly property real qSize: Math.max(12, qBase * (1 - 0.36 * page.reveal * (1 - page.qFocusT)))
                    readonly property real aBase: Math.max(15, Flash.fontSizeFor(aText.length) - 1)
                    // While the question is being re-read the answer steps back.
                    readonly property real aSize: Math.max(13, aBase * (1 - 0.22 * page.qFocusT))

                    component Blocks: Column {
                        id: blocks

                        property var model: []
                        // `size` is the size the text is meant to have right now
                        // (it shrinks and grows with the reveal). The text itself
                        // is laid out and drawn once at `baseSize` and the change
                        // is a GPU scale, so nothing is re-wrapped or re-rendered
                        // while the animation runs, and the line breaks never move.
                        property real size: 18
                        property real baseSize: size
                        property real fade: 1
                        property int weight: Font.Medium

                        readonly property real k: baseSize > 0 ? size / baseSize : 1
                        // The height the blocks occupy on screen, after scaling.
                        readonly property real shownHeight: height * k

                        width: scroller.width - 2 * scroller.padH
                        x: scroller.padH
                        spacing: 10
                        opacity: fade
                        scale: k
                        transformOrigin: Item.Top

                        Repeater {
                            model: blocks.model
                            delegate: Item {
                                id: blk
                                required property var modelData
                                readonly property bool isText: modelData.t === "text"
                                width: blocks.width
                                implicitHeight: isText ? label.implicitHeight : picture.height

                                Text {
                                    id: label
                                    visible: blk.isText
                                    width: parent.width
                                    horizontalAlignment: Text.AlignHCenter
                                    wrapMode: Text.Wrap
                                    textFormat: Text.RichText
                                    text: blk.isText ? blk.modelData.html.replace(/%ACCENT%/g, String(Theme.accent)) : ""
                                    color: Theme.text
                                    lineHeight: 1.24
                                    font.family: Flash.needsPersianFont(blk.modelData.html || "") ? Theme.persianFont : Theme.font
                                    renderType: Text.QtRendering
                                    font.pixelSize: blocks.baseSize * Theme.fontScale
                                    font.weight: blocks.weight
                                }

                                Item {
                                    id: picture
                                    visible: !blk.isText
                                    width: parent.width
                                    height: blk.isText ? 0 : (img.status === Image.Ready ? Math.min(180,
                                        Math.max(40, width * img.implicitHeight / Math.max(1, img.implicitWidth))) : 56)

                                    Image {
                                        id: img
                                        anchors.fill: parent
                                        source: blk.isText ? "" : blk.modelData.src
                                        fillMode: Image.PreserveAspectFit
                                        sourceSize.width: 720
                                        asynchronous: true
                                        smooth: true
                                        mipmap: true
                                        opacity: status === Image.Ready ? 1 : 0
                                        Behavior on opacity { NumberAnimation { duration: 240 } }
                                    }
                                    Rectangle {
                                        anchors.fill: parent
                                        radius: 12
                                        color: Theme.surface
                                        border.width: 1
                                        border.color: Theme.border
                                        visible: img.status !== Image.Ready
                                        Row {
                                            anchors.centerIn: parent
                                            spacing: 8
                                            Icon {
                                                anchors.verticalCenter: parent.verticalCenter
                                                name: "cloud"
                                                size: 15
                                                color: Theme.textMuted
                                            }
                                            Text {
                                                anchors.verticalCenter: parent.verticalCenter
                                                text: blk.isText || blk.modelData.src !== "" ? "Loading image\u2026"
                                                    : "Image not downloaded yet"
                                                color: Theme.textMuted
                                                font.family: Theme.font
                                                font.pixelSize: 11 * Theme.fontScale
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }

                    Text {
                        id: qLabel
                        x: scroller.padH
                        y: scroller.y0
                        width: scroller.width - 2 * scroller.padH
                        horizontalAlignment: Text.AlignHCenter
                        text: "QUESTION"
                        color: Theme.textMuted
                        font.family: Theme.font
                        font.pixelSize: 9 * Theme.fontScale
                        font.weight: Font.Bold
                        font.letterSpacing: 1.6
                        opacity: 0.8 - 0.35 * page.reveal * (1 - page.qFocusT)
                    }

                    // Wheel up at the top of the card gives the lead back to the
                    // question; wheel down gives it to the answer. It does not
                    // block the Flickable, so a long card still scrolls.
                    WheelHandler {
                        id: leadWheel
                        target: null
                        blocking: false
                        enabled: page.revealed && !page.flying
                        onWheel: event => {
                            if (event.angleDelta.y > 0 && scroller.contentY <= 1)
                                page.setQFocus(true)
                            else if (event.angleDelta.y < 0
                                     && scroller.contentY >= scroller.contentHeight - scroller.height - 1)
                                page.setQFocus(false)
                        }
                    }

                    Blocks {
                        id: qCol
                        y: scroller.y0 + scroller.qHead
                        model: page.shownCard ? page.shownCard.front : []
                        baseSize: scroller.qBase
                        size: scroller.qSize
                        weight: Font.DemiBold
                        fade: 1 - 0.45 * page.reveal * (1 - page.qFocusT)
                    }

                    // Click the small question to read it again, click the
                    // answer to go back to it.
                    MouseArea {
                        x: scroller.padH
                        y: qLabel.y
                        width: scroller.width - 2 * scroller.padH
                        height: scroller.qHead + qCol.shownHeight
                        enabled: page.revealed && !page.flying && !page.qFocus
                        cursorShape: Qt.PointingHandCursor
                        onClicked: page.setQFocus(true)
                    }

                    Item {
                        id: aBlock

                        x: scroller.padH
                        y: scroller.y0 + scroller.qHead + qCol.shownHeight + (1 - page.reveal) * 26
                        width: scroller.width - 2 * scroller.padH
                        height: 24 + aCol.shownHeight + 36
                        opacity: page.reveal * (1 - 0.4 * page.qFocusT)

                        // A rule that draws itself outward from the middle, with its label.
                        Item {
                            id: rule
                            y: 8
                            width: parent.width
                            height: 14

                            Rectangle {
                                anchors.verticalCenter: parent.verticalCenter
                                x: 0
                                width: (parent.width / 2 - 34) * page.reveal
                                height: 1
                                color: "#26FFFFFF"
                            }
                            Rectangle {
                                anchors.verticalCenter: parent.verticalCenter
                                anchors.right: parent.right
                                width: (parent.width / 2 - 34) * page.reveal
                                height: 1
                                color: "#26FFFFFF"
                            }
                            Text {
                                anchors.centerIn: parent
                                text: "ANSWER"
                                color: page.deckColor
                                font.family: Theme.font
                                font.pixelSize: 9 * Theme.fontScale
                                font.weight: Font.Bold
                                font.letterSpacing: 1.6
                            }
                        }

                        MouseArea {
                            y: 26
                            width: parent.width
                            height: aCol.shownHeight + 24
                            enabled: page.revealed && !page.flying && page.qFocus
                            cursorShape: Qt.PointingHandCursor
                            onClicked: page.setQFocus(false)
                        }

                        // The answer sits on its own tinted panel: it is where
                        // the eye should land.
                        Rectangle {
                            y: 26
                            width: parent.width
                            height: aCol.shownHeight + 24
                            radius: 14
                            antialiasing: true
                            // The card's background carries the colour now; this is
                            // only a darker inset so the answer still stands apart.
                            gradient: Gradient {
                                GradientStop { position: 0; color: "#24060A18" }
                                GradientStop { position: 1; color: "#40060A18" }
                            }
                            border.width: 1
                            border.color: "#1A5A7BC8"
                        }

                        Blocks {
                            id: aCol
                            x: 14
                            y: 38
                            width: parent.width - 28
                            model: page.shownCard ? page.shownCard.back : []
                            baseSize: scroller.aBase
                            size: scroller.aSize
                            weight: Font.DemiBold
                        }
                    }
                }

                // Soft edges when a long card scrolls.
                Rectangle {
                    anchors { left: parent.left; right: parent.right; top: parent.top; topMargin: 42 }
                    height: 18
                    opacity: scroller.contentY > 2 ? 1 : 0
                    Behavior on opacity { NumberAnimation { duration: 160 } }
                    gradient: Gradient {
                        GradientStop { position: 0; color: "#292930" }
                        GradientStop { position: 1; color: "#00292930" }
                    }
                }
                Rectangle {
                    anchors { left: parent.left; right: parent.right; bottom: parent.bottom }
                    height: 26
                    opacity: scroller.contentHeight - scroller.height - scroller.contentY > 2 ? 1 : 0
                    Behavior on opacity { NumberAnimation { duration: 160 } }
                    gradient: Gradient {
                        GradientStop { position: 0; color: "#00212125" }
                        GradientStop { position: 1; color: "#E6212125" }
                    }
                }
            }
        }

        // ---- waiting for the first cards ----
        Rectangle {
            id: shimmerBox

            width: stage.cardW
            height: stage.cardH
            x: (stage.width - width) / 2
            radius: 20
            clip: true
            color: "#26262B"
            border.width: 1
            border.color: "#1AFFFFFF"
            property real loadT: FlashData.studyLoading && page.shownCard === null ? 1 : 0
            opacity: loadT
            visible: opacity > 0.01
            Behavior on loadT { NumberAnimation { duration: 280 } }

            Rectangle {
                id: band
                width: 140
                height: parent.height * 1.6
                y: -parent.height * 0.3
                rotation: 16
                gradient: Gradient {
                    orientation: Gradient.Horizontal
                    GradientStop { position: 0; color: "#00FFFFFF" }
                    GradientStop { position: 0.5; color: "#18FFFFFF" }
                    GradientStop { position: 1; color: "#00FFFFFF" }
                }
                NumberAnimation on x {
                    from: -160
                    to: shimmerBox.width + 40
                    duration: 1300
                    loops: Animation.Infinite
                    running: shimmerBox.visible
                }
            }
            Column {
                anchors.centerIn: parent
                spacing: 12
                Repeater {
                    model: [0.62, 0.8, 0.46]
                    Rectangle {
                        required property real modelData
                        width: shimmerBox.width * modelData * 0.8
                        height: 12
                        radius: 6
                        anchors.horizontalCenter: parent.horizontalCenter
                        color: "#14FFFFFF"
                    }
                }
            }
        }

        // ---- the end of the session ----
        Item {
            id: donePanel

            width: parent.width
            height: parent.height
            y: (1 - page.doneT) * (stage.height * 0.5)
            opacity: page.doneT
            visible: opacity > 0.01

            property real sweep: 0
            property real tick: 0
            Connections {
                target: page
                function onDoneChanged() {
                    if (page.done) {
                        ringAnim.restart()
                    } else {
                        ringAnim.stop()
                        donePanel.sweep = 0
                        donePanel.tick = 0
                    }
                }
            }
            SequentialAnimation {
                id: ringAnim
                PauseAnimation { duration: 180 }
                NumberAnimation { target: donePanel; property: "sweep"; from: 0; to: 360; duration: 700
                    easing.type: Easing.OutCubic }
                NumberAnimation { target: donePanel; property: "tick"; from: 0; to: 1; duration: 420
                    easing.type: Easing.OutBack }
            }

            readonly property bool studied: FlashData.answered > 0
            readonly property var wait: FlashData.waiting

            Column {
                anchors.centerIn: parent
                width: parent.width - 16
                spacing: 12

                Item {
                    width: 96
                    height: 96
                    anchors.horizontalCenter: parent.horizontalCenter

                    Rectangle {
                        anchors.centerIn: parent
                        width: 84
                        height: 84
                        radius: 42
                        color: Theme.alpha(Flash.KINDS.review.color, 0.55)
                        layer.enabled: true
                        layer.effect: MultiEffect { blurEnabled: true; blurMax: 40; blur: 1.0 }
                        opacity: donePanel.tick * 0.6
                    }

                    Shape {
                        anchors.fill: parent
                        preferredRendererType: Shape.CurveRenderer
                        ShapePath {
                            strokeColor: "#1FFFFFFF"
                            strokeWidth: 5
                            fillColor: "transparent"
                            PathAngleArc { centerX: 48; centerY: 48; radiusX: 40; radiusY: 40; startAngle: 0; sweepAngle: 360 }
                        }
                        ShapePath {
                            strokeColor: Flash.KINDS.review.color
                            strokeWidth: 5
                            fillColor: "transparent"
                            capStyle: ShapePath.RoundCap
                            PathAngleArc { centerX: 48; centerY: 48; radiusX: 40; radiusY: 40; startAngle: -90
                                sweepAngle: donePanel.sweep }
                        }
                    }
                    Icon {
                        anchors.centerIn: parent
                        name: donePanel.studied ? "check" : "sparkle"
                        size: 38
                        strokeWidth: 2.4
                        color: Flash.KINDS.review.color
                        scale: donePanel.tick
                        opacity: donePanel.tick
                    }
                }

                Text {
                    width: parent.width
                    horizontalAlignment: Text.AlignHCenter
                    text: donePanel.studied ? "Session complete" : "All caught up"
                    color: Theme.text
                    font.family: Theme.font
                    font.pixelSize: 19 * Theme.fontScale
                    font.weight: Font.DemiBold
                }
                Text {
                    width: parent.width - 20
                    anchors.horizontalCenter: parent.horizontalCenter
                    horizontalAlignment: Text.AlignHCenter
                    wrapMode: Text.WordWrap
                    text: donePanel.studied
                        ? Flash.plural(FlashData.answered, "card", "cards") + " in "
                            + Flash.clock(((FlashData.studyEnded || Date.now()) - FlashData.studyStarted) / 1000)
                        : "Nothing in this deck is due right now."
                    color: Theme.textMuted
                    font.family: Theme.font
                    font.pixelSize: 12 * Theme.fontScale
                }

                Row {
                    anchors.horizontalCenter: parent.horizontalCenter
                    spacing: 8
                    visible: donePanel.studied
                    Repeater {
                        model: Flash.RATINGS
                        Rectangle {
                            required property var modelData
                            required property int index
                            width: 62
                            height: 40
                            radius: 11
                            color: Theme.alpha(modelData.to, 0.16)
                            border.width: 1
                            border.color: Theme.alpha(modelData.from, 0.28)
                            Column {
                                anchors.centerIn: parent
                                spacing: 1
                                Text {
                                    anchors.horizontalCenter: parent.horizontalCenter
                                    text: FlashData.ratings[parent.parent.index]
                                    color: parent.parent.modelData.from
                                    font.family: Theme.font
                                    font.pixelSize: 14 * Theme.fontScale
                                    font.weight: Font.Bold
                                }
                                Text {
                                    anchors.horizontalCenter: parent.horizontalCenter
                                    text: parent.parent.modelData.name
                                    color: Theme.textMuted
                                    font.family: Theme.font
                                    font.pixelSize: 9 * Theme.fontScale
                                }
                            }
                        }
                    }
                }

                Row {
                    anchors.horizontalCenter: parent.horizontalCenter
                    spacing: 7
                    visible: donePanel.wait !== null && donePanel.wait.learn > 0
                    Icon {
                        anchors.verticalCenter: parent.verticalCenter
                        name: "clock"
                        size: 14
                        color: Flash.KINDS.learn.color
                    }
                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        text: donePanel.wait ? Flash.plural(donePanel.wait.learn, "card", "cards")
                            + " still learning \u00B7 next in " + Flash.waitText(donePanel.wait.seconds) : ""
                        color: Flash.KINDS.learn.color
                        font.family: Theme.font
                        font.pixelSize: 11 * Theme.fontScale
                    }
                }
            }
        }
    }

    // ---- the dock: one slot, three states --------------------------------------------
    Item {
        id: dock

        y: parent.height - page.dockH
        width: parent.width
        height: page.dockH
        clip: true

        readonly property real travel: height + 12

        // Show answer.
        Rectangle {
            id: showBtn

            readonly property real away: Math.max(1 - page.readyT * (1 - page.reveal), page.doneT)
            property real lift: showMouse.containsMouse ? 1 : 0

            width: parent.width
            height: 52
            y: 8 + away * dock.travel
            radius: 15
            antialiasing: true
            scale: showMouse.pressed ? 0.98 : 1
            Behavior on scale { NumberAnimation { duration: 90 } }
            Behavior on lift { NumberAnimation { duration: 160 } }
            border.width: 1
            border.color: "#33FFFFFF"
            gradient: Gradient {
                orientation: Gradient.Horizontal
                GradientStop { position: 0; color: Qt.lighter(Theme.accent, 1.0 + showBtn.lift * 0.18) }
                GradientStop { position: 1; color: Qt.lighter(Qt.darker(page.tint2, 1.15), 1.0 + showBtn.lift * 0.18) }
            }

            Rectangle {
                x: 2; y: 2
                width: parent.width - 4
                height: parent.height * 0.5
                radius: 13
                gradient: Gradient {
                    GradientStop { position: 0; color: "#36FFFFFF" }
                    GradientStop { position: 1; color: "#00FFFFFF" }
                }
            }
            Row {
                anchors.centerIn: parent
                spacing: 9
                Icon {
                    anchors.verticalCenter: parent.verticalCenter
                    name: "eye"
                    size: 17
                    color: "#FFFFFF"
                }
                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    text: "Show answer"
                    color: "#FFFFFF"
                    font.family: Theme.font
                    font.pixelSize: 13 * Theme.fontScale
                    font.weight: Font.DemiBold
                }
                Rectangle {
                    anchors.verticalCenter: parent.verticalCenter
                    width: spaceLabel.implicitWidth + 12
                    height: 18
                    radius: 6
                    color: "#26000000"
                    Text {
                        id: spaceLabel
                        anchors.centerIn: parent
                        text: "Space"
                        color: "#D9FFFFFF"
                        font.family: Theme.font
                        font.pixelSize: 9 * Theme.fontScale
                        font.weight: Font.DemiBold
                    }
                }
            }
            MouseArea {
                id: showMouse
                anchors.fill: parent
                enabled: page.cardReady && !page.revealed && !page.flying
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: page.showAnswer()
            }
        }

        // Again, Hard, Good, Easy.
        Row {
            id: rateRow
            y: 0
            width: parent.width
            height: parent.height
            spacing: 8

            Repeater {
                model: Flash.RATINGS
                delegate: Rectangle {
                    id: rb

                    required property var modelData
                    required property int index

                    // Each button starts a little after the one before.
                    readonly property real rp: page.ease((page.reveal * 1.45 - index * 0.15))
                    readonly property real away: Math.max(1 - rp * page.readyT, page.doneT)
                    readonly property bool live: page.revealed && !page.flying && page.cardReady
                    property real lift: rateMouse.containsMouse && live ? 1 : 0
                    readonly property color cFrom: Qt.color(modelData.from)
                    readonly property color cTo: Qt.color(modelData.to)

                    width: (rateRow.width - 24) / 4
                    height: 58
                    y: 5 + away * dock.travel
                    radius: 14
                    antialiasing: true
                    scale: rateMouse.pressed && live ? 0.95 : 1
                    border.width: 1
                    border.color: Theme.alpha(rb.cFrom, 0.5 + rb.lift * 0.3)
                    Behavior on scale { NumberAnimation { duration: 90 } }
                    Behavior on lift { NumberAnimation { duration: 140 } }
                    // A deep base in the rating's own hue; the colour itself is
                    // the glow on top of it, so the buttons match the dark card.
                    gradient: Gradient {
                        GradientStop { position: 0; color: Qt.hsla(rb.cFrom.hslHue, 0.72, 0.31 + rb.lift * 0.04, 1) }
                        GradientStop { position: 1; color: Qt.hsla(rb.cTo.hslHue, 0.74, 0.17 + rb.lift * 0.03, 1) }
                    }

                    FlashGlow {
                        anchors.fill: parent
                        cornerRadius: rb.radius
                        cx: parent.width * 0.22
                        cy: 0
                        reach: parent.width * 1.05
                        tone: rb.cFrom
                        strength: 0.62 + rb.lift * 0.18
                    }
                    FlashGlow {
                        anchors.fill: parent
                        cornerRadius: rb.radius
                        cx: parent.width
                        cy: parent.height
                        reach: parent.width * 0.9
                        tone: rb.cTo
                        strength: 0.48 + rb.lift * 0.14
                    }

                    Rectangle {
                        x: 2; y: 2
                        width: parent.width - 4
                        height: parent.height * 0.5
                        radius: 12
                        gradient: Gradient {
                            GradientStop { position: 0; color: "#1CFFFFFF" }
                            GradientStop { position: 1; color: "#00FFFFFF" }
                        }
                    }
                    Column {
                        anchors.centerIn: parent
                        spacing: 2
                        Text {
                            anchors.horizontalCenter: parent.horizontalCenter
                            text: rb.modelData.name
                            color: "#FFFFFF"
                            font.family: Theme.font
                            font.pixelSize: 12 * Theme.fontScale
                            font.weight: Font.Bold
                        }
                        Text {
                            anchors.horizontalCenter: parent.horizontalCenter
                            visible: FlashData.showIntervals
                            text: page.shownCard && page.shownCard.labels ? page.shownCard.labels[rb.index] || "" : ""
                            color: Qt.lighter(rb.cFrom, 1.45)
                            font.family: Theme.font
                            font.pixelSize: 10 * Theme.fontScale
                        }
                    }
                    Text {
                        anchors { right: parent.right; top: parent.top; rightMargin: 7; topMargin: 5 }
                        text: rb.index + 1
                        color: "#99FFFFFF"
                        font.family: Theme.font
                        font.pixelSize: 8 * Theme.fontScale
                        font.weight: Font.Bold
                    }
                    MouseArea {
                        id: rateMouse
                        anchors.fill: parent
                        enabled: rb.live
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: page.rate(rb.index + 1)
                    }
                }
            }
        }

        // Back to the decks.
        GradientButton {
            id: backBtn
            width: parent.width
            height: 52
            y: 8 + (1 - page.doneT) * dock.travel
            label: "Back to decks"
            icon: "back"
            enabled: page.done
            onClicked: page.leave()
        }
    }
}
