# Flashcards (AnkiWeb)

A popup in the bar's fold-out group, just left of the reminder button. It shows
your AnkiWeb decks and lets you study them. Reviews are real Anki reviews: they
are scheduled by Anki's own engine and go back to AnkiWeb on the next sync.

Turn it on or off in Bar settings, under Personal modules, Flashcards.

## First use

1. Hover or click the flashcards button.
2. The first time, press **Install engine**. This makes a private Python
   virtualenv and installs the `anki` package into it (about 60 MB). It needs
   `python3` with the `venv` module, and a connection. Nothing is installed
   system-wide.
3. Sign in with your AnkiWeb email and password. The first sync downloads your
   collection; images and audio follow in the background.

Your password goes to AnkiWeb and is never written to disk. AnkiWeb answers with
a sync token and only that token is kept, in `~/.local/state/quickshell/anki/auth.json`
(mode 0600). It is the same kind of token Anki Desktop keeps.

## Studying

The home card sits on a gradient built from the accent colour. The top shows
today's due count with its new, learning and review split (and a colour bar of
the same split), and a glass chip with your streak, cards reviewed today and the
size of the collection. Below that, a month panel adds up the reviews and active
days of Anki's current scheduler month next to a calendar heatmap. Each square
is a day, indigo through blue and sky to mint for more reviews; days still to
come are an empty outline and today has a white ring. Hover a day to enlarge it
and see its date and exact review count. The grid only has as many rows as the
month needs. The heatmap uses review history from the local Anki collection, so
it updates after reviews and syncs.

Click a deck. Space (or Enter) shows the answer, then 1 to 4 (or Space for
Good) rate it: Again, Hard, Good, Easy. The buttons show the next interval.
`R` plays the card's audio. Escape goes back.

When the answer is shown, the question shrinks and dims so both fit on the card
and the answer, set on its own tinted panel, is the focus. To read the question
again, scroll up over the card (or click the question, or press Up): the question
grows back and the answer steps back. Scroll down, click the answer or press Down
to return to the answer. A very long answer is scrolled into view instead.

Cards are drawn in the bar's own style: fonts, colours and layout from a card's
template are dropped, bold, italic, lists, images, audio, ruby readings and cloze
deletions are kept. Persian and Arabic text uses the bar's Persian font.
LaTeX and MathJax are shown as plain text.

## Syncing

- After a session, shortly after the popup closes, every 45 minutes, and when you
  open the popup after 15 minutes, if *Sync automatically* is on.
- A normal sync never overwrites either side. If AnkiWeb and this computer have
  diverged so far that Anki needs a full upload or download (for example, you
  changed a note type in Anki Desktop), the popup asks which copy to keep. It
  never picks for you.
- **Sign out** sends any unsent reviews first, then removes this computer's copy.

## Where things are

| What | Where |
| --- | --- |
| Collection and media | `~/.local/share/quickshell/anki/` |
| Anki engine (venv) | `~/.local/share/quickshell/anki/venv/` |
| Sync token | `~/.local/state/quickshell/anki/auth.json` |
| Preferences | `~/.local/state/quickshell/flashcards.json` |

The collection is a private copy used only by the bar. It does not touch Anki
Desktop's profile.

## Self-hosted sync server

`python3 popups/flashcards/scripts/anki-ctl.py set endpoint http://host:port/`
points the helper at your own server instead of AnkiWeb.

## Tests

    python3 tests/qml/run_qml_tests.py                      # QML (needs PySide6)
    python3 -m venv /tmp/anki-venv && /tmp/anki-venv/bin/pip install anki
    /tmp/anki-venv/bin/python -m unittest discover -s popups/flashcards/tests

The helper tests start Anki's own sync server on localhost and drive the helper
through login, sync, media, studying, conflicts and sign-out.
