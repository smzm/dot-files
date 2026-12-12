import QtQuick
import "../../common"
import "Flash.js" as Flash

// Account and preferences.
Item {
    id: page

    property color tint2: Theme.accent
    property bool active: false
    property double now: Date.now()
    // Signing out removes this computer's copy, so it takes a second click.
    property bool confirming: false

    onActiveChanged: {
        if (active)
            now = Date.now()
        else
            confirming = false
    }

    Timer {
        interval: 30000
        repeat: true
        running: page.active
        onTriggered: page.now = Date.now()
    }
    Timer {
        id: confirmTimer
        interval: 3500
        onTriggered: page.confirming = false
    }

    // ---- the account ---------------------------------------------------------
    Rectangle {
        id: account

        width: parent.width
        height: 118
        radius: 18
        antialiasing: true
        color: Theme.surface
        border.width: 1
        border.color: Theme.border

        Rectangle {
            id: avatar
            x: 14
            y: 14
            width: 46
            height: 46
            radius: 23
            antialiasing: true
            gradient: Gradient {
                GradientStop { position: 0; color: Theme.accent }
                GradientStop { position: 1; color: page.tint2 }
            }
            Rectangle {
                x: 3; y: 3
                width: parent.width - 6
                height: parent.height * 0.46
                radius: 20
                gradient: Gradient {
                    GradientStop { position: 0; color: "#40FFFFFF" }
                    GradientStop { position: 1; color: "#00FFFFFF" }
                }
            }
            Text {
                anchors.centerIn: parent
                text: Flash.initial(FlashData.user)
                color: "#FFFFFF"
                font.family: Theme.font
                font.pixelSize: 19 * Theme.fontScale
                font.weight: Font.Bold
            }
        }

        Column {
            anchors { left: avatar.right; leftMargin: 12; right: parent.right; rightMargin: 14; verticalCenter: avatar.verticalCenter }
            spacing: 3

            Text {
                width: parent.width
                text: FlashData.user
                elide: Text.ElideMiddle
                color: Theme.text
                font.family: Theme.font
                font.pixelSize: 13 * Theme.fontScale
                font.weight: Font.DemiBold
            }
            Row {
                spacing: 6
                Rectangle {
                    width: 7; height: 7; radius: 3.5
                    anchors.verticalCenter: parent.verticalCenter
                    color: FlashData.choice !== null ? Theme.warning : Flash.KINDS.review.color
                    Behavior on color { ColorAnimation { duration: 200 } }
                }
                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    text: FlashData.syncing ? "Syncing\u2026"
                        : FlashData.mediaSyncing ? "Downloading images and audio\u2026"
                        : FlashData.lastSync > 0 ? "AnkiWeb \u00B7 synced " + Flash.ago(FlashData.lastSync, page.now)
                        : "AnkiWeb \u00B7 not synced yet"
                    color: Theme.textMuted
                    font.family: Theme.font
                    font.pixelSize: 10.5 * Theme.fontScale
                }
            }
        }

        Row {
            anchors { left: parent.left; right: parent.right; bottom: parent.bottom; margins: 14 }
            spacing: 8

            GradientButton {
                width: (parent.width - 8) * 0.5
                height: 36
                label: FlashData.syncing ? "Syncing\u2026" : "Sync now"
                icon: "retry"
                busy: FlashData.syncing
                enabled: !FlashData.syncing && FlashData.connected
                onClicked: FlashData.sync()
            }

            Rectangle {
                id: signOut

                width: (parent.width - 8) * 0.5
                height: 36
                radius: 11
                antialiasing: true
                scale: outMouse.pressed ? 0.97 : 1
                color: page.confirming ? Theme.alpha(Theme.critical, outMouse.containsMouse ? 0.32 : 0.22)
                    : outMouse.containsMouse ? Theme.surfaceHover : Theme.surface
                border.width: 1
                border.color: page.confirming ? Theme.critical : Theme.border
                Behavior on color { ColorAnimation { duration: 140 } }
                Behavior on border.color { ColorAnimation { duration: 140 } }
                Behavior on scale { NumberAnimation { duration: 90 } }

                Row {
                    anchors.centerIn: parent
                    spacing: 7
                    Icon {
                        anchors.verticalCenter: parent.verticalCenter
                        name: "logout"
                        size: 14
                        color: page.confirming ? Theme.critical : Theme.text
                    }
                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        text: page.confirming ? (FlashData.logoutNeedsForce ? "Sign out anyway?" : "Tap again to confirm")
                            : "Sign out"
                        color: page.confirming ? Theme.critical : Theme.text
                        font.family: Theme.font
                        font.pixelSize: 12 * Theme.fontScale
                        font.weight: Font.DemiBold
                    }
                }
                MouseArea {
                    id: outMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: {
                        if (!page.confirming) {
                            page.confirming = true
                            confirmTimer.restart()
                        } else {
                            confirmTimer.stop()
                            page.confirming = false
                            FlashData.logout(FlashData.logoutNeedsForce)
                        }
                    }
                }
            }
        }
    }

    // ---- preferences ----------------------------------------------------------
    Text {
        id: prefsLabel
        y: account.height + 16
        text: "PREFERENCES"
        color: Theme.textMuted
        font.family: Theme.font
        font.pixelSize: 10 * Theme.fontScale
        font.weight: Font.Bold
        font.letterSpacing: 1.2
        opacity: 0.8
    }

    component Pref: Rectangle {
        id: pref

        property string icon: ""
        property string title: ""
        property string detail: ""
        property string key: ""
        readonly property bool on: FlashData.settings[key] === true

        width: parent.width
        height: 54
        radius: 14
        antialiasing: true
        color: prefMouse.containsMouse ? Theme.surfaceHover : Theme.surface
        Behavior on color { ColorAnimation { duration: 120 } }

        Rectangle {
            id: chip
            x: 12
            anchors.verticalCenter: parent.verticalCenter
            width: 32
            height: 32
            radius: 10
            color: pref.on ? Theme.alpha(Theme.accent, 0.2) : "#14FFFFFF"
            Behavior on color { ColorAnimation { duration: 200 } }
            Icon {
                anchors.centerIn: parent
                name: pref.icon
                size: 16
                color: pref.on ? Theme.accent : Theme.textMuted
            }
        }
        Column {
            anchors { left: chip.right; leftMargin: 11; right: sw.left; rightMargin: 10; verticalCenter: parent.verticalCenter }
            spacing: 2
            Text {
                width: parent.width
                text: pref.title
                elide: Text.ElideRight
                color: Theme.text
                font.family: Theme.font
                font.pixelSize: 12 * Theme.fontScale
                font.weight: Font.DemiBold
            }
            Text {
                width: parent.width
                text: pref.detail
                elide: Text.ElideRight
                color: Theme.textMuted
                font.family: Theme.font
                font.pixelSize: 10 * Theme.fontScale
            }
        }
        Toggle {
            id: sw
            anchors { right: parent.right; rightMargin: 12; verticalCenter: parent.verticalCenter }
            on: pref.on
            onToggled: value => FlashData.setSetting(pref.key, value)
        }
        MouseArea {
            id: prefMouse
            anchors { left: parent.left; right: sw.left; top: parent.top; bottom: parent.bottom }
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: FlashData.setSetting(pref.key, !pref.on)
        }
    }

    Column {
        y: prefsLabel.y + prefsLabel.height + 8
        width: parent.width
        spacing: 6

        Pref { icon: "cloud"; key: "autoSync"; title: "Sync automatically"
            detail: "After studying, and every so often" }
        Pref { icon: "download"; key: "syncMedia"; title: "Images and audio"
            detail: "Download media so cards look right" }
        Pref { icon: "volume"; key: "autoplay"; title: "Play audio by itself"
            detail: "When a card or its answer appears" }
        Pref { icon: "clock"; key: "showIntervals"; title: "Show next intervals"
            detail: "Under Again, Hard, Good and Easy" }
    }
}
