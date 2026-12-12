# App dock

A dock of pinned apps that appears **only on a workspace with no open windows**
(per screen) and slides away as soon as a window opens, e.g. the app you just
started from it.

## Files

| File | What it is |
| --- | --- |
| `DockData.qml` | Saved state (`dock.json` in the shell state dir): pinned apps, position, icon size, magnify, labels, background on/off, colour, opacity. |
| `dock/Dock.qml` | The dock window (one per screen). |
| `dock/DockPicker.qml` | Searchable "pin apps" overlay (one per screen). |
| `dock/scripts/icon-resolve.py` | Finds icons that are not in the icon theme (Zed, Zen, Flatpak apps...). Tests: `dock/tests/test_icon_resolve.py`. |
| `shell.qml` | Creates both, plus the `dock` IPC handler. |
| `bar/BarSettingsWindow.qml` | New **Dock** tab. |

## Using it

- Left click: start the app (icon bounces until its window opens).
- Right click: open, the app's own actions, move left/right, unpin.
- Drag and drop: press an app and drag it sideways; the others slide aside to
  make room, and it lands where you let go.
- `+` tile: only shown while the bar is in edit mode. Double-click an empty
  part of the bar so its settings button shows, and the dock comes up (even
  over open windows) with a `+` tile; both go again when the settings button
  does (double-click again, or open settings). With no apps pinned the dock
  stays out of sight until then.
  Bar settings > Dock > *Add or remove apps* opens the same picker.
- Bar settings > Modules > *App dock*, or Dock tab: turn the dock on or off.
- Bar settings > Dock: top/bottom, icon size, magnification, whether the app's
  name shows when you hover an icon, and
  the **Background**: show or hide the card, pick its colour (swatches or any
  `#RRGGBB`) and its opacity. Lines and hover plates switch to dark on a light
  card. With the card off the icons float on the desktop.

The card casts one soft, faint shadow that falls downward, so it also shows
below the dock. Hover an icon to see the app's name. An app with no icon gets a
minimal drawn placeholder (a tinted rounded square with its first letter). The dock window sits flush
with the screen edge and the card floats 16 px inside it, which leaves room for
the shadow underneath.

```
qs ipc call dock pin firefox      # desktop entry id (file name without .desktop)
qs ipc call dock unpin firefox
qs ipc call dock position top     # or bottom
qs ipc call dock toggle
```

## Optional: blurred glass background

Layer surfaces are only translucent by default. For a blurred backdrop on
Hyprland add a layer rule for the namespace `quickshell-dock`, e.g.

```
layerrule = blur, quickshell-dock
layerrule = ignorealpha 0.2, quickshell-dock
```

(newer Hyprland versions use the `match:namespace quickshell-dock` rule syntax;
check the wiki for your version).

## Icons that do not show

If an app shows a generic icon, check what its launcher asks for:

```
grep -H '^Icon=\|^Exec=' ~/.local/share/applications/*zed* /usr/share/applications/*zen* 2>/dev/null
```

The resolver searches the icon theme folders, Flatpak/Snap export folders,
`~/.icons`, `pixmaps`, and the folder the app's executable lives in. If your
app's icon is somewhere else, tell me the `Icon=` and `Exec=` lines.
