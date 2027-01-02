# The 64-bit version's shutdown when a laptop's lid is closed (applereplay-lid),
# on a made-up lid and screens. Opening the lid stops it: that part is systemd's.
S=$PROJECT/pc/overlay/usr/local/sbin/applereplay-lid
T=$SCRATCH/lid

new() { rm -rf "$T"; mkdir -p "$T/lid/LID" "$T/drm"; echo "state:      $1" > "$T/lid/LID/state"; screen LVDS-1 connected; screen VGA-1 disconnected; }
screen() { mkdir -p "$T/drm/card0-$1"; echo "$2" > "$T/drm/card0-$1/status"; }
run() { LID_STATE=$T/lid LID_SCREENS=$T/drm LID_WAIT=${1:-0} LID_OFF="echo OFF" timeout 10 sh "$S"; }
off() { run | grep -qx OFF; }
stays() { out=$(run) && [ -z "$out" ]; }
# Still waiting when it is ended after 2 seconds, and it hasn't shut down.
waits() { out=$(LID_STATE=$T/lid LID_SCREENS=$T/drm LID_WAIT=1 LID_OFF="echo OFF" timeout 2.5 sh "$S"); [ $? = 124 ] && ! echo "$out" | grep -qx OFF; }
unplugged() { (sleep 2; screen HDMI-A-1 disconnected) & run 1 | grep -qx OFF; }

new closed
check "closed: it shuts down" off
new open
check "the lid says it is open after all: it stays on" stays
new closed; screen eDP-1 connected
check "the laptop's own screen doesn't count as a TV" off
screen HDMI-A-1 connected
check "a TV is connected: it carries on" waits
check "and shuts down once the TV is unplugged" unplugged
new closed; rm -r "$T/lid"
check "a lid that can't be read, but said it closed: it shuts down" off
rm -rf "$T"
