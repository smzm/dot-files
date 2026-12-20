#!/usr/bin/env python3
"""Tests for the VPN backend (vpn-ctl.py) and the root helper (vpn-fw.py).

Nothing here needs root, NetworkManager or a network: the firewall text and
routing commands are built as plain data, and external programs are mocked.
"""

import time
import threading
import contextlib
import importlib.util
import io
import json
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

HERE = Path(__file__).resolve().parents[1] / "scripts"


def load(name, file):
    spec = importlib.util.spec_from_file_location(name, HERE / file)
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod


ctl = load("vpn_ctl", "vpn-ctl.py")
fw = load("vpn_fw", "vpn-fw.py")


def cfg(**over):
    base = {
        "ks": {
            "on": True,
            "iface": "wg0",
            "endpoints": ["203.0.113.7"],
            "lan": True,
            "dns": True,
            "persist": False,
        },
        "split": {"mode": "off", "cidrs": [], "iface": "", "gw": "", "dev": ""},
        "bypass": {"on": False, "path": "", "gw": "", "dev": ""},
        "guard": {"on": False, "iface": "", "v6": False, "dns": False},
        "fix": {"on": False, "iface": "", "gw": "", "dev": "", "gw6": "", "dev6": ""},
        "proxy": {
            "on": False, "bootstrap": False, "iface": "", "type": "", "host": "",
            "port": 0, "server": "", "upstream_iface": "", "upstream_gw": "",
            "bootstrap_iface": "", "bootstrap_server": "", "bootstrap_gw": "", "username": "", "password": "",
        },
    }
    for k, v in over.items():
        base[k].update(v)
    return base


class ParsingTests(unittest.TestCase):
    def test_vpn_data_splits_keys_but_keeps_commas_inside_values(self):
        d = ctl.parse_data(
            "ca = /home/u/ca.pem, connection-type = password, "
            "remote = a.example:1194:udp, b.example:443:tcp, username = bob"
        )
        self.assertEqual(d["connection-type"], "password")
        self.assertEqual(d["remote"], "a.example:1194:udp, b.example:443:tcp")
        self.assertEqual(d["username"], "bob")

    def test_openvpn_endpoints_use_defaults_for_missing_parts(self):
        eps = ctl.ovpn_endpoints(
            {"remote": "a.example, b.example:443:tcp", "port": "1195"}
        )
        self.assertEqual(eps[0], {"host": "a.example", "port": 1195, "proto": "udp"})
        self.assertEqual(eps[1], {"host": "b.example", "port": 443, "proto": "tcp"})

    def test_config_endpoints_for_both_kinds(self):
        wg = "[Interface]\nPrivateKey=x\n[Peer]\nEndpoint = [2001:db8::1]:51820\n"
        self.assertEqual(
            ctl.config_endpoints(wg, "wireguard"),
            [{"host": "2001:db8::1", "port": 51820, "proto": "udp"}],
        )
        ov = "client\nproto tcp\nremote vpn.example 443\nremote 198.51.100.4\n"
        got = ctl.config_endpoints(ov, "openvpn")
        self.assertEqual(got[0], {"host": "vpn.example", "port": 443, "proto": "tcp"})
        self.assertEqual(got[1]["port"], 1194)

    def test_merge_keeps_known_addresses(self):
        old = [{"host": "a", "port": 1, "proto": "udp", "ips": ["1.2.3.4"]}]
        new = [
            {"host": "a", "port": 1, "proto": "udp"},
            {"host": "b", "port": 2, "proto": "udp"},
        ]
        merged = ctl.merge_endpoints(new, old)
        self.assertEqual(merged[0]["ips"], ["1.2.3.4"])
        self.assertEqual(merged[1]["ips"], [])


class DesiredStateTests(unittest.TestCase):
    def state(self, **over):
        s = {
            "settings": dict(ctl.DEFAULTS),
            "rules": [],
            "apps": [],
            "wanted": "",
            "last": "",
            "profiles": {
                "u1": {
                    "endpoints": [
                        {"host": "h", "port": 1, "proto": "udp", "ips": ["203.0.113.7"]}
                    ]
                }
            },
        }
        s["settings"].update(over.pop("settings", {}))
        s.update(over)
        return s

    def desired(self, s, act):
        with (
            patch.object(ctl, "physical_default", return_value=("192.168.1.1", "eth0")),
            patch.object(ctl, "bypass_path", return_value=""),
        ):
            return ctl.desired(s, act, [{"uuid": "u1"}])

    def test_off_means_nothing_to_apply(self):
        s = self.state(wanted="u1", settings={"killswitch": "off"})
        self.assertTrue(ctl.is_empty(self.desired(s, {})))

    def test_auto_arms_only_while_a_server_is_wanted(self):
        s = self.state(settings={"killswitch": "auto"})
        self.assertFalse(self.desired(s, {})["ks"]["on"])
        s["wanted"] = "u1"
        cfg_ = self.desired(s, {})
        self.assertTrue(cfg_["ks"]["on"])
        self.assertEqual(cfg_["ks"]["endpoints"], ["203.0.113.7"])
        self.assertEqual(cfg_["ks"]["iface"], "")  # tunnel is not up yet

    def test_auto_does_not_hold_traffic_while_a_boot_connect_is_pending(self):
        # Internet first: the saved server is wanted at boot, but nothing is
        # blocked until the tunnel is really up (or after a failed attempt).
        s = self.state(settings={"killswitch": "auto"}, wanted="u1", bootPending="u1")
        self.assertFalse(self.desired(s, {})["ks"]["on"])
        self.assertFalse(self.desired(s, {"u1": {"iface": "", "state": "connecting"}})["ks"]["on"])
        up = self.desired(s, {"u1": {"iface": "wg0", "state": "connected"}})
        self.assertTrue(up["ks"]["on"])
        self.assertEqual(up["ks"]["iface"], "wg0")

    def test_always_still_arms_during_a_boot_connect(self):
        s = self.state(settings={"killswitch": "always"}, wanted="u1", bootPending="u1")
        self.assertTrue(self.desired(s, {})["ks"]["on"])

    def test_always_arms_without_a_wanted_server_and_persists(self):
        cfg_ = self.desired(self.state(settings={"killswitch": "always"}), {})
        self.assertTrue(cfg_["ks"]["on"] and cfg_["ks"]["persist"])
        self.assertEqual(cfg_["ks"]["endpoints"], ["203.0.113.7"])

    def test_active_tunnel_name_is_passed_on(self):
        s = self.state(settings={"killswitch": "auto"}, wanted="u1")
        cfg_ = self.desired(s, {"u1": {"iface": "wg0", "state": "connected"}})
        self.assertEqual(cfg_["ks"]["iface"], "wg0")

    def test_split_needs_rules_to_do_anything(self):
        s = self.state(settings={"split": "exclude"})
        self.assertEqual(self.desired(s, {})["split"]["mode"], "off")
        s["rules"] = ["10.0.0.0/8"]
        got = self.desired(s, {})["split"]
        self.assertEqual(
            (got["mode"], got["dev"], got["gw"]), ("exclude", "eth0", "192.168.1.1")
        )

    def test_include_only_applies_while_the_tunnel_is_up(self):
        s = self.state(settings={"split": "include"}, rules=["10.8.0.0/16"])
        self.assertTrue(ctl.is_empty(self.desired(s, {})))
        self.assertFalse(
            ctl.is_empty(
                self.desired(s, {"u1": {"iface": "tun0", "state": "connected"}})
            )
        )


class FirewallTextTests(unittest.TestCase):
    def rules(self, **over):
        return fw.build_ruleset(fw.normalise(cfg(**over)))

    def test_full_block_has_default_drop_tunnel_and_server_exceptions(self):
        text = self.rules()
        self.assertIn("policy drop", text)
        self.assertIn('oifname "wg0" accept', text)
        self.assertIn("ip daddr { 203.0.113.7 } accept", text)
        self.assertIn("th dport { 53, 853 } reject", text)
        self.assertIn("192.168.0.0/16", text)

    def test_lan_and_dns_options_change_the_text(self):
        text = self.rules(ks={"lan": False, "dns": False})
        self.assertNotIn("192.168.0.0/16", text)
        self.assertNotIn("853", text)

    def test_dns_block_waits_for_the_tunnel(self):
        self.assertNotIn("853", self.rules(ks={"iface": ""}))

    def test_exclude_networks_stay_reachable_under_the_kill_switch(self):
        text = self.rules(split={"mode": "exclude", "cidrs": ["203.0.113.0/24"]})
        self.assertIn("set split4", text)
        self.assertIn("203.0.113.0/24", text)
        self.assertIn("ip daddr @split4 accept", text)

    def test_include_mode_only_protects_the_listed_networks(self):
        text = self.rules(
            split={"mode": "include", "cidrs": ["10.8.0.0/16"], "iface": "tun0"}
        )
        self.assertIn("policy accept", text)
        self.assertIn("set split4", text)
        self.assertIn("ip daddr @split4 drop", text)

    def test_app_bypass_marks_by_cgroup_level(self):
        text = self.rules(
            bypass={
                "on": True,
                "dev": "eth0",
                "gw": "192.168.1.1",
                "path": "user.slice/user-1000.slice/user@1000.service/qsvpn-bypass.slice",
            }
        )
        self.assertIn(
            'socket cgroupv2 level 4 "user.slice/user-1000.slice/user@1000.service/qsvpn-bypass.slice"',
            text,
        )
        self.assertIn("meta mark 0x4a5f accept", text)

    def test_boot_rules_leave_out_the_app_chain(self):
        c = fw.normalise(cfg(bypass={"on": True, "dev": "eth0", "path": "a/b"}))
        self.assertNotIn("chain appmark", fw.build_ruleset(c, boot=True))

    def test_everything_off_only_deletes_the_table(self):
        text = self.rules(ks={"on": False})
        self.assertEqual(text.count("table inet qs_vpn"), 2)
        self.assertNotIn("chain", text)


class ValidationTests(unittest.TestCase):
    def bad(self, **over):
        with self.assertRaises(fw.Invalid):
            fw.normalise(cfg(**over))

    def test_rejects_hostile_values(self):
        self.bad(ks={"iface": 'wg0"; flush ruleset; "'})
        self.bad(ks={"iface": "a" * 16})
        self.bad(ks={"endpoints": ["1.2.3.4; drop"]})
        self.bad(split={"cidrs": ["0.0.0.0/0"]})
        self.bad(split={"cidrs": ["not-a-network"]})
        self.bad(split={"mode": "everything"})
        self.bad(bypass={"on": True, "dev": "eth0", "path": "a/../../b"})
        self.bad(bypass={"on": True, "dev": "eth0", "path": 'x" accept; "'})

    def test_networks_are_normalised(self):
        c = fw.normalise(
            cfg(split={"mode": "exclude", "cidrs": ["192.168.1.77/24", "10.1.2.3"]})
        )
        self.assertEqual(c["split"]["cidrs"], ["10.1.2.3/32", "192.168.1.0/24"])
        c = fw.normalise(
            cfg(
                split={
                    "mode": "exclude",
                    "cidrs": ["10.0.0.0/25", "10.0.0.128/25"],
                }
            )
        )
        self.assertEqual(c["split"]["cidrs"], ["10.0.0.0/24"])

    def test_two_halves_cannot_collapse_into_a_blanket_rule(self):
        with self.assertRaises(fw.Invalid):
            fw.normalise(
                cfg(split={"mode": "exclude", "cidrs": ["0.0.0.0/1", "128.0.0.0/1"]})
            )
        with self.assertRaises(fw.Invalid):
            fw.normalise(cfg(split={"mode": "include", "cidrs": ["::/1", "8000::/1"]}))


class RoutePlanTests(unittest.TestCase):
    def test_exclude_uses_its_own_table_and_rules(self):
        c = fw.normalise(
            cfg(
                split={
                    "mode": "exclude",
                    "cidrs": ["203.0.113.0/24"],
                    "gw": "192.168.1.1",
                    "dev": "eth0",
                }
            )
        )
        cmds, _ = fw.route_plan(c)
        self.assertIn(
            [
                "ip",
                "-4",
                "route",
                "replace",
                "203.0.113.0/24",
                "via",
                "192.168.1.1",
                "dev",
                "eth0",
                "table",
                "47111",
            ],
            cmds,
        )
        rules = [x for x in cmds if x[2:4] == ["rule", "add"]]
        self.assertEqual(
            rules, [["ip", "-4", "rule", "add", "pref", "50", "lookup", "47111"]]
        )

    def test_include_adds_routes_on_the_tunnel(self):
        c = fw.normalise(
            cfg(split={"mode": "include", "cidrs": ["10.8.0.0/16"], "iface": "tun0"})
        )
        cmds, _ = fw.route_plan(c)
        self.assertEqual(
            cmds, [["ip", "-4", "route", "replace", "10.8.0.0/16", "dev", "tun0"]]
        )

    def test_bypass_marks_get_a_rule(self):
        c = fw.normalise(
            cfg(bypass={"on": True, "dev": "eth0", "gw": "192.168.1.1", "path": "a/b"})
        )
        cmds, _ = fw.route_plan(c)
        self.assertIn(
            [
                "ip",
                "-4",
                "rule",
                "add",
                "pref",
                "49",
                "fwmark",
                "0x4a5f",
                "lookup",
                "47110",
            ],
            cmds,
        )


class PerTabSplitTests(unittest.TestCase):
    def state(self, **over):
        s = {
            "settings": dict(
                ctl.DEFAULTS, split="off", splitLists="off", splitApps="exclude"
            ),
            "rules": [],
            "domains": [],
            "domainIps": {},
            "apps": [],
            "lists": [],
            "wanted": "u1",
            "last": "",
            "profiles": {
                "u1": {
                    "endpoints": [
                        {"host": "h", "port": 1, "proto": "udp", "ips": ["203.0.113.7"]}
                    ]
                }
            },
        }
        s["settings"].update(over.pop("settings", {}))
        s.update(over)
        return s

    def desired(self, s, act=None, path=""):
        act = act or {"u1": {"iface": "tun0", "state": "connected", "ip6": False}}
        with (
            patch.object(ctl, "physical_default", return_value=("192.168.1.1", "eth0")),
            patch.object(ctl, "bypass_path", return_value=path),
        ):
            return ctl.desired(s, act, [{"uuid": "u1"}])

    def test_setting_one_tab_mode_leaves_the_other_tabs_alone(self):
        with (
            tempfile.TemporaryDirectory() as tmp,
            patch.object(ctl, "STATE", Path(tmp) / "vpn.json"),
            patch.object(ctl, "snapshot"),
        ):
            ctl.cmd_split("mode", "networks", "include")
            ctl.cmd_split("mode", "lists", "exclude")
            ctl.cmd_split("mode", "apps", "off")
            st = ctl.load()["settings"]
            self.assertEqual(
                (st["split"], st["splitLists"], st["splitApps"]),
                ("include", "exclude", "off"),
            )
            with self.assertRaises(RuntimeError):
                ctl.cmd_split("mode", "nope", "off")
            with self.assertRaises(RuntimeError):
                ctl.cmd_split("mode", "networks", "sometimes")

    def test_load_carries_an_old_global_mode_into_networks_and_lists(self):
        with (
            tempfile.TemporaryDirectory() as tmp,
            patch.object(ctl, "STATE", Path(tmp) / "vpn.json"),
        ):
            ctl.STATE.write_text(
                json.dumps({"settings": {"split": "include"}, "rules": ["10.0.0.0/8"]})
            )
            st = ctl.load()["settings"]
        self.assertEqual(
            (st["split"], st["splitLists"], st["splitApps"]),
            ("include", "include", "exclude"),
        )

    def test_tab_modes_combine_into_the_effective_split(self):
        s = self.state(
            settings={"split": "include", "splitLists": "exclude"},
            rules=["10.0.0.0/8"],
            lists=[
                {
                    "id": "a",
                    "enabled": True,
                    "rules": ["10.1.0.0/16", "203.0.113.0/24"],
                    "domains": [],
                    "domainIps": {},
                }
            ],
        )
        eff = ctl.effective_split(s)
        self.assertEqual(eff["mode"], "exclude")
        # Through-the-VPN manual network wins over the overlapping exclusion.
        self.assertEqual(eff["cidrs"], ["203.0.113.0/24"])
        cfg_ = self.desired(s)["split"]
        self.assertEqual(cfg_["mode"], "exclude")
        self.assertEqual(cfg_["cidrs"], ["203.0.113.0/24"])

    def test_only_include_tabs_keep_the_normal_connection_as_default(self):
        s = self.state(
            settings={"split": "include", "splitLists": "include"},
            rules=["10.8.0.0/16"],
            lists=[
                {
                    "id": "a",
                    "enabled": True,
                    "rules": ["198.51.100.0/24"],
                    "domains": [],
                    "domainIps": {},
                }
            ],
        )
        eff = ctl.effective_split(s)
        self.assertEqual(eff["mode"], "include")
        self.assertEqual(eff["cidrs"], ["10.8.0.0/16", "198.51.100.0/24"])

    def test_a_tab_set_to_off_contributes_nothing(self):
        s = self.state(
            settings={"split": "exclude", "splitLists": "include"},
            rules=["10.0.0.0/8"],
            lists=[
                {
                    "id": "a",
                    "enabled": True,
                    "rules": ["198.51.100.0/24"],
                    "domains": [],
                    "domainIps": {},
                }
            ],
        )
        s["settings"]["splitLists"] = "off"
        eff = ctl.effective_split(s)
        self.assertEqual(eff["mode"], "exclude")
        self.assertEqual(eff["cidrs"], ["10.0.0.0/8"])

    def test_apps_through_the_vpn_get_their_own_tunnel_route_and_mark(self):
        s = self.state(
            settings={"split": "off", "splitLists": "off", "splitApps": "include"},
            apps=[{"id": "a", "name": "firefox", "cmd": "firefox"}],
        )
        eff = ctl.effective_split(s)
        self.assertEqual((eff["mode"], eff["cidrs"], eff["appsMode"]), ("include", [], "include"))
        cfg_ = self.desired(s, path="user.slice/qsvpn-bypass.slice")
        self.assertEqual(cfg_["split"]["mode"], "include")
        self.assertEqual(cfg_["split"]["iface"], "tun0")
        bp = cfg_["bypass"]
        self.assertTrue(bp["on"])
        self.assertEqual((bp["mode"], bp["iface"], bp["path"]), ("include", "tun0", "user.slice/qsvpn-bypass.slice"))
        self.assertFalse(ctl.is_empty(cfg_))

        c = fw.normalise(cfg_)
        text = fw.build_ruleset(c)
        self.assertIn("meta mark set 0x4a60", text)
        self.assertIn("meta mark 0x4a60 drop", text)
        self.assertNotIn("0x4a5f", text)
        cmds, _ = fw.route_plan(c)
        self.assertIn(
            ["ip", "-4", "route", "replace", "default", "dev", "tun0", "table", "47112"],
            cmds,
        )
        self.assertIn(
            ["ip", "-4", "rule", "add", "pref", "48", "fwmark", "0x4a60", "lookup", "47112"],
            cmds,
        )

    def test_apps_skipping_the_vpn_do_not_change_an_include_baseline(self):
        s = self.state(
            settings={"split": "include", "splitApps": "exclude"},
            rules=["10.8.0.0/16"],
            apps=[{"id": "a", "name": "firefox", "cmd": "firefox"}],
        )
        cfg_ = self.desired(s, path="user.slice/qsvpn-bypass.slice")
        self.assertEqual(cfg_["split"]["mode"], "include")
        self.assertEqual(cfg_["split"]["cidrs"], ["10.8.0.0/16"])
        self.assertEqual(cfg_["bypass"]["mode"], "exclude")
        self.assertTrue(cfg_["bypass"]["on"])

    def test_helper_validates_the_app_routing_mode_and_tunnel_interface(self):
        with self.assertRaises(fw.Invalid):
            fw.normalise(cfg(bypass={"mode": "sideways", "on": False}))
        through = fw.normalise(
            cfg(
                bypass={
                    "on": True,
                    "mode": "include",
                    "path": "a/b",
                    "iface": "tun0",
                    "v6": True,
                }
            )
        )
        self.assertTrue(through["bypass"]["on"])
        without = fw.normalise(
            cfg(bypass={"on": True, "mode": "include", "path": "a/b"})
        )
        self.assertFalse(without["bypass"]["on"])


