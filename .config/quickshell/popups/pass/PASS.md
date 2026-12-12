# Passwords (pass) card

A lock icon in the bar (left of the network icon). Hovering it opens the
card, just like the other bar icons; clicking it keeps it open. Right-click
pins it open.

## What it does

- **Lock page**: asks for the master password, which is the passphrase of the
  GPG key your store is encrypted to. It is checked by really decrypting an
  entry, so a wrong password is refused.
- **Passwords**: every entry of `~/.password-store` (or `$PASSWORD_STORE_DIR`),
  shown as a modern nested folder/file tree with collapsible folders, item
  counts, guide lines and each site's favicon (cached under
  `${XDG_CACHE_HOME:-$HOME/.cache}/quickshell/pass-icons`, falling back to a muted initial). Empty
  folders are shown too. Standalone OTP entries (entries with no password of
  their own) are left out of this tree, along with folders that hold only
  such entries; they appear only on the OTP page. Searching opens matching
  paths. A row's copy button copies its password; clicking the row opens it.
- **Folders and moving**: the folder-plus button in the header creates a
  folder (nested paths like `mail/work` work). The pencil button on a folder
  opens *Rename or move folder*: change the name, use `/` to set the directory,
  or choose the text-only *Remove this folder* action. Removing asks first and
  says how many entries are inside. For example `archive/finance` moves
  the folder into `archive` and renames it `finance`. Renaming an entry works
  the same way: open it, press edit, and put a path such as `mail/work` in
  the name field; the part before the last `/` becomes its folder (a live
  preview shows the folder and name while you type). A leading `/` is not
  needed and the field can be left as just a name to stay in the current
  folder. The grip on the right of every row also moves entries and folders
  by dragging: drop it onto a folder row (or onto an entry to move it into
  that entry's folder), or onto the store summary bar/empty list space for
  the top level. Moving a folder into a subtree with a different `.gpg-id`
  re-encrypts its entries for the destination keys.
- **Entry page**: username, password (hidden until you press the eye), link
  and notes. Use Edit (pencil) to change the entry or choose *Remove entry*
  at the bottom of the edit page; removal asks for confirmation. No trash
  icons are shown on the password or folder rows. One-time codes are on the
  OTP page.
- **Add / edit**: name (`mail/work` makes or uses a folder), username, password
  (the dice makes a random one), link, otpauth link, notes. Changing the name
  renames it; including `/` also moves it into that folder.
- **OTP**: every `otpauth://` token, including standalone entries, keyed
  `otp: otpauth://` / `otpauth: otpauth://` lines, and multiple tokens appended
  to one entry. All OTP codes are shown only on this page. TOTP tokens show a
  live code and countdown; HOTP tokens are listed but code generation is not
  currently supported by this card. Click a TOTP row to copy the code.
- **Backup and restore**: the gear button (on the list header, or on the lock
  page) opens *Backup & restore*. **Back up now** writes one zip into
  `~/Documents/Quickshell-Backups` (or `~/Quickshell-Backups` when there is no
  Documents folder). The zip holds `manifest.json`, the whole
  `password-store/` folder (including hidden files such as `.gpg-id` and
  `.git`), and `keys/public.asc`, `keys/private.asc` and
  `keys/ownertrust.txt` for the store's GPG recipients. Backing up needs the
  store to be unlocked, because the private key is exported with your master
  password. **Restore from file…** accepts a path or uses the native file
  chooser, asks for confirmation, imports the keys and ownertrust, and
  replaces the store. When unlocked, the current store and keys are first
  saved as a `pre-restore-*.zip` in the same folder. Recent backups can be
  restored from the list too. The master password is passed to the helper on
  stdin and is never written into the zip or onto the command line.

An entry is the normal `pass` layout, so the terminal sees the same data:

    the-password
    user: me@example.com
    url: https://example.com

Password Manager service icons are cached on disk outside the password store
and are never added to password backups. Successful icons survive popup locks
and app restarts; failed lookups are suppressed for 12 hours. See
`../../DATA-LOCATIONS.md` for the one-command cache cleanup.
    otpauth://totp/Example:me?secret=...&issuer=Example
    any notes

Git: if the store is a git repository, every add, edit, rename, move, folder
change and delete is committed like `pass` does.

## Locking

- the lock button in the header, or `qs ipc call pass lock`
- automatically 5 minutes after the card was last open (`autoLockMinutes` in
  `PassData.qml`)

Locking also tells gpg-agent to forget the password, so a terminal `pass` asks
again. For the same reason, unlocking makes gpg-agent forget first: a password
the agent still remembers would otherwise be accepted whatever was typed.

## Safety notes

- The password goes to the helper on stdin, never on the command line.
- Decrypted entries are not kept: a password is fetched when its page opens
  and dropped when it closes. User names, links and one-time links stay in
  memory until the card locks.
- Copied text is cleared from the clipboard after 45 s (`clipboardSeconds`),
  only if nothing else was copied meanwhile. Needs `wl-clipboard`.
- A GPG key with no passphrase cannot be protected by this lock.

## Files

    PassButton.qml   the bar icon
    PassCard.qml     the card (lock, list, otp, detail, edit, settings)
    PassData.qml     state and helper processes (singleton)
    scripts/pass-ctl.py   reads and writes the store with gpg; computes the codes; caches favicons; backup/restore
    tests/test_pass.py    python3 -m unittest discover -s popups/pass/tests -p 'test_*.py'

Needs: `gpg`, `python3`, `wl-clipboard` (copy), network access for first-time
favicon downloads, and optionally `zenity`, `kdialog` or `yad` for the native
file chooser (the path can always be typed). Not needed: the `pass` command.
Turn the icon off in Bar settings > System modules > Passwords.

Service icons are cached on disk outside the password store and are never added to password backups. Failed icon lookups are cached for 12 hours to avoid repeated requests. See `../../DATA-LOCATIONS.md` for the one-command cache cleanup.

### Icons ready when the list opens

The helper keeps `entry-icons.json` next to the cached icons. It maps an entry
name to an icon file name (the site itself is only stored as a hash) and is
only readable by you. The card loads it as soon as it starts and again each
time it opens, so on unlock the collapsed folder list already shows every
cached icon, before any entry has been decrypted. The `meta` pass that reads
every entry's website is now run on several gpg processes at once, and
refreshes the file; only icons that are not cached yet are downloaded.

