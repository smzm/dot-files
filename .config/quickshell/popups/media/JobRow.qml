import QtQuick
import "../../common"

// One unfinished download: title, progress and its two actions.
//   running, queued    pause   cancel
//   paused             resume  cancel
//   cancelled, error   resume  delete
//   ask                search for a similar upload (needs a yes)  delete
Rectangle {
    id: root

    property var job: null

    readonly property string phase: job ? job.state : ""
    readonly property bool going: phase === "running" || phase === "queued"
    readonly property bool asking: phase === "ask"
    readonly property bool stopped: phase === "cancelled" || phase === "error" || asking

    implicitHeight: 96
    radius: 14
    color: Theme.surface

    // Height of two status lines for the current font. Hidden from layout;
    // the status text reserves exactly this much whether it wraps or not.
    Text {
        id: statusLineProbe
        visible: false
        text: "Ag\nAg"
        font.family: Theme.font
        font.pixelSize: 10 * Theme.fontScale
    }

    Column {
        anchors {
            left: parent.left; leftMargin: 14
            right: actions.left; rightMargin: 12
            verticalCenter: parent.verticalCenter
        }
        spacing: 7

        Text {
            width: parent.width
            text: root.job ? root.job.title + "  \u00b7  " + root.job.format : ""
            color: Theme.text
            elide: Text.ElideRight
            font.family: MediaData.fontFor(text)
            font.pixelSize: 12 * Theme.fontScale
            font.weight: Font.DemiBold
        }

        Rectangle {
            width: parent.width
            height: 5
            radius: 2
            color: "#1FFFFFFF"

            Rectangle {
                width: parent.width * Math.min(1, MediaData.percentOf(root.job) / 100)
                height: parent.height
                radius: 2
                color: root.phase === "error" ? Theme.holiday
                    : root.going ? Theme.accent : "#8E8E93"

                Behavior on width { NumberAnimation { duration: 200 } }
                Behavior on color { ColorAnimation { duration: 160 } }
            }
        }

        // Keep two lines of space whether the status fits on one line or
        // wraps, so changing between progress, queued and paused does not
        // re-center and shift the title and progress bar.
        Text {
            width: parent.width
            height: Math.ceil(statusLineProbe.implicitHeight)
            text: MediaData.jobStatus(root.job)
            color: root.phase === "error" ? Theme.holiday
                : root.asking ? Theme.accent : Theme.textMuted
            wrapMode: Text.Wrap
            maximumLineCount: 2
            elide: Text.ElideRight
            font.family: Theme.font
            font.pixelSize: 10 * Theme.fontScale
            verticalAlignment: Text.AlignTop

            Behavior on color { ColorAnimation { duration: 160 } }
        }
    }

    Row {
        id: actions
        anchors { right: parent.right; rightMargin: 10; verticalCenter: parent.verticalCenter }
        spacing: 6

        IconButton {
            size: 34
            iconSize: 15
            tonal: true
            icon: root.going ? "pause" : root.phase === "error" ? "retry"
                : root.asking ? "search" : "play"
            onClicked: root.going ? MediaData.pauseJob(root.job.id)
                : root.asking ? MediaData.approveSimilar(root.job.id)
                : MediaData.resumeJob(root.job.id)
        }
        IconButton {
            size: 34
            iconSize: 14
            tonal: true
            icon: root.stopped ? "trash" : "close"
            iconColor: hovered ? Theme.holiday : Theme.text
            onClicked: root.stopped ? MediaData.removeJob(root.job.id)
                : MediaData.cancelJob(root.job.id)
        }
    }
}
