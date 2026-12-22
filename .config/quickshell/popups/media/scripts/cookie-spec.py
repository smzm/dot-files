#!/usr/bin/env python3
"""Find the login (cookies) of the browser that is playing, for yt-dlp.

No browser is hard coded. The player is identified by its D-Bus name, that
name is traced to the process that owns it, and the profile is whatever that
process (or its child processes) really has open: the cookie database. The
result is passed to yt-dlp as --cookies-from-browser <value>, so it works for
Firefox and every fork of it (Zen, LibreWolf, ...) and for Chromium and its
forks, wherever their profile lives (native, Flatpak, Snap, custom path).

usage: cookie-spec.py [--candidates] "<dbus name>|<desktop entry>|<identity>" [page url] [site url]
stdout: <yt-dlp value><TAB><short note about how it was found>
        (empty value when the player has no browser login, e.g. mpv)
        With --candidates, each following line is another container login
        to try if the first one is rejected.

Firefox-based browsers (including Zen) can have cookies still in
cookies.sqlite-wal. yt-dlp copies only cookies.sqlite, so the helper makes a
self-contained snapshot that includes the WAL updates before returning the
profile path.

For Firefox-based browsers (including Zen) that use containers/workspaces,
the container of the tab playing the page is appended to the profile
(firefox:PROFILE::CONTAINER). Without it yt-dlp merges cookies from every
container and the site may receive another container's login.

Checks made so the profile is really the player's:
  * the process comes from the player's own D-Bus connection; only when that
    cannot be used (sandboxed browsers go through a proxy) the processes are
    searched by the player's name instead, and a proxy/helper is never used;
  * the profile must be proven by an open file of that process tree, or by
    the process's own command line; nothing is guessed from folder names;
  * if the browser is not running any more, the profile last proven for the
    same player is used, and the note says so.
"""

import ctypes
import json
import os
import re
import shutil
import sqlite3
import struct
import subprocess
import sys
import time
from pathlib import Path
from urllib.parse import parse_qs, urlparse

CACHE = (
    Path(os.environ.get("XDG_CACHE_HOME") or Path.home() / ".cache")
    / "quickshell"
    / "media"
    / "cookie-profile.json"
)

FIREFOX_FILES = {"cookies.sqlite", "cookies.sqlite-wal", "cookies.sqlite-shm"}
CHROMIUM_FILES = {"Cookies", "Cookies-journal"}

# yt-dlp names for Chromium browsers. Only needed so yt-dlp opens the right
# keyring entry to decrypt the cookies; the profile path itself is found above.
YTDLP_CHROMIUM = ["brave", "chromium", "chrome", "edge", "opera", "vivaldi", "whale"]

# Programs that only relay a sandboxed app's D-Bus traffic: not the browser.
PROXIES = ("xdg-dbus-proxy", "bwrap", "snapd", "dbus-daemon", "dbus-broker")


# ---- processes -------------------------------------------------------------


def read(path):
    try:
        with open(path, "rb") as f:
            return f.read()
    except OSError:
        return b""


def cmdline(pid):
    return [
        a.decode("utf-8", "replace")
        for a in read(f"/proc/{pid}/cmdline").split(b"\0")
        if a
    ]


def exe_name(pid):
    try:
        return os.path.basename(os.readlink(f"/proc/{pid}/exe"))
    except OSError:
        return read(f"/proc/{pid}/comm").decode("utf-8", "replace").strip()


def process_table():
    """pid -> parent pid, for every process we can see."""
    table = {}
    for entry in os.listdir("/proc"):
        if not entry.isdigit():
            continue
        stat = read(f"/proc/{entry}/stat").decode("utf-8", "replace")
        end = stat.rfind(")")  # the name in the second field may hold spaces
        fields = stat[end + 2 :].split() if end > 0 else []
        if len(fields) > 1 and fields[1].isdigit():
            table[int(entry)] = int(fields[1])
    return table


