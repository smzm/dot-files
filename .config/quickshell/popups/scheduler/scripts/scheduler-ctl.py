#!/usr/bin/env python3
"""Small write bridge between the Quickshell bar's scheduler card and the
Scheduler desktop app's state file.

The Scheduler app owns ~/.config/Scheduler/data/state.json. Its on-disk
record looks like {"savedAt": ms, "state": {...}}. This script only makes
targeted edits to that record and writes it atomically, keeping the app's
backup copy and timestamp contract intact.

    scheduler-ctl.py create-project <name> <desc> <color>
    scheduler-ctl.py cycle-task <task-id>
    scheduler-ctl.py add-task <project-id> <module-id|""> <name> <desc> <duration>
    scheduler-ctl.py add-module <project-id> <parent-module-id|""> <name> <desc> [color]
    scheduler-ctl.py remove-task <task-id>
    scheduler-ctl.py remove-module <project-id> <module-id>
    scheduler-ctl.py remove-project <project-id>

Item actions (menu, selection mode, bulk):

    scheduler-ctl.py update-item <project|module|task> <id> <name> <desc> [duration] [color]
    scheduler-ctl.py update-item <project|module> <id> <name> <desc> <color>
    scheduler-ctl.py set-status <task|module|project> <id> <todo|doing|done>
    scheduler-ctl.py bulk-set-status <todo|doing|done> <kind:id> [<kind:id> ...]
    scheduler-ctl.py bulk-remove <kind:id> [<kind:id> ...]

Timeline:

    scheduler-ctl.py schedule-item <YYYY-MM-DD> <task|module|project> <id> <start-minute> <duration>
    scheduler-ctl.py retarget-block <YYYY-MM-DD> <block-id> <task|module|project> <id>
    scheduler-ctl.py set-sleep-open <1|0>

Day storage (items that belong to a day but have no time on the timeline;
kept in state.dayBox = {"YYYY-MM-DD": [{id, kind, ref}]}):

    scheduler-ctl.py box-add <YYYY-MM-DD> <task|module|project> <id>
    scheduler-ctl.py box-from-timeline <YYYY-MM-DD> <block-id>
    scheduler-ctl.py box-remove <YYYY-MM-DD> <entry-id>
    scheduler-ctl.py box-clear <YYYY-MM-DD>
    scheduler-ctl.py box-prune

Day storage only exists for today and the days ahead. Yesterday's storage is
dropped by every save (and by box-prune, which the shell runs when it opens
and when midnight passes), so a past day never keeps anything.

Settings, backup and restore (a backup is one JSON file in the Scheduler
app's own export format: app, formatVersion, exportedAt, summary, data):

    scheduler-ctl.py get-settings
    scheduler-ctl.py set-data-dir <path|""> <copy|move|use>
    scheduler-ctl.py set-backup-dir <path|"">
    scheduler-ctl.py set-sleep <1|0> <start-hour> <end-hour>
    scheduler-ctl.py backup [dest-dir]
    scheduler-ctl.py list-backups [dir]
    scheduler-ctl.py restore <backup-file>
    scheduler-ctl.py pick-folder | pick-file

Shell-only settings (custom data folder, backup folder) live in
~/.config/Scheduler/shell-settings.json, which never moves. A custom data
folder holds state.json directly; with none set, the data folder is
$SCHEDULER_DATA_DIR/data or ~/.config/Scheduler/data as before.

Every command prints one JSON object.
"""

import calendar
import json
import os
import re
import secrets
import shutil
import string
import subprocess
import sys
import time
from datetime import datetime, timezone
from pathlib import Path

COLORS = ["#5e6ad2", "#26b5ce", "#4cb782", "#f2994a", "#eb5757", "#a77be4"]
STATUS = ["todo", "doing", "done"]


def config_base():
    base = os.environ.get("XDG_CONFIG_HOME") or str(Path.home() / ".config")
    return Path(base)


def settings_path():
    override = os.environ.get("SCHEDULER_SHELL_SETTINGS")
    if override:
        return Path(override)
    return config_base() / "Scheduler" / "shell-settings.json"


def load_settings():
    try:
        data = json.loads(settings_path().read_text())
    except (OSError, ValueError):
        return {}
    return data if isinstance(data, dict) else {}


def write_json_atomic(path, payload):
    path = Path(path)
    path.parent.mkdir(parents=True, exist_ok=True)
    tmp = path.parent / (".%s-%s.tmp" % (path.name, new_id()))
    with open(tmp, "w", encoding="utf-8") as handle:
        json.dump(payload, handle, ensure_ascii=False, separators=(",", ":"))
        handle.flush()
        os.fsync(handle.fileno())
    os.replace(tmp, path)


def save_settings(data):
    write_json_atomic(settings_path(), data)


def default_data_dir():
    override = os.environ.get("SCHEDULER_DATA_DIR")
    if override:
        return Path(override) / "data"
    return config_base() / "Scheduler" / "data"


def custom_dir(key):
    value = load_settings().get(key)
    if isinstance(value, str) and value.strip():
        return Path(value).expanduser()
    return None


def data_dir():
    return custom_dir("dataDir") or default_data_dir()


def state_path():
    return data_dir() / "state.json"


def backup_path():
    return data_dir() / "state.json.bak"


def emit(payload):
    print(json.dumps(payload))


def fail(message):
    emit({"ok": False, "error": message})
    return 1


def new_id():
    alphabet = string.ascii_lowercase + string.digits
    return "".join(secrets.choice(alphabet) for _ in range(9))


def clean_text(value, limit):
    text = " ".join(str(value or "").split())
    return text[:limit]


def valid_color(value):
    return bool(re.match(r"^#[0-9a-fA-F]{6}$", str(value or "")))


def empty_record():
    now = int(time.time() * 1000)
    return {
        "savedAt": now,
        "state": {
            "savedAt": now,
            "projects": [],
            "sched": {},
            "sleep": {"on": True, "start": 0, "end": 7, "open": False},
            "alarms": {"auto": False, "start": False, "end": True},
            "sidebarOpen": True,
            "gpuiRoadmapDone": True,
        },
    }


def load_record():
    main = state_path()
    for path in (main, backup_path()):
        if not path.exists():
            continue
        try:
            rec = json.loads(path.read_text())
        except (OSError, ValueError):
            continue
        if isinstance(rec, dict) and isinstance(rec.get("state"), dict):
            return rec
    if main.exists() or backup_path().exists():
        raise ValueError("state.json is damaged and no backup could be read")
    return empty_record()


def normalize_state(state):
    if not isinstance(state.get("projects"), list):
        state["projects"] = []
    if not isinstance(state.get("sched"), dict):
        state["sched"] = {}
    if not isinstance(state.get("sleep"), dict):
        state["sleep"] = {"on": True, "start": 0, "end": 7, "open": False}
    # Day storage is optional: only a state that has used it carries the key.
    if "dayBox" in state and not isinstance(state["dayBox"], dict):
        state["dayBox"] = {}
    # Storage is for today and later only: whatever a day left behind goes.
    prune_past_day_box(state)
    state.setdefault("alarms", {"auto": False, "start": False, "end": True})
    state.setdefault("sidebarOpen", True)
    state.setdefault("gpuiRoadmapDone", True)
    return state


UNDO_LIMIT = 12


def undo_path():
    return data_dir() / "undo.json"


def read_undo():
    path = undo_path()
    if not path.exists():
        return []
    try:
        data = json.loads(path.read_text(encoding="utf-8"))
    except (OSError, ValueError):
        return []
    if not isinstance(data, dict) or not isinstance(data.get("stack"), list):
        return []
    return [s for s in data["stack"] if isinstance(s, dict)]


def write_undo(stack):
    directory = data_dir()
    directory.mkdir(parents=True, exist_ok=True)
    path = undo_path()
    tmp = directory / (".undo-%s.tmp" % new_id())
    with open(tmp, "w", encoding="utf-8") as handle:
        json.dump(
            {"stack": stack[-UNDO_LIMIT:]},
            handle,
            ensure_ascii=False,
            separators=(",", ":"),
        )
        handle.flush()
        os.fsync(handle.fileno())
    os.replace(tmp, path)


