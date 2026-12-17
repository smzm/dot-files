#!/usr/bin/env python3
"""VPN backend for the Quickshell VPN card (NetworkManager, OpenVPN, WireGuard).

tick | status | probe IFACE [GATEWAY] | geo IFACE [TUNNEL-IP] | servers | leaktest |
connect UUID (optional "user\\npassword" on stdin) | disconnect |
import PATH | remove UUID |
set killswitch off|auto|always | set lan|dns|reconnect|autoconnect yes|no |
split mode [networks|lists|apps] off|exclude|include | split add|del CIDR |
list add URL | list update ID | list enable ID yes|no | list del ID | list refresh |
app add NAME COMMAND | app del ID

Everything the user chose is kept in ~/.local/state/quickshell/vpn.json, so
it survives a reboot. Firewall and routing work is done by the root helper
(vpn-fw), which is only called when the wanted configuration changes.
"""

import contextlib, fcntl, hashlib, ipaddress, json, os, re, shutil, socket
import subprocess, sys, tempfile, threading, time, traceback
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
from urllib.parse import urlparse

ENV = dict(os.environ, LC_ALL="C")
STATE_HOME = Path(os.environ.get("XDG_STATE_HOME") or Path.home() / ".local/state")
STATE = STATE_HOME / "quickshell/vpn.json"
SYSFS = Path(os.environ.get("VPN_SYSFS", "/sys/class/net"))
HELPER = os.environ.get("QS_VPN_HELPER", "/usr/local/lib/quickshell/vpn-fw")
INSTALLER = Path(__file__).resolve().with_name("install-vpn-helper.sh")
OVPN = "org.freedesktop.NetworkManager.openvpn"
SLICE = "qsvpn-bypass.slice"
HELPER_VERSION = 7  # 7: per-tab split and apps through VPN; 6: fast routes
OLD_CIDR_LIMIT = 256  # what helper versions before 5 accepted in split.cidrs
MAX_SPLIT_NETWORKS = 8192
LIST_TTL = 86400
LIST_RETRY_TTL = 900
LIST_MAX_DOMAINS = 64
LIST_MAX_BYTES = 16_000_000
# Refuse suspiciously broad prefixes in fetched lists: a corrupted line must
# never turn half the internet into a VPN exception.
LIST_MIN_PREFIX = {4: 8, 6: 12}
# Where names are asked when the VPN pushes no DNS server of its own. Only used
# through the tunnel, and only when the tunnel has none.
FALLBACK_DNS = ("1.1.1.1", "9.9.9.9")
TUNNEL_DEV = re.compile(r"^(tun|tap|wg|ppp|nordlynx|proton|tailscale|zt|utun)")

DEFAULTS = {
    "killswitch": "auto",
    "lan": True,
    "dns": True,
    "reconnect": True,
    "autoconnect": False,
    "split": "off",
    "probe": "1.1.1.1",
}
BOOLS = ("lan", "dns", "reconnect", "autoconnect")
SPLIT_MODES = ("off", "exclude", "include")

GEO = [
    (
        "https://ipwho.is/",
        lambda d: (
            d.get("success") is not False
            and {
                "ip": d.get("ip", ""),
                "cc": d.get("country_code", ""),
                "country": d.get("country", ""),
                "city": d.get("city", ""),
                "isp": (d.get("connection") or {}).get("isp", ""),
            }
        ),
    ),
    (
        "https://ipinfo.io/json",
        lambda d: (
            d.get("ip")
            and {
                "ip": d["ip"],
                "cc": d.get("country", ""),
                "country": "",
                "city": d.get("city", ""),
                "isp": re.sub(r"^AS\d+\s+", "", d.get("org", "")),
            }
        ),
    ),
    (
        "http://ip-api.com/json/?fields=status,country,countryCode,city,isp,query",
        lambda d: (
            d.get("status") == "success"
            and {
                "ip": d.get("query", ""),
                "cc": d.get("countryCode", ""),
                "country": d.get("country", ""),
                "city": d.get("city", ""),
                "isp": d.get("isp", ""),
            }
        ),
    ),
    (
        "https://api.country.is/",
        lambda d: (
            d.get("ip")
            and {
                "ip": d["ip"],
                "cc": d.get("country", ""),
                "country": "",
                "city": "",
                "isp": "",
            }
        ),
    ),
    (
        "https://ipapi.co/json/",
        lambda d: (
            d.get("ip")
            and not d.get("error")
            and {
                "ip": d["ip"],
                "cc": d.get("country_code", ""),
                "country": d.get("country_name", ""),
                "city": d.get("city", ""),
                "isp": d.get("org", ""),
            }
        ),
    ),
]

# The same services, asked about a given address (the server's) instead of the
# caller's own. They share the parsers above.
GEO_BY_IP = [
    ("https://ipwho.is/{ip}", GEO[0][1]),
    ("https://ipinfo.io/{ip}/json", GEO[1][1]),
    (
        "http://ip-api.com/json/{ip}?fields=status,country,countryCode,city,isp,query",
        GEO[2][1],
    ),
    ("https://api.country.is/{ip}", GEO[3][1]),
    ("https://ipapi.co/{ip}/json/", GEO[4][1]),
]


# ---------------------------------------------------------------- plumbing


def run(args, stdin=None, timeout=45):
    try:
        p = subprocess.run(
            args, input=stdin, capture_output=True, text=True, env=ENV, timeout=timeout
        )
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
        out.setdefault(re.sub(r"\[\d+\]$", "", key), []).append(
            re.sub(r"\\(.)", r"\1", value)
        )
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
    # Per-tab split modes. Older states had one global split setting: both
    # networks and rule lists inherited it, while apps always skipped the VPN.
    for key in ("split", "splitLists", "splitApps"):
        if key not in st:
            if key == "splitLists":
                st[key] = st.get("split", "off")
            elif key == "splitApps":
                st[key] = "exclude"
            else:
                st[key] = "off"
        if st[key] not in SPLIT_MODES:
            st[key] = "off"
    for k, v in (
        ("rules", []),
        ("domains", []),
        ("domainIps", {}),
        ("apps", []),
        ("profiles", {}),
        ("wanted", ""),
        ("last", ""),
        ("applied", ""),
        ("since", {}),
        ("geo", {}),
        ("tried", 0),
        ("fails", 0),
        ("gaveUp", False),
        ("fwError", ""),
        ("fwTry", 0),
        ("ksOn", False),
        ("everApplied", False),
        ("connMode", "off"),
        ("boot", ""),
        ("learnTry", 0),
        ("fixed", ""),
        ("warnings", []),
        ("lists", []),
        ("listTry", 0),
        ("helperStamp", ""),
        ("helperVersion", 0),
        ("helperCheckStamp", ""),
        ("helperAuto", ""),
    ):
        s.setdefault(k, v)
    if not isinstance(s.get("lists"), list):
        s["lists"] = []
    # A damaged entry must never break the status or the split tunnel.
    s["lists"] = [item for item in s["lists"] if isinstance(item, dict)]
    for item in s["lists"]:
        item.setdefault("id", "")
        item.setdefault("url", "")
        item.setdefault("enabled", False)
        for key in ("rules", "domains"):
            if not isinstance(item.get(key), list):
                item[key] = []
        if not isinstance(item.get("domainIps"), dict):
            item["domainIps"] = {}
        for key in ("skipped", "updated", "checked"):
            if not isinstance(item.get(key), (int, float)):
                item[key] = 0
        if not isinstance(item.get("error"), str):
            item["error"] = ""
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
        out.append(
            {
                "host": bits[0],
                "port": int(bits[1])
                if len(bits) > 1 and bits[1].isdigit()
                else int(port),
                "proto": bits[2]
                if len(bits) > 2 and bits[2] in ("tcp", "udp")
                else proto,
            }
        )
    return out[:8]


