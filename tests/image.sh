# What ./build.sh and ./mkimage.sh produced: catches build mistakes before a
# stick is written. Reads out/rootfs.tar, out/com.apple.Boot.plist and
# out/totalreplay.img; the partition checks use the toolchain (env/run).
[ -f "$PROJECT/out/rootfs.tar" ] || skip "no out/rootfs.tar (run ./build.sh)"

T=$SCRATCH/image
rm -rf "$T"
mkdir -p "$T/root"
# One pass over the tarball for the files we look at.
tar -x -f "$PROJECT/out/rootfs.tar" -C "$T/root" --wildcards \
    ./etc/hostname ./etc/applereplay-release ./etc/asound.conf ./etc/avahi/avahi-daemon.conf ./etc/X11 ./etc/totalreplay \
    ./etc/ssh/sshd_config.d ./etc/systemd/system ./etc/modprobe.d ./etc/nftables.conf ./etc/plymouth \
    ./usr/share/plymouth/themes/applereplay/BootLogo.png ./usr/lib/systemd/system-shutdown \
    './home/apple/.ssh/authorized_keys' './usr/local/bin/*' './usr/local/sbin/*' './usr/local/lib/totalreplay/*' \
    ./usr/bin/hda-verb ./usr/sbin/thd ./usr/libexec/bluetooth/bluetoothd ./usr/bin/bluetoothctl ./etc/bluetooth ./etc/triggerhappy ./etc/udev/rules.d './boot/vmlinuz-*' ./var/lib/dpkg/status \
    ./etc/network ./etc/sysctl.d ./etc/dhcpcd.conf ./usr/sbin/dhcpcd ./sbin/dhclient ./usr/sbin/dhclient ./usr/sbin/wpa_supplicant ./usr/sbin/iw ./usr/lib/firmware/b43 2>/dev/null
R=$T/root

# The image is only worth checking against the repo if it was built after
# the last change to anything that goes into it.
newer=$(cd "$PROJECT" && git ls-files build.sh hooks overlay patches tools/fps logo/BootLogo.png |
    newer_than out/rootfs.tar)
check "out/rootfs.tar is newer than every build input (else run ./build.sh)" \
    sh -c '[ -z "$1" ] || { echo "changed since the build: $1"; exit 1; }' sh "$(echo $newer)"
cd "$R" || exit 1

check "the hostname is applereplay" grep -qx applereplay etc/hostname

check "the image lists its overlay files (for tools/update-box), and the list is overlay/'s" sh -c "
    cd '$PROJECT/overlay' && find . -type f | LC_ALL=C sort | while read -r f; do
        echo \"\$(sha256sum < \"\$f\" | cut -d' ' -f1)  \${f#.}\"
    done | cmp - '$R/usr/local/lib/totalreplay/overlay.sha256'"

# /etc/applereplay-release says what the image is (build.sh and hooks/customize.sh).
rel() { sed -n "s/^$1=//p" etc/applereplay-release | tr -d '"'; }
# The repo's pin and patches, worded as the release file words them.
repo_ref=$(env -u LINAPPLE_REF "$PROJECT/env/linapple-src" describe | sed -n 's/^LINAPPLE_REF=//p')
repo_patches=$(env -u LINAPPLE_REF "$PROJECT/env/linapple-src" describe | sed -n 's/^LINAPPLE_PATCHES=//p' | tr -d '"')
check "/etc/applereplay-release names the commit, its tree and the build time ($(rel APPLEREPLAY_COMMIT), tree $(rel APPLEREPLAY_TREE), $(rel APPLEREPLAY_BUILT))" sh -c "
    [ -n '$(rel APPLEREPLAY_COMMIT)' ] && [ -n '$(rel APPLEREPLAY_TREE)' ] && echo '$(rel APPLEREPLAY_BUILT)' | grep -qE '^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9:]{8}Z\$'"
case $(rel APPLEREPLAY_COMMIT) in
    *-dirty) echo "  note  built from a tree with uncommitted changes; commit, then rebuild before writing a stick" ;;
esac
check "it names build.sh's linapple pin and patches/ as they are now" \
    sh -c "[ '$(rel LINAPPLE_REF)' = '$repo_ref' ] && [ '$(rel LINAPPLE_PATCHES)' = '$repo_patches' ]"
