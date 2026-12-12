# Full backup and restore

Bar settings > **Backup** saves the whole bar into one JSON file and brings it
back, also on a fresh install.

## What is in a backup

Each section can be included or excluded in **Bar settings > Backup > What to
include**. Only checked sections are written to a new backup, and only checked
sections are read from a backup during restore.

| Section | Files |
| --- | --- |
| Bar and dock | `bar-layout.json`, `dock.json`, `tray.json`, `media-downloads.json` (shell state folder) |
| Notes and cities | `notes.json`, `cities.json` (next to `shell.qml`) |
| Reminders | `reminders.json` |
| Feeds | `feeds.json` and other `feeds*` files |
| Network and power | `net-off.json`, `net-usage.json`, `power.json` |
| VPN | `vpn.json`, `vpn-secrets.json` |
| Other app data | any other top-level `*.json` in `~/.local/state/quickshell` |
| Monitor layouts | saved monitor layouts (`~/.local/state/quickshell-monitor/state.json`) |
| Scheduler | `state.json`: projects, modules, tasks, schedule, sleep hours |
| Password manager | *optional, off by default*: the whole pass store and its GPG public/private keys, stored as an embedded zip inside the JSON backup |

Not included: downloaded media files, the feed icon cache, and the Scheduler's
own folder settings (they are paths that only mean something on one machine).
The Scheduler is restored into whichever data folder it uses on the new machine.

The **Password manager** section is off by default. Checking it shows a master
password field: **Back up now** passes that password to the password helper on
stdin (never on the command line or in the backup) so the private GPG key can
be exported. The helper writes its normal password backup zip, which is then
embedded base64 inside the bar backup JSON. On restore, selecting Password
manager imports those keys and restores the pass store; supplying the master
password is optional but lets the helper keep a `pre-restore-*.zip` safety
copy of the current password store. The pass store path and GPG setup are
described in `popups/pass/PASS.md`.

## Using it

- Choose the sections to include under **What to include**.
- **Back up now** writes `bar-backup-<date>-<time>.json` to the backup folder
  (default `~/Documents/Quickshell-Backups`, or `~/Quickshell-Backups` when
  there is no Documents folder). *Backup folder* changes it.
- **Restore from file...** takes a path (or Browse) and asks for confirmation.
  Recent backups in the folder have a *Restore* button of their own.
- Before restoring, what is on the machine is saved as `pre-restore-<time>.json`
  in the same folder, so a restore can be undone with another restore.
  (The password store gets its own `pre-restore-*.zip` safety copy when a
  password is supplied.)
- After a restore the shell reloads itself so every setting is read again.

The file is created readable by you only, since it includes VPN secrets and,
when selected, password data.

## After a reinstall

1. Install the bar and start it.
2. Double-click an empty part of the bar, click the gear, open **Backup**.
3. **Restore from file...**, pick your backup, confirm.

## Command line

```
python3 bar/scripts/bar-backup.py backup  --state-dir DIR --shell-dir DIR [--dir BACKUPS] [--sections LIST]
python3 bar/scripts/bar-backup.py list    [--dir BACKUPS]
python3 bar/scripts/bar-backup.py restore FILE --state-dir DIR --shell-dir DIR [--dir BACKUPS] [--sections LIST]
```

`--sections` is a comma-separated list of `bar,notes,reminders,feeds,network,vpn,other,monitor,scheduler,passwords` (or `all`); without it the default is every section except `passwords`. When `passwords` is selected, the master password is sent as one JSON line on stdin, e.g. `printf '{"passphrase":"..."}\n' | python3 bar/scripts/bar-backup.py backup ... --sections bar,passwords`. The password is never an argument.

Tests: `python3 -m unittest bar/tests/test_bar_backup.py`.

## Scheduler only

Scheduler settings > **Backup and restore** saves just the Scheduler (projects,
modules, tasks, schedule, sleep hours, alarms) into one JSON file, in the same
format the Scheduler app exports:

```
{ "app": "Scheduler", "formatVersion": 1, "exportedAt": "...Z",
  "summary": { "projects": 5, "activeProjects": 4, "frozenProjects": 1 },
  "data": { ...the Scheduler state... } }
```

- **Back up now** writes `scheduler-backup-<YYYY-MM-DD>.json` to the Scheduler
  backup folder (*Backup folder...* changes it; a second backup on the same day
  gets `-2`, `-3`, ...).
- **Restore from file...** (or *Restore* on a recent backup) replaces the
  Scheduler's data with the file's. What was there is first saved as
  `pre-restore-<time>.json` in the same folder.
- Files exported by the Scheduler app restore as they are. Older backups made
  by this helper and a plain `state.json` are still accepted.

The full backup above includes the Scheduler too; use whichever fits.
`popups/scheduler/scripts/scheduler-ctl.py` has matching `backup` / `restore` /
`list-backups` commands for scripts.
