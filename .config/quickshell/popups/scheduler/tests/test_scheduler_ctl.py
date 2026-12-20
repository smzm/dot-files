"""Tests for scheduler-ctl.py: data location, sleep hours, backup, restore."""

import importlib.util
import io
import json
import os
import tempfile
import unittest
from contextlib import redirect_stdout
from pathlib import Path
from unittest import mock

SCRIPT = Path(__file__).resolve().parents[1] / "scripts" / "scheduler-ctl.py"
spec = importlib.util.spec_from_file_location("scheduler_ctl", SCRIPT)
ctl = importlib.util.module_from_spec(spec)
spec.loader.exec_module(ctl)


def sample_state():
    return {
        "projects": [
            {
                "id": "p1",
                "name": "Alpha",
                "color": "#5e6ad2",
                "tasks": [{"id": "t0", "name": "Top task", "status": "todo"}],
                "modules": [
                    {
                        "id": "m1",
                        "name": "Mod",
                        "tasks": [{"id": "t1", "name": "Inner", "status": "done"}],
                        "modules": [
                            {"id": "m2", "name": "Sub", "tasks": [], "modules": []}
                        ],
                    }
                ],
            }
        ],
        "sched": {"2026-12-17": [{"kind": "task", "ref": "t1", "start": 540}]},
    }


