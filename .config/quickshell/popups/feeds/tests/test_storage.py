"""Tests for the chosen save folders, run through podcast-download.py."""

import json
import os
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

SCRIPTS = Path(__file__).resolve().parents[1] / "scripts"
NAME = "0" * 32


class SaveFolderTests(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name).resolve()
        self.env = {k: v for k, v in os.environ.items()
                    if not k.startswith(("QS_", "XDG_", "PYTHON"))}
        self.env["HOME"] = str(self.root)

    def run_script(self, *args):
        done = subprocess.run(
            [sys.executable, str(SCRIPTS / "podcast-download.py"), *args],
            env=self.env, capture_output=True, text=True, timeout=30)
        return json.loads(done.stdout.splitlines()[-1])

    def test_defaults_then_chosen_folders_move_own_files_only(self):
        self.assertEqual(self.run_script("folders")["podcasts"], "")
        old = self.root / ".local/share/quickshell/podcasts"
        old.mkdir(parents=True)
        (old / (NAME + ".mp3")).write_bytes(b"audio")
        (old / "mine.mp3").write_bytes(b"keep")
        chosen = self.root / "My Podcasts"
        answer = self.run_script("set-folder", "--what", "podcasts", "--path=" + str(chosen))
        self.assertEqual(answer["podcasts"], str(chosen))
        self.assertEqual((chosen / ".offline" / (NAME + ".mp3")).read_bytes(), b"audio")
        self.assertFalse((old / (NAME + ".mp3")).exists())
        self.assertTrue((old / "mine.mp3").exists())
        self.run_script("set-folder", "--what", "podcasts", "--path=")
        self.assertTrue((old / (NAME + ".mp3")).exists())

    def test_transcript_text_and_data_use_the_chosen_folder(self):
        import hashlib
        url = "https://example.test/a.mp3"
        chosen = self.root / "Transcripts"
        self.run_script("set-folder", "--what", "transcripts", "--path=~/Transcripts")
        data = chosen / ".transcripts"
        data.mkdir()
        (data / (hashlib.sha256(url.encode()).hexdigest()[:32] + ".jsonl")).write_text("\n".join(
            json.dumps(x) for x in [
                {"type": "meta", "version": 1, "url": url, "lang": "en"},
                {"type": "segment", "start": 0, "text": "hello"},
                {"type": "done"}]))
        answer = self.run_script("transcript", "--url", url, "--title", "Ep")
        self.assertEqual(answer["path"], str(chosen / "Ep.txt"))

    def test_refuses_the_source_folder_and_relative_paths(self):
        for path in (str(SCRIPTS), "somewhere"):
            answer = self.run_script("set-folder", "--what", "podcasts", "--path=" + path)
            self.assertEqual(answer["type"], "error", path)

    def test_browse(self):
        (self.root / "b").mkdir()
        (self.root / ".hidden").mkdir()
        self.assertEqual(self.run_script("browse", "--path=~")["folders"], ["b"])
        self.assertFalse(self.run_script("browse", "--path=~/nope")["exists"])


if __name__ == "__main__":
    unittest.main()
