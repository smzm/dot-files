#!/usr/bin/env python3
"""AnkiWeb flashcards for the bar.

The shell shows the cards; this script talks to AnkiWeb and owns the local
copy of the collection. It uses Anki's own engine (the `anki` pip package),
so syncing, scheduling and card rendering are exactly Anki's: reviews done in
the bar are real reviews and go back to AnkiWeb on the next sync.

    anki-ctl.py state                         accounts, settings, decks
    anki-ctl.py setup                         install the Anki engine (one time)
    anki-ctl.py login <AnkiWeb ID>            password is read from stdin
    anki-ctl.py logout                        sync, then remove the local copy
    anki-ctl.py sync [download|upload]        sync with AnkiWeb
    anki-ctl.py media                         download images and audio
    anki-ctl.py decks                         the deck list with today's counts
    anki-ctl.py study <deck id> [count]       the next cards to review
    anki-ctl.py answer <deck id> <card id> <1-4> [ms] [count]
    anki-ctl.py set <setting> <value>

Every command prints one JSON object, because the QML side parses stdout.

Where things live (nothing here is touched by the bar backup except the small
settings file):
    ~/.local/share/quickshell/anki/      the collection, its media, the engine
    ~/.local/state/quickshell/anki/      the AnkiWeb sync token (mode 0600)
    ~/.local/state/quickshell/flashcards.json   preferences

The password is never written anywhere. AnkiWeb answers a login with a sync
token, and only that token is kept, as Anki itself does.

A normal sync never overwrites either side. When AnkiWeb and this copy have
diverged so far that Anki needs a full upload or download, the script stops
and reports `choice`; it only replaces anything when told to (`sync download`
or `sync upload`).
"""

import contextlib
from datetime import datetime, timedelta
import fcntl
import html
from html.parser import HTMLParser
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
import time
import urllib.parse
from pathlib import Path

HOME = Path.home()
STATE_DIR = Path(os.environ.get("QS_ANKI_STATE")
                 or Path(os.environ.get("XDG_STATE_HOME") or HOME / ".local" / "state") / "quickshell")
DATA_DIR = Path(os.environ.get("QS_ANKI_DATA")
                or Path(os.environ.get("XDG_DATA_HOME") or HOME / ".local" / "share") / "quickshell" / "anki")
SETTINGS = STATE_DIR / "flashcards.json"
AUTH = STATE_DIR / "anki" / "auth.json"
COLLECTION = DATA_DIR / "collection.anki2"
VENV = DATA_DIR / "venv"
LOCK = DATA_DIR / "anki.lock"

DEFAULT_SETTINGS = {
    # The deck the study page opens on, as a deck id.
    "lastDeck": 0,
    # Sync by itself after a study session and every so often.
    "autoSync": True,
    # Download images and audio, so cards that use them look right.
    "syncMedia": True,
    # Play a card's audio when it is shown.
    "autoplay": False,
    # Show the next interval under each answer button.
    "showIntervals": True,
    # A self-hosted sync server. Empty means AnkiWeb.
    "endpoint": "",
    "lastSync": 0,
}
BOOL_SETTINGS = ("autoSync", "syncMedia", "autoplay", "showIntervals")

MAX_BATCH = 20
MAX_TAKEN_MS = 60000
BIDI = re.compile("[\u2066-\u2069\u200e\u200f]")


# ------------------------------------------------------------------ output

def out(obj):
    sys.stdout.write(json.dumps(obj, ensure_ascii=False))
    sys.stdout.write("\n")
    sys.stdout.flush()


def fail(error, message):
    out({"ok": False, "error": error, "message": message})


# ---------------------------------------------------------------- settings

def write_private(path, text, mode=0o600):
    path.parent.mkdir(parents=True, exist_ok=True)
    fd, tmp = tempfile.mkstemp(prefix="." + path.name + ".", dir=str(path.parent))
    try:
        with os.fdopen(fd, "w", encoding="utf-8") as handle:
            handle.write(text)
        os.chmod(tmp, mode)
        os.replace(tmp, path)
    except BaseException:
        with contextlib.suppress(OSError):
            os.unlink(tmp)
        raise


