#!/usr/bin/env python3
"""Tests for the VPN backend (vpn-ctl.py) and the root helper (vpn-fw.py).

Nothing here needs root, NetworkManager or a network: the firewall text and
routing commands are built as plain data, and external programs are mocked.
"""
import importlib.util
import json
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

HERE = Path(__file__).resolve().parents[1]


def load(name, file):
    spec = importlib.util.spec_from_file_location(name, HERE / file)
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod


ctl = load("vpn_ctl", "vpn-ctl.py")
fw = load("vpn_fw", "vpn-fw.py")


def cfg(**over):
    base = {
        "ks": {"on": True, "iface": "wg0", "endpoints": ["203.0.113.7"], "lan": True,
               "dns": True, "persist": False},
        "split": {"mode": "off", "cidrs": [], "iface": "", "gw": "", "dev": ""},
        "bypass": {"on": False, "path": "", "gw": "", "dev": ""},
        "guard": {"on": False, "iface": "", "v6": False, "dns": False},
        "fix": {"on": False, "iface": "", "gw": "", "dev": "", "gw6": "", "dev6": ""},
    }
    for k, v in over.items():
        base[k].update(v)
    return base


class ParsingTests(unittest.TestCase):
    def test_vpn_data_splits_keys_but_keeps_commas_inside_values(self):
        d = ctl.parse_data("ca = /home/u/ca.pem, connection-type = password, "
                           "remote = a.example:1194:udp, b.example:443:tcp, username = bob")
        self.assertEqual(d["connection-type"], "password")
        self.assertEqual(d["remote"], "a.example:1194:udp, b.example:443:tcp")
        self.assertEqual(d["username"], "bob")

    def test_openvpn_endpoints_use_defaults_for_missing_parts(self):
        eps = ctl.ovpn_endpoints({"remote": "a.example, b.example:443:tcp", "port": "1195"})
        self.assertEqual(eps[0], {"host": "a.example", "port": 1195, "proto": "udp"})
        self.assertEqual(eps[1], {"host": "b.example", "port": 443, "proto": "tcp"})

    def test_config_endpoints_for_both_kinds(self):
        wg = "[Interface]\nPrivateKey=x\n[Peer]\nEndpoint = [2001:db8::1]:51820\n"
        self.assertEqual(ctl.config_endpoints(wg, "wireguard"),
                         [{"host": "2001:db8::1", "port": 51820, "proto": "udp"}])
        ov = "client\nproto tcp\nremote vpn.example 443\nremote 198.51.100.4\n"
        got = ctl.config_endpoints(ov, "openvpn")
        self.assertEqual(got[0], {"host": "vpn.example", "port": 443, "proto": "tcp"})
        self.assertEqual(got[1]["port"], 1194)

    def test_merge_keeps_known_addresses(self):
        old = [{"host": "a", "port": 1, "proto": "udp", "ips": ["1.2.3.4"]}]
        new = [{"host": "a", "port": 1, "proto": "udp"}, {"host": "b", "port": 2, "proto": "udp"}]
        merged = ctl.merge_endpoints(new, old)
        self.assertEqual(merged[0]["ips"], ["1.2.3.4"])
        self.assertEqual(merged[1]["ips"], [])


class DesiredStateTests(unittest.TestCase):
    def state(self, **over):
        s = {"settings": dict(ctl.DEFAULTS), "rules": [], "apps": [], "wanted": "", "last": "",
             "profiles": {"u1": {"endpoints": [{"host": "h", "port": 1, "proto": "udp", "ips": ["203.0.113.7"]}]}}}
        s["settings"].update(over.pop("settings", {}))
        s.update(over)
        return s

    def desired(self, s, act):
        with patch.object(ctl, "physical_default", return_value=("192.168.1.1", "eth0")), \
             patch.object(ctl, "bypass_path", return_value=""):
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
        self.assertEqual(cfg_["ks"]["iface"], "")          # tunnel is not up yet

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
        self.assertEqual((got["mode"], got["dev"], got["gw"]), ("exclude", "eth0", "192.168.1.1"))

    def test_include_only_applies_while_the_tunnel_is_up(self):
        s = self.state(settings={"split": "include"}, rules=["10.8.0.0/16"])
        self.assertTrue(ctl.is_empty(self.desired(s, {})))
        self.assertFalse(ctl.is_empty(self.desired(s, {"u1": {"iface": "tun0", "state": "connected"}})))


