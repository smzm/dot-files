#!/usr/bin/env python3
"""Backend for the bar's "silent notifications" switch.

Works with the common Wayland notification daemons and picks whichever
one is running:

    mako    do-not-disturb mode (the mode is added to mako's config if the
            config has none, because a mode without a section does nothing)
    dunst   dunstctl pause
    hokum   hokum dnd on|off
    swaync  swaync-client do-not-disturb

Every command prints one JSON object, because the QML side parses stdout.

    notify-ctl.py status
    notify-ctl.py set silent|loud
"""

import json
import os
import shutil
import subprocess
import sys
from pathlib import Path

HOME = Path.home()
CONFIG_DIR = Path(os.environ.get("XDG_CONFIG_HOME") or HOME / ".config")
MAKO_CONFIGS = (CONFIG_DIR / "mako" / "config", HOME / ".mako" / "config")
MAKO_MODE = "do-not-disturb"
MAKO_SECTION = "[mode=" + MAKO_MODE + "]"

DAEMONS = ("mako", "swaync", "dunst", "hokum")
CONTROLS = {
    "mako": "makoctl",
    "swaync": "swaync-client",
    "dunst": "dunstctl",
    "hokum": "hokum",
}

# Quickshell is often started from a compositor with a short PATH, so the
# control tools are also looked for in the usual places.
EXTRA_PATH = (
    str(HOME / ".local" / "bin"),
    "/usr/local/bin",
    "/usr/bin",
    "/bin",
    "/run/current-system/sw/bin",
)


# The control tools are run by bare name, so make sure those places are on PATH.
os.environ["PATH"] = os.pathsep.join(
    [os.environ.get("PATH", "")] + [d for d in EXTRA_PATH if d not in os.environ.get("PATH", "")]
)


def run(args, timeout=4):
    try:
        return subprocess.run(args, capture_output=True, text=True, timeout=timeout)
    except (OSError, subprocess.TimeoutExpired):
        return None


def ok(out):
    return out is not None and out.returncode == 0


def emit(payload):
    print(json.dumps(payload))


def fail(message):
    emit({"ok": False, "error": message})
    return 1


def running(name):
    return ok(run(["pgrep", "-x", name], timeout=2))


def find_tool(name):
    """Path of a control tool, searching a wider PATH than the shell's own."""
    found = shutil.which(name)
    if found:
        return found
    path = os.pathsep.join(EXTRA_PATH)
    return shutil.which(name, path=path) or ""


def notification_owner():
    """Process name of whatever owns org.freedesktop.Notifications.

    The daemon that really serves notifications is the one to control, even if
    its binary has been renamed or another daemon is also running.
    """
    out = run(["busctl", "--user", "status", "org.freedesktop.Notifications"], timeout=3)
    if ok(out):
        for line in out.stdout.splitlines():
            if line.startswith("Comm="):
                return line[5:].strip()
    return ""


def detect():
    """The notification daemon that is running and has a control tool."""
    owner = notification_owner()
    if owner in DAEMONS and find_tool(CONTROLS[owner]):
        return owner
    for name in DAEMONS:
        if find_tool(CONTROLS[name]) and running(name):
            return name
    return ""


def explain_missing():
    """Why no daemon could be controlled, in words a person can act on."""
    owner = notification_owner()
    if owner in DAEMONS:
        return owner + " is running, but its control tool (" + CONTROLS[owner] + ") was not found"
    for name in DAEMONS:
        if running(name):
            return name + " is running, but its control tool (" + CONTROLS[name] + ") was not found"
    if owner:
        return owner + " shows your notifications; only mako, dunst, swaync and hokum can be switched"
    return "No notification daemon is running. Start mako, dunst, swaync or hokum."


# ------------------------------------------------------------------- state


def is_silent(daemon):
    """True or False, or None if it could not be read."""
    if daemon == "mako":
        out = run(["makoctl", "mode"])
        if not ok(out):
            return None
        return MAKO_MODE in out.stdout.split()
    if daemon == "dunst":
        out = run(["dunstctl", "is-paused"])
        if not ok(out):
            return None
        return out.stdout.strip() == "true"
    if daemon == "hokum":
        # `hokum dnd --json` prints {"dnd":true}; plain `hokum dnd` prints on/off.
        out = run(["hokum", "dnd", "--json"])
        if ok(out):
            try:
                return bool(json.loads(out.stdout).get("dnd"))
            except (ValueError, AttributeError):
                pass
        out = run(["hokum", "dnd"])
        if not ok(out):
            return None
        word = out.stdout.strip().lower()
        return word in ("on", "true", "yes", "enabled")
    if daemon == "swaync":
        out = run(["swaync-client", "-D"])
        if not ok(out):
            return None
        return out.stdout.strip() == "true"
    return None


def status():
    daemon = detect()
    silent = is_silent(daemon) if daemon else None
    available = bool(daemon) and silent is not None
    if available:
        reason = ""
    elif daemon:
        reason = "Could not read the state of " + daemon
    else:
        reason = explain_missing()
    return {
        "ok": True,
        "available": available,
        "daemon": daemon,
        "silent": bool(silent),
        "reason": reason,
    }


# ------------------------------------------------------------------ setting


def ensure_mako_mode():
    """mako only hides notifications in a mode if its config defines it."""
    path = next((p for p in MAKO_CONFIGS if p.exists()), MAKO_CONFIGS[0])
    try:
        text = path.read_text() if path.exists() else ""
    except OSError as error:
        return "Could not read " + str(path) + ": " + str(error)
    if MAKO_SECTION in text:
        return ""
    block = "\n" + MAKO_SECTION + "\ninvisible=1\n"
    try:
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(text + ("" if text.endswith("\n") or not text else "\n") + block)
    except OSError as error:
        return "Could not write " + str(path) + ": " + str(error)
    run(["makoctl", "reload"])
    return ""


def set_silent(daemon, silent):
    if daemon == "mako":
        problem = ensure_mako_mode() if silent else ""
        if problem:
            return problem
        out = run(["makoctl", "mode", "-a" if silent else "-r", MAKO_MODE])
    elif daemon == "dunst":
        out = run(["dunstctl", "set-paused", "true" if silent else "false"])
    elif daemon == "hokum":
        out = run(["hokum", "dnd", "on" if silent else "off"])
    elif daemon == "swaync":
        out = run(["swaync-client", "-dy" if silent else "-dn"])
    else:
        return "No notification daemon was found"
    if not ok(out):
        return ((out.stderr or out.stdout).strip() if out else "") or (
            "Could not change " + daemon
        )
    return ""


def do_set(value):
    if value not in ("silent", "loud"):
        return fail("Unknown mode")
    daemon = detect()
    if not daemon:
        return fail("No notification daemon (mako, dunst, swaync or hokum) is running")
    problem = set_silent(daemon, value == "silent")
    if problem:
        return fail(problem)
    emit(status())
    return 0


def main():
    command = sys.argv[1] if len(sys.argv) > 1 else "status"
    try:
        if command == "status":
            emit(status())
            return 0
        if command == "set" and len(sys.argv) == 3:
            return do_set(sys.argv[2])
        return fail("Unknown command")
    except Exception as error:  # noqa: BLE001 - report, never trace on stdout
        return fail(str(error))


if __name__ == "__main__":
    sys.exit(main())
