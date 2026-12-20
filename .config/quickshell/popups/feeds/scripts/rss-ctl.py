#!/usr/bin/env python3
"""Storage and fetching for the bar's feed reader.

Feeds, groups, posts and read state live in one JSON file so they survive a
shell restart. The shell shows them; this script fetches, parses and keeps
them. Standard library only.

    rss-ctl.py state
    rss-ctl.py refresh [feed id]
    rss-ctl.py add-feed <url, @x account or YouTube channel> [group id]
    rss-ctl.py remove-feed <feed id>
    rss-ctl.py rename-feed <feed id> <title>
    rss-ctl.py move-feed <feed id> <group id, or empty for none>
    rss-ctl.py add-group <name>
    rss-ctl.py rename-group <group id> <name>
    rss-ctl.py remove-group <group id>
    rss-ctl.py read <post id> | unread <post id>
    rss-ctl.py read-many <post id> [<post id> ...]
    rss-ctl.py read-all [all | group:<id> | none | feed:<id>]
    rss-ctl.py set <setting> <value>
    rss-ctl.py sweep

Every command prints one JSON object, because the QML side parses stdout.

Reading a post (`article`): the page is rendered with Lightpanda
(https://github.com/lightpanda-io/browser) when it is installed, so articles
that only exist after JavaScript runs still have text. The binary is found via
$QS_LIGHTPANDA, then PATH, then ~/.local/bin, ~/bin and /usr/local/bin. If it is
missing, switched off (the `useLightpanda` setting), fails, or finds no text,
the page is fetched directly and read from its plain HTML instead.

Auto mark-as-read: a post that has been waiting unread for longer than the
`autoReadHours` setting (counted from the moment it first showed up here, not
from its publication date) is marked read by every command that touches the
store. 0 turns it off.
"""

import concurrent.futures
import contextlib
import email.utils
import fcntl
import hashlib
import html
from html.parser import HTMLParser
import json
import os
import re
import shutil
import sys
import subprocess
import time
import urllib.error
import urllib.parse
import urllib.request
import uuid
import xml.etree.ElementTree as ET
from datetime import datetime, timezone
from pathlib import Path

# Never write __pycache__ into the shell's source folder.
sys.dont_write_bytecode = True
sys.path.insert(0, str(Path(__file__).resolve().parent))
import storage  # noqa: E402

HOME = Path.home()
STATE_DIR = (
    Path(os.environ.get("XDG_STATE_HOME") or HOME / ".local" / "state") / "quickshell"
)
CACHE_DIR = (
    Path(os.environ.get("XDG_CACHE_HOME") or HOME / ".cache")
    / "quickshell"
    / "feed-icons"
)
STORE = STATE_DIR / "feeds.json"
LOCK = STATE_DIR / "feeds.lock"

USER_AGENT = "Mozilla/5.0 (compatible; quickshell-feeds/1.0; +rss)"
TIMEOUT = 12
MAX_BYTES = 4 * 1024 * 1024
MAX_ICON_BYTES = 256 * 1024
ICON_MISS_TTL = 12 * 60 * 60
ICON_EXTENSIONS = {"png", "jpg", "gif", "ico", "webp", "svg"}
MAX_ARTICLE_BYTES = 8 * 1024 * 1024
MAX_ARTICLE_CHARS = 100_000
LIGHTPANDA_TIMEOUT = 25
MIN_ARTICLE_CHARS = 40
MAX_BLOCKS = 600
# A block (other than a heading) made mostly of link text is navigation, not article.
LINK_LIMIT = 0.5
WORDS_PER_MINUTE = 200
MAX_FEEDS = 100
MAX_GROUPS = 40
MAX_NAME = 60
MAX_TITLE = 300
X_TIMELINE_URL = "https://syndication.twitter.com/srv/timeline-profile/screen-name/{}"
# Keep X requests rare and spaced out so its public timeline endpoint never
# rate-limits the reader. Requests for one account are cached for at least this
# long, different accounts are fetched one at a time, and a 429 pauses all X
# fetching for a cooldown window.
X_MIN_INTERVAL_MS = 15 * 60 * 1000
X_REQUEST_GAP = 3.0
X_BATCH_LIMIT = 5
# Bumped whenever saved X posts need to be re-fetched to pick up new fields
# (for example photo and video attachments).
X_MEDIA_VERSION = 1
X_COOLDOWN_MS = 30 * 60 * 1000
X_COOLDOWN_MIN_MS = 15 * 60 * 1000
X_HOSTS = {"x.com", "twitter.com", "mobile.x.com", "mobile.twitter.com"}
# Public, no-key mirror used only to hydrate media for tweets saved before
# attachments were stored, or when the public timeline omitted them.
FX_STATUS_URL = "https://api.fxtwitter.com/status/{}"
X_STATUS_PATH = re.compile(r"/status/(\d+)")
X_MEDIA_BITRATE_CAP = 2_500_000
X_RESERVED = {
    "about",
    "account",
    "compose",
    "download",
    "explore",
    "home",
    "help",
    "i",
    "intent",
    "login",
    "logout",
    "messages",
    "notifications",
    "privacy",
    "search",
    "settings",
    "share",
    "signup",
    "tos",
}

DEFAULT_SETTINGS = {
    # Hours a post may stay unread before it is marked read. 0 = never.
    "autoReadHours": 0,
    # Automatically refresh feeds on the timer and when the reader opens.
    "autoRefresh": True,
    # Minutes between automatic refreshes.
    "refreshMinutes": 30,
    # Posts kept per feed; the oldest go first.
    "maxPerFeed": 60,
    # Show only unread posts.
    "unreadOnly": False,
    # Put the source icon at the start of the title's own direction, so it
    # moves to the right for Persian, Arabic and Hebrew titles.
    "iconFollowsText": True,
    # Mark a post read once it has been scrolled past in the list.
    "markOnScroll": False,
    # Render articles with Lightpanda (when installed) before falling back
    # to a plain fetch.
    "useLightpanda": True,
    # Reader text size, 0 (smallest) to 4.
    "readerSize": 2,
    "videoHeight": 720,
    "subtitleSize": 100,
    "subtitleX": 50,
    "subtitleY": 100,
    # Show the article's lead image at the top of the reader.
    "readerImages": True,
    # The group last shown: "" = all, "none" = feeds without a group.
    "lastGroup": "",
}
SETTING_LIMITS = {
    "autoReadHours": (0, 24 * 60),
    "refreshMinutes": (0, 24 * 60),
    "maxPerFeed": (10, 500),
    "readerSize": (0, 4),
    "videoHeight": (144, 4320),
    "subtitleSize": (60, 250),
    "subtitleX": (0, 100),
    "subtitleY": (0, 100),
}
BOOL_SETTINGS = (
    "autoRefresh",
    "unreadOnly",
    "iconFollowsText",
    "markOnScroll",
    "useLightpanda",
    "readerImages",
)


def now_ms():
    return int(time.time() * 1000)


def emit(payload):
    print(json.dumps(payload, ensure_ascii=False))


def fail(message):
    emit({"ok": False, "error": message})
    return 1


class FeedError(Exception):
    def __init__(self, message, code=0, retry_after=0):
        super().__init__(message)
        self.code = code
        self.retry_after = retry_after


# ---------------------------------------------------------------- storage ---


def empty_store():
    return {
        "feeds": [],
        "groups": [],
        "posts": [],
        "settings": dict(DEFAULT_SETTINGS),
        "lastRefresh": 0,
        "xCooldownUntil": 0,
        "xMediaVersion": 0,
    }


def load():
    try:
        data = json.loads(STORE.read_text(encoding="utf-8"))
    except (OSError, ValueError):
        return empty_store()
    if not isinstance(data, dict):
        return empty_store()
    store = empty_store()
    for key in ("feeds", "groups", "posts"):
        if isinstance(data.get(key), list):
            store[key] = [entry for entry in data[key] if isinstance(entry, dict)]
    if isinstance(data.get("settings"), dict):
        store["settings"].update(clean_settings(data["settings"]))
    try:
        store["lastRefresh"] = int(data.get("lastRefresh", 0))
    except (TypeError, ValueError):
        pass
    try:
        store["xCooldownUntil"] = int(data.get("xCooldownUntil", 0))
    except (TypeError, ValueError):
        pass
    try:
        store["xMediaVersion"] = int(data.get("xMediaVersion", 0))
    except (TypeError, ValueError):
        pass
    return store


def clean_settings(raw):
    out = {}
    for key, default in DEFAULT_SETTINGS.items():
        if key not in raw:
            continue
        value = raw[key]
        if key in SETTING_LIMITS:
            low, high = SETTING_LIMITS[key]
            try:
                out[key] = max(low, min(high, int(value)))
            except (TypeError, ValueError):
                pass
            if key == "autoReadHours" and out.get(key, 0) < 0:
                out[key] = 0
        elif key in BOOL_SETTINGS:
            out[key] = bool(value)
        elif isinstance(value, str):
            out[key] = value[:80]
    return out


def save(store):
    STATE_DIR.mkdir(parents=True, exist_ok=True)
    temp = STORE.with_name(STORE.name + ".tmp")
    temp.write_text(json.dumps(store, ensure_ascii=False), encoding="utf-8")
    temp.replace(STORE)


@contextlib.contextmanager
def locked():
    """Hold the store's lock. Fetching happens outside it, so a slow feed
    never makes a click wait."""
    STATE_DIR.mkdir(parents=True, exist_ok=True)
    with open(LOCK, "a+") as handle:
        fcntl.flock(handle, fcntl.LOCK_EX)
        try:
            yield
        finally:
            fcntl.flock(handle, fcntl.LOCK_UN)


def sweep(store, now=None):
    """Mark posts read that have waited unread longer than allowed."""
    hours = store["settings"].get("autoReadHours", 0)
    if hours <= 0:
        return 0
    cutoff = (now or now_ms()) - hours * 3600 * 1000
    changed = 0
    for post in store["posts"]:
        if not post.get("read") and post.get("seen", 0) <= cutoff:
            post["read"] = True
            changed += 1
    return changed


def view(store):
    """What the shell needs: the store, newest posts first."""
    posts = sorted(store["posts"], key=lambda p: p.get("date", 0), reverse=True)
    return {
        "ok": True,
        "feeds": store["feeds"],
        "groups": store["groups"],
        "posts": posts,
        "settings": store["settings"],
        "lastRefresh": store.get("lastRefresh", 0),
    }


def mutate(change):
    """Run `change(store)` under the lock, sweep, save, and print the state."""
    try:
        with locked():
            store = load()
            result = change(store)
            if result:  # a message means the change was refused
                return fail(result)
            sweep(store)
            save(store)
    except OSError as error:
        return fail("Could not save: " + str(error))
    emit(view(store))
    return 0


# ---------------------------------------------------------------- parsing ---

TAG = re.compile(r"<[^>]+>")
SPACE = re.compile(r"\s+")


def clean_text(text, limit=MAX_TITLE):
    if not text:
        return ""
    text = html.unescape(TAG.sub(" ", html.unescape(text)))
    return SPACE.sub(" ", text).strip()[:limit]


def local(tag):
    return tag.rsplit("}", 1)[-1] if isinstance(tag, str) else ""


