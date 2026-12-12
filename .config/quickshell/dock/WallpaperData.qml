pragma Singleton
import Quickshell
import Quickshell.Io
import QtQuick

// The current wallpaper image, read from waypaper's config. The dock blurs
// this itself (it only shows over an empty workspace, so the wallpaper is all
// there is behind it), which does not depend on the compositor's blur.
Singleton {
    id: root

    property string path: ""
    readonly property url url: root.path === "" ? "" : "file://" + root.path

    readonly property string configFile: {
        const base = Quickshell.env("XDG_CONFIG_HOME")
        return (base ? base : Quickshell.env("HOME") + "/.config")
            + "/waypaper/config.ini"
    }

    function parse(text) {
        const m = text.match(/^\s*wallpaper\s*=\s*(.+?)\s*$/m)
        let p = m ? m[1] : ""
        // Several monitors are stored comma separated; use the first.
        if (p.indexOf(",") >= 0)
            p = p.split(",")[0].trim()
        if (p.startsWith("~"))
            p = Quickshell.env("HOME") + p.slice(1)
        root.path = p
    }

    FileView {
        id: cfg
        path: root.configFile
        watchChanges: true
        printErrors: false
        onFileChanged: reload()
        onLoaded: root.parse(cfg.text())
        onLoadFailed: root.path = ""
    }
}
