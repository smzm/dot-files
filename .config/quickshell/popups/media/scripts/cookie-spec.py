#!/usr/bin/env python3
"""Find the login (cookies) of the browser that is playing, for yt-dlp.

No browser is hard coded. The player is identified by its D-Bus name, that
name is traced to the process that owns it, and the profile is whatever that
process (or its child processes) really has open: the cookie database. The
result is passed to yt-dlp as --cookies-from-browser <value>, so it works for
Firefox and every fork of it (Zen, LibreWolf, ...) and for Chromium and its
forks, wherever their profile lives (native, Flatpak, Snap, custom path).

usage: cookie-spec.py "<dbus name>|<desktop entry>|<identity>"
stdout: <yt-dlp value><TAB><short note about how it was found>
        (empty value when the player has no browser login, e.g. mpv)

Checks made so the profile is really the player's:
  * the process comes from the player's own D-Bus connection; only when that
    cannot be used (sandboxed browsers go through a proxy) the processes are
    searched by the player's name instead, and a proxy/helper is never used;
  * the profile must be proven by an open file of that process tree, or by
    the process's own command line; nothing is guessed from folder names;
  * if the browser is not running any more, the profile last proven for the
    same player is used, and the note says so.
"""
import json
import os
import re
import subprocess
import sys
from pathlib import Path

CACHE = (Path(os.environ.get("XDG_CACHE_HOME") or Path.home() / ".cache")
         / "quickshell" / "media" / "cookie-profile.json")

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
    return [a.decode("utf-8", "replace") for a in read(f"/proc/{pid}/cmdline").split(b"\0") if a]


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
        fields = stat[end + 2:].split() if end > 0 else []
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
        (["busctl", "--user", "call", "org.freedesktop.DBus", "/org/freedesktop/DBus",
          "org.freedesktop.DBus", "GetConnectionUnixProcessID", "s", name],
         r"u\s+(\d+)"),
        (["gdbus", "call", "--session", "--dest", "org.freedesktop.DBus",
          "--object-path", "/org/freedesktop/DBus",
          "--method", "org.freedesktop.DBus.GetConnectionUnixProcessID", name],
         r"uint32\s+(\d+)"),
    ]
    for command, pattern in attempts:
        try:
            out = subprocess.run(command, capture_output=True, text=True, timeout=4, check=False)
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
            if len(word) >= 3 and word not in ("org", "com", "app", "net", "io", "browser", "web", "the") \
                    and word not in ordered:
                ordered.append(word)
    return ordered


def candidate_pids(dbus, desktop, identity):
    """Processes that may be the player, best first, with how each was found."""
    found = []
    if dbus:
        pid = dbus_pid(dbus)
        if pid and exe_name(pid).lower() not in PROXIES and not any(p in exe_name(pid).lower() for p in PROXIES):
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
        if any(a.startswith(("--type=", "-contentproc")) or a == "-contentproc" for a in args):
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
                if (candidate / "Cookies").exists() or (candidate / "Network" / "Cookies").exists():
                    return "chromium", str(candidate), pid
    return None


def chromium_name(pids):
    """yt-dlp's name for this Chromium browser (selects the right keyring entry)."""
    text = " ".join(" ".join([exe_name(p).lower()] + cmdline(p)[:1]).lower() for p in pids)
    for name in YTDLP_CHROMIUM:
        if name in text:
            return name
    if "msedge" in text:
        return "edge"
    if "google-chrome" in text:
        return "chrome"
    return "chromium"


def spec_for(family, folder, pids):
    return f"firefox:{folder}" if family == "firefox" else f"{chromium_name(pids)}:{folder}"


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
    raw = sys.argv[1] if len(sys.argv) > 1 else ""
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
            spec = spec_for(family, folder, tree)
            cache_save(cache_key(dbus, desktop, identity), spec)
            print(f"{spec}\t{exe_name(owner)} (pid {owner}) has this profile open, found via {how}")
            return 0

    # Not running (or sandboxed so that nothing is visible): last proven profile.
    spec = cache_load().get(cache_key(dbus, desktop, identity), "")
    folder = spec.split(":", 1)[1] if ":" in spec else ""
    if spec and folder and os.path.isdir(folder):
        print(f"{spec}\tplayer is not running; using the profile last seen for it")
        return 0
    print("\tthe player has no browser profile open (it is not a browser, or it is not running)")
    return 0


if __name__ == "__main__":
    sys.exit(main())
