#!/usr/bin/env python3
"""Full backup and restore of the whole bar: its settings and all its data.

One backup is one JSON file. It holds every file the shell keeps, so a brand
new install of the bar can be brought back to exactly the state it was in:

    shell-state   bar-layout.json (bar look, modules), dock.json (pinned apps,
                  dock look), tray.json, media-downloads.json ...
    shell-files   notes.json (the notepad), cities.json (world clock, weather
                  city, calendar options)
    app-state     reminders, feeds, network usage, VPN profiles (and their
                  secrets), network on/off state ...
    monitor       saved monitor layouts
    scheduler     the Scheduler's state.json: projects, tasks, the schedule

Folder paths are never stored in the file, only names, so a backup made on one
install restores onto another even if the shell lives in a different folder.
The Scheduler is restored into whichever data folder it uses on this machine.

    bar-backup.py backup  --state-dir D --shell-dir D [--dir BACKUP_DIR]
    bar-backup.py list    [--dir BACKUP_DIR]
    bar-backup.py restore FILE --state-dir D --shell-dir D [--dir BACKUP_DIR]
    bar-backup.py default-dir

Every command prints one JSON object: {"ok": true, ...} or
{"ok": false, "error": "..."}. A restore first saves what is on this machine
as pre-restore-<time>.json in the backup folder, so it can be undone.

The file can contain VPN secrets, so it is written readable by you only.
"""

import argparse
import base64
import importlib.util
import json
import os
import re
import socket
import sys
import tempfile
import time
from datetime import datetime
from pathlib import Path

FORMAT = "quickshell-bar-backup"
VERSION = 1
MAX_FILE = 64 * 1024 * 1024
MAX_BACKUP = 256 * 1024 * 1024
GROUPS = ("shell-state", "shell-files", "app-state", "monitor", "scheduler")
NAME_RE = re.compile(r"^[A-Za-z0-9][A-Za-z0-9._-]*\.json$")
SKIP_SUFFIXES = (".lock", ".tmp", ".bad")


def emit(payload):
    print(json.dumps(payload))
    return 0


def fail(message):
    print(json.dumps({"ok": False, "error": str(message)}))
    return 1


# ------------------------------------------------------------------ places

def xdg(var, fallback):
    return Path(os.environ.get(var) or (Path.home() / fallback))


def default_backup_dir():
    docs = Path.home() / "Documents"
    base = docs if docs.is_dir() else Path.home()
    return base / "Quickshell-Backups"


def scheduler_module():
    """The Scheduler popup's helper, for its data-folder logic."""
    path = Path(__file__).resolve().parents[2] / "popups" / "scheduler" / "scripts" / "scheduler-ctl.py"
    try:
        spec = importlib.util.spec_from_file_location("scheduler_ctl", path)
        module = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(module)
        return module
    except Exception:
        return None


def scheduler_dir():
    module = scheduler_module()
    if module is not None:
        try:
            return Path(module.data_dir())
        except Exception:
            pass
    override = os.environ.get("SCHEDULER_DATA_DIR")
    if override:
        return Path(override) / "data"
    return xdg("XDG_CONFIG_HOME", ".config") / "Scheduler" / "data"


def locations(state_dir, shell_dir):
    """group -> (folder, names or None for every top-level *.json)."""
    state_home = xdg("XDG_STATE_HOME", ".local/state")
    return {
        "shell-state": (Path(state_dir), None),
        "shell-files": (Path(shell_dir), ["notes.json", "cities.json"]),
        "app-state": (state_home / "quickshell", None),
        "monitor": (state_home / "quickshell-monitor", ["state.json"]),
        "scheduler": (scheduler_dir(), ["state.json"]),
    }


# ------------------------------------------------------------------- files

def stamp():
    return datetime.now().strftime("%Y%m%d-%H%M%S")


