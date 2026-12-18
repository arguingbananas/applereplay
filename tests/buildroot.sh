# What buildroot/build.sh and buildroot/mkimage.sh produced: the same promises
# tests/image.sh checks on the Debian image, where they apply here. Reads
# out/buildroot/rootfs.tar, com.apple.Boot.plist, mach_kernel and
# applereplay.img. With TEST_QEMU=1 it also boots the image (about a minute).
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

# shellcheck disable=SC3013 # dash and bash have -nt
newer=$(cd "$PROJECT" && git ls-files buildroot overlay tools/fps logo/BootLogo.png |
    grep -vE '^buildroot/((mkimage|qemu)\.sh|vuln-check|cve-ignore|kernel-sources\.txt)$|\.md$' |
    while read -r f; do [ "$f" -nt out/buildroot/rootfs.tar ] && echo "$f"; done)
check "out/buildroot/rootfs.tar is newer than its inputs (else run buildroot/build.sh)" \
    sh -c '[ -z "$1" ] || { echo "changed since the build: $1"; exit 1; }' sh "$(echo $newer)"

rel() { sed -n "s/^$1=//p" etc/applereplay-release; }
check "the release file names the system, commit and kernel ($(rel APPLEREPLAY_SYSTEM), $(rel APPLEREPLAY_COMMIT), $(rel KERNEL))" \
    sh -c "[ -n '$(rel APPLEREPLAY_SYSTEM)' ] && [ -n '$(rel APPLEREPLAY_COMMIT)' ] && [ -d 'lib/modules/$(rel KERNEL)' ]"
check "linapple is build.sh's pin and the binary the release file names" sh -c "
    [ '$(rel LINAPPLE_REF)' = \"\$('$PROJECT/buildroot/linapple-pin')\" ] &&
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
check "no compiler in the image" sh -c '! ls usr/bin | grep -E "^(i686-.*-)?(gcc|g\+\+|cc|c\+\+|cpp|clang)(-[0-9]+)?$"'

# --- Who can get in
check "no account has a usable password, and root can't log in" sh -c '
    awk -F: "\$2 !~ /^[*!]/ { print \$1; bad = 1 } END { exit bad }" etc/shadow'
check "sshd: the shared settings come first, keys only, no root" sh -c '
    [ "$(head -1 etc/ssh/sshd_config)" = "Include /etc/ssh/sshd_config.d/*.conf" ] &&
    cmp etc/ssh/sshd_config.d/totalreplay.conf "$1/overlay/etc/ssh/sshd_config.d/totalreplay.conf"' sh "$PROJECT"
check "no keys and no games in rootfs.tar (mkimage.sh adds them)" sh -c '
    ! ls etc/ssh/ssh_host_* home/apple/.ssh var/games/apple2/* 2>/dev/null | grep .'
check "only sudo is setuid root" sh -c '
    s=$(tar -tvf "$1" | awk "/^-..s/ { print \$NF }"); echo "$s"; [ "$s" = ./usr/bin/sudo ]' sh "$B/rootfs.tar"
check "no console logins" sh -c '! find etc/systemd usr/lib/systemd -name "*getty@*" | grep .'
check "the firewall is the Debian image's, for IPv4" sh -c '
    grep -q "policy drop" etc/nftables.conf && grep -q "ip saddr @local_ipv4 tcp dport 22 accept" etc/nftables.conf'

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
        usr/local/sbin/applereplay-fb-wc usr/local/sbin/applereplay-hdmi-audio etc/triggerhappy/triggers.d/applereplay-remote.conf; do
        cmp "$f" "$1/overlay/$f" || exit 1
    done' sh "$PROJECT"

# --- The kernel
check "the kernel has no driver for the internal disk, none for a display, and no IPv6" sh -c '
    m=$(ls -d lib/modules/*); ! cat "$m/modules.builtin" "$m/modules.dep" |
        grep -v drm_panel_orientation_quirks | grep -E "/(ata|gpu/drm|ipv6)/"'
check "the USB stick's drivers are built in (there is no initramfs)" sh -c '
    m=$(ls -d lib/modules/*)
    for d in ehci-pci usb-storage sd_mod ext4; do grep -q "/$d.ko" "$m/modules.builtin" || { echo "$d"; exit 1; }; done'
size=$(wc -c < "$B/bzImage")
check "the kernel is under 6 MB ($size bytes; each MB is 2.4 s of boot)" [ "$size" -lt 6000000 ]

if [ -f "$B/applereplay.img" ]; then
    check "the kernel flags name the image's root partition" sh -c '
        id=$(sed -n "s/.*root=PARTUUID=\([0-9a-f-]*\) .*/\1/p" "$1/out/buildroot/com.apple.Boot.plist")
        "$1/env/run" sgdisk -i 2 out/buildroot/applereplay.img | grep -i "unique GUID: $id"' sh "$PROJECT"
    check "the boot partition holds boot.efi, mach_kernel, the logo and Dummy.kext" "$PROJECT/env/run" sh -ec '
        for f in boot.efi mach_kernel com.apple.Boot.plist BootLogo.png System/Library/Extensions/Dummy.kext/Contents/Info.plist; do
            mdir -b -i out/buildroot/applereplay.img@@1M "::/$f"
        done'
else
    echo "  skip  the image's partitions (run buildroot/mkimage.sh)"
fi

if [ "${TEST_QEMU:-}" != 1 ]; then
    echo "  skip  booting it in QEMU (TEST_QEMU=1)"
    return 0
fi

# --- The image, booted in QEMU (what that can't show: buildroot/qemu.sh)
check "there is a test image (buildroot/mkimage.sh test)" [ -f "$B/test.img" ] || return 1
"$PROJECT/buildroot/qemu.sh" >"$T/qemu.log" 2>&1 &
qemu=$!
trap 'kill $qemu 2>/dev/null' EXIT
printf '[127.0.0.1]:2222 %s\n' "$(cut -d' ' -f1,2 "$B/testkeys/ssh_host_ed25519_key.pub")" >"$T/known_hosts"
vm() {
    ssh -F none -i "$B/testkeys/login" -o IdentitiesOnly=yes -o UserKnownHostsFile="$T/known_hosts" \
        -o BatchMode=yes -o ConnectTimeout=5 -p 2222 apple@127.0.0.1 "$@"
}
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
check "listening: sshd, avahi and dhcpcd only" vm '
    l=$(sudo netstat -lntup 2>/dev/null | grep -E "^(tcp|udp)" | sed "s,.*/,,; s/[: ].*//" | sort -u); echo "$l"
    ! echo "$l" | grep -vE "^(sshd|avahi-daemon|dhcpcd)$" | grep .'
check "no IPv6" vm '[ ! -e /proc/net/if_inet6 ]'
check "only the stick's disk exists, and the root is on it" vm '
    ls /sys/block | grep -v "^sda$" | { ! grep .; }; grep -q "^/dev/root\|^/dev/sda2 / ext4" /proc/mounts'
check "avahi announces applereplay.local" vm '
    [ "$(busctl call org.freedesktop.Avahi / org.freedesktop.Avahi.Server GetHostNameFqdn)" = "s \"applereplay.local\"" ]'
echo "  note  $(vm systemd-analyze | head -1)"
echo "  note  memory: $(vm free -m | sed -n 2p)"
check "it made no host keys of its own" vm '[ "$(ls /etc/ssh/ssh_host_*_key)" = /etc/ssh/ssh_host_ed25519_key ]'