def rich_summary(text, limit):
    """Show notes as plain text that keeps paragraphs, lists, headings and
    links, in the light Markdown that Description.js lays out."""
    if not text:
        return ""
    text = html.unescape(text).replace("\r", "")
    if re.search(r"(?i)<(p|br|li|div|h[1-6])\b", text):
        text = re.sub(r"\s*\n\s*", " ", text)
    text = re.sub(r"(?is)<(script|style)\b.*?</\1>", " ", text)
    text = re.sub(
        r"""(?is)<a\b[^>]*?href=["'](https?://[^"'\s()]+)["'][^>]*>(.*?)</a>""",
        lambda m: "[%s](%s)" % (" ".join(TAG.sub(" ", m[2]).split()).strip("[]") or m[1], m[1]),
        text,
    )
    text = re.sub(r"(?i)<li\b[^>]*>", "\n• ", text)
    text = re.sub(r"(?i)<h[1-6]\b[^>]*>", "\n\n## ", text)
    text = re.sub(r"(?i)<br\s*/?>", "\n", text)
    text = re.sub(r"(?i)</?(p|div|ul|ol|h[1-6]|blockquote)\b[^>]*>", "\n\n", text)
    text = html.unescape(TAG.sub("", text))
    lines = [" ".join(line.split()) for line in text.split("\n")]
    return re.sub(r"\n{3,}", "\n\n", "\n".join(lines)).strip()[:limit]


def child_text(node, *names):
    for child in node:
        if local(child.tag) in names and (child.text or "").strip():
            return child.text.strip()
    return ""


def parse_date(text):
    if not text:
        return 0
    text = text.strip()
    try:
        stamp = email.utils.parsedate_to_datetime(text)
    except (TypeError, ValueError, IndexError):
        stamp = None
    if stamp is None:
        try:
            iso = text.replace("Z", "+00:00").replace("z", "+00:00")
            stamp = datetime.fromisoformat(iso)
        except ValueError:
            return 0
    if stamp.tzinfo is None:
        stamp = stamp.replace(tzinfo=timezone.utc)
    return int(stamp.timestamp() * 1000)


def atom_link(entry):
    best = ""
    for child in entry:
        if local(child.tag) != "link":
            continue
        href = child.get("href", "").strip()
        rel = child.get("rel", "alternate")
        if href and rel == "alternate":
            return href
        if href and not best and rel not in ("self", "enclosure", "edit"):
            best = href
    return best


def parse_duration(text):
    """Seconds from an itunes:duration value ("123", "12:34" or "1:02:03")."""
    text = (text or "").strip()
    if not text:
        return 0
    parts = text.split(":")
    if len(parts) > 3:
        return 0
    try:
        values = [float(part.strip()) for part in parts]
    except ValueError:
        return 0
    if any(value < 0 for value in values):
        return 0
    total = 0.0
    for value in values:
        total = total * 60 + value
    return int(total)


def audio_href(node, base_url):
    """(url, type, duration) of an audio attachment on a feed item/entry."""
    for child in node:
        name = local(child.tag).lower()
        url = ""
        kind = ""
        duration = 0
        if name == "enclosure":
            url = child.get("url", "").strip()
            kind = child.get("type", "").strip().lower()
        elif name == "link":
            rels = child.get("rel", "").lower().split()
            if "enclosure" not in rels:
                continue
            url = child.get("href", "").strip()
            kind = child.get("type", "").strip().lower()
        elif name == "content":
            # media:content (content:encoded has no url attribute and is skipped)
            medium = child.get("medium", "").strip().lower()
            url = child.get("url", "").strip()
            kind = child.get("type", "").strip().lower()
            if url and not kind and medium == "audio":
                kind = "audio/mpeg"
            duration = parse_duration(child.get("duration", ""))
            if medium and medium != "audio" and not kind.startswith("audio/"):
                continue
        else:
            continue
        if not url:
            continue
        absolute = urllib.parse.urljoin(base_url, url)
        if not valid_url(absolute):
            continue
        if kind and not kind.startswith("audio/"):
            # Some shows tag enclosures as generic binary or video/mp4; an
            # enclosure on a podcast item is still the episode audio.
            if name == "enclosure" and kind not in (
                "application/octet-stream",
                "binary/octet-stream",
                "video/mp4",
                "video/mpeg",
            ):
                continue
        return absolute, kind or "audio/mpeg", duration
    return "", "", 0


def image_href(node, base_url):
    """An image URL from itunes:image, <image><url> or media:thumbnail."""
    for child in node:
        name = local(child.tag).lower()
        url = ""
        if name == "image":
            url = child.get("href", "").strip()
            if not url:
                url = child_text(child, "url")
        elif name == "thumbnail":
            url = child.get("url", "").strip()
        if url:
            absolute = urllib.parse.urljoin(base_url, url)
            if valid_url(absolute):
                return absolute
    return ""


def podcast_fields(node, base_url, channel_image):
    """Podcast metadata for an item/entry, or {} when it has no audio."""
    audio, audio_type, duration = audio_href(node, base_url)
    if not audio:
        return {}
    if not duration:
        duration = parse_duration(child_text(node, "duration"))
    summary = child_text(node, "summary", "description", "subtitle")
    summary = rich_summary(summary, MAX_ARTICLE_CHARS)
    image = image_href(node, base_url) or channel_image
    return {
        "audio": audio,
        "audioType": audio_type,
        "duration": duration,
        "summary": summary,
        "image": image,
    }


def parse_feed(data, base_url):
    """Return (title, site url, posts) for an RSS 2.0, RSS 1.0 or Atom feed."""
    try:
        root = ET.fromstring(data)
    except ET.ParseError as error:
        raise FeedError("Not a valid feed (" + str(error) + ")")
    kind = local(root.tag).lower()
    posts = []
    site = ""
    if kind == "feed":  # Atom
        title = clean_text(child_text(root, "title"))
        site = atom_link(root)
        channel_image = image_href(root, base_url)
        for entry in root:
            if local(entry.tag) != "entry":
                continue
            link = atom_link(entry)
            post = {
                "guid": child_text(entry, "id") or link,
                "title": clean_text(child_text(entry, "title")),
                "link": urllib.parse.urljoin(base_url, link) if link else "",
                "date": parse_date(
                    child_text(entry, "published", "updated", "date")
                ),
            }
            post.update(podcast_fields(entry, base_url, channel_image))
            posts.append(post)
    elif kind in ("rss", "rdf"):
        channel = next((c for c in root if local(c.tag) == "channel"), root)
        title = clean_text(child_text(channel, "title"))
        site = child_text(channel, "link")
        channel_image = image_href(channel, base_url)
        items = [c for c in channel if local(c.tag) == "item"]
        if kind == "rdf":  # RSS 1.0 puts the items beside the channel
            items = [c for c in root if local(c.tag) == "item"]
        for item in items:
            link = child_text(item, "link")
            post = {
                "guid": child_text(item, "guid") or link,
                "title": clean_text(child_text(item, "title")),
                "link": urllib.parse.urljoin(base_url, link) if link else "",
                "date": parse_date(
                    child_text(item, "pubDate", "date", "published", "updated")
                ),
            }
            post.update(podcast_fields(item, base_url, channel_image))
            posts.append(post)
    else:
        raise FeedError("Not a feed")
    out = []
    for post in posts:
        if not post["title"]:
            post["title"] = clean_text(post["link"]) or "(untitled)"
        if not post["guid"]:
            post["guid"] = post["link"] or post["title"]
        if not valid_url(post["link"]):
            post["link"] = ""
        out.append(post)
    return title, urllib.parse.urljoin(base_url, site) if site else "", out


# --------------------------------------------------------------- X accounts ---

NEXT_DATA = re.compile(
    r'<script[^>]*\bid=["\']__NEXT_DATA__["\'][^>]*>(.*?)</script>', re.S | re.I
)
X_HANDLE = re.compile(r"^[A-Za-z0-9_]{1,15}$")


def valid_x_handle(handle):
    return bool(X_HANDLE.match(handle or "")) and handle.casefold() not in X_RESERVED


def x_handle_from_input(text):
    """The public X handle in `@name`, `x.com/name` or `twitter.com/name`."""
    text = (text or "").strip()
    if text.startswith("@"):
        handle = text[1:]
        return handle if valid_x_handle(handle) else None
    candidate = text if "://" in text else "https://" + text
    try:
        parts = urllib.parse.urlsplit(candidate)
    except ValueError:
        return None
    if parts.scheme not in ("http", "https"):
        return None
    host = parts.netloc.lower()
    if host.startswith("www."):
        host = host[4:]
    if host not in X_HOSTS:
        return None
    segments = [part for part in parts.path.split("/") if part]
    if not segments:
        return None
    handle = segments[0][1:] if segments[0].startswith("@") else segments[0]
    return handle if valid_x_handle(handle) else None


def clean_tweet_text(text, limit=MAX_ARTICLE_CHARS):
    if not text:
        return ""
    return html.unescape(html.unescape(text)).strip()[:limit]


def as_int(value, default=0):
    try:
        return int(value)
    except (TypeError, ValueError):
        return default


def pick_x_mp4(variants):
    """The best reasonably sized MP4 variant (avoid 4K streams when possible)."""
    mp4 = [
        v
        for v in (variants if isinstance(variants, list) else [])
        if isinstance(v, dict)
        and v.get("content_type") == "video/mp4"
        and actual_url(str(v.get("url") or ""))
    ]
    if not mp4:
        return None
    reasonable = [
        v
        for v in mp4
        if 0 < as_int(v.get("bitrate"), 0) <= X_MEDIA_BITRATE_CAP
    ]
    if reasonable:
        return max(reasonable, key=lambda v: as_int(v.get("bitrate"), 0))
    return min(mp4, key=lambda v: as_int(v.get("bitrate"), 0) or 10**12)


def parse_x_media(tweet):
    """Photo and video attachments of a tweet, ready for the reader."""
    entities = tweet.get("extended_entities", {})
    if not isinstance(entities, dict) or not entities.get("media"):
        entities = tweet.get("entities", {})
    raw = entities.get("media", []) if isinstance(entities, dict) else []
    out = []
    seen = set()
    for item in raw if isinstance(raw, list) else []:
        if not isinstance(item, dict):
            continue
        kind = str(item.get("type") or "").lower()
        info = item.get("original_info", {})
        info = info if isinstance(info, dict) else {}
        width = as_int(info.get("width"))
        height = as_int(info.get("height"))
        if kind == "photo":
            url = str(
                item.get("media_url_https") or item.get("media_url") or ""
            ).strip()
            if not actual_url(url) or url in seen:
                continue
            seen.add(url)
            out.append({"type": "photo", "url": url, "width": width, "height": height})
            continue
        if kind not in ("video", "animated_gif"):
            continue
        video_info = item.get("video_info", {})
        video_info = video_info if isinstance(video_info, dict) else {}
        best = pick_x_mp4(video_info.get("variants", []))
        if not best:
            continue
        url = str(best.get("url") or "").strip()
        if not url or url in seen:
            continue
        seen.add(url)
        ratio = video_info.get("aspect_ratio", [])
        if (width <= 0 or height <= 0) and isinstance(ratio, list) and len(ratio) == 2:
            width = as_int(ratio[0])
            height = as_int(ratio[1])
        poster = str(item.get("media_url_https") or "").strip()
        if not actual_url(poster):
            poster = ""
        out.append(
            {
                "type": "animated_gif" if kind == "animated_gif" else "video",
                "url": url,
                "poster": poster,
                "width": width,
                "height": height,
                "duration": as_int(video_info.get("duration_millis")),
            }
        )
    return out


def actual_url(url):
    try:
        parts = urllib.parse.urlsplit(url)
    except ValueError:
        return False
    return parts.scheme in ("http", "https") and bool(parts.netloc)


