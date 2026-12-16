#!/usr/bin/env python3
"""VPN backend for the Quickshell VPN card (NetworkManager, OpenVPN, WireGuard).

tick | status | probe IFACE [GATEWAY] | geo IFACE [TUNNEL-IP] |
connect UUID (optional "user\\npassword" on stdin) | disconnect |
import PATH | remove UUID |
set killswitch off|auto|always | set lan|dns|reconnect|autoconnect yes|no |
split mode off|exclude|include | split add|del CIDR |
app add NAME COMMAND | app del ID

Everything the user chose is kept in ~/.local/state/quickshell/vpn.json, so
it survives a reboot. Firewall and routing work is done by the root helper
(vpn-fw), which is only called when the wanted configuration changes.
"""
import contextlib, fcntl, hashlib, ipaddress, json, os, re, shutil, socket
import subprocess, sys, tempfile, threading, time, traceback
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

ENV = dict(os.environ, LC_ALL="C")
STATE_HOME = Path(os.environ.get("XDG_STATE_HOME") or Path.home() / ".local/state")
STATE = STATE_HOME / "quickshell/vpn.json"
SYSFS = Path(os.environ.get("VPN_SYSFS", "/sys/class/net"))
HELPER = os.environ.get("QS_VPN_HELPER", "/usr/local/lib/quickshell/vpn-fw")
OVPN = "org.freedesktop.NetworkManager.openvpn"
SLICE = "qsvpn-bypass.slice"
HELPER_VERSION = 2   # the first helper that knows the guard, the forced default route and IPv6 exclusion
TUNNEL_DEV = re.compile(r"^(tun|tap|wg|ppp|nordlynx|proton|tailscale|zt|utun)")

DEFAULTS = {"killswitch": "auto", "lan": True, "dns": True, "reconnect": True,
            "autoconnect": False, "split": "off", "probe": "1.1.1.1"}
BOOLS = ("lan", "dns", "reconnect", "autoconnect")

GEO = [
    ("https://ipwho.is/", lambda d: d.get("success") is not False and {
        "ip": d.get("ip", ""), "cc": d.get("country_code", ""), "country": d.get("country", ""),
        "city": d.get("city", ""), "isp": (d.get("connection") or {}).get("isp", "")}),
    ("https://ipinfo.io/json", lambda d: d.get("ip") and {
        "ip": d["ip"], "cc": d.get("country", ""), "country": "",
        "city": d.get("city", ""), "isp": re.sub(r"^AS\d+\s+", "", d.get("org", ""))}),
    ("http://ip-api.com/json/?fields=status,country,countryCode,city,isp,query", lambda d: d.get("status") == "success" and {
        "ip": d.get("query", ""), "cc": d.get("countryCode", ""), "country": d.get("country", ""),
        "city": d.get("city", ""), "isp": d.get("isp", "")}),
    ("https://api.country.is/", lambda d: d.get("ip") and {
        "ip": d["ip"], "cc": d.get("country", ""), "country": "", "city": "", "isp": ""}),
    ("https://ipapi.co/json/", lambda d: d.get("ip") and not d.get("error") and {
        "ip": d["ip"], "cc": d.get("country_code", ""), "country": d.get("country_name", ""),
        "city": d.get("city", ""), "isp": d.get("org", "")}),
]


# ---------------------------------------------------------------- plumbing

def run(args, stdin=None, timeout=45):
    try:
        p = subprocess.run(args, input=stdin, capture_output=True, text=True,
                           env=ENV, timeout=timeout)
        return p.returncode, p.stdout, p.stderr.strip()
    except FileNotFoundError:
        return 127, "", f"{args[0]} is not installed"
    except subprocess.TimeoutExpired:
        return 124, "", "Timed out"


class VpnError(RuntimeError):
    """An error with a short message for the card's headline and, apart from
    it, whatever log lines help to find the cause."""

    def __init__(self, message, detail=""):
        super().__init__(message)
        self.detail = detail


def nm(*args, **kw):
    code, out, err = run(["nmcli", *args], **kw)
    if code != 0:
        lines = (err or out.strip() or "nmcli failed").splitlines()
        raise VpnError(lines[-1], "\n".join(lines[:-1][-6:]))
    return out


def fields(line):
    return [re.sub(r"\\(.)", r"\1", f) for f in re.split(r"(?<!\\):", line)]


def table(*args):
    return [fields(l) for l in nm("-t", *args).splitlines() if l]


def show(*args):
    out = {}
    for line in nm("-t", *args).splitlines():
        key, _, value = line.partition(":")
        out.setdefault(re.sub(r"\[\d+\]$", "", key), []).append(re.sub(r"\\(.)", r"\1", value))
    return out


def first(d, key):
    return (d.get(key) or [""])[0]


def read(path):
    try:
        return Path(path).read_text().strip()
    except OSError:
        return ""


def load():
    try:
        s = json.loads(STATE.read_text())
        if not isinstance(s, dict):
            s = {}
    except (OSError, ValueError):
        s = {}
    st = s.setdefault("settings", {})
    for k, v in DEFAULTS.items():
        st.setdefault(k, v)
    for k, v in (("rules", []), ("domains", []), ("domainIps", {}), ("apps", []), ("profiles", {}), ("wanted", ""), ("last", ""),
                 ("applied", ""), ("since", {}), ("geo", {}), ("tried", 0), ("fails", 0),
                 ("gaveUp", False), ("fwError", ""), ("fwTry", 0), ("ksOn", False),
                 ("everApplied", False), ("connMode", "off"), ("boot", ""), ("learnTry", 0), ("fixed", ""),
                 ("warnings", [])):
        s.setdefault(k, v)
    return s


