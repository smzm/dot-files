# Quickshell diagnostics update

This update contains two configuration-side improvements related to the log
messages discussed:

- **System tray icons:** tray icon theme names are checked with
  `Quickshell.iconPath(name, true)` before anything is requested, so a missing
  icon no longer logs "Could not load icon". Fallback order: the app's own
  icon, Bluetooth icons for `blueman-*`, generic application icons, then the
  bundled `assets/icons/app.svg` (works even if the theme has no generic
  icons). Direct image URLs and file paths are preserved.
- **MPRIS selection:** the media widget ignores `org.mpris.MediaPlayer2.playerctld`
  as a selectable player because it is a proxy for the active player, not an
  independent media player. This avoids selecting the proxy in place of the
  actual browser/player entry.

## Qt build warning

The warning that Quickshell was built against Qt 6.12.0 while Qt 6.12.1 is
installed cannot be fixed by editing these QML files. Rebuild the installed
AUR Quickshell package against the current Qt libraries. First check the
package source and installed versions:

```bash
pacman -Q quickshell qt6-base
pacman -Qm quickshell
```

Then rebuild `quickshell` using the rebuild option supported by your AUR
helper (for example, `paru -S quickshell --rebuild` or the equivalent for
your helper). Do not downgrade Qt to silence the warning.

## About the playerctld log message

The filter above prevents the proxy from being selected by this media widget.
Quickshell may still log a `NoActivePlayer` message while it discovers the
MPRIS D-Bus service and queries the proxy. If you do not use `playerctld` for
any other application, stopping/disabling that service is the system-level
way to avoid querying an idle proxy. The warning by itself is not a failure
of the media widget.

These changes do not replace checking the installed Qt icon theme and
`hicolor-icon-theme` package if other applications also have missing icons.

## Night light schedule

The monitor popup has a separate **Schedule** panel under Night light: a
switch plus "Turn on at" / "Turn off at" pickers (click or scroll the numbers,
hold an arrow to repeat; minutes move in 5-minute steps; hours may cross
midnight, e.g. 20:00 to 06:00). The times, last Night Light enabled state and colour temperature are saved in
`$XDG_STATE_HOME/quickshell-monitor/state.json`. At login, `MonitorData.qml`
invokes the restore command before refreshing the widget. The restore replays
the last widget-controlled provider state where safe; GNOME keeps its own
persistent dconf setting, and system-managed or conflicting providers are not
overridden. The schedule is then evaluated at shell startup and applied by the
shell using the same on/off control as the Night light switch, so it works with
every supported backend. The shell switches Night Light only when the
clock crosses the start or end time (and once when it starts), so turning it
on or off by hand inside the window is respected until the next start/end. The
schedule runs while Quickshell is running.

## playerctld warning

Quickshell logs the two `playerctld ... NoActivePlayer` lines itself while it
lists MPRIS players on D-Bus; no QML can stop that query. Either stop the
proxy (`playerctld shutdown`, and remove any `playerctld daemon` autostart in
your Hyprland config) or hide the category:

```bash
QT_LOGGING_RULES="quickshell.dbus.properties.warning=false" qs
# or: qs --log-rules "quickshell.dbus.properties.warning=false"
```