def fetch_fx_media(link):
    """Media for a saved tweet via the public fxtwitter mirror.

    Returns None when the lookup failed (so it can be retried later), or a
    list (possibly empty when the tweet truly has no attachments)."""
    match = X_STATUS_PATH.search(link or "")
    if not match:
        return []
    try:
        data, _, _ = fetch(
            FX_STATUS_URL.format(match.group(1)),
            {"Accept": "application/json"},
        )
        payload = json.loads(data.decode("utf-8", "replace"))
    except (FeedError, urllib.error.URLError, OSError, ValueError):
        return None
    tweet = payload.get("tweet") if isinstance(payload, dict) else None
    if not isinstance(tweet, dict):
        return None
    block = tweet.get("media")
    block = block if isinstance(block, dict) else {}
    items = block.get("all")
    if not isinstance(items, list):
        items = []
        for key in ("photos", "videos", "gifs"):
            part = block.get(key)
            if isinstance(part, list):
                items.extend(part)
    out = []
    seen = set()
    for item in items:
        if not isinstance(item, dict):
            continue
        kind = str(item.get("type") or "").lower()
        width = as_int(item.get("width"))
        height = as_int(item.get("height"))
        if kind == "photo":
            url = str(item.get("url") or "").strip()
            if not actual_url(url) or url in seen:
                continue
            seen.add(url)
            out.append({"type": "photo", "url": url, "width": width, "height": height})
            continue
        if kind not in ("video", "gif", "animated_gif"):
            continue
        variants = item.get("variants")
        if not isinstance(variants, list):
            formats = item.get("formats")
            variants = [
                {
                    "content_type": "video/mp4",
                    "bitrate": as_int(f.get("bitrate"), 0),
                    "url": f.get("url"),
                }
                for f in (formats if isinstance(formats, list) else [])
                if isinstance(f, dict) and f.get("container") == "mp4"
            ]
        best = pick_x_mp4(variants)
        if best is None:
            direct = str(item.get("url") or "").strip()
            if not actual_url(direct):
                continue
            url = direct
        else:
            url = str(best.get("url") or "").strip()
        if not url or url in seen:
            continue
        seen.add(url)
        poster = str(item.get("thumbnail_url") or "").strip()
        if not actual_url(poster):
            poster = ""
        try:
            duration = int(float(item.get("duration") or 0) * 1000)
        except (TypeError, ValueError):
            duration = 0
        out.append(
            {
                "type": "animated_gif" if kind in ("gif", "animated_gif") else "video",
                "url": url,
                "poster": poster,
                "width": width,
                "height": height,
                "duration": duration,
            }
        )
    return out


def parse_x_timeline(data, handle):
    """(title, site, posts, avatar) from X's public syndication timeline page.

    Raises FeedError when the account is missing, private or X returned no
    usable timeline. Only public accounts work; no login or API key is used.
    """
    page = data.decode("utf-8", "replace") if isinstance(data, bytes) else str(data)
    match = NEXT_DATA.search(page)
    if not match:
        raise FeedError("X did not return a public timeline")
    try:
        payload = json.loads(match.group(1))
    except (TypeError, ValueError):
        raise FeedError("X returned an unreadable timeline")
    props = payload.get("props", {}) if isinstance(payload, dict) else {}
    page_props = props.get("pageProps", {}) if isinstance(props, dict) else {}
    context = (
        page_props.get("contextProvider", {}) if isinstance(page_props, dict) else {}
    )
    if isinstance(context, dict) and context.get("hasResults") is False:
        raise FeedError("No public X account named @" + handle)
    timeline = page_props.get("timeline", {}) if isinstance(page_props, dict) else {}
    entries = timeline.get("entries", []) if isinstance(timeline, dict) else []
    if not isinstance(entries, list):
        entries = []

    screen = handle
    display = ""
    avatar = ""
    posts = []
    for entry in entries:
        if not isinstance(entry, dict) or entry.get("type") != "tweet":
            continue
        content = entry.get("content", {})
        tweet = content.get("tweet", {}) if isinstance(content, dict) else {}
        if not isinstance(tweet, dict):
            continue
        tid = str(tweet.get("id_str") or tweet.get("id") or "").strip()
        if not tid:
            continue
        user = tweet.get("user", {}) if isinstance(tweet.get("user"), dict) else {}
        user_screen = str(user.get("screen_name") or "").strip()
        if user_screen.casefold() == handle.casefold():
            screen = user_screen
            display = str(user.get("name") or "").strip() or display
            avatar = str(user.get("profile_image_url_https") or "").strip() or avatar
        raw_text = str(tweet.get("full_text") or tweet.get("text") or "")
        media = parse_x_media(tweet)
        # X appends t.co links for attached media; the reader shows the media
        # itself, so keep those short links out of the tweet text.
        media_entities = tweet.get("extended_entities", {})
        if not isinstance(media_entities, dict) or not media_entities.get("media"):
            media_entities = tweet.get("entities", {})
        raw_media = (
            media_entities.get("media", []) if isinstance(media_entities, dict) else []
        )
        for item in raw_media if isinstance(raw_media, list) else []:
            short = str(item.get("url") or "").strip() if isinstance(item, dict) else ""
            if short:
                raw_text = raw_text.replace(short, "")
        raw_text = re.sub(r"[ \t]+\n", "\n", raw_text)
        raw_text = re.sub(r"[ \t]{2,}", " ", raw_text)
        raw_text = re.sub(r"\n{3,}", "\n\n", raw_text).strip()
        text = clean_tweet_text(raw_text)
        if any(m["type"] == "video" for m in media):
            fallback = "Video"
        elif any(m["type"] == "animated_gif" for m in media):
            fallback = "GIF"
        elif media:
            fallback = "Photo"
        else:
            fallback = "(untitled)"
        permalink = str(tweet.get("permalink") or "").strip()
        if permalink.startswith(("http://", "https://")):
            link = permalink
        elif permalink:
            link = urllib.parse.urljoin("https://x.com/", permalink.lstrip("/"))
        else:
            link = "https://x.com/%s/status/%s" % (urllib.parse.quote(handle), tid)
        post = {
            "guid": tid,
            "title": clean_text(text, MAX_TITLE) or fallback,
            "link": link,
            "date": parse_date(tweet.get("created_at", "")),
            "content": text,
        }
        if media:
            post["media"] = media
        posts.append(post)

    title = (display + " (@" + screen + ")") if display else "@" + screen
    site = "https://x.com/" + urllib.parse.quote(screen)
    return title, site, posts, avatar


# -------------------------------------------------------- YouTube channels ---

YT_HOSTS = {"youtube.com", "www.youtube.com", "m.youtube.com"}
YT_CHANNEL_ID = re.compile(r"^UC[A-Za-z0-9_-]{22}$")
YT_VIDEO_ID = re.compile(r"^[A-Za-z0-9_-]{11}$")
YT_FEED_URL = "https://www.youtube.com/feeds/videos.xml?channel_id={}"
YT_DLP_TIMEOUT = 40
YT_LIMIT = 15  # what YouTube's own feed holds
MAX_VIDEO_TEXT = 3000
# Skips the cookie consent page shown in some countries.
YT_HEADERS = {"Accept": "text/html,*/*;q=0.5", "Cookie": "SOCS=CAI"}
YT_PAGE_ID = (
    re.compile(r'channel_id=(UC[A-Za-z0-9_-]{22})'),
    re.compile(r'"externalId":"(UC[A-Za-z0-9_-]{22})"'),
    re.compile(r'rel="canonical" href="https://www\.youtube\.com/channel/(UC[A-Za-z0-9_-]{22})"'),
)


def youtube_channel_from_input(text):
    """The channel page for a YouTube channel address, or None.

    Accepts youtube.com/@name, /channel/UC..., /c/name, /user/name (with or
    without a tab such as /videos), the channel's feed address, and yt:@name.
    A bare @name still means an X account."""
    text = (text or "").strip()
    if text.lower().startswith("yt:"):
        name = text[3:].strip().lstrip("@")
        if not name or re.search(r"[\s/?#]", name):
            return None
        return "https://www.youtube.com/@" + urllib.parse.quote(name, safe="%")
    try:
        parts = urllib.parse.urlsplit(text if "://" in text else "https://" + text)
    except ValueError:
        return None
    if parts.scheme not in ("http", "https", "feed"):
        return None
    if parts.netloc.lower() not in YT_HOSTS:
        return None
    path = [p for p in parts.path.split("/") if p]
    if not path:
        return None
    base = "https://www.youtube.com/"
    if path == ["feeds", "videos.xml"]:
        cid = urllib.parse.parse_qs(parts.query).get("channel_id", [""])[0]
        return base + "channel/" + cid if YT_CHANNEL_ID.match(cid) else None
    if path[0].startswith("@") and len(path[0]) > 1:
        return base + urllib.parse.quote(path[0], safe="@%")
    if len(path) > 1 and path[0] in ("channel", "c", "user"):
        if path[0] == "channel" and not YT_CHANNEL_ID.match(path[1]):
            return None
        return base + path[0] + "/" + urllib.parse.quote(path[1], safe="%")
    return None


def youtube_channel_id(feed):
    """The channel behind a saved feed, "" if it is not a YouTube channel.
    Also covers feed addresses added before channels were supported."""
    if feed.get("channelId"):
        return feed["channelId"]
    page = youtube_channel_from_input(feed.get("url", "")) or ""
    cid = page.rsplit("/", 1)[-1]
    return cid if YT_CHANNEL_ID.match(cid) else ""


def small_avatar(url):
    return re.sub(r"=s\d+", "=s88", url or "")


def run_ytdlp(url, limit):
    """One channel tab as yt-dlp sees it. Raises FeedError."""
    binary = shutil.which("yt-dlp")
    if not binary:
        raise FeedError("Install yt-dlp to read this channel")
    try:
        done = subprocess.run(
            [binary, "--flat-playlist", "-J", "--no-warnings",
             "--playlist-end", str(limit),
             "--extractor-args", "youtubetab:approximate_date", "--", url],
            stdin=subprocess.DEVNULL, stdout=subprocess.PIPE,
            stderr=subprocess.PIPE, timeout=YT_DLP_TIMEOUT, check=False,
        )
        data = json.loads(done.stdout)
    except (subprocess.TimeoutExpired, OSError, ValueError):
        raise FeedError("yt-dlp could not read this channel")
    if done.returncode != 0 or not isinstance(data, dict):
        raise FeedError("yt-dlp could not read this channel")
    return data


def ytdlp_avatar(data):
    thumbs = [t for t in data.get("thumbnails") or [] if isinstance(t, dict)]
    for thumb in thumbs:
        if thumb.get("id") == "avatar_uncropped":
            return small_avatar(thumb.get("url", ""))
    return ""


def resolve_youtube(page_url):
    """(channel id, avatar address) for a channel page. Raises FeedError."""
    known = page_url.rsplit("/", 1)[-1]
    known = known if YT_CHANNEL_ID.match(known) else ""
    page = ""
    try:
        data, _, _ = fetch(page_url, YT_HEADERS, truncate=True)
        page = data.decode("utf-8", "replace")
    except (FeedError, urllib.error.URLError, OSError):
        pass
    cid = known
    for pattern in YT_PAGE_ID:
        match = None if cid else pattern.search(page)
        if match:
            cid = match.group(1)
    image = re.search(r'<meta property="og:image" content="([^"]+)"', page)
    avatar = small_avatar(html.unescape(image.group(1))) if image else ""
    if not cid:
        data = run_ytdlp(page_url + "/videos", 1)
        cid = str(data.get("channel_id") or "")
        avatar = avatar or ytdlp_avatar(data)
    if not YT_CHANNEL_ID.match(cid):
        raise FeedError("Could not find that YouTube channel")
    return cid, avatar


