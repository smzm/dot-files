#!/usr/bin/env python3
"""Root helper for the Quickshell VPN card: kill switch, split tunnel, app bypass.

It is installed to /usr/local/lib/quickshell/vpn-fw by install-vpn-helper.sh
and started through sudo. It takes one small JSON document on stdin, checks
every field, and only ever touches its own nftables table (qs_vpn), the
routing rules at priority 49 and 50, routing tables 47110 and 47111, the routes
that keep the whole system inside the tunnel (the two halves of the default
route and the host routes of the VPN servers), and, when asked, the DNS servers
and routing domain of the tunnel link in systemd-resolved. Excluded split networks
live in table 47111 and are selected by one rule, so traffic only checks a route
trie instead of walking one policy rule per network.

  apply            JSON config on stdin: load firewall table, rules, routes
  clear            remove everything this helper created
  boot             load the saved boot rules (called by systemd at startup)
  endpoints IFACE  print the WireGuard peer endpoints of IFACE
  ping             print {"ok": true, "version": N}
"""

import hashlib, ipaddress, json, os, re, shutil, signal, stat, subprocess, sys, time
from pathlib import Path

VERSION = 11  # 11: proxy DNS-mark loop exemption, sing-box 1.14.x line; 10: narrow proxy egress, fail-closed lifecycle
MAX_CIDRS = 8192
SING_BOX_VERSION = "1.14.9"  # the release this configuration was verified against
# The generated config only uses options of the 1.14 stable line (tun dns_mode
# needs 1.14.0). Patch releases keep that schema, so they are accepted; another
# minor line or a pre-release (1.15.0-beta, whose HTTP outbound changes) is not.
SING_BOX_MIN = (1, 14, 0)
SING_BOX_BELOW = (1, 15, 0)
SING_BOX_CANDIDATES = (
    "/usr/local/lib/quickshell/sing-box",
    "/usr/local/bin/sing-box",
    "/usr/bin/sing-box",
)
PROXY_DOH_SERVER = "1.1.1.1"
PROXY_DOH_SERVER_V6 = "2606:4700:4700::1111"
PROXY_DOH_NAME = "cloudflare-dns.com"
PROXY_ADDRESS = "172.19.0.1/30"
PROXY_ADDRESS_V6 = "fdfe:dcba:9876::1/126"
PROXY_MTU = 1500
PROXY_START_TIMEOUT = 8
TABLE = "qs_vpn"
MARK = 0x4A5F
# Set on the connections whose DNS was redirected into the tunnel (a conntrack mark, so
# it holds for every packet of the flow). After a rewrite the kernel re-routes the
# packet but the firewall chains of the same hook still see the old interface, so
# they accept this mark instead, and a chain at the last hook checks the real one.
CT_MARK = 0x4A5E
THROUGH_MARK = 0x4A60  # apps that must use the tunnel even when it is not the default
ROUTE_TABLE = 47110
EXCEPT_TABLE = 47111  # only the excluded destinations; a miss falls through to main
THROUGH_TABLE = 47112  # default route for apps marked to use the tunnel
DNS_TABLE = 47113
DNS_MARK = 0x4A61
PREF_DNS = 47
PREF_THROUGH, PREF_MARK, PREF_NET = 48, 49, 50
SAVE = Path(os.environ.get("QS_VPN_STATE", "/var/lib/quickshell-vpn"))

LAN4 = [
    "10.0.0.0/8",
    "172.16.0.0/12",
    "192.168.0.0/16",
    "169.254.0.0/16",
    "224.0.0.0/4",
    "255.255.255.255",
]
LAN6 = ["fe80::/10", "fc00::/7", "ff00::/8"]
LOCAL_IFACES = ["docker*", "br-*", "virbr*", "veth*"]

IFACE = re.compile(r"^[A-Za-z0-9_.=+-]{1,15}$")
TUNNEL_IFACE = re.compile(r"^(tun|tap|wg|ppp|nordlynx|proton|tailscale|zt|utun|qsproxy)")
CGROUP = re.compile(r"^[A-Za-z0-9_.@:-]+(/[A-Za-z0-9_.@:-]+)*$")
HOST = re.compile(
    r"^(?=.{1,253}$)[a-z0-9_](?:[a-z0-9_-]{0,61}[a-z0-9])?"
    r"(?:\.[a-z0-9_](?:[a-z0-9_-]{0,61}[a-z0-9])?)*$"
)
PROXY_TYPES = ("socks5", "https")
MODES = ("off", "exclude", "include")
# Refuse instead of dropping what the guard keeps off the other interfaces, so
# programs fall back to IPv4 or to the tunnel resolver at once instead of waiting
# for a timeout. Nothing leaves either way.
REJECT = "reject with icmpx type admin-prohibited"


class Invalid(ValueError):
    pass


def iface(value):
    if not isinstance(value, str) or not IFACE.match(value):
        raise Invalid(f"Bad interface name: {value!r}")
    return value


def hostname(value):
    if not isinstance(value, str):
        raise Invalid("Bad proxy host")
    try:
        ipaddress.ip_address(value)
        return value
    except ValueError:
        pass
    try:
        value = value.encode("idna").decode("ascii").lower()
    except UnicodeError:
        raise Invalid("Bad proxy host")
    if not HOST.match(value):
        raise Invalid("Bad proxy host")
    return value


def port(value):
    try:
        number = int(value)
    except (TypeError, ValueError):
        raise Invalid("Bad proxy port")
    if not (1 <= number <= 65535):
        raise Invalid("Bad proxy port")
    return number


def address(value):
    try:
        return str(ipaddress.ip_address(value))
    except ValueError:
        raise Invalid(f"Bad address: {value!r}")


def network(value):
    try:
        net = ipaddress.ip_network(value, strict=False)
    except ValueError:
        raise Invalid(f"Bad network: {value!r}")
    if net.prefixlen == 0:
        raise Invalid("A network that covers everything is not allowed")
    return net


def collapse_networks(values):
    """Canonical networks with duplicates and adjacent/overlapping prefixes
    merged, separately for IPv4 and IPv6. Never returns a /0."""
    groups = {4: [], 6: []}
    seen = {4: set(), 6: set()}
    for value in values or []:
        net = (
            value
            if isinstance(value, (ipaddress.IPv4Network, ipaddress.IPv6Network))
            else network(value)
        )
        if net.prefixlen and net not in seen[net.version]:
            seen[net.version].add(net)
            groups[net.version].append(net)
    out = []
    for version in (4, 6):
        if groups[version]:
            for net in ipaddress.collapse_addresses(groups[version]):
                if net.prefixlen == 0:
                    raise Invalid("A network that covers everything is not allowed")
                out.append(str(net))
    return out