check "it names the image's kernel ($(rel KERNEL), Debian $(rel KERNEL_DEBIAN))" \
    sh -c "[ -n '$(rel KERNEL_DEBIAN)' ] && [ -e 'boot/vmlinuz-$(rel KERNEL)' ]"
check "it names the Total Replay disk the image ships, untouched (assets/total-replay.hdv)" sh -c "
    [ '$(rel TOTALREPLAY_SHA256)' = \"\$(sha256sum < '$PROJECT/assets/total-replay.hdv' | cut -d' ' -f1)\" ]"
check "it has the SHA-256 of the image's linapple-sdl2 and linapple-sdl1" sh -c "
    [ \"\$(sha256sum < usr/local/bin/linapple-sdl2 | cut -d' ' -f1)\" = '$(rel LINAPPLE_SDL2_SHA256)' ] &&
    [ \"\$(sha256sum < usr/local/bin/linapple-sdl1 | cut -d' ' -f1)\" = '$(rel LINAPPLE_SDL1_SHA256)' ]"
check "X uses fbdev with no shadow framebuffer, and no nouveau config" sh -c '
    grep -q "Option \"ShadowFB\" \"false\"" etc/X11/xorg.conf.d/20-fbdev.conf &&
    ! [ -e etc/X11/xorg.conf.d/20-nouveau.conf ]'
check "X never blanks the screen or powers it down (30-no-blanking.conf), and nothing calls xset" sh -c '
    for o in BlankTime StandbyTime SuspendTime OffTime; do
        grep -q "Option \"$o\" \"0\"" etc/X11/xorg.conf.d/30-no-blanking.conf || { echo "no $o 0"; exit 1; }
    done
    ! grep -n "^[^#]*\bxset\b" usr/local/lib/totalreplay/xsession usr/local/bin/totalreplay-kiosk'
check "linapple is windowed, at 1.75x unless the session finds a better fit for the screen" sh -c '
    [ -x usr/local/lib/totalreplay/screen-factor ] &&
    grep -q "^factor=.*/usr/local/lib/totalreplay/screen-factor" usr/local/lib/totalreplay/xsession &&
    grep -qx "Screen factor = 1.75" etc/totalreplay/linapple.conf &&
    grep -qx "Fullscreen = 0" etc/totalreplay/linapple.conf'
check "the joystick is a controller whenever one is plugged in, else the keypad" joystick_setup "$R"
check "the session reads the game disk into memory, in the background" sh -c "
    grep -qxF '(cat /var/games/apple2/total-replay.hdv > /dev/null &)' usr/local/lib/totalreplay/xsession"
check "Caps Lock is on at startup (the session turns X's on; the Apple follows it)" sh -c '
    grep -qx "Caps Lock Mode = 0" etc/totalreplay/linapple.conf &&
    grep -q "^xdotool key Caps_Lock" usr/local/lib/totalreplay/xsession &&
    grep -q "^Package: xdotool\$" var/lib/dpkg/status'
check "HDMI (card 0 device 3) is the default sound output" \
    grep -qx 'defaults.pcm.device 3' etc/asound.conf
check "the box's services are enabled" sh -c '
    for s in applereplay-fb-wc applereplay-hdmi-audio applereplay-splash-end applereplay-wifi ssh avahi-daemon systemd-timesyncd nftables triggerhappy; do
        ls etc/systemd/system/*.wants/$s.service >/dev/null 2>&1 || { echo "$s not enabled"; exit 1; }
    done'
# Wi-Fi: the tools, b43's firmware for the AirPort card (unless the build
# couldn't download it, which the release file then says), and wlan0 brought
# up only by applereplay-wifi, from the config it writes in /run.
check "Wi-Fi: wpa_supplicant and iw, b43 firmware ($(rel WIFI_FIRMWARE)), wlan0 left to applereplay-wifi" sh -c '
    [ -x usr/sbin/wpa_supplicant ] && [ -x usr/sbin/iw ] || { echo "wpa_supplicant or iw missing"; exit 1; }
    case "$(sed -n "s/^WIFI_FIRMWARE=//p" etc/applereplay-release)" in
    b43) for f in ucode11.fw n0initvals11.fw n0bsinitvals11.fw; do
             [ -f usr/lib/firmware/b43/$f ] || { echo "release says b43, but /lib/firmware/b43/$f is missing"; exit 1; }
         done ;;
    none) echo "(built without Wi-Fi firmware)" ;;
    *) echo "no WIFI_FIRMWARE line in /etc/applereplay-release"; exit 1 ;;
    esac
    ! grep -qE "^(auto|allow-hotplug).*wlan0" etc/network/interfaces etc/network/interfaces.d/* ||
        { echo "wlan0 is brought up by ifupdown itself"; exit 1; }
    conf=$(sed -n "s/^[[:space:]]*wpa-conf //p" etc/network/interfaces.d/wlan0)
    [ "$conf" = /run/applereplay-wifi/wpa_supplicant.conf ] || { echo "wpa-conf is $conf"; exit 1; }
    ! ls etc/systemd/system/*.wants/wpa_supplicant.service >/dev/null 2>&1 ||
        { echo "Debian'"'"'s wpa_supplicant.service is enabled"; exit 1; }
    ! grep -qx "Package: wireless-regdb" var/lib/dpkg/status ||
        { echo "wireless-regdb is installed: it delays the boot by about 20 s (docs/NOTES.md, Wi-Fi)"; exit 1; }'
check "the DHCP client is dhcpcd (dhcpcd-base), not ISC's retired dhclient" sh -c '
    [ -x usr/sbin/dhcpcd ] && [ ! -e sbin/dhclient ] && [ ! -e usr/sbin/dhclient ] &&
        ! grep -qx "Package: isc-dhcp-client" var/lib/dpkg/status'
check "dhcpcd: IPv4 only, no 169.254 address, never holds up the boot or gives up, keeps the hostname" sh -c '
    for l in ipv4only noipv4ll background "timeout 0" "nohook hostname"; do
        grep -qx "$l" etc/dhcpcd.conf || { echo "no \"$l\" in /etc/dhcpcd.conf"; exit 1; }
    done'
check "Ethernet's routes come before Wi-Fi's (metric 100 against 600)" sh -c '
    grep -qx "    metric 100" etc/network/interfaces.d/eth0 && grep -qx "    metric 600" etc/network/interfaces.d/wlan0'
check "Wi-Fi starts alongside Ethernet, not after networking.service (which waits for Ethernet's DHCP)" sh -c '
    ! grep -E "^(After|Requires|Wants)=.*networking" etc/systemd/system/applereplay-wifi.service'
check "a pulled Ethernet cable's routes are skipped, so Wi-Fi takes over (ignore_routes_with_linkdown)" sh -c '
    for i in all default; do
        grep -qx "net.ipv4.conf.$i.ignore_routes_with_linkdown = 1" etc/sysctl.d/60-applereplay-network.conf ||
            { echo "net.ipv4.conf.$i not set"; exit 1; }
    done'
check "IPv6 is off (all interfaces, later ones too) and sshd listens on IPv4 only" sh -c '
    for i in all default; do
        grep -qx "net.ipv6.conf.$i.disable_ipv6 = 1" etc/sysctl.d/60-applereplay-network.conf ||
            { echo "net.ipv6.conf.$i.disable_ipv6 not set"; exit 1; }
    done
    grep -qx "AddressFamily inet" etc/ssh/sshd_config.d/totalreplay.conf || { echo "sshd not IPv4 only"; exit 1; }'
check "ptrace only of a process's own children, kernel addresses hidden from non-root" sh -c '
    for l in "kernel.yama.ptrace_scope = 1" "kernel.kptr_restrict = 1"; do
        grep -qx "$l" etc/sysctl.d/60-applereplay-hardening.conf || { echo "missing: $l"; exit 1; }
    done'
check "sshd forwards nothing, lets in only apple, with 3 tries and 30 s to log in" sh -c '
    for l in "DisableForwarding yes" "AllowUsers apple" "MaxAuthTries 3" "LoginGraceTime 30"; do
        grep -qx "$l" etc/ssh/sshd_config.d/totalreplay.conf || { echo "missing: $l"; exit 1; }
    done'
# The Apple Remote: triggerhappy runs as apple, watches only the IR receiver
# (not every input device, and no udev rule hands it new ones), and maps the
# white remote's six buttons.
check "the Apple Remote's buttons become keys for linapple (triggerhappy, receiver only, as apple)" sh -c '
    [ -x usr/sbin/thd ] &&
    grep -q -- "--user apple /dev/input/by-id/usb-Apple_Inc._IR_Receiver-event-ir\$" etc/systemd/system/triggerhappy.service.d/applereplay.conf &&
    ! grep -qv "^#" etc/udev/rules.d/60-triggerhappy.rules &&
    t=etc/triggerhappy/triggers.d/applereplay-remote.conf &&
    for k in "KEY_BACK 1:key Left" "KEY_FORWARD 1:key Right" "KEY_VOLUMEUP 1:key Up" "KEY_VOLUMEDOWN 1:key Down" \
             "KEY_PLAYPAUSE 1:key Return" "KEY_MENU 1:keydown ctrl sleep 0.1 key F2 sleep 0.2 keyup ctrl"; do
        ev=${k%%:*}; act=${k#*:}
        grep -E "^${ev%% *} +${ev#* } DISPLAY=:0 xdotool $act\$" "$t" >/dev/null || { echo "no trigger: $k"; exit 1; }
    done'
# A controller's spare buttons: a triggerhappy of its own, with its own list (a
# wireless Xbox pad's View and the remote's Left are the same code), as apple.
check "a controller's spare buttons work Total Replay's menu, apart from the remote's" sh -c '
    u=etc/systemd/system/applereplay-pad-keys@.service t=etc/triggerhappy/pad-keys.conf
    grep -qx "User=apple" $u && grep -qx "ExecStart=/usr/sbin/thd --triggers /$t /dev/input/%I" $u && grep -qx "BindsTo=dev-input-%i.device" $u &&
    grep -q "ID_INPUT_JOYSTICK.*applereplay-pad-keys@%k.service" etc/udev/rules.d/99-applereplay-pad-keys.rules &&
    grep -q "^ExecStopPost=.*keyup Left keyup Right keyup Return keyup F2 keyup ctrl$" "$u" &&
    [ -x usr/local/lib/totalreplay/pad-select ] && [ ! -e etc/triggerhappy/triggers.d/pad-keys.conf ] &&
    # Every key pressed and held is let go, and nothing games use is taken.
    [ "$(sed -n "s/ 1 xdotool keydown//p" $t | tr -s " ")" = "$(sed -n "s/ 0 xdotool keyup//p" $t | tr -s " ")" ] &&
    ! grep -vE "^(#|(BTN_(TL|TR|START|SELECT)|KEY_BACK) )" $t'
# Wireless controllers: bluetoothd runs only its input parts and starts when an
# adapter appears, which also looks for a controller; no host may pair by itself.
check "Bluetooth is there for game controllers only (bluez, input plugins, a search when an adapter is plugged in)" sh -c '
    [ -x usr/libexec/bluetooth/bluetoothd ] && [ -x usr/bin/bluetoothctl ] &&
    [ -L etc/systemd/system/bluetooth.target.wants/bluetooth.service ] &&
    grep -qx "ExecStart=/usr/libexec/bluetooth/bluetoothd --plugin=input,hog,policy" etc/systemd/system/bluetooth.service.d/applereplay.conf &&
    grep -q "^ACTION==\"add\", SUBSYSTEM==\"bluetooth\".*applereplay-pad-pair@plugged.service" etc/udev/rules.d/99-applereplay-bluetooth.rules &&
    grep -q "leds.*capslock.*trigger}=\"none\"" etc/udev/rules.d/90-applereplay-caps-light.rules &&
    grep -qx "options btusb enable_autosuspend=0" etc/modprobe.d/applereplay-bluetooth.conf &&
    [ -x usr/local/sbin/applereplay-pad-pair ] && [ -x usr/local/lib/totalreplay/remote-hold ] &&
    ! grep -qE "^(ClassicBondedOnly|LEAutoSecurity) *= *false" etc/bluetooth/input.conf &&
    ! grep -qE "^(JustWorksRepairing *= *(always|confirm)|AlwaysPairable *= *true)" etc/bluetooth/main.conf'
# plymouthd aborts on DeviceTimeout=0 (an assertion in its timer code), and
# then there is no splash and the boot messages show.
check "the boot splash is the applereplay theme, with a device timeout above 0" sh -c '
    grep -qx "Theme=applereplay" etc/plymouth/plymouthd.conf &&
    awk -F= "/^DeviceTimeout=/ { t = \$2 } END { exit !(t > 0) }" etc/plymouth/plymouthd.conf &&
    [ -f usr/share/plymouth/themes/applereplay/BootLogo.png ]'
# The box can't switch itself off; the hook says on the splash when it can be
# unplugged, which needs plymouthd spared by systemd's last step (named @plymouthd).
check "a poweroff ends with \"safe to turn off\" on the splash" sh -c '
    [ -x usr/lib/systemd/system-shutdown/applereplay-safe-to-turn-off ] &&
    for u in poweroff halt; do
        grep -q "^ExecStart=@/usr/sbin/plymouthd @plymouthd " etc/systemd/system/plymouth-$u.service.d/applereplay.conf || exit 1
    done'
check "apt's background timers are masked" sh -c '
    [ "$(readlink etc/systemd/system/apt-daily.timer)" = /dev/null ] &&
    [ "$(readlink etc/systemd/system/apt-daily-upgrade.timer)" = /dev/null ]'
# A rename (applereplay-2.local) came with an IPv6 address change at boot.
check "avahi leaves IPv6 alone (no socket, no IPv6 addresses announced) and does local mDNS only (no wide-area)" sh -c '
    grep -qx "use-ipv6=no" etc/avahi/avahi-daemon.conf &&
    grep -qx "publish-aaaa-on-ipv4=no" etc/avahi/avahi-daemon.conf &&
    grep -qx "enable-wide-area=no" etc/avahi/avahi-daemon.conf'
check "avahi starts again after a crash" sh -c '
    f=etc/systemd/system/avahi-daemon.service.d/applereplay.conf &&
    grep -qx "Restart=on-failure" $f && grep -qx "RestartSec=5" $f'
check "SSH takes keys only, never root" sh -c '
    grep -qx "PasswordAuthentication no" etc/ssh/sshd_config.d/*.conf &&
    grep -qx "PermitRootLogin no" etc/ssh/sshd_config.d/*.conf'
check "the firewall drops what it doesn't name, and names SSH and mDNS" sh -c '
    grep -q "hook input priority filter; policy drop;" etc/nftables.conf &&
    grep -qx " *ip saddr @local_ipv4 tcp dport 22 accept" etc/nftables.conf &&
    grep -qx " *ip saddr @local_ipv4 udp dport 5353 accept" etc/nftables.conf &&
    grep -qx " *elements = { 10.0.0.0/8, 172.16.0.0/12, 192.168.0.0/16, 169.254.0.0/16 }" etc/nftables.conf &&
    ! grep -qE "^ *(tcp|udp) dport (22|5353) accept" etc/nftables.conf'
# The overlay as the image has it: no group or other write, whatever the
# checkout's umask gave the files here.
(cd "$PROJECT/overlay" && find . -type f) > "$T/overlay-files"
check "no overlay file in the image is writable by group or others" sh -c '
    tar -tv -f "$1" -T "$2" > "$3" &&
    [ "$(wc -l < "$3")" -eq "$(wc -l < "$2")" ] &&
    ! cut -c1-10 "$3" | grep -qE "^.....w|^........w"' sh "$PROJECT/out/rootfs.tar" "$T/overlay-files" "$T/overlay-modes"
check "the firewall answers ping at most 10 a second (before conntrack, which would pass a flood), and drops the rest" sh -c '
    grep -qx " *icmp type echo-request limit rate 10/second burst 20 packets accept" etc/nftables.conf &&
    grep -qx " *icmp type echo-request drop" etc/nftables.conf &&
    [ "$(grep -n "echo-request drop" etc/nftables.conf | cut -d: -f1)" -lt \
      "$(grep -n "ct state established,related accept" etc/nftables.conf | cut -d: -f1)" ] &&
    [ "$(grep -n "echo-request drop" etc/nftables.conf | cut -d: -f1)" -lt \
      "$(grep -n "meta l4proto { icmp, icmpv6 } accept" etc/nftables.conf | cut -d: -f1)" ] &&
    [ "$(grep -n "echo-request limit" etc/nftables.conf | cut -d: -f1)" -lt \
      "$(grep -n "ct state established,related accept" etc/nftables.conf | cut -d: -f1)" ]'
# The same files, checked by the image's own nft and systemd: the devroot is
# the image's system plus its build tools, if it was made from this build's
# rootfs-dev.tar. bwrap (env/devroot
# run) drops every capability, so nft runs under unshare instead, which keeps
# them inside its own user and network namespaces.
D=$PROJECT/out/devroot
# shellcheck disable=SC3013
if [ -x "$D/usr/sbin/nft" ] && ! [ "$PROJECT/out/rootfs-dev.tar" -nt "$D/.devroot-from" ]; then
    # Ubuntu (24.04 on) can forbid unprivileged user namespaces to programs
    # without an AppArmor profile, unshare among them; nft can't check rules
    # without one, so the check is skipped there.
    if unshare -rn true 2>/dev/null; then
        check "the image's nft accepts its firewall rules (nft -c)" \
            unshare -rn --root="$D" /usr/sbin/nft -c -f /etc/nftables.conf
        # tests/box.sh reads the input chain from nft's listing, where the
        # ICMP set's braces come before the SSH and mDNS rules.
        check "tests/box.sh's firewall check reads this image's own nft listing right (SSH and mDNS from local addresses only)" \
            fw_listing_check "$D" /usr/sbin/nft
    else
        echo "  skip  nft -c (this system doesn't let unshare make a user namespace: on Ubuntu, AppArmor's kernel.apparmor_restrict_unprivileged_userns)"
    fi
    # Any output counts: verify only warns about unknown keys.
    check "the image's systemd finds nothing wrong in our units and drop-ins (systemd-analyze verify)" sh -c '
        out=$("$1/env/devroot" run sh -c "systemd-analyze verify --man=no \
            /etc/systemd/system/applereplay-*.service getty@tty1.service \
            plymouth-halt.service plymouth-poweroff.service 2>&1") && [ -z "$out" ] ||
            { echo "$out"; exit 1; }' sh "$PROJECT"
else
    echo "  skip  nft -c and systemd-analyze verify (no devroot made from this rootfs-dev.tar; run env/devroot init)"
fi
check "the root services are confined to the one capability each needs (the splash's to none)" sh -c '
    grep -qx "CapabilityBoundingSet=CAP_SYS_ADMIN" etc/systemd/system/applereplay-fb-wc.service &&
    grep -qx "CapabilityBoundingSet=CAP_SYS_RAWIO" etc/systemd/system/applereplay-hdmi-audio.service &&
    grep -qx "CapabilityBoundingSet=" etc/systemd/system/applereplay-splash-end.service &&
    for u in applereplay-fb-wc applereplay-hdmi-audio applereplay-splash-end; do
        grep -qx "ProtectSystem=strict" etc/systemd/system/$u.service &&
        grep -qx "NoNewPrivileges=yes" etc/systemd/system/$u.service || exit 1
    done'
# hooks/remove-build-tools.sh: the image has no compiler, keeps nm and
# readelf (tools/fps) and the kernel headers (the vulnerability check), and
# rootfs-dev.tar, from which env/devroot builds, is the same build's system.
check "no compiler or build tool in the image; binutils and linux-libc-dev kept" sh -c '
    for p in build-essential gcc gcc-12 g++ g++-12 cpp make cmake pkg-config libc6-dev libsdl2-dev zlib1g-dev; do
        awk -v p="$p" "/^Package: /{n=\$2} /^Status: install ok installed/{if(n==p)f=1} END{exit !f}" "$1" && { echo "$p is installed"; exit 1; }
    done
    for p in binutils linux-libc-dev; do
        awk -v p="$p" "/^Package: /{n=\$2} /^Status: install ok installed/{if(n==p)f=1} END{exit !f}" "$1" || { echo "$p is missing"; exit 1; }
    done; exit 0' sh "$R/var/lib/dpkg/status"
# The purge's --autoremove also takes out whatever depends on what it purges:
# x11-xserver-utils (xset) went with cpp once, unnoticed until the TV showed it.
# So every package build.sh asks for must still be installed, except the ones
# hooks/remove-build-tools.sh purges on purpose.
check "every package build.sh installs is still in the image, except the build tools purged" sh -c '
    want=$(sed -n "/^PACKAGES=\"/,/^\"/p" "$1/build.sh" | sed "1d;\$d")
    purged=$(sed -n "/apt-get purge/,/apt-get clean/p" "$1/hooks/remove-build-tools.sh" |
        tr " \\\\" "\n\n" | grep -E "^[a-z0-9][a-z0-9.+-]+\$" | grep -vxE "apt-get|purge|clean")
    [ -n "$want" ] && [ -n "$purged" ] || { echo "could not read the two package lists"; exit 1; }
    for p in $want; do
        echo "$purged" | grep -qx "$p" && continue
        awk -v p="$p" "/^Package: /{n=\$2} /^Status: install ok installed/{if(n==p)f=1} END{exit !f}" "$2" ||
            { echo "$p is missing"; exit 1; }
    done' sh "$PROJECT" "$R/var/lib/dpkg/status"
check "out/rootfs-dev.tar is this build's system with the build tools (same linapple, has g++)" sh -c '
    [ -f "$1/out/rootfs-dev.tar" ] || { echo "no out/rootfs-dev.tar: run ./build.sh"; exit 1; }
    tar -tf "$1/out/rootfs-dev.tar" ./usr/bin/g++-12 > /dev/null 2>&1 || { echo "no g++ in it"; exit 1; }
    tar -xOf "$1/out/rootfs-dev.tar" ./usr/local/bin/linapple-sdl2 | cmp -s - "$2/usr/local/bin/linapple-sdl2" ||
        { echo "its linapple-sdl2 differs from the image'"'"'s"; exit 1; }' sh "$PROJECT" "$R"
check "linapple is built without its FTP client (no libcurl)" sh -c '
    for b in usr/local/bin/linapple-sdl2 usr/local/bin/linapple-sdl1; do
        if grep -q "libcurl\.so" "$b"; then echo "$b links libcurl"; exit 1; fi
    done'
check "apple's authorized key is out/ssh's public key" \
    cmp home/apple/.ssh/authorized_keys "$PROJECT/out/ssh/totalreplay_ed25519.pub"
check "linapple (sdl2 and sdl1), fps, the kiosk and the services' scripts are installed" sh -c '
    for f in usr/local/bin/linapple-sdl2 usr/local/bin/linapple-sdl1 usr/local/bin/fps \
             usr/local/bin/totalreplay-kiosk usr/local/sbin/applereplay-fb-wc \
             usr/local/sbin/applereplay-hdmi-audio usr/local/sbin/applereplay-wifi usr/bin/hda-verb; do
        [ -x "$f" ] || { echo "missing $f"; exit 1; }
    done'
# The kernel package's version, against the list of kernels known to break.
kernel=$(awk '/^Package: linux-image-[0-9]/ { p = 1 } p && /^Version:/ { print $2; exit }' var/lib/dpkg/status)
check "the image's kernel (${kernel:-none found}) isn't one known to be bad (tests/known-bad-kernels)" sh -c "
    [ -n '$kernel' ] &&
    ! grep -v '^#' '$PROJECT/tests/known-bad-kernels' | awk '{ print \$1 }' | grep -qx '$kernel'"
check "out/boot/vmlinuz is the image's kernel" sh -c "
    for k in boot/vmlinuz-*; do cmp -s \"\$k\" '$PROJECT/out/boot/vmlinuz' && exit 0; done; exit 1"
# The firmware reads mach_kernel, initramfs included, at about 0.45 MB/s, so
# the initramfs carries only the drivers for the root partition on the stick
# (overlay/etc/initramfs-tools/modules). It was 24 MB with Debian's default.
if command -v zstd >/dev/null && command -v cpio >/dev/null; then
    check "the initramfs is small (under 10 MB), has the drivers for a root on a USB stick, and none of what zz-applereplay-trim removes" sh -c "
        [ \$(stat -c %s '$PROJECT/out/boot/initrd') -lt 10000000 ] &&
        zstd -dc '$PROJECT/out/boot/initrd' | cpio -it --quiet > '$SCRATCH/initrd.txt' &&
        for m in ehci-pci usb-storage sd_mod ext4 crc32c_generic usbhid; do
            grep -q \"/\$m\\.ko\" '$SCRATCH/initrd.txt' || { echo \"missing: \$m\"; exit 1; }
        done &&
        ! grep -E '/(dm-mod|psmouse)\\.ko\$|/(dmsetup|libdevmapper\\.so.*|libdrm\\.so.*|drm\\.so)\$' '$SCRATCH/initrd.txt'"
else
    echo "  skip  the initramfs is small and has the drivers for a root on a USB stick (needs zstd and cpio)"
fi

P=$PROJECT/out/com.apple.Boot.plist
root_uuid=$(sed -n 's/^ROOT_PARTUUID=//p' "$PROJECT/mkimage.sh")
if [ -f "$P" ]; then
    check "the kernel flags blacklist nouveau and name the root partition" sh -c "
        grep -q 'modprobe.blacklist=nouveau' '$P' && grep -q 'root=PARTUUID=$root_uuid' '$P'"
else
    echo "  skip  boot plist (no out/com.apple.Boot.plist; run ./mkimage.sh)"
fi

I=$PROJECT/out/totalreplay.img
if [ -f "$I" ] && [ -x "$PROJECT/env/root/bin/sh" ]; then
    check "partition 1 is an Apple TV recovery partition" sh -c "
        '$PROJECT/env/run' sgdisk -i 1 /work/out/totalreplay.img |
            grep -qi 'Partition GUID code: 5265636F-7665-11AA-AA11-00306543ECAC'"
    check "partition 2 has the PARTUUID the kernel flags expect" sh -c "
        '$PROJECT/env/run' sgdisk -i 2 /work/out/totalreplay.img | grep -qi 'unique GUID: $root_uuid'"
    check "the boot partition holds boot.efi, mach_kernel, the plist and Dummy.kext" sh -c "
        '$PROJECT/env/run' mdir -b -i /work/out/totalreplay.img@@1M ::/ > '$T/boot.txt' &&
        for f in boot.efi mach_kernel com.apple.Boot.plist BootLogo.png System; do
            grep -q \"/\$f\" '$T/boot.txt' || { echo \"missing \$f\"; exit 1; }
        done &&
        '$PROJECT/env/run' mdir -b -i /work/out/totalreplay.img@@1M ::/System/Library/Extensions |
            grep -q Dummy.kext"
    check "the boot partition's mach_kernel and plist are the built ones" sh -c "
        '$PROJECT/env/run' mtype -i /work/out/totalreplay.img@@1M ::/com.apple.Boot.plist |
            cmp -s - '$P' &&
        '$PROJECT/env/run' sh -c 'mcopy -n -i /work/out/totalreplay.img@@1M ::/mach_kernel /tmp/mk && cat /tmp/mk' |
            cmp -s - '$PROJECT/out/mach_kernel'"
    check "the boot partition's logo is logo/BootLogo.png, and the plist names it" sh -c "
        '$PROJECT/env/run' sh -c 'mcopy -n -i /work/out/totalreplay.img@@1M ::/BootLogo.png /tmp/l && cat /tmp/l' |
            cmp -s - '$PROJECT/logo/BootLogo.png' &&
        grep -A1 '<key>Boot Logo</key>' '$P' | grep -q '<string>BootLogo.png</string>'"
    check "the bmap matches the image" sh -c "
        grep -q \"<ImageSize> \$(stat -c %s '$I') </ImageSize>\" '$PROJECT/out/totalreplay.bmap'"
    # bmaptool writes only the bmap's ranges; the first MiB (partition table
    # plus the gap before partition 1) must be one of them, or a reused stick
    # keeps its old signatures there.
    check "the bmap covers the whole first MiB, so writing clears a reused stick's leftovers" sh -c "
        grep -q '<BlockSize> 4096 </BlockSize>' '$PROJECT/out/totalreplay.bmap' &&
        sed -n 's/.*<Range[^>]*> *\\([0-9]*\\)-\\([0-9]*\\) *<.*/\\1 \\2/p' '$PROJECT/out/totalreplay.bmap' |
            awk '\$1 == 0 && \$2 >= 255 { ok = 1 } END { exit !ok }'"
    check "and that gap is all zeros" sh -c "
        [ \"\$(dd if='$I' bs=512 skip=34 count=2014 status=none | tr -d '\\000' | wc -c)\" = 0 ]"
else
    echo "  skip  image checks (no out/totalreplay.img or no toolchain)"
fi

cd "$PROJECT" || exit 1
rm -rf "$T"