class SyncTests(unittest.TestCase):
    def fresh(self):
        s = ctl.load.__wrapped__() if hasattr(ctl.load, "__wrapped__") else None
        with (
            tempfile.TemporaryDirectory() as tmp,
            patch.object(ctl, "STATE", Path(tmp) / "vpn.json"),
        ):
            return ctl.load()

    def test_helper_is_not_called_when_nothing_ever_needed_it(self):
        s = self.fresh()
        with (
            patch.object(ctl, "physical_default", return_value=("", "")),
            patch.object(ctl, "bypass_path", return_value=""),
            patch.object(ctl, "helper") as helper,
        ):
            ctl.sync(s, {}, [])
        helper.assert_not_called()

    def test_changes_are_applied_once_and_cleared_when_turned_off(self):
        s = self.fresh()
        s["settings"]["killswitch"] = "always"
        with (
            patch.object(ctl, "physical_default", return_value=("", "")),
            patch.object(ctl, "bypass_path", return_value=""),
            patch.object(ctl, "helper", return_value={"ok": True}) as helper,
        ):
            ctl.sync(s, {}, [])
            ctl.sync(s, {}, [])
            self.assertEqual(helper.call_count, 1)
            self.assertEqual(helper.call_args[0][0], "apply")
            self.assertTrue(s["ksOn"])
            s["settings"]["killswitch"] = "off"
            ctl.sync(s, {}, [])
            self.assertEqual(helper.call_args[0][0], "clear")
            self.assertFalse(s["ksOn"])

    def test_replacing_the_helper_forces_one_reapply(self):
        s = self.fresh()
        s["settings"]["killswitch"] = "always"
        with (
            patch.object(ctl, "physical_default", return_value=("", "")),
            patch.object(ctl, "bypass_path", return_value=""),
            patch.object(ctl, "helper_stamp", side_effect=["old", "new"]),
            patch.object(
                ctl, "helper", return_value={"ok": True, "version": fw.VERSION}
            ) as helper,
        ):
            ctl.sync(s, {}, [])
            ctl.sync(s, {}, [])
            self.assertEqual(helper.call_count, 2)
            self.assertEqual(s["helperStamp"], "new")

    def test_missing_helper_is_reported_not_raised(self):
        s = self.fresh()
        s["settings"]["killswitch"] = "always"
        with (
            patch.object(ctl, "physical_default", return_value=("", "")),
            patch.object(ctl, "bypass_path", return_value=""),
            patch.object(
                ctl,
                "helper",
                side_effect=RuntimeError("The firewall helper is not installed"),
            ),
        ):
            ctl.sync(s, {}, [])
        self.assertIn("not installed", s["fwError"])
        self.assertFalse(s["ksOn"])

    def test_state_round_trips_and_keeps_user_choices(self):
        with (
            tempfile.TemporaryDirectory() as tmp,
            patch.object(ctl, "STATE", Path(tmp) / "q/vpn.json"),
        ):
            with ctl.locked() as s:
                s["settings"]["killswitch"] = "auto"
                s["rules"] = ["10.0.0.0/8"]
            again = ctl.load()
            self.assertEqual(again["settings"]["killswitch"], "auto")
            self.assertEqual(again["rules"], ["10.0.0.0/8"])
            self.assertTrue(again["settings"]["reconnect"])  # default filled in


class HelperVersionTests(unittest.TestCase):
    UP = {"u1": {"iface": "tun0", "state": "connected", "ip6": False}}

    def run_sync(self, result):
        with (
            tempfile.TemporaryDirectory() as tmp,
            patch.object(ctl, "STATE", Path(tmp) / "vpn.json"),
        ):
            s = ctl.load()
        s["profiles"] = {
            "u1": {
                "endpoints": [
                    {"host": "h", "port": 1, "proto": "udp", "ips": ["203.0.113.7"]}
                ]
            }
        }
        with (
            patch.object(ctl, "physical_default", return_value=("192.168.1.1", "eth0")),
            patch.object(ctl, "bypass_path", return_value=""),
            patch.object(ctl, "helper", return_value=result),
        ):
            ctl.sync(s, self.UP, [{"uuid": "u1"}])
        return s

    def test_an_old_helper_is_called_out_instead_of_trusted(self):
        s = self.run_sync({"ok": True, "warnings": []})
        self.assertIn("out of date", s["fwError"])

    def test_the_current_helper_raises_no_complaint(self):
        s = self.run_sync({"ok": True, "warnings": [], "version": fw.VERSION})
        self.assertEqual(s["fwError"], "")
        self.assertEqual(fw.VERSION, ctl.HELPER_VERSION)

    def test_helper_version_is_checked_once_per_helper_file(self):
        s = {"helperVersion": 0, "helperCheckStamp": ""}
        with (
            patch.object(ctl, "helper_stamp", return_value="stamp1"),
            patch.object(
                ctl, "helper", return_value={"ok": True, "version": 6}
            ) as helper,
        ):
            self.assertEqual(ctl.helper_version(s), 6)
            self.assertEqual(ctl.helper_version(s), 6)
            self.assertEqual(helper.call_count, 1)
        with (
            patch.object(ctl, "helper_stamp", return_value="stamp2"),
            patch.object(ctl, "helper", side_effect=RuntimeError("denied")) as helper,
        ):
            self.assertEqual(ctl.helper_version(s), 0)
            self.assertEqual(helper.call_count, 1)
            self.assertEqual(s["helperCheckStamp"], "stamp2")

    def test_helper_install_asks_pkexec_for_the_current_copy(self):
        with (
            tempfile.TemporaryDirectory() as tmp,
            patch.object(ctl, "STATE", Path(tmp) / "vpn.json"),
            patch.object(ctl, "INSTALLER", HERE / "install-vpn-helper.sh"),
            patch.object(ctl, "helper_stamp", return_value="newstamp"),
            patch.dict(ctl.os.environ, {"USER": "alice"}),
            patch.object(ctl.shutil, "which", return_value="/usr/bin/pkexec"),
            patch.object(ctl, "ensure_polkit_agent"),
            patch.object(ctl, "run", return_value=(0, "Installed", "")) as run,
        ):
            self.assertEqual(ctl.cmd_helper("install"), {"ok": True})
            args = run.call_args[0][0]
            self.assertEqual(args[:2], ["pkexec", "/usr/bin/env"])
            self.assertIn("QS_VPN_USER=alice", args)
            self.assertIn(str(ctl.INSTALLER), args)
            s = ctl.load()
            self.assertEqual(s["helperVersion"], ctl.HELPER_VERSION)
            self.assertEqual(s["helperCheckStamp"], "newstamp")
            self.assertEqual(s["helperAuto"], "")

    def test_helper_install_reports_cancelled_or_missing_pkexec(self):
        with (
            tempfile.TemporaryDirectory() as tmp,
            patch.object(ctl, "STATE", Path(tmp) / "vpn.json"),
            patch.object(ctl, "INSTALLER", HERE / "install-vpn-helper.sh"),
            patch.object(ctl.shutil, "which", return_value=None),
        ):
            with self.assertRaises(ctl.VpnError) as cm:
                ctl.cmd_helper("install")
            self.assertIn("pkexec", str(cm.exception))
            self.assertIn("Manual fallback", cm.exception.detail)
        with (
            patch.object(ctl, "INSTALLER", HERE / "install-vpn-helper.sh"),
            patch.object(ctl.shutil, "which", return_value="/usr/bin/pkexec"),
            patch.object(ctl, "ensure_polkit_agent"),
            patch.object(ctl, "run", return_value=(126, "", "dismissed")),
        ):
            with self.assertRaises(ctl.VpnError) as cm:
                ctl.cmd_helper("update")
            self.assertIn("cancelled", str(cm.exception))

    def test_tick_auto_installs_an_outdated_helper_once_per_boot(self):
        with (
            tempfile.TemporaryDirectory() as tmp,
            patch.object(ctl, "STATE", Path(tmp) / "vpn.json"),
            patch.object(ctl, "INSTALLER", HERE / "install-vpn-helper.sh"),
            patch.object(ctl, "read", return_value="boot-a"),
            patch.object(ctl, "snapshot", return_value=([], {}, "", {})),
            patch.object(ctl, "helper_version", return_value=0),
            patch.object(ctl, "helper_stamp", return_value="oldstamp"),
            patch.object(ctl.shutil, "which", return_value="/usr/bin/pkexec"),
            patch.object(ctl.subprocess, "Popen") as popen,
        ):
            ctl.cmd_tick()
            ctl.cmd_tick()
            self.assertEqual(popen.call_count, 1)
            args = popen.call_args[0][0]
            self.assertEqual(args[-2:], ["helper", "install"])


class BootReconnectTests(unittest.TestCase):
    def run_tick(self, *, autoconnect, reconnect, last="u-last", profiles=None, network=True):
        with tempfile.TemporaryDirectory() as tmp:
            with patch.object(ctl, "STATE", Path(tmp) / "vpn.json"):
                with ctl.locked() as state:
                    state["settings"]["autoconnect"] = autoconnect
                    state["settings"]["reconnect"] = reconnect
                    state["last"] = last
                with (
                    patch.object(ctl, "read", return_value="boot-new"),
                    patch.object(
                        ctl,
                        "snapshot",
                        return_value=(profiles if profiles is not None else [{"uuid": "u-last"}], {}, "", {}),
                    ),
                    patch.object(ctl, "helper_version", return_value=ctl.HELPER_VERSION),
                    patch.object(ctl, "helper_stamp", return_value="stamp"),
                    patch.object(ctl, "network_ready", return_value=network),
                    patch.object(ctl.subprocess, "Popen") as popen,
                ):
                    ctl.cmd_tick()
                    saved = ctl.load()
                    return saved, popen

    def test_boot_connection_waits_for_the_network_and_is_not_a_failure(self):
        saved, popen = self.run_tick(autoconnect=True, reconnect=False, network=False)
        self.assertEqual(saved["wanted"], "u-last")
        self.assertEqual(saved["bootPending"], "u-last")
        self.assertEqual(saved["fails"], 0)
        self.assertEqual(saved["tried"], 0)
        self.assertTrue(saved["waitNet"])
        popen.assert_not_called()

    def test_boot_connection_starts_as_soon_as_the_network_is_ready(self):
        saved, popen = self.run_tick(autoconnect=True, reconnect=False, network=True)
        self.assertFalse(saved["waitNet"])
        self.assertEqual(popen.call_count, 1)

    def test_quiet_connect_without_network_does_nothing(self):
        with tempfile.TemporaryDirectory() as tmp:
            with patch.object(ctl, "STATE", Path(tmp) / "vpn.json"):
                with ctl.locked() as state:
                    state["wanted"] = "u-last"
                    state["bootPending"] = "u-last"
                with patch.object(ctl, "network_ready", return_value=False), patch.object(ctl, "scan_profiles") as scan:
                    self.assertEqual(ctl.cmd_connect("u-last", quiet=True), {"ok": True})
                    scan.assert_not_called()
                self.assertEqual(ctl.load()["fails"], 0)

    def test_network_ready_needs_connected_state_and_a_physical_route(self):
        route = ([{"dev": "wlan0", "gateway": "192.168.1.1", "metric": 600}])
        def fake(state, routes):
            def run(args, **kw):
                if args[0] == "nmcli":
                    return 0, state + "\n", ""
                return 0, json.dumps(routes), ""
            return run
        with patch.object(ctl, "run", fake("connected", route)):
            self.assertTrue(ctl.network_ready())
        with patch.object(ctl, "run", fake("connecting", route)):
            self.assertFalse(ctl.network_ready())
        with patch.object(ctl, "run", fake("connected", [])):
            self.assertFalse(ctl.network_ready())
        with patch.object(ctl, "run", fake("connected", [{"dev": "tun0", "metric": 50}])):
            self.assertFalse(ctl.network_ready())

    def test_strict_network_ready_needs_working_internet_too(self):
        route = [{"dev": "wlan0", "gateway": "192.168.1.1", "metric": 600}]
        def fake(connectivity):
            def run(args, **kw):
                if args[0] == "nmcli":
                    return 0, ("connected" if "STATE" in args else connectivity) + "\n", ""
                return 0, json.dumps(route), ""
            return run
        with patch.object(ctl, "run", fake("full")):
            with patch.object(ctl, "internet_reachable", return_value=True):
                self.assertTrue(ctl.network_ready(strict=True))
            with patch.object(ctl, "internet_reachable", return_value=False):
                self.assertFalse(ctl.network_ready(strict=True))
                self.assertTrue(ctl.network_ready())  # plain check is unchanged
        with patch.object(ctl, "run", fake("portal")):
            with patch.object(ctl, "internet_reachable", return_value=True):
                self.assertFalse(ctl.network_ready(strict=True))

    def test_start_on_boot_connects_last_success_even_when_auto_reconnect_is_off(self):
        saved, popen = self.run_tick(autoconnect=True, reconnect=False)
        self.assertEqual(saved["wanted"], "u-last")
        self.assertEqual(saved["bootPending"], "u-last")
        self.assertEqual(popen.call_count, 1)
        self.assertEqual(popen.call_args.args[0][-1], "reconnect")

    def test_start_on_boot_off_does_not_connect_the_remembered_server(self):
        saved, popen = self.run_tick(autoconnect=False, reconnect=True)
        self.assertEqual(saved["wanted"], "")
        self.assertEqual(saved["bootPending"], "")
        popen.assert_not_called()

    def test_missing_remembered_profile_is_cleared_without_starting_a_connection(self):
        saved, popen = self.run_tick(autoconnect=True, reconnect=False, profiles=[])
        self.assertEqual(saved["wanted"], "")
        self.assertEqual(saved["last"], "")
        self.assertEqual(saved["bootPending"], "")
        popen.assert_not_called()

    def test_disabling_start_on_boot_cancels_a_pending_boot_connection(self):
        with tempfile.TemporaryDirectory() as tmp:
            with patch.object(ctl, "STATE", Path(tmp) / "vpn.json"):
                with ctl.locked() as state:
                    state["settings"]["autoconnect"] = True
                    state["last"] = "u-last"
                    state["wanted"] = "u-last"
                    state["bootPending"] = "u-last"
                with patch.object(ctl, "snapshot"):
                    ctl.cmd_set("autoconnect", "no")
                saved = ctl.load()
                self.assertEqual(saved["wanted"], "")
                self.assertEqual(saved["bootPending"], "")

    def test_queued_boot_request_cannot_connect_after_it_was_cancelled(self):
        with tempfile.TemporaryDirectory() as tmp:
            with patch.object(ctl, "STATE", Path(tmp) / "vpn.json"):
                with ctl.locked() as state:
                    state["settings"]["autoconnect"] = False
                    state["settings"]["reconnect"] = False
                    state["last"] = "u-last"
                    state["wanted"] = ""
                    state["bootPending"] = ""
                self.assertEqual(ctl.cmd_connect("u-last", quiet=True), {"ok": True})
                self.assertEqual(ctl.load()["wanted"], "")


