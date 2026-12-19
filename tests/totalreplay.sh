# tools/prodos: reading Total Replay's disk, and carrying a box's saves onto
# another release (what tools/update-box totalreplay relies on). Uses
# assets/total-replay.hdv; the saves and the "new release" are edits of
# copies of it. Seconds.
[ -f "$PROJECT/assets/total-replay.hdv" ] || skip "no assets/total-replay.hdv"
P=$PROJECT/tools/prodos
T=$SCRATCH/totalreplay
rm -rf "$T" && mkdir -p "$T"
cp "$PROJECT/assets/total-replay.hdv" "$T/old.hdv"

check "prodos reads the disk: thousands of files, PREFS.CONF among them" sh -c "
    n=\$('$P' '$T/old.hdv' ls | wc -l); [ \"\$n\" -gt 1000 ] &&
    '$P' '$T/old.hdv' cat /TOTAL.REPLAY/PREFS.CONF | grep -qx 'CHEAT=0'"

# A box's disk: a game's file written (a save), cheat mode on. A new
# release: another game's file changed. And one where the saved game's file
# changed too.
python3 -B - "$P" "$T" <<'EOF' > "$SCRATCH/totalreplay-setup.log" 2>&1
import importlib.machinery, importlib.util, sys
l = importlib.machinery.SourceFileLoader("prodos", sys.argv[1])
m = importlib.util.module_from_spec(importlib.util.spec_from_loader("prodos", l))
l.exec_module(m)
t = sys.argv[2]
SAVE = "/X/SAND.DIR/LEVEL.CHANGES"
OTHER = "/X/GEN.DIR/HS"

def edit(path, fn, out):
    img = m.load(path)
    fn(img)
    open(out, "wb").write(img.data)

def flip(img, f, i=0):
    b = bytearray(img.read(f))
    b[i] ^= 0xFF
    img.write(f, bytes(b))

def box(img):
    flip(img, SAVE)
    p = img.read(m.PREFS)
    img.write(m.PREFS, p.replace(b"CHEAT=0", b"CHEAT=1", 1))

edit(f"{t}/old.hdv", box, f"{t}/box.hdv")
# Cheat mode switched on in Total Replay's menu: it writes "1" with the high
# bit set (0xB1), as found on the box.
edit(f"{t}/old.hdv", lambda img: img.write(m.PREFS, img.read(m.PREFS).replace(b"CHEAT=0", b"CHEAT=\xb1", 1)),
     f"{t}/box-hi.hdv")
edit(f"{t}/old.hdv", lambda img: flip(img, OTHER), f"{t}/new.hdv")
# A box that never touched cheat mode (only PREFS.CONF's bookkeeping changed),
# and a "new release" with cheat mode on: a box's own saved disk put back.
edit(f"{t}/old.hdv", lambda img: img.write(m.PREFS, img.read(m.PREFS).replace(b"Do not edit", b"Do nOt edit", 1)),
     f"{t}/box-plain.hdv")
edit(f"{t}/old.hdv", lambda img: img.write(m.PREFS, img.read(m.PREFS).replace(b"CHEAT=0", b"CHEAT=\xb1", 1)),
     f"{t}/saved.hdv")
# Upstream changed the saved game's file too (another byte of it).
edit(f"{t}/old.hdv", lambda img: (flip(img, OTHER), flip(img, SAVE, 1)), f"{t}/new-conflict.hdv")
EOF
check "the test disks are made (a box with a save and cheat mode on, two new releases)" \
    sh -c "[ -s '$T/box.hdv' ] && [ -s '$T/new.hdv' ] && [ -s '$T/new-conflict.hdv' ] || { cat '$SCRATCH/totalreplay-setup.log'; exit 1; }"

"$P" carry "$T/old.hdv" "$T/box.hdv" "$T/new.hdv" "$T/out.hdv" > "$T/carry.txt"; rc=$?
check "the save and cheat mode carry onto a new release that didn't change them (exit 0)" sh -c "
    [ $rc -eq 0 ] && grep -qx 'carried /TOTAL.REPLAY/X/SAND.DIR/LEVEL.CHANGES' '$T/carry.txt' &&
    grep -q '^carried /TOTAL.REPLAY/PREFS.CONF: CHEAT=1' '$T/carry.txt' || { cat '$T/carry.txt'; exit 1; }"
check "the result has the box's save, the new release's own change, and cheat mode on" sh -c "
    '$P' '$T/out.hdv' cat /TOTAL.REPLAY/X/SAND.DIR/LEVEL.CHANGES > '$T/a' &&
    '$P' '$T/box.hdv' cat /TOTAL.REPLAY/X/SAND.DIR/LEVEL.CHANGES > '$T/b' && cmp -s '$T/a' '$T/b' &&
    '$P' '$T/out.hdv' cat /TOTAL.REPLAY/X/GEN.DIR/HS > '$T/c' &&
    '$P' '$T/new.hdv' cat /TOTAL.REPLAY/X/GEN.DIR/HS > '$T/d' && cmp -s '$T/c' '$T/d' &&
    '$P' '$T/out.hdv' cat /TOTAL.REPLAY/PREFS.CONF | grep -qx 'CHEAT=1'"
"$P" carry "$T/old.hdv" "$T/box-hi.hdv" "$T/new.hdv" "$T/out-hi.hdv" > "$T/carry-hi.txt" 2>&1; rc=$?
check "cheat mode written by Total Replay's menu (high-bit \"1\", 0xB1) carries as itself" sh -c "
    [ $rc -eq 0 ] && grep -q '^carried /TOTAL.REPLAY/PREFS.CONF: CHEAT=1' '$T/carry-hi.txt' &&
    '$P' '$T/out-hi.hdv' cat /TOTAL.REPLAY/PREFS.CONF | od -An -tx1 | tr -d '\n' | grep -q '3d b1 0a' || { cat '$T/carry-hi.txt'; exit 1; }"
"$P" carry "$T/old.hdv" "$T/box-plain.hdv" "$T/saved.hdv" "$T/out-saved.hdv" > "$T/carry-saved.txt" 2>&1; rc=$?
check "cheat mode the box never changed isn't carried: a disk with it on, put back, keeps it" sh -c "
    [ $rc -eq 0 ] && grep -q '^kept /TOTAL.REPLAY/PREFS.CONF' '$T/carry-saved.txt' &&
    cmp -s '$T/out-saved.hdv' '$T/saved.hdv' || { cat '$T/carry-saved.txt'; exit 1; }"
check "and nothing else of the new release changed" sh -c "
    [ \$(cmp -l '$T/new.hdv' '$T/out.hdv' | awk '{ print int((\$1 - 1) / 512) }' | uniq | wc -l) -le 3 ]"

"$P" carry "$T/old.hdv" "$T/box.hdv" "$T/new-conflict.hdv" "$T/out2.hdv" > "$T/carry2.txt"; rc=$?
check "a save whose file the new release changed is not carried, and says so (exit 1)" sh -c "
    [ $rc -eq 1 ] && grep -q '^not carried /TOTAL.REPLAY/X/SAND.DIR/LEVEL.CHANGES: the new release changed this file' '$T/carry2.txt' || { cat '$T/carry2.txt'; exit 1; }"
check "the new release's version of that file is the one kept" sh -c "
    '$P' '$T/out2.hdv' cat /TOTAL.REPLAY/X/SAND.DIR/LEVEL.CHANGES > '$T/e' &&
    '$P' '$T/new-conflict.hdv' cat /TOTAL.REPLAY/X/SAND.DIR/LEVEL.CHANGES > '$T/f' && cmp -s '$T/e' '$T/f'"
check "carrying onto the same release changes nothing but the saves" sh -c "
    '$P' carry '$T/old.hdv' '$T/box.hdv' '$T/old.hdv' '$T/same.hdv' >/dev/null && cmp -s '$T/same.hdv' '$T/box.hdv'"
"$P" carry "$T/old.hdv" "$T/box-hi.hdv" "$T/box.hdv" "$T/out3.hdv" > "$T/carry3.txt"; rc=$?
"$P" carry "$T/old.hdv" "$T/box.hdv" "$T/box.hdv" "$T/out4.hdv" > "$T/carry4.txt"; rc4=$?
check "a saved disk that has the box's save already: nothing lost, nothing listed as lost" sh -c "
    [ $rc -eq 0 ] && [ $rc4 -eq 0 ] && cmp -s '$T/out4.hdv' '$T/box.hdv' &&
    grep -q '^kept /TOTAL.REPLAY/X/SAND.DIR/LEVEL.CHANGES: the new disk has the same one' '$T/carry4.txt' || { cat '$T/carry4.txt'; exit 1; }"

# --- tools/update-box totalreplay on a box played by a directory: its
# commands run here, with / paths moved into the directory and sudo, chown,
# install's owner and systemctl stood in for. Once as a Debian box, once as a
# Buildroot one (whose release file must not change: it is read-only there).
mkdir -p "$T/bin"
printf '#!/bin/sh\nexec "$@"\n' > "$T/bin/sudo"
printf '#!/bin/sh\nexit 0\n' > "$T/bin/chown"
printf '#!/bin/sh\necho "$*" >> "$BOX/systemctl"\n' > "$T/bin/systemctl"
# linapple stopped when asked to be, running otherwise.
printf '#!/bin/sh\ntail -1 "$BOX/systemctl" 2>/dev/null | grep -qv "^stop"\n' > "$T/bin/pgrep"
cat > "$T/bin/install" <<'EOF2'
#!/bin/sh
while [ $# -gt 2 ]; do shift; done
[ -z "${FAIL_INSTALL:-}" ] || exit 1
cp "$1" "$2" && chmod 755 "$2"
EOF2
cat > "$T/ssh" <<'EOF2'
#!/bin/sh
shift
# Only where a path starts, and once: the project's own path may contain /tmp/.
c=$(echo "$*" | sed -E "s,(^|[^A-Za-z0-9_./-])(/(var|etc|tmp|usr/local)/),\\1$BOX\\2,g")
PATH=$(dirname "$0")/bin:$PATH RELEASE=$BOX/etc/applereplay-release exec sh -c "$c"
EOF2
chmod +x "$T/bin"/* "$T/ssh"
tr_sum() { sha256sum < "$1" | cut -d' ' -f1; }
old=$(tr_sum "$T/old.hdv")
# The next release must be unlike the old one, as real ones are: about 4,000
# blocks of other files changed.
python3 -B - "$T/new.hdv" "$T/next.hdv" "$P" <<'EOF2'
import importlib.machinery, importlib.util, sys
l = importlib.machinery.SourceFileLoader("prodos", sys.argv[3])
m = importlib.util.module_from_spec(importlib.util.spec_from_loader("prodos", l))
l.exec_module(m)
img = m.load(sys.argv[1])
blocks = 0
for path in sorted(img.files):
    if path in ("/PREFS.CONF", "/X/SAND.DIR/LEVEL.CHANGES") or 0 in img.layout(path)[0]:
        continue
    data = bytes(b ^ 0xFF for b in img.read(path))
    try:
        img.write(path, data)
    except ValueError:  # an empty file
        continue
    blocks += len(data) // 512
    if blocks > 4000:
        break
open(sys.argv[2], "wb").write(img.data)
EOF2
next=$(tr_sum "$T/next.hdv")
mkbox() {  # mkbox NAME DISK SYSTEM: a box, and an out/ with the old release kept
    rm -rf "${T:?}/$1" && mkdir -p "$T/$1/var/games/apple2" "$T/$1/etc" "$T/$1/tmp" "$T/$1/usr/local/lib/totalreplay" "$T/$1/out/totalreplay"
    cp "$2" "$T/$1/var/games/apple2/total-replay.hdv"
    cp -p "$T/old.hdv" "$T/$1/out/totalreplay/$old.hdv" && touch -d 2026-01-01 "$T/$1/out/totalreplay/$old.hdv"
    printf 'APPLEREPLAY_SYSTEM=%s\nKERNEL=x\nTOTALREPLAY_SHA256=%s\n' "$3" "$old" > "$T/$1/etc/applereplay-release"
    { cat "$PROJECT/tools/totalreplay-releases"; echo "$next  99.0"; } > "$T/$1/releases"
}
# The releases listed are the repo's and next.hdv, made up here.
ub() {  # ub BOX DISK ARGS: update-box totalreplay, DISK the one to put on
    ub_box=$T/$1 ub_disk=$2; shift 2
    BOX=$ub_box UPDATE_BOX_SSH=$T/ssh UPDATE_BOX_OUT=$ub_box/out UPDATE_BOX_POLL=0.05 TOTALREPLAY_HDV=$ub_disk UPDATE_BOX_RELEASES=$ub_box/releases \
        "$PROJECT/tools/update-box" totalreplay "$@" fake > "$ub_box/log" 2>&1
}
one_block() { { head -c -512 "$1"; head -c 512 /dev/zero | tr '\0' U; } > "$2"; }  # one_block DISK OUT: a save's worth changed
has_save() { "$P" "$1" cat /TOTAL.REPLAY/X/SAND.DIR/LEVEL.CHANGES | cmp -s - "$T/b"; }
"$P" "$T/box.hdv" cat /TOTAL.REPLAY/X/SAND.DIR/LEVEL.CHANGES > "$T/b"
rel=etc/applereplay-release
next_release() { ub "$1" "$T/next.hdv" ${2:+"$2"}; }
run_update() {  # run_update NAME SYSTEM RECORD PREVDIR KIOSK
    mkbox "$1" "$T/box.hdv" "$2"
    d=$T/$1 disk=$T/$1/var/games/apple2/total-replay.hdv
    cp "$d/etc/applereplay-release" "$d/release.before"
    next_release "$1" --check && cmp -s "$disk" "$T/box.hdv" && [ ! -e "$d/systemctl" ] &&
        [ "$(ls "$d/out/totalreplay")" = "$old.hdv" ] || { echo check; ls "$d/out/totalreplay"; cat "$d/log"; return 1; }
    next_release "$1" || { cat "$d/log"; return 1; }
    has_save "$disk" && ! cmp -s "$disk" "$T/box.hdv" && grep -q '2 saves carried, 0 not' "$d/log" &&
        [ "$(grep -c '^TOTALREPLAY_' "$d$3")" = 2 ] && grep -qx "TOTALREPLAY_SHA256=$next" "$d$3" &&
        cmp -s "$d$4/total-replay.hdv" "$T/box.hdv" && [ "$(tr '\n' ' ' < "$d/systemctl")" = "stop $5 start $5 " ] ||
        { echo update; cat "$d/log" "$d$3" "$d/systemctl"; return 1; }
}
run_rollback() {  # run_rollback NAME RECORD-or-none PREVDIR
    ub "$1" "$T/next.hdv" --rollback && cmp -s "$T/$1/var/games/apple2/total-replay.hdv" "$T/box.hdv" &&
        cmp -s "$T/$1/etc/applereplay-release" "$T/$1/release.before" && [ ! -e "$T/$1$3" ] || { cat "$T/$1/log"; return 1; }
    ! ub "$1" "$T/next.hdv" --rollback && grep -q 'nothing to roll back to' "$T/$1/log"
}
deb=/usr/local/lib/totalreplay/previous-totalreplay br=/var/lib/applereplay/previous-totalreplay
check "update-box totalreplay, Debian: the next release with the saves, recorded, the old disk kept" \
    run_update deb "" /etc/applereplay-release $deb getty@tty1
check "its rollback puts the disk and the release file back, once" run_rollback deb x $deb
check "update-box totalreplay, Buildroot: the same, all of it on the data partition" \
    run_update br buildroot-2026.11 /var/lib/applereplay/totalreplay $br applereplay-kiosk
check "the read-only release file was left alone" cmp "$T/br/etc/applereplay-release" "$T/br/release.before"
check "its rollback puts the disk back, once" run_rollback br x $br
check "and the record, which wasn't there before, is gone" [ ! -e "$T/br/var/lib/applereplay/totalreplay" ]

# A box's own saved disk put on a fresh stick, then the next release: the
# saves on the saved disk are saves still, not part of a release.
saved_disk_then_next() {
    mkbox sv "$T/old.hdv" buildroot-2026.11
    ub sv "$T/box.hdv" && cmp -s "$T/sv/var/games/apple2/total-replay.hdv" "$T/box.hdv" &&
        grep -qx "TOTALREPLAY_SHA256=$old" "$T/sv/var/lib/applereplay/totalreplay" || { cat "$T/sv/log"; return 1; }
    next_release sv && has_save "$T/sv/var/games/apple2/total-replay.hdv" &&
        grep -q '2 saves carried, 0 not' "$T/sv/log" || { cat "$T/sv/log"; return 1; }
}
check "a saved disk put back, then the next release: its saves carry" saved_disk_then_next
# As boxes updated before that was fixed have it: the saved disk recorded and
# kept as if it were a release.
old_record() {
    mkbox rec "$T/box.hdv" ""
    s=$(tr_sum "$T/box.hdv")
    cp "$T/box.hdv" "$T/rec/out/totalreplay/$s.hdv"
    sed -i "s/^TOTALREPLAY_SHA256=.*/TOTALREPLAY_SHA256=$s/" "$T/rec/etc/applereplay-release"
    next_release rec --check && grep -q '^  carried .*LEVEL.CHANGES' "$T/rec/log" || { cat "$T/rec/log"; return 1; }
}
check "also on a box whose record names the saved disk itself" old_record
failed_install() {
    mkbox bad "$T/box.hdv" buildroot-2026.11
    ! (export FAIL_INSTALL=1; next_release bad) && cmp -s "$T/bad/var/games/apple2/total-replay.hdv" "$T/box.hdv" &&
        [ ! -e "$T/bad/var/lib/applereplay/totalreplay" ] && [ "$(tail -1 "$T/bad/systemctl")" = "start applereplay-kiosk" ] || { cat "$T/bad/log"; return 1; }
}
# Two releases that differ as little as a saved disk does (6.0 and 6.0.1:
# 92 blocks), both kept: the box runs the later one, and is known to.
point_release() {
    mkbox pt "$T/new.hdv" ""
    n=$(tr_sum "$T/new.hdv")
    cp "$T/new.hdv" "$T/pt/out/totalreplay/$n.hdv"
    echo "$n  6.1.1 6.1" >> "$T/pt/releases"
    sed -i "s/^TOTALREPLAY_SHA256=.*/TOTALREPLAY_SHA256=$n/" "$T/pt/$rel"
    ub pt "$T/new.hdv" --check && grep -q 'up to date' "$T/pt/log" || { cat "$T/pt/log"; return 1; }
    # Its saves only: the file the point release changed isn't one.
    next_release pt --check && ! grep -q 'GEN.DIR/HS' "$T/pt/log" || { cat "$T/pt/log"; return 1; }
    # A disk of it with a save, put back: the closest release, whatever the
    # files' dates say.
    one_block "$T/new.hdv" "$T/new-saved.hdv"
    ub pt "$T/new-saved.hdv" && grep -qx "TOTALREPLAY_SHA256=$n" "$T/pt/$rel" || { cat "$T/pt/log" "$T/pt/$rel"; return 1; }
}
check "two releases that differ in a few blocks aren't taken for each other" point_release
# A saved disk whose release isn't here: refused before anything happens, and
# never kept as a release; with its release copied in, under any name, it works.
no_release() {
    mkbox no "$T/next.hdv" ""
    one_block "$T/next.hdv" "$T/next-saved.hdv"
    for a in --check ''; do
        ! ub no "$T/next-saved.hdv" ${a:+"$a"} && grep -q 'first copy the untouched disk of its release' "$T/no/log" &&
            [ "$(ls "$T/no/out/totalreplay")" = "$old.hdv" ] && [ ! -e "$T/no/systemctl" ] || { cat "$T/no/log"; ls "$T/no/out/totalreplay"; return 1; }
    done
    cp "$T/next.hdv" "$T/no/out/totalreplay/Total.Replay.hdv"
    ub no "$T/next-saved.hdv" && grep -qx "TOTALREPLAY_SHA256=$next" "$T/no/$rel" || { cat "$T/no/log"; return 1; }
}
check "a saved disk whose release isn't here is refused, and not kept as a release" no_release
# A disk 60 blocks from the one release here, which has a twin that isn't:
# it could be the twin's, so refused; a few blocks away, it's surely ours.
twin_missing() {
    mkbox tw "$T/old.hdv" ""
    sed -i "s/^$old .*/$old  6.1 6.1.1/" "$T/tw/releases"
    echo "$(echo twin | sha256sum | cut -d' ' -f1)  6.1.1 6.1" >> "$T/tw/releases"
    { head -c -30720 "$T/old.hdv"; head -c 30720 /dev/zero | tr '\0' U; } > "$T/far.hdv"
    ! ub tw "$T/far.hdv" --check && grep -q 'for 6.0 or 6.0.1, both' "$T/tw/log" &&
        ub tw "$T/box.hdv" --check || { cat "$T/tw/log"; return 1; }
}
check "a saved disk that could be another, similar release's is refused" twin_missing
# A disk that can't be kept (a full disk) stops the update before the box.
keep_fails() {
    mkbox kf "$T/box.hdv" ""
    printf '#!/bin/sh\ncase "$*" in *.tmp) exit 1 ;; esac\nexec /bin/cp "$@"\n' > "$T/kf/cp" && chmod +x "$T/kf/cp"
    ! (PATH=$T/kf:$PATH; next_release kf) && grep -q "couldn't keep the release" "$T/kf/log" &&
        [ ! -e "$T/kf/systemctl" ] && cmp -s "$T/kf/var/games/apple2/total-replay.hdv" "$T/box.hdv" || { cat "$T/kf/log"; return 1; }
}
check "a release that can't be kept stops the update before it touches the box" keep_fails
# assets/'s disk, unlisted (new, or a damaged download) and like a release
# that is here: not taken for that one with saves on it.
assets_unlisted() {
    mkbox as "$T/new.hdv" ""
    n=$(tr_sum "$T/new.hdv")
    cp "$T/new.hdv" "$T/as/out/totalreplay/$n.hdv"
    echo "$n  99.1" > "$T/as/releases"
    ! ub as "" --check && grep -q 'neither a release in tools/totalreplay-releases' "$T/as/log" || { cat "$T/as/log"; return 1; }
}
check "a disk in assets/ that isn't a listed release is refused" assets_unlisted
# A box on a listed release that isn't here isn't guessed at from its disk.
missing_old() {
    mkbox mo "$T/box.hdv" ""
    s=$(awk '$2 == "6.0" { print $1 }' "$PROJECT/tools/totalreplay-releases")
    sed -i "s/^TOTALREPLAY_SHA256=.*/TOTALREPLAY_SHA256=$s/" "$T/mo/$rel"
    ! next_release mo --check && grep -q "isn't here (Total Replay 6.0, " "$T/mo/log" || { cat "$T/mo/log"; return 1; }
}
check "a box whose recorded release isn't here: refused, naming the release" missing_old
check "an update that fails on the box leaves its disk as it was and starts the kiosk again" failed_install

rm -rf "$T"
