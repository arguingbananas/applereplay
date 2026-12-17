#!/bin/sh
# Turn buildroot/build.sh's output into a flash drive image, rootless:
#   out/buildroot/mach_kernel       atv-linux-loader with the kernel inside
#   out/buildroot/applereplay.img   GPT: 1 = Apple TV boot (FAT), 2 = ext4 root
#   out/buildroot/applereplay.bmap  which blocks hold data, for bmaptool
#
# This is where the private parts go in: your login key and the box's host keys
# (out/ssh and out/hostkeys, shared with the Debian image), Apple's boot.efi
# and Total Replay from assets/. So don't share an image made by it.
# The Debian image's files in out/ are left alone.
#
#   buildroot/mkimage.sh test    the same image for QEMU, as
#                                out/buildroot/test.img, with throwaway keys
#                                (out/buildroot/testkeys) instead of yours
set -eu

HERE=$(cd "$(dirname "$0")" && pwd)
REPO=$(dirname "$HERE")
OUT=$REPO/out/buildroot
ROOT_SIZE_MIB=${ROOT_SIZE_MIB:-1024}
BOOT_SIZE_MIB=511
NAME=applereplay LOGIN_KEY=$REPO/out/ssh/totalreplay_ed25519.pub HOST_KEYS=$REPO/out/hostkeys/etc/ssh
if [ "${1:-}" = test ]; then
    NAME=test LOGIN_KEY=$OUT/testkeys/login.pub HOST_KEYS=$OUT/testkeys
    mkdir -p "$OUT/testkeys"
    [ -f "$OUT/testkeys/login" ] || ssh-keygen -q -t ed25519 -N "" -C test -f "$OUT/testkeys/login"
    [ -f "$HOST_KEYS/ssh_host_ed25519_key" ] ||
        ssh-keygen -q -t ed25519 -N "" -C test -f "$HOST_KEYS/ssh_host_ed25519_key"
fi

# Not the Debian image's, so a machine that sees both sticks can't mix them up.
DISK_UUID=0d4e4f0c-9a3f-4a43-8d0e-3f3a1f2b6d11
BOOT_PARTUUID=6f1f7a52-41a4-4a0e-9b0f-1d0c5f0f7a01
ROOT_PARTUUID=6f1f7a52-41a4-4a0e-9b0f-1d0c5f0f7a02
ROOT_FSUUID=6f1f7a52-41a4-4a0e-9b0f-1d0c5f0f7a03
ATV_RECOVERY_TYPE=5265636f-7665-11aa-aa11-00306543ecac

# No initramfs: the kernel waits for the stick itself (rootwait). Its messages
# go to tty12 (Ctrl+Alt+F12; applereplay-splash), not over the boot picture.
KERNEL_FLAGS="root=PARTUUID=$ROOT_PARTUUID rootfstype=ext4 rootwait ro net.ifnames=0 consoleblank=0 console=tty12 quiet loglevel=3 systemd.show_status=false udev.log_level=3 vt.global_cursor_default=0"

die() { echo "buildroot/mkimage.sh: $*" >&2; exit 1; }
for f in rootfs.tar bzImage; do
    [ -f "$OUT/$f" ] || die "missing out/buildroot/$f, run buildroot/build.sh first"
done
for f in "$LOGIN_KEY" "$HOST_KEYS/ssh_host_ed25519_key"; do
    [ -f "$f" ] || die "missing $f (./build.sh makes the keys)"
done
for f in total-replay.hdv atv-boot/boot.efi atv-boot/System/Library/Extensions/Dummy.kext/Contents/Info.plist; do
    [ -f "$REPO/assets/$f" ] || die "missing assets/$f"
done
(cd "$REPO" && sha256sum -c --quiet assets.sha256) || die "the files above aren't the ones in assets.sha256"

echo "== mach_kernel"
rm -rf "$OUT/loader"
cp -r "$REPO/src/atv-linux-loader" "$OUT/loader"
cp "$OUT/bzImage" "$OUT/loader/bzImage"
"$REPO/env/run" make -s -C /work/out/buildroot/loader KERNEL=bzImage
mv "$OUT/loader/mach_kernel" "$OUT/mach_kernel"
rm -rf "$OUT/loader"

cat > "$OUT/com.apple.Boot.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple Computer//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>Background Color</key>
    <integer>0</integer>
    <key>Boot Logo</key>
    <string>BootLogo.png</string>
    <key>Kernel</key>
    <string>mach_kernel</string>
    <key>Kernel Flags</key>
    <string>$KERNEL_FLAGS</string>
</dict>
</plist>
EOF

