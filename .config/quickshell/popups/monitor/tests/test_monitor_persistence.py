#!/usr/bin/env python3
"""Regression tests for monitor brightness persistence and login restore."""
import importlib.util
import unittest
from pathlib import Path
from unittest.mock import patch

SCRIPT = Path(__file__).resolve().parents[1] / "scripts" / "monitor-ctl.py"
SPEC = importlib.util.spec_from_file_location("monitor_ctl_persistence", SCRIPT)
monitor_ctl = importlib.util.module_from_spec(SPEC)
assert SPEC and SPEC.loader
SPEC.loader.exec_module(monitor_ctl)


class BrightnessPersistenceTests(unittest.TestCase):
    def setUp(self):
        self.monitor = {
            "name": "DP-1",
            "make": "Example",
            "model": "Display 27",
            "serial": "SN-123",
        }

    def test_set_brightness_saves_value_by_monitor_identity(self):
        state = {}
        key = monitor_ctl.monitor_key(self.monitor)
        with patch.object(monitor_ctl, "bus_for", return_value=7), \
             patch.object(monitor_ctl, "ddc_get", return_value=(40, 100)), \
             patch.object(monitor_ctl, "ddc_set") as ddc_set, \
             patch.object(monitor_ctl, "save_state") as save:
            monitor_ctl.set_brightness(self.monitor, 73, state, retries=0)

        ddc_set.assert_called_once_with(7, 73)
        self.assertEqual(state["brightness"][key], 73)
        save.assert_called_once_with(state)

    def test_nightlight_restore_failure_does_not_block_brightness_restore(self):
        key = monitor_ctl.monitor_key(self.monitor)
        state = {"brightness": {key: 36}}
        with patch.object(monitor_ctl, "restore_textscale"), \
             patch.object(monitor_ctl, "load_state", return_value=state), \
             patch.object(monitor_ctl, "restore_nightlight", side_effect=RuntimeError("provider not ready")), \
             patch.object(monitor_ctl, "ddc_available", return_value=True), \
             patch.object(monitor_ctl, "ensure_displays"), \
             patch.object(monitor_ctl, "hypr_monitors", return_value=[self.monitor]), \
             patch.object(monitor_ctl, "set_brightness") as set_brightness:
            result = monitor_ctl.cmd_restore()

        self.assertTrue(result["ok"])
        self.assertTrue(result["brightnessRestored"])
        self.assertIn("provider not ready", result["warning"])
        set_brightness.assert_called_once_with(self.monitor, 36, state, retries=0)

    def test_login_restore_reapplies_the_saved_brightness(self):
        key = monitor_ctl.monitor_key(self.monitor)
        state = {"brightness": {key: 36}}
        with patch.object(monitor_ctl, "restore_textscale"), \
             patch.object(monitor_ctl, "load_state", return_value=state), \
             patch.object(monitor_ctl, "restore_nightlight", return_value={"restored": True}), \
             patch.object(monitor_ctl, "ddc_available", return_value=True), \
             patch.object(monitor_ctl, "ensure_displays"), \
             patch.object(monitor_ctl, "hypr_monitors", return_value=[self.monitor]), \
             patch.object(monitor_ctl, "set_brightness") as set_brightness:
            result = monitor_ctl.cmd_restore()

        self.assertTrue(result["ok"])
        self.assertTrue(result["brightnessRestored"])
        set_brightness.assert_called_once_with(self.monitor, 36, state, retries=0)


if __name__ == "__main__":
    unittest.main()
