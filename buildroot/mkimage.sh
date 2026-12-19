#!/bin/sh
# Turn buildroot/build.sh's output into a flash drive image, rootless:
#   out/buildroot/mach_kernel       atv-linux-loader with the kernel inside
#   out/buildroot/applereplay.img   GPT: 1 = Apple TV boot (FAT), 2 and 3 =
#                                   systems A and B (ext4, read-only on the
#                                   box; B left empty), 4 = data (ext4, /var)
#   out/buildroot/applereplay.bmap  which blocks hold data, for bmaptool
#   out/buildroot/applereplay-system.ext4.gz, .sha256 and .release
#                                   the system partition alone, its hashes
#                                   (and mach_kernel's) and release file, for
#                                   tools/update-box system
#   out/buildroot/com.apple.Boot.plist, com.apple.Boot-b.plist
#                                   the boot flags for system A, and for B
#
# This is where the private parts go in: your login key and the box's host keys
# (out/ssh and out/hostkeys, shared with the Debian image), Apple's boot.efi
# and Total Replay from assets/. So don't share an image made by it.
# The Debian image's files in out/ are left alone.
#
#   buildroot/mkimage.sh test    the same image for QEMU, as
#                                out/buildroot/test.img, with throwaway keys
#                                (out/buildroot/testkeys) instead of yours,
#                                and test-system.ext4.gz
#   buildroot/mkimage.sh standin the same test.img where there are no assets
#                                (GitHub): an empty disk instead of Total
#                                Replay, an empty boot.efi, and the bare
#                                kernel as mach_kernel. QEMU uses none of
#                                them to boot; no Apple TV would start it
set -eu

HERE=$(cd "$(dirname "$0")" && pwd)
REPO=$(dirname "$HERE")
OUT=$REPO/out/buildroot
# 1 + 511 + 2 x 1024 + 512 + 1 MiB: 3,073 MiB, for a 4 GB stick.
ROOT_SIZE_MIB=1024
BOOT_SIZE_MIB=511
DATA_SIZE_MIB=512
NAME=applereplay LOGIN_KEY=$REPO/out/ssh/totalreplay_ed25519.pub HOST_KEYS=$REPO/out/hostkeys/etc/ssh
# systemd's machine ID, made once like the host keys, so the journal on the
# data partition stays one machine's across system updates.
MACHINE_ID=$OUT/machine-id
ASSETS=assets
case ${1:-} in '' | test | standin) ;; *) echo "buildroot/mkimage.sh: unknown argument $1" >&2; exit 1 ;; esac
if [ -n "${1:-}" ]; then
    NAME=test LOGIN_KEY=$OUT/testkeys/login.pub HOST_KEYS=$OUT/testkeys MACHINE_ID=$OUT/testkeys/machine-id
    mkdir -p "$OUT/testkeys"
    [ -f "$OUT/testkeys/login" ] || ssh-keygen -q -t ed25519 -N "" -C test -f "$OUT/testkeys/login"
    [ -f "$HOST_KEYS/ssh_host_ed25519_key" ] ||
        ssh-keygen -q -t ed25519 -N "" -C test -f "$HOST_KEYS/ssh_host_ed25519_key"
fi

if [ "${1:-}" = standin ]; then
    [ ! -f "$OUT/applereplay.img" ] ||
        { echo "buildroot/mkimage.sh: out/buildroot/applereplay.img is there, and its mach_kernel would be replaced by a stand-in: use test" >&2; exit 1; }
    ASSETS=out/buildroot/standin
    mkdir -p "$REPO/$ASSETS/atv-boot/System/Library/Extensions/Dummy.kext/Contents"
    : > "$REPO/$ASSETS/atv-boot/boot.efi"
    : > "$REPO/$ASSETS/atv-boot/System/Library/Extensions/Dummy.kext/Contents/Info.plist"
    rm -f "$REPO/$ASSETS/total-replay.hdv"
    truncate -s 33553920 "$REPO/$ASSETS/total-replay.hdv"
fi

# Not the Debian image's, so a machine that sees both sticks can't mix them up.
DISK_UUID=0d4e4f0c-9a3f-4a43-8d0e-3f3a1f2b6d11
BOOT_PARTUUID=6f1f7a52-41a4-4a0e-9b0f-1d0c5f0f7a01
A_PARTUUID=6f1f7a52-41a4-4a0e-9b0f-1d0c5f0f7a02
ROOT_FSUUID=6f1f7a52-41a4-4a0e-9b0f-1d0c5f0f7a03
B_PARTUUID=6f1f7a52-41a4-4a0e-9b0f-1d0c5f0f7a04
DATA_PARTUUID=6f1f7a52-41a4-4a0e-9b0f-1d0c5f0f7a05
DATA_FSUUID=6f1f7a52-41a4-4a0e-9b0f-1d0c5f0f7a06
ATV_RECOVERY_TYPE=5265636f-7665-11aa-aa11-00306543ecac

