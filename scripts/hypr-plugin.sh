#!/bin/sh
# Loads awl's small Hyprland plugin, building it first when Hyprland (or the plugin) has changed:
# a plugin only fits the exact Hyprland it was built for. Without it, minimize buttons do nothing.
here=$(dirname "$(dirname "$(readlink -f "$0")")")
store=${XDG_CACHE_HOME:-$HOME/.cache}/awl
key=$(cat "$here/plugin/minimize.cpp" /usr/include/hyprland/src/version.h /usr/bin/Hyprland | sha256sum | cut -c1-16)
file=$store/minimize-$key.so
if [ ! -e "$file" ]; then
	mkdir -p "$store"
	if ! g++ -shared -fPIC -O2 -std=c++2b -fno-gnu-unique $(pkg-config --cflags hyprland) \
		"$here/plugin/minimize.cpp" -o "$file.new" 2>"$store/minimize-build.log"; then
		rm -f "$file.new"
		echo "Could not build the minimize plugin. Details: $store/minimize-build.log" >&2
		exit 1
	fi
	rm -f "$store"/minimize-*.so # built for earlier versions
	mv "$file.new" "$file"
fi
[ "$1" = build ] || hyprctl plugin load "$file"
