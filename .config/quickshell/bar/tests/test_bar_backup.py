"""Tests for scripts/bar-backup.py: full backup and restore of the bar.

Every test runs the script as a subprocess against a throwaway HOME, so the
real state folders are never touched.
"""

import json
import os
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

SCRIPT = Path(__file__).resolve().parents[1] / "scripts" / "bar-backup.py"


class BarBackupTest(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        root = Path(self.tmp.name)
        self.home = root / "home"
        self.env = {
            "PATH": os.environ.get("PATH", "/usr/bin:/bin"),
            "HOME": str(self.home),
            "XDG_STATE_HOME": str(self.home / ".local/state"),
            "XDG_CONFIG_HOME": str(self.home / ".config"),
        }
        self.state = self.home / ".local/state/quickshell/by-shell/old"
        self.shell = root / "shell"
        self.backups = root / "backups"
        for folder in (self.state, self.shell, self.home / ".local/state/quickshell-monitor",
                       self.home / ".config/Scheduler/data"):
            folder.mkdir(parents=True)
        self.write(self.state / "bar-layout.json", '{"fontSize":15}')
        self.write(self.state / "dock.json", '{"pinned":["firefox","zed"],"backgroundColor":"#112233"}')
        self.write(self.shell / "notes.json", '{"text":"hello \u00e9"}')
        self.write(self.shell / "cities.json", '{"homeCity":"Europe/Warsaw|Warsaw"}')
        app = self.home / ".local/state/quickshell"
        self.write(app / "reminders.json", '{"items":[1]}')
        self.write(app / "vpn-secrets.json", '{"token":"s"}', 0o600)
        self.write(app / "feeds.lock", "not data")
        self.write(self.home / ".local/state/quickshell-monitor/state.json", '{"m":1}')
        self.write(self.home / ".config/Scheduler/data/state.json",
                   '{"savedAt":1000,"state":{"projects":[{"id":"p","name":"P"}],"sched":{}}}')

    def tearDown(self):
        self.tmp.cleanup()

    @staticmethod
    def write(path, text, mode=0o644):
        path.write_text(text, encoding="utf-8")
        path.chmod(mode)

    def run_cli(self, *args):
        out = subprocess.run([sys.executable, str(SCRIPT), *args], capture_output=True,
                             text=True, env=self.env)
        return json.loads(out.stdout)

    def backup(self):
        return self.run_cli("backup", "--state-dir", str(self.state),
                            "--shell-dir", str(self.shell), "--dir", str(self.backups))

    def test_backup_covers_everything_and_skips_lock_files(self):
        result = self.backup()
        self.assertTrue(result["ok"], result)
        record = json.loads(Path(result["path"]).read_text())
        names = sorted((f["group"], f["name"]) for f in record["files"])
        self.assertIn(("shell-state", "dock.json"), names)
        self.assertIn(("shell-files", "notes.json"), names)
        self.assertIn(("app-state", "vpn-secrets.json"), names)
        self.assertIn(("scheduler", "state.json"), names)
        self.assertNotIn(("app-state", "feeds.lock"), names)
        self.assertEqual(result["summary"]["pinned"], 2)
        self.assertEqual(result["summary"]["projects"], 1)

    def test_backup_file_is_private(self):
        result = self.backup()
        self.assertEqual(Path(result["path"]).stat().st_mode & 0o777, 0o600)

    def test_restore_onto_a_fresh_install_in_another_folder(self):
        path = self.backup()["path"]
        for folder in (self.home, self.shell):
            for item in sorted(folder.rglob("*"), reverse=True):
                item.unlink() if item.is_file() else item.rmdir()
        new_state = Path(self.tmp.name) / "new-state-id"
        result = self.run_cli("restore", path, "--state-dir", str(new_state),
                              "--shell-dir", str(self.shell), "--dir", str(self.backups))
        self.assertTrue(result["ok"], result)
        self.assertEqual(json.loads((new_state / "dock.json").read_text())["pinned"],
                         ["firefox", "zed"])
        self.assertEqual(json.loads((self.shell / "notes.json").read_text())["text"], "hello \u00e9")
        secrets = self.home / ".local/state/quickshell/vpn-secrets.json"
        self.assertEqual(secrets.stat().st_mode & 0o777, 0o600)
        sched = json.loads((self.home / ".config/Scheduler/data/state.json").read_text())
        self.assertGreater(sched["savedAt"], 1000)
        self.assertEqual(sched["state"]["projects"][0]["id"], "p")

    def test_restore_keeps_what_was_there_first(self):
        path = self.backup()["path"]
        self.write(self.state / "bar-layout.json", '{"fontSize":9}')
        result = self.run_cli("restore", path, "--state-dir", str(self.state),
                              "--shell-dir", str(self.shell), "--dir", str(self.backups))
        self.assertTrue(result["ok"], result)
        self.assertEqual(json.loads((self.state / "bar-layout.json").read_text())["fontSize"], 15)
        safety = json.loads(Path(result["safetyBackup"]).read_text())
        saved = {f["name"]: f["data"] for f in safety["files"]}
        self.assertIn('"fontSize":9', saved["bar-layout.json"])
        listing = self.run_cli("list", "--dir", str(self.backups))
        self.assertEqual(sum(1 for b in listing["backups"] if b["auto"]), 1)

    def test_rejects_files_that_are_not_backups(self):
        junk = Path(self.tmp.name) / "junk.json"
        self.write(junk, '{"hello": 1}')
        for target in (junk, Path(self.tmp.name) / "missing.json"):
            result = self.run_cli("restore", str(target), "--state-dir", str(self.state),
                                  "--shell-dir", str(self.shell))
            self.assertFalse(result["ok"])

    def test_ignores_unsafe_names_inside_a_backup(self):
        path = Path(self.backup()["path"])
        record = json.loads(path.read_text())
        record["files"].append({"group": "shell-state", "name": "../../evil.json",
                                "mode": 420, "size": 2, "encoding": "utf8", "data": "{}"})
        record["files"].append({"group": "scheduler", "name": "other.json",
                                "mode": 420, "size": 2, "encoding": "utf8", "data": "{}"})
        path.write_text(json.dumps(record))
        result = self.run_cli("restore", str(path), "--state-dir", str(self.state),
                              "--shell-dir", str(self.shell), "--dir", str(self.backups))
        self.assertTrue(result["ok"], result)
        self.assertEqual(result["restored"], 8)
        self.assertFalse((Path(self.tmp.name) / "evil.json").exists())


if __name__ == "__main__":
    unittest.main()
