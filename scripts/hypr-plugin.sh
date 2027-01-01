#!/bin/sh
# Loads awl's small Hyprland plugins, building them first when Hyprland (or a plugin) has changed: a
# plugin only fits the exact Hyprland it was built for. minimize: without it, minimize buttons do
# nothing. titlebar: title bars for apps that don't draw their own. One that fails doesn't stop the other.
# "build" only builds them.
here=$(dirname "$(dirname "$(readlink -f "$0")")")
store=${XDG_CACHE_HOME:-$HOME/.cache}/awl
mkdir -p "$store"
system=$(cat /usr/include/hyprland/src/version.h /usr/bin/Hyprland | sha256sum)

plugin() { # name, the packages it uses, the ones of them to link to
	key=$( (cat "$here/plugin/$1.cpp"; echo "$system") | sha256sum | cut -c1-16)
	file=$store/$1-$key.so
	if [ ! -e "$file" ]; then
		if ! g++ -shared -fPIC -O2 -std=c++2b -fno-gnu-unique $(pkg-config --cflags $2) \
			"$here/plugin/$1.cpp" -o "$file.new" ${3:+$(pkg-config --libs $3)} 2>"$store/$1-build.log"; then
			rm -f "$file.new"
			echo "Could not build the $1 plugin. Details: $store/$1-build.log" >&2
			return 1
		fi
		rm -f "$store/$1"-*.so # built for earlier versions
		mv "$file.new" "$file"
	fi
	[ "$mode" = build ] || hyprctl plugin load "$file"
}

mode=$1
plugin minimize hyprland
first=$?
plugin titlebar "hyprland pangocairo" pangocairo && exit $first