def descendants(pid, table):
    children = {}
    for child, parent in table.items():
        children.setdefault(parent, []).append(child)
    tree, queue = [], [pid]
    while queue:
        current = queue.pop()
        tree.append(current)
        queue.extend(children.get(current, []))
    return tree


def dbus_pid(name):
    """Process id that owns a D-Bus name on the session bus."""
    attempts = [
        (
            [
                "busctl",
                "--user",
                "call",
                "org.freedesktop.DBus",
                "/org/freedesktop/DBus",
                "org.freedesktop.DBus",
                "GetConnectionUnixProcessID",
                "s",
                name,
            ],
            r"u\s+(\d+)",
        ),
        (
            [
                "gdbus",
                "call",
                "--session",
                "--dest",
                "org.freedesktop.DBus",
                "--object-path",
                "/org/freedesktop/DBus",
                "--method",
                "org.freedesktop.DBus.GetConnectionUnixProcessID",
                name,
            ],
            r"uint32\s+(\d+)",
        ),
    ]
    for command, pattern in attempts:
        try:
            out = subprocess.run(
                command, capture_output=True, text=True, timeout=4, check=False
            )
        except (OSError, subprocess.SubprocessError):
            continue
        match = re.search(pattern, out.stdout)
        if out.returncode == 0 and match:
            return int(match.group(1))
    return 0


def name_tokens(dbus, desktop, identity):
    """Words naming the player, strongest source first."""
    base = re.sub(r"^org\.mpris\.MediaPlayer2\.", "", dbus)
    base = re.sub(r"\.instance.*$", "", base)
    ordered = []
    for source in (desktop.removesuffix(".desktop"), identity, base):
        for word in re.split(r"[^A-Za-z0-9]+", source.lower()):
            if (
                len(word) >= 3
                and word
                not in ("org", "com", "app", "net", "io", "browser", "web", "the")
                and word not in ordered
            ):
                ordered.append(word)
    return ordered


def candidate_pids(dbus, desktop, identity):
    """Processes that may be the player, best first, with how each was found."""
    found = []
    if dbus:
        pid = dbus_pid(dbus)
        if (
            pid
            and exe_name(pid).lower() not in PROXIES
            and not any(p in exe_name(pid).lower() for p in PROXIES)
        ):
            found.append((pid, "player's D-Bus connection"))
            return found
    # Fallback: search running programs by the player's name. Only top-level
    # processes (not the browser's own content/renderer helpers).
    tokens = name_tokens(dbus, desktop, identity)
    table = process_table()
    ranked = []
    for pid, parent in table.items():
        if pid == os.getpid():
            continue
        exe = exe_name(pid).lower()
        if any(p in exe for p in PROXIES):
            continue
        args = cmdline(pid)
        if any(
            a.startswith(("--type=", "-contentproc")) or a == "-contentproc"
            for a in args
        ):
            continue
        haystack = " ".join([exe, os.path.basename(args[0]).lower() if args else ""])
        for rank, token in enumerate(tokens):
            if token in haystack:
                ranked.append((rank, pid))
                break
    ranked.sort()
    return [(pid, "process named like the player") for _, pid in ranked]


# ---- profile ---------------------------------------------------------------


def open_files(pid):
    result = []
    base = f"/proc/{pid}/fd"
    try:
        entries = os.listdir(base)
    except OSError:
        return result
    for entry in entries:
        try:
            result.append(os.readlink(os.path.join(base, entry)))
        except OSError:
            pass
    return result


def profile_from_files(pids):
    """(family, profile folder, process) proven by files a process has open."""
    for pid in pids:
        for path in open_files(pid):
            name = os.path.basename(path)
            if name in FIREFOX_FILES:
                return "firefox", os.path.dirname(path), pid
            if name in CHROMIUM_FILES:
                folder = os.path.dirname(path)
                if os.path.basename(folder) == "Network":
                    folder = os.path.dirname(folder)
                return "chromium", folder, pid
    return None


def arg_value(args, *names):
    for i, arg in enumerate(args):
        for name in names:
            if arg == name and i + 1 < len(args):
                return args[i + 1]
            if arg.startswith(name + "="):
                return arg.split("=", 1)[1]
    return ""


