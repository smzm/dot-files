# Dictation practice

The second tab of the language popup (the flashcards button). Port of
`dictation-web`. Switch tabs with the control at the top or Ctrl+Tab.

Opening a video alone checks it for text subtitles (picture subtitles such as
PGS can't be used). Extracted tracks are kept in the state folder.

Needs: `qt6-multimedia`; `ffmpeg` for embedded subtitles; `zenity` or `kdialog` to choose files; Piper (below),
or else `espeak-ng` / `spd-say`, for "Say"; a connection for "Define".

Open a media file and its `.srt`/`.vtt` together (or drop them on the card).
Right-click the bar button to pin the popup while dragging files in.
Settings, key bindings, saved words and position are kept in Quickshell's
state folder as `dictation.json`.

## Closing a video

The **×** button in the header unloads the file and forgets its position, so it
is not offered again. Subtitles extracted from it are deleted unless a saved
word still uses them. Your video file is never touched. Hiding the popup only
pauses, and after 30 seconds the file is unloaded to free memory. It reloads at
the same spot when you open the popup again.

## Natural voice for "Say" (offline)

The first press of **Say** sets this up, one confirmed step at a time:

1. On Arch without `yay` or `paru`: install `yay` (the `yay-bin` package).
2. Install `piper-tts` from the AUR.
3. Pick and download a voice; each one shows its size.

Every step runs in the background. You can close the card; a notification says
when to come back. `sudo` asks for the password with `zenity` or `kdialog` (or
your own `SUDO_ASKPASS`). The AUR recipe is not shown for review, so use
**View package** first if you want to read it. The last step's output is in
`~/.cache/dictation-say/setup.log`. **Not now** uses the basic voice until
Quickshell restarts.

The same by hand on Arch:

```sh
yay -S piper-tts
python3 -m piper_tts.download_voices en_US-lessac-medium \
    --data-dir ~/.local/share/piper-voices
```

Elsewhere, use a venv. Run once, with a
connection:

```sh
python3 -m venv ~/.local/share/piper-venv
~/.local/share/piper-venv/bin/pip install piper-tts
~/.local/share/piper-venv/bin/python -m piper.download_voices en_US-lessac-medium \
    --data-dir ~/.local/share/piper-voices
```

After that it works offline. Each word is cached in `~/.cache/dictation-say`,
so hearing it again is immediate.

## Changing the voice

Open **Settings** (Alt+P), then **Change** next to *Voice for “Say”*. All English
Piper voices are listed. **Download** fetches and selects one, **Use** switches
to an installed one, and **Play sample** lets you hear it. Your pick is kept in
`~/.local/share/piper-voices/selected` and wins over `DICTATION_VOICE`.
Voices with several speakers use their first one.

## Volume

**Say** follows the card's volume slider and mute, then the system volume.
Every voice is levelled to about -20 dBFS so switching voices doesn't jump.
