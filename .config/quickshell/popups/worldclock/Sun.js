.pragma library

// Sunrise and sunset for a place and day (NOAA's general solar position
// formulas, good to a minute or two), as fractions of the local day:
// 0 = midnight, 0.5 = noon. `localMs` is the place's wall-clock time as a
// UTC-shifted timestamp, `offsetMin` its UTC offset in minutes.
//
// Returns { rise, set } with set < rise when the daylight wraps past
// midnight, { rise: 0, set: 1 } for a sun that never sets and
// { rise: 0, set: 0 } for one that never rises.
function daylight(lat, lon, localMs, offsetMin) {
    var d = new Date(localMs)
    var year = d.getUTCFullYear()
    var n = Math.round((Date.UTC(year, d.getUTCMonth(), d.getUTCDate())
        - Date.UTC(year, 0, 0)) / 86400000)

    var rad = Math.PI / 180
    var g = 2 * Math.PI / 365 * (n - 1)
    var eq = 229.18 * (0.000075 + 0.001868 * Math.cos(g) - 0.032077 * Math.sin(g)
        - 0.014615 * Math.cos(2 * g) - 0.040849 * Math.sin(2 * g))
    var decl = 0.006918 - 0.399912 * Math.cos(g) + 0.070257 * Math.sin(g)
        - 0.006758 * Math.cos(2 * g) + 0.000907 * Math.sin(2 * g)
        - 0.002697 * Math.cos(3 * g) + 0.00148 * Math.sin(3 * g)

    var c = Math.cos(90.833 * rad) / (Math.cos(lat * rad) * Math.cos(decl))
        - Math.tan(lat * rad) * Math.tan(decl)

    if (c > 1)
        return { rise: 0, set: 0 }
    if (c < -1)
        return { rise: 0, set: 1 }

    var ha = Math.acos(c) / rad
    var wrap = function (m) { return (((m + offsetMin) % 1440) + 1440) % 1440 / 1440 }

    return {
        rise: wrap(720 - 4 * (lon + ha) - eq),
        set: wrap(720 - 4 * (lon - ha) - eq)
    }
}
