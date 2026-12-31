#!/bin/bash
# awl as dotfiles: adds awl, with all its apps, to an Arch-based system you already have.
#
#   git clone --depth 1 https://github.com/JeremiahOladele/awl.git ~/.config/quickshell/awl
#   ~/.config/quickshell/awl/install.sh
#
#   install.sh             installs awl            (--light: without Flare, Lex, dictation and smart search)
#   install.sh update      the newest awl from GitHub, and what it needs
#   install.sh uninstall   takes awl away again    (your awl settings, notes and vault stay)
#   --no-login             leaves the login screen alone (start awl from a text console: awl-session)
#   --yes                  doesn't ask whether to begin (pacman and sudo still ask)
#
# Your own Hyprland setup isn't changed: awl is one more choice on the login screen. What this puts
# where is listed in ~/.local/share/awl-dotfiles/files; a file it had to replace is kept beside that
# list, in "before", and put back by uninstall.
set -euo pipefail

: "${HOME:?}"
dir=$(cd "$(dirname "$(readlink -f "$0")")" && pwd)
config=${XDG_CONFIG_HOME:-$HOME/.config}
data=${XDG_DATA_HOME:-$HOME/.local/share}
bin=$HOME/.local/bin
home=$config/quickshell/awl        # where "qs -c awl" finds it
record=$data/awl-dotfiles
needs_hyprland=0.57                # what awl's Hyprland settings are written for
# --light leaves these out: what Flare, web answers, Lex, dictation, picture search and Audio Labs'
# previews run on
big=(qt6-webengine python-pyqt6 python-onnxruntime-cpu python-scipy python-vosk whisper-cpp)
entries=/usr/share/wayland-sessions
system_files=(/usr/local/bin/awl-session /usr/local/share/awl/hyprland-safe.lua "$entries/awl.desktop" "$entries/awl-safe.desktop")

say() { printf '\n\033[1m%s\033[0m\n' "$*"; }
stop() { printf '\n\033[31m%s\033[0m\n' "$1" >&2; shift; [ $# = 0 ] || printf '%s\n' "$@" >&2; exit 1; }

what=install light='' login=1 yes=0
for a in "$@"; do
	case $a in
		install|update|uninstall) what=$a ;;
		--light) light=1 ;;
		--full) light=0 ;;
		--no-login) login=0 ;;
		--yes) yes=1 ;;
		-h|--help) sed -n '2,/^set /{/^set /d;s/^# \{0,1\}//;p}' "$0"; exit 0 ;;
		*) stop "Unknown: $a" "See: $0 --help" ;;
	esac
done
[ "$(id -u)" != 0 ] || stop "Run this as yourself, without sudo." "It asks for your password when it needs it."
ask() { # a yes or no; no is the answer to anything else
	[ $yes = 1 ] && return 0
	local r=''
	read -rp "$1 [y/N] " r || true
	[[ $r == [yY]* ]]
}

# ---------------------------------------------------------------- putting files in place
# put FILE TO [MODE]: one of awl's files into the home folder. Someone else's file there is kept.
put() {
	local rel=${2#"$HOME"/}
	if [ -e "$2" ] || [ -L "$2" ]; then
		if ! grep -qxF -- "$2" "$record/files" 2>/dev/null; then
			mkdir -p "$record/before/$(dirname "$rel")"
			mv -- "$2" "$record/before/$rel"
			echo "Kept your own $2"
		fi
	fi
	install -Dm"${3:-644}" "$1" "$2"
	grep -qxF -- "$2" "$record/files" 2>/dev/null || printf '%s\n' "$2" >> "$record/files"
}

launchers() { # awl's apps in the app menu, their icons, and the commands that start them
	put "$dir/packaging/awl-run" "$bin/awl-run" 755
	put "$dir/packaging/awl-session" "$bin/awl-session" 755
	local f t run
	t=$(mktemp)
	# the whole path: ~/.local/bin isn't on every system's PATH. Quoted as desktop files want it
	run=$(printf '%s' "$bin/awl-run" | sed 's/[\\"`$]/\\&/g; s/\\/\\\\/g; s/%/%%/g')
	for f in "$dir"/packaging/applications/*.desktop; do
		if [ "$light" = 1 ] && [ "${f##*/}" = awl-flare.desktop ]; then continue; fi
		RUN="\"$run\"" python3 -c '
import os, sys
for l in open(sys.argv[1], encoding="utf-8"):
    print(l.replace("Exec=awl-run ", "Exec=" + os.environ["RUN"] + " ", 1) if l.startswith("Exec=") else l, end="")' "$f" > "$t"
		put "$t" "$data/applications/${f##*/}"
	done
	rm -f -- "${t:?}"
	for f in "$dir"/icons/*.svg; do put "$f" "$data/icons/hicolor/scalable/apps/${f##*/}"; done
	command -v update-desktop-database >/dev/null && update-desktop-database -q "$data/applications" || true
	# Someone's own shell.qml right in ~/.config/quickshell hides every setup beside it from "qs -c":
	# awl-session then points Quickshell here instead
	mkdir -p "$record/xdg/quickshell"
	ln -sfn "$home" "$record/xdg/quickshell/awl"
}