def config_endpoints(text, kind):
    """Server addresses written in an imported .ovpn or WireGuard .conf."""
    out = []
    if kind == "wireguard":
        for m in re.finditer(r"^\s*Endpoint\s*=\s*(\S+)", text, re.M | re.I):
            host, _, port = m.group(1).strip().rpartition(":")
            if host and port.isdigit():
                out.append(
                    {"host": host.strip("[]"), "port": int(port), "proto": "udp"}
                )
    else:
        proto = (
            re.search(r"^\s*proto\s+(tcp|udp)", text, re.M | re.I) or [None, "udp"]
        )[1].lower()
        for m in re.finditer(
            r"^\s*remote\s+(\S+)(?:\s+(\d+))?(?:\s+(tcp|udp))?", text, re.M | re.I
        ):
            out.append(
                {
                    "host": m.group(1),
                    "port": int(m.group(2) or 1194),
                    "proto": (m.group(3) or proto).lower(),
                }
            )
    return out[:8]


def resolve(host):
    try:
        return str(ipaddress.ip_address(host)), True
    except ValueError:
        pass
    try:
        found = {
            r[4][0] for r in socket.getaddrinfo(host, None, proto=socket.IPPROTO_UDP)
        }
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
        d = show(
            "-f",
            "connection.interface-name,vpn.service-type,vpn.data",
            "connection",
            "show",
            "uuid",
            uuid,
        )
        if kind == "vpn" and first(d, "vpn.service-type") != OVPN:
            continue
        seen.add(uuid)
        meta = s["profiles"].setdefault(uuid, {})
        data = parse_data(first(d, "vpn.data")) if kind == "vpn" else {}
        if kind == "vpn":
            meta["endpoints"] = merge_endpoints(
                ovpn_endpoints(data), meta.get("endpoints", [])
            )
        eps = meta.get("endpoints", [])
        out.append(
            {
                "uuid": uuid,
                "name": name,
                "type": "openvpn" if kind == "vpn" else "wireguard",
                "needsAuth": "password" in data.get("connection-type", "")
                and not meta.get("authSaved"),
                "endpoint": f"{eps[0]['host']}:{eps[0]['port']}" if eps else "",
                "cc": meta.get("cc", ""),
                "country": meta.get("country", ""),
                "city": meta.get("city", ""),
            }
        )
    for stale in set(s["profiles"]) - seen:
        del s["profiles"][stale]
    return out


def iface_with_ip(ip):
    """The network interface that carries `ip`. For a VPN, NetworkManager can
    report the underlying physical interface as GENERAL.IP-IFACE/DEVICES while
    IP4.ADDRESS holds the tunnel's address; the real tunnel device is the one
    with that address."""
    if not ip:
        return ""
    code, out, _ = run(["ip", "-j", "addr", "show"], timeout=3)
    try:
        devs = json.loads(out) if code == 0 and out.strip() else []
    except ValueError:
        devs = []
    for dev in devs:
        for a in dev.get("addr_info", []):
            if a.get("family") == "inet" and a.get("local") == ip:
                return dev.get("ifname", "")
    return ""


def scan_active():
    out = {}
    for uuid, kind, state in table(
        "-f", "UUID,TYPE,STATE", "connection", "show", "--active"
    ):
        if kind not in ("vpn", "wireguard"):
            continue
        d = show(
            "-f",
            "GENERAL.IP-IFACE,GENERAL.DEVICES,IP4.ADDRESS,IP4.GATEWAY,IP6.ADDRESS,IP4.DNS,IP6.DNS",
            "connection",
            "show",
            "uuid",
            uuid,
        )
        ip = first(d, "IP4.ADDRESS").split("/")[0]
        iface = (
            iface_with_ip(ip)
            or first(d, "GENERAL.IP-IFACE")
            or first(d, "GENERAL.DEVICES")
        )
        out[uuid] = {
            "state": "connected" if state == "activated" else "connecting",
            "iface": iface,
            "ip": ip,
            "gateway": first(d, "IP4.GATEWAY").replace("--", ""),
            # A global IPv6 address on the tunnel; link-local ones do not count.
            "ip6": any(
                a and not a.lower().startswith("fe80") for a in d.get("IP6.ADDRESS", [])
            ),
            # The DNS servers the tunnel brought. None means every name lookup
            # would be left to the local network, which the guard refuses.
            "dns": [a for a in d.get("IP4.DNS", []) + d.get("IP6.DNS", []) if a],
        }
    return out


def plugins():
    return {
        "openvpn": any(
            Path(p).exists()
            for p in (
                "/usr/lib/NetworkManager/VPN/nm-openvpn-service.name",
                "/etc/NetworkManager/VPN/nm-openvpn-service.name",
                "/usr/lib64/NetworkManager/VPN/nm-openvpn-service.name",
            )
        ),
        "wireguard": True,
    }


# ------------------------------------------------------------ split domains

DOMAIN_TTL = 300  # seconds before a site's addresses are looked up again
HOST = re.compile(
    r"^(?=.{1,253}$)(?:[a-z0-9_](?:[a-z0-9_-]{0,61}[a-z0-9_])?\.)+[a-z0-9-]{2,63}$"
)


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


def valid_list_url(value):
    """A list is fetched over http or https only."""
    url = (value or "").strip()
    p = urlparse(url)
    if (
        p.scheme not in ("http", "https")
        or not p.netloc
        or any(c.isspace() for c in url)
    ):
        raise RuntimeError("Enter a list address starting with http:// or https://")
    return url


def parse_list(text):
    """Read a plain text rule list. Supports one IP or CIDR per line, Clash /
    Surge style IP-CIDR and DOMAIN rules, and the domain:/full: lines used by
    v2ray geosite text files. Other metadata lines are skipped. Malformed lines
    are skipped one by one, so damaged input cannot break the split tunnel, and
    adding stops at the caps below instead of loading an unbounded list."""
    nets, sites = [], []
    seen_nets, seen_sites = set(), set()
    skipped = 0

    def add_site(name):
        nonlocal skipped
        if not name:
            skipped += 1
        elif name in seen_sites:
            return
        elif len(sites) >= LIST_MAX_DOMAINS:
            skipped += 1
        else:
            seen_sites.add(name)
            sites.append(name)

    if text.startswith("\ufeff"):
        text = text.lstrip("\ufeff")
    for raw in text.splitlines():
        line = raw.strip()
        if not line or line.startswith(("#", "//", ";", "!")):
            continue
        # A valid rule is short; do not spend time on a corrupted huge line.
        if len(line) > 1024:
            skipped += 1
            continue
        if line.lower() in ("payload:", "rules:"):
            continue
        if line.startswith("- "):
            line = line[2:].strip()
        if len(line) >= 2 and line[0] == line[-1] and line[0] in "'\"":
            line = line[1:-1].strip()
        line = re.sub(r"\s+#.*$", "", line).strip()
        if not line:
            continue

        if "," in line:
            parts = [x.strip() for x in line.split(",")]
            kind = parts[0].upper()
            if kind in ("IP-CIDR", "IP-CIDR6") and len(parts) > 1:
                line = parts[1]
            elif kind in ("DOMAIN-SUFFIX", "DOMAIN") and len(parts) > 1:
                add_site(clean_domain(parts[1]))
                continue
            else:
                skipped += 1
                continue
        prefix, sep, rest = line.partition(":")
        if sep and prefix.lower() in ("domain", "full"):
            add_site(clean_domain(rest))
            continue
        if sep and prefix.lower() in (
            "keyword",
            "regexp",
            "regex",
            "include",
            "geosite",
            "ext",
        ):
            skipped += 1
            continue
        try:
            net = ipaddress.ip_network(line, strict=False)
        except ValueError:
            add_site(clean_domain(line))
            continue
        if net.prefixlen < LIST_MIN_PREFIX[net.version]:
            # Never let a list exclude everything (or a huge public range).
            skipped += 1
            continue
        value = str(net)
        if value in seen_nets:
            continue
        if len(nets) >= MAX_SPLIT_NETWORKS:
            skipped += 1
            continue
        seen_nets.add(value)
        nets.append(value)
    return {"rules": nets, "domains": sites, "skipped": skipped}


def list_due(item, now=None):
    stamp = item.get("checked") or item.get("updated") or 0
    ttl = LIST_RETRY_TTL if item.get("error") else LIST_TTL
    return (time.time() if now is None else now) - stamp >= ttl


