.pragma library

// Jalaali (Solar Hijri) <-> Gregorian conversion.
//
// The conversion algorithm is the one from jalaali-js, based on the
// Borkowski algorithm ("The Persian calendar for 3000 years", 1996).
// It is exact for Jalaali years -61 ... 3177.

var MONTHS = [
    "فروردین", "اردیبهشت", "خرداد", "تیر", "مرداد", "شهریور",
    "مهر", "آبان", "آذر", "دی", "بهمن", "اسفند"
]

// Jalaali week starts on Saturday.
var WEEKDAYS_SHORT = ["ش", "ی", "د", "س", "چ", "پ", "ج"]

// Sunday-first names, indexed by JavaScript Date.getDay().
var WEEKDAYS_LONG = ["یکشنبه", "دوشنبه", "سه‌شنبه", "چهارشنبه", "پنجشنبه", "جمعه", "شنبه"]

var PERSIAN_DIGITS = ["۰", "۱", "۲", "۳", "۴", "۵", "۶", "۷", "۸", "۹"]

var BREAKS = [
    -61, 9, 38, 199, 426, 686, 756, 818, 1111, 1181,
    1210, 1635, 2060, 2097, 2192, 2262, 2324, 2394, 2456, 3178
]

function div(a, b) {
    return ~~(a / b)
}

function mod(a, b) {
    return a - ~~(a / b) * b
}

function jalCal(jy, withoutLeap) {
    var bl = BREAKS.length
    var gy = jy + 621
    var leapJ = -14
    var jp = BREAKS[0]
    var jm
    var jump
    var leap
    var n
    var i

    if (jy < jp || jy >= BREAKS[bl - 1])
        throw new Error("Invalid Jalaali year " + jy)

    for (i = 1; i < bl; i += 1) {
        jm = BREAKS[i]
        jump = jm - jp
        if (jy < jm)
            break
        leapJ = leapJ + div(jump, 33) * 8 + div(mod(jump, 33), 4)
        jp = jm
    }

    n = jy - jp
    leapJ = leapJ + div(n, 33) * 8 + div(mod(n, 33) + 3, 4)
    if (mod(jump, 33) === 4 && jump - n === 4)
        leapJ += 1

    var leapG = div(gy, 4) - div((div(gy, 100) + 1) * 3, 4) - 150
    var march = 20 + leapJ - leapG

    if (!withoutLeap) {
        if (jump - n < 6)
            n = n - jump + div(jump + 4, 33) * 33
        leap = mod(mod(n + 1, 33) - 1, 4)
        if (leap === -1)
            leap = 4
    }

    return { leap: leap, gy: gy, march: march }
}

function g2d(gy, gm, gd) {
    var d = div((gy + div(gm - 8, 6) + 100100) * 1461, 4)
        + div(153 * mod(gm + 9, 12) + 2, 5)
        + gd - 34840408
    d = d - div(div(gy + 100100 + div(gm - 8, 6), 100) * 3, 4) + 752
    return d
}

function d2g(jdn) {
    var j = 4 * jdn + 139361631
    j = j + div(div(4 * jdn + 183187720, 146097) * 3, 4) * 4 - 3908
    var i = div(mod(j, 1461), 4) * 5 + 308
    var gd = div(mod(i, 153), 5) + 1
    var gm = mod(div(i, 153), 12) + 1
    var gy = div(j, 1461) - 100100 + div(8 - gm, 6)
    return { gy: gy, gm: gm, gd: gd }
}

function j2d(jy, jm, jd) {
    var r = jalCal(jy, true)
    return g2d(r.gy, 3, r.march) + (jm - 1) * 31 - div(jm, 7) * (jm - 7) + jd - 1
}

function d2j(jdn) {
    var gy = d2g(jdn).gy
    var jy = gy - 621
    var r = jalCal(jy, false)
    var jdn1f = g2d(gy, 3, r.march)
    var k = jdn - jdn1f
    var jm
    var jd

    if (k >= 0) {
        if (k <= 185) {
            jm = 1 + div(k, 31)
            jd = mod(k, 31) + 1
            return { jy: jy, jm: jm, jd: jd }
        }
        k -= 186
    } else {
        jy -= 1
        k += 179
        if (r.leap === 1)
            k += 1
    }

    jm = 7 + div(k, 30)
    jd = mod(k, 30) + 1
    return { jy: jy, jm: jm, jd: jd }
}

function toJalali(gy, gm, gd) {
    return d2j(g2d(gy, gm, gd))
}

function toJalaliDate(date) {
    return toJalali(date.getFullYear(), date.getMonth() + 1, date.getDate())
}

function toGregorian(jy, jm, jd) {
    return d2g(j2d(jy, jm, jd))
}

function toGregorianDate(jy, jm, jd) {
    var g = toGregorian(jy, jm, jd)
    return new Date(g.gy, g.gm - 1, g.gd)
}

function isLeapYear(jy) {
    return jalCal(jy, false).leap === 0
}

function monthLength(jy, jm) {
    if (jm <= 6)
        return 31
    if (jm <= 11)
        return 30
    return isLeapYear(jy) ? 30 : 29
}

// 0 = Saturday ... 6 = Friday
function jalaliWeekday(jy, jm, jd) {
    var g = toGregorian(jy, jm, jd)
    return (new Date(g.gy, g.gm - 1, g.gd).getDay() + 1) % 7
}

// 0 = Sunday ... 6 = Saturday
function gregorianWeekday(gy, gm, gd) {
    return new Date(gy, gm - 1, gd).getDay()
}

function toPersianDigits(value) {
    var text = "" + value
    var result = ""

    for (var i = 0; i < text.length; i++) {
        var code = text.charCodeAt(i)
        if (code >= 48 && code <= 57)
            result += PERSIAN_DIGITS[code - 48]
        else
            result += text.charAt(i)
    }

    return result
}

function pad2(value) {
    return value < 10 ? "0" + value : "" + value
}
