#!/usr/bin/env python3
"""Save a podcast episode's audio or its finished transcript.

    podcast-download.py audio --url AUDIO_URL --title TITLE [--type audio/mpeg]
    podcast-download.py transcript --url AUDIO_URL --title TITLE

Files are written atomically into the folder chosen in the reader's settings,
by default the user's download folder (--dir / $QS_DOWNLOAD_DIR override it).
The transcript is taken from the JSONL file written by podcast-asr.py for the
same audio URL. `folders`, `set-folder` and `browse` manage the settings.

Progress is printed as JSON lines so the feed reader can show it:
    {"type":"status","message":"..."}
    {"type":"progress","done":123,"total":456}
    {"type":"done","kind":"audio","path":"/home/.../Title.mp3"}
    {"type":"error","message":"..."}
"""

import argparse
import hashlib
import json
import os
import re
import sys
import urllib.error
import urllib.parse
import urllib.request
from pathlib import Path

# Never write __pycache__ into the shell's source folder.
sys.dont_write_bytecode = True
sys.path.insert(0, str(Path(__file__).resolve().parent))
import storage  # noqa: E402

CACHE_VERSION = 1
AUDIO_EXTS = {
    ".aac",
    ".flac",
    ".m4a",
    ".mp3",
    ".mp4",
    ".oga",
    ".ogg",
    ".opus",
    ".wav",
    ".webm",
}
MIME_EXTS = {
    "audio/aac": ".aac",
    "audio/flac": ".flac",
    "audio/mp3": ".mp3",
    "audio/mp4": ".m4a",
    "audio/mpeg": ".mp3",
    "audio/ogg": ".ogg",
    "audio/opus": ".opus",
    "audio/wav": ".wav",
    "audio/webm": ".webm",
    "audio/x-m4a": ".m4a",
    "audio/x-wav": ".wav",
    "video/mp4": ".mp4",
}


class SaveError(Exception):
    pass


def emit(payload):
    print(json.dumps(payload, ensure_ascii=False), flush=True)


def cache_path(audio_url):
    digest = hashlib.sha256(audio_url.encode("utf-8")).hexdigest()[:32]
    folder = storage.private_dir("transcripts", storage.chosen("transcripts"))
    return folder / (digest + ".jsonl")


def download_dir():
    override = os.environ.get("QS_DOWNLOAD_DIR")
    if override:
        return Path(override).expanduser()
    config_home = os.environ.get("XDG_CONFIG_HOME") or str(Path.home() / ".config")
    user_dirs = Path(config_home) / "user-dirs.dirs"
    try:
        for line in user_dirs.read_text(encoding="utf-8").splitlines():
            match = re.match(r'^\s*XDG_DOWNLOAD_DIR\s*=\s*"(.*)"\s*$', line)
            if not match:
                continue
            value = match.group(1).replace("$HOME", str(Path.home()))
            if value and value != str(Path.home()):
                return Path(value).expanduser()
    except OSError:
        pass
    return Path.home() / "Downloads"


def safe_name(title, fallback):
    text = " ".join(str(title or "").split())
    text = re.sub(r'[\x00-\x1f\x7f/\\:*?"<>|]+', " ", text)
    text = " ".join(text.split()).strip(" .")
    if not text:
        text = fallback
    return text[:120].rstrip(" .") or fallback


def unique_path(directory, stem, suffix):
    candidate = directory / (stem + suffix)
    number = 2
    while candidate.exists():
        candidate = directory / f"{stem} ({number}){suffix}"
        number += 1
    return candidate


def safe_unlink(path):
    try:
        if path is not None:
            path.unlink()
    except OSError:
        pass


def audio_extension(url, content_type, audio_type):
    for kind in (audio_type, content_type):
        name = (kind or "").split(";", 1)[0].strip().lower()
        if name in MIME_EXTS:
            return MIME_EXTS[name]
    suffix = Path(urllib.parse.urlsplit(url).path).suffix.lower()
    if suffix in AUDIO_EXTS:
        return suffix
    return ".mp3"


def http_error_detail(error):
    try:
        body = error.read(300).decode("utf-8", "replace").strip()
    except (OSError, ValueError):
        body = ""
    finally:
        try:
            error.close()
        except OSError:
            pass
    return str(error) + (": " + body if body else "")