def save_record(rec, remember=True):
    state = normalize_state(rec["state"])
    now = int(time.time() * 1000)
    saved = max(now, int(rec.get("savedAt") or 0) + 1)
    rec["savedAt"] = saved
    state["savedAt"] = saved
    rec["state"] = state

    directory = data_dir()
    directory.mkdir(parents=True, exist_ok=True)
    target = state_path()
    tmp = directory / (".state-%s.tmp" % new_id())
    payload = json.dumps(rec, ensure_ascii=False, separators=(",", ":"))
    with open(tmp, "w", encoding="utf-8") as handle:
        handle.write(payload)
        handle.flush()
        os.fsync(handle.fileno())
    previous = None
    if target.exists():
        try:
            existing = json.loads(target.read_text())
            if isinstance(existing, dict):
                previous = existing.get("state")
                with open(backup_path(), "w", encoding="utf-8") as bak:
                    json.dump(existing, bak, ensure_ascii=False, separators=(",", ":"))
        except (OSError, ValueError):
            pass
    os.replace(tmp, target)
    try:
        dir_fd = os.open(directory, os.O_RDONLY)
        try:
            os.fsync(dir_fd)
        finally:
            os.close(dir_fd)
    except OSError:
        pass
    # Keep the state that was just replaced so Ctrl+Z can bring it back.
    if remember and isinstance(previous, dict):
        write_undo(read_undo() + [previous])


def cmd_undo(_args):
    """undo: bring back the state from just before the last change."""
    stack = read_undo()
    if not stack:
        return fail("Nothing to undo")
    previous = stack.pop()
    write_undo(stack)
    rec = {"state": normalize_state(previous)}
    save_record(rec, remember=False)
    return emit({"ok": True, "undone": True}) or 0


def find_project(state, project_id):
    for project in state.get("projects", []):
        if isinstance(project, dict) and project.get("id") == project_id:
            return project
    return None


def find_module(modules, module_id):
    for module in modules or []:
        if not isinstance(module, dict):
            continue
        if module.get("id") == module_id:
            return module
        hit = find_module(module.get("modules"), module_id)
        if hit:
            return hit
    return None


def find_task(modules, task_id, owner):
    for module in modules or []:
        if not isinstance(module, dict):
            continue
        for task in module.get("tasks") or []:
            if isinstance(task, dict) and task.get("id") == task_id:
                return task, module
        # A module with no direct tasks can still hold sub-modules with tasks.
        hit = find_task(module.get("modules"), task_id, owner)
        if hit:
            return hit
    return None


def locate_task(state, task_id):
    for project in state.get("projects", []):
        if not isinstance(project, dict):
            continue
        for task in project.get("tasks") or []:
            if isinstance(task, dict) and task.get("id") == task_id:
                return project, task, None
        hit = find_task(project.get("modules"), task_id, project)
        if hit:
            return project, hit[0], hit[1]
    return None


def find_module_owner(modules, module_id):
    """Return (list, index, module) so a module can be removed in place."""
    if not isinstance(modules, list):
        return None
    for index, module in enumerate(modules):
        if not isinstance(module, dict):
            continue
        if module.get("id") == module_id:
            return modules, index, module
        hit = find_module_owner(module.get("modules"), module_id)
        if hit:
            return hit
    return None


def find_task_owner_in(modules, task_id):
    if not isinstance(modules, list):
        return None
    for module in modules:
        if not isinstance(module, dict):
            continue
        tasks = module.get("tasks")
        if isinstance(tasks, list):
            for index, task in enumerate(tasks):
                if isinstance(task, dict) and task.get("id") == task_id:
                    return tasks, index, task
        hit = find_task_owner_in(module.get("modules"), task_id)
        if hit:
            return hit
    return None


def locate_task_owner(state, task_id):
    """Return (project, list, index, task) for removal in place."""
    for project in state.get("projects", []):
        if not isinstance(project, dict):
            continue
        tasks = project.get("tasks")
        if isinstance(tasks, list):
            for index, task in enumerate(tasks):
                if isinstance(task, dict) and task.get("id") == task_id:
                    return project, tasks, index, task
        hit = find_task_owner_in(project.get("modules"), task_id)
        if hit:
            return project, hit[0], hit[1], hit[2]
    return None


def locate_item_owner(state, kind, ident):
    """Return (project, list, index, item) for a task or module anywhere."""
    if kind == "task":
        return locate_task_owner(state, ident)
    if kind == "module":
        for project in state.get("projects", []):
            if not isinstance(project, dict):
                continue
            hit = find_module_owner(project.get("modules"), ident)
            if hit:
                return project, hit[0], hit[1], hit[2]
    return None


def collect_branch_ids(module):
    """Collect every module and task id inside a module subtree."""
    module_ids = set()
    task_ids = set()
    stack = [module]
    while stack:
        current = stack.pop()
        if not isinstance(current, dict):
            continue
        if current.get("id"):
            module_ids.add(current.get("id"))
        for task in current.get("tasks") or []:
            if isinstance(task, dict) and task.get("id"):
                task_ids.add(task.get("id"))
        for child in current.get("modules") or []:
            stack.append(child)
    return module_ids, task_ids


def prune_schedule(state, module_ids, task_ids, project_ids=()):
    """Drop scheduled blocks that pointed at removed projects/modules/tasks."""
    sched = state.get("sched")
    if not isinstance(sched, dict):
        return 0
    removed = 0
    for day_key in list(sched.keys()):
        blocks = sched.get(day_key)
        if not isinstance(blocks, list):
            continue
        kept = []
        day_removed = 0
        for block in blocks:
            if isinstance(block, dict):
                ref = block.get("ref")
                if (
                    (block.get("kind") == "module" and ref in module_ids)
                    or (block.get("kind") == "task" and ref in task_ids)
                    or (block.get("kind") == "project" and ref in project_ids)
                ):
                    day_removed += 1
                    continue
            kept.append(block)
        if day_removed:
            sched[day_key] = kept
            removed += day_removed
    prune_day_box(state, module_ids, task_ids, project_ids)
    return removed


def prune_day_box(state, module_ids, task_ids, project_ids=()):
    """Drop day-storage entries that pointed at removed items."""
    box = state.get("dayBox")
    if not isinstance(box, dict):
        return 0
    removed = 0
    for day_key in list(box.keys()):
        entries = box.get(day_key)
        if not isinstance(entries, list):
            continue
        kept = []
        for entry in entries:
            if isinstance(entry, dict):
                ref = entry.get("ref")
                kind = entry.get("kind")
                if (
                    (kind == "module" and ref in module_ids)
                    or (kind == "task" and ref in task_ids)
                    or (kind == "project" and ref in project_ids)
                ):
                    removed += 1
                    continue
            kept.append(entry)
        if kept:
            box[day_key] = kept
        else:
            box.pop(day_key, None)
    return removed


def prune_past_day_box(state, today=None):
    """Drop every day-storage day before today. Returns how many entries went.

    Day storage is a to-do list for the day itself, so once a day is over its
    list has no use. Keys that are not a day at all are dropped too."""
    box = state.get("dayBox")
    if not isinstance(box, dict):
        return 0
    today = today or today_key()
    removed = 0
    for day_key in list(box.keys()):
        if isinstance(day_key, str) and DAY_RE.match(day_key) and day_key >= today:
            continue
        entries = box.pop(day_key, None)
        removed += len(entries) if isinstance(entries, list) else 1
    return removed


def ensure_module_shape(module):
    if not isinstance(module.get("tasks"), list):
        module["tasks"] = []
    if not isinstance(module.get("modules"), list):
        module["modules"] = []
    return module


def cmd_create_project(args):
    name = clean_text(args[0] if len(args) > 0 else "", 120)
    desc = clean_text(args[1] if len(args) > 1 else "", 400)
    color = (args[2] if len(args) > 2 else "").strip()
    if not name:
        return fail("Project name is required")
    if not valid_color(color):
        color = COLORS[0]
    rec = load_record()
    state = normalize_state(rec["state"])
    existing_ids = {p.get("id") for p in state["projects"] if isinstance(p, dict)}
    pid = new_id()
    while pid in existing_ids:
        pid = new_id()
    project = {
        "id": pid,
        "name": name,
        "desc": desc,
        "color": color,
        "tasks": [],
        "modules": [],
    }
    state["projects"].append(project)
    save_record(rec)
    return emit({"ok": True, "id": pid, "project": project}) or 0


