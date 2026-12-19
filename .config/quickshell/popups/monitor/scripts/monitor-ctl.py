#!/usr/bin/env python3
"""Backend for the Quickshell monitor widget (Hyprland, Lua config).

  monitor-ctl.py info                      JSON: every monitor with its modes, scale and brightness
  monitor-ctl.py mode <name> <WxH@Hz>      change resolution / refresh rate now, then save it
  monitor-ctl.py scale <name> <scale>      change scale now, then save it
  monitor-ctl.py brightness <name> <0-100> change brightness now (DDC/CI), then remember it
  monitor-ctl.py nightlight <0|1> <kelvin> night light on/off at a colour temperature
  monitor-ctl.py nightlight-schedule <0|1> <HH:MM> <HH:MM>  save the daily night light hours
  monitor-ctl.py textscale <1.0-2.0> [--live]  system text size (GTK, XWayland, Qt)
  monitor-ctl.py restore                   re-apply remembered brightness, Night Light and text scaling (run at login)

Mode and scale are applied with `hyprctl eval hl.monitor(...)`, then written
into the existing hl.monitor rule for that output in ~/.config/hypr/*.lua, so
other fields of the rule (bitdepth, vrr, position ...) are left untouched.
If no rule exists for the output, one is appended to hyprland.lua.

Night light supports Hyprland IPC (hyprsunset), D-Bus gamma relays (wl-gammarelay,
wl-gammarelay-rs, hypr-dim), process-managed schedulers (gammastep, wlsunset),
and GNOME Night Light. Each provider has its own state and control adapter.

Brightness is sent over DDC/CI with ddcutil and stored in
$XDG_STATE_HOME/quickshell-monitor/state.json, keyed by make/model/serial so it
survives connector renames and reboots.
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
STATE_DIR = Path(os.environ.get("XDG_STATE_HOME", HOME / ".local" / "state")) / "quickshell-monitor"
STATE_FILE = STATE_DIR / "state.json"
HYPR_DIR = Path(os.environ.get("XDG_CONFIG_HOME", HOME / ".config")) / "hypr"
HYPRCTL = os.environ.get("HYPRCTL", "hyprctl")
DDCUTIL = os.environ.get("DDCUTIL", "ddcutil")

SCALE_MIN, SCALE_MAX = 0.75, 3.0


# --------------------------------------------------------------- helpers
def run(cmd, timeout=15):
    try:
        p = subprocess.run(cmd, capture_output=True, text=True, timeout=timeout)
        return p.returncode, (p.stdout or "") + (p.stderr or "")
    except (OSError, subprocess.TimeoutExpired) as e:
        return 1, str(e)


def fmt_num(v):
    return f"{v:.5f}".rstrip("0").rstrip(".")


def load_state():
    try:
        return json.loads(STATE_FILE.read_text())
    except (OSError, ValueError):
        return {}


def save_state(state):
    STATE_DIR.mkdir(parents=True, exist_ok=True)
    tmp = STATE_FILE.with_suffix(".tmp")
    tmp.write_text(json.dumps(state, indent=1))
    os.replace(tmp, STATE_FILE)


def hypr_monitors():
    code, out = run([HYPRCTL, "-j", "monitors"])
    if code != 0:
        raise RuntimeError("hyprctl failed: " + out.strip())
    return json.loads(out)


def find_monitor(name):
    for m in hypr_monitors():
        if m["name"] == name:
            return m
    raise RuntimeError(f"monitor {name} not found")


def monitor_key(m):
    key = "|".join(str(m.get(k) or "") for k in ("make", "model", "serial"))
    return key if key.strip("|") else m["name"]


def split_mode(s):
    """'3440x1440@100.00Hz' -> (3440, 1440, 100.0)"""
    r = re.match(r"^(\d+)x(\d+)(?:@([\d.]+))?", s)
    if not r:
        return None
    return int(r.group(1)), int(r.group(2)), float(r.group(3) or 0)


# ------------------------------------------------------- modes and scales
def rates_for(m):
    """Refresh rates offered at the current resolution."""
    out, seen = [], set()
    cur = float(m.get("refreshRate", 0))
    for s in m.get("availableModes", []):
        p = split_mode(s)
        if not p or (p[0], p[1]) != (m["width"], m["height"]):
            continue
        hz = p[2]
        if round(hz, 2) in seen:
            continue
        seen.add(round(hz, 2))
        label = f"{hz:.0f}" if abs(hz - round(hz)) < 0.005 else f"{hz:.2f}".rstrip("0")
        out.append({"label": label, "mode": f"{p[0]}x{p[1]}@{hz:.2f}", "hz": hz})
    out.sort(key=lambda r: r["hz"])  # low to high
    closest = min(out, key=lambda r: abs(r["hz"] - cur), default=None)
    for r in out:
        r["current"] = r is closest and abs(r["hz"] - cur) < 0.6
    return out


def valid_scales(m):
    """Scales that give whole logical pixels at the current resolution."""
    w, h = m["width"], m["height"]
    found = []
    n = int(round(SCALE_MIN * 20))
    while n <= int(round(SCALE_MAX * 20)):
        s = n / 20
        if abs(w / s - round(w / s)) < 1e-3 and abs(h / s - round(h / s)) < 1e-3:
            found.append(s)
        n += 1
    cur = round(float(m.get("scale", 1)), 4)
    if all(abs(cur - s) > 1e-3 for s in found):
        found.append(cur)
    return sorted(found)


# ------------------------------------------------------------- Lua config
def scan_lua_calls(text, name="hl.monitor"):
    """Return (start, end) of every `hl.monitor(...)` call outside comments and strings."""
    spans = []
    i, n = 0, len(text)

    def skip_junk(i):
        # returns new index if a comment or string starts at i, else None
        if text.startswith("--", i):
            r = re.match(r"--\[(=*)\[", text[i:])
            if r:
                end = text.find("]" + r.group(1) + "]", i + len(r.group(0)))
                return n if end < 0 else end + len(r.group(1)) + 2
            end = text.find("\n", i)
            return n if end < 0 else end
        if text[i] in "\"'":
            q, j = text[i], i + 1
            while j < n and text[j] != q:
                j += 2 if text[j] == "\\" else 1
            return j + 1
        r = re.match(r"\[(=*)\[", text[i:])
        if r:
            end = text.find("]" + r.group(1) + "]", i + len(r.group(0)))
            return n if end < 0 else end + len(r.group(1)) + 2
        return None

    while i < n:
        skipped = skip_junk(i)
        if skipped is not None:
            i = skipped
            continue
        if text.startswith(name, i) and (i == 0 or not (text[i - 1].isalnum() or text[i - 1] in "_.")):
            r = re.match(re.escape(name) + r"\s*\(", text[i:])
            if r:
                start, depth, j = i, 1, i + len(r.group(0))
                while j < n and depth:
                    skipped = skip_junk(j)
                    if skipped is not None:
                        j = skipped
                        continue
                    if text[j] == "(":
                        depth += 1
                    elif text[j] == ")":
                        depth -= 1
                    j += 1
                if depth == 0:
                    spans.append((start, j))
                i = j
                continue
        i += 1
    return spans


def rule_matches(body, m):
    r = re.search(r"""\boutput\s*=\s*(["'])(.*?)\1""", body)
    if not r or re.search(r"\bdisabled\s*=\s*true", body):
        return False
    val = r.group(2)
    if val == m["name"]:
        return True
    if val.startswith("desc:"):
        want, have = val[5:].strip(), (m.get("description") or "").strip()
        return bool(want) and (have == want or have.startswith(want))
    return False


def edit_rule(body, mode, scale):
    if mode is not None:
        new = f'mode = "{mode}"'
        pat = r"""\bmode\s*=\s*(?:"[^"]*"|'[^']*')"""
        if re.search(pat, body):
            body = re.sub(pat, lambda _: new, body, count=1)
        else:
            body = re.sub(r"""(\boutput\s*=\s*(["']).*?\2)""", lambda r: r.group(1) + ", " + new, body, count=1)
    if scale is not None:
        new = f"scale = {fmt_num(scale)}"
        pat = r"""\bscale\s*=\s*(?:"[^"]*"|'[^']*'|[^,}\s)]+)"""
        if re.search(pat, body):
            body = re.sub(pat, lambda _: new, body, count=1)
        else:
            body = re.sub(r"""(\boutput\s*=\s*(["']).*?\2)""", lambda r: r.group(1) + ", " + new, body, count=1)
    return body


def persist(m, mode, scale):
    """Write the change into the user's Lua config. Returns the file touched."""
    files = sorted(HYPR_DIR.rglob("*.lua")) if HYPR_DIR.is_dir() else []
    main = HYPR_DIR / "hyprland.lua"
    files.sort(key=lambda p: p != main)  # hyprland.lua first
    for path in files:
        try:
            text = path.read_text()
        except OSError:
            continue
        for start, end in scan_lua_calls(text):
            call = text[start:end]
            if rule_matches(call, m):
                new = edit_rule(call, mode, scale)
                if new != call:
                    write_config(path, text[:start] + new + text[end:])
                return str(path)
    if not main.exists():
        raise RuntimeError(f"{main} not found, so the change was applied but not saved")
    mode = mode or f'{m["width"]}x{m["height"]}@{float(m["refreshRate"]):.2f}'
    scale = scale if scale is not None else float(m["scale"])
    block = (
        "\n-- Added by the Quickshell monitor widget\n"
        f'hl.monitor({{ output = "{m["name"]}", mode = "{mode}", '
        f'position = "{m["x"]}x{m["y"]}", scale = {fmt_num(scale)} }})\n'
    )
    text = main.read_text()
    write_config(main, text + ("" if text.endswith("\n") else "\n") + block)
    return str(main)


def write_config(path, content):
    backup = path.with_name(path.name + ".quickshell.bak")
    if not backup.exists():
        shutil.copy2(path, backup)
    tmp = path.with_name(path.name + ".quickshell.tmp")
    tmp.write_text(content)
    shutil.copymode(path, tmp)
    os.replace(tmp, path)


def apply_now(m, mode, scale):
    mode = mode or f'{m["width"]}x{m["height"]}@{float(m["refreshRate"]):.2f}'
    scale = scale if scale is not None else float(m["scale"])
    pos = f'{m["x"]}x{m["y"]}'
    lua = f'hl.monitor({{ output = "{m["name"]}", mode = "{mode}", position = "{pos}", scale = {fmt_num(scale)} }})'
    code, out = run([HYPRCTL, "eval", lua])
    if code == 0 and "error" not in out.lower():
        return mode, scale
    code, out = run([HYPRCTL, "keyword", "monitor", f'{m["name"]},{mode},{pos},{fmt_num(scale)}'])
    if code != 0 or "error" in out.lower() or "invalid" in out.lower():
        raise RuntimeError("Hyprland rejected the change: " + out.strip())
    return mode, scale


def change(name, mode, scale):
    m = find_monitor(name)
    if scale is not None and not (SCALE_MIN <= scale <= SCALE_MAX):
        raise RuntimeError("scale out of range")
    apply_now(m, mode, scale)
    where, warning = None, None
    try:
        where = persist(m, mode, scale)  # None means "leave that field alone"
    except RuntimeError as e:
        warning = str(e)
    return {"ok": True, "saved": where, "warning": warning}


# -------------------------------------------------------------- brightness
def ddc_available():
    return shutil.which(DDCUTIL) is not None


def detect_displays():
    code, out = run([DDCUTIL, "detect"], timeout=60)
    displays = []
    for block in re.split(r"\n(?=Display \d+|Invalid display|Phantom display)", out):
        if not block.startswith("Display"):
            continue
        bus = re.search(r"/dev/i2c-(\d+)", block)
        if not bus:
            continue
        conn = re.search(r"DRM[_ ]connector:\s+card\d+-(\S+)", block)
        model = re.search(r"^\s*Model:\s*(.+)$", block, re.M)
        serial = re.search(r"^\s*Serial number:\s*(.*)$", block, re.M)
        displays.append({
            "bus": int(bus.group(1)),
            "connector": conn.group(1) if conn else "",
            "model": model.group(1).strip() if model else "",
            "serial": serial.group(1).strip() if serial else "",
        })
    return displays


def ensure_displays(state, force=False):
    if not ddc_available():
        return []
    stale = time.time() - state.get("detected", 0) > 60
    if force or (not state.get("displays") and stale):
        state["displays"] = detect_displays()
        state["detected"] = time.time()
        save_state(state)
    return state.get("displays", [])


def bus_for(m, state):
    displays = ensure_displays(state)
    for d in displays:
        if d["connector"] and d["connector"] == m["name"]:
            return d["bus"]
    for d in displays:
        if d["serial"] and d["serial"] == (m.get("serial") or "") or \
           (d["model"] and d["model"] == (m.get("model") or "") and not d["connector"]):
            return d["bus"]
    if len(displays) == 1 and len(hypr_monitors()) == 1:
        return displays[0]["bus"]
    return None


def ddc_get(bus):
    code, out = run([DDCUTIL, "--bus", str(bus), "getvcp", "10", "--brief"], timeout=20)
    r = re.search(r"VCP 10 C (\d+) (\d+)", out)
    if code != 0 or not r:
        raise RuntimeError("could not read brightness: " + out.strip()[:120])
    return int(r.group(1)), int(r.group(2))


def ddc_set(bus, value):
    code, out = run([DDCUTIL, "--bus", str(bus), "--noverify", "setvcp", "10", str(value)], timeout=20)
    if code != 0:
        raise RuntimeError("could not set brightness: " + out.strip()[:120])


def set_brightness(m, pct, state, retries=1):
    key = monitor_key(m)
    for attempt in range(retries + 1):
        bus = bus_for(m, state)
        if bus is None:
            raise RuntimeError("no DDC/CI display found for " + m["name"])
        top = state.get("max", {}).get(key)
        try:
            if not top:
                _, top = ddc_get(bus)
                state.setdefault("max", {})[key] = top
            ddc_set(bus, round(pct * top / 100))
            state.setdefault("brightness", {})[key] = pct
            save_state(state)
            return
        except RuntimeError:
            if attempt == retries:
                raise
            ensure_displays(state, force=True)  # bus numbers can change


def cmd_brightness(name, pct):
    pct = max(0, min(100, int(round(float(pct)))))
    state = load_state()
    m = find_monitor(name)
    set_brightness(m, pct, state)
    return {"ok": True}


def restore_nightlight(state):
    """Restore the last widget-selected Night Light state when it is safe.

    GNOME stores its setting in dconf itself. For the other providers, only
    touch the exact backend last selected by this widget; never take over a
    different active provider or a system-owned gammastep/wlsunset service.
    """
    saved = state.get("nightlight", {})
    backend = saved.get("backend")
    if backend not in NL_BACKENDS or "enabled" not in saved:
        return {"restored": False, "reason": "no saved Night Light state"}

    # GNOME Night Light is already persisted in dconf by gsettings. Replaying
    # it here would unnecessarily override GNOME's own schedule and policy.
    if backend == "gnome-night-light":
        if backend_installed(backend):
            return {"restored": True, "backend": backend, "method": "system settings"}
        return {"restored": False, "backend": backend,
                "reason": "GNOME Night Light is not available in this session"}

    selected = nl_backend(state)
    if selected.startswith("multiple:"):
        return {"restored": False, "backend": backend,
                "reason": "multiple Night Light providers are active"}
    if selected != backend:
        return {"restored": False, "backend": backend,
                "reason": "a different Night Light provider is active"}
    if not backend_installed(backend):
        return {"restored": False, "backend": backend,
                "reason": "saved Night Light provider is unavailable"}

    enabled = bool(saved.get("enabled", False))
    temp = max(NL_MIN, min(NL_MAX, int(saved.get("temp", NL_DEFAULT))))

    if backend in ("gammastep", "wlsunset"):
        pids = process_pids(backend)
        if pids:
            if len(pids) > 1:
                return {"restored": False, "backend": backend,
                        "reason": "multiple provider processes are active"}
            unit = systemd_unit_for_pid(pids[0], backend)
            if unit and unit.startswith("system:"):
                return {"restored": False, "backend": backend,
                        "reason": "provider is managed by a system service"}
        set_process_backend(state, backend, enabled, temp)
    else:
        # An Off setting does not need to launch a daemon after reboot. If the
        # daemon was auto-started by the session, however, put it back to Off.
        if not enabled:
            if backend == "hyprsunset" and not proc_running(backend):
                return {"restored": True, "backend": backend, "enabled": False,
                        "temp": temp, "method": "already off"}
            if backend in DBUS_GAMMA and gamma_temperature(backend) is None:
                return {"restored": True, "backend": backend, "enabled": False,
                        "temp": temp, "method": "already off"}
        nl_apply(state, backend, enabled, temp)
        state["nightlight"] = {"backend": backend, "enabled": enabled, "temp": temp}
        save_state(state)

    return {"restored": True, "backend": backend, "enabled": enabled, "temp": temp}


def cmd_restore():
    # Quickshell runs this once when the session starts. Restore saved settings
    # before the first info refresh so the controls show the applied values.
    restore_textscale()
    state = load_state()
    warnings = []
    try:
        nightlight_result = restore_nightlight(state)
    except (RuntimeError, ValueError, OSError) as exc:
        # A provider may not be ready yet. Do not let that prevent the
        # independent monitor-brightness restore from running.
        nightlight_result = {"restored": False, "error": str(exc)}
        warnings.append("Night Light could not be restored: " + str(exc))

    if not ddc_available():
        warnings.append("ddcutil is not installed; saved monitor brightness cannot be reapplied")
        return {"ok": True, "nightlight": nightlight_result,
                "brightnessRestored": False, "warning": "; ".join(warnings)}

    ensure_displays(state, force=True)
    brightness_failures = []
    for m in hypr_monitors():
        key = monitor_key(m)
        saved = state.get("brightness", {}).get(key)
        restored = False
        for attempt in range(6):  # allow slow monitors time to wake after login
            try:
                if saved is not None:
                    set_brightness(m, saved, state, retries=0)
                else:
                    bus = bus_for(m, state)
                    if bus is not None:
                        cur, top = ddc_get(bus)
                        state.setdefault("max", {})[key] = top
                        state.setdefault("brightness", {})[key] = round(cur * 100 / top)
                        save_state(state)
                restored = True
                break
            except RuntimeError as exc:
                if attempt == 5:
                    brightness_failures.append(f"{m.get('name', 'monitor')}: {exc}")
                else:
                    time.sleep(2)
                    ensure_displays(state, force=True)
        if not restored and saved is None:
            # No saved value and no readable DDC bus is not a failed replay;
            # it simply means this monitor does not expose DDC/CI brightness.
            continue

    if brightness_failures:
        warnings.append("some monitor brightness values could not be restored: "
                        + "; ".join(brightness_failures))
    return {"ok": True, "nightlight": nightlight_result,
            "brightnessRestored": not brightness_failures,
            "warning": "; ".join(warnings)}


# ------------------------------------------------------------- night light
# Each provider has its own control/readback adapter. Wayland has no standard
# API for reading an arbitrary gamma ramp: D-Bus/Hyprland providers expose live
# state, while Gammastep/Wlsunset are controlled through their service or
# process lifecycle and report scheduler state rather than the instantaneous
# warm/cool phase.
NL_BACKENDS = [
    "hyprsunset",
    "wl-gammarelay-rs",
    "wl-gammarelay",
    "hypr-dim",
    "gammastep",
    "wlsunset",
    "gnome-night-light",
]
NL_PROCESS = {
    # Linux TASK_COMM is limited to 15 bytes; this binary is truncated by one.
    "wl-gammarelay-rs": "wl-gammarelay-r",
    "wl-gammarelay": "wl-gammarelay",
}
NL_MIN, NL_MAX, NL_DEFAULT, NL_NEUTRAL = 2000, 6500, 4500, 6500
# These providers publish the actual applied colour temperature over D-Bus.
# wl-gammarelay and its Rust rewrite share the same service/interface.
DBUS_GAMMA = {
    "wl-gammarelay-rs": ("rs.wl-gammarelay", "/", "rs.wl.gammarelay"),
    "wl-gammarelay": ("rs.wl-gammarelay", "/", "rs.wl.gammarelay"),
    "hypr-dim": ("dev.hyprdim", "/", "dev.hyprdim"),
}
GNOME_SCHEMA = "org.gnome.settings-daemon.plugins.color"


def process_pids(name):
    comm = NL_PROCESS.get(name, name)
    code, output = run(["pgrep", "-x", comm], timeout=3)
    if code != 0:
        return []
    return [
        int(line) for line in output.splitlines()
        if line.strip().isdigit() and pid_matches_backend(int(line), name)
    ]


def proc_running(name):
    if name in DBUS_GAMMA:
        return gamma_temperature(name) is not None
    if name == "gnome-night-light":
        return bool(process_pids("gsd-color")) and gnome_nightlight_info() is not None
    return bool(process_pids(name))


def pid_matches_backend(pid, backend):
    try:
        proc_dir = Path(f"/proc/{int(pid)}")
        comm = (proc_dir / "comm").read_text().strip()
        stat = (proc_dir / "stat").read_text()
        # A terminated child may remain briefly as a zombie; it is not a
        # running daemon and must not be signalled or reported as active.
        state = stat[stat.rfind(")") + 2:].split()[0]
    except (OSError, ValueError, IndexError):
        return False
    return comm == NL_PROCESS.get(backend, backend) and state != "Z"


def managed_nightlight(state, backend):
    saved = state.get("nightlight", {})
    pid = saved.get("managedPid")
    if saved.get("backend") == backend and pid and pid_matches_backend(pid, backend):
        return saved
    return None


def spawn(cmd):
    proc = subprocess.Popen(
        cmd, stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL,
        stderr=subprocess.DEVNULL, start_new_session=True,
    )
    return proc.pid


def process_commandline(pid):
    try:
        raw = Path(f"/proc/{int(pid)}/cmdline").read_bytes()
    except (OSError, ValueError):
        return []
    return [os.fsdecode(part) for part in raw.split(b"\0") if part]


def systemd_user_unit_exists(unit):
    if not shutil.which("systemctl") or not unit or "/" in unit:
        return False
    code, output = run(
        ["systemctl", "--user", "show", unit, "--property=LoadState", "--value"],
        timeout=3,
    )
    return code == 0 and output.strip() not in ("", "not-found", "error")


def systemd_user_unit_active(unit):
    if not unit:
        return False
    return run(["systemctl", "--user", "is-active", "--quiet", unit], timeout=3)[0] == 0


def systemd_unit_for_pid(pid, backend):
    # Prefer the exact service that owns the process. This makes stopping the
    # service intentional and prevents Restart= policies from respawning it.
    try:
        cgroups = Path(f"/proc/{int(pid)}/cgroup").read_text().splitlines()
    except (OSError, ValueError):
        cgroups = []
    for line in cgroups:
        path = line.rsplit(":", 1)[-1]
        units = re.findall(r"(?:^|/)([^/]+\.service)(?:/|$)", path)
        if units:
            unit = units[-1]
            # User services live below user@UID.service; system services live
            # below system.slice and cannot be safely stopped by this user UI.
            if "/system.slice/" in path:
                return "system:" + unit
            return unit

    standard = f"{backend}.service"
    if systemd_user_unit_exists(standard) and systemd_user_unit_active(standard):
        return standard
    return None


def saved_service_unit(state, backend):
    saved = state.get("nightlight", {})
    unit = saved.get("serviceUnit") if saved.get("backend") == backend else None
    if unit and not unit.startswith("system:") and systemd_user_unit_exists(unit):
        return unit
    standard = f"{backend}.service"
    return standard if systemd_user_unit_exists(standard) else None


def command_temperature(backend, command, state):
    saved = state.get("nightlight", {})
    if saved.get("backend") == backend and saved.get("temp") is not None:
        fallback = int(saved["temp"])
    else:
        fallback = NL_DEFAULT

    if backend == "wlsunset":
        for i, arg in enumerate(command[:-1]):
            if arg in ("-t", "--temperature"):
                match = re.search(r"\d+", command[i + 1])
                if match:
                    return max(NL_MIN, min(NL_MAX, int(match.group(0))))
        return fallback

    if backend == "gammastep":
        for i, arg in enumerate(command[:-1]):
            if arg in ("-t", "--temp", "--temperature"):
                parts = command[i + 1].split(":")
                if len(parts) == 2 and parts[1].isdigit():
                    return max(NL_MIN, min(NL_MAX, int(parts[1])))
        for arg in command:
            if arg.startswith("--temperature="):
                parts = arg.split("=", 1)[1].split(":")
                if len(parts) == 2 and parts[1].isdigit():
                    return max(NL_MIN, min(NL_MAX, int(parts[1])))
    return fallback


def command_with_temperature(backend, command, temp):
    """Preserve a daemon's arguments/config and change only its night temp."""
    command = list(command)
    if not command:
        command = [backend]

    if backend == "wlsunset":
        for i, arg in enumerate(command[:-1]):
            if arg in ("-t", "--temperature"):
                command[i + 1] = str(int(temp))
                return command
        command.extend(["-t", str(int(temp))])
        return command

    if backend == "gammastep":
        for i, arg in enumerate(command[:-1]):
            if arg in ("-t", "--temp", "--temperature"):
                parts = command[i + 1].split(":")
                day = parts[0] if len(parts) == 2 and parts[0].isdigit() else str(NL_NEUTRAL)
                command[i + 1] = f"{day}:{int(temp)}"
                return command
        for i, arg in enumerate(command):
            if arg.startswith("--temperature="):
                parts = arg.split("=", 1)[1].split(":")
                day = parts[0] if len(parts) == 2 and parts[0].isdigit() else str(NL_NEUTRAL)
                command[i] = f"--temperature={day}:{int(temp)}"
                return command
        command.extend(["-t", f"{NL_NEUTRAL}:{int(temp)}"])
    return command


def default_backend_command(backend, temp):
    if backend == "gammastep":
        # The user's location provider and adjustment method remain in their
        # normal config; only the day/night temperatures are supplied here.
        return ["gammastep", "-t", f"{NL_NEUTRAL}:{int(temp)}"]
    if backend == "wlsunset":
        return [
            "wlsunset", "-t", str(int(temp)), "-T", str(NL_NEUTRAL),
            "-S", "06:00", "-s", "18:00",
        ]
    raise RuntimeError(f"no default launch command for {backend}")


def stop_backend_process(pid, backend, unit=None):
    if unit and unit.startswith("system:"):
        raise RuntimeError(
            f"{backend} is managed by the system service {unit.partition(':')[2]}; "
            "this user-level widget will not try to stop a system service"
        )
    if unit:
        code, output = run(["systemctl", "--user", "stop", unit], timeout=15)
        if code != 0:
            raise RuntimeError(f"could not stop {unit}: {output.strip()}")
    else:
        if not pid_matches_backend(pid, backend):
            raise RuntimeError(f"refusing to stop an unmanaged {backend} process")
        try:
            os.kill(int(pid), signal.SIGTERM)
        except OSError as exc:
            raise RuntimeError(f"could not stop {backend}: {exc}") from exc

    if not wait_for(lambda: not proc_running(backend), seconds=5):
        raise RuntimeError(f"{backend} did not stop")


def set_process_backend(state, backend, enabled, temp):
    pids = process_pids(backend)
    if len(pids) > 1:
        raise RuntimeError(
            f"multiple {backend} processes are running; stop the duplicate instances first"
        )

    saved = state.get("nightlight", {})
    if pids:
        pid = pids[0]
        command = process_commandline(pid)
        unit = systemd_unit_for_pid(pid, backend)
        owned = saved.get("backend") == backend and saved.get("managedPid") == pid
        if not enabled:
            # Keep either the owning systemd unit or the exact argv so On can
            # restore the same service/configuration instead of inventing one.
            stop_backend_process(pid, backend, unit)
            state["nightlight"] = {
                "backend": backend, "enabled": False, "temp": temp,
                "resumeCmd": command,
                **({"serviceUnit": unit} if unit else {}),
            }
            save_state(state)
            return

        if temp != command_temperature(backend, command, state) and not unit:
            # Restart only this single process, preserving its original args.
            stop_backend_process(pid, backend)
            command = command_with_temperature(backend, command, temp)
            new_pid = spawn(command)
            if not wait_for(lambda: pid_matches_backend(new_pid, backend)):
                raise RuntimeError(f"{backend} did not restart with the requested temperature")
            pid = new_pid
            command = process_commandline(pid) or command
            owned = True

        state["nightlight"] = {
            "backend": backend, "enabled": True, "temp": temp,
            "resumeCmd": command,
            "managedPid": pid if owned else None,
            **({"serviceUnit": unit} if unit else {}),
        }
        save_state(state)
        return

    if not enabled:
        state["nightlight"] = {
            "backend": backend, "enabled": False, "temp": temp,
            **({"serviceUnit": saved_service_unit(state, backend)} if saved_service_unit(state, backend) else {}),
            **({"resumeCmd": saved.get("resumeCmd")} if saved.get("backend") == backend and saved.get("resumeCmd") else {}),
        }
        save_state(state)
        return

    unit = saved_service_unit(state, backend)
    if unit:
        code, output = run(["systemctl", "--user", "start", unit], timeout=15)
        if code != 0:
            raise RuntimeError(f"could not start {unit}: {output.strip()}")
    else:
        command = saved.get("resumeCmd") if saved.get("backend") == backend else None
        command = command_with_temperature(backend, command or default_backend_command(backend, temp), temp)
        launch_pid = spawn(command)
        if not wait_for(lambda: pid_matches_backend(launch_pid, backend)):
            raise RuntimeError(f"{backend} did not start; check its Wayland/configuration settings")
        pid = launch_pid
        command = process_commandline(pid) or command
        state["nightlight"] = {
            "backend": backend, "enabled": True, "temp": temp,
            "resumeCmd": command, "managedPid": pid,
        }
        save_state(state)
        return

    if not wait_for(lambda: bool(process_pids(backend)), seconds=5):
        raise RuntimeError(f"{unit} started but {backend} did not appear")
    pids = process_pids(backend)
    if len(pids) != 1:
        raise RuntimeError(f"{unit} did not start exactly one {backend} process")
    pid = pids[0]
    command = process_commandline(pid)
    state["nightlight"] = {
        "backend": backend, "enabled": True, "temp": temp,
        "resumeCmd": command, "serviceUnit": unit,
    }
    save_state(state)


def gamma_temperature(backend):
    """Read a D-Bus gamma provider's currently applied temperature."""
    endpoint = DBUS_GAMMA.get(backend)
    if not endpoint or not shutil.which("busctl"):
        return None
    code, output = run(
        ["busctl", "--user", "get-property", *endpoint, "Temperature"],
        timeout=3,
    )
    match = re.search(r"\bq\s+(\d+)\b", output)
    return int(match.group(1)) if code == 0 and match else None


def relay_temperature():
    # Kept as a small compatibility wrapper for existing callers/tests.
    return gamma_temperature("wl-gammarelay-rs")


def gnome_nightlight_info():
    if not shutil.which("gsettings"):
        return None
    code, enabled_out = run(["gsettings", "get", GNOME_SCHEMA, "night-light-enabled"], timeout=3)
    temp_code, temp_out = run(["gsettings", "get", GNOME_SCHEMA, "night-light-temperature"], timeout=3)
    if code != 0 or temp_code != 0:
        return None
    enabled_match = re.search(r"\b(true|false)\b", enabled_out, re.IGNORECASE)
    temp_match = re.search(r"\b(\d{4,5})\b", temp_out)
    if not enabled_match or not temp_match:
        return None
    temp = max(NL_MIN, min(NL_MAX, int(temp_match.group(1))))
    return {"enabled": enabled_match.group(1).lower() == "true", "temp": temp}


def backend_installed(backend):
    if backend == "gnome-night-light":
        return bool(process_pids("gsd-color")) and gnome_nightlight_info() is not None
    if backend in DBUS_GAMMA:
        return shutil.which("busctl") is not None and (
            gamma_temperature(backend) is not None or shutil.which(backend) is not None
        )
    return shutil.which(backend) is not None


def nl_backend(state=None):
    forced = os.environ.get("QS_NIGHTLIGHT", "").strip()
    if forced:
        # An explicit choice must never silently fall through to a different
        # installed provider. A typo or missing package should fail closed.
        return forced if forced in NL_BACKENDS and backend_installed(forced) else ""

    # Never choose arbitrarily when two colour-temperature daemons are active:
    # they can overwrite each other's gamma state. Let the user select one with
    # QS_NIGHTLIGHT rather than disabling or modifying an unrelated service.
    active = []
    seen_endpoints = set()
    for backend in NL_BACKENDS:
        if not (backend_installed(backend) and proc_running(backend)):
            continue
        # wl-gammarelay and wl-gammarelay-rs intentionally share one D-Bus
        # service. Count that service once even when both executables exist.
        identity = DBUS_GAMMA.get(backend, backend)
        if identity in seen_endpoints:
            continue
        seen_endpoints.add(identity)
        active.append(backend)
    if len(active) == 1:
        return active[0]
    if len(active) > 1:
        return "multiple:" + ",".join(active)

    # After the popup stops a daemon, prefer the provider it just controlled
    # instead of silently switching to another merely-installed package. A
    # different provider that is actually running still wins above.
    saved_backend = (state or {}).get("nightlight", {}).get("backend")
    if saved_backend in NL_BACKENDS and backend_installed(saved_backend):
        return saved_backend

    for backend in NL_BACKENDS:
        if backend_installed(backend):
            return backend
    return ""


def wait_for(check, seconds=3.0):
    end = time.time() + seconds
    while time.time() < end:
        if check():
            return True
        time.sleep(0.15)
    return check()


def hyprsunset_identity_get_supported():
    """The read-only `identity get` IPC is available in hyprsunset 0.4.0+."""
    code, output = run(["hyprsunset", "--version"], timeout=3)
    if code != 0:
        return False
    match = re.search(r"v?(\d+)\.(\d+)\.(\d+)", output)
    return bool(match and tuple(map(int, match.groups())) >= (0, 4, 0))


def hyprsunset_live_state():
    # No-argument temperature is a read-only query.
    temp_code, temp_output = run([HYPRCTL, "hyprsunset", "temperature"], timeout=3)
    temp_match = re.search(r"\b(\d{4,5})\b", temp_output)
    if temp_code != 0 or not temp_match or not hyprsunset_identity_get_supported():
        return None
    identity_code, identity_output = run(
        [HYPRCTL, "hyprsunset", "identity", "get"], timeout=3
    )
    identity = identity_output.strip().lower()
    if identity_code != 0 or identity not in ("true", "false"):
        return None
    temp = max(NL_MIN, min(NL_MAX, int(temp_match.group(1))))
    return {"enabled": identity == "false", "temp": temp}


def nl_live_state(backend, state):
    if backend == "hyprsunset":
        live = hyprsunset_live_state()
        if live is not None and not live["enabled"]:
            saved = state.get("nightlight", {})
            if saved.get("backend") == backend:
                live["temp"] = int(saved.get("temp", NL_DEFAULT))
        return live

    if backend in DBUS_GAMMA:
        temp = gamma_temperature(backend)
        if temp is None:
            return None
        enabled = temp < NL_NEUTRAL
        if not enabled:
            saved = state.get("nightlight", {})
            saved_backend = saved.get("backend")
            if saved_backend in DBUS_GAMMA and DBUS_GAMMA[saved_backend] == DBUS_GAMMA[backend]:
                temp = int(saved.get("temp", NL_DEFAULT))
            else:
                temp = NL_DEFAULT
        temp = max(NL_MIN, min(NL_MAX, temp))
        return {"enabled": enabled, "temp": temp}

    if backend == "gnome-night-light":
        return gnome_nightlight_info()

    # Gammastep and wlsunset do not expose a portable state-query API. For
    # these daemon-style providers, the authoritative observable state is
    # whether the service/process is running. The widget can stop/start it,
    # preserving its systemd unit or original command line.
    pids = process_pids(backend)
    if len(pids) > 1:
        return {"known": False}
    if pids:
        pid = pids[0]
        command = process_commandline(pid)
        temp = command_temperature(backend, command, state)
        return {
            "enabled": True,
            "temp": temp,
            "pid": pid,
            "serviceUnit": systemd_unit_for_pid(pid, backend),
        }
    return {"enabled": False, "temp": int(state.get("nightlight", {}).get("temp", NL_DEFAULT))}


def nl_apply(state, backend, enabled, temp):
    temp = max(NL_MIN, min(NL_MAX, int(temp)))

    if backend == "hyprsunset":
        if not proc_running("hyprsunset"):
            spawn(["hyprsunset"])
        args = ["temperature", str(temp)] if enabled else ["identity"]
        if not wait_for(lambda: run([HYPRCTL, "hyprsunset"] + args)[0] == 0):
            raise RuntimeError("hyprsunset did not answer over Hyprland IPC")
        return

    if backend in DBUS_GAMMA:
        endpoint = DBUS_GAMMA[backend]
        if gamma_temperature(backend) is None:
            if not shutil.which(backend):
                raise RuntimeError(f"{backend} is not running and its executable is not installed")
            spawn([backend])
        value = temp if enabled else NL_NEUTRAL
        cmd = ["busctl", "--user", "set-property", *endpoint, "Temperature", "q", str(value)]
        if not wait_for(lambda: run(cmd)[0] == 0):
            raise RuntimeError(f"{backend} did not answer on the user D-Bus")
        return

    if backend == "gnome-night-light":
        if enabled:
            code, output = run(["gsettings", "set", GNOME_SCHEMA, "night-light-temperature", str(temp)])
            if code != 0:
                raise RuntimeError("could not set GNOME Night Light temperature: " + output.strip())
        code, output = run([
            "gsettings", "set", GNOME_SCHEMA, "night-light-enabled", "true" if enabled else "false"
        ])
        if code != 0:
            raise RuntimeError("could not change GNOME Night Light state: " + output.strip())
        return

    if backend in ("gammastep", "wlsunset"):
        set_process_backend(state, backend, enabled, temp)
        return

    raise RuntimeError("no supported Night Light backend found")


def cmd_nightlight(enabled, temp):
    state = load_state()
    backend = nl_backend(state)
    if backend.startswith("multiple:"):
        names = backend.partition(":")[2]
        raise RuntimeError(
            "multiple Night Light providers are active (" + names + "); "
            "select the one to control with QS_NIGHTLIGHT"
        )
    if not backend:
        raise RuntimeError(
            "no supported Night Light backend found (hyprsunset, wl-gammarelay, "
            "wl-gammarelay-rs, hypr-dim, gammastep, wlsunset or GNOME Night Light)"
        )
    enabled = str(enabled).lower() in ("1", "true", "on")
    temp = max(NL_MIN, min(NL_MAX, int(float(temp))))
    nl_apply(state, backend, enabled, temp)

    if backend not in ("gammastep", "wlsunset"):
        state["nightlight"] = {"backend": backend, "enabled": enabled, "temp": temp}
        save_state(state)
    return {"ok": True}


def nl_info(state):
    saved = state.get("nightlight", {})
    backend = nl_backend(state)
    conflict = backend.startswith("multiple:")
    available = bool(backend)
    running = bool(backend) and not conflict and proc_running(backend)
    temp = int(saved.get("temp", NL_DEFAULT))

    if conflict:
        providers = backend.partition(":")[2]
        return {
            "available": True, "backend": providers, "enabled": False,
            "stateKnown": False, "canToggle": False, "canSetTemp": False,
            "temp": temp, "min": NL_MIN, "max": NL_MAX,
            "running": True, "scheduled": False, "conflict": True,
            "statusText": "Conflict",
        }

    if not available:
        return {
            "available": False, "backend": "", "enabled": False,
            "stateKnown": False, "canToggle": False, "canSetTemp": False,
            "temp": temp, "min": NL_MIN, "max": NL_MAX,
        }

    # An installed-but-stopped provider is a known Off state and can be
    # started by the widget. GNOME is different: its setting remains queryable
    # even when the Night Light filter is currently disabled.
    if backend != "gnome-night-light" and not running:
        live = {"enabled": False, "temp": temp}
    else:
        live = nl_live_state(backend, state)

    state_known = live is not None and live.get("known", True)
    if state_known:
        enabled = bool(live.get("enabled", False))
        temp = max(NL_MIN, min(NL_MAX, int(live.get("temp", temp))))
    else:
        # Do not present an arbitrary persisted default as a real Off state.
        enabled = False

    if backend in ("gammastep", "wlsunset"):
        live_unit = live.get("serviceUnit") if live else None
        saved_unit = saved_service_unit(state, backend)
        system_service = bool(live_unit and live_unit.startswith("system:"))
        can_toggle = state_known and not system_service
        # Temperature changes require a process we can safely restart. A
        # systemd-owned service keeps its own ExecStart/configuration intact.
        can_set_temp = state_known and not (live_unit or saved_unit)
    else:
        can_toggle = state_known
        can_set_temp = state_known

    scheduled_backend = backend in ("gammastep", "wlsunset")
    if not state_known:
        status_text = "Unknown"
    elif scheduled_backend and enabled:
        status_text = f"Auto · {temp} K"
    else:
        status_text = f"{temp} K" if enabled else "Off"

    return {
        "available": True,
        "backend": backend,
        "enabled": enabled,
        "stateKnown": state_known,
        "canToggle": can_toggle,
        "canSetTemp": can_set_temp,
        "temp": temp,
        "min": NL_MIN,
        "max": NL_MAX,
        "running": running,
        "scheduled": scheduled_backend,
        "conflict": False,
        "statusText": status_text,
    }


NL_SCHEDULE_DEFAULT = {"enabled": False, "start": "20:00", "end": "06:00"}


def parse_hhmm(text):
    m = re.fullmatch(r"([01]?\d|2[0-3]):([0-5]\d)", str(text).strip())
    if not m:
        raise ValueError(f"invalid time {text!r}, expected HH:MM")
    return f"{int(m.group(1)):02d}:{m.group(2)}"


def nl_schedule(state):
    """The saved daily night light hours. The widget applies them; this only stores them."""
    saved = state.get("nightlightSchedule", {})
    out = dict(NL_SCHEDULE_DEFAULT)
    try:
        out["start"] = parse_hhmm(saved.get("start", out["start"]))
        out["end"] = parse_hhmm(saved.get("end", out["end"]))
    except ValueError:
        pass
    out["enabled"] = bool(saved.get("enabled", False))
    return out


def cmd_nightlight_schedule(enabled, start, end):
    start, end = parse_hhmm(start), parse_hhmm(end)
    if start == end:
        raise ValueError("start and end time must differ")
    state = load_state()
    state["nightlightSchedule"] = {
        "enabled": str(enabled).lower() in ("1", "true", "on"),
        "start": start,
        "end": end,
    }
    save_state(state)
    return {"ok": True}


def nl_info_with_schedule(state):
    info = nl_info(state)
    info["schedule"] = nl_schedule(state)
    return info


def cmd_nightlight_info():
    return {"nightlight": nl_info_with_schedule(load_state())}


# ----------------------------------------------------------------- text size
# System-wide text scaling, the equivalent of GNOME's "Scaling factor":
#   GTK apps   gsettings text-scaling-factor (applies to running apps at once)
#   XWayland   Xft.dpi through xrdb (apps started afterwards)
#   Qt apps    QT_FONT_DPI, saved as hl.env(...) in the Hyprland config
TEXT_MIN, TEXT_MAX = 1.0, 2.0
GSETTINGS = ["org.gnome.desktop.interface", "text-scaling-factor"]


def text_scale_read(state):
    if shutil.which("gsettings"):
        code, out = run(["gsettings", "get"] + GSETTINGS)
        r = re.search(r"\d+(?:\.\d+)?", out)
        if code == 0 and r:
            return float(r.group(0))
    return float(state.get("textscale", 1.0))


def apply_xft(factor):
    if not shutil.which("xrdb") or not os.environ.get("DISPLAY"):
        return False
    try:
        p = subprocess.run(["xrdb", "-merge"], input=f"Xft.dpi: {round(96 * factor)}\n",
                           capture_output=True, text=True, timeout=10)
        return p.returncode == 0
    except (OSError, subprocess.TimeoutExpired):
        return False


def persist_env(name, value):
    """Set hl.env(name, value) in the Hyprland config; edit it if it exists."""
    new_call = f'hl.env("{name}", "{value}")'
    files = sorted(HYPR_DIR.rglob("*.lua")) if HYPR_DIR.is_dir() else []
    main = HYPR_DIR / "hyprland.lua"
    files.sort(key=lambda p: p != main)
    for path in files:
        try:
            text = path.read_text()
        except OSError:
            continue
        for start, end in scan_lua_calls(text, "hl.env"):
            if re.search(r"""^hl\.env\s*\(\s*["']""" + re.escape(name) + r"""["']""", text[start:end]):
                if text[start:end] != new_call:
                    write_config(path, text[:start] + new_call + text[end:])
                return str(path)
    if not main.exists():
        raise RuntimeError(f"{main} not found, so Qt apps were not set up")
    text = main.read_text()
    block = "\n-- Added by the Quickshell monitor widget (system text size for Qt apps)\n" + new_call + "\n"
    write_config(main, text + ("" if text.endswith("\n") else "\n") + block)
    return str(main)


def cmd_textscale(value, live=False):
    """live: only the cheap, instant parts (used while dragging the slider);
    the final call without it also saves the Qt setting and the state."""
    factor = max(TEXT_MIN, min(TEXT_MAX, round(float(value), 2)))
    state = load_state()
    problems = []

    if shutil.which("gsettings"):
        code, out = run(["gsettings", "set"] + GSETTINGS + [fmt_num(factor)])
        if code != 0:
            problems.append("GTK: " + out.strip()[:80])
    else:
        problems.append("gsettings is not installed, so GTK apps were not changed")

    apply_xft(factor)
    if live:
        return {"ok": True, "warning": "; ".join(problems) or None}

    dpi = round(96 * factor)
    try:
        persist_env("QT_FONT_DPI", str(dpi))
    except RuntimeError as e:
        problems.append(str(e))
    # Best effort for programs started from now on, without logging out.
    run([HYPRCTL, "eval", f'hl.env("QT_FONT_DPI", "{dpi}")'])
    if shutil.which("dbus-update-activation-environment"):
        run(["dbus-update-activation-environment", "--systemd", f"QT_FONT_DPI={dpi}"])

    state["textscale"] = factor
    save_state(state)
    return {
        "ok": True,
        "warning": "; ".join(problems) or None,
        "notice": "GTK apps update now. Qt apps, and anything already running, may need a restart or a new login.",
    }


def restore_textscale():
    state = load_state()
    factor = float(state.get("textscale", 0) or 0)
    if factor:
        apply_xft(factor)  # xrdb settings do not survive a new session


# -------------------------------------------------------------------- info
def cmd_info():
    state = load_state()
    mons = hypr_monitors()
    have_ddc = ddc_available()
    if have_ddc:
        ensure_displays(state)
    out = []
    for m in mons:
        key = monitor_key(m)
        bri = state.get("brightness", {}).get(key)
        supported = have_ddc and any(
            d["connector"] == m["name"] or (not d["connector"] and (d["serial"] == (m.get("serial") or "")
                                                                   or len(state.get("displays", [])) == 1))
            for d in state.get("displays", [])
        )
        out.append({
            "name": m["name"],
            "description": m.get("description", ""),
            "model": m.get("model", ""),
            "width": m["width"],
            "height": m["height"],
            "refresh": float(m["refreshRate"]),
            "scale": round(float(m["scale"]), 4),
            "rates": rates_for(m),
            "scales": valid_scales(m),
            "brightness": bri,
            "brightnessSupported": bool(supported),
            "ddcInstalled": have_ddc,
        })
    return {"monitors": out, "nightlight": nl_info_with_schedule(state), "textScale": text_scale_read(state)}


def main(argv):
    if len(argv) < 2:
        print(__doc__)
        return 2
    cmd, args = argv[1], argv[2:]
    try:
        if cmd == "info":
            res = cmd_info()
        elif cmd == "nightlight-info":
            res = cmd_nightlight_info()
        elif cmd == "mode" and len(args) == 2:
            res = change(args[0], args[1], None)
        elif cmd == "scale" and len(args) == 2:
            res = change(args[0], None, float(args[1]))
        elif cmd == "brightness" and len(args) == 2:
            res = cmd_brightness(args[0], args[1])
        elif cmd == "nightlight" and len(args) == 2:
            res = cmd_nightlight(args[0], args[1])
        elif cmd == "nightlight-schedule" and len(args) == 3:
            res = cmd_nightlight_schedule(args[0], args[1], args[2])
        elif cmd == "textscale" and len(args) in (1, 2):
            res = cmd_textscale(args[0], live="--live" in args[1:])
        elif cmd == "restore":
            res = cmd_restore()
        else:
            print(__doc__)
            return 2
    except (RuntimeError, ValueError, OSError) as e:
        print(json.dumps({"ok": False, "error": str(e)}))
        return 1
    print(json.dumps(res))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