class FirewallTextTests(unittest.TestCase):
    def rules(self, **over):
        return fw.build_ruleset(fw.normalise(cfg(**over)))

    def test_full_block_has_default_drop_tunnel_and_server_exceptions(self):
        text = self.rules()
        self.assertIn("policy drop", text)
        self.assertIn('oifname "wg0" accept', text)
        self.assertIn("ip daddr { 203.0.113.7 } accept", text)
        self.assertIn("th dport { 53, 853 } drop", text)
        self.assertIn("192.168.0.0/16", text)

    def test_lan_and_dns_options_change_the_text(self):
        text = self.rules(ks={"lan": False, "dns": False})
        self.assertNotIn("192.168.0.0/16", text)
        self.assertNotIn("853", text)

    def test_dns_block_waits_for_the_tunnel(self):
        self.assertNotIn("853", self.rules(ks={"iface": ""}))

    def test_exclude_networks_stay_reachable_under_the_kill_switch(self):
        text = self.rules(split={"mode": "exclude", "cidrs": ["203.0.113.0/24"]})
        self.assertIn("ip daddr { 203.0.113.0/24 } accept", text)

    def test_include_mode_only_protects_the_listed_networks(self):
        text = self.rules(split={"mode": "include", "cidrs": ["10.8.0.0/16"], "iface": "tun0"})
        self.assertIn("policy accept", text)
        self.assertIn("ip daddr { 10.8.0.0/16 } drop", text)

    def test_app_bypass_marks_by_cgroup_level(self):
        text = self.rules(bypass={"on": True, "dev": "eth0", "gw": "192.168.1.1",
                                  "path": "user.slice/user-1000.slice/user@1000.service/qsvpn-bypass.slice"})
        self.assertIn('socket cgroupv2 level 4 "user.slice/user-1000.slice/user@1000.service/qsvpn-bypass.slice"', text)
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
        self.bad(split={"mode": "everything"})
        self.bad(bypass={"on": True, "dev": "eth0", "path": "a/../../b"})
        self.bad(bypass={"on": True, "dev": "eth0", "path": 'x" accept; "'})

    def test_networks_are_normalised(self):
        c = fw.normalise(cfg(split={"mode": "exclude", "cidrs": ["192.168.1.77/24", "10.1.2.3"]}))
        self.assertEqual(c["split"]["cidrs"], ["192.168.1.0/24", "10.1.2.3/32"])


class RoutePlanTests(unittest.TestCase):
    def test_exclude_uses_its_own_table_and_rules(self):
        c = fw.normalise(cfg(split={"mode": "exclude", "cidrs": ["203.0.113.0/24"],
                                    "gw": "192.168.1.1", "dev": "eth0"}))
        cmds, _ = fw.route_plan(c)
        self.assertIn(["ip", "-4", "route", "replace", "default", "via", "192.168.1.1",
                       "dev", "eth0", "table", "47110"], cmds)
        self.assertIn(["ip", "-4", "rule", "add", "pref", "50", "to", "203.0.113.0/24",
                       "lookup", "47110"], cmds)

    def test_include_adds_routes_on_the_tunnel(self):
        c = fw.normalise(cfg(split={"mode": "include", "cidrs": ["10.8.0.0/16"], "iface": "tun0"}))
        cmds, _ = fw.route_plan(c)
        self.assertEqual(cmds, [["ip", "-4", "route", "replace", "10.8.0.0/16", "dev", "tun0"]])

    def test_bypass_marks_get_a_rule(self):
        c = fw.normalise(cfg(bypass={"on": True, "dev": "eth0", "gw": "192.168.1.1", "path": "a/b"}))
        cmds, _ = fw.route_plan(c)
        self.assertIn(["ip", "-4", "rule", "add", "pref", "49", "fwmark", "0x4a5f",
                       "lookup", "47110"], cmds)