def cmd_cycle_task(args):
    task_id = args[0] if args else ""
    rec = load_record()
    state = normalize_state(rec["state"])
    found = locate_task(state, task_id)
    if not found:
        return fail("Task not found")
    project, task, _module = found
    if project.get("frozen"):
        return fail("Frozen projects are read-only")
    task.pop("_schedulerPreviousStatus", None)
    current = task.get("status")
    try:
        index = STATUS.index(current)
    except ValueError:
        index = -1
    task["status"] = STATUS[(index + 1) % len(STATUS)]
    save_record(rec)
    return emit({"ok": True, "id": task_id, "status": task["status"]}) or 0


def cmd_add_task(args):
    project_id = args[0] if len(args) > 0 else ""
    module_id = args[1] if len(args) > 1 else ""
    name = clean_text(args[2] if len(args) > 2 else "", 160)
    desc = str(args[3] if len(args) > 3 else "").strip()[:1000]
    try:
        duration = int(round(float(args[4] if len(args) > 4 else 60) / 5.0) * 5)
    except ValueError:
        duration = 60
    duration = max(5, min(1440, duration))
    if not name:
        return fail("Task name is required")
    rec = load_record()
    state = normalize_state(rec["state"])
    project = find_project(state, project_id)
    if not project:
        return fail("Project not found")
    if project.get("frozen"):
        return fail("Frozen projects are read-only")
    owner = project
    if module_id:
        owner = find_module(project.get("modules"), module_id)
        if not owner:
            return fail("Module not found")
        ensure_module_shape(owner)
    if not isinstance(owner.get("tasks"), list):
        owner["tasks"] = []
    task = {
        "id": new_id(),
        "name": name,
        "desc": desc,
        "status": "todo",
        "pri": 0,
        "due": "",
        "duration": duration,
    }
    owner["tasks"].append(task)
    save_record(rec)
    return emit({"ok": True, "id": task["id"], "task": task}) or 0


def cmd_add_module(args):
    project_id = args[0] if len(args) > 0 else ""
    parent_id = args[1] if len(args) > 1 else ""
    name = clean_text(args[2] if len(args) > 2 else "", 140)
    desc = clean_text(args[3] if len(args) > 3 else "", 400)
    color = (args[4] if len(args) > 4 else "").strip()
    if not name:
        return fail("Module name is required")
    rec = load_record()
    state = normalize_state(rec["state"])
    project = find_project(state, project_id)
    if not project:
        return fail("Project not found")
    if project.get("frozen"):
        return fail("Frozen projects are read-only")
    parent = project
    if parent_id:
        parent = find_module(project.get("modules"), parent_id)
        if not parent:
            return fail("Parent module not found")
        ensure_module_shape(parent)
    if not isinstance(parent.get("modules"), list):
        parent["modules"] = []
    module = {
        "id": new_id(),
        "name": name,
        "desc": desc,
        "tasks": [],
        "modules": [],
    }
    if valid_color(color):
        module["color"] = color
    parent["modules"].append(module)
    save_record(rec)
    return emit({"ok": True, "id": module["id"], "module": module}) or 0


def cmd_remove_task(args):
    task_id = args[0] if args else ""
    rec = load_record()
    state = normalize_state(rec["state"])
    found = locate_task_owner(state, task_id)
    if not found:
        return fail("Task not found")
    project, owner, index, _task = found
    if project.get("frozen"):
        return fail("Frozen projects are read-only")
    del owner[index]
    removed_blocks = prune_schedule(state, set(), {task_id})
    save_record(rec)
    return (
        emit(
            {
                "ok": True,
                "id": task_id,
                "removedBlocks": removed_blocks,
            }
        )
        or 0
    )


def cmd_remove_module(args):
    project_id = args[0] if len(args) > 0 else ""
    module_id = args[1] if len(args) > 1 else ""
    rec = load_record()
    state = normalize_state(rec["state"])
    project = find_project(state, project_id)
    if not project:
        return fail("Project not found")
    if project.get("frozen"):
        return fail("Frozen projects are read-only")
    found = find_module_owner(project.get("modules"), module_id)
    if not found:
        return fail("Module not found")
    owner, index, module = found
    module_ids, task_ids = collect_branch_ids(module)
    del owner[index]
    removed_blocks = prune_schedule(state, module_ids, task_ids)
    save_record(rec)
    return (
        emit(
            {
                "ok": True,
                "id": module_id,
                "removedModules": len(module_ids),
                "removedTasks": len(task_ids),
                "removedBlocks": removed_blocks,
            }
        )
        or 0
    )


# ------------------------------------------------------------ item actions
#
# Everything below works on "targets": (kind, id) pairs. The single-item and
# the bulk commands share one code path, so a multi-selection is applied with
# one read and one atomic write instead of many queued calls.

TARGET_KINDS = ("project", "module", "task")


def parse_target(text):
    kind, _, ident = str(text).partition(":")
    if kind not in TARGET_KINDS or not ident:
        raise ValueError("Not a valid item: %s" % text)
    return kind, ident


def find_module_anywhere(state, module_id):
    """Return (project, owner_list, index, module) or None."""
    for project in state.get("projects", []):
        if not isinstance(project, dict):
            continue
        hit = find_module_owner(project.get("modules"), module_id)
        if hit:
            return project, hit[0], hit[1], hit[2]
    return None


def target_project(state, kind, ident):
    """The project that owns a target, or None when it no longer exists."""
    if kind == "project":
        return find_project(state, ident)
    if kind == "module":
        hit = find_module_anywhere(state, ident)
        return hit[0] if hit else None
    found = locate_task(state, ident)
    return found[0] if found else None


def apply_status(tasks, status):
    changed = 0
    for task in tasks:
        task.pop("_schedulerPreviousStatus", None)
        if task.get("status") != status:
            task["status"] = status
            changed += 1
    return changed


def tasks_of_target(state, kind, ident):
    hit = resolve_schedulable(state, kind, ident)
    return hit[1] if hit else []


def apply_status_targets(state, status, targets):
    """Set `status` on every task covered by the targets. Returns counts."""
    if status not in STATUS:
        raise ValueError("Status must be todo, doing or done")
    seen = set()
    changed = 0
    skipped = []
    for kind, ident in targets:
        project = target_project(state, kind, ident)
        if not project:
            skipped.append("%s:%s" % (kind, ident))
            continue
        if project.get("frozen"):
            skipped.append("%s:%s" % (kind, ident))
            continue
        for task in tasks_of_target(state, kind, ident):
            if id(task) in seen:
                continue
            seen.add(id(task))
            changed += apply_status([task], status)
    return changed, len(seen), skipped


def cmd_set_status(args):
    if len(args) < 3:
        return fail("Say which item and which status")
    kind, ident, status = str(args[0]), str(args[1]), str(args[2])
    if kind not in TARGET_KINDS:
        return fail("Only projects, modules and tasks have a status")
    rec = load_record()
    state = normalize_state(rec["state"])
    project = target_project(state, kind, ident)
    if not project:
        return fail("That %s no longer exists" % kind)
    if project.get("frozen"):
        return fail("Frozen projects are read-only")
    changed, covered, _skipped = apply_status_targets(state, status, [(kind, ident)])
    if covered == 0:
        return fail("There are no tasks in that %s to change" % kind)
    save_record(rec)
    return (
        emit(
            {
                "ok": True,
                "id": ident,
                "status": status,
                "changed": changed,
                "tasks": covered,
            }
        )
        or 0
    )


def cmd_bulk_set_status(args):
    if len(args) < 2:
        return fail("Say a status and at least one item")
    status = str(args[0])
    targets = [parse_target(a) for a in args[1:]]
    rec = load_record()
    state = normalize_state(rec["state"])
    changed, covered, skipped = apply_status_targets(state, status, targets)
    if covered == 0 and skipped:
        return fail("Nothing changed: the items are frozen or no longer exist")
    save_record(rec)
    return (
        emit(
            {
                "ok": True,
                "status": status,
                "changed": changed,
                "tasks": covered,
                "skipped": skipped,
            }
        )
        or 0
    )


