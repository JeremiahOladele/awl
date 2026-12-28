#!/bin/bash
# Puts awl's safe login on the login screen: "Hyprland (awl safe mode)". Run with sudo:
#   sudo ~/.config/quickshell/awl/session/install.sh
# The config is copied (not linked), so the safe login keeps working whatever happens in ~/.config.
# Run it again after changing hyprland-safe.lua. To take it away:
#   sudo rm /usr/share/wayland-sessions/awl-safe.desktop /usr/local/share/awl/hyprland-safe.lua
set -e
here=$(cd "$(dirname "$0")" && pwd)
install -Dm644 "$here/hyprland-safe.lua" /usr/local/share/awl/hyprland-safe.lua
install -Dm644 "$here/awl-safe.desktop" /usr/share/wayland-sessions/awl-safe.desktop
echo "Done: choose \"Hyprland (awl safe mode)\" on the login screen."