programs() { # what awl needs and this system doesn't have (the package's own list), from pacman
	local all missing p b
	mapfile -t all < <(bash -c 'source "$1"; printf "%s\n" "${depends[@]}"' _ "$dir/packaging/arch/PKGBUILD")
	[ -n "${all[0]:-}" ] || stop "Couldn't read what awl needs from packaging/arch/PKGBUILD."
	all+=(git gcc pkgconf)
	if [ "$light" = 1 ]; then
		local keep=()
		for p in "${all[@]}"; do
			for b in "${big[@]}"; do [ "$p" = "$b" ] && continue 2; done
			keep+=("$p")
		done
		all=("${keep[@]}")
	fi
	mapfile -t missing < <(pacman -T "${all[@]}" || true) # -T also counts what stands in for one (quickshell-git)
	if [ ${#missing[@]} -gt 0 ]; then
		say "Programs awl needs (${#missing[@]}). pacman shows their size and asks before it installs them:"
		printf '%s ' "${missing[@]}"; echo
		sudo pacman -S --needed "${missing[@]}" || stop "The programs weren't installed, so awl isn't set up yet." \
			"If you said no, run this again whenever you like." \
			"If pacman couldn't find or download something, bring your system up to date first (sudo pacman -Syu)."
		printf '%s\n' "${missing[@]}" >> "$record/programs"
	fi
	local has
	has=$(Hyprland --version 2>/dev/null | grep -oE '[0-9]+\.[0-9]+' | head -1) || true
	if [ -z "$has" ] || [ "$(printf '%s\n' "$needs_hyprland" "$has" | sort -V | head -1)" != "$needs_hyprland" ]; then
		stop "awl needs Hyprland $needs_hyprland or newer (this is ${has:-unknown})." "Bring your system up to date (sudo pacman -Syu), then run this again."
	fi
}

build() {
	say "Building awl's own parts (about a minute)"
	sh "$dir/voice/build.sh"
	[ "$light" = 1 ] || sh "$dir/flare/build.sh"
}

login_entry() { # "awl" and "awl (safe mode)" on the login screen: these four files need sudo
	[ $login = 1 ] || return 0
	local f t
	for f in "${system_files[@]}"; do
		if [ -e "$f" ] && ! grep -qxF -- "$f" "$record/system" 2>/dev/null && ! grep -qi awl "$f"; then
			stop "$f is there already and isn't awl's, so it was left alone."
		fi
	done
	say "Adding \"awl\" to the login screen (needs your password)"
	t=$(mktemp -d)
	sed 's|^Exec=.*|Exec=/usr/local/bin/awl-session|' "$dir/packaging/awl.desktop" > "$t/awl.desktop"
	sed 's|/usr/share/awl/session/|/usr/local/share/awl/|' "$dir/packaging/awl-safe.desktop" > "$t/awl-safe.desktop"
	if sudo sh -c 'install -Dm755 "$1/packaging/awl-session" /usr/local/bin/awl-session &&
		install -Dm644 "$1/session/hyprland-safe.lua" /usr/local/share/awl/hyprland-safe.lua &&
		install -Dm644 -t "$3" "$2/awl.desktop" "$2/awl-safe.desktop"' _ "$dir" "$t" "$entries"; then
		printf '%s\n' "${system_files[@]}" > "$record/system"
	else
		echo "The login screen wasn't changed. Run this again to add it, or start awl from a text console: $bin/awl-session"
	fi
	rm -f -- "${t:?}/awl.desktop" "${t:?}/awl-safe.desktop"
	rmdir -- "$t"
}

keep_sharing() { # the one file of yours awl writes itself: how Hyprland's portal asks what to share
	local f=$config/hypr/xdph.conf
	if [ -f "$f" ] && ! grep -q scripts/share-picker "$f" && [ ! -e "$record/xdph.conf" ]; then cp -- "$f" "$record/xdph.conf"; fi
}

# ---------------------------------------------------------------- the three things it does
start_checks() {
	command -v pacman >/dev/null || stop "This works on Arch and systems based on it (CachyOS, EndeavourOS, Manjaro...)." "There's no pacman here."
	if pacman -Qq awl >/dev/null 2>&1; then
		stop "awl is installed as a package already, so there's nothing to add." "To use this instead, remove that first: sudo pacman -R awl"
	fi
	if [ "$dir" != "$(readlink -f "$home")" ]; then
		[ ! -e "$home" ] || stop "There's something else in $home already." "Move it away first, then run this again."
		stop "awl has to be in $home to run." "Move it there and run this again:" "  mkdir -p '$config/quickshell' && mv '$dir' '$home' && '$home/install.sh'"
	fi
}

finish() {
	printf '%s\n' "$1" > "$record/kind"
	say "awl is ready."
	if [ -e "$record/system" ]; then echo "Log out, and choose \"awl\" on the login screen. (\"awl (safe mode)\" is there in case something goes wrong.)"
	else echo "Log out to a text console (Ctrl+Alt+F3) and run: $bin/awl-session"; fi
	echo "Your own Hyprland setup is still there: choose it on the login screen to go back."
	[ "$1" = full ] || echo "To add Flare, Lex, dictation and smart search later: $dir/install.sh --full"
}

# light, unless said: as it was installed before
[ -n "$light" ] || { light=0; if [ -f "$record/kind" ] && [ "$(cat "$record/kind")" = light ]; then light=1; fi; }
kind=full; [ "$light" = 0 ] || kind=light

case $what in
install)
	start_checks
	say "awl ($kind install)"
	echo "  - installs the programs awl needs that you don't have"
	echo "  - builds awl's own parts, in $dir"
	echo "  - adds awl's apps to your app menu"
	[ $login = 0 ] || echo "  - adds \"awl\" to the login screen"
	echo "Your own Hyprland settings aren't changed. To undo it: $dir/install.sh uninstall"
	ask "Go ahead?" || { echo "Nothing was changed."; exit 0; }
	mkdir -p "$record"
	programs
	build
	launchers
	keep_sharing
	login_entry
	finish "$kind"
	;;
update)
	start_checks
	[ -f "$record/kind" ] || stop "awl wasn't installed with this script, so it can't update it."
	if [ "${AWL_PULLED:-}" != 1 ]; then
		say "Getting the newest awl"
		git -C "$dir" pull --ff-only || stop "GitHub's version couldn't be put in." "If you changed awl's files yourself, commit or undo that first (git -C '$dir' status)."
		AWL_PULLED=1 exec bash "$dir/install.sh" "$@" # the new version of this script does the rest
	fi
	programs
	build
	launchers
	# the login screen's files only when they changed, so that an update mostly needs no password
	if [ -e "$record/system" ] && { ! cmp -s "$dir/packaging/awl-session" /usr/local/bin/awl-session || ! cmp -s "$dir/session/hyprland-safe.lua" /usr/local/share/awl/hyprland-safe.lua; }; then login_entry; fi
	printf '%s\n' "$kind" > "$record/kind"
	say "awl is up to date. Log out and back in to use the new version."
	;;