def remove_targets(state, targets):
    """Remove targets in place and prune their blocks. Returns a summary.

    A selection can hold a parent and its own children. Whatever an earlier
    target already took along is remembered in `taken`, so it is neither
    counted twice nor reported as skipped.
    """
    removed = {"projects": 0, "modules": 0, "tasks": 0, "blocks": 0}
    skipped = []
    taken = set()
    for kind, ident in targets:
        if ident in taken:
            continue
        project = target_project(state, kind, ident)
        if not project:
            skipped.append("%s:%s" % (kind, ident))
            continue
        if project.get("frozen"):
            skipped.append("%s:%s" % (kind, ident))
            continue
        if kind == "project":
            m, t = count_branch(project)
            mod_ids, task_ids = collect_branch_ids(project)
            state["projects"] = [p for p in state["projects"] if p is not project]
            removed["projects"] += 1
            removed["modules"] += m
            removed["tasks"] += t
            removed["blocks"] += prune_schedule(state, mod_ids, task_ids, {ident})
            taken |= mod_ids | task_ids
            taken.add(ident)
        elif kind == "module":
            hit = find_module_owner(project.get("modules"), ident)
            owner, index, module = hit
            mod_ids, task_ids = collect_branch_ids(module)
            del owner[index]
            removed["modules"] += len(mod_ids)
            removed["tasks"] += len(task_ids)
            removed["blocks"] += prune_schedule(state, mod_ids, task_ids)
            taken |= mod_ids | task_ids
        else:
            _project, owner, index, _task = locate_task_owner(state, ident)
            del owner[index]
            removed["tasks"] += 1
            removed["blocks"] += prune_schedule(state, set(), {ident})
            taken.add(ident)
    return removed, skipped


def cmd_remove_project(args):
    ident = args[0] if args else ""
    rec = load_record()
    state = normalize_state(rec["state"])
    project = find_project(state, ident)
    if not project:
        return fail("Project not found")
    if project.get("frozen"):
        return fail("Frozen projects are read-only")
    removed, _skipped = remove_targets(state, [("project", ident)])
    save_record(rec)
    return emit({"ok": True, "id": ident, **removed}) or 0


def cmd_bulk_remove(args):
    if not args:
        return fail("Say which items to remove")
    targets = [parse_target(a) for a in args]
    rec = load_record()
    state = normalize_state(rec["state"])
    removed, skipped = remove_targets(state, targets)
    gone = removed["projects"] + removed["modules"] + removed["tasks"]
    if gone == 0:
        return fail("Nothing was removed: the items are frozen or no longer exist")
    save_record(rec)
    return emit({"ok": True, "skipped": skipped, **removed}) or 0


def cmd_update_item(args):
    if len(args) < 3:
        return fail("Update needs a kind, an id and a name")
    kind, ident = str(args[0]), str(args[1])
    if kind not in TARGET_KINDS:
        return fail("Only projects, modules and tasks can be edited")
    name = clean_text(args[2], 160 if kind == "task" else 140)
    if not name:
        return fail("A name is required")
    desc = args[3] if len(args) > 3 else None
    # Projects and modules can also change their own colour. Accept both
    # `... <desc> <color>` and the positional `... <desc> "" <color>` form.
    color = ""
    if kind != "task" and len(args) > 4:
        if len(args) > 5:
            color = str(args[5] or "").strip()
        else:
            candidate = str(args[4] or "").strip()
            if candidate != "" and not re.match(r"^\d+(?:\.\d+)?$", candidate):
                color = candidate
    if color and not valid_color(color):
        return fail("Color must look like #RRGGBB")
    rec = load_record()
    state = normalize_state(rec["state"])
    project = target_project(state, kind, ident)
    if not project:
        return fail("That %s no longer exists" % kind)
    if project.get("frozen"):
        return fail("Frozen projects are read-only")
    if kind == "project":
        item = project
    elif kind == "module":
        item = find_module(project.get("modules"), ident)
    else:
        item = locate_task(state, ident)[1]
    item["name"] = name
    if desc is not None:
        item["desc"] = (
            str(desc).strip()[:1000] if kind == "task" else clean_text(desc, 400)
        )
    if kind == "task" and len(args) > 4 and str(args[4]).strip() != "":
        try:
            duration = int(round(float(args[4]) / 5.0) * 5)
        except ValueError:
            return fail("Duration must be a number of minutes")
        item["duration"] = max(5, min(1440, duration))
    if color:
        item["color"] = color.lower()
    save_record(rec)
    return (
        emit(
            {
                "ok": True,
                "id": ident,
                "kind": kind,
                "name": item["name"],
                "desc": item.get("desc", ""),
                "color": item.get("color", ""),
            }
        )
        or 0
    )


# ---------------------------------------------------------------- settings


def check_folder(raw):
    """Turn user text into a usable, writable absolute folder or raise."""
    text = str(raw or "").strip()
    if not text:
        raise ValueError("Folder path is empty")
    path = Path(text).expanduser()
    if not path.is_absolute():
        raise ValueError("Use an absolute path, like /home/you/Scheduler")
    if path.exists() and not path.is_dir():
        raise ValueError("That path is a file, not a folder")
    try:
        path.mkdir(parents=True, exist_ok=True)
        probe = path / (".probe-%s.tmp" % new_id())
        probe.write_text("ok")
        probe.unlink()
    except OSError as exc:
        raise ValueError("Cannot write to that folder: %s" % (exc.strerror or exc))
    return path.resolve()


def backup_dir():
    return custom_dir("backupDir") or (data_dir() / "backups")


def sleep_of(state):
    sleep = state.get("sleep") if isinstance(state, dict) else None
    out = {"on": True, "start": 0, "end": 7, "open": False}
    if isinstance(sleep, dict):
        for key in out:
            if key in sleep:
                out[key] = sleep[key]
    return out


def cmd_get_settings(_args):
    try:
        sleep = sleep_of(load_record()["state"])
    except ValueError:
        sleep = sleep_of({})
    return (
        emit(
            {
                "ok": True,
                "dataDir": str(data_dir()),
                "defaultDataDir": str(default_data_dir()),
                "customDataDir": custom_dir("dataDir") is not None,
                "backupDir": str(backup_dir()),
                "customBackupDir": custom_dir("backupDir") is not None,
                "sleep": sleep,
            }
        )
        or 0
    )


STATE_FILES = ("state.json", "state.json.bak")


def cmd_set_data_dir(args):
    raw = args[0] if args else ""
    mode = args[1] if len(args) > 1 else "use"
    if mode not in ("copy", "move", "use"):
        return fail("Unknown mode")
    settings = load_settings()
    if not str(raw).strip():
        settings.pop("dataDir", None)
        save_settings(settings)
        return (
            emit({"ok": True, "dataDir": str(default_data_dir()), "mode": "reset"}) or 0
        )

    target = check_folder(raw)
    source = data_dir()
    try:
        same = source.resolve() == target
    except OSError:
        same = False
    if same:
        return emit({"ok": True, "dataDir": str(target), "mode": "unchanged"}) or 0

    copied = 0
    if mode in ("copy", "move"):
        if (target / "state.json").exists():
            return fail(
                "That folder already has Scheduler data. Use it as it is, or pick an empty folder."
            )
        for name in STATE_FILES:
            src = source / name
            if not src.exists():
                continue
            tmp = target / (".%s-%s.tmp" % (name, new_id()))
            shutil.copy2(src, tmp)
            os.replace(tmp, target / name)
            if (target / name).stat().st_size != src.stat().st_size:
                return fail("Copy could not be verified; nothing was changed")
            copied += 1
        if mode == "move":
            for name in STATE_FILES:
                try:
                    (source / name).unlink()
                except FileNotFoundError:
                    pass

    try:
        is_default = target == default_data_dir().resolve()
    except OSError:
        is_default = False
    if is_default:
        settings.pop("dataDir", None)
    else:
        settings["dataDir"] = str(target)
    save_settings(settings)
    return (
        emit({"ok": True, "dataDir": str(target), "mode": mode, "copied": copied}) or 0
    )


def cmd_set_backup_dir(args):
    raw = args[0] if args else ""
    settings = load_settings()
    if not str(raw).strip():
        settings.pop("backupDir", None)
        save_settings(settings)
        return emit({"ok": True, "backupDir": str(backup_dir())}) or 0
    target = check_folder(raw)
    settings["backupDir"] = str(target)
    save_settings(settings)
    return emit({"ok": True, "backupDir": str(target)}) or 0


def cmd_set_sleep(args):
    try:
        on = str(args[0]) in ("1", "true", "True", "on")
        start = int(args[1])
        end = int(args[2])
    except (IndexError, ValueError):
        return fail("Sleep needs on/off, a start hour and an end hour")
    if not (0 <= start <= 23 and 0 <= end <= 23):
        return fail("Hours must be between 0 and 23")
    if start == end:
        return fail("Start and end hour must differ")
    rec = load_record()
    state = normalize_state(rec["state"])
    sleep = dict(sleep_of(state))
    sleep.update({"on": on, "start": start, "end": end})
    state["sleep"] = sleep
    save_record(rec)
    return emit({"ok": True, "sleep": sleep}) or 0


