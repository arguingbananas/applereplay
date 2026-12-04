#!/bin/sh
# Runs inside the target rootfs (chroot) as mmdebstrap's last customize step.
# build.sh stages everything it needs in $STAGE first.
set -eu

STAGE=/var/tmp/stage
export DEBIAN_FRONTEND=noninteractive

echo "== overlay"
# Copied before the kernel install so its initramfs is built with RESUME=none.
cp -r --no-preserve=ownership "$STAGE/overlay/." /
chmod 0440 /etc/sudoers.d/apple
# Which overlay files the image has, so tools/update-box can tell a file
# deleted from overlay/ since (same format as its overlay_manifest).
(cd "$STAGE/overlay" && find . -type f | LC_ALL=C sort | while read -r f; do
    echo "$(sha256sum < "$f" | cut -d' ' -f1)  ${f#.}"
done) > /usr/local/lib/totalreplay/overlay.sha256
mkdir -p /boot/atv
# The boot splash (Plymouth) shows the boot logo. In place before the kernel
# install, whose initramfs takes the theme along.
install -m 644 "$STAGE/BootLogo.png" /usr/share/plymouth/themes/applereplay/BootLogo.png

echo "== kernel"
# Debian's newest i386 kernel. 6.1.192-1 crashed in ext4 and the image was
# pinned to 6.1.190 until 6.1.192-2, which Debian says fixes it (docs/NOTES.md,
# Kernel);
# tests/known-bad-kernels keeps a listed version out of the image. Setting
# KERNEL_PACKAGE to one version's package pins it again
# (.github/kernel-pin-check.sh reads it).
KERNEL_PACKAGE=linux-image-686-pae
apt-get install -y --no-install-recommends "$KERNEL_PACKAGE"
ls /boot/vmlinuz-* /boot/initrd.img-*

echo "== user apple"
groups=""
for g in video audio input render plugdev; do
    if getent group "$g" >/dev/null; then groups="$groups${groups:+,}$g"; fi
done
useradd --create-home --shell /bin/bash --groups "$groups" apple
# '*' = no password, but not locked, so SSH key logins still work.
usermod -p '*' apple
cat > /home/apple/.bash_profile <<'EOF'
[ -f ~/.bashrc ] && . ~/.bashrc
if [ "$(tty)" = /dev/tty1 ] && [ ! -e /etc/totalreplay/no-kiosk ]; then
    exec /usr/local/bin/totalreplay-kiosk
fi
EOF
# No "Last login" or Debian's notice on the console as the kiosk starts.
touch /home/apple/.hushlogin
install -d -m 700 /home/apple/.ssh
install -m 600 "$STAGE/authorized_keys" /home/apple/.ssh/authorized_keys
chown -R apple:apple /home/apple

echo "== SSH host keys (kept in out/hostkeys so known_hosts survives rebuilds)"
rm -f /etc/ssh/ssh_host_*
install -m 600 "$STAGE"/hostkeys/ssh_host_*_key /etc/ssh/
install -m 644 "$STAGE"/hostkeys/ssh_host_*_key.pub /etc/ssh/

echo "== linapple (sdl2 for the X kiosk, sdl1 as the fbcon fallback)"
rm -rf /usr/local/src/linapple
cp -r --no-preserve=ownership "$STAGE/linapple" /usr/local/src/linapple
cd /usr/local/src/linapple
for fe in sdl2 sdl1; do
    cmake -S . -B build-$fe -DFRONTEND=$fe -DBUILD_TESTING=OFF -DENABLE_FTP=OFF \
        -DCMAKE_BUILD_TYPE=Release -DENABLE_STRICT_WARNINGS=OFF
    cmake --build build-$fe -j"$(nproc)"
    install -m 755 build-$fe/linapple /usr/local/bin/linapple-$fe
done
cd /
# The first stick shipped a linapple whose libraries weren't installed.
for bin in /usr/local/bin/linapple-*; do
    if ldd "$bin" | grep 'not found'; then echo "$bin: missing libraries" >&2; exit 1; fi
done
# sudo fps: linapple's frame rate and CPU use, measured without perf.
install -m 755 "$STAGE/fps" /usr/local/bin/fps
# The default when the session can't work out a size for the screen itself
# (overlay's screen-factor does that at startup, and gives the same on 720
# lines). Windowed at 1.75x (980x672) on the firmware's 1280x720 screen, leaving 24
# black lines above and below: many TVs overscan 720p, and the one this was
# tuned on has no setting to stop it. Fullscreen would try to switch modes,
# which the firmware framebuffer can't.
# The directory is made here, not as an empty one in overlay/: git doesn't
# keep empty directories, and a fresh clone then failed at this point.
install -d /etc/totalreplay
# Caps Lock Mode stays at linapple's default, 0: the Apple follows the
# keyboard's Caps Lock, which the session (xsession) turns on at startup. Mode 1
# (the Apple's own Caps Lock) was tried: its key toggles the Apple's caps off
# while the keyboard's light comes on.
sed -e 's/^Screen factor = .*/Screen factor = 1.75/' \
    /usr/local/src/linapple/res/linapple.conf > /etc/totalreplay/linapple.conf
grep -qx 'Screen factor = 1.75' /etc/totalreplay/linapple.conf
grep -qx 'Fullscreen = 0' /etc/totalreplay/linapple.conf
grep -qx 'Caps Lock Mode = 0' /etc/totalreplay/linapple.conf