def offline_files(url):
    digest = cache_path(url).stem
    return [p for p in storage.offline_dir().glob(digest + ".*") if p.suffix in AUDIO_EXTS]


def download_audio(url, title, audio_type, directory, kind="audio"):
    emit({"type": "status", "message": "Downloading podcast audio…"})
    request = urllib.request.Request(
        url,
        headers={
            "User-Agent": "Mozilla/5.0 (compatible; quickshell-feeds/1.0)",
            "Accept": "*/*",
        },
    )
    try:
        response = urllib.request.urlopen(request, timeout=120)
    except urllib.error.HTTPError as error:
        raise SaveError("Could not download the podcast: " + http_error_detail(error))
    except (urllib.error.URLError, OSError, ValueError) as error:
        raise SaveError("Could not download the podcast: " + str(error))
    temp = None
    try:
        with response:
            headers = response.headers
            content_type = headers.get("Content-Type", "") if headers else ""
            try:
                total = int(headers.get("Content-Length", "0") or 0) if headers else 0
            except ValueError:
                total = 0
            extension = audio_extension(url, content_type, audio_type)
            destination = unique_path(directory, safe_name(title, "podcast"), extension)
            temp = destination.with_name(destination.name + f".{os.getpid()}.part")
            done = 0
            last_percent = -5
            try:
                with open(temp, "wb") as out:
                    while True:
                        chunk = response.read(256 * 1024)
                        if not chunk:
                            break
                        out.write(chunk)
                        done += len(chunk)
                        if total > 0:
                            percent = int(done * 100 / total)
                            if percent >= last_percent + 5:
                                last_percent = percent
                                emit(
                                    {
                                        "type": "progress",
                                        "done": done,
                                        "total": total,
                                    }
                                )
                    out.flush()
                if done == 0:
                    raise SaveError("The podcast download was empty")
                os.replace(temp, destination)
                temp = None
            except OSError as error:
                raise SaveError("Could not save the podcast: " + str(error))
    except SaveError:
        safe_unlink(temp)
        raise
    except Exception:
        safe_unlink(temp)
        raise
    emit(
        {
            "type": "done",
            "kind": kind,
            "url": url,
            "path": str(destination),
            "bytes": done,
        }
    )


def read_cached_segments(url):
    path = cache_path(url)
    if not path.is_file():
        path = storage.offline_dir() / path.name
    try:
        lines = path.read_text(encoding="utf-8").splitlines()
    except OSError:
        raise SaveError("The transcript has not been generated yet")
    if not lines:
        raise SaveError("The transcript is not ready yet")
    try:
        meta = json.loads(lines[0])
    except ValueError:
        raise SaveError("The saved transcript is damaged")
    if (
        not isinstance(meta, dict)
        or meta.get("type") != "meta"
        or meta.get("version") != CACHE_VERSION
        or meta.get("url") != url
    ):
        raise SaveError("The saved transcript is damaged")
    segments = []
    done = False
    for line in lines[1:]:
        if not line.strip():
            continue
        try:
            entry = json.loads(line)
        except ValueError:
            raise SaveError("The saved transcript is damaged")
        if not isinstance(entry, dict):
            raise SaveError("The saved transcript is damaged")
        if entry.get("type") == "segment":
            text = " ".join(str(entry.get("text", "")).split())
            if text:
                try:
                    start = max(0.0, float(entry.get("start", 0.0) or 0.0))
                except (TypeError, ValueError):
                    start = 0.0
                segments.append({"start": start, "text": text})
        elif entry.get("type") == "done":
            done = True
            break
        else:
            raise SaveError("The saved transcript is damaged")
    if not done:
        raise SaveError("The transcript is not ready yet")
    return segments


def clock(seconds):
    total = max(0, int(seconds or 0))
    hours = total // 3600
    minutes = (total % 3600) // 60
    secs = total % 60
    if hours > 0:
        return f"{hours}:{minutes:02d}:{secs:02d}"
    return f"{minutes}:{secs:02d}"


