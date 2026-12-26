# Shared helpers for tests/*.sh; tests/run sources this first.
#   check "what it shows" command...   passes if the command succeeds (and
#                                      returns non-zero if it doesn't)
#   skip "why"                         skips the rest of this file (what failed
#                                      before it still counts)
#   box command...                     runs a command on the Apple TV
PROJECT=$(cd "$TESTS/.." && pwd)
SCRATCH=${TEST_SCRATCH:-$PROJECT/out/test}  # another, to run two at once
mkdir -p "$SCRATCH"
passed=0
failed=0

check() {
    what=$1
    shift
    if "$@" >"$SCRATCH/last.log" 2>&1; then
        echo "  ok    $what"
        passed=$((passed + 1))
    else
        echo "  FAIL  $what"
        sed 's/^/        /' "$SCRATCH/last.log" | tail -15
        failed=$((failed + 1))
        return 1
    fi
}

# The Apple TV, for tests that run with TEST_BOX=1 (TEST_HOST overrides it).
# An unreachable box fails in ~10 s and one that stops answering in ~15 s,
# instead of ssh waiting minutes for TCP to give up.
BOX_HOST=${TEST_HOST:-apple@applereplay.local}
box() {
    ssh -i "$PROJECT/out/ssh/totalreplay_ed25519" -o BatchMode=yes -o ConnectTimeout=10 \
        -o ServerAliveInterval=5 -o ServerAliveCountMax=3 "$BOX_HOST" "$@"
}

# box_fwlocal LISTING: what tests/box.sh's firewall lines report ("SOURCE
# ANY": SSH and mDNS rules limited to local addresses, and open to any) for a
# saved `nft list ruleset`, so the parsing is tested on each image's own nft
# output without a box.
box_fwlocal() {
    # shellcheck disable=SC2016
    sh -c 'sudo() { cat "$0"; }; '"$(grep -E '^[[:space:]]*(fw=|echo "fwlocal )' "$PROJECT/tests/box.sh")" "$1" |
        sed -n 's/^fwlocal //p'
}
# fw_listing_check ROOT NFT: load ROOT's /etc/nftables.conf with its own nft
# (in a user and network namespace) and check box_fwlocal on the listing.
fw_listing_check() {
    unshare -rn --root="$1" sh -c "$2 -f /etc/nftables.conf && $2 list ruleset" > "$SCRATCH/nft-listing" || return 1
    got=$(box_fwlocal "$SCRATCH/nft-listing")
    [ "$got" = "2 0" ] || { echo "tests/box.sh reads '$got', not '2 0', from:"; cat "$SCRATCH/nft-listing"; return 1; }
}

# newer_than FILE: of the files named on stdin, the ones changed after FILE. A
# symlink counts by its own time, not its target's, which is what -nt compares:
# a link to /dev/null looked newer than any image.
newer_than() {
    xargs -r -d '\n' sh -c 'ref=$1; shift; find "$@" -prune -newer "$ref"' sh "$1"
}

# joystick_setup ROOT: run the lines of ROOT's session script that set up the
# joystick on a copy of ROOT's linapple.conf. A controller must be the joystick
# with the keypad as its fallback, and ROOT's linapple must know that setting.
joystick_setup() {
    rm -rf "$SCRATCH/joystick" && mkdir -p "$SCRATCH/joystick/.config/linapple" || return 1
    conf=$SCRATCH/joystick/.config/linapple/linapple.conf
    cp "$1/etc/totalreplay/linapple.conf" "$conf" || return 1
    sed -n '/^sed -i .*Joystick 0 Fallback/,/linapple\.conf"$/p' "$1/usr/local/lib/totalreplay/xsession" > "$SCRATCH/joystick/setup.sh"
    HOME=$SCRATCH/joystick sh "$SCRATCH/joystick/setup.sh" || return 1
    got=$(grep -E '^Joystick 0( Fallback)? =' "$conf" | xargs)
    [ "$got" = "Joystick 0 = 1 Joystick 0 Fallback = 3" ] || { echo "linapple.conf has: $got"; return 1; }
    grep -aq "Joystick 0 Fallback" "$1/usr/local/bin/linapple-sdl2" || { echo "linapple doesn't know the fallback setting"; return 1; }
}

skip() {
    echo "  skip  $*"
    finish
    exit
}

finish() {
    [ "$failed" -eq 0 ]
}