def normalise(cfg):
    """Return a clean copy of the config, or raise Invalid."""
    if not isinstance(cfg, dict):
        raise Invalid("Config must be an object")
    ks, sp, bp, gd, fx, py = (
        cfg.get(k) or {} for k in ("ks", "split", "bypass", "guard", "fix", "proxy")
    )
    mode = sp.get("mode", "off")
    if mode not in MODES:
        raise Invalid(f"Bad split mode: {mode!r}")
    cidrs = collapse_networks(sp.get("cidrs") or [])
    if len(cidrs) > MAX_CIDRS:
        raise Invalid(f"Too many split networks (the maximum is {MAX_CIDRS})")
    out = {
        "ks": {
            "on": bool(ks.get("on")),
            "iface": iface(ks["iface"]) if ks.get("iface") else "",
            "lan": bool(ks.get("lan")),
            "dns": bool(ks.get("dns")),
            "persist": bool(ks.get("persist")),
            "endpoints": [address(e) for e in (ks.get("endpoints") or [])][:64],
        },
        "split": {
            "mode": mode,
            "cidrs": cidrs,
            "iface": iface(sp["iface"]) if sp.get("iface") else "",
            "gw": address(sp["gw"]) if sp.get("gw") else "",
            "dev": iface(sp["dev"]) if sp.get("dev") else "",
            "gw6": address(sp["gw6"]) if sp.get("gw6") else "",
            "dev6": iface(sp["dev6"]) if sp.get("dev6") else "",
        },
        "guard": {
            "on": bool(gd.get("on")),
            "iface": iface(gd["iface"]) if gd.get("iface") else "",
            "v6": bool(gd.get("v6")),
            "dns": bool(gd.get("dns")),
            "dns_servers": [address(a) for a in (gd.get("dns_servers") or [])][:4],
            # The resolver that every plain DNS query is sent to instead (IPv4 only).
            "redirect": [
                a
                for a in (address(a) for a in (gd.get("redirect") or []))
                if ":" not in a
            ][:1],
        },
        "fix": {
            "on": bool(fx.get("on")),
            "iface": iface(fx["iface"]) if fx.get("iface") else "",
            "gw": address(fx["gw"]) if fx.get("gw") else "",
            "dev": iface(fx["dev"]) if fx.get("dev") else "",
            "gw6": address(fx["gw6"]) if fx.get("gw6") else "",
            "dev6": iface(fx["dev6"]) if fx.get("dev6") else "",
        },
        "bypass": {
            "on": bool(bp.get("on")),
            "mode": bp.get("mode", "exclude"),
            "path": "",
            "gw": address(bp["gw"]) if bp.get("gw") else "",
            "dev": iface(bp["dev"]) if bp.get("dev") else "",
            "iface": iface(bp["iface"]) if bp.get("iface") else "",
            "v6": bool(bp.get("v6")),
        },
        "proxy": {
            "on": bool(py.get("on")),
            "bootstrap": bool(py.get("bootstrap")),
            "iface": iface(py["iface"]) if py.get("iface") else "",
            "type": "",
            "host": "",
            "port": 0,
            "server": address(py["server"]) if py.get("server") else "",
            "upstream_iface": iface(py["upstream_iface"]) if py.get("upstream_iface") else "",
            "upstream_gw": address(py["upstream_gw"]) if py.get("upstream_gw") else "",
            "bootstrap_iface": iface(py["bootstrap_iface"]) if py.get("bootstrap_iface") else "",
            "bootstrap_server": address(py["bootstrap_server"]) if py.get("bootstrap_server") else "",
            "bootstrap_gw": address(py["bootstrap_gw"]) if py.get("bootstrap_gw") else "",
            "username": "",
            "password": "",
        },
    }
    proxy = out["proxy"]
    if py.get("type") not in (None, ""):
        if py.get("type") not in PROXY_TYPES:
            raise Invalid("Bad proxy type")
        proxy["type"] = py["type"]
    if py.get("host") not in (None, ""):
        proxy["host"] = hostname(py["host"])
    if py.get("port") not in (None, "", 0):
        proxy["port"] = port(py["port"])
    for key, limit in (("username", 512), ("password", 1024)):
        value = py.get(key)
        if value in (None, ""):
            continue
        if not isinstance(value, str) or len(value) > limit or "\x00" in value:
            raise Invalid("Bad proxy credentials")
        proxy[key] = value
    if (proxy["username"] and not proxy["password"]) or (
        proxy["password"] and not proxy["username"]
    ):
        raise Invalid("Proxy username and password must be provided together")
    if proxy["on"] and not (
        proxy["iface"]
        and proxy["type"]
        and proxy["host"]
        and proxy["port"]
        and proxy["server"]
        and proxy["upstream_iface"]
    ):
        raise Invalid("Incomplete proxy configuration")
    if proxy["bootstrap"] and not (
        proxy["iface"] and proxy["type"] and proxy["host"] and proxy["port"]
        and proxy["upstream_iface"] and proxy["bootstrap_iface"] and proxy["bootstrap_server"]
    ):
        raise Invalid("Incomplete encrypted DNS bootstrap configuration")
    if proxy["bootstrap"] and proxy["bootstrap_server"] not in (PROXY_DOH_SERVER, PROXY_DOH_SERVER_V6):
        raise Invalid("Bootstrap DNS server must be one of the pinned Cloudflare addresses")
    if proxy["bootstrap"] and proxy["bootstrap_gw"] and (
        (":" in proxy["bootstrap_gw"]) != (":" in proxy["bootstrap_server"])
    ):
        raise Invalid("Bootstrap gateway address family does not match the DNS server")
    if proxy["bootstrap"] and (not proxy["bootstrap_iface"] or not proxy["upstream_iface"]):
        raise Invalid("Incomplete encrypted DNS bootstrap route")
    if proxy["on"] and proxy["bootstrap"]:
        raise Invalid("Proxy cannot be starting and bootstrapping at the same time")
    if proxy["on"] or proxy["bootstrap"]:
        # Do not rely on the user-space controller to remember this invariant.
        # A proxy can never safely revert to the host's ordinary default route.
        out["ks"]["on"] = True
        out["ks"]["iface"] = proxy["iface"]
        out["ks"]["dns"] = True
    if proxy["on"] or proxy["bootstrap"]:
        if proxy["upstream_iface"] == proxy["iface"] or TUNNEL_IFACE.match(proxy["upstream_iface"]):
            raise Invalid("Proxy bootstrap and outbound sockets must use a physical uplink, not a tunnel")
    if proxy["bootstrap"] and TUNNEL_IFACE.match(proxy["bootstrap_iface"]):
        raise Invalid("Encrypted DNS bootstrap must use a physical uplink, not a tunnel")
    if proxy["on"]:
        server_ip = ipaddress.ip_address(proxy["server"])
        if (server_ip.is_unspecified or server_ip.is_reserved or server_ip.is_loopback
                or server_ip.is_link_local or server_ip.is_multicast):
            raise Invalid("Proxy server address is not externally reachable")
        if proxy["upstream_gw"] and (
            (":" in proxy["upstream_gw"]) != (server_ip.version == 6)
        ):
            raise Invalid("Proxy gateway address family does not match the server")
    if not out["guard"]["iface"]:
        out["guard"]["on"] = False
        out["guard"]["dns_servers"] = []
        out["guard"]["redirect"] = []
    fix = out["fix"]
    # The default route is only forced onto the tunnel when the servers keep a
    # way out of it, otherwise the tunnel's own packets would loop into itself.
    if not (
        fix["iface"] and fix["dev"]
        and (out["ks"]["endpoints"] or proxy["on"])
    ):
        fix["on"] = False
    if out["bypass"]["mode"] not in ("exclude", "include"):
        raise Invalid(f"Bad app routing mode: {out['bypass']['mode']!r}")
    if out["bypass"]["on"]:
        path = str(bp.get("path") or "")
        if not CGROUP.match(path) or ".." in path.split("/"):
            raise Invalid("Bad cgroup path")
        out["bypass"]["path"] = path
        if out["bypass"]["mode"] == "exclude":
            if not out["bypass"]["dev"]:
                out["bypass"]["on"] = False
            out["bypass"]["iface"] = ""
            out["bypass"]["v6"] = False
        else:
            if not out["bypass"]["iface"]:
                out["bypass"]["on"] = False
            out["bypass"]["gw"] = ""
            out["bypass"]["dev"] = ""
            if not out["bypass"]["iface"]:
                out["bypass"]["v6"] = False
    return out


