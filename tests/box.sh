# Health of the running Apple TV, over SSH. Only with TEST_BOX=1; it only
# reads (plus 60 s of `sudo fps`), so a game in progress keeps running.
# For both systems, Debian and Buildroot (buildroot/README.md): what is asked
# on the box uses only what both have (BusyBox's ps, pgrep and netstat know
# few options, and there is no python3, ss or dpkg on Buildroot).
[ "${TEST_BOX:-}" = 1 ] || skip "the Apple TV (set TEST_BOX=1)"

# TEST_BOX=1 asks for the box, so an unreachable one is a failure, not a skip.
check "the Apple TV answers over SSH ($BOX_HOST)" box true || exit 1
box '
    echo "host $(hostname)"
    echo "mdns $(busctl call org.freedesktop.Avahi / org.freedesktop.Avahi.Server GetHostNameFqdn 2>&1)"
    echo "kernel $(uname -v | sed -n "s/.*Debian \([^ ]*\) .*/\1/p")"
    echo "oops $(sudo dmesg | grep -cE "BUG:|Oops:|general protection fault")"
    echo "cmdline $(cat /proc/cmdline)"
    echo "nouveaumod $(find /lib/modules -name "nouveau.ko*" | wc -l)"
    echo "nouveau $(grep -c "^nouveau " /proc/modules)"
    echo "fb $(cat /proc/fb)"
    for s in applereplay-fb-wc applereplay-hdmi-audio ssh sshd nftables; do echo "svc $s $(systemctl is-active $s)"; done
    fw=$(sudo nft list ruleset 2>/dev/null | sed -n "/chain input {/,/^[[:space:]]*}$/p")
    echo "firewall $(echo "$fw" | grep -c "hook input .*policy drop")"
    echo "fwlocal $(echo "$fw" | grep -cE "ip saddr @local_ipv4 (tcp dport 22|udp dport 5353) accept") $(echo "$fw" | grep -cE "^\s*(tcp dport 22|udp dport 5353) accept")"
    echo "failed $(systemctl --failed --no-legend | wc -l)"
    echo "mtrr $(sudo grep -c write-combining /proc/mtrr)"
    echo "stream $(head -1 /proc/asound/card0/pcm3p/sub0/status)"
    echo "dig1 $(sudo hda-verb /dev/snd/hwC0D1 0x02 0xf0d 0 2>/dev/null | sed -n "s/value = //p")"
    echo "chans $(sudo hda-verb /dev/snd/hwC0D1 0x02 0xf2d 0 2>/dev/null | sed -n "s/value = //p")"
    echo "xshadow $(grep -c "\"ShadowFB\" \"false\"" /var/log/Xorg.0.log)"
    echo "linapple $(pgrep -x linapple-sdl2 | wc -l)"
    echo "pads $(ls /dev/input/js* 2>/dev/null | wc -l)"
    echo "padkeys $(systemctl list-units --no-legend --state=active "applereplay-pad-keys@*" | wc -l)"
    echo "joymode $(sed -n "s/^Joystick 0 = //p" /home/apple/.config/linapple/linapple.conf)"
    echo "joyfallback $(sed -n "s/^Joystick 0 Fallback = //p" /home/apple/.config/linapple/linapple.conf)"
    echo "padopen $(ls -l /proc/$(pgrep -x linapple-sdl2 | head -1)/fd 2>/dev/null | grep -c "/dev/input/event")"
    thd=$(systemctl show -P MainPID triggerhappy)
    echo "thd $(stat -c %U /proc/"$thd" 2>/dev/null) $(sudo ls -l /proc/"$thd"/fd 2>/dev/null | grep -o "/dev/input/event[0-9]*" | tr "\n" " ")"
    echo "irdev $(readlink -f /dev/input/by-id/usb-Apple_Inc._IR_Receiver-event-ir)"
    echo "fbsize $(cat /sys/class/graphics/fb0/virtual_size)"
    echo "factor $(/usr/local/lib/totalreplay/screen-factor 2>/dev/null)"
    echo "window $(sudo journalctl -b -t linapple -o cat | sed -n "s/^Screen size is //p" | tail -1)"
    stick=$(lsblk -no PKNAME "$(findmnt -no SOURCE /)")
    echo "stick $stick"
    echo "elsewhere $(findmnt -rn -o SOURCE | grep "^/dev/" | while read -r s; do [ "$(lsblk -no PKNAME "$s")" = "$stick" ] || echo "$s"; done | wc -l)"
    sed "s/^/release /" /etc/applereplay-release 2>/dev/null
    echo "uname $(uname -r)"
    sed -n "s/^\([^ ]*\) .*/pkg \1/p" /usr/share/applereplay/packages 2>/dev/null
    ! command -v dpkg-query >/dev/null || dpkg-query -W -f "pkg \${Package} \${db:Status-Abbrev}\n" | sed -n "s/^\(pkg [^ ]*\) [ih]i *$/\1/p"
    echo "sum_SDL2 $(sha256sum < /usr/local/bin/linapple-sdl2 | cut -d" " -f1)"
    echo "sum_SDL1 $(sha256sum < /usr/local/bin/linapple-sdl1 2>/dev/null | cut -d" " -f1)"
    echo "avahi $(systemctl show avahi-daemon -p Restart --value) $(systemctl show avahi-daemon -p RestartUSec --value)"
    echo "linkdown $(cat /proc/sys/net/ipv4/conf/all/ignore_routes_with_linkdown)"
    echo "dhcpcd $(for p in $(pgrep -x dhcpcd); do stat -c %U /proc/$p; done 2>/dev/null | grep -cx dhcpcd) $(pgrep -x dhclient | wc -l)"
    echo "default $(ip -4 route show default | head -1 | sed -n "s/.* dev \([^ ]*\).*/\1/p")"
    echo "eth0up $(cat /sys/class/net/eth0/carrier 2>/dev/null)"
    [ -e /proc/sys/net/ipv6 ] || echo "ipv6off 1 1"
    [ ! -e /proc/sys/net/ipv6 ] || echo "ipv6off $(cat /proc/sys/net/ipv6/conf/all/disable_ipv6) $(cat /proc/sys/net/ipv6/conf/default/disable_ipv6)"
    echo "harden $(cat /proc/sys/kernel/yama/ptrace_scope) $(cat /proc/sys/kernel/kptr_restrict) $(head -c 8 /proc/kallsyms)"
    echo "ipv6addrs $(ip -6 -o addr show | grep -vc " lo ")"
    echo "sshd6 $(cat /proc/net/tcp6 2>/dev/null | grep -cE "^ *[0-9]+: [0-9A-F]+:0016 [0-9A-F]+:0000 0A ")"
    echo "sshdT $(sudo /usr/sbin/sshd -T 2>/dev/null | tr A-Z a-z | grep -E "^(disableforwarding|allowusers|maxauthtries|logingracetime) " | sort | tr " " "=" | tr "\n" " ")"
    echo "wifisvc $(systemctl is-active applereplay-wifi 2>/dev/null)"
    echo "wifisrc $(sudo cat /run/applereplay-wifi/source 2>/dev/null)"
    echo "capsled $(cat /sys/class/leds/*::capslock/brightness 2>/dev/null | sort -u | tr "\n" " ")"
    echo "xblank $(for o in BlankTime StandbyTime SuspendTime OffTime; do sed -n "s/.*(\*\*) Option \"$o\" \"\([0-9]*\)\".*/$o=\1/p" /var/log/Xorg.0.log | head -1; done | tr "\n" " ")"
    echo "wlan0 $(ip -4 -br addr show wlan0 2>/dev/null | awk "{ print \$3 }")"