def save(s):
    STATE.parent.mkdir(parents=True, exist_ok=True)
    tmp = STATE.with_suffix(".tmp")
    tmp.write_text(json.dumps(s))
    tmp.replace(STATE)


@contextlib.contextmanager
def locked():
    """Read, change and write the state with nobody else in between."""
    STATE.parent.mkdir(parents=True, exist_ok=True)
    with open(STATE.with_suffix(".lock"), "w") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)
        s = load()
        yield s
        save(s)


# ---------------------------------------------------------------- profiles

def parse_data(text):
    """`key = value, key = value` as NetworkManager prints vpn.data."""
    out = {}
    for part in re.split(r",\s+(?=[A-Za-z0-9_-]+\s=\s)", text.strip()):
        k, _, v = part.partition(" = ")
        if k.strip():
            out[k.strip()] = v.strip()
    return out


def ovpn_endpoints(data):
    port = data.get("port") or "1194"
    proto = "tcp" if data.get("proto-tcp") == "yes" else "udp"
    out = []
    for remote in re.split(r",\s*", data.get("remote", "")):
        bits = remote.strip().split(":")
        if not bits[0]:
            continue
        out.append({"host": bits[0],
                    "port": int(bits[1]) if len(bits) > 1 and bits[1].isdigit() else int(port),
                    "proto": bits[2] if len(bits) > 2 and bits[2] in ("tcp", "udp") else proto})
    return out[:8]


def config_endpoints(text, kind):
    """Server addresses written in an imported .ovpn or WireGuard .conf."""
    out = []
    if kind == "wireguard":
        for m in re.finditer(r"^\s*Endpoint\s*=\s*(\S+)", text, re.M | re.I):
            host, _, port = m.group(1).strip().rpartition(":")
            if host and port.isdigit():
                out.append({"host": host.strip("[]"), "port": int(port), "proto": "udp"})
    else:
        proto = (re.search(r"^\s*proto\s+(tcp|udp)", text, re.M | re.I) or [None, "udp"])[1].lower()
        for m in re.finditer(r"^\s*remote\s+(\S+)(?:\s+(\d+))?(?:\s+(tcp|udp))?", text, re.M | re.I):
            out.append({"host": m.group(1), "port": int(m.group(2) or 1194),
                        "proto": (m.group(3) or proto).lower()})
    return out[:8]


def resolve(host):
    try:
        return str(ipaddress.ip_address(host)), True
    except ValueError:
        pass
    try:
        found = {r[4][0] for r in socket.getaddrinfo(host, None, proto=socket.IPPROTO_UDP)}
        return sorted(found)[:8], False
    except OSError:
        return [], False


def endpoint_ips(e):
    ips, single = resolve(e["host"])
    if single:
        return [ips]
    return ips or e.get("ips", [])


def merge_endpoints(fresh, old):
    cache = {(e["host"], e["port"]): e.get("ips", []) for e in old}
    return [dict(e, ips=cache.get((e["host"], e["port"]), [])) for e in fresh]


def scan_profiles(s):
    out, seen = [], set()
    for uuid, name, kind in table("-f", "UUID,NAME,TYPE", "connection", "show"):
        if kind not in ("vpn", "wireguard"):
            continue
        d = show("-f", "connection.interface-name,vpn.service-type,vpn.data",
                 "connection", "show", "uuid", uuid)
        if kind == "vpn" and first(d, "vpn.service-type") != OVPN:
            continue
        seen.add(uuid)
        meta = s["profiles"].setdefault(uuid, {})
        data = parse_data(first(d, "vpn.data")) if kind == "vpn" else {}
        if kind == "vpn":
            meta["endpoints"] = merge_endpoints(ovpn_endpoints(data), meta.get("endpoints", []))
        eps = meta.get("endpoints", [])
        out.append({
            "uuid": uuid, "name": name,
            "type": "openvpn" if kind == "vpn" else "wireguard",
            "needsAuth": "password" in data.get("connection-type", "") and not meta.get("authSaved"),
            "endpoint": f'{eps[0]["host"]}:{eps[0]["port"]}' if eps else "",
            "cc": meta.get("cc", ""), "country": meta.get("country", ""), "city": meta.get("city", ""),
        })
    for stale in set(s["profiles"]) - seen:
        del s["profiles"][stale]
    return out


def scan_active():
    out = {}
    for uuid, kind, state in table("-f", "UUID,TYPE,STATE", "connection", "show", "--active"):
        if kind not in ("vpn", "wireguard"):
            continue
        d = show("-f", "GENERAL.IP-IFACE,GENERAL.DEVICES,IP4.ADDRESS,IP4.GATEWAY,IP6.ADDRESS",
                 "connection", "show", "uuid", uuid)
        out[uuid] = {
            "state": "connected" if state == "activated" else "connecting",
            "iface": first(d, "GENERAL.IP-IFACE") or first(d, "GENERAL.DEVICES"),
            "ip": first(d, "IP4.ADDRESS").split("/")[0],
            "gateway": first(d, "IP4.GATEWAY").replace("--", ""),
            # A global IPv6 address on the tunnel; link-local ones do not count.
            "ip6": any(a and not a.lower().startswith("fe80") for a in d.get("IP6.ADDRESS", [])),
        }
    return out


