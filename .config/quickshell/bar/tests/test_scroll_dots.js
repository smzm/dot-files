// node bar/tests/test_scroll_dots.js
const assert = require("assert")
const fs = require("fs")
const path = require("path")
const source = fs.readFileSync(path.join(__dirname, "..", "ScrollDots.js"), "utf8")
    .replace(".pragma library", "")
const { dotsFor, ipcObjects, focusDispatch } =
    new Function(source + "; return { dotsFor, ipcObjects, focusDispatch }")()

const win = (address, ws, x, history, y = 0) =>
    ({ address, mapped: true, workspace: { id: ws }, at: [x, y], focusHistoryID: history })
const snap = {
    monitors: [{ name: "A", activeWorkspace: { id: 1 }, specialWorkspace: { id: 0 } },
               { name: "B", activeWorkspace: { id: 2 }, specialWorkspace: { id: 0 } }],
    workspaces: [{ id: 1, tiledLayout: "scrolling" }, { id: 2, tiledLayout: "dwindle" },
                 { id: -98, tiledLayout: "scrolling" }],
    // Out of order, with windows scrolled off both sides.
    clients: [win("c", 1, 960, 2), win("a", 1, -950, 3), win("d", 1, 1900, 1),
              win("b", 1, 10, 0), win("e", 2, 0, 4), win("s", -98, 0, 5)]
}

assert.deepStrictEqual(dotsFor(snap, "A"), { count: 4, focused: 1, addresses: ["a", "b", "c", "d"] })
assert.deepStrictEqual(dotsFor(snap, "B"), { count: 0, focused: -1, addresses: [] })
assert.deepStrictEqual(dotsFor(snap, "nope"), { count: 0, focused: -1, addresses: [] })

snap.clients[3].focusHistoryID = 9 // focus moved to "d", the last one
assert.deepStrictEqual(dotsFor(snap, "A"), { count: 4, focused: 3, addresses: ["a", "b", "c", "d"] })

snap.monitors[0].specialWorkspace.id = -98
assert.deepStrictEqual(dotsFor(snap, "A"), { count: 1, focused: 0, addresses: ["s"] })

// A vertical tape is ordered top to bottom.
snap.monitors[0].specialWorkspace.id = 0
snap.clients = [win("low", 1, 0, 0, 1100), win("high", 1, 0, 1, -900)]
assert.deepStrictEqual(dotsFor(snap, "A"), { count: 2, focused: 1, addresses: ["high", "low"] })

assert.deepStrictEqual(ipcObjects([{ lastIpcObject: { id: 1 } }, { lastIpcObject: {} },
                                   { lastIpcObject: undefined }, null]), [{ id: 1 }])

assert.strictEqual(focusDispatch("0x55a1b2", true), 'hl.dsp.focus({ window = "address:0x55a1b2" })')
assert.strictEqual(focusDispatch("0x55a1b2", false), "focuswindow address:0x55a1b2")
assert.strictEqual(focusDispatch('0x1" })', true), "")
assert.strictEqual(focusDispatch("", false), "")
console.log("scroll dots ok")