# ------------------------------------------------------------- timeline
#
# These mirror what the Scheduler app does when a block is added to a day, so
# the app and the bar agree about statuses: scheduling an unfinished task moves
# it to "doing" and remembers the status it had, and removing the last block
# for it restores that status (the app does the restoring).

DAY_RE = re.compile(r"^\d{4}-\d{2}-\d{2}$")
NOTIFY_KINDS = ("task", "module")


def today_key():
    return datetime.now().strftime("%Y-%m-%d")


def schedule_cutoff(today=None):
    """Oldest day that can still hold blocks: one calendar month back."""
    now = datetime.strptime(today or today_key(), "%Y-%m-%d")
    year, month = (now.year, now.month - 1) if now.month > 1 else (now.year - 1, 12)
    day = min(now.day, calendar.monthrange(year, month)[1])  # Mar 31 -> Feb 28
    return "%04d-%02d-%02d" % (year, month, day)


def module_task_list(module, out=None):
    out = [] if out is None else out
    for task in module.get("tasks") or []:
        if isinstance(task, dict):
            out.append(task)
    for child in module.get("modules") or []:
        if isinstance(child, dict):
            module_task_list(child, out)
    return out


def project_task_list(project):
    out = [t for t in project.get("tasks") or [] if isinstance(t, dict)]
    for module in project.get("modules") or []:
        if isinstance(module, dict):
            module_task_list(module, out)
    return out


def resolve_schedulable(state, kind, ref):
    """Return (project, tasks) for the item a block would point at."""
    if kind == "project":
        project = find_project(state, ref)
        return (project, project_task_list(project)) if project else None
    if kind == "module":
        for project in state.get("projects", []):
            if isinstance(project, dict):
                module = find_module(project.get("modules"), ref)
                if module:
                    return project, module_task_list(module)
        return None
    if kind == "task":
        found = locate_task(state, ref)
        return (found[0], [found[1]]) if found else None
    return None


def mark_scheduled(tasks):
    changed = 0
    for task in tasks:
        if task.get("status") not in ("done", "doing"):
            task.setdefault("_schedulerPreviousStatus", task.get("status"))
            task["status"] = "doing"
            changed += 1
    return changed


def cmd_schedule_item(args):
    if len(args) < 5:
        return fail(
            "Schedule needs a day, a kind, an id, a start minute and a duration"
        )
    day, kind, ref = str(args[0]), str(args[1]), str(args[2])
    if not DAY_RE.match(day):
        return fail("Day must look like 2026-12-17")
    try:
        datetime.strptime(day, "%Y-%m-%d")
    except ValueError:
        return fail("That day does not exist")
    if kind not in ("task", "module", "project"):
        return fail("Only tasks, modules and projects can be scheduled")
    try:
        start = int(round(float(args[3])))
        dur = int(round(float(args[4]) / 5.0) * 5)
    except ValueError:
        return fail("Start and duration must be numbers")
    if day < schedule_cutoff():
        return fail(
            "Days older than one month are not kept, so nothing can be scheduled there."
        )
    dur = max(5, min(1440, dur))
    start = max(0, min(start, 1440 - dur))  # keep the block inside the day

    rec = load_record()
    state = normalize_state(rec["state"])
    hit = resolve_schedulable(state, kind, ref)
    if not hit:
        return fail("That %s no longer exists" % kind)
    project, tasks = hit
    if project.get("frozen"):
        return fail("This project is frozen. Unfreeze it to schedule it.")

    block = {"id": new_id(), "kind": kind, "ref": ref, "start": start, "dur": dur}
    alarms = state.get("alarms")
    if (
        isinstance(alarms, dict)
        and alarms.get("auto")
        and kind in NOTIFY_KINDS
        and (alarms.get("start") or alarms.get("end"))
    ):
        block["notify"] = {
            "start": bool(alarms.get("start")),
            "end": bool(alarms.get("end")),
        }
    blocks = state["sched"].get(day)
    if not isinstance(blocks, list):
        blocks = state["sched"][day] = []
    blocks.append(block)
    moved = mark_scheduled(tasks)
    save_record(rec)
    return (
        emit(
            {
                "ok": True,
                "id": block["id"],
                "day": day,
                "start": start,
                "dur": dur,
                "moved": moved,
            }
        )
        or 0
    )


def block_ident(block):
    """The id a block is known by. Older blocks have none, so the timeline
    falls back to kind-ref-start; the same recipe is used here."""
    if not isinstance(block, dict):
        return None
    if block.get("id"):
        return str(block["id"])
    try:
        start = int(max(0, min(1440, float(block.get("start")))))
    except (TypeError, ValueError):
        return None
    return "%s-%s-%d" % (block.get("kind"), block.get("ref"), start)


def find_block(state, day, ident):
    blocks = state["sched"].get(day)
    if not isinstance(blocks, list):
        return None, None
    for i, block in enumerate(blocks):
        if block_ident(block) == ident:
            return blocks, i
    return None, None


def scheduled_task_ids(state):
    """Ids of every task that some remaining block still points at."""
    ids = set()
    for blocks in state["sched"].values():
        if not isinstance(blocks, list):
            continue
        for block in blocks:
            if not isinstance(block, dict):
                continue
            hit = resolve_schedulable(state, block.get("kind"), block.get("ref"))
            if hit:
                ids.update(t.get("id") for t in hit[1])
    return ids


def restore_unscheduled(state, tasks):
    """Give back the status a task had before it was scheduled, once no block
    points at it any more. Tasks that were finished or changed by hand since
    are left alone."""
    still = scheduled_task_ids(state)
    restored = 0
    for task in tasks:
        if task.get("id") in still:
            continue
        if "_schedulerPreviousStatus" not in task:
            continue
        previous = task.pop("_schedulerPreviousStatus")
        if task.get("status") == "doing" and previous in ("todo", "doing", "done"):
            task["status"] = previous
            restored += 1
    return restored


def cmd_retarget_block(args):
    """retarget-block DAY BLOCK_ID KIND REF: point one timeline block at a more
    specific task, module or project, keeping its day, start and duration."""
    if len(args) < 4:
        return fail("Retarget needs a day, a block, a kind and an id")
    day, ident, kind, ref = str(args[0]), str(args[1]), str(args[2]), str(args[3])
    if not DAY_RE.match(day):
        return fail("Day must look like 2026-12-17")
    try:
        datetime.strptime(day, "%Y-%m-%d")
    except ValueError:
        return fail("That day does not exist")
    if kind not in ("task", "module", "project"):
        return fail("Only tasks, modules and projects can be scheduled")

    rec = load_record()
    state = normalize_state(rec["state"])
    blocks, index = find_block(state, day, ident)
    if blocks is None:
        return fail("That block is no longer on the timeline")
    block = blocks[index]
    old_hit = resolve_schedulable(state, block.get("kind"), block.get("ref"))
    if old_hit and old_hit[0].get("frozen"):
        return fail("This project is frozen. Unfreeze it to change its blocks.")
    hit = resolve_schedulable(state, kind, ref)
    if not hit:
        return fail("That %s no longer exists" % kind)
    if hit[0].get("frozen"):
        return fail("This project is frozen. Unfreeze it to schedule it.")

    block["kind"] = kind
    block["ref"] = ref
    if kind not in NOTIFY_KINDS:
        block.pop("notify", None)
    moved = mark_scheduled(hit[1])
    restored = restore_unscheduled(state, old_hit[1]) if old_hit else 0
    save_record(rec)
    return (
        emit(
            {
                "ok": True,
                "id": ident if block.get("id") else block_ident(block),
                "day": day,
                "kind": kind,
                "ref": ref,
                "start": block["start"],
                "dur": block["dur"],
                "moved": moved,
                "restored": restored,
            }
        )
        or 0
    )


