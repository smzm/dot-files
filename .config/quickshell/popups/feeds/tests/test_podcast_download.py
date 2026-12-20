"""Tests for podcast-download.py with a local HTTP server and fake cache."""

import contextlib
import gzip
import importlib.util
import io
import json
import os
import tempfile
import threading
import unittest
from unittest import mock
from http.server import BaseHTTPRequestHandler, HTTPServer
from pathlib import Path


def load_module():
    path = Path(__file__).resolve().parents[1] / "scripts" / "podcast-download.py"
    spec = importlib.util.spec_from_file_location("podcast_download", path)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


dl = load_module()


class Base(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.root = Path(self.tmp.name)
        self.cache = self.root / "cache"
        self.downloads = self.root / "downloads"
        self._env = dict(os.environ)
        for key in list(os.environ):
            if key.startswith("QS_") or key in (
                "XDG_CACHE_HOME",
                "XDG_CONFIG_HOME",
            ):
                os.environ.pop(key, None)
        os.environ.update(
            {
                "XDG_CACHE_HOME": str(self.cache),
                "QS_DOWNLOAD_DIR": str(self.downloads),
            }
        )
        self.url = "https://audio.test/episode.mp3"

    def tearDown(self):
        os.environ.clear()
        os.environ.update(self._env)
        self.tmp.cleanup()

    def run_main(self, argv):
        output = io.StringIO()
        with contextlib.redirect_stdout(output):
            code = dl.main(argv)
        lines = [
            json.loads(line) for line in output.getvalue().splitlines() if line.strip()
        ]
        return code, lines

    def serve(self, routes):
        class Handler(BaseHTTPRequestHandler):
            def log_message(self, *args):
                pass

            def do_GET(self):
                route = routes.get(self.path)
                if route is None:
                    self.send_response(404)
                    self.send_header("Content-Length", "9")
                    self.end_headers()
                    self.wfile.write(b"not found")
                    return
                body, content_type = route
                self.send_response(200)
                self.send_header("Content-Type", content_type)
                self.send_header("Content-Length", str(len(body)))
                self.end_headers()
                self.wfile.write(body)

        server = HTTPServer(("127.0.0.1", 0), Handler)
        threading.Thread(target=server.serve_forever, daemon=True).start()
        self.addCleanup(server.server_close)
        self.addCleanup(server.shutdown)
        return "http://127.0.0.1:%d" % server.server_port

    def write_cache(self, url, segments, done=True, version=1):
        path = dl.cache_path(url)
        path.parent.mkdir(parents=True, exist_ok=True)
        lines = [
            json.dumps(
                {
                    "type": "meta",
                    "version": version,
                    "url": url,
                    "lang": "en",
                    "p": 1.0,
                }
            )
        ]
        for segment in segments:
            lines.append(json.dumps({"type": "segment", **segment}))
        if done:
            lines.append(json.dumps({"type": "done"}))
        path.write_text("\n".join(lines) + "\n", encoding="utf-8")
        return path


class AudioTests(Base):
    def test_downloads_audio_with_safe_name_and_extension(self):
        audio = b"ID3" + b"x" * 500000
        base = self.serve({"/show/Episode%20One.mp3": (audio, "audio/mpeg")})
        code, lines = self.run_main(
            [
                "audio",
                "--url", base + "/show/Episode%20One.mp3",
                "--title", "My / Episode: One?",
                "--type", "audio/mpeg",
            ]
        )
        self.assertEqual(code, 0, lines)
        saved = self.downloads / "My Episode One.mp3"
        self.assertEqual(saved.read_bytes(), audio)
        self.assertEqual(lines[-1]["type"], "done")
        self.assertEqual(lines[-1]["kind"], "audio")
        self.assertEqual(lines[-1]["path"], str(saved))
        self.assertTrue(any(line["type"] == "progress" for line in lines))
        self.assertFalse(
            any(p.name.endswith(".part") for p in self.downloads.iterdir())
        )

    def test_uses_content_type_when_url_has_no_extension(self):
        base = self.serve({"/audio": (b"m4a-data", "audio/mp4")})
        code, lines = self.run_main(
            ["audio", "--url", base + "/audio", "--title", "Episode"]
        )
        self.assertEqual(code, 0, lines)
        self.assertEqual((self.downloads / "Episode.m4a").read_bytes(), b"m4a-data")

    def test_second_download_gets_a_distinct_name(self):
        base = self.serve({"/audio.mp3": (b"one", "audio/mpeg")})
        for _ in range(2):
            code, lines = self.run_main(
                ["audio", "--url", base + "/audio.mp3", "--title", "Episode"]
            )
            self.assertEqual(code, 0, lines)
        self.assertTrue((self.downloads / "Episode.mp3").exists())
        self.assertTrue((self.downloads / "Episode (2).mp3").exists())

    def test_http_failure_is_reported_and_nothing_is_left_behind(self):
        base = self.serve({})
        code, lines = self.run_main(
            ["audio", "--url", base + "/missing.mp3", "--title", "Episode"]
        )
        self.assertEqual(code, 1)
        self.assertEqual(lines[-1]["type"], "error")
        self.assertIn("Could not download the podcast", lines[-1]["message"])
        self.assertIn("404", lines[-1]["message"])
        self.assertEqual(list(self.downloads.iterdir()), [])

    def test_explicit_directory_overrides_download_dir(self):
        base = self.serve({"/a.mp3": (b"audio", "audio/mpeg")})
        target = self.root / "elsewhere"
        code, lines = self.run_main(
            [
                "audio",
                "--url", base + "/a.mp3",
                "--title", "Episode",
                "--dir", str(target),
            ]
        )
        self.assertEqual(code, 0, lines)
        self.assertEqual((target / "Episode.mp3").read_bytes(), b"audio")
        self.assertFalse(self.downloads.exists())


class OfflineTranscriptTests(Base):
    def test_transcript_is_kept_with_the_offline_copy(self):
        url = "https://example.com/e.mp3"
        folder = Path(self.tmp_offline.name)
        with mock.patch.dict(os.environ, {"QS_PODCAST_DIR": str(folder)}):
            audio = folder / (dl.cache_path(url).stem + ".mp3")
            audio.write_bytes(b"x")
            self.write_cache(url, [{"start": 0, "text": "hello"}])
            self.run_main(["find", "--url", url])
            saved = folder / dl.cache_path(url).name
            self.assertTrue(saved.is_file())
            # Still readable after the cache is cleared.
            dl.cache_path(url).unlink()
            self.assertEqual(dl.read_cached_segments(url)[0]["text"], "hello")
            self.run_main(["remove", "--url", url])
            self.assertFalse(saved.exists())
            self.assertFalse(audio.exists())

    def setUp(self):
        super().setUp()
        self.tmp_offline = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp_offline.cleanup)


