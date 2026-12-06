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

rm -rf "$T"
