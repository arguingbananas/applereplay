#!/bin/sh
# Build the 64-bit PC version's root filesystem, rootless (pc/README.md):
#   out/pc/rootfs.tar       the whole root filesystem
#   out/pc/boot/            its kernel, initramfs and boot loader, for the
#                           stick's EFI partition
#
#   pc/build.sh
#
# The Apple TV's image (../build.sh) isn't touched. linapple's pin and patches,
# the keys in out/ssh and out/hostkeys and assets/total-replay.hdv are shared.
# Environment: ALLOW_OTHER_ASSET as for ../build.sh.
set -eu

HERE=$(cd "$(dirname "$0")" && pwd)
REPO=$(dirname "$HERE")
OUT=${REPO:?}/out/pc
SUITE=trixie

# firmware-*, *-microcode: from non-free-firmware (the graphics chip's, Wi-Fi's,
# and the processor's fixes); a PC needs them where the Apple TV doesn't.
PACKAGES="
systemd-sysv udev dbus kmod initramfs-tools zstd plymouth fontconfig
linux-image-amd64 intel-microcode amd64-microcode
firmware-intel-graphics firmware-amd-graphics firmware-iwlwifi firmware-realtek
ifupdown dhcpcd-base iproute2 iputils-ping openssh-server wpasupplicant iw
avahi-daemon libnss-mdns systemd-timesyncd sudo nftables
less nano procps pciutils usbutils evtest alsa-utils
xserver-xorg-core xserver-xorg-legacy xserver-xorg-input-libinput xinit xdotool
bluez triggerhappy
libsdl2-2.0-0 libzip5
build-essential cmake pkg-config imagemagick
libzip-dev zlib1g-dev libsdl2-dev
"

die() { echo "pc/build.sh: $*" >&2; exit 1; }

[ "$(id -u)" -ne 0 ] || die "run as your normal user, not root"
case ${ALLOW_OTHER_ASSET:-0} in 0|1) ;; *) die "ALLOW_OTHER_ASSET must be 0 or 1" ;; esac
[ -f "$REPO/assets/total-replay.hdv" ] || die "missing assets/total-replay.hdv"
if ! (cd "$REPO" && grep ' assets/total-replay\.hdv$' assets.sha256 | sha256sum -c --status -); then
    [ "${ALLOW_OTHER_ASSET:-0}" = 1 ] ||
        die "assets/total-replay.hdv isn't the file in assets.sha256 (ALLOW_OTHER_ASSET=1 builds it anyway)"
    echo "pc/build.sh: warning: assets/total-replay.hdv isn't the file in assets.sha256" >&2
fi
mkdir -p "$REPO/out/ssh" "$REPO/out/hostkeys/etc/ssh" "$OUT/boot"
[ -f "$REPO/out/ssh/totalreplay_ed25519" ] ||
    ssh-keygen -q -t ed25519 -N '' -C totalreplay -f "$REPO/out/ssh/totalreplay_ed25519"
ssh-keygen -A -f "$REPO/out/hostkeys"

"$REPO/env/linapple-src"

commit=$(git -C "$REPO" rev-parse --short=12 HEAD 2>/dev/null || echo unknown)
tree=$(git -C "$REPO" rev-parse --short=12 'HEAD^{tree}' 2>/dev/null || echo unknown)
if [ -n "$(git -C "$REPO" status --porcelain 2>/dev/null)" ]; then
    commit=$commit-dirty tree=$tree-dirty
fi
{
    echo "TARGET=pc"
    echo "APPLEREPLAY_COMMIT=$commit"
    echo "APPLEREPLAY_TREE=$tree"
    echo "APPLEREPLAY_BUILT=$(date -u +%Y-%m-%dT%H:%M:%SZ)"
    "$REPO/env/linapple-src" describe
} > "$OUT/release"

# The files shared with the Apple TV (pc/shared-overlay), then the PC's own.
rm -rf "${OUT:?}/overlay"
mkdir -p "$OUT/overlay"
grep -vE '^[[:space:]]*(#|$)' "$HERE/shared-overlay" | while read -r f; do
    [ -e "$REPO/overlay/$f" ] || die "pc/shared-overlay names $f, which overlay/ doesn't have"
    mkdir -p "$OUT/overlay/$(dirname "$f")"
    cp -r "$REPO/overlay/$f" "$OUT/overlay/$f"
done
cp -r "$HERE/overlay/." "$OUT/overlay/"
# The splash: the PC's own picture, which moves.
theme=usr/share/plymouth/themes/applereplay
"$REPO/env/run" python3 /work/logo/make-logo.py --pc "/work/out/pc/overlay/$theme"
cat "$HERE/splash-animation.script" >> "$OUT/overlay/$theme/applereplay.script"

if [ -z "${TMPDIR:-}" ] && [ "$(df --output=fstype /dev/shm 2>/dev/null | tail -1)" = tmpfs ] &&
    [ "$(df --output=avail -BG /dev/shm | tail -1 | tr -dc 0-9)" -ge 8 ]; then
    export TMPDIR=/dev/shm
fi
KEYRING=$(mktemp -d)
trap 'rm -rf "$KEYRING"' EXIT
cp "$REPO"/env/keyring/*.asc "$KEYRING/"
chmod -R a+rX "$KEYRING"

STAGE=/var/tmp/stage
COMPONENTS="main non-free-firmware"
for f in rootfs.tar boot/vmlinuz boot/initrd.img boot/efi.tar; do rm -f "${OUT:?}/$f"; done

mmdebstrap \
    --mode=unshare \
    --arch=amd64 \
    --variant=minbase \
    --keyring="$KEYRING" \
    --include="$(echo $PACKAGES | tr ' ' ',')" \
    --customize-hook="mkdir -p \"\$1$STAGE/overlay\" \"\$1$STAGE/hostkeys\" \"\$1$STAGE/linapple\"" \
    --customize-hook="sync-in '$OUT/overlay' $STAGE/overlay" \
    --customize-hook="sync-in '$REPO/out/hostkeys/etc/ssh' $STAGE/hostkeys" \
    --customize-hook="sync-in '$REPO/out/src/linapple' $STAGE/linapple" \
    --customize-hook="upload '$REPO/out/ssh/totalreplay_ed25519.pub' $STAGE/authorized_keys" \
    --customize-hook="upload '$REPO/assets/total-replay.hdv' $STAGE/total-replay.hdv" \
    --customize-hook="upload '$REPO/tools/fps' $STAGE/fps" \
    --customize-hook="upload '$OUT/release' $STAGE/release" \
    --customize-hook="upload '$HERE/customize.sh' $STAGE/customize.sh" \
    --customize-hook='chroot "$1" sh /var/tmp/stage/customize.sh' \
    --customize-hook="download /var/tmp/efi.tar '$OUT/boot/efi.tar'" \
    --customize-hook='rm -f "$1/var/tmp/efi.tar"' \
    --customize-hook="download /vmlinuz '$OUT/boot/vmlinuz'" \
    --customize-hook="download /initrd.img '$OUT/boot/initrd.img'" \
    "$SUITE" "$OUT/rootfs.tar" \
    "deb http://deb.debian.org/debian $SUITE $COMPONENTS" \
    "deb http://deb.debian.org/debian $SUITE-updates $COMPONENTS" \
    "deb http://security.debian.org/debian-security $SUITE-security $COMPONENTS"

echo
echo "Built $OUT/rootfs.tar ($(du -h "$OUT/rootfs.tar" | cut -f1), $(file -b "$OUT/boot/vmlinuz" | grep -o 'version [^ ]*'))"
echo "Next: pc/mkimage.sh"