def cmd_move_block(args):
    """move-block FROM_DAY BLOCK_ID TO_DAY START DUR: re-time and/or move one block."""
    if len(args) < 5:
        return fail(
            "Move needs a day, a block, a target day, a start minute and a duration"
        )
    src, ident, dst = str(args[0]), str(args[1]), str(args[2])
    for day in (src, dst):
        if not DAY_RE.match(day):
            return fail("Day must look like 2026-12-17")
        try:
            datetime.strptime(day, "%Y-%m-%d")
        except ValueError:
            return fail("That day does not exist")
    try:
        start = int(round(float(args[3])))
        dur = int(round(float(args[4]) / 5.0) * 5)
    except ValueError:
        return fail("Start and duration must be numbers")
    if dst < schedule_cutoff():
        return fail(
            "Days older than one month are not kept, so nothing can be moved there."
        )
    dur = max(5, min(1440, dur))
    start = max(0, min(start, 1440 - dur))

    rec = load_record()
    state = normalize_state(rec["state"])
    blocks, index = find_block(state, src, ident)
    if blocks is None:
        return fail("That block is no longer on the timeline")
    block = blocks[index]
    hit = resolve_schedulable(state, block.get("kind"), block.get("ref"))
    if hit and hit[0].get("frozen"):
        return fail("This project is frozen. Unfreeze it to move its blocks.")
    block["id"] = ident if block.get("id") else new_id()
    block["start"] = start
    block["dur"] = dur
    if dst != src:
        blocks.pop(index)
        target = state["sched"].get(dst)
        if not isinstance(target, list):
            target = state["sched"][dst] = []
        target.append(block)
        if not blocks:
            state["sched"].pop(src, None)
    save_record(rec)
    return (
        emit({"ok": True, "id": block["id"], "day": dst, "start": start, "dur": dur})
        or 0
    )


def cmd_remove_block(args):
    """remove-block DAY BLOCK_ID: take one block off the timeline (the item stays)."""
    if len(args) < 2:
        return fail("Remove needs a day and a block")
    day, ident = str(args[0]), str(args[1])
    if not DAY_RE.match(day):
        return fail("Day must look like 2026-12-17")
    rec = load_record()
    state = normalize_state(rec["state"])
    blocks, index = find_block(state, day, ident)
    if blocks is None:
        return fail("That block is no longer on the timeline")
    block = blocks.pop(index)
    if not blocks:
        state["sched"].pop(day, None)
    hit = resolve_schedulable(state, block.get("kind"), block.get("ref"))
    restored = restore_unscheduled(state, hit[1]) if hit else 0
    save_record(rec)
    return emit({"ok": True, "id": ident, "restored": restored}) or 0


def cmd_set_block_notify(args):
    """set-block-notify DAY BLOCK_ID 1|0 [START END]: turn the start and finish
    notifications of one timeline block on or off.

    With only the on/off flag both notifications follow it. Two more 1|0
    arguments set the start and the finish one by one. The flag is stored on
    the block as `notify: { start, end }`, the same shape the Scheduler app
    reads, so both always agree."""
    if len(args) < 3:
        return fail("Notifications need a day, a block and 1 or 0")
    day, ident, flag = str(args[0]), str(args[1]), str(args[2])
    if not DAY_RE.match(day):
        return fail("Day must look like 2026-12-17")
    if flag not in ("1", "0", "true", "false"):
        return fail("Say 1 to turn notifications on or 0 to turn them off")
    on = flag in ("1", "true")
    start_on = end_on = on
    if len(args) >= 5:
        start_on = str(args[3]) in ("1", "true")
        end_on = str(args[4]) in ("1", "true")
    rec = load_record()
    state = normalize_state(rec["state"])
    blocks, index = find_block(state, day, ident)
    if blocks is None:
        return fail("That block is no longer on the timeline")
    block = blocks[index]
    if block.get("kind") not in NOTIFY_KINDS:
        return fail("Only tasks and modules can notify")
    block["id"] = ident if block.get("id") else new_id()
    block["notify"] = {"start": bool(start_on), "end": bool(end_on)}
    save_record(rec)
    return emit({"ok": True, "id": block["id"], "notify": block["notify"]}) or 0


def cmd_clear_day(args):
    """clear-day DAY: take every block off one day of the timeline. The tasks,
    modules and projects stay; tasks that were only "doing" because they were
    scheduled go back to what they were, exactly as with remove-block."""
    if not args:
        return fail("Clear needs a day")
    day = str(args[0])
    if not DAY_RE.match(day):
        return fail("Day must look like 2026-12-17")
    try:
        datetime.strptime(day, "%Y-%m-%d")
    except ValueError:
        return fail("That day does not exist")
    rec = load_record()
    state = normalize_state(rec["state"])
    blocks = state["sched"].get(day)
    if not isinstance(blocks, list) or not blocks:
        return emit({"ok": True, "day": day, "removed": 0, "restored": 0}) or 0
    removed = [b for b in blocks if isinstance(b, dict)]
    state["sched"].pop(day, None)
    restored = 0
    for block in removed:
        hit = resolve_schedulable(state, block.get("kind"), block.get("ref"))
        if hit:
            restored += restore_unscheduled(state, hit[1])
    save_record(rec)
    return (
        emit({"ok": True, "day": day, "removed": len(removed), "restored": restored})
        or 0
    )


def check_day(value):
    day = str(value)
    if not DAY_RE.match(day):
        raise ValueError("Day must look like 2026-12-17")
    try:
        datetime.strptime(day, "%Y-%m-%d")
    except ValueError:
        raise ValueError("That day does not exist")
    return day


def cmd_box_add(args):
    """box-add DAY KIND ID: put a task, module or project into the day's storage.

    The item is only *for* that day; it has no time on the timeline and its
    status is left alone. Adding the same item twice is a no-op."""
    if len(args) < 3:
        return fail("Day storage needs a day, a kind and an id")
    try:
        day = check_day(args[0])
    except ValueError as exc:
        return fail(str(exc))
    kind, ref = str(args[1]), str(args[2])
    if kind not in ("task", "module", "project"):
        return fail("Only tasks, modules and projects can be stored")
    if day < today_key():
        return fail(
            "Day storage is for today and the days ahead, not for days that have passed."
        )
    rec = load_record()
    state = normalize_state(rec["state"])
    hit = resolve_schedulable(state, kind, ref)
    if not hit:
        return fail("That %s no longer exists" % kind)
    if hit[0].get("frozen"):
        return fail("This project is frozen. Unfreeze it to add its items to a day.")
    box = state.setdefault("dayBox", {})
    entries = box.get(day)
    if not isinstance(entries, list):
        entries = box[day] = []
    for entry in entries:
        if (
            isinstance(entry, dict)
            and entry.get("kind") == kind
            and entry.get("ref") == ref
        ):
            return (
                emit({"ok": True, "id": entry.get("id"), "day": day, "duplicate": True})
                or 0
            )
    entry = {"id": new_id(), "kind": kind, "ref": ref}
    entries.append(entry)
    save_record(rec)
    return emit({"ok": True, "id": entry["id"], "day": day, "duplicate": False}) or 0


def cmd_box_from_timeline(args):
    """box-from-timeline DAY BLOCK_ID: atomically move a scheduled item into that day's storage.

    If the item is already in storage, the existing entry is kept and the
    timeline block is still removed. Task status is restored only when no
    remaining timeline block refers to it, matching remove-block semantics.
    """
    if len(args) < 2:
        return fail("Moving to day storage needs a day and a timeline block")
    try:
        day = check_day(args[0])
    except ValueError as exc:
        return fail(str(exc))
    if day < today_key():
        return fail(
            "Day storage is for today and the days ahead, not for days that have passed."
        )

    ident = str(args[1])
    rec = load_record()
    state = normalize_state(rec["state"])
    blocks, index = find_block(state, day, ident)
    if blocks is None:
        return fail("That block is no longer on the timeline")

    block = blocks[index]
    kind, ref = str(block.get("kind") or ""), str(block.get("ref") or "")
    if kind not in ("task", "module", "project"):
        return fail("Only tasks, modules and projects can be stored")
    hit = resolve_schedulable(state, kind, ref)
    if not hit:
        return fail("That %s no longer exists" % kind)
    if hit[0].get("frozen"):
        return fail("This project is frozen. Unfreeze it to add its items to a day.")

    box = state.setdefault("dayBox", {})
    entries = box.get(day)
    if not isinstance(entries, list):
        entries = box[day] = []
    entry = next(
        (
            e
            for e in entries
            if isinstance(e, dict) and e.get("kind") == kind and e.get("ref") == ref
        ),
        None,
    )
    duplicate = entry is not None
    if not duplicate:
        entry = {"id": new_id(), "kind": kind, "ref": ref}
        entries.append(entry)

    # The storage insert and timeline removal share one save. A failure can
    # therefore never leave the item in both places or in neither place.
    blocks.pop(index)
    if not blocks:
        state["sched"].pop(day, None)
    restored = restore_unscheduled(state, hit[1])
    save_record(rec)
    return (
        emit(
            {
                "ok": True,
                "id": entry.get("id"),
                "blockId": ident,
                "day": day,
                "duplicate": duplicate,
                "restored": restored,
            }
        )
        or 0
    )


