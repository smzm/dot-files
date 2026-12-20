#!/bin/sh
# Installs the root helper behind the VPN card's kill switch and split tunnel.
#
#   sh install-vpn-helper.sh              install (asks for sudo once)
#   sh install-vpn-helper.sh --uninstall  remove everything it installed
# The VPN card runs this through pkexec when an install or update is needed.
#
# What it does:
#   * copies vpn-fw.py to /usr/local/lib/quickshell/vpn-fw (owned by root, so
#     only root can change it)
#   * lets YOUR user run exactly that one program with sudo and no password
#   * adds a systemd service that loads the "Always" kill switch rules at
#     boot, before the network comes up
set -eu

here=$(cd "$(dirname "$0")" && pwd)
if [ "$(id -u)" -ne 0 ]; then
    exec sudo -- sh "$here/$(basename "$0")" "$@"
fi

who=${SUDO_USER:-}
if [ -z "$who" ]; then
    # pkexec has no SUDO_USER; the card passes QS_VPN_USER, and PKEXEC_UID is
    # the fallback when the script is started directly with pkexec.
    who=${QS_VPN_USER:-}
    if [ -z "$who" ] && [ -n "${PKEXEC_UID:-}" ]; then
        who=$(getent passwd "$PKEXEC_UID" 2>/dev/null | cut -d: -f1 || true)
    fi
fi
if [ -z "$who" ] || [ "$who" = root ] || ! id "$who" >/dev/null 2>&1; then
    echo "Run this as your normal user, not as root." >&2
    exit 1
fi

dest=/usr/local/lib/quickshell/vpn-fw
rule=/etc/sudoers.d/quickshell-vpn
unit=/etc/systemd/system/quickshell-vpn-killswitch.service

if [ "${1:-}" = "--uninstall" ]; then
    systemctl disable --now quickshell-vpn-killswitch.service 2>/dev/null || true
    "$dest" clear 2>/dev/null || true
    rm -f "$unit" "$rule" "$dest"
    rmdir /usr/local/lib/quickshell 2>/dev/null || true
    rm -rf /var/lib/quickshell-vpn
    systemctl daemon-reload
    echo "Removed."
    exit 0
fi

command -v nft >/dev/null 2>&1 || { echo "nftables (nft) is required for the kill switch and proxy leak protection." >&2; exit 1; }
command -v ip  >/dev/null 2>&1 || { echo "iproute2 (ip) is required." >&2; exit 1; }

install -d -m 755 -o root -g root /usr/local/lib/quickshell
install -m 755 -o root -g root "$here/vpn-fw.py" "$dest"

tmp=$(mktemp)
# This is a privileged installer-only file, not runtime bar data. Always
# remove it, including when visudo or install fails.
trap 'rm -f -- "$tmp"' EXIT
trap 'exit 1' HUP INT TERM
printf '%s ALL=(root) NOPASSWD: %s\n' "$who" "$dest" > "$tmp"
visudo -c -q -f "$tmp"
install -m 440 -o root -g root "$tmp" "$rule"
rm -f -- "$tmp"
trap - EXIT HUP INT TERM

cat > "$unit" <<UNIT
[Unit]
Description=Quickshell VPN kill switch (rules for the Always mode)
Before=network-pre.target
Wants=network-pre.target
After=nftables.service

[Service]
Type=oneshot
RemainAfterExit=yes
ExecStart=$dest boot

[Install]
WantedBy=multi-user.target
UNIT
systemctl daemon-reload
systemctl enable quickshell-vpn-killswitch.service >/dev/null

echo "Installed for user $who."
echo "  helper:  $dest"
echo "  sudo:    $rule"
echo "  boot:    quickshell-vpn-killswitch.service (enabled)"