class TranscriptTests(Base):
    def test_saves_cached_transcript_as_text_with_timestamps(self):
        self.write_cache(
            self.url,
            [
                {"start": 0.0, "end": 2.0, "text": "Hello world", "words": []},
                {"start": 65.2, "end": 70.0, "text": "Second part", "words": []},
                {"start": 3661.0, "end": 3662.0, "text": "Late", "words": []},
            ],
        )
        code, lines = self.run_main(
            ["transcript", "--url", self.url, "--title", "Episode One"]
        )
        self.assertEqual(code, 0, lines)
        saved = self.downloads / "Episode One.txt"
        text = saved.read_text(encoding="utf-8")
        self.assertTrue(text.startswith("Episode One\n\n"))
        self.assertIn("[0:00] Hello world\n", text)
        self.assertIn("[1:05] Second part\n", text)
        self.assertIn("[1:01:01] Late\n", text)
        self.assertEqual(lines[-1]["type"], "done")
        self.assertEqual(lines[-1]["kind"], "transcript")
        self.assertEqual(lines[-1]["path"], str(saved))
        self.assertEqual(lines[-1]["segments"], 3)

    def test_refuses_when_transcript_is_still_being_written(self):
        self.write_cache(
            self.url,
            [{"start": 0.0, "end": 1.0, "text": "Partial", "words": []}],
            done=False,
        )
        code, lines = self.run_main(["transcript", "--url", self.url, "--title", "E"])
        self.assertEqual(code, 1)
        self.assertEqual(lines[-1]["type"], "error")
        self.assertIn("not ready", lines[-1]["message"])
        self.assertFalse(self.downloads.exists() and list(self.downloads.iterdir()))

    def test_missing_transcript_is_reported(self):
        code, lines = self.run_main(["transcript", "--url", self.url, "--title", "E"])
        self.assertEqual(code, 1)
        self.assertEqual(lines[-1]["type"], "error")
        self.assertIn("not been generated", lines[-1]["message"])

    def test_transcript_with_no_speech_is_reported(self):
        self.write_cache(self.url, [])
        code, lines = self.run_main(["transcript", "--url", self.url, "--title", "E"])
        self.assertEqual(code, 1)
        self.assertEqual(lines[-1]["type"], "error")
        self.assertIn("no transcript text", lines[-1]["message"])

    def test_damaged_cache_is_reported(self):
        path = self.write_cache(self.url, [])
        path.write_text('{"type":"meta","version":1,"url":"' + self.url + '"}\nnot json\n')
        code, lines = self.run_main(["transcript", "--url", self.url, "--title", "E"])
        self.assertEqual(code, 1)
        self.assertIn("damaged", lines[-1]["message"])


class FolderTests(Base):
    def test_reads_xdg_download_dir_from_user_dirs(self):
        os.environ.pop("QS_DOWNLOAD_DIR", None)
        config = self.root / "config"
        config.mkdir()
        downloads = self.root / "XDG Downloads"
        (config / "user-dirs.dirs").write_text(
            'XDG_DOWNLOAD_DIR="$HOME/../XDG Downloads"\n', encoding="utf-8"
        )
        os.environ["XDG_CONFIG_HOME"] = str(config)
        # Keep the parsed path under the temp root instead of the real home.
        old_home = Path.home
        try:
            Path.home = classmethod(lambda cls: self.root / "home")
            (self.root / "home").mkdir()
            (config / "user-dirs.dirs").write_text(
                'XDG_DOWNLOAD_DIR="$HOME/Downloads"\n', encoding="utf-8"
            )
            self.assertEqual(dl.download_dir(), self.root / "home" / "Downloads")
        finally:
            Path.home = old_home

    def test_falls_back_to_home_downloads(self):
        os.environ.pop("QS_DOWNLOAD_DIR", None)
        os.environ["XDG_CONFIG_HOME"] = str(self.root / "empty-config")
        old_home = Path.home
        try:
            Path.home = classmethod(lambda cls: self.root / "home")
            self.assertEqual(dl.download_dir(), self.root / "home" / "Downloads")
        finally:
            Path.home = old_home


if __name__ == "__main__":
    unittest.main()
