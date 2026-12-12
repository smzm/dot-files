import QtQuick
import QtQuick.Effects
import "../../common"
import "Flash.js" as Flash

// The sign-in page. If Anki's engine is not installed yet, a second layer
// with the one-time setup slides up over the form (and away again), so the
// page never changes size.
Item {
    id: page

    property color tint2: Theme.accent
    property bool active: false
    readonly property bool typing: email.focused || password.focused
    readonly property bool needsSetup: !FlashData.engine
    property real setupT: needsSetup ? 1 : 0

    function blur() {
        email.blur()
        password.blur()
    }

    function submit() {
        if (FlashData.signingIn)
            return
        FlashData.login(email.text, password.text)
    }

    onActiveChanged: {
        if (!active) {
            blur()
            password.text = ""
            password.revealed = false
        }
    }

    Behavior on setupT { NumberAnimation { duration: 420; easing.type: Easing.BezierSpline; easing.bezierCurve: [0.2, 0, 0, 1, 1, 1] } }

    Connections {
        target: FlashData
        function onLoginErrorChanged() {
            if (FlashData.loginError !== "")
                shake.restart()
        }
        function onConnectedChanged() {
            if (FlashData.connected)
                password.text = ""
        }
    }

    // ---- hero ------------------------------------------------------------
    Item {
        id: hero

        anchors.horizontalCenter: parent.horizontalCenter
        y: 20
        width: 150
        height: 100

        // Soft light behind the cards.
        Rectangle {
            anchors.centerIn: parent
            width: 120
            height: 120
            radius: 60
            color: Theme.alpha(Theme.accent, 0.5)
            layer.enabled: true
            layer.effect: MultiEffect {
                blurEnabled: true
                blurMax: 56
                blur: 1.0
            }
        }

        Item {
            id: art
            anchors.centerIn: parent
            width: 96
            height: 96

            property real bob: 0
            y: bob

            SequentialAnimation on bob {
                running: page.active && page.visible
                loops: Animation.Infinite
                NumberAnimation { to: -3; duration: 1800; easing.type: Easing.InOutSine }
                NumberAnimation { to: 3; duration: 1800; easing.type: Easing.InOutSine }
            }

            component Slab: Rectangle {
                property color from: Theme.accent
                property color to: page.tint2
                width: 70
                height: 86
                radius: 16
                antialiasing: true
                anchors.centerIn: parent
                border.width: 1
                border.color: "#26FFFFFF"
                gradient: Gradient {
                    GradientStop { position: 0; color: from }
                    GradientStop { position: 1; color: to }
                }
            }

            Slab {
                from: Theme.alpha(Theme.accent, 0.35)
                to: Theme.alpha(page.tint2, 0.35)
                rotation: -16
                anchors.horizontalCenterOffset: -22
                anchors.verticalCenterOffset: 4
                scale: 0.86
            }
            Slab {
                from: Theme.alpha(Theme.accent, 0.6)
                to: Theme.alpha(page.tint2, 0.6)
                rotation: 14
                anchors.horizontalCenterOffset: 20
                anchors.verticalCenterOffset: 2
                scale: 0.93
            }
            Slab {
                id: front
                anchors.verticalCenterOffset: -2

                // Glass highlight across the top half.
                Rectangle {
                    x: 3
                    y: 3
                    width: parent.width - 6
                    height: parent.height * 0.46
                    radius: 13
                    gradient: Gradient {
                        GradientStop { position: 0; color: "#40FFFFFF" }
                        GradientStop { position: 1; color: "#00FFFFFF" }
                    }
                }
                Icon {
                    anchors.centerIn: parent
                    name: "cards"
                    size: 34
                    strokeWidth: 1.8
                    color: "#FFFFFF"
                }
            }
        }
    }

    Column {
        id: heading
        anchors.horizontalCenter: parent.horizontalCenter
        y: 130
        width: parent.width
        spacing: 5

        Text {
            width: parent.width
            horizontalAlignment: Text.AlignHCenter
            text: page.needsSetup ? "One-time setup" : "Connect AnkiWeb"
            color: Theme.text
            font.family: Theme.font
            font.pixelSize: 17 * Theme.fontScale
            font.weight: Font.DemiBold
        }
        Text {
            width: parent.width - 24
            anchors.horizontalCenter: parent.horizontalCenter
            horizontalAlignment: Text.AlignHCenter
            wrapMode: Text.WordWrap
            text: page.needsSetup
                ? "Flashcards talks to AnkiWeb with Anki\u2019s own engine, so your reviews count exactly as they do in Anki."
                : "Your decks, in the bar. Sign in once and they stay in sync with Anki on every device."
            color: Theme.textMuted
            font.family: Theme.font
            font.pixelSize: 11 * Theme.fontScale
            lineHeight: 1.15
        }
    }

    // ---- the form layer ----------------------------------------------------
    Item {
        id: formLayer

        x: 0
        y: 214 + page.setupT * 90
        width: parent.width
        height: 230
        opacity: 1 - page.setupT
        visible: opacity > 0.01

        Column {
            width: parent.width
            spacing: 10

            FlashField {
                id: email
                width: parent.width
                icon: "mail"
                placeholder: "AnkiWeb email"
                invalid: FlashData.loginError !== ""
                enabled: !FlashData.signingIn
                onAccepted: password.forceFocus()
                transform: Translate { id: shake1 }
            }

            FlashField {
                id: password
                width: parent.width
                icon: "lock"
                placeholder: "Password"
                secret: true
                invalid: FlashData.loginError !== ""
                enabled: !FlashData.signingIn
                onAccepted: page.submit()
                transform: Translate { id: shake2 }
            }

            // The reason, reserved so the button never moves.
            Item {
                width: parent.width
                height: 32
                clip: true

                Text {
                    id: err
                    width: parent.width
                    y: FlashData.loginError !== "" ? 2 : -height
                    opacity: FlashData.loginError !== "" ? 1 : 0
                    text: FlashData.loginError
                    wrapMode: Text.WordWrap
                    maximumLineCount: 2
                    elide: Text.ElideRight
                    color: Theme.critical
                    font.family: Theme.font
                    font.pixelSize: 11 * Theme.fontScale
                    Behavior on y { NumberAnimation { duration: 260; easing.type: Easing.OutCubic } }
                    Behavior on opacity { NumberAnimation { duration: 200 } }
                }
            }

            GradientButton {
                width: parent.width
                height: 42
                label: FlashData.signingIn ? "Signing in\u2026" : "Sign in"
                icon: FlashData.signingIn ? "" : "cloudcheck"
                busy: FlashData.signingIn
                enabled: email.text.trim() !== "" && password.text !== "" && !FlashData.signingIn
                onClicked: page.submit()
            }
        }

        Text {
            anchors { left: parent.left; right: parent.right; bottom: parent.bottom }
            horizontalAlignment: Text.AlignHCenter
            wrapMode: Text.WordWrap
            text: "Your password goes straight to AnkiWeb and is never saved. Only a sync token is kept on this computer."
            color: Theme.textMuted
            opacity: 0.75
            font.family: Theme.font
            font.pixelSize: 10 * Theme.fontScale
            lineHeight: 1.15
        }
    }

    SequentialAnimation {
        id: shake
        NumberAnimation { targets: [shake1, shake2]; property: "x"; to: -7; duration: 55 }
        NumberAnimation { targets: [shake1, shake2]; property: "x"; to: 6; duration: 80 }
        NumberAnimation { targets: [shake1, shake2]; property: "x"; to: -3; duration: 70 }
        NumberAnimation { targets: [shake1, shake2]; property: "x"; to: 0; duration: 60 }
    }

    // ---- the setup layer ---------------------------------------------------
    Item {
        id: setupLayer

        x: 0
        y: 214 + (1 - page.setupT) * 90
        width: parent.width
        height: 230
        opacity: page.setupT
        visible: opacity > 0.01

        Column {
            width: parent.width
            spacing: 12

            Rectangle {
                width: parent.width
                height: 74
                radius: 14
                color: Theme.surface
                border.width: 1
                border.color: Theme.border

                Row {
                    anchors { fill: parent; margins: 14 }
                    spacing: 12

                    Rectangle {
                        width: 44
                        height: 44
                        radius: 12
                        anchors.verticalCenter: parent.verticalCenter
                        gradient: Gradient {
                            GradientStop { position: 0; color: Theme.alpha(Theme.accent, 0.35) }
                            GradientStop { position: 1; color: Theme.alpha(page.tint2, 0.2) }
                        }
                        Icon {
                            anchors.centerIn: parent
                            name: "download"
                            size: 20
                            color: Theme.text
                        }
                    }
                    Column {
                        anchors.verticalCenter: parent.verticalCenter
                        width: parent.width - 56
                        spacing: 2
                        Text {
                            text: "Anki engine"
                            color: Theme.text
                            font.family: Theme.font
                            font.pixelSize: 12 * Theme.fontScale
                            font.weight: Font.DemiBold
                        }
                        Text {
                            width: parent.width
                            text: "About 60 MB, installed privately for the bar. Needs python3 and a connection."
                            wrapMode: Text.WordWrap
                            color: Theme.textMuted
                            font.family: Theme.font
                            font.pixelSize: 10 * Theme.fontScale
                        }
                    }
                }
            }

            Item {
                width: parent.width
                height: 30
                clip: true
                Text {
                    width: parent.width
                    y: FlashData.setupError !== "" ? 0 : -height
                    opacity: FlashData.setupError !== "" ? 1 : 0
                    text: FlashData.setupError
                    wrapMode: Text.WordWrap
                    maximumLineCount: 2
                    elide: Text.ElideRight
                    color: Theme.critical
                    font.family: Theme.font
                    font.pixelSize: 11 * Theme.fontScale
                    Behavior on y { NumberAnimation { duration: 260; easing.type: Easing.OutCubic } }
                    Behavior on opacity { NumberAnimation { duration: 200 } }
                }
            }

            GradientButton {
                width: parent.width
                height: 42
                label: FlashData.installing ? "Installing\u2026" : "Install engine"
                icon: "download"
                busy: FlashData.installing
                enabled: !FlashData.installing
                onClicked: FlashData.setup()
            }
        }
    }
}
