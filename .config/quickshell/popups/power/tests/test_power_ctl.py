"""Tests for power-ctl.py with systemd, busctl and hypridle mocked out."""

import importlib.util
import json
import subprocess
import sys
import unittest
from pathlib import Path
from unittest import mock

SCRIPT = Path(__file__).resolve().parents[1] / "scripts" / "power-ctl.py"
spec = importlib.util.spec_from_file_location("power_ctl", SCRIPT)
power = importlib.util.module_from_spec(spec)
spec.loader.exec_module(power)

HYPRIDLE = """general {
    lock_cmd = pidof hyprlock || hyprlock
}

listener {
    timeout = 300
    on-timeout = hyprctl dispatch dpms off
    on-resume = hyprctl dispatch dpms on
}

listener {
    timeout = 1800 # half an hour
    on-timeout = systemctl suspend
}
"""


def done(stdout="", code=0):
    return subprocess.CompletedProcess([], code, stdout=stdout, stderr="")


class LogindTests(unittest.TestCase):
    def answer(self, text):
        with mock.patch.object(power, "run", return_value=done('s "%s"\n' % text)):
            return power.logind_can("CanHibernate")

    def test_yes_and_challenge_are_available(self):
        self.assertTrue(self.answer("yes"))
        self.assertTrue(self.answer("challenge"))

    def test_no_and_na_are_not(self):
        self.assertFalse(self.answer("no"))
        self.assertFalse(self.answer("na"))

    def test_unreadable_is_none(self):
        with mock.patch.object(power, "run", return_value=None):
            self.assertIsNone(power.logind_can("CanHibernate"))


class IdleTests(unittest.TestCase):
    def setUp(self):
        import tempfile

        self.dir = tempfile.TemporaryDirectory()
        self.conf = Path(self.dir.name) / "hypridle.conf"
        self.conf.write_text(HYPRIDLE)
        patches = [
            mock.patch.object(power, "HYPRIDLE_CONF", self.conf),
            mock.patch.object(power, "hypridle_pids", return_value=[]),
            mock.patch.object(power, "emit"),
        ]
        for patch in patches:
            patch.start()
            self.addCleanup(patch.stop)
        self.addCleanup(self.dir.cleanup)

    def test_reads_both_rules(self):
        idle = power.read_idle()
        self.assertEqual(idle["display"], 300)
        self.assertEqual(idle["suspend"], 1800)

    def test_exact_value_is_written(self):
        self.assertEqual(power.set_idle("display", 7 * 60), 0)
        self.assertEqual(power.read_idle()["display"], 420)
        self.assertIn("timeout = 1800 # half an hour", self.conf.read_text())

    def test_never_uses_a_week(self):
        power.set_idle("suspend", 0)
        self.assertEqual(power.read_idle()["suspend"], power.NEVER)

    def test_missing_display_listener_is_created(self):
        self.conf.write_text("listener {\n    timeout = 1800\n    on-timeout = systemctl suspend\n}\n")
        self.assertEqual(power.set_idle("display", 600), 0)
        self.assertEqual(power.read_idle()["display"], 600)
        self.assertIn("hyprctl dispatch dpms off", self.conf.read_text())

    def test_shutdown_listener_is_created_and_read(self):
        self.assertEqual(power.set_idle("poweroff", 7200), 0)
        idle = power.read_idle()
        self.assertEqual(idle["poweroff"], 7200)
        self.assertEqual(idle["suspend"], 1800)
        self.assertIn("systemctl poweroff", self.conf.read_text())

    def test_lock_listener_uses_the_installed_locker(self):
        with mock.patch.object(power, "which", lambda n: "/bin/" + n if n == "hyprlock" else None):
            self.assertEqual(power.set_idle("lock", 300), 0)
        self.assertEqual(power.read_idle()["lock"], 300)
        self.assertIn("loginctl lock-session", self.conf.read_text())

    def test_never_on_a_missing_listener_writes_nothing(self):
        before = self.conf.read_text()
        self.assertEqual(power.set_idle("poweroff", 0), 0)
        self.assertEqual(self.conf.read_text(), before)

    def test_unknown_rule_fails(self):
        self.assertEqual(power.set_idle("dim", 60), 1)

    def test_minimum_is_one_minute(self):
        power.set_idle("display", 10)
        self.assertEqual(power.read_idle()["display"], 60)


OMARCHY = """general {
    lock_cmd = omarchy-lock-screen
    before_sleep_cmd = loginctl lock-session
    after_sleep_cmd = hyprctl dispatch dpms on
}

listener {
    timeout = 150
    on-timeout = pidof hyprlock || omarchy-launch-screensaver
}

listener {
    timeout = 151
    on-timeout = loginctl lock-session
}

listener {
    timeout = 330
    on-timeout = hyprctl dispatch dpms off
    on-resume = hyprctl dispatch dpms on && brightnessctl -r
}

listener {
    timeout = 1800
    on-timeout = systemctl suspend
}

listener {
    timeout = 7200
    on-timeout = systemctl poweroff
}
"""


