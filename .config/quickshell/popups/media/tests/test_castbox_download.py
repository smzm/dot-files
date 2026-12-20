#!/usr/bin/env python3
"""Tests for resolve.py and download.sh against a local mock of Castbox.

The mock API accepts only the Castbox web client's daily-signed queries and
refuses requests without its JSON headers. The mock media server can insist
on a Referer, so the plain-then-site header fallback is exercised too. It
needs no network.

    python3 popups/media/tests/test_castbox_download.py

Needs yt-dlp, ffmpeg and python-mutagen for the end-to-end cases (skipped
when missing).
"""

import datetime
import hashlib
import json
import os
import re
import shutil
import subprocess
import tempfile
import threading
import unittest
import urllib.parse
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

HERE = Path(__file__).resolve().parent
SCRIPTS = HERE.parent / "scripts"
RESOLVE = SCRIPTS / "resolve.py"
DOWNLOAD = SCRIPTS / "download.sh"

CID = "6314682"
EID = "1040667817"
TITLE = "Think Baseball Is Boring"
AUTHOR = "The New York Times"
ALBUM = "The Daily"
SLUG = "think-baseball-is-boring"
SITE = "https://castbox.fm/"
EPISODE_URL = f"https://castbox.fm/episode/{SLUG}-id{CID}-id{EID}?country=us"
HAVE_TOOLS = all(shutil.which(t) for t in ("yt-dlp", "ffmpeg", "ffprobe"))
try:
    import mutagen  # noqa: F401
except ImportError:
    HAVE_TOOLS = False

PERMUTE = (
    24,
    13,
    4,
    19,
    6,
    0,
    8,
    21,
    25,
    7,
    28,
    1,
    15,
    31,
    10,
    9,
    17,
    18,
    22,
    11,
    27,
    23,
    2,
    26,
    12,
    5,
    29,
    14,
    20,
    30,
    16,
    3,
)


def valid_signature(query: str) -> bool:
    pairs = urllib.parse.parse_qsl(query, keep_blank_values=True)
    params = dict(pairs)
    day, n = params.get("m"), params.get("n")
    if not day or not n or params.get("web") != "1" or params.get("r") != "1":
        return False
    try:
        stamp = datetime.datetime.strptime(day, "%Y%m%d").date()
    except ValueError:
        return False
    if stamp != datetime.datetime.now(datetime.timezone.utc).date():
        return False
    values = {k: v for k, v in params.items() if k not in ("m", "n")}
    canonical = "&".join(f"{k}={values[k]}" for k in sorted(values))
    digest = hashlib.md5((canonical + "evst" + day).encode()).hexdigest()
    return n == "".join(digest[i] for i in PERMUTE)


class Mock(ThreadingHTTPServer):
    """API + CDN. `hits` records request paths, `media_log` who asked for media."""

    def __init__(self, media: dict[str, bytes]):
        super().__init__(("127.0.0.1", 0), Handler)
        self.media = media
        self.reset()

    def reset(self):
        self.hits: list[str] = []
        self.media_log: list[tuple[str, str, str]] = []  # path, referer, user agent
        self.api_mode = "ok"  # ok | forbidden | down | error
        self.media_mode = "open"  # open | referer | forbidden
        self.private = False
        self.no_links = False
        self.url_path = "/media/episode.m4a"
        self.duration_ms = 3000
        self.search_episodes = [
            {
                "eid": int(EID),
                "cid": int(CID),
                "title": TITLE,
                "author": AUTHOR,
            }
        ]

    @property
    def base(self) -> str:
        return f"http://127.0.0.1:{self.server_address[1]}"

    def episode(self, base: str) -> dict:
        url = base + self.url_path if self.url_path and not self.no_links else ""
        return {
            "eid": int(EID),
            "cid": int(CID),
            "title": TITLE,
            "author": AUTHOR,
            "description": "A test episode.",
            "duration": self.duration_ms,
            "url": url,
            "urls": [url] if url else [],
            "cover_url": f"{base}/cover.jpg",
            "big_cover_url": f"{base}/cover.jpg",
            "small_cover_url": f"{base}/cover.jpg",
            "private": self.private,
            "video": 0,
            "channel": {"cid": int(CID), "title": ALBUM, "author": AUTHOR},
        }


