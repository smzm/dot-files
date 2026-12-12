import Quickshell
import Quickshell.Hyprland
import QtQuick
import "../common"

Row {
    spacing: 6

    Repeater {
        model: ScriptModel {
            values: {
                // Always show workspaces 1-5.
                const defaultWorkspaces = [1, 2, 3, 4, 5]

                // Get additional workspaces reported by Hyprland.
                const additionalWorkspaces = Hyprland.workspaces.values
                    .map(workspace => workspace.id)
                    .filter(id => id > 5)

                // Combine and sort.
                return defaultWorkspaces
                    .concat(additionalWorkspaces)
                    .sort((a, b) => a - b)
            }
        }

        delegate: Item {
            required property int modelData

            // Find the corresponding Hyprland workspace.
            readonly property var workspace:
                Hyprland.workspaces.values.find(
                    item => item.id === modelData
                ) ?? null

            // Workspace states.
            readonly property bool isActive:
                workspace !== null && workspace.focused

            readonly property bool isOccupied:
                workspace !== null &&
                workspace.toplevels.values.length > 0

            width: 28
            height: 24

            // Hyprland's dispatcher syntax depends on its config provider
            // (hyprland.conf vs hyprland.lua), so pick the right one.
            function activateWorkspace() {
                // Existing workspaces can use the API, which handles both.
                if (workspace !== null) {
                    workspace.activate()
                    return
                }

                // Uncreated workspaces aren't reported by Hyprland,
                // so dispatch manually.
                if (Hyprland.usingLua)
                    Hyprland.dispatch(
                        'hl.dsp.focus({ workspace = "' + modelData + '" })'
                    )
                else
                    Hyprland.dispatch("workspace " + modelData)
            }

            // Workspace number.
            Text {
                anchors.fill: parent
                horizontalAlignment: Text.AlignHCenter
                verticalAlignment: Text.AlignVCenter
                text: modelData

                color: {
                    if (parent.isActive || mouseArea.containsMouse)
                        return Theme.accent

                    if (parent.isOccupied)
                        return Theme.text

                    return Theme.textMuted
                }

                font.family: Theme.font
                font.pixelSize: Theme.fontSize

                Behavior on color {
                    ColorAnimation {
                        duration: 150
                    }
                }
            }

            // Mouse interaction.
            MouseArea {
                id: mouseArea

                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor

                onClicked: activateWorkspace()
            }
        }
    }
}