# No initramfs: the kernel waits for the stick itself (rootwait). Its messages
# go to tty12 (Ctrl+Alt+F12; applereplay-splash), not over the boot picture.
# The system partition is read-only (ro, and nothing remounts it).
KERNEL_FLAGS="rootfstype=ext4 rootwait ro net.ifnames=0 consoleblank=0 console=tty12 quiet loglevel=3 systemd.show_status=false udev.log_level=3 vt.global_cursor_default=0"

die() { echo "buildroot/mkimage.sh: $*" >&2; exit 1; }
for f in rootfs.tar bzImage; do
    [ -f "$OUT/$f" ] || die "missing out/buildroot/$f, run buildroot/build.sh first"
done
for f in "$LOGIN_KEY" "$HOST_KEYS/ssh_host_ed25519_key"; do
    [ -f "$f" ] || die "missing $f (./build.sh makes the keys)"
done
for f in total-replay.hdv atv-boot/boot.efi atv-boot/System/Library/Extensions/Dummy.kext/Contents/Info.plist; do
    [ -f "$REPO/$ASSETS/$f" ] || die "missing $ASSETS/$f"
done
[ $ASSETS != assets ] || (cd "$REPO" && sha256sum -c --quiet assets.sha256) || die "the files above aren't the ones in assets.sha256"

echo "== mach_kernel"
if [ $ASSETS != assets ]; then
    cp "$OUT/bzImage" "$OUT/mach_kernel"
else
rm -rf "$OUT/loader"
cp -r "$REPO/src/atv-linux-loader" "$OUT/loader"
cp "$OUT/bzImage" "$OUT/loader/bzImage"
"$REPO/env/run" make -s -C /work/out/buildroot/loader KERNEL=bzImage
mv "$OUT/loader/mach_kernel" "$OUT/mach_kernel"
rm -rf "$OUT/loader"
fi

# plist SYSTEM_PARTUUID: the boot flags for that system partition.
plist() {
    cat <<EOF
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
    <string>root=PARTUUID=$1 $KERNEL_FLAGS</string>
</dict>
</plist>
EOF
}
plist $A_PARTUUID > "$OUT/com.apple.Boot.plist"
plist $B_PARTUUID > "$OUT/com.apple.Boot-b.plist"

echo "== root filesystem"
# Buildroot's tar plus ours at the end of it; mke2fs reads the whole as one.
P=$OUT/private
rm -rf "$P"
mkdir -p "$P/root/etc/ssh/authorized_keys" "$P/apple/usr/share/factory/var/games/apple2"
[ -s "$MACHINE_ID" ] || od -An -N16 -tx1 /dev/urandom | tr -d ' \n' > "$MACHINE_ID"
grep -qxE '[0-9a-f]{32}' "$MACHINE_ID" || die "$MACHINE_ID isn't a machine ID"
install -m 444 "$MACHINE_ID" "$P/root/etc/machine-id"
for k in "$HOST_KEYS"/ssh_host_*_key; do
    install -m 600 "$k" "$P/root/etc/ssh/"
    install -m 644 "$k.pub" "$P/root/etc/ssh/"
done
{
    tar -xOf "$OUT/rootfs.tar" ./etc/applereplay-release
    echo "TOTALREPLAY_SHA256=$(sha256sum < "$REPO/$ASSETS/total-replay.hdv" | cut -d' ' -f1)"
    echo "KERNEL_SHA256=$(sha256sum < "$OUT/bzImage" | cut -d' ' -f1)"
    # When this system image was made (tools/update-box system tells them apart:
    # the same build can be made with another login key).
    echo "IMAGE_MADE=$(date -u +%Y-%m-%dT%H:%M:%SZ)"
} > "$P/root/etc/applereplay-release"
cp "$P/root/etc/applereplay-release" "$OUT/$NAME-system.release"
# sshd reads it there (post-build.sh), on the read-only system partition.
install -m 644 "$LOGIN_KEY" "$P/root/etc/ssh/authorized_keys/apple"
# The factory copy: at the first boot it goes to /var on the data partition,
# and from then on that copy holds the saves (tools/update-box totalreplay).
install -m 644 "$REPO/$ASSETS/total-replay.hdv" "$P/apple/usr/share/factory/var/games/apple2/total-replay.hdv"
cp "$OUT/rootfs.tar" "$OUT/full.tar"
tar --delete -f "$OUT/full.tar" ./etc/applereplay-release ./etc/machine-id
chmod 755 "$P/root/etc/ssh/authorized_keys"
(cd "$P/root" && { echo ./etc/ssh/authorized_keys; find ./etc -type f; } |
    tar -rf "$OUT/full.tar" --owner=0 --group=0 --numeric-owner --no-recursion -T -)
(cd "$P/apple" && tar -rf "$OUT/full.tar" --owner=1000 --group=1000 --numeric-owner --no-recursion \
    ./usr/share/factory/var/games/apple2/total-replay.hdv)
