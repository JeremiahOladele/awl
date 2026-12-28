#!/bin/sh
# Screen brightness. Prints "now max"; with a number, sets it first. +5% and -5% step it instead.
# Asks the login service to do it, which lets whoever is sitting at the screen change it without
# extra rights.
for dir in /sys/class/backlight/*; do [ -e "$dir/brightness" ] && break; done
[ -e "$dir/brightness" ] || exit 1
max=$(cat "$dir/max_brightness")
want=$1
case $want in
	[+-]*%)
		step=${want%\%}
		want=$(($(cat "$dir/brightness") + max * step / 100))
		[ "$want" -lt $((max / 100)) ] && want=$((max / 100)) # never fully dark
		[ "$want" -gt "$max" ] && want=$max
		;;
esac
[ -n "$want" ] && busctl call org.freedesktop.login1 /org/freedesktop/login1/session/auto \
	org.freedesktop.login1.Session SetBrightness ssu backlight "${dir##*/}" "$want"
echo "$(cat "$dir/brightness") $max"