class Handler(BaseHTTPRequestHandler):
    def log_message(self, *a):
        pass

    def send(self, code, body=b"", ctype="application/json", extra=None):
        self.send_response(code)
        self.send_header("Content-Type", ctype)
        self.send_header("Content-Length", str(len(body)))
        self.send_header("Accept-Ranges", "bytes")
        for k, v in (extra or {}).items():
            self.send_header(k, v)
        self.end_headers()
        if self.command != "HEAD":
            self.wfile.write(body)

    def json(self, obj, code=200):
        self.send(code, json.dumps(obj).encode())

    def api_allowed(self) -> bool:
        if self.headers.get("X-Web") != "true":
            return False
        return "application/json" in self.headers.get("Accept", "")

    def media_allowed(self) -> bool:
        srv: Mock = self.server  # type: ignore[assignment]
        if srv.media_mode == "referer":
            return self.headers.get("Referer") == SITE
        return srv.media_mode != "forbidden"

    def do_GET(self):
        srv: Mock = self.server  # type: ignore[assignment]
        path, _, query = self.path.partition("?")
        srv.hits.append(self.path)
        base = srv.base

        if path.startswith("/data/"):
            if srv.api_mode == "down":
                return self.json({}, 500)
            if srv.api_mode == "forbidden" or not self.api_allowed():
                return self.send(403, b"<html>403 Forbidden</html>", "text/html")
            if not valid_signature(query):
                return self.send(403, b"bad signature", "text/plain")
            if srv.api_mode == "error":
                return self.json({"code": 1234, "msg": "something went wrong"})
            params = dict(urllib.parse.parse_qsl(query, keep_blank_values=True))

            if path == "/data/episode/v4":
                if params.get("eid") != EID:
                    return self.json({"code": 1, "msg": "episode not found"})
                return self.json({"code": 0, "msg": "OK", "data": srv.episode(base)})

            if path == "/data/search_episode":
                keyword = params.get("keyword", "").casefold()
                found = []
                for ep in srv.search_episodes:
                    if keyword and keyword in (ep.get("title") or "").casefold():
                        found.append({**ep, "private": False})
                return self.json({"code": 0, "msg": "OK", "data": found})

            return self.json({"code": 404, "msg": "not found"})

        if path.startswith("/media/") or path == "/cover.jpg":
            if path != "/cover.jpg":
                srv.media_log.append(
                    (
                        path,
                        self.headers.get("Referer", ""),
                        self.headers.get("User-Agent", ""),
                    )
                )
                if not self.media_allowed():
                    return self.send(403, b"forbidden", "text/plain")
            body = srv.media.get(path)
            if body is None:
                return self.send(404, b"", "text/plain")
            ext = path.rsplit(".", 1)[1]
            ctype = {"m4a": "audio/mp4", "mp3": "audio/mpeg", "jpg": "image/jpeg"}[ext]
            m = re.match(r"bytes=(\d+)-(\d*)", self.headers.get("Range", ""))
            if m:
                a = int(m.group(1))
                b = min(int(m.group(2)) if m.group(2) else len(body) - 1, len(body) - 1)
                return self.send(
                    206,
                    body[a : b + 1],
                    ctype,
                    {"Content-Range": f"bytes {a}-{b}/{len(body)}"},
                )
            return self.send(200, body, ctype)

        self.send(404, b"<html>nope</html>", "text/html")


def make_media(dirpath: Path) -> dict[str, bytes]:
    audio = dirpath / "episode.m4a"
    subprocess.run(
        [
            "ffmpeg",
            "-v",
            "error",
            "-y",
            "-f",
            "lavfi",
            "-i",
            "sine=frequency=440:duration=3",
            "-c:a",
            "aac",
            str(audio),
        ],
        check=True,
    )
    cover = dirpath / "cover.jpg"
    subprocess.run(
        [
            "ffmpeg",
            "-v",
            "error",
            "-y",
            "-f",
            "lavfi",
            "-i",
            "color=c=red:s=64x64",
            "-frames:v",
            "1",
            str(cover),
        ],
        check=True,
    )
    return {"/media/episode.m4a": audio.read_bytes(), "/cover.jpg": cover.read_bytes()}


