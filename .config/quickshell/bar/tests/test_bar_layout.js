// Run: node bar/tests/test_bar_layout.js
const assert = require("assert")
const fs = require("fs")
const source = fs.readFileSync(__dirname + "/../BarLayout.js", "utf8").replace(".pragma library", "")
const L = new Function(source + "; return { left, save, resolve }")()

// a position survives saving and loading
for (const at of [10, 700, 1500])
    assert.strictEqual(Math.round(L.left(L.save(at, false, 30, 1920), false, 30, 1920)), at)
assert.strictEqual(Math.round(L.left(L.save(12, true, 200, 1920), true, 200, 1920)), 12)

const item = (name, left, width, leftEdge) => ({ name, left, width, leftEdge: !!leftEdge })
function apart(items, at, barWidth) {
    const spans = items.map(i => [at[i.name], at[i.name] + i.width]).sort((a, b) => a[0] - b[0])
    for (let i = 0; i < spans.length; i++) {
        assert(spans[i][0] >= -1e-6 && spans[i][1] <= barWidth + 1e-6, "off the bar " + spans[i])
        if (i)
            assert(spans[i][0] >= spans[i - 1][1] + 4 - 1e-6, "overlap " + spans[i - 1] + " / " + spans[i])
    }
}

// nothing in the way: nothing moves
let items = [item("a", 10, 30), item("b", 100, 30)]
assert.deepStrictEqual(L.resolve(items, 1000, 4), { a: 10, b: 100 })

// a group opening leftwards pushes its left neighbour and leaves the right one
for (let width = 26; width <= 190; width += 1) {
    items = [item("n", 250, 30), item("group", 326 - width, width), item("r", 340, 30)]
    const at = L.resolve(items, 1000, 4)
    apart(items, at, 1000)
    assert.strictEqual(at.group, 326 - width)
    assert.strictEqual(at.r, 340)
    assert.strictEqual(at.n, Math.min(250, 326 - width - 34))
}

// against the workspaces there is no room on the left, so it pushes rightwards
items = [item("ws", 12, 100, true), item("group", 40, 190), item("r", 240, 30)]
let at = L.resolve(items, 1000, 4)
apart(items, at, 1000)
assert.deepStrictEqual(at, { ws: 12, group: 116, r: 310 })

// dragging onto a neighbour: it makes way, on whichever side it is
items = [item("a", 100, 30), item("b", 110, 30)]
assert.deepStrictEqual(L.resolve(items, 1000, 4, "b"), { a: 76, b: 110 })
items = [item("a", 100, 30), item("b", 90, 30)]
assert.deepStrictEqual(L.resolve(items, 1000, 4, "b"), { a: 124, b: 90 })
// at the end of the bar the dragged icon stops short of what cannot move
items = [item("a", 0, 30), item("b", 1, 30)]
apart(items, L.resolve(items, 1000, 4, "a"), 1000)

// random layouts, with and without a drag
let seed = 1
const random = n => (seed = seed * 48271 % 2147483647) % n
for (let run = 0; run < 20000; run++) {
    items = []
    for (let i = 0, count = 2 + random(12); i < count; i++) {
        const width = 26 + random(170)
        items.push(item("i" + i, random(1920 - width), width, i === 0))
    }
    if (items.reduce((sum, i) => sum + i.width + 4, 0) > 1920)
        continue
    const first = L.resolve(items, 1920, 4)
    apart(items, first, 1920)
    const settled = items.map(i => item(i.name, first[i.name], i.width, i.leftEdge))
    const held = settled[random(settled.length)]
    held.left = random(1920 - held.width)
    apart(settled, L.resolve(settled, 1920, 4, held.name), 1920)
}
console.log("ok")
