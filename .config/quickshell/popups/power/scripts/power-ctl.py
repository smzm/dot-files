#!/usr/bin/env python3
"""Backend for the power widget.

Power actions go through systemd/logind, and Lock goes through logind too so
hypridle's lock_cmd is the one place that decides how the screen locks. Idle
rules (lock the screen, turn the monitors off, sleep, shut down) are
listeners in hypridle's config; a missing listener is created when its rule
is first switched on, and a rule that needs several listeners moves them
all together. hypridle only reads its config at startup, so a change
restarts the daemon (and starts it if it was not running).

Every command prints one JSON object, because the QML side parses stdout.
"""

import json
import os
import re
import shutil
import signal
import subprocess
import sys
import time
from pathlib import Path

HOME = Path.home()
CONFIG_DIR = Path(os.environ.get("XDG_CONFIG_HOME") or HOME / ".config")
HYPRIDLE_CONF = CONFIG_DIR / "hypr" / "hypridle.conf"

# hypridle needs a positive timeout. A week of uninterrupted idleness is
# "never" for every practical purpose and keeps the listener valid.
NEVER = 7 * 24 * 3600

LOCKERS = (
    ("hyprlock", ["hyprlock"]),
    ("swaylock", ["swaylock", "-f"]),
    ("gtklock", ["gtklock"]),
    ("waylock", ["waylock"]),
)


# ----------------------------------------------------------------- helpers


def run(args, timeout=6):
    try:
        return subprocess.run(args, capture_output=True, text=True, timeout=timeout)
    except (OSError, subprocess.TimeoutExpired):
        return None


def emit(payload):
    print(json.dumps(payload))


def fail(message):
    emit({"ok": False, "error": message})
    return 1


def which(name):
    return shutil.which(name)


def logind_answer(method):
    """Read one of logind's Can* answers: yes, no, na, challenge, or None.

    "challenge" means the action works but polkit may ask for a password, so
    callers treat it as available.
    """
    out = run(
        [
            "busctl",
            "call",
            "org.freedesktop.login1",
            "/org/freedesktop/login1",
            "org.freedesktop.login1.Manager",
            method,
        ],
        timeout=2,
    )
    if out is None or out.returncode != 0:
        return None
    match = re.search(r'"(yes|no|na|challenge)"', out.stdout)
    return match.group(1) if match else None


def logind_can(method):
    """True or False from logind, or None if it could not be read."""
    answer = logind_answer(method)
    if answer is None:
        return None
    return answer in ("yes", "challenge")


# ----------------------------------------------------------------- battery


def battery():
    for path in sorted(Path("/sys/class/power_supply").glob("BAT*")):
        try:
            capacity = int((path / "capacity").read_text().strip())
        except (OSError, ValueError):
            continue
        try:
            state = (path / "status").read_text().strip().lower()
        except OSError:
            state = ""
        return {
            "percent": max(0, min(100, capacity)),
            "charging": state in ("charging", "full"),
            "status": state,
        }
    return None


# ----------------------------------------------------------------- hypridle


def hypridle_pids():
    out = run(["pgrep", "-x", "hypridle"], timeout=2)
    if out is None or out.returncode != 0:
        return []
    pids = []
    for line in out.stdout.split():
        try:
            pids.append(int(line))
        except ValueError:
            pass
    return pids


def hypridle_cmdline(pid):
    try:
        raw = Path(f"/proc/{pid}/cmdline").read_bytes()
    except OSError:
        return []
    return [part.decode(errors="replace") for part in raw.split(b"\0") if part]


def hypridle_config(pid):
    args = hypridle_cmdline(pid)
    for index, arg in enumerate(args):
        if arg in ("-c", "--config") and index + 1 < len(args):
            return Path(args[index + 1]).expanduser()
        if arg.startswith("--config="):
            return Path(arg.split("=", 1)[1]).expanduser()
    return HYPRIDLE_CONF


def strip_comment(line):
    if line.lstrip().startswith("#"):
        return ""
    return line.split("#", 1)[0]


