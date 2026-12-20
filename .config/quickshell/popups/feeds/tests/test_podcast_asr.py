"""Tests for podcast-asr.py with fake ffmpeg and tinyasr-cli stand-ins."""

import contextlib
import gzip
import importlib.util
import io
import json
import os
import stat
import sys
import tempfile
import threading
import unittest
from http.server import BaseHTTPRequestHandler, HTTPServer
from pathlib import Path


def load_module():
    path = Path(__file__).resolve().parents[1] / "scripts" / "podcast-asr.py"
    spec = importlib.util.spec_from_file_location("podcast_asr", path)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


asr = load_module()

FAKE_FFMPEG = r"""#!{python}
import json, os, sys

args = sys.argv[1:]
log = os.environ.get("FAKE_FFMPEG_LOG")
if log:
    with open(log, "a", encoding="utf-8") as fh:
        fh.write(json.dumps(args) + "\n")
if os.environ.get("FAKE_FFMPEG_FAIL"):
    sys.stderr.write("Invalid data found when processing input\n")
    sys.exit(1)
seconds = 30 if "-t" in args else int(os.environ.get("FAKE_FFMPEG_SECONDS", "2"))
if os.environ.get("FAKE_FFMPEG_EMPTY"):
    sys.exit(0)
data = b"\x00\x00\x80\x3f" * (16000 * seconds)
out = sys.stdout.buffer
for start in range(0, len(data), 32000):
    out.write(data[start:start + 32000])
    out.flush()
"""

FAKE_CLI = r"""#!{python}
import json, os, sys

args = sys.argv[1:]
command = args[0] if args else ""
options = {{}}
i = 1
while i < len(args):
    key = args[i][2:]
    options[key] = args[i + 1]
    i += 2
log = os.environ.get("FAKE_CLI_LOG")
if log:
    with open(log, "a", encoding="utf-8") as fh:
        fh.write(json.dumps({{"command": command, "args": args}}) + "\n")

if command == "detect":
    data = sys.stdin.buffer.read()
    if log:
        with open(log, "a", encoding="utf-8") as fh:
            fh.write(json.dumps({{"detect_bytes": len(data)}}) + "\n")
    if os.environ.get("FAKE_DETECT_FAIL"):
        print(json.dumps({{"ok": False, "error": "no speech detected"}}), flush=True)
        sys.exit(1)
    if os.environ.get("FAKE_DETECT_BAD"):
        print("not json", flush=True)
        sys.exit(1)
    print(json.dumps({{
        "ok": True,
        "lang": os.environ.get("FAKE_DETECT_LANG", "en"),
        "p": float(os.environ.get("FAKE_DETECT_P", "0.91")),
    }}), flush=True)
    sys.exit(0)

if command == "transcribe":
    if os.environ.get("FAKE_CLI_ERROR"):
        print(json.dumps({{"type": "error", "error": os.environ["FAKE_CLI_ERROR"]}}), flush=True)
        sys.exit(1)
    if os.environ.get("FAKE_CLI_STDERR"):
        sys.stderr.write("tinyasr failed badly\n")
        sys.stderr.flush()
        sys.exit(2)
    stdin = sys.stdin.buffer
    first = stdin.read(64000)
    if log:
        with open(log, "a", encoding="utf-8") as fh:
            fh.write(json.dumps({{"transcribe_first_read": len(first)}}) + "\n")
    print(json.dumps({{
        "type": "piece",
        "start": 0.0,
        "end": 1.0,
        "text": "Hello world",
        "words": [
            {{"text": "Hello", "start": 0.0, "end": 0.5}},
            {{"text": "world", "start": 0.5, "end": 1.0}},
        ],
    }}), flush=True)
    if os.environ.get("FAKE_CLI_PARTIAL_FAIL"):
        sys.stderr.write("decoder stopped\n")
        sys.exit(3)
    rest = stdin.read()
    if log:
        with open(log, "a", encoding="utf-8") as fh:
            fh.write(json.dumps({{"transcribe_rest_read": len(rest)}}) + "\n")
    print(json.dumps({{
        "type": "piece",
        "start": 1.0,
        "end": 2.0,
        "text": "Second part",
        "words": [{{"text": "Second", "start": 1.0, "end": 1.4}},
                  {{"text": "part", "start": 1.5, "end": 2.0}}],
    }}), flush=True)
    print(json.dumps({{"type": "done"}}), flush=True)
    sys.exit(0)
sys.exit(2)
"""


