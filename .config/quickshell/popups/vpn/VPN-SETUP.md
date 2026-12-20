# VPN manager setup

The card works with NetworkManager, so your servers are normal NetworkManager
connections (nm-applet shows them too).

## Packages (Arch)

    sudo pacman -S networkmanager-openvpn nftables curl iproute2 wl-clipboard zenity

Proxy profiles also need sing-box. Install it separately when you use that feature:

    sudo pacman -S sing-box

- `networkmanager-openvpn`: only for OpenVPN. WireGuard is built into NetworkManager.
- `nftables`: the kill switch.
- `zenity` (or `kdialog`): the Browse button in the import panel. Optional, you can type the path instead.
- Country flags are bundled as SVG files in `assets/flags/` (in this folder) (flag-icons, MIT licence), so no emoji font is needed. An emoji font is only a fallback for a flag file that is missing.
- The flag in the status box and the badge on the bar icon are drawn by `shaders/flag.frag` and `shaders/badge.frag` (in this folder). After editing one, rebuild it: `qsb --glsl "100 es,120,150" --hlsl 50 --msl 12 -o shaders/flag.frag.qsb shaders/flag.frag`.

## Kill switch and split tunnel

These change the firewall and routes, which needs root. The card installs and
updates its small helper on its own: when it is missing or older than the app,
or when the note on the Shield/Split page asks for it, press Install/Update (or
let the card ask once at startup) and approve the administrator prompt. The
helper stays root-owned for safety, so the desktop asks for approval; nothing
is copied into place by your user directly. If no approval dialog is available
(some minimal desktop sessions have no polkit agent), run the same installer
in a terminal as a fallback:

    sh ~/.config/quickshell/popups/vpn/scripts/install-vpn-helper.sh

It installs a root-owned copy of `vpn-fw.py`, lets your user run only that
program through sudo without a password, and enables a boot service that loads
the "Always" kill switch rules before the network starts. Remove it with
`--uninstall`. Without the helper, connecting, importing and health checks
still work; the Shield and Split pages show a note with an Install button.

## Whole system through the VPN

While a tunnel is up (and the Split mode is not "Through the VPN"), everything on the
computer goes through it: terminal, browser, every app. The only exceptions are the
networks, sites and apps you put on the Split page. What enforces this:

