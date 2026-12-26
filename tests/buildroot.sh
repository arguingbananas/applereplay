# What buildroot/build.sh and buildroot/mkimage.sh produced: the same promises
# tests/image.sh checks on the Debian image, where they apply here. Reads
# out/buildroot/rootfs.tar, com.apple.Boot.plist, mach_kernel and
# applereplay.img. With TEST_QEMU=1 it also boots the image and
# updates it (3 minutes). TEST_QEMU=boot and TEST_QEMU=update do half each, and
# can run at once with a QEMU_PORT and TEST_SCRATCH each.
B=$PROJECT/out/buildroot
[ -f "$B/rootfs.tar" ] || skip "no out/buildroot/rootfs.tar (run buildroot/build.sh)"

T=$SCRATCH/buildroot
R=$T/root
# Directories in the tarball without write permission stop rm otherwise.
[ ! -d "$T" ] || chmod -R u+w "$T"
rm -rf "$T"
mkdir -p "$R"
tar -xf "$B/rootfs.tar" -C "$R" --exclude='./dev/*'
cd "$R" || exit 1

newer=$(cd "$PROJECT" && git ls-files buildroot overlay tools/fps logo/BootLogo.png |
    grep -vE '^buildroot/((mkimage|qemu)\.sh|vuln-check|cve-ignore|packages|kernel-sources\.txt)$|\.md$' |
    newer_than out/buildroot/rootfs.tar)
check "out/buildroot/rootfs.tar is newer than its inputs (else run buildroot/build.sh)" \
    sh -c '[ -z "$1" ] || { echo "changed since the build: $1"; exit 1; }' sh "$(echo $newer)"

rel() { sed -n "s/^$1=//p" etc/applereplay-release; }
check "the release file names the system, commit and kernel ($(rel APPLEREPLAY_SYSTEM), $(rel APPLEREPLAY_COMMIT), $(rel KERNEL))" \
    sh -c "[ -n '$(rel APPLEREPLAY_SYSTEM)' ] && [ -n '$(rel APPLEREPLAY_COMMIT)' ] && [ -d 'lib/modules/$(rel KERNEL)' ]"
check "its modules are bzImage's, and no other kernel's" sh -c '
    [ "$(ls lib/modules)" = "$(file -b "$1" | sed -n "s/.*version \([^ ]*\).*/\1/p")" ]' sh "$B/bzImage"
