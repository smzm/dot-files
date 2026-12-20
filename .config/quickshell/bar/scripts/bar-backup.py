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
                          [--sections bar,notes,...,passwords]
    bar-backup.py list    [--dir BACKUP_DIR]
    bar-backup.py restore FILE --state-dir D --shell-dir D [--dir BACKUP_DIR]
                          [--sections bar,notes,...,passwords]
    bar-backup.py default-dir

Sections let a backup hold only part of the bar. The password manager section
is optional and adds a zip of the pass store and its GPG keys. When the
password manager is included, the master password is read from stdin as JSON:
{"passphrase": "..."} (it is never put on the command line).

Every command prints one JSON object: {"ok": true, ...} or
{"ok": false, "error": "..."}. A restore first saves what is on this machine
as pre-restore-<time>.json in the backup folder, so it can be undone.

The file can contain VPN secrets, so it is written readable by you only.
"""

import argparse
import base64
import importlib.util
import io
import json
import os
import re
import shutil
import socket
import subprocess
import sys
import tempfile
import time
import zipfile
from datetime import datetime
from pathlib import Path

# Loading scheduler-ctl.py below must not leave __pycache__ in the source folder.
sys.dont_write_bytecode = True

FORMAT = "quickshell-bar-backup"
VERSION = 1
MAX_FILE = 64 * 1024 * 1024
MAX_BACKUP = 256 * 1024 * 1024
GROUPS = ("shell-state", "shell-files", "app-state", "monitor", "scheduler")
DEFAULT_SECTIONS = ("bar", "notes", "reminders", "feeds", "network", "vpn",
                    "other", "monitor", "scheduler")
ALL_SECTIONS = DEFAULT_SECTIONS + ("passwords",)
SECTION_LABELS = {
    "bar": "Bar and dock",
    "notes": "Notes and cities",
    "reminders": "Reminders",
    "feeds": "Feeds",
    "network": "Network and power",
    "vpn": "VPN",
    "other": "Other app data",
    "monitor": "Monitor layouts",
    "scheduler": "Scheduler",
    "passwords": "Password manager",
}
NAME_RE = re.compile(r"^[A-Za-z0-9][A-Za-z0-9._-]*\.json$")
SKIP_SUFFIXES = (".lock", ".tmp", ".bad")


def emit(payload):
    print(json.dumps(payload))
    return 0


def fail(message):
    print(json.dumps({"ok": False, "error": str(message)}))
    return 1


def read_payload():
    """The optional JSON payload on stdin (holds the password, never argv)."""
    try:
        if sys.stdin is None or sys.stdin.isatty():
            return {}
        line = sys.stdin.readline()
    except Exception:
        return {}
    if not line or not line.strip():
        return {}
    try:
        data = json.loads(line)
    except ValueError:
        return {}
    return data if isinstance(data, dict) else {}


def parse_sections(raw):
    if raw is None:
        return list(DEFAULT_SECTIONS)
    text = str(raw).strip()
    if text == "all":
        return list(ALL_SECTIONS)
    ids = [part.strip() for part in text.split(",") if part.strip()]
    if not ids:
        raise ValueError("Choose at least one section to back up")
    out = []
    for sid in ids:
        if sid not in ALL_SECTIONS:
            raise ValueError("Unknown backup section: %s" % sid)
        if sid not in out:
            out.append(sid)
    return out


def section_of(entry):
    group, name = entry.get("group"), entry.get("name")
    if group == "shell-state":
        return "bar"
    if group == "shell-files":
        return "notes"
    if group == "monitor":
        return "monitor"
    if group == "scheduler":
        return "scheduler"
    if group == "app-state":
        if name == "reminders.json":
            return "reminders"
        if isinstance(name, str) and name.startswith("feeds"):
            return "feeds"
        if isinstance(name, str) and (name.startswith("net-") or name == "power.json"):
            return "network"
        if isinstance(name, str) and name.startswith("vpn"):
            return "vpn"
        return "other"
    return "other"


def pass_ctl_path():
    override = os.environ.get("QS_PASS_CTL")
    if override:
        return Path(override).expanduser()
    return Path(__file__).resolve().parents[2] / "popups" / "pass" / "scripts" / "pass-ctl.py"


def run_pass_ctl(command, payload):
    script = pass_ctl_path()
    if not script.is_file():
        raise ValueError("The password helper was not found")
    try:
        proc = subprocess.run(
            [sys.executable, str(script), command],
            input=json.dumps(payload) + "\n",
            capture_output=True,
            text=True,
            timeout=180,
            env=os.environ,
        )
    except subprocess.TimeoutExpired:
        raise ValueError("The password helper timed out")
    lines = [line for line in proc.stdout.splitlines() if line.strip()]
    if not lines:
        err = (proc.stderr or "").strip().splitlines()
        raise ValueError("The password helper failed" + (": " + err[-1] if err else ""))
    try:
        result = json.loads(lines[-1])
    except ValueError:
        raise ValueError("The password helper gave an unexpected answer")
    if not isinstance(result, dict) or result.get("error"):
        error = result.get("error") if isinstance(result, dict) else "Password helper failed"
        detail = result.get("detail") if isinstance(result, dict) else ""
        raise ValueError(str(error) + (": " + str(detail) if detail else ""))
    return result


def collect_passwords(passphrase):
    if not passphrase:
        raise ValueError("Enter the password manager master password to include passwords")
    temp = tempfile.mkdtemp(prefix="qs-bar-pass-", dir=str(app_temp_dir()))
    try:
        result = run_pass_ctl("backup", {"passphrase": passphrase, "dir": temp})
        path = Path(str(result.get("path") or ""))
        if not path.is_file():
            raise ValueError("The password helper did not write a password backup")
        raw = path.read_bytes()
        if len(raw) > MAX_BACKUP:
            raise ValueError("The password store is too large to back up")
        summary = result.get("summary")
        return {
            "format": "quickshell-pass-backup",
            "encoding": "base64",
            "data": base64.b64encode(raw).decode("ascii"),
            "summary": summary if isinstance(summary, dict) else {},
        }
    finally:
        shutil.rmtree(temp, ignore_errors=True)


def decode_passwords(blob):
    if not isinstance(blob, dict) or blob.get("encoding") != "base64":
        raise ValueError("The password part of the backup is damaged")
    if blob.get("format") not in (None, "quickshell-pass-backup"):
        raise ValueError("The password part of the backup is not supported")
    data = blob.get("data")
    if not isinstance(data, str):
        raise ValueError("The password part of the backup has no data")
    try:
        raw = base64.b64decode(data.encode("ascii"), validate=True)
    except Exception:
        raise ValueError("The password part of the backup is damaged")
    if len(raw) > MAX_BACKUP:
        raise ValueError("The password part of the backup is too large")
    return raw


def validate_passwords(blob):
    raw = decode_passwords(blob)
    try:
        with zipfile.ZipFile(io.BytesIO(raw)) as zf:
            info = zf.getinfo("manifest.json")
            if info.file_size > 1024 * 1024:
                raise ValueError("bad manifest")
            manifest = json.loads(zf.read(info).decode("utf-8"))
    except Exception:
        raise ValueError("The password part of the backup is damaged")
    if not isinstance(manifest, dict) or manifest.get("format") != "quickshell-pass-backup":
        raise ValueError("The password part of the backup is damaged")
    summary = blob.get("summary")
    if not isinstance(summary, dict):
        summary = {
            "entries": int(manifest.get("entries") or 0),
            "folders": int(manifest.get("folders") or 0),
            "publicKey": bool(manifest.get("publicKey")),
            "privateKey": bool(manifest.get("privateKey")),
        }
    return raw, summary


def restore_passwords(blob, passphrase, directory):
    raw = decode_passwords(blob)
    temp = tempfile.mkdtemp(prefix="qs-bar-pass-", dir=str(app_temp_dir()))
    try:
        path = Path(temp) / "passwords.zip"
        path.write_bytes(raw)
        os.chmod(path, 0o600)
        return run_pass_ctl("restore", {
            "path": str(path),
            "passphrase": passphrase or "",
            "dir": str(directory),
        })
    finally:
        shutil.rmtree(temp, ignore_errors=True)


# ------------------------------------------------------------------ places

def xdg(var, fallback):
    return Path(os.environ.get(var) or (Path.home() / fallback))


def app_temp_dir():
    """Private scratch area for short-lived bar operations.

    Atomic-write staging files deliberately use the destination directory
    instead; they must remain on the same filesystem as the file replaced.
    """
    path = xdg("XDG_CACHE_HOME", ".cache") / "quickshell" / "tmp"
    path.mkdir(parents=True, exist_ok=True, mode=0o700)
    try:
        path.chmod(0o700)
    except OSError:
        pass
    return path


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


def summarize(entries, passwords=None):
    summary = {"files": len(entries), "bytes": sum(int(e.get("size") or 0) for e in entries)}
    if isinstance(passwords, dict):
        summary["passwords"] = passwords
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


def collect(state_dir, shell_dir, sections=None):
    selected = set(DEFAULT_SECTIONS if sections is None else sections)
    entries = []
    total = 0
    for group, (folder, names) in locations(state_dir, shell_dir).items():
        for path in candidates(folder, names):
            if section_of({"group": group, "name": path.name}) not in selected:
                continue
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


def write_backup(entries, directory, stem, passwords=None, sections=None):
    directory.mkdir(parents=True, exist_ok=True)
    password_summary = passwords.get("summary") if isinstance(passwords, dict) else None
    record = {
        "format": FORMAT,
        "version": VERSION,
        "createdAtMs": int(time.time() * 1000),
        "host": socket.gethostname(),
        "sections": list(sections) if sections is not None else list(DEFAULT_SECTIONS),
        "summary": summarize(entries, password_summary),
        "files": entries,
    }
    if passwords is not None:
        record["passwords"] = passwords
    target = directory / (stem + ".json")
    n = 1
    while target.exists():
        n += 1
        target = directory / ("%s-%d.json" % (stem, n))
    write_atomic(target, json.dumps(record, ensure_ascii=False).encode("utf-8"), 0o600)
    return target, record["summary"]


def cmd_backup(args):
    payload = read_payload()
    selected = parse_sections(getattr(args, "sections", None))
    entries = collect(args.state_dir, args.shell_dir, selected)
    passwords = None
    if "passwords" in selected:
        passwords = collect_passwords(str(payload.get("passphrase") or ""))
    if not entries and passwords is None:
        return fail("Nothing to back up in the selected sections")
    target, summary = write_backup(
        entries, backup_dir_from(args), "bar-backup-" + stamp(),
        passwords=passwords, sections=selected,
    )
    return emit({"ok": True, "path": str(target), "dir": str(target.parent),
                 "summary": summary, "sections": selected})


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
    passwords = record.get("passwords")
    if passwords is not None:
        validate_passwords(passwords)
    if not clean and passwords is None:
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
    payload = read_payload()
    passphrase = str(payload.get("passphrase") or "")
    selected = parse_sections(getattr(args, "sections", None))
    record = read_backup(args.file)
    files = [entry for entry in record["files"] if section_of(entry) in selected]
    passwords = record.get("passwords") if "passwords" in selected else None
    password_summary = None
    if passwords is not None:
        _raw, password_summary = validate_passwords(passwords)
    if not files and passwords is None:
        return fail("The backup has nothing in the selected sections")

    directory = backup_dir_from(args)
    places = locations(args.state_dir, args.shell_dir)

    # What is here now is kept first, so a mistaken restore can be undone.
    bar_sections = [sid for sid in selected if sid != "passwords"]
    safety = None
    current = collect(args.state_dir, args.shell_dir, bar_sections)
    if current:
        safety = str(write_backup(
            current, directory, "pre-restore-" + stamp(), sections=bar_sections,
        )[0])

    password_result = None
    if passwords is not None:
        password_result = restore_passwords(passwords, passphrase, directory)

    restored = 0
    for entry in files:
        folder, _names = places[entry["group"]]
        target = folder / entry["name"]
        raw = decode(entry)
        mode = int(entry.get("mode") or 0o600) & 0o666 & ~0o022
        if entry["group"] == "scheduler":
            raw = bump_scheduler(raw, target)
        write_atomic(target, raw, mode or 0o600)
        restored += 1

    result = {
        "ok": True,
        "restored": restored,
        "safetyBackup": safety,
        "summary": summarize(files, password_summary),
        "sections": selected,
    }
    if password_result is not None:
        result["passwordsRestored"] = password_result.get("restored") or password_summary or {}
        result["passwordSafetyBackup"] = password_result.get("safetyBackup")
        result["passwordSafetyError"] = password_result.get("safetyError") or ""
    return emit(result)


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
        p.add_argument("--sections", default=None)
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