def find_blocks(lines, name):
    """Return `name { ... }` blocks as dicts with start, end and timeout line."""
    blocks = []
    current = None
    depth = 0
    opener = re.compile(r"^\s*" + re.escape(name) + r"\s*\{")
    for index, line in enumerate(lines):
        code = strip_comment(line)
        opens = code.count("{")
        closes = code.count("}")
        if current is None:
            if opener.match(code):
                current = {"start": index, "timeout": None}
                depth = opens - closes
                if depth <= 0:
                    current["end"] = index
                    blocks.append(current)
                    current = None
            continue
        if current["timeout"] is None and re.match(r"^\s*timeout\s*=", code):
            current["timeout"] = index
        depth += opens - closes
        if depth <= 0:
            current["end"] = index
            blocks.append(current)
            current = None
    return blocks


def listener_blocks(lines):
    return find_blocks(lines, "listener")


IDLE_RULES = ("lock", "display", "suspend", "poweroff")


def classify_listener(lines, block):
    command = ""
    for line in lines[block["start"] : block["end"] + 1]:
        code = strip_comment(line)
        match = re.match(r"^\s*on-timeout\s*=\s*(.+)$", code)
        if match:
            command = match.group(1).lower()
            break
    if "dpms" in command and ("off" in command or "disable" in command):
        return "display"
    if "poweroff" in command or "shutdown" in command:
        return "poweroff"
    if "suspend" in command and ("systemctl" in command or "loginctl" in command):
        return "suspend"
    if ("lock" in command or "screensaver" in command) and "dpms" not in command:
        return "lock"
    return None


def listener_timeout(lines, block):
    match = re.match(r"^\s*timeout\s*=\s*(\d+)", strip_comment(lines[block["timeout"]]))
    return int(match.group(1)) if match else None


def rule_blocks(lines, kind):
    """Every listener that implements one idle rule, with its timeout.

    A rule can need several listeners (a screensaver at 150 s and a lock at
    151 s, say), and all of them have to move together or the rule keeps
    firing after it was switched off.
    """
    found = []
    for block in listener_blocks(lines):
        if block["timeout"] is None or classify_listener(lines, block) != kind:
            continue
        value = listener_timeout(lines, block)
        if value is not None:
            found.append((block, value))
    return found


def read_idle():
    pids = hypridle_pids()
    config = hypridle_config(pids[0]) if pids else HYPRIDLE_CONF
    idle = {
        "running": bool(pids),
        "config": str(config),
        "lock": None,
        "display": None,
        "suspend": None,
        "poweroff": None,
    }
    try:
        lines = config.read_text().splitlines()
    except OSError:
        return idle
    for kind in IDLE_RULES:
        found = rule_blocks(lines, kind)
        if found:
            # The earliest listener is the one that decides when it fires.
            idle[kind] = min(value for _, value in found)
    return idle


def spawn_hypridle(argv=None):
    return start_detached(argv or ["hypridle"])


def wait_for_hypridle(present, tries=30):
    for _ in range(tries):
        if bool(hypridle_pids()) == present:
            return True
        time.sleep(0.05)
    return False


def restart_hypridle(pids):
    """hypridle only reads its config at startup, so a change restarts it."""
    service = run(["systemctl", "--user", "is-active", "hypridle.service"], timeout=2)
    if service is not None and service.stdout.strip() == "active":
        run(["systemctl", "--user", "restart", "hypridle.service"], timeout=6)
        wait_for_hypridle(True)
        return bool(hypridle_pids())
    argv = hypridle_cmdline(pids[0]) or ["hypridle"]
    for pid in pids:
        try:
            os.kill(pid, signal.SIGTERM)
        except OSError:
            pass
    wait_for_hypridle(False)
    spawn_hypridle(argv)
    return wait_for_hypridle(True)


def start_hypridle():
    """Make sure the daemon runs: the user service if there is one, else direct."""
    if hypridle_pids():
        return True
    if which("hypridle") is None:
        return False
    unit = run(["systemctl", "--user", "cat", "hypridle.service"], timeout=2)
    if unit is not None and unit.returncode == 0:
        run(["systemctl", "--user", "start", "hypridle.service"], timeout=6)
        if wait_for_hypridle(True, tries=20):
            return True
    spawn_hypridle()
    return wait_for_hypridle(True)


def lock_command():
    for name, argv in LOCKERS:
        if which(name):
            return "pidof " + name + " || " + " ".join(argv)
    return None