def load_settings():
    data = dict(DEFAULT_SETTINGS)
    try:
        saved = json.loads(SETTINGS.read_text(encoding="utf-8"))
    except (OSError, ValueError):
        saved = {}
    if isinstance(saved, dict):
        for key, default in DEFAULT_SETTINGS.items():
            if key in saved and isinstance(saved[key], type(default)):
                data[key] = saved[key]
    return data


def save_settings(data):
    write_private(SETTINGS, json.dumps(data, indent=2), 0o644)


def load_auth():
    try:
        data = json.loads(AUTH.read_text(encoding="utf-8"))
    except (OSError, ValueError):
        return None
    if isinstance(data, dict) and data.get("hkey") and data.get("user"):
        return data
    return None


def save_auth(user, auth):
    write_private(AUTH, json.dumps({
        "user": user,
        "hkey": auth.hkey,
        "endpoint": auth.endpoint if auth.HasField("endpoint") else "",
    }), 0o600)


def endpoint_for(settings):
    value = (os.environ.get("QS_ANKI_ENDPOINT") or settings.get("endpoint") or "").strip()
    return value or None


def make_auth(saved):
    from anki.sync_pb2 import SyncAuth
    return SyncAuth(hkey=saved["hkey"], endpoint=saved.get("endpoint") or None)


@contextlib.contextmanager
def locked():
    """One command at a time: the collection is an exclusively locked SQLite
    file, so a second helper started during a sync would simply fail."""
    DATA_DIR.mkdir(parents=True, exist_ok=True)
    with open(LOCK, "w") as handle:
        fcntl.flock(handle, fcntl.LOCK_EX)
        try:
            yield
        finally:
            fcntl.flock(handle, fcntl.LOCK_UN)


# ------------------------------------------------------------------ engine

def venv_python():
    return VENV / "bin" / "python"


def engine_ready():
    try:
        import anki.collection  # noqa: F401
        return True
    except Exception:
        return False


def setup_engine():
    """Create a private virtualenv and install Anki's engine into it. A venv
    keeps this working on distributions that refuse system-wide pip installs."""
    DATA_DIR.mkdir(parents=True, exist_ok=True)
    try:
        if not venv_python().exists():
            subprocess.run([sys.executable, "-m", "venv", str(VENV)], check=True,
                           capture_output=True, text=True, timeout=120)
        subprocess.run([str(venv_python()), "-m", "pip", "install", "--quiet",
                        "--disable-pip-version-check", "--upgrade", "anki"],
                       check=True, capture_output=True, text=True, timeout=900)
        check = subprocess.run([str(venv_python()), "-c", "import anki.collection"],
                               capture_output=True, text=True, timeout=60)
        if check.returncode != 0:
            return {"ok": False, "error": "setup",
                    "message": "The Anki engine installed but could not be loaded: "
                    + (check.stderr.strip().splitlines() or ["unknown error"])[-1]}
    except subprocess.CalledProcessError as exc:
        text = (exc.stderr or exc.stdout or "").strip().splitlines()
        return {"ok": False, "error": "setup",
                "message": "Could not install the Anki engine: " + (text[-1] if text else str(exc))}
    except (OSError, subprocess.TimeoutExpired) as exc:
        return {"ok": False, "error": "setup", "message": "Could not install the Anki engine: " + str(exc)}
    return {"ok": True, "engine": True}


def reexec_in_venv(argv):
    py = venv_python()
    if py.exists() and not os.environ.get("QS_ANKI_REEXEC"):
        os.environ["QS_ANKI_REEXEC"] = "1"
        os.execv(str(py), [str(py), os.path.abspath(__file__), *argv])


def open_collection():
    from anki.collection import Collection
    DATA_DIR.mkdir(parents=True, exist_ok=True)
    return Collection(str(COLLECTION))


def collection_exists():
    return COLLECTION.exists()


def remove_local_copy():
    for path in DATA_DIR.glob("collection.*"):
        if path.is_dir():
            shutil.rmtree(path, ignore_errors=True)
        else:
            with contextlib.suppress(OSError):
                path.unlink()
    for path in DATA_DIR.glob("collection-*"):
        with contextlib.suppress(OSError):
            path.unlink()
    for path in (AUTH,):
        with contextlib.suppress(OSError):
            path.unlink()