rm -rf "$P"
# linapple saves into this directory's file as apple.
tar -tvf "$OUT/full.tar" --numeric-owner ./usr/share/factory/var/games/apple2/total-replay.hdv | grep -q ' 1000/1000 ' ||
    die "total-replay.hdv isn't apple's"

echo "== image"
B_START=$((1 + BOOT_SIZE_MIB + ROOT_SIZE_MIB))
DATA_START=$((B_START + ROOT_SIZE_MIB))
rm -f "$OUT/$NAME.img" "$OUT/$NAME.bmap" "$OUT/$NAME-system.ext4.gz" "$OUT/$NAME-system.sha256" \
    "$OUT/boot.fat" "$OUT/root.ext4" "$OUT/data.ext4"
"$REPO/env/run" sh -eu -c "
    cd /work/out/buildroot
    mkfs.vfat -n BOOT -C boot.fat $((BOOT_SIZE_MIB * 1024)) >/dev/null
    mcopy -s -i boot.fat /work/$ASSETS/atv-boot/boot.efi /work/$ASSETS/atv-boot/System \
        mach_kernel com.apple.Boot.plist /work/logo/BootLogo.png ::/
    LC_ALL=C.UTF-8 mke2fs -q -t ext4 -L applereplay -U $ROOT_FSUUID -d full.tar root.ext4 ${ROOT_SIZE_MIB}M
    e2fsck -fn root.ext4 >/dev/null
    # Empty: the first boot fills it from the system's /usr/share/factory/var.
    mke2fs -q -t ext4 -L applereplay-data -U $DATA_FSUUID data.ext4 ${DATA_SIZE_MIB}M
    e2fsck -fn data.ext4 >/dev/null

    truncate -s $((DATA_START + DATA_SIZE_MIB + 1))M $NAME.img
    sgdisk -o -U $DISK_UUID \
        -n 1:1M:+${BOOT_SIZE_MIB}M -t 1:$ATV_RECOVERY_TYPE -c 1:boot -u 1:$BOOT_PARTUUID \
        -n 2:0:+${ROOT_SIZE_MIB}M -t 2:8300 -c 2:applereplay-a -u 2:$A_PARTUUID \
        -n 3:0:+${ROOT_SIZE_MIB}M -t 3:8300 -c 3:applereplay-b -u 3:$B_PARTUUID \
        -n 4:0:+${DATA_SIZE_MIB}M -t 4:8300 -c 4:applereplay-data -u 4:$DATA_PARTUUID \
        $NAME.img >/dev/null
    dd if=boot.fat of=$NAME.img bs=1M seek=1 conv=notrunc,sparse status=none
    dd if=root.ext4 of=$NAME.img bs=1M seek=$((1 + BOOT_SIZE_MIB)) conv=notrunc,sparse status=none
    dd if=data.ext4 of=$NAME.img bs=1M seek=$DATA_START conv=notrunc,sparse status=none
    # Real zeros between the table and partition 1 (see ../mkimage.sh), and
    # over the start of B, so a rewritten stick has no old filesystem there.
    dd if=/dev/zero of=$NAME.img bs=512 seek=34 count=2014 conv=notrunc status=none
    dd if=/dev/zero of=$NAME.img bs=1M seek=$B_START count=1 conv=notrunc status=none
    for p in 2:$A_PARTUUID 3:$B_PARTUUID 4:$DATA_PARTUUID; do
        sgdisk -i \${p%%:*} $NAME.img | grep -qi \"unique GUID: \${p#*:}\" || { echo 'partition table missing' >&2; exit 1; }
    done
    bmaptool -q create -o $NAME.bmap $NAME.img
    # For tools/update-box system: the system partition alone; the SHA-256
    # and size it must have once written, and the mach_kernel made with it.
    {
        echo \"system \$(sha256sum < root.ext4 | cut -d' ' -f1) \$(stat -c %s root.ext4)\"
        echo \"mach_kernel \$(sha256sum < mach_kernel | cut -d' ' -f1)\"
    } > $NAME-system.sha256
    gzip -9n < root.ext4 > $NAME-system.ext4.gz
    rm boot.fat root.ext4 data.ext4 full.tar
"
echo
echo "Built $OUT/$NAME.img ($(du -h "$OUT/$NAME.img" | cut -f1) of data), mach_kernel $(du -h --apparent-size "$OUT/mach_kernel" | cut -f1),"
echo "and $NAME-system.ext4.gz ($(du -h --apparent-size "$OUT/$NAME-system.ext4.gz" | cut -f1)) for tools/update-box system"
if [ $NAME = test ]; then
    echo "Boot it: buildroot/qemu.sh   (never write it to a stick)"
else
    echo "Try it first: buildroot/mkimage.sh test && buildroot/qemu.sh"
    echo "Write it with: sudo bmaptool copy $OUT/$NAME.img /dev/sdX && sudo sgdisk -e /dev/sdX"
fi
