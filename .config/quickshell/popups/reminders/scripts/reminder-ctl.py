#!/usr/bin/env python3
"""Storage for the bar's reminders.

Reminders live in one small JSON file so they survive a shell restart. The
shell itself watches the clock and shows the message when one is due; this
script only keeps the list, and plays a short sound on request.

    reminder-ctl.py list
    reminder-ctl.py add <due as epoch milliseconds> <message>
    reminder-ctl.py remove <id>
    reminder-ctl.py chime

Every command prints one JSON object, because the QML side parses stdout.
"""

import json
import os
import shutil
import subprocess
import sys
import uuid
from pathlib import Path

HOME = Path.home()
STATE_DIR = Path(os.environ.get("XDG_STATE_HOME") or HOME / ".local" / "state")
STORE = STATE_DIR / "quickshell" / "reminders.json"

MAX_TEXT = 300
MAX_ITEMS = 200
SOUND = "/usr/share/sounds/freedesktop/stereo/message.oga"


def emit(payload):
    print(json.dumps(payload))


def fail(message):
    emit({"ok": False, "error": message})
    return 1


def load():
    try:
        data = json.loads(STORE.read_text())
    except (OSError, ValueError):
        return []
    items = []
    for entry in data if isinstance(data, list) else []:
        if not isinstance(entry, dict):
            continue
        try:
            item = {
                "id": str(entry["id"]),
                "text": str(entry["text"]),
                "due": int(entry["due"]),
            }
        except (KeyError, TypeError, ValueError):
            continue
        items.append(item)
    return sorted(items, key=lambda item: item["due"])


def save(items):
    STORE.parent.mkdir(parents=True, exist_ok=True)
    temp = STORE.with_name(STORE.name + ".tmp")
    temp.write_text(json.dumps(items))
    temp.replace(STORE)


def listing():
    emit({"ok": True, "reminders": load()})
    return 0


def add(due, text):
    text = text.strip()[:MAX_TEXT]
    if not text:
        return fail("The reminder has no message")
    try:
        due = int(due)
    except ValueError:
        return fail("The time is not a number")
    items = load()
    if len(items) >= MAX_ITEMS:
        return fail("Too many reminders")
    items.append({"id": uuid.uuid4().hex[:12], "text": text, "due": due})
    items.sort(key=lambda item: item["due"])
    try:
        save(items)
    except OSError as error:
        return fail("Could not save: " + str(error))
    return listing()


def remove(identifier):
    items = [item for item in load() if item["id"] != identifier]
    try:
        save(items)
    except OSError as error:
        return fail("Could not save: " + str(error))
    return listing()


def chime():
    candidates = (
        ["canberra-gtk-play", "-i", "message"],
        ["paplay", SOUND],
        ["pw-play", SOUND],
    )
    for argv in candidates:
        if shutil.which(argv[0]):
            try:
                subprocess.Popen(
                    argv,
                    stdin=subprocess.DEVNULL,
                    stdout=subprocess.DEVNULL,
                    stderr=subprocess.DEVNULL,
                    start_new_session=True,
                )
                break
            except OSError:
                continue
    emit({"ok": True})
    return 0


def main():
    command = sys.argv[1] if len(sys.argv) > 1 else "list"
    try:
        if command == "list":
            return listing()
        if command == "add" and len(sys.argv) >= 4:
            return add(sys.argv[2], " ".join(sys.argv[3:]))
        if command == "remove" and len(sys.argv) == 3:
            return remove(sys.argv[2])
        if command == "chime":
            return chime()
        return fail("Unknown command")
    except Exception as error:  # noqa: BLE001 - report, never trace on stdout
        return fail(str(error))


if __name__ == "__main__":
    sys.exit(main())