def download_transcript(url, title, directory):
    emit({"type": "status", "message": "Preparing the transcript file…"})
    segments = read_cached_segments(url)
    if not segments:
        raise SaveError("There is no transcript text to save")
    heading = " ".join(str(title or "").split()) or "Podcast transcript"
    lines = [heading, ""]
    for segment in segments:
        lines.append(f"[{clock(segment['start'])}] {segment['text']}")
    content = "\n".join(lines).rstrip() + "\n"
    destination = unique_path(directory, safe_name(title, "transcript"), ".txt")
    temp = destination.with_name(destination.name + f".{os.getpid()}.part")
    try:
        with open(temp, "w", encoding="utf-8") as out:
            out.write(content)
            out.flush()
        os.replace(temp, destination)
    except OSError as error:
        safe_unlink(temp)
        raise SaveError("Could not save the transcript: " + str(error))
    emit(
        {
            "type": "done",
            "kind": "transcript",
            "path": str(destination),
            "segments": len(segments),
        }
    )


def build_parser():
    parser = argparse.ArgumentParser(description="Save a podcast or its transcript")
    commands = parser.add_subparsers(dest="kind", required=True)
    audio = commands.add_parser("audio")
    audio.add_argument("--url", required=True)
    audio.add_argument("--title", default="")
    audio.add_argument("--type", dest="audio_type", default="")
    audio.add_argument("--dir", dest="directory", default="")
    transcript = commands.add_parser("transcript")
    transcript.add_argument("--url", required=True)
    transcript.add_argument("--title", default="")
    transcript.add_argument("--dir", dest="directory", default="")
    for name in ("save", "remove", "find"):
        command = commands.add_parser(name)
        command.add_argument("--url", required=True)
        command.add_argument("--type", dest="audio_type", default="")
    commands.add_parser("folders")
    command = commands.add_parser("set-folder")
    command.add_argument("--what", choices=storage.KINDS, required=True)
    command.add_argument("--path", default="")
    command = commands.add_parser("browse")
    command.add_argument("--path", default="")
    return parser


def main(argv=None):
    args = build_parser().parse_args(argv)
    try:
        if args.kind in ("folders", "set-folder", "browse"):
            try:
                if args.kind == "browse":
                    emit({"type": "browse", **storage.browse(args.path)})
                elif args.kind == "set-folder":
                    emit({"type": "folders", "changed": True,
                          **storage.set_folder(args.what, args.path)})
                else:
                    emit({"type": "folders", **storage.load()})
            except ValueError as error:
                raise SaveError(str(error))
            return 0
        if args.kind in ("save", "remove", "find"):
            found = offline_files(args.url)
            cached = cache_path(args.url)
            if args.kind == "find":
                path = str(found[0]) if found else ""
                emit({"type": "offline", "url": args.url, "path": path,
                      "transcript": storage.keep_transcript(cached)})
            elif args.kind == "remove":
                safe_unlink(storage.offline_dir() / cached.name)
                for path in found:
                    path.unlink()
                emit({"type": "done", "kind": "removed", "url": args.url})
            elif found:
                storage.keep_transcript(cached)
                emit({"type": "done", "kind": "offline", "url": args.url, "path": str(found[0])})
            else:
                folder = storage.offline_dir()
                folder.mkdir(parents=True, exist_ok=True)
                download_audio(args.url, cached.stem, args.audio_type, folder, "offline")
                storage.keep_transcript(cached)
            return 0
        saved = storage.chosen("podcasts" if args.kind == "audio" else "transcripts")
        if args.directory:
            directory = Path(args.directory).expanduser()
        elif os.environ.get("QS_DOWNLOAD_DIR") or not saved:
            directory = download_dir()
        else:
            directory = saved
        if storage.inside_shell(directory):
            raise SaveError("Choose a folder outside the bar's source folder")
        directory.mkdir(parents=True, exist_ok=True)
        if args.kind == "audio":
            if not args.url:
                raise SaveError("This episode has no audio address")
            download_audio(args.url, args.title, args.audio_type, directory)
        else:
            if not args.url:
                raise SaveError("This episode has no audio address")
            download_transcript(args.url, args.title, directory)
    except SaveError as error:
        emit({"type": "error", "message": str(error)})
        return 1
    except OSError as error:
        emit({"type": "error", "message": str(error)})
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