def cmd_box_remove(args):
    """box-remove DAY ENTRY_ID: take one entry out of the day's storage (the item stays)."""
    if len(args) < 2:
        return fail("Remove needs a day and an entry")
    try:
        day = check_day(args[0])
    except ValueError as exc:
        return fail(str(exc))
    ident = str(args[1])
    rec = load_record()
    state = normalize_state(rec["state"])
    box = state.get("dayBox")
    entries = box.get(day) if isinstance(box, dict) else None
    if not isinstance(entries, list):
        return fail("That item is no longer in this day")
    kept = [e for e in entries if not (isinstance(e, dict) and e.get("id") == ident)]
    if len(kept) == len(entries):
        return fail("That item is no longer in this day")
    if kept:
        box[day] = kept
    else:
        box.pop(day, None)
    save_record(rec)
    return emit({"ok": True, "id": ident, "day": day}) or 0


def cmd_box_clear(args):
    """box-clear DAY: empty the day's storage. The items themselves stay."""
    if not args:
        return fail("Clear needs a day")
    try:
        day = check_day(args[0])
    except ValueError as exc:
        return fail(str(exc))
    rec = load_record()
    state = normalize_state(rec["state"])
    box = state.get("dayBox")
    entries = box.pop(day, None) if isinstance(box, dict) else None
    removed = len(entries) if isinstance(entries, list) else 0
    if removed:
        save_record(rec)
    return emit({"ok": True, "day": day, "removed": removed}) or 0


def cmd_box_prune(args):
    """box-prune: forget the storage of every day that has passed.

    Safe to run any time; it writes only when there is something to drop."""
    rec = load_record()
    state = rec["state"]
    if not isinstance(state, dict):
        return emit({"ok": True, "removed": 0}) or 0
    removed = prune_past_day_box(state)
    if removed:
        save_record(rec)
    return emit({"ok": True, "removed": removed}) or 0


def cmd_set_sleep_open(args):
    if not args or str(args[0]) not in ("1", "0", "true", "false"):
        return fail("Say 1 to unfold the sleep hours or 0 to fold them")
    rec = load_record()
    state = normalize_state(rec["state"])
    sleep = dict(sleep_of(state))
    sleep["open"] = str(args[0]) in ("1", "true")
    state["sleep"] = sleep
    save_record(rec)
    return emit({"ok": True, "sleep": sleep}) or 0


# ------------------------------------------------------- backup / restore

# A backup is one JSON file in the Scheduler app's own export format:
#
#   {"app": "Scheduler", "formatVersion": 1, "exportedAt": "<ISO time, Z>",
#    "summary": {"projects", "activeProjects", "frozenProjects"},
#    "data": { ...the app state: projects, sched, sleep, alarms, ... }}
#
# Written with two-space indentation, exactly like the app's own export, so
# the same file can be restored here or imported by the Scheduler app.
# Older files made by this helper ({"format": "scheduler-backup", "record"})
# and a bare state.json are still accepted when restoring.
BACKUP_APP = "Scheduler"
BACKUP_VERSION = 1
LEGACY_BACKUP_FORMAT = "scheduler-backup"
MAX_BACKUP_BYTES = 64 * 1024 * 1024


def count_branch(owner):
    modules = tasks = 0
    tasks += len([t for t in owner.get("tasks") or [] if isinstance(t, dict)])
    for module in owner.get("modules") or []:
        if isinstance(module, dict):
            modules += 1
            m, t = count_branch(module)
            modules += m
            tasks += t
    return modules, tasks


def summarize(state):
    projects = [p for p in state.get("projects") or [] if isinstance(p, dict)]
    modules = tasks = 0
    for project in projects:
        m, t = count_branch(project)
        modules += m
        tasks += t
    blocks = sum(
        len(v) for v in (state.get("sched") or {}).values() if isinstance(v, list)
    )
    return {
        "projects": len(projects),
        "modules": modules,
        "tasks": tasks,
        "scheduled": blocks,
    }


def stamp():
    return datetime.now().strftime("%Y%m%d-%H%M%S")


def day_stamp():
    return datetime.now().strftime("%Y-%m-%d")


def unique_path(directory, stem):
    candidate = directory / (stem + ".json")
    n = 2
    while candidate.exists():
        candidate = directory / ("%s-%d.json" % (stem, n))
        n += 1
    return candidate


def iso_ms(moment):
    """2026-12-06T06:39:16.336Z, the way the Scheduler app writes it."""
    return moment.strftime("%Y-%m-%dT%H:%M:%S.") + "%03dZ" % (
        moment.microsecond // 1000
    )


def file_summary(state):
    projects = [p for p in state.get("projects") or [] if isinstance(p, dict)]
    frozen = sum(1 for p in projects if p.get("frozen") is True)
    return {
        "projects": len(projects),
        "activeProjects": len(projects) - frozen,
        "frozenProjects": frozen,
    }


def backup_text(state):
    """The exact text of a backup file for one app state."""
    data = {key: state[key] for key in sorted(state)}
    payload = {
        "app": BACKUP_APP,
        "formatVersion": BACKUP_VERSION,
        "exportedAt": iso_ms(datetime.now(timezone.utc)),
        "summary": file_summary(state),
        "data": data,
    }
    return json.dumps(payload, indent=2, ensure_ascii=False)


def write_backup(rec, directory, stem):
    directory.mkdir(parents=True, exist_ok=True)
    target = unique_path(directory, stem)
    tmp = directory / (".%s-%s.tmp" % (target.name, new_id()))
    with open(tmp, "w", encoding="utf-8") as handle:
        handle.write(backup_text(rec["state"]))
        handle.flush()
        os.fsync(handle.fileno())
    os.replace(tmp, target)
    return target


def read_backup_file(path):
    path = Path(path).expanduser()
    if not path.is_file():
        raise ValueError("Backup file not found")
    if path.stat().st_size > MAX_BACKUP_BYTES:
        raise ValueError("File is too large to be a Scheduler backup")
    try:
        data = json.loads(path.read_text(encoding="utf-8"))
    except (OSError, ValueError):
        raise ValueError("File is not valid JSON")
    if not isinstance(data, dict):
        raise ValueError("File is not a Scheduler backup")
    return data


def parse_backup(path):
    """Read a backup (or a raw state.json) and return a valid record."""
    return record_from_file(read_backup_file(path))


def record_from_file(data):
    if "app" in data and "data" in data:
        if data.get("app") != BACKUP_APP:
            raise ValueError("File is not a Scheduler backup")
        version = data.get("formatVersion")
        if (
            not isinstance(version, int)
            or isinstance(version, bool)
            or version > BACKUP_VERSION
        ):
            raise ValueError("Backup was made by a newer version")
        if not isinstance(data.get("data"), dict):
            raise ValueError("Backup has no Scheduler data")
        rec = {"state": data["data"]}
    elif data.get("format") == LEGACY_BACKUP_FORMAT:
        version = data.get("version")
        if not isinstance(version, int) or version > 1:
            raise ValueError("Backup was made by a newer version")
        rec = data.get("record")
    elif isinstance(data.get("state"), dict):
        rec = data
    elif isinstance(data.get("projects"), list):
        rec = {"state": data}
    else:
        raise ValueError("File is not a Scheduler backup")
    if not isinstance(rec, dict) or not isinstance(rec.get("state"), dict):
        raise ValueError("Backup has no Scheduler data")
    state = rec["state"]
    if not isinstance(state.get("projects"), list) or not all(
        isinstance(p, dict) for p in state["projects"]
    ):
        raise ValueError("Backup projects are damaged")
    if not isinstance(state.get("sched"), dict):
        raise ValueError("Backup schedule is damaged")
    return rec


