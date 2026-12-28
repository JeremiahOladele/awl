#!/bin/sh
# Boots the newest awl image in a virtual machine (QEMU), with a blank 30 GB disk to install onto.
#   distro/try.sh          UEFI (needs edk2-ovmf)
#   distro/try.sh bios     old-style BIOS
# The disk (distro/work/try-disk.qcow2) stays, so after installing you can boot it again: try.sh disk
here=$(cd "$(dirname "$0")" && pwd)
# Arch splits QEMU into parts: the disk tool, the window and the 3D graphics card are separate
command -v qemu-system-x86_64 >/dev/null && command -v qemu-img >/dev/null \
	&& qemu-system-x86_64 -display help 2>/dev/null | grep -qx gtk \
	&& qemu-system-x86_64 -device help 2>/dev/null | grep -q '"virtio-vga-gl"' \
	|| { echo "QEMU is missing parts this needs (its disk tool, window or graphics). Install them:  sudo pacman -S qemu-desktop"; exit 1; }
iso=$(ls -t "$here"/out/awl-*.iso 2>/dev/null | head -1)
disk=$here/work/try-disk.qcow2
mkdir -p "$here/work"
[ -f "$disk" ] || qemu-img create -f qcow2 "$disk" 30G >/dev/null
set -- "${1:-uefi}"
# The boot order is set on the devices (bootindex): the firmware keeps its own list between runs
# (work/try-vars.fd), and after a run without the image it would try the empty disk and the
# network first. The network card has no boot ROM, so it is never tried.
disk_at=1
cd="-drive if=none,id=cd,media=cdrom,readonly=on,format=raw,file=$iso -device ide-cd,drive=cd,bootindex=0"
[ "$1" = disk ] && cd= && disk_at=0
[ "$1" = disk ] || [ -n "$iso" ] || { echo "No image yet: run distro/build.sh"; exit 1; }
firmware=
if [ "$1" != bios ]; then
	code=/usr/share/edk2/x64/OVMF_CODE.4m.fd
	[ -f "$code" ] || { echo "UEFI needs edk2-ovmf (sudo pacman -S edk2-ovmf), or run: try.sh bios"; exit 1; }
	[ -f "$here/work/try-vars.fd" ] || cp /usr/share/edk2/x64/OVMF_VARS.4m.fd "$here/work/try-vars.fd"
	firmware="-drive if=pflash,format=raw,readonly=on,file=$code -drive if=pflash,format=raw,file=$here/work/try-vars.fd"
fi
# shellcheck disable=SC2086
exec qemu-system-x86_64 -enable-kvm -cpu host -smp 4 -m 6G $firmware \
	-drive if=none,id=hd,format=qcow2,file="$disk" -device virtio-blk-pci,drive=hd,bootindex=$disk_at $cd \
	-device virtio-vga-gl -display gtk,gl=on \
	-audiodev pipewire,id=snd -device intel-hda -device hda-duplex,audiodev=snd \
	-netdev user,id=net -device virtio-net-pci,netdev=net,romfile=