def members(items):
    return "{ " + ", ".join(items) + " }"


def by_family(items):
    v4 = [i for i in items if ":" not in i]
    return v4, [i for i in items if ":" in i]


def split_sets(sp):
    """Named interval sets shared by every chain, so the split networks are
    parsed once and looked up as a tree rather than repeated inline."""
    c4, c6 = by_family(sp["cidrs"])
    body = []
    for name, kind, items in (("split4", "ipv4_addr", c4), ("split6", "ipv6_addr", c6)):
        if not items:
            continue
        body += [
            f"  set {name} {{",
            f"    type {kind}",
            "    flags interval",
            "    auto-merge",
            "    elements = {",
        ]
        for i, item in enumerate(items):
            body.append(f"      {item}" + ("," if i + 1 < len(items) else ""))
        body += ["    }", "  }"]
    return body


def proxy_egress_rules(proxy):
    """Return the minimum direct-egress exceptions needed by sing-box.

    HTTPS CONNECT uses one TCP port. SOCKS5 may negotiate a UDP ASSOCIATE
    relay on the proxy server address, whose relay port is selected by the
    server, so UDP is allowed only to that same pinned address. Neither mode
    gets a broad endpoint-IP exception.
    """
    if not proxy["on"]:
        return []
    address_rule = "ip6 daddr" if ":" in proxy["server"] else "ip daddr"
    rules = [
        f"{address_rule} {proxy['server']} tcp dport {proxy['port']} accept"
    ]
    if proxy["type"] == "socks5":
        rules.append(f"{address_rule} {proxy['server']} udp accept")
    return rules


def build_ruleset(c, boot=False):
    """The nft script for config `c`. `boot` leaves out the app bypass chain,
    because the app cgroup does not exist yet while the system is starting."""
    ks, sp, bp = c["ks"], c["split"], c["bypass"]
    lines = [f"table inet {TABLE}", f"delete table inet {TABLE}"]
    body = []

    if sp["mode"] != "off" and sp["cidrs"]:
        body += split_sets(sp)

    if bp["on"] and not boot:
        level = len(bp["path"].split("/"))
        app_mark = THROUGH_MARK if bp["mode"] == "include" else MARK
        body += [
            "  chain appmark {",
            "    type route hook output priority mangle; policy accept;",
            f'    socket cgroupv2 level {level} "{bp["path"]}" meta mark set {app_mark:#x}',
            "  }",
        ]

    gd = c["guard"]
    protect = sp["mode"] != "include"
    redirect = bool(gd["on"] and protect and not boot and gd["dns"] and gd["redirect"])
    if ks["on"]:
        include = sp["mode"] == "include"
        body += [
            "  chain killswitch {",
            f"    type filter hook output priority -10; policy {'accept' if include else 'drop'};",
            '    oifname "lo" accept',
        ]
        if ks["iface"]:
            body.append(f'    oifname "{ks["iface"]}" accept')
        body.extend("    " + rule for rule in proxy_egress_rules(c["proxy"]))
        if redirect:
            body.append(f"    ct mark {CT_MARK:#x} accept")
        if bp["on"] and not boot and bp["mode"] == "exclude":
            # A bypassed app skips the tunnel even when the rest of the
            # system is in include mode and an included network would drop.
            body.append(f"    meta mark {MARK:#x} accept")
        v4, v6 = by_family(ks["endpoints"])
        if v4:
            body.append(f"    ip daddr {members(v4)} accept")
        if v6:
            body.append(f"    ip6 daddr {members(v6)} accept")
        c4, c6 = by_family(sp["cidrs"])
        if include:
            # Only the listed networks are protected: they may not leave
            # through anything but the tunnel.
            if c4:
                body.append("    ip daddr @split4 drop")
            if c6:
                body.append("    ip6 daddr @split6 drop")
            if bp["on"] and not boot and bp["mode"] == "include":
                body.append(f"    meta mark {THROUGH_MARK:#x} drop")
        else:
            if sp["mode"] == "exclude":
                if c4:
                    body.append("    ip daddr @split4 accept")
                if c6:
                    body.append("    ip6 daddr @split6 accept")
            body += [
                "    udp sport 68 udp dport 67 accept",
                "    udp sport 546 udp dport 547 accept",
            ]
            if ks["dns"] and ks["iface"]:
                # Only once the tunnel is up: while it is still connecting
                # the VPN client may need the local resolver for its server.
                body.append(
                    f"    meta l4proto {{ tcp, udp }} th dport {{ 53, 853 }} {REJECT}"
                )
            if ks["lan"]:
                body += [
                    f"    ip daddr {members(LAN4)} accept",
                    f"    ip6 daddr {members(LAN6)} accept",
                    "    icmpv6 type { nd-neighbor-solicit, nd-neighbor-advert, "
                    "nd-router-solicit, nd-router-advert } accept",
                ]
                body += [f'    oifname "{p}" accept' for p in LOCAL_IFACES]
            # What nothing above allowed is refused, so programs get an error at
            # once instead of hanging. The refusal goes to the program itself,
            # not onto the network; the policy stays `drop` as the backstop.
            body.append(f"    {REJECT}")
        body.append("  }")

    if gd["on"] and protect and not boot:
        if redirect:
            body += dns_redirect_chain(c)
        body += guard_chain(c)
    if c["proxy"]["on"] and not boot:
        # Run after the appmark chain: DNS for an explicitly bypassed app is
        # exempt, every other plain DNS / DoT flow gets its own policy mark.
        # The proxy's own connection is exempt first: a proxy listening on port
        # 53 or 853 would otherwise be marked into the TUN and loop into itself.
        body += [
            "  chain dnsmark {",
            "    type route hook output priority -149; policy accept;",
            *("    " + rule.replace(" accept", " return") for rule in proxy_egress_rules(c["proxy"])),
            f"    meta l4proto {{ tcp, udp }} th dport {{ 53, 853 }} meta mark != {MARK:#x} meta mark set {DNS_MARK:#x}",
            "  }",
        ]
    if (c["proxy"]["on"] or c["proxy"]["bootstrap"]) and not boot:
        # During bootstrap there is no TUN yet. Reject plain resolvers while
        # permitting only the pinned DoH bootstrap endpoint in the earlier
        # kill-switch / guard chain. Once connected, DNS is policy-routed to
        # the TUN and this chain verifies the actual egress interface.
        proxy_iface = c["proxy"]["iface"]
        body += [
            "  chain proxy_dns_guard {",
            "    type filter hook output priority -8; policy accept;",
            '    oifname "lo" accept',
            *("    " + rule for rule in proxy_egress_rules(c["proxy"])),
            f"    meta mark {MARK:#x} accept",
            f'    meta l4proto {{ tcp, udp }} th dport {{ 53, 853 }} oifname != "{proxy_iface}" {REJECT}',
            "  }",
        ]
    if c["proxy"]["bootstrap"]:
        # The bootstrap resolver is an IP literal reached over verified TLS.
        # Put the only direct TCP/443 exception before any split-include drop
        # or catch-all reject. Placing it after a final reject makes it dead code
        # (and outside the chain is invalid nft syntax).
        bootstrap_server = c["proxy"]["bootstrap_server"]
        family_rule = "ip6 daddr" if ":" in bootstrap_server else "ip daddr"
        rule = f"{family_rule} {bootstrap_server} tcp dport 443 accept"
        for chain_name in ("killswitch", "guard"):
            start = next(
                (i for i, line in enumerate(body) if line.startswith(f"  chain {chain_name} {{")),
                None,
            )
            if start is not None:
                # Both output chains have a loopback accept as their first rule.
                # Insert immediately after it, before broad include/drop rules.
                loopback = next(
                    (i for i in range(start + 1, len(body)) if body[i].strip() == 'oifname "lo" accept'),
                    None,
                )
                if loopback is not None:
                    body.insert(loopback + 1, "    " + rule)
    if (ks["on"] or (gd["on"] and not boot)) and protect:
        body += forward_chain(c, boot)

    if body:
        lines += [f"table inet {TABLE} {{"] + body + ["}"]
    return "\n".join(lines) + "\n"


