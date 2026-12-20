.pragma library
// What the scrolling-layout dots show, worked out from one snapshot of
// Hyprland's monitor, workspace and client JSON.

// The workspace in front on a monitor: an open special workspace covers the
// normal one.
function shownWorkspace(monitors, screenName) {
    for (const m of monitors) {
        if (m.name !== screenName)
            continue
        if (m.specialWorkspace && m.specialWorkspace.id)
            return m.specialWorkspace.id
        return m.activeWorkspace ? m.activeWorkspace.id : null
    }
    return null
}

// { count, focused, addresses } for a screen: one dot per open window, in the
// order they sit on the scrolling tape, and the index of the one last focused.
// count is 0 unless the workspace in front uses the scrolling layout.
function dotsFor(snapshot, screenName) {
    const none = { count: 0, focused: -1, addresses: [] }
    const id = shownWorkspace(snapshot.monitors, screenName)
    const workspace = snapshot.workspaces.find(w => w.id === id)
    if (!workspace || workspace.tiledLayout !== "scrolling")
        return none
    const windows = snapshot.clients.filter(c =>
        c.mapped !== false && c.at && c.workspace && c.workspace.id === id)
    if (windows.length === 0)
        return none

    // The tape runs sideways, or downwards when the direction is up or down:
    // follow whichever axis the windows are spread along.
    const spread = axis => {
        const values = windows.map(c => c.at[axis])
        return Math.max(...values) - Math.min(...values)
    }
    const main = spread(1) > spread(0) ? 1 : 0
    windows.sort((a, b) => a.at[main] - b.at[main] || a.at[1 - main] - b.at[1 - main]
        || String(a.address).localeCompare(String(b.address)))

    // focusHistoryID counts back from the focused window (0), so the smallest
    // one here is this workspace's current window, also on an unfocused screen.
    let focused = 0
    for (let i = 1; i < windows.length; i++)
        if (windows[i].focusHistoryID < windows[focused].focusHistoryID)
            focused = i
    return { count: windows.length, focused: focused,
        addresses: windows.map(c => String(c.address)) }
}

// The JSON last read for each Hyprland object, skipping any not yet fetched.
function ipcObjects(objects) {
    const out = []
    for (const o of objects) {
        const data = o ? o.lastIpcObject : null
        if (data && Object.keys(data).length > 0)
            out.push(data)
    }
    return out
}

// The dispatch that focuses one window, in the syntax of the running config
// (hyprland.lua or hyprland.conf). "" for anything that is not an address.
function focusDispatch(address, usingLua) {
    if (!/^0x[0-9a-fA-F]+$/.test(address))
        return ""
    return usingLua ? 'hl.dsp.focus({ window = "address:' + address + '" })'
        : "focuswindow address:" + address
}
