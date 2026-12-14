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
}