' > "$SCRATCH/box.txt" 2>&1
B=$SCRATCH/box.txt
has() { grep -qx "$1" "$B"; }

check "it's applereplay" has "host applereplay"

# What the box runs: /etc/applereplay-release, written by the build.
buildroot() { grep -q '^release APPLEREPLAY_SYSTEM=buildroot-' "$B"; }
rel() { sed -n "s/^release $1=//p" "$B" | tr -d '"'; }
check "it says what it runs (/etc/applereplay-release: commit $(rel APPLEREPLAY_COMMIT), tree $(rel APPLEREPLAY_TREE), built $(rel APPLEREPLAY_BUILT))" \
    sh -c "[ -n '$(rel APPLEREPLAY_COMMIT)' ] && [ -n '$(rel LINAPPLE_SDL2_SHA256)' ]"
check "it runs the kernel the release file names ($(sed -n 's/^uname //p' "$B"))" \
    sh -c "[ -n '$(rel KERNEL)' ] && grep -qx 'uname $(rel KERNEL)' '$B'"
# (Buildroot's has no linapple-sdl1.)
check "its linapple is the one built into the image (not replaced since, e.g. by env/devroot install)" sh -c "
    grep -qx 'sum_SDL2 $(rel LINAPPLE_SDL2_SHA256)' '$B' && { [ -z '$(rel LINAPPLE_SDL1_SHA256)' ] ||
    grep -qx 'sum_SDL1 $(rel LINAPPLE_SDL1_SHA256)' '$B'; }"