def profile_from_cmdline(pids):
    """Profile named on the browser's own command line (fallback to open files)."""
    for pid in pids:
        args = cmdline(pid)
        folder = arg_value(args, "-profile", "--profile")
        if folder and any((Path(folder) / f).exists() for f in FIREFOX_FILES):
            return "firefox", folder, pid
        data = arg_value(args, "--user-data-dir")
        if data:
            sub = arg_value(args, "--profile-directory") or "Default"
            for candidate in (Path(data) / sub, Path(data)):
                if (candidate / "Cookies").exists() or (
                    candidate / "Network" / "Cookies"
                ).exists():
                    return "chromium", str(candidate), pid
    return None


def chromium_name(pids):
    """yt-dlp's name for this Chromium browser (selects the right keyring entry)."""
    text = " ".join(
        " ".join([exe_name(p).lower()] + cmdline(p)[:1]).lower() for p in pids
    )
    for name in YTDLP_CHROMIUM:
        if name in text:
            return name
    if "msedge" in text:
        return "edge"
    if "google-chrome" in text:
        return "chrome"
    return "chromium"


# ---- Firefox/Zen containers (workspaces) -----------------------------------


SESSION_FILES = (
    "sessionstore-backups/recovery.jsonlz4",
    "zen-sessions.jsonlz4",
    "sessionstore-backups/recovery.baklz4",
    "sessionstore-backups/previous.jsonlz4",
)


def read_jsonlz4(path):
    """Read Firefox's mozLz40 JSON session files (raw LZ4 block after header)."""
    try:
        blob = Path(path).read_bytes()
    except OSError:
        return None
    if len(blob) < 12 or blob[:8] != b"mozLz40\0":
        return None
    try:
        size = struct.unpack("<I", blob[8:12])[0]
        if size <= 0 or size > 64 * 1024 * 1024:
            return None
        lib = ctypes.CDLL("liblz4.so.1")
        lib.LZ4_decompress_safe.argtypes = [
            ctypes.c_char_p,
            ctypes.c_char_p,
            ctypes.c_int,
            ctypes.c_int,
        ]
        lib.LZ4_decompress_safe.restype = ctypes.c_int
        out = ctypes.create_string_buffer(size)
        written = lib.LZ4_decompress_safe(blob[12:], out, len(blob) - 12, size)
        if written <= 0:
            return None
        return json.loads(out.raw[:written].decode("utf-8", "replace"))
    except (OSError, ValueError, ctypes.ArgumentError):
        return None


def youtube_id(url):
    try:
        parsed = urlparse(url)
    except ValueError:
        return ""
    host = (parsed.hostname or "").lower()
    if host == "youtu.be" or host.endswith(".youtu.be"):
        return parsed.path.strip("/").split("/")[0]
    if host == "youtube.com" or host.endswith(".youtube.com"):
        path = parsed.path.strip("/")
        parts = path.split("/") if path else []
        if path == "watch":
            return (parse_qs(parsed.query).get("v") or [""])[0]
        if len(parts) >= 2 and parts[0] in ("shorts", "live", "embed", "v"):
            return parts[1]
    return ""


def media_identity(url):
    """Comparable identity of a media page (same YouTube video, or same URL)."""
    if not isinstance(url, str) or not url:
        return None
    video = youtube_id(url)
    if video:
        return ("youtube", video)
    try:
        parsed = urlparse(url)
    except ValueError:
        return None
    if parsed.scheme not in ("http", "https"):
        return None
    return (
        "url",
        (parsed.hostname or "").lower(),
        parsed.path.rstrip("/"),
        parsed.query,
    )


def session_tabs(folder):
    for relative in SESSION_FILES:
        data = read_jsonlz4(Path(folder) / relative)
        if not isinstance(data, dict):
            continue
        tabs = []
        for window in data.get("windows") or []:
            if isinstance(window, dict):
                tabs.extend(
                    tab for tab in window.get("tabs") or [] if isinstance(tab, dict)
                )
        if not tabs:
            tabs = [tab for tab in data.get("tabs") or [] if isinstance(tab, dict)]
        if tabs:
            return tabs
    return []


