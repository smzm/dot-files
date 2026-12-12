#!/usr/bin/env python3
"""The cleanup command must remove only the Quickshell cache, never user data."""

import os
import subprocess
import tempfile
import unittest
from pathlib import Path

SCRIPT = Path(__file__).resolve().parents[1] / "scripts" / "clear-cache.sh"


class CacheCleanupTest(unittest.TestCase):
    def test_yes_removes_only_the_quickshell_cache_root(self):
        with tempfile.TemporaryDirectory(prefix="qs-cache-clean-") as temp:
            home = Path(temp) / "home"
            cache_home = home / ".cache"
            cache = cache_home / "quickshell"
            state = home / ".local/state/quickshell"
            config = home / ".config/Scheduler/data"
            shell_local = home / "quickshell-config"
            password_store = home / ".password-store"
            downloads = home / "Downloads"
            backups = home / "Documents/Quickshell-Backups"
            for path in (cache / "pass-icons", cache / "tmp", state, config,
                         shell_local, password_store, downloads, backups):
                path.mkdir(parents=True, exist_ok=True)
            (cache / "pass-icons/icon.png").write_bytes(b"favicon")
            (cache / "tmp/scratch.tmp").write_text("temporary")
            (state / "vpn.json").write_text('{"profiles": []}')
            (config / "state.json").write_text('{"state": {}}')
            (shell_local / "notes.json").write_text('{"notes": []}')
            (shell_local / "cities.json").write_text('{"cities": []}')
            (password_store / "example.gpg").write_bytes(b"encrypted")
            (downloads / "track.mp3").write_bytes(b"audio")
            (backups / "backup.zip").write_bytes(b"backup")

            result = subprocess.run(
                [str(SCRIPT), "--yes"],
                env=dict(os.environ, HOME=str(home), XDG_CACHE_HOME=str(cache_home)),
                capture_output=True,
                text=True,
                check=False,
            )
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertFalse(cache.exists())
            self.assertTrue((state / "vpn.json").is_file())
            self.assertTrue((config / "state.json").is_file())
            self.assertTrue((shell_local / "notes.json").is_file())
            self.assertTrue((shell_local / "cities.json").is_file())
            self.assertTrue((password_store / "example.gpg").is_file())
            self.assertTrue((downloads / "track.mp3").is_file())
            self.assertTrue((backups / "backup.zip").is_file())

    def test_cancel_keeps_cache(self):
        with tempfile.TemporaryDirectory(prefix="qs-cache-cancel-") as temp:
            home = Path(temp) / "home"
            cache = home / ".cache/quickshell"
            cache.mkdir(parents=True)
            sentinel = cache / "keep.txt"
            sentinel.write_text("keep")
            result = subprocess.run(
                [str(SCRIPT)],
                input="n\n",
                env=dict(os.environ, HOME=str(home)),
                capture_output=True,
                text=True,
                check=False,
            )
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertTrue(sentinel.is_file())

    def test_refuses_symlink_target(self):
        with tempfile.TemporaryDirectory(prefix="qs-cache-link-") as temp:
            home = Path(temp) / "home"
            cache_home = home / ".cache"
            cache_home.mkdir(parents=True)
            outside = Path(temp) / "keep"
            outside.mkdir()
            (outside / "important.txt").write_text("keep")
            (cache_home / "quickshell").symlink_to(outside, target_is_directory=True)
            result = subprocess.run(
                [str(SCRIPT), "--yes"],
                env=dict(os.environ, HOME=str(home)),
                capture_output=True,
                text=True,
                check=False,
            )
            self.assertNotEqual(result.returncode, 0)
            self.assertTrue((outside / "important.txt").is_file())


if __name__ == "__main__":
    unittest.main()