class ActionTests(unittest.TestCase):
    def test_split_add_validates_and_normalises(self):
        with (
            tempfile.TemporaryDirectory() as tmp,
            patch.object(ctl, "STATE", Path(tmp) / "vpn.json"),
            patch.object(ctl, "snapshot"),
        ):
            ctl.cmd_split("add", "192.168.5.9/24")
            ctl.cmd_split("add", "192.168.5.0/24")
            self.assertEqual(ctl.load()["rules"], ["192.168.5.0/24"])
            with self.assertRaises(RuntimeError):
                ctl.cmd_split("add", "everything")
            with self.assertRaises(RuntimeError):
                ctl.cmd_split("add", "0.0.0.0/0")
            ctl.cmd_split("del", "192.168.5.0/24")
            self.assertEqual(ctl.load()["rules"], [])

    def test_split_lan_adds_all_three_private_networks_once(self):
        with (
            tempfile.TemporaryDirectory() as tmp,
            patch.object(ctl, "STATE", Path(tmp) / "vpn.json"),
            patch.object(ctl, "snapshot"),
        ):
            ctl.cmd_split("lan")
            ctl.cmd_split("lan")
            self.assertEqual(
                ctl.load()["rules"],
                ["10.0.0.0/8", "172.16.0.0/12", "192.168.0.0/16"],
            )

    def test_set_rejects_unknown_values(self):
        with (
            tempfile.TemporaryDirectory() as tmp,
            patch.object(ctl, "STATE", Path(tmp) / "vpn.json"),
            patch.object(ctl, "snapshot"),
        ):
            ctl.cmd_set("killswitch", "always")
            self.assertEqual(ctl.load()["settings"]["killswitch"], "always")
            with self.assertRaises(RuntimeError):
                ctl.cmd_set("killswitch", "sometimes")
            with self.assertRaises(RuntimeError):
                ctl.cmd_set("lan", "maybe")

    def test_geo_lookup_normalises_and_remembers_the_country_per_server(self):
        reply = json.dumps(
            {
                "success": True,
                "ip": "198.51.100.9",
                "country": "Switzerland",
                "country_code": "ch",
                "city": "Zurich",
                "connection": {"isp": "Example AG"},
            }
        )
        with (
            tempfile.TemporaryDirectory() as tmp,
            patch.object(ctl, "STATE", Path(tmp) / "vpn.json"),
        ):
            with ctl.locked() as s:
                s["since"] = {"uuid": "u1", "t": 1}
                s["profiles"]["u1"] = {}
            with patch.object(ctl, "run", return_value=(0, reply, "")):
                got = ctl.cmd_geo("wg0")["geo"]
            self.assertEqual(
                (got["cc"], got["city"], got["isp"]), ("CH", "Zurich", "Example AG")
            )
            s = ctl.load()
            self.assertEqual(s["geo"]["uuid"], "u1")
            self.assertEqual(s["profiles"]["u1"]["cc"], "CH")

    def test_geo_lookup_takes_the_country_most_services_agree_on(self):
        def fake_run(args, stdin=None, timeout=45):
            url = args[-1]
            if "ipwho" in url:
                return (
                    0,
                    json.dumps(
                        {
                            "success": True,
                            "ip": "203.0.113.5",
                            "country": "Netherlands",
                            "country_code": "NL",
                            "city": "Amsterdam",
                        }
                    ),
                    "",
                )
            if "ipinfo" in url:
                return (
                    0,
                    json.dumps(
                        {"ip": "203.0.113.5", "country": "DE", "city": "Frankfurt"}
                    ),
                    "",
                )
            if "ip-api" in url:
                return (
                    0,
                    json.dumps(
                        {
                            "status": "success",
                            "query": "203.0.113.5",
                            "country": "Germany",
                            "countryCode": "DE",
                            "city": "Frankfurt",
                            "isp": "Example",
                        }
                    ),
                    "",
                )
            if "country.is" in url:
                return 0, json.dumps({"ip": "203.0.113.5", "country": "DE"}), ""
            return 7, "", "unreachable"

        with patch.object(ctl, "run", side_effect=fake_run):
            got = ctl.geo_lookup("wg0")
        self.assertEqual(
            (got["cc"], got["country"], got["city"], got["votes"]),
            ("DE", "Germany", "Frankfurt", "3/4"),
        )

    def test_geo_lookup_ignores_answers_for_another_address_and_bad_codes(self):
        def fake_run(args, stdin=None, timeout=45):
            url = args[-1]
            if "ipwho" in url:
                return (
                    0,
                    json.dumps(
                        {"success": True, "ip": "203.0.113.5", "country_code": "uk"}
                    ),
                    "",
                )
            if "ipinfo" in url:
                return 0, json.dumps({"ip": "198.51.100.1", "country": "US"}), ""
            if "country.is" in url:
                return 0, json.dumps({"ip": "203.0.113.5", "country": "XX"}), ""
            return 7, "", "unreachable"

        with patch.object(ctl, "run", side_effect=fake_run):
            got = ctl.geo_lookup("wg0")
        self.assertEqual((got["cc"], got["votes"]), ("GB", "1/1"))

    def test_geo_that_saw_the_home_address_shows_the_servers_country(self):
        def fake_run(args, stdin=None, timeout=45):
            url = args[-1]
            if (
                "--interface" in args
            ):  # the lookup "through the tunnel" leaked: it saw home
                return (
                    0,
                    json.dumps({"ip": "5.6.7.8", "country": "IR", "city": "Tehran"}),
                    "",
                )
            if "ipinfo.io/37.120.156.29" in url:
                return (
                    0,
                    json.dumps(
                        {
                            "ip": "37.120.156.29",
                            "country": "PL",
                            "city": "Warsaw",
                            "org": "AS9009 M247 Europe SRL",
                        }
                    ),
                    "",
                )
            return 7, "", "unreachable"

        with (
            tempfile.TemporaryDirectory() as tmp,
            patch.object(ctl, "STATE", Path(tmp) / "vpn.json"),
        ):
            with ctl.locked() as s:
                s["since"] = {"uuid": "u1", "t": 1}
                s["profiles"]["u1"] = {
                    "endpoints": [
                        {
                            "host": "37.120.156.29",
                            "port": 443,
                            "proto": "udp",
                            "ips": ["37.120.156.29"],
                        }
                    ]
                }
            with patch.object(ctl, "run", side_effect=fake_run):
                got = ctl.cmd_geo("tun0")["geo"]
            self.assertEqual((got["cc"], got["city"], got["ip"]), ("PL", "Warsaw", ""))
            self.assertEqual(ctl.load()["profiles"]["u1"]["cc"], "PL")

    def test_servers_replaces_a_wrong_saved_country_from_the_servers_address(self):
        def fake_run(args, stdin=None, timeout=45):
            if "ipinfo.io/37.120.156.29" in args[-1]:
                return (
                    0,
                    json.dumps(
                        {"ip": "37.120.156.29", "country": "PL", "city": "Warsaw"}
                    ),
                    "",
                )
            return 7, "", "unreachable"

        with (
            tempfile.TemporaryDirectory() as tmp,
            patch.object(ctl, "STATE", Path(tmp) / "vpn.json"),
        ):
            with ctl.locked() as s:
                s["profiles"]["u1"] = {
                    "cc": "IR",
                    "country": "Iran",
                    "endpoints": [
                        {
                            "host": "37.120.156.29",
                            "port": 443,
                            "proto": "udp",
                            "ips": [],
                        }
                    ],
                }
                s["profiles"]["u2"] = {}  # no known server: left alone
            with patch.object(ctl, "run", side_effect=fake_run):
                self.assertEqual(ctl.cmd_servers()["updated"], 1)
            s = ctl.load()
            self.assertEqual(
                (s["profiles"]["u1"]["cc"], s["profiles"]["u1"]["city"]),
                ("PL", "Warsaw"),
            )
            self.assertNotIn("cc", s["profiles"]["u2"])

    def test_geo_answer_for_a_server_that_was_replaced_is_not_shown(self):
        reply = json.dumps(
            {"success": True, "ip": "198.51.100.9", "country_code": "CH"}
        )
        with (
            tempfile.TemporaryDirectory() as tmp,
            patch.object(ctl, "STATE", Path(tmp) / "vpn.json"),
        ):
            with ctl.locked() as s:
                s["since"] = {"uuid": "u1", "t": 1}
                s["profiles"]["u1"] = {}
                s["profiles"]["u2"] = {}

            def switch_then_answer(args, stdin=None, timeout=45):
                with ctl.locked() as st:
                    st["since"] = {"uuid": "u2", "t": 2}
                return 0, reply, ""

            with patch.object(ctl, "run", side_effect=switch_then_answer):
                ctl.cmd_geo("wg0", "10.0.0.2")
            s = ctl.load()
            self.assertEqual(s["geo"]["uuid"], "u1")
            self.assertNotIn("cc", s["profiles"]["u2"])


class LoginTests(unittest.TestCase):
    PROFILE = {"uuid": "u1", "name": "work", "type": "openvpn", "needsAuth": True}

    def connect(self, tmp, creds, up_error=None, hint="", profile=None, last=""):
        """Run cmd_connect against a fake NetworkManager."""
        calls = []

        def fake_nm(*args, **kw):
            calls.append(args)
            if "up" in args and up_error:
                raise RuntimeError(up_error)
            return ""

        with (
            patch.object(ctl, "STATE", Path(tmp) / "vpn.json"),
            patch.object(ctl, "scan_profiles", return_value=[profile or self.PROFILE]),
            patch.object(ctl, "scan_active", return_value={}),
            patch.object(ctl, "snapshot", return_value=([], {}, "", {})),
            patch.object(ctl, "run", return_value=(0, "", "")),
            patch.object(ctl, "endpoint_ips", return_value=[]),
            patch.object(ctl, "failure_lines", return_value=[hint] if hint else []),
            patch.object(ctl, "nm", side_effect=fake_nm),
        ):
            if last:
                with ctl.locked() as state:
                    state["last"] = last
            try:
                ctl.cmd_connect("u1", creds)
                error = None
            except RuntimeError as e:
                error = str(e)
                self.detail = getattr(e, "detail", "")
            return calls, error, ctl.load()

    def test_credentials_are_read_without_waiting_for_the_pipe_to_close(self):
        # The card writes the login and keeps its end of the pipe open.
        # Reading until end of file would wait forever.
        import subprocess, sys

        code = (
            "import importlib.util,sys;"
            "spec=importlib.util.spec_from_file_location('c',sys.argv[1]);"
            "m=importlib.util.module_from_spec(spec);spec.loader.exec_module(m);"
            "print(m.read_credentials())"
        )
        p = subprocess.Popen(
            [sys.executable, "-c", code, str(HERE / "vpn-ctl.py")],
            stdin=subprocess.PIPE,
            stdout=subprocess.PIPE,
            text=True,
        )
        p.stdin.write("alice\np@ss word\n")
        p.stdin.flush()  # the pipe stays open, like the card's
        try:
            out = p.stdout.readline()  # a hang here would time the test out
        finally:
            p.stdin.close()
            p.wait(timeout=5)
            p.stdout.close()
        self.assertEqual(out.strip(), "('alice', 'p@ss word')")

    def test_empty_or_partial_input_means_no_login(self):
        import io

        self.assertIsNone(ctl.read_credentials(io.StringIO("\n")))
        self.assertIsNone(ctl.read_credentials(io.StringIO("alice\n\n")))
        self.assertIsNone(ctl.read_credentials(io.StringIO("")))
        self.assertEqual(ctl.read_credentials(io.StringIO("a\r\nb\r\n")), ("a", "b"))

    def test_first_login_is_stored_in_networkmanager_and_remembered_after_success(self):
        with tempfile.TemporaryDirectory() as tmp:
            calls, error, s = self.connect(tmp, ("alice", "secret"))
            self.assertIsNone(error)
            modify = next(c for c in calls if "modify" in c)
            self.assertIn("username=alice", modify)
            self.assertIn("password=secret", modify)
            self.assertIn("password-flags=0", modify)
            self.assertTrue(s["profiles"]["u1"]["authSaved"])
            self.assertEqual(s["last"], "u1")

    def test_the_login_is_kept_after_a_failure_that_is_not_about_it(self):
        with tempfile.TemporaryDirectory() as tmp:
            _, error, s = self.connect(
                tmp, ("alice", "secret"), up_error="Timed out", last="u-previous"
            )
            self.assertEqual(error, "Timed out")
            self.assertTrue(s["profiles"]["u1"]["authSaved"])
            self.assertEqual(s["last"], "u-previous")

    def test_wrong_password_asks_again_and_shows_the_reason(self):
        with tempfile.TemporaryDirectory() as tmp:
            with patch.object(ctl, "STATE", Path(tmp) / "vpn.json"):
                with ctl.locked() as s:
                    s["profiles"]["u1"] = {"authSaved": True}
            saved = dict(self.PROFILE, needsAuth=False)
            _, error, s = self.connect(
                tmp,
                None,
                up_error="Connection activation failed",
                hint="AUTH_FAILED",
                profile=saved,
            )
            self.assertEqual(error, "Connection activation failed (AUTH_FAILED)")
            self.assertFalse(s["profiles"]["u1"]["authSaved"])

    def test_missing_login_is_reported_before_anything_is_changed(self):
        with tempfile.TemporaryDirectory() as tmp:
            calls, error, _ = self.connect(tmp, None)
            self.assertIn("user name and password", error)
            self.assertFalse(any("up" in c for c in calls))

    def test_failure_hint_picks_the_last_openvpn_problem(self):
        log = (
            "Dec 16 10:00:01 pc nm-openvpn[12]: Options error: Unrecognized option or missing parameter(s)\n"
            "Dec 16 10:00:02 pc NetworkManager[1]: <info>  something unrelated\n"
            "Dec 16 10:00:03 pc nm-openvpn[12]: AUTH: Received control message: AUTH_FAILED\n"
        )
        with patch.object(ctl, "run", return_value=(0, log, "")):
            self.assertEqual(
                ctl.failure_hint(), "AUTH: Received control message: AUTH_FAILED"
            )
        with patch.object(ctl, "run", return_value=(1, "", "no access")):
            self.assertEqual(ctl.failure_hint(), "")


class EmbeddedLoginTests(unittest.TestCase):
    def test_login_file_next_to_the_config(self):
        with tempfile.TemporaryDirectory() as tmp:
            (Path(tmp) / "creds.txt").write_text("bob\nhunter2\n")
            self.assertEqual(
                ctl.embedded_login("client\nauth-user-pass creds.txt\n", tmp),
                ("bob", "hunter2"),
            )
            self.assertEqual(
                ctl.embedded_login('auth-user-pass "creds.txt"', tmp),
                ("bob", "hunter2"),
            )

    def test_inline_block(self):
        text = "client\n<auth-user-pass>\nbob\nhunter2\n</auth-user-pass>\n"
        self.assertEqual(ctl.embedded_login(text, "/nonexistent"), ("bob", "hunter2"))

    def test_nothing_to_read(self):
        with tempfile.TemporaryDirectory() as tmp:
            self.assertIsNone(ctl.embedded_login("client\nauth-user-pass\n", tmp))
            self.assertIsNone(ctl.embedded_login("auth-user-pass stdin\n", tmp))
            self.assertIsNone(ctl.embedded_login("auth-user-pass missing.txt\n", tmp))
            (Path(tmp) / "half.txt").write_text("onlyuser\n")
            self.assertIsNone(ctl.embedded_login("auth-user-pass half.txt\n", tmp))

    def test_import_saves_the_login_from_the_file(self):
        calls = []

        def fake_nm(*args, **kw):
            calls.append(args)
            return "Connection 'work' (11111111-2222-3333-4444-555555555555) successfully added."

        with tempfile.TemporaryDirectory() as tmp:
            conf = Path(tmp) / "work.ovpn"
            (Path(tmp) / "pw.txt").write_text("bob\nhunter2\n")
            conf.write_text(
                "client\nremote vpn.example.com 1194\nauth-user-pass pw.txt\n"
            )
            with (
                patch.object(ctl, "STATE", Path(tmp) / "vpn.json"),
                patch.object(ctl, "plugins", return_value={"openvpn": True}),
                patch.object(ctl, "ensure_password_type"),
                patch.object(ctl, "nm", side_effect=fake_nm),
            ):
                got = ctl.cmd_import(str(conf))
                s = ctl.load()
        self.assertTrue(got["login"])
        self.assertTrue(s["profiles"][got["uuid"]]["authSaved"])
        modify = next(c for c in calls if "vpn.secrets" in c)
        self.assertIn("username=bob", modify)
        self.assertIn("password=hunter2", modify)


class SplitSiteTests(unittest.TestCase):
    def test_site_names_are_cleaned_up(self):
        self.assertEqual(
            ctl.clean_domain("https://www.Example.com/page?x=1"), "www.example.com"
        )
        self.assertEqual(ctl.clean_domain("*.example.com"), "example.com")
        self.assertEqual(ctl.clean_domain("example.com:8443"), "example.com")
        self.assertEqual(ctl.clean_domain("bücher.de"), "xn--bcher-kva.de")
        for bad in (
            "",
            "everything",
            "10.0.0.256",
            "1.2.3.4",
            "exa mple.com",
            "-a.com",
        ):
            self.assertEqual(ctl.clean_domain(bad), "", bad)

    def test_lookup_returns_host_networks_and_skips_useless_answers(self):
        answers = [
            (2, 1, 6, "", ("93.184.216.34", 0)),
            (2, 1, 6, "", ("93.184.216.34", 0)),
            (10, 1, 6, "", ("2606:2800:220:1::1", 0, 0, 0)),
            (2, 1, 6, "", ("0.0.0.0", 0)),
            (2, 1, 6, "", ("127.0.0.1", 0)),
        ]
        with patch.object(ctl.socket, "getaddrinfo", return_value=answers):
            self.assertEqual(
                ctl.lookup("example.com"),
                ["2606:2800:220:1::1/128", "93.184.216.34/32"],
            )
        with patch.object(ctl.socket, "getaddrinfo", side_effect=OSError):
            self.assertEqual(ctl.lookup("nope.example"), [])

    def test_adding_a_site_stores_it_and_its_addresses_become_split_rules(self):
        with (
            tempfile.TemporaryDirectory() as tmp,
            patch.object(ctl, "STATE", Path(tmp) / "vpn.json"),
            patch.object(ctl, "snapshot"),
            patch.object(ctl, "lookup", return_value=["93.184.216.34/32"]),
        ):
            ctl.cmd_split("add", "https://Example.com/x")
            ctl.cmd_split("add", "192.168.5.9/24")
            s = ctl.load()
            self.assertEqual(s["domains"], ["example.com"])
            self.assertEqual(
                ctl.split_networks(s), ["93.184.216.34/32", "192.168.5.0/24"]
            )
            self.assertTrue(ctl.has_split(s))
            ctl.cmd_split("del", "example.com")
            s = ctl.load()
            self.assertEqual((s["domains"], s["domainIps"]), ([], {}))

    def test_a_name_that_does_not_resolve_is_refused(self):
        with (
            tempfile.TemporaryDirectory() as tmp,
            patch.object(ctl, "STATE", Path(tmp) / "vpn.json"),
            patch.object(ctl, "snapshot"),
            patch.object(ctl, "lookup", return_value=[]),
        ):
            with self.assertRaises(RuntimeError):
                ctl.cmd_split("add", "no-such-site.example")
            self.assertEqual(ctl.load()["domains"], [])
            with self.assertRaises(RuntimeError):
                ctl.cmd_split("add", "not a site")

    def test_addresses_are_looked_up_again_when_old_and_kept_when_the_lookup_fails(
        self,
    ):
        s = {
            "domains": ["example.com"],
            "domainIps": {"example.com": {"ips": ["1.1.1.1/32"], "t": 0}},
        }
        with patch.object(ctl, "lookup", return_value=["2.2.2.2/32"]):
            ctl.refresh_domains(s)
        self.assertEqual(s["domainIps"]["example.com"]["ips"], ["2.2.2.2/32"])
        s["domainIps"]["example.com"]["t"] = 0
        with patch.object(ctl, "lookup", return_value=[]):
            ctl.refresh_domains(s)
        self.assertEqual(s["domainIps"]["example.com"]["ips"], ["2.2.2.2/32"])
        with patch.object(ctl, "lookup") as fresh:  # recent enough: no new lookup
            ctl.refresh_domains(s)
            fresh.assert_not_called()

    def test_split_mode_turns_on_with_only_a_site(self):
        s = {
            "settings": dict(ctl.DEFAULTS, split="include"),
            "rules": [],
            "apps": [],
            "wanted": "",
            "last": "",
            "domains": ["example.com"],
            "domainIps": {"example.com": {"ips": ["93.184.216.34/32"], "t": 1}},
            "profiles": {},
        }
        with (
            patch.object(ctl, "physical_default", return_value=("192.168.1.1", "eth0")),
            patch.object(ctl, "bypass_path", return_value=""),
        ):
            cfg_ = ctl.desired(s, {"u1": {"iface": "tun0"}}, [])
        self.assertEqual(cfg_["split"]["mode"], "include")
        self.assertEqual(cfg_["split"]["cidrs"], ["93.184.216.34/32"])