def write_atomic(path, data, mode=None):
    path = Path(path)
    path.parent.mkdir(parents=True, exist_ok=True)
    fd, tmp = tempfile.mkstemp(prefix="." + path.name + ".", suffix=".tmp", dir=str(path.parent))
    try:
        with os.fdopen(fd, "wb") as handle:
            handle.write(data)
            handle.flush()
            os.fsync(handle.fileno())
        if mode is not None:
            os.chmod(tmp, mode)
        os.replace(tmp, path)
    except BaseException:
        try:
            os.unlink(tmp)
        except OSError:
            pass
        raise


def candidates(folder, names):
    if not folder.is_dir():
        return []
    if names is None:
        found = [p for p in folder.iterdir() if p.is_file()]
    else:
        found = [folder / n for n in names if (folder / n).is_file()]
    out = []
    for path in sorted(found, key=lambda p: p.name):
        if path.name.startswith(".") or path.name.endswith(SKIP_SUFFIXES):
            continue
        if not NAME_RE.match(path.name):
            continue
        out.append(path)
    return out


def encode(raw):
    try:
        return "utf8", raw.decode("utf-8")
    except UnicodeDecodeError:
        return "base64", base64.b64encode(raw).decode("ascii")


def decode(entry):
    data = entry.get("data")
    if not isinstance(data, str):
        raise ValueError("A file in the backup has no content")
    if entry.get("encoding") == "base64":
        return base64.b64decode(data.encode("ascii"), validate=True)
    return data.encode("utf-8")


def summarize(entries):
    summary = {"files": len(entries), "bytes": sum(int(e.get("size") or 0) for e in entries)}
    for entry in entries:
        try:
            if entry["group"] == "scheduler" and entry["name"] == "state.json":
                record = json.loads(decode(entry))
                state = record.get("state") if isinstance(record, dict) else None
                module = scheduler_module()
                if isinstance(state, dict) and module is not None:
                    summary.update(module.summarize(state))
            elif entry["group"] == "shell-state" and entry["name"] == "dock.json":
                pinned = json.loads(decode(entry)).get("pinned")
                if isinstance(pinned, list):
                    summary["pinned"] = len(pinned)
        except Exception:
            continue
    return summary


# ---------------------------------------------------------------- commands

def backup_dir_from(args):
    return Path(args.dir).expanduser() if args.dir else default_backup_dir()


def collect(state_dir, shell_dir):
    entries = []
    total = 0
    for group, (folder, names) in locations(state_dir, shell_dir).items():
        for path in candidates(folder, names):
            try:
                size = path.stat().st_size
                if size > MAX_FILE:
                    continue
                raw = path.read_bytes()
                mode = path.stat().st_mode & 0o777
            except OSError:
                continue
            total += len(raw)
            if total > MAX_BACKUP:
                raise ValueError("The data is too large to back up")
            encoding, data = encode(raw)
            entries.append({"group": group, "name": path.name, "mode": mode,
                            "size": len(raw), "encoding": encoding, "data": data})
    return entries


def write_backup(entries, directory, stem):
    directory.mkdir(parents=True, exist_ok=True)
    record = {
        "format": FORMAT,
        "version": VERSION,
        "createdAtMs": int(time.time() * 1000),
        "host": socket.gethostname(),
        "summary": summarize(entries),
        "files": entries,
    }
    target = directory / (stem + ".json")
    n = 1
    while target.exists():
        n += 1
        target = directory / ("%s-%d.json" % (stem, n))
    write_atomic(target, json.dumps(record, ensure_ascii=False).encode("utf-8"), 0o600)
    return target, record["summary"]


def cmd_backup(args):
    entries = collect(args.state_dir, args.shell_dir)
    if not entries:
        return fail("Nothing to back up yet")
    target, summary = write_backup(entries, backup_dir_from(args), "bar-backup-" + stamp())
    return emit({"ok": True, "path": str(target), "dir": str(target.parent), "summary": summary})


