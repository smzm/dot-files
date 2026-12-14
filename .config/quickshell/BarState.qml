pragma Singleton
import Quickshell
import QtQuick

// State shared between the bar window and the tiny equalizer overlay window.
// The overlay cannot be a child of the bar: a window nested inside another
// window makes Qt repaint the whole bar every frame. As a sibling window it
// only repaints its own 48x26 surface, so the animation costs much less.
Singleton {
    // Media pills by screen name. One bar and one overlay exist per screen, so
    // each overlay must follow the pill on its own screen.
    property var pills: ({})

    function registerPill(screenName, pill) {
        if (screenName === "")
            return
        const next = Object.assign({}, pills)
        next[screenName] = pill
        pills = next
    }

    function unregisterPill(screenName, pill) {
        if (pills[screenName] !== pill)
            return
        const next = Object.assign({}, pills)
        delete next[screenName]
        pills = next
    }

    function pillFor(screenName) {
        return screenName !== "" && pills[screenName] ? pills[screenName] : null
    }
}