def dns_redirect_chain(c):
    """Whatever resolver the system is set to use, its plain DNS goes to the
    tunnel's resolver instead. A system whose resolver is the router (or any
    server outside the tunnel) keeps working, and nothing is asked outside the
    tunnel. Works with systemd-resolved, resolv.conf or anything else, because
    it acts on the packets. Needs the kill switch's and the guard's own
    accepts for the tunnel, so it only rewrites what would otherwise be refused."""
    sp, bp, gd = c["split"], c["bypass"], c["guard"]
    body = [
        "  chain dnsredirect {",
        "    type nat hook output priority -100; policy accept;",
        '    oifname "lo" accept',
        f'    oifname "{gd["iface"]}" accept',
    ]
    if bp["on"] and bp["mode"] == "exclude":
        body.append(f"    meta mark {MARK:#x} accept")
    if sp["mode"] == "exclude":
        c4, c6 = by_family(sp["cidrs"])
        if c4:
            body.append("    ip daddr @split4 accept")
    body.append(f"    ip daddr {gd['redirect'][0]} accept")
    body += [
        f"    meta l4proto {{ tcp, udp }} th dport 53 ct mark set {CT_MARK:#x} dnat ip to {gd['redirect'][0]}",
        "  }",
        # The packet was routed with the source address of the old interface;
        # the VPN could not answer to it, so it takes the tunnel's own.
        "  chain dnssnat {",
        "    type nat hook postrouting priority srcnat; policy accept;",
        f'    ct mark {CT_MARK:#x} oifname "{gd["iface"]}" masquerade',
        "  }",
        # The last hook knows the real outgoing interface. A redirected query
        # that still is not leaving through the tunnel (a program bound to the
        # physical interface) is dropped here.
        "  chain dnsverify {",
        "    type filter hook postrouting priority 0; policy accept;",
        f'    ct mark {CT_MARK:#x} oifname != "{gd["iface"]}" drop',
        "  }",
    ]
    return body


def guard_chain(c):
    """While the tunnel is up, nothing may leave through another interface:
    no IPv6 when the tunnel has none, no plain DNS, and nothing else but the
    VPN servers, the local network and what the user excluded. This is
    independent of the kill switch, which is about the tunnel being gone."""
    ks, sp, bp, gd = c["ks"], c["split"], c["bypass"], c["guard"]
    body = [
        "  chain guard {",
        "    type filter hook output priority -9; policy accept;",
        '    oifname "lo" accept',
        f'    oifname "{gd["iface"]}" accept',
    ]
    body.extend("    " + rule for rule in proxy_egress_rules(c["proxy"]))
    if gd["dns"] and gd["redirect"]:
        body.append(f"    ct mark {CT_MARK:#x} accept")
    if bp["on"] and bp["mode"] == "exclude":
        body.append(f"    meta mark {MARK:#x} accept")
    v4, v6 = by_family(ks["endpoints"])
    if v4:
        body.append(f"    ip daddr {members(v4)} accept")
    if v6:
        body.append(f"    ip6 daddr {members(v6)} accept")
    if sp["mode"] == "exclude":
        c4, c6 = by_family(sp["cidrs"])
        if c4:
            body.append("    ip daddr @split4 accept")
        if c6:
            body.append("    ip6 daddr @split6 accept")
    if not gd["v6"]:
        local6 = ["fe80::/10", "ff00::/8"] + (["fc00::/7"] if ks["lan"] else [])
        body += [
            f"    ip6 daddr {members(local6)} accept",
            f"    meta nfproto ipv6 {REJECT}",
        ]
    if gd["dns"]:
        body.append(f"    meta l4proto {{ tcp, udp }} th dport {{ 53, 853 }} {REJECT}")
    # Whatever is left may not leave by another interface either. Without this,
    # a program that binds itself to the physical interface, or a route that
    # could not be added, would bypass the tunnel while the kill switch is off.
    body += [
        "    ip6 daddr { fe80::/10, ff00::/8 } accept",
        "    udp sport 68 udp dport 67 accept",
        "    udp sport 546 udp dport 547 accept",
    ]
    if ks["lan"]:
        body += [
            f"    ip daddr {members(LAN4)} accept",
            f"    ip6 daddr {members(LAN6)} accept",
        ]
        body += [f'    oifname "{p}" accept' for p in LOCAL_IFACES]
    body += [f"    {REJECT}", "  }"]
    return body


def forward_chain(c, boot=False):
    """Traffic passing through this machine (containers, VMs, a hotspot) may
    only leave through the tunnel, the local bridges, and what is excluded."""
    ks, sp, gd = c["ks"], c["split"], c["guard"]
    tunnel = ks["iface"] or gd["iface"]
    body = [
        "  chain forward {",
        "    type filter hook forward priority -10; policy accept;",
        '    oifname "lo" accept',
    ]
    if tunnel and not boot:
        body.append(f'    oifname "{tunnel}" accept')
    if sp["mode"] == "exclude":
        c4, c6 = by_family(sp["cidrs"])
        if c4:
            body.append("    ip daddr @split4 accept")
        if c6:
            body.append("    ip6 daddr @split6 accept")
    if ks["lan"]:
        body += [
            f"    ip daddr {members(LAN4)} accept",
            f"    ip6 daddr {members(LAN6)} accept",
        ]
    body += [f'    oifname "{p}" accept' for p in LOCAL_IFACES]
    body += ["    drop", "  }"]
    return body


