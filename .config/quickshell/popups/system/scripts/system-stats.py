#!/usr/bin/env python3
"""System statistics for the Quickshell System popup.

  system-stats.py                 one JSON snapshot
  system-stats.py --watch [secs]  one JSON line every interval (default 1.5)

Everything is read from /proc and /sys, except the GPU: NVIDIA is queried
through nvidia-smi, AMD through the amdgpu sysfs entries. Missing sensors are
reported as null instead of failing the whole snapshot.
"""

import json
import os
import re
import shutil
import subprocess
import sys
import time
from pathlib import Path

SECTOR = 512
DEFAULT_INTERVAL = 1.5

HW_MON = Path("/sys/class/hwmon")
POWER_SUPPLY = Path("/sys/class/power_supply")


def read_text(path, default=""):
    try:
        return Path(path).read_text()
    except OSError:
        return default


def number(value):
    try:
        return float(value)
    except (TypeError, ValueError):
        return None


# ------------------------------------------------------------------ CPU
def cpu_times():
    try:
        parts = read_text("/proc/stat").splitlines()[0].split()
        values = [int(v) for v in parts[1:]]
    except (OSError, ValueError, IndexError):
        return None
    if len(values) < 4:
        return None
    idle = values[3] + (values[4] if len(values) > 4 else 0)
    return sum(values), idle


def core_times():
    cores = []
    for line in read_text("/proc/stat").splitlines():
        if not line.startswith("cpu") or line.startswith("cpu "):
            continue
        parts = line.split()
        try:
            values = [int(v) for v in parts[1:]]
        except ValueError:
            continue
        if len(values) < 4:
            continue
        idle = values[3] + (values[4] if len(values) > 4 else 0)
        cores.append((sum(values), idle))
    return cores


def percent(previous, current):
    if not previous or not current:
        return 0.0
    total = current[0] - previous[0]
    idle = current[1] - previous[1]
    if total <= 0:
        return 0.0
    return max(0.0, min(100.0, 100.0 * (total - idle) / total))


def cpu_temperature():
    preferred = ("coretemp", "k10temp", "zenpower", "cpu_thermal")
    fallback = None
    for hwmon in sorted(HW_MON.glob("hwmon*")):
        name = read_text(hwmon / "name").strip()
        if name in preferred:
            for entry in ("temp1_input", "temp2_input"):
                value = number(read_text(hwmon / entry).strip())
                if value is not None:
                    return round(value / 1000.0, 1)
        elif name.startswith("acpitz") and fallback is None:
            value = number(read_text(hwmon / "temp1_input").strip())
            if value is not None:
                fallback = round(value / 1000.0, 1)
    return fallback


def cpu_frequency():
    values = []
    for path in Path("/sys/devices/system/cpu").glob(
        "cpu[0-9]*/cpufreq/scaling_cur_freq"
    ):
        value = number(read_text(path).strip())
        if value is not None:
            values.append(value)
    if not values:
        return None
    return round(sum(values) / len(values) / 1_000_000.0, 2)


# --------------------------------------------------------------- memory
def memory():
    info = {}
    for line in read_text("/proc/meminfo").splitlines():
        key, _, rest = line.partition(":")
        parts = rest.split()
        if parts:
            try:
                info[key] = int(parts[0]) * 1024
            except ValueError:
                pass

    total = info.get("MemTotal", 0)
    available = info.get("MemAvailable", info.get("MemFree", 0))
    swap_total = info.get("SwapTotal", 0)
    swap_free = info.get("SwapFree", 0)
    return {
        "used": max(0, total - available),
        "total": total,
        "swapUsed": max(0, swap_total - swap_free),
        "swapTotal": swap_total,
    }


# ------------------------------------------------------------- sensors
def hwmon_values(filename):
    values = []
    for hwmon in sorted(HW_MON.glob("hwmon*")):
        for entry in sorted(hwmon.glob(filename)):
            value = number(read_text(entry).strip())
            if value is not None:
                values.append((read_text(hwmon / "name").strip(), value))
    return values


def disk_temperature():
    for name, value in hwmon_values("temp*_input"):
        if "nvme" in name:
            return round(value / 1000.0, 1)
    return None