def refresh_domains(s, force=False):
    """Look the saved sites up again when their addresses are old. A lookup
    that fails keeps the addresses found before and is tried again soon.
    Sites from enabled rule lists are kept in each list's own cache."""
    sources = [(s["domains"], s["domainIps"])]
    for item in s.get("lists", []):
        if item.get("enabled") and item.get("domains"):
            sources.append((item["domains"], item.setdefault("domainIps", {})))
    now = time.time()
    due = []
    for names, cache in sources:
        for gone in set(cache) - set(names):
            del cache[gone]
        for n in names:
            if force or now - cache.get(n, {}).get("t", 0) >= DOMAIN_TTL:
                due.append((n, cache))
    if not due:
        return
    names = list(dict.fromkeys(n for n, _ in due))
    found = {}
    threads = [
        threading.Thread(
            target=lambda n=n: found.__setitem__(n, lookup(n)), daemon=True
        )
        for n in names
    ]
    for t in threads:
        t.start()
    deadline = time.time() + 5
    for t in threads:
        t.join(max(0.1, deadline - time.time()))
    for n, cache in due:
        ips = found.get(n) or []
        old = cache.get(n, {}).get("ips", [])
        cache[n] = {"ips": ips or old, "t": now if ips else now - DOMAIN_TTL + 30}


def enabled_lists(s):
    return [item for item in s.get("lists", []) if item.get("enabled")]


def has_split(s):
    if s.get("rules") or s.get("domains"):
        return True
    return any(item.get("rules") or item.get("domains") for item in enabled_lists(s))


def clean_networks(values):
    """Valid, non-blanket networks, with duplicates and adjacent/overlapping
    prefixes merged. Bad values are dropped instead of failing the whole set,
    so one damaged entry cannot break routing or firewall setup."""
    groups = {4: [], 6: []}
    seen = set()
    for value in values:
        if isinstance(value, ipaddress.IPv4Network | ipaddress.IPv6Network):
            net = value
        elif isinstance(value, str):
            try:
                net = ipaddress.ip_network(value.strip(), strict=False)
            except ValueError:
                continue
        else:
            continue
        if net.prefixlen == 0 or net in seen:
            continue
        seen.add(net)
        groups[net.version].append(net)
    out = []
    for version in (4, 6):
        if groups[version]:
            for net in ipaddress.collapse_addresses(groups[version]):
                if net.prefixlen:
                    out.append(str(net))
    return out


def manual_networks(s):
    """Networks and sites typed in on the Networks tab."""
    out = list(s.get("rules", []))
    for n in s.get("domains", []):
        out += s.get("domainIps", {}).get(n, {}).get("ips", [])
    return out


def list_networks(s):
    """Every network and site address in the enabled rule lists."""
    out = []
    for item in enabled_lists(s):
        out += item.get("rules", [])
        for n in item.get("domains", []):
            out += item.get("domainIps", {}).get(n, {}).get("ips", [])
    return out


def split_networks(s):
    """All split networks regardless of tab modes (used by tests and
    diagnostics)."""
    return clean_networks(manual_networks(s) + list_networks(s))[:MAX_SPLIT_NETWORKS]


def split_modes(s):
    """The mode selected on each Split tab: networks, lists and apps. A
    state written before per-tab modes existed falls back to the old global
    split setting for networks and lists, and to bypassing for apps."""
    st = s.get("settings") or {}
    legacy = st.get("split", "off")
    if legacy not in SPLIT_MODES:
        legacy = "off"
    def pick(key, fallback):
        value = st.get(key, fallback)
        return value if value in SPLIT_MODES else fallback
    return {
        "networks": pick("split", legacy),
        "lists": pick("splitLists", legacy),
        "apps": pick("splitApps", "exclude"),
    }


def subtract_networks(excluded, included):
    """Remove the networks in `included` from `excluded`. Through-the-VPN
    rules win when a destination appears in both kinds of split rule, and the
    result is collapsed back into the smallest set of prefixes."""
    exc = [ipaddress.ip_network(x) for x in clean_networks(excluded)]
    if not exc:
        return []
    inc = clean_networks(included)
    if not inc:
        return [str(n) for n in exc]
    by_ver = {4: [], 6: []}
    for value in inc:
        net = ipaddress.ip_network(value)
        by_ver[net.version].append(
            (int(net.network_address), int(net.broadcast_address))
        )
    merged = {}
    for version, spans in by_ver.items():
        spans.sort()
        out = []
        for a, b in spans:
            if out and a <= out[-1][1] + 1:
                out[-1] = (out[-1][0], max(out[-1][1], b))
            else:
                out.append((a, b))
        merged[version] = out
    result = []
    for net in exc:
        a, b = int(net.network_address), int(net.broadcast_address)
        pieces, cur = [], a
        for s, e in merged[net.version]:
            if e < cur:
                continue
            if s > b:
                break
            if s > cur:
                pieces.append((cur, min(s - 1, b)))
            cur = max(cur, e + 1)
            if cur > b:
                break
        if cur <= b:
            pieces.append((cur, b))
        cls = ipaddress.IPv4Address if net.version == 4 else ipaddress.IPv6Address
        for s, e in pieces:
            result.extend(str(n) for n in ipaddress.summarize_address_range(cls(s), cls(e)))
    return clean_networks(result)


def effective_split(s):
    """Combine the three tab modes and their rules into the one split mode
    and network set the firewall helper understands.

    - A category set to Skip the VPN adds its networks to the exceptions.
    - A category set to Through the VPN adds its networks to the protected
      set. If both exist, Through the VPN wins on overlaps and everything
      else goes through the VPN (exclude baseline).
    - With only Through-the-VPN categories, only those networks use the VPN
      and everything else uses the normal connection (include baseline).
    - Apps are handled separately as a cgroup mark: Skip marks apps onto the
      physical route, Through marks them onto the tunnel. Apps set to
      Through also switch the baseline to include when no exception exists.
    """
    modes = split_modes(s)
    manual = clean_networks(manual_networks(s))
    listed = clean_networks(list_networks(s))
    apps = bool(s.get("apps"))
    net_mode = modes["networks"] if manual else "off"
    list_mode = modes["lists"] if listed else "off"
    app_mode = modes["apps"] if apps else "off"
    ex_net = manual if net_mode == "exclude" else []
    in_net = manual if net_mode == "include" else []
    ex_list = listed if list_mode == "exclude" else []
    in_list = listed if list_mode == "include" else []
    excluded = ex_net + ex_list
    included = in_net + in_list
    if excluded:
        mode = "exclude"
        cidrs = subtract_networks(excluded, included)
    elif included:
        mode = "include"
        cidrs = clean_networks(included)
    elif app_mode == "include":
        mode = "include"
        cidrs = []
    else:
        mode = "off"
        cidrs = []
    return {
        "mode": mode,
        "cidrs": cidrs[:MAX_SPLIT_NETWORKS],
        "modes": modes,
        "categories": {"networks": net_mode, "lists": list_mode, "apps": app_mode},
        "appsMode": app_mode,
        "active": bool(net_mode != "off" or list_mode != "off" or app_mode != "off"),
    }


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
    mode = effective_split(s)["mode"]
    if not iface or mode == "include":
        s["fixed"] = ""
    elif s.get("fixed") != iface and leaks(iface):
        s["fixed"] = iface


def ensure_slice():
    unit = Path.home() / ".config/systemd/user" / SLICE
    if not unit.exists():
        unit.parent.mkdir(parents=True, exist_ok=True)
        unit.write_text(
            "[Unit]\nDescription=Quickshell apps outside the VPN\n\n[Slice]\n"
        )
        run(["systemctl", "--user", "daemon-reload"])
    run(["systemctl", "--user", "start", SLICE])