def plugins():
    return {"openvpn": any(Path(p).exists() for p in (
                "/usr/lib/NetworkManager/VPN/nm-openvpn-service.name",
                "/etc/NetworkManager/VPN/nm-openvpn-service.name",
                "/usr/lib64/NetworkManager/VPN/nm-openvpn-service.name")),
            "wireguard": True}


# ------------------------------------------------------------ split domains

DOMAIN_TTL = 300        # seconds before a site's addresses are looked up again
HOST = re.compile(r"^(?=.{1,253}$)(?:[a-z0-9_](?:[a-z0-9_-]{0,61}[a-z0-9_])?\.)+[a-z0-9-]{2,63}$")


def clean_domain(value):
    """`https://www.Example.com/page` -> `www.example.com`, or "" if it is no site name."""
    v = re.sub(r"^[a-z][a-z0-9+.-]*://", "", value.strip().lower())
    v = re.split(r"[/?#]", v, maxsplit=1)[0].rsplit("@", 1)[-1]
    v = re.sub(r":\d+$", "", v)
    v = v.removeprefix("*.").strip(".")
    try:
        v = v.encode("idna").decode("ascii")
    except UnicodeError:
        return ""
    return "" if re.fullmatch(r"[\d.]+", v) or not HOST.match(v) else v


def lookup(name):
    """The addresses of a site as /32 and /128 networks."""
    out = set()
    try:
        found = socket.getaddrinfo(name, None, type=socket.SOCK_STREAM)
    except OSError:
        return []
    for r in found:
        try:
            ip = ipaddress.ip_address(r[4][0].split("%")[0])
        except ValueError:
            continue
        if ip.is_loopback or ip.is_unspecified or ip.is_multicast or ip.is_link_local:
            continue
        out.add(f"{ip}/{32 if ip.version == 4 else 128}")
    return sorted(out)[:16]


def refresh_domains(s, force=False):
    """Look the saved sites up again when their addresses are old. A lookup
    that fails keeps the addresses found before and is tried again soon."""
    names, cache, now = s["domains"], s["domainIps"], time.time()
    for gone in set(cache) - set(names):
        del cache[gone]
    due = [n for n in names if force or now - cache.get(n, {}).get("t", 0) >= DOMAIN_TTL]
    if not due:
        return
    found = {}
    threads = [threading.Thread(target=lambda n=n: found.__setitem__(n, lookup(n)), daemon=True)
               for n in due]
    for t in threads:
        t.start()
    deadline = time.time() + 5
    for t in threads:
        t.join(max(0.1, deadline - time.time()))
    for n in due:
        ips = found.get(n) or []
        old = cache.get(n, {}).get("ips", [])
        cache[n] = {"ips": ips or old, "t": now if ips else now - DOMAIN_TTL + 30}


def has_split(s):
    return bool(s.get("rules") or s.get("domains"))


def split_networks(s):
    """The networks typed in plus the addresses of the saved sites."""
    out = list(s.get("rules", []))
    for n in s.get("domains", []):
        out += s.get("domainIps", {}).get(n, {}).get("ips", [])
    return list(dict.fromkeys(out))[:256]


# ------------------------------------------------------- firewall and routes

def physical_default(skip, family=4):
    """Gateway and device of the best default route that is not a tunnel."""
    code, out, _ = run(["ip", "-j", f"-{family}", "route", "show", "default"])
    try:
        routes = json.loads(out) if code == 0 and out.strip() else []
    except ValueError:
        routes = []
    for r in sorted(routes, key=lambda r: r.get("metric", 0)):
        dev = r.get("dev", "")
        if dev and dev not in skip and not TUNNEL_DEV.match(dev):
            return r.get("gateway", ""), dev
    return "", ""


PROBES = ("1.1.1.1", "9.9.9.9")


def leaks(iface):
    """True when ordinary internet addresses would not leave through the
    tunnel `iface`, which means it does not carry the default route."""
    for target in PROBES:
        code, out, _ = run(["ip", "-j", "route", "get", target], timeout=3)
        try:
            dev = json.loads(out)[0].get("dev", "") if code == 0 else ""
        except (ValueError, IndexError, AttributeError, TypeError):
            dev = ""
        if dev == iface:
            return False
    return True


def update_fixed(s, act):
    """Decide, once per tunnel, whether the helper has to put the default
    route onto it. The decision sticks until the tunnel is gone: once the
    helper has added its routes the probe would say "no leak" and the
    routes would flap in and out."""
    current = next((u for u, a in act.items() if a.get("state") == "connected"), "")
    iface = act[current].get("iface", "") if current else ""
    mode = s["settings"]["split"] if has_split(s) else "off"
    if not iface or mode == "include":
        s["fixed"] = ""
    elif s.get("fixed") != iface and leaks(iface):
        s["fixed"] = iface


def ensure_slice():
    unit = Path.home() / ".config/systemd/user" / SLICE
    if not unit.exists():
        unit.parent.mkdir(parents=True, exist_ok=True)
        unit.write_text("[Unit]\nDescription=Quickshell apps outside the VPN\n\n[Slice]\n")
        run(["systemctl", "--user", "daemon-reload"])
    run(["systemctl", "--user", "start", SLICE])


def bypass_path():
    code, out, _ = run(["systemctl", "--user", "show", "-p", "ControlGroup", "--value", SLICE])
    return out.strip().strip("/") if code == 0 else ""


