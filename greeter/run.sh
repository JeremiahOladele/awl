#!/bin/sh
# greetd's greeter: awl's login screen in a Hyprland of its own. If that can't run, or keeps ending
# within a few seconds (3 times in a row), greetd's plain text login (agreety) is shown instead, so
# a broken login screen never locks you out. Installed by install.sh to /usr/local/share/awl/greeter/.
here=/usr/local/share/awl/greeter
fails=/var/cache/awl-greeter/fails
n=$(cat "$fails" 2>/dev/null || echo 0)
plain() { exec agreety --cmd start-hyprland; }
[ "$n" -ge 3 ] && { echo 0 > "$fails"; plain; }
command -v Hyprland >/dev/null && command -v qs >/dev/null && [ -f "$here/shell.qml" ] || plain
start=$(date +%s)
Hyprland -c "$here/hyprland-greeter.lua" > /var/cache/awl-greeter/hyprland.log 2>&1
if [ $(( $(date +%s) - start )) -lt 8 ]; then echo $((n + 1)) > "$fails"; else echo 0 > "$fails"; fi