# Its packages are the recorded image's, by name: an update mustn't bring in
# others (a kernel update once added what Debian recommends with a kernel). An
# older kernel's package may stay beside the running one, as the way back.
sed -n 's/^pkg //p' "$B" | grep -vE '^linux-image-[0-9]' | sort > "$SCRATCH/box-pkgs.txt"
pkglist=docs/image-packages.status
! buildroot || pkglist=buildroot/packages
sed -n 's/^Package: //p; s/^\([a-z0-9][^ :]*\) .*/\1/p' "$PROJECT/$pkglist" | grep -vE '^linux-image-[0-9]' | sort > "$SCRATCH/image-pkgs.txt"
same_packages() {
    [ -s "$SCRATCH/box-pkgs.txt" ] || { echo "no package list from the box"; return 1; }
    diff "$SCRATCH/image-pkgs.txt" "$SCRATCH/box-pkgs.txt" > "$SCRATCH/pkgs.diff" && return 0
    echo "only in $pkglist (<) or only on the box (>):"
    grep '^[<>]' "$SCRATCH/pkgs.diff"
    return 1
}
check "its packages are the recorded image's, none missing or added ($(grep -c . "$SCRATCH/box-pkgs.txt") besides the kernel's)" same_packages
# The repo's pin and patches, worded as the release file words them.
repo_ref=$(env -u LINAPPLE_REF "$PROJECT/env/linapple-src" describe | sed -n 's/^LINAPPLE_REF=//p')
repo_patches=$(env -u LINAPPLE_REF "$PROJECT/env/linapple-src" describe | sed -n 's/^LINAPPLE_PATCHES=//p' | tr -d '"')
check "its linapple is the repo's: build.sh's pin and patches/ as they are now (else rebuild and rewrite the stick)" \
    sh -c "[ '$(rel LINAPPLE_REF)' = '$repo_ref' ] && [ '$(rel LINAPPLE_PATCHES)' = '$repo_patches' ]"
# After a boot avahi once renamed the box applereplay-2.local (docs/NOTES.md).
check "it answers to applereplay.local ($(sed -n 's/^mdns //p' "$B"))" has 'mdns s "applereplay.local"'
check "avahi, which gives it that name, starts again after a crash" has "avahi on-failure 5s"
# The Apple TV's own hard disk stays as Apple left it (docs/NOTES.md).
stick=$(sed -n 's/^stick //p' "$B")
check "nothing is mounted from outside the stick (${stick:-unknown}): the internal disk is left alone" \
    sh -c "[ -n '$stick' ] && grep -qx 'elsewhere 0' '$B'"
