"""Tests for rss-ctl.py against a small local web server."""

import contextlib
import importlib.util
import io
import json
import os
import stat
import tempfile
import threading
import time
import unittest
import urllib.parse
from types import SimpleNamespace
from unittest import mock
from http.server import BaseHTTPRequestHandler, HTTPServer
from pathlib import Path


def load(name, file):
    path = Path(__file__).resolve().parents[1] / "scripts" / file
    spec = importlib.util.spec_from_file_location(name, path)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


rss = load("rss_ctl", "rss-ctl.py")

PNG = b"\x89PNG\r\n\x1a\n" + b"\x00" * 40

RSS = """<?xml version="1.0" encoding="UTF-8"?>
<rss version="2.0" xmlns:dc="http://purl.org/dc/elements/1.1/"><channel>
<title>Example &amp; News</title><link>{base}/</link>
<item><title>First &lt;b&gt;post&lt;/b&gt; &amp;amp; more</title><link>/a</link>
<guid>a-1</guid><pubDate>Mon, 02 Jan 2023 10:00:00 GMT</pubDate></item>
<item><title>خبر فارسی</title><link>{base}/b</link><guid>b-1</guid>
<dc:date>2023-01-03T10:00:00Z</dc:date></item>
<item><title>No guid, no date</title><link>{base}/c</link></item>
</channel></rss>"""

ATOM = """<?xml version="1.0" encoding="utf-8"?>
<feed xmlns="http://www.w3.org/2005/Atom"><title>Atom Blog</title>
<link rel="self" href="{base}/atom.xml"/><link rel="alternate" href="{base}/"/>
<entry><title>Entry one</title><id>urn:1</id>
<link rel="alternate" href="{base}/e1"/><updated>2023-02-01T08:00:00+02:00</updated></entry>
<entry><title>עברית</title><id>urn:2</id><link href="{base}/e2"/>
<published>2023-02-02T08:00:00Z</published></entry></feed>"""

PODCAST = """<?xml version="1.0" encoding="UTF-8"?>
<rss version="2.0" xmlns:itunes="http://www.itunes.com/dtds/podcast-1.0.dtd" xmlns:media="http://search.yahoo.com/mrss/">
<channel><title>Example Podcast</title><link>{base}/pod</link>
<itunes:image href="{base}/cover.jpg"/>
<description>A show about examples.</description>
<item><title>Episode One</title><link>{base}/ep1</link><guid>ep-1</guid>
<pubDate>Tue, 03 Jan 2023 10:00:00 GMT</pubDate>
<enclosure url="{base}/audio/ep1.mp3" length="12345" type="audio/mpeg"/>
<itunes:duration>00:02:05</itunes:duration>
<description>&lt;p&gt;First &lt;b&gt;episode&lt;/b&gt; summary.&lt;/p&gt;</description>
</item>
<item><title>Episode Two</title><guid>ep-2</guid>
<enclosure url="/audio/ep2.m4a" length="999" type="audio/mp4"/>
<itunes:duration>3723</itunes:duration>
<itunes:image href="{base}/ep2.jpg"/>
<itunes:summary>Second episode text.</itunes:summary>
</item>
<item><title>Plain post</title><link>{base}/plain</link><guid>plain-1</guid>
<pubDate>Mon, 02 Jan 2023 10:00:00 GMT</pubDate></item>
</channel></rss>"""

ATOM_PODCAST = """<?xml version="1.0" encoding="utf-8"?>
<feed xmlns="http://www.w3.org/2005/Atom" xmlns:media="http://search.yahoo.com/mrss/">
<title>Atom Podcast</title><link rel="alternate" href="{base}/"/>
<entry><title>Atom Episode</title><id>urn:pod:1</id>
<link rel="enclosure" href="{base}/atom-ep.mp3" type="audio/mpeg"/>
<published>2023-02-01T08:00:00Z</published>
<media:content url="{base}/cover-atom.jpg" medium="image"/></entry>
<entry><title>Media Episode</title><id>urn:pod:2</id>
<updated>2023-02-02T08:00:00Z</updated>
<media:content url="{base}/media-ep.ogg" type="audio/ogg" duration="95"/></entry>
</feed>"""

RDF = """<?xml version="1.0"?>
<rdf:RDF xmlns:rdf="http://www.w3.org/1999/02/22-rdf-syntax-ns#"
 xmlns="http://purl.org/rss/1.0/" xmlns:dc="http://purl.org/dc/elements/1.1/">
<channel><title>RDF Feed</title><link>{base}/</link></channel>
<item><title>RDF item</title><link>{base}/r1</link><dc:date>2023-03-01T00:00:00Z</dc:date></item>
</rdf:RDF>"""

PAGE = """<html><head>
<link rel="icon" type="image/png" sizes="32x32" href="/icon.png">
<link rel="alternate" type="application/rss+xml" href="/rss.xml"></head></html>"""

ARTICLE_PAGE = """<html><head><title>Readable Paper | Example</title></head><body>
<nav>Navigation should not appear</nav>
<main><article><h1>Readable Paper</h1>
<p>This is the first paragraph of the research paper. It contains enough text to
show that the article extraction keeps the main content rather than page chrome.</p>
<p>This second paragraph should be preserved as a separate paragraph inside the
feed reader, with the original wording and punctuation intact.</p></article></main>
<aside>Related stories should not appear</aside><footer>Footer should not appear</footer>
<script>secretPageCode()</script></body></html>"""


class Handler(BaseHTTPRequestHandler):
    hits = []

    def log_message(self, *args):
        pass

    def send_json(self, obj, code=200):
        body = json.dumps(obj).encode()
        self.send_response(code)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def do_GET(self):
        base = "http://127.0.0.1:%d" % self.server.server_port
        Handler.hits.append((self.path, self.headers.get("If-None-Match")))
        parsed = urllib.parse.urlsplit(self.path)
        path = parsed.path
        query = urllib.parse.parse_qs(parsed.query)
        routes = {
            "/rss.xml": ("application/rss+xml", RSS.format(base=base).encode()),
            "/atom.xml": ("application/atom+xml", ATOM.format(base=base).encode()),
            "/rdf.xml": ("application/rdf+xml", RDF.format(base=base).encode()),
            "/podcast.xml": (
                "application/rss+xml",
                PODCAST.format(base=base).encode(),
            ),
            "/podcast-atom.xml": (
                "application/atom+xml",
                ATOM_PODCAST.format(base=base).encode(),
            ),
            "/": ("text/html", PAGE.encode()),
            "/a": ("text/html", ARTICLE_PAGE.encode()),
            "/paper.pdf": ("application/pdf", b"%PDF-1.7 placeholder bytes"),
            "/icon.png": ("image/png", PNG),
            "/broken.xml": ("text/xml", b"<rss><channel>"),
            "/big": ("text/xml", b"x" * (rss.MAX_BYTES + 10)),
        }
        if path == "/etag.xml":
            if self.headers.get("If-None-Match") == '"v1"':
                self.send_response(304)
                self.end_headers()
                return
            self.send_response(200)
            self.send_header("ETag", '"v1"')
            self.send_header("Content-Type", "application/rss+xml")
            self.end_headers()
            self.wfile.write(RSS.format(base=base).encode())
            return
        if path == "/redirect-file":
            self.send_response(302)
            self.send_header("Location", "file:///etc/passwd")
            self.end_headers()
            return
        if path == "/itunes/lookup":
            show = (query.get("id") or [""])[0]
            entity = (query.get("entity") or [""])[0]
            results = []
            if show == "1200361736" and entity == "podcast":
                results = [{"feedUrl": base + "/podcast.xml", "collectionName": "Example Podcast"}]
            elif show == "222" and entity == "podcastEpisode":
                results = [{"feedUrl": base + "/podcast.xml"}]
            self.send_json({"resultCount": len(results), "results": results})
            return
        if path.startswith("/castbox/data/"):
            if self.headers.get("X-Web") != "true" or not all(
                key in query for key in ("m", "n", "web", "r")
            ):
                self.send_response(403)
                self.end_headers()
                return
            if path == "/castbox/data/episode/v4":
                eid = (query.get("eid") or [""])[0]
                data = (
                    {"eid": int(eid), "cid": 6314682, "title": "Episode"}
                    if eid == "1040667817"
                    else {}
                )
                self.send_json({"msg": "OK", "code": 0, "data": data})
                return
            if path == "/castbox/data/channel/v3":
                cid = (query.get("cid") or [""])[0]
                if cid == "6314682":
                    self.send_json(
                        {
                            "msg": "OK",
                            "code": 0,
                            "data": {
                                "cid": 6314682,
                                "title": "Example Podcast",
                                "rss_url": base + "/podcast.xml",
                            },
                        }
                    )
                elif cid == "500":
                    self.send_json({"msg": "Not found", "code": 1, "data": None})
                elif cid == "600":
                    self.send_json({"msg": "OK", "code": 0, "data": {"cid": 600}})
                else:
                    self.send_json({"msg": "OK", "code": 0, "data": {}})
                return
            self.send_response(404)
            self.end_headers()
            return
        if path not in routes:
            self.send_response(404)
            self.end_headers()
            return
        kind, body = routes[path]
        self.send_response(200)
        self.send_header("Content-Type", kind)
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)