def bypass_path():
    code, out, _ = run(
        ["systemctl", "--user", "show", "-p", "ControlGroup", "--value", SLICE]
    )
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
    ips = sorted(
        {
            ip
            for u in uuids
            for e in s["profiles"].get(u, {}).get("endpoints", [])
            for ip in e.get("ips", [])
        }
    )
    eff = effective_split(s)
    split = eff["mode"]
    cidrs = eff["cidrs"]
    app_mode = eff["appsMode"]
    path = bypass_path() if app_mode in ("exclude", "include") else ""
    connected = bool(current) and act[current].get("state") == "connected"
    full = connected and bool(iface) and split != "include"
    fixed = bool(full and s.get("fixed") == iface and ips)
    no_dns = bool(full and st["dns"] and not act[current].get("dns"))
    gw, dev = ("", "")
    if split == "exclude" or (path and app_mode == "exclude") or fixed:
        gw, dev = physical_default({iface})
    gw6, dev6 = ("", "")
    if (split == "exclude" and any(":" in c for c in cidrs)) or fixed:
        gw6, dev6 = physical_default({iface}, 6)
    exclude = split == "exclude"
    bypass = {
        "on": False,
        "mode": app_mode if app_mode in ("exclude", "include") else "exclude",
        "path": "",
        "gw": "",
        "dev": "",
        "iface": "",
        "v6": False,
    }
    if path and app_mode == "exclude" and dev:
        bypass.update(on=True, path=path, gw=gw, dev=dev)
    elif path and app_mode == "include" and iface:
        bypass.update(
            on=True,
            path=path,
            iface=iface,
            v6=bool(act[current].get("ip6")),
        )
    return {
        "ks": {
            "on": ks_on,
            "iface": iface,
            "endpoints": ips,
            "lan": bool(st["lan"]),
            "dns": bool(st["dns"]),
            "persist": mode == "always",
        },
        "split": {
            "mode": split,
            "cidrs": cidrs,
            "iface": iface if split == "include" else "",
            "gw": gw if exclude else "",
            "dev": dev if exclude else "",
            "gw6": gw6 if exclude else "",
            "dev6": dev6 if exclude else "",
        },
        "bypass": bypass,
        # Whole system through the tunnel: no IPv6 or plain DNS side doors
        # while it is up, and, if it does not carry the default route, the
        # helper puts it there.
        "guard": {
            "on": full,
            "iface": iface if full else "",
            "v6": bool(full and act[current].get("ip6")),
            "dns": bool(st["dns"]),
            "dns_servers": list(FALLBACK_DNS) if no_dns else [],
            # Plain DNS that would leave outside the tunnel is sent to the tunnel's
            # own resolver (or the fallback), so names resolve whatever the system
            # resolver is set to.
            "redirect": (
                [
                    next(
                        (d for d in act[current].get("dns", []) if ":" not in d),
                        FALLBACK_DNS[0],
                    )
                ]
                if full and st["dns"]
                else []
            ),
        },
        "fix": {
            "on": fixed,
            "iface": iface if fixed else "",
            "gw": gw if fixed else "",
            "dev": dev if fixed else "",
            "gw6": gw6 if fixed else "",
            "dev6": dev6 if fixed else "",
        },
    }


def is_empty(cfg):
    sp = cfg["split"]
    if cfg["ks"]["on"] or cfg["bypass"]["on"] or cfg["guard"]["on"] or cfg["fix"]["on"]:
        return False
    return not (
        (sp["mode"] == "exclude" and sp["dev"] and sp["cidrs"])
        or (sp["mode"] == "include" and sp["iface"] and sp["cidrs"])
    )


def helper(*args, payload=None):
    code, out, err = run(
        ["sudo", "-n", HELPER, *args],
        stdin=json.dumps(payload) if payload is not None else None,
        timeout=25,
    )
    try:
        d = json.loads(out) if out.strip() else {}
    except ValueError:
        d = {}
    if code == 0 and not d.get("error"):
        return d
    if not Path(HELPER).exists():
        raise RuntimeError("The firewall helper is not installed")
    if "password" in err or "sudo" in err:
        raise RuntimeError(
            "The firewall helper is not allowed to run (see install-vpn-helper.sh)"
        )
    raise RuntimeError(d.get("error") or err or "The firewall helper failed")


def helper_stamp():
    """Identity of the installed helper file, so replacing it forces one
    re-apply (the new helper may route differently from the old one)."""
    try:
        st = os.stat(HELPER)
        return f"{st.st_ino}:{st.st_mtime_ns}:{st.st_size}"
    except OSError:
        return ""


def helper_version(s):
    """Ask the installed helper its version, cached per helper file identity."""
    stamp = helper_stamp()
    if not stamp:
        s.update(helperVersion=0, helperCheckStamp="")
        return 0
    if s.get("helperCheckStamp") == stamp:
        return int(s.get("helperVersion") or 0)
    try:
        got = int(helper("ping").get("version", 0) or 0)
    except (RuntimeError, TypeError, ValueError):
        got = 0
    s.update(helperVersion=got, helperCheckStamp=stamp)
    return got


def ensure_polkit_agent():
    """Hyprland has no built-in password dialog. Start its user polkit agent
    when installed, so pkexec can actually ask for approval. Best effort only."""
    if not shutil.which("systemctl"):
        return
    code, out, _ = run(
        [
            "systemctl",
            "--user",
            "show",
            "-p",
            "LoadState",
            "--value",
            "hyprpolkitagent.service",
        ],
        timeout=5,
    )
    if code == 0 and out.strip() == "loaded":
        run(["systemctl", "--user", "start", "hyprpolkitagent.service"], timeout=10)


def cmd_helper(action):
    """Install or update the root helper through the desktop's authorization
    dialog (pkexec). The helper itself stays root-owned: updating it needs
    administrator approval, but it is started from the card and never copied
    by hand."""
    if action not in ("install", "update"):
        raise RuntimeError(f"Unknown helper action {action}")
    manual = f"sh {INSTALLER}"
    if not INSTALLER.exists():
        raise RuntimeError("The firewall helper installer is missing")
    if not shutil.which("pkexec"):
        raise VpnError(
            "pkexec is not installed, so administrator approval cannot be asked for",
            f"Manual fallback: {manual}",
        )
    ensure_polkit_agent()
    user = os.environ.get("USER", "") or os.environ.get("LOGNAME", "")
    cmd = ["pkexec", "/usr/bin/env"]
    if user:
        cmd.append(f"QS_VPN_USER={user}")
    cmd += ["/bin/sh", str(INSTALLER)]
    code, out, err = run(cmd, timeout=300)
    if code != 0:
        lines = [x for x in (err or out).splitlines() if x.strip()]
        detail = "\n".join(lines[-8:])
        if code in (126, 127):
            message = "Administrator approval was cancelled or unavailable"
        else:
            message = "Could not install the firewall helper"
        if detail:
            detail += "\n\n"
        raise VpnError(message, detail + f"Manual fallback: {manual}")
    with locked() as s:
        s["helperVersion"] = HELPER_VERSION
        s["helperCheckStamp"] = helper_stamp()
        s["helperAuto"] = ""
        s["applied"] = ""
        s["fwError"] = ""
    return {"ok": True}


def sync(s, act, profs, force=False):
    """Bring the firewall and routes in line with the wanted state. Only
    calls the helper when something changed."""
    cfg = desired(s, act, profs)
    digest = hashlib.sha1(json.dumps(cfg, sort_keys=True).encode()).hexdigest()
    stamp = helper_stamp()
    if force or s.get("helperStamp", "") != stamp:
        s["applied"] = ""
    if digest == s["applied"]:
        return
    if is_empty(cfg) and not s["everApplied"]:
        s.update(applied=digest, helperStamp=stamp, ksOn=False, fwError="")
        return
    now = time.time()
    if s["fwError"] and not force and now - s["fwTry"] < 60:
        return
    s["fwTry"] = now
    try:
        result = helper("clear") if is_empty(cfg) else helper("apply", payload=cfg)
        version = int(result.get("version", 1) or 0)
        s.update(
            applied=digest,
            helperStamp=stamp,
            helperVersion=version,
            helperCheckStamp=stamp,
            fwError="",
            everApplied=not is_empty(cfg),
            ksOn=cfg["ks"]["on"],
            warnings=result.get("warnings", []),
        )
        if (cfg["guard"]["on"] or cfg["fix"]["on"]) and version < 4:
            # An old helper drops the settings it does not know without a word,
            # so the system would look protected while it is not.
            s["fwError"] = (
                "The firewall helper is out of date, so the whole-system tunnel is not "
                "enforced. Run install-vpn-helper.sh again"
            )
        elif len(cfg["split"]["cidrs"]) > OLD_CIDR_LIMIT and version < 5:
            # Before version 5 the helper silently kept only 256 networks.
            s["fwError"] = (
                "The firewall helper is out of date for a large split list. "
                "Run install-vpn-helper.sh again"
            )
    except RuntimeError as e:
        s["fwError"] = str(e)
        s["ksOn"] = False