class RuleListTests(unittest.TestCase):
    def test_parse_list_reads_common_formats_and_refuses_blanket_rules(self):
        text = """
        # comment
        payload:
          - '203.0.113.0/24'
          - IP-CIDR,198.51.100.0/24,no-resolve
          - DOMAIN-SUFFIX,Example.com
          - DOMAIN,www.example.org
        2001:db8::/32
        example.net
        0.0.0.0/0
        ::/0
        domain:0-100khodro.com
        full:full.example.net
        https://www.site.example/path
        keyword:ads
        regexp:.*\\.example
        include:other
        1.2.3.4 # trailing note
        """
        got = ctl.parse_list(text)
        self.assertEqual(
            got["rules"],
            [
                "203.0.113.0/24",
                "198.51.100.0/24",
                "2001:db8::/32",
                "1.2.3.4/32",
            ],
        )
        self.assertEqual(
            got["domains"],
            [
                "example.com",
                "www.example.org",
                "example.net",
                "0-100khodro.com",
                "full.example.net",
                "www.site.example",
            ],
        )
        self.assertEqual(got["skipped"], 5)

    def test_parse_list_skips_damaged_lines_and_caps_large_lists(self):
        text = (
            "\ufeff203.0.113.0/24\r\n"
            "203.0.113.0/24\r\n"
            "0.0.0.0/0\r\n"
            "::/0\r\n"
            "0.0.0.0/1\r\n"
            "::/1\r\n"
            "10.0.0.0/8\r\n"
            "192.0.2.0/33\r\n"
            "not a rule\r\n"
            + "1" * 5000 + "\r\n"
            "\ufffd\ufffd\ufffd\r\n"
            "2001:db8::/32\r\n"
            "DOMAIN-SUFFIX,site.example\r\n"
        )
        got = ctl.parse_list(text)
        self.assertEqual(
            got["rules"], ["203.0.113.0/24", "10.0.0.0/8", "2001:db8::/32"]
        )
        self.assertEqual(got["domains"], ["site.example"])
        self.assertEqual(got["skipped"], 8)

        many = "\n".join(
            f"198.18.{i // 128}.{(i % 128) * 2}" for i in range(ctl.MAX_SPLIT_NETWORKS + 5)
        )
        got = ctl.parse_list(many)
        self.assertEqual(len(got["rules"]), ctl.MAX_SPLIT_NETWORKS)
        self.assertEqual(got["skipped"], 5)

    def test_clean_networks_drops_damaged_entries_and_merges_prefixes(self):
        s = {
            "rules": [
                "192.168.1.77/24",
                "10.0.0.0/25",
                "10.0.0.128/25",
                "broken",
                "0.0.0.0/0",
                "::/0",
            ],
            "domains": ["site.example"],
            "domainIps": {"site.example": {"ips": ["93.184.216.34/32"]}},
            "lists": [
                {
                    "enabled": True,
                    "rules": ["2001:db8::/32", "10.0.0.42/32"],
                    "domains": [],
                    "domainIps": {},
                }
            ],
        }
        self.assertEqual(
            ctl.split_networks(s),
            ["10.0.0.0/24", "93.184.216.34/32", "192.168.1.0/24", "2001:db8::/32"],
        )

    def test_fetch_list_survives_non_utf8_bytes(self):
        class P:
            returncode = 0
            stderr = b""
            stdout = b"203.0.113.0/24\n\xff\xfe\n"

        with patch.object(ctl.subprocess, "run", return_value=P()):
            text = ctl.fetch_list("https://rules.example/list.txt")
        got = ctl.parse_list(text)
        self.assertEqual(got["rules"], ["203.0.113.0/24"])
        self.assertEqual(got["domains"], [])
        self.assertGreaterEqual(got["skipped"], 1)

    def test_a_list_of_only_bad_rules_keeps_the_last_good_entries(self):
        url = "https://rules.example/list.txt"
        payload = {"text": "203.0.113.0/24\n"}
        with (
            tempfile.TemporaryDirectory() as tmp,
            patch.object(ctl, "STATE", Path(tmp) / "vpn.json"),
            patch.object(ctl, "snapshot"),
            patch.object(
                ctl, "fetch_list", side_effect=lambda u: payload["text"]
            ),
        ):
            added = ctl.cmd_list("add", url)
            payload["text"] = "0.0.0.0/0\n::/0\ngarbage\n" + "x" * 5000
            with self.assertRaises(RuntimeError):
                ctl.cmd_list("update", added["id"])
            s = ctl.load()
            self.assertEqual(s["lists"][0]["rules"], ["203.0.113.0/24"])
            self.assertIn("no addresses", s["lists"][0]["error"])

    def test_load_cleans_damaged_list_state(self):
        with (
            tempfile.TemporaryDirectory() as tmp,
            patch.object(ctl, "STATE", Path(tmp) / "vpn.json"),
        ):
            ctl.STATE.write_text(json.dumps({"lists": [
                "bad-entry",
                {"id": "a", "rules": "oops", "domains": None, "domainIps": []},
            ]}))
            s = ctl.load()
        self.assertEqual(len(s["lists"]), 1)
        self.assertEqual(s["lists"][0]["rules"], [])
        self.assertEqual(s["lists"][0]["domains"], [])
        self.assertEqual(s["lists"][0]["domainIps"], {})

    def test_list_urls_must_be_web_addresses(self):
        for bad in (
            "",
            "file:///etc/passwd",
            "ftp://example.com/list.txt",
            "https://example.com/a b",
            "example.com/list.txt",
        ):
            with self.assertRaises(RuntimeError):
                ctl.valid_list_url(bad)
        self.assertEqual(
            ctl.valid_list_url(" https://example.com/list.txt "),
            "https://example.com/list.txt",
        )

    def test_adding_enabling_updating_and_removing_a_list(self):
        url = "https://rules.example/list.txt"
        payload = {"text": "203.0.113.0/24\ndomain:site.example\n"}
        with (
            tempfile.TemporaryDirectory() as tmp,
            patch.object(ctl, "STATE", Path(tmp) / "vpn.json"),
            patch.object(ctl, "snapshot"),
            patch.object(
                ctl, "fetch_list", side_effect=lambda u: payload["text"]
            ),
        ):
            added = ctl.cmd_list("add", url)
            s = ctl.load()
            self.assertEqual(len(s["lists"]), 1)
            item = s["lists"][0]
            self.assertEqual(item["id"], added["id"])
            self.assertFalse(item["enabled"])
            self.assertEqual(item["rules"], ["203.0.113.0/24"])
            self.assertEqual(item["domains"], ["site.example"])
            self.assertFalse(ctl.has_split(s))
            with self.assertRaises(RuntimeError):
                ctl.cmd_list("add", url)

            ctl.cmd_list("enable", added["id"], "yes")
            s = ctl.load()
            self.assertTrue(s["lists"][0]["enabled"])
            self.assertEqual(s["settings"]["splitLists"], "exclude")
            self.assertEqual(s["settings"]["split"], "off")
            self.assertTrue(ctl.has_split(s))
            with patch.object(ctl, "lookup", return_value=["93.184.216.34/32"]):
                ctl.refresh_domains(s, force=True)
            self.assertEqual(
                ctl.split_networks(s), ["93.184.216.34/32", "203.0.113.0/24"]
            )

            payload["text"] = "198.51.100.0/24\n"
            got = ctl.cmd_list("update", added["id"])
            self.assertTrue(got["changed"])
            s = ctl.load()
            self.assertEqual(s["lists"][0]["rules"], ["198.51.100.0/24"])
            self.assertEqual(s["lists"][0]["domains"], [])
            self.assertEqual(s["lists"][0]["error"], "")
            self.assertNotIn("site.example", s["lists"][0]["domainIps"])

            payload["text"] = "not a list\n"
            with self.assertRaises(RuntimeError):
                ctl.cmd_list("update", added["id"])
            s = ctl.load()
            self.assertEqual(s["lists"][0]["rules"], ["198.51.100.0/24"])
            self.assertIn("no addresses", s["lists"][0]["error"])

            ctl.cmd_list("enable", added["id"], "no")
            self.assertFalse(ctl.load()["lists"][0]["enabled"])
            ctl.cmd_list("del", added["id"])
            s = ctl.load()
            self.assertEqual(s["lists"], [])
            self.assertFalse(ctl.has_split(s))

    def test_refresh_updates_only_enabled_due_lists_and_keeps_old_entries_on_error(
        self,
    ):
        now = 1_700_000_000.0
        with (
            tempfile.TemporaryDirectory() as tmp,
            patch.object(ctl, "STATE", Path(tmp) / "vpn.json"),
            patch.object(ctl, "snapshot"),
        ):
            with ctl.locked() as s:
                s["lists"] = [
                    {
                        "id": "due",
                        "url": "https://one.example/list.txt",
                        "enabled": True,
                        "rules": ["10.0.0.0/8"],
                        "domains": [],
                        "domainIps": {},
                        "skipped": 0,
                        "updated": 0,
                        "checked": 0,
                        "error": "",
                    },
                    {
                        "id": "off",
                        "url": "https://two.example/list.txt",
                        "enabled": False,
                        "rules": ["10.1.0.0/16"],
                        "domains": [],
                        "domainIps": {},
                        "skipped": 0,
                        "updated": 0,
                        "checked": 0,
                        "error": "",
                    },
                    {
                        "id": "fresh",
                        "url": "https://three.example/list.txt",
                        "enabled": True,
                        "rules": ["10.2.0.0/16"],
                        "domains": [],
                        "domainIps": {},
                        "skipped": 0,
                        "updated": now,
                        "checked": now,
                        "error": "",
                    },
                ]
            seen = []

            def fake_fetch(url):
                seen.append(url)
                if url.startswith("https://one."):
                    return "192.0.2.0/24\n"
                raise RuntimeError("offline")

            with (
                patch.object(ctl, "fetch_list", side_effect=fake_fetch),
                patch.object(ctl.time, "time", return_value=now),
            ):
                got = ctl.cmd_list("refresh")
            self.assertEqual(got["updated"], 1)
            s = ctl.load()
            one, off, fresh = (x for x in s["lists"])
            self.assertEqual(one["rules"], ["192.0.2.0/24"])
            self.assertEqual(one["error"], "")
            self.assertEqual(seen, ["https://one.example/list.txt"])
            self.assertEqual(off["rules"], ["10.1.0.0/16"])
            self.assertEqual(fresh["rules"], ["10.2.0.0/16"])

            with ctl.locked() as s:
                s["lists"][0]["checked"] = 1
                s["lists"][1]["enabled"] = True
            with (
                patch.object(
                    ctl,
                    "fetch_list",
                    side_effect=RuntimeError("Could not fetch the list: offline"),
                ),
                patch.object(ctl.time, "time", return_value=now),
            ):
                got = ctl.cmd_list("refresh")
            self.assertEqual(got["updated"], 0)
            s = ctl.load()
            self.assertEqual(s["lists"][0]["rules"], ["192.0.2.0/24"])
            self.assertIn("offline", s["lists"][0]["error"])
            self.assertEqual(s["lists"][1]["rules"], ["10.1.0.0/16"])
            self.assertIn("offline", s["lists"][1]["error"])

    def test_an_enabled_list_feeds_the_split_and_a_disabled_one_does_not(self):
        s = {
            "settings": dict(ctl.DEFAULTS, split="exclude", killswitch="off"),
            "rules": [],
            "domains": [],
            "domainIps": {},
            "apps": [],
            "wanted": "",
            "last": "",
            "profiles": {},
            "lists": [
                {
                    "id": "a",
                    "url": "https://one.example/list.txt",
                    "enabled": True,
                    "rules": ["203.0.113.0/24"],
                    "domains": ["site.example"],
                    "domainIps": {
                        "site.example": {"ips": ["93.184.216.34/32"], "t": 1}
                    },
                },
                {
                    "id": "b",
                    "url": "https://two.example/list.txt",
                    "enabled": False,
                    "rules": ["198.51.100.0/24"],
                    "domains": [],
                    "domainIps": {},
                },
            ],
        }
        concert = {"u1": {"iface": "tun0", "state": "connected"}}
        with (
            patch.object(ctl, "physical_default", return_value=("192.168.1.1", "eth0")),
            patch.object(ctl, "bypass_path", return_value=""),
        ):
            cfg_ = ctl.desired(s, concert, [])
        self.assertEqual(
            cfg_["split"]["cidrs"],
            ["93.184.216.34/32", "203.0.113.0/24"],
        )
        self.assertEqual(cfg_["split"]["mode"], "exclude")
        s["lists"][0]["enabled"] = False
        self.assertFalse(ctl.has_split(s))
        self.assertEqual(ctl.split_networks(s), [])


class LargeSplitListTests(unittest.TestCase):
    def test_helper_accepts_hundreds_of_split_networks_and_refuses_too_many(self):
        # Sparse /32s so collapsing cannot reduce the count.
        many = [f"198.18.{i // 128}.{(i % 128) * 2}" for i in range(300)]
        c = fw.normalise(
            cfg(
                split={
                    "mode": "exclude",
                    "cidrs": many,
                    "gw": "192.168.1.1",
                    "dev": "eth0",
                }
            )
        )
        self.assertEqual(len(c["split"]["cidrs"]), 300)
        cmds, _ = fw.route_plan(c)
        rules = [x for x in cmds if x[2:4] == ["rule", "add"]]
        self.assertEqual(len(rules), 1)
        self.assertEqual(rules[0][-2:], ["lookup", "47111"])
        routes = [x for x in cmds if x[2:4] == ["route", "replace"]]
        self.assertEqual(len(routes), 300)
        self.assertTrue(all(x[-2:] == ["table", "47111"] for x in routes))
        # Adjacent networks are merged so the kernel has fewer routes.
        merged = fw.normalise(cfg(split={"cidrs": [f"10.0.0.{i}/24" for i in range(0)]}))
        self.assertEqual(merged["split"]["cidrs"], [])
        block = [f"10.0.{i}.0/24" for i in range(4)]
        self.assertEqual(
            fw.normalise(cfg(split={"cidrs": block}))["split"]["cidrs"], ["10.0.0.0/22"]
        )
        too_many = [
            f"198.18.{i // 128}.{(i % 128) * 2}" for i in range(fw.MAX_CIDRS + 1)
        ]
        with self.assertRaises(fw.Invalid):
            fw.normalise(cfg(split={"cidrs": too_many}))

    def test_clearing_routes_removes_more_than_the_old_cap_in_one_batch(self):
        calls = []

        def fake_sh(*args, stdin=None):
            calls.append((args, stdin))
            if args[:2] == ("ip", "-j") and args[3:] == ("rule", "show"):
                fam = args[2]
                n = 300 if fam == "-4" else 2
                rules = [{"priority": 50}] * n + [{"priority": 49}, {"priority": 0}]
                return type(
                    "P", (), {"returncode": 0, "stdout": json.dumps(rules), "stderr": ""}
                )()
            return type("P", (), {"returncode": 0, "stdout": "", "stderr": ""})()

        with (
            tempfile.TemporaryDirectory() as tmp,
            patch.object(fw, "SAVE", Path(tmp)),
            patch.object(fw, "sh", side_effect=fake_sh),
        ):
            fw.clear_routes()
        b4 = [c for c in calls if c[0][:3] == ("ip", "-4", "-batch")]
        b6 = [c for c in calls if c[0][:3] == ("ip", "-6", "-batch")]
        self.assertEqual(len(b4), 1)
        self.assertEqual(b4[0][1].count("rule del pref 50"), 300)
        self.assertEqual(b4[0][1].count("rule del pref 49"), 1)
        self.assertEqual(len(b6), 1)
        self.assertEqual(b6[0][1].count("rule del pref 50"), 2)
        flushed = {tuple(c[0]) for c in calls if c[0][0] == "ip" and "flush" in c[0]}
        self.assertIn(("ip", "-4", "route", "flush", "table", "47110"), flushed)
        self.assertIn(("ip", "-4", "route", "flush", "table", "47111"), flushed)
        self.assertIn(("ip", "-6", "route", "flush", "table", "47110"), flushed)
        self.assertIn(("ip", "-6", "route", "flush", "table", "47111"), flushed)

    def test_apply_runs_routes_as_ip_batches(self):
        calls = []

        def fake_sh(*args, stdin=None):
            calls.append((args, stdin))
            if args[:2] == ("ip", "-j") and args[3:] == ("rule", "show"):
                return type(
                    "P", (), {"returncode": 0, "stdout": "[]", "stderr": ""}
                )()
            return type("P", (), {"returncode": 0, "stdout": "", "stderr": ""})()

        c = fw.normalise(
            cfg(
                split={
                    "mode": "include",
                    "cidrs": ["10.0.0.0/24", "10.1.0.0/24"],
                    "iface": "tun0",
                }
            )
        )
        with (
            tempfile.TemporaryDirectory() as tmp,
            patch.object(fw, "SAVE", Path(tmp)),
            patch.object(fw, "load_ruleset"),
            patch.object(fw, "tunnel_dns", return_value=[]),
            patch.object(fw, "sh", side_effect=fake_sh),
        ):
            got = fw.apply(c)
        self.assertTrue(got["ok"])
        batches = [
            x for x in calls if x[0][:2] == ("ip", "-4") and "-batch" in x[0]
        ]
        self.assertEqual(len(batches), 1)
        self.assertIn("route replace 10.0.0.0/24 dev tun0", batches[0][1])
        self.assertIn("route replace 10.1.0.0/24 dev tun0", batches[0][1])
        self.assertIn("-force", batches[0][0])
        self.assertNotIn("route replace", " ".join(
            " ".join(x[0]) for x in calls if x[0][2:4] == ("route", "replace")
        ))

    def test_exclude_apply_installs_one_table_rule_in_a_batch(self):
        calls = []

        def fake_sh(*args, stdin=None):
            calls.append((args, stdin))
            if args[:2] == ("ip", "-j") and args[3:] == ("rule", "show"):
                return type(
                    "P", (), {"returncode": 0, "stdout": "[]", "stderr": ""}
                )()
            return type("P", (), {"returncode": 0, "stdout": "", "stderr": ""})()

        c = fw.normalise(
            cfg(
                split={
                    "mode": "exclude",
                    "cidrs": ["203.0.113.0/24", "198.51.100.0/24"],
                    "gw": "192.168.1.1",
                    "dev": "eth0",
                }
            )
        )
        with (
            tempfile.TemporaryDirectory() as tmp,
            patch.object(fw, "SAVE", Path(tmp)),
            patch.object(fw, "load_ruleset"),
            patch.object(fw, "tunnel_dns", return_value=[]),
            patch.object(fw, "sh", side_effect=fake_sh),
        ):
            got = fw.apply(c)
        self.assertTrue(got["ok"])
        batches = [
            x for x in calls if x[0][:2] == ("ip", "-4") and "-batch" in x[0]
        ]
        self.assertEqual(len(batches), 1)
        self.assertIn(
            "route replace 203.0.113.0/24 via 192.168.1.1 dev eth0 table 47111",
            batches[0][1],
        )
        self.assertIn(
            "route replace 198.51.100.0/24 via 192.168.1.1 dev eth0 table 47111",
            batches[0][1],
        )
        self.assertEqual(batches[0][1].count("rule add"), 1)
        self.assertIn("rule add pref 50 lookup 47111", batches[0][1])

    def test_an_old_helper_is_called_out_for_a_large_split_list(self):
        with (
            tempfile.TemporaryDirectory() as tmp,
            patch.object(ctl, "STATE", Path(tmp) / "vpn.json"),
        ):
            s = ctl.load()
        s["settings"]["split"] = "exclude"
        s["settings"]["killswitch"] = "off"
        s["rules"] = [f"198.18.{i // 128}.{(i % 128) * 2}" for i in range(300)]
        up = {"u1": {"iface": "tun0", "state": "connected"}}
        with (
            patch.object(ctl, "physical_default", return_value=("192.168.1.1", "eth0")),
            patch.object(ctl, "bypass_path", return_value=""),
            patch.object(
                ctl, "helper", return_value={"ok": True, "warnings": [], "version": 4}
            ),
        ):
            ctl.sync(s, up, [{"uuid": "u1"}])
        self.assertIn("large split list", s["fwError"])