def desired(s, act, profs):
    """What the firewall and routing should look like right now."""
    st = s["settings"]
    current = next(iter(act), "")
    iface = act[current]["iface"] if current else ""
    mode = st["killswitch"]
    ks_on = mode == "always" or (mode == "auto" and bool(s["wanted"]))
    if mode == "always":
        uuids = [p["uuid"] for p in profs]
    else:
        uuids = [u for u in (current, s["wanted"]) if u]
    ips = sorted({ip for u in uuids for e in s["profiles"].get(u, {}).get("endpoints", [])
                  for ip in e.get("ips", [])})
    split = st["split"] if has_split(s) else "off"
    path = bypass_path() if s["apps"] else ""
    connected = bool(current) and act[current].get("state") == "connected"
    full = connected and bool(iface) and split != "include"
    cidrs = split_networks(s) if split != "off" else []
    fixed = bool(full and s.get("fixed") == iface and ips)
    gw, dev = ("", "")
    if split == "exclude" or path or fixed:
        gw, dev = physical_default({iface})
    gw6, dev6 = ("", "")
    if (split == "exclude" and any(":" in c for c in cidrs)) or fixed:
        gw6, dev6 = physical_default({iface}, 6)
    exclude = split == "exclude"
    return {
        "ks": {"on": ks_on, "iface": iface, "endpoints": ips, "lan": bool(st["lan"]),
               "dns": bool(st["dns"]), "persist": mode == "always"},
        "split": {"mode": split, "cidrs": cidrs,
                  "iface": iface if split == "include" else "",
                  "gw": gw if exclude else "", "dev": dev if exclude else "",
                  "gw6": gw6 if exclude else "", "dev6": dev6 if exclude else ""},
        "bypass": {"on": bool(path and dev), "path": path, "gw": gw, "dev": dev},
        # Whole system through the tunnel: no IPv6 or plain DNS side doors
        # while it is up, and, if it does not carry the default route, the
        # helper puts it there.
        "guard": {"on": full, "iface": iface if full else "",
                  "v6": bool(full and act[current].get("ip6")), "dns": bool(st["dns"])},
        "fix": {"on": fixed, "iface": iface if fixed else "", "gw": gw if fixed else "",
                "dev": dev if fixed else "", "gw6": gw6 if fixed else "",
                "dev6": dev6 if fixed else ""},
    }


def is_empty(cfg):
    sp = cfg["split"]
    if cfg["ks"]["on"] or cfg["bypass"]["on"] or cfg["guard"]["on"] or cfg["fix"]["on"]:
        return False
    return not ((sp["mode"] == "exclude" and sp["dev"] and sp["cidrs"])
                or (sp["mode"] == "include" and sp["iface"] and sp["cidrs"]))


def helper(*args, payload=None):
    code, out, err = run(["sudo", "-n", HELPER, *args],
                         stdin=json.dumps(payload) if payload is not None else None, timeout=25)
    try:
        d = json.loads(out) if out.strip() else {}
    except ValueError:
        d = {}
    if code == 0 and not d.get("error"):
        return d
    if not Path(HELPER).exists():
        raise RuntimeError("The firewall helper is not installed")
    if "password" in err or "sudo" in err:
        raise RuntimeError("The firewall helper is not allowed to run (see install-vpn-helper.sh)")
    raise RuntimeError(d.get("error") or err or "The firewall helper failed")


def sync(s, act, profs, force=False):
    """Bring the firewall and routes in line with the wanted state. Only
    calls the helper when something changed."""
    cfg = desired(s, act, profs)
    digest = hashlib.sha1(json.dumps(cfg, sort_keys=True).encode()).hexdigest()
    if force:
        s["applied"] = ""
    if digest == s["applied"]:
        return
    if is_empty(cfg) and not s["everApplied"]:
        s["applied"], s["ksOn"], s["fwError"] = digest, False, ""
        return
    now = time.time()
    if s["fwError"] and not force and now - s["fwTry"] < 60:
        return
    s["fwTry"] = now
    try:
        result = helper("clear") if is_empty(cfg) else helper("apply", payload=cfg)
        s.update(applied=digest, fwError="", everApplied=not is_empty(cfg),
                 ksOn=cfg["ks"]["on"], warnings=result.get("warnings", []))
        if (cfg["guard"]["on"] or cfg["fix"]["on"]) and result.get("version", 1) < HELPER_VERSION:
            # An old helper drops the settings it does not know without a word,
            # so the system would look protected while it is not.
            s["fwError"] = ("The firewall helper is out of date, so the whole-system tunnel is not "
                            "enforced. Run install-vpn-helper.sh again")
    except RuntimeError as e:
        s["fwError"] = str(e)
        s["ksOn"] = False


def learn_endpoints(s, uuid, iface):
    """A WireGuard profile made elsewhere has no known server address. Ask the
    helper once the tunnel is up, so the kill switch can let it reconnect."""
    meta = s["profiles"].get(uuid)
    if meta is None or meta.get("endpoints") or time.time() - s["learnTry"] < 60 or not iface:
        return
    s["learnTry"] = time.time()
    try:
        found = helper("endpoints", iface).get("endpoints", [])
    except RuntimeError:
        return
    meta["endpoints"] = [{"host": e["ip"], "port": e["port"], "proto": "udp", "ips": [e["ip"]]}
                         for e in found]


# ----------------------------------------------------------------- status

