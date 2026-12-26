#!/bin/sh
# Buildroot runs this on the finished target directory ($1), before it becomes
# rootfs.tar. Everything the Debian image and this one share is taken from the
# repository's overlay/, tools/ and logo/, so there is one copy of it; what
# has to differ is changed here, and each change is checked.
set -eu
T=$1
HERE=$(cd "$(dirname "$0")" && pwd)
REPO=$(cd "$HERE/../../.." && pwd)
SHARED=$REPO/overlay
die() { echo "post-build.sh: $*" >&2; exit 1; }

# The files taken from overlay/ as they are.
for f in \
    etc/X11/xorg.conf.d/20-fbdev.conf \
    etc/X11/xorg.conf.d/30-no-blanking.conf \
    etc/asound.conf \
    etc/avahi/avahi-daemon.conf \
    etc/dhcpcd.conf \
    etc/hostname \
    etc/hosts \
    etc/modprobe.d/applereplay-bluetooth.conf \
    etc/nftables.conf \
    etc/ssh/sshd_config.d/totalreplay.conf \
    etc/sudoers.d/apple \
    etc/sysctl.d/60-applereplay-hardening.conf \
    etc/sysctl.d/60-applereplay-network.conf \
    etc/systemd/journald.conf.d/persistent.conf \
    etc/systemd/system/applereplay-fb-wc.service \
    etc/systemd/system/applereplay-hdmi-audio.service \
    etc/systemd/system/applereplay-pad-keys@.service \
    etc/systemd/system/applereplay-pad-pair@.service \
    etc/systemd/system/applereplay-wifi.service \
    etc/systemd/system/avahi-daemon.service.d/applereplay.conf \
    etc/systemd/system/bluetooth.service.d/applereplay.conf \
    etc/systemd/system/triggerhappy.service.d/applereplay.conf \
    etc/triggerhappy/pad-keys.conf \
    etc/triggerhappy/triggers.d/applereplay-remote.conf \
    etc/udev/rules.d/90-applereplay-caps-light.rules \
    etc/udev/rules.d/99-applereplay-bluetooth.rules \
    etc/udev/rules.d/99-applereplay-pad-keys.rules \
    usr/local/lib/totalreplay/pad-select \
    usr/local/lib/totalreplay/remote-hold \
    usr/local/lib/totalreplay/screen-factor \
    usr/local/lib/totalreplay/xsession \
    usr/local/sbin/applereplay-fb-wc \
    usr/local/sbin/applereplay-hdmi-audio \
    usr/local/sbin/applereplay-pad-pair \
    usr/local/sbin/applereplay-wifi; do
    mode=644
    [ -x "$SHARED/$f" ] && mode=755
    install -D -m $mode "$SHARED/$f" "$T/$f"
done
chmod 440 "$T/etc/sudoers.d/apple"
install -D -m 755 "$REPO/tools/fps" "$T/usr/local/bin/fps"

# The kernel has no IPv6, so nftables has no "inet" tables and there are no
# IPv6 settings to turn off.
sed -i -e 's/^table inet filter {/table ip filter {/' \
    -e 's/meta l4proto { icmp, icmpv6 } accept/meta l4proto icmp accept/' "$T/etc/nftables.conf"
grep -q '^table ip filter {' "$T/etc/nftables.conf" || die "nftables.conf: no table"
if grep -v '^ *#' "$T/etc/nftables.conf" | grep -q 'inet\|icmpv6'; then die "nftables.conf still has IPv6"; fi
sed -i '/^net\.ipv6\./d' "$T/etc/sysctl.d/60-applereplay-network.conf"

# One dhcpcd for both interfaces: Ethernet's route first, as ifupdown's
# metrics do on Debian. Interface blocks go last in the file.
cat >> "$T/etc/dhcpcd.conf" <<'EOF'

interface eth0
metric 100

interface wlan0
metric 600
EOF

# applereplay-wifi looks for ifup in /usr/sbin.
install -d "$T/usr/sbin"
for name in ifup ifdown ifquery; do
    ln -sf ../local/sbin/ifup "$T/usr/sbin/$name"
done
grep -q '^netdev:' "$T/etc/group" || die "no group netdev (wpa_supplicant's control socket)"

# sshd reads the same settings as on Debian. First in the file: sshd uses the
# first value it finds. The host keys come with the image (mkimage.sh).
sed -i '/^Include \/etc\/ssh\/sshd_config.d/d' "$T/etc/ssh/sshd_config"
sed -i '1i Include /etc/ssh/sshd_config.d/*.conf' "$T/etc/ssh/sshd_config"

# linapple's settings, as hooks/customize.sh makes them.
conf=$T/etc/totalreplay/linapple.conf
sed -i 's/^Screen factor = .*/Screen factor = 1.75/' "$conf"
for line in 'Screen factor = 1.75' 'Fullscreen = 0' 'Caps Lock Mode = 0'; do
    grep -qx "$line" "$conf" || die "linapple.conf: no \"$line\""
done

# dhcpcd's configure adds this hook only when the build machine runs an NTP
# daemon of its own; the box's time comes from systemd-timesyncd.
rm -f "$T/usr/lib/dhcpcd/dhcpcd-hooks/50-ntp.conf"

# Services that packages bring and this image replaces or doesn't want.
rm -f "$T/usr/lib/systemd/system/xorg.service" "$T/usr/lib/udev/rules.d/triggerhappy.rules" \
    "$T/usr/lib/systemd/system/wpa_supplicant.service"
