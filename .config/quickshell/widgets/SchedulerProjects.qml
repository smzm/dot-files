import QtQuick
import ".."
import "SchedulerUtils.js" as SchedulerUtils

// Projects overview: the board's projects as a polished, scrollable list.
// Every card opens its detail page with a horizontal slide.
Item {
    id: root

    property var controller
    property var pageData: ({})
    readonly property var projects: SchedulerData.projects

    function reset() {
        flick.contentY = 0
    }

    Flickable {
        id: flick
        anchors.fill: parent
        clip: true
        contentWidth: width
        contentHeight: contentColumn.height + 28
        flickableDirection: Flickable.VerticalFlick
        boundsBehavior: Flickable.StopAtBounds

        Item {
            width: flick.width
            height: flick.contentHeight

            Column {
                id: contentColumn
                x: 14
                y: 10
                width: flick.width - 28
                spacing: 8

                Repeater {
                    model: root.projects
                    delegate: Rectangle {
                        id: cardItem
                        required property var modelData
                        required property int index

                        readonly property var summary: SchedulerUtils.projectSummary(modelData)
                        readonly property color tint: modelData.color || SchedulerUtils.COLORS[0]
                        readonly property bool hovered: cardMouse.containsMouse
                        property real enterY: 9

                        width: contentColumn.width
                        height: 90
                        radius: 15
                        color: hovered ? Theme.surfaceHover : Theme.surface
                        border.width: 1
                        border.color: hovered ? SchedulerUtils.colorAlpha(tint, 0.55) : Theme.alpha(Theme.text, 0.065)
                        opacity: 0
                        transform: Translate { y: cardItem.enterY }
                        scale: cardMouse.pressed ? 0.994 : 1
                        transformOrigin: Item.Center

                        Behavior on color { ColorAnimation { duration: 130 } }
                        Behavior on border.color { ColorAnimation { duration: 150 } }
                        Behavior on scale { NumberAnimation { duration: 90 } }

                        SequentialAnimation {
                            id: appear
                            PauseAnimation { duration: Math.min(cardItem.index, 10) * 26 }
                            ParallelAnimation {
                                NumberAnimation { target: cardItem; property: "opacity"; to: 1; duration: 240; easing.type: Easing.OutCubic }
                                NumberAnimation { target: cardItem; property: "enterY"; to: 0; duration: 300; easing.type: Easing.OutCubic }
                            }
                        }
                        Component.onCompleted: appear.start()

                        // Tinted project icon tile.
                        Rectangle {
                            id: iconTile
                            x: 12
                            anchors.verticalCenter: parent.verticalCenter
                            width: 42; height: 42; radius: 13
                            color: SchedulerUtils.colorAlpha(cardItem.tint, cardItem.hovered ? 0.24 : 0.16)
                            border.width: 1
                            border.color: SchedulerUtils.colorAlpha(cardItem.tint, 0.28)
                            scale: cardItem.hovered ? 1.04 : 1
                            Behavior on color { ColorAnimation { duration: 150 } }
                            Behavior on scale { NumberAnimation { duration: 180; easing.type: Easing.OutCubic } }

                            Icon {
                                anchors.centerIn: parent
                                name: cardItem.modelData.frozen ? "lock" : "folder"
                                size: 19
                                strokeWidth: 1.9
                                color: SchedulerUtils.lighten(cardItem.tint, 0.22)
                            }
                        }

                        Item {
                            anchors {
                                left: iconTile.right; leftMargin: 12
                                right: arrow.left; rightMargin: 8
                                top: parent.top; bottom: parent.bottom
                            }

                            Row {
                                id: titleRow
                                anchors { left: parent.left; right: parent.right; top: parent.top; topMargin: 13 }
                                spacing: 6

                                Text {
                                    anchors.verticalCenter: parent.verticalCenter
                                    width: parent.width - (frozenTag.visible ? frozenTag.width + 6 : 0)
                                    text: cardItem.modelData.name || "Untitled project"
                                    color: Theme.text
                                    font.family: Theme.font
                                    font.pixelSize: 13
                                    font.weight: Font.DemiBold
                                    elide: Text.ElideRight
                                }

                                Rectangle {
                                    id: frozenTag
                                    visible: !!cardItem.modelData.frozen
                                    anchors.verticalCenter: parent.verticalCenter
                                    width: frozenLabel.implicitWidth + 12
                                    height: 17
                                    radius: 6
                                    color: Theme.alpha(Theme.text, 0.08)
                                    Text {
                                        id: frozenLabel
                                        anchors.centerIn: parent
                                        text: "FROZEN"
                                        color: Theme.textMuted
                                        font.family: Theme.font
                                        font.pixelSize: 8
                                        font.weight: Font.DemiBold
                                        font.letterSpacing: 0.4
                                    }
                                }
                            }

                            Text {
                                anchors {
                                    left: parent.left; right: parent.right
                                    top: titleRow.bottom; topMargin: 5
                                }
                                text: String(cardItem.modelData.desc || "").trim() !== ""
                                    ? cardItem.modelData.desc
                                    : cardItem.summary.modules + (cardItem.summary.modules === 1 ? " module" : " modules")
                                        + "  ·  " + cardItem.summary.total + (cardItem.summary.total === 1 ? " task" : " tasks")
                                color: Theme.textMuted
                                font.family: Theme.font
                                font.pixelSize: 10
                                elide: Text.ElideRight
                            }

                            // Progress bar and numeric progress.
                            Item {
                                anchors { left: parent.left; right: parent.right; bottom: parent.bottom; bottomMargin: 13 }
                                height: 14

                                Rectangle {
                                    id: progressTrack
                                    anchors { left: parent.left; right: countText.left; rightMargin: 10; verticalCenter: parent.verticalCenter }
                                    height: 4
                                    radius: 2
                                    color: Theme.alpha(Theme.text, 0.09)

                                    Rectangle {
                                        height: parent.height
                                        radius: 2
                                        width: parent.width * cardItem.summary.pct / 100
                                        color: cardItem.tint

                                        Behavior on width { NumberAnimation { duration: 420; easing.type: Easing.OutCubic } }
                                    }
                                }
                                Text {
                                    id: countText
                                    anchors { right: parent.right; verticalCenter: parent.verticalCenter }
                                    width: 54
                                    horizontalAlignment: Text.AlignRight
                                    text: cardItem.summary.done + "/" + cardItem.summary.total
                                        + "  " + cardItem.summary.pct + "%"
                                    color: cardItem.summary.pct === 100 && cardItem.summary.total > 0
                                        ? SchedulerUtils.lighten(cardItem.tint, 0.35) : Theme.textMuted
                                    font.family: Theme.font
                                    font.pixelSize: 10
                                }
                            }
                        }

                        Icon {
                            id: arrow
                            anchors.verticalCenter: parent.verticalCenter
                            name: "chevronright"
                            size: 14
                            strokeWidth: 2.2
                            color: cardItem.hovered ? Theme.text : Theme.alpha(Theme.text, 0.3)
                            x: parent.width - width - 12 + (cardItem.hovered ? 2 : 0)
                            Behavior on x { NumberAnimation { duration: 160; easing.type: Easing.OutCubic } }
                            Behavior on color { ColorAnimation { duration: 140 } }
                        }

                        MouseArea {
                            id: cardMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: if (root.controller) root.controller.openProject(cardItem.modelData.id)
                        }
                    }
                }

                // Footer call to action, always available below the projects.
                Rectangle {
                    visible: root.projects.length > 0
                    width: contentColumn.width
                    height: 50
                    radius: 14
                    color: newMouse.containsMouse ? Theme.alpha(Theme.accent, 0.13) : "transparent"
                    border.width: 1
                    border.color: newMouse.containsMouse ? Theme.alpha(Theme.accent, 0.5) : Theme.alpha(Theme.text, 0.11)
                    scale: newMouse.pressed ? 0.99 : 1
                    Behavior on color { ColorAnimation { duration: 130 } }
                    Behavior on border.color { ColorAnimation { duration: 130 } }
                    Behavior on scale { NumberAnimation { duration: 90 } }

                    Row {
                        anchors.centerIn: parent
                        spacing: 7
                        Icon {
                            anchors.verticalCenter: parent.verticalCenter
                            name: "plus"
                            size: 14
                            strokeWidth: 2.1
                            color: newMouse.containsMouse ? Theme.accent : Theme.textMuted
                        }
                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            text: "New project"
                            color: newMouse.containsMouse ? Theme.text : Theme.textMuted
                            font.family: Theme.font
                            font.pixelSize: 11
                            font.weight: Font.DemiBold
                        }
                    }
                    MouseArea {
                        id: newMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: if (root.controller) root.controller.openNewProject()
                    }
                }
            }
        }
    }

    // Empty-data state.
    Rectangle {
        visible: opacity > 0.01
        opacity: root.projects.length === 0 && SchedulerData.loaded ? 1 : 0
        scale: opacity > 0.01 ? 1 : 0.96
        anchors.centerIn: parent
        width: 292
        height: 196
        radius: 18
        color: Theme.surface
        border.width: 1
        border.color: Theme.alpha(Theme.text, 0.09)
        Behavior on opacity { NumberAnimation { duration: 220 } }
        Behavior on scale { NumberAnimation { duration: 260; easing.type: Easing.OutCubic } }

        Rectangle {
            id: emptyIcon
            anchors { horizontalCenter: parent.horizontalCenter; top: parent.top; topMargin: 22 }
            width: 44; height: 44; radius: 14
            color: Theme.alpha(Theme.accent, 0.15)
            Icon { anchors.centerIn: parent; name: "folder"; size: 21; color: Theme.accent }
        }
        Text {
            anchors { left: parent.left; right: parent.right; top: emptyIcon.bottom; topMargin: 12 }
            horizontalAlignment: Text.AlignHCenter
            text: SchedulerData.error !== "" ? "Scheduler data unavailable" : "No projects yet"
            color: Theme.text
            font.family: Theme.font
            font.pixelSize: 13
            font.weight: Font.DemiBold
        }
        Text {
            anchors { left: parent.left; right: parent.right; top: emptyIcon.bottom; topMargin: 32; leftMargin: 26; rightMargin: 26 }
            horizontalAlignment: Text.AlignHCenter
            text: SchedulerData.error !== ""
                ? SchedulerData.error + ". Start Scheduler once to create its data file."
                : "Create a project to organize modules, tasks and daily plans."
            color: Theme.textMuted
            font.family: Theme.font
            font.pixelSize: 10
            wrapMode: Text.WordWrap
        }
        Rectangle {
            anchors { horizontalCenter: parent.horizontalCenter; bottom: parent.bottom; bottomMargin: 18 }
            width: 136; height: 32; radius: 10
            color: emptyNewMouse.containsMouse ? "#2A93FF" : Theme.accent
            scale: emptyNewMouse.pressed ? 0.96 : 1
            Behavior on color { ColorAnimation { duration: 120 } }
            Behavior on scale { NumberAnimation { duration: 90 } }
            Row {
                anchors.centerIn: parent
                spacing: 6
                Icon { anchors.verticalCenter: parent.verticalCenter; name: "plus"; size: 13; color: "#FFFFFF" }
                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    text: "New project"
                    color: "#FFFFFF"
                    font.family: Theme.font
                    font.pixelSize: 10
                    font.weight: Font.DemiBold
                }
            }
            MouseArea {
                id: emptyNewMouse
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: if (root.controller) root.controller.openNewProject()
            }
        }
    }
}
