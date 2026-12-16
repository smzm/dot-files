# VPN manager setup

The card works with NetworkManager, so your servers are normal NetworkManager
connections (nm-applet shows them too).

## Packages (Arch)

    sudo pacman -S networkmanager-openvpn nftables curl iproute2 wl-clipboard zenity

- `networkmanager-openvpn`: only for OpenVPN. WireGuard is built into NetworkManager.
- `nftables`: the kill switch.
- `zenity` (or `kdialog`): the Browse button in the import panel. Optional, you can type the path instead.
- Country flags are bundled as SVG files in `assets/flags/` (flag-icons, MIT licence), so no emoji font is needed. An emoji font is only a fallback for a flag file that is missing.
- The flag in the status box and the badge on the bar icon are drawn by `shaders/flag.frag` and `shaders/badge.frag`. After editing one, rebuild it: `qsb --glsl "100 es,120,150" --hlsl 50 --msl 12 -o shaders/flag.frag.qsb shaders/flag.frag`.

## Kill switch and split tunnel

These change the firewall and routes, which needs root. Install the small helper once:

    sh ~/.config/quickshell/scripts/install-vpn-helper.sh

It installs a root-owned copy of `vpn-fw.py`, lets your user run only that
program through sudo without a password, and enables a boot service that loads
the "Always" kill switch rules before the network starts. Remove it with
`--uninstall`. Without the helper, connecting, importing and health checks
still work; the Shield and Split pages show a note.

## Whole system through the VPN

While a tunnel is up (and the Split mode is not "Only the VPN"), everything on the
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
- "Only the VPN" (Split page) is the opposite of a full tunnel: only the listed networks use
  the VPN and everything else stays outside. Use "Skip the VPN" for exceptions.
- An older installed helper ignores all of this without saying so. The card now shows
  "The firewall helper is out of date" until you run `sh scripts/install-vpn-helper.sh` again.
- WireGuard: the peer's `AllowedIPs` must contain `0.0.0.0/0` (and `::/0` for IPv6), or the
  server itself only accepts part of the traffic.
- The `chain mark` of the app-bypass rules is now `chain appmark`: `mark` is a keyword that
  nftables refuses as a chain name, which made the whole firewall load fail while an app was
  on the Split page.

## Things to know

- Pin any card: click its icon in the bar (the VPN shield, the clock's date or time, the
  weather, the player, and so on). The card stays open when the pointer leaves, and comes
  back after a visit to another icon. A small pin on the icon shows which card is pinned;
  click the icon again (or the little pin) to let go. Only one card fits the popup window,
  so pinning another lets go of the first. The player's pin is remembered across restarts;
  the others last until the shell restarts. The player's old click actions moved: right
  click the pill for play/pause (middle click is still next track), and right click the
  bell for Do not disturb.
- Volume: scroll up on the player pill or on the card's volume slider to raise it, down to
  lower it.
- Kill switch modes: Off, Auto (armed from the moment you press Connect until
  you press Disconnect) and Always (armed at all times, also at boot).
- Split by site: type a site such as `example.com` (a full address like
  `https://www.example.com/page` works too) in the Split page, next to the
  networks. The card looks up the site's addresses, routes them like the
  networks, and looks them up again every 5 minutes because they change. Add
  each name you need (`example.com` and `cdn.example.com` are different), and
  re-run `install-vpn-helper.sh` once to let the helper accept more than 64 addresses.
  Names are looked up with your system DNS: with the VPN up that is usually the
  VPN's DNS, which may give other addresses than your local one for some sites.
- Split "Skip the VPN" works live. "Only the VPN" needs a fresh tunnel; the card
  shows a Reconnect button when that is the case.
- Apps on the Split page only skip the VPN when started with the play button there.
- The country flag comes from a lookup of the tunnel's public address, made
  through the tunnel. Five services (ipwho.is, ipinfo.io, ip-api.com,
  country.is, ipapi.co) are asked and the country most of them agree on wins,
  because address databases often disagree about VPN servers. The answer is
  dropped when the tunnel is lost or remade and asked again every ten minutes.
- Settings are saved in `~/.local/state/quickshell/vpn.json`.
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

    python3 -m unittest discover -s scripts/tests