class AllFourRulesTests(unittest.TestCase):
    """Each of the four rules can be set, switched to Never and set again."""

    def setUp(self):
        import tempfile

        self.dir = tempfile.TemporaryDirectory()
        self.conf = Path(self.dir.name) / "hypridle.conf"
        self.conf.write_text(OMARCHY)
        which = lambda n: "/bin/" + n if n in ("hyprlock", "hyprctl", "loginctl") else None
        for patch in (
            mock.patch.object(power, "HYPRIDLE_CONF", self.conf),
            mock.patch.object(power, "hypridle_pids", return_value=[]),
            mock.patch.object(power, "start_hypridle", return_value=True),
            mock.patch.object(power, "which", which),
            mock.patch.object(power, "emit"),
        ):
            patch.start()
            self.addCleanup(patch.stop)
        self.addCleanup(self.dir.cleanup)

    def test_reads_all_four(self):
        idle = power.read_idle()
        self.assertEqual(
            (idle["lock"], idle["display"], idle["suspend"], idle["poweroff"]),
            (150, 330, 1800, 7200),
        )

    def test_never_then_back_for_every_rule(self):
        for rule in power.IDLE_RULES:
            with self.subTest(rule=rule):
                self.assertEqual(power.set_idle(rule, 0), 0)
                self.assertGreaterEqual(power.read_idle()[rule], power.NEVER)
                self.assertEqual(power.set_idle(rule, 600), 0)
                self.assertEqual(power.read_idle()[rule], 600)

    def test_lock_never_moves_every_lock_listener(self):
        power.set_idle("lock", 0)
        lines = self.conf.read_text().splitlines()
        for block, value in power.rule_blocks(lines, "lock"):
            self.assertGreaterEqual(value, power.NEVER)
        self.assertEqual(len(power.rule_blocks(lines, "lock")), 2)

    def test_lock_value_keeps_the_gap_between_listeners(self):
        power.set_idle("lock", 300)
        lines = self.conf.read_text().splitlines()
        values = sorted(v for _, v in power.rule_blocks(lines, "lock"))
        self.assertEqual(values, [300, 301])

    def test_other_rules_are_untouched(self):
        power.set_idle("lock", 0)
        idle = power.read_idle()
        self.assertEqual((idle["display"], idle["suspend"], idle["poweroff"]), (330, 1800, 7200))
        self.assertIn("on-resume = hyprctl dispatch dpms on && brightnessctl -r", self.conf.read_text())

    def test_missing_config_is_created_with_general_block(self):
        self.conf.unlink()
        self.assertEqual(power.set_idle("display", 600), 0)
        text = self.conf.read_text()
        self.assertIn("lock_cmd = pidof hyprlock || hyprlock", text)
        self.assertIn("before_sleep_cmd = loginctl lock-session", text)
        self.assertEqual(power.read_idle()["display"], 600)

    def test_existing_general_keys_are_kept(self):
        power.set_idle("suspend", 900)
        text = self.conf.read_text()
        self.assertEqual(text.count("lock_cmd"), 1)
        self.assertIn("lock_cmd = omarchy-lock-screen", text)

    def test_missing_general_keys_are_added(self):
        self.conf.write_text("general {\n    ignore_dbus_inhibit = false\n}\n" + OMARCHY.split("}\n", 1)[1])
        power.set_idle("suspend", 900)
        text = self.conf.read_text()
        self.assertIn("ignore_dbus_inhibit = false", text)
        self.assertIn("before_sleep_cmd = loginctl lock-session", text)


class ActionTests(unittest.TestCase):
    def test_hibernate_goes_through_systemctl(self):
        seen = []
        with mock.patch.object(power, "which", return_value="/usr/bin/systemctl"), \
                mock.patch.object(power, "run", lambda a, timeout=6: seen.append(a) or done()), \
                mock.patch.object(power, "emit"):
            self.assertEqual(power.do_action("hibernate"), 0)
        self.assertEqual(seen[0][-1], "hibernate")

    def test_lock_goes_through_logind_when_hypridle_owns_it(self):
        seen = []
        with mock.patch.object(power, "hypridle_pids", return_value=[1]), \
                mock.patch.object(power, "hypridle_config", return_value=Path("/x")), \
                mock.patch.object(Path, "read_text", return_value="general {\n lock_cmd = hyprlock\n}\n"), \
                mock.patch.object(power, "which", return_value="/usr/bin/loginctl"), \
                mock.patch.object(power, "run", lambda a, timeout=6: seen.append(a) or done()), \
                mock.patch.object(power, "emit"):
            self.assertEqual(power.do_action("lock"), 0)
        self.assertEqual(seen[0], ["loginctl", "lock-session"])

    def test_unknown_action_fails(self):
        with mock.patch.object(power, "emit"):
            self.assertEqual(power.do_action("explode"), 1)


if __name__ == "__main__":
    unittest.main()