def made_at_ms(data, path):
    """When a backup was made, in ms: from the file, else its age on disk."""
    stamp_text = (
        data.get("exportedAt") if isinstance(data.get("exportedAt"), str) else None
    )
    if stamp_text:
        try:
            moment = datetime.strptime(stamp_text, "%Y-%m-%dT%H:%M:%S.%fZ")
            return int(moment.replace(tzinfo=timezone.utc).timestamp() * 1000)
        except ValueError:
            pass
    legacy = data.get("createdAtMs")
    if isinstance(legacy, int):
        return legacy
    return int(path.stat().st_mtime * 1000)


def cmd_backup(args):
    directory = Path(args[0]).expanduser() if args and args[0].strip() else backup_dir()
    try:
        rec = load_record()
    except ValueError as exc:
        return fail(str(exc))
    target = write_backup(rec, directory, "scheduler-backup-" + day_stamp())
    return (
        emit({"ok": True, "path": str(target), "summary": summarize(rec["state"])}) or 0
    )


def cmd_list_backups(args):
    directory = Path(args[0]).expanduser() if args and args[0].strip() else backup_dir()
    found = []
    if directory.is_dir():
        # Only the newest files are opened: a backup can be several megabytes.
        candidates = []
        for path in directory.glob("*.json"):
            if path.name == "state.json":
                continue
            try:
                candidates.append((path.stat().st_mtime, path))
            except OSError:
                continue
        candidates.sort(key=lambda item: item[0], reverse=True)
        for _, path in candidates[:60]:
            try:
                meta = read_backup_file(path)
                rec = record_from_file(meta)
            except (ValueError, OSError):
                continue
            made = made_at_ms(meta, path)
            found.append(
                {
                    "name": path.name,
                    "path": str(path),
                    "createdAtMs": made,
                    "size": path.stat().st_size,
                    "auto": path.name.startswith("pre-restore-"),
                    "summary": summarize(rec["state"]),
                }
            )
    found.sort(key=lambda item: item["createdAtMs"], reverse=True)
    return emit({"ok": True, "dir": str(directory), "backups": found[:30]}) or 0


def cmd_restore(args):
    if not args or not args[0].strip():
        return fail("Choose a backup file")
    try:
        incoming = parse_backup(args[0])
    except ValueError as exc:
        return fail(str(exc))
    try:
        current = load_record()
    except ValueError:
        current = None
    safety = ""
    if current is not None and (
        state_path().exists() or summarize(current["state"])["projects"]
    ):
        safety = str(write_backup(current, backup_dir(), "pre-restore-" + stamp()))
    state = normalize_state(incoming["state"])
    floor = int(current.get("savedAt") or 0) + 1 if current else 0
    rec = {"savedAt": max(int(time.time() * 1000), floor), "state": state}
    save_record(rec)
    return emit({"ok": True, "safetyBackup": safety, "summary": summarize(state)}) or 0


def run_picker(folder):
    title = "Choose a folder" if folder else "Choose a backup file"
    start = str(Path.home()) + "/"
    if shutil.which("zenity"):
        cmd = ["zenity", "--file-selection", "--title=" + title, "--filename=" + start]
        if folder:
            cmd.insert(2, "--directory")
        else:
            cmd += ["--file-filter=Backups | *.json"]
    elif shutil.which("kdialog"):
        cmd = ["kdialog", "--title", title]
        cmd += (
            ["--getexistingdirectory", start]
            if folder
            else ["--getopenfilename", start, "*.json"]
        )
    elif shutil.which("yad"):
        cmd = ["yad", "--file", "--title=" + title, "--filename=" + start]
        if folder:
            cmd.insert(2, "--directory")
    else:
        return fail(
            "No file chooser found. Install zenity or kdialog, or type the path."
        )
    result = subprocess.run(cmd, capture_output=True, text=True)
    chosen = result.stdout.strip()
    if result.returncode != 0 or not chosen:
        return emit({"ok": False, "error": "cancelled"}) or 1
    return emit({"ok": True, "path": chosen.splitlines()[0]}) or 0


def cmd_pick_folder(_args):
    return run_picker(True)


def cmd_pick_file(_args):
    return run_picker(False)


def cmd_move_item(args):
    """move-item KIND ID TARGET_KIND TARGET_ID INDEX: grab one task or module
    and reorder it among the children of a project or module (or move it into
    another parent), keeping its identity, schedule and notifications."""
    if len(args) < 5:
        return fail("Move needs an item, a parent and a position")
    kind, ident = str(args[0]), str(args[1])
    target_kind, target_id = str(args[2]), str(args[3])
    if kind not in ("task", "module"):
        return fail("Only tasks and modules can be moved")
    if target_kind not in ("project", "module"):
        return fail("Items can only live in a project or a module")
    try:
        index = int(round(float(args[4])))
    except ValueError:
        return fail("Position must be a number")

    rec = load_record()
    state = normalize_state(rec["state"])
    src = locate_item_owner(state, kind, ident)
    if not src:
        return fail("That %s no longer exists" % kind)
    src_project, src_list, src_index, item = src
    if target_kind == "project":
        dst_project = find_project(state, target_id)
        dst = dst_project
    else:
        hit = find_module_anywhere(state, target_id)
        dst_project = hit[0] if hit else None
        dst = hit[3] if hit else None
    if dst is None:
        return fail("That %s no longer exists" % target_kind)
    if src_project.get("frozen") or dst_project.get("frozen"):
        return fail("This project is frozen. Unfreeze it to move items.")
    if kind == "module" and target_kind == "module":
        inside, _ = collect_branch_ids(item)
        if target_id in inside:
            return fail("A module cannot be moved inside itself")

    modules = dst.get("modules")
    if not isinstance(modules, list):
        modules = []
        dst["modules"] = modules
    tasks = dst.get("tasks")
    if not isinstance(tasks, list):
        tasks = []
        dst["tasks"] = tasks

    if kind == "module":
        pos = max(0, min(index, len(modules)))
        same = src_list is modules
        if same and src_index < pos:
            pos -= 1
        src_list.pop(src_index)
        pos = max(0, min(pos, len(modules)))
        modules.insert(pos, item)
        actual = pos
    else:
        base = len(modules)
        pos = max(0, min(index - base, len(tasks)))
        same = src_list is tasks
        if same and src_index < pos:
            pos -= 1
        src_list.pop(src_index)
        pos = max(0, min(pos, len(tasks)))
        tasks.insert(pos, item)
        actual = base + pos

    save_record(rec)
    return (
        emit(
            {
                "ok": True,
                "kind": kind,
                "id": ident,
                "parent": target_kind,
                "parentId": target_id,
                "index": actual,
            }
        )
        or 0
    )


COMMANDS = {
    "create-project": cmd_create_project,
    "move-item": cmd_move_item,
    "undo": cmd_undo,
    "cycle-task": cmd_cycle_task,
    "add-task": cmd_add_task,
    "add-module": cmd_add_module,
    "remove-task": cmd_remove_task,
    "remove-module": cmd_remove_module,
    "remove-project": cmd_remove_project,
    "update-item": cmd_update_item,
    "set-status": cmd_set_status,
    "bulk-set-status": cmd_bulk_set_status,
    "bulk-remove": cmd_bulk_remove,
    "get-settings": cmd_get_settings,
    "set-data-dir": cmd_set_data_dir,
    "set-backup-dir": cmd_set_backup_dir,
    "set-sleep": cmd_set_sleep,
    "set-sleep-open": cmd_set_sleep_open,
    "schedule-item": cmd_schedule_item,
    "retarget-block": cmd_retarget_block,
    "move-block": cmd_move_block,
    "remove-block": cmd_remove_block,
    "set-block-notify": cmd_set_block_notify,
    "clear-day": cmd_clear_day,
    "box-add": cmd_box_add,
    "box-from-timeline": cmd_box_from_timeline,
    "box-remove": cmd_box_remove,
    "box-clear": cmd_box_clear,
    "box-prune": cmd_box_prune,
    "backup": cmd_backup,
    "list-backups": cmd_list_backups,
    "restore": cmd_restore,
    "pick-folder": cmd_pick_folder,
    "pick-file": cmd_pick_file,
}


def main():
    if len(sys.argv) < 2 or sys.argv[1] not in COMMANDS:
        return fail("Unknown command")
    try:
        return COMMANDS[sys.argv[1]](sys.argv[2:]) or 0
    except ValueError as exc:
        return fail(str(exc))
    except OSError as exc:
        return fail("Could not write scheduler data: %s" % exc)


if __name__ == "__main__":
    sys.exit(main())
