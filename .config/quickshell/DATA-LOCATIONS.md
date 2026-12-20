# Quickshell data and cleanup

The config folder holds source code only. The bar writes nothing into it.

Quickshell's disposable cache and scratch files are kept under one directory:

```text
${XDG_CACHE_HOME:-$HOME/.cache}/quickshell/
```

The folder is outside this source checkout, so adding the project to Git does
not include these files. It contains or may contain:

- `pass-icons/`: cached Password Manager service favicons.
- `feed-icons/`: cached feed-reader service favicons. Successful icons are reused
  from disk; failed lookups have a 12-hour negative-cache marker.
- `media/`: the last proven browser profile lookup used by media download.
- `lyrics/` and media artwork files: cached lyrics and artwork written through
  `Quickshell.cachePath()`.
- `tmp/`: short-lived scratch files used by backup/restore, VPN import and the
  media download helper.

Password Manager favicons are stored as ordinary local files in `pass-icons/`.
Successful icons are reused from disk after reopening the popup or restarting
Quickshell. Services without a usable icon get a 12-hour negative-cache marker,
so the same missing icon is not requested again on every open. Removing a
password entry also removes its icon from the cache when no other entry uses
that site. Password Manager backup zips carry the cached icons of current
entries; the bar's own backup/restore archive does not scan the cache folder.

## Clear disposable data

Close Quickshell, then run:

```bash
./bar/scripts/clear-cache.sh
```

The script asks before removing the complete `quickshell` cache directory. Use
`./bar/scripts/clear-cache.sh --yes` to skip the prompt. The application
recreates cache folders as needed. Clearing this folder does **not** remove
saved settings, notes, cities, scheduler tasks, reminders, VPN profiles,
password-store entries, downloaded media, or backup archives.

## Data that is intentionally kept

These are persistent user data, not disposable cache, and must not be deleted
as part of cache cleanup:

- Quickshell state/settings under `$XDG_STATE_HOME/quickshell/` (or
  `~/.local/state/quickshell/`).
- Other module state such as monitor state under
  `$XDG_STATE_HOME/quickshell-monitor/`.
- Scheduler data under the Scheduler data directory (normally
  `~/.config/Scheduler/data/`).
- Notepad and city preferences: `notes.json` and `cities.json` in `user/`
  under the shell's state folder. Older copies beside `shell.qml` are moved
  there the first time the bar starts.
- The podcast and transcript folders (`save-folders.json` in the state folder)
  and everything saved in them. By default: downloads in the Downloads folder,
  offline episodes in `$XDG_DATA_HOME/quickshell/podcasts/`, generated
  transcripts in the cache. In a chosen folder, offline episodes are in
  `.offline/` and generated transcripts in `.transcripts/`. An offline episode
  keeps a copy of its transcript (`.jsonl`) beside the audio.
- Password entries and keys in the user's configured `pass` store/GPG home.
- Downloads and resumable partial downloads in the user-selected media folder.
- User-created backup archives (normally `~/Documents/Quickshell-Backups/`).

The bar backup script reads only the persistent state/config locations above;
it never scans or includes `$XDG_CACHE_HOME/quickshell/`. Cache deletion is
therefore independent of backup/restore.

A few temporary files intentionally remain beside the file they are updating:
these are atomic-write staging files, created and removed in the same directory
so the final rename is safe across filesystems. Password-store restore staging
also stays next to the password store for the same reason. The privileged VPN
installer validates a temporary sudoers file using the operating system's
temporary directory; it removes that file on success or failure. Quickshell's
own runtime socket and logs remain under `$XDG_RUNTIME_DIR`, which is session-
scoped and managed by the operating system. Media partial downloads remain in
the destination `.partial` folder because they are required for resume. Test
suites also use the operating system's temporary directory and clean their test
fixtures independently of the running bar.
