"""Tests for reminder-ctl.py with the system mocked out."""

import importlib.util
import subprocess
import tempfile
import unittest
from pathlib import Path
from unittest import mock


def load(name, file):
    path = Path(__file__).resolve().parents[1] / "scripts" / file
    spec = importlib.util.spec_from_file_location(name, path)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


reminder = load("reminder_ctl", "reminder-ctl.py")


def done(stdout="", code=0):
    return subprocess.CompletedProcess([], code, stdout=stdout, stderr="")


class ReminderTests(unittest.TestCase):
    def setUp(self):
        self.dir = tempfile.TemporaryDirectory()
        self.addCleanup(self.dir.cleanup)
        patches = [
            mock.patch.object(reminder, "STORE", Path(self.dir.name) / "q" / "r.json"),
            mock.patch.object(reminder, "emit"),
        ]
        for patch in patches:
            patch.start()
            self.addCleanup(patch.stop)

    def test_add_and_list_sorted_by_time(self):
        self.assertEqual(reminder.add("2000", "second"), 0)
        self.assertEqual(reminder.add("1000", "first"), 0)
        self.assertEqual([r["text"] for r in reminder.load()], ["first", "second"])

    def test_message_is_trimmed_and_required(self):
        self.assertEqual(reminder.add("1000", "   "), 1)
        reminder.add("1000", "  call mum  ")
        self.assertEqual(reminder.load()[0]["text"], "call mum")

    def test_bad_time_fails(self):
        self.assertEqual(reminder.add("soon", "x"), 1)

    def test_remove(self):
        reminder.add("1000", "a")
        reminder.add("2000", "b")
        first = reminder.load()[0]["id"]
        reminder.remove(first)
        self.assertEqual([r["text"] for r in reminder.load()], ["b"])

    def test_corrupt_file_reads_as_empty(self):
        reminder.STORE.parent.mkdir(parents=True)
        reminder.STORE.write_text("{not json")
        self.assertEqual(reminder.load(), [])

    def test_message_with_dashes_and_quotes_survives(self):
        text = "--help \"quoted\" 'single' $HOME"
        reminder.add("1000", text)
        self.assertEqual(reminder.load()[0]["text"], text)

    def test_long_message_is_cut(self):
        reminder.add("1000", "x" * 1000)
        self.assertEqual(len(reminder.load()[0]["text"]), reminder.MAX_TEXT)


if __name__ == "__main__":
    unittest.main()
