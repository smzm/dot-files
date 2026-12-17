"""Tests for the month-view helpers in widgets/SchedulerUtils.js.

SchedulerUtils.js is plain JavaScript with no QML types, so it runs under
node. The tests are skipped when node is not installed.
"""

import json
import shutil
import subprocess
import unittest
from pathlib import Path

MODULE = Path(__file__).resolve().parents[2] / "widgets" / "SchedulerUtils.js"
NODE = shutil.which("node")

EXPORTS = "parseKey keyForDate keyForOffset offsetForKey shiftMonth monthCells monthMarks".split()


def run_js(body, tz="UTC"):
    """Evaluate `body` (a JS expression using U = the module) and return JSON."""
    source = MODULE.read_text().replace(".pragma library", "")
    program = (
        "const U = (function () {\n%s\nreturn {%s};\n})();\n"
        "process.stdout.write(JSON.stringify(%s));\n"
    ) % (source, ", ".join("%s: %s" % (n, n) for n in EXPORTS), body)
    out = subprocess.run(
        [NODE, "-e", program], capture_output=True, text=True, check=True,
        env={"TZ": tz, "PATH": "/usr/bin:/bin"},
    )
    return json.loads(out.stdout)


@unittest.skipUnless(NODE, "node is not installed")
class MonthHelperTests(unittest.TestCase):
    def test_parse_key_accepts_real_days_only(self):
        self.assertEqual(run_js('U.parseKey("2026-12-17")'), {"y": 2026, "m": 11, "d": 17})
        self.assertEqual(run_js('U.parseKey("2028-02-29")'), {"y": 2028, "m": 1, "d": 29})
        for bad in ("2026-02-30", "2027-02-29", "2026-13-01", "2026-1-1", "", "garbage"):
            self.assertIsNone(run_js("U.parseKey(%s)" % json.dumps(bad)), bad)
        self.assertIsNone(run_js("U.parseKey(null)"))

    def test_key_round_trips_through_offset(self):
        for tz in ("UTC", "America/New_York", "Asia/Tehran", "Pacific/Auckland"):
            for offset in (-400, -61, -1, 0, 1, 30, 31, 365, 3000):
                got = run_js("U.offsetForKey(U.keyForOffset(%d))" % offset, tz)
                self.assertEqual(got, offset, (tz, offset))

    def test_offset_for_bad_key_is_null(self):
        self.assertIsNone(run_js('U.offsetForKey("2026-02-30")'))

    def test_shift_month_rolls_over_years(self):
        self.assertEqual(run_js("U.shiftMonth(2026, 11, 1)"), {"year": 2027, "month": 0})
        self.assertEqual(run_js("U.shiftMonth(2026, 0, -1)"), {"year": 2025, "month": 11})
        self.assertEqual(run_js("U.shiftMonth(2026, 0, -13)"), {"year": 2024, "month": 11})
        self.assertEqual(run_js("U.shiftMonth(2026, 5, 0)"), {"year": 2026, "month": 5})

    def test_month_cells_align_to_sunday_first_grid(self):
        # December 2026 starts on a Tuesday and has 31 days.
        cells = run_js("U.monthCells(2026, 11, 0)")
        self.assertEqual(len(cells), 42)
        self.assertEqual([c["valid"] for c in cells[:3]], [False, False, True])
        self.assertEqual(cells[2], {"valid": True, "day": 1, "key": "2026-12-01"})
        self.assertEqual(sum(1 for c in cells if c["valid"]), 31)
        self.assertEqual(cells[32]["key"], "2026-12-31")
        self.assertFalse(cells[33]["valid"])

    def test_month_cells_follow_selected_first_day_of_week(self):
        # December 1, 2026 is Tuesday. Monday-first puts it in column 2;
        # Tuesday-first puts it in the first column.
        monday = run_js("U.monthCells(2026, 11, 1)")
        self.assertEqual(monday[0], {"valid": False})
        self.assertEqual(monday[1], {"valid": True, "day": 1, "key": "2026-12-01"})
        tuesday = run_js("U.monthCells(2026, 11, 2)")
        self.assertEqual(tuesday[0], {"valid": True, "day": 1, "key": "2026-12-01"})
        saturday = run_js("U.monthCells(2026, 11, 6)")
        self.assertEqual(saturday[3], {"valid": True, "day": 1, "key": "2026-12-01"})

        # All seven settings place the 1st in the column implied by its
        # actual weekday, preserving date identity as the heading rotates.
        for start in range(7):
            cells = run_js("U.monthCells(2026, 11, %d)" % start)
            expected_column = (2 - start + 7) % 7
            self.assertEqual(cells[expected_column]["day"], 1)

    def test_invalid_week_start_falls_back_to_sunday(self):
        self.assertEqual(
            run_js("U.monthCells(2026, 11, 9)"),
            run_js("U.monthCells(2026, 11, 0)"),
        )

    def test_month_cells_handle_leap_february(self):
        self.assertEqual(sum(1 for c in run_js("U.monthCells(2028, 1)") if c["valid"]), 29)
        self.assertEqual(sum(1 for c in run_js("U.monthCells(2027, 1)") if c["valid"]), 28)

    def test_month_marks_only_flag_days_with_resolvable_items(self):
        projects = [{"id": "p1", "name": "P", "color": "#5e6ad2", "modules": [],
                     "tasks": [{"id": "t1", "name": "A", "status": "todo", "duration": 30},
                               {"id": "t2", "name": "B", "status": "done", "duration": 30}]}]
        sched = {
            "2026-12-03": [{"id": "b1", "kind": "task", "ref": "t1", "start": 540, "dur": 30}],
            "2026-12-04": [{"id": "b2", "kind": "task", "ref": "t2", "start": 540, "dur": 30}],
            # a block whose task no longer exists must not produce a dot
            "2026-12-05": [{"id": "b3", "kind": "task", "ref": "gone", "start": 60, "dur": 30}],
            "2026-12-06": [],
            "2026-11-30": [{"id": "b4", "kind": "task", "ref": "t1", "start": 60, "dur": 30}],
        }
        marks = run_js("U.monthMarks(%s, %s, 2026, 11)" % (json.dumps(projects), json.dumps(sched)))
        self.assertEqual(sorted(marks), ["3", "4"])
        self.assertEqual(marks["3"], {"count": 1, "done": False})
        self.assertEqual(marks["4"], {"count": 1, "done": True})

    def test_month_marks_with_no_schedule(self):
        self.assertEqual(run_js("U.monthMarks([], null, 2026, 11)"), {})
        self.assertEqual(run_js("U.monthMarks([], {}, 2026, 11)"), {})


if __name__ == "__main__":
    unittest.main()
