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

Every command prints one JSON object.
"""

import json
import os
import re
import secrets
import string
import sys
import time
from pathlib import Path

COLORS = ["#5e6ad2", "#26b5ce", "#4cb782", "#f2994a", "#eb5757", "#a77be4"]
STATUS = ["todo", "doing", "done"]


def data_dir():
    override = os.environ.get("SCHEDULER_DATA_DIR")
    if override:
        return Path(override) / "data"
    base = os.environ.get("XDG_CONFIG_HOME") or str(Path.home() / ".config")
    return Path(base) / "Scheduler" / "data"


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
    state.setdefault("alarms", {"auto": False, "start": False, "end": True})
    state.setdefault("sidebarOpen", True)
    state.setdefault("gpuiRoadmapDone", True)
    return state


def save_record(rec):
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
    if target.exists():
        try:
            existing = json.loads(target.read_text())
            if isinstance(existing, dict):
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


def prune_schedule(state, module_ids, task_ids):
    """Drop scheduled blocks that pointed at removed modules/tasks."""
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
                if (block.get("kind") == "module" and ref in module_ids) or (
                    block.get("kind") == "task" and ref in task_ids
                ):
                    day_removed += 1
                    continue
            kept.append(block)
        if day_removed:
            sched[day_key] = kept
            removed += day_removed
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


COMMANDS = {
    "create-project": cmd_create_project,
    "cycle-task": cmd_cycle_task,
    "add-task": cmd_add_task,
    "add-module": cmd_add_module,
    "remove-task": cmd_remove_task,
    "remove-module": cmd_remove_module,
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
