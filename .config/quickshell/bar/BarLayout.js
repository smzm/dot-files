.pragma library
// Icon placement for the bar's edit mode. A saved position is one edge of the
// icon as a fraction of the bar width: the left edge for workspaces, which grow
// rightwards, and the right edge for everything else.

// The same in normal use and while editing, so nothing moves in between.
function left(saved, leftEdge, width, barWidth) {
    const edge = saved * barWidth
    return Math.max(0, Math.min(leftEdge ? edge : edge - width, barWidth - width))
}

function save(at, leftEdge, width, barWidth) {
    return Math.max(0, Math.min((at + (leftEdge ? 0 : width)) / barWidth, 1))
}

// Lay `items` (sorted left to right) between lo and hi without overlapping,
// moving each no further than it has to. The ones on the right keep their
// place, so a group that opens leftwards pushes its left neighbours along.
function fit(items, lo, hi, gap, out) {
    const at = []
    let limit = hi
    for (let i = items.length - 1; i >= 0; i--) {
        at[i] = Math.min(items[i].left, limit - items[i].width)
        limit = at[i] - gap
    }
    // Whatever fell off the left comes back, pushing to the right. Workspaces
    // (leftEdge) grow rightwards, so they keep their left edge.
    let floor = lo
    for (let i = 0; i < items.length; i++) {
        at[i] = Math.max(at[i], floor, items[i].leftEdge ? items[i].left : lo)
        floor = at[i] + items[i].width + gap
    }
    limit = hi
    for (let i = items.length - 1; i >= 0; i--) {
        at[i] = Math.max(lo, Math.min(at[i], limit - items[i].width))
        limit = at[i] - gap
        out[items[i].name] = at[i]
    }
}

// Where each icon goes: a map of name to left edge. `items` are
// { name, left, width, leftEdge } with the place each one wants. `pin` names
// the icon being dragged: it stays under the pointer and the others make way.
function resolve(items, barWidth, gap, pin) {
    // By the edge that stays put while an icon grows, so the order is steady.
    const edge = i => i.leftEdge ? i.left : i.left + i.width
    const sorted = items.slice().sort((a, b) => edge(a) - edge(b))
    const out = {}
    const held = sorted.find(i => i.name === pin)
    if (!held) {
        fit(sorted, 0, barWidth, gap, out)
        return out
    }
    const centre = i => i.left + i.width / 2
    const others = sorted.filter(i => i !== held)
    const before = others.filter(i => centre(i) < centre(held))
    const after = others.filter(i => centre(i) >= centre(held))
    const room = list => list.reduce((sum, i) => sum + i.width + gap, 0)
    const x = Math.max(room(before), Math.min(held.left, barWidth - held.width - room(after)))
    out[held.name] = x
    fit(before, 0, x - gap, gap, out)
    fit(after, x + held.width + gap, barWidth, gap, out)
    return out
}
