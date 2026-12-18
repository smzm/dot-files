//@ pragma UseQApplication

import Quickshell
import Quickshell.Io
import "widgets"

ShellRoot {
    // Global media keys. Saved files played in the popup run in the shell's
    // own engine (or mpv) and are not published over MPRIS, so playerctl
    // cannot see them. When the popup is playing a saved file the key goes to
    // it; otherwise it is handed to playerctl exactly as before, so browsers
    // and other MPRIS players behave as they always did.
    //   qs ipc call media toggle | next | previous
    IpcHandler {
        target: "media"
        function toggle(): void {
            if (MediaData.offline)
                MediaData.toggle()
            else
                Quickshell.execDetached(["playerctl", "play-pause"])
        }
        function next(): void {
            if (MediaData.offline)
                MediaData.next()
            else
                Quickshell.execDetached(["playerctl", "next"])
        }
        function previous(): void {
            if (MediaData.offline)
                MediaData.previous()
            else
                Quickshell.execDetached(["playerctl", "previous"])
        }
    }

    Variants {
        model: Quickshell.screens
        Bar {}
    }

    // The playing equalizer is a separate tiny window next to the bar. It has
    // to be a sibling, not a child of Bar: a window nested inside another
    // window makes Qt repaint the whole bar every animation frame.
    Variants {
        model: Quickshell.screens
        EqualizerOverlay {}
    }

    // A reminder that has come due slides down under the bar, on every
    // screen, until it is dismissed or snoozed.
    Variants {
        model: Quickshell.screens
        ReminderToast {}
    }

    // A scheduled task or module whose bell is on grows out of the scheduler
    // icon as a small card, on every screen. The shell shows it itself; the
    // desktop's notification daemon is not involved.
    //   qs ipc call scheduleralert test [start|end]
    Variants {
        model: Quickshell.screens
        SchedulerAlertWindow {}
    }

    IpcHandler {
        target: "scheduleralert"
        function test(event: string): void {
            SchedulerAlertData.test(event)
        }
        function clear(): void {
            SchedulerAlertData.dismissAll()
        }
    }

    // A selected monitor gets one fullscreen video surface. The popup player
    // remains alive behind it, but the media engine renders into this surface.
    Variants {
        model: Quickshell.screens
        FullScreenVideo {}
    }
}
