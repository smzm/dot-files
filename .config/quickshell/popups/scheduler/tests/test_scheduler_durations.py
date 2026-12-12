"""Tests for the custom task duration parser and the block status helpers in
popups/scheduler/SchedulerUtils.js. Plain JavaScript, so it runs under node;
skipped when node is not installed."""

import json
import shutil
import subprocess
import unittest
from pathlib import Path

MODULE = Path(__file__).resolve().parents[1] / "SchedulerUtils.js"
NODE = shutil.which("node")


def run_js(expr):
    source = MODULE.read_text().replace(".pragma library", "")
    program = "%s\nprocess.stdout.write(JSON.stringify(%s));\n" % (source, expr)
    out = subprocess.run([NODE, "-e", program], capture_output=True, text=True, check=True)
    return json.loads(out.stdout)


@unittest.skipUnless(NODE, "node is not installed")
class DurationTests(unittest.TestCase):
    def test_parse_duration_forms(self):
        cases = {
            "45": 45, "45m": 45, "45 min": 45, "1h": 60, "1.5h": 90, "1,5h": 90,
            "1h30": 90, "1h 30m": 90, "1:30": 90, "2h": 120, "37": 35, "30h": 1440,
        }
        for text, minutes in cases.items():
            self.assertEqual(run_js("parseDuration(%s)" % json.dumps(text)), minutes, text)

    def test_parse_duration_rejects_nonsense(self):
        for text in ["", "abc", "0", "-5", "h", "1h-30"]:
            self.assertEqual(run_js("parseDuration(%s)" % json.dumps(text)), 0, text)

    def test_parse_duration_keeps_a_five_minute_floor(self):
        self.assertEqual(run_js('parseDuration("1")'), 5)


@unittest.skipUnless(NODE, "node is not installed")
class StatusTests(unittest.TestCase):
    def test_task_status(self):
        self.assertEqual(run_js('blockStatus("task", {status:"doing"})'), "doing")
        self.assertEqual(run_js('blockStatus("task", {})'), "todo")

    def test_module_status_is_aggregated(self):
        def mod(*statuses):
            return json.dumps({"tasks": [{"status": s} for s in statuses], "modules": []})

        self.assertEqual(run_js('blockStatus("module", %s)' % mod("done", "done")), "done")
        self.assertEqual(run_js('blockStatus("module", %s)' % mod("todo", "doing")), "doing")
        self.assertEqual(run_js('blockStatus("module", %s)' % mod("todo", "done")), "doing")
        self.assertEqual(run_js('blockStatus("module", %s)' % mod("todo", "todo")), "todo")
        self.assertEqual(run_js('blockStatus("module", %s)' % mod()), "")

    def test_look_differs_by_status(self):
        todo = run_js('blockLook("todo", false, false, false)')
        doing = run_js('blockLook("doing", false, false, false)')
        done = run_js('blockLook("doing", true, false, false)')
        self.assertLess(todo["a0"], done["a0"])
        self.assertLess(done["a0"], doing["a0"])
        past = run_js('blockLook("doing", false, true, false)')
        self.assertLess(past["a0"], todo["a0"] + 0.05)


if __name__ == "__main__":
    unittest.main()