class SyncTests(unittest.TestCase):
    def fresh(self):
        s = ctl.load.__wrapped__() if hasattr(ctl.load, "__wrapped__") else None
        with tempfile.TemporaryDirectory() as tmp, patch.object(ctl, "STATE", Path(tmp) / "vpn.json"):
            return ctl.load()

    def test_helper_is_not_called_when_nothing_ever_needed_it(self):
        s = self.fresh()
        with patch.object(ctl, "physical_default", return_value=("", "")), \
             patch.object(ctl, "bypass_path", return_value=""), \
             patch.object(ctl, "helper") as helper:
            ctl.sync(s, {}, [])
        helper.assert_not_called()

    def test_changes_are_applied_once_and_cleared_when_turned_off(self):
        s = self.fresh()
        s["settings"]["killswitch"] = "always"
        with patch.object(ctl, "physical_default", return_value=("", "")), \
             patch.object(ctl, "bypass_path", return_value=""), \
             patch.object(ctl, "helper", return_value={"ok": True}) as helper:
            ctl.sync(s, {}, [])
            ctl.sync(s, {}, [])
            self.assertEqual(helper.call_count, 1)
            self.assertEqual(helper.call_args[0][0], "apply")
            self.assertTrue(s["ksOn"])
            s["settings"]["killswitch"] = "off"
            ctl.sync(s, {}, [])
            self.assertEqual(helper.call_args[0][0], "clear")
            self.assertFalse(s["ksOn"])

    def test_missing_helper_is_reported_not_raised(self):
        s = self.fresh()
        s["settings"]["killswitch"] = "always"
        with patch.object(ctl, "physical_default", return_value=("", "")), \
             patch.object(ctl, "bypass_path", return_value=""), \
             patch.object(ctl, "helper", side_effect=RuntimeError("The firewall helper is not installed")):
            ctl.sync(s, {}, [])
        self.assertIn("not installed", s["fwError"])
        self.assertFalse(s["ksOn"])

    def test_state_round_trips_and_keeps_user_choices(self):
        with tempfile.TemporaryDirectory() as tmp, patch.object(ctl, "STATE", Path(tmp) / "q/vpn.json"):
            with ctl.locked() as s:
                s["settings"]["killswitch"] = "auto"
                s["rules"] = ["10.0.0.0/8"]
            again = ctl.load()
            self.assertEqual(again["settings"]["killswitch"], "auto")
            self.assertEqual(again["rules"], ["10.0.0.0/8"])
            self.assertTrue(again["settings"]["reconnect"])     # default filled in


class HelperVersionTests(unittest.TestCase):
    UP = {"u1": {"iface": "tun0", "state": "connected", "ip6": False}}

    def run_sync(self, result):
        with tempfile.TemporaryDirectory() as tmp, patch.object(ctl, "STATE", Path(tmp) / "vpn.json"):
            s = ctl.load()
        s["profiles"] = {"u1": {"endpoints": [{"host": "h", "port": 1, "proto": "udp", "ips": ["203.0.113.7"]}]}}
        with patch.object(ctl, "physical_default", return_value=("192.168.1.1", "eth0")), \
             patch.object(ctl, "bypass_path", return_value=""), \
             patch.object(ctl, "helper", return_value=result):
            ctl.sync(s, self.UP, [{"uuid": "u1"}])
        return s

    def test_an_old_helper_is_called_out_instead_of_trusted(self):
        s = self.run_sync({"ok": True, "warnings": []})
        self.assertIn("out of date", s["fwError"])

    def test_the_current_helper_raises_no_complaint(self):
        s = self.run_sync({"ok": True, "warnings": [], "version": fw.VERSION})
        self.assertEqual(s["fwError"], "")
        self.assertEqual(fw.VERSION, ctl.HELPER_VERSION)