def counters(iface):
    base = SYSFS / iface / "statistics"
    rx, tx = read(base / "rx_bytes"), read(base / "tx_bytes")
    return (int(rx), int(tx)) if rx.isdigit() and tx.isdigit() else (0, 0)


def snapshot(s, force=False):
    profs = scan_profiles(s)
    act = scan_active()
    current = next((u for u, a in act.items() if a["state"] == "connected"), "") or next(iter(act), "")
    info = act.get(current, {})
    now = time.time()
    if info.get("state") == "connected":
        if s["since"].get("uuid") != current:
            s["since"] = {"uuid": current, "t": now}
            s["fails"], s["gaveUp"] = 0, False
    elif not current:
        s["since"] = {}
    if info.get("state") != "connected" and s["geo"]:
        s["geo"] = {}       # a tunnel being made or lost has a new exit when it is back
    if current:
        learn_endpoints(s, current, info.get("iface", ""))
    if s["apps"] and not bypass_path():
        ensure_slice()
    if s["domains"] or s["domainIps"]:
        refresh_domains(s)
    update_fixed(s, act)
    sync(s, act, profs, force)
    return profs, act, current, info


def build_status(s, profs, act, current, info):
    st = s["settings"]
    state = info.get("state", "off") if current else ("dropped" if s["wanted"] else "off")
    mode_now = st["split"] if has_split(s) else "off"
    rx, tx = counters(info.get("iface", "")) if current else (0, 0)
    return {
        "state": state, "active": current, "wanted": s["wanted"], "last": s["last"],
        "iface": info.get("iface", ""), "ip": info.get("ip", ""), "gateway": info.get("gateway", ""),
        "since": s["since"].get("t", 0) if s["since"].get("uuid") == current else 0,
        "profiles": profs, "settings": st, "rules": s["rules"], "apps": s["apps"],
        "domains": [{"name": n, "ips": len(s["domainIps"].get(n, {}).get("ips", []))}
                    for n in s["domains"]],
        "geo": s["geo"] if current and s["geo"].get("uuid") == current
        and s["geo"].get("tun", "") in ("", info.get("ip", "")) else {},
        "plugins": plugins(), "helper": Path(HELPER).exists(),
        "fwError": s["fwError"], "warnings": s["warnings"], "killArmed": s["ksOn"],
        "blocking": bool(s["ksOn"] and state != "connected" and mode_now != "include"),
        "reconnecting": bool(s["wanted"] and not current and st["reconnect"] and not s["gaveUp"]),
        "gaveUp": s["gaveUp"],
        "tunnel": {"guarded": bool(current and state == "connected" and mode_now != "include"),
                   "forced": bool(s.get("fixed")), "v6": bool(info.get("ip6"))},
        "reconnectNeeded": bool(current and "include" in (s["connMode"], mode_now)
                                and s["connMode"] != mode_now),
        "rx": rx, "tx": tx, "now": time.time(),
    }


def cmd_status(force=False):
    with locked() as s:
        return build_status(s, *snapshot(s, force))


def cmd_tick():
    with locked() as s:
        boot = read("/proc/sys/kernel/random/boot_id")
        if s["boot"] != boot:
            # First run since the computer started: nothing is connected yet.
            s.update(boot=boot, applied="", tried=0, fails=0, gaveUp=False,
                     wanted=s["last"] if s["settings"]["autoconnect"] else "")
        profs, act, current, info = snapshot(s)
        due = 5 * 2 ** min(s["fails"], 4)
        if (s["wanted"] and not current and s["settings"]["reconnect"] and not s["gaveUp"]
                and any(p["uuid"] == s["wanted"] for p in profs) and time.time() - s["tried"] >= due):
            s["tried"] = time.time()
            subprocess.Popen([sys.executable, os.path.abspath(__file__), "reconnect"],
                             stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL,
                             stderr=subprocess.DEVNULL, start_new_session=True)
        return build_status(s, profs, act, current, info)


# ---------------------------------------------------------------- actions

def ping_once(host, dev=None):
    args = ["ping", "-n", "-c", "1", "-W", "1"] + (["-I", dev] if dev else []) + [host]
    _, out, _ = run(args, timeout=3)
    m = re.search(r"time[=<]([\d.]+)", out)
    return float(m.group(1)) if m else None


def cmd_probe(dev, gateway=""):
    target = load()["settings"]["probe"]
    rx, tx = counters(dev) if dev else (0, 0)
    ms = None
    if dev:
        with ThreadPoolExecutor(2) as pool:
            jobs = [pool.submit(ping_once, target, dev)]
            if gateway:
                jobs.append(pool.submit(ping_once, gateway, dev))
            results = [j.result() for j in jobs]
        ms = next((r for r in results if r is not None), None)
    return {"ms": ms, "rx": rx, "tx": tx, "t": time.time()}


def clean_cc(cc):
    """A two letter ISO country code, or "" when the service gave something else."""
    cc = str(cc or "").strip().upper()
    cc = {"UK": "GB"}.get(cc, cc)
    return cc if re.fullmatch(r"[A-Z]{2}", cc) and cc not in ("XX", "ZZ", "T1") else ""


def ask_geo(dev, url, parse):
    code, out, _ = run(["curl", "-sS", "-m", "6", *(["--interface", dev] if dev else []), url], timeout=9)
    if code != 0:
        return None
    try:
        found = parse(json.loads(out))
    except (ValueError, AttributeError, TypeError):
        return None
    if not found or not found.get("ip"):
        return None
    found = dict(found, cc=clean_cc(found.get("cc")))
    return found if found["cc"] else None


