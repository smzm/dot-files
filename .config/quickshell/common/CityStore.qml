pragma Singleton
import Quickshell
import Quickshell.Io
import QtQuick
import "Cities.js" as Cities

// Persistent city and timezone preferences. The file lives beside the
// Quickshell configuration and is therefore retained across shell restarts
// and OS reboots.
Singleton {
    id: root

    // The world clock shows the home city plus the saved cities, at most
    // `maxCities` rows in all. Saved cities can be added and removed freely
    // between none and `maxZones`.
    readonly property int maxCities: 6
    readonly property int maxZones: maxCities - 1
    // First-run cities, used only until the file says otherwise.
    readonly property var defaults: [
        "Europe/London|London", "America/New_York|New York",
        "Asia/Dubai|Dubai", "Asia/Tokyo|Tokyo"
    ]

    // Filled from the operating system's configured timezone on first run.
    // No IP-based location lookup is used.
    property string systemZoneId: ""
    property bool settingsReady: false

    // The saved cities, in order: empty and repeated entries are dropped and
    // the list is cut at `maxZones`. It may be empty.
    readonly property var zones: {
        const saved = adapter.cities
        const out = []

        for (let i = 0; saved && i < saved.length && out.length < root.maxZones; i++) {
            const spec = ("" + saved[i]).trim()
            if (spec !== "" && out.indexOf(spec) < 0)
                out.push(spec)
        }

        return out
    }

    readonly property string homeCity: adapter.homeCity !== ""
        ? adapter.homeCity : (root.systemZoneId !== ""
            ? Cities.specOf(Cities.find(root.systemZoneId)) : "")

    // Calendar display preference, persisted in the same lightweight JSON file.
    readonly property bool showJalaliCalendar: adapter.showJalaliCalendar
    readonly property bool showGregorianHolidays: adapter.showGregorianHolidays
    readonly property bool showJalaliHolidays: adapter.showJalaliHolidays
    // JavaScript weekday index: Sunday = 0 ... Saturday = 6.
    // Invalid values from an older or edited settings file safely fall back to Sunday.
    readonly property int firstDayOfWeek: adapter.firstDayOfWeek >= 0
        && adapter.firstDayOfWeek <= 6 ? adapter.firstDayOfWeek : 0

    readonly property string weatherCity: adapter.weatherCity !== ""
        ? adapter.weatherCity : (root.systemZoneId !== ""
            && Cities.find(root.systemZoneId).lat !== null
                ? Cities.specOf(Cities.find(root.systemZoneId)) : "")

    function setZone(index, spec) {
        if (index < 0 || index >= root.zones.length)
            return
        const next = root.zones.slice()
        next[index] = spec
        adapter.cities = next
    }

    // Add a city at the end. Ignored when the list is full or already has it.
    function addZone(spec) {
        if (root.zones.length >= root.maxZones || root.zones.indexOf(spec) >= 0)
            return
        adapter.cities = root.zones.concat([spec])
    }

    // Remove the city at `index` (0 = the first saved city, not the home row).
    function removeZone(index) {
        if (index < 0 || index >= root.zones.length)
            return
        const next = root.zones.slice()
        next.splice(index, 1)
        adapter.cities = next
    }

    function setHomeCity(spec) {
        adapter.homeCity = spec
    }

    function setWeatherCity(spec) {
        adapter.weatherCity = spec
    }

    function setShowJalaliCalendar(enabled) {
        adapter.showJalaliCalendar = !!enabled
    }

    function setFirstDayOfWeek(day) {
        const value = Number(day)
        if (!isFinite(value) || Math.floor(value) !== value || value < 0 || value > 6)
            return
        adapter.firstDayOfWeek = value
    }

    function setShowGregorianHolidays(enabled) {
        adapter.showGregorianHolidays = !!enabled
    }

    function setShowJalaliHolidays(enabled) {
        adapter.showJalaliHolidays = !!enabled
    }

    // Initialize missing values from the OS timezone. The old Mashhad value
    // was the previous hard-coded first-run default, so migrate it only once;
    // after that, even a user deliberately choosing Mashhad remains saved.
    function applySystemDefaults() {
        if (!root.settingsReady || root.systemZoneId === "")
            return

        const city = Cities.find(root.systemZoneId)
        const spec = Cities.specOf(city)

        if (adapter.homeCity.trim() === "")
            adapter.homeCity = spec

        if (!adapter.defaultsMigrated) {
            if (adapter.weatherCity.trim() === ""
                    || adapter.weatherCity === "Asia/Tehran|Mashhad") {
                adapter.weatherCity = city.lat !== null && city.lon !== null ? spec : ""
            }
            adapter.defaultsMigrated = true
        }
    }

    function detectSystemZone() {
        if (!systemZoneProcess.running)
            systemZoneProcess.running = true
    }

    UserFile {
        id: userFile
        name: "cities.json"
    }

    FileView {
        id: file

        path: userFile.path

        // Write the adapter back whenever a city or timezone is changed.
        onAdapterUpdated: writeAdapter()

        onLoaded: {
            root.settingsReady = true
            root.applySystemDefaults()
        }

        // First run: create the file with the default clock cities, then
        // write the detected system defaults as soon as they are available.
        onLoadFailed: error => {
            root.settingsReady = true
            root.applySystemDefaults()
            if (error === FileViewError.FileNotFound)
                writeAdapter()
        }

        JsonAdapter {
            id: adapter
            property list<string> cities: root.defaults
            property string homeCity: ""
            property string weatherCity: ""
            property bool showJalaliCalendar: false
            property int firstDayOfWeek: 0
            property bool showGregorianHolidays: true
            property bool showJalaliHolidays: true
            property bool defaultsMigrated: false
        }
    }

    Process {
        id: systemZoneProcess

        command: [
            "sh", "-c",
            "zone=$(timedatectl show -p Timezone --value 2>/dev/null); "
                + "if [ -z \"$zone\" ]; then "
                + "path=$(readlink -f /etc/localtime 2>/dev/null); "
                + "case \"$path\" in */zoneinfo/*) zone=${path#*/zoneinfo/} ;; esac; "
                + "fi; "
                + "if [ -z \"$zone\" ]; then zone=$(cat /etc/timezone 2>/dev/null); fi; "
                + "printf '%s\\n' \"$zone\""
        ]

        stdout: StdioCollector {
            onStreamFinished: {
                const zone = text.trim()
                if (/^[A-Za-z][A-Za-z0-9_+\-/]*$/.test(zone)) {
                    root.systemZoneId = zone
                    root.applySystemDefaults()
                } else {
                    console.warn("Could not detect the operating system timezone")
                }
            }
        }
    }

    Component.onCompleted: detectSystemZone()
}