def route_plan(c):
    """The `ip` commands for config `c`, as argument lists, and a list of
    warnings. Pure, so it can be tested without root."""
    sp, bp, fx = c["split"], c["bypass"], c["fix"]
    cmds, warn = [], []
    gw, dev = sp["gw"] or bp["gw"], sp["dev"] or bp["dev"]
    c4, c6 = by_family(sp["cidrs"])
    if bp["on"] and bp["mode"] == "exclude" and dev:
        route = ["ip", "-4", "route", "replace", "default"]
        route += ["via", gw] if gw and ":" not in gw else []
        cmds.append(route + ["dev", dev, "table", str(ROUTE_TABLE)])
        cmds.append(
            [
                "ip",
                "-4",
                "rule",
                "add",
                "pref",
                str(PREF_MARK),
                "fwmark",
                f"{MARK:#x}",
                "lookup",
                str(ROUTE_TABLE),
            ]
        )
    if bp["on"] and bp["mode"] == "include" and bp["iface"]:
        families = [("-4", "default")] + ([("-6", "default")] if bp["v6"] else [])
        for fam, dest in families:
            cmds.append(
                [
                    "ip",
                    fam,
                    "route",
                    "replace",
                    dest,
                    "dev",
                    bp["iface"],
                    "table",
                    str(THROUGH_TABLE),
                ]
            )
            cmds.append(
                [
                    "ip",
                    fam,
                    "rule",
                    "add",
                    "pref",
                    str(PREF_THROUGH),
                    "fwmark",
                    f"{THROUGH_MARK:#x}",
                    "lookup",
                    str(THROUGH_TABLE),
                ]
            )
    if sp["mode"] == "exclude":
        # The excluded destinations live in their own table and one rule sends
        # lookups there. Anything not in that table falls through to main (the
        # tunnel), and a packet checks a route trie instead of thousands of
        # policy rules. This keeps large rule lists fast.
        if c4 and sp["dev"]:
            for cidr in c4:
                route = ["ip", "-4", "route", "replace", cidr]
                if sp["gw"] and ":" not in sp["gw"]:
                    route += ["via", sp["gw"]]
                cmds.append(route + ["dev", sp["dev"], "table", str(EXCEPT_TABLE)])
            cmds.append(
                [
                    "ip",
                    "-4",
                    "rule",
                    "add",
                    "pref",
                    str(PREF_NET),
                    "lookup",
                    str(EXCEPT_TABLE),
                ]
            )
        if c6:
            if sp["dev6"]:
                for cidr in c6:
                    route = ["ip", "-6", "route", "replace", cidr]
                    if sp["gw6"]:
                        route += ["via", sp["gw6"]]
                    cmds.append(route + ["dev", sp["dev6"], "table", str(EXCEPT_TABLE)])
                cmds.append(
                    [
                        "ip",
                        "-6",
                        "rule",
                        "add",
                        "pref",
                        str(PREF_NET),
                        "lookup",
                        str(EXCEPT_TABLE),
                    ]
                )
            else:
                warn.append(
                    "IPv6 networks cannot be excluded: no IPv6 route outside the VPN"
                )
    proxy = c["proxy"]
    if proxy["bootstrap"]:
        # The only direct connection allowed while resolving a proxy hostname
        # is encrypted DoH to the pinned Cloudflare endpoint. A host route keeps
        # it off the not-yet-created TUN, including when a split include covers it.
        bootstrap_ip = ipaddress.ip_address(proxy["bootstrap_server"])
        fam = "-6" if bootstrap_ip.version == 6 else "-4"
        route = ["ip", fam, "route", "replace", f"{bootstrap_ip}/{128 if bootstrap_ip.version == 6 else 32}"]
        if proxy["bootstrap_gw"]:
            route += ["via", proxy["bootstrap_gw"]]
        cmds.append(route + ["dev", proxy["bootstrap_iface"]])
    if proxy["on"]:
        server_ip = ipaddress.ip_address(proxy["server"])
        fam = "-6" if server_ip.version == 6 else "-4"
        dest = f"{server_ip}/" + ("128" if server_ip.version == 6 else "32")
        route = ["ip", fam, "route", "replace", dest]
        if proxy["upstream_gw"]:
            route += ["via", proxy["upstream_gw"]]
        cmds.append(route + ["dev", proxy["upstream_iface"]])
        # Plain DNS and DNS-over-TLS are routed through the proxy even in
        # split include mode. The app-bypass mark is deliberately preserved.
        for fam in ("-4", "-6"):
            cmds.append(
                ["ip", fam, "route", "replace", "default", "dev", proxy["iface"], "table", str(DNS_TABLE)]
            )
            cmds.append(
                ["ip", fam, "rule", "add", "pref", str(PREF_DNS), "fwmark", f"{DNS_MARK:#x}", "lookup", str(DNS_TABLE)]
            )
    if fx["on"]:
        # The tunnel does not carry the default route by itself. Keep the VPN
        # servers reachable outside it, then take everything else in with two
        # routes that are more specific than any default route.
        for ip in c["ks"]["endpoints"]:
            if ":" in ip:
                if fx["dev6"]:
                    cmd = ["ip", "-6", "route", "replace", f"{ip}/128"]
                    cmds.append(
                        cmd
                        + (["via", fx["gw6"]] if fx["gw6"] else [])
                        + ["dev", fx["dev6"]]
                    )
            else:
                cmd = ["ip", "-4", "route", "replace", f"{ip}/32"]
                cmds.append(
                    cmd
                    + (["via", fx["gw"]] if fx["gw"] and ":" not in fx["gw"] else [])
                    + ["dev", fx["dev"]]
                )
        halves = [("-4", "0.0.0.0/1"), ("-4", "128.0.0.0/1")]
        if c["guard"]["v6"]:
            halves += [("-6", "::/1"), ("-6", "8000::/1")]
        for fam, net in halves:
            cmds.append(["ip", fam, "route", "replace", net, "dev", fx["iface"]])
    if sp["mode"] == "include" and sp["iface"]:
        for cidr in sp["cidrs"]:
            fam = ["-6"] if ":" in cidr else ["-4"]
            cmds.append(["ip", *fam, "route", "replace", cidr, "dev", sp["iface"]])
    return cmds, warn


def sh(*args, stdin=None):
    return subprocess.run(args, input=stdin, capture_output=True, text=True)


# --------------------------------------------------------- proxy engine


SYSFS = Path(os.environ.get("VPN_SYSFS", "/sys/class/net"))


def proxy_paths():
    return {
        "config": SAVE / "proxy-config.json",
        "log": SAVE / "proxy.log",
        "state": SAVE / "proxy-state.json",
    }


def redact(text, proxy):
    text = str(text or "")
    for value in (proxy.get("username", ""), proxy.get("password", "")):
        if value and len(value) >= 2:
            text = text.replace(value, "***")
    return text


def write_private(path, text, mode=0o600):
    path.parent.mkdir(parents=True, exist_ok=True)
    os.chmod(path.parent, 0o700)
    tmp = path.with_name(path.name + ".tmp")
    flags = os.O_WRONLY | os.O_CREAT | os.O_TRUNC
    if hasattr(os, "O_NOFOLLOW"):
        flags |= os.O_NOFOLLOW
    fd = os.open(tmp, flags, mode)
    try:
        with os.fdopen(fd, "w") as handle:
            handle.write(text)
        os.chmod(tmp, mode)
        tmp.replace(path)
    except BaseException:
        tmp.unlink(missing_ok=True)
        raise


def proc_start(pid):
    try:
        raw = Path(f"/proc/{int(pid)}/stat").read_text()
    except (OSError, ValueError):
        return ""
    end = raw.rfind(")")
    if end < 0:
        return ""
    fields = raw[end + 2 :].split()
    return fields[19] if len(fields) > 19 and fields[0] != "Z" else ""


def pid_alive(pid, start, config):
    try:
        pid = int(pid)
    except (TypeError, ValueError):
        return False
    if pid <= 1:
        return False
    state_dir = Path(f"/proc/{pid}")
    try:
        if state_dir.stat().st_uid != 0:
            return False
        raw = (state_dir / "stat").read_text()
        cmd = (state_dir / "cmdline").read_bytes()
    except OSError:
        return False
    end = raw.rfind(")")
    if end < 0:
        return False
    fields = raw[end + 2 :].split()
    if len(fields) <= 19 or fields[0] == "Z":
        return False
    if start and fields[19] != str(start):
        return False
    return b"sing-box" in cmd and str(config).encode() in cmd


