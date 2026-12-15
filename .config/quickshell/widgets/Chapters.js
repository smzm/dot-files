.pragma library

// Chapters are kept as [{ start, end, title }], with the times in seconds.

function finish(rows, total) {
    rows.sort((a, b) => a.start - b.start)

    const out = []
    rows.forEach((r, i) => {
        const next = i + 1 < rows.length ? rows[i + 1].start : (total > 0 ? total : r.end)
        const end = r.end > r.start ? r.end : next
        out.push({
            start: r.start,
            end: Math.max(r.start, end > 0 ? end : r.start),
            title: r.title !== "" ? r.title : "Chapter " + (i + 1)
        })
    })
    return out
}

// From yt-dlp's info: [{ start_time, end_time, title }]
function fromInfo(list) {
    if (!Array.isArray(list))
        return []

    const rows = []
    list.forEach(c => {
        if (!c)
            return
        const start = parseFloat(c.start_time)
        if (!(start >= 0))
            return
        rows.push({
            start: start,
            end: parseFloat(c.end_time),
            title: String(c.title || "").trim()
        })
    })
    return finish(rows, 0)
}

// From "ffprobe -print_format json -show_chapters": chapters embedded in the file
function fromProbe(data) {
    const list = data && Array.isArray(data.chapters) ? data.chapters : []

    const rows = []
    list.forEach(c => {
        const start = parseFloat(c.start_time)
        if (!(start >= 0))
            return
        const tags = c.tags || {}
        rows.push({
            start: start,
            end: parseFloat(c.end_time),
            title: String(tags.title || tags.TITLE || "").trim()
        })
    })
    return finish(rows, 0)
}

// Index of the chapter playing at time t (the last one that started), or -1.
function indexAt(chapters, t) {
    let lo = 0
    let hi = chapters.length - 1
    let found = -1
    while (lo <= hi) {
        const mid = (lo + hi) >> 1
        if (chapters[mid].start <= t) {
            found = mid
            lo = mid + 1
        } else {
            hi = mid - 1
        }
    }
    return found
}