def learn_endpoints(s, uuid, iface):
    """A WireGuard profile made elsewhere has no known server address. Ask the
    helper once the tunnel is up, so the kill switch can let it reconnect."""
    meta = s["profiles"].get(uuid)
    if (
        meta is None
        or meta.get("endpoints")
        or time.time() - s["learnTry"] < 60
        or not iface
    ):
        return
    s["learnTry"] = time.time()
    try:
        found = helper("endpoints", iface).get("endpoints", [])
    except RuntimeError:
        return
    meta["endpoints"] = [
        {"host": e["ip"], "port": e["port"], "proto": "udp", "ips": [e["ip"]]}
        for e in found
    ]


# ----------------------------------------------------------------- status


def counters(iface):
    base = SYSFS / iface / "statistics"
    rx, tx = read(base / "rx_bytes"), read(base / "tx_bytes")
    return (int(rx), int(tx)) if rx.isdigit() and tx.isdigit() else (0, 0)


def snapshot(s, force=False):
    profs = scan_profiles(s)
    act = scan_active()
    current = next(
        (u for u, a in act.items() if a["state"] == "connected"), ""
    ) or next(iter(act), "")
    info = act.get(current, {})
    now = time.time()
    if info.get("state") == "connected":
        if s["since"].get("uuid") != current:
            s["since"] = {"uuid": current, "t": now}
            s["fails"], s["gaveUp"] = 0, False
    elif not current:
        s["since"] = {}
    if info.get("state") != "connected" and s["geo"]:
        s["geo"] = {}  # a tunnel being made or lost has a new exit when it is back
    if current:
        learn_endpoints(s, current, info.get("iface", ""))
    meta = s["profiles"].get(current) if current else None
    if (
        meta is not None
        and info.get("state") == "connected"
        and info.get("iface")
        and not info.get("dns")
    ):
        meta["noDns"] = (
            True  # the next connection starts with a DNS server in the profile
        )
    if s["apps"] and not bypass_path():
        ensure_slice()
    if (
        s["domains"]
        or s["domainIps"]
        or any(
            item.get("domains") or item.get("domainIps") for item in s.get("lists", [])
        )
    ):
        refresh_domains(s)
    update_fixed(s, act)
    sync(s, act, profs, force)
    return profs, act, current, info


def build_status(s, profs, act, current, info):
    st = s["settings"]
    state = (
        info.get("state", "off") if current else ("dropped" if s["wanted"] else "off")
    )
    eff = effective_split(s)
    mode_now = eff["mode"]
    rx, tx = counters(info.get("iface", "")) if current else (0, 0)
    return {
        "state": state,
        "active": current,
        "wanted": s["wanted"],
        "last": s["last"],
        "iface": info.get("iface", ""),
        "ip": info.get("ip", ""),
        "gateway": info.get("gateway", ""),
        "since": s["since"].get("t", 0) if s["since"].get("uuid") == current else 0,
        "profiles": profs,
        "settings": st,
        "splitModes": eff["modes"],
        "splitActive": eff["active"],
        "rules": s["rules"],
        "apps": s["apps"],
        "domains": [
            {"name": n, "ips": len(s["domainIps"].get(n, {}).get("ips", []))}
            for n in s["domains"]
        ],
        "lists": [
            {
                "id": item.get("id", ""),
                "url": item.get("url", ""),
                "enabled": bool(item.get("enabled")),
                "rules": len(item.get("rules", [])),
                "domains": len(item.get("domains", [])),
                "addresses": sum(
                    len(v.get("ips", [])) for v in item.get("domainIps", {}).values()
                ),
                "skipped": int(item.get("skipped", 0)),
                "updated": item.get("updated", 0),
                "error": item.get("error", ""),
            }
            for item in s.get("lists", [])
        ],
        "geo": s["geo"]
        if current
        and s["geo"].get("uuid") == current
        and s["geo"].get("tun", "") in ("", info.get("ip", ""))
        else {},
        "plugins": plugins(),
        "helper": Path(HELPER).exists(),
        "helperVersion": int(s.get("helperVersion") or 0),
        "helperCurrent": int(s.get("helperVersion") or 0) >= HELPER_VERSION,
        "fwError": s["fwError"],
        "warnings": s["warnings"],
        "killArmed": s["ksOn"],
        "blocking": bool(s["ksOn"] and state != "connected" and mode_now != "include"),
        "reconnecting": bool(
            s["wanted"] and not current and st["reconnect"] and not s["gaveUp"]
        ),
        "gaveUp": s["gaveUp"],
        "tunnel": {
            "guarded": bool(current and state == "connected" and mode_now != "include"),
            "forced": bool(s.get("fixed")),
            "v6": bool(info.get("ip6")),
        },
        "reconnectNeeded": bool(
            current
            and "include" in (s["connMode"], mode_now)
            and s["connMode"] != mode_now
        ),
        "rx": rx,
        "tx": tx,
        "now": time.time(),
    }


def cmd_status(force=False):
    with locked() as s:
        return build_status(s, *snapshot(s, force))


def cmd_tick():
    with locked() as s:
        boot = read("/proc/sys/kernel/random/boot_id")
        if s["boot"] != boot:
            # First run since the computer started: nothing is connected yet.
            s.update(
                boot=boot,
                applied="",
                tried=0,
                fails=0,
                gaveUp=False,
                wanted=s["last"] if s["settings"]["autoconnect"] else "",
            )
        profs, act, current, info = snapshot(s)
        now = time.time()
        # When the helper is missing or older than this script, let the card
        # ask for administrator approval once per boot/version and install
        # the copy that came with the app. Cancelling is not repeated.
        version = helper_version(s)
        auto_key = f"{boot}:{helper_stamp()}:{HELPER_VERSION}"
        if (
            version < HELPER_VERSION
            and s.get("helperAuto") != auto_key
            and INSTALLER.exists()
            and shutil.which("pkexec")
        ):
            s["helperAuto"] = auto_key
            subprocess.Popen(
                [sys.executable, os.path.abspath(__file__), "helper", "install"],
                stdin=subprocess.DEVNULL,
                stdout=subprocess.DEVNULL,
                stderr=subprocess.DEVNULL,
                start_new_session=True,
            )
        if (
            any(
                item.get("enabled") and list_due(item, now)
                for item in s.get("lists", [])
            )
            and now - s.get("listTry", 0) > 60
        ):
            s["listTry"] = now
            subprocess.Popen(
                [sys.executable, os.path.abspath(__file__), "list", "refresh"],
                stdin=subprocess.DEVNULL,
                stdout=subprocess.DEVNULL,
                stderr=subprocess.DEVNULL,
                start_new_session=True,
            )
        due = 5 * 2 ** min(s["fails"], 4)
        if (
            s["wanted"]
            and not current
            and s["settings"]["reconnect"]
            and not s["gaveUp"]
            and any(p["uuid"] == s["wanted"] for p in profs)
            and time.time() - s["tried"] >= due
        ):
            s["tried"] = time.time()
            subprocess.Popen(
                [sys.executable, os.path.abspath(__file__), "reconnect"],
                stdin=subprocess.DEVNULL,
                stdout=subprocess.DEVNULL,
                stderr=subprocess.DEVNULL,
                start_new_session=True,
            )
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


DNS_SERVERS = ("1.1.1.1", "9.9.9.9", "8.8.8.8")


def dns_a(host, dev):
    """The IPv4 addresses of `host`, asked through the tunnel device directly.
    The system resolver is not used: with the kill switch on it may only be
    able to reach a DNS server outside the tunnel, and then every name fails."""
    qid = os.urandom(2)
    query = (
        qid
        + b"\x01\x00\x00\x01\x00\x00\x00\x00\x00\x00"
        + b"".join(bytes([len(x)]) + x.encode() for x in host.split("."))
        + b"\x00\x00\x01\x00\x01"
    )
    for server in DNS_SERVERS:
        try:
            with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as sk:
                sk.settimeout(2)
                if dev:
                    sk.setsockopt(
                        socket.SOL_SOCKET, socket.SO_BINDTODEVICE, dev.encode() + b"\0"
                    )
                sk.sendto(query, (server, 53))
                data = sk.recv(1500)
            if data[:2] != qid:
                continue
            pos, ips = 12, []
            while data[pos]:
                pos += data[pos] + 1
            pos += 5
            for _ in range(int.from_bytes(data[6:8], "big")):
                while True:
                    n = data[pos]
                    if n & 0xC0 == 0xC0:
                        pos += 2
                        break
                    if n == 0:
                        pos += 1
                        break
                    pos += n + 1
                kind, size = (
                    int.from_bytes(data[pos : pos + 2], "big"),
                    int.from_bytes(data[pos + 8 : pos + 10], "big"),
                )
                if kind == 1 and size == 4:
                    ips.append(".".join(str(b) for b in data[pos + 10 : pos + 14]))
                pos += 10 + size
            if ips:
                return ips
        except (OSError, IndexError):
            continue
    return []