def terminate_pid(pid, start="", timeout=3):
    config = proxy_paths()["config"]
    if not pid_alive(pid, start, config):
        return False
    try:
        os.kill(int(pid), signal.SIGTERM)
    except OSError:
        return False
    deadline = time.time() + timeout
    while time.time() < deadline:
        if not pid_alive(pid, start, config):
            return True
        time.sleep(0.05)
    try:
        os.kill(int(pid), signal.SIGKILL)
    except OSError:
        pass
    time.sleep(0.05)
    return not pid_alive(pid, start, config)


def read_proxy_state():
    try:
        state = json.loads(proxy_paths()["state"].read_text())
        return state if isinstance(state, dict) else {}
    except (OSError, ValueError):
        return {}


def proxy_log_tail(proxy, limit=8):
    try:
        lines = proxy_paths()["log"].read_text(errors="replace").splitlines()
    except OSError:
        return []
    return [
        redact(line.strip(), proxy)[:240] for line in lines[-limit:] if line.strip()
    ]


def stop_proxy(remove_log=True):
    paths = proxy_paths()
    state = read_proxy_state()
    # First try the PID recorded with its kernel start tick (protects against
    # PID reuse). If SIGKILL cannot stop it, retain the private config/state
    # and raise: callers must leave the firewall in place rather than silently
    # forgetting a still-running root proxy process.
    pid = state.get("pid", 0)
    start = state.get("start", "")
    if pid and pid_alive(pid, start, paths["config"]):
        terminate_pid(pid, start)
        if pid_alive(pid, start, paths["config"]):
            raise RuntimeError("The root sing-box process could not be stopped [firewall policy retained]")
    # Also cover a missing/corrupt state file by finding only a root process
    # that is running exactly this helper's private config path.
    config = str(paths["config"]).encode()
    try:
        pids = [p.name for p in Path("/proc").iterdir() if p.name.isdigit()]
    except OSError:
        pids = []
    for name in pids:
        try:
            proc = Path("/proc") / name
            if proc.stat().st_uid != 0:
                continue
            cmd = (proc / "cmdline").read_bytes()
        except OSError:
            continue
        if b"sing-box" in cmd and config in cmd:
            process_start = proc_start(int(name))
            terminate_pid(int(name), process_start)
            if pid_alive(int(name), process_start, paths["config"]):
                raise RuntimeError("An orphaned root sing-box process could not be stopped [firewall policy retained]")
    for key in ("config", "state"):
        paths[key].unlink(missing_ok=True)
    if remove_log:
        paths["log"].unlink(missing_ok=True)


def root_owned(path):
    """Only a root-owned, non-writable executable under root-owned paths may
    run as root. A user-writable binary here would be a privilege escalation."""
    try:
        resolved = Path(path).resolve(strict=True)
        st = resolved.stat()
    except OSError:
        return False
    if not stat.S_ISREG(st.st_mode) or st.st_uid != 0 or st.st_mode & 0o022:
        return False
    if not os.access(resolved, os.X_OK):
        return False
    for parent in (resolved.parent, *resolved.parent.parents):
        try:
            pst = parent.stat()
        except OSError:
            return False
        if pst.st_uid != 0 or pst.st_mode & 0o022:
            return False
        if parent == Path("/"):
            break
    return True


def sing_box_binary():
    candidates = list(SING_BOX_CANDIDATES)
    found = shutil.which("sing-box")
    if found:
        candidates.append(found)
    seen = set()
    for candidate in candidates:
        try:
            key = str(Path(candidate).resolve(strict=True))
        except OSError:
            continue
        if key in seen:
            continue
        seen.add(key)
        if root_owned(key):
            return key
    return ""


def sing_box_version_ok(text):
    """True for a plain release number inside the verified 1.14 line."""
    m = re.fullmatch(r"(\d+)\.(\d+)\.(\d+)", str(text or ""))
    if not m:
        return False
    number = tuple(int(part) for part in m.groups())
    return SING_BOX_MIN <= number < SING_BOX_BELOW


def sing_box_checked():
    binary = sing_box_binary()
    if not binary:
        raise RuntimeError(
            f"sing-box {SING_BOX_VERSION} (or a later 1.14.x release) is required for "
            "proxy profiles. Install the sing-box package for your distribution."
        )
    p = sh(binary, "version")
    m = re.search(r"sing-box version\s+(\S+)", p.stdout or "")
    found = m.group(1) if m else ""
    if p.returncode != 0 or not sing_box_version_ok(found):
        raise RuntimeError(
            f"sing-box 1.14.x (verified with {SING_BOX_VERSION}) is required for this "
            f"configuration (found {found or 'unknown'}). Install the current stable "
            "1.14 release from your distribution's package repository."
        )
    return binary


def proxy_interface_ready(name):
    if not (SYSFS / name).exists():
        return False
    p = sh("ip", "-j", "addr", "show", "dev", name)
    if p.returncode != 0:
        return False
    try:
        interfaces = json.loads(p.stdout)
    except (ValueError, TypeError):
        return False
    addresses = set()
    up = False
    for dev in interfaces:
        if "UP" not in (dev.get("flags") or []):
            continue
        up = True
        addresses.update(
            item.get("local")
            for item in dev.get("addr_info", [])
            if isinstance(item, dict)
        )
    return up and "172.19.0.1" in addresses and "fdfe:dcba:9876::1" in addresses


def proxy_config(proxy):
    kind = proxy["type"]
    outbound = {
        "type": "socks" if kind == "socks5" else "http",
        "tag": "proxy",
        # The server is a pre-resolved IP literal. This avoids system DNS
        # lookups for the upstream proxy and gives the firewall a host route.
        "server": proxy["server"],
        "server_port": int(proxy["port"]),
    }
    if kind == "socks5":
        outbound["version"] = "5"
    else:
        # HTTP CONNECT wrapped in TLS. Omitting `insecure` keeps Go's normal
        # trust store and hostname/IP SAN verification enabled.
        outbound["tls"] = {
            "enabled": True,
            "server_name": proxy["host"],
            "min_version": "1.2",
        }
    if proxy.get("username") and proxy.get("password"):
        outbound["username"] = proxy["username"]
        outbound["password"] = proxy["password"]
    return {
        "log": {"level": "error", "timestamp": True},
        "dns": {
            "servers": [
                {
                    "type": "https",
                    "tag": "dns-proxy",
                    "server": PROXY_DOH_SERVER,
                    "server_port": 443,
                    "path": "/dns-query",
                    "tls": {
                        "enabled": True,
                        "server_name": PROXY_DOH_NAME,
                        "min_version": "1.2",
                    },
                    # No DNS request leaves directly: DoH itself is detoured
                    # through the configured proxy outbound.
                    "detour": "proxy",
                }
            ],
            "final": "dns-proxy",
            "strategy": "prefer_ipv4",
        },
        "inbounds": [
            {
                "type": "tun",
                "tag": "tun-in",
                "interface_name": proxy["iface"],
                "address": [PROXY_ADDRESS, PROXY_ADDRESS_V6],
                "mtu": PROXY_MTU,
                # Routes and firewall stay owned by vpn-fw.py.
                "auto_route": False,
                "strict_route": False,
                "dns_mode": "disabled",
            }
        ],
        "outbounds": [outbound],
        "route": {
            "rules": [
                {"action": "sniff"},
                {"protocol": "dns", "action": "hijack-dns"},
                {"port": 53, "action": "hijack-dns"},
            ],
            "final": "proxy",
            # Pin sing-box's own sockets to the physical NIC. The helper also
            # installs a /32 or /128 route to the upstream proxy server.
            "auto_detect_interface": False,
            "default_interface": proxy["upstream_iface"],
        },
    }


