"""Tests for notify-ctl.py and reminder-ctl.py with the system mocked out."""

import importlib.util
import subprocess
import tempfile
import unittest
from pathlib import Path
from unittest import mock


def load(name, file):
    path = Path(__file__).resolve().parents[1] / file
    spec = importlib.util.spec_from_file_location(name, path)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


notify = load("notify_ctl", "notify-ctl.py")
reminder = load("reminder_ctl", "reminder-ctl.py")


def done(stdout="", code=0):
    return subprocess.CompletedProcess([], code, stdout=stdout, stderr="")


class NotifyTests(unittest.TestCase):
    def fake(self, daemon, answers):
        """Pretend `daemon` runs; `answers` maps a command to its stdout."""
        seen = []

        def run(args, timeout=4):
            seen.append(list(args))
            if args[0] == "pgrep":
                return done(code=0 if args[-1] == daemon else 1)
            return done(answers.get(tuple(args), ""))

        patches = [
            mock.patch.object(notify, "run", run),
            mock.patch.object(notify.shutil, "which", lambda n: "/bin/" + n),
            mock.patch.object(notify, "emit"),
        ]
        for patch in patches:
            patch.start()
            self.addCleanup(patch.stop)
        return seen

    def test_mako_silent_when_mode_is_active(self):
        self.fake("mako", {("makoctl", "mode"): "default\ndo-not-disturb\n"})
        self.assertTrue(notify.status()["silent"])

    def test_mako_loud_by_default(self):
        self.fake("mako", {("makoctl", "mode"): "default\n"})
        status = notify.status()
        self.assertFalse(status["silent"])
        self.assertTrue(status["available"])

    def test_dunst_and_swaync_read_true_false(self):
        self.fake("dunst", {("dunstctl", "is-paused"): "true\n"})
        self.assertTrue(notify.status()["silent"])

    def test_swaync(self):
        self.fake("swaync", {("swaync-client", "-D"): "false\n"})
        status = notify.status()
        self.assertEqual(status["daemon"], "swaync")
        self.assertFalse(status["silent"])

    def test_dbus_owner_wins_over_pgrep(self):
        """The daemon that owns the notification name is the one controlled."""
        self.fake("", {
            ("busctl", "--user", "status", "org.freedesktop.Notifications"):
                "PID=812\nComm=swaync\nUID=1000\n",
            ("swaync-client", "-D"): "true\n",
        })
        status = notify.status()
        self.assertEqual(status["daemon"], "swaync")
        self.assertTrue(status["available"])
        self.assertTrue(status["silent"])
        self.assertEqual(status["reason"], "")

    def test_hokum_json_state_and_commands(self):
        seen = self.fake("hokum", {("hokum", "dnd", "--json"): '{"dnd":true}\n'})
        status = notify.status()
        self.assertEqual(status["daemon"], "hokum")
        self.assertTrue(status["silent"])
        notify.do_set("loud")
        self.assertIn(["hokum", "dnd", "off"], seen)
        notify.do_set("silent")
        self.assertIn(["hokum", "dnd", "on"], seen)

    def test_hokum_plain_text_fallback(self):
        self.fake("hokum", {("hokum", "dnd"): "off\n"})
        status = notify.status()
        self.assertTrue(status["available"])
        self.assertFalse(status["silent"])

    def test_unsupported_owner_is_explained(self):
        self.fake("", {
            ("busctl", "--user", "status", "org.freedesktop.Notifications"):
                "PID=9\nComm=fnott\n",
        })
        status = notify.status()
        self.assertFalse(status["available"])
        self.assertIn("fnott", status["reason"])

    def test_missing_control_tool_is_explained(self):
        self.fake("mako", {})
        with mock.patch.object(notify.shutil, "which", lambda n, path=None: None):
            status = notify.status()
        self.assertFalse(status["available"])
        self.assertIn("makoctl", status["reason"])

    def test_no_daemon_is_unavailable(self):
        self.fake("", {})
        status = notify.status()
        self.assertFalse(status["available"])
        self.assertEqual(status["daemon"], "")
        self.assertIn("No notification daemon", status["reason"])

    def test_dunst_commands(self):
        seen = self.fake("dunst", {("dunstctl", "is-paused"): "true\n"})
        self.assertEqual(notify.do_set("silent"), 0)
        self.assertIn(["dunstctl", "set-paused", "true"], seen)
        self.assertEqual(notify.do_set("loud"), 0)
        self.assertIn(["dunstctl", "set-paused", "false"], seen)

    def test_swaync_commands(self):
        seen = self.fake("swaync", {("swaync-client", "-D"): "true\n"})
        notify.do_set("silent")
        self.assertIn(["swaync-client", "-dy"], seen)
        notify.do_set("loud")
        self.assertIn(["swaync-client", "-dn"], seen)

    def test_mako_adds_its_mode_section_once(self):
        with tempfile.TemporaryDirectory() as tmp:
            conf = Path(tmp) / "mako" / "config"
            conf.parent.mkdir()
            conf.write_text("default-timeout=5000\n")
            seen = self.fake("mako", {("makoctl", "mode"): "do-not-disturb\n"})
            with mock.patch.object(notify, "MAKO_CONFIGS", (conf,)):
                notify.do_set("silent")
                notify.do_set("silent")
            text = conf.read_text()
            self.assertEqual(text.count("[mode=do-not-disturb]"), 1)
            self.assertIn("invisible=1", text)
            self.assertIn("default-timeout=5000", text)
            self.assertIn(["makoctl", "mode", "-a", "do-not-disturb"], seen)

    def test_mako_loud_removes_the_mode_without_touching_config(self):
        with tempfile.TemporaryDirectory() as tmp:
            conf = Path(tmp) / "config"
            conf.write_text("a=1\n")
            seen = self.fake("mako", {("makoctl", "mode"): "default\n"})
            with mock.patch.object(notify, "MAKO_CONFIGS", (conf,)):
                notify.do_set("loud")
            self.assertEqual(conf.read_text(), "a=1\n")
            self.assertIn(["makoctl", "mode", "-r", "do-not-disturb"], seen)

    def test_set_without_daemon_fails(self):
        self.fake("", {})
        self.assertEqual(notify.do_set("silent"), 1)

    def test_bad_mode_fails(self):
        self.fake("mako", {})
        self.assertEqual(notify.do_set("maybe"), 1)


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
