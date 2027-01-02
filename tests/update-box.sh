# tools/update-box and env/linapple-src: usage, the pin-and-patches line the
# release file uses, and with TEST_BOX=1 a read-only status of the box. (Real
# updates, a rollback and a package upgrade on the box are checked by hand;
# see docs/NOTES.md. packages --check isn't run here: it refreshes apt's lists
# and holds the kernel packages on the box, and box tests only read.)
U=$PROJECT/tools/update-box
D=$(env -u LINAPPLE_REF "$PROJECT/env/linapple-src" describe)

# With no ssh-agent: the usage mustn't need the box's key.
check "update-box without a command prints its usage, every command in it, and exits 2, with no key loaded" sh -c "
    env -u SSH_AUTH_SOCK '$U' > '$SCRATCH/usage.txt' 2>&1; [ \$? -eq 2 ] &&
    for c in status linapple rollback 'packages --check' 'packages \[host\]' PACKAGES_UPDATED 'overlay --check' 'overlay --rollback' OVERLAY_UPDATED 'totalreplay --check' 'totalreplay --rollback' TOTALREPLAY_HDV 'kernel --check' 'kernel --rollback' boot-recover KERNEL_UPDATED 'wifi --check' 'wifi --off'; do
        grep -q \"\$c\" '$SCRATCH/usage.txt' || { echo \"usage lacks \$c\"; exit 1; }
    done"
check "linapple-src describe gives build.sh's pin and every patch with a 12-digit SHA-256" sh -c "
    [ \"\$(echo '$D' | sed -n 's/^LINAPPLE_REF=//p')\" = \"\$(sed -n 's/^LINAPPLE_REF=\${LINAPPLE_REF:-\(.*\)}\$/\1/p' '$PROJECT/build.sh')\" ] &&
    [ \"\$(echo '$D' | sed -n 's/^LINAPPLE_PATCHES=//p' | tr -d '\"' | wc -w)\" = \"\$(find '$PROJECT'/patches -name 'linapple-*.patch' | wc -l)\" ] &&
    echo '$D' | sed -n 's/^LINAPPLE_PATCHES=//p' | tr -d '\"' | tr ' ' '\n' | grep -qvE '^(linapple-[a-z0-9-]+\.patch:[0-9a-f]{12})?\$' && exit 1 || true"
check "every file update-box overlay installs from outside overlay/ exists in the repo" sh -c "
    sed -n '/^OVERLAY_EXTRAS=\"/,/\"\$/p' '$U' | tr -d '\"' | sed 's/^OVERLAY_EXTRAS=//' |
    while read -r src dst; do [ -f '$PROJECT'/\$src ] || { echo \"missing \$src\"; exit 1; }; done"
check "boot-recover refuses a path that isn't a block device" sh -c "
    '$PROJECT/tools/boot-recover' /nonexistent 2>&1 | grep -q usage &&
    '$PROJECT/tools/boot-recover' /dev/null 2>&1 | grep -q usage"

# tools/update-box-kernel (the swap update-box kernel and boot-recover use) on
# a directory standing in for the boot partition. FAIL_CP / FAIL_MV name a
# destination file whose cp or mv fails, as on a full or failing FAT partition
# (every time, or only the first time with FAIL_ONCE).
KT=$PROJECT/tools/update-box-kernel
KS=$SCRATCH/kernel-swap
mkdir -p "$KS/bin"
for c in cp mv; do
    cat > "$KS/bin/$c" <<EOF
#!/bin/sh
eval "last=\\\${\$#}"
fail=\${FAIL_$(echo $c | tr a-z A-Z):-}
if [ -n "\$fail" ] && [ "\$(basename "\$last")" = "\$fail" ]; then
    # FAIL_ONCE=FILE: fail the first time only (FILE records it), else every time
    if [ -z "\${FAIL_ONCE:-}" ] || [ ! -e "\$FAIL_ONCE" ]; then
        [ -z "\${FAIL_ONCE:-}" ] || : > "\$FAIL_ONCE"
        echo "$c: no space left (test)" >&2; exit 1
    fi
fi
exec /bin/$c "\$@"
EOF
    chmod +x "$KS/bin/$c"
done
# cut/: the same commands for a tool that is cut off (kill -9: a power cut, no
# clean-up) at its CUT_AT-th file operation, counted in CUT_COUNT; and a sync
# that takes SLOW seconds and touches no disk.
mkdir -p "$KS/cut"
for c in cp mv rm; do
    cat > "$KS/cut/$c" <<EOF
#!/bin/sh
if [ -n "\${CUT_AT:-}" ]; then
    n=\$((\$(cat "\$CUT_COUNT") + 1))
    echo \$n > "\$CUT_COUNT"
    [ \$n != "\$CUT_AT" ] || { kill -9 \$PPID; exit 1; }
fi
exec /bin/$c "\$@"
EOF
done
printf '#!/bin/sh\nsleep "${SLOW:-0}"\n' > "$KS/cut/sync"
chmod +x "$KS/cut/"*
# kswap_setup: boot/ holds the old pair (and maybe an older .prev pair), new/ the new one
kswap_setup() {
    rm -rf "${KS:?}/boot" "${KS:?}/new" && mkdir -p "$KS/boot" "$KS/new"
    echo old-kernel > "$KS/boot/mach_kernel"; echo old-flags > "$KS/boot/com.apple.Boot.plist"
    echo new-kernel > "$KS/new/mach_kernel"; echo new-flags > "$KS/new/com.apple.Boot.plist"
}
kswap() {  # kswap ARGS...: run the tool on $KS/boot with the failing cp/mv
    PATH=$KS/bin:$PATH BOOT=$KS/boot MOUNT=0 "$KT" "$@"
}
kinstall() {
    kswap install "$KS/new" "$(sha256sum < "$KS/new/mach_kernel" | cut -d' ' -f1)" \
        "$(sha256sum < "$KS/new/com.apple.Boot.plist" | cut -d' ' -f1)"
}
# kstate: the boot directory as one line, e.g. "mach_kernel=new-kernel ..."
kstate() {
    for p in "$KS"/boot/*; do [ -e "$p" ] && printf '%s=%s ' "${p##*/}" "$(cat "$p")"; done
}
kexpect() {  # kexpect STATE: the boot directory is exactly that
    [ "$(kstate)" = "$1" ] || { echo "boot dir: $(kstate)"; echo "expected: $1"; return 1; }
}
OLD="com.apple.Boot.plist=old-flags mach_kernel=old-kernel "
NEW_PREV="com.apple.Boot.plist=new-flags com.apple.Boot.plist.prev=old-flags mach_kernel=new-kernel mach_kernel.prev=old-kernel "

kernel_install_ok() {
    kswap_setup && kinstall && kexpect "$NEW_PREV"
}
kernel_install_fails_before_live() {
    # Every failure before the live files are renamed: nothing live changes,
    # no temporary file is left, exit 1.
    for f in mach_kernel.prev.new com.apple.Boot.plist.prev.new mach_kernel.new com.apple.Boot.plist.new; do
        kswap_setup
        rc=0; FAIL_CP=$f kinstall 2>/dev/null || rc=$?
        [ $rc = 1 ] || { echo "cp to $f failed: exit $rc, not 1"; return 1; }
        kexpect "$OLD" || { echo "after cp to $f failed"; return 1; }
    done
}
kernel_install_fails_midway() {
    # The kernel renamed, the flags' rename fails once: the old pair goes back.
    kswap_setup
    rm -f "$KS/once"
    rc=0; FAIL_ONCE=$KS/once FAIL_MV=com.apple.Boot.plist kinstall 2>"$KS/err" || rc=$?
    [ $rc = 1 ] || { echo "exit $rc, not 1"; cat "$KS/err"; return 1; }
    grep -q 'previous ones are back' "$KS/err" || { cat "$KS/err"; return 1; }
    kexpect "com.apple.Boot.plist=old-flags com.apple.Boot.plist.prev=old-flags mach_kernel=old-kernel mach_kernel.prev=old-kernel "
}
kernel_install_fails_for_good() {
    # The same rename failing every time: putting the old pair back fails too.
    # Exit 2 says the box must not be rebooted, and the .prev pair, the marker
    # and a working rollback are still there.
    kswap_setup
    rc=0; FAIL_MV=com.apple.Boot.plist kinstall 2>"$KS/err" || rc=$?
    [ $rc = 2 ] || { echo "exit $rc, not 2"; cat "$KS/err"; return 1; }
    grep -q "Don't reboot" "$KS/err" && [ -e "$KS/boot/update-box-kernel.swap" ] &&
        kswap has-prev && kswap rollback && kexpect "$OLD"
}
kernel_install_cut_off() {
    # An update cut off after the marker (a power cut): install refuses, so it
    # can't make a .prev from a half-new pair; rollback brings the old pair back.
    kswap_setup && kinstall &&
        cp "$KS/boot/mach_kernel.prev" "$KS/boot/mach_kernel" && : > "$KS/boot/update-box-kernel.swap" &&
        echo newer-kernel > "$KS/new/mach_kernel" || return 1
    if kinstall 2>"$KS/err"; then echo "install ran over an unfinished update"; return 1; fi
    grep -q "didn't finish" "$KS/err" || { cat "$KS/err"; return 1; }
    kswap rollback && kexpect "$OLD"
}
kernel_rollback_ok() {
    kswap_setup && kinstall && kswap rollback && kexpect "$OLD" &&
        ! kswap has-prev && ! kswap rollback 2>/dev/null
}
kernel_rollback_rerun() {
    # A rollback that fails partway keeps the .prev files, and a second run
    # finishes it (the old boot-recover deleted mach_kernel.prev first).
    kswap_setup && kinstall || return 1
    for f in mach_kernel.new com.apple.Boot.plist; do
        rc=0; FAIL_MV=$f FAIL_CP=$f kswap rollback 2>/dev/null || rc=$?
        [ $rc = 2 ] || { echo "rollback with $f failing: exit $rc, not 2"; return 1; }
        kswap has-prev || { echo "the .prev files went after a failed rollback"; kstate; return 1; }
    done
    kswap rollback && kexpect "$OLD"
}
kernel_damaged_upload() {
    kswap_setup
    if kswap install "$KS/new" 0000 0000 2>"$KS/err"; then return 1; fi
    grep -q damaged "$KS/err" && kexpect "$OLD"
}
kcut() {  # kcut N ARGS...: the tool cut off at its Nth file operation
    n=$1; shift
    echo 0 > "$KS/count"
    PATH=$KS/cut:$PATH CUT_AT=$n CUT_COUNT=$KS/count BOOT=$KS/boot MOUNT=0 "$KT" "$@" 2>/dev/null
}
klive() {  # the live pair is one, whole, unless the marker says otherwise
    case "$([ -e "$KS/boot/update-box-kernel.swap" ] && echo marked):$(cat "$KS/boot/mach_kernel"):$(cat "$KS/boot/com.apple.Boot.plist")" in
    marked:* | :old-kernel:old-flags | :new-kernel:new-flags) ;;
    *) echo "a mixed pair with no marker: $(kstate)"; return 1 ;;
    esac
}
kernel_install_cut_anywhere() {
    i=0
    while i=$((i + 1)); [ $i -lt 40 ]; do
        kswap_setup
        set -- "$KS/new" "$(sha256sum < "$KS/new/mach_kernel" | cut -d' ' -f1)" "$(sha256sum < "$KS/new/com.apple.Boot.plist" | cut -d' ' -f1)"
        if kcut $i install "$@"; then kexpect "$NEW_PREV"; return; fi
        klive || { echo "install cut at step $i"; return 1; }
        # With the marker, rollback brings the old pair back; without, install works.
        if [ -e "$KS/boot/update-box-kernel.swap" ]; then
            kswap rollback && kexpect "$OLD" || { echo "rollback after an install cut at step $i"; return 1; }
        elif [ "$(cat "$KS/boot/mach_kernel")" = old-kernel ]; then
            kinstall && kexpect "$NEW_PREV" || { echo "install after one cut at step $i"; return 1; }
        fi
    done
    echo "never finished"; return 1
}
kernel_rollback_cut_anywhere() {
    i=0
    while i=$((i + 1)); [ $i -lt 40 ]; do
        kswap_setup && kinstall || return 1
        if kcut $i rollback; then kexpect "$OLD"; return; fi
        klive || { echo "rollback cut at step $i"; return 1; }
        left=$(kstate)
        # (Cut in the clean-up at its very end, there is nothing left to do.)
        [ "$left" != "$OLD" ] || continue
        kswap has-prev && kswap rollback && kexpect "$OLD" ||
            { echo "a second rollback after one cut at step $i, which left: $left"; return 1; }
    done
    echo "never finished"; return 1
}
kernel_lock() {
    # While another one works on the partition, state waits for it, and says
    # nothing if that takes too long; and it leaves the other's files alone.
    d=$SCRATCH/kernel-lock-$$
    mkdir "$d" && kswap_setup && : > "$KS/boot/mach_kernel.new" || return 1
    flock "$d/lock" sh -c ': > "$1/held"; sleep 1.5; : > "$1/finished"' sh "$d" &
    while [ ! -e "$d/held" ]; do sleep 0.05; done
    ! LOCK=$d/lock LOCK_WAIT=0 kswap state > "$KS/out" 2>"$KS/err" && [ ! -s "$KS/out" ] && grep -q 'another update-box-kernel' "$KS/err" ||
        { echo "state didn't wait:"; cat "$KS/out" "$KS/err"; wait; return 1; }
    LOCK=$d/lock LOCK_WAIT=30 kswap state > "$KS/out" && [ -e "$d/finished" ] && [ "$(tail -n1 "$KS/out")" = end ] ||
        { echo "state after the wait:"; cat "$KS/out"; wait; return 1; }
    wait
    [ -e "$KS/boot/mach_kernel.new" ] || { echo "state deleted a file"; return 1; }
}
check "update-box-kernel install cut off at any step: never a mixed pair without the marker, and rollback or a new install works" kernel_install_cut_anywhere
check "update-box-kernel rollback cut off at any step: the same, and a second rollback finishes it" kernel_rollback_cut_anywhere
check "update-box-kernel: one at a time; state waits for a running install or rollback, and changes nothing" kernel_lock
check "update-box-kernel installs a new pair and keeps the old one as .prev" kernel_install_ok
check "update-box-kernel: a failed copy before the swap changes nothing live" kernel_install_fails_before_live
check "update-box-kernel: a failure between the two renames puts the old pair back" kernel_install_fails_midway
check "update-box-kernel: a failure that stays, after the kernel's rename, exits 2 and leaves a working rollback" kernel_install_fails_for_good
check "update-box-kernel refuses to install over a cut-off update; rollback recovers it" kernel_install_cut_off
check "update-box-kernel rollback puts the old pair back and deletes .prev" kernel_rollback_ok
check "update-box-kernel rollback that fails partway can run again" kernel_rollback_rerun
check "update-box-kernel refuses files that arrived damaged" kernel_damaged_upload