class ErrorReportTests(unittest.TestCase):
    def test_nmcli_failure_keeps_the_extra_lines_as_detail(self):
        err = "Warning: something odd\nError: Failed to import 'x.ovpn': unsupported option"
        with patch.object(ctl, "run", return_value=(1, "", err)):
            with self.assertRaises(ctl.VpnError) as got:
                ctl.nm("connection", "import")
        self.assertEqual(
            str(got.exception), "Error: Failed to import 'x.ovpn': unsupported option"
        )
        self.assertEqual(got.exception.detail, "Warning: something odd")

    def test_failed_connection_explains_server_and_log(self):
        prof = {"name": "work", "type": "openvpn", "endpoint": "vpn.example.com:1194"}
        text = ctl.failure_detail(
            prof, ["TLS Error: handshake failed", "Exiting due to fatal error"]
        )
        self.assertIn("Server: work (openvpn)", text)
        self.assertIn("Address: vpn.example.com:1194", text)
        self.assertIn("TLS Error: handshake failed", text)
        self.assertIn("journalctl", ctl.failure_detail(prof, []))

    def test_import_error_names_the_file(self):
        with tempfile.TemporaryDirectory() as tmp:
            conf = Path(tmp) / "bad.ovpn"
            conf.write_text("client\nremote x 1194\n")
            with (
                patch.object(ctl, "plugins", return_value={"openvpn": True}),
                patch.object(
                    ctl,
                    "nm",
                    side_effect=ctl.VpnError("Error: not valid", "line 2 unknown"),
                ),
            ):
                with self.assertRaises(ctl.VpnError) as got:
                    ctl.cmd_import(str(conf))
        self.assertIn("bad.ovpn", got.exception.detail)
        self.assertIn("line 2 unknown", got.exception.detail)


class FullTunnelTests(unittest.TestCase):
    """The whole system goes through the VPN; only the split rules are exceptions."""

    UP = {"u1": {"iface": "tun0", "state": "connected", "ip6": False}}

    def state(self, **over):
        s = {
            "settings": dict(ctl.DEFAULTS),
            "rules": [],
            "apps": [],
            "wanted": "u1",
            "last": "",
            "profiles": {
                "u1": {
                    "endpoints": [
                        {"host": "h", "port": 1, "proto": "udp", "ips": ["203.0.113.7"]}
                    ]
                }
            },
        }
        s["settings"].update(over.pop("settings", {}))
        s.update(over)
        return s

    def desired(self, s, act):
        with (
            patch.object(ctl, "physical_default", return_value=("192.168.1.1", "eth0")),
            patch.object(ctl, "bypass_path", return_value=""),
        ):
            return ctl.desired(s, act, [{"uuid": "u1"}])

    def text(self, **over):
        return fw.build_ruleset(fw.normalise(cfg(**over)))

    def test_new_installs_arm_the_kill_switch(self):
        self.assertEqual(ctl.DEFAULTS["killswitch"], "auto")

    def test_a_connected_tunnel_is_guarded_even_with_the_kill_switch_off(self):
        s = self.state(settings={"killswitch": "off"})
        got = self.desired(s, self.UP)
        self.assertTrue(got["guard"]["on"] and not got["ks"]["on"])
        self.assertEqual(got["guard"]["iface"], "tun0")
        self.assertFalse(ctl.is_empty(got))

    def test_no_guard_without_a_tunnel_and_none_in_only_the_vpn_mode(self):
        self.assertFalse(self.desired(self.state(), {})["guard"]["on"])
        s = self.state(settings={"split": "include"}, rules=["10.8.0.0/16"])
        self.assertFalse(self.desired(s, self.UP)["guard"]["on"])

    def test_default_route_is_forced_only_for_a_tunnel_that_does_not_carry_it(self):
        self.assertFalse(self.desired(self.state(), self.UP)["fix"]["on"])
        got = self.desired(self.state(fixed="tun0"), self.UP)["fix"]
        self.assertEqual(
            (got["on"], got["iface"], got["dev"], got["gw"]),
            (True, "tun0", "eth0", "192.168.1.1"),
        )
        self.assertFalse(self.desired(self.state(fixed="wg9"), self.UP)["fix"]["on"])

    def test_the_decision_sticks_until_the_tunnel_is_gone(self):
        s = self.state()
        with patch.object(ctl, "leaks", return_value=True):
            ctl.update_fixed(s, self.UP)
        self.assertEqual(s["fixed"], "tun0")
        with patch.object(ctl, "leaks", return_value=False):  # routes now in place
            ctl.update_fixed(s, self.UP)
            self.assertEqual(s["fixed"], "tun0")
            ctl.update_fixed(s, {})
        self.assertEqual(s["fixed"], "")

    def test_leak_probe_reads_the_device_of_the_route(self):
        out = lambda dev: (0, json.dumps([{"dst": "1.1.1.1", "dev": dev}]), "")
        with patch.object(ctl, "run", return_value=out("tun0")):
            self.assertFalse(ctl.leaks("tun0"))
        with patch.object(ctl, "run", return_value=out("wlan0")):
            self.assertTrue(ctl.leaks("tun0"))
        with patch.object(ctl, "run", return_value=(2, "", "unreachable")):
            self.assertTrue(ctl.leaks("tun0"))

    def test_profile_is_made_a_full_tunnel_whatever_the_import_said(self):
        calls = []
        with patch.object(ctl, "nm", side_effect=lambda *a, **k: calls.append(a) or ""):
            ctl.prepare_split("u1", "openvpn", "exclude", False)
        flat = [x for c in calls for x in c]
        self.assertIn("ipv4.never-default", flat)
        self.assertEqual(flat[flat.index("ipv4.never-default") + 1], "no")
        self.assertEqual(flat[flat.index("ipv6.never-default") + 1], "no")
        self.assertEqual(flat[flat.index("ipv4.dns-priority") + 1], "-100")
        calls.clear()
        with patch.object(ctl, "nm", side_effect=lambda *a, **k: calls.append(a) or ""):
            ctl.prepare_split("u1", "openvpn", "include", False)
        flat = [x for c in calls for x in c]
        self.assertEqual(flat[flat.index("ipv4.never-default") + 1], "yes")
        self.assertEqual(flat[flat.index("ipv4.dns-priority") + 1], "0")

    def test_guard_blocks_ipv6_and_plain_dns_outside_the_tunnel(self):
        text = self.text(
            ks={"on": False}, guard={"on": True, "iface": "tun0", "dns": True}
        )
        self.assertIn("chain guard", text)
        self.assertIn('oifname "tun0" accept', text)
        # Refused, not dropped: programs fall back to IPv4 or to the tunnel's
        # resolver at once instead of waiting for a timeout.
        self.assertIn("meta nfproto ipv6 reject", text)
        self.assertIn("th dport { 53, 853 } reject", text)

    def test_guard_refuses_everything_else_even_with_the_kill_switch_off(self):
        text = self.text(
            ks={"on": False, "lan": True},
            guard={"on": True, "iface": "tun0", "v6": True},
        )
        chain = text[text.index("chain guard") : text.index("chain forward")]
        self.assertTrue(
            chain.rstrip()
            .rstrip("}")
            .rstrip()
            .endswith("reject with icmpx type admin-prohibited")
        )
        # The local network and DHCP are still allowed, before the final refusal.
        self.assertLess(chain.index("192.168.0.0/16"), chain.rindex("reject"))
        self.assertLess(chain.index("udp dport 67"), chain.rindex("reject"))
        # Without the local network option, the LAN is refused too.
        text = self.text(
            ks={"on": False, "lan": False}, guard={"on": True, "iface": "tun0"}
        )
        self.assertNotIn(
            "192.168.0.0/16",
            text[text.index("chain guard") : text.index("chain forward")],
        )

    def test_guard_leaves_ipv6_alone_when_the_tunnel_has_it(self):
        text = self.text(
            ks={"on": False}, guard={"on": True, "iface": "tun0", "v6": True}
        )
        self.assertNotIn("nfproto ipv6", text)

    def test_guard_lets_the_excluded_networks_and_bypassed_apps_out(self):
        text = self.text(
            ks={"on": False},
            guard={"on": True, "iface": "tun0", "dns": True},
            split={"mode": "exclude", "cidrs": ["203.0.113.0/24", "2001:db8::/32"]},
            bypass={"on": True, "dev": "eth0", "path": "a/b"},
        )
        chain = text[text.index("chain guard") :]
        self.assertIn("ip daddr @split4 accept", chain)
        self.assertIn("ip6 daddr @split6 accept", chain)
        self.assertLess(chain.index("ip daddr @split4 accept"), chain.index("nfproto ipv6 reject"))
        self.assertLess(chain.index("ip6 daddr @split6 accept"), chain.index("nfproto ipv6 reject"))
        self.assertLess(chain.index("meta mark 0x4a5f accept"), chain.index("th dport"))

    def test_forwarded_traffic_may_only_leave_through_the_tunnel(self):
        text = self.text()
        chain = text[text.index("chain forward") :]
        self.assertIn("hook forward", chain)
        self.assertIn('oifname "wg0" accept', chain)
        self.assertIn("    drop\n  }", chain)
        self.assertNotIn(
            "chain forward",
            self.text(
                split={"mode": "include", "cidrs": ["10.8.0.0/16"], "iface": "tun0"}
            ),
        )

    def test_guard_is_not_part_of_the_boot_rules(self):
        c = fw.normalise(cfg(guard={"on": True, "iface": "tun0"}))
        self.assertNotIn("chain guard", fw.build_ruleset(c, boot=True))

    def test_forced_default_route_keeps_the_servers_outside_and_splits_the_rest(self):
        c = fw.normalise(
            cfg(fix={"on": True, "iface": "tun0", "gw": "192.168.1.1", "dev": "eth0"})
        )
        cmds, _ = fw.route_plan(c)
        host = [
            "ip",
            "-4",
            "route",
            "replace",
            "203.0.113.7/32",
            "via",
            "192.168.1.1",
            "dev",
            "eth0",
        ]
        low = ["ip", "-4", "route", "replace", "0.0.0.0/1", "dev", "tun0"]
        high = ["ip", "-4", "route", "replace", "128.0.0.0/1", "dev", "tun0"]
        self.assertEqual(
            cmds, [host, low, high]
        )  # the server first, or the tunnel would loop

    def test_default_route_is_never_forced_without_a_way_to_reach_the_server(self):
        no_servers = fw.normalise(
            cfg(ks={"endpoints": []}, fix={"on": True, "iface": "tun0", "dev": "eth0"})
        )
        self.assertFalse(no_servers["fix"]["on"])
        no_dev = fw.normalise(cfg(fix={"on": True, "iface": "tun0"}))
        self.assertFalse(no_dev["fix"]["on"])
        self.assertEqual(fw.route_plan(no_dev)[0], [])

    def test_ipv6_default_halves_only_when_the_tunnel_has_ipv6(self):
        c = fw.normalise(
            cfg(
                fix={"on": True, "iface": "tun0", "dev": "eth0"},
                guard={"on": True, "iface": "tun0", "v6": True},
            )
        )
        cmds, _ = fw.route_plan(c)
        self.assertIn(["ip", "-6", "route", "replace", "::/1", "dev", "tun0"], cmds)
        self.assertIn(["ip", "-6", "route", "replace", "8000::/1", "dev", "tun0"], cmds)

    def test_ipv6_networks_can_be_excluded(self):
        c = fw.normalise(
            cfg(
                split={
                    "mode": "exclude",
                    "cidrs": ["2001:db8::/32"],
                    "gw6": "fe80::1",
                    "dev6": "eth0",
                }
            )
        )
        cmds, warn = fw.route_plan(c)
        self.assertIn(
            [
                "ip",
                "-6",
                "route",
                "replace",
                "2001:db8::/32",
                "via",
                "fe80::1",
                "dev",
                "eth0",
                "table",
                "47111",
            ],
            cmds,
        )
        self.assertIn(
            ["ip", "-6", "rule", "add", "pref", "50", "lookup", "47111"],
            cmds,
        )
        self.assertEqual(warn, [])

    def test_ipv6_exclusion_without_an_outside_route_says_so(self):
        c = fw.normalise(cfg(split={"mode": "exclude", "cidrs": ["2001:db8::/32"]}))
        self.assertTrue(fw.route_plan(c)[1])

    def test_hostile_values_are_still_refused(self):
        with self.assertRaises(fw.Invalid):
            fw.normalise(
                cfg(fix={"on": True, "iface": 'tun0"; flush ruleset; "', "dev": "eth0"})
            )
        with self.assertRaises(fw.Invalid):
            fw.normalise(cfg(guard={"on": True, "iface": "a" * 16}))


