# Quickshell bar: layout

Each bar popup has its own folder under `popups/`. Open that folder and you have
the card, the bar button, the data singleton, the helper scripts, the tests and
the docs for it.

```
shell.qml           entry point
notes.json          saved notes   (user data, stays next to shell.qml)
cities.json         saved cities  (user data, stays next to shell.qml)

bar/                the bar itself: Bar, settings window, backup, workspaces, clock pill,
                    system tray, PopupHost (the shared popup surface), FoldTools
dock/               the app dock and its picker
common/             shared by several popups: Theme, BarState, Icon, Button, Toggle, Chip,
                    Sparkline, SeekBar, glass background, CityStore + CityPicker,
                    icon assets
popups/
  vpn/              VpnCard, VpnButton, VpnData, scripts/, tests/, assets/flags, shaders/, VPN-SETUP.md
  network/          NetworkCard/Button/Data, UsagePage + UsageData (traffic usage), scripts/, tests/
  bluetooth/  system/  power/  monitor/  notifications/  reminders/  notes/
  media/            player, library, lyrics, downloads, video, equalizer, pinned lyric
  scheduler/        card, timeline, projects, alerts, Rust app source zip, patch
  feeds/  weather/  calendar/  world-clock/
tests/qml/          shared QML test runner (collects popups/*/tests/tst_*.qml)
_archive/           stale leftovers (PopupHost.qml.orig)
```

Inside a popup folder: QML files sit at the top, helper programs in `scripts/`,
tests in `tests/`, and any images or shaders in `assets/` or `shaders/`.

Each QML file imports the folders it uses, e.g. `import "../../common"`.
VPN also imports `popups/network` (it shows the same traffic-usage data).

Run tests from the shell folder:

    python3 -m unittest discover -s popups/vpn/tests -p 'test_*.py'   # one popup
    python3 tests/qml/run_qml_tests.py                                # QML tests (needs PySide6)