# The kernel package's hold, with fake apt-get, apt-mark and dpkg-query that log
# what they're asked (APT_FAIL=install makes the install fail).
mkdir -p "$KS/apt"
cat > "$KS/apt/apt-get" <<'EOF'
#!/bin/sh
echo "apt-get $*" >> "$KS_LOG"
case "$*" in *install*) [ "${APT_FAIL:-}" != install ] || { echo "E: broken (test)"; exit 100; }
    mkdir -p "$MODULES/6.1.0-99-686-pae" ;; esac
EOF
cat > "$KS/apt/apt-mark" <<'EOF'
#!/bin/sh
echo "apt-mark $*" >> "$KS_LOG"
EOF
cat > "$KS/apt/dpkg-query" <<'EOF'
#!/bin/sh
printf 'linux-image-686-pae hold ok installed\nlinux-image-6.1.0-57-686-pae hold ok installed\nlinux-image-6.1.0-99-686-pae install ok installed\nlinux-image-old deinstall ok config-files\n'
EOF
chmod +x "$KS/apt/"*
kmodules() {
    rm -rf "${KS:?}/modules" && mkdir "$KS/modules" && : > "$KS/apt.log"
    KS_LOG=$KS/apt.log MODULES=$KS/modules PATH=$KS/apt:$PATH "$KT" modules 6.1.0-99-686-pae 6.1.999-1
}
HOLD="apt-mark hold linux-image-686-pae linux-image-6.1.0-57-686-pae linux-image-6.1.0-99-686-pae"
kernel_modules_ok() {
    kmodules && [ "$(tail -1 "$KS/apt.log")" = "$HOLD" ] ||
        { cat "$KS/apt.log"; return 1; }
    grep -q 'apt-mark unhold linux-image-6.1.0-99-686-pae' "$KS/apt.log" &&
        grep -q 'install -y -q --no-install-recommends linux-image-6.1.0-99-686-pae=6.1.999-1' "$KS/apt.log"
}
kernel_modules_fail_rehold() {
    rc=0; APT_FAIL=install kmodules 2>"$KS/err" || rc=$?
    [ $rc = 1 ] || { echo "exit $rc, not 1"; return 1; }
    [ "$(tail -1 "$KS/apt.log")" = "$HOLD" ] || { echo "not held again after a failed install:"; cat "$KS/apt.log"; return 1; }
    grep -q 'held again' "$KS/err" && grep -q 'broken (test)' "$KS/err"
}
check "update-box-kernel modules installs the kernel package, without recommended ones, and holds every kernel package after" kernel_modules_ok
check "update-box-kernel modules puts the holds back when the install fails" kernel_modules_fail_rehold

# The release file's kernel lines: kept, set, and put back without touching
# what later updates wrote.
krel() { RELEASE=$KS/release KEPT=$KS/prev/kernel-lines "$KT" "$@"; }
kernel_release_roundtrip() {
    rm -rf "${KS:?}/prev"
    printf 'APPLEREPLAY_TREE=abc\nKERNEL=6.1.0-57-686-pae\nKERNEL_DEBIAN=6.1.192-3\nLINAPPLE_REF=111\n' > "$KS/release"
    krel release-keep && krel release-set 6.1.0-99-686-pae 6.1.999-1 'now: mach_kernel 123 by tools/update-box' || return 1
    grep -qx 'KERNEL=6.1.0-99-686-pae' "$KS/release" && grep -qx 'KERNEL_UPDATED="now: mach_kernel 123 by tools/update-box"' "$KS/release" || { cat "$KS/release"; return 1; }
    # Later updates of other parts, then the kernel rollback.
    sed -i 's/^LINAPPLE_REF=111$/LINAPPLE_REF=222/' "$KS/release"; echo 'PACKAGES_UPDATED="later"' >> "$KS/release"
    krel release-restore || return 1
    want='APPLEREPLAY_TREE=abc
LINAPPLE_REF=222
PACKAGES_UPDATED="later"
KERNEL=6.1.0-57-686-pae
KERNEL_DEBIAN=6.1.192-3'
    [ "$(cat "$KS/release")" = "$want" ] || { echo "release after rollback:"; cat "$KS/release"; return 1; }
    [ ! -e "$KS/prev" ] || { echo "the kept lines' directory is still there"; return 1; }
}
kernel_release_old_snapshot() {
    # A box updated before kernel-lines existed kept the whole release file.
    rm -rf "${KS:?}/prev" && mkdir "$KS/prev"
    printf 'KERNEL=6.1.0-57-686-pae\nKERNEL_DEBIAN=6.1.192-3\nLINAPPLE_REF=111\n' > "$KS/prev/applereplay-release"
    printf 'KERNEL=6.1.0-99-686-pae\nKERNEL_DEBIAN=6.1.999-1\nKERNEL_UPDATED="x"\nLINAPPLE_REF=222\n' > "$KS/release"
    krel release-restore &&
        [ "$(cat "$KS/release")" = "$(printf 'LINAPPLE_REF=222\nKERNEL=6.1.0-57-686-pae\nKERNEL_DEBIAN=6.1.192-3')" ] &&
        [ ! -e "$KS/prev" ] || { cat "$KS/release"; return 1; }
}
check "a kernel rollback puts back only the release file's kernel lines, and its kept copy goes" kernel_release_roundtrip
check "a kernel rollback reads the kernel lines from a box's older, whole-file copy" kernel_release_old_snapshot

# update-box's reboot wait, against a fake ssh playing the box: after the
# reboot it still answers from the old boot for a while (BOOTING_OLD answers),
# then not at all (BOOTING_DOWN answers), then from a new boot.
cat > "$KS/fake-ssh" <<'EOF'
#!/bin/sh
shift   # the host
S=$FAKE_BOX
cat > /dev/null 2>&1 < /dev/null
case "$*" in
*'boot_id'*)
    if [ ! -e "$S/rebooted" ]; then echo old-boot; exit 0; fi
    n=$(($(cat "$S/polls" 2>/dev/null || echo 0) + 1)); echo $n > "$S/polls"
    if [ $n -le "${BOOTING_OLD:-0}" ]; then echo old-boot; exit 0; fi
    if [ $n -le $((${BOOTING_OLD:-0} + ${BOOTING_DOWN:-0})) ]; then exit 255; fi
    echo new-boot ;;
*'systemctl reboot'*) : > "$S/rebooted" ;;
*'uname -r'*) echo 6.1.0-57-686-pae ;;
*'cat > '*) cat > /dev/null ;;
*) : ;;
esac
EOF
chmod +x "$KS/fake-ssh"
kreboot() {  # kreboot: update-box kernel --rollback against the fake box
    rm -rf "${KS:?}/box" && mkdir "$KS/box"
    FAKE_BOX=$KS/box UPDATE_BOX_SSH=$KS/fake-ssh UPDATE_BOX_POLL=0.05 "$U" kernel --rollback fake-box
}
kernel_reboot_waits_for_new_boot() {
    BOOTING_OLD=4 BOOTING_DOWN=3 UPDATE_BOX_REBOOT_WAIT=20 kreboot > "$KS/out" 2>&1 || { cat "$KS/out"; return 1; }
    grep -q 'is back' "$KS/out" && [ "$(cat "$KS/box/polls")" = 8 ] ||
        { echo "polls: $(cat "$KS/box/polls")"; cat "$KS/out"; return 1; }
}
kernel_reboot_old_boot_never_counts() {
    # A box that never really reboots keeps answering with its old boot ID: a
    # failure at the deadline, not "is back".
    rc=0; BOOTING_OLD=100000 UPDATE_BOX_REBOOT_WAIT=2 kreboot > "$KS/out" 2>&1 || rc=$?
    [ $rc = 1 ] && grep -q "didn't come back within 2 s" "$KS/out" || { cat "$KS/out"; return 1; }
}
check "update-box waits for a new boot after rebooting, not the old system still answering" kernel_reboot_waits_for_new_boot
check "update-box gives up at its deadline when the box answers only from the old boot" kernel_reboot_old_boot_never_counts

# Debian's update-box kernel after a rollback that was cut off: it stops before
# release-keep, whose kept lines that rollback has still to put back.
kernel_after_cut_rollback() {
    d=$KS/kernel-cut
    mkdir -p "$d/bin" "$d/out/boot" "$d/rel/etc" && : > "$d/calls" || return 1
    printf 'KERNEL=6.1.0-99-686-pae\nKERNEL_DEBIAN=6.1.999-1\n' > "$d/rel/etc/applereplay-release"
    tar -C "$d/rel" -cf "$d/out/rootfs.tar" ./etc/applereplay-release
    : > "$d/out/boot/vmlinuz"; : > "$d/out/boot/initrd"
    touch -d '1 hour ago' "$d/out/rootfs.tar" "$d/out/boot/vmlinuz" "$d/out/boot/initrd"
    echo new > "$d/out/mach_kernel"; echo 'root=PARTUUID=cccc ro' > "$d/out/com.apple.Boot.plist"
    printf '#!/bin/sh\necho "Linux version 6.1.0-99-686-pae x"\n' > "$d/bin/file"
    cat > "$d/ssh" <<EOF
#!/bin/sh
shift
cat > /dev/null
echo "\$*" >> "$d/calls"
case "\$*" in
*'findmnt -no PARTUUID'*) echo cccc ;;
*'sha256sum < /boot/atv'*) echo x | sha256sum | cut -d' ' -f1; echo y | sha256sum | cut -d' ' -f1 ;;
*dpkg-query*) echo 6.1.999-1 ;;
*'update-box-kernel state') printf 'marker %s\nend\n' "\$STATE_MARKER" ;;
*'update-box-kernel install'*) exit 1 ;;
esac
EOF
    chmod +x "$d/ssh" "$d/bin/file"
    for m in rollback "done" install; do
        ! STATE_MARKER=$m PATH=$d/bin:$PATH UPDATE_BOX_SSH=$d/ssh UPDATE_BOX_OUT=$d/out "$U" kernel fake-box < /dev/null > "$d/log" 2>&1 &&
            grep -q "run tools/update-box kernel --rollback first" "$d/log" && ! grep -q release-keep "$d/calls" || { echo "$m:"; cat "$d/log" "$d/calls"; return 1; }
    done
    # With nothing left over it goes on (to this fake box's failing install).
    ! STATE_MARKER=no PATH=$d/bin:$PATH UPDATE_BOX_SSH=$d/ssh UPDATE_BOX_OUT=$d/out "$U" kernel fake-box < /dev/null > "$d/log" 2>&1 &&
        grep -q release-keep "$d/calls" && grep -q 'keeps booting what it had' "$d/log" || { cat "$d/log"; return 1; }
}
check "update-box kernel stops at a cut-off update or rollback before it replaces the kept kernel lines" kernel_after_cut_rollback

# update-box kernel's checks of out/ before it touches the box: a clear
# message for each way the build can be missing or out of order.
kout() {  # kout: a fake out/ with a consistent build, mach_kernel made last
    rm -rf "${KS:?}/fake-out" && mkdir -p "$KS/fake-out/boot" "$KS/fake-out/rel/etc"
    printf 'KERNEL=6.1.0-57-686-pae\nKERNEL_DEBIAN=6.1.192-3\n' > "$KS/fake-out/rel/etc/applereplay-release"
    tar -C "$KS/fake-out/rel" -cf "$KS/fake-out/rootfs.tar" ./etc/applereplay-release
    : > "$KS/fake-out/boot/vmlinuz"; : > "$KS/fake-out/boot/initrd"
    touch -d '1 hour ago' "$KS/fake-out/rootfs.tar" "$KS/fake-out/boot/vmlinuz" "$KS/fake-out/boot/initrd"
    : > "$KS/fake-out/mach_kernel"; : > "$KS/fake-out/com.apple.Boot.plist"
}
kcheck() {  # kcheck MESSAGE: update-box kernel --check stops with MESSAGE
    rc=0
    FAKE_BOX=$KS/box UPDATE_BOX_SSH=$KS/fake-ssh UPDATE_BOX_OUT=$KS/fake-out "$U" kernel --check fake-box > "$KS/out.txt" 2>&1 || rc=$?
    [ $rc = 1 ] && grep -qF "$1" "$KS/out.txt" || { echo "exit $rc, wanted: $1"; cat "$KS/out.txt"; return 1; }
}
kernel_out_checks() {
    mkdir -p "$KS/box"
    kout && rm "$KS/fake-out/rootfs.tar" && kcheck "no out/rootfs.tar: run ./build.sh" || return 1
    kout && rm "$KS/fake-out/mach_kernel" && kcheck "no out/mach_kernel or out/com.apple.Boot.plist: run ./mkimage.sh" || return 1
    kout && touch "$KS/fake-out/boot/initrd" && kcheck "out/mach_kernel is older than out/boot/initrd" || return 1
    kout && tar -C "$KS/fake-out" -cf "$KS/fake-out/rootfs.tar" boot && touch -d '1 hour ago' "$KS/fake-out/rootfs.tar" &&
        kcheck "out/rootfs.tar has no /etc/applereplay-release" || return 1
    kout && printf 'APPLEREPLAY_TREE=abc\n' > "$KS/fake-out/rel/etc/applereplay-release" &&
        tar -C "$KS/fake-out/rel" -cf "$KS/fake-out/rootfs.tar" ./etc/applereplay-release && touch -d '1 hour ago' "$KS/fake-out/rootfs.tar" &&
        kcheck "names no KERNEL and KERNEL_DEBIAN" || return 1
    # A consistent build gets past these checks (to the vmlinuz check, which
    # this empty file fails).
    kout && kcheck "out/boot/vmlinuz isn't kernel 6.1.0-57-686-pae"
}
check "update-box kernel says what's missing or stale in out/ before touching the box" kernel_out_checks

# Failures update-box must not hide, against a second fake box: the overlay
# apply failing on the box, and SSH dropping during a Total Replay update with
# the kiosk stopped. The apply command runs in a real shell with a failing
# sudo, so what reaches update-box is that command's own exit status.
cat > "$KS/fake-ssh2" <<'FAKE'
#!/bin/sh
shift   # the host
S=$FAKE_BOX
case "$*" in
*'update-box-overlay apply'*) sh -c "sudo() { echo 'nft: syntax error (test)' >&2; return 1; }; rm() { :; }; $*" ;;
*'systemctl stop getty@tty1'*) echo stop >> "$S/kiosk" ;;
*'systemctl start getty@tty1'*) echo start >> "$S/kiosk" ;;
*'cat /etc/applereplay-release'*) echo "LINAPPLE_PATCHES=\"${FAKE_PATCHES-linapple-joystick-fallback.patch:0123456789ab}\"" ;;
*'Joystick 0 Fallback'*) [ -n "${FAKE_NEW_SESSION:-}" ] ;;
*'pkill -x linapple-sdl2'*) echo restarted >> "$S/linapple" ;;
*'sudo cat /var/games/'*) echo 'Connection reset (test)' >&2; exit 255 ;;
*'while read -r p'*)   # every overlay file missing; FAKE_SHORT: no answer at all
    if [ -n "${FAKE_SHORT:-}" ]; then cat > /dev/null; else while read -r p; do echo "-  $p"; done; fi ;;
