//@ pragma UseQApplication

import Quickshell
import "widgets"

ShellRoot {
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

    // A selected monitor gets one fullscreen video surface. The popup player
    // remains alive behind it, but the media engine renders into this surface.
    Variants {
        model: Quickshell.screens
        FullScreenVideo {}
    }
}