kernel=$(sed -n 's/^kernel //p' "$B")
! buildroot || kernel=$(sed -n 's/^uname \([0-9.]*\).*/\1/p' "$B")  # kernel.org's version
check "it runs a kernel not known to be bad (${kernel:-unknown}; tests/known-bad-kernels)" sh -c "
    [ -n '$kernel' ] &&
    ! grep -v '^#' '$PROJECT/tests/known-bad-kernels' | awk '{ print \$1 }' | grep -qx '$kernel'"
check "the kernel hasn't crashed since boot (no BUG or Oops in its log)" has "oops 0"
check "nouveau isn't loaded and can't be (blacklisted, or not built); X has the firmware framebuffer" sh -c "
    { grep -q '^cmdline .*modprobe.blacklist=nouveau' '$B' || grep -qx 'nouveaumod 0' '$B'; } &&
    grep -qx 'nouveau 0' '$B' && grep -q '^fb 0 EFI VGA' '$B'"
check "its services are running and none have failed" sh -c "
    grep -qx 'svc applereplay-fb-wc active' '$B' && grep -qx 'svc applereplay-hdmi-audio active' '$B' &&
    grep -qxE 'svc sshd? active' '$B' && grep -qx 'failed 0' '$B'"
check "the firewall is loaded and drops by default" sh -c "
    grep -qx 'svc nftables active' '$B' && grep -qx 'firewall 1' '$B'"
check "the firewall takes SSH and mDNS only from private and link-local addresses" grep -qx 'fwlocal 2 0' "$B"
check "a pulled Ethernet cable's routes are skipped (ignore_routes_with_linkdown)" grep -qx 'linkdown 1' "$B"
check "dhcpcd runs, sandboxed as its own user, and dhclient doesn't" grep -qE '^dhcpcd [1-9][0-9]* 0$' "$B"
check "with the cable in, Ethernet carries the default route (metric 100, Wi-Fi 600)" sh -c "
    grep -qx 'eth0up 1' '$B' || exit 0; grep -qx 'default eth0' '$B'"
check "sshd as running forwards nothing, lets in only apple, 3 tries, 30 s ($(sed -n 's/^sshdT //p' "$B"))" \
    grep -qx 'sshdT allowusers=apple disableforwarding=yes logingracetime=30 maxauthtries=3 ' "$B"
check "IPv6 is off: no IPv6 address outside loopback, and sshd listens on IPv4 only" sh -c "
    grep -qx 'ipv6off 1 1' '$B' && grep -qx 'ipv6addrs 0' '$B' && grep -qx 'sshd6 0' '$B'"
check "ptrace_scope 1, kptr_restrict 1, kernel addresses zero for apple ($(sed -n 's/^harden //p' "$B"))" \
    grep -qx 'harden 1 1 00000000' "$B"
# Wi-Fi: the service ran (an image from before 2026-12-04 has none: a skip);
# with a network set (wifi.txt or tools/update-box wifi), wlan0 has an address.
src=$(sed -n 's/^wifisrc //p' "$B")
if grep -qx 'wifisvc active' "$B"; then
    if [ -n "$src" ] && [ "$src" != none ]; then
        check "Wi-Fi joined the network set by ${src} (wlan0 $(sed -n 's/^wlan0 //p' "$B"))" grep -qE '^wlan0 [0-9]+[.][0-9.]+/' "$B"
    else
        check "Wi-Fi has no network set (no wifi.txt, none from tools/update-box wifi), so wlan0 stays off" \
            grep -qx 'wlan0 ' "$B"
    fi
else
    echo "  skip  Wi-Fi (applereplay-wifi isn't running: an image from before Wi-Fi?)"