def fan_speed():
    speeds = [value for _, value in hwmon_values("fan*_input") if value > 0]
    return round(max(speeds)) if speeds else None


# ------------------------------------------------------------------ GPU
def gpu_nvidia():
    exe = shutil.which("nvidia-smi")
    if not exe:
        return None

    query = (
        "name,temperature.gpu,utilization.gpu,memory.used,memory.total,"
        "power.draw,power.limit,fan.speed,clocks.current.graphics"
    )
    try:
        proc = subprocess.run(
            [exe, "--query-gpu=" + query, "--format=csv,noheader,nounits"],
            capture_output=True,
            text=True,
            timeout=2,
        )
    except (OSError, subprocess.TimeoutExpired):
        return None
    if proc.returncode != 0:
        return None

    lines = (proc.stdout or "").strip().splitlines()
    if not lines:
        return None
    fields = [field.strip() for field in lines[0].split(",")]
    if len(fields) < 9:
        return None

    def scaled(value, factor=1):
        parsed = number(value)
        return None if parsed is None else parsed * factor

    return {
        "available": True,
        "name": fields[0],
        "temp": number(fields[1]),
        "usage": number(fields[2]),
        "memUsed": scaled(fields[3], 1024 * 1024),
        "memTotal": scaled(fields[4], 1024 * 1024),
        "power": number(fields[5]),
        "powerLimit": number(fields[6]),
        "fan": number(fields[7]),
        "clock": number(fields[8]),
    }


def gpu_amd():
    for card in sorted(Path("/sys/class/drm").glob("card[0-9]*")):
        device = card / "device"
        busy = device / "gpu_busy_percent"
        if not busy.exists():
            continue

        used = number(read_text(device / "mem_info_vram_used").strip())
        total = number(read_text(device / "mem_info_vram_total").strip())
        temp = None
        for hwmon in sorted((device / "hwmon").glob("hwmon*")):
            value = number(read_text(hwmon / "temp1_input").strip())
            if value is not None:
                temp = round(value / 1000.0, 1)
                break

        return {
            "available": True,
            "name": "AMD GPU",
            "temp": temp,
            "usage": number(read_text(busy).strip()),
            "memUsed": used,
            "memTotal": total,
            "power": None,
            "powerLimit": None,
            "fan": None,
            "clock": None,
        }
    return None


def gpu():
    return (
        gpu_nvidia()
        or gpu_amd()
        or {
            "available": False,
            "name": "",
            "temp": None,
            "usage": 0,
            "memUsed": None,
            "memTotal": None,
            "power": None,
            "powerLimit": None,
            "fan": None,
            "clock": None,
        }
    )


# ---------------------------------------------------------------- disks
def disks():
    result = []
    seen = set()
    for mount in ("/", "/home"):
        try:
            stats = os.statvfs(mount)
            device = os.stat(mount).st_dev
        except OSError:
            continue
        if device in seen:
            continue
        seen.add(device)
        total = stats.f_blocks * stats.f_frsize
        free = stats.f_bfree * stats.f_frsize
        available = stats.f_bavail * stats.f_frsize
        result.append(
            {
                "mount": mount,
                "used": max(0, total - free),
                "total": total,
                "available": available,
            }
        )
    return result


def physical_disk(name):
    if name.startswith(("loop", "ram", "zram", "dm-", "md", "sr", "fd", "nbd")):
        return False
    if re.fullmatch(r"nvme\d+n\d+", name):
        return True
    if re.fullmatch(r"nvme\d+n\d+p\d+", name):
        return False
    if re.fullmatch(r"[sv]d[a-z]+", name):
        return True
    if re.fullmatch(r"[sv]d[a-z]+\d+", name):
        return False
    if re.fullmatch(r"mmcblk\d+", name):
        return True
    if re.fullmatch(r"mmcblk\d+p\d+", name):
        return False
    return False


def disk_counters():
    read_bytes = write_bytes = 0
    for line in read_text("/proc/diskstats").splitlines():
        fields = line.split()
        if len(fields) < 14 or not physical_disk(fields[2]):
            continue
        try:
            read_bytes += int(fields[5]) * SECTOR
            write_bytes += int(fields[9]) * SECTOR
        except ValueError:
            pass
    return read_bytes, write_bytes