def youtube_details(data):
    """{guid: description} from a channel's Atom feed."""
    out = {}
    for entry in ET.fromstring(data):
        if local(entry.tag) != "entry":
            continue
        text = next(
            (n.text for n in entry.iter() if local(n.tag) == "description"), ""
        )
        out[child_text(entry, "id")] = (text or "").strip()[:MAX_VIDEO_TEXT]
    return out


def youtube_from_ytdlp(cid):
    """(title, posts) from the channel's Videos tab. Dates are approximate."""
    data = run_ytdlp("https://www.youtube.com/channel/%s/videos" % cid, YT_LIMIT)
    posts = []
    for entry in data.get("entries") or []:
        if not isinstance(entry, dict):
            continue
        vid = str(entry.get("id") or "")
        if not YT_VIDEO_ID.match(vid):
            continue
        post = {
            "guid": "yt:video:" + vid,  # the same id the Atom feed uses
            "title": clean_text(entry.get("title")) or "(untitled)",
            "link": "https://www.youtube.com/watch?v=" + vid,
            "date": as_int(entry.get("timestamp")) * 1000,
        }
        text = str(entry.get("description") or "").strip()[:MAX_VIDEO_TEXT]
        if text:
            post["content"] = text
        posts.append(post)
    title = clean_text(data.get("channel") or data.get("uploader"))
    return title, posts


def fetch_youtube(cid, headers=None):
    """The channel's latest videos: from YouTube's feed, or through yt-dlp
    when the feed fails. Raises FeedError, or HTTPError for "not modified"."""
    result = {"site": "https://www.youtube.com/channel/" + cid,
              "etag": "", "modified": ""}
    try:
        data, final, response = fetch(YT_FEED_URL.format(cid), headers)
        title, _, posts = parse_feed(data, final)
        texts = youtube_details(data)
        for post in posts:
            if texts.get(post["guid"]):
                post["content"] = texts[post["guid"]]
        result.update(etag=response.get("ETag", ""),
                      modified=response.get("Last-Modified", ""))
    except FeedError as error:
        try:
            title, posts = youtube_from_ytdlp(cid)
        except FeedError as fallback:
            raise FeedError("%s (%s)" % (fallback, error))
    result.update(title=title, posts=posts)
    return result


def youtube_video_id(link):
    try:
        parts = urllib.parse.urlsplit(link)
    except ValueError:
        return ""
    if parts.netloc.lower() not in YT_HOSTS:
        return ""
    if parts.path.startswith("/shorts/"):
        vid = parts.path.split("/")[2]
    else:
        vid = urllib.parse.parse_qs(parts.query).get("v", [""])[0]
    return vid if YT_VIDEO_ID.match(vid) else ""


def youtube_article(post, feed, vid):
    """What the reader shows for a video: thumbnail and description."""
    text = post.get("content", "")
    return {
        "ok": True,
        "id": post["id"],
        "title": post.get("title", "Video"),
        "url": post["link"],
        "content": text,
        "engine": "youtube",
        "videoId": vid,
        "note": "",
        "blocks": [{"type": "p", "text": line.strip()}
                   for line in text.splitlines() if line.strip()][:MAX_BLOCKS],
        "image": "https://i.ytimg.com/vi/%s/hqdefault.jpg" % vid,
        "media": [],
        "author": feed.get("title", ""),
        "site": "YouTube",
        "minutes": 0,
    }


# -------------------------------------------------------------- networking ---


def valid_url(url):
    try:
        parts = urllib.parse.urlsplit(url)
    except ValueError:
        return False
    return parts.scheme in ("http", "https") and bool(parts.netloc)


class WebRedirects(urllib.request.HTTPRedirectHandler):
    """Follow redirects, but only to the web."""

    def redirect_request(self, req, fp, code, msg, headers, newurl):
        if not valid_url(newurl):
            raise urllib.error.URLError("Redirect to an unsupported address")
        return super().redirect_request(req, fp, code, msg, headers, newurl)


OPENER = urllib.request.build_opener(WebRedirects)


def fetch(url, headers=None, limit=MAX_BYTES, truncate=False):
    """GET `url`. Returns (bytes, final url, response headers). Raises
    FeedError with a short message a person can read. With truncate=True a
    body larger than limit is cut to limit instead of rejected."""
    if not valid_url(url):
        raise FeedError("Only http and https addresses work")
    request = urllib.request.Request(
        url,
        headers={
            "User-Agent": USER_AGENT,
            "Accept": "application/rss+xml, application/atom+xml, application/xml, text/xml, */*;q=0.5",
            "Accept-Encoding": "identity",
            **(headers or {}),
        },
    )
    try:
        with OPENER.open(request, timeout=TIMEOUT) as response:
            data = response.read(limit if truncate else limit + 1)
            if not truncate and len(data) > limit:
                raise FeedError("The feed is too large")
            return data, response.geturl(), response.headers
    except urllib.error.HTTPError as error:
        if error.code == 304:
            raise
        retry_after = 0
        raw_retry = ""
        try:
            raw_retry = (
                (error.headers.get("Retry-After") or "").strip()
                if error.headers
                else ""
            )
        except (AttributeError, OSError):
            pass
        if raw_retry:
            try:
                retry_after = max(0, int(raw_retry))
            except ValueError:
                try:
                    when = email.utils.parsedate_to_datetime(raw_retry)
                    if when.tzinfo is None:
                        when = when.replace(tzinfo=timezone.utc)
                    retry_after = max(
                        0, int((when - datetime.now(timezone.utc)).total_seconds())
                    )
                except (TypeError, ValueError, OverflowError):
                    retry_after = 0
        if not retry_after and error.headers:
            # X reports its limit window as a Unix timestamp.
            raw_reset = (error.headers.get("x-rate-limit-reset") or "").strip()
            if raw_reset:
                try:
                    retry_after = max(0, int(raw_reset) - int(time.time()))
                except ValueError:
                    retry_after = 0
        raise FeedError(
            "HTTP %d" % error.code, code=error.code, retry_after=retry_after
        )
    except urllib.error.URLError as error:
        raise FeedError(str(error.reason)[:80] or "Could not connect")
    except (TimeoutError, OSError):
        raise FeedError("Timed out")


# ------------------------------------------------------------- podcasts ---

