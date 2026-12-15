#!/usr/bin/env python3
"""Find the direct media file behind a page, the way the site's own player does.

Most streaming sites do not serve media from the page address. The page is
HTML; the player asks a backend API for JSON that holds the real CDN links.
A resolver here does the same: it calls that API with the headers of the
official client and lists the download links, best quality first.

It does not guess which link works. For every link it writes several yt-dlp
info files ("attempts"), each with a different set of request headers, and
download.sh feeds them to `yt-dlp --load-info-json` one after another until a
real download succeeds. The first attempt for a link sends no extra headers at
all, exactly like `yt-dlp <direct url>` does; the later ones add a Referer or
the app's User-Agent, which some media servers want and others refuse.

usage: resolve.py --out-dir DIR [--kind audio|video] [--url PAGE] [--site HOME]
                  [--query "artist title"]

  --url    the page of the track, when the player reports one
  --site   the address the player reported when it names no track (a site's
           home page); only its host is used, to pick the resolver
  --query  "artist title", used to find the track on the site's own search
           when the page address does not name it

Writes DIR/attempt-001.json, attempt-002.json, ... in the order to try.

exit codes
  0  at least one attempt was written
  1  the site is known, but its media could not be found (ERROR: ... on stderr)
  2  no resolver handles this address; the caller should let yt-dlp try

stdout: QSPHASE|<text> lines, which the widget shows as progress.

Adding a site: write a class like RadioJavan (hosts + resolve()), append it to
RESOLVERS. The API address can be overridden with QS_RJ_API (tests, or when the
site moves it). Requests go through curl when it is installed, like the shell
scripts people use for these sites; QS_HTTP=urllib forces Python's own client.
"""

from __future__ import annotations

import argparse
import gzip
import json
import os
import re
import shutil
import subprocess
import sys
import unicodedata
import urllib.error
import urllib.parse
import urllib.request
from dataclasses import dataclass
from urllib.parse import urlparse

TIMEOUT = 20
MAX_ATTEMPTS = 15
BROWSER_UA = "Mozilla/5.0 (X11; Linux x86_64; rv:128.0) Gecko/20100101 Firefox/128.0"


class Failed(Exception):
    """The site is handled here, but no downloadable media was found."""


@dataclass
class Request:
    url: str
    site: str
    query: str
    kind: str


def phase(text: str) -> None:
    print(f"QSPHASE|{text}", flush=True)


# ---- http ---------------------------------------------------------------

def fetch(url: str, headers: dict | None = None, method: str = "GET") -> tuple[int, str, bytes]:
    """(status, content type, body). HTTP error statuses are returned, not raised."""
    host = urlparse(url).hostname
    if shutil.which("curl") and os.environ.get("QS_HTTP") != "urllib":
        cmd = ["curl", "-sS", "-L", "--max-time", str(TIMEOUT), "--compressed",
               "-w", "\n%{http_code}\t%{content_type}"]
        if method == "POST":
            cmd += ["-X", "POST", "--data", ""]
        for k, v in (headers or {}).items():
            cmd += ["-H", f"{k}: {v}"]
        cmd.append(url)
        try:
            p = subprocess.run(cmd, capture_output=True, timeout=TIMEOUT + 5)
        except subprocess.TimeoutExpired:
            raise Failed(f"cannot reach {host}: timed out") from None
        if p.returncode != 0:
            why = p.stderr.decode("utf-8", "replace").strip().splitlines()
            raise Failed(f"cannot reach {host}: {why[-1] if why else 'curl failed'}")
        body, _, tail = p.stdout.rpartition(b"\n")
        code, _, ctype = tail.decode("ascii", "replace").partition("\t")
        return int(code or 0), ctype, body

    req = urllib.request.Request(url, method=method, headers=headers or {},
                                 data=b"" if method == "POST" else None)
    try:
        with urllib.request.urlopen(req, timeout=TIMEOUT) as r:
            body = r.read()
            if r.headers.get("Content-Encoding") == "gzip":
                body = gzip.decompress(body)
            return r.status, r.headers.get("Content-Type", ""), body
    except urllib.error.HTTPError as e:
        return e.code, e.headers.get("Content-Type", "") if e.headers else "", b""
    except (urllib.error.URLError, TimeoutError, OSError) as e:
        raise Failed(f"cannot reach {host}: {getattr(e, 'reason', e)}") from None


# ---- matching "artist title" against search results -----------------------

_NOISE = {"feat", "ft", "featuring"}


def tokens(text: str) -> set[str]:
    text = unicodedata.normalize("NFKC", str(text or "")).casefold()
    return {w for w in re.findall(r"\w+", text) if w not in _NOISE}


def score(query: set[str], candidate: set[str]) -> float:
    """1.0 for the same words. A query that only lacks the artist still counts,
    but never as much as an exact match."""
    if not query or not candidate:
        return 0.0
    common = len(query & candidate)
    jaccard = common / len(query | candidate)
    return max(jaccard, 0.9 * common / len(query))


