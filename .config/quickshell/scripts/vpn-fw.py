#!/usr/bin/env python3
"""Root helper for the Quickshell VPN card: kill switch, split tunnel, app bypass.

It is installed to /usr/local/lib/quickshell/vpn-fw by install-vpn-helper.sh
and started through sudo. It takes one small JSON document on stdin, checks
every field, and only ever touches its own nftables table (qs_vpn), the
routing rules at priority 49 and 50, routing table 47110, and the routes that
keep the whole system inside the tunnel (the two halves of the default route
and the host routes of the VPN servers).

  apply            JSON config on stdin: load firewall table, rules, routes
  clear            remove everything this helper created
  boot             load the saved boot rules (called by systemd at startup)
  endpoints IFACE  print the WireGuard peer endpoints of IFACE
  ping             print {"ok": true, "version": N}
"""
import ipaddress, json, os, re, subprocess, sys
from pathlib import Path

VERSION = 2          # 2: guard and forward chains, forced default route, IPv6 exclusion
TABLE = "qs_vpn"
MARK = 0x4A5F
ROUTE_TABLE = 47110
PREF_MARK, PREF_NET = 49, 50
SAVE = Path(os.environ.get("QS_VPN_STATE", "/var/lib/quickshell-vpn"))

LAN4 = ["10.0.0.0/8", "172.16.0.0/12", "192.168.0.0/16", "169.254.0.0/16",
        "224.0.0.0/4", "255.255.255.255"]
LAN6 = ["fe80::/10", "fc00::/7", "ff00::/8"]
LOCAL_IFACES = ["docker*", "br-*", "virbr*", "veth*"]

IFACE = re.compile(r"^[A-Za-z0-9_.=+-]{1,15}$")
CGROUP = re.compile(r"^[A-Za-z0-9_.@:-]+(/[A-Za-z0-9_.@:-]+)*$")
MODES = ("off", "exclude", "include")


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
    return str(net)


def normalise(cfg):
    """Return a clean copy of the config, or raise Invalid."""
    if not isinstance(cfg, dict):
        raise Invalid("Config must be an object")
    ks, sp, bp, gd, fx = (cfg.get(k) or {} for k in ("ks", "split", "bypass", "guard", "fix"))
    mode = sp.get("mode", "off")
    if mode not in MODES:
        raise Invalid(f"Bad split mode: {mode!r}")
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
            "cidrs": [network(c) for c in (sp.get("cidrs") or [])][:256],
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
            "path": "",
            "gw": address(bp["gw"]) if bp.get("gw") else "",
            "dev": iface(bp["dev"]) if bp.get("dev") else "",
        },
    }
    if not out["guard"]["iface"]:
        out["guard"]["on"] = False
    fix = out["fix"]
    # The default route is only forced onto the tunnel when the servers keep a
    # way out of it, otherwise the tunnel's own packets would loop into itself.
    if not (fix["iface"] and fix["dev"] and out["ks"]["endpoints"]):
        fix["on"] = False
    if out["bypass"]["on"]:
        path = str(bp.get("path") or "")
        if not CGROUP.match(path) or ".." in path.split("/"):
            raise Invalid("Bad cgroup path")
        out["bypass"]["path"] = path
        if not out["bypass"]["dev"]:
            out["bypass"]["on"] = False
    return out


def members(items):
    return "{ " + ", ".join(items) + " }"


def by_family(items):
    v4 = [i for i in items if ":" not in i]
    return v4, [i for i in items if ":" in i]


