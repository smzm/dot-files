import QtQuick
import ".."
import "SchedulerUtils.js" as SchedulerUtils

// Scheduler settings: where the data lives, backup and restore, and the
// sleep hours that the timeline folds.
Item {
    id: root

    property var controller
    property var pageData: ({})
    property bool pageActive: false

    readonly property color okColor: "#4cb782"

    // From get-settings / list-backups.
    property var info: ({})
    property var backups: []
    // Which inline editor is open: "", "data", "backup" or "restore".
    property string editing: ""
    property bool working: false
    property string dataMessage: ""
    property string backupMessage: ""
    property bool backupMessageOk: true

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
        backupMessage = ""
    }

    function reload() {
        SchedulerData.getSettings(result => {
            if (result && result.ok)
                info = result
        })
        SchedulerData.listBackups(result => {
            if (result && result.ok)
                backups = result.backups
        })
    }

    onPageActiveChanged: if (pageActive) reload()
    Component.onCompleted: reload()

    Connections {
        target: SchedulerData
        function onDataRootChanged() { root.reload() }
    }

    function whenText(ms) {
        return Qt.formatDateTime(new Date(ms), "ddd d MMM, HH:mm")
    }

    function describe(summary) {
        if (!summary)
            return ""
        const n = (v, one, many) => v + " " + (v === 1 ? one : many)
        return n(summary.projects, "project", "projects") + "  ·  "
            + n(summary.tasks, "task", "tasks") + "  ·  "
            + summary.scheduled + " scheduled"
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

    function applyBackupDir(path) {
        working = true
        SchedulerData.setBackupDir(path, result => {
            working = false
            if (result.ok) {
                editing = ""
                reload()
            } else {
                backupEditor.error = String(result.error || "Could not use that folder")
            }
        })
    }

    function resetBackupDir() {
        SchedulerData.setBackupDir("", () => reload())
    }

    function backupNow() {
        working = true
        backupMessage = ""
        SchedulerData.backupNow(result => {
            working = false
            backupMessageOk = result.ok === true
            backupMessage = result.ok
                ? "Saved " + String(result.path).split("/").pop() + "  ·  " + describe(result.summary)
                : String(result.error || "Backup failed")
            reload()
        })
    }

    function restoreFrom(path) {
        working = true
        backupMessage = ""
        SchedulerData.restoreBackup(path, result => {
            working = false
            backupMessageOk = result.ok === true
            if (result.ok) {
                editing = ""
                backupMessage = "Restored  ·  " + describe(result.summary)
                    + (result.safetyBackup ? "\nPrevious data kept as " + String(result.safetyBackup).split("/").pop() : "")
            } else {
                if (editing === "restore")
                    restoreEditor.error = String(result.error || "Restore failed")
                else
                    backupMessage = String(result.error || "Restore failed")
            }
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
                        font.pixelSize: 10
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
                    font.pixelSize: 10
                    wrapMode: Text.WordWrap
                }
                Text {
                    font.hintingPreference: Font.PreferDefaultHinting
                    renderType: Text.NativeRendering
                    width: parent.width
                    text: "The Scheduler desktop app keeps its own folder unless it is started with SCHEDULER_DATA_DIR."
                    color: Theme.alpha(Theme.textMuted, 0.8)
                    font.family: Theme.font
                    font.pixelSize: 9
                    wrapMode: Text.WordWrap
                }
            }

            // ================= Backup and restore =================
            SchedulerSettingsCard {
                icon: "download"
                title: "Backup and restore"
                subtitle: "Everything: projects, modules, tasks, the schedule and sleep hours."

                Row {
                    spacing: 6
                    SchedulerPill {
                        text: "Back up now"
                        icon: "download"
                        primary: true
                        enabled: !root.working
                        onClicked: root.backupNow()
                    }
                    SchedulerPill {
                        text: "Restore from file…"
                        icon: "folder"
                        enabled: !root.working && root.editing !== "restore"
                        onClicked: {
                            root.editing = "restore"
                            root.backupMessage = ""
                            restoreEditor.open("")
                        }
                    }
                }

                SchedulerPathEditor {
                    id: restoreEditor
                    visible: root.editing === "restore"
                    applyLabel: "Restore"
                    browseKind: "file"
                    placeholder: "/path/to/scheduler-backup.json"
                    confirmApply: true
                    busy: root.working
                    onApplied: path => root.restoreFrom(path)
                    onCancelled: root.editing = ""
                }

                Text {
                    font.hintingPreference: Font.PreferDefaultHinting
                    renderType: Text.NativeRendering
                    visible: root.backupMessage !== ""
                    width: parent.width
                    text: root.backupMessage
                    color: root.backupMessageOk ? root.okColor : Theme.critical
                    font.family: Theme.font
                    font.pixelSize: 10
                    wrapMode: Text.WordWrap
                }

                // Backup folder
                Item {
                    width: parent.width
                    height: 30
                    Text {
                        font.hintingPreference: Font.PreferDefaultHinting
                        renderType: Text.NativeRendering
                        id: folderLabel
                        anchors { left: parent.left; verticalCenter: parent.verticalCenter }
                        text: "Folder"
                        color: Theme.textMuted
                        font.family: Theme.font
                        font.pixelSize: 10
                    }
                    Text {
                        font.hintingPreference: Font.PreferDefaultHinting
                        renderType: Text.NativeRendering
                        anchors { left: folderLabel.right; leftMargin: 10; right: folderButtons.left; rightMargin: 8; verticalCenter: parent.verticalCenter }
                        text: root.info.backupDir || ""
                        color: Theme.text
                        font.family: Theme.font
                        font.pixelSize: 10
                        elide: Text.ElideMiddle
                    }
                    Row {
                        id: folderButtons
                        anchors { right: parent.right; verticalCenter: parent.verticalCenter }
                        spacing: 6
                        SchedulerPill {
                            visible: !!root.info.customBackupDir
                            height: 24
                            text: "Reset"
                            onClicked: root.resetBackupDir()
                        }
                        SchedulerPill {
                            height: 24
                            text: "Change…"
                            enabled: !root.working && root.editing !== "backup"
                            onClicked: {
                                root.editing = "backup"
                                backupEditor.open(root.info.backupDir || "")
                            }
                        }
                    }
                }

                SchedulerPathEditor {
                    id: backupEditor
                    visible: root.editing === "backup"
                    applyLabel: "Use this folder"
                    busy: root.working
                    onApplied: path => root.applyBackupDir(path)
                    onCancelled: root.editing = ""
                }

                // Recent backups
                Text {
                    font.hintingPreference: Font.PreferDefaultHinting
                    renderType: Text.NativeRendering
                    text: root.backups.length > 0 ? "RECENT BACKUPS" : "No backups in this folder yet."
                    color: Theme.textMuted
                    font.family: Theme.font
                    font.pixelSize: 9
                    font.weight: Font.DemiBold
                    font.letterSpacing: root.backups.length > 0 ? 0.8 : 0
                }

                Repeater {
                    model: root.backups.slice(0, 5)
                    delegate: Rectangle {
                        id: backupRow
                        required property var modelData
                        width: parent.width
                        height: 46
                        radius: 10
                        color: Theme.alpha(Theme.text, 0.045)

                        Column {
                            anchors { left: parent.left; leftMargin: 11; right: restorePill.left; rightMargin: 8; verticalCenter: parent.verticalCenter }
                            spacing: 3
                            Row {
                                spacing: 6
                                Text {
                                    font.hintingPreference: Font.PreferDefaultHinting
                                    renderType: Text.NativeRendering
                                    text: root.whenText(backupRow.modelData.createdAtMs)
                                    color: Theme.text
                                    font.family: Theme.font
                                    font.pixelSize: 11
                                    font.weight: Font.Medium
                                }
                                Rectangle {
                                    visible: backupRow.modelData.auto
                                    anchors.verticalCenter: parent.verticalCenter
                                    width: autoText.implicitWidth + 10
                                    height: 15
                                    radius: 7.5
                                    color: Theme.alpha(Theme.warning, 0.18)
                                    Text {
                                        font.hintingPreference: Font.PreferDefaultHinting
                                        renderType: Text.NativeRendering
                                        id: autoText
                                        anchors.centerIn: parent
                                        text: "before restore"
                                        color: Theme.warning
                                        font.family: Theme.font
                                        font.pixelSize: 8
                                        font.weight: Font.DemiBold
                                    }
                                }
                            }
                            Text {
                                font.hintingPreference: Font.PreferDefaultHinting
                                renderType: Text.NativeRendering
                                width: parent.width
                                text: root.describe(backupRow.modelData.summary)
                                color: Theme.textMuted
                                font.family: Theme.font
                                font.pixelSize: 9
                                elide: Text.ElideRight
                            }
                        }

                        SchedulerPill {
                            id: restorePill
                            anchors { right: parent.right; rightMargin: 8; verticalCenter: parent.verticalCenter }
                            height: 26
                            text: "Restore"
                            confirm: true
                            confirmLabel: "Restore now?"
                            danger: false
                            enabled: !root.working
                            onClicked: root.restoreFrom(backupRow.modelData.path)
                        }
                    }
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
                        font.pixelSize: 11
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
                        font.pixelSize: 10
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
                        font.pixelSize: 10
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
                    font.pixelSize: 10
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