def geo_lookup(dev):
    """Ask every service through the tunnel and let them vote. Address
    databases disagree about VPN addresses, so one service alone is often
    wrong; the country most of them agree on wins (ties go to the service
    listed first). Answers for another address than the first one's (a
    pool that changed its mind between two requests) do not count."""
    with ThreadPoolExecutor(len(GEO)) as pool:
        answers = [a for a in pool.map(lambda g: ask_geo(dev, *g), GEO) if a]
    if not answers:
        return None
    ip = answers[0]["ip"]
    answers = [a for a in answers if a["ip"] == ip]
    votes = {}
    for a in answers:
        votes[a["cc"]] = votes.get(a["cc"], 0) + 1
    cc = max(votes, key=lambda c: (votes[c], -next(i for i, a in enumerate(answers) if a["cc"] == c)))
    agreeing = [a for a in answers if a["cc"] == cc]
    found = dict(agreeing[0])
    for key in ("country", "city", "isp"):
        found[key] = next((a[key] for a in agreeing if a.get(key)), "")
    found["votes"] = f"{len(agreeing)}/{len(answers)}"
    return found


def cmd_geo(dev, tun=""):
    # Remember which tunnel the question is about: if the server is changed
    # while the services answer, the answer belongs to the old one.
    with locked() as s:
        uuid = s["since"].get("uuid", "")
    found = geo_lookup(dev)
    if not found:
        raise RuntimeError("Could not look up the exit location")
    with locked() as s:
        s["geo"] = dict(found, uuid=uuid, tun=tun, at=time.time())
        meta = s["profiles"].get(uuid)
        if meta is not None and uuid == s["since"].get("uuid", "") and found["cc"]:
            meta.update(cc=found["cc"], country=found["country"] or found["cc"], city=found["city"])
    return {"ok": True, "geo": found}


def store_credentials(uuid, user, password):
    """Keep the login in the NetworkManager profile (password-flags=0 means
    NetworkManager itself stores the password, root-only). The card only
    counts it as saved once a connection with it has worked."""
    nm("connection", "modify", "uuid", uuid, "+vpn.data", "username=" + user,
       "+vpn.data", "password-flags=0", "vpn.secrets", "password=" + password)


def read_credentials(stream=None):
    """`user` and `password`, one per line, from stdin. Reads exactly two
    lines, so it never waits for the sender to close the pipe."""
    stream = stream if stream is not None else sys.stdin
    try:
        if stream is None or stream.isatty():
            return None
        user = stream.readline().rstrip("\r\n")
        password = stream.readline().rstrip("\r\n") if user else ""
    except (OSError, ValueError):
        return None
    return (user, password) if user and password else None


FAILURE_LINE = re.compile(
    r"AUTH_FAILED|auth-failure|Options error|Unrecognized option|Cannot open|cannot load|"
    r"TLS Error|TLS handshake failed|Cannot resolve|Exiting due to fatal error|"
    r"certificate|private key|Decrypt error|cipher|ERROR:", re.I)
AUTH_FAILURE = re.compile(r"AUTH_FAILED|auth-failure|authentication failed|password", re.I)


def failure_lines(limit=6):
    """The lines OpenVPN gave NetworkManager's log about why it failed.
    NetworkManager itself only says that the activation failed."""
    code, out, _ = run(["journalctl", "-t", "nm-openvpn", "-t", "NetworkManager",
                        "--since=-2min", "-n", "400", "--no-pager"], timeout=6)
    if code != 0:
        return []
    lines = [l for l in out.splitlines()
             if ("openvpn" in l.lower() or "vpn[" in l.lower()) and FAILURE_LINE.search(l)]
    return [l.split("]: ", 1)[-1].strip()[:200] for l in lines[-limit:]]


def failure_hint():
    lines = failure_lines(1)
    return lines[0][:160] if lines else ""


def failure_detail(prof, lines):
    """What the card shows under a failed connection."""
    out = [f"Server: {prof['name']} ({prof['type']})"]
    if prof.get("endpoint"):
        out.append(f"Address: {prof['endpoint']}")
    if lines:
        out += ["", "From the NetworkManager log:"] + lines
    elif prof["type"] == "openvpn":
        out += ["", "The log has nothing from OpenVPN. See: journalctl -u NetworkManager -e"]
    return "\n".join(out)


def prepare_split(uuid, kind, mode, forced=False):
    """Make the profile a full tunnel (the default route and the DNS servers
    of the VPN win over everything else), unless the user chose "Only the
    VPN", where the tunnel stays off the default route. Imported .ovpn files
    often leave `never-default` on, which would tunnel only the VPN's own
    network. Returns True for include mode."""
    include = mode == "include"
    never = "yes" if include else "no"
    nm("connection", "modify", "uuid", uuid, "ipv4.never-default", never, "ipv6.never-default", never)
    for prop in ("ipv4.dns-priority", "ipv6.dns-priority"):
        try:
            # Negative: only this connection's DNS servers answer, so names are
            # not asked of the local network behind the VPN's back.
            nm("connection", "modify", "uuid", uuid, prop, "0" if include else "-100")
        except RuntimeError:
            pass  # a NetworkManager without that property
    if kind == "wireguard":
        try:
            nm("connection", "modify", "uuid", uuid, "wireguard.ip4-auto-default-route",
               "no" if include else "default")
        except RuntimeError:
            pass  # older NetworkManager has no such property
    return include


