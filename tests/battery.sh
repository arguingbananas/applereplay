# The 64-bit version's shutdown on a nearly empty battery (applereplay-battery),
# on made-up batteries.
S=$PROJECT/pc/overlay/usr/local/sbin/applereplay-battery
T=$SCRATCH/battery

# supply NAME FILE=VALUE...: one more entry of /sys/class/power_supply.
supply() {
    mkdir -p "$T/$1"; d=$T/$1; shift
    for v in "$@"; do echo "${v#*=}" > "$d/${v%%=*}"; done
}
new() { rm -rf "$T"; mkdir -p "$T"; }
run() { BATTERY_SUPPLY=$T BATTERY_WAIT=0 BATTERY_OFF="echo OFF" sh "$S"; }
off() { run | grep -qx OFF; }
stays() { out=$(run) && [ -z "$out" ]; }

new; supply AC type=Mains online=0
supply BAT0 type=Battery present=1 status=Discharging capacity=5
check "5% and no charger: it shuts down" off
supply BAT0 capacity=6
check "6%: it stays on" stays
supply BAT0 capacity=2; supply AC online=1
check "2% with the charger in: it stays on" stays
supply AC online=0; supply BAT1 type=Battery present=1 status=Unknown capacity=60
check "a second battery with charge left: it stays on" stays
supply BAT1 present=0 capacity=0
check "a second battery that isn't there doesn't count" off
supply BAT0 capacity=
check "a battery that doesn't say how full it is: it stays on" stays
new; supply pad type=Battery scope=Device status=Discharging capacity=1
check "a controller's empty battery: it stays on" stays
new
check "no battery at all: it stays on" stays
rm -rf "$T"