echo "== Total Replay"
install -d /var/games/apple2
install -m 644 "$STAGE/total-replay.hdv" /var/games/apple2/total-replay.hdv
# Total Replay saves preferences and high scores back to its disk image.
chown -R apple:apple /var/games/apple2

echo "== avahi (mDNS) on IPv4 only"
# Once, during a boot, avahi renamed the box applereplay-2 and then -3 within
# 12 ms of the router's IPv6 address replacing the link-local one: too fast
# for anything on the network to have claimed the name, and nothing else on
# it ever sent a packet naming the box (docs/NOTES.md). Nothing here uses
# IPv6, so avahi ignores it: no IPv6 socket, and no IPv6 addresses announced
# over IPv4, which also stops it reacting to IPv6 addresses coming and going.
sed -i -e 's/^use-ipv6=yes$/use-ipv6=no/' \
    -e 's/^#\{0,1\}publish-aaaa-on-ipv4=yes$/publish-aaaa-on-ipv4=no/' \
    /etc/avahi/avahi-daemon.conf
grep -qx 'use-ipv6=no' /etc/avahi/avahi-daemon.conf
grep -qx 'publish-aaaa-on-ipv4=no' /etc/avahi/avahi-daemon.conf

echo "== services"
install -d -m 2755 -g systemd-journal /var/log/journal
systemctl enable applereplay-fb-wc.service applereplay-hdmi-audio.service ssh.service avahi-daemon.service systemd-timesyncd.service networking.service
# The firewall: overlay/etc/nftables.conf (SSH, mDNS and ping in; everything out).
systemctl enable nftables.service
# A kiosk shouldn't be running apt in the background.
systemctl mask apt-daily.timer apt-daily-upgrade.timer
# The boot splash: applereplay-splash-end shows the address on it and ends it
# just before the login on tty1, in place of Plymouth's own services.
systemctl enable applereplay-splash-end.service
systemctl mask plymouth-quit.service plymouth-quit-wait.service
# The Apple Remote: triggerhappy turns its buttons into keys for linapple
# (overlay/etc/triggerhappy, and a drop-in so it watches only the receiver).
systemctl enable triggerhappy.service

echo "== DHCP"
# A box booted without its Ethernet cable waited dhclient's default 60 s for
# an address that can't come, and the splash and the kiosk waited with it.
# 15 s is plenty for a router on the same network; after that dhclient keeps
# trying in the background, 10 s after each round instead of its default 5
# minutes. That matters for Wi-Fi too: its dhclient starts while
# wpa_supplicant is still associating (seen: 9 s), can run out its 15 s just
# before the network is there, and then joins at the next round (with 30 s
# that took until 74 s after boot), and a cable plugged in later gets an
# address within seconds.
sed -i -e 's/^#timeout 60;$/timeout 15;/' -e 's/^#retry 60;$/retry 10;/' /etc/dhcp/dhclient.conf
grep -qx 'timeout 15;' /etc/dhcp/dhclient.conf
grep -qx 'retry 10;' /etc/dhcp/dhclient.conf

echo "== Wi-Fi"
# The built-in AirPort card (BCM4321) needs Broadcom's firmware for b43, which
# can't be redistributed: Debian's firmware-b43-installer downloads it now
# (and checks its checksum). If that download fails, the image is built
# without Wi-Fi rather than not at all; the release file says which.
if apt-get install -y --no-install-recommends firmware-b43-installer &&
    [ -f /lib/firmware/b43/ucode11.fw ]; then
    wifi_firmware=b43
else
    echo "customize.sh: WARNING: no b43 firmware (download failed?): this image has no Wi-Fi" >&2
    apt-get purge -y firmware-b43-installer || dpkg --purge --force-all firmware-b43-installer || true
    wifi_firmware=none
fi
# applereplay-wifi.service joins a network only when one is set (wifi.txt on
# the boot partition, or tools/update-box wifi). Debian's own wpa_supplicant
# service (for NetworkManager, over D-Bus) isn't used: off, to save memory.
systemctl enable applereplay-wifi.service
systemctl disable wpa_supplicant.service 2>/dev/null || true

echo "== /etc/applereplay-release (what this image is)"
# build.sh's part (commit, build time, linapple's pin and patches), then the
# kernel and linapple's binaries as built here. tests/box.sh compares a
# running box with it; a linapple replaced later (env/devroot install) shows
# as a different SHA-256.
kernel=$(basename /boot/vmlinuz-*)
kernel=${kernel#vmlinuz-}
{
    cat "$STAGE/release"
    echo "KERNEL=$kernel"
    # The untouched Total Replay disk the image ships, so tools/update-box can
    # carry the box's saves when it moves to another release.
    echo "TOTALREPLAY_SHA256=$(sha256sum < "$STAGE/total-replay.hdv" | cut -d' ' -f1)"
    echo "KERNEL_DEBIAN=$(dpkg-query -W -f '${Version}' "linux-image-$kernel")"
    echo "LINAPPLE_SDL2_SHA256=$(sha256sum < /usr/local/bin/linapple-sdl2 | cut -d' ' -f1)"
    echo "LINAPPLE_SDL1_SHA256=$(sha256sum < /usr/local/bin/linapple-sdl1 | cut -d' ' -f1)"
    echo "WIFI_FIRMWARE=$wifi_firmware"
} > /etc/applereplay-release
chmod 644 /etc/applereplay-release
cat /etc/applereplay-release

apt-get clean
rm -rf "$STAGE"
# mmdebstrap copied in the build host's resolv.conf; dhclient writes the real one.
rm -f /etc/resolv.conf