uninstall)
	[ -f "$record/files" ] || stop "awl wasn't installed with this script, so there's nothing to take away."
	say "This takes awl off the login screen and out of your app menu, and puts back what it replaced."
	echo "awl's settings, notes and vault stay (in ~/.config/awl, ~/.local/share/awl and ~/.local/state/awl)."
	ask "Go ahead?" || { echo "Nothing was changed."; exit 0; }
	if [ -f "$record/system" ]; then
		sudo rm -f -- /usr/local/bin/awl-session /usr/local/share/awl/hyprland-safe.lua \
			/usr/share/wayland-sessions/awl.desktop /usr/share/wayland-sessions/awl-safe.desktop \
			|| stop "The login screen's files weren't removed, so nothing else was either. Run this again."
		rm -f -- "${record:?}/system"
	fi
	while IFS= read -r f; do
		case $f in "$HOME"/?*) ;; *) continue ;; esac # only what this put in the home folder
		rm -f -- "${f:?}"
		b=$record/before/${f#"$HOME"/}
		if [ -e "$b" ] || [ -L "$b" ]; then mv -- "$b" "$f"; echo "Put back your own $f"; fi
	done < "$record/files"
	f=$config/hypr/xdph.conf
	if [ -f "$f" ] && grep -q scripts/share-picker "$f"; then
		if [ -f "$record/xdph.conf" ]; then cp -- "$record/xdph.conf" "$f"; echo "Put back your own $f"; else rm -f -- "${config:?}/hypr/xdph.conf"; fi
	fi
	command -v update-desktop-database >/dev/null && update-desktop-database -q "$data/applications" || true
	say "awl is taken away."
	if [ -s "$record/programs" ]; then
		echo "These programs came with it. Something else may use them by now, so they were left:"
		echo "  sudo pacman -Rs $(sort -u "$record/programs" | tr '\n' ' ')"
	fi
	rm -f -- "${record:?}/files" "${record:?}/kind" "${record:?}/programs" "${record:?}/xdph.conf" "${record:?}/xdg/quickshell/awl"
	find "${record:?}" -depth -type d -exec rmdir --ignore-fail-on-non-empty -- {} +
	echo "awl's own folder is still there. Delete it too if you're done with it: $dir"
	;;
esac
