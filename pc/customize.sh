#!/bin/sh
# Runs inside the PC image's chroot as mmdebstrap's last customize step
# (pc/build.sh stages what it needs in $STAGE). The PC's counterpart of
# ../hooks/customize.sh and ../hooks/remove-build-tools.sh.
set -eu
STAGE=/var/tmp/stage
export DEBIAN_FRONTEND=noninteractive

echo "== overlay"
if [ -n "$(find "$STAGE/overlay" -name '*[[:space:]\\]*')" ]; then
    echo "customize.sh: the overlay has a file name with whitespace or a backslash" >&2
    exit 1
fi
find "$STAGE/overlay" -type f -exec chmod go-w {} +
cp -r --no-preserve=ownership "$STAGE/overlay/." /
chmod 0440 /etc/sudoers.d/apple
(cd "$STAGE/overlay" && find . -type f | LC_ALL=C sort | while read -r f; do
    echo "$(sha256sum < "$f" | cut -d' ' -f1)  ${f#.}"
done) > /usr/local/lib/totalreplay/overlay.sha256
mkdir -p /boot/atv

echo "== user apple"
groups=""
for g in video audio input render plugdev; do
    if getent group "$g" >/dev/null; then groups="$groups${groups:+,}$g"; fi
done
useradd --create-home --shell /bin/bash --groups "$groups" apple
usermod -p '*' apple   # no password, but SSH key logins work
cat > /home/apple/.bash_profile <<'EOF'
[ -f ~/.bashrc ] && . ~/.bashrc
if [ "$(tty)" = /dev/tty1 ] && [ ! -e /etc/totalreplay/no-kiosk ]; then
    # Which of the PC's sound outputs has the TV: ~/.asoundrc.
    /usr/local/lib/totalreplay/sound-output | systemd-cat -t sound-output
    exec /usr/local/bin/totalreplay-kiosk
fi
EOF
touch /home/apple/.hushlogin
install -d -m 700 /home/apple/.ssh
install -m 600 "$STAGE/authorized_keys" /home/apple/.ssh/authorized_keys
chown -R apple:apple /home/apple

echo "== SSH host keys"
rm -f /etc/ssh/ssh_host_*
install -m 600 "$STAGE"/hostkeys/ssh_host_*_key /etc/ssh/
install -m 644 "$STAGE"/hostkeys/ssh_host_*_key.pub /etc/ssh/

echo "== linapple"
cp -r --no-preserve=ownership "$STAGE/linapple" /var/tmp/linapple
cd /var/tmp/linapple
cmake -S . -B build -DFRONTEND=sdl2 -DBUILD_TESTING=OFF -DENABLE_FTP=OFF \
    -DCMAKE_BUILD_TYPE=Release -DENABLE_STRICT_WARNINGS=OFF
cmake --build build -j"$(nproc)"
install -m 755 build/linapple /usr/local/bin/linapple-sdl2
install -d /etc/totalreplay
# The session works out the factor for the screen at startup; this is only
# for when it can't.
sed -e 's/^Screen factor = .*/Screen factor = 1.75/' res/linapple.conf > /etc/totalreplay/linapple.conf
grep -qx 'Fullscreen = 0' /etc/totalreplay/linapple.conf
grep -qx 'Caps Lock Mode = 0' /etc/totalreplay/linapple.conf
cd /
rm -rf /var/tmp/linapple
install -m 755 "$STAGE/fps" /usr/local/bin/fps

echo "== Total Replay"
install -d /var/games/apple2
install -m 644 "$STAGE/total-replay.hdv" /var/games/apple2/total-replay.hdv
chown -R apple:apple /var/games/apple2

echo "== services"
install -d -m 2755 -g systemd-journal /var/log/journal
systemctl enable applereplay-battery.timer ssh.service avahi-daemon.service systemd-timesyncd.service networking.service \
    nftables.service applereplay-splash-end.service applereplay-wifi.service
systemctl mask apt-daily.timer apt-daily-upgrade.timer plymouth-quit.service plymouth-quit-wait.service
systemctl disable wpa_supplicant.service 2>/dev/null || true
# Its own service is for the Apple Remote, which a PC hasn't got; each
# controller starts one for its buttons (applereplay-pad-keys@.service).
systemctl disable triggerhappy.service triggerhappy.socket 2>/dev/null || true