def best_match(query: str, results: list[tuple[str, dict]]) -> tuple[str, dict] | None:
    """The (type, result) that is the same track as `query`, or None when nothing
    is close enough or several are equally close."""
    q = tokens(query)

    def words(r: dict) -> set[str]:
        artist = r.get("artist") or r.get("podcast_artist") or ""
        return tokens(f"{artist} {r.get('song') or r.get('name') or r.get('title') or ''}")

    scored = sorted(((score(q, words(r)), kind, r) for kind, r in results if r.get("permlink")),
                    key=lambda s: -s[0])
    if not scored or scored[0][0] < 0.85:
        return None
    # Several near-equal fuzzy matches means the query is too vague to trust.
    if scored[0][0] < 1.0 and len(scored) > 1 and scored[1][0] > scored[0][0] - 0.05:
        return None
    return scored[0][1], scored[0][2]


def extension(url: str, audio: bool) -> str:
    path = urlparse(url).path.lower()
    if path.endswith(".m3u8"):
        return "m4a" if audio else "mp4"
    suffix = os.path.splitext(path)[1].lstrip(".")
    if suffix in {"mp3", "m4a", "aac", "mp4", "webm", "ogg", "opus", "flac", "wav"}:
        return suffix
    return "mp3" if audio else "mp4"


# ---- Radio Javan ----------------------------------------------------------

class RadioJavan:
    """play.radiojavan.com and radiojavan.com: songs, videos and podcasts.

    The site is a single-page app. Its JSON API (the one the desktop app uses)
    answers GET <api>/<type>?id=<permlink> with the media links:
      hq_link / link / lq_link    direct files (m4a or mp3 for audio, mp4 for video)
      hq_hls / hls_link / lq_hls  HLS playlists, as a last resort
    and the names: song or name or title, artist or podcast_artist.
    """

    name = "Radio Javan"
    hosts = ("radiojavan.com",)

    api = os.environ.get("QS_RJ_API", "https://rj-deskcloud.com/api2/{}")
    # Old web endpoint, tried for songs after the API's own links:
    # POST /mp3s/mp3_host?id=<permlink> -> {"host": ...}; file at <host>/media/mp3/...
    legacy = os.environ.get("QS_RJ_LEGACY", "https://www.radiojavan.com")
    site = "https://play.radiojavan.com/"

    desktop_ua = ("Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 "
                  "(KHTML, like Gecko) RadioJavan/5.2.0 Chrome/130.0.6723.118 "
                  "Electron/33.2.0 Safari/537.36")

    # How the API is asked, in order. The first is the minimal request that is
    # known to work (Accept + the desktop app's User-Agent); the second is the
    # full set the app itself sends, for when the first is refused.
    api_headers = (
        {"Accept": "application/json", "User-Agent": desktop_ua},
        {"Accept": "application/json, text/plain, */*", "Accept-Language": "en-US",
         "x-rj-user-agent": "Radio Javan/5.2.0 (Desktop) com.radioJavan.rj.desktop",
         "User-Agent": desktop_ua},
    )
    # How a media file is asked for, in order. Plain means no extra headers,
    # which is what `yt-dlp <direct url>` sends. Some media servers insist on a
    # Referer from the site or on the app's User-Agent, so those follow.
    media_profiles = (
        ("plain", {}),
        ("site", {"Referer": site, "User-Agent": BROWSER_UA}),
        ("app", {"User-Agent": desktop_ua, "Referer": site}),
    )

    # page path -> API type
    paths = (
        ("mp3", re.compile(r"^/(?:song|mp3s/mp3|mp3)/([^/?#]+)")),
        ("video", re.compile(r"^/(?:video|videos/video)/([^/?#]+)")),
        ("podcast", re.compile(r"^/(?:podcast|podcasts/podcast)/([^/?#]+)")),
    )
    not_a_track = {"show", "shows", "browse", "search", "artist", "album", "playlist"}
    # JSON fields holding a media link, best quality first
    link_keys = {
        "mp3": ("hq_link", "link", "lq_link", "hq_hls", "hls_link", "lq_hls"),
        "podcast": ("hq_link", "link", "lq_link", "hq_hls", "hls_link", "lq_hls"),
        "video": ("hq_link", "link", "lq_link", "high_web", "hq_hls", "low_web", "lq_hls"),
    }

    def matches(self, host: str) -> bool:
        return any(host == h or host.endswith("." + h) for h in self.hosts)

    def call(self, endpoint: str, **params: str) -> dict:
        url = self.api.format(endpoint) + "?" + urllib.parse.urlencode(params)
        status = 0
        for headers in self.api_headers:
            status, _, body = fetch(url, headers)
            if status != 200:
                continue            # refused: ask again the way the app does
            try:
                data = json.loads(body)
            except ValueError:
                raise Failed(f"{urlparse(url).hostname} did not answer with JSON") from None
            if not isinstance(data, dict) or data.get("success") is False or not data:
                raise Failed(f"{self.name} has no such {endpoint} ({params.get('id') or params.get('query')})")
            return data
        raise Failed(f"{urlparse(url).hostname} answered HTTP {status}")

    def identify(self, req: Request) -> tuple[str, str]:
        """(API type, permlink) of what to download."""
        path = urlparse(req.url).path if req.url else ""
        for kind, pattern in self.paths:
            m = pattern.match(path)
            if m and m.group(1) not in self.not_a_track:
                return kind, urllib.parse.unquote(m.group(1))

        # The web player reports only the home page: find the track by name
        # on Radio Javan's own search. This is the same site, not a lookalike.
        if not req.query:
            raise Failed("Radio Javan did not say which track is playing")
        phase(f"Looking up the track on {self.name}")
        found = self.call("search", query=req.query)
        pools = (("video", found.get("videos")),) if req.kind == "video" \
            else (("mp3", found.get("mp3s")), ("podcast", found.get("podcasts")))
        hit = best_match(req.query, [(k, r) for k, rs in pools for r in rs or []])
        if not hit:
            raise Failed(f"no exact match for \"{req.query}\" on {self.name}")
        return hit[0], hit[1]["permlink"]

    def resolve(self, req: Request) -> list[dict]:
        kind, permlink = self.identify(req)
        phase(f"Getting the direct download link from {self.name}")

        data: dict = {}
        links: list[tuple[str, str]] = []
        api_error: Failed | None = None
        try:
            data = self.call(kind, id=permlink)
            for key in self.link_keys[kind]:
                url = data.get(key)
                if isinstance(url, str) and url.startswith("http") \
                        and all(url != u for _, u in links):
                    links.append((key, url))
        except Failed as e:
            api_error = e
        if kind == "mp3":
            links += self.legacy_links(permlink, {u for _, u in links})
        if not links:
            raise api_error or Failed(f"{self.name} returned no download link")

        title = data.get("song") or data.get("name") or data.get("title") or permlink.replace("-", " ")
        album = data.get("album")
        if isinstance(album, dict):
            album = album.get("album")
        page = {"mp3": "song", "video": "video", "podcast": "podcast"}[kind]
        base = {
            "id": str(data.get("id") or permlink),
            "title": title,
            "track": title,
            "artist": data.get("artist") or data.get("podcast_artist") or None,
            "album": album or None,
            "duration": data.get("duration") or None,
            "thumbnail": data.get("photo_player") or data.get("photo") or data.get("thumbnail") or None,
            "webpage_url": f"https://play.radiojavan.com/{page}/{urllib.parse.quote(permlink)}",
            "extractor": "RadioJavan",
            "extractor_key": "RadioJavan",
        }
        audio = kind != "video"
        attempts = []
        for key, url in links:                      # best quality first
            for profile, headers in self.media_profiles:
                fmt = {"format_id": f"{key}-{profile}", "url": url,
                       "ext": extension(url, audio),
                       "protocol": "m3u8_native" if urlparse(url).path.endswith(".m3u8") else "https"}
                if audio:
                    fmt["vcodec"] = "none"
                if headers:
                    fmt["http_headers"] = headers
                attempts.append({**base, "formats": [fmt]})
        return attempts[:MAX_ATTEMPTS]

    def legacy_links(self, permlink: str, known: set[str]) -> list[tuple[str, str]]:
        try:
            status, _, body = fetch(
                f"{self.legacy}/mp3s/mp3_host?" + urllib.parse.urlencode({"id": permlink}),
                {"User-Agent": BROWSER_UA, "Referer": self.site}, method="POST")
            host = json.loads(body).get("host") if status == 200 else None
        except (Failed, ValueError, AttributeError):
            return []
        if not host:
            return []
        name = urllib.parse.quote(permlink)
        return [(f"legacy-{q}", u) for q, u in (
            ("320", f"{host}/media/mp3/mp3-320/{name}.mp3"),
            ("256", f"{host}/media/mp3/mp3-256/{name}.mp3"),
            ("std", f"{host}/media/mp3/{name}.mp3")) if u not in known]


