#!/usr/bin/env python3
"""Embed playlist tags, cover art and lyrics directly in media containers.

Playlist tags use a namespaced custom metadata field. No persistent sidecar
files are created. A temporary file is used only while remuxing containers
that Mutagen cannot edit in place, then atomically replaces the media file.
"""

from __future__ import annotations

import base64
import json
import os
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path
from typing import Iterable

from mutagen.flac import FLAC, Picture
from mutagen.id3 import APIC, ID3, ID3NoHeaderError, TXXX, USLT
from mutagen.mp4 import MP4, MP4FreeForm, MP4Cover
from mutagen.oggopus import OggOpus
from mutagen.oggvorbis import OggVorbis
from mutagen.wave import WAVE

TAG_NAME = "QUICKSHELL_PLAYLISTS"
MP4_TAG_NAME = "----:com.apple.iTunes:QUICKSHELL_PLAYLISTS"
VIDEO_SUFFIXES = {".mkv", ".webm", ".avi"}
MP4_SUFFIXES = {".m4a", ".mp4", ".mov"}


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


def normalize_playlist_tags(raw: object) -> list[str]:
    if isinstance(raw, str):
        try:
            raw = json.loads(raw)
        except json.JSONDecodeError:
            raw = [raw]
    if not isinstance(raw, (list, tuple)):
        return []
    result: list[str] = []
    seen: set[str] = set()
    for value in raw:
        name = " ".join(str(value or "").split()).strip()[:32]
        key = name.casefold()
        if name and key not in seen:
            seen.add(key)
            result.append(name)
    return result


def _payload(tags: Iterable[str]) -> str:
    return json.dumps(list(tags), ensure_ascii=False, separators=(",", ":"))


def _read_id3_tags(path: Path) -> list[str]:
    try:
        if path.suffix.lower() == ".wav":
            audio = WAVE(path)
            tags = audio.tags
            if tags is None:
                return []
        else:
            tags = ID3(path)
    except (ID3NoHeaderError, OSError):
        return []
    for frame in tags.getall("TXXX"):
        if str(frame.desc).casefold() == TAG_NAME.casefold():
            values = frame.text
            return normalize_playlist_tags(str(values[0]) if values else "[]")
    return []


def _read_mp4_tags(path: Path) -> list[str]:
    try:
        audio = MP4(path)
    except Exception:
        return []
    if not audio.tags:
        return []
    values = audio.tags.get(MP4_TAG_NAME, [])
    if not values:
        return []
    raw = values[0]
    try:
        text = bytes(raw).decode("utf-8")
    except Exception:
        text = str(raw)
    return normalize_playlist_tags(text)


def _read_vorbis_tags(path: Path) -> list[str]:
    suffix = path.suffix.lower()
    try:
        audio = FLAC(path) if suffix == ".flac" else (
            OggOpus(path) if suffix == ".opus" else OggVorbis(path)
        )
    except Exception:
        return []
    if not audio.tags:
        return []
    for key, values in audio.tags.items():
        if str(key).casefold() == TAG_NAME.casefold():
            value = values[0] if isinstance(values, (list, tuple)) and values else values
            return normalize_playlist_tags(value)
    return []


def _read_ffprobe_metadata(path: Path) -> dict[str, str]:
    ffprobe = shutil.which("ffprobe")
    if not ffprobe:
        return {}
    try:
        raw = subprocess.check_output(
            [ffprobe, "-v", "error", "-show_entries", "format_tags",
             "-of", "json", str(path)],
            stderr=subprocess.DEVNULL,
            timeout=15,
        )
        data = json.loads(raw.decode("utf-8", "replace"))
        tags = (data.get("format") or {}).get("tags") or {}
        return {str(key).casefold(): str(value) for key, value in tags.items()}
    except Exception:
        return {}


