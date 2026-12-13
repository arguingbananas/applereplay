# The box's Wi-Fi script (overlay/usr/local/sbin/applereplay-wifi): how it reads
# wifi.txt from the boot partition, and that it chooses wifi.txt over a network
# set with tools/update-box wifi. Runs it on the build host against scratch
# directories (BOOT, SSHCONF, RUN), with the box's own wpa_passphrase from the
# devroot (Debian 12's) when there is one, else the host's.
WIFI=$PROJECT/overlay/usr/local/sbin/applereplay-wifi
T=$SCRATCH/wifi
rm -rf "$T" && mkdir -p "$T"
if [ -x "$PROJECT/out/devroot/usr/bin/wpa_passphrase" ]; then
    mkdir -p "$T/bin" "$T/devsrc" "$T/devbuild"
    cat > "$T/bin/wpa_passphrase" <<WRAPPER
#!/bin/sh
DEVROOT_SRC='$T/devsrc' DEVROOT_BUILD='$T/devbuild' exec '$PROJECT/env/devroot' run wpa_passphrase "\$@"
WRAPPER
    chmod +x "$T/bin/wpa_passphrase"
    PATH=$T/bin:$PATH
    export PATH
    # The script sets its own PATH; a copy of it puts the wrapper first.
    grep -qx 'PATH=/usr/sbin:/usr/bin:/sbin:/bin' "$WIFI" ||
        { echo "  FAIL  applereplay-wifi's PATH line changed: update tests/wifi.sh"; exit 1; }
    sed "s|^PATH=/usr/sbin:|PATH=$T/bin:/usr/sbin:|" "$WIFI" > "$T/applereplay-wifi"
    chmod +x "$T/applereplay-wifi"
    WIFI=$T/applereplay-wifi
else
    command -v wpa_passphrase > /dev/null ||
        skip "no wpa_passphrase (run env/devroot init, or install the host's package wpasupplicant)"
fi
# wpasupplicant 2.11's wpa_passphrase (Ubuntu 26.04's, for one) reads the
# passphrase only from a terminal and refuses a pipe; the box's 2.10 reads a
# pipe, which applereplay-wifi relies on (docs/NOTES.md, Next).
printf 'password\n' | wpa_passphrase IEEE 2> /dev/null | grep -q '^[[:space:]]*psk=' ||
    skip "this wpa_passphrase won't read a pipe (wpasupplicant 2.11 or newer): run env/devroot init to test with the box's"

# IEEE 802.11i's test vector: passphrase "password" on network "IEEE".
IEEE_PSK=f42c6fc52df0ebef9ebb4b90b38a5f902e83fe1b135a70e23aed762e9710a12e
check "a network's key is hashed (802.11i's test vector) and its name written as hex" sh -c "
    printf 'ssid=IEEE\npassword=password\n' > '$T/ieee.txt'
    out=\$('$WIFI' parse '$T/ieee.txt')
    echo \"\$out\" | grep -qx '	ssid=49454545' && echo \"\$out\" | grep -qx '	psk=$IEEE_PSK' &&
        ! echo \"\$out\" | grep -q 'password' || { echo \"\$out\"; exit 1; }"
check "a file saved on Windows (CR LF line ends) gives the same key" sh -c "
    printf 'ssid=IEEE\r\npassword=password\r\n' > '$T/crlf.txt'
    '$WIFI' parse '$T/crlf.txt' | grep -qx '	psk=$IEEE_PSK'"
check "comments, blank lines and an = inside the password are fine" sh -c "
    printf '# my network\n\nssid=Home\npassword=a=b=c=d=e\n' > '$T/eq.txt'
    want=\$(printf '%s\n' 'a=b=c=d=e' | wpa_passphrase Home | sed -n 's/^[[:space:]]*psk=\([0-9a-f]\{64\}\)\$/\1/p')
    '$WIFI' parse '$T/eq.txt' | grep -qx \"	psk=\$want\""
check "a name with spaces and quotes is kept exactly (as hex)" sh -c "
    printf 'ssid=Bob'\"'\"'s \"5G\" net\npassword=password\n' > '$T/q.txt'
    '$WIFI' parse '$T/q.txt' | grep -qx '	ssid=426f6227732022354722206e6574'"
check "an empty password means an open network" sh -c "
    printf 'ssid=Cafe\npassword=\n' > '$T/open.txt'
    '$WIFI' parse '$T/open.txt' | grep -qx '	key_mgmt=NONE'"
check "no ssid, a password under 8 or over 63 characters are refused" sh -c "
    printf 'password=password\n' > '$T/a.txt'; printf 'ssid=X\npassword=short\n' > '$T/b.txt'
    printf 'ssid=X\npassword=%s\n' \$(printf '%064d' 0) > '$T/c.txt'
    for f in a b c; do if '$WIFI' parse \"$T/\$f.txt\" > /dev/null 2>&1; then echo \"\$f accepted\"; exit 1; fi; done"