RESOLVERS = [RadioJavan()]


def host_of(address: str) -> str:
    return (urlparse(address).hostname or "").lower() if address else ""


def main(argv: list[str]) -> int:
    ap = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    ap.add_argument("--out-dir", required=True)
    ap.add_argument("--kind", default="audio", choices=("audio", "video"))
    ap.add_argument("--url", default="")
    ap.add_argument("--site", default="")
    ap.add_argument("--query", default="")
    args = ap.parse_args(argv)

    host = host_of(args.url) or host_of(args.site)
    resolver = next((r for r in RESOLVERS if host and r.matches(host)), None)
    if resolver is None:
        return 2

    try:
        attempts = resolver.resolve(Request(args.url, args.site, args.query.strip(), args.kind))
    except Failed as e:
        print(f"ERROR: {e}", file=sys.stderr)
        return 1
    except Exception as e:  # a changed API must end as a clear message, not a traceback
        print(f"ERROR: {resolver.name}: {type(e).__name__}: {e}", file=sys.stderr)
        return 1

    os.makedirs(args.out_dir, exist_ok=True)
    for n, info in enumerate(attempts, 1):
        with open(os.path.join(args.out_dir, f"attempt-{n:03d}.json"), "w", encoding="utf-8") as f:
            json.dump(info, f, ensure_ascii=False)
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
