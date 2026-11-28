# linapple's speed on the Apple TV, measured the same way every time: each
# scene starts from a saved state and the same emulated frames are timed
# (linapple draws one frame per emulated frame), so a number here can be
# compared with any other run, build or image. Only with TEST_BOX=1 and
# TEST_PERF=1; it takes over the TV for about 5 minutes, then puts the kiosk
# back (tests/perf-box; a reboot also undoes it). TEST_PERF=record stores the
# scenes' end screenshots as the reference instead of checking them.
# Scenes (game files, so never in the repository): out/perf/scenes, NAME.aws
# plus NAME.hdv when the state needs its own game disk (docs/NOTES.md, Tests).
[ "${TEST_BOX:-}" = 1 ] || skip "the Apple TV (set TEST_BOX=1)"
case ${TEST_PERF:-} in
1 | record) ;;
*) skip "speed on saved scenes (set TEST_PERF=1; takes over the TV for ~5 min)" ;;
esac
SC=$PROJECT/out/perf/scenes
[ -f "$SC/MD5SUMS" ] || skip "no saved scenes in out/perf/scenes (docs/NOTES.md, Tests)"
check "the Apple TV answers over SSH ($BOX_HOST)" box true || exit 1

# Scene, frames skipped (the state settling), frames timed, lowest fps that
# passes. The limits sit under what the box measured on 2026-11-27 (menu 59.9,
# quiet attract minute 59.9, busy attract minute 51.9, every row changing
# every frame 59.1, the image's linapple at 1.75x).
SCENES="menu 120 1800 59.5
attract 120 3600 59.5
busy 120 3600 50
full 120 1200 58"

# The scenes on the box, uploaded only when they differ.
(cd "$SC" && md5sum -c --status MD5SUMS) || { echo "  FAIL  out/perf/scenes doesn't match its MD5SUMS"; exit 1; }
box 'sudo mkdir -p /var/tmp/perf/scenes && sudo chown apple: /var/tmp/perf/scenes' < /dev/null
have=$(box 'cd /var/tmp/perf/scenes 2>/dev/null && md5sum -c --quiet MD5SUMS 2>/dev/null && echo ok' < /dev/null || true)
if [ "$have" != ok ]; then
    echo "        uploading the scenes ($(du -sh "$SC" | cut -f1))"
    for f in "$SC"/*; do box "cat > /var/tmp/perf/scenes/$(basename "$f")" < "$f"; done
fi
check "the box has the scenes (MD5SUMS)" box 'cd /var/tmp/perf/scenes && md5sum -c --quiet MD5SUMS'

box 'cat > /tmp/perf-box' < "$PROJECT/tests/perf-box"
box 'sudo install -m 755 /tmp/perf-box /var/tmp/perf/perf-box && rm /tmp/perf-box'
# Whatever happens below, the kiosk goes back to normal.
restore() { box 'sudo /var/tmp/perf/perf-box restore' > "$SCRATCH/perf-restore.txt" 2>&1; }
trap restore EXIT INT TERM
check "the scene switch is in place" box 'sudo /var/tmp/perf/perf-box setup' || exit 1

EXP=$SC/expected
[ "$TEST_PERF" = record ] && : > "$EXP"
# Not a pipe into the loop: check counts failures in this shell, and box (ssh)
# gets /dev/null so it doesn't read the scene list.
while read -r name skip n limit; do
    r=$(box "sudo /var/tmp/perf/perf-box scene $name $skip $n" < /dev/null 2>&1 | grep '^RESULT')
    # RESULT name frames fps idle shot
    set -- $r
    fps=${4:-0} idle=${5:-?} shot=${6:-none}
    check "$name: $n frames at $fps fps, ${idle}% idle (passes at $limit or more)" \
        awk -v f="$fps" -v l="$limit" 'BEGIN { exit !(f >= l) }'
    if [ "$TEST_PERF" = record ]; then
        echo "$name $shot" >> "$EXP"
        echo "        recorded $name's end screenshot: $shot"
    else
        want=$(sed -n "s/^$name //p" "$EXP" 2>/dev/null)
        check "$name ended on the same picture as when recorded ($shot; TEST_PERF=record to re-record)" \
            sh -c "[ -n '$want' ] && [ '$shot' = '$want' ]"
    fi
done <<SCENELIST
$SCENES
SCENELIST

restore
trap - EXIT INT TERM
check "the kiosk is back to the image's linapple" grep -q '^restored: ' "$SCRATCH/perf-restore.txt"
check "and nothing of the scene switch is left on the box" \
    box '! findmnt /usr/local/bin/linapple-sdl2 >/dev/null && ! test -e /run/perf && pgrep -x linapple-sdl2 >/dev/null' < /dev/null