class Base(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.root = Path(self.tmp.name)
        self.cache = self.root / "cache"
        self.models = self.cache / "quickshell" / "tinyasr" / "models"
        self.models.mkdir(parents=True)
        for name in (
            "silero_vad.onnx",
            "tinylid.bin",
            "tinypar.tpar",
            "en-es-it-pt.tzf",
            "fr-de.tzf",
            "ja.tzf",
            "zh.tzf",
        ):
            (self.models / name).write_bytes(b"model " + name.encode())
        self.ffmpeg = self.make_script("fake-ffmpeg", FAKE_FFMPEG)
        self.cli = self.make_script("fake-tinyasr-cli", FAKE_CLI)
        self.ffmpeg_log = self.root / "ffmpeg.log"
        self.cli_log = self.root / "cli.log"
        self._env = dict(os.environ)
        env = {
            "XDG_CACHE_HOME": str(self.cache),
            "QS_FFMPEG": str(self.ffmpeg),
            "QS_TINYASR_BIN": str(self.cli),
            "QS_TINYASR_MODELS": str(self.models),
            "QS_TINYASR_THREADS": "",
            "FAKE_FFMPEG_LOG": str(self.ffmpeg_log),
            "FAKE_CLI_LOG": str(self.cli_log),
        }
        for key in list(os.environ):
            if key.startswith(("FAKE_", "QS_")) or key == "XDG_CACHE_HOME":
                os.environ.pop(key, None)
        os.environ.update(env)
        self.url = "https://audio.test/episode.mp3"

    def tearDown(self):
        os.environ.clear()
        os.environ.update(self._env)
        self.tmp.cleanup()

    def make_script(self, name, template):
        path = self.root / name
        path.write_text(template.format(python=sys.executable))
        path.chmod(path.stat().st_mode | stat.S_IXUSR)
        return path

    def run_main(self, argv):
        output = io.StringIO()
        with contextlib.redirect_stdout(output):
            code = asr.main(argv)
        lines = [
            json.loads(line) for line in output.getvalue().splitlines() if line.strip()
        ]
        return code, lines

    def cli_events(self):
        if not self.cli_log.exists():
            return []
        return [json.loads(line) for line in self.cli_log.read_text().splitlines()]

    def ffmpeg_calls(self):
        if not self.ffmpeg_log.exists():
            return []
        return [json.loads(line) for line in self.ffmpeg_log.read_text().splitlines()]

    def reset_logs(self):
        for path in (self.cli_log, self.ffmpeg_log):
            if path.exists():
                path.unlink()


class TranscriptionTests(Base):
    def test_streams_segments_with_auto_detected_language(self):
        code, lines = self.run_main(["--title", "Episode Title", self.url])
        self.assertEqual(code, 0, lines)
        self.assertIn({"type": "lang", "lang": "en", "p": 0.91}, lines)
        segments = [line for line in lines if line["type"] == "segment"]
        self.assertEqual([s["text"] for s in segments], ["Hello world", "Second part"])
        self.assertEqual(segments[0]["start"], 0.0)
        self.assertEqual(segments[0]["end"], 1.0)
        self.assertEqual(segments[0]["words"][0]["text"], "Hello")
        self.assertEqual(lines[-1], {"type": "done", "cached": False})
        self.assertTrue(any(line["type"] == "status" for line in lines))

        calls = self.ffmpeg_calls()
        self.assertEqual(len(calls), 2)
        self.assertIn("-t", calls[0])
        self.assertIn(self.url, calls[0])
        self.assertNotIn("-t", calls[1])
        self.assertIn("pipe:1", calls[1])
        for call in calls:
            self.assertIn("f32le", call)
            self.assertIn("16000", call)

        events = self.cli_events()
        detect = next(e for e in events if e.get("command") == "detect")
        self.assertIn("--lid", detect["args"])
        self.assertIn("--vad", detect["args"])
        detect_read = next(e for e in events if "detect_bytes" in e)
        self.assertEqual(detect_read["detect_bytes"], 30 * 16000 * 4)
        transcribe = next(e for e in events if e.get("command") == "transcribe")
        self.assertIn("--lang", transcribe["args"])
        self.assertEqual(
            transcribe["args"][transcribe["args"].index("--lang") + 1], "en"
        )
        self.assertTrue(
            transcribe["args"][transcribe["args"].index("--model") + 1].endswith(
                "en-es-it-pt.tzf"
            )
        )
        self.assertIn("--para", transcribe["args"])
        self.assertEqual(
            transcribe["args"][transcribe["args"].index("--context") + 1],
            "Episode Title",
        )
        reads = [e for e in events if "transcribe_first_read" in e]
        self.assertEqual(reads[0]["transcribe_first_read"], 64000)

        cache_file = asr.cache_path(self.url)
        self.assertTrue(cache_file.is_file())
        cached = [json.loads(line) for line in cache_file.read_text().splitlines()]
        self.assertEqual(cached[0]["type"], "meta")
        self.assertEqual(cached[0]["version"], 1)
        self.assertEqual(cached[0]["lang"], "en")
        self.assertEqual(cached[0]["p"], 0.91)
        self.assertEqual(cached[0]["url"], self.url)
        self.assertEqual(cached[-1], {"type": "done"})
        self.assertEqual(
            [line["text"] for line in cached if line.get("type") == "segment"],
            ["Hello world", "Second part"],
        )
        # No temporary files are left behind.
        self.assertEqual(list(cache_file.parent.glob("*.tmp")), [])
        self.assertEqual(list(cache_file.parent.glob("*.part")), [])

    def test_reopening_uses_the_cached_transcript_without_ffmpeg_or_cli(self):
        code, first = self.run_main([self.url])
        self.assertEqual(code, 0, first)
        self.reset_logs()
        code, lines = self.run_main([self.url])
        self.assertEqual(code, 0, lines)
        self.assertEqual(lines[0]["type"], "status")
        self.assertEqual(lines[0]["stage"], "cache")
        self.assertEqual(
            next(line for line in lines if line["type"] == "lang"),
            {"type": "lang", "lang": "en", "p": 0.91},
        )
        segments = [line for line in lines if line["type"] == "segment"]
        self.assertEqual([s["text"] for s in segments], ["Hello world", "Second part"])
        self.assertEqual(segments[0]["words"][1]["text"], "world")
        self.assertEqual(lines[-1], {"type": "done", "cached": True})
        self.assertEqual(self.ffmpeg_calls(), [])
        self.assertEqual(self.cli_events(), [])

    def test_manual_language_skips_detection_and_uses_its_pack(self):
        code, lines = self.run_main(["--lang", "ja", self.url])
        self.assertEqual(code, 0, lines)
        self.assertEqual(
            next(line for line in lines if line["type"] == "lang"),
            {"type": "lang", "lang": "ja", "p": 1.0},
        )
        calls = self.ffmpeg_calls()
        self.assertEqual(len(calls), 1)
        self.assertNotIn("-t", calls[0])
        events = self.cli_events()
        self.assertFalse(any(e.get("command") == "detect" for e in events))
        transcribe = next(e for e in events if e.get("command") == "transcribe")
        self.assertTrue(
            transcribe["args"][transcribe["args"].index("--model") + 1].endswith(
                "ja.tzf"
            )
        )

    def test_detected_language_selects_the_matching_pack(self):
        os.environ["FAKE_DETECT_LANG"] = "fr"
        code, lines = self.run_main([self.url])
        self.assertEqual(code, 0, lines)
        transcribe = next(
            e for e in self.cli_events() if e.get("command") == "transcribe"
        )
        self.assertTrue(
            transcribe["args"][transcribe["args"].index("--model") + 1].endswith(
                "fr-de.tzf"
            )
        )
        os.environ["FAKE_DETECT_LANG"] = "zh-CN"
        os.environ.pop("FAKE_FFMPEG_LOG", None)
        os.environ.pop("FAKE_CLI_LOG", None)
        # Different URL so it is not served from the cache.
        code, lines = self.run_main(["https://audio.test/other.mp3"])
        self.assertEqual(code, 0, lines)
        self.assertEqual(
            next(line for line in lines if line["type"] == "lang")["lang"], "zh-CN"
        )

    def test_pack_mapping_covers_aliases_and_multilingual_packs(self):
        self.assertEqual(asr.pack_for_lang("en"), "en-es-it-pt")
        self.assertEqual(asr.pack_for_lang("en-US"), "en-es-it-pt")
        self.assertEqual(asr.pack_for_lang("fr"), "fr-de")
        self.assertEqual(asr.pack_for_lang("de"), "fr-de")
        self.assertEqual(asr.pack_for_lang("fa"), "fa")
        self.assertEqual(asr.pack_for_lang("ru"), "en-ru-uk")
        self.assertEqual(asr.pack_for_lang("uk"), "en-ru-uk")
        self.assertEqual(asr.pack_for_lang("ku-Sorani"), "ku")
        self.assertEqual(asr.pack_for_lang("zh-CN"), "zh")
        self.assertEqual(asr.pack_for_lang("yue"), "yue")
        self.assertEqual(asr.pack_for_lang("pt-BR"), "en-es-it-pt")
        self.assertEqual(asr.pack_for_lang("nb"), "nl-sv-no-da-is-af")
        self.assertIsNone(asr.pack_for_lang("xx"))

    def test_corrupt_cache_is_ignored_and_replaced(self):
        cache_file = asr.cache_path(self.url)
        cache_file.parent.mkdir(parents=True)
        cache_file.write_text(
            '{"type":"meta","version":1,"url":"'
            + self.url
            + '","lang":"en"}\n{"type":"segment","text":"Broken"}\n'
        )
        code, lines = self.run_main([self.url])
        self.assertEqual(code, 0, lines)
        self.assertEqual(lines[-1], {"type": "done", "cached": False})
        self.assertEqual(len([l for l in lines if l["type"] == "segment"]), 2)
        self.assertEqual(len(self.ffmpeg_calls()), 2)


class DownloadTests(Base):
    def serve_models(self, files):
        class Handler(BaseHTTPRequestHandler):
            def log_message(self, *args):
                pass

            def do_GET(self):
                name = self.path.lstrip("/")
                if name.endswith(".gz"):
                    name = name[:-3]
                payload = files.get(name)
                if payload is None:
                    self.send_response(404)
                    self.end_headers()
                    return
                body = gzip.compress(payload)
                self.send_response(200)
                self.send_header("Content-Length", str(len(body)))
                self.end_headers()
                self.wfile.write(body)

        server = HTTPServer(("127.0.0.1", 0), Handler)
        threading.Thread(target=server.serve_forever, daemon=True).start()
        self.addCleanup(server.server_close)
        self.addCleanup(server.shutdown)
        return "http://127.0.0.1:%d" % server.server_port

    def test_missing_models_are_downloaded_and_decompressed(self):
        for old in self.models.iterdir():
            old.unlink()
        payloads = {
            "silero_vad.onnx": b"VAD-BYTES",
            "tinylid.bin": b"LID-BYTES",
            "tinypar.tpar": b"PARA-BYTES",
            "en-es-it-pt.tzf": b"TZF-BYTES",
        }
        os.environ["QS_TINYASR_MODEL_BASE"] = self.serve_models(payloads)
        code, lines = self.run_main([self.url])
        self.assertEqual(code, 0, lines)
        for name, expected in payloads.items():
            self.assertEqual((self.models / name).read_bytes(), expected)
        self.assertTrue(
            any(l.get("stage") == "model" for l in lines if l["type"] == "status")
        )

    def test_model_download_failure_is_reported(self):
        for old in self.models.iterdir():
            old.unlink()
        os.environ["QS_TINYASR_MODEL_BASE"] = self.serve_models({})
        code, lines = self.run_main([self.url])
        self.assertEqual(code, 1)
        self.assertEqual(lines[-1]["type"], "error")
        self.assertIn("Could not download", lines[-1]["message"])


class ErrorTests(Base):
    def test_ffmpeg_failure_on_detection_is_reported(self):
        os.environ["FAKE_FFMPEG_FAIL"] = "1"
        code, lines = self.run_main([self.url])
        self.assertEqual(code, 1)
        self.assertEqual(lines[-1]["type"], "error")
        self.assertIn("ffmpeg could not read", lines[-1]["message"])
        self.assertFalse(asr.cache_path(self.url).exists())

    def test_detection_failure_is_reported(self):
        os.environ["FAKE_DETECT_FAIL"] = "1"
        code, lines = self.run_main([self.url])
        self.assertEqual(code, 1)
        self.assertEqual(lines[-1]["type"], "error")
        self.assertIn("no speech detected", lines[-1]["message"])
        self.assertFalse(
            any(e.get("command") == "transcribe" for e in self.cli_events())
        )
        self.assertFalse(asr.cache_path(self.url).exists())

    def test_unparseable_detection_output_is_reported(self):
        os.environ["FAKE_DETECT_BAD"] = "1"
        code, lines = self.run_main([self.url])
        self.assertEqual(code, 1)
        self.assertEqual(lines[-1]["type"], "error")
        self.assertIn("language detection failed", lines[-1]["message"])

    def test_unsupported_detected_language_is_reported(self):
        os.environ["FAKE_DETECT_LANG"] = "xx"
        code, lines = self.run_main([self.url])
        self.assertEqual(code, 1)
        self.assertEqual(lines[-1]["type"], "error")
        self.assertIn("no voice model", lines[-1]["message"])
        self.assertFalse(
            any(e.get("command") == "transcribe" for e in self.cli_events())
        )

    def test_cli_error_stops_and_leaves_no_cache(self):
        os.environ["FAKE_CLI_ERROR"] = "model file is broken"
        code, lines = self.run_main([self.url])
        self.assertEqual(code, 1)
        self.assertEqual(lines[-1]["type"], "error")
        self.assertIn("model file is broken", lines[-1]["message"])
        self.assertFalse(asr.cache_path(self.url).exists())
        cache_dir = asr.cache_path(self.url).parent
        self.assertEqual(list(cache_dir.glob("*.tmp")), [])

    def test_cli_failure_after_a_segment_does_not_cache_partial_transcript(self):
        os.environ["FAKE_CLI_PARTIAL_FAIL"] = "1"
        code, lines = self.run_main([self.url])
        self.assertEqual(code, 1)
        segments = [l for l in lines if l["type"] == "segment"]
        self.assertEqual([s["text"] for s in segments], ["Hello world"])
        self.assertEqual(lines[-1]["type"], "error")
        self.assertIn("Transcription failed", lines[-1]["message"])
        self.assertFalse(asr.cache_path(self.url).exists())
        cache_dir = asr.cache_path(self.url).parent
        self.assertEqual(list(cache_dir.glob("*.tmp")), [])
        self.assertEqual(list(cache_dir.glob("*.part")), [])

    def test_ffmpeg_failure_during_transcription_is_reported(self):
        # Patch the fake ffmpeg to fail only on the full (no -t) pass.
        failing = self.make_script(
            "failing-ffmpeg",
            FAKE_FFMPEG.replace(
                'if os.environ.get("FAKE_FFMPEG_FAIL"):',
                'if os.environ.get("FAKE_FFMPEG_FAIL") or "-t" not in args:',
            ),
        )
        os.environ["QS_FFMPEG"] = str(failing)
        os.environ["FAKE_FFMPEG_FAIL"] = "1"
        code, lines = self.run_main(["--lang", "ja", self.url])
        self.assertEqual(code, 1)
        self.assertEqual(lines[-1]["type"], "error")
        self.assertIn("ffmpeg could not read", lines[-1]["message"])
        self.assertFalse(asr.cache_path(self.url).exists())

    def test_missing_ffmpeg_and_missing_cli_are_reported(self):
        os.environ["QS_FFMPEG"] = str(self.root / "no-ffmpeg")
        code, lines = self.run_main([self.url])
        self.assertEqual(code, 1)
        self.assertIn("ffmpeg", lines[-1]["message"])
        os.environ.pop("QS_FFMPEG", None)
        os.environ["QS_FFMPEG"] = str(self.ffmpeg)
        os.environ["QS_TINYASR_BIN"] = str(self.root / "no-cli")
        code, lines = self.run_main([self.url])
        self.assertEqual(code, 1)
        self.assertIn("TinyASR CLI not found", lines[-1]["message"])

    def test_missing_audio_url_is_a_usage_error(self):
        output = io.StringIO()
        error = io.StringIO()
        with contextlib.redirect_stdout(output), contextlib.redirect_stderr(error):
            try:
                asr.main([])
            except SystemExit as stop:
                self.assertEqual(stop.code, 2)
            else:
                self.fail("expected argparse to reject a missing url")


if __name__ == "__main__":
    unittest.main()
