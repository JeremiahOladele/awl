#!/bin/bash
# Builds awl's live and install image: distro/out/awl-<date>-x86_64.iso
#
#   distro/build.sh          run it as yourself; it asks for your password (sudo) for the last step
#
# Needs archiso (sudo pacman -S archiso). It downloads every package the image holds (about
# 1.4 GB) from the Arch mirrors this computer uses. Packages it got are kept in
# pacman's cache, so if a download fails, running it again carries on from there.
#
# What it does:
#   1. builds awl's package from this checkout's last commit (commit your changes first), and the
#      installer, Calamares (distro/calamares, the first time only), into a local package repository
#      (distro/work/repo)
#   2. lays distro/profile over archiso's own "releng" profile: awl and the live desktop, a live
#      user that logs straight into awl, and the installer (Calamares, settings in
#      /usr/share/awl-installer) that copies the live system onto the disk, with no internet needed
#   3. makes the image with mkarchiso
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
top=$(dirname "$here")
work=${AWL_ISO_WORK:-$here/work}
out=${AWL_ISO_OUT:-$here/out}

[ "$(id -u)" != 0 ] || { echo "Run it as yourself, without sudo: it asks for sudo when it needs it."; exit 1; }
command -v mkarchiso >/dev/null || { echo "archiso isn't installed:  sudo pacman -S archiso"; exit 1; }
[ -d /usr/share/archiso/configs/releng ] || { echo "archiso's releng profile is missing."; exit 1; }
if [ -n "$(git -C "$top" status --porcelain)" ]; then
	echo "Note: awl has changes that aren't committed; the image gets the last commit."
fi
mkdir -p "$work" "$out"

echo "== 1. awl's package"
rm -rf "$work/pkg" "$work/repo"
mkdir -p "$work/pkg" "$work/repo"
cp "$top/packaging/arch/PKGBUILD" "$top/packaging/arch/awl.install" "$work/pkg/"
(cd "$work/pkg" && AWL_SRC="git+file://$top" PKGDEST="$work/repo" makepkg -f --nodeps --noconfirm)

# The installer, built here against the image's own libraries (distro/calamares). It takes a while,
# so the package is kept in work/calamares and built again only when its PKGBUILD's version changes.
# The first time, makepkg asks for your password to install the tools it is built with.
cal=$(. "$here/calamares/PKGBUILD"; echo "$pkgname-$pkgver-$pkgrel")
if ! ls "$work/calamares/$cal"-*.pkg.tar.zst >/dev/null 2>&1; then
	echo "== 1b. the installer (Calamares)"
	rm -rf "$work/calamares-build"
	mkdir -p "$work/calamares-build" "$work/calamares"
	cp "$here/calamares/PKGBUILD" "$work/calamares-build/"
	(cd "$work/calamares-build" && PKGDEST="$work/calamares" makepkg -s --needed --noconfirm)
	rm -rf "$work/calamares-build"
fi
cp "$work/calamares/$cal"-*.pkg.tar.zst "$work/repo/"
repo-add -q "$work/repo/awl.db.tar.gz" "$work/repo"/*.pkg.tar.zst

echo "== 2. the profile"
p=$work/profile
rm -rf "$p"
cp -r /usr/share/archiso/configs/releng "$p"
# archiso's live system logs root in on a text screen and uses iwd and systemd-networkd; awl's
# logs the live user into awl, with NetworkManager
rm -rf "$p/airootfs/etc/systemd/system/getty@tty1.service.d"
rm -f "$p/airootfs/etc/systemd/system/multi-user.target.wants/iwd.service" \
	"$p/airootfs/etc/systemd/system/multi-user.target.wants/systemd-networkd.service" \
	"$p/airootfs/etc/systemd/system/sockets.target.wants/systemd-networkd.socket" \
	"$p/airootfs/etc/systemd/system/network-online.target.wants/systemd-networkd-wait-online.service" \
	"$p/airootfs/etc/systemd/system/dbus-org.freedesktop.network1.service" \
	"$p/airootfs/etc/systemd/system/multi-user.target.wants/livecd-talk.service" \
	"$p/airootfs/etc/systemd/system/multi-user.target.wants/sshd.service"
cp -a "$here/profile/." "$p/"
# the boot menu's entries say awl
sed -i 's/Arch Linux install medium/awl live and install/' "$p"/efiboot/loader/entries/*.conf "$p"/grub/*.cfg "$p"/syslinux/*.cfg
cat "$p/packages.awl" >> "$p/packages.x86_64"
rm "$p/packages.awl"
sed "s|@REPO@|$work/repo|" "$p/pacman.extra.conf" >> "$p/pacman.conf"
rm "$p/pacman.extra.conf"
# on a slow line pacman gives up on a mirror that sends nothing for 10 seconds, which stops the
# whole build; wait instead
sed -i 's/^\[options\]$/[options]\nDisableDownloadTimeout/' "$p/pacman.conf"
install -Dm644 "$top/icons/awl-settings.svg" "$p/airootfs/usr/share/awl-installer/branding/awl/logo.svg"

[ -z "${AWL_ISO_PROFILE_ONLY:-}" ] || { echo "Profile ready: $p"; exit 0; }

echo "== 3. the image (sudo)"
# While it installs, the image's folder has this computer's own /dev, /sys and firmware settings mounted
# in it. A build that was cut off can leave them there, and erasing the folder would erase them too.
clear_iso() {
	local real left
	real=$(realpath -m "$work/iso")
	left=$(findmnt -rn -o TARGET | awk -v d="$real/" 'index($0, d) == 1')
	if [ -n "$left" ]; then
		echo "Stopped: a build is still running, or one that was cut off left these mounted:" >&2
		echo "$left" >&2
		echo "Restart the computer (that lets go of them), then run this again." >&2
		exit 1
	fi
	sudo rm -rf --one-file-system "$work/iso"
}
clear_iso
sudo mkarchiso -v -w "$work/iso" -o "$out" "$p"
clear_iso
ls -lh "$out"/*.iso
echo "Done. Try it in a virtual machine:  distro/try.sh"
