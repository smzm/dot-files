#!/usr/bin/env python3
"""NetworkManager backend for the Quickshell network card.

status | ping DEV GATEWAY | device up|down DEV | wifi on|off | reconcile | rescan |
wifi-connect DEV SSID SECURITY (password on stdin) | forget UUID |
dns UUID DEV auto|cloudflare|google|custom [SERVER...]
"""
import ipaddress, json, os, re, subprocess, sys
import urllib.error, urllib.request
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

ENV = dict(os.environ, LC_ALL="C")
PRESETS = {
    "cloudflare": ["1.1.1.1", "1.0.0.1", "2606:4700:4700::1111", "2606:4700:4700::1001"],
    "google": ["8.8.8.8", "8.8.4.4", "2001:4860:4860::8888", "2001:4860:4860::8844"],
}


def run(args, stdin=None, timeout=45):
    try:
        p = subprocess.run(args, input=stdin, capture_output=True, text=True,
                           env=ENV, timeout=timeout)
        return p.returncode, p.stdout, p.stderr.strip()
    except FileNotFoundError:
        return 127, "", f"{args[0]} is not installed"
    except subprocess.TimeoutExpired:
        return 124, "", "Timed out"


def nm(*args, **kw):
    code, out, err = run(["nmcli", *args], **kw)
    if code != 0:
        raise RuntimeError((err or out.strip() or "nmcli failed").splitlines()[-1])
    return out


def fields(line):
    """Split one line of `nmcli -t` output, honouring \\: escapes."""
    return [re.sub(r"\\(.)", r"\1", f) for f in re.split(r"(?<!\\):", line)]


def table(*args):
    return [fields(l) for l in nm("-t", *args).splitlines() if l]


def show(*args):
    out = {}
    for line in nm("-t", *args).splitlines():
        key, _, value = line.partition(":")
        out.setdefault(re.sub(r"\[\d+\]$", "", key), []).append(
            re.sub(r"\\(.)", r"\1", value))
    return out


def first(d, key):
    return (d.get(key) or [""])[0]


def read(path):
    try:
        with open(path) as f:
            return f.read().strip()
    except OSError:
        return ""


# What the user switched off from the popup, so it stays off after a reboot.
#   devices:   {device: [profile uuids whose autoconnect we turned off]}
#   wifiRadio: "off" while the Wi-Fi radio is switched off
#   boot:      boot id of the last boot we reconciled
STATE = Path(os.environ.get("XDG_STATE_HOME") or Path.home() / ".local/state") / "quickshell/net-off.json"
STATE_KEYS = {"devices", "wifiRadio", "boot"}


def load_state():
    try:
        raw = json.loads(STATE.read_text())
    except (OSError, ValueError):
        raw = {}
    if not isinstance(raw, dict):
        raw = {}
    if not STATE_KEYS & raw.keys():
        raw = {"devices": raw}  # the first version stored just {device: [uuid]}
    if not isinstance(raw.get("devices"), dict):
        raw["devices"] = {}
    return raw


def save_state(state):
    STATE.parent.mkdir(parents=True, exist_ok=True)
    tmp = STATE.with_suffix(".tmp")
    tmp.write_text(json.dumps(state))
    tmp.replace(STATE)


def autoconnect(uuid, on):
    nm("connection", "modify", "uuid", uuid, "connection.autoconnect", "yes" if on else "no")


def device_states():
    return {r[0]: (r[1], r[2]) for r in table("-f", "DEVICE,TYPE,STATE", "device", "status")}


