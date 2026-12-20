#!/usr/bin/env bash
#
# Install MetaTrader 5 on Arch Linux via Wine.
#
# Usage:
#   1. Download the MT5 installer from your broker (or the generic
#      MetaQuotes one) and place it at ~/Downloads/mt5setup.exe
#   2. Run this script: ./install-mt5.sh
#
# See README.md for HiDPI/scaling instructions after install.

set -euo pipefail

WINEPREFIX_PATH="$HOME/.wine_mt5"
INSTALLER_PATH="$HOME/Downloads/mt5setup.exe"

echo "==> Checking connectivity..."
ping -q -c 1 -W 2 archlinux.org &>/dev/null || { echo "No internet connection. Exiting."; exit 1; }

echo "==> Installing dependencies (if missing)..."
sudo pacman -Syu --needed wine-staging winetricks wine-gecko

echo "==> Setting up isolated Wine prefix at $WINEPREFIX_PATH..."
if [ ! -d "$WINEPREFIX_PATH" ]; then
    mkdir -p "$WINEPREFIX_PATH"
    WINEPREFIX="$WINEPREFIX_PATH" wineboot
fi

echo "==> Checking for installer..."
if [ ! -f "$INSTALLER_PATH" ]; then
    echo "ERROR: Installer not found at $INSTALLER_PATH"
    echo ""
    echo "Download MT5 manually first:"
    echo "  - Generic MetaQuotes installer: https://www.metatrader5.com/en/download"
    echo "  - Or your broker's own branded installer, from their client portal"
    echo "    (broker-branded installers often just pre-fill the server list --"
    echo "    functionally the same underlying MT5 build)"
    echo ""
    echo "Save it as: $INSTALLER_PATH"
    echo "(rename it to mt5setup.exe, or edit INSTALLER_PATH in this script"
    echo " to match whatever filename your broker gives you)"
    exit 1
fi

echo "==> Sanity-checking file type..."
file "$INSTALLER_PATH"

echo "==> Installing fonts (fixes cramped/overlapping text in custom EA panels)..."
echo "    corefonts alone does NOT include Tahoma, which many MQL5 GUI"
echo "    panels assume by default -- installing both."
WINEPREFIX="$WINEPREFIX_PATH" winetricks --unattended corefonts
WINEPREFIX="$WINEPREFIX_PATH" winetricks --unattended tahoma

echo "==> Launching installer..."
WINEPREFIX="$WINEPREFIX_PATH" wine "$INSTALLER_PATH"

echo ""
echo "==> Done."
echo ""
echo "Launch MT5 with:"
echo "    WINEPREFIX=$WINEPREFIX_PATH wine \"$WINEPREFIX_PATH/drive_c/Program Files/MetaTrader 5/terminal64.exe\""
echo ""
echo "If your screen is HiDPI (4K, or a small high-resolution laptop panel),"
echo "see README.md -- MT5's UI and custom EA panels usually render far too"
echo "small or with overlapping text by default and need a DPI adjustment."