class LeakProtectionTests(unittest.TestCase):
    """DNS on the tunnel, a kill switch that is checked and fails closed, the leak test."""

    UP = {"u1": {"iface": "tun0", "state": "connected", "ip6": False, "dns": []}}

    def state(self, **over):
        s = {
            "settings": dict(ctl.DEFAULTS),
            "rules": [],
            "apps": [],
            "wanted": "u1",
            "last": "",
            "profiles": {
                "u1": {
                    "endpoints": [
                        {"host": "h", "port": 1, "proto": "udp", "ips": ["203.0.113.7"]}
                    ]
                }
            },
        }
        s["settings"].update(over.pop("settings", {}))
        s.update(over)
        return s

    def desired(self, s, act):
        with (
            patch.object(ctl, "physical_default", return_value=("192.168.1.1", "eth0")),
            patch.object(ctl, "bypass_path", return_value=""),
        ):
            return ctl.desired(s, act, [{"uuid": "u1"}])

    # ---- DNS on the tunnel
    def test_a_tunnel_without_dns_gets_the_fallback_servers(self):
        got = self.desired(self.state(), self.UP)["guard"]
        self.assertEqual(got["dns_servers"], list(ctl.FALLBACK_DNS))

    def test_a_tunnel_with_its_own_dns_keeps_it(self):
        up = {"u1": dict(self.UP["u1"], dns=["10.8.0.1"])}
        self.assertEqual(self.desired(self.state(), up)["guard"]["dns_servers"], [])

    def test_nothing_is_added_when_plain_dns_is_not_blocked(self):
        s = self.state(settings={"dns": False})
        self.assertEqual(self.desired(s, self.UP)["guard"]["dns_servers"], [])

    def test_scan_active_reads_the_tunnels_dns_servers(self):
        def fake_show(*args):
            return {
                "GENERAL.IP-IFACE": ["tun0"],
                "IP4.ADDRESS": ["10.8.0.2/24"],
                "IP4.DNS": ["10.8.0.1", "10.8.0.2"],
                "IP6.DNS": [],
            }

        with (
            patch.object(ctl, "table", return_value=[["u1", "vpn", "activated"]]),
            patch.object(ctl, "show", side_effect=fake_show),
        ):
            got = ctl.scan_active()["u1"]
        self.assertEqual(got["dns"], ["10.8.0.1", "10.8.0.2"])

    def test_scan_active_finds_the_real_tunnel_device_by_its_address(self):
        # NetworkManager may report the physical parent interface as the
        # VPN's device while IP4.ADDRESS belongs to tun0.
        def fake_show(*args):
            return {
                "GENERAL.IP-IFACE": ["wlp4s0"],
                "GENERAL.DEVICES": ["wlp4s0"],
                "IP4.ADDRESS": ["10.8.0.2/24"],
                "IP4.GATEWAY": ["10.8.0.1"],
                "IP4.DNS": ["10.8.0.1"],
                "IP6.DNS": [],
            }

        addrs = json.dumps(
            [
                {
                    "ifname": "wlp4s0",
                    "addr_info": [{"family": "inet", "local": "192.168.1.5"}],
                },
                {
                    "ifname": "tun0",
                    "addr_info": [{"family": "inet", "local": "10.8.0.2"}],
                },
            ]
        )
        with (
            patch.object(ctl, "table", return_value=[["u1", "vpn", "activated"]]),
            patch.object(ctl, "show", side_effect=fake_show),
            patch.object(ctl, "run", return_value=(0, addrs, "")),
        ):
            got = ctl.scan_active()["u1"]
        self.assertEqual(got["iface"], "tun0")

    def test_a_server_that_brings_no_dns_is_remembered(self):
        with (
            tempfile.TemporaryDirectory() as tmp,
            patch.object(ctl, "STATE", Path(tmp) / "vpn.json"),
        ):
            with ctl.locked() as s:
                s["profiles"]["u1"] = {"endpoints": []}
                s["settings"]["killswitch"] = "off"
            with ctl.locked() as s:
                with (
                    patch.object(ctl, "scan_profiles", return_value=[{"uuid": "u1"}]),
                    patch.object(ctl, "scan_active", return_value=self.UP),
                    patch.object(ctl, "update_fixed"),
                    patch.object(ctl, "sync"),
                    patch.object(ctl, "learn_endpoints"),
                    patch.object(ctl, "bypass_path", return_value=""),
                ):
                    ctl.snapshot(s)
            self.assertTrue(ctl.load()["profiles"]["u1"]["noDns"])

    def test_profile_gets_dns_servers_only_when_it_has_none(self):
        def changes(read_answer, **kw):
            calls = []
            with patch.object(
                ctl, "nm", side_effect=lambda *a, **k: calls.append(a) or read_answer
            ):
                ctl.prepare_split("u1", "openvpn", "off", False, **kw)
            return [c for c in calls if "modify" in c and "ipv4.dns" in c]

        # The profile has no servers: the fallback is written.
        written = changes("", fallback_dns=True)
        self.assertEqual(len(written), 1)
        self.assertEqual(
            written[0][written[0].index("ipv4.dns") + 1], ",".join(ctl.FALLBACK_DNS)
        )
        # The profile has servers of its own: left alone.
        self.assertEqual(changes("10.8.0.1", fallback_dns=True), [])
        # Not asked for: left alone.
        self.assertEqual(changes(""), [])

    def test_helper_accepts_only_real_dns_addresses(self):
        good = fw.normalise(
            {
                "guard": {
                    "on": True,
                    "iface": "tun0",
                    "dns_servers": ["1.1.1.1", "2606:4700:4700::1111"],
                }
            }
        )
        self.assertEqual(
            good["guard"]["dns_servers"], ["1.1.1.1", "2606:4700:4700::1111"]
        )
        with self.assertRaises(fw.Invalid):
            fw.normalise(
                {
                    "guard": {
                        "on": True,
                        "iface": "tun0",
                        "dns_servers": ["1.1.1.1; reboot"],
                    }
                }
            )
        gone = fw.normalise(
            {"guard": {"on": True, "iface": "", "dns_servers": ["1.1.1.1"]}}
        )
        self.assertEqual(gone["guard"]["dns_servers"], [])

    def test_helper_sets_dns_and_the_routing_domain_on_the_tunnel(self):
        c = fw.normalise(
            cfg(
                guard={
                    "on": True,
                    "iface": "tun0",
                    "dns": True,
                    "dns_servers": ["1.1.1.1", "9.9.9.9"],
                }
            )
        )
        calls = []
        with (
            tempfile.TemporaryDirectory() as tmp,
            patch.object(fw, "SAVE", Path(tmp)),
            patch.object(fw.shutil, "which", return_value="/usr/bin/resolvectl"),
            patch.object(
                fw,
                "sh",
                side_effect=lambda *a, **k: (
                    calls.append(a)
                    or type("P", (), {"returncode": 0, "stdout": "", "stderr": ""})()
                ),
            ),
        ):
            self.assertEqual(fw.tunnel_dns(c), [])
            self.assertTrue((Path(tmp) / "dns.json").exists())
        self.assertIn(("resolvectl", "dns", "tun0", "1.1.1.1", "9.9.9.9"), calls)
        self.assertIn(("resolvectl", "domain", "tun0", "~."), calls)
        self.assertIn(("resolvectl", "default-route", "tun0", "yes"), calls)

    def test_helper_reports_when_the_tunnel_cannot_get_dns(self):
        c = fw.normalise(
            cfg(
                guard={
                    "on": True,
                    "iface": "tun0",
                    "dns": True,
                    "dns_servers": ["1.1.1.1"],
                }
            )
        )
        with patch.object(fw.shutil, "which", return_value=None):
            self.assertIn("resolvectl is not installed", fw.tunnel_dns(c)[0])
        failing = type(
            "P", (), {"returncode": 1, "stdout": "", "stderr": "Failed to set DNS"}
        )()
        with (
            tempfile.TemporaryDirectory() as tmp,
            patch.object(fw, "SAVE", Path(tmp)),
            patch.object(fw.shutil, "which", return_value="/usr/bin/resolvectl"),
            patch.object(fw, "sh", return_value=failing),
        ):
            self.assertTrue(any("Failed to set DNS" in w for w in fw.tunnel_dns(c)))
            self.assertFalse((Path(tmp) / "dns.json").exists())

    def test_helper_does_nothing_for_dns_when_none_is_asked(self):
        c = fw.normalise(cfg(guard={"on": True, "iface": "tun0", "dns": True}))
        with patch.object(fw, "sh") as sh:
            self.assertEqual(fw.tunnel_dns(c), [])
        sh.assert_not_called()

    # ---- plain DNS is redirected into the tunnel, whatever the system resolver is
    def test_dns_that_would_leave_the_tunnel_is_sent_to_the_tunnels_resolver(self):
        got = self.desired(self.state(), self.UP)["guard"]
        self.assertEqual(got["redirect"], [ctl.FALLBACK_DNS[0]])
        up = {"u1": dict(self.UP["u1"], dns=["fd00::1", "10.8.0.1"])}
        self.assertEqual(
            self.desired(self.state(), up)["guard"]["redirect"], ["10.8.0.1"]
        )  # IPv4 only
        self.assertEqual(
            self.desired(self.state(settings={"dns": False}), self.UP)["guard"][
                "redirect"
            ],
            [],
        )

    def test_helper_takes_one_ipv4_redirect_address(self):
        got = fw.normalise(
            {
                "guard": {
                    "on": True,
                    "iface": "tun0",
                    "redirect": ["fd00::1", "10.8.0.1", "9.9.9.9"],
                }
            }
        )
        self.assertEqual(got["guard"]["redirect"], ["10.8.0.1"])
        with self.assertRaises(fw.Invalid):
            fw.normalise(
                {"guard": {"on": True, "iface": "tun0", "redirect": ["1.1.1.1;x"]}}
            )
        self.assertEqual(
            fw.normalise({"guard": {"on": True, "iface": "", "redirect": ["1.1.1.1"]}})[
                "guard"
            ]["redirect"],
            [],
        )

    def test_the_redirect_rewrites_marks_and_is_checked_at_the_last_hook(self):
        text = fw.build_ruleset(
            fw.normalise(
                cfg(
                    guard={
                        "on": True,
                        "iface": "tun0",
                        "dns": True,
                        "redirect": ["10.8.0.1"],
                    }
                )
            )
        )
        nat = text[text.index("chain dnsredirect") : text.index("chain dnssnat")]
        self.assertIn("hook output priority -100", nat)
        self.assertIn("th dport 53 ct mark set 0x4a5e dnat ip to 10.8.0.1", nat)
        self.assertLess(
            nat.index('oifname "tun0" accept'), nat.index("dnat")
        )  # the tunnel's own DNS is left alone
        self.assertIn('ct mark 0x4a5e oifname "tun0" masquerade', text)
        self.assertIn(
            'ct mark 0x4a5e oifname != "tun0" drop', text
        )  # a redirected query can not use another interface
        for chain in ("chain killswitch", "chain guard"):
            self.assertIn("ct mark 0x4a5e accept", text[text.index(chain) :])
        plain = fw.build_ruleset(
            fw.normalise(cfg(guard={"on": True, "iface": "tun0", "dns": True}))
        )
        self.assertNotIn("dnsredirect", plain)
        self.assertNotIn("0x4a5e", plain)

    def test_no_redirect_in_the_boot_rules_or_in_include_mode(self):
        c = fw.normalise(
            cfg(
                guard={
                    "on": True,
                    "iface": "tun0",
                    "dns": True,
                    "redirect": ["10.8.0.1"],
                }
            )
        )
        self.assertNotIn("dnsredirect", fw.build_ruleset(c, boot=True))
        inc = fw.normalise(
            cfg(
                guard={
                    "on": True,
                    "iface": "tun0",
                    "dns": True,
                    "redirect": ["10.8.0.1"],
                },
                split={"mode": "include", "cidrs": ["10.0.0.0/8"], "iface": "tun0"},
            )
        )
        self.assertNotIn("dnsredirect", fw.build_ruleset(inc))

    # ---- kill switch is checked and fails closed
    def test_block_all_closes_everything_but_loopback_and_dhcp(self):
        text = fw.block_all_ruleset()
        self.assertIn("policy drop", text)
        self.assertIn('oifname "lo" accept', text)
        self.assertNotIn("daddr", text)

    def test_a_kill_switch_that_fails_to_load_closes_the_computer(self):
        c = fw.normalise(cfg())
        loaded = []

        def fake_nft(script):
            loaded.append(script)
            if len(loaded) == 1:
                raise RuntimeError("nft: syntax error")

        with patch.object(fw, "nft", side_effect=fake_nft):
            with self.assertRaises(RuntimeError) as cm:
                fw.load_ruleset(c)
        self.assertIn("syntax error", str(cm.exception))
        self.assertIn("blocked", str(cm.exception))
        self.assertEqual(loaded[1], fw.block_all_ruleset())

    def test_a_kill_switch_that_is_not_in_force_after_loading_is_an_error(self):
        c = fw.normalise(cfg())
        silent = type(
            "P",
            (),
            {
                "returncode": 0,
                "stdout": "chain killswitch { policy accept; }",
                "stderr": "",
            },
        )()
        with patch.object(fw, "nft"), patch.object(fw, "sh", return_value=silent):
            with self.assertRaises(RuntimeError) as cm:
                fw.load_ruleset(c)
        self.assertIn("not in force", str(cm.exception))

    def test_without_a_kill_switch_a_failure_is_just_an_error(self):
        c = fw.normalise(cfg(ks={"on": False}, guard={"on": True, "iface": "tun0"}))
        calls = []
        with patch.object(
            fw,
            "nft",
            side_effect=lambda t: (
                calls.append(t) or (_ for _ in ()).throw(RuntimeError("nft: bad"))
            ),
        ):
            with self.assertRaises(RuntimeError):
                fw.load_ruleset(c)
        self.assertEqual(
            len(calls), 1
        )  # nothing was closed that the user did not ask to close

    def test_connecting_is_refused_when_the_installed_helper_cannot_load_the_kill_switch(
        self,
    ):
        with (
            tempfile.TemporaryDirectory() as tmp,
            patch.object(ctl, "STATE", Path(tmp) / "vpn.json"),
        ):
            helper_file = Path(tmp) / "vpn-fw"
            helper_file.write_text("")
            prof = {
                "uuid": "u1",
                "name": "x",
                "type": "openvpn",
                "needsAuth": False,
                "endpoint": "",
            }

            def broken_snapshot(s, force=False, quick=False):
                s["fwError"] = (
                    "nft: syntax error. All traffic is blocked until this is fixed"
                )
                return [], {}, "", {}

            ups = []
            with (
                patch.object(ctl, "HELPER", str(helper_file)),
                patch.object(ctl, "scan_profiles", return_value=[prof]),
                patch.object(ctl, "endpoint_ips", return_value=[]),
                patch.object(ctl, "prepare_split", return_value=False),
                patch.object(ctl, "scan_active", return_value={}),
                patch.object(ctl, "active_vpns", return_value=[]),
                patch.object(ctl, "snapshot", side_effect=broken_snapshot),
                patch.object(ctl, "failure_lines", return_value=[]),
                patch.object(
                    ctl, "nm", side_effect=lambda *a, **k: ups.append(a) or ""
                ),
            ):
                with self.assertRaises(RuntimeError) as cm:
                    ctl.cmd_connect("u1")
            self.assertIn("Not connecting without the kill switch", str(cm.exception))
            self.assertEqual(ups, [])  # no tunnel was started

    # ---- the generated rules are valid nftables
    def test_every_generated_ruleset_passes_nft_check(self):
        import shutil
        import subprocess

        if shutil.which("nft") is None:
            self.skipTest("nft is not installed")
        configs = [
            cfg(
                guard={
                    "on": True,
                    "iface": "tun0",
                    "dns": True,
                    "dns_servers": ["1.1.1.1"],
                    "redirect": ["1.1.1.1"],
                }
            ),
            cfg(
                ks={"on": False},
                guard={
                    "on": True,
                    "iface": "tun0",
                    "dns": True,
                    "redirect": ["10.8.0.1"],
                },
                split={
                    "mode": "exclude",
                    "cidrs": ["192.168.50.0/24"],
                    "gw": "192.168.1.1",
                    "dev": "eth0",
                },
            ),
            cfg(
                ks={"on": True, "iface": "tun0", "dns": True},
                split={
                    "mode": "exclude",
                    "cidrs": ["192.168.50.0/24"],
                    "gw": "192.168.1.1",
                    "dev": "eth0",
                },
                guard={"on": True, "iface": "tun0", "dns": True},
            ),
            cfg(ks={"on": False}, guard={"on": True, "iface": "tun0", "v6": True}),
        ]
        scripts = [fw.build_ruleset(fw.normalise(c)) for c in configs] + [
            fw.block_all_ruleset()
        ]
        for script in scripts:
            with tempfile.NamedTemporaryFile("w", suffix=".nft") as f:
                f.write(script)
                f.flush()
                p = subprocess.run(
                    ["nft", "-c", "-f", f.name], capture_output=True, text=True
                )
            if p.returncode != 0 and "Operation not permitted" in p.stderr:
                self.skipTest("nft cannot check rules without privileges here")
            self.assertEqual(p.returncode, 0, p.stderr + script)

    # ---- the leak test
    def leak_env(
        self,
        forced=("", "refused"),
        v6=("", "unreachable"),
        side=(),
        names=(0, "93.184.216.34 example.com\n", ""),
        plain=("198.51.100.9", ""),
        tunnel=("198.51.100.9", ""),
        routes="tun0",
        ip6=False,
    ):
        def fake_trace(family, dev=None):
            if family == 6:
                return v6
            return tunnel if dev == "tun0" else forced if dev == "eth0" else plain

        up = {
            "u1": {
                "iface": "tun0",
                "state": "connected",
                "ip6": ip6,
                "dns": ["10.8.0.1"],
            }
        }
        return [
            patch.object(ctl, "scan_active", return_value=up),
            patch.object(ctl, "physical_default", return_value=("192.168.1.1", "eth0")),
            patch.object(ctl, "trace_ip", side_effect=fake_trace),
            patch.object(ctl, "route_dev", return_value=routes),
            patch.object(ctl, "dns_a", return_value=list(side)),
            patch.object(ctl, "run", return_value=names),
        ]

    def run_leaktest(self, **kw):
        patches = self.leak_env(**kw)
        for p in patches:
            p.start()
        try:
            return ctl.cmd_leaktest()
        finally:
            for p in patches:
                p.stop()

    def test_leaktest_passes_when_everything_goes_through_the_tunnel(self):
        got = self.run_leaktest()
        self.assertTrue(got["ok"], got)
        self.assertEqual(len(got["checks"]), 6)

    def test_leaktest_catches_a_route_that_misses_the_tunnel(self):
        got = self.run_leaktest(routes="eth0")
        self.assertFalse(got["ok"])
        self.assertFalse(got["checks"][0]["ok"])

    def test_leaktest_catches_a_connection_that_can_bypass_the_tunnel(self):
        got = self.run_leaktest(forced=("203.0.113.99", ""))
        bad = [c for c in got["checks"] if not c["ok"]]
        self.assertEqual(len(bad), 1)
        self.assertIn("203.0.113.99", bad[0]["detail"])

    def test_leaktest_catches_the_normal_exit_not_being_the_tunnel(self):
        got = self.run_leaktest(plain=("203.0.113.99", ""))
        self.assertFalse(got["ok"])

    def test_leaktest_catches_dns_leaving_through_the_physical_interface(self):
        got = self.run_leaktest(side=["93.184.216.34"])
        bad = [c["name"] for c in got["checks"] if not c["ok"]]
        self.assertEqual(bad, ["DNS cannot leave through eth0"])

    def test_leaktest_catches_dead_dns(self):
        got = self.run_leaktest(names=(2, "", ""))
        self.assertEqual(
            [c["name"] for c in got["checks"] if not c["ok"]], ["Names can be resolved"]
        )

    def test_leaktest_catches_ipv6_bypassing_a_tunnel_without_ipv6(self):
        got = self.run_leaktest(v6=("2001:db8::5", ""))
        self.assertFalse(got["ok"])
        self.assertIn(
            "2001:db8::5", [c for c in got["checks"] if not c["ok"]][0]["detail"]
        )

    def test_leaktest_needs_a_connection(self):
        with patch.object(ctl, "scan_active", return_value={}):
            with self.assertRaises(RuntimeError):
                ctl.cmd_leaktest()