def device_down(dev):
    """Disconnect and keep it that way after a reboot."""
    states = device_states()
    if dev not in states:
        return
    kind, state = states[dev]
    st = load_state()
    off = st["devices"]
    for uuid, ptype, device, auto in table("-f", "UUID,TYPE,DEVICE,AUTOCONNECT", "connection", "show"):
        if auto != "yes":
            continue
        if kind == "ethernet" and ptype == "802-3-ethernet":
            bound = nm("-g", "connection.interface-name", "connection", "show", "uuid", uuid).strip()
            if bound not in ("", dev):
                continue
        elif not (kind == "wifi" and ptype == "802-11-wireless" and device == dev):
            continue
        autoconnect(uuid, False)
        if uuid not in off.setdefault(dev, []):
            off[dev].append(uuid)
        save_state(st)
    if state.startswith("connect"):
        nm("-w", "30", "device", "disconnect", dev)


def restore(dev, only=None):
    st = load_state()
    off = st["devices"]
    keep = []
    for uuid in off.pop(dev, []):
        if only and uuid != only:
            keep.append(uuid)
            continue
        try:
            autoconnect(uuid, True)
        except RuntimeError:
            pass  # the profile was deleted meanwhile
    if keep:
        off[dev] = keep
    save_state(st)


def wifi_radio(on):
    """Switch the Wi-Fi radio and remember it, so a reboot does not undo it."""
    nm("radio", "wifi", "on" if on else "off")
    st = load_state()
    if on:
        st.pop("wifiRadio", None)
    else:
        st["wifiRadio"] = "off"
    save_state(st)


def reconcile():
    """Once per boot, put back whatever was switched off before the reboot.

    NetworkManager and rfkill normally remember this by themselves; this is the
    backstop for when they do not (a profile created in between, a radio that
    something else switched back on, a restore that failed).
    """
    boot = read("/proc/sys/kernel/random/boot_id")
    st = load_state()
    if not boot or st.get("boot") == boot:
        return {"ok": True, "applied": False}
    st["boot"] = boot
    save_state(st)  # mark first: a failure below must not repeat on every launch

    if st.get("wifiRadio") == "off" and table("-f", "WIFI", "general")[0][0] == "enabled":
        nm("radio", "wifi", "off")

    states = device_states()
    for dev, uuids in list(st["devices"].items()):
        for uuid in uuids:
            try:
                autoconnect(uuid, False)
            except RuntimeError:
                pass  # the profile was deleted meanwhile
        # Catch ethernet profiles that appeared since, and drop a live link.
        if states.get(dev, ("",))[0] == "ethernet":
            try:
                device_down(dev)
            except RuntimeError:
                pass
    return {"ok": True, "applied": True}


def dns_mode(uuid):
    d = show("-f", "ipv4.dns,ipv6.dns", "connection", "show", "uuid", uuid)
    joined = first(d, "ipv4.dns") + "," + first(d, "ipv6.dns")
    servers = [s for s in re.split(r"[ ,]+", joined) if s and s != "--"]
    if not servers:
        return "auto", []
    for name, preset in PRESETS.items():
        if set(servers) <= set(preset):
            return name, servers
    return "custom", servers


# NetworkManager's connectivity state is based on its configured HTTP check.
# That check can report "limited" even while ordinary HTTPS traffic works
# (for example, when its probe host is blocked). Confirm that state against
# independent HTTPS 204 endpoints before showing a false "no internet" warning.
CONNECTIVITY_PROBES = (
    "https://connectivitycheck.gstatic.com/generate_204",
    "https://cp.cloudflare.com/generate_204",
)


def probe_connectivity_url(url):
    request = urllib.request.Request(url, headers={
        "User-Agent": "Quickshell-Network-Check/1.0",
        "Cache-Control": "no-cache",
    })
    try:
        with urllib.request.urlopen(request, timeout=2.5) as response:
            return response.status == 204
    except urllib.error.HTTPError as error:
        return error.code == 204
    except (urllib.error.URLError, TimeoutError, OSError):
        return False


def internet_reachable():
    # Run both small checks in parallel: either successful endpoint is enough.
    with ThreadPoolExecutor(max_workers=len(CONNECTIVITY_PROBES)) as pool:
        return any(pool.map(probe_connectivity_url, CONNECTIVITY_PROBES))