echo "== root filesystem"
# Buildroot's tar plus ours at the end of it; mke2fs reads the whole as one.
P=$OUT/private
rm -rf "$P"
mkdir -p "$P/root/etc/ssh" "$P/apple/home/apple/.ssh" "$P/apple/var/games/apple2"
for k in "$HOST_KEYS"/ssh_host_*_key; do
    install -m 600 "$k" "$P/root/etc/ssh/"
    install -m 644 "$k.pub" "$P/root/etc/ssh/"
done
{
    tar -xOf "$OUT/rootfs.tar" ./etc/applereplay-release
    echo "TOTALREPLAY_SHA256=$(sha256sum < "$REPO/assets/total-replay.hdv" | cut -d' ' -f1)"
    echo "KERNEL_SHA256=$(sha256sum < "$OUT/bzImage" | cut -d' ' -f1)"
} > "$P/root/etc/applereplay-release"
install -m 600 "$LOGIN_KEY" "$P/apple/home/apple/.ssh/authorized_keys"
chmod 700 "$P/apple/home/apple/.ssh"
install -m 644 "$REPO/assets/total-replay.hdv" "$P/apple/var/games/apple2/total-replay.hdv"
cp "$OUT/rootfs.tar" "$OUT/full.tar"
tar --delete -f "$OUT/full.tar" ./etc/applereplay-release
(cd "$P/root" && find ./etc -type f | tar -rf "$OUT/full.tar" --owner=0 --group=0 --numeric-owner -T -)
(cd "$P/apple" && tar -rf "$OUT/full.tar" --owner=1000 --group=1000 --numeric-owner --no-recursion \
    ./home/apple/.ssh ./home/apple/.ssh/authorized_keys \
    ./var/games/apple2/total-replay.hdv)
rm -rf "$P"
# linapple saves into this directory's file as apple.
tar -tvf "$OUT/full.tar" --numeric-owner ./var/games/apple2/total-replay.hdv | grep -q ' 1000/1000 ' ||
    die "total-replay.hdv isn't apple's"

echo "== image"
rm -f "$OUT/$NAME.img" "$OUT/$NAME.bmap" "$OUT/boot.fat" "$OUT/root.ext4"
"$REPO/env/run" sh -eu -c "
    cd /work/out/buildroot
    mkfs.vfat -n BOOT -C boot.fat $((BOOT_SIZE_MIB * 1024)) >/dev/null
    mcopy -s -i boot.fat /work/assets/atv-boot/boot.efi /work/assets/atv-boot/System \
        mach_kernel com.apple.Boot.plist /work/logo/BootLogo.png ::/
    LC_ALL=C.UTF-8 mke2fs -q -t ext4 -L applereplay -U $ROOT_FSUUID -d full.tar root.ext4 ${ROOT_SIZE_MIB}M
    e2fsck -fn root.ext4 >/dev/null

    truncate -s $((1 + BOOT_SIZE_MIB + ROOT_SIZE_MIB + 1))M $NAME.img
    sgdisk -o -U $DISK_UUID \
        -n 1:1M:+${BOOT_SIZE_MIB}M -t 1:$ATV_RECOVERY_TYPE -c 1:boot -u 1:$BOOT_PARTUUID \
        -n 2:0:+${ROOT_SIZE_MIB}M -t 2:8300 -c 2:applereplay-root -u 2:$ROOT_PARTUUID \
        $NAME.img >/dev/null
    dd if=boot.fat of=$NAME.img bs=1M seek=1 conv=notrunc,sparse status=none
    dd if=root.ext4 of=$NAME.img bs=1M seek=$((1 + BOOT_SIZE_MIB)) conv=notrunc,sparse status=none
    # Real zeros between the table and partition 1 (see ../mkimage.sh).
    dd if=/dev/zero of=$NAME.img bs=512 seek=34 count=2014 conv=notrunc status=none
    rm boot.fat root.ext4 full.tar
    sgdisk -i 2 $NAME.img | grep -qi 'unique GUID: $ROOT_PARTUUID' || { echo 'partition table missing' >&2; exit 1; }
    bmaptool -q create -o $NAME.bmap $NAME.img
"
echo
echo "Built $OUT/$NAME.img ($(du -h "$OUT/$NAME.img" | cut -f1) of data), mach_kernel $(du -h --apparent-size "$OUT/mach_kernel" | cut -f1)"
if [ $NAME = test ]; then
    echo "Boot it: buildroot/qemu.sh   (never write it to a stick)"
else
    echo "Try it first: buildroot/mkimage.sh test && buildroot/qemu.sh"
    echo "Write it with: sudo bmaptool copy $OUT/$NAME.img /dev/sdX && sudo sgdisk -e /dev/sdX"
fi
