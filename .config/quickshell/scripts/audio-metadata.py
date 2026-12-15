#!/usr/bin/env python3
"""Embed a track cover and lyrics into an audio file without sidecars."""

from __future__ import annotations

import base64
import sys
from pathlib import Path

from mutagen.flac import FLAC, Picture
from mutagen.id3 import APIC, ID3, ID3NoHeaderError, USLT
from mutagen.mp4 import MP4, MP4Cover
from mutagen.oggopus import OggOpus
from mutagen.oggvorbis import OggVorbis
from mutagen.wave import WAVE


def make_picture(data: bytes) -> Picture:
    picture = Picture()
    picture.type = 3  # Front cover
    picture.mime = "image/jpeg"
    picture.desc = "Cover"
    picture.data = data
    return picture


def embed_cover(path: Path, cover_path: Path) -> None:
    data = cover_path.read_bytes()
    if not data:
        raise ValueError("The cover image is empty")

    suffix = path.suffix.lower()

    if suffix == ".mp3":
        try:
            tags = ID3(path)
        except ID3NoHeaderError:
            tags = ID3()
        tags.delall("APIC")
        tags.add(APIC(
            encoding=3,
            mime="image/jpeg",
            type=3,
            desc="Cover",
            data=data,
        ))
        tags.save(path, v2_version=3)
        return

    if suffix == ".m4a":
        audio = MP4(path)
        if audio.tags is None:
            audio.add_tags()
        audio.tags["covr"] = [MP4Cover(data, imageformat=MP4Cover.FORMAT_JPEG)]
        audio.save()
        return

    if suffix == ".flac":
        audio = FLAC(path)
        audio.clear_pictures()
        audio.add_picture(make_picture(data))
        audio.save()
        return

    if suffix == ".ogg":
        audio = OggVorbis(path)
        audio["metadata_block_picture"] = [
            base64.b64encode(make_picture(data).write()).decode("ascii")
        ]
        audio.save()
        return

    if suffix == ".opus":
        audio = OggOpus(path)
        audio["metadata_block_picture"] = [
            base64.b64encode(make_picture(data).write()).decode("ascii")
        ]
        audio.save()
        return

    if suffix == ".wav":
        audio = WAVE(path)
        if audio.tags is None:
            audio.add_tags()
        audio.tags.delall("APIC")
        audio.tags.add(APIC(
            encoding=3,
            mime="image/jpeg",
            type=3,
            desc="Cover",
            data=data,
        ))
        audio.save()
        return

    raise ValueError(f"Cover embedding is not supported for {suffix or 'this file type'}")


def embed_lyrics(path: Path, lyrics: str) -> None:
    if not lyrics.strip():
        return

    suffix = path.suffix.lower()

    if suffix in (".mp3", ".wav"):
        if suffix == ".mp3":
            try:
                tags = ID3(path)
            except ID3NoHeaderError:
                tags = ID3()
            save_id3 = lambda: tags.save(path, v2_version=3)
        else:
            audio = WAVE(path)
            if audio.tags is None:
                audio.add_tags()
            tags = audio.tags
            save_id3 = audio.save

        tags.delall("USLT")
        tags.add(USLT(encoding=3, lang="eng", desc="", text=lyrics))
        save_id3()
        return

    if suffix == ".m4a":
        audio = MP4(path)
        if audio.tags is None:
            audio.add_tags()
        audio.tags["\xa9lyr"] = [lyrics]
        audio.save()
        return

    if suffix == ".flac":
        audio = FLAC(path)
        audio["lyrics"] = [lyrics]
        audio.save()
        return

    if suffix == ".ogg":
        audio = OggVorbis(path)
        audio["lyrics"] = [lyrics]
        audio.save()
        return

    if suffix == ".opus":
        audio = OggOpus(path)
        audio["lyrics"] = [lyrics]
        audio.save()
        return

    raise ValueError(f"Lyrics embedding is not supported for {suffix or 'this file type'}")


def main() -> int:
    try:
        if len(sys.argv) == 4 and sys.argv[1] == "--lyrics":
            embed_lyrics(Path(sys.argv[2]), sys.argv[3])
        elif len(sys.argv) == 3:
            embed_cover(Path(sys.argv[1]), Path(sys.argv[2]))
        else:
            print(
                "Usage: audio-metadata.py MEDIA_FILE COVER_IMAGE | "
                "audio-metadata.py --lyrics MEDIA_FILE LYRICS_TEXT",
                file=sys.stderr,
            )
            return 2
    except Exception as exc:  # Report a useful error to the download job.
        print(f"ERROR: Could not update embedded audio metadata: {exc}", file=sys.stderr)
        return 1

    return 0


if __name__ == "__main__":
    raise SystemExit(main())