def new_listener(kind, value):
    """Text of a listener block for an idle rule that the config lacks."""
    if kind == "lock":
        # Go through logind so the idle lock, the bar's Lock button and
        # lock-before-sleep all end up in the same hypridle lock_cmd.
        body = ["on-timeout = loginctl lock-session"]
    elif kind == "display":
        body = [
            "on-timeout = hyprctl dispatch dpms off",
            "on-resume = hyprctl dispatch dpms on",
        ]
    elif kind == "suspend":
        body = ["on-timeout = systemctl suspend"]
    else:
        body = ["on-timeout = systemctl poweroff"]
    lines = ["", "listener {", "    timeout = " + str(value)]
    lines += ["    " + line for line in body]
    lines.append("}")
    return lines


def general_defaults():
    """Keys the general block needs for hypridle to own locking and waking."""
    keys = []
    locker = lock_command()
    if locker:
        keys.append(("lock_cmd", locker))
        keys.append(("before_sleep_cmd", "loginctl lock-session"))
    if which("hyprctl"):
        keys.append(("after_sleep_cmd", "hyprctl dispatch dpms on"))
    return keys


def ensure_general(lines):
    """Add the missing general keys; never touch ones that are already set."""
    wanted = general_defaults()
    if not wanted:
        return lines
    blocks = find_blocks(lines, "general")
    if not blocks:
        head = ["general {"] + ["    %s = %s" % item for item in wanted] + ["}", ""]
        return head + lines
    block = blocks[0]
    present = set()
    for line in lines[block["start"] : block["end"] + 1]:
        match = re.match(r"^\s*([\w-]+)\s*=", strip_comment(line))
        if match:
            present.add(match.group(1))
    extra = ["    %s = %s" % item for item in wanted if item[0] not in present]
    if not extra:
        return lines
    end = block["end"]
    if block["start"] == end:
        return lines  # one-line block, leave it alone
    return lines[:end] + extra + lines[end:]


def load_config(config):
    """The config's lines; a missing file becomes a fresh one."""
    try:
        return config.read_text().splitlines(), False
    except FileNotFoundError:
        return [], True
    except OSError:
        return None, False


def save_config(config, lines):
    config.parent.mkdir(parents=True, exist_ok=True)
    config.write_text("\n".join(lines) + "\n")


def set_idle(kind, seconds):
    if kind not in IDLE_RULES:
        return fail("Unknown idle rule")
    try:
        seconds = int(seconds)
    except ValueError:
        return fail("Not a number")
    never = seconds <= 0
    value = NEVER if never else max(60, min(NEVER, seconds))

    pids = hypridle_pids()
    config = hypridle_config(pids[0]) if pids else HYPRIDLE_CONF
    lines, created = load_config(config)
    if lines is None:
        return fail("Could not read " + str(config))

    found = rule_blocks(lines, kind)
    changed = created
    if found:
        # Every listener of the rule moves together, keeping the gaps between
        # them (a screensaver one second before the lock stays one second).
        base = min(old for _, old in found)
        for block, old in found:
            line = lines[block["timeout"]]
            new = value + (old - base)
            match = re.match(r"^(\s*timeout\s*=\s*)\d+(.*)$", line)
            lines[block["timeout"]] = (
                match.group(1) + str(new) + match.group(2)
                if match
                else "    timeout = " + str(new)
            )
        changed = True
    elif never:
        pass  # nothing fires for this rule, so it already is "never"
    else:
        if kind == "lock" and lock_command() is None:
            return fail("No screen locker was found")
        lines = lines + new_listener(kind, value)
        changed = True

    if changed:
        lines = ensure_general(lines)
        try:
            save_config(config, lines)
        except OSError as error:
            return fail("Could not write " + str(config) + ": " + str(error))

    warning = ""
    if pids:
        if changed and not restart_hypridle(pids):
            warning = "hypridle did not come back after the change."
    elif not start_hypridle():
        warning = "Saved, but hypridle could not be started, so idle rules will not fire."
    emit({"ok": True, "warning": warning, "hypridle": read_idle()})
    return 0


def ensure():
    """Bring hypridle up with a usable config (called when it is not running)."""
    pids = hypridle_pids()
    config = hypridle_config(pids[0]) if pids else HYPRIDLE_CONF
    lines, created = load_config(config)
    if lines is not None:
        fixed = ensure_general(list(lines))
        if created or fixed != lines:
            try:
                save_config(config, fixed)
                if pids:
                    restart_hypridle(pids)
            except OSError as error:
                return fail("Could not write " + str(config) + ": " + str(error))
    if not hypridle_pids() and not start_hypridle():
        return fail("hypridle is not installed or could not be started")
    emit({"ok": True, "warning": "", "hypridle": read_idle()})
    return 0


