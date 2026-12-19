# The Buildroot system's boot picture (buildroot/overlay/usr/local/sbin/
# applereplay-splash): how its bar fills. fbsplash, sleep, ip and systemctl are
# stood in for, and the clock is a file that sleep moves on, so it takes a
# moment and is the same every time.
P=$PROJECT/buildroot/overlay/usr/local/sbin/applereplay-splash
T=$SCRATCH/buildroot-splash
rm -rf "$T" && mkdir -p "$T/bin" "$T/img"
: > "$T/img/char-1.ppm"
echo 1280,720 > "$T/size"
cat > "$T/bin/fbsplash" <<'EOF2'
#!/bin/sh
# fbsplash -d FB -s IMAGE -i -: "TIME IMAGE X Y" to the log
eval "$(cat)"
echo "$(cut -d' ' -f1 "$T/uptime") $(basename "$4" .ppm) $IMG_LEFT $IMG_TOP" >> "$T/drawn"
EOF2
cat > "$T/bin/sleep" <<'EOF2'
#!/bin/sh
awk -v s="$1" '{ printf "%.2f 0.00\n", $1 + s }' "$T/uptime" > "$T/uptime.new" && mv "$T/uptime.new" "$T/uptime"
# /var is there from $VAR_AT on.
[ -z "${VAR_AT:-}" ] || ! awk -v a="$VAR_AT" '{ exit !($1 >= a) }' "$T/uptime" || cp "$T/took.var" "$T/took"
EOF2
# An address from $IP_AT on.
cat > "$T/bin/ip" <<'EOF2'
#!/bin/sh
awk -v a="${IP_AT:-9999}" '{ exit !($1 >= a) }' "$T/uptime" && echo "2: eth0 inet 1.1.1.1/24 scope global eth0"
EOF2
printf '#!/bin/sh\necho "$(cut -d" " -f1 "$T/uptime") systemctl $*" >> "$T/drawn"\n' > "$T/bin/systemctl"
printf '#!/bin/sh\n' > "$T/bin/setlogcons"
chmod +x "$T/bin"/*
export T
splash() {
    env PATH="$T/bin:$PATH" SPLASH_DIR="$T/img" SPLASH_FB="$T/fb" SPLASH_SIZE="$T/size" SPLASH_UPTIME="$T/uptime" \
        SPLASH_START="$T/start" SPLASH_TOOK="$T/took" "$@"
}
boot() {  # boot UPTIME [TOOK]: the picture drawn, as if the last boot took TOOK
    rm -f "$T/drawn" "$T/took" "$T/start"
    echo "$1 0.00" > "$T/uptime"
    [ -z "${2:-}" ] || echo "$2" > "$T/took"
    # Not its clear_screen: that fills the screen, and a file would never be full.
    awk '{ print int($1 * 100 + 0.5) }' "$T/uptime" > "$T/start"
}
# lit N: when the Nth block was drawn
lit() { grep ' block-' "$T/drawn" | sed -n "$1s/ .*//p"; }
between() { awk -v v="$1" -v a="$2" -v b="$3" 'BEGIN { exit !(v >= a && v <= b) }' || { echo "$1 isn't between $2 and $3"; return 1; }; }

fills() {
    boot 5.07 1600
    splash "$P" progress
    grep ' block-' "$T/drawn" > "$T/blocks"
    [ "$(wc -l < "$T/blocks")" = 31 ] || { cat "$T/drawn"; return 1; }
    [ "$(awk '{ print $3 }' "$T/blocks" | tr '\n' ' ')" = "$(i=0; while [ $i -lt 31 ]; do printf '%d ' $((322 + i * 20)); i=$((i + 1)); done)" ] || return 1
    [ "$(sed -n 1,5p "$T/blocks" | awk '{ print $2 }' | tr '\n' ' ')" = "block-green block-violet block-orange block-blue block-green " ] || return 1
    # Half of it at half the time, the 31st at 31/32 of it.
    between "$(lit 16)" 13.0 13.4 && between "$(lit 31)" 20.5 20.9
}
check "the bar fills evenly in the last boot's time, left to right, all but its last block" fills
no_time_yet() { boot 5.07; splash "$P" progress; between "$(lit 31)" 14.7 15.1; }
check "on a first boot it takes 10 s" no_time_yet
var_later() {
    boot 5.07; echo 2000 > "$T/took.var"
    splash env VAR_AT=8 "$P" progress
    [ "$(grep -c ' block-' "$T/drawn")" = 31 ] && between "$(lit 31)" 24.4 24.8
}
check "/var mounted with the bar half way: the last boot's time from then on, no block twice" var_later
bad_times() {
    for t in "" x -5 08 99 12001 1234567 "12 34"; do
        boot 5.07 "$t"; [ -n "$t" ] || : > "$T/took"
        splash "$P" progress
        between "$(lit 31)" 14.7 15.1 || { echo "with \"$t\""; return 1; }
    done
}
check "a time that can't be right is ignored" bad_times
no_start() { boot 5.07; rm "$T/start"; splash "$P" progress && [ ! -e "$T/drawn" ]; }
check "without the picture there is no bar to fill" no_start
address() {
    boot 5.07 1600; echo "12.00 0.00" > "$T/uptime"
    splash env IP_AT=14 "$P" address
    [ "$(sed -n 1,2p "$T/drawn" | tr '\n' ' ')" = "14.00 systemctl stop applereplay-progress.service 14.00 bar-on 322 564 " ] &&
        grep -q 'char-1 ' "$T/drawn" && [ "$(cat "$T/took")" = 893 ] || { cat "$T/drawn" "$T/took"; return 1; }
}
check "an address stops it, lights the whole bar, shows the address and keeps the time (8.93 s)" address
rm -rf "$T"