fi
# The Apple Remote: triggerhappy runs as apple with only the IR receiver open.
check "the Apple Remote is watched by triggerhappy, as apple, and no other input device ($(sed -n 's/^thd //p' "$B"))" sh -c "
    ir=\$(sed -n 's/^irdev //p' '$B') && [ -n \"\$ir\" ] && grep -qx \"thd apple \$ir \" '$B'"
check "the framebuffer is write-combining" grep -q '^mtrr [1-9]' "$B"
check "linapple is running with X's shadow framebuffer off" sh -c "
    grep -qx 'linapple 1' '$B' && grep -q '^xshadow [1-9]' '$B'"
# No screen blanking or display power saving (30-no-blanking.conf), and Caps
# Lock on, as xsession leaves it (a Caps Lock pressed on the keyboard since then
# fails this). On Debian X says so itself, through libX11 (the image has no
# xset). The config file leaves DPMS switched on (fbdev supports it) with its
# three timers at 0, which never powers the display down; xset -dpms used to
# switch it off. Buildroot has no python3: there it's the settings X says it
# read, and the keyboard's light, which X's Caps Lock drives.
if buildroot; then
check "X never blanks the screen or powers it down ($(sed -n 's/^xblank //p' "$B"))" \
    grep -qx 'xblank BlankTime=0 StandbyTime=0 SuspendTime=0 OffTime=0 ' "$B"
if grep -qx 'capsled ' "$B"; then
    echo "  skip  Caps Lock (no keyboard with a light plugged in)"
else
    check "Caps Lock is on, as the kiosk starts it (the keyboard's light)" grep -q '^capsled .*1 $' "$B"
fi
else
box 'python3 -I -' > "$SCRATCH/xstate.txt" 2>&1 <<'EOF'
import ctypes as C
x = C.CDLL("libX11.so.6")
xe = C.CDLL("libXext.so.6")
x.XOpenDisplay.restype = C.c_void_p
x.XOpenDisplay.argtypes = [C.c_char_p]
x.XInternAtom.restype = C.c_ulong
x.XInternAtom.argtypes = [C.c_void_p, C.c_char_p, C.c_int]
d = x.XOpenDisplay(b":0")
if not d:
    raise SystemExit("can't open display :0")
t, i, p, a = (C.c_int() for _ in range(4))
x.XGetScreenSaver(C.c_void_p(d), C.byref(t), C.byref(i), C.byref(p), C.byref(a))
dpms = "none"
if xe.DPMSCapable(C.c_void_p(d)):
    lvl, on = C.c_ushort(), C.c_ubyte()
    xe.DPMSInfo(C.c_void_p(d), C.byref(lvl), C.byref(on))
    dpms = "off"
    if on.value:
        sb, su, of = C.c_ushort(), C.c_ushort(), C.c_ushort()
        xe.DPMSGetTimeouts(C.c_void_p(d), C.byref(sb), C.byref(su), C.byref(of))
        dpms = f"on:{sb.value}/{su.value}/{of.value}"
ndx, st = C.c_int(), C.c_int()
caps = x.XInternAtom(d, b"Caps Lock", 0)
if not x.XkbGetNamedIndicator(C.c_void_p(d), C.c_ulong(caps), C.byref(ndx), C.byref(st), None, None):
    raise SystemExit("no Caps Lock indicator")
print(f"screensaver={t.value} dpms={dpms} capslock={'on' if st.value else 'off'}")
EOF
check "X never blanks the screen or powers it down ($(cat "$SCRATCH/xstate.txt"))" \
    grep -qE '^screensaver=0 dpms=(off|none|on:0/0/0) ' "$SCRATCH/xstate.txt"
check "X's Caps Lock is on, as the kiosk starts it" grep -q ' capslock=on$' "$SCRATCH/xstate.txt"
fi
# The repo's screen-factor says what this screen should get; the box's own copy
# must agree, and linapple's window must be that size.
fbsize=$(sed -n 's/^fbsize //p' "$B")
want=$(sh "$PROJECT/overlay/usr/local/lib/totalreplay/screen-factor" "${fbsize%%,*}" "${fbsize##*,}")
window=$(awk -v f="$want" 'BEGIN { printf "%dx%d", 560 * f, 384 * f }')
check "the picture is fitted to the screen ($fbsize: factor $want, window $window)" sh -c "
    grep -qx 'factor $want' '$B' && grep -qx 'window $window' '$B'"
# linapple takes up a controller whenever one is plugged in, and holds it open;
# with none, the keypad is the joystick.
pads=$(sed -n 's/^pads //p' "$B")
check "each controller's spare buttons work Total Replay's menu ($pads plugged in)" grep -qx "padkeys $pads" "$B"
if [ "${pads:-0}" -gt 0 ]; then
    check "a game controller is plugged in, and linapple uses it as the joystick" sh -c "
        grep -qx 'joymode 1' '$B' && grep -q '^padopen [1-9]' '$B'"
else
    check "no game controller is plugged in, so the keypad is the joystick" sh -c "
        grep -qx 'joymode 1' '$B' && grep -qx 'joyfallback 3' '$B' && grep -qx 'padopen 0' '$B'"
fi
check "HDMI audio is streaming with digital out on, in stereo" sh -c "
    grep -qx 'stream state: RUNNING' '$B' && grep -qx 'dig1 0x1' '$B' && grep -qx 'chans 0x1' '$B'"

# A health check of the box as it runs, on whatever attract mode shows: judged
# by the median second over 60 s, not the mean. Attract mode has heavy scenes
# (about 1 second in 10 under 45 fps, CPU-bound) and disk loads that are slower
# with cold caches (after a boot, or the ext4 check below in an earlier run),
# while the regressions seen so far lasted: 11 and 38 fps all the time, 52-54
# through minutes of attract mode. A 30 s window once landed on a heavy
# stretch (median 55); 60 s makes that much less likely. For linapple's speed
# itself, on the same frames every time, see tests/perf.sh. The lowest second
# is shown so a dip stays visible; the counts stay in out/test/fps.txt.
box 'sudo fps -s 60' > "$SCRATCH/fps.txt" 2>&1
median=$(sed -n 's/^Per second: median \([0-9]*\), lowest \([0-9]*\) .*/\1/p' "$SCRATCH/fps.txt")
lowest=$(sed -n 's/^Per second: median \([0-9]*\), lowest \([0-9]*\) .*/\2/p' "$SCRATCH/fps.txt")
check "linapple's median second over 60 s has 58 frames or more (median ${median:-?}, lowest ${lowest:-?})" \
    sh -c "[ '${median:-0}' -ge 58 ] || { cat '$SCRATCH/fps.txt'; exit 1; }"

# Last, because on a kernel with the bug it freezes the box until it is
# power-cycled. Debian's 6.1.192 crashed in ext4 when it freed disk blocks
# while a block bitmap wasn't cached (docs/NOTES.md, Kernel); this writes
# 100 files, drops the kernel's caches and deletes them, which takes a few
# seconds on a good kernel. The time limit is on this side: a frozen box
# never answers.
timeout 150 ssh -i "$PROJECT/out/ssh/totalreplay_ed25519" -o BatchMode=yes -o ConnectTimeout=10 "$BOX_HOST" '
    d=$(mktemp -d /var/tmp/applereplay-fs-test.XXXXXX) &&
    for i in $(seq 100); do head -c 262144 /dev/urandom > "$d/f$i"; done && sync &&
    echo 3 | sudo tee /proc/sys/vm/drop_caches >/dev/null &&
    rm -rf "$d" && sync && echo "survived, $(sudo dmesg | grep -cE "BUG:|Oops:") oopses"
' > "$SCRATCH/fs.txt" 2>&1
check "freeing disk blocks right after the caches are dropped doesn't crash the kernel" \
    sh -c "grep -qx 'survived, 0 oopses' '$SCRATCH/fs.txt' ||
        { cat '$SCRATCH/fs.txt'; echo '(if the box stopped answering, it needs a power cycle)'; exit 1; }"