def ask_geo(dev, url, parse, errors=None, wait=6):
    """Ask one service. When `errors` is a list, the reason for a failure is
    added to it, so the card can say what went wrong instead of nothing."""
    host = url.split("/")[2]

    def fail(why):
        if errors is not None:
            errors.append(f"{host}: {why}")
        return None

    pin = []
    if dev:
        ips = dns_a(host, dev)
        if ips:
            pin = [
                "--resolve",
                f"{host}:{443 if url.startswith('https') else 80}:{ips[0]}",
            ]
    code, out, err = run(
        [
            "curl",
            "-sS",
            "-m",
            str(wait),
            *(["--interface", dev] if dev else []),
            *pin,
            url,
        ],
        timeout=wait + 3,
    )
    if code != 0:
        return fail((err.splitlines() or [f"curl exit {code}"])[-1])
    try:
        found = parse(json.loads(out))
    except (ValueError, AttributeError, TypeError):
        return fail("answer was not understood: " + out.strip()[:80])
    if not found or not found.get("ip"):
        return fail("no usable answer: " + out.strip()[:80])
    found = dict(found, cc=clean_cc(found.get("cc")))
    return found if found["cc"] else fail("no country in the answer")


def geo_lookup(dev, ip="", errors=None, via=None, wait=6):
    """Ask every service through the tunnel and let them vote. Address
    databases disagree about VPN addresses, so one service alone is often
    wrong; the country most of them agree on wins (ties go to the service
    listed first). Answers for another address than the first one's (a
    pool that changed its mind between two requests) do not count.
    With `ip`, the question is about that address, asked the normal way."""
    services = [(u.format(ip=ip), p) for u, p in GEO_BY_IP] if ip else GEO
    with ThreadPoolExecutor(len(services)) as pool:
        answers = [
            a
            for a in pool.map(
                lambda g: ask_geo(via if ip else dev, *g, errors, wait), services
            )
            if a
        ]
    if not answers:
        return None
    ip = answers[0]["ip"]
    answers = [a for a in answers if a["ip"] == ip]
    votes = {}
    for a in answers:
        votes[a["cc"]] = votes.get(a["cc"], 0) + 1
    cc = max(
        votes,
        key=lambda c: (
            votes[c],
            -next(i for i, a in enumerate(answers) if a["cc"] == c),
        ),
    )
    agreeing = [a for a in answers if a["cc"] == cc]
    found = dict(agreeing[0])
    for key in ("country", "city", "isp"):
        found[key] = next((a[key] for a in agreeing if a.get(key)), "")
    found["votes"] = f"{len(agreeing)}/{len(answers)}"
    return found


def server_geo(endpoints, via=None):
    """Where the server itself is: the country of its address, asked about
    directly (no tunnel needed). None when it cannot be told."""
    tried = 0
    for e in endpoints:
        for ip in endpoint_ips(e):
            if tried >= 3:
                return None
            tried += 1
            # Directly first. With the kill switch on that may be refused, so
            # fall back to asking through the tunnel (the question is about the
            # server's address, so either way gives the server's country).
            found = geo_lookup(None, ip, wait=3 if via else 6)
            if not found and via:
                found = geo_lookup(None, ip, via=via)
            if found:
                return found
    return None


def cmd_geo(dev, tun=""):
    # Remember which tunnel the question is about: if the server is changed
    # while the services answer, the answer belongs to the old one.
    with locked() as s:
        uuid = s["since"].get("uuid", "")
        endpoints = list(s["profiles"].get(uuid, {}).get("endpoints", []))
    # A tunnel that has just come up often cannot carry traffic for a second
    # or two (routes and DNS are still being set), so try a few times.
    errors, found = [], None
    for attempt in range(4):
        errors.clear()
        found = geo_lookup(dev, errors=errors)
        if found:
            break
        time.sleep(2)
    server = server_geo(endpoints, dev) if endpoints else None
    if not found:
        if not server:
            raise VpnError(
                "Could not look up the exit location",
                "\n".join(errors[:6])
                or "No service answered through " + (dev or "the tunnel"),
            )
        # The tunnel cannot reach the lookup services, but the server's own
        # address still tells which country it is in.
        found = dict(server, ip="", votes="server")
    # The flag must be the country connected to. If the lookup saw another
    # country than the one the server is in, it did not travel through the
    # tunnel (it saw the person's own address), so the server's country wins.
    if server and server["cc"] != found["cc"]:
        found = dict(server, ip="", votes="server")
    with locked() as s:
        s["geo"] = dict(found, uuid=uuid, tun=tun, at=time.time())
        meta = s["profiles"].get(uuid)
        if meta is not None and uuid == s["since"].get("uuid", "") and found["cc"]:
            meta.update(
                cc=found["cc"],
                country=found["country"] or found["cc"],
                city=found["city"],
            )
    return {"ok": True, "geo": found}


TRACE = {
    4: "https://1.1.1.1/cdn-cgi/trace",
    6: "https://[2606:4700:4700::1111]/cdn-cgi/trace",
}


def trace_ip(family, dev=None):
    """The public address a connection made now would show, asked of an address
    that needs no DNS. `dev` makes the connection leave through that interface
    whatever the routes say. Returns (address, "") or ("", the reason)."""
    code, out, err = run(
        [
            "curl",
            "-sS",
            f"-{family}",
            "-m",
            "5",
            *(["--interface", dev] if dev else []),
            TRACE[family],
        ],
        timeout=8,
    )
    m = re.search(r"^ip=(\S+)", out, re.M)
    if code == 0 and m:
        return m.group(1), ""
    return "", (err.splitlines() or [f"curl exit {code}"])[-1]


def route_dev(target, family=4):
    code, out, _ = run(["ip", "-j", f"-{family}", "route", "get", target], timeout=3)
    try:
        return json.loads(out)[0].get("dev", "") if code == 0 else ""
    except (ValueError, IndexError, AttributeError, TypeError):
        return ""


def cmd_leaktest():
    """Check, from the computer's own point of view, that nothing reaches the
    internet except through the tunnel: routes, the address the world sees,
    what happens to a connection forced out of the physical interface, DNS and
    IPv6. Every check says what it found, so a failure can be acted on."""
    act = scan_active()
    current = next((u for u, a in act.items() if a["state"] == "connected"), "")
    if not current:
        raise RuntimeError("Connect to a server first, then run the leak test")
    iface, has_v6 = act[current]["iface"], act[current]["ip6"]
    _, phys = physical_default({iface})
    with ThreadPoolExecutor(6) as pool:
        plain = pool.submit(trace_ip, 4)
        tunnel = pool.submit(trace_ip, 4, iface)
        forced = pool.submit(trace_ip, 4, phys) if phys else None
        v6 = pool.submit(trace_ip, 6)
        names = pool.submit(run, ["getent", "ahostsv4", "example.com"], None, 8)
        side = pool.submit(dns_a, "example.com", phys) if phys else None
        plain, tunnel, v6, names = (
            plain.result(),
            tunnel.result(),
            v6.result(),
            names.result(),
        )
        forced = forced.result() if forced else None
        side = side.result() if side else []
    checks = []

    def add(name, ok, detail):
        checks.append({"name": name, "ok": bool(ok), "detail": detail})

    routes = {t: route_dev(t) for t in (*PROBES, "8.8.8.8")}
    add(
        "Internet addresses are routed into the tunnel",
        all(d == iface for d in routes.values()),
        ", ".join(f"{t} via {d or '?'}" for t, d in routes.items()),
    )
    add(
        "A normal connection leaves through the tunnel",
        plain[0] and plain[0] == tunnel[0],
        f"exit address {plain[0]}"
        if plain[0] and plain[0] == tunnel[0]
        else f"normal: {plain[0] or plain[1]}, tunnel: {tunnel[0] or tunnel[1]}",
    )
    if phys:
        add(
            f"A connection forced out of {phys} is stopped",
            not forced[0],
            f"answered from {forced[0]}: the kill switch is not holding"
            if forced[0]
            else "refused, nothing can bypass the tunnel",
        )
    else:
        add(
            "A connection forced out of the physical interface is stopped",
            True,
            "no other interface is up",
        )
    add(
        "Names can be resolved",
        names[0] == 0 and bool(names[1].strip()),
        "example.com resolved"
        if names[0] == 0 and names[1].strip()
        else "no answer: DNS is not working",
    )
    if phys:
        add(
            f"DNS cannot leave through {phys}",
            not side,
            f"{phys} was answered by a DNS server: plain DNS leaks"
            if side
            else "refused",
        )
    if has_v6:
        d6 = route_dev("2606:4700:4700::1111", 6)
        add("IPv6 is routed into the tunnel", d6 == iface, f"via {d6 or '?'}")
    else:
        add(
            "IPv6 cannot leave the computer",
            not v6[0],
            f"IPv6 works and shows {v6[0]}: it bypasses the tunnel"
            if v6[0]
            else "blocked, the tunnel has no IPv6",
        )
    return {"ok": all(c["ok"] for c in checks), "iface": iface, "checks": checks}