class ActionTests(unittest.TestCase):
    def test_split_add_validates_and_normalises(self):
        with tempfile.TemporaryDirectory() as tmp, patch.object(ctl, "STATE", Path(tmp) / "vpn.json"), \
             patch.object(ctl, "snapshot"):
            ctl.cmd_split("add", "192.168.5.9/24")
            ctl.cmd_split("add", "192.168.5.0/24")
            self.assertEqual(ctl.load()["rules"], ["192.168.5.0/24"])
            with self.assertRaises(RuntimeError):
                ctl.cmd_split("add", "everything")
            with self.assertRaises(RuntimeError):
                ctl.cmd_split("add", "0.0.0.0/0")
            ctl.cmd_split("del", "192.168.5.0/24")
            self.assertEqual(ctl.load()["rules"], [])

    def test_set_rejects_unknown_values(self):
        with tempfile.TemporaryDirectory() as tmp, patch.object(ctl, "STATE", Path(tmp) / "vpn.json"), \
             patch.object(ctl, "snapshot"):
            ctl.cmd_set("killswitch", "always")
            self.assertEqual(ctl.load()["settings"]["killswitch"], "always")
            with self.assertRaises(RuntimeError):
                ctl.cmd_set("killswitch", "sometimes")
            with self.assertRaises(RuntimeError):
                ctl.cmd_set("lan", "maybe")

    def test_geo_lookup_normalises_and_remembers_the_country_per_server(self):
        reply = json.dumps({"success": True, "ip": "198.51.100.9", "country": "Switzerland",
                            "country_code": "ch", "city": "Zurich", "connection": {"isp": "Example AG"}})
        with tempfile.TemporaryDirectory() as tmp, patch.object(ctl, "STATE", Path(tmp) / "vpn.json"):
            with ctl.locked() as s:
                s["since"] = {"uuid": "u1", "t": 1}
                s["profiles"]["u1"] = {}
            with patch.object(ctl, "run", return_value=(0, reply, "")):
                got = ctl.cmd_geo("wg0")["geo"]
            self.assertEqual((got["cc"], got["city"], got["isp"]), ("CH", "Zurich", "Example AG"))
            s = ctl.load()
            self.assertEqual(s["geo"]["uuid"], "u1")
            self.assertEqual(s["profiles"]["u1"]["cc"], "CH")

    def test_geo_lookup_takes_the_country_most_services_agree_on(self):
        def fake_run(args, stdin=None, timeout=45):
            url = args[-1]
            if "ipwho" in url:
                return 0, json.dumps({"success": True, "ip": "203.0.113.5", "country": "Netherlands",
                                      "country_code": "NL", "city": "Amsterdam"}), ""
            if "ipinfo" in url:
                return 0, json.dumps({"ip": "203.0.113.5", "country": "DE", "city": "Frankfurt"}), ""
            if "ip-api" in url:
                return 0, json.dumps({"status": "success", "query": "203.0.113.5", "country": "Germany",
                                      "countryCode": "DE", "city": "Frankfurt", "isp": "Example"}), ""
            if "country.is" in url:
                return 0, json.dumps({"ip": "203.0.113.5", "country": "DE"}), ""
            return 7, "", "unreachable"
        with patch.object(ctl, "run", side_effect=fake_run):
            got = ctl.geo_lookup("wg0")
        self.assertEqual((got["cc"], got["country"], got["city"], got["votes"]),
                         ("DE", "Germany", "Frankfurt", "3/4"))

    def test_geo_lookup_ignores_answers_for_another_address_and_bad_codes(self):
        def fake_run(args, stdin=None, timeout=45):
            url = args[-1]
            if "ipwho" in url:
                return 0, json.dumps({"success": True, "ip": "203.0.113.5", "country_code": "uk"}), ""
            if "ipinfo" in url:
                return 0, json.dumps({"ip": "198.51.100.1", "country": "US"}), ""
            if "country.is" in url:
                return 0, json.dumps({"ip": "203.0.113.5", "country": "XX"}), ""
            return 7, "", "unreachable"
        with patch.object(ctl, "run", side_effect=fake_run):
            got = ctl.geo_lookup("wg0")
        self.assertEqual((got["cc"], got["votes"]), ("GB", "1/1"))

    def test_geo_answer_for_a_server_that_was_replaced_is_not_shown(self):
        reply = json.dumps({"success": True, "ip": "198.51.100.9", "country_code": "CH"})
        with tempfile.TemporaryDirectory() as tmp, patch.object(ctl, "STATE", Path(tmp) / "vpn.json"):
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

    def connect(self, tmp, creds, up_error=None, hint="", profile=None):
        """Run cmd_connect against a fake NetworkManager."""
        calls = []

        def fake_nm(*args, **kw):
            calls.append(args)
            if "up" in args and up_error:
                raise RuntimeError(up_error)
            return ""

        with patch.object(ctl, "STATE", Path(tmp) / "vpn.json"), \
             patch.object(ctl, "scan_profiles", return_value=[profile or self.PROFILE]), \
             patch.object(ctl, "scan_active", return_value={}), \
             patch.object(ctl, "snapshot", return_value=([], {}, "", {})), \
             patch.object(ctl, "run", return_value=(0, "", "")), \
             patch.object(ctl, "endpoint_ips", return_value=[]), \
             patch.object(ctl, "failure_lines", return_value=[hint] if hint else []), \
             patch.object(ctl, "nm", side_effect=fake_nm):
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
        code = ("import importlib.util,sys;"
                "spec=importlib.util.spec_from_file_location('c',sys.argv[1]);"
                "m=importlib.util.module_from_spec(spec);spec.loader.exec_module(m);"
                "print(m.read_credentials())")
        p = subprocess.Popen([sys.executable, "-c", code, str(HERE / "vpn-ctl.py")],
                             stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True)
        p.stdin.write("alice\np@ss word\n")
        p.stdin.flush()                      # the pipe stays open, like the card's
        try:
            out = p.stdout.readline()        # a hang here would time the test out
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

    def test_a_failed_connection_does_not_count_as_a_saved_login(self):
        with tempfile.TemporaryDirectory() as tmp:
            _, error, s = self.connect(tmp, ("alice", "secret"), up_error="Timed out")
            self.assertEqual(error, "Timed out")
            self.assertFalse(s["profiles"]["u1"].get("authSaved"))

    def test_wrong_password_asks_again_and_shows_the_reason(self):
        with tempfile.TemporaryDirectory() as tmp:
            with patch.object(ctl, "STATE", Path(tmp) / "vpn.json"):
                with ctl.locked() as s:
                    s["profiles"]["u1"] = {"authSaved": True}
            saved = dict(self.PROFILE, needsAuth=False)
            _, error, s = self.connect(tmp, None, up_error="Connection activation failed",
                                       hint="AUTH_FAILED", profile=saved)
            self.assertEqual(error, "Connection activation failed (AUTH_FAILED)")
            self.assertFalse(s["profiles"]["u1"]["authSaved"])

    def test_missing_login_is_reported_before_anything_is_changed(self):
        with tempfile.TemporaryDirectory() as tmp:
            calls, error, _ = self.connect(tmp, None)
            self.assertIn("user name and password", error)
            self.assertFalse(any("up" in c for c in calls))

    def test_failure_hint_picks_the_last_openvpn_problem(self):
        log = ("Dec 16 10:00:01 pc nm-openvpn[12]: Options error: Unrecognized option or missing parameter(s)\n"
               "Dec 16 10:00:02 pc NetworkManager[1]: <info>  something unrelated\n"
               "Dec 16 10:00:03 pc nm-openvpn[12]: AUTH: Received control message: AUTH_FAILED\n")
        with patch.object(ctl, "run", return_value=(0, log, "")):
            self.assertEqual(ctl.failure_hint(), "AUTH: Received control message: AUTH_FAILED")
        with patch.object(ctl, "run", return_value=(1, "", "no access")):
            self.assertEqual(ctl.failure_hint(), "")


