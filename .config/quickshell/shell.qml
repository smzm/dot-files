//@ pragma UseQApplication

import Quickshell
import Quickshell.Io
import "bar"
import "dock"
import "popups/media"
import "popups/feeds"
import "popups/pass"
import "popups/reminders"
import "popups/scheduler"
import "common"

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

    // Lock the password store from a key binding or a script:
    //   qs ipc call pass lock
    IpcHandler {
        target: "pass"
        function lock(): void {
            PassData.lock()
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

    // The pinned one-line lyric. A tiny overlay surface on every screen,
    // shown while the pin in the media popup's lyric header is active.
    Variants {
        model: Quickshell.screens
        LyricPinWindow {}
    }

    // A reminder that has come due slides away from the bar edge, on every
    // screen, until it is dismissed or snoozed.
    Variants {
        model: Quickshell.screens
        ReminderToast {}
    }

    // A scheduled task or module whose bell is on grows away from the scheduler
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

    // The app dock. It only shows on a workspace that has no windows, at the
    // top or bottom edge (Bar settings > Dock). The picker is the overlay
    // where installed apps are pinned to it.
    Variants {
        model: Quickshell.screens
        Dock {}
    }

    Variants {
        model: Quickshell.screens
        DockPicker {}
    }

    //   qs ipc call dock pin firefox          (desktop entry id)
    //   qs ipc call dock unpin firefox
    //   qs ipc call dock position top|bottom
    //   qs ipc call dock toggle               (turn the dock on / off)
    IpcHandler {
        target: "dock"
        function pin(id: string): void {
            DockData.pin(id)
        }
        function unpin(id: string): void {
            DockData.unpin(id)
        }
        function position(edge: string): void {
            if (edge === "top" || edge === "bottom")
                DockData.position = edge
        }
        function toggle(): void {
            DockData.enabled = !DockData.enabled
        }
    }

    // A selected monitor gets one fullscreen video surface. The popup player
    // remains alive behind it, but the media engine renders into this surface.
    Variants {
        model: Quickshell.screens
        FullScreenVideo {}
    }

    // Full-screen tweet video from the feed reader.
    Variants {
        model: Quickshell.screens
        FeedVideoFullscreen {}
    }
}
