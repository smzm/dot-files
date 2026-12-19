# Quickshell diagnostics update

This update contains two configuration-side improvements related to the log
messages discussed:

- **System tray icons:** tray icon theme names are checked with
  `Quickshell.iconPath(name, true)` before anything is requested, so a missing
  icon no longer logs "Could not load icon". Fallback order: the app's own
  icon, Bluetooth icons for `blueman-*`, generic application icons, then the
  bundled `common/assets/icons/app.svg` (works even if the theme has no generic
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

The media widget already filters `org.mpris.MediaPlayer2.playerctld` out of
its selectable players. That filter is intentionally retained: this widget
selects real browser/player MPRIS services directly and does not need
`playerctld`'s proxy.

The warning occurs earlier, inside Quickshell's built-in MPRIS service. It
discovers and introspects registered MPRIS D-Bus names before QML receives
`Mpris.players.values`, so a QML `filter()` cannot catch the proxy's
`NoActivePlayer` error. This is a known interaction between Quickshell's MPRIS
property query and an idle `playerctld` proxy; it does not mean the media
widget has failed.

To stop the idle proxy, run the included helper from this folder:

```bash
./popups/media/scripts/stop-playerctld-for-quickshell.sh
```

The helper first lists any detected user units/processes and asks before
stopping or disabling them. Disabling `playerctld` can affect other
applications or media-key bindings that rely on playerctl's most-recently
active-player selection. Quickshell's own media widget will continue to work
because it selects actual MPRIS players directly. If `playerctld` is started
manually from a compositor/session startup file, remove the `playerctld
daemon` line there as well.

To inspect the source of the daemon, use:

```bash
pgrep -a playerctld
systemctl --user list-units --all | grep -i playerctld
rg -n 'playerctld daemon' ~/.config 2>/dev/null
```

Avoid globally disabling the entire `quickshell.dbus.properties` warning
category just to hide this one message; doing so could conceal unrelated D-Bus
property errors.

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

## Fold-out tools, reminders and notifications

- The `<` button left of the weather pill slides out the reminder button and
  the bell. Both tools, and the tray drawer's hidden icons, now slide out from
  the edge of their `<` button (each one slightly after the one before it).
- Hovering the reminder button or the bell shows its card in the shared popup
  window, so it can never overlap the weather, calendar, clock or media cards.
  The reminder card only takes the keyboard when you click into it; a
  half-written reminder is kept if the popup closes. Clicking the bell still
  switches notifications on or off.
- If the bell looks dimmed, hover it: the card says why. To see the same
  answer in a terminal run `python3 popups/notifications/scripts/notify-ctl.py status` and read the
  `reason` field. Only mako, dunst, swaync and hokum can be switched.
