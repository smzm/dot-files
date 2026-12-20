#!/usr/bin/env python3
"""Where the feed reader saves podcasts and transcripts.

The two folders are chosen in the reader's settings and kept in
$XDG_STATE_HOME/quickshell/save-folders.json. An empty value means default:

    podcasts     audio: the Downloads folder
                 offline copies: $XDG_DATA_HOME/quickshell/podcasts
    transcripts  text files: the Downloads folder
                 generated transcripts: $XDG_CACHE_HOME/quickshell/podcasts

In a chosen folder, offline copies go in .offline/ and generated transcripts
in .transcripts/. Nothing may be saved inside the shell's own source folder.
"""

import json
import os
import re
import shutil
from pathlib import Path

SHELL_DIR = Path(__file__).resolve().parents[3]
KINDS = ("podcasts", "transcripts")
HIDDEN = {"podcasts": ".offline", "transcripts": ".transcripts"}
# Only files the reader named itself (a URL hash) are ever moved.
OWN_FILE = re.compile(r"^[0-9a-f]{32}\.[a-z0-9]{2,5}$")


def _xdg(name, fallback):
    return Path(os.environ.get(name) or Path.home() / fallback)


def settings_path():
    return _xdg("XDG_STATE_HOME", ".local/state") / "quickshell" / "save-folders.json"


def load():
    try:
        data = json.loads(settings_path().read_text(encoding="utf-8"))
    except (OSError, ValueError):
        data = {}
    if not isinstance(data, dict):
        data = {}
    return {k: data.get(k) if isinstance(data.get(k), str) else "" for k in KINDS}


def chosen(kind):
    value = load()[kind]
    return Path(value) if value else None


def private_dir(kind, folder=None):
    """Where offline copies or generated transcripts live for `folder`."""
    if folder:
        return Path(folder) / HIDDEN[kind]
    if kind == "podcasts":
        return _xdg("XDG_DATA_HOME", ".local/share") / "quickshell" / "podcasts"
    return _xdg("XDG_CACHE_HOME", ".cache") / "quickshell" / "podcasts"


def offline_dir():
    """Where offline episodes (and their transcripts) are kept."""
    override = os.environ.get("QS_PODCAST_DIR")
    if override:
        return Path(override).expanduser()
    return private_dir("podcasts", chosen("podcasts"))


def keep_transcript(source):
    """Copy a finished transcript next to its offline episode, if there is one.

    Returns whether the offline episode now has a transcript.
    """
    source = Path(source)
    folder = offline_dir()
    if not any(p.suffix not in (".jsonl", ".part") for p in folder.glob(source.stem + ".*")):
        return False
    target = folder / source.name
    if source.is_file():
        part = target.with_name(target.name + f".{os.getpid()}.part")
        try:
            shutil.copy2(source, part)
            os.replace(part, target)
        except OSError:
            pass  # the cached transcript is still usable
        finally:
            if part.exists():
                part.unlink()
    return target.is_file()


def inside_shell(path):
    real = Path(os.path.realpath(path))
    return real == SHELL_DIR or SHELL_DIR in real.parents


def clean(text):
    """An absolute path from what was typed, or ValueError."""
    path = Path(os.path.expanduser(str(text or "").strip()))
    if not path.is_absolute():
        raise ValueError("Enter a full path, such as ~/Downloads")
    path = Path(os.path.normpath(path))
    if inside_shell(path):
        raise ValueError("Choose a folder outside the bar's source folder")
    return path


def set_folder(kind, text):
    """Choose a folder ("" for default), bringing the reader's own files along.

    Everything is copied first, the setting is saved, and only then are the old
    copies removed, so a failure part way leaves the old setup working.
    """
    settings = load()
    new = None
    if str(text or "").strip():
        new = clean(text)
        new.mkdir(parents=True, exist_ok=True)
        if not os.access(new, os.W_OK):
            raise ValueError("Cannot write to that folder")
    source = private_dir(kind, settings[kind])
    target = private_dir(kind, new)
    old_files = []
    if source.is_dir() and os.path.realpath(source) != os.path.realpath(target):
        for path in source.iterdir():
            if not (path.is_file() and OWN_FILE.match(path.name)):
                continue
            target.mkdir(parents=True, exist_ok=True)
            copy = target / path.name
            if not copy.exists():
                part = target / (path.name + ".part")
                try:
                    shutil.copy2(path, part)
                    os.replace(part, copy)
                finally:
                    if part.exists():
                        part.unlink()
            old_files.append(path)
    settings[kind] = str(new) if new else ""
    path = settings_path()
    path.parent.mkdir(parents=True, exist_ok=True)
    temp = path.with_name(path.name + ".tmp")
    temp.write_text(json.dumps(settings, ensure_ascii=False), encoding="utf-8")
    os.replace(temp, path)
    for old in old_files:
        try:
            old.unlink()
        except OSError:
            pass
    return settings


def browse(text):
    path = clean(text or "~")
    try:
        names = sorted((p.name for p in path.iterdir()
                        if p.is_dir() and not p.name.startswith(".")), key=str.lower)
    except FileNotFoundError:
        return {"path": str(path), "folders": [], "exists": False}
    return {"path": str(path), "folders": names, "exists": True}
