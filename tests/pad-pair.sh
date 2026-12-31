# overlay/usr/local/sbin/applereplay-pad-pair (pairs a wireless controller) on
# this machine, against a made-up bluetoothctl: which devices it takes, when it
# looks, and what it asks bluetoothd for. And the Apple Remote's hold trigger.
P=$PROJECT/overlay/usr/local/sbin/applereplay-pad-pair
H=$PROJECT/overlay/usr/local/lib/totalreplay/remote-hold
W=$SCRATCH/pad-pair
rm -rf "$W"
mkdir -p "$W/bin"

# The made-up bluetoothctl: $S/devices/MAC holds what `info` prints. With
# --agent it is the long-running session: it logs what it is told, makes the
# devices in $S/heard appear while searching, and pairs those it is asked to
# (unless $S/refuse says how many times to fail first).
cat > "$W/bin/bluetoothctl" <<'F'
#!/bin/sh
D=$S/devices
case $1 in
--agent)
    echo "agent $2" >> "$S/log"
    # As the real one does (5.66): registering its agent makes the box pairable.
    echo yes > "$S/pairable"
    echo "Agent registered"
    [ ! -e "$S/dies" ] || exec < /dev/null
    while read -r c a; do
        echo "$c $a" >> "$S/log"
        case $c in
        pairable) [ -e "$S/stuck" ] || { [ "$a" = on ] && echo yes || echo no; } > "$S/pairable.new" && mv "$S/pairable.new" "$S/pairable" ;;
        scan) [ "$a" != on ] || echo "searching, pairable: $(cat "$S/pairable")" >> "$S/log"; [ "$a" != on ] || cp "$S"/heard/* "$D"/ 2>/dev/null ;;
        pair)
            # As the kernel does: the connection gets an entry beside the adapter's.
            mkdir -p "$S/adapters/hci0:11"
            n=$(cat "$S/refuse" 2>/dev/null || echo 0)
            if [ -e "$S/hang" ]; then :
            elif [ "$n" -gt 0 ]; then
                echo $((n - 1)) > "$S/refuse"
                echo "Failed to pair: org.bluez.Error.AuthenticationCanceled"
            else
                sed -i 's/Paired: no/Paired: yes/' "$D/$a"
                # As bluetoothd: the key is saved only while pairable.
                [ "$(cat "$S/pairable")" = no ] || sed -i 's/Bonded: no/Bonded: yes/' "$D/$a"
            fi ;;
        quit) exit 0 ;;
        esac
    done ;;
show) echo show >> "$S/shows"; [ -e "$S/no-adapter" ] || printf 'Controller 00:00:00:00:00:01 (public)\n\tPowered: yes\n\tPairable: %s\n' "$(cat "$S/pairable" 2>/dev/null || echo no)" ;;
devices) for f in "$D"/*; do [ -e "$f" ] && echo "Device $(basename "$f") Something"; done ;;
info) echo "$2" >> "$S/infos"; cat "$D/$2" 2>/dev/null ;;
remove) echo "remove $2" >> "$S/log"; rm -f "$D/$2" ;;
trust) echo "trust $2" >> "$S/log" ;;
pairable) echo "$2" | sed 's/off/no/;s/on/yes/' > "$S/pairable"; echo "one-shot pairable $2" >> "$S/log" ;;
connect) echo "connect $2" >> "$S/log"; echo "U: Uniq=$(echo "$2" | tr A-F a-f)" >> "$S/inputs" ;;
*) echo "$*" >> "$S/log" ;;
esac
F
printf '#!/bin/sh\nexec /bin/sleep 0.05\n' > "$W/bin/sleep"
chmod +x "$W/bin/bluetoothctl" "$W/bin/sleep"
sed "s|^PATH=.*|PATH=$W/bin:/usr/sbin:/usr/bin:/sbin:/bin|" "$P" > "$W/pad-pair"

PAD=AA:AA:AA:AA:AA:01
KBD=BB:BB:BB:BB:BB:02
device() { # FILE ICON PAIRED [RSSI]
    { printf '\tName: Something\n\tIcon: %s\n\tPaired: %s\n\tBonded: %s\n\tConnected: no\n' "$2" "$3" "$3"
      [ -z "${4:-}" ] || printf '\tRSSI: %s\n' "$4"; } > "$1"
}
fresh() { rm -rf "$W/s"; mkdir -p "$W/s/devices" "$W/s/heard" "$W/s/adapters/hci0"; : > "$W/s/inputs"; : > "$W/s/log"; }
pad_pair() { # MODE [seconds to look]
    # The clock is real, so a search that finds nothing lasts this long.
    [ -e "$W/s/clock" ] || ln -s /proc/uptime "$W/s/clock"
    S=$W/s PAD_PAIR_RUN=$W/s/run PAD_PAIR_SECONDS=${2:-20} PAD_PAIR_BOOT=${BOOT:-0} PAD_PAIR_UPTIME=$W/s/clock PAD_PAIR_INPUTS=$W/s/inputs PAD_PAIR_ADAPTERS=$W/s/adapters \
        timeout 60 sh "$W/pad-pair" "$1" > "$W/s/out" 2>&1
}
said() { grep -qx "$1" "$W/s/log"; }

finds_one() {
    fresh; device "$W/s/heard/$PAD" input-gaming no -50
    pad_pair now && said "pair $PAD" && said "trust $PAD" && said "connect $PAD" &&
        grep -q "$PAD: paired and connected" "$W/s/out" && [ ! -e "$W/s/run/in" ]
}
no_restart() { ! grep -q 'starting over' "$W/s/out"; }
check "a controller in pairing mode is paired, trusted and connected" finds_one
check "and its connection isn't taken for a replugged adapter" no_restart
never_open() {
    said 'searching, pairable: no' && ! grep -qiE 'pairable: yes|discoverable|default-agent' "$W/s/log" &&
        [ "$(cat "$W/s/pairable")" = no ]
}
check "the box is never discoverable, nor pairable while it searches or afterwards" never_open
saved() { grep -q 'Bonded: yes' "$W/s/devices/$PAD"; }
check "the controller's key is saved (or bluetoothd would refuse it)" saved
stuck() { fresh; : > "$W/s/stuck"; ! pad_pair now && ! said 'scan on' && grep -q "not searching" "$W/s/out"; }
check "it doesn't search if it can't make the box unpairable" stuck
not_a_pad() {
    fresh; device "$W/s/heard/$KBD" input-keyboard no -40
    ! pad_pair now 2 && ! grep -q '^pair ' "$W/s/log" && grep -q 'no controller found' "$W/s/out"
}
check "a keyboard in pairing mode is left alone" not_a_pad
not_heard() {
    fresh; device "$W/s/devices/$PAD" input-gaming no
    ! pad_pair now 2 && ! grep -q '^pair ' "$W/s/log"
}
check "a controller that doesn't answer the search is left alone" not_heard
pretender() { # a keyboard with the magic words in its name, on lines of their own too
    fresh; device "$W/s/heard/$KBD" input-keyboard no -40
    printf '\tName: Icon: input-gaming\n\tAlias: x\n\tIcon: input-gaming\n' | cat - "$W/s/heard/$KBD" > "$W/s/k" && mv "$W/s/k" "$W/s/heard/$KBD"
    ! pad_pair now 2 && ! grep -q '^pair ' "$W/s/log"
}
check "a keyboard can't pass for a controller by its name" pretender
other_mode() { # known as a keyboard first, then restarted as a gamepad
    fresh; device "$W/s/heard/$PAD" input-keyboard no -50
    ( n=0; until [ $n -ge 100 ] || [ -e "$W/s/infos" ]; do n=$((n + 1)); /bin/sleep 0.05; done; /bin/sleep 0.3; device "$W/s/devices/$PAD" input-gaming no -50 ) &
    pad_pair now; r=$?; wait; [ $r = 0 ] && said "pair $PAD"
}
check "a controller first heard in another mode is found once it changes" other_mode
replug() { # replug WHILE: the adapter replaced once the log has WHILE
    ( n=0; until [ $n -ge 100 ] || grep -q "$1" "$W/s/log"; do n=$((n + 1)); /bin/sleep 0.05; done
      mv "$W/s/adapters/hci0" "$W/s/adapters-old"; mkdir "$W/s/adapters/hci0"; rm -f "$W/s/hang"; device "$W/s/heard/$PAD" input-gaming no -50 ) &
}
replugged_searching() {
    fresh; replug 'scan on'; pad_pair now; r=$?; wait
    [ $r = 0 ] && grep -q 'starting over' "$W/s/out" && said "pair $PAD" && [ "$(cat "$W/s/pairable")" = no ]
}
check "the adapter replugged during a search starts it over" replugged_searching
replugged_pairing() {
    fresh; device "$W/s/heard/$PAD" input-gaming no -50; : > "$W/s/hang"; replug '^pair '; pad_pair now; r=$?; wait
    [ $r = 0 ] && grep -q 'starting over' "$W/s/out" && [ "$(grep -c "^pair $PAD" "$W/s/log")" = 2 ] && [ "$(cat "$W/s/pairable")" = no ]
}
check "and while a controller is being paired" replugged_pairing
second_try() {
    fresh; device "$W/s/heard/$PAD" input-gaming no -50; echo 1 > "$W/s/refuse"
    pad_pair now && [ "$(grep -c "^pair $PAD" "$W/s/log")" = 2 ] && grep -q 'pairing failed; still looking' "$W/s/out"
}
check "after a failed pairing it goes on looking, and pairs it the next time" second_try
still_open() { # bluetoothd stops listening once it is pairing, and the pairing fails
    fresh; device "$W/s/heard/$PAD" input-gaming no -50; echo 1 > "$W/s/refuse"
    ( n=0; until [ $n -ge 200 ] || grep -q '^pairable on' "$W/s/log"; do n=$((n + 1)); /bin/sleep 0.02; done; /bin/sleep 0.03; : > "$W/s/stuck" ) &
    pad_pair now; r=$?; wait
    [ $r != 0 ] && grep -q 'not searching' "$W/s/out" && ! grep -q '^searching, pairable: yes' "$W/s/log" && [ "$(cat "$W/s/pairable")" = no ]
}
check "after a failed pairing it doesn't search on if the box stays pairable" still_open
again() {
    fresh; device "$W/s/devices/$PAD" input-gaming yes; device "$W/s/heard/$PAD" input-gaming yes -50
    ( sleep 1; device "$W/s/heard/$PAD" input-gaming no -50; cp "$W/s/heard/$PAD" "$W/s/devices/" ) &
    pad_pair now; r=$?; wait; [ $r = 0 ] && said "remove $PAD" && said "pair $PAD"
}
check "a known controller in pairing mode again (paired elsewhere since) is paired afresh" again
low_energy() { # switched on, it is heard (RSSI) before it has connected
    fresh; device "$W/s/devices/$PAD" input-gaming yes; device "$W/s/heard/$PAD" input-gaming yes -50
    ( n=0; until [ $n -ge 100 ] || [ "$(cat "$W/s/infos" 2>/dev/null | wc -l)" -ge 3 ]; do n=$((n + 1)); /bin/sleep 0.05; done; echo "U: Uniq=aa:aa:aa:aa:aa:01" >> "$W/s/inputs" ) &
    pad_pair now; r=$?; wait; [ $r = 0 ] && ! said "remove $PAD"
}
check "a known controller heard while it connects keeps its pairing" low_energy
by_itself() {
    fresh; device "$W/s/devices/$PAD" input-gaming yes
    ( /bin/sleep 1; echo "U: Uniq=aa:aa:aa:aa:aa:01" >> "$W/s/inputs" ) &
    pad_pair now; r=$?; wait; [ $r = 0 ] && ! said "pair $PAD" && ! said "remove $PAD" && grep -q 'connected by itself' "$W/s/out"
}
check "the search ends when a known controller connects by itself" by_itself
second_one() {
    fresh; device "$W/s/devices/$KBD" input-gaming yes; echo "U: Uniq=bb:bb:bb:bb:bb:02" > "$W/s/inputs"
    device "$W/s/heard/$PAD" input-gaming no -50; pad_pair now && said "pair $PAD"
}
check "a controller already in use doesn't end the search for another" second_one
replugged_with_one_on() { # the one in use comes back by itself first
    fresh; device "$W/s/devices/$KBD" input-gaming yes
    ( n=0; until [ $n -ge 100 ] || grep -q 'scan on' "$W/s/log"; do n=$((n + 1)); /bin/sleep 0.05; done
      echo "U: Uniq=bb:bb:bb:bb:bb:02" >> "$W/s/inputs"; /bin/sleep 1; device "$W/s/devices/$PAD" input-gaming no -50 ) &
    pad_pair plugged; r=$?; wait; [ $r = 0 ] && said "pair $PAD" && ! said "remove $KBD"
}
check "a replug with a controller on finds another one, though the first comes back by itself" replugged_with_one_on
at_boot() { # at boot, with a known one: nothing; with none: look
    fresh; device "$W/s/devices/$PAD" input-gaming yes
    BOOT=999999999 pad_pair plugged && [ ! -s "$W/s/log" ] && grep -q 'already paired' "$W/s/out" || return 1
    fresh; device "$W/s/heard/$PAD" input-gaming no -50
    BOOT=999999999 pad_pair plugged && said "pair $PAD"
}
check "at boot it looks only when no controller is paired yet" at_boot
replugged() {
    fresh; device "$W/s/devices/$KBD" input-gaming yes; device "$W/s/heard/$PAD" input-gaming no -50
    pad_pair plugged && said "pair $PAD"
}
check "an adapter plugged in later looks for another controller, though one is paired" replugged
no_adapter() {
    fresh; : > "$W/s/no-adapter"; ! pad_pair now && grep -q 'no Bluetooth adapter' "$W/s/out" || return 1
    # And without asking bluetoothctl, which would wait for bluetoothd.
    fresh; rmdir "$W/s/adapters/hci0"; ! pad_pair now && grep -q 'no Bluetooth adapter' "$W/s/out" && [ ! -e "$W/s/shows" ]
}
check "without a Bluetooth adapter it says so" no_adapter
closes() { # its session gone, with the box pairable
    fresh; : > "$W/s/dies"; ! pad_pair now && [ "$(cat "$W/s/pairable")" = no ] && said 'one-shot pairable off'
}
check "the box isn't left pairable when bluetoothctl goes away" closes
others() { # (2 s of rounds of about 0.1 s here)
    fresh; device "$W/s/heard/$KBD" input-keyboard no -40; ! pad_pair now 2 && [ "$(grep -c "$KBD" "$W/s/infos")" -lt 12 ]
}
check "a device known not to be a controller is asked about only now and then" others
one_at_a_time() {
    fresh; mkdir -p "$W/s/run"
    ( flock 9; exec /bin/sleep 3 ) 9> "$W/s/run/lock" & /bin/sleep 0.5
    pad_pair now; r=$?; wait; [ $r = 0 ] && grep -q 'already looking' "$W/s/out" && [ ! -s "$W/s/log" ]
}
check "only one search runs at a time" one_at_a_time

# The remote: held long enough, not a press, and not two short presses.
mkdir -p "$W/hbin"; printf '#!/bin/sh\necho "$*" >> "$HLOG"\n' > "$W/hbin/sudo"; chmod +x "$W/hbin/sudo"
hold() { HLOG=$W/hold.log REMOTE_HOLD_MARK=$W/mark REMOTE_HOLD_SECONDS=1 PATH=$W/hbin:$PATH sh "$H" "$1"; }
held() { : > "$W/hold.log"; hold down; grep -qx 'systemctl start --no-block applereplay-pad-pair@now.service' "$W/hold.log"; }
check "holding the remote's centre button starts a search" held
pressed() {
    : > "$W/hold.log"
    hold down & sleep 0.4; hold up; sleep 0.2; hold down & sleep 0.4; hold up; wait
    [ ! -s "$W/hold.log" ]
}
check "short presses don't" pressed

# A controller's Select button: a second goes back to the menu, a brush doesn't.
printf '#!/bin/sh\necho "$*" >> "$HLOG"\n' > "$W/hbin/xdotool"; chmod +x "$W/hbin/xdotool"
hold() { HLOG=$W/hold.log RUNTIME_DIRECTORY=$W PAD_SELECT_SECONDS=1 PATH=$W/hbin:$PATH sh "$PROJECT/overlay/usr/local/lib/totalreplay/pad-select" "$1"; }
menu() { : > "$W/hold.log"; hold down; grep -qx 'keydown ctrl sleep 0.1 key F2 sleep 0.2 keyup ctrl' "$W/hold.log"; }
check "holding a controller's Select button goes back to Total Replay's menu" menu
check "short presses don't" pressed
