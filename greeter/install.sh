#!/bin/bash
# Puts awl's login screen in place, without switching to it yet. Run with sudo, after installing greetd:
#   sudo pacman -S greetd
#   sudo ~/.config/quickshell/awl/greeter/install.sh
# Then, to use it from the next boot:   sudo ~/.config/quickshell/awl/greeter/switch.sh awl
# Run install.sh again after changing the login screen, or to take your current wallpaper again.
#
# What it does:
#   /usr/local/share/awl/greeter/   the login screen (copied, not linked: it can't read your home folder),
#                                   with your current wallpaper (wallpaper.jpg) and awl's colour (look.json)
#   /var/cache/awl-greeter/         where it remembers the last user and session
#   /etc/greetd/config.toml         greetd starts it      (the old file kept as config.toml.before-awl)
#   /etc/pam.d/greetd               a finger or your password logs you in; the password opens your KDE
#                                   Wallet, as with SDDM (old kept as greetd.before-awl)
#   /etc/systemd/user/*.d/awl-greeter.conf
#                                   the login screen's own user gets no sound service or portals: it has no
#                                   use for them, and its WirePlumber opened the camera to list it, which
#                                   awl's camera notice then showed as "Something not yours"
set -e
[ "$(id -u)" = 0 ] || { echo "Run it with sudo."; exit 1; }
command -v greetd >/dev/null && command -v agreety >/dev/null || { echo "greetd isn't installed: sudo pacman -S greetd"; exit 1; }
getent passwd greeter >/dev/null || { echo "The greeter user is missing (it comes with greetd)."; exit 1; }
here=$(cd "$(dirname "$0")" && pwd)
to=/usr/local/share/awl/greeter
user=${SUDO_USER:-}
uhome=$(getent passwd "$user" | cut -d: -f6)

install -d -m755 "$to"
install -m644 "$here/shell.qml" "$here/sessions.py" "$to/"
install -m755 "$here/run.sh" "$to/run.sh"
layout=$(localectl status 2>/dev/null | awk -F': ' '/X11 Layout/ {print $2}'); layout=${layout:-us}
sed "s|LAYOUT|$layout|" "$here/hyprland-greeter.lua" > "$to/hyprland-greeter.lua"; chmod 644 "$to/hyprland-greeter.lua"

# your current wallpaper (its still picture) and awl's colour
if [ -n "$uhome" ]; then
    pic=$(python3 - "$uhome" <<'PY'
import json, sys, os
h = sys.argv[1]
try:
    d = json.load(open(h + "/.local/state/awl/wallpapers.json"))
    w = next((x for x in d["list"] if x.get("id") == d.get("current")), d["list"][0])
    for k in ("still", "picture", "path"):
        p = w.get(k) or ""
        if os.path.isfile(p) and p.lower().endswith((".jpg", ".jpeg", ".png", ".webp")):
            print(p); break
except Exception:
    pass
PY
)
    if [ -n "$pic" ]; then
        if command -v ffmpeg >/dev/null; then ffmpeg -nostdin -v error -y -i "$pic" -vf "scale='min(2560,iw)':-2" -q:v 3 "$to/wallpaper.jpg"
        else cp "$pic" "$to/wallpaper.jpg"; fi
        chmod 644 "$to/wallpaper.jpg"
    fi
    python3 - "$uhome" > "$to/look.json" <<'PY'
import json, sys
try:
    s = json.load(open(sys.argv[1] + "/.local/state/awl/settings.json"))
except Exception:
    s = {}
print(json.dumps({"color": s.get("color", "#8fabb8"), "clock24": bool(s.get("clock24", False))}))
PY
    chmod 644 "$to/look.json"
fi

install -d -m755 -o greeter -g greeter /var/cache/awl-greeter
[ -f /etc/greetd/config.toml ] && [ ! -f /etc/greetd/config.toml.before-awl ] && cp /etc/greetd/config.toml /etc/greetd/config.toml.before-awl
install -Dm644 "$here/config.toml" /etc/greetd/config.toml
[ -f /etc/pam.d/greetd ] && [ ! -f /etc/pam.d/greetd.before-awl ] && cp /etc/pam.d/greetd /etc/pam.d/greetd.before-awl
install -m644 "$here/pam-greetd" /etc/pam.d/greetd

for unit in pipewire.socket pipewire.service pipewire-pulse.socket pipewire-pulse.service wireplumber.service \
            xdg-desktop-portal.service xdg-desktop-portal-hyprland.service xdg-desktop-portal-gtk.service \
            xdg-document-portal.service xdg-permission-store.service; do
    install -d -m755 "/etc/systemd/user/$unit.d"
    printf '# awl: not for the login screen'"'"'s own user (see greeter/install.sh)\n[Unit]\nConditionUser=!greeter\n' > "/etc/systemd/user/$unit.d/awl-greeter.conf"
done

echo "awl's login screen is installed (nothing switched yet)."
echo "To use it from the next boot:   sudo $here/switch.sh awl"