class EmbeddedLoginTests(unittest.TestCase):
    def test_login_file_next_to_the_config(self):
        with tempfile.TemporaryDirectory() as tmp:
            (Path(tmp) / "creds.txt").write_text("bob\nhunter2\n")
            self.assertEqual(ctl.embedded_login("client\nauth-user-pass creds.txt\n", tmp),
                             ("bob", "hunter2"))
            self.assertEqual(ctl.embedded_login('auth-user-pass "creds.txt"', tmp), ("bob", "hunter2"))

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
            conf.write_text("client\nremote vpn.example.com 1194\nauth-user-pass pw.txt\n")
            with patch.object(ctl, "STATE", Path(tmp) / "vpn.json"), \
                 patch.object(ctl, "plugins", return_value={"openvpn": True}), \
                 patch.object(ctl, "ensure_password_type"), \
                 patch.object(ctl, "nm", side_effect=fake_nm):
                got = ctl.cmd_import(str(conf))
                s = ctl.load()
        self.assertTrue(got["login"])
        self.assertTrue(s["profiles"][got["uuid"]]["authSaved"])
        modify = next(c for c in calls if "vpn.secrets" in c)
        self.assertIn("username=bob", modify)
        self.assertIn("password=hunter2", modify)


class SplitSiteTests(unittest.TestCase):
    def test_site_names_are_cleaned_up(self):
        self.assertEqual(ctl.clean_domain("https://www.Example.com/page?x=1"), "www.example.com")
        self.assertEqual(ctl.clean_domain("*.example.com"), "example.com")
        self.assertEqual(ctl.clean_domain("example.com:8443"), "example.com")
        self.assertEqual(ctl.clean_domain("bücher.de"), "xn--bcher-kva.de")
        for bad in ("", "everything", "10.0.0.256", "1.2.3.4", "exa mple.com", "-a.com"):
            self.assertEqual(ctl.clean_domain(bad), "", bad)

    def test_lookup_returns_host_networks_and_skips_useless_answers(self):
        answers = [(2, 1, 6, "", ("93.184.216.34", 0)), (2, 1, 6, "", ("93.184.216.34", 0)),
                   (10, 1, 6, "", ("2606:2800:220:1::1", 0, 0, 0)),
                   (2, 1, 6, "", ("0.0.0.0", 0)), (2, 1, 6, "", ("127.0.0.1", 0))]
        with patch.object(ctl.socket, "getaddrinfo", return_value=answers):
            self.assertEqual(ctl.lookup("example.com"), ["2606:2800:220:1::1/128", "93.184.216.34/32"])
        with patch.object(ctl.socket, "getaddrinfo", side_effect=OSError):
            self.assertEqual(ctl.lookup("nope.example"), [])

    def test_adding_a_site_stores_it_and_its_addresses_become_split_rules(self):
        with tempfile.TemporaryDirectory() as tmp, patch.object(ctl, "STATE", Path(tmp) / "vpn.json"), \
             patch.object(ctl, "snapshot"), patch.object(ctl, "lookup", return_value=["93.184.216.34/32"]):
            ctl.cmd_split("add", "https://Example.com/x")
            ctl.cmd_split("add", "192.168.5.9/24")
            s = ctl.load()
            self.assertEqual(s["domains"], ["example.com"])
            self.assertEqual(ctl.split_networks(s), ["192.168.5.0/24", "93.184.216.34/32"])
            self.assertTrue(ctl.has_split(s))
            ctl.cmd_split("del", "example.com")
            s = ctl.load()
            self.assertEqual((s["domains"], s["domainIps"]), ([], {}))

    def test_a_name_that_does_not_resolve_is_refused(self):
        with tempfile.TemporaryDirectory() as tmp, patch.object(ctl, "STATE", Path(tmp) / "vpn.json"), \
             patch.object(ctl, "snapshot"), patch.object(ctl, "lookup", return_value=[]):
            with self.assertRaises(RuntimeError):
                ctl.cmd_split("add", "no-such-site.example")
            self.assertEqual(ctl.load()["domains"], [])
            with self.assertRaises(RuntimeError):
                ctl.cmd_split("add", "not a site")

    def test_addresses_are_looked_up_again_when_old_and_kept_when_the_lookup_fails(self):
        s = {"domains": ["example.com"], "domainIps": {"example.com": {"ips": ["1.1.1.1/32"], "t": 0}}}
        with patch.object(ctl, "lookup", return_value=["2.2.2.2/32"]):
            ctl.refresh_domains(s)
        self.assertEqual(s["domainIps"]["example.com"]["ips"], ["2.2.2.2/32"])
        s["domainIps"]["example.com"]["t"] = 0
        with patch.object(ctl, "lookup", return_value=[]):
            ctl.refresh_domains(s)
        self.assertEqual(s["domainIps"]["example.com"]["ips"], ["2.2.2.2/32"])
        with patch.object(ctl, "lookup") as fresh:       # recent enough: no new lookup
            ctl.refresh_domains(s)
            fresh.assert_not_called()

    def test_split_mode_turns_on_with_only_a_site(self):
        s = {"settings": dict(ctl.DEFAULTS, split="include"), "rules": [], "apps": [], "wanted": "", "last": "",
             "domains": ["example.com"], "domainIps": {"example.com": {"ips": ["93.184.216.34/32"], "t": 1}},
             "profiles": {}}
        with patch.object(ctl, "physical_default", return_value=("192.168.1.1", "eth0")), \
             patch.object(ctl, "bypass_path", return_value=""):
            cfg_ = ctl.desired(s, {"u1": {"iface": "tun0"}}, [])
        self.assertEqual(cfg_["split"]["mode"], "include")
        self.assertEqual(cfg_["split"]["cidrs"], ["93.184.216.34/32"])


