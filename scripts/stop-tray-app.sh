#!/bin/bash
# stop-tray-app.sh <tray item id> <n> [who]: asks the app owning the n-th tray item with that id to
# quit; with "who", only prints its process ids.
want=$1 nth=${2:-0}
watcher=org.kde.StatusNotifierWatcher

busctl --user get-property $watcher /StatusNotifierWatcher $watcher RegisteredStatusNotifierItems |
	grep -o '"[^"]*"' | tr -d '"' | {
	while read -r item; do
		service=${item%%/*}
		path=/StatusNotifierItem
		[[ $item == */* ]] && path=/${item#*/}

		id=$(busctl --user get-property "$service" "$path" org.kde.StatusNotifierItem Id 2>/dev/null)
		[[ $id == "s \"$want\"" ]] || continue
		((nth-- == 0)) || continue

		pid=$(busctl --user call org.freedesktop.DBus /org/freedesktop/DBus org.freedesktop.DBus \
			GetConnectionUnixProcessID s "$service")
		pid=${pid#u }
		[[ $pid =~ ^[0-9]+$ && $pid -gt 1 && -O /proc/$pid ]] || exit 1

		# Flatpak apps talk through a proxy, so stop the app by name instead of the proxy.
		app=$(sed -n 's/^name=//p' "/proc/$pid/root/.flatpak-info" 2>/dev/null | head -1)
		if [[ $3 == who ]]; then
			[[ -n $app ]] && flatpak ps --columns=application,child-pid,pid | awk -v a="$app" '$1 == a { print ($2 ? $2 : $3) }' || echo "$pid"
			exit
		fi
		if [[ -n $app ]]; then
			exec flatpak kill "$app"
		elif [[ $(<"/proc/$pid/comm") == xdg-dbus-proxy ]]; then
			exit 1
		fi
		kill -TERM "$pid"
		exit
	done
	exit 1
}
