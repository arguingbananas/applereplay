# tools/update-box and env/linapple-src: usage, the pin-and-patches line the
# release file uses, and with TEST_BOX=1 a read-only status of the box. (Real
# updates, a rollback and a package upgrade on the box are checked by hand;
# see docs/NOTES.md. packages --check isn't run here: it refreshes apt's lists
# and holds the kernel packages on the box, and box tests only read.)
U=$PROJECT/tools/update-box
D=$(env -u LINAPPLE_REF "$PROJECT/env/linapple-src" describe)

check "update-box without a command prints its usage, every command in it, and exits 2" sh -c "
    '$U' > '$SCRATCH/usage.txt' 2>&1; [ \$? -eq 2 ] &&
    for c in status linapple rollback 'packages --check' 'packages \[host\]' PACKAGES_UPDATED 'overlay --check' 'overlay --rollback' OVERLAY_UPDATED 'totalreplay --check' 'totalreplay --rollback' TOTALREPLAY_HDV 'kernel --check' 'kernel --rollback' boot-recover KERNEL_UPDATED; do
        grep -q \"\$c\" '$SCRATCH/usage.txt' || { echo \"usage lacks \$c\"; exit 1; }
    done"
check "linapple-src describe gives build.sh's pin and every patch with a 12-digit SHA-256" sh -c "
    [ \"\$(echo '$D' | sed -n 's/^LINAPPLE_REF=//p')\" = \"\$(sed -n 's/^LINAPPLE_REF=\${LINAPPLE_REF:-\(.*\)}\$/\1/p' '$PROJECT/build.sh')\" ] &&
    [ \"\$(echo '$D' | sed -n 's/^LINAPPLE_PATCHES=//p' | tr -d '\"' | wc -w)\" = \"\$(ls '$PROJECT'/patches/linapple-*.patch | wc -l)\" ] &&
    echo '$D' | sed -n 's/^LINAPPLE_PATCHES=//p' | tr -d '\"' | tr ' ' '\n' | grep -qvE '^linapple-[a-z0-9-]+\.patch:[0-9a-f]{12}\$' && exit 1 || true"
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
check "update-box-kernel installs a new pair and keeps the old one as .prev" kernel_install_ok
check "update-box-kernel: a failed copy before the swap changes nothing live" kernel_install_fails_before_live
check "update-box-kernel: a failure between the two renames puts the old pair back" kernel_install_fails_midway
check "update-box-kernel: a failure that stays, after the kernel's rename, exits 2 and leaves a working rollback" kernel_install_fails_for_good
check "update-box-kernel refuses to install over a cut-off update; rollback recovers it" kernel_install_cut_off
check "update-box-kernel rollback puts the old pair back and deletes .prev" kernel_rollback_ok
check "update-box-kernel rollback that fails partway can run again" kernel_rollback_rerun
check "update-box-kernel refuses files that arrived damaged" kernel_damaged_upload
check "LINAPPLE_REF in the environment overrides the pin, as for build.sh" sh -c "
    LINAPPLE_REF=0123456789 '$PROJECT/env/linapple-src' describe | grep -qx 'LINAPPLE_REF=0123456789'"

if [ "${TEST_BOX:-}" = 1 ]; then
    check "update-box status reads the box and says whether its linapple is the repo's" sh -c "
        '$U' status '$BOX_HOST' > '$SCRATCH/status.txt' 2>&1 && grep -qE '^linapple: (up to date|OUT OF DATE)' '$SCRATCH/status.txt' ||
        { cat '$SCRATCH/status.txt'; exit 1; }"
fi