class ErrorReportTests(unittest.TestCase):
    def test_nmcli_failure_keeps_the_extra_lines_as_detail(self):
        err = "Warning: something odd\nError: Failed to import 'x.ovpn': unsupported option"
        with patch.object(ctl, "run", return_value=(1, "", err)):
            with self.assertRaises(ctl.VpnError) as got:
                ctl.nm("connection", "import")
        self.assertEqual(str(got.exception), "Error: Failed to import 'x.ovpn': unsupported option")
        self.assertEqual(got.exception.detail, "Warning: something odd")

    def test_failed_connection_explains_server_and_log(self):
        prof = {"name": "work", "type": "openvpn", "endpoint": "vpn.example.com:1194"}
        text = ctl.failure_detail(prof, ["TLS Error: handshake failed", "Exiting due to fatal error"])
        self.assertIn("Server: work (openvpn)", text)
        self.assertIn("Address: vpn.example.com:1194", text)
        self.assertIn("TLS Error: handshake failed", text)
        self.assertIn("journalctl", ctl.failure_detail(prof, []))

    def test_import_error_names_the_file(self):
        with tempfile.TemporaryDirectory() as tmp:
            conf = Path(tmp) / "bad.ovpn"
            conf.write_text("client\nremote x 1194\n")
            with patch.object(ctl, "plugins", return_value={"openvpn": True}), \
                 patch.object(ctl, "nm", side_effect=ctl.VpnError("Error: not valid", "line 2 unknown")):
                with self.assertRaises(ctl.VpnError) as got:
                    ctl.cmd_import(str(conf))
        self.assertIn("bad.ovpn", got.exception.detail)
        self.assertIn("line 2 unknown", got.exception.detail)


