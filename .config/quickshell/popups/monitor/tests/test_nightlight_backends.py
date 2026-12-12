#!/usr/bin/env python3
"""Focused tests for the Night Light provider adapters and process controls."""
import importlib.util
import unittest
from pathlib import Path
from unittest.mock import patch

SCRIPT = Path(__file__).resolve().parents[1] / "scripts" / "monitor-ctl.py"
SPEC = importlib.util.spec_from_file_location("monitor_ctl", SCRIPT)
monitor_ctl = importlib.util.module_from_spec(SPEC)
assert SPEC and SPEC.loader
SPEC.loader.exec_module(monitor_ctl)


class NightLightBackendTests(unittest.TestCase):
    def test_installed_but_stopped_hyprsunset_is_known_off(self):
        with patch.object(monitor_ctl, "nl_backend", return_value="hyprsunset"), \
             patch.object(monitor_ctl, "proc_running", return_value=False):
            info = monitor_ctl.nl_info({})

        self.assertTrue(info["available"])
        self.assertFalse(info["enabled"])
        self.assertTrue(info["stateKnown"])
        self.assertTrue(info["canToggle"])
        self.assertTrue(info["canSetTemp"])
        self.assertEqual(info["statusText"], "Off")

    def test_hyprsunset_live_state_reads_identity_and_temperature(self):
        results = [
            (0, "temperature: 3800"),
            (0, "hyprsunset v0.4.0"),
            (0, "false"),
        ]
        with patch.object(monitor_ctl, "run", side_effect=results):
            live = monitor_ctl.hyprsunset_live_state()

        self.assertEqual(live, {"enabled": True, "temp": 3800})

    def test_old_hyprsunset_without_identity_query_is_unknown(self):
        with patch.object(monitor_ctl, "run", side_effect=[
            (0, "hyprsunset v0.3.0"),
            (0, "temperature: 3800"),
        ]):
            live = monitor_ctl.hyprsunset_live_state()

        self.assertIsNone(live)

    def test_wl_gammarelay_dbus_temperature_parser(self):
        with patch.object(monitor_ctl.shutil, "which", return_value="/usr/bin/busctl"), \
             patch.object(monitor_ctl, "run", return_value=(0, "q 3850")):
            self.assertEqual(monitor_ctl.gamma_temperature("wl-gammarelay"), 3850)

    def test_wl_gammarelay_neutral_value_uses_last_non_neutral_temperature(self):
        state = {"nightlight": {"backend": "wl-gammarelay-rs", "temp": 4100}}
        with patch.object(monitor_ctl, "gamma_temperature", return_value=6500):
            live = monitor_ctl.nl_live_state("wl-gammarelay-rs", state)

        self.assertFalse(live["enabled"])
        self.assertEqual(live["temp"], 4100)

    def test_hypr_dim_uses_its_own_dbus_endpoint(self):
        with patch.object(monitor_ctl.shutil, "which", return_value="/usr/bin/busctl"), \
             patch.object(monitor_ctl, "run", return_value=(0, "q 3600")) as run:
            self.assertEqual(monitor_ctl.gamma_temperature("hypr-dim"), 3600)
        self.assertEqual(
            run.call_args.args[0],
            ["busctl", "--user", "get-property", "dev.hyprdim", "/", "dev.hyprdim", "Temperature"],
        )

    def test_gnome_settings_parser(self):
        results = [(0, "true\n"), (0, "uint32 3900\n")]
        with patch.object(monitor_ctl.shutil, "which", return_value="/usr/bin/gsettings"), \
             patch.object(monitor_ctl, "run", side_effect=results):
            info = monitor_ctl.gnome_nightlight_info()
        self.assertEqual(info, {"enabled": True, "temp": 3900})

    def test_gnome_schema_without_color_daemon_is_not_a_backend(self):
        with patch.object(monitor_ctl, "gnome_nightlight_info", return_value={"enabled": False, "temp": 6500}), \
             patch.object(monitor_ctl, "process_pids", return_value=[]):
            self.assertFalse(monitor_ctl.backend_installed("gnome-night-light"))

    def test_gammastep_running_is_reported_as_scheduler_not_exact_live_ramp(self):
        live = {
            "enabled": True, "temp": 4200, "pid": 1234,
            "serviceUnit": "gammastep.service",
        }
        with patch.object(monitor_ctl, "nl_backend", return_value="gammastep"), \
             patch.object(monitor_ctl, "proc_running", return_value=True), \
             patch.object(monitor_ctl, "nl_live_state", return_value=live), \
             patch.object(monitor_ctl, "saved_service_unit", return_value="gammastep.service"):
            info = monitor_ctl.nl_info({})

        self.assertTrue(info["enabled"])
        self.assertTrue(info["stateKnown"])
        self.assertTrue(info["canToggle"])
        self.assertFalse(info["canSetTemp"])
        self.assertEqual(info["statusText"], "Auto · 4200 K")
        self.assertTrue(info["scheduled"])


    def test_system_managed_gammastep_is_read_only_for_user_widget(self):
        live = {"enabled": True, "temp": 4200, "serviceUnit": "system:gammastep.service"}
        with patch.object(monitor_ctl, "nl_backend", return_value="gammastep"), \
             patch.object(monitor_ctl, "proc_running", return_value=True), \
             patch.object(monitor_ctl, "nl_live_state", return_value=live):
            info = monitor_ctl.nl_info({})
        self.assertTrue(info["stateKnown"])
        self.assertFalse(info["canToggle"])
        self.assertFalse(info["canSetTemp"])

    def test_multiple_gammastep_instances_are_not_guessed(self):
        with patch.object(monitor_ctl, "process_pids", return_value=[1234, 5678]):
            live = monitor_ctl.nl_live_state("gammastep", {})
        self.assertEqual(live, {"known": False})

    def test_multiple_active_backends_raise_conflict_in_info(self):
        with patch.object(monitor_ctl, "nl_backend", return_value="multiple:hyprsunset,gammastep"):
            info = monitor_ctl.nl_info({})
        self.assertEqual(info["statusText"], "Conflict")
        self.assertTrue(info["conflict"])
        self.assertFalse(info["stateKnown"])
        self.assertFalse(info["canToggle"])
        self.assertIn("hyprsunset,gammastep", info["backend"])

    def test_gammastep_temperature_change_preserves_day_temperature(self):
        command = ["gammastep", "-l", "52.2:21.0", "-t", "6500:4200"]
        self.assertEqual(
            monitor_ctl.command_with_temperature("gammastep", command, 3600),
            ["gammastep", "-l", "52.2:21.0", "-t", "6500:3600"],
        )

    def test_wlsunset_temperature_change_preserves_schedule_arguments(self):
        command = ["wlsunset", "-l", "52.2", "-L", "21.0", "-t", "4200", "-S", "06:00", "-s", "18:00"]
        self.assertEqual(
            monitor_ctl.command_with_temperature("wlsunset", command, 3700),
            ["wlsunset", "-l", "52.2", "-L", "21.0", "-t", "3700", "-S", "06:00", "-s", "18:00"],
        )

    def test_turning_off_direct_gammastep_saves_original_command_for_resume(self):
        state = {}
        command = ["gammastep", "-l", "52.2:21.0", "-t", "6500:4200"]
        with patch.object(monitor_ctl, "process_pids", return_value=[1234]), \
             patch.object(monitor_ctl, "process_commandline", return_value=command), \
             patch.object(monitor_ctl, "systemd_unit_for_pid", return_value=None), \
             patch.object(monitor_ctl, "stop_backend_process") as stop, \
             patch.object(monitor_ctl, "save_state"):
            monitor_ctl.set_process_backend(state, "gammastep", False, 4200)

        stop.assert_called_once_with(1234, "gammastep", None)
        self.assertEqual(state["nightlight"]["resumeCmd"], command)
        self.assertFalse(state["nightlight"]["enabled"])

    def test_turning_on_direct_gammastep_reuses_saved_command(self):
        state = {"nightlight": {
            "backend": "gammastep", "enabled": False, "temp": 4200,
            "resumeCmd": ["gammastep", "-l", "52.2:21.0", "-t", "6500:4200"],
        }}
        with patch.object(monitor_ctl, "process_pids", return_value=[]), \
             patch.object(monitor_ctl, "saved_service_unit", return_value=None), \
             patch.object(monitor_ctl, "spawn", return_value=4321) as spawn, \
             patch.object(monitor_ctl, "wait_for", return_value=True), \
             patch.object(monitor_ctl, "pid_matches_backend", return_value=True), \
             patch.object(monitor_ctl, "process_commandline", return_value=state["nightlight"]["resumeCmd"]), \
             patch.object(monitor_ctl, "save_state"):
            monitor_ctl.set_process_backend(state, "gammastep", True, 4200)

        spawn.assert_called_once_with(state["nightlight"]["resumeCmd"])
        self.assertTrue(state["nightlight"]["enabled"])
        self.assertEqual(state["nightlight"]["managedPid"], 4321)

    def test_systemd_managed_process_is_stopped_and_restored_through_user_unit(self):
        state = {}
        command = ["/usr/bin/wlsunset", "-t", "4000", "-T", "6500"]
        with patch.object(monitor_ctl, "process_pids", return_value=[777]), \
             patch.object(monitor_ctl, "process_commandline", return_value=command), \
             patch.object(monitor_ctl, "systemd_unit_for_pid", return_value="wlsunset.service"), \
             patch.object(monitor_ctl, "stop_backend_process") as stop, \
             patch.object(monitor_ctl, "save_state"):
            monitor_ctl.set_process_backend(state, "wlsunset", False, 4000)

        stop.assert_called_once_with(777, "wlsunset", "wlsunset.service")
        self.assertEqual(state["nightlight"]["serviceUnit"], "wlsunset.service")
        self.assertEqual(state["nightlight"]["resumeCmd"], command)


    def test_hyprsunset_off_state_preserves_last_warm_temperature(self):
        state = {"nightlight": {"backend": "hyprsunset", "temp": 3900}}
        with patch.object(monitor_ctl, "hyprsunset_live_state", return_value={"enabled": False, "temp": 6500}):
            live = monitor_ctl.nl_live_state("hyprsunset", state)
        self.assertEqual(live, {"enabled": False, "temp": 3900})


    def test_explicit_backend_override_is_respected(self):
        with patch.dict(monitor_ctl.os.environ, {"QS_NIGHTLIGHT": "wlsunset"}), \
             patch.object(monitor_ctl, "backend_installed", side_effect=lambda name: name == "wlsunset"), \
             patch.object(monitor_ctl, "proc_running", return_value=True):
            self.assertEqual(monitor_ctl.nl_backend(), "wlsunset")

    def test_missing_explicit_backend_does_not_fall_through(self):
        with patch.dict(monitor_ctl.os.environ, {"QS_NIGHTLIGHT": "gammastep"}), \
             patch.object(monitor_ctl, "backend_installed", return_value=False), \
             patch.object(monitor_ctl, "proc_running", return_value=True):
            self.assertEqual(monitor_ctl.nl_backend(), "")

    def test_saved_provider_is_kept_when_all_providers_are_stopped(self):
        installed = {"hyprsunset", "gammastep", "wlsunset"}
        state = {"nightlight": {"backend": "gammastep", "enabled": False, "temp": 4100}}
        with patch.dict(monitor_ctl.os.environ, {"QS_NIGHTLIGHT": ""}), \
             patch.object(monitor_ctl, "backend_installed", side_effect=lambda name: name in installed), \
             patch.object(monitor_ctl, "proc_running", return_value=False):
            self.assertEqual(monitor_ctl.nl_backend(state), "gammastep")

    def test_running_provider_takes_precedence_over_saved_provider(self):
        installed = {"hyprsunset", "gammastep"}
        state = {"nightlight": {"backend": "gammastep", "enabled": False, "temp": 4100}}
        with patch.dict(monitor_ctl.os.environ, {"QS_NIGHTLIGHT": ""}), \
             patch.object(monitor_ctl, "backend_installed", side_effect=lambda name: name in installed), \
             patch.object(monitor_ctl, "proc_running", side_effect=lambda name: name == "hyprsunset"):
            self.assertEqual(monitor_ctl.nl_backend(state), "hyprsunset")

    def test_wl_gammarelay_aliases_are_counted_as_one_active_service(self):
        aliases = {"wl-gammarelay-rs", "wl-gammarelay"}
        with patch.dict(monitor_ctl.os.environ, {"QS_NIGHTLIGHT": ""}), \
             patch.object(monitor_ctl, "backend_installed", side_effect=lambda name: name in aliases), \
             patch.object(monitor_ctl, "proc_running", side_effect=lambda name: name in aliases):
            selected = monitor_ctl.nl_backend()
        self.assertEqual(selected, "wl-gammarelay-rs")

    def test_command_temperature_parses_gammastep_and_wlsunset(self):
        self.assertEqual(
            monitor_ctl.command_temperature("gammastep", ["gammastep", "-t", "6500:4100"], {}),
            4100,
        )
        self.assertEqual(
            monitor_ctl.command_temperature("wlsunset", ["wlsunset", "-t", "3800"], {}),
            3800,
        )


