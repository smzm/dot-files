# Full backup and restore

Bar settings > **Backup** saves the whole bar into one JSON file and brings it
back, also on a fresh install.

## What is in a backup

| Group | Files |
| --- | --- |
| Bar and dock | `bar-layout.json`, `dock.json`, `tray.json`, `media-downloads.json` (shell state folder) |
| Notes and cities | `notes.json`, `cities.json` (next to `shell.qml`) |
| App data | reminders, feeds, network usage, network on/off state, VPN profiles and VPN secrets (`~/.local/state/quickshell/*.json`) |
| Monitors | saved monitor layouts (`~/.local/state/quickshell-monitor/state.json`) |
| Scheduler | `state.json`: projects, modules, tasks, schedule, sleep hours |

Not included: downloaded media files, the feed icon cache, and the Scheduler's
own folder settings (they are paths that only mean something on one machine).
The Scheduler is restored into whichever data folder it uses on the new machine.

## Using it

- **Back up now** writes `bar-backup-<date>-<time>.json` to the backup folder
  (default `~/Documents/Quickshell-Backups`, or `~/Quickshell-Backups` when
  there is no Documents folder). *Backup folder* changes it.
- **Restore from file...** takes a path (or Browse) and asks for confirmation.
  Recent backups in the folder have a *Restore* button of their own.
- Before restoring, what is on the machine is saved as `pre-restore-<time>.json`
  in the same folder, so a restore can be undone with another restore.
- After a restore the shell reloads itself so every setting is read again.

The file is created readable by you only, since it includes VPN secrets.

## After a reinstall

1. Install the bar and start it.
2. Double-click an empty part of the bar, click the gear, open **Backup**.
3. **Restore from file...**, pick your backup, confirm.

## Command line

```
python3 bar/scripts/bar-backup.py backup  --state-dir DIR --shell-dir DIR [--dir BACKUPS]
python3 bar/scripts/bar-backup.py list    [--dir BACKUPS]
python3 bar/scripts/bar-backup.py restore FILE --state-dir DIR --shell-dir DIR [--dir BACKUPS]
```

Tests: `python3 -m unittest bar/tests/test_bar_backup.py`.

The Scheduler settings no longer have their own backup and restore card; the
full backup includes the Scheduler's data. `popups/scheduler/scripts/scheduler-ctl.py` still
accepts its `backup` / `restore` commands for scripts.