class FullTunnelTests(unittest.TestCase):
    """The whole system goes through the VPN; only the split rules are exceptions."""

    UP = {"u1": {"iface": "tun0", "state": "connected", "ip6": False}}

    def state(self, **over):
        s = {"settings": dict(ctl.DEFAULTS), "rules": [], "apps": [], "wanted": "u1", "last": "",
             "profiles": {"u1": {"endpoints": [{"host": "h", "port": 1, "proto": "udp",
                                                "ips": ["203.0.113.7"]}]}}}
        s["settings"].update(over.pop("settings", {}))
        s.update(over)
        return s

    def desired(self, s, act):
        with patch.object(ctl, "physical_default", return_value=("192.168.1.1", "eth0")), \
             patch.object(ctl, "bypass_path", return_value=""):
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
        self.assertEqual((got["on"], got["iface"], got["dev"], got["gw"]),
                         (True, "tun0", "eth0", "192.168.1.1"))
        self.assertFalse(self.desired(self.state(fixed="wg9"), self.UP)["fix"]["on"])

    def test_the_decision_sticks_until_the_tunnel_is_gone(self):
        s = self.state()
        with patch.object(ctl, "leaks", return_value=True):
            ctl.update_fixed(s, self.UP)
        self.assertEqual(s["fixed"], "tun0")
        with patch.object(ctl, "leaks", return_value=False):    # routes now in place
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
        text = self.text(ks={"on": False}, guard={"on": True, "iface": "tun0", "dns": True})
        self.assertIn("chain guard", text)
        self.assertIn('oifname "tun0" accept', text)
        self.assertIn("meta nfproto ipv6 drop", text)
        self.assertIn("th dport { 53, 853 } drop", text)

    def test_guard_leaves_ipv6_alone_when_the_tunnel_has_it(self):
        text = self.text(ks={"on": False}, guard={"on": True, "iface": "tun0", "v6": True})
        self.assertNotIn("nfproto ipv6", text)

    def test_guard_lets_the_excluded_networks_and_bypassed_apps_out(self):
        text = self.text(ks={"on": False}, guard={"on": True, "iface": "tun0", "dns": True},
                         split={"mode": "exclude", "cidrs": ["203.0.113.0/24", "2001:db8::/32"]},
                         bypass={"on": True, "dev": "eth0", "path": "a/b"})
        chain = text[text.index("chain guard"):]
        self.assertLess(chain.index("203.0.113.0/24"), chain.index("nfproto ipv6 drop"))
        self.assertLess(chain.index("2001:db8::/32"), chain.index("nfproto ipv6 drop"))
        self.assertLess(chain.index("meta mark 0x4a5f accept"), chain.index("th dport"))

    def test_forwarded_traffic_may_only_leave_through_the_tunnel(self):
        text = self.text()
        chain = text[text.index("chain forward"):]
        self.assertIn("hook forward", chain)
        self.assertIn('oifname "wg0" accept', chain)
        self.assertIn("    drop\n  }", chain)
        self.assertNotIn("chain forward", self.text(split={"mode": "include", "cidrs": ["10.8.0.0/16"],
                                                          "iface": "tun0"}))

    def test_guard_is_not_part_of_the_boot_rules(self):
        c = fw.normalise(cfg(guard={"on": True, "iface": "tun0"}))
        self.assertNotIn("chain guard", fw.build_ruleset(c, boot=True))

    def test_forced_default_route_keeps_the_servers_outside_and_splits_the_rest(self):
        c = fw.normalise(cfg(fix={"on": True, "iface": "tun0", "gw": "192.168.1.1", "dev": "eth0"}))
        cmds, _ = fw.route_plan(c)
        host = ["ip", "-4", "route", "replace", "203.0.113.7/32", "via", "192.168.1.1", "dev", "eth0"]
        low = ["ip", "-4", "route", "replace", "0.0.0.0/1", "dev", "tun0"]
        high = ["ip", "-4", "route", "replace", "128.0.0.0/1", "dev", "tun0"]
        self.assertEqual(cmds, [host, low, high])       # the server first, or the tunnel would loop

    def test_default_route_is_never_forced_without_a_way_to_reach_the_server(self):
        no_servers = fw.normalise(cfg(ks={"endpoints": []},
                                      fix={"on": True, "iface": "tun0", "dev": "eth0"}))
        self.assertFalse(no_servers["fix"]["on"])
        no_dev = fw.normalise(cfg(fix={"on": True, "iface": "tun0"}))
        self.assertFalse(no_dev["fix"]["on"])
        self.assertEqual(fw.route_plan(no_dev)[0], [])

    def test_ipv6_default_halves_only_when_the_tunnel_has_ipv6(self):
        c = fw.normalise(cfg(fix={"on": True, "iface": "tun0", "dev": "eth0"},
                             guard={"on": True, "iface": "tun0", "v6": True}))
        cmds, _ = fw.route_plan(c)
        self.assertIn(["ip", "-6", "route", "replace", "::/1", "dev", "tun0"], cmds)
        self.assertIn(["ip", "-6", "route", "replace", "8000::/1", "dev", "tun0"], cmds)

    def test_ipv6_networks_can_be_excluded(self):
        c = fw.normalise(cfg(split={"mode": "exclude", "cidrs": ["2001:db8::/32"],
                                    "gw6": "fe80::1", "dev6": "eth0"}))
        cmds, warn = fw.route_plan(c)
        self.assertIn(["ip", "-6", "route", "replace", "default", "via", "fe80::1",
                       "dev", "eth0", "table", "47110"], cmds)
        self.assertIn(["ip", "-6", "rule", "add", "pref", "50", "to", "2001:db8::/32",
                       "lookup", "47110"], cmds)
        self.assertEqual(warn, [])

    def test_ipv6_exclusion_without_an_outside_route_says_so(self):
        c = fw.normalise(cfg(split={"mode": "exclude", "cidrs": ["2001:db8::/32"]}))
        self.assertTrue(fw.route_plan(c)[1])

    def test_hostile_values_are_still_refused(self):
        with self.assertRaises(fw.Invalid):
            fw.normalise(cfg(fix={"on": True, "iface": 'tun0"; flush ruleset; "', "dev": "eth0"}))
        with self.assertRaises(fw.Invalid):
            fw.normalise(cfg(guard={"on": True, "iface": "a" * 16}))


if __name__ == "__main__":
    unittest.main()