# -------------------------------------------------------------- battery
def battery():
    for supply in sorted(POWER_SUPPLY.glob("BAT*")):
        capacity = number(read_text(supply / "capacity").strip())
        status = read_text(supply / "status").strip()
        if capacity is not None:
            return {"percent": capacity, "status": status}
    return None


# ------------------------------------------------------------- snapshot
def counters():
    return {
        "time": time.monotonic(),
        "cpu": cpu_times(),
        "cores": core_times(),
        "disk": disk_counters(),
    }


def snapshot(previous, current):
    elapsed = max(0.001, current["time"] - previous["time"])

    cores = [
        round(
            percent(
                previous["cores"][i] if i < len(previous["cores"]) else None, value
            ),
            1,
        )
        for i, value in enumerate(current["cores"])
    ]

    disk_read, disk_write = current["disk"]
    previous_read, previous_write = previous["disk"]
    read_rate = max(0, disk_read - previous_read) / elapsed
    write_rate = max(0, disk_write - previous_write) / elapsed

    load = os.getloadavg() if hasattr(os, "getloadavg") else (0, 0, 0)
    uptime = number(
        read_text("/proc/uptime").split()[0] if read_text("/proc/uptime") else ""
    )
    processes = len([entry for entry in os.listdir("/proc") if entry.isdigit()])
    memory_info = memory()

    return {
        "cpu": {
            "usage": round(percent(previous["cpu"], current["cpu"]), 1),
            "temp": cpu_temperature(),
            "freq": cpu_frequency(),
            "count": len(current["cores"]) or (os.cpu_count() or 0),
            "cores": cores,
        },
        "memory": memory_info,
        "gpu": gpu(),
        "disks": disks(),
        "diskIO": {"read": read_rate, "write": write_rate},
        "diskTemp": disk_temperature(),
        "uptime": uptime,
        "load": [round(value, 2) for value in load],
        "processes": processes,
        "fan": fan_speed(),
        "battery": battery(),
    }


def nvidia_awake():
    """True when an NVIDIA GPU is powered up. Reading its runtime status from
    sysfs does not wake it, while nvidia-smi does, so the idle check asks
    first and leaves a sleeping GPU alone."""
    for dev in Path("/sys/bus/pci/devices").glob("*"):
        if read_text(dev / "vendor").strip() != "0x10de":
            continue
        if not read_text(dev / "class").strip().startswith("0x03"):
            continue
        if read_text(dev / "power/runtime_status").strip() in ("", "active"):
            return True
    return False


def thermal():
    """Only the temperatures that colour the bar icon: a few sysfs reads.

    NVIDIA is deliberately left out: nvidia-smi is a process launch that can
    also wake a sleeping GPU. Its temperature is shown while the card is open
    (the watcher below reports the full sample). AMD exposes sysfs temps, so
    those stay.
    """
    card = gpu_amd()
    return {
        "cpu": cpu_temperature(),
        "gpu": card["temp"] if card else None,
        "disk": disk_temperature(),
    }


def watch(interval):
    previous = counters()
    # CPU and I/O usage need two readings; give the first one a moment so the
    # popup is filled on its very first frame after opening.
    time.sleep(min(0.25, interval))
    while True:
        current = counters()
        try:
            print(json.dumps(snapshot(previous, current)), flush=True)
        except BrokenPipeError:  # the shell closed the card or went away
            return
        except Exception as error:  # never kill the watcher on a bad sensor
            print(json.dumps({"error": str(error)}), flush=True)
        previous = current
        time.sleep(interval)


def main():
    args = sys.argv[1:]
    if args and args[0] == "--thermal":
        print(json.dumps({"thermal": thermal()}))
        return
    if args and args[0] == "--watch":
        interval = DEFAULT_INTERVAL
        if len(args) > 1:
            try:
                interval = max(0.5, float(args[1]))
            except ValueError:
                pass
        try:
            watch(interval)
        except KeyboardInterrupt:
            pass
        return

    previous = counters()
    time.sleep(0.25)
    print(json.dumps(snapshot(previous, counters())))


if __name__ == "__main__":
    main()
