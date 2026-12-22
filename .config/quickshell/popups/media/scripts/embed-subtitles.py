#!/usr/bin/env python3
"""Attach downloaded subtitle files to a video as soft subtitle tracks.

usage: embed-subtitles.py <video file> <subtitle file>...

The sidecar files are named ``<video stem>.<language>.srt`` (or .vtt), the
same naming yt-dlp and the offline player use. The video is rewritten
atomically in place; video, audio, existing tags, chapters, thumbnails and
attachments are copied without re-encoding. Subtitles already embedded in the
old file are replaced by the selected sidecars.
"""

import json
import os
import re
import shutil
import stat
import subprocess
import sys
import tempfile
from pathlib import Path

ISO_NAMES = {
    "en": "English",
    "fa": "Persian",
    "ar": "Arabic",
    "es": "Spanish",
    "fr": "French",
    "de": "German",
    "pt": "Portuguese",
    "ru": "Russian",
    "tr": "Turkish",
    "zh": "Chinese",
    "ja": "Japanese",
    "ko": "Korean",
    "hi": "Hindi",
    "ur": "Urdu",
    "nl": "Dutch",
    "pl": "Polish",
    "sv": "Swedish",
    "uk": "Ukrainian",
    "he": "Hebrew",
    "id": "Indonesian",
    "vi": "Vietnamese",
    "th": "Thai",
    "el": "Greek",
    "cs": "Czech",
    "ro": "Romanian",
    "hu": "Hungarian",
    "fi": "Finnish",
    "da": "Danish",
    "no": "Norwegian",
    "bn": "Bengali",
    "ku": "Kurdish",
    "az": "Azerbaijani",
    "ps": "Pashto",
    "ta": "Tamil",
    "it": "Italian",
}
ALIASES = {"iw": "he", "in": "id", "ji": "yi", "jw": "jv"}


def load_iso_maps():
    by2 = {}
    by3 = {}
    path = Path("/usr/share/iso-codes/json/iso_639-2.json")
    try:
        entries = json.loads(path.read_text(encoding="utf-8")).get("639-2", [])
    except (OSError, ValueError):
        entries = []
    for entry in entries:
        if not isinstance(entry, dict):
            continue
        name = entry.get("name")
        alpha3 = entry.get("alpha_3")
        alpha2 = entry.get("alpha_2")
        if not alpha3:
            continue
        by3[alpha3.lower()] = (alpha3, name or alpha3)
        if alpha2:
            by2[alpha2.lower()] = (alpha3, name or alpha3)
    return by2, by3


BY2, BY3 = load_iso_maps()


def language_for_tag(tag):
    raw = str(tag or "").strip()
    if not raw:
        raw = "und"
    orig = bool(re.search(r"-orig$", raw, re.IGNORECASE))
    base = re.sub(r"-orig$", "", raw, flags=re.IGNORECASE)
    # Older automatic captions use codes like "en-en" (target-source).
    m = re.match(r"^([a-z]{2,3})-[a-z]{2,3}$", base)
    if m:
        base = m.group(1)
    parts = [p for p in base.split("-") if p]
    code = (parts[0] if parts else raw).lower()
    code = ALIASES.get(code, code)
    entry = BY2.get(code) or BY3.get(code)
    if entry:
        iso, name = entry
    else:
        iso = code if len(code) == 3 else ""
        name = ISO_NAMES.get(code, code.upper())
    if len(parts) > 1:
        name += " (" + " ".join(parts[1:]) + ")"
    if orig:
        name += " (Original)"
    return iso, name


def subtitle_language(video, subtitle):
    video_stem = str(Path(video).with_suffix(""))
    sub_stem = str(Path(subtitle).with_suffix(""))
    prefix = video_stem + "."
    if sub_stem.startswith(prefix):
        return sub_stem[len(prefix) :]
    return Path(subtitle).stem.rsplit(".", 1)[-1]


def main():
    if len(sys.argv) < 3:
        print("usage: embed-subtitles.py <video> <subtitle>...", file=sys.stderr)
        return 2

    video = Path(sys.argv[1])
    subtitles = [Path(p) for p in sys.argv[2:]]
    if not video.is_file():
        print(f"video not found: {video}", file=sys.stderr)
        return 1
    usable = [p for p in subtitles if p.is_file() and p.stat().st_size > 0]
    if not usable:
        return 0

    if not shutil.which("ffmpeg"):
        print("ffmpeg is not installed", file=sys.stderr)
        return 1

    suffix = video.suffix.lower()
    if suffix in (".mp4", ".m4v", ".mov"):
        subtitle_codec = "mov_text"
    elif suffix == ".webm":
        subtitle_codec = "webvtt"
    elif suffix in (".mkv", ".matroska"):
        subtitle_codec = "srt"
    else:
        subtitle_codec = "mov_text"

    cmd = ["ffmpeg", "-v", "error", "-nostdin", "-y", "-i", str(video)]
    for sub in usable:
        cmd += ["-i", str(sub)]
    # Keep video, audio, cover art (attached pictures), attachments, tags and
    # chapters. Do not copy any previous subtitle streams; the selected
    # sidecars replace them.
    cmd += ["-map", "0:v?", "-map", "0:a?", "-map", "0:t?"]
    for i in range(len(usable)):
        cmd += ["-map", f"{i + 1}:0"]
    cmd += ["-c", "copy", "-c:s", subtitle_codec]
    for i, sub in enumerate(usable):
        iso, title = language_for_tag(subtitle_language(video, sub))
        if iso:
            cmd += [f"-metadata:s:s:{i}", f"language={iso}"]
        cmd += [f"-metadata:s:s:{i}", f"title={title}"]
        cmd += ["-disposition:s:" + str(i), "default" if i == 0 else "0"]
    cmd += ["-map_metadata", "0", "-map_chapters", "0"]

    try:
        mode = stat.S_IMODE(video.stat().st_mode)
    except OSError:
        mode = 0o644

    handle, tmp_name = tempfile.mkstemp(
        prefix=f".{video.name}.embed-", suffix=suffix, dir=str(video.parent)
    )
    os.close(handle)
    tmp = Path(tmp_name)
    cmd.append(str(tmp))

    try:
        done = subprocess.run(cmd, capture_output=True, text=True)
        if done.returncode != 0 or tmp.stat().st_size == 0:
            detail = (done.stderr or "ffmpeg failed").strip().splitlines()
            print(detail[-1] if detail else "ffmpeg failed", file=sys.stderr)
            return 1
        try:
            os.chmod(tmp, mode)
        except OSError:
            pass
        os.replace(tmp, video)
        return 0
    finally:
        try:
            if tmp.exists():
                tmp.unlink()
        except OSError:
            pass


if __name__ == "__main__":
    raise SystemExit(main())