*'cat > '*|*'tar -x'*) cat > /dev/null ;;
*) : ;;
esac
FAKE
chmod +x "$KS/fake-ssh2"
kfake2() {  # kfake2 ARGS: update-box against the second fake box
    rm -rf "${KS:?}/box2" "${KS:?}/out2" && mkdir -p "$KS/box2" "$KS/out2"
    FAKE_BOX=$KS/box2 UPDATE_BOX_SSH=$KS/fake-ssh2 UPDATE_BOX_OUT=$KS/out2 UPDATE_BOX_POLL=0.05 "$U" "$@"
}
overlay_apply_failure_shows() {
    rc=0; kfake2 overlay fake-box > "$KS/out.txt" 2>&1 || rc=$?
    [ $rc = 1 ] && grep -q 'applying failed on the box' "$KS/out.txt" && grep -q 'syntax error (test)' "$KS/out.txt" &&
        ! grep -q '^Updated' "$KS/out.txt" || { echo "exit $rc"; cat "$KS/out.txt"; return 1; }
}
totalreplay_failure_restarts_kiosk() {
    echo disk > "$KS/new.hdv"
    echo "$(sha256sum < "$KS/new.hdv" | cut -d' ' -f1)  99.0" > "$KS/releases"
    rc=0; TOTALREPLAY_HDV=$KS/new.hdv UPDATE_BOX_RELEASES=$KS/releases kfake2 totalreplay fake-box > "$KS/out.txt" 2>&1 || rc=$?
    [ $rc != 0 ] && [ "$(tr '\n' ' ' < "$KS/box2/kiosk" 2>/dev/null)" = "stop start " ] ||
        { echo "exit $rc, kiosk: $(tr '\n' ' ' < "$KS/box2/kiosk" 2>/dev/null)"; cat "$KS/out.txt"; return 1; }
}
check "update-box overlay fails, and says so, when the box rejects the update" overlay_apply_failure_shows
check "a Total Replay update that fails with the kiosk stopped starts it again" totalreplay_failure_restarts_kiosk
overlay_short_answer() {
    # A box that answers for no file isn't "up to date".
    rc=0; FAKE_SHORT=1 kfake2 overlay --check fake-box > "$KS/out.txt" 2>&1 || rc=$?
    [ $rc = 1 ] && grep -q 'answered for 0 of the' "$KS/out.txt" || { echo "exit $rc"; cat "$KS/out.txt"; return 1; }
}
check "update-box overlay --check doesn't call a box that answered for no file up to date" overlay_short_answer

# The kiosk's session needs the fallback patch in linapple, or the keypad is no
# joystick: overlay waits for update-box linapple, and rollback warns.
overlay_waits_for_linapple() {
    for p in '' 'linapple-keypad-enter.patch:0123456789ab'; do
        rc=0; FAKE_PATCHES=$p kfake2 overlay fake-box > "$KS/out.txt" 2>&1 || rc=$?
        [ $rc = 1 ] && grep -q 'nothing changed: .*Run tools/update-box linapple first' "$KS/out.txt" &&
            ! grep -q 'applying failed' "$KS/out.txt" || { echo "patches '$p', exit $rc"; cat "$KS/out.txt"; return 1; }
        FAKE_PATCHES=$p kfake2 overlay --check fake-box > "$KS/out.txt" 2>&1 &&
            grep -q -e '-> tools/update-box linapple, then tools/update-box overlay' "$KS/out.txt" || { cat "$KS/out.txt"; return 1; }
    done
    kfake2 overlay --check fake-box > "$KS/out.txt" 2>&1 && grep -qx '  -> tools/update-box overlay' "$KS/out.txt" || { cat "$KS/out.txt"; return 1; }
}
rollback_warns_about_keypad() {
    w="the keypad isn't the joystick"
    FAKE_PATCHES='' FAKE_NEW_SESSION=1 kfake2 rollback fake-box > "$KS/out.txt" 2>&1 &&
        grep -q "$w" "$KS/out.txt" && [ -f "$KS/box2/linapple" ] || { echo "no warning:"; cat "$KS/out.txt"; return 1; }
    # Not with the older session, nor when the linapple put back has the patch.
    FAKE_PATCHES='' kfake2 rollback fake-box > "$KS/out.txt" 2>&1 && ! grep -q "$w" "$KS/out.txt" &&
        FAKE_NEW_SESSION=1 kfake2 rollback fake-box > "$KS/out.txt" 2>&1 && ! grep -q "$w" "$KS/out.txt" ||
        { echo "a warning without cause, or a failure:"; cat "$KS/out.txt"; return 1; }
}
check "update-box overlay changes nothing while the box's linapple lacks the patch the session needs" overlay_waits_for_linapple
check "update-box rollback warns when it leaves the keypad without its joystick setting" rollback_warns_about_keypad

# The release file's lines that a rollback puts back: only its own.
release_merge_only_own() {
    printf 'APPLEREPLAY_TREE=abc\nLINAPPLE_REF=new\nLINAPPLE_UPDATED="x"\nKERNEL=B\nPACKAGES_UPDATED="later"\n' > "$KS/release"
    printf 'APPLEREPLAY_TREE=abc\nLINAPPLE_REF=old\nKERNEL=A\n' > "$KS/saved"
    RELEASE=$KS/release "$KT" release-merge "$KS/saved" '^LINAPPLE_' || return 1
    want='APPLEREPLAY_TREE=abc
KERNEL=B
PACKAGES_UPDATED="later"
LINAPPLE_REF=old'
    [ "$(cat "$KS/release")" = "$want" ] || { cat "$KS/release"; return 1; }
}
check "a rollback's release-merge puts back only its own lines (here linapple's)" release_merge_only_own

# tools/update-box wifi against a third fake box, typed at a real terminal
# (script(1) gives it one): the name and password go to the box exactly as
# typed, spaces at either end included; the restart that follows is scheduled
# detached (it may cut the SSH session on a box reached over Wi-Fi); and a
# wifi.txt on the boot partition is pointed out before anything is set.
cat > "$KS/fake-ssh3" <<'FAKE'
#!/bin/sh
shift   # the host
S=$FAKE_BOX
case "$*" in
*'applereplay-wifi status'*)
    echo "network from: ssh"
    echo "wifi.txt on the boot partition: ${FAKE_WIFITXT:-no}" ;;
*'applereplay-wifi set'*) cat > "$S/set-input" ;;
*'applereplay-wifi unset'*) : > "$S/unset" ;;
*'systemd-run'*) echo "$*" >> "$S/later" ;;
*'systemctl restart applereplay-wifi'*) echo "restarted in the session: $*" >> "$S/later" ;;
*) : ;;
esac
FAKE
chmod +x "$KS/fake-ssh3"
kfake3() {  # kfake3 ARGS: update-box against the third fake box
    rm -rf "${KS:?}/box3" && mkdir -p "$KS/box3"
    FAKE_BOX=$KS/box3 UPDATE_BOX_SSH=$KS/fake-ssh3 UPDATE_BOX_POLL=0.05 UPDATE_BOX_SETTLE=0 "$U" "$@"
}
wifi_set_as_typed() {
    command -v script > /dev/null || { echo "no script(1) here (util-linux)"; return 1; }
    rm -rf "${KS:?}/box3" && mkdir -p "$KS/box3"
    printf ' My Net \n pa ss  word \n' | FAKE_BOX=$KS/box3 UPDATE_BOX_SSH=$KS/fake-ssh3 UPDATE_BOX_POLL=0.05 \
        UPDATE_BOX_SETTLE=0 script -qec "'$U' wifi fake-box" /dev/null > "$KS/out.txt" 2>&1
    want=$(printf 'ssid= My Net \npassword= pa ss  word ')
    [ "$(cat "$KS/box3/set-input" 2>/dev/null)" = "$want" ] ||
        { echo "the box got:"; cat -A "$KS/box3/set-input" 2>/dev/null; tail -5 "$KS/out.txt"; return 1; }
    grep -q 'systemd-run .*systemctl restart applereplay-wifi' "$KS/box3/later" &&
        ! grep -q 'restarted in the session' "$KS/box3/later" ||
        { echo "the restart wasn't detached:"; cat "$KS/box3/later" 2>/dev/null; return 1; }
}
wifi_txt_is_pointed_out() {
    FAKE_WIFITXT='yes (it wins over SSH)' kfake3 wifi --off fake-box > "$KS/out.txt" 2>&1 || { cat "$KS/out.txt"; return 1; }
    grep -q 'has a wifi.txt on its boot partition, which wins' "$KS/out.txt" && [ -e "$KS/box3/unset" ] &&
        grep -q 'systemd-run .*restart applereplay-wifi' "$KS/box3/later" || { cat "$KS/out.txt"; return 1; }
    kfake3 wifi --off fake-box > "$KS/out.txt" 2>&1 && ! grep -q 'wins' "$KS/out.txt" ||
        { echo "warned with no wifi.txt:"; cat "$KS/out.txt"; return 1; }
}
check "update-box wifi sends the name and password exactly as typed (spaces kept) and restarts Wi-Fi detached" wifi_set_as_typed
check "update-box wifi points out a wifi.txt on the boot partition, which wins over it" wifi_txt_is_pointed_out

# update-box-overlay's actions on a rollback, in the same kind of sandbox as
# the guard below, with a systemctl that logs what it's asked: rolling back
# the update that added applereplay-wifi.service (its file deleted again)
# disables it and asks for a stop, instead of restarting a unit that no
# longer exists (which aborted the rollback); a rollback that brings back an
# older version of it asks for a restart. Neither is done in the session.
overlay_rollback_wifi() {  # overlay_rollback_wifi absent|older
    G=$KS/rb
    rm -rf "${KS:?}/rb" && mkdir -p "$G/etc/systemd/system" "$G/lib/previous-overlay/etc/systemd/system" "$G/bin"
    printf '#!/bin/sh\necho "systemctl $*" >> /usr/local/lib/totalreplay/calls\ncase "$1" in is-active) exit 0 ;; esac\n' > "$G/bin/systemctl"
    printf '#!/bin/sh\nexit 0\n' > "$G/bin/nft"; printf '#!/bin/sh\nexit 0\n' > "$G/bin/udevadm"
    chmod +x "$G/bin/"*
    echo /etc/systemd/system/applereplay-wifi.service > "$G/lib/previous-overlay/kept"
    if [ "$1" = absent ]; then
        echo /etc/systemd/system/applereplay-wifi.service > "$G/lib/previous-overlay/absent"
        echo new > "$G/etc/systemd/system/applereplay-wifi.service"
    else
        echo old > "$G/lib/previous-overlay/etc/systemd/system/applereplay-wifi.service"
        echo new > "$G/etc/systemd/system/applereplay-wifi.service"
    fi
    printf 'daemon-reload /etc/systemd/system/applereplay-wifi.service\nenable:applereplay-wifi /etc/systemd/system/applereplay-wifi.service\nservice:applereplay-wifi /etc/systemd/system/applereplay-wifi.service\n' > "$G/lib/previous-overlay/plan"
    bwrap --unshare-all --die-with-parent --ro-bind /usr /usr --symlink usr/bin /bin --symlink usr/sbin /sbin \
        --symlink usr/lib /lib --symlink usr/lib64 /lib64 --proc /proc --dev /dev --tmpfs /tmp \
        --bind "$G/etc" /etc --tmpfs /usr/local --bind "$G/lib" /usr/local/lib/totalreplay \
        --ro-bind "$G/bin" /fakebin --ro-bind "$PROJECT/tools/update-box-overlay" /t/update-box-overlay \
        --setenv PATH /fakebin:/usr/bin:/usr/sbin /bin/sh /t/update-box-overlay rollback > "$G/out" 2>&1
}
overlay_rollback_cases() {
    overlay_rollback_wifi absent || { echo "rollback (unit removed) failed:"; cat "$KS/rb/out"; return 1; }
    grep -qx 'rolled back' "$KS/rb/out" && grep -qx 'LATER stop applereplay-wifi' "$KS/rb/out" &&
        grep -q 'systemctl disable -q applereplay-wifi' "$KS/rb/lib/calls" &&
        ! grep -qE 'systemctl (restart|start|stop) applereplay-wifi' "$KS/rb/lib/calls" &&
        [ ! -e "$KS/rb/etc/systemd/system/applereplay-wifi.service" ] ||
        { echo "unit removed:"; cat "$KS/rb/out" "$KS/rb/lib/calls"; return 1; }
    overlay_rollback_wifi older || { echo "rollback (older unit) failed:"; cat "$KS/rb/out"; return 1; }
    grep -qx 'LATER restart applereplay-wifi' "$KS/rb/out" && [ "$(grep -c '^LATER' "$KS/rb/out")" = 1 ] &&
        ! grep -qE 'systemctl (restart|start|stop) applereplay-wifi' "$KS/rb/lib/calls" &&
        [ "$(cat "$KS/rb/etc/systemd/system/applereplay-wifi.service")" = old ] ||
        { echo "older unit:"; cat "$KS/rb/out" "$KS/rb/lib/calls"; return 1; }
}
if command -v bwrap > /dev/null && bwrap --unshare-all --ro-bind / / true 2> /dev/null; then
    check "an overlay rollback stops a service it removes, restarts one it changes, once, and never in the SSH session" overlay_rollback_cases
else
    echo "  skip  the overlay rollback's service actions (needs bwrap with user namespaces)"
fi

