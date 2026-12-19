#!/usr/bin/env python3
"""Regression tests for NetworkManager connectivity reconciliation."""
import importlib.util
import json
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

SCRIPT = Path(__file__).resolve().parents[1] / "scripts" / "net-ctl.py"
SPEC = importlib.util.spec_from_file_location("net_ctl", SCRIPT)
net_ctl = importlib.util.module_from_spec(SPEC)
assert SPEC and SPEC.loader
SPEC.loader.exec_module(net_ctl)


class ConnectivityTests(unittest.TestCase):
    def test_limited_is_upgraded_when_https_is_reachable(self):
        with patch.object(net_ctl, "internet_reachable", return_value=True):
            self.assertEqual(net_ctl.effective_connectivity("limited"), "full")

    def test_limited_is_preserved_when_https_probes_fail(self):
        with patch.object(net_ctl, "internet_reachable", return_value=False):
            self.assertEqual(net_ctl.effective_connectivity("limited"), "limited")

    def test_full_state_does_not_run_extra_network_probes(self):
        with patch.object(net_ctl, "internet_reachable") as probe:
            self.assertEqual(net_ctl.effective_connectivity("full"), "full")
        probe.assert_not_called()

    def test_other_networkmanager_states_are_preserved(self):
        with patch.object(net_ctl, "internet_reachable") as probe:
            self.assertEqual(net_ctl.effective_connectivity("portal"), "portal")
            self.assertEqual(net_ctl.effective_connectivity("none"), "none")
            self.assertEqual(net_ctl.effective_connectivity("unknown"), "unknown")
        probe.assert_not_called()

    def test_probe_accepts_only_no_content_success(self):
        class Response:
            status = 204
            def __enter__(self): return self
            def __exit__(self, *args): return False

        with patch.object(net_ctl.urllib.request, "urlopen", return_value=Response()):
            self.assertTrue(net_ctl.probe_connectivity_url("https://example.test/generate_204"))


class FakeNM:
    """Just enough nmcli to watch what the persistence code changes."""

    def __init__(self, wifi="enabled"):
        self.wifi = wifi
        self.devices = {"enp3s0": ("ethernet", "connected"), "wlan0": ("wifi", "connected")}
        # uuid -> [type, bound device, autoconnect]
        self.profiles = {"eth-1": ["802-3-ethernet", "", "yes"],
                         "wifi-1": ["802-11-wireless", "", "yes"]}
        self.active = {"eth-1": "enp3s0", "wifi-1": "wlan0"}
        self.disconnected = []

    def nm(self, *args, **kw):
        if args[:2] == ("radio", "wifi"):
            self.wifi = "enabled" if args[2] == "on" else "disabled"
        elif args[:2] == ("connection", "modify"):
            self.profiles[args[3]][2] = args[5]
        elif "disconnect" in args:
            self.disconnected.append(args[-1])
        elif args[0] == "-g":
            return self.profiles[args[-1]][1] + "\n"
        return ""

    def table(self, *args):
        if args[-2:] == ("device", "status"):
            return [[d, k, s] for d, (k, s) in self.devices.items()]
        if args[-2:] == ("connection", "show"):
            return [[u, t, self.active.get(u, ""), a] for u, (t, _, a) in self.profiles.items()]
        if args[-1] == "general":
            return [[self.wifi]]
        raise AssertionError(args)


class PersistenceTests(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.state_file = Path(tmp.name) / "net-off.json"
        self.fake = FakeNM()
        for target, value in (("STATE", self.state_file), ("nm", self.fake.nm),
                              ("table", self.fake.table)):
            patcher = patch.object(net_ctl, target, value)
            patcher.start()
            self.addCleanup(patcher.stop)

    def saved(self):
        return json.loads(self.state_file.read_text())

    def test_ethernet_off_disables_autoconnect_and_is_remembered(self):
        net_ctl.device_down("enp3s0")
        self.assertEqual(self.fake.profiles["eth-1"][2], "no")
        self.assertEqual(self.fake.profiles["wifi-1"][2], "yes")
        self.assertEqual(self.saved()["devices"], {"enp3s0": ["eth-1"]})
        self.assertEqual(self.fake.disconnected, ["enp3s0"])

    def test_ethernet_on_restores_autoconnect(self):
        net_ctl.device_down("enp3s0")
        net_ctl.restore("enp3s0")
        self.assertEqual(self.fake.profiles["eth-1"][2], "yes")
        self.assertEqual(self.saved()["devices"], {})

    def test_wifi_radio_off_is_remembered_and_on_forgets_it(self):
        net_ctl.wifi_radio(False)
        self.assertEqual(self.fake.wifi, "disabled")
        self.assertEqual(self.saved()["wifiRadio"], "off")
        net_ctl.wifi_radio(True)
        self.assertNotIn("wifiRadio", self.saved())

    def test_first_version_state_file_is_migrated(self):
        self.state_file.write_text(json.dumps({"enp3s0": ["eth-1"]}))
        self.assertEqual(net_ctl.load_state()["devices"], {"enp3s0": ["eth-1"]})

    def test_reconcile_reapplies_after_reboot_only_once_per_boot(self):
        net_ctl.wifi_radio(False)
        net_ctl.device_down("enp3s0")
        # Simulate a reboot that brought everything back and added a new profile.
        self.fake.wifi = "enabled"
        self.fake.profiles["eth-1"][2] = "yes"
        self.fake.profiles["eth-2"] = ["802-3-ethernet", "", "yes"]
        self.fake.devices["enp3s0"] = ("ethernet", "connected")
        with patch.object(net_ctl, "read", return_value="boot-2"):
            self.assertTrue(net_ctl.reconcile()["applied"])
            self.assertEqual(self.fake.wifi, "disabled")
            self.assertEqual(self.fake.profiles["eth-1"][2], "no")
            self.assertEqual(self.fake.profiles["eth-2"][2], "no")
            # Same boot: user turned things on by hand, the shell restarts.
            self.fake.wifi = "enabled"
            self.assertFalse(net_ctl.reconcile()["applied"])
            self.assertEqual(self.fake.wifi, "enabled")

    def test_reconcile_does_nothing_when_nothing_was_switched_off(self):
        with patch.object(net_ctl, "read", return_value="boot-1"):
            net_ctl.reconcile()
        self.assertEqual(self.fake.wifi, "enabled")
        self.assertEqual(self.fake.profiles["eth-1"][2], "yes")


if __name__ == "__main__":
    unittest.main()