SERVER_CC_TTL = 86400


def cmd_servers():
    """Keep the country of every saved server up to date from the server's own
    address, so the list shows where each server is even before it is used
    (and never a country an earlier lookup got wrong)."""
    with locked() as s:
        jobs = [
            (u, list(m.get("endpoints", [])), m.get("scc", 0))
            for u, m in s["profiles"].items()
            if m.get("endpoints")
        ]
    now = time.time()
    done = {}
    for uuid, endpoints, at in jobs:
        if now - at < SERVER_CC_TTL:
            continue
        found = server_geo(endpoints)
        if found:
            done[uuid] = found
    if done:
        with locked() as s:
            for uuid, found in done.items():
                meta = s["profiles"].get(uuid)
                if meta is not None:
                    meta.update(
                        cc=found["cc"],
                        country=found["country"] or found["cc"],
                        city=found["city"],
                        scc=time.time(),
                    )
    return {"ok": True, "updated": len(done)}


def store_credentials(uuid, user, password):
    """Keep the login in the NetworkManager profile (password-flags=0 means
    NetworkManager itself stores the password, root-only). The card only
    counts it as saved once a connection with it has worked."""
    nm(
        "connection",
        "modify",
        "uuid",
        uuid,
        "+vpn.data",
        "username=" + user,
        "+vpn.data",
        "password-flags=0",
        "vpn.secrets",
        "password=" + password,
    )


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
    r"certificate|private key|Decrypt error|cipher|ERROR:",
    re.I,
)
AUTH_FAILURE = re.compile(
    r"AUTH_FAILED|auth-failure|authentication failed|password", re.I
)


def failure_lines(limit=6):
    """The lines OpenVPN gave NetworkManager's log about why it failed.
    NetworkManager itself only says that the activation failed."""
    code, out, _ = run(
        [
            "journalctl",
            "-t",
            "nm-openvpn",
            "-t",
            "NetworkManager",
            "--since=-2min",
            "-n",
            "400",
            "--no-pager",
        ],
        timeout=6,
    )
    if code != 0:
        return []
    lines = [
        l
        for l in out.splitlines()
        if ("openvpn" in l.lower() or "vpn[" in l.lower()) and FAILURE_LINE.search(l)
    ]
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
        out += [
            "",
            "The log has nothing from OpenVPN. See: journalctl -u NetworkManager -e",
        ]
    return "\n".join(out)


def prepare_split(uuid, kind, mode, forced=False, fallback_dns=False):
    """Make the profile a full tunnel (the default route and the DNS servers
    of the VPN win over everything else), unless the user chose "Only the
    VPN", where the tunnel stays off the default route. Imported .ovpn files
    often leave `never-default` on, which would tunnel only the VPN's own
    network. Returns True for include mode."""
    include = mode == "include"
    never = "yes" if include else "no"
    nm(
        "connection",
        "modify",
        "uuid",
        uuid,
        "ipv4.never-default",
        never,
        "ipv6.never-default",
        never,
    )
    for prop in ("ipv4.dns-priority", "ipv6.dns-priority"):
        try:
            # Negative: only this connection's DNS servers answer, so names are
            # not asked of the local network behind the VPN's back.
            nm("connection", "modify", "uuid", uuid, prop, "0" if include else "-100")
        except RuntimeError:
            pass  # a NetworkManager without that property
    if fallback_dns and not include:
        # This server brought no DNS servers last time. With none, the guard
        # (which refuses plain DNS on every other interface) leaves the whole
        # computer unable to resolve a name. Never touch a profile that has
        # servers of its own.
        try:
            if not nm("-g", "ipv4.dns", "connection", "show", "uuid", uuid).strip():
                nm(
                    "connection",
                    "modify",
                    "uuid",
                    uuid,
                    "ipv4.dns",
                    ",".join(FALLBACK_DNS),
                )
        except RuntimeError:
            pass
    if kind == "wireguard":
        try:
            nm(
                "connection",
                "modify",
                "uuid",
                uuid,
                "wireguard.ip4-auto-default-route",
                "no" if include else "default",
            )
        except RuntimeError:
            pass  # older NetworkManager has no such property
    return include


def cmd_connect(uuid, creds=None, quiet=False):
    with locked() as s:
        profs = scan_profiles(s)
        prof = next((p for p in profs if p["uuid"] == uuid), None)
        if prof is None:
            raise RuntimeError("That server no longer exists")
        mode = effective_split(s)["mode"]
        forced = bool(s["profiles"].get(uuid, {}).get("forced"))
        s.update(wanted=uuid, last=uuid, tried=time.time())
        if not quiet:
            s.update(fails=0, gaveUp=False)
        for e in s["profiles"].setdefault(uuid, {}).get("endpoints", []):
            e["ips"] = endpoint_ips(e)  # resolved now, before the firewall closes
        no_dns = bool(s["profiles"][uuid].get("noDns"))
    try:
        if creds and creds[0] and creds[1]:
            store_credentials(uuid, *creds)
        elif prof["needsAuth"] and not creds:
            raise RuntimeError("This server needs a user name and password")
        forced = prepare_split(uuid, prof["type"], mode, forced, no_dns)
        with locked() as s:
            s["profiles"].setdefault(uuid, {})["forced"] = forced
        for other in scan_active():
            if other != uuid:
                run(["nmcli", "connection", "down", "uuid", other])
        with locked() as s:
            profs, act, *_ = snapshot(s, force=True)  # kill switch first
            unprotected = (
                s["fwError"]
                if s["settings"]["killswitch"] != "off" and Path(HELPER).exists()
                else ""
            )
        if unprotected:
            # The helper is installed but could not load the kill switch: do not
            # start a tunnel that would leak the moment it drops.
            raise RuntimeError("Not connecting without the kill switch: " + unprotected)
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
        raise VpnError(
            f"{e} ({hint})" if hint else str(e),
            failure_detail(prof, lines)
            + ("\n\n" + e.detail if getattr(e, "detail", "") else ""),
        )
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
    block = re.search(
        r"<auth-user-pass>\s*(.*?)\s*</auth-user-pass>", text, re.S | re.I
    )
    if block:
        lines = [l.strip() for l in block.group(1).splitlines() if l.strip()]
    else:
        m = re.search(
            r"""^\s*auth-user-pass\s+(?:"([^"]+)"|'([^']+)'|(\S+))""", text, re.M | re.I
        )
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
    data = parse_data(
        first(show("-f", "vpn.data", "connection", "show", "uuid", uuid), "vpn.data")
    )
    kind = data.get("connection-type", "")
    if "password" in kind:
        return
    nm(
        "connection",
        "modify",
        "uuid",
        uuid,
        "+vpn.data",
        "connection-type=" + ("password-tls" if kind == "tls" else "password"),
    )