def container_name(folder, context_id, identities=None):
    """yt-dlp's container name for a Firefox userContextId."""
    if not context_id:
        return "none"
    if identities is None:
        try:
            identities = (
                json.loads(
                    (Path(folder) / "containers.json").read_text(encoding="utf-8")
                ).get("identities")
                or []
            )
        except (OSError, ValueError):
            return None
    for context in identities:
        if not isinstance(context, dict) or context.get("userContextId") != context_id:
            continue
        name = str(context.get("name") or "")
        if name and not name.startswith("userContextIdInternal."):
            return name
    return None


def container_token(folder, context_id):
    return container_name(folder, context_id)


def firefox_container_candidates(folder, page_url, site_url):
    """Ordered container names to try for a Firefox/Zen profile.

    The tab playing the page comes first. If the session file has not been
    written since the page was opened, recently active tabs (same workspace
    container) come next. Remaining containers and the default container are
    fallbacks that download.sh can try when a site rejects a login.
    """
    wanted = {media_identity(page_url), media_identity(site_url)} - {None}
    identities = None
    try:
        identities = (
            json.loads(
                (Path(folder) / "containers.json").read_text(encoding="utf-8")
            ).get("identities")
            or []
        )
    except (OSError, ValueError):
        pass

    scored = []
    for tab in session_tabs(folder):
        entries = [
            entry for entry in tab.get("entries") or [] if isinstance(entry, dict)
        ]
        matched = bool(wanted) and any(
            media_identity(entry.get("url")) in wanted for entry in entries[-4:]
        )
        active = 1 if tab.get("_zenIsActiveTab") else 0
        try:
            last_accessed = int(tab.get("lastAccessed") or 0)
        except (TypeError, ValueError):
            last_accessed = 0
        try:
            context_id = int(tab.get("userContextId") or 0)
        except (TypeError, ValueError):
            context_id = 0
        scored.append(((1 if matched else 0, active, last_accessed), context_id))
    scored.sort(key=lambda item: item[0], reverse=True)

    candidates = []
    for _, context_id in scored:
        token = container_name(folder, context_id, identities)
        if token and token not in candidates:
            candidates.append(token)
    if identities is None:
        identities = []
    for context in identities:
        if not isinstance(context, dict):
            continue
        token = container_name(folder, context.get("userContextId"), identities)
        if token and token not in candidates:
            candidates.append(token)
    if "none" not in candidates:
        candidates.append("none")
    return candidates


def cleanup_snapshots(max_age=24 * 60 * 60):
    try:
        now = time.time()
        for entry in CACHE.parent.iterdir():
            if not entry.name.startswith("cookie-snapshot-") or not entry.is_dir():
                continue
            try:
                if now - entry.stat().st_mtime > max_age:
                    shutil.rmtree(entry, ignore_errors=True)
            except OSError:
                pass
    except OSError:
        pass


def snapshot_firefox_profile(folder):
    """Make a self-contained cookie DB including Firefox's live WAL updates.

    yt-dlp copies only cookies.sqlite to a temporary folder, so a running
    Firefox/Zen whose recent cookies are still in cookies.sqlite-wal makes it
    read stale logins. The snapshot merges the WAL into one database.
    """
    source_folder = Path(folder)
    if not (source_folder / "cookies.sqlite").is_file():
        return folder
    cleanup_snapshots()
    try:
        CACHE.parent.mkdir(parents=True, exist_ok=True)
        destination = CACHE.parent / (
            f"cookie-snapshot-{os.getpid()}-{os.urandom(4).hex()}"
        )
        destination.mkdir(mode=0o700)
    except OSError:
        return folder

    try:
        for suffix in ("", "-wal"):
            source = source_folder / f"cookies.sqlite{suffix}"
            if source.is_file():
                shutil.copyfile(source, destination / source.name)
        containers = source_folder / "containers.json"
        if containers.is_file():
            shutil.copyfile(containers, destination / "containers.json")
        connection = sqlite3.connect(str(destination / "cookies.sqlite"), timeout=2)
        try:
            connection.execute("PRAGMA wal_checkpoint(TRUNCATE)")
        finally:
            connection.close()
        for suffix in ("-wal", "-shm"):
            try:
                (destination / f"cookies.sqlite{suffix}").unlink()
            except OSError:
                pass
        return str(destination)
    except (OSError, sqlite3.Error):
        shutil.rmtree(destination, ignore_errors=True)
        return folder


