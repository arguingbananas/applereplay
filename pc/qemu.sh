#!/bin/sh
# Boot out/pc/applereplay-pc.img in QEMU as a PC with UEFI firmware (OVMF),
# from a USB stick. The image isn't changed.
#   pc/qemu.sh
# SECURE_BOOT=1    firmware with Secure Boot on and Microsoft's keys, as PCs come
# QEMU_PORT=N      forward SSH from another port than 2223
# SSH:          ssh -p 2223 -i out/ssh/totalreplay_ed25519 apple@127.0.0.1
# The monitor:  out/pc/qemu/monitor (screendump FILE, system_powerdown)
# Needs QEMU and OVMF in out/qemu/root (env/get-qemu.sh) and /dev/kvm.
set -eu
REPO=$(cd "$(dirname "$0")/.." && pwd)
OUT=$REPO/out/pc
Q=$REPO/out/qemu/root
PORT=${QEMU_PORT:-2223}
die() { echo "pc/qemu.sh: $*" >&2; exit 1; }
[ -x "$Q/usr/bin/qemu-system-x86_64" ] && [ -d "$Q/usr/share/OVMF" ] || die "no QEMU or OVMF in out/qemu/root (run env/get-qemu.sh)"
[ -w /dev/kvm ] || die "no access to /dev/kvm"
[ -f "$OUT/applereplay-pc.img" ] || die "no out/pc/applereplay-pc.img (pc/mkimage.sh)"
mkdir -p "$OUT/qemu"
rm -f "$OUT/qemu/monitor"
code=OVMF_CODE_4M.fd vars=OVMF_VARS_4M.fd smm=off
if [ "${SECURE_BOOT:-0}" = 1 ]; then code=OVMF_CODE_4M.secboot.fd vars=OVMF_VARS_4M.ms.fd smm=on; fi
cp "$Q/usr/share/OVMF/$vars" "$OUT/qemu/vars.fd"
chmod u+w "$OUT/qemu/vars.fd"

exec bwrap --ro-bind "$REPO/env/root" / --ro-bind "$Q" /mnt --proc /proc --dev /dev \
    --dev-bind /dev/kvm /dev/kvm --tmpfs /tmp --tmpfs /var/tmp --bind "$OUT" /work --chdir /work \
    --die-with-parent --unshare-pid \
    --setenv LD_LIBRARY_PATH /mnt/usr/lib/x86_64-linux-gnu \
    /mnt/usr/bin/qemu-system-x86_64 -L /mnt/usr/share/qemu -L /mnt/usr/share/seabios \
    -machine q35,smm=$smm -accel kvm -cpu host -smp 2 -m 2048 \
    -global driver=cfi.pflash01,property=secure,value=$smm \
    -drive if=pflash,format=raw,unit=0,readonly=on,file="/mnt/usr/share/OVMF/$code" \
    -drive if=pflash,format=raw,unit=1,file=qemu/vars.fd \
    -drive file=applereplay-pc.img,format=raw,snapshot=on,if=none,id=stick \
    -device qemu-xhci,id=usb -device usb-storage,bus=usb.0,drive=stick,bootindex=1 -device usb-kbd,bus=usb.0 \
    -vga std -display none -serial file:qemu/serial.log \
    -monitor unix:qemu/monitor,server=on,wait=off \
    -audiodev none,id=snd -device intel-hda -device hda-duplex,audiodev=snd \
    -nic user,model=e1000e,hostfwd=tcp:127.0.0.1:"$PORT"-:22 -no-reboot