def cmd_connect(uuid, creds=None, quiet=False):
    with locked() as s:
        profs = scan_profiles(s)
        prof = next((p for p in profs if p["uuid"] == uuid), None)
        if prof is None:
            raise RuntimeError("That server no longer exists")
        mode = s["settings"]["split"] if has_split(s) else "off"
        forced = bool(s["profiles"].get(uuid, {}).get("forced"))
        s.update(wanted=uuid, last=uuid, tried=time.time())
        if not quiet:
            s.update(fails=0, gaveUp=False)
        for e in s["profiles"].setdefault(uuid, {}).get("endpoints", []):
            e["ips"] = endpoint_ips(e)   # resolved now, before the firewall closes
    try:
        if creds and creds[0] and creds[1]:
            store_credentials(uuid, *creds)
        elif prof["needsAuth"] and not creds:
            raise RuntimeError("This server needs a user name and password")
        forced = prepare_split(uuid, prof["type"], mode, forced)
        with locked() as s:
            s["profiles"].setdefault(uuid, {})["forced"] = forced
        for other in scan_active():
            if other != uuid:
                run(["nmcli", "connection", "down", "uuid", other])
        with locked() as s:
            profs, act, *_ = snapshot(s, force=True)   # kill switch first
        nm("-w", "45", "connection", "up", "uuid", uuid, timeout=60)
    except RuntimeError as e:
        lines = failure_lines() if prof["type"] == "openvpn" else []
        hint = lines[-1][:160] if lines else ""
        with locked() as s:
            if quiet:
                s["fails"] += 1
                s["gaveUp"] = s["fails"] >= 5
            else:
                s["wanted"] = ""
            if hint and AUTH_FAILURE.search(hint):
                # Wrong login: ask for it again next time.
                s["profiles"].setdefault(uuid, {})["authSaved"] = False
            snapshot(s, force=True)
        raise VpnError(f"{e} ({hint})" if hint else str(e),
                       failure_detail(prof, lines) + ("\n\n" + e.detail if getattr(e, "detail", "") else ""))
    with locked() as s:
        if creds and creds[0] and creds[1]:
            s["profiles"].setdefault(uuid, {})["authSaved"] = True
        s.update(connMode=mode, fails=0, gaveUp=False)
        snapshot(s, force=True)
    return {"ok": True}


def cmd_disconnect():
    with locked() as s:
        s.update(wanted="", fails=0, gaveUp=False)
    for uuid in scan_active():
        run(["nmcli", "connection", "down", "uuid", uuid])
    with locked() as s:
        snapshot(s, force=True)
    return {"ok": True}


def embedded_login(text, base):
    """The user name and password written in an .ovpn: either an inline
    <auth-user-pass> block or the file named by `auth-user-pass FILE`."""
    block = re.search(r"<auth-user-pass>\s*(.*?)\s*</auth-user-pass>", text, re.S | re.I)
    if block:
        lines = [l.strip() for l in block.group(1).splitlines() if l.strip()]
    else:
        m = re.search(r"""^\s*auth-user-pass\s+(?:"([^"]+)"|'([^']+)'|(\S+))""", text, re.M | re.I)
        name = next((g for g in (m.groups() if m else ()) if g), "")
        if not name or name == "stdin":
            return None
        f = Path(name).expanduser()
        f = f if f.is_absolute() else Path(base) / f
        try:
            if not f.is_file() or f.stat().st_size > 4096:
                return None
            lines = f.read_text(errors="replace").splitlines()
        except OSError:
            return None
    if len(lines) < 2 or not lines[0] or not lines[1]:
        return None
    return lines[0].rstrip("\r"), lines[1].rstrip("\r")


def ensure_password_type(uuid):
    """NetworkManager only reads a stored login when the profile says it uses
    one. An .ovpn that carries its login inline may be imported without that."""
    data = parse_data(first(show("-f", "vpn.data", "connection", "show", "uuid", uuid), "vpn.data"))
    kind = data.get("connection-type", "")
    if "password" in kind:
        return
    nm("connection", "modify", "uuid", uuid, "+vpn.data",
       "connection-type=" + ("password-tls" if kind == "tls" else "password"))


def cmd_import(path):
    p = Path(path).expanduser()
    if not p.is_file() or p.stat().st_size > 2_000_000:
        raise RuntimeError("Choose a .ovpn or WireGuard .conf file")
    text = p.read_text(errors="replace")
    kind = "wireguard" if re.search(r"^\s*\[Interface\]", text, re.M | re.I) else "openvpn"
    if kind == "openvpn" and not plugins()["openvpn"]:
        raise RuntimeError("Install networkmanager-openvpn first")
    where = f"File: {p}\nType: {kind}"
    try:
        if kind == "wireguard":
            # The interface takes its name from the file, so keep it short and clean.
            name = re.sub(r"[^A-Za-z0-9_=+.-]", "-", p.stem)[:15] or "wg-vpn"
            with tempfile.TemporaryDirectory() as tmp:
                copy = Path(tmp) / f"{name}.conf"
                shutil.copyfile(p, copy)
                os.chmod(copy, 0o600)
                out = nm("connection", "import", "type", "wireguard", "file", str(copy))
        else:
            out = nm("connection", "import", "type", "openvpn", "file", str(p))
    except VpnError as e:
        raise VpnError(str(e), where + ("\n\n" + e.detail if e.detail else ""))
    m = re.search(r"\(([0-9a-f-]{36})\)", out)
    if not m:
        raise VpnError("NetworkManager did not accept that file",
                       where + "\n\nnmcli said:\n" + (out.strip() or "(nothing)"))
    uuid = m.group(1)
    nm("connection", "modify", "uuid", uuid, "connection.autoconnect", "no")
    with locked() as s:
        s["profiles"][uuid] = {"endpoints": config_endpoints(text, kind)}
    login = embedded_login(text, p.parent) if kind == "openvpn" else None
    if login:
        # The login written in the file is saved, so the card never asks for it.
        ensure_password_type(uuid)
        store_credentials(uuid, *login)
        with locked() as s:
            s["profiles"][uuid]["authSaved"] = True
    return {"ok": True, "uuid": uuid, "login": bool(login)}