def read_backup(path):
    path = Path(path).expanduser()
    if not path.is_file():
        raise ValueError("That file does not exist")
    if path.stat().st_size > MAX_BACKUP * 2:
        raise ValueError("File is too large to be a bar backup")
    try:
        record = json.loads(path.read_text(encoding="utf-8"))
    except (OSError, ValueError):
        raise ValueError("File is not a bar backup")
    if not isinstance(record, dict) or record.get("format") != FORMAT:
        raise ValueError("File is not a bar backup")
    if int(record.get("version") or 0) > VERSION:
        raise ValueError("This backup was made by a newer version of the bar")
    files = record.get("files")
    if not isinstance(files, list):
        raise ValueError("File is not a bar backup")
    clean = []
    for entry in files:
        if not isinstance(entry, dict):
            continue
        group, name = entry.get("group"), entry.get("name")
        if group not in GROUPS or not isinstance(name, str) or not NAME_RE.match(name):
            continue
        if group == "scheduler" and name != "state.json":
            continue
        decode(entry)  # reject damaged content before anything is written
        clean.append(entry)
    if not clean:
        raise ValueError("The backup has no files in it")
    record["files"] = clean
    return record


def cmd_list(args):
    directory = backup_dir_from(args)
    found = []
    if directory.is_dir():
        for path in directory.glob("*.json"):
            try:
                record = read_backup(path)
            except (ValueError, OSError):
                continue
            found.append({
                "path": str(path),
                "name": path.name,
                "createdAtMs": int(record.get("createdAtMs") or path.stat().st_mtime * 1000),
                "auto": path.name.startswith("pre-restore-"),
                "summary": record.get("summary") or {},
            })
    found.sort(key=lambda b: b["createdAtMs"], reverse=True)
    return emit({"ok": True, "dir": str(directory), "backups": found[:30]})


def cmd_restore(args):
    record = read_backup(args.file)
    places = locations(args.state_dir, args.shell_dir)

    # What is here now is kept first, so a mistaken restore can be undone.
    safety = None
    current = collect(args.state_dir, args.shell_dir)
    if current:
        safety = str(write_backup(current, backup_dir_from(args), "pre-restore-" + stamp())[0])

    restored = 0
    for entry in record["files"]:
        folder, _names = places[entry["group"]]
        target = folder / entry["name"]
        raw = decode(entry)
        mode = int(entry.get("mode") or 0o600) & 0o666 & ~0o022
        if entry["group"] == "scheduler":
            raw = bump_scheduler(raw, target)
        write_atomic(target, raw, mode or 0o600)
        restored += 1

    return emit({"ok": True, "restored": restored, "safetyBackup": safety,
                 "summary": record.get("summary") or {}})


def bump_scheduler(raw, target):
    """Make the restored Scheduler data newer than what it replaces, so the
    Scheduler app and the shell both pick it up as the latest."""
    try:
        record = json.loads(raw)
        if not isinstance(record, dict):
            return raw
        floor = 0
        try:
            floor = int(json.loads(target.read_text()).get("savedAt") or 0) + 1
        except (OSError, ValueError, AttributeError):
            pass
        record["savedAt"] = max(int(time.time() * 1000), floor)
        return json.dumps(record, ensure_ascii=False, separators=(",", ":")).encode("utf-8")
    except ValueError:
        return raw


def cmd_default_dir(_args):
    return emit({"ok": True, "dir": str(default_backup_dir())})


def parser():
    top = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    sub = top.add_subparsers(dest="command", required=True)

    for name in ("backup", "restore"):
        p = sub.add_parser(name)
        if name == "restore":
            p.add_argument("file")
        p.add_argument("--state-dir", required=True)
        p.add_argument("--shell-dir", required=True)
        p.add_argument("--dir", default="")
    p = sub.add_parser("list")
    p.add_argument("--dir", default="")
    sub.add_parser("default-dir")
    return top


COMMANDS = {"backup": cmd_backup, "list": cmd_list, "restore": cmd_restore,
            "default-dir": cmd_default_dir}


def main(argv):
    args = parser().parse_args(argv)
    try:
        return COMMANDS[args.command](args)
    except (ValueError, OSError) as error:
        return fail(error)
    except Exception as error:  # never leave the shell without an answer
        return fail("Unexpected error: %s" % error)


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