echo "== boot loader (Debian's signed shim and GRUB, so Secure Boot can stay on)"
# Only their .efi files, for the stick's EFI partition: nothing on the PC ever
# installs or updates a boot loader.
mkdir "$STAGE/efi" "$STAGE/efi/debs"
(cd "$STAGE/efi/debs" && apt-get download shim-signed grub-efi-amd64-signed)
for d in "$STAGE"/efi/debs/*.deb; do dpkg-deb -x "$d" "$STAGE/efi/x"; done
cp "$STAGE/efi/x/usr/lib/shim/shimx64.efi.signed" "$STAGE/efi/shimx64.efi"
cp "$STAGE/efi/x/usr/lib/grub/x86_64-efi-signed/grubx64.efi.signed" "$STAGE/efi/grubx64.efi"
for d in "$STAGE"/efi/debs/*.deb; do
    echo "$(dpkg-deb -f "$d" Package) $(dpkg-deb -f "$d" Version)"
done > "$STAGE/efi/versions"
# And GRUB for a PC with the older BIOS firmware (or UEFI's imitation of it):
# boot.img for the stick's first sector, core.img for its BIOS boot partition
# (pc/mkimage.sh). It reads the same grub.cfg, from the first partition of the
# disk it was started from. A picture mode is set first, for the boot picture.
mkdir "$STAGE/bios"
(cd "$STAGE/bios" && apt-get download grub-common grub-pc-bin libdevmapper1.02.1)
for d in "$STAGE"/bios/*.deb; do dpkg-deb -x "$d" "$STAGE/bios/x"; done
cat > "$STAGE/bios/early.cfg" <<'EOF'
set gfxmode=auto
terminal_output gfxterm
normal
EOF
LD_LIBRARY_PATH="$STAGE/bios/x/usr/lib/x86_64-linux-gnu" \
    "$STAGE/bios/x/usr/bin/grub-mkimage" -O i386-pc -d "$STAGE/bios/x/usr/lib/grub/i386-pc" \
    -p '(,gpt1)/EFI/debian' -c "$STAGE/bios/early.cfg" -o "$STAGE/efi/core.img" \
    biosdisk part_gpt fat normal linux boot echo test all_video gfxterm
cp "$STAGE/bios/x/usr/lib/grub/i386-pc/boot.img" "$STAGE/efi/boot.img"
for d in "$STAGE"/bios/grub-pc-bin*.deb; do
    echo "$(dpkg-deb -f "$d" Package) $(dpkg-deb -f "$d" Version)"
done >> "$STAGE/efi/versions"
tar -C "$STAGE/efi" -cf /var/tmp/efi.tar shimx64.efi grubx64.efi boot.img core.img versions

echo "== the splash in the initramfs"
update-initramfs -u -k all

echo "== build tools out"
# As ../hooks/remove-build-tools.sh: binutils and the kernel's headers stay.
apt-mark manual binutils linux-libc-dev > /dev/null
compilers=$(dpkg-query -W -f '${Package}\n' 'gcc*' 'g++*' 'cpp*' 2>/dev/null | grep -vE '^gcc-[0-9]+-base$')
# shellcheck disable=SC2086  # package names, split on purpose
apt-get purge -y --autoremove build-essential cmake pkg-config make dpkg-dev libc6-dev \
    libzip-dev zlib1g-dev libsdl2-dev $compilers
hash -r   # this shell remembers where cmake was
for tool in gcc g++ cc c++ cmake make; do
    if command -v "$tool" > /dev/null; then echo "$tool is still installed" >&2; exit 1; fi
done
if ldd /usr/local/bin/linapple-sdl2 | grep 'not found'; then echo "linapple: missing libraries" >&2; exit 1; fi

echo "== /etc/applereplay-release"
kernel=$(basename /boot/vmlinuz-*)
kernel=${kernel#vmlinuz-}
{
    cat "$STAGE/release"
    echo "KERNEL=$kernel"
    echo "TOTALREPLAY_SHA256=$(sha256sum < "$STAGE/total-replay.hdv" | cut -d' ' -f1)"
    echo "KERNEL_DEBIAN=$(dpkg-query -W -f '${Version}' "linux-image-$kernel")"
    echo "LINAPPLE_SDL2_SHA256=$(sha256sum < /usr/local/bin/linapple-sdl2 | cut -d' ' -f1)"
    echo "BOOT_LOADER=\"$(paste -sd' ' "$STAGE/efi/versions")\""
} > /etc/applereplay-release
chmod 644 /etc/applereplay-release
cat /etc/applereplay-release

apt-get clean
rm -rf "$STAGE"
rm -f /etc/resolv.conf
