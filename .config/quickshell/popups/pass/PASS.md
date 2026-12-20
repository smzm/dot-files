# Passwords (pass) card

A lock icon in the bar (left of the network icon). Hovering it opens the
card, just like the other bar icons; clicking it keeps it open. Right-click
pins it open.

## What it does

- **First-run setup**: when there is no `~/.password-store` (or
  `$PASSWORD_STORE_DIR`), the store has no `.gpg-id`, or the GPG secret key it
  needs is missing, the popup opens a setup page instead of the lock screen.
  It can create a new GPG key pair (name, email, confirmed master password)
  and the store in one step, use an existing secret key for a new store,
  finish configuring an empty store, or restore a backup zip with its keys.
  A freshly created key unlocks straight into the empty vault. If an existing
  store's secret key is missing, the page says which recipient is missing and
  offers the backup restore route instead of asking for a password that
  cannot work.
- **Lock page**: asks for the master password, which is the passphrase of the
  GPG key your store is encrypted to. It is checked by really decrypting an
  entry, so a wrong password is refused.
- **Unified tree**: every entry of the store is shown in one nested
  folder/file tree — passwords, one-time codes and entries that hold both, no
  separate tabs. Each row has the site favicon and the account name with its
  username/email stacked underneath (OTP-only entries without a user show
  issuer/account there); the website address stays in the opened entry page.
  On the right, the password copy button and live OTP code pill(s) sit beside
  each other. Clicking the key copies the password; clicking a code copies it.
  Entries with several OTP links show each code stacked, and standalone OTP
  entries (no password of their own) live in the same tree. Folders collapse,
  show item counts and guide lines, and empty folders are shown too. Favicons
  are cached under `${XDG_CACHE_HOME:-$HOME/.cache}/quickshell/pass-icons`,
  falling back to a muted initial. Searching matches names, usernames, hosts
  and OTP issuers/accounts and opens matching paths.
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
- **Entry page**: a hero card shows the favicon, name, folder path and
  username (with copy), followed by a password card that reveals/copies the
  password. A one-time code card lists every live code with its issuer,
  countdown, progress bar and copy action (when an entry has no OTP it offers
  *Add code*). The website row and a notes card follow. Use Edit (pencil) to
  change the entry or choose *Remove entry* at the bottom of the edit page;
  removal asks for confirmation. No trash icons are shown on the password or
  folder rows.
- **Add / edit**: grouped cards for entry basics (name `mail/work` makes or
  uses a folder, username), security (full-width password with the dice for a
  random one, one-time link) and web/notes (website and a roomy notes box).
  A sticky footer keeps *Cancel* and *Save* in reach while scrolling. Changing
  the name renames it; including `/` also moves it into that folder. Extra OTP
  links already on an entry are kept when editing.
- **OTP**: every `otpauth://` token, including standalone entries, keyed
  `otp: otpauth://` / `otpauth: otpauth://` lines, and multiple tokens appended
  to one entry. TOTP tokens show a live code and countdown in the tree and the
  entry page; HOTP tokens are listed but code generation is not currently
  supported by this card. Click a TOTP code to copy it.
- **Settings, backup and restore**: the gear button (on the list header, or on
  the lock page) opens *Settings*. The first card chooses the **Auto-lock**
  timeout (5 minutes, 15 minutes, 30 minutes, 1 hour, 4 hours, 12 hours or
  Never) and has a **Lock now** button; the choice is saved in
  `pass-settings.json` in the shell state folder. **Back up now** writes one zip into
  `~/Documents/Quickshell-Backups` (or `~/Quickshell-Backups` when there is no
  Documents folder). The zip holds `manifest.json`, the whole
  `password-store/` folder (including hidden files such as `.gpg-id` and
  `.git`, so every entry keeps its password, website, username, one-time
  links and notes), cached website icons for the current entries under
  `icons/`, and `keys/public.asc`, `keys/private.asc` and
  `keys/ownertrust.txt` for the store's GPG recipients. Backing up needs the
  store to be unlocked, because the private key is exported with your master
  password. **Restore from file…** accepts a path or uses the native file
  chooser, asks for confirmation, imports the keys and ownertrust, restores
  the cached icons and replaces the store. When unlocked, the current store
  and keys are first saved as a `pre-restore-*.zip` in the same folder.
  Recent backups can be restored from the list too. The master password is
  passed to the helper on stdin and is never written into the zip or onto the
  command line.

Entries in `.password-store` use a labelled layout separated by `---`:

    USERNAME: me@example.com
    ---
    PASSWORD: the-password
    ---
    URL: https://example.com
    ---
    OTPAUTH: otpauth://totp/Example:me?secret=...&issuer=Example
    ---
    METADATA: any notes
    ---

A second one-time link adds another `OTPAUTH:` block. Multi-line notes follow
`METADATA:` until the final `---`. Older entries in the standard `pass`
layout (password on line one, `user:`/`url:` lines, bare `otpauth://` lines,
notes) are still read; they are re-encrypted once in the labelled layout on
the next unlock. Because the password is no longer on line one, third-party
tools that require the exact standard `pass` layout (such as `pass-otp`) will
not parse entries written this way.

Password Manager service icons are downloaded once into the local cache on
disk (`pass-icons/`) and reused from there to show them instantly after lock,
popup close or app restart. Failed lookups are suppressed for 12 hours.
Removing an entry drops its icon from the index and deletes the cached image
when no other entry uses the same site. Backup zips carry the cached icons of
the current entries so a restore can show them without downloading again.
See `../../DATA-LOCATIONS.md` for the one-command cache cleanup.

Git: if the store is a git repository, every add, edit, rename, move, folder
change and delete is committed like `pass` does.

## Locking

- the lock button in the list, detail and edit headers, the **Lock now**
  button on the settings page, or `qs ipc call pass lock`
- automatically after the timeout chosen under **Settings → Auto-lock**
  (default 1 hour after the card was last open; or never when set to Never)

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
    PassCard.qml     the card (setup, lock, list, detail, edit, settings)
    PassData.qml     state, saved settings and helper processes (singleton)
    scripts/pass-ctl.py   reads and writes the store with gpg; creates the key/store; computes the codes; caches favicons; backup/restore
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