- On every Connect the profile is made a full tunnel: `never-default` is switched off
  (an imported `.ovpn` without `redirect-gateway` leaves it on, which tunnels only the
  VPN's own network) and the VPN's DNS servers get priority over all others.
- If the tunnel still does not carry the default route (the card checks with
  `ip route get`), the helper keeps the VPN servers reachable outside it and adds the two
  halves of the default route (`0.0.0.0/1`, `128.0.0.0/1`) on the tunnel.
- A guard in the firewall, independent of the kill switch: while the tunnel is up,
  IPv6 may not leave through another interface when the tunnel has no IPv6 of its own,
  and plain DNS (ports 53 and 853) may not either (the "DNS" option on the Shield page).
- Traffic that only passes through the computer (containers, VMs, a hotspot) may only
  leave through the tunnel, the local bridges and the excluded networks.
- Excluded networks can be IPv6 too (they need an IPv6 route outside the VPN).
- Kill switch "Auto" is now the default for a new installation. It holds all traffic
  when the tunnel drops. Existing settings are kept: if the Shield page says "Off",
  nothing is held while the VPN is down. Pick Auto or Always there.
- Each Split tab (Networks, Rule lists, Apps) has its own mode. "Through the VPN"
  on a tab means only the entries on that tab use the VPN; "Skip the VPN" means
  the entries on that tab bypass the VPN while everything else uses the tunnel.
  The tabs can be mixed freely. If any tab is set to "Skip the VPN", everything
  else goes through the VPN; if only "Through the VPN" tabs are active, everything
  else uses the normal connection. On an overlap, "Through the VPN" wins.
- Apps started from the Split page can skip the VPN or be forced through it
  independently of the network tabs. Forcing apps through uses a cgroup mark and
  its own route table; skipping apps keeps them on the physical default route.
- An older installed helper ignores all of this without saying so. The card now shows
  "The firewall helper is out of date" and offers to install the current copy with
  administrator approval (the card also asks automatically once after an update).
- WireGuard: the peer's `AllowedIPs` must contain `0.0.0.0/0` (and `::/0` for IPv6), or the
  server itself only accepts part of the traffic.
- The `chain mark` of the app-bypass rules is now `chain appmark`: `mark` is a keyword that
  nftables refuses as a chain name, which made the whole firewall load fail while an app was
  on the Split page.

## System-wide proxy profiles (helper version 11)

The Server section can save a SOCKS5 or HTTPS CONNECT proxy alongside the
NetworkManager VPN profiles. Press Connect on a proxy profile to route traffic
through a local dual-stack sing-box TUN (`qsproxy0`). With Split mode Off, this
is a full-system proxy: ordinary applications, command-line tools and DNS use
the proxy. Existing Split network/site rules and per-application bypass/force
rules retain their selected semantics.

The root-owned `vpn-fw.py` helper remains the sole authority for nftables,
policy routing and application routing. It arms the blocking policy before
starting sing-box, installs routes through the TUN, pins the proxy server
connection to the physical interface selected by `ip route get`, and verifies
the resulting dual-stack TUN and policy rules. The proxy forces the kill switch
on during hostname bootstrap, startup, operation and failure—even when the
Shield setting is Off. A failed start does not fall back to the physical
connection; the firewall remains in force until the proxy is recovered or
explicitly disconnected.

Install the current stable sing-box package for your distribution. The helper
accepts the sing-box **1.14.x** stable line (configuration verified with 1.14.9,
the latest stable release at the time of writing, 2026-12-11; the TUN `dns_mode`
option needs 1.14.0 or later). Patch updates such as 1.14.10 keep working.
Another minor line and pre-releases such as 1.15.0-beta are refused until the
generated configuration has been re-verified against them, because the HTTP
outbound changes in 1.15. The helper also refuses a user-writable binary. On Arch Linux:

    sudo pacman -S sing-box

Other distributions should use the official sing-box package-manager
instructions: <https://sing-box.sagernet.org/installation/package-manager/>.
The executable must be root-owned and installed in a standard system path.
Proxy profiles require the root firewall helper to be installed and updated
from the Shield/Split page.

Security and protocol details:

- **HTTPS CONNECT** uses an HTTP CONNECT outbound wrapped in TLS. Certificate
  verification is enabled, uses the system trust store and checks the configured
  host name; the configuration never enables insecure certificate acceptance.
  Stable sing-box 1.14.x supports TCP through this outbound. UDP (including
  QUIC) is not tunneled by this stable HTTP CONNECT implementation and is
  blocked rather than sent directly. CONNECT-UDP support belongs to the newer
  prerelease line and is deliberately not used here.
- **SOCKS5** supports TCP and UDP ASSOCIATE when the upstream server supports it.
  SOCKS5 itself does not encrypt the transport: proxy credentials are not
  protected on the network by the SOCKS5 protocol. Use it only over a trusted
  network or a separately protected path. For firewall containment, UDP relay
  traffic is allowed only to the configured proxy server address; a server that
  advertises a different relay address will have its UDP relay blocked (TCP
  remains available).
- Proxy host names are resolved before sing-box starts using certificate-
  verified HTTPS DNS to a pinned Cloudflare DoH address. The bootstrap permits
  only TCP/443 to that pinned IP, never uses the system resolver, and supports
  an IPv6-only uplink. Once connected, system DNS and DNS-over-TLS are routed
  into the TUN; sing-box's own DoH queries are explicitly detoured through the
  proxy. If DNS cannot use the proxy, name resolution fails closed.
- The proxy's own connection is exempt from the DNS policy mark and from the DNS
  guard, so a proxy that listens on port 53 or 853 cannot be captured into its own
  tunnel (a routing loop). Only the exact proxy address and port (and, for SOCKS5,
  UDP to that address) are exempt.
- If arming the firewall or finding a route fails right after Connect, the proxy
  stays the wanted connection and the kill switch stays on; nothing falls back to
  the direct connection until you press Disconnect.
- The proxy's upstream socket is bound to the selected physical interface and
  the numeric proxy address has a host route on that interface, preventing the
  proxy connection from re-entering its own TUN. There is no `direct` sing-box
  outbound or direct fallback. Split-network and application bypass exceptions
  are deliberate user policy, not fallback behavior.
- User credentials are kept in a separate user-state secrets file with mode
  `0600`; they are not stored in the regular VPN profile state or command-line
  arguments. The helper's active sing-box configuration, process state and log
  are root-only (`0600`) inside a root-only state directory (`0700`). Error
  details are redacted before being shown in the UI.

For a system-wide check, connect the proxy with Split mode Off and run:

    python3 ~/.config/quickshell/popups/vpn/scripts/vpn-ctl.py leaktest

The test checks tunnel routes, matching public exit addresses, an attempted
physical-interface bypass, DNS resolution, forced-physical DNS and IPv6. With
Split mode set to include/exclude or with app bypasses active, direct traffic
is intentional for the matching entries; review the split-specific routes and
firewall policy rather than interpreting the full-tunnel exit-address checks
as a failure. The automated test suite also covers proxy routing, bootstrap,
DNS marking, split include/exclude, application marks and cleanup. The live
network-namespace test still needs root, `nft`, `iproute2` and a Linux kernel
that permits namespaces.

## Leak protection

The card installs the updated helper automatically after an app update (asking for
administrator approval through the desktop dialog); the Update button in the helper
note does the same. Until then the card shows "The firewall helper is out of date".
What versions 3 and 4 add:

- **DNS always has a way out.** The guard refuses plain DNS on every interface except the tunnel. If the
  VPN pushes no DNS servers, nothing could resolve a name (the card's "Could not resolve host" errors).
  Now the helper puts 1.1.1.1 and 9.9.9.9 on the tunnel link with `resolvectl` (and `~.` as routing domain),
  but only when the tunnel has none of its own. The profile is also given those servers on the next
  connect, which covers systems without systemd-resolved. A profile that has servers is never touched.
- **Plain DNS is redirected into the tunnel.** Whatever resolver the system is set to use (the router, an
  address in `/etc/resolv.conf`, systemd-resolved, anything), a name lookup that would leave outside the tunnel
  is sent to the tunnel's own DNS server instead (1.1.1.1 if the VPN pushes none), with the tunnel's address as
  its source. So `ping example.com` works at once, with no setup, and nothing is asked outside the tunnel.
  A lookup forced out of the physical interface is still refused. Applies while the guard is up and the
  "DNS" option on the Shield page is on.
- **While the tunnel is up, nothing else leaves.** Even with the kill switch off, anything not going through
  the tunnel is refused, except the VPN servers, DHCP, the local network (if allowed), excluded networks and
  bypassed apps. A program bound to the physical interface, or a default route that failed to install,
  can no longer bypass the tunnel.
- **Refused, not dropped.** Blocked connections fail at once instead of hanging, so apps fall back to IPv4 or to
  the tunnel's resolver quickly. The refusal goes to the program, not onto the network.
- **The kill switch is checked.** After loading, the helper confirms the rules are really in force. If they
  cannot be loaded, it blocks all traffic (loopback and DHCP only) and says so, and the card does not start a
  connection without the kill switch (when the helper is installed and the kill switch is not Off).
- **Leak test.** While connected, run `python3 ~/.config/quickshell/popups/vpn/scripts/vpn-ctl.py leaktest`. It checks routes,
  the exit address, a connection forced out of the physical interface, DNS (including DNS forced out of the
  physical interface) and IPv6, and says what each found.
- **Live test.** `sudo bash popups/vpn/tests/live-leak-test.sh` loads the real rules in network namespaces and
  counts the packets that reach the "ISP" side. The control run without rules must leak, every protected run
  must show 0.

## Rule lists

The Split page has a Rule lists tab. Add the address of a plain text list (for
example a raw GitHub address); nothing is built in or added for you. A list can
hold one network or CIDR per line, Clash/Surge style `IP-CIDR,10.0.0.0/8` and
`DOMAIN-SUFFIX,example.com` lines, or v2ray `domain:` / `full:` lines. Comments
and unsupported rule types are skipped, and a list refuses blanket or suspiciously
broad prefixes (anything wider than IPv4 `/8` or IPv6 `/12`). Malformed lines
are skipped one at a time, and an update that yields
no usable entries is rejected while the last good entries stay active. Enabled
lists are switched on and off from the tab, fed into the split rules just like
the networks typed in by hand, and refreshed once a day (or with the update
button). Turning on a list while the Rule lists tab is Off switches that tab to
"Skip the VPN". Each Split tab remembers its own mode, so networks, rule lists
and apps can use different modes at the same time. Up
to 64 sites from a list are looked up (each site's addresses are refreshed with
the other sites), and lists are capped at 8192 networks; the card shows how many
lines were skipped.

Helper version 7 adds per-tab split modes and forcing selected apps through
the VPN. Helper version 5 raised the split limit from 256 to 8192 networks and
clears and installs the routes in batches. Helper version 6 makes large lists fast:
excluded networks live in a dedicated routing table selected by one policy
rule (instead of one policy rule per network), adjacent/overlapping prefixes
are merged, and the firewall uses shared nftables interval sets. The card warns
that the helper is out of date if an older helper is asked to handle more than
256 networks. The card offers to install the current helper with administrator
approval; if it cannot ask, use `sh ~/.config/quickshell/popups/vpn/scripts/install-vpn-helper.sh`
in a terminal.

## Things to know

- Pin any card: click its icon in the bar (the VPN shield, the clock's date or time, the
  weather, the player, and so on). The card stays open when the pointer leaves, and comes
  back after a visit to another icon. A small pin on the icon shows which card is pinned;
  click the icon again (or the little pin) to let go. Only one card fits the popup window,
  so pinning another lets go of the first. The player's pin is remembered across restarts;
  the others last until the shell restarts. The player's old click actions moved: right
  click the pill for play/pause (middle click is still next track), and right click the
  bell for Do not disturb.
- Flags: the flag next to each saved server is the country of the server's own address,
  looked up directly, so it is right even before you connect. While connected, the exit
  location is looked up through the tunnel; if that lookup sees a different country than the
  server is in (it saw your own address), the server's country is shown instead.
- Volume: scroll up on the player pill or on the card's volume slider to raise it, down to
  lower it.
- Kill switch modes: Off, Auto (armed from the moment you press Connect until
  you press Disconnect) and Always (armed at all times, also at boot).
- Split by site: type a site such as `example.com` (a full address like
  `https://www.example.com/page` works too) in the Split page, next to the
  networks. The card looks up the site's addresses, routes them like the
  networks, and looks them up again every 5 minutes because they change. Add
  each name you need (`example.com` and `cdn.example.com` are different). The card
  installs the current helper through its approval dialog; the helper accepts more
  than 64 addresses and up to 8192 split networks, including rule lists.
  Names are looked up with your system DNS: with the VPN up that is usually the
  VPN's DNS, which may give other addresses than your local one for some sites.
- Split "Skip the VPN" works live. Switching a tab or app mode between Off and
  "Through the VPN" changes whether the tunnel carries the default route, so it
  needs a fresh tunnel; the card shows a Reconnect button when that is the case.
- Apps on the Split page only use the mode chosen on the Apps tab when started
  with the play button there.
- The country flag comes from a lookup of the tunnel's public address, made
  through the tunnel. Five services (ipwho.is, ipinfo.io, ip-api.com,
  country.is, ipapi.co) are asked and the country most of them agree on wins,
  because address databases often disagree about VPN servers. The answer is
  dropped when the tunnel is lost or remade and asked again every ten minutes.
- Settings are saved in `~/.local/state/quickshell/vpn.json`.
- **Start on boot** on the Shield page connects the server you selected last (even if that attempt did not succeed) when your Quickshell desktop session first starts after a boot. It waits for the internet first: nothing is tried until NetworkManager reports a connected state and a non-tunnel default route exists, and that wait is never counted as a failed attempt. The attempt starts within about a second of the link coming up. It keeps retrying (at most every 32 s) until connected or you press Cancel, even when Auto-reconnect is off; only a missing or refused login stops it after five tries. Disabling Start on boot prevents the next session from starting a tunnel.
- **Internet first, VPN second (boot).** At boot the VPN waits for a real connection: NetworkManager
  fully connected, a non-tunnel default route, and a TCP check to a public address (1.1.1.1, 9.9.9.9
  or Cloudflare IPv6). Until the tunnel is up, the Auto kill switch does not block anything, so Wi-Fi,
  DNS and the connectivity check work normally; it arms the moment the tunnel is connected. A failed
  start-on-boot attempt therefore never leaves the internet blocked, and it retries on its own
  (2, 4, 8, 16 s ...). The card also switches off NetworkManager's own autoconnect for VPN profiles,
  because it raced the Wi-Fi at boot. Kill switch **Always** still blocks at boot by design: use Auto
  if you want the internet to come first.
- OpenVPN user name and password: the card asks once, the first time you
  connect, and keeps them in the NetworkManager profile (root-only file), so
  later connections and automatic reconnects need no typing. If the server
  rejects the login the card asks again.
- Importing a `.ovpn` that carries its own login (`auth-user-pass creds.txt`,
  with the file next to it, or an inline `<auth-user-pass>` block) saves that
  login to the profile, so the card never asks for it.
- Errors from importing, connecting and the other actions open a panel under the
  card (the popup grows, then shrinks again). It shows what failed, the reason and
  log lines such as OpenVPN's own messages. It closes after 14 seconds of reading
  time, or with the close button; the copy button puts the whole text on the clipboard.
- Ctrl+V (or Shift+Insert) in the card's text boxes pastes through `wl-paste`
  from `wl-clipboard`, because Qt's own paste is unreliable in a layer-shell popup.
- When an OpenVPN connection fails, the card adds OpenVPN's own last error line
  (read from the NetworkManager journal) to the message. If it is empty, run
  `journalctl -u NetworkManager -t nm-openvpn -e` to see the full log.

## Tests

    python3 -m unittest discover -s popups/vpn/tests

## Cancelling a connection attempt

While a server is connecting its switch stays on and reads "Connecting...";
turning it off, tapping the row, or pressing the big **Cancel** button stops the
attempt. `vpn-ctl.py cancel` first forgets the wish to connect (so nothing
retries), ends the running `connect` / `reconnect` and the `nmcli` it waits on,
then does what Disconnect does: drops any half-made tunnel and removes the
firewall and routes. The failure of the cancelled attempt is not shown as an
error. This also stops the card's own automatic retries.

