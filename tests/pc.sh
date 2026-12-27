# The 64-bit PC version (pc/): which files it shares with the Apple TV, its
# choice of sound output, the image if one is built, and with TEST_QEMU=1 that
# it boots to Total Replay on UEFI firmware, Secure Boot off and on, and that
# tools/update-box updates it.
PC=$PROJECT/out/pc
T=$SCRATCH/pc
rm -rf "$T"
mkdir -p "$T/bin" "$T/home"

check "every file pc/shared-overlay names exists, and none is replaced by the PC's own" sh -c '
    grep -vE "^[[:space:]]*(#|\$)" "$0/pc/shared-overlay" | while read -r f; do
        [ -e "$0/overlay/$f" ] || { echo "no overlay/$f"; exit 1; }
        [ ! -f "$0/overlay/$f" ] || [ ! -e "$0/pc/overlay/$f" ] || { echo "both have $f"; exit 1; }
    done' "$PROJECT"

# The moving splash: each picture the script loads is one make-logo.py draws,
# all are used, and what moves stands where the drawing puts it.
splash_pieces() {
    s=$PROJECT/pc/splash-animation.script
    mkdir -p "$T/splash" && python3 "$PROJECT/logo/make-logo.py" --pc "$T/splash" || return 1
    { sed -n 's/.*[a-z] = piece("\([a-z-]*\)".*/\1/p; s/.*Image("\(stick-[a-z]*\)\.png").*/\1/p' "$s"
      for c in $(sed -n 's/^name\[[0-9]\] = "\([a-z]*\)";/\1/p' "$s"); do echo "critter-$c-0"; echo "critter-$c-1"; done
      echo BootLogo; } | sort -u > "$T/used"
    find "$T/splash" -name '*.png' -exec basename {} .png \; | sort | diff - "$T/used" || return 1
    for p in 'CURSOR = \(([0-9, ]*)\)' 'STICK = \(([0-9, ]*)\)'; do
        at=$(sed -nE "s/^$p/\1/p" "$PROJECT/logo/make-logo.py")
        [ -n "$at" ] && grep -qE "piece\(\"[a-z-]+\", $at, 1\)" "$s" || { echo "not at $at in the script"; return 1; }
    done
    # As many steps left as right, and the length step() counts in.
    moves=$(sed -n 's/^MOVES = "\([LMRB]*\)";/\1/p' "$s")
    [ "$(echo "$moves" | tr -dc L)" = "$(echo "$moves" | tr -dc R | tr R L)" ] && grep -q "% ${#moves})" "$s"
}
check "the splash's moving parts are the ones logo/make-logo.py draws, in their places" splash_pieces