def _read_ffprobe_tags(path: Path) -> list[str]:
    metadata = _read_ffprobe_metadata(path)
    value = metadata.get(TAG_NAME.casefold(), "")
    if value:
        return normalize_playlist_tags(value)

    # AVI supports a small, fixed RIFF INFO set rather than arbitrary tag
    # names. Keep a namespaced JSON line inside its standard comment field.
    comment = metadata.get("comment", "")
    prefix = TAG_NAME + "="
    for line in comment.splitlines():
        if line.startswith(prefix):
            return normalize_playlist_tags(line[len(prefix):])
    return []


def read_playlist_tags(path: Path) -> list[str]:
    suffix = path.suffix.lower()
    if suffix in (".mp3", ".wav", ".aac"):
        tags = _read_id3_tags(path)
        if tags:
            return tags
    elif suffix in MP4_SUFFIXES:
        tags = _read_mp4_tags(path)
        if tags:
            return tags
    elif suffix in (".flac", ".ogg", ".opus"):
        tags = _read_vorbis_tags(path)
        if tags:
            return tags
    return _read_ffprobe_tags(path) if suffix in VIDEO_SUFFIXES or suffix in MP4_SUFFIXES else []


def _write_id3_tags(path: Path, tags: list[str], version: int = 3) -> None:
    try:
        id3 = ID3(path)
    except ID3NoHeaderError:
        id3 = ID3()
    for frame in id3.getall("TXXX"):
        if str(frame.desc).casefold() == TAG_NAME.casefold():
            id3.delall(frame.HashKey)
    if tags:
        id3.add(TXXX(encoding=3, desc=TAG_NAME, text=_payload(tags)))
    id3.save(path, v2_version=version)


def _write_mp4_tags(path: Path, tags: list[str]) -> None:
    audio = MP4(path)
    if audio.tags is None:
        audio.add_tags()
    if tags:
        audio.tags[MP4_TAG_NAME] = [MP4FreeForm(
            _payload(tags).encode("utf-8"), dataformat=MP4FreeForm.FORMAT_TEXT
        )]
    else:
        audio.tags.pop(MP4_TAG_NAME, None)
    audio.save()


def _write_vorbis_tags(path: Path, tags: list[str]) -> None:
    suffix = path.suffix.lower()
    audio = FLAC(path) if suffix == ".flac" else (
        OggOpus(path) if suffix == ".opus" else OggVorbis(path)
    )
    if tags:
        audio[TAG_NAME] = [_payload(tags)]
    else:
        audio.pop(TAG_NAME, None)
    audio.save()


def _write_video_tags(path: Path, tags: list[str]) -> None:
    ffmpeg = shutil.which("ffmpeg")
    if not ffmpeg:
        raise RuntimeError("ffmpeg is required to embed playlist tags in this video container")
    payload = _payload(tags)
    metadata_key = TAG_NAME
    metadata_value = payload
    if path.suffix.lower() == ".avi":
        # AVI's RIFF INFO metadata cannot retain arbitrary keys. Preserve the
        # existing comment and add/remove one namespaced line in that field.
        existing = _read_ffprobe_metadata(path).get("comment", "")
        prefix = TAG_NAME + "="
        lines = [line for line in existing.splitlines() if not line.startswith(prefix)]
        if tags:
            lines.append(prefix + payload)
        metadata_key = "comment"
        metadata_value = "\n".join(lines)

    fd, temp_name = tempfile.mkstemp(
        prefix=f".{path.stem}.qs-tags-", suffix=path.suffix, dir=str(path.parent)
    )
    os.close(fd)
    temp_path = Path(temp_name)
    try:
        command = [
            ffmpeg, "-hide_banner", "-loglevel", "error", "-nostdin", "-y",
            "-i", str(path), "-map", "0", "-c", "copy", "-map_metadata", "0",
            "-metadata", f"{metadata_key}={metadata_value}", str(temp_path),
        ]
        result = subprocess.run(command, capture_output=True, text=True, timeout=300)
        if result.returncode != 0:
            details = (result.stderr or "").strip().splitlines()
            raise RuntimeError(details[-1] if details else "ffmpeg could not update this container")

        # Preserve the source file's permissions, timestamps and supported
        # extended attributes when the remuxed container replaces it.
        shutil.copystat(path, temp_path, follow_symlinks=True)
        # Verify the metadata reached the remuxed file before replacing the original.
        embedded = _read_ffprobe_tags(temp_path)
        if embedded != tags:
            raise RuntimeError("the video container did not retain the playlist metadata")
        os.replace(temp_path, path)
    finally:
        try:
            temp_path.unlink(missing_ok=True)
        except Exception:
            pass


