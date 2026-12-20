// node popups/media/tests/test_pause_all.js
const assert = require("assert")
const fs = require("fs")
const path = require("path")
const source = fs.readFileSync(path.join(__dirname, "..", "PauseAll.js"), "utf8")
    .replace(".pragma library", "")
const toggle = new Function(source + "\nreturn toggle")()

function fake(key, playing) {
    const s = { key, playing }
    s.pause = () => { s.playing = false }
    s.resume = () => { s.playing = true }
    return s
}

const all = [fake("podcast", true), fake("browser", true), fake("idle", false)]
const first = toggle(all, [])
assert.deepStrictEqual(all.map(s => s.playing), [false, false, false])
const second = toggle(all, first.held)
assert.deepStrictEqual(all.map(s => s.playing), [true, true, false])
assert(second.handled)
assert(!toggle([fake("idle", false)], ["gone"]).handled)
console.log("ok")