PODCAST_BROWSER_UA = (
    "Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 "
    "(KHTML, like Gecko) Chrome/124.0.0.0 Safari/537.36"
)
CASTBOX_PERMUTE = (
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


def apple_podcast_id(url):
    try:
        parts = urllib.parse.urlsplit(url)
    except ValueError:
        return ""
    host = parts.netloc.lower()
    if host != "podcasts.apple.com" and not host.endswith(".podcasts.apple.com"):
        return ""
    found = re.search(r"/id(\d+)", parts.path)
    if found:
        return found.group(1)
    query = urllib.parse.parse_qs(parts.query)
    value = (query.get("id") or query.get("i") or [""])[0]
    return value if value.isdigit() else ""


def resolve_apple_podcast(url):
    show_id = apple_podcast_id(url)
    if not show_id:
        raise FeedError("That Apple Podcasts link has no show id")
    api = os.environ.get("QS_ITUNES_API", "https://itunes.apple.com").rstrip("/")
    headers = {"Accept": "application/json"}
    last_error = ""
    for entity in ("podcast", "podcastEpisode"):
        query = urllib.parse.urlencode({"id": show_id, "entity": entity})
        try:
            data, _, _ = fetch(
                api + "/lookup?" + query,
                headers,
                limit=1024 * 1024,
            )
        except FeedError as error:
            last_error = str(error)
            continue
        try:
            payload = json.loads(data.decode("utf-8", "replace"))
        except ValueError:
            last_error = "Apple Podcasts did not answer with JSON"
            continue
        results = payload.get("results") if isinstance(payload, dict) else None
        for result in results or []:
            if not isinstance(result, dict):
                continue
            feed = result.get("feedUrl", "")
            if isinstance(feed, str) and valid_url(feed):
                return feed
    if last_error and last_error != "Apple Podcasts did not answer with JSON":
        raise FeedError("Could not look up that Apple Podcasts show: " + last_error)
    raise FeedError("Could not find an RSS feed for that Apple Podcasts show")


def castbox_ids(url):
    try:
        parts = urllib.parse.urlsplit(url)
    except ValueError:
        return "", ""
    path = parts.path
    query = urllib.parse.parse_qs(parts.query)
    found = re.search(r"/ch/(\d+)/ep/(\d+)", path)
    if found:
        return found.group(1), found.group(2)
    nums = re.findall(r"(?:^|[-/])id(\d+)", path)
    cid = eid = ""
    if ("/episode/" in path or "/app/castbox/player/" in path) and len(nums) >= 2:
        cid, eid = nums[-2], nums[-1]
    elif nums and ("/channel/" in path or "/episode/" in path):
        cid = nums[-1]
    if not eid:
        for key in ("eid", "episode_id"):
            match = re.search(r"\d+", (query.get(key) or [""])[0])
            if match:
                eid = match.group(0)
                break
    if not cid:
        for key in ("cid", "channel_id"):
            match = re.search(r"\d+", (query.get(key) or [""])[0])
            if match:
                cid = match.group(0)
                break
    return cid, eid


def castbox_signed(params):
    values = {key: str(value) for key, value in params.items()}
    values.update(web="1", r="1")
    day = datetime.now(timezone.utc).strftime("%Y%m%d")
    canonical = "&".join(f"{key}={values[key]}" for key in sorted(values))
    digest = hashlib.md5((canonical + "evst" + day).encode()).hexdigest()
    values["m"] = day
    values["n"] = "".join(digest[index] for index in CASTBOX_PERMUTE)
    return urllib.parse.urlencode(values)


def castbox_api(endpoint, params):
    api = os.environ.get("QS_CB_API", "https://everest.castbox.fm").rstrip("/")
    url = api + "/" + endpoint.lstrip("/") + "?" + castbox_signed(params)
    data, _, _ = fetch(
        url,
        {
            "Accept": "application/json",
            "X-Web": "true",
            "Referer": "https://castbox.fm/",
            "User-Agent": PODCAST_BROWSER_UA,
        },
        limit=1024 * 1024,
    )
    try:
        payload = json.loads(data.decode("utf-8", "replace"))
    except ValueError:
        raise FeedError("Castbox did not answer with JSON")
    if not isinstance(payload, dict) or payload.get("code") != 0:
        detail = payload.get("msg") if isinstance(payload, dict) else ""
        detail = detail if isinstance(detail, str) and detail and detail != "OK" else ""
        raise FeedError("Castbox API error" + (": " + detail if detail else ""))
    return payload.get("data") if isinstance(payload.get("data"), dict) else {}


def resolve_castbox(url):
    cid, eid = castbox_ids(url)
    if not cid and not eid:
        raise FeedError("That Castbox link has no channel or episode id")
    try:
        if not cid:
            episode = castbox_api(
                "data/episode/v4", {"eid": eid, "raw": "1"}
            )
            cid = str(
                episode.get("cid")
                or (episode.get("channel") or {}).get("cid")
                or ""
            )
            if not cid:
                raise FeedError("Castbox did not say which channel that episode belongs to")
        channel = castbox_api("data/channel/v3", {"cid": cid})
    except FeedError:
        raise
    rss_url = channel.get("rss_url")
    if not isinstance(rss_url, str) or not valid_url(rss_url):
        raise FeedError("That Castbox channel has no RSS feed")
    return rss_url


def resolve_podcast_feed(url):
    """Turn an Apple Podcasts or Castbox page address into its RSS feed."""
    try:
        host = urllib.parse.urlsplit(url).netloc.lower().split(":")[0]
    except ValueError:
        return url
    if host == "podcasts.apple.com" or host.endswith(".podcasts.apple.com"):
        return resolve_apple_podcast(url)
    if host == "castbox.fm" or host.endswith(".castbox.fm"):
        return resolve_castbox(url)
    return url


class ArticleTextExtractor(HTMLParser):
    """Extract the readable part of an HTML page without rendering markup.

    Prefer semantic article/main containers (and common content wrappers),
    while retaining a body-text fallback for simpler sites. Navigation,
    scripts, forms, adverts and other page chrome are ignored.

    Besides the flat `text`, `blocks()` gives the article as a list of
    {"type": "p" | "heading" | "quote" | "li" | "pre", "text": ..., "level": n}
    so the reader can lay headings, quotes and lists out properly, and
    `meta` holds the lead image, author and site name the page declares.
    """

    BLOCKS = {
        "address",
        "article",
        "blockquote",
        "br",
        "dd",
        "div",
        "dl",
        "dt",
        "figcaption",
        "h1",
        "h2",
        "h3",
        "h4",
        "h5",
        "h6",
        "hr",
        "li",
        "main",
        "ol",
        "p",
        "pre",
        "section",
        "table",
        "td",
        "th",
        "tr",
        "ul",
    }
    SKIP = {
        "script",
        "style",
        "noscript",
        "svg",
        "nav",
        "footer",
        "header",
        "aside",
        "form",
        "button",
        "iframe",
        "object",
        "canvas",
        "template",
    }
    VOID = {
        "area",
        "base",
        "br",
        "col",
        "embed",
        "hr",
        "img",
        "input",
        "link",
        "meta",
        "param",
        "source",
        "track",
        "wbr",
    }
    PRIMARY_CLASS = re.compile(
        r"(?:^|[-_ ])(?:article|content|entry|post|story|main)(?:$|[-_ ])", re.I
    )
    NOISE_CLASS = re.compile(
        r"(?:^|[-_ ])(?:ad|ads|advert|banner|breadcrumb|cookie|menu|nav|"
        r"header|newsletter|related|share|sidebar|social|toolbar)(?:$|[-_ ])",
        re.I,
    )
    META_KEYS = {
        "og:image": "image",
        "og:image:url": "image",
        "og:image:secure_url": "image",
        "twitter:image": "image",
        "twitter:image:src": "image",
        "author": "author",
        "og:site_name": "site",
    }
    HEADING_LEVEL = {"h1": 1, "h2": 1, "h3": 2}

    def __init__(self):
        super().__init__(convert_charrefs=True)
        self.primary = []
        self.fallback = []
        self.title_parts = []
        self.primary_depth = 0
        self.saw_primary = False
        self.skip_depth = 0
        self.in_body = False
        self.in_title = False
        self.tag_stack = []
        # Block-by-block copy of the same text.
        self.buf_primary = []
        self.buf_fallback = []
        self.blocks_primary = []
        self.blocks_fallback = []
        self.kind = "p"
        self.level = 0
        self.meta = {}
        # Characters of the current block that sit inside a link.
        self.link_depth = 0
        self.links_primary = 0
        self.links_fallback = 0

    # -- blocks ---------------------------------------------------------------
    def _set_kind(self):
        """What the innermost open tag makes of the text that follows."""
        self.kind, self.level = "p", 0
        for tag, _ in reversed(self.tag_stack):
            if len(tag) == 2 and tag[0] == "h" and tag[1] in "123456":
                self.kind, self.level = "heading", self.HEADING_LEVEL.get(tag, 3)
                return
            if tag in ("pre", "li", "blockquote"):
                self.kind = {"pre": "pre", "li": "li", "blockquote": "quote"}[tag]
                return

    def _flush(self):
        for buf, out, linked in (
            (self.buf_primary, self.blocks_primary, "links_primary"),
            (self.buf_fallback, self.blocks_fallback, "links_fallback"),
        ):
            link_chars = getattr(self, linked)
            setattr(self, linked, 0)
            if not buf:
                continue
            raw = "".join(buf).replace("\xa0", " ")
            buf.clear()
            if self.kind == "pre":
                text = "\n".join(
                    line.rstrip() for line in raw.strip("\n").splitlines()
                ).strip("\n")
                if not text.strip():
                    continue
            else:
                lines = [SPACE.sub(" ", line).strip() for line in raw.split("\n")]
                text = "\n".join(line for line in lines if line)
                if len(text) < 2:
                    continue
            block = {
                "type": self.kind,
                "text": text,
                "links": min(1.0, link_chars / max(1, len(text))),
            }
            if self.kind == "heading":
                block["level"] = self.level
            out.append(block)

    def _put(self, data):
        linked = len(data.strip()) if self.link_depth else 0
        if self.primary_depth:
            self.primary.append(data)
            self.buf_primary.append(data)
            self.links_primary += linked
        else:
            self.fallback.append(data)
            self.buf_fallback.append(data)
            self.links_fallback += linked

    def _text_boundary(self):
        target = self.primary if self.primary_depth else self.fallback
        if target and not target[-1].endswith("\n"):
            target.append("\n")

    def _boundary(self):
        self._flush()
        self._text_boundary()

    def handle_starttag(self, tag, attrs):
        attrs = dict(attrs)
        if self.skip_depth:
            if tag not in self.VOID:
                self.skip_depth += 1
            return

        if tag == "meta":
            key = (attrs.get("property") or attrs.get("name") or "").strip().lower()
            value = (attrs.get("content") or "").strip()
            if key in self.META_KEYS and value:
                self.meta.setdefault(self.META_KEYS[key], value[:1000])
            return

        classes = ((attrs.get("class") or "") + " " + (attrs.get("id") or "")).strip()
        role = (attrs.get("role") or "").lower()
        hidden = (
            "hidden" in attrs
            or (attrs.get("aria-hidden") or "").lower() == "true"
            or (attrs.get("type") or "").lower() == "hidden"
        )
        if tag in self.SKIP or hidden or self.NOISE_CLASS.search(classes):
            if tag not in self.VOID:
                self.skip_depth = 1
            return

        if tag == "body":
            self.in_body = True
        if tag == "title":
            self.in_title = True

        primary = (
            tag in ("article", "main")
            or role == "main"
            or (attrs.get("itemprop") or "").lower() == "articlebody"
            or bool(self.PRIMARY_CLASS.search(classes))
        )
        if primary:
            self.saw_primary = True
            self.primary_depth += 1
        if tag not in self.VOID:
            self.tag_stack.append((tag, primary))
        if tag == "a":
            self.link_depth += 1
        if tag == "br":
            # A line break inside a block, not a new block.
            self._text_boundary()
            for buf in (self.buf_primary, self.buf_fallback):
                if buf:
                    buf.append("\n")
        elif tag in self.BLOCKS:
            self._boundary()
            self._set_kind()

    def handle_endtag(self, tag):
        if self.skip_depth:
            self.skip_depth = max(0, self.skip_depth - 1)
            return
        if tag == "title":
            self.in_title = False
        # Close through the matching open tag. This also handles common
        # wrappers such as <div class="article-content">, not only <main>.
        match = next(
            (
                i
                for i in range(len(self.tag_stack) - 1, -1, -1)
                if self.tag_stack[i][0] == tag
            ),
            -1,
        )
        if match >= 0:
            closed = self.tag_stack[match:]
            del self.tag_stack[match:]
            self.link_depth = max(
                0, self.link_depth - sum(1 for name, _ in closed if name == "a")
            )
            self.primary_depth = max(
                0, self.primary_depth - sum(1 for _, primary in closed if primary)
            )
        if tag in self.BLOCKS and tag != "br":
            self._boundary()
            self._set_kind()

    def handle_data(self, data):
        if self.skip_depth:
            return
        if not data.strip():
            # Keep the space between "<b>one</b> <i>two</i>" (and a code
            # block's own line breaks), but never lead a block with one.
            if self.in_title:
                return
            target = self.primary if self.primary_depth else self.fallback
            if self.kind == "pre" and target:
                self._put(data)
            elif target and not target[-1].endswith(("\n", " ")):
                self._put(" ")
            return
        if self.in_title:
            self.title_parts.append(data)
            return
        self._put(data)

    @staticmethod
    def _format(parts):
        raw = "".join(parts).replace("\xa0", " ")
        lines = [SPACE.sub(" ", line).strip() for line in raw.splitlines()]
        out = []
        for line in lines:
            if line:
                out.append(line)
            elif out and out[-1] != "":
                out.append("")
        return "\n".join(out).strip()

    @property
    def title(self):
        return self._format(self.title_parts).replace("\n", " ")

    @property
    def text(self):
        preferred = self._format(self.primary)
        fallback = self._format(self.fallback)
        # A meaningful article container wins; otherwise use body text.
        return (preferred if self.saw_primary and preferred else fallback)[
            :MAX_ARTICLE_CHARS
        ]

    def blocks(self, titles=()):
        """The article as typed blocks: its own title, then what follows.

        Blocks made mostly of link text (other papers, related stories,
        share links) are dropped. Everything above the article's title is
        dropped too, and the title itself, since the reader shows it.
        `titles` are the names the article goes by (the page title and the
        feed's title for it)."""
        self._flush()
        chosen = (
            self.blocks_primary
            if self.saw_primary and self.blocks_primary
            else self.blocks_fallback
        )
        keys = [
            k
            for k in (
                self._key(t) for t in ([titles] if isinstance(titles, str) else titles)
            )
            if len(k) >= 6
        ]
        items = [
            b for b in chosen if b["type"] == "heading" or b["links"] <= LINK_LIMIT
        ]

        def is_title(block):
            if block["type"] != "heading":
                return False
            own = self._key(block["text"])
            return len(own) >= 6 and any(own in k or k in own for k in keys)

        at = next((i for i, b in enumerate(items) if is_title(b)), -1)
        if at >= 0:
            below = items[at + 1 :]
            # Only cut when real text follows the title.
            if sum(len(b["text"]) for b in below if b["type"] == "p") >= 40:
                items = below
            elif at == 0:
                items = below
        out, total = [], 0
        for block in items:
            if (
                out
                and out[-1]["type"] == block["type"]
                and out[-1]["text"] == block["text"]
            ):
                continue
            total += len(block["text"])
            if total > MAX_ARTICLE_CHARS or len(out) >= MAX_BLOCKS:
                break
            out.append({k: v for k, v in block.items() if k != "links"})
        return out

    @staticmethod
    def _key(text):
        return re.sub(r"[\W_]+", " ", text or "").strip().lower()


def blocks_from_text(text):
    """Paragraph blocks from plain text (a PDF's), re-joining wrapped lines."""
    out = []
    for chunk in re.split(r"\n\s*\n", text):
        joined = ""
        for line in (l.strip() for l in chunk.splitlines()):
            if not line:
                continue
            if joined.endswith("-") and line[:1].islower():
                joined = joined[:-1] + line
            else:
                joined = (joined + " " + line).strip()
        if len(joined) >= 2:
            out.append({"type": "p", "text": joined})
        if len(out) >= MAX_BLOCKS:
            break
    return out


def article_image(src, base):
    """An absolute http(s) address for the page's lead image, or ""."""
    if not src:
        return ""
    try:
        url = urllib.parse.urljoin(base, src.strip())
    except ValueError:
        return ""
    return url if valid_url(url) and len(url) <= 1000 else ""


def reading_minutes(text):
    words = len(text.split())
    return max(1, round(words / WORDS_PER_MINUTE)) if words else 0


def find_lightpanda():
    """Path of the Lightpanda binary, or None."""
    override = os.environ.get("QS_LIGHTPANDA", "").strip()
    if override:
        return override if os.access(override, os.X_OK) else None
    found = shutil.which("lightpanda")
    if found:
        return found
    for folder in (HOME / ".local" / "bin", HOME / "bin", Path("/usr/local/bin")):
        candidate = folder / "lightpanda"
        if candidate.is_file() and os.access(candidate, os.X_OK):
            return str(candidate)
    return None


def render_with_lightpanda(binary, url):
    """The page's HTML after Lightpanda has run its scripts. Raises FeedError."""
    env = dict(os.environ, LIGHTPANDA_DISABLE_TELEMETRY="true")
    last = "Lightpanda could not load the page"
    # Newer builds take the dump format as an argument; older ones do not.
    for args in (["fetch", "--dump", url], ["fetch", "--dump", "html", url]):
        try:
            done = subprocess.run(
                [binary, *args],
                stdin=subprocess.DEVNULL,
                stdout=subprocess.PIPE,
                stderr=subprocess.PIPE,
                timeout=LIGHTPANDA_TIMEOUT,
                env=env,
                check=False,
            )
        except subprocess.TimeoutExpired:
            raise FeedError("Lightpanda timed out")
        except OSError:
            raise FeedError("Lightpanda could not be started")
        html_out = done.stdout[:MAX_ARTICLE_BYTES].decode("utf-8", "replace")
        if done.returncode == 0 and html_out.strip():
            return html_out
        last = "Lightpanda returned nothing"
    raise FeedError(last)


def extract_html(page, fallback_title, base_url=""):
    """(title, readable text, extras) from an HTML page. The extras are the
    typed blocks, lead image, author, site name and reading time. The text and
    the blocks are the same thing: the article's title and what is below it."""
    parser = ArticleTextExtractor()
    parser.feed(page)
    parser.close()
    title = parser.title or fallback_title
    blocks = parser.blocks([title, fallback_title])
    site = parser.meta.get("site", "").strip().lower()
    if (
        blocks
        and site
        and blocks[0]["type"] != "pre"
        and blocks[0]["text"].strip().lower() == site
    ):
        blocks = blocks[1:]
    content = "\n".join(b["text"] for b in blocks)[:MAX_ARTICLE_CHARS]
    author = parser.meta.get("author", "")
    extras = {
        "blocks": blocks,
        "image": article_image(parser.meta.get("image", ""), base_url),
        "author": ""
        if author.lower().startswith(("http://", "https://"))
        else author[:80],
        "site": parser.meta.get("site", "")[:80],
        "minutes": reading_minutes(content),
    }
    return title, content, extras


def looks_like_pdf(url):
    path = urllib.parse.urlsplit(url).path.lower()
    return path.endswith(".pdf") or "/pdf/" in path


def command_article(pid):
    """Fetch one saved post and return readable article text as JSON.

    Tries Lightpanda first (when installed and enabled), then a plain fetch.
    The answer's `engine` says which one produced the text, and `note` says
    why Lightpanda was skipped when it was wanted but could not be used.
    """
    try:
        with locked():
            store = load()
            post = next((p for p in store["posts"] if p.get("id") == pid), None)
            feed = (
                next(
                    (f for f in store["feeds"] if f.get("id") == post.get("feed")),
                    {},
                )
                if post
                else {}
            )
            wanted = store["settings"].get("useLightpanda", True) is not False
    except OSError:
        post, feed, wanted = None, {}, True
    if not post:
        emit({"ok": False, "id": pid, "error": "This post is no longer available"})
        return 1
    if post.get("audio"):
        summary = post.get("summary", "")
        emit(
            {
                "ok": True,
                "id": pid,
                "title": post.get("title", "Podcast"),
                "url": post.get("link") or post.get("audio", ""),
                "content": summary,
                "engine": "podcast",
                "note": "",
                "audio": post.get("audio", ""),
                "audioType": post.get("audioType", "audio/mpeg"),
                "duration": int(post.get("duration", 0) or 0),
                "blocks": blocks_from_text(summary) if summary else [],
                "image": post.get("image", ""),
                "media": [],
                "author": feed.get("title", ""),
                "site": feed.get("site", ""),
                "minutes": 0,
            }
        )
        return 0
    url = post.get("link", "")
    if not valid_url(url):
        emit({"ok": False, "id": pid, "error": "This post has no readable web address"})
        return 1

    # A video page has no article text: show what the channel feed gave us.
    vid = youtube_video_id(url)
    if vid and youtube_channel_id(feed):
        emit(youtube_article(post, feed, vid))
        return 0

    # X posts arrive with their text and media already saved, so opening one
    # shows the tweet itself instead of trying to scrape the JavaScript-only
    # page. The key is present even when the tweet has no text.
    if "content" in post:
        saved = post.get("content", "")
        media = post.get("media", [])
        if not media and not post.get("mediaChecked"):
            found = fetch_fx_media(url)
            if found is not None:
                media = found
                try:
                    with locked():
                        latest = load()
                        target = next(
                            (p for p in latest["posts"] if p.get("id") == pid),
                            None,
                        )
                        if target is not None:
                            if media:
                                target["media"] = media
                            target["mediaChecked"] = True
                            save(latest)
                except OSError:
                    pass
        emit(
            {
                "ok": True,
                "id": pid,
                "title": post.get("title", "Post"),
                "url": url,
                "content": saved,
                "engine": "post",
                "note": "",
                "blocks": blocks_from_text(saved),
                "image": "",
                "media": media,
                "author": feed.get("title", ""),
                "site": feed.get("site", ""),
                "minutes": reading_minutes(saved),
            }
        )
        return 0

    note = ""
    if wanted and not looks_like_pdf(url):
        binary = find_lightpanda()
        if not binary:
            note = "Lightpanda is not installed"
        else:
            try:
                title, content, extras = extract_html(
                    render_with_lightpanda(binary, url),
                    post.get("title", "Article"),
                    url,
                )
                if len(content) >= MIN_ARTICLE_CHARS:
                    emit(
                        {
                            "ok": True,
                            "id": pid,
                            "title": title,
                            "url": url,
                            "content": content,
                            "engine": "lightpanda",
                            "note": "",
                            **extras,
                        }
                    )
                    return 0
                note = "Lightpanda found no readable text"
            except FeedError as error:
                note = str(error)

    try:
        data, final, response = fetch(
            url,
            {
                "Accept": "text/html,application/xhtml+xml,application/pdf;q=0.9,*/*;q=0.5"
            },
            limit=MAX_ARTICLE_BYTES,
        )
        content_type = (
            response.get_content_type() if hasattr(response, "get_content_type") else ""
        )
        is_pdf = content_type == "application/pdf" or data.startswith(b"%PDF-")
        if is_pdf:
            if not shutil.which("pdftotext"):
                raise FeedError(
                    "This is a PDF paper. Install Poppler (pdftotext) to read it here"
                )
            try:
                extracted = subprocess.run(
                    ["pdftotext", "-layout", "-", "-"],
                    input=data,
                    stdout=subprocess.PIPE,
                    stderr=subprocess.PIPE,
                    timeout=20,
                    check=False,
                )
            except (OSError, subprocess.TimeoutExpired):
                raise FeedError("Could not extract text from this PDF")
            if extracted.returncode != 0:
                raise FeedError("Could not extract text from this PDF")
            content = ArticleTextExtractor._format(
                [extracted.stdout.decode("utf-8", "replace")]
            )
            title = post.get("title", "Paper")
            extras = {
                "blocks": blocks_from_text(content),
                "image": "",
                "author": "",
                "site": "",
                "minutes": reading_minutes(content),
            }
        else:
            if content_type and content_type not in (
                "text/html",
                "application/xhtml+xml",
            ):
                raise FeedError(
                    "The source did not return an HTML article or PDF paper"
                )
            charset = (
                response.get_content_charset()
                if hasattr(response, "get_content_charset")
                else None
            )
            title, content, extras = extract_html(
                data.decode(charset or "utf-8", "replace"),
                post.get("title", "Article"),
                final,
            )
        if len(content) < MIN_ARTICLE_CHARS:
            raise FeedError("Could not find readable text on this source")
        emit(
            {
                "ok": True,
                "id": pid,
                "title": title,
                "url": final,
                "content": content,
                "engine": "direct",
                "note": note,
                **extras,
            }
        )
        return 0
    except FeedError as error:
        emit({"ok": False, "id": pid, "error": str(error)})
        return 1


LINK_TAG = re.compile(r"<link\b[^>]*>", re.I)
ATTR = re.compile(r"""([a-zA-Z:-]+)\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s>]+))""")


def link_tags(page):
    for tag in LINK_TAG.findall(page):
        attrs = {}
        for name, a, b, c in ATTR.findall(tag):
            attrs[name.lower()] = html.unescape(a or b or c)
        yield attrs


def discover_feed(page, base):
    """The feed a web page advertises, if any."""
    for attrs in link_tags(page):
        rels = attrs.get("rel", "").lower().split()
        kind = attrs.get("type", "").lower()
        if (
            "alternate" in rels
            and ("rss" in kind or "atom" in kind)
            and attrs.get("href")
        ):
            return urllib.parse.urljoin(base, attrs["href"])
    return ""


def sniff_extension(data):
    if data.startswith(b"\x89PNG"):
        return "png"
    if data.startswith(b"\xff\xd8"):
        return "jpg"
    if data.startswith(b"GIF8"):
        return "gif"
    if data.startswith(b"\x00\x00\x01\x00"):
        return "ico"
    if data[:4] == b"RIFF" and data[8:12] == b"WEBP":
        return "webp"
    head = data[:400].lstrip().lower()
    if head.startswith(b"<svg") or (
        head.startswith(b"<?xml") and b"<svg" in data[:600].lower()
    ):
        return "svg"
    return ""


def icon_candidates(site):
    """Where a site's small picture may be, best first."""
    out = []
    try:
        data, final, _ = fetch(
            site, {"Accept": "text/html,*/*;q=0.5"}, limit=300 * 1024, truncate=True
        )
        page = data.decode("utf-8", "replace")
        scored = []
        for attrs in link_tags(page):
            rels = attrs.get("rel", "").lower().split()
            href = attrs.get("href")
            if not href or not ("icon" in rels or "apple-touch-icon" in rels):
                continue
            sizes = re.findall(r"\d+", attrs.get("sizes", ""))
            size = int(sizes[0]) if sizes else 0
            ptype = attrs.get("type", "")
            # Prefer a PNG near 32-64 px: sharp at 16 px, never huge.
            score = 0 if "png" in ptype or href.lower().endswith(".png") else 1
            if "apple-touch-icon" in rels:
                score += 1
            scored.append(
                (
                    score,
                    abs(size - 48) if size else 40,
                    urllib.parse.urljoin(final, href),
                )
            )
        out.extend(url for _, _, url in sorted(scored))
        base = final
    except (FeedError, urllib.error.URLError, OSError):
        base = site
    parts = urllib.parse.urlsplit(base)
    out.append("%s://%s/favicon.ico" % (parts.scheme, parts.netloc))
    return out


def cached_icon(feed_id):
    """The cached icon path, "" for a fresh miss marker, or None to fetch."""
    # The feed store may temporarily lose its icon path (for example after a
    # restore). Check the cache itself before doing any network work.
    try:
        for ext in ICON_EXTENSIONS:
            cached = CACHE_DIR / (feed_id + "." + ext)
            if cached.is_file() and cached.stat().st_size > 0:
                return str(cached)
        miss = CACHE_DIR / (feed_id + ".missing")
        if miss.is_file() and time.time() - miss.stat().st_mtime < ICON_MISS_TTL:
            return ""
        miss.unlink(missing_ok=True)
    except OSError:
        pass
    return None


def store_icon(feed_id, urls):
    for url in urls[:4]:
        try:
            data, _, _ = fetch(
                url, {"Accept": "image/*,*/*;q=0.5"}, limit=MAX_ICON_BYTES
            )
        except (FeedError, urllib.error.URLError, OSError):
            continue
        ext = sniff_extension(data)
        if not ext:
            continue
        try:
            CACHE_DIR.mkdir(parents=True, exist_ok=True)
            for old in CACHE_DIR.glob(feed_id + ".*"):
                old.unlink(missing_ok=True)
            target = CACHE_DIR / (feed_id + "." + ext)
            target.write_bytes(data)
            return str(target)
        except OSError:
            return ""

    # No usable icon: avoid making the same failed HTTP requests each refresh.
    try:
        CACHE_DIR.mkdir(parents=True, exist_ok=True)
        (CACHE_DIR / (feed_id + ".missing")).touch()
    except OSError:
        pass
    return ""


def fetch_icon(feed_id, site):
    """Return the disk-cached site icon, fetching it only when not cached."""
    if not site or not valid_url(site):
        return ""
    cached = cached_icon(feed_id)
    if cached is not None:
        return cached
    return store_icon(feed_id, icon_candidates(site))


def fetch_x_avatar(feed_id, avatar_url, site=""):
    cached = cached_icon(feed_id)
    if cached is not None:
        return cached
    if valid_url(avatar_url):
        return store_icon(feed_id, [avatar_url])
    if site and valid_url(site):
        return fetch_icon(feed_id, site)
    return ""


def fetch_youtube_icon(feed_id, site):
    cached = cached_icon(feed_id)
    if cached is not None:
        return cached
    try:
        _, avatar = resolve_youtube(site)
    except FeedError:
        avatar = ""
    return fetch_x_avatar(feed_id, avatar, site)


def fetch_x_timeline(handle, headers=None):
    """Fetch and parse one public X account's syndication timeline."""
    url = X_TIMELINE_URL.format(urllib.parse.quote(handle, safe=""))
    try:
        data, final, response = fetch(
            url,
            {
                "Accept": "text/html,application/xhtml+xml,*/*;q=0.5",
                **(headers or {}),
            },
        )
    except FeedError as error:
        if error.code == 429:
            raise FeedError(
                "X is rate-limiting requests; try again later",
                code=429,
                retry_after=error.retry_after,
            )
        raise
    title, site, posts, avatar = parse_x_timeline(data, handle)
    return title, site, posts, avatar, response


def x_cooldown_until(error):
    wait = X_COOLDOWN_MS
    if getattr(error, "retry_after", 0) > 0:
        wait = max(X_COOLDOWN_MIN_MS, int(error.retry_after) * 1000)
    return now_ms() + wait


def save_x_cooldown(until):
    try:
        with locked():
            store = load()
            store["xCooldownUntil"] = max(
                int(store.get("xCooldownUntil", 0) or 0), int(until)
            )
            save(store)
    except OSError:
        pass


def pull_x(feed):
    """Download one X account's public posts. Returns a result dict."""
    headers = {}
    if feed.get("etag"):
        headers["If-None-Match"] = feed["etag"]
    if feed.get("modified"):
        headers["If-Modified-Since"] = feed["modified"]
    result = {"id": feed["id"], "error": "", "posts": None}
    handle = str(feed.get("handle") or "").strip()
    if not handle:
        handle = x_handle_from_input(feed.get("url", "")) or ""
    if not handle:
        result["error"] = "This X account has no name"
        return result
    result["x_requested"] = True
    try:
        title, site, posts, avatar, response = fetch_x_timeline(handle, headers)
        result.update(
            posts=posts,
            title=title,
            site=site,
            avatar=avatar,
            etag=response.get("ETag", ""),
            modified=response.get("Last-Modified", ""),
        )
    except urllib.error.HTTPError:
        pass  # 304: nothing new
    except FeedError as error:
        result["error"] = str(error)
        if error.code == 429:
            result["x_cooldown_until"] = x_cooldown_until(error)
    return result


def pull(feed):
    """Download one feed. Returns a result dict; never raises."""
    if feed.get("kind") == "x":
        return pull_x(feed)
    headers = {}
    if feed.get("etag"):
        headers["If-None-Match"] = feed["etag"]
    if feed.get("modified"):
        headers["If-Modified-Since"] = feed["modified"]
    result = {"id": feed["id"], "error": "", "posts": None}
    try:
        cid = youtube_channel_id(feed)
        if cid:
            result.update(fetch_youtube(cid, headers))
            return result
        data, final, response = fetch(feed["url"], headers)
        title, site, posts = parse_feed(data, final)
        result.update(
            posts=posts,
            title=title,
            site=site,
            etag=response.get("ETag", ""),
            modified=response.get("Last-Modified", ""),
        )
    except urllib.error.HTTPError:
        pass  # 304: nothing new
    except FeedError as error:
        result["error"] = str(error)
    return result


def saved_offline(url):
    """Whether podcast-download.py holds an offline copy of this audio."""
    if not url:
        return False
    digest = hashlib.sha256(url.encode("utf-8")).hexdigest()[:32]
    return any(p.suffix not in (".part", ".jsonl")
               for p in storage.offline_dir().glob(digest + ".*"))


def merge_posts(store, feed, posts, now):
    """Add posts we have not seen. Known ones keep their read state."""
    known = {p["id"]: p for p in store["posts"] if p.get("feed") == feed["id"]}
    from_x = feed.get("kind") == "x"
    for post in posts:
        pid = hashlib.sha1(
            (feed["id"] + "|" + post["guid"]).encode("utf-8")
        ).hexdigest()[:16]
        old = known.get(pid)
        if old:
            old["title"] = post["title"]
            if post["link"]:
                old["link"] = post["link"]
            if "content" in post:
                old["content"] = post["content"]
            if "media" in post:
                old["media"] = post["media"]
            for key in ("audio", "audioType", "duration", "summary", "image"):
                if key in post:
                    old[key] = post[key]
            if from_x:
                old["mediaChecked"] = True
            continue
        # A post with no date counts as published when it was first seen.
        date = min(post["date"], now) if post["date"] else now
        entry = {
            "id": pid,
            "feed": feed["id"],
            "title": post["title"],
            "link": post["link"],
            "date": date,
            "seen": now,
            "read": False,
        }
        if "content" in post:
            entry["content"] = post["content"]
        if "media" in post:
            entry["media"] = post["media"]
        for key in ("audio", "audioType", "duration", "summary", "image"):
            if key in post:
                entry[key] = post[key]
        if from_x:
            entry["mediaChecked"] = True
        store["posts"].append(entry)
        known[pid] = entry
    keep = store["settings"].get("maxPerFeed", 60)
    mine = sorted(
        (p for p in store["posts"] if p.get("feed") == feed["id"]),
        key=lambda p: p.get("date", 0),
        reverse=True,
    )
    drop = {p["id"] for p in mine[keep:] if not saved_offline(p.get("audio"))}
    if drop:
        store["posts"] = [p for p in store["posts"] if p["id"] not in drop]


def apply_result(store, result, now):
    if result.get("skip"):
        return
    feed = next((f for f in store["feeds"] if f["id"] == result["id"]), None)
    if feed is None:  # removed while we were fetching
        return
    feed["error"] = result["error"]
    feed["checked"] = now
    if result.get("x_requested"):
        feed["xChecked"] = now
        if not result.get("x_cooldown_until"):
            store["xMediaVersion"] = X_MEDIA_VERSION
    if result.get("x_cooldown_until"):
        store["xCooldownUntil"] = max(
            int(store.get("xCooldownUntil", 0) or 0),
            int(result["x_cooldown_until"]),
        )
    if result["posts"] is None:
        return
    if result.get("title") and not feed.get("custom"):
        feed["title"] = result["title"]
    feed["site"] = result.get("site") or feed.get("site", "")
    if result.get("handle"):
        feed["handle"] = result["handle"]
    feed["etag"] = result.get("etag", "")
    feed["modified"] = result.get("modified", "")
    merge_posts(store, feed, result["posts"], now)


# --------------------------------------------------------------- commands ---


def command_state():
    try:
        with locked():
            store = load()
            if sweep(store):
                save(store)
    except OSError:
        store = load()
    emit(view(store))
    return 0


def command_sweep():
    return mutate(lambda store: None)


def command_refresh(only=None):
    store = load()
    feeds = [f for f in store["feeds"] if not only or f["id"] == only]
    if not feeds:
        return command_state()
    now = now_ms()
    cooldown_until = int(store.get("xCooldownUntil", 0) or 0)
    # Older stores have no X media saved yet: allow one throttled-refresh bypass
    # so existing tweets gain their pictures and videos promptly.
    force_x = int(store.get("xMediaVersion", 0) or 0) < X_MEDIA_VERSION
    results = [None] * len(feeds)
    rss_jobs = []
    x_jobs = []
    for index, feed in enumerate(feeds):
        if feed.get("kind") != "x":
            rss_jobs.append(index)
            continue
        last = int(feed.get("xChecked", 0) or 0)
        if now < cooldown_until or (
            not force_x and last and now - last < X_MIN_INTERVAL_MS
        ):
            results[index] = {
                "id": feed["id"],
                "error": "",
                "posts": None,
                "skip": True,
            }
        else:
            x_jobs.append(index)

    if rss_jobs:
        with concurrent.futures.ThreadPoolExecutor(max_workers=6) as pool:
            rss_results = list(
                pool.map(pull, [dict(feeds[index]) for index in rss_jobs])
            )
        for index, result in zip(rss_jobs, rss_results):
            results[index] = result

    # X accounts refresh oldest first, one at a time, with a gap and a batch
    # cap so a burst of accounts cannot trip the public endpoint's limiter.
    x_jobs.sort(key=lambda index: int(feeds[index].get("xChecked", 0) or 0))
    for index in x_jobs[X_BATCH_LIMIT:]:
        results[index] = {
            "id": feeds[index]["id"],
            "error": "",
            "posts": None,
            "skip": True,
        }
    x_jobs = x_jobs[:X_BATCH_LIMIT]
    for position, index in enumerate(x_jobs):
        if position > 0:
            time.sleep(X_REQUEST_GAP)
        result = pull_x(dict(feeds[index]))
        results[index] = result
        if result.get("x_cooldown_until"):
            cooldown_until = max(cooldown_until, int(result["x_cooldown_until"]))
            for rest in x_jobs[position + 1 :]:
                results[rest] = {
                    "id": feeds[rest]["id"],
                    "error": "",
                    "posts": None,
                    "skip": True,
                }
            break

    # Icons are fetched once per feed, and again if the file went missing.
    wanted = []
    for result, feed in zip(results, feeds):
        have = feed.get("icon")
        if result["posts"] is not None and (not have or not Path(have).exists()):
            if feed.get("kind") == "x":
                wanted.append(
                    (
                        feed["id"],
                        "x",
                        result.get("avatar", ""),
                        result.get("site") or feed.get("site") or feed["url"],
                    )
                )
            elif youtube_channel_id(feed):
                wanted.append((feed["id"], "youtube", "", result["site"]))
            else:
                wanted.append(
                    (
                        feed["id"],
                        "rss",
                        "",
                        result.get("site") or feed.get("site") or feed["url"],
                    )
                )
    icons = {}
    if wanted:
        with concurrent.futures.ThreadPoolExecutor(max_workers=6) as pool:
            for (fid, *_), path in zip(
                wanted,
                pool.map(
                    lambda w: (
                        fetch_x_avatar(w[0], w[2], w[3])
                        if w[1] == "x"
                        else fetch_youtube_icon(w[0], w[3])
                        if w[1] == "youtube"
                        else fetch_icon(w[0], w[3])
                    ),
                    wanted,
                ),
            ):
                icons[fid] = path

    def change(store):
        now = now_ms()
        for result in results:
            apply_result(store, result, now)
        for fid, path in icons.items():
            feed = next((f for f in store["feeds"] if f["id"] == fid), None)
            if feed is not None and path:
                feed["icon"] = path
        if not only:
            store["lastRefresh"] = now
        return None

    return mutate(change)


def command_add_x(handle, group=""):
    store = load()
    if len(store["feeds"]) >= MAX_FEEDS:
        return fail("Too many feeds")
    if group and not any(g["id"] == group for g in store["groups"]):
        group = ""
    if any(
        f.get("kind") == "x"
        and str(f.get("handle", "")).casefold() == handle.casefold()
        for f in store["feeds"]
    ):
        return fail("That feed is already added")
    if now_ms() < int(store.get("xCooldownUntil", 0) or 0):
        return fail("X is rate-limiting requests; try again later")
    try:
        title, site, posts, avatar, response = fetch_x_timeline(handle)
    except FeedError as error:
        if error.code == 429:
            save_x_cooldown(x_cooldown_until(error))
        return fail(str(error))
    except urllib.error.HTTPError:
        return fail("The server sent nothing")

    fid = uuid.uuid4().hex[:10]
    checked = now_ms()
    feed = {
        "id": fid,
        "kind": "x",
        "handle": handle,
        "url": "https://x.com/" + urllib.parse.quote(handle),
        "title": title or "@" + handle,
        "site": site,
        "group": group,
        "icon": "",
        "error": "",
        "etag": response.get("ETag", ""),
        "modified": response.get("Last-Modified", ""),
        "checked": checked,
        "xChecked": checked,
    }
    feed["icon"] = fetch_x_avatar(fid, avatar, site)

    def change(store):
        if any(
            f.get("kind") == "x"
            and str(f.get("handle", "")).casefold() == handle.casefold()
            for f in store["feeds"]
        ) or any(f["url"].casefold() == feed["url"].casefold() for f in store["feeds"]):
            return "That feed is already added"
        if len(store["feeds"]) >= MAX_FEEDS:
            return "Too many feeds"
        store["feeds"].append(feed)
        merge_posts(store, feed, posts, now_ms())
        store["xMediaVersion"] = X_MEDIA_VERSION
        return None

    return mutate(change)


def command_add_youtube(page_url, group=""):
    store = load()
    if len(store["feeds"]) >= MAX_FEEDS:
        return fail("Too many feeds")
    if group and not any(g["id"] == group for g in store["groups"]):
        group = ""
    try:
        cid, avatar = resolve_youtube(page_url)
        if any(youtube_channel_id(f) == cid for f in store["feeds"]):
            return fail("That feed is already added")
        found = fetch_youtube(cid)
    except FeedError as error:
        return fail(str(error))
    except urllib.error.HTTPError:
        return fail("The server sent nothing")

    feed = {
        "id": uuid.uuid4().hex[:10],
        "kind": "youtube",
        "channelId": cid,
        "url": YT_FEED_URL.format(cid),
        "title": found["title"] or "YouTube channel",
        "site": found["site"],
        "group": group,
        "icon": "",
        "error": "",
        "etag": found["etag"],
        "modified": found["modified"],
        "checked": now_ms(),
    }
    feed["icon"] = fetch_x_avatar(feed["id"], avatar, feed["site"])

    def change(store):
        if any(youtube_channel_id(f) == cid for f in store["feeds"]):
            return "That feed is already added"
        if len(store["feeds"]) >= MAX_FEEDS:
            return "Too many feeds"
        store["feeds"].append(feed)
        merge_posts(store, feed, found["posts"], now_ms())
        return None

    return mutate(change)


def command_add_feed(url, group=""):
    url = url.strip()
    channel = youtube_channel_from_input(url)
    if channel:
        return command_add_youtube(channel, group)
    handle = x_handle_from_input(url)
    if handle:
        return command_add_x(handle, group)
    if url.startswith("@"):
        return fail("That is not an X account name")
    if url.startswith("feed://"):
        url = "https://" + url[len("feed://") :]
    if url and "://" not in url:
        url = "https://" + url
    if not valid_url(url):
        return fail("That is not a web address")
    try:
        url = resolve_podcast_feed(url)
    except FeedError as error:
        return fail(str(error))
    store = load()
    if len(store["feeds"]) >= MAX_FEEDS:
        return fail("Too many feeds")
    if group and not any(g["id"] == group for g in store["groups"]):
        group = ""

    # The address may be a web page that points at its feed.
    try:
        data, final, response = fetch(url)
        try:
            title, site, posts = parse_feed(data, final)
        except FeedError as problem:
            text = data.decode("utf-8", "replace")
            found = discover_feed(text, final)
            if not found:
                # A page without a feed link says so; a broken feed says how.
                if "<html" in text[:2000].lower():
                    raise FeedError("No feed found at that address")
                raise problem
            url = found
            data, final, response = fetch(url)
            title, site, posts = parse_feed(data, final)
    except FeedError as error:
        return fail(str(error))
    except urllib.error.HTTPError:
        return fail("The server sent nothing")

    feed = {
        "id": uuid.uuid4().hex[:10],
        "url": url,
        "title": title or urllib.parse.urlsplit(final).netloc,
        "site": site,
        "group": group,
        "icon": "",
        "error": "",
        "etag": response.get("ETag", ""),
        "modified": response.get("Last-Modified", ""),
        "checked": now_ms(),
    }
    feed["icon"] = fetch_icon(feed["id"], site or final)

    def change(store):
        if any(f["url"] == url for f in store["feeds"]):
            return "That feed is already added"
        if len(store["feeds"]) >= MAX_FEEDS:
            return "Too many feeds"
        store["feeds"].append(feed)
        merge_posts(store, feed, posts, now_ms())
        return None

    return mutate(change)


def command_remove_feed(fid):
    def change(store):
        gone = [f for f in store["feeds"] if f["id"] == fid]
        store["feeds"] = [f for f in store["feeds"] if f["id"] != fid]
        store["posts"] = [p for p in store["posts"] if p.get("feed") != fid]
        for feed in gone:
            for old in CACHE_DIR.glob(feed["id"] + ".*"):
                with contextlib.suppress(OSError):
                    old.unlink()

    return mutate(change)


def command_rename_feed(fid, title):
    title = clean_text(title, MAX_NAME * 2)

    def change(store):
        for feed in store["feeds"]:
            if feed["id"] == fid:
                if title:
                    feed["title"] = title
                    feed["custom"] = True
                else:  # empty: go back to the feed's own title on next refresh
                    feed.pop("custom", None)

    return mutate(change)


def command_move_feed(fid, group):
    def change(store):
        if group and not any(g["id"] == group for g in store["groups"]):
            return "That group does not exist"
        for feed in store["feeds"]:
            if feed["id"] == fid:
                feed["group"] = group

    return mutate(change)


def command_add_group(name):
    name = clean_text(name, MAX_NAME)
    if not name:
        return fail("The group has no name")

    def change(store):
        if len(store["groups"]) >= MAX_GROUPS:
            return "Too many groups"
        if any(g["name"].casefold() == name.casefold() for g in store["groups"]):
            return "A group with that name exists"
        store["groups"].append({"id": uuid.uuid4().hex[:8], "name": name})

    return mutate(change)


def command_rename_group(gid, name):
    name = clean_text(name, MAX_NAME)
    if not name:
        return fail("The group has no name")

    def change(store):
        if any(
            g["id"] != gid and g["name"].casefold() == name.casefold()
            for g in store["groups"]
        ):
            return "A group with that name exists"
        for group in store["groups"]:
            if group["id"] == gid:
                group["name"] = name

    return mutate(change)


def command_remove_group(gid):
    def change(store):
        store["groups"] = [g for g in store["groups"] if g["id"] != gid]
        for feed in store["feeds"]:
            if feed.get("group") == gid:
                feed["group"] = ""  # its feeds are kept, just ungrouped
        if store["settings"].get("lastGroup") == gid:
            store["settings"]["lastGroup"] = ""

    return mutate(change)


def command_read(pid, value):
    def change(store):
        for post in store["posts"]:
            if post["id"] == pid:
                post["read"] = value
                if not value:
                    # Unread again: the waiting time starts over.
                    post["seen"] = now_ms()

    return mutate(change)


def command_read_many(*pids):
    wanted = set(pids)

    def change(store):
        for post in store["posts"]:
            if post["id"] in wanted:
                post["read"] = True

    return mutate(change)


def command_read_all(scope="all"):
    def change(store):
        if scope == "all":
            members = None
        elif scope == "none":
            members = {f["id"] for f in store["feeds"] if not f.get("group")}
        elif scope.startswith("group:"):
            members = {f["id"] for f in store["feeds"] if f.get("group") == scope[6:]}
        elif scope.startswith("feed:"):
            members = {scope[5:]}
        else:
            return "Unknown scope"
        for post in store["posts"]:
            if members is None or post.get("feed") in members:
                post["read"] = True

    return mutate(change)


def command_set(key, value):
    if key not in DEFAULT_SETTINGS:
        return fail("Unknown setting")
    if key in BOOL_SETTINGS:
        value = value.lower() in ("1", "true", "yes", "on")

    def change(store):
        store["settings"].update(clean_settings({key: value}))

    return mutate(change)


USAGE = {
    "state": (0, 0),
    "sweep": (0, 0),
    "refresh": (0, 1),
    "article": (1, 1),
    "add-feed": (1, 2),
    "remove-feed": (1, 1),
    "rename-feed": (2, 2),
    "move-feed": (2, 2),
    "add-group": (1, 1),
    "rename-group": (2, 2),
    "remove-group": (1, 1),
    "read": (1, 1),
    "unread": (1, 1),
    "read-many": (1, 500),
    "read-all": (0, 1),
    "set": (2, 2),
}


def main(argv):
    if not argv or argv[0] not in USAGE:
        return fail("Usage: rss-ctl.py " + "|".join(USAGE))
    name, args = argv[0], argv[1:]
    low, high = USAGE[name]
    if not low <= len(args) <= high:
        return fail("Wrong number of arguments for " + name)
    table = {
        "state": command_state,
        "sweep": command_sweep,
        "refresh": command_refresh,
        "article": command_article,
        "add-feed": command_add_feed,
        "remove-feed": command_remove_feed,
        "rename-feed": command_rename_feed,
        "move-feed": command_move_feed,
        "add-group": command_add_group,
        "rename-group": command_rename_group,
        "remove-group": command_remove_group,
        "read": lambda pid: command_read(pid, True),
        "unread": lambda pid: command_read(pid, False),
        "read-many": command_read_many,
        "read-all": command_read_all,
        "set": command_set,
    }
    return table[name](*args)


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
