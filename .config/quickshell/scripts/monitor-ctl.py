#!/usr/bin/env python3
"""Backend for the Quickshell monitor widget (Hyprland, Lua config).

  monitor-ctl.py info                      JSON: every monitor with its modes, scale and brightness
  monitor-ctl.py mode <name> <WxH@Hz>      change resolution / refresh rate now, then save it
  monitor-ctl.py scale <name> <scale>      change scale now, then save it
  monitor-ctl.py brightness <name> <0-100> change brightness now (DDC/CI), then remember it
  monitor-ctl.py nightlight <0|1> <kelvin> night light on/off at a colour temperature
  monitor-ctl.py textscale <1.0-2.0> [--live]  system text size (GTK, XWayland, Qt)
  monitor-ctl.py restore                   re-apply remembered brightness and night light (run at login)

Mode and scale are applied with `hyprctl eval hl.monitor(...)`, then written
into the existing hl.monitor rule for that output in ~/.config/hypr/*.lua, so
other fields of the rule (bitdepth, vrr, position ...) are left untouched.
If no rule exists for the output, one is appended to hyprland.lua.

Night light works with hyprsunset, wl-gammarelay-rs, gammastep or wlsunset,
whichever is running or installed (override: QS_NIGHTLIGHT=<name>).

Brightness is sent over DDC/CI with ddcutil and stored in
$XDG_STATE_HOME/quickshell-monitor/state.json, keyed by make/model/serial so it
survives connector renames and reboots.
"""
import json
import os
import re
import shutil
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


def restore_nightlight():
    saved = load_state().get("nightlight")
    if saved and saved.get("enabled") and nl_backend():
        try:
            nl_apply(nl_backend(), True, saved.get("temp", NL_DEFAULT))
        except RuntimeError:
            pass


def cmd_restore():
    restore_nightlight()
    restore_textscale()
    if not ddc_available():
        return {"ok": False, "error": "ddcutil is not installed"}
    state = load_state()
    ensure_displays(state, force=True)
    for m in hypr_monitors():
        key = monitor_key(m)
        saved = state.get("brightness", {}).get(key)
        for attempt in range(4):  # the monitor may still be waking up at login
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
                break
            except RuntimeError:
                time.sleep(2)
                ensure_displays(state, force=True)
    return {"ok": True}


# ------------------------------------------------------------- night light
# Backends, in order of preference. The one already running wins; otherwise
# the first one installed. Override with QS_NIGHTLIGHT=<name>.
NL_BACKENDS = ["hyprsunset", "wl-gammarelay-rs", "gammastep", "wlsunset"]
NL_COMM = {"wl-gammarelay-rs": "wl-gammarelay-r"}  # process names are cut at 15 characters
NL_MIN, NL_MAX, NL_DEFAULT = 2000, 6500, 4500


def proc_running(name):
    return run(["pgrep", "-x", NL_COMM.get(name, name)])[0] == 0


def spawn(cmd):
    subprocess.Popen(cmd, stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL,
                     stderr=subprocess.DEVNULL, start_new_session=True)


def nl_backend():
    forced = os.environ.get("QS_NIGHTLIGHT", "")
    if forced in NL_BACKENDS and shutil.which(forced):
        return forced
    for b in NL_BACKENDS:
        if shutil.which(b) and proc_running(b):
            return b
    for b in NL_BACKENDS:
        if shutil.which(b):
            return b
    return ""


def wait_for(check, seconds=3.0):
    end = time.time() + seconds
    while time.time() < end:
        if check():
            return True
        time.sleep(0.15)
    return check()


def nl_apply(backend, enabled, temp):
    temp = max(NL_MIN, min(NL_MAX, int(temp)))
    if backend == "hyprsunset":
        if not proc_running("hyprsunset"):
            spawn(["hyprsunset"])
        args = ["temperature", str(temp)] if enabled else ["identity"]
        if not wait_for(lambda: run([HYPRCTL, "hyprsunset"] + args)[0] == 0):
            raise RuntimeError("hyprsunset did not answer")
    elif backend == "wl-gammarelay-rs":
        if not proc_running(backend):
            spawn(["wl-gammarelay-rs"])
        value = temp if enabled else 6500
        cmd = ["busctl", "--user", "set-property", "rs.wl-gammarelay", "/",
               "rs.wl.gammarelay", "Temperature", "q", str(value)]
        if not wait_for(lambda: run(cmd)[0] == 0):
            raise RuntimeError("wl-gammarelay-rs did not answer")
    elif backend == "gammastep":
        run(["pkill", "-x", "gammastep"])
        if enabled:
            spawn(["gammastep", "-P", "-O", str(temp)])
    elif backend == "wlsunset":
        # wlsunset has no fixed mode: give it two temperatures 1 K apart.
        run(["pkill", "-x", "wlsunset"])
        if enabled:
            spawn(["wlsunset", "-t", str(temp), "-T", str(temp + 1), "-S", "06:00", "-s", "18:00"])
    else:
        raise RuntimeError("no night light tool found (hyprsunset, wl-gammarelay-rs, gammastep or wlsunset)")


def cmd_nightlight(enabled, temp):
    state = load_state()
    backend = nl_backend()
    enabled = str(enabled) in ("1", "true", "on")
    temp = max(NL_MIN, min(NL_MAX, int(float(temp))))
    nl_apply(backend, enabled, temp)
    state["nightlight"] = {"enabled": enabled, "temp": temp}
    save_state(state)
    return {"ok": True}


def nl_info(state):
    saved = state.get("nightlight", {})
    backend = nl_backend()
    return {
        "available": bool(backend),
        "backend": backend,
        "enabled": bool(saved.get("enabled", False)) and bool(backend),
        "temp": int(saved.get("temp", NL_DEFAULT)),
        "min": NL_MIN,
        "max": NL_MAX,
    }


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
    return {"monitors": out, "nightlight": nl_info(state), "textScale": text_scale_read(state)}


def main(argv):
    if len(argv) < 2:
        print(__doc__)
        return 2
    cmd, args = argv[1], argv[2:]
    try:
        if cmd == "info":
            res = cmd_info()
        elif cmd == "mode" and len(args) == 2:
            res = change(args[0], args[1], None)
        elif cmd == "scale" and len(args) == 2:
            res = change(args[0], None, float(args[1]))
        elif cmd == "brightness" and len(args) == 2:
            res = cmd_brightness(args[0], args[1])
        elif cmd == "nightlight" and len(args) == 2:
            res = cmd_nightlight(args[0], args[1])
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