def write_playlist_tags(path: Path, raw_tags: object) -> None:
    if not path.is_file():
        raise FileNotFoundError(f"Media file does not exist: {path}")
    tags = normalize_playlist_tags(raw_tags)
    suffix = path.suffix.lower()
    original_stat = path.stat()

    try:
        if suffix in (".mp3", ".wav", ".aac"):
            if suffix == ".wav":
                audio = WAVE(path)
                if audio.tags is None:
                    audio.add_tags()
                id3 = audio.tags
                for frame in id3.getall("TXXX"):
                    if str(frame.desc).casefold() == TAG_NAME.casefold():
                        id3.delall(frame.HashKey)
                if tags:
                    id3.add(TXXX(encoding=3, desc=TAG_NAME, text=_payload(tags)))
                audio.save()
            else:
                _write_id3_tags(path, tags)
            return

        if suffix in MP4_SUFFIXES:
            _write_mp4_tags(path, tags)
            return

        if suffix in (".flac", ".ogg", ".opus"):
            _write_vorbis_tags(path, tags)
            return

        if suffix in VIDEO_SUFFIXES:
            _write_video_tags(path, tags)
            return

        raise ValueError(f"Embedded playlist tags are not supported for {suffix or 'this file type'}")
    finally:
        # Playlist assignments are organizational metadata, not a new media
        # revision. Preserve timestamps so date-based library sorting does not
        # unexpectedly move a song when its playlist membership changes.
        if path.exists():
            try:
                os.utime(path, ns=(original_stat.st_atime_ns, original_stat.st_mtime_ns))
            except OSError:
                pass


def scan_playlist_tags(paths_json: str) -> None:
    paths = json.loads(paths_json)
    result: dict[str, list[str]] = {}
    if isinstance(paths, list):
        for raw_path in paths:
            path = Path(str(raw_path))
            if not path.is_file():
                continue
            tags = read_playlist_tags(path)
            if tags:
                result[str(path)] = tags
    print(json.dumps(result, ensure_ascii=False, separators=(",", ":")))


def main() -> int:
    try:
        if len(sys.argv) == 4 and sys.argv[1] == "--lyrics":
            embed_lyrics(Path(sys.argv[2]), sys.argv[3])
        elif len(sys.argv) == 4 and sys.argv[1] == "--tags":
            write_playlist_tags(Path(sys.argv[2]), json.loads(sys.argv[3]))
        elif len(sys.argv) == 3 and sys.argv[1] == "--scan-tags":
            scan_playlist_tags(sys.argv[2])
        elif len(sys.argv) == 3:
            embed_cover(Path(sys.argv[1]), Path(sys.argv[2]))
        else:
            print(
                "Usage: audio-metadata.py MEDIA_FILE COVER_IMAGE | "
                "audio-metadata.py --lyrics MEDIA_FILE LYRICS_TEXT | "
                "audio-metadata.py --tags MEDIA_FILE JSON_TAG_ARRAY | "
                "audio-metadata.py --scan-tags JSON_PATH_ARRAY",
                file=sys.stderr,
            )
            return 2
    except Exception as exc:  # Report a useful error to the download job.
        print(f"ERROR: Could not update embedded media metadata: {exc}", file=sys.stderr)
        return 1

    return 0


if __name__ == "__main__":
    raise SystemExit(main())