def start_proxy(proxy):
    config = proxy_config(proxy)
    fingerprint = hashlib.sha256(
        json.dumps(config, sort_keys=True).encode()
    ).hexdigest()
    paths = proxy_paths()
    state = read_proxy_state()
    if (
        state.get("fingerprint") == fingerprint
        and pid_alive(state.get("pid", 0), state.get("start", ""), paths["config"])
        and proxy_interface_ready(proxy["iface"])
        and paths["config"].exists()
    ):
        return
    stop_proxy(remove_log=True)
    try:
        binary = sing_box_checked()
        write_private(paths["config"], json.dumps(config, indent=2), 0o600)
        check = sh(binary, "check", "-c", str(paths["config"]))
        if check.returncode != 0:
            lines = (check.stderr or check.stdout or "").strip().splitlines()
            detail = "\n".join(redact(line, proxy)[:240] for line in lines[-4:])
            raise RuntimeError(
                "sing-box rejected the proxy configuration"
                + (":\n" + detail if detail else "")
            )
        fd = os.open(paths["log"], os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
        try:
            os.chmod(paths["log"], 0o600)
            proc = subprocess.Popen(
                [binary, "run", "-c", str(paths["config"])],
                stdin=subprocess.DEVNULL,
                stdout=fd,
                stderr=subprocess.STDOUT,
                start_new_session=True,
                close_fds=True,
            )
        finally:
            os.close(fd)
        start = proc_start(proc.pid) or ""
        write_private(
            paths["state"],
            json.dumps(
                {
                    "pid": proc.pid,
                    "start": start,
                    "iface": proxy["iface"],
                    "type": proxy["type"],
                    "host": proxy["host"],
                    "port": proxy["port"],
                    "server": proxy["server"],
                    "fingerprint": fingerprint,
                }
            ),
            0o600,
        )
        deadline = time.time() + PROXY_START_TIMEOUT
        while time.time() < deadline:
            if proc.poll() is not None:
                break
            if proxy_interface_ready(proxy["iface"]):
                return
            time.sleep(0.1)
        rc = proc.poll()
        lines = proxy_log_tail(proxy)
        why = (
            "sing-box did not create its dual-stack tunnel interface"
            if rc is None
            else f"sing-box stopped (exit {rc})"
        )
        detail = "\n".join([why, *lines]) if lines else why
        raise RuntimeError("The proxy could not be started: " + detail)
    except BaseException:
        # Includes failure after Popen but before the state file is committed;
        # stop_proxy scans /proc for our exact private config path as a fallback.
        stop_proxy(remove_log=True)
        raise


def proxy_status():
    state = read_proxy_state()
    paths = proxy_paths()
    running = pid_alive(state.get("pid", 0), state.get("start", ""), paths["config"])
    iface_name = state.get("iface", "")
    iface_up = bool(running and IFACE.match(iface_name or "") and proxy_interface_ready(iface_name))
    return {
        "ok": True,
        "running": bool(running),
        "interface": iface_name if iface_up else "",
        "ready": iface_up,
        "type": state.get("type", "") if running else "",
    }


def clear_routes():
    for fam in ("-4", "-6"):
        p = sh("ip", "-j", fam, "rule", "show")
        rules = []
        if p.returncode == 0 and p.stdout.strip():
            try:
                rules = json.loads(p.stdout)
            except ValueError:
                rules = []
        lines = []
        for r in rules:
            pref = r.get("priority", r.get("pref"))
            if pref in (PREF_DNS, PREF_THROUGH, PREF_MARK, PREF_NET):
                lines.append(f"rule del pref {pref}")
        if lines:
            sh("ip", fam, "-batch", "-", stdin="\n".join(lines) + "\n")
    for fam in ("-4", "-6"):
        for table in (ROUTE_TABLE, EXCEPT_TABLE, THROUGH_TABLE, DNS_TABLE):
            sh("ip", fam, "route", "flush", "table", str(table))
    # Routes added for include mode in an earlier run.
    try:
        for cidr, dev in json.loads((SAVE / "routes.json").read_text()):
            fam = "-6" if ":" in cidr else "-4"
            sh("ip", fam, "route", "del", cidr, "dev", dev)
    except (OSError, ValueError):
        pass
    (SAVE / "routes.json").unlink(missing_ok=True)


def save(name, text):
    SAVE.mkdir(parents=True, exist_ok=True)
    os.chmod(SAVE, 0o700)
    tmp = SAVE / (name + ".tmp")
    tmp.write_text(text)
    os.chmod(tmp, 0o600)
    tmp.replace(SAVE / name)


def nft(script):
    p = sh("nft", "-f", "-", stdin=script)
    if p.returncode != 0:
        raise RuntimeError("nft: " + (p.stderr.strip().splitlines() or ["failed"])[-1])


def block_all_ruleset():
    """The last resort when the real rules cannot be loaded: nothing leaves the
    computer except loopback and DHCP, and nothing is forwarded."""
    return "\n".join(
        [
            f"table inet {TABLE}",
            f"delete table inet {TABLE}",
            f"table inet {TABLE} {{",
            "  chain killswitch {",
            "    type filter hook output priority -10; policy drop;",
            '    oifname "lo" accept',
            "    udp sport 68 udp dport 67 accept",
            "    udp sport 546 udp dport 547 accept",
            "  }",
            "  chain forward {",
            "    type filter hook forward priority -10; policy drop;",
            "  }",
            "}",
            "",
        ]
    )


def load_ruleset(c):
    """Load the rules and check they are really in force. A kill switch that
    failed to load must not look like one that works: on any failure the
    computer is closed (block-all) and the error is reported."""
    try:
        nft(build_ruleset(c))
        if c["ks"]["on"] and c["split"]["mode"] != "include":
            shown = sh("nft", "list", "chain", "inet", TABLE, "killswitch")
            if "policy drop" not in shown.stdout:
                raise RuntimeError("nft: the kill switch is not in force after loading")
    except RuntimeError as e:
        if not c["ks"]["on"]:
            raise
        try:
            nft(block_all_ruleset())
        except RuntimeError as closed:
            raise RuntimeError(
                f"{e}. The fallback that blocks all traffic failed too: {closed}"
            )
        raise RuntimeError(f"{e}. All traffic is blocked until this is fixed")


def tunnel_dns(c):
    """Give the tunnel's own link the DNS servers and make it the route for
    every name (`~.`), so plain DNS has a way out that the guard allows. Needed
    when the VPN pushes no DNS servers: the guard refuses DNS on every other
    interface, and without this nothing on the computer could resolve a name."""
    gd = c["guard"]
    if not (gd["on"] and gd["iface"] and gd["dns_servers"]):
        return []
    if shutil.which("resolvectl") is None:
        return [
            "DNS servers could not be set on the tunnel: resolvectl is not installed"
        ]
    dev, warn = gd["iface"], []
    for args in (
        ["dns", dev, *gd["dns_servers"]],
        ["domain", dev, "~."],
        ["default-route", dev, "yes"],
    ):
        p = sh("resolvectl", *args)
        if p.returncode != 0:
            warn.append(
                "resolvectl "
                + args[0]
                + ": "
                + (p.stderr.strip().splitlines() or ["failed"])[-1]
            )
    sh("resolvectl", "flush-caches")
    if not warn:
        save("dns.json", json.dumps({"iface": dev}))
    return warn


def revert_dns():
    try:
        dev = json.loads((SAVE / "dns.json").read_text())["iface"]
        if IFACE.match(dev):
            sh("resolvectl", "revert", dev)
    except (OSError, ValueError, KeyError, TypeError):
        pass
    (SAVE / "dns.json").unlink(missing_ok=True)


def verify_proxy_routes(c):
    """Verify every route that makes the proxy fail closed rather than fall back."""
    proxy = c["proxy"]
    if not proxy["on"]:
        return
    if not proxy_interface_ready(proxy["iface"]):
        raise RuntimeError("The proxy TUN is not ready with IPv4 and IPv6 addresses")
    for fam in ("-4", "-6"):
        route = sh("ip", fam, "route", "show", "table", str(DNS_TABLE), "default")
        if route.returncode != 0 or f"dev {proxy['iface']}" not in route.stdout:
            raise RuntimeError(f"Proxy DNS route is missing for {fam}")
        rules = sh("ip", fam, "rule", "show")
        expected = rf"fwmark\s+{DNS_MARK:#x}\s+lookup\s+{DNS_TABLE}\b"
        if rules.returncode != 0 or not re.search(expected, rules.stdout):
            raise RuntimeError(f"Proxy DNS policy rule is missing for {fam}")
    # sing-box's upstream socket must remain reachable through the physical NIC,
    # even after the two /1 routes take over the main table.
    route = sh("ip", "-j", "route", "get", proxy["server"])
    try:
        route_data = json.loads(route.stdout)[0] if route.returncode == 0 else {}
    except (ValueError, IndexError, TypeError):
        route_data = {}
    if route_data.get("dev") != proxy["upstream_iface"]:
        raise RuntimeError("The proxy server host route is missing from the physical uplink")
    if c["fix"]["on"]:
        for fam, prefix in (("-4", "0.0.0.0/1"), ("-4", "128.0.0.0/1"), ("-6", "::/1"), ("-6", "8000::/1")):
            route = sh("ip", fam, "route", "show", prefix)
            if route.returncode != 0 or f"dev {proxy['iface']}" not in route.stdout:
                raise RuntimeError(f"System-wide proxy route is missing: {prefix}")


def apply(c):
    # Install the blocking policy before checking or starting sing-box. Even
    # a missing binary or invalid config must not expose the physical route.
    load_ruleset(c)
    try:
        clear_routes()
        if c["proxy"]["on"]:
            sing_box_checked()
            start_proxy(c["proxy"])
        else:
            stop_proxy(remove_log=True)
        cmds, warn = route_plan(c)
        added = []
        batches = {}
        for cmd in cmds:
            if len(cmd) >= 4 and cmd[2:4] == ["route", "replace"] and cmd[-2] == "dev":
                added.append([cmd[4], cmd[-1]])
            fam = cmd[1] if len(cmd) > 1 and cmd[1] in ("-4", "-6") else "-4"
            batches.setdefault(fam, []).append(" ".join(cmd[2:]))
        # Persist every helper-owned route before applying any batch. `ip -force
        # -batch` may apply a prefix and then fail; saving first lets the next
        # apply/disconnect remove even that partially installed prefix.
        if added:
            save("routes.json", json.dumps(added))
        route_errors = []
        for fam, lines in batches.items():
            p = sh("ip", fam, "-force", "-batch", "-", stdin="\n".join(lines) + "\n")
            if p.returncode != 0:
                route_errors.append((p.stderr.strip().splitlines() or ["ip failed"])[-1])
        if route_errors:
            raise RuntimeError(route_errors[0])
        if not c["guard"]["dns_servers"]:
            revert_dns()
        warn += tunnel_dns(c)
        if c["proxy"]["on"]:
            verify_proxy_routes(c)
        # Rules that must be in place before the network comes up at boot.
        if c["ks"]["on"] and c["ks"]["persist"]:
            save("ks.nft", build_ruleset(c, boot=True))
        else:
            (SAVE / "ks.nft").unlink(missing_ok=True)
        return {"ok": True, "warnings": warn, "version": VERSION}
    except Exception as error:
        # The nft policy was loaded successfully before reaching this point.
        # The controller uses this marker to keep its kill-switch state truthful.
        raise RuntimeError(f"{error} [firewall policy installed]")


def clear():
    stop_proxy(remove_log=True)
    sh("nft", "delete", "table", "inet", TABLE)
    clear_routes()
    revert_dns()
    (SAVE / "ks.nft").unlink(missing_ok=True)
    return {"ok": True}


def boot():
    saved = SAVE / "ks.nft"
    if saved.exists():
        nft(saved.read_text())
    return {"ok": True}


def endpoints(dev):
    p = sh("wg", "show", iface(dev), "endpoints")
    out = []
    for line in p.stdout.splitlines():
        _, _, ep = line.partition("\t")
        m = re.match(r"^\[?([0-9a-fA-F:.]+)\]?:(\d+)$", ep.strip())
        if m:
            out.append({"ip": address(m.group(1)), "port": int(m.group(2))})
    return {"endpoints": out}


def main(argv):
    cmd = argv[0] if argv else ""
    if cmd == "ping":
        return {"ok": True, "version": VERSION}
    if os.geteuid() != 0:
        raise RuntimeError("The helper must run as root")
    if cmd == "apply":
        # Large rule lists make a config of a few hundred kilobytes. If parsing
        # or validation fails but the caller requested a kill switch, install a
        # block-all policy rather than leaving a possibly-open previous state.
        raw = json.loads(sys.stdin.read(4_000_000))
        try:
            clean = normalise(raw)
        except (Invalid, ValueError, TypeError) as error:
            proxy_requested = (
                isinstance(raw, dict)
                and isinstance(raw.get("proxy"), dict)
                and bool(raw["proxy"].get("on") or raw["proxy"].get("bootstrap"))
            )
            kill_switch_requested = (
                isinstance(raw, dict)
                and isinstance(raw.get("ks"), dict)
                and bool(raw["ks"].get("on"))
            )
            if proxy_requested or kill_switch_requested:
                try:
                    nft(block_all_ruleset())
                except RuntimeError as blocked:
                    raise RuntimeError(f"{error}. Block-all fallback failed: {blocked}")
                raise RuntimeError(f"{error}. All traffic is blocked until this is fixed")
            raise
        return apply(clean)
    if cmd == "clear":
        return clear()
    if cmd == "proxy-status":
        return proxy_status()
    if cmd == "boot":
        return boot()
    if cmd == "endpoints" and len(argv) == 2:
        return endpoints(argv[1])
    raise RuntimeError(f"Unknown command {cmd!r}")


if __name__ == "__main__":
    try:
        print(json.dumps(main(sys.argv[1:])))
    except (Invalid, RuntimeError, ValueError) as e:
        print(json.dumps({"error": str(e)}))
        sys.exit(1)
