#!/usr/bin/env python3
"""Tests for resolve.py and download.sh against a local mock of Radio Javan.

The mock API wants the desktop app's User-Agent. The mock media server can be
set to accept any request (what `yt-dlp <direct url>` gets in practice), or to
insist on a Referer, or on the app's User-Agent, or to refuse the HQ file, so
the fallbacks are exercised. It needs no network.

    python3 popups/media/tests/test_direct_download.py

Needs yt-dlp, ffmpeg and python-mutagen for the end-to-end cases (skipped
when missing).
"""

import json
import os
import re
import shutil
import subprocess
import tempfile
import threading
import unittest
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

HERE = Path(__file__).resolve().parent
SCRIPTS = HERE.parent / "scripts"
RESOLVE = SCRIPTS / "resolve.py"
DOWNLOAD = SCRIPTS / "download.sh"

SLUG = "sami-beigi-to-baladi-mano"
PODCAST = "party-bazi-1"
SITE = "https://play.radiojavan.com/"
HAVE_TOOLS = all(shutil.which(t) for t in ("yt-dlp", "ffmpeg", "ffprobe"))
try:
    import mutagen  # noqa: F401
except ImportError:
    HAVE_TOOLS = False


class Mock(ThreadingHTTPServer):
    """API + CDN. `hits` records request paths, `media_log` who asked for media."""

    def __init__(self, media: dict[str, bytes]):
        super().__init__(("127.0.0.1", 0), Handler)
        self.media = media
        self.reset()

    def reset(self):
        self.hits: list[str] = []
        self.media_log: list[tuple[str, str, str]] = []   # path, referer, user agent
        self.api_mode = "app-ua"          # app-ua | needs-xrj | forbidden | down
        self.media_mode = "open"          # open | referer | app-ua
        self.hq_forbidden = False
        self.search_mp3s = [
            {"id": 1, "permlink": SLUG, "song": "To Baladi Mano", "artist": "Sami Beigi"},
            {"id": 2, "permlink": "other-song", "song": "Other Song", "artist": "Other Artist"},
        ]
        self.search_podcasts = [
            {"id": 9, "permlink": PODCAST, "title": "Party Bazi 1", "podcast_artist": "Yasi"},
        ]

    @property
    def base(self) -> str:
        return f"http://127.0.0.1:{self.server_address[1]}"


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

    def do_POST(self):
        self.do_GET()

    def api_allowed(self) -> bool:
        srv: Mock = self.server  # type: ignore[assignment]
        if srv.api_mode == "forbidden":
            return False
        if "RadioJavan/" not in self.headers.get("User-Agent", ""):
            return False
        if srv.api_mode == "needs-xrj" and "Radio Javan" not in self.headers.get("x-rj-user-agent", ""):
            return False
        return True

    def media_allowed(self) -> bool:
        srv: Mock = self.server  # type: ignore[assignment]
        if srv.media_mode == "referer":
            return self.headers.get("Referer") == SITE
        if srv.media_mode == "app-ua":
            return "RadioJavan/" in self.headers.get("User-Agent", "")
        return True

    def do_GET(self):
        srv: Mock = self.server  # type: ignore[assignment]
        path, _, query = self.path.partition("?")
        srv.hits.append(self.path)
        base = srv.base

        if path.startswith("/api2/"):
            if srv.api_mode == "down":
                return self.json({}, 500)
            if not self.api_allowed():
                return self.send(403, b"<html>403 Forbidden</html>", "text/html")
            endpoint = path[len("/api2/"):]
            q = dict(p.split("=", 1) for p in query.split("&") if "=" in p)
            links = {"hq_link": f"{base}/media/hq.m4a", "link": f"{base}/media/std.mp3",
                     "lq_link": f"{base}/media/lq.mp3", "hq_hls": "", "lq_hls": ""}
            if endpoint == "mp3" and q.get("id") == SLUG:
                return self.json({
                    "id": 160883, "permlink": SLUG, "song": "To Baladi Mano",
                    "artist": "Sami Beigi", "title": "Sami Beigi - To Baladi Mano",
                    "album": None, "duration": 3, "photo": f"{base}/cover.jpg", **links})
            if endpoint == "podcast" and q.get("id") == PODCAST:
                return self.json({
                    "id": 5567, "permlink": PODCAST, "title": "Party Bazi 1", "name": "Party Bazi 1",
                    "podcast_artist": "Yasi", "duration": 3, "photo": f"{base}/cover.jpg", **links})
            if endpoint == "search":
                return self.json({"mp3s": srv.search_mp3s, "videos": [], "podcasts": srv.search_podcasts})
            return self.json({"success": False, "msg": "not found"})

        if path == "/mp3s/mp3_host":
            return self.json({"host": base})

        if path.startswith("/media/") or path == "/cover.jpg":
            if path != "/cover.jpg":
                srv.media_log.append((path, self.headers.get("Referer", ""), self.headers.get("User-Agent", "")))
                if not self.media_allowed() or (srv.hq_forbidden and path == "/media/hq.m4a"):
                    return self.send(403, b"forbidden", "text/plain")
            body = srv.media.get(path)
            if body is None:
                return self.send(404, b"", "text/plain")
            ctype = {"m4a": "audio/mp4", "mp3": "audio/mpeg", "jpg": "image/jpeg"}[path.rsplit(".", 1)[1]]
            m = re.match(r"bytes=(\d+)-(\d*)", self.headers.get("Range", ""))
            if m:
                a = int(m.group(1))
                b = min(int(m.group(2)) if m.group(2) else len(body) - 1, len(body) - 1)
                return self.send(206, body[a:b + 1], ctype,
                                 {"Content-Range": f"bytes {a}-{b}/{len(body)}"})
            return self.send(200, body, ctype)

        self.send(404, b"<html>nope</html>", "text/html")