# ------------------------------------------------------------------ errors

def describe_error(exc):
    """A short, human sentence for whatever Anki raised."""
    name = type(exc).__name__
    text = str(exc).strip()
    low = text.lower()
    kind = str(getattr(exc, "kind", "") or "")
    if "auth" in kind.lower() or "password" in low or "authentication" in low or "forbidden" in low:
        return "auth", "AnkiWeb did not accept that ID and password."
    if name in ("NetworkError",) or "network" in low or "dns" in low or "connect" in low \
            or "timed out" in low or "offline" in low:
        return "network", "Could not reach AnkiWeb. Check your connection."
    if "clock" in low:
        return "clock", "Your computer's clock is too far off for AnkiWeb."
    if "locked" in low or "busy" in low:
        return "busy", "The collection is busy. Try again in a moment."
    return "error", text or name


# --------------------------------------------------------------------- sync

def stamp_sync(settings):
    settings["lastSync"] = int(time.time() * 1000)
    save_settings(settings)


def run_sync(col, saved, settings, resolve=None):
    """Sync the collection. Returns a result dict; never replaces data unless
    `resolve` says so."""
    from anki.sync_pb2 import SyncCollectionResponse as Resp

    auth = make_auth(saved)
    result = col.sync_collection(auth, sync_media=False)
    if result.new_endpoint:
        auth.endpoint = result.new_endpoint
        saved["endpoint"] = result.new_endpoint
        save_auth(saved["user"], auth)

    required = result.required
    info = {"serverMessage": result.server_message or ""}

    if required in (Resp.NO_CHANGES, Resp.NORMAL_SYNC):
        stamp_sync(settings)
        info.update({"ok": True, "full": False, "changes": required == Resp.NORMAL_SYNC})
        return info

    # A full sync replaces one side with the other.
    if required == Resp.FULL_DOWNLOAD:
        upload = False
    elif resolve == "download" and required == Resp.FULL_SYNC:
        upload = False
    elif resolve == "upload" and required in (Resp.FULL_SYNC, Resp.FULL_UPLOAD):
        upload = True
    else:
        choices = ["download", "upload"] if required == Resp.FULL_SYNC \
            else ["upload"] if required == Resp.FULL_UPLOAD else ["download"]
        info.update({"ok": False, "error": "choice", "choices": choices,
                     "message": "AnkiWeb and this copy have diverged, so one has to replace the other."})
        return info

    col.close_for_full_sync()
    col.full_upload_or_download(auth=auth, server_usn=None, upload=upload)
    col.reopen(after_full_sync=True)
    stamp_sync(settings)
    info.update({"ok": True, "full": True, "changes": True})
    return info


# -------------------------------------------------------------------- decks

def deck_rows(col):
    tree = col.sched.deck_due_tree()
    rows = []

    def walk(node, prefix):
        for child in node.children:
            path = prefix + child.name
            total = col.decks.card_count(child.deck_id, include_subdecks=True)
            rows.append({
                "id": child.deck_id,
                "name": child.name,
                "path": path,
                "level": max(0, child.level - 1),
                "new": child.new_count,
                "learn": child.learn_count,
                "review": child.review_count,
                "total": total,
                "parent": bool(child.children),
            })
            walk(child, path + "::")

    walk(tree, "")
    # Anki hides an unused "Default" deck; so do we.
    return [r for r in rows if not (r["path"] == "Default" and r["total"] == 0 and not r["parent"])]


