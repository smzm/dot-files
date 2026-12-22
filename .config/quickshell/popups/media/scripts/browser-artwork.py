#!/usr/bin/env python3
"""Resolve artwork for external MPRIS players that do not publish mpris:artUrl.

This runs only while the media popup is open. Results are written to Quickshell's
cache directory, so no image data is retained in the QML process as a byte array.
"""

from __future__ import annotations

import difflib
import html
import json
import os
import re
import subprocess
import sys
import tempfile
import urllib.error
import urllib.parse
import urllib.request
from pathlib import Path

MAX_IMAGE_BYTES = 12 * 1024 * 1024
USER_AGENT = (
    "Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 Chrome/124 Safari/537.36"
)


def http_bytes(url: str, limit: int, timeout: int = 8) -> tuple[bytes, str]:
    request = urllib.request.Request(url, headers={"User-Agent": USER_AGENT})
    with urllib.request.urlopen(request, timeout=timeout) as response:
        content_type = response.headers.get_content_type()
        data = response.read(limit + 1)
    if len(data) > limit:
        raise ValueError("response is too large")
    return data, content_type


def download_image(url: str, destination: Path) -> bool:
    if not url or not (
        url.startswith("https://")
        or url.startswith("http://")
        or url.startswith("file://")
    ):
        return False

    temp_path = None
    try:
        request = urllib.request.Request(url, headers={"User-Agent": USER_AGENT})
        destination.parent.mkdir(parents=True, exist_ok=True)
        with urllib.request.urlopen(request, timeout=10) as response:
            content_type = response.headers.get_content_type()
            if not content_type.startswith("image/") and not url.startswith("file://"):
                return False
            with tempfile.NamedTemporaryFile(
                prefix="qs-art-", suffix=".img", dir=destination.parent, delete=False
            ) as handle:
                temp_path = handle.name
                total = 0
                while True:
                    chunk = response.read(64 * 1024)
                    if not chunk:
                        break
                    total += len(chunk)
                    if total > MAX_IMAGE_BYTES:
                        raise ValueError("image is too large")
                    handle.write(chunk)

        result = subprocess.run(
            [
                "ffmpeg",
                "-v",
                "error",
                "-y",
                "-i",
                temp_path,
                "-frames:v",
                "1",
                "-vf",
                "scale='min(900,iw)':-2",
                "-q:v",
                "3",
                str(destination),
            ],
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
            timeout=12,
            check=False,
        )
        return (
            result.returncode == 0
            and destination.is_file()
            and destination.stat().st_size > 0
        )
    except (OSError, ValueError, subprocess.SubprocessError, urllib.error.URLError):
        return False
    finally:
        if temp_path:
            try:
                os.unlink(temp_path)
            except OSError:
                pass


def yt_dlp_thumbnail(page_url: str, cookie_browser: str) -> str:
    if not page_url.startswith(("https://", "http://")):
        return ""
    command = [
        "yt-dlp",
        "--skip-download",
        "--no-warnings",
        "--no-playlist",
        "--socket-timeout",
        "7",
        "--dump-single-json",
    ]
    if cookie_browser:
        try:
            helper = os.path.join(
                os.path.dirname(os.path.abspath(__file__)), "cookie-spec.py"
            )
            out = subprocess.run(
                [sys.executable, "-I", helper, cookie_browser, page_url],
                capture_output=True,
                text=True,
                timeout=5,
                check=False,
            )
            spec = out.stdout.split("\t", 1)[0].strip()
        except (OSError, subprocess.SubprocessError):
            spec = ""
        if spec:
            command.extend(["--cookies-from-browser", spec])
    command.append(page_url)
    try:
        result = subprocess.run(
            command, capture_output=True, text=True, timeout=18, check=False
        )
        if result.returncode != 0 or not result.stdout.strip():
            return ""
        info = json.loads(result.stdout)
        thumbnails = info.get("thumbnails") or []
        candidates = [
            item for item in thumbnails if isinstance(item, dict) and item.get("url")
        ]
        if candidates:
            candidates.sort(
                key=lambda item: (item.get("width") or 0) * (item.get("height") or 0),
                reverse=True,
            )
            return candidates[0]["url"]
        return str(info.get("thumbnail") or "")
    except (OSError, ValueError, subprocess.SubprocessError):
        return ""