def make_media(dirpath: Path) -> dict[str, bytes]:
    """hq is the longest, so the finished file shows which quality was taken."""
    def ff(name, seconds, *codec):
        out = dirpath / name
        subprocess.run(["ffmpeg", "-v", "error", "-y", "-f", "lavfi", "-i",
                        f"sine=frequency=440:duration={seconds}", *codec, str(out)], check=True)
        return out.read_bytes()
    cover = dirpath / "cover.jpg"
    subprocess.run(["ffmpeg", "-v", "error", "-y", "-f", "lavfi", "-i", "color=c=red:s=64x64",
                    "-frames:v", "1", str(cover)], check=True)
    return {
        "/media/hq.m4a": ff("hq.m4a", 3, "-c:a", "aac"),
        "/media/std.mp3": ff("std.mp3", 2, "-c:a", "libmp3lame"),
        "/media/lq.mp3": ff("lq.mp3", 1, "-c:a", "libmp3lame"),
        "/cover.jpg": cover.read_bytes(),
    }


def clean_env(**extra):
    env = {k: v for k, v in os.environ.items() if "proxy" not in k.lower()}
    env.update(extra)
    return env


class Base(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.tmp = Path(tempfile.mkdtemp(prefix="qs-test-"))
        cls.srv = Mock(make_media(cls.tmp) if shutil.which("ffmpeg") else {})
        threading.Thread(target=cls.srv.serve_forever, daemon=True).start()
        cls.env = clean_env(QS_RJ_API=cls.srv.base + "/api2/{}", QS_RJ_LEGACY=cls.srv.base)

    @classmethod
    def tearDownClass(cls):
        cls.srv.shutdown()
        shutil.rmtree(cls.tmp, ignore_errors=True)

    def setUp(self):
        self.srv.reset()

    def resolve(self, *args, env=None):
        out = self.tmp / "attempts"
        shutil.rmtree(out, ignore_errors=True)
        r = subprocess.run(["python3", "-I", str(RESOLVE), "--out-dir", str(out), *args],
                           capture_output=True, text=True, env=env or self.env, timeout=60)
        files = sorted(out.glob("attempt-*.json")) if out.exists() else []
        return r, [json.loads(f.read_text()) for f in files]


def profile(attempt):
    """(link name, header profile) of an attempt, from its format id."""
    return tuple(attempt["formats"][0]["format_id"].split("-", 1))


class ResolverTests(Base):
    def test_song_attempts_go_best_quality_first_plain_headers_first(self):
        r, att = self.resolve("--url", f"https://play.radiojavan.com/song/{SLUG}")
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertEqual([profile(a) for a in att][:4],
                         [("hq_link", "plain"), ("hq_link", "site"), ("hq_link", "app"), ("link", "plain")])
        first = att[0]
        self.assertEqual((first["title"], first["artist"]), ("To Baladi Mano", "Sami Beigi"))
        self.assertNotIn("http_headers", first["formats"][0])        # exactly like yt-dlp <url>
        self.assertEqual(att[1]["formats"][0]["http_headers"]["Referer"], SITE)
        self.assertIn("QSPHASE|Getting the direct download link from Radio Javan", r.stdout)

    def test_podcast_page(self):
        r, att = self.resolve("--url", f"https://play.radiojavan.com/podcast/{PODCAST}")
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertEqual((att[0]["title"], att[0]["artist"]), ("Party Bazi 1", "Yasi"))
        self.assertTrue(any("/api2/podcast?id=party-bazi-1" in h for h in self.srv.hits))

    def test_podcast_show_page_is_not_mistaken_for_an_episode(self):
        r, _ = self.resolve("--url", "https://play.radiojavan.com/podcast/show/party-bazi")
        self.assertEqual(r.returncode, 1)
        self.assertIn("did not say which track", r.stderr)

    def test_legacy_web_url_form(self):
        r, att = self.resolve("--url", f"https://www.radiojavan.com/mp3s/mp3/{SLUG}")
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertEqual(att[0]["id"], "160883")

    def test_home_page_only_finds_the_song_on_the_site(self):
        r, att = self.resolve("--site", SITE, "--query", "Sami Beigi To Baladi Mano")
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertEqual(att[0]["title"], "To Baladi Mano")

    def test_home_page_only_finds_a_podcast_episode_too(self):
        r, att = self.resolve("--site", SITE, "--query", "Yasi Party Bazi 1")
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertEqual(att[0]["title"], "Party Bazi 1")
        self.assertTrue(any("/api2/podcast?id=party-bazi-1" in h for h in self.srv.hits))

    def test_query_with_player_noise_still_matches(self):
        r, _ = self.resolve("--site", SITE, "--query", "sami beigi - TO BALADI MANO")
        self.assertEqual(r.returncode, 0, r.stderr)

    def test_unrelated_query_is_refused_not_guessed(self):
        r, att = self.resolve("--site", SITE, "--query", "Completely Different Song")
        self.assertEqual(r.returncode, 1)
        self.assertEqual(att, [])
        self.assertIn("no exact match", r.stderr)

    def test_vague_query_with_two_close_hits_is_refused(self):
        self.srv.search_mp3s = [
            {"id": 1, "permlink": "a", "song": "Delam Tang Shode", "artist": "Artist One"},
            {"id": 2, "permlink": "b", "song": "Delam Tang Shode", "artist": "Artist Two"},
        ]
        r, _ = self.resolve("--site", SITE, "--query", "Delam Tang Shode")
        self.assertEqual(r.returncode, 1)

    def test_unknown_site_is_left_to_yt_dlp(self):
        r, att = self.resolve("--url", "https://example.com/watch/123", "--query", "a b")
        self.assertEqual(r.returncode, 2)
        self.assertEqual(att, [])

    def test_api_that_wants_the_full_app_headers_is_asked_again(self):
        self.srv.api_mode = "needs-xrj"
        r, att = self.resolve("--url", f"https://play.radiojavan.com/song/{SLUG}")
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertTrue(att)

    def test_python_http_client_works_without_curl(self):
        r, att = self.resolve("--url", f"https://play.radiojavan.com/song/{SLUG}",
                              env=dict(self.env, QS_HTTP="urllib"))
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertTrue(att)

    def test_api_403_is_reported_with_its_status(self):
        self.srv.api_mode = "forbidden"
        r, att = self.resolve("--url", f"https://play.radiojavan.com/podcast/{PODCAST}")
        self.assertEqual(r.returncode, 1)
        self.assertIn("HTTP 403", r.stderr)
        self.assertEqual(att, [])

    def test_api_403_on_a_song_still_tries_the_older_endpoint(self):
        self.srv.api_mode = "forbidden"
        r, att = self.resolve("--url", f"https://play.radiojavan.com/song/{SLUG}")
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertTrue(all(profile(a)[0].startswith("legacy") for a in att))

    def test_api_down_falls_back_to_the_older_endpoint_for_songs(self):
        self.srv.api_mode = "down"
        r, att = self.resolve("--url", f"https://play.radiojavan.com/song/{SLUG}")
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertTrue(att[0]["formats"][0]["url"].endswith(f"/media/mp3/mp3-320/{SLUG}.mp3"))

    def test_unreachable_api_reports_why(self):
        env = clean_env(QS_RJ_API="http://127.0.0.1:9/api2/{}", QS_RJ_LEGACY="http://127.0.0.1:9")
        r, _ = self.resolve("--url", f"https://play.radiojavan.com/song/{SLUG}", env=env)
        self.assertEqual(r.returncode, 1)
        self.assertIn("cannot reach", r.stderr)

    def test_site_without_a_track_or_query_fails_clearly(self):
        r, _ = self.resolve("--site", SITE)
        self.assertEqual(r.returncode, 1)
        self.assertIn("did not say which track", r.stderr)


@unittest.skipUnless(HAVE_TOOLS, "needs yt-dlp, ffmpeg, ffprobe and python-mutagen")
class DownloadScriptTests(Base):
    def setUp(self):
        super().setUp()
        # A yt-dlp stand-in that records what was asked and refuses searches,
        # so a test can tell whether another site was ever tried.
        self.bin = Path(tempfile.mkdtemp(prefix="qs-bin-", dir=self.tmp))
        self.log = self.bin / "calls.log"
        real = shutil.which("yt-dlp")
        shim = self.bin / "yt-dlp"
        shim.write_text(
            "#!/usr/bin/env bash\n"
            f'echo "$*" >> "{self.log}"\n'
            'for a in "$@"; do case "$a" in ytsearch*|scsearch*) '
            'echo "ERROR: search blocked in test" >&2; exit 1;; esac; done\n'
            f'exec "{real}" "$@"\n')
        shim.chmod(0o755)
        self.dest = Path(tempfile.mkdtemp(prefix="qs-dest-", dir=self.tmp))

    def download(self, url, query, *, site="", allow="no", job="a" * 32, fmt="mp3"):
        env = dict(self.env, PATH=f"{self.bin}:{os.environ['PATH']}")
        r = subprocess.run(
            ["bash", str(DOWNLOAD), url, query, str(self.dest), "audio", fmt, "best", "",
             job, "off", "en.*", "", allow, site],
            capture_output=True, text=True, env=env, timeout=240)
        calls = self.log.read_text() if self.log.exists() else ""
        return r, calls

    def line(self, r, prefix):
        return next((l[len(prefix):] for l in r.stdout.splitlines() if l.startswith(prefix)), None)

    def duration(self, path):
        out = subprocess.run(["ffprobe", "-v", "error", "-show_entries", "format=duration",
                              "-of", "csv=p=0", path], capture_output=True, text=True).stdout
        return float(out)

    def tags(self, path):
        import mutagen
        t = mutagen.File(path, easy=True)
        return t["artist"][0], t["title"][0]

    def assert_downloaded_directly(self, r, calls, *, seconds=3.0, name, tags):
        self.assertEqual(r.returncode, 0, r.stdout + r.stderr)
        self.assertNotIn("ytsearch", calls)
        self.assertNotIn("scsearch", calls)
        path = self.line(r, "QSFILE:")
        self.assertTrue(path and Path(path).is_file(), r.stdout)
        self.assertAlmostEqual(self.duration(path), seconds, delta=0.3)   # 3 s = the hq file
        self.assertEqual(self.tags(path), tags)
        self.assertEqual(Path(path).name, name)
        self.assertFalse((self.dest / ".partial").exists())

    song = dict(name="Sami Beigi - To Baladi Mano.mp3", tags=("Sami Beigi", "To Baladi Mano"))
    podcast = dict(name="Yasi - Party Bazi 1.mp3", tags=("Yasi", "Party Bazi 1"))

    # -- the cases from the report --------------------------------------------
    def test_podcast_party_bazi_1_downloads(self):
        r, calls = self.download(f"https://play.radiojavan.com/podcast/{PODCAST}", "Yasi Party Bazi 1")
        self.assert_downloaded_directly(r, calls, **self.podcast)
        # the first request is the plain one, like `yt-dlp <direct url>`
        self.assertEqual(len(self.srv.media_log), 1)
        self.assertEqual(self.srv.media_log[0][1], "")

    def test_song_page_url_downloads(self):
        r, calls = self.download(f"https://play.radiojavan.com/song/{SLUG}", "Sami Beigi To Baladi Mano")
        self.assert_downloaded_directly(r, calls, **self.song)

    def test_home_page_only_player_downloads_without_search(self):
        # what the bar really has for Radio Javan: no track page, only the home page
        r, calls = self.download("", "Sami Beigi To Baladi Mano", site=SITE)
        self.assert_downloaded_directly(r, calls, **self.song)

    def test_home_page_only_podcast_downloads(self):
        r, calls = self.download("", "Yasi Party Bazi 1", site=SITE)
        self.assert_downloaded_directly(r, calls, **self.podcast)

    # -- a media server that answers 403 to some requests ----------------------
    def test_media_server_wanting_a_referer_is_satisfied(self):
        self.srv.media_mode = "referer"
        r, calls = self.download(f"https://play.radiojavan.com/podcast/{PODCAST}", "Yasi Party Bazi 1")
        self.assert_downloaded_directly(r, calls, **self.podcast)
        self.assertIn("QSPHASE|The site refused that request", r.stdout)
        self.assertEqual(self.srv.media_log[-1][1], SITE)

    def test_media_server_wanting_the_app_user_agent_is_satisfied(self):
        self.srv.media_mode = "app-ua"
        r, calls = self.download(f"https://play.radiojavan.com/podcast/{PODCAST}", "Yasi Party Bazi 1")
        self.assert_downloaded_directly(r, calls, **self.podcast)
        self.assertIn("RadioJavan/", self.srv.media_log[-1][2])

    def test_forbidden_hq_file_falls_back_to_the_next_quality(self):
        self.srv.hq_forbidden = True
        r, calls = self.download(f"https://play.radiojavan.com/song/{SLUG}", "Sami Beigi To Baladi Mano")
        self.assert_downloaded_directly(r, calls, seconds=2.0, **self.song)   # the 2 s "link" file

    # -- asking before searching other sites ------------------------------------
    def test_failure_asks_instead_of_searching_other_sites(self):
        r, calls = self.download(self.srv.base + "/not-media", "Some Artist Some Song")
        self.assertEqual(r.returncode, 3, r.stdout + r.stderr)
        self.assertIsNotNone(self.line(r, "QSASK|"), r.stdout)
        self.assertNotIn("ytsearch", calls)
        self.assertNotIn("scsearch", calls)
        self.assertIsNone(self.line(r, "QSFILE:"))

    def test_no_page_at_all_also_asks(self):
        r, calls = self.download("", "Some Artist Some Song")
        self.assertEqual(r.returncode, 3, r.stdout + r.stderr)
        self.assertEqual(calls, "")          # nothing was even attempted

    def test_unmatched_radio_javan_track_asks_with_the_reason(self):
        r, calls = self.download("", "Nobody Nothing", site=SITE)
        self.assertEqual(r.returncode, 3, r.stdout + r.stderr)
        self.assertIn('no exact match for "Nobody Nothing"', self.line(r, "QSASK|"))
        self.assertNotIn("ytsearch", calls)

    def test_search_happens_only_when_allowed(self):
        r, calls = self.download("", "Some Artist Some Song", allow="yes")
        self.assertEqual(r.returncode, 1)     # the stand-in refuses the search itself
        self.assertIn("ytsearch1:Some Artist Some Song", calls)
        self.assertIn("scsearch1:Some Artist Some Song", calls)
        self.assertIsNone(self.line(r, "QSASK|"))

    def test_api_refusal_never_leads_to_search_without_permission(self):
        self.srv.api_mode = "forbidden"
        r, calls = self.download(f"https://play.radiojavan.com/podcast/{PODCAST}", "Yasi Party Bazi 1")
        self.assertEqual(r.returncode, 3, r.stdout + r.stderr)
        self.assertIn("HTTP 403", self.line(r, "QSASK|"))
        self.assertNotIn("ytsearch", calls)

    def test_every_media_link_refused_asks_and_does_not_search(self):
        self.srv.media_mode = "referer"
        self.srv.media.pop("/media/hq.m4a"), self.srv.media.pop("/media/std.mp3"), self.srv.media.pop("/media/lq.mp3")
        try:
            r, calls = self.download(f"https://play.radiojavan.com/podcast/{PODCAST}", "Yasi Party Bazi 1")
        finally:
            self.srv.media.update(make_media(self.tmp))
        self.assertEqual(r.returncode, 3, r.stdout + r.stderr)
        self.assertNotIn("ytsearch", calls)


if __name__ == "__main__":
    unittest.main(verbosity=2)