def month_activity_from_ids(cutoff, review_ids):
    """Build the current Anki calendar month's per-day review totals.

    Anki's review day ends at ``day_cutoff`` (which may be after midnight),
    so dates are based on the scheduler's day boundaries rather than midnight.
    This keeps the heatmap consistent with Anki's own Today and streak counts.
    """
    today_start = cutoff - 86400
    today_date = datetime.fromtimestamp(today_start).date()
    month_start_date = today_date.replace(day=1)
    month_start_offset = (month_start_date - today_date).days
    month_start = today_start + month_start_offset * 86400

    counts = {}
    for review_id in review_ids:
        timestamp = float(review_id) / 1000.0
        if timestamp < month_start or timestamp >= cutoff:
            continue
        offset = int((timestamp - today_start) // 86400)
        review_date = today_date + timedelta(days=offset)
        if review_date.year == today_date.year and review_date.month == today_date.month:
            key = review_date.isoformat()
            counts[key] = counts.get(key, 0) + 1

    next_month = (month_start_date.replace(day=28) + timedelta(days=4)).replace(day=1)
    days_in_month = (next_month - month_start_date).days
    activity = []
    for day_number in range(days_in_month):
        review_date = month_start_date + timedelta(days=day_number)
        activity.append({
            "date": review_date.isoformat(),
            "count": counts.get(review_date.isoformat(), 0),
        })

    return {
        "activityMonth": month_start_date.strftime("%Y-%m"),
        "activityToday": today_date.isoformat(),
        "activity": activity,
        "monthReviews": sum(counts.values()),
        "monthActiveDays": sum(1 for count in counts.values() if count > 0),
    }


def day_stats(col):
    """Reviews done today, current streak, and the current month's activity."""
    cutoff = col.sched.day_cutoff
    window = 400
    start = cutoff - 86400 * window
    rows = col.db.list("select distinct (id / 1000 - ?) / 86400 from revlog where id / 1000 >= ?",
                       start, start)
    days = set(rows)
    today = window - 1
    reviewed = col.db.scalar("select count() from revlog where id / 1000 >= ?", cutoff - 86400) or 0
    day = today if today in days else today - 1
    streak = 0
    while day in days:
        streak += 1
        day -= 1

    today_start = cutoff - 86400
    today_date = datetime.fromtimestamp(today_start).date()
    month_start_date = today_date.replace(day=1)
    month_start = today_start + (month_start_date - today_date).days * 86400
    review_ids = col.db.list(
        "select id from revlog where id >= ? and id < ?",
        int(month_start * 1000), int(cutoff * 1000),
    )
    activity = month_activity_from_ids(cutoff, review_ids)
    return {"reviewedToday": reviewed, "streak": streak, **activity}


def decks_payload(col):
    rows = deck_rows(col)
    top = [r for r in rows if r["level"] == 0]
    payload = {
        "decks": rows,
        "new": sum(r["new"] for r in top),
        "learn": sum(r["learn"] for r in top),
        "review": sum(r["review"] for r in top),
    }
    payload["due"] = payload["new"] + payload["learn"] + payload["review"]
    payload["cards"] = sum(r["total"] for r in top)
    payload.update(day_stats(col))
    return payload


# ---------------------------------------------------------------- rendering

AV_PLACEHOLDER = re.compile(r"\[anki:play:([qa]):(\d+)\]")
SOUND_TAG = re.compile(r"\[sound:[^\]]*\]")
TYPE_FIELD = re.compile(r"\[\[type:[^\]]*\]\]")
ANSWER_RULE = re.compile(r"<hr id=(?:\"|')?answer(?:\"|')?\s*/?>", re.I)
MATH_BLOCK = re.compile(r"\\\[(.+?)\\\]", re.S)
MATH_INLINE = re.compile(r"\\\((.+?)\\\)", re.S)

BLOCK_TAGS = {"div", "p", "li", "tr", "h1", "h2", "h3", "h4", "h5", "h6", "ul", "ol",
              "table", "blockquote", "pre", "hr", "section", "article", "center", "dl", "dt", "dd"}
SKIP_TAGS = {"style", "script", "head", "title", "svg", "audio", "video", "object", "rp"}
INLINE_MAP = {"b": "b", "strong": "b", "i": "i", "em": "i", "u": "u", "s": "s", "strike": "s",
              "del": "s", "sub": "sub", "sup": "sup", "code": "tt", "tt": "tt", "kbd": "tt",
              "samp": "tt", "small": "small", "big": "big", "mark": "b", "h1": "b", "h2": "b",
              "h3": "b", "h4": "b", "h5": "b", "h6": "b", "th": "b", "dt": "b"}
ACCENT = "%ACCENT%"


class Flatten(HTMLParser):
    """Turns a card's HTML into a short list of blocks the bar can draw:
    text blocks in the small HTML subset Qt understands, and images, in
    reading order. Fonts, colours, classes and layout from the card's own
    template are dropped, so a card always matches the bar's theme; cloze
    deletions are the one thing that keeps a highlight."""

    def __init__(self, media_dir, av_tags, side):
        super().__init__(convert_charrefs=True)
        self.media_dir = media_dir
        self.av_tags = av_tags
        self.side = side
        self.blocks = []
        self.audio = []
        self.parts = []
        self.stack = []
        self.skip = 0
        self.lists = []
        self.in_pre = 0

    # -- text -------------------------------------------------------------
    def _br(self, count=1):
        tail = 0
        for part in reversed(self.parts):
            if part == "<br>":
                tail += 1
            else:
                break
        if not self.parts:
            return
        for _ in range(max(0, count - tail)):
            self.parts.append("<br>")

    def _flush(self):
        while self.parts and self.parts[0] == "<br>":
            self.parts.pop(0)
        while self.parts and self.parts[-1] == "<br>":
            self.parts.pop()
        text = "".join(self.parts).strip()
        self.parts = []
        if re.sub(r"<[^>]+>|&nbsp;|\s", "", text):
            self.blocks.append({"t": "text", "html": text})

    def _text(self, data):
        if self.in_pre:
            data = data.replace("\r", "")
            pieces = html.escape(data, quote=False).split("\n")
            for index, piece in enumerate(pieces):
                if index:
                    self.parts.append("<br>")
                self.parts.append(piece.replace(" ", "&nbsp;"))
            return
        data = re.sub(r"\s+", " ", data)
        if self.parts and self.parts[-1] == "<br>":
            data = data.lstrip()
        if not self.parts:
            data = data.lstrip()
        if data:
            self.parts.append(html.escape(data, quote=False))

    # -- parser hooks -----------------------------------------------------
    def handle_starttag(self, tag, attrs):
        attrs = dict(attrs)
        if tag in SKIP_TAGS:
            self.skip += 1
            return
        if self.skip:
            return
        if tag == "br":
            self.parts.append("<br>")
            return
        if tag == "img":
            self._flush()
            self.blocks.append(self._image(attrs.get("src") or ""))
            return
        if tag in ("ul", "ol"):
            self._br()
            self.lists.append([tag, 0])
            self.stack.append((tag, ""))
            return
        if tag == "li":
            self._br()
            if self.lists:
                self.lists[-1][1] += 1
                mark = "\u2022 " if self.lists[-1][0] == "ul" else "%d. " % self.lists[-1][1]
            else:
                mark = "\u2022 "
            self.parts.append(mark)
            self.stack.append((tag, ""))
            return
        if tag == "rt":
            self.parts.append("(")
            self.stack.append((tag, ")"))
            return
        if tag in BLOCK_TAGS:
            self._br(2 if tag in ("p", "h1", "h2", "h3", "h4", "h5", "h6", "blockquote") else 1)
            if tag == "pre":
                self.in_pre += 1
                self.parts.append("<tt>")
                self.stack.append((tag, "</tt>"))
                return
        opening, closing = "", ""
        if tag in INLINE_MAP:
            mapped = INLINE_MAP[tag]
            opening, closing = "<%s>" % mapped, "</%s>" % mapped
        if tag == "span":
            classes = (attrs.get("class") or "").split()
            if "cloze" in classes and "cloze-inactive" not in classes:
                opening = '<b><font color="%s">' % ACCENT
                closing = "</font></b>"
        if tag in ("td", "th") and self.parts and self.parts[-1] not in ("<br>",):
            self.parts.append("\u2003")
        if opening:
            self.parts.append(opening)
        self.stack.append((tag, closing))

    def handle_startendtag(self, tag, attrs):
        if tag in ("br", "img", "hr"):
            self.handle_starttag(tag, attrs)

    def handle_endtag(self, tag):
        if tag in SKIP_TAGS:
            self.skip = max(0, self.skip - 1)
            return
        if self.skip:
            return
        for index in range(len(self.stack) - 1, -1, -1):
            if self.stack[index][0] == tag:
                for _, closing in reversed(self.stack[index:]):
                    if closing:
                        self.parts.append(closing)
                del self.stack[index:]
                break
        if tag in ("ul", "ol") and self.lists:
            self.lists.pop()
        if tag == "pre":
            self.in_pre = max(0, self.in_pre - 1)
        if tag in BLOCK_TAGS:
            self._br(2 if tag in ("p", "h1", "h2", "h3", "h4", "h5", "h6", "blockquote") else 1)

    def handle_data(self, data):
        if self.skip:
            return
        position = 0
        for match in AV_PLACEHOLDER.finditer(data):
            self._text(data[position:match.start()])
            position = match.end()
            index = int(match.group(2))
            if match.group(1) == self.side and index < len(self.av_tags):
                name = getattr(self.av_tags[index], "filename", "")
                path = self._media_path(name)
                if path:
                    self.audio.append(path)
        self._text(data[position:])

    # -- media ------------------------------------------------------------
    def _media_path(self, name):
        name = urllib.parse.unquote(name or "")
        if not name or "/" in name or name.startswith("."):
            return ""
        path = Path(self.media_dir) / name
        return str(path) if path.is_file() else ""

    def _image(self, src):
        if src.startswith(("http://", "https://")):
            return {"t": "image", "src": "", "name": src.rsplit("/", 1)[-1][:60]}
        name = urllib.parse.unquote(src)
        path = self._media_path(name)
        return {"t": "image", "src": ("file://" + path) if path else "", "name": name[:60]}

    def result(self):
        self._flush()
        return self.blocks, self.audio


def prepare(text):
    text = TYPE_FIELD.sub("", text)
    text = SOUND_TAG.sub("", text)
    text = MATH_BLOCK.sub(lambda m: "<div><i>%s</i></div>" % m.group(1), text)
    text = MATH_INLINE.sub(lambda m: "<i>%s</i>" % m.group(1), text)
    return text


def flatten(text, media_dir, av_tags, side):
    parser = Flatten(media_dir, av_tags, side)
    parser.feed(prepare(text))
    parser.close()
    return parser.result()


def render_card(col, card, queued):
    rendered = card.render_output()
    media = col.media.dir()
    front, front_audio = flatten(rendered.question_text, media, rendered.question_av_tags, "q")
    answer_html = rendered.answer_text
    parts = ANSWER_RULE.split(answer_html, maxsplit=1)
    answer_html = parts[1] if len(parts) == 2 else answer_html
    back, back_audio = flatten(answer_html, media, rendered.answer_av_tags, "a")
    labels = [BIDI.sub("", label) for label in col.sched.describe_next_states(queued.states)]
    return {
        "id": card.id,
        "note": card.nid,
        "kind": ("new", "learn", "review")[queued.queue] if 0 <= queued.queue <= 2 else "review",
        "deck": col.decks.name(card.did),
        "front": front,
        "back": back,
        "frontAudio": front_audio,
        "backAudio": back_audio,
        "labels": labels,
    }


def queue_payload(col, deck_id, count):
    # An unknown id would silently fall back to another deck and look empty.
    if col.decks.get(deck_id) is None:
        raise ValueError(f"Deck {deck_id} does not exist.")
    col.decks.set_current(deck_id)
    queued = col.sched.get_queued_cards(fetch_limit=max(1, min(count, MAX_BATCH)))
    cards = [render_card(col, col.get_card(item.card.id), item) for item in queued.cards]
    payload = {
        "cards": cards,
        "counts": {"new": queued.new_count, "learn": queued.learning_count, "review": queued.review_count},
    }
    if not cards:
        info = col.sched.congratulations_info()
        payload["waiting"] = {"learn": info.learn_remaining, "seconds": info.secs_until_next_learn}
    return payload


# ----------------------------------------------------------------- commands

def settings_view(settings):
    return {key: settings[key] for key in DEFAULT_SETTINGS if key != "endpoint"}


def state_payload(settings, saved):
    data = {"ok": True, "engine": True, "connected": bool(saved) and collection_exists(),
            "user": saved["user"] if saved else "", "settings": settings_view(settings),
            "customServer": bool(settings.get("endpoint"))}
    return data


def with_collection(fn):
    """Open the local collection for one command, always closing it."""
    col = open_collection()
    try:
        return fn(col)
    finally:
        with contextlib.suppress(Exception):
            col.close()


def cmd_state(args):
    settings, saved = load_settings(), load_auth()
    data = state_payload(settings, saved)
    if data["connected"]:
        data.update(with_collection(decks_payload))
    return data


def cmd_decks(args):
    settings, saved = load_settings(), load_auth()
    if not saved or not collection_exists():
        return {"ok": False, "error": "signedout", "message": "Not signed in."}
    data = state_payload(settings, saved)
    data.update(with_collection(decks_payload))
    return data


def cmd_login(args):
    if not args:
        return {"ok": False, "error": "usage", "message": "Missing AnkiWeb ID."}
    user = args[0].strip()
    password = sys.stdin.readline().rstrip("\r\n")
    if not user or not password:
        return {"ok": False, "error": "auth", "message": "Enter your AnkiWeb ID and password."}
    settings = load_settings()
    fresh = not collection_exists()

    def run(col):
        auth = col.sync_login(user, password, endpoint_for(settings))
        save_auth(user, auth)
        saved = load_auth()
        return run_sync(col, saved, settings)

    try:
        result = with_collection(run)
    except Exception as exc:
        # A login that failed must not leave a half-made collection behind.
        if fresh:
            remove_local_copy()
        error, message = describe_error(exc)
        return {"ok": False, "error": error, "message": message}
    if not result.get("ok"):
        # Logged in, but the sync needs a decision; keep the token so the
        # next step can finish it.
        result["signedIn"] = True
        return result
    data = state_payload(load_settings(), load_auth())
    data["synced"] = True
    data.update(with_collection(decks_payload))
    return data


def cmd_logout(args):
    saved = load_auth()
    warning = ""
    if saved and collection_exists():
        # Give pending reviews a last chance to reach AnkiWeb first.
        try:
            settings = load_settings()
            result = with_collection(lambda col: run_sync(col, saved, settings))
            if not result.get("ok"):
                warning = "Some changes could not be sent to AnkiWeb first."
        except Exception as exc:
            warning = describe_error(exc)[1]
    force = "--force" in args
    if warning and not force:
        return {"ok": False, "error": "unsynced", "message": warning}
    remove_local_copy()
    settings = load_settings()
    settings["lastSync"] = 0
    save_settings(settings)
    return {"ok": True, "connected": False}


def cmd_sync(args):
    resolve = args[0] if args and args[0] in ("download", "upload") else None
    settings, saved = load_settings(), load_auth()
    if not saved or not collection_exists():
        return {"ok": False, "error": "signedout", "message": "Not signed in."}
    try:
        result = with_collection(lambda col: run_sync(col, saved, settings, resolve))
    except Exception as exc:
        error, message = describe_error(exc)
        return {"ok": False, "error": error, "message": message}
    if not result.get("ok"):
        return result
    data = state_payload(load_settings(), load_auth())
    data.update(with_collection(decks_payload))
    data.update({"synced": True, "full": result["full"], "changes": result["changes"],
                 "serverMessage": result["serverMessage"]})
    return data


MEDIA_TIMEOUT = 3600


def wait_for_media(col):
    """Anki's media sync runs on a background thread: sync_media() returns at
    once. Wait for it, and let media_sync_status() raise if it failed."""
    deadline = time.time() + MEDIA_TIMEOUT
    time.sleep(0.2)
    while col.media_sync_status().active:
        if time.time() > deadline:
            col.abort_media_sync()
            raise RuntimeError("Media sync timed out.")
        time.sleep(0.25)


def sync_media_blocking(col, saved):
    col.sync_media(make_auth(saved))
    wait_for_media(col)


def cmd_media(args):
    settings, saved = load_settings(), load_auth()
    if not saved or not collection_exists():
        return {"ok": False, "error": "signedout", "message": "Not signed in."}
    try:
        with_collection(lambda col: sync_media_blocking(col, saved))
    except Exception as exc:
        error, message = describe_error(exc)
        return {"ok": False, "error": error, "message": message}
    return {"ok": True, "media": True}


def cmd_study(args):
    if not args:
        return {"ok": False, "error": "usage", "message": "Missing deck id."}
    deck_id = int(args[0])
    count = int(args[1]) if len(args) > 1 else 5
    settings = load_settings()
    if settings["lastDeck"] != deck_id:
        settings["lastDeck"] = deck_id
        save_settings(settings)
    if not collection_exists():
        return {"ok": False, "error": "signedout", "message": "Not signed in."}
    payload = with_collection(lambda col: queue_payload(col, deck_id, count))
    payload["ok"] = True
    payload["deck"] = deck_id
    return payload


def cmd_answer(args):
    if len(args) < 3:
        return {"ok": False, "error": "usage", "message": "Usage: answer <deck> <card> <1-4> [ms] [count]"}
    deck_id, card_id, rating = int(args[0]), int(args[1]), int(args[2])
    taken = max(0, min(int(args[3]), MAX_TAKEN_MS)) if len(args) > 3 else 0
    count = int(args[4]) if len(args) > 4 else 5
    if rating not in (1, 2, 3, 4):
        return {"ok": False, "error": "usage", "message": "Rating must be 1 to 4."}
    from anki.scheduler_pb2 import CardAnswer
    ratings = {1: CardAnswer.AGAIN, 2: CardAnswer.HARD, 3: CardAnswer.GOOD, 4: CardAnswer.EASY}

    def run(col):
        answered = True
        try:
            card = col.get_card(card_id)
            states = col._backend.get_scheduling_states(card.id)
            card.start_timer()
            answer = col.sched.build_answer(card=card, states=states, rating=ratings[rating])
            answer.milliseconds_taken = taken
            col.sched.answer_card(answer)
        except Exception as exc:
            # The card changed under us (answered elsewhere, buried, deleted).
            # Report it, and hand back a fresh queue so the shell recovers.
            answered = describe_error(exc)[1]
        payload = queue_payload(col, deck_id, count)
        payload["answered"] = answered is True
        if answered is not True:
            payload["note"] = answered
        payload.update(day_stats(col))
        return payload

    if not collection_exists():
        return {"ok": False, "error": "signedout", "message": "Not signed in."}
    payload = with_collection(run)
    payload["ok"] = True
    payload["deck"] = deck_id
    return payload


def cmd_set(args):
    if len(args) < 2 or args[0] not in DEFAULT_SETTINGS or args[0] in ("lastSync",):
        return {"ok": False, "error": "usage", "message": "Unknown setting."}
    key, raw = args[0], args[1]
    settings = load_settings()
    default = DEFAULT_SETTINGS[key]
    if isinstance(default, bool):
        settings[key] = raw.lower() in ("1", "true", "yes", "on")
    elif isinstance(default, int):
        settings[key] = int(raw)
    else:
        settings[key] = raw.strip()
    save_settings(settings)
    return state_payload(settings, load_auth())


COMMANDS = {
    "state": cmd_state, "decks": cmd_decks, "login": cmd_login, "logout": cmd_logout,
    "sync": cmd_sync, "media": cmd_media, "study": cmd_study, "answer": cmd_answer,
    "set": cmd_set,
}


def main(argv):
    command = argv[0] if argv else "state"

    if command == "setup":
        with locked():
            out(setup_engine())
        return 0
    if command not in COMMANDS:
        fail("usage", "Unknown command: " + command)
        return 0

    if not engine_ready():
        reexec_in_venv(argv)
        if command == "state":
            settings = load_settings()
            out({"ok": True, "engine": False, "connected": False, "user": "",
                 "settings": settings_view(settings), "customServer": False})
        else:
            fail("engine", "The Anki engine is not installed yet.")
        return 0

    # Settings changes need no collection, so they never wait for a sync.
    if command == "set":
        out(cmd_set(argv[1:]))
        return 0

    try:
        with locked():
            out(COMMANDS[command](argv[1:]))
    except Exception as exc:
        error, message = describe_error(exc)
        out({"ok": False, "error": error, "message": message})
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