def spec_folder(spec):
    """Profile folder from a yt-dlp browser spec (without ::container)."""
    if ":" not in spec:
        return ""
    return spec.split(":", 1)[1].split("::", 1)[0]


def spec_for(family, folder, pids, container=None):
    if family == "firefox":
        spec = f"firefox:{folder}"
        return f"{spec}::{container}" if container else spec
    return f"{chromium_name(pids)}:{folder}"


# ---- cache of the last proven profile ---------------------------------------


def cache_key(dbus, desktop, identity):
    return (desktop or re.sub(r"\.instance.*$", "", dbus) or identity).lower()


def cache_load():
    try:
        return json.loads(CACHE.read_text())
    except (OSError, ValueError):
        return {}


def cache_save(key, spec):
    data = cache_load()
    data[key] = spec
    try:
        CACHE.parent.mkdir(parents=True, exist_ok=True)
        CACHE.write_text(json.dumps(data))
    except OSError:
        pass


def main() -> int:
    argv = sys.argv[1:]
    show_candidates = bool(argv and argv[0] == "--candidates")
    if show_candidates:
        argv = argv[1:]
    raw = argv[0] if len(argv) > 0 else ""
    page_url = argv[1] if len(argv) > 1 else ""
    site_url = argv[2] if len(argv) > 2 else ""
    parts = (raw.split("|") + ["", "", ""])[:3]
    dbus, desktop, identity = (p.strip() for p in parts)
    if not (dbus or desktop or identity):
        return 0

    table = None
    for pid, how in candidate_pids(dbus, desktop, identity):
        table = table or process_table()
        tree = descendants(pid, table)
        proven = profile_from_files(tree) or profile_from_cmdline(tree)
        if proven:
            family, folder, owner = proven
            containers = []
            cached_spec = ""
            if family == "firefox":
                containers = firefox_container_candidates(folder, page_url, site_url)
                cached_spec = spec_for(family, folder, tree, containers[0])
                source_folder = snapshot_firefox_profile(folder)
                specs = [
                    spec_for(family, source_folder, tree, container)
                    for container in containers
                ]
            else:
                cached_spec = spec_for(family, folder, tree)
                specs = [cached_spec]
            cache_save(cache_key(dbus, desktop, identity), cached_spec)
            spec = specs[0]
            note = (
                f"{exe_name(owner)} (pid {owner}) has this profile open, "
                f"found via {how}"
            )
            if family == "firefox":
                container = containers[0]
                label = (
                    "default container"
                    if container == "none"
                    else f"container {container!r}"
                )
                note += f"; using {label} (playing tab / active workspace)"
            print(f"{spec}\t{note}")
            if show_candidates:
                for alternative in specs[1:]:
                    print(alternative)
            return 0

    # Not running (or sandboxed so that nothing is visible): last proven profile.
    spec = cache_load().get(cache_key(dbus, desktop, identity), "")
    folder = spec_folder(spec)
    if spec and folder and os.path.isdir(folder):
        if spec.startswith("firefox:"):
            container = spec.split("::", 1)[1] if "::" in spec else ""
            folder = snapshot_firefox_profile(folder)
            spec = (
                f"firefox:{folder}::{container}" if container else f"firefox:{folder}"
            )
        print(f"{spec}\tplayer is not running; using the profile last seen for it")
        return 0
    print(
        "\tthe player has no browser profile open (it is not a browser, or it is not running)"
    )
    return 0


if __name__ == "__main__":
    sys.exit(main())