def other_idle_daemons():
    """Other programs that also lock or sleep on idle and would fight hypridle."""
    names = []
    for name in ("swayidle", "xss-lock", "xidlehook", "wayidle"):
        out = run(["pgrep", "-x", name], timeout=2)
        if out is not None and out.returncode == 0:
            names.append(name)
    return names


# ------------------------------------------------------------------ actions


def start_detached(argv):
    try:
        subprocess.Popen(
            argv,
            stdin=subprocess.DEVNULL,
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
            start_new_session=True,
        )
        return True
    except OSError:
        return False


def lock_through_hypridle():
    """Lock via logind so hypridle's lock_cmd runs; False if it cannot."""
    pids = hypridle_pids()
    if not pids or which("loginctl") is None:
        return False
    try:
        text = hypridle_config(pids[0]).read_text()
    except OSError:
        return False
    if not re.search(r"^\s*lock_cmd\s*=\s*\S", text, re.M):
        return False
    out = run(["loginctl", "lock-session"], timeout=4)
    return out is not None and out.returncode == 0


def do_action(action):
    if action == "lock":
        if lock_through_hypridle():
            emit({"ok": True})
            return 0
        for name, argv in LOCKERS:
            if which(name):
                if start_detached(argv):
                    emit({"ok": True})
                    return 0
        return fail("No screen locker was found")
    if action == "logout":
        session = os.environ.get("XDG_SESSION_ID", "")
        if session:
            out = run(["loginctl", "terminate-session", session], timeout=4)
            if out is not None and out.returncode == 0:
                emit({"ok": True})
                return 0
        out = run(["hyprctl", "dispatch", "exit"], timeout=4)
        if out is not None and out.returncode == 0:
            emit({"ok": True})
            return 0
        return fail("Could not end the session")
    if action not in ("suspend", "hibernate", "reboot", "poweroff"):
        return fail("Unknown action")

    systemctl = which("systemctl")
    if systemctl is None:
        return fail("systemctl was not found")
    out = run([systemctl, "--no-ask-password", "--no-block", action], timeout=6)
    if out is None:
        return fail("Could not run " + action)
    if out.returncode != 0:
        message = (out.stderr or out.stdout).strip()
        return fail(message or ("Could not " + action))
    emit({"ok": True})
    return 0


# ------------------------------------------------------------------- status


def status_warning(idle):
    if not idle["running"]:
        return "hypridle is not running, so idle rules will not fire."
    others = other_idle_daemons()
    if others:
        return (
            ", ".join(others)
            + " is also running and will lock or sleep on its own; "
            + "stop it so hypridle is the only idle manager."
        )
    return ""


def status():
    idle = read_idle()
    can_suspend = logind_can("CanSuspend")
    hibernate_answer = logind_answer("CanHibernate")
    can_hibernate = None if hibernate_answer is None else hibernate_answer in (
        "yes",
        "challenge",
    )
    can_reboot = logind_can("CanReboot")
    can_poweroff = logind_can("CanPowerOff")
    locker = next((name for name, _ in LOCKERS if which(name)), "")

    uptime = 0.0
    try:
        uptime = float(Path("/proc/uptime").read_text().split()[0])
    except (OSError, ValueError):
        pass

    return {
        "ok": True,
        "host": os.uname().nodename,
        "uptime": uptime,
        "battery": battery(),
        "hypridle": idle,
        "actions": {
            "lock": bool(locker),
            "suspend": can_suspend is not False,
            "hibernate": can_hibernate is True,
            "logout": bool(os.environ.get("XDG_SESSION_ID")) or bool(which("hyprctl")),
            "reboot": can_reboot is not False,
            "poweroff": can_poweroff is not False,
        },
        "hibernateState": hibernate_answer or "unknown",
        "locker": locker,
        "warning": status_warning(idle),
    }


# --------------------------------------------------------------------- main


def main():
    command = sys.argv[1] if len(sys.argv) > 1 else "status"
    try:
        if command == "status":
            emit(status())
            return 0
        if command == "act" and len(sys.argv) == 3:
            return do_action(sys.argv[2])
        if command == "ensure":
            return ensure()
        if command == "idle" and len(sys.argv) == 4:
            return set_idle(sys.argv[2], sys.argv[3])
        return fail("Unknown command")
    except Exception as error:  # noqa: BLE001 - report, never trace on stdout
        return fail(str(error))


if __name__ == "__main__":
    sys.exit(main())
