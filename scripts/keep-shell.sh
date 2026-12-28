#!/bin/bash
# Keeps the awl shell running: hyprland.lua starts the shell through this, and if the shell crashes
# it is started again at once. If it crashes 3 times in 2 minutes, it stops trying and starts awl's
# safe shell instead (safe/shell.qml: a plain bar with a terminal, the crash logs and "Try awl
# again"), and says so on screen. "Try awl again" quits the safe shell with code 75: the real one is
# started again, fresh. If the safe shell crashes too, it's started again, waiting a little longer
# each time.
#
# It stops for good when the shell was ended on purpose (it quit, or was told to stop: exit 0,
# SIGTERM, SIGINT, SIGHUP), and when Hyprland is gone (logging out).
# What the shell said before each crash is kept in ~/.local/state/awl/crashes (the last 10).
#
#   keep-shell.sh                 starts the shell (only one keeper runs per Hyprland)
#   AWL_SHELL="qs -c awl"         what to run (tests use another)
#   AWL_SAFE_SHELL="qs -p …"      the safe shell (tests use another)

run=${AWL_SHELL:-qs -c awl}
state=${XDG_STATE_HOME:-$HOME/.local/state}/awl/crashes
runtime=${XDG_RUNTIME_DIR:-/tmp}
mkdir -p "$state"
# Quickshell's own crash window would catch a crash first and, closed, end the shell as if it had
# quit on purpose (so it wasn't started again): off, the crash comes here and is handled below
export QS_DISABLE_CRASH_HANDLER=1

# one keeper per Hyprland
exec 9>"$runtime/awl-shell-${HYPRLAND_INSTANCE_SIGNATURE:-none}.lock"
flock -n 9 || exit 0

hyprland_alive() {
	[ -z "$HYPRLAND_INSTANCE_SIGNATURE" ] && return 0
	[ -S "$runtime/hypr/$HYPRLAND_INSTANCE_SIGNATURE/.socket.sock" ]
}
say() { hyprctl notify 2 6000 "rgb(ff8a9a)" "awl: $1" >/dev/null 2>&1; }

here=$(cd "$(dirname "$0")/.." && pwd)
safe_run=${AWL_SAFE_SHELL:-qs -p $here/safe/shell.qml}
crashes=()   # when the recent crashes were
safe=0       # running the safe shell
wait_for=1
while hyprland_alive; do
	log=$(mktemp "$runtime/awl-shell-XXXXXX.log")
	started=$(date +%s)
	if [ $safe = 1 ]; then
		AWL_SAFE_WHY=crash $safe_run > /dev/null 2>&1
		code=$?
		rm -f "$log"
		case $code in
			75) safe=0; crashes=(); wait_for=1; continue ;; # "Try awl again"
			0|130|143|129) exit 0 ;;
		esac
		hyprland_alive || exit 0
		sleep "$wait_for" # the safe shell crashed too: again, a little later each time
		wait_for=$(( wait_for < 60 ? wait_for * 2 : 60 ))
		continue
	fi
	# only the last 300 lines of what it says are held, and written when it ends
	$run 2>&1 | tail -n 300 > "$log"
	code=${PIPESTATUS[0]}
	case $code in
		0|130|143|129) rm -f "$log"; exit 0 ;; # quit, Ctrl+C, told to stop, hung up: on purpose
	esac
	hyprland_alive || { rm -f "$log"; exit 0; } # logging out took it down
	now=$(date +%s)
	keep="$state/crash-$(date +%Y%m%d-%H%M%S-%3N).log"
	{ echo "awl shell ended with code $code after $((now - started)) s"; echo; cat "$log"; } > "$keep"
	rm -f "$log"
	ls -1t "$state"/crash-*.log 2>/dev/null | tail -n +11 | xargs -r rm -f
	# crashes in the last 2 minutes
	recent=()
	for t in "${crashes[@]}"; do [ $((now - t)) -lt 120 ] && recent+=("$t"); done
	crashes=("${recent[@]}" "$now")
	if [ ${#crashes[@]} -ge 3 ]; then
		say "the shell keeps crashing, so safe mode is on (Try awl again is on its bar)"
		safe=1
		wait_for=1
	else
		[ $((now - started)) -ge 5 ] && say "the shell crashed and was started again" || true
		sleep 0.5
	fi
done
