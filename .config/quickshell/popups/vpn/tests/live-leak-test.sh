#!/bin/bash
# Live leak test. Needs root, nftables, iproute2 and a kernel with network
# namespaces and veth. It builds three namespaces (this computer, an "ISP"
# behind the physical interface, a "VPN" behind the tunnel), loads the REAL
# firewall rules through vpn-fw.py and counts the packets that reach the ISP.
# The control run has no rules, so it must leak; every protected run must show
# 0 packets on the ISP side. Run:  sudo bash popups/vpn/tests/live-leak-test.sh
set -u
S="$(cd "$(dirname "$0")/.." && pwd)"
cleanup(){ for n in host isp vpn; do ip netns del $n 2>/dev/null; done; pkill -f /tmp/srv.py 2>/dev/null; }
cleanup; rm -rf /tmp/qsstate; : > /tmp/isp.log; : > /tmp/vpn.log
ip netns add host && ip netns add isp && ip netns add vpn || { echo "NETNS UNAVAILABLE"; exit 3; }
ip link add phys0 type veth peer name phys1; ip link add tun0 type veth peer name tun1
ip link set phys0 netns host; ip link set phys1 netns isp; ip link set tun0 netns host; ip link set tun1 netns vpn
H="ip netns exec host"; I="ip netns exec isp"; V="ip netns exec vpn"
for n in host isp vpn; do ip netns exec $n ip link set lo up; ip netns exec $n sysctl -qw net.ipv6.conf.all.accept_ra=0 net.ipv6.conf.default.accept_ra=0 net.ipv6.conf.all.autoconf=0 net.ipv6.conf.default.autoconf=0 2>/dev/null; done
$H ip addr add 192.168.1.2/24 dev phys0; $H ip addr add 10.8.0.2/24 dev tun0
$I ip addr add 192.168.1.1/24 dev phys1; $V ip addr add 10.8.0.1/24 dev tun1
$H ip link set phys0 up; $H ip link set tun0 up; $I ip link set phys1 up; $V ip link set tun1 up
for ip in 1.1.1.1 8.8.8.8; do $I ip addr add $ip/32 dev lo; $V ip addr add $ip/32 dev lo; done
$H ip route add default via 10.8.0.1 dev tun0          # a full tunnel
$H ip route add 203.0.113.7/32 via 192.168.1.1 dev phys0 # the VPN server stays reachable outside
cat > /tmp/srv.py <<'EOF'
import socket, sys, threading
tag = sys.argv[1]; log = open(f"/tmp/{tag}.log", "a", buffering=1)
def udp():
    s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM); s.bind(("0.0.0.0", 53))
    while True:
        q, a = s.recvfrom(512); log.write(f"dns-query from {a[0]}\n")
        s.sendto(q[:2] + b"\x81\x80\x00\x01\x00\x01\x00\x00\x00\x00" + q[12:] + b"\xc0\x0c\x00\x01\x00\x01\x00\x00\x00\x3c\x00\x04\x01\x02\x03\x04", a)
def tcp(fam, addr):
    s = socket.socket(fam, socket.SOCK_STREAM); s.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1); s.bind((addr, 443)); s.listen(20)
    while True:
        c, a = s.accept(); log.write(f"tcp-connect from {a[0]}\n"); c.close()
for t in (udp, lambda: tcp(socket.AF_INET, "0.0.0.0"), lambda: None):
    threading.Thread(target=t, daemon=True).start()
threading.Event().wait()
EOF
setsid $I python3 /tmp/srv.py isp >/dev/null 2>&1 < /dev/null & setsid $V python3 /tmp/srv.py vpn >/dev/null 2>&1 < /dev/null &
sleep 1
cat > /tmp/attempt.py <<'EOF'
import importlib.util, socket, time, json, sys
import os
spec = importlib.util.spec_from_file_location("ctl", os.environ["S"] + "/vpn-ctl.py"); ctl = importlib.util.module_from_spec(spec); spec.loader.exec_module(ctl)
def tcp(host, port, dev=None, fam=socket.AF_INET):
    s = socket.socket(fam, socket.SOCK_STREAM); s.settimeout(3)
    if dev: s.setsockopt(socket.SOL_SOCKET, socket.SO_BINDTODEVICE, dev.encode() + b"\0")
    t = time.time()
    try: s.connect((host, port)); r = "CONNECTED"
    except OSError as e: r = type(e).__name__
    finally: s.close()
    return r, round(time.time() - t, 2)
def udp_dns(server):
    s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM); s.settimeout(3)
    q = bytes.fromhex("abcd01000001000000000000") + b"\x07example\x03com\x00\x00\x01\x00\x01"
    t = time.time()
    try:
        s.sendto(q, (server, 53)); d = s.recv(512); r = "ANSWERED" if d[:2] == b"\xab\xcd" else "garbled"
    except OSError as e:
        r = type(e).__name__
    return r, round(time.time() - t, 2)
def timed(f):
    t = time.time(); r = f(); return r, round(time.time() - t, 2)