def effective_connectivity(network_manager_state):
    # Avoid network probes in the normal/full state. Only challenge the
    # potentially false-negative "limited" result reported by NetworkManager.
    if network_manager_state == "limited" and internet_reachable():
        return "full"
    return network_manager_state


def status():
    general = table("-f", "CONNECTIVITY,WIFI", "general")[0]
    nm_connectivity = general[0].lower()
    connectivity = effective_connectivity(nm_connectivity)
    profiles = [dict(zip(("uuid", "name", "type", "device"), r))
                for r in table("-f", "UUID,NAME,TYPE,DEVICE", "connection", "show")]
    devices, vpn = [], False
    for name, kind, state, conn in table("-f", "DEVICE,TYPE,STATE,CONNECTION", "device", "status"):
        if kind in ("tun", "wireguard", "vpn") and state.startswith("connected"):
            vpn = True
        if kind not in ("ethernet", "wifi") or name.startswith(("veth", "virbr", "docker")):
            continue
        d = show("-f", "GENERAL,IP4,IP6", "device", "show", name)
        uuid = next((p["uuid"] for p in profiles if p["device"] == name), "")
        mode, servers = dns_mode(uuid) if uuid else ("auto", [])
        speed = read(f"/sys/class/net/{name}/speed")
        devices.append({
            "name": name, "type": kind, "state": state, "connection": conn, "uuid": uuid,
            "connected": state.startswith("connected"),
            "ip": first(d, "IP4.ADDRESS").split("/")[0], "gateway": first(d, "IP4.GATEWAY").replace("--", ""),
            "ip6": first(d, "IP6.ADDRESS").split("/")[0],
            "mac": first(d, "GENERAL.HWADDR"), "dns": d.get("IP4.DNS", []),
            "speed": int(speed) if speed.isdigit() else 0,
            "dnsMode": mode, "dnsServers": servers,
        })

    wifi = {}
    if any(d["type"] == "wifi" for d in devices) and general[1] == "enabled":
        saved = {p["name"]: p["uuid"] for p in profiles if p["type"] == "802-11-wireless"}
        for row in table("-f", "IN-USE,SSID,SIGNAL,SECURITY,FREQ", "device", "wifi", "list", "--rescan", "no"):
            used, ssid, signal, security, freq = row[:5]
            if not ssid:
                continue
            net = {"ssid": ssid, "signal": int(signal or 0), "security": security.replace("--", ""),
                   "active": used == "*", "uuid": saved.get(ssid, ""),
                   "band": "5 GHz" if freq[:1] == "5" else "6 GHz" if freq[:1] == "6" else "2.4 GHz"}
            old = wifi.get(ssid)
            if not old or (net["active"], net["signal"]) > (old["active"], old["signal"]):
                wifi[ssid] = net

    # The interface carrying the default route, ignoring VPN tunnels.
    primary = ""
    code, out, _ = run(["ip", "-j", "route", "show", "default"])
    if code == 0 and out.strip():
        names = {d["name"] for d in devices}
        routes = sorted((r for r in json.loads(out) if r.get("dev") in names),
                        key=lambda r: r.get("metric", 0))
        primary = routes[0]["dev"] if routes else ""
    return {"connectivity": connectivity, "nmConnectivity": nm_connectivity,
            "wifiOn": general[1] == "enabled", "vpn": vpn,
            "primary": primary, "devices": devices,
            "networks": sorted(wifi.values(), key=lambda n: (not n["active"], not n["uuid"], -n["signal"]))}


def ping_once(host, dev=None):
    args = ["ping", "-n", "-c", "1", "-W", "1"] + (["-I", dev] if dev else []) + [host]
    _, out, _ = run(args, timeout=3)
    m = re.search(r"time[=<]([\d.]+)", out)
    return float(m.group(1)) if m else None


def ping(dev, gateway):
    with ThreadPoolExecutor(2) as pool:
        gw = pool.submit(ping_once, gateway, dev) if gateway else None
        # Not bound to a device, so it follows the real route (VPN included).
        net = pool.submit(ping_once, "1.1.1.1")
        return {"gateway": gw.result() if gw else None, "internet": net.result()}


