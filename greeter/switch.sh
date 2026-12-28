#!/bin/bash
# Picks the login screen used from the next boot. Run with sudo:
#   sudo ~/.config/quickshell/awl/greeter/switch.sh awl    awl's login screen (greetd); install.sh first
#   sudo ~/.config/quickshell/awl/greeter/switch.sh sddm   back to KDE's login screen
# Nothing is removed either way, so switching back is always this one command. If the awl login
# screen ever doesn't come up, press Ctrl+Alt+F2, log in there, and run the "sddm" one.
set -e
[ "$(id -u)" = 0 ] || { echo "Run it with sudo."; exit 1; }
case "$1" in
    awl)
        [ -x /usr/local/share/awl/greeter/run.sh ] && command -v greetd >/dev/null || { echo "Run install.sh first."; exit 1; }
        systemctl disable sddm.service
        systemctl enable greetd.service
        echo "From the next boot, awl's login screen shows. Restart to see it."
        echo "Back to KDE's:   sudo $(cd "$(dirname "$0")" && pwd)/switch.sh sddm" ;;
    sddm)
        systemctl disable greetd.service 2>/dev/null || true
        systemctl enable sddm.service
        echo "From the next boot, KDE's login screen (SDDM) shows again." ;;
    *) echo "Say which: awl or sddm"; exit 2 ;;
esac