# No logins on any console (SSH is the way in).
rm -f "$T/usr/lib/systemd/system/getty@.service" "$T/usr/lib/systemd/system/serial-getty@.service" \
    "$T/usr/lib/systemd/system/console-getty.service" "$T/usr/lib/systemd/system/container-getty@.service" \
    "$T/usr/lib/systemd/system/autovt@.service"
rm -rf "$T/etc/systemd/system/getty.target.wants"

install -d "$T/boot/atv" "$T/var/games/apple2" "$T/var/log/journal"

# The system partition stays read-only (overlay/etc/fstab); what changes while
# the box runs lives under /var, on the data partition. Buildroot moves this
# /var to /usr/share/factory/var in the image and copies what /var lacks back
# at boot (tmpfiles.d), so a new system brings new directories but never
# overwrites a save. The target directory is reused between builds: each step
# below can run again.
# dhcpcd writes resolv.conf through the link (cat >), so into /run.
rm -f "$T/etc/resolv.conf"
ln -s ../run/resolv.conf "$T/etc/resolv.conf"
# The Wi-Fi network set over SSH (tools/update-box wifi).
rm -rf "$T/etc/wpa_supplicant"
install -d -m 755 "$T/var/lib/wpa_supplicant"
ln -s ../var/lib/wpa_supplicant "$T/etc/wpa_supplicant"
# apple's home (linapple's settings, written at each start). The login key
# isn't kept there but in /etc/ssh/authorized_keys (mkimage.sh), so it comes
# with each new system.
if [ ! -L "$T/home" ]; then
    rm -rf "$T/var/home"
    mv "$T/home" "$T/var/home"
    ln -s var/home "$T/home"
fi
# Its own file, so the shared settings from overlay/ stay as they are.
printf '%s\n' '# The login key comes with the system partition (buildroot/mkimage.sh).' \
    'AuthorizedKeysFile /etc/ssh/authorized_keys/%u' > "$T/etc/ssh/sshd_config.d/applereplay-keys.conf"

# The boot picture: PNG to PPM, which is what fbsplash draws.
S=$T/usr/share/applereplay/splash
THEME=$SHARED/usr/share/plymouth/themes/applereplay
magick=$HOST_DIR/bin/magick
install -d "$S"
"$magick" "$REPO/logo/BootLogo.png" -depth 8 "$S/logo.ppm"
for f in "$THEME"/char-*.png "$THEME"/block-[a-z]*.png; do
    name=$(basename "$f" .png)
    "$magick" "$f" -depth 8 "$S/$name.ppm"
done
# The bar: 32 blocks of 16 pixels, 4 apart, lit in fours of the Apple II's
# colours, or unlit.
on='' off=''
i=0
while [ $i -lt 8 ]; do
    for c in green violet orange blue; do
        on="$on $THEME/block-$c.png" off="$off $THEME/block-off.png"
    done
    i=$((i + 1))
done
# shellcheck disable=SC2086 # lists of files
for bar in on off; do
    if [ $bar = on ]; then files=$on; else files=$off; fi
    "$magick" $files -background black -gravity west -extent 20x16 +append \
        -crop 636x16+0+0 +repage -depth 8 "$S/bar-$bar.ppm"
done
# The shutdown line as one picture: characters 18 apart.
text='IT IS NOW SAFE TO TURN OFF YOUR COMPUTER.'
files=''
while [ -n "$text" ]; do
    rest=${text#?} c=${text%"${text#?}"} text=$rest
    case $c in
    ' ') files="$files -size 15x21 xc:black" ;;
    .) files="$files $THEME/char-dot.png" ;;
    *) files="$files $THEME/char-$c.png" ;;
    esac
done
# shellcheck disable=SC2086
"$magick" $files -background black -gravity west -extent 18x21 +append -depth 8 "$S/safe.ppm"
for f in logo:'640 360' block-green:'16 16' block-blue:'16 16' bar-on:'636 16' bar-off:'636 16' safe:'738 21'; do
    [ "$(sed -n 2p "$S/${f%%:*}.ppm")" = "${f#*:}" ] || die "${f%%:*}.ppm isn't ${f#*:}"
done

# What this image is (build.sh writes the first part; see docs/NOTES.md).
[ -f "${APPLEREPLAY_RELEASE:-}" ] || die "run it through buildroot/build.sh"
[ "$(ls "$T/lib/modules" | wc -l)" = 1 ] || die "not one kernel's modules in lib/modules"
{
    cat "$APPLEREPLAY_RELEASE"
    echo "KERNEL=$(ls "$T/lib/modules")"
    echo "LINAPPLE_SDL2_SHA256=$(sha256sum < "$T/usr/local/bin/linapple-sdl2" | cut -d' ' -f1)"
    if [ -f "$T/usr/lib/firmware/b43/ucode11.fw" ]; then echo WIFI_FIRMWARE=b43; else echo WIFI_FIRMWARE=none; fi
} > "$T/etc/applereplay-release"
cat "$T/etc/applereplay-release"
# And what is in it, for tests/box.sh and tools/update-box packages --check.
for f in "${APPLEREPLAY_PACKAGES:-}" "${APPLEREPLAY_SHOW_INFO:-}"; do
    [ -s "$f" ] || die "no package list: run it through buildroot/build.sh"
done
install -m 644 "$APPLEREPLAY_PACKAGES" "$T/usr/share/applereplay/packages"
gzip -9n < "$APPLEREPLAY_SHOW_INFO" > "$T/usr/share/applereplay/show-info.json.gz"
