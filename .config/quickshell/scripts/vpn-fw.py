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

import ipaddress, json, os, re, shutil, subprocess, sys
from pathlib import Path

VERSION = 7  # 7: per-tab split and apps forced through the VPN
MAX_CIDRS = 8192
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
CGROUP = re.compile(r"^[A-Za-z0-9_.@:-]+(/[A-Za-z0-9_.@:-]+)*$")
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
    ks, sp, bp, gd, fx = (
        cfg.get(k) or {} for k in ("ks", "split", "bypass", "guard", "fix")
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
    }
    if not out["guard"]["iface"]:
        out["guard"]["on"] = False
        out["guard"]["dns_servers"] = []
        out["guard"]["redirect"] = []
    fix = out["fix"]
    # The default route is only forced onto the tunnel when the servers keep a
    # way out of it, otherwise the tunnel's own packets would loop into itself.
    if not (fix["iface"] and fix["dev"] and out["ks"]["endpoints"]):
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
            if pref in (PREF_THROUGH, PREF_MARK, PREF_NET):
                lines.append(f"rule del pref {pref}")
        if lines:
            sh("ip", fam, "-batch", "-", stdin="\n".join(lines) + "\n")
    for fam in ("-4", "-6"):
        for table in (ROUTE_TABLE, EXCEPT_TABLE, THROUGH_TABLE):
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


def apply(c):
    load_ruleset(c)
    clear_routes()
    cmds, warn = route_plan(c)
    added = []
    batches = {}
    for cmd in cmds:
        if len(cmd) >= 4 and cmd[2:4] == ["route", "replace"] and cmd[-2] == "dev":
            added.append([cmd[4], cmd[-1]])
        fam = cmd[1] if len(cmd) > 1 and cmd[1] in ("-4", "-6") else "-4"
        batches.setdefault(fam, []).append(" ".join(cmd[2:]))
    for fam, lines in batches.items():
        # Keep going if one route is rejected: one bad entry must not leave all
        # the other split routes uninstalled.
        p = sh("ip", fam, "-force", "-batch", "-", stdin="\n".join(lines) + "\n")
        if p.returncode != 0:
            warn.append((p.stderr.strip().splitlines() or ["ip failed"])[-1])
    if added:
        save("routes.json", json.dumps(added))
    if not c["guard"]["dns_servers"]:
        revert_dns()
    warn += tunnel_dns(c)
    # Rules that must be in place before the network comes up at boot.
    if c["ks"]["on"] and c["ks"]["persist"]:
        save("ks.nft", build_ruleset(c, boot=True))
    else:
        (SAVE / "ks.nft").unlink(missing_ok=True)
    return {"ok": True, "warnings": warn, "version": VERSION}


def clear():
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
        # Large rule lists make a config of a few hundred kilobytes.
        return apply(normalise(json.loads(sys.stdin.read(4_000_000))))
    if cmd == "clear":
        return clear()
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
