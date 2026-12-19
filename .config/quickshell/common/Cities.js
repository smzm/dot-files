.pragma library

// Cities offered in the world clock. The IANA zone id is what matters: the
// system's tz database turns it into the current UTC offset (DST included).
// Add or remove lines freely, as [zone id, city, country, latitude, longitude]. The
// coordinates drive the weather and the sunrise/sunset on the timeline.
//
// A saved choice is written "zone|City" (for example "America/New_York|Miami")
// so cities that share a zone stay distinct. A bare zone id works too.
var raw = [
    ["Asia/Dubai", "Dubai", "United Arab Emirates", 25.2, 55.27],
    ["Asia/Tehran", "Tehran", "Iran", 35.69, 51.39],
    ["Asia/Tehran", "Mashhad", "Iran", 36.2605, 59.6168],
    ["Asia/Tehran", "Isfahan", "Iran", 32.65, 51.67],
    ["Asia/Tehran", "Shiraz", "Iran", 29.59, 52.58],
    ["Asia/Tehran", "Tabriz", "Iran", 38.08, 46.29],
    ["Asia/Baghdad", "Baghdad", "Iraq", 33.31, 44.36],
    ["Asia/Riyadh", "Riyadh", "Saudi Arabia", 24.71, 46.68],
    ["Asia/Kuwait", "Kuwait City", "Kuwait", 29.38, 47.99],
    ["Asia/Qatar", "Doha", "Qatar", 25.29, 51.53],
    ["Asia/Muscat", "Muscat", "Oman", 23.59, 58.41],
    ["Asia/Jerusalem", "Jerusalem", "Israel", 31.77, 35.22],
    ["Asia/Beirut", "Beirut", "Lebanon", 33.89, 35.5],
    ["Asia/Amman", "Amman", "Jordan", 31.95, 35.93],
    ["Asia/Baku", "Baku", "Azerbaijan", 40.41, 49.87],
    ["Asia/Tbilisi", "Tbilisi", "Georgia", 41.72, 44.79],
    ["Asia/Yerevan", "Yerevan", "Armenia", 40.18, 44.51],
    ["Asia/Kabul", "Kabul", "Afghanistan", 34.53, 69.17],
    ["Asia/Karachi", "Karachi", "Pakistan", 24.86, 67.0],
    ["Asia/Tashkent", "Tashkent", "Uzbekistan", 41.3, 69.24],
    ["Asia/Almaty", "Almaty", "Kazakhstan", 43.24, 76.89],
    ["Asia/Kolkata", "Mumbai", "India", 19.08, 72.88],
    ["Asia/Kolkata", "New Delhi", "India", 28.61, 77.21],
    ["Asia/Colombo", "Colombo", "Sri Lanka", 6.93, 79.85],
    ["Asia/Kathmandu", "Kathmandu", "Nepal", 27.72, 85.32],
    ["Asia/Dhaka", "Dhaka", "Bangladesh", 23.81, 90.41],
    ["Asia/Yangon", "Yangon", "Myanmar", 16.84, 96.17],
    ["Asia/Bangkok", "Bangkok", "Thailand", 13.76, 100.5],
    ["Asia/Ho_Chi_Minh", "Ho Chi Minh City", "Vietnam", 10.82, 106.63],
    ["Asia/Jakarta", "Jakarta", "Indonesia", -6.21, 106.85],
    ["Asia/Singapore", "Singapore", "Singapore", 1.35, 103.82],
    ["Asia/Kuala_Lumpur", "Kuala Lumpur", "Malaysia", 3.14, 101.69],
    ["Asia/Manila", "Manila", "Philippines", 14.6, 120.98],
    ["Asia/Hong_Kong", "Hong Kong", "China", 22.32, 114.17],
    ["Asia/Shanghai", "Shanghai", "China", 31.23, 121.47],
    ["Asia/Shanghai", "Beijing", "China", 39.9, 116.41],
    ["Asia/Taipei", "Taipei", "Taiwan", 25.03, 121.57],
    ["Asia/Seoul", "Seoul", "South Korea", 37.57, 126.98],
    ["Asia/Tokyo", "Tokyo", "Japan", 35.68, 139.69],
    ["Asia/Ulaanbaatar", "Ulaanbaatar", "Mongolia", 47.89, 106.91],
    ["Asia/Novosibirsk", "Novosibirsk", "Russia", 55.03, 82.92],
    ["Asia/Vladivostok", "Vladivostok", "Russia", 43.12, 131.89],
    ["Australia/Perth", "Perth", "Australia", -31.95, 115.86],
    ["Australia/Adelaide", "Adelaide", "Australia", -34.93, 138.6],
    ["Australia/Brisbane", "Brisbane", "Australia", -27.47, 153.03],
    ["Australia/Sydney", "Sydney", "Australia", -33.87, 151.21],
    ["Australia/Melbourne", "Melbourne", "Australia", -37.81, 144.96],
    ["Pacific/Auckland", "Auckland", "New Zealand", -36.85, 174.76],
    ["Pacific/Fiji", "Suva", "Fiji", -18.14, 178.44],
    ["Pacific/Honolulu", "Honolulu", "United States", 21.31, -157.86],
    ["America/Anchorage", "Anchorage", "United States", 61.22, -149.9],
    ["America/Los_Angeles", "Los Angeles", "United States", 34.05, -118.24],
    ["America/Los_Angeles", "San Francisco", "United States", 37.77, -122.42],
    ["America/Los_Angeles", "Seattle", "United States", 47.61, -122.33],
    ["America/Denver", "Denver", "United States", 39.74, -104.99],
    ["America/Phoenix", "Phoenix", "United States", 33.45, -112.07],
    ["America/Chicago", "Chicago", "United States", 41.88, -87.63],
    ["America/Chicago", "Houston", "United States", 29.76, -95.37],
    ["America/New_York", "New York", "United States", 40.71, -74.01],
    ["America/New_York", "Washington, D.C.", "United States", 38.91, -77.04],
    ["America/New_York", "Miami", "United States", 25.76, -80.19],
    ["America/Vancouver", "Vancouver", "Canada", 49.28, -123.12],
    ["America/Toronto", "Toronto", "Canada", 43.65, -79.38],
    ["America/Halifax", "Halifax", "Canada", 44.65, -63.58],
    ["America/Mexico_City", "Mexico City", "Mexico", 19.43, -99.13],
    ["America/Havana", "Havana", "Cuba", 23.11, -82.37],
    ["America/Panama", "Panama City", "Panama", 8.98, -79.52],
    ["America/Jamaica", "Kingston", "Jamaica", 17.97, -76.79],
    ["America/Bogota", "Bogotá", "Colombia", 4.71, -74.07],
    ["America/Lima", "Lima", "Peru", -12.05, -77.04],
    ["America/Guayaquil", "Quito", "Ecuador", -0.18, -78.47],
    ["America/Caracas", "Caracas", "Venezuela", 10.48, -66.9],
    ["America/La_Paz", "La Paz", "Bolivia", -16.49, -68.12],
    ["America/Santiago", "Santiago", "Chile", -33.45, -70.67],
    ["America/Argentina/Buenos_Aires", "Buenos Aires", "Argentina", -34.6, -58.38],
    ["America/Montevideo", "Montevideo", "Uruguay", -34.9, -56.16],
    ["America/Sao_Paulo", "São Paulo", "Brazil", -23.55, -46.63],
    ["America/Sao_Paulo", "Rio de Janeiro", "Brazil", -22.91, -43.17],
    ["Atlantic/Reykjavik", "Reykjavik", "Iceland", 64.15, -21.94],
    ["Atlantic/Azores", "Ponta Delgada", "Portugal", 37.74, -25.67],
    ["Europe/London", "London", "United Kingdom", 51.51, -0.13],
    ["Europe/Dublin", "Dublin", "Ireland", 53.35, -6.26],
    ["Europe/Lisbon", "Lisbon", "Portugal", 38.72, -9.14],
    ["Europe/Madrid", "Madrid", "Spain", 40.42, -3.7],
    ["Europe/Paris", "Paris", "France", 48.86, 2.35],
    ["Europe/Brussels", "Brussels", "Belgium", 50.85, 4.35],
    ["Europe/Amsterdam", "Amsterdam", "Netherlands", 52.37, 4.9],
    ["Europe/Berlin", "Berlin", "Germany", 52.52, 13.4],
    ["Europe/Berlin", "Frankfurt", "Germany", 50.11, 8.68],
    ["Europe/Zurich", "Zurich", "Switzerland", 47.38, 8.54],
    ["Europe/Rome", "Rome", "Italy", 41.9, 12.5],
    ["Europe/Vienna", "Vienna", "Austria", 48.21, 16.37],
    ["Europe/Prague", "Prague", "Czechia", 50.08, 14.44],
    ["Europe/Warsaw", "Warsaw", "Poland", 52.23, 21.01],
    ["Europe/Budapest", "Budapest", "Hungary", 47.5, 19.04],
    ["Europe/Stockholm", "Stockholm", "Sweden", 59.33, 18.07],
    ["Europe/Oslo", "Oslo", "Norway", 59.91, 10.75],
    ["Europe/Copenhagen", "Copenhagen", "Denmark", 55.68, 12.57],
    ["Europe/Helsinki", "Helsinki", "Finland", 60.17, 24.94],
    ["Europe/Athens", "Athens", "Greece", 37.98, 23.73],
    ["Europe/Bucharest", "Bucharest", "Romania", 44.43, 26.1],
    ["Europe/Kyiv", "Kyiv", "Ukraine", 50.45, 30.52],
    ["Europe/Istanbul", "Istanbul", "Türkiye", 41.01, 28.98],
    ["Europe/Moscow", "Moscow", "Russia", 55.76, 37.62],
    ["Africa/Cairo", "Cairo", "Egypt", 30.04, 31.24],
    ["Africa/Casablanca", "Casablanca", "Morocco", 33.57, -7.59],
    ["Africa/Algiers", "Algiers", "Algeria", 36.75, 3.06],
    ["Africa/Tunis", "Tunis", "Tunisia", 36.81, 10.18],
    ["Africa/Lagos", "Lagos", "Nigeria", 6.52, 3.38],
    ["Africa/Accra", "Accra", "Ghana", 5.6, -0.19],
    ["Africa/Dakar", "Dakar", "Senegal", 14.72, -17.47],
    ["Africa/Addis_Ababa", "Addis Ababa", "Ethiopia", 9.03, 38.74],
    ["Africa/Nairobi", "Nairobi", "Kenya", -1.29, 36.82],
    ["Africa/Johannesburg", "Johannesburg", "South Africa", -26.2, 28.05],
    ["Africa/Johannesburg", "Cape Town", "South Africa", -33.92, 18.42],
    ["UTC", "UTC", "Coordinated Universal Time", 51.48, 0.0]
]