def build_ruleset(c, boot=False):
    """The nft script for config `c`. `boot` leaves out the app bypass chain,
    because the app cgroup does not exist yet while the system is starting."""
    ks, sp, bp = c["ks"], c["split"], c["bypass"]
    lines = [f"table inet {TABLE}", f"delete table inet {TABLE}"]
    body = []

    if bp["on"] and not boot:
        level = len(bp["path"].split("/"))
        body += ["  chain appmark {",
                 "    type route hook output priority mangle; policy accept;",
                 f'    socket cgroupv2 level {level} "{bp["path"]}" meta mark set {MARK:#x}',
                 "  }"]

    if ks["on"]:
        include = sp["mode"] == "include"
        body += ["  chain killswitch {",
                 f"    type filter hook output priority -10; policy {'accept' if include else 'drop'};",
                 '    oifname "lo" accept']
        if ks["iface"]:
            body.append(f'    oifname "{ks["iface"]}" accept')
        if bp["on"] and not boot and not include:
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
                body.append(f"    ip daddr {members(c4)} drop")
            if c6:
                body.append(f"    ip6 daddr {members(c6)} drop")
        else:
            if sp["mode"] == "exclude":
                if c4:
                    body.append(f"    ip daddr {members(c4)} accept")
                if c6:
                    body.append(f"    ip6 daddr {members(c6)} accept")
            body += ["    udp sport 68 udp dport 67 accept",
                     "    udp sport 546 udp dport 547 accept"]
            if ks["dns"] and ks["iface"]:
                # Only once the tunnel is up: while it is still connecting
                # the VPN client may need the local resolver for its server.
                body.append("    meta l4proto { tcp, udp } th dport { 53, 853 } drop")
            if ks["lan"]:
                body += [f"    ip daddr {members(LAN4)} accept",
                         f"    ip6 daddr {members(LAN6)} accept",
                         "    icmpv6 type { nd-neighbor-solicit, nd-neighbor-advert, "
                         "nd-router-solicit, nd-router-advert } accept"]
                body += [f'    oifname "{p}" accept' for p in LOCAL_IFACES]
        body.append("  }")

    gd = c["guard"]
    protect = sp["mode"] != "include"
    if gd["on"] and protect and not boot:
        body += guard_chain(c)
    if (ks["on"] or (gd["on"] and not boot)) and protect:
        body += forward_chain(c, boot)

    if body:
        lines += [f"table inet {TABLE} {{"] + body + ["}"]
    return "\n".join(lines) + "\n"


def guard_chain(c):
    """While the tunnel is up, nothing may leave through another interface by
    a side door: no IPv6 when the tunnel has none, and no plain DNS. This is
    independent of the kill switch, which is about the tunnel being gone."""
    ks, sp, bp, gd = c["ks"], c["split"], c["bypass"], c["guard"]
    body = ["  chain guard {",
            "    type filter hook output priority -9; policy accept;",
            '    oifname "lo" accept',
            f'    oifname "{gd["iface"]}" accept']
    if bp["on"]:
        body.append(f"    meta mark {MARK:#x} accept")
    v4, v6 = by_family(ks["endpoints"])
    if v4:
        body.append(f"    ip daddr {members(v4)} accept")
    if v6:
        body.append(f"    ip6 daddr {members(v6)} accept")
    if sp["mode"] == "exclude":
        c4, c6 = by_family(sp["cidrs"])
        if c4:
            body.append(f"    ip daddr {members(c4)} accept")
        if c6:
            body.append(f"    ip6 daddr {members(c6)} accept")
    if not gd["v6"]:
        local6 = ["fe80::/10", "ff00::/8"] + (["fc00::/7"] if ks["lan"] else [])
        body += [f"    ip6 daddr {members(local6)} accept",
                 "    meta nfproto ipv6 drop"]
    if gd["dns"]:
        body.append("    meta l4proto { tcp, udp } th dport { 53, 853 } drop")
    body.append("  }")
    return body


