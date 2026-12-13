.pragma library

// Well-known international and Western holidays that fall on fixed
// Gregorian dates. Moveable feasts (Easter, Thanksgiving, ...) are left out
// on purpose so the set stays predictable.

var NAMES = [
    "New Year's Day",
    "Valentine's Day",
    "International Women's Day",
    "World Water Day",
    "April Fools' Day",
    "World Health Day",
    "Earth Day",
    "International Workers' Day",
    "International Children's Day",
    "World Environment Day",
    "International Day of Peace",
    "United Nations Day",
    "Halloween",
    "Human Rights Day",
    "Christmas Eve",
    "Christmas Day",
    "New Year's Eve"
]

// "MM-DD" -> indices into NAMES.
var DATES = {
    "01-01": [0],
    "02-14": [1],
    "03-08": [2],
    "03-22": [3],
    "04-01": [4],
    "04-07": [5],
    "04-22": [6],
    "05-01": [7],
    "06-01": [8],
    "06-05": [9],
    "09-21": [10],
    "10-24": [11],
    "10-31": [12],
    "12-10": [13],
    "12-24": [14],
    "12-25": [15],
    "12-31": [16]
}

function pad2(n) {
    return n < 10 ? "0" + n : "" + n
}

// Returns the holiday names for a Gregorian date, or an empty array.
function get(gy, gm, gd) {
    var ids = DATES[pad2(gm) + "-" + pad2(gd)]
    if (!ids)
        return []

    var result = []
    for (var i = 0; i < ids.length; i++)
        result.push(NAMES[ids[i]])

    return result
}