var all = raw.map(function (r) {
    return { tz: r[0], name: r[1], country: r[2], lat: r[3], lon: r[4] }
}).sort(function (a, b) {
    return a.name.localeCompare(b.name)
})

// "zone|City" -> "zone"
function zoneOf(spec) {
    return spec.split("|")[0]
}

// What gets saved for a city.
function specOf(city) {
    return city.tz + "|" + city.name
}

// Entry for a saved choice. One that is not in the list (for example typed
// into the settings file by hand) still gets a readable name.
function find(spec) {
    var parts = spec.split("|")
    var tz = parts[0]
    var name = parts.length > 1 ? parts[1] : ""

    var segments = tz.split("/")
    var guess = segments[segments.length - 1].replace(/_/g, " ")

    // With no city given, prefer the one named after the zone ("New York"
    // for America/New_York) over another city that shares it.
    var wanted = name !== "" ? name : guess

    for (var i = 0; i < all.length; i++) {
        if (all[i].tz === tz && all[i].name === wanted)
            return all[i]
    }

    for (var j = 0; j < all.length; j++) {
        if (all[j].tz === tz && name === "")
            return all[j]
    }

    return {
        tz: tz,
        name: wanted,
        country: segments.length > 1 ? segments[0] : "",
        lat: null,
        lon: null
    }
}

// Cities whose name, country or zone contains the query, best matches first.
function search(query) {
    var q = query.trim().toLowerCase()
    if (q === "")
        return all

    var hits = all.filter(function (c) {
        return c.name.toLowerCase().indexOf(q) >= 0
            || c.country.toLowerCase().indexOf(q) >= 0
            || c.tz.toLowerCase().indexOf(q) >= 0
    })

    return hits.sort(function (a, b) {
        var as = a.name.toLowerCase().indexOf(q) === 0 ? 0 : 1
        var bs = b.name.toLowerCase().indexOf(q) === 0 ? 0 : 1
        return as !== bs ? as - bs : a.name.localeCompare(b.name)
    })
}