class Base(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.server = HTTPServer(("127.0.0.1", 0), Handler)
        threading.Thread(target=cls.server.serve_forever, daemon=True).start()
        cls.base = "http://127.0.0.1:%d" % cls.server.server_port

    @classmethod
    def tearDownClass(cls):
        cls.server.shutdown()

    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        root = Path(self.tmp.name)
        rss.STATE_DIR = root / "state"
        rss.STORE = rss.STATE_DIR / "feeds.json"
        rss.LOCK = rss.STATE_DIR / "feeds.lock"
        rss.CACHE_DIR = root / "icons"
        Handler.hits.clear()
        self._env = dict(os.environ)
        os.environ["QS_LIGHTPANDA"] = str(root / "no-such-lightpanda")

    def tearDown(self):
        os.environ.clear()
        os.environ.update(self._env)
        self.tmp.cleanup()

    def fake_lightpanda(self, body, code=0):
        """A stand-in `lightpanda` that prints `body`; its argv goes to args.txt."""
        root = Path(self.tmp.name)
        script = root / "lightpanda"
        script.write_text(
            "#!/bin/sh\nprintf '%s\\n' \"$@\" > '" + str(root / "args.txt") + "'\n"
            "cat <<'EOF_HTML'\n" + body + "\nEOF_HTML\nexit " + str(code) + "\n"
        )
        script.chmod(script.stat().st_mode | stat.S_IXUSR)
        os.environ["QS_LIGHTPANDA"] = str(script)
        return root / "args.txt"

    def first_post(self, link_suffix="/a"):
        state = self.ok("add-feed", self.base + "/rss.xml")
        return next(p for p in state["posts"] if p["link"].endswith(link_suffix))

    def run_cmd(self, *argv):
        out = io.StringIO()
        with contextlib.redirect_stdout(out):
            code = rss.main(list(argv))
        data = json.loads(out.getvalue())
        return code, data

    def ok(self, *argv):
        code, data = self.run_cmd(*argv)
        self.assertEqual(code, 0, data)
        self.assertTrue(data["ok"], data)
        return data


class ParseTests(unittest.TestCase):
    def test_rss_entities_dates_and_relative_links(self):
        title, site, posts = rss.parse_feed(
            RSS.format(base="http://x.test").encode(), "http://x.test/rss.xml"
        )
        self.assertEqual(title, "Example & News")
        self.assertEqual(site, "http://x.test/")
        self.assertEqual(posts[0]["title"], "First post & more")
        self.assertEqual(posts[0]["link"], "http://x.test/a")
        self.assertEqual(posts[0]["date"], 1672653600000)
        self.assertEqual(posts[1]["date"], 1672740000000)
        self.assertEqual(posts[2]["guid"], "http://x.test/c")
        self.assertEqual(posts[2]["date"], 0)

    def test_atom_prefers_alternate_and_handles_offsets(self):
        title, site, posts = rss.parse_feed(
            ATOM.format(base="http://x.test").encode(), "http://x.test/atom.xml"
        )
        self.assertEqual(title, "Atom Blog")
        self.assertEqual(site, "http://x.test/")
        self.assertEqual(posts[0]["link"], "http://x.test/e1")
        self.assertEqual(posts[0]["date"], 1675231200000)
        self.assertEqual(posts[1]["link"], "http://x.test/e2")

    def test_rdf(self):
        title, _, posts = rss.parse_feed(
            RDF.format(base="http://x.test").encode(), "http://x.test/rdf.xml"
        )
        self.assertEqual((title, len(posts)), ("RDF Feed", 1))

    def test_rejects_non_feeds(self):
        with self.assertRaises(rss.FeedError):
            rss.parse_feed(b"<html><body/></html>", "http://x.test")
        with self.assertRaises(rss.FeedError):
            rss.parse_feed(b"<rss><channel>", "http://x.test")

    def test_javascript_links_are_dropped(self):
        xml = b"<rss><channel><item><title>t</title><link>javascript:alert(1)</link></item></channel></rss>"
        _, _, posts = rss.parse_feed(xml, "http://x.test/")
        self.assertEqual(posts[0]["link"], "")

    def test_durations_and_podcast_enclosures(self):
        self.assertEqual(rss.parse_duration("125"), 125)
        self.assertEqual(rss.parse_duration("02:05"), 125)
        self.assertEqual(rss.parse_duration("01:02:03"), 3723)
        self.assertEqual(rss.parse_duration("bad"), 0)
        title, site, posts = rss.parse_feed(
            PODCAST.format(base="http://x.test").encode(),
            "http://x.test/podcast.xml",
        )
        self.assertEqual((title, site), ("Example Podcast", "http://x.test/pod"))
        one, two, plain = posts
        self.assertEqual(one["audio"], "http://x.test/audio/ep1.mp3")
        self.assertEqual(one["audioType"], "audio/mpeg")
        self.assertEqual(one["duration"], 125)
        self.assertEqual(one["summary"], "First episode summary.")
        self.assertEqual(one["image"], "http://x.test/cover.jpg")
        self.assertEqual(two["audio"], "http://x.test/audio/ep2.m4a")
        self.assertEqual(two["audioType"], "audio/mp4")
        self.assertEqual(two["duration"], 3723)
        self.assertEqual(two["image"], "http://x.test/ep2.jpg")
        self.assertEqual(two["summary"], "Second episode text.")
        self.assertNotIn("audio", plain)
        self.assertNotIn("summary", plain)

    def test_atom_podcast_enclosures_and_media_content(self):
        _, _, posts = rss.parse_feed(
            ATOM_PODCAST.format(base="http://x.test").encode(),
            "http://x.test/podcast-atom.xml",
        )
        one, two = posts
        self.assertEqual(one["audio"], "http://x.test/atom-ep.mp3")
        self.assertEqual(one["audioType"], "audio/mpeg")
        self.assertEqual(two["audio"], "http://x.test/media-ep.ogg")
        self.assertEqual(two["audioType"], "audio/ogg")
        self.assertEqual(two["duration"], 95)

    def test_article_extractor_prefers_main_content_and_skips_page_chrome(self):
        parser = rss.ArticleTextExtractor()
        parser.feed(ARTICLE_PAGE)
        parser.close()
        self.assertEqual(parser.title, "Readable Paper | Example")
        self.assertIn("first paragraph of the research paper", parser.text)
        self.assertIn("second paragraph should be preserved", parser.text)
        for excluded in ("Navigation", "Related stories", "Footer", "secretPageCode"):
            self.assertNotIn(excluded, parser.text)


RICH_PAGE = """<html><head><title>پست آزمایشی | سایت</title>
<meta property="og:image" content="/img/hero.jpg"><meta name="author" content="Sara Ahmadi">
<meta name="twitter:image" content="/img/other.jpg"><meta property="og:site_name" content="Example">
</head><body><nav>menu</nav><article>
<h1>پست آزمایشی</h1>
<p>این یک <b>متن</b> <i>فارسی</i> است که باید درست نمایش داده شود و خوانا باشد.</p>
<h2>A heading</h2>
<p>Hello <b>bold</b> <i>italic</i> world,<br>second line of the same paragraph.</p>
<blockquote><p>A quoted sentence worth reading.</p></blockquote>
<ul><li>First item</li><li>Second <a href="#">linked</a> item</li></ul>
<pre>def f():
    return 1</pre>
<p>Tail paragraph.</p>
</article><footer>foot</footer></body></html>"""


class BlockTests(unittest.TestCase):
    def setUp(self):
        self.title, self.content, self.extra = rss.extract_html(
            RICH_PAGE, "fallback", "https://ex.test/a/b"
        )
        self.blocks = self.extra["blocks"]

    def test_blocks_keep_the_structure_of_the_article(self):
        self.assertEqual(
            [b["type"] for b in self.blocks],
            ["p", "heading", "p", "quote", "li", "li", "pre", "p"],
        )
        self.assertEqual(
            self.blocks[1], {"type": "heading", "text": "A heading", "level": 1}
        )
        self.assertEqual(self.blocks[4]["text"], "First item")

    def test_a_heading_that_repeats_the_page_title_is_dropped(self):
        self.assertNotEqual(self.blocks[0]["type"], "heading")
        self.assertNotIn("heading", [b["type"] for b in self.blocks[:1]])

    def test_spaces_between_inline_tags_survive_in_blocks_and_text(self):
        self.assertIn("این یک متن فارسی است", self.blocks[0]["text"])
        self.assertIn("Hello bold italic world,", self.blocks[2]["text"])
        self.assertIn("Hello bold italic world,", self.content)

    def test_a_line_break_stays_inside_its_paragraph_and_code_keeps_its_indent(self):
        self.assertEqual(
            self.blocks[2]["text"],
            "Hello bold italic world,\nsecond line of the same paragraph.",
        )
        self.assertEqual(self.blocks[6]["text"], "def f():\n    return 1")

    def test_lead_image_author_site_and_reading_time(self):
        self.assertEqual(
            self.extra["image"], "https://ex.test/img/hero.jpg"
        )  # og:image wins, made absolute
        self.assertEqual(self.extra["author"], "Sara Ahmadi")
        self.assertEqual(self.extra["site"], "Example")
        self.assertEqual(self.extra["minutes"], 1)

    def test_unsafe_image_addresses_and_url_authors_are_ignored(self):
        page = (
            '<html><head><meta property="og:image" content="javascript:alert(1)">'
            '<meta name="author" content="https://ex.test/people/sara"></head>'
            "<body><main><p>" + "word " * 30 + "</p></main></body></html>"
        )
        _, _, extra = rss.extract_html(page, "t", "https://ex.test/")
        self.assertEqual(extra["image"], "")
        self.assertEqual(extra["author"], "")

    PAPER_PAGE = """<html><head><title>Sparse Attention for Long Contexts | PaperSite</title></head><body><main>
<ul><li><a href="/p1">Another paper: Dense Retrieval at Scale</a></li><li><a href="/p2">Yet another paper on routing</a></li></ul>
<p><a href="/p3">Related paper: Mixture of Experts, revisited</a></p>
<h1>Sparse Attention for Long Contexts</h1>
<p>We study sparse attention patterns and show that long contexts can be handled with far less compute.</p>
<p><a href="/p4">See also: A different paper about caching</a></p>
<p>Our second paragraph reports the experiments and discusses <a href="/x">limitations</a> of the approach.</p>
</main></body></html>"""

    def test_only_the_title_and_the_text_below_it_are_extracted(self):
        title, content, extra = rss.extract_html(
            self.PAPER_PAGE, "Sparse Attention for Long Contexts"
        )
        self.assertEqual([b["type"] for b in extra["blocks"]], ["p", "p"])
        self.assertTrue(
            extra["blocks"][0]["text"].startswith("We study sparse attention")
        )
        for junk in ("Another paper", "Yet another", "Related paper", "See also"):
            self.assertNotIn(junk, content)
        self.assertEqual(content, "\n".join(b["text"] for b in extra["blocks"]))

    def test_inline_links_inside_a_paragraph_stay(self):
        _, content, _ = rss.extract_html(
            self.PAPER_PAGE, "Sparse Attention for Long Contexts"
        )
        self.assertIn("discusses limitations of the approach", content)

    def test_link_only_blocks_are_dropped_even_without_a_title_to_anchor_on(self):
        page = (
            "<main><p><a href='/a'>Related paper one</a></p>"
            "<p>" + "A real paragraph of the article. " * 3 + "</p></main>"
        )
        _, content, extra = rss.extract_html(page, "No matching heading")
        self.assertEqual(len(extra["blocks"]), 1)
        self.assertNotIn("Related", content)

    def test_text_above_an_unmatched_heading_is_kept(self):
        page = (
            "<main><p>" + "Opening paragraph of the article. " * 3 + "</p>"
            "<h2>A section</h2><p>" + "More text. " * 8 + "</p></main>"
        )
        _, _, extra = rss.extract_html(page, "Some Other Title")
        self.assertEqual([b["type"] for b in extra["blocks"]], ["p", "heading", "p"])

    def test_a_leading_block_that_only_repeats_the_site_name_is_dropped(self):
        page = (
            '<html><head><meta property="og:site_name" content="Example News"></head><body><main>'
            "<p>Example News</p><p>"
            + "Real article text. " * 5
            + "</p></main></body></html>"
        )
        _, _, extra = rss.extract_html(page, "t")
        self.assertEqual(len(extra["blocks"]), 1)
        self.assertTrue(extra["blocks"][0]["text"].startswith("Real article"))

    def test_pdf_text_is_joined_into_paragraphs(self):
        blocks = rss.blocks_from_text(
            "A wrapped para-\ngraph that goes on\nover lines.\n\nSecond one."
        )
        self.assertEqual(
            [b["text"] for b in blocks],
            ["A wrapped paragraph that goes on over lines.", "Second one."],
        )

    def test_block_count_is_capped(self):
        page = (
            "<main>"
            + "".join("<p>paragraph %d</p>" % i for i in range(rss.MAX_BLOCKS + 50))
            + "</main>"
        )
        _, _, extra = rss.extract_html(page, "t")
        self.assertEqual(len(extra["blocks"]), rss.MAX_BLOCKS)


class StoreTests(Base):
    def test_article_command_returns_readable_content_for_a_saved_post(self):
        state = self.ok("add-feed", self.base + "/rss.xml")
        post = next(p for p in state["posts"] if p["link"].endswith("/a"))
        article = self.ok("article", post["id"])
        self.assertEqual(article["id"], post["id"])
        self.assertEqual(article["title"], "Readable Paper | Example")
        self.assertEqual(article["url"], self.base + "/a")
        self.assertIn("first paragraph of the research paper", article["content"])
        self.assertNotIn("Navigation", article["content"])

    def test_article_command_rejects_unknown_post_ids(self):
        code, result = self.run_cmd("article", "missing-post")
        self.assertEqual(code, 1)
        self.assertEqual(result["id"], "missing-post")
        self.assertIn("no longer available", result["error"])

    def test_article_command_extracts_text_from_pdf_papers_when_poppler_is_available(
        self,
    ):
        state = self.ok("add-feed", self.base + "/rss.xml")
        post = state["posts"][0]
        store = rss.load()
        saved = next(p for p in store["posts"] if p["id"] == post["id"])
        saved["link"] = self.base + "/paper.pdf"
        rss.save(store)
        with (
            mock.patch.object(rss.shutil, "which", return_value="/usr/bin/pdftotext"),
            mock.patch.object(
                rss.subprocess,
                "run",
                return_value=SimpleNamespace(
                    returncode=0,
                    stdout=b"Extracted paper body with enough readable text to display in the reader.",
                    stderr=b"",
                ),
            ),
        ):
            article = self.ok("article", post["id"])
        self.assertIn("Extracted paper body", article["content"])

    def test_article_uses_lightpanda_when_installed(self):
        rendered = (
            "<html><head><title>Rendered by JS</title></head><body><main>"
            "<p>Text that only exists after the page's scripts have run in the browser.</p>"
            "</main></body></html>"
        )
        args = self.fake_lightpanda(rendered)
        post = self.first_post()
        article = self.ok("article", post["id"])
        self.assertEqual(article["engine"], "lightpanda")
        self.assertEqual(article["title"], "Rendered by JS")
        self.assertIn("only exists after the page's scripts", article["content"])
        self.assertEqual(article["url"], post["link"])
        self.assertEqual(args.read_text().split(), ["fetch", "--dump", post["link"]])
        self.assertNotIn(
            "/a", [path for path, _ in Handler.hits]
        )  # no direct fetch was needed

    def test_article_answer_carries_blocks_for_the_reader(self):
        post = self.first_post()
        article = self.ok("article", post["id"])
        # The page's <h1> only repeats its title, so the reader gets the paragraphs.
        self.assertEqual([b["type"] for b in article["blocks"]], ["p", "p"])
        self.assertIn(
            "first paragraph of the research paper", article["blocks"][0]["text"]
        )
        self.assertEqual(article["minutes"], 1)
        for key in ("image", "author", "site"):
            self.assertIn(key, article)

    def test_article_falls_back_to_direct_fetch_when_lightpanda_is_missing(self):
        post = self.first_post()
        article = self.ok("article", post["id"])
        self.assertEqual(article["engine"], "direct")
        self.assertIn("not installed", article["note"])
        self.assertIn("first paragraph of the research paper", article["content"])

    def test_article_falls_back_when_lightpanda_fails_or_finds_no_text(self):
        post = self.first_post()
        self.fake_lightpanda("", code=1)
        article = self.ok("article", post["id"])
        self.assertEqual(article["engine"], "direct")
        self.assertIn("first paragraph of the research paper", article["content"])
        self.fake_lightpanda("<html><body><p>Too short</p></body></html>")
        article = self.ok("article", post["id"])
        self.assertEqual(article["engine"], "direct")
        self.assertIn("no readable text", article["note"])

    def test_article_skips_lightpanda_when_switched_off(self):
        args = self.fake_lightpanda(
            "<html><body><main>" + "x " * 50 + "</main></body></html>"
        )
        post = self.first_post()
        self.assertFalse(
            self.ok("set", "useLightpanda", "false")["settings"]["useLightpanda"]
        )
        article = self.ok("article", post["id"])
        self.assertEqual(article["engine"], "direct")
        self.assertFalse(args.exists())
        self.assertTrue(
            self.ok("set", "useLightpanda", "true")["settings"]["useLightpanda"]
        )

    def test_pdf_links_never_go_through_lightpanda(self):
        args = self.fake_lightpanda(
            "<html><body><main>" + "x " * 50 + "</main></body></html>"
        )
        post = self.first_post()
        store = rss.load()
        next(p for p in store["posts"] if p["id"] == post["id"])["link"] = (
            self.base + "/paper.pdf"
        )
        rss.save(store)
        with (
            mock.patch.object(rss.shutil, "which", return_value="/usr/bin/pdftotext"),
            mock.patch.object(
                rss,
                "fetch",
                return_value=(b"%PDF-1.4", self.base + "/paper.pdf", SimpleNamespace()),
            ),
            mock.patch.object(
                rss.subprocess,
                "run",
                return_value=SimpleNamespace(
                    returncode=0,
                    stdout=b"Extracted paper body with enough readable text to display.",
                    stderr=b"",
                ),
            ),
        ):
            article = self.ok("article", post["id"])
        self.assertEqual(article["engine"], "direct")
        self.assertFalse(args.exists())

    def test_add_feed_by_page_discovers_feed_and_icon(self):
        data = self.ok("add-feed", self.base + "/")
        feed = data["feeds"][0]
        self.assertEqual(feed["title"], "Example & News")
        self.assertTrue(feed["url"].endswith("/rss.xml"))
        self.assertTrue(feed["icon"].endswith(".png"))
        self.assertTrue(Path(feed["icon"]).exists())
        self.assertEqual(len(data["posts"]), 3)
        self.assertTrue(all(not p["read"] for p in data["posts"]))

    def test_feed_icon_uses_disk_cache_without_refetching(self):
        data = self.ok("add-feed", self.base + "/")
        feed = data["feeds"][0]
        before = len(Handler.hits)
        again = rss.fetch_icon(feed["id"], self.base + "/")
        self.assertEqual(again, feed["icon"])
        self.assertEqual(len(Handler.hits), before)

    def test_feed_icon_miss_is_negative_cached(self):
        feed_id = "miss123456"
        site = self.base + "/missing"
        self.assertEqual(rss.fetch_icon(feed_id, site), "")
        before = len(Handler.hits)
        self.assertEqual(rss.fetch_icon(feed_id, site), "")
        self.assertEqual(len(Handler.hits), before)
        self.assertTrue((rss.CACHE_DIR / (feed_id + ".missing")).is_file())

    def test_duplicate_and_bad_addresses(self):
        self.ok("add-feed", self.base + "/rss.xml")
        code, data = self.run_cmd("add-feed", self.base + "/rss.xml")
        self.assertEqual((code, data["error"]), (1, "That feed is already added"))
        for bad, why in (
            ("file:///etc/passwd", "not a web address"),
            (self.base + "/missing", "HTTP 404"),
            (self.base + "/broken.xml", "Not a valid feed"),
        ):
            code, data = self.run_cmd("add-feed", bad)
            self.assertEqual(code, 1)
            self.assertIn(why.lower(), data["error"].lower())

    def test_redirect_to_file_is_refused(self):
        code, data = self.run_cmd("add-feed", self.base + "/redirect-file")
        self.assertEqual(code, 1)

    def test_oversized_feed_is_refused(self):
        code, data = self.run_cmd("add-feed", self.base + "/big")
        self.assertEqual((code, data["error"]), (1, "The feed is too large"))

    def test_posts_sorted_newest_first_with_stable_ids(self):
        self.ok("add-feed", self.base + "/rss.xml")
        first = self.ok("refresh")
        again = self.ok("refresh")
        self.assertEqual(
            [p["id"] for p in first["posts"]], [p["id"] for p in again["posts"]]
        )
        self.assertEqual(len(again["posts"]), 3)
        dates = [p["date"] for p in again["posts"]]
        self.assertEqual(dates, sorted(dates, reverse=True))

    def test_read_state_survives_refresh(self):
        data = self.ok("add-feed", self.base + "/rss.xml")
        pid = data["posts"][0]["id"]
        data = self.ok("read", pid)
        self.assertTrue(next(p for p in data["posts"] if p["id"] == pid)["read"])
        data = self.ok("refresh")
        self.assertTrue(next(p for p in data["posts"] if p["id"] == pid)["read"])
        data = self.ok("unread", pid)
        self.assertFalse(next(p for p in data["posts"] if p["id"] == pid)["read"])

    def test_conditional_get_uses_etag(self):
        self.ok("add-feed", self.base + "/etag.xml")
        Handler.hits.clear()
        data = self.ok("refresh")
        self.assertIn(("/etag.xml", '"v1"'), Handler.hits)
        self.assertEqual(len(data["posts"]), 3)
        self.assertEqual(data["feeds"][0]["error"], "")

    def test_failed_feed_keeps_posts_and_shows_error(self):
        data = self.ok("add-feed", self.base + "/rss.xml")
        store = rss.load()
        store["feeds"][0]["url"] = self.base + "/missing"
        rss.save(store)
        data = self.ok("refresh")
        self.assertEqual(data["feeds"][0]["error"], "HTTP 404")
        self.assertEqual(len(data["posts"]), 3)

    def test_per_feed_limit_drops_oldest(self):
        self.ok("add-feed", self.base + "/rss.xml")
        self.ok("set", "maxPerFeed", "10")
        store = rss.load()
        feed = store["feeds"][0]
        rss.merge_posts(
            store,
            feed,
            [
                {"guid": "g%d" % i, "title": "t%d" % i, "link": "", "date": 1000 + i}
                for i in range(20)
            ],
            rss.now_ms(),
        )
        self.assertEqual(len(store["posts"]), 10)

    def test_remove_feed_removes_posts_and_icon(self):
        data = self.ok("add-feed", self.base + "/")
        icon = Path(data["feeds"][0]["icon"])
        data = self.ok("remove-feed", data["feeds"][0]["id"])
        self.assertEqual((data["feeds"], data["posts"]), ([], []))
        self.assertFalse(icon.exists())


class PodcastTests(Base):
    def add_podcast(self):
        state = self.ok("add-feed", self.base + "/podcast.xml")
        return state, next(p for p in state["posts"] if p["title"] == "Episode One")

    def test_add_podcast_feed_and_open_episode_in_podcast_engine(self):
        state, post = self.add_podcast()
        self.assertEqual(post["audio"], self.base + "/audio/ep1.mp3")
        self.assertEqual(post["audioType"], "audio/mpeg")
        self.assertEqual(post["duration"], 125)
        self.assertEqual(post["summary"], "First episode summary.")
        self.assertEqual(post["image"], self.base + "/cover.jpg")
        article = self.ok("article", post["id"])
        self.assertEqual(article["engine"], "podcast")
        self.assertEqual(article["audio"], post["audio"])
        self.assertEqual(article["audioType"], "audio/mpeg")
        self.assertEqual(article["duration"], 125)
        self.assertEqual(article["image"], self.base + "/cover.jpg")
        self.assertIn("First episode summary", article["content"])
        self.assertEqual(article["blocks"][0]["text"], "First episode summary.")
        self.assertEqual(article["author"], "Example Podcast")
        # An episode with no web link still opens in the podcast player.
        store = rss.load()
        other = next(p for p in store["posts"] if p["title"] == "Episode Two")
        self.assertEqual(other["link"], "")
        second = self.ok("article", other["id"])
        self.assertEqual(second["engine"], "podcast")
        self.assertEqual(second["url"], self.base + "/audio/ep2.m4a")

    def test_apple_podcast_link_resolves_through_itunes_lookup(self):
        os.environ["QS_ITUNES_API"] = self.base + "/itunes"
        url = "https://podcasts.apple.com/us/podcast/the-daily/id1200361736?i=1000123"
        state = self.ok("add-feed", url)
        self.assertEqual(state["feeds"][0]["url"], self.base + "/podcast.xml")
        self.assertEqual(state["feeds"][0]["title"], "Example Podcast")
        self.assertTrue(
            any(
                path.startswith("/itunes/lookup")
                and "id=1200361736" in path
                and "entity=podcast" in path
                for path, _ in Handler.hits
            )
        )

    def test_apple_episode_lookup_is_used_as_a_fallback(self):
        os.environ["QS_ITUNES_API"] = self.base + "/itunes"
        state = self.ok(
            "add-feed", "https://podcasts.apple.com/gb/podcast/show/id222"
        )
        self.assertEqual(state["feeds"][0]["url"], self.base + "/podcast.xml")
        self.assertTrue(any("entity=podcastEpisode" in path for path, _ in Handler.hits))

    def test_apple_lookup_errors_are_reported(self):
        os.environ["QS_ITUNES_API"] = self.base + "/itunes"
        code, data = self.run_cmd(
            "add-feed", "https://podcasts.apple.com/us/podcast/show/id999"
        )
        self.assertEqual(code, 1)
        self.assertIn("RSS feed", data["error"])
        code, data = self.run_cmd(
            "add-feed", "https://podcasts.apple.com/us/podcast/name"
        )
        self.assertEqual(code, 1)
        self.assertIn("show id", data["error"])

    def test_castbox_channel_link_resolves_to_rss(self):
        os.environ["QS_CB_API"] = self.base + "/castbox"
        state = self.ok("add-feed", "https://castbox.fm/channel/id6314682")
        self.assertEqual(state["feeds"][0]["url"], self.base + "/podcast.xml")
        self.assertTrue(
            any(
                path.startswith("/castbox/data/channel/v3?")
                and "cid=6314682" in path
                and "web=1" in path
                and "n=" in path
                for path, _ in Handler.hits
            )
        )

    def test_castbox_episode_links_resolve_to_the_channel_rss(self):
        os.environ["QS_CB_API"] = self.base + "/castbox"
        Handler.hits.clear()
        state = self.ok(
            "add-feed", "https://castbox.fm/episode/id6314682-id1040667817"
        )
        self.assertEqual(state["feeds"][0]["url"], self.base + "/podcast.xml")
        self.assertTrue(
            any(
                path.startswith("/castbox/data/channel/v3?")
                and "cid=6314682" in path
                for path, _ in Handler.hits
            )
        )
        self.ok("remove-feed", state["feeds"][0]["id"])
        Handler.hits.clear()
        state = self.ok("add-feed", "https://castbox.fm/?eid=1040667817")
        self.assertEqual(state["feeds"][0]["url"], self.base + "/podcast.xml")
        self.assertTrue(
            any(
                path.startswith("/castbox/data/episode/v4?")
                and "eid=1040667817" in path
                for path, _ in Handler.hits
            )
        )

    def test_castbox_api_errors_and_missing_rss_are_reported(self):
        os.environ["QS_CB_API"] = self.base + "/castbox"
        code, data = self.run_cmd(
            "add-feed", "https://castbox.fm/channel/id500"
        )
        self.assertEqual(code, 1)
        self.assertIn("Castbox API error: Not found", data["error"])
        code, data = self.run_cmd(
            "add-feed", "https://castbox.fm/channel/id600"
        )
        self.assertEqual(code, 1)
        self.assertIn("no RSS feed", data["error"])
        code, data = self.run_cmd("add-feed", "https://castbox.fm/")
        self.assertEqual(code, 1)
        self.assertIn("no channel or episode id", data["error"])


class GroupTests(Base):
    def test_read_many_marks_only_the_given_posts(self):
        data = self.ok("add-feed", self.base + "/rss.xml")
        ids = [p["id"] for p in data["posts"]]
        self.assertGreaterEqual(len(ids), 3)
        data = self.ok("read-many", ids[0], ids[1], "no-such-post")
        read = {p["id"]: p["read"] for p in data["posts"]}
        self.assertTrue(read[ids[0]] and read[ids[1]])
        self.assertFalse(read[ids[2]])
        self.assertEqual(self.run_cmd("read-many")[0], 1)

    def test_groups_filtering_and_read_all_scopes(self):
        self.ok("add-group", "News")
        data = self.ok("add-group", "فارسی")
        news, fa = data["groups"]
        self.assertEqual(fa["name"], "فارسی")
        a = self.ok("add-feed", self.base + "/rss.xml", news["id"])["feeds"][0]
        b = self.ok("add-feed", self.base + "/atom.xml")["feeds"][1]
        self.assertEqual((a["group"], b["group"]), (news["id"], ""))

        data = self.ok("read-all", "group:" + news["id"])
        read = {p["feed"]: p["read"] for p in data["posts"]}
        self.assertTrue(read[a["id"]])
        self.assertFalse(read[b["id"]])
        data = self.ok("read-all", "none")
        self.assertTrue(all(p["read"] for p in data["posts"]))
        self.ok("unread", data["posts"][0]["id"])
        data = self.ok("read-all", "all")
        self.assertTrue(all(p["read"] for p in data["posts"]))

    def test_move_rename_and_delete_group_keeps_feeds(self):
        gid = self.ok("add-group", "Tech")["groups"][0]["id"]
        fid = self.ok("add-feed", self.base + "/rss.xml")["feeds"][0]["id"]
        data = self.ok("move-feed", fid, gid)
        self.assertEqual(data["feeds"][0]["group"], gid)
        data = self.ok("rename-group", gid, "Technology")
        self.assertEqual(data["groups"][0]["name"], "Technology")
        data = self.ok("remove-group", gid)
        self.assertEqual((data["groups"], data["feeds"][0]["group"]), ([], ""))
        code, data = self.run_cmd("move-feed", fid, "nope")
        self.assertEqual(code, 1)

    def test_group_names_are_unique_and_required(self):
        self.ok("add-group", "News")
        self.assertEqual(self.run_cmd("add-group", "news")[0], 1)
        self.assertEqual(self.run_cmd("add-group", "   ")[0], 1)

    def test_custom_feed_title_is_kept_on_refresh(self):
        fid = self.ok("add-feed", self.base + "/rss.xml")["feeds"][0]["id"]
        self.ok("rename-feed", fid, "My name")
        self.assertEqual(self.ok("refresh")["feeds"][0]["title"], "My name")
        self.ok("rename-feed", fid, "")
        self.assertEqual(self.ok("refresh")["feeds"][0]["title"], "Example & News")

    def test_last_group_resets_when_group_removed(self):
        gid = self.ok("add-group", "A")["groups"][0]["id"]
        self.ok("set", "lastGroup", gid)
        data = self.ok("remove-group", gid)
        self.assertEqual(data["settings"]["lastGroup"], "")


class AutoReadTests(Base):
    def seed(self, hours_old):
        self.ok("add-feed", self.base + "/rss.xml")
        store = rss.load()
        for i, post in enumerate(store["posts"]):
            post["seen"] = rss.now_ms() - int(hours_old[i] * 3600 * 1000)
        rss.save(store)

    def test_old_unread_posts_are_marked_read(self):
        self.seed([1, 30, 80])
        data = self.ok("set", "autoReadHours", "24")
        flags = sorted((p["seen"], p["read"]) for p in data["posts"])
        self.assertEqual([r for _, r in flags], [True, True, False])

    def test_off_by_default_and_with_zero(self):
        self.seed([500, 500, 500])
        self.assertTrue(all(not p["read"] for p in self.ok("sweep")["posts"]))
        self.ok("set", "autoReadHours", "24")
        self.assertTrue(all(p["read"] for p in self.ok("sweep")["posts"]))
        self.ok("set", "autoReadHours", "0")

    def test_state_command_also_sweeps(self):
        self.seed([100, 100, 100])
        self.ok("set", "autoReadHours", "48")
        store = rss.load()
        for post in store["posts"]:
            post["read"] = False
            post["seen"] = rss.now_ms() - 50 * 3600 * 1000
        rss.save(store)
        self.assertTrue(all(p["read"] for p in self.ok("state")["posts"]))

    def test_marking_unread_restarts_the_clock(self):
        self.seed([100, 100, 100])
        self.ok("set", "autoReadHours", "48")
        pid = self.ok("state")["posts"][0]["id"]
        data = self.ok("unread", pid)
        self.assertFalse(next(p for p in data["posts"] if p["id"] == pid)["read"])

    def test_new_posts_are_not_swept_immediately(self):
        self.ok("set", "autoReadHours", "1")
        data = self.ok("add-feed", self.base + "/rss.xml")
        self.assertTrue(all(not p["read"] for p in data["posts"]))


class SettingsTests(Base):
    def test_limits_booleans_and_unknown_keys(self):
        self.assertEqual(
            self.ok("set", "refreshMinutes", "1")["settings"]["refreshMinutes"], 1
        )
        self.assertEqual(
            self.ok("set", "autoReadHours", "-5")["settings"]["autoReadHours"], 0
        )
        self.assertEqual(
            self.ok("set", "refreshMinutes", "abc")["settings"]["refreshMinutes"], 1
        )
        self.assertEqual(
            self.ok("set", "refreshMinutes", "0")["settings"]["refreshMinutes"], 0
        )
        self.assertTrue(self.ok("set", "unreadOnly", "true")["settings"]["unreadOnly"])
        self.assertFalse(
            self.ok("set", "unreadOnly", "false")["settings"]["unreadOnly"]
        )
        self.assertFalse(self.ok("state")["settings"].get("markOnScroll", False))
        self.assertTrue(
            self.ok("set", "markOnScroll", "true")["settings"]["markOnScroll"]
        )
        self.assertFalse(
            self.ok("set", "markOnScroll", "false")["settings"]["markOnScroll"]
        )
        self.assertEqual(self.ok("state")["settings"].get("readerSize", 2), 2)
        self.assertEqual(self.ok("set", "readerSize", "9")["settings"]["readerSize"], 4)
        self.assertEqual(
            self.ok("set", "readerSize", "-3")["settings"]["readerSize"], 0
        )
        self.assertFalse(
            self.ok("set", "readerImages", "false")["settings"]["readerImages"]
        )
        self.assertEqual(self.run_cmd("set", "nope", "1")[0], 1)
        self.assertEqual(self.run_cmd("bogus")[0], 1)
        self.assertEqual(self.run_cmd("read")[0], 1)

    def test_auto_refresh_setting_defaults_on_and_can_be_toggled(self):
        self.assertTrue(self.ok("state")["settings"]["autoRefresh"])
        self.assertFalse(
            self.ok("set", "autoRefresh", "false")["settings"]["autoRefresh"]
        )
        self.assertFalse(self.ok("state")["settings"]["autoRefresh"])
        self.assertTrue(
            self.ok("set", "autoRefresh", "true")["settings"]["autoRefresh"]
        )

    def test_corrupt_store_is_replaced_not_fatal(self):
        rss.STATE_DIR.mkdir(parents=True)
        rss.STORE.write_text("{not json")
        self.assertEqual(self.ok("state")["feeds"], [])
        rss.STORE.write_text(json.dumps({"feeds": "x", "posts": [1, {"id": "p"}]}))
        self.assertEqual(self.ok("state")["feeds"], [])


X_PROFILE = """<!DOCTYPE html><html><head></head><body>
<script id="__NEXT_DATA__" type="application/json">{payload}</script>
</body></html>"""

X_MISSING = """<html><body><script id="__NEXT_DATA__" type="application/json">
{"props":{"pageProps":{"contextProvider":{"hasResults":false},"timeline":{"entries":[]}}}}
</script></body></html>"""


def x_html(tweets, has_results=True):
    entries = []
    for tweet in tweets:
        entries.append({"type": "tweet", "content": {"tweet": tweet}})
    payload = {
        "props": {
            "pageProps": {
                "contextProvider": {"hasResults": has_results},
                "timeline": {"entries": entries},
            }
        }
    }
    return X_PROFILE.format(payload=json.dumps(payload))


def x_tweet(
    tid, text, date="Wed Sep 11 19:31:57 +0000 2024", user="DemoUser", name="Demo User"
):
    return {
        "id_str": tid,
        "full_text": text,
        "created_at": date,
        "permalink": "/" + user + "/status/" + tid,
        "user": {
            "name": name,
            "screen_name": user,
            "profile_image_url_https": "https://pbs.twimg.com/profile_images/1/a_normal.jpg",
        },
    }


class XTests(Base):
    def test_x_handle_inputs(self):
        for value, handle in (
            ("@jack", "jack"),
            ("x.com/jack", "jack"),
            ("https://twitter.com/jack", "jack"),
            ("https://mobile.x.com/jack/status/123", "jack"),
            ("https://x.com/jack/", "jack"),
        ):
            self.assertEqual(rss.x_handle_from_input(value), handle, value)
        for value in ("jack", "example.com", "https://x.com/home", "@bad-name", ""):
            self.assertIsNone(rss.x_handle_from_input(value), value)

    def test_parse_public_timeline_as_posts(self):
        page = x_html(
            [
                x_tweet(
                    "123",
                    "Hello &amp; world\nSecond line",
                    date="Wed Sep 11 19:31:57 +0000 2024",
                ),
                {"type": "cursor", "content": {}},
            ]
        ).encode()
        title, site, posts, avatar = rss.parse_x_timeline(page, "demouser")
        self.assertEqual(title, "Demo User (@DemoUser)")
        self.assertEqual(site, "https://x.com/DemoUser")
        self.assertTrue(avatar.endswith("_normal.jpg"))
        self.assertEqual(len(posts), 1)
        post = posts[0]
        self.assertEqual(post["guid"], "123")
        self.assertEqual(post["link"], "https://x.com/DemoUser/status/123")
        self.assertEqual(post["title"], "Hello & world Second line")
        self.assertEqual(post["content"], "Hello & world\nSecond line")
        self.assertEqual(post["date"], 1726083117000)

    def test_private_or_missing_public_account_is_rejected(self):
        with self.assertRaises(rss.FeedError) as caught:
            rss.parse_x_timeline(X_MISSING.encode(), "nobody")
        self.assertIn("No public X account", str(caught.exception))

    def fake_x_fetch(self, timeline_html):
        def get(url, headers=None, limit=None, truncate=False):
            if "syndication.twitter.com" in url:
                return timeline_html.encode(), url, {}
            if "pbs.twimg.com" in url:
                return PNG, url, {}
            raise rss.FeedError("Unexpected URL " + url)

        return get

    def test_add_x_account_saves_tweets_avatar_and_reader_content(self):
        page = x_html([x_tweet("123", "Hello &amp; world\nSecond line")])
        with mock.patch.object(rss, "fetch", side_effect=self.fake_x_fetch(page)):
            data = self.ok("add-feed", "@DemoUser")
        feed = data["feeds"][0]
        self.assertEqual(feed["kind"], "x")
        self.assertEqual(feed["handle"], "DemoUser")
        self.assertEqual(feed["url"], "https://x.com/DemoUser")
        self.assertEqual(feed["title"], "Demo User (@DemoUser)")
        self.assertTrue(Path(feed["icon"]).exists())
        self.assertEqual(len(data["posts"]), 1)
        post = data["posts"][0]
        self.assertEqual(post["content"], "Hello & world\nSecond line")
        article = self.ok("article", post["id"])
        self.assertEqual(article["engine"], "post")
        self.assertIn("Hello & world", article["content"])
        self.assertEqual(article["blocks"][0]["text"], "Hello & world Second line")

    def test_duplicate_x_handle_is_case_insensitive(self):
        page = x_html([x_tweet("123", "One")])
        with mock.patch.object(rss, "fetch", side_effect=self.fake_x_fetch(page)):
            self.ok("add-feed", "@DemoUser")
            code, data = self.run_cmd("add-feed", "https://x.com/demouser")
        self.assertEqual(code, 1)
        self.assertEqual(data["error"], "That feed is already added")

    def test_missing_x_account_reports_error_on_add(self):
        with mock.patch.object(rss, "fetch", side_effect=self.fake_x_fetch(X_MISSING)):
            code, data = self.run_cmd("add-feed", "@nobody")
        self.assertEqual(code, 1)
        self.assertIn("No public X account", data["error"])

    def test_refresh_x_account_adds_new_tweet_and_restores_avatar(self):
        first = x_html([x_tweet("123", "First tweet")])
        with mock.patch.object(rss, "fetch", side_effect=self.fake_x_fetch(first)):
            data = self.ok("add-feed", "@DemoUser")
        store = rss.load()
        icon = Path(store["feeds"][0]["icon"])
        icon.unlink()
        store["feeds"][0]["icon"] = ""
        store["feeds"][0]["xChecked"] = rss.now_ms() - rss.X_MIN_INTERVAL_MS - 1
        rss.save(store)
        second = x_html(
            [
                x_tweet("124", "Newer tweet", date="Thu Sep 12 19:31:57 +0000 2024"),
                x_tweet("123", "First tweet"),
            ]
        )
        with mock.patch.object(rss, "fetch", side_effect=self.fake_x_fetch(second)):
            refreshed = self.ok("refresh")
        self.assertEqual(len(refreshed["posts"]), 2)
        self.assertEqual(refreshed["posts"][0]["title"], "Newer tweet")
        self.assertEqual(refreshed["feeds"][0]["error"], "")
        self.assertTrue(Path(refreshed["feeds"][0]["icon"]).exists())
        # A read state survives the X refresh just like an RSS refresh.
        pid = refreshed["posts"][1]["id"]
        self.ok("read", pid)
        store = rss.load()
        store["feeds"][0]["xChecked"] = rss.now_ms() - rss.X_MIN_INTERVAL_MS - 1
        rss.save(store)
        with mock.patch.object(rss, "fetch", side_effect=self.fake_x_fetch(second)):
            data = self.ok("refresh")
        self.assertTrue(next(p for p in data["posts"] if p["id"] == pid)["read"])

    def test_x_refresh_is_cached_between_requests(self):
        page = x_html([x_tweet("123", "First tweet")])
        with mock.patch.object(rss, "fetch", side_effect=self.fake_x_fetch(page)):
            self.ok("add-feed", "@DemoUser")
        with mock.patch.object(
            rss,
            "fetch",
            side_effect=AssertionError("X should not be fetched again yet"),
        ):
            data = self.ok("refresh")
        self.assertEqual(len(data["posts"]), 1)
        self.assertEqual(data["feeds"][0]["error"], "")
        self.assertEqual(rss.load()["xCooldownUntil"], 0)

    def test_x_rate_limit_sets_cooldown_and_skips_until_it_expires(self):
        first = x_html([x_tweet("123", "First tweet")])
        with mock.patch.object(rss, "fetch", side_effect=self.fake_x_fetch(first)):
            self.ok("add-feed", "@DemoUser")
        store = rss.load()
        store["feeds"][0]["xChecked"] = rss.now_ms() - rss.X_MIN_INTERVAL_MS - 1
        rss.save(store)

        def rate_limited(*args, **kwargs):
            raise rss.FeedError("HTTP 429", code=429, retry_after=60)

        with mock.patch.object(rss, "fetch", side_effect=rate_limited):
            limited = self.ok("refresh")
        self.assertIn("rate-limiting", limited["feeds"][0]["error"])
        store = rss.load()
        self.assertGreater(store["xCooldownUntil"], rss.now_ms())
        cooldown = store["xCooldownUntil"]

        with mock.patch.object(
            rss, "fetch", side_effect=AssertionError("X should be cooling down")
        ) as fetch_mock:
            while_cooldown = self.ok("refresh")
        self.assertEqual(fetch_mock.call_count, 0)
        self.assertIn("rate-limiting", while_cooldown["feeds"][0]["error"])

        second = x_html(
            [
                x_tweet("124", "After cooldown", date="Thu Sep 12 19:31:57 +0000 2024"),
                x_tweet("123", "First tweet"),
            ]
        )
        store = rss.load()
        store["xCooldownUntil"] = rss.now_ms() - 1
        store["feeds"][0]["xChecked"] = rss.now_ms() - rss.X_MIN_INTERVAL_MS - 1
        rss.save(store)
        with mock.patch.object(rss, "fetch", side_effect=self.fake_x_fetch(second)):
            recovered = self.ok("refresh")
        self.assertEqual(recovered["feeds"][0]["error"], "")
        self.assertEqual(len(recovered["posts"]), 2)
        self.assertEqual(recovered["posts"][0]["title"], "After cooldown")
        self.assertNotEqual(rss.load()["xCooldownUntil"], cooldown)

    def test_x_media_photos_and_videos_are_saved_for_reader(self):
        tweet = x_tweet("200", "Look https://t.co/pic1 and https://t.co/vid1")
        tweet["extended_entities"] = {
            "media": [
                {
                    "type": "photo",
                    "media_url_https": "https://pbs.twimg.com/media/a.jpg",
                    "url": "https://t.co/pic1",
                    "original_info": {"width": 1200, "height": 800},
                },
                {
                    "type": "video",
                    "media_url_https": "https://pbs.twimg.com/thumb/v.jpg",
                    "url": "https://t.co/vid1",
                    "video_info": {
                        "aspect_ratio": [16, 9],
                        "duration_millis": 12000,
                        "variants": [
                            {
                                "content_type": "video/mp4",
                                "bitrate": 256000,
                                "url": "https://video.twimg.com/low.mp4",
                            },
                            {
                                "content_type": "video/mp4",
                                "bitrate": 2176000,
                                "url": "https://video.twimg.com/high.mp4",
                            },
                            {
                                "content_type": "application/x-mpegURL",
                                "url": "https://video.twimg.com/playlist.m3u8",
                            },
                        ],
                    },
                },
            ]
        }
        page = x_html([tweet])
        with mock.patch.object(rss, "fetch", side_effect=self.fake_x_fetch(page)):
            data = self.ok("add-feed", "@DemoUser")
        post = data["posts"][0]
        self.assertEqual(post["content"], "Look and")
        media = post["media"]
        self.assertEqual(len(media), 2)
        self.assertEqual(media[0]["type"], "photo")
        self.assertEqual(media[0]["url"], "https://pbs.twimg.com/media/a.jpg")
        self.assertEqual(media[0]["width"], 1200)
        self.assertEqual(media[0]["height"], 800)
        self.assertEqual(media[1]["type"], "video")
        self.assertEqual(media[1]["url"], "https://video.twimg.com/high.mp4")
        self.assertEqual(media[1]["poster"], "https://pbs.twimg.com/thumb/v.jpg")
        self.assertEqual(media[1]["duration"], 12000)
        article = self.ok("article", post["id"])
        self.assertEqual(article["engine"], "post")
        self.assertEqual(article["author"], "Demo User (@DemoUser)")
        self.assertEqual(len(article["media"]), 2)

    def test_old_saved_tweet_hydrates_media_when_opened(self):
        page = x_html([x_tweet("123", "Photo https://t.co/pic")])
        with mock.patch.object(rss, "fetch", side_effect=self.fake_x_fetch(page)):
            data = self.ok("add-feed", "@DemoUser")
        pid = data["posts"][0]["id"]
        store = rss.load()
        post = store["posts"][0]
        post.pop("media", None)
        post.pop("mediaChecked", None)
        rss.save(store)

        payload = {
            "tweet": {
                "media": {
                    "all": [
                        {
                            "type": "photo",
                            "url": "https://pbs.twimg.com/media/a.jpg",
                            "width": 800,
                            "height": 600,
                        }
                    ]
                }
            }
        }

        def fx_fetch(url, headers=None, limit=None, truncate=False):
            if "api.fxtwitter.com/status/123" in url:
                return json.dumps(payload).encode(), url, {}
            raise AssertionError("unexpected " + url)

        with mock.patch.object(rss, "fetch", side_effect=fx_fetch):
            article = self.ok("article", pid)
        self.assertEqual(len(article["media"]), 1)
        self.assertEqual(article["media"][0]["url"], "https://pbs.twimg.com/media/a.jpg")
        saved = rss.load()["posts"][0]
        self.assertTrue(saved["mediaChecked"])
        self.assertEqual(len(saved["media"]), 1)
        with mock.patch.object(
            rss, "fetch", side_effect=AssertionError("already checked")
        ) as fetch_mock:
            again = self.ok("article", pid)
        self.assertEqual(fetch_mock.call_count, 0)
        self.assertEqual(len(again["media"]), 1)

    def test_old_store_without_media_versions_refreshes_x_once(self):
        page = x_html([x_tweet("123", "First tweet")])
        with mock.patch.object(rss, "fetch", side_effect=self.fake_x_fetch(page)):
            self.ok("add-feed", "@DemoUser")
        store = rss.load()
        # Simulate a store saved before media support.
        store.pop("xMediaVersion", None)
        for post in store["posts"]:
            post.pop("content", None)
            post.pop("media", None)
        rss.save(store)
        media_tweet = x_tweet("123", "First tweet https://t.co/pic")
        media_tweet["entities"] = {
            "media": [
                {
                    "type": "photo",
                    "media_url_https": "https://pbs.twimg.com/media/a.jpg",
                    "url": "https://t.co/pic",
                    "original_info": {"width": 640, "height": 480},
                }
            ]
        }
        second = x_html([media_tweet])
        with mock.patch.object(rss, "fetch", side_effect=self.fake_x_fetch(second)):
            data = self.ok("refresh")
        self.assertEqual(len(data["posts"][0]["media"]), 1)
        self.assertEqual(data["posts"][0]["media"][0]["url"], "https://pbs.twimg.com/media/a.jpg")
        self.assertEqual(rss.load()["xMediaVersion"], rss.X_MEDIA_VERSION)

    def test_x_media_only_gif_tweet_opens_in_reader(self):
        tweet = x_tweet("201", "")
        tweet["extended_entities"] = {
            "media": [
                {
                    "type": "animated_gif",
                    "media_url_https": "https://pbs.twimg.com/thumb/g.jpg",
                    "video_info": {
                        "aspect_ratio": [4, 3],
                        "variants": [
                            {
                                "content_type": "video/mp4",
                                "url": "https://video.twimg.com/g.gif.mp4",
                            }
                        ],
                    },
                }
            ]
        }
        page = x_html([tweet])
        with mock.patch.object(rss, "fetch", side_effect=self.fake_x_fetch(page)):
            data = self.ok("add-feed", "@DemoUser")
        post = data["posts"][0]
        self.assertEqual(post["title"], "GIF")
        self.assertEqual(post["content"], "")
        media = post["media"]
        self.assertEqual(len(media), 1)
        self.assertEqual(media[0]["type"], "animated_gif")
        self.assertEqual(media[0]["url"], "https://video.twimg.com/g.gif.mp4")
        self.assertEqual((media[0]["width"], media[0]["height"]), (4, 3))
        article = self.ok("article", post["id"])
        self.assertEqual(article["engine"], "post")
        self.assertEqual(article["content"], "")
        self.assertEqual(len(article["media"]), 1)

    def test_adding_x_account_during_cooldown_does_not_call_x(self):
        store = rss.empty_store()
        store["xCooldownUntil"] = rss.now_ms() + 60000
        rss.save(store)
        with mock.patch.object(
            rss, "fetch", side_effect=AssertionError("should wait for cooldown")
        ):
            code, data = self.run_cmd("add-feed", "@DemoUser")
        self.assertEqual(code, 1)
        self.assertIn("rate-limiting", data["error"])


if __name__ == "__main__":
    unittest.main()