def cmd_import(path):
    p = Path(path).expanduser()
    if not p.is_file() or p.stat().st_size > 2_000_000:
        raise RuntimeError("Choose a .ovpn or WireGuard .conf file")
    text = p.read_text(errors="replace")
    kind = (
        "wireguard" if re.search(r"^\s*\[Interface\]", text, re.M | re.I) else "openvpn"
    )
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
        raise VpnError(
            "NetworkManager did not accept that file",
            where + "\n\nnmcli said:\n" + (out.strip() or "(nothing)"),
        )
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


def fetch_list(url, timeout=20):
    """Fetch the list as bytes and decode leniently, so non-UTF-8 bytes in a
    damaged list are skipped instead of making the whole update fail."""
    try:
        p = subprocess.run(
            [
                "curl",
                "-fsSL",
                "--max-time",
                str(timeout),
                "--max-filesize",
                str(LIST_MAX_BYTES),
                "-A",
                "quickshell-vpn",
                url,
            ],
            capture_output=True,
            env=ENV,
            timeout=timeout + 5,
        )
    except FileNotFoundError:
        raise RuntimeError("Could not fetch the list: curl is not installed")
    except subprocess.TimeoutExpired:
        raise RuntimeError("Could not fetch the list: Timed out")
    if p.returncode != 0:
        err = p.stderr.decode("utf-8", "replace").strip()
        message = (err.splitlines() or [f"curl exit {p.returncode}"])[-1]
        raise RuntimeError("Could not fetch the list: " + message)
    if len(p.stdout) > LIST_MAX_BYTES:
        raise RuntimeError("That list is too large")
    return p.stdout.decode("utf-8", "replace")


def store_list_payload(item, parsed, now=None):
    now = now or time.time()
    item["rules"] = parsed["rules"]
    item["domains"] = parsed["domains"]
    item["skipped"] = parsed["skipped"]
    item["updated"] = now
    item["checked"] = now
    item["error"] = ""
    ips = item.setdefault("domainIps", {})
    for gone in set(ips) - set(item["domains"]):
        del ips[gone]


def read_list(url):
    parsed = parse_list(fetch_list(url))
    if not parsed["rules"] and not parsed["domains"]:
        raise RuntimeError("That list has no addresses or sites")
    return parsed


def record_list_error(item_id, message):
    with locked() as s:
        item = next((x for x in s["lists"] if x.get("id") == item_id), None)
        if item is not None:
            item["error"] = message
            item["checked"] = time.time()


def cmd_list(action, *a):
    if action == "add":
        url = valid_list_url(a[0] if a else "")
        with locked() as s:
            if any(x.get("url") == url for x in s["lists"]):
                raise RuntimeError("That list is already added")
        parsed = read_list(url)
        now = time.time()
        item = {
            "id": hashlib.sha1(url.encode()).hexdigest()[:8],
            "url": url,
            "enabled": False,
            "rules": [],
            "domains": [],
            "domainIps": {},
            "skipped": 0,
            "updated": 0,
            "checked": 0,
            "error": "",
        }
        store_list_payload(item, parsed, now)
        with locked() as s:
            if any(x.get("url") == url for x in s["lists"]):
                raise RuntimeError("That list is already added")
            s["lists"].append(item)
            snapshot(s, force=True)
        return {"ok": True, "id": item["id"]}
    if action == "update":
        item_id = a[0] if a else ""
        with locked() as s:
            item = next((x for x in s["lists"] if x.get("id") == item_id), None)
            if item is None:
                raise RuntimeError("That list no longer exists")
            url = item["url"]
        try:
            parsed = read_list(url)
        except RuntimeError as e:
            record_list_error(item_id, str(e))
            raise
        with locked() as s:
            item = next((x for x in s["lists"] if x.get("id") == item_id), None)
            if item is None:
                raise RuntimeError("That list no longer exists")
            before = (list(item.get("rules", [])), list(item.get("domains", [])))
            store_list_payload(item, parsed)
            changed = before != (item["rules"], item["domains"])
            snapshot(s, force=True)
        return {"ok": True, "changed": changed}
    if action == "enable":
        item_id = a[0] if a else ""
        value = a[1] if len(a) > 1 else ""
        if value not in ("yes", "no"):
            raise RuntimeError("Use yes or no to enable a list")
        with locked() as s:
            item = next((x for x in s["lists"] if x.get("id") == item_id), None)
            if item is None:
                raise RuntimeError("That list no longer exists")
            url = item["url"]
            need = value == "yes" and not (item.get("rules") or item.get("domains"))
        parsed = None
        if need:
            try:
                parsed = read_list(url)
            except RuntimeError as e:
                record_list_error(item_id, str(e))
                raise
        with locked() as s:
            item = next((x for x in s["lists"] if x.get("id") == item_id), None)
            if item is None:
                raise RuntimeError("That list no longer exists")
            if parsed is not None:
                store_list_payload(item, parsed)
            item["enabled"] = value == "yes"
            mode_key = "splitLists"
            if mode_key not in s["settings"]:
                s["settings"][mode_key] = s["settings"].get("split", "off")
            if value == "yes" and s["settings"][mode_key] == "off":
                s["settings"][mode_key] = "exclude"
            snapshot(s, force=True)
        return {"ok": True}
    if action == "del":
        item_id = a[0] if a else ""
        with locked() as s:
            s["lists"] = [x for x in s["lists"] if x.get("id") != item_id]
            snapshot(s, force=True)
        return {"ok": True}
    if action == "refresh":
        now = time.time()
        with locked() as s:
            due = [
                (x["id"], x["url"])
                for x in s.get("lists", [])
                if x.get("enabled") and list_due(x, now)
            ]
        updated = 0
        for item_id, url in due:
            try:
                parsed = read_list(url)
            except RuntimeError as e:
                record_list_error(item_id, str(e))
                continue
            with locked() as s:
                item = next((x for x in s["lists"] if x.get("id") == item_id), None)
                if item is not None:
                    store_list_payload(item, parsed)
                    updated += 1
        if updated:
            with locked() as s:
                snapshot(s, force=True)
        return {"ok": True, "updated": updated}
    raise RuntimeError(f"Unknown list action {action}")


def cmd_split(action, *a):
    with locked() as s:
        if action == "mode":
            if len(a) == 2:
                tab, value = a
                key = {"networks": "split", "lists": "splitLists", "apps": "splitApps"}.get(tab)
                if key is None:
                    raise RuntimeError(f"Unknown split tab {tab}")
                if value not in SPLIT_MODES:
                    raise RuntimeError(f"Unknown split mode {value}")
                s["settings"][key] = value
            elif len(a) == 1 and a[0] in SPLIT_MODES:
                # Legacy command: apply the mode to every split tab.
                for key in ("split", "splitLists", "splitApps"):
                    s["settings"][key] = a[0]
            else:
                raise RuntimeError("Use off, exclude or include for the split mode")
            snapshot(s, force=True)
            return {"ok": True}
        value = a[0] if a else ""
        if action == "add":
            value = value.strip()
            try:
                net = ipaddress.ip_network(value, strict=False)
            except ValueError:
                net = None
            if net is None:
                name = clean_domain(value)
                if not name:
                    raise RuntimeError(
                        "Enter an address like 192.168.1.0/24 or a site like example.com"
                    )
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
        elif action == "lan":
            for net in ("10.0.0.0/8", "172.16.0.0/12", "192.168.0.0/16"):
                if net in s["rules"]:
                    continue
                if len(s["rules"]) >= 64:
                    raise RuntimeError("That is the most networks allowed")
                s["rules"].append(net)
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
                s["apps"].append(
                    {"id": app_id, "name": name or command.split()[0], "cmd": command}
                )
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
    if cmd == "leaktest":
        return cmd_leaktest()
    if cmd == "servers":
        return cmd_servers()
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
    if cmd == "list":
        return cmd_list(*a)
    if cmd == "app":
        return cmd_app(*a)
    if cmd == "helper":
        return cmd_helper(*a)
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
    except Exception as e:  # a bug: keep the end of the traceback for the card
        tb = traceback.format_exc().strip().splitlines()
        print(
            json.dumps(
                {"error": f"{type(e).__name__}: {e}", "detail": "\n".join(tb[-8:])}
            )
        )
        sys.exit(1)
