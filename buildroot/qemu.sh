#!/bin/sh
# Boot out/buildroot/test.img (buildroot/mkimage.sh test) in QEMU, as a USB stick on an EHCI
# controller with 256 MB, like the Apple TV. The image isn't changed.
#   buildroot/qemu.sh         run until Ctrl+C (QEMU_QUIET=1: with exactly the
#                             Apple TV's kernel flags, for what the TV shows)
# QEMU_IMAGE=FILE boots another image in out/buildroot, and keeps what the
# box writes to it (tests/buildroot.sh's update test). The kernel flags come
# from the image's own boot partition, as boot.efi reads them, so they name
# system A or B; the kernel itself is out/buildroot/bzImage either way (QEMU
# can't run mach_kernel). A reboot ends QEMU (-no-reboot).
# QEMU_PORT=N forwards SSH from another port than 2222, so two can run at once
# (the monitor and serial log are then in out/buildroot/qemu-N).
# SSH:          ssh -p 2222 -i out/buildroot/testkeys/login apple@127.0.0.1
# The monitor:  out/buildroot/qemu/monitor (screendump FILE, system_powerdown)
# The serial console (kernel and systemd messages): out/buildroot/qemu/serial.log
#
# What it can't show: boot.efi and the loader, the firmware's framebuffer
# (here vesafb on QEMU's VGA, so applereplay-fb-wc fails), HDMI sound, Wi-Fi,
# the remote, and how fast the Apple TV is.
#
# QEMU_APPEND adds kernel flags.
#
# Needs QEMU unpacked in out/qemu/root (env/get-qemu.sh). QEMU_ACCEL=tcg runs
# without KVM, on an emulated CPU that has no more than a Pentium M: an
# instruction the Apple TV lacks then stops the program.
set -eu
REPO=$(cd "$(dirname "$0")/.." && pwd)
OUT=$REPO/out/buildroot
Q=$REPO/out/qemu/root
ACCEL=${QEMU_ACCEL:-kvm}
die() { echo "buildroot/qemu.sh: $*" >&2; exit 1; }
[ -x "$Q/usr/bin/qemu-system-i386" ] || die "no QEMU in out/qemu/root (run env/get-qemu.sh)"
[ "$ACCEL" != kvm ] || [ -w /dev/kvm ] || die "no access to /dev/kvm (QEMU_ACCEL=tcg works without)"
PORT=${QEMU_PORT:-2222} RUN=qemu
[ "$PORT" = 2222 ] || RUN=qemu-$PORT
mkdir -p "$OUT/$RUN"
rm -f "$OUT/$RUN/monitor"

IMAGE=${QEMU_IMAGE:-test.img} SNAPSHOT=on
[ -z "${QEMU_IMAGE:-}" ] || SNAPSHOT=off
case $IMAGE in */* | -*) die "QEMU_IMAGE is a file name in out/buildroot" ;; esac
[ -f "$OUT/$IMAGE" ] || die "no out/buildroot/$IMAGE (buildroot/mkimage.sh test)"
# The Apple TV's own flags, with the messages on the serial port as well.
flags=$("$REPO/env/run" mtype -i "out/buildroot/$IMAGE@@1M" ::com.apple.Boot.plist |
    sed -n '/Kernel Flags/{n;s/.*<string>\(.*\)<\/string>.*/\1/p}')
[ -n "$flags" ] || die "no kernel flags in com.apple.Boot.plist"
[ "${QEMU_QUIET:-}" = 1 ] || flags=$(echo "$flags" | sed 's/ quiet / /; s/loglevel=3/loglevel=6/; s/systemd.show_status=false/systemd.show_status=true/')

# QEMU's own libraries from out/qemu, the rest (libc) from the toolchain.
exec bwrap --ro-bind "$REPO/env/root" / --ro-bind "$Q" /mnt --proc /proc --dev /dev \
    --dev-bind-try /dev/kvm /dev/kvm --tmpfs /tmp --tmpfs /var/tmp --bind "$OUT" /work --chdir /work \
    --die-with-parent --unshare-pid \
    --setenv LD_LIBRARY_PATH /mnt/usr/lib/x86_64-linux-gnu \
    /mnt/usr/bin/qemu-system-i386 -L /mnt/usr/share/qemu -L /mnt/usr/share/seabios \
    -accel "$ACCEL" -cpu coreduo,-pni,-monitor -smp 1 -m 256 \
    -kernel bzImage -append "$flags console=ttyS0 vga=0x344 ${QEMU_APPEND:-}" \
    -drive file="$IMAGE",format=raw,snapshot=$SNAPSHOT,if=none,id=stick \
    -device usb-ehci,id=ehci -device usb-storage,bus=ehci.0,drive=stick -device usb-kbd,bus=ehci.0 \
    -vga std -display none -serial file:$RUN/serial.log \
    -monitor unix:$RUN/monitor,server=on,wait=off \
    -audiodev none,id=snd -device intel-hda -device hda-duplex,audiodev=snd \
    -nic user,model=rtl8139,hostfwd=tcp:127.0.0.1:$PORT-:22 -no-reboot
