pragma Singleton
import Quickshell
import Quickshell.Hyprland
import QtQuick
import "../common"
import "ScrollDots.js" as ScrollDots

// One Hyprland snapshot shared by the dots on every screen. It comes from
// Quickshell's own Hyprland connection, so no process is ever started.
// Nothing polls: it is refreshed only by a Hyprland event, or by a keybinding
// calling `qs ipc call windowdots refresh` for the changes Hyprland sends no
// event for (switching a workspace's layout, swapping two columns).
Singleton {
    id: root

    readonly property bool enabled: BarState.showScrollDots
    readonly property var snapshot: enabled ? ({
        monitors: ScrollDots.ipcObjects(Hyprland.monitors.values),
        workspaces: ScrollDots.ipcObjects(Hyprland.workspaces.values),
        clients: ScrollDots.ipcObjects(Hyprland.toplevels.values)
    }) : ({ monitors: [], workspaces: [], clients: [] })

    // Events that change which windows there are, where, or which has focus.
    // Title changes are left out: some programs send them many times a second.
    readonly property var events: ["openwindow", "closewindow", "movewindowv2",
        "activewindowv2", "workspacev2", "focusedmon", "activespecial",
        "moveworkspacev2", "createworkspacev2", "destroyworkspacev2",
        "changefloatingmode", "fullscreen", "configreloaded", "togglegroup",
        "moveintogroup", "moveoutofgroup", "pin", "monitoraddedv2",
        "monitorremovedv2", "custom"]

    function refresh() {
        if (!enabled)
            return
        Hyprland.refreshMonitors()
        Hyprland.refreshWorkspaces()
        Hyprland.refreshToplevels()
    }
    onEnabledChanged: refresh()
    Component.onCompleted: refresh()

    // Several events often arrive together: one refresh answers them all.
    Timer {
        id: soon
        interval: 40
        onTriggered: root.refresh()
    }

    Connections {
        target: Hyprland
        enabled: root.enabled
        function onRawEvent(event) {
            if (root.events.indexOf(event.name) >= 0)
                soon.restart()
        }
    }
}