def open_graph_image(page_url: str) -> str:
    if not page_url.startswith(("https://", "http://")):
        return ""
    try:
        data, content_type = http_bytes(page_url, 1_500_000, timeout=7)
        if "html" not in content_type:
            return ""
        document = data.decode("utf-8", errors="replace")
        patterns = (
            r'<meta[^>]+(?:property|name)=["\']og:image(?::secure_url)?["\'][^>]+content=["\']([^"\']+)',
            r'<meta[^>]+content=["\']([^"\']+)["\'][^>]+(?:property|name)=["\']og:image(?::secure_url)?["\']',
            r'<meta[^>]+(?:property|name)=["\']twitter:image(?::src)?["\'][^>]+content=["\']([^"\']+)',
            r'<meta[^>]+content=["\']([^"\']+)["\'][^>]+(?:property|name)=["\']twitter:image(?::src)?["\']',
        )
        for pattern in patterns:
            match = re.search(pattern, document, re.IGNORECASE)
            if match:
                candidate = html.unescape(match.group(1).strip())
                return urllib.parse.urljoin(page_url, candidate)
    except (OSError, ValueError, urllib.error.URLError):
        pass
    return ""


def normalized(value: str) -> str:
    return re.sub(r"[^\w]+", " ", value.casefold(), flags=re.UNICODE).strip()


def itunes_cover(title: str, artist: str) -> str:
    if not title.strip():
        return ""
    query = " ".join(part for part in (artist.strip(), title.strip()) if part)
    url = "https://itunes.apple.com/search?" + urllib.parse.urlencode(
        {"term": query, "entity": "song", "limit": 8}
    )
    try:
        data, _ = http_bytes(url, 2_000_000, timeout=7)
        results = json.loads(data.decode("utf-8", errors="replace")).get("results", [])
    except (OSError, ValueError, urllib.error.URLError):
        return ""

    wanted_title = normalized(title)
    wanted_artist = normalized(artist)
    best_url = ""
    best_score = 0.0
    for item in results:
        found_title = normalized(str(item.get("trackName") or ""))
        found_artist = normalized(str(item.get("artistName") or ""))
        title_score = difflib.SequenceMatcher(None, wanted_title, found_title).ratio()
        artist_score = (
            difflib.SequenceMatcher(None, wanted_artist, found_artist).ratio()
            if wanted_artist
            else 1.0
        )
        if title_score < 0.78 or (wanted_artist and artist_score < 0.68):
            continue
        score = title_score * 0.7 + artist_score * 0.3
        if score > best_score:
            best_score = score
            best_url = str(item.get("artworkUrl100") or "")
    if best_url:
        return re.sub(r"\d+x\d+bb", "600x600bb", best_url)
    return ""


def main() -> int:
    if len(sys.argv) < 6:
        return 2
    destination = Path(sys.argv[1])
    direct_url = sys.argv[2]
    page_url = sys.argv[3]
    title = sys.argv[4]
    artist = sys.argv[5]
    cookie_browser = sys.argv[6] if len(sys.argv) > 6 else ""

    if destination.is_file() and destination.stat().st_size > 0:
        return 0

    # Stop at the first successful source. In the common case this means we
    # never contact the page scraper or music catalogue at all.
    if direct_url and download_image(direct_url, destination):
        return 0

    page_thumbnail = yt_dlp_thumbnail(page_url, cookie_browser)
    if page_thumbnail and download_image(page_thumbnail, destination):
        return 0

    page_image = open_graph_image(page_url)
    if page_image and download_image(page_image, destination):
        return 0

    music_cover = itunes_cover(title, artist)
    if music_cover and download_image(music_cover, destination):
        return 0
    return 1


if __name__ == "__main__":
    raise SystemExit(main())
