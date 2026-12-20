.pragma library

// One key for every source. Each source is
// { key, playing, pause(), resume() }.
// If anything is playing, pause all of it and remember which. Otherwise resume
// what was paused last time. `handled` is false when there was nothing to do.
function toggle(sources, held) {
    const playing = sources.filter(s => s.playing)
    if (playing.length > 0) {
        playing.forEach(s => s.pause())
        return { held: playing.map(s => s.key), handled: true }
    }
    const again = sources.filter(s => held.indexOf(s.key) >= 0)
    again.forEach(s => s.resume())
    return { held: [], handled: again.length > 0 }
}
