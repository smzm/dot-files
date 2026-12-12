pragma Singleton
import Quickshell
import QtQuick
import "../../common/Cities.js" as Cities
import "../../common"

// One shared fetcher, no matter how many monitors show the bar.
Singleton {
    id: root

    // The selected weather city is saved by CityStore. On first run it is
    // initialized from the OS timezone, not from an IP geolocation service.
    readonly property var place: CityStore.weatherCity !== ""
        ? Cities.find(CityStore.weatherCity)
        : ({ name: "Choose city", lat: null, lon: null, tz: "" })
    readonly property bool hasPlace: place.lat !== null && place.lon !== null
    readonly property string cityName: place.name
    readonly property real latitude: hasPlace ? place.lat : 0
    readonly property real longitude: hasPlace ? place.lon : 0
    readonly property int refreshMinutes: 15

    property bool ready: false
    property string error: hasPlace ? "" : "Choose a city to show weather"
    property string updated: ""
    property var current: ({})
    property var hours: []
    property var days: []
    property var request: null

    function glyph(code, isDay) {
        let cp = 0xF0590                                        // cloudy
        if (code === 0) cp = isDay ? 0xF0599 : 0xF0594          // sun / moon
        else if (code <= 2) cp = isDay ? 0xF0595 : 0xF0F31      // partly cloudy
        else if (code === 45 || code === 48) cp = 0xF0591       // fog
        else if (code === 56 || code === 57 || code === 66 || code === 67) cp = 0xF067F
        else if (code >= 51 && code <= 63) cp = 0xF0597         // rain
        else if (code === 65 || (code >= 80 && code <= 82)) cp = 0xF0596
        else if (code >= 71 && code <= 77 || code === 85 || code === 86) cp = 0xF0598
        else if (code >= 95) cp = 0xF067E                       // storm
        return String.fromCodePoint(cp)
    }

    function describe(code) {
        const names = {
            0: "Clear sky", 1: "Mainly clear", 2: "Partly cloudy", 3: "Overcast",
            45: "Fog", 48: "Rime fog", 51: "Light drizzle", 53: "Drizzle",
            55: "Dense drizzle", 56: "Freezing drizzle", 57: "Freezing drizzle",
            61: "Light rain", 63: "Rain", 65: "Heavy rain", 66: "Freezing rain",
            67: "Freezing rain", 71: "Light snow", 73: "Snow", 75: "Heavy snow",
            77: "Snow grains", 80: "Light showers", 81: "Showers",
            82: "Violent showers", 85: "Snow showers", 86: "Heavy snow showers",
            95: "Thunderstorm", 96: "Storm with hail", 99: "Storm with heavy hail"
        }
        return names[code] || "Weather"
    }

    // Temperature (°C) to colour: icy blue -> teal -> yellow -> red.
    function tint(t) {
        const stops = [[-10, 0x8E9BFF], [0, 0x64B5FF], [10, 0x5FD3C4],
                       [18, 0xB5DB6B], [25, 0xFFC24B], [35, 0xFF6B57]]
        let a = stops[0], b = stops[stops.length - 1]
        if (t <= a[0]) b = a
        else if (t >= b[0]) a = b
        else for (let i = 1; i < stops.length; i++)
            if (t <= stops[i][0]) { a = stops[i - 1]; b = stops[i]; break }
        const f = b[0] === a[0] ? 0 : (t - a[0]) / (b[0] - a[0])
        const ch = s => (((a[1] >> s) & 255) * (1 - f) + ((b[1] >> s) & 255) * f) / 255
        return Qt.rgba(ch(16), ch(8), ch(0), 1)
    }

    // A changed weather city cancels the old request and loads the new place.
    readonly property string placeKey: root.hasPlace ? latitude + "," + longitude : ""
    onPlaceKeyChanged: {
        if (request) {
            const old = request
            request = null
            old.abort()
        }
        watchdog.stop()
        ready = false
        error = root.hasPlace ? "" : "Choose a city to show weather"
        if (root.hasPlace)
            refresh()
    }

    function refresh() {
        if (request || !hasPlace) return
        const url = "https://api.open-meteo.com/v1/forecast"
            + "?latitude=" + latitude + "&longitude=" + longitude
            + "&timezone=auto&forecast_days=7"
            + "&current=temperature_2m,apparent_temperature,relative_humidity_2m,wind_speed_10m,weather_code,is_day"
            + "&hourly=temperature_2m,weather_code,is_day,precipitation_probability"
            + "&daily=weather_code,temperature_2m_max,temperature_2m_min,precipitation_probability_max,sunrise,sunset"

        const xhr = new XMLHttpRequest()
        request = xhr
        xhr.onreadystatechange = () => {
            if (xhr.readyState !== XMLHttpRequest.DONE) return
            if (request !== xhr) return
            watchdog.stop()
            request = null
            if (xhr.status !== 200) {
                error = xhr.status ? "Server error " + xhr.status : "No connection"
                return
            }
            try { parse(JSON.parse(xhr.responseText)) }
            catch (e) { error = "Unreadable response"; console.warn(e) }
        }
        xhr.open("GET", url)
        xhr.send()
        watchdog.restart()
    }

    function parse(d) {
        const c = d.current, h = d.hourly, k = d.daily
        const nowHour = c.time.slice(0, 13) + ":00"
        const start = Math.max(0, h.time.findIndex(t => t >= nowHour))

        hours = h.time.slice(start, start + 12).map((t, i) => ({
            label: i === 0 ? "Now" : t.slice(11, 13),
            temp: h.temperature_2m[start + i],
            code: h.weather_code[start + i],
            isDay: h.is_day[start + i] === 1,
            rain: h.precipitation_probability[start + i] || 0
        }))

        days = k.time.map((t, i) => {
            const p = t.split("-").map(Number)
            return {
                label: i === 0 ? "Today" : Qt.formatDate(new Date(p[0], p[1] - 1, p[2]), "ddd"),
                code: k.weather_code[i],
                min: k.temperature_2m_min[i],
                max: k.temperature_2m_max[i],
                rain: k.precipitation_probability_max[i] || 0
            }
        })

        current = {
            temp: c.temperature_2m, feels: c.apparent_temperature,
            humidity: c.relative_humidity_2m, wind: c.wind_speed_10m,
            code: c.weather_code, isDay: c.is_day === 1,
            sunrise: k.sunrise[0].slice(11), sunset: k.sunset[0].slice(11)
        }
        updated = Qt.formatTime(new Date(), "HH:mm")
        error = ""
        ready = true
    }

    // Retries quickly while offline (boot, VPN still connecting), then
    // settles down to the normal refresh interval.
    Timer {
        interval: root.ready && !root.error ? root.refreshMinutes * 60000 : 30000
        running: root.hasPlace
        repeat: true
        triggeredOnStart: true
        onTriggered: root.refresh()
    }

    Timer {
        id: watchdog
        interval: 20000
        onTriggered: if (root.request) root.request.abort()
    }
}