def cmd_remove(uuid):
    with locked() as s:
        was_wanted = s["wanted"] == uuid
    if was_wanted or uuid in scan_active():
        cmd_disconnect()
    nm("connection", "delete", "uuid", uuid)
    with locked() as s:
        s["profiles"].pop(uuid, None)
        if s["last"] == uuid:
            s["last"] = ""
        snapshot(s, force=True)
    return {"ok": True}


def cmd_set(key, value):
    with locked() as s:
        st = s["settings"]
        if key == "killswitch" and value in ("off", "auto", "always"):
            st[key] = value
        elif key in BOOLS and value in ("yes", "no"):
            st[key] = value == "yes"
        else:
            raise RuntimeError(f"Cannot set {key} to {value}")
        if key == "reconnect" and value == "yes":
            s["gaveUp"], s["fails"] = False, 0
        snapshot(s, force=True)
    return {"ok": True}


def cmd_split(action, value=""):
    with locked() as s:
        if action == "mode" and value in ("off", "exclude", "include"):
            s["settings"]["split"] = value
        elif action == "add":
            value = value.strip()
            try:
                net = ipaddress.ip_network(value, strict=False)
            except ValueError:
                net = None
            if net is None:
                name = clean_domain(value)
                if not name:
                    raise RuntimeError("Enter an address like 192.168.1.0/24 or a site like example.com")
                if name not in s["domains"]:
                    if len(s["domains"]) >= 32:
                        raise RuntimeError("That is the most sites allowed")
                    s["domains"].append(name)
                    refresh_domains(s, force=True)
                    if not s["domainIps"].get(name, {}).get("ips"):
                        s["domains"].remove(name)
                        s["domainIps"].pop(name, None)
                        raise RuntimeError(f"Could not look up {name}")
            else:
                if net.prefixlen == 0:
                    raise RuntimeError("That network covers everything")
                if len(s["rules"]) >= 64:
                    raise RuntimeError("That is the most networks allowed")
                if str(net) not in s["rules"]:
                    s["rules"].append(str(net))
        elif action == "del":
            s["rules"] = [r for r in s["rules"] if r != value]
            s["domains"] = [d for d in s["domains"] if d != value]
            s["domainIps"].pop(value, None)
        else:
            raise RuntimeError(f"Unknown split action {action}")
        snapshot(s, force=True)
    return {"ok": True}


def cmd_app(action, *a):
    with locked() as s:
        if action == "add":
            name, command = a[0].strip(), a[1].strip()
            if not command:
                raise RuntimeError("Enter the command to run")
            app_id = hashlib.sha1((name + command).encode()).hexdigest()[:8]
            if not any(x["id"] == app_id for x in s["apps"]):
                s["apps"].append({"id": app_id, "name": name or command.split()[0], "cmd": command})
            ensure_slice()
        elif action == "del":
            s["apps"] = [x for x in s["apps"] if x["id"] != a[0]]
        else:
            raise RuntimeError(f"Unknown app action {action}")
        snapshot(s, force=True)
    return {"ok": True}


def main(argv):
    cmd, a = argv[0], argv[1:]
    if cmd == "tick":
        return cmd_tick()
    if cmd == "status":
        return cmd_status()
    if cmd == "probe":
        return cmd_probe(a[0] if a else "", a[1] if len(a) > 1 else "")
    if cmd == "geo":
        return cmd_geo(a[0] if a else "", a[1] if len(a) > 1 else "")
    if cmd in ("connect", "reconnect"):
        if cmd == "connect":
            return cmd_connect(a[0], read_credentials())
        with locked() as s:
            target = s["wanted"]
        return cmd_connect(target, None, quiet=True) if target else {"ok": True}
    if cmd == "disconnect":
        return cmd_disconnect()
    if cmd == "import":
        return cmd_import(a[0])
    if cmd == "remove":
        return cmd_remove(a[0])
    if cmd == "set":
        return cmd_set(a[0], a[1])
    if cmd == "split":
        return cmd_split(*a)
    if cmd == "app":
        return cmd_app(*a)
    raise RuntimeError(f"Unknown command {cmd}")


if __name__ == "__main__":
    try:
        print(json.dumps(main(sys.argv[1:])))
    except VpnError as e:
        print(json.dumps({"error": str(e), "detail": e.detail}))
        sys.exit(1)
    except RuntimeError as e:
        print(json.dumps({"error": str(e), "detail": ""}))
        sys.exit(1)
    except Exception as e:   # a bug: keep the end of the traceback for the card
        tb = traceback.format_exc().strip().splitlines()
        print(json.dumps({"error": f"{type(e).__name__}: {e}", "detail": "\n".join(tb[-8:])}))
        sys.exit(1)