# update-box-overlay's guard against SSH lock-out, run in a sandbox whose /etc
# and previous-overlay are scratch directories (and whose network is its own,
# so its nft and systemctl reach nothing): every SSH or firewall file the
# update touched goes back, including a drop-in the update added.
guard_undo() {  # guard_undo SCRIPT
    G=$KS/guard
    rm -rf "${KS:?}/guard" && mkdir -p "$G/etc/ssh/sshd_config.d" "$G/prev/etc/ssh/sshd_config.d"
    echo new > "$G/etc/ssh/sshd_config.d/totalreplay.conf"; echo old > "$G/prev/etc/ssh/sshd_config.d/totalreplay.conf"
    echo locks-you-out > "$G/etc/ssh/sshd_config.d/10-added.conf"
    echo new > "$G/etc/nftables.conf"; echo old > "$G/prev/etc/nftables.conf"
    echo untouched > "$G/etc/ssh/sshd_config.d/other.conf"
    printf '%s\n' /etc/ssh/sshd_config.d/totalreplay.conf /etc/ssh/sshd_config.d/10-added.conf /etc/nftables.conf > "$G/prev/kept"
    echo /etc/ssh/sshd_config.d/10-added.conf > "$G/prev/absent"
    bwrap --unshare-all --die-with-parent --ro-bind /usr /usr --symlink usr/bin /bin --symlink usr/sbin /sbin \
        --symlink usr/lib /lib --symlink usr/lib64 /lib64 --proc /proc --dev /dev --tmpfs /tmp \
        --bind "$G/etc" /etc --tmpfs /usr/local --dir /usr/local/lib/totalreplay \
        --bind "$G/prev" /usr/local/lib/totalreplay/previous-overlay \
        --ro-bind "$1" /t/update-box-overlay /bin/sh /t/update-box-overlay undo-guarded > /dev/null 2>&1
    got=$(cd "$G/etc" && for f in nftables.conf ssh/sshd_config.d/*; do printf '%s=%s ' "$f" "$(cat "$f")"; done)
    want="nftables.conf=old ssh/sshd_config.d/other.conf=untouched ssh/sshd_config.d/totalreplay.conf=old "
    [ "$got" = "$want" ] || { echo "after undo: $got"; echo "expected:   $want"; return 1; }
}
if command -v bwrap > /dev/null && bwrap --unshare-all --ro-bind / / true 2> /dev/null; then
    check "the overlay guard undoes every SSH and firewall file the update touched, added ones too" guard_undo "$PROJECT/tools/update-box-overlay"
else
    echo "  skip  the overlay guard's undo (needs bwrap with user namespaces)"
fi

# Power cuts. power/: cp, mv, rm and install that stop the tool dead at the
# CUT_AT-th of them, and a sync that only notes what every file under POWER_DIRS
# holds at that moment. power_lost then does the worst a real one may: a file
# whose contents were never synced comes back empty.
PW=$KS/power
mkdir -p "$PW"
for c in cp mv rm install; do
    cat > "$PW/$c" <<EOF
#!/bin/sh
n=\$((\$(cat "\$POWER/count") + 1)); echo \$n > "\$POWER/count"
[ \$n != "\${CUT_AT:-}" ] || { kill -9 \$PPID; exit 1; }
exec /usr/bin/$c "\$@"
EOF
done
cat > "$PW/sync" <<'EOF'
#!/bin/sh
# shellcheck disable=SC2086 # directories, split on purpose
find $POWER_DIRS -type f -exec sha256sum {} + | cut -d' ' -f1 >> "$POWER/synced"
EOF
chmod +x "$PW/"*
power_lost() { # DIR...
    find "$@" -type f | while read -r f; do
        grep -qxF "$(sha256sum < "$f" | cut -d' ' -f1)" "$POWER/synced" || : > "$f"
    done
}
power_on() { echo 0 > "$POWER/count"; : > "$POWER/synced"; POWER=$POWER POWER_DIRS="$*" "$PW/sync"; } # DIR...

# tools/update-box-linapple
LT=$PROJECT/tools/update-box-linapple
LS=$KS/linapple
ltool() { # [CUT_AT=N] ltool ARGS
    POWER=$LS/p POWER_DIRS="$LS/bin $LS/etc $LS/lib" PATH=$PW:$PATH BIN=$LS/bin PREV=$LS/lib/previous RELEASE=$LS/etc/release sh "$LT" "$@" 2>> "$LS/log"
}
lsetup() {
    rm -rf "${LS:?}"; mkdir -p "$LS/bin" "$LS/etc" "$LS/lib" "$LS/new" "$LS/p"
    echo old2 > "$LS/bin/linapple-sdl2"; echo old1 > "$LS/bin/linapple-sdl1"
    printf 'KERNEL=k\nLINAPPLE_REF=old\n' > "$LS/etc/release"
    echo new2 > "$LS/new/linapple-sdl2"; echo new1 > "$LS/new/linapple-sdl1"
    printf 'LINAPPLE_REF=new\nLINAPPLE_UPDATED="now"\n' > "$LS/new/release-linapple"
    POWER=$LS/p; power_on "$LS/bin" "$LS/etc" "$LS/lib"
}
lhas() { echo "$(cat "$LS/bin/linapple-sdl2") $(cat "$LS/bin/linapple-sdl1") $(tr '\n' ' ' < "$LS/etc/release")"; }
LOLD="old2 old1 KERNEL=k LINAPPLE_REF=old " LNEW='new2 new1 KERNEL=k LINAPPLE_REF=new LINAPPLE_UPDATED="now" '
lwhole() {
    case "$(cat "$LS/bin/linapple-sdl2")$(cat "$LS/bin/linapple-sdl1")" in old2old1 | new2old1 | old2new1 | new2new1) ;; *) false ;; esac &&
        case "$(tr '\n' ' ' < "$LS/etc/release")" in "KERNEL=k LINAPPLE_REF=old " | 'KERNEL=k LINAPPLE_REF=new LINAPPLE_UPDATED="now" ') ;; *) false ;; esac
}
linapple_swap() {
    lsetup; ltool install "$LS/new" && [ "$(lhas)" = "$LNEW" ] && ltool rollback && [ "$(lhas)" = "$LOLD" ] && ! ltool rollback &&
        rm "$LS/new/linapple-sdl1" && ltool install "$LS/new" && [ "$(lhas)" = "${LNEW%%new1*}old1${LNEW#*new1}" ] && ltool rollback && [ "$(lhas)" = "$LOLD" ] || { lhas; cat "$LS/log"; return 1; }
}
linapple_power_cut() {
    for op in install rollback; do
        i=0
        while i=$((i + 1)); [ $i -lt 40 ]; do
            for next in again back; do
                lsetup
                if [ $op = install ]; then set -- install "$LS/new"; else ltool install "$LS/new" || return 1; set -- rollback; fi
                echo 0 > "$LS/p/count"
                if CUT_AT=$i ltool "$@"; then
                    power_lost "$LS/bin" "$LS/etc" "$LS/lib"
                    if [ $op = install ]; then [ "$(lhas)" = "$LNEW" ] && ltool rollback; fi && [ "$(lhas)" = "$LOLD" ] || { echo "not synced at the end of $op: $(lhas)"; return 1; }
                    [ $i -gt 5 ] || { echo "only $i steps"; return 1; }
                    break 2
                fi
                power_lost "$LS/bin" "$LS/etc" "$LS/lib"
                lwhole || { echo "$op cut at step $i left: $(lhas)"; return 1; }
                left=$(lhas)
                if [ $next = again ]; then
                    ltool install "$LS/new" && [ "$(lhas)" = "$LNEW" ] || { echo "installing after $op cut at step $i: $(lhas)"; return 1; }
                    [ $op = rollback ] || { ltool rollback && [ "$(lhas)" = "$LOLD" ]; } || { echo "rollback after install, cut at step $i, run again: $(lhas)"; return 1; }
                elif [ "$left" != "$LOLD" ]; then
                    ltool rollback && [ "$(lhas)" = "$LOLD" ] || { echo "rollback after $op cut at step $i: $(lhas)"; return 1; }
                fi
            done
        done
    done
}
check "update-box-linapple puts in both binaries and its own release lines, or the PC's one, and back" linapple_swap
check "a power cut at any step of a linapple update or rollback leaves whole files, and either can run again" linapple_power_cut

# tools/update-box-overlay, in a sandbox as above, as root there.
OS=$KS/ov
ovl() {
    bwrap --unshare-all --uid 0 --gid 0 --die-with-parent --ro-bind /usr /usr --symlink usr/bin /bin --symlink usr/sbin /sbin \
        --symlink usr/lib /lib --symlink usr/lib64 /lib64 --proc /proc --dev /dev --tmpfs /tmp \
        --bind "$OS/etc" /etc --tmpfs /usr/local --bind "$OS/lib" /usr/local/lib/totalreplay --bind "$OS/new" /new --bind "$OS/p" /p \
        --ro-bind "$OS/bin" /fakebin --ro-bind "$PW" /power --ro-bind "$PROJECT/tools/update-box-overlay" /t/update-box-overlay \
        --setenv POWER /p --setenv POWER_DIRS "/etc /usr/local/lib/totalreplay" --setenv CUT_AT "${CUT_AT:-}" \
        --setenv PATH /power:/fakebin:/usr/bin:/usr/sbin /bin/sh /t/update-box-overlay "$@" >> "$OS/log" 2>&1
}
ovsetup() {
    rm -rf "${OS:?}"; mkdir -p "$OS/etc/x" "$OS/lib" "$OS/new/files/etc/x" "$OS/new/files/etc/y" "$OS/bin" "$OS/p"
    printf '#!/bin/sh\nexit 0\n' > "$OS/bin/systemctl"; cp "$OS/bin/systemctl" "$OS/bin/udevadm"; chmod +x "$OS/bin/"*
    echo "root:x:0:0::/:/bin/sh" > "$OS/etc/passwd"; echo "root:x:0:" > "$OS/etc/group"
    for f in a b; do echo old-$f > "$OS/etc/x/$f"; echo new-$f > "$OS/new/files/etc/x/$f"; done
    echo old-gone > "$OS/etc/x/gone"; echo new-c > "$OS/new/files/etc/y/c"
    echo KERNEL=k > "$OS/etc/applereplay-release"; echo old-manifest > "$OS/lib/overlay.sha256"
    printf '/etc/x/a\n/etc/x/b\n/etc/y/c\n' > "$OS/new/install"; echo /etc/x/gone > "$OS/new/removed"
    sed 's/^/nextboot /' "$OS/new/install" > "$OS/new/plan"; echo new-manifest > "$OS/new/manifest"; echo now > "$OS/new/stamp"
    POWER=$OS/p; power_on "$OS/etc" "$OS/lib"
}
ovhas() { for f in x/a x/b x/gone y/c applereplay-release; do printf '%s;' "$(cat "$OS/etc/$f" 2>/dev/null | tr '\n' ' ')"; done; cat "$OS/lib/overlay.sha256"; }
# A rollback leaves the release file's line to update-box (release-merge).
OBACK='old-a ;old-b ;old-gone ;;KERNEL=k ;old-manifest'
ONEW='new-a ;new-b ;;new-c ;KERNEL=k OVERLAY_UPDATED="now" ;new-manifest'
ovback() { [ "$(ovhas | sed 's/ OVERLAY_UPDATED="now"//')" = "$OBACK" ]; }
overlay_swap() {
    ovsetup; ovl apply /new && [ "$(ovhas)" = "$ONEW" ] && [ ! -e "$OS/lib/overlay-new" ] && ovl rollback && ovback && ! ovl rollback || { ovhas; cat "$OS/log"; return 1; }
}
overlay_power_cut() {
    for op in apply rollback; do
        i=0
        while i=$((i + 1)); [ $i -lt 80 ]; do
            for next in again back; do
                ovsetup
                if [ $op = apply ]; then set -- apply /new; else ovl apply /new || return 1; set -- rollback; fi
                echo 0 > "$OS/p/count"
                if CUT_AT=$i ovl "$@"; then
                    power_lost "$OS/etc" "$OS/lib"
                    if [ $op = apply ]; then [ "$(ovhas)" = "$ONEW" ] && ovl rollback; fi && ovback || { echo "not synced at the end of $op: $(ovhas)"; return 1; }
                    [ $i -gt 8 ] || { echo "only $i steps"; return 1; }
                    break 2
                fi
                power_lost "$OS/etc" "$OS/lib"
                left=$(ovhas)
                echo "$left" | grep -qxE '(old|new)-a ;(old|new)-b ;(old-gone )?;(new-c )?;KERNEL=k (OVERLAY_UPDATED="now" )?;(old|new)-manifest' || { echo "$op cut at step $i left: $left"; return 1; }
                if [ $next = again ]; then
                    ovl apply /new && [ "$(ovhas)" = "$ONEW" ] || { echo "apply after $op cut at step $i: $(ovhas)"; tail -5 "$OS/log"; return 1; }
                    [ $op = rollback ] || { ovl rollback && ovback; } || { echo "rollback after apply, cut at step $i, run again: $(ovhas)"; return 1; }
                elif ! ovback; then
                    ovl rollback && ovback || { echo "rollback after $op cut at step $i: $(ovhas)"; tail -5 "$OS/log"; return 1; }
                fi
            done
        done
    done
}
if command -v bwrap > /dev/null && bwrap --unshare-all --ro-bind / / true 2> /dev/null; then
    check "update-box-overlay installs, deletes and rolls back" overlay_swap
    check "a power cut at any step of an overlay update or rollback leaves whole files, and either can run again" overlay_power_cut
else
    echo "  skip  the overlay's power cuts (needs bwrap with user namespaces)"
fi

# tools/update-box-kernel the same way: this is what notices a missing sync.
kpower() { POWER=$KS/kp POWER_DIRS=$KS/boot PATH=$PW:$PATH BOOT=$KS/boot MOUNT=0 "$KT" "$@" 2>> "$KS/err"; }
kernel_power_cut() {
    mkdir -p "$KS/kp"
    for op in install rollback; do
        i=0
        while i=$((i + 1)); [ $i -lt 40 ]; do
            kswap_setup; POWER=$KS/kp; power_on "$KS/boot"
            set -- install "$KS/new" "$(sha256sum < "$KS/new/mach_kernel" | cut -d' ' -f1)" "$(sha256sum < "$KS/new/com.apple.Boot.plist" | cut -d' ' -f1)"
            [ $op = install ] || { kpower "$@" && set -- rollback; } || return 1
            echo 0 > "$KS/kp/count"
            if CUT_AT=$i kpower "$@"; then
                power_lost "$KS/boot"
                if [ $op = install ]; then kexpect "$NEW_PREV"; else kexpect "$OLD"; fi || return 1
                break
            fi
            power_lost "$KS/boot"
            klive || { echo "$op cut at step $i"; return 1; }
            left=$(kstate)
            if [ -e "$KS/boot/update-box-kernel.swap" ] || [ $op = rollback ]; then
                [ "$left" = "$OLD" ] || { kswap rollback && kexpect "$OLD"; } || { echo "rollback after $op cut at step $i, which left: $left"; return 1; }
            fi
        done
    done
}
check "a power cut at any step of a kernel update or rollback: only synced files count, and rollback still works" kernel_power_cut
check "LINAPPLE_REF in the environment overrides the pin, as for build.sh" sh -c "
    LINAPPLE_REF=0123456789 '$PROJECT/env/linapple-src' describe | grep -qx 'LINAPPLE_REF=0123456789'"

if [ "${TEST_BOX:-}" = 1 ]; then
    # On Debian it compares linapple; on the Buildroot system, which is updated
    # whole, it says which system runs and whether out/ has another.
    check "update-box status reads the box and says whether it is up to date" sh -c "
        '$U' status '$BOX_HOST' > '$SCRATCH/status.txt' 2>&1 &&
        if grep -q '^box: runs system [ab]: ' '$SCRATCH/status.txt'; then
            grep -qE '^system: up to date|^  -> tools/update-box system ' '$SCRATCH/status.txt'
        else
            grep -qE '^linapple: (up to date|OUT OF DATE)' '$SCRATCH/status.txt'
        fi ||
        { cat '$SCRATCH/status.txt'; exit 1; }"
fi

# update-box pad: says what is missing, and passes on how the search went.
pad_cases() {
    d=$SCRATCH/pad; rm -rf "$d"; mkdir -p "$d/out"
    cat > "$d/ssh" <<'FAKE'
#!/bin/sh
echo "$*" >> "$PLOG"
case "$*" in
*"test -x $PMISSING"*) exit 1 ;;
*"applereplay-pad-pair now"*) echo "AA: paired and connected"; exit "$PRC" ;;
esac
FAKE
    chmod +x "$d/ssh"
    try() { # MISSING RC: update-box pad's exit status, its output in out.txt
        : > "$d/log"; rc=0
        PLOG=$d/log PMISSING=$1 PRC=$2 UPDATE_BOX_SSH=$d/ssh UPDATE_BOX_OUT=$d/out "$U" pad fake-box > "$d/out.txt" 2>&1 || rc=$?
    }
    try /none 0; [ $rc = 0 ] && grep -q 'paired and connected' "$d/out.txt" || { cat "$d/out.txt"; return 1; }
    try /none 1; [ $rc = 1 ] && grep -q 'no controller paired' "$d/out.txt" || { cat "$d/out.txt"; return 1; }
    try /usr/bin/bluetoothctl 0; [ $rc = 1 ] && grep -q "no Bluetooth programs" "$d/out.txt" && ! grep -q 'pad-pair now' "$d/log" || { cat "$d/out.txt"; return 1; }
    try /usr/local/sbin/applereplay-pad-pair 0; [ $rc = 1 ] && grep -q "can't pair controllers yet" "$d/out.txt" && ! grep -q 'pad-pair now' "$d/log"
}
check "update-box pad starts a search on the box, and says what is missing or that none was found" pad_cases

# env/box-key, on throwaway keys and a private ssh-agent: a key without a
# passphrase passes; one with a passphrase fails with the ssh-add line until
# the agent holds it, then passes.
box_key_cases() {
    command -v ssh-agent > /dev/null || { echo "no ssh-agent"; return 1; }
    K=$SCRATCH/box-key
    rm -rf "${SCRATCH:?}/box-key" && mkdir -p "$K"
    ssh-keygen -q -t ed25519 -N '' -C test -f "$K/plain" &&
        ssh-keygen -q -t ed25519 -N 'correct horse' -C test -f "$K/locked" || return 1
    BOX_KEY=$K/plain SSH_AUTH_SOCK=/nonexistent "$PROJECT/env/box-key" || { echo "a key without a passphrase failed"; return 1; }
    if BOX_KEY=$K/locked SSH_AUTH_SOCK=/nonexistent "$PROJECT/env/box-key" 2> "$K/err"; then
        echo "a locked key passed with no agent"; return 1
    fi
    grep -q "ssh-add -t 12h $K/locked" "$K/err" || { cat "$K/err"; return 1; }
    printf '#!/bin/sh\necho "correct horse"\n' > "$K/askpass" && chmod +x "$K/askpass"
    eval "$(ssh-agent -s -a "$K/agent.sock")" > /dev/null || return 1
    rc=0
    SSH_ASKPASS=$K/askpass SSH_ASKPASS_REQUIRE=force ssh-add "$K/locked" < /dev/null > /dev/null 2>&1 || rc=$?
    [ $rc = 0 ] && BOX_KEY=$K/locked "$PROJECT/env/box-key" || { echo "the locked key in the agent failed (ssh-add $rc)"; rc=1; }
    ssh-agent -k > /dev/null 2>&1
    return $rc
}
check "env/box-key passes a key without a passphrase, and a locked one only once ssh-agent holds it" box_key_cases

# tools/package-swaps, checked on the build host before the box is touched: a
# list naming anything but Debian packages the recorded image ships is refused
# whole, and the fake box (which logs every call) must never hear of it.
SWT=$SCRATCH/swaps
mkdir -p "$SWT"
cat > "$SWT/fake-ssh" <<'FAKE'
#!/bin/sh
echo "$*" >> "$SWT_LOG"
FAKE
chmod +x "$SWT/fake-ssh"
printf 'Package: dhcpcd-base\nVersion: 1\n\nPackage: ifupdown\nVersion: 1\n' > "$SWT/status"
swaps_refuse() {  # swaps_refuse LIST-LINE MESSAGE
    printf '# a comment\n\n%s\n' "$1" > "$SWT/list"; : > "$SWT/log"
    rc=0; SWT_LOG=$SWT/log UPDATE_BOX_SSH=$SWT/fake-ssh UPDATE_BOX_SWAPS=$SWT/list UPDATE_BOX_STATUS=$SWT/status \
        UPDATE_BOX_OUT=$SWT/out "$U" packages --check fake-box > "$SWT/out.txt" 2>&1 || rc=$?
    [ $rc = 1 ] && grep -qF "$2" "$SWT/out.txt" && [ ! -s "$SWT/log" ] ||
        { echo "for \"$1\": exit $rc, box calls: $(wc -l < "$SWT/log")"; cat "$SWT/out.txt"; return 1; }
}
swaps_list_checks() {
    swaps_refuse 'isc-dhcp-client ../evil.deb' 'not a Debian package name: ../evil.deb' &&
        swaps_refuse 'isc-dhcp-client http://example.org/x.deb' 'not a Debian package name' &&
        swaps_refuse '-oAPT::Get::AllowUnauthenticated=1 dhcpcd-base' 'not a Debian package name' &&
        swaps_refuse 'isc-dhcp-client Dhcpcd-base' 'not a Debian package name: Dhcpcd-base' &&
        swaps_refuse 'isc-dhcp-client evil-dhcp' "evil-dhcp isn't in the recorded image" &&
        swaps_refuse 'isc-dhcp-client dhcpcd.base' "dhcpcd.base isn't in the recorded image" &&
        swaps_refuse 'ifupdown dhcpcd-base' 'ifupdown is still in the recorded image' &&
        swaps_refuse '+ evil-dhcp' "evil-dhcp isn't in the recorded image" && swaps_refuse '+ ../x.deb' 'not a Debian package name' &&
        swaps_refuse 'isc-dhcp-client +' 'not a Debian package name: +' && swaps_refuse '+ +' 'not a Debian package name: +' &&
        swaps_refuse 'isc-dhcp-client dhcpcd-base extra' 'one OLD NEW pair (or + NEW) per line' &&
        swaps_refuse 'isc-dhcp-client' 'one OLD NEW pair (or + NEW) per line'
}
check "update-box packages refuses a swap list with anything but Debian package names the recorded image ships, before reaching the box" swaps_list_checks
check "the repo's tools/package-swaps passes those checks" sh -c "
    grep -vE '^[[:space:]]*(#|\$)' '$PROJECT/tools/package-swaps' | while read -r old new; do
        grep -qxF \"Package: \$new\" '$PROJECT/docs/image-packages.status' && ! grep -qxF \"Package: \$old\" '$PROJECT/docs/image-packages.status' || exit 1
    done"

# tools/update-box-swap on the box, with fake apt-config, apt-get, dpkg and
# dpkg-query: a package is installed when $SWT/inst/NAME exists.
SB=$PROJECT/tools/update-box-swap
mkdir -p "$SWT/bin"
cat > "$SWT/bin/apt-config" <<'EOF'
#!/bin/sh
[ -z "${FAKE_APTCONF_FAIL:-}" ] || exit 100
printf 'APT "";\nAcquire::AllowInsecureRepositories "0";\n%s\n' "${FAKE_APTCONF:-}"
EOF
cat > "$SWT/bin/dpkg-query" <<'EOF'
#!/bin/sh
eval "p=\${$#}"
case "$*" in *Conffiles*) [ "$p" != isc-dhcp-client ] || printf '%s' "${FAKE_CONFFILES:-}"; exit 0 ;; esac
[ -e "$SWT/inst/$p" ] && printf 'install ok installed' || printf 'unknown ok not-installed'
EOF
cat > "$SWT/bin/dpkg" <<'EOF'
#!/bin/sh
case $1 in
-S) echo "${FAKE_KEYOWNER:-debian-archive-keyring}: $2" ;;
--verify) [ "${FAKE_VERIFY_FAIL:-}" != "$2" ] || { echo "dpkg: package '$2' is not installed" >&2; exit 1; }
    case $2 in debian-archive-keyring) printf '%s' "${FAKE_KEYVERIFY:-}" ;; *) printf '%s' "${FAKE_VERIFY:-}" ;; esac ;;
esac
EOF
cat > "$SWT/bin/apt-get" <<'EOF'
#!/bin/sh
echo "apt-get $*" >> "$SWT_LOG"
eval "p=\${$#}"
case "$*" in
'-s -q autoremove --purge') if [ -e "$SWT/inst/isc-dhcp-client" ]; then o=${FAKE_ORPHANS_BEFORE:-}; else o=${FAKE_ORPHANS_AFTER:-}; fi
    for n in $o; do [ ! -e "$SWT/inst/$n" ] || echo "Purg $n [1]"; done ;;
'-s purge '*) echo "Purg $p [1]"; [ -z "${FAKE_ALSO:-}" ] || echo "Remv $FAKE_ALSO [1]" ;;
'-s -q --no-install-recommends install '*) [ -z "${FAKE_NOTHING:-}" ] || exit 0; echo "Inst $p (1 Debian:12/stable [i386])"; [ -z "${FAKE_DEPS:-}" ] || echo "Inst $FAKE_DEPS (1 Debian:12/stable [i386])"; [ -z "${FAKE_REMOVES:-}" ] || echo "Remv $FAKE_REMOVES [1]" ;;
*' install '*) [ "${APT_FAIL:-}" != install ] || { echo "E: broken (test)"; exit 100; }; : > "$SWT/inst/$p" ;;
*' purge '*) rm -f "$SWT/inst/$p"; [ -z "${FAKE_CONFFILES:-}" ] || rm -f $(echo "$FAKE_CONFFILES" | awk '{ print $1 }') ;;
esac
EOF
chmod +x "$SWT/bin/"*
swfresh() {  # a box with isc-dhcp-client, Debian's sources and keys
    rm -rf "${SWT:?}/inst" "${SWT:?}/etc" "${SWT:?}/mark" && mkdir -p "$SWT/inst" "$SWT/etc/sources.list.d" "$SWT/etc/trusted.gpg.d"
    : > "$SWT/inst/isc-dhcp-client"; : > "$SWT/log"; printf 'dhcpcd-base\nlibc6\n' > "$SWT/image"
    printf '# a comment\ndeb http://deb.debian.org/debian bookworm main\ndeb http://security.debian.org/debian-security bookworm-security main\n' > "$SWT/etc/sources.list"
    : > "$SWT/etc/trusted.gpg.d/debian-archive-bookworm-stable.asc"
}
swrun() { export SWT; SWT_LOG=$SWT/log APT_ETC=$SWT/etc SWAP_MARK=$SWT/mark OVERLAY_MANIFEST=$SWT/manifest PATH=$SWT/bin:$PATH "$SB" "$@"; }
swap_trust_checks() {
    swfresh && swrun trust || { echo "Debian's own setup refused"; return 1; }
    for bad in 'deb [trusted=yes] http://deb.debian.org/debian bookworm main' \
        'deb [signed-by=/tmp/k.gpg] http://deb.debian.org/debian bookworm main' \
        'deb http://evil.example.org/debian bookworm main' \
        'deb https://deb.debian.org.evil.example/debian bookworm main' \
        'deb file:///srv/repo bookworm main' \
        'deb mirror+file:///etc/apt/mirrors.txt bookworm main' \
        'deb [arch=i386] cdrom:[Debian]/ bookworm main'; do
        swfresh && echo "$bad" > "$SWT/etc/sources.list.d/x.list"
        ! swrun trust 2>/dev/null || { echo "accepted: $bad"; return 1; }
    done
    swfresh && printf 'Types: deb\nURIs: http://deb.debian.org/debian\nTrusted: yes\n' > "$SWT/etc/sources.list.d/x.sources"
    ! swrun trust 2>/dev/null || { echo "accepted a deb822 Trusted: yes"; return 1; }
    swfresh && : > "$SWT/etc/trusted.gpg" && ! swrun trust 2>/dev/null || { echo "accepted /etc/apt/trusted.gpg"; return 1; }
    swfresh && ! FAKE_KEYOWNER=evil-keys swrun trust 2>/dev/null || { echo "accepted a key from another package"; return 1; }
    swfresh && ! FAKE_KEYVERIFY='??5?????? /etc/apt/trusted.gpg.d/x.asc' swrun trust 2>/dev/null || { echo "accepted a changed keyring"; return 1; }
    swfresh && ! FAKE_APTCONF='APT::Get::AllowUnauthenticated "true";' swrun trust 2>/dev/null || { echo "accepted AllowUnauthenticated"; return 1; }
    swfresh && ! FAKE_APTCONF='Acquire::AllowInsecureRepositories "1";' swrun trust 2>/dev/null || { echo "accepted AllowInsecureRepositories"; return 1; }
    swfresh && printf 'Types: deb\nURIs: http://deb.debian.org/debian file:///srv/repo\nSuites: bookworm\n' > "$SWT/etc/sources.list.d/x.sources"
    ! swrun trust 2>/dev/null || { echo "accepted a deb822 file: URI"; return 1; }
    swfresh && printf 'Types: deb\nURIs: http://deb.debian.org/debian\nSuites: bookworm\n' > "$SWT/etc/sources.list.d/x.sources"
    swrun trust 2>/dev/null || { echo "refused a plain deb822 Debian source"; return 1; }
    swfresh && ! FAKE_APTCONF_FAIL=1 swrun trust 2>/dev/null || { echo "trusted though apt-config failed"; return 1; }
    # A second URI after a tab, or on a continuation line; apt told to read
    # its sources or keys from elsewhere.
    swfresh && printf 'Types: deb\nURIs: http://deb.debian.org/debian\tfile:///srv/repo\nSuites: bookworm\n' > "$SWT/etc/sources.list.d/x.sources"
    ! swrun trust 2>/dev/null || { echo "accepted a file: URI after a tab"; return 1; }
    swfresh && printf 'Types: deb\nURIs: http://deb.debian.org/debian\n file:///srv/repo\nSuites: bookworm\n' > "$SWT/etc/sources.list.d/x.sources"
    ! swrun trust 2>/dev/null || { echo "accepted a file: URI on a continuation line"; return 1; }
    for moved in 'Dir::Etc::SourceParts "/opt/src.d";' 'Dir::Etc::sourcelist "/opt/sources.list";' \
        'Dir::Etc::trusted "/opt/k.gpg";' 'Dir::Etc::TrustedParts "/opt/keys";' 'Dir::Etc "opt/apt";' 'Dir "/opt/";'; do
        swfresh && ! FAKE_APTCONF=$moved swrun trust 2>/dev/null || { echo "accepted: $moved"; return 1; }
    done
    swfresh && FAKE_APTCONF='Dir "/";
Dir::Etc "etc/apt/";
Dir::Etc::sourcelist "sources.list";
Dir::Etc::sourceparts "sources.list.d";
Dir::Etc::trusted "trusted.gpg";
Dir::Etc::trustedparts "trusted.gpg.d";' swrun trust 2>/dev/null || { echo "refused apt's own defaults"; return 1; }
    swfresh && ! FAKE_VERIFY_FAIL=debian-archive-keyring swrun trust 2>/dev/null || { echo "trusted though the keyring couldn't be verified"; return 1; }
}
check "update-box-swap trusts only Debian's mirrors and keys, with apt's signature checks on" swap_trust_checks
swap_apply_checks() {
    swfresh && swrun apply --image "$SWT/image" isc-dhcp-client dhcpcd-base > "$SWT/apply.txt" 2>&1 || { cat "$SWT/apply.txt"; return 1; }
    [ -e "$SWT/inst/dhcpcd-base" ] && [ ! -e "$SWT/inst/isc-dhcp-client" ] || { echo "not swapped"; cat "$SWT/log"; return 1; }
    grep -n ' install dhcpcd-base' "$SWT/log" | grep -q AllowUnauthenticated=false || { echo "install without forced signature checks"; return 1; }
    [ "$(grep -v ' -s ' "$SWT/log" | grep -n -e ' install ' -e ' -q purge ' | cut -d: -f1 | tr '\n' ' ')" = "1 2 " ] || { echo "not install, then purge:"; cat "$SWT/log"; return 1; }
    # A failed install, or files that don't match, leave the old client.
    swfresh && ! APT_FAIL=install swrun apply --image "$SWT/image" isc-dhcp-client dhcpcd-base > /dev/null 2>&1 && [ -e "$SWT/inst/isc-dhcp-client" ] ||
        { echo "old purged after a failed install"; return 1; }
    swfresh && ! FAKE_VERIFY='??5?????? /usr/sbin/dhcpcd' swrun apply --image "$SWT/image" isc-dhcp-client dhcpcd-base > /dev/null 2>&1 &&
        [ -e "$SWT/inst/isc-dhcp-client" ] || { echo "old purged though the new package's files don't match"; return 1; }
    swfresh && ! FAKE_VERIFY_FAIL=dhcpcd-base swrun apply --image "$SWT/image" isc-dhcp-client dhcpcd-base > /dev/null 2>&1 &&
        [ -e "$SWT/inst/isc-dhcp-client" ] || { echo "old purged though the new package couldn't be verified"; return 1; }
    # Our own dhcpcd.conf in place of Debian's is fine.
    swfresh && FAKE_VERIFY='??5?????? c /etc/dhcpcd.conf' swrun apply --image "$SWT/image" isc-dhcp-client dhcpcd-base > /dev/null 2>&1 ||
        { echo "refused over a changed config file"; return 1; }
    # A purge that would take another package along is refused before anything changes.
    swfresh && ! FAKE_ALSO=ifupdown swrun apply --image "$SWT/image" isc-dhcp-client dhcpcd-base > /dev/null 2>&1 &&
        ! grep -q ' install ' "$SWT/log" || { echo "went ahead though the purge would remove ifupdown"; return 1; }
    # apply checks apt's trust itself, before anything changes.
    swfresh && echo 'deb [trusted=yes] http://deb.debian.org/debian bookworm main' > "$SWT/etc/sources.list.d/x.list" &&
        ! swrun apply --image "$SWT/image" isc-dhcp-client dhcpcd-base > /dev/null 2>&1 && ! grep -q ' install ' "$SWT/log" ||
        { echo "apply went ahead with an untrusted source"; return 1; }
    # A name that isn't one, and a box without the old package.
    swfresh && ! swrun apply --image "$SWT/image" isc-dhcp-client ../x.deb > /dev/null 2>&1 && [ ! -s "$SWT/log" ] || { echo "took ../x.deb"; return 1; }
    swfresh && rm "$SWT/inst/isc-dhcp-client" && swrun apply --image "$SWT/image" isc-dhcp-client dhcpcd-base > /dev/null 2>&1 && [ ! -s "$SWT/log" ] ||
        { echo "acted on a box without the old package"; return 1; }
}
check "update-box-swap installs the new package with signatures checked, verifies it, then purges the old; any failure keeps the old" swap_apply_checks
swap_mark_checks() {
    # The reboot mark: left just before the purge, so it's there after a swap,
    # and not after one that failed before touching the old package.
    swfresh && ! swrun owed && swrun apply --image "$SWT/image" isc-dhcp-client dhcpcd-base > /dev/null 2>&1 && swrun owed ||
        { echo "no reboot mark after a swap"; return 1; }
    swfresh && ! APT_FAIL=install swrun apply --image "$SWT/image" isc-dhcp-client dhcpcd-base > /dev/null 2>&1 && ! swrun owed ||
        { echo "a reboot mark after a swap that never purged the old package"; return 1; }
}
swap_deps_checks() {
    # NEW may bring in only packages the recorded image has; and apply refuses
    # to run without that list.
    swfresh && FAKE_DEPS=libc6 swrun apply --image "$SWT/image" isc-dhcp-client dhcpcd-base > /dev/null 2>&1 &&
        [ -e "$SWT/inst/dhcpcd-base" ] || { echo "refused a dependency the image has"; return 1; }
    swfresh && ! FAKE_DEPS=evil-lib swrun apply --image "$SWT/image" isc-dhcp-client dhcpcd-base > "$SWT/deps.txt" 2>&1 &&
        grep -q 'bring in evil-lib' "$SWT/deps.txt" && [ -e "$SWT/inst/isc-dhcp-client" ] && [ ! -e "$SWT/inst/dhcpcd-base" ] ||
        { echo "installed though it brought in a package the image lacks:"; cat "$SWT/deps.txt"; return 1; }
    swfresh && ! swrun apply isc-dhcp-client dhcpcd-base > /dev/null 2>&1 && [ ! -s "$SWT/log" ] ||
        { echo "applied without the image's package list"; return 1; }
    # NEW already installed (apt has nothing to install): the swap goes on.
    swfresh && : > "$SWT/inst/dhcpcd-base" && FAKE_NOTHING=1 swrun apply --image "$SWT/image" isc-dhcp-client dhcpcd-base > "$SWT/deps.txt" 2>&1 &&
        [ ! -e "$SWT/inst/isc-dhcp-client" ] || { echo "refused because the new package was already installed:"; cat "$SWT/deps.txt"; return 1; }
}
check "update-box-swap installs nothing the recorded image lacks" swap_deps_checks
swap_orphan_checks() {
    # isc-dhcp-common, installed only for the old client, goes with it; an
    # orphan the recorded image has (libc6 here) stays, and so does one that
    # was orphaned before the swap.
    swfresh && : > "$SWT/inst/isc-dhcp-common" && : > "$SWT/inst/libc6" && : > "$SWT/inst/old-orphan" &&
        FAKE_ORPHANS_BEFORE=old-orphan FAKE_ORPHANS_AFTER='old-orphan isc-dhcp-common libc6' \
        swrun apply --image "$SWT/image" isc-dhcp-client dhcpcd-base > "$SWT/orph.txt" 2>&1 || { cat "$SWT/orph.txt"; return 1; }
    [ ! -e "$SWT/inst/isc-dhcp-common" ] || { echo "isc-dhcp-common left behind"; cat "$SWT/orph.txt"; return 1; }
    [ -e "$SWT/inst/libc6" ] || { echo "purged an orphan the recorded image has"; return 1; }
    [ -e "$SWT/inst/old-orphan" ] || { echo "purged a package orphaned before the swap"; return 1; }
}
check "update-box-swap purges what only the old package needed, and nothing the image has or was orphaned before" swap_orphan_checks
swap_add_checks() {
    # "+ NEW": installed with nothing purged and no reboot owed; pending only
    # while it isn't there; the same refusals as a swap.
    swfresh && [ "$(swrun pending + dhcpcd-base isc-dhcp-client dhcpcd-base)" = "+ dhcpcd-base
isc-dhcp-client dhcpcd-base" ] || { echo "not pending"; return 1; }
    swrun apply --image "$SWT/image" + dhcpcd-base > "$SWT/add.txt" 2>&1 && [ -e "$SWT/inst/dhcpcd-base" ] && [ -e "$SWT/inst/isc-dhcp-client" ] &&
        ! grep -q purge "$SWT/log" && grep ' install dhcpcd-base' "$SWT/log" | grep -q AllowUnauthenticated=false && ! swrun owed ||
        { echo "not just added:"; cat "$SWT/add.txt" "$SWT/log"; return 1; }
    [ -z "$(swrun pending + dhcpcd-base)" ] || { echo "still pending once installed"; return 1; }
    swfresh && ! FAKE_DEPS=evil-lib swrun apply --image "$SWT/image" + dhcpcd-base > /dev/null 2>&1 && [ ! -e "$SWT/inst/dhcpcd-base" ] ||
        { echo "added with a package the image lacks"; return 1; }
    swfresh && ! FAKE_REMOVES=ifupdown swrun apply --image "$SWT/image" + dhcpcd-base > /dev/null 2>&1 && [ ! -e "$SWT/inst/dhcpcd-base" ] ||
        { echo "added though it would remove ifupdown"; return 1; }
    swfresh && ! FAKE_VERIFY='??5?????? /usr/sbin/dhcpcd' swrun apply --image "$SWT/image" + dhcpcd-base > /dev/null 2>&1 ||
        { echo "added though its files don't match"; return 1; }
    [ ! -e "$SWT/inst/dhcpcd-base" ] || { echo "a package whose files don't match was left installed, so the next run would take it as done"; return 1; }
    swfresh && ! FAKE_VERIFY_FAIL=dhcpcd-base swrun apply --image "$SWT/image" + dhcpcd-base > /dev/null 2>&1 && [ ! -e "$SWT/inst/dhcpcd-base" ] ||
        { echo "a package that couldn't be verified was left installed"; return 1; }
    swfresh && ! swrun apply --image "$SWT/image" isc-dhcp-client + > /dev/null 2>&1 && [ ! -s "$SWT/log" ] || { echo "took + as NEW"; return 1; }
}
check "update-box-swap adds a package (+ NEW) under the same checks, purging nothing" swap_add_checks
check "update-box-swap marks a swap as needing a reboot until the box boots again" swap_mark_checks
swap_conffile_checks() {
    # The old package's config files, purged with it: the one the overlay ships
    # (its manifest's SHA-256) comes back, one edited since doesn't, and one
    # the overlay doesn't ship stays gone.
    swfresh && rm -rf "$SWT/root" && mkdir -p "$SWT/root/etc/dhcp" &&
        echo ours > "$SWT/root/etc/dhcp/dhclient.conf" && echo debian > "$SWT/root/etc/dhcp/other.conf" &&
        printf '%s  %s\n' "$(sha256sum < "$SWT/root/etc/dhcp/dhclient.conf" | cut -d' ' -f1)" "$SWT/root/etc/dhcp/dhclient.conf" > "$SWT/manifest" &&
        FAKE_CONFFILES=" $SWT/root/etc/dhcp/dhclient.conf 0123 
 $SWT/root/etc/dhcp/other.conf 4567 " swrun apply --image "$SWT/image" isc-dhcp-client dhcpcd-base > "$SWT/conf.txt" 2>&1 ||
        { cat "$SWT/conf.txt"; return 1; }
    [ "$(cat "$SWT/root/etc/dhcp/dhclient.conf" 2>/dev/null)" = ours ] || { echo "the overlay's dhclient.conf went with the purge"; return 1; }
    [ ! -e "$SWT/root/etc/dhcp/other.conf" ] || { echo "a config file the overlay doesn't ship came back"; return 1; }
    swfresh && echo edited > "$SWT/root/etc/dhcp/dhclient.conf" &&
        FAKE_CONFFILES=" $SWT/root/etc/dhcp/dhclient.conf 0123 " swrun apply --image "$SWT/image" isc-dhcp-client dhcpcd-base > /dev/null 2>&1 &&
        [ ! -e "$SWT/root/etc/dhcp/dhclient.conf" ] || { echo "an edited dhclient.conf was put back as the overlay's"; return 1; }
}
check "update-box-swap keeps the old package's config files the overlay ships, unchanged, across the purge" swap_conffile_checks

# update-box packages against a fake box with nothing to upgrade or swap: a
# reboot mark left by an earlier swap (a run that failed after it) gets the box
# rebooted, and without the mark nothing is.
cat > "$SWT/fake-box" <<'FAKE'
#!/bin/sh
shift
case "$*" in
*boot_id*) if [ -e "$FB/rebooted" ]; then echo new-boot; else echo old-boot; fi ;;
*'systemctl reboot'*) : > "$FB/rebooted" ;;
*'test -e /run/update-box-reboot-needed'*) [ -n "${FAKE_OWED:-}" ] && [ ! -e "$FB/rebooted" ] ;;
*'apt-mark hold'*) echo "kernel packages held: linux-image-686-pae" ;;
*'cat > '*) cat > /dev/null ;;
*'mountpoint -q /boot/atv'*) cat > /dev/null; cat "$UPDATE_BOX_OUT/test/update-box-overlay/manifest" ;;   # its overlay is the repo's
*'upgrade --with-new-pkgs >'*) [ -z "${FAKE_UPGRADE_FAILS:-}" ] ;;
*compare-versions*) PATH=$FB/../kbin:$PATH sh -c "$*" ;;
*'apt-get -s upgrade'*) [ -z "${FAKE_PLAN:-}" ] || echo "Inst $FAKE_PLAN [1] (2 Debian:12/stable [i386])" ;;
*' pending '*) printf %s "${FAKE_PENDING:-}" ;;
*'cat /var/lib/dpkg/status'*) ;;
*) ;;
esac
FAKE
chmod +x "$SWT/fake-box"
# The fake box's kernel and its headers' version, for kernel_behind (the
# comparison itself is the host's real dpkg).
mkdir -p "$SWT/kbin"
cat > "$SWT/kbin/uname" <<'EOF'
#!/bin/sh
echo "#1 SMP PREEMPT_DYNAMIC Debian ${FAKE_KERNEL-6.1.195-1} (2026-12-15)"
EOF
cat > "$SWT/kbin/dpkg-query" <<'EOF'
#!/bin/sh
printf %s "${FAKE_HEADERS-6.1.195-1}"
EOF
chmod +x "$SWT/kbin/"*
owed_reboot() {  # owed_reboot OWED [HOST]: run packages; print whether the box rebooted
    rm -rf "${SWT:?}/fb" && mkdir -p "$SWT/fb"
    FB=$SWT/fb FAKE_OWED=$1 UPDATE_BOX_SSH=$SWT/fake-box UPDATE_BOX_OUT=$SWT/out UPDATE_BOX_VULN=true \
        UPDATE_BOX_POLL=0.05 "$U" packages "${2:-fake-box}" > "$SWT/owed.txt" 2>&1 || { cat "$SWT/owed.txt"; return 1; }
    [ -e "$SWT/fb/rebooted" ] && echo rebooted || echo not
}
owed_checks() {
    [ "$(owed_reboot 1)" = rebooted ] || { echo "a swap's owed reboot never came:"; cat "$SWT/owed.txt"; return 1; }
    [ "$(owed_reboot '')" = not ] || { echo "rebooted with no swap owed:"; cat "$SWT/owed.txt"; return 1; }
}
check "update-box packages reboots a box whose earlier swap never got its reboot, and only then" owed_checks
owed_messages() {
    # A swap's reboot coming: no "reboot by hand" advice for an upgraded libc
    # (which still comes without one); a box given by address gets a warning
    # that it may come back at another.
    [ "$(FAKE_PLAN=libc6 owed_reboot 1)" = rebooted ] && ! grep -q 'run sudo reboot' "$SWT/owed.txt" ||
        { echo "told to reboot by hand right before rebooting:"; cat "$SWT/owed.txt"; return 1; }
    [ "$(FAKE_PLAN=libc6 owed_reboot '')" = not ] && grep -q 'run sudo reboot' "$SWT/owed.txt" ||
        { echo "no reboot advice after upgrading libc:"; cat "$SWT/owed.txt"; return 1; }
    [ "$(owed_reboot 1 apple@192.0.2.10)" = rebooted ] && grep -q 'may answer at another one' "$SWT/owed.txt" ||
        { echo "no warning for a box given by address:"; cat "$SWT/owed.txt"; return 1; }
    [ "$(owed_reboot 1 apple@applereplay.local)" = rebooted ] && ! grep -q 'may answer at another one' "$SWT/owed.txt" ||
        { echo "warned about a box given by name:"; cat "$SWT/owed.txt"; return 1; }
}
check "update-box packages: one reboot message when a swap's reboot comes, and a warning for a box given by address" owed_messages
pad_reboot_checks() {
    # bluez added, then the upgrade fails: the advice must have come already,
    # for the next run finds nothing to add.
    ! FAKE_PENDING='+ bluez' FAKE_PLAN=libexpat1 FAKE_UPGRADE_FAILS=1 owed_reboot '' > /dev/null && grep -q 'the upgrade failed' "$SWT/owed.txt" &&
        grep -q 'Before pairing a wireless controller, reboot' "$SWT/owed.txt" ||
        { echo "no reboot advice when the upgrade failed after bluez came:"; cat "$SWT/owed.txt"; return 1; }
    [ "$(FAKE_PENDING='+ bluez' owed_reboot '')" = not ] && tail -3 "$SWT/owed.txt" | grep -q 'Before pairing a wireless controller, reboot' ||
        { echo "no reboot advice at the end:"; cat "$SWT/owed.txt"; return 1; }
    owed_reboot '' > /dev/null && ! grep -q 'Before pairing' "$SWT/owed.txt" ||
        { echo "advice though nothing was added:"; cat "$SWT/owed.txt"; return 1; }
}
check "update-box packages says to reboot before pairing a controller, even when the upgrade after bluez fails" pad_reboot_checks
kernel_behind_checks() {
    # The headers newer than the running kernel: its missing fixes aren't listed
    # any more, so packages must say so. (6.1.99 is older, though not as text.)
    FAKE_KERNEL=6.1.99-1 owed_reboot '' > /dev/null && grep -q 'runs kernel 6.1.99-1, older than Debian.s 6.1.195-1' "$SWT/owed.txt" ||
        { echo "nothing said about an old kernel under new headers:"; cat "$SWT/owed.txt"; return 1; }
    # About to be upgraded (the fake box's plan takes them to version 2).
    FAKE_KERNEL=1-0 FAKE_HEADERS=1-0 FAKE_PLAN=linux-libc-dev owed_reboot '' > /dev/null &&
        grep -q 'runs kernel 1-0, older than Debian.s 2,' "$SWT/owed.txt" ||
        { echo "nothing said about the headers about to be upgraded:"; cat "$SWT/owed.txt"; return 1; }
    # And again after the upgrade, under what the box still lacks.
    FAKE_KERNEL=1-0 FAKE_HEADERS=2-0 FAKE_PLAN=linux-libc-dev owed_reboot '' > /dev/null &&
        sed '1,/still lacks:/d' "$SWT/owed.txt" | grep -q 'runs kernel 1-0, older than Debian.s 2-0' ||
        { echo "nothing said after the upgrade:"; cat "$SWT/owed.txt"; return 1; }
    owed_reboot '' > /dev/null && ! grep -q 'NOTE:' "$SWT/owed.txt" ||
        { echo "a note though the kernel matches:"; cat "$SWT/owed.txt"; return 1; }
    FAKE_KERNEL='' owed_reboot '' > /dev/null && grep -q "couldn't compare" "$SWT/owed.txt" ||
        { echo "silent when the kernel's version can't be read:"; cat "$SWT/owed.txt"; return 1; }
}
check "update-box packages says when the running kernel is older than its headers (its missing fixes aren't listed then)" kernel_behind_checks
# The Buildroot system: packages --check sends that system's own list to the
# vulnerability check; without --check it refuses, since it is updated whole.
buildroot_packages() {
    d=$SWT/br
    rm -rf "$d" && mkdir -p "$d" || return 1
    echo '{}' | gzip > "$d/list"
    cat > "$d/ssh" <<EOF
#!/bin/sh
shift
case "\$*" in
*applereplay-release*) echo APPLEREPLAY_SYSTEM=buildroot-2026.11 ;;
*show-info*) cat "$d/list" ;;
*) echo "\$*" >> "$d/other" ;;
esac
EOF
    cat > "$d/vuln" <<'EOF'
#!/bin/sh
[ "$1" = --image ] && gzip -t "$2/show-info.json.gz" && grep -q buildroot-2026.11 "$2/applereplay-release" || exit 2
echo CHECKED
exit "${VULN_STATUS:-0}"
EOF
    chmod +x "$d/ssh" "$d/vuln"
    ub() { UPDATE_BOX_SSH=$d/ssh UPDATE_BOX_OUT=$d/out UPDATE_BOX_VULN=$d/vuln "$PROJECT/tools/update-box" packages "$@" > "$d/log" 2>&1; }
    ub --check && grep -q CHECKED "$d/log" && grep -q 'nothing to act on' "$d/log" || { cat "$d/log"; return 1; }
    ! (export VULN_STATUS=1; ub --check) && grep -q 'update-box system' "$d/log" || { echo "a finding passed:"; cat "$d/log"; return 1; }
    ! (export VULN_STATUS=2; ub --check) && grep -q 'itself failed' "$d/log" || { echo "a failed check passed:"; cat "$d/log"; return 1; }
    ! ub && grep -q 'updated as a whole' "$d/log" || { echo "tried to upgrade packages:"; cat "$d/log"; return 1; }
    : > "$d/list"
    ! ub --check && grep -q "has no package list" "$d/log" || { echo "an empty list passed:"; cat "$d/log"; return 1; }
    [ ! -e "$d/other" ] || { echo "ran something else on the box:"; cat "$d/other"; return 1; }
}
check "update-box packages on the Buildroot system: --check checks that system's own list, and nothing is upgraded piecemeal" buildroot_packages

# update-box system (the Buildroot system's A/B update) against a fake box: a
# directory stands in for the data partition's records and one for the boot
# partition, and the real tools/update-box-kernel swaps the pair there, with
# the failing cp and mv above. The box runs system A; out/ has a newer system.
SY=$SCRATCH/system-update
sys_setup() {
    rm -rf "${SY:?}" && mkdir -p "$SY/out/buildroot" "$SY/var" "$SY/boot" "$SY/tmp" "$SY/bin" || return 1
    o=$SY/out/buildroot
    head -c 65536 /dev/urandom > "$SY/system.ext4" && gzip -c "$SY/system.ext4" > "$o/applereplay-system.ext4.gz"
    echo new-kernel > "$o/mach_kernel"
    echo '<string>root=PARTUUID=aaaa ro</string>' > "$o/com.apple.Boot.plist"
    echo '<string>root=PARTUUID=bbbb ro</string>' > "$o/com.apple.Boot-b.plist"
    printf 'system %s 65536\nmach_kernel %s\n' "$(sha256sum < "$SY/system.ext4" | cut -d' ' -f1)" \
        "$(sha256sum < "$o/mach_kernel" | cut -d' ' -f1)" > "$o/applereplay-system.sha256"
    printf 'APPLEREPLAY_SYSTEM=buildroot-2026.11\nIMAGE_MADE=new\n' > "$o/applereplay-system.release"
    printf 'APPLEREPLAY_SYSTEM=buildroot-2026.11\nIMAGE_MADE=old\n' > "$SY/release"
    # Booted from A; an older update left B's record and a .prev pair naming B
    # with that update's kernel.
    echo old-kernel > "$SY/boot/mach_kernel"; cat "$o/com.apple.Boot.plist" > "$SY/boot/com.apple.Boot.plist"
    echo older-kernel > "$SY/boot/mach_kernel.prev"; cat "$o/com.apple.Boot-b.plist" > "$SY/boot/com.apple.Boot.plist.prev"
    echo "an older update" > "$SY/var/system-b"
    echo aaaa > "$SY/running"
    printf '#!/bin/sh\nexit 0\n' > "$SY/bin/mountpoint" && chmod +x "$SY/bin/mountpoint"
    cat > "$SY/ssh" <<EOF
#!/bin/sh
shift
S=$SY
case "\$*" in
*applereplay-release*) cat "\$S/release" ;;
'cat /proc/cmdline') echo "root=PARTUUID=\$(cat "\$S/running") ro" ;;
*boot_id*) cat "\$S/running" ;;
*'systemctl reboot'*) sed -n 's/.*PARTUUID=\([^ <]*\).*/\1/p' "\$S/boot/com.apple.Boot.plist" > "\$S/running" ;;
'test -b '*) ;;
*'findmnt -no SOURCE,FSTYPE /var'*) echo "/dev/sda4 ext4" ;;
*'findmnt -no OPTIONS /'*) echo ro,noatime ;;
*pgrep*) ;;
*blockdev*) echo 1073741824 ;;
*'/proc/mounts'*) ;;
*'dd of='*) gzip -dc > "\$S/written"; echo \$? > "\$S/var/gzip-status"; wc -c < "\$S/written" | tr -d ' ' ;;
*drop_caches*) sha256sum < "\$S/written" ;;
*) c=\$(echo "\$*" | sed -e "s#/var/lib/applereplay#\$S/var#g" -e "s#/dev/shm/update-box-system#\$S/tmp/u#g" \\
        -e "s#/boot/atv#\$S/boot#g" -e 's/sudo //g')
   # SYS_INSTALL_EXIT: the install runs, then this is its exit status (255 a
   # lost connection, 2 an unmount that failed); SYS_STATE_FAIL: no answer
   # once the install has run; SYS_CUT_DOWN: nor once SYS_CUT has cut a
   # command off; SYS_INSTALL_LOST: the connection is lost at
   # once, and the install carries on, slowly; SYS_CUT: that command cut off at
   # its CUT_AT-th file operation.
   case "\$c" in
   'sh -s install '*)
       [ -z "\${SYS_FAIL_MV:-}" ] || export FAIL_MV="\$SYS_FAIL_MV"
       if [ -n "\${SYS_INSTALL_EXIT:-}" ]; then
           PATH=$KS/bin:\$S/bin:\$PATH BOOT=\$S/boot MOUNT=0 sh -c "\$c"
           : > "\$S/installed"
           exit "\$SYS_INSTALL_EXIT"
       fi ;;
   'sh -s state')
       [ -z "\${SYS_CUT_DOWN:-}" ] || [ "\$(cat "\$CUT_COUNT")" != "\$CUT_AT" ] || exit 255
       [ -z "\${SYS_STATE_FAIL:-}" ] || [ ! -e "\$S/installed" ] || exit 255 ;;
   esac
   export LOCK=\$S/lock
   case "\$c" in
   'sh -s install '*)
       if [ -n "\${SYS_INSTALL_LOST:-}" ]; then
           cat > "\$S/tool"
           SLOW=0.2 PATH=$KS/cut:\$S/bin:\$PATH BOOT=\$S/boot MOUNT=0 sh -c "sh \$S/tool \${c#sh -s }" > /dev/null 2>&1 &
           while [ ! -e "\$S/boot/mach_kernel.prev.new" ]; do sleep 0.02; done
           exit 255
       fi ;;
   esac
   with=$KS/bin
   if [ -n "\${SYS_CUT:-}" ]; then
       case "\$c" in "sh -s \$SYS_CUT"*) with=$KS/cut ;; esac
   fi
   PATH=\$with:\$S/bin:\$PATH BOOT=\$S/boot MOUNT=0 sh -c "\$c" ;;