class NightlightScheduleTests(unittest.TestCase):
    def test_defaults_and_roundtrip(self):
        self.assertEqual(monitor_ctl.nl_schedule({}),
                         {"enabled": False, "start": "20:00", "end": "06:00"})
        with patch.object(monitor_ctl, "load_state", return_value={}), \
             patch.object(monitor_ctl, "save_state") as save:
            self.assertEqual(monitor_ctl.cmd_nightlight_schedule("1", "7:30", "22:05"), {"ok": True})
        saved = save.call_args[0][0]["nightlightSchedule"]
        self.assertEqual(saved, {"enabled": True, "start": "07:30", "end": "22:05"})
        self.assertEqual(monitor_ctl.nl_schedule({"nightlightSchedule": saved}), saved)

    def test_rejects_bad_times(self):
        for args in (("1", "25:00", "06:00"), ("1", "20:00", "6pm"), ("1", "08:00", "08:00")):
            with self.assertRaises(ValueError):
                monitor_ctl.cmd_nightlight_schedule(*args)


class NightlightRestoreTests(unittest.TestCase):
    def test_restores_saved_hyprsunset_temperature_and_enabled_state(self):
        state = {"nightlight": {"backend": "hyprsunset", "enabled": True, "temp": 3600}}
        with patch.object(monitor_ctl, "nl_backend", return_value="hyprsunset"), \
             patch.object(monitor_ctl, "backend_installed", return_value=True), \
             patch.object(monitor_ctl, "nl_apply") as apply, \
             patch.object(monitor_ctl, "save_state"):
            result = monitor_ctl.restore_nightlight(state)

        self.assertTrue(result["restored"])
        apply.assert_called_once_with(state, "hyprsunset", True, 3600)

    def test_does_not_override_a_different_active_provider(self):
        state = {"nightlight": {"backend": "hyprsunset", "enabled": True, "temp": 3600}}
        with patch.object(monitor_ctl, "nl_backend", return_value="wl-gammarelay-rs"), \
             patch.object(monitor_ctl, "nl_apply") as apply:
            result = monitor_ctl.restore_nightlight(state)

        self.assertFalse(result["restored"])
        self.assertIn("different", result["reason"])
        apply.assert_not_called()

    def test_does_not_take_over_system_managed_gammastep(self):
        state = {"nightlight": {"backend": "gammastep", "enabled": True, "temp": 3900}}
        with patch.object(monitor_ctl, "nl_backend", return_value="gammastep"), \
             patch.object(monitor_ctl, "backend_installed", return_value=True), \
             patch.object(monitor_ctl, "process_pids", return_value=[1234]), \
             patch.object(monitor_ctl, "systemd_unit_for_pid", return_value="system:gammastep.service"), \
             patch.object(monitor_ctl, "set_process_backend") as set_backend:
            result = monitor_ctl.restore_nightlight(state)

        self.assertFalse(result["restored"])
        self.assertIn("system service", result["reason"])
        set_backend.assert_not_called()

    def test_off_dbus_provider_is_not_started_after_reboot(self):
        state = {"nightlight": {"backend": "wl-gammarelay-rs", "enabled": False, "temp": 4200}}
        with patch.object(monitor_ctl, "nl_backend", return_value="wl-gammarelay-rs"), \
             patch.object(monitor_ctl, "backend_installed", return_value=True), \
             patch.object(monitor_ctl, "gamma_temperature", return_value=None), \
             patch.object(monitor_ctl, "nl_apply") as apply:
            result = monitor_ctl.restore_nightlight(state)

        self.assertTrue(result["restored"])
        self.assertEqual(result["method"], "already off")
        apply.assert_not_called()

    def test_gnome_nightlight_uses_its_own_persistent_settings(self):
        state = {"nightlight": {"backend": "gnome-night-light", "enabled": True, "temp": 3700}}
        with patch.object(monitor_ctl, "backend_installed", return_value=True), \
             patch.object(monitor_ctl, "nl_apply") as apply:
            result = monitor_ctl.restore_nightlight(state)

        self.assertTrue(result["restored"])
        self.assertEqual(result["method"], "system settings")
        apply.assert_not_called()


if __name__ == "__main__":
    unittest.main()