class ProxyIntegrationTests(unittest.TestCase):
    """Proxy configuration is integrated with the existing routing/firewall authority."""

    def proxy_cfg(self, **over):
        values = {
            "on": True,
            "bootstrap": False,
            "iface": "qsproxy0",
            "type": "https",
            "host": "proxy.example",
            "port": 443,
            "server": "1.2.3.4",
            "upstream_iface": "eth0",
            "upstream_gw": "192.168.1.1",
            "bootstrap_iface": "eth0",
            "bootstrap_server": fw.PROXY_DOH_SERVER,
            "bootstrap_gw": "192.168.1.1",
            "username": "alice",
            "password": "secret",
        }
        values.update(over)
        return values

    def ctl_state(self, **over):
        state = {
            "settings": dict(ctl.DEFAULTS),
            "rules": [],
            "apps": [],
            "domains": [],
            "domainIps": {},
            "wanted": "p1",
            "last": "",
            "profiles": {"p1": {"endpoints": [{"host": "proxy.example", "port": 443, "proto": "tcp", "ips": ["1.2.3.4"]}]}},
            "proxies": [{"uuid": "p1", "name": "Test proxy", "type": "https", "host": "proxy.example", "port": 443}],
        }
        state.update(over)
        return state

    def test_socks_and_https_outbounds_use_a_single_proxy_only_path(self):
        for kind, expected in (("socks5", "socks"), ("https", "http")):
            with self.subTest(kind=kind):
                normalized = fw.normalise(cfg(proxy=self.proxy_cfg(type=kind)))
                generated = fw.proxy_config(normalized["proxy"])
                self.assertEqual(generated["outbounds"][0]["type"], expected)
                self.assertEqual(generated["outbounds"][0]["server"], "1.2.3.4")
                if kind == "socks5":
                    self.assertEqual(generated["outbounds"][0]["version"], "5")
                    self.assertNotIn("tls", generated["outbounds"][0])
                else:
                    self.assertEqual(generated["outbounds"][0]["tls"]["server_name"], "proxy.example")
                    self.assertEqual(generated["outbounds"][0]["tls"]["min_version"], "1.2")
                self.assertEqual(generated["log"]["level"], "error")
                self.assertEqual(generated["route"]["final"], "proxy")
                self.assertEqual(generated["dns"]["final"], "dns-proxy")
                self.assertEqual(generated["dns"]["servers"][0]["tls"]["server_name"], fw.PROXY_DOH_NAME)
                self.assertEqual(generated["dns"]["servers"][0]["detour"], "proxy")
                self.assertNotIn("direct", {item["tag"] for item in generated["outbounds"]})
                self.assertEqual(generated["route"]["default_interface"], "eth0")
                self.assertEqual(generated["inbounds"][0]["address"], [fw.PROXY_ADDRESS, fw.PROXY_ADDRESS_V6])
                self.assertFalse(generated["inbounds"][0]["auto_route"])
                self.assertFalse(generated["inbounds"][0]["strict_route"])
                self.assertNotIn("insecure", generated["outbounds"][0].get("tls", {}))
                self.assertEqual(generated["outbounds"][0]["username"], "alice")
                self.assertEqual(generated["outbounds"][0]["password"], "secret")

    def test_root_helper_forces_kill_switch_and_dns_protection_for_proxy(self):
        for phase in ("on", "bootstrap"):
            with self.subTest(phase=phase):
                proxy = self.proxy_cfg(
                    on=phase == "on",
                    bootstrap=phase == "bootstrap",
                    server="1.2.3.4" if phase == "on" else "",
                    bootstrap_server=fw.PROXY_DOH_SERVER,
                )
                clean = fw.normalise(
                    cfg(
                        proxy=proxy,
                        ks={"on": False, "iface": "", "dns": False, "endpoints": []},
                    )
                )
                self.assertTrue(clean["ks"]["on"])
                self.assertEqual(clean["ks"]["iface"], "qsproxy0")
                self.assertTrue(clean["ks"]["dns"])

    def test_proxy_direct_egress_is_limited_by_protocol_and_port(self):
        cases = (
            ("https", ["ip daddr 1.2.3.4 tcp dport 443 accept"], ["ip daddr 1.2.3.4 udp accept"]),
            ("socks5", ["ip daddr 1.2.3.4 tcp dport 1080 accept", "ip daddr 1.2.3.4 udp accept"], []),
        )
        for kind, allowed, forbidden in cases:
            with self.subTest(kind=kind):
                clean = fw.normalise(
                    cfg(
                        proxy=self.proxy_cfg(type=kind, port=443 if kind == "https" else 1080),
                        ks={"on": False, "iface": "", "endpoints": []},
                        guard={"on": True, "iface": "qsproxy0", "v6": True, "dns": True},
                        fix={"on": False},
                    )
                )
                rules = fw.build_ruleset(clean)
                for chain in ("chain killswitch", "chain guard"):
                    start = rules.index(chain)
                    end = rules.index("  }", start)
                    block = rules[start:end]
                    for rule in allowed:
                        self.assertIn(rule, block)
                    for rule in forbidden:
                        self.assertNotIn(rule, block)
                self.assertEqual(clean["ks"]["endpoints"], [])

    def test_invalid_proxy_request_with_killswitch_off_installs_block_all(self):
        invalid = cfg(
            ks={"on": False, "iface": ""},
            proxy=self.proxy_cfg(on=True, server=""),
        )
        calls = []
        with (
            patch.object(fw.os, "geteuid", return_value=0),
            patch.object(fw.sys, "stdin", io.StringIO(json.dumps(invalid))),
            patch.object(fw, "nft", side_effect=lambda text: calls.append(text)),
        ):
            with self.assertRaisesRegex(RuntimeError, "All traffic is blocked"):
                fw.main(["apply"])
        self.assertEqual(len(calls), 1)
        self.assertIn("policy drop", calls[0])
        self.assertNotIn("proxy_dns_guard", calls[0])

    def test_proxy_policy_routes_full_dual_stack_system_and_dns_to_tun(self):
        normalized = fw.normalise(
            cfg(
                proxy=self.proxy_cfg(),
                ks={"on": True, "iface": "qsproxy0", "endpoints": ["1.2.3.4"]},
                guard={"on": True, "iface": "qsproxy0", "v6": True, "dns": True},
                fix={"on": True, "iface": "qsproxy0", "dev": "eth0", "gw": "192.168.1.1", "dev6": "eth0", "gw6": "fe80::1"},
            )
        )
        commands, warnings = fw.route_plan(normalized)
        self.assertEqual(warnings, [])
        self.assertIn(["ip", "-4", "route", "replace", "1.2.3.4/32", "via", "192.168.1.1", "dev", "eth0"], commands)
        for family, prefix in (("-4", "0.0.0.0/1"), ("-4", "128.0.0.0/1"), ("-6", "::/1"), ("-6", "8000::/1")):
            self.assertIn(["ip", family, "route", "replace", prefix, "dev", "qsproxy0"], commands)
        for family in ("-4", "-6"):
            self.assertIn(["ip", family, "route", "replace", "default", "dev", "qsproxy0", "table", "47113"], commands)
            self.assertIn(["ip", family, "rule", "add", "pref", "47", "fwmark", "0x4a61", "lookup", "47113"], commands)

    def test_bootstrap_exception_is_inside_each_blocking_chain_before_reject(self):
        normalized = fw.normalise(
            cfg(
                proxy=self.proxy_cfg(on=False, bootstrap=True, server="", bootstrap_server=fw.PROXY_DOH_SERVER),
                ks={"on": True, "iface": "qsproxy0", "endpoints": []},
                guard={"on": True, "iface": "qsproxy0", "v6": True, "dns": True},
                fix={"on": False},
            )
        )
        rules = fw.build_ruleset(normalized)
        for chain in ("killswitch", "guard"):
            start = rules.index(f"chain {chain} {{")
            end = rules.index("  }", start)
            block = rules[start:end]
            self.assertIn("ip daddr 1.1.1.1 tcp dport 443 accept", block)
            self.assertLess(block.index("ip daddr 1.1.1.1 tcp dport 443 accept"), block.index(fw.REJECT))
        self.assertIn("chain proxy_dns_guard", rules)
        self.assertIn('oifname != "qsproxy0" reject', rules)

    def test_bootstrap_route_is_limited_to_the_pinned_doh_address(self):
        normalized = fw.normalise(
            cfg(
                proxy=self.proxy_cfg(on=False, bootstrap=True, server="", bootstrap_server=fw.PROXY_DOH_SERVER),
                ks={"on": True, "iface": "qsproxy0", "endpoints": []},
            )
        )
        commands, _ = fw.route_plan(normalized)
        self.assertIn(["ip", "-4", "route", "replace", "1.1.1.1/32", "via", "192.168.1.1", "dev", "eth0"], commands)
        self.assertFalse(any("0.0.0.0/1" in command for command in commands))

    def test_ipv6_only_bootstrap_is_pinned_and_firewall_exception_is_ipv6(self):
        normalized = fw.normalise(
            cfg(
                proxy=self.proxy_cfg(
                    on=False, bootstrap=True, server="", bootstrap_server=fw.PROXY_DOH_SERVER_V6,
                    bootstrap_iface="wlan0", bootstrap_gw="fe80::1", upstream_iface="wlan0",
                ),
                ks={"on": True, "iface": "qsproxy0", "endpoints": []},
            )
        )
        rules = fw.build_ruleset(normalized)
        self.assertIn("ip6 daddr 2606:4700:4700::1111 tcp dport 443 accept", rules)
        commands, _ = fw.route_plan(normalized)
        self.assertIn([
            "ip", "-6", "route", "replace", "2606:4700:4700::1111/128",
            "via", "fe80::1", "dev", "wlan0",
        ], commands)
        self.assertFalse(any("1.1.1.1/32" in item for command in commands for item in command))

    def test_bootstrap_refuses_unpinned_dns_resolver(self):
        with self.assertRaisesRegex(fw.Invalid, "pinned Cloudflare"):
            fw.normalise(cfg(proxy=self.proxy_cfg(
                on=False, bootstrap=True, server="", bootstrap_server="9.9.9.9",
            )))

    def test_stop_proxy_retains_state_and_config_when_root_process_survives_sigkill(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            paths = {key: root / f"proxy-{key}" for key in ("config", "state", "log")}
            for path in paths.values():
                path.write_text("private")
            with (
                patch.object(fw, "proxy_paths", return_value=paths),
                patch.object(fw, "read_proxy_state", return_value={"pid": 4242, "start": "9"}),
                patch.object(fw, "pid_alive", return_value=True),
                patch.object(fw, "terminate_pid", return_value=False),
            ):
                with self.assertRaisesRegex(RuntimeError, r"\[firewall policy retained\]"):
                    fw.stop_proxy()
            self.assertTrue(paths["config"].exists())
            self.assertTrue(paths["state"].exists())
            self.assertTrue(paths["log"].exists())

    def test_stop_proxy_removes_private_files_after_process_exits(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            paths = {key: root / f"proxy-{key}" for key in ("config", "state", "log")}
            for path in paths.values():
                path.write_text("private")
            with (
                patch.object(fw, "proxy_paths", return_value=paths),
                patch.object(fw, "read_proxy_state", return_value={"pid": 4242, "start": "9"}),
                patch.object(fw, "pid_alive", side_effect=[True, False]),
                patch.object(fw, "terminate_pid", return_value=True) as terminate,
                patch.object(Path, "iterdir", return_value=iter(())),
            ):
                fw.stop_proxy()
            terminate.assert_called_once_with(4242, "9")
            self.assertFalse(any(path.exists() for path in paths.values()))

    def test_partial_route_batch_failure_records_routes_for_later_cleanup(self):
        normalized = fw.normalise(cfg(ks={"on": True, "iface": "wg0"}))
        command = ["ip", "-4", "route", "replace", "0.0.0.0/1", "dev", "wg0"]
        events = []
        fake = type("P", (), {"returncode": 2, "stderr": "route batch partially failed"})()
        with (
            patch.object(fw, "load_ruleset", side_effect=lambda c: events.append("firewall")),
            patch.object(fw, "clear_routes", side_effect=lambda: events.append("cleanup")),
            patch.object(fw, "stop_proxy"),
            patch.object(fw, "route_plan", return_value=([command], [])),
            patch.object(fw, "save", side_effect=lambda name, value: events.append(("save", name, value))),
            patch.object(fw, "sh", side_effect=lambda *a, **k: events.append("apply-batch") or fake),
        ):
            with self.assertRaisesRegex(RuntimeError, r"firewall policy installed"):
                fw.apply(normalized)
        self.assertLess(events.index(("save", "routes.json", '[["0.0.0.0/1", "wg0"]]')), events.index("apply-batch"))

    def test_proxy_validation_rejects_tunnel_as_upstream_or_bootstrap_interface(self):
        with self.assertRaisesRegex(fw.Invalid, "physical uplink"):
            fw.normalise(cfg(proxy=self.proxy_cfg(upstream_iface="wg0")))
        with self.assertRaisesRegex(fw.Invalid, "physical uplink"):
            fw.normalise(cfg(proxy=self.proxy_cfg(
                on=False, bootstrap=True, server="", bootstrap_iface="qsproxy0",
            )))

    def test_proxy_validation_rejects_bad_credentials_and_unusable_endpoints(self):
        for update in (
            {"username": "alice", "password": ""},
            {"username": "", "password": "secret"},
            {"server": "127.0.0.1"},
            {"server": "0.0.0.0"},
            {"server": "224.0.0.1"},
            {"server": "255.255.255.255"},
        ):
            with self.subTest(update=update), self.assertRaises(fw.Invalid):
                fw.normalise(cfg(proxy=self.proxy_cfg(**update)))
        with self.assertRaises(fw.Invalid):
            fw.normalise(cfg(proxy=self.proxy_cfg(on=False, bootstrap=True, bootstrap_iface="")))

    def test_proxy_exclude_and_application_bypass_marks_keep_their_semantics(self):
        normalized = fw.normalise(
            cfg(
                proxy=self.proxy_cfg(),
                ks={"on": True, "iface": "qsproxy0", "endpoints": ["1.2.3.4"]},
                guard={"on": True, "iface": "qsproxy0", "v6": True, "dns": True},
                bypass={"on": True, "mode": "exclude", "path": "user.slice/bypass.slice", "dev": "eth0", "gw": "192.168.1.1"},
                split={"mode": "exclude", "cidrs": ["203.0.113.0/24"], "dev": "eth0", "gw": "192.168.1.1"},
            )
        )
        rules = fw.build_ruleset(normalized)
        self.assertIn("meta mark 0x4a5f accept", rules)
        self.assertIn("ip daddr @split4 accept", rules)
        self.assertIn("meta mark != 0x4a5f meta mark set 0x4a61", rules)
        commands, _ = fw.route_plan(normalized)
        self.assertIn(["ip", "-4", "rule", "add", "pref", "49", "fwmark", "0x4a5f", "lookup", "47110"], commands)

    def test_proxy_split_include_routes_only_selected_networks_and_dns(self):
        normalized = fw.normalise(
            cfg(
                proxy=self.proxy_cfg(),
                ks={"on": True, "iface": "qsproxy0", "endpoints": ["1.2.3.4"]},
                split={"mode": "include", "cidrs": ["10.20.0.0/16"], "iface": "qsproxy0"},
            )
        )
        commands, _ = fw.route_plan(normalized)
        self.assertIn(["ip", "-4", "route", "replace", "10.20.0.0/16", "dev", "qsproxy0"], commands)
        self.assertNotIn(["ip", "-4", "route", "replace", "0.0.0.0/1", "dev", "qsproxy0"], commands)
        self.assertTrue(any("table" in c and c[-1] == "47113" for c in commands))
        rules = fw.build_ruleset(normalized)
        self.assertIn("ip daddr @split4 drop", rules)

    def test_helper_loads_firewall_before_starting_proxy_and_leaves_it_on_failure(self):
        events = []
        normalized = fw.normalise(
            cfg(
                proxy=self.proxy_cfg(),
                ks={"on": True, "iface": "qsproxy0", "endpoints": ["1.2.3.4"]},
                guard={"on": True, "iface": "qsproxy0", "v6": True, "dns": True},
            )
        )
        with (
            patch.object(fw, "load_ruleset", side_effect=lambda c: events.append("firewall")),
            patch.object(fw, "clear_routes", side_effect=lambda: events.append("clear-routes")),
            patch.object(fw, "sing_box_checked", side_effect=lambda: events.append("check-sing-box") or "/usr/bin/sing-box"),
            patch.object(fw, "start_proxy", side_effect=RuntimeError("binary missing")),
        ):
            with self.assertRaisesRegex(RuntimeError, r"firewall policy installed"):
                fw.apply(normalized)
        self.assertEqual(events, ["firewall", "clear-routes", "check-sing-box"])

    def test_always_killswitch_never_uses_proxy_as_a_broad_vpn_endpoint_exception(self):
        state = self.ctl_state(
            wanted="",
            settings=dict(ctl.DEFAULTS, killswitch="always"),
            profiles={
                "p1": {"endpoints": [{"host": "proxy.example", "port": 443, "ips": ["1.2.3.4"]}]},
                "v1": {"endpoints": [{"host": "vpn.example", "port": 51820, "ips": ["5.6.7.8"]}]},
            },
        )
        profs = [
            {"uuid": "p1", "type": "https"},
            {"uuid": "v1", "type": "wireguard"},
        ]
        with patch.object(ctl, "bypass_path", return_value=""):
            desired = ctl.desired(state, {}, profs)
        self.assertEqual(desired["ks"]["endpoints"], ["5.6.7.8"])

    def test_controller_forces_kill_switch_even_when_user_setting_is_off(self):
        with (
            patch.object(ctl, "physical_default", side_effect=[("192.168.1.1", "eth0"), ("fe80::1", "eth0")]),
            patch.object(ctl, "bypass_path", return_value=""),
            patch.object(ctl, "proxy_credentials", return_value=("alice", "secret")),
        ):
            desired = ctl.desired(self.ctl_state(settings=dict(ctl.DEFAULTS, killswitch="off")), {}, [])
        self.assertTrue(desired["ks"]["on"])
        self.assertEqual(desired["ks"]["iface"], "qsproxy0")
        self.assertTrue(desired["guard"]["on"])
        self.assertTrue(desired["guard"]["v6"])
        self.assertTrue(desired["proxy"]["on"])
        self.assertEqual(desired["proxy"]["username"], "alice")
        self.assertEqual(desired["fix"]["dev"], "eth0")

    def test_controller_uses_resolved_endpoint_route_not_default_gateway(self):
        state = self.ctl_state()
        state["profiles"]["p1"]["endpoints"] = [{
            "host": "proxy.lan", "port": 1080, "proto": "tcp",
            "ips": ["192.168.50.20"], "server": "192.168.50.20",
            "upstream_iface": "wlan1", "upstream_gw": "",
        }]
        with (
            patch.object(ctl, "physical_default", side_effect=[("192.168.1.1", "eth0"), ("fe80::1", "eth0")]),
            patch.object(ctl, "bypass_path", return_value=""),
            patch.object(ctl, "proxy_credentials", return_value=None),
        ):
            desired = ctl.desired(state, {}, [])
        self.assertEqual(desired["proxy"]["upstream_iface"], "wlan1")
        self.assertEqual(desired["proxy"]["upstream_gw"], "")
        self.assertEqual(desired["fix"]["dev"], "wlan1")
        self.assertEqual(desired["fix"]["gw"], "")
        commands, _ = fw.route_plan(fw.normalise(desired))
        self.assertIn([
            "ip", "-4", "route", "replace", "192.168.50.20/32", "dev", "wlan1",
        ], commands)
        self.assertNotIn("192.168.1.1", " ".join(" ".join(c) for c in commands))

    def test_controller_bootstraps_hostname_with_firewall_and_no_dns_fallback(self):
        state = self.ctl_state(profiles={"p1": {"endpoints": []}})
        with (
            patch.object(ctl, "physical_default", side_effect=[("192.168.1.1", "eth0"), ("fe80::1", "eth0")]),
            patch.object(ctl, "bypass_path", return_value=""),
            patch.object(ctl, "proxy_credentials", return_value=None),
        ):
            desired = ctl.desired(state, {}, [])
        self.assertTrue(desired["proxy"]["bootstrap"])
        self.assertFalse(desired["proxy"]["on"])
        self.assertTrue(desired["ks"]["on"])
        self.assertEqual(desired["proxy"]["bootstrap_iface"], "eth0")
        self.assertEqual(desired["proxy"]["bootstrap_gw"], "192.168.1.1")

    def test_proxy_endpoint_selection_uses_only_an_available_physical_family(self):
        endpoint = {"ips": ["198.51.100.10", "2001:4860:4860::8888"]}
        with patch.object(ctl, "run", side_effect=[
            (2, "", "no IPv4 route"),
            (0, '[{"dev":"wlan0","gateway":"fe80::1"}]', ""),
        ]):
            selected = ctl.select_proxy_upstream(endpoint)
        self.assertEqual(selected, ("2001:4860:4860::8888", "fe80::1", "wlan0"))
        self.assertEqual(ctl.proxy_server_ip({"server": selected[0], "ips": endpoint["ips"]}), selected[0])

    def test_proxy_dns_name_resolution_never_uses_system_getaddrinfo(self):
        with (
            patch.object(ctl, "secure_proxy_host_lookup", return_value=["1.2.3.4"]) as doh,
            patch.object(ctl.socket, "getaddrinfo", side_effect=AssertionError("system DNS used")),
        ):
            found = ctl.proxy_endpoint({"host": "proxy.example", "port": 443})
        self.assertEqual(found["ips"], ["1.2.3.4"])
        doh.assert_called_once_with("proxy.example")

    def test_proxy_lifecycle_status_is_root_helper_authoritative(self):
        state = self.ctl_state(proxyStarting=True, proxyTry=ctl.time.time())
        with patch.object(ctl, "helper", return_value={"ok": True, "ready": True, "running": True, "interface": "qsproxy0"}):
            active = ctl.scan_proxy_active(state)
        self.assertEqual(active["p1"]["state"], "connected")
        self.assertEqual(active["p1"]["iface"], "qsproxy0")
        self.assertFalse(state["proxyStarting"])
        with patch.object(ctl, "helper", return_value={"ok": True, "ready": False, "running": False, "interface": ""}):
            self.assertEqual(ctl.scan_proxy_active(state), {})

    def test_sync_reports_policy_installed_when_proxy_process_start_fails(self):
        state = ctl.load()
        state["settings"]["killswitch"] = "off"
        state["wanted"] = "p1"
        state["proxies"] = self.ctl_state()["proxies"]
        state["profiles"] = self.ctl_state()["profiles"]
        error = RuntimeError("sing-box missing [firewall policy installed]")
        with (
            patch.object(ctl, "physical_default", side_effect=[("192.168.1.1", "eth0"), ("fe80::1", "eth0")]),
            patch.object(ctl, "bypass_path", return_value=""),
            patch.object(ctl, "proxy_credentials", return_value=None),
            patch.object(ctl, "helper", side_effect=error),
            patch.object(ctl, "helper_stamp", return_value="stamp"),
        ):
            ctl.sync(state, {}, [])
        self.assertTrue(state["ksOn"])
        self.assertIn("policy installed", state["fwError"])



class ProxyHardeningTests(unittest.TestCase):
    """Regression tests for the failure paths and loop prevention of proxy mode."""

    proxy_cfg = ProxyIntegrationTests.proxy_cfg

    def setUp(self):
        self._tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self._tmp.cleanup)
        self._state = patch.object(ctl, "STATE", Path(self._tmp.name) / "vpn.json")
        self._state.start()
        self.addCleanup(self._state.stop)
        with ctl.locked() as s:
            s["proxies"] = [{"uuid": "p1", "name": "T", "type": "socks5", "host": "10.0.0.5", "port": 1080}]
            s["profiles"]["p1"] = {"endpoints": []}
            s["settings"]["killswitch"] = "off"
        self.profile = {"uuid": "p1", "name": "T", "type": "socks5", "host": "10.0.0.5", "port": 1080}

    def connect(self, **patches):
        base = {
            "helper_version": patch.object(ctl, "helper_version", return_value=ctl.HELPER_VERSION),
            "exists": patch.object(ctl.Path, "exists", return_value=True),
        }
        base.update(patches)
        stack = contextlib.ExitStack()
        for item in base.values():
            stack.enter_context(item)
        with stack:
            return ctl.cmd_connect_proxy("p1", self.profile, None, False)

    def test_failure_report_does_not_crash_and_redacts_the_login(self):
        detail = ctl.proxy_failure_detail(self.profile, "bad login hunter2 for alice", ("alice", "hunter2"))
        self.assertNotIn("hunter2", detail)
        self.assertNotIn("alice", detail)
        with self.assertRaises(ctl.VpnError):
            self.connect(
                snapshot=patch.object(ctl, "snapshot", return_value=None),
                upstream=patch.object(ctl, "select_proxy_upstream", side_effect=RuntimeError("no route")),
            )

    def test_failed_arming_keeps_the_proxy_wanted_so_the_kill_switch_stays(self):
        def arm_fails(s, force=False):
            s["fwError"] = "nft: boom"

        with self.assertRaises(ctl.VpnError) as caught:
            self.connect(snapshot=patch.object(ctl, "snapshot", side_effect=arm_fails))
        self.assertIn("Could not arm the proxy firewall", str(caught.exception))
        saved = json.loads(ctl.STATE.read_text())
        self.assertEqual(saved["wanted"], "p1")
        self.assertFalse(saved["proxyStarting"])
        self.assertIn("Could not arm", saved["proxyError"])

    def test_missing_bootstrap_route_for_a_host_name_keeps_the_proxy_wanted(self):
        self.profile.update(host="proxy.example")
        with ctl.locked() as s:
            s["proxies"][0]["host"] = "proxy.example"
        with self.assertRaises(ctl.VpnError):
            self.connect(
                snapshot=patch.object(ctl, "snapshot", return_value=None),
                route=patch.object(ctl, "proxy_bootstrap_route", return_value={}),
            )
        self.assertEqual(json.loads(ctl.STATE.read_text())["wanted"], "p1")

    def test_proxy_start_failure_never_clears_wanted(self):
        calls = []

        def snap(s, force=False):
            calls.append(force)
            if len(calls) == 2:
                s["fwError"] = "The proxy could not be started: sing-box stopped (exit 1) [firewall policy installed]"

        with self.assertRaises(ctl.VpnError):
            self.connect(
                snapshot=patch.object(ctl, "snapshot", side_effect=snap),
                upstream=patch.object(ctl, "select_proxy_upstream", return_value=("10.0.0.5", "192.168.1.1", "eth0")),
            )
        self.assertEqual(json.loads(ctl.STATE.read_text())["wanted"], "p1")

    def test_sing_box_version_gate_accepts_the_verified_line_only(self):
        for good in ("1.14.0", "1.14.9", "1.14.10"):
            self.assertTrue(fw.sing_box_version_ok(good), good)
        for bad in ("1.13.20", "1.15.0", "1.15.0-beta.1", "1.14.9-reF1nd", "1.14", "", "2.0.0", None):
            self.assertFalse(fw.sing_box_version_ok(bad), bad)

    def test_proxy_listening_on_a_dns_port_is_not_marked_into_its_own_tunnel(self):
        for port in (53, 853):
            c = fw.normalise(cfg(proxy=self.proxy_cfg(type="https", port=port)))
            text = fw.build_ruleset(c)
            marks = text.split("chain dnsmark")[1].split("\n  chain ")[0].splitlines()
            exempt = next(i for i, line in enumerate(marks) if f"tcp dport {port} return" in line)
            mark = next(i for i, line in enumerate(marks) if "meta mark set" in line)
            self.assertLess(exempt, mark)
            guard = text.split("chain proxy_dns_guard")[1].split("\n  chain ")[0]
            self.assertLess(guard.index(f"tcp dport {port} accept"), guard.index("reject"))

    def test_socks_udp_relay_to_the_server_is_not_dns_marked(self):
        c = fw.normalise(cfg(proxy=self.proxy_cfg(type="socks5", port=1080)))
        text = fw.build_ruleset(c)
        mark_chain = text.split("chain dnsmark")[1].split("\n  chain ")[0]
        self.assertIn("ip daddr 1.2.3.4 udp return", mark_chain)

    def test_every_proxy_mode_ruleset_keeps_the_default_deny(self):
        for mode in ("off", "exclude"):
            for kind in ("socks5", "https"):
                c = fw.normalise(cfg(
                    ks={"on": False},
                    split={"mode": mode, "cidrs": ["198.51.100.0/24"] if mode == "exclude" else [],
                           "dev": "eth0", "gw": "192.168.1.1", "dev6": "eth0", "gw6": "fe80::1"},
                    guard={"on": True, "iface": "qsproxy0", "v6": True, "dns": True},
                    proxy=self.proxy_cfg(type=kind),
                ))
                text = fw.build_ruleset(c)
                self.assertIn("policy drop", text.split("chain killswitch")[1].split("\n  chain ")[0])
                # nothing but the one proxy socket may be accepted toward a physical address
                accepted = [line for line in text.split("chain killswitch")[1].split("\n  chain ")[0].splitlines()
                            if "accept" in line and "daddr 1.2.3.4" in line]
                self.assertTrue(accepted)
                self.assertTrue(all("tcp dport 443" in l or "udp accept" in l for l in accepted), accepted)


class CancelConnectTests(unittest.TestCase):
    """Cancelling a connection attempt that is still under way."""

    SCRIPT = str(HERE / "vpn-ctl.py")

    def test_connect_runs_finds_only_connects_of_this_script(self):
        rows = [
            (100, 1, ["python3", self.SCRIPT, "connect", "u1"]),
            (101, 1, [self.SCRIPT, "reconnect"]),
            (102, 1, [self.SCRIPT, "tick"]),
            (103, 1, ["python3", "/elsewhere/vpn-ctl.py", "connect", "u2"]),
            (104, 1, ["nmcli", "connection", "up", "uuid", "u1"]),
            (999, 1, ["python3", self.SCRIPT, "connect", "me"]),
        ]
        self.assertEqual(ctl.connect_runs(rows, me=999), [100, 101])

    def test_the_attempt_and_the_nmcli_it_waits_on_are_both_ended(self):
        rows = [
            (100, 1, ["python3", self.SCRIPT, "connect", "u1"]),
            (200, 100, ["nmcli", "-w", "45", "connection", "up", "uuid", "u1"]),
            (300, 1, ["sleep", "5"]),
        ]
        sent = []
        with (
            patch.object(ctl, "_processes", return_value=rows),
            patch.object(ctl.os, "kill", side_effect=lambda pid, sig: sent.append((pid, sig))),
        ):
            self.assertEqual(ctl.stop_connect_runs(), 2)
        self.assertEqual(sorted(pid for pid, _ in sent), [100, 200])
        self.assertTrue(all(sig == ctl.signal.SIGTERM for _, sig in sent))

    def test_nothing_to_stop_signals_nobody(self):
        with (
            patch.object(ctl, "_processes", return_value=[(1, 0, ["init"])]),
            patch.object(ctl.os, "kill") as kill,
        ):
            self.assertEqual(ctl.stop_connect_runs(), 0)
        kill.assert_not_called()

    def test_process_table_reads_this_process(self):
        import os

        table = {pid: (parent, argv) for pid, parent, argv in ctl._processes()}
        self.assertIn(os.getpid(), table)
        self.assertEqual(table[os.getpid()][0], os.getppid())

    def test_a_real_attempt_and_its_child_are_stopped(self):
        import os
        import subprocess
        import sys
        import time

        with tempfile.TemporaryDirectory() as tmp:
            fake = Path(tmp) / "fake-vpn-ctl.py"
            child_file = Path(tmp) / "child.pid"
            fake.write_text(
                "import subprocess, sys, time\n"
                "kid = subprocess.Popen(['sleep', '30'])\n"
                f"open({str(child_file)!r}, 'w').write(str(kid.pid))\n"
                "time.sleep(30)\n"
            )
            run = subprocess.Popen([sys.executable, str(fake), "connect", "u1"])
            try:
                for _ in range(100):
                    if child_file.exists() and child_file.read_text():
                        break
                    time.sleep(0.05)
                kid = int(child_file.read_text())
                with patch.object(ctl, "__file__", str(fake)):
                    self.assertGreaterEqual(ctl.stop_connect_runs(), 2)
                self.assertEqual(run.wait(timeout=5), -ctl.signal.SIGTERM)
                for _ in range(100):
                    try:
                        os.kill(kid, 0)
                    except OSError:
                        break
                    time.sleep(0.05)
                else:
                    self.fail("the child of the attempt is still running")
            finally:
                run.kill()
                run.wait()

    def test_cancel_forgets_the_wish_before_ending_the_attempt(self):
        with (
            tempfile.TemporaryDirectory() as tmp,
            patch.object(ctl, "STATE", Path(tmp) / "vpn.json"),
        ):
            with ctl.locked() as s:
                s.update(wanted="u1", fails=3, gaveUp=True)
            seen = []

            def stopping():
                # Nothing may retry the server once the attempt is gone.
                seen.append(ctl.load()["wanted"])
                return 1

            with (
                patch.object(ctl, "stop_connect_runs", side_effect=stopping),
                patch.object(ctl, "cmd_disconnect", return_value={"ok": True}) as down,
            ):
                self.assertEqual(ctl.cmd_cancel(), {"ok": True})
            self.assertEqual(seen, [""])
            down.assert_called_once()
            s = ctl.load()
            self.assertEqual((s["wanted"], s["fails"], s["gaveUp"]), ("", 0, False))

    def test_cancel_is_a_known_command(self):
        with patch.object(ctl, "cmd_cancel", return_value={"ok": True}) as cancel:
            self.assertEqual(ctl.main(["cancel"]), {"ok": True})
        cancel.assert_called_once()


class SwitchServerTests(unittest.TestCase):
    def test_every_other_vpn_is_stopped_before_returning(self):
        active = [["old1", "old2", "new"], ["old2", "new"], ["new"]]
        with (
            patch.object(ctl, "active_vpns", side_effect=active),
            patch.object(ctl, "run", return_value=(0, "", "")) as run,
            patch.object(ctl.time, "sleep"),
        ):
            ctl.down_others("new")
        downed = [c.args[0][-1] for c in run.call_args_list]
        self.assertEqual(downed, ["old1", "old2"])

    def test_active_vpns_ignores_other_connections(self):
        rows = [["a", "vpn"], ["b", "802-11-wireless"], ["c", "wireguard"]]
        with patch.object(ctl, "table", return_value=rows):
            self.assertEqual(ctl.active_vpns(), ["a", "c"])

    def test_slow_dns_keeps_the_known_address(self):
        release = threading.Event()
        endpoint = {"host": "vpn.example", "ips": ["203.0.113.5"]}
        with (
            patch.object(ctl, "RESOLVE_WAIT", 0.05),
            patch.object(ctl, "endpoint_ips", side_effect=lambda e: release.wait(5) and []),
        ):
            start = time.monotonic()
            ctl.resolve_all([endpoint])
        release.set()
        self.assertLess(time.monotonic() - start, 1)
        self.assertEqual(endpoint["ips"], ["203.0.113.5"])


class StartOnBootTests(unittest.TestCase):
    def test_a_selected_server_is_remembered_even_if_it_fails(self):
        prof = {"uuid": "u2", "name": "x", "type": "openvpn", "needsAuth": True, "endpoint": ""}
        with (
            tempfile.TemporaryDirectory() as tmp,
            patch.object(ctl, "STATE", Path(tmp) / "vpn.json"),
            patch.object(ctl, "scan_profiles", return_value=[prof]),
            patch.object(ctl, "stop_connect_runs"),
            patch.object(ctl, "failure_lines", return_value=[]),
            patch.object(ctl, "snapshot", return_value=([], {}, "", {})),
        ):
            with ctl.locked() as s:
                s["last"] = "u1"
            with self.assertRaises(RuntimeError):
                ctl.cmd_connect("u2")
            self.assertEqual((ctl.load()["selected"], ctl.load()["last"]), ("u2", "u1"))

    def boot(self, act, current, info):
        with (
            tempfile.TemporaryDirectory() as tmp,
            patch.object(ctl, "STATE", Path(tmp) / "vpn.json"),
            patch.object(ctl, "read", return_value="new-boot"),
            patch.object(ctl, "snapshot", return_value=([{"uuid": "u1"}, {"uuid": "u2"}], act, current, info)),
            patch.object(ctl, "helper_version", return_value=ctl.HELPER_VERSION),
            patch.object(ctl, "network_ready", return_value=True),
            patch.object(ctl, "connect_runs", return_value=[]),
            patch.object(ctl, "build_status", return_value={}),
            patch.object(ctl.subprocess, "Popen") as popen,
        ):
            with ctl.locked() as s:
                s.update(selected="u2", last="u1")
                s["settings"]["autoconnect"] = True
            ctl.cmd_tick()
            return ctl.load(), popen.called

    def test_boot_uses_the_selected_server(self):
        s, started = self.boot({}, "", {})
        self.assertEqual((s["wanted"], started), ("u2", True))

    def test_boot_replaces_another_vpn_that_is_already_up(self):
        info = {"state": "connected"}
        s, started = self.boot({"u1": info}, "u1", info)
        self.assertEqual((s["bootPending"], started), ("u2", True))

    def test_a_half_made_tunnel_keeps_the_boot_request(self):
        info = {"state": "connecting"}
        s, _ = self.boot({"u2": info}, "u2", info)
        self.assertEqual(s["bootPending"], "u2")


if __name__ == "__main__":
    unittest.main()