esac
EOF
    chmod +x "$SY/ssh"
}
sys_run() {  # sys_run ARGS...: update-box system against the fake box
    UPDATE_BOX_SSH=$SY/ssh UPDATE_BOX_OUT=$SY/out UPDATE_BOX_POLL=0.05 UPDATE_BOX_REBOOT_WAIT=5 \
        "$U" system "$@" fake-box > "$SY/log" 2>&1
}
system_update_ok() {
    sys_setup && sys_run && [ "$(cat "$SY/running")" = bbbb ] &&
        [ "$(cat "$SY/boot/mach_kernel")" = new-kernel ] && [ "$(cat "$SY/boot/mach_kernel.prev")" = old-kernel ] &&
        grep -q 'IMAGE_MADE\|image made new' "$SY/var/system-b" && cmp -s "$SY/written" "$SY/system.ext4" ||
        { cat "$SY/log"; return 1; }
    # And back to A.
    sys_run --rollback && [ "$(cat "$SY/running")" = aaaa ] && [ "$(cat "$SY/boot/mach_kernel")" = old-kernel ] ||
        { cat "$SY/log"; return 1; }
}
check "update-box system: writes system B, puts its boot files in place, records it, reboots onto it; --rollback goes back" system_update_ok
system_install_fails_early() {
    # The boot files fail before anything live changes: no record of B may be
    # left, or a rollback would boot B with the older update's .prev kernel.
    sys_setup && ! FAIL_CP=mach_kernel.new sys_run && grep -q "keeps booting system a" "$SY/log" ||
        { cat "$SY/log"; return 1; }
    [ ! -e "$SY/var/system-b" ] || { echo "system B recorded as complete though its boot files never went in:"; cat "$SY/log"; return 1; }
    ! sys_run --rollback && grep -q 'holds no complete system' "$SY/log" &&
        [ "$(cat "$SY/boot/mach_kernel")" = old-kernel ] && [ "$(cat "$SY/running")" = aaaa ] ||
        { echo "the rollback went ahead:"; cat "$SY/log"; return 1; }
}
check "update-box system: boot files that fail to go in leave system B unrecorded, so --rollback can't boot it with an older kernel" system_install_fails_early
system_install_half_done() {
    # The flags' rename fails during the install, and its own undo with it
    # (exit 2), but works afterwards: update-box puts system A's pair back
    # itself. (SYS_FAIL_MV applies to the install only.)
    sys_setup && ! SYS_FAIL_MV=com.apple.Boot.plist sys_run || { cat "$SY/log"; return 1; }
    grep -q "system a's were put back" "$SY/log" && ! grep -q 'system --rollback' "$SY/log" &&
        [ "$(cat "$SY/boot/mach_kernel")" = old-kernel ] && grep -q aaaa "$SY/boot/com.apple.Boot.plist" &&
        [ ! -e "$SY/boot/update-box-kernel.swap" ] || { echo "system A's boot files not put back:"; cat "$SY/log"; ls "$SY/boot"; return 1; }
    [ ! -e "$SY/var/system-b" ] || { echo "system B recorded:"; cat "$SY/log"; return 1; }
    # Failing every time: don't reboot, boot-recover; never an impossible --rollback.
    sys_setup && ! FAIL_MV=com.apple.Boot.plist sys_run || { cat "$SY/log"; return 1; }
    grep -q "Don't reboot" "$SY/log" && grep -q 'boot-recover' "$SY/log" && ! grep -q 'system --rollback' "$SY/log" ||
        { echo "wrong advice when the boot files are left half updated:"; cat "$SY/log"; return 1; }
    [ ! -e "$SY/var/system-b" ] || { echo "system B recorded:"; cat "$SY/log"; return 1; }
}
check "update-box system: boot files left half updated are put back by update-box (or it says don't reboot, use boot-recover), never an impossible --rollback" system_install_half_done
system_judged_by_state() {
    # The copy fails before anything live changes, and the unmount at the end
    # fails too (exit 2): the older update's .prev pair (B, older-kernel) must
    # not be made live.
    sys_setup && ! FAIL_CP=mach_kernel.new SYS_INSTALL_EXIT=2 sys_run && grep -q "keeps booting system a" "$SY/log" &&
        [ "$(cat "$SY/boot/mach_kernel")" = old-kernel ] && grep -q aaaa "$SY/boot/com.apple.Boot.plist" ||
        { echo "an older .prev pair was made live:"; cat "$SY/log"; return 1; }
    # Everything went in, but the unmount failed (exit 2): that's a success.
    sys_setup && SYS_INSTALL_EXIT=2 sys_run && [ "$(cat "$SY/running")" = bbbb ] &&
        [ "$(cat "$SY/boot/mach_kernel")" = new-kernel ] && grep -q 'image made new' "$SY/var/system-b" ||
        { echo "a complete install taken for a failure:"; cat "$SY/log"; return 1; }
}
check "update-box system: a failed install is judged by the boot partition, not exit 2 (a failed unmount): no older .prev pair made live, a complete one kept" system_judged_by_state
system_connection_lost() {
    # The connection drops as the install ends (255) and the box doesn't
    # answer: don't reboot, run it again; not "couldn't record", no record.
    sys_setup && ! SYS_INSTALL_EXIT=255 SYS_STATE_FAIL=1 sys_run && grep -q 'no answer from' "$SY/log" &&
        grep -q "Don't reboot" "$SY/log" && ! grep -q "couldn't record" "$SY/log" && [ ! -e "$SY/var/system-b" ] &&
        [ "$(cat "$SY/running")" = aaaa ] || { cat "$SY/log"; return 1; }
    # Run again: system A's boot files back first (B's were live), then the update.
    sys_run && grep -q "putting system a's boot files back first" "$SY/log" && [ "$(cat "$SY/running")" = bbbb ] &&
        [ "$(cat "$SY/boot/mach_kernel")" = new-kernel ] && [ "$(cat "$SY/boot/mach_kernel.prev")" = old-kernel ] &&
        grep -q aaaa "$SY/boot/com.apple.Boot.plist.prev" || { echo "the second run:"; cat "$SY/log"; return 1; }
}
check "update-box system: a connection lost during the install says don't reboot, run it again, and the second run puts system A's pair back first" system_connection_lost
sys_cut_off() {  # the state a power cut leaves halfway through a swap from A
    sys_setup && rm -f "$SY/var/system-b" &&
        cp "$SY/boot/mach_kernel" "$SY/boot/mach_kernel.prev" &&
        cp "$SY/boot/com.apple.Boot.plist" "$SY/boot/com.apple.Boot.plist.prev" &&
        echo new-kernel > "$SY/boot/mach_kernel" && : > "$SY/boot/update-box-kernel.swap"
}
system_cut_off() {
    # system: the cut-off swap undone first, then the update goes ahead.
    sys_cut_off && sys_run && grep -q 'cut off halfway' "$SY/log" && [ "$(cat "$SY/running")" = bbbb ] &&
        [ "$(cat "$SY/boot/mach_kernel")" = new-kernel ] && [ "$(cat "$SY/boot/mach_kernel.prev")" = old-kernel ] &&
        [ ! -e "$SY/boot/update-box-kernel.swap" ] || { cat "$SY/log"; ls "$SY/boot"; return 1; }
    # --check only says so.
    sys_cut_off && sys_run --check && grep -q 'cut off halfway' "$SY/log" && [ -e "$SY/boot/update-box-kernel.swap" ] ||
        { echo "--check:"; cat "$SY/log"; return 1; }
    # --rollback: system A's pair back (there is no system B to go to).
    sys_cut_off && ! sys_run --rollback && grep -q 'cut off halfway' "$SY/log" &&
        [ "$(cat "$SY/boot/mach_kernel")" = old-kernel ] && grep -q aaaa "$SY/boot/com.apple.Boot.plist" &&
        [ ! -e "$SY/boot/update-box-kernel.swap" ] && [ "$(cat "$SY/running")" = aaaa ] ||
        { echo "--rollback:"; cat "$SY/log"; ls "$SY/boot"; return 1; }
}
check "update-box system: a swap cut off with its marker is undone by system (then the update) and by system --rollback; --check only reports it" system_cut_off
system_install_goes_on() {
    # The connection is lost while the install is still running on the box: it
    # isn't judged, or rolled back, until it has finished. It went in.
    sys_setup && SYS_INSTALL_LOST=1 sys_run && [ "$(cat "$SY/running")" = bbbb ] && grep -q 'image made new' "$SY/var/system-b" &&
        [ "$(cat "$SY/boot/mach_kernel")" = new-kernel ] && [ "$(cat "$SY/boot/mach_kernel.prev")" = old-kernel ] || { cat "$SY/log"; ls "$SY/boot"; return 1; }
}
check "update-box system: a connection lost while the install goes on: it waits for the end before judging it" system_install_goes_on
sys_pairs() {  # each pair on the boot partition is one system's (or marked)
    for x in "" .prev; do
        [ -f "$SY/boot/mach_kernel$x" ] && [ -f "$SY/boot/com.apple.Boot.plist$x" ] || continue
        case "$(cat "$SY/boot/mach_kernel$x"):$(sed 's/.*PARTUUID=\([^ ]*\).*/\1/' "$SY/boot/com.apple.Boot.plist$x")" in
        old-kernel:aaaa | new-kernel:bbbb) ;;
        *) [ -z "$x" ] && [ -e "$SY/boot/update-box-kernel.swap" ] || { echo "a mixed pair (mach_kernel$x)"; ls "$SY/boot"; return 1; } ;;
        esac
    done
}
sys_on_a() {  # it runs A, with A's pair whole and nothing left to finish
    [ "$(cat "$SY/running")" = aaaa ] && [ "$(cat "$SY/boot/mach_kernel")" = old-kernel ] && grep -q aaaa "$SY/boot/com.apple.Boot.plist" &&
        [ ! -e "$SY/boot/update-box-kernel.swap" ]
}
system_rollback_cut_anywhere() {
    # From B back to A, cut off at each step. Then: --rollback again; the same
    # after the power cut's reboot; or system, which must not take a half
    # rolled back pair for a system's.
    i=0
    while i=$((i + 1)); [ $i -lt 40 ]; do
        for next in again reboot system; do
            sys_setup && sys_run || { cat "$SY/log"; return 1; }
            echo 0 > "$SY/count"
            if SYS_CUT=rollback CUT_AT=$i CUT_COUNT=$SY/count sys_run --rollback; then sys_on_a; return; fi
            sys_pairs && [ "$(cat "$SY/running")" = bbbb ] || { echo "cut at step $i:"; cat "$SY/log"; return 1; }
            left=$(ls "$SY/boot"; cat "$SY/boot/update-box-kernel.swap" 2>/dev/null || true)
            case $next in
            again) sys_run --rollback && sys_on_a ;;
            reboot) sed 's/.*PARTUUID=\([^ ]*\).*/\1/' "$SY/boot/com.apple.Boot.plist" > "$SY/running"
                sys_run --rollback || grep -q 'nothing to roll back to' "$SY/log"
                sys_on_a ;;
            system) # An update onto A, B's whole pair kept; or it says what to do.
                sys_run --check &&
                    if sys_run; then
                        [ "$(cat "$SY/boot/mach_kernel" "$SY/boot/mach_kernel.prev" | uniq)" = new-kernel ] &&
                            grep -q aaaa "$SY/boot/com.apple.Boot.plist" && grep -q bbbb "$SY/boot/com.apple.Boot.plist.prev"
                    else
                        grep -q 'system --rollback finishes it' "$SY/log" && sys_pairs
                    fi ;;
            esac || { echo "$next after a rollback cut at step $i, which left:"; echo "$left"; echo "log:"; cat "$SY/log"; return 1; }
        done
    done
    echo "never finished"; return 1
}
check "update-box system --rollback cut off at any step: a second one finishes it, also after a reboot, and system doesn't build on it" system_rollback_cut_anywhere
system_install_cut_anywhere() {
    # An update from A cut off by a power cut at each step of its install; the
    # box then boots what the flags name. Both system and --rollback go on from
    # there, with no stick pulled, and no mixed pair is kept as .prev.
    i=0
    while i=$((i + 1)); [ $i -lt 40 ]; do
        for next in --rollback system; do
            sys_setup && echo 0 > "$SY/count" || return 1
            # (The connection goes with the box: no answer afterwards.)
            if SYS_CUT=install CUT_AT=$i CUT_COUNT=$SY/count SYS_CUT_DOWN=1 sys_run; then return 0; fi
            left=$(ls "$SY/boot")
            sed 's/.*PARTUUID=\([^ ]*\).*/\1/' "$SY/boot/com.apple.Boot.plist" > "$SY/running"
            at=$(cat "$SY/running")
            case $next:$at in
            --rollback:bbbb) sys_run --check && sys_run --rollback && sys_on_a ;;
            --rollback:*) ! sys_run --rollback && sys_on_a ;;
            system:bbbb) sys_run && [ "$(cat "$SY/boot/mach_kernel" "$SY/boot/mach_kernel.prev" | uniq)" = new-kernel ] &&
                [ "$(cat "$SY/running")" = aaaa ] && grep -q bbbb "$SY/boot/com.apple.Boot.plist.prev" ;;
            system:*) sys_run && [ "$(cat "$SY/running")" = bbbb ] && sys_pairs ;;
            esac && [ ! -e "$SY/boot/update-box-kernel.swap" ] && ! grep -q 'boot-recover' "$SY/log" ||
                { echo "$next on $at after an install cut at step $i, which left:"; echo "$left"; echo "log:"; cat "$SY/log"; return 1; }
        done
    done
    echo "never finished"; return 1
}
check "update-box system cut off by a power cut at any step of its install: system and --rollback go on from there" system_install_cut_anywhere
sys_mark_install() {  # the marker of the install that put the live pair in
    echo "install $(sha256sum < "$SY/boot/mach_kernel" | cut -d' ' -f1) $(sha256sum < "$SY/boot/com.apple.Boot.plist" | cut -d' ' -f1)" > "$SY/boot/update-box-kernel.swap"
}
system_same_kernel() {
    # An update with the same mach_kernel (none of it is the system's), cut
    # off at its very end: whole all the same, so system goes on.
    sys_setup && cp "$SY/out/buildroot/mach_kernel" "$SY/boot/mach_kernel" && sys_run &&
        cmp -s "$SY/boot/mach_kernel" "$SY/boot/mach_kernel.prev" && sys_mark_install &&
        sys_run && [ "$(cat "$SY/running")" = aaaa ] && [ ! -e "$SY/boot/update-box-kernel.swap" ] || { cat "$SY/log"; return 1; }
}
check "update-box system: an update cut off at its end, with the same mach_kernel as before, is seen to be whole" system_same_kernel
system_new_kernel_lost() {
    # The same, but the partition kept the flags' rename and lost the
    # mach_kernel's: not taken for system B's pair; --rollback goes back.
    sys_setup && sys_run && sys_mark_install && cp "$SY/boot/mach_kernel.prev" "$SY/boot/mach_kernel" &&
        ! sys_run && grep -q "its mach_kernel didn't go in" "$SY/log" && sys_run --check &&
        sys_run --rollback && sys_on_a || { cat "$SY/log"; return 1; }
}
check "update-box system: a cut-off update whose mach_kernel didn't go in isn't built on; --rollback goes back" system_new_kernel_lost
sys_files() { find "$SY/boot" "$SY/tmp" "$SY/var" -type d | sort; find "$SY/boot" "$SY/tmp" "$SY/var" -type f -exec sha256sum {} + | sort; }
system_check_reads_only() {
    # --check and status leave the box as it is, a running update's files too.
    for a in "system --check" status; do
        sys_cut_off && : > "$SY/boot/mach_kernel.new" && mkdir -p "$SY/tmp/u/new" "$SY/tmp/u.other" && : > "$SY/tmp/u/new/mach_kernel" || return 1
        before=$(sys_files)
        # shellcheck disable=SC2086 # split on purpose
        UPDATE_BOX_SSH=$SY/ssh UPDATE_BOX_OUT=$SY/out "$U" $a fake-box > "$SY/log" 2>&1 || { cat "$SY/log"; return 1; }
        [ "$before" = "$(sys_files)" ] || { echo "$a changed:"; echo "$before"; echo "to:"; sys_files; return 1; }
    done
}
check "update-box system --check and status change nothing on the box" system_check_reads_only