class Base(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        root = Path(self.tmp.name)
        self.root = root
        self.env = mock.patch.dict(
            os.environ,
            {
                "XDG_CONFIG_HOME": str(root / "config"),
                "SCHEDULER_SHELL_SETTINGS": str(
                    root / "config" / "shell-settings.json"
                ),
            },
        )
        self.env.start()
        os.environ.pop("SCHEDULER_DATA_DIR", None)

    def tearDown(self):
        self.env.stop()
        self.tmp.cleanup()

    def run_cmd(self, name, *args):
        buf = io.StringIO()
        with redirect_stdout(buf):
            code = ctl.COMMANDS[name](list(args))
        return json.loads(buf.getvalue()), code

    def seed(self, state=None):
        rec = ctl.empty_record()
        rec["state"].update(state or sample_state())
        ctl.save_record(rec)
        return rec

    def state(self):
        return json.loads(ctl.state_path().read_text())["state"]


class DataLocationTests(Base):
    def test_default_location_when_nothing_is_set(self):
        out, _ = self.run_cmd("get-settings")
        self.assertFalse(out["customDataDir"])
        self.assertTrue(out["dataDir"].endswith("Scheduler/data"))

    def test_copy_moves_nothing_but_duplicates_state(self):
        self.seed()
        dest = self.root / "elsewhere"
        out, _ = self.run_cmd("set-data-dir", str(dest), "copy")
        self.assertTrue(out["ok"])
        self.assertGreaterEqual(out["copied"], 1)
        self.assertTrue((dest / "state.json").exists())
        self.assertEqual(ctl.data_dir(), dest.resolve())
        # The old copy is untouched.
        self.assertTrue(
            (self.root / "config" / "Scheduler" / "data" / "state.json").exists()
        )
        # Edits now land in the new folder.
        out, _ = self.run_cmd("create-project", "Beta", "", "#26b5ce")
        self.assertTrue(out["ok"])
        names = [
            p["name"]
            for p in json.loads((dest / "state.json").read_text())["state"]["projects"]
        ]
        self.assertIn("Beta", names)

    def test_move_removes_the_source(self):
        self.seed()
        old = ctl.data_dir()
        dest = self.root / "moved"
        out, _ = self.run_cmd("set-data-dir", str(dest), "move")
        self.assertTrue(out["ok"])
        self.assertTrue((dest / "state.json").exists())
        self.assertFalse((old / "state.json").exists())

    def test_copy_refuses_a_folder_that_already_has_data(self):
        self.seed()
        dest = self.root / "occupied"
        dest.mkdir()
        (dest / "state.json").write_text("{}")
        out, code = self.run_cmd("set-data-dir", str(dest), "copy")
        self.assertFalse(out["ok"])
        self.assertEqual(code, 1)
        self.assertFalse(ctl.settings_path().exists())

    def test_use_points_at_an_existing_folder(self):
        dest = self.root / "existing"
        dest.mkdir()
        out, _ = self.run_cmd("set-data-dir", str(dest), "use")
        self.assertTrue(out["ok"])
        self.assertEqual(ctl.data_dir(), dest.resolve())

    def test_reset_returns_to_default(self):
        dest = self.root / "x"
        self.run_cmd("set-data-dir", str(dest), "use")
        out, _ = self.run_cmd("set-data-dir", "", "use")
        self.assertTrue(out["ok"])
        self.assertTrue(str(ctl.data_dir()).endswith("Scheduler/data"))

    def test_relative_and_file_paths_are_rejected(self):
        with self.assertRaises(ValueError):
            ctl.check_folder("relative/path")
        f = self.root / "afile"
        f.write_text("x")
        with self.assertRaises(ValueError):
            ctl.check_folder(str(f))

    def test_backup_folder_setting(self):
        dest = self.root / "mybackups"
        out, _ = self.run_cmd("set-backup-dir", str(dest))
        self.assertTrue(out["ok"])
        self.assertEqual(ctl.backup_dir(), dest.resolve())
        out, _ = self.run_cmd("set-backup-dir", "")
        self.assertEqual(ctl.backup_dir(), ctl.data_dir() / "backups")


class SleepTests(Base):
    def test_set_sleep_keeps_the_open_flag(self):
        rec = ctl.empty_record()
        rec["state"]["sleep"] = {"on": True, "start": 0, "end": 7, "open": True}
        ctl.save_record(rec)
        out, _ = self.run_cmd("set-sleep", "1", "23", "6")
        self.assertTrue(out["ok"])
        saved = json.loads(ctl.state_path().read_text())["state"]["sleep"]
        self.assertEqual(saved, {"on": True, "start": 23, "end": 6, "open": True})

    def test_can_turn_it_off(self):
        out, _ = self.run_cmd("set-sleep", "0", "0", "7")
        self.assertFalse(out["sleep"]["on"])

    def test_rejects_bad_hours(self):
        for args in (("1", "24", "6"), ("1", "5", "5"), ("1", "x", "6"), ("1",)):
            out, code = self.run_cmd("set-sleep", *args)
            self.assertFalse(out["ok"], args)
            self.assertEqual(code, 1)


class BackupRestoreTests(Base):
    def test_backup_contains_everything_and_counts_it(self):
        self.seed()
        out, _ = self.run_cmd("backup")
        self.assertTrue(out["ok"])
        self.assertEqual(
            out["summary"], {"projects": 1, "modules": 2, "tasks": 2, "scheduled": 1}
        )
        data = json.loads(Path(out["path"]).read_text())
        self.assertEqual(data["app"], "Scheduler")
        self.assertEqual(data["formatVersion"], 1)
        self.assertEqual(data["data"]["projects"][0]["name"], "Alpha")
        self.assertIn("2026-12-17", data["data"]["sched"])

    def test_backup_file_has_the_scheduler_app_export_shape(self):
        self.seed()
        frozen = ctl.load_record()
        frozen["state"]["projects"].append(
            {"id": "p2", "name": "Old", "frozen": True, "tasks": [], "modules": []}
        )
        ctl.save_record(frozen)
        out, _ = self.run_cmd("backup")
        text = Path(out["path"]).read_text(encoding="utf-8")
        data = json.loads(text)
        self.assertEqual(
            list(data), ["app", "formatVersion", "exportedAt", "summary", "data"]
        )
        self.assertEqual(
            data["summary"], {"projects": 2, "activeProjects": 1, "frozenProjects": 1}
        )
        self.assertRegex(
            data["exportedAt"], r"^\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d\.\d{3}Z$"
        )
        self.assertEqual(list(data["data"]), sorted(data["data"]))
        # Two-space indentation, no trailing newline: same text the app writes.
        self.assertEqual(text, json.dumps(data, indent=2, ensure_ascii=False))
        self.assertRegex(
            Path(out["path"]).name, r"^scheduler-backup-\d{4}-\d\d-\d\d\.json$"
        )

    def test_two_backups_on_one_day_do_not_overwrite_each_other(self):
        self.seed()
        a, _ = self.run_cmd("backup")
        b, _ = self.run_cmd("backup")
        self.assertNotEqual(a["path"], b["path"])
        self.assertTrue(Path(a["path"]).exists() and Path(b["path"]).exists())

    def test_exported_file_restores_to_the_same_data(self):
        self.seed()
        before = json.loads(ctl.state_path().read_text())["state"]
        out, _ = self.run_cmd("backup")
        self.run_cmd("create-project", "Junk", "", "#26b5ce")
        self.run_cmd("restore", out["path"])
        after = json.loads(ctl.state_path().read_text())["state"]
        for key in ("projects", "sched", "sleep", "alarms"):
            self.assertEqual(after[key], before[key], key)

    def test_restore_accepts_the_older_helper_format(self):
        self.seed()
        record = ctl.load_record()
        legacy = self.root / "legacy.json"
        legacy.write_text(
            json.dumps(
                {
                    "format": "scheduler-backup",
                    "version": 1,
                    "createdAtMs": 1,
                    "record": record,
                }
            )
        )
        self.run_cmd("create-project", "Extra", "", "#26b5ce")
        out, _ = self.run_cmd("restore", str(legacy))
        self.assertTrue(out["ok"])
        names = [
            p["name"]
            for p in json.loads(ctl.state_path().read_text())["state"]["projects"]
        ]
        self.assertEqual(names, ["Alpha"])

    def test_restore_brings_back_deleted_data_and_makes_a_safety_copy(self):
        self.seed()
        backup, _ = self.run_cmd("backup")
        self.run_cmd("remove-module", "p1", "m1")
        self.run_cmd("create-project", "Junk", "", "#26b5ce")
        out, _ = self.run_cmd("restore", backup["path"])
        self.assertTrue(out["ok"])
        self.assertTrue(Path(out["safetyBackup"]).exists())
        self.assertIn("pre-restore-", out["safetyBackup"])
        state = json.loads(ctl.state_path().read_text())["state"]
        self.assertEqual([p["name"] for p in state["projects"]], ["Alpha"])
        self.assertEqual(state["projects"][0]["modules"][0]["id"], "m1")
        self.assertIn("2026-12-17", state["sched"])
        # The safety copy holds what was there before the restore.
        safety = json.loads(Path(out["safetyBackup"]).read_text())
        names = [p["name"] for p in safety["data"]["projects"]]
        self.assertIn("Junk", names)

    def test_restore_moves_the_timestamp_forward(self):
        self.seed()
        backup, _ = self.run_cmd("backup")
        before = json.loads(ctl.state_path().read_text())["savedAt"]
        self.run_cmd("restore", backup["path"])
        after = json.loads(ctl.state_path().read_text())["savedAt"]
        self.assertGreater(after, before)

    def test_restore_accepts_a_raw_state_file(self):
        self.seed()
        raw = self.root / "raw.json"
        raw.write_text(ctl.state_path().read_text())
        self.run_cmd("create-project", "Extra", "", "#26b5ce")
        out, _ = self.run_cmd("restore", str(raw))
        self.assertTrue(out["ok"])
        names = [
            p["name"]
            for p in json.loads(ctl.state_path().read_text())["state"]["projects"]
        ]
        self.assertEqual(names, ["Alpha"])

    def test_corrupt_and_foreign_files_change_nothing(self):
        self.seed()
        before = ctl.state_path().read_text()
        cases = {
            "garbage.json": "not json at all {",
            "list.json": "[1,2,3]",
            "foreign.json": json.dumps({"hello": "world"}),
            "newer.json": json.dumps(
                {"app": "Scheduler", "formatVersion": 99, "data": {}}
            ),
            "newer-legacy.json": json.dumps(
                {"format": "scheduler-backup", "version": 99, "record": {}}
            ),
            "otherapp.json": json.dumps(
                {
                    "app": "Notes",
                    "formatVersion": 1,
                    "data": {"projects": [], "sched": {}},
                }
            ),
            "nodata.json": json.dumps(
                {"app": "Scheduler", "formatVersion": 1, "data": []}
            ),
            "baddata.json": json.dumps(
                {
                    "app": "Scheduler",
                    "formatVersion": 1,
                    "data": {"projects": "nope", "sched": {}},
                }
            ),
            "badprojects.json": json.dumps(
                {"state": {"projects": "nope", "sched": {}}}
            ),
            "badsched.json": json.dumps({"state": {"projects": [], "sched": []}}),
        }
        for name, text in cases.items():
            path = self.root / name
            path.write_text(text)
            out, code = self.run_cmd("restore", str(path))
            self.assertFalse(out["ok"], name)
            self.assertEqual(code, 1, name)
        out, _ = self.run_cmd("restore", str(self.root / "missing.json"))
        self.assertFalse(out["ok"])
        self.assertEqual(ctl.state_path().read_text(), before)

    def test_list_backups_is_newest_first_and_skips_junk(self):
        self.seed()
        a, _ = self.run_cmd("backup")
        b = ctl.write_backup(ctl.load_record(), ctl.backup_dir(), "pre-restore-test")
        data = json.loads(b.read_text())
        data["exportedAt"] = "2999-01-01T00:00:00.000Z"
        b.write_text(json.dumps(data))
        (ctl.backup_dir() / "junk.json").write_text("nope")
        out, _ = self.run_cmd("list-backups")
        names = [x["name"] for x in out["backups"]]
        self.assertEqual(names[0], "pre-restore-test.json")
        self.assertEqual(len(names), 2)
        self.assertTrue(out["backups"][0]["auto"])
        self.assertFalse(out["backups"][1]["auto"])

    def test_backup_of_empty_data_still_works(self):
        out, _ = self.run_cmd("backup")
        self.assertTrue(out["ok"])
        self.assertEqual(out["summary"]["projects"], 0)

    def test_backup_in_a_chosen_folder(self):
        self.seed()
        dest = self.root / "usb"
        out, _ = self.run_cmd("backup", str(dest))
        self.assertTrue(Path(out["path"]).parent == dest)


class PickerTests(Base):
    def test_no_chooser_gives_a_clear_error(self):
        with mock.patch.object(ctl.shutil, "which", return_value=None):
            out, code = self.run_cmd("pick-folder")
        self.assertFalse(out["ok"])
        self.assertIn("zenity", out["error"])

    def test_cancel_is_reported(self):
        done = mock.Mock(returncode=1, stdout="")
        with (
            mock.patch.object(
                ctl.shutil,
                "which",
                side_effect=lambda n: "/x" if n == "zenity" else None,
            ),
            mock.patch.object(ctl.subprocess, "run", return_value=done),
        ):
            out, _ = self.run_cmd("pick-file")
        self.assertEqual(out["error"], "cancelled")

    def test_chosen_path_is_returned(self):
        done = mock.Mock(returncode=0, stdout="/home/me/folder\n")
        with (
            mock.patch.object(
                ctl.shutil,
                "which",
                side_effect=lambda n: "/x" if n == "zenity" else None,
            ),
            mock.patch.object(ctl.subprocess, "run", return_value=done),
        ):
            out, _ = self.run_cmd("pick-folder")
        self.assertEqual(out["path"], "/home/me/folder")


class ScheduleItemTests(Base):
    DAY = "2026-12-17"

    def setUp(self):
        super().setUp()
        self.today = mock.patch.object(ctl, "today_key", return_value=self.DAY)
        self.today.start()

    def tearDown(self):
        self.today.stop()
        super().tearDown()

    def state(self):
        return json.loads(ctl.state_path().read_text())["state"]

    def test_schedules_a_task_and_moves_it_to_doing(self):
        self.seed()
        out, code = self.run_cmd("schedule-item", self.DAY, "task", "t0", "570", "45")
        self.assertTrue(out["ok"])
        self.assertEqual((out["start"], out["dur"], out["moved"]), (570, 45, 1))
        blocks = self.state()["sched"][self.DAY]
        self.assertEqual(blocks[-1]["ref"], "t0")
        self.assertEqual(blocks[-1]["kind"], "task")
        task = self.state()["projects"][0]["tasks"][0]
        self.assertEqual(task["status"], "doing")
        self.assertEqual(task["_schedulerPreviousStatus"], "todo")

    def test_done_tasks_keep_their_status(self):
        self.seed()
        out, _ = self.run_cmd("schedule-item", self.DAY, "task", "t1", "540", "60")
        self.assertEqual(out["moved"], 0)
        status = self.state()["projects"][0]["modules"][0]["tasks"][0]["status"]
        self.assertEqual(status, "done")

    def test_module_and_project_cover_their_tasks(self):
        self.seed()
        out, _ = self.run_cmd("schedule-item", self.DAY, "project", "p1", "600", "60")
        self.assertEqual(out["moved"], 1)  # t0 only; t1 is done
        out, _ = self.run_cmd("schedule-item", self.DAY, "module", "m2", "720", "60")
        self.assertTrue(out["ok"])

    def test_start_is_clamped_so_the_block_stays_in_the_day(self):
        self.seed()
        out, _ = self.run_cmd("schedule-item", self.DAY, "task", "t0", "1430", "60")
        self.assertEqual(out["start"], 1380)
        out, _ = self.run_cmd("schedule-item", self.DAY, "task", "t0", "-30", "7")
        self.assertEqual((out["start"], out["dur"]), (0, 5))

    def test_alarm_defaults_apply_to_tasks_and_modules_only(self):
        rec = self.seed()
        rec["state"]["alarms"] = {"auto": True, "start": False, "end": True}
        ctl.save_record(rec)
        self.run_cmd("schedule-item", self.DAY, "task", "t0", "540", "30")
        self.run_cmd("schedule-item", self.DAY, "project", "p1", "600", "30")
        blocks = self.state()["sched"][self.DAY]
        self.assertEqual(blocks[-2]["notify"], {"start": False, "end": True})
        self.assertNotIn("notify", blocks[-1])

    def test_rejects_bad_input(self):
        self.seed()
        cases = [
            ("not-a-day", "task", "t0", "540", "30"),
            ("2026-02-31", "task", "t0", "540", "30"),
            (self.DAY, "alarm", "t0", "540", "30"),
            (self.DAY, "task", "missing", "540", "30"),
            (self.DAY, "task", "t0", "soon", "30"),
            (self.DAY, "task", "t0"),
        ]
        for args in cases:
            out, code = self.run_cmd("schedule-item", *args)
            self.assertFalse(out["ok"], args)
            self.assertEqual(code, 1)
        # nothing was written: only the seeded block is there
        self.assertEqual(len(self.state()["sched"][self.DAY]), 1)

    def test_frozen_projects_cannot_be_scheduled(self):
        rec = self.seed()
        rec["state"]["projects"][0]["frozen"] = True
        ctl.save_record(rec)
        out, _ = self.run_cmd("schedule-item", self.DAY, "task", "t0", "540", "30")
        self.assertFalse(out["ok"])
        self.assertIn("frozen", out["error"])

    def test_days_older_than_a_month_are_refused(self):
        self.seed()
        self.assertEqual(ctl.schedule_cutoff("2026-12-17"), "2026-11-17")
        self.assertEqual(ctl.schedule_cutoff("2026-03-31"), "2026-02-28")
        self.assertEqual(ctl.schedule_cutoff("2026-01-15"), "2025-12-15")
        out, _ = self.run_cmd("schedule-item", "2026-11-16", "task", "t0", "540", "30")
        self.assertFalse(out["ok"])
        out, _ = self.run_cmd("schedule-item", "2026-11-17", "task", "t0", "540", "30")
        self.assertTrue(out["ok"])
        out, _ = self.run_cmd("schedule-item", "2027-06-01", "task", "t0", "540", "30")
        self.assertTrue(out["ok"])


class RetargetBlockTests(Base):
    DAY = "2026-12-17"

    def setUp(self):
        super().setUp()
        self.today = mock.patch.object(ctl, "today_key", return_value=self.DAY)
        self.today.start()

    def tearDown(self):
        self.today.stop()
        super().tearDown()

    def state(self):
        return json.loads(ctl.state_path().read_text())["state"]

    def schedule(self, kind="project", ref="p1", start="600", dur="60"):
        out, _ = self.run_cmd("schedule-item", self.DAY, kind, ref, start, dur)
        self.assertTrue(out["ok"])
        return out["id"]

    def test_refines_a_project_block_into_a_module_and_a_task(self):
        self.seed()
        bid = self.schedule("project", "p1", "600", "90")
        out, _ = self.run_cmd("retarget-block", self.DAY, bid, "module", "m1")
        self.assertTrue(out["ok"])
        block = self.state()["sched"][self.DAY][-1]
        self.assertEqual(
            (block["id"], block["kind"], block["ref"]), (bid, "module", "m1")
        )
        self.assertEqual((block["start"], block["dur"]), (600, 90))
        out, _ = self.run_cmd("retarget-block", self.DAY, bid, "task", "t1")
        self.assertTrue(out["ok"])
        block = self.state()["sched"][self.DAY][-1]
        self.assertEqual((block["kind"], block["ref"]), ("task", "t1"))

    def test_updates_task_status_and_notifications(self):
        rec = self.seed()
        rec["state"]["alarms"] = {"auto": True, "start": True, "end": True}
        ctl.save_record(rec)
        bid = self.schedule("module", "m2")
        # Refining a module with no tasks to a task starts that task and keeps
        # its notifications.
        out, _ = self.run_cmd("retarget-block", self.DAY, bid, "task", "t0")
        self.assertTrue(out["ok"])
        self.assertEqual(out["moved"], 1)
        block = self.state()["sched"][self.DAY][-1]
        self.assertEqual(block["notify"], {"start": True, "end": True})
        self.assertEqual(self.state()["projects"][0]["tasks"][0]["status"], "doing")
        # Refining back to a taskless module restores the task's old status.
        out, _ = self.run_cmd("retarget-block", self.DAY, bid, "module", "m2")
        self.assertTrue(out["ok"])
        self.assertEqual(out["restored"], 1)
        self.assertEqual(self.state()["projects"][0]["tasks"][0]["status"], "todo")
        # Projects cannot notify, so switching to one drops the alarm flags.
        out, _ = self.run_cmd("retarget-block", self.DAY, bid, "project", "p1")
        self.assertTrue(out["ok"])
        self.assertNotIn("notify", self.state()["sched"][self.DAY][-1])

    def test_rejects_bad_input_and_frozen_projects(self):
        self.seed()
        bid = self.schedule("project", "p1")
        cases = [
            ("not-a-day", bid, "module", "m1"),
            ("2026-02-31", bid, "module", "m1"),
            (self.DAY, "ghost", "module", "m1"),
            (self.DAY, bid, "alarm", "m1"),
            (self.DAY, bid, "module", "missing"),
            (self.DAY, bid, "module"),
        ]
        for args in cases:
            out, code = self.run_cmd("retarget-block", *args)
            self.assertFalse(out["ok"], args)
            self.assertEqual(code, 1)
        block = self.state()["sched"][self.DAY][-1]
        self.assertEqual((block["kind"], block["ref"]), ("project", "p1"))
        rec = self.seed()
        rec["state"]["projects"][0]["frozen"] = True
        rec["state"]["sched"][self.DAY].append(
            {"id": "b1", "kind": "project", "ref": "p1", "start": 600, "dur": 60}
        )
        ctl.save_record(rec)
        out, _ = self.run_cmd("retarget-block", self.DAY, "b1", "module", "m1")
        self.assertFalse(out["ok"])
        self.assertIn("frozen", out["error"])

    def test_can_refine_to_a_task_under_a_module_with_no_direct_tasks(self):
        deep = {
            "projects": [
                {
                    "id": "p1",
                    "name": "Alpha",
                    "color": "#5e6ad2",
                    "tasks": [],
                    "modules": [
                        {
                            "id": "mA",
                            "name": "Taskless",
                            "tasks": [],
                            "modules": [
                                {
                                    "id": "mB",
                                    "name": "Leaf",
                                    "tasks": [
                                        {
                                            "id": "tDeep",
                                            "name": "Deep",
                                            "status": "todo",
                                        }
                                    ],
                                    "modules": [],
                                }
                            ],
                        }
                    ],
                }
            ],
            "sched": {},
        }
        self.seed(deep)
        bid = self.schedule("project", "p1")
        out, _ = self.run_cmd("retarget-block", self.DAY, bid, "task", "tDeep")
        self.assertTrue(out["ok"], out)
        block = self.state()["sched"][self.DAY][-1]
        self.assertEqual(
            (block["kind"], block["ref"], block["start"], block["dur"]),
            ("task", "tDeep", 600, 60),
        )
        # Scheduling the same nested task directly works too.
        out, _ = self.run_cmd("schedule-item", self.DAY, "task", "tDeep", "720", "30")
        self.assertTrue(out["ok"], out)


class MoveAndRemoveBlockTests(Base):
    DAY = "2026-12-17"

    def setUp(self):
        super().setUp()
        self.today = mock.patch.object(ctl, "today_key", return_value=self.DAY)
        self.today.start()

    def tearDown(self):
        self.today.stop()
        super().tearDown()

    def state(self):
        return json.loads(ctl.state_path().read_text())["state"]

    def schedule(self, task="t0", start="540", dur="60", day=None):
        out, _ = self.run_cmd(
            "schedule-item", day or self.DAY, "task", task, start, dur
        )
        self.assertTrue(out["ok"])
        return out["id"]

    def test_retimes_a_block_in_place(self):
        self.seed()
        bid = self.schedule()
        out, _ = self.run_cmd("move-block", self.DAY, bid, self.DAY, "600", "47")
        self.assertTrue(out["ok"])
        block = self.state()["sched"][self.DAY][-1]
        self.assertEqual((block["id"], block["start"], block["dur"]), (bid, 600, 45))

    def test_moves_a_block_to_another_day(self):
        self.seed()
        bid = self.schedule()
        out, _ = self.run_cmd("move-block", self.DAY, bid, "2026-12-18", "480", "30")
        self.assertTrue(out["ok"])
        sched = self.state()["sched"]
        self.assertNotIn(bid, [b.get("id") for b in sched[self.DAY]])
        moved = [b for b in sched["2026-12-18"] if b["id"] == bid][0]
        self.assertEqual((moved["start"], moved["dur"]), (480, 30))

    def test_an_emptied_day_is_dropped(self):
        rec = self.seed({"projects": sample_state()["projects"], "sched": {}})
        bid = self.schedule()
        self.run_cmd("move-block", self.DAY, bid, "2026-12-18", "480", "30")
        self.assertNotIn(self.DAY, self.state()["sched"])

    def test_clamps_inside_the_day_and_refuses_old_days(self):
        self.seed()
        bid = self.schedule()
        out, _ = self.run_cmd("move-block", self.DAY, bid, self.DAY, "1430", "60")
        self.assertEqual((out["start"], out["dur"]), (1380, 60))
        out, _ = self.run_cmd("move-block", self.DAY, bid, "2026-11-16", "540", "60")
        self.assertFalse(out["ok"])
        out, _ = self.run_cmd("move-block", self.DAY, "nope", self.DAY, "540", "60")
        self.assertFalse(out["ok"])

    def test_old_blocks_without_an_id_can_still_be_moved(self):
        self.seed()  # the sample block for t1 has no id
        legacy = "task-t1-540"
        out, _ = self.run_cmd("move-block", self.DAY, legacy, self.DAY, "600", "30")
        self.assertTrue(out["ok"])
        block = self.state()["sched"][self.DAY][0]
        self.assertEqual((block["start"], block["dur"]), (600, 30))
        self.assertTrue(block["id"])

    def test_removing_a_block_restores_the_earlier_status(self):
        self.seed()
        bid = self.schedule()
        task = self.state()["projects"][0]["tasks"][0]
        self.assertEqual(task["status"], "doing")
        out, _ = self.run_cmd("remove-block", self.DAY, bid)
        self.assertTrue(out["ok"])
        task = self.state()["projects"][0]["tasks"][0]
        self.assertEqual(task["status"], "todo")
        self.assertNotIn("_schedulerPreviousStatus", task)

    def test_status_stays_while_another_block_still_points_at_the_task(self):
        self.seed()
        first = self.schedule(start="540")
        self.schedule(start="720")
        self.run_cmd("remove-block", self.DAY, first)
        task = self.state()["projects"][0]["tasks"][0]
        self.assertEqual(task["status"], "doing")

    def test_a_finished_task_is_not_reset_by_removal(self):
        self.seed()
        bid = self.schedule()
        self.run_cmd("set-status", "task", "t0", "done")
        self.run_cmd("remove-block", self.DAY, bid)
        task = self.state()["projects"][0]["tasks"][0]
        self.assertEqual(task["status"], "done")

    def test_remove_reports_a_missing_block(self):
        self.seed()
        out, code = self.run_cmd("remove-block", self.DAY, "ghost")
        self.assertFalse(out["ok"])
        self.assertEqual(code, 1)


class BlockNotifyAndClearDayTests(MoveAndRemoveBlockTests):
    """Per-block notification switch and "remove everything from this day"."""

    # Inherit only the helpers, not the move/remove tests themselves.
    test_retimes_a_block_in_place = None
    test_moves_a_block_to_another_day = None
    test_an_emptied_day_is_dropped = None
    test_clamps_inside_the_day_and_refuses_old_days = None
    test_old_blocks_without_an_id_can_still_be_moved = None
    test_removing_a_block_restores_the_earlier_status = None
    test_status_stays_while_another_block_still_points_at_the_task = None
    test_a_finished_task_is_not_reset_by_removal = None
    test_remove_reports_a_missing_block = None

    def test_notify_on_sets_start_and_end(self):
        self.seed()
        bid = self.schedule()
        out, _ = self.run_cmd("set-block-notify", self.DAY, bid, "1")
        self.assertTrue(out["ok"])
        self.assertEqual(out["notify"], {"start": True, "end": True})
        block = self.state()["sched"][self.DAY][-1]
        self.assertEqual(block["notify"], {"start": True, "end": True})

    def test_notify_off_clears_both(self):
        self.seed()
        bid = self.schedule()
        self.run_cmd("set-block-notify", self.DAY, bid, "1")
        out, _ = self.run_cmd("set-block-notify", self.DAY, bid, "0")
        self.assertTrue(out["ok"])
        block = self.state()["sched"][self.DAY][-1]
        self.assertEqual(block["notify"], {"start": False, "end": False})

    def test_notify_can_set_start_and_end_separately(self):
        self.seed()
        bid = self.schedule()
        self.run_cmd("set-block-notify", self.DAY, bid, "1", "1", "0")
        block = self.state()["sched"][self.DAY][-1]
        self.assertEqual(block["notify"], {"start": True, "end": False})

    def test_notify_survives_a_move(self):
        self.seed()
        bid = self.schedule()
        self.run_cmd("set-block-notify", self.DAY, bid, "1")
        self.run_cmd("move-block", self.DAY, bid, "2026-12-18", "480", "30")
        moved = [b for b in self.state()["sched"]["2026-12-18"] if b["id"] == bid][0]
        self.assertEqual(moved["notify"], {"start": True, "end": True})

    def test_notify_works_on_a_legacy_block_without_an_id(self):
        self.seed()  # the sample block for t1 has no id
        out, _ = self.run_cmd("set-block-notify", self.DAY, "task-t1-540", "1")
        self.assertTrue(out["ok"])
        block = self.state()["sched"][self.DAY][0]
        self.assertTrue(block["id"])
        self.assertEqual(block["notify"], {"start": True, "end": True})

    def test_notify_refuses_projects_missing_blocks_and_bad_flags(self):
        self.seed()
        out, _ = self.run_cmd("schedule-item", self.DAY, "project", "p1", "600", "60")
        pid = out["id"]
        out, code = self.run_cmd("set-block-notify", self.DAY, pid, "1")
        self.assertFalse(out["ok"])
        self.assertEqual(code, 1)
        out, _ = self.run_cmd("set-block-notify", self.DAY, "ghost", "1")
        self.assertFalse(out["ok"])
        bid = self.schedule()
        out, _ = self.run_cmd("set-block-notify", self.DAY, bid, "maybe")
        self.assertFalse(out["ok"])
        out, _ = self.run_cmd("set-block-notify", "tomorrow", bid, "1")
        self.assertFalse(out["ok"])

    def test_clear_day_removes_every_block_and_drops_the_day(self):
        self.seed()
        self.schedule(start="540")
        self.schedule(start="720")
        self.assertEqual(len(self.state()["sched"][self.DAY]), 3)  # + the sample block
        out, _ = self.run_cmd("clear-day", self.DAY)
        self.assertTrue(out["ok"])
        self.assertEqual(out["removed"], 3)
        self.assertNotIn(self.DAY, self.state()["sched"])

    def test_clear_day_keeps_the_items_and_restores_their_status(self):
        self.seed()
        self.schedule(start="540")
        self.schedule(start="720")
        out, _ = self.run_cmd("clear-day", self.DAY)
        self.assertGreaterEqual(out["restored"], 1)
        state = self.state()
        task = state["projects"][0]["tasks"][0]
        self.assertEqual(task["status"], "todo")
        self.assertNotIn("_schedulerPreviousStatus", task)
        self.assertEqual(state["projects"][0]["modules"][0]["tasks"][0]["id"], "t1")

    def test_clear_day_leaves_other_days_alone(self):
        self.seed()
        bid = self.schedule(day="2026-12-18")
        self.run_cmd("clear-day", self.DAY)
        self.assertEqual([b["id"] for b in self.state()["sched"]["2026-12-18"]], [bid])

    def test_clear_day_on_an_empty_day_is_a_quiet_success(self):
        self.seed()
        out, code = self.run_cmd("clear-day", "2026-12-25")
        self.assertTrue(out["ok"])
        self.assertEqual(out["removed"], 0)
        self.assertEqual(code, 0)

    def test_clear_day_rejects_a_bad_day(self):
        self.seed()
        out, code = self.run_cmd("clear-day", "2026-02-31")
        self.assertFalse(out["ok"])
        self.assertEqual(code, 1)
        out, _ = self.run_cmd("clear-day", "soon")
        self.assertFalse(out["ok"])


class SleepOpenTests(Base):
    def test_open_flag_toggles_and_keeps_the_hours(self):
        rec = self.seed()
        rec["state"]["sleep"] = {"on": True, "start": 23, "end": 6, "open": False}
        ctl.save_record(rec)
        out, _ = self.run_cmd("set-sleep-open", "1")
        self.assertEqual(
            out["sleep"], {"on": True, "start": 23, "end": 6, "open": True}
        )
        out, _ = self.run_cmd("set-sleep-open", "0")
        self.assertFalse(out["sleep"]["open"])
        saved = json.loads(ctl.state_path().read_text())["state"]["sleep"]
        self.assertEqual((saved["start"], saved["end"], saved["open"]), (23, 6, False))

    def test_rejects_a_missing_or_odd_value(self):
        self.seed()
        for args in ((), ("maybe",)):
            out, code = self.run_cmd("set-sleep-open", *args)
            self.assertFalse(out["ok"])
            self.assertEqual(code, 1)


class ItemActionTests(Base):
    """Update, status change and (bulk) removal behind the item menu."""

    def state(self):
        return json.loads(ctl.state_path().read_text())["state"]

    def seed_rich(self):
        state = sample_state()
        state["projects"].append(
            {
                "id": "p2",
                "name": "Beta",
                "color": "#26b5ce",
                "tasks": [{"id": "t9", "name": "Beta task", "status": "todo"}],
                "modules": [],
            }
        )
        state["projects"].append(
            {
                "id": "p3",
                "name": "Cold",
                "frozen": True,
                "tasks": [{"id": "t8", "name": "Frozen task", "status": "todo"}],
                "modules": [],
            }
        )
        state["sched"] = {
            "2026-12-17": [
                {"id": "b1", "kind": "task", "ref": "t1", "start": 540, "dur": 60},
                {"id": "b2", "kind": "module", "ref": "m1", "start": 600, "dur": 60},
                {"id": "b3", "kind": "project", "ref": "p2", "start": 700, "dur": 60},
                {"id": "b4", "kind": "task", "ref": "t0", "start": 800, "dur": 30},
            ]
        }
        self.seed(state)

    def blocks(self):
        return [b["id"] for v in self.state()["sched"].values() for b in v]

    # ---- update-item

    def test_update_renames_and_redescribes_each_kind(self):
        self.seed_rich()
        out, _ = self.run_cmd(
            "update-item", "project", "p1", "  Alpha   2 ", "New  desc"
        )
        self.assertTrue(out["ok"])
        out, _ = self.run_cmd("update-item", "module", "m2", "Sub renamed", "")
        self.assertTrue(out["ok"])
        out, _ = self.run_cmd("update-item", "task", "t1", "Inner 2", "details", "47")
        self.assertTrue(out["ok"])
        st = self.state()["projects"][0]
        self.assertEqual((st["name"], st["desc"]), ("Alpha 2", "New desc"))
        self.assertEqual(st["modules"][0]["modules"][0]["name"], "Sub renamed")
        task = st["modules"][0]["tasks"][0]
        self.assertEqual(
            (task["name"], task["desc"], task["duration"]), ("Inner 2", "details", 45)
        )

    def test_update_needs_a_name_and_a_live_unfrozen_item(self):
        self.seed_rich()
        for args in (
            ("task", "t1", "   "),
            ("task", "nope", "x"),
            ("task", "t8", "x"),
            ("deck", "t1", "x"),
        ):
            out, code = self.run_cmd("update-item", *args)
            self.assertFalse(out["ok"], args)
            self.assertEqual(code, 1)
        self.assertEqual(self.state()["projects"][2]["tasks"][0]["name"], "Frozen task")

    def test_update_without_description_keeps_the_old_one(self):
        self.seed_rich()
        self.run_cmd("update-item", "task", "t1", "A", "keep me")
        self.run_cmd("update-item", "task", "t1", "B")
        task = self.state()["projects"][0]["modules"][0]["tasks"][0]
        self.assertEqual((task["name"], task["desc"]), ("B", "keep me"))

    def test_update_changes_a_project_or_module_colour(self):
        self.seed_rich()
        out, _ = self.run_cmd(
            "update-item", "project", "p1", "Alpha", "desc", "", "#A1B2C3"
        )
        self.assertTrue(out["ok"])
        self.assertEqual(out["color"], "#a1b2c3")
        self.assertEqual(self.state()["projects"][0]["color"], "#a1b2c3")
        # The short form (colour right after the description) works too.
        out, _ = self.run_cmd(
            "update-item", "project", "p1", "Alpha", "desc", "#123456"
        )
        self.assertTrue(out["ok"])
        self.assertEqual(self.state()["projects"][0]["color"], "#123456")
        out, _ = self.run_cmd("update-item", "module", "m1", "Mod", "", "", "#ff00aa")
        self.assertTrue(out["ok"])
        self.assertEqual(self.state()["projects"][0]["modules"][0]["color"], "#ff00aa")
        # A colour that is not #RRGGBB is refused and changes nothing.
        out, code = self.run_cmd(
            "update-item", "project", "p1", "Alpha", "desc", "", "blue"
        )
        self.assertFalse(out["ok"])
        self.assertEqual(code, 1)
        self.assertEqual(self.state()["projects"][0]["color"], "#123456")

    # ---- set-status

    def test_set_status_on_a_task(self):
        self.seed_rich()
        out, _ = self.run_cmd("set-status", "task", "t0", "doing")
        self.assertEqual((out["ok"], out["changed"]), (True, 1))
        self.assertEqual(self.state()["projects"][0]["tasks"][0]["status"], "doing")

    def test_set_status_on_a_module_covers_nested_tasks(self):
        self.seed_rich()
        out, _ = self.run_cmd("set-status", "module", "m1", "todo")
        self.assertTrue(out["ok"])
        self.assertEqual(
            self.state()["projects"][0]["modules"][0]["tasks"][0]["status"], "todo"
        )

    def test_set_status_forgets_the_pre_schedule_status(self):
        self.seed_rich()
        state = self.state()
        state["projects"][0]["tasks"][0]["_schedulerPreviousStatus"] = "todo"
        self.seed(state)
        self.run_cmd("set-status", "task", "t0", "done")
        task = self.state()["projects"][0]["tasks"][0]
        self.assertEqual(task["status"], "done")
        self.assertNotIn("_schedulerPreviousStatus", task)

    def test_set_status_rejects_bad_input_and_frozen_projects(self):
        self.seed_rich()
        for args in (("task", "ghost", "done"), ("task", "t8", "done"), ("task", "t0")):
            out, code = self.run_cmd("set-status", *args)
            self.assertFalse(out["ok"], args)
            self.assertEqual(code, 1)
        # An unknown status is a ValueError, which main() turns into a reply.
        buf = io.StringIO()
        with mock.patch(
            "sys.argv", ["scheduler-ctl.py", "set-status", "task", "t0", "finished"]
        ):
            with redirect_stdout(buf):
                code = ctl.main()
        self.assertEqual(code, 1)
        self.assertFalse(json.loads(buf.getvalue())["ok"])
        self.assertEqual(self.state()["projects"][0]["tasks"][0]["status"], "todo")

    def test_set_status_on_an_empty_module_says_so(self):
        self.seed_rich()
        out, _ = self.run_cmd("set-status", "module", "m2", "done")
        self.assertFalse(out["ok"])

    # ---- bulk-set-status

    def test_bulk_status_changes_everything_in_one_write(self):
        self.seed_rich()
        before = self.state()["savedAt"]
        out, _ = self.run_cmd(
            "bulk-set-status", "done", "task:t0", "module:m1", "project:p2"
        )
        self.assertTrue(out["ok"])
        self.assertEqual(out["tasks"], 3)
        st = self.state()
        self.assertEqual(st["projects"][0]["tasks"][0]["status"], "done")
        self.assertEqual(st["projects"][1]["tasks"][0]["status"], "done")
        self.assertGreater(st["savedAt"], before)

    def test_bulk_status_counts_overlapping_targets_once(self):
        self.seed_rich()
        out, _ = self.run_cmd(
            "bulk-set-status", "doing", "project:p1", "module:m1", "task:t1"
        )
        self.assertEqual(out["tasks"], 2)  # t0 and t1, however often they are named

    def test_bulk_status_skips_frozen_but_still_applies_the_rest(self):
        self.seed_rich()
        out, _ = self.run_cmd("bulk-set-status", "done", "task:t0", "task:t8")
        self.assertTrue(out["ok"])
        self.assertEqual(out["skipped"], ["task:t8"])
        self.assertEqual(self.state()["projects"][2]["tasks"][0]["status"], "todo")

    def test_bulk_status_with_only_unusable_items_fails_and_writes_nothing(self):
        self.seed_rich()
        before = ctl.state_path().read_text()
        out, code = self.run_cmd("bulk-set-status", "done", "task:t8", "task:ghost")
        self.assertFalse(out["ok"])
        self.assertEqual(code, 1)
        self.assertEqual(ctl.state_path().read_text(), before)

    def test_bulk_commands_reject_malformed_targets(self):
        self.seed_rich()
        for name, args in (
            ("bulk-set-status", ("done", "t0")),
            ("bulk-remove", ("sprocket:x",)),
            ("bulk-remove", ("task:",)),
        ):
            with self.assertRaises(ValueError):
                self.run_cmd(name, *args)
        out, _ = self.run_cmd("bulk-remove")
        self.assertFalse(out["ok"])

    # ---- remove-project / bulk-remove

    def test_remove_project_takes_its_blocks_along(self):
        self.seed_rich()
        out, _ = self.run_cmd("remove-project", "p2")
        self.assertTrue(out["ok"])
        self.assertEqual((out["projects"], out["tasks"], out["blocks"]), (1, 1, 1))
        self.assertEqual([p["id"] for p in self.state()["projects"]], ["p1", "p3"])
        self.assertNotIn("b3", self.blocks())

    def test_remove_project_drops_blocks_of_its_modules_and_tasks(self):
        self.seed_rich()
        out, _ = self.run_cmd("remove-project", "p1")
        self.assertEqual(out["blocks"], 3)
        self.assertEqual(self.blocks(), ["b3"])

    def test_remove_project_refuses_frozen_and_unknown(self):
        self.seed_rich()
        for pid in ("p3", "ghost"):
            out, code = self.run_cmd("remove-project", pid)
            self.assertFalse(out["ok"])
            self.assertEqual(code, 1)
        self.assertEqual(len(self.state()["projects"]), 3)

    def test_bulk_remove_mixed_kinds_is_atomic(self):
        self.seed_rich()
        out, _ = self.run_cmd("bulk-remove", "task:t0", "module:m2", "project:p2")
        self.assertTrue(out["ok"])
        self.assertEqual((out["projects"], out["modules"], out["tasks"]), (1, 1, 2))
        st = self.state()
        self.assertEqual([p["id"] for p in st["projects"]], ["p1", "p3"])
        self.assertEqual(st["projects"][0]["tasks"], [])
        self.assertEqual(st["projects"][0]["modules"][0]["modules"], [])
        self.assertEqual(self.blocks(), ["b1", "b2"])

    def test_bulk_remove_does_not_double_count_a_parent_and_its_child(self):
        self.seed_rich()
        out, _ = self.run_cmd("bulk-remove", "module:m1", "task:t1", "module:m2")
        self.assertTrue(out["ok"])
        self.assertEqual((out["modules"], out["tasks"]), (2, 1))
        self.assertEqual(out["skipped"], [])
        self.assertEqual(self.state()["projects"][0]["modules"], [])

    def test_bulk_remove_child_first_then_parent(self):
        self.seed_rich()
        out, _ = self.run_cmd("bulk-remove", "task:t1", "module:m1")
        self.assertTrue(out["ok"])
        self.assertEqual(out["skipped"], [])
        self.assertEqual(self.state()["projects"][0]["modules"], [])

    def test_bulk_remove_skips_frozen_and_missing_but_removes_the_rest(self):
        self.seed_rich()
        out, _ = self.run_cmd("bulk-remove", "task:t9", "task:t8", "task:ghost")
        self.assertTrue(out["ok"])
        self.assertEqual(sorted(out["skipped"]), ["task:ghost", "task:t8"])
        self.assertEqual(self.state()["projects"][1]["tasks"], [])
        self.assertEqual(len(self.state()["projects"][2]["tasks"]), 1)

    def test_bulk_remove_with_nothing_removable_fails_and_writes_nothing(self):
        self.seed_rich()
        before = ctl.state_path().read_text()
        out, code = self.run_cmd("bulk-remove", "task:t8", "project:p3")
        self.assertFalse(out["ok"])
        self.assertEqual(code, 1)
        self.assertEqual(ctl.state_path().read_text(), before)

    def test_old_single_removals_still_work(self):
        self.seed_rich()
        out, _ = self.run_cmd("remove-task", "t1")
        self.assertTrue(out["ok"])
        self.assertEqual(out["removedBlocks"], 1)


class DayBoxTests(ItemActionTests):
    """Day storage: items that belong to a day but have no time on it."""

    DAY = "2026-12-17"

    def setUp(self):
        super().setUp()
        self.today = mock.patch.object(ctl, "today_key", return_value=self.DAY)
        self.today.start()

    def tearDown(self):
        self.today.stop()
        super().tearDown()

    def box(self):
        return self.state().get("dayBox", {})

    def test_adds_a_task_a_module_and_a_project(self):
        self.seed_rich()
        for kind, ref in (("task", "t0"), ("module", "m1"), ("project", "p2")):
            out, code = self.run_cmd("box-add", self.DAY, kind, ref)
            self.assertTrue(out["ok"], out)
            self.assertFalse(out["duplicate"])
            self.assertTrue(out["id"])
        entries = self.box()[self.DAY]
        self.assertEqual(
            [(e["kind"], e["ref"]) for e in entries],
            [("task", "t0"), ("module", "m1"), ("project", "p2")],
        )

    def test_storing_an_item_does_not_touch_its_status_or_the_timeline(self):
        self.seed_rich()
        before = self.state()
        self.run_cmd("box-add", self.DAY, "task", "t0")
        after = self.state()
        self.assertEqual(after["sched"], before["sched"])
        task = after["projects"][0]["tasks"][0]
        self.assertEqual(task["status"], "todo")
        self.assertNotIn("_schedulerPreviousStatus", task)

    def test_the_same_item_twice_on_a_day_is_stored_once(self):
        self.seed_rich()
        first, _ = self.run_cmd("box-add", self.DAY, "task", "t0")
        again, code = self.run_cmd("box-add", self.DAY, "task", "t0")
        self.assertTrue(again["ok"])
        self.assertTrue(again["duplicate"])
        self.assertEqual(again["id"], first["id"])
        self.assertEqual(len(self.box()[self.DAY]), 1)

    def test_the_same_item_may_wait_on_two_days(self):
        self.seed_rich()
        self.run_cmd("box-add", self.DAY, "task", "t0")
        self.run_cmd("box-add", "2026-12-18", "task", "t0")
        self.assertEqual(sorted(self.box()), [self.DAY, "2026-12-18"])

    def test_refuses_frozen_missing_and_old_days(self):
        self.seed_rich()
        out, code = self.run_cmd("box-add", self.DAY, "task", "t8")
        self.assertFalse(out["ok"])
        self.assertIn("frozen", out["error"].lower())
        out, _ = self.run_cmd("box-add", self.DAY, "task", "nope")
        self.assertFalse(out["ok"])
        out, _ = self.run_cmd("box-add", "2026-01-01", "task", "t0")
        self.assertFalse(out["ok"])
        # Yesterday is inside the timeline's one-month window, but storage
        # only exists from today on.
        out, _ = self.run_cmd("box-add", "2026-12-16", "task", "t0")
        self.assertFalse(out["ok"])
        self.assertIn("today", out["error"].lower())
        out, _ = self.run_cmd("box-add", self.DAY, "widget", "t0")
        self.assertFalse(out["ok"])
        out, _ = self.run_cmd("box-add", "2026-02-31", "task", "t0")
        self.assertFalse(out["ok"])
        self.assertEqual(self.box(), {})

    def test_send_from_timeline_moves_the_item_atomically_and_restores_task_status(
        self,
    ):
        state = sample_state()
        state["sched"] = {}
        self.seed(state)
        scheduled, _ = self.run_cmd(
            "schedule-item", self.DAY, "task", "t0", "540", "60"
        )
        self.assertTrue(scheduled["ok"])
        self.assertEqual(self.state()["projects"][0]["tasks"][0]["status"], "doing")

        out, code = self.run_cmd("box-from-timeline", self.DAY, scheduled["id"])
        self.assertTrue(out["ok"], out)
        self.assertFalse(out["duplicate"])
        after = self.state()
        self.assertNotIn(self.DAY, after["sched"])
        self.assertEqual(
            [(e["kind"], e["ref"]) for e in after["dayBox"][self.DAY]], [("task", "t0")]
        )
        task = after["projects"][0]["tasks"][0]
        self.assertEqual(task["status"], "todo")
        self.assertNotIn("_schedulerPreviousStatus", task)

    def test_send_from_timeline_keeps_an_existing_storage_entry(self):
        state = sample_state()
        state["sched"] = {}
        self.seed(state)
        existing, _ = self.run_cmd("box-add", self.DAY, "task", "t0")
        scheduled, _ = self.run_cmd(
            "schedule-item", self.DAY, "task", "t0", "540", "60"
        )

        out, _ = self.run_cmd("box-from-timeline", self.DAY, scheduled["id"])
        self.assertTrue(out["ok"])
        self.assertTrue(out["duplicate"])
        self.assertEqual(out["id"], existing["id"])
        self.assertNotIn(self.DAY, self.state()["sched"])
        self.assertEqual(len(self.box()[self.DAY]), 1)

    def test_send_from_timeline_does_not_restore_a_task_still_scheduled_elsewhere(self):
        state = sample_state()
        state["sched"] = {}
        self.seed(state)
        first, _ = self.run_cmd("schedule-item", self.DAY, "task", "t0", "540", "60")
        second, _ = self.run_cmd("schedule-item", self.DAY, "task", "t0", "660", "60")

        out, _ = self.run_cmd("box-from-timeline", self.DAY, first["id"])
        self.assertTrue(out["ok"])
        task = self.state()["projects"][0]["tasks"][0]
        self.assertEqual(task["status"], "doing")
        self.assertEqual(task["_schedulerPreviousStatus"], "todo")
        self.assertEqual(
            [b["id"] for b in self.state()["sched"][self.DAY]], [second["id"]]
        )

    def test_send_from_timeline_rejects_missing_or_past_blocks_without_mutating(self):
        state = sample_state()
        state["sched"] = {}
        self.seed(state)
        scheduled, _ = self.run_cmd(
            "schedule-item", self.DAY, "task", "t0", "540", "60"
        )
        out, code = self.run_cmd("box-from-timeline", self.DAY, "missing")
        self.assertFalse(out["ok"])
        self.assertEqual(code, 1)
        out, code = self.run_cmd("box-from-timeline", "2026-12-16", scheduled["id"])
        self.assertFalse(out["ok"])
        self.assertEqual(code, 1)
        after = self.state()
        self.assertEqual([b["id"] for b in after["sched"][self.DAY]], [scheduled["id"]])
        self.assertEqual(self.box(), {})

    def test_remove_takes_one_entry_and_drops_an_empty_day(self):
        self.seed_rich()
        a, _ = self.run_cmd("box-add", self.DAY, "task", "t0")
        b, _ = self.run_cmd("box-add", self.DAY, "module", "m1")
        out, _ = self.run_cmd("box-remove", self.DAY, a["id"])
        self.assertTrue(out["ok"])
        self.assertEqual([e["id"] for e in self.box()[self.DAY]], [b["id"]])
        self.run_cmd("box-remove", self.DAY, b["id"])
        self.assertNotIn(self.DAY, self.box())
        # The task and module themselves are still there.
        self.assertEqual(self.state()["projects"][0]["tasks"][0]["id"], "t0")
        out, code = self.run_cmd("box-remove", self.DAY, b["id"])
        self.assertFalse(out["ok"])
        self.assertEqual(code, 1)

    def test_clear_empties_one_day_only(self):
        self.seed_rich()
        self.run_cmd("box-add", self.DAY, "task", "t0")
        self.run_cmd("box-add", self.DAY, "module", "m1")
        self.run_cmd("box-add", "2026-12-18", "task", "t0")
        out, _ = self.run_cmd("box-clear", self.DAY)
        self.assertEqual(out["removed"], 2)
        self.assertEqual(list(self.box()), ["2026-12-18"])
        out, _ = self.run_cmd("box-clear", self.DAY)
        self.assertTrue(out["ok"])
        self.assertEqual(out["removed"], 0)

    def test_removing_an_item_clears_it_from_every_day(self):
        self.seed_rich()
        self.run_cmd("box-add", self.DAY, "task", "t0")
        self.run_cmd("box-add", "2026-12-18", "task", "t0")
        self.run_cmd("box-add", self.DAY, "module", "m1")
        self.run_cmd("remove-task", "t0")
        refs = [e["ref"] for v in self.box().values() for e in v]
        self.assertEqual(refs, ["m1"])
        self.run_cmd("remove-module", "p1", "m1")
        self.assertEqual(self.box(), {})

    def test_removing_a_project_clears_its_items(self):
        self.seed_rich()
        self.run_cmd("box-add", self.DAY, "project", "p2")
        self.run_cmd("box-add", self.DAY, "task", "t9")
        self.run_cmd("remove-project", "p2")
        self.assertEqual(self.box(), {})

    def seed_box(self, box):
        """Put `box` on disk as it was saved on an earlier day, so nothing in it
        has been pruned yet (a save made today would already drop old days)."""
        state = sample_state()
        state["dayBox"] = box
        with mock.patch.object(ctl, "today_key", return_value="2026-01-01"):
            self.seed(state)
        self.assertEqual(self.box(), box)

    def test_today_and_future_days_can_be_stored(self):
        self.seed_rich()
        for day in (self.DAY, "2026-12-18", "2027-03-01"):
            out, _ = self.run_cmd("box-add", day, "task", "t0")
            self.assertTrue(out["ok"], out)
        self.assertEqual(sorted(self.box()), [self.DAY, "2026-12-18", "2027-03-01"])

    def test_box_prune_forgets_every_past_day_and_keeps_the_rest(self):
        entry = lambda i: {"id": i, "kind": "task", "ref": "t0"}
        self.seed_box(
            {
                "2026-12-15": [entry("a"), entry("b")],
                "2026-12-16": [entry("c")],
                self.DAY: [entry("d")],
                "2026-12-18": [entry("e")],
            }
        )
        out, _ = self.run_cmd("box-prune")
        self.assertTrue(out["ok"])
        self.assertEqual(out["removed"], 3)
        self.assertEqual(sorted(self.box()), [self.DAY, "2026-12-18"])
        out, _ = self.run_cmd("box-prune")
        self.assertEqual(out["removed"], 0)

    def test_box_prune_with_no_storage_writes_nothing(self):
        self.seed(sample_state())
        before = self.state()
        out, _ = self.run_cmd("box-prune")
        self.assertTrue(out["ok"])
        self.assertEqual(out["removed"], 0)
        self.assertEqual(self.state().get("savedAt"), before.get("savedAt"))
        self.assertNotIn("dayBox", self.state())

    def test_every_save_drops_past_days_as_a_side_effect(self):
        self.seed_box(
            {
                "2026-12-10": [{"id": "x", "kind": "task", "ref": "t0"}],
                self.DAY: [{"id": "y", "kind": "task", "ref": "t0"}],
            }
        )
        self.run_cmd("create-project", "Beta", "", "#26b5ce")
        self.assertEqual(list(self.box()), [self.DAY])

    def test_midnight_moves_today_into_the_past(self):
        self.seed_rich()
        self.run_cmd("box-add", self.DAY, "task", "t0")
        self.run_cmd("box-add", "2026-12-18", "task", "t0")
        with mock.patch.object(ctl, "today_key", return_value="2026-12-18"):
            out, _ = self.run_cmd("box-prune")
        self.assertEqual(out["removed"], 1)
        self.assertEqual(list(self.box()), ["2026-12-18"])

    def test_keeps_a_day_box_the_desktop_app_wrote_alone(self):
        state = sample_state()
        state["dayBox"] = {self.DAY: [{"id": "x1", "kind": "task", "ref": "t0"}]}
        self.seed(state)
        self.run_cmd("create-project", "Beta", "", "#26b5ce")
        self.assertEqual(self.box()[self.DAY][0]["id"], "x1")


class MoveAndUndoTests(Base):
    def test_move_item_reorders_modules_and_tasks_by_combined_index(self):
        self.seed()
        # Start: modules [m1], tasks [t0] -> combined [m1, t0].
        # Index 1 is the first task slot: modules always come before tasks.
        out, _ = self.run_cmd("move-item", "task", "t0", "project", "p1", "1")
        self.assertTrue(out["ok"])
        self.assertEqual(out["index"], 1)
        p = self.state()["projects"][0]
        self.assertEqual([m["id"] for m in p["modules"]], ["m1"])
        self.assertEqual([t["id"] for t in p["tasks"]], ["t0"])

        # A second module lets us check reordering within the modules list.
        out, _ = self.run_cmd("add-module", "p1", "", "Second", "", "")
        self.assertTrue(out["ok"])
        m3 = out["id"]
        out, _ = self.run_cmd("move-item", "module", m3, "project", "p1", "0")
        self.assertTrue(out["ok"])
        self.assertEqual(
            [m["id"] for m in self.state()["projects"][0]["modules"]], [m3, "m1"]
        )
        # Tasks can be placed at the end of the combined index too.
        out, _ = self.run_cmd("add-task", "p1", "", "Another", "", "60")
        self.assertTrue(out["ok"])
        t_new = out["id"]
        out, _ = self.run_cmd("move-item", "task", t_new, "project", "p1", "2")
        self.assertTrue(out["ok"])
        self.assertEqual(
            [t["id"] for t in self.state()["projects"][0]["tasks"]], [t_new, "t0"]
        )

    def test_move_item_into_a_module_and_rejects_self_containment(self):
        self.seed()
        out, _ = self.run_cmd("move-item", "task", "t0", "module", "m1", "0")
        self.assertTrue(out["ok"])
        self.assertEqual(
            [t["id"] for t in self.state()["projects"][0]["modules"][0]["tasks"]],
            ["t0", "t1"],
        )
        out, code = self.run_cmd("move-item", "module", "m1", "module", "m2", "0")
        self.assertFalse(out["ok"])
        self.assertNotEqual(code, 0)
        out, code = self.run_cmd("move-item", "task", "t1", "project", "p3", "0")
        self.assertFalse(out["ok"])

    def test_move_item_respects_frozen_projects(self):
        state = sample_state()
        state["projects"].append(
            {"id": "p3", "name": "Cold", "frozen": True, "tasks": [], "modules": []}
        )
        self.seed(state)
        out, _ = self.run_cmd("move-item", "task", "t0", "project", "p3", "0")
        self.assertFalse(out["ok"])
        self.assertIn("frozen", out["error"])
        self.assertEqual(
            [t["id"] for t in self.state()["projects"][0]["tasks"]], ["t0"]
        )

    def test_undo_reverts_delete_and_edit_and_move(self):
        self.seed()
        self.run_cmd("bulk-remove", "task:t0")
        self.assertEqual(self.state()["projects"][0]["tasks"], [])
        out, _ = self.run_cmd("undo")
        self.assertTrue(out["ok"])
        self.assertEqual(
            [t["id"] for t in self.state()["projects"][0]["tasks"]], ["t0"]
        )

        self.run_cmd("update-item", "task", "t0", "Renamed", "note")
        self.assertEqual(self.state()["projects"][0]["tasks"][0]["name"], "Renamed")
        self.run_cmd("undo")
        self.assertEqual(self.state()["projects"][0]["tasks"][0]["name"], "Top task")

        self.run_cmd("move-item", "module", "m1", "project", "p1", "0")
        self.run_cmd("undo")
        self.assertEqual(
            [m["id"] for m in self.state()["projects"][0]["modules"]], ["m1"]
        )

        out, code = self.run_cmd("undo")
        self.assertFalse(out["ok"])
        self.assertNotEqual(code, 0)


if __name__ == "__main__":
    unittest.main()
