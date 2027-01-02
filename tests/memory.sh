# Memory that keeps growing: a leak shows only after hours, and the Apple TV has
# 233 MB. tests/memory-report judges the readings tests/memory-box takes. What it
# says of made-up readings is always checked; the box is watched only with
# TEST_BOX=1 and TEST_MEMORY=MINUTES (an evening or a night: 600), which changes
# nothing on it, so it can run while someone plays. Keep the box on meanwhile.
M=$SCRATCH/memory
mkdir -p "$M"
# made_up KB_PER_HOUR FILES_PER_HOUR SYSTEM_KB_PER_HOUR: ten hours of readings
made_up() {
    awk -v kb="$1" -v fl="$2" -v sys="$3" 'BEGIN { for (i = 0; i <= 120; i++) { t = 1000000 + i * 300; h = i / 12
        start = i < 10 ? i * 300 : 3000   # settling after the start
        print t, i * 300, "SYS MemAvailable", int(160000 - start - sys * h + (i % 7) * 90)
        print t, i * 300, "SYS SUnreclaim", 10500 + i % 5 * 20
        print t, i * 300, "PROC 7 linapple-sdl2", int(8000 + start + kb * h + i % 3 * 12), int(12 + fl * h)
        if (i % 20 < 3) print t, i * 300, "PROC", 100 + i, "short-lived", 90000, 40 } }' > "$M/made-up"
}
says() { # EXIT WORDS: what the report must do with them
    rc=0; "$PROJECT/tests/memory-report" "$M/made-up" > "$M/report" 2>&1 || rc=$?
    [ "$rc" = "$1" ] && grep -q "$2" "$M/report" || { echo "exit $rc:"; cat "$M/report"; return 1; }
}
steady() { made_up 0 0 0 && says 0 'nothing keeps growing'; }
leaks() {
    made_up 400 0 0 && says 1 '^linapple-sdl2 (7) .* KB .*GROWS' &&
        made_up 0 2 0 && says 1 '^linapple-sdl2 (7) .* files .*GROWS' &&
        made_up 0 0 2500 && says 1 '^MemAvailable .*GROWS'
}
too_few() { made_up 0 0 0 && head -20 "$M/made-up" > "$M/few" && mv "$M/few" "$M/made-up" && says 1 'too few'; }
check "the memory report passes steady readings, start-up and short-lived programs included" steady
check "it finds a program, its open files, or the whole system growing" leaks
check "it doesn't judge from too few readings" too_few

[ "${TEST_BOX:-}" = 1 ] || skip "the Apple TV (set TEST_BOX=1)"
case ${TEST_MEMORY:-} in
'') skip "watching its memory (set TEST_MEMORY=MINUTES; at least 15, a night to be sure)" ;;
*[!0-9]* | ? | 1[0-4]) echo "  FAIL  TEST_MEMORY is a number of minutes, 15 or more"; exit 1 ;;
esac
check "the box answers over SSH ($BOX_HOST)" box true || exit 1
U=applereplay-memory-test
every=$((TEST_MEMORY * 60 / 60))
[ $every -le 300 ] || every=300
box 'cat > /tmp/memory-box' < "$PROJECT/tests/memory-box"
# In memory (/run), by a service of its own, so a lost connection doesn't end it
# and nothing is written to the stick. It stops itself at the end.
box "sudo systemctl stop $U 2>/dev/null; sudo install -m 755 /tmp/memory-box /run/$U && rm /tmp/memory-box &&
    sudo systemd-run --quiet --unit=$U --nice=10 sh -c 'exec sh /run/$U $every '\$((\$(date +%s) + $((TEST_MEMORY * 60))))' > /run/$U.readings 2>/dev/null'" ||
    { echo "  FAIL  couldn't start the readings"; exit 1; }
echo "        a reading every $every s for $TEST_MEMORY minutes; until then the box can be used as always"
sleep $((TEST_MEMORY * 60 + every + 5))
box "cat /run/$U.readings" > "$M/readings"
box "sudo rm -f /run/$U /run/$U.readings"
check "nothing on the box keeps growing" sh -c '"$1" "$2" > "$3"; rc=$?; cat "$3"; exit $rc' sh "$PROJECT/tests/memory-report" "$M/readings" "$M/report"
[ ! -s "$M/report" ] || sed 's/^/        /' "$M/report"
