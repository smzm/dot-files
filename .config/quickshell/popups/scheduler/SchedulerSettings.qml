import QtQuick
import "SchedulerUtils.js" as SchedulerUtils
import "../../common"

// Scheduler settings: where the data lives and the sleep hours that the
// timeline folds. Backup and restore live in Bar settings > Backup, where
// they cover the whole bar and the Scheduler's data together.
Item {
    id: root

    property var controller
    property var pageData: ({})
    property bool pageActive: false

    readonly property color okColor: "#4cb782"

    // From get-settings.
    property var info: ({})
    // Which inline editor is open: "" or "data".
    property string editing: ""
    property bool working: false
    property string dataMessage: ""

    readonly property bool typing: editing !== "" || SchedulerData.picking
    readonly property var sleep: SchedulerData.sleep

    onTypingChanged: syncTyping()
    function syncTyping() {
        if (controller)
            controller.inputFocused = typing
    }
    Component.onDestruction: {
        if (controller)
            controller.inputFocused = false
    }

    function reset() {
        flick.contentY = 0
        editing = ""
        dataMessage = ""
    }

    function reload() {
        SchedulerData.getSettings(result => {
            if (result && result.ok)
                info = result
        })
    }

    onPageActiveChanged: if (pageActive) reload()
    Component.onCompleted: reload()

    Connections {
        target: SchedulerData
        function onDataRootChanged() { root.reload() }
    }

    // ---- actions ----

    function applyDataDir(path, mode) {
        working = true
        SchedulerData.setDataDir(path, mode, result => {
            working = false
            if (result.ok) {
                editing = ""
                dataMessage = mode === "copy" ? "Copied your data and switched to the new folder."
                    : mode === "move" ? "Moved your data to the new folder."
                    : "Now using the new folder."
                reload()
            } else {
                dataEditor.error = String(result.error || "Could not change the folder")
            }
        })
    }

    function resetDataDir() {
        working = true
        SchedulerData.setDataDir("", "use", result => {
            working = false
            dataMessage = result.ok ? "Back to the default folder." : String(result.error || "")
            reload()
        })
    }

    Flickable {
        id: flick
        anchors.fill: parent
        clip: true
        contentWidth: width
        contentHeight: column.height + 32
        flickableDirection: Flickable.VerticalFlick
        boundsBehavior: Flickable.StopAtBounds

        Column {
            id: column
            x: 14
            y: 12
            width: flick.width - 28
            spacing: 10

            // ================= Data location =================
            SchedulerSettingsCard {
                icon: "folder"
                title: "Data location"
                subtitle: "Where projects, modules, tasks and the schedule are saved."
                chip: root.info.customDataDir ? "Custom" : "Default"

                Rectangle {
                    width: parent.width
                    height: 30
                    radius: 9
                    color: Theme.alpha(Theme.text, 0.05)
                    Text {
                        font.hintingPreference: Font.PreferDefaultHinting
                        renderType: Text.NativeRendering
                        anchors { fill: parent; leftMargin: 10; rightMargin: 10 }
                        verticalAlignment: Text.AlignVCenter
                        text: root.info.dataDir || SchedulerData.dataRoot
                        color: Theme.text
                        font.family: Theme.font
                        font.pixelSize: 10 * Theme.fontScale
                        elide: Text.ElideMiddle
                    }
                }

                Row {
                    visible: root.editing !== "data"
                    spacing: 6
                    SchedulerPill {
                        text: "Change…"
                        icon: "folder"
                        enabled: !root.working
                        onClicked: {
                            root.editing = "data"
                            root.dataMessage = ""
                            dataEditor.mode = "copy"
                            dataEditor.open(root.info.dataDir || "")
                        }
                    }
                    SchedulerPill {
                        visible: !!root.info.customDataDir
                        text: "Use default"
                        confirm: true
                        confirmLabel: "Switch back?"
                        enabled: !root.working
                        onClicked: root.resetDataDir()
                    }
                }

                SchedulerPathEditor {
                    id: dataEditor
                    visible: root.editing === "data"
                    applyLabel: "Apply"
                    busy: root.working
                    modes: [
                        { id: "copy", label: "Copy my data",
                          hint: "Copies your data to the new folder. The old copy stays where it is." },
                        { id: "move", label: "Move my data",
                          hint: "Moves your data to the new folder and removes it from the old one." },
                        { id: "use", label: "Use as it is",
                          hint: "Just points to the folder. Use this for a folder that already has Scheduler data." }
                    ]
                    onApplied: (path, mode) => root.applyDataDir(path, mode)
                    onCancelled: root.editing = ""
                }

                Text {
                    font.hintingPreference: Font.PreferDefaultHinting
                    renderType: Text.NativeRendering
                    visible: root.dataMessage !== ""
                    width: parent.width
                    text: root.dataMessage
                    color: root.okColor
                    font.family: Theme.font
                    font.pixelSize: 10 * Theme.fontScale
                    wrapMode: Text.WordWrap
                }
                Text {
                    font.hintingPreference: Font.PreferDefaultHinting
                    renderType: Text.NativeRendering
                    width: parent.width
                    text: "The Scheduler desktop app keeps its own folder unless it is started with SCHEDULER_DATA_DIR."
                    color: Theme.alpha(Theme.textMuted, 0.8)
                    font.family: Theme.font
                    font.pixelSize: 9 * Theme.fontScale
                    wrapMode: Text.WordWrap
                }
            }

            // ================= Sleep hours =================
            SchedulerSettingsCard {
                icon: "list"
                title: "Sleep hours"
                subtitle: "Hours you sleep fold into one thin row on the timeline. Tap it there to open it."

                Item {
                    width: parent.width
                    height: 28
                    Text {
                        font.hintingPreference: Font.PreferDefaultHinting
                        renderType: Text.NativeRendering
                        anchors { left: parent.left; verticalCenter: parent.verticalCenter }
                        text: "Fold sleep hours"
                        color: Theme.text
                        font.family: Theme.font
                        font.pixelSize: 11 * Theme.fontScale
                    }
                    Toggle {
                        anchors { right: parent.right; verticalCenter: parent.verticalCenter }
                        on: root.sleep.on
                        onToggled: value => SchedulerData.setSleep(value, root.sleep.start, root.sleep.end)
                    }
                }

                Item {
                    width: parent.width
                    height: 28
                    opacity: root.sleep.on ? 1 : 0.45
                    Behavior on opacity { NumberAnimation { duration: 150 } }

                    Text {
                        font.hintingPreference: Font.PreferDefaultHinting
                        renderType: Text.NativeRendering
                        anchors { left: parent.left; verticalCenter: parent.verticalCenter }
                        text: "From"
                        color: Theme.textMuted
                        font.family: Theme.font
                        font.pixelSize: 10 * Theme.fontScale
                    }
                    SchedulerStepper {
                        x: 42
                        anchors.verticalCenter: parent.verticalCenter
                        enabled: root.sleep.on
                        value: root.sleep.start
                        avoid: root.sleep.end
                        onStepped: hour => SchedulerData.setSleep(root.sleep.on, hour, root.sleep.end)
                    }
                    Text {
                        font.hintingPreference: Font.PreferDefaultHinting
                        renderType: Text.NativeRendering
                        x: 42 + 112 + 14
                        anchors.verticalCenter: parent.verticalCenter
                        text: "To"
                        color: Theme.textMuted
                        font.family: Theme.font
                        font.pixelSize: 10 * Theme.fontScale
                    }
                    SchedulerStepper {
                        anchors { right: parent.right; verticalCenter: parent.verticalCenter }
                        enabled: root.sleep.on
                        value: root.sleep.end
                        avoid: root.sleep.start
                        onStepped: hour => SchedulerData.setSleep(root.sleep.on, root.sleep.start, hour)
                    }
                }

                Text {
                    font.hintingPreference: Font.PreferDefaultHinting
                    renderType: Text.NativeRendering
                    width: parent.width
                    readonly property int hours: (root.sleep.end - root.sleep.start + 24) % 24
                    text: root.sleep.on
                        ? "Folds " + hours + (hours === 1 ? " hour" : " hours") + ", from "
                            + SchedulerUtils.pad2(root.sleep.start) + ":00 to " + SchedulerUtils.pad2(root.sleep.end) + ":00."
                        : "Off: every hour shows on the timeline."
                    color: Theme.textMuted
                    font.family: Theme.font
                    font.pixelSize: 10 * Theme.fontScale
                    wrapMode: Text.WordWrap
                }
            }
        }
    }

    SchedulerScrollBar {
        flickable: flick
        anchors { right: parent.right; top: flick.top; bottom: flick.bottom }
    }
}
