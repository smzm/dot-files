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
RESOLVERS. API addresses can be overridden with QS_RJ_API (Radio Javan) or
QS_CB_API (Castbox) for tests, or when a site moves it. Requests go through
curl when it is installed, like the shell scripts people use for these sites;
QS_HTTP=urllib forces Python's own client.
"""

from __future__ import annotations

import argparse
import datetime
import gzip
import hashlib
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


def fetch(
    url: str, headers: dict | None = None, method: str = "GET"
) -> tuple[int, str, bytes]:
    """(status, content type, body). HTTP error statuses are returned, not raised."""
    host = urlparse(url).hostname
    if shutil.which("curl") and os.environ.get("QS_HTTP") != "urllib":
        cmd = [
            "curl",
            "-sS",
            "-L",
            "--max-time",
            str(TIMEOUT),
            "--compressed",
            "-w",
            "\n%{http_code}\t%{content_type}",
        ]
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

    req = urllib.request.Request(
        url,
        method=method,
        headers=headers or {},
        data=b"" if method == "POST" else None,
    )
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
        return tokens(
            f"{artist} {r.get('song') or r.get('name') or r.get('title') or ''}"
        )

    scored = sorted(
        ((score(q, words(r)), kind, r) for kind, r in results if r.get("permlink")),
        key=lambda s: -s[0],
    )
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

    desktop_ua = (
        "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 "
        "(KHTML, like Gecko) RadioJavan/5.2.0 Chrome/130.0.6723.118 "
        "Electron/33.2.0 Safari/537.36"
    )

    # How the API is asked, in order. The first is the minimal request that is
    # known to work (Accept + the desktop app's User-Agent); the second is the
    # full set the app itself sends, for when the first is refused.
    api_headers = (
        {"Accept": "application/json", "User-Agent": desktop_ua},
        {
            "Accept": "application/json, text/plain, */*",
            "Accept-Language": "en-US",
            "x-rj-user-agent": "Radio Javan/5.2.0 (Desktop) com.radioJavan.rj.desktop",
            "User-Agent": desktop_ua,
        },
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
        "video": (
            "hq_link",
            "link",
            "lq_link",
            "high_web",
            "hq_hls",
            "low_web",
            "lq_hls",
        ),
    }

    def matches(self, host: str) -> bool:
        return any(host == h or host.endswith("." + h) for h in self.hosts)

    def call(self, endpoint: str, **params: str) -> dict:
        url = self.api.format(endpoint) + "?" + urllib.parse.urlencode(params)
        status = 0
        for headers in self.api_headers:
            status, _, body = fetch(url, headers)
            if status != 200:
                continue  # refused: ask again the way the app does
            try:
                data = json.loads(body)
            except ValueError:
                raise Failed(
                    f"{urlparse(url).hostname} did not answer with JSON"
                ) from None
            if not isinstance(data, dict) or data.get("success") is False or not data:
                raise Failed(
                    f"{self.name} has no such {endpoint} ({params.get('id') or params.get('query')})"
                )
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
        pools = (
            (("video", found.get("videos")),)
            if req.kind == "video"
            else (("mp3", found.get("mp3s")), ("podcast", found.get("podcasts")))
        )
        hit = best_match(req.query, [(k, r) for k, rs in pools for r in rs or []])
        if not hit:
            raise Failed(f'no exact match for "{req.query}" on {self.name}')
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
                if (
                    isinstance(url, str)
                    and url.startswith("http")
                    and all(url != u for _, u in links)
                ):
                    links.append((key, url))
        except Failed as e:
            api_error = e
        if kind == "mp3":
            links += self.legacy_links(permlink, {u for _, u in links})
        if not links:
            raise api_error or Failed(f"{self.name} returned no download link")

        title = (
            data.get("song")
            or data.get("name")
            or data.get("title")
            or permlink.replace("-", " ")
        )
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
            "thumbnail": data.get("photo_player")
            or data.get("photo")
            or data.get("thumbnail")
            or None,
            "webpage_url": f"https://play.radiojavan.com/{page}/{urllib.parse.quote(permlink)}",
            "extractor": "RadioJavan",
            "extractor_key": "RadioJavan",
        }
        audio = kind != "video"
        attempts = []
        for key, url in links:  # best quality first
            for profile, headers in self.media_profiles:
                fmt = {
                    "format_id": f"{key}-{profile}",
                    "url": url,
                    "ext": extension(url, audio),
                    "protocol": "m3u8_native"
                    if urlparse(url).path.endswith(".m3u8")
                    else "https",
                }
                if audio:
                    fmt["vcodec"] = "none"
                if headers:
                    fmt["http_headers"] = headers
                attempts.append({**base, "formats": [fmt]})
        return attempts[:MAX_ATTEMPTS]

    def legacy_links(self, permlink: str, known: set[str]) -> list[tuple[str, str]]:
        try:
            status, _, body = fetch(
                f"{self.legacy}/mp3s/mp3_host?"
                + urllib.parse.urlencode({"id": permlink}),
                {"User-Agent": BROWSER_UA, "Referer": self.site},
                method="POST",
            )
            host = json.loads(body).get("host") if status == 200 else None
        except (Failed, ValueError, AttributeError):
            return []
        if not host:
            return []
        name = urllib.parse.quote(permlink)
        return [
            (f"legacy-{q}", u)
            for q, u in (
                ("320", f"{host}/media/mp3/mp3-320/{name}.mp3"),
                ("256", f"{host}/media/mp3/mp3-256/{name}.mp3"),
                ("std", f"{host}/media/mp3/{name}.mp3"),
            )
            if u not in known
        ]


# ---- Castbox --------------------------------------------------------------


class Castbox:
    """castbox.fm: podcast episodes.

    The web player asks its JSON API for the episode and its audio address:
      /data/episode/v4?eid=<episode>&raw=1
        title, author, duration (milliseconds), cover, url / urls,
        channel {title, author}, private
    Requests carry the daily web-client signature in m and n. When the player
    reports only the home or channel page, the episode is found on Castbox's
    own episode search with the "artist title" query.
    """

    name = "Castbox"
    hosts = ("castbox.fm",)
    api = os.environ.get("QS_CB_API", "https://everest.castbox.fm")
    site = "https://castbox.fm/"

    api_headers = {
        "Accept": "application/json",
        "X-Web": "true",
        "Referer": site,
        "User-Agent": BROWSER_UA,
    }
    media_profiles = (
        ("plain", {}),
        ("site", {"Referer": site, "User-Agent": BROWSER_UA}),
    )
    # Character order used by Castbox's web client to permute the daily hash.
    permute = (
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

    @classmethod
    def signed(cls, params: dict[str, str]) -> str:
        """The query string the Castbox web client sends (web-query.ts)."""
        values = {k: str(v) for k, v in params.items()}
        values.update(web="1", r="1")
        day = datetime.datetime.now(datetime.timezone.utc).strftime("%Y%m%d")
        canonical = "&".join(f"{k}={values[k]}" for k in sorted(values))
        digest = hashlib.md5((canonical + "evst" + day).encode()).hexdigest()
        values["m"] = day
        values["n"] = "".join(digest[i] for i in cls.permute)
        return urllib.parse.urlencode(values)

    def matches(self, host: str) -> bool:
        return any(host == h or host.endswith("." + h) for h in self.hosts)

    def call(self, endpoint: str, **params: str):
        host = urlparse(self.api).hostname or self.api
        url = f"{self.api.rstrip('/')}/{endpoint}?" + self.signed(params)
        status, _, body = fetch(url, self.api_headers)
        if status != 200:
            raise Failed(f"{host} answered HTTP {status}")
        try:
            payload = json.loads(body)
        except ValueError:
            raise Failed(f"{host} did not answer with JSON") from None
        if not isinstance(payload, dict) or payload.get("code") != 0:
            msg = payload.get("msg") if isinstance(payload, dict) else None
            detail = f": {msg}" if isinstance(msg, str) and msg and msg != "OK" else ""
            raise Failed(f"{self.name} API error{detail}")
        return payload.get("data")

    @staticmethod
    def ids(address: str) -> tuple[str | None, str | None]:
        """(channel id, episode id) named by a Castbox page address."""
        if not address:
            return None, None
        parsed = urlparse(address)
        path = parsed.path
        query = urllib.parse.parse_qs(parsed.query)
        m = re.search(r"/ch/(\d+)/ep/(\d+)", path)
        if m:
            return m.group(1), m.group(2)
        nums = re.findall(r"(?:^|[-/])id(\d+)", path)
        cid = eid = None
        if ("/episode/" in path or "/app/castbox/player/" in path) and len(nums) >= 2:
            cid, eid = nums[-2], nums[-1]
        elif nums and ("/channel/" in path or "/episode/" in path):
            cid = nums[-1]
        if not eid:
            found = re.search(r"\d+", (query.get("eid") or [""])[0])
            eid = found.group(0) if found else None
        if not cid:
            found = re.search(r"\d+", (query.get("cid") or [""])[0])
            cid = found.group(0) if found else None
        return cid, eid

    def search(self, keyword: str) -> list[dict]:
        data = self.call("data/search_episode", keyword=keyword, hits_per_episode="3")
        if not isinstance(data, list):
            return []
        return [r for r in data if isinstance(r, dict) and r.get("eid") is not None]

    @staticmethod
    def title_match(query: str, candidates: list[dict]) -> dict | None:
        """A result whose title is the exact end of "artist title", for when
        Castbox search leaves the author out."""

        def words(text: str) -> list[str]:
            text = unicodedata.normalize("NFKC", str(text or "")).casefold()
            return [w for w in re.findall(r"\w+", text) if w not in _NOISE]

        q = words(query)
        matches = []
        for candidate in candidates:
            title = words(candidate.get("title"))
            if (
                title
                and len(title) >= 2
                and len(title) <= len(q)
                and q[-len(title) :] == title
            ):
                matches.append(candidate)
        return matches[0] if len(matches) == 1 else None

    def identify(self, req: Request) -> str:
        cid, eid = self.ids(req.url)
        if eid:
            return eid
        if not req.query:
            raise Failed("Castbox did not say which episode is playing")
        phase(f"Looking up the episode on {self.name}")
        # Search finds titles, not "artist title"; when the query starts with
        # the show's author, drop leading words until the title itself matches.
        words = req.query.split()
        tried: set[str] = set()
        for start in range(min(len(words), 8)):
            keyword = " ".join(words[start:])
            if not keyword or keyword in tried:
                continue
            tried.add(keyword)
            results = self.search(keyword)
            if cid:
                same = [
                    r
                    for r in results
                    if str(r.get("cid") or (r.get("channel") or {}).get("cid") or "")
                    == cid
                ]
                if same:
                    results = same
            candidates = []
            seen: set[str] = set()
            for r in results:
                key = str(r["eid"])
                if key in seen or r.get("private"):
                    continue
                seen.add(key)
                channel = r.get("channel") if isinstance(r.get("channel"), dict) else {}
                candidates.append(
                    {
                        "permlink": key,
                        "artist": r.get("author") or channel.get("author") or "",
                        "title": r.get("title") or "",
                    }
                )
            hit = best_match(req.query, [("episode", c) for c in candidates])
            if hit:
                return hit[1]["permlink"]
            hit = self.title_match(req.query, candidates)
            if hit:
                return hit["permlink"]
        raise Failed(f'no exact match for "{req.query}" on {self.name}')

    def resolve(self, req: Request) -> list[dict]:
        eid = self.identify(req)
        phase(f"Getting the direct download link from {self.name}")
        data = self.call("data/episode/v4", eid=eid, raw="1")
        if not isinstance(data, dict):
            raise Failed(f"{self.name} returned no episode data")
        if data.get("private"):
            raise Failed(f"{self.name} episode {eid} is private")

        links: list[str] = []
        for item in [data.get("url"), *(data.get("urls") or [])]:
            url = item.get("url") if isinstance(item, dict) else item
            if isinstance(url, str) and url.startswith("http") and url not in links:
                links.append(url)
        if not links:
            raise Failed(f"{self.name} returned no download link")

        cid = str(data.get("cid") or self.ids(req.url)[0] or "")
        channel = data.get("channel") if isinstance(data.get("channel"), dict) else {}
        title = data.get("title") or f"Castbox episode {eid}"
        ms = data.get("duration")
        duration = (
            round(ms / 1000, 3) if isinstance(ms, (int, float)) and ms > 0 else None
        )
        webpage = (
            f"https://castbox.fm/episode/id{cid}-id{eid}"
            if cid
            else (req.url or self.site)
        )
        base = {
            "id": str(data.get("eid") or eid),
            "title": title,
            "track": title,
            "artist": data.get("author")
            or channel.get("author")
            or channel.get("title")
            or None,
            "album": channel.get("title") or None,
            "duration": duration,
            "thumbnail": (
                data.get("big_cover_url")
                or data.get("cover_url")
                or data.get("small_cover_url")
                or None
            ),
            "description": data.get("description") or None,
            "webpage_url": webpage,
            "extractor": self.name,
            "extractor_key": self.name,
        }
        attempts = []
        for url in links:
            ext = extension(urllib.parse.unquote(url), True)
            for profile, headers in self.media_profiles:
                fmt = {
                    "format_id": f"castbox-{profile}",
                    "url": url,
                    "ext": ext,
                    "protocol": "https",
                    "vcodec": "none",
                }
                if headers:
                    fmt["http_headers"] = headers
                attempts.append({**base, "formats": [fmt]})
        return attempts[:MAX_ATTEMPTS]


RESOLVERS = [RadioJavan(), Castbox()]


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
        attempts = resolver.resolve(
            Request(args.url, args.site, args.query.strip(), args.kind)
        )
    except Failed as e:
        print(f"ERROR: {e}", file=sys.stderr)
        return 1
    except Exception as e:  # a changed API must end as a clear message, not a traceback
        print(f"ERROR: {resolver.name}: {type(e).__name__}: {e}", file=sys.stderr)
        return 1

    os.makedirs(args.out_dir, exist_ok=True)
    for n, info in enumerate(attempts, 1):
        with open(
            os.path.join(args.out_dir, f"attempt-{n:03d}.json"), "w", encoding="utf-8"
        ) as f:
            json.dump(info, f, ensure_ascii=False)
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