# sound-output against a made-up /proc/asound and amixer: each output with a
# monitor that takes sound has a file $T/eld/CARD-DEVICE.
cat > "$T/bin/amixer" <<'F'
#!/bin/sh
case "$*" in
*cget*) c=$2 d=${4##*device=}
    if [ -e "$T/eld/$c-$d" ]; then v=0x10,0x00,0x08; else v=0x00,0x00,0x00; fi
    printf "numid=9,iface=PCM,name='ELD',device=%s\n  ; type=BYTES,access=r--v----,values=3\n  : values=%s\n" "$d" "$v" ;;
*controls*) printf "numid=3,iface=MIXER,name='Master Playback Volume'\nnumid=16,iface=MIXER,name='IEC958 Playback Switch'\nnumid=22,iface=MIXER,name='IEC958 Playback Switch',index=1\n" ;;
*cset*) echo "$*" >> "$T/switched" ;;
esac
F
chmod +x "$T/bin/amixer"
asound() { # CARD DEVICE ID...: the outputs there are
    rm -rf "$T/asound" "$T/eld" "$T/override" "$T/switched"; mkdir -p "$T/asound" "$T/eld"
    while [ $# -gt 0 ]; do
        mkdir -p "$T/asound/card$1/pcm${2}p"; echo "id: $3" > "$T/asound/card$1/pcm${2}p/info"; shift 3
    done
}
sound() { env T="$T" HOME="$T/home" CARDS="$T/asound" OVERRIDE="$T/override" PATH="$T/bin:$PATH" sh "$PROJECT/pc/overlay/usr/local/lib/totalreplay/sound-output" "$@"; }
picks() { got=$(sound --print | tail -1); case $got in "$1 "*) ;; *) echo "expected $1, got: $got"; return 1 ;; esac; }
sound_checks() {
    asound 0 0 "ALC233 Analog" 0 3 "HDMI 0" 0 7 "HDMI 1" 0 8 "HDMI 2"
    : > "$T/eld/0-7"; picks "card 0 device 7" || return 1
    asound 0 0 "ALC233 Analog" 0 3 "HDMI 0" 1 3 "HDMI 0"
    : > "$T/eld/1-3"; picks "card 1 device 3" || return 1
    # No monitor with sound: the first output, usually the analog jack.
    asound 0 0 "ALC233 Analog" 0 3 "HDMI 0"; picks "card 0 device 0" || return 1
    echo "0 3" > "$T/override"; picks "card 0 device 3" || return 1
    echo "front" > "$T/override"; picks "card 0 device 0" && sound --print | grep -q "ignoring" || return 1
    asound; [ "$(sound)" = "no sound output" ]
}
check "sound-output takes the output whose monitor takes sound, else the first, unless told" sound_checks
sound_writes() {
    asound 0 0 "ALC233 Analog" 0 3 "HDMI 0" 0 7 "HDMI 1"; : > "$T/eld/0-7"
    sound && grep -qx "defaults.pcm.device 7" "$T/home/.asoundrc" && grep -qx "defaults.pcm.card 0" "$T/home/.asoundrc" &&
        grep -q '^ *slave.pcm "hw:0,7"$' "$T/home/.asoundrc" &&
        [ "$(cat "$T/switched")" = "-q -c 0 cset numid=16 on
-q -c 0 cset numid=22 on" ]
}
check "sound-output writes ~/.asoundrc and turns the digital outputs on" sound_writes

[ -f "$PC/applereplay-pc.img" ] || skip "the image (pc/build.sh, pc/mkimage.sh make it)"
check "the image is newer than what it is made from" sh -c '
    cd "$0" && n=$(git ls-files pc/build.sh pc/stage-overlay pc/grub.cfg pc/customize.sh pc/mkimage.sh pc/shared-overlay pc/overlay pc/splash-animation.script \
        overlay/usr/share/plymouth patches tools/fps logo/make-logo.py |
        xargs -d "\n" sh -c "r=\$1; shift; find \"\$@\" -prune -newer \"\$r\"" sh out/pc/applereplay-pc.img)
    [ -z "$n" ] || { echo "changed since: $n"; exit 1; }' "$PROJECT"
rm -rf "$T/root"; mkdir "$T/root"
tar -xf "$PC/rootfs.tar" -C "$T/root" --exclude='./dev/*' ./etc ./usr/local ./usr/lib/systemd ./var/lib/dpkg ./home 2>/dev/null
R=$T/root
check "it says what it is: a PC, this linapple" sh -c '
    grep -qx "TARGET=pc" "$1/etc/applereplay-release" && grep -qx "LINAPPLE_REF=$("$0/env/linapple-src" describe | sed -n "s/^LINAPPLE_REF=//p")" "$1/etc/applereplay-release" &&
    grep -qx "LINAPPLE_SDL2_SHA256=$(sha256sum < "$1/usr/local/bin/linapple-sdl2" | cut -d" " -f1)" "$1/etc/applereplay-release"' "$PROJECT" "$R"
check "no compiler, and none of the Apple TV's own parts" sh -c '
    for p in gcc g++ cmake make firmware-b43-installer; do ! grep -qx "Package: $p" "$0/var/lib/dpkg/status" || { echo "$p"; exit 1; }; done
    for f in etc/systemd/system/applereplay-fb-wc.service etc/systemd/system/applereplay-hdmi-audio.service etc/asound.conf \
        usr/lib/systemd/system-shutdown/applereplay-safe-to-turn-off etc/initramfs-tools/conf.d/applereplay-modules; do [ ! -e "$0/$f" ] || { echo "$f"; exit 1; }; done' "$R"
check "its packages are the recorded list's (docs/image-packages-pc.status; else env/vuln-check --pc --record)" sh -c '
    awk "/^(Package|Status|Architecture|Source|Version):/ || /^\$/" "$1/var/lib/dpkg/status" | cmp - "$0/docs/image-packages-pc.status"' "$PROJECT" "$R"
check "a controller is the joystick, the keypad its fallback" joystick_setup "$R"
check "a controller's spare buttons work the menu, by a triggerhappy of its own and no other" sh -c '
    grep -qx "Package: triggerhappy" "$0/var/lib/dpkg/status" && [ -x "$0/usr/local/lib/totalreplay/pad-select" ] && [ -e "$0/etc/triggerhappy/pad-keys.conf" ] &&
    [ -e "$0/etc/systemd/system/applereplay-pad-keys@.service" ] && [ -e "$0/etc/udev/rules.d/99-applereplay-pad-keys.rules" ] &&
    ! grep -qv "^#" "$0/etc/udev/rules.d/60-triggerhappy.rules" && ! find "$0/etc/systemd/system" -name "triggerhappy.*" | grep .' "$R"
check "the stick's EFI partition: shim, GRUB and its configuration, kernel and initramfs" "$PROJECT/env/run" sh -c '
    i=/work/out/pc/applereplay-pc.img@@1M
    for f in EFI/BOOT/BOOTX64.EFI EFI/BOOT/grubx64.efi vmlinuz initrd.img; do mtype -i $i ::/$f | head -c 4 | grep -q . || { echo "no $f"; exit 1; }; done
    r=$(mtype -i $i ::/EFI/debian/grub.cfg | sed -n "s/.*root=PARTUUID=\([^ ]*\).*/\1/p") && [ -n "$r" ] && sgdisk -i 2 /work/out/pc/applereplay-pc.img | grep -qi "unique GUID: $r"'

check "a USB device that doesn't answer holds the others back for seconds, not minutes" "$PROJECT/env/run" sh -c '
    mtype -i /work/out/pc/applereplay-pc.img@@1M ::/EFI/debian/grub.cfg | grep -q "^linux .* usbcore.initial_descriptor_timeout=1000\b"'

[ "${TEST_QEMU:-}" ] || skip "booting it (set TEST_QEMU=1; it needs env/get-qemu.sh)"
QEMU_PORT=${QEMU_PORT:-2223}
export QEMU_PORT
vm() {
    ssh -F none -i "$PROJECT/out/ssh/totalreplay_ed25519" -o UserKnownHostsFile="$T/known_hosts" -o StrictHostKeyChecking=accept-new \
        -o LogLevel=ERROR -o BatchMode=yes -o ConnectTimeout=5 -p "$QEMU_PORT" apple@127.0.0.1 "$@"
}
qemu=
trap '[ -z "$qemu" ] || kill $qemu 2>/dev/null' EXIT
up() { # SECURE_BOOT [REBOOTS]: start it and wait for linapple
    SECURE_BOOT=$1 QEMU_REBOOT=${2:-0} "$PROJECT/pc/qemu.sh" > "$T/qemu-$1.log" 2>&1 &
    qemu=$!
    i=0
    while [ $i -lt 90 ] && ! vm pidof linapple-sdl2 > /dev/null 2>&1; do sleep 2; i=$((i + 1)); done
    vm pidof linapple-sdl2
}
check "it boots on UEFI firmware to linapple" up 0 || return 1
check "no service failed" vm '! systemctl --failed --plain --no-legend | grep .'
check "X uses the kernel's graphics driver, and linapple the largest factor for the screen" vm '
    grep -q "modeset" /home/apple/.local/share/xorg/Xorg.0.log /var/log/Xorg.0.log 2>/dev/null &&
    s=$(tr , " " < /sys/class/graphics/fb0/virtual_size) && f=$(/usr/local/lib/totalreplay/screen-factor $s) &&
    journalctl -b -t screen-factor --no-pager | grep -q "factor $f\$"'
check "it draws 60 frames a second" vm 'sudo fps 10 | grep -qE "median (59|6[01])"'
check "the firewall is loaded, and only SSH and mDNS listen" vm '
    sudo nft list ruleset | grep -q "hook input.*policy drop" &&
    l=$(sudo ss -Hlntup | sed "s/.*users:((\"\([^\"]*\)\".*/\1/" | sort -u); echo "$l"; ! echo "$l" | grep -vxE "sshd|avahi-daemon|dhcpcd"'
check "nothing is mounted but the stick" vm '! grep "^/dev/" /proc/mounts | grep -v "^/dev/sda2 / "'
check "avahi announces applereplay-pc.local, not the Apple TV's name" vm '
    [ "$(busctl call org.freedesktop.Avahi / org.freedesktop.Avahi.Server GetHostNameFqdn)" = "s \"applereplay-pc.local\"" ]'
echo "  note  $(vm systemd-analyze | head -1)"
off() { vm 'sudo systemctl poweroff' ; i=0; while [ $i -lt 40 ] && kill -0 $qemu 2>/dev/null; do sleep 1; i=$((i + 1)); done; ! kill -0 $qemu 2>/dev/null; }
check "poweroff switches it off" off
check "it boots with Secure Boot on" up 1 && check "and Secure Boot is on" vm 'od -An -tu1 /sys/firmware/efi/efivars/SecureBoot-* | grep -q " 1$"'
check "and switches off" off

# tools/update-box on it, with the files and boot picture made to differ; the
# packages are Debian's of the day, so only that the check runs.
cat > "$T/ssh" <<EOF
#!/bin/sh
shift
exec ssh -F none -i "$PROJECT/out/ssh/totalreplay_ed25519" -o UserKnownHostsFile="$T/known_hosts" -o StrictHostKeyChecking=accept-new \\
    -o LogLevel=ERROR -o BatchMode=yes -o ConnectTimeout=5 -o ServerAliveInterval=5 -o ServerAliveCountMax=3 -p $QEMU_PORT apple@127.0.0.1 "\$@"
EOF
chmod +x "$T/ssh"
export UPDATE_BOX_SSH="$T/ssh"
ub() { "$PROJECT/tools/update-box" "$@" applereplay-pc.local; }
starts() { vm 'sudo sh -c "mount -o ro /boot/atv; grep ^initrd /boot/atv/EFI/debian/grub.cfg; umount /boot/atv"'; }
behind() {
    vm "sudo sh -c 'echo \"# old\" >> /usr/local/lib/totalreplay/pad-select; echo \"# old\" >> /usr/share/plymouth/themes/applereplay/applereplay.script
        rm /etc/udev/rules.d/99-applereplay-pad-keys.rules; touch /var/games/apple2/a-save'"
    ub overlay --check > "$T/check"; cat "$T/check"
    grep -q '^overlay: 3 to install, 0 to delete' "$T/check" && grep -q 'applereplay.script: initramfs' "$T/check"
}
new_kernel_files() {
    a=$(starts) && ub kernel && b=$(starts) && echo "$a -> $b" && [ "$a" != "$b" ] && ub kernel --check | grep -qx 'kernel: up to date' && vm test -e /var/games/apple2/a-save
}
check "it boots where a reboot starts it again" up 0 1 || return 1
check "an image just built is up to date: linapple, files, kernel" sh -c '
    for c in linapple "overlay --check" "kernel --check"; do "$0" $c applereplay-pc.local | tee /dev/stderr | grep -q "up to date" || exit 1; done' "$PROJECT/tools/update-box"
check "update-box packages --check works" ub packages --check
check "update-box sees changed and missing files" behind
check "and puts them back" sh -c '"$0" overlay applereplay-pc.local && "$0" overlay --check applereplay-pc.local | grep -q "up to date"' "$PROJECT/tools/update-box"
check "update-box kernel starts it with the new initramfs, saves kept" new_kernel_files
check "and its rollback with the one before" sh -c '"$0" kernel --rollback applereplay-pc.local' "$PROJECT/tools/update-box" && check "which is the image's own" sh -c '[ "$1" = "initrd /initrd.img" ]' sh "$(starts)"
check "no service failed after all that" vm '! systemctl --failed --plain --no-legend | grep .'
