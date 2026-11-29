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
check "boot-recover refuses anything but a stick with a boot partition" sh -c "
    '$PROJECT/tools/boot-recover' /nonexistent 2>&1 | grep -q usage &&
    ! '$PROJECT/tools/boot-recover' /dev/null 2>/dev/null"
check "LINAPPLE_REF in the environment overrides the pin, as for build.sh" sh -c "
    LINAPPLE_REF=0123456789 '$PROJECT/env/linapple-src' describe | grep -qx 'LINAPPLE_REF=0123456789'"

if [ "${TEST_BOX:-}" = 1 ]; then
    check "update-box status reads the box and says whether its linapple is the repo's" sh -c "
        '$U' status '$BOX_HOST' > '$SCRATCH/status.txt' 2>&1 && grep -qE '^linapple: (up to date|OUT OF DATE)' '$SCRATCH/status.txt' ||
        { cat '$SCRATCH/status.txt'; exit 1; }"
fi
