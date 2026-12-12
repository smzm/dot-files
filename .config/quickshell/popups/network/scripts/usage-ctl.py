#!/usr/bin/env python3
"""Internet usage meter (from net-usage-counter.sh). Prints a JSON summary.

tick | reset cycle|today | set limit|used GB | set warn PCT |
set action notify|disconnect | set resetday 0-28 (0 = manual)
"""
import datetime as dt, fcntl, json, os, subprocess, sys, time
from pathlib import Path

GB = 1_000_000_000
NET = Path(os.environ.get("USAGE_SYSFS", "/sys/class/net"))
BASE = Path(os.environ.get("XDG_STATE_HOME") or Path.home() / ".local/state")
STATE = BASE / "quickshell/net-usage.json"
OLD = BASE / "waybar/net-usage.state"


def read(path):
    try:
        return path.read_text().strip()
    except OSError:
        return ""


def counters():
    """Physical interfaces only, so VPN traffic is not counted twice."""
    out = {}
    for i in NET.iterdir():
        rx, tx = read(i / "statistics/rx_bytes"), read(i / "statistics/tx_bytes")
        if (i / "device").exists() and rx.isdigit() and tx.isdigit():
            out[i.name] = [int(rx), int(tx)]
    return out


def fresh(today):
    s = {"limit": 100, "used": 0, "warn": 80, "action": "notify", "resetday": 0,
         "since": today, "days": {}, "last": {}, "boot": "", "time": 0, "told": []}
    # Carry over what the Waybar script already counted.
    date = ""
    for f in (l.split() for l in read(OLD).splitlines()):
        if len(f) == 2 and f[0] == "DATE":
            date = f[1]
        elif len(f) == 5 and f[3].isdigit() and f[4].isdigit():
            s["used"] += int(f[4])
            if date == today:
                day = s["days"].setdefault(today, [0, 0])
                day[0] += int(f[3])
    return s


def tick(s, today):
    now, boot = time.time(), read(Path("/proc/sys/kernel/random/boot_id"))
    down = up = 0
    for name, (rx, tx) in counters().items():
        old = s["last"].get(name)
        if old:
            # Counters restart at boot or when a driver reloads.
            same = s["boot"] == boot
            down += rx - old[0] if same and rx >= old[0] else rx
            up += tx - old[1] if same and tx >= old[1] else tx
        s["last"][name] = [rx, tx]
    day = s["days"].setdefault(today, [0, 0])
    day[0] += down
    day[1] += up
    s["used"] += down + up
    gap = now - s["time"]
    s["speed"] = [down / gap, up / gap] if 0 < gap < 30 else [0, 0]
    s["boot"], s["time"] = boot, now
    s["days"] = dict(sorted(s["days"].items())[-31:])


def rollover(s, date):
    if not s["resetday"]:
        return
    start = date.replace(day=s["resetday"])
    if date.day < s["resetday"]:
        start = (date.replace(day=1) - dt.timedelta(days=1)).replace(day=s["resetday"])
    if s["since"] < start.isoformat():
        s.update(used=0, told=[], since=start.isoformat())


def command(args):
    subprocess.run(args, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=30)


def alert(s):
    pct = s["used"] * 100 / (s["limit"] * GB)
    for mark in (s["warn"], 100):
        if pct < mark or mark in s["told"]:
            continue
        s["told"].append(mark)
        full = mark == 100
        text = "Data package used up" if full else f"{mark}% of your data package used"
        try:
            command(["notify-send", "-u", "critical" if full else "normal", "Internet usage", text])
            if full and s["action"] == "disconnect":
                for name in s["last"]:
                    # Through net-ctl, so the cut also holds after a reboot.
                    command([str(Path(__file__).with_name("net-ctl.py")), "device", "down", name])
        except (OSError, subprocess.TimeoutExpired):
            pass


def main(argv):
    date = dt.date.today()
    today = date.isoformat()
    STATE.parent.mkdir(parents=True, exist_ok=True)
    with open(STATE.with_suffix(".lock"), "w") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)
        try:
            s = json.loads(STATE.read_text())
        except FileNotFoundError:
            s = fresh(today)
        except ValueError:
            # A damaged file is set aside instead of stopping the meter.
            STATE.replace(STATE.with_suffix(".bad"))
            s = fresh(today)
        rollover(s, date)
        tick(s, today)
        if argv[0] == "reset":
            if argv[1] == "cycle":
                s.update(used=0, told=[], since=today)
            else:
                s["days"][today] = [0, 0]
        elif argv[0] == "set":
            key, value = argv[1], argv[2]
            if key == "action":
                s[key] = "disconnect" if value == "disconnect" else "notify"
            elif key == "used":
                s["used"], s["told"] = int(max(0, float(value)) * GB), []
            elif key == "limit":
                s["limit"], s["told"] = max(0.1, float(value)), []
            elif key == "warn":
                s["warn"], s["told"] = min(99, max(1, int(value))), []
            elif key == "resetday":
                s["resetday"] = min(28, max(0, int(value)))
                s["since"] = today
        alert(s)
        tmp = STATE.with_suffix(".tmp")
        with open(tmp, "w") as out:
            json.dump(s, out)
            out.flush()
            os.fsync(out.fileno())  # survive a sudden power cut
        tmp.replace(STATE)

    week = [(date - dt.timedelta(days=n)).isoformat() for n in range(6, -1, -1)]
    totals = [sum(s["days"][d]) for d in week if d in s["days"]]
    return {
        "limit": s["limit"] * GB, "used": s["used"], "warn": s["warn"], "action": s["action"],
        "resetday": s["resetday"], "since": s["since"], "speed": s["speed"],
        "today": s["days"][today], "average": sum(totals) / len(totals),
        "week": [{"date": d, "label": dt.date.fromisoformat(d).strftime("%a"),
                  "down": s["days"].get(d, [0, 0])[0], "up": s["days"].get(d, [0, 0])[1]} for d in week],
    }


if __name__ == "__main__":
    print(json.dumps(main(sys.argv[1:] or ["tick"])))