repo_patches=$("$PROJECT/env/linapple-src" describe | sed -n 's/^LINAPPLE_PATCHES=//p' | tr -d '"')
check "linapple is build.sh's pin with patches/, and the binary the release file names" sh -c "
    [ '$(rel LINAPPLE_REF)' = \"\$('$PROJECT/buildroot/linapple-pin')\" ] &&
    [ '$(rel LINAPPLE_PATCHES | tr -d '"')' = '$repo_patches' ] &&
    [ \"\$(sha256sum < usr/local/bin/linapple-sdl2 | cut -d' ' -f1)\" = '$(rel LINAPPLE_SDL2_SHA256)' ]"
check "every program and library is 32-bit x86, and finds its libraries" sh -c '
    find bin/ sbin/ usr/bin usr/sbin usr/lib usr/local usr/libexec -type f 2>/dev/null | sort -u | while read -r f; do
        case $(file -b "$f") in
        *"ELF 32-bit"*80386* | *"ELF 32-bit"*i386*) echo "$f" ;;
        *ELF*) echo "not i386: $f" >&2; exit 1 ;;
        esac
    done > ../elves || exit 1
    find usr/lib lib usr/libexec -name "*.so*" | sed "s,.*/,," | sort -u > ../libs
    while read -r f; do
        readelf -d "$f" 2>/dev/null | sed -n "s/.*(NEEDED).*\[\(.*\)\]/\1/p" | while read -r l; do
            grep -qxF "$l" ../libs || { echo "$f needs $l"; exit 1; }
        done || exit 1
    done < ../elves'
check "linapple has no libcurl and no OpenGL" sh -c '
    ! readelf -d usr/local/bin/linapple-sdl2 | grep -iE "NEEDED.*(curl|libGL)"'
check "no dhcpcd hook that depends on the build machine (50-ntp.conf)" [ ! -e usr/lib/dhcpcd/dhcpcd-hooks/50-ntp.conf ]
check "no compiler in the image" sh -c '! ls usr/bin | grep -E "^(i686-.*-)?(gcc|g\+\+|cc|c\+\+|cpp|clang)(-[0-9]+)?$"'

check "the package list in the image is this build's, and the one recorded in buildroot/packages" sh -c '
    cmp usr/share/applereplay/packages "$2/packages" && zcat usr/share/applereplay/show-info.json.gz | cmp - "$2/show-info.json" &&
    { diff "$1/buildroot/packages" "$2/packages" || { echo "run buildroot/vuln-check --record"; exit 1; }; }' sh "$PROJECT" "$B"

check "the versions pinned ahead of Buildroot's are the ones built (buildroot/pins.mk)" sh -c '
    pins=$(sed -n "s/^override \(.*\)_VERSION = /\1 /p" "$1/buildroot/pins.mk" | tr A-Z a-z)
    built=$(tr "A-Z-" "a-z_" < "$2/packages")
    [ -z "$pins" ] || echo "$pins" | while read -r p; do
        echo "$built" | grep -qxF "$p" || { echo "not built: $p"; exit 1; }
    done' sh "$PROJECT" "$B"

if [ -f "$B/kernel-sources.txt" ]; then
    check "the files the kernel compiles are those recorded in buildroot/kernel-sources.txt" sh -c '
        cmp "$1/buildroot/kernel-sources.txt" "$2/kernel-sources.txt" || { echo "run buildroot/vuln-check --record"; exit 1; }' sh "$PROJECT" "$B"
fi

if [ -d "$B/src" ] && "$PROJECT/env/run" python3 -c 'import magic, flake8' 2>/dev/null; then
    check "Buildroot's own style check finds nothing in our packages (check-package)" "$PROJECT/env/run" buildroot/build.sh lint
else
    echo "  skip  check-package (needs out/buildroot/src, which buildroot/build.sh config fetches, and python3-magic and python3-flake8: env/bootstrap.sh, or in an older env/root env/run apt-get -o APT::Sandbox::User=root install python3-magic python3-flake8)"
fi

# --- Who can get in
check "no account has a usable password, and root can't log in" sh -c '
    awk -F: "\$2 !~ /^[*!]/ { print \$1; bad = 1 } END { exit bad }" etc/shadow'
check "sshd: the shared settings come first, keys only, no root" sh -c '
    [ "$(head -1 etc/ssh/sshd_config)" = "Include /etc/ssh/sshd_config.d/*.conf" ] &&
    cmp etc/ssh/sshd_config.d/totalreplay.conf "$1/overlay/etc/ssh/sshd_config.d/totalreplay.conf"' sh "$PROJECT"
check "no keys, machine ID or games in rootfs.tar (mkimage.sh adds them)" sh -c '
    ! ls etc/ssh/ssh_host_* etc/ssh/authorized_keys usr/share/factory/var/games/apple2/* var/games/apple2/* 2>/dev/null | grep . &&
    [ ! -s etc/machine-id ]'
check "sshd takes the login key from the system partition, not the home directory" \
    grep -qx 'AuthorizedKeysFile /etc/ssh/authorized_keys/%u' etc/ssh/sshd_config.d/applereplay-keys.conf
check "only sudo is setuid root" sh -c '
    s=$(tar -tvf "$1" | awk "/^-..s/ { print \$NF }"); echo "$s"; [ "$s" = ./usr/bin/sudo ]' sh "$B/rootfs.tar"
check "no console logins" sh -c '! find etc/systemd usr/lib/systemd -name "*getty@*" | grep .'
check "the firewall is the Debian image's, for IPv4" sh -c '
    grep -q "policy drop" etc/nftables.conf && grep -q "ip saddr @local_ipv4 tcp dport 22 accept" etc/nftables.conf'

# --- The read-only system partition, and /var on the data partition
check "fstab: no line for / (the kernel mounts it read-only), /var on the data partition" sh -c '
    ! grep -v "^#" etc/fstab | awk "\$2 == \"/\"" | grep . &&
    grep -v "^#" etc/fstab | grep -qE "^PARTLABEL=applereplay-data +/var +ext4 +rw"'
check "what changes at run time is reached through /var" sh -c '
    [ "$(readlink home)" = var/home ] && [ "$(readlink etc/wpa_supplicant)" = ../var/lib/wpa_supplicant ] &&
    [ "$(readlink etc/resolv.conf)" = ../run/resolv.conf ]'
check "the factory copy of /var, and the boot-time lines that fill /var from it" sh -c '
    for d in games home lib log; do grep -qx "C! /var/$d - - - -" usr/lib/tmpfiles.d/00-buildroot-var.conf || exit 1; done
    grep -qx "C! /var/lib/wpa_supplicant - - - -" usr/lib/tmpfiles.d/00-buildroot-var.conf'
check "in it, the saves directory and the home directory are apple's, and nothing is world-writable" sh -c '
    t=$(tar -tvf "$1" --numeric-owner)
    echo "$t" | grep -qE "^drwxr-xr-x 1000/1000 .* \./usr/share/factory/var/games/apple2/\$" &&
    echo "$t" | grep -qE "^drwxr-x--- 1000/1000 .* \./usr/share/factory/var/home/apple/\$" &&
    ! echo "$t" | grep -E "^d.......w[^t] .* \./(usr/share/factory/)?var/"' sh "$B/rootfs.tar"

# The image's own nft and systemd check its rules and units. A user namespace
# with root's rights in it is needed, which Ubuntu's AppArmor can refuse.
if unshare -rn true 2>/dev/null; then
    check "the image's nft accepts its firewall rules (nft -c)" \
        unshare -rn --root="$R" /usr/sbin/nft -c -f /etc/nftables.conf
    check "tests/box.sh's firewall check reads this image's own nft listing right (SSH and mDNS from local addresses only)" \
        fw_listing_check "$R" /usr/sbin/nft
else
    echo "  skip  nft -c (this system doesn't let unshare make a user namespace)"
fi
check "the image's systemd finds nothing wrong in its units (systemd-analyze verify)" sh -c '
    out=$(bwrap --bind . / --proc /proc --dev /dev --tmpfs /run --unshare-all /bin/sh -c \
        "systemd-analyze verify --man=no /etc/systemd/system/*.service" 2>&1) && [ -z "$out" ] || { echo "$out"; exit 1; }'

# --- What starts
check "the services that start are exactly the preset's" sh -c '
    find etc/systemd/system -path "*.wants/*" -o -path "*.requires/*" | sed "s,.*/,," | sort -u > ../enabled
    sed -n "s/^enable //p" usr/lib/systemd/system-preset/10-applereplay.preset | sort -u > ../wanted
    diff ../wanted ../enabled'
check "each of our services runs a program that exists" sh -c '
    for u in etc/systemd/system/*.service; do
        [ -f "$u" ] || continue
        for p in $(sed -n "s/^Exec[A-Za-z]*=[-!+@]*\([^ ]*\).*/\1/p" "$u"); do
            [ -e ".$p" ] || { echo "$u: $p"; exit 1; }
        done
    done'
check "Wi-Fi: the AirPort card's firmware, and groups the configuration names" sh -c '
    for f in ucode11.fw n0initvals11.fw n0bsinitvals11.fw; do [ -f usr/lib/firmware/b43/$f ] || exit 1; done
    grep -q "^netdev:" etc/group'
check "the session, remote and sound scripts are the Debian image's" sh -c '
    for f in usr/local/lib/totalreplay/xsession usr/local/lib/totalreplay/screen-factor usr/local/sbin/applereplay-wifi \
        usr/local/sbin/applereplay-fb-wc usr/local/sbin/applereplay-hdmi-audio usr/local/sbin/applereplay-pad-pair \
        usr/local/lib/totalreplay/remote-hold usr/local/lib/totalreplay/pad-select etc/triggerhappy/pad-keys.conf \
        etc/udev/rules.d/99-applereplay-pad-keys.rules etc/systemd/system/applereplay-pad-keys@.service etc/triggerhappy/triggers.d/applereplay-remote.conf \
        etc/udev/rules.d/99-applereplay-bluetooth.rules etc/modprobe.d/applereplay-bluetooth.conf; do
        cmp "$f" "$1/overlay/$f" || exit 1
    done
' sh "$PROJECT"
check "wireless controllers: bluetoothd, its client and the kernel's drivers, started only by an adapter" sh -c '
    for f in usr/bin/bluetoothctl usr/libexec/bluetooth/bluetoothd usr/bin/flock usr/bin/mkfifo usr/bin/timeout \
        usr/share/dbus-1/system.d/bluetooth.conf; do [ -e "$f" ] || { echo "no $f"; exit 1; }; done
    for m in btusb hidp uhid hid-microsoft; do find lib/modules/ -name "$m.ko*" | grep -q . || { echo "no $m"; exit 1; }; done
    [ -L etc/systemd/system/bluetooth.target.wants/bluetooth.service ] && ! ls etc/systemd/system/multi-user.target.wants | grep bluetooth'
check "the joystick is a controller whenever one is plugged in, else the keypad" joystick_setup "$R"

# --- The kernel
check "the kernel has no driver for the internal disk, none for a display, and no IPv6" sh -c '
    m=$(ls -d lib/modules/*); ! cat "$m/modules.builtin" "$m/modules.dep" |
        grep -v drm_panel_orientation_quirks | grep -E "/(ata|gpu/drm|ipv6)/"'
check "the USB stick's drivers are built in (there is no initramfs)" sh -c '
    m=$(ls -d lib/modules/*)
    for d in ehci-pci usb-storage sd_mod ext4; do grep -q "/$d.ko" "$m/modules.builtin" || { echo "$d"; exit 1; }; done'
check "so are Ethernet's and the boot partition's, to repair a box whose kernel has no modules" sh -c '
    m=$(ls -d lib/modules/*)
    for d in 8139too mii vfat nls_cp437 nls_iso8859-1; do grep -q "/$d.ko" "$m/modules.builtin" || { echo "$d"; exit 1; }; done'
size=$(wc -c < "$B/bzImage")
check "the kernel is under 6 MB ($size bytes; each MB is 2.4 s of boot)" [ "$size" -lt 6000000 ]

# The stick's image, or where there is none (no assets or keys) the test image.
IMG=applereplay
[ -f "$B/$IMG.img" ] || IMG="test"
if [ -f "$B/$IMG.img" ]; then
    check "partitions: boot, systems A and B, data; the flags name A (and -b.plist B), read-only" sh -c '
        p=$("$1/env/run" sgdisk -p out/buildroot/$2.img | awk "/^ +[0-9]/ { print \$1, \$4 \$5, \$7 }" | tr "\n" " ")
        [ "$p" = "1 511.0MiB boot 2 1024.0MiB applereplay-a 3 1024.0MiB applereplay-b 4 512.0MiB applereplay-data " ] || { echo "$p"; exit 1; }
        for x in 2: 3:-b; do
            id=$(sed -n "s/.*root=PARTUUID=\([0-9a-f-]*\) .*/\1/p" "$1/out/buildroot/com.apple.Boot${x#*:}.plist")
            "$1/env/run" sgdisk -i ${x%%:*} out/buildroot/$2.img | grep -qi "unique GUID: $id" || exit 1
            grep -q "<string>root=PARTUUID=$id rootfstype=ext4 rootwait ro " "$1/out/buildroot/com.apple.Boot${x#*:}.plist" || exit 1
        done' sh "$PROJECT" "$IMG"
    check "system B is empty (zeros where a filesystem would start), and the bmap writes them" sh -c '
        [ "$(dd if="$1" bs=1M skip=1536 count=1 status=none | tr -d "\0" | wc -c)" = 0 ] &&
        grep -q "<Range[^>]*> *393216-" "${1%.img}.bmap"' sh "$B/$IMG.img"
    check "the system image for tools/update-box: its hashes, and mach_kernel the one beside it" sh -c '
        cd "$1" && grep -qE "^system [0-9a-f]{64} 1073741824$" $2-system.sha256 &&
        [ "$(sed -n "s/^mach_kernel //p" $2-system.sha256)" = "$(sha256sum < mach_kernel | cut -d" " -f1)" ] &&
        grep -q "^IMAGE_MADE=" $2-system.release' sh "$B" "$IMG"
    check "the boot partition holds boot.efi, mach_kernel, the logo and Dummy.kext" "$PROJECT/env/run" sh -ec '
        for f in boot.efi mach_kernel com.apple.Boot.plist BootLogo.png System/Library/Extensions/Dummy.kext/Contents/Info.plist; do
            mdir -b -i "out/buildroot/$1.img@@1M" "::/$f"
        done' sh "$IMG"
else
    echo "  skip  the image's partitions (run buildroot/mkimage.sh)"
fi

case ${TEST_QEMU:-} in 1 | boot | update) ;; *)
    echo "  skip  booting it in QEMU (TEST_QEMU=1)"
    return 0
    ;;
esac
export QEMU_PORT="${QEMU_PORT:-2222}"

# --- The image, booted in QEMU (what that can't show: buildroot/qemu.sh)
check "there is a test image (buildroot/mkimage.sh test)" [ -f "$B/test.img" ] || return 1
printf '[127.0.0.1]:%s %s\n' "$QEMU_PORT" "$(cut -d' ' -f1,2 "$B/testkeys/ssh_host_ed25519_key.pub")" >"$T/known_hosts"
vm() {
    ssh -F none -i "$B/testkeys/login" -o IdentitiesOnly=yes -o UserKnownHostsFile="$T/known_hosts" \
        -o BatchMode=yes -o ConnectTimeout=5 -p "$QEMU_PORT" apple@127.0.0.1 "$@"
}
if [ "$TEST_QEMU" != update ]; then
"$PROJECT/buildroot/qemu.sh" >"$T/qemu.log" 2>&1 &
qemu=$!
trap 'kill $qemu 2>/dev/null' EXIT
i=0
while [ $i -lt 90 ] && ! vm true 2>/dev/null; do sleep 2; i=$((i + 1)); done
check "it boots and answers SSH" vm true || return 1
i=0
while [ $i -lt 60 ] && ! vm pidof linapple-sdl2 >/dev/null; do sleep 2; i=$((i + 1)); done
check "linapple runs, as apple" vm '[ "$(stat -c %U /proc/$(pidof linapple-sdl2))" = apple ]'
# applereplay-fb-wc needs the Apple TV's efifb; nothing else may fail.
check "no service failed but applereplay-fb-wc" vm '
    ! systemctl --failed --plain --no-legend | grep -v "^applereplay-fb-wc" | grep .'
check "sudo works for apple over SSH, and not inside the kiosk's session" vm '
    sudo -n true && grep -q "^NoNewPrivs:.*1" /proc/$(pidof linapple-sdl2)/status'
check "the firewall is loaded: everything dropped but what it names" vm '
    sudo nft list ruleset | grep -q "hook input.*policy drop"'
# BusyBox's netstat can't name programs; the ports say enough: 22 sshd, 5353
# avahi, 68 dhcpcd. The list must hold sshd, so it can't pass by being empty.
check "listening: SSH, mDNS and DHCP only" vm '
    l=$(sudo netstat -lntu | awk "/^(tcp|udp)/ { sub(/.*:/, \"\", \$4); print \$1, \$4 }" | sort -u); echo "$l"
    echo "$l" | grep -qx "tcp 22" && ! echo "$l" | grep -vxE "tcp 22|udp (68|5353)" | grep .'
check "no IPv6" vm '[ ! -e /proc/net/if_inet6 ]'
check "only the stick's disk exists; the system (A) is on it, read-only, and /var on its data partition" vm '
    ls /sys/block | grep -v "^sda$" | { ! grep .; } &&
    grep -q "^/dev/root / ext4 ro[, ]" /proc/mounts && grep -q "^/dev/sda4 /var ext4 rw[, ]" /proc/mounts &&
    [ "$(readlink -f /dev/disk/by-partlabel/applereplay-a)" = /dev/sda2 ] && ! sudo touch /usr/x 2>/dev/null'
check "the first boot filled /var: the saves and the home directory are apple's" vm '
    [ "$(stat -c %U:%a /var/games/apple2/total-replay.hdv)" = apple:644 ] &&
    [ "$(stat -c %U:%a /home/apple)" = apple:750 ] && [ -d /var/log/journal/"$(cat /etc/machine-id)" ]'
check "the boot picture's bar ran, and its time is kept for the next boot" vm '
    [ "$(systemctl show -P Result applereplay-progress)" = success ] && ! systemctl -q is-active applereplay-progress &&
    t=$(cat /var/lib/applereplay/splash-time) && echo "$t" && [ "$t" -gt 100 ] && [ "$t" -lt 12000 ]'
check "without a Bluetooth adapter: no bluetoothd, no Bluetooth in the kernel, and a search says so" vm '
    ! pidof bluetoothd && ! grep -qE "^(bluetooth|btusb) " /proc/modules &&
    ! sudo /usr/local/sbin/applereplay-pad-pair now 2>/tmp/pad && grep "no Bluetooth adapter" /tmp/pad'
check "avahi announces applereplay.local" vm '
    [ "$(busctl call org.freedesktop.Avahi / org.freedesktop.Avahi.Server GetHostNameFqdn)" = "s \"applereplay.local\"" ]'
echo "  note  $(vm systemd-analyze | head -1)"
echo "  note  memory: $(vm free -m | sed -n 2p)"
check "it made no host keys of its own" vm '[ "$(ls /etc/ssh/ssh_host_*_key)" = /etc/ssh/ssh_host_ed25519_key ]'

# A kernel without its modules, as after a power cut between the renames of
# mach_kernel and the boot flags: it must still be reachable, and repairable.
kill $qemu 2>/dev/null
wait $qemu 2>/dev/null
QEMU_APPEND=nomodule "$PROJECT/buildroot/qemu.sh" >"$T/qemu-nomodule.log" 2>&1 &
qemu=$!
i=0
while [ $i -lt 90 ] && ! vm true 2>/dev/null; do sleep 2; i=$((i + 1)); done
check "with no kernel module loaded, it answers SSH and can write the boot partition" vm '
    [ ! -s /proc/modules ] && sudo mount /boot/atv && echo ok | sudo tee /boot/atv/probe >/dev/null &&
    sudo umount /boot/atv && sudo mount /boot/atv && sudo grep -qx ok /boot/atv/probe && sudo umount /boot/atv'

# --- An update: system A to B and back, on a copy of the image that keeps
# what is written to it. QEMU ends on each reboot and starts again, reading
# the boot flags from the copy's boot partition, as the firmware does.
kill $qemu 2>/dev/null
wait $qemu 2>/dev/null
fi
[ "$TEST_QEMU" != boot ] || return 0
cp --sparse=always "$B/test.img" "$B/update-test.img"
rm -f "$T/stop"
(while [ ! -f "$T/stop" ]; do QEMU_IMAGE=update-test.img "$PROJECT/buildroot/qemu.sh" >>"$T/qemu-update.log" 2>&1; done) &
loop=$!
trap 'touch "$T/stop"; pkill -P $loop; kill $loop 2>/dev/null; rm -f "$B/update-test.img"' EXIT
# update-box's ssh, and an out/ whose system update-box takes for a newer one.
printf '#!/bin/sh\nshift\nexec ssh -F none -i "%s" -o IdentitiesOnly=yes -o UserKnownHostsFile="%s" -o BatchMode=yes -o ConnectTimeout=5 -p %s apple@127.0.0.1 "$@"\n' \
    "$B/testkeys/login" "$T/known_hosts" "$QEMU_PORT" > "$T/ssh"
chmod +x "$T/ssh"
O=$T/out/buildroot
mkdir -p "$O"
for f in mach_kernel com.apple.Boot.plist com.apple.Boot-b.plist test-system.ext4.gz test-system.sha256; do
    ln -s "$B/$f" "$O/$f"
done
sed 's/^IMAGE_MADE=.*/IMAGE_MADE=newer/' "$B/test-system.release" > "$O/test-system.release"
# As scripts, so the checks' sh -c can run them.
printf '#!/bin/sh\nUPDATE_BOX_SSH="%s" UPDATE_BOX_OUT="%s" UPDATE_BOX_SYSTEM=test UPDATE_BOX_REBOOT_WAIT=240 exec "%s" "$@" qemu\n' \
    "$T/ssh" "$T/out" "$PROJECT/tools/update-box" > "$T/ub"
printf '#!/bin/sh\nexec "%s" qemu "$@"\n' "$T/ssh" > "$T/vm"
chmod +x "$T/ub" "$T/vm"
i=0
while [ $i -lt 90 ] && ! vm true 2>/dev/null; do sleep 2; i=$((i + 1)); done
partuuid() { vm cat /proc/cmdline | sed -n 's/.*root=PARTUUID=\([^ ]*\).*/\1/p'; }
A=$(sed -n 's/.*root=PARTUUID=\([^ <]*\).*/\1/p' "$B/com.apple.Boot.plist")
BP=$(sed -n 's/.*root=PARTUUID=\([^ <]*\).*/\1/p' "$B/com.apple.Boot-b.plist")
vm 'touch ~/before-update' >/dev/null 2>&1
check "update-box system: writes system B, reads it back, boots it" sh -c '
    "$0/ub" system >"$0/update.log" 2>&1 || { cat "$0/update.log"; exit 1; }; grep -q "runs system b now" "$0/update.log"' "$T"
check "system B is running, read-only, and has the data partition A wrote to" sh -c '
    [ "$1" = "$2" ] && "$0/vm" "grep -q \"^/dev/root / ext4 ro[, ]\" /proc/mounts && test -f ~/before-update"' \
    "$T" "$(partuuid)" "$BP"
check "update-box system --rollback: boots system A again" sh -c '
    "$0/ub" system --rollback >"$0/rollback.log" 2>&1 || { cat "$0/rollback.log"; exit 1; }' "$T"
check "system A is running again" [ "$(partuuid)" = "$A" ]
# A write cut short (here, by a damaged download): B must not count as a system.
head -c 1000000 "$B/test-system.ext4.gz" > "$T/short.gz"
ln -sf "$T/short.gz" "$O/test-system.ext4.gz"
check "an update whose write fails leaves A running, and B not counted as a system" sh -c '
    ! "$0/ub" system >"$0/short.log" 2>&1 && grep -q "still boots system a" "$0/short.log" &&
    ! "$0/ub" system --rollback >"$0/short-rollback.log" 2>&1 && grep -q "holds no complete system" "$0/short-rollback.log"' "$T"
check "and A still runs, with the saves" sh -c '[ "$1" = "$2" ] && "$0/vm" "test -f ~/before-update"' "$T" "$(partuuid)" "$A"