def wifi_connect(dev, ssid, security):
    password = sys.stdin.readline().rstrip("\n")
    saved = [r for r in table("-f", "UUID,NAME,TYPE", "connection", "show")
             if r[1] == ssid and r[2] == "802-11-wireless"]
    if saved and not password:
        nm("-w", "30", "connection", "up", "uuid", saved[0][0], "ifname", dev)
        return
    if "802.1X" in security:
        raise RuntimeError("Enterprise Wi-Fi is not supported here; use nmtui")
    if security and not password:
        raise RuntimeError("Password needed")
    if not security:
        nm("-w", "30", "device", "wifi", "connect", ssid, "ifname", dev)
        return
    mgmt = "sae" if "WPA3" in security and "WPA2" not in security else "wpa-psk"
    out = nm("connection", "add", "type", "wifi", "con-name", ssid, "ifname", dev,
             "ssid", ssid, "wifi-sec.key-mgmt", mgmt)
    uuid = re.search(r"\(([0-9a-f-]{36})\)", out).group(1)
    try:
        # The password goes through stdin so it never shows up in `ps`.
        nm("connection", "edit", "uuid", uuid,
           stdin=f"set 802-11-wireless-security.psk {password}\nsave persistent\nquit\n")
        nm("-w", "30", "connection", "up", "uuid", uuid)
    except RuntimeError:
        run(["nmcli", "connection", "delete", "uuid", uuid])
        raise RuntimeError("Could not connect. Check the password.")
    for old in saved:
        run(["nmcli", "connection", "delete", "uuid", old[0]])


def set_dns(uuid, dev, mode, custom):
    servers = PRESETS.get(mode, custom if mode == "custom" else [])
    try:
        parsed = [ipaddress.ip_address(s) for s in servers]
    except ValueError as e:
        raise RuntimeError(f"Not an IP address: {str(e).split(chr(39))[1]}")
    if mode == "custom" and not parsed:
        raise RuntimeError("Enter at least one DNS server")
    methods = show("-f", "ipv4.method,ipv6.method", "connection", "show", "uuid", uuid)
    args = ["connection", "modify", "uuid", uuid]
    for fam, version in (("ipv4", 4), ("ipv6", 6)):
        if first(methods, f"{fam}.method") in ("disabled", "ignore"):
            continue
        args += [f"{fam}.dns", " ".join(str(a) for a in parsed if a.version == version),
                 f"{fam}.ignore-auto-dns", "no" if mode == "auto" else "yes"]
    nm(*args)
    nm("device", "reapply", dev)


def main(argv):
    cmd, a = argv[0], argv[1:]
    if cmd == "status":
        return status()
    if cmd == "ping":
        return ping(a[0], a[1] if len(a) > 1 else "")
    if cmd == "device":
        if a[0] == "up":
            restore(a[1])
            nm("-w", "30", "device", "connect", a[1])
        else:
            device_down(a[1])
    elif cmd == "wifi":
        wifi_radio(a[0] == "on")
    elif cmd == "reconcile":
        return reconcile()
    elif cmd == "rescan":
        nm("device", "wifi", "rescan")
    elif cmd == "wifi-connect":
        wifi_connect(*a)
        # Choosing a network again lets it reconnect at boot.
        for uuid, device in table("-f", "UUID,DEVICE", "connection", "show"):
            if device == a[0]:
                restore(a[0], uuid)
    elif cmd == "forget":
        nm("connection", "delete", "uuid", a[0])
    elif cmd == "dns":
        set_dns(a[0], a[1], a[2], a[3:])
    else:
        raise RuntimeError(f"Unknown command {cmd}")
    return {"ok": True}


if __name__ == "__main__":
    try:
        print(json.dumps(main(sys.argv[1:])))
    except Exception as e:
        print(json.dumps({"error": str(e)}))
        sys.exit(1)