out = {
 "dns through the tunnel":        timed(lambda: ctl.dns_a("example.com", "tun0")),
 "dns forced out the physical":   timed(lambda: ctl.dns_a("example.com", "phys0")),
 "tcp forced out the physical":   tcp("8.8.8.8", 443, "phys0"),
 "system resolver = the router":  udp_dns("192.168.1.1"),
 "tcp ordinary (default route)":  tcp("8.8.8.8", 443),
}
print(json.dumps(out))
EOF
rx(){ $I cat /sys/class/net/phys1/statistics/rx_packets; }
run_case(){
  name="$1"; before=$(rx); : > /tmp/isp.log; : > /tmp/vpn.log
  res=$($H env S="$S" python3 /tmp/attempt.py 2>&1); after=$(rx)
  echo "=== $name"; echo "$res" | python3 -c "import sys,json; d=json.loads(sys.stdin.read().strip().splitlines()[-1]); [print(f'  {k:32s} {v}') for k,v in d.items()]" 2>/dev/null || echo "$res"
  echo "  packets that reached the ISP side: $((after-before))   (isp log: $(sort /tmp/isp.log | uniq -c | tr '\n' ';'))"
  echo "  packets that reached the VPN side: $(sort /tmp/vpn.log | uniq -c | tr '\n' ';')"
}
$H ping -c1 -W1 192.168.1.1 >/dev/null; $H ping -c1 -W1 10.8.0.1 >/dev/null     # warm the neighbour caches
run_case "CONTROL: no rules at all (leaks must show)"
FULL='{"ks":{"on":true,"iface":"tun0","lan":true,"dns":true,"endpoints":["203.0.113.7"]},"guard":{"on":true,"iface":"tun0","v6":false,"dns":true,"dns_servers":[],"redirect":["1.1.1.1"]},"split":{"mode":"off"}}'
echo "$FULL" | $H env QS_VPN_STATE=/tmp/qsstate python3 $S/vpn-fw.py apply; echo
$H ping -c1 -W1 192.168.1.1 >/dev/null; $H ping -c1 -W1 10.8.0.1 >/dev/null
run_case "A: kill switch + guard (the default once connected)"
GUARD='{"ks":{"on":false},"guard":{"on":true,"iface":"tun0","v6":false,"dns":true,"dns_servers":[],"redirect":["1.1.1.1"]},"split":{"mode":"off"}}'
echo "$GUARD" | $H env QS_VPN_STATE=/tmp/qsstate python3 $S/vpn-fw.py apply; echo
run_case "B: guard only (kill switch off)"
echo "--- C: guard only, kill switch off, tunnel UP but its default route failed to install (default on the ISP)"
echo "$GUARD" | $H env QS_VPN_STATE=/tmp/qsstate python3 $S/vpn-fw.py apply >/dev/null
$H ip route del default via 10.8.0.1 dev tun0; $H ip route add default via 192.168.1.1 dev phys0
before=$(rx); : > /tmp/isp.log
$H python3 - <<'EOF2'
import socket, time
s=socket.socket(); s.settimeout(3); t=time.time()
try: s.connect(("8.8.8.8",443)); r="CONNECTED (LEAK)"
except OSError as e: r=type(e).__name__
print(f"  tcp to 8.8.8.8 over the ISP route: {r} in {time.time()-t:.2f}s")
EOF2
echo "  packets that reached the ISP side: $(( $(rx) - before ))"
$H ip route del default via 192.168.1.1 dev phys0; $H ip route add default via 10.8.0.1 dev tun0
echo "--- LAN stays reachable under A? (expect CONNECTED)"
echo "$FULL" | $H env QS_VPN_STATE=/tmp/qsstate python3 $S/vpn-fw.py apply >/dev/null
$H python3 - <<'EOF'
import socket
s=socket.socket(); s.settimeout(3)
try: s.connect(("192.168.1.1",443)); print("  LAN 192.168.1.1:443 CONNECTED")
except OSError as e: print("  LAN blocked:", type(e).__name__)
EOF
echo "--- tunnel dies under A: default route vanishes, traffic must NOT fall back to the ISP"
$H ip route del default via 10.8.0.1 dev tun0; $H ip route add default via 192.168.1.1 dev phys0; $H ip link set tun0 down
before=$(rx); : > /tmp/isp.log
$H python3 - <<'EOF'
import socket, time
for host in ("8.8.8.8", "1.1.1.1"):
    s=socket.socket(); s.settimeout(3); t=time.time()
    try: s.connect((host,443)); r="CONNECTED (LEAK)"
    except OSError as e: r=type(e).__name__
    print(f"  tcp to {host} with the tunnel down and the default route on the ISP: {r} in {time.time()-t:.2f}s")
EOF
echo "  packets that reached the ISP side: $(( $(rx) - before ))"
echo "$FULL" | $H env QS_VPN_STATE=/tmp/qsstate python3 $S/vpn-fw.py clear; echo
cleanup