# Which network wins: wifi.txt, else the one set over SSH, else none
# ("choose", the first half of what runs at boot, on scratch directories).
wifi_source() {
    rm -rf "$T/run" && mkdir -p "$T/run"
    BOOT=$T/boot SSHCONF=$T/sshconf RUN=$T/run "$WIFI" choose 2> "$T/start.err" < /dev/null
    cat "$T/run/source"
}
source_order() {
    mkdir -p "$T/boot" && rm -f "$T/boot/wifi.txt" "$T/sshconf"
    [ "$(wifi_source)" = none ] || { echo "with nothing set: $(cat "$T/run/source")"; return 1; }
    printf 'ssid=SshNet\npassword=password\n' | BOOT=$T/boot SSHCONF=$T/sshconf "$WIFI" set || return 1
    [ "$(wifi_source)" = ssh ] && grep -q '^	ssid=5373684e6574$' "$T/run/wpa_supplicant.conf" ||
        { echo "with SSH only: $(cat "$T/run/source")"; return 1; }
    printf 'ssid=FileNet\npassword=password\n' > "$T/boot/wifi.txt"
    [ "$(wifi_source)" = boot-file ] && grep -q '^	ssid=46696c654e6574$' "$T/run/wpa_supplicant.conf" ||
        { echo "with both: $(cat "$T/run/source")"; cat "$T/start.err"; return 1; }
    [ "$(stat -c %a "$T/run/wpa_supplicant.conf")" = 600 ] || { echo "the config made from wifi.txt isn't private (600)"; return 1; }
    # A broken wifi.txt is ignored, and the network set over SSH is used.
    printf 'password=password\n' > "$T/boot/wifi.txt"
    [ "$(wifi_source)" = ssh ] || { echo "with a broken wifi.txt: $(cat "$T/run/source")"; return 1; }
    [ "$(stat -c %a "$T/sshconf")" = 600 ] && [ "$(stat -c %a "$T/run/wpa_supplicant.conf")" = 600 ] ||
        { echo "the configs aren't private (600)"; return 1; }
}
check "wifi.txt wins over a network set over SSH, which wins over none; a broken wifi.txt is ignored" source_order

# The boot splash shows the first IPv4 address, never an IPv6 one that came
# first (on Wi-Fi the router's IPv6 address can arrive a second earlier).
splash_ipv4() {
    mkdir -p "$T/bin"
    printf '#!/bin/sh\necho "%s"\n' "$1" > "$T/bin/hostname"; chmod +x "$T/bin/hostname"
    PATH=$T/bin:$PATH sh "$PROJECT/overlay/usr/local/sbin/applereplay-splash-end" --ipv4
}
splash_case() {
    [ "$(splash_ipv4 'fdb5:1234::5 fe80::1 192.0.2.10 198.51.100.7 ')" = 192.0.2.10 ] &&
    [ "$(splash_ipv4 '198.51.100.7 fdb5::1')" = 198.51.100.7 ] &&
    [ -z "$(splash_ipv4 'fdb5::1 fe80::1')" ] || { echo "picked the wrong address"; return 1; }
}
check "the boot splash shows the first IPv4 address, skipping IPv6 ones listed before it" splash_case

# A wifi.txt saved as "UTF-8 with BOM" (a Notepad option) gives the same key.
check "a wifi.txt with a byte-order mark (Notepad's UTF-8 with BOM) still reads" sh -c "
    printf '\357\273\277ssid=IEEE\r\npassword=password\r\n' > '$T/bom.txt'
    '$WIFI' parse '$T/bom.txt' | grep -qx '	psk=$IEEE_PSK'"

# The splash waits 20 s for an address, or 30 when a Wi-Fi network is set
# (from wifi.txt, in /run, or over SSH).
splash_wait() {
    rm -rf "${T:?}/sw" && mkdir -p "$T/sw/run"
    SPLASH=$PROJECT/overlay/usr/local/sbin/applereplay-splash-end
    n=$(WIFI_RUN=$T/sw/run WIFI_SSHCONF=$T/sw/ssh.conf sh "$SPLASH" --wait-limit)
    [ "$n" = 20 ] || { echo "no Wi-Fi: $n"; return 1; }
    : > "$T/sw/ssh.conf"
    n=$(WIFI_RUN=$T/sw/run WIFI_SSHCONF=$T/sw/ssh.conf sh "$SPLASH" --wait-limit)
    [ "$n" = 30 ] || { echo "set over SSH: $n"; return 1; }
    rm "$T/sw/ssh.conf"; : > "$T/sw/run/wpa_supplicant.conf"
    n=$(WIFI_RUN=$T/sw/run WIFI_SSHCONF=$T/sw/ssh.conf sh "$SPLASH" --wait-limit)
    [ "$n" = 30 ] || { echo "from wifi.txt (in /run): $n"; return 1; }
}
check "the boot splash waits 20 s for an address, 30 when a Wi-Fi network is set" splash_wait
# ...and a Wi-Fi network chosen after the wait has begun (a wifi.txt read
# while the splash already waits) still gets the 30 s: with fake sleep (it
# counts, and writes the Wi-Fi config at the 5th second), hostname (no
# address) and plymouth.
splash_late_wifi() {
    rm -rf "${T:?}/sl" && mkdir -p "$T/sl/run" "$T/sl/bin"
    printf '#!/bin/sh\necho x >> "$SL/sleeps"\n[ "$(grep -c . "$SL/sleeps")" -ne 5 ] || : > "$SL/run/wpa_supplicant.conf"\n' > "$T/sl/bin/sleep"
    printf '#!/bin/sh\necho\n' > "$T/sl/bin/hostname"
    printf '#!/bin/sh\nexit 0\n' > "$T/sl/bin/plymouth"
    chmod +x "$T/sl/bin/"*
    SL=$T/sl WIFI_RUN=$T/sl/run WIFI_SSHCONF=$T/sl/ssh.conf PATH=$T/sl/bin:$PATH \
        sh "$PROJECT/overlay/usr/local/sbin/applereplay-splash-end" > /dev/null 2>&1
    n=$(grep -c . "$T/sl/sleeps")
    [ "$n" = 30 ] || { echo "waited $n s with Wi-Fi chosen 5 s in, not 30"; return 1; }
}
check "the boot splash waits 30 s when the Wi-Fi network is chosen after its wait began" splash_late_wifi
