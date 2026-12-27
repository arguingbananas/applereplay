#!/bin/sh
# Turn pc/build.sh's output into a flash drive image, rootless:
#   out/pc/applereplay-pc.img   GPT: 1 = EFI partition (FAT: boot loader,
#                               kernel, initramfs), 2 = ext4 root,
#                               3 = GRUB for a BIOS, before the first
#   out/pc/applereplay-pc.bmap  which blocks hold data, for bmaptool
# It holds your keys and Total Replay: don't share it.
set -eu

HERE=$(cd "$(dirname "$0")" && pwd)
REPO=$(dirname "$HERE")
OUT=${REPO:?}/out/pc
NAME=applereplay-pc
BOOT_SIZE_MIB=511
ROOT_SIZE_MIB=${ROOT_SIZE_MIB:-6144}

# Not the Apple TV sticks', so a machine that sees both can't mix them up.
BOOT_PARTUUID=9c1d6a34-6b0e-4d57-8a53-4b1f6c0f5a01
ROOT_PARTUUID=9c1d6a34-6b0e-4d57-8a53-4b1f6c0f5a02
BIOS_PARTUUID=9c1d6a34-6b0e-4d57-8a53-4b1f6c0f5a04
ROOT_FSUUID=9c1d6a34-6b0e-4d57-8a53-4b1f6c0f5a03

die() { echo "pc/mkimage.sh: $*" >&2; exit 1; }
for f in rootfs.tar boot/vmlinuz boot/initrd.img boot/efi.tar; do
    [ -f "$OUT/$f" ] || die "missing out/pc/$f, run pc/build.sh first"
done

# The boot flags are pc/grub.cfg's, which tools/update-box kernel uses too.
# rootdelay isn't needed: initramfs-tools waits for the stick. gpt_auto=0:
# systemd must mount nothing by itself, least of all from the PC's own disk.
# usbcore: 1 s for a USB device's first answer, not 5. Devices behind one hub are
# set up in turn, and one that never answers (a Bluetooth adapter's pretend
# keyboard) held the adapter itself back for 2 minutes.
# Debian's signed GRUB looks for its configuration in EFI/debian on the
# partition it was started from.
kver=$(tar -xOf "$OUT/rootfs.tar" ./etc/applereplay-release | sed -n 's/^KERNEL=//p')
[ -n "$kver" ] || die "out/pc/rootfs.tar doesn't say which kernel it has"
sed -e "s|@KVER@|$kver|" -e "s|@KERNEL@|/vmlinuz|" -e "s|@INITRD@|/initrd.img|" \
    -e "s|@ROOT@|$ROOT_PARTUUID|" "$HERE/grub.cfg" > "$OUT/grub.cfg"

for f in $NAME.img $NAME.bmap boot.fat root.ext4; do rm -f "${OUT:?}/$f"; done
"$REPO/env/run" sh -eu -c "
    cd /work/out/pc
    rm -rf efi && mkdir efi && tar -xf boot/efi.tar -C efi
    mkfs.vfat -F 32 -n AR-PC -C boot.fat $((BOOT_SIZE_MIB * 1024)) >/dev/null
    mmd -i boot.fat ::/EFI ::/EFI/BOOT ::/EFI/debian
    mcopy -i boot.fat efi/shimx64.efi ::/EFI/BOOT/BOOTX64.EFI
    mcopy -i boot.fat efi/grubx64.efi ::/EFI/BOOT/grubx64.efi
    mcopy -i boot.fat grub.cfg ::/EFI/debian/grub.cfg
    mcopy -i boot.fat boot/vmlinuz boot/initrd.img ::/
    LC_ALL=C.UTF-8 mke2fs -q -t ext4 -L applereplay-pc -U $ROOT_FSUUID -d rootfs.tar root.ext4 ${ROOT_SIZE_MIB}M

    truncate -s $((1 + BOOT_SIZE_MIB + ROOT_SIZE_MIB + 1))M $NAME.img
    sgdisk -o \
        -n 1:1M:+${BOOT_SIZE_MIB}M -t 1:EF00 -c 1:applereplay-pc-boot -u 1:$BOOT_PARTUUID \
        -n 2:0:+${ROOT_SIZE_MIB}M -t 2:8300 -c 2:applereplay-pc -u 2:$ROOT_PARTUUID \
        -a 1 -n 3:34:2047 -t 3:EF02 -c 3:applereplay-pc-bios -u 3:$BIOS_PARTUUID \
        $NAME.img >/dev/null
    dd if=boot.fat of=$NAME.img bs=1M seek=1 conv=notrunc,sparse status=none
    dd if=root.ext4 of=$NAME.img bs=1M seek=$((1 + BOOT_SIZE_MIB)) conv=notrunc,sparse status=none
    # Real zeros between the table and partition 1 (see ../mkimage.sh).
    dd if=/dev/zero of=$NAME.img bs=512 seek=34 count=2014 conv=notrunc status=none
    python3 /work/pc/bios-boot $NAME.img efi/boot.img efi/core.img
    rm boot.fat root.ext4
    sgdisk -i 2 $NAME.img | grep -qi 'unique GUID: $ROOT_PARTUUID' || { echo 'partition table missing' >&2; exit 1; }
    bmaptool -q create -o $NAME.bmap $NAME.img
"
echo
echo "Built $OUT/$NAME.img ($(du -h "$OUT/$NAME.img" | cut -f1) of data)"
echo "Try it: pc/qemu.sh"
echo "Write it with: sudo bmaptool copy $OUT/$NAME.img /dev/sdX && sudo sgdisk -e /dev/sdX && sudo $HERE/bios-boot /dev/sdX"
