#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
# The menu that opens by itself on the easy-gentoo ISO. Run 'easy-gentoo' to reopen it.
INSTALLER=/opt/easy-gentoo/install.sh
RESUME_FILE=/mnt/gentoo/root/gentoo-install-step2.sh

online() { wget -q --timeout=8 --tries=1 -O /dev/null https://distfiles.gentoo.org/; }

setup_wifi() {
    if command -v nmtui >/dev/null; then nmtui
    elif command -v net-setup >/dev/null; then net-setup
    else echo "No Wi-Fi tool found on this CD."; fi
}

trap : INT      # Ctrl+C stops the installer, not this menu
while true; do
    echo
    echo "==== easy-gentoo (unofficial Gentoo installer) ===="
    echo "  1) Install Gentoo (asks everything first, erases nothing until you type ERASE)"
    echo "  2) Set up Wi-Fi"
    echo "  3) Resume an install that stopped"
    echo "  4) Command line (type 'easy-gentoo' to come back)"
    echo "  5) Reboot"
    read -r -p "Number: " choice || exit 0
    case $choice in
        1)  echo "Checking the internet..."
            if online; then bash "$INSTALLER"
            else echo "No internet yet. Plug in a cable and wait a few seconds, or pick 2 for Wi-Fi."; fi ;;
        2)  setup_wifi ;;
        3)  if [[ -f $RESUME_FILE ]]; then bash "$INSTALLER" --resume
            else echo "There is no stopped install to resume."; fi ;;
        4)  exit 0 ;;
        5)  reboot; exit 0 ;;
        *)  echo "Pick a number from 1 to 5." ;;
    esac
done