def clean_env(**extra):
    env = {k: v for k, v in os.environ.items() if "proxy" not in k.lower()}
    env.update(extra)
    return env


class Base(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.tmp = Path(tempfile.mkdtemp(prefix="qs-cb-test-"))
        cls.srv = Mock(make_media(cls.tmp) if shutil.which("ffmpeg") else {})
        threading.Thread(target=cls.srv.serve_forever, daemon=True).start()
        cls.env = clean_env(QS_CB_API=cls.srv.base)

    @classmethod
    def tearDownClass(cls):
        cls.srv.shutdown()
        shutil.rmtree(cls.tmp, ignore_errors=True)

    def setUp(self):
        self.srv.reset()

    def resolve(self, *args, env=None):
        out = self.tmp / "cb-attempts"
        shutil.rmtree(out, ignore_errors=True)
        r = subprocess.run(
            ["python3", "-I", str(RESOLVE), "--out-dir", str(out), *args],
            capture_output=True,
            text=True,
            env=env or self.env,
            timeout=60,
        )
        files = sorted(out.glob("attempt-*.json")) if out.exists() else []
        return r, [json.loads(f.read_text()) for f in files]


def profile(attempt):
    """(link name, header profile) of an attempt, from its format id."""
    return tuple(attempt["formats"][0]["format_id"].split("-", 1))


class ResolverTests(Base):
    def test_episode_page_resolves_directly(self):
        r, att = self.resolve("--url", EPISODE_URL)
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertEqual(
            [profile(a) for a in att], [("castbox", "plain"), ("castbox", "site")]
        )
        first = att[0]
        self.assertEqual(
            (
                first["id"],
                first["title"],
                first["artist"],
                first["album"],
                first["duration"],
            ),
            (EID, TITLE, AUTHOR, ALBUM, 3.0),
        )
        self.assertEqual(
            (first["extractor"], first["extractor_key"]), ("Castbox", "Castbox")
        )
        self.assertEqual(first["thumbnail"], self.srv.base + "/cover.jpg")
        fmt = first["formats"][0]
        self.assertEqual(
            (fmt["url"], fmt["ext"], fmt["protocol"], fmt["vcodec"]),
            (self.srv.base + "/media/episode.m4a", "m4a", "https", "none"),
        )
        self.assertNotIn("http_headers", fmt)  # exactly like yt-dlp <url>
        self.assertEqual(att[1]["formats"][0]["http_headers"]["Referer"], SITE)
        self.assertIn("QSPHASE|Getting the direct download link from Castbox", r.stdout)
        self.assertTrue(
            any("/data/episode/v4" in h and f"eid={EID}" in h for h in self.srv.hits)
        )

    def test_short_old_embed_and_query_episode_forms(self):
        urls = [
            f"https://castbox.fm/episode/id{CID}-id{EID}",
            f"https://castbox.fm/ch/{CID}/ep/{EID}",
            f"https://castbox.fm/app/castbox/player/id{CID}/id{EID}?v=2",
            f"https://castbox.fm/?eid={EID}",
        ]
        for url in urls:
            with self.subTest(url=url):
                r, att = self.resolve("--url", url)
                self.assertEqual(r.returncode, 0, r.stderr)
                self.assertEqual(att[0]["id"], EID)
                self.assertEqual(
                    att[0]["webpage_url"], f"https://castbox.fm/episode/id{CID}-id{EID}"
                )

    def test_home_page_search_drops_an_artist_prefix(self):
        r, att = self.resolve("--site", SITE, "--query", f"{AUTHOR} {TITLE}")
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertEqual(att[0]["id"], EID)
        self.assertIn("QSPHASE|Looking up the episode on Castbox", r.stdout)
        searches = [h for h in self.srv.hits if h.startswith("/data/search_episode")]
        self.assertTrue(any("Think+Baseball+Is+Boring" in h for h in searches))
        self.assertTrue(any("The+New+York+Times" in h for h in searches))

    def test_search_result_without_an_author_still_matches_the_title_suffix(self):
        del self.srv.search_episodes[0]["author"]
        r, att = self.resolve("--site", SITE, "--query", f"{AUTHOR} {TITLE}")
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertEqual(att[0]["id"], EID)

    def test_channel_page_search_stays_on_that_channel(self):
        self.srv.search_episodes.append(
            {
                "eid": 999999,
                "cid": 999,
                "title": TITLE,
                "author": AUTHOR,
            }
        )
        r, att = self.resolve(
            "--url",
            f"https://castbox.fm/channel/id{CID}",
            "--query",
            f"{AUTHOR} {TITLE}",
        )
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertEqual(att[0]["id"], EID)

    def test_unrelated_query_is_refused_not_guessed(self):
        r, att = self.resolve("--site", SITE, "--query", "Completely Different Episode")
        self.assertEqual(r.returncode, 1)
        self.assertEqual(att, [])
        self.assertIn("no exact match", r.stderr)

    def test_private_episode_is_reported(self):
        self.srv.private = True
        r, att = self.resolve("--url", EPISODE_URL)
        self.assertEqual(r.returncode, 1)
        self.assertIn("is private", r.stderr)
        self.assertEqual(att, [])

    def test_episode_without_a_link_is_reported(self):
        self.srv.no_links = True
        r, att = self.resolve("--url", EPISODE_URL)
        self.assertEqual(r.returncode, 1)
        self.assertIn("no download link", r.stderr)
        self.assertEqual(att, [])

    def test_api_403_is_reported_with_its_status(self):
        self.srv.api_mode = "forbidden"
        r, att = self.resolve("--url", EPISODE_URL)
        self.assertEqual(r.returncode, 1)
        self.assertIn("HTTP 403", r.stderr)
        self.assertEqual(att, [])

    def test_api_error_payload_is_reported(self):
        self.srv.api_mode = "error"
        r, _ = self.resolve("--url", EPISODE_URL)
        self.assertEqual(r.returncode, 1)
        self.assertIn("Castbox API error: something went wrong", r.stderr)

    def test_unreachable_api_reports_why(self):
        env = clean_env(QS_CB_API="http://127.0.0.1:9")
        r, _ = self.resolve("--url", EPISODE_URL, env=env)
        self.assertEqual(r.returncode, 1)
        self.assertIn("cannot reach", r.stderr)

    def test_python_http_client_works_without_curl(self):
        r, att = self.resolve(
            "--url", EPISODE_URL, env=dict(self.env, QS_HTTP="urllib")
        )
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertTrue(att)

    def test_site_without_an_episode_or_query_fails_clearly(self):
        r, _ = self.resolve("--site", SITE)
        self.assertEqual(r.returncode, 1)
        self.assertIn("did not say which episode", r.stderr)


@unittest.skipUnless(HAVE_TOOLS, "needs yt-dlp, ffmpeg, ffprobe and python-mutagen")
class DownloadScriptTests(Base):
    def setUp(self):
        super().setUp()
        # A yt-dlp stand-in that records what was asked and refuses searches,
        # so a test can tell whether another site was ever tried.
        self.bin = Path(tempfile.mkdtemp(prefix="qs-cb-bin-", dir=self.tmp))
        self.log = self.bin / "calls.log"
        real = shutil.which("yt-dlp")
        shim = self.bin / "yt-dlp"
        shim.write_text(
            "#!/usr/bin/env bash\n"
            f'echo "$*" >> "{self.log}"\n'
            'for a in "$@"; do case "$a" in ytsearch*|scsearch*) '
            'echo "ERROR: search blocked in test" >&2; exit 1;; esac; done\n'
            f'exec "{real}" "$@"\n'
        )
        shim.chmod(0o755)
        self.dest = Path(tempfile.mkdtemp(prefix="qs-cb-dest-", dir=self.tmp))

    def download(self, url, query, *, site="", allow="no", job="b" * 32, fmt="mp3"):
        env = dict(self.env, PATH=f"{self.bin}:{os.environ['PATH']}")
        r = subprocess.run(
            [
                "bash",
                str(DOWNLOAD),
                url,
                query,
                str(self.dest),
                "audio",
                fmt,
                "best",
                "",
                job,
                "off",
                "en.*",
                "",
                allow,
                site,
            ],
            capture_output=True,
            text=True,
            env=env,
            timeout=240,
        )
        calls = self.log.read_text() if self.log.exists() else ""
        return r, calls

    def line(self, r, prefix):
        return next(
            (l[len(prefix) :] for l in r.stdout.splitlines() if l.startswith(prefix)),
            None,
        )

    def duration(self, path):
        out = subprocess.run(
            [
                "ffprobe",
                "-v",
                "error",
                "-show_entries",
                "format=duration",
                "-of",
                "csv=p=0",
                path,
            ],
            capture_output=True,
            text=True,
        ).stdout
        return float(out)

    def tags(self, path):
        import mutagen

        t = mutagen.File(path, easy=True)
        return t["artist"][0], t["title"][0]

    def assert_downloaded_directly(self, r, calls):
        self.assertEqual(r.returncode, 0, r.stdout + r.stderr)
        self.assertNotIn("ytsearch", calls)
        self.assertNotIn("scsearch", calls)
        path = self.line(r, "QSFILE:")
        self.assertTrue(path and Path(path).is_file(), r.stdout)
        self.assertAlmostEqual(self.duration(path), 3.0, delta=0.3)
        self.assertEqual(self.tags(path), (AUTHOR, TITLE))
        self.assertEqual(Path(path).name, f"{AUTHOR} - {TITLE}.mp3")
        self.assertFalse((self.dest / ".partial").exists())

    def test_episode_page_url_downloads_directly(self):
        r, calls = self.download(EPISODE_URL, f"{AUTHOR} {TITLE}")
        self.assert_downloaded_directly(r, calls)
        # the first request is the plain one, like `yt-dlp <direct url>`
        self.assertEqual(self.srv.media_log[0][1], "")

    def test_home_page_only_player_downloads_via_castbox_search(self):
        r, calls = self.download("", f"{AUTHOR} {TITLE}", site=SITE)
        self.assert_downloaded_directly(r, calls)

    def test_media_server_wanting_a_referer_is_satisfied(self):
        self.srv.media_mode = "referer"
        r, calls = self.download("", f"{AUTHOR} {TITLE}", site=SITE)
        self.assert_downloaded_directly(r, calls)
        self.assertIn("QSPHASE|The site refused that request", r.stdout)
        self.assertEqual(self.srv.media_log[-1][1], SITE)

    def test_private_episode_asks_with_the_reason_and_does_not_search(self):
        self.srv.private = True
        r, calls = self.download("", f"{AUTHOR} {TITLE}", site=SITE)
        self.assertEqual(r.returncode, 3, r.stdout + r.stderr)
        self.assertIn("is private", self.line(r, "QSASK|"))
        self.assertNotIn("ytsearch", calls)
        self.assertNotIn("scsearch", calls)

    def test_unmatched_castbox_episode_asks_with_the_reason(self):
        r, calls = self.download("", "Nobody Nothing", site=SITE)
        self.assertEqual(r.returncode, 3, r.stdout + r.stderr)
        self.assertIn('no exact match for "Nobody Nothing"', self.line(r, "QSASK|"))
        self.assertNotIn("ytsearch", calls)

    def test_api_refusal_never_leads_to_search_without_permission(self):
        self.srv.api_mode = "forbidden"
        r, calls = self.download("", f"{AUTHOR} {TITLE}", site=SITE)
        self.assertEqual(r.returncode, 3, r.stdout + r.stderr)
        self.assertIn("HTTP 403", self.line(r, "QSASK|"))
        self.assertNotIn("ytsearch", calls)

    def test_every_media_link_refused_asks_and_does_not_search(self):
        self.srv.media_mode = "forbidden"
        r, calls = self.download("", f"{AUTHOR} {TITLE}", site=SITE)
        self.assertEqual(r.returncode, 3, r.stdout + r.stderr)
        self.assertIn("QSASK|", r.stdout)
        self.assertNotIn("ytsearch", calls)


if __name__ == "__main__":
    unittest.main(verbosity=2)
