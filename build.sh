#!/bin/sh
# Build the Total Replay Apple TV root filesystem, rootless:
#   out/rootfs.tar           the whole root filesystem
#   out/boot/vmlinuz,initrd  its kernel and initramfs, for mach_kernel
#
#   ./build.sh
#
# Environment: ALLOW_OTHER_ASSET=1 builds a total-replay.hdv that isn't the one
# in assets.sha256; REQUIRE_WIFI=1 fails the build when the b43 firmware can't
# be downloaded, instead of building an image without Wi-Fi.
set -eu

HERE=$(cd "$(dirname "$0")" && pwd)
OUT=$HERE/out
SUITE=bookworm
LINAPPLE_REF=${LINAPPLE_REF:-43570243b29f5468499996ae832760c973a779d2}

PACKAGES="
systemd-sysv udev dbus kmod initramfs-tools zstd plymouth fontconfig
ifupdown dhcpcd-base iproute2 iputils-ping openssh-server wpasupplicant iw
avahi-daemon libnss-mdns systemd-timesyncd sudo nftables
less nano procps pciutils usbutils evtest alsa-utils alsa-tools libdrm-tests
xserver-xorg-core xserver-xorg-legacy
xserver-xorg-video-fbdev xserver-xorg-input-libinput xinit xterm xdotool
triggerhappy bluez
libsdl2-2.0-0 libsdl1.2debian libsdl-image1.2 libzip4
build-essential cmake pkg-config imagemagick
libzip-dev zlib1g-dev libsdl2-dev libsdl1.2-dev libsdl-image1.2-dev
"

die() { echo "build.sh: $*" >&2; exit 1; }

[ "$(id -u)" -ne 0 ] || die "run as your normal user, not root"
case ${ALLOW_OTHER_ASSET:-0} in 0|1) ;; *) die "ALLOW_OTHER_ASSET must be 0 or 1" ;; esac
case ${REQUIRE_WIFI:-0} in 0|1) ;; *) die "REQUIRE_WIFI must be 0 or 1" ;; esac
[ -f "$HERE/assets/total-replay.hdv" ] || die "missing assets/total-replay.hdv"
# assets.sha256 has the release this was tested with (Total Replay 6.1). A
# damaged or swapped download looks the same as another release from here, so
# the build stops; ALLOW_OTHER_ASSET=1 goes on with a release you chose.
if ! (cd "$HERE" && grep ' assets/total-replay\.hdv$' assets.sha256 | sha256sum -c --status -); then
    [ "${ALLOW_OTHER_ASSET:-0}" = 1 ] ||
        die "assets/total-replay.hdv isn't the file in assets.sha256 (a bad download, or another release: ALLOW_OTHER_ASSET=1 builds it anyway)"
    echo "build.sh: warning: assets/total-replay.hdv isn't the file in assets.sha256; building it (ALLOW_OTHER_ASSET=1)" >&2
fi
mkdir -p "$OUT/ssh" "$OUT/src" "$OUT/boot" "$OUT/hostkeys/etc/ssh"

# Our login key, and the box's SSH host keys. Both persist across rebuilds.
[ -f "$OUT/ssh/totalreplay_ed25519" ] ||
    ssh-keygen -q -t ed25519 -N '' -C totalreplay -f "$OUT/ssh/totalreplay_ed25519"
ssh-keygen -A -f "$OUT/hostkeys"

DEFAULT_LINAPPLE_REF=$(sed -n 's/^LINAPPLE_REF=\${LINAPPLE_REF:-\(.*\)}$/\1/p' "$HERE/build.sh")
[ "$LINAPPLE_REF" = "$DEFAULT_LINAPPLE_REF" ] ||
    echo "build.sh: warning: LINAPPLE_REF=$LINAPPLE_REF isn't the tested pin ($DEFAULT_LINAPPLE_REF)" >&2

# The pinned commit plus patches/, the same way tools/update-box gets it.
"$HERE/env/linapple-src" "$LINAPPLE_REF"

# What this image is, for /etc/applereplay-release (hooks/customize.sh adds the
# kernel and linapple's binaries): this repo's commit, "-dirty" when tracked
# files differ from it, and its tree (the commit's contents: main takes only
# rebase merges, which give a pull request's commit a new hash but keep its
# tree), when it was built, and linapple's pin and patches, each with the
# start of its SHA-256 so an edited patch shows.
commit=$(git -C "$HERE" rev-parse --short=12 HEAD 2>/dev/null || echo unknown)
tree=$(git -C "$HERE" rev-parse --short=12 'HEAD^{tree}' 2>/dev/null || echo unknown)
# Dirty: tracked files changed, or files git doesn't know yet (an overlay file
# or patch not yet added still goes into the image).
if [ -n "$(git -C "$HERE" status --porcelain 2>/dev/null)" ]; then
    commit=$commit-dirty
    tree=$tree-dirty
