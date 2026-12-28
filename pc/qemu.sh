#!/bin/sh
# Boot out/pc/applereplay-pc.img in QEMU as a PC with UEFI firmware (OVMF),
# from a USB stick. The image isn't changed.
#   pc/qemu.sh
# SECURE_BOOT=1    firmware with Secure Boot on and Microsoft's keys, as PCs come
# QEMU_BIOS=1      an older PC instead: BIOS firmware, an Intel Core 2 without
#                  the instructions that came after it, USB 2, a PS/2 keyboard
# QEMU_PORT=N      forward SSH from another port than 2223
# QEMU_REBOOT=1    a reboot starts it again (changes kept until QEMU ends);
#                  without it QEMU ends there
# QEMU_IMAGE=F    another image in out/pc than applereplay-pc.img
# SSH:          ssh -p 2223 -i out/ssh/totalreplay_ed25519 apple@127.0.0.1
# The monitor:  out/pc/qemu/monitor (screendump FILE, system_powerdown)
# Needs QEMU and OVMF in out/qemu/root (env/get-qemu.sh) and /dev/kvm.
set -eu
REPO=$(cd "$(dirname "$0")/.." && pwd)
OUT=$REPO/out/pc
Q=$REPO/out/qemu/root
PORT=${QEMU_PORT:-2223}
IMAGE=${QEMU_IMAGE:-applereplay-pc.img}
die() { echo "pc/qemu.sh: $*" >&2; exit 1; }
[ -x "$Q/usr/bin/qemu-system-x86_64" ] && [ -d "$Q/usr/share/OVMF" ] || die "no QEMU or OVMF in out/qemu/root (run env/get-qemu.sh)"
[ -w /dev/kvm ] || die "no access to /dev/kvm"
[ -f "$OUT/$IMAGE" ] || die "no out/pc/$IMAGE (pc/mkimage.sh)"
reboot=-no-reboot
[ "${QEMU_REBOOT:-0}" != 1 ] || reboot=
mkdir -p "$OUT/qemu"
rm -f "$OUT/qemu/monitor"
code=OVMF_CODE_4M.fd vars=OVMF_VARS_4M.fd smm=off
if [ "${SECURE_BOOT:-0}" = 1 ]; then code=OVMF_CODE_4M.secboot.fd vars=OVMF_VARS_4M.ms.fd smm=on; fi
cp "$Q/usr/share/OVMF/$vars" "$OUT/qemu/vars.fd"
chmod u+w "$OUT/qemu/vars.fd"
set -- -machine "q35,smm=$smm" -cpu host \
    -global driver=cfi.pflash01,property=secure,value=$smm \
    -drive if=pflash,format=raw,unit=0,readonly=on,file="/mnt/usr/share/OVMF/$code" \
    -drive if=pflash,format=raw,unit=1,file=qemu/vars.fd \
    -device qemu-xhci,id=usb -device usb-kbd,bus=usb.0
if [ "${QEMU_BIOS:-0}" = 1 ]; then
    [ "${SECURE_BOOT:-0}" != 1 ] || die "a BIOS has no Secure Boot"
    set -- -machine pc -cpu core2duo -device usb-ehci,id=usb
fi

exec bwrap --ro-bind "$REPO/env/root" / --ro-bind "$Q" /mnt --proc /proc --dev /dev \
    --dev-bind /dev/kvm /dev/kvm --tmpfs /tmp --tmpfs /var/tmp --bind "$OUT" /work --chdir /work \
    --die-with-parent --unshare-pid \
    --setenv LD_LIBRARY_PATH /mnt/usr/lib/x86_64-linux-gnu \
    /mnt/usr/bin/qemu-system-x86_64 -L /mnt/usr/share/qemu -L /mnt/usr/share/seabios \
    "$@" -accel kvm -smp 2 -m 2048 \
    -drive file="$IMAGE",format=raw,snapshot=on,if=none,id=stick \
    -device usb-storage,bus=usb.0,drive=stick,bootindex=1 \
    -vga std -display none -serial file:qemu/serial.log \
    -monitor unix:qemu/monitor,server=on,wait=off \
    -audiodev none,id=snd -device intel-hda -device hda-duplex,audiodev=snd \
    -nic user,model=e1000e,hostfwd=tcp:127.0.0.1:"$PORT"-:22 ${reboot:+"$reboot"}
