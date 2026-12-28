#!/bin/sh
# Boots the newest awl image in a virtual machine (QEMU), with a blank 30 GB disk to install onto.
#   distro/try.sh          UEFI (needs edk2-ovmf)
#   distro/try.sh bios     old-style BIOS
# The disk (distro/work/try-disk.qcow2) stays, so after installing you can boot it again: try.sh disk
here=$(cd "$(dirname "$0")" && pwd)
iso=$(ls -t "$here"/out/awl-*.iso 2>/dev/null | head -1)
disk=$here/work/try-disk.qcow2
mkdir -p "$here/work"
[ -f "$disk" ] || qemu-img create -f qcow2 "$disk" 30G >/dev/null
set -- "${1:-uefi}"
boot="-cdrom $iso -boot d"
[ "$1" = disk ] && boot="-boot c"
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
	-drive file="$disk",if=virtio $boot \
	-device virtio-vga-gl -display gtk,gl=on \
	-audiodev pipewire,id=snd -device intel-hda -device hda-duplex,audiodev=snd \
	-nic user,model=virtio-net-pci