fi
{
    echo "APPLEREPLAY_COMMIT=$commit"
    echo "APPLEREPLAY_TREE=$tree"
    echo "APPLEREPLAY_BUILT=$(date -u +%Y-%m-%dT%H:%M:%SZ)"
    LINAPPLE_REF=$LINAPPLE_REF "$HERE/env/linapple-src" describe
} > "$OUT/release"

# mmdebstrap unpacks the whole system under $TMPDIR. On a disk dpkg syncs every
# file; in RAM the build takes half the time (156 s against 309 s on an SSD).
# So use /dev/shm when it has room, unless TMPDIR is already set. The peak is
# 1.8 GB.
if [ -z "${TMPDIR:-}" ] && [ "$(df --output=fstype /dev/shm 2>/dev/null | tail -1)" = tmpfs ] &&
    [ "$(df --output=avail -BG /dev/shm | tail -1 | tr -dc 0-9)" -ge 4 ]; then
    export TMPDIR=/dev/shm
fi

# mmdebstrap's namespace root may not be able to enter your home directory
# (mode 750 is common), so apt gets the Debian keys from a world-readable copy.
# Project files go in through the sync-in/upload hooks, which run as us.
KEYRING=$(mktemp -d)
trap 'rm -rf "$KEYRING"' EXIT
cp "$HERE"/env/keyring/*.asc "$KEYRING/"
chmod -R a+rX "$KEYRING"

STAGE=/var/tmp/stage
COMPONENTS="main contrib non-free non-free-firmware"
rm -f "$OUT/rootfs.tar" "$OUT/rootfs-dev.tar" "$OUT/boot/vmlinuz" "$OUT/boot/initrd"

mmdebstrap \
    --mode=unshare \
    --arch=i386 \
    --variant=minbase \
    --keyring="$KEYRING" \
    --include="$(echo $PACKAGES | tr ' ' ',')" \
    --customize-hook="mkdir -p \"\$1$STAGE/overlay\" \"\$1$STAGE/hostkeys\" \"\$1$STAGE/linapple\"" \
    --customize-hook="sync-in '$HERE/overlay' $STAGE/overlay" \
    --customize-hook="sync-in '$OUT/hostkeys/etc/ssh' $STAGE/hostkeys" \
    --customize-hook="sync-in '$OUT/src/linapple' $STAGE/linapple" \
    --customize-hook="upload '$OUT/ssh/totalreplay_ed25519.pub' $STAGE/authorized_keys" \
    --customize-hook="upload '$HERE/assets/total-replay.hdv' $STAGE/total-replay.hdv" \
    --customize-hook="upload '$HERE/tools/fps' $STAGE/fps" \
    --customize-hook="upload '$HERE/logo/BootLogo.png' $STAGE/BootLogo.png" \
    --customize-hook="upload '$OUT/release' $STAGE/release" \
    --customize-hook="echo '${REQUIRE_WIFI:-0}' > \"\$1$STAGE/require-wifi\"" \
    --customize-hook="upload '$HERE/hooks/customize.sh' $STAGE/customize.sh" \
    --customize-hook="upload '$HERE/hooks/remove-build-tools.sh' /var/tmp/remove-build-tools.sh" \
    --customize-hook='chroot "$1" sh /var/tmp/stage/customize.sh' \
    --customize-hook='chroot "$1" tar --one-file-system --numeric-owner --exclude=./var/tmp/rootfs-dev.tar --exclude="./dev/*" -C / -cf /var/tmp/rootfs-dev.tar .' \
    --customize-hook="download /var/tmp/rootfs-dev.tar '$OUT/rootfs-dev.tar'" \
    --customize-hook='rm -f "$1/var/tmp/rootfs-dev.tar"' \
    --customize-hook='chroot "$1" sh /var/tmp/remove-build-tools.sh' \
    --customize-hook='rm -f "$1/var/tmp/remove-build-tools.sh"' \
    --customize-hook="download /vmlinuz '$OUT/boot/vmlinuz'" \
    --customize-hook="download /initrd.img '$OUT/boot/initrd'" \
    "$SUITE" "$OUT/rootfs.tar" \
    "deb http://deb.debian.org/debian $SUITE $COMPONENTS" \
    "deb http://deb.debian.org/debian $SUITE-updates $COMPONENTS" \
    "deb http://security.debian.org/debian-security $SUITE-security $COMPONENTS"

echo
echo "Built $OUT/rootfs.tar ($(file -b "$OUT/boot/vmlinuz" | grep -o 'version [^ ]*'))"
echo "and $OUT/rootfs-dev.tar (the same system with linapple's build tools, for env/devroot)"
echo "Next: ./mkimage.sh"