def forward_chain(c, boot=False):
    """Traffic passing through this machine (containers, VMs, a hotspot) may
    only leave through the tunnel, the local bridges, and what is excluded."""
    ks, sp, gd = c["ks"], c["split"], c["guard"]
    tunnel = ks["iface"] or gd["iface"]
    body = ["  chain forward {",
            "    type filter hook forward priority -10; policy accept;",
            '    oifname "lo" accept']
    if tunnel and not boot:
        body.append(f'    oifname "{tunnel}" accept')
    if sp["mode"] == "exclude":
        c4, c6 = by_family(sp["cidrs"])
        if c4:
            body.append(f"    ip daddr {members(c4)} accept")
        if c6:
            body.append(f"    ip6 daddr {members(c6)} accept")
    if ks["lan"]:
        body += [f"    ip daddr {members(LAN4)} accept",
                 f"    ip6 daddr {members(LAN6)} accept"]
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
    wants_table = (sp["mode"] == "exclude" and c4) or bp["on"]
    if wants_table and dev:
        route = ["ip", "-4", "route", "replace", "default"]
        route += ["via", gw] if gw and ":" not in gw else []
        cmds.append(route + ["dev", dev, "table", str(ROUTE_TABLE)])
        if sp["mode"] == "exclude":
            for cidr in c4:
                cmds.append(["ip", "-4", "rule", "add", "pref", str(PREF_NET),
                             "to", cidr, "lookup", str(ROUTE_TABLE)])
        if bp["on"]:
            cmds.append(["ip", "-4", "rule", "add", "pref", str(PREF_MARK),
                         "fwmark", f"{MARK:#x}", "lookup", str(ROUTE_TABLE)])
    if sp["mode"] == "exclude" and c6:
        if sp["dev6"]:
            route = ["ip", "-6", "route", "replace", "default"]
            route += ["via", sp["gw6"]] if sp["gw6"] else []
            cmds.append(route + ["dev", sp["dev6"], "table", str(ROUTE_TABLE)])
            for cidr in c6:
                cmds.append(["ip", "-6", "rule", "add", "pref", str(PREF_NET),
                             "to", cidr, "lookup", str(ROUTE_TABLE)])
        else:
            warn.append("IPv6 networks cannot be excluded: no IPv6 route outside the VPN")
    if fx["on"]:
        # The tunnel does not carry the default route by itself. Keep the VPN
        # servers reachable outside it, then take everything else in with two
        # routes that are more specific than any default route.
        for ip in c["ks"]["endpoints"]:
            if ":" in ip:
                if fx["dev6"]:
                    cmd = ["ip", "-6", "route", "replace", f"{ip}/128"]
                    cmds.append(cmd + (["via", fx["gw6"]] if fx["gw6"] else []) + ["dev", fx["dev6"]])
            else:
                cmd = ["ip", "-4", "route", "replace", f"{ip}/32"]
                cmds.append(cmd + (["via", fx["gw"]] if fx["gw"] and ":" not in fx["gw"] else [])
                            + ["dev", fx["dev"]])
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
        for pref in (PREF_MARK, PREF_NET):
            for _ in range(80):
                if sh("ip", fam, "rule", "del", "pref", str(pref)).returncode != 0:
                    break
    sh("ip", "-4", "route", "flush", "table", str(ROUTE_TABLE))
    sh("ip", "-6", "route", "flush", "table", str(ROUTE_TABLE))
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


def apply(c):
    nft(build_ruleset(c))
    clear_routes()
    cmds, warn = route_plan(c)
    added = []
    for cmd in cmds:
        p = sh(*cmd)
        if p.returncode != 0:
            warn.append((p.stderr.strip().splitlines() or ["ip failed"])[-1])
        elif cmd[2:4] == ["route", "replace"] and cmd[-2] == "dev":
            added.append([cmd[4], cmd[-1]])
    if added:
        save("routes.json", json.dumps(added))
    # Rules that must be in place before the network comes up at boot.
    if c["ks"]["on"] and c["ks"]["persist"]:
        save("ks.nft", build_ruleset(c, boot=True))
    else:
        (SAVE / "ks.nft").unlink(missing_ok=True)
    return {"ok": True, "warnings": warn, "version": VERSION}


def clear():
    sh("nft", "delete", "table", "inet", TABLE)
    clear_routes()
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
        return apply(normalise(json.loads(sys.stdin.read(200_000))))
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
